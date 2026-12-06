local M = {}

local function endings(text)
  if not text:find('\n', 1, true) then return nil end
  if not text:find('\r\n', 1, true) then return 'LF' end
  if text:sub(1, 1) == '\n' or text:find('[^\r]\n') then return 'mixed' end
  return 'CRLF'
end

-- Both renderers display logical lines and cannot by themselves expose these changes.
function M.describe(entry, file)
  local notes = {}
  local before, after = file.before, file.after
  local old, new = endings(before), endings(after)
  if old and new and old ~= new then
    table.insert(notes, 'Line endings: ' .. old .. ' → ' .. new)
  elseif old == 'mixed' and new == old and before ~= after and before:gsub('\r\n', '\n') == after:gsub('\r\n', '\n') then
    table.insert(notes, 'Mixed line endings changed')
  end
  if before ~= '' and after ~= '' and (before:sub(-1) == '\n') ~= (after:sub(-1) == '\n') then
    table.insert(notes, after:sub(-1) == '\n' and 'Final newline added' or 'Final newline removed')
  end
  if entry.mode == '-x' then table.insert(notes, 'Executable bit added') end
  if entry.mode == 'x-' then table.insert(notes, 'Executable bit removed') end
  if entry.status == 'R' then table.insert(notes, 'Renamed') end
  if entry.status == 'C' then table.insert(notes, 'Copied') end
  if entry.status == 'A' then table.insert(notes, after == '' and 'Empty file added' or 'Added file') end
  if entry.status == 'D' and before == '' then table.insert(notes, 'Empty file deleted') end
  if file.modified then table.insert(notes, 'Includes unsaved edits') end
  return table.concat(notes, ' · ')
end

return M
