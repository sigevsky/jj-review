-- Snacks Explorer's sidebar and file renderer, with jj as the source instead
-- of a filesystem walk. In particular, removed files still belong in the tree.
local M = {}
local source = 'jj_review'
-- Tabs may independently review the same stack. Keep their last selections
-- separate and let Neovim discard them with the tab.
local function remember(key, path)
  local selected = vim.t.jj_review_selected or {}
  selected[key] = path
  vim.t.jj_review_selected = selected
end
-- Each sidebar keeps its callbacks and windows; only their current tree changes.
local states = setmetatable({}, { __mode = 'k' })

local source_dirs = { java = true, kotlin = true, groovy = true, scala = true, resources = true }
local function child(parent, path, label, entry)
  -- Across revisions the same path can be both a changed file and a directory.
  local id = entry and path or path .. '/'
  local node = parent.children[id]
  if not node then
    node = { id = id, file = path, label = label, entry = entry, children = {} }
    parent.children[id] = node
  end
  return node
end

-- Preserve the first and last components where possible, not a string of initials.
local function fit(label, width)
  if vim.fn.strdisplaywidth(label) <= width then return label end
  local first, rest = label:match('^([^/]+)/(.+)$')
  if not first then return label end
  while rest:find('/', 1, true) do
    rest = rest:match('^[^/]+/(.+)$')
    if vim.fn.strdisplaywidth(first .. '/…/' .. rest) <= width then return first .. '/…/' .. rest end
  end
  return '…/' .. rest
end

local function format(item, picker)
  local chunks = Snacks.picker.format.file(item, picker)
  if item.dir then
    local width = picker.list.win:valid() and vim.api.nvim_win_get_width(picker.list.win.win) or 40
    for _, chunk in ipairs(chunks) do
      if chunk.field == 'file' then chunk[1] = fit(item.text, width - 2 * item.depth - 3) end
    end
  end
  return chunks
end

function M.current()
  return Snacks.picker.get({ source = source, tab = true })[1]
end

