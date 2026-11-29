-- BeamNG Cannonball: "Report a bug" support.
--
-- Loaded in game as the GE extension `cannonball_report`.
-- buildIssueUrl() is pure Lua and covered by tests/test_report.lua.
-- collectContext() and openReport() talk to the game and are guarded with
-- pcall, so a missing game API gives "unknown" instead of an error.
--
-- The player needs no token: we only build a prefilled
-- https://github.com/<repo>/issues/new?template=bug.yml&... URL and open it
-- in their browser. Nothing is sent until they press Submit on GitHub.

local M = {}

M.MOD_VERSION = "0.0.1-dev" -- single source of the mod version for now
M.REPO_URL = "https://github.com/DeRamp/BeamNG_Cannonball"
M.TEMPLATE = "bug.yml"
M.MAX_URL_LENGTH = 7000 -- GitHub and browsers cope with ~8k; leave headroom
M.MAX_LOG_LINES = 30
M.RING_SIZE = 100

local ring = {} -- our own recent log lines, used if beamng.log can't be read

-- Percent-encode everything except RFC 3986 unreserved characters.
function M.urlencode(s)
  if s == nil then s = "" end
  return (tostring(s):gsub("[^%w%-%._~]", function(c)
    return string.format("%%%02X", c:byte())
  end))
end

-- Strip things that identify the player's PC (user names in paths).
function M.sanitize(line)
  line = tostring(line)
  line = line:gsub("([A-Za-z]:[/\\][Uu]sers[/\\])[^/\\%s]+", "%1<user>")
  line = line:gsub("(/home/)[^/%s]+", "%1<user>")
  line = line:gsub("(/Users/)[^/%s]+", "%1<user>")
  return line
end

