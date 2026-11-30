-- Runs when the mod is activated. Loads the Cannonball extensions.
-- Order matters a little: main first, so the others can find it.
local names = {
  "cannonball_main",
  "cannonball_vehicles",
  "cannonball_debug",
  "cannonball_prep",
  "cannonball_roadfix",
  "cannonball_world",
  "cannonball_mp",
  "cannonball_report",
}
for _, name in ipairs(names) do
  extensions.load(name)
  if type(setExtensionUnloadMode) == "function" then
    setExtensionUnloadMode(name, "manual")
  end
end
