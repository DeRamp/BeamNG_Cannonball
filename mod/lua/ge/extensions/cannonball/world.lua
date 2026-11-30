-- cannonball_world: traffic pool from historical averages, and police
-- visuals. Loaded as the GE extension `cannonball_world`.
--
-- Once a minute it works out how busy this road should be at the run's local
-- time (core/traffic) and sets BeamNG's traffic pool size to match, within a
-- player-set maximum (default 8, GDD 7.1). During a pursuit it asks BeamNG's
-- own police (if any police cars are in the pool) to chase the player.
-- All game calls are guarded; the decisions are in core/traffic and core/police.
--
-- It also keeps AI traffic sane on BeamNG.Earth roads (GDD 7.1):
--   * Road graph repairs: Earth hands BeamNG a new AI road graph every few
--     hundred metres with map.reset(nodes). We wrap map.reset and, before the
--     graph reaches BeamNG, join highway carriageways that stop and restart
--     (traffic U-turns at those dead ends) and damp short dead-end stubs off
--     highways (traffic darts onto them). core/navfix does the work.
--   * A watchdog (core/aiwatch) samples every traffic car twice a second,
--     counts pop-ins and pop-outs next to the player, U-turns at speed and
--     highway exits onto stubs, and recycles the offender once it is out of
--     the player's way. It runs whether or not a run is going.

local traffic = require("cannonball/core/traffic")
local aiwatch = require("cannonball/core/aiwatch")
local navfix = require("cannonball/core/navfix")
local timeutil = require("cannonball/core/timeutil")
local clock = require("cannonball/core/clock")

local M = {}

M.settings = { manageTraffic = true, maxPool = 8, policeVisuals = true, fixNavgraph = true, watchTraffic = true }
M.EVERY = 60
M.WATCH_EVERY = 0.5

local function g(name) return rawget(_G, name) end
local function main() return g("cannonball_main") or require("cannonball/main") end

M.env = {
  setPool = function(n)
    local t = g("gameplay_traffic")
    if type(t) ~= "table" then return false end
    if type(t.setActiveAmount) == "function" then return pcall(t.setActiveAmount, n) end
    return false
  end,
  chase = function(on)
    local p = g("gameplay_police")
    if type(p) ~= "table" then return false end
    local getVeh = g("getPlayerVehicle")
    local veh = type(getVeh) == "function" and getVeh(0)
    if not veh then return false end
    if type(p.setPursuitMode) == "function" then return pcall(p.setPursuitMode, on and 1 or 0, veh:getId()) end
    return false
  end,
}

-- AI traffic: game side ---------------------------------------------------------------------

local function vecXYZ(v)
  if not v then return nil end
  return v.x or v[1], v.y or v[2], v.z or v[3]
end

