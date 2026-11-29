-- US states: codes, names and neighbours. Pure data plus lookups.
--
-- In game, the current state comes from beamngEarth_api.place().region (a name
-- such as "New York", or sometimes a code or "US-NY"); codeFor() normalises it.

local M = {}

M.NAMES = {
  AL = "Alabama", AZ = "Arizona", AR = "Arkansas", CA = "California", CO = "Colorado",
  CT = "Connecticut", DE = "Delaware", DC = "District of Columbia", FL = "Florida", GA = "Georgia",
  ID = "Idaho", IL = "Illinois", IN = "Indiana", IA = "Iowa", KS = "Kansas", KY = "Kentucky",
  LA = "Louisiana", ME = "Maine", MD = "Maryland", MA = "Massachusetts", MI = "Michigan",
  MN = "Minnesota", MS = "Mississippi", MO = "Missouri", MT = "Montana", NE = "Nebraska",
  NV = "Nevada", NH = "New Hampshire", NJ = "New Jersey", NM = "New Mexico", NY = "New York",
  NC = "North Carolina", ND = "North Dakota", OH = "Ohio", OK = "Oklahoma", OR = "Oregon",
  PA = "Pennsylvania", RI = "Rhode Island", SC = "South Carolina", SD = "South Dakota",
  TN = "Tennessee", TX = "Texas", UT = "Utah", VT = "Vermont", VA = "Virginia", WA = "Washington",
  WV = "West Virginia", WI = "Wisconsin", WY = "Wyoming", AK = "Alaska", HI = "Hawaii",
}

-- The 48 contiguous states (DC is not a state for the 48 States challenge).
M.CONTIGUOUS = {
  "AL", "AZ", "AR", "CA", "CO", "CT", "DE", "FL", "GA", "ID", "IL", "IN", "IA", "KS", "KY", "LA",
  "ME", "MD", "MA", "MI", "MN", "MS", "MO", "MT", "NE", "NV", "NH", "NJ", "NM", "NY", "NC", "ND",
  "OH", "OK", "OR", "PA", "RI", "SC", "SD", "TN", "TX", "UT", "VT", "VA", "WA", "WV", "WI", "WY",
}

M.NEIGHBOURS = {
  AL = { "FL", "GA", "MS", "TN" }, AZ = { "CA", "CO", "NM", "NV", "UT" },
  AR = { "LA", "MO", "MS", "OK", "TN", "TX" }, CA = { "AZ", "NV", "OR" },
  CO = { "AZ", "KS", "NE", "NM", "OK", "UT", "WY" }, CT = { "MA", "NY", "RI" },
  DE = { "MD", "NJ", "PA" }, DC = { "MD", "VA" }, FL = { "AL", "GA" },
  GA = { "AL", "FL", "NC", "SC", "TN" }, ID = { "MT", "NV", "OR", "UT", "WA", "WY" },
  IL = { "IA", "IN", "KY", "MO", "WI" }, IN = { "IL", "KY", "MI", "OH" },
  IA = { "IL", "MN", "MO", "NE", "SD", "WI" }, KS = { "CO", "MO", "NE", "OK" },
  KY = { "IL", "IN", "MO", "OH", "TN", "VA", "WV" }, LA = { "AR", "MS", "TX" },
  ME = { "NH" }, MD = { "DC", "DE", "PA", "VA", "WV" }, MA = { "CT", "NH", "NY", "RI", "VT" },
  MI = { "IN", "OH", "WI" }, MN = { "IA", "ND", "SD", "WI" }, MS = { "AL", "AR", "LA", "TN" },
  MO = { "AR", "IA", "IL", "KS", "KY", "NE", "OK", "TN" }, MT = { "ID", "ND", "SD", "WY" },
  NE = { "CO", "IA", "KS", "MO", "SD", "WY" }, NV = { "AZ", "CA", "ID", "OR", "UT" },
  NH = { "MA", "ME", "VT" }, NJ = { "DE", "NY", "PA" }, NM = { "AZ", "CO", "OK", "TX", "UT" },
  NY = { "CT", "MA", "NJ", "PA", "VT" }, NC = { "GA", "SC", "TN", "VA" }, ND = { "MN", "MT", "SD" },
  OH = { "IN", "KY", "MI", "PA", "WV" }, OK = { "AR", "CO", "KS", "MO", "NM", "TX" },
  OR = { "CA", "ID", "NV", "WA" }, PA = { "DE", "MD", "NJ", "NY", "OH", "WV" }, RI = { "CT", "MA" },
  SC = { "GA", "NC" }, SD = { "IA", "MN", "MT", "ND", "NE", "WY" },
  TN = { "AL", "AR", "GA", "KY", "MO", "MS", "NC", "VA" }, TX = { "AR", "LA", "NM", "OK" },
  UT = { "AZ", "CO", "ID", "NM", "NV", "WY" }, VT = { "MA", "NH", "NY" },
  VA = { "DC", "KY", "MD", "NC", "TN", "WV" }, WA = { "ID", "OR" },
  WV = { "KY", "MD", "OH", "PA", "VA" }, WI = { "IA", "IL", "MI", "MN" },
  WY = { "CO", "ID", "MT", "NE", "SD", "UT" }, AK = {}, HI = {},
}

local byName = {}
for code, name in pairs(M.NAMES) do byName[name:lower()] = code end

-- "New York", "new york", "NY", "US-NY" -> "NY". Unknown -> nil.
function M.codeFor(region)
  if type(region) ~= "string" then return nil end
  local s = region:gsub("^%s+", ""):gsub("%s+$", "")
  local iso = s:match("^[Uu][Ss]%-(%a%a)$")
  if iso then s = iso end
  if #s == 2 and M.NAMES[s:upper()] then return s:upper() end
  return byName[s:lower()]
end

function M.areNeighbours(a, b)
  for _, n in ipairs(M.NEIGHBOURS[a] or {}) do
    if n == b then return true end
  end
  return false
end

function M.name(code) return M.NAMES[code] or code end

return M
