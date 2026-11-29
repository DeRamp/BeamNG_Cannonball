-- Small deterministic random numbers whose state is a plain number, so it
-- saves with the run and a resumed run rolls the same dice. Pure Lua.
local M = {}

-- Park-Miller minimal standard generator.
local A, MOD = 16807, 2147483647

function M.seed(text)
  local h = 0
  for i = 1, #tostring(text) do h = (h * 31 + tostring(text):byte(i)) % MOD end
  if h == 0 then h = 1 end
  return h
end

-- Returns a float in [0, 1) and the new state.
function M.next(state)
  state = (A * state) % MOD
  return (state - 1) / (MOD - 1), state
end

-- Keep the state in a table field: rng.roll(t, "rng").
function M.roll(t, key)
  key = key or "rng"
  local v
  v, t[key] = M.next(t[key] or 1)
  return v
end

return M
