-- Discover declaration queries from the user's runtime. Parse the target text,
-- not the unified diff (which contains both sides) or a live editor buffer.
local ts = vim.treesitter
local M = {}

local function local_definition(name)
  return name == 'local.definition' or (name:match('^local%.definition%.') ~= nil
    and name ~= 'local.definition.associated' and name ~= 'local.definition.import')
end

local function queries(lang)
  local result = {}
  for _, kind in ipairs({ 'tags', 'locals', 'jjreview' }) do
    local ok, query = pcall(ts.query.get, lang, kind)
    if ok and query then
      local names, definitions = {}, {}
      for id, name in ipairs(query.captures) do
        if kind == 'tags' then
          if name == 'name' then names[id] = true end
          if name:match('^definition%.') then definitions[id] = true end
        elseif (kind == 'locals' and local_definition(name)) or (kind == 'jjreview' and name == 'name') then
          names[id] = true
        end
      end
      if next(names) and (kind ~= 'tags' or next(definitions)) then
        result[#result + 1] = { query = query, names = names, definitions = kind == 'tags' and definitions }
      end
    end
  end
  return result
end

-- Collect identifier nodes with this spelling, excluding query-recognized
-- declarations. Inspect only exact syntax nodes, not comments/string contents.
local function usages(root, text, word, declared)
  local hits, row, start = {}, 0, 1
  for line in (text .. '\n'):gmatch('(.-)\n') do
    local col = 1
    while true do
      local a, b = line:find(word, col, true)
      if not a then break end
      if not declared[start + a - 2] then
        local node = root:named_descendant_for_range(row, a - 1, row, b)
        if node then
          local kind = node:type()
          local r1, c1, r2, c2 = node:range()
          if r1 == row and r2 == row and c1 == a - 1 and c2 == b
            and (kind:find('identifier', 1, true) or kind:match('_name$') or kind == 'name' or kind == 'variable') then
            hits[#hits + 1] = { line = row + 1, col = a - 1, text = line:gsub('\r$', '') }
          end
        end
      end
      col = b + 1
    end
    row, start = row + 1, start + #line + 1
  end
  return hits
end

local function parse(lang, providers, text, word, references)
  local parser = ts.get_string_parser(text, lang)
  local root = parser:parse()[1]:root()
  local result, seen = {}, {}
  for _, provider in ipairs(providers) do
    -- A tags query can also capture @name for calls or other references. Only
    -- pair it with @definition.* from the *same* match.
    for _, match in provider.query:iter_matches(root, text) do
      local definition = not provider.definitions
      for id in pairs(match) do if provider.definitions and provider.definitions[id] then definition = true end end
      if definition then
        for id, nodes in pairs(match) do
          if provider.names[id] then
            for _, node in ipairs(nodes) do
              if ts.get_node_text(node, text) == word then
                local row, col, byte = node:start()
                if not seen[byte] then
                  seen[byte] = true
                  local start = byte - col + 1
                  local stop = text:find('\n', byte + 1, true) or #text + 1
                  result[#result + 1] = { line = row + 1, col = col, text = text:sub(start, stop - 1):gsub('\r$', '') }
                end
              end
            end
          end
        end
      end
    end
  end
  if references then return usages(root, text, word, seen) end
  table.sort(result, function(a,b) return a.line < b.line or (a.line == b.line and a.col < b.col) end)
  return result
end

-- Minimal fallback on machines with no JVM grammar/queries. Never use text
-- matches to second-guess an available parser that found zero definitions.
local function jvm(line, word, java)
  if not word:match('^[%a_][%w_]*$') then return end
  local i, j = line:find('%f[%w_]' .. word .. '%f[^%w_]')
  if not i or line:match('^%s*[/"*]') then return end
  local before, after = line:sub(1, i - 1), line:sub(j + 1)
  local trimmed = vim.trim(before)
  local keyword = trimmed:match('([%a_]+)$')
  if ({ class=true, interface=true, object=true, enum=true, record=true, typealias=true, val=true, var=true })[keyword] then return i end
  if not after:match('^%s*%(') then return end
  if not java then
    if before:match('%f[%w_]fun%s+[^=;(){}]*$') then return i end
  elseif before:match('%s$') and trimmed:match('^[%w_@.,%s%[%]<>?]+$') and not trimmed:match('[.]$') then
    for token in trimmed:gmatch('[%a_]+') do
      if ({ ['return']=true, new=true, throw=true, ['else']=true, yield=true })[token] then return end
    end
    return i
  end
end

-- Cache provider discovery per lookup (including missing parsers). No language
-- installations, project index or buffer attachment as a side effect of gd.
function M.lookup(references)
  local cache = {}
  return function(path)
    local ft = vim.filetype.match({ filename = path })
    if not ft then return end
    local lang = ts.language.get_lang(ft) or ft
    if cache[lang] == nil then
      local loaded, available = pcall(ts.language.add, lang)
      local providers = loaded and available and queries(lang) or {}
      cache[lang] = false
      if #providers > 0 then
        cache[lang] = function(text, word)
          local ok, hits = pcall(parse, lang, providers, text, word, references)
          if ok then return hits end
          vim.notify_once(('jj-review: %s declaration query failed: %s'):format(lang, hits), vim.log.levels.WARN)
          return {}
        end
      elseif not references and (lang == 'kotlin' or lang == 'java') then
        cache[lang] = function(text, word)
          local hits, row = {}, 0
          for line in (text .. '\n'):gmatch('(.-)\n') do
            row = row + 1; line = line:gsub('\r$', '')
            local col = jvm(line, word, lang == 'java')
            if col then hits[#hits + 1] = { line = row, col = col - 1, text = line } end
          end
          return hits
        end
      end
    end
    return cache[lang]
  end
end
return M
