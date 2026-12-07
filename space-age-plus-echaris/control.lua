-- space-age-plus-echaris: runtime-логика (docs: Echaris; Вопросы реализации → I6).
local storm = require("scripts.storm")

local sap_registry = require("__space-age-plus-core__.sap_registry")
local specials = require("scripts.specials")

script.on_init(storm.on_init)
script.on_configuration_changed(function()
  sap_registry.reset_all()
  storm.on_configuration_changed()
end)
script.on_nth_tick(storm.TICK_INTERVAL, storm.on_tick)
script.on_event(defines.events.on_surface_created, storm.on_surface_created)

-- Постройка: стабилизаторы, роботодоки Echaris и силовые барьеры ведутся списками (sap_registry).
local function on_built(entity)
  if not (entity and entity.valid) then return end
  if entity.name == "sap-storm-stabilizer" then storm.on_stabilizer_built({ entity = entity }) end
  storm.roboports:add(entity)
  specials.barriers:add(entity)
end
local built_filter = sap_registry.filters(
  { { filter = "name", name = "sap-storm-stabilizer" } }, storm.roboports:event_filter(), specials.barriers:event_filter())
for _, e in pairs(sap_registry.BUILT_EVENTS) do
  script.on_event(e, function(event) on_built(event.entity) end, built_filter)
end
script.on_event(defines.events.on_entity_cloned, function(event) on_built(event.destination) end, built_filter)

-- Механиты
local mechanites = require("scripts.mechanites")
script.on_nth_tick(mechanites.TICK_INTERVAL + 1, mechanites.on_tick)
script.on_nth_tick(mechanites.WAVE_INTERVAL, mechanites.on_wave_tick)
script.on_event(defines.events.on_chunk_generated, mechanites.on_chunk_generated)
script.on_event(defines.events.on_gui_opened, mechanites.on_gui_opened)
script.on_event(defines.events.on_entity_damaged, mechanites.on_entity_damaged,
  { { filter = "name", name = "sap-sentinel" } })
script.on_event(defines.events.on_entity_died, mechanites.on_entity_died, {
  { filter = "name", name = "sap-sentinel" },
  { filter = "name", name = "sap-overseer" },
  { filter = "name", name = "sap-control-server" },
  { filter = "name", name = "sap-control-server-heavy" },
})
script.on_nth_tick(mechanites.PATROL_INTERVAL + 5, function()
  mechanites.on_patrol_tick()
  mechanites.reclaim(false)
end)

-- Силовой барьер, стелс, взлом
script.on_nth_tick(specials.TICK_INTERVAL, specials.on_tick)
script.on_event(defines.events.on_script_trigger_effect, specials.on_script_trigger_effect)

-- Для автотестов.
remote.add_interface("sap-echaris", {
  storm_tick = function() storm.on_tick() end,
  -- Событие «Магнитное затишье» (core planet_events, def.effect).
  event_lull = function(ticks) storm.lull(ticks) end,
  storm_level = function() return storm.current_level() end,
  reclaim_now = function() return mechanites.reclaim(true) end,
  center_alarm = function(center, force_name) return mechanites.center_alarm(center, game.forces[force_name]) end,
})
