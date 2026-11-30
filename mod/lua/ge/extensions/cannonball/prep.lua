-- cannonball_prep: route prep (GDD section 6). Loaded as the GE extension
-- `cannonball_prep`.
--
-- 1. Plan: hand each GPS leg to BeamNG.Earth and collect the planned
--    geometry, so the whole route's polyline is known (pace, corridor, hops).
-- 2. Walk: teleport along the route in hops of ~450 m. Each teleport makes
--    Earth build (and cache on disk) the blocks there, which is our corridor
--    pre-download. While the blocks are loaded, cast rays along the line and
--    let core/validator judge them. Gas stations are noted along the way.
-- 3. Inspect: spots go to the "Cannonball: Route prep" app, where the player
--    can fly to one, re-check it, waive it, or report it.
--
-- Prep only runs before the clock starts (run status "staged"). Progress is
-- saved, so it resumes after a restart. The game parts go through M.env.

local json = require("cannonball/core/json")
local geo = require("cannonball/core/geo")
local prepplan = require("cannonball/core/prepplan")
local validator = require("cannonball/core/validator")
local patches = require("cannonball/core/patches")
local runCore = require("cannonball/core/run")
local surface = require("cannonball/core/surface")
local sha = require("cannonball/core/sha256")

local M = {}

M.LEG_TIMEOUT = 90      -- s to wait for Earth to plan one leg
M.HOP_TIMEOUT = 45      -- s to wait for the world after a teleport
M.SETTLE = 0.75         -- s after ready() before probing
M.SAVE_EVERY_HOPS = 10
M.STATION_EVERY_HOPS = 8
M.SIMPLIFY_M = 3

local function g(name) return rawget(_G, name) end
local function main() return g("cannonball_main") or require("cannonball/main") end

