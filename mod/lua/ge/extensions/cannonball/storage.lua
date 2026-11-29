-- File storage for runs, routes and settings, in the player's BeamNG user
-- folder under settings/cannonball/. Plain module, not an extension.
--
-- Uses the game's readFile / writeFile / FS globals when they are there, and
-- falls back to io.* (tests, or a game build that lacks them).

local json = require("cannonball/core/json")

local M = {}

M.ROOT = "settings/cannonball"

local function g(name) return rawget(_G, name) end

function M.read(path)
  local rf = g("readFile")
  if type(rf) == "function" then
    local ok, text = pcall(rf, path)
    if ok then return text end
  end
  local f = io.open(path, "rb")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return text
end

function M.mkdir(path)
  local fs = g("FS")
  if type(fs) == "userdata" or type(fs) == "table" then
    pcall(function() fs:directoryCreate(path, true) end)
    return
  end
  os.execute('mkdir -p "' .. path:gsub('"', '') .. '" 2>/dev/null')
end

function M.write(path, text)
  local dir = path:match("^(.*)/[^/]+$")
  if dir then M.mkdir(dir) end
  local wf = g("writeFile")
  if type(wf) == "function" then
    local ok, res = pcall(wf, path, text)
    if ok and res ~= false then return true end
  end
  local f = io.open(path, "wb")
  if not f then return false end
  f:write(text)
  f:close()
  return true
end

-- Write via a temporary file and rename, so a crash mid-write never leaves a
-- half-written save. Falls back to a plain write.
function M.writeAtomic(path, text)
  local fs = g("FS")
  local tmp = path .. ".tmp"
  if not M.write(tmp, text) then return false end
  if fs and pcall(function() fs:renameFile(tmp, path) end) and M.read(path) == text then return true end
  os.remove(path)
  if os.rename(tmp, path) then return true end
  return M.write(path, text)
end

function M.readJson(path)
  local text = M.read(path)
  if not text or text == "" then return nil end
  return json.tryDecode(text)
end

function M.writeJson(path, data)
  return M.writeAtomic(path, json.encode(data))
end

-- Append one line to a small log file. Big logs (telemetry) are written in
-- chunks instead, so this never rewrites a large file.
function M.append(path, line)
  local f = io.open(path, "ab")
  if f then f:write(line, "\n"); f:close(); return true end
  return M.write(path, (M.read(path) or "") .. line .. "\n")
end

-- Directory listing of names (files and folders) directly in `path`.
function M.list(path)
  local fs = g("FS")
  local out = {}
  if fs then
    local ok, items = pcall(function() return fs:findFiles(path, "*", 0, false, true) end)
    if ok and type(items) == "table" then
      for _, p in ipairs(items) do out[#out + 1] = p:match("([^/]+)/?$") end
      return out
    end
  end
  local p = io.popen('ls -1 "' .. path:gsub('"', '') .. '" 2>/dev/null')
  if p then
    for line in p:lines() do out[#out + 1] = line end
    p:close()
  end
  return out
end

function M.runDir(id) return M.ROOT .. "/runs/" .. id end
function M.routeDir() return M.ROOT .. "/routes" end

return M
