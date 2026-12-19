-- Utilities

---@param v any
---@return boolean
local function is_pos_finite(v)
  return type(v) == 'number' and v > 0 and v == v and v ~= math.huge
end

---@param v number
---@return string
local function fmt_num(v)
  if v == 0 then
    return '0'
  end
  local s = string.format('%.6f', v):gsub('0+$', ''):gsub('%.$', '')
  if s == '' or s == '0' then
    return tostring(v)
  end
  return s
end

local warned_msgs = {}

---@param id string
---@param msg string
local function warn_once(id, msg)
  if warned_msgs[id] ~= msg then
    warned_msgs[id] = msg
    vim.notify('[inline-view] ' .. msg, vim.log.levels.WARN)
  end
end

---@param id string
local function clear_warn(id)
  warned_msgs[id] = nil
end

---@param msg string
---@param level? integer
local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO)
end

---@param s? string
---@param fallback string
---@return string
local function non_empty(s, fallback)
  if s and s ~= '' then
    local trimmed = vim.trim(s)
    if trimmed ~= '' then
      return trimmed
    end
  end
  return fallback
end

return {
  is_pos_finite = is_pos_finite,
  fmt_num = fmt_num,
  warn_once = warn_once,
  clear_warn = clear_warn,
  notify = notify,
  non_empty = non_empty,
}
