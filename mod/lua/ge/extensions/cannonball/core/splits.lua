-- Splits by state, leg, day and driver (GDD 9.2). Pure Lua, plugged into
-- core/run as the "splits" system. Every bucket holds the same stats, so the
-- splits widget can show any stat as a column for any split as rows.

local geo = require("cannonball/core/geo")

local M = {}

M.DIMENSIONS = { "state", "leg", "day", "driver" }
M.COLUMNS = {
  time = "Time", distance = "Miles", average = "Avg mph", moving = "Moving mph", top = "Top mph",
  fuel = "Fuel (gal)", stops = "Stops", stopped = "Stopped", crashes = "Crashes", tickets = "Tickets",
}

local function bucket()
  return { time = 0, distance = 0, movingTime = 0, stopped = 0, top = 0, fuel = 0, stops = 0, crashes = 0,
    tickets = 0, order = 0 }
end

function M.init(run)
  run.sys.splits = { state = {}, leg = {}, day = {}, driver = {}, n = 0, current = {} }
end

local function keysFor(run, sample)
  local driver = "solo"
  if run.stats.driverTime then
    -- The current driver is whoever cannonball_mp says (it sets run.driver).
    driver = run.driver or driver
  end
  return {
    state = sample.state or run.state or "?",
    leg = tostring(run.legIndex or 1),
    day = sample.localDate or "day 1",
    driver = driver,
  }
end

local function get(s, dim, key)
  local b = s[dim][key]
  if not b then
    s.n = s.n + 1
    b = bucket()
    b.order = s.n
    s[dim][key] = b
  end
  return b
end

function M.tick(run, _, dt, sample)
  local s = run.sys.splits
  local keys = keysFor(run, sample)
  s.current = keys
  local speed = sample.speed or 0
  local dist = sample.dist or speed * dt
  local fuelDrop = 0
  if sample.fuelL and s.lastFuel and sample.fuelL < s.lastFuel then fuelDrop = s.lastFuel - sample.fuelL end
  s.lastFuel = sample.fuelL
  for _, dim in ipairs(M.DIMENSIONS) do
    local b = get(s, dim, keys[dim])
    b.time = b.time + dt
    if dt <= 5 then b.distance = b.distance + dist end
    if speed >= 1 then b.movingTime = b.movingTime + dt else b.stopped = b.stopped + dt end
    if speed > b.top then b.top = speed end
    b.fuel = b.fuel + fuelDrop
  end
end

local COUNTS = { crash = "crashes", ticket = "tickets", refuel_done = "stops", repair_done = "stops",
  ticket_done = "stops" }

function M.onEvent(run, ev)
  local s = run.sys.splits
  local field = COUNTS[ev.type]
  if not s or not field or not s.current.state then return end
  for _, dim in ipairs(M.DIMENSIONS) do
    local b = get(s, dim, s.current[dim])
    b[field] = b[field] + 1
  end
end

-- Rows for one dimension, in the order they were first seen, with the
-- chosen columns formatted as numbers.
function M.table(run, dim, columns)
  local s = run.sys.splits
  if not s or not s[dim] then return {} end
  local rows = {}
  for key, b in pairs(s[dim]) do
    local r = { key = key, order = b.order }
    for _, c in ipairs(columns or { "time", "distance", "average" }) do
      if c == "time" then r.time = b.time
      elseif c == "distance" then r.distance = geo.miles(b.distance)
      elseif c == "average" then r.average = b.time > 0 and geo.mph(b.distance / b.time) or 0
      elseif c == "moving" then r.moving = b.movingTime > 0 and geo.mph(b.distance / b.movingTime) or 0
      elseif c == "top" then r.top = geo.mph(b.top)
      elseif c == "fuel" then r.fuel = b.fuel / 3.785411784
      else r[c] = b[c] end
    end
    rows[#rows + 1] = r
  end
  table.sort(rows, function(a, b) return a.order < b.order end)
  return rows
end

return M
