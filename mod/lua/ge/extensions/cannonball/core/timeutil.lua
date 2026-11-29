-- Calendar and US time zone helpers, pure Lua. No os.date dependency, so the
-- results are the same on every PC whatever its own time zone is.

local M = {}

-- Days since 1970-01-01 for a proleptic Gregorian date (Howard Hinnant's algorithm).
function M.daysFromCivil(y, m, d)
  y = (m <= 2) and (y - 1) or y
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

function M.civilFromDays(z)
  z = z + 719468
  local era = math.floor(z / 146097)
  local doe = z - era * 146097
  local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
  local mp = math.floor((5 * doy + 2) / 153)
  local d = doy - math.floor((153 * mp + 2) / 5) + 1
  local m = mp < 10 and mp + 3 or mp - 9
  if m <= 2 then y = y + 1 end
  return y, m, d
end

-- 0 = Sunday ... 6 = Saturday.
function M.weekday(y, m, d)
  return (M.daysFromCivil(y, m, d) + 4) % 7
end

-- Unix seconds for a UTC date and time.
function M.utc(y, mo, d, h, mi, s)
  return M.daysFromCivil(y, mo, d) * 86400 + (h or 0) * 3600 + (mi or 0) * 60 + (s or 0)
end

-- Break unix seconds into UTC fields.
function M.fields(t)
  local days = math.floor(t / 86400)
  local rem = t - days * 86400
  local y, mo, d = M.civilFromDays(days)
  return {
    year = y, month = mo, day = d,
    hour = math.floor(rem / 3600), min = math.floor(rem % 3600 / 60), sec = math.floor(rem % 60),
    wday = (days + 4) % 7,
  }
end

-- Parse "YYYY-MM-DD" and "HH:MM".
function M.parseDate(s)
  local y, m, d = tostring(s or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if not y then return nil end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if m < 1 or m > 12 or d < 1 or d > 31 then return nil end
  local cy, cm, cd = M.civilFromDays(M.daysFromCivil(y, m, d))
  if cy ~= y or cm ~= m or cd ~= d then return nil end
  return y, m, d
end

function M.parseTime(s)
  local h, mi = tostring(s or ""):match("^(%d%d?):(%d%d)$")
  if not h then return nil end
  h, mi = tonumber(h), tonumber(mi)
  if h > 23 or mi > 59 then return nil end
  return h, mi
end

-- "26:38:05" style elapsed time; negative values get a leading "-".
function M.formatDuration(sec)
  sec = sec or 0
  local sign = sec < 0 and "-" or ""
  sec = math.floor(math.abs(sec) + 0.5)
  return string.format("%s%d:%02d:%02d", sign, math.floor(sec / 3600), math.floor(sec % 3600 / 60), sec % 60)
end

-- "1 h 50 min" / "43 min" / "20 s" for penalties.
function M.formatShort(sec)
  sec = math.floor((sec or 0) + 0.5)
  if sec < 60 then return sec .. " s" end
  local h, m = math.floor(sec / 3600), math.floor(sec % 3600 / 60)
  if h == 0 then return m .. " min" end
  if m == 0 then return h .. " h" end
  return h .. " h " .. m .. " min"
end

-- US time zones -------------------------------------------------------------

-- Standard offsets (hours from UTC). Split states use a longitude boundary:
-- {westOffset, eastOffset, splitLon}. Good enough for a HUD clock; a few
-- counties on the wrong side of a line are off by an hour.
M.ZONES = {
  ET = -5, CT = -6, MT = -7, PT = -8, AKT = -9, HT = -10,
}

M.STATE_ZONE = {
  CT = "ET", DE = "ET", DC = "ET", GA = "ET", ME = "ET", MD = "ET", MA = "ET", NH = "ET", NJ = "ET",
  NY = "ET", NC = "ET", OH = "ET", PA = "ET", RI = "ET", SC = "ET", VT = "ET", VA = "ET", WV = "ET",
  MI = "ET", IN = "ET", KY = { "CT", "ET", -86.0 }, TN = { "CT", "ET", -85.3 }, FL = { "CT", "ET", -85.0 },
  AL = "CT", AR = "CT", IL = "CT", IA = "CT", LA = "CT", MN = "CT", MS = "CT", MO = "CT", OK = "CT", WI = "CT",
  KS = { "MT", "CT", -101.5 }, NE = { "MT", "CT", -101.0 }, SD = { "MT", "CT", -100.5 },
  ND = { "MT", "CT", -101.0 }, TX = { "MT", "CT", -104.9 },
  AZ = "MT", CO = "MT", MT = "MT", NM = "MT", UT = "MT", WY = "MT", ID = { "PT", "MT", -116.0 },
  OR = { "MT", "PT", -117.5 }, -- a sliver of eastern Oregon is Mountain; west of it is Pacific
  CA = "PT", NV = "PT", WA = "PT",
  AK = "AKT", HI = "HT",
}

-- Arizona (outside the Navajo Nation) and Hawaii keep standard time all year.
M.NO_DST = { AZ = true, HI = true }

-- Zone name for a state and longitude.
function M.zoneFor(state, lon)
  local z = M.STATE_ZONE[state]
  if type(z) == "table" then
    if state == "OR" then
      return (lon and lon > z[3]) and z[1] or z[2]
    end
    return (lon and lon < z[3]) and z[1] or z[2]
  end
  return z
end

-- Is US daylight saving time in effect at unix time t for a zone's standard offset?
-- Rule since 2007: from 2:00 local on the second Sunday in March to 2:00 local
-- on the first Sunday in November.
function M.isDst(t, stdOffset)
  local f = M.fields(t + stdOffset * 3600)
  local y = f.year
  local marchFirst = M.weekday(y, 3, 1)
  local startDay = 1 + (7 - marchFirst) % 7 + 7
  local novFirst = M.weekday(y, 11, 1)
  local endDay = 1 + (7 - novFirst) % 7
  local localT = t + stdOffset * 3600
  local startT = M.utc(y, 3, startDay, 2)
  local endT = M.utc(y, 11, endDay, 1) -- 2:00 DST = 1:00 standard
  return localT >= startT and localT < endT
end

-- UTC offset in hours for a state at a position and time.
function M.offsetFor(state, lon, t)
  local zone = M.zoneFor(state, lon)
  if not zone then
    -- Unknown state: estimate from longitude, no DST.
    return math.floor(((lon or -75) + 7.5) / 15)
  end
  local std = M.ZONES[zone]
  if M.NO_DST[state] then return std, zone end
  if M.isDst(t, std) then return std + 1, zone end
  return std, zone
end

-- BeamNG's time of day value: 0 = noon, 0.25 = 6 PM, 0.5 = midnight, 0.75 = 6 AM.
function M.todFromLocalHours(hours)
  return ((hours - 12) / 24) % 1
end

function M.localHoursFromTod(tod)
  return (tod * 24 + 12) % 24
end

return M