-- Every surface straight down from `top`, highest first. A ray stops at the
-- first thing it hits, so under an overpass the first hit is the deck; casting
-- again from just under each hit finds the road below.
local function layers(castRay, vec3, x, y, top, depth)
  local hits, z, bottom = {}, top, top - depth
  for _ = 1, 6 do
    local len = z - bottom
    if len <= 0 then break end
    local d = castRay(vec3(x, y, z), vec3(0, 0, -1), len)
    if not d or d >= len - 0.01 then break end
    local h = z - d
    hits[#hits + 1] = h
    z = h - 0.25
  end
  return hits
end
M._layers = layers

-- Raycast probe of one point. Returns a validator probe. Game only.
-- pt.ref is where the road should be (the previous probe's height, or the
-- car's): the probe keeps the surface nearest to it, so it reads the road
-- under an overpass, not the deck over it.
local function gameProbe(pt, earth)
  local castRay, vec3 = g("castRayStatic"), g("vec3")
  if type(castRay) ~= "function" or type(vec3) ~= "function" then return nil end
  local x, y, z0 = earth.toGame(pt.lat, pt.lon, 0)
  if not x then return nil end
  local pose = earth.pose() or {}
  local ref = pt.ref or pose.z
  local top = (ref or 0) + 80
  local hits = layers(castRay, vec3, x, y, top, 200)
  local probe = { along = pt.along, lat = pt.lat, lon = pt.lon, heading = pt.heading, layers = #hits }
  local ground, under, far = surface.pick(hits, ref)
  if ground then
    probe.ground, probe.under, probe.far = ground, under or nil, far or nil
    -- Height above Earth's zero, which survives Earth moving the game origin.
    probe.alt = ground - (z0 or 0)
    local up = castRay(vec3(x, y, ground + 0.3), vec3(0, 0, 1), 8)
    if up and up < 7.95 then probe.clearance = up + 0.3 end
    local h = math.rad(pt.heading or 0)
    local lx, ly = -math.cos(h), math.sin(h) -- left of travel in game x (east), y (north)
    local nearest
    for _, sgn in ipairs({ 1, -1 }) do
      local d = castRay(vec3(x, y, ground + 1.0), vec3(lx * sgn, ly * sgn, 0), 3)
      if d and d < 2.95 and (not nearest or d < nearest) then nearest = d end
    end
    probe.lateral = nearest
    probe.tunnel = earth.inTunnel(x, y, ground + 1) == true or nil
    local terr = g("core_terrain")
    if type(terr) == "table" and type(terr.getTerrainHeight) == "function" then
      local ok, th = pcall(terr.getTerrainHeight, vec3(x, y, 0))
      if ok and type(th) == "number" then probe.terrain = th end
    end
  end
  return probe
end

M.env = {
  now = function() return os.time() end,
  probe = function(pt) return gameProbe(pt, require("cannonball/earth")) end,
}

local P = { phase = "idle" } -- live prep state
M._P = P

local function earth() return main().env.earth end
local function storage() return main().env.storage end
local function say(t) main().notify(t, 6) end

local function prepPath(run) return storage().runDir(run.id) .. "/prep.json" end
local function geometryPath(run) return storage().runDir(run.id) .. "/geometry.json" end

function M.save()
  local run = main().currentRun()
  if not run or not P.plan then return end
  storage().writeJson(prepPath(run), {
    phase = P.phase, plan = { total = P.plan.total, spacing = P.plan.spacing, probeStep = P.plan.probeStep,
      next = P.plan.next, done = P.plan.done, hopCount = #P.plan.hops },
    issues = P.issues, spots = P.spots, stations = P.stations, summary = P.summary, fixes = P.fixes,
  })
end

-- Load saved prep for the current run (after a restart).
function M.load()
  local run = main().currentRun()
  if not run then return false end
  local geomData = storage().readJson(geometryPath(run))
  if geomData and geomData.points then
    runCore.setGeometry(run, geomData.points)
    run.route.geometryComplete = true
  end
  local d = storage().readJson(prepPath(run))
  if not d or not run.route.geometry then return false end
  P.plan = prepplan.new(run.route.geometry, { hopSpacing = d.plan.spacing, probeStep = d.plan.probeStep })
  P.plan.next, P.plan.done = d.plan.next, d.plan.done
  P.issues, P.spots, P.stations, P.summary = d.issues or {}, d.spots or {}, d.stations or {}, d.summary
  P.fixes = d.fixes or {}
  M.publishFixes()
  P.phase = (d.phase == "walking" or d.phase == "planning") and "paused" or d.phase
  return true
end

local function canPrep()
  local run = main().currentRun()
  if not run then return nil, "stage a run first (Cannonball menu)" end
  if run.status ~= "staged" then return nil, "prep only runs before the clock starts" end
  return run
end

-- Phase 1: plan every leg ------------------------------------------------------------

function M.start()
  local run, why = canPrep()
  if not run then say("Route prep: " .. why); return false, why end
  P.phase = "planning"
  P.legs = main().planLegs()
  P.leg = 1
  P.points = {}
  P.issues, P.spots, P.stations = {}, {}, {}
  P.fixes, P.tail, P.ref = {}, nil, nil
  P.wait = 0
  P.lastVersion = nil
  main().setGps(1)
  say(string.format("Route prep: planning %d GPS legs.", #P.legs))
  return true
end

local function finishPlanning(run)
  local pts = geo.simplify(P.points, M.SIMPLIFY_M)
  runCore.setGeometry(run, pts)
  run.route.geometryComplete = true
  storage().writeJson(geometryPath(run), { points = pts, miles = geo.miles(geo.polylineLength(pts)) })
  main().setGps(1)
  P.plan = prepplan.new(pts)
  P.cum = geo.cumulative(pts)
  P.phase = "walking"
  P.wait = 0
  P.hopState = "teleport"
  say(string.format("Route prep: %.0f miles planned. Walking %d hops (about %d min).",
    geo.miles(P.plan.total), #P.plan.hops, math.ceil(#P.plan.hops * prepplan.SECONDS_PER_HOP / 60)))
  M.save()
end

local function tickPlanning(run, dt)
  local gr = earth().routeGeometry()
  local gps = earth().gps()
  local planning = type(gps) == "table" and gps.planning
  P.wait = P.wait + dt
  if gr and gr.version ~= P.lastVersion and not planning and #gr.points > 1 then
    P.lastVersion = gr.version
    local start = (#P.points > 0) and 2 or 1
    for i = start, #gr.points do P.points[#P.points + 1] = gr.points[i] end
    P.leg = P.leg + 1
    P.wait = 0
    if P.leg > #P.legs then return finishPlanning(run) end
    main().setGps(P.leg)
  elseif P.wait > M.LEG_TIMEOUT then
    P.phase = "error"
    P.error = "Earth didn't plan GPS leg " .. P.leg .. " in time"
    say("Route prep stopped: " .. P.error)
  end
end

-- Phase 2: walk the hops ----------------------------------------------------------------

local function recordStations(hop)
  local geom = main().currentRun().route.geometry
  earth().gasStations(hop.lat, hop.lon, 3000, function(list)
    P.stationKeys = P.stationKeys or {}
    for _, s in ipairs(list) do
      local proj = geo.projectOnPolyline(s, geom, P.cum, hop.index, 80)
      local key = s.id or string.format("%.5f,%.5f", s.lat, s.lon)
      if proj and proj.off < 400 and not P.stationKeys[key] then
        P.stationKeys[key] = true
        P.stations[#P.stations + 1] = { name = s.name, lat = s.lat, lon = s.lon, along = proj.along, off = proj.off }
      end
    end
  end)
end

-- Road fixes ---------------------------------------------------------------------------

-- Rules a smoothing plate can fix. Clearance and lane problems need the
-- object removed, which an add-on can't do yet.
M.FIXABLE = { step = true, bump = true, hole = true, bridge_deck = true, slope = true }
M.FIX_PAD = 30 -- m of road either side used for the ramps

-- Build a smoothing fix for probes (with along, alt, clearance) around a bad
-- stretch. pointAt(along) gives {lat, lon}. Returns a patch record or nil, why.
function M.buildFix(probes, pointAt, reason)
  local pts = {}
  for i, p in ipairs(probes) do
    pts[i] = { along = p.along, ground = p.alt or p.ground, clearance = p.clearance }
  end
  local plan, why = surface.plan(pts)
  if not plan then return nil, why end
  local plates = {}
  local minLat, maxLat, minLon, maxLon = 90, -90, 180, -180
  for _, pl in ipairs(surface.plates(plan)) do
    local a, b = pointAt(pl.from), pointAt(pl.to)
    plates[#plates + 1] = { lat0 = a.lat, lon0 = a.lon, lat1 = b.lat, lon1 = b.lon, z0 = pl.z0, z1 = pl.z1,
      width = pl.width, thickness = pl.thickness }
    minLat, maxLat = math.min(minLat, a.lat, b.lat), math.max(maxLat, a.lat, b.lat)
    minLon, maxLon = math.min(minLon, a.lon, b.lon), math.max(maxLon, a.lon, b.lon)
  end
  if #plates == 0 then return nil, "nothing to lift" end
  local fix = {
    fixType = "smooth", source = "auto", status = "ready", reason = reason,
    bbox = { minLat = minLat, maxLat = maxLat, minLon = minLon, maxLon = maxLon },
    params = { plates = plates, grade = plan.grade, clearance = plan.clearance, tight = plan.tight or nil },
    from = probes[1].along, to = probes[#probes].along,
  }
  fix.id = sha.short("fix:" .. json.encode({ fix.bbox, #plates }), 12)
  return fix
end

-- Group fixable issues into stretches and build a fix for each.
function M.fixesFor(issues, probes, pointAt)
  local out = {}
  local runs = {}
  for _, it in ipairs(issues) do
    if M.FIXABLE[it.rule] and it.along then
      local last = runs[#runs]
      if last and it.along - last.to <= M.FIX_PAD then last.to = it.along
      else runs[#runs + 1] = { from = it.along, to = it.along, rule = it.rule } end
    end
  end
  for _, r in ipairs(runs) do
    local window = {}
    for _, p in ipairs(probes) do
      if p.along >= r.from - M.FIX_PAD and p.along <= r.to + M.FIX_PAD then window[#window + 1] = p end
    end
    local fix = M.buildFix(window, pointAt, r.rule)
    if fix then out[#out + 1] = fix end
  end
  return out
end

function M.publishFixes()
  local rf = g("cannonball_roadfix")
  if rf and rf.setFixes then rf.setFixes("route", P.fixes or {}) end
end

local function routePointAt(run)
  return function(d)
    local p = geo.pointAlong(run.route.geometry, P.cum, d)
    return { lat = p.lat, lon = p.lon }
  end
end

function M.probeHop(i)
  local run = main().currentRun()
  local pts = prepplan.probePoints(P.plan, run.route.geometry, P.cum, i)
  local probes = {}
  for _, pt in ipairs(pts) do
    pt.ref = P.ref
    local pr = M.env.probe(pt)
    if pr then
      probes[#probes + 1] = pr
      if pr.ground then P.ref = pr.ground end
    end
  end
  local limit = earth().speedLimit()
  if probes[1] and limit == nil then probes[1].checkLimit = true end
  if probes[1] then probes[1].limitMs = limit end
  -- The end of the last hop, so steps on a hop boundary are judged and fixed too.
  local judged = {}
  for _, p in ipairs(P.tail or {}) do judged[#judged + 1] = p end
  local tailN = #judged
  for _, p in ipairs(probes) do judged[#judged + 1] = p end
  local hopIssues = {}
  for k, it in ipairs(validator.check(judged)) do
    -- Issues in the tail were already counted with the last hop.
    if tailN == 0 or it.along == nil or it.along > judged[tailN].along then
      P.issues[#P.issues + 1] = it
      hopIssues[#hopIssues + 1] = it
    end
    if k > 500 then break end
  end
  P.fixes = P.fixes or {}
  for _, fix in ipairs(M.fixesFor(hopIssues, judged, routePointAt(run))) do P.fixes[#P.fixes + 1] = fix end
  P.tail = {}
  for k = math.max(1, #probes - 15), #probes do P.tail[#P.tail + 1] = probes[k] end
  return probes
end

local function finishWalking(run)
  local range = (run.sys and run.sys.fuel and run.sys.fuel.rangeM) or geo.metres(300)
  for _, it in ipairs(validator.checkFuel(P.stations, P.plan.total, range)) do P.issues[#P.issues + 1] = it end
  P.spots = validator.spots(P.issues)
  for _, sp in ipairs(P.spots) do
    for _, f in ipairs(P.fixes or {}) do
      if sp.from >= f.from and sp.to <= f.to then sp.fixId = f.id; sp.status = "patched" end
    end
  end
  P.summary = validator.summary(P.spots)
  P.phase = "done"
  M.publishFixes()
  run.prep = { cleared = P.summary.cleared, summary = P.summary, routeId = run.routeId, stations = #P.stations }
  M.save()
  main().save()
  say(string.format("Route prep done: %d blocking, %d warnings. %s", P.summary.blocking, P.summary.warning,
    P.summary.cleared and "Route cleared." or "Not cleared yet; open the Route prep app."))
  local s = run.route.challenge.start
  earth().teleport(s.lat, s.lon, "Back to the start")
end

local function tickWalking(run, dt)
  local hop = P.plan.hops[P.plan.next]
  if not hop then return finishWalking(run) end
  if P.hopState == "teleport" then
    earth().teleport(hop.lat, hop.lon, "Route prep")
    P.hopState = "waiting"
    P.wait = 0
    P.readyFor = 0
  elseif P.hopState == "waiting" then
    P.wait = P.wait + dt
    if earth().ready() then P.readyFor = P.readyFor + dt else P.readyFor = 0 end
    if P.readyFor >= M.SETTLE then
      M.probeHop(P.plan.next)
      if P.plan.next % M.STATION_EVERY_HOPS == 1 then recordStations(hop) end
      prepplan.advance(P.plan)
      P.hopState = "teleport"
      if P.plan.next % M.SAVE_EVERY_HOPS == 0 then M.save() end
    elseif P.wait > M.HOP_TIMEOUT then
      P.issues[#P.issues + 1] = { rule = "hole", severity = "warning", text = "World didn't load at this hop",
        along = hop.along, lat = hop.lat, lon = hop.lon }
      prepplan.advance(P.plan)
      P.hopState = "teleport"
    end
  end
end

function M.pause()
  if P.phase == "walking" or P.phase == "planning" then P.phase = "paused"; M.save(); say("Route prep paused.") end
end

function M.resume()
  local run, why = canPrep()
  if not run then say("Route prep: " .. why); return false end
  if not P.plan and not M.load() then return M.start() end
  if not P.plan then return M.start() end
  P.cum = P.cum or geo.cumulative(run.route.geometry)
  P.phase = P.plan.done and "done" or "walking"
  P.hopState = "teleport"
  say("Route prep resumed at hop " .. P.plan.next .. ".")
  return true
end

-- Inspector actions -----------------------------------------------------------------------

local function spot(id)
  for _, s in ipairs(P.spots or {}) do if s.id == id then return s end end
  return nil
end

function M.goTo(id)
  local s = spot(id)
  if not s then return false end
  return earth().teleport(s.lat, s.lon, "Glitch: " .. s.text)
end

-- Re-check a spot where the player is now (after goTo; the world is loaded).
function M.recheck(id)
  local s, run = spot(id), main().currentRun()
  if not s or not run or not run.route.geometry then return false end
  P.cum = P.cum or geo.cumulative(run.route.geometry)
  local probes = {}
  local d = s.from - 30
  local ref = s.ground
  while d <= s.to + 30 do
    local p = geo.pointAlong(run.route.geometry, P.cum, d)
    local ahead = geo.pointAlong(run.route.geometry, P.cum, d + 2)
    local pr = M.env.probe({ along = d, lat = p.lat, lon = p.lon, heading = geo.bearing(p, ahead), ref = ref })
    if pr then
      probes[#probes + 1] = pr
      if pr.ground then ref = pr.ground end
    end
    d = d + (P.plan and P.plan.probeStep or prepplan.PROBE_STEP)
  end
  local status = validator.recheck(s, probes)
  P.summary = validator.summary(P.spots)
  if run.prep then run.prep.cleared = P.summary.cleared; run.prep.summary = P.summary end
  M.save()
  say("Re-check: " .. status)
  return status
end

function M.waive(id)
  local s = spot(id)
  if not s then return false end
  s.status = "waived"
  P.summary = validator.summary(P.spots)
  local run = main().currentRun()
  if run and run.prep then run.prep.cleared = P.summary.cleared; run.prep.summary = P.summary end
  M.save()
  return true
end

-- Open a prefilled GitHub issue for a spot.
function M.report(id)
  local s = spot(id)
  if not s then return false end
  local rep = g("cannonball_report") or require("cannonball/report")
  local p = patches.suggest(s, earth().earthVersion(), rep.MOD_VERSION)
  return rep.openGlitchReport(s, p)
end

function M.suggestedPatches()
  local out = {}
  for _, s in ipairs(P.spots or {}) do
    if s.status == "open" and s.severity ~= "info" then
      out[#out + 1] = patches.suggest(s, earth().earthVersion(), main().modVersion())
    end
  end
  return out
end

function M.view()
  local run = main().currentRun()
  local v = { phase = P.phase, error = P.error, summary = P.summary, spots = {}, stations = P.stations and #P.stations,
    fixes = P.fixes and #P.fixes or 0 }
  if P.phase == "planning" then v.leg, v.legs = P.leg, P.legs and #P.legs end
  if P.plan then v.progress = prepplan.progress(P.plan) end
  for i, s in ipairs(P.spots or {}) do
    if i > 200 then break end
    v.spots[#v.spots + 1] = { id = s.id, text = s.text, severity = s.severity, status = s.status,
      miles = geo.miles(s.from), rules = s.ruleList, count = s.count }
  end
  v.canPrep = run and run.status == "staged" or false
  return v
end

function M.uiRefresh() main().env.ui("CannonballPrep", M.view()) end

-- Hooks --------------------------------------------------------------------------------------

local uiAcc = 0
function M.onUpdate(dtReal)
  dtReal = dtReal or 0
  local run = main().currentRun()
  if run and (P.phase == "planning" or P.phase == "walking") then
    if run.status ~= "staged" then
      P.phase = "paused"
    else
      local ok, err = pcall(P.phase == "planning" and tickPlanning or tickWalking, run, dtReal)
      if not ok then P.phase = "error"; P.error = tostring(err); say("Route prep error: " .. P.error) end
    end
  end
  uiAcc = uiAcc + dtReal
  if uiAcc >= 1 then uiAcc = 0; pcall(M.uiRefresh) end
end

function M.onExtensionLoaded()
  pcall(M.load)
  local dbg = g("cannonball_debug")
  if dbg and dbg.addButton then
    dbg.addButton("Prep: start", "extensions.load('cannonball_prep'); cannonball_prep.start()")
    dbg.addButton("Prep: probe here", "cannonball_prep.debugProbeHere()")
    dbg.addButton("Road: fix bumps here", "cannonball_prep.debugFixHere()")
    dbg.addButton("Road: remove debug fixes", "cannonball_prep.debugClearFixes()")
  end
end

-- Debug: probe around the player (from the car's height, so under an
-- overpass it reads the road the car is on) and show what the validator thinks.
local function probeAround(back, ahead, step)
  local pose = earth().pose()
  if not pose then return nil end
  local probes = {}
  local ref = pose.z
  for d = -back, ahead, step do
    local p = geo.offset(pose, pose.heading or 0, d)
    local pr = M.env.probe({ along = d + back, lat = p.lat, lon = p.lon, heading = pose.heading, ref = ref })
    if pr then
      probes[#probes + 1] = pr
      if pr.ground then ref = pr.ground end
    end
  end
  return probes, pose
end

function M.debugProbeHere()
  local probes = probeAround(20, 20, 2)
  if not probes then return nil end
  local issues = validator.check(probes)
  local under = 0
  for _, p in ipairs(probes) do if p.under then under = under + 1 end end
  local text = string.format("probe here: %d probes (%d under a structure), %d issues: %s", #probes, under, #issues,
    json.encode((function() local t = {} for i, it in ipairs(issues) do t[i] = it.rule end return t end)()))
  say(text)
  return probes, issues
end

-- Debug: fix the road 80 m behind to 120 m ahead of the car, right now. For
-- testing the plates at any overpass, without a run.
function M.debugFixHere()
  local probes, pose = probeAround(80, 120, 4)
  if not probes then return nil end
  local issues = validator.check(probes)
  local function pointAt(d) local p = geo.offset(pose, pose.heading or 0, d - 80) return { lat = p.lat, lon = p.lon } end
  local fixes = M.fixesFor(issues, probes, pointAt)
  P.debugFixes = P.debugFixes or {}
  for _, f in ipairs(fixes) do P.debugFixes[#P.debugFixes + 1] = f end
  local rf = g("cannonball_roadfix")
  if rf and rf.setFixes then rf.setFixes("debug", P.debugFixes) end
  local plates = 0
  for _, f in ipairs(fixes) do plates = plates + #f.params.plates end
  say(string.format("Fix here: %d issues, %d fixes, %d plates.", #issues, #fixes, plates))
  return fixes, issues
end

function M.debugClearFixes()
  P.debugFixes = {}
  local rf = g("cannonball_roadfix")
  if rf and rf.setFixes then rf.setFixes("debug", {}) end
  say("Debug road fixes removed.")
end

function M._reset()
  for k in pairs(P) do P[k] = nil end
  P.phase = "idle"
end

return M