-- Record a line in the mod's own ring buffer and in the game log.
function M.log(level, msg)
  level = level or "I"
  ring[#ring + 1] = string.format("%s|cannonball|%s", level, tostring(msg))
  if #ring > M.RING_SIZE then table.remove(ring, 1) end
  local gameLog = rawget(_G, "log")
  if type(gameLog) == "function" then pcall(gameLog, level, "cannonball", tostring(msg)) end
end

function M.ringLines()
  local out = {}
  for i = 1, #ring do out[i] = ring[i] end
  return out
end

function M.clearRing() ring = {} end

-- Last `n` non-empty lines of a text blob, or of an array of lines.
function M.tailLines(text, n)
  local lines = {}
  if type(text) == "table" then
    lines = text
  else
    for line in tostring(text or ""):gmatch("[^\r\n]+") do lines[#lines + 1] = line end
  end
  local out = {}
  for i = math.max(1, #lines - n + 1), #lines do out[#out + 1] = lines[i] end
  return out
end

-- Build the prefilled new-issue URL.
-- ctx fields (all optional): title, reporter, modVersion, gameVersion,
-- earthVersion, map, vehicle, logLines (array of strings).
-- Query keys match the field ids in .github/ISSUE_TEMPLATE/bug.yml. Issue
-- forms prefill from field ids; a `body=` parameter is ignored by forms.
function M.buildIssueUrl(ctx)
  ctx = ctx or {}
  local lines = {}
  for i, l in ipairs(ctx.logLines or {}) do lines[i] = M.sanitize(l) end

  local title = ctx.title or ("[Bug] " .. (ctx.map or "unknown map") .. ": ")

  local function assemble(logLines, trimmed)
    local logText = table.concat(logLines, "\n")
    if trimmed then logText = "(older lines trimmed to fit the link)\n" .. logText end
    local params = {
      { "template", M.TEMPLATE },
      { "title", title },
      { "reporter", ctx.reporter },
      { "what-happened", ctx.whatHappened },
      { "expected", ctx.expected },
      { "steps", ctx.steps },
      { "mod-version", ctx.modVersion or M.MOD_VERSION },
      { "game-version", ctx.gameVersion or "unknown" },
      { "earth-version", ctx.earthVersion or "unknown" },
      { "map", ctx.map or "unknown" },
      { "vehicle", ctx.vehicle or "unknown" },
      { "logs", logText },
    }
    local parts = {}
    for _, kv in ipairs(params) do
      if kv[2] ~= nil and kv[2] ~= "" then
        parts[#parts + 1] = kv[1] .. "=" .. M.urlencode(kv[2])
      end
    end
    return M.REPO_URL .. "/issues/new?" .. table.concat(parts, "&")
  end

  local url = assemble(lines, false)
  while #url > M.MAX_URL_LENGTH and #lines > 0 do
    table.remove(lines, 1)
    url = assemble(lines, true)
  end
  return url
end

-- ---------------------------------------------------------------------------
-- Game side (not covered by unit tests; verify in game)
-- ---------------------------------------------------------------------------

local function safe(fn)
  local ok, v = pcall(fn)
  if ok and v ~= nil and v ~= "" then return tostring(v) end
  return nil
end

local function g(name) return rawget(_G, name) end

function M.recentLogLines()
  local readFile = g("readFile")
  local text = type(readFile) == "function" and safe(function() return readFile("beamng.log") end)
  if text then return M.tailLines(text, M.MAX_LOG_LINES) end
  return M.tailLines(M.ringLines(), M.MAX_LOG_LINES)
end

function M.collectContext()
  local ctx = {}
  ctx.modVersion = M.MOD_VERSION
  ctx.gameVersion = safe(function() return g("beamng_versiond") end)
    or safe(function() return g("beamng_versionb") end)
  ctx.earthVersion = safe(function()
    local api = g("beamngEarth_api")
    if type(api) ~= "table" then return nil end
    -- earthVersion() is the app's version; version() is only the API's.
    local v = api.earthVersion or api.version
    if type(v) == "function" then v = v() end
    return v
  end)
  ctx.map = safe(function() return g("getCurrentLevelIdentifier")() end)
  ctx.vehicle = safe(function()
    local veh
    if type(g("getPlayerVehicle")) == "function" then
      veh = g("getPlayerVehicle")(0)
    elseif g("be") then
      veh = g("be"):getPlayerVehicle(0)
    end
    return veh and veh:getJBeamFilename()
  end)
  ctx.logLines = M.recentLogLines()
  return ctx
end

local function notify(msg)
  local hooks = g("guihooks")
  if type(hooks) == "table" and hooks.trigger then
    pcall(hooks.trigger, "Message", { ttl = 8, msg = msg, category = "cannonball", icon = "bug_report" })
  end
end

-- Called by the UI app's "Report a bug" button.
function M.openReport()
  local url = M.buildIssueUrl(M.collectContext())
  local open = g("openWebBrowser")
  if type(open) == "function" and pcall(open, url) then
    notify("Bug report opened in your browser. Add what happened, then press Submit.")
  else
    local clip = g("setClipboard")
    if type(clip) == "function" then pcall(clip, url) end
    notify("Couldn't open a browser. The bug report link is on your clipboard.")
  end
  M.log("I", "bug report link built (" .. #url .. " chars)")
  return url
end

-- Route glitch report (GDD 6.4): a spot from the route validator, with the
-- suggested patch, as a prefilled bug form.
function M.glitchContext(spot, patch, ctx)
  ctx = ctx or {}
  local rules = table.concat(spot.ruleList or {}, ", ")
  ctx.title = string.format("[Glitch] %s at %.5f, %.5f", spot.text or "route glitch", spot.lat or 0, spot.lon or 0)
  ctx.whatHappened = string.format(
    "Route validator found: %s (%s), severity %s, %d probes, %.1f miles into the route.\n" ..
    "Location: %.6f, %.6f\nOSM ways: %s\nSuggested patch: %s",
    spot.text or "?", rules, spot.severity or "?", spot.count or 0, (spot.from or 0) / 1609.344,
    spot.lat or 0, spot.lon or 0, table.concat((function()
      local t = {} for w in pairs(spot.wayIds or {}) do t[#t + 1] = w end table.sort(t) return t end)(), ", "),
    patch and require("cannonball/core/json").encode(patch) or "none")
  ctx.expected = "A smooth, drivable road with nothing in the lane (GDD section 6.2)."
  ctx.steps = string.format("1. Teleport to %.6f, %.6f on BeamNG.Earth.\n2. Drive the road through it at the limit.",
    spot.lat or 0, spot.lon or 0)
  return ctx
end

function M.openGlitchReport(spot, patch)
  local ctx = M.collectContext()
  M.glitchContext(spot, patch, ctx)
  local url = M.buildIssueUrl(ctx)
  local open = g("openWebBrowser")
  if type(open) == "function" and pcall(open, url) then
    notify("Glitch report opened in your browser. Add a screenshot, then press Submit.")
  else
    local clip = g("setClipboard")
    if type(clip) == "function" then pcall(clip, url) end
    notify("Couldn't open a browser. The glitch report link is on your clipboard.")
  end
  return url
end

return M
