local H = require("helpers")
local T = {}

local function fresh()
  local main, earth, st, t = H.freshMain()
  package.loaded["cannonball/debug"] = nil
  local dbg
  H.withGlobals({ cannonball_main = main }, function() dbg = require("cannonball/debug") end)
  return dbg, main, earth, st, t
end

local function with(main, fn) H.withGlobals({ cannonball_main = main }, fn) end

function T.self_test_reports_each_check()
  local dbg, main, _, _, t = fresh()
  with(main, function()
    local results, text = dbg.selfTest()
    H.truthy(#results >= 8)
    H.has(text, "Cannonball self-test")
    H.eq(t.lastUi.name, "CannonballSelfTest")
    local byName = {}
    for _, r in ipairs(results) do byName[r.name] = r end
    H.truthy(byName["BeamNG.Earth API present"].ok)
    H.truthy(byName["Save folder writable"].ok)
  end)
end

function T.shortcuts_mark_the_run_debug()
  local dbg, main, earth = fresh()
  with(main, function()
    local run = assert(main.newRun({ challenge = "c2c" }))
    H.truthy(dbg.teleportToStart())
    H.falsy(run.meta.debugUsed, "teleporting to the start is fair")
    H.truthy(dbg.teleportPastStart(100))
    main.onUpdate(0.3)
    H.eq(run.status, "running")
    H.truthy(dbg.skipClock(3600))
    H.truthy(run.meta.debugUsed)
    H.truthy(main.view().debug)
    H.truthy(main.view().elapsed >= 3600)
    H.truthy(#earth.teleports >= 2)
  end)
end

function T.simulate_away_resumes()
  local dbg, main = fresh()
  with(main, function()
    local run = assert(main.newRun({ challenge = "c2c" }))
    dbg.teleportPastStart(100)
    main.onUpdate(0.3)
    H.eq(run.status, "running")
    dbg.simulateAway(8 * 3600)
    H.truthy(main.view().elapsed >= 8 * 3600)
  end)
end

function T.force_finish_finishes()
  local dbg, main = fresh()
  with(main, function()
    local run = assert(main.newRun({ challenge = "c2c2c" }))
    dbg.forceFinish()
    main.onUpdate(0.3)
    H.eq(main.currentRun().status, "finished", run.status)
  end)
end

function T.teleport_along_needs_geometry()
  local dbg, main, earth = fresh()
  with(main, function()
    local run = assert(main.newRun({ challenge = "c2c" }))
    H.falsy(dbg.teleportAlong(10))
    local s, f = run.route.challenge.start, run.route.challenge.finish
    require("cannonball/core/run").setGeometry(run, { { lat = s.lat, lon = s.lon }, { lat = f.lat, lon = f.lon } })
    H.truthy(dbg.teleportAlong(10))
    H.truthy(math.abs(earth.pos.lon - s.lon) > 0.1)
  end)
end

function T.buttons()
  local dbg, main, _, _, t = fresh()
  with(main, function()
    dbg.addButton("X", "print(1)")
    dbg.addButton("X", "print(2)")
    dbg.uiButtons()
    local n = #dbg.buttons
    H.eq(#t.lastUi.data, n); H.eq(t.lastUi.data[n].cmd, "print(2)")
    dbg.addButton("Y", "print(3)")
    H.eq(#dbg.buttons, n + 1, "new labels are added, same labels replaced")
  end)
end

function T.station_here_lets_you_refuel()
  local dbg, main, earth, _, t = fresh()
  with(main, function()
    local run = assert(main.newRun({ challenge = "c2c" }))
    dbg.teleportPastStart(100)
    t.vehicle = { fuelL = 10, fuelCapL = 70 }
    main.onUpdate(0.3)
    earth.pos.speed = 0
    main.onUpdate(0.3)
    H.truthy(dbg.stationHere())
    H.truthy(main.requestRefuel())
    H.truthy(run.meta.debugUsed)
  end)
end

function T.trap_ahead_and_heat()
  local dbg, main, earth = fresh()
  with(main, function()
    local run = assert(main.newRun({ challenge = "c2c" }))
    dbg.teleportPastStart(100)
    earth.state = "OH"
    main.onUpdate(0.3)
    H.truthy(dbg.trapAhead("laser"))
    H.eq(run.sys.police.traps[#run.sys.police.traps].kind, "laser")
    H.truthy(dbg.addHeat(50))
    H.eq(main.view().heat, 50)
  end)
end

return T
