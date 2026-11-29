local sha = require("cannonball/core/sha256")
local H = require("helpers")
local T = {}

function T.known_vectors()
  H.eq(sha.hex(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
  H.eq(sha.hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  H.eq(sha.hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
    "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
end

function T.long_input_crosses_blocks()
  H.eq(sha.hex(string.rep("a", 1000)), "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
end

function T.short_id()
  H.eq(#sha.short("x"), 12)
  H.eq(sha.short("abc", 8), "ba7816bf")
end

return T
