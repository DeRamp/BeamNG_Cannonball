-- Thin adapter over BeamNG.Earth's modding API (beamngEarth_api v1).
--
-- The only way this mod talks to BeamNG.Earth (GDD section 14). Every call is
-- guarded: a missing API, an older Earth without a feature, or an error gives
-- nil instead of breaking the run. Required as a plain module, not an extension.
-- Covered by tests/test_earth.lua with a fake API.

local states = require("cannonball/core/states")

local M = {}

M.MIN_MINOR = 6 -- we need gpsRoute and toGame (API 1.6); older Earths get a warning

local function api()
  local a = rawget(_G, "beamngEarth_api")
  if type(a) ~= "table" then return nil end
  return a
end

local function call(name, ...)
  local a = api()
  if not a or type(a[name]) ~= "function" then return nil end
  local ok, r1, r2 = pcall(a[name], ...)
  if not ok then return nil, r1 end
  return r1, r2
end

function M.installed() return api() ~= nil end

function M.version()
  local major, minor = call("version")
  return major, minor
end

function M.has(feature)
  local r = call("has", feature)
  return r == true
end

-- Problems that stop or limit the mod, for the menu ("" when fine).
function M.compatibility()
  if not M.installed() then
    return "BeamNG.Earth isn't installed or isn't loaded. Cannonball is an add-on for BeamNG.Earth."
  end
  local major, minor = M.version()
  if major ~= 1 then
    return "This BeamNG.Earth's modding API is version " .. tostring(major) .. "; Cannonball needs version 1."
  end
  if (minor or 0) < M.MIN_MINOR then
    return string.format("BeamNG.Earth's API is 1.%d; Cannonball needs 1.%d or newer for route geometry.",
      minor or 0, M.MIN_MINOR)
  end
  return ""
end

function M.earthVersion() return call("earthVersion") end
function M.connected() return call("connected") == true end
function M.inWorld() return call("inWorld") == true end
function M.ready() return call("ready") == true end
function M.rebasing() return call("rebasing") == true end

-- {lat, lon, alt, heading, speed, x, y, z, ...} or nil
function M.pose() return call("pose") end

-- State code for where the player is, from Earth's place() (e.g. "NY").
function M.stateCode()
  local p = call("place")
  if type(p) ~= "table" then return nil end
  return states.codeFor(p.region)
end

function M.place() return call("place") end

function M.notify(text, seconds) return call("notify", text, seconds or 5) end

function M.teleport(lat, lon, name) return call("teleport", lat, lon, name) end

function M.gpsSetRoute(points) return call("gpsSetRoute", points) end
function M.gpsSet(lat, lon, name) return call("gpsSet", lat, lon, name) end
function M.gpsClear() return call("gpsClear") end
function M.gps() return call("gps") end

-- The planned route's polyline as {{lat, lon}, ...}, its version and length.
function M.routeGeometry()
  local r = call("gpsRoute")
  if type(r) ~= "table" or type(r.points) ~= "table" then return nil end
  local pts = {}
  for i, p in ipairs(r.points) do pts[i] = { lat = p.lat or p[1], lon = p.lon or p[2] } end
  return { points = pts, version = r.version, dist = r.dist, dur = r.dur, legs = r.legs }
end

-- Posted limit where the player is, m/s, or nil.
function M.speedLimit()
  local s = call("speedLimit")
  if type(s) ~= "table" then return nil end
  return s.ms, s.mapped, s.unit
end

function M.weather() return call("weather") end

function M.toGame(lat, lon, h) return call("toGame", lat, lon, h) end
function M.toGeo(x, y, z) return call("toGeo", x, y, z) end
function M.inTunnel(x, y, z) return call("inTunnel", x, y, z) end

-- Gas stations near a point. cb(list of {name, lat, lon, open}). Uses the
-- cached-only wide search when available, so it never starts downloads.
function M.gasStations(lat, lon, radius, cb)
  local opts = { radius = radius or 3000, categories = { "gas_station", "group:fuel" }, limit = 50 }
  if (radius or 0) > 3000 then
    if not M.has("cachedPlaces") then opts.radius = 3000 else opts.cachedOnly = true end
  end
  local id, why = call("places", lat, lon, opts, function(r)
    local out = {}
    for _, p in ipairs((r and r.places) or {}) do
      if p.open ~= "permanently_closed" then
        out[#out + 1] = { name = p.name, lat = p.lat, lon = p.lon, id = p.id, open = p.open }
      end
    end
    pcall(cb, out, r)
  end)
  return id, why
end

function M.addonOptions(id) return call("addonOptions", id or "cannonball") end

return M
