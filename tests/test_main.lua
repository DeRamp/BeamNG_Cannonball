local H = require("helpers")
local geo = require("cannonball/core/geo")
local json = require("cannonball/core/json")
local T = {}

function T.new_run_sets_gps_and_saves()
  local main, earth, st = H.freshMain()
  local run = assert(main.newRun({ challenge = "c2c", startDate = "2026-07-04", startTime = "06:00" }))
  H.eq(run.status, "staged")
  H.truthy(#earth.gpsCalls >= 1)
  H.truthy(#earth.gpsCalls[1] <= 11)
  H.truthy(st.files[st.ROOT .. "/runs/" .. run.id .. "/snapshot.json"])
  H.eq(json.decode(st.files[st.ROOT .. "/current.json"]).id, run.id)
  H.eq(main.newRun({}), nil, "only one active run")
end

function T.sim_start_uses_chosen_date_in_start_zone_time()
  local main = H.freshMain()
  local run = assert(main.newRun({ challenge = "c2c", startDate = "2026-07-04", startTime = "06:00" }))
  local tu = require("cannonball/core/timeutil")
  H.eq(run.simStartUtc, tu.utc(2026, 7, 4, 10, 0), "06:00 EDT")
end

function T.ticks_start_the_clock_and_push_ui()
  local main, earth, _, t = H.freshMain()
  local run = assert(main.newRun({ challenge = "c2c" }))
  local s = run.route.challenge.start
  earth.pos = { lat = s.lat, lon = s.lon, speed = 0 }; earth.state = "NY"
  main.onUpdate(0.3)
  H.eq(run.status, "staged")
  local p = geo.offset(s, 270, 1000)
  earth.pos = { lat = p.lat, lon = p.lon, speed = 30 }
  t.now = t.now + 1
  main.onUpdate(0.3)
  H.eq(run.status, "running")
  H.eq(t.lastUi.name, "CannonballState")
  H.eq(t.lastUi.data.status, "running")
  H.truthy(t.tod, "time of day synced")
end

function T.continue_after_closing_counts_time_away()
  local main, earth, st, t = H.freshMain()
  local run = assert(main.newRun({ challenge = "c2c" }))
  local p = geo.offset(run.route.challenge.start, 270, 1000)
  earth.pos = { lat = p.lat, lon = p.lon, speed = 30 }; earth.state = "NY"
  main.onUpdate(0.3)
  main.save()
  local id = run.id
  -- "Close" the game: new controller, same files, 8 hours later.
  local main2, earth2, _, t2 = H.freshMain()
  main2.env.storage = st
  t2.now = t.now + 8 * 3600
  local again, away = main2.continueRun()
  H.eq(again.id, id)
  H.eq(away, 8 * 3600)
  H.truthy(main2.view().elapsed >= 8 * 3600)
  H.truthy(#earth2.gpsCalls >= 1, "GPS set again")
  H.has(earth2.notes[#earth2.notes], "away 8 h")
end

function T.arrival_advances_legs()
  local main, earth = H.freshMain()
  assert(main.newRun({ challenge = "c2c" }))
  local legs = main.planLegs()
  local n = #earth.gpsCalls
  main.onBeamNGEarthRouteArrived()
  if #legs > 1 then
    H.eq(main.view().leg, 2)
    H.eq(#earth.gpsCalls, n + 1)
  end
end

function T.distance_left_from_gps_remaining()
  local main, earth = H.freshMain()
  assert(main.newRun({ challenge = "c2c" }))
  earth.remaining = 10000
  local left = main.distanceLeft()
  H.truthy(left > 10000, "adds later legs")
end

function T.abandon()
  local main = H.freshMain()
  local run = assert(main.newRun({ challenge = "c2c" }))
  H.truthy(main.abandon())
  H.eq(run.status, "ended"); H.eq(run.endReason, "abandoned")
  H.truthy(main.newRun({ challenge = "c2c" }), "can start again")
end

function T.ui_new_run_from_json()
  local main = H.freshMain()
  H.truthy(main.uiNewRun('{"challenge":"reverse","preset":"standard","startTime":"07:30"}'))
  H.eq(main.currentRun().route.challenge.key, "reverse")
  H.eq(main.currentRun().route.settings.startTime, "07:30")
end

function T.view_without_run()
  local main = H.freshMain()
  local v = main.view()
  H.eq(v.status, "none")
end

function T.tick_errors_are_caught()
  local main, earth = H.freshMain()
  assert(main.newRun({ challenge = "c2c" }))
  earth.pose = function() error("pose broke") end
  main.onUpdate(1) -- must not raise
end

return T
