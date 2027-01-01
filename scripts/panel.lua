-- Waybill's window for a train stop. It has the size of the game's own window, and both have the same two tabs
-- on top, so a player can go back and forth.
--   storage.panels[player index] = one of
--     { bar = the train stop }     the game's window is open, with the tabs
--     { stop = the train stop, new, draft, manage, typing }     for "new", "draft" and "manage", see
--       network_row.lua. typing = { line, field, tick } is the number box where the player typed last.
--     { train = a locomotive, new, draft, manage }     see train_panel.lua
--     { wagon = a wagon }     see wagon_panel.lua
--     { overview = true }     see overview.lua
local networks = require("scripts.networks")
local stops = require("scripts.stops")
local check = require("scripts.check")
local wires = require("scripts.wires")
local amounts = require("scripts.amounts")
local errands = require("scripts.errands")
local parts = require("scripts.parts")
local network_row = require("scripts.network_row")
local train_panel = require("scripts.train_panel")
local goods = require("scripts.goods")
local wagon_panel = require("scripts.wagon_panel")
local overview = require("scripts.overview")
local util = require("util")

local panel = {}

local NAME, BAR = "waybill-stop", "waybill-bar"
-- The game's window for a train stop, without interface scale. A mod can't ask for these, so they are measured
-- in pictures. The window has as many columns of trains as the screen has room for. The panel for wires opens
-- next to it by itself.
local GAME = { width = 484, column = 284, height = 772, margin = 232, toolbar = 96 }
-- The width of the panel for wires depends on its texts, and so on how the interface scale rounds the letters.
-- In other languages it may differ, and then the window moves a little.
local WIRES = { [1] = 189.5, [1.25] = 186, [1.5] = 188.6, [1.75] = 186.2, [2] = 188.5 }
local WIRES_ELSE = 188
local TABS = 32
local LEFT = 424 -- the left side, as in the game's window
local WIDTH = 540 -- for text on the right side, also on a small screen
local PLACES = { L = "item/locomotive", C = "item/cargo-wagon", F = "item/fluid-wagon" }
-- The choices of the first box of a line.
local WAYS = {
  { way = "request", text = { "waybill.requests" } },
  { way = "provide", text = { "waybill.provides" } },
  { way = "request", whole = true, text = { "waybill.requests-wire" } },
  { way = "provide", whole = true, text = { "waybill.provides-wire" } },
}
local NAMES = 130 -- for the names of the settings of a line
local MOST_ITEMS = 8 -- how many items of a wire are listed
local STILL_TYPING = 300 -- ticks after the last letter
local REFRESH = 30 -- ticks between two looks at the wires while the window is open

local function tags(action, line, value) return { waybill = action, line = line and line.id, value = value } end
-- For things of the whole stop.
local function tags_of_stop(action, value) return tags(action, nil, value) end

-- One setting of a line: a name, and what the player can set next to it.
local function setting(box, name, caption, tooltip)
  local row = box.add({ type = "flow", name = name })
  row.style.vertical_align = "center"
  row.style.minimal_height = 28
  row.add({ type = "label", caption = caption, tooltip = tooltip }).style.width = NAMES
  return row
end

local function number_row(box, line, field, caption, tooltip)
  local row = setting(box, field, caption, tooltip)
  row.add({
    type = "textfield", name = "amount", text = amounts.text(line, field), lose_focus_on_confirm = true,
    tags = tags("amount", line, field), tooltip = tooltip,
  }).style.width = 110
  parts.text(row, "result", WIDTH - NAMES - 120)
end

local function wire_row(box, stop, line, use)
  local row = setting(box, use, { "waybill." .. use }, { "waybill." .. use .. "-tip" })
  local colors = wires.colors(stop, line, use)
  for _, color in ipairs({ "red", "green" }) do
    row.add({ type = "checkbox", name = color, caption = { "waybill.box-" .. color }, state = colors[color] == true, tags = tags("wire", line, use .. "." .. color) }).style.right_margin = 4
  end
  parts.text(row, "reads", WIDTH - NAMES - 90)
end

