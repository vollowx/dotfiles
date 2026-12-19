local Config = require('inline-view.config')
local Util = require('inline-view.util')
local Viewport = require('inline-view.viewport')

local NS = vim.api.nvim_create_namespace('inline_view')
local state = require('inline-view.state')
local notify = Util.notify

local RENDERING_TEXT = 'rendering...'
local RENDERING_HL = 'Comment'
local IMAGE_ZINDEX = 1

---@param buf integer
---@param extmark_id? integer
local function delete_extmark(buf, extmark_id)
  if extmark_id and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_del_extmark, buf, NS, extmark_id)
  end
end

---@class InlineViewPlaceholder
---@field buf integer
---@field win integer
---@field key string
---@field extmark_id integer
---@field renderer string
---@field content? string
---@field error? boolean

---@class InlineViewActivePreview
---@field buf integer
---@field win integer
---@field key string
---@field renderer string
---@field content string
---@field theme_json string
---@field layout_key string
---@field png_data string
---@field base_cols integer
---@field base_rows integer
---@field extmark_id integer
---@field virt_rows integer
---@field needs_reveal boolean
---@field img_id? integer
---@field last_row? integer
---@field last_col? integer
---@field last_w? integer
---@field last_h? integer
---@field last_anchor_row? integer

local Preview = {}

---@param base_cols integer
---@param base_rows integer
---@param avail_w integer
---@param avail_h integer
---@return integer cols, integer rows
local function fit_viewport(base_cols, base_rows, avail_w, avail_h)
  local max_cols = math.max(1, math.floor(avail_w))
  local max_rows = math.max(1, math.floor(avail_h))
  if base_cols <= max_cols and base_rows <= max_rows then
    return base_cols, base_rows
  end

  -- Preserving base_cols / base_rows preserves the exact physical aspect ratio
  -- under the same terminal cell geometry.
  local ratio = base_cols / base_rows
  local scale = math.min(max_cols / base_cols, max_rows / base_rows)
  local sc = base_cols * scale
  local sr = base_rows * scale
  local target_area = sc * sr

  local best_c, best_r, best_err = 1, 1, math.huge
  local function consider(c, r)
    c = math.max(1, math.min(max_cols, c))
    r = math.max(1, math.min(max_rows, r))
    local aspect_err = math.abs(math.log((c / r) / ratio))
    local scale_err = math.abs(math.log(math.sqrt((c * r) / target_area)))
    local err = aspect_err + 0.5 * scale_err
    if err < best_err then
      best_c, best_r, best_err = c, r, err
    end
  end

  for _, r in ipairs({ math.floor(sr), math.ceil(sr) }) do
    local rr = math.max(1, math.min(max_rows, r))
    consider(math.floor(rr * ratio + 0.5), rr)
  end
  for _, c in ipairs({ math.floor(sc), math.ceil(sc) }) do
    local cc = math.max(1, math.min(max_cols, c))
    consider(cc, math.floor(cc / ratio + 0.5))
  end

  return best_c, best_r
end

---@param rows integer
---@return table[]
local function blank_virt_lines(rows)
  local lines = {}
  for i = 1, rows do
    lines[i] = { { '', 'Normal' } }
  end
  return lines
end

---@param entry InlineViewActivePreview|InlineViewPlaceholder
---@return integer?
local function get_anchor_row(entry)
  if not entry.extmark_id or not vim.api.nvim_buf_is_valid(entry.buf) then
    return nil
  end
  local pos =
    vim.api.nvim_buf_get_extmark_by_id(entry.buf, NS, entry.extmark_id, {})
  if not pos or #pos == 0 then
    return nil
  end
  return pos[1] + 1
end

function Preview.stop_timer()
  if state.debounce_timer then
    state.debounce_timer:stop()
    state.debounce_timer:close()
    state.debounce_timer = nil
  end
end

function Preview.cancel_pending()
  state.render_gen = state.render_gen + 1
  Preview.stop_timer()
  if state.active_job then
    pcall(state.active_job.kill, state.active_job, 15)
    state.active_job = nil
  end
end

function Preview.clear_placeholder()
  local placeholder = state.placeholder
  if not placeholder then
    return
  end
  state.placeholder = nil
  delete_extmark(placeholder.buf, placeholder.extmark_id)
end

