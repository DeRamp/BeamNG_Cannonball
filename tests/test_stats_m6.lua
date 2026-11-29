local splits = require("cannonball/core/splits")
local records = require("cannonball/core/records")
local heatmap = require("cannonball/core/heatmap")
local ghost = require("cannonball/core/ghost")
local runCore = require("cannonball/core/run")
local route = require("cannonball/core/route")
local challenge = require("cannonball/core/challenge")
local geo = require("cannonball/core/geo")
local H = require("helpers")
local T = {}

runCore.registerSystem("splits", splits)

function T.splits_by_state_and_day()
  local r = route.new(challenge.builtin("c2c"))
  local run = assert(runCore.create(r, { now = 0, id = "s" }))
  local p = geo.offset(r.challenge.start, 270, 1000)
  local function tick(t, state, speed, day)
    return runCore.tick(run, t, 1, { lat = p.lat, lon = p.lon, speed = speed, state = state, localDate = day })
  end
  for t = 0, 99 do tick(t, "NY", 30, "2026-07-04") end
  for t = 100, 149 do tick(t, "NJ", 0, "2026-07-04") end
  for t = 150, 199 do tick(t, "NJ", 40, "2026-07-05") end
  local rows = splits.table(run, "state", { "time", "distance", "average", "top" })
  H.eq(rows[1].key, "NY"); H.eq(rows[2].key, "NJ")
  H.near(rows[1].distance, geo.miles(3000), 0.01)
  H.near(rows[2].average, geo.mph(2000 / 100), 0.01)
  H.near(rows[2].top, geo.mph(40), 1e-6)
  local days = splits.table(run, "day", { "time" })
  H.eq(#days, 2); H.eq(days[2].time, 50)
  runCore.tick(run, 200, 1, { lat = p.lat, lon = p.lon, speed = 0, state = "NJ" })
  require("cannonball/core/splits").onEvent(run, { type = "crash" })
  H.eq(splits.table(run, "state", { "crashes" })[2].crashes, 1)
end

function T.record_markers_and_callout()
  local mi = 1609.344
  local me = { elapsed = 10 * 3600, routeLength = 2800 * mi, done = 1100 * mi, projectedTotal = 25 * 3600 }
  local ms = records.markers(me)
  H.eq(#ms, #records.TABLE)
  local bolian
  for _, m in ipairs(ms) do if m.year == 2013 then bolian = m end end
  H.eq(bolian.label, "Bolian 2013, 28:50")
  H.near(bolian.gap, 25 * 3600 - (28 * 3600 + 50 * 60), 1e-9)
  H.near(bolian.distance, 2800 * mi * 10 / 28.8333, 2000)
  local text, best = records.callout(ms)
  H.eq(best.year, 2020); H.has(text, "ahead")
  local slow = records.callout(records.markers({ elapsed = 1, routeLength = 1, projectedTotal = 60 * 3600 }))
  H.has(slow, "behind")
  local seen = {}
  H.eq(#records.newlyBeaten(ms, seen) > 0, true)
  H.eq(#records.newlyBeaten(ms, seen), 0)
  local disputed
  for _, m in ipairs(ms) do if m.disputed then disputed = m end end
  H.has(disputed.label, "(disputed)")
end

function T.past_run_trace_markers()
  local rows = {}
  for t = 0, 7200 do rows[#rows + 1] = { t = 1000 + t, d = t * 30 } end
  local tr = records.trace(rows, 1000)
  H.eq(tr[1].t, 0); H.truthy(#tr <= 122)
  H.near(records.traceAt(tr, 1800), 54000, 1)
  local m = records.runMarker("You", tr, 7200, { elapsed = 1800, projectedTotal = 7000 })
  H.near(m.distance, 54000, 1); H.eq(m.gap, -200); H.falsy(m.estimate)
end

function T.heatmap_bins()
  local rows = {}
  for t = 0, 299 do rows[#rows + 1] = { t = t, d = t * 20, spd = t < 150 and 20 or 40, lat = 40, lon = -100 } end
  local bins = heatmap.build(rows, { { type = "crash", t = 200 }, { type = "police_stop", t = 10 } }, 1000)
  H.eq(#bins, 6)
  H.near(bins[1].avg, 20, 1e-9)
  H.eq(bins[1].police, 1)
  H.eq(bins[5].crashes, 1)
end

function T.ghost_round_trip_and_interpolation()
  local g = ghost.new()
  for i = 0, 50 do ghost.add(g, { t = 100 + i / 10, lat = 40 + i * 1e-5, lon = -100 - i * 1e-5, speed = 30, heading = 270 }) end
  local back = ghost.decode(ghost.encode(g))
  H.eq(#back, 51)
  H.near(back[51].lat, 40 + 50e-5, 1e-6); H.near(back[51].t, 105, 1e-6)
  local mid = ghost.at(back, 102.55)
  H.near(mid.lat, 40 + 25.5e-5, 2e-6)
  H.truthy(#ghost.encode(g) < 51 * 20, "compact: " .. #ghost.encode(g))
end

function T.controller_markers_and_summary()
  local main, earth, st, t = H.freshMain()
  local run = assert(main.newRun({ challenge = "c2c" }))
  main.onUpdate(0.3) -- staged at the start zone
  local p = geo.offset(run.route.challenge.start, 270, 1000)
  earth.pos = { lat = p.lat, lon = p.lon, speed = 50 }; earth.state = "NY"
  earth.remaining = 4.4e6
  for _ = 1, 400 do t.now = t.now + 1; main.onUpdate(1) end
  run.stats.distance = 40000
  local v = main.view()
  H.truthy(v.markers and #v.markers > 0)
  H.truthy(v.marker)
  main.uiSplits("state")
  H.eq(t.lastUi.name, "CannonballSplits"); H.eq(t.lastUi.data.rows[1].key, "NY")
  -- Finish and check the summary and past-run markers.
  local f = run.route.challenge.finish
  earth.pos = { lat = f.lat, lon = f.lon, speed = 0 }
  t.now = t.now + 1
  main.onUpdate(1)
  H.eq(run.status, "finished")
  local sum = st.readJson(st.runDir(run.id) .. "/summary.json")
  H.eq(sum.status, "finished"); H.truthy(#sum.trace > 0)
  H.eq(#main.loadPastRuns(), 1)
end

return T
