local lockouts = require("cannonball/core/lockouts")
local H = require("helpers")
local T = {}

local base = lockouts.baseline({ modListHash = "m1", vehicleFile = "etk800", configHash = "c1",
  trafficAmount = 8, policeAmount = 2 })

function T.clean_world_has_no_violations()
  H.eq(#lockouts.check(base, { modListHash = "m1", vehicleFile = "etk800", configHash = "c1", simSpeed = 1 }), 0)
end

function T.each_rule_fires_once()
  local seen = {}
  local w = { editor = true, simSpeed = 0.5, modListHash = "m2", vehicleFile = "pickup", configHash = "c2",
    trafficAmount = 20, todOverride = true, freeCam = true, speed = 30 }
  local v = lockouts.check(base, w, seen)
  local rules = {}
  for _, x in ipairs(v) do rules[x.rule] = x end
  for _, r in ipairs({ "editor", "simSpeed", "modList", "vehicleSwap", "config", "traffic", "weather", "freeCam" }) do
    H.truthy(rules[r], r)
  end
  H.truthy(lockouts.makesUnranked(v))
  H.eq(#lockouts.check(base, w, seen), 0, "not repeated")
end

function T.car_swap_allowed_when_the_preset_says()
  H.eq(#lockouts.check(base, { vehicleFile = "pickup" }, nil, { carSwap = true }), 0)
end

function T.only_flags_are_not_unranked()
  local v = lockouts.check(base, { todOverride = true })
  H.falsy(lockouts.makesUnranked(v))
end

function T.fingerprint_and_tuning()
  local a = lockouts.fingerprint("etk800", { body = "etk800_body" }, { ["$tirepressure_F"] = 30 })
  local b = lockouts.fingerprint("etk800", { body = "etk800_body" }, { ["$tirepressure_F"] = 30 })
  H.eq(a, b)
  H.truthy(a ~= lockouts.fingerprint("etk800", { body = "etk800_body_sport" }, {}))
  H.truthy(lockouts.tuningChangeAllowed({ ["$tirepressure_F"] = 30, ["$camber"] = 1 },
    { ["$tirepressure_F"] = 28, ["$camber"] = 1 }))
  H.falsy(lockouts.tuningChangeAllowed({ ["$camber"] = 1 }, { ["$camber"] = 2 }))
end

function T.car_class()
  H.eq(lockouts.carClass({ { name = "a", source = "vanilla" }, { name = "cb", source = "cannonball" } }), "ranked")
  local class, modded = lockouts.carClass({ { name = "a", source = "vanilla" }, { name = "turbo", source = "mod:x" } })
  H.eq(class, "open"); H.eq(modded[1], "turbo")
  local _, _, unknown = lockouts.carClass({ { name = "a" } })
  H.eq(unknown, 1)
end

return T
