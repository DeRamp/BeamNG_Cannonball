local H = require("helpers")
local geo = require("cannonball/core/geo")
local T = {}

-- A controller plus prep with fakes. The fake Earth plans each leg as a
-- straight line, and the fake probe sees a flat road except where `holes` says.
local function setup(holes)
  local main, earth, st, t = H.freshMain()
  package.loaded["cannonball/prep"] = nil
  local prep
  H.withGlobals({ cannonball_main = main }, function() prep = require("cannonball/prep") end)
  prep._reset()
  local version = 0
  local origGps = earth.gpsSetRoute
  earth.gpsSetRoute = function(points)
    origGps(points)
    version = version + 1
    local pose = earth.pos or { lat = 40, lon = -100 }
    local from = earth.lastLegEnd or pose
    local pts = { { lat = from.lat, lon = from.lon } }
    for _, p in ipairs(points) do pts[#pts + 1] = { lat = p.lat, lon = p.lon } end
    earth.lastLegEnd = points[#points]
    earth.geometry = { points = pts, version = version }
    return true
  end
  prep.env = {
    now = function() return t.now end,
    probe = function(pt)
      local p = { along = pt.along, lat = pt.lat, lon = pt.lon, ground = 10, terrain = 10 }
      for _, h in ipairs(holes or {}) do
        if pt.along >= h[1] and pt.along <= h[2] then p.ground = nil end
      end
      return p
    end,
  }
  return prep, main, earth, st, t
end

local function with(main, fn) H.withGlobals({ cannonball_main = main }, fn) end

-- A short custom challenge so the walk is quick.
local function shortChallenge()
  return {
    key = "test", name = "Test",
    start = { lat = 40, lon = -100, radius = 50, name = "A" },
    finish = { lat = 40, lon = -99.97, radius = 50, name = "B" },
    checkpoints = {}, ordered = true, areas = {},
  }
end

local function runUntil(prep, phase, max)
  for _ = 1, max or 5000 do
    prep.onUpdate(0.5)
    if prep._P.phase == phase or prep._P.phase == "error" then break end
  end
  return prep._P.phase
end

function T.refuses_without_a_staged_run()
  local prep, main = setup()
  with(main, function() H.falsy(prep.start()) end)
end

function T.plans_walks_and_clears_a_clean_route()
  local prep, main, earth = setup()
  with(main, function()
    local run = assert(main.newRun({ challenge = shortChallenge() }))
    earth.lastLegEnd = run.route.challenge.start
    H.truthy(prep.start())
    H.eq(runUntil(prep, "done"), "done")
    H.truthy(run.route.geometryComplete)
    H.truthy(#earth.teleports > 3, "walked hops")
    H.truthy(run.prep.cleared)
    local last = earth.teleports[#earth.teleports]
    H.eq(last.name, "Back to the start")
    H.eq(run.status, "staged", "prep never starts the clock")
  end)
end

function T.finds_a_hole_and_inspector_actions_work()
  local prep, main, earth = setup({ { 1000, 1010 } })
  with(main, function()
    local run = assert(main.newRun({ challenge = shortChallenge() }))
    earth.lastLegEnd = run.route.challenge.start
    prep.start()
    runUntil(prep, "done")
    local v = prep.view()
    H.eq(#v.spots, 1)
    H.eq(v.spots[1].severity, "blocking")
    -- The hole gets a deck of plates, so the spot is patched and the route clears.
    H.eq(v.spots[1].status, "patched")
    H.eq(v.fixes, 1)
    H.truthy(run.prep.cleared)
    local id = v.spots[1].id
    H.truthy(prep.goTo(id))
    -- The hole is still there: re-check keeps it open.
    H.eq(prep.recheck(id), "open")
    -- Fixed upstream: probes come back clean.
    prep.env.probe = function(pt) return { along = pt.along, lat = pt.lat, lon = pt.lon, ground = 10 } end
    H.eq(prep.recheck(id), "fixed")
    H.truthy(run.prep.cleared)
    H.eq(#prep.suggestedPatches(), 0)
  end)
end

-- The "-_-" dip under an overpass: the probe sees the deck 7 m up and the road
-- 0.8 m lower for 24 m. Prep must read the road (not the deck) and fix the dip.
function T.dip_under_an_overpass_is_read_and_fixed()
  local prep, main, earth = setup()
  local refs = {}
  with(main, function()
    local run = assert(main.newRun({ challenge = shortChallenge() }))
    earth.lastLegEnd = run.route.challenge.start
    local surface = require("cannonball/core/surface")
    prep.env.probe = function(pt)
      local road = 10
      if pt.along >= 1000 and pt.along < 1024 then road = 9.2 end
      local hits = { road }
      local over = pt.along >= 980 and pt.along < 1044
      if over then hits = { 17, road } end
      refs[#refs + 1] = pt.ref
      local ground, under = surface.pick(hits, pt.ref or 10)
      return { along = pt.along, lat = pt.lat, lon = pt.lon, ground = ground, alt = ground, under = under,
        clearance = over and (17 - 0.8 - ground) or nil }
    end
    prep.start()
    runUntil(prep, "done")
    local v = prep.view()
    H.truthy(#v.spots >= 1)
    for _, s in ipairs(v.spots) do
      H.eq(s.status, "patched")
      for _, r in ipairs(s.rules) do H.truthy(r ~= "clearance", "the deck is not read as the road") end
    end
    H.eq(v.fixes, 1)
    local fix = prep._P.fixes[1]
    H.truthy(#fix.params.plates > 0)
    H.truthy(fix.params.clearance >= 4.5)
    H.truthy(refs[#refs] ~= nil, "probes get a reference height")
    H.truthy(run.prep.cleared)
  end)
end

function T.layers_cast_through_a_deck()
  local prep = setup()
  -- Surfaces at 17 (deck top), 16.2 (deck bottom), 10 (road).
  local surfaces = { 17, 16.2, 10 }
  local function castRay(from, _, len)
    for _, h in ipairs(surfaces) do
      if h <= from.z and from.z - h <= len then return from.z - h end
    end
    return len
  end
  local function vec3(x, y, z) return { x = x, y = y, z = z } end
  local hits = prep._layers(castRay, vec3, 0, 0, 90, 200)
  H.eq(#hits, 3); H.eq(hits[3], 10)
end

function T.waive_clears_and_progress_survives_restart()
  local prep, main, earth, st = setup({ { 500, 520 } })
  with(main, function()
    local run = assert(main.newRun({ challenge = shortChallenge() }))
    earth.lastLegEnd = run.route.challenge.start
    prep.start()
    runUntil(prep, "walking")
    for _ = 1, 4 do prep.onUpdate(0.5) end
    prep.pause()
    H.eq(prep._P.phase, "paused")
    local nextHop = prep._P.plan.next
    H.truthy(st.files[st.runDir(run.id) .. "/geometry.json"])
    -- Restart: forget prep state, load it again.
    prep._reset()
    H.truthy(prep.load())
    H.eq(prep._P.plan.next, nextHop)
    H.truthy(prep.resume())
    H.eq(runUntil(prep, "done"), "done")
    local id = prep.view().spots[1].id
    H.truthy(prep.waive(id))
    H.truthy(run.prep.cleared)
    H.eq(prep.view().summary.waived, 1)
  end)
end

function T.prep_pauses_if_the_clock_starts()
  local prep, main, earth = setup()
  with(main, function()
    local run = assert(main.newRun({ challenge = shortChallenge() }))
    earth.lastLegEnd = run.route.challenge.start
    prep.start()
    run.status = "running"
    prep.onUpdate(0.5)
    H.eq(prep._P.phase, "paused")
  end)
end

function T.gas_stations_near_the_route_are_kept()
  local prep, main, earth = setup()
  with(main, function()
    local run = assert(main.newRun({ challenge = shortChallenge() }))
    earth.lastLegEnd = run.route.challenge.start
    earth.stations = {
      { name = "On route", lat = 40.0005, lon = -99.99, id = "a" },
      { name = "Far", lat = 40.2, lon = -99.99, id = "b" },
    }
    prep.start()
    runUntil(prep, "done")
    H.eq(prep.view().stations, 1)
    H.truthy(geo.miles(prep._P.stations[1].along) > 0)
  end)
end

return T
