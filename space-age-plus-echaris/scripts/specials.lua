-- Силовой барьер, костюм стелса, взлом Механитов.

local sap_registry = require("__space-age-plus-core__.sap_registry")

local specials = {}

specials.TICK_INTERVAL = 30

local BARRIERS = {
  ["sap-force-barrier"] = { radius = 12, cost = 5000000 },
  ["sap-force-barrier-mk2"] = { radius = 16, cost = 3000000 },
}
local MECHANITES = { "sap-sentinel", "sap-stormbringer", "sap-disruptor", "sap-annihilator", "sap-overseer" }
local STEALTH_ARMOR = "sap-stealth-suit"
local STEALTH_NOTICE = 6
local STEALTH_SCAN = 24
local STEALTH_RETREAT = 8
local HACK_RADIUS = 7
local HACK_CHANCE = 0.5
local HACKABLE = { ["sap-sentinel"] = true, ["sap-stormbringer"] = true, ["sap-disruptor"] = true,
                   ["sap-annihilator"] = true }

-- Барьеры ведутся по событиям постройки: раньше их искали по всем поверхностям дважды в секунду.
local barrier_names = {}
for name in pairs(BARRIERS) do barrier_names[#barrier_names + 1] = name end
table.sort(barrier_names)
specials.barriers = sap_registry.new("force-barriers", { names = barrier_names })

local function run_barrier(barrier)
  local rule = BARRIERS[barrier.name]
  if barrier.energy < rule.cost then return end
  for _, unit in pairs(barrier.surface.find_entities_filtered({
    type = { "unit", "spider-unit" }, position = barrier.position, radius = rule.radius,
  })) do
    if barrier.energy < rule.cost then break end
    if unit.valid and unit.force ~= barrier.force and not unit.force.get_cease_fire(barrier.force) then
      barrier.energy = barrier.energy - rule.cost
      unit.die(barrier.force, barrier)
    end
  end
end

local function run_barriers()
  for _, barrier in pairs(specials.barriers:list()) do
    if barrier.valid and not barrier.surface.platform then run_barrier(barrier) end
  end
end

local function wears_stealth(character)
  local inventory = character.get_inventory(defines.inventory.character_armor)
  return inventory and not inventory.is_empty() and inventory[1].valid_for_read and inventory[1].name == STEALTH_ARMOR
end

local function run_stealth(surface)
  for _, character in pairs(surface.find_entities_filtered({ type = "character" })) do
    if wears_stealth(character) then
      for _, unit in pairs(surface.find_entities_filtered({
        name = MECHANITES, position = character.position, radius = STEALTH_SCAN,
      })) do
        local dx, dy = unit.position.x - character.position.x, unit.position.y - character.position.y
        local distance = math.sqrt(dx * dx + dy * dy)
        if distance > STEALTH_NOTICE and unit.commandable then
          -- Механит не замечает игрока и отходит от него, ни на что не отвлекаясь.
          -- (Раньше он «бродил» рядом и случайно мог подойти ближе порога.)
          local away = (distance + STEALTH_RETREAT) / distance
          unit.commandable.set_command({
            type = defines.command.go_to_location,
            destination = { character.position.x + dx * away, character.position.y + dy * away },
            distraction = defines.distraction.none, radius = 2,
          })
        end
      end
    end
  end
end

function specials.on_tick()
  run_barriers()
  local echaris = game.get_surface("echaris")
  if echaris then run_stealth(echaris) end
end

function specials.on_script_trigger_effect(event)
  if event.effect_id ~= "sap-emp-hack" then return end
  local source = event.cause_entity or event.source_entity
  local force = source and source.valid and source.force
  if not force then return end
  local tech = force.technologies["sap-mechanite-hacking"]
  if not (tech and tech.researched) then return end
  local surface = game.get_surface(event.surface_index)
  local position = event.target_position
  if not (surface and position) then return end
  local hacked = 0
  for _, unit in pairs(surface.find_entities_filtered({ name = MECHANITES, position = position, radius = HACK_RADIUS })) do
    if HACKABLE[unit.name] and unit.force ~= force and math.random() < HACK_CHANCE then
      unit.force = force
      hacked = hacked + 1
    end
  end
  if hacked > 0 then force.print({ "sap-mechanites.hacked", hacked }) end
end

return specials
