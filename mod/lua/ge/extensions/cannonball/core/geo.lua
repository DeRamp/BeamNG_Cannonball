-- Geographic helpers on WGS84 lat/lon, pure Lua.
-- Distances are metres. Accurate enough for gameplay (spherical Earth).

local M = {}

M.EARTH_RADIUS = 6371008.8
M.M_PER_MILE = 1609.344
M.MPH_PER_MS = 2.2369362920544

local rad, sin, cos, sqrt, atan2, asin = math.rad, math.sin, math.cos, math.sqrt, math.atan2, math.asin

function M.miles(m) return (m or 0) / M.M_PER_MILE end
function M.metres(miles) return (miles or 0) * M.M_PER_MILE end
function M.mph(ms) return (ms or 0) * M.MPH_PER_MS end
function M.ms(mph) return (mph or 0) / M.MPH_PER_MS end

-- Great-circle distance between two {lat, lon} points (or four numbers).
function M.distance(a, b, c, d)
  local lat1, lon1, lat2, lon2
  if type(a) == "table" then
    lat1, lon1, lat2, lon2 = a.lat, a.lon, b.lat, b.lon
  else
    lat1, lon1, lat2, lon2 = a, b, c, d
  end
  local p1, p2 = rad(lat1), rad(lat2)
  local dp, dl = rad(lat2 - lat1), rad(lon2 - lon1)
  local h = sin(dp / 2) ^ 2 + cos(p1) * cos(p2) * sin(dl / 2) ^ 2
  return 2 * M.EARTH_RADIUS * asin(math.min(1, sqrt(h)))
end

-- Initial bearing from a to b, degrees clockwise from north, 0..360.
function M.bearing(a, b)
  local p1, p2 = rad(a.lat), rad(b.lat)
  local dl = rad(b.lon - a.lon)
  local y = sin(dl) * cos(p2)
  local x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
  return (math.deg(atan2(y, x)) + 360) % 360
end

-- Point a distance (m) along a bearing (deg) from p.
function M.offset(p, bearingDeg, dist)
  local d = dist / M.EARTH_RADIUS
  local br = rad(bearingDeg)
  local p1, l1 = rad(p.lat), rad(p.lon)
  local p2 = asin(sin(p1) * cos(d) + cos(p1) * sin(d) * cos(br))
  local l2 = l1 + atan2(sin(br) * sin(d) * cos(p1), cos(d) - sin(p1) * sin(p2))
  return { lat = math.deg(p2), lon = ((math.deg(l2) + 540) % 360) - 180 }
end

-- Linear interpolation between two points (fine for short segments).
function M.lerp(a, b, t)
  return { lat = a.lat + (b.lat - a.lat) * t, lon = a.lon + (b.lon - a.lon) * t }
end

-- Total length of a polyline {{lat, lon}, ...}.
function M.polylineLength(pts)
  local total = 0
  for i = 2, #pts do total = total + M.distance(pts[i - 1], pts[i]) end
  return total
end

-- Cumulative distance at each vertex; cum[1] = 0.
function M.cumulative(pts)
  local cum = { 0 }
  for i = 2, #pts do cum[i] = cum[i - 1] + M.distance(pts[i - 1], pts[i]) end
  return cum
end

-- Local flat projection around a reference latitude (metres east, north).
local function toXY(p, ref)
  local k = cos(rad(ref.lat))
  return rad(p.lon - ref.lon) * M.EARTH_RADIUS * k, rad(p.lat - ref.lat) * M.EARTH_RADIUS
end

-- Closest point on segment a-b to p: returns t (0..1) and distance (m).
function M.projectOnSegment(p, a, b)
  local ax, ay = 0, 0
  local bx, by = toXY(b, a)
  local px, py = toXY(p, a)
  local dx, dy = bx - ax, by - ay
  local len2 = dx * dx + dy * dy
  local t = 0
  if len2 > 0 then t = math.max(0, math.min(1, ((px - ax) * dx + (py - ay) * dy) / len2)) end
  local cx, cy = ax + dx * t, ay + dy * t
  return t, sqrt((px - cx) ^ 2 + (py - cy) ^ 2)
end

