-- Minimal test runner, no dependencies. Run from the repo root:
--   luajit tests/run.lua
-- Each tests/test_*.lua returns a table of name -> function.
package.path = "mod/lua/ge/extensions/?.lua;tests/?.lua;" .. package.path

local suites = { "test_report" }
local passed, failed = 0, 0

for _, suite in ipairs(suites) do
  local cases = require(suite)
  local names = {}
  for name in pairs(cases) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local ok, err = pcall(cases[name])
    if ok then
      passed = passed + 1
      print("PASS " .. suite .. " :: " .. name)
    else
      failed = failed + 1
      print("FAIL " .. suite .. " :: " .. name .. "\n     " .. tostring(err))
    end
  end
end

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
