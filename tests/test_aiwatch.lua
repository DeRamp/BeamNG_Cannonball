local aiwatch = require("cannonball/core/aiwatch")
local H = require("helpers")
local T = {}

local player = { x = 0, y = 0, z = 0, vx = 0, vy = 30 }

local function car(id, x, y, vx, vy, road)
  return { id = id, x = x, y = y, z = 0, vx = vx or 0, vy = vy or 30, road = road }
end

function T.cars_there_at_the_start_are_not_pop_ins()
  local st = aiwatch.new()
  aiwatch.observe(st, 0, player, { car(1, 0, 50) })
  H.eq(st.counts.popin, 0)
end

function T.a_car_appearing_close_is_a_pop_in_and_gets_recycled_once_away()
  local st = aiwatch.new()
  aiwatch.observe(st, 0, player, { car(1, 0, 900) })
  aiwatch.observe(st, 0.5, player, { car(1, 0, 915), car(2, 3, 60) })
  H.eq(st.counts.popin, 1)
  -- Still close: held, not yet moved (moving it now would be another pop).
  local acts = aiwatch.observe(st, 1.0, player, { car(1, 0, 930), car(2, 3, 75) })
  H.eq(#acts, 0)
  -- Now 160 m away.
  acts = aiwatch.observe(st, 1.5, { x = 0, y = -100, z = 0 }, { car(1, 0, 945), car(2, 3, 60) })
  H.eq(#acts, 1); H.eq(acts[1].id, 2); H.eq(acts[1].why, "popin")
end

function T.a_far_appearance_is_normal()
  local st = aiwatch.new()
  aiwatch.observe(st, 0, player, {})
  aiwatch.observe(st, 0.5, player, { car(5, 0, 600) })
  H.eq(st.counts.popin, 0)
end

function T.teleporting_close_counts_as_a_pop_in()
  local st = aiwatch.new()
  aiwatch.observe(st, 0, player, { car(1, 0, 900) })
  aiwatch.observe(st, 0.5, player, { car(1, 0, -80) })
  H.eq(st.counts.popin, 1)
end

function T.vanishing_close_is_a_pop_out()
  local st = aiwatch.new()
  aiwatch.observe(st, 0, player, { car(1, 0, 70), car(2, 0, 900) })
  aiwatch.observe(st, 0.5, player, {})
  H.eq(st.counts.popout, 1)
end

function T.a_u_turn_at_speed_is_caught()
  local st = aiwatch.new()
  local t = 0
  -- Northbound at 30 m/s, then it swings round to southbound over 6 s.
  local y = 400
  for _ = 1, 10 do t = t + 0.5; y = y + 15; aiwatch.observe(st, t, player, { car(1, 0, y, 0, 30) }) end
  for k = 1, 12 do
    t = t + 0.5
    local a = math.rad(15 * k)
    aiwatch.observe(st, t, player, { car(1, 10 * math.sin(a), y, 8 * math.sin(a), 8 * math.cos(a)) })
  end
  H.eq(st.counts.uturn, 1)
end

function T.turning_a_corner_slowly_is_not_a_u_turn()
  local st = aiwatch.new()
  local t = 0
  for k = 0, 12 do
    t = t + 0.5
    local a = math.rad(15 * k)
    aiwatch.observe(st, t, player, { car(1, 300, 300, 8 * math.sin(a), 8 * math.cos(a)) })
  end
  H.eq(st.counts.uturn, 0, "never fast: a town street")
end

function T.leaving_the_highway_for_a_stub_is_an_exit()
  local st = aiwatch.new()
  aiwatch.observe(st, 0, player, { car(1, 0, 400, 0, 30, { major = true }) })
  aiwatch.observe(st, 0.5, player, { car(1, 0, 415, 0, 30, { major = true }) })
  -- 425 m away already, so it is recycled straight away.
  local acts = aiwatch.observe(st, 1.0, player, { car(1, 5, 425, 5, 20, { major = false, stub = true }) })
  H.eq(st.counts.exit, 1)
  H.eq(#acts, 1); H.eq(acts[1].why, "exit")
end

function T.a_normal_exit_ramp_is_fine()
  local st = aiwatch.new()
  aiwatch.observe(st, 0, player, { car(1, 0, 400, 0, 30, { major = true }) })
  aiwatch.observe(st, 0.5, player, { car(1, 5, 415, 5, 25, { major = false, stub = false }) })
  H.eq(st.counts.exit, 0)
end

function T.recycled_cars_are_forgiven()
  local st = aiwatch.new()
  aiwatch.observe(st, 0, player, { car(1, 0, 900) })
  aiwatch.observe(st, 0.5, player, { car(1, 0, 900), car(2, 0, 50) })
  local acts = aiwatch.observe(st, 1, { x = 0, y = -200, z = 0 }, { car(1, 0, 900), car(2, 0, 50) })
  H.eq(#acts, 1)
  -- The game moved car 2 far away (or BeamNG respawned it right here): not a new pop-in.
  local moved = { car(1, 0, 900), car(2, 0, -120) }
  aiwatch.forgive(st, moved)
  aiwatch.observe(st, 1.5, player, moved)
  H.eq(st.counts.popin, 1)
end

function T.summary_rates()
  local st = aiwatch.new()
  st.counts.uturn = 3
  H.near(aiwatch.summary(st, 2).uturnPerHour, 1.5, 1e-9)
end

return T
