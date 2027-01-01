-- What happened lately, for bug reports. It is only for people who look for mistakes in the mod, so it isn't translated.
--   storage.history = { next = the place of the next event in the list, list = list of { tick, text } }
local history = {}

history.MOST = 1000 -- events. A new one takes the place of the oldest.

function history.init() storage.history = storage.history or { next = 1, list = {} } end

-- "text" is as in string.format.
function history.add(text, ...)
  local all = storage.history
  all.list[all.next] = { game.tick, string.format(text, ...) }
  all.next = all.next % history.MOST + 1
end

-- The name of a stop with its number, because several stops can have the same name.
function history.stop(entity) return entity.valid and entity.backer_name .. " #" .. entity.unit_number or "a stop that is gone" end

-- The oldest event comes first.
function history.lines()
  local all, lines = storage.history, {}
  for i = 0, #all.list - 1 do
    local event = all.list[(all.next - 1 + (#all.list == history.MOST and i or i + history.MOST - all.next + 1)) % history.MOST + 1]
    lines[#lines + 1] = event[1] .. " " .. event[2]
  end
  return lines
end

return history
