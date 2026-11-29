# BeamNG Cannonball: Game Design Document

**Status:** Draft v0.5 (2026-11-29)
**Owner:** Aidan (DeRamp)
**Target:** BeamNG.drive 0.40.x, running on top of BeamNG.Earth (TecnaGamer) as an add-on
**Release plan:** solo hobby project, public release on the BeamNG repo when ready

---

## 1. Vision

Drive the Cannonball Run, coast to coast across the real USA, in real time. Every minute you spend fueling, eating, sleeping, sitting with a wrecked car, or talking your way out of a ticket counts against the clock. The clock keeps running even when the game is closed.

The only reason you should ever crash is your own driving. Before a run starts, the mod checks your whole route for map glitches and fixes them, so the world is trustworthy at 100+ mph.

### Design pillars

1. **Real time, no shortcuts.** One wall clock. No time compression, no pausing the clock, no reloading a save to undo a mistake (outside Arcade).
2. **Trustworthy world.** Roads, bridges, overpasses, underpasses, traffic and GPS have to hold up at speed. Glitches are a bug in our mod, not part of the challenge.
3. **Consequences carry over.** Fuel, engine wear, police attention and time lost all persist through repairs and sessions.
4. **Lightweight.** BeamNG.Earth is already heavy. Every feature has a performance cost listed, and the default is off or cheap.
5. **Honest runs.** Once a run starts, settings lock. Runs produce a tamper-evident log, so a time can be trusted.

### Classic route (default)

Red Ball Garage, Manhattan, NY to the Portofino Hotel, Redondo Beach, CA: roughly 2,800 miles. Players can take any roads between the two, and can build other challenges, such as C2C2C or every-state runs, in the route editor (section 8).

---

## 2. Research summary and the add-on vs fork decision

### 2.1 BeamNG.Earth (what we build on)

Source: [TecnaGamer/BeamNG.Earth](https://github.com/tecnagamer/beamng.earth), README, `docs/ROADMAP.md`, `docs/ADDONS.md` (read 2026-11-29).

- **License:** MIT for the code. Map data carries its own terms (OpenStreetMap is ODbL and needs attribution; imagery and elevation sources have their own).
- **Activity:** very active. About 2.4k stars, 241 forks, 3,860 commits, 500+ open issues and 70+ open PRs. Public beta since 2026-10-16, tested on BeamNG 0.40.4.
- **Architecture:** three parts.
  - A game-engine Lua mod (`mod/beamng_earth/`).
  - A Python companion server (`server/earthd.py`) that runs beside the game and builds world data.
  - A Rust native module (`native/earthfast`) for heavy lifting.
- **World:** 512 m blocks streamed around the car with look-ahead, and a floating origin that rebases as you travel. Placement is deterministic from global coordinates. The far field is drawn to the horizon.
- **Roads:** built from OSM and painted into the terrain (no floating road surface). Bridge decks and tunnels exist. Short rail bridges are handled by dipping the road under them.
- **Navigation:** navgraph, GPS routes and place search are marked done (v1.7). Long-distance GPS for "Cannonball Run, ~4,500 km" is a stated upstream goal, which is good news for us.
- **Traffic:** AI traffic, signals and stop signs are marked done (v1.8), off by default.
- **Known issues that matter to us:** bumpy roads, coarse ground tiles over roads, non-colliding geometry over roads, sidewalks that pull the car down, roundabouts, underwater tunnels not done, and **streaming that can't keep up above 100 mph on Chicago highways**.

### 2.2 Extension points BeamNG.Earth already offers

- A Lua API, `beamngEarth_api` (v1): `pose()`, `place()`, `teleport()`, `gpsSet()`, `gps()`, `notify()`, `on()`.
- Game hooks: `onBeamNGEarthWorldReady`, `onBeamNGEarthTeleported`, `onBeamNGEarthRouteArrived`.
- A read-only companion feed on `127.0.0.1:47615` (`/v1/pose`, `/v1/stream` over SSE).
- An **add-on registry** with `beamngEarth_addon.json` manifests and `addonOptions`.
- Config through `BNE_*` environment variables.

### 2.3 Existing Earth add-ons (checked first, as asked)

- **Worldwide Trucking Career: Dangerous Contracts** (MadMerick01): a career/gameplay add-on. Worth reading as a reference for long-distance gameplay on Earth.
- **BeamNG.Earth Live GPS** (Leopri2008): a Python companion for GPS. Worth reading before we touch routing.
- **earthng** (Alezx311): a separate, pure-Lua prototype of a streamed real-world map (MIT, small and early). Not a base for us, but a fallback if BeamNG.Earth ever stalls.

No existing add-on fixes the bridge/overpass/underpass or traffic problems we care about. We will check the open BeamNG.Earth issues and PRs for each bug before writing our own fix.

### 2.4 Recommendation: add-on, with upstream contributions, and a fork only as a fallback

**Build as a BeamNG.Earth add-on.** Reasons:

1. Upstream already has the hooks we need for gameplay (pose, GPS, route arrival, world ready) and an official add-on system.
2. Upstream moves fast (thousands of commits). A hard fork would mean merging that churn forever, which is a lot of work for a solo project.
3. Long-distance GPS and AI traffic are already on upstream's roadmap, so a fork would duplicate their work.
4. MIT lets us read, patch and redistribute freely, so we lose nothing by starting as an add-on.

**Where an add-on isn't enough** (road geometry, bridge decks, collision over roads, navgraph edges), we use three layers, in order:

1. **Upstream PRs** for anything that is a general Earth bug. Everyone benefits, and we don't carry it.
2. **A patch layer in our add-on**: a data file of per-location overrides (keyed by OSM way id plus a bounding box) that our add-on applies when a block loads. For example "force bridge deck on way 123", "remove collision mesh X over road", "lower road by 0.3 m here", "add navgraph link". This needs one small upstream hook: a "block built" event that lets an add-on edit or veto geometry before it's finalized. We will propose that hook upstream first.
3. **A thin soft fork** only if upstream refuses a hook we can't live without. The fork would carry just those patches and be rebased on each upstream release.

**Open question to resolve in the first prototype:** can an add-on today change road and collision geometry for a block after it is generated? If yes, layer 2 works with no upstream change.

### 2.5 BeamMP and same-car co-drivers

**BeamNG.Earth already supports BeamMP** (since 1.6.0-beta; since 1.6.3 Earth servers have their own category in the BeamMP server browser). Hosting is a normal BeamMP server with BeamNG.Earth's server package and `Map = /levels/beamng_earth/info.json`. Each player runs the Earth app, which builds the world on their own PC, and the server keeps cars, positions and damage in sync. Sources: [Earth issue #4](https://github.com/TecnaGamer/BeamNG.Earth/issues/4), [Earth issue #94](https://github.com/TecnaGamer/BeamNG.Earth/issues/94). Upstream still describes it as in testing, and versions must match on every client.

That solves the hard part (both players seeing the same world). What's left for us is the co-driver role. BeamMP syncs vehicles that each belong to one player, and has no built-in "two players in one car". Since the co-driver stays in the driver's car, both clients are always in the same area, which is the case Earth's multiplayer handles best.

Our plan:

- **The driver's client owns the car** and is the only one simulating it.
- **The co-driver joins the same BeamMP server and spectates the driver's car** (BeamMP supports spectating other players' vehicles), so their client streams the same area.
- **Co-driver tools run over BeamMP custom events** (`TriggerServerEvent` / `TriggerClientEvent`) through a small server plugin we write. Both players can use every co-driver tool (section 7.3).
- **Driver swaps** move car ownership between clients. BeamMP doesn't support handing a car over directly, so a swap is: stop the car, save its full state (position, damage, fuel, parts), despawn it on one client, and respawn it on the other. This matches real life, since you have to stop to swap.
- **Risk:** same-car play and driver swaps are still unproven on Earth. They get their own spike in milestone M5 and can slip without blocking solo play.

