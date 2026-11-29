local stats = require("cannonball/core/stats")
local geo = require("cannonball/core/geo")
local H = require("helpers")
local T = {}

function T.distance_moving_and_stopped_time()
  local st = stats.new()
  for _ = 1, 10 do stats.sample(st, { dt = 1, speed = 40 }) end
  for _ = 1, 5 do stats.sample(st, { dt = 1, speed = 0, reason = "fuel" }) end
  H.eq(st.distance, 400); H.eq(st.movingTime, 10); H.eq(st.stoppedTime, 5); H.eq(st.stops.fuel, 5)
  H.eq(st.topSpeed, 40)
  H.eq(st.above["70"], 10) -- 40 m/s is ~89 mph
  H.eq(st.above["90"], 0)
end

function T.long_gaps_add_no_distance()
  local st = stats.new()
  stats.sample(st, { dt = 600, speed = 50 })
  H.eq(st.distance, 0); H.eq(st.stoppedTime, 600)
end

function T.averages_and_pace()
  local st = stats.new()
  st.distance = geo.metres(500); st.movingTime = 5 * 3600
  local avg, moving = stats.averages(st, 6 * 3600)
  H.near(geo.mph(avg), 500 / 6, 1e-6); H.near(geo.mph(moving), 100, 1e-6)
  local p = stats.pace(st, 6 * 3600, geo.metres(2300))
  H.falsy(p.estimate)
  H.near(p.projectedTotal, 6 * 3600 + 2300 / (500 / 6) * 3600, 1)
end

function T.pace_uses_fallback_early()
  local st = stats.new()
  local p = stats.pace(st, 60, geo.metres(850), 85)
  H.truthy(p.estimate)
  H.near(p.projectedTotal, 60 + 10 * 3600, 1)
end

function T.economy()
  local st = stats.new()
  H.eq(stats.economy(st), nil)
  st.distance = geo.metres(300); st.fuelUsed = 3.785411784 * 10
  H.near(stats.economy(st), 30, 1e-6)
end

return T
