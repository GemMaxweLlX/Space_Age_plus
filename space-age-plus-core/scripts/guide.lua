-- Справочник Space Age+ в Informatron (remote-интерфейс "sap-guide", см. control.lua):
--   sap-guide        — коротко о моде и где что искать;
--   sap-tech-quality — прогресс «качественного качества»: ступени каждой найденной технологии
--                      (скрыта / открыта / исследована), бонус ступени и суммарный;
--   sap-map-legend   — легенда меток на картах планет;
--   sap-biography    — биография героя: история прохождения голосом его происхождения;
--   sap-goals        — текущие цели: что сделано и какой следующий шаг;
--   sap-page-decipher — дешифратор, ЛЛК и автоматический дешифратор: числа из констант и настроек;
--   sap-page-events / sap-page-respites — события и передышки, список из реестра событий планет;
--   sap-page-settings — настройки этой игры с учётом набора;
--   страницы-подсказки (кислород, разведка, подземелья, планеты) — тексты окна «Советы и подсказки».

local diary = require("scripts.diary")
local ancients = require("scripts.ancients")
local exploration = require("scripts.exploration")
local cores = require("scripts.cores")
local story = require("scripts.story")
local techtree = require("scripts.techtree")
local planet_events = require("scripts.planet_events")
local sap_settings = require("sap_settings")

local guide = {}

local PAGE_MAIN, PAGE_QUALITY, PAGE_LEGEND = "sap-guide", "sap-tech-quality", "sap-map-legend"
local PAGE_BIO = "sap-biography"
local PAGE_GOALS = "sap-goals"
local PAGE_DECIPHER, PAGE_EVENTS, PAGE_RESPITES = "sap-page-decipher", "sap-page-events", "sap-page-respites"
local PAGE_SETTINGS, PAGE_PLANETS = "sap-page-settings", "sap-page-planets"
-- Статические страницы справочника: текст — [sap-guide] text_<страница>.
local STATIC_PAGES = { "sap-page-diary", "sap-page-technologies", "sap-page-ancients", "sap-page-maps",
                       "sap-page-messages" }
local IS_STATIC = {}
for _, page in pairs(STATIC_PAGES) do IS_STATIC[page] = true end
-- Страницы-подсказки: тексты окна «Советы и подсказки» (одни и те же слова в обоих местах).
local TIP_PAGES = {
  ["sap-page-oxygen"] = { "sap-oxygen" },
  ["sap-page-exploration"] = { "sap-exploration" },
  ["sap-page-capture"] = { "sap-capture" },
  ["sap-page-dungeons"] = { "sap-story" },
}
-- Планеты и платформы: раздел есть, только если мод установлен.
local PLANET_TIPS = {
  { mod = "space-age-plus-solaris", planet = "solaris", tips = { "sap-solaris-briefing", "sap-solaris-heat" } },
  { mod = "space-age-plus-echaris", planet = "echaris", tips = { "sap-echaris-briefing", "sap-echaris-mechanites" } },
  { mod = "space-age-plus-aquara", planet = "aquara", tips = { "sap-aquara-briefing", "sap-aquara-storms" } },
  { mod = "space-age-plus-nivar", planet = "nivar", tips = { "sap-nivar-briefing", "sap-nivar-caves" } },
  { mod = "space-age-plus-debris", tips = { "sap-debris" } },
}
local TIERS = { "normal", "uncommon", "rare", "epic", "legendary" }
local WIDTH = 840

-- mod-data .data отдаёт копию таблицы при каждом обращении — читаем один раз.
local quality_data_cache
local function quality_data()
  if not quality_data_cache then
    local proto = prototypes.mod_data["sap-quality-techs"]
    quality_data_cache = proto and proto.data or { buildings = {}, variants = {}, bases = {} }
  end
  return quality_data_cache
end

--- Доля бонуса ступени: { productivity, speed, consumption } (из скрытого модуля маяка).
local function tier_bonus(tier)
  local item = prototypes.item["sap-tech-bonus-" .. tier]
  local fx = item and item.module_effects or {}
  return { productivity = fx.productivity or 0, speed = fx.speed or 0, consumption = fx.consumption or 0 }
end

local function percent(x)
  return string.format("%+d%%", math.floor(x * 100 + (x >= 0 and 0.5 or -0.5)))
end

local function bonus_caption(b)
  return { "sap-guide.bonus", percent(b.productivity), percent(b.speed), percent(b.consumption) }
end

