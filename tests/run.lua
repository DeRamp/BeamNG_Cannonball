-- Minimal test runner, no dependencies. Run from the repo root:
--   luajit tests/run.lua            all suites
--   luajit tests/run.lua clock fuel only tests/test_clock.lua and tests/test_fuel.lua
-- Each tests/test_*.lua returns a table of name -> function.
package.path = "mod/lua/ge/extensions/?.lua;tests/?.lua;" .. package.path

local suites = {}
if #arg > 0 then
  for _, a in ipairs(arg) do suites[#suites + 1] = "test_" .. a:gsub("^test_", ""):gsub("%.lua$", "") end
else
  local p = io.popen("ls tests 2>/dev/null")
  for f in p:lines() do
    local name = f:match("^(test_[%w_]+)%.lua$")
    if name then suites[#suites + 1] = name end
  end
  p:close()
  table.sort(suites)
end

local passed, failed = 0, 0
for _, suite in ipairs(suites) do
  local ok, cases = pcall(require, suite)
  if not ok then
    failed = failed + 1
    print("FAIL " .. suite .. " (load)\n     " .. tostring(cases))
  else
    local names = {}
    for name in pairs(cases) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
      local okCase, err = pcall(cases[name])
      if okCase then
        passed = passed + 1
        print("PASS " .. suite .. " :: " .. name)
      else
        failed = failed + 1
        print("FAIL " .. suite .. " :: " .. name .. "\n     " .. tostring(err))
      end
    end
  end
end

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
