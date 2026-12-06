-- Run from the checkout with SNACKS_PATH set; see README.md.
local api = vim.api
local install = vim.fn.getcwd()
local dir = vim.fn.tempname()
local function check(actual, expected)
  assert(vim.deep_equal(actual, expected), vim.inspect(actual) .. ' != ' .. vim.inspect(expected))
end
local function command(...)
  local r = vim.system({ ... }, { cwd = dir }):wait()
  assert(r.code == 0, r.stderr)
end
local function write(name, text)
  vim.fn.writefile({ text }, dir .. '/' .. name)
end
local function run()
  vim.opt.rtp:prepend(install)
  vim.opt.rtp:prepend(assert(vim.env.SNACKS_PATH, 'Set SNACKS_PATH to the snacks.nvim checkout'))
  require('snacks').setup({ picker = { enabled = true } })
  vim.cmd.runtime('plugin/jjreview.lua')
  vim.o.columns, vim.o.lines = 150, 40
  local build = require('jjreview.patch').build
  check(build('', '').lines, {})
  check(build('a\r\nb\r\n', 'b\n').target, { 1, 1 })
  check(build('a\nb\n', 'a\n').target, { 1, 1 })
  check(build('', 'x').lines, { 'x' })
  -- Character highlights are zero-based byte ranges in the rendered rows.
  check(build('éabcXdefY\n', 'éabcQdefZ\n').inline, {
    { 0, 5, 6 }, { 1, 5, 6 }, { 0, 9, 10 }, { 1, 9, 10 },
  })
  check(build('let x = 5\n', 'let x = 50\n').inline, { { 1, 9, 10 } })
  check(build('ex🍀it\n', 'exit\n').inline, { { 0, 2, 6 } })
  check(build('abc\n', 'xyz\n').inline, {})
  check(build('', 'added\n').inline, {})
  assert(#build('val fare = 1\n', '// fare\nval fare = 2\n').inline > 0)
  local long = ('a'):rep(5000)
  check(build(long .. 'x', long .. 'y').inline, {})
  vim.fn.mkdir(dir, 'p')
  vim.cmd.cd(vim.fn.fnameescape(dir))
  command('jj', 'git', 'init', '.')
  local filename = 'with spaces.kt'
  write(filename, 'base')
  command('jj', 'bookmark', 'create', 'master', '-r', '@')
  command('jj', 'new', '-m', 'one: 100% %{literal}')
  write(filename, 'first')
  command('jj', 'new', '-m', 'two')
  write(filename, 'second')
  write('added.kt', 'added')
  command('jj', 'new') -- empty @ is not a third changeset
  local review = require('jjreview')
  local function lines()
    return api.nvim_buf_get_lines(api.nvim_win_get_buf(vim.t.jj_review_right), 0, -1, false)
  end
  vim.cmd.JJStackReview('master')
  vim.wait(200)
  check(#vim.t.jj_review_stack.changes, 2)
  check(lines(), { 'base', 'first' })
  local function header()
    local win = vim.t.jj_review_right
    return api.nvim_eval_statusline(vim.wo[win].winbar, { winid = win, use_winbar = true }).str
  end
  assert(header():find('+1 −1 · one: 100% %{literal}', 1, true))
  review.raw()
  check(lines(), { 'first' })
  assert(not vim.bo.modifiable)
  local tree = require('jjreview.tree')
  local p = assert(tree.current())
  local win = p.list.win.win
  local function switch(delta, index)
    review.step(delta)
    vim.wait(200)
    assert(tree.current() == p and not p.closed and p.list.win.win == win, 'switch replaced the sidebar')
    check(vim.t.jj_review_index, index)
    assert(p.title:match('^' .. index .. '/2'))
  end
  review.choose()
  vim.wait(200)
  local chooser = assert(Snacks.picker.get({source='jj_review_changes',tab=true})[1])
  local rows = api.nvim_buf_get_lines(chooser.list.win.buf, 0, -1, false)
  assert(rows[1]:match('1/2.*%+1%s+−1%s+one:') and rows[2]:match('2/2.*%+2%s+−1%s+two'))
  chooser.list:view(2); chooser:action('confirm'); vim.wait(200)
  check(vim.t.jj_review_index, 2); assert(header():find('+2 −1 · two', 1, true))
  switch(-1, 1)
  check(lines(), { 'base', 'first' })
  for item in p:iter() do assert(item.text ~= 'added.kt', 'stale file from second changeset') end
  switch(1, 2)
  assert(vim.v.errmsg == '', vim.v.errmsg)
  for item, i in p:iter() do if item.text == filename then p.list:view(i); break end end
  local idx, top = p.list.cursor, p.list.top
  p:action('confirm')
  vim.wait(150)
  check({ p.list.cursor, p.list.top, (p:current_win()) }, { idx, top, 'list' })
  check(lines(), { 'first', 'second' })
  local right = vim.t.jj_review_right
  local buf = api.nvim_win_get_buf(right)
  api.nvim_win_set_cursor(right, { 2, 3 })
  local width = api.nvim_win_get_width(right)
  review.toggle_tree(); vim.wait(120)
  assert(not tree.current() and api.nvim_get_current_win() == right and api.nvim_win_get_width(right) > width)
  review.toggle_tree(); vim.wait(150)
  check({ api.nvim_win_get_buf(right), api.nvim_win_get_cursor(right) }, { buf, { 2, 3 } })
  check(tree.current():current().entry.path, filename)
  -- A toggle from the diff also hides; changing revisions doesn't bring it back.
  api.nvim_set_current_win(right); review.toggle_tree(); vim.wait(120)
  review.step(-1); vim.wait(120); assert(not tree.current()); check(lines(), { 'base', 'first' })
  review.step(1); review.toggle_tree(); vim.wait(150)
  check(tree.current():current().entry.path, filename)
  review.toggle_layout()
  assert(vim.wo.diff)
  assert(header():match('2/2 .*two'))
  check(lines(), { 'second' })
  review.raw()
  assert(not vim.wo.diff and not vim.bo.modifiable)
  review.toggle_layout()
  vim.cmd.JJReview('master')
  vim.wait(150)
  check(vim.t.jj_review_stack, nil)
  assert(header():find('@ at open: (no description)', 1, true))
  review.raw()
  assert(vim.bo.modifiable)
  -- Merge stats must include the second branch as well as the merge's own edit.
  command('jj', 'bookmark', 'create', 'tip', '-r', '@-')
  command('jj', 'new', 'master', '-m', 'side'); write('side.kt', 'side')
  command('jj', 'new', 'tip', '@', '-m', 'merge'); write('merge.kt', 'merge')
  local changes = require('jjreview.repo').changes(dir, 'master')
  local merge = changes[#changes]; assert(merge.merge); check({merge.added, merge.removed}, {2, 0})
end
local ok, err = xpcall(run, debug.traceback)
vim.cmd.cd(vim.fn.fnameescape(install))
vim.fn.delete(dir, 'rf')
if not ok then error(err) end
print('PASS: unified line map, stack snapshots, sidebar focus, split/raw, aggregate review')
