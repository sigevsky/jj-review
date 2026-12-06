-- Refine line replacements without changing their display order or raw-file map.
-- Diff one character per line, then translate the result back to byte columns.
local M = {}
local function tokenize(line)
  local chars = vim.fn.split(line, '\\zs') -- keeps combining marks with their base
  local offsets = { 0 }
  for i, c in ipairs(chars) do offsets[i + 1] = offsets[i] + #c end
  return table.concat(chars, '\n') .. '\n', offsets
end

local function pair(patch, left, right, budget)
  local a, b = patch.lines[left], patch.lines[right]
  local size = #a + #b
  if a == '' or b == '' or size > 2048 or size > budget.bytes then return end
  budget.bytes = budget.bytes - size
  local old, x = tokenize(a)
  local new, y = tokenize(b)
  local edits = vim.text.diff(old, new, { result_type = 'indices', algorithm = 'minimal' })
  local changed = 0
  for _, e in ipairs(edits) do changed = changed + e[2] + e[4] end
  -- Unrelated lines already have a full-line tint; scattered emphasis is noise.
  if changed > (#x + #y - 2) * 0.75 then return end
  local function span(row, offsets, start, count)
    if count > 0 then
      table.insert(patch.inline, { row - 1, offsets[start], offsets[start + count] })
    end
  end
  for _, e in ipairs(edits) do
    span(left, x, e[1], e[2]); span(right, y, e[3], e[4])
  end
end

function M.mark(patch, first, removed, added, budget)
  if removed == 0 or added == 0 or removed + added > 60 or budget.bytes <= 0 then return end
  local next_row = first + removed
  if removed == added then
    for i = 0, removed - 1 do pair(patch, first + i, next_row + i, budget) end
  else
    -- Ask Neovim to align unequal replacement blocks before comparing characters.
    local bytes = 0
    for i = first, next_row + added - 1 do bytes = bytes + #patch.lines[i] + 1 end
    if bytes > math.min(8192, budget.bytes) then return end
    budget.bytes = budget.bytes - bytes
    local a = table.concat(patch.lines, '\n', first, next_row - 1) .. '\n'
    local b = table.concat(patch.lines, '\n', next_row, next_row + added - 1) .. '\n'
    for _, e in ipairs(vim.text.diff(a, b, { result_type = 'indices', linematch = 60 })) do
      if e[2] == e[4] then
        for i = 0, e[2] - 1 do pair(patch, first + e[1] - 1 + i, next_row + e[3] - 1 + i, budget) end
      end
    end
  end
end
return M
