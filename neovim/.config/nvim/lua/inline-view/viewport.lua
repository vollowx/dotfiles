local Viewport = {
  ROW_MARGIN = 1,
}

---@class InlineViewViewport
---@field info table
---@field top integer
---@field bot integer
---@field left integer
---@field avail_w integer
---@field avail_h integer

---@param win integer
---@return InlineViewViewport?
function Viewport.get(win)
  local info = vim.fn.getwininfo(win)[1]
  if not info then
    return nil
  end
  local winbar_offset = vim.wo[win].winbar ~= '' and 1 or 0
  local top = info.winrow + winbar_offset
  return {
    info = info,
    top = top,
    bot = top + info.height - 1,
    left = info.wincol + info.textoff,
    avail_w = info.width - info.textoff,
    avail_h = math.max(1, info.height - Viewport.ROW_MARGIN),
  }
end

---@param win integer
---@param vp InlineViewViewport
---@return integer
function Viewport.effective_scrolloff(win, vp)
  local so = vim.wo[win].scrolloff
  if so < 0 then
    so = vim.o.scrolloff
  end
  return math.max(0, math.min(so, math.floor((vp.info.height - 1) / 2)))
end

---@param win integer
---@param vp InlineViewViewport
---@param cur_row integer
---@param cur_col integer
---@param overflow integer
---@return boolean
function Viewport.scroll_down(win, vp, cur_row, cur_col, overflow)
  local so = Viewport.effective_scrolloff(win, vp)
  local want = overflow + so
  local min_need = math.max(0, overflow)
  if want <= 0 or min_need >= vp.info.height then
    return false
  end
  local mode = vim.api.nvim_get_mode().mode
  if mode:match('^no') or not mode:match('^[nivV\22]') then
    return false
  end
  local cur_sp = vim.fn.screenpos(win, cur_row, cur_col)
  if not cur_sp or cur_sp.row == 0 then
    return false
  end

  local max_scroll = math.max(0, cur_sp.row - vp.top - so)
  local target = math.min(want, max_scroll)
  if target <= 0 or target < min_need then
    return false
  end

  local step = target
  if vim.wo[win].wrap and not vim.wo[win].smoothscroll then
    local top_line = vp.info.topline
    local sum = 0
    step = 0
    while sum < target and top_line < cur_row do
      local lh = vim.api.nvim_win_text_height(win, {
        start_row = top_line - 1,
        end_row = top_line - 1,
      }).all
      if sum + lh > max_scroll then
        break
      end
      sum = sum + lh
      step = step + 1
      local fend = vim.api.nvim_win_call(win, function()
        return vim.fn.foldclosedend(top_line)
      end)
      top_line = fend ~= -1 and (fend + 1) or (top_line + 1)
    end
    if sum < min_need then
      return false
    end
  end

  if step <= 0 then
    return false
  end

  local saved_pos = vim.api.nvim_win_get_cursor(win)
  local ctrl_e = vim.api.nvim_replace_termcodes('<C-e>', true, false, true)
  vim.api.nvim_win_call(win, function()
    vim.cmd('keepjumps normal! ' .. step .. ctrl_e)
  end)
  if mode == 'i' and vim.api.nvim_get_mode().mode == 'i' then
    pcall(vim.api.nvim_win_set_cursor, win, saved_pos)
  end
  return true
end

---@param win integer
---@param vp InlineViewViewport
---@param anchor_row integer
---@param rows integer
---@param sp? { row: integer, col: integer }
---@return integer?
function Viewport.needed_scroll(win, vp, anchor_row, rows, sp)
  if sp and sp.row ~= 0 and sp.col ~= 0 then
    return (sp.row + rows) - vp.bot
  end
  local cur_row = vim.api.nvim_win_get_cursor(win)[1]
  if anchor_row <= cur_row then
    return nil
  end
  local cur_sp_top = vim.fn.screenpos(win, cur_row, 1)
  if not cur_sp_top or cur_sp_top.row == 0 then
    return nil
  end
  local pre_h = 1
  if anchor_row - 2 >= cur_row - 1 then
    pre_h = vim.api.nvim_win_text_height(win, {
      start_row = cur_row - 1,
      end_row = anchor_row - 2,
      start_vcol = 0,
    }).all
  end
  return (cur_sp_top.row + pre_h + rows) - vp.bot
end

return Viewport
