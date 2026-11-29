local fuel = require("cannonball/core/fuel")
local runCore = require("cannonball/core/run")
local route = require("cannonball/core/route")
local challenge = require("cannonball/core/challenge")
local rules = require("cannonball/core/rules")
local geo = require("cannonball/core/geo")
local H = require("helpers")
local T = {}

runCore.registerSystem("fuel", fuel)

local function newRun(preset)
  local r = route.new(challenge.builtin("c2c"))
  local run = assert(runCore.create(r, { now = 0, id = "f", rules = rules.resolve(preset or "standard") }))
  local p = geo.offset(r.challenge.start, 270, 1000)
  runCore.tick(run, 0, 0.25, { lat = p.lat, lon = p.lon, speed = 30, fuelL = 60, fuelCapL = 70 })
  return run, p
end

local function drive(run, t, p, litres, speed)
  return runCore.tick(run, t, 1, { lat = p.lat, lon = p.lon, speed = speed or 30, fuelL = litres, fuelCapL = 70 })
end

function T.counts_use_and_estimates_range()
  local run, p = newRun()
  local l = 60
  for t = 1, 100 do l = l - 0.004; drive(run, t, p, l) end -- 0.004 L per 30 m
  H.near(run.sys.fuel.used, 0.4, 1e-6)
  local range = fuel.range(run)
  H.truthy(range > 100000 and range < 600000, "range " .. range)
  local v = fuel.view(run)
  H.near(v.ratio, l / 70, 1e-9)
end

function T.passing_a_station_remembers_it()
  local run, p = newRun()
  fuel.addStations(run, { { name = "Gas A", lat = p.lat, lon = p.lon, id = "a" } })
  fuel.addStations(run, { { name = "Gas A dup", lat = p.lat, lon = p.lon + 0.00001 } })
  H.eq(#run.sys.fuel.stations, 1)
  local ev = drive(run, 1, p, 59)
  H.truthy(H.find(ev, "station_passed"))
  H.eq(run.sys.fuel.lastStation.name, "Gas A")
end

function T.refuel_only_at_a_pump_and_at_the_real_rate()
  local run, p = newRun()
  H.falsy(fuel.requestRefuel(run, { lat = p.lat, lon = p.lon, speed = 0 }), "no station")
  fuel.addStations(run, { { name = "Gas", lat = p.lat, lon = p.lon, id = "g" } })
  H.falsy(fuel.requestRefuel(run, { lat = p.lat, lon = p.lon, speed = 5 }), "moving")
  H.truthy(fuel.requestRefuel(run, { lat = p.lat, lon = p.lon, speed = 0 }))
  run.actions = {}
  drive(run, 1, p, 10, 0)
  local a = run.actions[#run.actions]
  H.eq(a.type, "setFuel")
  H.near(a.litres - 10, 9 * fuel.GAL / 60, 1e-6, "one second at 9 gal/min")
  -- Fill to the top, then it stops by itself.
  local l = a.litres
  local done
  for t = 2, 400 do
    local ev = drive(run, t, p, l, 0)
    local last = run.actions[#run.actions]
    if last then l = last.litres end
    if H.find(ev, "refuel_done") then done = t break end
  end
  H.truthy(done, "filled")
  H.near(done, 60 * 60 / (9 * fuel.GAL), 3, "about 2 minutes for 60 L")
  H.eq(run.stats.stopCount.fuel, 1)
end

function T.fuel_from_nowhere_is_flagged()
  local run, p = newRun()
  local ev = drive(run, 1, p, 70)
  H.truthy(H.find(ev, "fuel_anomaly"))
  H.eq(run.meta.fuelAnomalies, 1)
end

function T.out_of_fuel_tows_to_last_station_with_time_by_distance()
  local run, p = newRun()
  fuel.addStations(run, { { name = "Last Gas", lat = p.lat, lon = p.lon, id = "s" } })
  drive(run, 1, p, 5)
  H.eq(run.sys.fuel.lastStation.name, "Last Gas")
  run.stats.distance = run.stats.distance + 10 * 1609.344 -- 10 miles further on
  local far = geo.offset(p, 270, 16000)
  local ev
  for t = 2, 12 do ev = runCore.tick(run, t, 1, { lat = far.lat, lon = far.lon, speed = 0, fuelL = 0, fuelCapL = 70 })
    if H.find(ev, "out_of_fuel") then break end end
  local oof = H.find(ev, "out_of_fuel")
  H.eq(oof.outcome, "tow"); H.eq(oof.to, "Last Gas")
  H.near(oof.towMiles, 10, 0.01)
  H.near(run.penaltyTotal / 60, 43.3, 0.2)
  local tp
  for _, a in ipairs(run.actions) do if a.type == "teleport" then tp = a end end
  H.eq(tp.name, "Towed to Last Gas")
  H.eq(run.status, "running")
end

function T.iron_man_out_of_fuel_ends_the_run()
  local run, p = newRun("ironman")
  for t = 1, 12 do drive(run, t, p, 0, 0) end
  H.eq(run.status, "ended"); H.eq(run.endReason, "out_of_fuel")
end

function T.coasting_dry_is_not_out_of_fuel_until_stopped()
  local run, p = newRun()
  for t = 1, 20 do drive(run, t, p, 0, 20) end
  H.eq(run.penaltyTotal, 0)
end

return T
