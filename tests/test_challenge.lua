local challenge = require("cannonball/core/challenge")
local geo = require("cannonball/core/geo")
local H = require("helpers")
local T = {}

local function at(z, state, t) return { lat = z.lat, lon = z.lon, state = state, t = t } end
local function away(z, m) return geo.offset(z, 0, m) end

function T.builtins_are_valid()
  for key in pairs(challenge.BUILTIN) do
    local ok, errs = challenge.validate(challenge.builtin(key))
    H.truthy(ok, key .. ": " .. table.concat(errs or {}, ", "))
  end
end

function T.id_depends_on_rules_not_name()
  local a, b = challenge.builtin("c2c"), challenge.builtin("c2c")
  b.name = "Something else"; b.description = "x"
  H.eq(challenge.id(a), challenge.id(b))
  b.finish.lat = b.finish.lat + 0.01
  H.truthy(challenge.id(a) ~= challenge.id(b))
  H.truthy(challenge.id(challenge.builtin("c2c")) ~= challenge.id(challenge.builtin("reverse")))
end

function T.id_ignores_float_noise_and_area_order()
  local a = challenge.fortyEight({ lat = 40, lon = -74 })
  local b = challenge.fortyEight({ lat = 40.0000001, lon = -74 })
  table.sort(b.areas, function(x, y) return x > y end)
  H.eq(challenge.id(a), challenge.id(b))
end

function T.validate_rejects_bad_input()
  H.falsy(challenge.validate({ start = { lat = 1 }, finish = { lat = 2, lon = 2 } }))
  local c = challenge.builtin("c2c"); c.areas = { "XX" }
  H.falsy(challenge.validate(c))
  local same = { start = { lat = 1, lon = 1, radius = 100 }, finish = { lat = 1, lon = 1, radius = 100 } }
  H.falsy(challenge.validate(same), "nothing to do")
end

function T.c2c_progress()
  local c = challenge.builtin("c2c")
  local p = challenge.newProgress(c)
  H.eq(#challenge.update(c, p, at(c.start, "NY", 0)), 0, "still in the start zone")
  local ev = challenge.update(c, p, { lat = away(c.start, 500).lat, lon = away(c.start, 500).lon, state = "NY", t = 10 })
  H.eq(ev[1].type, "left_start")
  ev = challenge.update(c, p, at(c.finish, "CA", 100000))
  H.truthy(H.find(ev, "finished"))
  H.truthy(p.finished)
  H.eq(#challenge.update(c, p, at(c.finish, "CA", 100001)), 0, "finishes once")
end

function T.staged_away_from_the_start_waits_for_the_start_zone()
  local c = challenge.builtin("c2c")
  local p = challenge.newProgress(c)
  p.mustEnterStart = true
  local far = away(c.start, 5000)
  H.eq(#challenge.update(c, p, { lat = far.lat, lon = far.lon, t = 1 }), 0)
  challenge.update(c, p, at(c.start, "NY", 2))
  local ev = challenge.update(c, p, { lat = far.lat, lon = far.lon, t = 3 })
  H.eq(ev[1].type, "left_start")
end

function T.c2c2c_needs_the_turnaround()
  local c = challenge.builtin("c2c2c")
  local p = challenge.newProgress(c)
  local out = away(c.start, 1000)
  challenge.update(c, p, { lat = out.lat, lon = out.lon, t = 1 })
  local ev = challenge.update(c, p, at(c.finish, "NY", 2))
  H.falsy(H.find(ev, "finished"), "back at NYC without the turnaround")
  ev = challenge.update(c, p, at(c.checkpoints[1], "CA", 3))
  H.truthy(H.find(ev, "checkpoint"))
  ev = challenge.update(c, p, at(c.finish, "NY", 4))
  H.truthy(H.find(ev, "finished"))
end

function T.ordered_checkpoints_must_be_in_order()
  local c = {
    start = { lat = 0, lon = 0, radius = 100 }, finish = { lat = 0, lon = 3, radius = 100 },
    checkpoints = { { lat = 0, lon = 1, radius = 100, name = "A" }, { lat = 0, lon = 2, radius = 100, name = "B" } },
    ordered = true, areas = {},
  }
  local p = challenge.newProgress(c)
  challenge.update(c, p, { lat = 0, lon = 0.5, t = 1 })
  local ev = challenge.update(c, p, { lat = 0, lon = 2, t = 2 })
  H.falsy(H.find(ev, "checkpoint"), "B before A doesn't count")
  challenge.update(c, p, { lat = 0, lon = 1, t = 3 })
  ev = challenge.update(c, p, { lat = 0, lon = 2, t = 4 })
  H.eq(H.find(ev, "checkpoint").name, "B")
  c.ordered = false
  local p2 = challenge.newProgress(c)
  challenge.update(c, p2, { lat = 0, lon = 0.5, t = 1 })
  H.truthy(H.find(challenge.update(c, p2, { lat = 0, lon = 2, t = 2 }), "checkpoint"), "any order")
end

function T.areas_for_48_states()
  local c = challenge.fortyEight({ lat = 40, lon = -74, name = "Home" }, { lat = 40, lon = -74.5, name = "Away" })
  local p = challenge.newProgress(c)
  challenge.update(c, p, { lat = 41, lon = -74, state = "NY", t = 1 })
  H.eq(#challenge.missingAreas(c, p), 47)
  challenge.update(c, p, { lat = 41, lon = -74, state = "DC", t = 2 })
  H.eq(#challenge.missingAreas(c, p), 47, "DC isn't one of the 48")
  local ev = challenge.update(c, p, { lat = 40, lon = -74.5, state = "NJ", t = 3 })
  H.falsy(H.find(ev, "finished"), "not every state yet")
  for _, s in ipairs(c.areas) do challenge.update(c, p, { lat = 35, lon = -100, state = s, t = 4 }) end
  ev = challenge.update(c, p, { lat = 40, lon = -74.5, state = "NJ", t = 5 })
  H.truthy(H.find(ev, "finished"))
end

return T
