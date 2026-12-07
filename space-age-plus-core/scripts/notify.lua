-- Уведомления в чат с учётом настройки игрока «Уведомления Space Age+» (sap-notifications):
--   all       — всё;
--   important — только важное: открытия, сюжет, события на планетах, ядра;
--   none      — ничего, кроме предупреждений об опасности (они видны всегда).
-- Сообщения в ответ на действие самого игрока (кнопки, окна) сюда не идут — их видно всегда.

local notify = {}

notify.CRITICAL, notify.IMPORTANT, notify.MINOR = 0, 1, 2
local ALLOWED = { all = 2, important = 1, none = 0 }

--- Хочет ли игрок видеть сообщение этого уровня.
function notify.allows(player, level)
  local setting = player.mod_settings["sap-notifications"]
  local max = setting and ALLOWED[setting.value] or 2
  return level <= max
end

function notify.player(player, message, level, options)
  if player and player.valid and notify.allows(player, level or notify.MINOR) then player.print(message, options) end
end

function notify.force(force, message, level, options)
  if not (force and force.valid) then return end
  for _, player in pairs(force.players) do notify.player(player, message, level, options) end
end

return notify
