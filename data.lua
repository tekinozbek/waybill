local util = require("util")

-- A button that looks like one of the game's tabs. A real tab always brings a window of its own.
local styles = data.raw["gui-style"].default
local tab, frame_tab = styles.tab, styles.frame_tab
styles.waybill_tab = {
  type = "button_style",
  font = tab.font,
  default_font_color = tab.default_font_color,
  hovered_font_color = tab.default_font_color,
  clicked_font_color = tab.selected_font_color,
  selected_font_color = tab.selected_font_color,
  selected_hovered_font_color = tab.selected_font_color,
  selected_clicked_font_color = tab.selected_font_color,
  minimal_width = 108,
  height = frame_tab.height,
  -- A button cuts off what is below its padding, unlike a tab.
  top_padding = 1,
  bottom_padding = 1,
  left_padding = tab.left_padding,
  right_padding = tab.right_padding,
  default_graphical_set = tab.default_graphical_set,
  hovered_graphical_set = tab.hovered_graphical_set,
  clicked_graphical_set = tab.clicked_graphical_set,
  selected_graphical_set = frame_tab.selected_graphical_set,
  selected_hovered_graphical_set = frame_tab.selected_graphical_set,
  selected_clicked_graphical_set = frame_tab.selected_graphical_set,
  left_click_sound = tab.left_click_sound,
}

-- A place for any cargo or fluid wagon. The game has no picture of a *.
data:extend({ { type = "sprite", name = "waybill-any-wagon", filename = "__waybill__/graphics/any-wagon.png", size = 64, flags = { "gui-icon" } } })

-- A wire point: a connector in the middle of the track that says on its wires what is above it, see scripts/points.lua.
-- It looks like the ones that the game puts on its machines. The game would draw its picture above the wagon, so the
-- entity has none, and the mod draws one below. The game draws the wires, always above the trains.
local connectors = circuit_connector_definitions.create_vector(universal_connector_template, {
  { variation = 4, show_shadow = true }, { variation = 2, show_shadow = true }, { variation = 0, show_shadow = true }, { variation = 6, show_shadow = true },
})
local empty = util.empty_sprite()
local pins = {}
for i, direction in ipairs({ "north", "east", "south", "west" }) do
  local sprites = connectors[i].sprites
  data:extend({ {
    type = "sprite", name = "waybill-wire-point-" .. direction,
    layers = { sprites.connector_shadow, sprites.wire_pins_shadow, sprites.connector_main, sprites.wire_pins },
  } })
  pins[i] = connectors[i].points
end
data:extend({
  {
    type = "item", name = "waybill-wire-point", stack_size = 50,
    icons = {
      { icon = "__base__/graphics/icons/shortcut-toolbar/mip/new-red-wire-x56.png", icon_size = 56, shift = { -4, 0 } },
      { icon = "__base__/graphics/icons/shortcut-toolbar/mip/new-green-wire-x56.png", icon_size = 56, shift = { 4, 0 } },
    },
    hidden = true, flags = { "only-in-cursor" }, subgroup = "train-transport",
  },
  {
    -- Nobody has it, so a wagon slot with a filter for it stays empty.
    type = "item", name = "waybill-blocked", stack_size = 1,
    icon = "__core__/graphics/icons/mip/not-available.png", icon_size = 32,
    hidden = true, flags = { "only-in-cursor" }, subgroup = "train-transport",
  },
  {
    type = "constant-combinator",
    name = "waybill-wire-point",
    icons = {
      { icon = "__base__/graphics/icons/shortcut-toolbar/mip/new-red-wire-x56.png", icon_size = 56, shift = { -4, 0 } },
      { icon = "__base__/graphics/icons/shortcut-toolbar/mip/new-green-wire-x56.png", icon_size = 56, shift = { 4, 0 } },
    },
    flags = {
      "placeable-off-grid", "player-creation", "not-on-map", "not-deconstructable",
      "not-upgradable", "no-copy-paste", "not-in-kill-statistics", "not-flammable", "not-repairable",
    },
    -- Without "not-rotatable", because the game refuses to turn a blueprint that has such a part.
    hidden = true,
    -- Only so that the game puts it in blueprints. No one needs the item.
    placeable_by = { item = "waybill-wire-point", count = 1 },
    allow_copy_paste = false,
    max_health = 100,
    collision_mask = { layers = {} },
    collision_box = { { -0.35, -0.35 }, { 0.35, 0.35 } },
    selection_box = { { -0.35, -0.35 }, { 0.35, 0.35 } },
    selection_priority = 200, -- above the wagon and the rail
    icon_draw_specification = { scale = 0.7 },
    sprites = empty,
    activity_led_sprites = empty,
    activity_led_light_offsets = { { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 } },
    circuit_wire_connection_points = pins,
    circuit_wire_max_distance = data.raw["constant-combinator"]["constant-combinator"].circuit_wire_max_distance,
  },
  -- When a player clicks something to open it, see points.open.
  { type = "custom-input", name = "waybill-open", key_sequence = "", linked_game_control = "open-gui", consuming = "none" },
  {
    type = "shortcut", name = "waybill-overview", action = "lua", toggleable = true,
    localised_name = { "waybill.overview" },
    icon = "__base__/graphics/icons/train-stop.png", icon_size = 64,
    small_icon = "__base__/graphics/icons/train-stop.png", small_icon_size = 64,
  },
})
