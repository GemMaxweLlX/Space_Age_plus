-- Дешифратор и ЛЛК как машины: питание, работа во времени, окно, анимация.
--
-- Машина — ящик (в него кладут карты и колбы руками или манипуляторами) и невидимый
-- electric-energy-interface «<имя>-power» на той же клетке. «Расшифровать» забирает колбы и карту,
-- потом машина работает несколько секунд, пока набирает нужную энергию из сети: при нехватке
-- электричества работа замедляется, без него стоит. Готовый результат хранится в машине
-- (не у игрока): выбрать технологию может любой игрок команды, открыв машину.
--
-- Окно — боковая панель у окна ящика: состояние и питание, карта, колбы с галочками (какие виды
-- тратить), что будет потрачено, сколько подходящих технологий (или шанс ЛЛК), затем варианты.
-- Во время работы скрипт рисует полоску прогресса над машиной, свет, а у ЛЛК — анимацию лаборатории.
-- Сама логика расшифровки (план, запуск, результат) — в scripts/techtree.lua (techtree.core).

local machines = {}
local core -- techtree.core, задаётся через machines.bind

local PANEL = "sap_decipher_panel"
local OLD_FRAMES = { "sap_techtree_relative" } -- окна прошлых версий
local OLD_SCREEN = "sap_techtree_choice"
local TICK = 10
machines.TICK = TICK

local SPEC = {
  ["sap-decipherer"] = {
    kind = "decipherer", power = 300000, seconds = 10,
    bar_y = -1.35, bar_w = 0.9, light = { r = 0.75, g = 0.55, b = 1.0 }, light_scale = 1.2,
  },
  ["sap-logic-lab"] = {
    kind = "llk", power = 200000, seconds = 6, animation = "sap-logic-lab-working",
    bar_y = -1.25, bar_w = 1.5, light = { r = 0.5, g = 1.0, b = 0.8 }, light_scale = 1.6,
  },
}
local REFRESH_SECONDS = 5

function machines.bind(c) core = c end

function machines.is_machine(name) return SPEC[name] ~= nil end

--- Мощность (Вт) и длительность работы (с) машины — для справочника.
function machines.spec(name)
  local spec = SPEC[name]
  return spec and { power = spec.power, seconds = spec.seconds }
end
machines.REFRESH_SECONDS = REFRESH_SECONDS

-- Записи машин ------------------------------------------------------------------------

local function all()
  local s = core.state()
  s.machines = s.machines or {} -- [unit_number] = запись
  return s.machines
end

local function ensure_power(record)
  local entity = record.entity
  if record.power and record.power.valid then return record.power end
  local power = entity.surface.create_entity({ name = entity.name .. "-power", position = entity.position,
                                               force = entity.force })
  if power then power.destructible = false end
  record.power = power
  return power
end

--- Запись машины (создаётся при первом обращении, вместе с питанием).
function machines.record(entity)
  local list = all()
  local record = list[entity.unit_number]
  if not record then
    record = { entity = entity, excluded = {}, misses = 0 }
    list[entity.unit_number] = record
  end
  ensure_power(record)
  return record
end

local function destroy_renders(job)
  for _, object in pairs(job and job.renders or {}) do
    if object.valid then object.destroy() end
  end
  if job then job.renders = nil end
end

-- Отрисовка работы ----------------------------------------------------------------------

local function offset(entity, x, y) return { entity = entity, offset = { x, y } } end

local function draw_job(record)
  local e, spec = record.entity, SPEC[record.entity.name]
  local half, y = spec.bar_w / 2, spec.bar_y
  local r = {}
  r.bg = rendering.draw_rectangle({ color = { 0, 0, 0, 0.75 }, filled = true, surface = e.surface,
    left_top = offset(e, -half - 0.04, y - 0.04), right_bottom = offset(e, half + 0.04, y + 0.14) })
  r.fill = rendering.draw_rectangle({ color = { 0.3, 0.9, 0.4, 1 }, filled = true, surface = e.surface,
    left_top = offset(e, -half, y), right_bottom = offset(e, -half, y + 0.1) })
  r.light = rendering.draw_light({ sprite = "utility/light_small", target = e, surface = e.surface,
    color = spec.light, intensity = 0.6, scale = spec.light_scale })
  if spec.animation then
    r.anim = rendering.draw_animation({ animation = spec.animation, target = e, surface = e.surface,
                                        render_layer = "higher-object-under" })
  end
  return r
