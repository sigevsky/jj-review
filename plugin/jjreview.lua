if vim.g.loaded_jjreview then return end
vim.g.loaded_jjreview = true

local function command(name, action, desc)
  vim.api.nvim_create_user_command(name, function(cmd)
    require('jjreview')[action](cmd.args ~= '' and cmd.args or nil)
  end, { nargs = '?', desc = desc })
end

command('JJReview', 'pick', 'Review changes from a base revision to the working copy')
command('JJStackReview', 'stack', 'Review non-empty changesets in <base>..@, oldest first')
