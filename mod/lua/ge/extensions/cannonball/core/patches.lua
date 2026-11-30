-- Patch layer (GDD sections 2.4 and 6.3). Pure Lua.
--
-- A patch is a per-location fix: { id, osmWayId, bbox, fixType, params,
-- source, version }. Sources apply in order: shared (shipped with the mod),
-- auto (made by the validator for this route), manual (made in the glitch
-- inspector). A later source replaces an earlier patch for the same way and
-- fix type.
--
-- "smooth" fixes with params.plates are applied today: cannonball_roadfix lays
-- collision plates on top of the road (core/surface.lua). The other fix types
-- need to change or remove BeamNG.Earth's own objects, which an add-on can't do
-- until Earth has a "block built" hook (GDD 17, open question 1); they are
-- recorded, shown, and can be sent upstream.

local json = require("cannonball/core/json")
local sha = require("cannonball/core/sha256")

local M = {}

M.FORMAT = 1
M.SOURCES = { shared = 1, auto = 2, manual = 3 }
M.FIX_TYPES = {
  smooth = "Smooth the road surface over a stretch",
  raise = "Raise the road (params.metres)",
  lower = "Lower the road (params.metres)",
  force_deck = "Force a bridge deck with collision",
  clear_collision = "Remove collision over or in the road",
  add_navgraph_link = "Add a navgraph link between two points",
  speed_limit = "Set a speed limit (params.mph)",
}

-- Which fix a validator rule suggests.
M.SUGGEST = {
  hole = "force_deck", bridge_deck = "force_deck", step = "smooth", bump = "smooth", slope = "smooth",
  clearance = "clear_collision", low_overpass = "clear_collision", lane = "clear_collision", buried = "raise", floating = "lower",
  no_limit = "speed_limit",
}

function M.validate(p)
  local errs = {}
  if type(p) ~= "table" then return false, { "not a patch" } end
  if not M.FIX_TYPES[p.fixType] then errs[#errs + 1] = "unknown fixType " .. tostring(p.fixType) end
  if not M.SOURCES[p.source] then errs[#errs + 1] = "unknown source " .. tostring(p.source) end
  local b = p.bbox
  if type(b) ~= "table" or type(b.minLat) ~= "number" or type(b.maxLat) ~= "number"
    or type(b.minLon) ~= "number" or type(b.maxLon) ~= "number" then
    errs[#errs + 1] = "bbox needs minLat, maxLat, minLon, maxLon"
  elseif b.minLat > b.maxLat or b.minLon > b.maxLon then
    errs[#errs + 1] = "bbox min is greater than max"
  elseif (b.maxLat - b.minLat) > 0.05 or (b.maxLon - b.minLon) > 0.05 then
    errs[#errs + 1] = "bbox is too big for one patch (over ~5 km)"
  end
  if p.params and p.params.plates ~= nil then
    if type(p.params.plates) ~= "table" or #p.params.plates == 0 or #p.params.plates > 400 then
      errs[#errs + 1] = "params.plates must be a list of 1 to 400 plates"
    else
      for i, pl in ipairs(p.params.plates) do
        for _, k in ipairs({ "lat0", "lon0", "lat1", "lon1", "z0", "z1", "width", "thickness" }) do
          if type(pl[k]) ~= "number" then errs[#errs + 1] = "plate " .. i .. " needs " .. k; break end
        end
      end
    end
  end
  if (p.fixType == "raise" or p.fixType == "lower") then
    local m = p.params and p.params.metres
    if type(m) ~= "number" or m <= 0 or m > 10 then errs[#errs + 1] = "params.metres must be 0 to 10" end
  end
  return #errs == 0, errs
end

local function key(p) return tostring(p.osmWayId or "") .. "|" .. p.fixType .. "|" ..
  (p.osmWayId and "" or string.format("%.4f,%.4f", p.bbox.minLat, p.bbox.minLon)) end

-- Merge patch lists in source order. Invalid patches are skipped and reported.
function M.merge(lists)
  local all, skipped = {}, {}
  for _, list in ipairs(lists) do
    for _, p in ipairs(list) do
      local ok, errs = M.validate(p)
      if ok then all[#all + 1] = p else skipped[#skipped + 1] = { patch = p, errors = errs } end
    end
  end
  table.sort(all, function(a, b)
    local sa, sb = M.SOURCES[a.source], M.SOURCES[b.source]
    if sa ~= sb then return sa < sb end
    return (a.id or "") < (b.id or "")
  end)
  local byKey, order = {}, {}
  for _, p in ipairs(all) do
    local k = key(p)
    if not byKey[k] then order[#order + 1] = k end
    byKey[k] = p
  end
  local out = {}
  for _, k in ipairs(order) do out[#out + 1] = byKey[k] end
  return out, skipped
end

-- Patches whose bbox contains a point.
function M.at(patches, lat, lon)
  local out = {}
  for _, p in ipairs(patches) do
    local b = p.bbox
    if lat >= b.minLat and lat <= b.maxLat and lon >= b.minLon and lon <= b.maxLon then out[#out + 1] = p end
  end
  return out
end

-- A suggested patch for a validator spot.
function M.suggest(spot, earthVersion, modVersion)
  local worstRule
  for _, r in ipairs(spot.ruleList or {}) do
    if not worstRule or r == "hole" or r == "step" or r == "clearance" then worstRule = r end
  end
  local fix = M.SUGGEST[worstRule or ""] or "smooth"
  local pad = 0.0005 -- ~50 m
  local ways = {}
  for w in pairs(spot.wayIds or {}) do ways[#ways + 1] = w end
  table.sort(ways)
  local way = ways[1] and (tonumber(ways[1]) or ways[1]) or nil
  local p = {
    osmWayId = way, fixType = fix, source = "auto",
    bbox = { minLat = spot.lat - pad, maxLat = spot.lat + pad, minLon = spot.lon - pad, maxLon = spot.lon + pad },
    params = (fix == "raise" or fix == "lower") and { metres = 0.5 } or {},
    version = { earth = earthVersion, mod = modVersion },
    reason = spot.text, status = "pending_hook",
  }
  p.id = sha.short("patch:" .. json.encode({ p.osmWayId or "", p.fixType, p.bbox }), 12)
  return p
end

function M.encodeFile(patches)
  return json.encode({ format = M.FORMAT, patches = json.array(patches) })
end

function M.decodeFile(text)
  local d, err = json.tryDecode(text)
  if not d then return nil, err end
  if d.format ~= M.FORMAT then return nil, "patch file format " .. tostring(d.format) .. " not supported" end
  return d.patches or {}
end

return M
