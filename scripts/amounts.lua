-- The number boxes of a line: room, smallest and hold. A player can type math in them, like 512 * s, where s
-- is the stack size of the item of the line.
--   line.typed[field]  what the player typed
--   line[field]        what it comes to
--   line.bad[field]    true if it isn't math
-- A line by wire has many items, and s is another number for each. There line[field] is only right without s,
-- so use amounts.of. A fluid has no stacks, so s is a mistake there.
local goods = require("scripts.goods")

local amounts = {}

local FIELDS = { "room", "smallest", "hold" }
-- To see if math with s can be worked out, when there is no single item. It may work only for some of them. These are
-- tried first, because most items have such stacks, and then all others that are in the game.
local ANY_STACK = { 50, 100, 200, 10, 1 }
local all_stacks -- only what follows from the items in the game, so it is the same for all players
local function stacks_in_game()
  if all_stacks then return all_stacks end
  local seen, list = {}, {}
  for _, stack in ipairs(ANY_STACK) do seen[stack], list[#list + 1] = true, stack end
  for _, item in pairs(prototypes.item) do
    local stack = item.stack_size
    if not seen[stack] then seen[stack], list[#list + 1] = true, stack end
  end
  all_stacks = list
  return list
end
local MOST = 2000000000 -- the biggest amount that a wire can carry is a little more

local function work_out(text, stack)
  local ok, value = pcall(helpers.evaluate_expression, text:lower(), { s = stack })
  if not ok or value ~= value or math.abs(value) == math.huge then return end
  -- 0.1 * 30 is a little less than 3.
  return math.max(0, math.min(math.floor(value + 0.000001), MOST))
end

function amounts.set(line, field, text)
  text = text:match("^%s*(.-)%s*$")
  line.typed, line.bad = line.typed or {}, line.bad or {}
  line.typed[field], line.bad[field] = text ~= "" and text or nil, nil
  local value = 0
  if text ~= "" then
    if line.whole then
      value = nil
      for _, stack in ipairs(stacks_in_game()) do
        value = work_out(text, stack)
        if value then break end
      end
    else
      value = work_out(text, line.item and goods.stack(line.item))
    end
    if not value then line.bad[field], value = true, 0 end
  end
  -- Without a smallest load, Waybill picks one.
  line[field] = (field ~= "smallest" or value > 0) and value or nil
end

-- The amount for one item of a line by wire, or nil if it is automatic. If the math doesn't work for this item, the
-- second answer is true, and then the item can't be used.
function amounts.of(line, field, item)
  local text = line.typed and line.typed[field]
  if not (line.whole and text) then return line[field] end
  local value = work_out(text, goods.stack(item))
  if not value then return nil, true end
  return (field ~= "smallest" or value > 0) and value or nil
end

-- If a box that this line shows has a mistake in it. A provide line keeps what was typed for a request, and
-- the other way around, but it doesn't use it.
function amounts.has_mistake(line)
  local bad = line.bad or {}
  if line.way == "provide" then return bad.hold == true end
  return bad.smallest == true or (bad.room == true and not line.whole)
end

-- Another item may have another stack size.
function amounts.refresh(line)
  for _, field in pairs(FIELDS) do
    if line.typed and line.typed[field] then amounts.set(line, field, line.typed[field]) end
  end
end

-- What to show in the box.
function amounts.text(line, field)
  if line.typed and line.typed[field] then return line.typed[field] end
  local value = line[field]
  return value and value > 0 and tostring(value) or ""
end

-- If the box has math in it, so that it helps to show what it comes to.
function amounts.is_math(line, field)
  local text = line.typed and line.typed[field]
  return text ~= nil and not (line.bad and line.bad[field]) and not text:find("^%d+$")
end

return amounts