### 2.6 Traffic, roadworks and weather data sources

| Need | Candidate | Live / historical | Licensing notes |
|---|---|---|---|
| Traffic volume by hour, weekday and season | FHWA Travel Monitoring (TMAS continuous count stations, Traffic Volume Trends) | Historical | US federal data, public domain. Best fit for "how busy is I-80 in Nebraska at 3 AM on a Tuesday in July". |
| Live traffic speed and flow | TomTom Traffic Flow API, HERE Traffic API | Live | **Not used.** Traffic is always historical (see the plan below). Terms also limit caching and redistribution. |
| Historical speeds on the national highway system | NPMRDS (INRIX data for FHWA, via RITIS) | Historical | Restricted to public agencies and their partners. **Not usable** for a public mod. |
| Regional speed data | Caltrans PeMS and similar state systems | Both | Free with registration, but coverage is one state each. Nice to have later. |
| Live incidents and closures | State 511 feeds | Live | Each state has its own terms and format. |
| Roadworks | USDOT Work Zone Data Exchange (WZDx) feeds | Live (little history) | Open spec, published by state DOTs. |
| Historical and live weather | NOAA / NWS (public domain), Open-Meteo (CC BY 4.0) | Both | Open-Meteo has a free historical API that is easy to call. |
| Sunrise, sunset, moon | Computed locally from date and coordinates | Both | No data source needed. |
| State boundaries | US Census TIGER/Line cartographic boundaries | Static | Public domain. Used for splits and police jurisdictions. |
| Gas stations, speed limits, speed cameras | OpenStreetMap (`amenity=fuel`, `maxspeed`, `highway=speed_camera`) | Static | ODbL, already used by BeamNG.Earth. |

**Plan:** traffic is always historical. FHWA hourly volume profiles are baked into a small table (a few MB, see section 7.1) and give a good average of what traffic should be like on any given day, past or future. There is no live traffic and no API key. Open-Meteo weather and WZDx roadworks are used as before.

---

## 3. Core loop

1. **Plan:** pick or edit a route, pick a start date and time, choose a ruleset preset, build and tune the car.
2. **Prepare:** pre-download and cache the route corridor, run the route validator, fix or report glitches.
3. **Lock and launch:** settings lock, the clock starts at the start line.
4. **Run:** drive, refuel, avoid police, manage damage, take breaks, swap drivers. The clock never stops.
5. **Finish:** cross the finish, the run is sealed, stats and the telemetry log are saved and can be exported or submitted.

---

## 4. The clock (real time)

