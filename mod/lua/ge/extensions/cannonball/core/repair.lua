-- Crashes, timed repair and totaled cars (GDD section 7.4). Pure Lua,
-- plugged into core/run as the "repair" system.
--
-- Sample fields: damage (BeamNG damage units, grows as the car is hurt),
-- engineDead (true when the engine can't run), speed.
-- A crash is a jump in damage. A repair is asked for by the player while
-- stopped; the car stays frozen for the wait, then the game repairs it and
-- puts back fuel and (on Standard and Iron Man) the engine's wear and damage.

local rules = require("cannonball/core/rules")

local M = {}

M.CRASH_DAMAGE = 400       -- damage jump in one tick that counts as a crash
M.STOP_SPEED = 1.0         -- m/s

local function st(run) return run.sys.repair end
local function runCore() return require("cannonball/core/run") end
local function R(run) return run.rules or rules.resolve("standard") end

function M.init(run)
  run.sys.repair = { active = nil, lastDamage = 0, crashes = 0, repairs = 0, repairTime = 0, damageRepaired = 0 }
end

-- What a repair request would do now: {kind = "repair"|"respawn"|"tow"|"end", wait, penalty}.
function M.plan(run, sample)
  local r = R(run)
  local damage = math.max(0, (sample.damage or 0))
  if sample.engineDead then
    if r.totaled == "end" then return { kind = "end", wait = 0, penalty = 0, damage = damage } end
    if r.totaled == "respawn" then return { kind = "respawn", wait = 10, penalty = r.totaledPenalty, damage = damage } end
    return { kind = "tow", wait = 30, penalty = r.totaledPenalty, damage = damage }
  end
  return { kind = "repair", wait = rules.repairWait(r, damage), penalty = r.crashPenalty or 0, damage = damage }
end

function M.request(run, now, sample, emit)
  local s = st(run)
  emit = emit or function() end
  if s.active then return false, "already repairing" end
  if (sample.speed or 0) > M.STOP_SPEED then return false, "stop the car first" end
  local p = M.plan(run, sample)
  if p.kind == "end" then
    emit({ type = "totaled", outcome = "end" })
    local ev = runCore().endRun(run, "totaled", now)
    if ev then emit(ev) end
    return true, p
  end
  if p.kind == "repair" and p.damage < 1 and not sample.engineDead then return false, "nothing to repair" end
  s.active = { kind = p.kind, wait = p.wait, left = p.wait, penalty = p.penalty, damage = p.damage, startedAt = now }
  runCore().queueAction(run, { type = "freeze", on = true })
  emit({ type = "repair_started", kind = p.kind, wait = p.wait, damage = p.damage })
  return true, p
end

function M.tick(run, now, dt, sample, emit)
  local s = st(run)
  local damage = sample.damage
  if damage then
    local jump = damage - (s.lastDamage or 0)
    if jump >= M.CRASH_DAMAGE and not s.active then
      s.crashes = s.crashes + 1
      run.stats.crashes = s.crashes
      emit({ type = "crash", damage = jump, speedBefore = s.lastSpeed, lat = sample.lat, lon = sample.lon,
        state = sample.state })
    end
    if jump > 0 then run.stats.damage = (run.stats.damage or 0) + jump end
    s.lastDamage = damage
  end
  s.lastSpeed = sample.speed
  local a = s.active
  if not a then return end
  a.left = math.max(0, a.left - dt)
  if a.left > 0 then return end
  -- Done.
  local r = R(run)
  local fuel = run.sys.fuel and run.sys.fuel.litres
  runCore().queueAction(run, {
    type = "repair",
    keepEngine = a.kind == "repair" and r.engineCarryover or false,
    fuelL = fuel, -- always put the fuel back (GDD 7.5)
  })
  runCore().queueAction(run, { type = "freeze", on = false })
  if a.penalty and a.penalty > 0 then runCore().addPenalty(run, a.kind == "repair" and "crash" or a.kind, a.penalty, now, emit) end
  s.repairs = s.repairs + 1
  s.repairTime = s.repairTime + a.wait
  s.damageRepaired = s.damageRepaired + (a.damage or 0)
  s.lastDamage = 0
  run.stats.stopCount.repair = (run.stats.stopCount.repair or 0) + 1
  s.active = nil
  emit({ type = "repair_done", kind = a.kind, wait = a.wait })
end

-- A repair in progress keeps the car "stopped for repair" in the stats.
function M.reason(run)
  return st(run) and st(run).active and "repair" or nil
end

function M.view(run)
  local a = st(run) and st(run).active
  if not a then return nil end
  return { kind = a.kind, left = a.left, wait = a.wait }
end

return M
