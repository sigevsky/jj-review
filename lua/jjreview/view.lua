local api = vim.api
local repo = require('jjreview.repo')
local unified = require('jjreview.unified')
local working = require('jjreview.working')
local metadata = require('jjreview.metadata')
local M = {}

local function snapshot(text, ft, label)
  local buf = api.nvim_create_buf(false, true)
  local lines = vim.split(text:gsub('\r\n', '\n'), '\n', { plain = true })
  if lines[#lines] == '' then table.remove(lines) end
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  api.nvim_buf_set_name(buf, ('jj-review://%d/%s'):format(buf, label))
  vim.bo[buf].filetype = ft
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = 'wipe'
  return buf
end

-- Empty alignment rows are neutral; use the deletion tint for real base-only lines.
local function diff_mode(is_base)
  vim.w.jj_diff_style = { fillchars = vim.wo.fillchars, winhl = vim.wo.winhighlight, foldenable = vim.wo.foldenable }
  vim.cmd.diffthis()
  vim.wo.foldenable = false
  local chars = vim.opt.fillchars:get()
  chars.diff = ' '
  vim.opt_local.fillchars = chars
  local hl = vim.opt_local.winhighlight:get()
  hl.DiffDelete = 'NormalFloat'
  if is_base then hl.DiffAdd = 'DiffDelete' end
  vim.opt_local.winhighlight = hl
end

local function clear_note()
  if vim.w.jj_previous_winbar ~= nil then
    vim.wo.winbar = vim.w.jj_previous_winbar
    vim.w.jj_previous_winbar = nil
  end
end

local function close_split()
  local left, right = vim.t.jj_review_left, vim.t.jj_review_right
  -- The user may :q either diff pane and keep browsing the sidebar.
  if not right or not api.nvim_win_is_valid(right) then
    if left and api.nvim_win_is_valid(left) then
      right, left = left, nil
    else
      working.new_window(true)
      right = api.nvim_get_current_win()
    end
    vim.t.jj_review_right = right
  end
  api.nvim_set_current_win(right)
  clear_note()
  if left and api.nvim_win_is_valid(left) then api.nvim_win_close(left, false) end
  vim.t.jj_review_left = nil
  if vim.wo.diff then vim.cmd.diffoff() end
  local old = vim.w.jj_diff_style
  if old then
    vim.wo.fillchars = old.fillchars
    vim.wo.winhighlight = old.winhl
    vim.wo.foldenable = old.foldenable
    vim.w.jj_diff_style = nil
  end
end

function M.open(review, entry)
  local file = repo.contents(review, entry)
  close_split()
  local right = vim.t.jj_review_right
  local function note()
    local info = file and metadata.describe(entry, file) or ''
    local heading = review.heading or ''
    -- winbar is a statusline format, not a plain-text field. Keep jj text literal.
    local function literal(s) return (s:gsub('%c', ' '):gsub('%%', '%%%%')) end
    local text = literal(info .. (info ~= '' and heading ~= '' and '  |  ' or '') .. heading)
    if review.subject then
      text = text .. ' · %#Added#+' .. (review.added or '?') .. '%* %#Removed#−' .. (review.removed or '?')
        .. '%* · %<' .. literal(review.subject)
    end
    if text ~= '' then
      vim.w.jj_previous_winbar = vim.wo.winbar
      vim.wo.winbar = text
    end
  end
  if not file then
    vim.t.jj_review_file = nil
    api.nvim_win_set_buf(right, snapshot('Cannot display this file.', '', entry.path))
    note()
    return
  end
  vim.t.jj_review_file = { review = review, entry = entry }
  local deleted = entry.status == 'D'
  local function raw_snapshot()
    local name = review.target:sub(1, 12) .. '/' .. entry.path
    api.nvim_win_set_buf(right, snapshot(file.after, file.ft, name))
  end
  if vim.t.jj_review_layout ~= 'split' then
    local patch = unified.show(right, file, function()
      if deleted then vim.notify('File deleted in this revision'); return false end
      if review.target then
        raw_snapshot()
      else
        if working.read(file.path) ~= file.after then
          vim.notify('File changed since this diff was opened. Select it again before jumping to raw.')
          return false
        end
        working.open(right, file.path)
      end
      clear_note()
      return true
    end)
    note()
    return patch
  end
  if deleted then
    api.nvim_win_set_buf(right, snapshot('', file.ft, 'deleted/' .. entry.path))
  elseif review.target then
    raw_snapshot()
  else
    working.open(right, file.path)
  end
  vim.cmd('leftabove vsplit')
  vim.t.jj_review_left = api.nvim_get_current_win()
  api.nvim_win_set_buf(0, snapshot(file.before, file.ft, review.base .. '/' .. entry.old))
  -- Keep the split layout, but don't paint an entirely new file as one big hunk.
  local compare = entry.status ~= 'A'
  if compare then diff_mode(true) end
  api.nvim_set_current_win(right)
  if compare then diff_mode(false) end
  note()
  vim.cmd.normal({ args = { 'gg' }, bang = true })
  if compare and vim.fn.diff_hlID(1, 1) == 0 then vim.cmd('silent! normal! ]c') end
end

local function active_file()
  local right, left = vim.t.jj_review_right, vim.t.jj_review_left
  if (right and api.nvim_win_is_valid(right)) or (left and api.nvim_win_is_valid(left)) then
    return vim.t.jj_review_file
  end
end

function M.toggle_layout()
  local file = active_file()
  if not file then return vim.notify('Open a jj review first') end
  vim.t.jj_review_layout = vim.t.jj_review_layout == 'split' and 'unified' or 'split'
  M.open(file.review, file.entry)
end

function M.raw()
  local file = active_file()
  if not file then return vim.notify('Open a jj review first') end
  if file.entry.status == 'D' then return vim.notify('File deleted in this revision') end
  if not api.nvim_win_is_valid(vim.t.jj_review_right) then
    -- Only the base pane survived. Restore the target before going raw.
    M.open(file.review, file.entry)
    if not vim.t.jj_review_file then return end
  end
  api.nvim_set_current_win(vim.t.jj_review_right)
  if vim.t.jj_review_layout ~= 'split' then
    if vim.fn.exists(':JJReviewRaw') == 2 then vim.cmd.JJReviewRaw() end
  else
    local pos = api.nvim_win_get_cursor(0)
    close_split()
    api.nvim_win_set_cursor(0, pos)
  end
end

return M
