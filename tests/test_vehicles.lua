local H = require("helpers")
local T = {}

local function fresh()
  package.loaded["cannonball/vehicles"] = nil
  return require("cannonball/vehicles")
end

function T.decode_report()
  local v = fresh()
  local r = v.decodeReport('{"fuelL":40.5,"fuelCapL":70,"damage":12,"engineDead":false}')
  H.eq(r.fuelL, 40.5); H.eq(r.fuelCapL, 70); H.eq(r.damage, 12); H.eq(r.engineDead, false)
  H.eq(v.decodeReport("garbage"), nil)
end

function T.mod_list_hash_is_order_free_and_skips_inactive()
  local v = fresh()
  local a = v.modListHash({ earth = { active = true }, cannonball = { active = true }, other = { active = false } })
  local b = v.modListHash({ cannonball = { active = true }, earth = { active = true } })
  H.eq(a, b)
  H.truthy(a ~= v.modListHash({ earth = { active = true } }))
end

function T.actions_queue_vehicle_commands()
  local v = fresh()
  local cmds = {}
  local veh = { getId = function() return 7 end, queueLuaCommand = function(_, c) cmds[#cmds + 1] = c end }
  H.withGlobals({ getPlayerVehicle = function() return veh end }, function()
    H.truthy(v.apply({ type = "setFuel", litres = 12.5 }))
    H.has(cmds[#cmds], "setFuel(12.5")
    H.truthy(v.apply({ type = "repair", keepEngine = true, fuelL = 30 }))
    H.has(cmds[#cmds - 1], "snapshotPowertrain")
    H.has(cmds[#cmds], "requestReset")
    v.onUpdate(1)
    H.has(table.concat(cmds, "\n"), "restorePowertrain")
    H.has(cmds[#cmds], "setFuel(30")
    H.falsy(v.apply({ type = "nope" }))
    v.onReport(7, '{"fuelL":1}')
    H.eq(v.latest().fuelL, 1)
    v.onReport(8, '{"fuelL":2}')
    H.eq(v.latest().fuelL, 1, "other cars are ignored")
  end)
end

function T.unexpected_reset_is_a_violation_but_our_repair_is_not()
  local v = fresh()
  local veh = { getId = function() return 7 end, queueLuaCommand = function() end }
  local main, _, _, _ = H.freshMain()
  local run = assert(main.newRun({ challenge = "c2c" }))
  run.status = "running"
  H.withGlobals({ getPlayerVehicle = function() return veh end, cannonball_main = main }, function()
    v.repair(false, 10)
    v.onVehicleResetted(7)
    H.eq(#run.violations, 0)
    v.onUpdate(5)
    v.onVehicleResetted(7)
    H.eq(#run.violations, 1); H.eq(run.violations[1].rule, "reset")
  end)
end

return T
