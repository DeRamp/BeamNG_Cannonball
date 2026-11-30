-- Optional 10 Hz pose ghost (GDD 9.6), default off. Pure Lua.
-- Samples are delta-encoded integers (1e-6 degrees, 0.1 m/s, 0.1 degree), so
-- a 30-hour run stays around 10 MB. A ghost is a pose track, not a replay.

local M = {}

M.HZ = 10

function M.new() return { t0 = nil, last = nil, deltas = {}, n = 0 } end

local function q(s, t0)
  return { math.floor((s.t - t0) * 10 + 0.5), math.floor(s.lat * 1e6 + 0.5), math.floor(s.lon * 1e6 + 0.5),
    math.floor((s.speed or 0) * 10 + 0.5), math.floor((s.heading or 0) * 10 + 0.5) }
end

function M.add(g, s)
  g.t0 = g.t0 or s.t
  local cur = q(s, g.t0)
  local prev = g.last or { 0, 0, 0, 0, 0 }
  g.deltas[#g.deltas + 1] = string.format("%d,%d,%d,%d,%d", cur[1] - prev[1], cur[2] - prev[2], cur[3] - prev[3],
    cur[4] - prev[4], cur[5] - prev[5])
  g.last = cur
  g.n = g.n + 1
end

function M.encode(g) return string.format("%s\n%s", tostring(g.t0 or 0), table.concat(g.deltas, ";")) end

function M.decode(text)
  local t0, body = text:match("^([^\n]*)\n(.*)$")
  t0 = tonumber(t0) or 0
  local acc = { 0, 0, 0, 0, 0 }
  local out = {}
  for rec in (body or ""):gmatch("[^;]+") do
    local i = 0
    for v in rec:gmatch("-?%d+") do i = i + 1; acc[i] = acc[i] + tonumber(v) end
    out[#out + 1] = { t = t0 + acc[1] / 10, lat = acc[2] / 1e6, lon = acc[3] / 1e6, speed = acc[4] / 10,
      heading = acc[5] / 10 }
  end
  return out
end

-- Pose at time t (linear between samples).
function M.at(samples, t)
  if #samples == 0 then return nil end
  if t <= samples[1].t then return samples[1] end
  for i = 2, #samples do
    local a, b = samples[i - 1], samples[i]
    if b.t >= t then
      local k = (t - a.t) / math.max(1e-6, b.t - a.t)
      return { t = t, lat = a.lat + (b.lat - a.lat) * k, lon = a.lon + (b.lon - a.lon) * k,
        speed = a.speed + (b.speed - a.speed) * k, heading = b.heading }
    end
  end
  return samples[#samples]
end

return M
