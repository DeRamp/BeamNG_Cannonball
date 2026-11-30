local H = require("helpers")
local T = {}

local function setup()
  package.loaded["cannonball/roadfix"] = nil
  local rf = require("cannonball/roadfix")
  rf._reset()
  local earth = H.fakeEarth()
  local t = { created = {}, deleted = 0, reloads = 0, enabled = true }
  rf.env = {
    earth = function() return earth end,
    create = function(name, b, q) local o = { name = name, b = b, q = q }; t.created[#t.created + 1] = o; return o end,
    delete = function() t.deleted = t.deleted + 1 end,
    reloadCollision = function() t.reloads = t.reloads + 1 end,
    log = function() end,
    options = function() return { enabled = t.enabled } end,
  }
  return rf, earth, t
end

local function fix(id, lat, lon, n)
  local plates = {}
  for i = 1, n or 3 do
    local a = lat + (i - 1) * 0.00004
    plates[i] = { lat0 = a, lon0 = lon, lat1 = a + 0.00004, lon1 = lon, z0 = 10, z1 = 10.1, width = 8, thickness = 0.6 }
  end
  return { id = id, fixType = "smooth", source = "auto",
    bbox = { minLat = lat, maxLat = lat + 0.0002, minLon = lon - 0.0001, maxLon = lon + 0.0001 },
    params = { plates = plates } }
end

function T.places_plates_near_the_car_and_reloads_collision()
  local rf, earth, t = setup()
  earth.pos = { lat = 40, lon = -100 }
  rf.setFixes("route", { fix("a", 40.001, -100), fix("far", 41, -100) })
  rf.onUpdate(1.1)
  H.eq(#t.created, 3, "only the near fix")
  H.eq(t.reloads, 1)
  H.eq(rf.view().live, 1)
  -- Placed from Earth's game coordinates: the fake maps lat/lon to y/x * 1000.
  H.near(t.created[1].b.x, -100 * 1000, 1e-6)
  H.near(t.created[1].b.y, (40.001 + 0.00002) * 1000, 1)
  rf.onUpdate(1.1)
  H.eq(#t.created, 3, "not placed twice")
end

function T.removes_far_fixes()
  local rf, earth, t = setup()
  earth.pos = { lat = 40, lon = -100 }
  rf.setFixes("route", { fix("a", 40.001, -100) })
  rf.onUpdate(1.1)
  earth.pos = { lat = 40.1, lon = -100 } -- 11 km away
  rf.onUpdate(1.1)
  H.eq(t.deleted, 3)
  H.eq(rf.view().live, 0)
end

function T.takes_plates_away_while_earth_rebases_and_puts_them_back()
  local rf, earth, t = setup()
  earth.pos = { lat = 40, lon = -100 }
  rf.setFixes("route", { fix("a", 40.001, -100) })
  rf.onUpdate(1.1)
  local reb = true
  earth.rebasing = function() return reb end
  rf.onUpdate(1.1)
  H.eq(t.deleted, 3); H.eq(rf.view().live, 0)
  reb = false
  rf.onUpdate(1.1)
  H.eq(#t.created, 6, "placed again at the new origin")
end

function T.turning_road_fixes_off_removes_them()
  local rf, earth, t = setup()
  earth.pos = { lat = 40, lon = -100 }
  rf.setFixes("route", { fix("a", 40.001, -100) })
  rf.onUpdate(1.1)
  t.enabled = false
  rf.onUpdate(1.1)
  H.eq(rf.view().live, 0)
end

function T.replacing_a_source_drops_its_old_plates()
  local rf, earth, t = setup()
  earth.pos = { lat = 40, lon = -100 }
  rf.setFixes("debug", { fix("a", 40.001, -100) })
  rf.onUpdate(1.1)
  rf.setFixes("debug", {})
  H.eq(t.deleted, 3)
end

function T.loads_shared_fixes_and_skips_bad_ones()
  local rf = setup()
  local patches = require("cannonball/core/patches")
  local bad = fix("bad", 40, -100); bad.params.plates[1].z0 = nil
  local text = patches.encodeFile({ fix("good", 40, -100), bad })
  H.eq(rf.loadShared(function() return text end), 1)
end

function T.a_failed_plate_is_counted_not_fatal()
  local rf, earth = setup()
  earth.pos = { lat = 40, lon = -100 }
  rf.env.create = function() error("no TSStatic") end
  rf.setFixes("route", { fix("a", 40.001, -100) })
  rf.onUpdate(1.1)
  H.eq(rf.view().failed, 3)
end

return T
