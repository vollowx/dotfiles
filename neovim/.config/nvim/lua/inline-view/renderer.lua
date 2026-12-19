local uv = vim.uv

local Cache = require('inline-view.cache')
local Colors = require('inline-view.colors')
local Config = require('inline-view.config')
local Preview = require('inline-view.preview')
local Renderers = require('inline-view.renderers')
local Util = require('inline-view.util')

local state = require('inline-view.state')
local notify = Util.notify
local non_empty = Util.non_empty
local warn_once = Util.warn_once
local clear_warn = Util.clear_warn
local is_pos_finite = Util.is_pos_finite

---@class InlineViewRenderMeta
---@field cols integer
---@field rows integer

local Renderer = {}

---@param stdout? string
---@return InlineViewRenderMeta?
local function parse_meta(stdout)
  if type(stdout) ~= 'string' or stdout == '' then
    return nil
  end
  local ok, data = pcall(vim.json.decode, vim.trim(stdout))
  if not ok or type(data) ~= 'table' then
    return nil
  end
  local cols, rows = data.cols, data.rows
  if
    not is_pos_finite(cols)
    or not is_pos_finite(rows)
    or cols ~= math.floor(cols)
    or rows ~= math.floor(rows)
  then
    return nil
  end
  return {
    cols = cols,
    rows = rows,
  }
end

---@param adapter InlineViewRenderer
---@param manual boolean
local function report_missing_dependency(adapter, manual)
  if manual or not state.missing_warned[adapter.name] then
    state.missing_warned[adapter.name] = true
    notify(adapter.missing_dependency_message(), vim.log.levels.WARN)
  end
end

---@param buf integer
---@param target InlineViewTarget
---@param adapter InlineViewRenderer
---@param theme_json string
---@param layout InlineViewLayout
---@return boolean
local function apply_cached(buf, target, adapter, theme_json, layout)
  local cached =
    Cache.get(Cache.key(adapter.name, theme_json, layout.key, target.content))
  if not cached then
    return false
  end
  Preview.cancel_pending()
  Preview.apply(buf, target, theme_json, layout.key, cached)
  return true
end

---@param buf integer
---@param target InlineViewTarget
---@param theme_json string
---@param layout InlineViewLayout
---@param manual boolean
local function start(buf, target, theme_json, layout, manual)
  local adapter = Renderers.by_name[target.renderer]
  if not adapter then
    if manual then
      notify(
        'Unknown renderer: ' .. tostring(target.renderer),
        vim.log.levels.ERROR
      )
    end
    return
  end

  local script = adapter.script()
  if vim.fn.filereadable(script) ~= 1 then
    if manual then
      notify('Missing renderer script: ' .. script, vim.log.levels.ERROR)
    end
    return
  end

  if state.renderer_ready[adapter.name] == false and not manual then
    return
  end

  Preview.cancel_pending()
  local my_gen = state.render_gen
  local tmp_png = vim.fn.tempname() .. '.png'
  local cmd = adapter.command(Config.python(), tmp_png, theme_json, layout)

  state.active_job = vim.system(
    cmd,
    { stdin = target.content, text = true },
    vim.schedule_wrap(function(res)
      if my_gen ~= state.render_gen then
        vim.fn.delete(tmp_png)
        return
      end
      state.active_job = nil

      if res.code ~= 0 then
        vim.fn.delete(tmp_png)
        local kind = adapter.classify_exit(res.code)
        if kind == 'missing_dependency' then
          Preview.clear_placeholder()
          state.renderer_ready[adapter.name] = false
          report_missing_dependency(adapter, manual)
        elseif kind == 'invalid' then
          local cur = Renderers.target_at_cursor(buf)
          if
            not cur
            or cur.key ~= target.key
            or cur.renderer ~= target.renderer
          then
            Preview.clear_placeholder()
          elseif cur.content == target.content then
            Preview.show_invalid(
              buf,
              cur,
              adapter.invalid_text,
              adapter.invalid_hl
            )
          elseif not state.debounce_timer then
            Preview.clear_placeholder()
          end
          if manual then
            notify(
              non_empty(res.stderr, adapter.invalid_error_label),
              vim.log.levels.ERROR
            )
          end
        else
          Preview.clear_placeholder()
          if manual then
            notify(
              non_empty(res.stderr, adapter.render_error_label),
              vim.log.levels.ERROR
            )
          end
        end
        return
      end

      state.renderer_ready[adapter.name] = true
      state.missing_warned[adapter.name] = false

      local meta = parse_meta(res.stdout)
      if not meta then
        vim.fn.delete(tmp_png)
        Preview.clear_placeholder()
        local msg = 'Invalid renderer layout metadata (update '
          .. vim.fn.fnamemodify(script, ':t')
          .. '): '
          .. non_empty(res.stdout, '<empty>')
        if manual then
          notify(msg, vim.log.levels.ERROR)
        else
          warn_once('meta', msg)
        end
        return
      end
      clear_warn('meta')

      local data = vim.fn.readblob(tmp_png)
      vim.fn.delete(tmp_png)
      if not data or #data == 0 then
        Preview.clear_placeholder()
        if manual then
          notify('Generated PNG is empty', vim.log.levels.ERROR)
        end
        return
      end

      Cache.put(
        Cache.key(adapter.name, theme_json, layout.key, target.content),
        data,
        meta.cols,
        meta.rows
      )

      -- Discard stale renders if cursor, text, theme, or layout changed while rendering.
      local cur = Renderers.target_at_cursor(buf)
      if
        not cur
        or cur.key ~= target.key
        or cur.renderer ~= target.renderer
      then
        Preview.clear_placeholder()
        return
      end
      if
        cur.content ~= target.content
        or Config.layout(cur.kind).key ~= layout.key
        or Colors.encode() ~= theme_json
      then
        if not state.debounce_timer then
          Preview.clear_placeholder()
        end
        return
      end

      Preview.apply(buf, cur, theme_json, layout.key, {
        data = data,
        cols = meta.cols,
        rows = meta.rows,
      })
    end)
  )

  Preview.show_placeholder(buf, target)
