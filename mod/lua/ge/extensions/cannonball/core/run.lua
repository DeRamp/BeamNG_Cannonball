-- The run: state machine plus the glue between the pure systems. Pure Lua.
--
-- Status: "staged"   settings locked, waiting at the start zone
--         "running"  the clock has started (the car left the start zone)
--         "finished" finish zone reached with every requirement done
--         "ended"    the run is over without finishing (Iron Man rules, abandon)
--
-- Time: run time = wall elapsed since the start + penalty time (tows, arrests).
-- Nothing pauses it. The game side calls tick() a few times a second with a
-- position sample; tick() returns events for the HUD and the logs.
--
-- Other systems (fuel, repair, police, telemetry ...) plug in with
-- M.registerSystem(name, sys). A system may have:
--   sys.init(run, opts)                    when a run is created
--   sys.tick(run, now, dt, sample, emit)    every tick while running
--   sys.restore(run)                        after a run is loaded from a save
--   sys.onEvent(run, ev)                    every event raised in a tick
-- and keeps its own state in run.sys[name].
--
-- Systems ask the game to do things (set fuel, repair, teleport) by queueing
-- actions with M.queueAction(run, action); the game side drains run.actions.

local clock = require("cannonball/core/clock")
local challenge = require("cannonball/core/challenge")
local route = require("cannonball/core/route")
local stats = require("cannonball/core/stats")
local sha = require("cannonball/core/sha256")

local M = {}

M.SAVE_VERSION = 1

local systems, order = {}, {}
local trackers = setmetatable({}, { __mode = "k" }) -- run -> route tracker (not saved)

