local patches = require("cannonball/core/patches")
local H = require("helpers")
local T = {}

local function p(o)
  local base = { fixType = "smooth", source = "auto", osmWayId = 42,
    bbox = { minLat = 40, maxLat = 40.001, minLon = -100.001, maxLon = -100 }, params = {} }
  for k, v in pairs(o or {}) do base[k] = v end
  return base
end

function T.validate()
  H.truthy(patches.validate(p()))
  H.falsy(patches.validate(p({ fixType = "teleport" })))
  H.falsy(patches.validate(p({ source = "internet" })))
  H.falsy(patches.validate(p({ bbox = { minLat = 41, maxLat = 40, minLon = 0, maxLon = 1 } })))
  H.falsy(patches.validate(p({ bbox = { minLat = 40, maxLat = 41, minLon = 0, maxLon = 1 } })), "too big")
  H.falsy(patches.validate(p({ fixType = "raise", params = { metres = 50 } })))
  H.truthy(patches.validate(p({ fixType = "raise", params = { metres = 0.5 } })))
end

function T.merge_later_sources_win()
  local shared = { p({ source = "shared", id = "a", params = { from = "shared" } }) }
  local auto = { p({ source = "auto", id = "b", params = { from = "auto" } }) }
  local manual = { p({ source = "manual", id = "c", params = { from = "manual" } }), p({ fixType = "nope" }) }
  local merged, skipped = patches.merge({ manual, shared, auto })
  H.eq(#merged, 1); H.eq(merged[1].params.from, "manual"); H.eq(#skipped, 1)
end

function T.merge_keeps_different_fixes()
  local merged = patches.merge({ { p(), p({ fixType = "clear_collision" }), p({ osmWayId = 43 }) } })
  H.eq(#merged, 3)
end

function T.lookup_by_point()
  local list = { p(), p({ bbox = { minLat = 30, maxLat = 30.001, minLon = -90, maxLon = -89.999 } }) }
  H.eq(#patches.at(list, 40.0005, -100.0005), 1)
  H.eq(#patches.at(list, 0, 0), 0)
end

function T.suggest_from_spot()
  local spot = { lat = 40, lon = -100, ruleList = { "bump", "clearance" }, wayIds = { ["7"] = true }, text = "x" }
  local s = patches.suggest(spot, "1.8.2", "0.0.1")
  H.eq(s.fixType, "clear_collision"); H.eq(s.osmWayId, 7); H.eq(s.status, "pending_hook")
  H.truthy(patches.validate(s))
  H.eq(#s.id, 12)
end

function T.file_round_trip()
  local text = patches.encodeFile({ p() })
  local back = assert(patches.decodeFile(text))
  H.eq(#back, 1); H.eq(back[1].osmWayId, 42)
  H.eq(patches.decodeFile('{"format":9}'), nil)
  H.eq(patches.encodeFile({}), '{"format":1,"patches":[]}')
end

function T.shipped_shared_patch_file_is_valid()
  local f = io.open("mod/data/cannonball/patches/shared.json", "rb")
  H.truthy(f, "shared patch file exists")
  local list = assert(patches.decodeFile(f:read("*a")))
  f:close()
  for _, x in ipairs(list) do H.truthy(patches.validate(x)); H.eq(x.source, "shared") end
end

return T
