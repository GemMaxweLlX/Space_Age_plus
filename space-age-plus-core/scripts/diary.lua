-- Личный дневник героя (docs: Дневник).
--
-- Дневник — страница мода Informatron (зависимость ядра); клавиша J открывает её.
-- В начале игры — окно выбора происхождения (голос дневника и своя линия).
-- Записи общие для команды: каждая появляется один раз, когда случается её событие.
-- Тексты — locale [sap-diary-title] / [sap-diary-text], ключи — как в docs/design/05-diary.md.
-- Модули планет добавляют записи через remote.call("sap-diary", "add", force_name, key).

local notify = require("scripts.notify")

local diary = {}

diary.TICK_INTERVAL = 5 * 60 * 60

-- Происхождение героя (выбор при первом открытии): у ключевых записей (VOICED) свой текст
-- для каждого происхождения — "<ключ>-<происхождение>"; у «Свободного человека» и остальных
-- записей — общий текст "<ключ>". Факты одни и те же, отличается голос.
local BACKGROUNDS = { corporate = "bg-corporate", pirate = "bg-pirate", explorer = "bg-explorer", free = "bg-free" }
local BACKGROUND_ORDER = { "corporate", "pirate", "explorer", "free" }
local LEGACY_BACKGROUNDS = { loner = "free", history = "pirate" } -- три старых варианта
-- Первое посещение каждой планеты — своя запись (в голосе происхождения).
local PLANET_VISITS = {}
for _, planet in pairs({ "vulcanus", "fulgora", "gleba", "aquilo", "solaris", "echaris", "aquara", "nivar" }) do PLANET_VISITS[planet] = "visit-" .. planet end

local VOICED = {
  ["first-visit"] = true, ["first-platform"] = true, ["first-rocket"] = true, ["first-delivery"] = true,
  ["sat-first"] = true, ["scout-solaris"] = true, ["scout-echaris"] = true, ["scout-aquara"] = true,
  ["scout-nivar"] = true, ["kill-biter-1"] = true, ["death-biters"] = true, ["survived"] = true,
  ["tech-alien"] = true, ["first-decryption"] = true, ["first-dungeon"] = true, ["dungeon-door"] = true,
  ["dungeon-warden"] = true, ["dungeon-death"] = true, ["story-dungeon"] = true, ["story-pattern"] = true,
  ["story-nexus"] = true, ["story-stay"] = true, ["story-return"] = true, ["story-ending-restore"] = true,
  ["story-ending-inherit"] = true, ["story-ending-seal"] = true, ["story-ending-unity"] = true,
  ["journal-own"] = true, ["away-from-home"] = true, ["auto-decipherer"] = true,
  ["visit-vulcanus"] = true, ["visit-fulgora"] = true, ["visit-gleba"] = true, ["visit-aquilo"] = true,
  ["visit-solaris"] = true, ["visit-echaris"] = true, ["visit-aquara"] = true, ["visit-nivar"] = true,
  ["origin-1"] = true, ["origin-2"] = true, ["origin-3"] = true, ["origin-4"] = true,
}

-- Своя линия происхождения: 4 записи на вехах сюжета (после записи-повода).
-- Корпорат — письма компании, Пират — следы старой команды, Исследователь — гипотезы,
-- Свободный человек — почему улетел.
local ORIGIN_AFTER = {
  ["first-visit"] = "origin-1", ["ancient-1"] = "origin-2", ["story-nexus"] = "origin-3",
  ["story-ending-restore"] = "origin-4", ["story-ending-inherit"] = "origin-4", ["story-ending-seal"] = "origin-4",
  ["story-ending-unity"] = "origin-4", ["story-return"] = "origin-4",
}
local COMPANIES = { "Ironveil Industries", "Kessel Corp", "Aether Dynamics", "Redstone Collective", "Novum Frontier",
                    "Cascade Systems" }
local JOURNALS = { "aether", "cascade", "ironveil", "kessel", "loner", "novum", "redstone" }
local AWAY_TICKS = 2 * 60 * 60 * 60

