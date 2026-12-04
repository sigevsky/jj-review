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
  vim.fn.mkdir(dir, 'p')
  vim.cmd.cd(vim.fn.fnameescape(dir))
  command('jj', 'git', 'init', '.')
  local filename = 'with spaces.kt'
  write(filename, 'base')
  command('jj', 'bookmark', 'create', 'master', '-r', '@')
  command('jj', 'new', '-m', 'one')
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
  switch(1, 2)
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
  review.toggle_layout()
  assert(vim.wo.diff)
  check(lines(), { 'second' })
  review.raw()
  assert(not vim.wo.diff and not vim.bo.modifiable)
  review.toggle_layout()
  vim.cmd.JJReview('master')
  vim.wait(150)
  check(vim.t.jj_review_stack, nil)
  review.raw()
  assert(vim.bo.modifiable)
end
local ok, err = xpcall(run, debug.traceback)
vim.cmd.cd(vim.fn.fnameescape(install))
vim.fn.delete(dir, 'rf')
if not ok then error(err) end
print('PASS: unified line map, stack snapshots, sidebar focus, split/raw, aggregate review')
