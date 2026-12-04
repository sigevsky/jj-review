local api = vim.api
local repo = require('jjreview.repo')
local tree = require('jjreview.tree')
local view = require('jjreview.view')
local bases = {}
local M = { toggle_layout = view.toggle_layout, raw = view.raw }

local function open_sidebar(session)
  local review = session.review
  tree.show(review.root, review.target or review.base, session.entries, function(entry)
    view.open(review, entry)
  end, session.title)
end

local function show(review, title, stack, index)
  local entries = repo.files(review.root, review.base, review.target)
  if not entries then return false end
  if #entries == 0 then
    vim.notify('No changes vs ' .. review.base)
    return false
  end
  if not Snacks or not Snacks.picker then
    vim.notify('better-review needs snacks.nvim with picker enabled', vim.log.levels.ERROR)
    return false
  end
  if not vim.t.jj_review_right then
    vim.cmd.tabnew()
    vim.t.jj_review_right = api.nvim_get_current_win()
  end
  vim.t.jj_review_stack = stack
  vim.t.jj_review_index = index
  local session = { review = review, title = title, entries = entries }
  vim.t.jj_review_session = session
  open_sidebar(session)
  return true
end

local function show_change(stack, index)
  local change = stack.changes[index]
  local title = ('%d/%d · %s'):format(index, #stack.changes, change.change)
  local review = { root = stack.root, base = change.parent, target = change.id }
  if show(review, title, stack, index) then
    vim.notify(title .. '  ' .. change.subject .. (change.merge and ' (vs first parent)' or ''))
  end
end

function M.pick(rev)
  local root = repo.root()
  if not root then return end
  local base = rev or bases[root] or '@-'
  local id = repo.resolve(root, base)
  if id and show({ root = root, base = id }, 'Review ' .. base .. ' → @') then bases[root] = base end
end

function M.stack(rev)
  local root = repo.root()
  if not root then return end
  local base = rev or bases[root] or 'trunk()'
  local changes = repo.changes(root, base)
  if not changes then return end
  if #changes == 0 then return vim.notify('No non-empty changesets in ' .. base .. '..@') end
  show_change({ root = root, changes = changes }, 1)
end

local function current_stack()
  local stack = vim.t.jj_review_stack
  if not stack then vim.notify('Start a changeset review with :JJStackReview <base>') end
  return stack
end

function M.step(delta)
  local stack = current_stack()
  if not stack then return end
  local index = vim.t.jj_review_index + delta
  if not stack.changes[index] then
    return vim.notify(delta < 0 and 'Already at first changeset' or 'Already at last changeset')
  end
  show_change(stack, index)
end

function M.choose()
  local stack = current_stack()
  if not stack then return end
  vim.ui.select(stack.changes, {
    prompt = 'Review changeset',
    format_item = function(change) return change.change .. '  ' .. change.subject end,
  }, function(_, index)
    if index then vim.schedule(function() show_change(stack, index) end) end
  end)
end

function M.focus()
  local sidebar = Snacks and tree.current()
  if sidebar then return sidebar:focus('list') end
  local session = vim.t.jj_review_session
  if session then return open_sidebar(session) end
  M.pick()
end

-- Commands are always available. The global mappings are opt-in so installing
-- the plugin does not silently replace someone else's editor shortcuts.
function M.setup(opts)
  if not (opts and opts.keymaps) then return end
  local function map(key, action, desc)
    vim.keymap.set('n', key, action, { desc = desc })
  end
  map('<leader>jr', M.focus, 'Focus jj review tree')
  map('<leader>jd', M.toggle_layout, 'Toggle unified / split jj diff')
  map('<leader>jc', M.choose, 'Choose jj changeset')
  map(']j', function() M.step(1) end, 'Next jj changeset')
  map('[j', function() M.step(-1) end, 'Previous jj changeset')
  map('<leader>jo', M.raw, 'Open raw file from jj diff')
  map('<C-Down>', M.raw, 'Open raw file from jj diff')
end

return M
