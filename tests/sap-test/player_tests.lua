-- Тесты с настоящим игроком (MODE=player: factorio --test-save ... --test-arg player).
-- Проверяют окна и всё, что требует LuaPlayer: индикатор и расход кислорода, дневник,
-- дешифратор, ЛЛК, лифт. Нажатия на кнопки идут через тестовые remote-вызовы модов, которые
-- запускают те же обработчики, что и настоящий клик.

local player_tests = {}

local function find(element, predicate)
  if predicate(element) then return element end
  for _, child in pairs(element.children) do
    local found = find(child, predicate)
    if found then return found end
  end
  return nil
end

local function find_all(element, predicate, out)
  out = out or {}
  if predicate(element) then out[#out + 1] = element end
  for _, child in pairs(element.children) do find_all(child, predicate, out) end
  return out
end

local function by_action(action)
  return function(e) return e.tags and e.tags.sap_action == action end
end

function player_tests.register(steps, check, finish)
  local function player() return game.get_player(1) end

  steps[5] = function()
    -- Во freeplay игра начинается с заставки, и персонажа ещё нет.
    local p = player()
    if p and p.controller_type == defines.controllers.cutscene then p.exit_cutscene() end
    if p and not p.character then p.create_character() end
  end

  -- Выбор происхождения появляется сам в начале игры.
  steps[8] = function()
    local frame = player().gui.screen["sap_origin_frame"]
    check("player origin: choice shown at game start", frame ~= nil)
    local buttons = frame and find_all(frame, by_action("diary-background")) or {}
    check("player origin: four origins offered", #buttons == 4, #buttons)
  end

  steps[10] = function()
    local p = player()
    check("player: test player exists", p ~= nil and p.character ~= nil)
  end

  -- Кислород ----------------------------------------------------------------------
  steps[20] = function()
    local p = player()
    local vulcanus = game.planets["vulcanus"].create_surface()
    vulcanus.request_to_generate_chunks({ 0, 0 }, 3)
    vulcanus.force_generate_chunk_requests()
    storage.pt_spot = vulcanus.find_non_colliding_position("character", { 0, 0 }, 60, 1, true)
    p.get_inventory(defines.inventory.character_armor).clear()
    p.teleport(storage.pt_spot, vulcanus)
    storage.pt_health = p.character.health
  end

  -- Гарантированный вход в подземелье отмечается на карте (в игре с игроком разведка идёт).
  steps[30] = function()
    local gleba = game.planets.gleba.surface or game.planets.gleba.create_surface()
    remote.call("sap-core", "dungeon_ensure_entrance", gleba.name)
    storage.player_guaranteed = remote.call("sap-core", "dungeon_guaranteed", gleba.name)
  end
  -- Карта разведанной планеты: ресурсы, опасности и точки интереса отмечаются сами.
  steps[40] = function()
    local surface = game.planets.vulcanus.surface or game.planets.vulcanus.create_surface()
    surface.request_to_generate_chunks({ 0, 0 }, 4)
    surface.force_generate_chunk_requests()
    local function put(name, near, force)
      local pos = surface.find_non_colliding_position(name, near, 40, 1)
      return pos and surface.create_entity({ name = name, position = pos, force = force })
    end
    storage.map_spawner = put("biter-spawner", { 60, 60 }, "enemy")
    storage.map_wreck = put("sap-data-wreck", { -60, 50 }, "neutral")
    remote.call("sap-core", "test_scout", player().force.name, "vulcanus")
  end
  steps[245] = function()
    local force = player().force
    local surface = game.planets.vulcanus.surface
    local kinds = { resource = 0, danger = 0, poi = 0 }
    for _, t in pairs(force.find_chart_tags(surface)) do
      local icon = t.icon or {}
      if icon.name == "signal-alert" then kinds.danger = kinds.danger + 1
      elseif icon.name == "sap-data-wreck" then kinds.poi = kinds.poi + 1
      elseif icon.type == "item" or icon.type == "fluid" then kinds.resource = kinds.resource + 1 end
    end
    log("SAP-TEST INFO map markers on vulcanus " .. serpent.line(kinds))
    check("player map: resources marked on a scouted planet", kinds.resource > 0, serpent.line(kinds))
    check("player map: danger zone marked", kinds.danger > 0, serpent.line(kinds))
    check("player map: point of interest marked", kinds.poi > 0, serpent.line(kinds))
    local own = 0
    for _, t in pairs(force.find_chart_tags(game.surfaces.nauvis)) do
      if t.icon and t.icon.name == "signal-alert" then own = own + 1 end
    end
    check("player map: no markers on Nauvis", own == 0, own)
  end

  -- Планетарный сканер: находит обломок в радиусе и отмечает его на карте.
  steps[100] = function()
    local surface = game.surfaces.nauvis
    surface.request_to_generate_chunks({ 120, -120 }, 2)
    surface.force_generate_chunk_requests()
    local wpos = surface.find_non_colliding_position("sap-data-wreck", { 120, -120 }, 30, 1)
    storage.scan_wreck = wpos and surface.create_entity({ name = "sap-data-wreck", position = wpos, force = "neutral" })
    local spos = surface.find_non_colliding_position("sap-planetary-scanner", { 30, -30 }, 30, 1)
    storage.scanner = surface.create_entity({ name = "sap-planetary-scanner", position = spos, force = player().force,
                                              raise_built = true })
    local r = remote.call("sap-core", "test_scan", storage.scanner)
    check("player scanner: finds a hidden point", r ~= nil and r.found >= 1, r and r.found)
    check("player scanner: next search looks further", r ~= nil and r.radius > 160, r and r.radius)
  end
  steps[420] = function()
    local w = storage.scan_wreck
    local tags = w and w.valid and player().force.find_chart_tags(w.surface,
      { { w.position.x - 2, w.position.y - 2 }, { w.position.x + 2, w.position.y + 2 } }) or {}
    check("player scanner: found point marked on the map", #tags == 1, #tags)
  end

  steps[250] = function()
    local g = storage.player_guaranteed
    local tags = g and g.valid and player().force.find_chart_tags(g.surface,
      { { g.position.x - 2, g.position.y - 2 }, { g.position.x + 2, g.position.y + 2 } }) or {}
    check("player dungeon: entrance marked on the map", #tags == 1, #tags)
  end

  steps[260] = function()
    local p = player()
    check("player oxygen: indicator shown on Vulcanus", p.gui.top["sap_oxygen_frame"] ~= nil)
    check("player oxygen: suffocating without armor", p.character and p.character.health < storage.pt_health,
          p.character and p.character.health)
    -- Броня с баллоном; на Наувисе баллон заполняется.
    local armor = p.get_inventory(defines.inventory.character_armor)
    armor.insert({ name = "modular-armor", count = 1 })
    armor[1].grid.put({ name = "sap-oxygen-tank-equipment" })
    p.teleport({ 0, 0 }, game.surfaces.nauvis)
  end

  steps[330] = function()
    local p = player()
    check("player oxygen: indicator hidden on Nauvis", p.gui.top["sap_oxygen_frame"] == nil)
    p.character.health = p.character.max_health
    p.teleport(storage.pt_spot, game.surfaces["vulcanus"])
  end

  steps[620] = function()
    local p = player()
    check("player oxygen: tank keeps you alive", p.character and p.character.health == p.character.max_health,
          p.character and p.character.health)
    local frame = p.gui.top["sap_oxygen_frame"]
    check("player oxygen: bar shows remaining air", frame ~= nil and frame.bar.value > 0 and frame.bar.value < 1,
          frame and frame.bar.value)
    p.teleport({ 0, 0 }, game.surfaces.nauvis)
  end

  -- Автоматический дешифратор: окно с правилом и состоянием.
  steps[650] = function()
    local p = player()
    if not remote.call("sap-core", "get_setting", "sap-techtree-enabled") then return end
    local name = "sap-auto-decipherer"
    local e = p.surface.create_entity({ name = name, force = p.force, raise_built = true,
                                        position = p.surface.find_non_colliding_position(name, p.position, 20, 1) })
    p.opened = e
    local panel = p.gui.relative["sap_techtree_auto"]
    check("player auto decipherer: panel shown", panel ~= nil and panel.rule ~= nil and panel.status ~= nil)
    if panel then
      panel.rule.selected_index = 3
      remote.call("sap-core", "test_select", p.index, panel.rule)
      local r = remote.call("sap-core", "test_auto_step", e)
      check("player auto decipherer: rule saved", r.rule == "expensive", r.rule)
    end
    p.opened = nil
    e.destroy({ raise_destroy = true })
  end

  -- Дневник помнит планеты: у Вулкануса (игрок был там на шаге 330) своя запись.
  steps[670] = function()
    local entries = {}
    for _, k in pairs(remote.call("sap-diary", "entries", player().force.name)) do entries[k] = true end
    check("player diary: own entry for the visited planet", entries["visit-vulcanus"] == true)
    check("player diary: no entry for a planet not visited", entries["visit-aquilo"] == nil)
    check("player diary: planet entry in the background's voice",
          remote.call("sap-diary", "text_key", "visit-vulcanus", "explorer") == "visit-vulcanus-explorer")
  end

  -- Уведомления: настройка игрока и сведение пачки записей дневника.
  steps[690] = function()
    local p = player()
    check("player notify: everything by default", remote.call("sap-core", "test_notify_allows", p.index, 2))
    remote.call("sap-core", "test_set_notifications", p.index, "important")
    check("player notify: important only hides minor", not remote.call("sap-core", "test_notify_allows", p.index, 2)
          and remote.call("sap-core", "test_notify_allows", p.index, 1))
    remote.call("sap-core", "test_set_notifications", p.index, "none")
    check("player notify: none still shows danger warnings", remote.call("sap-core", "test_notify_allows", p.index, 0)
          and not remote.call("sap-core", "test_notify_allows", p.index, 1))
    remote.call("sap-core", "test_set_notifications", p.index, "all")
    for _, key in pairs({ "first-reactor", "first-robot", "buildings-1000" }) do
      remote.call("sap-diary", "add", p.force.name, key)
    end
    check("player notify: a burst of entries is merged", remote.call("sap-core", "test_diary_burst", p.index) >= 1,
          remote.call("sap-core", "test_diary_burst", p.index))
  end

  -- Справочник в Informatron: прогресс ступеней технологий и легенда меток.
  steps[680] = function()
    local p = player()
    if not remote.call("sap-core", "get_setting", "sap-techtree-enabled") then return end
    remote.call("sap-core", "unlock_tech", p.force.name, "automation-2", "rare")
    p.force.technologies["automation-2-sap-uncommon"].researched = true
    local rows = remote.call("sap-guide", "quality_progress", p.force.name)
    local row
    for _, r in pairs(rows) do if r.tech == "automation-2" then row = r end end
    check("player guide: found technology listed", row ~= nil)
    if row then
      check("player guide: tier states", row.states.uncommon == "researched" and row.states.rare == "open"
            and row.states.epic == "hidden", serpent.line(row.states))
      check("player guide: total bonus of researched tiers", math.abs(row.total.speed - 0.05) < 0.001, serpent.line(row.total))
    end
    remote.call("informatron", "informatron_open_to_page", { player_index = p.index, interface = "sap-guide", page_name = "sap-tech-quality" })
    local root = p.gui.screen["informatron"]
    local grid = root and find(root, function(e) return e.name == "sap_quality_table" end)
    check("player guide: quality page shows the table", grid ~= nil and #grid.children > 7, grid and #grid.children)
    remote.call("informatron", "informatron_open_to_page", { player_index = p.index, interface = "sap-guide", page_name = "sap-map-legend" })
    root = p.gui.screen["informatron"]
    local legend = root and find(root, function(e) return e.type == "table" end)
    check("player guide: map legend page", legend ~= nil and #legend.children == 12, legend and #legend.children)
    -- Биография: помнит Вулканус и кто высадился первым.
    local bio = remote.call("sap-guide", "biography", p.force.name)
    local vulcanus
    for _, pl in pairs(bio.planets) do if pl.planet == "vulcanus" then vulcanus = pl end end
    check("player biography: remembers the planet and who landed first", vulcanus ~= nil and vulcanus.player == p.name,
          serpent.line(bio.planets))
    -- Статические страницы справочника.
    for _, page in pairs({ "sap-page-diary", "sap-page-technologies", "sap-page-ancients", "sap-page-maps",
                           "sap-page-messages" }) do
      remote.call("informatron", "informatron_open_to_page", { player_index = p.index, interface = "sap-guide", page_name = page })
      local text = p.gui.screen["informatron"] and find(p.gui.screen["informatron"], function(e)
        return e.type == "label" and type(e.caption) == "table" and e.caption[1] == "sap-guide.text_" .. page end)
      check("player guide: page " .. page, text ~= nil)
    end
    -- Параметры подписи окно хранит строками. Подсказки с числами из констант: дешифратор и ЛЛК, события, передышки, настройки, планеты.
    local function open_page(page)
      remote.call("informatron", "informatron_open_to_page", { player_index = p.index, interface = "sap-guide", page_name = page })
      return p.gui.screen["informatron"]
    end
    local function find_caption(page_root, key)
      return page_root and find(page_root, function(e)
        return e.type == "label" and type(e.caption) == "table" and e.caption[1] == key end)
    end
    root = open_page("sap-page-decipher")
    local quality_rows = root and find(root, function(e) return e.name == "sap_decipher_quality" end)
    check("player guide: decipher page has the card quality table", quality_rows ~= nil and #quality_rows.children == 3 * 6,
          quality_rows and #quality_rows.children)
    local run = find_caption(root, "sap-guide.decipher-run")
    local info = remote.call("sap-core", "decipher_handbook")
    check("player guide: decipher numbers come from the machine", run ~= nil and run.caption[2] == tostring(info.packs)
          and run.caption[4] == tostring(info.decipherer.seconds)
          and run.caption[5] == tostring(math.floor(info.decipherer.power / 1000 + 0.5)),
          run and serpent.line(run.caption))
    local llk = find_caption(root, "sap-guide.llk-run") or find_caption(root, "sap-guide.llk-off")
    check("player guide: decipher page covers the logic lab", llk ~= nil)
    if llk and llk.caption[1] == "sap-guide.llk-run" then
      check("player guide: logic lab chance from the setting", llk.caption[6] == tostring(settings.global["sap-llk-chance"].value)
            and llk.caption[7] == tostring(math.floor(info.llk_pity * 100 + 0.5)), serpent.line(llk.caption))
    end
    check("player guide: auto decipherer described", find_caption(root, "sap-guide.auto-run") ~= nil)
    root = open_page("sap-page-events")
    check("player guide: events page", find_caption(root, "sap-guide.events-intro") ~= nil)
    root = open_page("sap-page-respites")
    local respites = root and find(root, function(e) return e.name == "sap_respites_table" end)
    local respite_count = 0
    for _, entry in pairs(remote.call("sap-core", "planet_event_catalog")) do
      if entry.effect then respite_count = respite_count + 1 end
    end
    if respite_count > 0 then
      check("player guide: respites page lists every respite", respites ~= nil and #respites.children == 4 * (respite_count + 1),
            respites and #respites.children)
    else
      check("player guide: respites page without planets", find_caption(root, "sap-guide.respites-none") ~= nil)
    end
    root = open_page("sap-page-settings")
    local main_settings = root and find(root, function(e) return e.name == "sap_settings_main" end)
    check("player guide: settings page", main_settings ~= nil and #main_settings.children >= 10,
          main_settings and #main_settings.children)
    for _, page in pairs({ "sap-page-planets", "sap-page-oxygen", "sap-page-exploration", "sap-page-capture", "sap-page-dungeons" }) do
      root = open_page(page)
      check("player guide: page " .. page, root ~= nil and find(root, function(e)
        return e.type == "label" and type(e.caption) == "table"
          and (string.find(e.caption[1], "tips-and-tricks-item-description.", 1, true) == 1
               or e.caption[1] == "sap-guide.planets-intro") end) ~= nil)
    end
    -- Текущие цели: список с отметками, первая невыполненная — «дальше».
    local goals = remote.call("sap-guide", "goals", p.force.name)
    local keys = {}
    for _, g in pairs(goals) do keys[g.key] = g end
    check("player goals: list covers the main lines", keys.tiers and keys.nexus and keys.endings and keys.cores ~= nil,
          serpent.line(goals))
    check("player goals: open tier counted", keys.tiers and keys.tiers.done == false, keys.tiers and serpent.line(keys.tiers))
    remote.call("informatron", "informatron_open_to_page", { player_index = p.index, interface = "sap-guide", page_name = "sap-goals" })
    local goals_table = p.gui.screen["informatron"] and find(p.gui.screen["informatron"], function(e) return e.name == "sap_goals_table" end)
    check("player goals: page shows the goals", goals_table ~= nil and #goals_table.children == 2 * #goals,
          goals_table and #goals_table.children)
    remote.call("informatron", "informatron_open_to_page", { player_index = p.index, interface = "sap-guide", page_name = "sap-biography" })
    root = p.gui.screen["informatron"]
    local bio_table = root and find(root, function(e) return e.name == "sap_bio_table" end)
    check("player biography: page shows the deeds", bio_table ~= nil and #bio_table.children == 22, bio_table and #bio_table.children)
    if root then root.destroy() end
  end

  -- Дневник -----------------------------------------------------------------------
  steps[700] = function()
    local p = player()
    -- Дневник — страница в окне Informatron.
    local function window() return p.gui.screen["informatron"] end
    remote.call("sap-core", "test_toggle_diary", p.index)
    local frame = window()
    check("player diary: informatron opens", frame ~= nil)
    if not frame then return end
    local content = find(frame, function(e) return e.name == "sap_diary_content" end)
    check("player diary: diary page shown", content ~= nil)
    local buttons = find_all(frame, by_action("diary-background"))
    check("player diary: four backgrounds offered", #buttons == 4, #buttons)
    check("player origin: start window still waits for a choice", p.gui.screen["sap_origin_frame"] ~= nil)
    if buttons[1] then remote.call("sap-core", "test_click", p.index, buttons[1]) end
    check("player origin: choosing in the diary closes the start window", p.gui.screen["sap_origin_frame"] == nil)
    frame = window()
    local list = frame and find(frame, function(e) return e.name == "sap_diary_content" end)
    check("player diary: entries shown after choosing", list ~= nil and #list.children >= 1,
          list and #list.children)
    if list then
      -- Новая запись появляется на открытой странице (Informatron обновляет её раз в секунду).
      local before = #list.children
      remote.call("sap-diary", "add", p.force.name, "first-train")
      remote.call("sap-diary", "informatron_page_content_update",
                  { player_index = p.index, page_name = "sap-diary", element = list.parent })
      check("player diary: informatron page updates", #list.children == before + 1, #list.children)
      -- Первая кнопка — Корпорат: ключевая запись звучит его голосом, обычная — общим текстом.
      remote.call("sap-diary", "add", p.force.name, "first-rocket")
      remote.call("sap-diary", "informatron_page_content_update",
                  { player_index = p.index, page_name = "sap-diary", element = list.parent })
      local function has_caption(key)
        return find(list, function(e) return e.type == "label" and type(e.caption) == "table" and e.caption[1] == key end) ~= nil
      end
      check("player diary: key entry in the background's voice", has_caption("sap-diary-text.first-rocket-corporate"))
      check("player diary: ordinary entry uses the shared text", has_caption("sap-diary-text.first-train"))
    end
    remote.call("sap-core", "test_toggle_diary", p.index)
    check("player diary: window closes", window() == nil)
  end

  -- Дешифратор ---------------------------------------------------------------------
  local function machine(name, near, packs)
    local p = player()
    local surface = p.surface
    local e = surface.create_entity({ name = name, position = surface.find_non_colliding_position(name, near, 30, 1),
                                      force = p.force })
    if packs then
      local inv = e.get_inventory(defines.inventory.chest)
      inv.insert({ name = "automation-science-pack", count = 10 })
      inv.insert({ name = "logistic-science-pack", count = 10 })
    end
    return e
  end

  local function enabled_count(force)
    local n = 0
    for name in pairs(prototypes.mod_data["sap-tech-catalog"].data) do
      if force.technologies[name] and force.technologies[name].enabled then n = n + 1 end
    end
    return n
  end

  steps[800] = function()
    local p = player()
    local dec = machine("sap-decipherer", { 6, 6 }, true)
    dec.get_inventory(defines.inventory.chest).insert({ name = "sap-data-card-logistics", count = 1, quality = "epic" })
    dec.get_inventory(defines.inventory.chest).insert({ name = "military-science-pack", count = 10 })
    p.opened = dec
    local panel = p.gui.relative["sap_decipher_panel"]
    check("player decipherer: side panel on opening", panel ~= nil)
    if not panel then return end
    local toggles = find_all(panel, by_action("pack-toggle"))
    check("player decipherer: checkbox for every pack kind", #toggles == 3, #toggles)
    -- Снятая галочка: эти колбы не тратятся.
    local military
    for _, t in pairs(toggles) do if t.tags.pack == "military-science-pack" then military = t end end
    if military then remote.call("sap-core", "test_check", p.index, military, false) end
    remote.call("sap-core", "test_click", p.index, find(panel, by_action("run")))
    local info = remote.call("sap-core", "test_machine_info", dec)
    check("player decipherer: works over time", info.working and info.total > 0, serpent.line(info))
    local inv = dec.get_inventory(defines.inventory.chest)
    check("player decipherer: unchecked packs kept", inv.get_item_count("military-science-pack") == 10
          and inv.get_item_count("automation-science-pack") == 0 and inv.get_item_count("logistic-science-pack") == 0)
    -- Без электричества работа стоит.
    remote.call("sap-core", "test_machine_step")
    info = remote.call("sap-core", "test_machine_info", dec)
    check("player decipherer: no progress without power", info.working and info.done == 0, serpent.line(info))
    if info.power then info.power.energy = 1000000 end
    remote.call("sap-core", "test_machine_step")
    info = remote.call("sap-core", "test_machine_info", dec)
    check("player decipherer: progress with power", info.done and info.done > 0, serpent.line(info))
    remote.call("sap-core", "test_finish_machines")
    local options = find_all(panel, by_action("choose"))
    check("player decipherer: three options in the panel", #options == 3, #options)
    -- Обновление: 5 колб каждого вида, следующее — 10.
    inv.insert({ name = "automation-science-pack", count = 20 })
    inv.insert({ name = "logistic-science-pack", count = 20 })
    remote.call("sap-core", "test_machine_step") -- окно замечает новые колбы на следующем обновлении
    local refresh = find(panel, by_action("refresh"))
    check("player decipherer: refresh offered for a card", refresh ~= nil and refresh.enabled)
    if refresh then remote.call("sap-core", "test_click", p.index, refresh) end
    check("player decipherer: first refresh costs 5", inv.get_item_count("automation-science-pack") == 15,
          inv.get_item_count("automation-science-pack"))
    remote.call("sap-core", "test_finish_machines")
    refresh = find(panel, by_action("refresh"))
    if refresh then remote.call("sap-core", "test_click", p.index, refresh) end
    check("player decipherer: second refresh costs 10", inv.get_item_count("automation-science-pack") == 5,
          inv.get_item_count("automation-science-pack"))
    remote.call("sap-core", "test_finish_machines")
    options = find_all(panel, by_action("choose"))
    local before = enabled_count(p.force)
    if options[1] then remote.call("sap-core", "test_click", p.index, options[1]) end
    check("player decipherer: choosing unlocks a technology", enabled_count(p.force) == before + 1,
          before .. " -> " .. enabled_count(p.force))
    check("player decipherer: options gone after choice", #find_all(panel, by_action("choose")) == 0)
    p.opened = nil
  end

  -- ЛЛК -----------------------------------------------------------------------------
  steps[900] = function()
    local p = player()
    remote.call("sap-core", "test_set_llk_chance", 10)
    local llk = machine("sap-logic-lab", { -6, 6 }, false)
    p.opened = llk
    local panel = p.gui.relative["sap_decipher_panel"]
    check("player llk: side panel on opening", panel ~= nil)
    if not panel then return end
    local inv = llk.get_inventory(defines.inventory.chest)
    -- Неудача: обрывок данных и +5% к шансу.
    inv.insert({ name = "automation-science-pack", count = 10 })
    inv.insert({ name = "logistic-science-pack", count = 10 })
    remote.call("sap-core", "test_click", p.index, find(panel, by_action("run")))
    remote.call("sap-core", "test_finish_machines", 0.99)
    local info = remote.call("sap-core", "test_machine_info", llk)
    check("player llk: failure gives a data scrap", inv.get_item_count("sap-data-scrap") == 1)
    check("player llk: failure raises the chance", info.misses == 1, info.misses)
    inv.insert({ name = "automation-science-pack", count = 10 })
    inv.insert({ name = "logistic-science-pack", count = 10 })
    remote.call("sap-core", "test_click", p.index, find(panel, by_action("run")))
    remote.call("sap-core", "test_finish_machines", 0)
    local options = find_all(panel, by_action("choose"))
    check("player llk: success offers up to two, no refresh", #options >= 1 and #options <= 2
          and find(panel, by_action("refresh")) == nil, #options)
    info = remote.call("sap-core", "test_machine_info", llk)
    check("player llk: success resets the chance", info.misses == 0, info.misses)
    if options[1] then remote.call("sap-core", "test_click", p.index, options[1]) end
    p.opened = nil
  end

  -- Лифт Nivar ----------------------------------------------------------------------
  steps[1000] = function()
    local p = player()
    local nivar = game.planets["nivar"].create_surface()
    nivar.request_to_generate_chunks({ 0, 0 }, 2)
    nivar.force_generate_chunk_requests()
    local pos = nivar.find_non_colliding_position("sap-nivar-elevator", { 0, 0 }, 40, 1)
    local elevator = nivar.create_entity({ name = "sap-nivar-elevator", position = pos, force = p.force, raise_built = true })
    p.teleport(nivar.find_non_colliding_position("character", { pos.x + 3, pos.y }, 10, 1), nivar)
    p.opened = elevator
    local frame = p.gui.relative["sap_nivar_elevator"]
    check("player elevator: travel button on opening", frame ~= nil and frame.go ~= nil)
    if frame then remote.call("sap-nivar", "test_click", p.index, frame.go) end
    check("player elevator: went down to the caves", p.surface.name == "nivar-caves", p.surface.name)
    storage.pt_cave_elevator = remote.call("sap-nivar", "partner_of", elevator)
  end

  steps[1060] = function()
    local p = player()
    local partner = storage.pt_cave_elevator
    if partner and partner.valid then
      p.opened = partner
      local frame = p.gui.relative["sap_nivar_elevator"]
      if frame then remote.call("sap-nivar", "test_click", p.index, frame.go) end
    end
    check("player elevator: came back up", p.surface.name == "nivar", p.surface.name)
  end

  -- Подземелье ----------------------------------------------------------------------
  steps[1100] = function()
    local p = player()
    local nauvis = game.surfaces.nauvis
    p.teleport(nauvis.find_non_colliding_position("character", { 30, 30 }, 30, 1) or { 30, 30 }, nauvis)
    local entrance = remote.call("sap-core", "dungeon_place_entrance", "nauvis", { p.position.x + 4, p.position.y })
    storage.pt_entrance = entrance
    p.opened = entrance
    local frame = p.gui.relative["sap_dungeon_frame"]
    check("player dungeon: entrance window", frame ~= nil)
    if frame then remote.call("sap-core", "test_click", p.index, frame.go) end
    check("player dungeon: went down", p.surface.name == "sap-dungeon-nauvis", p.surface.name)
  end

  steps[1120] = function()
    local p = player()
    local trap = p.surface.find_entities_filtered({ name = "sap-ancient-trap", limit = 1 })[1]
    check("player dungeon: trap found", trap ~= nil)
    if trap then
      storage.pt_back = p.position
      p.teleport(trap.position)
      storage.pt_trap_health = p.character.health
    end
  end

  steps[1145] = function()
    local p = player()
    check("player dungeon: stepping on a trap hurts", p.character and p.character.health < storage.pt_trap_health,
          p.character and p.character.health)
    if storage.pt_back then p.teleport(storage.pt_back) end
    local entries = {}
    for _, k in pairs(remote.call("sap-diary", "entries", p.force.name)) do entries[k] = true end
    check("player diary: trap entry", entries["dungeon-trap"] == true)
  end

  steps[1160] = function()
    local p = player()
    local exit = p.surface.find_entities_filtered({ name = "sap-dungeon-exit", limit = 1 })[1]
    check("player dungeon: exit near start", exit ~= nil)
    if exit then
      p.opened = exit
      local frame = p.gui.relative["sap_dungeon_frame"]
      if frame then remote.call("sap-core", "test_click", p.index, frame.go) end
    end
    check("player dungeon: came back up", p.surface.name == "nauvis", p.surface.name)
    local e = storage.pt_entrance
    check("player dungeon: returned near the entrance", e and e.valid
          and math.abs(p.position.x - e.position.x) + math.abs(p.position.y - e.position.y) < 20)
  end

  -- Древний узел: окно выбора концовки -------------------------------------------------
  steps[1200] = function()
    local p = player()
    remote.call("sap-core", "test_set_story_victory", false)
    local surface = p.surface
    local nexus = surface.create_entity({
      name = "sap-ancient-nexus", force = p.force,
      position = surface.find_non_colliding_position("sap-ancient-nexus", { p.position.x + 8, p.position.y }, 30, 1),
    })
    p.opened = nexus
    local frame = p.gui.relative["sap_story_frame"]
    check("player story: empty nexus asks for the cores", frame ~= nil and frame.restore ~= nil
          and not frame.restore.enabled and type(frame.label.caption) == "table"
          and frame.label.caption[1] == "sap-story.need-cores")
    for _, entry in pairs(prototypes.mod_data["sap-ancient-cores"].data) do nexus.insert({ name = entry.item, count = 1 }) end
    p.opened = nil
    p.opened = nexus
    frame = p.gui.relative["sap_story_frame"]
    check("player story: nexus window with three endings", frame ~= nil and frame.restore ~= nil
          and frame.inherit ~= nil and frame.seal ~= nil)
    if frame then remote.call("sap-core", "test_click", p.index, frame.restore) end
    check("player story: ending chosen from the window", remote.call("sap-core", "story_ending", p.force.name) == "restore")
    frame = p.gui.relative["sap_story_frame"]
    check("player story: go home / stay buttons", frame ~= nil and frame["return"] ~= nil and frame.stay ~= nil)
    if frame then remote.call("sap-core", "test_click", p.index, frame.stay) end
    check("player story: stayed", remote.call("sap-core", "story_stage", p.force.name) == "recharge")
    remote.call("sap-core", "test_story_recharge", p.force.name)
    p.opened = nil
    p.opened = nexus
    frame = p.gui.relative["sap_story_frame"]
    check("player story: chosen ending disabled, others enabled", frame ~= nil and not frame.restore.enabled
          and frame.seal.enabled and frame.unity == nil)
  end

  local function achieved(name) return remote.call("sap-core", "achievement_unlocked", player().index, name) end

  -- Достижения подземелья: вход, Смотритель без урона.
  steps[1220] = function()
    local p = player()
    check("player achievement: first dungeon", achieved("sap-first-dungeon"))
    check("player achievement: ending (awakening)", achieved("sap-ending-restore"))
    p.character.health = p.character.max_health
    remote.call("sap-core", "dungeon_enter", p.index, storage.pt_entrance)
    local rec = remote.call("sap-core", "dungeon_record", "nauvis")
    if rec.boss and rec.boss.valid then rec.boss.die() end
  end

  steps[1295] = function()
    check("player achievement: Warden slayer", achieved("sap-warden-slayer"))
    check("player achievement: flawless", achieved("sap-flawless"))
  end

  -- Смерть в подземелье (последней: дальше персонажа нет).
  steps[1300] = function()
    local p = player()
    local entrance = storage.pt_entrance
    if entrance and entrance.valid then remote.call("sap-core", "dungeon_enter", p.index, entrance) end
    if p.character then p.character.die() end
  end

  steps[1320] = function()
    local p = player()
    local entries = {}
    for _, k in pairs(remote.call("sap-diary", "entries", p.force.name)) do entries[k] = true end
    check("player diary: death in a dungeon", entries["dungeon-death"] == true)
  end

  -- Все ядра и все концовки (после смерти персонаж не нужен).
  steps[1330] = function()
    local p = player()
    for planet in pairs(prototypes.mod_data["sap-ancient-cores"].data) do
      remote.call("sap-core", "test_core_taken", p.force.name, planet)
    end
    check("player achievement: all cores", achieved("sap-all-cores"))
    local force = p.force.name
    -- Пробуждение уже выбрано и «остаться»; дальше Наследие, Печать, Единство.
    for _, ending in pairs({ "inherit", "seal", "unity" }) do
      remote.call("sap-core", "test_story_recharge", force)
      remote.call("sap-core", "story_choose", force, ending)
      if ending ~= "unity" then remote.call("sap-core", "story_decide", force, "stay") end
    end
    check("player achievement: unity", achieved("sap-ending-unity"))
    check("player achievement: all endings", achieved("sap-all-endings"))
  end

  steps[1360] = function() finish() end
end

return player_tests
