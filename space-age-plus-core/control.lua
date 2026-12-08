-- space-age-plus-core: runtime-логика общих механик.
local oxygen = require("scripts.oxygen")
local diary = require("scripts.diary")
local exploration = require("scripts.exploration")
local techtree = require("scripts.techtree")
local quality_bonus = require("scripts.quality_bonus")
local capture = require("scripts.capture")
local condensing = require("scripts.condensing")
local no_delivery = require("scripts.no_delivery")
local dungeon = require("scripts.dungeon")
local story = require("scripts.story")
local cores = require("scripts.cores")
local events = require("scripts.events")
local achievements = require("scripts.achievements")
local map_markers = require("scripts.map_markers")
local guide = require("scripts.guide")
local ancients = require("scripts.ancients")
local planet_events = require("scripts.planet_events")
local notify = require("scripts.notify")
local decipher_machines = require("scripts.decipher_machines")
local sap_registry = require("sap_registry")
map_markers.is_scouted = exploration.is_scouted
exploration.on_scouted = map_markers.on_scouted
table.insert(events.listeners, achievements.on_event)
dungeon.on_event = events.handle
cores.on_bonus = function(force, planet) events.handle("pedestal", force, planet) end
dungeon.on_core_taken = story.on_core_taken

script.on_init(function()
  oxygen.on_init()
  exploration.on_init()
  techtree.on_init()
  quality_bonus.on_init()
  dungeon.on_init()
end)

script.on_configuration_changed(function()
  sap_registry.reset_all()
  oxygen.on_configuration_changed()
  exploration.on_configuration_changed()
  techtree.on_configuration_changed()
  quality_bonus.on_configuration_changed()
  map_markers.on_configuration_changed()
  dungeon.on_init()
  dungeon.add_missing_entrances()
  cores.on_configuration_changed()
end)

-- Кислород
script.on_nth_tick(oxygen.TICK_INTERVAL, oxygen.on_tick)
script.on_event(defines.events.on_player_created, function(event)
  oxygen.on_player_created(event)
  diary.on_player_ready(event)
end)
-- Выбор происхождения: сразу при входе в игру, а если идёт вступительный ролик — после него.
script.on_event({ defines.events.on_player_joined_game, defines.events.on_cutscene_cancelled,
                  defines.events.on_cutscene_finished }, diary.on_player_ready)
script.on_event(defines.events.on_player_respawned, oxygen.on_player_respawned)
script.on_event(defines.events.on_player_removed, function(event)
  oxygen.on_player_removed(event)
  dungeon.on_player_removed(event)
  achievements.on_player_removed(event)
end)
script.on_event(defines.events.on_runtime_mod_setting_changed, oxygen.on_settings_changed)

-- Дневник
script.on_event("sap-toggle-diary", diary.toggle)

-- Исследование планет
-- (постройка телескопа обрабатывается ниже, вместе с бонусами качества)
script.on_event(defines.events.on_rocket_launch_ordered, exploration.on_rocket_launch_ordered)
script.on_event(defines.events.on_force_created, function(event)
  exploration.on_force_created(event)
  techtree.on_force_created(event)
end)
script.on_event(defines.events.on_research_finished, function(event)
  exploration.on_research_finished(event)
  quality_bonus.on_research_finished(event)
end)

-- Дерево технологий и дневник: у мода один обработчик на событие, поэтому общие.
script.on_event(defines.events.on_gui_opened, function(event)
  techtree.on_gui_opened(event)
  dungeon.on_gui_opened(event)
  story.on_gui_opened(event)
end)
script.on_event(defines.events.on_gui_click, function(event)
  techtree.on_gui_click(event)
  diary.on_gui_click(event)
  dungeon.on_gui_click(event)
  story.on_gui_click(event)
end)
script.on_event(defines.events.on_chunk_generated, function(event)
  techtree.on_chunk_generated(event)
  dungeon.on_chunk_generated(event)
end)

-- Постройка: телескоп, бонусы качества, дневник (все постройки игрока).
-- Постройки на космических платформах и копии (on_entity_cloned) тоже считаются: без этого
-- машины, построенные на платформе, не получали бонус качества.
local CLONE_HELPERS = { ["sap-tech-bonus-beacon"] = true, [techtree.AUTO_POWER] = true,
                        ["sap-decipherer-power"] = true, ["sap-logic-lab-power"] = true }
local function on_built(event, entity, cloned)
  if entity.name == "sap-telescope" then exploration.on_built(event) end
  quality_bonus.on_built(event)
  if not cloned then diary.on_built(event) end
  story.on_built(entity)
  cores.on_built(entity)
  techtree.on_built(entity)
  map_markers.on_built(entity)
  condensing.on_built(entity)
