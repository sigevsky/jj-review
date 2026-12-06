local api = vim.api
local plugin, dir = vim.fn.getcwd(), vim.fn.tempname()
local function jj(...)
  local result = vim.system({ 'jj', ... }, { cwd = dir }):wait()
  assert(result.code == 0, result.stderr)
end
local function write(name, lines) vim.fn.writefile(lines, dir .. '/' .. name) end
local function wait(f) assert(vim.wait(2500, f), 'timed out') end
local function run()
  vim.opt.rtp:prepend(plugin); vim.opt.rtp:prepend(vim.env.SNACKS_PATH)
  require('snacks').setup({ picker = { enabled = true } }); vim.cmd.runtime('plugin/jjreview.lua')
  vim.fn.mkdir(dir, 'p'); vim.cmd.cd(dir); jj('git', 'init', '.')
  write('A.kt', { 'fun run() = old()' }); write('Bridge.kt', { '// before' }); jj('bookmark', 'create', 'main', '-r', '@')
  jj('new', '-m', 'Introduce bridge'); write('A.kt', { 'fun run() = bridge.openWorkspace()' })
  local decl = 'fun Bridge.openWorkspace() = overloaded()'
  write('Bridge.kt', { '// after', decl }); write('Overloads.java', { 'class Overloads {',
    '  int overloaded() { return 1; }', '  int overloaded(int x) { return x; }', '}' })
  write('use.lua', { 'return lib.resolve()' }); write('lib.lua', { '-- function resolve() end',
    'function lib.resolve() return 42 end', 'lib.resolve()' })
  write('Site.kt', { 'package company.product.client.integrations.oldsite.domain', 'class Site {', '  fun greet() = "hello"', '}' })
  write('Old.txt', { 'unique content for a pure rename' })
  jj('new'); write('Bridge.kt', { '// working only', '// after', decl }); write('lib.lua', { '-- removed later' })
  local function unnamed_count()
    local count = 0
    for _, buf in ipairs(api.nvim_list_bufs()) do
      if vim.bo[buf].buflisted and api.nvim_buf_get_name(buf) == '' then count = count + 1 end
    end
    return count
  end
  local unnamed = unnamed_count()
  vim.cmd.JJStackReview('main'); vim.wait(150)
  local win = vim.t.jj_review_right; api.nvim_set_current_win(win)
  local function key(keys) vim.fn.feedkeys(vim.keycode(keys), 'xt') end
  local function at(word)
    local row = vim.fn.search(word, 'wc'); assert(row > 0, word)
    return api.nvim_win_get_cursor(0)
  end
  local pos = at('openWorkspace'); key('gd')
  wait(function() return vim.t.jj_review_file.entry.path == 'Bridge.kt' end)
  assert(vim.fn.expand('<cword>') == 'openWorkspace' and api.nvim_get_current_line() == decl)
  wait(function() return require('jjreview.tree').current():current().entry.path == 'Bridge.kt' end)
  local reviewtab = api.nvim_get_current_tabpage(); key('gf')
  assert(api.nvim_get_current_tabpage() ~= reviewtab, 'gf did not open a tab: ' .. vim.v.errmsg)
  assert(vim.uv.fs_realpath(api.nvim_buf_get_name(0)) == vim.uv.fs_realpath(dir .. '/Bridge.kt'), api.nvim_buf_get_name(0))
  assert(api.nvim_win_get_cursor(0)[1] == 3 and vim.bo.modifiable); vim.cmd.tabclose()
  assert(unnamed_count() == unnamed, 'review or gf leaked a listed [No Name] buffer')
  local function explorer_at(name)
    local explorer
    wait(function()
      explorer = Snacks.picker.get({source='explorer',tab=true})[1]
      local item = explorer and explorer:current()
      return item and item.file == vim.uv.fs_realpath(dir .. '/' .. name)
    end)
    assert(vim.bo[api.nvim_win_get_buf(explorer.main)].modifiable)
    return explorer
  end
  key('gE')
  local explorer = explorer_at('Bridge.kt')
  assert(api.nvim_win_get_cursor(explorer.main)[1] == 3)
  explorer:close(); vim.wait(100); vim.cmd.tabclose()
  at('overloaded')
  local function overloads()
    key('gd')
    local p
    wait(function() p = Snacks.picker.get({source='jj_review_declarations', tab=true})[1]; return p and p:count() == 2 end)
    for item, i in p:iter() do if item.hit.line == 3 then p.list:view(i); return end end
    error('second overload missing')
  end
  overloads(); key('gf'); wait(function() return api.nvim_get_current_tabpage() ~= reviewtab end)
  assert(api.nvim_win_get_cursor(0)[1] == 3); vim.cmd.tabclose()
  overloads(); key('<CR>'); wait(function() return vim.t.jj_review_file.entry.path == 'Overloads.java' end)
  key('<C-o>'); assert(api.nvim_get_current_line() == decl); key('<C-o>')
  assert(vim.t.jj_review_file.entry.path == 'A.kt' and vim.deep_equal(api.nvim_win_get_cursor(0), pos))
  local tree = require('jjreview.tree').current()
  for item, i in tree:iter() do if item.text == 'use.lua' then tree.list:view(i); tree:action('confirm'); break end end
  api.nvim_set_current_win(win); at('resolve'); key('gd')
  wait(function() return vim.t.jj_review_file.entry.path == 'lib.lua' end)
  assert(api.nvim_get_current_line() == 'function lib.resolve() return 42 end')

  -- Explorer and the review tree are adjacent, not vertically stacked.
  local height, cmdheight = api.nvim_win_get_height(win), vim.o.cmdheight
  local side = Snacks.explorer({cwd=dir}); vim.wait(150); side:close(); vim.wait(150)
  assert(vim.o.cmdheight == cmdheight and api.nvim_win_get_height(win) == height, 'Explorer shrank the review')
  -- Open the highlighted tree entry without first replacing the active diff.
  tree:focus('list')
  for item, i in tree:iter() do if item.text == 'use.lua' then tree.list:view(i); break end end
  key('gf'); wait(function() return api.nvim_get_current_tabpage() ~= reviewtab end)
  assert(vim.fn.expand('%:t') == 'use.lua' and vim.bo.modifiable)
  vim.cmd.tabclose(); vim.wait(100)
  key('gE'); explorer = explorer_at('use.lua')
  key('gT'); wait(function() return api.nvim_get_current_tabpage() == reviewtab end)
  assert(tree:current().text == 'use.lua' and vim.t.jj_review_file.entry.path == 'lib.lua')
  os.remove(dir .. '/use.lua'); key('gE'); vim.wait(100)
  assert(api.nvim_get_current_tabpage() == reviewtab, 'missing file opened a tab')

  -- Later changes rename a file and move another while changing its package.
  vim.fn.mkdir(dir .. '/new'); os.remove(dir .. '/Site.kt')
  write('new/Site.kt', { 'package company.product.client.integrations.newsite.domain', '', 'class Site {', '  fun greet() = "hello"', '}' })
  assert(os.rename(dir .. '/Old.txt', dir .. '/New.txt')); jj('new')
  local function select_file(name)
    tree:focus('list')
    for item, i in tree:iter() do if item.text == name then tree.list:view(i); return end end
    error('missing tree entry: ' .. name)
  end
  select_file('Old.txt'); key('gf'); assert(vim.fn.expand('%:t') == 'New.txt'); vim.cmd.tabclose()
  select_file('Site.kt'); key('<CR>'); api.nvim_set_current_win(win); at('greet'); key('gE')
  explorer = explorer_at('new/Site.kt'); assert(api.nvim_win_get_cursor(explorer.main)[1] == 4)
  explorer:close(); vim.wait(100); vim.cmd.tabclose(); api.nvim_set_current_tabpage(reviewtab)
  -- A second same-name addition must not silently redirect the jump.
  vim.fn.mkdir(dir .. '/other'); write('other/Site.kt', { 'package other', 'class Unrelated' }); jj('new')
  local select, choices = vim.ui.select
  vim.ui.select = function(items, _, done) choices = items; done(nil) end
  api.nvim_set_current_win(win); key('gf'); vim.ui.select = select
  assert(vim.deep_equal(choices, {'new/Site.kt', 'other/Site.kt'}), vim.inspect(choices))
  assert(api.nvim_get_current_tabpage() == reviewtab)
end
local ok, err = xpcall(run, debug.traceback); vim.cmd.cd(vim.fn.fnameescape(plugin)); vim.fn.delete(dir, 'rf'); if not ok then error(err) end
print('PASS: review-local gd, overload picker, back jumps, gf across shifted working-copy lines')
