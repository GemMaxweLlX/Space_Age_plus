-- Подземелья древней расы: одно на планету, своя генерация для каждой планеты.
--
-- Вход ставится рядом с каждым хранилищем древней расы; все входы планеты ведут в одно
-- подземелье, выход возвращает туда, откуда игрок вошёл. Подземелье — отдельная поверхность:
-- залы, соединённые коридорами (стиль зависит от планеты), двери с замками двух видов
-- (энергетический — сжечь топливо; ключевой — ключ с Хранителя в предыдущем зале), стражи,
-- тайники с инопланетными картами (качество растёт с глубиной) и древнее ядро в последнем зале.

local diary = require("scripts.diary")
local chat = require("scripts.notify")
local sap_settings = require("sap_settings")
local cores = require("scripts.cores")
local ancients = require("scripts.ancients")

local dungeon = {}

--- Вызывается, когда древнее ядро забрано из последнего зала: (force, planet). Задаёт control.lua.
dungeon.on_core_taken = nil
--- События подземелий для дневника и достижений: (kind, force, planet, player?). Задаёт control.lua.
--- kind: door, warden, trap, keeper, death, expedition.
dungeon.on_event = nil

--- Команды игроков на поверхности (или команда player, если там никого).
local function forces_on(surface)
  local forces = {}
  for _, player in pairs(game.connected_players) do
    if surface and player.surface == surface then forces[player.force.name] = player.force end
  end
  if next(forces) == nil then forces.player = game.forces.player end
  return forces
end

local function notify(kind, planet, surface, player)
  if not dungeon.on_event then return end
  if player then
    dungeon.on_event(kind, player.force, planet, player)
  else
    for _, force in pairs(forces_on(surface)) do dungeon.on_event(kind, force, planet) end
  end
end

dungeon.TICK_INTERVAL = 60

local ENTRANCE, EXIT = "sap-dungeon-entrance", "sap-dungeon-exit"
local DOOR, POWER_LOCK, KEY_LOCK = "sap-ancient-door", "sap-ancient-power-lock", "sap-ancient-key-lock"
local CACHE, KEEPER, KEY, TOKEN = "sap-ancient-cache", "sap-ancient-keeper", "sap-ancient-key", "sap-ancient-lock-token"
local TRAP, WARDEN = "sap-ancient-trap", "sap-ancient-warden"
local FRAME = "sap_dungeon_frame"
dungeon.TRAP_INTERVAL = 10
-- Ловушки по стилю: урон и эффект.
local TRAPS = { grid = "electric", chain = "fire", ring = "electric", flooded = "poison", cave = "frost" }
local TRAP_COOLDOWN = 120
local TRAP_DAMAGE = { electric = 80, fire = 60, poison = 25, frost = 40 }
local QUALITY = { "normal", "uncommon", "rare", "epic", "legendary" }
local SIZES = { small = 1, normal = 2, large = 3 }
local GUARDIANS = { few = 0.5, normal = 1, many = 2 }
local GUARANTEED_MIN, GUARANTEED_MAX = 150, 250 -- гарантированный вход планеты: расстояние от центра
local CORRIDOR = 1 -- полуширина коридора (ширина 3)

-- Оформление и стиль генерации по планетам.
local THEMES = {
  nauvis = { style = "grid", floor = "refined-concrete", accent = "hazard-concrete-left",
             guardians = { "medium-biter", "big-spitter", "big-biter" } },
  vulcanus = { style = "chain", floor = "volcanic-smooth-stone", hazard = "lava",
               guardians = { "sap-scorch", "sap-magmar", "medium-biter", "big-biter" } },
  fulgora = { style = "ring", floor = "fulgoran-paving", accent = "fulgoran-machinery",
              guardians = { "sap-sentinel", "sap-disruptor", "medium-biter", "big-biter" } },
  gleba = { style = "flooded", floor = "midland-turquoise-bark", hazard = "water",
            guardians = { "small-strafer-pentapod", "medium-strafer-pentapod" } },
  aquilo = { style = "cave", floor = "snow-flat", accent = "snow-crests",
             guardians = { "sap-frost", "sap-stalagmite", "medium-biter", "big-biter" } },
}
THEMES.solaris = { style = "chain", floor = "volcanic-smooth-stone", hazard = "lava",
                   guardians = { "sap-scorch", "sap-magmar" } }
THEMES.echaris = { style = "ring", floor = "fulgoran-paving", accent = "fulgoran-machinery",
                   guardians = { "sap-sentinel", "sap-disruptor", "sap-stormbringer" } }
THEMES.aquara = { style = "flooded", floor = "midland-turquoise-bark", hazard = "water",
                  guardians = { "sap-ripple", "sap-surf" } }
THEMES.nivar = { style = "cave", floor = "snow-flat", accent = "snow-crests",
                 guardians = { "sap-frost", "sap-stalagmite", "sap-blizzard" } }
THEMES["nivar-caves"] = THEMES.nivar

local function enabled()
  return sap_settings.get("sap-dungeons-enabled") ~= false