end
for _, e in pairs(sap_registry.BUILT_EVENTS) do
  script.on_event(e, function(event)
    local entity = event.entity
    if entity and entity.valid then on_built(event, entity, false) end
  end)
end
script.on_event(defines.events.on_entity_cloned, function(event)
  local entity = event.destination
  -- Служебные сущности (невидимый маяк бонуса, питание автодешифратора) копируются вместе
  -- с машиной: копию убираем, скопированная машина получит свою.
  if entity and entity.valid and CLONE_HELPERS[entity.name] then entity.destroy() return end
  if entity and entity.valid then on_built({ entity = entity, tick = event.tick, name = event.name }, entity, true) end
end)
for _, e in pairs({ defines.events.on_player_mined_entity, defines.events.on_robot_mined_entity,
                    defines.events.on_space_platform_mined_entity, defines.events.script_raised_destroy }) do
  script.on_event(e, function(event)
    quality_bonus.on_removed(event)
    techtree.on_removed(event)
  end)
end
script.on_event(defines.events.on_entity_died, function(event)
  quality_bonus.on_removed(event)
  techtree.on_removed(event)
  diary.on_entity_died(event)
  dungeon.on_entity_died(event)
end)

-- Дневник: остальные события
script.on_event(defines.events.on_entity_damaged, function(event)
  diary.on_entity_damaged(event)
  achievements.on_entity_damaged(event)
end, { { filter = "type", type = "character" } })
script.on_event(defines.events.on_player_crafted_item, diary.on_player_crafted_item)
script.on_event(defines.events.on_player_mined_item, diary.on_player_mined_item)
script.on_event(defines.events.on_rocket_launched, diary.on_rocket_launched)
script.on_event(defines.events.on_player_changed_surface, diary.on_player_changed_surface)
script.on_event(defines.events.on_player_died, function(event)
  diary.on_player_died(event)
  dungeon.on_player_died(event)
end)
script.on_nth_tick(diary.TICK_INTERVAL, diary.on_tick)
script.on_nth_tick(121, diary.on_burst_tick)
script.on_nth_tick(120 + 7, techtree.on_tick)
script.on_nth_tick(techtree.AUTO_INTERVAL + 1, techtree.on_auto_tick)
-- Дешифратор и ЛЛК: работа во времени, питание, окно.
script.on_nth_tick(decipher_machines.TICK, decipher_machines.on_tick)
script.on_event(defines.events.on_gui_checked_state_changed, decipher_machines.on_gui_checked_state_changed)
-- Карты планет: метки на разведанных планетах.
script.on_event(defines.events.on_chunk_charted, map_markers.on_chunk_charted)
script.on_event(defines.events.on_surface_created, map_markers.on_surface_created)
script.on_nth_tick(map_markers.SCANNER_CHECK, map_markers.on_scanner_tick)
-- События на планетах.
script.on_nth_tick(planet_events.TICK_INTERVAL, planet_events.on_tick)
script.on_nth_tick(59, planet_events.on_hazard_tick)
script.on_event(defines.events.on_gui_selection_state_changed, techtree.on_gui_selection_state_changed)
script.on_event(defines.events.on_entity_settings_pasted, techtree.on_entity_settings_pasted)
script.on_event(defines.events.on_cargo_pod_finished_descending, diary.on_cargo_pod_finished_descending)
-- Справочник Space Age+ — страницы в Informatron.
remote.add_interface("sap-guide", {
  informatron_menu = guide.informatron_menu,
  informatron_page_content = guide.informatron_page_content,
  quality_progress = function(force_name) return guide.quality_progress(game.forces[force_name]) end,
  biography = function(force_name) return guide.biography(game.forces[force_name]) end,
  goals = function(force_name) return guide.goals(game.forces[force_name]) end,
})

