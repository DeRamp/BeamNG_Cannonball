-- Fuel, refueling, range and out-of-fuel tows (GDD section 7.5). Pure Lua,
-- plugged into core/run as the "fuel" system.
--
-- The vehicle's own powertrain burns the fuel; the sample carries what is in
-- the tank (sample.fuelL, sample.fuelCapL). This system:
--   - counts fuel used and estimates range from recent consumption,
--   - remembers the last gas station the car drove past,
--   - fills the tank at a realistic rate while stopped at a pump,
--   - tows the car back to the last station when it runs dry (or ends an
--     Iron Man run),
--   - flags fuel that appears with no pump (a cheat or a reset).

local geo = require("cannonball/core/geo")
local rules = require("cannonball/core/rules")

local M = {}

M.GAL = 3.785411784
M.FILL_GPM = 9               -- gallons per minute at the pump
M.PUMP_RADIUS = 35           -- m from a station's point to count as "at the pump"
M.PASS_RADIUS = 80           -- m to count as having driven past a station
M.EMPTY_RATIO = 0.002        -- tank this empty counts as dry
M.EMPTY_SECONDS = 8          -- dry and not moving for this long = out of fuel
M.RATE_WINDOW = 20000        -- m of driving the range estimate averages over
M.DEFAULT_L_PER_KM = 0.13    -- before there's data (~18 mpg)
M.MAX_STATIONS = 400

local function st(run) return run.sys.fuel end

function M.init(run)
  run.sys.fuel = {
    litres = nil, capacity = nil, used = 0, added = 0, lPerM = M.DEFAULT_L_PER_KM / 1000,
    stations = {}, lastStation = nil, refueling = false, emptyFor = 0, towing = nil, stops = 0,
  }
end

