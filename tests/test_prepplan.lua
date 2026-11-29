local prepplan = require("cannonball/core/prepplan")
local geo = require("cannonball/core/geo")
local H = require("helpers")
local T = {}

local line = { { lat = 40, lon = -100 }, { lat = 40, lon = -99.9 } } -- ~8.5 km

function T.hops_cover_the_line()
  local plan = prepplan.new(line)
  H.eq(#plan.hops, math.ceil(plan.total / prepplan.HOP_SPACING))
  H.near(plan.hops[1].heading, 90, 0.5)
  H.eq(plan.hops[1].along, 0)
end

function T.probe_points_per_hop()
  local plan = prepplan.new(line)
  local cum = geo.cumulative(line)
  local pts = prepplan.probePoints(plan, line, cum, 1)
  H.eq(#pts, math.ceil(prepplan.HOP_SPACING / prepplan.PROBE_STEP))
  H.near(pts[2].along - pts[1].along, prepplan.PROBE_STEP, 1e-9)
  local last = prepplan.probePoints(plan, line, cum, #plan.hops)
  H.truthy(last[#last].along < plan.total)
  H.eq(#prepplan.probePoints(plan, line, cum, 999), 0)
end

function T.advance_and_progress()
  local plan = prepplan.new(line)
  H.eq(prepplan.progress(plan).done, 0)
  for _ = 1, #plan.hops - 1 do H.falsy(prepplan.advance(plan)) end
  H.truthy(prepplan.advance(plan))
  local pr = prepplan.progress(plan)
  H.eq(pr.ratio, 1); H.eq(pr.etaSeconds, 0)
end

function T.hops_for_a_stretch()
  local plan = prepplan.new(line)
  local hs = prepplan.hopsFor(plan, 1000, 1100)
  H.truthy(#hs >= 1 and #hs <= 2)
end

return T
