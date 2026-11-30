-- Route validator rules (GDD section 6.2). Pure Lua.
--
-- The game side walks the prepared corridor and turns the world into a list of
-- probes, one every few metres along the route. This module only judges them,
-- so every rule is unit tested with made-up probes.
--
-- Probe fields (all optional except along/lat/lon):
--   along      m from the route start
--   lat, lon
--   ground     height (m) of the first surface hit straight down; nil = nothing hit (a hole)
--   terrain    terrain height under the probe (m), when known
--   clearance  m from the road surface to the first collision above it; nil = clear
--   under      true when the road is under another surface (an overpass deck)
--   lateral    m from the lane centre to the nearest collision at car height; nil = clear
--   bridge     true where the map says bridge
--   tunnel     true where the map says tunnel (or Earth's inTunnel)
--   limitMs    posted speed limit, nil when unknown
--   wayId      OSM way id, when known

local geo = require("cannonball/core/geo")

local M = {}

M.RULES = {
  hole = { severity = "blocking", text = "No road surface (a hole or a gap)" },
  step = { severity = "blocking", text = "Sudden step in the road surface" },
  bump = { severity = "warning", text = "Small step or bump in the road surface" },
  slope = { severity = "warning", text = "Sudden change of slope" },
  clearance = { severity = "blocking", text = "Something solid low over the road" },
  low_overpass = { severity = "warning", text = "Low overpass (under 4.5 m of headroom)" },
  lane = { severity = "blocking", text = "Collision inside the lane (pole, building, sidewalk)" },
  buried = { severity = "warning", text = "Road far below the terrain (buried road)" },
  floating = { severity = "warning", text = "Road far above the terrain (floating road)" },
  bridge_deck = { severity = "blocking", text = "Bridge without a deck" },
  no_limit = { severity = "info", text = "No speed limit known (police use the road class default)" },
  fuel_gap = { severity = "blocking", text = "Gas stations too far apart for this car" },
}

M.DEFAULTS = {
  stepBlocking = 0.35,    -- m between two probes
  stepWarning = 0.15,
  slopeChange = 0.10,     -- grade change (10 %) between neighbouring segments
  clearance = 4.5,        -- m of headroom; less is a low overpass (warning)
  clearanceBlocking = 3.0, -- m; less than this and a car can hit it
  laneHalfWidth = 1.6,    -- m
  buried = 2.0,           -- m road below terrain
  floating = 2.5,         -- m road above terrain (not on a bridge)
  mergeDistance = 60,     -- m; issues closer than this form one spot
  fuelMargin = 0.85,      -- use 85 % of range as the safe gap
}

local function opt(o, k) return (o and o[k]) or M.DEFAULTS[k] end

local function issue(rule, p, extra)
  local r = M.RULES[rule]
  local it = { rule = rule, severity = r.severity, text = r.text, along = p.along, lat = p.lat, lon = p.lon,
    wayId = p.wayId, ground = p.ground, under = p.under }
  for k, v in pairs(extra or {}) do it[k] = v end
  return it
end

-- Judge probes in route order. Returns a list of issues.
--
-- Steps and bumps use the second difference of the surface height: how far a
-- probe is from where the previous grade said it would be. A steady climb has
-- none. Slope changes compare the grade of two 20 m windows, so a vertical
-- curve that changes grade over a long stretch is fine.
function M.check(probes, o)
  local out = {}
  local prev, prevGrade
  local hist = {} -- recent probes with ground, for the window grades
  local slopeOpen = false
  for _, p in ipairs(probes) do
    local structure = p.bridge or p.tunnel
    if p.ground == nil then
      out[#out + 1] = issue(p.bridge and "bridge_deck" or "hole", p)
      hist = {}
      slopeOpen = false
    else
      if prev and prev.ground then
        local dz = p.ground - prev.ground
        local dx = math.max(0.5, p.along - prev.along)
        local expected = (prevGrade or 0) * dx
        local dev = math.abs(dz - expected)
        if prevGrade == nil then dev = math.max(0, math.abs(dz) - 0.1 * dx) end
        if dev > opt(o, "stepBlocking") then
          out[#out + 1] = issue("step", p, { height = dz })
          prevGrade = nil
        elseif dev > opt(o, "stepWarning") then
          out[#out + 1] = issue("bump", p, { height = dz })
          prevGrade = nil
        else
          prevGrade = dz / dx
        end
        if prevGrade == nil and dev <= opt(o, "stepWarning") then prevGrade = dz / dx end
      end
      hist[#hist + 1] = p
      if #hist > 64 then table.remove(hist, 1) end
      -- Window grades over ~20 m each.
      local n = #hist
      local function back(dist)
        for k = n, 1, -1 do if p.along - hist[k].along >= dist then return hist[k] end end
        return nil
      end
      local a, b = back(20), back(40)
      if a and b and a ~= b then
        local gA = (p.ground - a.ground) / (p.along - a.along)
        local gB = (a.ground - b.ground) / (a.along - b.along)
        if math.abs(gA - gB) > opt(o, "slopeChange") then
          if not slopeOpen then out[#out + 1] = issue("slope", p, { change = gA - gB }) end
          slopeOpen = true
        else
          slopeOpen = false
        end
      end
      if p.terrain and not structure then
        if p.terrain - p.ground > opt(o, "buried") then
          out[#out + 1] = issue("buried", p, { depth = p.terrain - p.ground })
        elseif p.ground - p.terrain > opt(o, "floating") then
          out[#out + 1] = issue("floating", p, { height = p.ground - p.terrain })
        end
      end
    end
    if p.clearance and not p.tunnel then
      if p.clearance < opt(o, "clearanceBlocking") then
        out[#out + 1] = issue("clearance", p, { clearance = p.clearance })
      elseif p.clearance < opt(o, "clearance") then
        out[#out + 1] = issue("low_overpass", p, { clearance = p.clearance })
      end
    end
    if p.lateral and p.lateral < opt(o, "laneHalfWidth") then
      out[#out + 1] = issue("lane", p, { lateral = p.lateral })
    end
    if p.limitMs == nil and p.checkLimit then
      out[#out + 1] = issue("no_limit", p)
    end
    prev = p
    if p.ground == nil then prevGrade = nil end
  end
  return out
end

-- Gas station gaps along a route. stations = {{along = m}, ...} (sorted or
-- not), total = route length, rangeM = the car's range. Start and finish count
-- as fuel points (you start full).
function M.checkFuel(stations, total, rangeM, o)
  local alongs = { 0 }
  for _, s in ipairs(stations) do alongs[#alongs + 1] = s.along end
  alongs[#alongs + 1] = total
  table.sort(alongs)
  local safe = rangeM * opt(o, "fuelMargin")
  local out = {}
  for i = 2, #alongs do
    local gap = alongs[i] - alongs[i - 1]
    if gap > safe then
      out[#out + 1] = { rule = "fuel_gap", severity = "blocking", text = M.RULES.fuel_gap.text,
        along = alongs[i - 1], gap = gap, gapMiles = geo.miles(gap) }
    end
  end
  return out
end

local RANK = { blocking = 3, warning = 2, info = 1 }
M.RANK = RANK

-- Merge issues into spots: runs of issues within mergeDistance of each other.
-- A spot keeps the worst severity and every rule that fired.
function M.spots(issues, o)
  table.sort(issues, function(a, b) return (a.along or 0) < (b.along or 0) end)
  local merge = opt(o, "mergeDistance")
  local spots = {}
  local cur
  for _, it in ipairs(issues) do
    if cur and (it.along or 0) - cur.to <= merge then
      cur.to = it.along or cur.to
      cur.rules[it.rule] = (cur.rules[it.rule] or 0) + 1
      cur.count = cur.count + 1
      if RANK[it.severity] > RANK[cur.severity] then cur.severity = it.severity; cur.text = it.text end
      if it.wayId then cur.wayIds[tostring(it.wayId)] = true end
    else
      cur = { from = it.along or 0, to = it.along or 0, lat = it.lat, lon = it.lon, severity = it.severity,
        text = it.text, rules = { [it.rule] = 1 }, count = 1, wayIds = {}, status = "open" }
      if it.wayId then cur.wayIds[tostring(it.wayId)] = true end
      spots[#spots + 1] = cur
    end
  end
  for i, s in ipairs(spots) do
    s.id = string.format("spot-%d-%d", math.floor(s.from), i)
    local list = {}
    for r in pairs(s.rules) do list[#list + 1] = r end
    table.sort(list)
    s.ruleList = list
  end
  return spots
end

-- Is the route cleared (GDD 6.3)? Open blocking spots stop it. Spots can be
-- "fixed" (re-checked clean) or "waived" by the player (listed in the run record).
function M.summary(spots)
  local s = { blocking = 0, warning = 0, info = 0, fixed = 0, waived = 0, open = 0, patched = 0 }
  for _, sp in ipairs(spots) do
    if sp.status == "fixed" then s.fixed = s.fixed + 1
    elseif sp.status == "patched" then s.patched = s.patched + 1
    elseif sp.status == "waived" then s.waived = s.waived + 1
    else
      s.open = s.open + 1
      s[sp.severity] = s[sp.severity] + 1
    end
  end
  s.cleared = s.blocking == 0
  return s
end

-- Re-check one spot with fresh probes covering it.
function M.recheck(spot, probes, o)
  local issues = M.check(probes, o)
  local worst
  for _, it in ipairs(issues) do
    if (it.along or 0) >= spot.from - 20 and (it.along or 0) <= spot.to + 20 then
      if not worst or RANK[it.severity] > RANK[worst] then worst = it.severity end
    end
  end
  if not worst or worst == "info" then
    spot.status = "fixed"
  else
    spot.status = "open"
    spot.severity = worst
  end
  return spot.status
end

return M
