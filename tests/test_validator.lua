local validator = require("cannonball/core/validator")
local H = require("helpers")
local T = {}

-- Flat road every 4 m, then apply changes.
local function road(n, f)
  local out = {}
  for i = 1, n do
    local p = { along = (i - 1) * 4, lat = 40, lon = -100 + i * 0.00005, ground = 100, terrain = 100 }
    if f then f(i, p) end
    out[i] = p
  end
  return out
end

local function rules(issues)
  local s = {}
  for _, it in ipairs(issues) do s[it.rule] = (s[it.rule] or 0) + 1 end
  return s
end

function T.flat_road_is_clean()
  H.eq(#validator.check(road(100)), 0)
end

function T.steady_grade_is_not_a_step()
  H.eq(#validator.check(road(100, function(i, p) p.ground = 100 + i * 0.24; p.terrain = p.ground end)), 0)
end

function T.hole_and_bridge_without_deck()
  local r = rules(validator.check(road(20, function(i, p)
    if i == 5 then p.ground = nil end
    if i == 12 then p.ground = nil; p.bridge = true end
  end)))
  H.eq(r.hole, 1); H.eq(r.bridge_deck, 1)
end

function T.steps_and_bumps()
  local r = rules(validator.check(road(20, function(i, p)
    if i >= 5 then p.ground = p.ground + 1.0 end   -- 1 m step
    if i >= 15 then p.ground = p.ground + 0.25 end -- 25 cm bump
    p.terrain = p.ground
  end)))
  H.eq(r.step, 1); H.eq(r.bump, 1)
end

function T.slope_change()
  -- Grade goes from 0 % to 24 % over 32 m: too sharp a crest, but no single step.
  local r = rules(validator.check(road(40, function(i, p)
    local g = 100
    for k = 11, i do g = g + math.min(0.96, (k - 10) * 0.12) end
    p.ground = g; p.terrain = g
  end)))
  H.truthy(r.slope and r.slope >= 1, "slope")
  H.eq(r.step, nil); H.eq(r.bump, nil)
end

function T.gentle_vertical_curve_is_fine()
  -- 0 % to 6 % over 200 m.
  local r = rules(validator.check(road(100, function(i, p)
    local g = 100
    for k = 1, i do g = g + 4 * 0.06 * math.min(1, k / 50) end
    p.ground = g; p.terrain = g
  end)))
  H.eq(r.slope, nil); H.eq(r.step, nil); H.eq(r.bump, nil)
end

function T.clearance_lane_and_tunnels()
  local r = rules(validator.check(road(10, function(i, p)
    if i == 2 then p.clearance = 2.5 end                -- something low: blocking
    if i == 3 then p.clearance = 2.5; p.tunnel = true end -- a tunnel roof is meant to be there
    if i == 4 then p.clearance = 7 end
    if i == 5 then p.clearance = 4.0 end                -- a low overpass: warning
    if i == 6 then p.lateral = 0.8 end
    if i == 7 then p.lateral = 2.5 end
  end)))
  H.eq(r.clearance, 1); H.eq(r.lane, 1); H.eq(r.low_overpass, 1)
end

function T.buried_and_floating_but_not_on_structures()
  local r = rules(validator.check(road(10, function(i, p)
    if i == 2 then p.terrain = 104 end
    if i == 4 then p.terrain = 96 end
    if i == 6 then p.terrain = 90; p.bridge = true end
  end)))
  H.eq(r.buried, 1); H.eq(r.floating, 1)
end

function T.missing_speed_limit_is_info()
  local issues = validator.check(road(2, function(i, p) if i == 1 then p.checkLimit = true end end))
  H.eq(issues[1].rule, "no_limit"); H.eq(issues[1].severity, "info")
end

function T.fuel_gaps()
  local mi = 1609.344
  local gaps = validator.checkFuel({ { along = 200 * mi }, { along = 300 * mi } }, 700 * mi, 400 * mi)
  -- safe gap is 340 mi: 0-200 ok, 200-300 ok, 300-700 too far
  H.eq(#gaps, 1); H.near(gaps[1].gapMiles, 400, 0.01)
  H.eq(#validator.checkFuel({}, 100 * mi, 400 * mi), 0)
end

function T.spots_merge_and_summary()
  local issues = validator.check(road(200, function(i, p)
    if i == 10 or i == 12 then p.ground = nil end   -- one spot
    if i == 100 then p.clearance = 2 end             -- another
    if i == 150 then p.terrain = 104 end             -- a warning
  end))
  local spots = validator.spots(issues)
  H.eq(#spots, 3)
  H.eq(spots[1].severity, "blocking"); H.eq(spots[1].count, 2)
  local s = validator.summary(spots)
  H.eq(s.blocking, 2); H.eq(s.warning, 1); H.falsy(s.cleared)
  spots[1].status = "waived"; spots[2].status = "fixed"
  s = validator.summary(spots)
  H.truthy(s.cleared); H.eq(s.waived, 1); H.eq(s.fixed, 1)
end

function T.recheck_marks_fixed_or_open()
  local spot = { from = 36, to = 44, status = "open", severity = "blocking" }
  H.eq(validator.recheck(spot, road(30)), "fixed")
  spot.status = "open"
  H.eq(validator.recheck(spot, road(30, function(i, p) if i == 11 then p.ground = nil end end)), "open")
end

return T
