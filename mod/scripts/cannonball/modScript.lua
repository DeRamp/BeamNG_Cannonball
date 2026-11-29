-- Runs when the mod is activated. Loads the Cannonball extensions.
extensions.load("cannonball_report")
if type(setExtensionUnloadMode) == "function" then
  setExtensionUnloadMode("cannonball_report", "manual")
end
