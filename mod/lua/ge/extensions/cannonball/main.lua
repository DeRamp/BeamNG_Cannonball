-- cannonball_main: the game-side controller. Loaded as the GE extension
-- `cannonball_main` by scripts/cannonball/modScript.lua.
--
-- Kept thin: it reads the world (BeamNG.Earth pose, the vehicle), feeds the
-- pure core/run.lua a few times a second, saves, and pushes a view to the UI
-- apps. Everything it touches in the game goes through M.env, which the tests
-- replace with fakes (tests/test_main.lua).

local json = require("cannonball/core/json")
local runCore = require("cannonball/core/run")
local routeCore = require("cannonball/core/route")
local challenge = require("cannonball/core/challenge")
local clock = require("cannonball/core/clock")
local timeutil = require("cannonball/core/timeutil")
local states = require("cannonball/core/states")

local M = {}

M.TICK_HZ = 4
M.UI_HZ = 2
M.SAVE_EVERY = 15        -- s
M.STATE_EVERY = 1        -- s between place() lookups
M.TOD_EVERY = 5          -- s between time-of-day syncs
M.GEOMETRY_EVERY = 3     -- s between gpsRoute() version checks

local function g(name) return rawget(_G, name) end

-- Environment: everything the controller needs from the game. Tests swap it.
M.env = {
  now = function() return os.time() end,
  earth = require("cannonball/earth"),
  storage = require("cannonball/storage"),
  ui = function(name, data)
    local hooks = g("guihooks")
    if type(hooks) == "table" and hooks.trigger then pcall(hooks.trigger, name, data) end
  end,
  log = function(level, msg)
    local report = rawget(_G, "cannonball_report")
    if not report then
      local ok, r = pcall(require, "cannonball/report")
      report = ok and r or nil
    end
    if report and report.log then report.log(level, msg) end
  end,
  setTimeOfDay = function(tod)
    local env = g("core_environment")
    if type(env) == "table" and env.getTimeOfDay and env.setTimeOfDay then
      pcall(function()
        local t = env.getTimeOfDay() or {}
        t.time = tod
        t.play = false
        env.setTimeOfDay(t)
      end)
    end
  end,
  vehicle = function() return nil end, -- replaced by cannonball_vehicle glue in M3
}

M.settings = {
  syncTimeOfDay = true,
  units = "mph",
}

-- Controller state (not saved directly; the run is).
local S = {
  run = nil, acc = 0, uiAcc = 0, saveAcc = 0, stateAcc = 0, todAcc = 0, geoAcc = 0,
  legIndex = 1, legs = nil, geometryVersion = nil, lastState = nil, toasts = {},
  listeners = {},
}
M._S = S

