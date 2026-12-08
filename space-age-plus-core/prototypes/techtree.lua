-- Переосмысление дерева технологий (docs: Технологии).
--   Карты данных  — 15 категорий; качество карты = качество предмета (механика Space Age).
--   Дешифратор    — карта + колбы → выбор из трёх технологий категории карты.
--   ЛЛК           — только колбы, шанс 10-20% (+5% за каждую неудачу), выбор из двух, обычное качество;
--                   при неудаче — обрывок данных, из 10 обрывков собирается неопознанная карта.
--   Обе машины работают от электричества (скрытый electric-energy-interface, см. machine_power.lua).
--   Обломки       — контейнеры с картами данных, появляются на планетах.
-- Какие технологии скрыты, решает data-final-fixes.lua. Логика — scripts/techtree.lua.

local util = require("util")

local CATEGORIES = {
  automation = { r = 1.0, g = 0.6, b = 0.3 },
  logistics = { r = 1.0, g = 0.9, b = 0.3 },
  mining = { r = 0.7, g = 0.5, b = 0.3 },
  production = { r = 0.9, g = 0.5, b = 0.5 },
  energy = { r = 1.0, g = 1.0, b = 0.6 },
  military = { r = 1.0, g = 0.3, b = 0.3 },
  robotics = { r = 0.5, g = 0.8, b = 1.0 },
  trains = { r = 0.6, g = 0.6, b = 0.6 },
  chemistry = { r = 0.5, g = 1.0, b = 0.7 },
  space = { r = 0.8, g = 0.8, b = 1.0 },
  biotech = { r = 0.5, g = 0.9, b = 0.3 },
  cryotech = { r = 0.6, g = 0.9, b = 1.0 },
  ["sap-energy"] = { r = 1.0, g = 0.7, b = 1.0 },
  ["sap-military"] = { r = 0.8, g = 0.3, b = 0.6 },
  alien = { r = 0.6, g = 1.0, b = 0.9 },
}

local order = 0
for category, tint in pairs(CATEGORIES) do
  order = order + 1
  data:extend({
    {
      type = "item",
      name = "sap-data-card-" .. category,
      icons = { { icon = "__base__/graphics/icons/processing-unit.png", icon_size = 64, tint = tint } },
      subgroup = "sap-tech-data",
      order = string.format("a-%02d", order),
      stack_size = 10,
    },
  })
end

local function container(name, base_name, size, tint, icon)
  local e = util.table.deepcopy(data.raw.container[base_name])
  e.name = name
  e.icons = icon and { { icon = icon, icon_size = 64 } }
    or { { icon = "__base__/graphics/icons/steel-chest.png", icon_size = 64, tint = tint } }
  e.icon = nil
  e.minable = { mining_time = 0.5, result = name }
  e.inventory_size = size
  e.fast_replaceable_group = nil
  e.next_upgrade = nil
  return e
end

local decipherer = container("sap-decipherer", "steel-chest", 16, nil,
  "__space-age-plus-core__/graphics/icons/decipherer.png")
decipherer.picture = require("prototypes.api").rendered_layers(require("prototypes.sprites.decipherer"), "sprite")

-- ЛЛК выглядит как маленькая лаборатория (2×2, лаборатория игры в масштабе 2/3, зеленоватая).
-- Пока ЛЛК работает, скрипт рисует поверх анимацию лаборатории (sap-logic-lab-working).
local LLK_TINT = { r = 0.6, g = 1.0, b = 0.8 }
local LLK_SCALE = 2 / 3
local logic_lab = container("sap-logic-lab", "steel-chest", 16, LLK_TINT)
logic_lab.icons = { { icon = "__base__/graphics/icons/lab.png", icon_size = 64, tint = LLK_TINT } }
logic_lab.collision_box = { { -0.9, -0.9 }, { 0.9, 0.9 } }
logic_lab.selection_box = { { -1, -1 }, { 1, 1 } }
logic_lab.max_health = 250

