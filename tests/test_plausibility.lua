local plausibility = require("cannonball/core/plausibility")
local telemetry = require("cannonball/core/telemetry")
local challenge = require("cannonball/core/challenge")
local geo = require("cannonball/core/geo")
local H = require("helpers")
local T = {}

-- Build a chained file from rows.
local function file(rows, events, status)
  local h = { n = 0, kind = "header", prev = telemetry.GENESIS }
  h.hash = telemetry.hashBlock(h)
  local b = { n = 1, kind = "data", prev = h.hash, rows = rows, events = events or {} }
  b.hash = telemetry.hashBlock(b)
  return { blocks = { h, b }, summary = { status = status or "running" } }
end

local function line(from, to, n, speed)
  local rows = {}
  for i = 0, n do
    local p = geo.lerp(from, to, i / n)
    rows[#rows + 1] = { t = i, lat = p.lat, lon = p.lon, spd = speed or 30, st = "X" }
  end
  return rows
end

function T.clean_short_run_passes()
  local a = { lat = 40, lon = -100 }
  local b = geo.offset(a, 90, 3000)
  local r = plausibility.check(file(line(a, b, 100)))
  H.truthy(r.ok, r.problems[1] and r.problems[1].text)
end

function T.speed_and_jumps_fail()
  local a = { lat = 40, lon = -100 }
  local rows = line(a, geo.offset(a, 90, 3000), 100)
  rows[50].spd = 200
  local jumped = geo.offset(rows[60], 0, 50000)
  rows[60].lat, rows[60].lon = jumped.lat, jumped.lon
  local r = plausibility.check(file(rows))
  local codes = {}
  for _, p in ipairs(r.problems) do codes[p.code] = true end
  H.truthy(codes.speed); H.truthy(codes.jump)
end

function T.tow_jumps_are_allowed()
  local a = { lat = 40, lon = -100 }
  local rows = line(a, geo.offset(a, 90, 3000), 100)
  local towed = geo.offset(rows[60], 270, 20000)
  for i = 60, #rows do rows[i].lat, rows[i].lon = towed.lat, towed.lon end
  H.truthy(plausibility.check(file(rows, { { type = "out_of_fuel", t = 59 } })).ok)
end

function T.broken_chain_fails()
  local a = { lat = 40, lon = -100 }
  local f = file(line(a, geo.offset(a, 90, 3000), 10))
  f.blocks[2].rows[3].spd = 31
  local r = plausibility.check(f)
  H.eq(r.problems[1].code, "chain")
end

function T.fuel_economy_and_clock_flags()
  local a = { lat = 40, lon = -100 }
  local f = file(line(a, geo.offset(a, 90, 3000), 10))
  f.summary.miles = 1000; f.summary.fuelUsedL = 1
  f.summary.clockFlags = { { kind = "clock_jump" } }
  local codes = {}
  for _, p in ipairs(plausibility.check(f).problems) do codes[p.code] = true end
  H.truthy(codes.fuel); H.truthy(codes.clock)
end

function T.finished_run_must_show_the_challenge()
  local c = {
    start = { lat = 40, lon = -100, radius = 100 }, finish = { lat = 40, lon = -99.9, radius = 100 },
    checkpoints = { { lat = 41, lon = -100, radius = 100, name = "far away" } }, ordered = true, areas = {},
  }
  local f = file(line(c.start, c.finish, 200, 40), {}, "finished")
  f.challenge = c
  local r = plausibility.check(f)
  H.eq(r.problems[1].code, "challenge"); H.has(r.problems[1].text, "1 checkpoints")
  c.checkpoints = {}
  local f2 = file(line(c.start, c.finish, 200, 40), {}, "finished")
  f2.challenge = c
  H.truthy(plausibility.check(f2).ok)
  f2.challenge = challenge.builtin("c2c")
end

function T.export_from_the_controller()
  local main, earth, st, t = H.freshMain()
  local run = assert(main.newRun({ challenge = "c2c" }))
  main.onUpdate(0.3) -- staged at the start zone
  local p = geo.offset(run.route.challenge.start, 270, 1000)
  earth.pos = { lat = p.lat, lon = p.lon, speed = 30 }; earth.state = "NY"
  for _ = 1, 130 do t.now = t.now + 1; main.onUpdate(1) end
  local path, f = main.exportRun()
  H.has(path, "exports/cannonball_" .. run.id .. ".json")
  H.truthy(st.files[path])
  H.eq(f.kind, "cannonball-run")
  H.truthy(#f.blocks >= 3)
  H.truthy(f.check.ok, f.check.problems[1] and f.check.problems[1].text)
end

function T.addon_options_apply()
  local main = H.freshMain()
  main.applyOptions({ ghost = true, syncTimeOfDay = false })
  H.truthy(main.settings.ghost); H.falsy(main.settings.syncTimeOfDay)
  main.onBeamNGEarthAddonOptions({ id = "other", values = { ghost = false } })
  H.truthy(main.settings.ghost)
  main.settings.ghost = false; main.settings.syncTimeOfDay = true
end

return T