---@param buf integer
---@param target InlineViewTarget
function Preview.show_placeholder(buf, target)
  local active = state.active
  if active and active.buf == buf and active.key == target.key then
    return
  end
  if
    not vim.api.nvim_buf_is_valid(buf)
    or target.anchor_row > vim.api.nvim_buf_line_count(buf)
  then
    return
  end
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) ~= buf then
    return
  end

  local prev = state.placeholder
  if
    prev
    and prev.buf == buf
    and prev.key == target.key
    and get_anchor_row(prev) == target.anchor_row
  then
    prev.win = win
    return
  end
  if prev then
    Preview.clear_placeholder()
  end

  local extmark_id =
    vim.api.nvim_buf_set_extmark(buf, NS, target.anchor_row - 1, 0, {
      virt_lines = { { { RENDERING_TEXT, RENDERING_HL } } },
      virt_lines_above = false,
    })

  state.placeholder = {
    buf = buf,
    win = win,
    key = target.key,
    extmark_id = extmark_id,
    renderer = target.renderer,
  }
end

---@param buf integer
---@param target InlineViewTarget
---@param invalid_text string
---@param invalid_hl string
function Preview.show_invalid(buf, target, invalid_text, invalid_hl)
  if
    not vim.api.nvim_buf_is_valid(buf)
    or target.anchor_row > vim.api.nvim_buf_line_count(buf)
  then
    return
  end
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) ~= buf then
    return
  end

  local extmark_id = nil
  local prev = state.active
  if prev and prev.buf == buf and prev.key == target.key then
    Preview.hide_img(prev)
    if get_anchor_row(prev) == target.anchor_row then
      extmark_id = prev.extmark_id
    else
      delete_extmark(buf, prev.extmark_id)
    end
    state.active = nil
    Preview.clear_placeholder()
  else
    local ph = state.placeholder
    if ph and ph.buf == buf and ph.key == target.key then
      if get_anchor_row(ph) == target.anchor_row then
        extmark_id = ph.extmark_id
        state.placeholder = nil
      else
        Preview.clear_placeholder()
      end
    end
    Preview.clear()
  end

  extmark_id =
    vim.api.nvim_buf_set_extmark(buf, NS, target.anchor_row - 1, 0, {
      id = extmark_id,
      virt_lines = {
        { { invalid_text, invalid_hl } },
      },
      virt_lines_above = false,
    })

  state.placeholder = {
    buf = buf,
    win = win,
    key = target.key,
    extmark_id = extmark_id,
    renderer = target.renderer,
    content = target.content,
    error = true,
  }
end

---@param entry? InlineViewActivePreview
function Preview.hide_img(entry)
  if entry and entry.img_id then
    pcall(vim.ui.img.del, entry.img_id)
    entry.img_id = nil
  end
end

function Preview.clear()
  Preview.cancel_pending()
  Preview.clear_placeholder()
  local entry = state.active
  if not entry then
    return
  end
  state.active = nil
  Preview.hide_img(entry)
  delete_extmark(entry.buf, entry.extmark_id)
end

