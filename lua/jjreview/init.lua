local api = vim.api
local repo = require('jjreview.repo')
local tree = require('jjreview.tree')
local view = require('jjreview.view')
local bases = {}
local M = { toggle_layout = view.toggle_layout, raw = view.raw }

local function open_sidebar(session, opts)
  local review = session.review
  tree.show(review.root, review.target or review.base, session.entries, function(entry)
    view.open(review, entry)
  end, session.title, opts)
end

local function show(review, title, stack, index, keep_hidden)
  local entries = repo.files(review.root, review.base, review.target)
  if not entries then return false end
  if #entries == 0 then
    vim.notify('No changes vs ' .. review.base)
    return false
  end
  if not Snacks or not Snacks.picker then
    vim.notify('jj-review needs snacks.nvim with picker enabled', vim.log.levels.ERROR)
    return false
  end
  if not vim.t.jj_review_right then
    require('jjreview.working').new_window()
    vim.t.jj_review_right = api.nvim_get_current_win()
  end
  vim.t.jj_review_stack = stack
  vim.t.jj_review_index = index
  local session = { review = review, title = title, entries = entries }
  vim.t.jj_review_session = session
  local hidden = keep_hidden and vim.t.jj_review_hidden ~= nil
  vim.t.jj_review_hidden = hidden and {} or nil -- old folds belong to the previous change
  open_sidebar(session, { hidden = hidden })
  return true
end

local function show_change(stack, index, keep_hidden)
  local change = stack.changes[index]
  local title = ('%d/%d · %s'):format(index, #stack.changes, change.change)
  local review = { root = stack.root, base = change.parent, target = change.id,
    heading = title, added = change.added, removed = change.removed,
    subject = change.subject .. (change.merge and ' (vs first parent)' or '') }
  if show(review, title, stack, index, keep_hidden) then
    vim.notify(title .. '  ' .. change.subject .. (change.merge and ' (vs first parent)' or ''))
  end
end

function M.pick(rev)
  local root = repo.root()
  if not root then return end
  local base = rev or bases[root] or '@-'
  local id = repo.resolve(root, base)
  if not id then return end
  local title = 'Review ' .. base .. ' → @'
  local subject = repo.working_subject(root)
  local review = { root = root, base = id, heading = title .. (subject and ' · @ at open: ' .. subject or '') }
  if show(review, title) then bases[root] = base end
end

function M.stack(rev)
  local root = repo.root()
  if not root then return end
  local base = rev or bases[root] or 'trunk()'
  local changes, tip = repo.changes(root, base)
  if not changes then return end
  if #changes == 0 then return vim.notify('No non-empty changesets in ' .. base .. '..@') end
  show_change({ root = root, changes = changes, tip = tip }, 1)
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
  show_change(stack, index, true)
end

function M.choose()
  local stack = current_stack()
  if not stack then return end
  local items, widths = {}, { 0, 0, 0, 0 }
  for i, c in ipairs(stack.changes) do
    local cols = { ('%d/%d'):format(i, #stack.changes), c.change, '+' .. (c.added or '?'), '−' .. (c.removed or '?') }
    for k, col in ipairs(cols) do widths[k] = math.max(widths[k], vim.fn.strdisplaywidth(col)) end
    items[i] = { index = i, cols = cols, subject = c.subject, text = table.concat(cols, ' ') .. ' ' .. c.subject }
  end
  Snacks.picker.pick({ source = 'jj_review_changes', title = 'Review changeset', items = items,
    focus = 'list', layout = { preset = 'select', preview = false },
    format = function(item)
      local chunks = {}
      for k, col in ipairs(item.cols) do
        local hl = ({ 'Comment', 'Identifier', 'Added', 'Removed' })[k]
        chunks[#chunks + 1] = { col, hl }
        chunks[#chunks + 1] = { string.rep(' ', widths[k] - vim.fn.strdisplaywidth(col) + 2) }
      end
      chunks[#chunks + 1] = { item.subject }
      return chunks
    end,
    confirm = function(p, item)
      p:close()
      if item then vim.schedule(function() show_change(stack, item.index, true) end) end
    end,
  })
end

function M.focus()
  local sidebar = Snacks and tree.current()
  if sidebar then return sidebar:focus('list') end
  local session = vim.t.jj_review_session
  if session then
    local restore, right = vim.t.jj_review_hidden, vim.t.jj_review_right
    vim.t.jj_review_hidden = nil
    return open_sidebar(session, { restore = restore, keep_view = restore ~= nil and right and api.nvim_win_is_valid(right) })
  end
  M.pick()
end

function M.toggle_tree()
  local sidebar = Snacks and tree.current()
  if not sidebar then return M.focus() end
  local right = vim.t.jj_review_right
  vim.t.jj_review_hidden = tree.hide(sidebar)
  if right and api.nvim_win_is_valid(right) then api.nvim_set_current_win(right) end
end

-- Commands are always available. The global mappings are opt-in so installing
-- the plugin does not silently replace someone else's editor shortcuts.
function M.setup(opts)
  if not (opts and opts.keymaps) then return end
  local function map(key, action, desc)
    vim.keymap.set('n', key, action, { desc = desc })
  end
  map('<leader>jr', M.toggle_tree, 'Toggle jj review tree')
  map('<leader>jd', M.toggle_layout, 'Toggle unified / split jj diff')
  map('<leader>jc', M.choose, 'Choose jj changeset')
  map(']j', function() M.step(1) end, 'Next jj changeset')
  map('[j', function() M.step(-1) end, 'Previous jj changeset')
  map('<leader>jo', M.raw, 'Open raw file from jj diff')
  map('<C-Down>', M.raw, 'Open raw file from jj diff')
end

return M
