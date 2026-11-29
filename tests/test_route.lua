local route = require("cannonball/core/route")
local challenge = require("cannonball/core/challenge")
local geo = require("cannonball/core/geo")
local H = require("helpers")
local T = {}

local function c2c() return route.new(challenge.builtin("c2c")) end

function T.new_route_is_valid()
  local ok, errs = route.validate(c2c())
  H.truthy(ok, table.concat(errs or {}, ","))
end

function T.c2c2c_route_gets_its_checkpoint()
  local r = route.withCheckpoints(route.new(challenge.builtin("c2c2c")))
  H.eq(#r.points, 1); H.eq(r.points[1].kind, "checkpoint")
  H.truthy(route.validate(r))
  route.withCheckpoints(r)
  H.eq(#r.points, 1, "not added twice")
end

function T.missing_checkpoint_fails_validation()
  local r = route.new(challenge.builtin("c2c2c"))
  H.falsy(route.validate(r))
end

function T.split_long_gaps_and_legs_fit_earth()
  local r = c2c()
  local stops = route.splitLongGaps(route.allStops(r), 400)
  -- ~3,940 km straight line -> at least 10 pieces
  H.truthy(#stops >= 11, "stops " .. #stops)
  for i = 2, #stops do H.truthy(geo.distance(stops[i - 1], stops[i]) <= 400000 + 1) end
  local legs = route.legs(stops)
  for _, leg in ipairs(legs) do H.truthy(#leg.points <= route.EARTH_MAX_POINTS) end
  -- legs chain: each starts where the previous ended, and the last ends at the finish
  for i = 2, #legs do H.eq(legs[i].from, legs[i - 1].points[#legs[i - 1].points]) end
  local last = legs[#legs].points
  H.eq(last[#last].kind, "finish")
end

function T.legs_with_many_points()
  local stops = {}
  for i = 1, 25 do stops[i] = { lat = 40, lon = -100 + i * 0.1 } end
  local legs = route.legs(stops, 11)
  H.eq(#legs, 3) -- 24 points after the origin: 11 + 11 + 2
  H.eq(#legs[1].points, 11); H.eq(#legs[3].points, 2)
end

function T.route_id_changes_with_points_not_settings()
  local a, b = c2c(), c2c()
  b.settings.avgMph = 120; b.name = "fast"
  H.eq(route.id(a), route.id(b))
  b.points[1] = { lat = 39.1, lon = -94.6, name = "KC" }
  H.truthy(route.id(a) ~= route.id(b))
end

function T.preview()
  local r = c2c()
  local p = route.preview(r, { avgMph = 100, rangeMiles = 400 })
  H.near(p.miles, 2450 * route.ROAD_FACTOR, 30)
  H.falsy(p.exact)
  H.near(p.hours, p.miles / 100, 1e-9)
  H.eq(p.fuelStops, math.ceil(p.miles / 400) - 1)
  H.truthy(p.blocks > 10000)
  r.geometry = { { lat = 40, lon = -100 }, { lat = 40, lon = -99 } }
  H.truthy(route.preview(r).exact)
end

function T.tracker_follows_and_warns_off_corridor()
  local line = { { lat = 40, lon = -100 }, { lat = 40, lon = -99 }, { lat = 40, lon = -98 } }
  local t = route.newTracker(line, 500)
  local r = route.track(t, { lat = 40, lon = -99.5 })
  H.near(r.left, t.total * 0.75, 200)
  H.eq(r.change, nil)
  local off = geo.offset({ lat = 40, lon = -99 }, 0, 2000)
  r = route.track(t, off)
  H.eq(r.change, "left")
  r = route.track(t, { lat = 40, lon = -98.9 })
  H.eq(r.change, "rejoined")
end

function T.encode_decode()
  local r = route.withCheckpoints(route.new(challenge.builtin("c2c2c")))
  local back = assert(route.decode(route.encode(r)))
  H.eq(route.id(back), route.id(r))
  H.eq(route.decode("{}"), nil)
end

return T