-- Project p onto a polyline. Returns {along = m from start, off = m from line,
-- index = segment start vertex, t}. `cum` from cumulative() is optional.
-- `hint` (a segment index) limits the search to a window around it, which keeps
-- per-tick projection cheap on long routes; pass nil to search everything.
function M.projectOnPolyline(p, pts, cum, hint, window)
  if #pts == 0 then return nil end
  if #pts == 1 then return { along = 0, off = M.distance(p, pts[1]), index = 1, t = 0 } end
  cum = cum or M.cumulative(pts)
  local first, last = 1, #pts - 1
  if hint then
    window = window or 50
    first = math.max(1, hint - window)
    last = math.min(#pts - 1, hint + window)
  end
  local best
  for i = first, last do
    local t, d = M.projectOnSegment(p, pts[i], pts[i + 1])
    if not best or d < best.off then
      best = { along = cum[i] + (cum[i + 1] - cum[i]) * t, off = d, index = i, t = t }
    end
  end
  return best
end

-- Point at a distance along a polyline.
function M.pointAlong(pts, cum, along)
  cum = cum or M.cumulative(pts)
  if #pts == 0 then return nil end
  if along <= 0 then return { lat = pts[1].lat, lon = pts[1].lon }, 1 end
  for i = 2, #pts do
    if cum[i] >= along then
      local seg = cum[i] - cum[i - 1]
      local t = seg > 0 and (along - cum[i - 1]) / seg or 0
      return M.lerp(pts[i - 1], pts[i], t), i - 1
    end
  end
  local lastPt = pts[#pts]
  return { lat = lastPt.lat, lon = lastPt.lon }, #pts - 1
end

-- Resample a polyline every `step` metres (keeps first and last points).
function M.resample(pts, step)
  local cum = M.cumulative(pts)
  local total = cum[#cum] or 0
  local out = {}
  local d = 0
  while d < total do
    out[#out + 1] = (M.pointAlong(pts, cum, d))
    d = d + step
  end
  if #pts > 0 then out[#out + 1] = { lat = pts[#pts].lat, lon = pts[#pts].lon } end
  return out
end

-- Douglas-Peucker simplification with tolerance in metres.
function M.simplify(pts, tol)
  if #pts < 3 then return pts end
  local keep = { [1] = true, [#pts] = true }
  local function rec(i, j)
    local maxD, idx = 0, nil
    for k = i + 1, j - 1 do
      local _, d = M.projectOnSegment(pts[k], pts[i], pts[j])
      if d > maxD then maxD, idx = d, k end
    end
    if idx and maxD > tol then
      keep[idx] = true
      rec(i, idx); rec(idx, j)
    end
  end
  rec(1, #pts)
  local out = {}
  for i = 1, #pts do if keep[i] then out[#out + 1] = pts[i] end end
  return out
end

-- Is p inside a circular zone {lat, lon, radius}?
function M.inZone(p, zone)
  return M.distance(p, zone) <= (zone.radius or 100)
end

-- Ray-casting point in polygon {{lat, lon}, ...}.
function M.inPolygon(p, poly)
  local inside = false
  local j = #poly
  for i = 1, #poly do
    local a, b = poly[i], poly[j]
    if ((a.lat > p.lat) ~= (b.lat > p.lat)) and
      (p.lon < (b.lon - a.lon) * (p.lat - a.lat) / (b.lat - a.lat) + a.lon) then
      inside = not inside
    end
    j = i
  end
  return inside
end

-- Bounding box of points, optionally padded by `pad` metres.
function M.bbox(pts, pad)
  local b = { minLat = 90, maxLat = -90, minLon = 180, maxLon = -180 }
  for _, p in ipairs(pts) do
    b.minLat = math.min(b.minLat, p.lat); b.maxLat = math.max(b.maxLat, p.lat)
    b.minLon = math.min(b.minLon, p.lon); b.maxLon = math.max(b.maxLon, p.lon)
  end
  if pad and pad > 0 then
    local dLat = math.deg(pad / M.EARTH_RADIUS)
    local dLon = dLat / math.max(0.01, cos(rad((b.minLat + b.maxLat) / 2)))
    b.minLat, b.maxLat = b.minLat - dLat, b.maxLat + dLat
    b.minLon, b.maxLon = b.minLon - dLon, b.maxLon + dLon
  end
  return b
end

function M.inBbox(p, b)
  return p.lat >= b.minLat and p.lat <= b.maxLat and p.lon >= b.minLon and p.lon <= b.maxLon
end

return M
