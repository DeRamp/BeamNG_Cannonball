-- cannonball_mp: co-driver play over BeamMP (GDD 2.5, 7.6). Loaded as the GE
-- extension `cannonball_mp`. Does nothing outside a BeamMP session.
--
-- The driver hosts the run; a co-driver on the same BeamMP server joins it,
-- spectates the driver's car with BeamMP's own spectate, sees the same HUD,
-- and can use every co-driver tool (the driver's client runs it). A swap
-- needs the car stopped for 60 s, then the run and the car's state move to
-- the other client, which spawns the car where it stood.
-- Protocol and swap rules: core/mp.lua (tested). This file is glue.

local json = require("cannonball/core/json")
local mpCore = require("cannonball/core/mp")
local runCore = require("cannonball/core/run")

local M = {}

M.EVENT_IN = "cannonball_msg"     -- server -> client
M.EVENT_OUT = "cannonball_relay"  -- client -> server
M.STATE_EVERY = 1

local function g(name) return rawget(_G, name) end
local function main() return g("cannonball_main") or require("cannonball/main") end

M.env = {
  available = function() return type(g("TriggerServerEvent")) == "function" end,
  send = function(text) local f = g("TriggerServerEvent"); if f then pcall(f, M.EVENT_OUT, text) end end,
  listen = function(fn) local f = g("AddEventHandler"); if f then pcall(f, M.EVENT_IN, fn) end end,
  nickname = function()
    local cfg = g("MPConfig")
    if type(cfg) == "table" and type(cfg.getNickname) == "function" then
      local ok, n = pcall(cfg.getNickname); if ok and n then return n end
    end
    return "player"
  end,
  now = function() return os.time() end,
  -- Spawn the car for a swap handover.
  spawnCar = function(car)
    local cv = g("core_vehicles")
    local earth = require("cannonball/earth")
    if type(cv) ~= "table" or type(cv.spawnNewVehicle) ~= "function" then return false end
    local x, y, z = earth.toGame(car.lat, car.lon, 0)
    local vec3, quatFromEuler = g("vec3"), g("quatFromEuler")
    local opts = { config = car.config, autoEnterVehicle = true }
    if x and vec3 then opts.pos = vec3(x, y, (z or 0) + 1) end
    if quatFromEuler and car.heading then opts.rot = quatFromEuler(0, 0, math.rad(-(car.heading or 0))) end
    return pcall(cv.spawnNewVehicle, car.model, opts)
  end,
  removeCar = function()
    local getVeh = g("getPlayerVehicle")
    local veh = type(getVeh) == "function" and getVeh(0)
    if veh then pcall(function() veh:delete() end) end
  end,
}

local S = { session = nil, acc = 0, parts = {}, remoteView = nil }
M._S = S

local function say(t) main().notify(t, 6) end

local function send(kind, data)
  local s = S.session
  if not s then return false end
  local text = mpCore.encode(kind, s.run, s.me, mpCore.nextSeq(s), data)
  if text then M.env.send(text) end
  return text ~= nil
end
M.send = send

-- Driver: open the current run to a co-driver.
function M.host()
  if not M.env.available() then say("Co-driver needs a BeamMP session."); return false end
  local run = main().currentRun()
  if not run then say("Stage a run first."); return false end
  S.session = mpCore.newSession(M.env.nickname(), "driver", run.id)
  M.env.listen(M.onMessage)
  say("Co-driver seat open. Your co-driver presses Join in their Cannonball co-driver app.")
  return true
end

-- Co-driver: ask the driver on this server to ride along.
function M.join()
  if not M.env.available() then say("Co-driver needs a BeamMP session."); return false end
  S.session = mpCore.newSession(M.env.nickname(), "codriver", nil)
  M.env.listen(M.onMessage)
  send("join", { name = S.session.me })
  say("Asking the driver to let you ride along...")
  return true
end

function M.leave()
  if S.session then send("leave", {}) end
  S.session = nil
end

-- Co-driver tools (both players): on the driver's client they run here, on
-- the co-driver's they are sent to the driver.
local TOOL_RUN = {
  refuel = function() main().uiRefuel() end,
  stopRefuel = function() main().uiStopRefuel() end,
  repair = function() main().uiRepair() end,
  setGps = function() main().uiSetGps() end,
  nextLeg = function() main().onBeamNGEarthRouteArrived() end,
  lights = function(args) main().uiLights(args and args.off) end,
  marker = function(args) say("Co-driver marker: " .. tostring(args and args.text or "look here")) end,
  spotter = function(args) say("Spotter: " .. tostring(args and args.text or "police ahead")) end,
  reportGlitch = function() local r = g("cannonball_report"); if r then r.openReport() end end,
}

function M.tool(name, args)
  local s = S.session
  if s and s.role == "codriver" then return send("tool", { tool = name, args = args }) end
  local fn = TOOL_RUN[name]
  if fn then pcall(fn, args) return true end
  return false
end

function M.requestSwap()
  local s = S.session
  if not s then return false end
  local ok, why = mpCore.requestSwap(s, s.me, main().currentRun() and main().currentRun().rules
    and main().currentRun().rules.swapMinSeconds or 60)
  if ok then send("swap", { step = "asked", by = s.me }) say("Swap asked. Your partner has to accept.") else say(why) end
  return ok
end

function M.acceptSwap()
  local s = S.session
  if not s then return false end
  local ok, why = mpCore.acceptSwap(s, s.me)
  if ok then send("swap", { step = "accepted", by = s.me }) say("Swap accepted. Stop the car for 60 s.") else say(why) end
  return ok
end

-- Driver: hand the run and the car over.
local function handOver()
  local run = main().currentRun()
  local s = S.session
  if not run or not s then return end
  main().save()
  local snap = main().env.storage.read(main().env.storage.runDir(run.id) .. "/snapshot.json") or json.encode(run)
  local fp = main().env.car() or {}
  local f = run.sys.fuel
  local veh = main().env.vehicle() or {}
  send("car", mpCore.carState({ lat = run.pos and run.pos.lat, lon = run.pos and run.pos.lon,
    heading = S.lastHeading, fuelL = f and f.litres, damage = veh.damage, model = fp.file, config = fp.config }))
  for _, part in ipairs(mpCore.chunks(snap)) do send("runpart", part) end
  mpCore.completeSwap(s)
  M.env.removeCar()
  main()._S.run = nil
  say("Swap done. You're the co-driver now.")
end

-- New driver: take the run and spawn the car.
local function takeOver(text)
  local s = S.session
  local data = json.tryDecode(text)
  if not data or not s then say("Swap failed: the run didn't arrive whole.") return end
  local st = main().env.storage
  st.writeJson(st.runDir(data.id) .. "/snapshot.json", data)
  st.writeJson(st.ROOT .. "/current.json", { id = data.id, active = true })
  -- The driver's client timed the stop; the run arriving is the handover.
  s.role = "driver"
  s.swap = nil
  s.run = data.id
  if S.car then M.env.spawnCar(S.car) end
  main().continueRun(data.id)
  if S.car and S.car.fuelL then
    runCore.queueAction(main().currentRun(), { type = "setFuel", litres = S.car.fuelL })
    main().applyActions()
  end
  say("Swap done. You're driving.")
end

function M.onMessage(text)
  local m = mpCore.decode(text)
  local s = S.session
  if not m or not s or m.from == s.me then return end
  if not mpCore.accept(s, m) then return end
  s.partnerSeenAt = M.env.now()
  if m.kind == "join" and s.role == "driver" then
    if s.partner and s.partner ~= m.from then send("welcome", { full = true }) return end
    s.partner = m.from
    send("welcome", { driver = s.me, codriver = m.from, run = s.run })
    say(m.from .. " is riding with you.")
  elseif m.kind == "welcome" and s.role == "codriver" then
    if m.data.full then say("That car already has a co-driver.") return end
    s.partner = m.data.driver
    s.run = m.data.run
    say("You're co-driving for " .. tostring(m.data.driver) .. ". Spectate their car in BeamMP.")
  elseif m.kind == "state" and s.role == "codriver" then
    S.remoteView = m.data
    m.data.mp = { role = "codriver", partner = s.partner, swap = s.swap and s.swap.step }
    main().env.ui("CannonballState", m.data)
  elseif m.kind == "tool" and s.role == "driver" then
    M.tool(m.data.tool, m.data.args)
  elseif m.kind == "swap" then
    if m.data.step == "asked" then
      s.swap = nil
      mpCore.requestSwap(s, m.from, 60)
      say(m.from .. " wants to swap. Press Accept swap.")
    elseif m.data.step == "accepted" then
      mpCore.acceptSwap(s, m.from)
      say("Swap accepted. Stop the car for 60 s.")
    elseif m.data.step == "cancel" then
      mpCore.cancelSwap(s)
    end
  elseif m.kind == "car" and s.role == "codriver" then
    S.car = m.data
  elseif m.kind == "runpart" and s.role == "codriver" then
    local whole = mpCore.assemble(S.parts, m.data)
    if whole then S.parts = {}; takeOver(whole) end
  elseif m.kind == "leave" then
    local r = mpCore.onPartnerLost(s)
    say(r.text)
  end
end

function M.onUpdate(dtReal)
  local s = S.session
  if not s then return end
  local run = main().currentRun()
  local speed = main()._S.lastSample and main()._S.lastSample.speed or 0
  S.lastHeading = main()._S.lastSample and main()._S.lastSample.heading or S.lastHeading
  local step = mpCore.tick(s, dtReal or 0, s.role == "driver" and speed or 0)
  if run then
    run.stats.driverTime = s.driverTime
    run.driver = mpCore.driverName(s)
  end
  if step == "ready" and s.role == "driver" then handOver() end
  S.acc = S.acc + (dtReal or 0)
  if S.acc >= M.STATE_EVERY then
    S.acc = 0
    if s.role == "driver" and s.partner and run then
      local v = main().view()
      v.toasts = nil
      v.mp = { role = "driver", partner = s.partner, swap = s.swap and s.swap.step,
        swapLeft = s.swap and s.swap.left }
      send("state", v)
    end
    if mpCore.partnerLost(s, M.env.now()) then
      local r = mpCore.onPartnerLost(s)
      say(r.text)
    end
  end
end

function M.view()
  local s = S.session
  if not s then return { active = false, available = M.env.available() } end
  return { active = true, role = s.role, partner = s.partner, swap = s.swap, driverTime = s.driverTime }
end

function M.uiRefresh() main().env.ui("CannonballMP", M.view()) end

function M._reset() S.session = nil; S.acc = 0; S.parts = {}; S.remoteView = nil; S.car = nil end

return M
