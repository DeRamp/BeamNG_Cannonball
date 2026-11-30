-- cannonball_roadfix: lays smoothing plates on the road (GDD section 6.3).
-- Loaded as the GE extension `cannonball_roadfix`.
--
-- A fix is a list of thin boxes with collision (core/surface.lua plans them)
-- that sit on top of the road over a bad stretch: the sharp "-_-" dips under
-- overpasses, lips, humps and holes. The car, and AI traffic, drive on the
-- plates instead of the broken surface. Plates are placed only near the car,
-- removed when it is far away, and put back after Earth moves the game origin.
--
-- Fix sources: "route" (route prep), "shared" (shipped with the mod),
-- "debug" (the debug app's "fix bumps here"). The game parts go through M.env.

local geo = require("cannonball/core/geo")
local surface = require("cannonball/core/surface")
local patches = require("cannonball/core/patches")

local M = {}

M.SHAPE = "/art/shapes/cannonball/plate.dae"
M.SPAWN_M = 1500     -- place a fix's plates when the car is this close
M.DESPAWN_M = 2500   -- and remove them past this
M.CHECK_EVERY = 1.0  -- s

local function g(name) return rawget(_G, name) end

-- Game side ---------------------------------------------------------------------------------

local function gameCreate(name, b, q)
  local create, vec3 = g("createObject"), g("vec3")
  if type(create) ~= "function" or type(vec3) ~= "function" then return nil end
  local o = create("TSStatic")
  if not o then return nil end
  o:setField("shapeName", 0, M.SHAPE)
  o:setField("collisionType", 0, "Visible Mesh")
  o:setField("decalType", 0, "Visible Mesh")
  o.canSave = false
  o:setPosRot(b.x, b.y, b.z, q[1], q[2], q[3], q[4])
  o:setScale(vec3(b.sx, b.sy, b.sz))
  o:registerObject(name)
  local st = g("scenetree")
  local group = st and (st.MissionGroup or (st.findObject and st.findObject("MissionGroup")))
  if group and group.addObject then group:addObject(o) end
  return o
end

local function gameDelete(o)
  if o and o.delete then o:delete() end
end

-- Vehicles collide with a baked copy of the static world; it has to be
-- rebuilt after statics are added or removed.
local function gameReloadCollision()
  local be = g("be")
  if be and be.reloadStaticCollision then be:reloadStaticCollision(true) end
end

M.env = {
  earth = function() return require("cannonball/earth") end,
  create = gameCreate,
  delete = gameDelete,
  reloadCollision = gameReloadCollision,
  log = function(t) local l = g("log") if l then l("I", "cannonball", t) end end,
  options = function()
    local m = g("cannonball_main")
    return { enabled = not (m and m.settings and m.settings.roadFixes == false) }
  end,
}

-- State ---------------------------------------------------------------------------------------

local S = { sources = {}, live = {}, acc = 0, rebasing = false, placed = 0, failed = 0 }
M._S = S

function M.setFixes(source, list)
  S.sources[source] = list or {}
  -- Drop live plates for fixes that are gone; the next update places new ones.
  local keep = {}
  for _, fixes in pairs(S.sources) do for _, f in ipairs(fixes) do keep[f.id] = true end end
  local changed = false
  for id in pairs(S.live) do
    if not keep[id] then M.remove(id); changed = true end
  end
  if changed then pcall(M.env.reloadCollision) end
  S.acc = M.CHECK_EVERY -- check soon
end

function M.allFixes()
  local out = {}
  for _, src in ipairs({ "shared", "route", "debug" }) do
    for _, f in ipairs(S.sources[src] or {}) do out[#out + 1] = f end
  end
  return out
end

local function centre(f)
  local b = f.bbox
  return { lat = (b.minLat + b.maxLat) / 2, lon = (b.minLon + b.maxLon) / 2 }
end

-- Game position of one plate end: Earth's x/y, and z from the stored height
-- above Earth's zero (so it survives origin moves).
local function toGame(earth, lat, lon, alt)
  local x, y, z0 = earth.toGame(lat, lon, 0)
  if not x then return nil end
  return x, y, (z0 or 0) + alt
end

function M.place(f)
  if S.live[f.id] then return true end
  local earth = M.env.earth()
  local objs = {}
  for i, pl in ipairs(f.params.plates or {}) do
    local x0, y0, z0 = toGame(earth, pl.lat0, pl.lon0, pl.z0)
    local x1, y1, z1 = toGame(earth, pl.lat1, pl.lon1, pl.z1)
    if x0 and x1 then
      local b = surface.box(x0, y0, x1, y1, { z0 = z0, z1 = z1, width = pl.width, thickness = pl.thickness })
      if b then
        local q = { surface.quat(b.yaw, b.pitch) }
        local ok, o = pcall(M.env.create, string.format("cannonball_plate_%s_%d", f.id, i), b, q)
        if ok and o then objs[#objs + 1] = o else S.failed = S.failed + 1 end
      end
    end
  end
  S.live[f.id] = objs
  S.placed = S.placed + #objs
  return #objs > 0
end

function M.remove(id)
  for _, o in ipairs(S.live[id] or {}) do pcall(M.env.delete, o) end
  S.live[id] = nil
end

function M.removeAll()
  local any = next(S.live) ~= nil
  for id in pairs(S.live) do M.remove(id) end
  return any
end

function M.update()
  local earth = M.env.earth()
  local opts = M.env.options() or {}
  if opts.enabled == false then
    if M.removeAll() then pcall(M.env.reloadCollision) end
    return
  end
  -- While Earth moves the game origin, game positions are stale: take the
  -- plates away and put them back once it's done.
  if earth.rebasing() then
    if not S.rebasing then S.rebasing = true; if M.removeAll() then pcall(M.env.reloadCollision) end end
    return
  end
  S.rebasing = false
  local pose = earth.pose()
  if not pose or not pose.lat then return end
  local changed = false
  local fixes = M.allFixes()
  for _, f in ipairs(fixes) do
    local d = geo.distance(pose, centre(f))
    if d <= M.SPAWN_M and not S.live[f.id] then
      if M.place(f) then changed = true end
    elseif d > M.DESPAWN_M and S.live[f.id] then
      M.remove(f.id); changed = true
    end
  end
  if changed then pcall(M.env.reloadCollision) end
end

function M.view()
  local live, plates = 0, 0
  for _, objs in pairs(S.live) do live = live + 1; plates = plates + #objs end
  return { fixes = #M.allFixes(), live = live, plates = plates, failed = S.failed }
end

-- Shared fixes shipped with the mod (made from players' glitch reports).
function M.loadShared(readFile)
  readFile = readFile or (g("readFile"))
  if type(readFile) ~= "function" then return 0 end
  -- A mod's files are mounted at the root of the game's file system.
  local ok, text = pcall(readFile, "/data/cannonball/patches/shared.json")
  if not ok or type(text) ~= "string" then return 0 end
  local list = patches.decodeFile(text) or {}
  local fixes = {}
  for _, p in ipairs(list) do
    if p.fixType == "smooth" and p.params and type(p.params.plates) == "table" and patches.validate(p) then
      fixes[#fixes + 1] = p
    end
  end
  M.setFixes("shared", fixes)
  return #fixes
end

-- Hooks -----------------------------------------------------------------------------------

function M.onUpdate(dtReal)
  S.acc = S.acc + (dtReal or 0)
  if S.acc < M.CHECK_EVERY then return end
  S.acc = 0
  local ok, err = pcall(M.update)
  if not ok then pcall(M.env.log, "roadfix: " .. tostring(err)) end
end

function M.onExtensionLoaded()
  pcall(M.loadShared)
  local prep = g("cannonball_prep")
  if prep and prep.publishFixes then pcall(prep.publishFixes) end
end

-- A new level or world: old objects are gone with it.
function M.onClientEndMission()
  S.live = {}
end

function M.onExtensionUnloaded()
  M.removeAll()
end

function M._reset()
  S.sources, S.live, S.acc, S.rebasing, S.placed, S.failed = {}, {}, 0, false, 0, 0
end

return M
