-- Challenges (GDD section 8.1): what a run has to do. Pure Lua.
--
-- A challenge is identified by a hash of its rules only (zones, checkpoints,
-- areas, order, limits), never by its name, so the same rules always give the
-- same leaderboard id wherever the file came from.

local json = require("cannonball/core/json")
local sha = require("cannonball/core/sha256")
local geo = require("cannonball/core/geo")
local states = require("cannonball/core/states")

local M = {}

M.DEFAULT_ZONE_RADIUS = 150 -- m

M.PLACES = {
  redBall = { name = "Red Ball Garage, Manhattan, NY", lat = 40.74508, lon = -73.98029, radius = 150 },
  portofino = { name = "Portofino Hotel, Redondo Beach, CA", lat = 33.84393, lon = -118.39655, radius = 200 },
}

local function zone(p)
  return { name = p.name, lat = p.lat, lon = p.lon, radius = p.radius or M.DEFAULT_ZONE_RADIUS }
end

M.BUILTIN = {
  c2c = {
    key = "c2c", name = "Cannonball (C2C)",
    description = "Red Ball Garage, NYC to the Portofino Hotel, Redondo Beach. Any roads.",
    start = zone(M.PLACES.redBall), finish = zone(M.PLACES.portofino),
    checkpoints = {}, ordered = true, areas = {},
    records = true, -- historical record markers apply (GDD 9.4)
  },
  c2c2c = {
    key = "c2c2c", name = "C2C2C",
    description = "NYC to Redondo Beach and back to NYC. The Portofino is a required checkpoint.",
    start = zone(M.PLACES.redBall), finish = zone(M.PLACES.redBall),
    checkpoints = { zone(M.PLACES.portofino) }, ordered = true, areas = {},
  },
  reverse = {
    key = "reverse", name = "Reverse Cannonball",
    description = "Redondo Beach to NYC.",
    start = zone(M.PLACES.portofino), finish = zone(M.PLACES.redBall),
    checkpoints = {}, ordered = true, areas = {},
  },
}

-- Short test routes for in-game testing (docs/TESTING.md). Unranked.
M.BUILTIN.test_city = {
  key = "test_city", name = "Test: Manhattan streets", test = true,
  description = "Red Ball Garage to the Javits Center, about 3 km of city streets.",
  start = zone(M.PLACES.redBall),
  finish = { name = "Javits Center, NY", lat = 40.75744, lon = -74.00212, radius = 150 },
  checkpoints = {}, ordered = true, areas = {},
}
M.BUILTIN.test_bridge = {
  key = "test_bridge", name = "Test: George Washington Bridge", test = true,
  description = "Fort Lee, NJ over the George Washington Bridge into Manhattan: a bridge deck and ramps.",
  start = { name = "Fort Lee, NJ", lat = 40.85118, lon = -73.97006, radius = 120 },
  finish = { name = "Washington Heights, NY", lat = 40.84755, lon = -73.93700, radius = 150 },
  checkpoints = {}, ordered = true, areas = {},
}

M.BUILTIN.test_overpass = {
  key = "test_overpass", name = "Test: I-95 overpasses", test = true,
  description = "Fort Lee, NJ over the George Washington Bridge and through the I-95 trench in Washington Heights,"
    .. " under a row of street overpasses, to the Bronx.",
  start = { name = "Fort Lee, NJ", lat = 40.85118, lon = -73.97006, radius = 120 },
  finish = { name = "Cross Bronx Expressway, Bronx, NY", lat = 40.84640, lon = -73.92160, radius = 250 },
  checkpoints = {}, ordered = true, areas = {},
}

-- 48 States: start and finish are the player's choice and part of the challenge.
function M.fortyEight(start, finish)
  local areas = {}
  for i, c in ipairs(states.CONTIGUOUS) do areas[i] = c end
  return {
    key = "48states", name = "48 States",
    description = "Enter every contiguous state, in any order.",
    start = zone(start), finish = zone(finish or start),
    checkpoints = {}, ordered = false, areas = areas,
  }
end

function M.builtin(key)
  local c = M.BUILTIN[key]
  if not c then return nil end
  return json.decode(json.encode(c)) -- a copy
end

-- The fields that define the rules, rounded so float noise doesn't change ids.
local function round(v, n)
  local m = 10 ^ (n or 5)
  return math.floor(v * m + 0.5) / m
end

local function canonZone(z)
  return { lat = round(z.lat), lon = round(z.lon), radius = math.floor(z.radius or M.DEFAULT_ZONE_RADIUS) }
end