-- Add stations {name, lat, lon, id}. Duplicates (same id or within 20 m) are ignored.
function M.addStations(run, list)
  local s = st(run)
  for _, n in ipairs(list or {}) do
    local dup = false
    for _, o in ipairs(s.stations) do
      if (n.id and o.id == n.id) or geo.distance(o, n) < 20 then dup = true break end
    end
    if not dup then
      s.stations[#s.stations + 1] = { name = n.name, lat = n.lat, lon = n.lon, id = n.id }
      if #s.stations > M.MAX_STATIONS then table.remove(s.stations, 1) end
    end
  end
end

function M.nearestStation(run, p)
  local best, bestD
  for _, o in ipairs(st(run).stations) do
    local d = geo.distance(o, p)
    if not bestD or d < bestD then best, bestD = o, d end
  end
  return best, bestD
end

-- Range in metres from what's in the tank.
function M.range(run)
  local s = st(run)
  if not s.litres or s.lPerM <= 0 then return nil end
  return s.litres / s.lPerM
end

-- Player asks to refuel. Returns true or false, why.
function M.requestRefuel(run, sample)
  local s = st(run)
  if (sample.speed or 0) > 0.5 then return false, "stop at the pump first" end
  local station, d = M.nearestStation(run, sample)
  if not station or d > M.PUMP_RADIUS then return false, "no gas station pump here" end
  if s.capacity and s.litres and s.litres >= s.capacity - 0.1 then return false, "the tank is full" end
  s.refueling = true
  s.refuelStation = station
  s.stops = s.stops + 1
  run.stats.stopCount.fuel = (run.stats.stopCount.fuel or 0) + 1
  return true
end

function M.stopRefuel(run)
  st(run).refueling = false
end

local function handleEmpty(run, now, _, emit)
  local s = st(run)
  local r = run.rules or rules.resolve("standard")
  local runCore = require("cannonball/core/run")
  if r.outOfFuel == "end" then
    emit({ type = "out_of_fuel", outcome = "end" })
    local ev = runCore.endRun(run, "out_of_fuel", now)
    if ev then emit(ev) end
    return
  end
  local target = s.lastStation
  local dist
  if target then
    dist = math.max(0, run.stats.distance - (target.odo or run.stats.distance))
  else
    -- No station passed yet: tow back to the start (you set off full).
    local start = run.route.challenge.start
    target = { name = start.name or "the start", lat = start.lat, lon = start.lon }
    dist = run.stats.distance
  end
  local seconds = rules.towTime(r, dist)
  emit({ type = "out_of_fuel", outcome = "tow", to = target.name, towMiles = geo.miles(dist), seconds = seconds })
  runCore.addPenalty(run, "tow", seconds, now, emit)
  run.stats.stopCount.tow = (run.stats.stopCount.tow or 0) + 1
  runCore.queueAction(run, { type = "teleport", lat = target.lat, lon = target.lon, name = "Towed to " ..
    tostring(target.name) })
  s.emptyFor = 0
  s.towing = { to = target, at = now }
  -- The tow truck leaves you a little fuel to reach the pump.
  if s.capacity then
    runCore.queueAction(run, { type = "setFuel", litres = math.max(s.litres or 0, 1) })
    s.skipDelta = 3
  end
end

function M.tick(run, now, dt, sample, emit)
  local s = st(run)
  local litres, cap = sample.fuelL, sample.fuelCapL
  if cap then s.capacity = cap end
  if litres == nil then return end
  local prev = s.litres
  local speed = sample.speed or 0

  -- Refueling: add fuel at the pump rate.
  if s.refueling then
    if speed > 1 then
      s.refueling = false
      emit({ type = "refuel_stopped", litres = litres })
    else
      local add = M.FILL_GPM * M.GAL / 60 * dt
      local target = math.min(s.capacity or (litres + add), litres + add)
      s.added = s.added + (target - litres)
      run.stats.fuelAdded = s.added
      s.litres = target
      require("cannonball/core/run").queueAction(run, { type = "setFuel", litres = target })
      s.skipDelta = 3 -- the game applies it a tick or two later
      if s.capacity and target >= s.capacity - 0.05 then
        s.refueling = false
        emit({ type = "refuel_done", litres = target })
      end
      return
    end
  end

  if s.skipDelta and s.skipDelta > 0 then
    s.skipDelta = s.skipDelta - 1
    prev = nil
  end
  if prev then
    local delta = litres - prev
    if delta < 0 then
      s.used = s.used + (-delta)
      run.stats.fuelUsed = s.used
      local dist = sample.dist or speed * dt
      if dist > 0 then
        -- Exponential average over RATE_WINDOW metres of driving.
        local w = math.min(1, dist / M.RATE_WINDOW)
        s.lPerM = s.lPerM * (1 - w) + ((-delta) / dist) * w
      end
    elseif delta > 0.5 and not s.towing then
      emit({ type = "fuel_anomaly", litres = delta, message = "Fuel was added without a pump. The run is flagged." })
      run.meta = run.meta or {}
      run.meta.fuelAnomalies = (run.meta.fuelAnomalies or 0) + 1
    end
  end
  s.litres = litres

  -- Stations passed.
  if sample.lat and #s.stations > 0 then
    local station, d = M.nearestStation(run, sample)
    if station and d <= M.PASS_RADIUS and (not s.lastStation or s.lastStation.id ~= station.id
      or s.lastStation.name ~= station.name) then
      s.lastStation = { name = station.name, lat = station.lat, lon = station.lon, id = station.id,
        odo = run.stats.distance }
      emit({ type = "station_passed", name = station.name })
    end
    if s.towing and d and d < M.PUMP_RADIUS * 2 then s.towing = nil end
  end

  -- Out of fuel.
  local empty = (cap and cap > 0 and litres / cap <= M.EMPTY_RATIO) or litres <= 0.05
  if empty and speed < 1 then
    s.emptyFor = s.emptyFor + dt
    if s.emptyFor >= M.EMPTY_SECONDS then handleEmpty(run, now, sample, emit) end
  else
    s.emptyFor = 0
  end
  s.rangeM = M.range(run)
end

function M.view(run)
  local s = st(run)
  if not s or not s.litres then return nil end
  local range = M.range(run)
  local v = {
    litres = s.litres, capacity = s.capacity, ratio = s.capacity and s.capacity > 0 and s.litres / s.capacity or 0,
    rangeMiles = range and geo.miles(range), refueling = s.refueling,
    lastStation = s.lastStation and s.lastStation.name,
  }
  if run.pos then
    local n, d = M.nearestStation(run, run.pos)
    if n then v.nextStationMiles = geo.miles(d); v.nextStation = n.name end
  end
  return v
end

return M
