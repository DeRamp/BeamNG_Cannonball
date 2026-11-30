-- Telemetry log with a hash chain (GDD sections 9.6 and 10). Pure Lua,
-- plugged into core/run as the "telemetry" system.
--
-- One row a second: {t, lat, lon, spd, fuel, dmg, heat, st, d}. Rows and the
-- events of the same minute go into a block of 60 rows. Each block carries
-- the hash of the block before it, so changing or dropping a block breaks
-- every hash after it. The game side writes finished blocks to disk
-- (telemetry/<n>.json) and they are never rewritten.
--
-- The header (block 0) holds what the run was: mod version, mod list hash,
-- car fingerprint, challenge id, route id and rules hash.

local json = require("cannonball/core/json")
local sha = require("cannonball/core/sha256")

local M = {}

M.ROW_EVERY = 1     -- s
M.BLOCK_ROWS = 60
M.GENESIS = string.rep("0", 64)

local function st(run) return run.sys.telemetry end

local function round(v, n)
  if type(v) ~= "number" then return v end
  local m = 10 ^ n
  return math.floor(v * m + 0.5) / m
end

function M.hashBlock(b)
  local copy = {}
  for k, v in pairs(b) do if k ~= "hash" then copy[k] = v end end
  return sha.hex(json.encode(copy))
end

function M.header(run)
  return {
    n = 0, kind = "header", prev = M.GENESIS,
    runId = run.id, mod = run.modVersion, modList = run.meta and run.meta.modListHash,
    car = run.car and run.car.fingerprint, carClass = run.car and run.car.class,
    challenge = run.challengeId, route = run.routeId,
    rules = run.rules and require("cannonball/core/rules").hash(run.rules),
    preset = run.rules and run.rules.preset, createdAt = run.createdAt,
  }
end

function M.init(run)
  local h = M.header(run)
  h.hash = M.hashBlock(h)
  run.sys.telemetry = { lastHash = h.hash, n = 0, acc = 0, rows = json.array({}), events = json.array({}),
    ready = { h }, total = 0 }
end

local function closeBlock(s, now)
  s.n = s.n + 1
  local b = { n = s.n, kind = "data", prev = s.lastHash, closedAt = now, rows = s.rows, events = s.events }
  b.hash = M.hashBlock(b)
  s.lastHash = b.hash
  s.ready[#s.ready + 1] = b
  s.rows = json.array({})
  s.events = json.array({})
  return b
end

function M.tick(run, now, dt, sample)
  local s = st(run)
  s.acc = s.acc + dt
  if s.acc < M.ROW_EVERY then return end
  s.acc = 0
  local heat = run.sys.police and run.sys.police.heat and run.state and run.sys.police.heat[run.state]
  s.rows[#s.rows + 1] = {
    t = now, lat = round(sample.lat, 6), lon = round(sample.lon, 6), spd = round(sample.speed, 2),
    fuel = round(sample.fuelL, 2), dmg = round(sample.damage, 0), heat = round(heat, 1), st = sample.state,
    d = round(run.stats.distance, 1),
  }
  s.total = s.total + 1
  if #s.rows >= M.BLOCK_ROWS then closeBlock(s, now) end
end

M.SKIP_EVENTS = { state_changed = false }

function M.onEvent(run, ev)
  local s = st(run)
  if not s then return end
  local copy = {}
  for k, v in pairs(ev) do if type(v) ~= "table" then copy[k] = v end end
  s.events[#s.events + 1] = copy
end

-- Close the open block (at finish, end or quit) so nothing is left unsealed.
function M.flush(run, now)
  local s = st(run)
  if #s.rows > 0 or #s.events > 0 then return closeBlock(s, now) end
  return nil
end

-- Take blocks ready to write.
function M.take(run)
  local s = st(run)
  local out = s.ready
  s.ready = {}
  return out
end

-- Verify a list of blocks in order (header first). Returns ok, problem.
function M.verify(blocks)
  local prev = M.GENESIS
  for i, b in ipairs(blocks) do
    if b.n ~= i - 1 then return false, "block " .. (i - 1) .. " is missing or out of order" end
    if b.prev ~= prev then return false, "block " .. b.n .. " doesn't follow the one before" end
    if M.hashBlock(b) ~= b.hash then return false, "block " .. b.n .. " was changed" end
    prev = b.hash
  end
  return true
end

function M.restore(run)
  -- A crash between closing a block and writing it would lose it; the
  -- snapshot keeps `ready` until the game side confirms the write.
  local s = st(run)
  if s then s.acc = 0 end
end

return M
