-- All jj invocations use argv (not a shell). JSON-encoded paths and subjects
-- can contain tabs, quotes or newlines without breaking the record framing.
local M = {}

local function run(root, args, immutable)
  local cmd = { 'jj', '--no-pager', '--color=never' }
  if immutable then cmd[#cmd + 1] = '--ignore-working-copy' end
  vim.list_extend(cmd, args)
  local result = vim.system(cmd, { cwd = root }):wait()
  if result.code == 0 then return result.stdout end
  vim.notify(vim.trim(result.stderr), vim.log.levels.ERROR)
end

function M.root()
  if vim.fn.executable('jj') == 0 then
    vim.notify('jj not found on PATH', vim.log.levels.ERROR)
    return
  end
  local out = run(nil, { 'workspace', 'root' }, true)
  if out then return (out:gsub('\r?\n$', '')) end
end

function M.resolve(root, rev)
  return run(root, { 'log', '--no-graph', '-r', 'exactly((' .. rev .. '),1)', '-T', 'commit_id' })
end

local files_template = [[status_char ++ "\t" ++ json(source.path()) ++ "\t" ++ json(target.path()) ++ "\t" ++ if(source.executable(), "x", "-") ++ if(target.executable(), "x", "-") ++ "\n"]]
function M.files(root, base, target)
  local out = run(root, { 'diff', '--from', base, '--to', target or '@', '-T', files_template }, target ~= nil)
  if not out then return end
  local entries = {}
  for line in out:gmatch('[^\n]+') do
    local status, old, new, mode = line:match('^(.)\t([^\t]+)\t([^\t]+)\t([x-][x-])$')
    entries[#entries + 1] = { status = status, old = vim.json.decode(old), path = vim.json.decode(new), mode = mode }
  end
  return entries
end

local log_template = [[commit_id ++ "\t" ++ parents.map(|p| p.commit_id()).join(",") ++ "\t" ++ change_id.shortest(8) ++ "\t" ++ json(description.first_line()) ++ "\n"]]
function M.changes(root, base)
  local revisions = ('((%s)..@) ~ empty()'):format(base)
  local out = run(root, { 'log', '--no-graph', '--reversed', '-r', revisions, '-T', log_template })
  if not out then return end
  local changes = {}
  for line in out:gmatch('[^\n]+') do
    local id, parents, change, subject = line:match('^(%x+)\t([^\t]+)\t([^\t]+)\t(.+)$')
    local text = vim.json.decode(subject)
    changes[#changes + 1] = {
      id = id, parent = parents:match('^[^,]+'), merge = parents:find(',', 1, true) ~= nil,
      change = change, subject = text ~= '' and text or '(no description)',
    }
  end
  return changes
end

local function blob(root, rev, path)
  -- jj double-quoted literals support byte escapes, not JSON's \u or \b.
  local literal = path:gsub('[%c\\"]', function(char) return ('\\x%02x'):format(char:byte()) end)
  return run(root, { 'file', 'show', '-r', rev, '--', 'root-file:"' .. literal .. '"' }, true)
end

function M.contents(review, entry)
  local before, after, modified = '', '', false
  local path = vim.fs.joinpath(review.root, entry.path)
  if entry.status ~= 'A' then before = blob(review.root, review.base, entry.old) end
  if not before then return end
  if entry.status ~= 'D' then
    if review.target then
      after = blob(review.root, review.target, entry.path)
    else
      local err
      after, err, modified = require('jjreview.working').read(path)
      if err then vim.notify(err, vim.log.levels.WARN) end
    end
  end
  if not after then return end
  if before:find('\0', 1, true) or after:find('\0', 1, true) then
    vim.notify('Binary diff not shown: ' .. entry.path)
    return
  end
  return { before = before, after = after, modified = modified, path = path, ft = vim.filetype.match({ filename = entry.path }) or '' }
end

return M