-- Убийства: имя существа → { ключ, порог } (несколько порогов — несколько записей).
local KILLS = {
  ["sap-scorch"] = { { "kill-scorch-1", 1 }, { "kill-scorch-10", 10 } },
  ["sap-magmar"] = { { "kill-magmar", 1 } },
  ["sap-molten"] = { { "kill-molten", 1 } },
  ["sap-sentinel"] = { { "kill-sentinel", 1 } },
  ["sap-ripple"] = { { "kill-ripple", 1 } },
  ["sap-surf"] = { { "kill-surf", 1 } },
  ["sap-abyss"] = { { "kill-abyss", 1 } },
  ["sap-blizzard"] = { { "kill-blizzard", 1 } },
  ["sap-ice-guardian"] = { { "kill-guardian", 1 } },
  ["sap-frost"] = { { "kill-frost", 1 } },
  ["sap-bottomless"] = { { "kill-bottomless", 1 } },
}
local BITER_KILLS = { { "kill-biter-1", 1 }, { "kill-biter-10", 10 }, { "kill-biter-50", 50 } }

local SCOUT_ENTRY = { solaris = "scout-solaris", echaris = "scout-echaris", aquara = "scout-aquara", nivar = "scout-nivar" }

local function state()
  storage.diary = storage.diary or {}
  local s = storage.diary
  s.forces = s.forces or {}
  s.players = s.players or {}
  return s
end

local function force_state(force)
  local s = state()
  s.forces[force.index] = s.forces[force.index] or { entries = {}, seen = {}, kills = {}, built = 0, flags = {} }
  return s.forces[force.index]
end

-- Память героя: история прохождения команды для биографии (scripts/guide.lua).
local CLOSE_CALL_COOLDOWN = 600 -- «чуть не погиб» считается не чаще раза в 10 секунд на игрока

local function memory_of(force)
  local fs = force_state(force)
  fs.memory = fs.memory or { planets = {}, counts = {} }
  return fs.memory
end

--- Увеличить счётчик памяти команды.
function diary.remember(force, key, amount)
  if not (force and force.valid) then return end
  local counts = memory_of(force).counts
  counts[key] = (counts[key] or 0) + (amount or 1)
end

--- Память команды: { planets = { [planet] = { tick, player } }, counts, kills, built, seen }.
function diary.memory(force)
  local fs = force_state(force)
  local m = memory_of(force)
  local kills = 0
  for _, n in pairs(fs.kills) do kills = kills + n end
  return { planets = m.planets, counts = m.counts, kills = kills, built = fs.built, seen = fs.seen }
end

local function player_state(player)
  local s = state()
  s.players[player.index] = s.players[player.index] or {}
  local ps = s.players[player.index]
  if ps.background and LEGACY_BACKGROUNDS[ps.background] then ps.background = LEGACY_BACKGROUNDS[ps.background] end
  return ps
end

--- Происхождение игрока (nil — ещё не выбрано).
function diary.background_of(player)
  return player_state(player).background
end

--- Ключ текста записи для происхождения игрока.
function diary.text_key(key, background)
  if VOICED[key] and background and background ~= "free" and BACKGROUNDS[background] then
    return key .. "-" .. background
  end
  return key
end

local IMPORTANT_ENTRIES = { "story-", "ancient-", "origin-", "event-", "visit-", "dungeon-archive" }
local BURST_TICKS = 120
local DIARY_COLOR = { r = 0.8, g = 0.7, b = 1 }

--- Итог пачки записей: «и ещё N записей» (вызывается периодически из control.lua).
function diary.on_burst_tick()
  for _, player in pairs(game.connected_players) do
    local ps = state().players[player.index]
    local burst = ps and ps.burst
    if burst and game.tick - burst.tick >= BURST_TICKS then
      if burst.count > 0 then
        player.print({ "sap-diary.more-entries", burst.count, { "sap-diary-title." .. burst.last } }, { color = DIARY_COLOR })
      end
      ps.burst = nil
    end
  end
end

