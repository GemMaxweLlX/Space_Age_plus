-- Скрытое дерево технологий — runtime (docs: Технологии).
--
-- Дешифратор: игрок кладёт в него карту данных и колбы и нажимает «Расшифровать».
--   Тратится по 10 колб каждого вида. Из скрытых технологий категории карты, которые можно
--   исследовать этими колбами, предлагаются три. Качество карты даёт «улучшенные» варианты
--   (технология запоминается с качеством карты — для бонусов I3). «Выбрать» открывает
--   технологию в дереве, её исследуют в обычной лаборатории. «Обновить» — новый список,
--   но карта может сломаться. После выбора карта может уцелеть (шанс по качеству).
-- ЛЛК: только колбы, шанс 10-20% (настройка), выбор из двух, обычное качество.
--   Хардкор «Только дешифратор» отключает ЛЛК.
-- Автоматический дешифратор: манипуляторы кладут карты и колбы, раз в цикл машина сама
--   расшифровывает карту и выбирает технологию по правилу из окна (лучшее качество, самая
--   дешёвая, самая дорогая, случайная). Тратит электричество; «Обновить» не использует.
-- Обломки с картами появляются на планетах при генерации карты. Стартовый обломок рядом
--   с точкой высадки на Наувисе открывает «Военную промышленность 1».

local sap_settings = require("sap_settings")

local techtree = {}

local quality_bonus = require("scripts.quality_bonus")
local diary = require("scripts.diary")
local dungeon = require("scripts.dungeon")
local ancients = require("scripts.ancients")

local DECIPHERER = "sap-decipherer"
local LOGIC_LAB = "sap-logic-lab"
local WRECK = "sap-data-wreck"
local STARTING_WRECK = "sap-starting-wreck"
local CARD_PREFIX = "sap-data-card-"

local PACKS_PER_USE = 10
local OPTIONS_DECIPHER = 3
local OPTIONS_LLK = 2
local REFRESH_BREAK_CHANCE = 0.25

local QUALITY = {
  normal = { improved = 0, survive = 0.10 },
  uncommon = { improved = 1, survive = 0.20 },
  rare = { improved = 2, survive = 0.35 },
  epic = { improved = 3, survive = 0.50 },
  legendary = { improved = 3, survive = 0.75 },
}

local WRECK_CHANCE_NAUVIS = 1 / 30
local WRECK_CHANCE_OTHER = 1 / 60

local VAULT = "sap-alien-vault"
local VAULT_CHANCE = 1 / 80
local VAULT_DISTANCE = 200
local GUARDIANS = 2
local FRAME_RELATIVE = "sap_techtree_relative"
local FRAME_CHOICE = "sap_techtree_choice"

local AUTO = "sap-auto-decipherer"
local AUTO_POWER = "sap-auto-decipherer-power"
techtree.AUTO_POWER = AUTO_POWER
local FRAME_AUTO = "sap_techtree_auto"
techtree.AUTO_INTERVAL = 600 -- цикл автоматического дешифратора, тиков
local AUTO_ENERGY = 5000000 -- Дж на одну расшифровку (5 МДж: 500 кВт за цикл)
local AUTO_RULES = { "quality", "cheapest", "expensive", "random" }

-- Данные ------------------------------------------------------------------------

local function enabled()
  return sap_settings.get("sap-techtree-enabled")
end

-- mod-data .data отдаёт копию таблицы при каждом обращении — читаем один раз.
local catalog_cache
local function catalog()
  if not catalog_cache then
    local proto = prototypes.mod_data["sap-tech-catalog"]
    catalog_cache = proto and proto.data or {}
  end
  return catalog_cache
end

