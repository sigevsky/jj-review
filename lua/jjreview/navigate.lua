-- Lightweight navigation for unified review buffers. Never check out a revision.
local api = vim.api
local repo = require('jjreview.repo')
local working = require('jjreview.working')
local M = {}
local latest_lookup = 0

-- Map unchanged source lines across insertions/deletions; a replaced line has no
-- trustworthy destination. Normalize line endings for this positional comparison.
local function live_row(source, live, row)
  local function normalize(text) return (text:gsub('\r\n', '\n'):gsub('\n?$', '\n')) end
  source, live = normalize(source), normalize(live)
  if source == live then return row end
  local delta = 0
  for _, e in ipairs(vim.text.diff(source, live, { result_type = 'indices' })) do
    local start, count, added = e[1], e[2], e[4]
    if count == 0 and start >= row or count > 0 and start > row then break end
    if count > 0 and row < start + count then return nil end
    delta = delta + added - count
  end
  return row + delta
end

local function open_live(root, relative, opts)
  local path = vim.fs.joinpath(root, relative)
  local live, err = working.read(path)
  if not live or live:find('\0', 1, true) then return vim.notify(err or 'Working file is binary', vim.log.levels.WARN) end
  local dest = opts.row and live_row(opts.source, live, opts.row)
  working.new_window()
  working.open(api.nvim_get_current_win(), path)
  if dest then
    api.nvim_win_set_cursor(0, { math.min(dest, api.nvim_buf_line_count(0)), opts.col })
  elseif opts.row then
    vim.notify('Opened working file; the reviewed line has changed or was deleted.')
  end
  if opts.reveal then
    Snacks.explorer({ cwd = root, follow_file = true, hidden = ('/' .. relative):find('/.', 1, true) and true or nil })
  end
end

