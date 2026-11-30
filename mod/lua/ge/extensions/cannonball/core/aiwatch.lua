-- AI traffic watchdog (GDD section 7.1). Pure Lua.
--
-- BeamNG's traffic on BeamNG.Earth roads misbehaves in ways that wreck a
-- cross-country run: cars appear and vanish right next to you, U-turn on a
-- divided highway, or dart off the highway onto short dead-end stubs. This
-- module watches every traffic car a few times a second, spots those moments,
-- counts them (so a test can measure them), and asks the game side to recycle
-- the offender: move it far away, out of sight, where BeamNG respawns it.
--
-- Car samples: { id, x, y, z, vx, vy, road = { major = bool, stub = bool } }
-- (game metres; road is optional, from the navgraph). Player: { x, y, z, vx, vy }.

local M = {}

M.DEFAULTS = {
  minSpawnDist = 200,  -- m; a car appearing closer than this popped in
  jump = 40,           -- m between samples beyond what its speed explains = respawned
  uturnAngle = 150,    -- deg of heading change...
  uturnWindow = 20,    -- ...within this many seconds
  fastSpeed = 17,      -- m/s (~38 mph): a car this fast was on a highway
  movingSpeed = 3,     -- m/s; below this the heading means nothing
  hideDist = 150,      -- m; recycle an offender once it is this far from the player
  maxHold = 30,        -- s; recycle anyway after this long
}

local function opt(o, k) if o and o[k] ~= nil then return o[k] end return M.DEFAULTS[k] end

function M.new()
  return { cars = {}, pending = {}, started = false, t = 0,
    counts = { popin = 0, popout = 0, uturn = 0, exit = 0, recycled = 0 }, log = {} }
end

local function dist(a, b)
  local dx, dy, dz = a.x - b.x, a.y - b.y, (a.z or 0) - (b.z or 0)
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function speed(c) return math.sqrt((c.vx or 0) ^ 2 + (c.vy or 0) ^ 2) end

-- Compass-style heading in degrees from a velocity (0 = +y).
local function heading(c) return math.deg(math.atan2(c.vx or 0, c.vy or 0)) % 360 end

local function angleDiff(a, b)
  local d = math.abs(a - b) % 360
  return d > 180 and 360 - d or d
end
M.angleDiff = angleDiff

local function note(st, kind, id, t, extra)
  st.counts[kind] = st.counts[kind] + 1
  local e = { kind = kind, id = id, t = t }
  for k, v in pairs(extra or {}) do e[k] = v end
  st.log[#st.log + 1] = e
  if #st.log > 50 then table.remove(st.log, 1) end
  return e
end

local function flag(st, id, why, t)
  if not st.pending[id] then st.pending[id] = { why = why, since = t } end
end

-- Feed one sample of every traffic car. Returns a list of actions:
-- { type = "recycle", id, why }. Events are counted in st.counts.
function M.observe(st, t, player, cars, o)
  local dt = st.started and (t - st.t) or 0
  st.t = t
  local seen = {}
  for _, c in ipairs(cars) do
    seen[c.id] = true
    local prev = st.cars[c.id]
    local d = dist(c, player)
    local v = speed(c)
    local respawned
    if not prev then
      respawned = st.started
    else
      local moved = dist(c, prev.last)
      local allowed = opt(o, "jump") + math.max(v, prev.speed or 0) * math.max(dt, 0.1) * 2
      respawned = moved > allowed
    end
    if respawned then
      if d < opt(o, "minSpawnDist") then
        note(st, "popin", c.id, t, { dist = d })
        flag(st, c.id, "popin", t)
      end
      prev = nil -- a new car as far as history goes
    end
    local rec = prev or { hist = {}, maxSpeed = 0 }
    rec.last = { x = c.x, y = c.y, z = c.z }
    rec.speed = v
    rec.dist = d
    -- Heading history while moving, over the U-turn window.
    if v >= opt(o, "movingSpeed") then
      rec.hist[#rec.hist + 1] = { t = t, h = heading(c), v = v }
    end
    while rec.hist[1] and t - rec.hist[1].t > opt(o, "uturnWindow") do table.remove(rec.hist, 1) end
    local fast = false
    for _, h in ipairs(rec.hist) do if h.v >= opt(o, "fastSpeed") then fast = true break end end
    if fast and #rec.hist >= 2 and not rec.uturned then
      local now = rec.hist[#rec.hist].h
      for _, h in ipairs(rec.hist) do
        if angleDiff(h.h, now) >= opt(o, "uturnAngle") then
          rec.uturned = true
          note(st, "uturn", c.id, t, { dist = d })
          flag(st, c.id, "uturn", t)
          break
        end
      end
    end
    -- Off the highway onto a short dead-end stub.
    if c.road and rec.road and rec.road.major and c.road.stub and not c.road.major and not rec.exited then
      rec.exited = true
      note(st, "exit", c.id, t, { dist = d })
      flag(st, c.id, "exit", t)
    end
    rec.road = c.road or rec.road
    st.cars[c.id] = rec
  end
  -- Cars that vanished: close to the player means they popped out.
  for id, rec in pairs(st.cars) do
    if not seen[id] then
      if rec.dist and rec.dist < opt(o, "minSpawnDist") then note(st, "popout", id, t, { dist = rec.dist }) end
      st.cars[id] = nil
      st.pending[id] = nil
    end
  end
  -- Recycle offenders once they are out of the player's way (or held too long).
  local actions = {}
  for id, p in pairs(st.pending) do
    local rec = st.cars[id]
    if rec and (rec.dist >= opt(o, "hideDist") or t - p.since >= opt(o, "maxHold")) then
      actions[#actions + 1] = { type = "recycle", id = id, why = p.why }
      st.pending[id] = nil
      st.counts.recycled = st.counts.recycled + 1
      -- Its next sample will be far away: that is our doing, not a pop-in.
      st.cars[id] = nil
      st.expect = st.expect or {}
      st.expect[id] = true
    end
  end
  table.sort(actions, function(a, b) return tostring(a.id) < tostring(b.id) end)
  st.started = true
  return actions
end

-- Recycled cars come back somewhere else; don't count that as a pop-in. Call
-- before observe with the ids the game side moved.
function M.forgive(st, cars)
  if not st.expect then return end
  for _, c in ipairs(cars) do
    if st.expect[c.id] then
      st.expect[c.id] = nil
      st.cars[c.id] = { hist = {}, maxSpeed = 0, last = { x = c.x, y = c.y, z = c.z }, speed = 0 }
    end
  end
end

-- Per-hour rates for the HUD and the test procedure.
function M.summary(st, hours)
  local h = math.max(hours or 0, 1 / 60)
  local out = {}
  for k, v in pairs(st.counts) do out[k] = v; out[k .. "PerHour"] = v / h end
  return out
end

return M