end

local function update_renders(record)
  local job, e = record.job, record.entity
  local r = job.renders
  if not r then return end
  local spec = SPEC[e.name]
  local half, y = spec.bar_w / 2, spec.bar_y
  local progress = math.min(1, job.done / job.total)
  if r.fill and r.fill.valid then
    r.fill.right_bottom = offset(e, -half + spec.bar_w * progress, y + 0.1)
    r.fill.color = job.starved and { 0.95, 0.6, 0.15, 1 } or { 0.3, 0.9, 0.4, 1 }
  end
  local working = not job.stopped
  -- Свет мигает: три ступени яркости по кругу.
  if r.light and r.light.valid then
    r.light.visible = working
    r.light.intensity = 0.35 + 0.2 * (math.floor(game.tick / TICK) % 3)
  end
  if r.anim and r.anim.valid then r.anim.visible = working end
end

-- Задания ---------------------------------------------------------------------------------

local function plan_for(record)
  local e = record.entity
  if SPEC[e.name].kind == "llk" then return core.plan_llk(e.force, e, record.excluded) end
  return core.plan_decipher(e.force, e, record.excluded)
end

local function start(record, job, seconds, player)
  local spec = SPEC[record.entity.name]
  job.total = spec.power * seconds
  job.done = 0
  job.player = player and player.index
  job.renders = draw_job(record)
  record.job = job
  record.status = nil
  core.state().active = core.state().active or {}
  core.state().active[record.entity.unit_number] = true
end

--- «Расшифровать» / «Запустить анализ».
function machines.run(record, player)
  if record.job or record.result then return end
  local plan = plan_for(record)
  if not plan.type then
    record.status = plan.message
    return
  end
  start(record, core.begin(record.entity, plan), SPEC[record.entity.name].seconds, player)
end

--- «Обновить»: новый список за колбы того же вида; каждое обновление дороже.
function machines.refresh(record, player)
  local pending = record.result
  if record.job or not pending or not core.can_refresh(record.entity, pending) then return end
  core.consume_packs(core.inventory_of(record.entity), pending.packs, core.refresh_cost(pending))
  record.result = nil
  start(record, { type = "refresh", card = pending.card, packs = pending.packs,
                  refreshes = (pending.refreshes or 0) + 1 }, REFRESH_SECONDS, player)
end

--- «Отмена»: карта возвращается в машину, потраченные колбы — нет.
function machines.cancel(record)
  local pending = record.result
  if not pending then return end
  core.give_back(record.entity, core.card_stack(pending.card))
  record.result = nil
  record.status = nil
end

function machines.choose(record, index, player)
  local pending = record.result
  if not (pending and pending.options[index]) then return end
  record.result = nil
  record.status = nil
  for _, message in pairs(core.apply_choice(record.entity.force, pending, index, record.entity)) do
    if player then player.print(message) end
  end
end

local function finish(record, roll)
  local job = record.job
  destroy_renders(job)
  record.job = nil
  local e = record.entity
  local result = core.complete(e.force, e, job, record, roll)
  if result.pending then
    record.result = result.pending
  else
    record.status = result.message
  end
  -- Игроку, который запустил машину и сейчас не смотрит в неё, — короткое сообщение с меткой на карте.
  local player = job.player and game.get_player(job.player)
  if player and player.connected and player.opened ~= e then
    local where = string.format("[gps=%s,%s,%s]", e.position.x, e.position.y, e.surface.name)
    player.print({ "sap-techtree.job-done", e.localised_name, where,
                   result.pending and { "sap-techtree.status-choose" } or result.message or "" })
  end
end

