-- Police, heat and countermeasures (GDD sections 7.2 and 7.3). Pure Lua,
-- plugged into core/run as the "police" system.
--
-- Speed traps are virtual units placed ahead of the car as it drives: cheap,
-- deterministic (seeded per run) and testable. Each one has a kind and a
-- range. When the car comes into range above the limit plus the state's
-- tolerance, the unit stops it:
--   signal  30 s to pull over (stop). Stop -> a ticket stop of 10-20 min of
--           real time, car held. Don't stop -> a pursuit.
--   pursuit a pursuer closes or loses ground on speed. Get far enough away for
--           long enough to escape; stop or get boxed in and it's an arrest.
-- Heat (per state) rises when you are stopped or flee and falls over time.
-- Countermeasures change what you hear and how close a laser gets a reading.
--
-- Sample fields: lat, lon, speed, heading, state, limitMs, night, lightsOff, dist.

local geo = require("cannonball/core/geo")
local rng = require("cannonball/core/rng")
local rules = require("cannonball/core/rules")
local policedata = require("cannonball/core/policedata")
local countermeasures = require("cannonball/core/countermeasures")
local states = require("cannonball/core/states")

local M = {}

M.SPAWN_EVERY = 1609         -- m of driving between trap rolls
M.SPAWN_AHEAD = { 1500, 3500 } -- m ahead a new trap sits
M.DROP_BEHIND = 3000         -- m behind the car a trap is forgotten
M.RANGE = { radar_K = 800, radar_Ka = 900, laser = 450, aircraft = 2500, patrol = 600 }
M.JAMMED_LASER = 150         -- m: a jammed lidar only reads this close
M.ALERT_FACTOR = 2.2         -- radar detectors hear a radar this many ranges away
M.SIGNAL_SECONDS = 30
M.HEAT = { ticket = 15, flee = 35, escape = 10, bolo = 10, lightsOff = 10, plateBump = 5 }
M.HEAT_DECAY_PER_HOUR = 8
M.ESCAPE_GAP = 1500          -- m
M.ESCAPE_SECONDS = 20
M.FALSE_ALERT_PER_MIN = 0.03
M.LOCKOUT_RADIUS = 200
M.LOCKOUT_LEARN = 2          -- false alerts at a spot before it is muted
M.DEFAULT_LIMIT_MS = 29.06   -- 65 mph when the limit is unknown

local function st(run) return run.sys.police end
local function R(run) return run.rules or rules.resolve("standard") end
local function runCore() return require("cannonball/core/run") end

function M.gear(run)
  local list = run.countermeasures or (run.car and run.car.countermeasures) or {}
  return countermeasures.set(list)
end

function M.init(run)
  run.sys.police = {
    heat = {}, rng = rng.seed("police:" .. tostring(run.id)), traps = {}, nextRoll = 0, nextId = 1,
    stop = nil, pursuit = nil, pendingAircraft = nil, alert = nil, lockouts = {}, db = {}, messages = {},
  }
end

function M.heatOf(run, state) return st(run).heat[state or run.state or "?"] or 0 end

local function addHeat(run, state, amount)
  local s = st(run)
  if not state then return end
  s.heat[state] = math.max(0, math.min(100, (s.heat[state] or 0) + amount))
end
M.addHeat = addHeat

-- How many traps to expect: preset level, aggressive option, heat, night, weather.
function M.densityFactor(run, sample, weatherPolice)
  local r = R(run)
  local f = (r.police == "low") and 0.4 or 1
  if r.aggressivePolice then f = f * 1.8 end
  f = f * (1 + M.heatOf(run, sample.state) / 50)
  if sample.night then f = f * 0.6 end
  return f * (weatherPolice or 1)
end

