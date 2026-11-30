local navfix = require("cannonball/core/navfix")
local H = require("helpers")
local T = {}

-- A graph builder: node(id, x, y), link(a, b, drivability, oneWay, inNode).
local function graph()
  local g = { nodes = {} }
  local function node(id, x, y, z) g.nodes[id] = { pos = { x = x, y = y, z = z or 0 }, links = {} } end
  local function link(a, b, d, oneWay, inNode)
    g.nodes[a].links[b] = { drivability = d, oneWay = oneWay, inNode = inNode }
  end
  return g, node, link
end

-- A northbound one-way carriageway broken at y = 500..520, with a 100 m
-- driveway stub off it at y = 200, and a long side road off it at y = 800.
local function highway()
  local g, node, link = graph()
  for i = 0, 5 do node("s" .. i, 0, i * 100) end         -- south part: y 0..500
  for i = 0, 5 do node("n" .. i, 0, 520 + i * 100) end   -- north part: y 520..1020
  for i = 1, 5 do link("s" .. (i - 1), "s" .. i, 1, true, "s" .. (i - 1)) end
  for i = 1, 5 do link("n" .. (i - 1), "n" .. i, 1, true, "n" .. (i - 1)) end
  node("d1", 50, 200); node("d2", 100, 200)              -- driveway off s2
  link("s2", "d1", 0.3); link("d1", "d2", 0.3)
  node("r1", -400, 820); node("r2", -900, 820)           -- a real road off n3, 900 m long
  link("n3", "r1", 0.5); link("r1", "r2", 0.5)
  return g
end

function T.finds_the_gap_and_keeps_the_flow_direction()
  local g = highway()
  local f = navfix.find(g)
  H.eq(#f.gaps, 1)
  local a, b, l = f.gaps[1][1], f.gaps[1][2], f.gaps[1][3]
  H.truthy((a == "s5" and b == "n0") or (a == "n0" and b == "s5"))
  H.truthy(l.oneWay); H.eq(l.inNode, "s5", "traffic flows north, from s5 into n0")
end

function T.finds_the_short_stub_but_not_the_long_road()
  local g = highway()
  local f = navfix.find(g)
  local ids = {}
  for _, e in ipairs(f.stubs) do ids[e[1]] = true; ids[e[2]] = true end
  H.truthy(ids.d1 and ids.d2, "the driveway")
  H.falsy(ids.r1, "the long side road stays")
end

function T.apply_joins_and_damps()
  local g = highway()
  local n = navfix.apply(g, navfix.find(g))
  H.eq(n.gaps, 1); H.eq(n.stubs, 2)
  local adj = navfix.adjacency(g)
  local deg = 0
  for _ in pairs(adj.s5) do deg = deg + 1 end
  H.eq(deg, 2, "no longer a dead end")
  H.eq(g.nodes.d1.links.d2.drivability, navfix.DEFAULTS.stubDrivability)
  local info = navfix.roadInfo(g, "d1", "d2")
  H.truthy(info.stub); H.falsy(info.major)
  H.truthy(navfix.roadInfo(g, "s1", "s2").major)
  -- Applying again changes nothing.
  local again = navfix.apply(g, navfix.find(g))
  H.eq(again.gaps, 0); H.eq(again.stubs, 0)
end

function T.does_not_join_roads_side_by_side()
  -- Two dead ends 30 m apart but side by side (parallel roads ending), not in line.
  local g, node, link = graph()
  node("a0", 0, 0); node("a1", 0, 100); link("a0", "a1", 1)
  node("b0", 30, 0); node("b1", 30, 100); link("b0", "b1", 1)
  node("j", 0, -50); link("j", "a0", 1); link("j", "b0", 1); node("k", 0, -100); link("k", "j", 1)
  H.eq(#navfix.find(g).gaps, 0)
end

function T.does_not_join_across_levels()
  local g, node, link = graph()
  node("a0", 0, 0); node("a1", 0, 100); link("a0", "a1", 1)
  node("b0", 0, 120, 7); node("b1", 0, 220, 7); link("b0", "b1", 1)
  H.eq(#navfix.find(g).gaps, 0, "a deck 7 m up is another road")
end
return T
