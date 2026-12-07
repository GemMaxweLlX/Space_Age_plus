-- Захватчик луча → тепло сверхбойлера. Захватчик, стоящий рядом со сверхбойлером, отдаёт
-- накопленную энергию луча в его тепловой запас (вместо электросети).

local sap_registry = require("__space-age-plus-core__.sap_registry")

local power = {}

power.TICK_INTERVAL = 60

local SURFACE = "solaris"
local CATCHER = "sap-ray-catcher"
local BOILERS = { "sap-super-boiler", "sap-super-boiler-mk2" }
local RADIUS = 8
local SPECIFIC_HEAT = 10000000 -- Дж на градус (как в прототипе сверхбойлера)
local MAX_TEMPERATURE = 1000

-- Захватчики ведутся по событиям постройки; сверхбойлер рядом запоминается.
power.catchers = sap_registry.new("ray-catchers", { names = { CATCHER }, surface = SURFACE })

local function boilers()
  storage.ray_catcher_boilers = storage.ray_catcher_boilers or {}
  return storage.ray_catcher_boilers
end

local function boiler_for(catcher)
  local cache = boilers()
  local boiler = cache[catcher.unit_number]
  if boiler and boiler.valid then return boiler end
  boiler = catcher.surface.find_entities_filtered({ name = BOILERS, position = catcher.position, radius = RADIUS, limit = 1 })[1]
  cache[catcher.unit_number] = boiler
  return boiler
end

function power.on_tick()
  local surface = game.get_surface(SURFACE)
  if not surface then return end
  for _, catcher in pairs(power.catchers:list(surface)) do
    if catcher.energy > 0 then
      local boiler = boiler_for(catcher)
      if boiler and boiler.temperature then
        boiler.temperature = math.min(MAX_TEMPERATURE, boiler.temperature + catcher.energy / SPECIFIC_HEAT)
        catcher.energy = 0
      end
    end
  end
end

--- Для тестов: зарядить захватчик, как будто в него попал луч.
function power.charge(catcher, energy)
  catcher.energy = energy
end

return power
