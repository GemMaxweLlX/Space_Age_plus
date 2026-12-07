-- Карты планет: какие объекты отмечаются на карте разведанной планеты (scripts/map_markers.lua).
local sap = require("prototypes.api")

sap.register_map_marker("sap-data-wreck", "poi")
sap.register_map_marker("sap-alien-vault", "anomaly")

-- Планетарный сканер: раз в 5 минут ищет скрытые точки (хранилища, обломки, аномалии, входы
-- в подземелья) в растущем радиусе и отмечает их на карте. Сам почти не разведывает карту —
-- это не замена радару, а поиск того, что радар не отличает от камней.
local util = require("util")
local TINT = { r = 0.6, g = 0.9, b = 1, a = 1 }

local scanner = util.table.deepcopy(data.raw.radar["radar"])
scanner.name = "sap-planetary-scanner"
scanner.icons = { { icon = "__space-age-plus-core__/graphics/icons/planetary-scanner.png", icon_size = 64 } }
scanner.icon = nil
scanner.minable = { mining_time = 0.5, result = "sap-planetary-scanner" }
scanner.energy_usage = "1MW"
scanner.max_distance_of_sector_revealed = 0
scanner.max_distance_of_nearby_sector_revealed = 1
scanner.fast_replaceable_group = nil
scanner.next_upgrade = nil
-- своя модель: тарелка на поворотной башне, 64 направления
scanner.pictures = sap.rendered_layers(require("prototypes.sprites.planetary-scanner"), "rotated")

data:extend({
  scanner,
  {
    type = "item", name = "sap-planetary-scanner", place_result = "sap-planetary-scanner",
    icons = scanner.icons, subgroup = "defensive-structure", order = "d[radar]-b[sap-scanner]", stack_size = 10,
  },
  {
    type = "recipe", name = "sap-planetary-scanner", enabled = false, energy_required = 10,
    ingredients = {
      { type = "item", name = "radar", amount = 2 },
      { type = "item", name = "advanced-circuit", amount = 20 },
      { type = "item", name = "steel-plate", amount = 20 },
    },
    results = { { type = "item", name = "sap-planetary-scanner", amount = 1 } },
  },
  {
    type = "technology", name = "sap-planetary-scanner",
    icons = { { icon = "__base__/graphics/technology/radar.png", icon_size = 256, tint = TINT } },
    effects = { { type = "unlock-recipe", recipe = "sap-planetary-scanner" } },
    prerequisites = { "sap-telescope", "advanced-circuit" },
    unit = { count = 200, time = 30, ingredients = { { "automation-science-pack", 1 }, { "logistic-science-pack", 1 } } },
  },
})

-- Место события на планете (scripts/planet_events.lua): тайник, исчезает через 30 минут.
local event_cache = util.table.deepcopy(data.raw.container["crash-site-chest-1"])
event_cache.name = "sap-event-cache"
event_cache.inventory_size = 16
event_cache.minable = nil
data:extend({ event_cache })
