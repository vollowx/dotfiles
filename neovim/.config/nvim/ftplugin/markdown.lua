if vim.fn.exists(':InlineView') ~= 2 then
  return
end

require('inline-view')
