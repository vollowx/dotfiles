-- NOTE: Completely written by LLMs.

if vim.g.loaded_inline_view then
  return
end

if vim.fn.has('nvim-0.13') ~= 1 then
  vim.notify(
    'inline-view is disabled. Neovim 0.13 or newer is required',
    vim.log.levels.ERROR
  )
  return
end

vim.g.loaded_inline_view = true

---@type table<string, string>
local subcommands = {
  init = 'initialize',
  preview = 'preview',
  close = 'close',
  toggle = 'toggle',
}

vim.api.nvim_create_user_command('InlineView', function(opts)
  local subcommand_key = opts.fargs[1]
  local method = subcommands[subcommand_key]
  if not method then
    vim.notify(
      'InlineView: unknown subcommand: ' .. tostring(subcommand_key),
      vim.log.levels.ERROR
    )
    return
  end
  require('inline-view')[method](opts)
end, {
  nargs = '+',
  bang = true,
  desc = 'Inline molecule previews',
  complete = function(arg_lead, cmdline)
    if cmdline:match("^['<,'>]*InlineView!?%s+%S*$") then
      local keys = vim.tbl_keys(subcommands)
      table.sort(keys)
      return vim.tbl_filter(function(key)
        return key:find(arg_lead, 1, true) == 1
      end, keys)
    end
    return {}
  end,
})
