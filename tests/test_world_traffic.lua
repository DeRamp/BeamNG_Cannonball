local H = require("helpers")
local T = {}

local function setup()
  local main = H.freshMain()
  package.loaded["cannonball/world"] = nil
  local world
  H.withGlobals({ cannonball_main = main }, function() world = require("cannonball/world") end)
  world.trafficReset()
  local t = { now = 0, recycled = {}, sample = nil }
  world.env.clock = function() return t.now end
  world.env.sample = function() if t.sample then return t.sample() end return nil end
  world.env.recycle = function(id) t.recycled[#t.recycled + 1] = id; return true end
  return world, main, t
end

function T.map_reset_hook_repairs_the_graph_before_beamng_sees_it()
  local world, main = setup()
  local got
  local fakeMap = { reset = function(nodes) got = nodes end }
  H.withGlobals({ map = fakeMap, cannonball_main = main }, function()
    world.env.hookNavgraph = nil
    package.loaded["cannonball/world"] = nil
    world = require("cannonball/world")
    world.trafficReset()
    H.truthy(world.env.hookNavgraph(world.fixNavgraph))
    -- A one-way carriageway broken in two.
    local nodes = {
      a = { pos = { x = 0, y = 0, z = 0 }, links = { b = { drivability = 1, oneWay = true, inNode = "a" } } },
      b = { pos = { x = 0, y = 100, z = 0 }, links = {} },
      c = { pos = { x = 0, y = 120, z = 0 }, links = { d = { drivability = 1, oneWay = true, inNode = "c" } } },
      d = { pos = { x = 0, y = 220, z = 0 }, links = {} },
    }
    fakeMap.reset(nodes)
    H.truthy(got == nodes)
    H.truthy(nodes.b.links.c or nodes.c.links.b, "gap joined")
    H.eq(world.trafficView().nav.gaps, 1)
    -- A broken graph must still reach BeamNG.
    fakeMap.reset({ x = { links = { y = { drivability = 1 } } }, y = { links = {} } })
    H.eq(world.trafficView().nav.errors, 1)
    world.env.unhookNavgraph()
  end)
end

function T.fixes_can_be_turned_off()
  local world = setup()
  world.settings.fixNavgraph = false
  H.eq(world.fixNavgraph({}), nil)
  world.settings.fixNavgraph = true
end

function T.watchdog_recycles_a_pop_in_once_it_is_away()
  local world, main, t = setup()
  local player = { x = 0, y = 0, z = 0 }
  local cars = { { id = 1, x = 0, y = 900, z = 0, vx = 0, vy = 30 } }
  t.sample = function() return player, cars end
  H.withGlobals({ cannonball_main = main }, function()
    world.watchTick(0.6)
    t.now = 0.5
    cars = { { id = 1, x = 0, y = 915, z = 0, vx = 0, vy = 30 }, { id = 2, x = 0, y = 40, z = 0, vx = 0, vy = 30 } }
    world.watchTick(0.6)
    t.now = 1.0
    player = { x = 0, y = -300, z = 0 }
    world.watchTick(0.6)
    H.eq(t.recycled[1], 2)
    H.has(world.trafficReport(), "1 pop-ins")
  end)
end

return T