local function model_for(root, base, entries, open, title)
  local key = vim.fs.joinpath(root, base)
  local previous = (vim.t.jj_review_selected or {})[key]
  local top = { id = root .. '/', file = root, children = {} }
  local active = entries[1]
  for _, entry in ipairs(entries) do
    local n, rel = top, entry.path
    -- Group conventional JVM sources by module and source set, without loading Gradle.
    local module, set, tail = ('/' .. rel):match('^(.*)/src/([^/]+)/(.+)$')
    if tail and source_dirs[tail:match('^([^/]+)/')] then
      module = module:sub(2)
      local dir = module == '' and root or vim.fs.joinpath(root, module)
      n = child(top, vim.fs.joinpath(dir, 'src', set), (module == '' and vim.fs.basename(root) or module) .. ' · ' .. set)
      -- The ordinary folder for e.g. src/main/AndroidManifest.xml can
      -- coexist with a JVM source-set group rooted at the same path.
      n.group, n.id = true, 'group:' .. n.file .. '/'
      rel = tail
    end
    for dir in rel:gmatch('([^/]+)/') do
      n = child(n, vim.fs.joinpath(n.file, dir), dir)
    end
    child(n, vim.fs.joinpath(root, entry.path), vim.fs.basename(rel), entry)
    if entry.path == previous then active = entry end
  end
  remember(key, active.path)
  return { root = root, key = key, top = top, folded = {}, active = active, open = open,
    title = ('%s · %d files'):format(title, #entries) }
end

local function point(p, id)
  for item, i in p:iter() do
    if item.node_id == id then p.list:view(i); break end
  end
end

local function refresh(p, model, id)
  if not p:filter():is_empty() then p.input:set('', '') end
  p:find({ on_done = function()
    if not p.closed and states[p] == model then point(p, id) end
  end })
end

-- Reflect a jump made from the diff without stealing focus or opening a hidden tree.
function M.reveal(review, path)
  remember(vim.fs.joinpath(review.root, review.target or review.base), path)
  local id = vim.fs.joinpath(review.root, path)
  local p = M.current()
  local hidden = vim.t.jj_review_hidden
  local folded = p and states[p].folded or hidden and hidden.folded or {}
  for dir in pairs(folded) do
    local prefix = dir:gsub('^group:', '')
    if vim.startswith(id, prefix) then folded[dir] = nil end
  end
  if p then refresh(p, states[p], id)
  elseif hidden then vim.t.jj_review_hidden = { folded = folded, cursor = id } end
end

function M.hide(p)
  local state = { folded = states[p].folded, cursor = (p:current() or {}).node_id }
  p:close()
  return state
end

function M.show(root, base, entries, open, title, opts)
  opts = opts or {}
  local model = model_for(root, base, entries, open, title)
  if not opts.keep_view then open(model.active) end
  if opts.hidden then return end
  local restore = opts.restore or {}
  model.folded = restore.folded or {}
  local active_id = restore.cursor or vim.fs.joinpath(root, model.active.path)
  local p = M.current()
  if p then
    states[p] = model
    p.title = model.title
    p:set_cwd(root)
    p.list:set_selected()
    refresh(p, model, active_id)
    p:focus('list')
    return
  end

  local searching = false
  local function finder(_, ctx)
    local current = states[ctx.picker] or model -- initial find runs during picker construction
    local top, folded = current.top, current.folded
    local all = not ctx.filter:is_empty()
    ctx.picker.matcher.opts.keep_parents = all
    local items = {}
    local function visit(n, parent, last)
      local label = n.label or vim.fs.basename(n.file)
      -- One row per uninterrupted directory chain. Keep module headers and branching points.
      while n ~= top and not n.group and not n.entry do
        local id, only = next(n.children)
        if not only or only.entry or next(n.children, id) then break end
        n = only
        label = label .. '/' .. n.label
      end
      local item = { node_id = n.id, file = n.file, text = label, parent = parent, last = last,
        depth = parent and parent.depth + 1 or 0,
        dir = not n.entry, open = not n.entry and (not folded[n.id] or all), entry = n.entry,
        status = n.entry and (' ' .. n.entry.status) or nil }
      items[#items + 1] = item
      if not item.open then return end
      local kids = vim.tbl_values(n.children)
      table.sort(kids, function(a, b)
        if (a.entry == nil) ~= (b.entry == nil) then return a.entry == nil end
        return a.file < b.file
      end)
      for i, child in ipairs(kids) do visit(child, item, i == #kids) end
    end
    visit(top, nil, true)
    return items
  end

  local function working_file(item, reveal)
    if item and item.entry then
      require('jjreview.navigate').working_file(item.entry, { reveal = reveal })
    end
  end

  p = Snacks.picker.pick({
    source = source, title = model.title, cwd = root,
    layout = { preset = 'sidebar', preview = false, layout = {
      width = math.min(62, math.max(30, math.floor(vim.o.columns * 0.32))), min_width = 26,
    } },
    focus = 'list', auto_close = false, jump = { close = false },
    finder = finder, format = format, formatters = { file = { filename_only = true } },
    matcher = { sort_empty = false }, sort = { fields = { 'idx' } },
    filter = { transform = function(_, filter)
      local s = not filter:is_empty()
      if searching ~= s then searching = s; return true end
    end },
    confirm = function(p, item)
      if not item then return end
      local current = states[p]
      if item.dir then current.folded[item.node_id] = item.open; refresh(p, current, item.node_id); return end
      vim.cmd.stopinsert()
      remember(current.key, item.entry.path)
      -- Browsing doesn't change the tree. Rebuilding it here briefly selects the root.
      if not p:filter():is_empty() then
        local parent = item.parent
        while parent do current.folded[parent.node_id] = nil; parent = parent.parent end
        refresh(p, current, item.node_id)
      end
      current.open(item.entry)
      p:focus('list')
    end,
    actions = {
      working_file = function(_, item) working_file(item, false) end,
      reveal_file = function(_, item) working_file(item, true) end,
      review_parent = function(p, item)
        if not item then return end
        local dir = item.open and item or item.parent
        local current = states[p]
        if dir then current.folded[dir.node_id] = true; refresh(p, current, dir.node_id) end
      end,
      expand_all = function(p, item)
        local current = states[p]
        current.folded = {}; refresh(p, current, item and item.node_id or current.top.id)
      end,
    },
    win = { list = { keys = { l = 'confirm', h = 'review_parent', E = 'expand_all', ['/'] = 'focus_input',
      gf = 'working_file', gE = 'reveal_file' } } },
    on_show = function(p)
      -- Snacks equalizes same-side splits as if stacked vertically. These are
      -- side by side, so resizing their height gives half the screen to cmdheight.
      local win = p.layout.root.win
      local split = vim.w[win].snacks_win
      if split and split.position == 'left' then
        split.position = nil
        vim.w[win].snacks_win = split
      end
      states[p] = states[p] or model
      vim.schedule(function() if not p.closed and states[p] == model then point(p, active_id) end end)
    end,
  })
  states[p] = model
end

return M
