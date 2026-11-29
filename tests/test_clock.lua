local clock = require("cannonball/core/clock")
local tu = require("cannonball/core/timeutil")
local H = require("helpers")
local T = {}

function T.elapsed_is_wall_time()
  local c = clock.new(1000)
  H.eq(clock.elapsed(c, 1000), 0)
  H.eq(clock.elapsed(c, 4600), 3600)
  H.eq(clock.elapsed(c, 900), 0, "never negative")
end

function T.time_while_closed_counts()
  local c = clock.new(1000)
  clock.tick(c, 1100, 100)
  local away = clock.resume(c, 1100 + 8 * 3600)
  H.eq(away, 8 * 3600)
  H.eq(clock.elapsed(c, 1100 + 8 * 3600), 100 + 8 * 3600)
  H.truthy(clock.isVerified(c))
end

function T.backwards_clock_flags_but_does_not_end()
  local c = clock.new(1000)
  clock.tick(c, 2000, 1000)
  clock.resume(c, 1500)
  H.falsy(clock.isVerified(c))
  H.eq(c.flags[1].kind, "clock_backwards")
end

function T.jump_during_session_flags_once()
  local c = clock.new(1000)
  -- 30 s of frames but the wall clock jumped an hour.
  local raised = clock.tick(c, 1000 + 3600, 30)
  H.truthy(raised)
  H.eq(c.flags[1].kind, "clock_jump")
  clock.tick(c, 1000 + 3630, 30)
  H.eq(#c.flags, 1)
end

function T.normal_ticks_do_not_flag()
  local c = clock.new(1000)
  local t = 1000
  for _ = 1, 400 do t = t + 0.25; clock.tick(c, math.floor(t), 0.25) end
  H.truthy(clock.isVerified(c))
end

function T.network_time_check()
  local c = clock.new(1000)
  H.truthy(clock.checkNetworkTime(c, 1000, 1100))
  H.falsy(clock.checkNetworkTime(c, 1000, 5000))
  H.eq(c.flags[1].kind, "clock_offset")
end

function T.sim_time_and_local_time()
  -- Start 2026-07-04 06:00 EDT, chosen; real start at t=1e9.
  local sim0 = clock.simStartFrom("2026-07-04", "06:00", -4)
  H.eq(sim0, tu.utc(2026, 7, 4, 10, 0))
  local c = clock.new(1e9, sim0)
  local lt = clock.localTimeAt(c, 1e9 + 3600 * 17, "NY", -74) -- 17 h later
  H.eq(lt.text, "23:00"); H.eq(lt.zone, "ET")
  local lt2 = clock.localTimeAt(c, 1e9 + 3600 * 17, "CA", -118)
  H.eq(lt2.text, "20:00"); H.eq(lt2.zone, "PT")
  H.near(lt.tod, tu.todFromLocalHours(23), 1e-9)
end

function T.bad_start_input()
  H.eq(clock.simStartFrom("July 4", "06:00", 0), nil)
  H.eq(clock.simStartFrom("2026-07-04", "6pm", 0), nil)
end

return T
