-- Routes (GDD section 8.2): how a player plans to get through a challenge.
-- Pure Lua. The game side hands legs to beamngEarth_api.gpsSetRoute() and
-- stores the planned geometry from gpsRoute().
--
-- Route file (v1):
--   { v = 1, name, challenge = <challenge table>, points = {{lat, lon, name, kind}},
--     settings = {startDate, startTime, preset, avgMph}, geometry = {{lat, lon}, ...} }
-- `points` are the stops between start and finish in driving order: the
-- player's via points and the challenge's checkpoints (kind = "checkpoint").

local json = require("cannonball/core/json")
local sha = require("cannonball/core/sha256")
local geo = require("cannonball/core/geo")
local challenge = require("cannonball/core/challenge")

local M = {}

M.EARTH_MAX_POINTS = 11   -- gpsSetRoute takes at most 11 points
M.MAX_LEG_KM = 400        -- split gaps longer than this so the router never solves the country
M.ROAD_FACTOR = 1.2       -- road miles per straight-line mile, used before a real geometry exists
M.CORRIDOR_BUFFER = 500   -- m each side (GDD 6.1)
M.BLOCK_SIZE = 512        -- BeamNG.Earth block edge, m

function M.new(ch, name)
  return {
    v = 1, name = name or ch.name, challenge = ch, points = {},
    settings = { startDate = nil, startTime = "06:00", preset = "standard", avgMph = 85 },
  }
end

