local Cache = require('inline-view.cache')
local Config = require('inline-view.config')
local Preview = require('inline-view.preview')
local Renderer = require('inline-view.renderer')
local Util = require('inline-view.util')

local state = require('inline-view.state')
local notify = Util.notify

local DEBOUNCE_MOVE_MS = 40
local DEBOUNCE_EDIT_MS = 150
local AUGROUP = vim.api.nvim_create_augroup('InlineView', { clear = true })

vim.api.nvim_create_autocmd(
  { 'CursorMoved', 'CursorMovedI', 'BufEnter', 'WinEnter' },
  {
    group = AUGROUP,
    callback = function()
      Renderer.update_cursor(DEBOUNCE_MOVE_MS, false)
    end,
  }
)

vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
  group = AUGROUP,
  callback = function()
    Renderer.update_cursor(DEBOUNCE_EDIT_MS, false)
  end,
})

vim.api.nvim_create_autocmd('WinScrolled', {
  group = AUGROUP,
  callback = function()
    if state.active then
      Preview.schedule_sync()
    end
  end,
})

vim.api.nvim_create_autocmd({ 'BufLeave', 'BufWipeout' }, {
  group = AUGROUP,
  callback = function(args)
    if
      (state.active and args.buf == state.active.buf)
      or (state.placeholder and args.buf == state.placeholder.buf)
    then
      Preview.clear()
    end
  end,
})

vim.api.nvim_create_autocmd('WinClosed', {
  group = AUGROUP,
  callback = function(args)
    local win_id = tonumber(args.match)
    if
      (state.active and win_id == state.active.win)
      or (state.placeholder and win_id == state.placeholder.win)
    then
      Preview.clear()
    end
  end,
})

vim.api.nvim_create_autocmd('VimResized', {
  group = AUGROUP,
  callback = function()
    if state.active then
      Preview.hide_img(state.active)
      Preview.schedule_sync()
    end
  end,
})

vim.api.nvim_create_autocmd('ColorScheme', {
  group = AUGROUP,
  callback = function()
    Cache.clear()
    Renderer.update_cursor(0, false)
  end,
})

vim.api.nvim_create_autocmd('OptionSet', {
  group = AUGROUP,
  pattern = 'background',
  callback = function()
    Cache.clear()
    Renderer.update_cursor(0, false)
  end,
})

vim.api.nvim_create_autocmd('VimLeavePre', {
  group = AUGROUP,
  callback = Preview.clear,
})

local function toggle_auto_preview()
  local enable = not Config.auto_preview()
  vim.g.inline_view_auto_preview = enable
  if enable then
    notify('Auto preview enabled')
    Renderer.update_cursor(0, false)
  else
    Preview.clear()
    notify('Auto preview disabled')
  end
end

return {
  ---@param opts { bang: boolean }
  initialize = function(opts)
    require('inline-view.installer').run(opts)
  end,
  preview = Renderer.manual_preview,
  close = Preview.clear,
  toggle = toggle_auto_preview,
}
