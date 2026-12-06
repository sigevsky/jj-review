vim.opt.rtp:prepend(vim.fn.getcwd())
local lookup = require('jjreview.definitions').lookup
local function check(path, text, word, positions)
  local provider = assert(lookup()(path), 'no provider: ' .. path)
  local got = vim.tbl_map(function(hit) return { hit.line, hit.col } end, provider(text, word))
  assert(vim.deep_equal(got, positions), vim.inspect(got) .. ' != ' .. vim.inspect(positions))
end
check('example.c', '// int hello();\nint hello(void) { return 0; }\nint other(void) { return hello(); }', 'hello', {{2, 4}})
-- Use real parsed nodes and runtime query lookup. Tags use @name for both
-- references and declarations. Duplicate captures across providers count once.
vim.treesitter.query.set('lua', 'tags', [[
  (function_call name: (identifier) @name) @reference.call
  (function_declaration name: (identifier) @name) @definition.function
]])
vim.treesitter.query.set('lua', 'locals', [[
  (function_declaration name: (identifier) @local.definition.function)
  (parameters (identifier) @local.definition.parameter)
]])
local src = '-- function hello() end\r\nhello()\r\nfunction hello(arg) return arg end\r\nprint("hello")'
check('example.lua', src, 'hello', {{3, 9}})
check('example.lua', src, 'arg', {{3, 15}})
check('example.lua', 'hello() -- hello', 'hello', {})
assert(not lookup()('unsupported.unknownfileext'))
print('PASS: Tree-sitter declarations, tag/reference separation, locals, deduplication, unsupported languages')