end

---@param buf integer
---@param target InlineViewTarget
---@param theme_json string
---@param layout InlineViewLayout
---@param delay_ms integer
local function schedule(buf, target, theme_json, layout, delay_ms)
  Preview.stop_timer()
  if delay_ms <= 0 then
    start(buf, target, theme_json, layout, false)
    return
  end

  local timer = uv.new_timer()
  state.debounce_timer = timer
  timer:start(
    delay_ms,
    0,
    vim.schedule_wrap(function()
      if state.debounce_timer ~= timer then
        return
      end
      Preview.stop_timer()
      local cur = Renderers.target_at_cursor(buf)
      if
        not cur
        or cur.key ~= target.key
        or cur.renderer ~= target.renderer
        or cur.content ~= target.content
      then
        return
      end
      start(buf, cur, theme_json, layout, false)
    end)
  )
end

---@param delay_ms integer
---@param force_auto boolean
function Renderer.update_cursor(delay_ms, force_auto)
  local buf = vim.api.nvim_get_current_buf()
  if not force_auto and not Config.auto_preview() then
    return
  end

  local target = Renderers.target_at_cursor(buf)
  if not target then
    Preview.clear()
    return
  end

  local adapter = Renderers.by_name[target.renderer]
  if not adapter then
    Preview.clear()
    return
  end

  local theme_json = Colors.encode()
  local layout = Config.layout(target.kind)
  local active = state.active
  if
    active
    and active.buf == buf
    and active.key == target.key
    and active.renderer == target.renderer
    and active.content == target.content
    and active.theme_json == theme_json
    and active.layout_key == layout.key
  then
    Preview.schedule_sync()
    return
  end

  local placeholder = state.placeholder
  if
    placeholder
    and placeholder.error
    and placeholder.buf == buf
    and placeholder.key == target.key
    and placeholder.renderer == target.renderer
    and placeholder.content == target.content
  then
    return
  end

  if
    active
    and (
      active.buf ~= buf
      or active.key ~= target.key
      or active.renderer ~= target.renderer
    )
  then
    Preview.clear()
  elseif
    state.placeholder
    and (
      state.placeholder.buf ~= buf
      or state.placeholder.key ~= target.key
      or state.placeholder.renderer ~= target.renderer
    )
  then
    Preview.clear_placeholder()
  end

  if apply_cached(buf, target, adapter, theme_json, layout) then
    return
  end

  schedule(buf, target, theme_json, layout, delay_ms)
end

function Renderer.manual_preview()
  local buf = vim.api.nvim_get_current_buf()
  local target = Renderers.target_at_cursor(buf)
  if not target then
    notify(Renderers.no_target_message(), vim.log.levels.WARN)
    return
  end

  state.renderer_ready[target.renderer] = nil
  local adapter = Renderers.by_name[target.renderer]
  local theme_json = Colors.encode()
  local layout = Config.layout(target.kind)
  if adapter and apply_cached(buf, target, adapter, theme_json, layout) then
    return
  end
  start(buf, target, theme_json, layout, true)
end

return Renderer
