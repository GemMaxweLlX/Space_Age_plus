-- События на планетах (api.register_planet_event, mod-data "sap-planet-events").
--
-- Редкие и необязательные: раз в 45–90 минут (у каждого события своё) рядом с базой игроков
-- появляется место события — тайник, иногда под охраной, или новая залежь. Место отмечается на
-- карте, о нём сообщают ссылкой, через 30 минут оно исчезает. У некоторых событий есть опасность
-- (например, солнечная вспышка): сначала предупреждение, потом недолгий урон тем, кто вне
-- транспорта. События не трогают постройки — фабрика работает как прежде.
-- Событие с эффектом (def.effect) не создаёт места: оно на время меняет обстановку на всей
-- поверхности через remote-функцию мода планеты (затишье бури, прохлада) и сообщает о конце.

local diary = require("scripts.diary")
local notify = require("scripts.notify")
local sap_forces = require("sap_forces")

local planet_events = {}

planet_events.TICK_INTERVAL = 1793
local SITE_LIFETIME = 30 * 60 * 60
local SITE_MIN, SITE_MAX = 100, 260 -- расстояние места события от постройки игроков
local SITE_ENTITY = "sap-event-cache"
local BASE_TYPES = { "assembling-machine", "furnace", "mining-drill", "lab", "radar", "roboport" }

-- mod-data .data отдаёт копию таблицы при каждом обращении — читаем один раз.
local registry_cache
local function registry()
  if not registry_cache then
    local proto = prototypes.mod_data["sap-planet-events"]
    registry_cache = proto and proto.data or {}
  end
  return registry_cache
end

local function state()
  storage.planet_events = storage.planet_events or { next = {}, sites = {}, hazards = {} }
  storage.planet_events.effects = storage.planet_events.effects or {}
  return storage.planet_events
end

local function enabled()
  local setting = settings.global["sap-planet-events"]
  return setting == nil or setting.value
end

local function surface_of(def)
  if def.surface then return game.get_surface(def.surface) end
  local planet = game.planets[def.planet]
  return planet and planet.surface
end

local function schedule(name, def)
  local min, max = def.interval and def.interval[1] or 45, def.interval and def.interval[2] or 90
  state().next[name] = game.tick + math.random(min, max) * 3600
end

--- Случайная постройка любой команды игроков на поверхности (центр базы для места события)
--- и её команда. Выбор по всем постройкам всех команд, а не по первой найденной команде.
local function base_on(surface)
  local anchor = sap_forces.random_entity(surface, { type = BASE_TYPES })
  if anchor then return anchor.force, anchor end
  return nil
end

