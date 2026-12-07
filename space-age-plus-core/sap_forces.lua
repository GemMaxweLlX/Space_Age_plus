-- Команды игроков в мультиплеере (control-этап). Чтобы бури, атаки и сообщения касались всех
-- команд, а не только стандартной player.
-- Другие модули: local sap_forces = require("__space-age-plus-core__.sap_forces")

local sap_forces = {}

--- Команды игроков: те, где есть игроки (в том числе вышедшие), и всегда стандартная player.
--- enemy и neutral не входят, как и служебные команды других модов без игроков.
function sap_forces.player_forces()
  local list = {}
  for _, force in pairs(game.forces) do
    local name = force.name
    if name ~= "enemy" and name ~= "neutral" and (name == "player" or #force.players > 0) then
      list[#list + 1] = force
    end
  end
  return list
end

--- Случайная постройка команд игроков на всей поверхности, равновероятно среди всех подходящих.
--- Команда с большей базой получает цель пропорционально чаще; ни одна база не выпадает из выбора.
--- filter — условия find_entities_filtered (type, name, area...) без force и limit.
--- forces — список команд (по умолчанию все команды игроков). Возвращает entity или nil.
function sap_forces.random_entity(surface, filter, forces)
  forces = forces or sap_forces.player_forces()
  if #forces == 0 then return nil end
  local query = {}
  for k, v in pairs(filter) do query[k] = v end
  query.force = forces
  local count = surface.count_entities_filtered(query)
  if count == 0 then return nil end
  -- Порядок поиска одинаков при одинаковом запросе, поэтому k-я найденная — случайная из всех.
  query.limit = math.random(1, count)
  local found = surface.find_entities_filtered(query)
  return found[#found]
end

--- Сообщение всем командам игроков.
function sap_forces.print(message)
  for _, force in pairs(sap_forces.player_forces()) do force.print(message) end
end

--- Изучена ли технология хотя бы одной командой игроков.
function sap_forces.any_researched(tech_name)
  for _, force in pairs(sap_forces.player_forces()) do
    local tech = force.technologies[tech_name]
    if tech and tech.researched then return true end
  end
  return false
end

return sap_forces
