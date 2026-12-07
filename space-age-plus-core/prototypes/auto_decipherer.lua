-- Автоматический дешифратор (scripts/techtree.lua → «Автоматический дешифратор»).
-- Ящик, куда манипуляторы кладут карты данных и колбы; раз в цикл машина сама расшифровывает
-- карту и выбирает технологию по правилу, заданному в окне. Питание — скрытый
-- electric-energy-interface на той же клетке (ящику нельзя дать электричество).

local tint = { r = 0.5, g = 0.4, b = 1.0 }

local box = util.table.deepcopy(data.raw.container["steel-chest"])
box.name = "sap-auto-decipherer"
box.icons = { { icon = "__space-age-plus-core__/graphics/icons/auto-decipherer.png", icon_size = 64 } }
box.icon = nil
box.minable = { mining_time = 0.5, result = "sap-auto-decipherer" }
box.inventory_size = 24
box.max_health = 400
box.fast_replaceable_group = nil
box.next_upgrade = nil
box.picture = require("prototypes.api").rendered_layers(require("prototypes.sprites.auto-decipherer"), "sprite")

local power = {
  type = "electric-energy-interface",
  name = "sap-auto-decipherer-power",
  icons = box.icons,
  flags = { "not-on-map", "placeable-off-grid", "not-blueprintable", "not-deconstructable", "not-upgradable",
            "no-copy-paste", "hide-alt-info" },
  hidden = true,
  selectable_in_game = false,
  collision_box = { { -0.3, -0.3 }, { 0.3, 0.3 } },
  collision_mask = { layers = {} },
  energy_source = {
    type = "electric",
    usage_priority = "secondary-input",
    buffer_capacity = "10MJ",
    input_flow_limit = "1MW",
  },
  energy_production = "0W",
  energy_usage = "0W",
}

data:extend({
  box,
  power,
  {
    type = "item", name = "sap-auto-decipherer",
    icons = box.icons, subgroup = "sap-tech-data", order = "b-c",
    place_result = "sap-auto-decipherer", stack_size = 10,
  },
  {
    type = "recipe", name = "sap-auto-decipherer", enabled = false, energy_required = 10,
    ingredients = {
      { type = "item", name = "sap-decipherer", amount = 1 },
      { type = "item", name = "advanced-circuit", amount = 10 },
      { type = "item", name = "fast-inserter", amount = 2 },
      { type = "item", name = "steel-plate", amount = 10 },
    },
    results = { { type = "item", name = "sap-auto-decipherer", amount = 1 } },
  },
  {
    type = "technology",
    name = "sap-auto-decipherer",
    icons = { { icon = "__base__/graphics/technology/research-speed.png", icon_size = 256,
                tint = { r = tint.r, g = tint.g, b = tint.b, a = 1 } } },
    effects = { { type = "unlock-recipe", recipe = "sap-auto-decipherer" } },
    prerequisites = { "sap-decipherer", "advanced-circuit" },
    unit = {
      count = 200, time = 30,
      ingredients = { { "automation-science-pack", 1 }, { "logistic-science-pack", 1 } },
    },
  },
})