--- Все команды игроков, у которых есть постройки на поверхности.
local function forces_with_base(surface)
  local list = {}
  for _, force in pairs(sap_forces.player_forces()) do
    if surface.count_entities_filtered({ force = force, type = BASE_TYPES, limit = 1 }) > 0 then
      list[#list + 1] = force
    end
  end
  return list
end

local function gps(surface, p)
  return string.format("[gps=%d,%d,%s]", math.floor(p.x), math.floor(p.y), surface.name)
end

--- Событие с эффектом на всю поверхность: вызвать функцию мода планеты, сообщить всем
--- командам с базой там, запомнить, когда сообщить о конце.
local function start_effect(name, def, surface)
  local forces = forces_with_base(surface)
  if #forces == 0 then return nil end
  local effect = def.effect
  local ticks = (effect.seconds or 300) * 60
  local interface = remote.interfaces[effect.interface]
  if not (interface and interface[effect.call]) then return nil end
  remote.call(effect.interface, effect.call, ticks)
  local indices = {}
  for _, force in pairs(forces) do
    indices[#indices + 1] = force.index
    notify.force(force, { "sap-events." .. name .. "-start", math.floor(ticks / 3600) }, notify.IMPORTANT)
    diary.add(force, "event-" .. name)
  end
  table.insert(state().effects, { name = name, until_tick = game.tick + ticks, forces = indices })
  return { name = name, surface = surface.name, effect = true }
end

local function update_effects(s)
  for i = #s.effects, 1, -1 do
    local e = s.effects[i]
    if game.tick >= e.until_tick then
      for _, index in pairs(e.forces) do
        local force = game.forces[index]
        if force and force.valid then notify.force(force, { "sap-events." .. e.name .. "-end" }, notify.IMPORTANT) end
      end
      table.remove(s.effects, i)
    end
  end
end

--- Запускает событие сейчас. Возвращает место события (или описание эффекта) либо nil
--- (нет базы на поверхности).
function planet_events.start(name)
  local def = registry()[name]
  if not def then return nil end
  local surface = surface_of(def)
  if not surface then return nil end
  if def.effect then return start_effect(name, def, surface) end
  local force, anchor = base_on(surface)
  if not force then return nil end
  -- Несколько попыток: на случайной карте рядом бывает вода, скалы или чужая руда.
  -- Для залежи выбирается место, где меньше всего чужой руды.
  local position, best
  for _ = 1, 10 do
    local angle = math.random() * 2 * math.pi
    local distance = SITE_MIN + math.random() * (SITE_MAX - SITE_MIN)
    local target = { x = anchor.position.x + math.cos(angle) * distance, y = anchor.position.y + math.sin(angle) * distance }
    surface.request_to_generate_chunks(target, 1)
    surface.force_generate_chunk_requests()
    local candidate = surface.find_non_colliding_position(SITE_ENTITY, target, 32, 1)
    if candidate then
      local crowd = def.deposit and surface.count_entities_filtered({ type = "resource", position = candidate,
                                                                      radius = (def.deposit.radius or 4) + 1 }) or 0
      if not best or crowd < best then position, best = candidate, crowd end
      if crowd == 0 then break end
    end
  end
  if not position then return nil end
  local site = { name = name, surface = surface.name, position = position, expires = game.tick + SITE_LIFETIME,
                 force = force.index }
  if def.loot then
    local cache = surface.create_entity({ name = SITE_ENTITY, position = position, force = "neutral" })
    if cache then
      cache.destructible = false
      local inventory = cache.get_inventory(defines.inventory.chest)
      for _, l in pairs(def.loot) do
        if prototypes.item[l[1]] then inventory.insert({ name = l[1], count = l[2] }) end
      end
      site.cache = cache
    end
  end
  if def.guards and prototypes.entity[def.guards[1]] then
    for i = 1, def.guards[2] or 1 do
      local a = i * 2 * math.pi / (def.guards[2] or 1)
      local gpos = surface.find_non_colliding_position(def.guards[1],
        { position.x + math.cos(a) * 8, position.y + math.sin(a) * 8 }, 10, 1)
      if gpos then surface.create_entity({ name = def.guards[1], position = gpos, force = "enemy" }) end
    end
  end
  if def.deposit and prototypes.entity[def.deposit.resource] then
    local r = def.deposit.radius or 4
    for dx = -r, r do
      for dy = -r, r do
        if dx * dx + dy * dy <= r * r then
          local p = { position.x + dx, position.y + dy }
          if surface.count_entities_filtered({ type = "resource", position = p, radius = 0.5, limit = 1 }) == 0 then
            surface.create_entity({ name = def.deposit.resource, position = p, amount = def.deposit.amount or 2000 })
          end
        end
      end
    end
  end
  force.chart(surface, { { position.x - 16, position.y - 16 }, { position.x + 16, position.y + 16 } })
  site.tag_pending = true
  table.insert(state().sites, site)
  notify.force(force, { "sap-events." .. name .. "-start", gps(surface, position) }, notify.IMPORTANT)
  diary.add(force, "event-" .. name)
  if def.hazard then
    table.insert(state().hazards, { surface = surface.name, until_tick = game.tick + (def.hazard.seconds or 60) * 60,
                                    damage = def.hazard.damage or 4, type = def.hazard.type or "fire" })
  end
  return site
end

local function warn(name, def)
  -- Опасность бьёт всех на поверхности, поэтому предупреждаются все команды с базой там.
  local surface = surface_of(def)
  local forces = surface and forces_with_base(surface) or {}
  if #forces == 0 then return false end
  for _, force in pairs(forces) do
    notify.force(force, { "sap-events." .. name .. "-warning", def.warning }, notify.CRITICAL)
  end
  return true
end

local function update_sites(s)
  for i = #s.sites, 1, -1 do
    local site = s.sites[i]
    local surface = game.get_surface(site.surface)
    local force = game.forces[site.force]
    if site.tag_pending and surface and force and force.is_chunk_charted(surface,
        { math.floor(site.position.x / 32), math.floor(site.position.y / 32) }) then
      local ok, tag = pcall(force.add_chart_tag, surface, { position = site.position,
        icon = { type = "virtual", name = "signal-info" } })
      site.tag = ok and tag or nil
      site.tag_pending = nil
    end
    if game.tick >= site.expires or not surface then
      if site.cache and site.cache.valid then site.cache.destroy() end
      if site.tag and site.tag.valid then site.tag.destroy() end
      table.remove(s.sites, i)
    end
  end
end

--- Опасность события: урон персонажам вне транспорта (раз в секунду, вызывается из on_hazard_tick).
function planet_events.on_hazard_tick()
  local s = state()
  for i = #s.hazards, 1, -1 do
    local h = s.hazards[i]
    if game.tick >= h.until_tick then
      table.remove(s.hazards, i)
    else
      for _, player in pairs(game.connected_players) do
        local c = player.character
        if c and c.valid and player.surface.name == h.surface and not player.vehicle then
          c.damage(h.damage, "neutral", h.type)
        end
      end
    end
  end
end

function planet_events.on_tick()
  local s = state()
  update_sites(s)
  update_effects(s)
  if not enabled() then return end
  for name, def in pairs(registry()) do
    if not s.next[name] then
      schedule(name, def)
    elseif def.warning and not (s.warned and s.warned[name]) and game.tick >= s.next[name] - def.warning * 60 then
      s.warned = s.warned or {}
      if warn(name, def) then s.warned[name] = true else schedule(name, def) end
    elseif game.tick >= s.next[name] then
      planet_events.start(name)
      if s.warned then s.warned[name] = nil end
      schedule(name, def)
    end
  end
end

--- Все события для справочника: { name, planet, interval = {min, max}, def, remaining }
--- по планетам и именам. remaining — сколько тиков ещё идёт передышка (0, если не идёт).
function planet_events.catalog()
  local list = {}
  local s = state()
  for name, def in pairs(registry()) do
    local remaining = 0
    for _, e in pairs(s.effects) do
      if e.name == name then remaining = math.max(remaining, e.until_tick - game.tick) end
    end
    list[#list + 1] = {
      name = name, planet = def.planet, def = def, remaining = remaining,
      interval = { def.interval and def.interval[1] or 45, def.interval and def.interval[2] or 90 },
    }
  end
  table.sort(list, function(a, b)
    if a.planet ~= b.planet then return a.planet < b.planet end
    return a.name < b.name
  end)
  return list
end

planet_events.SITE_LIFETIME = SITE_LIFETIME
planet_events.enabled = enabled

--- Для тестов: действующие эффекты событий.
function planet_events.effects()
  return state().effects
end

--- Для тестов: активные места событий.
function planet_events.sites()
  return state().sites
end

return planet_events
