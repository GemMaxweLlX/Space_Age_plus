-- Древние: их собственные записи и загадки между планетами (prototypes/ancients.lua).
--
-- Записи. Фрагменты лежат в последних тайниках, архивах и хранилищах, иногда выпадают из
--   реликвий в анализаторе. Дешифратор читает фрагмент — команда получает следующую по порядку
--   запись древних (ancient-1 … ancient-8); после некоторых герой делает свой вывод.
--   Лишний фрагмент (всё уже прочитано) становится расшифрованными данными.
-- Загадки. В первом зале каждого подземелья — архив и замок со знаком другой планеты (по кругу
--   планет с ядрами). Знак своей планеты лежит в последнем тайнике подземелья. Вставил чужой
--   знак — архив открылся: фрагменты записей, реликвии, инопланетная карта.

local diary = require("scripts.diary")
local cores = require("scripts.cores")

local ancients = {}

ancients.FRAGMENTS = 8
local THOUGHTS = { [2] = "ancient-thought-1", [5] = "ancient-thought-2", [8] = "ancient-thought-3" }

local function state()
  storage.ancients = storage.ancients or { read = {} }
  return storage.ancients
end

--- Сколько записей древних прочитала команда.
function ancients.read_count(force)
  return state().read[force.index] or 0
end

--- Прочитать следующий фрагмент. false — все записи уже прочитаны.
function ancients.read_fragment(force)
  local s = state()
  local n = (s.read[force.index] or 0) + 1
  if n > ancients.FRAGMENTS then return false end
  s.read[force.index] = n
  diary.add(force, "ancient-" .. n)
  if THOUGHTS[n] then diary.add(force, THOUGHTS[n]) end
  return true
end

-- Знаки -------------------------------------------------------------------------------------

local function glyph_planets()
  local list = {}
  for planet, entry in pairs(cores.registry()) do
    if entry.glyph and prototypes.item[entry.glyph] then list[#list + 1] = planet end
  end
  table.sort(list)
  return list
end

--- Знак своей планеты (лежит в её последнем тайнике).
function ancients.glyph_of(planet)
  local entry = cores.registry()[planet]
  return entry and entry.glyph and prototypes.item[entry.glyph] and entry.glyph or nil
end

--- Какой знак открывает архив подземелья этой планеты: знак следующей планеты по кругу.
function ancients.glyph_needed(planet)
  local list = glyph_planets()
  if #list < 2 then return nil end
  for i, p in ipairs(list) do
    if p == planet then return ancients.glyph_of(list[i % #list + 1]) end
  end
  return ancients.glyph_of(list[1])
end

--- Ставит архив и замок со знаком в первом зале. place(name, x, y) — помощник подземелья.
function ancients.place_archive(record, surface, place, room)
  local needed = ancients.glyph_needed(record.planet)
  if not needed then return end
  local archive = place(surface, "sap-ancient-archive", room.x + 6, room.y)
  local lock = place(surface, "sap-ancient-glyph-lock", room.x + 6, room.y + 4)
  if not (archive and lock) then return end
  archive.destructible, lock.destructible = false, false
  rendering.draw_sprite({ sprite = "item/" .. needed, target = { entity = lock, offset = { 0, -1.4 } }, surface = surface,
                          x_scale = 0.8, y_scale = 0.8 })
  record.archive, record.glyph_lock, record.glyph_needed = archive, lock, needed
end

local function has_item(inventory, name)
  for _, stack in pairs(inventory.get_contents()) do
    if stack.name == name then return stack end
  end
  return nil
end

--- Проверка замка: вставлен нужный знак → архив открыт. Возвращает true, если открыт сейчас.
function ancients.check_archive(record)
  local lock = record.glyph_lock
  if not (lock and lock.valid and record.archive and record.archive.valid) then return false end
  local inventory = lock.get_inventory(defines.inventory.chest)
  local stack = has_item(inventory, record.glyph_needed)
  if not stack then return false end
  inventory.remove({ name = stack.name, count = 1, quality = stack.quality })
  local archive = record.archive.get_inventory(defines.inventory.chest)
  archive.insert({ name = "sap-ancient-fragment", count = 2 })
  archive.insert({ name = "sap-ancient-relic", count = 5 })
  archive.insert({ name = "sap-data-card-alien", count = 1, quality = "rare" })
  -- Остатки в замке (чужие предметы) не пропадают.
  if not inventory.is_empty() then
    for _, rest in pairs(inventory.get_contents()) do archive.insert(rest) end
  end
  lock.destroy()
  record.glyph_lock = nil
  return true
end

--- Подсказка при открытии замка: какой знак нужен.
function ancients.on_lock_opened(player, record)
  if record and record.glyph_needed then
    player.print({ "sap-ancients.glyph-needed", "[item=" .. record.glyph_needed .. "]",
                   prototypes.item[record.glyph_needed].localised_name })
  end
end

return ancients
