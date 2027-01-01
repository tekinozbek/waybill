-- The modes of a stop, in the order of the list in its window.
local kinds = {}

kinds.ALL = { "station", "buffer", "depot", "fuel", "cleanup" }

-- If the stop requests and provides items. All other stops may have lines too, but those only wait for the player to go back.
function kinds.has_lines(stop) return stop.kind == "station" or stop.kind == "buffer" end

return kinds
