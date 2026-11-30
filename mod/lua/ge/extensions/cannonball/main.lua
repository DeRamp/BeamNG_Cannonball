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
local rules = require("cannonball/core/rules")
local fuel = require("cannonball/core/fuel")
local repair = require("cannonball/core/repair")
local telemetry = require("cannonball/core/telemetry")
local lockouts = require("cannonball/core/lockouts")
local police = require("cannonball/core/police")
local weather = require("cannonball/core/weather")
local countermeasures = require("cannonball/core/countermeasures")
local splits = require("cannonball/core/splits")
local records = require("cannonball/core/records")
local ghost = require("cannonball/core/ghost")

-- Systems in tick order (M3). Later milestones register theirs too.
runCore.registerSystem("fuel", fuel)
runCore.registerSystem("repair", repair)
runCore.registerSystem("weather", weather)
runCore.registerSystem("police", police)
runCore.registerSystem("splits", splits)
runCore.registerSystem("telemetry", telemetry)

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
  -- Latest vehicle report {fuelL, fuelCapL, damage, engineDead}.
  vehicle = function()
    local v = g("cannonball_vehicles")
    return v and v.latest and v.latest() or nil
  end,
  -- Apply a vehicle action (setFuel, repair, freeze). Returns true if handled.
  vehicleAction = function(a)
    local v = g("cannonball_vehicles")
    return v and v.apply and v.apply(a) or false
  end,
  -- What the lockouts look at; nil fields are simply not checked.
  world = function()
    local v = g("cannonball_vehicles")
    return v and v.world and v.world() or {}
  end,
  car = function()
    local v = g("cannonball_vehicles")
    return v and v.carFingerprint and v.carFingerprint() or nil
  end,
}

