local police = require("cannonball/core/police")
local runCore = require("cannonball/core/run")
local route = require("cannonball/core/route")
local challenge = require("cannonball/core/challenge")
local rules = require("cannonball/core/rules")
local geo = require("cannonball/core/geo")
local H = require("helpers")
local T = {}

runCore.registerSystem("police", police)

local LIMIT = geo.ms(65)

local function newRun(preset, overrides, gear)
  local r = route.new(challenge.builtin("c2c"))
  local run = assert(runCore.create(r, { now = 0, id = "p1", rules = rules.resolve(preset or "standard", overrides) }))
  run.countermeasures = gear or {}
  local p = geo.offset(r.challenge.start, 270, 1000)
  runCore.tick(run, 0, 0.25, { lat = p.lat, lon = p.lon, speed = 30, state = "OH", heading = 270, limitMs = LIMIT })
  return run, p
end

local function sample(p, speed, o)
  local s = { lat = p.lat, lon = p.lon, speed = speed, state = "OH", heading = 270, limitMs = LIMIT }
  for k, v in pairs(o or {}) do s[k] = v end
  return s
end

-- Put a trap right ahead of the car.
local function trapAhead(run, p, kind, metres)
  local q = geo.offset(p, 270, metres or 100)
  local s = run.sys.police
  s.traps[#s.traps + 1] = { id = 99, kind = kind, lat = q.lat, lon = q.lon, range = police.RANGE[kind], state = "OH" }
  s.nextRoll = 1e12 -- no random traps in these tests
end

function T.speeding_past_a_radar_gets_stopped_and_stopping_means_a_ticket()
  local run, p = newRun()
  trapAhead(run, p, "radar_K")
  local ev = runCore.tick(run, 1, 1, sample(p, geo.ms(90)))
  H.truthy(H.find(ev, "police_stop"))
  ev = runCore.tick(run, 2, 1, sample(p, 0))
  local tk = H.find(ev, "ticket")
  H.truthy(tk and tk.wait >= 600 and tk.wait <= 1200, "ticket 10-20 min")
  H.eq(police.reason(run), "police")
  H.eq(police.heatOf(run, "OH"), police.HEAT.ticket)
  local done
  for t = 3, 1300 do if H.find(runCore.tick(run, t, 1, sample(p, 0)), "ticket_done") then done = t break end end
  H.truthy(done)
  H.eq(run.stats.police.tickets, 1)
end

function T.under_tolerance_is_fine()
  local run, p = newRun()
  trapAhead(run, p, "radar_K")
  local ev = runCore.tick(run, 1, 1, sample(p, geo.ms(70)))
  H.falsy(H.find(ev, "police_stop"))
  H.eq(run.stats.police.traps, 1)
end

function T.not_stopping_starts_a_pursuit_and_heat()
  local run, p = newRun()
  trapAhead(run, p, "radar_Ka")
  runCore.tick(run, 1, 1, sample(p, geo.ms(100)))
  local started
  for t = 2, 40 do if H.find(runCore.tick(run, t, 1, sample(p, geo.ms(100))), "pursuit_started") then started = t break end end
  H.truthy(started)
  H.eq(police.heatOf(run, "OH"), police.HEAT.flee)
end

function T.escape_on_arcade_police_and_arrest_when_stopping()
  local run, p = newRun("arcade")
  trapAhead(run, p, "radar_K")
  runCore.tick(run, 1, 1, sample(p, geo.ms(100)))
  for t = 2, 32 do runCore.tick(run, t, 1, sample(p, geo.ms(100))) end
  H.truthy(run.sys.police.pursuit)
  local escaped
  for t = 33, 2000 do if H.find(runCore.tick(run, t, 1, sample(p, geo.ms(110))), "escaped") then escaped = t break end end
  H.truthy(escaped, "low police lose ground")
  H.eq(run.stats.police.escapes, 1)

  local run2, p2 = newRun("standard")
  trapAhead(run2, p2, "radar_K")
  runCore.tick(run2, 1, 1, sample(p2, geo.ms(100)))
  for t = 2, 32 do runCore.tick(run2, t, 1, sample(p2, geo.ms(100))) end
  local arrested
  for t = 33, 60 do if H.find(runCore.tick(run2, t, 1, sample(p2, 0)), "arrested") then arrested = t break end end
  H.truthy(arrested)
  H.eq(run2.penaltyTotal, 2 * 3600)
  H.eq(run2.status, "running")
end

function T.iron_man_arrest_ends_the_run()
  local run, p = newRun("ironman")
  trapAhead(run, p, "radar_K")
  runCore.tick(run, 1, 1, sample(p, geo.ms(100)))
  for t = 2, 32 do runCore.tick(run, t, 1, sample(p, geo.ms(100))) end
  for t = 33, 45 do runCore.tick(run, t, 1, sample(p, 0)) end
  H.eq(run.status, "ended"); H.eq(run.endReason, "arrested")
end

function T.radar_detector_warns_before_the_trap_measures()
  local run, p = newRun(nil, nil, { "radar_detector" })
  trapAhead(run, p, "radar_K", police.RANGE.radar_K * 1.5)
  local ev = runCore.tick(run, 1, 1, sample(p, geo.ms(90)))
  H.falsy(H.find(ev, "police_stop"))
  local v = police.view(run)
  H.eq(v.detector.band, "K"); H.eq(v.detector.direction, "front")
end

function T.laser_jammer_shortens_the_reading()
  local run, p = newRun(nil, nil, { "laser_detector", "laser_jammer" })
  trapAhead(run, p, "laser", 300)
  local ev = runCore.tick(run, 1, 1, sample(p, geo.ms(95)))
  H.falsy(H.find(ev, "police_stop"), "jammed at 300 m")
  H.eq(police.view(run).detector.band, "LASER")
  local run2, p2 = newRun(nil, nil, {})
  trapAhead(run2, p2, "laser", 300)
  H.truthy(H.find(runCore.tick(run2, 1, 1, sample(p2, geo.ms(95))), "police_stop"), "no jammer: caught")
end

function T.aircraft_stops_you_further_on()
  local run, p = newRun()
  trapAhead(run, p, "aircraft", 1000)
  local s = run.sys.police
  s.rng = 5 -- a roll that isn't stopped by a plate cover (there isn't one anyway)
  local ev = runCore.tick(run, 1, 1, sample(p, geo.ms(100)))
  H.falsy(H.find(ev, "police_stop"))
  H.truthy(s.pendingAircraft)
  local stopped
  for t = 2, 200 do
    if H.find(runCore.tick(run, t, 1, sample(p, geo.ms(100), { dist = 45 })), "police_stop") then stopped = t break end
  end
  H.truthy(stopped)