local function scaled_lab_layers(animation, keep)
  local layers = {}
  for _, l in pairs(data.raw.lab.lab[animation].layers) do
    if keep(l) then
      local copy = util.table.deepcopy(l)
      copy.scale = (copy.scale or 1) * LLK_SCALE
      local sx, sy = (copy.shift or {})[1] or 0, (copy.shift or {})[2] or 0
      copy.shift = { sx * LLK_SCALE, sy * LLK_SCALE }
      if not copy.draw_as_shadow and not copy.draw_as_light then copy.tint = LLK_TINT end
      layers[#layers + 1] = copy
    end
  end
  return layers
end

-- Картинка ящика — первый кадр лаборатории (Sprite: без полей анимации).
local picture = {}
for _, l in pairs(scaled_lab_layers("off_animation", function() return true end)) do
  picture[#picture + 1] = { filename = l.filename, width = l.width, height = l.height, shift = l.shift,
                            scale = l.scale, tint = l.tint, draw_as_shadow = l.draw_as_shadow }
end
logic_lab.picture = { layers = picture }

-- Обломки с картами данных. Разобрать нельзя — только забрать содержимое.
local wreck = util.table.deepcopy(data.raw.container["crash-site-spaceship-wreck-medium-1"])
wreck.name = "sap-data-wreck"
wreck.inventory_size = 4
local starting_wreck = util.table.deepcopy(data.raw.container["crash-site-spaceship-wreck-big-1"])
starting_wreck.name = "sap-starting-wreck"
starting_wreck.inventory_size = 4

data:extend({
  { type = "item-subgroup", name = "sap-tech-data", group = "intermediate-products", order = "z-sap-b" },
  decipherer,
  logic_lab,
  -- Анимация работы ЛЛК: кадры лаборатории и её свет, без тени (тень рисует сам ящик).
  {
    type = "animation",
    name = "sap-logic-lab-working",
    layers = scaled_lab_layers("on_animation", function(l) return not l.draw_as_shadow and (l.frame_count or 1) > 1 end),
  },
  require("prototypes.machine_power")("sap-decipherer-power", decipherer.icons, "300kW", "1MJ"),
  require("prototypes.machine_power")("sap-logic-lab-power", logic_lab.icons, "200kW", "1MJ"),
  -- Обрывки данных: ЛЛК отдаёт их при неудачном анализе; из 10 собирают неопознанную карту.
  {
    type = "item", name = "sap-data-scrap",
    icons = { { icon = "__base__/graphics/icons/electronic-circuit.png", icon_size = 64,
                tint = { r = 0.6, g = 1.0, b = 0.8 } } },
    subgroup = "sap-tech-data", order = "a-90", stack_size = 50,
  },
  -- Неопознанная карта: категорию узнаёт дешифратор — технологии из любой категории (кроме инопланетной).
  {
    type = "item", name = "sap-data-card-unknown",
    icons = {
      { icon = "__base__/graphics/icons/processing-unit.png", icon_size = 64, tint = { r = 0.75, g = 0.75, b = 0.75 } },
      { icon = "__base__/graphics/icons/signal/signal-question-mark.png", icon_size = 64, scale = 0.25,
        shift = { 8, 8 } },
    },
    subgroup = "sap-tech-data", order = "a-91", stack_size = 10,
  },
  {
    type = "recipe", name = "sap-data-card-unknown", enabled = false, energy_required = 10,
    ingredients = {
      { type = "item", name = "sap-data-scrap", amount = 10 },
      { type = "item", name = "electronic-circuit", amount = 5 },
    },
    results = { { type = "item", name = "sap-data-card-unknown", amount = 1 } },
  },
  wreck,
  starting_wreck,
  {
    type = "item", name = "sap-decipherer",
    icons = decipherer.icons, subgroup = "sap-tech-data", order = "b-a",
    place_result = "sap-decipherer", stack_size = 10,
  },
  {
    type = "item", name = "sap-logic-lab",
    icons = logic_lab.icons, subgroup = "sap-tech-data", order = "b-b",
    place_result = "sap-logic-lab", stack_size = 10,
  },
  {
    type = "recipe", name = "sap-decipherer", enabled = false, energy_required = 5,
    ingredients = {
      { type = "item", name = "electronic-circuit", amount = 20 },
      { type = "item", name = "iron-gear-wheel", amount = 10 },
      { type = "item", name = "copper-cable", amount = 20 },
    },
    results = { { type = "item", name = "sap-decipherer", amount = 1 } },
  },
  {
    type = "recipe", name = "sap-logic-lab", enabled = false, energy_required = 5,
    ingredients = {
      { type = "item", name = "electronic-circuit", amount = 10 },
      { type = "item", name = "iron-gear-wheel", amount = 10 },
      { type = "item", name = "copper-cable", amount = 10 },
    },
    results = { { type = "item", name = "sap-logic-lab", amount = 1 } },
  },
  {
    type = "technology",
    name = "sap-decipherer",
    icons = { { icon = "__base__/graphics/technology/research-speed.png", icon_size = 256,
                tint = { r = 0.7, g = 0.6, b = 1.0, a = 1 } } },
    effects = {
      { type = "unlock-recipe", recipe = "sap-decipherer" },
      { type = "unlock-recipe", recipe = "sap-logic-lab" },
      { type = "unlock-recipe", recipe = "sap-data-card-unknown" },
    },
    prerequisites = { "automation-science-pack" },
    unit = { count = 30, time = 10, ingredients = { { "automation-science-pack", 1 } } },
  },
  {
    type = "mod-data",
    name = "sap-tech-categories",
    data = { list = (function()
      local list = {}
      for category in pairs(CATEGORIES) do list[#list + 1] = category end
      table.sort(list)
      return list
    end)() },
  },
})