--- Один шаг работы машины: энергия из буфера → прогресс.
local function step(record)
  local job = record.job
  local power = ensure_power(record)
  local spec = SPEC[record.entity.name]
  local need = math.min(spec.power * TICK / 60, job.total - job.done)
  local took = power and math.min(power.energy, need) or 0
  if took > 0 then power.energy = power.energy - took end
  job.done = job.done + took
  job.starved = took < need * 0.99
  job.stopped = took <= 0
  if job.done >= job.total - 1 then
    finish(record)
  else
    update_renders(record)
  end
end

-- Окно --------------------------------------------------------------------------------------

local function rich_packs(packs, amount)
  local parts = {}
  for pack in pairs(packs) do parts[#parts + 1] = pack end
  table.sort(parts)
  local text = ""
  for _, pack in ipairs(parts) do text = text .. "[item=" .. pack .. "]×" .. amount .. " " end
  return text
end

local function card_text(card)
  return "[item=" .. card.name .. ",quality=" .. card.quality .. "]"
end

local function status_caption(record)
  local job = record.job
  if job then
    local percent = math.floor(job.done / job.total * 100)
    local key = job.type == "refresh" and "status-refreshing" or job.type == "llk" and "status-analysing"
      or "status-working"
    if job.stopped then return { "", { "sap-techtree." .. key, percent }, " — ", { "sap-techtree.status-no-power" } } end
    if job.starved then return { "", { "sap-techtree." .. key, percent }, " — ", { "sap-techtree.status-low-power" } } end
    return { "sap-techtree." .. key, percent }
  end
  if record.result then return { "sap-techtree.status-choose" } end
  return record.status or { "sap-techtree.status-idle" }
end

local function signature(record, plan)
  local parts = { record.job and record.job.type or "-", record.misses or 0, plan.type or plan.message[1],
                  plan.count or 0 }
  local inventory = core.inventory_of(record.entity)
  local contents = inventory.get_contents()
  local items = {}
  for _, stack in pairs(contents) do
    local q = stack.quality
    if type(q) ~= "string" then q = q and q.name or "normal" end
    items[#items + 1] = stack.name .. ":" .. q .. ":" .. stack.count
  end
  table.sort(items)
  parts[#parts + 1] = table.concat(items, ",")
  for pack in pairs(record.excluded) do parts[#parts + 1] = "x" .. pack end
  local r = record.result
  if r then
    parts[#parts + 1] = "r" .. (r.refreshes or 0)
    for _, o in pairs(r.options) do parts[#parts + 1] = o.tech .. o.quality end
    parts[#parts + 1] = tostring(core.can_refresh(record.entity, r))
  end
  return table.concat(parts, "|")
end

local function add_section(body, caption)
  body.add({ type = "line", direction = "horizontal" })
  local label = body.add({ type = "label", caption = caption })
  label.style.font = "default-bold"
end

local function build_body(body, record, plan)
  body.clear()
  local e = record.entity
  local spec = SPEC[e.name]
  local inventory = core.inventory_of(e)

  -- Карта (только дешифратор).
  if spec.kind == "decipherer" then
    add_section(body, { "sap-techtree.section-card" })
    local held = (record.result and record.result.card) or (record.job and record.job.card)
    if held then
      body.add({ type = "label", caption = { "", card_text(held), " ", { "sap-techtree.card-in-machine" } } })
    elseif plan.type == "alien" then
      body.add({ type = "label", caption = { "sap-techtree.first-special", "[item=sap-alien-data]" } })
    elseif plan.type == "fragment" then
      body.add({ type = "label", caption = { "sap-techtree.first-special", "[item=sap-ancient-fragment]" } })
    elseif plan.card then
      body.add({ type = "label", caption = { "", card_text(plan.card), " ",
        prototypes.item[plan.card.name].localised_name, " (", { "quality-name." .. plan.card.quality }, ")" } })
    else
      body.add({ type = "label", caption = { "sap-techtree.card-none" } })
    end
  end

  -- Колбы: галочка — тратить этот вид.
  add_section(body, { "sap-techtree.section-packs", core.PACKS_PER_USE })
  local seen, names = {}, {}
  for _, stack in pairs(inventory.get_contents()) do
    if core.is_science_pack(stack.name) and not seen[stack.name] then
      seen[stack.name] = true
      names[#names + 1] = stack.name
    end
  end
  table.sort(names, function(a, b) return (prototypes.item[a].order or a) < (prototypes.item[b].order or b) end)
  if #names == 0 then
    body.add({ type = "label", caption = { "sap-techtree.packs-none" } })
  else
    local grid = body.add({ type = "table", column_count = 3 })
    for _, name in ipairs(names) do
      local count = core.count_all(inventory, name)
      local box = grid.add({ type = "checkbox", state = not record.excluded[name],
        caption = "[item=" .. name .. "] " .. count,
        tooltip = count < core.PACKS_PER_USE and { "sap-techtree.pack-few", core.PACKS_PER_USE }
          or { "sap-techtree.pack-toggle" },
        tags = { sap_action = "pack-toggle", pack = name } })
      if count < core.PACKS_PER_USE then box.style.font_color = { 0.6, 0.6, 0.6 } end
    end
  end

  -- Что будет: расход и шанс / число технологий.
  if not record.result then
    add_section(body, { "sap-techtree.section-run" })
    if plan.type == "alien" or plan.type == "fragment" then
      body.add({ type = "label", caption = { "sap-techtree.cost-nothing" } })
    elseif plan.packs and next(plan.packs) then
      body.add({ type = "label", caption = { "sap-techtree.cost", rich_packs(plan.packs, core.PACKS_PER_USE) } })
    end
    if spec.kind == "decipherer" and plan.type == "decipher" then
      body.add({ type = "label", caption = { "sap-techtree.candidates", plan.count } })
    elseif spec.kind == "llk" and not core.llk_disabled() then
      local chance = body.add({ type = "label", caption = { "sap-techtree.llk-chance",
        math.floor(core.llk_chance(record.misses) * 100 + 0.5) },
        tooltip = { "sap-techtree.llk-chance-tip", math.floor(core.LLK_PITY * 100), record.misses or 0 } })
      chance.style.single_line = false
      local scrap = body.add({ type = "label", caption = { "sap-techtree.llk-scrap-hint", "[item=" .. core.SCRAP .. "]",
        "[item=sap-data-card-unknown]", core.scrap_per_card() } })
      scrap.style.single_line = false
      scrap.style.maximal_width = 320
    end
    if plan.message then
      local why = body.add({ type = "label", caption = plan.message })
      why.style.font_color = { 1, 0.6, 0.3 }
      why.style.single_line = false
      why.style.maximal_width = 320
    end
    local run = body.add({ type = "button", name = "run", style = "green_button",
      caption = spec.kind == "llk" and { "sap-techtree.run-llk" } or { "sap-techtree.run" },
      tags = { sap_action = "run" } })
    run.enabled = plan.type ~= nil and record.job == nil
    run.style.horizontally_stretchable = true
    if not run.enabled and plan.message then run.tooltip = plan.message end
    return
  end

  -- Варианты.
  local result = record.result
  add_section(body, { "sap-techtree.choice-title" })
  for i, option in ipairs(result.options) do
    local row = body.add({ type = "frame", direction = "horizontal", style = "inside_deep_frame" })
    row.style.padding = 4
    row.style.horizontally_stretchable = true
    local icon = row.add({ type = "sprite-button", sprite = "technology/" .. option.tech, style = "slot_button",
                           elem_tooltip = { type = "technology", name = option.tech } })
    icon.style.size = 48
    local text = row.add({ type = "flow", direction = "vertical" })
    local name = text.add({ type = "label", caption = prototypes.technology[option.tech].localised_name })
    name.style.font = "default-bold"
    name.style.maximal_width = 200
    text.add({ type = "label", caption = { "sap-techtree.quality", { "quality-name." .. option.quality } } })
    local spacer = row.add({ type = "empty-widget" })
    spacer.style.horizontally_stretchable = true
    row.add({ type = "button", caption = { "sap-techtree.choose" },
              tags = { sap_action = "choose", index = i } })
  end
  local buttons = body.add({ type = "flow", direction = "horizontal" })
  if result.card then
    local cost = core.refresh_cost(result)
    local refresh = buttons.add({ type = "button", caption = { "sap-techtree.refresh-cost", rich_packs(result.packs, cost) },
      tooltip = { "sap-techtree.refresh-tip" }, tags = { sap_action = "refresh" } })
    refresh.enabled = record.job == nil and core.can_refresh(e, result)
    if not refresh.enabled then refresh.tooltip = { "sap-techtree.refresh-poor", rich_packs(result.packs, cost) } end
  end
  buttons.add({ type = "button", caption = { "sap-techtree.cancel" },
    tooltip = result.card and { "sap-techtree.cancel-tip" } or nil, tags = { sap_action = "cancel" } })
end

local function panel_of(player)
  return player.gui.relative[PANEL]
end

local function ensure_panel(player)
  local frame = panel_of(player)
  if frame then return frame end
  frame = player.gui.relative.add({
    type = "frame", name = PANEL, direction = "vertical",
    anchor = { gui = defines.relative_gui_type.container_gui, position = defines.relative_gui_position.right,
               names = { "sap-decipherer", "sap-logic-lab" } },
  })
  local inner = frame.add({ type = "frame", name = "inner", direction = "vertical",
                            style = "inside_shallow_frame_with_padding" })
  inner.style.minimal_width = 340
  local head = inner.add({ type = "flow", name = "head", direction = "vertical" })
  local status = head.add({ type = "label", name = "status" })
  status.style.single_line = false
  status.style.maximal_width = 320
  local progress = head.add({ type = "progressbar", name = "progress" })
  progress.style.horizontally_stretchable = true
  local energy = head.add({ type = "flow", name = "energy", direction = "horizontal" })
  energy.style.vertical_align = "center"
  energy.add({ type = "label", caption = { "sap-techtree.energy-label" } })
  local bar = energy.add({ type = "progressbar", name = "bar" })
  bar.style.width = 100
  bar.style.color = { 1, 0.85, 0.2 }
  energy.add({ type = "label", name = "energy_text" })
  inner.add({ type = "flow", name = "body", direction = "vertical" })
  return frame
end

local function update_head(frame, record)
  local head = frame.inner.head
  local spec = SPEC[record.entity.name]
  head.status.caption = status_caption(record)
  local job = record.job
  head.progress.visible = job ~= nil
  if job then head.progress.value = math.min(1, job.done / job.total) end
  local power = record.power
  local buffered = power and power.valid and power.energy or 0
  local size = power and power.valid and power.electric_buffer_size or 1
  head.energy.bar.value = size > 0 and math.min(1, buffered / size) or 0
  head.energy.energy_text.caption = { "sap-techtree.machine-energy", spec.power / 1000,
                               spec.power * spec.seconds / 1000000 }
end

--- Обновляет панель игрока. force — перестроить список, даже если ничего не изменилось.
local function refresh_panel(player, record, force)
  local frame = panel_of(player)
  if not frame then return end
  update_head(frame, record)
  local plan = plan_for(record)
  local sig = signature(record, plan)
  local s = core.state()
  s.panel_sig = s.panel_sig or {}
  if force or s.panel_sig[player.index] ~= sig then
    s.panel_sig[player.index] = sig
    build_body(frame.inner.body, record, plan)
  end
end

local function opened_machine(player)
  if player.opened_gui_type ~= defines.gui_type.entity then return nil end
  local e = player.opened
  if e and e.valid and SPEC[e.name] then return e end
  return nil
end

-- События ----------------------------------------------------------------------------------

function machines.on_gui_opened(player, entity)
  local record = machines.record(entity)
  local frame = ensure_panel(player)
  frame.caption = entity.localised_name
  refresh_panel(player, record, true)
end

function machines.on_gui_click(player, element)
  local action = element.tags.sap_action
  if action ~= "run" and action ~= "choose" and action ~= "refresh" and action ~= "cancel" then return end
  local entity = opened_machine(player)
  if not entity then return end
  local record = machines.record(entity)
  if action == "run" then
    machines.run(record, player)
  elseif action == "choose" then
    machines.choose(record, element.tags.index, player)
  elseif action == "refresh" then
    machines.refresh(record, player)
  elseif action == "cancel" then
    machines.cancel(record)
  end
  -- Перестроить сразу у всех, кто смотрит в эту машину.
  for _, p in pairs(game.connected_players) do
    if opened_machine(p) == entity then refresh_panel(p, record, true) end
  end
end

function machines.on_gui_checked_state_changed(event)
  local element = event.element
  if not (element and element.valid and element.tags and element.tags.sap_action == "pack-toggle") then return end
  local player = game.get_player(event.player_index)
  local entity = player and opened_machine(player)
  if not entity then return end
  local record = machines.record(entity)
  record.excluded[element.tags.pack] = (not element.state) or nil
  for _, p in pairs(game.connected_players) do
    if opened_machine(p) == entity then refresh_panel(p, record, true) end
  end
end

--- Каждые TICK тиков: работающие машины и открытые окна.
function machines.on_tick()
  local s = core.state()
  if s.active and next(s.active) then
    local list = all()
    for unit in pairs(s.active) do
      local record = list[unit]
      if record and record.job and record.entity.valid then
        step(record)
      end
      if not (record and record.job and record.entity.valid) then s.active[unit] = nil end
    end
  end
  for _, player in pairs(game.connected_players) do
    local entity = opened_machine(player)
    if entity then refresh_panel(player, machines.record(entity), false) end
  end
end

function machines.on_built(entity)
  if SPEC[entity.name] then machines.record(entity) end
end

--- Снос машины: карта из задания или из выбора возвращается игроку (или на землю), питание убирается.
function machines.on_removed(event)
  local entity = event.entity
  if not (entity and entity.valid and SPEC[entity.name]) then return end
  local list = all()
  local record = list[entity.unit_number]
  if not record then return end
  local card = (record.job and record.job.card) or (record.result and record.result.card)
  if card then
    local stack = core.card_stack(card)
    if not (event.buffer and event.buffer.valid and event.buffer.insert(stack) > 0) then
      entity.surface.spill_item_stack({ position = entity.position, stack = stack, enable_looted = true,
                                        force = entity.force, allow_belts = false })
    end
  end
  destroy_renders(record.job)
  if record.power and record.power.valid then record.power.destroy() end
  list[entity.unit_number] = nil
  if core.state().active then core.state().active[entity.unit_number] = nil end
end

function machines.on_configuration_changed()
  -- Окна прошлых версий.
  for _, player in pairs(game.players) do
    for _, name in pairs(OLD_FRAMES) do
      if player.gui.relative[name] then player.gui.relative[name].destroy() end
    end
    if player.gui.screen[OLD_SCREEN] then player.gui.screen[OLD_SCREEN].destroy() end
    if panel_of(player) then panel_of(player).destroy() end
  end
  core.state().pending = {}
  core.state().panel_sig = {}
  for _, surface in pairs(game.surfaces) do
    for _, entity in pairs(surface.find_entities_filtered({ name = { "sap-decipherer", "sap-logic-lab" } })) do
      machines.record(entity)
    end
  end
end

--- Для тестов: закончить все работающие машины сразу (roll — бросок ЛЛК).
function machines.test_finish_all(roll)
  local list = all()
  for unit in pairs(core.state().active or {}) do
    local record = list[unit]
    if record and record.job and record.entity.valid then finish(record, roll) end
    core.state().active[unit] = nil
  end
  for _, player in pairs(game.connected_players) do
    local entity = opened_machine(player)
    if entity then refresh_panel(player, machines.record(entity), true) end
  end
end

--- Для тестов: состояние машины.
function machines.test_info(entity)
  local record = machines.record(entity)
  local job = record.job
  return {
    working = job ~= nil, job = job and job.type, done = job and job.done, total = job and job.total,
    options = record.result and #record.result.options or 0, refreshes = record.result and record.result.refreshes,
    misses = record.misses, power = record.power,
  }
end

return machines
