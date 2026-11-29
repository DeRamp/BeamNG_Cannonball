local countermeasures = require("cannonball/core/countermeasures")
local traffic = require("cannonball/core/traffic")
local weather = require("cannonball/core/weather")
local rng = require("cannonball/core/rng")
local tu = require("cannonball/core/timeutil")
local geo = require("cannonball/core/geo")
local H = require("helpers")
local T = {}

function T.countermeasure_loadouts()
  local ok, _, tot = countermeasures.validate({ "radar_detector", "laser_jammer", "cb_radio" })
  H.truthy(ok); H.near(tot.weightKg, 3.0, 1e-9); H.near(tot.drag, 0.01, 1e-9)
  H.falsy(countermeasures.validate({ "radar_detector", "radar_detector" }))
  H.falsy(countermeasures.validate({ "warp_drive" }))
  H.falsy(countermeasures.validate({ "thermal_front", "thermal_roof" }))
  H.falsy(countermeasures.validate({ "thermal_roof", "cb_radio", "spotter", "laser_jammer", "laser_detector",
    "night_vision", "thermal_front" }))
end

function T.traffic_shape()
  local rush = traffic.relative(tu.utc(2026, 7, 8, 17, 30), "interstate")   -- a Wednesday 5:30 PM
  local night = traffic.relative(tu.utc(2026, 7, 8, 3, 0), "interstate")
  H.truthy(rush > 4 * night, "rush " .. rush .. " night " .. night)
  H.truthy(traffic.relative(tu.utc(2026, 1, 7, 17, 30), "interstate") < rush, "winter is quieter")
  H.truthy(traffic.relative(tu.utc(2026, 7, 8, 17, 30), "urban_interstate") > rush)
  H.eq(traffic.thanksgiving(2026), 26)
  H.eq(traffic.holidayFactor(2026, 11, 25), 1.25, "day before Thanksgiving")
  H.eq(traffic.poolSize(0.05, 8), 1); H.eq(traffic.poolSize(9, 8), 8)
  H.eq(traffic.classFromLimit(geo.ms(70)), "interstate"); H.eq(traffic.classFromLimit(geo.ms(25)), "local_road")
  H.truthy(traffic.speedMs(geo.ms(65), 0.5) > traffic.speedMs(geo.ms(65), 2.5))
  local sum = 0
  for _, v in ipairs(traffic.WEEKDAY) do sum = sum + v end
  H.near(sum, 1, 0.01)
end

function T.weather_factors_and_smoothing()
  local dry, wet = weather.target({}), weather.target({ rain = 1, visibilityM = 500 })
  H.truthy(wet.grip < dry.grip); H.truthy(wet.police < dry.police); H.truthy(wet.visibility < 0.1)
  local s = weather.smooth(dry, wet, 10)
  H.truthy(s.grip < dry.grip and s.grip > wet.grip)
  H.eq(weather.text({ rain = 0.5, tempC = 12, visibilityM = 800 }), "rain, fog, 12 C")
end

function T.rng_is_deterministic_and_in_range()
  local a, b = { rng = rng.seed("x") }, { rng = rng.seed("x") }
  for _ = 1, 100 do
    local va, vb = rng.roll(a), rng.roll(b)
    H.eq(va, vb); H.truthy(va >= 0 and va < 1)
  end
  H.truthy(rng.seed("x") ~= rng.seed("y"))
end

function T.world_pool_follows_time_of_day()
  local main, earth, _, t = H.freshMain()
  package.loaded["cannonball/world"] = nil
  local world = require("cannonball/world")
  local pools = {}
  world.env = { setPool = function(n) pools[#pools + 1] = n; return true end, chase = function() return true end }
  H.withGlobals({ cannonball_main = main }, function()
    local run = assert(main.newRun({ challenge = "c2c", startDate = "2026-07-08", startTime = "03:00" }))
    main.onUpdate(0.3) -- staged at the start zone
    local p = geo.offset(run.route.challenge.start, 270, 1000)
    earth.pos = { lat = p.lat, lon = p.lon, speed = 30 }; earth.state = "NY"
    main.onUpdate(0.3)
    world.onUpdate(61)
    local nightPool = pools[#pools]
    H.truthy(nightPool, "pool set")
    t.now = t.now + 14 * 3600 -- 5 PM
    main.onUpdate(0.3)
    world.onUpdate(61)
    H.truthy(pools[#pools] > nightPool, "busier at rush hour")
  end)
end

return T
