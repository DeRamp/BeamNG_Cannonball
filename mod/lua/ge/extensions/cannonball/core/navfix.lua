-- AI road graph repairs (GDD section 7.1). Pure Lua.
--
-- BeamNG's traffic drives on a graph of road nodes. On BeamNG.Earth roads two
-- kinds of graph damage make traffic misbehave on highways:
--
--   * Gaps: a highway carriageway that stops and starts again a few metres on
--     (often where a bridge or overpass splits the road). Traffic reaching the
--     dead end turns round: the U-turns on the highway.
--   * Stubs: short dead-end roads hanging off a highway (driveways, service
--     roads, half-mapped ramps). Traffic picks them at random, then turns round.
--
-- find() looks for both; apply() joins the gaps and makes stubs nearly
-- undrivable for traffic (their drivability drops, so AI route choice skips
-- them; the player can still drive there).
--
-- Graph: { nodes = { [id] = { pos = {x, y, z}, links = { [id2] = link } } } }
-- where a link is { drivability = 0..1, oneWay = bool, inNode = id } and may be
-- stored on either of its two nodes.

local M = {}

M.DEFAULTS = {
  major = 0.75,          -- drivability of a highway-class road
  stubMax = 350,         -- m; a dead end shorter than this off a highway is a stub
  stubDrivability = 0.02,
  gapMax = 45,           -- m; dead ends closer than this, facing each other, are one road
  gapAngle = 35,         -- deg
  gapDz = 2.5,           -- m
}

local function opt(o, k) if o and o[k] ~= nil then return o[k] end return M.DEFAULTS[k] end

local function P(n)
  local p = n.pos
  return p.x or p[1], p.y or p[2], p.z or p[3] or 0
end

-- Undirected neighbours with the link record for each.
local function adjacency(g)
  local adj = {}
  for id in pairs(g.nodes) do adj[id] = {} end
  for a, n in pairs(g.nodes) do
    for b, link in pairs(n.links or {}) do
      if g.nodes[b] then
        adj[a][b] = adj[a][b] or link
        adj[b][a] = adj[b][a] or link
      end
    end
  end
  return adj
end
M.adjacency = adjacency

local function degree(adj, id)
  local n = 0
  for _ in pairs(adj[id]) do n = n + 1 end
  return n
end

local function only(adj, id)
  return next(adj[id])
end

local function len(g, a, b)
  local ax, ay, az = P(g.nodes[a])
  local bx, by, bz = P(g.nodes[b])
  return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2 + (az - bz) ^ 2)
end

local function sortedIds(t)
  local ids = {}
  for id in pairs(t) do ids[#ids + 1] = id end
  table.sort(ids, function(x, y) return tostring(x) < tostring(y) end)
  return ids
end

-- Returns { gaps = {{a, b, link}}, stubs = {{a, b}} } (edges as node pairs).
function M.find(g, o)
  local adj = adjacency(g)
  local major = opt(o, "major")
  local ends = {}
  for _, id in ipairs(sortedIds(adj)) do
    if degree(adj, id) == 1 then ends[#ends + 1] = id end
  end
  local out = { gaps = {}, stubs = {} }
  -- Gaps first: a dead end on a major road facing another one just ahead.
  local joined = {}
  local cosA = math.cos(math.rad(opt(o, "gapAngle")))
  for _, a in ipairs(ends) do
    local na, la = only(adj, a)
    if not joined[a] and (la.drivability or 0) >= major then
      local ax, ay, az = P(g.nodes[a])
      local px, py = P(g.nodes[na])
      local dx, dy = ax - px, ay - py
      local dl = math.sqrt(dx * dx + dy * dy)
      local best, bestD
      if dl > 0 then
        dx, dy = dx / dl, dy / dl
        for _, b in ipairs(ends) do
          if b ~= a and not joined[b] then
            local nb, lb = only(adj, b)
            if (lb.drivability or 0) >= major then
              local bx, by, bz = P(g.nodes[b])
              local ex, ey = bx - ax, by - ay
              local d = math.sqrt(ex * ex + ey * ey)
              if d > 0.1 and d <= opt(o, "gapMax") and math.abs(bz - az) <= opt(o, "gapDz") then
                -- B lies ahead of A, and B's road comes from the far side.
                local qx, qy = P(g.nodes[nb])
                local fx, fy = bx - qx, by - qy
                local fl = math.sqrt(fx * fx + fy * fy)
                local ahead = (ex * dx + ey * dy) / d
                local facing = fl > 0 and -((fx * dx + fy * dy) / fl) or 0
                if ahead >= cosA and facing >= cosA and (not bestD or d < bestD) then best, bestD = b, d end
              end
            end
          end
        end
      end
      if best then
        joined[a], joined[best] = true, true
        local link = { drivability = la.drivability, oneWay = la.oneWay or nil, cannonball = "gap" }
        if la.oneWay then
          -- Keep the flow direction: if traffic flows into A, it flows on from A to B.
          link.inNode = (la.inNode == na) and a or best
        end
        out.gaps[#out.gaps + 1] = { a, best, link }
      end
    end
  end
  -- Stubs: walk from each remaining dead end back to a junction.
  for _, a in ipairs(ends) do
    if not joined[a] then
      local chain, total = {}, 0
      local prev, cur = nil, a
      local minor = true
      local reached
      while true do
        local nextId, link
        for b, l in pairs(adj[cur]) do
          if b ~= prev then nextId, link = b, l break end
        end
        if not nextId then break end
        if (link.drivability or 0) >= major then minor = false break end
        chain[#chain + 1] = { cur, nextId }
        total = total + len(g, cur, nextId)
        if total > opt(o, "stubMax") then break end
        prev, cur = cur, nextId
        if degree(adj, cur) >= 3 then reached = cur break end
      end
      if minor and reached and total <= opt(o, "stubMax") then
        -- Only stubs that hang off a major road.
        local offMajor = false
        for _, l in pairs(adj[reached]) do if (l.drivability or 0) >= major then offMajor = true break end end
        if offMajor then
          for _, e in ipairs(chain) do out.stubs[#out.stubs + 1] = e end
        end
      end
    end
  end
  return out
end

local function linkOf(g, a, b)
  local na, nb = g.nodes[a], g.nodes[b]
  return (na.links and na.links[b]) or (nb.links and nb.links[a])
end

-- Apply the repairs in place. Returns counts.
function M.apply(g, fixes, o)
  local n = { gaps = 0, stubs = 0 }
  for _, e in ipairs(fixes.gaps or {}) do
    local a, b, link = e[1], e[2], e[3]
    if g.nodes[a] and g.nodes[b] and not linkOf(g, a, b) then
      g.nodes[a].links = g.nodes[a].links or {}
      g.nodes[a].links[b] = link
      n.gaps = n.gaps + 1
    end
  end
  for _, e in ipairs(fixes.stubs or {}) do
    local l = g.nodes[e[1]] and g.nodes[e[2]] and linkOf(g, e[1], e[2])
    if l and not l.cannonballStub then
      l.cannonballStub = l.drivability or 1
      l.drivability = opt(o, "stubDrivability")
      n.stubs = n.stubs + 1
    end
  end
  return n
end

-- Road class at a car's position, for the watchdog: the link it is on.
function M.roadInfo(g, a, b, o)
  local l = a and b and g.nodes[a] and g.nodes[b] and linkOf(g, a, b)
  if not l then return nil end
  return { major = not l.cannonballStub and (l.drivability or 0) >= opt(o, "major"),
    stub = l.cannonballStub ~= nil }
end

return M
