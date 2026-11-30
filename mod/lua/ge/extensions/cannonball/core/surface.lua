-- Road surface under structures, and smoothing plates (GDD section 6). Pure Lua.
--
-- 1. pick(): a ray straight down from high up hits an overpass deck before the
--    road under it. Route prep casts down through every layer and keeps the
--    surface nearest to where the road should be (the previous probe's height).
--
-- 2. plan(): turn a bad stretch of road into a smooth surface the car can
--    drive on, built from thin collision plates laid on top of the road. The
--    surface never goes below the road, and its grade changes by at most `g`
--    from the road's own line. That fills the sharp "-_-" dips under overpasses
--    (roads lowered to meet a clearance minimum) into gentle ramps, rides over
--    lips and humps, and bridges holes. Where an overpass is above, it keeps at
--    least `minClearance` of headroom, trying steeper ramps before giving up.

local M = {}

M.DEFAULTS = {
  maxJump = 3.0,        -- m; a surface further than this from the expected height is another level
  pad = 30,             -- m of road either side of a spot used for the ramps
  grades = { 0.02, 0.035, 0.05, 0.07, 0.10 }, -- ramp grades to try, gentlest first
  minClearance = 4.5,   -- m of headroom to keep under a structure
  minLift = 0.02,       -- m; thinner than this, no plate is needed
  thickness = 0.6,      -- m; plates go this deep below their top surface
  width = 8.0,          -- m across the road
  overlap = 0.3,        -- m each plate overlaps the next
  passes = 12,          -- corner-rounding passes
}

local function opt(o, k) if o and o[k] ~= nil then return o[k] end return M.DEFAULTS[k] end

-- hits: heights of every surface found straight down (any order). ref: where
-- the road should be (nil = unknown, take the top one). Returns the height,
-- and true if the road is under another surface (an overpass or a deck).
function M.pick(hits, ref, o)
  if type(hits) ~= "table" or #hits == 0 then return nil, false end
  local sorted = {}
  for i, h in ipairs(hits) do sorted[i] = h end
  table.sort(sorted, function(a, b) return a > b end)
  if ref == nil then return sorted[1], false end
  local best, bestD
  for _, h in ipairs(sorted) do
    local d = math.abs(h - ref)
    if not bestD or d < bestD - 1e-9 then best, bestD = h, d end
  end
  local under = best < sorted[1] - 0.5
  if bestD > opt(o, "maxJump") then
    -- Nothing near the expected level: the nearest is still the best guess.
    return best, under, true
  end
  return best, under
end

-- The smallest surface s >= r whose slope never exceeds g, pinned to 0 at
-- both ends: s(x) = max over j of (r_j - g * |x - x_j|).
local function envelope(xs, r, g)
  local n = #xs
  local s = {}
  for i = 1, n do
    local best = -math.huge
    for j = 1, n do
      local v = r[j] - g * math.abs(xs[i] - xs[j])
      if v > best then best = v end
    end
    s[i] = best
  end
  return s
end
M.envelope = envelope

-- Round the envelope's corners (its peaks and feet) so the grade changes
-- gradually: a few passes of a 3-point average, never dipping below r.
local function round(s, r, passes)
  local n = #s
  for _ = 1, passes do
    local t = {}
    for i = 2, n - 1 do t[i] = math.max(r[i], (s[i - 1] + s[i] + s[i + 1]) / 3) end
    for i = 2, n - 1 do s[i] = t[i] end
  end
  return s
end

-- probes: { {along, ground, clearance?}, ... } in route order, covering the bad
-- stretch and some good road either side (ground nil = a hole). Returns
-- { profile = {{along, top, lift}}, grade, clearance = worst headroom } or nil, why.
function M.plan(probes, o)
  local pts = {}
  for _, p in ipairs(probes) do
    if p.along then pts[#pts + 1] = p end
  end
  if #pts < 3 then return nil, "too few probes" end
  local first, last
  for i = 1, #pts do if pts[i].ground then first = i break end end
  for i = #pts, 1, -1 do if pts[i].ground then last = i break end end
  if not first or first == last then return nil, "no road at either end" end
  local a, b = pts[first], pts[last]
  local span = b.along - a.along
  if span <= 0 then return nil, "probes out of order" end
  local function baseline(x) return a.ground + (b.ground - a.ground) * (x - a.along) / span end
  local xs, r, over = {}, {}, {}
  for i = first, last do
    local p, k = pts[i], #xs + 1
    xs[k] = p.along
    -- A hole has no ground: the plate must bridge it at the baseline.
    r[k] = p.ground and (p.ground - baseline(p.along)) or 0
    -- Headroom: the structure above, as a height over the baseline.
    over[k] = (p.ground and p.clearance) and (p.ground + p.clearance - baseline(p.along)) or nil
  end
  -- Ends pinned to the road.
  r[1], r[#r] = 0, 0
  local chosen, worst
  -- Gentlest ramps first; rounding the corners costs a little headroom, so
  -- under a low structure try less rounding before steeper ramps.
  local passes = opt(o, "passes")
  local tries = {}
  for _, g in ipairs(opt(o, "grades")) do
    for _, n in ipairs({ passes, math.floor(passes / 3), 0 }) do tries[#tries + 1] = { g = g, n = n } end
  end
  for _, t in ipairs(tries) do
    local s = round(envelope(xs, r, t.g), r, t.n)
    local w = math.huge
    for i = 1, #xs do
      if over[i] then w = math.min(w, over[i] - s[i]) end
    end
    chosen, worst = { g = t.g, s = s }, w
    if w >= opt(o, "minClearance") then break end
  end
  local profile = {}
  local needed = false
  for i = 1, #xs do
    local raw = pts[first + i - 1].ground
    local top = baseline(xs[i]) + chosen.s[i]
    local lift = raw and (top - raw) or math.huge
    if lift > opt(o, "minLift") then needed = true end
    profile[i] = { along = xs[i], top = top, lift = raw and lift or nil, hole = raw == nil }
  end
  if not needed then return nil, "road is already smooth" end
  return { profile = profile, grade = chosen.g, clearance = (worst < math.huge) and worst or nil,
    tight = worst < opt(o, "minClearance") }
end

-- Plates for a planned profile: one box per stretch between two profile
-- points where the surface is lifted. Each plate is in route terms:
-- { from, to (along), z0, z1 (top surface heights at its ends), width, thickness }.
-- The caller turns along into positions.
function M.plates(plan, o)
  local out = {}
  if not plan then return out end
  local pr = plan.profile
  local minLift = opt(o, "minLift")
  local ov = opt(o, "overlap")
  for i = 1, #pr - 1 do
    local p, q = pr[i], pr[i + 1]
    local lifted = (p.lift == nil or p.lift > minLift) or (q.lift == nil or q.lift > minLift)
    if lifted then
      out[#out + 1] = { from = p.along - ov, to = q.along + ov, z0 = p.top, z1 = q.top,
        width = opt(o, "width"), thickness = opt(o, "thickness") }
    end
  end
  return out
end

-- Box placement for a plate between two points (in metres, game x/y): the
-- centre, yaw (rad, 0 = +y), pitch (rad, nose up positive), and scale
-- (x across, y along, z thick) for a unit cube mesh centred on its origin.
function M.box(x0, y0, x1, y1, plate)
  local dx, dy = x1 - x0, y1 - y0
  local len = math.sqrt(dx * dx + dy * dy)
  if len < 1e-6 then return nil end
  local dz = plate.z1 - plate.z0
  local pitch = math.atan(dz / len)
  local slant = math.sqrt(len * len + dz * dz)
  local topMid = (plate.z0 + plate.z1) / 2
  -- The centre sits half a thickness below the top surface, along the plate's normal.
  local t = plate.thickness / 2
  local nx, ny = dx / len, dy / len
  local cz = topMid - t * math.cos(pitch)
  local back = t * math.sin(pitch)
  return {
    x = (x0 + x1) / 2 + nx * back, y = (y0 + y1) / 2 + ny * back, z = cz,
    yaw = math.atan2(dx, dy), pitch = pitch,
    sx = plate.width, sy = slant, sz = plate.thickness,
  }
end

-- Rotation for a box: pitch about its own x axis (nose up), then yaw about z,
-- clockwise from +y as compass headings go. Returns quaternion x, y, z, w.
function M.quat(yaw, pitch)
  local hy, hp = -yaw / 2, pitch / 2
  local cy, sy, cp, sp = math.cos(hy), math.sin(hy), math.cos(hp), math.sin(hp)
  -- qYaw = (0, 0, sy, cy), qPitch = (sp, 0, 0, cp); q = qYaw * qPitch
  return cy * sp, sy * sp, sy * cp, cy * cp
end

-- Rotate vector v by quaternion (x, y, z, w).
function M.rotate(qx, qy, qz, qw, v)
  -- t = 2 * cross(q.xyz, v); v' = v + w * t + cross(q.xyz, t)
  local tx = 2 * (qy * v[3] - qz * v[2])
  local ty = 2 * (qz * v[1] - qx * v[3])
  local tz = 2 * (qx * v[2] - qy * v[1])
  return {
    v[1] + qw * tx + (qy * tz - qz * ty),
    v[2] + qw * ty + (qz * tx - qx * tz),
    v[3] + qw * tz + (qx * ty - qy * tx),
  }
end

return M
