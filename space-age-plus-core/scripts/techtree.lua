-- Скрытое дерево технологий — runtime (docs: Технологии).
--
-- Дешифратор: игрок кладёт в него карту данных и колбы и нажимает «Расшифровать».
--   Тратится по 10 колб каждого отмеченного в окне вида. Из скрытых технологий категории
--   карты, которые можно исследовать этими колбами, предлагаются три. Качество карты даёт
--   «улучшенные» варианты (технология запоминается с качеством карты — для бонусов I3).
--   «Выбрать» открывает технологию в дереве, её исследуют в обычной лаборатории. «Обновить» —
--   новый список за колбы, каждое следующее обновление дороже. После выбора карта может
--   уцелеть (шанс по качеству). Неопознанная карта — технологии любой категории.
-- ЛЛК: только колбы, шанс 10-20% (настройка) +5% за каждую неудачу подряд, выбор из двух,
--   обычное качество. Неудача даёт обрывок данных. Хардкор «Только дешифратор» отключает ЛЛК.
-- Обе машины работают несколько секунд и тратят электричество: окно, задания, анимация —
--   scripts/decipher_machines.lua.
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
local machines = require("scripts.decipher_machines")

local DECIPHERER = "sap-decipherer"
local LOGIC_LAB = "sap-logic-lab"
local WRECK = "sap-data-wreck"
local STARTING_WRECK = "sap-starting-wreck"
local CARD_PREFIX = "sap-data-card-"

local PACKS_PER_USE = 10
local OPTIONS_DECIPHER = 3
local OPTIONS_LLK = 2
local REFRESH_STEP = 5 -- обновление списка: 5, 10, 15 … колб каждого вида
local LLK_PITY = 0.05 -- ЛЛК: +5% к шансу за каждую неудачу подряд
local SCRAP = "sap-data-scrap"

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
--- excluded — виды, снятые игроком в окне машины.
local function available_packs(inventory, excluded)
  local packs = {}
  for _, stack in pairs(inventory.get_contents()) do
    if is_science_pack(stack.name) and not (excluded and excluded[stack.name])
        and count_all(inventory, stack.name) >= PACKS_PER_USE then
      packs[stack.name] = true
    end
  end
  return packs
end

