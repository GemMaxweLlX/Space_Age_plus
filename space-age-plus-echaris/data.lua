-- space-age-plus-echaris: прототипы (Echaris — спутник Фульгоры).
local sap = require("__space-age-plus-core__.prototypes.api")

-- Кислород: коллектор + ЭМИ-фильтр (docs: Кислород → По планетам).
sap.register_oxygen_planet("echaris", { solution = "collector" })

require("prototypes.planet")
require("prototypes.storm")
require("prototypes.mechanites")
require("prototypes.technologies")
require("prototypes.specials")

-- Карта разведанной планеты: центры захвата — аномалии.
for _, center in pairs({ "data", "suppression", "assembly", "energy" }) do
  sap.register_map_marker("sap-center-" .. center, "anomaly")
end

-- Событие: неизвестный сигнал — тайник механитов под охраной.
sap.register_planet_event("echaris-signal", {
  planet = "echaris", interval = { 45, 90 },
  loot = { { "sap-mechanite-core", 5 }, { "sap-mechanite-scrap", 30 }, { "sap-ancient-fragment", 1 } },
  guards = { "sap-sentinel", 3 },
})

-- Событие: магнитное затишье — 5 минут буря не замедляет машины и не бьёт дронов.
sap.register_planet_event("echaris-lull", {
  planet = "echaris", interval = { 60, 120 },
  effect = { interface = "sap-echaris", call = "event_lull", seconds = 300 },
})

-- Хардкор «Без доставки с платформы».
sap.register_no_delivery("echaris", "sap-hardcore-echaris-no-delivery")

-- Подсказки (окно «Советы и подсказки», раздел Space Age+).
sap.tip("sap-echaris-briefing", "t-a", "[planet=echaris]", { type = "research", technology = "sap-planet-discovery-echaris" })
sap.tip("sap-echaris-mechanites", "t-b", "[entity=sap-sentinel]", { type = "change-surface", surface = "echaris" })

-- Кибернетическая колба Echaris: для технологий Echaris.
sap.planet_science_pack({
  name = "sap-cybernetic-science-pack", icon = "__space-age__/graphics/icons/electromagnetic-science-pack.png",
  tint = { r = 0.75, g = 0.6, b = 1, a = 1 }, order = "g", pressure = 600, categories = { "electromagnetics" },
  ingredients = {
    { type = "item", name = "sap-mechanite-core", amount = 1 }, { type = "item", name = "supercapacitor", amount = 1 },
    { type = "item", name = "sap-mechanite-scrap", amount = 3 },
  },
  trigger = { type = "craft-item", item = "sap-emp-filter" }, prerequisites = { "sap-planet-discovery-echaris" },
  discovery_tech = "sap-planet-discovery-echaris",
})
