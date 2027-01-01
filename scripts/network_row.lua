-- The row of buttons where a player picks networks, for a stop, a line or a train: [All] [Main] [Outposts]
-- One click turns a network on or off. With no network on, it is all of them. Two small buttons make a new
-- network, and open a window to rename and delete them.
local networks = require("scripts.networks")
local parts = require("scripts.parts")

local network_row = {}

network_row.MANAGE = "waybill-networks"

-- "ids" are the networks that are on. "key" tells the rows of a window apart. "tags" makes the tags of an
-- element. "open.new" is the row where the player types the name of a new network, and open.draft = { text, why }
-- is what is typed there and why it can't be used. The small buttons go to
-- "header". Without one there are none.
function network_row.add(parent, force, ids, key, open, tags, width, header)
  local box = parent.add({ type = "flow", name = "networks", direction = "vertical" })
  local row, used
  local function next_row()
    row, used = box.add({ type = "flow" }), 0
    row.style.vertical_align = "center"
  end
  -- The game can't wrap a row by itself, so guess how wide each button is.
  local function button(data, size)
    if used + size > width then next_row() end
    used = used + size
    local element = row.add(data)
    if data.type == "button" then element.style.minimal_width = 0 end
    return element
  end
  next_row()
  button({ type = "button", caption = { "waybill.all" }, toggled = next(ids) == nil, tooltip = { "waybill.all-tip" }, tags = tags("all-networks") }, 60)
  for _, network in pairs(networks.all(force)) do
    button({ type = "button", caption = network.name, toggled = ids[network.id] or false, tooltip = { "waybill.network-tip" }, tags = tags("network", network.id) }, 28 + 8 * networks.length(network.name))
  end
  if open.new == key then
    local draft = open.draft or {}
    local box_new = button({ type = "textfield", name = "network", text = draft.text, tags = tags("new-network"), tooltip = { "waybill.new-network-tip" } }, 160)
    box_new.style.width = 150
    parts.type_in(box_new)
    if draft.why then parts.text(box, "problem", width, { "waybill.fix", draft.why }) end
  end
  if not header then return end
  parts.header_button(header, "utility/add", { "waybill.add-network" }, tags("add-network", key))
  if #networks.all(force) > 0 then
    parts.header_button(header, "utility/rename_icon", { "waybill.manage-tip" }, tags("manage"))
  end
end

-- The window to rename and delete networks. Nothing changes before the player presses Done,
-- and Enter in a name does nothing.
--   open.manage = { gone = ids of networks to delete, names = { [id] = the name when the window opened } }
function network_row.show_manage(player, open)
  network_row.close_manage(player)
  local frame = player.gui.screen.add({ type = "frame", name = network_row.MANAGE, caption = { "waybill.manage" }, direction = "vertical" })
  frame.auto_center = true
  local list = frame.add({ type = "frame", name = "list", style = "inside_shallow_frame_with_padding", direction = "vertical" })
  local rows = list.add({ type = "scroll-pane", name = "rows", horizontal_scroll_policy = "never", style = "naked_scroll_pane" })
  rows.style.maximal_height = 440
  for _, network in pairs(networks.all(player.force)) do
    open.manage.names[network.id] = network.name
    local row = rows.add({ type = "flow", name = "network-" .. network.id })
    row.style.vertical_align = "center"
    row.add({ type = "textfield", name = "network", text = network.name }).style.width = 240
    row.add({ type = "sprite-button", style = "tool_button_red", sprite = "utility/trash", tooltip = { "waybill.delete-network", network.name, networks.users(player.force, network.id) }, tags = { waybill = "manage-delete", value = network.id } })
  end
  parts.text(list, "problem", 270).visible = false
  local buttons = frame.add({ type = "flow", name = "buttons" })
  buttons.style.top_margin = 8
  buttons.add({ type = "button", style = "back_button", caption = { "waybill.cancel" }, tags = { waybill = "manage-cancel" } })
  buttons.add({ type = "empty-widget" }).style.horizontally_stretchable = true
  buttons.add({ type = "button", style = "confirm_button", caption = { "waybill.done" }, tags = { waybill = "manage-done" } })
  return frame
end

function network_row.close_manage(player)
  local frame = player.gui.screen[network_row.MANAGE]
  if frame then frame.destroy() end
end

function network_row.mark_deleted(player, open, id)
  open.manage.gone[id] = true
  local row = player.gui.screen[network_row.MANAGE].list.rows["network-" .. id]
  if row then row.destroy() end
end

-- Does what the player typed and deleted. The answer is false if a name can't be used. Another player may have
-- renamed networks meanwhile, so only names that this player changed count.
function network_row.apply(player, open)
  local list, names, before, problem = player.gui.screen[network_row.MANAGE].list, {}, open.manage.names, nil
  for _, network in pairs(networks.all(player.force)) do
    local id, row = network.id, list.rows["network-" .. network.id]
    if row and row.network.text ~= before[id] then
      names[id] = row.network.text
      if network.name ~= before[id] and network.name ~= names[id] then
        problem = problem or { "waybill.name-changed", before[id], network.name }
        before[id] = network.name -- the next Done is on purpose
      end
    end
  end
  problem = problem or networks.change(player.force, names, open.manage.gone)
  list.problem.visible = problem ~= nil
  list.problem.caption = problem and { "waybill.fix", problem } or ""
  return problem == nil
end

-- What happens when a player uses the row. "owner" has the networks.
network_row.actions = {
  ["all-networks"] = function(_, owner) owner.networks = {} end,
  network = function(_, owner, _, _, id) owner.networks[id] = not owner.networks[id] or nil end,
  ["add-network"] = function(_, _, _, open, key) open.new, open.draft = open.new ~= key and key or nil, nil end,
  ["new-network"] = function(force, owner, element, open)
    local network, why = networks.make(force, element.text)
    if network then owner.networks[network.id] = true end
    -- Enter in an empty box closes it. Any other name that can't be used stays there, with the reason.
    if network or not element.text:find("%S") then
      open.new, open.draft = nil, nil
    else
      open.draft = { text = element.text, why = why }
    end
  end,
}

return network_row
