-- luacheck config. BeamNG runs LuaJIT (Lua 5.1 syntax).
std = "luajit"
max_line_length = 140
codes = true

-- Globals the game provides to game-engine (GE) Lua.
read_globals = {
  "extensions", "setExtensionUnloadMode", "be", "log", "readFile",
  "getCurrentLevelIdentifier", "getPlayerVehicle", "openWebBrowser",
  "setClipboard", "guihooks", "beamng_versiond", "beamng_versionb",
  "beamngEarth_api",
}

files["tests/"] = { globals = { "_G" } }