function M.canonical(c)
  local cps = json.array({})
  for i, z in ipairs(c.checkpoints or {}) do cps[i] = canonZone(z) end
  local areas = json.array({})
  for i, a in ipairs(c.areas or {}) do areas[i] = a end
  table.sort(areas)
  local forbidden = json.array({})
  for i, r in ipairs(c.forbiddenRoads or {}) do forbidden[i] = r end
  table.sort(forbidden)
  return {
    v = 1,
    start = canonZone(c.start),
    finish = canonZone(c.finish),
    checkpoints = cps,
    ordered = (#cps > 1) and (c.ordered ~= false) or false,
    areas = areas,
    maxMiles = c.maxMiles,
    forbiddenRoads = forbidden,
  }
end

function M.id(c)
  return sha.short("challenge:" .. json.encode(M.canonical(c)), 16)
end

-- Returns true, or false and a list of problems.
function M.validate(c)
  local errs = {}
  local function checkZone(z, what)
    if type(z) ~= "table" or type(z.lat) ~= "number" or type(z.lon) ~= "number" then
      errs[#errs + 1] = what .. " needs lat and lon"
      return
    end
    if z.lat < -90 or z.lat > 90 or z.lon < -180 or z.lon > 180 then errs[#errs + 1] = what .. " is off the globe" end
    if z.radius and (z.radius < 10 or z.radius > 5000) then errs[#errs + 1] = what .. " radius must be 10 to 5000 m" end
  end
  if type(c) ~= "table" then return false, { "not a challenge" } end
  checkZone(c.start, "start")
  checkZone(c.finish, "finish")
  for i, z in ipairs(c.checkpoints or {}) do checkZone(z, "checkpoint " .. i) end
  for _, a in ipairs(c.areas or {}) do
    if not states.NAMES[a] then errs[#errs + 1] = "unknown area " .. tostring(a) end
  end
  if #errs == 0 and #(c.checkpoints or {}) == 0 and #(c.areas or {}) == 0 then
    if geo.distance(c.start, c.finish) < (c.start.radius or 0) + (c.finish.radius or 0) then
      errs[#errs + 1] = "start and finish overlap and there is nothing to do in between"
    end
  end
  return #errs == 0, errs
end

-- Progress -----------------------------------------------------------------

function M.newProgress(c)
  local p = { leftStart = false, finished = false, checkpoints = {}, areas = {}, nextCheckpoint = 1 }
  for i = 1, #(c.checkpoints or {}) do p.checkpoints[i] = false end
  return p
end

local function allCheckpoints(p)
  for _, v in ipairs(p.checkpoints) do if not v then return false end end
  return true
end

local function missingAreas(c, p)
  local out = {}
  for _, a in ipairs(c.areas or {}) do if not p.areas[a] then out[#out + 1] = a end end
  return out
end
M.missingAreas = missingAreas

-- Feed a position sample {lat, lon, state, t}. Returns a list of events:
-- {type = "left_start" | "checkpoint" | "area" | "finished", ...}.
function M.update(c, p, s)
  local ev = {}
  if p.finished then return ev end
  local inStart = geo.inZone(s, c.start)
  if not p.leftStart then
    -- A run staged away from the start (mustEnterStart) waits until the car
    -- has been in the start zone, so the clock never starts on its own.
    if inStart then p.seenStart = true end
    if p.mustEnterStart and not p.seenStart then return ev end
    if not inStart then
      p.leftStart = true
      p.leftStartAt = s.t
      ev[#ev + 1] = { type = "left_start", t = s.t }
    else
      return ev
    end
  end
  if s.state and not p.areas[s.state] then
    local wanted = false
    for _, a in ipairs(c.areas or {}) do if a == s.state then wanted = true break end end
    if wanted then
      p.areas[s.state] = s.t or true
      ev[#ev + 1] = { type = "area", state = s.state, t = s.t, left = #missingAreas(c, p) }
    end
  end
  for i, z in ipairs(c.checkpoints or {}) do
    if not p.checkpoints[i] and geo.inZone(s, z) then
      local inOrder = (not c.ordered) or i == p.nextCheckpoint
      if inOrder then
        p.checkpoints[i] = s.t or true
        ev[#ev + 1] = { type = "checkpoint", index = i, name = z.name, t = s.t }
        while p.checkpoints[p.nextCheckpoint] do p.nextCheckpoint = p.nextCheckpoint + 1 end
      end
    end
  end
  if geo.inZone(s, c.finish) and allCheckpoints(p) and #missingAreas(c, p) == 0 then
    -- With start == finish (C2C2C) the checkpoint requirement keeps this from
    -- firing as soon as the car rolls out.
    p.finished = true
    p.finishedAt = s.t
    ev[#ev + 1] = { type = "finished", t = s.t }
  end
  return ev
end

-- What is still to do, for the HUD.
function M.remaining(c, p)
  local cps = {}
  for i, z in ipairs(c.checkpoints or {}) do if not p.checkpoints[i] then cps[#cps + 1] = z.name or ("#" .. i) end end
  return { checkpoints = cps, areas = missingAreas(c, p), leftStart = p.leftStart, finished = p.finished }
end

return M
