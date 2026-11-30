local repair = require("cannonball/core/repair")
local fuel = require("cannonball/core/fuel")
local runCore = require("cannonball/core/run")
local route = require("cannonball/core/route")
local challenge = require("cannonball/core/challenge")
local rules = require("cannonball/core/rules")
local geo = require("cannonball/core/geo")
local H = require("helpers")
local T = {}

runCore.registerSystem("fuel", fuel)
runCore.registerSystem("repair", repair)

local function newRun(preset)
  local r = route.new(challenge.builtin("c2c"))
  local run = assert(runCore.create(r, { now = 0, id = "r", rules = rules.resolve(preset or "standard") }))
  local p = geo.offset(r.challenge.start, 270, 1000)
  runCore.tick(run, 0, 0.25, { lat = p.lat, lon = p.lon, speed = 30, damage = 0, fuelL = 40, fuelCapL = 70 })
  return run, p
end

local function s(p, o)
  local x = { lat = p.lat, lon = p.lon, speed = 0, damage = 0, fuelL = 40, fuelCapL = 70 }
  for k, v in pairs(o or {}) do x[k] = v end
  return x
end

function T.crash_is_a_damage_jump()
  local run, p = newRun()
  local ev = runCore.tick(run, 1, 0.25, s(p, { speed = 40, damage = 100 }))
  H.falsy(H.find(ev, "crash"))
  ev = runCore.tick(run, 2, 0.25, s(p, { speed = 5, damage = 3000 }))
  H.truthy(H.find(ev, "crash"))
  H.eq(run.stats.crashes, 1); H.eq(run.stats.damage, 3000)
end

function T.repair_waits_then_puts_fuel_and_engine_back()
  local run, p = newRun()
  local events = {}
  local emit = function(e) events[#events + 1] = e end
  H.falsy(repair.request(run, 1, s(p, { speed = 10, damage = 5000 }), emit), "must stop")
  local ok, plan = repair.request(run, 1, s(p, { damage = 5000 }), emit)
  H.truthy(ok); H.eq(plan.kind, "repair")
  H.eq(plan.wait, rules.repairWait(run.rules, 5000))
  H.eq(repair.reason(run), "repair")
  local t, done = 1, nil
  while not done and t < 1000 do
    t = t + 1
    done = H.find(runCore.tick(run, t, 1, s(p, { damage = 5000 })), "repair_done")
  end
  H.near(t - 1, plan.wait, 1)
  local rep
  for _, a in ipairs(run.actions) do if a.type == "repair" then rep = a end end
  H.truthy(rep.keepEngine, "Standard keeps engine damage")
  H.eq(rep.fuelL, 40, "fuel always comes back")
  H.eq(run.stats.stopCount.repair, 1)
  H.eq(repair.reason(run), nil)
end

function T.arcade_repair_is_quick_and_fixes_engine()
  local run, p = newRun("arcade")
  local _, plan = repair.request(run, 1, s(p, { damage = 90000 }), function() end)
  H.eq(plan.wait, 10)
  for t = 2, 12 do runCore.tick(run, t, 1, s(p, { damage = 90000 })) end
  local rep
  for _, a in ipairs(run.actions) do if a.type == "repair" then rep = a end end
  H.falsy(rep.keepEngine)
end

function T.totaled_by_preset()
  local run, p = newRun("standard")
  local _, plan = repair.request(run, 1, s(p, { damage = 1, engineDead = true }), function() end)
  H.eq(plan.kind, "tow")
  for t = 2, 40 do runCore.tick(run, t, 1, s(p, { engineDead = true })) end
  H.eq(run.penaltyTotal, 2 * 3600)
  local arc = newRun("arcade")
  local _, pa = repair.request(arc, 1, s(p, { engineDead = true }), function() end)
  H.eq(pa.kind, "respawn"); H.eq(pa.penalty, 600)
  local iron = newRun("ironman")
  repair.request(iron, 1, s(p, { engineDead = true }), function() end)
  H.eq(iron.status, "ended"); H.eq(iron.endReason, "totaled")
end

function T.nothing_to_repair()
  local run, p = newRun()
  H.falsy(repair.request(run, 1, s(p, { damage = 0 }), function() end))
end

return T
