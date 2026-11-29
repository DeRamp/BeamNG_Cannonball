local json = require("cannonball/core/json")
local H = require("helpers")
local T = {}

function T.encode_is_canonical_with_sorted_keys()
  H.eq(json.encode({ b = 1, a = { z = true, y = "x" } }), '{"a":{"y":"x","z":true},"b":1}')
end

function T.arrays_and_empty_tables()
  H.eq(json.encode({ 1, 2, 3 }), "[1,2,3]")
  H.eq(json.encode({}), "{}")
  H.eq(json.encode(json.array({})), "[]")
end

function T.numbers()
  H.eq(json.encode(3), "3")
  H.eq(json.encode(-0.5), "-0.5")
  H.eq(json.encode(1 / 0), "null")
  H.eq(json.encode(0.1 + 0.2), "0.3")
end

function T.strings_escape()
  H.eq(json.encode('a"b\\c\n'), '"a\\"b\\\\c\\n"')
  H.eq(json.encode("\1"), '"\\u0001"')
end

function T.round_trip()
  local v = { name = "Run", pts = { { lat = 40.7, lon = -73.9 } }, ok = false, n = 12345678, s = "é" }
  local back = json.decode(json.encode(v))
  H.eq(back.name, "Run"); H.eq(back.pts[1].lat, 40.7); H.eq(back.ok, false); H.eq(back.n, 12345678)
  H.eq(back.s, "é")
end

function T.decode_unicode_escape_and_empty_array_roundtrip()
  H.eq(json.decode('"\\u00e9"'), "é")
  H.eq(json.encode(json.decode("[]")), "[]")
  H.eq(json.encode(json.decode('{"a":[]}')), '{"a":[]}')
end

function T.decode_errors()
  H.errors(function() json.decode("{") end)
  H.errors(function() json.decode("[1,]x") end)
  local v, err = json.tryDecode("nope")
  H.eq(v, nil); H.truthy(err)
end

function T.cycles_are_rejected()
  local t = {}; t.self = t
  H.errors(function() json.encode(t) end)
end

return T