- One authoritative clock: **wall-clock UTC**, recorded as the run's `startedAt`. Elapsed time is always `now - startedAt`.
- **No time compression.** A 26-hour run takes 26 real hours.
- **The clock ticks while the game is closed.** When you come back, elapsed time includes the time away. The car is exactly where you left it, parked.
- Fatigue, food, bathroom breaks and sleep are not simulated as meters. They happen in real life and the clock covers them.
- **In-game time of day** = chosen start date/time + elapsed real time. Close the game at 11 PM in-game, come back 8 hours later, and it's 7 AM in-game.
- **Clock integrity:** detect system clock changes (compare with a monotonic counter during a session and with an internet time check when online). A jump backwards or an unexplained jump flags the run as unverified, but doesn't end it.
- Pausing the game is allowed (for a phone call, say), but the clock keeps running.

---

## 5. Run setup

### 5.1 Start date and time

- The player picks a date and a local start time.
- **Past date:** historical traffic profile, historical weather and that day's sun position.
- **Today or a future date:** the same historical traffic averages for that weekday, hour and season, plus live or forecast weather, falling back to historical weather averages for that week of the year.
- Traffic is always the historical average for the chosen day, never live.
- The date also sets the season: daylight hours, holiday traffic peaks (Thanksgiving, July 4th), and winter weather in the Rockies.

### 5.2 Ruleset presets

Rules are configurable one by one. Presets set them all at once:

