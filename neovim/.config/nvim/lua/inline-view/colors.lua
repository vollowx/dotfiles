local Util = require('inline-view.util')

local warn_once = Util.warn_once
local clear_warn = Util.clear_warn

local ENTRIES = {
  { key = 'fg', groups = { 'Normal' } },
  { key = 'O', groups = { 'DiagnosticError', 'ErrorMsg', 'Error' } },
  { key = 'N', groups = { 'Function', 'DiagnosticInfo', 'Identifier' } },
  { key = 'S', groups = { 'DiagnosticWarn', 'WarningMsg', 'Type' } },
  { key = 'P', groups = { 'Number', 'Constant', 'Special' } },
  { key = 'F', groups = { 'String', 'DiagnosticOk' } },
  { key = 'Cl', groups = { 'String', 'DiagnosticOk' } },
  { key = 'Br', groups = { 'Special', 'Constant', 'DiagnosticError' } },
  { key = 'I', groups = { 'Keyword', 'Statement', 'PreProc' } },
}

local Colors = {}

---@param name string
---@return string?
local function hl_fg(name)
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  if not ok or type(hl) ~= 'table' then
    return nil
  end
  local color = hl.reverse and hl.bg or hl.fg
  return color and string.format('#%06x', color) or nil
end

---@param groups string[]
---@return string?
local function first_fg(groups)
  for _, name in ipairs(groups) do
    local fg = hl_fg(name)
    if fg then
      return fg
    end
  end
  return nil
end

---Returns a deterministically serialized JSON object so cache keys never churn.
---@return string
function Colors.encode()
  local overrides = vim.g.inline_view_colors
  if overrides ~= nil and type(overrides) ~= 'table' then
    warn_once(
      'colors.type',
      'vim.g.inline_view_colors must be a table mapping element keys to #rrggbb strings'
    )
    overrides = {}
  else
    clear_warn('colors.type')
    overrides = overrides or {}
  end

  local parts = {}
  for _, entry in ipairs(ENTRIES) do
    local key = entry.key
    local hex = nil
    local ov = overrides[key]
    if ov ~= nil then
      if type(ov) == 'string' and ov:match('^#%x%x%x%x%x%x$') then
        hex = ov:lower()
        clear_warn('colors.' .. key)
      else
        warn_once(
          'colors.' .. key,
          'vim.g.inline_view_colors.'
            .. key
            .. ' must be a #rrggbb hex string; ignoring'
        )
      end
    else
      clear_warn('colors.' .. key)
    end
    hex = hex or first_fg(entry.groups)
    if hex then
      parts[#parts + 1] = string.format('%q:%q', key, hex)
    end
  end
  return '{' .. table.concat(parts, ',') .. '}'
end

return Colors