--- Категории карт для обломков и ЛЛК. «Инопланетные» — только из хранилищ древней расы.
local function categories()
  local proto = prototypes.mod_data["sap-tech-categories"]
  local list = {}
  for _, c in pairs(proto and proto.data.list or {}) do
    if c ~= "alien" then list[#list + 1] = c end
  end
  return list
end

local function state()
  storage.techtree = storage.techtree or {}
  local s = storage.techtree
  s.unlocked = s.unlocked or {} -- [force_index][tech] = quality
  s.pending = s.pending or {} -- [player_index] = выбор в открытом окне
  s.starting_wreck = s.starting_wreck or false
  return s
end

local function unlocked_for(force)
  local s = state()
  s.unlocked[force.index] = s.unlocked[force.index] or {}
  return s.unlocked[force.index]
end

--- Скрывает технологии каталога, которые команда ещё не открыла (нужно для старых сохранений).
--- Каждую технологию скрывает один раз: если потом её включил скрипт другого мода (награда,
--- сюжет, высадка на планету), повторная синхронизация при обновлении модов её не выключает.
local function sync_force(force)
  if not enabled() then return end
  local s = state()
  s.hidden = s.hidden or {} -- [force_index][tech] = true: уже скрыта этим модом
  s.hidden[force.index] = s.hidden[force.index] or {}
  local hidden = s.hidden[force.index]
  local unlocked = unlocked_for(force)
  for name in pairs(catalog()) do
    local tech = force.technologies[name]
    if tech and not tech.researched then
      if unlocked[name] ~= nil then
        tech.enabled = true
      elseif not hidden[name] then
        tech.enabled = false
      end
      tech.visible_when_disabled = false
      hidden[name] = true
    end
  end
  quality_bonus.sync_force(force, unlocked)
end

local QUALITY_RANK = { normal = 1, uncommon = 2, rare = 3, epic = 4, legendary = 5 }

local function unlock(force, name, quality)
  quality = quality or "normal"
  local unlocked = unlocked_for(force)
  if (QUALITY_RANK[quality] or 1) >= (QUALITY_RANK[unlocked[name]] or 0) then
    unlocked[name] = quality
  end
  local tech = force.technologies[name]
  if tech then
    tech.enabled = true
  end
  -- Открыта редкая версия → открыты и необычная (обычная — сама технология).
  quality_bonus.unlock_variants(force, name, unlocked[name])
end

-- Кандидаты ---------------------------------------------------------------------

local function inventory_of(entity)
  return entity.get_inventory(defines.inventory.chest)
end

--- Сколько предметов с таким именем во всех качествах.
local function count_all(inventory, name)
  local total = 0
  for _, stack in pairs(inventory.get_contents()) do
    if stack.name == name then total = total + stack.count end
  end
  return total
end

-- Колбы — всё, что принимают лаборатории. (В 2.1 колбы — обычные предметы, не "tool".)
local science_packs
local function is_science_pack(name)
  if not science_packs then
    science_packs = {}
    for _, lab in pairs(prototypes.get_entity_filtered({ { filter = "type", type = "lab" } })) do
      for _, input in pairs(lab.lab_inputs or {}) do science_packs[input] = true end
    end
  end
  return science_packs[name] == true
end

--- Виды колб в инвентаре, которых хватает на одно использование (любого качества).
local function available_packs(inventory)
  local packs = {}
  for _, stack in pairs(inventory.get_contents()) do
    if is_science_pack(stack.name) and count_all(inventory, stack.name) >= PACKS_PER_USE then
      packs[stack.name] = true
    end
  end
  return packs
end

local function consume_packs(inventory, packs)
  for pack in pairs(packs) do
    local left = PACKS_PER_USE
    for _, stack in pairs(inventory.get_contents()) do
      if left <= 0 then break end
      if stack.name == pack then
        left = left - inventory.remove({ name = pack, count = math.min(left, stack.count), quality = stack.quality })
      end
    end
  end
end

local function find_card(inventory)
  for _, stack in pairs(inventory.get_contents()) do
    if string.sub(stack.name, 1, #CARD_PREFIX) == CARD_PREFIX then
      local quality = stack.quality
      if type(quality) ~= "string" then quality = quality and quality.name or "normal" end
      return { name = stack.name, quality = quality, category = string.sub(stack.name, #CARD_PREFIX + 1) }
    end
  end
  return nil
end

local function remove_card(inventory, card)
  inventory.remove({ name = card.name, count = 1, quality = card.quality })
end

local function prerequisites_open(tech)
  for _, pre in pairs(tech.prerequisites) do
    if not (pre.researched or pre.enabled) then return false end
  end
  return true
end

--- Скрытые технологии команды, подходящие под категорию и набор колб.
local function candidates(force, category, packs)
  local list = {}
  for name, info in pairs(catalog()) do
    local tech = force.technologies[name]
    if tech and not tech.enabled and not tech.researched
        and (category == nil and info.category ~= "alien" or info.category == category) then
      local ok = #info.packs > 0
      for _, pack in pairs(info.packs) do
        if not packs[pack] then ok = false break end
      end
      if ok and prerequisites_open(tech) then list[#list + 1] = name end
    end
  end
  table.sort(list)
  return list
end

local function pick(list, count)
  local result, pool = {}, { table.unpack(list) }
  for _ = 1, math.min(count, #pool) do
    local i = math.random(1, #pool)
    result[#result + 1] = table.remove(pool, i)
  end
  return result
end

local function roll_options(force, card, packs)
  local names = pick(candidates(force, card.category, packs), OPTIONS_DECIPHER)
  local improved = QUALITY[card.quality] and QUALITY[card.quality].improved or 0
  local options = {}
  for i, name in ipairs(names) do
    options[i] = { tech = name, quality = i <= improved and card.quality or "normal" }
  end
  return options
end

-- Окна --------------------------------------------------------------------------

local function close_choice(player)
  local frame = player.gui.screen[FRAME_CHOICE]
  if frame then frame.destroy() end
  state().pending[player.index] = nil
end

local function show_choice(player, pending)
  local screen = player.gui.screen
  if screen[FRAME_CHOICE] then screen[FRAME_CHOICE].destroy() end
  local frame = screen.add({ type = "frame", name = FRAME_CHOICE, direction = "vertical",
                             caption = { "sap-techtree.choice-title" } })
  frame.auto_center = true
  local row = frame.add({ type = "flow", direction = "horizontal" })
  for i, option in ipairs(pending.options) do
    local card = row.add({ type = "frame", direction = "vertical", style = "inside_shallow_frame_with_padding" })
    card.add({ type = "sprite", sprite = "technology/" .. option.tech })
    card.add({ type = "label", caption = prototypes.technology[option.tech].localised_name })
    card.add({ type = "label", caption = { "sap-techtree.quality",
      { "quality-name." .. option.quality } } })
    card.add({ type = "button", caption = { "sap-techtree.choose" },
               tags = { sap_action = "choose", index = i } })
  end
  local buttons = frame.add({ type = "flow", direction = "horizontal" })
  if pending.can_refresh then
    buttons.add({ type = "button", caption = { "sap-techtree.refresh" }, tags = { sap_action = "refresh" } })
  end
  buttons.add({ type = "button", caption = { "sap-techtree.cancel" }, tags = { sap_action = "cancel" } })
end

local function ensure_relative(player)
  if player.gui.relative[FRAME_RELATIVE] then return end
  local frame = player.gui.relative.add({
    type = "frame", name = FRAME_RELATIVE, direction = "vertical",
    caption = { "sap-techtree.panel-title" },
    anchor = { gui = defines.relative_gui_type.container_gui,
               position = defines.relative_gui_position.right,
               names = { DECIPHERER, LOGIC_LAB } },
  })
  frame.add({ type = "label", name = "hint", caption = { "sap-techtree.panel-hint" } })
  frame.add({ type = "button", name = "run", caption = { "sap-techtree.run" }, tags = { sap_action = "run" } })
end

-- Действия ----------------------------------------------------------------------

-- Логика без окна: возвращает { message = LocalisedString } и/или { pending = выбор }.
-- Окна (run_decipherer, run_logic_lab) только показывают результат игроку.

local function decipher_step(force, entity)
  local inventory = inventory_of(entity)
  -- Зашифрованные инопланетные данные расшифровываются первыми, по одной за нажатие.
  if count_all(inventory, "sap-alien-data") > 0 then
    inventory.remove({ name = "sap-alien-data", count = 1 })
    inventory.insert({ name = "sap-alien-data-decrypted", count = 1 })
    diary.add(force, "first-decryption")
    diary.add(force, "alien-data-after")
    return { message = { "sap-techtree.alien-decrypted" }, decrypted = true }
  end
  -- Фрагменты записей древних — тоже первыми: следующая запись по порядку.
  if count_all(inventory, "sap-ancient-fragment") > 0 then
    inventory.remove({ name = "sap-ancient-fragment", count = 1 })
    if ancients.read_fragment(force) then
      return { message = { "sap-techtree.fragment-read", ancients.read_count(force), ancients.FRAGMENTS }, decrypted = true }
    end
    inventory.insert({ name = "sap-alien-data-decrypted", count = 1 })
    return { message = { "sap-techtree.fragment-known" }, decrypted = true }
  end
  local card = find_card(inventory)
  if not card then return { message = { "sap-techtree.no-card" } } end
  local packs = available_packs(inventory)
  if next(packs) == nil then return { message = { "sap-techtree.no-packs", PACKS_PER_USE } } end
  local options = roll_options(force, card, packs)
  if #options == 0 then return { message = { "sap-techtree.nothing-to-decipher" } } end
  consume_packs(inventory, packs)
  return { pending = { entity = entity, card = card, packs = packs, options = options, can_refresh = true } }
end

local function logic_lab_step(force, entity, roll)
  if sap_settings.get("sap-hardcore-decipher-only") then return { message = { "sap-techtree.llk-disabled" } } end
  local inventory = inventory_of(entity)
  local packs = available_packs(inventory)
  if next(packs) == nil then return { message = { "sap-techtree.no-packs", PACKS_PER_USE } } end
  consume_packs(inventory, packs)
  local chance = settings.global["sap-llk-chance"].value / 100
  if (roll or math.random()) >= chance then return { message = { "sap-techtree.llk-failed" } } end
  local list = categories()
  local category = list[math.random(1, #list)]
  local names = pick(candidates(force, category, packs), OPTIONS_LLK)
  if #names == 0 then names = pick(candidates(force, nil, packs), OPTIONS_LLK) end
  if #names == 0 then return { message = { "sap-techtree.nothing-to-decipher" } } end
  local options = {}
  for i, name in ipairs(names) do options[i] = { tech = name, quality = "normal" } end
  return { pending = { entity = entity, options = options, can_refresh = false } }
end

local function show_result(player, result)
  if result.message then player.print(result.message) end
  if result.pending then
    state().pending[player.index] = result.pending
    show_choice(player, result.pending)
  end
end

local function run_decipherer(player, entity)
  show_result(player, decipher_step(player.force, entity))
end

local function run_logic_lab(player, entity)
  show_result(player, logic_lab_step(player.force, entity))
end

--- Применяет выбор варианта: открывает технологию, решает судьбу карты.
--- Возвращает список сообщений.
local function apply_choice(force, pending, index)
  local option = pending.options[index]
  if not option then return {} end
  local messages = {}
  local was_unlocked = unlocked_for(force)[option.tech] ~= nil
  unlock(force, option.tech, option.quality)
  local info = catalog()[option.tech]
  diary.on_tech_unlocked(force, option.tech, option.quality, info and info.category, was_unlocked)
  force.print({ "sap-techtree.unlocked", prototypes.technology[option.tech].localised_name,
                { "quality-name." .. option.quality } })
  if pending.card and pending.entity and pending.entity.valid then
    local survive = QUALITY[pending.card.quality] and QUALITY[pending.card.quality].survive or 0
    if math.random() >= survive then
      remove_card(inventory_of(pending.entity), pending.card)
      messages[#messages + 1] = { "sap-techtree.card-used" }
    else
      messages[#messages + 1] = { "sap-techtree.card-survived" }
    end
  end
  return messages
end

local function choose(player, index)
  local pending = state().pending[player.index]
  if not pending then return end
  for _, message in pairs(apply_choice(player.force, pending, index)) do player.print(message) end
  close_choice(player)
end

local function refresh(player)
  local pending = state().pending[player.index]
  if not (pending and pending.card and pending.entity and pending.entity.valid) then
    close_choice(player)
    return
  end
  if math.random() < REFRESH_BREAK_CHANCE then
    remove_card(inventory_of(pending.entity), pending.card)
    player.print({ "sap-techtree.card-broken" })
    close_choice(player)
    return
  end
  local options = roll_options(player.force, pending.card, pending.packs)
  if #options == 0 then
    close_choice(player)
    return
  end
  pending.options = options
  show_choice(player, pending)
end

-- Автоматический дешифратор ------------------------------------------------------

local function auto_state()
  local s = state()
  s.auto = s.auto or {}
  return s.auto
end

--- Сколько стоит исследование технологии (единицы × виды колб) — для правил выбора.
local function research_cost(force, name)
  local tech = force.technologies[name]
  if not tech then return 0 end
  local ok, count = pcall(function() return tech.research_unit_count end)
  return (ok and count or 1) * math.max(1, #tech.research_unit_ingredients)
end

--- Индекс варианта по правилу.
function techtree.pick_by_rule(force, options, rule)
  if rule == "random" then return math.random(1, #options) end
  local best, best_key
  for i, option in ipairs(options) do
    local cost = research_cost(force, option.tech)
    local key
    if rule == "expensive" then
      key = -cost
    elseif rule == "cheapest" then
      key = cost
    else -- quality: сначала лучшее качество, при равном — дешевле
      key = -(QUALITY_RANK[option.quality] or 1) * 1e12 + cost
    end
    if not best_key or key < best_key then best, best_key = i, key end
  end
  return best
end

local function auto_register(entity)
  local machines = auto_state()
  if machines[entity.unit_number] then return machines[entity.unit_number] end
  local power = entity.surface.create_entity({ name = AUTO_POWER, position = entity.position, force = entity.force })
  if power then power.destructible = false end
  local record = { entity = entity, power = power, rule = "quality", status = { "sap-techtree.auto-idle" } }
  machines[entity.unit_number] = record
  return record
end

local function auto_status_caption(record)
  local p = record.power
  local buffered = p and p.valid and p.energy or 0
  return { "", record.status, "\n", { "sap-techtree.auto-energy", math.floor(buffered / 1000000 * 10) / 10,
                                       AUTO_ENERGY / 1000000 } }
end

local function auto_refresh_panel(player, record)
  local frame = player.gui.relative[FRAME_AUTO]
  if not (frame and record) then return end
  frame.status.caption = auto_status_caption(record)
  for i, rule in ipairs(AUTO_RULES) do
    if rule == record.rule then frame.rule.selected_index = i end
  end
end

local function ensure_auto_panel(player)
  if player.gui.relative[FRAME_AUTO] then return end
  local frame = player.gui.relative.add({
    type = "frame", name = FRAME_AUTO, direction = "vertical",
    caption = { "sap-techtree.auto-title" },
    anchor = { gui = defines.relative_gui_type.container_gui,
               position = defines.relative_gui_position.right, names = { AUTO } },
  })
  local hint = frame.add({ type = "label", caption = { "sap-techtree.auto-hint", PACKS_PER_USE } })
  hint.style.single_line = false
  hint.style.maximal_width = 260
  frame.add({ type = "label", caption = { "sap-techtree.auto-rule" } })
  local items = {}
  for i, rule in ipairs(AUTO_RULES) do items[i] = { "sap-techtree.auto-rule-" .. rule } end
  frame.add({ type = "drop-down", name = "rule", items = items, selected_index = 1, tags = { sap_action = "auto-rule" } })
  local status = frame.add({ type = "label", name = "status" })
  status.style.single_line = false
  status.style.maximal_width = 260
end

--- Один цикл одной машины. Возвращает true, если что-то расшифровано.
function techtree.auto_step(record)
  local entity = record.entity
  local power = record.power
  if not (power and power.valid) then
    record.power = nil
    power = entity.surface.create_entity({ name = AUTO_POWER, position = entity.position, force = entity.force })
    record.power = power
    if not power then return false end
  end
  if power.energy < AUTO_ENERGY then
    record.status = { "sap-techtree.auto-no-power" }
    return false
  end
  local force = entity.force
  local result = decipher_step(force, entity)
  if result.pending then
    local pending = result.pending
    local index = techtree.pick_by_rule(force, pending.options, record.rule)
    local option = pending.options[index]
    apply_choice(force, pending, index)
    power.energy = power.energy - AUTO_ENERGY
    record.status = { "sap-techtree.auto-unlocked", prototypes.technology[option.tech].localised_name,
                      { "quality-name." .. option.quality } }
    diary.add(force, "auto-decipherer")
    return true
  end
  if result.decrypted then
    power.energy = power.energy - AUTO_ENERGY
    record.status = result.message
    return true
  end
  record.status = result.message or { "sap-techtree.auto-idle" }
  return false
end

function techtree.on_auto_tick()
  if not enabled() then return end
  for id, record in pairs(auto_state()) do
    if record.entity and record.entity.valid then
      techtree.auto_step(record)
    else
      if record.power and record.power.valid then record.power.destroy() end
      auto_state()[id] = nil
    end
  end
  for _, player in pairs(game.connected_players) do
    local opened = player.opened
    if opened and player.opened_gui_type == defines.gui_type.entity and opened.valid and opened.name == AUTO then
      auto_refresh_panel(player, auto_state()[opened.unit_number])
    end
  end
end

function techtree.on_built(entity)
  if entity.name == AUTO then auto_register(entity) end
end

function techtree.on_removed(event)
  local entity = event.entity
  if not (entity and entity.valid and entity.name == AUTO) then return end
  local record = auto_state()[entity.unit_number]
  if record and record.power and record.power.valid then record.power.destroy() end
  auto_state()[entity.unit_number] = nil
end

--- Вставка настроек (Shift+ПКМ → Shift+ЛКМ) переносит правило.
function techtree.on_entity_settings_pasted(event)
  local source, destination = event.source, event.destination
  if not (source.valid and destination.valid and source.name == AUTO and destination.name == AUTO) then return end
  local from = auto_state()[source.unit_number]
  local to = auto_state()[destination.unit_number] or auto_register(destination)
  if from then to.rule = from.rule end
end

function techtree.on_gui_selection_state_changed(event)
  local element = event.element
  if not (element and element.valid and element.tags and element.tags.sap_action == "auto-rule") then return end
  local player = game.get_player(event.player_index)
  local entity = player and player.opened
  if not (entity and player.opened_gui_type == defines.gui_type.entity and entity.valid and entity.name == AUTO) then return end
  local record = auto_state()[entity.unit_number] or auto_register(entity)
  record.rule = AUTO_RULES[element.selected_index] or "quality"
end

--- Для тестов: машина и её запись.
function techtree.auto_record(entity)
  return auto_state()[entity.unit_number] or auto_register(entity)
end

-- События -----------------------------------------------------------------------

function techtree.on_gui_opened(event)
  if not enabled() then return end
  local entity = event.entity
  if not (entity and entity.valid) then return end
  local player = game.get_player(event.player_index)
  if not player then return end
  if entity.name == AUTO then
    ensure_auto_panel(player)
    auto_refresh_panel(player, auto_state()[entity.unit_number] or auto_register(entity))
  elseif entity.name == DECIPHERER or entity.name == LOGIC_LAB then
    ensure_relative(player)
    local frame = player.gui.relative[FRAME_RELATIVE]
    frame.run.caption = entity.name == DECIPHERER and { "sap-techtree.run" } or { "sap-techtree.run-llk" }
    frame.hint.caption = entity.name == DECIPHERER and { "sap-techtree.panel-hint" }
      or { "sap-techtree.panel-hint-llk", settings.global["sap-llk-chance"].value }
  elseif entity.name == WRECK then
    local s = state()
    s.opened_wrecks = s.opened_wrecks or {}
    if not s.opened_wrecks[entity.unit_number] then
      s.opened_wrecks[entity.unit_number] = true
      diary.on_wreck_opened(player, entity)
    end
  elseif entity.name == VAULT then
    diary.add(player.force, "first-dungeon")
    if count_all(entity.get_inventory(defines.inventory.chest), "sap-alien-data") > 0 then
      diary.add(player.force, "alien-data-before")
    end
  elseif entity.name == STARTING_WRECK then
    local s = state()
    if not s.starting_wreck then
      s.starting_wreck = true
      unlock(player.force, "military", "normal")
      player.force.print({ "sap-techtree.starting-wreck" })
    end
  end
end

function techtree.on_gui_click(event)
  local element = event.element
  if not (element and element.valid and element.tags and element.tags.sap_action) then return end
  local player = game.get_player(event.player_index)
  if not player then return end
  local action = element.tags.sap_action
  if action == "run" then
    local entity = player.opened
    if not (entity and entity.object_name == "LuaEntity" and entity.valid) then return end
    if entity.name == DECIPHERER then
      run_decipherer(player, entity)
    elseif entity.name == LOGIC_LAB then
      run_logic_lab(player, entity)
    end
  elseif action == "choose" then
    choose(player, element.tags.index)
  elseif action == "refresh" then
    refresh(player)
  elseif action == "cancel" then
    close_choice(player)
  end
end

function techtree.on_chunk_generated(event)
  if not enabled() then return end
  local surface = event.surface
  if not (surface and surface.valid and surface.planet) then return end
  do
    local a = event.area
    local cx, cy = (a.left_top.x + a.right_bottom.x) / 2, (a.left_top.y + a.right_bottom.y) / 2
    local d = math.sqrt(cx * cx + cy * cy)
    if d > VAULT_DISTANCE and math.random() < VAULT_CHANCE then techtree.queue_vault(surface, { x = cx, y = cy }, d) end
  end
  local chance = surface.name == "nauvis" and WRECK_CHANCE_NAUVIS or WRECK_CHANCE_OTHER
  if math.random() >= chance then return end
  local area = event.area
  local center = { x = (area.left_top.x + area.right_bottom.x) / 2, y = (area.left_top.y + area.right_bottom.y) / 2 }
  local position = surface.find_non_colliding_position(WRECK, center, 16, 1)
  if not position then return end
  local wreck = surface.create_entity({ name = WRECK, position = position, force = "neutral" })
  if not wreck then return end
  -- Дальше от центра — выше шанс качественной карты.
  local distance = math.sqrt(center.x ^ 2 + center.y ^ 2)
  local roll = math.random() + math.min(distance / 4000, 0.5)
  local quality = roll > 1.45 and "legendary" or roll > 1.3 and "epic" or roll > 1.1 and "rare"
    or roll > 0.85 and "uncommon" or "normal"
  local list = categories()
  local category = list[math.random(1, #list)]
  wreck.get_inventory(defines.inventory.chest).insert({ name = CARD_PREFIX .. category, count = 1, quality = quality })
end

-- Хранилища древней расы ----------------------------------------------------------


function techtree.queue_vault(surface, center, distance)
  local s = state()
  s.vault_queue = s.vault_queue or {}
  s.vault_queue[#s.vault_queue + 1] = { surface = surface.name, position = center, distance = distance }
end

local function build_vault(item)
  local surface = game.get_surface(item.surface)
  if not surface then return end
  local position = surface.find_non_colliding_position(VAULT, item.position, 48, 2)
  if not position then return end
  local vault = surface.create_entity({ name = VAULT, position = position, force = "neutral" })
  if not vault then return end
  dungeon.place_entrance(surface, { position.x + 6, position.y })
  local roll = math.random() + math.min(item.distance / 3000, 0.6)
  local quality = roll > 1.45 and "legendary" or roll > 1.3 and "epic" or roll > 1.1 and "rare"
    or roll > 0.85 and "uncommon" or "normal"
  local inventory = vault.get_inventory(defines.inventory.chest)
  inventory.insert({ name = CARD_PREFIX .. "alien", count = 1, quality = quality })
  inventory.insert({ name = "sap-alien-data", count = 1 })
  inventory.insert({ name = "sap-ancient-fragment", count = 1 })
  for i = 1, GUARDIANS do
    local angle = i * math.pi
    local near = { position.x + math.cos(angle) * 10, position.y + math.sin(angle) * 10 }
    local gpos = surface.find_non_colliding_position("sap-alien-guardian", near, 10, 1)
    if gpos then surface.create_entity({ name = "sap-alien-guardian", position = gpos, force = "enemy" }) end
  end
end

function techtree.on_tick()
  local s = state()
  if not s.vault_queue or #s.vault_queue == 0 then return end
  local queue = s.vault_queue
  s.vault_queue = {}
  for _, item in pairs(queue) do build_vault(item) end
end

local function place_starting_wreck()
  local s = state()
  if s.starting_wreck_placed then return end
  local surface = game.get_surface("nauvis")
  if not surface then return end
  local position = surface.find_non_colliding_position(STARTING_WRECK, { 12, -8 }, 32, 1)
  if not position then return end
  surface.create_entity({ name = STARTING_WRECK, position = position, force = "neutral" })
  s.starting_wreck_placed = true
end

local function sync_all()
  for _, force in pairs(game.forces) do sync_force(force) end
end

function techtree.on_init()
  state()
  if not enabled() then return end
  sync_all()
  place_starting_wreck()
end

function techtree.on_configuration_changed()
  state()
  for _, surface in pairs(game.surfaces) do
    for _, entity in pairs(surface.find_entities_filtered({ name = AUTO })) do auto_register(entity) end
  end
  if not enabled() then return end
  sync_all()
end

--- Для тестов: дешифратор/ЛЛК без окна. Возвращает имена предложенных технологий
--- (или nil и ключ сообщения) и сразу выбирает вариант choice, если он задан.
function techtree.test_run(force, entity, choice, llk_roll)
  local result = entity.name == LOGIC_LAB and logic_lab_step(force, entity, llk_roll) or decipher_step(force, entity)
  if not result.pending then return nil, result.message and result.message[1] end
  local names = {}
  for i, option in ipairs(result.pending.options) do names[i] = option.tech .. ":" .. option.quality end
  if choice then apply_choice(force, result.pending, choice) end
  return names
end

--- Для тестов и скриптов других модулей: открыть технологию как через дешифратор.
function techtree.unlock(force, name, quality)
  unlock(force, name, quality)
end

--- Для тестов: синхронизировать скрытое дерево команды, как при обновлении модов.
function techtree.sync_force_now(force)
  sync_force(force)
end

function techtree.on_force_created(event)
  sync_force(event.force)
end

return techtree
