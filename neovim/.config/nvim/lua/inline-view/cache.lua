local Config = require('inline-view.config')

---@class InlineViewCacheEntry
---@field data string
---@field cols integer
---@field rows integer

local Cache = {
  ---@type table<string, InlineViewCacheEntry>
  items = {},
  ---@type string[] oldest at index 1, newest at #order
  order = {},
}

---@param key string
local function cache_remove_from_order(key)
  for i, k in ipairs(Cache.order) do
    if k == key then
      table.remove(Cache.order, i)
      return
    end
  end
end

---@param key string
---@return InlineViewCacheEntry?
function Cache.get(key)
  local entry = Cache.items[key]
  if not entry then
    return nil
  end
  cache_remove_from_order(key)
  Cache.order[#Cache.order + 1] = key
  return entry
end

---@param key string
---@param data string
---@param cols integer
---@param rows integer
function Cache.put(key, data, cols, rows)
  cache_remove_from_order(key)
  Cache.items[key] = {
    data = data,
    cols = cols,
    rows = rows,
  }
  Cache.order[#Cache.order + 1] = key
  local limit = Config.max_cache()
  while #Cache.order > limit do
    local oldest = table.remove(Cache.order, 1)
    Cache.items[oldest] = nil
  end
end

function Cache.clear()
  Cache.items = {}
  Cache.order = {}
end

---@param renderer string
---@param theme_json string
---@param layout_key string
---@param content string
---@return string
function Cache.key(renderer, theme_json, layout_key, content)
  return renderer
    .. '\0'
    .. theme_json
    .. '\0'
    .. layout_key
    .. '\0'
    .. content
end

return Cache
