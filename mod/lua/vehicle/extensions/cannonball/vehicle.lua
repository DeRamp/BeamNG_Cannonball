-- cannonball_vehicle: vehicle-side helper (runs inside the vehicle's own Lua).
-- Loaded on the player's car by the GE extension cannonball_vehicles.
--
-- Reports fuel, damage and engine state to GE twice a second, and does what
-- the repair and fuel systems ask: set the fuel level, snapshot and restore
-- the powertrain's damage around a repair, freeze the car during a repair.
-- Everything is guarded, because these vehicle APIs differ between cars and
-- game versions. Not covered by CI; see docs/TESTING.md.

local M = {}

local REPORT_EVERY = 0.5
local acc = 0
local snapshot = nil

local function fuelTanks()
  local out = {}
  if not energyStorage or not energyStorage.getStorages then return out end
  for _, s in pairs(energyStorage.getStorages()) do
    if s.type == "fuelTank" then out[#out + 1] = s end
  end
  return out
end

local function fuel()
  local litres, cap = 0, 0
  for _, s in ipairs(fuelTanks()) do
    local c = s.capacity or 0
    local r = s.remainingVolume
    if r == nil and s.remainingRatio then r = s.remainingRatio * c end
    litres = litres + (r or 0)
    cap = cap + c
  end
  if cap <= 0 then return nil, nil end
  return litres, cap
end

function M.setFuel(litres)
  local _, cap = fuel()
  if not cap then return end
  local ratio = math.max(0, math.min(1, litres / cap))
  for _, s in ipairs(fuelTanks()) do
    if s.setRemainingRatio then
      pcall(s.setRemainingRatio, s, ratio)
    elseif s.setRemainingVolume then
      pcall(s.setRemainingVolume, s, ratio * (s.capacity or 0))
    else
      s.remainingVolume = ratio * (s.capacity or 0)
      s.remainingRatio = ratio
      if s.energyDensity then s.storedEnergy = s.remainingVolume * s.energyDensity end
    end
  end
end

local function engines()
  if not powertrain or not powertrain.getDevicesByCategory then return {} end
  return powertrain.getDevicesByCategory("engine") or {}
end

local function engineDead()
  for _, e in ipairs(engines()) do
    if e.isDisabled or e.isBroken then return true end
    local th = e.thermals
    if th and (th.engineBlockMelted or th.cylinderWallsMelted) then return true end
  end
  return false
end

local DAMAGE_KEY = { "damage", "Damage", "Damaged", "Blown", "Melted", "wear", "Wear", "isBroken" }
local function isDamageKey(k)
  if type(k) ~= "string" then return false end
  for _, p in ipairs(DAMAGE_KEY) do if k:find(p, 1, true) then return true end end
  return false
end

local function copyDamage(t, depth)
  local out = {}
  for k, v in pairs(t) do
    local tv = type(v)
    if (tv == "number" or tv == "boolean") and isDamageKey(k) then
      out[k] = v
    elseif tv == "table" and depth < 1 and (k == "thermals" or isDamageKey(k)) then
      out[k] = copyDamage(v, depth + 1)
    end
  end
  return out
end

-- Save the powertrain's damage and wear (GDD 7.4) before a repair.
function M.snapshotPowertrain()
  snapshot = {}
  if not powertrain or not powertrain.getDevices then return end
  for name, dev in pairs(powertrain.getDevices()) do snapshot[name] = copyDamage(dev, 0) end
end

local function restoreInto(t, saved)
  for k, v in pairs(saved) do
    if type(v) == "table" and type(t[k]) == "table" then restoreInto(t[k], v) else t[k] = v end
  end
end

function M.restorePowertrain()
  if not snapshot or not powertrain or not powertrain.getDevices then return end
  local devices = powertrain.getDevices()
  for name, saved in pairs(snapshot) do
    if devices[name] then pcall(restoreInto, devices[name], saved) end
  end
  snapshot = nil
end

function M.freeze(on)
  if controller and controller.setFreeze then pcall(controller.setFreeze, on and 1 or 0) end
  if input and input.event then pcall(input.event, "parkingbrake", on and 1 or 0, 1) end
end

function M.report()
  local litres, cap = fuel()
  local data = {
    fuelL = litres, fuelCapL = cap, engineDead = engineDead(),
    damage = beamstate and beamstate.damage or nil,
  }
  local enc = jsonEncode and jsonEncode(data)
  if enc and obj then
    obj:queueGameEngineLua(string.format(
      "if cannonball_vehicles then cannonball_vehicles.onReport(%d, %q) end", obj:getId(), enc))
  end
end

function M.updateGFX(dt)
  acc = acc + (dt or 0)
  if acc >= REPORT_EVERY then
    acc = 0
    pcall(M.report)
  end
end

return M
