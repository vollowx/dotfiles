local Util = require('inline-view.util')

local fmt_num = Util.fmt_num

local EXIT_CODE = {
  NO_INPUT = 1,
  INVALID_SMILES = 3,
  MISSING_RDKIT = 4,
}

local Smiles = {
  name = 'smiles',
  label = 'SMILES',
  hint = 'a ```smiles block or inline smiles span',
  invalid_text = 'invalid smiles',
  invalid_hl = 'DiagnosticError',
  invalid_error_label = 'Invalid SMILES',
  render_error_label = 'RDKit render failed',
  verify_code = 'from rdkit import Chem; from rdkit.Chem.Draw import rdMolDraw2D',
}

---@param layout InlineViewLayout
---@return string[]
local function cell_args(layout)
  if not (layout.cell_width and layout.cell_height) then
    return {}
  end
  return {
    '--cell-width',
    fmt_num(layout.cell_width),
    '--cell-height',
    fmt_num(layout.cell_height),
  }
end

---@param layout InlineViewLayout
---@return string[]
local function layout_args(layout)
  local args = {
    '--bond-rows',
    fmt_num(layout.bond_rows),
    '--pad',
    fmt_num(layout.pad),
    '--min-cols',
    tostring(layout.min_cols),
    '--min-rows',
    tostring(layout.min_rows),
    '--max-cols',
    tostring(layout.max_cols),
    '--max-rows',
    tostring(layout.max_rows),
  }
  vim.list_extend(args, cell_args(layout))
  if layout.scale then
    args[#args + 1] = '--scale'
    args[#args + 1] = fmt_num(layout.scale)
  end
  return args
end

---@return string
function Smiles.script()
  return vim.g.inline_view_smiles_script
    or (vim.fn.stdpath('config') .. '/scripts/smiles_to_png.py')
end

---@param py string
---@param out_path string
---@param theme_json string
---@param layout InlineViewLayout
---@return string[]
function Smiles.command(py, out_path, theme_json, layout)
  local cmd = { py, Smiles.script(), out_path, '--theme', theme_json }
  vim.list_extend(cmd, layout_args(layout))
  return cmd
end

---@param py string
---@param layout InlineViewLayout
---@return string[]
function Smiles.probe_command(py, layout)
  local cmd = { py, Smiles.script(), '--probe' }
  vim.list_extend(cmd, cell_args(layout))
  return cmd
end

---@param code integer
---@return 'invalid'|'missing_dependency'|'error'
function Smiles.classify_exit(code)
  if code == EXIT_CODE.NO_INPUT or code == EXIT_CODE.INVALID_SMILES then
    return 'invalid'
  end
  if code == EXIT_CODE.MISSING_RDKIT then
    return 'missing_dependency'
  end
  return 'error'
end

---@return string
function Smiles.missing_dependency_message()
  return 'RDKit is not installed. Run :InlineView init to install it.'
end

---@param data table
---@return boolean ok, string message
function Smiles.probe_status(data)
  if data.rdkit then
    return true, 'RDKit is available'
  end
  return false, 'RDKit is not installed: run :InlineView init'
end

---@param lang string
---@return boolean
local function is_smiles_lang(lang)
  return lang == 'smiles' or lang:match('^smiles%s') ~= nil
end

---@param line string
---@return string? fence_char, integer? fence_len, string? info
local function match_open_fence(line)
  local fence, info = line:match('^%s*(```+)%s*(.-)%s*$')
  if not fence then
    fence, info = line:match('^%s*(~~~+)%s*(.-)%s*$')
  end
  if not fence then
    return nil, nil, nil
  end
  local fence_char = fence:sub(1, 1)
  -- Per CommonMark, backtick fence info strings cannot contain backticks.
  if fence_char == '`' and info:find('`', 1, true) then
    return nil, nil, nil
  end
  return fence_char, #fence, info
end

---@param line string
---@param fence_char string
---@param fence_len integer
---@return boolean
local function is_closing_fence(line, fence_char, fence_len)
  local closing = line:match('^%s*(' .. fence_char .. '+)%s*$')
  return closing ~= nil and #closing >= fence_len
end

---@param buf integer
---@param open_row integer
---@param close_row integer
---@return string?
local function read_block_smiles(buf, open_row, close_row)
  local raw_lines =
    vim.api.nvim_buf_get_lines(buf, open_row, close_row - 1, false)
  local body = {}
  for _, raw in ipairs(raw_lines) do
    local trimmed = vim.trim(raw)
    -- Only skip lines starting with '#' or '//' so triple bonds (e.g. CC#N) stay intact.
    if
      trimmed ~= ''
      and not trimmed:match('^#')
      and not trimmed:match('^//')
    then
      body[#body + 1] = trimmed
    end
  end
  return #body > 0 and table.concat(body, '\n') or nil
end

---@param line string
---@return { s: integer, e: integer, smiles: string }[]
local function scan_inline_smiles(line)
  local spans = {}
  local pos = 1
  while pos <= #line do
    local s = line:find('`', pos, true)
    if not s then
      break
    end
    local tick_end = s
    while tick_end < #line and line:sub(tick_end + 1, tick_end + 1) == '`' do
      tick_end = tick_end + 1
    end
    if tick_end ~= s then
      pos = tick_end + 1
    else
      local e = line:find('`', s + 1, true)
      if not e then
        break
      end
      local close_end = e
      while
        close_end < #line and line:sub(close_end + 1, close_end + 1) == '`'
      do
        close_end = close_end + 1
      end
      if close_end ~= e then
        pos = close_end + 1
      else
        local inner = line:sub(s + 1, e - 1)
        local smi = inner:match('^smiles:%s*(.-)%s*$')
        if smi and smi ~= '' then
          spans[#spans + 1] = { s = s, e = e, smiles = smi }
        end
        pos = e + 1
      end
    end
  end
  return spans
end

---@param buf integer
---@return InlineViewTarget?
function Smiles.parse_at_cursor(buf)
  local win = vim.api.nvim_get_current_win()
  local cursor = vim.api.nvim_win_get_cursor(win)
  local cur_row, cur_col = cursor[1], cursor[2] + 1
  local line_count = vim.api.nvim_buf_line_count(buf)
  local upto = vim.api.nvim_buf_get_lines(buf, 0, cur_row, false)

  local in_fence = false
  local fence_char, fence_len, fence_lang, open_row = nil, 0, '', nil
  local block_match = nil

  for i = 1, cur_row do
    local line = upto[i] or ''
    if not in_fence then
      local fc, fl, info = match_open_fence(line)
      if fc and fl and info then
        in_fence = true
        fence_char, fence_len, fence_lang, open_row = fc, fl, info, i
      end
    elseif fence_char and is_closing_fence(line, fence_char, fence_len) then
      if i == cur_row and is_smiles_lang(fence_lang) then
        block_match = { open_row = open_row, close_row = i }
      end
      in_fence = false
      fence_char, fence_len, fence_lang, open_row = nil, 0, '', nil
    end
  end

  if in_fence then
    if not is_smiles_lang(fence_lang) or not fence_char then
      return nil
    end
    local rest = vim.api.nvim_buf_get_lines(buf, cur_row, line_count, false)
    for offset, line in ipairs(rest) do
      if is_closing_fence(line, fence_char, fence_len) then
        block_match = { open_row = open_row, close_row = cur_row + offset }
        break
      end
    end
    if not block_match then
      return nil
    end
  end

  if block_match then
    local content =
      read_block_smiles(buf, block_match.open_row, block_match.close_row)
    if not content then
      return nil
    end
    return {
      key = buf .. ':block:' .. block_match.open_row,
      anchor_row = block_match.close_row,
      renderer = Smiles.name,
      content = content,
      kind = 'block',
    }
  end

  local cur_line = upto[cur_row] or ''
  for idx, span in ipairs(scan_inline_smiles(cur_line)) do
    if cur_col >= span.s and cur_col <= span.e then
      return {
        key = buf .. ':inline:' .. cur_row .. ':' .. idx,
        renderer = Smiles.name,
        anchor_row = cur_row,
        content = span.smiles,
        kind = 'inline',
      }
    end
  end
  return nil
end

return Smiles
