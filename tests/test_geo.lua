local geo = require("cannonball/core/geo")
local H = require("helpers")
local T = {}

local nyc = { lat = 40.74508, lon = -73.98029 }
local la = { lat = 33.84393, lon = -118.39655 }

function T.distance_nyc_to_redondo()
  -- Great-circle distance is about 2,450 miles.
  H.near(geo.miles(geo.distance(nyc, la)), 2450, 15)
  H.eq(geo.distance(nyc, nyc), 0)
end

function T.unit_conversions()
  H.near(geo.mph(geo.ms(100)), 100, 1e-9)
  H.near(geo.miles(1609.344), 1, 1e-9)
end

function T.bearing_and_offset_round_trip()
  local p = geo.offset(nyc, 90, 1000)
  H.near(geo.distance(nyc, p), 1000, 0.5)
  H.near(geo.bearing(nyc, p), 90, 0.1)
end

function T.project_on_polyline()
  local line = { { lat = 40, lon = -100 }, { lat = 40, lon = -99 }, { lat = 40, lon = -98 } }
  local cum = geo.cumulative(line)
  local p = geo.offset({ lat = 40, lon = -99.5 }, 0, 200) -- 200 m north of the middle of segment 1
  local proj = geo.projectOnPolyline(p, line, cum)
  H.eq(proj.index, 1)
  H.near(proj.off, 200, 2)
  H.near(proj.along, cum[2] / 2, 50)
  -- hinted search finds the same thing
  local proj2 = geo.projectOnPolyline(p, line, cum, 2, 1)
  H.near(proj2.along, proj.along, 1)
end

function T.point_along_and_resample()
  local line = { { lat = 40, lon = -100 }, { lat = 40, lon = -99 } }
  local cum = geo.cumulative(line)
  local mid = geo.pointAlong(line, cum, cum[2] / 2)
  H.near(mid.lon, -99.5, 1e-3)
  local rs = geo.resample(line, 10000)
  H.truthy(#rs >= 9 and #rs <= 10, "resample count " .. #rs)
  H.near(rs[#rs].lon, -99, 1e-9)
end

function T.simplify_drops_collinear_points()
  local line = {}
  for i = 0, 10 do line[#line + 1] = { lat = 40, lon = -100 + i * 0.1 } end
  H.eq(#geo.simplify(line, 5), 2)
end

function T.zones_polygons_boxes()
  H.truthy(geo.inZone(nyc, { lat = nyc.lat, lon = nyc.lon, radius = 10 }))
  H.falsy(geo.inZone(la, { lat = nyc.lat, lon = nyc.lon, radius = 1000 }))
  local sq = { { lat = 0, lon = 0 }, { lat = 0, lon = 1 }, { lat = 1, lon = 1 }, { lat = 1, lon = 0 } }
  H.truthy(geo.inPolygon({ lat = 0.5, lon = 0.5 }, sq))
  H.falsy(geo.inPolygon({ lat = 1.5, lon = 0.5 }, sq))
  local b = geo.bbox({ nyc, la }, 1000)
  H.truthy(geo.inBbox(nyc, b) and geo.inBbox(la, b))
  H.truthy(b.minLat < la.lat)
end

return T
