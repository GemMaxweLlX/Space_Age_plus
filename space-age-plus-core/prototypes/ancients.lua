-- Древние: записи, загадки между планетами, реликвии (scripts/ancients.lua).
--   Фрагмент записи — расшифровывается в дешифраторе: следующая по порядку запись древних.
--   Знак планеты — лежит в последнем тайнике её подземелья; открывает архив в первом зале
--     подземелья другой планеты (знаки создаёт data-final-fixes.lua для каждой планеты с ядром).
--   Реликвия — остаётся от стражей подземелий; анализатор артефактов разбирает её на данные.

local util = require("util")

local TINT = { r = 0.5, g = 1, b = 0.85, a = 1 }

local function container(name, base, size)
  local e = util.table.deepcopy(data.raw.container[base])
  e.name = name
  e.inventory_size = size
  e.minable = nil
  return e
end

local archive = container("sap-ancient-archive", "crash-site-spaceship-wreck-medium-3", 8)
local glyph_lock = container("sap-ancient-glyph-lock", "crash-site-chest-2", 1)

-- Анализатор артефактов: машина на электричестве, разбирает реликвии.
local analyzer = util.table.deepcopy(data.raw["assembling-machine"]["assembling-machine-2"])
analyzer.name = "sap-artifact-analyzer"
analyzer.icons = { { icon = "__base__/graphics/icons/assembling-machine-2.png", icon_size = 64, tint = TINT } }
analyzer.icon = nil
analyzer.minable = { mining_time = 0.5, result = "sap-artifact-analyzer" }
analyzer.crafting_categories = { "sap-artifact-analysis" }
analyzer.crafting_speed = 1
analyzer.energy_usage = "400kW"
analyzer.fast_replaceable_group = nil
analyzer.next_upgrade = nil

data:extend({
  archive, glyph_lock, analyzer,
  { type = "recipe-category", name = "sap-artifact-analysis" },
  {
    type = "item", name = "sap-ancient-fragment",
    icons = { { icon = "__base__/graphics/icons/battery.png", icon_size = 64, tint = TINT } },
    subgroup = "sap-tech-data", order = "c-c", stack_size = 10,
  },
  {
    type = "item", name = "sap-ancient-relic",
    icons = { { icon = "__base__/graphics/icons/engine-unit.png", icon_size = 64, tint = TINT } },
    subgroup = "sap-tech-data", order = "c-d", stack_size = 50,
  },
  {
    type = "item", name = "sap-artifact-analyzer", place_result = "sap-artifact-analyzer",
    icons = analyzer.icons, subgroup = "sap-tech-data", order = "b-d", stack_size = 10,
  },
  {
    type = "recipe", name = "sap-artifact-analyzer", enabled = false, energy_required = 10,
    ingredients = {
      { type = "item", name = "sap-decipherer", amount = 1 },
      { type = "item", name = "assembling-machine-2", amount = 1 },
      { type = "item", name = "advanced-circuit", amount = 10 },
    },
    results = { { type = "item", name = "sap-artifact-analyzer", amount = 1 } },
  },
  {
    -- Разбор реликвий: в основном зашифрованные данные, иногда фрагмент записи или инопланетная карта.
    type = "recipe", name = "sap-relic-analysis", enabled = false, energy_required = 20,
    categories = { "sap-artifact-analysis" },
    icons = { { icon = "__base__/graphics/icons/engine-unit.png", icon_size = 64, tint = TINT } },
    subgroup = "sap-tech-data", order = "c-e",
    ingredients = { { type = "item", name = "sap-ancient-relic", amount = 5 } },
    results = {
      { type = "item", name = "sap-alien-data", amount = 1, independent_probability = 0.5 },
      { type = "item", name = "sap-ancient-fragment", amount = 1, independent_probability = 0.2 },
      { type = "item", name = "sap-data-card-alien", amount = 1, independent_probability = 0.1 },
    },
    allow_productivity = false,
  },
  {
    type = "technology", name = "sap-artifact-analyzer",
    icons = { { icon = "__base__/graphics/technology/research-speed.png", icon_size = 256, tint = TINT } },
    effects = {
      { type = "unlock-recipe", recipe = "sap-artifact-analyzer" },
      { type = "unlock-recipe", recipe = "sap-relic-analysis" },
    },
    prerequisites = { "sap-decipherer", "advanced-circuit" },
    unit = { count = 150, time = 30, ingredients = { { "automation-science-pack", 1 }, { "logistic-science-pack", 1 } } },
  },
})
