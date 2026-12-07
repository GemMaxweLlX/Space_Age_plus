-- Ядра планет: у каждой планеты своё древнее ядро (последний зал подземелья). Пока ядро лежит
-- в Древнем пьедестале или в Древнем узле команды, команда получает бонус этой планеты
-- (prototypes: data-final-fixes, mod-data "sap-ancient-cores"). Одинаковые ядра не складываются.
--
-- Стабилизатор древней энергии (prototypes/ancient_stabilizer.lua) тоже держит ядро. Без питания
-- он как пьедестал, с питанием (STABILIZER_POWER) удваивает бонус своего ядра. Уровень бонуса
-- планеты — лучший из её ядер: 1 (пьедестал, узел, стабилизатор без питания) или 2.

local notify = require("scripts.notify")
local diary = require("scripts.diary")

local cores = {}

cores.TICK_INTERVAL = 60

--- Вызывается, когда у команды включается бонус ядра: (force, planet). Задаёт control.lua.
cores.on_bonus = nil

cores.STABILIZER = "sap-ancient-stabilizer"
cores.STABILIZER_POWER_ENTITY = "sap-ancient-stabilizer-power"
cores.STABILIZER_POWER = 3000000 -- Вт
cores.STABILIZED_LEVEL = 2       -- во сколько раз стабилизатор с питанием усиливает бонус ядра
local STABILIZER, POWER = cores.STABILIZER, cores.STABILIZER_POWER_ENTITY
local HOLDERS = { ["sap-ancient-pedestal"] = true, ["sap-ancient-nexus"] = true, [STABILIZER] = true }
local HOLDER_NAMES = { "sap-ancient-pedestal", "sap-ancient-nexus", STABILIZER }

local registry_cache
function cores.registry()
  if not registry_cache then
    local proto = prototypes.mod_data["sap-ancient-cores"]
    registry_cache = proto and proto.data or {}
  end
  return registry_cache
end

--- Предмет ядра планеты (общее «древнее ядро» для планет без своего).
function cores.item_of(planet)
  local entry = cores.registry()[planet]
  return entry and entry.item or "sap-ancient-core"
end

local function state()
  storage.cores = storage.cores or { holders = {}, applied = {} }
  storage.cores.stabilizers = storage.cores.stabilizers or {}
  return storage.cores
end

-- Стабилизаторы ----------------------------------------------------------------------------

--- Запись стабилизатора: питание и метка ядра на карте. Создаёт недостающее питание.
local function stabilizer_record(entity)
  local s = state()
  local record = s.stabilizers[entity.unit_number]
  if not record then
    record = { entity = entity, level = 0 }
    s.stabilizers[entity.unit_number] = record
  end
  if not (record.power and record.power.valid) then
    -- После загрузки старого сохранения или переноса питание могло остаться на месте.
    local found = entity.surface.find_entities_filtered({ name = POWER, position = entity.position, radius = 0.5 })
    record.power = found[1] or entity.surface.create_entity({ name = POWER, position = entity.position, force = entity.force })
  end
  return record
end

local function clear_glow(record)
  for _, id in pairs(record.glow or {}) do
    local object = rendering.get_object_by_id(id)
    if object and object.valid then object.destroy() end
  end
  record.glow = nil
end

--- Свечение и ядро над стабилизатором, пока он усиливает бонус.
local function show_glow(record, planet)
  clear_glow(record)
  local entity = record.entity
  local entry = cores.registry()[planet]
  local tint = { r = 0.5, g = 1, b = 0.85 }
  local light = rendering.draw_light({ sprite = "utility/light_medium", target = entity, surface = entity.surface,
                                       scale = 1.5, intensity = 0.6, color = tint })
  local sprite = rendering.draw_sprite({ sprite = "item/" .. (entry and entry.item or "sap-ancient-core"),
                                         target = { entity = entity, offset = { 0, -1.2 } }, surface = entity.surface,
                                         x_scale = 0.6, y_scale = 0.6 })
  record.glow = { light.id, sprite.id }
end

local function set_status(entity, level)
  local label, diode
  if level >= cores.STABILIZED_LEVEL then
    label, diode = { "sap-cores.stabilizer-active" }, defines.entity_status_diode.green
  elseif level == 1 then
    label, diode = { "sap-cores.stabilizer-no-power" }, defines.entity_status_diode.yellow
  else
    label, diode = { "sap-cores.stabilizer-empty" }, defines.entity_status_diode.red
  end
  -- Статус в окне постройки; если тип сущности его не поддерживает, просто без статуса.
  pcall(function() entity.custom_status = { diode = diode, label = label } end)
end

--- Один шаг стабилизатора: уровень бонуса его ядра (0 — ядра нет) и планета ядра.
function cores.stabilizer_step(entity)
  local record = stabilizer_record(entity)
  local planet = next(cores.planets_in(entity))
  local level = 0
  if planet then
    level = 1
    local need = cores.STABILIZER_POWER * cores.TICK_INTERVAL / 60
    local power = record.power
    if power and power.valid and power.energy >= need then
      power.energy = power.energy - need
      level = cores.STABILIZED_LEVEL
    end
  end
  if level ~= record.level or planet ~= record.planet then
    if level >= cores.STABILIZED_LEVEL then
      show_glow(record, planet)
      diary.add(entity.force, "ancient-stabilizer")
    else
      clear_glow(record)
    end
    set_status(entity, level)
    record.level, record.planet = level, planet
  end
  return level, planet
