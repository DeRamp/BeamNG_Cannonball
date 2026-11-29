-- Lockouts after launch (GDD section 5.4) and the car rules (5.3). Pure Lua.
--
-- The game side reports what it can see each second as a "world" snapshot:
--   { editor = bool, simSpeed = number, freeCam = bool, modListHash = string,
--     vehicleCount = n, vehicleFile = "etk800", configHash = string,
--     trafficAmount = n, policeAmount = n, weatherHash = string, todOverride = bool }
-- check() compares it with the baseline taken at launch and returns new
-- violations. A violation flags the run (and on some rules makes it
-- unranked); it never ends it. A single-player mod can't be cheat-proof, so
-- the aim is "deliberate and detectable" (GDD 5.4).

local json = require("cannonball/core/json")
local sha = require("cannonball/core/sha256")

local M = {}

M.RULES = {
  editor = { text = "World editor opened", severity = "unranked" },
  simSpeed = { text = "Physics speed changed (slow motion or speed-up)", severity = "unranked" },
  modList = { text = "Mods were turned on or off", severity = "unranked" },
  vehicleSwap = { text = "Vehicle spawned or swapped", severity = "unranked" },
  config = { text = "Car parts changed after launch", severity = "unranked" },
  traffic = { text = "Traffic or police settings changed", severity = "flag" },
  weather = { text = "Weather or time of day changed by hand", severity = "flag" },
  reset = { text = "Vehicle reset or recovered outside the repair system", severity = "unranked" },
  freeCam = { text = "Free camera used while driving", severity = "flag" },
}

function M.baseline(world)
  return {
    modListHash = world.modListHash, vehicleFile = world.vehicleFile, configHash = world.configHash,
    trafficAmount = world.trafficAmount, policeAmount = world.policeAmount,
  }
end

-- Returns a list of {rule, text, severity, detail}. `seen` (a set kept by the
-- caller) stops the same rule from being reported every second.
function M.check(base, world, seen, opts)
  opts = opts or {}
  local out = {}
  local function add(rule, detail)
    if seen and seen[rule] then return end
    if seen then seen[rule] = true end
    local r = M.RULES[rule]
    out[#out + 1] = { rule = rule, text = r.text, severity = r.severity, detail = detail }
  end
  if world.editor then add("editor") end
  if world.simSpeed and math.abs(world.simSpeed - 1) > 0.01 then add("simSpeed", tostring(world.simSpeed)) end
  if base.modListHash and world.modListHash and world.modListHash ~= base.modListHash then add("modList") end
  if not opts.carSwap then
    if base.vehicleFile and world.vehicleFile and world.vehicleFile ~= base.vehicleFile then
      add("vehicleSwap", world.vehicleFile)
    end
    if (world.vehicleCount or 1) > 1 and not opts.trafficCounts then add("vehicleSwap", "extra vehicles") end
  end
  if base.configHash and world.configHash and world.configHash ~= base.configHash then add("config") end
  if (base.trafficAmount and world.trafficAmount and base.trafficAmount ~= world.trafficAmount)
    or (base.policeAmount and world.policeAmount and base.policeAmount ~= world.policeAmount) then
    if not opts.trafficManaged then add("traffic") end
  end
  if world.todOverride then add("weather") end
  if world.freeCam and (world.speed or 0) > 2 then add("freeCam") end
  return out
end

function M.makesUnranked(violations)
  for _, v in ipairs(violations) do if v.severity == "unranked" then return true end end
  return false
end

-- Car fingerprint (GDD 5.3): hash of the part tree and tuning values.
-- parts = {slot = partName}, vars = {name = value}.
function M.fingerprint(vehicleFile, parts, vars)
  return sha.short("car:" .. json.encode({ v = vehicleFile, p = parts or {}, t = vars or {} }), 16)
end

-- Only tire pressure tuning may change at a stop after launch (GDD 5.3).
M.STOP_TUNABLE = { ["$tirepressure_F"] = true, ["$tirepressure_R"] = true, ["$tirepressure"] = true }

function M.tuningChangeAllowed(before, after)
  for k, v in pairs(after or {}) do
    if (before or {})[k] ~= v and not M.STOP_TUNABLE[k] then return false, k end
  end
  for k in pairs(before or {}) do
    if (after or {})[k] == nil and not M.STOP_TUNABLE[k] then return false, k end
  end
  return true
end

-- Car class: "ranked" when every part comes from the base game or this mod,
-- else "open". parts: {{slot, name, source}} where source is "vanilla",
-- "cannonball", "mod:<name>" or nil (unknown, counted as vanilla but listed).
function M.carClass(parts)
  local modded, unknown = {}, 0
  for _, p in ipairs(parts or {}) do
    local src = p.source
    if src == nil then unknown = unknown + 1
    elseif src ~= "vanilla" and src ~= "cannonball" then modded[#modded + 1] = p.name end
  end
  return (#modded == 0) and "ranked" or "open", modded, unknown
end

return M
