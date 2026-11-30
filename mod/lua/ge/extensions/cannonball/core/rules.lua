-- Ruleset presets and leaderboard class (GDD sections 5.2, 5.3, 10). Pure Lua.

local json = require("cannonball/core/json")
local sha = require("cannonball/core/sha256")

local M = {}

local H, MIN = 3600, 60

-- Every rule, with the Standard value as the base.
M.BASE = {
  reloadAllowed = false,        -- Arcade's manual save slots
  repairBase = 30,              -- s
  repairPerDamage = 0.004,      -- s per BeamNG damage unit
  repairMax = 45 * MIN,         -- cap on one repair
  repairMultiplier = 1,
  crashPenalty = 0,             -- flat s per repair on top of the wait
  engineCarryover = true,       -- engine wear and damage survive a repair
  fuelCarryover = true,         -- always true; a repair never refills the tank
  carSwap = false,
  arrest = "penalty",           -- "penalty" | "end"
  arrestPenalty = 2 * H,
  arrestKeepsHeat = true,
  totaled = "tow",              -- "respawn" | "tow" | "end"
  totaledPenalty = 2 * H,
  outOfFuel = "tow",            -- "tow" | "end"
  towDispatch = 30 * MIN,
  towSpeedMph = 45,
  police = "realistic",         -- "low" | "realistic"
  aggressivePolice = false,
  ticketMin = 10 * MIN,
  ticketMax = 20 * MIN,
  countermeasures = true,       -- always allowed
  swapMinSeconds = 60,          -- co-driver swap
}

M.PRESETS = {
  arcade = {
    reloadAllowed = true, repairBase = 10, repairPerDamage = 0, repairMax = 10, engineCarryover = false,
    carSwap = true, arrest = "penalty", arrestPenalty = 15 * MIN, arrestKeepsHeat = false,
    totaled = "respawn", totaledPenalty = 10 * MIN, police = "low",
  },
  standard = {},
  ironman = { repairMultiplier = 2, arrest = "end", totaled = "end", outOfFuel = "end" },
}

M.LABELS = { arcade = "Arcade", standard = "Standard", ironman = "Iron Man", custom = "Custom" }

-- Rules a player may set on any preset without making the run Custom.
M.FREE_OPTIONS = { aggressivePolice = true }

local function copy(t) local o = {} for k, v in pairs(t) do o[k] = v end return o end

-- Resolve a preset plus overrides. Returns rules, presetKey ("custom" when an
-- override changed a rule that isn't a free option).
function M.resolve(preset, overrides)
  preset = M.PRESETS[preset] and preset or "standard"
  local r = copy(M.BASE)
  for k, v in pairs(M.PRESETS[preset]) do r[k] = v end
  local presetRules = copy(r)
  local custom = false
  for k, v in pairs(overrides or {}) do
    if M.BASE[k] ~= nil then
      if k == "fuelCarryover" or k == "countermeasures" then v = true end -- not optional (GDD 5.2)
      if presetRules[k] ~= v and not M.FREE_OPTIONS[k] then custom = true end
      r[k] = v
    end
  end
  r.preset = custom and "custom" or preset
  r.basePreset = preset
  return r, r.preset
end

function M.hash(r)
  local t = {}
  for k in pairs(M.BASE) do t[k] = r[k] end
  t.preset = r.preset
  return sha.short("rules:" .. json.encode(t), 12)
end

-- Leaderboard class (GDD 10). info: {carClass = "ranked"|"open", debugUsed,
-- cleared (route prep), verified (clock), reloaded}.
-- Returns {board = "Ranked"|"Open"|"Unranked", tags = {...}, reasons = {...}}.
function M.classify(r, info)
  info = info or {}
  local reasons, tags = {}, {}
  local board = info.carClass == "open" and "Open" or "Ranked"
  if info.carClass == "open" then reasons[#reasons + 1] = "modded car or parts" end
  if r.preset == "arcade" then board = "Unranked"; reasons[#reasons + 1] = "Arcade preset" end
  if r.preset == "custom" then board = "Unranked"; reasons[#reasons + 1] = "custom rules" end
  if info.debugUsed then board = "Unranked"; reasons[#reasons + 1] = "debug tools used" end
  if info.reloaded then board = "Unranked"; reasons[#reasons + 1] = "a save was reloaded" end
  if board == "Ranked" and info.cleared == false then
    board = "Open"; reasons[#reasons + 1] = "route not cleared by the validator"
  end
  if r.preset == "ironman" then tags[#tags + 1] = "Iron Man" elseif r.preset == "standard" then
    tags[#tags + 1] = "Standard" end
  if r.aggressivePolice then tags[#tags + 1] = "Aggressive police" end
  if info.verified == false then tags[#tags + 1] = "Unverified clock" end
  return { board = board, tags = tags, reasons = reasons }
end

-- Repair wait for an amount of damage (GDD 7.4): base + k x damage, capped.
function M.repairWait(r, damage)
  local w = (r.repairBase + r.repairPerDamage * math.max(0, damage or 0))
  w = math.min(w, r.repairMax)
  return w * (r.repairMultiplier or 1)
end

-- Tow time for a distance in metres (GDD 7.5): dispatch + distance / speed.
function M.towTime(r, metres)
  local speedMs = r.towSpeedMph / 2.2369362920544
  return r.towDispatch + math.max(0, metres) / speedMs
end

-- Ticket stop time from a 0..1 roll.
function M.ticketTime(r, roll)
  return r.ticketMin + (r.ticketMax - r.ticketMin) * math.max(0, math.min(1, roll or 0.5))
end

return M
