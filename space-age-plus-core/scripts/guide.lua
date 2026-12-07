-- Справочник Space Age+ в Informatron (remote-интерфейс "sap-guide", см. control.lua):
--   sap-guide        — коротко о моде и где что искать;
--   sap-tech-quality — прогресс «качественного качества»: ступени каждой найденной технологии
--                      (скрыта / открыта / исследована), бонус ступени и суммарный;
--   sap-map-legend   — легенда меток на картах планет;
--   sap-biography    — биография героя: история прохождения голосом его происхождения.

local diary = require("scripts.diary")
local ancients = require("scripts.ancients")

local guide = {}

local PAGE_MAIN, PAGE_QUALITY, PAGE_LEGEND = "sap-guide", "sap-tech-quality", "sap-map-legend"
local PAGE_BIO = "sap-biography"
local TIERS = { "normal", "uncommon", "rare", "epic", "legendary" }
local WIDTH = 840

local function quality_data()
  local proto = prototypes.mod_data["sap-quality-techs"]
  return proto and proto.data or { buildings = {}, variants = {}, bases = {} }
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

function guide.informatron_menu()
  return { [PAGE_QUALITY] = 1, [PAGE_LEGEND] = 1, [PAGE_BIO] = 1 }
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
  end
end

return guide
