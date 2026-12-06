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

function M.working_subject(root)
  local out = run(root, { 'log', '--no-graph', '-r', '@', '-T', 'json(description.first_line())' }, true)
  if out then
    local subject = vim.json.decode(out)
    return subject ~= '' and subject or '(no description)'
  end
end

local function fileset(path)
  -- jj double-quoted literals support byte escapes, not JSON's \u or \b.
  local literal = path:gsub('[%c\\"]', function(char) return ('\\x%02x'):format(char:byte()) end)
  return 'root-file:"' .. literal .. '"'
end

-- jj sees the filesystem, not modified Neovim buffers. Check only dirty
-- paths missing from its diff, and don't pull ignored files into the review.
local function include_unsaved(root, base, entries)
  local seen = {}
  for _, e in ipairs(entries) do seen[e.path] = true end
  local args = { 'file', 'list', '-r', base, '-T', [[json(path) ++ "\n"]], '--' }
  local count = #args
  local prefix = root:sub(-1) == '/' and root or root .. '/'
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].modified and vim.bo[buf].buftype == '' then
      local file = vim.api.nvim_buf_get_name(buf)
      local path = vim.startswith(file, prefix) and file:sub(#prefix + 1)
      if path and not seen[path] and (vim.uv.fs_lstat(file) or {}).type == 'file' then
        args[#args + 1] = fileset(path)
      end
    end
  end
  if #args == count then return end
  local out = run(root, args, true)
  if not out then return end
  for line in out:gmatch('[^\n]+') do
    local path = vim.json.decode(line)
    entries[#entries + 1] = { status = 'M', old = path, path = path }
  end
end

local files_template = [[status_char ++ "\t" ++ json(source.path()) ++ "\t" ++ json(target.path()) ++ "\t" ++ if(source.executable(), "x", "-") ++ if(target.executable(), "x", "-") ++ "\n"]]
function M.files(root, base, target)
  local out = run(root, { 'diff', '--from', base, '--to', target or '@', '-T', files_template }, target ~= nil)
  if not out then return end
  local entries = {}
  for line in out:gmatch('[^\n]+') do
    local status, old, new, mode = line:match('^(.)\t([^\t]+)\t([^\t]+)\t([x-][x-])$')
    if not status then vim.notify('Unexpected jj diff output', vim.log.levels.ERROR); return end
    entries[#entries + 1] = { status = status, old = vim.json.decode(old), path = vim.json.decode(new), mode = mode }
  end
  if not target then include_unsaved(root, base, entries) end
  return entries
end

-- Only for an explicit jump out of review. Compare the pinned source to
-- the checked-out revision without snapshotting or traversing the workspace.
function M.moves(root, rev, path)
  local added, deleted = {}, false
  for _, e in ipairs(M.files(root, rev, '@') or {}) do
    if e.status == 'R' and e.old == path then return e.path end
    if e.status == 'D' and e.path == path then deleted = true end
    if e.status == 'A' and vim.fs.basename(e.path) == vim.fs.basename(path) then
      added[#added + 1] = e.path
    end
  end
  return nil, deleted and added or {}
end

-- Batch normal commits' counts into the stack read. A merge's diff.stat()
-- uses its merged parents, not the first parent shown in the review.
local log_template = [[commit_id ++ "\t" ++ parents.map(|p| p.commit_id()).join(",") ++ "\t" ++
  change_id.shortest(8) ++ "\t" ++ if(self.contained_in("first_ancestors(@)"), "Y", "N") ++ "\t" ++
  if(parents.len() == 1, diff.stat().total_added() ++ ":" ++ diff.stat().total_removed(), "-") ++ "\t" ++
  json(description.first_line()) ++ "\n"]]
function M.changes(root, base)
  -- empty() compares merges against the automatic merge, not the displayed parent.
  local revisions = ('((%s)..@) ~ (empty() ~ merges())'):format(base)
  local out = run(root, { 'log', '--no-graph', '--reversed', '-r', revisions, '-T', log_template })
  if not out then return end
  local changes, tip = {}, nil
  for line in out:gmatch('[^\n]+') do
    local id, parents, change, on_mainline, counts, subject = line:match('^(%x+)\t([^\t]+)\t([^\t]+)\t([YN])\t([^\t]+)\t(.+)$')
    if not id then vim.notify('Unexpected jj log output', vim.log.levels.ERROR); return end
    local parent = parents:match('^[^,]+')
    local added, removed = counts:match('^(%d+):(%d+)$')
    local empty = false
    if counts == '-' then
      local stat = run(root, { 'diff', '--from', parent, '--to', id, '--stat' }, true)
      if not stat then return end
      local summary = stat:match('([^\n]+)%s*$') or ''
      empty = summary:match('^0 files changed') ~= nil
      added, removed = summary:match(' (%d+) insertions?%(%+%), (%d+) deletions?%(%-%)%s*$')
    end
    if not empty then
      local text = vim.json.decode(subject)
      changes[#changes + 1] = {
        id = id, parent = parent, merge = counts == '-', change = change,
        subject = text ~= '' and text or '(no description)', added = tonumber(added), removed = tonumber(removed),
      }
      if on_mainline == 'Y' then tip = #changes end
    end
  end
  return changes, tip
end

-- One metadata-only jj read for the fallback search. Restrict it to the pinned
-- stack and first-parent ancestry, just like the diffs displayed for merges.
function M.earlier_files(stack, index, current_entries, valid, done)
  local ids = {}
  for i = 1, index - 1 do ids[i] = stack.changes[i].id end
  local range = ('first_ancestors(%s) & (%s)'):format(stack.changes[index].id, table.concat(ids, '|'))
  local template = [[commit_id ++ "\n" ++ if(parents.len() == 1, diff.files().map(|f| f.status_char() ++ "\t" ++ json(f.source().path()) ++ "\t" ++ json(f.target().path()) ++ "\n").join(""))]]
  vim.system({ 'jj', '--no-pager', '--color=never', '--ignore-working-copy', 'log', '--no-graph', '-r', range, '-T', template },
    { cwd = stack.root }, vim.schedule_wrap(function(result)
      if not valid() then return end
      if result.code ~= 0 then vim.notify(vim.trim(result.stderr), vim.log.levels.ERROR); return end
      local by_id, files = {}, nil
      for line in result.stdout:gmatch('[^\n]+') do
        if line:match('^%x+$') then files = {}; by_id[line] = files
        else
          local status, old, path = line:match('^(.)\t([^\t]+)\t(.+)$')
          files[#files + 1] = { status = status, path = vim.json.decode(path), old = vim.json.decode(old) }
        end
      end
      -- Walk backwards. Only the most recent touch of a path can still be
      -- visible to the caller. Deletions and rename sources shadow old names.
      local seen, entries = {}, {}
      local function collect(changed, owner)
        for _, e in ipairs(changed) do
          if owner and e.status ~= 'D' and not seen[e.path] then
            entries[#entries + 1] = { path = e.path, status = e.status, owner = owner }
          end
        end
        for _, e in ipairs(changed) do
          seen[e.path] = true
          if e.status == 'R' then seen[e.old] = true end
        end
      end
      collect(current_entries)
      for i = index - 1, 1, -1 do
        local change = stack.changes[i]
        local changed = by_id[change.id]
        if changed then
          if change.merge then changed = M.files(stack.root, change.parent, change.id); if not changed then return end end
          collect(changed, i)
        end
      end
      done(entries)
    end))
end

local function blob(root, rev, path)
  return run(root, { 'file', 'show', '-r', rev, '--', fileset(path) }, true)
end

-- jj prints the template before each blob (without adding a trailing newline).
-- Validate every frame: an embedded marker, unsupported jj version or missing
-- path must fall back to individual reads, never associate text with a wrong file.
function M.target_batch(review, entries, done)
  local marker = '\0jj-review\0'
  local args = { 'jj', '--no-pager', '--ignore-working-copy', '--color=never', 'file', 'show',
    '-r', review.target, '-T', [["\0jj-review\0" ++ json(path) ++ "\n"]], '--' }
  local expected = {}
  for _, entry in ipairs(entries) do
    args[#args + 1] = fileset(entry.path)
    expected[entry.path] = true
  end
  local function decode(out)
    if out:sub(1, #marker) ~= marker then return end
    local pos, files, count = 1, {}, 0
    while pos do
      local eol = out:find('\n', pos + #marker, true)
      if not eol then return end
      local ok, path = pcall(vim.json.decode, out:sub(pos + #marker, eol - 1))
      if not ok or not expected[path] or files[path] ~= nil then return end
      pos = out:find(marker, eol + 1, true)
      files[path] = out:sub(eol + 1, pos and pos - 1 or -1)
      count = count + 1
    end
    if count == #entries then return files end
  end
  return vim.system(args, { cwd = review.root }, vim.schedule_wrap(function(result)
    done(result.code == 0 and decode(result.stdout) or nil)
  end))
end

-- Only the target side is needed when looking up declarations.
function M.target_text(review, entry)
  if review.target then return blob(review.root, review.target, entry.path) end
  return require('jjreview.working').read(vim.fs.joinpath(review.root, entry.path))
end

function M.contents(review, entry)
  local before, after, modified = '', '', false
  local path = vim.fs.joinpath(review.root, entry.path)
  if entry.status ~= 'A' then before = blob(review.root, review.base, entry.old) end
  if not before then return end
  if entry.status ~= 'D' then
    local err
    after, err, modified = M.target_text(review, entry)
    if err then vim.notify(err, vim.log.levels.WARN) end
  end
  if not after then return end
  if before:find('\0', 1, true) or after:find('\0', 1, true) then
    vim.notify('Binary diff not shown: ' .. entry.path)
    return
  end
  return { before = before, after = after, modified = modified, entry = entry, path = path, ft = vim.filetype.match({ filename = entry.path }) or '' }
end

return M
