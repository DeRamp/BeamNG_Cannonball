-- The run clock (GDD section 4). Pure Lua.
--
-- One authority: wall-clock UTC. elapsed = now - startedAt, always. The clock
-- never pauses, and time spent with the game closed counts.
--
-- Integrity: during a session we also count real frame time (a monotonic
-- source). If wall time and frame time drift apart by more than a tolerance,
-- or wall time goes backwards between saves, the run is flagged unverified.
-- A flag never ends the run.

local timeutil = require("cannonball/core/timeutil")

local M = {}

M.DRIFT_TOLERANCE = 120 -- s of allowed wall vs frame-time drift per session
M.CHECK_EVERY = 30      -- s between drift checks

-- state: {startedAt, simStartUtc, flags = {}, lastWall, sessionWall0, sessionMono}
function M.new(startedAt, simStartUtc)
  return {
    startedAt = startedAt,
    simStartUtc = simStartUtc or startedAt,
    flags = {},
    lastWall = startedAt,
    sessionWall0 = startedAt,
    sessionMono = 0,
    sinceCheck = 0,
    sessions = 1,
    awayTotal = 0,
  }
end

function M.elapsed(c, now)
  return math.max(0, now - c.startedAt)
end

-- The run's simulated UTC time: chosen start + real elapsed.
function M.simNow(c, now)
  return c.simStartUtc + M.elapsed(c, now)
end

local function flag(c, kind, detail, now)
  for _, f in ipairs(c.flags) do
    if f.kind == kind and f.detail == detail then return end
  end
  c.flags[#c.flags + 1] = { kind = kind, detail = detail, at = now }
end

function M.isVerified(c)
  return #c.flags == 0
end

-- Call every frame (or at any rate) with the current wall time and the real
-- frame time since the last call. Returns true when a new flag was raised.
function M.tick(c, now, dtReal)
  local before = #c.flags
  if now < c.lastWall - 2 then
    flag(c, "clock_backwards", string.format("wall time went back %d s", c.lastWall - now), now)
  end
  c.sessionMono = c.sessionMono + (dtReal or 0)
  c.sinceCheck = c.sinceCheck + (dtReal or 0)
  if c.sinceCheck >= M.CHECK_EVERY then
    c.sinceCheck = 0
    local wallDelta = now - c.sessionWall0
    local drift = wallDelta - c.sessionMono
    if math.abs(drift) > M.DRIFT_TOLERANCE then
      flag(c, "clock_jump", string.format("system clock moved %+d s during a session", math.floor(drift)), now)
      -- Re-anchor so one jump raises one flag.
      c.sessionWall0 = now
      c.sessionMono = 0
    end
  end
  c.lastWall = math.max(c.lastWall, now)
  return #c.flags > before
end

-- Start a new session (game launched again). Time away counts.
-- Returns the seconds the game was closed.
function M.resume(c, now)
  local away = now - (c.lastWall or now)
  if away < -2 then
    flag(c, "clock_backwards", string.format("wall time is %d s earlier than the last save", -away), now)
    away = 0
  end
  c.sessions = (c.sessions or 1) + 1
  c.awayTotal = (c.awayTotal or 0) + math.max(0, away)
  c.sessionWall0 = now
  c.sessionMono = 0
  c.sinceCheck = 0
  c.lastWall = math.max(c.lastWall or now, now)
  return math.max(0, away)
end

-- Compare with an internet time source (unix seconds). Big gaps flag the run.
function M.checkNetworkTime(c, now, netNow, tolerance)
  tolerance = tolerance or 300
  if netNow and math.abs(netNow - now) > tolerance then
    flag(c, "clock_offset", string.format("PC clock is %+d s off internet time", math.floor(now - netNow)), now)
    return false
  end
  return true
end

-- Build the simulated start (UTC) from a chosen local date, time and offset.
-- Returns nil, why on bad input.
function M.simStartFrom(dateStr, timeStr, utcOffsetHours)
  local y, mo, d = timeutil.parseDate(dateStr)
  if not y then return nil, "bad date (use YYYY-MM-DD)" end
  local h, mi = timeutil.parseTime(timeStr)
  if not h then return nil, "bad time (use HH:MM)" end
  return timeutil.utc(y, mo, d, h, mi) - (utcOffsetHours or 0) * 3600
end

-- In-game local time at a place: hours 0..24 and BeamNG tod value.
function M.localTimeAt(c, now, state, lon)
  local sim = M.simNow(c, now)
  local off, zone = timeutil.offsetFor(state, lon, sim)
  local localT = sim + off * 3600
  local f = timeutil.fields(localT)
  local hours = f.hour + f.min / 60 + f.sec / 3600
  return {
    hours = hours,
    tod = timeutil.todFromLocalHours(hours),
    offset = off,
    zone = zone,
    text = string.format("%02d:%02d", f.hour, f.min),
    date = string.format("%04d-%02d-%02d", f.year, f.month, f.day),
    wday = f.wday,
    month = f.month,
  }
end

return M
