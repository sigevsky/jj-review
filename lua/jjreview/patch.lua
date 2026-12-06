-- Build a full-context unified patch. Rows shown to Neovim and rows in the
-- target file are 1-based. An extmark span starts at a 0-based buffer row.
local inline = require('jjreview.inline')
local M = {}

local function split(text)
  local lines = vim.split(text, '\n', { plain = true })
  if lines[#lines] == '' then table.remove(lines) end
  return lines
end

function M.build(before, after)
  before, after = before:gsub('\r\n', '\n'), after:gsub('\r\n', '\n')
  local old, new = split(before), split(after)
  local patch = { lines = {}, target = {}, removed = {}, spans = {}, hunks = {}, inline = {} }
  local budget = { bytes = 128 * 1024 }
  local cursor = 1
  local function append(text, row)
    patch.lines[#patch.lines + 1] = text
    patch.target[#patch.lines] = row
  end
  local function context(stop)
    while cursor < stop do
      append(new[cursor], cursor)
      cursor = cursor + 1
    end
  end
  local function mark(count, sign)
    if count > 0 then
      table.insert(patch.spans, { row = #patch.lines, count = count, sign = sign })
    end
  end
  for _, hunk in ipairs(vim.text.diff(before, after, { result_type = 'indices', algorithm = 'histogram' })) do
    local a, removed, b, added = unpack(hunk)
    -- A zero-length range points *before* the insertion/deletion point.
    local start = added == 0 and b + 1 or b
    context(start)
    table.insert(patch.hunks, #patch.lines + 1)
    mark(removed, '-')
    for i = a, a + removed - 1 do
      append(old[i], math.max(1, math.min(start, #new)))
      patch.removed[#patch.lines] = i
    end
    mark(added, '+')
    context(start + added)
    inline.mark(patch, patch.hunks[#patch.hunks], removed, added, budget)
  end
  context(#new + 1)
  return patch
end

return M