-- Интерфейс дневника; функции informatron_* делают его страницей мода Informatron, если тот установлен.
remote.add_interface("sap-diary", {
  informatron_menu = diary.informatron_menu,
  informatron_page_content = diary.informatron_page_content,
  informatron_page_content_update = diary.informatron_page_content_update,
  add = function(force_name, key)
    local force = game.forces[force_name]
    if force then diary.add(force, key) end
  end,
  text_key = function(key, background) return diary.text_key(key, background) end,
  check_base = function(force_name) diary.check_base_now(game.forces[force_name]) end,
  entries = function(force_name)
    local result = {}
    local s = storage.diary and storage.diary.forces[game.forces[force_name].index]
    for _, e in pairs(s and s.entries or {}) do result[#result + 1] = e.key end
    return result
  end,
})

-- Для автотестов.
local sap_settings = require("sap_settings")
remote.add_interface("sap-core", {
  get_setting = function(name) return sap_settings.get(name) end,
  -- Тесты с игроком: «нажатие» на элемент окна и на клавишу дневника (те же обработчики).
  test_click = function(player_index, element)
    local event = { element = element, player_index = player_index, name = defines.events.on_gui_click }
    techtree.on_gui_click(event)
    diary.on_gui_click(event)
    dungeon.on_gui_click(event)
    story.on_gui_click(event)
  end,
  test_select = function(player_index, element)
    techtree.on_gui_selection_state_changed({ element = element, player_index = player_index })
  end,
  test_toggle_diary = function(player_index) diary.toggle({ player_index = player_index }) end,
  test_set_llk_chance = function(value) settings.global["sap-llk-chance"] = { value = value } end, -- luacheck: ignore 122
  -- Автоматический дешифратор: один цикл машины, её запись и правило выбора.
  test_auto_step = function(entity)
    local record = techtree.auto_record(entity)
    local done = techtree.auto_step(record)
    return { done = done, status = record.status[1], rule = record.rule, power = record.power and record.power.valid and record.power or nil }
  end,
  test_auto_rule = function(entity, rule) techtree.auto_record(entity).rule = rule end,
  test_pick_rule = function(force_name, options, rule) return techtree.pick_by_rule(game.forces[force_name], options, rule) end,
  -- Дешифратор и ЛЛК как машины: галочка колбы, мгновенное завершение работы, состояние.
  test_check = function(player_index, element, state)
    element.state = state
    decipher_machines.on_gui_checked_state_changed({ element = element, player_index = player_index })
  end,
  test_finish_machines = function(llk_roll) decipher_machines.test_finish_all(llk_roll) end,
  test_machine_info = function(entity) return decipher_machines.test_info(entity) end,
  test_machine_step = function() decipher_machines.on_tick() end,
  decipher = function(force_name, entity, choice, llk_roll)
    local names, message = techtree.test_run(game.forces[force_name], entity, choice, llk_roll)
    return { names = names, message = message }
  end,
  oxygen_step = function(character, initial_air) return oxygen.test_step(character, initial_air) end,
  no_delivery_override = function(surface_name, value) no_delivery.set_override(surface_name, value) end,
  check_pod = function(pod) return no_delivery.check_pod(pod, nil) end,
  unlock_tech = function(force_name, tech, quality) techtree.unlock(game.forces[force_name], tech, quality) end,
  test_sync_techtree = function(force_name) techtree.sync_force_now(game.forces[force_name]) end,
  ancients_read = function(force_name) return ancients.read_count(game.forces[force_name]) end,
  ancients_glyph_of = function(planet) return ancients.glyph_of(planet) end,
  dungeon_generate = function(planet) return dungeon.generate(planet) end,
  dungeon_place_entrance = function(surface_name, position)
    return dungeon.place_entrance(game.get_surface(surface_name), position)
  end,
  dungeon_ensure_entrance = function(surface_name) dungeon.ensure_entrance(game.get_surface(surface_name)) end,
  dungeon_guaranteed = function(surface_name)
    return storage.dungeons and storage.dungeons.guaranteed and storage.dungeons.guaranteed[surface_name]
  end,
  dungeon_enter = function(player_index, entrance) dungeon.enter(game.get_player(player_index), entrance) end,
  dungeon_leave = function(player_index) dungeon.leave(game.get_player(player_index)) end,
  dungeon_reset = function(planet, player_index)
    return dungeon.reset(planet, player_index and game.get_player(player_index) or nil)
  end,
  dungeon_can_reset = function(planet) return dungeon.can_reset(planet) end,
  dungeon_record = function(planet)
    local r = storage.dungeons and storage.dungeons.planets[planet]
    return r and { surface = r.surface, run = r.run, boss = r.boss, final_cache = r.final_cache,
                   core_taken = r.core_taken, trap_kind = r.trap_kind,
                   archive = r.archive, glyph_lock = r.glyph_lock, glyph_needed = r.glyph_needed }
  end,
  dungeon_step_on_traps = function(character, planet)
    return dungeon.step_on_traps(character, storage.dungeons.planets[planet])
  end,
  dungeon_doors = function(planet)
    local n = 0
    for _, d in pairs(storage.dungeons and storage.dungeons.doors or {}) do
      if d.planet == planet and d.door.valid then n = n + 1 end
    end
    return n
  end,
  dungeon_door_locks = function(planet)
    local result = {}
    for _, d in pairs(storage.dungeons and storage.dungeons.doors or {}) do
      if d.planet == planet then result[#result + 1] = { door = d.door, lock = d.lock, lock2 = d.lock2, kind = d.kind } end
    end
    return result
  end,
  achievement_unlocked = function(player_index, name) return achievements.has(player_index, name) end,
  achievement_unlocked_force = function(force_name, name)
    for _, player in pairs(game.forces[force_name].players) do
      if achievements.has(player.index, name) then return true end
    end
    return false
  end,
  cores_applied = function(force_name) return cores.applied(game.forces[force_name]) end,
  cores_item = function(planet) return cores.item_of(planet) end,
  story_choose = function(force_name, ending) return story.choose(game.forces[force_name], ending) end,
  story_ending = function(force_name) return story.ending_of(game.forces[force_name]) end,
  story_decide = function(force_name, decision) return story.decide(game.forces[force_name], decision) end,
  story_stage = function(force_name) return story.stage_of(game.forces[force_name]) end,
  story_available = function(force_name) return story.available(game.forces[force_name]) end,
  test_core_taken = function(force_name, planet) story.on_core_taken(game.forces[force_name], planet) end,
  test_story_gift = function(force_name) story.gift(game.forces[force_name]) end,
  test_story_recharge = function(force_name) story.test_recharge(game.forces[force_name]) end,
  test_set_story_victory = function(value) settings.global["sap-story-victory"] = { value = value } end, -- luacheck: ignore 122
  -- Замер производительности: один вызов периодического обработчика.
  bench_tick = function(which)
    local handlers = {
      auto_decipherer = techtree.on_auto_tick, decipher_machines = decipher_machines.on_tick, scanner = map_markers.on_scanner_tick,
      planet_events = planet_events.on_tick, hazards = planet_events.on_hazard_tick,
      diary = diary.on_tick, cores = cores.on_tick, dungeon = dungeon.on_tick, traps = dungeon.on_trap_tick,
      story = story.on_tick, techtree = techtree.on_tick, quality_rebuild = quality_bonus.on_configuration_changed,
    }
    handlers[which]()
  end,
  test_set_notifications = function(player_index, value)
    game.get_player(player_index).mod_settings["sap-notifications"] = { value = value }
  end,
  test_notify_allows = function(player_index, level) return notify.allows(game.get_player(player_index), level) end,
  test_diary_burst = function(player_index)
    local ps = storage.diary.players[player_index]
    return ps and ps.burst and ps.burst.count or -1
  end,
  test_planet_event = function(name)
    local site = planet_events.start(name)
    return site and { position = site.position, surface = site.surface, cache = site.cache, effect = site.effect } or nil
  end,
  test_planet_event_effects = function() return #planet_events.effects() end,
  planet_event_catalog = function()
    local list = {}
    for _, entry in pairs(planet_events.catalog()) do
      list[#list + 1] = { name = entry.name, planet = entry.planet, effect = entry.def.effect ~= nil }
    end
    return list
  end,
  decipher_handbook = function() return techtree.handbook() end,
  --- Для тестов: завершить все эффекты событий сейчас (сообщения о конце уйдут на ближайшей проверке).
  test_planet_event_expire = function()
    for _, e in pairs(planet_events.effects()) do e.until_tick = game.tick end
    planet_events.on_tick()
    return #planet_events.effects()
  end,
  test_planet_event_hazards = function() return #storage.planet_events.hazards end,
  test_scan = function(entity)
    local record = map_markers.scanner(entity)
    return record and { found = map_markers.scan(record), radius = record.radius } or nil
  end,
  test_scout = function(force_name, planet)
    local s = storage.exploration and storage.exploration[game.forces[force_name].index]
    if s then s.scouted[planet], s.found[planet] = true, true end
    map_markers.on_scouted(game.forces[force_name], planet)
  end,
  test_quality_refresh = function() quality_bonus.on_configuration_changed() end,
  researched_tiers = function(force_name, tech) return quality_bonus.researched_tiers(game.forces[force_name], tech) end,
  researched_quality = function(force_name, tech) return quality_bonus.researched_quality(game.forces[force_name], tech) end,
})

-- Захват ульев SA+
script.on_event(defines.events.on_script_trigger_effect, capture.on_script_trigger_effect)

-- Конденсация пара (паровая турбина Mk2, мега-турбина)
script.on_nth_tick(condensing.TICK_INTERVAL + 2, condensing.on_tick)

-- Хардкор «Без доставки с платформы»
script.on_event(defines.events.on_cargo_pod_finished_ascending, no_delivery.on_cargo_pod_finished_ascending)

-- Подземелья древней расы: двери открываются по замкам.
script.on_nth_tick(dungeon.TICK_INTERVAL + 3, dungeon.on_tick)
script.on_nth_tick(dungeon.TRAP_INTERVAL + 1, dungeon.on_trap_tick)

-- Сюжет: перезарядка Древнего узла после «остаться».
script.on_nth_tick(3600 + 11, story.on_tick)

-- Ядра планет: бонусы, пока ядро в пьедестале или узле.
script.on_nth_tick(cores.TICK_INTERVAL + 5, cores.on_tick)
