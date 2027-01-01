-- Parts that the windows have in common.
local parts = {}

-- A header, and a flow below it for what belongs to it. Buttons can be added to the header, on the right.
function parts.section(parent, name, caption, tooltip)
  local header = parent.add({ type = "frame", name = name .. "-header", style = "subheader_frame" })
  header.style.horizontally_stretchable = true
  header.add({ type = "label", name = "title", style = "subheader_caption_label", caption = caption, tooltip = tooltip })
  header.add({ type = "empty-widget" }).style.horizontally_stretchable = true
  local content = parent.add({ type = "flow", name = name, direction = "vertical" })
  content.style.padding = 12
  return content, header
end

function parts.header_button(header, sprite, tooltip, tags)
  local button = header.add({ type = "sprite-button", style = "tool_button", sprite = sprite, tooltip = tooltip, tags = tags })
  button.style.size = 24
  return button
end

-- Lets the player go on typing in this box.
function parts.type_in(box)
  box.focus()
  box.select(#box.text + 1, #box.text)
end

-- A text that may need several lines.
function parts.text(parent, name, width, caption)
  local label = parent.add({ type = "label", name = name, caption = caption })
  label.style.single_line = false
  label.style.maximal_width = width
  return label
end

-- The title of a window that a mod makes, with an X. "root" is what the player moves.
function parts.title(window, caption, root)
  local title = window.add({ type = "flow", name = "title", style = "frame_header_flow" })
  title.drag_target = root
  title.style.bottom_padding = 0
  local label = title.add({ type = "label", name = "label", style = "frame_title", caption = caption, ignored_by_interaction = true })
  -- As the game has it in its own windows.
  label.style.top_margin = -3
  label.style.bottom_padding = 3
  local space = title.add({ type = "empty-widget", style = "draggable_space_header", ignored_by_interaction = true })
  space.style.horizontally_stretchable = true
  space.style.height = 24
  title.add({ type = "sprite-button", style = "frame_action_button", sprite = "utility/close", tooltip = { "waybill.close" }, tags = { waybill = "close" } })
end

-- The two tabs above the window of a stop. "here" is the one that is open.
function parts.tabs(parent, here)
  local row = parent.add({ type = "flow", name = "tab-row", direction = "horizontal" })
  row.style.horizontal_spacing = 0
  row.style.left_padding = 8
  for _, tab in ipairs({ "stop", "waybill" }) do
    row.add({
      type = "button", style = "waybill_tab", caption = { "waybill.tab-" .. tab }, toggled = tab == here,
      tags = { waybill = tab == here and "here" or "tab-" .. tab },
    })
  end
end

return parts
