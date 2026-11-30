local telemetry = require("cannonball/core/telemetry")
local runCore = require("cannonball/core/run")
local route = require("cannonball/core/route")
local challenge = require("cannonball/core/challenge")
local rules = require("cannonball/core/rules")
local geo = require("cannonball/core/geo")
local json = require("cannonball/core/json")
local H = require("helpers")
local T = {}

runCore.registerSystem("telemetry", telemetry)

local function drive(seconds)
  local r = route.new(challenge.builtin("c2c"))
  local run = assert(runCore.create(r, { now = 0, id = "tl", rules = rules.resolve("standard"), modVersion = "x",
    car = { fingerprint = "abc", class = "ranked" } }))
  local p = geo.offset(r.challenge.start, 270, 1000)
  for t = 0, seconds do runCore.tick(run, t, 1, { lat = p.lat, lon = p.lon, speed = 30, fuelL = 50, damage = 0,
    state = "NY" }) end
  return run
end

function T.header_and_blocks_chain()
  local run = drive(150)
  local blocks = telemetry.take(run)
  H.eq(blocks[1].kind, "header"); H.eq(blocks[1].car, "abc"); H.eq(blocks[1].preset, "standard")
  H.eq(#blocks, 3, "header + 2 full minutes")
  H.eq(#blocks[2].rows, 60)
  H.truthy(telemetry.verify(blocks))
  H.truthy(H.find(blocks[2].events, "started"))
  H.eq(#telemetry.take(run), 0, "taken once")
  local last = telemetry.flush(run, 151)
  H.eq(last.n, 3); H.eq(last.prev, blocks[3].hash)
end

function T.tampering_is_detected()
  local run = drive(130)
  local blocks = json.decode(json.encode(telemetry.take(run)))
  H.truthy(telemetry.verify(blocks))
  blocks[2].rows[5].spd = 99
  local ok, why = telemetry.verify(blocks)
  H.falsy(ok); H.has(why, "changed")
  local blocks2 = json.decode(json.encode(blocks)); blocks2[2].rows[5].spd = 30
  table.remove(blocks2, 2)
  H.falsy(telemetry.verify(blocks2))
end

function T.rows_once_a_second()
  local run = drive(30)
  H.eq(run.sys.telemetry.total, 31) -- ticks at t = 0..30
end

return T
