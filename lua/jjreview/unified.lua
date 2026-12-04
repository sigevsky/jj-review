local api = vim.api
local ns = api.nvim_create_namespace('jj-review-unified')
local M = {}

local function highlight(buf, spans)
  for _, span in ipairs(spans) do
    local added = span.sign == '+'
    for row = span.row, span.row + span.count - 1 do
      api.nvim_buf_set_extmark(buf, ns, row, 0, {
        sign_text = span.sign, sign_hl_group = added and 'Added' or 'Removed',
        line_hl_group = added and 'DiffAdd' or 'DiffDelete', priority = 150,
      })
    end
  end
end

local function jump(hunks, step)
  local row = api.nvim_win_get_cursor(0)[1]
  local first, last = 1, #hunks
  if step < 0 then first, last = last, first end
  for i = first, last, step do
    if (hunks[i] - row) * step > 0 then
      api.nvim_win_set_cursor(0, { hunks[i], 0 })
      return
    end
  end
end

function M.show(win, file, open_raw)
  local patch = require('jjreview.patch').build(file.before, file.after)
  local buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_name(buf, ('jj-review://%d/unified/%s'):format(buf, file.path))
  api.nvim_buf_set_lines(buf, 0, -1, false, patch.lines)
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].filetype = file.ft
  vim.bo[buf].modifiable = false
  api.nvim_win_set_buf(win, buf)
  highlight(buf, patch.spans)
  api.nvim_win_set_cursor(win, { patch.hunks[1] or 1, 0 })
  for key, step in pairs({ [']c'] = 1, ['[c'] = -1 }) do
    vim.keymap.set('n', key, function() jump(patch.hunks, step) end, { buffer = buf, desc = 'Jump to changed hunk' })
  end
  api.nvim_buf_create_user_command(buf, 'JJReviewRaw', function()
    local pos = api.nvim_win_get_cursor(win)
    local row = patch.target[pos[1]] or 1
    if open_raw() then api.nvim_win_set_cursor(win, { math.min(row, api.nvim_buf_line_count(0)), pos[2] }) end
  end, {})
end

return M
