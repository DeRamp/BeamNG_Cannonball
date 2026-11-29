-- cannonball_world: traffic pool from historical averages, and police
-- visuals. Loaded as the GE extension `cannonball_world`.
--
-- Once a minute it works out how busy this road should be at the run's local
-- time (core/traffic) and sets BeamNG's traffic pool size to match, within a
-- player-set maximum (default 8, GDD 7.1). During a pursuit it asks BeamNG's
-- own police (if any police cars are in the pool) to chase the player.
-- All game calls are guarded; the decisions are in core/traffic and core/police.

local traffic = require("cannonball/core/traffic")
local timeutil = require("cannonball/core/timeutil")
local clock = require("cannonball/core/clock")

local M = {}

M.settings = { manageTraffic = true, maxPool = 8, policeVisuals = true }
M.EVERY = 60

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
