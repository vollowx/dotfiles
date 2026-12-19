local Util = require('inline-view.util')

local is_pos_finite = Util.is_pos_finite
local fmt_num = Util.fmt_num
local warn_once = Util.warn_once
local clear_warn = Util.clear_warn

local VENV_DIR = vim.fn.stdpath('data') .. '/smiles-venv'
local VENV_PY = VENV_DIR .. '/bin/python'

local DEFAULTS = {
  max_cache = 32,
  bond_rows = 2,
  pad = 1,
  min_cols = 4,
  min_rows = 2,
  max_cols = 80,
  max_rows = 28,
}

---@param v any
---@return boolean
local function is_non_neg_finite(v)
  return type(v) == 'number' and v >= 0 and v == v and v ~= math.huge
end

---@param v any
---@param fallback number
---@param warn_id string
---@param label string
---@param validate fun(value: any): boolean
---@param message string
---@param normalize? fun(value: number): number
---@return number
local function check_number(
  v,
  fallback,
  warn_id,
  label,
  validate,
  message,
  normalize
)
  if v == nil then
    clear_warn(warn_id)
    return fallback
  end
  if validate(v) then
    clear_warn(warn_id)
    return normalize and normalize(v) or v
  end
  warn_once(warn_id, label .. ' ' .. message .. '; using default')
  return fallback
end

---@param v any
---@param fallback number
---@param warn_id string
---@param label string
---@return number
local function check_pos_num(v, fallback, warn_id, label)
  return check_number(
    v,
    fallback,
    warn_id,
    label,
    is_pos_finite,
    'must be a positive number'
  )
end

---@param v any
---@param fallback number
---@param warn_id string
---@param label string
---@return number
local function check_non_neg_num(v, fallback, warn_id, label)
  return check_number(
    v,
    fallback,
    warn_id,
    label,
    is_non_neg_finite,
    'must be a non-negative number',
    function(n)
      return n == 0 and 0 or n
    end
  )
end

---@param v any
---@param fallback integer
---@param warn_id string
---@param label string
---@return integer
local function check_pos_int(v, fallback, warn_id, label)
  return check_number(v, fallback, warn_id, label, function(n)
    return is_pos_finite(n) and n >= 1
  end, 'must be an integer >= 1', math.floor)
end

---@class InlineViewLayout
---@field cell_width? number
---@field cell_height? number
---@field bond_rows number
---@field inline_bond_rows number
---@field scale? number
---@field pad number
---@field min_cols integer
---@field min_rows integer
---@field max_cols integer
---@field max_rows integer
---@field key string

local Config = {}

---@return boolean
function Config.auto_preview()
  return vim.g.inline_view_auto_preview ~= false
end

---@return boolean
function Config.auto_scroll()
  return vim.g.inline_view_auto_scroll ~= false
end

---@return integer
function Config.max_cache()
  return check_pos_int(
    vim.g.inline_view_max_cache,
    DEFAULTS.max_cache,
    'max_cache',
    'vim.g.inline_view_max_cache'
  )
end

---@param kind? 'block'|'inline'
---@return InlineViewLayout
function Config.layout(kind)
  local raw = vim.g.inline_view_layout
  if raw ~= nil and type(raw) ~= 'table' then
    warn_once(
      'layout.type',
      'vim.g.inline_view_layout must be a table; using defaults'
    )
    raw = {}
  else
    clear_warn('layout.type')
    raw = raw or {}
  end

  local cell_w, cell_h = nil, nil
  if raw.cell_width ~= nil or raw.cell_height ~= nil then
    if is_pos_finite(raw.cell_width) and is_pos_finite(raw.cell_height) then
      cell_w, cell_h = raw.cell_width, raw.cell_height
      clear_warn('layout.cell')
    else
      warn_once(
        'layout.cell',
        'vim.g.inline_view_layout cell_width and cell_height must both be positive numbers; falling back to auto-detect'
      )
    end
  else
    clear_warn('layout.cell')
  end

  local bond_rows = check_pos_num(
    raw.bond_rows,
    DEFAULTS.bond_rows,
    'layout.bond_rows',
    'vim.g.inline_view_layout.bond_rows'
  )
  local inline_bond_rows = check_pos_num(
    raw.inline_bond_rows,
    bond_rows,
    'layout.inline_bond_rows',
    'vim.g.inline_view_layout.inline_bond_rows'
  )
  local eff_bond_rows = kind == 'inline' and inline_bond_rows or bond_rows

  local scale = nil
  if raw.scale ~= nil then
    if is_pos_finite(raw.scale) then
      scale = raw.scale
      clear_warn('layout.scale')
    else
      warn_once(
        'layout.scale',
        'vim.g.inline_view_layout.scale must be a positive number; using auto'
      )
    end
  else
    clear_warn('layout.scale')
  end

  local pad = check_non_neg_num(
    raw.pad,
    DEFAULTS.pad,
    'layout.pad',
    'vim.g.inline_view_layout.pad'
  )

  local max_cols = check_pos_int(
    raw.max_cols,
    DEFAULTS.max_cols,
    'layout.max_cols',
    'vim.g.inline_view_layout.max_cols'
  )
  local max_rows = check_pos_int(
    raw.max_rows,
    DEFAULTS.max_rows,
    'layout.max_rows',
    'vim.g.inline_view_layout.max_rows'
  )
  local min_cols = math.min(
    check_pos_int(
      raw.min_cols,
      DEFAULTS.min_cols,
      'layout.min_cols',
      'vim.g.inline_view_layout.min_cols'
    ),
    max_cols
  )
  local min_rows = math.min(
    check_pos_int(
      raw.min_rows,
      DEFAULTS.min_rows,
      'layout.min_rows',
      'vim.g.inline_view_layout.min_rows'
    ),
    max_rows
  )

  local key = table.concat({
    cell_w and fmt_num(cell_w) or 'auto',
    cell_h and fmt_num(cell_h) or 'auto',
    fmt_num(eff_bond_rows),
    scale and fmt_num(scale) or 'auto',
    fmt_num(pad),
    min_cols,
    min_rows,
    max_cols,
    max_rows,
  }, ':')

  return {
    cell_width = cell_w,
    cell_height = cell_h,
    bond_rows = eff_bond_rows,
    inline_bond_rows = inline_bond_rows,
    scale = scale,
    pad = pad,
    min_cols = min_cols,
    min_rows = min_rows,
    max_cols = max_cols,
    max_rows = max_rows,
    key = key,
  }
end

---@return string
function Config.system_python()
  return vim.fn.executable('python3') == 1 and 'python3' or 'python'
end

---@return string
function Config.venv_dir()
  return VENV_DIR
end

---@return string
function Config.venv_py()
  return VENV_PY
end

---@return string
function Config.python()
  if vim.g.inline_view_python then
    return vim.g.inline_view_python
  end
  if vim.fn.executable(VENV_PY) == 1 then
    return VENV_PY
  end
  return Config.system_python()
end

return Config
