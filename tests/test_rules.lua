local rules = require("cannonball/core/rules")
local H = require("helpers")
local T = {}

function T.presets_match_the_gdd_table()
  local a, s, i = rules.resolve("arcade"), rules.resolve("standard"), rules.resolve("ironman")
  H.truthy(a.reloadAllowed); H.falsy(s.reloadAllowed); H.falsy(i.reloadAllowed)
  H.eq(rules.repairWait(a, 99999), 10)
  H.truthy(rules.repairWait(i, 5000) == 2 * rules.repairWait(s, 5000))
  H.falsy(a.engineCarryover); H.truthy(s.engineCarryover); H.truthy(i.engineCarryover)
  for _, r in ipairs({ a, s, i }) do H.truthy(r.fuelCarryover); H.truthy(r.countermeasures); H.falsy(r.aggressivePolice) end
  H.truthy(a.carSwap); H.falsy(s.carSwap)
  H.eq(a.arrestPenalty, 15 * 60); H.eq(s.arrestPenalty, 2 * 3600); H.eq(i.arrest, "end")
  H.eq(a.totaled, "respawn"); H.eq(s.totaled, "tow"); H.eq(i.totaled, "end")
  H.eq(a.outOfFuel, "tow"); H.eq(s.outOfFuel, "tow"); H.eq(i.outOfFuel, "end")
  H.eq(a.police, "low"); H.eq(s.police, "realistic"); H.eq(i.police, "realistic")
end

function T.overrides_make_custom_but_free_options_dont()
  local r, key = rules.resolve("standard", { aggressivePolice = true })
  H.eq(key, "standard"); H.truthy(r.aggressivePolice)
  r, key = rules.resolve("ironman", { repairBase = 5 })
  H.eq(key, "custom"); H.eq(r.basePreset, "ironman")
  r = rules.resolve("standard", { fuelCarryover = false })
  H.truthy(r.fuelCarryover, "fuel always carries over")
  local _, same = rules.resolve("standard", { repairBase = 30 })
  H.eq(same, "standard", "setting a rule to its preset value is not custom")
  H.eq(select(2, rules.resolve("nonsense")), "standard")
end

function T.tow_times_from_the_gdd()
  local r = rules.resolve("standard")
  H.near(rules.towTime(r, 10 * 1609.344) / 60, 43.3, 0.1)       -- "about 43 minutes"
  H.near(rules.towTime(r, 60 * 1609.344) / 60, 110, 0.1)        -- "about 1 h 50 min"
end

function T.ticket_time_range()
  local r = rules.resolve("standard")
  H.eq(rules.ticketTime(r, 0), 600); H.eq(rules.ticketTime(r, 1), 1200); H.eq(rules.ticketTime(r, 9), 1200)
end

function T.classify()
  local s = rules.resolve("standard")
  H.eq(rules.classify(s, { carClass = "ranked", cleared = true }).board, "Ranked")
  H.eq(rules.classify(s, { carClass = "open", cleared = true }).board, "Open")
  H.eq(rules.classify(s, { carClass = "ranked", cleared = false }).board, "Open")
  H.eq(rules.classify(rules.resolve("arcade"), {}).board, "Unranked")
  H.eq(rules.classify(s, { debugUsed = true, cleared = true }).board, "Unranked")
  local c = rules.classify(rules.resolve("ironman", { aggressivePolice = true }), { cleared = true, verified = false })
  H.eq(c.board, "Ranked"); H.eq(c.tags[1], "Iron Man"); H.eq(c.tags[2], "Aggressive police")
  H.eq(c.tags[3], "Unverified clock")
end

function T.hash_changes_with_rules()
  H.truthy(rules.hash(rules.resolve("standard")) ~= rules.hash(rules.resolve("ironman")))
  H.eq(rules.hash(rules.resolve("standard")), rules.hash(rules.resolve("standard")))
end

return T
