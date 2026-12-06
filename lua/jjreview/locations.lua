-- Snippets are captured during lookup, so moving through the picker never
-- starts a jj command or substitutes today's file for a historical revision.
local M = {}

function M.add_context(hits, text)
  if #hits == 0 then return end
  local lines = vim.split(text:gsub('\r\n', '\n'), '\n', { plain = true })
  if lines[#lines] == '' then table.remove(lines) end
  local snippets = {}
  for _, hit in ipairs(hits) do
    if not snippets[hit.line] then
      local first = math.max(1, hit.line - 4)
      snippets[hit.line] = { lines = vim.list_slice(lines, first, math.min(#lines, hit.line + 4)),
        row = hit.line - first + 1 }
    end
    hit.context = snippets[hit.line]
  end
end

-- Treat separators and CamelCase boundaries alike: src/test, FooTest.kt,
-- and HTTPTestClient match, but latest/Contest.kt does not.
local function test_path(path)
  local words = path:gsub('(%u)(%u%l)', '%1 %2'):gsub('([%l%d])(%u)', '%1 %2'):lower()
  return words:find('%f[%a]tests?%f[%A]') ~= nil
end

function M.item(hit, stack, origin, word)
  local index = hit.entry.owner or origin
  local change = stack and stack.changes[index]
  local path = hit.entry.path
  local location = (':%d:%d'):format(hit.line, hit.col + 1)
  local file = vim.fs.basename(path) .. location
  local id = change and ('[%d/%d · %s]'):format(index, #stack.changes, change.change) or '@'
  local subject = change and change.subject or 'Working copy'
  local row = hit.context.row
  return { hit = hit, filename = file, change_id = id, subject = subject, test_rank = test_path(path) and 1 or 0,
    change_index = index, change_distance = stack and math.abs(index - origin) or nil,
    text = table.concat({ file, id, subject, path, vim.trim(hit.text) }, ' '),
    pos = { row, hit.col }, end_pos = { row, hit.col + #word },
    preview_title = path .. location }
end

function M.format(item)
  if item.test_rank == 1 then
    return { { item.filename .. '  ' .. item.change_id .. '  ' .. item.subject, 'Added' } }
  end
  return { { item.filename, 'SnacksPickerFile' }, { '  ' }, { item.change_id, 'Identifier' },
    { '  ' }, { item.subject, 'Comment' } }
end

function M.preview(ctx)
  local p, item = ctx.preview, ctx.item
  p:reset()
  p:set_lines(item.hit.context.lines)
  p:set_title(item.preview_title)
  local ft = vim.filetype.match({ filename = item.hit.entry.path })
  if ft then
    -- Having a parser (e.g. for gd) doesn't guarantee highlight queries.
    -- Starting Tree-sitter alone can succeed yet leave the preview uncolored.
    local lang = vim.treesitter.language.get_lang(ft) or ft
    local ok, query = pcall(vim.treesitter.query.get, lang, 'highlights')
    if not (ok and query and #query.captures > 0 and pcall(vim.treesitter.start, ctx.buf, lang)) then
      vim.bo[ctx.buf].syntax = ft
    end
  end
  p:loc()
end

return M
