-- Literal filenames only: :edit expands %, # and wildcards. bufadd resolves
-- existing buffers without evaluating Ex filename syntax.
local api = vim.api
local M = {}

local function edited_text(buf)
  local opt = vim.bo[buf]
  local sep = ({ dos = '\r\n', mac = '\r' })[opt.fileformat] or '\n'
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local text = table.concat(lines, sep)
  local empty = #lines == 1 and text == '' and api.nvim_buf_call(buf, function() return vim.fn.wordcount().bytes == 0 end)
  if opt.endofline and not empty then text = text .. sep end
  return text
end

function M.read(path)
  if (vim.uv.fs_lstat(path) or {}).type ~= 'file' then return nil, 'Not a regular file: ' .. path end
  local buf = vim.fn.bufadd(path)
  if buf == 0 then return nil, 'Cannot open buffer for ' .. path end
  if api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified then
    return edited_text(buf), nil, true
  end
  local file, err = io.open(path, 'rb')
  if not file then return nil, err end
  local text, reason = file:read('*a')
  file:close()
  return text, reason
end

-- Don't leave the :tabnew / :vnew placeholder in the buffer switcher
-- when we replace it with a review or a working file.
function M.new_window(split)
  if split then vim.cmd('botright vnew') else vim.cmd.tabnew() end
  if api.nvim_buf_get_name(0) == '' and vim.bo.buftype == '' and not vim.bo.modified then
    vim.bo.bufhidden = 'wipe'
  end
end

function M.open(win, path)
  local buf = vim.fn.bufadd(path)
  assert(buf > 0, 'Cannot open buffer for ' .. path)
  if api.nvim_buf_is_loaded(buf) and not vim.bo[buf].modified then
    vim.cmd.checktime(tostring(buf))
  else
    vim.fn.bufload(buf)
  end
  vim.bo[buf].buflisted = true
  api.nvim_win_set_buf(win, buf)
end

return M