-- The choices of the first box of this line. A stop has one request and one provide by wire at most.
local function ways(stop, line)
  local list, selected = {}, 1
  for _, choice in ipairs(WAYS) do
    local mine, taken = choice.way == line.way and (choice.whole or false) == (line.whole or false), false
    for _, other in ipairs(stop.lines) do
      taken = taken or other ~= line and choice.whole and other.whole and other.way == choice.way
    end
    if mine or not taken then list[#list + 1] = choice end
    if mine then selected = #list end
  end
  return list, selected
end

local function add_line(parent, stop, line, open)
  local box = parent.add({ type = "frame", name = "line-" .. line.id, style = "bordered_frame", direction = "vertical" })
  box.style.horizontally_stretchable = true
  local row = box.add({ type = "flow", name = "row" })
  row.style.vertical_align = "center"
  local choices, selected = ways(stop, line)
  local items = {}
  for i, choice in ipairs(choices) do items[i] = choice.text end
  row.add({ type = "drop-down", items = items, selected_index = selected, tags = tags("way", line) }).style.width = 160
  if not line.whole then
    row.add({ type = "choose-elem-button", style = "slot_button_in_shallow_frame", elem_type = "signal", signal = line.item and goods.signal(line.item), tags = tags("item", line), tooltip = { "waybill.item-tip" } }).style.size = 28
  end
  row.add({ type = "empty-widget" }).style.horizontally_stretchable = true
  row.add({ type = "sprite-button", style = "tool_button_red", sprite = "utility/trash", tags = tags("remove", line), tooltip = { "waybill.remove-tip" } })

  -- First the number boxes, then the wires.
  local by_wire = line.whole and "-wire" or ""
  if line.way == "request" then
    if not line.whole then number_row(box, line, "room", { "waybill.room" }, { "waybill.room-tip" }) end
    number_row(box, line, "smallest", { "waybill.smallest" }, { "waybill.smallest-tip" .. by_wire })
    if line.whole then wire_row(box, stop, line, "wanted") end
  else
    number_row(box, line, "hold", { "waybill.hold" }, { "waybill.hold-tip" .. by_wire })
  end
  wire_row(box, stop, line, "stock")
  local nets = setting(box, "netlist", { "waybill.netlist" }, { "waybill.netlist-tip" })
  nets.add({ type = "checkbox", state = line.networks ~= nil, tooltip = { "waybill.netlist-tip" }, tags = tags("own-networks", line) }).style.right_margin = 8
  if line.networks then
    network_row.add(nets, stop.entity.force, line.networks, line.id, open, function(action, value) return tags(action, line, value) end, WIDTH - NAMES - 40)
  end
  parts.text(box, "message", WIDTH)
end

-- What is on the wires, the biggest amounts first. With "amount", it is the text that it gives for each item.
local function wire_text(stop, colors, most, amount)
  local list = {}
  for name, count in pairs(wires.read(stop, colors)) do list[#list + 1] = { name = name, count = count } end
  if #list == 0 then return end
  table.sort(list, function(a, b) return a.count > b.count or (a.count == b.count and a.name < b.name) end)
  local texts = {}
  for i = 1, math.min(#list, most) do
    texts[i] = goods.icon(list[i].name) .. " " .. (amount and amount(list[i].name) or util.format_number(list[i].count))
  end
  local text = table.concat(texts, "  ")
  if #list > most then return { "waybill.and-more", text, #list - most } end
  return text
end

-- What the math in a number box comes to. In a line by wire, that is another amount for each item.
local function result_text(stop, line, field)
  if not amounts.is_math(line, field) then return "" end
  if not line.whole then return "= " .. util.format_number(line[field] or 0) end
  local colors = wires.colors(stop, line, line.way == "request" and "wanted" or "stock")
  local text = wire_text(stop, colors, 4, function(item)
    local value, mistake = amounts.of(line, field, item)
    return mistake and "?" or util.format_number(value or 0)
  end)
  return text and { "", "= ", text } or ""
end

-- What is wrong with the wires, if it is the same for all lines. Otherwise each line says it in its own box.
local function shared_trouble(stop)
  local first = stop.lines[1] and stop.lines[1].trouble
  if not first or #stop.lines == 1 then return end
  local text = serpent.line(first)
  for _, line in ipairs(stop.lines) do if not line.trouble or serpent.line(line.trouble) ~= text then return end end
  return first
end

-- Says again what is on the wires and what is wrong with each line. The boxes stay, so a player who is
-- typing isn't disturbed.
local function show_messages(player)
  local frame, open = player.gui.screen[NAME], storage.panels[player.index]
  local stop = open and open.stop and open.stop.valid and stops.get(open.stop)
  if not (frame and stop) then return end
  local right = frame.window.body.right
  if stop.kind ~= "station" then
    right.here.now.caption = errands.at(open.stop)
    return
  end
  local shared = shared_trouble(stop)
  right.trouble.caption = shared and { "waybill.fix", shared } or ""
  right.trouble.visible = shared ~= nil
  for _, line in ipairs(stop.lines) do
    local box = right.lines["line-" .. line.id]
    for _, use in ipairs({ "wanted", "stock" }) do
      local row = box[use]
      if row then
        local amount = not line.whole and wires.amount(stop, line)
        row.reads.caption = line.whole and (wire_text(stop, wires.colors(stop, line, use), MOST_ITEMS) or { "waybill.reads-nothing" })
          or amount and util.format_number(amount) or ""
        for _, color in ipairs({ "red", "green" }) do
          local blocked = wires.blocked(stop, line, use, color)
          row[color].enabled = not blocked
          row[color].tooltip = blocked or { "waybill." .. color }
        end
      end
    end
    for _, field in ipairs({ "room", "smallest", "hold" }) do
      if box[field] then box[field].result.caption = result_text(stop, line, field) end
    end
    local mistake = check.line(stop, line) or not shared and line.trouble or nil
    if mistake then
      box.message.caption = { "waybill.fix", mistake }
    else
      box.message.caption = line.status and { "waybill.is-" .. line.status.kind, line.status.text } or ""
    end
    box.message.visible = mistake ~= nil or line.status ~= nil
  end
end

-- The tabs on top of the game's own window.
local function draw_bar(player)
  local old, open = player.gui.relative[BAR], storage.panels[player.index]
  if old then old.destroy() end
  if not (open and open.bar and open.bar.valid) then return end
  local bar = player.gui.relative.add({
    type = "frame", name = BAR, style = "invisible_frame",
    anchor = { gui = defines.relative_gui_type.train_stop_gui, position = defines.relative_gui_position.top },
  })
  parts.tabs(bar, "stop")
end

local function window_width(player)
  local room = player.display_resolution.width / player.display_scale - GAME.margin - GAME.width
  return GAME.width + GAME.column * math.max(1, math.min(3, math.floor(room / GAME.column)))
end

-- Puts the window where the game has its own, so that it doesn't jump when the player changes tabs.
local function place(player, root, entity)
  local width = window_width(player)
  for _, color in pairs({ defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green }) do
    local wire = entity.get_wire_connector(color, false)
    if wire and wire.real_connection_count > 0 then width = width + (WIRES[player.display_scale] or WIRES_ELSE) break end
  end
  local screen, scale = player.display_resolution, player.display_scale
  root.location = {
    math.max(0, math.floor((screen.width - width * scale) / 2)),
    math.max(0, math.floor((screen.height - (GAME.toolbar + TABS + GAME.height) * scale) / 2 + 0.5)),
  }
end

-- The left side: what the stop is, its networks and its train.
local function draw_left(left, stop, open)
  local mode = parts.section(left, "mode", { "waybill.mode" })
  local items, selected = { { "waybill.kind-none" } }, 1
  for i, kind in ipairs(stops.KINDS) do
    items[i + 1] = { "waybill.kind-" .. kind }
    if stop and stop.kind == kind then selected = i + 1 end
  end
  mode.add({ type = "drop-down", name = "choice", items = items, selected_index = selected, tags = tags("kind") }).style.width = LEFT - 24
  parts.text(mode, "about", LEFT - 24, { "waybill.about-" .. (stop and stop.kind or stops.has_unused(open.stop) and "none-kept" or "none") })
  if not stop then return end
  if stop.kind == "station" then
    mode.add({ type = "checkbox", name = "buffer", state = stop.buffer == true, caption = { "waybill.buffer" }, tooltip = { "waybill.buffer-tip" }, tags = tags("buffer") })
  end

  local nets, header = parts.section(left, "nets", { "waybill.networks" })
  network_row.add(nets, open.stop.force, stop.networks, "stop", open, tags_of_stop, LEFT - 24, header)

  if stop.kind == "depot" then
    local longest, numbers = parts.section(left, "train", { "waybill.length" }, { "waybill.length-tip" }), {}
    for i = 1, stops.MAX_SIZE do numbers[i] = tostring(i) end
    longest.add({ type = "drop-down", name = "length", items = numbers, selected_index = stop.length, tooltip = { "waybill.length-tip" }, tags = tags("length") }).style.width = 80
    return
  end
  local train = parts.section(left, "train", { "waybill.size", stops.size_text(stop.size) }, { stop.kind == "fuel" and "waybill.size-tip-fuel" or "waybill.size-tip" })
  local places = train.add({ type = "frame", style = "slot_button_deep_frame" }).add({ type = "table", name = "places", style = "filter_slot_table", column_count = 10 })
  for i = 1, #stop.size do
    local kind = stop.size:sub(i, i)
    places.add({
      type = "sprite-button", style = "slot_button", sprite = PLACES[kind], tooltip = { "waybill.place-" .. kind, i },
      mouse_button_filter = { "left", "right" }, tags = tags("place", nil, i),
    })
  end
  if #stop.size < stops.MAX_SIZE then
    places.add({ type = "sprite-button", style = "slot_button", tooltip = { "waybill.add-place" }, tags = tags("add-place") })
  end
end

local function draw_lines(list, stop, open)
  for _, line in ipairs(stop.lines) do add_line(list, stop, line, open) end
  list.add({ type = "button", style = "train_schedule_add_station_button", caption = { "waybill.add-line" }, tags = tags("add") })
end

local function draw_right(right, stop, open)
  if not stop then return end
  if stop.kind ~= "station" then
    local here = parts.section(right, "here", { "waybill.here" })
    parts.text(here, "now", WIDTH)
    if #stop.lines > 0 then parts.text(here, "kept", WIDTH, { "waybill.lines-kept", #stop.lines }) end
    return
  end
  local header = right.add({ type = "frame", style = "subheader_frame" })
  header.style.horizontally_stretchable = true
  header.add({ type = "label", style = "subheader_caption_label", caption = { "waybill.lines" } })
  local trouble = parts.text(right, "trouble", WIDTH)
  trouble.style.margin = { 8, 12, 0, 12 }
  local list = right.add({ type = "scroll-pane", name = "lines", horizontal_scroll_policy = "never", style = "naked_scroll_pane" })
  list.style.padding = 12
  list.style.horizontally_stretchable = true
  list.style.vertically_stretchable = true
  draw_lines(list, stop, open)
end

-- Gives the focus back to the number box where the player was typing, because the box is new.
local function type_on(player, open)
  local typing = open.typing
  if not typing or game.tick - typing.tick > STILL_TYPING or open.new then return end
  local lines = player.gui.screen[NAME].window.body.right.lines
  local box = lines and lines["line-" .. typing.line]
  if box and box[typing.field] then parts.type_in(box[typing.field].amount) end
end

-- Shows, updates or removes the window. It is made only once: the game closes a window that is replaced.
local function draw(player)
  local root, open = player.gui.screen[NAME], storage.panels[player.index]
  local entity = open and (open.stop or open.train)
  if not (open and open.manage and entity.valid) then network_row.close_manage(player) end
  if not (open and open.stop and open.stop.valid) then
    if open and open.stop then storage.panels[player.index] = nil end
    if root then root.destroy() end
    return
  end
  local stop = stops.get(open.stop)
  if not root then
    root = player.gui.screen.add({ type = "frame", name = NAME, style = "invisible_frame", direction = "vertical" })
    parts.tabs(root, "waybill")
    local window = root.add({ type = "frame", name = "window", direction = "vertical" })
    window.style.width = window_width(player)
    -- A small screen has no room for all of it.
    window.style.height = math.min(GAME.height, player.display_resolution.height / player.display_scale - TABS)
    parts.title(window, { "waybill.title" }, root)
    place(player, root, open.stop)
  end
  local window = root.window
  local old = window.body and window.body.right.lines
  if old and stop and stop.kind == "station" then
    -- The list stays, so that it doesn't jump back to the top.
    window.body.left.clear()
    old.clear()
    draw_left(window.body.left, stop, open)
    draw_lines(old, stop, open)
  else
    if window.body then window.body.destroy() end
    local body = window.add({ type = "flow", name = "body" })
    body.style.horizontal_spacing = 12
    local left = body.add({ type = "frame", name = "left", style = "inside_shallow_frame", direction = "vertical" })
    left.style.width = LEFT
    left.style.vertically_stretchable = true
    local right = body.add({ type = "frame", name = "right", style = "inside_shallow_frame", direction = "vertical" })
    right.style.width = window_width(player) - LEFT - 36
    right.style.vertically_stretchable = true
    draw_left(left, stop, open)
    draw_right(right, stop, open)
  end
  show_messages(player)
  type_on(player, open)
end

-- Another player typed in a number box of the same stop.
local function copy_amount(player, line, field)
  local root = player.gui.screen[NAME]
  local lines = root and root.window.body.right.lines
  local box = lines and lines["line-" .. line.id]
  if box and box[field] then box[field].amount.text = amounts.text(line, field) end
  show_messages(player)
end

-- Several players can have the same stop open.
local function each_viewer(entity, run)
  for index, open in pairs(storage.panels) do
    local player = game.get_player(index)
    if player and open.stop and (not open.stop.valid or open.stop == entity) then run(player) end
  end
end

-- What happens when a player uses the window. Each gets the stop's entity, its settings, the line, the
-- element, what the player has open, the value in the tags, and the mouse button. An action that returns
-- "quiet" changes only the messages for the player who did it.
local actions = {}

function actions.kind(entity, _, _, element) stops.set_kind(entity, stops.KINDS[element.selected_index - 1]) end
function actions.buffer(_, stop, _, element) stop.buffer = element.state or nil end
function actions.add(_, stop) stops.add_line(stop) end
function actions.remove(_, stop, line) stops.remove_line(stop, line.id) end
function actions.place(_, stop, _, _, _, index, button)
  if button == defines.mouse_button_type.right then stops.remove_place(stop, index) else stops.turn_place(stop, index) end
end
function actions.length(_, stop, _, element) stop.length = element.selected_index end
actions["add-place"] = function(_, stop) stops.add_place(stop) end
actions["own-networks"] = function(_, stop, line, element)
  line.networks = element.state and {} or nil
  for id in pairs(element.state and stop.networks or {}) do line.networks[id] = true end
end
function actions.item(_, stop, line, element)
  -- The game's window for this also has signals that no train can carry.
  line.item = element.elem_value and goods.key(element.elem_value)
  amounts.refresh(line)
  wires.check(stop)
end
function actions.way(_, stop, line, element)
  local choice = ways(stop, line)[element.selected_index]
  if not choice then return end
  -- Other wires make sense for another kind of line.
  if choice.whole or line.whole then line.stock, line.wanted = nil, nil end
  line.way, line.whole = choice.way, choice.whole
  if line.whole then line.item = nil end
  amounts.refresh(line)
  wires.start_again(stop)
end
function actions.wire(_, stop, line, _, _, value)
  local use, color = value:match("(%a+)%.(%a+)")
  -- The wires may have changed since the box was drawn.
  if wires.blocked(stop, line, use, color) then return end
  wires.toggle(stop, line, use, color)
end
function actions.amount(_, _, line, element, _, field)
  amounts.set(line, field, element.text)
  return "quiet"
end

for name, action in pairs(network_row.actions) do
  actions[name] = function(entity, stop, line, element, open, value)
    return action(entity.force, line or stop, element, open, value)
  end
end

local function draw_for(player)
  draw_bar(player)
  draw(player)
  train_panel.draw(player)
  wagon_panel.draw(player)
  overview.draw(player)
end

-- Everyone may see a change of a network, or of a train in a group.
function panel.draw_all()
  for index in pairs(storage.panels) do
    local player = game.get_player(index)
    if player then draw_for(player) end
  end
end

-- A stop has new settings. The windows of other stops stay as they are, because drawing them closes what a player is
-- choosing there. Only new networks have to show everywhere.
function panel.draw_stop(entity, new_networks)
  if new_networks then return panel.draw_all() end
  each_viewer(entity, draw_for)
end

-- Closes what a player has open, whatever the game thinks is open.
local function close(player)
  storage.panels[player.index] = nil
  draw_for(player)
end

local EVENTS = {
  [defines.events.on_gui_click] = { button = true, ["sprite-button"] = true },
  [defines.events.on_gui_selection_state_changed] = { ["drop-down"] = true },
  [defines.events.on_gui_elem_changed] = { ["choose-elem-button"] = true },
  [defines.events.on_gui_checked_state_changed] = { checkbox = true },
  [defines.events.on_gui_text_changed] = { textfield = true },
  [defines.events.on_gui_confirmed] = { textfield = true },
}

-- What each tab does. Going to another window makes the game close the one that is open.
local TABS_TO = {
  ["tab-waybill"] = function(player, open)
    if not (open.bar and open.bar.valid) then return end
    storage.panels[player.index] = { stop = open.bar }
    draw_for(player)
    player.opened = player.gui.screen[NAME]
  end,
  ["tab-stop"] = function(player, open)
    if open.stop and open.stop.valid then player.opened = open.stop end
  end,
}

-- The window for the networks takes the place of the open one, so that Escape closes only that.
local function open_manage(player, open)
  if open.manage then return end
  open.manage = { gone = {}, names = {} }
  player.opened = network_row.show_manage(player, open)
end
-- Back to the window it came from.
local function close_manage(player, open)
  open.manage = nil
  if open.stop then
    player.opened = player.gui.screen[NAME]
  elseif open.train and open.train.valid then
    player.opened = open.train
  end
  network_row.close_manage(player)
  panel.draw_all()
end
local MANAGE = {
  manage = open_manage,
  ["manage-cancel"] = close_manage,
  ["manage-delete"] = function(player, open, id) if open.manage then network_row.mark_deleted(player, open, id) end end,
  ["manage-done"] = function(player, open)
    if open.manage and network_row.apply(player, open) then close_manage(player, open) end
  end,
}

local function on_gui(event)
  local element = event.element
  if not (element and element.valid and EVENTS[event.name][element.type]) then return end
  local tag, open = element.tags, storage.panels[event.player_index]
  if not (tag.waybill and open) then return end
  -- The name of a network is taken with Enter or a button, not with every letter.
  if element.name == "network" and event.name ~= defines.events.on_gui_confirmed then
    -- Another player may change something that draws this window again, so keep what is typed.
    if tag.waybill == "new-network" then open.draft = { text = element.text } end
    return
  end
  local player = game.get_player(event.player_index)
  if TABS_TO[tag.waybill] then return TABS_TO[tag.waybill](player, open) end
  if MANAGE[tag.waybill] then return MANAGE[tag.waybill](player, open, tag.value) end
  if tag.waybill == "close" then
    player.opened = nil
    -- The game says nothing if this wasn't open for it any more, for example after the player died.
    if storage.panels[player.index] then close(player) end
    return
  end
  if tag.waybill == "show" then return overview.show(player, tag) end
  if tag.waybill == "more" then return overview.more(player, tag.part) end
  if open.train then
    train_panel.act(open, element, tag)
    if tag.waybill == "new-network" then return panel.draw_all() end
    -- Only the windows of trains can show this.
    for index, other in pairs(storage.panels) do
      local viewer = other.train and game.get_player(index)
      if viewer then train_panel.draw(viewer) end
    end
    return
  end
  local action = actions[tag.waybill]
  if not (action and open.stop) then return end
  if not open.stop.valid then return draw(player) end
  local entity, stop = open.stop, stops.get(open.stop)
  local line = stop and tag.line and stops.line(stop, tag.line)
  -- Another player may have removed it.
  if (not stop and tag.waybill ~= "kind") or (tag.line and not line) then return draw(player) end
  open.typing = event.name == defines.events.on_gui_text_changed and { line = tag.line, field = tag.value, tick = event.tick } or nil
  if action(entity, stop, line, element, open, tag.value, event.button) == "quiet" then
    each_viewer(entity, function(viewer)
      if viewer == player then show_messages(viewer) else copy_amount(viewer, line, tag.value) end
    end)
  elseif tag.waybill == "new-network" then
    panel.draw_all()
  else
    each_viewer(entity, draw)
    local root = player.gui.screen[NAME]
    if tag.waybill == "add" and root then root.window.body.right.lines.scroll_to_bottom() end
  end
end

function panel.init() storage.panels = storage.panels or {} end

function panel.close_all()
  for index in pairs(storage.panels) do
    local player = game.get_player(index)
    if player then
      for _, frame in pairs(player.gui.screen.children) do
        if frame.get_mod() == script.mod_name then frame.destroy() end
      end
      for _, frame in pairs(player.gui.relative.children) do
        if frame.get_mod() == script.mod_name then frame.destroy() end
      end
    end
  end
  storage.panels = {}
end

-- The game doesn't say that a window was closed if the player died or left.
local function still_open(player, open)
  if open.overview then return player.opened == player.gui.screen[overview.NAME] end
  local entity = open.bar or open.stop or open.train or open.wagon
  if not entity.valid then return false end
  if open.manage then return player.opened == player.gui.screen[network_row.MANAGE] end
  if open.stop then return player.opened == player.gui.screen[NAME] end
  return player.opened == entity
end

function panel.register()
  script.on_event(defines.events.on_lua_shortcut, function(event)
    if event.prototype_name ~= overview.SHORTCUT then return end
    local player, open = game.get_player(event.player_index), storage.panels[event.player_index]
    if open and open.overview then
      player.opened = nil
      if storage.panels[player.index] then close(player) end
      return
    end
    player.opened = nil -- the game closes what is open now
    storage.panels[player.index] = { overview = true }
    draw_for(player)
    player.opened = player.gui.screen[overview.NAME]
  end)
  for event in pairs(EVENTS) do script.on_event(event, on_gui) end
  script.on_event(defines.events.on_gui_opened, function(event)
    local entity, element, open = event.entity, event.element, nil
    if element and element.valid and (element.name == NAME or element.name == network_row.MANAGE or element.name == overview.NAME) then return end
    if entity and entity.valid and entity.type == "train-stop" then open = { bar = entity } end
    if entity and entity.valid and entity.type == "locomotive" then open = { train = entity } end
    if entity and entity.valid and entity.type == "cargo-wagon" then open = { wagon = entity } end
    if not open and not storage.panels[event.player_index] then return end
    storage.panels[event.player_index] = open
    -- This also removes what is left of the last window, if the game didn't say that it was closed.
    draw_for(game.get_player(event.player_index))
  end)
  script.on_event(defines.events.on_gui_closed, function(event)
    local open, entity, element = storage.panels[event.player_index], event.entity, event.element
    if not open then return end
    local player = game.get_player(event.player_index)
    local name = element and element.valid and element.name
    if name == network_row.MANAGE then
      if open.manage then close_manage(player, open) end
      return
    end
    -- The window that is open also closes when the player goes on to the networks, or from the game's window
    -- to Waybill's.
    if open.manage or (open.stop and name ~= NAME) or (open.overview and name ~= overview.NAME) then return end
    if name ~= NAME and name ~= overview.NAME and not (entity and entity.valid and entity == (open.bar or open.train or open.wagon)) then return end
    storage.panels[event.player_index] = nil
    draw_for(player)
  end)
  script.on_nth_tick(REFRESH, function()
    for index, open in pairs(storage.panels) do
      local player = game.get_player(index)
      if player and not still_open(player, open) then
        close(player)
      elseif player and open.train then
        train_panel.refresh(player)
      elseif player and open.wagon then
        wagon_panel.refresh(player)
      elseif player and open.overview then
        if game.tick % overview.REFRESH == 0 then overview.refresh(player) end
      elseif player and open.stop then
        local stop = stops.get(open.stop)
        if stop then wires.check(stop) end
        show_messages(player)
      end
    end
  end)
  script.on_event(defines.events.on_player_removed, function(event) storage.panels[event.player_index] = nil end)
end

return panel
