-- Heatmap along the route from the telemetry log (GDD 9.6). Pure Lua.
-- Bins of `binM` metres of driving: average and top speed, time spent, and
-- events (crashes, police) in each.

local M = {}

M.BIN = 1609.344

-- rows: telemetry rows {t, d, spd, lat, lon}; events: {type, t}.
function M.build(rows, events, binM)
  binM = binM or M.BIN
  local bins = {}
  local function bin(d)
    local i = math.floor((d or 0) / binM) + 1
    local b = bins[i]
    if not b then
      b = { index = i, from = (i - 1) * binM, n = 0, sum = 0, top = 0, time = 0, crashes = 0, police = 0 }
      bins[i] = b
    end
    return b
  end
  local prevT
  local byTime = {}
  for _, r in ipairs(rows) do
    local b = bin(r.d)
    if not b.lat then b.lat, b.lon = r.lat, r.lon end
    b.n = b.n + 1
    b.sum = b.sum + (r.spd or 0)
    b.top = math.max(b.top, r.spd or 0)
    if prevT then b.time = b.time + (r.t - prevT) end
    prevT = r.t
    byTime[#byTime + 1] = { t = r.t, b = b }
  end
  for _, ev in ipairs(events or {}) do
    -- the bin the car was in at the event's time
    local hit
    for _, x in ipairs(byTime) do if x.t <= ev.t then hit = x.b else break end end
    if hit then
      if ev.type == "crash" then hit.crashes = hit.crashes + 1 end
      if ev.type == "police_stop" or ev.type == "pursuit_started" or ev.type == "arrested" then
        hit.police = hit.police + 1
      end
    end
  end
  local out = {}
  for _, b in pairs(bins) do
    b.avg = b.n > 0 and b.sum / b.n or 0
    out[#out + 1] = b
  end
  table.sort(out, function(a, b) return a.index < b.index end)
  return out
end

return M
