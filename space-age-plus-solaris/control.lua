-- space-age-plus-solaris: runtime-логика (Solaris — планета у Солнца).
local overheat = require("scripts.overheat")
local creatures = require("scripts.creatures")
local power = require("scripts.power")

local sap_registry = require("__space-age-plus-core__.sap_registry")

script.on_init(function()
  creatures.on_init()
  overheat.rescan()
end)
script.on_configuration_changed(function()
  sap_registry.reset_all()
  creatures.on_init()
  overheat.rescan()
end)

-- Перегрев: список машин ведётся по событиям; захватчики луча — тоже (sap_registry).
local machine_filter = {
  { filter = "type", type = "assembling-machine" }, { filter = "type", type = "furnace" },
  { filter = "type", type = "mining-drill" }, { filter = "type", type = "lab" },
}
local built_filter = sap_registry.filters(machine_filter, power.catchers:event_filter())
local function on_built(entity)
  overheat.track(entity)
  power.catchers:add(entity)
end
for _, e in pairs(sap_registry.BUILT_EVENTS) do
  script.on_event(e, function(event) on_built(event.entity) end, built_filter)
end
script.on_event(defines.events.on_entity_cloned, function(event) on_built(event.destination) end, built_filter)
for _, e in pairs(sap_registry.REMOVED_EVENTS) do
  script.on_event(e, function(event) overheat.untrack(event.entity) end, machine_filter)
end
script.on_nth_tick(overheat.TICK_INTERVAL, overheat.on_tick)
script.on_nth_tick(creatures.TICK_INTERVAL, creatures.on_tick)
script.on_nth_tick(creatures.ATTACK_INTERVAL, creatures.on_attack_tick)
script.on_event(defines.events.on_chunk_generated, creatures.on_chunk_generated)
script.on_event(defines.events.on_surface_created, creatures.on_surface_created)
script.on_nth_tick(power.TICK_INTERVAL + 3, power.on_tick)

-- Для автотестов.
remote.add_interface("sap-solaris", {
  charge_catcher = function(catcher, energy) power.charge(catcher, energy) end,
  overheat_tick = function() overheat.on_tick() end,
  -- Событие «Тень протуберанца» (core planet_events, def.effect).
  event_shade = function(ticks) overheat.shade(ticks) end,
  is_shaded = function() return overheat.shaded() end,
})
