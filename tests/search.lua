-- Drive the native Progress event with a deliberately pending immutable read.
vim.opt.rtp:prepend(vim.fn.getcwd())
local repo, search = require('jjreview.repo'), require('jjreview.search')
local session = { review = { target = 'fixed' }, entries = { { path = 'decl.lua', status = 'M' } } }
local events, callback = {}, nil
vim.api.nvim_create_autocmd('Progress', { callback = function(ev)
  if ev.data.source == 'jj-review' then events[#events + 1] = ev.data end
end })
repo.target_batch = function(_, _, cb) callback = cb end
local function wait(f) assert(vim.wait(1500, f)) end
local completed = false
search.run(session, 'hello', function() return true end, function(hits)
  assert(#hits == 1 and hits[1].entry.path == 'decl.lua'); completed = true
end)
assert(#events == 0); wait(function() return #events > 0 end); assert(events[1].status == 'running')
callback({ ['decl.lua'] = 'function hello() end' }); wait(function() return completed end)
assert(events[#events].status == 'success' and events[#events].percent == 100 and events[1].id == events[#events].id)
local live = true; local count = #events
search.run(session, 'hello', function() return live end, function() error('obsolete lookup returned results') end)
wait(function() return #events > count end); live = false; callback({}); assert(events[#events].status ~= 'running')
print('PASS: delayed native lookup progress, completion and cancellation')
