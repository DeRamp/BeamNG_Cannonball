local states = require("cannonball/core/states")
local H = require("helpers")
local T = {}

function T.code_lookup()
  H.eq(states.codeFor("New York"), "NY")
  H.eq(states.codeFor("  new mexico "), "NM")
  H.eq(states.codeFor("ca"), "CA")
  H.eq(states.codeFor("US-TX"), "TX")
  H.eq(states.codeFor("Ontario"), nil)
  H.eq(states.codeFor(nil), nil)
end

function T.forty_eight_contiguous()
  H.eq(#states.CONTIGUOUS, 48)
  local seen = {}
  for _, c in ipairs(states.CONTIGUOUS) do
    H.truthy(states.NAMES[c], c); H.falsy(seen[c], c); seen[c] = true
  end
  H.falsy(seen.AK); H.falsy(seen.HI); H.falsy(seen.DC)
end

function T.neighbours_are_symmetric()
  for a, list in pairs(states.NEIGHBOURS) do
    for _, b in ipairs(list) do H.truthy(states.areNeighbours(b, a), b .. " should list " .. a) end
  end
  H.truthy(states.areNeighbours("NY", "PA"))
  H.falsy(states.areNeighbours("NY", "CA"))
end

return T
