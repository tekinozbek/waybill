-- The panel next to the window of a cargo wagon: what is in it, and what it should pick up or give away. The game has
-- no window for a fluid wagon, so only the panel of the locomotive shows those.
-- storage.panels[player index] = { wagon = a cargo wagon }
local goods = require("scripts.goods")
local cargo = require("scripts.cargo")
local parts = require("scripts.parts")
local trains = require("scripts.trains")
local train_panel = require("scripts.train_panel")
local util = require("util")

local wagon_panel = {}

wagon_panel.NAME = "waybill-wagon"
local WIDTH = 300

local function number_of(wagon)
  for i, other in ipairs(cargo.wagons(wagon.train)) do if other == wagon then return i end end
end

-- The rows only change place when the items do, so numbers can be written into the old ones.
local function fill(body, wagon)
  local list, record = cargo.of(wagon), trains.sync(wagon.train)
  -- Its train may have changed.
  body["now-header"].title.caption = { "waybill.wagon", number_of(wagon), wagon.train.id }
  body.now.status.caption = train_panel.status(record)
  body.load.nothing.visible = #list == 0
  local rows = body.load.rows
  rows.visible = #list > 0
  local kinds = {}
  for i, one in ipairs(list) do kinds[i] = one.item end
  kinds = table.concat(kinds, " ")
  if rows.tags.kinds ~= kinds then
    rows.clear()
    rows.tags = { kinds = kinds }
    for _, head in ipairs({ "item", "here", "load", "give" }) do
      rows.add({ type = "label", style = "bold_label", caption = { "waybill.wagon-" .. head }, tooltip = { "waybill.wagon-" .. head .. "-tip" } })
    end
    for i, one in ipairs(list) do
      rows.add({ type = "label", caption = goods.icon(one.item), tooltip = goods.name(one.item) })
      for _, field in ipairs({ "here", "load", "give" }) do rows.add({ type = "label", name = field .. i }) end
    end
  end
  local function show(name, amount) rows[name].caption = amount and amount > 0 and util.format_number(amount) or "–" end
  for i, one in ipairs(list) do
    show("here" .. i, one.here)
    show("load" .. i, one.load and math.max(0, one.load - one.here))
    show("give" .. i, one.give)
  end
end

function wagon_panel.refresh(player)
  local frame, open = player.gui.relative[wagon_panel.NAME], storage.panels[player.index]
  if frame and open.wagon.valid then fill(frame.body, open.wagon) end
end

function wagon_panel.draw(player)
  local old, open = player.gui.relative[wagon_panel.NAME], storage.panels[player.index]
  if old then old.destroy() end
  if not (open and open.wagon and open.wagon.valid) then return end
  local wagon = open.wagon
  local frame = player.gui.relative.add({
    type = "frame", name = wagon_panel.NAME, caption = { "waybill.title" }, direction = "vertical",
    anchor = { gui = defines.relative_gui_type.container_gui, position = defines.relative_gui_position.right },
  })
  local body = frame.add({ type = "frame", name = "body", style = "inside_shallow_frame", direction = "vertical" })
  parts.text(parts.section(body, "now", ""), "status", WIDTH)
  local load = parts.section(body, "load", { "waybill.load" })
  parts.text(load, "nothing", WIDTH, { "waybill.wagon-nothing" })
  local rows = load.add({ type = "table", name = "rows", column_count = 4 })
  rows.style.horizontal_spacing = 16
  for column = 2, 4 do rows.style.column_alignments[column] = "right" end
  fill(body, wagon)
end

return wagon_panel
