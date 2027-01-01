-- Alerts for all players of a team. They go away by themselves after a while, so call alerts.show again and again
-- while there is a reason. The same alert is only shown once. A click on it opens the map at the entity.
local alerts = {}

alerts.STOP = { type = "item", name = "train-stop" }
alerts.TRAIN = { type = "item", name = "locomotive" }

function alerts.clear(entity, icon)
  if not entity.valid then return end
  for _, player in pairs(entity.force.players) do
    player.remove_alert({ entity = entity, type = defines.alert_type.custom, icon = icon })
  end
end

function alerts.show(entity, icon, message, force)
  if not force then alerts.clear(entity, icon) end
  for _, player in pairs((force or entity.force).players) do player.add_custom_alert(entity, icon, message, true) end
end

return alerts