---@param win integer
---@param buf integer
---@param anchor_row integer
---@return { row: integer, col: integer }?
local function anchor_screenpos(win, buf, anchor_row)
  local line = vim.api.nvim_buf_get_lines(
    buf,
    anchor_row - 1,
    anchor_row,
    false
  )[1] or ''
  return vim.fn.screenpos(win, anchor_row, math.max(1, #line))
end

function Preview.schedule_sync()
  if state.sync_pending then
    return
  end
  state.sync_pending = true
  vim.schedule(function()
    state.sync_pending = false
    Preview.sync()
  end)
end

function Preview.sync()
  local active = state.active
  if not active then
    return
  end

  local anchor_row = get_anchor_row(active)
  if
    not anchor_row or anchor_row > vim.api.nvim_buf_line_count(active.buf)
  then
    Preview.clear()
    return
  end

  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) ~= active.buf then
    Preview.hide_img(active)
    return
  end
  active.win = win

  local vp = Viewport.get(win)
  if not vp or vp.avail_w < 1 or vp.avail_h < 1 then
    Preview.hide_img(active)
    return
  end

  local folded = vim.api.nvim_win_call(win, function()
    return vim.fn.foldclosed(anchor_row)
  end)
  if folded ~= -1 then
    Preview.hide_img(active)
    return
  end

  local cols, rows =
    fit_viewport(active.base_cols, active.base_rows, vp.avail_w, vp.avail_h)
  local did_redraw = false
  if active.virt_rows ~= rows then
    active.extmark_id =
      vim.api.nvim_buf_set_extmark(active.buf, NS, anchor_row - 1, 0, {
        id = active.extmark_id,
        virt_lines = blank_virt_lines(rows),
        virt_lines_above = false,
      })
    active.virt_rows = rows
    vim.cmd('redraw')
    did_redraw = true
  elseif active.last_anchor_row and active.last_anchor_row ~= anchor_row then
    vim.cmd('redraw')
    did_redraw = true
  end
  active.last_anchor_row = anchor_row
  if did_redraw then
    vp = Viewport.get(win)
    if not vp or vp.avail_w < 1 or vp.avail_h < 1 then
      Preview.hide_img(active)
      return
    end
  end

  local sp = anchor_screenpos(win, active.buf, anchor_row)

  if active.needs_reveal then
    active.needs_reveal = false
    if Config.auto_scroll() then
      local overflow = Viewport.needed_scroll(win, vp, anchor_row, rows, sp)
      if overflow ~= nil then
        local cursor = vim.api.nvim_win_get_cursor(win)
        if
          Viewport.scroll_down(win, vp, cursor[1], cursor[2] + 1, overflow)
        then
          vim.cmd('redraw')
          vp = Viewport.get(win)
          if not vp then
            Preview.hide_img(active)
            return
          end
          sp = anchor_screenpos(win, active.buf, anchor_row)
        end
      end
    end
  end

  if not sp or sp.row == 0 or sp.col == 0 then
    Preview.hide_img(active)
    return
  end

  local img_row = sp.row + 1
  local img_col = vp.left
  if img_row < vp.top or (img_row + rows - 1) > vp.bot then
    Preview.hide_img(active)
    return
  end

  if
    active.img_id
    and active.last_row == img_row
    and active.last_col == img_col
    and active.last_w == cols
    and active.last_h == rows
  then
    return
  end

  local img_opts = {
    row = img_row,
    col = img_col,
    width = cols,
    height = rows,
    zindex = IMAGE_ZINDEX,
  }
  if active.img_id and not pcall(vim.ui.img.set, active.img_id, img_opts) then
    Preview.hide_img(active)
  end
  if not active.img_id then
    local ok, id_or_err = pcall(vim.ui.img.set, active.png_data, img_opts)
    if not ok or not id_or_err then
      notify(
        'vim.ui.img.set failed: ' .. tostring(id_or_err),
        vim.log.levels.ERROR
      )
      Preview.clear()
      return
    end
    active.img_id = id_or_err
  end

  active.last_row, active.last_col, active.last_w, active.last_h =
    img_row, img_col, cols, rows
end

---@param buf integer
---@param target InlineViewTarget
---@param theme_json string
---@param layout_key string
---@param entry InlineViewCacheEntry
function Preview.apply(buf, target, theme_json, layout_key, entry)
  if
    not vim.api.nvim_buf_is_valid(buf)
    or target.anchor_row > vim.api.nvim_buf_line_count(buf)
  then
    return
  end

  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) ~= buf then
    return
  end

  local vp = Viewport.get(win)
  local avail_w = vp and math.max(1, vp.avail_w) or math.max(1, vim.o.columns)
  local avail_h = vp and math.max(1, vp.avail_h)
    or math.max(1, vim.o.lines - Viewport.ROW_MARGIN)
  local _, rows = fit_viewport(entry.cols, entry.rows, avail_w, avail_h)

  local prev = state.active
  local placeholder = state.placeholder
  local extmark_id = nil
  local should_reveal = true

  if prev and prev.buf == buf and prev.key == target.key then
    should_reveal = rows > prev.virt_rows
    Preview.hide_img(prev)
    if get_anchor_row(prev) == target.anchor_row then
      extmark_id = prev.extmark_id
    else
      delete_extmark(buf, prev.extmark_id)
    end
    Preview.clear_placeholder()
  else
    if
      placeholder
      and placeholder.buf == buf
      and placeholder.key == target.key
    then
      if get_anchor_row(placeholder) == target.anchor_row then
        extmark_id = placeholder.extmark_id
        state.placeholder = nil
      else
        Preview.clear_placeholder()
      end
    end
    Preview.clear()
  end

  extmark_id =
    vim.api.nvim_buf_set_extmark(buf, NS, target.anchor_row - 1, 0, {
      id = extmark_id,
      virt_lines = blank_virt_lines(rows),
      virt_lines_above = false,
    })

  state.active = {
    buf = buf,
    win = win,
    key = target.key,
    renderer = target.renderer,
    content = target.content,
    theme_json = theme_json,
    layout_key = layout_key,
    png_data = entry.data,
    base_cols = entry.cols,
    base_rows = entry.rows,
    extmark_id = extmark_id,
    virt_rows = rows,
    needs_reveal = should_reveal,
    last_anchor_row = target.anchor_row,
  }

  vim.cmd('redraw')
  Preview.sync()
end

return Preview
