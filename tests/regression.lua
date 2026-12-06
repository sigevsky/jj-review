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
  bytes('editor only.lua', 'return 1\n'); bytes('.gitignore', 'ignored.lua\n'); bytes('ignored.lua', 'return 0\n')
  bytes('formerly-empty.kt', ''); bytes('to-dir', 'old leaf\n')
  vim.fn.mkdir(dir .. '/to-file'); bytes('to-file/nested', 'old nested\n')
  bytes('zzz-marker.dat', 'x\0jj-review\0payload')
  jj('bookmark', 'create', 'base', '-r', '@'); jj('new', '-m', 'change')
  bytes('formerly-empty.kt', 'val answer = 42\n')
  vim.fn.mkdir(dir .. '/app/src/main/java', 'p')
  bytes('app/src/main/java/Test.java', 'class Test {}\n'); bytes('app/src/main/AndroidManifest.xml', '<manifest/>\n')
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
  for _, name in ipairs({ 'editor only.lua', 'ignored.lua' }) do
    local buf = vim.fn.bufadd(vim.uv.fs_realpath(dir .. '/' .. name)); vim.fn.bufload(buf)
    api.nvim_buf_set_lines(buf, 0, -1, false, { 'return 2' })
  end
  -- No changes vs @ on disk. The dirty tracked file alone must open a review.
  vim.cmd.JJReview('@'); vim.wait(150)
  equal(#vim.t.jj_review_session.entries, 1); equal(vim.t.jj_review_file.entry.path, 'editor only.lua')
  equal(lines(), { 'return 1', 'return 2' })
  equal(vim.fn.readfile(dir .. '/editor only.lua'), { 'return 1' })
  vim.cmd.JJReview('@-'); vim.wait(150)
  local base = jj('log', '--no-graph', '-r', 'base', '-T', 'commit_id')
  equal(vim.t.jj_review_file.review.base, base)
  -- A compact JVM source-set and a regular folder may share a path, not a fold.
  local sidebar = tree.current()
  for item, i in sidebar:iter() do
    if item.text == 'app · main' then sidebar.list:view(i); sidebar:action('confirm'); break end
  end
  vim.wait(100); select_file('app/src/main/AndroidManifest.xml')
  for item in sidebar:iter() do assert(item.text ~= 'Test.java') end
  -- Each jj entry remains a selectable file, even when the same path is also a folder.
  for _, case in ipairs({
    { 'to-dir', 'D', 'old leaf' }, { 'to-dir/nested', 'A', 'new nested' },
    { 'to-file/nested', 'D', 'old nested' }, { 'to-file', 'A', 'new leaf' },
  }) do
    select_file(case[1]); equal(vim.t.jj_review_file.entry.status, case[2]); equal(lines(), { case[3] })
  end
  local function diff_marks()
    return api.nvim_buf_get_extmarks(api.nvim_win_get_buf(right()), api.nvim_get_namespaces()['jj-review-unified'], 0, -1, { details = true })
  end
  select_file('formerly-empty.kt'); equal(diff_marks()[1][4].sign_text, '+ ')
  select_file('to-file'); equal(diff_marks(), {}); assert(vim.wo[right()].winbar:find('Added file', 1, true))
  review.toggle_layout(); assert(vim.t.jj_review_left and not vim.wo[right()].diff)
  equal(lines(), { 'new leaf' }); review.toggle_layout()
  -- Reopening the sidebar is navigation, not a new comparison or a file-list refresh.
  tree.current():close(); vim.wait(100)
  jj('new'); bytes(path, 'second\n'); bytes('added-after-review', 'later\n')
  review.focus(); vim.wait(150)
  equal(vim.t.jj_review_file.review.base, base)
  equal(tree.current():current().entry.path, 'to-file')
  for item in tree.current():iter() do assert(not item.entry or item.entry.path ~= 'added-after-review') end
  select_file(path); equal(lines(), { 'base', 'second' })
  select_file(unusual); equal(lines(), { 'base', 'first' })
  local function note(text)
    equal(vim.wo[right()].winbar, text .. '  |  Review @- → @ · @ at open: change')
  end
  select_file('eol.kt'); note('Line endings: CRLF → LF')
  review.toggle_layout(); note('Line endings: CRLF → LF')
  select_file('mode.kt'); note('Executable bit added')
  review.toggle_layout(); select_file('eof.kt'); note('Final newline removed')
  select_file(path); review.raw()
  local original = api.nvim_get_current_buf()
  equal(vim.fs.basename(api.nvim_buf_get_name(original)), path)
  api.nvim_buf_set_lines(original, 0, -1, false, { 'unsaved', 'second' })
  select_file(path); equal(lines(), { 'base', 'unsaved', 'second' })
  note('Includes unsaved edits')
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
  api.nvim_win_close(right(), false); review.toggle_layout()
  equal(lines(), { 'base', 'new edit', 'second' })
  review.toggle_layout(); api.nvim_win_close(right(), false); review.raw()
  equal(api.nvim_win_get_buf(right()), original); assert(not vim.wo[right()].diff)
  -- Immutable reads shouldn't snapshot unrelated dirty files.
  local tip = jj('log', '--no-graph', '-r', '@-', '-T', 'commit_id')
  local function op() return jj('--ignore-working-copy', 'op', 'log', '-n', '1', '--no-graph', '-T', 'id') end
  local before = op(); bytes('unrelated.txt', 'should not be recorded')
  local function batch(paths)
    local result, ready
    repo.target_batch({ root = dir, target = tip }, vim.tbl_map(function(p) return { path = p } end, paths), function(blobs)
      result, ready = blobs, true
    end)
    assert(vim.wait(2000, function() return ready end)); return result
  end
  equal(batch({ unusual, path, 'eof.kt' }), { [unusual] = 'first\n', [path] = 'first\n', ['eof.kt'] = 'x' })
  equal(batch({ path, 'zzz-marker.dat' }), nil) -- ambiguous framing falls back, never mislabels a blob
  local entries = assert(repo.files(dir, base, tip))
  for _, e in ipairs(entries) do
    assert(e.path ~= 'editor only.lua' and e.path ~= 'ignored.lua')
    assert(repo.contents({root = dir, base = base, target = tip}, e))
  end
  equal(op(), before)
  -- A second tab shouldn't close or focus the first review's sidebar.
  local first_tab, first_picker = api.nvim_get_current_tabpage(), tree.current()
  vim.cmd.tabnew(); assert(not tree.current()); vim.cmd.JJReview('base'); vim.wait(100)
  assert(tree.current() ~= first_picker and not first_picker.closed)
  select_file('eof.kt')
  api.nvim_set_current_tabpage(first_tab); equal(tree.current() == first_picker, true)
  first_picker:close(); vim.wait(100); review.focus(); vim.wait(100)
  equal(tree.current():current().entry.path, path)
end
local ok, err = xpcall(run, debug.traceback)
vim.cmd.cd(vim.fn.fnameescape(install)); vim.fn.delete(dir, 'rf')
if not ok then error(err) end
print('PASS: pinned base, literal paths, EOL/EOF/mode, unsaved buffer, pane recovery, snapshot-free history')
