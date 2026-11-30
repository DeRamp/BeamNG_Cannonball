-- Historical Cannonball records and pace markers (GDD 9.4). Pure Lua.
--
-- Records have no position data, so a record's marker assumes an even
-- average speed along your route: their distance = your route length x
-- (your elapsed / their time). Labelled as an estimate. Only for the
-- Cannonball (C2C) challenge. The gap is your projected total minus theirs.

local timeutil = require("cannonball/core/timeutil")

local M = {}

local function hm(h, m) return h * 3600 + m * 60 end

-- From Wikipedia's Cannonball Run challenge article (GDD 9.4). Disputed runs
-- say so; claims shown false are left out.
M.TABLE = {
  { year = 1933, time = hm(53, 30), team = 'Erwin "Cannon Ball" Baker', car = "Graham-Paige Blue Streak 8" },
  { year = 1964, time = hm(48, 9), team = "Stanley Rosenthal, Skip Jaehne", car = "Sunbeam Imp Sport" },
  { year = 1971, time = hm(40, 51), team = "Brock Yates Sr and Jr, Steve Smith, Jim Williams",
    car = "Dodge Custom Sportsman" },
  { year = 1971, time = hm(35, 54), team = "Dan Gurney, Brock Yates", car = "Ferrari Daytona" },
  { year = 1975, time = hm(35, 53), team = "Jack May, Rick Cline", car = "Ferrari Dino 246 GTS" },
  { year = 1979, time = hm(32, 51), team = "Dave Heinz, Dave Yarborough", car = "Jaguar XJS" },
  { year = 1983, time = hm(32, 7), team = "David Diem, Doug Turner", car = "Ferrari 308 (US Express)" },
  { year = 2006, time = hm(31, 4), team = "Alex Roy, Dave Maher", car = "BMW M5" },
  { year = 2013, time = hm(28, 50), team = "Ed Bolian, Dave Black, Dan Huang", car = "Mercedes CL55 AMG" },
  { year = 2019, time = hm(27, 25), team = "Arne Toman, Doug Tabbutt, Berkeley Chadwick", car = "Mercedes E63 AMG" },
  { year = 2020, time = hm(26, 38), team = "Chris Allen, James Allen, Kale Odhner", car = "Audi A8", disputed = true },
  { year = 2020, time = hm(25, 39), team = "Arne Toman, Doug Tabbutt, Dunadel Daryoush", car = "Audi S6",
    current = true },
}

local function surname(team)
  local first = team:match("^([^,]+)")
  return (first:match("(%S+)%s*$") or first):gsub('"', "")
end

function M.label(r)
  return string.format("%s %d, %s%s", surname(r.team), r.year, timeutil.formatDuration(r.time):sub(1, -4),
    r.disputed and " (disputed)" or "")
end

-- Markers for the HUD, sorted by gap. me = {elapsed, routeLength, done, projectedTotal}.
function M.markers(me, list)
  local out = {}
  for _, r in ipairs(list or M.TABLE) do
    local frac = math.min(1, (me.elapsed or 0) / r.time)
    local gap = me.projectedTotal and (me.projectedTotal - r.time) or nil
    out[#out + 1] = {
      label = M.label(r), time = r.time, year = r.year, disputed = r.disputed, estimate = true,
      distance = frac * (me.routeLength or 0),
      behindYouBy = (me.done or 0) - frac * (me.routeLength or 0), -- m; positive = you're ahead on the road
      gap = gap, -- s; negative = you're projected to beat it
    }
  end
  table.sort(out, function(a, b) return math.abs(a.gap or 1e12) < math.abs(b.gap or 1e12) end)
  return out
end

-- The next record you're projected to beat or are chasing, as a HUD line.
function M.callout(markers)
  local best
  for _, m in ipairs(markers) do
    if m.gap and m.gap < 0 and (not best or m.time < best.time) then best = m end
  end
  if best then
    return string.format("%s: you're projected %s ahead", best.label, timeutil.formatShort(-best.gap)), best
  end
  local chase
  for _, m in ipairs(markers) do
    if m.gap and (not chase or m.gap < chase.gap) then chase = m end
  end
  if chase then
    return string.format("%s: you're projected %s behind", chase.label, timeutil.formatShort(chase.gap)), chase
  end
  return nil
end

-- Records you newly beat (projected), for a one-time callout.
function M.newlyBeaten(markers, seen)
  local out = {}
  for _, m in ipairs(markers) do
    local key = m.label
    if m.gap and m.gap < 0 and not seen[key] then seen[key] = true; out[#out + 1] = m end
    if m.gap and m.gap > 300 then seen[key] = nil end -- fell well behind again
  end
  return out
end

-- A past run (your own or the leaderboard's) from its 1 Hz telemetry:
-- {{t, d}, ...} with t elapsed seconds and d metres driven.
function M.trace(rows, startT)
  local out = {}
  local last = -1e9
  for _, r in ipairs(rows) do
    if r.t - last >= 60 then
      out[#out + 1] = { t = r.t - (startT or rows[1].t), d = r.d or 0 }
      last = r.t
    end
  end
  return out
end

-- Where a traced run was at an elapsed time (interpolated).
function M.traceAt(trace, elapsed)
  if #trace == 0 then return 0 end
  if elapsed <= trace[1].t then return trace[1].d end
  for i = 2, #trace do
    if trace[i].t >= elapsed then
      local a, b = trace[i - 1], trace[i]
      local k = (elapsed - a.t) / math.max(1, b.t - a.t)
      return a.d + (b.d - a.d) * k
    end
  end
  return trace[#trace].d
end

-- Marker for a past run with real telemetry: real position, gap by finish time.
function M.runMarker(label, trace, finalTime, me)
  return {
    label = label, time = finalTime, estimate = false,
    distance = M.traceAt(trace, me.elapsed or 0),
    gap = me.projectedTotal and (me.projectedTotal - finalTime) or nil,
  }
end

return M
