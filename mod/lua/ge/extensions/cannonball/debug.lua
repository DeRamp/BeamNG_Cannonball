-- cannonball_debug: shortcuts for testing in game, and a self-test.
--
-- Every shortcut that changes a run marks it `debugUsed`, which makes it
-- unranked and shows "DEBUG" on the HUD, so a tested run can never pass as a
-- real one. Use from the "Cannonball: Debug" UI app or the Lua console:
--   cannonball_debug.selfTest()
--   cannonball_debug.teleportToStop(1)
--   cannonball_debug.skipClock(3600)

local json = require("cannonball/core/json")
local geo = require("cannonball/core/geo")
local routeCore = require("cannonball/core/route")
local runCore = require("cannonball/core/run")

local M = {}

-- The loaded extension if there is one (extensions are globals), else the module.
local function main() return rawget(_G, "cannonball_main") or require("cannonball/main") end
local function g(name) return rawget(_G, name) end

local function taint(run, what)
  run.meta = run.meta or {}
  run.meta.debugUsed = true
  run.meta.debugLog = run.meta.debugLog or {}
  local log = run.meta.debugLog
  log[#log + 1] = { what = what, t = main().env.now() }
  if #log > 50 then table.remove(log, 1) end
end

local function say(text) main().notify("[debug] " .. text, 5) end

local function needRun()
  local run = main().currentRun()
  if not run then say("no run loaded"); return nil end
  return run
end

-- Teleport ------------------------------------------------------------------------

local function teleport(p, name)
  local ok, why = main().env.earth.teleport(p.lat, p.lon, name)
  if not ok then say("teleport failed: " .. tostring(why)) end
  return ok
end

-- Just outside the start zone is the useful spot for starting the clock;
-- inside is where a new run is staged.
function M.teleportToStart()
  local run = needRun(); if not run then return false end
  local s = run.route.challenge.start
  return teleport(s, "Cannonball start")
end

function M.teleportToFinish()
  local run = needRun(); if not run then return false end
  taint(run, "teleport to finish")
  local f = run.route.challenge.finish
  return teleport(f, "Cannonball finish")
end

-- i is the index in start, points..., finish.
function M.teleportToStop(i)
  local run = needRun(); if not run then return false end
  local stops = routeCore.allStops(run.route)
  local p = stops[tonumber(i) or 1]
  if not p then say("no stop " .. tostring(i)); return false end
  if p.kind ~= "start" then taint(run, "teleport to stop " .. tostring(i)) end
  return teleport(p, p.name)
end

-- Teleport `miles` along the planned geometry (needs a planned route).
function M.teleportAlong(miles)
  local run = needRun(); if not run then return false end
  local g2 = run.route.geometry
  if not g2 or #g2 < 2 then say("no planned geometry yet; set the GPS first"); return false end
  local p = geo.pointAlong(g2, nil, geo.metres(tonumber(miles) or 0))
  taint(run, "teleport along " .. tostring(miles) .. " mi")
  return teleport(p, string.format("%s mi along", tostring(miles)))
end

-- Teleport `metres` past the start zone edge, to start the clock quickly.
function M.teleportPastStart(metres)
  local run = needRun(); if not run then return false end
  local s = run.route.challenge.start
  local f = run.route.challenge.finish
  local p = geo.offset(s, geo.bearing(s, f), (s.radius or 150) + (tonumber(metres) or 100))
  run.progress.seenStart = true -- we come from the start zone
  return teleport(p, "Past the start line")
end

-- Clock -----------------------------------------------------------------------------

-- Pretend `seconds` more have passed (moves the start back).
function M.skipClock(seconds)
  local run = needRun(); if not run or not run.clock then say("the clock hasn't started"); return false end
  seconds = tonumber(seconds) or 3600
  run.clock.startedAt = run.clock.startedAt - seconds
  run.clock.lastWall = run.clock.lastWall - seconds
  run.clock.sessionWall0 = run.clock.sessionWall0 - seconds
  taint(run, "skip clock " .. seconds)
  say("clock moved on " .. seconds .. " s")
  return true
end

-- Simulate closing the game for `seconds`: saves, then resumes as if that
-- much wall time had passed. Checks "the clock ticks while closed".
function M.simulateAway(seconds)
  local run = needRun(); if not run then return false end
  seconds = tonumber(seconds) or 3600
  main().save()
  if run.clock then
    run.clock.startedAt = run.clock.startedAt - seconds
    run.clock.lastWall = run.clock.lastWall - seconds
  end
  taint(run, "simulate away " .. seconds)
  main().save()
  local _, away = main().continueRun(run.id)
  say(string.format("resumed after a simulated %d s away (measured %d s)", seconds, away or -1))
  return true
end

function M.forceFinish()
  local run = needRun(); if not run then return false end
  taint(run, "force finish")
  if not run.clock then
    local clock = require("cannonball/core/clock")
    run.clock = clock.new(main().env.now(), run.simStartUtc)
    run.status = "running"
  end
  for i in ipairs(run.progress.checkpoints) do run.progress.checkpoints[i] = true end
  for _, a in ipairs(run.route.challenge.areas or {}) do run.progress.areas[a] = true end
  run.progress.leftStart = true
  return M.teleportToFinish()
end

function M.endRun(reason)
  local run = needRun(); if not run then return false end
  taint(run, "end run")
  runCore.endRun(run, reason or "debug", main().env.now())
  main().save()
  return true
end

-- Vehicle state ------------------------------------------------------------------------

local function vehicleCmd(cmd)
  local getVeh = g("getPlayerVehicle")
  local veh = type(getVeh) == "function" and getVeh(0) or (g("be") and g("be"):getPlayerVehicle(0))
  if veh then veh:queueLuaCommand(cmd) return true end
  say("no player vehicle")
  return false
end

-- Set the tank to `litres` (999 = full). Marks the run DEBUG.
function M.setFuel(litres)
  local run = main().currentRun()
  if run then
    taint(run, "set fuel " .. tostring(litres))
    if run.sys.fuel then run.sys.fuel.skipDelta = 4 end
  end
  local cap = run and run.sys.fuel and run.sys.fuel.capacity or 999
  return vehicleCmd(string.format("extensions.load('cannonball_vehicle'); cannonball_vehicle.setFuel(%f)",
    math.min(tonumber(litres) or 0, cap)))
end

function M.killEngine()
  local run = main().currentRun()
  if run then taint(run, "kill engine") end
  return vehicleCmd("local e = powertrain.getDevicesByCategory('engine')[1]; if e and e.disable then e:disable() end")
end

-- Pretend there's a gas station where the car is (to test refueling anywhere).
function M.stationHere()
  local run = needRun(); if not run or not run.pos then return false end
  taint(run, "station here")
  require("cannonball/core/fuel").addStations(run, { { name = "Debug station", lat = run.pos.lat, lon = run.pos.lon,
    id = "debug-" .. tostring(main().env.now()) } })
  say("debug gas station added here")
  return true
end

-- Police -------------------------------------------------------------------------------

-- Put a speed trap 400 m ahead of the car (kind: radar_K, radar_Ka, laser, aircraft, patrol).
function M.trapAhead(kind)
  local run = needRun(); if not run or not run.sys.police then return false end
  local pose = main().env.earth.pose()
  if not pose then say("no car pose"); return false end
  taint(run, "trap ahead " .. tostring(kind))
  local police = require("cannonball/core/police")
  local p = geo.offset(pose, pose.heading or 0, 400)
  local s = run.sys.police
  s.traps[#s.traps + 1] = { id = s.nextId, kind = kind or "radar_K", lat = p.lat, lon = p.lon,
    range = police.RANGE[kind or "radar_K"], state = run.state }
  s.nextId = s.nextId + 1
  say(tostring(kind) .. " trap 400 m ahead")
  return true
end

function M.addHeat(n)
  local run = needRun(); if not run or not run.sys.police then return false end
  taint(run, "heat " .. tostring(n))
  require("cannonball/core/police").addHeat(run, run.state or "?", tonumber(n) or 50)
  return true
end

-- Dump the run state to the clipboard and the log.
function M.dump()
  local run = main().currentRun()
  local text = json.encode({ view = main().view(), run = run and {
    id = run.id, status = run.status, stats = run.stats, penalties = run.penalties, progress = run.progress,
    clock = run.clock, sys = run.sys, meta = run.meta,
  } or nil })
  local clip = g("setClipboard")
  if type(clip) == "function" then pcall(clip, text) end
  main().env.log("I", "debug dump: " .. text:sub(1, 2000))
  say("state copied to the clipboard (" .. #text .. " chars)")
  return text
end

-- Extra buttons for the debug app, added by other extensions.
M.buttons = {
  { label = "Empty tank", cmd = "cannonball_debug.setFuel(0.1)" },
  { label = "Fill tank", cmd = "cannonball_debug.setFuel(999)" },
  { label = "Kill engine", cmd = "cannonball_debug.killEngine()" },
  { label = "Gas station here", cmd = "cannonball_debug.stationHere()" },
  { label = "Radar trap ahead", cmd = "cannonball_debug.trapAhead('radar_K')" },
  { label = "Laser trap ahead", cmd = "cannonball_debug.trapAhead('laser')" },
  { label = "Aircraft zone ahead", cmd = "cannonball_debug.trapAhead('aircraft')" },
  { label = "Heat +50", cmd = "cannonball_debug.addHeat(50)" },
}
function M.addButton(label, cmd)
  for _, b in ipairs(M.buttons) do if b.label == label then b.cmd = cmd return end end
  M.buttons[#M.buttons + 1] = { label = label, cmd = cmd }
end
function M.uiButtons() main().env.ui("CannonballDebugButtons", M.buttons) end

-- Self-test ----------------------------------------------------------------------------
-- Checks the parts of the game this mod depends on. Each result is
-- {name, ok, detail}. Run it first in every test session (TESTING.md step 1).

M.checks = {}

local function check(name, fn) M.checks[#M.checks + 1] = { name = name, fn = fn } end

check("BeamNG.Earth API present", function()
  local earth = main().env.earth
  if not earth.installed() then return false, "beamngEarth_api is nil" end
  local major, minor = earth.version()
  return major == 1, string.format("API %s.%s, Earth %s", tostring(major), tostring(minor), tostring(earth.earthVersion()))
end)

check("BeamNG.Earth API new enough (1.6+)", function()
  local c = main().env.earth.compatibility()
  return c == "", c ~= "" and c or "ok"
end)

check("Earth world loaded and ready", function()
  local earth = main().env.earth
  return earth.inWorld() and earth.ready(), string.format("inWorld=%s ready=%s", tostring(earth.inWorld()),
    tostring(earth.ready()))
end)

check("Player pose", function()
  local p = main().env.earth.pose()
  if type(p) ~= "table" then return false, "pose() is nil" end
  return not p.camera, string.format("%.5f, %.5f, %.1f m/s%s", p.lat or 0, p.lon or 0, p.speed or 0,
    p.camera and " (free camera, no car)" or "")
end)

check("State lookup from place()", function()
  local code = main().env.earth.stateCode()
  local place = main().env.earth.place()
  return code ~= nil, string.format("region=%s -> %s", tostring(place and place.region), tostring(code))
end)

check("Speed limit", function()
  local ms, mapped, unit = main().env.earth.speedLimit()
  return ms ~= nil, ms and string.format("%.0f mph (mapped=%s, %s)", geo.mph(ms), tostring(mapped), tostring(unit))
    or "nil (off road?)"
end)

check("Save folder writable", function()
  local st = main().env.storage
  local path = st.ROOT .. "/selftest.json"
  local token = tostring(main().env.now())
  st.writeJson(path, { token = token })
  local back = st.readJson(path)
  return back and back.token == token, back and "round trip ok" or "couldn't read it back"
end)

check("Wall clock", function()
  local t = main().env.now()
  return type(t) == "number" and t > 1.7e9, "os.time() = " .. tostring(t)
end)

check("UI hook", function()
  local hooks = g("guihooks")
  return type(hooks) == "table" and type(hooks.trigger) == "function", "guihooks.trigger"
end)

check("Time of day control", function()
  local env = g("core_environment")
  return type(env) == "table" and type(env.setTimeOfDay) == "function", "core_environment.setTimeOfDay"
end)

check("Player vehicle", function()
  local getVeh = g("getPlayerVehicle")
  local veh = type(getVeh) == "function" and getVeh(0) or (g("be") and g("be"):getPlayerVehicle(0))
  return veh ~= nil, veh and tostring(veh:getJBeamFilename()) or "no vehicle"
end)

-- Other extensions add their own checks.
function M.addCheck(name, fn) check(name, fn) end

function M.selfTest()
  local results = {}
  local passed = 0
  for _, c in ipairs(M.checks) do
    local ok, okRes, detail = pcall(c.fn)
    if not ok then okRes, detail = false, "error: " .. tostring(okRes) end
    results[#results + 1] = { name = c.name, ok = okRes and true or false, detail = detail and tostring(detail) or "" }
    if okRes then passed = passed + 1 end
  end
  local lines = { string.format("Cannonball self-test: %d of %d passed", passed, #results) }
  for _, r in ipairs(results) do
    lines[#lines + 1] = string.format("[%s] %s: %s", r.ok and "PASS" or "FAIL", r.name, r.detail)
  end
  local text = table.concat(lines, "\n")
  main().env.log(passed == #results and "I" or "W", text)
  local clip = g("setClipboard")
  if type(clip) == "function" then pcall(clip, text) end
  main().env.ui("CannonballSelfTest", { results = results, passed = passed, total = #results, text = text })
  return results, text
end

return M
