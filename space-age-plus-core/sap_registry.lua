-- Реестр построек (control-этап): списки нужных сущностей ведутся по событиям постройки,
-- чтобы не искать их по всей поверхности каждые несколько тиков.
-- Поиск по всей поверхности (find_entities_filtered без area и position) перебирает все
-- сущности поверхности, поэтому на большой базе он дорогой, даже если искомых нет ни одной.
--
-- Использование в модуле:
--   local sap_registry = require("__space-age-plus-core__.sap_registry")
--   local barriers = sap_registry.new("barriers", { names = { "sap-force-barrier" } })
--   barriers:add(event.entity)          -- в обработчиках постройки (лишние сущности отсеиваются)
--   for _, e in pairs(barriers:list()) do ... end
--   sap_registry.reset_all()            -- в on_configuration_changed: пересобрать всё
--
-- Списки лежат в storage модуля, который вызывает реестр (у каждого мода свой storage),
-- поэтому в мультиплеере у всех игроков они одинаковые. Первый вызов list() собирает
-- список поиском; затем раз в RESCAN_TICKS список пересобирается целиком — на случай
-- построек от других модов без raise_built.

local sap_registry = {}

sap_registry.RESCAN_TICKS = 10 * 60 * 60

local Registry = {}
Registry.__index = Registry

local function root()
  storage.sap_registry = storage.sap_registry or {}
  return storage.sap_registry
end

local function to_set(list)
  local set = {}
  for _, v in pairs(list or {}) do set[v] = true end
  return set
end

--- key — имя списка в storage; options.names или options.types — что хранить;
--- options.surface — только эта поверхность (имя).
function sap_registry.new(key, options)
  return setmetatable({
    key = key,
    names = options.names,
    types = options.types,
    name_set = to_set(options.names),
    type_set = to_set(options.types),
    surface = options.surface,
  }, Registry)
end

--- Сбросить все списки модуля: они соберутся заново при следующем list().
function sap_registry.reset_all()
  storage.sap_registry = {}
end

function Registry:matches(entity)
  if not (entity and entity.valid and entity.unit_number) then return false end
  if not (self.name_set[entity.name] or self.type_set[entity.type]) then return false end
  return self.surface == nil or entity.surface.name == self.surface
end

function Registry:scan(record)
  local found = {}
  for _, surface in pairs(game.surfaces) do
    if self.surface == nil or surface.name == self.surface then
      local filter = self.names and { name = self.names } or { type = self.types }
      for _, entity in pairs(surface.find_entities_filtered(filter)) do
        if entity.unit_number then found[entity.unit_number] = entity end
      end
    end
  end
  record.entities = found
  record.next_scan = game.tick + sap_registry.RESCAN_TICKS
end

function Registry:record()
  local r = root()
  local record = r[self.key]
  if not record then
    record = {}
    r[self.key] = record
    self:scan(record)
  elseif game.tick >= record.next_scan then
    self:scan(record)
  end
  return record
end

--- Добавить сущность, если она подходит под список.
function Registry:add(entity)
  if self:matches(entity) then self:record().entities[entity.unit_number] = entity end
end

--- Убрать сущность (необязательно: недействительные убираются сами в list()).
function Registry:remove(entity)
  local record = root()[self.key]
  if record and entity and entity.valid and entity.unit_number then record.entities[entity.unit_number] = nil end
end

--- Действительные сущности списка (на поверхности surface, если задана), по порядку unit_number.
function Registry:list(surface)
  local entities = self:record().entities
  local result = {}
  for id, entity in pairs(entities) do
    if not entity.valid then
      entities[id] = nil
    elseif surface == nil or entity.surface == surface then
      result[#result + 1] = entity
    end
  end
  return result
end

--- Пуст ли список (без сбора массива).
function Registry:is_empty()
  return next(self:record().entities) == nil
end

--- Фильтр событий постройки для этого списка; можно склеить с другими через sap_registry.filters.
function Registry:event_filter()
  local filter = {}
  for _, name in pairs(self.names or {}) do filter[#filter + 1] = { filter = "name", name = name } end
  for _, t in pairs(self.types or {}) do filter[#filter + 1] = { filter = "type", type = t } end
  return filter
end

--- Склеить несколько фильтров событий в один.
function sap_registry.filters(...)
  local result = {}
  for _, filter in pairs({ ... }) do
    for _, f in pairs(filter) do result[#result + 1] = f end
  end
  return result
end

-- События постройки и разборки. on_entity_cloned передаёт новую сущность в event.destination.
sap_registry.BUILT_EVENTS = {
  defines.events.on_built_entity, defines.events.on_robot_built_entity,
  defines.events.on_space_platform_built_entity,
  defines.events.script_raised_built, defines.events.script_raised_revive,
}
sap_registry.REMOVED_EVENTS = {
  defines.events.on_player_mined_entity, defines.events.on_robot_mined_entity,
  defines.events.on_space_platform_mined_entity,
  defines.events.on_entity_died, defines.events.script_raised_destroy,
}

return sap_registry
