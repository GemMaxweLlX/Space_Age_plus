-- Скрытое питание машин-ящиков (дешифратор, ЛЛК, автоматический дешифратор).
-- Ящику нельзя дать электричество, поэтому на той же клетке стоит невидимый
-- electric-energy-interface: он копит энергию из сети, а скрипт списывает её за работу.
-- В окне электросети потребление видно под именем «<машина> (питание)».

--- @param name string имя прототипа питания
--- @param icons table иконки машины
--- @param flow string input_flow_limit, например "600kW"
--- @param buffer string buffer_capacity, например "1MJ"
return function(name, icons, flow, buffer)
  return {
    type = "electric-energy-interface",
    name = name,
    icons = icons,
    flags = { "not-on-map", "placeable-off-grid", "not-blueprintable", "not-deconstructable", "not-upgradable",
              "no-copy-paste", "hide-alt-info" },
    hidden = true,
    selectable_in_game = false,
    collision_box = { { -0.3, -0.3 }, { 0.3, 0.3 } },
    collision_mask = { layers = {} },
    energy_source = {
      type = "electric",
      usage_priority = "secondary-input",
      buffer_capacity = buffer,
      input_flow_limit = flow,
    },
    energy_production = "0W",
    energy_usage = "0W",
  }
end
