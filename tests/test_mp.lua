local mpCore = require("cannonball/core/mp")
local json = require("cannonball/core/json")
local H = require("helpers")
local T = {}

function T.encode_decode_and_validation()
  local text = assert(mpCore.encode("tool", "run1", "ann", 1, { tool = "refuel" }))
  local m = assert(mpCore.decode(text))
  H.eq(m.kind, "tool"); H.eq(m.data.tool, "refuel"); H.eq(m.from, "ann")
  H.eq(mpCore.decode(mpCore.encode("tool", "r", "a", 1, { tool = "teleport_anywhere" })), nil)
  H.eq(mpCore.decode('{"v":2,"kind":"state","from":"a"}'), nil)
  H.eq(mpCore.decode('{"v":1,"kind":"hack","from":"a"}'), nil)
  H.eq(mpCore.decode(string.rep("x", mpCore.MAX_BYTES + 1)), nil)
  H.eq(mpCore.encode("state", "r", "a", 1, { big = string.rep("x", mpCore.MAX_BYTES) }), nil)
end

function T.replays_are_dropped()
  local s = mpCore.newSession("bob", "driver", "r1")
  local m = { from = "ann", seq = 5, run = "r1", kind = "tool" }
  H.truthy(mpCore.accept(s, m))
  H.falsy(mpCore.accept(s, m))
  H.falsy(mpCore.accept(s, { from = "ann", seq = 6, run = "other", kind = "tool" }), "other run")
end

function T.swap_needs_a_partner_acceptance_and_a_60s_stop()
  local s = mpCore.newSession("bob", "driver", "r1")
  H.falsy(mpCore.requestSwap(s, "bob", 60), "no partner")
  s.partner = "ann"
  H.truthy(mpCore.requestSwap(s, "bob", 60))
  H.falsy(mpCore.acceptSwap(s, "bob"), "can't accept your own")
  H.truthy(mpCore.acceptSwap(s, "ann"))
  for _ = 1, 30 do mpCore.tick(s, 1, 0) end
  H.eq(s.swap.left, 30)
  mpCore.tick(s, 1, 10) -- rolled forward: wait starts again
  H.eq(s.swap.left, 60)
  local step
  for _ = 1, 60 do step = mpCore.tick(s, 1, 0) or step end
  H.eq(step, "ready")
  H.truthy(mpCore.completeSwap(s))
  H.eq(s.role, "codriver")
end

function T.driver_time_counts_for_whoever_drives()
  local s = mpCore.newSession("bob", "driver", "r1")
  s.partner = "ann"
  mpCore.tick(s, 10, 30)
  mpCore.tick(s, 10, 0)
  H.eq(s.driverTime.bob, 10)
  s.role = "codriver"
  mpCore.tick(s, 5, 30)
  H.eq(s.driverTime.ann, 5)
end

function T.disconnects()
  local s = mpCore.newSession("bob", "driver", "r1")
  s.partner = "ann"; s.partnerSeenAt = 100
  H.falsy(mpCore.partnerLost(s, 110))
  H.truthy(mpCore.partnerLost(s, 130))
  H.truthy(mpCore.onPartnerLost(s).solo)
  local c = mpCore.newSession("ann", "codriver", "r1"); c.partner = "bob"
  H.truthy(mpCore.onPartnerLost(c).parked)
end

function T.chunks_round_trip()
  local text = json.encode({ big = string.rep("abc", 50000) })
  local parts = mpCore.chunks(text)
  H.truthy(#parts >= 4)
  local buf = {}
  local whole
  for i = #parts, 1, -1 do whole = mpCore.assemble(buf, parts[i]) end -- out of order
  H.eq(whole, text)
end

-- Two clients wired through a fake BeamMP relay -----------------------------------

local function client(name, main, bus)
  package.loaded["cannonball/mp"] = nil
  local mp
  H.withGlobals({ cannonball_main = main }, function() mp = require("cannonball/mp") end)
  mp._reset()
  mp.env = {
    available = function() return true end,
    send = function(text) for _, c in ipairs(bus) do if c.name ~= name then c.inbox[#c.inbox + 1] = text end end end,
    listen = function() end,
    nickname = function() return name end,
    now = function() return main.env.now() end,
    spawnCar = function(car) bus.spawned = car return true end,
    removeCar = function() bus.removed = name end,
  }
  return { name = name, mp = mp, main = main, inbox = {} }
end

local function pump(bus)
  for _ = 1, 5 do
    for _, c in ipairs(bus) do
      local inbox = c.inbox
      c.inbox = {}
      H.withGlobals({ cannonball_main = c.main }, function() for _, t in ipairs(inbox) do c.mp.onMessage(t) end end)
    end
  end
end

function T.join_tools_state_and_swap_between_two_clients()
  local geo = require("cannonball/core/geo")
  local bus = {}
  local mainA, earthA, stA, tA = H.freshMain()
  local A = client("bob", mainA, bus)
  local mainB, _, stB, tB = H.freshMain()
  local B = client("ann", mainB, bus)
  bus[1], bus[2] = A, B
  tB.now = tA.now
  local run
  H.withGlobals({ cannonball_main = mainA }, function()
    run = assert(mainA.newRun({ challenge = "c2c" }))
    local p = geo.offset(run.route.challenge.start, 270, 1000)
    earthA.pos = { lat = p.lat, lon = p.lon, speed = 30 }; earthA.state = "NY"
    tA.vehicle = { fuelL = 44, fuelCapL = 70, damage = 0 }
    mainA.onUpdate(0.3)
    H.truthy(A.mp.host())
  end)
  H.withGlobals({ cannonball_main = mainB }, function() H.truthy(B.mp.join()) end)
  pump(bus)
  H.eq(A.mp.view().partner, "ann"); H.eq(B.mp.view().partner, "bob")
  -- State reaches the co-driver's HUD.
  H.withGlobals({ cannonball_main = mainA }, function() A.mp.onUpdate(1.1) end)
  pump(bus)
  H.eq(tB.lastUi.name, "CannonballState"); H.eq(tB.lastUi.data.mp.role, "codriver")
  -- A co-driver tool runs on the driver's client.
  local asked = false
  mainA.uiRepair = function() asked = true end
  H.withGlobals({ cannonball_main = mainB }, function() B.mp.tool("repair") end)
  pump(bus)
  H.truthy(asked)
  -- Swap: ann asks, bob accepts, car stops for 60 s, run moves to ann.
  H.withGlobals({ cannonball_main = mainB }, function() B.mp.requestSwap() end)
  pump(bus)
  H.withGlobals({ cannonball_main = mainA }, function() A.mp.acceptSwap() end)
  pump(bus)
  earthA.pos.speed = 0
  H.withGlobals({ cannonball_main = mainA }, function()
    mainA.onUpdate(0.3)
    for _ = 1, 61 do A.mp.onUpdate(1) end
  end)
  tB.now = tA.now
  pump(bus)
  H.eq(A.mp.view().role, "codriver"); H.eq(B.mp.view().role, "driver")
  H.eq(bus.removed, "bob"); H.truthy(bus.spawned)
  H.eq(mainA.currentRun(), nil)
  H.eq(mainB.currentRun().id, run.id)
  H.truthy(stB.files[stB.runDir(run.id) .. "/snapshot.json"])
  H.truthy(stA ~= stB)
end

return T
