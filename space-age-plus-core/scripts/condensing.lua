-- Конденсация пара: зарегистрированные генераторы (паровая турбина Mk2, мега-турбина Solaris)
-- возвращают долю потраченного пара водой в соседнюю трубу или бак.
-- Пар считается по выработанной энергии: 1 единица пара 500°C = (500 - 15) × 0.2 кДж.

local sap_registry = require("sap_registry")

local condensing = {}

condensing.TICK_INTERVAL = 60

local ENERGY_PER_STEAM = (500 - 15) * 200
local SEARCH_RADIUS = 6 -- от центра; турбина 3×5, поэтому с запасом
local TARGET_TYPES = { "pipe", "pipe-to-ground", "storage-tank" }

-- mod-data .data отдаёт копию таблицы при каждом обращении — читаем один раз.
local generators_cache
local function generators()
  if not generators_cache then
    local proto = prototypes.mod_data["sap-condensing-generators"]
    generators_cache = proto and proto.data or {}
  end
  return generators_cache
end

-- Генераторы ведутся по событиям постройки (раньше их искали по всем поверхностям раз в секунду).
local registry
local function generator_registry()
  if not registry then
    local names = {}
    for name in pairs(generators()) do names[#names + 1] = name end
    table.sort(names)
    registry = #names > 0 and sap_registry.new("condensing-generators", { names = names }) or false
  end
  return registry
end

function condensing.on_built(entity)
  local r = generator_registry()
  if r then r:add(entity) end
end

-- Труба или бак, куда генератор отдал воду в прошлый раз (по unit_number генератора).
local function targets()
  storage.condensing_targets = storage.condensing_targets or {}
  return storage.condensing_targets
end

local function deliver(generator, amount)
  local cache = targets()
  local cached = cache[generator.unit_number]
  if cached and cached.valid then
    local inserted = cached.insert_fluid({ name = "water", amount = amount, temperature = 15 })
    if inserted > 0 then return inserted end
  end
  cache[generator.unit_number] = nil
  for _, target in pairs(generator.surface.find_entities_filtered({
    type = TARGET_TYPES, position = generator.position, radius = SEARCH_RADIUS, force = generator.force,
  })) do
    local inserted = target.insert_fluid({ name = "water", amount = amount, temperature = 15 })
    if inserted > 0 then
      cache[generator.unit_number] = target
      return inserted
    end
  end
  return 0
end

function condensing.on_tick()
  local r = generator_registry()
  if not r then return end
  local list = generators()
  storage.condensed = storage.condensed or 0
  local cache = targets()
  for id, target in pairs(cache) do
    if not target.valid then cache[id] = nil end
  end
  for _, generator in pairs(r:list()) do
    local energy = generator.energy_generated_last_tick * condensing.TICK_INTERVAL
    if energy > 0 then
      local water = energy / ENERGY_PER_STEAM * list[generator.name]
      storage.condensed = storage.condensed + deliver(generator, water)
    end
  end
end

return condensing
