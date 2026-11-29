local runCore = require("cannonball/core/run")
local route = require("cannonball/core/route")
local challenge = require("cannonball/core/challenge")
local geo = require("cannonball/core/geo")
local H = require("helpers")
local T = {}

local function newRun(key)
  local r = route.withCheckpoints(route.new(challenge.builtin(key or "c2c")))
  return assert(runCore.create(r, { now = 1000, id = "test" }))
end

local function outside(run, m)
  local p = geo.offset(run.route.challenge.start, 270, m or 1000)
  return { lat = p.lat, lon = p.lon, speed = 30, state = "NY" }
end

function T.staged_until_leaving_start()
  local run = newRun()
  H.eq(run.status, "staged")
  local s = run.route.challenge.start
  runCore.tick(run, 1001, 0.25, { lat = s.lat, lon = s.lon, speed = 0, state = "NY" })
  H.eq(run.status, "staged")
  H.eq(runCore.elapsed(run, 5000), 0)
  local ev = runCore.tick(run, 1010, 0.25, outside(run))
  H.truthy(H.find(ev, "started"))
  H.eq(run.status, "running")
  H.eq(runCore.elapsed(run, 1010 + 3600), 3600)
end

function T.penalties_add_to_the_clock()
  local run = newRun()
  runCore.tick(run, 1000, 0.25, outside(run))
  runCore.addPenalty(run, "tow", 1800, 1100)
  H.eq(runCore.elapsed(run, 1100), 100 + 1800)
  H.eq(run.stats.penalties, 1800)
  runCore.addPenalty(run, "weird", -50, 1100)
  H.eq(run.penaltyTotal, 1800, "a penalty never removes time")
end

function T.finishing_freezes_time()
  local run = newRun()
  runCore.tick(run, 1000, 0.25, outside(run))
  local f = run.route.challenge.finish
  local ev = runCore.tick(run, 1000 + 100000, 0.25, { lat = f.lat, lon = f.lon, speed = 0, state = "CA" })
  H.truthy(H.find(ev, "run_finished"))
  H.eq(run.status, "finished")
  H.eq(runCore.elapsed(run, 1000 + 200000), 100000)
  H.eq(#runCore.tick(run, 1000 + 200001, 0.25, {}), 0, "no ticks after the finish")
end

function T.end_run_and_inactive()
  local run = newRun()
  runCore.tick(run, 1000, 0.25, outside(run))
  local ev = runCore.endRun(run, "out_of_fuel", 2000)
  H.eq(ev.type, "run_ended"); H.eq(run.status, "ended"); H.eq(run.finalTime, 1000)
  H.falsy(runCore.isActive(run))
  H.eq(runCore.endRun(run, "again", 3000), nil)
end

function T.state_changes_are_events()
  local run = newRun()
  runCore.tick(run, 1000, 0.25, outside(run))
  local s = outside(run, 2000); s.state = "NJ"
  local ev = runCore.tick(run, 1001, 0.25, s)
  local sc = H.find(ev, "state_changed")
  H.eq(sc.from, "NY"); H.eq(sc.to, "NJ")
end

function T.resume_counts_time_away()
  local run = newRun()
  runCore.tick(run, 1000, 0.25, outside(run))
  runCore.tick(run, 1100, 0.25, outside(run))
  local away = runCore.resume(run, 1100 + 7200)
  H.eq(away, 7200)
  H.eq(runCore.elapsed(run, 1100 + 7200), 7300)
end

function T.systems_plug_in_and_survive_restore()
  local calls = { init = 0, tick = 0, restore = 0 }
  runCore.registerSystem("probe", {
    init = function(run) calls.init = calls.init + 1; run.sys.probe.n = 0 end,
    tick = function(run, _, _, _, emit)
      calls.tick = calls.tick + 1
      run.sys.probe.n = run.sys.probe.n + 1
      if run.sys.probe.n == 2 then emit({ type = "probe_event" }) end
    end,
    restore = function() calls.restore = calls.restore + 1 end,
  })
  local run = newRun()
  runCore.tick(run, 1000, 0.25, outside(run))
  local ev = runCore.tick(run, 1001, 0.25, outside(run))
  H.truthy(H.find(ev, "probe_event"))
  runCore.resume(run, 1100)
  H.eq(calls.init, 1); H.eq(calls.tick, 2); H.eq(calls.restore, 1)
  runCore.registerSystem("probe", {}) -- neutralise for other tests
end

function T.tracker_on_geometry_and_view()
  local run = newRun()
  local s, f = run.route.challenge.start, run.route.challenge.finish
  runCore.setGeometry(run, { { lat = s.lat, lon = s.lon }, { lat = f.lat, lon = f.lon } })
  runCore.tick(run, 1000, 0.25, outside(run, 300))
  local v = runCore.view(run, 1000)
  H.truthy(v.left and v.left > 3.9e6, "left " .. tostring(v.left))
  H.eq(v.status, "running")
  H.truthy(v.verified)
  H.eq(v.debug, false)
end

function T.bad_route_is_refused()
  local r = route.new(challenge.builtin("c2c2c")) -- missing its checkpoint
  local run, why = runCore.create(r, { now = 1 })
  H.eq(run, nil); H.has(why, "checkpoint")
end

return T
