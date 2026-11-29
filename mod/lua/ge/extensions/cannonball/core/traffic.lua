-- Traffic density from historical averages (GDD section 7.1). Pure Lua.
--
-- Shape of the day, week and year from typical FHWA traffic volume trends:
-- a commuter double peak on weekdays, a single midday hump at weekends, and
-- more traffic in summer. These built-in profiles stand in until the full
-- per-state baked table (tools/bake_traffic) exists; the interface stays the
-- same. Never live data.

local timeutil = require("cannonball/core/timeutil")

local M = {}

-- Share of the day's traffic in each hour (0..23), each sums to ~1.
M.WEEKDAY = {
  0.010, 0.006, 0.005, 0.006, 0.011, 0.028, 0.055, 0.075, 0.068, 0.055, 0.052, 0.054,
  0.056, 0.057, 0.061, 0.069, 0.077, 0.078, 0.063, 0.047, 0.037, 0.031, 0.024, 0.016,
}
M.WEEKEND = {
  0.017, 0.011, 0.008, 0.006, 0.006, 0.010, 0.017, 0.027, 0.040, 0.053, 0.062, 0.068,
  0.071, 0.071, 0.070, 0.069, 0.067, 0.064, 0.058, 0.050, 0.043, 0.036, 0.029, 0.022,
}
-- Normalise so each day sums to exactly 1.
for _, prof in ipairs({ M.WEEKDAY, M.WEEKEND }) do
  local sum = 0
  for _, v in ipairs(prof) do sum = sum + v end
  for i, v in ipairs(prof) do prof[i] = v / sum end
end

-- Month factors (Jan..Dec).
M.MONTH = { 0.86, 0.89, 0.97, 1.0, 1.04, 1.07, 1.08, 1.08, 1.0, 1.01, 0.96, 0.95 }
-- Road classes: relative volume per lane.
M.ROAD = { interstate = 1.0, urban_interstate = 2.2, highway = 0.6, arterial = 0.8, local_road = 0.25, rural = 0.35 }

-- US holidays with heavy travel, as {month, day} or rules.
local function thanksgiving(y)
  local first = timeutil.weekday(y, 11, 1)
  return 1 + (4 - first) % 7 + 21
end

function M.holidayFactor(y, m, d)
  if m == 7 and (d >= 2 and d <= 5) then return 1.15 end
  if m == 11 then
    local tg = thanksgiving(y)
    if d == tg - 1 or d == tg + 3 then return 1.25 end
    if d == tg then return 0.8 end
  end
  if m == 12 and d >= 22 and d <= 31 then return 1.1 end
  if m == 12 and d == 25 then return 0.6 end
  return 1
end

M.thanksgiving = thanksgiving

-- Relative traffic 0..~2.5 (1 = an average interstate hour) at local time.
function M.relative(localT, roadClass)
  local f = timeutil.fields(localT)
  local weekend = f.wday == 0 or f.wday == 6
  local share = (weekend and M.WEEKEND or M.WEEKDAY)[f.hour + 1]
  local rel = share * 24 * M.MONTH[f.month] * (M.ROAD[roadClass or "interstate"] or 1)
  return rel * M.holidayFactor(f.year, f.month, f.day)
end

-- Active AI cars to keep near the player: a small pool, never zero by day.
function M.poolSize(rel, maxPool, weatherFactor)
  maxPool = maxPool or 8
  local n = math.floor(rel * (weatherFactor or 1) * maxPool / 2 + 0.5)
  return math.max(1, math.min(maxPool, n))
end

-- Average traffic speed: limit plus a typical offset, slower when busy or wet.
function M.speedMs(limitMs, rel, weatherFactor)
  local mph = (limitMs or 29) * 2.2369362920544
  local offset = 4 - math.max(0, rel - 1.4) * 12
  return math.max(5, (mph + offset) / 2.2369362920544 * (weatherFactor or 1))
end

-- Road class guess from the posted limit (Earth doesn't give the class yet).
function M.classFromLimit(limitMs)
  local mph = (limitMs or 0) * 2.2369362920544
  if mph >= 64 then return "interstate" end
  if mph >= 50 then return "highway" end
  if mph >= 35 then return "arterial" end
  return "local_road"
end

return M