local function message(run, text, kind)
  local s = st(run)
  s.messages[#s.messages + 1] = { text = text, kind = kind }
  if #s.messages > 6 then table.remove(s.messages, 1) end
end

local function spawnTrap(run, sample)
  local s = st(run)
  local pd = policedata.get(sample.state)
  local roll = rng.roll(s)
  local kind
  if pd.aircraft and roll < 0.12 then kind = "aircraft"
  elseif roll < 0.45 then kind = "radar_K"
  elseif roll < 0.75 then kind = "radar_Ka"
  elseif roll < 0.92 then kind = "laser"
  else kind = "patrol" end
  local ahead = M.SPAWN_AHEAD[1] + (M.SPAWN_AHEAD[2] - M.SPAWN_AHEAD[1]) * rng.roll(s)
  local p = geo.offset(sample, sample.heading or 0, ahead)
  local trap = { id = s.nextId, kind = kind, lat = p.lat, lon = p.lon, range = M.RANGE[kind], state = sample.state }
  s.nextId = s.nextId + 1
  s.traps[#s.traps + 1] = trap
  return trap
end
M.spawnTrap = spawnTrap

-- Effective measuring range for a trap given the car's gear.
function M.measureRange(trap, gear)
  if trap.kind == "laser" and gear.laser_jammer then return M.JAMMED_LASER end
  return trap.range
end

local function overLimit(run, sample)
  local pd = policedata.get(sample.state)
  local limit = sample.limitMs or M.DEFAULT_LIMIT_MS
  local tol = pd.tolerance
  if R(run).aggressivePolice then tol = tol - 3 end
  return geo.mph(sample.speed or 0) - geo.mph(limit) > tol
end

local function startStop(run, emit, trap, sample)
  local s = st(run)
  run.stats.police.caught = run.stats.police.caught + 1
  s.stop = { phase = "signal", left = M.SIGNAL_SECONDS, trap = trap and trap.kind, state = sample.state }
  if sample.night and sample.lightsOff then addHeat(run, sample.state, M.HEAT.lightsOff) end
  s.db[#s.db + 1] = { lat = trap and trap.lat or sample.lat, lon = trap and trap.lon or sample.lon,
    kind = trap and trap.kind, state = sample.state }
  emit({ type = "police_stop", kind = trap and trap.kind,
    message = "Police lights behind you. Pull over (stop) within 30 s, or it's a pursuit." })
end

local function arrest(run, now, emit, sample)
  local s = st(run)
  local r = R(run)
  run.stats.police.arrests = run.stats.police.arrests + 1
  s.pursuit = nil
  s.stop = nil
  emit({ type = "arrested", outcome = r.arrest })
  if r.arrest == "end" then
    local ev = runCore().endRun(run, "arrested", now)
    if ev then emit(ev) end
    return
  end
  runCore().addPenalty(run, "arrest", r.arrestPenalty, now, emit)
  if not r.arrestKeepsHeat then s.heat[sample.state or "?"] = 0 end
end

local function tickStop(run, _, dt, sample, emit)
  local s = st(run)
  local stop = s.stop
  if stop.phase == "signal" then
    stop.left = stop.left - dt
    if (sample.speed or 0) < 1 then
      local r = R(run)
      local pd = policedata.get(stop.state)
      stop.phase = "ticket"
      stop.wait = rules.ticketTime(r, rng.roll(s)) * pd.ticket
      stop.left = stop.wait
      addHeat(run, stop.state, M.HEAT.ticket)
      run.stats.police.tickets = run.stats.police.tickets + 1
      runCore().queueAction(run, { type = "freeze", on = true })
      emit({ type = "ticket", wait = stop.wait, message = string.format(
        "Pulled over. The ticket takes about %d minutes.", math.floor(stop.wait / 60 + 0.5)) })
    elseif stop.left <= 0 then
      s.stop = nil
      s.pursuit = { gap = 250, escapeFor = 0, startState = sample.state, stoppedFor = 0 }
      run.stats.police.pursuits = run.stats.police.pursuits + 1
      addHeat(run, sample.state, M.HEAT.flee)
      emit({ type = "pursuit_started", message = "You didn't stop. Pursuit!" })
    end
  elseif stop.phase == "ticket" then
    stop.left = stop.left - dt
    if stop.left <= 0 then
      s.stop = nil
      runCore().queueAction(run, { type = "freeze", on = false })
      emit({ type = "ticket_done", message = "Ticket done. Drive on." })
    end
  end
end

-- Pursuer speed for a preset: realistic police keep up, aggressive gain,
-- low (Arcade) lose ground.
function M.pursuerSpeed(run, playerSpeed)
  local r = R(run)
  local cap = r.aggressivePolice and 62 or 55
  local v = playerSpeed + (r.aggressivePolice and 6 or 2)
  if r.police == "low" then v = playerSpeed - 3 end
  return math.max(0, math.min(cap, v))
end

local function tickPursuit(run, now, dt, sample, emit)
  local s = st(run)
  local p = s.pursuit
  local speed = sample.speed or 0
  p.gap = math.max(0, p.gap + (speed - M.pursuerSpeed(run, speed)) * dt)
  if speed < 1 then p.stoppedFor = p.stoppedFor + dt else p.stoppedFor = 0 end
  if (p.gap <= 10 and speed < 3) or p.stoppedFor >= 5 then return arrest(run, now, emit, sample) end
  if p.gap >= M.ESCAPE_GAP then p.escapeFor = p.escapeFor + dt else p.escapeFor = 0 end
  if p.escapeFor >= M.ESCAPE_SECONDS then
    s.pursuit = nil
    run.stats.police.escapes = run.stats.police.escapes + 1
    addHeat(run, sample.state, M.HEAT.escape)
    -- BOLO: fled across a state line -> a small bump in the neighbouring state.
    if p.startState and sample.state and p.startState ~= sample.state then
      addHeat(run, sample.state, M.HEAT.bolo)
    elseif sample.state then
      for _, n in ipairs(states.NEIGHBOURS[sample.state] or {}) do
        if (s.heat[n] or 0) > 0 then addHeat(run, n, M.HEAT.bolo / 2) end
      end
    end
    emit({ type = "escaped", message = "You lost them. Heat is up in " .. tostring(sample.state) .. "." })
  end
end

local function nearLockout(s, p)
  for _, l in ipairs(s.lockouts) do
    if l.count >= M.LOCKOUT_LEARN and geo.distance(l, p) < M.LOCKOUT_RADIUS then return true end
  end
  return false
end

local function learnFalse(s, p)
  for _, l in ipairs(s.lockouts) do
    if geo.distance(l, p) < M.LOCKOUT_RADIUS then l.count = l.count + 1 return end
  end
  s.lockouts[#s.lockouts + 1] = { lat = p.lat, lon = p.lon, count = 1 }
end

function M.tick(run, now, dt, sample, emit)
  local s = st(run)
  if not sample.lat then return end
  local gear = M.gear(run)
  -- Heat cools down.
  for k, v in pairs(s.heat) do s.heat[k] = math.max(0, v - M.HEAT_DECAY_PER_HOUR * dt / 3600) end

  -- Roll for new traps every mile driven.
  local odo = run.stats.distance
  if odo >= s.nextRoll then
    s.nextRoll = odo + M.SPAWN_EVERY
    local pd = policedata.get(sample.state)
    local p = pd.traps / 100 * M.densityFactor(run, sample, run.sys.weather and run.sys.weather.factors
      and run.sys.weather.factors.police)
    if rng.roll(s) < p then
      local trap = spawnTrap(run, sample)
      if gear.scanner and rng.roll(s) < 0.6 then
        message(run, "Scanner: a unit is working " .. (trap.kind == "aircraft" and "aircraft speed enforcement"
          or "speed enforcement") .. " ahead.", "scanner")
        emit({ type = "scanner", message = "Scanner: police ahead." })
      end
      if gear.cb_radio and rng.roll(s) < 0.5 then
        trap.cbReportIn = 120
      end
    end
    if gear.cb_radio and rng.roll(s) < 0.02 then message(run, "CB: smokey reported ahead (unconfirmed).", "cb") end
  end

  -- Traps: alerts, measurement, cleanup.
  s.alert = nil
  local keep = {}
  for _, trap in ipairs(s.traps) do
    local d = geo.distance(sample, trap)
    local ahead = math.abs(((geo.bearing(sample, trap) - (sample.heading or 0) + 540) % 360) - 180) < 90
    if trap.cbReportIn then
      trap.cbReportIn = trap.cbReportIn - dt
      if trap.cbReportIn <= 0 then trap.cbReportIn = nil; message(run, "CB: police reported ahead.", "cb") end
    end
    if gear.radar_detector and (trap.kind == "radar_K" or trap.kind == "radar_Ka") and d < trap.range * M.ALERT_FACTOR then
      s.alert = { band = trap.kind == "radar_K" and "K" or "Ka", strength = d < trap.range and "strong" or "weak",
        direction = ahead and "front" or "rear" }
    elseif gear.laser_detector and trap.kind == "laser" and d < trap.range then
      s.alert = { band = "LASER", strength = "strong", direction = ahead and "front" or "rear" }
    elseif gear.aircraft_tracker and trap.kind == "aircraft" and d < trap.range * 2 then
      s.alert = { band = "AIRCRAFT", strength = d < trap.range and "overhead" or "near", direction = "" }
    end
    if not trap.measured and not s.stop and not s.pursuit and d < M.measureRange(trap, gear) then
      trap.measured = true
      run.stats.police.traps = run.stats.police.traps + 1
      if overLimit(run, sample) then
        if trap.kind == "aircraft" then
          -- Timed from the air: a ground unit stops you further on.
          local plate = gear.plate_cover and 0.5 or 1
          if rng.roll(s) < plate then s.pendingAircraft = { left = 2500 + 2000 * rng.roll(s), trap = trap }
          else addHeat(run, sample.state, M.HEAT.plateBump) end
        else
          startStop(run, emit, trap, sample)
        end
      end
    end
    if not (d > M.DROP_BEHIND and not ahead) then keep[#keep + 1] = trap end
  end
  s.traps = keep

  -- Aircraft stop down the road.
  if s.pendingAircraft and not s.stop and not s.pursuit then
    s.pendingAircraft.left = s.pendingAircraft.left - (sample.dist or (sample.speed or 0) * dt)
    if s.pendingAircraft.left <= 0 then
      local trap = s.pendingAircraft.trap
      s.pendingAircraft = nil
      startStop(run, emit, trap, sample)
    end
  end

  -- False alerts (automatic doors, other cars' sensors), muted by GPS lockouts.
  if gear.radar_detector and not s.alert and rng.roll(s) < M.FALSE_ALERT_PER_MIN * dt / 60 then
    if not nearLockout(s, sample) then
      s.alert = { band = "K", strength = "weak", direction = "front", false_ = true }
      learnFalse(s, sample)
    end
  end

  if s.stop then tickStop(run, now, dt, sample, emit)
  elseif s.pursuit then tickPursuit(run, now, dt, sample, emit) end
end

function M.reason(run)
  local s = st(run)
  if s and s.stop and s.stop.phase == "ticket" then return "police" end
  return nil
end

function M.view(run)
  local s = st(run)
  if not s then return nil end
  local stop
  if s.stop then stop = { phase = s.stop.phase, left = s.stop.left } end
  return {
    heat = M.heatOf(run), pursuit = s.pursuit and { gap = s.pursuit.gap } or nil, stop = stop,
    detector = s.alert and { alert = true, band = s.alert.band, strength = s.alert.strength,
      direction = s.alert.direction } or nil,
    messages = s.messages, knownTraps = #s.db,
  }
end

return M
