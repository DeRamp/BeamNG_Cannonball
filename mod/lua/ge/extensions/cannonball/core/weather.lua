-- Weather effects (GDD section 7.7). Pure Lua.
-- Input: BeamNG.Earth's api.weather() {rain, snow, code, tempC, visibilityM}.
-- Output: smoothed factors the other systems use (traffic speed, police,
-- thermal camera) and a short HUD text. Earth already draws the weather.

local M = {}

M.SMOOTH = 0.02 -- per second; weather changes gradually

function M.target(wx)
  wx = wx or {}
  local rain, snow = wx.rain or 0, wx.snow or 0
  local vis = wx.visibilityM or 20000
  return {
    grip = 1 - 0.15 * rain - 0.4 * snow,
    trafficSpeed = 1 - 0.12 * rain - 0.35 * snow,
    traffic = 1 - 0.1 * rain - 0.3 * snow,
    police = 1 - 0.3 * rain - 0.5 * snow,           -- fewer speed traps out in bad weather
    visibility = math.max(0.05, math.min(1, vis / 10000)),
    hot = (wx.tempC or 15) > 30,
  }
end

function M.smooth(cur, target, dt)
  if not cur then return target end
  local k = math.min(1, M.SMOOTH * (dt or 1))
  local out = {}
  for key, v in pairs(target) do
    if type(v) == "number" and type(cur[key]) == "number" then out[key] = cur[key] + (v - cur[key]) * k
    else out[key] = v end
  end
  return out
end

function M.text(wx)
  if not wx then return nil end
  local parts = {}
  if (wx.snow or 0) > 0.05 then parts[#parts + 1] = "snow"
  elseif (wx.rain or 0) > 0.05 then parts[#parts + 1] = "rain" end
  if wx.visibilityM and wx.visibilityM < 2000 then parts[#parts + 1] = "fog" end
  if wx.tempC then parts[#parts + 1] = string.format("%.0f C", wx.tempC) end
  return table.concat(parts, ", ")
end

-- As a core/run system ("weather"): reads sample.wx, keeps smoothed factors.
function M.init(run) run.sys.weather = { factors = M.target(nil) } end

function M.tick(run, _, dt, sample)
  local s = run.sys.weather
  if sample.wx then
    s.factors = M.smooth(s.factors, M.target(sample.wx), dt)
    s.text = M.text(sample.wx)
  end
end

return M
