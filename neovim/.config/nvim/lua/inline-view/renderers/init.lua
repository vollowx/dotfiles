local Smiles = require('inline-view.renderers.smiles')

---@class InlineViewTarget
---@field key string
---@field anchor_row integer
---@field renderer string
---@field content string
---@field kind 'block'|'inline'

---@class InlineViewRenderer
---@field name string
---@field label string
---@field hint string
---@field invalid_text string
---@field invalid_hl string
---@field invalid_error_label string
---@field render_error_label string
---@field script fun(): string
---@field command fun(py: string, out_path: string, theme_json: string, layout: InlineViewLayout): string[]
---@field probe_command fun(py: string, layout: InlineViewLayout): string[]
---@field classify_exit fun(code: integer): 'invalid'|'missing_dependency'|'error'
---@field missing_dependency_message fun(): string
---@field probe_status fun(data: table): boolean, string
---@field parse_at_cursor fun(buf: integer): InlineViewTarget?

local Renderers = {
  ---@type InlineViewRenderer[]
  list = {},
  ---@type table<string, InlineViewRenderer>
  by_name = {},
}

---@param renderer InlineViewRenderer
local function register(renderer)
  Renderers.list[#Renderers.list + 1] = renderer
  Renderers.by_name[renderer.name] = renderer
end

register(Smiles)

---@param buf integer
---@return InlineViewTarget?
function Renderers.target_at_cursor(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return nil
  end
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) ~= buf then
    return nil
  end

  for _, renderer in ipairs(Renderers.list) do
    local target = renderer.parse_at_cursor(buf)
    if target then
      return target
    end
  end
  return nil
end

---@return string
function Renderers.no_target_message()
  local hints = {}
  for _, renderer in ipairs(Renderers.list) do
    if renderer.hint then
      hints[#hints + 1] = renderer.hint
    end
  end
  return 'Cursor is not on ' .. table.concat(hints, ' or ')
end

return Renderers
