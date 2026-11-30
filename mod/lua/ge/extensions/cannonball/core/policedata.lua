-- Police defaults by state (GDD section 7.2). Pure data.
--
-- These are game defaults inspired by common reputations (heavy enforcement
-- states, "speed enforced by aircraft" signs), not real statistics. They are
-- kept here so they're easy to tune and test.
--   traps     speed traps per 100 miles of highway in daytime, before heat
--   tolerance mph over the limit before an officer stops you
--   aircraft  this state has aircraft enforcement stretches
--   ticket    multiplier on the ticket stop time
local M = {}

M.DEFAULT = { traps = 1.2, tolerance = 9, aircraft = false, ticket = 1 }

M.STATES = {
  NY = { traps = 1.6, tolerance = 9 }, NJ = { traps = 1.8, tolerance = 8 }, PA = { traps = 1.4, aircraft = true },
  OH = { traps = 2.0, tolerance = 7, aircraft = true }, IN = { traps = 1.6, aircraft = true },
  IL = { traps = 1.5 }, MO = { traps = 1.3 }, KS = { traps = 1.0, aircraft = true }, OK = { traps = 1.2 },
  TX = { traps = 1.3, tolerance = 9 }, NM = { traps = 1.1 }, AZ = { traps = 1.4, aircraft = true },
  CA = { traps = 1.7, tolerance = 10, aircraft = true }, NV = { traps = 1.0 }, UT = { traps = 1.1 },
  CO = { traps = 1.2 }, NE = { traps = 0.9 }, IA = { traps = 1.1 }, WY = { traps = 0.6, tolerance = 10 },
  MT = { traps = 0.5, tolerance = 12 }, ND = { traps = 0.5 }, SD = { traps = 0.6 }, VA = { traps = 2.2, tolerance = 6,
    aircraft = true, ticket = 1.3 }, MD = { traps = 1.7 }, DE = { traps = 1.8 }, GA = { traps = 1.6 },
  TN = { traps = 1.4 }, AR = { traps = 1.1 }, KY = { traps = 1.2 }, WV = { traps = 1.3 }, FL = { traps = 1.6,
    aircraft = true }, NC = { traps = 1.5, aircraft = true }, SC = { traps = 1.4 }, AL = { traps = 1.2 },
  MS = { traps = 1.2 }, LA = { traps = 1.3 }, MI = { traps = 1.2 }, WI = { traps = 1.2 }, MN = { traps = 1.3,
    aircraft = true }, ID = { traps = 0.9 }, OR = { traps = 1.3 }, WA = { traps = 1.4, aircraft = true },
  CT = { traps = 1.6 }, RI = { traps = 1.5 }, MA = { traps = 1.6 }, VT = { traps = 1.1 }, NH = { traps = 1.1 },
  ME = { traps = 1.0 }, DC = { traps = 2.5, tolerance = 5 },
}

function M.get(state)
  local s = M.STATES[state] or {}
  return {
    traps = s.traps or M.DEFAULT.traps, tolerance = s.tolerance or M.DEFAULT.tolerance,
    aircraft = s.aircraft or M.DEFAULT.aircraft, ticket = s.ticket or M.DEFAULT.ticket,
  }
end

return M