-- Listeners: other cannonball extensions react to run events here.
function M.addListener(fn) S.listeners[#S.listeners + 1] = fn end

local function notify(text, seconds)
  M.env.earth.notify(text, seconds or 6)
  S.toasts[#S.toasts + 1] = { text = text, at = M.env.now() }
  if #S.toasts > 5 then table.remove(S.toasts, 1) end
  M.env.log("I", text)
end
M.notify = notify

-- Saving ----------------------------------------------------------------------

local function runDir(id) return M.env.storage.runDir(id) end

function M.save()
  local run = S.run
  if not run then return false end
  run.savedAt = M.env.now()
  local ok = M.env.storage.writeJson(runDir(run.id) .. "/snapshot.json", run)
  M.env.storage.writeJson(M.env.storage.ROOT .. "/current.json", { id = run.id, active = runCore.isActive(run) })
  return ok
end

local function appendEvent(ev)
  if not S.run then return end
  M.env.storage.append(runDir(S.run.id) .. "/events.jsonl", json.encode(ev))
end

-- GPS legs ----------------------------------------------------------------------

function M.planLegs()
  local run = S.run
  if not run then return nil end
  local stops = routeCore.splitLongGaps(routeCore.allStops(run.route))
  S.legs = routeCore.legs(stops)
  return S.legs
end

-- Points still ahead in the current leg, from the next unreached stop.
function M.setGps(legIndex)
  if not S.legs then M.planLegs() end
  legIndex = legIndex or S.legIndex or 1
  local leg = S.legs and S.legs[legIndex]
  if not leg then return false, "no leg " .. tostring(legIndex) end
  S.legIndex = legIndex
  if S.run then S.run.legIndex = legIndex end
  local ok, why = M.env.earth.gpsSetRoute(routeCore.gpsPoints(leg))
  if not ok then
    -- Older Earth without gpsSetRoute: aim at the leg's destination.
    local dest = leg.points[#leg.points]
    ok, why = M.env.earth.gpsSet(dest.lat, dest.lon, dest.name)
  end
  S.geometryVersion = nil
  return ok, why
end

-- Straight-line estimate of what is left after the current leg.
local function restAfterLeg(legIndex)
  if not S.legs then return 0 end
  local total = 0
  for i = legIndex + 1, #S.legs do
    local leg = S.legs[i]
    local prev = leg.from
    for _, p in ipairs(leg.points) do
      total = total + require("cannonball/core/geo").distance(prev, p)
      prev = p
    end
  end
  return total * routeCore.ROAD_FACTOR
end

-- Metres left: the tracker on a full planned geometry if prep made one,
-- else Earth's remaining distance on this leg plus an estimate for the rest.
function M.distanceLeft()
  local run = S.run
  if not run then return nil end
  if run.where and run.route.geometry and run.route.geometryComplete then return run.where.left end
  local gps = M.env.earth.gps()
  if type(gps) == "table" and gps.remaining then
    return gps.remaining + restAfterLeg(S.legIndex or 1)
  end
  if run.pos then
    local geo = require("cannonball/core/geo")
    return geo.distance(run.pos, run.route.challenge.finish) * routeCore.ROAD_FACTOR
  end
  return nil
end

-- Pick up the planned geometry of the current leg from Earth, for the
-- corridor warning when there is no full prepared geometry.
local function refreshGeometry()
  local run = S.run
  if not run or run.route.geometryComplete then return end
  local gr = M.env.earth.routeGeometry()
  if gr and gr.version ~= S.geometryVersion and #gr.points > 1 then
    S.geometryVersion = gr.version
    runCore.setGeometry(run, gr.points)
  end
end

-- Runs ----------------------------------------------------------------------------

-- Build a route from a built-in challenge key or a challenge table.
-- opts: challenge ("c2c"), points, name, startDate, startTime, preset, avgMph.
function M.buildRoute(opts)
  opts = opts or {}
  local ch = type(opts.challenge) == "table" and opts.challenge or challenge.builtin(opts.challenge or "c2c")
  if not ch then return nil, "unknown challenge " .. tostring(opts.challenge) end
  local r = routeCore.new(ch, opts.name)
  r.points = opts.points or {}
  routeCore.withCheckpoints(r)
  for k, v in pairs(opts) do
    if k == "startDate" or k == "startTime" or k == "preset" or k == "avgMph" or k == "corridor" then
      r.settings[k] = v
    end
  end
  return r
end

-- Simulated start time: the chosen local date/time at the start zone, or now.
local function simStart(r, now)
  local s = r.settings or {}
  if not s.startDate then return now end
  local st = r.challenge.start
  local stateGuess = s.startState or (st.lon < -114 and "CA" or "NY")
  local probe = clock.simStartFrom(s.startDate, s.startTime or "06:00", -5) or now
  local off = timeutil.offsetFor(stateGuess, st.lon, probe)
  return clock.simStartFrom(s.startDate, s.startTime or "06:00", off) or now
end

-- Create and stage a new run. Returns the run or nil, why.
function M.newRun(opts)
  if S.run and runCore.isActive(S.run) and not (opts and opts.replace) then
    return nil, "a run is already active; abandon it first"
  end
  local r, why = M.buildRoute(opts)
  if not r then return nil, why end
  local now = M.env.now()
  local run
  run, why = runCore.create(r, {
    now = now, simStartUtc = simStart(r, now), modVersion = M.modVersion(), preset = r.settings.preset,
    car = opts and opts.car, salt = math.random(1, 1e9),
  })
  if not run then return nil, why end
  S.run = run
  S.todSynced = false
  S.legIndex = 1
  S.legs = nil
  M.planLegs()
  M.setGps(1)
  M.save()
  appendEvent({ type = "created", t = now, challenge = run.challengeId, route = run.routeId })
  notify("Run staged: " .. r.name .. ". The clock starts when you leave the start zone.")
  for _, fn in ipairs(S.listeners) do pcall(fn, { type = "created", t = now }, run) end
  return run
end

function M.modVersion()
  local ok, report = pcall(require, "cannonball/report")
  return ok and report.MOD_VERSION or "unknown"
end

-- Load the last active run after the game starts. Returns run, secondsAway.
function M.continueRun(id)
  local st = M.env.storage
  if not id then
    local cur = st.readJson(st.ROOT .. "/current.json")
    id = cur and cur.id
  end
  if not id then return nil, "no saved run" end
  local data = st.readJson(runDir(id) .. "/snapshot.json")
  if not data then return nil, "save for run " .. id .. " not found" end
  if data.v ~= runCore.SAVE_VERSION then return nil, "save version " .. tostring(data.v) .. " not supported" end
  S.run = data
  S.todSynced = false
  local now = M.env.now()
  local away = runCore.resume(data, now)
  S.legIndex = data.legIndex or 1
  S.legs = nil
  M.planLegs()
  if runCore.isActive(data) then M.setGps(S.legIndex) end
  appendEvent({ type = "resumed", t = now, away = away })
  if away > 60 then
    notify(string.format("Welcome back. You were away %s, and the clock kept running.", timeutil.formatShort(away)), 10)
  end
  for _, fn in ipairs(S.listeners) do pcall(fn, { type = "resumed", t = now, away = away }, data) end
  return data, away
end

function M.abandon()
  if not S.run then return false end
  local ev = runCore.endRun(S.run, "abandoned", M.env.now())
  if ev then appendEvent(ev) end
  M.save()
  notify("Run abandoned.")
  return true
end

function M.currentRun() return S.run end

-- Ticking ------------------------------------------------------------------------

-- Events the player should see as a message.
local function describe(ev)
  if ev.type == "started" then return "The clock is running. Good luck." end
  if ev.type == "checkpoint" then return "Checkpoint reached: " .. tostring(ev.name or ev.index) end
  if ev.type == "area" then return string.format("Entered %s. %d states to go.", states.name(ev.state), ev.left or 0) end
  if ev.type == "run_finished" then return "Finished! Time " .. timeutil.formatDuration(ev.time) end
  if ev.type == "run_ended" then return "Run over: " .. tostring(ev.reason) end
  if ev.type == "penalty" then
    return string.format("+%s penalty (%s)", timeutil.formatShort(ev.seconds), tostring(ev.reason))
  end
  if ev.type == "left_corridor" then
    return "You left the prepared corridor. Roads here weren't checked, so a glitch can't be marked game fault."
  end
  if ev.type == "rejoined_corridor" then return "Back on the prepared corridor." end
  if ev.type == "clock_flag" then return "Clock check: " .. tostring(ev.detail) .. ". The run is marked unverified." end
  if ev.message then return ev.message end
  return nil
end

M.IMPORTANT = {
  started = true, checkpoint = true, area = true, run_finished = true, run_ended = true, penalty = true,
  clock_flag = true, state_changed = true, left_corridor = true,
}

-- Build a sample from the game. Systems in later milestones add fields
-- (fuel, damage) through M.env.vehicle().
function M.sample()
  local pose = M.env.earth.pose()
  if type(pose) ~= "table" or pose.camera then return nil end
  local s = { lat = pose.lat, lon = pose.lon, speed = pose.speed or 0, heading = pose.heading, alt = pose.alt }
  s.state = S.lastState
  local veh = M.env.vehicle()
  if type(veh) == "table" then for k, v in pairs(veh) do s[k] = v end end
  return s
end

function M.view()
  local run = S.run
  if not run then
    return { status = "none", compatibility = M.env.earth.compatibility(), toasts = S.toasts }
  end
  local now = M.env.now()
  local v = runCore.view(run, now, M.distanceLeft())
  v.toasts = S.toasts
  v.leg = S.legIndex
  v.legs = S.legs and #S.legs or 0
  v.compatibility = M.env.earth.compatibility()
  if run.clock and run.pos then
    local lt = clock.localTimeAt(run.clock, now, run.state, run.pos.lon)
    v.localTime = lt.text
    v.localDate = lt.date
    v.zone = lt.zone
  end
  local ms = M.env.earth.speedLimit()
  v.speedLimitMs = ms
  for _, fn in ipairs(M.viewExtras) do pcall(fn, v, run, now) end
  return v
end

-- Other extensions add HUD fields: fn(view, run, now).
M.viewExtras = {}

function M.tick(dtReal)
  local run = S.run
  if not run or not runCore.isActive(run) then return {} end
  local now = M.env.now()
  S.stateAcc = S.stateAcc + dtReal
  if S.stateAcc >= M.STATE_EVERY or not S.lastState then
    S.stateAcc = 0
    S.lastState = M.env.earth.stateCode() or S.lastState
  end
  if M.env.earth.rebasing() then return {} end
  local sample = M.sample()
  local events = runCore.tick(run, now, dtReal, sample)
  local saveNow = false
  for _, ev in ipairs(events) do
    appendEvent(ev)
    if M.IMPORTANT[ev.type] then saveNow = true end
    local text = describe(ev)
    if text and M.IMPORTANT[ev.type] and ev.type ~= "state_changed" then notify(text) end
    for _, fn in ipairs(S.listeners) do pcall(fn, ev, run) end
  end
  S.saveAcc = S.saveAcc + dtReal
  if saveNow or S.saveAcc >= M.SAVE_EVERY then
    S.saveAcc = 0
    M.save()
  end
  S.geoAcc = S.geoAcc + dtReal
  if S.geoAcc >= M.GEOMETRY_EVERY then
    S.geoAcc = 0
    refreshGeometry()
  end
  S.todAcc = S.todAcc + dtReal
  if M.settings.syncTimeOfDay and run.clock and run.pos and (S.todAcc >= M.TOD_EVERY or not S.todSynced) then
    S.todAcc = 0
    S.todSynced = true
    local lt = clock.localTimeAt(run.clock, now, run.state, run.pos.lon)
    M.env.setTimeOfDay(lt.tod)
  end
  return events
end

-- Game hooks -----------------------------------------------------------------------

function M.onUpdate(dtReal)
  dtReal = dtReal or 0
  S.acc = S.acc + dtReal
  if S.acc >= 1 / M.TICK_HZ then
    local dt = S.acc
    S.acc = 0
    local ok, err = pcall(M.tick, dt)
    if not ok then M.env.log("E", "tick failed: " .. tostring(err)) end
  end
  S.uiAcc = S.uiAcc + dtReal
  if S.uiAcc >= 1 / M.UI_HZ then
    S.uiAcc = 0
    local ok, v = pcall(M.view)
    if ok then M.env.ui("CannonballState", v) end
  end
end

function M.onBeamNGEarthRouteArrived()
  if not S.run or not runCore.isActive(S.run) then return end
  if S.legs and S.legIndex < #S.legs then
    M.setGps(S.legIndex + 1)
    notify(string.format("Leg %d of %d. GPS set to the next stops.", S.legIndex, #S.legs))
  end
end

function M.onBeamNGEarthWorldReady()
  if S.run and runCore.isActive(S.run) then M.setGps(S.legIndex) end
end

function M.onExtensionLoaded()
  local ok, run = pcall(M.continueRun)
  if ok and run then M.env.log("I", "resumed run " .. tostring(run.id)) end
end

function M.onSaveRequested() M.save() end

-- Called before the game quits (onPreExit) and when unloading.
function M.onPreExit() M.save() end
function M.onExtensionUnloaded() M.save() end

-- UI entry points (called with bngApi.engineLua from the apps) -----------------

function M.uiNewRun(optsJson)
  local opts = type(optsJson) == "string" and json.tryDecode(optsJson) or optsJson or {}
  local run, why = M.newRun(opts)
  if not run then notify("Couldn't start the run: " .. tostring(why)) end
  M.env.ui("CannonballState", M.view())
  return run ~= nil
end

function M.uiContinue()
  local run, why = M.continueRun()
  if not run then notify("Nothing to continue: " .. tostring(why)) end
  M.env.ui("CannonballState", M.view())
end

function M.uiAbandon() M.abandon(); M.env.ui("CannonballState", M.view()) end
function M.uiRefresh() M.env.ui("CannonballState", M.view()) end
function M.uiSetGps() M.setGps(S.legIndex) end

-- Test helper: forget the in-memory state.
function M._reset()
  S.run = nil; S.acc = 0; S.uiAcc = 0; S.saveAcc = 0; S.stateAcc = 0; S.todAcc = 0; S.geoAcc = 0
  S.legIndex = 1; S.legs = nil; S.geometryVersion = nil; S.lastState = nil; S.toasts = {}; S.listeners = {}
end

return M
