local H = require("helpers")
local T = {}

local function load()
  local sent, handlers = {}, {}
  local MP = {
    RegisterEvent = function(ev, fname) handlers[ev] = fname end,
    TriggerClientEvent = function(id, ev, data) sent[#sent + 1] = { id = id, ev = ev, data = data } end,
    GetPlayers = function() return { [1] = "bob", [2] = "ann", [3] = "zed" } end,
  }
  local env = setmetatable({ MP = MP, print = function() end }, { __index = _G })
  local chunk = assert(loadfile("server/beammp/Cannonball/main.lua"))
  setfenv(chunk, env)
  chunk()
  return env, sent, handlers
end

function T.registers_events()
  local _, _, handlers = load()
  H.eq(handlers.cannonball_relay, "onCannonballRelay")
  H.eq(handlers.onPlayerDisconnect, "onCannonballDisconnect")
end

function T.join_goes_to_everyone_else_then_run_messages_stay_in_the_run()
  local env, sent = load()
  env.onCannonballRelay(2, '{"v":1,"kind":"join","from":"ann","seq":1,"data":{}}')
  H.eq(#sent, 2) -- to 1 and 3
  for k in pairs(sent) do sent[k] = nil end
  env.onCannonballRelay(1, '{"v":1,"kind":"welcome","run":"abc123","from":"bob","seq":1,"data":{}}')
  env.onCannonballRelay(2, '{"v":1,"kind":"tool","run":"abc123","from":"ann","seq":2,"data":{"tool":"repair"}}')
  -- Bob's welcome reached nobody yet (ann wasn't a member); ann's tool reached bob only.
  H.eq(#sent, 1); H.eq(sent[1].id, 1)
end

function T.disconnect_tells_the_partner_and_big_messages_are_dropped()
  local env, sent = load()
  env.onCannonballRelay(1, '{"v":1,"kind":"state","run":"r9","from":"bob","seq":1,"data":{}}')
  env.onCannonballRelay(2, '{"v":1,"kind":"state","run":"r9","from":"ann","seq":1,"data":{}}')
  for k in pairs(sent) do sent[k] = nil end
  env.onCannonballDisconnect(2)
  H.eq(#sent, 1); H.eq(sent[1].id, 1); H.has(sent[1].data, '"kind":"leave"')
  for k in pairs(sent) do sent[k] = nil end
  env.onCannonballRelay(1, '{"run":"r9","kind":"state","x":"' .. string.rep("x", 70000) .. '"}')
  H.eq(#sent, 0)
end

return T
