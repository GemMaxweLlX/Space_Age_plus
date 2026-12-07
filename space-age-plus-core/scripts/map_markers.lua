-- Карты планет: на разведанной планете (спутник 2 поколения) метки ставятся сами — ресурсы,
-- аномалии и руины, скрытые точки интереса, опасные зоны (гнёзда, черви, объекты из реестра
-- prototypes: mod-data "sap-map-markers", api.register_map_marker).
--
-- Спутник сразу разведывает область вокруг центра планеты; дальше метки появляются по мере
-- того, как команда разведывает карту (радары, игроки). Каждый участок карты разбирается один
-- раз; похожие метки рядом не дублируются. Наувис — дом, там меток нет.

local map_markers = {}

--- Разведана ли планета командой (задаёт control.lua: exploration.is_scouted).
map_markers.is_scouted = nil

local SCOUT_RADIUS = 192 -- клеток вокруг центра, которые спутник разведывает сразу
local MIN_RESOURCE_TILES = 8 -- ресурс отмечается, если в участке столько его клеток
local MAX_TAGS = 300 -- меток на планету у одной команды, не больше
local SPREAD = { resource = 96, danger = 64, anomaly = 8, poi = 8 } -- не ставить похожую метку ближе
local ICON_DANGER = { type = "virtual", name = "signal-alert" }

local registry_cache, names_cache
local function registry()
  if not registry_cache then
    local proto = prototypes.mod_data["sap-map-markers"]
    registry_cache = proto and proto.data or {}
    names_cache = {}
    for name in pairs(registry_cache) do
      if prototypes.entity[name] then names_cache[#names_cache + 1] = name end
    end
  end
  return registry_cache
end

local function state()
  storage.map_markers = storage.map_markers or { done = {}, count = {} }
  return storage.map_markers
end

local function enabled()
  local setting = settings.global["sap-map-markers"]
  return setting == nil or setting.value
end

local function markable(force, surface)
  local planet = surface.planet and surface.planet.name
  if not planet or planet == "nauvis" then return false end
  return map_markers.is_scouted == nil or map_markers.is_scouted(force, planet)
end

--- Иконка ресурса: то, что из него добывается.
local function resource_icon(name)
  local proto = prototypes.entity[name]
  local product = proto and proto.mineable_properties and proto.mineable_properties.products
    and proto.mineable_properties.products[1]
  if product then return { type = product.type == "fluid" and "fluid" or "item", name = product.name } end
  return { type = "entity", name = name }
end

local function same_nearby(force, surface, position, radius, icon)
  local area = { { position.x - radius, position.y - radius }, { position.x + radius, position.y + radius } }
  for _, tag in pairs(force.find_chart_tags(surface, area)) do
    local i = tag.icon
    if i and i.name == icon.name and (i.type or "item") == (icon.type or "item") then return true end
  end
  return false
end

local function tag(force, surface, position, kind, icon)
  local s = state()
  local key = force.index .. ":" .. surface.index
  if (s.count[key] or 0) >= MAX_TAGS then return end
  if same_nearby(force, surface, position, SPREAD[kind], icon) then return end
  local ok, result = pcall(force.add_chart_tag, surface, { position = position, icon = icon })
  if ok and result then s.count[key] = (s.count[key] or 0) + 1 end
end

--- Разбирает один участок карты для команды.
local function scan_chunk(force, surface, chunk)
  local area = { { chunk.x * 32, chunk.y * 32 }, { chunk.x * 32 + 32, chunk.y * 32 + 32 } }
  -- Ресурсы: центр скопления каждого вида в участке.
  local resources = {}
  for _, r in pairs(surface.find_entities_filtered({ area = area, type = "resource" })) do
    local g = resources[r.name] or { n = 0, x = 0, y = 0 }
    g.n, g.x, g.y = g.n + 1, g.x + r.position.x, g.y + r.position.y
    resources[r.name] = g
  end
  for name, g in pairs(resources) do
    local fluid = prototypes.entity[name] and prototypes.entity[name].resource_category == "basic-fluid"
    if g.n >= MIN_RESOURCE_TILES or fluid then
      tag(force, surface, { x = g.x / g.n, y = g.y / g.n }, "resource", resource_icon(name))
    end
  end
  -- Опасные зоны: гнёзда и черви врагов.
  for _, e in pairs(surface.find_entities_filtered({ area = area, type = { "unit-spawner", "turret" }, force = "enemy" })) do
    tag(force, surface, e.position, "danger", ICON_DANGER)
  end
  -- Объекты из реестра: аномалии, точки интереса, опасности.
  registry()
  if #names_cache > 0 then
    for _, e in pairs(surface.find_entities_filtered({ area = area, name = names_cache })) do
      local kind = registry()[e.name]
      tag(force, surface, e.position, kind, kind == "danger" and ICON_DANGER or { type = "entity", name = e.name })
    end
  end
end

function map_markers.on_chunk_charted(event)
  if not enabled() then return end
  local force = event.force
  local surface = game.get_surface(event.surface_index)
  if not (force and force.valid and surface and markable(force, surface)) then return end
  local s = state()
  local key = force.index .. ":" .. surface.index .. ":" .. event.position.x .. ":" .. event.position.y
  if s.done[key] then return end
  s.done[key] = true
  scan_chunk(force, surface, event.position)
end

--- Спутник разведал планету: если её поверхность есть, сразу разведать область у центра.
function map_markers.on_scouted(force, planet)
  if not enabled() then return end
  local p = game.planets[planet]
  local surface = p and p.surface
  if surface then
    force.chart(surface, { { -SCOUT_RADIUS, -SCOUT_RADIUS }, { SCOUT_RADIUS, SCOUT_RADIUS } })
  end
end

--- Поверхность планеты появилась позже разведки — разведать её для всех, кто её разведал.
function map_markers.on_surface_created(event)
  local surface = game.get_surface(event.surface_index)
  if not (surface and surface.planet) then return end
  for _, force in pairs(game.forces) do
    if #force.players > 0 and markable(force, surface) then map_markers.on_scouted(force, surface.planet.name) end
  end
end

function map_markers.on_configuration_changed()
  registry_cache, names_cache = nil, nil
end

return map_markers