-- Route with the challenge's checkpoints added as points (if missing).
function M.withCheckpoints(r)
  local have = {}
  for _, p in ipairs(r.points) do
    if p.kind == "checkpoint" then have[string.format("%.5f,%.5f", p.lat, p.lon)] = true end
  end
  for _, z in ipairs(r.challenge.checkpoints or {}) do
    local k = string.format("%.5f,%.5f", z.lat, z.lon)
    if not have[k] then
      r.points[#r.points + 1] = { lat = z.lat, lon = z.lon, name = z.name, kind = "checkpoint" }
    end
  end
  return r
end

-- start, points..., finish
function M.allStops(r)
  local c = r.challenge
  local out = { { lat = c.start.lat, lon = c.start.lon, name = c.start.name or "Start", kind = "start" } }
  for _, p in ipairs(r.points) do out[#out + 1] = p end
  out[#out + 1] = { lat = c.finish.lat, lon = c.finish.lon, name = c.finish.name or "Finish", kind = "finish" }
  return out
end

-- Checks a route against its challenge. Returns ok, problems.
function M.validate(r)
  local errs = {}
  if type(r) ~= "table" or r.v ~= 1 then return false, { "not a v1 route file" } end
  local ok, cErrs = challenge.validate(r.challenge)
  if not ok then for _, e in ipairs(cErrs) do errs[#errs + 1] = "challenge: " .. e end end
  for i, p in ipairs(r.points or {}) do
    if type(p.lat) ~= "number" or type(p.lon) ~= "number" then errs[#errs + 1] = "point " .. i .. " needs lat and lon" end
  end
  if ok and r.challenge.ordered ~= false then
    -- Ordered checkpoints must appear in the same order in the points.
    local idx = 0
    for ci, z in ipairs(r.challenge.checkpoints or {}) do
      local found
      for pi = idx + 1, #r.points do
        local p = r.points[pi]
        if p.kind == "checkpoint" and geo.distance(p, z) <= (z.radius or 150) then found = pi break end
      end
      if not found then
        errs[#errs + 1] = string.format("checkpoint %d (%s) is missing or out of order", ci, z.name or "?")
      else
        idx = found
      end
    end
  end
  return #errs == 0, errs
end

-- Insert great-circle points so no gap is longer than maxKm.
function M.splitLongGaps(stops, maxKm)
  maxKm = maxKm or M.MAX_LEG_KM
  local out = { stops[1] }
  for i = 2, #stops do
    local a, b = stops[i - 1], stops[i]
    local d = geo.distance(a, b)
    -- 10% margin: lat/lon interpolation spaces the pieces a little unevenly.
    local n = math.ceil(d / (maxKm * 900))
    for k = 1, n - 1 do
      local p = geo.lerp(a, b, k / n)
      p.name = string.format("leg %d.%d", i - 1, k)
      p.kind = "split"
      out[#out + 1] = p
    end
    out[#out + 1] = b
  end
  return out
end

-- Split stops into GPS legs Earth can take: each leg is the points after its
-- origin, at most EARTH_MAX_POINTS, the last one the leg's destination. A leg
-- starts where the one before ended.
function M.legs(stops, maxPoints)
  maxPoints = maxPoints or M.EARTH_MAX_POINTS
  local legs = {}
  local i = 1
  while i < #stops do
    local leg = { from = stops[i], fromIndex = i, points = {} }
    local j = i + 1
    while j <= #stops and #leg.points < maxPoints do
      leg.points[#leg.points + 1] = stops[j]
      j = j + 1
    end
    leg.toIndex = j - 1
    legs[#legs + 1] = leg
    i = j - 1
  end
  return legs
end

function M.gpsPoints(leg)
  local out = {}
  for i, p in ipairs(leg.points) do out[i] = { lat = p.lat, lon = p.lon, name = p.name } end
  return out
end

-- Route id: the roads the player planned (challenge id + stops). The planned
-- geometry is left out because Earth's router may change between versions.
function M.id(r)
  local pts = json.array({})
  for i, p in ipairs(r.points) do
    pts[i] = { math.floor(p.lat * 1e5 + 0.5), math.floor(p.lon * 1e5 + 0.5) }
  end
  return sha.short("route:" .. challenge.id(r.challenge) .. ":" .. json.encode(pts), 16)
end

-- Straight-line length through all stops.
function M.straightLength(r)
  return geo.polylineLength(M.allStops(r))
end

-- Planned length: the real geometry if we have it, else straight line x road factor.
function M.plannedLength(r)
  if r.geometry and #r.geometry > 1 then return geo.polylineLength(r.geometry), true end
  return M.straightLength(r) * M.ROAD_FACTOR, false
end

-- Number of 512 m blocks a corridor of `buffer` m each side covers (estimate).
function M.corridorBlocks(lengthM, buffer)
  buffer = buffer or M.CORRIDOR_BUFFER
  local width = 2 * buffer + M.BLOCK_SIZE -- a block straddles the line
  return math.ceil(lengthM * width / (M.BLOCK_SIZE * M.BLOCK_SIZE))
end

-- Stats preview (GDD 8.2). opts: avgMph, rangeMiles, mbPerBlock
function M.preview(r, opts)
  opts = opts or {}
  local len, exact = M.plannedLength(r)
  local miles = geo.miles(len)
  local avg = opts.avgMph or (r.settings and r.settings.avgMph) or 85
  local range = opts.rangeMiles
  local blocks = M.corridorBlocks(len, opts.buffer)
  return {
    miles = miles,
    exact = exact,
    hours = miles / avg,
    fuelStops = range and range > 0 and math.max(0, math.ceil(miles / range) - 1) or nil,
    blocks = blocks,
    diskMb = blocks * (opts.mbPerBlock or 1.5),
    legs = #M.legs(M.splitLongGaps(M.allStops(r))),
  }
end

-- Tracker: where the car is along the planned geometry ---------------------

function M.newTracker(geometry, corridor)
  local cum = geo.cumulative(geometry)
  return {
    geometry = geometry, cum = cum, total = cum[#cum] or 0,
    corridor = corridor or M.CORRIDOR_BUFFER, hint = nil,
    along = 0, off = 0, offCorridor = false,
  }
end

-- Update with a position. Returns along (m), distance left (m), off (m) and
-- whether the car just left or rejoined the corridor.
function M.track(t, p)
  if #t.geometry < 2 then return nil end
  local proj = geo.projectOnPolyline(p, t.geometry, t.cum, t.hint)
  if proj.off > t.corridor * 2 and t.hint then
    -- Lost (teleport, big detour): search the whole line once.
    proj = geo.projectOnPolyline(p, t.geometry, t.cum, nil)
  end
  t.hint = proj.index
  t.along, t.off = proj.along, proj.off
  local wasOff = t.offCorridor
  t.offCorridor = proj.off > t.corridor
  local change
  if t.offCorridor and not wasOff then change = "left" elseif wasOff and not t.offCorridor then change = "rejoined" end
  return { along = t.along, left = math.max(0, t.total - t.along), off = t.off, change = change }
end

-- Serialise ------------------------------------------------------------------

function M.encode(r) return json.encode(r) end

function M.decode(text)
  local r, err = json.tryDecode(text)
  if not r then return nil, err end
  local ok, errs = M.validate(r)
  if not ok then return nil, table.concat(errs, "; ") end
  return r
end

return M
