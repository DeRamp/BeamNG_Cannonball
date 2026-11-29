-- Co-driver protocol and driver swaps (GDD sections 2.5 and 7.6). Pure Lua.
--
-- Two players in one car over BeamMP: the driver's client owns and simulates
-- the car and the run; the co-driver spectates it. Messages go through our
-- small BeamMP server plugin (server/beammp/Cannonball), which relays them
-- between the members of the same run.
--
-- Message: { v = 1, kind, run, from, seq, data }
--   join    co-driver -> driver: wants to ride along (data.name)
--   welcome driver -> co-driver: accepted, roles (data.driver, data.codriver)
--   state   driver -> co-driver: the HUD view, about once a second
--   tool    co-driver -> driver: run a co-driver tool (data.tool, data.args)
--   swap    either: a driver swap step (data.step)
--   car     driver -> co-driver: the car's full state for a swap handover
--   leave   either: leaving the run

local json = require("cannonball/core/json")

local M = {}

M.VERSION = 1
M.MAX_BYTES = 60000
M.KINDS = { join = true, welcome = true, state = true, tool = true, swap = true, car = true, leave = true,
  runpart = true }
M.CHUNK = 40000 -- bytes of run snapshot per runpart message
-- Tools a co-driver may ask the driver's client to run (GDD 7.3: both players
-- can use every tool).
M.TOOLS = {
  refuel = true, stopRefuel = true, repair = true, setGps = true, nextLeg = true, lights = true,
  marker = true, spotter = true, reportGlitch = true,
}

function M.encode(kind, run, from, seq, data)
  local text = json.encode({ v = M.VERSION, kind = kind, run = run, from = from, seq = seq, data = data or {} })
  if #text > M.MAX_BYTES then return nil, "message too big" end
  return text
end

-- Returns a message table or nil, why.
function M.decode(text)
  if type(text) ~= "string" or #text > M.MAX_BYTES then return nil, "bad size" end
  local m = json.tryDecode(text)
  if type(m) ~= "table" then return nil, "not json" end
  if m.v ~= M.VERSION then return nil, "protocol version " .. tostring(m.v) end
  if not M.KINDS[m.kind] then return nil, "unknown kind " .. tostring(m.kind) end
  if type(m.from) ~= "string" or m.from == "" then return nil, "no sender" end
  if type(m.data) ~= "table" then m.data = {} end
  if m.kind == "tool" and not M.TOOLS[m.data.tool] then return nil, "unknown tool " .. tostring(m.data.tool) end
  return m
end

-- Session: roles and the swap state machine ----------------------------------------

function M.newSession(me, role, runId)
  return {
    me = me, role = role, run = runId, partner = nil, seq = 0, lastSeen = {},
    swap = nil,        -- {step, by, left, minSeconds}
    driverTime = {},   -- name -> s driving
    connected = false,
  }
end

function M.nextSeq(s) s.seq = s.seq + 1 return s.seq end

-- Drop repeated or old messages from the same sender.
function M.accept(s, m)
  local last = s.lastSeen[m.from] or 0
  if (m.seq or 0) <= last then return false end
  s.lastSeen[m.from] = m.seq
  if m.run and s.run and m.run ~= s.run and m.kind ~= "join" then return false end
  return true
end

function M.driverName(s)
  if s.role == "driver" then return s.me end
  return s.partner
end

-- Count driving time for whoever drives.
function M.tick(s, dt, speed)
  local d = M.driverName(s)
  if d and (speed or 0) > 1 then s.driverTime[d] = (s.driverTime[d] or 0) + dt end
  local w = s.swap
  if w and w.step == "stopping" then
    if (speed or 0) < 0.5 then
      w.stoppedFor = (w.stoppedFor or 0) + dt
      w.left = math.max(0, w.minSeconds - w.stoppedFor)
      if w.left <= 0 then w.step = "ready" return "ready" end
    else
      -- Moving again resets the swap wait: you have to stop to swap.
      w.stoppedFor = 0
      w.left = w.minSeconds
    end
  end
  return nil
end

-- Either player asks for a swap.
function M.requestSwap(s, by, minSeconds)
  if not s.partner then return false, "no co-driver" end
  if s.swap then return false, "a swap is already under way" end
  s.swap = { step = "asked", by = by, minSeconds = minSeconds or 60, left = minSeconds or 60 }
  return true
end

-- The other player accepts: the wait starts once the car stands still.
function M.acceptSwap(s, by)
  local w = s.swap
  if not w or w.step ~= "asked" then return false, "nothing to accept" end
  if w.by == by then return false, "the other player has to accept" end
  w.step = "stopping"
  w.stoppedFor = 0
  return true
end

function M.cancelSwap(s) s.swap = nil end

-- After "ready": the driver hands over. Roles flip on both sides.
function M.completeSwap(s)
  local w = s.swap
  if not w or w.step ~= "ready" then return false, "swap not ready" end
  s.role = (s.role == "driver") and "codriver" or "driver"
  s.swap = nil
  return true
end

-- The car's state for a handover (built by the driver's client).
function M.carState(t)
  return {
    lat = t.lat, lon = t.lon, heading = t.heading, fuelL = t.fuelL, damage = t.damage, config = t.config,
    powertrain = t.powertrain, model = t.model,
  }
end

-- Split a run snapshot (JSON text) into runpart payloads, and join them back.
function M.chunks(text)
  local out = {}
  local n = math.max(1, math.ceil(#text / M.CHUNK))
  for i = 1, n do out[i] = { i = i, n = n, text = text:sub((i - 1) * M.CHUNK + 1, i * M.CHUNK) } end
  return out
end

-- Feed parts into `buf` (a table); returns the whole text once every part is in.
function M.assemble(buf, part)
  buf.n = part.n
  buf[part.i] = part.text
  for i = 1, buf.n do if not buf[i] then return nil end end
  local t = {}
  for i = 1, buf.n do t[i] = buf[i] end
  return table.concat(t)
end

-- Partner went quiet for this long: treat as disconnected (GDD 7.6).
M.TIMEOUT = 20

function M.partnerLost(s, now)
  if not s.partner or not s.partnerSeenAt then return false end
  return now - s.partnerSeenAt > M.TIMEOUT
end

-- What happens when the partner disconnects.
function M.onPartnerLost(s)
  local was = s.partner
  s.partner = nil
  s.swap = nil
  if s.role == "driver" then
    return { solo = true, text = tostring(was) .. " disconnected. The run goes on solo." }
  end
  return { parked = true, text = "The driver disconnected. The car stays parked until they're back or you take over." }
end

return M