-- Every traffic car as an aiwatch sample, and the player. Nil without traffic.
local function gameTrafficSample()
  local t, be = g("gameplay_traffic"), g("be")
  if type(t) ~= "table" or type(t.getTrafficData) ~= "function" or not be then return nil end
  local getVeh = g("getPlayerVehicle")
  local pv = type(getVeh) == "function" and getVeh(0)
  if not pv then return nil end
  local px, py, pz = vecXYZ(pv:getPosition())
  local pvx, pvy = vecXYZ(pv:getVelocity())
  local player = { x = px, y = py, z = pz, vx = pvx, vy = pvy }
  local mp = g("map")
  local cars = {}
  for id in pairs(t.getTrafficData() or {}) do
    local obj = be:getObjectByID(id)
    if obj and id ~= pv:getId() then
      local pos = obj:getPosition()
      local x, y, z = vecXYZ(pos)
      local vx, vy = vecXYZ(obj:getVelocity())
      local c = { id = id, x = x, y = y, z = z, vx = vx, vy = vy }
      if M._navGraph and mp and type(mp.findClosestRoad) == "function" then
        local ok, _, n1, n2 = pcall(mp.findClosestRoad, pos)
        if ok then c.road = navfix.roadInfo(M._navGraph, n1, n2) end
      end
      cars[#cars + 1] = c
    end
  end
  return player, cars
end

-- Move a car far from the player: BeamNG's traffic respawns it somewhere sensible.
local function gameRecycle(id)
  local t = g("gameplay_traffic")
  if type(t) ~= "table" then return false end
  if type(t.forceTeleport) == "function" then return pcall(t.forceTeleport, id) end
  return false
end

-- Wrap map.reset so Earth's AI road graph is repaired before BeamNG uses it.
local function gameHookNavgraph(fix)
  local mp = g("map")
  if type(mp) ~= "table" or type(mp.reset) ~= "function" then return false end
  if mp._cannonballReset then return true end
  local orig = mp.reset
  mp._cannonballReset = orig
  mp.reset = function(nodes, ...)
    if type(nodes) == "table" then pcall(fix, nodes) end
    return orig(nodes, ...)
  end
  return true
end

local function gameUnhookNavgraph()
  local mp = g("map")
  if type(mp) == "table" and mp._cannonballReset then
    mp.reset = mp._cannonballReset
    mp._cannonballReset = nil
  end
end

M.env.sample = gameTrafficSample
M.env.recycle = gameRecycle
M.env.hookNavgraph = gameHookNavgraph
M.env.unhookNavgraph = gameUnhookNavgraph
M.env.clock = function() local os_ = g("os") or os return os_.clock() end

M._watch = aiwatch.new()
M._nav = { builds = 0, gaps = 0, stubs = 0, errors = 0 }

-- Repair one road graph from Earth (the nodes table map.reset is given).
function M.fixNavgraph(nodes)
  if not M.settings.fixNavgraph then return nil end
  local gr = { nodes = nodes }
  local ok, res = pcall(function()
    local f = navfix.find(gr)
    return navfix.apply(gr, f)
  end)
  M._nav.builds = M._nav.builds + 1
  if not ok then M._nav.errors = M._nav.errors + 1; M._nav.lastError = tostring(res); return nil end
  M._nav.gaps = M._nav.gaps + res.gaps
  M._nav.stubs = M._nav.stubs + res.stubs
  M._nav.last = res
  M._navGraph = gr
  return res
end

local watchAcc, watchStart = 0, nil
function M.watchTick(dt)
  watchAcc = watchAcc + (dt or 0)
  if watchAcc < M.WATCH_EVERY then return end
  watchAcc = 0
  -- Always count (so a test can compare); only recycle when the watchdog is on.
  local player, cars = M.env.sample()
  if not player then return end
  local t = M.env.clock()
  watchStart = watchStart or t
  aiwatch.forgive(M._watch, cars)
  for _, a in ipairs(aiwatch.observe(M._watch, t, player, cars)) do
    if a.type == "recycle" and M.settings.watchTraffic then M.env.recycle(a.id) end
  end
end

function M.trafficView()
  local hours = watchStart and (M.env.clock() - watchStart) / 3600 or 0
  return { watch = aiwatch.summary(M._watch, hours), nav = M._nav, minutes = hours * 60 }
end

function M.trafficReport()
  local v = M.trafficView()
  local w = v.watch
  local text = string.format(
    "AI traffic, last %.0f min: %d pop-ins, %d pop-outs, %d U-turns, %d stub exits, %d flagged to recycle. "
    .. "Road graph: %d builds, %d gaps joined, %d stub links damped, %d errors. "
    .. "Graph fixes %s, watchdog %s.",
    v.minutes, w.popin, w.popout, w.uturn, w.exit, w.recycled, v.nav.builds, v.nav.gaps, v.nav.stubs, v.nav.errors,
    M.settings.fixNavgraph and "ON" or "OFF", M.settings.watchTraffic and "ON" or "OFF")
  local m = main()
  if m.notify then m.notify(text, 10) end
  return text
end

function M.trafficReset()
  M._watch = aiwatch.new()
  watchStart = nil
  M._nav = { builds = 0, gaps = 0, stubs = 0, errors = 0 }
end

function M.onExtensionLoaded()
  local ok, hooked = pcall(M.env.hookNavgraph, M.fixNavgraph)
  M._hooked = ok and hooked == true
  local dbg = g("cannonball_debug")
  if dbg and dbg.addButton then
    dbg.addButton("Traffic: AI report", "cannonball_world.trafficReport()")
    dbg.addButton("Traffic: reset counts", "cannonball_world.trafficReset()")
    dbg.addButton("Traffic: road graph fixes on/off",
      "cannonball_world.settings.fixNavgraph = not cannonball_world.settings.fixNavgraph; "
      .. "cannonball_world.trafficReport()")
    dbg.addButton("Traffic: watchdog on/off",
      "cannonball_world.settings.watchTraffic = not cannonball_world.settings.watchTraffic; "
      .. "cannonball_world.trafficReport()")
  end
end

function M.onExtensionUnloaded()
  pcall(M.env.unhookNavgraph)
end

local acc = M.EVERY
local chasing = false
M._last = nil

-- Pool size for the run's current place and time (pure; tested).
function M.poolFor(run, now, limitMs)
  if not run or not run.clock or not run.pos then return nil end
  local sim = clock.simNow(run.clock, now)
  local off = timeutil.offsetFor(run.state, run.pos.lon, sim)
  local rel = traffic.relative(sim + off * 3600, traffic.classFromLimit(limitMs))
  local wf = run.sys.weather and run.sys.weather.factors and run.sys.weather.factors.traffic or 1
  return traffic.poolSize(rel, M.settings.maxPool, wf), rel
end

function M.onUpdate(dtReal)
  -- The map hook can only go in once BeamNG's map extension exists.
  if not M._hooked then
    local ok, hooked = pcall(M.env.hookNavgraph, M.fixNavgraph)
    M._hooked = ok and hooked == true
  end
  local okW, errW = pcall(M.watchTick, dtReal)
  if not okW then M._nav.lastError = tostring(errW) end
  local m = main()
  local run = m.currentRun and m.currentRun()
  if not run or run.status ~= "running" then
    if chasing then M.env.chase(false); chasing = false end
    return
  end
  acc = acc + (dtReal or 0)
  if acc >= M.EVERY and M.settings.manageTraffic then
    acc = 0
    local n, rel = M.poolFor(run, m.env.now(), m.env.earth.speedLimit())
    if n and n ~= (M._last and M._last.n) then
      M.env.setPool(n)
      M._last = { n = n, rel = rel }
    end
  end
  local pursuit = run.sys.police and run.sys.police.pursuit
  if M.settings.policeVisuals and (pursuit ~= nil) ~= chasing then
    chasing = pursuit ~= nil
    M.env.chase(chasing)
  end
end

return M
