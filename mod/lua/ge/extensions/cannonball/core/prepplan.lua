-- Route prep plan (GDD section 6.1): the hops the prep tool teleports through
-- to load (and so cache) every block of the corridor, and the probe points it
-- checks at each hop. Pure Lua; progress is resumable.

local geo = require("cannonball/core/geo")

local M = {}

M.HOP_SPACING = 450    -- m between teleports; under one 512 m block so blocks overlap
M.PROBE_STEP = 4       -- m between probes along the line
M.SECONDS_PER_HOP = 6  -- rough wait for the world to build after a teleport

function M.new(geometry, o)
  o = o or {}
  local cum = geo.cumulative(geometry)
  local total = cum[#cum] or 0
  local spacing = o.hopSpacing or M.HOP_SPACING
  local hops = {}
  local d = 0
  while d < total do
    local p, idx = geo.pointAlong(geometry, cum, d)
    local nextP = geo.pointAlong(geometry, cum, math.min(total, d + 20))
    hops[#hops + 1] = { along = d, lat = p.lat, lon = p.lon, index = idx, heading = geo.bearing(p, nextP) }
    d = d + spacing
  end
  return {
    total = total, spacing = spacing, probeStep = o.probeStep or M.PROBE_STEP,
    hops = hops, next = 1, done = false, startedAt = nil, issues = {}, cum = nil,
  }
end

-- The probe points a hop is responsible for: from its along up to the next hop.
function M.probePoints(plan, geometry, cum, hopIndex)
  local hop = plan.hops[hopIndex]
  if not hop then return {} end
  local to = math.min(plan.total, hop.along + plan.spacing)
  local out = {}
  local d = hop.along
  while d < to do
    local p = geo.pointAlong(geometry, cum, d)
    local ahead = geo.pointAlong(geometry, cum, math.min(plan.total, d + 2))
    out[#out + 1] = { along = d, lat = p.lat, lon = p.lon, heading = geo.bearing(p, ahead) }
    d = d + plan.probeStep
  end
  return out
end

function M.advance(plan)
  plan.next = plan.next + 1
  if plan.next > #plan.hops then plan.done = true end
  return plan.done
end

function M.progress(plan)
  local n = #plan.hops
  local doneHops = math.min(n, plan.next - 1)
  return {
    done = doneHops, total = n, ratio = n > 0 and doneHops / n or 1,
    etaSeconds = (n - doneHops) * M.SECONDS_PER_HOP,
    miles = geo.miles(plan.total),
  }
end

-- Hops that cover a stretch (for re-checking one spot).
function M.hopsFor(plan, from, to)
  local out = {}
  for i, h in ipairs(plan.hops) do
    if h.along + plan.spacing >= from and h.along <= to then out[#out + 1] = i end
  end
  return out
end

return M
