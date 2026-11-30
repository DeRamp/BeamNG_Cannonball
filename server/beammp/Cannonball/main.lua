-- BeamNG Cannonball: BeamMP server plugin for co-drivers.
--
-- Install: copy this folder to <BeamMP server>/Resources/Server/Cannonball/.
-- It only relays Cannonball messages between the players of the same run (a
-- driver and their co-driver). It keeps no game state and opens no ports.
-- Messages are JSON from the mod's core/mp.lua: { v, kind, run, from, seq, data }.

local MAX_BYTES = 60000

-- run id -> { [playerId] = true }
local runs = {}
-- player id -> run id
local playerRun = {}

local function runOf(text)
  return text:match('"run":"([%w%-]+)"')
end

local function kindOf(text)
  return text:match('"kind":"(%a+)"')
end

function onCannonballRelay(playerId, text)
  if type(text) ~= "string" or #text > MAX_BYTES then return end
  local kind = kindOf(text)
  local run = runOf(text)
  if kind == "join" then
    -- A join goes to everyone; only a hosting driver answers it.
    for id in pairs(MP.GetPlayers() or {}) do
      if id ~= playerId then MP.TriggerClientEvent(id, "cannonball_msg", text) end
    end
    return
  end
  if run then
    if playerRun[playerId] and playerRun[playerId] ~= run and runs[playerRun[playerId]] then
      runs[playerRun[playerId]][playerId] = nil
    end
    runs[run] = runs[run] or {}
    runs[run][playerId] = true
    playerRun[playerId] = run
  end
  local members = run and runs[run] or {}
  for id in pairs(members) do
    if id ~= playerId then MP.TriggerClientEvent(id, "cannonball_msg", text) end
  end
  if kind == "leave" and run and runs[run] then
    runs[run][playerId] = nil
    playerRun[playerId] = nil
  end
end

function onCannonballDisconnect(playerId)
  local run = playerRun[playerId]
  if run and runs[run] then
    runs[run][playerId] = nil
    for id in pairs(runs[run]) do
      MP.TriggerClientEvent(id, "cannonball_msg",
        '{"v":1,"kind":"leave","from":"server-' .. tostring(playerId) .. '","seq":' .. os.time() .. ',"data":{}}')
    end
  end
  playerRun[playerId] = nil
end

MP.RegisterEvent("cannonball_relay", "onCannonballRelay")
MP.RegisterEvent("onPlayerDisconnect", "onCannonballDisconnect")
print("[Cannonball] co-driver relay loaded")