local function consume_packs(inventory, packs, amount)
  for pack in pairs(packs) do
    local left = amount or PACKS_PER_USE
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
      local category = string.sub(stack.name, #CARD_PREFIX + 1)
      -- Неопознанная карта (из обрывков данных ЛЛК): любая категория, кроме инопланетной.
      if category == "unknown" then category = nil end
      return { name = stack.name, quality = quality, category = category }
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

-- Работа машин -------------------------------------------------------------------
-- Каждая расшифровка идёт в три шага, общих для дешифратора, ЛЛК и автоматического дешифратора:
--   plan     — что машина сделает сейчас и что потратит (без изменений; по нему строится окно);
--   begin    — забрать колбы, карту или данные из ящика (машина начала работу);
--   complete — результат: варианты технологий, сообщение или расшифрованные данные.
-- Дешифратор и ЛЛК между begin и complete работают несколько секунд и тратят электричество
-- (scripts/decipher_machines.lua), автоматический дешифратор делает всё за один цикл.

--- Что сделает дешифратор. Возвращает план { type, card, packs, count } или { message }.
local function plan_decipher(force, entity, excluded)
  local inventory = inventory_of(entity)
  -- Зашифрованные инопланетные данные и фрагменты древних расшифровываются первыми, без колб.
  if count_all(inventory, "sap-alien-data") > 0 then return { type = "alien", packs = {} } end
  if count_all(inventory, "sap-ancient-fragment") > 0 then return { type = "fragment", packs = {} } end
  local card = find_card(inventory)
  if not card then return { message = { "sap-techtree.no-card" } } end
  local packs = available_packs(inventory, excluded)
  if next(packs) == nil then return { message = { "sap-techtree.no-packs", PACKS_PER_USE }, card = card } end
  local count = #candidates(force, card.category, packs)
  if count == 0 then return { message = { "sap-techtree.nothing-to-decipher" }, card = card, packs = packs } end
  return { type = "decipher", card = card, packs = packs, count = count }
end

local function llk_disabled()
  return sap_settings.get("sap-hardcore-decipher-only")
end

--- Шанс ЛЛК с защитой от невезения: каждая неудача подряд прибавляет LLK_PITY.
local function llk_chance(misses)
  return math.min(1, settings.global["sap-llk-chance"].value / 100 + (misses or 0) * LLK_PITY)
end

--- Что сделает ЛЛК.
local function plan_llk(force, entity, excluded)
  if llk_disabled() then return { message = { "sap-techtree.llk-disabled" } } end
  local packs = available_packs(inventory_of(entity), excluded)
  if next(packs) == nil then return { message = { "sap-techtree.no-packs", PACKS_PER_USE } } end
  if #candidates(force, nil, packs) == 0 then return { message = { "sap-techtree.nothing-to-decipher" }, packs = packs } end
  return { type = "llk", packs = packs }
end

--- Кладёт предмет в машину, а если места нет — рядом на землю.
local function give_back(entity, stack)
  if not (stack and entity and entity.valid) then return end
  local inserted = inventory_of(entity).insert(stack)
  if inserted < (stack.count or 1) then
    entity.surface.spill_item_stack({ position = entity.position,
      stack = { name = stack.name, count = (stack.count or 1) - inserted, quality = stack.quality },
      enable_looted = true, force = entity.force, allow_belts = false })
  end
end

local function card_stack(card)
  return card and { name = card.name, count = 1, quality = card.quality }
end

--- Начинает работу по плану: забирает из ящика всё, что она тратит. Возвращает задание.
local function begin(entity, plan, packs_amount)
  local inventory = inventory_of(entity)
  local job = { type = plan.type, packs = plan.packs, card = plan.card }
  if plan.type == "alien" then
    inventory.remove({ name = "sap-alien-data", count = 1 })
  elseif plan.type == "fragment" then
    inventory.remove({ name = "sap-ancient-fragment", count = 1 })
  else
    consume_packs(inventory, plan.packs, packs_amount)
    if plan.type == "decipher" then remove_card(inventory, plan.card) end
  end
  return job
end

--- Результат работы. roll — для тестов (ЛЛК). Возвращает { message, pending, success }.
local function complete(force, entity, job, record, roll)
  if job.type == "alien" then
    give_back(entity, { name = "sap-alien-data-decrypted", count = 1 })
    diary.add(force, "first-decryption")
    diary.add(force, "alien-data-after")
    return { message = { "sap-techtree.alien-decrypted" }, decrypted = true }
  elseif job.type == "fragment" then
    if ancients.read_fragment(force) then
      return { message = { "sap-techtree.fragment-read", ancients.read_count(force), ancients.FRAGMENTS }, decrypted = true }
    end
    give_back(entity, { name = "sap-alien-data-decrypted", count = 1 })
    return { message = { "sap-techtree.fragment-known" }, decrypted = true }
  elseif job.type == "llk" then
    local misses = record and record.misses or 0
    if (roll or math.random()) >= llk_chance(misses) then
      if record then record.misses = misses + 1 end
      give_back(entity, { name = SCRAP, count = 1 })
      return { message = { "sap-techtree.llk-failed" } }
    end
    if record then record.misses = 0 end
    local list = categories()
    local names = pick(candidates(force, list[math.random(1, #list)], job.packs), OPTIONS_LLK)
    if #names == 0 then names = pick(candidates(force, nil, job.packs), OPTIONS_LLK) end
    if #names == 0 then return { message = { "sap-techtree.nothing-to-decipher" } } end
    local options = {}
    for i, name in ipairs(names) do options[i] = { tech = name, quality = "normal" } end
    return { pending = { options = options, packs = job.packs } }
  end
  -- decipher и refresh: карта уже в машине (в задании), колбы потрачены.
  local options = roll_options(force, job.card, job.packs)
  if #options == 0 then
    give_back(entity, card_stack(job.card))
    return { message = { "sap-techtree.nothing-to-decipher" } }
  end
  return { pending = { card = job.card, packs = job.packs, options = options, refreshes = job.refreshes or 0 } }
end

--- Применяет выбор варианта: открывает технологию, решает судьбу карты (уцелевшая
--- возвращается в машину). Возвращает список сообщений.
local function apply_choice(force, pending, index, entity)
  local option = pending.options[index]
  if not option then return {} end
  local messages = {}
  local was_unlocked = unlocked_for(force)[option.tech] ~= nil
  unlock(force, option.tech, option.quality)
  local info = catalog()[option.tech]
  diary.on_tech_unlocked(force, option.tech, option.quality, info and info.category, was_unlocked)
  force.print({ "sap-techtree.unlocked", prototypes.technology[option.tech].localised_name,
                { "quality-name." .. option.quality } })
  if pending.card then
    local survive = QUALITY[pending.card.quality] and QUALITY[pending.card.quality].survive or 0
    if math.random() >= survive then
      messages[#messages + 1] = { "sap-techtree.card-used" }
    else
      give_back(entity, card_stack(pending.card))
      messages[#messages + 1] = { "sap-techtree.card-survived" }
    end
  end
  return messages
end

--- Цена обновления списка: с каждым обновлением дороже (REFRESH_STEP, 2×, 3× … колб каждого вида).
local function refresh_cost(pending)
  return REFRESH_STEP * ((pending.refreshes or 0) + 1)
end

--- Хватает ли колб на обновление (виды — те же, что потратила расшифровка).
local function can_refresh(entity, pending)
  local inventory = inventory_of(entity)
  local cost = refresh_cost(pending)
  for pack in pairs(pending.packs or {}) do
    if count_all(inventory, pack) < cost then return false end
  end
  return pending.card ~= nil
end

--- Сколько обрывков данных нужно на неопознанную карту (из рецепта).
local function scrap_per_card()
  local recipe = prototypes.recipe["sap-data-card-unknown"]
  for _, ingredient in pairs(recipe and recipe.ingredients or {}) do
    if ingredient.name == SCRAP then return ingredient.amount end
  end
  return 0
end

techtree.core = {
  PACKS_PER_USE = PACKS_PER_USE, LLK_PITY = LLK_PITY, SCRAP = SCRAP, scrap_per_card = scrap_per_card,
  enabled = enabled, state = state, inventory_of = inventory_of, count_all = count_all,
  is_science_pack = is_science_pack, plan_decipher = plan_decipher, plan_llk = plan_llk,
  llk_chance = llk_chance, llk_disabled = llk_disabled, begin = begin, complete = complete,
  apply_choice = apply_choice, give_back = give_back, card_stack = card_stack,
  refresh_cost = refresh_cost, can_refresh = can_refresh, consume_packs = consume_packs,
}
machines.bind(techtree.core)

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
  local autos = auto_state()
  if autos[entity.unit_number] then return autos[entity.unit_number] end
  local power = entity.surface.create_entity({ name = AUTO_POWER, position = entity.position, force = entity.force })
  if power then power.destructible = false end
  local record = { entity = entity, power = power, rule = "quality", status = { "sap-techtree.auto-idle" } }
  autos[entity.unit_number] = record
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
  local plan = plan_decipher(force, entity, nil)
  if not plan.type then
    record.status = plan.message or { "sap-techtree.auto-idle" }
    return false
  end
  local result = complete(force, entity, begin(entity, plan), nil)
  power.energy = power.energy - AUTO_ENERGY
  if result.pending then
    local pending = result.pending
    local index = techtree.pick_by_rule(force, pending.options, record.rule)
    local option = pending.options[index]
    apply_choice(force, pending, index, entity)
    record.status = { "sap-techtree.auto-unlocked", prototypes.technology[option.tech].localised_name,
                      { "quality-name." .. option.quality } }
    diary.add(force, "auto-decipherer")
    return true
  end
  record.status = result.message or { "sap-techtree.auto-idle" }
  return result.decrypted == true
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
  machines.on_built(entity)
end

function techtree.on_removed(event)
  machines.on_removed(event)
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
    machines.on_gui_opened(player, entity)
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
  machines.on_gui_click(player, element)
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
  machines.on_configuration_changed()
  if not enabled() then return end
  sync_all()
end

--- Для тестов: дешифратор/ЛЛК без окна и без ожидания. Возвращает имена предложенных
--- технологий (или nil и ключ сообщения) и сразу выбирает вариант choice, если он задан.
function techtree.test_run(force, entity, choice, llk_roll)
  local record = machines.record(entity)
  local plan = entity.name == LOGIC_LAB and plan_llk(force, entity, nil) or plan_decipher(force, entity, nil)
  if not plan.type then return nil, plan.message and plan.message[1] end
  local result = complete(force, entity, begin(entity, plan), record, llk_roll)
  if not result.pending then return nil, result.message and result.message[1] end
  local names = {}
  for i, option in ipairs(result.pending.options) do names[i] = option.tech .. ":" .. option.quality end
  if choice then apply_choice(force, result.pending, choice, entity) end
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

--- Числа механики дешифратора и ЛЛК для справочника в Informatron: всё берётся из констант,
--- прототипов и настроек, чтобы подсказки не расходились с балансом.
function techtree.handbook()
  local quality = {}
  for _, q in ipairs({ "normal", "uncommon", "rare", "epic", "legendary" }) do
    if QUALITY[q] and prototypes.quality[q] then
      quality[#quality + 1] = { quality = q, improved = math.min(QUALITY[q].improved, OPTIONS_DECIPHER),
                                survive = QUALITY[q].survive }
    end
  end
  return {
    enabled = enabled() and true or false,
    packs = PACKS_PER_USE, options_decipher = OPTIONS_DECIPHER, options_llk = OPTIONS_LLK,
    refresh_step = REFRESH_STEP, refresh_seconds = machines.REFRESH_SECONDS,
    llk_disabled = llk_disabled() and true or false,
    llk_base = settings.global["sap-llk-chance"].value / 100, llk_pity = LLK_PITY,
    scrap = SCRAP, scrap_per_card = scrap_per_card(),
    decipherer = machines.spec(DECIPHERER), llk = machines.spec(LOGIC_LAB),
    auto_seconds = techtree.AUTO_INTERVAL / 60, auto_energy = AUTO_ENERGY,
    quality = quality,
  }
end

return techtree