end

local function remove_stabilizer(unit_number)
  local s = state()
  local record = s.stabilizers[unit_number]
  if not record then return end
  clear_glow(record)
  if record.power and record.power.valid then record.power.destroy() end
  s.stabilizers[unit_number] = nil
end

function cores.on_built(entity)
  if HOLDERS[entity.name] then state().holders[entity.unit_number] = entity end
  if entity.name == STABILIZER then stabilizer_record(entity) end
end

function cores.on_removed(event)
  local entity = event.entity
  if entity and entity.valid and entity.name == STABILIZER then remove_stabilizer(entity.unit_number) end
end

--- Планеты, чьи ядра лежат в этом хранителе.
function cores.planets_in(entity)
  local result = {}
  local inventory = entity.get_inventory(defines.inventory.chest)
  if not inventory then return result end
  for planet, entry in pairs(cores.registry()) do
    if inventory.get_item_count(entry.item) > 0 then result[planet] = true end
  end
  return result
end

--- Каких ядер не хватает в узле (nil — узла нет).
function cores.missing_in(entity)
  local present = cores.planets_in(entity)
  local missing = {}
  for planet in pairs(cores.registry()) do
    if not present[planet] then missing[#missing + 1] = planet end
  end
  table.sort(missing)
  return missing
end

--- Лежат ли в каком-нибудь узле команды ядра всех планет. Второе значение — чего не хватает
--- в самом полном узле (пусто, если узлов нет — тогда не хватает всего).
function cores.nexus_complete(force)
  if settings.startup["sap-dungeons-enabled"] and settings.startup["sap-dungeons-enabled"].value == false then
    return true, {}
  end
  local best
  for _, entity in pairs(state().holders) do
    if entity.valid and entity.name == "sap-ancient-nexus" and entity.force == force then
      local missing = cores.missing_in(entity)
      if not best or #missing < #best then best = missing end
    end
  end
  if not best then
    best = {}
    for planet in pairs(cores.registry()) do best[#best + 1] = planet end
    table.sort(best)
  end
  return #best == 0, best
end

local function apply(force, planet, levels)
  local entry = cores.registry()[planet]
  if not entry then return end
  local ok = pcall(function() force[entry.modifier] = force[entry.modifier] + levels * entry.value end)
  if not ok then log("sap: cannot apply core bonus " .. entry.modifier) end
end

-- Сохранения до стабилизатора хранили true вместо уровня.
local function level_of(value)
  if value == true then return 1 end
  return value or 0
end

function cores.on_tick()
  local s = state()
  local active = {}
  for id, entity in pairs(s.holders) do
    if entity.valid then
      local index = entity.force.index
      local now = active[index] or {}
      active[index] = now
      if entity.name == STABILIZER then
        local level, planet = cores.stabilizer_step(entity)
        if planet and level > (now[planet] or 0) then now[planet] = level end
      else
        for planet in pairs(cores.planets_in(entity)) do now[planet] = math.max(now[planet] or 0, 1) end
      end
    else
      s.holders[id] = nil
      remove_stabilizer(id)
    end
  end
  for _, force in pairs(game.forces) do
    local now, before = active[force.index] or {}, s.applied[force.index] or {}
    for planet, level in pairs(now) do
      local was = level_of(before[planet])
      if level ~= was then apply(force, planet, level - was) end
      local name = { "space-location-name." .. planet }
      if was == 0 then
        notify.force(force, { "sap-cores.bonus-on", name }, notify.IMPORTANT)
        if cores.on_bonus then cores.on_bonus(force, planet) end
      end
      if level > 1 and was < level then
        notify.force(force, { "sap-cores.stabilized", name }, notify.MINOR)
      elseif level < was then
        notify.force(force, { "sap-cores.destabilized", name }, notify.MINOR)
      end
    end
    for planet, value in pairs(before) do
      if not now[planet] then
        apply(force, planet, -level_of(value))
        notify.force(force, { "sap-cores.bonus-off", { "space-location-name." .. planet } }, notify.MINOR)
      end
    end
    s.applied[force.index] = now
  end
end

--- Бонусы, действующие сейчас: planet → true (для тестов и окна узла).
function cores.applied(force)
  local result = {}
  for planet, value in pairs(state().applied[force.index] or {}) do
    if level_of(value) > 0 then result[planet] = true end
  end
  return result
end

--- Уровни бонусов: planet → 1 или STABILIZED_LEVEL.
function cores.levels(force)
  local result = {}
  for planet, value in pairs(state().applied[force.index] or {}) do result[planet] = level_of(value) end
  return result
end

function cores.on_configuration_changed()
  registry_cache = nil
  state()
  for _, surface in pairs(game.surfaces) do
    for _, e in pairs(surface.find_entities_filtered({ name = HOLDER_NAMES })) do
      cores.on_built(e)
    end
  end
end

return cores