| Rule | Arcade | Standard (default) | Iron Man |
|---|---|---|---|
| Reload a save to undo | Yes | No | No |
| Crash repair wait | 10 s | Scales with damage (section 7.4) | Scales with damage, x2 |
| Engine damage and wear carry over through repair | No | Yes | Yes |
| Fuel carries over through repair | Yes | Yes | Yes |
| Swap car mid-run | Yes | No | No |
| Arrest | +15 min penalty | +2 h penalty, heat stays | Run ends |
| Car totaled (engine dead, can't move) | Free respawn, +10 min | Tow: +2 h, fixed | Run ends |
| Out of fuel | Tow to last station passed, time scales with tow distance (section 7.5) | Tow to last station passed, time scales with tow distance (section 7.5) | Run ends |
| Police | Low | Realistic | Realistic |
| Aggressive police (option) | Off | Off | Off |
| Countermeasures (radar detector, jammer, etc.) | Always allowed | Always allowed | Always allowed |
| Leaderboard class | Unranked | Ranked or Open | Ranked or Open (Iron Man tag) |

Any change to a preset marks the run "Custom" (unranked).

### 5.3 Car rules and classes

- Before the run, the player can build and tune their car freely in the normal BeamNG garage.
- **Ranked class:** stock BeamNG vehicles and stock parts only, plus this mod's own countermeasure parts (section 7.3). Checked by comparing every part and its source against the base game's file list. Any modded part, vehicle or config file from a mod drops the run to Open.
- **Open class:** anything goes, including modded cars and parts.
- The car's config is fingerprinted (a hash of the part tree and tuning values) and stored with the run.
- **After launch:** no part changes. Tuning changes are allowed only where a real driver could do them at a stop (tire pressures). Mid-run car swaps follow the preset (section 5.2).

### 5.4 Lockouts after launch

Once the run starts, these are disabled or flag the run:

- World editor, Lua console, free camera teleporting, vehicle teleport and "recover vehicle" outside the repair system.
- Physics speed changes (slow motion and speed-up).
- Spawning or swapping vehicles (except where the preset allows it).
- Changing traffic density, police settings, weather or time of day.
- Loading new mods or turning mods on or off (mod list hash is checked on each session start).
- Changing the challenge. (You can still leave your planned route while driving; see section 8.3.)

Honest caveat: a single-player PC mod can't be fully cheat-proof. The goal is to make cheating deliberate and detectable, not impossible (section 10).

---

## 6. World trust: route preparation and glitch fixing

This is the system that makes "you only crash from user error" true.

### 6.1 Pre-download, render and cache

- The route editor computes a **corridor**: the route polyline plus a buffer (default 500 m each side, wider at interchanges).
- The player can pre-download every block in the corridor before the run, so streaming never has to fetch from the network at speed. This directly targets upstream's "loading can't keep up above 100 mph" issue.
- Options: download only, download and pre-build (terrain, roads, collision baked to disk), and cache size limit.
- The tool shows estimated disk size and time before starting, and resumes if interrupted.
- At run time, a **look-ahead budget** loads further ahead the faster you drive, using only the cached corridor.

### 6.2 Route validator (runs in game, before the run)

The validator walks the whole route through the pre-built corridor and runs checks on the actual geometry the player will drive on. It doesn't need to drive the route in real time.

Checks (each one is a rule with a severity):

- **Surface continuity:** cast rays down every few metres along each lane. Flag gaps, steps over a set height, and sudden slope changes.
- **Bridge decks:** where OSM says `bridge=yes`, confirm a deck with collision exists along its whole length and lines up with the approach roads.
- **Overpasses:** check that nothing with collision sits inside the road's clearance envelope (default 5 m high) unless it's a tagged tunnel or bridge structure meant to be there.
- **Underpasses and tunnels:** confirm the road under a structure isn't buried or blocked, and that tunnel walls don't intrude into lanes.
- **Floating or buried roads:** compare road height to terrain height.
- **Stray collision:** buildings, sidewalks, poles or "non-colliding geometry over roads" inside the lane envelope.
- **Navgraph:** confirm the route is continuous on the navgraph, ramps connect, and lane counts and one-way flags match.
- **Speed limits and signs:** confirm a speed limit exists for each segment (needed for police).
- **Fuel range:** confirm no gap between gas stations is longer than the car's range plus a margin.

Optional "probe drive" for flagged spots only: an AI car drives 1 km either side of each flagged location at the posted speed plus 30%, and records wheel contact, sudden impacts and suspension spikes.

### 6.3 Automatic fixes

- Each check that fails proposes a fix from the patch layer (section 2.4): flatten, raise or lower a segment, force a bridge deck, clear collision, add a navgraph link.
- Fixes are stored in a **patch file**: a list of `{ osmWayId, bbox, fixType, params, source, version }`.
- Three sources of patches, applied in order:
  1. Shared patches shipped with the mod (and downloaded as updates).
  2. Automatic patches the validator generated for this route.
  3. Manual patches made in the glitch inspector.
- After fixes are applied, the validator runs again on just those spots to confirm they're fixed.
- A route is "cleared" only when no blocking issues remain. Ranked runs require a cleared route.

### 6.4 Glitch inspector and reporting

- A tool that lists every flagged spot, lets you fly there, see the geometry and the OSM tags, and try fixes.
- **Report button:** packages the location, OSM way ids, BeamNG.Earth version, our mod version, the check that failed, a screenshot and the patch attempted.
- Reports go to a small relay service we host that opens a GitHub issue in our repo (the game never holds a GitHub token). If the report is an upstream Earth bug, the issue gets an "upstream" label so it can be forwarded.
- During a run, a hotkey files a report with the last 30 seconds of telemetry. A crash at a reported spot can be marked "game fault" for review, but doesn't refund time automatically.

---

## 7. Gameplay systems

### 7.1 Traffic

- Uses BeamNG.Earth's AI traffic, which uses BeamNG's own traffic system.
- **Density** comes from the FHWA hourly volume profile for the road type, state, weekday, hour and month, scaled to a small vehicle pool.
- **Speed** comes from historical profiles, else the speed limit plus a realistic offset.
- Rush hour in big cities, empty interstates at night, holiday peaks and roadworks slowdowns.
- Roadworks from WZDx: lane closures, lower speed limits, and higher fines and police presence.
- **Performance:** every AI car in BeamNG is a full soft-body vehicle, which is expensive. Traffic uses a small pool (default 8, max set by the player) recycled around the player, and favours simple vehicles. Dense traffic is shown with cheaper means where possible (more parked cars, traffic further ahead) rather than more simulated cars.
- Traffic data is pre-baked into a compact table: about 50 states x 6 road classes x 24 hours x 7 days x 12 months of numbers is roughly 600k values, a few MB at most.

### 7.2 Police

Built on BeamNG's existing police and pursuit system, extended with our own state-level rules.

**Realistic by default.** On Standard and Iron Man, police behave like real highway patrol: real-world trap density, response times and pursuit behaviour, with no rubber-banding or boosted cars. **Aggressive police** is a separate option on any preset, off by default, for players who want more traps, faster response and harder pursuits. Arcade uses lighter police.

- **Speed traps:** stationary units placed along the route. Density depends on the state, road type, time of day and current heat. Real enforcement patterns inform the defaults (for example "speed enforced by aircraft" stretches and known heavy-enforcement states), set per state in a data file.
- **Patrols:** moving police in traffic.
- **Aircraft enforcement:** marked zones where speeding is timed from the air. No chase; you get stopped further down the road.
- **Detection:** a trap "sees" you based on line of sight, range and radar or laser type.
- **Outcomes when caught:**
  - **Pull over:** stop and take a ticket. Costs real time (default 10 to 20 minutes) and raises heat.
  - **Flee:** a pursuit starts. Escaping costs no time but raises heat sharply. Getting caught after fleeing means arrest (see presets).
- **Heat (per state):** a number for each state that rises when you're caught or flee, and slowly falls over time. Higher heat means more traps, more patrols, faster response, and roadblocks at high levels. Heat in one state doesn't carry into the next, except a small "BOLO" bump into the neighbouring state if you fled across the line.

### 7.3 Police countermeasures and co-driver tools

Both driver and co-driver can use all of these. Solo players get them too, operated by the driver.

Countermeasures are **always allowed, in every state and every preset**. It's a Cannonball; the law isn't part of the rules. Getting stopped with them costs no extra time.

**Countermeasures are car parts.** Every item below is installed in BeamNG's normal car customization (parts) menu before the run, in a "Cannonball" parts category, just like any other part. They have real weight and mounting spots, and roof-mounted items add drag, so you can't take everything without a cost. Countermeasure parts from this mod are the one exception to the stock-only rule, so they're allowed in Ranked class (section 5.3). Like any part, they can't be changed after launch.

**Detection**
- **Radar detector:** alerts on X, K and Ka bands at range, with realistic false alerts (automatic doors, other cars' blind spot sensors). Options: GPS lockouts that learn and mute false alerts you've passed before, and arrow direction (front or rear).
- **Laser (lidar) detector:** alerts when a lidar gun hits you. Usually too late on its own, which is why the jammer exists.
- **Police scanner:** hear police radio for the area you're in. Gives a short warning when a unit is called about a speeding car, and when a pursuit or roadblock is being set up ahead.
- **Aircraft tracker (ADS-B style):** shows police and state patrol aircraft on the map, so you know when an aircraft enforcement zone is actually being watched.
- **Speed trap database:** known trap spots and aircraft zones from earlier runs, shown on the map. Fed by your own past runs (and later the community), so it's never perfect.

**Seeing**
- **Thermal vision (night):** a thermal camera view the co-driver (or the driver, on a small HUD inset) can switch to. It shows warm engines, people and parked police cars clearly in the dark, even with their lights off in a median or behind a sign. Range and field of view are limited, and it washes out in hot weather and daylight. Built as a cheap shader plus highlighting of nearby AI vehicles the game already knows about, so it adds no extra render pass. Options: forward-mounted (wide) or roof-mounted (longer range, more drag).
- **Night vision (low-light):** a cheaper, wider alternative to thermal. Brightens the scene but doesn't make hidden police stand out.
- **Spotter view:** the co-driver can look far ahead along the route (a "binoculars" camera) to spot police and traffic.

**Defense**
- **Laser jammer:** reduces lidar detection range, so a lidar gun gets no reading until you're close enough to slow down.
- **Light kill switches:** turn off brake lights, tail lights or all lights at night so you're harder to spot from behind. Driving dark at speed is very risky, and getting seen with lights off raises heat.
- **License plate cover / tint:** reduces the chance an aircraft or camera match can be tied to you, which lowers the heat bump from a pass you weren't stopped for.

**Information**
- **CB radio / Waze-style reports:** simulated reports from other drivers about police ahead, with a delay and some wrong reports.
- **Route and fuel planning:** see the next gas stations, fuel range, roadworks and weather ahead; reroute around closures.
- **Traffic and weather overlay** on the map.

Every item is a separate module that can be turned off. Each one is checked against the performance rules in section 12, and nothing that needs a second camera render (like a live rear-view thermal) is in by default.

### 7.4 Crashes, damage and repair

Based on the idea of the "slow auto repair" mod: after a crash you have to wait for the repair to finish.

- **Repair wait time** scales with damage: `wait = base + k x damage`, set by the preset. A light scrape is a few seconds; a big wreck is minutes. The clock keeps running.
- During the wait, the car is stopped and the repair progresses visibly.
- **What carries over through a repair (Standard and Iron Man, except fuel, which carries over on every preset):**
  - Fuel level, on every preset (a repair never refills the tank).
  - Engine damage and wear: before the repair, we save the powertrain's damage values (engine, radiator, oil, transmission); after the repair, we put them back.
  - Tire wear.
- **What gets fixed:** body panels, suspension and steering geometry, so the car is drivable.
- **Totaled:** if the engine is dead or the car can't move, the preset decides (tow, respawn or run over).
- **Crash time penalty:** the repair wait is the main penalty. Presets can add a flat penalty per crash on top.
- Crashes are logged with location, speed, damage and state, for splits.

### 7.5 Fuel and refueling

- Fuel use comes from BeamNG's own powertrain simulation. No fake numbers.
- **Gas stations** come from OSM (`amenity=fuel`). You have to stop at a pump to refuel.
- **Fill rate:** realistic, about 8 to 10 gallons per minute, so a full tank takes real minutes.
- Optional: diesel only at stations that have it, station opening hours, and fuel prices as a stat.
- **Auxiliary fuel tanks** (a classic Cannonball trick) are allowed in Open class, and in Ranked only if built from stock parts.
- **Fuel always carries over through a repair** on every preset. A repair never refills the tank.
- **Running out of fuel (Arcade and Standard): tow to the last station you passed.** The car is towed back along your route to the last gas station you drove past, and you refuel and drive on from there. Time added = tow dispatch wait (default 30 min) + tow distance / tow speed (default 45 mph). So running dry 10 miles past a station costs about 43 minutes, and 60 miles past costs about 1 h 50 min, plus the miles you have to drive again. Both values are settings.
- **Running out of fuel (Iron Man): the run ends.**

### 7.6 Driver swaps and co-driver (multiplayer)

- One car only for now. Up to one co-driver (more passengers may come later).
- See section 2.5 for how it works over BeamMP.
- A swap needs the car stopped. It takes real time (default 60 s minimum), just like in real life.
- If the co-driver disconnects, the run goes on solo. If the driver disconnects, the car stays parked until they reconnect or the co-driver takes over by a swap.
- Both players see the same HUD stats and the same clock.

### 7.7 Weather and daylight

- Weather follows the historical or live data for each place and time along the route, smoothed so it changes gradually.
- Uses only what BeamNG supports: cloud, fog, time of day and wet roads (grip) where available. No new heavy weather effects unless they are cheap.
- Night driving is real: headlights matter, and traffic and police patterns change at night.

---

## 8. Route editor and challenges

The route editor separates **what you have to do** (the challenge) from **how you get there** (your route). Leaderboards rank challenges, so two players on different roads still compete on the same board.

### 8.1 Challenges

A challenge is the set of rules that defines a run type:

- **Start point** and **finish point** (each a small zone, such as the Red Ball Garage or the Portofino Hotel).
- Optional **required checkpoints**: places you must reach, in a fixed order or in any order.
- Optional **required areas**: for example "enter every one of the 48 contiguous states", checked with the TIGER state boundaries.
- Optional limits: maximum distance, and road types not allowed.

Built-in challenges:

| Challenge | Rules |
|---|---|
| **Cannonball (C2C)** | Red Ball Garage, NYC to the Portofino Hotel, Redondo Beach. Any roads. |
| **C2C2C** | NYC to Redondo Beach and back to NYC. The turnaround point is a required checkpoint. |
| **48 States** | Enter every contiguous state, in any order. Start and finish are the player's choice, but they are part of the challenge, so runs with the same start and finish share a board. |
| **Reverse Cannonball** | Redondo Beach to NYC. |
| **Custom** | Any start, finish, checkpoints and areas the player sets. Custom challenges can be shared, and anyone running the same one shares its board. |

A challenge is identified by a hash of its rules (start and finish zones, checkpoints, areas, order), so the same challenge always gets the same board, wherever it came from.

### 8.2 Building your route

- **Start and finish** come from the challenge. For a custom challenge, pick them on the BeamNG.Earth world map or by address search.
- **Shape the route between them, point to point:** add, drag and delete via points anywhere along the route, pick between alternatives the router suggests for each leg, and mark roads as "must use" or "avoid". Via points only guide your own route, unlike the challenge's required checkpoints.
- **Routing:** uses BeamNG.Earth's navgraph and `gpsSet()`. Long routes are split into legs between points, so the router never has to solve the whole country in one go. This is where the "minor tweaks to GPS routing" happen: leg splitting, preferring interstates, and avoiding roads the validator flagged.
- **Area challenges (48 States):** the editor suggests a state order and a route through them, then you adjust it. It shows which states the current route covers and which are still missing.
- **Stats preview:** total miles, states crossed, estimated time at a chosen average speed, fuel stops needed for the chosen car, and how many corridor blocks need downloading.
- **Start time:** date and time picker (section 5.1).
- **Save and share:** routes are small files (the challenge, the via points and settings) that can be shared. Several routes can be saved for the same challenge.

### 8.3 Leaderboards and route choice

- **Leaderboards are per challenge, not per route.** Any route counts on the same board as long as the challenge is the same: same start and finish, and the same checkpoints and areas if it has any.
- The run record stores both the challenge hash (which board it goes on) and the route hash (which roads were planned), so people can see and copy the routes fast runs used.
- **A run is valid when the telemetry shows** it left the start zone, reached every required checkpoint and area (in order, if the challenge says so), and finished in the finish zone.
- **Leaving your planned route mid-run is allowed**, because real drivers detour around closures and police. Your route is a plan, not a rule. Roads outside the pre-cached, validated corridor stream live and haven't been checked, so the HUD warns you when you leave the corridor, and a glitch there can't be marked "game fault".
- Ranked runs still need the planned route to be cleared by the validator before the start (section 6.3).

---

## 9. Statistics, HUD and saves

### 9.1 Tracked statistics

- Elapsed real time, distance driven, distance left.
- **Average speed** = distance driven / elapsed time (includes all stops).
- **Moving average** = distance driven / time moving.
- **Pace** (the key stat): projected finish time = elapsed time + distance left / average speed. Also shown as projected total run time and as ahead or behind the record and leaderboard markers (section 9.4).
- Top speed, time above set speeds, time stopped (fuel, repair, police, breaks).
- Fuel used, fuel stops, fuel economy.
- Crashes, repair time, damage taken.
- Police: traps passed, times caught, pursuits, escapes, tickets, heat per state.
- Driver time per player (for co-driver runs).
- In-game time and local time zone for the car's current position.

### 9.2 Splits by state

- Every stat can be split by state, using TIGER state boundaries along the route.
- Also by leg (between waypoints), by day, and by driver.

### 9.3 Configurable UI

- A HUD built from widgets the player can turn on, move and resize (as BeamNG UI apps).
- Default HUD: clock, pace, distance left, fuel range, speed limit, radar detector, heat for the current state.
- A splits table widget where the player chooses which stats are columns and which split (state, leg, day, driver) are rows.
- A full stats screen in the menu.
- Layouts are saved and can be shared.

### 9.4 Record and leaderboard markers

Pace is compared against real Cannonball history and against other players.

- **Historical records:** a built-in table of coast-to-coast record runs. Each record becomes a marker that shows where that team would have been at your current elapsed time, and your ETA versus their finish. When your projected finish is about to beat a record, the HUD shows it coming up ("Bolian 2013, 28:50: you're projected 22 min ahead") and a callout when you pass it.
- Default record table (from [Wikipedia: Cannonball Run challenge](https://en.wikipedia.org/wiki/Cannonball_Run_challenge)). Routes and start/finish points varied, so these are compared by elapsed time only, and each entry notes its route:

| Year | Time | Team | Car |
|---|---|---|---|
| 1933 | 53:30 | Erwin "Cannon Ball" Baker | Graham-Paige Blue Streak 8 |
| 1964 | 48:09 | Stanley Rosenthal, Skip Jaehne | Sunbeam Imp Sport |
| 1971 | 40:51 | Brock Yates Sr and Jr, Steve Smith, Jim Williams | Dodge Custom Sportsman |
| 1971 | 35:54 | Dan Gurney, Brock Yates | Ferrari Daytona |
| 1975 | 35:53 | Jack May, Rick Cline | Ferrari Dino 246 GTS |
| 1979 | 32:51 | Dave Heinz, Dave Yarborough | Jaguar XJS |
| 1983 | 32:07 | David Diem, Doug Turner | Ferrari 308 (US Express) |
| 2006 | 31:04 | Alex Roy, Dave Maher | BMW M5 |
| 2013 | 28:50 | Ed Bolian, Dave Black, Dan Huang | Mercedes CL55 AMG |
| 2019 | 27:25 | Arne Toman, Doug Tabbutt, Berkeley Chadwick | Mercedes E63 AMG |
| 2020 | 26:38 | Chris Allen, James Allen, Kale Odhner | Audi A8 (disputed) |
| 2020 | 25:39 | Arne Toman, Doug Tabbutt, Dunadel Daryoush | Audi S6 (current accepted record) |

  Disputed runs are labeled as disputed. Claims shown to be false (such as the 2020 solo 25:55) are left out. The table is a data file, so it's easy to update.
- **Historical records have no position data**, so their marker assumes an even average speed along your route, and only applies to the Cannonball challenge (distance = their average speed x your elapsed time). This is labeled as an estimate.
- **Leaderboard markers:** runs of the same challenge from the leaderboard (and your own past runs) are shown the same way, using their real 1 Hz telemetry, so the marker is where they actually were at that elapsed time, even if they took different roads. The gap is shown as the difference in projected finish time, since distance left is not comparable across routes. The player picks which ones to show: world best, best in class, friends, personal best, or a time just ahead of their pace.
- Markers show on the map and minimap, and as a list in a HUD widget sorted by gap. Far-away markers are drawn as a simple dot with a label, not a car, so they cost almost nothing.
- Offline, the HUD uses the built-in record table and your local runs; leaderboard markers need the leaderboard service (milestone M7).

### 9.5 Saves

- One save per run, written often (every few seconds and on every important event). It holds the car's full state, run state and the stats so far.
- **Standard and Iron Man:** you can quit and resume, but you can't go back. The save is append-only: a run log plus the latest snapshot.
- **Arcade:** a few manual save slots you can reload.
- Several runs can exist at once (different routes), each in its own folder.

### 9.6 Telemetry log, heatmap and ghost (data size study)

What we can afford to record over a ~30-hour run:

| Option | What's in it | Rough size per 30 h run |
|---|---|---|
| **Full BeamNG replay** (soft-body recording) | Every node of the car each frame | Far too big. BeamNG replays are already large for a few minutes. Not viable for a whole run. |
| **Pose ghost at 10 Hz** | Position (12 B), rotation (8 B packed), speed, steering, throttle, brake, gear (~12 B) = ~32 B per sample | ~1.08M samples, ~35 MB raw, roughly 8 to 12 MB compressed (delta-encoded). Fine. |
| **Telemetry log at 1 Hz** | Position, speed, fuel, damage, heat, events | ~110k rows, ~3 to 5 MB raw, ~1 MB compressed. Small. |
| **Heatmap** | Speed, crashes and police events binned along the route | Under 1 MB. Built from the telemetry log, not recorded separately. |

**Decision:**

- Always record the **1 Hz telemetry log** plus an **event log** (crashes, fuel stops, police, swaps, saves). This is what the run record is built from, and what gets uploaded.
- Build the **heatmap** from the telemetry log after the run, or live.
- Offer an optional **10 Hz pose ghost** (default off). It's not a full replay (no soft-body damage), but it's enough to show a ghost car on the same route and is small enough to keep locally.
- Full BeamNG replays stay off, except the short "last 30 seconds" clip used for glitch reports.

---

## 10. Run validation and leaderboards

- **Tamper-evident log:** each telemetry block includes the hash of the block before it (a hash chain), plus the mod version, mod list hash, car fingerprint, challenge hash, route hash and ruleset.
- **Plausibility checks** when a run is submitted: no impossible speeds or jumps, fuel use matches distance, clock checks passed, and the start, finish and every required checkpoint and area reached (section 8.3).
- **One board per challenge** (section 8.3), with every route choice on the same board.
- **Classes on the board:** Ranked (stock), Open (modded), each with Standard and Iron Man tags. Custom rulesets and Arcade are unranked.
- **Leaderboard service:** a small hosted service, later. The first public versions can just export a run file people can share.
- Honest limits: a determined cheater on their own PC can fake a log. The board accepts that and relies on checks, replays of the telemetry and community reporting.

---

## 11. Main menu integration

- A **"Cannonball" tile on the BeamNG main menu** that opens our own UI: Continue run, New run, Route editor, Garage, Route prep (download and validate), Stats and runs, Settings.
- Exact mechanism to confirm in the first prototype: how a mod adds a main menu tile in BeamNG 0.40 (the UI is a mod-able Vue/HTML layer, and other gameplay mods add menu entries).
- Requires BeamNG.Earth installed; the tile shows a clear message and a link if it isn't, or if the versions don't match.

---

## 12. Performance approach

A full performance-features section comes later. For now, these rules apply to every system:

- Nothing runs every frame unless it has to. Gameplay logic ticks at low rates (1 to 10 Hz).
- All heavy work (route validation, traffic tables, patch generation) happens before the run, not during it.
- Data files are compact binary or small tables, loaded per state or per leg, not the whole country at once.
- Traffic and police use small pools that are recycled.
- Every feature has an off switch, and each one's cost is measured on a reference PC.
- The UI updates at low rates and avoids redrawing big tables every frame.

---

## 13. Testing and tools

The goal: a crash is always the player's fault. The test tools prove it.

- **Unit tests:** Lua logic (clock, pace, fuel carryover, heat, rules) with a Lua test runner, and the Python parts (data baking, relay service) with pytest. Run on every commit in GitHub Actions.
- **Data tests:** traffic tables, police data per state, state boundaries and patch files are checked for format and sanity in CI.
- **Route validator tests:** a set of known bad spots (bridges, overpasses, underpasses from the issue tracker) that must be detected and then fixed. Every fixed glitch becomes a test case.
- **In-game integration tests:** scripted scenarios run through BeamNGpy (BeamNG's Python automation library) on a PC with the game: drive a section at speed with AI, crash and repair, refuel, get pulled over, close and resume. These can't run in cloud CI because they need the game, so they run on Aidan's PC.
- **Soak test:** an AI-driven multi-hour run on a long stretch to catch memory growth and streaming stalls.
- **Debug overlay:** shows validator flags, patch areas, the lane envelope, traffic spawn points, police detection ranges and block loading.
- **Glitch inspector and reporting:** section 6.4.

---

## 14. Architecture

```
BeamNG.drive
├── BeamNG.Earth (upstream, MIT)         world, roads, navgraph, GPS, traffic
└── BeamNG Cannonball (this mod, add-on)
    ├── lua/ge/extensions/cannonball/
    │   ├── run.lua          run state, clock, lockouts, saves
    │   ├── rules.lua        presets and rule checks
    │   ├── route.lua        route files, legs, GPS integration
    │   ├── prep.lua         corridor download, cache, validator, patches
    │   ├── police.lua       traps, patrols, heat, outcomes
    │   ├── traffic.lua      density and speed from data tables
    │   ├── fuel.lua         stations, refuel, range
    │   ├── repair.lua       timed repair, damage carryover
    │   ├── stats.lua        stats, splits, pace
    │   ├── telemetry.lua    logs, hash chain, ghost
    │   ├── mp.lua           BeamMP co-driver events (optional)
    │   └── report.lua       glitch reports
    ├── lua/vehicle/         small vehicle-side helpers (damage snapshot, fuel)
    ├── ui/                  main menu tile, HUD widgets, route editor, stats
    └── data/                traffic tables, police by state, laws, patches
├── tools/                   data baking scripts, validator test runner
├── server/beammp/           BeamMP server plugin for co-drivers
└── services/relay/          glitch report relay (later), leaderboard (later)
```

Talks to BeamNG.Earth only through `beamngEarth_api`, its hooks, its add-on manifest and (if needed) a small "block built" hook we propose upstream.

---

## 15. Legal and licensing

- **Our code:** MIT (matching BeamNG.Earth) unless Aidan prefers something else.
- **BeamNG.Earth:** MIT. We depend on it, we don't bundle it.
- **OpenStreetMap:** ODbL. Show attribution in the mod and its credits.
- **FHWA, NOAA, Census data:** US public domain. Credit them anyway.
- **Open-Meteo:** CC BY 4.0, needs attribution.
- **TomTom / HERE:** not used, since traffic is historical only.
- **NPMRDS:** not used (restricted to agencies).
- **BeamNG:** follow the BeamNG modding and repository terms when publishing. No paid features.
- **"Cannonball":** use it as a description of the classic run. Check the name is fine before public release.
- **Real laws:** the mod is a game. Add a clear note that it doesn't encourage real-world speeding.

---

## 16. Milestones

| # | Milestone | What's done at the end |
|---|---|---|
| M0 | Repo and research | This GDD, repo layout, CI skeleton |
| M1 | Prototype on Earth | Menu tile, run start and clock, route set with GPS, basic HUD with pace. Confirms the add-on hooks and main menu mechanism. |
| M2 | World trust | Corridor cache, route validator, patch layer, glitch inspector and reports. Checks the official route end to end. |
| M3 | Core rules | Presets, lockouts, saves, timed repair with carryover, fuel and stations, telemetry log |
| M4 | Police and traffic | Traps, patrols, heat per state, countermeasures, data-driven traffic, weather |
| M5 | Co-driver | Same-car spike on Earth's BeamMP support, then co-driver tools and driver swaps |
| M6 | Stats and polish | Splits by state, configurable UI, record markers, heatmap, optional ghost, performance pass |
| M7 | Public beta | Docs, credits, BeamNG repo release, run export, then the leaderboard and leaderboard markers |

---

## 17. Open questions

1. Can an add-on edit a block's road and collision geometry today, or do we need the upstream "block built" hook? (Answered in M1.)
2. Does same-car play work cleanly on Earth's BeamMP support, including floating-origin rebases and driver swaps? (M5 spike.)
3. Should tickets cost money (a budget for the run) as well as time?
4. Code license: MIT, or something else?
5. Should the shared patch file be downloaded automatically, or shipped only with mod updates?
