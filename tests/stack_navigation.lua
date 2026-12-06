-- Real jj history: definitions in change one, an intervening change, and a caller in change three.
local api = vim.api
local plugin, dir = vim.fn.getcwd(), vim.fn.tempname()
local function jj(...)
  local r = vim.system(vim.list_extend({ 'jj' }, { ... }), { cwd = dir }):wait()
  assert(r.code == 0, r.stderr)
end
local function write(path, lines) vim.fn.writefile(lines, dir .. '/' .. path) end
local function wait(f, message) assert(vim.wait(3000, f), message) end
local function key(k) vim.fn.feedkeys(vim.keycode(k), 'xt') end
local function run()
  vim.opt.rtp:prepend(plugin); vim.opt.rtp:prepend(vim.env.SNACKS_PATH)
  require('snacks').setup({ picker = { enabled = true } }); vim.cmd.runtime('plugin/jjreview.lua')
  vim.fn.mkdir(dir, 'p'); vim.cmd.cd(dir); jj('git', 'init', '.'); jj('bookmark', 'create', 'main', '-r', '@')
  jj('new', '-m', 'Define API'); write('Api.lua', { 'function api.first() return 1 end', 'function api.shared() end', 'api.first()' })
  vim.fn.mkdir(dir .. '/src/tests', 'p'); write('src/tests/Helper.lua', { 'function mock.shared() api.first() end' })
  write('Gone.lua', { 'function gone() end' }); write('Replaced.lua', { 'function gone() end' })
  jj('new', '-m', 'Refine API'); write('Other.lua', { 'function other.shared() end', 'api.first()' })
  write('WorkspaceAdapterTest.lua', { 'api.first()' })
  os.remove(dir .. '/Gone.lua'); write('Replaced.lua', { 'function other.newName() end' })
  jj('new', '-m', 'Call API'); write('Call.lua', { 'api.first()', 'api.shared()', 'gone()', 'future()' })
  jj('new', '-m', 'Later'); write('Future.lua', { 'function future() end', 'api.first(); print("first") -- first', 'api.firstExtra()' })
  vim.cmd.JJStackReview('main'); require('jjreview').step(2); vim.wait(120)
  local win = vim.t.jj_review_right
  api.nvim_set_current_win(win); api.nvim_win_set_cursor(win, {1,4}); key('gd')
  wait(function() return vim.t.jj_review_index == 1 and vim.fn.expand('<cword>') == 'first' end, 'cross-stack jump failed')
  assert(vim.wo[win].winbar:find('Define API',1,true))
  local tree = require('jjreview.tree'); wait(function() return tree.current():current().entry.path == 'Api.lua' end, 'sidebar mismatch')
  write('Future.lua', { '-- newer working file, not the pinned preview' })
  key('grr'); local uses
  wait(function() uses = Snacks.picker.get({source='jj_review_usages', tab=true})[1]; return uses and uses:count() == 6 end,
    'expected four production and two test usages')
  for _, owner in ipairs({3, 4}) do
    for item,i in uses:iter() do if item.hit.entry.owner == owner then uses.list:view(i); break end end
    wait(function() return uses.preview.win:valid() and uses.preview.item and uses.preview.item.hit.entry.owner == owner end, 'preview did not follow selection')
  end
  local pbuf = uses.preview.win.buf
  assert(vim.treesitter.highlighter.active[pbuf], 'preview should use installed Lua highlight queries')
  local change = vim.t.jj_review_stack.changes[4]
  local rows = table.concat(api.nvim_buf_get_lines(uses.list.win.buf, 0, -1, false), '\n')
  assert(rows:find('Future.lua:2:5  [4/4 · ' .. change.change .. ']  Later', 1, true), rows)
  assert(vim.deep_equal(api.nvim_buf_get_lines(pbuf, 0, -1, false), {
    'function future() end', 'api.first(); print("first") -- first', 'api.firstExtra()' }))
  assert(vim.deep_equal(api.nvim_win_get_cursor(uses.preview.win.win), {2,4}))
  local marked = false
  for _, mark in ipairs(api.nvim_buf_get_extmarks(pbuf, -1, 0, -1, {details=true})) do
    if mark[2] == 1 and mark[3] == 4 and mark[4].end_col == 9 then marked = true end
  end
  assert(marked, 'missing preview match highlight')
  key('<CR>'); wait(function() return vim.t.jj_review_index == 4 end, 'usage jump failed')
  assert(vim.t.jj_review_file.entry.path == 'Future.lua' and vim.fn.expand('<cword>') == 'first')
  key('<C-o>'); assert(vim.t.jj_review_index == 1 and vim.fn.expand('<cword>') == 'first')
  key('<C-o>'); assert(vim.t.jj_review_index == 3 and vim.deep_equal(api.nvim_win_get_cursor(win), {1,4}))
  assert(vim.t.jj_review_file.entry.path == 'Call.lua' and vim.wo[win].winbar:find('Call API',1,true))
  require('jjreview').toggle_tree(); vim.wait(120)
  api.nvim_win_set_cursor(win, {2,4}); key('gd'); local picker
  wait(function() picker = Snacks.picker.get({source='jj_review_declarations',tab=true})[1]; return picker and picker:count()==3 end, 'expected three historical matches')
  local defs = {}; for item in picker:iter() do defs[#defs+1] = item.hit.entry.path end
  assert(vim.deep_equal(defs, {'Other.lua','Api.lua','src/tests/Helper.lua'}), vim.inspect(defs))
  for item,i in picker:iter() do if item.hit.entry.owner == 2 then picker.list:view(i); break end end
  key('<CR>'); wait(function() return vim.t.jj_review_index == 2 end, 'wrong overload changeset'); assert(not tree.current())
  -- A parser with no highlights query still needs colored preview text.
  vim.treesitter.query.set('lua', 'highlights', '')
  api.nvim_win_set_cursor(win, {2,4}); key('grr')
  wait(function() uses = Snacks.picker.get({source='jj_review_usages',tab=true})[1]; return uses and uses:count()==6 end, 'missing usage picker')
  local order = {}
  for item in uses:iter() do
    order[#order+1] = item.hit.entry.path
    if #order > 4 then
      local chunks = uses.format(item, uses)
      assert(#chunks == 1 and chunks[1][2] == 'Added' and chunks[1][1]:find(item.subject,1,true))
    end
  end
  assert(vim.deep_equal(order, {'Other.lua','Api.lua','Call.lua','Future.lua','WorkspaceAdapterTest.lua','src/tests/Helper.lua'}), vim.inspect(order))
  wait(function() return uses.preview.item and uses.preview.item.hit.entry.owner == 2 end, 'nearest usage not previewed first')
  local preview_win = uses.preview.win.win
  assert(vim.bo[uses.preview.win.buf].syntax == 'lua')
  assert(api.nvim_win_call(preview_win, function() return vim.fn.synIDattr(vim.fn.synID(1,1,1), 'name') end) ~= '', 'no syntax on function keyword')
  uses:close(); vim.wait(100); api.nvim_set_current_win(win)
  key('<C-o>'); assert(vim.t.jj_review_index == 3 and not tree.current())
  local missing = 0; local original = vim.ui.select
  vim.ui.select = function(_, opts) assert(opts.prompt:find('No declaration',1,true)); missing = missing + 1 end
  for row=3,4 do api.nvim_win_set_cursor(win,{row,0}); key('gd'); wait(function() return missing==row-2 end, 'stale or future definition offered') end
  vim.ui.select = original

  -- An automatic merge is empty to jj but not against its first parent.
  jj('new','main','-m','Left'); write('Left.lua', {'function api.ping() end', 'api.ping()'})
  jj('bookmark','create','left','-r','@')
  jj('new','main','-m','Right'); write('Right.lua', {'function api.pong() api.ping() end'})
  jj('bookmark','create','right','-r','@')
  jj('new','left','right','-m','Join')
  vim.cmd.JJStackReview('main'); vim.wait(150)
  local stack = vim.t.jj_review_stack
  assert(stack.tip == 3 and stack.changes[3].merge and stack.changes[3].added == 1)
  local left = stack.changes[1].subject == 'Left' and 1 or 2
  if left ~= 1 then require('jjreview').step(1) end
  api.nvim_set_current_win(win); api.nvim_win_set_cursor(win,{1,13}); key('grr')
  wait(function() uses = Snacks.picker.get({source='jj_review_usages',tab=true})[1]; return uses and uses:count()==2 end,
    'automatic merge hid one branch from usage lookup')
  uses:close(); vim.wait(100)
  jj('new','-m','After join'); write('Caller.lua', {'api.pong()'})
  vim.cmd.JJStackReview('main'); require('jjreview').step(3); vim.wait(120)
  api.nvim_set_current_win(win); api.nvim_win_set_cursor(win,{1,4}); key('gd')
  wait(function() return vim.t.jj_review_index == 3 and vim.t.jj_review_file.entry.path == 'Right.lua' end,
    'gd missed declaration brought in by clean merge')
  -- Conversely a merge discarding the side branch has no reviewable diff.
  jj('new','left','right','-m','Discard'); assert(os.remove(dir .. '/Right.lua'))
  local changes, tip = require('jjreview.repo').changes(dir,'main')
  assert(#changes == 2 and changes[tip].subject == 'Left', 'empty first-parent merge or discarded branch used as tip')
end
local ok, err = xpcall(run, debug.traceback); vim.cmd.cd(vim.fn.fnameescape(plugin)); vim.fn.delete(dir, 'rf'); if not ok then error(err) end
print('PASS: cross-stack gd/back, overloads, hidden sidebar, excluded deleted/replaced/future definitions')