end

function T.heat_decays_and_drives_density()
  local run, p = newRun()
  police.addHeat(run, "OH", 50)
  local f50 = police.densityFactor(run, sample(p, 30))
  run.sys.police.heat.OH = 0
  local f0 = police.densityFactor(run, sample(p, 30))
  H.near(f50 / f0, 2, 1e-9)
  H.truthy(police.densityFactor(run, sample(p, 30, { night = true })) < f0)
  local agg = newRun("standard", { aggressivePolice = true })
  H.truthy(police.densityFactor(agg, sample(p, 30)) > f0)
  police.addHeat(run, "OH", 10)
  runCore.tick(run, 3600, 3600, sample(p, 0))
  H.near(police.heatOf(run, "OH"), 10 - police.HEAT_DECAY_PER_HOUR, 1e-6)
end

function T.traps_appear_while_driving_and_are_deterministic()
  local function count()
    local run, p = newRun("standard", { aggressivePolice = true })
    run.sys.police.heat.OH = 100
    for t = 1, 2000 do
      runCore.tick(run, t, 1, sample(p, geo.ms(60), { dist = 1609 }))
      run.stats.distance = run.stats.distance + 1609
    end
    return run.sys.police.nextId - 1
  end
  local a, b = count(), count()
  H.truthy(a > 10, "traps spawned: " .. a)
  H.eq(a, b, "same seed, same traps")
end

return T
