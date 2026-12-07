-- space-age-plus-solaris: прототипы (Solaris — планета у Солнца).
local sap = require("__space-age-plus-core__.prototypes.api")

-- Кислород: только генератор, атмосферы почти нет (docs: Кислород → По планетам).
sap.register_oxygen_planet("solaris", { solution = "generator" })

require("prototypes.planet")
require("prototypes.content")
require("prototypes.power")
require("prototypes.creatures")

-- Событие: солнечная вспышка — минута предупреждения, минута жара вне транспорта,
-- после неё остаются застывшие выбросы короны (кристаллы и сгустки лавы).
sap.register_planet_event("solaris-flare", {
  planet = "solaris", interval = { 45, 90 }, warning = 60,
  hazard = { damage = 2, type = "fire", seconds = 60 },
  loot = { { "sap-heat-resistant-crystal", 40 }, { "sap-lava-clot", 20 } },
})

-- Событие: тень протуберанца — 5 минут корона тускнеет, машины на Solaris остывают.
sap.register_planet_event("solaris-shade", {
  planet = "solaris", interval = { 60, 120 },
  effect = { interface = "sap-solaris", call = "event_shade", seconds = 300 },
})

-- Улучшенная капсула доставки (S4): без неё грузовые капсулы на Solaris не садятся.
sap.register_no_delivery("solaris", nil, "sap-improved-delivery-capsule")
data:extend({
  {
    type = "technology", name = "sap-improved-delivery-capsule",
    icons = { { icon = "__base__/graphics/icons/cargo-pod.png", icon_size = 64, tint = { r = 1, g = 0.75, b = 0.45, a = 1 } } },
    effects = {}, prerequisites = { "sap-planet-discovery-solaris" },
    unit = {
      count = 500, time = 60,
      ingredients = {
        { "automation-science-pack", 1 }, { "logistic-science-pack", 1 }, { "chemical-science-pack", 1 },
        { "space-science-pack", 1 }, { "metallurgic-science-pack", 1 },
      },
    },
  },
})

-- Подсказки (окно «Советы и подсказки», раздел Space Age+).
sap.tip("sap-solaris-briefing", "s-a", "[planet=solaris]", { type = "research", technology = "sap-planet-discovery-solaris" })
sap.tip("sap-solaris-heat", "s-b", "[item=sap-radiator]", { type = "change-surface", surface = "solaris" })

-- Термическая колба Solaris: для технологий Solaris.
sap.planet_science_pack({
  name = "sap-thermal-science-pack", icon = "__space-age__/graphics/icons/metallurgic-science-pack.png",
  tint = { r = 1, g = 0.8, b = 0.3, a = 1 }, order = "f", pressure = 50, categories = { "metallurgy" },
  ingredients = {
    { type = "item", name = "sap-heat-resistant-alloy", amount = 2 }, { type = "item", name = "sap-thermite", amount = 1 },
    { type = "fluid", name = "sap-molten-metal", amount = 50 },
  },
  trigger = { type = "craft-item", item = "sap-heat-resistant-alloy" }, prerequisites = { "sap-planet-discovery-solaris" },
  discovery_tech = "sap-planet-discovery-solaris",
})