--- Состояние ступени технологии у команды: "researched", "open" или "hidden".
local function tier_state(force, tech_name)
  local tech = tech_name and force.technologies[tech_name]
  if not tech then return nil end
  if tech.researched then return "researched" end
  if tech.enabled then return "open" end
  return "hidden"
end

--- Технологии с ступенями, которые команда уже нашла, и их состояние (для страницы и тестов).
function guide.quality_progress(force)
  local rows, hidden = {}, 0
  for base, variants in pairs(quality_data().bases) do
    local states = { normal = tier_state(force, base) }
    for i = 2, #TIERS do states[TIERS[i]] = tier_state(force, variants[TIERS[i]]) end
    if states.normal == "researched" or states.normal == "open" then
      local total = { productivity = 0, speed = 0, consumption = 0 }
      for i = 2, #TIERS do
        if states[TIERS[i]] == "researched" then
          local b = tier_bonus(TIERS[i])
          for k, v in pairs(b) do total[k] = total[k] + v end
        end
      end
      rows[#rows + 1] = { tech = base, states = states, total = total }
    else
      hidden = hidden + 1
    end
  end
  table.sort(rows, function(a, b) return a.tech < b.tech end)
  return rows, hidden
end

local function paragraph(parent, caption, style)
  local label = parent.add({ type = "label", caption = caption, style = style })
  label.style.single_line = false
  label.style.maximal_width = WIDTH
  return label
end

local STATE_COLOR = { researched = "green", open = "yellow", hidden = "grey" }

local function quality_page(force, element)
  paragraph(element, { "sap-guide.quality-intro" })
  -- Доли ступеней.
  local shares = element.add({ type = "table", column_count = 2 })
  for i = 2, #TIERS do
    shares.add({ type = "label", caption = { "", "[quality=" .. TIERS[i] .. "] ", { "quality-name." .. TIERS[i] } } })
    shares.add({ type = "label", caption = bonus_caption(tier_bonus(TIERS[i])) })
  end
  local rows, hidden = guide.quality_progress(force)
  paragraph(element, { "sap-guide.quality-found", #rows, hidden }, "caption_label")
  if #rows == 0 then
    paragraph(element, { "sap-guide.quality-none" })
    return
  end
  local grid = element.add({ type = "table", name = "sap_quality_table", column_count = #TIERS + 2,
                             draw_horizontal_line_after_headers = true })
  grid.style.horizontal_spacing = 12
  grid.add({ type = "label", caption = { "sap-guide.column-tech" }, style = "bold_label" })
  for _, tier in ipairs(TIERS) do
    grid.add({ type = "label", caption = "[quality=" .. tier .. "]", tooltip = { "quality-name." .. tier } })
  end
  grid.add({ type = "label", caption = { "sap-guide.column-total" }, style = "bold_label" })
  for _, row in ipairs(rows) do
    grid.add({ type = "label", caption = { "", "[technology=" .. row.tech .. "] ", prototypes.technology[row.tech].localised_name } })
    for _, tier in ipairs(TIERS) do
      local st = row.states[tier]
      if st then
        local tooltip = tier == "normal" and { "sap-guide.tier-normal" } or bonus_caption(tier_bonus(tier))
        grid.add({ type = "label", caption = { "", "[color=" .. STATE_COLOR[st] .. "]", { "sap-guide.state-" .. st }, "[/color]" },
                   tooltip = tooltip })
      else
        grid.add({ type = "label", caption = "" })
      end
    end
    grid.add({ type = "label", caption = bonus_caption(row.total) })
  end
  paragraph(element, { "sap-guide.quality-legend" })
end

local LEGEND = {
  { "[img=entity/sap-dungeon-entrance]", "legend-dungeon" },
  { "[img=item/iron-ore] [img=fluid/crude-oil]", "legend-resource" },
  { "[img=entity/sap-alien-vault]", "legend-anomaly" },
  { "[img=entity/sap-data-wreck]", "legend-poi" },
  { "[img=virtual-signal/signal-alert]", "legend-danger" },
  { "[img=virtual-signal/signal-info]", "legend-event" },
}

local function legend_page(element)
  paragraph(element, { "sap-guide.legend-intro" })
  local grid = element.add({ type = "table", column_count = 2 })
  grid.style.horizontal_spacing = 16
  for _, row in ipairs(LEGEND) do
    grid.add({ type = "label", caption = row[1] })
    local label = grid.add({ type = "label", caption = { "sap-guide." .. row[2] } })
    label.style.single_line = false
    label.style.maximal_width = WIDTH - 120
  end
end

-- Биография ----------------------------------------------------------------------------------

local function clock(tick)
  return string.format("%d:%02d", math.floor(tick / 216000), math.floor(tick / 3600) % 60)
end

local function count_prefix(seen, prefix)
  local n = 0
  for key in pairs(seen) do
    if string.sub(key, 1, #prefix) == prefix then n = n + 1 end
  end
  return n
end

--- Итоги прохождения команды (для страницы и тестов).
function guide.biography(force)
  local m = diary.memory(force)
  local planets = {}
  for planet, info in pairs(m.planets) do planets[#planets + 1] = { planet = planet, tick = info.tick, player = info.player } end
  table.sort(planets, function(a, b) return a.tick < b.tick end)
  local endings = count_prefix(m.seen, "story-ending-")
  return {
    planets = planets,
    stats = {
      { "dungeons", m.counts.dungeons or 0 }, { "wardens", m.counts.wardens or 0 }, { "archives", m.counts.archives or 0 },
      { "cores", count_prefix(m.seen, "story-core-") }, { "records", ancients.read_count(force), ancients.FRAGMENTS },
      { "technologies", m.counts.technologies or 0 }, { "kills", m.kills }, { "built", m.built },
      { "close_calls", m.counts.close_calls or 0 }, { "deaths", m.counts.deaths or 0 }, { "endings", endings },
    },
    finished = endings > 0 or m.seen["story-return"] == true,
  }
end

local function biography_page(player, element)
  local bio = guide.biography(player.force)
  local background = diary.background_of(player)
  paragraph(element, { "sap-guide.bio-header", player.name,
    background and { "sap-diary.background-" .. background } or { "sap-guide.bio-no-background" }, clock(game.tick) },
    "caption_label")
  paragraph(element, { "sap-guide.bio-planets" }, "bold_label")
  if #bio.planets == 0 then paragraph(element, { "sap-guide.bio-no-planets" }) end
  for _, p in ipairs(bio.planets) do
    paragraph(element, { "sap-guide.bio-planet", "[planet=" .. p.planet .. "]", { "space-location-name." .. p.planet },
                         clock(p.tick), p.player })
  end
  paragraph(element, { "sap-guide.bio-deeds" }, "bold_label")
  local grid = element.add({ type = "table", name = "sap_bio_table", column_count = 2 })
  grid.style.horizontal_spacing = 16
  for _, row in ipairs(bio.stats) do
    grid.add({ type = "label", caption = { "sap-guide.bio-" .. row[1] } })
    grid.add({ type = "label", caption = row[3] and (row[2] .. " / " .. row[3]) or tostring(row[2]) })
  end
  local voice = background or "free"
  paragraph(element, { bio.finished and ("sap-guide.bio-end-" .. voice) or ("sap-guide.bio-ongoing-" .. voice) })
end

-- Текущие цели --------------------------------------------------------------------------------

--- Цели команды: { key, done, params } по порядку прохождения (для страницы и тестов).
function guide.goals(force)
  local goals = {}
  local function add(key, done, ...) goals[#goals + 1] = { key = key, done = done, params = { ... } } end
  local ex = exploration.status(force)
  if ex.total > 0 then
    add("telescope", ex.telescope)
    add("explore", ex.scouted >= ex.total, ex.scouted, ex.total)
  end
  local rows = guide.quality_progress(force)
  local open = 0
  for _, row in pairs(rows) do
    for tier, st in pairs(row.states) do
      if tier ~= "normal" and st == "open" then open = open + 1 end
    end
  end
  add("tiers", open == 0, open)
  local seen = diary.memory(force).seen
  local total_cores = table_size(cores.registry())
  if total_cores > 0 and settings.startup["sap-dungeons-enabled"].value then
    add("cores", count_prefix(seen, "story-core-") >= total_cores, count_prefix(seen, "story-core-"), total_cores)
    add("records", ancients.read_count(force) >= ancients.FRAGMENTS, ancients.read_count(force), ancients.FRAGMENTS)
  end
  local complete, missing = cores.nexus_complete(force)
  local names = { "" }
  for i, planet in ipairs(missing) do
    if i > 1 then names[#names + 1] = ", " end
    names[#names + 1] = { "space-location-name." .. planet }
  end
  add("nexus", complete, #missing, names)
  local endings = #story.endings_of(force)
  add("endings", endings >= 4, endings, 4)
  return goals
end

local function goals_page(player, element)
  paragraph(element, { "sap-guide.goals-intro" })
  local grid = element.add({ type = "table", name = "sap_goals_table", column_count = 2 })
  grid.style.horizontal_spacing = 12
  grid.style.vertical_spacing = 8
  local next_found = false
  for _, goal in ipairs(guide.goals(player.force)) do
    local mark
    if goal.done then
      mark = { "", "[color=green]", { "sap-guide.goal-done" }, "[/color]" }
    elseif not next_found then
      mark = { "", "[color=yellow]", { "sap-guide.goal-next" }, "[/color]" }
      next_found = true
    else
      mark = { "", "[color=grey]", { "sap-guide.goal-later" }, "[/color]" }
    end
    grid.add({ type = "label", caption = mark })
    local caption = { "sap-guide.goal-" .. goal.key .. (goal.done and "-done" or "") }
    for _, p in ipairs(goal.params) do caption[#caption + 1] = p end
    local label = grid.add({ type = "label", caption = caption })
    label.style.single_line = false
    label.style.maximal_width = WIDTH - 120
  end
end

-- Дешифратор и ЛЛК ----------------------------------------------------------------------------

local function round(x) return math.floor(x + 0.5) end

local function kw(watts) return round(watts / 1000) end

local function section(element, caption)
  element.add({ type = "line", direction = "horizontal" })
  paragraph(element, caption, "caption_label")
end

local function decipher_page(element)
  local h = techtree.handbook()
  if not h.enabled then paragraph(element, { "sap-guide.decipher-off" }) end
  paragraph(element, { "sap-guide.decipher-intro" })

  section(element, { "", "[entity=sap-decipherer] ", { "entity-name.sap-decipherer" } })
  paragraph(element, { "sap-guide.decipher-run", h.packs, h.options_decipher, h.decipherer.seconds, kw(h.decipherer.power) })
  local grid = element.add({ type = "table", name = "sap_decipher_quality", column_count = 3,
                             draw_horizontal_line_after_headers = true })
  grid.style.horizontal_spacing = 16
  grid.add({ type = "label", caption = { "sap-guide.decipher-col-card" }, style = "bold_label" })
  grid.add({ type = "label", caption = { "sap-guide.decipher-col-improved", h.options_decipher }, style = "bold_label" })
  grid.add({ type = "label", caption = { "sap-guide.decipher-col-survive" }, style = "bold_label" })
  for _, row in ipairs(h.quality) do
    grid.add({ type = "label", caption = { "", "[quality=" .. row.quality .. "] ", { "quality-name." .. row.quality } } })
    grid.add({ type = "label", caption = row.improved .. " / " .. h.options_decipher })
    grid.add({ type = "label", caption = round(row.survive * 100) .. "%" })
  end
  paragraph(element, { "sap-guide.decipher-refresh", h.refresh_step, 2 * h.refresh_step, 3 * h.refresh_step,
                       h.refresh_seconds })
  paragraph(element, { "sap-guide.decipher-special" })

  section(element, { "", "[entity=sap-logic-lab] ", { "entity-name.sap-logic-lab" } })
  if h.llk_disabled then
    paragraph(element, { "sap-guide.llk-off", { "mod-setting-name.sap-hardcore-decipher-only" } })
  else
    local base = round(h.llk_base * 100)
    local pity = round(h.llk_pity * 100)
    paragraph(element, { "sap-guide.llk-run", h.packs, h.options_llk, h.llk.seconds, kw(h.llk.power), base, pity,
                         math.max(0, math.ceil((1 - h.llk_base) / h.llk_pity - 1e-9)) })
    paragraph(element, { "sap-guide.llk-scrap", "[item=" .. h.scrap .. "]", h.scrap_per_card, "[item=sap-data-card-unknown]" })
  end

  section(element, { "", "[entity=sap-auto-decipherer] ", { "entity-name.sap-auto-decipherer" } })
  paragraph(element, { "sap-guide.auto-run", h.auto_seconds, h.auto_energy / 1000000, h.packs })

  section(element, { "sap-guide.decipher-power-title" })
  paragraph(element, { "sap-guide.decipher-power" })
end

-- События и передышки --------------------------------------------------------------------------

local function event_name(entry)
  return { "", "[planet=" .. entry.planet .. "] ", { "sap-diary-title.event-" .. entry.name } }
end

local function items_text(list)
  local text = ""
  for _, item in pairs(list or {}) do text = text .. "[item=" .. item[1] .. "]×" .. item[2] .. " " end
  return text
end

--- Что ждёт на месте события — из описания события в реестре.
local function site_caption(def)
  local parts = { "" }
  local function add(line)
    if #parts > 1 then parts[#parts + 1] = "\n" end
    parts[#parts + 1] = line
  end
  if def.hazard then
    add({ "sap-guide.event-hazard", def.warning or 0, def.hazard.seconds or 0, def.hazard.damage or 0 })
  end
  if def.guards then add({ "sap-guide.event-guards", "[entity=" .. def.guards[1] .. "]×" .. def.guards[2] }) end
  if def.deposit then
    add({ "sap-guide.event-deposit", "[entity=" .. def.deposit.resource .. "]", def.deposit.amount })
  end
  if def.loot then add({ "sap-guide.event-loot", items_text(def.loot) }) end
  return parts
end

local function wrap(label, width)
  label.style.single_line = false
  label.style.maximal_width = width
  return label
end

local function events_table(element, name, columns)
  local grid = element.add({ type = "table", name = name, column_count = #columns,
                             draw_horizontal_line_after_headers = true })
  grid.style.horizontal_spacing = 16
  grid.style.vertical_spacing = 8
  for _, key in ipairs(columns) do grid.add({ type = "label", caption = { "sap-guide." .. key }, style = "bold_label" }) end
  return grid
end

local function events_page(element)
  if not planet_events.enabled() then paragraph(element, { "sap-guide.events-off" }) end
  paragraph(element, { "sap-guide.events-intro", round(planet_events.SITE_LIFETIME / 3600) })
  local sites = {}
  for _, entry in ipairs(planet_events.catalog()) do
    if not entry.def.effect then sites[#sites + 1] = entry end
  end
  if #sites == 0 then
    paragraph(element, { "sap-guide.events-none" })
  else
    local grid = events_table(element, "sap_events_table", { "column-event", "column-site", "column-often" })
    for _, entry in ipairs(sites) do
      grid.add({ type = "label", caption = event_name(entry) })
      wrap(grid.add({ type = "label", caption = site_caption(entry.def) }), WIDTH - 360)
      grid.add({ type = "label", caption = { "sap-guide.event-often", entry.interval[1], entry.interval[2] } })
    end
  end
  paragraph(element, { "sap-guide.events-outro" })
end

local function respites_page(element)
  if not planet_events.enabled() then paragraph(element, { "sap-guide.events-off" }) end
  paragraph(element, { "sap-guide.respites-intro" })
  local respites = {}
  for _, entry in ipairs(planet_events.catalog()) do
    if entry.def.effect then respites[#respites + 1] = entry end
  end
  if #respites == 0 then
    paragraph(element, { "sap-guide.respites-none" })
    return
  end
  local grid = events_table(element, "sap_respites_table",
    { "column-event", "column-effect", "column-often", "column-now" })
  for _, entry in ipairs(respites) do
    local minutes = round((entry.def.effect.seconds or 300) / 60)
    grid.add({ type = "label", caption = event_name(entry) })
    -- То же сообщение, что приходит в чат в начале передышки: описание и длительность.
    wrap(grid.add({ type = "label", caption = { "sap-events." .. entry.name .. "-start", minutes } }), WIDTH - 420)
    grid.add({ type = "label", caption = { "sap-guide.event-often", entry.interval[1], entry.interval[2] } })
    grid.add({ type = "label", caption = entry.remaining > 0
      and { "", "[color=green]", { "sap-guide.respite-left", math.ceil(entry.remaining / 3600) }, "[/color]" }
      or { "sap-guide.respite-waiting" } })
  end
  paragraph(element, { "sap-guide.respites-outro" })
end

-- Настройки этой игры ----------------------------------------------------------------------------

local function is_sap_mod(name) return name and string.sub(name, 1, 14) == "space-age-plus" end

--- Настройки модов Space Age+ (кроме личных настроек игрока) с действующими значениями.
function guide.settings_list()
  local list = {}
  for name, proto in pairs(prototypes.mod_setting) do
    if is_sap_mod(proto.mod) and proto.setting_type ~= "runtime-per-user" and name ~= "sap-preset" then
      local value = sap_settings.get(name)
      local own = (settings.startup[name] or settings.global[name] or {}).value
      list[#list + 1] = { name = name, order = proto.order or "", value = value, preset = value ~= own,
                          hardcore = string.find(name, "hardcore", 1, true) ~= nil,
                          runtime = proto.setting_type == "runtime-global" }
    end
  end
  table.sort(list, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return a.name < b.name
  end)
  return list
end

local function setting_value(row)
  local v = row.value
  if type(v) == "boolean" then
    if row.hardcore and v then return { "", "[color=orange]", { "sap-guide.setting-on" }, "[/color]" } end
    return { v and "sap-guide.setting-on" or "sap-guide.setting-off" }
  end
  if type(v) == "string" then return { "string-mod-setting." .. row.name .. "-" .. v } end
  return tostring(v)
end

local function settings_page(element)
  local preset = settings.startup["sap-preset"] and settings.startup["sap-preset"].value or "custom"
  paragraph(element, { "sap-guide.settings-intro", { "string-mod-setting.sap-preset-" .. preset } })
  local list = guide.settings_list()
  for _, hardcore in ipairs({ false, true }) do
    section(element, { hardcore and "sap-guide.settings-hardcore" or "sap-guide.settings-main" })
    local grid = element.add({ type = "table", name = hardcore and "sap_settings_hardcore" or "sap_settings_main",
                               column_count = 2 })
    grid.style.horizontal_spacing = 16
    for _, row in ipairs(list) do
      if row.hardcore == hardcore then
        wrap(grid.add({ type = "label", caption = { "mod-setting-name." .. row.name },
                        tooltip = { "mod-setting-description." .. row.name } }), WIDTH - 260)
        local caption = setting_value(row)
        if row.preset then caption = { "", caption, " ", { "sap-guide.setting-by-preset" } } end
        grid.add({ type = "label", caption = caption,
                   tooltip = { row.runtime and "sap-guide.setting-runtime" or "sap-guide.setting-startup" } })
      end
    end
  end
end

-- Страницы-подсказки ----------------------------------------------------------------------------

local function tip_text(element, tip)
  paragraph(element, { "tips-and-tricks-item-description." .. tip })
end

local function planets_page(element)
  paragraph(element, { "sap-guide.planets-intro" })
  local shown = 0
  for _, entry in ipairs(PLANET_TIPS) do
    if script.active_mods[entry.mod] then
      shown = shown + 1
      if entry.planet then
        section(element, { "", "[planet=" .. entry.planet .. "] ", { "space-location-name." .. entry.planet } })
      else
        section(element, { "mod-name." .. entry.mod })
      end
      for _, tip in ipairs(entry.tips) do tip_text(element, tip) end
    end
  end
  if shown == 0 then paragraph(element, { "sap-guide.planets-none" }) end
end

function guide.informatron_menu()
  local menu = { [PAGE_GOALS] = 1, [PAGE_QUALITY] = 1, [PAGE_LEGEND] = 1, [PAGE_BIO] = 1, [PAGE_PLANETS] = 1,
                 [PAGE_SETTINGS] = 1, ["sap-page-oxygen"] = 1, [PAGE_EVENTS] = { [PAGE_RESPITES] = 1 } }
  for _, page in pairs(STATIC_PAGES) do menu[page] = 1 end
  -- Подробности — вложенными страницами под общей.
  menu["sap-page-technologies"] = { [PAGE_DECIPHER] = 1 }
  menu["sap-page-maps"] = { ["sap-page-exploration"] = 1 }
  menu["sap-page-ancients"] = { ["sap-page-dungeons"] = 1 }
  menu[PAGE_PLANETS] = { ["sap-page-capture"] = 1 }
  return menu
end

function guide.informatron_page_content(data)
  local player = game.get_player(data.player_index)
  if not player then return end
  local element = data.element
  if data.page_name == PAGE_MAIN then
    paragraph(element, { "sap-guide.main-text" })
  elseif data.page_name == PAGE_QUALITY then
    quality_page(player.force, element)
  elseif data.page_name == PAGE_LEGEND then
    legend_page(element)
  elseif data.page_name == PAGE_BIO then
    biography_page(player, element)
  elseif data.page_name == PAGE_GOALS then
    goals_page(player, element)
  elseif data.page_name == PAGE_DECIPHER then
    decipher_page(element)
  elseif data.page_name == PAGE_EVENTS then
    events_page(element)
  elseif data.page_name == PAGE_RESPITES then
    respites_page(element)
  elseif data.page_name == PAGE_SETTINGS then
    settings_page(element)
  elseif data.page_name == PAGE_PLANETS then
    planets_page(element)
  elseif TIP_PAGES[data.page_name] then
    for _, tip in ipairs(TIP_PAGES[data.page_name]) do tip_text(element, tip) end
  elseif IS_STATIC[data.page_name] then
    paragraph(element, { "sap-guide.text_" .. data.page_name })
  end
end

return guide
