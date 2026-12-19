local M = {}

---@param renderer InlineViewRenderer
---@param py string
---@param layout InlineViewLayout
---@return table?
local function check_renderer(renderer, py, layout)
  local script = renderer.script()
  if vim.fn.filereadable(script) ~= 1 then
    vim.health.error(
      renderer.label .. ' renderer script not found: ' .. script
    )
    return nil
  end
  vim.health.ok(renderer.label .. ' renderer script: ' .. script)

  local cmd = renderer.probe_command(py, layout)
  local ok, res = pcall(function()
    return vim.system(cmd, { text = true }):wait(5000)
  end)
  if not ok then
    vim.health.error(
      'Failed to run '
        .. renderer.label
        .. ' renderer probe: '
        .. tostring(res)
    )
    return nil
  end
  if res.code ~= 0 then
    vim.health.error(
      renderer.label
        .. ' renderer probe failed: '
        .. (res.stderr and vim.trim(res.stderr) or '')
    )
    return nil
  end

  local decoded_ok, data = pcall(vim.json.decode, vim.trim(res.stdout or ''))
  if not decoded_ok or type(data) ~= 'table' then
    vim.health.error(
      'Invalid '
        .. renderer.label
        .. ' renderer probe output: '
        .. tostring(res.stdout)
    )
    return nil
  end

  local dep_ok, dep_msg = renderer.probe_status(data)
  if dep_ok then
    vim.health.ok(dep_msg)
  else
    vim.health.error(dep_msg)
  end
  return data
end

function M.check()
  vim.health.start('inline-view')

  local Cache = require('inline-view.cache')
  local Config = require('inline-view.config')
  local Renderers = require('inline-view.renderers')
  local Util = require('inline-view.util')

  local has_img = type(vim.ui) == 'table' and type(vim.ui.img) == 'table'
  if has_img then
    vim.health.ok('vim.ui.img is available')
  else
    vim.health.error('vim.ui.img is not available')
  end

  local layout = Config.layout('block')
  local inline_layout = Config.layout('inline')
  vim.health.info(
    string.format(
      'Config: auto_preview=%s auto_scroll=%s cache=%d/%d',
      tostring(Config.auto_preview()),
      tostring(Config.auto_scroll()),
      #Cache.order,
      Config.max_cache()
    )
  )
  vim.health.info(
    string.format(
      'Layout: bond_rows=%s inline_bond_rows=%s pad=%s scale=%s cols=%d..%d rows=%d..%d',
      Util.fmt_num(layout.bond_rows),
      Util.fmt_num(inline_layout.bond_rows),
      Util.fmt_num(layout.pad),
      layout.scale and Util.fmt_num(layout.scale) or 'auto',
      layout.min_cols,
      layout.max_cols,
      layout.min_rows,
      layout.max_rows
    )
  )

  local py = Config.python()
  if vim.fn.executable(py) ~= 1 then
    vim.health.error('Python executable not found: ' .. py)
    return
  end
  vim.health.ok('Python executable: ' .. py)

  local cell_data = nil
  for _, renderer in ipairs(Renderers.list) do
    local data = check_renderer(renderer, py, layout)
    if data and not cell_data then
      cell_data = data
    end
  end

  if cell_data then
    vim.health.info(
      string.format(
        'Cell size: %s x %s px (%s)',
        tostring(cell_data.cell_w),
        tostring(cell_data.cell_h),
        tostring(cell_data.cell_source)
      )
    )
    if cell_data.cell_source == 'fallback' then
      vim.health.warn(
        '/dev/tty TIOCGWINSZ unavailable (common in WSL/tmux/SSH); set cell_width & cell_height in vim.g.inline_view_layout if aspect looks off'
      )
    end
  end
end

return M
