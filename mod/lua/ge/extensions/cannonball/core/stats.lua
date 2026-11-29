-- Run statistics and pace (GDD section 9.1). Pure Lua.

local geo = require("cannonball/core/geo")

local M = {}

M.MOVING_MS = 1.0                     -- above this the car counts as moving
M.THRESHOLDS_MPH = { 70, 90, 100, 120, 150 }
M.MAX_SAMPLE_GAP = 5                  -- s; longer gaps (load, alt-tab) add no distance

function M.new()
  local above = {}
  for _, v in ipairs(M.THRESHOLDS_MPH) do above[tostring(v)] = 0 end
  return {
    distance = 0, movingTime = 0, stoppedTime = 0, topSpeed = 0, above = above,
    stops = { fuel = 0, repair = 0, police = 0, tow = 0, swap = 0, other = 0 },
    stopCount = { fuel = 0, repair = 0, police = 0, tow = 0, swap = 0, other = 0 },
    fuelUsed = 0, fuelAdded = 0, crashes = 0, damage = 0,
    police = { traps = 0, caught = 0, pursuits = 0, escapes = 0, tickets = 0, arrests = 0 },
    penalties = 0,
  }
end

-- One sample. s: {dt (s), speed (m/s), dist (m, optional, else speed*dt), reason
-- (why stopped: "fuel", "repair", "police", "tow", "swap", nil)}.
function M.sample(st, s)
  local dt = s.dt or 0
  if dt <= 0 then return end
  if dt > M.MAX_SAMPLE_GAP then
    -- Time still counts (the clock is wall time) but as stopped, with no distance.
    st.stoppedTime = st.stoppedTime + dt
    local r = s.reason or "other"
    st.stops[r] = (st.stops[r] or 0) + dt
    return
  end
  local speed = s.speed or 0
  local d = s.dist or speed * dt
  st.distance = st.distance + math.max(0, d)
  if speed > st.topSpeed then st.topSpeed = speed end
  if speed >= M.MOVING_MS then
    st.movingTime = st.movingTime + dt
    local mph = geo.mph(speed)
    for _, v in ipairs(M.THRESHOLDS_MPH) do
      if mph >= v then st.above[tostring(v)] = st.above[tostring(v)] + dt end
    end
  else
    st.stoppedTime = st.stoppedTime + dt
    local r = s.reason or "other"
    st.stops[r] = (st.stops[r] or 0) + dt
  end
end

-- Count a new stop of a kind (fuel stop, repair, ticket ...).
function M.countStop(st, reason)
  st.stopCount[reason] = (st.stopCount[reason] or 0) + 1
end

-- Average speed includes every stop; moving average doesn't.
function M.averages(st, elapsed)
  local avg = elapsed > 0 and st.distance / elapsed or 0
  local moving = st.movingTime > 0 and st.distance / st.movingTime or 0
  return avg, moving
end

-- Pace (GDD 9.1): projected total run time = elapsed + left / average speed.
-- Before there is enough data (first 5 minutes or 2 miles), uses `fallbackMph`.
function M.pace(st, elapsed, leftM, fallbackMph)
  local avg = M.averages(st, elapsed)
  local useFallback = elapsed < 300 or st.distance < 3200
  local speed = avg
  if useFallback then speed = geo.ms(fallbackMph or 85) end
  local projectedTotal, eta
  if speed > 0.1 then
    eta = (leftM or 0) / speed
    projectedTotal = elapsed + eta
  end
  return {
    average = avg, averageMph = geo.mph(avg), projectedTotal = projectedTotal, eta = eta,
    estimate = useFallback,
  }
end

function M.economy(st)
  if st.fuelUsed <= 0 then return nil end
  -- litres -> US gallons; metres -> miles
  return geo.miles(st.distance) / (st.fuelUsed / 3.785411784)
end

return M
