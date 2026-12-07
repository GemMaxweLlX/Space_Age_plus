-- Постоянная магнитная буря Echaris.
--
-- Машины: surface.global_effect замедляет все машины; стабилизаторы (маяки) получают
--         скрытый модуль, который ровно компенсирует текущий уровень бури в их зоне.
-- Дроны (решение I6, смешанный вариант): вне зоны стабилизатора дроны получают урон и
--         разряжаются; роботодоки вне зоны теряют энергию и не заряжают дронов.
--         Factorio не позволяет скриптом выключить роботодок, поэтому "сидят дома"
--         сделано через обесточивание.

local sap_registry = require("__space-age-plus-core__.sap_registry")

local storm = {}

storm.TICK_INTERVAL = 30 -- четверть работы раз в полсекунды (каждый дрон — раз в 2 секунды)
local PHASES = 4

local SURFACE = "echaris"
local STABILIZER = "sap-storm-stabilizer"
local PENALTY = { 0.3, 0.4, 0.5 } -- замедление машин по уровням бури
local LEVEL_MIN_TICKS = 3 * 60 * 60 -- уровень держится 3-8 минут
local LEVEL_MAX_TICKS = 8 * 60 * 60
local ROBOT_DAMAGE_FRACTION = 0.04 -- доля здоровья за проверку
local ROBOT_ENERGY_DRAIN = 0.15 -- доля энергии за проверку
local PROTECTED_ROBOTS = { -- дроны Mk2 со встроенной защитой от бури
  ["sap-logistic-robot-mk2"] = true,
  ["sap-construction-robot-mk2"] = true,
}

-- Стабилизаторы и роботодоки Echaris ведутся по событиям постройки (sap_registry).
local stabilizers = sap_registry.new("storm-stabilizers", { names = { STABILIZER }, surface = SURFACE })
local roboport_registry = sap_registry.new("storm-roboports", { types = { "roboport" }, surface = SURFACE })
storm.stabilizers, storm.roboports = stabilizers, roboport_registry

local function state()
  storage.storm = storage.storm or { level = 2, next_change = 0, stabilizers = {} }
  return storage.storm
end

local function lulled(s)
  return s.lull_until ~= nil and game.tick < s.lull_until
end

--- Уровень, который действует сейчас: 0 во время затишья.
local function effective_level(s)
  return lulled(s) and 0 or s.level
end

local function get_surface()
  local surface = game.get_surface(SURFACE)
  return surface and surface.valid and surface or nil
end

local function zone_radius()
  return prototypes.entity[STABILIZER].get_supply_area_distance() + 1
end

