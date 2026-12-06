-- Review-local declaration search. Batch immutable jj reads; live comparisons
-- still consult editor buffers so unsaved changes are never hidden by a cache.
local repo = require('jjreview.repo')
local M = {}

function M.run(session, word, valid, finish, references)
  local entries, review = session.entries, session.review
  local provider = require('jjreview.definitions').lookup(references)
  local index, scanned, hits = 0, 0, {}
  local stopped, progress = false, nil
  local function report(status, message)
    progress = vim.api.nvim_echo({ { message } }, false, {
      id = progress, kind = 'progress', title = 'jj-review: ' .. word, source = 'jj-review',
      percent = math.floor(100 * scanned / math.max(1, #entries)), status = status,
    })
  end
  local function stop(message, status)
    stopped = true
    if progress then report(status or 'success', message) end
  end
  local function active()
    if stopped then return false end
    if not valid() then stop('Lookup cancelled'); return false end
    return true
  end
  local function tick()
    if not active() then return end
    report('running', ('Searching reviewed files (%d/%d)'):format(scanned, #entries))
    vim.defer_fn(tick, 150)
  end
  vim.defer_fn(tick, 180) -- no spinner flash for fast lookups

  local function guarded(fn)
    return function(...)
      if not active() then return end
      local ok, err = pcall(fn, ...)
      if not ok then stop('Lookup failed', 'failed'); vim.notify(tostring(err), vim.log.levels.ERROR) end
    end
  end
  local next_batch
  next_batch = guarded(function()
    if index == #entries then
      stop('Lookup complete'); finish(hits); return
    end
    local batch, readers = {}, {}
    -- Limit both argv size and time spent discovering language providers per turn.
    for i = index + 1, math.min(index + 24, #entries) do
      local entry = entries[i]
      local reader = entry.status ~= 'D' and provider(entry.path)
      if reader then batch[#batch + 1] = entry; readers[entry.path] = reader
      else scanned = scanned + 1 end
      index = i
    end
    if #batch == 0 then return vim.schedule(next_batch) end
    local function inspect(files)
      local i = 0
      local step
      step = guarded(function()
        i = i + 1
        local entry = batch[i]
        if not entry then return vim.schedule(next_batch) end
        local text = files and files[entry.path] or repo.target_text(review, entry)
        if text and text:find(word, 1, true) and not text:find('\0', 1, true) then
          local matches = readers[entry.path](text, word)
          require('jjreview.locations').add_context(matches, text)
          for _, hit in ipairs(matches) do
            hit.entry = entry; hits[#hits + 1] = hit
          end
        end
        scanned = scanned + 1
        vim.schedule(step)
      end)
      step()
    end
    if review.target then repo.target_batch(review, batch, guarded(inspect)) else inspect() end
  end)
  next_batch()
end
return M
