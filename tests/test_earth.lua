local H = require("helpers")
local T = {}

local function fresh()
  package.loaded["cannonball/earth"] = nil
  return require("cannonball/earth")
end

local function fakeApi(over)
  local api = {
    version = function() return 1, 8 end,
    has = function(n) return n ~= "missing" end,
    pose = function() return { lat = 40, lon = -74, speed = 10 } end,
    place = function() return { region = "New Jersey" } end,
    gpsRoute = function() return { version = 3, points = { { lat = 1, lon = 2 }, { 3, 4 } }, dist = 100 } end,
    speedLimit = function() return { ms = 29, mapped = true, unit = "mph" } end,
    places = function(lat, lon, opts, cb)
      cb({ places = { { name = "Gas", lat = lat, lon = lon, open = "open" },
        { name = "Shut", lat = lat, lon = lon, open = "permanently_closed" } } })
      return 7, opts
    end,
  }
  for k, v in pairs(over or {}) do api[k] = v end
  return api
end

function T.missing_api_is_safe()
  local earth = fresh()
  H.withGlobals({ beamngEarth_api = false }, function()
    H.falsy(earth.installed())
    H.eq(earth.pose(), nil)
    H.eq(earth.stateCode(), nil)
    H.has(earth.compatibility(), "isn't installed")
  end)
end

function T.reads_pose_state_and_geometry()
  local earth = fresh()
  H.withGlobals({ beamngEarth_api = fakeApi() }, function()
    H.eq(earth.compatibility(), "")
    H.eq(earth.pose().lat, 40)
    H.eq(earth.stateCode(), "NJ")
    local g = earth.routeGeometry()
    H.eq(g.version, 3); H.eq(g.points[2].lat, 3); H.eq(g.points[2].lon, 4)
    H.eq(earth.speedLimit(), 29)
  end)
end

function T.old_api_gets_a_warning()
  local earth = fresh()
  H.withGlobals({ beamngEarth_api = fakeApi({ version = function() return 1, 4 end }) }, function()
    H.has(earth.compatibility(), "1.6")
  end)
end

function T.errors_inside_the_api_return_nil()
  local earth = fresh()
  H.withGlobals({ beamngEarth_api = fakeApi({ pose = function() error("boom") end }) }, function()
    H.eq(earth.pose(), nil)
  end)
end

function T.gas_stations_skip_closed_ones()
  local earth = fresh()
  H.withGlobals({ beamngEarth_api = fakeApi() }, function()
    local got
    earth.gasStations(40, -74, 20000, function(list) got = list end)
    H.eq(#got, 1); H.eq(got[1].name, "Gas")
  end)
end

return T
