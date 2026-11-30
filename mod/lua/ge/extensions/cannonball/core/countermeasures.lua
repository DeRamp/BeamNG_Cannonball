-- Countermeasure catalog and loadouts (GDD section 7.3). Pure Lua.
--
-- Always allowed, in every state and preset, and in Ranked. Chosen before the
-- run and locked at launch. Each item has a weight, a mount and (roof items)
-- extra drag, so you can't take everything for free.

local M = {}

M.ITEMS = {
  radar_detector = { name = "Radar detector", category = "detection", weightKg = 0.3, mount = "dash", drag = 0 },
  laser_detector = { name = "Laser detector", category = "detection", weightKg = 0.4, mount = "front", drag = 0 },
  scanner = { name = "Police scanner", category = "detection", weightKg = 0.8, mount = "cabin", drag = 0 },
  aircraft_tracker = { name = "Aircraft tracker (ADS-B)", category = "detection", weightKg = 0.5, mount = "cabin", drag = 0 },
  trap_database = { name = "Speed trap database", category = "detection", weightKg = 0, mount = "none", drag = 0 },
  thermal_front = { name = "Thermal camera (front)", category = "seeing", weightKg = 1.5, mount = "front", drag = 0 },
  thermal_roof = { name = "Thermal camera (roof)", category = "seeing", weightKg = 2.5, mount = "roof", drag = 0.03 },
  night_vision = { name = "Night vision", category = "seeing", weightKg = 1.0, mount = "front", drag = 0 },
  spotter = { name = "Spotter binoculars", category = "seeing", weightKg = 0.6, mount = "cabin", drag = 0 },
  laser_jammer = { name = "Laser jammer", category = "defense", weightKg = 1.2, mount = "front", drag = 0 },
  light_kill = { name = "Light kill switches", category = "defense", weightKg = 0.2, mount = "cabin", drag = 0 },
  plate_cover = { name = "License plate cover", category = "defense", weightKg = 0.3, mount = "rear", drag = 0 },
  cb_radio = { name = "CB radio and driver reports", category = "information", weightKg = 1.5, mount = "roof", drag = 0.01 },
}

M.MOUNT_LIMITS = { roof = 2, front = 3 }

-- Validate a loadout (a list of item ids). Returns ok, problems, totals.
function M.validate(list)
  local errs, mounts, seen = {}, {}, {}
  local weight, drag = 0, 0
  for _, id in ipairs(list or {}) do
    local it = M.ITEMS[id]
    if not it then
      errs[#errs + 1] = "unknown item " .. tostring(id)
    elseif seen[id] then
      errs[#errs + 1] = "two of " .. it.name
    else
      seen[id] = true
      mounts[it.mount] = (mounts[it.mount] or 0) + 1
      weight, drag = weight + it.weightKg, drag + it.drag
    end
  end
  for m, n in pairs(mounts) do
    if M.MOUNT_LIMITS[m] and n > M.MOUNT_LIMITS[m] then
      errs[#errs + 1] = string.format("only %d items fit on the %s", M.MOUNT_LIMITS[m], m)
    end
  end
  if seen.thermal_front and seen.thermal_roof then errs[#errs + 1] = "pick one thermal camera" end
  return #errs == 0, errs, { weightKg = weight, drag = drag }
end

function M.set(list)
  local s = {}
  for _, id in ipairs(list or {}) do s[id] = true end
  return s
end

return M