function M.registerSystem(name, sys)
  if not systems[name] then order[#order + 1] = name end
  systems[name] = sys
end

function M.system(name) return systems[name] end

function M.systemNames()
  local out = {}
  for i, n in ipairs(order) do out[i] = n end
  return out
end

-- Create a run from a route. opts: now (unix s), simStartUtc, preset, rules,
-- car = {fingerprint, class}, modVersion, modListHash, players.
function M.create(r, opts)
  opts = opts or {}
  local ok, errs = route.validate(r)
  if not ok then return nil, table.concat(errs, "; ") end
  local now = opts.now or os.time()
  local run = {
    v = M.SAVE_VERSION,
    id = opts.id or sha.short(string.format("run:%s:%d:%s", route.id(r), now, tostring(opts.salt or "")), 12),
    status = "staged",
    createdAt = now,
    route = r,
    challengeId = challenge.id(r.challenge),
    routeId = route.id(r),
    simStartUtc = opts.simStartUtc or now,
    clock = nil,
    progress = challenge.newProgress(r.challenge),
    stats = stats.new(),
    penalties = {},       -- {reason, seconds, at}
    penaltyTotal = 0,
    log = {},             -- recent events, newest last (capped)
    lastSampleAt = nil,
    pos = nil,
    state = nil,          -- current US state code
    modVersion = opts.modVersion,
    rules = opts.rules,
    actions = {},
    car = opts.car,
    meta = opts.meta or {},
    sys = {},
  }
  for _, name in ipairs(order) do
    local s = systems[name]
    run.sys[name] = {}
    if s.init then s.init(run, opts) end
  end
  return run
end

M.LOG_CAP = 200

local function pushLog(run, ev)
  run.log[#run.log + 1] = ev
  if #run.log > M.LOG_CAP then table.remove(run.log, 1) end
end

-- Seconds on the run clock (0 before the start).
function M.elapsed(run, now)
  if not run.clock then return 0 end
  if run.finalTime then return run.finalTime end
  return clock.elapsed(run.clock, now) + run.penaltyTotal
end

function M.isActive(run)
  return run.status == "staged" or run.status == "running"
end

-- Add penalty time (it is added to the clock, it never removes time).
function M.addPenalty(run, reason, seconds, now, emit)
  seconds = math.max(0, seconds or 0)
  run.penalties[#run.penalties + 1] = { reason = reason, seconds = seconds, at = now }
  run.penaltyTotal = run.penaltyTotal + seconds
  run.stats.penalties = run.penaltyTotal
  local ev = { type = "penalty", reason = reason, seconds = seconds, t = now }
  if emit then emit(ev) else pushLog(run, ev) end
  return ev
end

function M.queueAction(run, action)
  run.actions = run.actions or {}
  run.actions[#run.actions + 1] = action
end

-- Take the queued actions (the game side applies them).
function M.takeActions(run)
  local a = run.actions or {}
  run.actions = {}
  return a
end

function M.endRun(run, why, now)
  if not M.isActive(run) then return nil end
  run.status = "ended"
  run.endReason = why
  run.endedAt = now
  run.finalTime = run.clock and (clock.elapsed(run.clock, now) + run.penaltyTotal) or 0
  local ev = { type = "run_ended", reason = why, t = now }
  pushLog(run, ev)
  return ev
end

local function startClock(run, now, emit)
  run.clock = clock.new(now, run.simStartUtc)
  run.status = "running"
  run.startedAt = now
  emit({ type = "started", t = now })
end

-- One tick. sample: {lat, lon, speed (m/s), state (code), reason, ...extra
-- fields systems read}. Returns the events raised during this tick.
function M.tick(run, now, dtReal, sample)
  local events = {}
  local function emit(ev)
    ev.t = ev.t or now
    events[#events + 1] = ev
    pushLog(run, ev)
    for _, name in ipairs(order) do
      local s = systems[name]
      if s.onEvent then s.onEvent(run, ev) end
    end
  end
  if not M.isActive(run) then return events end
  sample = sample or {}
  if sample.lat then run.pos = { lat = sample.lat, lon = sample.lon } end
  if sample.state then
    if run.state and run.state ~= sample.state then
      emit({ type = "state_changed", from = run.state, to = sample.state })
    end
    run.state = sample.state
  end

  if run.clock then
    if clock.tick(run.clock, now, dtReal) then
      local f = run.clock.flags[#run.clock.flags]
      emit({ type = "clock_flag", kind = f.kind, detail = f.detail })
    end
  end

  -- Challenge progress (starts the clock on leaving the start zone).
  if sample.lat then
    local s = { lat = sample.lat, lon = sample.lon, state = sample.state, t = now }
    for _, ev in ipairs(challenge.update(run.route.challenge, run.progress, s)) do
      if ev.type == "left_start" then startClock(run, now, emit) else emit(ev) end
    end
  end

  -- Where the car is along the plan, and corridor warnings (GDD 8.3).
  local t = sample.lat and M.tracker(run)
  if t then
    local tr = route.track(t, sample)
    run.where = { along = tr.along, left = tr.left, off = tr.off, offCorridor = t.offCorridor }
    if tr.change == "left" then emit({ type = "left_corridor", off = tr.off })
    elseif tr.change == "rejoined" then emit({ type = "rejoined_corridor" }) end
  end

  if run.status == "running" then
    local dt = run.lastSampleAt and (now - run.lastSampleAt) or 0
    -- Prefer the real frame time inside a session; wall delta covers gaps.
    if dtReal and dtReal > 0 and dtReal < stats.MAX_SAMPLE_GAP then dt = dtReal end
    stats.sample(run.stats, { dt = dt, speed = sample.speed, dist = sample.dist, reason = sample.reason })
    for _, name in ipairs(order) do
      local s = systems[name]
      if s.tick and M.isActive(run) then s.tick(run, now, dt, sample, emit) end
    end
    if run.progress.finished and run.status == "running" then
      run.status = "finished"
      run.finishedAt = now
      run.finalTime = clock.elapsed(run.clock, now) + run.penaltyTotal
      emit({ type = "run_finished", time = run.finalTime })
    end
  end
  run.lastSampleAt = now
  return events
end

-- The route tracker for a run's planned geometry (built on first use).
function M.tracker(run)
  local g = run.route.geometry
  if not g or #g < 2 then return nil end
  local t = trackers[run]
  if not t or t.geometry ~= g then
    t = route.newTracker(g, run.route.settings and run.route.settings.corridor)
    trackers[run] = t
  end
  return t
end

-- Set or replace the planned geometry (from beamngEarth_api.gpsRoute()).
function M.setGeometry(run, points)
  run.route.geometry = points
  trackers[run] = nil
end

-- Resume after the game was closed. Returns seconds away.
function M.resume(run, now)
  local away = 0
  if run.clock then away = clock.resume(run.clock, now) end
  run.lastSampleAt = now
  for _, name in ipairs(order) do
    local s = systems[name]
    run.sys[name] = run.sys[name] or {}
    if s.restore then s.restore(run, now) end
  end
  pushLog(run, { type = "resumed", away = away, t = now })
  return away
end

function M.verified(run)
  return not run.clock or clock.isVerified(run.clock)
end

-- A compact view for the HUD. `left` is metres to go along the planned route
-- (nil before it is known).
function M.view(run, now, left)
  if left == nil and run.where then left = run.where.left end
  local el = M.elapsed(run, now)
  local fallback = run.route.settings and run.route.settings.avgMph or 85
  local pace = stats.pace(run.stats, el, left, fallback)
  return {
    id = run.id, status = run.status, name = run.route.name,
    elapsed = el, penalties = run.penaltyTotal,
    distance = run.stats.distance, left = left,
    averageMph = pace.averageMph, projectedTotal = pace.projectedTotal, eta = pace.eta,
    paceEstimate = pace.estimate,
    state = run.state, verified = M.verified(run),
    remaining = challenge.remaining(run.route.challenge, run.progress),
    endReason = run.endReason,
    offCorridor = run.where and run.where.offCorridor or false,
    debug = run.meta and run.meta.debugUsed or false,
  }
end

return M
