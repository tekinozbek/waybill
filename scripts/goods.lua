-- What trains carry. Everywhere in the mod, one kind of goods is a text:
--   "iron-plate"        an item of normal quality
--   "iron-plate/rare"   an item of better quality
--   "fluid/water"       a fluid
-- The names of things in the game never have a "/" in them.
local goods = {}

local parsed = {} -- only what follows from the text itself, so it is the same for all players
local function parse(key)
  local about = parsed[key]
  if not about then
    local first, second = key:match("^(.-)/(.+)$")
    if first == "fluid" then
      about = { type = "fluid", name = second }
    else
      about = { type = "item", name = first or key, quality = second or "normal" }
    end
    parsed[key] = about
  end
  return about
end

-- The text for a signal, or nil if trains can't carry it. A quality may be a name or a prototype.
function goods.key(signal)
  local type_ = signal.type or "item"
  if type_ == "fluid" then return "fluid/" .. signal.name end
  if type_ ~= "item" then return end
  local quality = signal.quality or "normal"
  if type(quality) ~= "string" then quality = quality.name end
  return quality == "normal" and signal.name or signal.name .. "/" .. quality
end

function goods.is_fluid(key) return parse(key).type == "fluid" end
function goods.parts(key) return parse(key) end

-- A mod that made it may be gone.
function goods.exists(key)
  local about = parse(key)
  if about.type == "fluid" then return prototypes.fluid[about.name] ~= nil end
  return prototypes.item[about.name] ~= nil and prototypes.quality[about.quality] ~= nil
end

function goods.signal(key)
  local about = parse(key)
  return { type = about.type, name = about.name, quality = about.quality }
end

-- The same, but always the same table for the same goods. Only for asking the game, so never change it.
function goods.same_signal(key)
  local about = parse(key)
  about.signal = about.signal or goods.signal(key)
  return about.signal
end

-- For counting and inserting items.
function goods.item(key)
  local about = parse(key)
  return { name = about.name, quality = about.quality }
end

function goods.filter(key)
  local about = parse(key)
  return { name = about.name, quality = about.quality, comparator = "=" }
end

-- A fluid has no stacks, so that is nil.
function goods.stack(key)
  local about = parse(key)
  return about.type == "item" and prototypes.item[about.name].stack_size or nil
end

function goods.name(key)
  local about = parse(key)
  if about.type == "fluid" then return prototypes.fluid[about.name].localised_name end
  local name = prototypes.item[about.name].localised_name
  if about.quality == "normal" then return name end
  return { "", name, " (", prototypes.quality[about.quality].localised_name, ")" }
end

-- Its picture in a text.
function goods.icon(key)
  local about = parse(key)
  if about.type == "fluid" then return "[fluid=" .. about.name .. "]" end
  return "[item=" .. about.name .. (about.quality ~= "normal" and ",quality=" .. about.quality or "") .. "]"
end

function goods.on_train(train, key)
  local about = parse(key)
  if about.type == "fluid" then return math.floor(train.get_fluid_count(about.name)) end
  return train.get_item_count({ name = about.name, quality = about.quality, comparator = "=" })
end

-- Everything on a train or in a wagon, as a list of { item, amount }.
local function add_items(list, contents)
  for _, stack in ipairs(contents) do list[#list + 1] = { item = goods.key({ name = stack.name, quality = stack.quality }), amount = stack.count } end
end
local function add_fluids(list, contents)
  for name, amount in pairs(contents) do
    if amount > 0 then list[#list + 1] = { item = "fluid/" .. name, amount = math.max(1, math.floor(amount)) } end
  end
end
function goods.contents(train)
  local list = {}
  add_items(list, train.get_contents())
  add_fluids(list, train.get_fluid_contents())
  return list
end
function goods.in_wagon(wagon)
  local list = {}
  if wagon.type == "fluid-wagon" then
    add_fluids(list, wagon.get_fluid_contents())
  else
    add_items(list, wagon.get_inventory(defines.inventory.cargo_wagon).get_contents())
  end
  return list
end

-- The same for any car. For a locomotive, that is its fuel.
function goods.in_car(car)
  if car.type == "cargo-wagon" or car.type == "fluid-wagon" then return goods.in_wagon(car) end
  local list, fuel = {}, car.type == "locomotive" and car.burner and car.burner.inventory
  if fuel then add_items(list, fuel.get_contents()) end
  return list
end

return goods
