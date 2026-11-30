local report = require("cannonball/report")

local function eq(a, b, msg)
  if a ~= b then
    error((msg or "not equal") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2)
  end
end

local function has(s, sub, msg)
  if not s:find(sub, 1, true) then
    error((msg or "missing substring") .. ": " .. sub, 2)
  end
end

local function urldecode(s)
  return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

-- Parse "a=1&b=2" after the "?" into a table.
local function query(url)
  local q = {}
  for k, v in url:match("%?(.*)$"):gmatch("([^&=]+)=([^&]*)") do q[k] = urldecode(v) end
  return q
end

-- Install fake game globals for one test, then restore them.
local function withGlobals(fakes, fn)
  local saved = {}
  for k, v in pairs(fakes) do saved[k] = rawget(_G, k); rawset(_G, k, v) end
  local ok, err = pcall(fn)
  for k in pairs(fakes) do rawset(_G, k, saved[k]) end
  if not ok then error(err, 0) end
end

local T = {}

function T.urlencode_keeps_unreserved()
  eq(report.urlencode("aZ09-._~"), "aZ09-._~")
end

function T.urlencode_escapes_reserved_and_spaces()
  eq(report.urlencode("a b&c=d/e?#"), "a%20b%26c%3Dd%2Fe%3F%23")
  eq(report.urlencode("line1\nline2"), "line1%0Aline2")
  eq(report.urlencode(nil), "")
end

function T.urlencode_escapes_utf8_bytes()
  eq(report.urlencode("é"), "%C3%A9")
end

function T.url_targets_bug_form_and_fills_fields()
  local url = report.buildIssueUrl({
    reporter = "RoadRunner99",
    modVersion = "0.1.0",
    gameVersion = "0.36.4",
    earthVersion = "1.6.3",
    map = "beamng_earth",
    vehicle = "etk800",
    logLines = { "I|a|one", "E|b|two & three" },
  })
  has(url, "https://github.com/DeRamp/BeamNG_Cannonball/issues/new?template=bug.yml&")
  local q = query(url)
  eq(q.template, "bug.yml")
  eq(q.reporter, "RoadRunner99")
  eq(q["mod-version"], "0.1.0")
  eq(q["game-version"], "0.36.4")
  eq(q["earth-version"], "1.6.3")
  eq(q.map, "beamng_earth")
  eq(q.vehicle, "etk800")
  eq(q.logs, "I|a|one\nE|b|two & three")
  has(q.title, "[Bug] beamng_earth")
end

function T.missing_context_uses_unknown_and_mod_version()
  local q = query(report.buildIssueUrl({}))
  eq(q["mod-version"], report.MOD_VERSION)
  eq(q["game-version"], "unknown")
  eq(q.map, "unknown")
  eq(q.reporter, nil, "empty reporter is left out")
  eq(q.logs, nil, "empty logs are left out")
end

function T.long_logs_are_trimmed_oldest_first()
  local lines = {}
  for i = 1, 400 do lines[i] = string.format("line %03d %s", i, string.rep("x", 40)) end
  local url = report.buildIssueUrl({ logLines = lines })
  assert(#url <= report.MAX_URL_LENGTH, "url too long: " .. #url)
  local q = query(url)
  has(q.logs, "(older lines trimmed to fit the link)")
  has(q.logs, "line 400")
  assert(not q.logs:find("line 001", 1, true), "oldest line should be dropped")
end

function T.sanitize_removes_user_names()
  eq(report.sanitize([[C:\Users\Aidan\AppData\Local\BeamNG.drive]]), [[C:\Users\<user>\AppData\Local\BeamNG.drive]])
  eq(report.sanitize("C:/Users/Bob/Documents"), "C:/Users/<user>/Documents")
  eq(report.sanitize("/home/alice/.local"), "/home/<user>/.local")
end

function T.log_lines_in_url_are_sanitized()
  local q = query(report.buildIssueUrl({ logLines = { "loading C:/Users/Bob/mods/x.zip" } }))
  eq(q.logs, "loading C:/Users/<user>/mods/x.zip")
end

function T.tail_lines()
  local t = report.tailLines("a\nb\r\n\nc\nd", 2)
  eq(#t, 2); eq(t[1], "c"); eq(t[2], "d")
  eq(#report.tailLines({ "x" }, 5), 1)
end

function T.ring_buffer_is_bounded()
  report.clearRing()
  for i = 1, report.RING_SIZE + 10 do report.log("I", "msg " .. i) end
  local r = report.ringLines()
  eq(#r, report.RING_SIZE)
  eq(r[#r], "I|cannonball|msg " .. (report.RING_SIZE + 10))
  report.clearRing()
end

function T.collect_context_reads_game_globals()
  local fakeVeh = { getJBeamFilename = function() return "pickup" end }
  withGlobals({
    beamng_versiond = "0.36.4.0",
    getCurrentLevelIdentifier = function() return "beamng_earth" end,
    getPlayerVehicle = function() return fakeVeh end,
    beamngEarth_api = { version = function() return "1.6.3" end },
    readFile = function() return "l1\nl2\nl3" end,
  }, function()
    local ctx = report.collectContext()
    eq(ctx.gameVersion, "0.36.4.0")
    eq(ctx.map, "beamng_earth")
    eq(ctx.vehicle, "pickup")
    eq(ctx.earthVersion, "1.6.3")
    eq(#ctx.logLines, 3)
  end)
end

function T.collect_context_survives_missing_or_broken_apis()
  withGlobals({
    getCurrentLevelIdentifier = function() error("no level") end,
    readFile = function() error("no file") end,
  }, function()
    report.clearRing()
    report.log("W", "fallback line")
    local ctx = report.collectContext()
    eq(ctx.map, nil)
    eq(ctx.vehicle, nil)
    eq(ctx.logLines[#ctx.logLines], "W|cannonball|fallback line")
    report.clearRing()
  end)
end

function T.open_report_uses_browser()
  local opened
  withGlobals({ openWebBrowser = function(u) opened = u end }, function()
    local url = report.openReport()
    eq(opened, url)
  end)
end

function T.open_report_falls_back_to_clipboard()
  local clip
  withGlobals({
    openWebBrowser = function() error("no browser") end,
    setClipboard = function(u) clip = u end,
  }, function()
    local url = report.openReport()
    eq(clip, url)
  end)
end

function T.glitch_report_fills_the_form()
  local spot = { text = "Sudden step", ruleList = { "step" }, severity = "blocking", count = 3, from = 16093.44,
    lat = 40.123456, lon = -99.5, wayIds = { ["99"] = true } }
  local ctx = report.glitchContext(spot, { fixType = "smooth" }, { modVersion = "0.1" })
  local q = query(report.buildIssueUrl(ctx))
  has(q.title, "[Glitch] Sudden step at 40.12346")
  has(q["what-happened"], "10.0 miles into the route")
  has(q["what-happened"], "OSM ways: 99")
  has(q["what-happened"], '"fixType":"smooth"')
  has(q.steps, "Teleport to 40.123456")
  eq(q.expected ~= nil, true)
end

function T.earth_app_version_is_preferred()
  withGlobals({ beamngEarth_api = { version = function() return 1 end, earthVersion = function() return "1.8.2" end } },
    function() eq(report.collectContext().earthVersion, "1.8.2") end)
end

return T
