local surface = require("cannonball/core/surface")
local validator = require("cannonball/core/validator")
local H = require("helpers")
local T = {}

-- Road every 4 m from along 0, flat at 100 unless f changes it.
local function road(n, f)
  local out = {}
  for i = 1, n do
    local p = { along = (i - 1) * 4, ground = 100 }
    if f then f(i, p) end
    out[i] = p
  end
  return out
end

-- The "-_-" dip under an overpass: the road drops 0.8 m for 24 m, and the deck
-- is 7 m over the normal road.
local function dip(i, p)
  if i >= 14 and i <= 19 then p.ground = 99.2 end
  p.clearance = (i >= 12 and i <= 21) and (107 - p.ground) or nil
end

function T.pick_takes_the_top_without_a_reference()
  H.eq(surface.pick({ 100, 107.5 }), 107.5)
end

function T.pick_finds_the_road_under_an_overpass()
  local h, under = surface.pick({ 107.5, 106.6, 100.1 }, 100)
  H.eq(h, 100.1); H.truthy(under)
end

function T.pick_stays_on_the_overpass_when_driving_over_it()
  local h, under = surface.pick({ 107.5, 106.6, 100.1 }, 107.3)
  H.eq(h, 107.5); H.falsy(under)
end

function T.pick_flags_a_surface_far_from_the_reference()
  local h, _, far = surface.pick({ 90 }, 100)
  H.eq(h, 90); H.truthy(far)
end

function T.the_dip_is_a_step_before_the_fix()
  local issues = validator.check(road(32, dip))
  local steps = 0
  for _, it in ipairs(issues) do if it.rule == "step" then steps = steps + 1 end end
  H.truthy(steps >= 2, "both edges of the dip are steps")
end

-- The fixed surface: the plan's top heights, as validator probes.
local function fixed(plan, probes)
  local out = {}
  local byAlong = {}
  for _, pt in ipairs(plan.profile) do byAlong[pt.along] = pt.top end
  for i, p in ipairs(probes) do
    out[i] = { along = p.along, lat = 40, lon = -100, ground = byAlong[p.along] or p.ground }
  end
  return out
end

function T.plan_fills_the_dip_into_gentle_ramps()
  local probes = road(32, dip)
  local plan = assert(surface.plan(probes))
  for _, pt in ipairs(plan.profile) do
    local raw = probes[pt.along / 4 + 1].ground
    H.truthy(pt.top >= raw - 1e-9, "never below the road")
  end
  H.eq(#validator.check(fixed(plan, probes)), 0, "the fixed road is clean")
  H.truthy(plan.clearance >= surface.DEFAULTS.minClearance)
  H.eq(plan.grade, surface.DEFAULTS.grades[1], "gentlest ramp fits")
end

function T.plan_keeps_headroom_by_using_steeper_ramps()
  -- A narrow deck only over the dip, 5.0 m above its floor.
  local probes = road(32, function(i, p)
    if i >= 14 and i <= 19 then p.ground = 99.2; p.clearance = 104.2 - p.ground end
  end)
  local plan = assert(surface.plan(probes))
  H.truthy(plan.grade > surface.DEFAULTS.grades[1], "steeper than the gentlest")
  H.truthy(plan.clearance >= surface.DEFAULTS.minClearance - 1e-9, "kept 4.5 m")
  H.falsy(plan.tight)
end

function T.plan_rides_over_a_lip()
  local probes = road(30, function(i, p) if i == 15 then p.ground = 100.3 end end)
  local plan = assert(surface.plan(probes))
  H.eq(#validator.check(fixed(plan, probes)), 0)
end

function T.plan_bridges_a_hole()
  local probes = road(20, function(i, p) if i >= 9 and i <= 11 then p.ground = nil end end)
  local plan = assert(surface.plan(probes))
  local holes = 0
  for _, pt in ipairs(plan.profile) do if pt.hole then holes = holes + 1; H.near(pt.top, 100, 1e-6) end end
  H.eq(holes, 3)
end

function T.plan_on_a_grade_follows_the_grade()
  local probes = road(30, function(i, p)
    p.ground = 100 + (i - 1) * 0.2           -- 5 % climb
    if i == 15 then p.ground = p.ground - 0.5 end
  end)
  local plan = assert(surface.plan(probes))
  H.eq(#validator.check(fixed(plan, probes)), 0)
end

function T.smooth_road_needs_no_plan()
  local plan, why = surface.plan(road(20))
  H.eq(plan, nil); H.has(why, "smooth")
end

function T.plates_cover_only_the_lifted_stretch()
  local probes = road(32, dip)
  local plan = assert(surface.plan(probes))
  local plates = surface.plates(plan)
  H.truthy(#plates > 0)
  H.truthy(#plates < #plan.profile - 1, "not the whole stretch")
  for _, pl in ipairs(plates) do H.truthy(pl.to > pl.from) end
end

function T.box_places_a_sloped_plate()
  -- 4 m long, rising 0.2 m, heading north (+y).
  local b = surface.box(0, 0, 0, 4, { z0 = 100, z1 = 100.2, width = 8, thickness = 0.6 })
  H.near(b.yaw, 0, 1e-9)
  H.near(b.pitch, math.atan(0.05), 1e-9)
  H.near(b.sy, math.sqrt(16 + 0.04), 1e-9)
  -- The top surface's middle is at 100.1.
  H.near(b.z + 0.3 * math.cos(b.pitch), 100.1, 1e-9)
end

function T.quat_points_the_plate_along_the_road_and_up_the_slope()
  -- Heading east (yaw 90 deg), climbing 5 %.
  local pitch = math.atan(0.05)
  local qx, qy, qz, qw = surface.quat(math.rad(90), pitch)
  local fwd = surface.rotate(qx, qy, qz, qw, { 0, 1, 0 })
  H.near(fwd[1], math.cos(pitch), 1e-9, "east")
  H.near(fwd[2], 0, 1e-9)
  H.near(fwd[3], math.sin(pitch), 1e-9, "up the slope")
  local up = surface.rotate(qx, qy, qz, qw, { 0, 0, 1 })
  H.truthy(up[3] > 0.99, "the top faces up")
end

return T