M.settings = {
  ghost = false, -- optional 10 Hz pose ghost (GDD 9.6), off by default
  splitColumns = { "time", "distance", "average", "top", "stops" },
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
  M.writeTelemetry()
  local geom = run.route.geometry
  if run.route.geometryComplete then run.route.geometry = nil end -- kept in geometry.json
  local ok = M.env.storage.writeJson(runDir(run.id) .. "/snapshot.json", run)
  run.route.geometry = geom
  M.env.storage.writeJson(M.env.storage.ROOT .. "/current.json", { id = run.id, active = runCore.isActive(run) })
  if S.ghost and S.ghost.n > 0 then
    M.env.storage.write(string.format("%s/ghost_%d.txt", runDir(run.id), run.clock and run.clock.sessions or 1),
      ghost.encode(S.ghost))
  end
  return ok
end

-- Write sealed telemetry blocks, one file each; never rewritten.
function M.writeTelemetry()
  local run = S.run
  if not run or not run.sys.telemetry then return end
  for _, b in ipairs(telemetry.take(run)) do
    M.env.storage.writeJson(string.format("%s/telemetry/%06d.json", runDir(run.id), b.n), b)
  end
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
  local rs = rules.resolve(r.settings.preset, opts and opts.rules or { aggressivePolice = opts and opts.aggressivePolice })
  local world = M.env.world() or {}
  local run
  run, why = runCore.create(r, {
    now = now, simStartUtc = simStart(r, now), modVersion = M.modVersion(), preset = rs.preset, rules = rs,
    car = (opts and opts.car) or M.env.car(), salt = math.random(1, 1e9),
    meta = { modListHash = world.modListHash },
  })
  if not run then return nil, why end
  local gear = opts and opts.countermeasures or {}
  local okGear, gearErrs = countermeasures.validate(gear)
  if not okGear then return nil, table.concat(gearErrs, "; ") end
  run.countermeasures = gear
  run.lockBase = lockouts.baseline(world)
  run.violations = {}
  run.progress.mustEnterStart = true
  S.run = run
  S.todSynced = false
  S.legIndex = 1
  S.legs = nil
  M.planLegs()
  M.setGps(1)
  -- Take the car to the start zone (fair: nothing has started yet).
  local st0 = r.challenge.start
  if not (run.pos and require("cannonball/core/geo").inZone(run.pos, st0)) and not (opts and opts.noTeleport) then
    M.env.earth.teleport(st0.lat, st0.lon, st0.name or "Start")
  end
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
  local geomData = st.readJson(runDir(id) .. "/geometry.json")
  if geomData and geomData.points then
    runCore.setGeometry(data, geomData.points)
    data.route.geometryComplete = true
  end
  local now = M.env.now()
  local away = runCore.resume(data, now)
  -- The car is exactly where you left it, parked, with the fuel it had (GDD 4).
  if runCore.isActive(data) and data.pos and data.status == "running" then
    M.env.earth.teleport(data.pos.lat, data.pos.lon, "Where you left the car")
    local f = data.sys.fuel
    if f and f.litres then runCore.queueAction(data, { type = "setFuel", litres = f.litres }) end
  end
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
  if S.run.sys.telemetry then telemetry.flush(S.run, M.env.now()) end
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
  if ev.type == "out_of_fuel" then
    if ev.outcome == "end" then return "Out of fuel. Iron Man: the run is over." end
    return string.format("Out of fuel. Towed %.1f miles back to %s.", ev.towMiles or 0, tostring(ev.to))
  end
  if ev.type == "arrested" then
    return ev.outcome == "end" and "Arrested. Iron Man: the run is over." or "Arrested. The time penalty is added."
  end
  if ev.type == "repair_done" then return "Repair done. Drive on." end
  if ev.type == "refuel_done" then return "Tank full." end
  if ev.type == "crash" then return "Crash. Stop and press Repair when you're ready." end
  if ev.message then return ev.message end
  return nil
end

M.IMPORTANT = {
  police_stop = true, ticket = true, ticket_done = true, pursuit_started = true, escaped = true, arrested = true,
  scanner = true,
  out_of_fuel = true, repair_done = true, refuel_done = true, crash = true, fuel_anomaly = true, lockout = true,
  repair_started = true,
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
  s.limitMs = M.env.earth.speedLimit()
  s.wx = S.lastWeather
  local run = S.run
  if run and run.clock then
    local lt = clock.localTimeAt(run.clock, M.env.now(), s.state, s.lon)
    s.localHours = lt.hours
    s.night = lt.hours < 6 or lt.hours >= 20
    s.localDate = lt.date
  end
  s.lightsOff = S.lightsOff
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
  v.fuel = fuel.view(run)
  v.repair = repair.view(run)
  v.board = M.board()
  v.preset = run.rules and rules.LABELS[run.rules.preset]
  v.violations = run.violations and #run.violations or 0
  local pv = police.view(run)
  if pv then
    v.heat = pv.heat
    v.pursuit = pv.pursuit
    v.policeStop = pv.stop
    v.detector = pv.detector
    v.messages = pv.messages
  end
  v.weather = run.sys.weather and run.sys.weather.text
  M.addMarkers(v, run)
  for _, fn in ipairs(M.viewExtras) do pcall(fn, v, run, now) end
  return v
end

-- Record and past-run markers (GDD 9.4).
function M.addMarkers(v, run)
  if not run.clock or not v.projectedTotal then return end
  local tr = run.route.geometryComplete and runCore.tracker(run)
  local length = tr and tr.total or routeCore.plannedLength(run.route)
  local me = { elapsed = v.elapsed, routeLength = length, done = run.stats.distance, projectedTotal = v.projectedTotal }
  local list = {}
  if run.route.challenge.records then
    for _, m in ipairs(records.markers(me)) do list[#list + 1] = m end
  end
  for _, pr in ipairs(S.pastRuns or {}) do
    if pr.challengeId == run.challengeId then list[#list + 1] = records.runMarker(pr.label, pr.trace, pr.time, me) end
  end
  table.sort(list, function(a, b) return math.abs(a.gap or 1e12) < math.abs(b.gap or 1e12) end)
  v.markers = {}
  for i = 1, math.min(6, #list) do v.markers[i] = list[i] end
  v.marker = records.callout(list)
  if v.paceEstimate then return end -- no callouts on the early estimate
  run.meta.beaten = run.meta.beaten or {}
  for _, m in ipairs(records.newlyBeaten(list, run.meta.beaten)) do
    notify("Projected to beat " .. m.label .. "!")
  end
end

-- Splits table for the splits app.
function M.splits(dim, columns)
  if not S.run then return {} end
  return splits.table(S.run, dim or "state", columns or M.settings.splitColumns)
end

function M.uiSplits(dim)
  M.env.ui("CannonballSplits", { dim = dim or "state", columns = M.settings.splitColumns,
    rows = M.splits(dim or "state") })
end

-- Read a run's telemetry blocks back from disk, in order.
function M.readTelemetry(id)
  local st = M.env.storage
  local blocks = {}
  local n = 0
  while true do
    local b = st.readJson(string.format("%s/telemetry/%06d.json", st.runDir(id), n))
    if not b then break end
    blocks[#blocks + 1] = b
    n = n + 1
  end
  return blocks
end

-- A small summary of a finished or ended run (for markers and the runs list).
function M.writeSummary(run)
  M.writeTelemetry()
  local rows = {}
  for _, b in ipairs(M.readTelemetry(run.id)) do
    for _, r in ipairs(b.rows or {}) do rows[#rows + 1] = r end
  end
  local trace = #rows > 0 and records.trace(rows, run.clock and run.clock.startedAt) or {}
  local sum = {
    id = run.id, status = run.status, time = run.finalTime, challengeId = run.challengeId, routeId = run.routeId,
    name = run.route.name, preset = run.rules and run.rules.preset, board = M.board(),
    date = run.startedAt and timeutil.fields(run.startedAt) and string.format("%04d-%02d-%02d",
      timeutil.fields(run.startedAt).year, timeutil.fields(run.startedAt).month, timeutil.fields(run.startedAt).day),
    miles = require("cannonball/core/geo").miles(run.stats.distance), trace = trace,
  }
  M.env.storage.writeJson(runDir(run.id) .. "/summary.json", sum)
  return sum
end

-- Past finished runs of the same challenge, as markers (personal bests).
function M.loadPastRuns()
  S.pastRuns = {}
  local st = M.env.storage
  for _, id in ipairs(st.list(st.ROOT .. "/runs")) do
    local sum = st.readJson(st.runDir(id) .. "/summary.json")
    if sum and sum.status == "finished" and sum.trace then
      S.pastRuns[#S.pastRuns + 1] = { label = "You, " .. tostring(sum.date or id), trace = sum.trace,
        time = sum.time, challengeId = sum.challengeId }
    end
  end
  return S.pastRuns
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
    S.lastWeather = M.env.earth.weather() or S.lastWeather
  end
  if M.env.earth.rebasing() then return {} end
  local sample = M.sample()
  if sample then
    sample.reason = repair.reason(run) or police.reason(run) or (run.sys.fuel and run.sys.fuel.refueling and "fuel")
      or sample.reason
    S.lastSample = sample
  end
  local events = runCore.tick(run, now, dtReal, sample)
  M.checkLockouts(dtReal, sample, events)
  M.applyActions()
  local saveNow = false
  for _, ev in ipairs(events) do
    appendEvent(ev)
    if ev.type == "run_finished" or ev.type == "run_ended" then
      telemetry.flush(run, now)
      pcall(M.writeSummary, run)
    end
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
  S.stationAcc = (S.stationAcc or 1e9) + dtReal
  if run.pos and S.stationAcc >= 30 then
    S.stationAcc = 0
    M.env.earth.gasStations(run.pos.lat, run.pos.lon, 3000, function(list)
      if S.run == run then fuel.addStations(run, list) end
    end)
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

-- Apply what the systems queued (fuel, repair, freeze, teleport).
function M.applyActions()
  local run = S.run
  if not run then return end
  for _, a in ipairs(runCore.takeActions(run)) do
    if a.type == "teleport" then
      M.env.earth.teleport(a.lat, a.lon, a.name)
    elseif not M.env.vehicleAction(a) then
      M.env.log("W", "no handler for action " .. tostring(a.type))
    end
  end
end

-- Lockouts once a second while the clock runs (GDD 5.4).
local lockAcc = 0
function M.checkLockouts(dt, sample, events)
  local run = S.run
  if not run or run.status ~= "running" or not run.lockBase then return end
  lockAcc = lockAcc + (dt or 0)
  if lockAcc < 1 then return end
  lockAcc = 0
  local w = M.env.world() or {}
  w.speed = sample and sample.speed
  run.lockSeen = run.lockSeen or {}
  local found = lockouts.check(run.lockBase, w, run.lockSeen, {
    carSwap = run.rules and run.rules.carSwap, trafficCounts = true, trafficManaged = true,
  })
  for _, v in ipairs(found) do M.addViolation(v, events) end
end

function M.addViolation(v, events)
  local run = S.run
  if not run then return end
  run.violations = run.violations or {}
  run.violations[#run.violations + 1] = { rule = v.rule, text = v.text, severity = v.severity, t = M.env.now() }
  if v.severity == "unranked" then run.meta.unranked = true end
  local ev = { type = "lockout", rule = v.rule, message = v.text .. (v.severity == "unranked" and
    ". This run is now unranked." or ". The run is flagged."), t = M.env.now() }
  appendEvent(ev)
  if events then events[#events + 1] = ev end
  notify(ev.message)
end

-- Player actions -------------------------------------------------------------------

function M.requestRepair()
  local run = S.run
  if not run or run.status ~= "running" then return false, "no running run" end
  local s = S.lastSample or M.sample() or {}
  local evs = {}
  local ok, res = repair.request(run, M.env.now(), s, function(ev) evs[#evs + 1] = ev end)
  for _, ev in ipairs(evs) do appendEvent(ev) end
  M.applyActions()
  if not ok then notify("Can't repair: " .. tostring(res)) return false, res end
  if res.kind == "end" then notify("The car is totaled. Iron Man: the run is over.") M.save() return true end
  notify(string.format("%s: %s. The clock keeps running.", res.kind == "repair" and "Repairing" or
    (res.kind == "tow" and "Tow truck called, car will be fixed" or "Respawning"), timeutil.formatShort(res.wait)))
  M.save()
  return true
end

function M.requestRefuel()
  local run = S.run
  if not run or run.status ~= "running" then return false, "no running run" end
  local ok, why = fuel.requestRefuel(run, S.lastSample or M.sample() or {})
  if ok then notify("Refueling at about 9 gallons a minute. Stay stopped.") else notify("Can't refuel: " .. why) end
  return ok, why
end

-- Arcade save slots (GDD 9.5). Other presets can't go back.
function M.saveSlot(n)
  local run = S.run
  if not run or not (run.rules and run.rules.reloadAllowed) then return false, "only Arcade has save slots" end
  return M.env.storage.writeJson(string.format("%s/slot%d.json", runDir(run.id), tonumber(n) or 1), run)
end

function M.loadSlot(n)
  local run = S.run
  if not run or not (run.rules and run.rules.reloadAllowed) then return false, "only Arcade has save slots" end
  local data = M.env.storage.readJson(string.format("%s/slot%d.json", runDir(run.id), tonumber(n) or 1))
  if not data then return false, "slot is empty" end
  data.meta = data.meta or {}
  data.meta.reloaded = true
  -- Time never goes back, even in Arcade: keep the real clock.
  data.clock = run.clock
  data.penaltyTotal = math.max(data.penaltyTotal or 0, 0)
  S.run = data
  if data.pos then M.env.earth.teleport(data.pos.lat, data.pos.lon, "Save slot " .. tostring(n)) end
  local f = data.sys.fuel
  if f and f.litres then runCore.queueAction(data, { type = "setFuel", litres = f.litres }) end
  M.applyActions()
  M.save()
  return true
end

-- Leaderboard class right now.
function M.board()
  local run = S.run
  if not run or not run.rules then return nil end
  return rules.classify(run.rules, {
    carClass = run.car and run.car.class,
    debugUsed = (run.meta and (run.meta.debugUsed or run.meta.unranked)) or run.route.challenge.test,
    reloaded = run.meta and run.meta.reloaded, cleared = run.prep and run.prep.cleared or false,
    verified = runCore.verified(run),
  })
end

-- Game hooks -----------------------------------------------------------------------

function M.onUpdate(dtReal)
  dtReal = dtReal or 0
  if M.settings.ghost and S.run and S.run.status == "running" then
    S.ghostAcc = (S.ghostAcc or 0) + dtReal
    if S.ghostAcc >= 1 / ghost.HZ then
      S.ghostAcc = 0
      local p = M.env.earth.pose()
      if p and not p.camera then
        S.ghost = S.ghost or ghost.new()
        ghost.add(S.ghost, { t = M.env.now() + (S.subSecond or 0), lat = p.lat, lon = p.lon, speed = p.speed,
          heading = p.heading })
      end
    end
  end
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

-- BeamNG.Earth add-on options (beamngEarth_addon.json at the mod's root).
function M.applyOptions(values)
  if type(values) ~= "table" then return end
  if values.syncTimeOfDay ~= nil then M.settings.syncTimeOfDay = values.syncTimeOfDay end
  if values.ghost ~= nil then M.settings.ghost = values.ghost end
  local world = g("cannonball_world")
  if world and world.settings then
    if values.maxTraffic then world.settings.maxPool = values.maxTraffic end
    if values.manageTraffic ~= nil then world.settings.manageTraffic = values.manageTraffic end
    if values.fixAiRoads ~= nil then world.settings.fixNavgraph = values.fixAiRoads end
    if values.watchTraffic ~= nil then world.settings.watchTraffic = values.watchTraffic end
  end
  if values.roadFixes ~= nil then M.settings.roadFixes = values.roadFixes end
end

function M.onBeamNGEarthAddonOptions(info)
  if type(info) == "table" and (info.id == nil or info.id == "cannonball") then M.applyOptions(info.values) end
end

-- Export the current (or a given) run to settings/cannonball/exports/.
function M.exportRun(id)
  local run = S.run
  if id and (not run or run.id ~= id) then run = M.env.storage.readJson(runDir(id) .. "/snapshot.json") end
  if not run then return nil, "no run" end
  M.writeTelemetry()
  local path, file = require("cannonball/export").write(M, run)
  notify(string.format("Run exported to %s. Checks: %s", path, file.check.ok and "passed" or
    (#file.check.problems .. " problem(s)")))
  return path, file
end

function M.uiExport() M.exportRun() end

function M.onExtensionLoaded()
  pcall(function() M.applyOptions(M.env.earth.addonOptions("cannonball")) end)
  pcall(M.loadPastRuns)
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
function M.uiRepair() M.requestRepair() end
-- Light kill switches (needs the part): lights off at night is harder to see, riskier if seen.
function M.uiLights(off)
  local run = S.run
  if off and not (run and police.gear(run).light_kill) then notify("No light kill switches fitted.") return end
  S.lightsOff = off and true or nil
  local getVeh = g("getPlayerVehicle")
  local veh = type(getVeh) == "function" and getVeh(0)
  if veh then pcall(function() veh:queueLuaCommand("electrics.setLightsState(" .. (off and 0 or 1) .. ")") end) end
end
function M.uiRefuel() M.requestRefuel() end
function M.uiStopRefuel() if S.run then fuel.stopRefuel(S.run) end end
function M.uiSaveSlot(n) local ok, why = M.saveSlot(n) notify(ok and ("Saved to slot " .. n) or why) end
function M.uiLoadSlot(n) local ok, why = M.loadSlot(n) notify(ok and ("Loaded slot " .. n) or why) end

-- Test helper: forget the in-memory state.
function M._reset()
  S.run = nil; S.acc = 0; S.uiAcc = 0; S.saveAcc = 0; S.stateAcc = 0; S.todAcc = 0; S.geoAcc = 0
  S.legIndex = 1; S.legs = nil; S.geometryVersion = nil; S.lastState = nil; S.toasts = {}; S.listeners = {}
  S.lastSample = nil; S.lightsOff = nil; S.lastWeather = nil; S.pastRuns = nil; S.ghost = nil
end

return M
