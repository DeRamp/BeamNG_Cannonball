-- cannonball_vehicles: GE side of the vehicle helper. Loaded as the GE
-- extension `cannonball_vehicles`.
--
-- Loads cannonball_vehicle into the player's car, keeps its latest report for
-- the run's samples, applies the actions the fuel and repair systems queue,
-- and reports what the lockouts need (editor, physics speed, mods, car).
-- Pure helpers (decodeReport, modListHash) are covered by tests.

local json = require("cannonball/core/json")
local sha = require("cannonball/core/sha256")
local lockouts = require("cannonball/core/lockouts")

local M = {}

local function g(name) return rawget(_G, name) end

local latest = nil
local ourReset = 0 -- s left in which a reset is ours (a repair)
M.REPAIR_SETTLE = 0.5

local function playerVehicle()
  local getVeh = g("getPlayerVehicle")
  if type(getVeh) == "function" then return getVeh(0) end
  local be = g("be")
  if be then return be:getPlayerVehicle(0) end
  return nil
end

local function queue(veh, cmd)
  if veh then pcall(function() veh:queueLuaCommand(cmd) end) end
end

function M.ensureLoaded()
  local veh = playerVehicle()
  queue(veh, 'extensions.load("cannonball_vehicle")')
  return veh ~= nil
end

function M.decodeReport(text)
  local d = json.tryDecode(text)
  if type(d) ~= "table" then return nil end
  return { fuelL = d.fuelL, fuelCapL = d.fuelCapL, damage = d.damage, engineDead = d.engineDead == true }
end

function M.onReport(vid, text)
  local veh = playerVehicle()
  if veh and veh.getId and veh:getId() ~= vid then return end
  latest = M.decodeReport(text)
  if latest then latest.at = os.clock() end
end

-- For main.env.vehicle().
function M.latest() return latest end

-- Actions from core systems --------------------------------------------------------

function M.setFuel(litres)
  queue(playerVehicle(), string.format("if cannonball_vehicle then cannonball_vehicle.setFuel(%f) end", litres))
end

function M.freeze(on)
  queue(playerVehicle(), string.format("if cannonball_vehicle then cannonball_vehicle.freeze(%s) end", tostring(on)))
end

-- Repair in place: snapshot the powertrain, reset physics where the car is,
-- then put back fuel and (if asked) the engine's damage and wear.
local pendingRestore = nil
function M.repair(keepEngine, fuelL)
  local veh = playerVehicle()
  if not veh then return false end
  if keepEngine then queue(veh, "if cannonball_vehicle then cannonball_vehicle.snapshotPowertrain() end") end
  ourReset = 3
  queue(veh, "obj:requestReset(RESET_PHYSICS)")
  pendingRestore = { keepEngine = keepEngine, fuelL = fuelL, wait = M.REPAIR_SETTLE }
  return true
end

function M.apply(action)
  if action.type == "setFuel" then M.setFuel(action.litres)
  elseif action.type == "freeze" then M.freeze(action.on)
  elseif action.type == "repair" then M.repair(action.keepEngine, action.fuelL)
  else return false end
  return true
end

-- Lockouts ---------------------------------------------------------------------------

function M.modListHash(mods)
  local names = {}
  for name, m in pairs(mods or {}) do
    if type(m) ~= "table" or m.active ~= false then names[#names + 1] = tostring(name) end
  end
  table.sort(names)
  return sha.short("mods:" .. table.concat(names, "|"), 16), names
end

local function carInfo()
  local vm = g("core_vehicle_manager")
  if type(vm) ~= "table" or type(vm.getPlayerVehicleData) ~= "function" then return nil end
  local ok, d = pcall(vm.getPlayerVehicleData)
  if not ok or type(d) ~= "table" then return nil end
  local cfg = d.config or {}
  local veh = playerVehicle()
  local file = veh and veh.getJBeamFilename and veh:getJBeamFilename() or cfg.model
  local parts = {}
  for slot, part in pairs(cfg.parts or {}) do if part ~= "" then parts[slot] = part end end
  local list = {}
  local active = d.vdata and d.vdata.activeParts or {}
  for slot, name in pairs(parts) do
    local info = active[slot]
    local src
    if type(info) == "table" then
      if info.modName then src = "mod:" .. tostring(info.modName) end
      if not src and type(info.partName) == "string" and info.partName:find("^cannonball_") then src = "cannonball" end
    end
    list[#list + 1] = { slot = slot, name = name, source = src }
  end
  return { file = file, parts = parts, vars = cfg.vars or {}, list = list, config = cfg }
end

function M.carFingerprint()
  local c = carInfo()
  if not c then return nil end
  local class, modded, unknown = lockouts.carClass(c.list)
  return { fingerprint = lockouts.fingerprint(c.file, c.parts, c.vars), class = class, modded = modded,
    unknownSources = unknown, file = c.file, vars = c.vars, config = c.config }
end

function M.world()
  local w = {}
  local editor = g("editor")
  if type(editor) == "table" and type(editor.isEditorActive) == "function" then
    local ok, v = pcall(editor.isEditorActive); w.editor = ok and v or false
  end
  local sta = g("simTimeAuthority")
  if type(sta) == "table" and type(sta.get) == "function" then
    local ok, v = pcall(sta.get); if ok then w.simSpeed = v end
  end
  local mm = g("core_modmanager")
  if type(mm) == "table" and type(mm.getModList) == "function" then
    local ok, mods = pcall(mm.getModList)
    if ok then w.modListHash = M.modListHash(mods) end
  end
  local fp = M.carFingerprint()
  if fp then w.vehicleFile, w.configHash = fp.file, fp.fingerprint end
  local cam = g("core_camera")
  if type(cam) == "table" and type(cam.getActiveCamName) == "function" then
    local ok, name = pcall(cam.getActiveCamName); w.freeCam = ok and name == "free"
  end
  return w
end

-- Hooks ---------------------------------------------------------------------------------

local resetListeners = {}
function M.onUnexpectedReset(fn) resetListeners[#resetListeners + 1] = fn end

function M.onVehicleResetted(vid)
  local veh = playerVehicle()
  if veh and veh.getId and veh:getId() ~= vid then return end
  if ourReset > 0 then return end
  for _, fn in ipairs(resetListeners) do pcall(fn, vid) end
  local main = g("cannonball_main")
  local run = main and main.currentRun and main.currentRun()
  if run and run.status == "running" then
    local r = lockouts.RULES.reset
    main.addViolation({ rule = "reset", text = r.text, severity = r.severity })
  end
end

function M.onVehicleSpawned() M.ensureLoaded() end
function M.onVehicleSwitched() M.ensureLoaded() end
function M.onExtensionLoaded() M.ensureLoaded() end

function M.onUpdate(dtReal)
  if ourReset > 0 then ourReset = ourReset - (dtReal or 0) end
  if pendingRestore then
    pendingRestore.wait = pendingRestore.wait - (dtReal or 0)
    if pendingRestore.wait <= 0 then
      local veh = playerVehicle()
      queue(veh, 'extensions.load("cannonball_vehicle")')
      if pendingRestore.keepEngine then
        queue(veh, "if cannonball_vehicle then cannonball_vehicle.restorePowertrain() end")
      end
      if pendingRestore.fuelL then M.setFuel(pendingRestore.fuelL) end
      pendingRestore = nil
    end
  end
end

return M