end

local function state()
  storage.dungeons = storage.dungeons or { planets = {}, doors = {}, returns = {} }
  return storage.dungeons
end

local function theme_of(planet)
  local registered = prototypes.mod_data["sap-dungeon-themes"]
  local source = (registered and registered.data[planet]) or THEMES[planet] or THEMES.nauvis
  -- Тема другого мода могла назвать несуществующие плитки: такие заменяются плитками Наувиса.
  local function tile(name, fallback)
    if name and prototypes.tile[name] then return name end
    return fallback
  end
  local t = {
    style = source.style or "grid", trap = source.trap,
    floor = tile(source.floor, THEMES.nauvis.floor),
    accent = tile(source.accent, nil), hazard = tile(source.hazard, nil),
  }
  local guardians = {}
  for _, name in pairs(source.guardians or {}) do
    if prototypes.entity[name] then guardians[#guardians + 1] = name end
  end
  if #guardians == 0 then guardians = { "medium-biter" } end
  return t, guardians
end

-- Раскладки --------------------------------------------------------------------------
-- Каждая возвращает залы { x, y, half, round } и рёбра { a, b } (индексы залов); зал 1 — вход.

local function room(rng, x, y, round)
  return { x = x, y = y, half = rng(8, 11), round = round }
end

local function grid_layout(rng, size)
  local n = size + 1 -- сетка 2×2, 3×3 или 4×4
  local rooms, index, edges = {}, {}, {}
  for gx = 0, n - 1 do
    for gy = 0, n - 1 do
      rooms[#rooms + 1] = room(rng, gx * 44, gy * 44)
      index[gx .. "," .. gy] = #rooms
    end
  end
  -- Остовное дерево случайным обходом в глубину от входа.
  local visited, stack = { ["0,0"] = true }, { { 0, 0 } }
  while #stack > 0 do
    local cell = stack[#stack]
    local options = {}
    for _, d in pairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
      local nx, ny = cell[1] + d[1], cell[2] + d[2]
      if nx >= 0 and nx < n and ny >= 0 and ny < n and not visited[nx .. "," .. ny] then
        options[#options + 1] = { nx, ny }
      end
    end
    if #options == 0 then
      table.remove(stack)
    else
      local next_cell = options[rng(1, #options)]
      visited[next_cell[1] .. "," .. next_cell[2]] = true
      edges[#edges + 1] = { index[cell[1] .. "," .. cell[2]], index[next_cell[1] .. "," .. next_cell[2]] }
      stack[#stack + 1] = next_cell
    end
  end
  return rooms, edges
end

local function chain_layout(rng, size)
  local rooms, edges = {}, {}
  for i = 0, 1 + 2 * size do -- 4, 6 или 8 залов
    rooms[#rooms + 1] = room(rng, i * 44, rng(-12, 12))
    if i > 0 then edges[#edges + 1] = { i, i + 1 } end
  end
  return rooms, edges
end

local function ring_layout(rng, size)
  local count = 2 + 2 * size -- 4, 6 или 8 залов в кольце
  local rooms, edges = {}, {}
  for i = 0, count - 1 do
    local angle = i / count * 2 * math.pi
    rooms[#rooms + 1] = room(rng, math.floor(math.cos(angle) * 64), math.floor(math.sin(angle) * 64))
    if i > 0 then edges[#edges + 1] = { i, i + 1 } end
  end
  rooms[#rooms + 1] = room(rng, 0, 0)
  rooms[#rooms].half = 13
  edges[#edges + 1] = { count, count + 1 } -- центр — самый глубокий зал, вход в него с дальнего конца кольца
  return rooms, edges
end

local function cave_layout(rng, size)
  local rooms, edges = { room(rng, 0, 0, true) }, {}
  local tries = 0
  while #rooms < 2 + 2 * size + (size == 3 and 2 or 1) and tries < 300 do
    tries = tries + 1
    local from = rng(1, #rooms)
    local angle = rng() * 2 * math.pi
    local x = rooms[from].x + math.floor(math.cos(angle) * 42)
    local y = rooms[from].y + math.floor(math.sin(angle) * 42)
    local free = true
    for _, r in pairs(rooms) do
      if (r.x - x) ^ 2 + (r.y - y) ^ 2 < 36 ^ 2 then free = false break end
    end
    if free then
      rooms[#rooms + 1] = room(rng, x, y, true)
      edges[#edges + 1] = { from, #rooms }
    end
  end
  return rooms, edges
end

local LAYOUTS = { grid = grid_layout, chain = chain_layout, ring = ring_layout, flooded = grid_layout, cave = cave_layout }

local function depths(rooms, edges)
  local adjacent = {}
  for i = 1, #rooms do adjacent[i] = {} end
  for _, e in pairs(edges) do
    table.insert(adjacent[e[1]], e[2])
    table.insert(adjacent[e[2]], e[1])
  end
  local depth, queue = { [1] = 0 }, { 1 }
  local parent = {}
  while #queue > 0 do
    local current = table.remove(queue, 1)
    for _, n in pairs(adjacent[current]) do
      if depth[n] == nil then
        depth[n] = depth[current] + 1
        parent[n] = current
        queue[#queue + 1] = n
      end
    end
  end
  return depth, parent
end

-- Плитки --------------------------------------------------------------------------------

-- Плитки хранятся по числовому ключу (быстрее строк): ключ = (x + OFFSET) * SPAN + (y + OFFSET).
local OFFSET, SPAN = 4096, 8192
local function carve(tiles, x, y, name) tiles[(x + OFFSET) * SPAN + y + OFFSET] = name end

local function in_room(r, x, y)
  if r.round then return (x - r.x) ^ 2 + (y - r.y) ^ 2 <= r.half ^ 2 end
  return math.abs(x - r.x) <= r.half and math.abs(y - r.y) <= r.half
end

local function paint_room(tiles, r, theme, rng, style)
  for x = r.x - r.half, r.x + r.half do
    for y = r.y - r.half, r.y + r.half do
      if in_room(r, x, y) then
        local edge = not in_room(r, x + 1, y) or not in_room(r, x - 1, y) or not in_room(r, x, y + 1)
          or not in_room(r, x, y - 1)
        local name = theme.floor
        if edge and theme.accent then name = theme.accent end
        if style == "flooded" and math.max(math.abs(x - r.x), math.abs(y - r.y)) > r.half - 3 then name = theme.hazard end
        carve(tiles, x, y, name)
      end
    end
  end
  -- Лавовое озеро в углу зала (стиль «цепочка»).
  if style == "chain" and theme.hazard then
    local cx = r.x + (rng() < 0.5 and -1 or 1) * (r.half - 4)
    local cy = r.y + (rng() < 0.5 and -1 or 1) * (r.half - 4)
    for x = cx - 2, cx + 2 do
      for y = cy - 2, cy + 2 do
        if (x - cx) ^ 2 + (y - cy) ^ 2 <= 5 then carve(tiles, x, y, theme.hazard) end
      end
    end
  end
end

local function strip(tiles, x0, y0, x1, y1, theme)
  for x = math.min(x0, x1), math.max(x0, x1) do
    for y = math.min(y0, y1), math.max(y0, y1) do carve(tiles, x, y, theme.floor) end
  end
end

--- Коридор от родительского зала к дочернему. Последний отрезок входит в дочерний зал по прямой;
--- на нём, сразу за стеной зала, стоит дверь. Возвращает позицию двери.
local function paint_corridor(tiles, parent, child, theme)
  local dx, dy = child.x - parent.x, child.y - parent.y
  if math.abs(dy) > child.half + 3 then
    -- Вход сверху/снизу: по горизонтали от родителя, затем по вертикали в зал.
    strip(tiles, parent.x, parent.y - CORRIDOR, child.x, parent.y + CORRIDOR, theme)
    strip(tiles, child.x - CORRIDOR, parent.y, child.x + CORRIDOR, child.y, theme)
    local s = dy > 0 and 1 or -1
    return { x = child.x + 0.5, y = child.y - s * (child.half + 2) + 0.5 }
  end
  -- Вход сбоку: по вертикали внутри родителя, затем по горизонтали в зал.
  strip(tiles, parent.x - CORRIDOR, parent.y, parent.x + CORRIDOR, child.y, theme)
  strip(tiles, parent.x, child.y - CORRIDOR, child.x, child.y + CORRIDOR, theme)
  local s = dx > 0 and 1 or -1
  return { x = child.x - s * (child.half + 2) + 0.5, y = child.y + 0.5 }
end

-- Создание ---------------------------------------------------------------------------------

local function place(surface, name, x, y, force, radius)
  local position = surface.find_non_colliding_position(name, { x, y }, radius or 6, 0.5)
  if not position then return nil end
  local e = surface.create_entity({ name = name, position = position, force = force or "neutral" })
  return e
end

local function fill_cache(cache, depth, final, planet, run)
  local inventory = cache.get_inventory(defines.inventory.chest)
  local bonus = (final and 2 or 0) + math.min(2, run or 0)
  local quality = QUALITY[math.min(#QUALITY, depth + bonus)]
  local count = final and (2 + math.min(2, run or 0)) or 1
  inventory.insert({ name = "sap-data-card-alien", count = count, quality = quality })
  inventory.insert({ name = "sap-alien-data", count = count })
  inventory.insert({ name = "sap-ancient-relic", count = final and 5 or 2 })
  if final and planet then
    -- Ядро — только в первой экспедиции; знак планеты и фрагмент записи — в каждой.
    if (run or 0) == 0 then inventory.insert({ name = cores.item_of(planet), count = 1 }) end
    local glyph = ancients.glyph_of(planet)
    if glyph then inventory.insert({ name = glyph, count = 1 }) end
    inventory.insert({ name = "sap-ancient-fragment", count = 1 })
  end
end

local function seed_for(planet)
  local h = 7
  for i = 1, #planet do h = (h * 31 + string.byte(planet, i)) % 2147483647 end
  return (game.default_map_gen_settings.seed + h) % 4294967295
end

--- Создаёт подземелье планеты (если ещё нет). Возвращает его запись.
function dungeon.generate(planet)
  local s = state()
  if s.planets[planet] then return s.planets[planet] end
  s.runs = s.runs or {}
  s.by_surface = s.by_surface or {}
  local run = s.runs[planet] or 0 -- 0 — первая экспедиция (с ядром), дальше — повторные ради добычи
  local theme, guardians = theme_of(planet)
  local generator = game.create_random_generator((seed_for(planet) + run * 104729) % 4294967295)
  local rng = function(a, b) if a then return generator(a, b) end return generator() end

  local size = SIZES[sap_settings.get("sap-dungeon-size")] or 2
  local rooms, edges = (LAYOUTS[theme.style] or grid_layout)(rng, size)
  local depth, parent = depths(rooms, edges)

  -- Без автоплейса: всё вне вырезанных залов — пустота (out-of-map), без врагов и ресурсов.
  local none = { treat_missing_as_default = false, settings = {} }
  local surface_name = "sap-dungeon-" .. planet .. (run > 0 and ("-" .. run) or "")
  s.by_surface[surface_name] = planet
  local surface = game.create_surface(surface_name, {
    default_enable_all_autoplace_controls = false,
    autoplace_settings = { tile = none, entity = none, decorative = none },
    no_enemies_mode = false, peaceful_mode = false,
  })
  surface.freeze_daytime = true
  surface.daytime = 0.35
  local minx, miny, maxx, maxy = 0, 0, 0, 0
  for _, r in pairs(rooms) do
    minx, maxx = math.min(minx, r.x - r.half), math.max(maxx, r.x + r.half)
    miny, maxy = math.min(miny, r.y - r.half), math.max(maxy, r.y + r.half)
  end
  -- Генерируем чанки, накрывающие подземелье с запасом, и заливаем их целиком: вне залов пустота.
  local cx0, cy0 = math.floor((minx - 20) / 32), math.floor((miny - 20) / 32)
  local cx1, cy1 = math.floor((maxx + 20) / 32), math.floor((maxy + 20) / 32)
  for cx = cx0, cx1 do
    for cy = cy0, cy1 do surface.request_to_generate_chunks({ cx * 32 + 16, cy * 32 + 16 }, 0) end
  end
  surface.force_generate_chunk_requests()

  local tiles = {}
  for _, r in pairs(rooms) do paint_room(tiles, r, theme, rng, theme.style) end
  local doors_at = {}
  for i = 2, #rooms do
    if parent[i] then doors_at[i] = paint_corridor(tiles, rooms[parent[i]], rooms[i], theme) end
  end
  local list, n = {}, 0
  for x = cx0 * 32, cx1 * 32 + 31 do
    local base = (x + OFFSET) * SPAN + OFFSET
    for y = cy0 * 32, cy1 * 32 + 31 do
      n = n + 1
      list[n] = { name = tiles[base + y] or "out-of-map", position = { x, y } }
    end
  end
  surface.set_tiles(list, false, false, false, false)

  local record = { surface = surface.name, start = { x = rooms[1].x, y = rooms[1].y + 3 }, rooms = #rooms,
                   chunks = { cx0, cy0, cx1, cy1 }, planet = planet, run = run }
  s.planets[planet] = record

  local exit = place(surface, EXIT, rooms[1].x, rooms[1].y - 3)
  if exit then exit.destructible = false end
  -- Загадка: архив в первом зале открывается знаком другой планеты.
  ancients.place_archive(record, surface, place, rooms[1])

  local deepest, deepest_room = 0, 1
  for i, r in pairs(rooms) do
    if depth[i] > deepest then deepest, deepest_room = depth[i], i end
    if i > 1 then
      local d = depth[i]
      local multiplier = GUARDIANS[sap_settings.get("sap-dungeon-guardians")] or 1
      for _ = 1, math.max(1, math.floor((d + 1) * multiplier + 0.5)) do
        place(surface, guardians[rng(1, #guardians)], r.x + rng(-r.half + 3, r.half - 3), r.y + rng(-r.half + 3, r.half - 3),
              "enemy", 8)
      end
      local cache = place(surface, CACHE, r.x, r.y)
      if cache then
        cache.destructible = false
        fill_cache(cache, d, false, nil, run)
      end
    end
  end
  -- Самый глубокий зал: Смотритель и древние стражи. Тайник (ядро и лучшие карты) появляется,
  -- когда Смотритель погибнет (dungeon.on_tick).
  local final = rooms[deepest_room]
  record.final_pos = { x = final.x + 3, y = final.y + 3 }
  record.final_depth = deepest
  record.boss = place(surface, WARDEN, final.x, final.y - 4, "enemy", 10)
  for _ = 1, 2 do place(surface, "sap-alien-guardian", final.x + rng(-6, 6), final.y + rng(-6, 6), "enemy", 8) end

  -- Ловушки: в коридорах и залах (кроме первого), вид — по стилю планеты.
  local trap_kind = theme.trap or TRAPS[theme.style] or "electric"
  record.trap_kind = trap_kind
  -- Ловушки не ближе 3 клеток друг к другу: иначе один шаг задевает две сразу.
  local function put_trap(x, y)
    if surface.count_entities_filtered({ name = TRAP, position = { x + 0.5, y + 0.5 }, radius = 3, limit = 1 }) > 0 then return end
    surface.create_entity({ name = TRAP, position = { x + 0.5, y + 0.5 }, force = "neutral" }).destructible = false
  end
  for i, r in pairs(rooms) do
    if i > 1 then
      for _ = 1, size do
        local tx, ty = r.x + rng(-r.half + 2, r.half - 2), r.y + rng(-r.half + 2, r.half - 2)
        if in_room(r, tx, ty) then put_trap(tx, ty) end
      end
      local p = rooms[parent[i]]
      if p then
        local mx, my = math.floor((p.x + r.x) / 2), p.y
        if math.abs(r.y - p.y) > r.half + 3 then mx, my = r.x, math.floor((p.y + r.y) / 2) end
        if surface.get_tile(mx, my).name ~= "out-of-map" then put_trap(mx, my) end
      end
    end
  end

  -- Двери: на входе в каждый зал глубже второго; замок — в предыдущем зале.
  for i, r in pairs(rooms) do
    if depth[i] >= 2 or (i == deepest_room and depth[i] >= 1) then
      local p = rooms[parent[i]]
      local pos = doors_at[i]
      local door = surface.create_entity({ name = DOOR, position = pos, force = "neutral" })
      if door then
        door.destructible = false
        -- Дверь в последний зал — двойная: нужны и энергия, и ключ.
        local kind = i == deepest_room and "double" or (depth[i] % 2 == 0 and "power" or "key")
        -- Замок — в предыдущем зале, ближе к двери.
        local dx, dy = r.x - p.x, r.y - p.y
        local len = math.max(1, math.sqrt(dx * dx + dy * dy))
        local lx, ly = p.x + dx / len * (p.half - 4), p.y + dy / len * (p.half - 4)
        local function lock_at(name, x, y)
          local lock = place(surface, name, x, y, "neutral", 8)
          if lock then
            lock.destructible = false
            lock.minable_flag = false
          end
          return lock
        end
        local lock, lock2
        if kind == "double" then
          lock = lock_at(POWER_LOCK, lx - dy / len * 4, ly + dx / len * 4)
          lock2 = lock_at(KEY_LOCK, lx + dy / len * 4, ly - dx / len * 4)
        else
          lock = lock_at(kind == "power" and POWER_LOCK or KEY_LOCK, lx, ly)
        end
        if kind ~= "power" then
          place(surface, KEEPER, p.x + rng(-4, 4), p.y + rng(-4, 4), "enemy", 8)
        end
        s.doors[#s.doors + 1] = { door = door, lock = lock, lock2 = lock2, kind = kind, planet = planet }
      end
    end
  end
  record.deepest = deepest
  record.doors = 0
  for _, d in pairs(s.doors) do if d.planet == planet then record.doors = record.doors + 1 end end
  return record
end

--- Чанки подземелья за пределами заготовленной области — пустота.
function dungeon.on_chunk_generated(event)
  local surface = event.surface
  if string.sub(surface.name, 1, 12) ~= "sap-dungeon-" then return end
  local s = state()
  local planet = s.by_surface and s.by_surface[surface.name] or string.sub(surface.name, 13)
  local record = s.planets[planet]
  local p = event.position
  if record and record.chunks then
    local c = record.chunks
    if p.x >= c[1] and p.x <= c[3] and p.y >= c[2] and p.y <= c[4] then return end
  end
  local list, n = {}, 0
  for x = p.x * 32, p.x * 32 + 31 do
    for y = p.y * 32, p.y * 32 + 31 do
      n = n + 1
      list[n] = { name = "out-of-map", position = { x, y } }
    end
  end
  surface.set_tiles(list, false, false, false, false)
end

-- Двери ---------------------------------------------------------------------------------

local function check_cores(s)
  for planet, record in pairs(s.planets) do
    local cache = record.final_cache
    if cache and not record.core_taken and (record.run or 0) == 0
        and (not cache.valid or cache.get_inventory(defines.inventory.chest).get_item_count(record.core_item or "sap-ancient-core") == 0) then
      record.core_taken = true
      for _, force in pairs(forces_on(game.get_surface(record.surface))) do
        if dungeon.on_core_taken then dungeon.on_core_taken(force, planet) end
        local pedestal = force.technologies["sap-ancient-pedestal"]
        if pedestal and not pedestal.researched then force.script_trigger_research("sap-ancient-pedestal") end
      end
    end
  end
end

--- Команды игроков (для меток на карте).
local function player_forces()
  local list = {}
  for _, force in pairs(game.forces) do
    if #force.players > 0 or force.name == "player" then list[#list + 1] = force end
  end
  return list
end

--- Метка входа на карте: ставится каждой команде, как только она разведает это место
--- (метку на неразведанной карте игра не принимает, поэтому — очередь, см. update_tags).
function dungeon.mark_entrance(entrance)
  local s = state()
  s.tags = s.tags or {}
  for _, force in pairs(player_forces()) do
    s.tags[#s.tags + 1] = { entrance = entrance, force = force.index }
  end
end

local function update_tags(s)
  for i = #(s.tags or {}), 1, -1 do
    local t = s.tags[i]
    local force = game.forces[t.force]
    local e = t.entrance
    if not (force and e and e.valid) then
      table.remove(s.tags, i)
    else
      local p = e.position
      if force.is_chunk_charted(e.surface, { math.floor(p.x / 32), math.floor(p.y / 32) }) then
        local area = { { p.x - 2, p.y - 2 }, { p.x + 2, p.y + 2 } }
        if #force.find_chart_tags(e.surface, area) == 0 then
          force.add_chart_tag(e.surface, { position = p, icon = { type = "entity", name = ENTRANCE } })
        end
        table.remove(s.tags, i)
      end
    end
  end
end

--- Гарантированный вход: у каждой планеты, куда пришёл игрок, есть хотя бы один вход
--- (в 150–250 клетках от центра), даже если хранилищ нет (например, скрытое дерево выключено).
function dungeon.ensure_entrance(surface)
  local s = state()
  s.ensured = s.ensured or {}
  local key = surface.name
  if s.ensured[key] or not surface.planet or not enabled() then return end
  s.ensured[key] = true
  local entrance
  for tries = 1, 8 do
    local generator = game.create_random_generator((seed_for(key) + tries * 7919) % 4294967295)
    local angle = generator() * 2 * math.pi
    local distance = GUARANTEED_MIN + generator() * (GUARANTEED_MAX - GUARANTEED_MIN)
    local target = { math.floor(math.cos(angle) * distance), math.floor(math.sin(angle) * distance) }
    surface.request_to_generate_chunks(target, 1)
    surface.force_generate_chunk_requests()
    entrance = dungeon.place_entrance(surface, target)
    if entrance then break end
  end
  s.guaranteed = s.guaranteed or {}
  s.guaranteed[key] = entrance
  if entrance then
    -- Гарантированный вход сразу виден на карте, а игроки получают ссылку на него.
    local p = entrance.position
    for _, force in pairs(player_forces()) do
      force.chart(surface, { { p.x - 16, p.y - 16 }, { p.x + 16, p.y + 16 } })
      chat.force(force, { "sap-dungeon.entrance-found", { "space-location-name." .. surface.planet.name },
                    string.format("[gps=%d,%d,%s]", math.floor(p.x), math.floor(p.y), surface.name) }, chat.IMPORTANT)
    end
  end
end

function dungeon.on_tick()
  local s = state()
  for _, player in pairs(game.connected_players) do
    local surface = player.surface
    if surface.planet and not (s.ensured and s.ensured[surface.name]) then dungeon.ensure_entrance(surface) end
  end
  check_cores(s)
  update_tags(s)
  for i = #s.doors, 1, -1 do
    local d = s.doors[i]
    local open = false
    if not (d.door and d.door.valid) then
      table.remove(s.doors, i)
    elseif d.lock and d.lock.valid then
      if d.kind == "power" then
        open = d.lock.get_output_inventory().get_item_count(TOKEN) > 0
      elseif d.kind == "double" then
        local powered = d.lock.get_output_inventory().get_item_count(TOKEN) > 0
        local inventory = d.lock2 and d.lock2.valid and d.lock2.get_inventory(defines.inventory.chest)
        if powered and inventory and inventory.get_item_count(KEY) > 0 then
          inventory.remove({ name = KEY, count = 1 })
          d.lock2.disabled_by_script = true
          open = true
        end
      else
        local inventory = d.lock.get_inventory(defines.inventory.chest)
        if inventory.get_item_count(KEY) > 0 then
          inventory.remove({ name = KEY, count = 1 })
          open = true
        end
      end
      if open then
        local door_surface = d.door.surface
        d.door.destroy()
        d.lock.disabled_by_script = true
        table.remove(s.doors, i)
        for _, force in pairs(forces_on(door_surface)) do force.print({ "sap-dungeon.door-opened" }) end
        notify("door", d.planet, door_surface)
      end
    end
  end
  -- Архивы: вставлен нужный знак — архив открылся.
  for planet, record in pairs(s.planets) do
    if record.glyph_lock and ancients.check_archive(record) then
      local surface = game.get_surface(record.surface)
      for _, force in pairs(forces_on(surface)) do force.print({ "sap-ancients.archive-opened" }) end
      notify("archive", planet, surface)
    end
  end
  -- Смотритель погиб — появляется тайник последнего зала.
  for planet, record in pairs(s.planets) do
    if record.final_pos and not record.final_cache and not (record.boss and record.boss.valid) then
      local surface = game.get_surface(record.surface)
      if surface then
        local cache = place(surface, CACHE, record.final_pos.x, record.final_pos.y, "neutral", 10)
        if cache then
          cache.destructible = false
          fill_cache(cache, record.final_depth or 1, true, planet, record.run or 0)
          record.final_cache = cache
          record.core_item = cores.item_of(planet)
          surface.print({ "sap-dungeon.warden-down" })
          notify("warden", planet, surface)
        end
      end
    end
  end
end

-- Ловушки ---------------------------------------------------------------------------------

local function trigger_trap(trap, character, kind)
  local surface, position = character.surface, character.position
  character.damage(TRAP_DAMAGE[kind] or 50, "neutral", kind == "frost" and "physical" or kind)
  pcall(function()
    if kind == "fire" then
      surface.create_entity({ name = "fire-flame", position = trap.position, force = "enemy" })
    elseif kind == "poison" then
      surface.create_entity({ name = "poison-cloud", position = trap.position, force = "enemy" })
    elseif kind == "frost" then
      surface.create_entity({ name = "slowdown-sticker", position = position, target = character })
    else
      surface.create_entity({ name = "explosion", position = trap.position })
    end
  end)
end

--- Каждые 10 тиков: персонажи на ловушках.
function dungeon.on_trap_tick()
  local s = state()
  if not s.by_surface then return end
  s.trap_cooldown = s.trap_cooldown or {}
  for _, player in pairs(game.connected_players) do
    local character = player.character
    if character and character.valid then
      local planet = s.by_surface[character.surface.name]
      local record = planet and s.planets[planet]
      if record then dungeon.step_on_traps(character, record) end
    end
  end
end

function dungeon.step_on_traps(character, record)
  local s = state()
  s.trap_cooldown = s.trap_cooldown or {}
  for _, trap in pairs(character.surface.find_entities_filtered({ name = TRAP, position = character.position, radius = 1 })) do
    local id = trap.unit_number or script.register_on_object_destroyed(trap)
    if (s.trap_cooldown[id] or 0) <= game.tick then
      s.trap_cooldown[id] = game.tick + TRAP_COOLDOWN
      trigger_trap(trap, character, record.trap_kind or "electric")
      if character.player then notify("trap", record.planet, nil, character.player) end
      return true
    end
  end
  return false
end

--- Повторная экспедиция: подземелье пройдено (ядро забрано) — его можно пересоздать с новой
--- раскладкой; в последнем зале вместо ядра — лучшие карты. Нельзя, пока внутри есть игроки.
function dungeon.can_reset(planet)
  local s = state()
  local record = s.planets[planet]
  if not (record and record.final_cache and (record.core_taken or (record.run or 0) > 0)) then return false end
  if (record.run or 0) > 0 and record.final_cache.valid
      and not record.final_cache.get_inventory(defines.inventory.chest).is_empty() then
    return false -- добыча прошлой повторной экспедиции ещё не забрана
  end
  -- Мешают только игроки в сети: вышедших из игры новая экспедиция поднимет на поверхность.
  local surface = game.get_surface(record.surface)
  for _, player in pairs(game.connected_players) do
    if surface and player.surface == surface then return false end
  end
  return true
end

function dungeon.reset(planet, player)
  if not dungeon.can_reset(planet) then return false end
  if player then notify("expedition", planet, nil, player) end
  local s = state()
  local record = s.planets[planet]
  for i = #s.doors, 1, -1 do
    if s.doors[i].planet == planet then table.remove(s.doors, i) end
  end
  local surface = game.get_surface(record.surface)
  if surface then
    for _, other in pairs(game.players) do
      if other.surface == surface then dungeon.leave(other) end
    end
    game.delete_surface(surface)
  end
  s.planets[planet] = nil
  s.runs = s.runs or {}
  s.runs[planet] = (record.run or 0) + 1
  return true
end

-- Вход и выход ----------------------------------------------------------------------------

function dungeon.place_entrance(surface, near)
  if not enabled() then return nil end
  local position = surface.find_non_colliding_position(ENTRANCE, near, 16, 1)
  if not position then return nil end
  local entrance = surface.create_entity({ name = ENTRANCE, position = position, force = "neutral" })
  if entrance then
    entrance.destructible = false
    dungeon.mark_entrance(entrance)
  end
  return entrance
end

local function planet_of(surface)
  return surface.planet and surface.planet.name or surface.name
end

function dungeon.enter(player, entrance)
  if state().sealed then
    player.print({ "sap-dungeon.sealed" })
    return
  end
  local planet = planet_of(entrance.surface)
  local record = dungeon.generate(planet)
  state().returns[player.index] = { surface = entrance.surface.name, position = entrance.position }
  local surface = game.get_surface(record.surface)
  local position = surface.find_non_colliding_position("character", record.start, 10, 0.5)
  player.opened = nil
  player.teleport(position, surface)
  player.print({ "sap-dungeon.entered" })
  diary.add(player.force, "story-dungeon")
  notify("enter", planet, nil, player)
end

function dungeon.leave(player)
  local back = state().returns[player.index]
  local surface = back and game.get_surface(back.surface) or game.surfaces.nauvis
  local near = back and back.position or { 0, 0 }
  local position = surface.find_non_colliding_position("character", near, 16, 0.5)
  player.opened = nil
  player.teleport(position or near, surface)
end

function dungeon.on_gui_opened(event)
  local entity = event.entity
  if entity and entity.valid and entity.name == "sap-ancient-glyph-lock" then
    local player = game.get_player(event.player_index)
    local record = state().planets[dungeon.planet_of_dungeon(entity.surface) or ""]
    if player then ancients.on_lock_opened(player, record) end
    return
  end
  if not (entity and entity.valid and (entity.name == ENTRANCE or entity.name == EXIT)) then return end
  local player = game.get_player(event.player_index)
  if not player then return end
  local frame = player.gui.relative[FRAME]
  if not frame then
    frame = player.gui.relative.add({
      type = "frame", name = FRAME, caption = { "sap-dungeon.title" },
      anchor = { gui = defines.relative_gui_type.container_gui, position = defines.relative_gui_position.right,
                 names = { ENTRANCE, EXIT } },
    })
    frame.add({ type = "button", name = "go", tags = { sap_action = "dungeon" } })
    frame.add({ type = "button", name = "reset", caption = { "sap-dungeon.reset" },
                tooltip = { "sap-dungeon.reset-tooltip" }, tags = { sap_action = "dungeon-reset" } })
  end
  frame.go.caption = entity.name == ENTRANCE and { "sap-dungeon.enter" } or { "sap-dungeon.leave" }
  frame.reset.visible = entity.name == ENTRANCE and dungeon.can_reset(planet_of(entity.surface))
end

function dungeon.on_gui_click(event)
  local element = event.element
  if not (element and element.valid and element.tags) then return end
  local action = element.tags.sap_action
  if action ~= "dungeon" and action ~= "dungeon-reset" then return end
  local player = game.get_player(event.player_index)
  local entity = player and player.opened
  if not (entity and entity.object_name == "LuaEntity" and entity.valid) then return end
  if action == "dungeon-reset" then
    if entity.name == ENTRANCE and dungeon.reset(planet_of(entity.surface), player) then
      player.print({ "sap-dungeon.reset-done" })
      element.visible = false
    end
    return
  end
  if entity.name == ENTRANCE then dungeon.enter(player, entity) elseif entity.name == EXIT then dungeon.leave(player) end
end

--- Планета подземелья по его поверхности (nil — не подземелье).
function dungeon.planet_of_dungeon(surface)
  local s = state()
  return s.by_surface and s.by_surface[surface.name]
end

-- Реликвии со стражей подземелий (для анализатора артефактов).
local RELICS = { [WARDEN] = 10, [KEEPER] = 3 }

function dungeon.on_entity_died(event)
  local entity = event.entity
  if not (entity and entity.valid and entity.force.name == "enemy") then return end
  local planet = dungeon.planet_of_dungeon(entity.surface)
  if not planet then return end
  if entity.type == "unit" or entity.type == "turret" then
    entity.surface.spill_item_stack({ position = entity.position,
                                      stack = { name = "sap-ancient-relic", count = RELICS[entity.name] or 1 } })
  end
  if entity.name == KEEPER and dungeon.on_event then dungeon.on_event("keeper", event.force or game.forces.player, planet) end
end

function dungeon.on_player_died(event)
  local player = game.get_player(event.player_index)
  if not player then return end
  local planet = dungeon.planet_of_dungeon(player.surface)
  if planet then notify("death", planet, nil, player) end
end

function dungeon.on_player_removed(event)
  local s = state()
  s.returns[event.player_index] = nil
end

--- Концовка «Печать»: игроки поднимаются на поверхность, подземелья обрушиваются навсегда.
function dungeon.seal()
  local s = state()
  s.sealed = true
  for _, record in pairs(s.planets) do
    local surface = game.get_surface(record.surface)
    if surface then
      for _, player in pairs(game.players) do
        if player.surface == surface then dungeon.leave(player) end
      end
      game.delete_surface(surface)
    end
  end
  s.planets = {}
  s.doors = {}
end

--- Для старых сохранений: у хранилищ без входа ставится вход, у всех входов — метка на карте.
function dungeon.add_missing_entrances()
  local s = state()
  if not s.tags_migrated then
    s.tags_migrated = true
    for _, surface in pairs(game.surfaces) do
      for _, entrance in pairs(surface.find_entities_filtered({ name = ENTRANCE })) do dungeon.mark_entrance(entrance) end
    end
  end
  for _, surface in pairs(game.surfaces) do
    for _, vault in pairs(surface.find_entities_filtered({ name = "sap-alien-vault" })) do
      if surface.count_entities_filtered({ name = ENTRANCE, position = vault.position, radius = 20, limit = 1 }) == 0 then
        dungeon.place_entrance(surface, { vault.position.x + 6, vault.position.y })
      end
    end
  end
end

function dungeon.on_init()
  state()
end

return dungeon
