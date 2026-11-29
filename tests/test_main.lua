local H = require("helpers")
local geo = require("cannonball/core/geo")
local json = require("cannonball/core/json")
local T = {}

function T.new_run_sets_gps_and_saves()
  local main, earth, st = H.freshMain()
  local run = assert(main.newRun({ challenge = "c2c", startDate = "2026-07-04", startTime = "06:00" }))
  main.onUpdate(0.3) -- staged at the start zone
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
  main.onUpdate(0.3) -- staged at the start zone
  local tu = require("cannonball/core/timeutil")
  H.eq(run.simStartUtc, tu.utc(2026, 7, 4, 10, 0), "06:00 EDT")
end

function T.ticks_start_the_clock_and_push_ui()
  local main, earth, _, t = H.freshMain()
  local run = assert(main.newRun({ challenge = "c2c" }))
  main.onUpdate(0.3) -- staged at the start zone
  local s = run.route.challenge.start
  earth.pos = { lat = s.lat, lon = s.lon, speed = 0 }; earth.state = "NY"
  main.onUpdate(0.3)
  H.eq(run.status, "staged")
  local p = geo.offset(s, 270, 1000)
  earth.pos = { lat = p.lat, lon = p.lon, speed = 30 }
  t.now = t.now + 1
  main.onUpdate(0.6) -- long enough for a UI push too
  H.eq(run.status, "running")
  H.eq(t.lastUi.name, "CannonballState")
  H.eq(t.lastUi.data.status, "running")
  H.truthy(t.tod, "time of day synced")
end

function T.continue_after_closing_counts_time_away()
  local main, earth, st, t = H.freshMain()
  local run = assert(main.newRun({ challenge = "c2c" }))
  main.onUpdate(0.3) -- staged at the start zone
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
  H.has(table.concat(earth2.notes, "\n"), "away 8 h")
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
  main.onUpdate(0.3) -- staged at the start zone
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

function T.new_run_takes_the_car_to_the_start_and_waits()
  local main, earth, _, t = H.freshMain()
  earth.pos = { lat = 39, lon = -77, speed = 0 }
  local run = assert(main.newRun({ challenge = "c2c" }))
  H.eq(earth.teleports[1].name, run.route.challenge.start.name)
  -- Even if the car is somewhere else, the clock waits for the start zone.
  earth.pos = { lat = 39, lon = -77, speed = 20 }
  t.now = t.now + 1
  main.onUpdate(0.3)
  H.eq(run.status, "staged")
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

-- M3 --------------------------------------------------------------------------

local function running(main, earth, t, opts)
  local run = assert(main.newRun(opts or { challenge = "c2c" }))
  main.onUpdate(0.3) -- staged at the start zone
  local p = geo.offset(run.route.challenge.start, 270, 1000)
  earth.pos = { lat = p.lat, lon = p.lon, speed = 30 }; earth.state = "NY"
  t.vehicle = { fuelL = 50, fuelCapL = 70, damage = 0 }
  main.onUpdate(0.3)
  return run, p
end

function T.rules_come_from_the_menu()
  local main = H.freshMain()
  local run = assert(main.newRun({ challenge = "c2c", preset = "ironman", aggressivePolice = true }))
  main.onUpdate(0.3) -- staged at the start zone
  H.eq(run.rules.preset, "ironman"); H.truthy(run.rules.aggressivePolice)
  H.eq(main.view().preset, "Iron Man")
end

function T.repair_flow_through_the_controller()
  local main, earth, _, t = H.freshMain()
  local run = running(main, earth, t)
  earth.pos.speed = 0
  t.vehicle.damage = 2000
  main.onUpdate(0.3)
  H.truthy(main.requestRepair())
  H.truthy(main.view().repair)
  local freeze
  for _, a in ipairs(t.actions) do if a.type == "freeze" then freeze = a end end
  H.truthy(freeze and freeze.on)
  for _ = 1, 400 do t.now = t.now + 1; main.onUpdate(1) end
  local rep
  for _, a in ipairs(t.actions) do if a.type == "repair" then rep = a end end
  H.truthy(rep, "repair applied"); H.eq(rep.fuelL, 50)
  H.eq(run.sys.repair.repairs, 1)
end

function T.out_of_fuel_tow_teleports_the_car()
  local main, earth, _, t = H.freshMain()
  local run = running(main, earth, t)
  earth.pos.speed = 0
  t.vehicle.fuelL = 0
  for _ = 1, 40 do t.now = t.now + 1; main.onUpdate(1) end
  H.truthy(run.penaltyTotal >= 1800)
  H.has(earth.teleports[#earth.teleports].name, "Towed to")
end

function T.continue_parks_the_car_and_restores_fuel()
  local main, earth, st, t = H.freshMain()
  local run = running(main, earth, t)
  t.vehicle.fuelL = 33
  for _ = 1, 4 do t.now = t.now + 1; main.onUpdate(1) end
  main.save()
  local main2, earth2, _, t2 = H.freshMain()
  main2.env.storage = st
  t2.now = t.now + 3600
  main2.continueRun()
  main2.onUpdate(0) -- nothing; actions were applied in continue? apply now:
  main2.applyActions()
  H.eq(earth2.teleports[1].name, "Where you left the car")
  H.near(earth2.teleports[1].lat, run.pos.lat, 1e-9)
  local setFuel
  for _, a in ipairs(t2.actions or {}) do if a.type == "setFuel" then setFuel = a end end
  H.eq(setFuel.litres, 33)
end

function T.telemetry_blocks_are_written_once()
  local main, earth, st, t = H.freshMain()
  local run = running(main, earth, t)
  for _ = 1, 130 do t.now = t.now + 1; main.onUpdate(1) end
  main.save()
  local dir = st.runDir(run.id) .. "/telemetry"
  H.truthy(st.files[dir .. "/000000.json"], "header")
  H.truthy(st.files[dir .. "/000002.json"], "two minutes")
end

function T.lockouts_flag_the_run()
  local main, earth, _, t = H.freshMain()
  t.world = { modListHash = "m1", vehicleFile = "etk800", simSpeed = 1 }
  local run = running(main, earth, t)
  t.world = { modListHash = "m1", vehicleFile = "etk800", simSpeed = 0.25 }
  for _ = 1, 3 do t.now = t.now + 1; main.onUpdate(1) end
  H.eq(#run.violations, 1); H.eq(run.violations[1].rule, "simSpeed")
  H.eq(main.view().board.board, "Unranked")
end

function T.arcade_slots_only_in_arcade()
  local main, earth, _, t = H.freshMain()
  running(main, earth, t, { challenge = "c2c", preset = "standard" })
  H.falsy(main.saveSlot(1))
  main.abandon()
  local run = running(main, earth, t, { challenge = "c2c", preset = "arcade" })
  H.truthy(main.saveSlot(1))
  local elapsedBefore = main.view().elapsed
  t.now = t.now + 600
  H.truthy(main.loadSlot(1))
  H.truthy(main.currentRun().meta.reloaded)
  H.truthy(main.view().elapsed >= elapsedBefore + 600, "time never goes back")
  H.eq(main.currentRun().id, run.id)
end

return T
