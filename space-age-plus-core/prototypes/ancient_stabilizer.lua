-- Стабилизатор древней энергии (scripts/cores.lua).
-- Держит одно древнее ядро. Без питания работает как пьедестал: бонус планеты ×1. С питанием
-- (3 МВт) стабилизирует ядро: бонус планеты удваивается. Питание — скрытый
-- electric-energy-interface на той же клетке (ящику нельзя дать электричество), как у
-- автоматического дешифратора. Графика — ванильный аккумулятор с оттенком древних.

local sap = require("prototypes.api")
local util = require("util")

local TINT = { r = 0.5, g = 1, b = 0.85, a = 1 }
local NAME = "sap-ancient-stabilizer"
local ICONS = { { icon = "__base__/graphics/icons/accumulator.png", icon_size = 64, tint = TINT } }

local function tinted(picture)
  picture = util.table.deepcopy(picture)
  if picture.layers then
    for _, layer in pairs(picture.layers) do
      if not layer.draw_as_shadow then layer.tint = TINT end
    end
  else
    picture.tint = TINT
  end
  return picture
end

local accumulator = data.raw.accumulator["accumulator"]
local box = util.table.deepcopy(data.raw.container["steel-chest"])
box.name = NAME
box.icons = ICONS
box.icon = nil
box.minable = { mining_time = 1, result = NAME }
box.inventory_size = 1
box.max_health = 500
box.fast_replaceable_group = nil
box.next_upgrade = nil
if accumulator then
  local graphics = accumulator.chargable_graphics
  local picture = graphics and graphics.picture or accumulator.picture
  if picture then box.picture = tinted(picture) end
  box.collision_box = util.table.deepcopy(accumulator.collision_box)
  box.selection_box = util.table.deepcopy(accumulator.selection_box)
  box.drawing_box_vertical_extension = accumulator.drawing_box_vertical_extension
end

-- Значок технологии — ванильные аккумуляторы с оттенком древних.
local base_tech = data.raw.technology["electric-energy-accumulators"]
local tech_icons = base_tech and base_tech.icon
  and { { icon = base_tech.icon, icon_size = base_tech.icon_size or 256, tint = TINT } } or ICONS

local power = {
  type = "electric-energy-interface",
  name = NAME .. "-power",
  icons = ICONS,
  flags = { "not-on-map", "placeable-off-grid", "not-blueprintable", "not-deconstructable", "not-upgradable",
            "no-copy-paste", "hide-alt-info" },
  hidden = true,
  selectable_in_game = false,
  collision_box = { { -0.3, -0.3 }, { 0.3, 0.3 } },
  collision_mask = { layers = {} },
  -- Расход 3 МВт снимает скрипт раз в секунду; запаса хватает на две секунды, а входной
  -- поток вдвое больше расхода, чтобы буфер успевал наполняться.
  energy_source = {
    type = "electric",
    usage_priority = "secondary-input",
    buffer_capacity = "6MJ",
    input_flow_limit = "6MW",
  },
  energy_production = "0W",
  energy_usage = "0W",
}

data:extend({
  box,
  power,
  {
    type = "item", name = NAME, place_result = NAME,
    icons = ICONS, subgroup = "sap-tech-data", order = "d-e", stack_size = 10,
  },
  {
    -- Реликвии стражей идут в дело: из них собирается контур стабилизатора.
    type = "recipe", name = NAME, enabled = false, energy_required = 20,
    ingredients = {
      { type = "item", name = "sap-ancient-pedestal", amount = 1 },
      { type = "item", name = "sap-ancient-relic", amount = 10 },
      { type = "item", name = "accumulator", amount = 5 },
      { type = "item", name = "processing-unit", amount = 20 },
    },
    results = { { type = "item", name = NAME, amount = 1 } },
  },
  {
    type = "technology", name = NAME,
    icons = tech_icons,
    effects = { { type = "unlock-recipe", recipe = NAME } },
    prerequisites = { "sap-ancient-pedestal", "electric-energy-accumulators", "processing-unit" },
    unit = {
      count = 500, time = 30,
      ingredients = { { "automation-science-pack", 1 }, { "logistic-science-pack", 1 }, { "chemical-science-pack", 1 } },
    },
  },
})
-- Продолжение пьедестала: открывается вслед за ним, без карты данных.
sap.keep_visible(NAME)
