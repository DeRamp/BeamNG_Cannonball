-- Run export (GDD sections 10 and 16, M7). Plain module used by
-- cannonball_main. Builds one JSON file with everything needed to check a
-- run: summary, challenge, route, rules, every telemetry block and the
-- plausibility report. It is written to the player's own user folder only;
-- nothing is uploaded (there is no leaderboard service yet).

local json = require("cannonball/core/json")
local plausibility = require("cannonball/core/plausibility")
local geo = require("cannonball/core/geo")

local M = {}

M.FORMAT = 1

function M.build(main, run)
  local blocks = main.readTelemetry(run.id)
  local flags = {}
  for _, f in ipairs(run.clock and run.clock.flags or {}) do flags[#flags + 1] = f end
  local summary = {
    id = run.id, status = run.status, time = run.finalTime, name = run.route.name, endReason = run.endReason,
    challengeId = run.challengeId, routeId = run.routeId, preset = run.rules and run.rules.preset,
    board = main.board(), miles = geo.miles(run.stats.distance), fuelUsedL = run.stats.fuelUsed,
    penalties = run.penalties, violations = run.violations or {}, clockFlags = flags,
    car = run.car, countermeasures = run.countermeasures, modVersion = run.modVersion,
    driverTime = run.stats.driverTime, stats = run.stats, debugUsed = run.meta and run.meta.debugUsed,
    prep = run.prep,
  }
  local file = {
    format = M.FORMAT, kind = "cannonball-run", summary = summary, challenge = run.route.challenge,
    route = { name = run.route.name, points = run.route.points, settings = run.route.settings },
    rules = run.rules, blocks = blocks,
  }
  file.check = plausibility.check(file)
  return file
end

function M.write(main, run)
  local file = M.build(main, run)
  local path = string.format("%s/exports/cannonball_%s.json", main.env.storage.ROOT, run.id)
  main.env.storage.write(path, json.encode(file))
  return path, file
end

return M