--- Добавляет запись команде (один раз на ключ). params — подстановки для текста.
function diary.add(force, key, params)
  if not (force and force.valid) then return end
  local fs = force_state(force)
  if fs.seen[key] then return end
  fs.seen[key] = true
  table.insert(fs.entries, { key = key, tick = game.tick, params = params })
  -- Сообщение в чат: важные записи (сюжет, древние, события) — уровень «важное», прочие — «всё».
  -- Если записи идут пачкой (за 2 секунды), вместо каждой — одно итоговое сообщение.
  -- Открытую страницу Informatron обновит сам (informatron_page_content_update).
  local level = notify.MINOR
  for _, prefix in pairs(IMPORTANT_ENTRIES) do
    if string.sub(key, 1, #prefix) == prefix then level = notify.IMPORTANT end
  end
  for _, player in pairs(force.players) do
    if notify.allows(player, level) then
      local ps = player_state(player)
      if ps.burst and game.tick - ps.burst.tick < BURST_TICKS then
        ps.burst.count, ps.burst.last = ps.burst.count + 1, key
      else
        ps.burst = { tick = game.tick, count = 0 }
        player.print({ "sap-diary.new-entry", { "sap-diary-title." .. key } }, { color = DIARY_COLOR })
      end
    end
  end
  if ORIGIN_AFTER[key] then diary.add(force, ORIGIN_AFTER[key]) end
  if key == "origin-4" then notify.force(force, { "sap-guide.bio-ready" }, notify.IMPORTANT) end
end

-- Окно ----------------------------------------------------------------------------

local INFORMATRON = "informatron"   -- мод Informatron (зависимость ядра)
local INFORMATRON_ROOT = "informatron" -- имя его окна в player.gui.screen
local PAGE = "sap-diary"               -- страница дневника в Informatron = имя remote-интерфейса
local CONTENT_NAME = "sap_diary_content"

local function add_entry(list, key, params, tick, width, background)
  local frame = list.add({ type = "frame", direction = "vertical", style = "inside_shallow_frame_with_padding" })
  frame.style.horizontally_stretchable = true
  local title = frame.add({ type = "label", caption = { "sap-diary-title." .. key } })
  title.style.font = "default-bold"
  if tick then
    title.caption = { "", { "sap-diary-title." .. key }, string.format("  [%d:%02d]", math.floor(tick / 216000), math.floor(tick / 3600) % 60) }
  end
  local text_key = { "sap-diary-text." .. diary.text_key(key, background) }
  for _, p in pairs(params or {}) do text_key[#text_key + 1] = p end
  local text = frame.add({ type = "label", caption = text_key })
  text.style.single_line = false
  text.style.maximal_width = width
end

--- Заполняет контейнер: выбор происхождения или записи (новые сверху).
local function fill(player, container, width)
  container.clear()
  local ps = player_state(player)
  local entries = force_state(player.force).entries
  ps.shown = { count = #entries, background = ps.background }
  if not ps.background then
    local label = container.add({ type = "label", caption = { "sap-diary.choose-background" } })
    label.style.single_line = false
    label.style.maximal_width = width
    local row = container.add({ type = "flow", direction = "horizontal" })
    for _, id in ipairs(BACKGROUND_ORDER) do
      row.add({ type = "button", caption = { "sap-diary.background-" .. id }, tooltip = { "sap-diary.background-" .. id .. "-tooltip" },
                tags = { sap_action = "diary-background", id = id } })
    end
    return
  end
  for i = #entries, 1, -1 do
    local e = entries[i]
    add_entry(container, e.key, e.params, e.tick, width, ps.background)
  end
  add_entry(container, BACKGROUNDS[ps.background], nil, nil, width)
end

-- Страница в Informatron (remote-интерфейс "sap-diary", см. control.lua). Окно Informatron
-- шириной 940: под текст остаётся ~840.
local INFORMATRON_WIDTH = 840

function diary.informatron_menu()
  return {}
end

function diary.informatron_page_content(data)
  if data.page_name ~= PAGE then return end
  local player = game.get_player(data.player_index)
  if not player then return end
  local flow = data.element.add({ type = "flow", name = CONTENT_NAME, direction = "vertical" })
  fill(player, flow, INFORMATRON_WIDTH)
end

--- Informatron вызывает раз в секунду, пока страница открыта: перерисовать, если появились записи.
function diary.informatron_page_content_update(data)
  if data.page_name ~= PAGE then return end
  local player = game.get_player(data.player_index)
  local flow = data.element and data.element.valid and data.element[CONTENT_NAME]
  if not (player and flow) then return end
  local ps = player_state(player)
  local shown = ps.shown or {}
  if shown.count ~= #force_state(player.force).entries or shown.background ~= ps.background then
    fill(player, flow, INFORMATRON_WIDTH)
  end
end

--- Клавиша J: открыть/закрыть страницу дневника в Informatron.
function diary.toggle(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  local root = player.gui.screen[INFORMATRON_ROOT]
  if root and root.valid then
    root.destroy()
  elseif remote.interfaces[INFORMATRON] then
    remote.call(INFORMATRON, "informatron_open_to_page", { player_index = player.index, interface = PAGE, page_name = PAGE })
  end
end

-- Выбор происхождения в начале игры ------------------------------------------------------
-- Окно «Кто вы?» появляется само, как только игрок в игре (после вступительного ролика),
-- если происхождение ещё не выбрано. Тот же выбор есть и на странице дневника.

local ORIGIN_FRAME = "sap_origin_frame"

function diary.show_origin_choice(player)
  if not (player and player.valid and player.connected) or player_state(player).background then return end
  if player.controller_type == defines.controllers.cutscene then return end -- покажем после ролика
  if player.gui.screen[ORIGIN_FRAME] then return end
  local frame = player.gui.screen.add({ type = "frame", name = ORIGIN_FRAME, direction = "vertical",
                                        caption = { "sap-diary.origin-title" } })
  frame.auto_center = true
  local label = frame.add({ type = "label", caption = { "sap-diary.choose-background" } })
  label.style.single_line = false
  label.style.maximal_width = 520
  local row = frame.add({ type = "flow", direction = "vertical" })
  for _, id in ipairs(BACKGROUND_ORDER) do
    local line = row.add({ type = "flow", direction = "horizontal" })
    line.style.vertical_align = "center"
    local button = line.add({ type = "button", caption = { "sap-diary.background-" .. id },
                              tags = { sap_action = "diary-background", id = id } })
    button.style.minimal_width = 180
    line.add({ type = "label", caption = { "sap-diary.background-" .. id .. "-tooltip" } })
  end
end

function diary.on_player_ready(event)
  diary.show_origin_choice(game.get_player(event.player_index))
end

function diary.on_gui_click(event)
  local element = event.element
  if not (element and element.valid and element.tags and element.tags.sap_action == "diary-background") then return end
  local player = game.get_player(event.player_index)
  if not player then return end
  player_state(player).background = element.tags.id
  -- Выбрано в любом месте — окно начала игры больше не нужно.
  local frame = player.gui.screen[ORIGIN_FRAME]
  local from_frame = false
  local e = element
  while e do
    if e.name == ORIGIN_FRAME then from_frame = true break end
    e = e.parent
  end
  if frame then
    frame.destroy()
    player.print({ "sap-diary.origin-chosen", { "sap-diary.background-" .. element.tags.id } }, { color = DIARY_COLOR })
  end
  if from_frame then return end
  -- Кнопка лежит в контейнере дневника на странице Informatron.
  local container = element.parent
  while container and container.name ~= CONTENT_NAME do container = container.parent end
  if container then
    fill(player, container, INFORMATRON_WIDTH)
  end
end

-- События --------------------------------------------------------------------------

function diary.on_entity_died(event)
  local entity, cause = event.entity, event.cause
  local force = event.force or (cause and cause.valid and cause.force)
  if not (entity and entity.valid and force and force.valid) or force.name == "enemy" or force.name == "neutral" then return end
  local name = entity.name
  if string.sub(name, 1, 12) == "sap-captive-" or name == "captive-biter-spawner" then
    diary.add(entity.force, "capture-starved")
    return
  end
  if entity.surface.platform and event.cause and event.cause.valid and event.cause.type == "asteroid" then
    diary.add(entity.force, "asteroid-hit")
    return
  end
  if entity.force.name ~= "enemy" or (entity.type ~= "unit" and entity.type ~= "spider-unit") then return end
  local rules = KILLS[name]
  local counter = name
  if not rules and (string.find(name, "biter") or string.find(name, "spitter")) then
    rules, counter = BITER_KILLS, "biter"
  end
  if not rules then return end
  local fs = force_state(force)
  fs.kills[counter] = (fs.kills[counter] or 0) + 1
  for _, rule in pairs(rules) do
    if fs.kills[counter] >= rule[2] then diary.add(force, rule[1]) end
  end
end

function diary.on_built(event)
  local entity = event.entity
  if not (entity and entity.valid) then return end
  local force, surface, name = entity.force, entity.surface.name, entity.name
  local fs = force_state(force)
  fs.built = fs.built + 1
  if fs.built >= 1000 then diary.add(force, "buildings-1000") end
  if name == "pumpjack" or name == "sap-pumpjack-mk2" then
    local resource = entity.surface.find_entities_filtered({ type = "resource", position = entity.position, radius = 1, limit = 1 })[1]
    if resource and resource.name == "sulfuric-acid-geyser" then
      diary.add(force, "res-acid")
      diary.add(force, "build-acid-pumpjack")
    elseif resource then
      diary.add(force, "res-oil")
      diary.add(force, "build-pumpjack")
    end
    if name == "sap-pumpjack-mk2" then diary.add(force, "build-pumpjack-mk2") end
  elseif name == "offshore-pump" and surface == "vulcanus" then
    diary.add(force, "res-lava")
  elseif name == "offshore-pump" and surface == "solaris" then
    diary.add(force, "build-solaris-offshore")
  elseif name == "sap-heavy-duty-pump" and surface == "solaris" then
    diary.add(force, "res-solaris-lava")
    diary.add(force, "build-heavy-pump")
  elseif name == "sap-deep-drill" or name == "sap-deep-drill-mk2" then
    diary.add(force, "build-deep-drill")
  elseif name == "sap-underwater-drill" then
    diary.add(force, "build-underwater-drill")
  elseif entity.type == "locomotive" then
    diary.add(force, "first-train")
  elseif entity.type == "reactor" then
    diary.add(force, "first-reactor")
  end
end

function diary.on_player_crafted_item(event)
  local player = game.get_player(event.player_index)
  if player and event.item_stack.valid_for_read and event.item_stack.name == "construction-robot" then
    diary.add(player.force, "first-robot")
  end
end

function diary.on_player_mined_item(event)
  local player = game.get_player(event.player_index)
  local name = event.item_stack and event.item_stack.name
  if not player then return end
  if name == "sap-cryolite" then diary.add(player.force, "res-cryolite") end
  if name == "sap-nivalite" then diary.add(player.force, "res-nivalite") end
end

function diary.on_rocket_launched(event)
  if event.rocket_silo and event.rocket_silo.valid then diary.add(event.rocket_silo.force, "first-rocket") end
end

function diary.on_player_changed_surface(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  local surface = player.surface
  if surface.planet and not string.find(surface.name, "^sap%-dungeon") then
    local planets = memory_of(player.force).planets
    local planet = surface.planet.name
    if not planets[planet] then planets[planet] = { tick = game.tick, player = player.name } end
  end
  if surface.platform then
    diary.add(player.force, "first-platform")
  elseif surface.planet and surface.name ~= "nauvis" and surface.name ~= "nivar-caves" then
    diary.add(player.force, "first-visit")
    local visit = PLANET_VISITS[surface.planet.name]
    if visit then diary.add(player.force, visit) end
  end
  if surface.name == "nauvis" then player_state(player).last_nauvis = game.tick end
end

function diary.on_player_died(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  diary.remember(player.force, "deaths")
  local surface = player.surface.name
  if surface == "solaris" then
    diary.add(player.force, "death-solaris")
  elseif surface == "nivar" or surface == "nivar-caves" then
    diary.add(player.force, "death-nivar")
  elseif event.cause and event.cause.valid and event.cause.type == "unit" then
    diary.add(player.force, "death-biters")
  end
end

function diary.on_entity_damaged(event)
  local entity = event.entity
  if not (entity and entity.valid and entity.type == "character") then return end
  if event.final_health > 0 and event.final_health < entity.max_health * 0.1 then
    diary.add(entity.force, "survived")
    local player = entity.player
    if player then
      local ps = player_state(player)
      if not ps.close_call or game.tick - ps.close_call > CLOSE_CALL_COOLDOWN then
        ps.close_call = game.tick
        diary.remember(entity.force, "close_calls")
      end
    end
  end
end

--- Обломок с картами открыт игроком.
function diary.on_wreck_opened(player, wreck)
  local surface = wreck.surface.name
  local inventory = wreck.get_inventory(defines.inventory.chest)
  local has_cryo_card = false
  for _, stack in pairs(inventory and inventory.get_contents() or {}) do
    if stack.name == "sap-data-card-cryotech" then has_cryo_card = true end
  end
  if surface == "nauvis" and has_cryo_card then
    diary.add(player.force, "find-cold-blueprints")
  elseif surface == "solaris" then
    diary.add(player.force, "find-solaris-wreck")
  elseif surface == "echaris" and wreck.name == "sap-center-suppression" then
    diary.add(player.force, "find-echaris-military")
  end
  local fs = force_state(player.force)
  fs.flags.wrecks = (fs.flags.wrecks or 0) + 1
  -- Бортовые журналы других экспедиций.
  local journal = JOURNALS[(fs.flags.wrecks - 1) % #JOURNALS + 1]
  diary.add(player.force, "journal-" .. journal)
  if fs.flags.wrecks == 5 then diary.add(player.force, "journal-own") end
  if fs.flags.wrecks == 9 then diary.add(player.force, "journal-last") end
end

--- Дешифратор открыл технологию.
function diary.on_tech_unlocked(force, tech_name, quality, category, was_unlocked)
  if not was_unlocked then diary.remember(force, "technologies") end
  if was_unlocked then diary.add(force, "tech-duplicate") end
  if quality ~= "normal" then diary.add(force, "quality-" .. quality) end
  if string.find(tech_name, "%-2$") or string.find(tech_name, "mk2") then
    diary.add(force, "tech-mk2", { COMPANIES[math.random(1, #COMPANIES)] })
  end
  if tech_name == "construction-robotics" or tech_name == "logistic-robotics" then diary.add(force, "tech-roboport") end
  if category == "military" or category == "sap-military" then diary.add(force, "tech-military") end
  if category == "cryotech" then diary.add(force, "tech-other-planet") end
  if category == "alien" then diary.add(force, "tech-alien") end
end

--- Запуски спутников (scripts/exploration.lua).
function diary.on_satellite(force, kind, planet, launches)
  if kind == "mk1" then
    diary.add(force, "sat-first")
    if launches >= 5 then diary.add(force, "sat-five-lost") end
  elseif kind == "mk1-found" then
    diary.add(force, "sat-weak-signal")
  elseif kind == "mk1-nothing" then
    diary.add(force, "sat-nothing")
  elseif kind == "mk2-ready" then
    diary.add(force, "sat-mk2-ready")
  elseif kind == "scouted" and SCOUT_ENTRY[planet] then
    diary.add(force, SCOUT_ENTRY[planet])
  end
end

--- Первая межпланетная доставка: капсула с грузом с платформы села на планету.
function diary.on_cargo_pod_finished_descending(event)
  local pod = event.cargo_pod
  if event.player_index or not (pod and pod.valid) then return end
  local origin = pod.cargo_pod_origin
  if origin and origin.valid and origin.surface.platform and pod.surface.planet then
    diary.add(origin.force, "first-delivery")
  end
end

local AUTONOMOUS_MACHINES = 30
local DEADLOCK_MACHINES = 10
local DEADLOCK_SHARE = 0.8

--- Раз в 5 минут: база на автомате, дедлок производства, первый пойманный улей Наувиса.
local function check_base(force)
  local working, starving, total = 0, 0, 0
  for _, surface in pairs(game.surfaces) do
    if not surface.platform then
      for _, machine in pairs(surface.find_entities_filtered({ type = "assembling-machine", force = force, limit = 500 })) do
        total = total + 1
        local status = machine.status
        if status == defines.entity_status.working then
          working = working + 1
        elseif status == defines.entity_status.item_ingredient_shortage or status == defines.entity_status.no_ingredients then
          starving = starving + 1
        end
      end
      if force_state(force).seen["capture-nauvis"] == nil and surface.name == "nauvis"
          and surface.count_entities_filtered({ name = "captive-biter-spawner", force = force, limit = 1 }) > 0 then
        diary.add(force, "capture-nauvis")
      end
    end
  end
  if working >= AUTONOMOUS_MACHINES then diary.add(force, "base-autonomous") end
  if total >= DEADLOCK_MACHINES and starving >= total * DEADLOCK_SHARE then diary.add(force, "deadlock") end
end

--- Для тестов: проверить базу команды сразу.
function diary.check_base_now(force)
  check_base(force)
end

function diary.on_tick()
  for _, force in pairs(game.forces) do
    if force.name ~= "enemy" and force.name ~= "neutral" and #force.players > 0 then check_base(force) end
  end
  for _, player in pairs(game.connected_players) do
    local ps = player_state(player)
    if player.surface.name == "nauvis" then
      ps.last_nauvis = game.tick
    elseif ps.last_nauvis and game.tick - ps.last_nauvis > AWAY_TICKS then
      diary.add(player.force, "away-from-home")
    end
  end
end

return diary
