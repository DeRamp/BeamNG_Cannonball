-- Small JSON encoder/decoder, pure Lua.
--
-- encode() is canonical: object keys are sorted, so the same table always
-- gives the same text. Hashes (challenge, route, telemetry chain) depend on it.
-- Arrays are tables whose keys are exactly 1..n. Empty tables encode as {}
-- unless marked with json.array().

local M = {}

local arrayMark = setmetatable({}, { __mode = "k" })

-- Mark a table so it encodes as a JSON array even when empty.
function M.array(t)
  t = t or {}
  arrayMark[t] = true
  return t
end

local escapes = {
  ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f",
  ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t",
}

local function encodeString(s)
  return '"' .. s:gsub('[%c"\\]', function(c)
    return escapes[c] or string.format("\\u%04x", c:byte())
  end) .. '"'
end

local function isArray(t)
  if arrayMark[t] then return true end
  local n = 0
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then return false end
    n = n + 1
  end
  if n == 0 then return false end
  for i = 1, n do if t[i] == nil then return false end end
  return true
end

local function encodeNumber(n)
  if n ~= n or n == math.huge or n == -math.huge then return "null" end
  if n % 1 == 0 and math.abs(n) < 1e15 then return string.format("%d", n) end
  -- 14 significant digits keeps output stable across platforms.
  local s = string.format("%.14g", n)
  return s
end

local encodeValue

local function encodeTable(t, seen)
  if seen[t] then error("json: cycle in table") end
  seen[t] = true
  local out
  if isArray(t) then
    local parts = {}
    for i = 1, #t do parts[i] = encodeValue(t[i], seen) end
    out = "[" .. table.concat(parts, ",") .. "]"
  else
    local keys = {}
    for k in pairs(t) do
      if type(k) ~= "string" and type(k) ~= "number" then error("json: bad key type " .. type(k)) end
      keys[#keys + 1] = tostring(k)
    end
    table.sort(keys)
    local parts = {}
    for i, k in ipairs(keys) do
      local v = t[k]
      if v == nil then v = t[tonumber(k)] end
      parts[i] = encodeString(k) .. ":" .. encodeValue(v, seen)
    end
    out = "{" .. table.concat(parts, ",") .. "}"
  end
  seen[t] = nil
  return out
end

function encodeValue(v, seen)
  local tv = type(v)
  if tv == "nil" then return "null"
  elseif tv == "boolean" then return v and "true" or "false"
  elseif tv == "number" then return encodeNumber(v)
  elseif tv == "string" then return encodeString(v)
  elseif tv == "table" then return encodeTable(v, seen)
  end
  error("json: can't encode " .. tv)
end

function M.encode(v)
  return encodeValue(v, {})
end

-- Decoder ------------------------------------------------------------------

local function decodeError(_, i, msg)
  error(string.format("json: %s at position %d", msg, i), 0)
end

local function skip(str, i)
  local _, e = str:find("^[ \n\r\t]*", i)
  return e + 1
end

local decodeAt

local function decodeStringAt(str, i)
  local buf, j = {}, i + 1
  while true do
    local c = str:sub(j, j)
    if c == "" then decodeError(str, j, "unterminated string") end
    if c == '"' then return table.concat(buf), j + 1 end
    if c == "\\" then
      local n = str:sub(j + 1, j + 1)
      local map = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }
      if map[n] then
        buf[#buf + 1] = map[n]; j = j + 2
      elseif n == "u" then
        local hex = str:sub(j + 2, j + 5)
        local cp = tonumber(hex, 16)
        if not cp then decodeError(str, j, "bad unicode escape") end
        if cp < 0x80 then buf[#buf + 1] = string.char(cp)
        elseif cp < 0x800 then
          buf[#buf + 1] = string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
        else
          buf[#buf + 1] = string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
        end
        j = j + 6
      else
        decodeError(str, j, "bad escape")
      end
    else
      buf[#buf + 1] = c; j = j + 1
    end
  end
end

function decodeAt(str, i)
  i = skip(str, i)
  local c = str:sub(i, i)
  if c == "{" then
    local obj = {}
    i = skip(str, i + 1)
    if str:sub(i, i) == "}" then return obj, i + 1 end
    while true do
      if str:sub(i, i) ~= '"' then decodeError(str, i, "expected key") end
      local k; k, i = decodeStringAt(str, i)
      i = skip(str, i)
      if str:sub(i, i) ~= ":" then decodeError(str, i, "expected ':'") end
      local v; v, i = decodeAt(str, i + 1)
      obj[k] = v
      i = skip(str, i)
      local d = str:sub(i, i)
      if d == "}" then return obj, i + 1 end
      if d ~= "," then decodeError(str, i, "expected ',' or '}'") end
      i = skip(str, i + 1)
    end
  elseif c == "[" then
    local arr = M.array({})
    i = skip(str, i + 1)
    if str:sub(i, i) == "]" then return arr, i + 1 end
    while true do
      local v; v, i = decodeAt(str, i)
      arr[#arr + 1] = v
      i = skip(str, i)
      local d = str:sub(i, i)
      if d == "]" then return arr, i + 1 end
      if d ~= "," then decodeError(str, i, "expected ',' or ']'") end
      i = i + 1
    end
  elseif c == '"' then
    return decodeStringAt(str, i)
  elseif str:sub(i, i + 3) == "true" then return true, i + 4
  elseif str:sub(i, i + 4) == "false" then return false, i + 5
  elseif str:sub(i, i + 3) == "null" then return nil, i + 4
  else
    local num = str:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
    if not num or num == "" then decodeError(str, i, "unexpected character '" .. c .. "'") end
    return tonumber(num), i + #num
  end
end

function M.decode(str)
  if type(str) ~= "string" then error("json: decode needs a string", 2) end
  local v, i = decodeAt(str, 1)
  i = skip(str, i)
  if i <= #str then decodeError(str, i, "trailing characters") end
  return v
end

-- decode() that returns nil, err instead of raising.
function M.tryDecode(str)
  local ok, v = pcall(M.decode, str)
  if ok then return v end
  return nil, v
end

return M
