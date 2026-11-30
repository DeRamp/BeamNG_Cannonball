-- Shared test helpers and fakes for the game side.
local H = {}

function H.eq(a, b, msg)
  if a ~= b then error((msg or "not equal") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

function H.near(a, b, tol, msg)
  if type(a) ~= "number" or math.abs(a - b) > (tol or 1e-6) then
    error((msg or "not near") .. ": expected " .. tostring(b) .. " +/- " .. tostring(tol) .. ", got " .. tostring(a), 2)
  end
end

function H.truthy(v, msg) if not v then error(msg or "expected a true value", 2) end end
function H.falsy(v, msg) if v then error((msg or "expected a false value") .. ": got " .. tostring(v), 2) end end

function H.has(s, sub, msg)
  if type(s) ~= "string" or not s:find(sub, 1, true) then
    error((msg or "missing substring") .. ": " .. sub .. " in " .. tostring(s), 2)
  end
end

function H.errors(fn, msg)
  local ok = pcall(fn)
  if ok then error(msg or "expected an error", 2) end
end

-- Find the first event of a type in a list.
function H.find(events, kind)
  for _, e in ipairs(events or {}) do if e.type == kind then return e end end
  return nil
end

function H.withGlobals(fakes, fn)
  local saved = {}
  for k, v in pairs(fakes) do saved[k] = rawget(_G, k); rawset(_G, k, v) end
  local ok, err = pcall(fn)
  for k in pairs(fakes) do rawset(_G, k, saved[k]) end
  if not ok then error(err, 0) end
end

-- In-memory storage with the same interface as cannonball/storage.
function H.fakeStorage()
  local files = {}
  local json = require("cannonball/core/json")
  local st = { ROOT = "settings/cannonball", files = files }
  function st.read(p) return files[p] end
  function st.write(p, t) files[p] = t; return true end
  st.writeAtomic = st.write
  function st.readJson(p) return files[p] and json.tryDecode(files[p]) end
  function st.writeJson(p, d) files[p] = json.encode(d); return true end
  function st.append(p, line) files[p] = (files[p] or "") .. line .. "\n"; return true end
  function st.list(dir)
    local out, seen = {}, {}
    for p in pairs(files) do
      local rest = p:sub(#dir + 2)
      if p:sub(1, #dir + 1) == dir .. "/" then
        local name = rest:match("^([^/]+)")
        if name and not seen[name] then seen[name] = true; out[#out + 1] = name end
      end
    end
    table.sort(out)
    return out
  end
  function st.runDir(id) return st.ROOT .. "/runs/" .. id end
  function st.routeDir() return st.ROOT .. "/routes" end
  return st
end

-- Fake cannonball/earth adapter. Set f.pos = {lat, lon, speed}, f.state = "NY".
function H.fakeEarth()
  local f = { pos = nil, state = nil, notes = {}, gpsCalls = {}, teleports = {}, limit = 29, geometry = nil,
    remaining = nil }
  function f.installed() return true end
  function f.version() return 1, 8 end
  function f.has() return true end
  function f.compatibility() return "" end
  function f.earthVersion() return "1.8.2-beta" end
  function f.connected() return true end
  function f.inWorld() return true end
  function f.ready() return true end
  function f.rebasing() return false end
  function f.pose()
    if not f.pos then return nil end
    return { lat = f.pos.lat, lon = f.pos.lon, speed = f.pos.speed or 0, heading = 270 }
  end
  function f.stateCode() return f.state end
  function f.place() return { region = f.state } end
  function f.notify(t) f.notes[#f.notes + 1] = t end
  function f.teleport(lat, lon, name)
    f.teleports[#f.teleports + 1] = { lat = lat, lon = lon, name = name }
    f.pos = { lat = lat, lon = lon, speed = 0 }
    return true
  end
  function f.gpsSetRoute(points) f.gpsCalls[#f.gpsCalls + 1] = points; return true end
  function f.gpsSet(lat, lon, name) f.gpsCalls[#f.gpsCalls + 1] = { { lat = lat, lon = lon, name = name } }; return true end
  function f.gpsClear() end
  function f.gps() if f.remaining then return { remaining = f.remaining } end return nil end
  function f.routeGeometry() return f.geometry end
  function f.speedLimit() return f.limit, true, "mph" end
  function f.weather() return f.wx end
  function f.gasStations(_, _, _, cb) cb(f.stations or {}) return 1 end
  function f.toGame(lat, lon) return lon * 1000, lat * 1000, 0 end
  function f.inTunnel() return false end
  function f.addonOptions() return {} end
  return f
end

-- Fresh copy of the main controller with fakes. Returns main, earth, storage, clock control.
function H.freshMain()
  package.loaded["cannonball/main"] = nil
  local main = require("cannonball/main")
  local earth, st = H.fakeEarth(), H.fakeStorage()
  local t = { now = 1800000000 }
  main.env = {
    now = function() return t.now end,
    earth = earth, storage = st,
    ui = function(name, data) t.lastUi = { name = name, data = data } end,
    log = function() end,
    setTimeOfDay = function(tod) t.tod = tod end,
    vehicle = function() return t.vehicle end,
    vehicleAction = function(a) t.actions = t.actions or {}; t.actions[#t.actions + 1] = a; return true end,
    world = function() return t.world or {} end,
    car = function() return t.car end,
  }
  main._reset()
  return main, earth, st, t
end

return H