-- jj often reports an edited move as D+A. A basename alone isn't proof:
-- require a majority of substantive lines to survive, ignoring braces and blanks.
local function similar(source, live)
  if not source or not live or live:find('\0', 1, true) then return false end
  if source == live then return true end
  local function lines(text)
    local result = {}
    for line in text:gmatch('[^\r\n]+') do
      if line:find('%w%w%w') then result[#result + 1] = vim.trim(line) end
    end
    return result
  end
  local before, after = lines(source), lines(live)
  local common = #before
  for _, edit in ipairs(vim.text.diff(table.concat(before, '\n'), table.concat(after, '\n'), { result_type = 'indices' })) do
    common = common - edit[2]
  end
  return common >= 2 and common * 2 > math.max(#before, #after)
end

function M.working_file(entry, opts)
  local review = opts.review or vim.t.jj_review_session.review
  local root, path = review.root, entry.path
  local _, _, err = vim.uv.fs_lstat(vim.fs.joinpath(root, path))
  if err ~= 'ENOENT' and err ~= 'ENOTDIR' then return open_live(root, path, opts) end
  local rev = entry.status == 'D' and review.base or review.target
  local renamed, candidates
  if rev then renamed, candidates = repo.moves(root, rev, path) end
  if renamed then return open_live(root, renamed, opts) end
  if not candidates or #candidates == 0 then
    return vim.notify(vim.fs.basename(path) .. ' is missing from the working copy', vim.log.levels.WARN)
  end
  if #candidates == 1 then
    local source = repo.target_text({ root = root, target = rev }, entry)
    if similar(source, working.read(vim.fs.joinpath(root, candidates[1]))) then
      return open_live(root, candidates[1], opts)
    end
  end
  vim.ui.select(candidates, { prompt = 'Original path missing. Open a possible move?' }, function(choice)
    if choice then vim.schedule(function() open_live(root, choice, opts) end) end
  end)
end

local function open_diff(index, entry)
  if index and index ~= vim.t.jj_review_index then
    require('jjreview').step(index - vim.t.jj_review_index)
    if index ~= vim.t.jj_review_index then return end
  end
  if entry.owner then
    -- The stack search carries path/owner only. Get rename and mode metadata
    -- from the diff we just switched to, not the caller's changeset.
    local found
    for _, e in ipairs(vim.t.jj_review_session.entries) do
      if e.path == entry.path and e.status == entry.status then found = e; break end
    end
    if not found then return end
    entry = found
  end
  local review = vim.t.jj_review_session.review
  local patch = require('jjreview.view').open(review, entry)
  if patch then require('jjreview.tree').reveal(review, entry.path) end
  return patch
end

-- Review buffers are wiped when switching files. Recreate the previous diff
-- on back, rather than sending Neovim's jumplist to a dead scratch buffer.
local function bind_back(trail)
  if #trail == 0 then return end
  vim.b.jj_review_trail = trail
  vim.keymap.set('n', '<C-o>', function()
    local previous = table.remove(trail)
    if open_diff(previous.index, previous.entry) then
      api.nvim_win_set_cursor(0, { math.min(previous.pos[1], api.nvim_buf_line_count(0)), previous.pos[2] })
      bind_back(trail)
    end
  end, { buffer = true, desc = 'Back to review call site' })
end

local function lookup(references)
  local session, current = vim.t.jj_review_session, vim.t.jj_review_file
  if not session or not current then return end
  local word = vim.fn.expand('<cword>')
  if vim.fn.match(word, [[^\k\+$]]) ~= 0 then return vim.notify('Place the cursor on an identifier') end
  local tab, win, buf = api.nvim_get_current_tabpage(), api.nvim_get_current_win(), api.nvim_get_current_buf()
  latest_lookup = latest_lookup + 1
  local request = latest_lookup
  local function valid()
    return request == latest_lookup and api.nvim_get_current_tabpage() == tab
      and api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf
  end
  local trail = vim.b.jj_review_trail or {}
  local index, stack = vim.t.jj_review_index, vim.t.jj_review_stack
  local source_review = session.review
  trail[#trail + 1] = { index = index, entry = current.entry, pos = api.nvim_win_get_cursor(win) }
  local function jump(hit)
    if not hit or not valid() then return end
    local patch = open_diff(hit.entry.owner or index, hit.entry)
    if not patch then return end
    for row, target in ipairs(patch.target) do
      if target == hit.line and not patch.removed[row] and patch.lines[row] == hit.text then
        api.nvim_win_set_cursor(0, { row, hit.col }); bind_back(trail); return
      end
    end
    bind_back(trail)
    vim.notify('Match changed since lookup; opened its diff.')
  end
  local function finish(hits)
    if #hits == 1 and not references then return jump(hits[1]) end
    if #hits > 0 then
      local locations = require('jjreview.locations')
      local items = {}
      for _, h in ipairs(hits) do
        items[#items + 1] = locations.item(h, stack, index, word)
      end
      local function choose(p, item, live)
        if not item then return end
        p:close()
        vim.schedule(function()
          if not valid() then return end
          local h = item.hit
          if not live then return jump(h) end
          local source = repo.target_text(source_review, h.entry)
          local line = source and vim.split(source, '\n', { plain = true })[h.line]
          if line and line:gsub('\r$', '') == h.text then
            api.nvim_set_current_win(win) -- closing the working tab should return to the call site
            M.working_file(h.entry, { review = source_review, source = source, row = h.line, col = h.col })
          else
            vim.notify('Match changed since lookup; search again.')
          end
        end)
      end
      return Snacks.picker.pick({ source = references and 'jj_review_usages' or 'jj_review_declarations',
        title = (references and 'Usages of ' or 'Declaration of ') .. word,
        items = items, format = locations.format, preview = locations.preview, focus = 'list',
        matcher = { sort_empty = true },
        sort = { fields = { 'test_rank', 'change_distance', 'change_index', 'score:desc', 'idx' } },
        layout = { preset = 'vertical', layout = { width = 0.9, max_width = 120, min_width = 0, min_height = 0 } },
        confirm = function(p, item) choose(p, item, false) end,
        actions = { working_file = function(p, item) choose(p, item, true) end },
        win = { list = { keys = { gf = 'working_file' } }, input = { keys = { gf = { 'working_file', mode = 'n' } } } },
      })
    end
    local prompt = (references and 'No usages of ' or 'No declaration of ') .. word .. ' in reviewed files'
    vim.ui.select({ 'Search working copy', 'Cancel' }, { prompt = prompt }, function(_, index)
      if index == 1 then vim.schedule(function()
        if valid() then Snacks.picker.grep({ cwd = session.review.root, search = word, confirm = 'edit_tab' }) end
      end) end
    end)
  end
  local search = require('jjreview.search')
  if references then
    if not stack then return search.run(session, word, valid, finish, true) end
    -- Unlike gd, scan forward to the final reviewed snapshot: a first-change
    -- interface should lead to its later callers. Search each surviving path once.
    -- An omitted merge identical to its first parent may leave a side
    -- branch last in log order. Its files aren't the checked-out snapshot.
    local last = stack.tip
    if not last then return finish({}) end
    local tip = stack.changes[last]
    source_review = { root = stack.root, base = tip.parent, target = tip.id }
    local entries = index == last and session.entries or repo.files(stack.root, tip.parent, tip.id)
    if not entries then return end
    for _, e in ipairs(entries) do e.owner = last end
    local function scan(earlier)
      search.run({ review = source_review, entries = vim.list_extend(entries, earlier) }, word, valid, finish, true)
    end
    if last == 1 then return scan({}) end
    return repo.earlier_files(stack, last, entries, valid, scan)
  end
  search.run(session, word, valid, function(hits)
    if #hits > 0 or not index or index == 1 then return finish(hits) end
    repo.earlier_files(stack, index, session.entries, valid, function(entries)
      -- Scan earlier paths as they exist at the caller, not every old version.
      search.run({ review = session.review, entries = entries }, word, valid, finish)
    end)
  end)
end

function M.definition() lookup(false) end
function M.references() lookup(true) end
return M