-- Зоны стабилизаторов: позиции собираются один раз за проверку и раскладываются по клеткам
-- размером с радиус зоны, чтобы проверка дрона была в Lua, без запроса к игре.
local function build_zones(surface, radius)
  local cells = {}
  for _, stabilizer in pairs(stabilizers:list(surface)) do
    local p = stabilizer.position
    local cx, cy = math.floor(p.x / radius), math.floor(p.y / radius)
    local column = cells[cx]
    if not column then column = {} cells[cx] = column end
    local cell = column[cy]
    if not cell then cell = {} column[cy] = cell end
    cell[#cell + 1] = p.x
    cell[#cell + 1] = p.y
  end
  return cells
end

local function protected(zones, position, radius)
  local px, py = position.x, position.y
  local cx, cy = math.floor(px / radius), math.floor(py / radius)
  local r2 = radius * radius
  for dx = -1, 1 do
    local column = zones[cx + dx]
    if column then
      for dy = -1, 1 do
        local cell = column[cy + dy]
        if cell then
          for i = 1, #cell, 2 do
            local x, y = cell[i] - px, cell[i + 1] - py
            if x * x + y * y <= r2 then return true end
          end
        end
      end
    end
  end
  return false
end

-- Модули стабилизаторов -------------------------------------------------------

-- Уровень 0 — затишье (событие «Магнитное затишье»): буря не замедляет машины, стабилизаторам
-- нечего компенсировать, поэтому модуль вынимается, чтобы не ускорять машины сверх нормы.
local function refresh_stabilizer(entity, level)
  local inventory = entity.get_module_inventory()
  if not inventory then return end
  if level == 0 then
    if not inventory.is_empty() then inventory.clear() end
    return
  end
  local wanted = "sap-storm-compensation-" .. level
  if inventory.get_item_count(wanted) == 1 and #inventory.get_contents() == 1 then return end
  inventory.clear()
  inventory.insert({ name = wanted, count = 1 })
end

local function refresh_all_stabilizers(surface, level)
  for _, entity in pairs(stabilizers:list(surface)) do
    refresh_stabilizer(entity, level)
  end
end

function storm.on_stabilizer_built(event)
  local entity = event.entity
  if entity and entity.valid and entity.surface.name == SURFACE then
    stabilizers:add(entity)
    refresh_stabilizer(entity, effective_level(state()))
  elseif entity and entity.valid then
    -- Вне Echaris стабилизатор не нужен и не должен ускорять машины.
    local inventory = entity.get_module_inventory()
    if inventory then inventory.clear() end
  end
end

-- Уровень бури ----------------------------------------------------------------

local function apply_level(surface, level)
  surface.global_effect = level > 0 and { speed = -PENALTY[level] } or nil
  refresh_all_stabilizers(surface, level)
end

local function update_level(surface)
  local s = state()
  if s.lull_until and not lulled(s) then
    -- Затишье кончилось: буря возвращается с прежней силой.
    s.lull_until = nil
    apply_level(surface, s.level)
  end
  if lulled(s) or game.tick < s.next_change then return end
  s.level = math.random(1, #PENALTY)
  s.next_change = game.tick + math.random(LEVEL_MIN_TICKS, LEVEL_MAX_TICKS)
  apply_level(surface, s.level)
end

-- Дроны и роботодоки -----------------------------------------------------------

local function hit_robots(robots, zones, radius, phase)
  for i = phase + 1, #robots, PHASES do
    local robot = robots[i]
    if robot.valid and not PROTECTED_ROBOTS[robot.name] and not protected(zones, robot.position, radius) then
      robot.energy = robot.energy * (1 - ROBOT_ENERGY_DRAIN)
      robot.damage(robot.max_health * ROBOT_DAMAGE_FRACTION, "neutral", "electric")
    end
  end
end

local function drain_roboports(roboports, zones, radius, phase)
  for i = phase + 1, #roboports, PHASES do
    local roboport = roboports[i]
    if roboport.valid and not protected(zones, roboport.position, radius) then
      roboport.energy = 0
    end
  end
end

-- События ---------------------------------------------------------------------

function storm.on_tick()
  local surface = get_surface()
  if not surface then return end
  -- Работа разбита на 4 части: каждые 30 тиков обрабатывается четверть дронов и роботодоков,
  -- так что каждый попадает под бурю раз в 2 секунды, а нагрузка размазана.
  -- Списки дронов, роботодоков и зоны собираются раз в 2 секунды (фаза 0) и хранятся в
  -- storage, чтобы у всех игроков в мультиплеере было одно и то же.
  local s = state()
  s.phase = ((s.phase or -1) + 1) % PHASES
  local radius = zone_radius()
  if s.phase == 0 or not s.robots then
    update_level(surface)
    refresh_all_stabilizers(surface, effective_level(s)) -- вдруг модуль вынули вручную
    s.zones = build_zones(surface, radius)
    s.robots = surface.find_entities_filtered({ type = { "construction-robot", "logistic-robot" } })
    s.roboports = roboport_registry:list(surface)
  end
  if lulled(s) then return end
  hit_robots(s.robots, s.zones, radius, s.phase)
  drain_roboports(s.roboports, s.zones, radius, s.phase)
end

--- Событие «Магнитное затишье»: ticks тиков буря не замедляет машины и не бьёт дронов.
--- Потом возвращается прежний уровень; смена уровня откладывается до конца затишья.
function storm.lull(ticks)
  local s = state()
  s.lull_until = math.max(s.lull_until or 0, game.tick + ticks)
  s.next_change = math.max(s.next_change, s.lull_until)
  local surface = get_surface()
  if surface then apply_level(surface, 0) end
end

--- Для тестов: уровень бури, действующий сейчас (0 — затишье).
function storm.current_level()
  return effective_level(state())
end

function storm.on_surface_created(event)
  local surface = game.get_surface(event.surface_index)
  if surface and surface.name == SURFACE then
    apply_level(surface, effective_level(state()))
  end
end

function storm.on_init()
  state()
  local surface = get_surface()
  if surface then apply_level(surface, effective_level(state())) end
end

function storm.on_configuration_changed()
  storm.on_init()
end

return storm
