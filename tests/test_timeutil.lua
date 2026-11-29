local tu = require("cannonball/core/timeutil")
local H = require("helpers")
local T = {}

function T.civil_round_trip()
  H.eq(tu.daysFromCivil(1970, 1, 1), 0)
  H.eq(tu.daysFromCivil(2000, 3, 1), 11017)
  local y, m, d = tu.civilFromDays(tu.daysFromCivil(2024, 2, 29))
  H.eq(y, 2024); H.eq(m, 2); H.eq(d, 29)
  H.eq(tu.weekday(2026, 11, 29), 0) -- a Sunday
end

function T.fields_and_utc()
  local t = tu.utc(2026, 7, 4, 13, 5, 9)
  local f = tu.fields(t)
  H.eq(f.year, 2026); H.eq(f.month, 7); H.eq(f.day, 4); H.eq(f.hour, 13); H.eq(f.min, 5); H.eq(f.sec, 9)
end

function T.parse_date_and_time()
  H.eq(select(3, tu.parseDate("2026-02-28")), 28)
  H.eq(tu.parseDate("2026-02-30"), nil)
  H.eq(tu.parseDate("26-2-3"), nil)
  H.eq(tu.parseTime("6:30"), 6)
  H.eq(tu.parseTime("24:00"), nil)
end

function T.format_duration()
  H.eq(tu.formatDuration(25 * 3600 + 39 * 60 + 5), "25:39:05")
  H.eq(tu.formatDuration(-61), "-0:01:01")
  H.eq(tu.formatShort(43 * 60), "43 min")
  H.eq(tu.formatShort(110 * 60), "1 h 50 min")
  H.eq(tu.formatShort(7200), "2 h")
  H.eq(tu.formatShort(20), "20 s")
end

function T.dst_rules()
  -- 2026: DST from Mar 8 to Nov 1.
  H.falsy(tu.isDst(tu.utc(2026, 3, 8, 6, 0), -5), "before 2 AM EST on Mar 8")
  H.truthy(tu.isDst(tu.utc(2026, 3, 8, 8, 0), -5), "after 2 AM on Mar 8")
  H.truthy(tu.isDst(tu.utc(2026, 7, 1, 12), -8))
  H.falsy(tu.isDst(tu.utc(2026, 12, 1, 12), -8))
end

function T.offsets_by_state()
  local summer = tu.utc(2026, 7, 1, 12)
  H.eq(tu.offsetFor("NY", -74, summer), -4)
  H.eq(tu.offsetFor("CA", -118, summer), -7)
  H.eq(tu.offsetFor("AZ", -112, summer), -7, "Arizona keeps MST")
  H.eq(tu.offsetFor("TX", -106.4, summer), -6, "El Paso is Mountain")
  H.eq(tu.offsetFor("TX", -97, summer), -5)
  H.eq(tu.offsetFor("TN", -86.8, summer), -5, "Nashville is Central")
  H.eq(tu.offsetFor("TN", -84, summer), -4, "Knoxville is Eastern")
end

function T.time_of_day_mapping()
  H.near(tu.todFromLocalHours(12), 0, 1e-9)
  H.near(tu.todFromLocalHours(0), 0.5, 1e-9)
  H.near(tu.todFromLocalHours(6), 0.75, 1e-9)
  H.near(tu.localHoursFromTod(0.25), 18, 1e-9)
end

return T
