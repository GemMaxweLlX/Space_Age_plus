-- Проверка API ядра для других модов (docs/api.md): keep_visible и set_tech_category.
local sap = require("__space-age-plus-core__.prototypes.api")

local function tech(name)
  return {
    type = "technology", name = name, icon = "__base__/graphics/technology/automation-1.png", icon_size = 256,
    effects = {}, prerequisites = { "logistic-science-pack" },
    unit = { count = 10, time = 5, ingredients = { { "automation-science-pack", 1 }, { "logistic-science-pack", 1 } } },
  }
end
data:extend({ tech("sap-test-visible-tech"), tech("sap-test-categorized-tech") })
sap.keep_visible("sap-test-visible-tech")
sap.set_tech_category("sap-test-categorized-tech", "trains")

-- Технология, которую «другой мод» выключил сам: в каталог дешифратора она попасть не должна.
local disabled = tech("sap-test-disabled-tech")
disabled.enabled = false
data:extend({ disabled })

-- Лаборатории «других модов»: только для красных колб (колбы планет не получает) и такая же,
-- но с явным разрешением через api.planet_packs_in_lab.
local function red_lab(name)
  local lab = util.table.deepcopy(data.raw.lab["lab"])
  lab.name = name
  lab.inputs = { "automation-science-pack" }
  lab.minable = nil
  return lab
end
data:extend({ red_lab("sap-test-red-lab"), red_lab("sap-test-opted-in-lab") })
sap.planet_packs_in_lab("sap-test-opted-in-lab", true)

-- Подземелья, ядра и сюжет для «чужой» планеты (api.register_dungeon / planet_core / story_chapter).
sap.register_dungeon("sap-test-moon", {
  style = "ring", floor = "dirt-1", accent = "no-such-tile", guardians = { "small-biter", "no-such-unit" }, trap = "frost",
})
sap.register_planet_core("sap-test-moon", { tint = { r = 1, g = 0, b = 1 }, modifier = "character_running_speed_modifier",
                                            value = 0.05 })
sap.register_story_chapter("sap-test-moon")
