-- Exercise the pre-release findings using literal paths, moving revisions,
-- real split windows and an actual modified editor buffer. No user's repo is used.
local api = vim.api
local install, dir = vim.fn.getcwd(), vim.fn.tempname()
local function bytes(name, text)
  local f = assert(io.open(dir .. '/' .. name, 'wb'))
  assert(f:write(text)); f:close()
end
local function jj(...)
  local r = vim.system(vim.list_extend({ 'jj' }, { ... }), { cwd = dir }):wait()
  assert(r.code == 0, r.stderr)
  return r.stdout
end
local function equal(actual, expected)
  assert(vim.deep_equal(actual, expected), vim.inspect(actual) .. ' != ' .. vim.inspect(expected))
end
local function run()
  vim.opt.rtp:prepend(install)
  vim.opt.rtp:prepend(assert(vim.env.SNACKS_PATH))
  require('snacks').setup({ picker = { enabled = true } })
  vim.cmd.runtime('plugin/jjreview.lua')
  vim.o.columns, vim.o.lines = 150, 40
  vim.fn.mkdir(dir, 'p')
  vim.cmd.cd(vim.fn.fnameescape(dir))
  jj('git', 'init', '.')
  local path = 'é #b%[x].kt'
  local unusual = 'quoted" back\\ tab\t backspace\b.txt'
  bytes(path, 'base\n'); bytes(unusual, 'base\n'); bytes('eol.kt', 'x\r\ny\r\n')
  bytes('eof.kt', 'x\n'); bytes('mode.kt', 'code\n')
  bytes('to-dir', 'old leaf\n')
  vim.fn.mkdir(dir .. '/to-file'); bytes('to-file/nested', 'old nested\n')
  jj('bookmark', 'create', 'base', '-r', '@'); jj('new', '-m', 'change')
  assert(os.remove(dir .. '/to-dir')); vim.fn.mkdir(dir .. '/to-dir'); bytes('to-dir/nested', 'new nested\n')
  vim.fn.delete(dir .. '/to-file', 'rf'); bytes('to-file', 'new leaf\n')
  bytes(path, 'first\n'); bytes(unusual, 'first\n'); bytes('eol.kt', 'x\ny\n'); bytes('eof.kt', 'x')
  assert(vim.uv.fs_chmod(dir .. '/mode.kt', 493))
  local review = require('jjreview')
  local repo = require('jjreview.repo')
  local tree = require('jjreview.tree')
  local describe = require('jjreview.metadata').describe
  equal(describe({status = 'M'}, {before = 'x', after = 'x\n'}), 'Final newline added')
  equal(describe({status = 'M'}, {before = 'x\ny\r\n', after = 'x\r\ny\n'}), 'Mixed line endings changed')
  local function select_file(name)
    local p = assert(tree.current(), 'missing review tree')
    for item, index in p:iter() do
      if item.entry and item.entry.path == name then
        p.list:view(index); p:action('confirm'); vim.wait(70)
        equal(p:current_win(), 'list')
        return
      end
    end
    error('missing file: ' .. name)
  end
  local function right() return vim.t.jj_review_right end
  local function lines() return api.nvim_buf_get_lines(api.nvim_win_get_buf(right()), 0, -1, false) end
  vim.cmd.JJReview('@-'); vim.wait(150)
  local base = jj('log', '--no-graph', '-r', 'base', '-T', 'commit_id')
  equal(vim.t.jj_review_file.review.base, base)
  -- Each jj entry remains a selectable file, even when the same path is also a folder.
  for _, case in ipairs({
    { 'to-dir', 'D', 'old leaf' }, { 'to-dir/nested', 'A', 'new nested' },
    { 'to-file/nested', 'D', 'old nested' }, { 'to-file', 'A', 'new leaf' },
  }) do
    select_file(case[1]); equal(vim.t.jj_review_file.entry.status, case[2]); equal(lines(), { case[3] })
  end
  -- Reopening the sidebar is navigation, not a new comparison or a file-list refresh.
  tree.current():close(); vim.wait(100)
  jj('new'); bytes(path, 'second\n'); bytes('added-after-review', 'later\n')
  review.focus(); vim.wait(150)
  equal(vim.t.jj_review_file.review.base, base)
  equal(tree.current():current().entry.path, 'to-file')
  for item in tree.current():iter() do assert(not item.entry or item.entry.path ~= 'added-after-review') end
  select_file(path); equal(lines(), { 'base', 'second' })
  select_file(unusual); equal(lines(), { 'base', 'first' })
  select_file('eol.kt'); equal(vim.wo[right()].winbar, 'Line endings: CRLF → LF')
  review.toggle_layout(); equal(vim.wo[right()].winbar, 'Line endings: CRLF → LF')
  select_file('mode.kt'); equal(vim.wo[right()].winbar, 'Executable bit added')
  review.toggle_layout(); select_file('eof.kt'); equal(vim.wo[right()].winbar, 'Final newline removed')
  select_file(path); review.raw()
  local original = api.nvim_get_current_buf()
  equal(vim.fs.basename(api.nvim_buf_get_name(original)), path)
  api.nvim_buf_set_lines(original, 0, -1, false, { 'unsaved', 'second' })
  select_file(path); equal(lines(), { 'base', 'unsaved', 'second' })
  equal(vim.wo[right()].winbar, 'Includes unsaved edits')
  -- Never navigate via an obsolete line map or discard a subsequent unsaved edit.
  api.nvim_buf_set_lines(original, 0, 1, false, { 'new edit' })
  review.raw(); assert(api.nvim_get_current_buf() ~= original)
  select_file(path); api.nvim_win_set_cursor(right(), { 3, 0 }); review.raw()
  equal(api.nvim_get_current_buf(), original); equal(api.nvim_win_get_cursor(right())[1], 2)
  equal(vim.fn.readfile(dir .. '/' .. path), { 'second' })
  local prior_fold = vim.wo.foldenable
  review.toggle_layout(); equal(api.nvim_win_get_buf(right()), original); assert(vim.wo[right()].diff)
  equal(lines(), { 'new edit', 'second' }); review.raw(); equal(vim.wo.foldenable, prior_fold)
  -- Leave the dirty raw buffer visible elsewhere so this test never discards edits.
  vim.cmd('belowright split'); api.nvim_win_close(right(), false)
  select_file(path); assert(api.nvim_win_is_valid(right()) and vim.wo[right()].diff)
  equal(lines(), { 'new edit', 'second' })
  -- Immutable reads shouldn't snapshot unrelated dirty files.
  local tip = jj('log', '--no-graph', '-r', '@-', '-T', 'commit_id')
  local function op() return jj('--ignore-working-copy', 'op', 'log', '-n', '1', '--no-graph', '-T', 'id') end
  local before = op(); bytes('unrelated.txt', 'should not be recorded')
  local entries = assert(repo.files(dir, base, tip))
  for _, e in ipairs(entries) do assert(repo.contents({root = dir, base = base, target = tip}, e)) end
  equal(op(), before)
  -- A second tab shouldn't close or focus the first review's sidebar.
  local first_tab, first_picker = api.nvim_get_current_tabpage(), tree.current()
  vim.cmd.tabnew(); assert(not tree.current()); vim.cmd.JJReview('base'); vim.wait(100)
  assert(tree.current() ~= first_picker and not first_picker.closed)
  api.nvim_set_current_tabpage(first_tab); equal(tree.current() == first_picker, true)
end
local ok, err = xpcall(run, debug.traceback)
vim.cmd.cd(vim.fn.fnameescape(install)); vim.fn.delete(dir, 'rf')
if not ok then error(err) end
print('PASS: pinned base, literal paths, EOL/EOF/mode, unsaved buffer, pane recovery, snapshot-free history')
