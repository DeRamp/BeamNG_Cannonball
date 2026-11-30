-- Run validation on export or submission (GDD section 10). Pure Lua.
--
-- Checks a run file's telemetry: the hash chain, impossible speeds and jumps,
-- fuel use against distance, clock flags, and that the start, every required
-- checkpoint and area, and the finish were really reached. A run that fails
-- a check isn't deleted; the report says why it can't be ranked.

local telemetry = require("cannonball/core/telemetry")
local challenge = require("cannonball/core/challenge")
local geo = require("cannonball/core/geo")

local M = {}

M.MAX_SPEED = 120          -- m/s (~270 mph)
M.JUMP_SLACK = 250         -- m allowed beyond speed x time between rows
M.MPG = { 3, 80 }          -- plausible fuel economy

function M.check(file)
  local problems, notes = {}, {}
  local function bad(code, text) problems[#problems + 1] = { code = code, text = text } end
  local blocks = file.blocks or {}
  local ok, why = telemetry.verify(blocks)
  if not ok then bad("chain", "Telemetry hash chain broken: " .. why) end

  -- Moves the game made on purpose (tows, prep) are allowed to jump.
  local allowedJumps = {}
  for _, b in ipairs(blocks) do
    for _, ev in ipairs(b.events or {}) do
      if ev.type == "out_of_fuel" or ev.type == "repair_done" or ev.type == "resumed" then
        allowedJumps[#allowedJumps + 1] = ev.t
      end
    end
  end
  local function jumpAllowed(t0, t1)
    for _, t in ipairs(allowedJumps) do if t >= t0 - 5 and t <= t1 + 5 then return true end end
    return false
  end

  local rows = {}
  for _, b in ipairs(blocks) do for _, r in ipairs(b.rows or {}) do rows[#rows + 1] = r end end
  local fast, jumps = 0, 0
  for i, r in ipairs(rows) do
    if (r.spd or 0) > M.MAX_SPEED then fast = fast + 1 end
    local p = rows[i - 1]
    if p and r.lat and p.lat then
      local dt = math.max(1, r.t - p.t)
      local d = geo.distance(p, r)
      if d > math.max(r.spd or 0, p.spd or 0) * dt * 1.5 + M.JUMP_SLACK and dt < 600 and not jumpAllowed(p.t, r.t) then
        jumps = jumps + 1
      end
    end
  end
  if fast > 0 then bad("speed", fast .. " samples faster than " .. math.floor(geo.mph(M.MAX_SPEED)) .. " mph") end
  if jumps > 0 then bad("jump", jumps .. " position jumps the car couldn't have driven") end

  local s = file.summary or {}
  if s.fuelUsedL and s.fuelUsedL > 0 and s.miles and s.miles > 50 then
    local mpg = s.miles / (s.fuelUsedL / 3.785411784)
    if mpg < M.MPG[1] or mpg > M.MPG[2] then bad("fuel", string.format("fuel economy %.1f mpg isn't plausible", mpg)) end
  end
  if s.clockFlags and #s.clockFlags > 0 then bad("clock", "clock checks flagged the run") end
  if s.violations and #s.violations > 0 then notes[#notes + 1] = #s.violations .. " lockout flags" end

  -- Replay the challenge on the telemetry.
  if file.challenge then
    local prog = challenge.newProgress(file.challenge)
    local finished = false
    for _, r in ipairs(rows) do
      if r.lat then
        for _, ev in ipairs(challenge.update(file.challenge, prog, { lat = r.lat, lon = r.lon, state = r.st, t = r.t })) do
          if ev.type == "finished" then finished = true end
        end
      end
    end
    if s.status == "finished" and not finished then
      local rem = challenge.remaining(file.challenge, prog)
      bad("challenge", string.format("telemetry doesn't show the whole challenge (%d checkpoints, %d areas missing%s)",
        #rem.checkpoints, #rem.areas, prog.leftStart and "" or ", never left the start"))
    end
  end
  return { ok = #problems == 0, problems = problems, notes = notes, rows = #rows }
end

return M
