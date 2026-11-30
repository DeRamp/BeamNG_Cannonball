# In-game test procedure

How to check a build of BeamNG Cannonball on your PC. The steps are ordered so the problems that block everything
else show up first, and each later section only needs the ones before it. Every step has an ID (like `T4.2`), what
to do, and what you should see. Tick the box when it matches.

**Time:** about 10 minutes for sections 0 and 1 (the blockers), about two hours for everything except
multiplayer and the soak test. Section 2 (overpasses) matters most.

**Assumed versions** (not confirmed yet, tell us yours in any report): BeamNG.drive 0.40.x and the current
BeamNG.Earth public beta (modding API 1.6 or newer; 1.8 is the newest we know of).

## If something fails

1. Note the step ID.
2. Open the **Cannonball: Report a bug** app and press **Report a bug**. Your browser opens a GitHub bug form with
   the mod version, game version, map, vehicle and the last log lines already filled in.
3. Put the step ID in the title (for example `T3.4: prep never finishes planning`), and paste the self-test result
   (step `T1.4`, it's on your clipboard after you run it) into "What happened".
4. Submit. Then carry on with the next section unless the step says **STOP**.

A failed step marked **STOP** means later sections can't work. Report it and stop there.

Glitches the route validator finds have their own **Report** button in the Route prep app (`T3.6`); those reports
include the location, the check that failed and the suggested fix.

## Shortcuts

The **Cannonball: Debug** app skips the slow parts: teleport to the start or any stop, start the clock without
driving out of the zone, skip the clock, empty the tank, put a gas station or a speed trap in front of you. Every
shortcut that changes a run marks it **DEBUG** (unranked), which is expected while testing. The test routes
(`Test: Manhattan streets`, `Test: George Washington Bridge`) are short and always unranked.

---

## 0. Set up (5 min)

- [ ] **T0.1** Build the zip: `./tools/build.sh` (or download `cannonball.zip` from the PR's branch).
  Copy `dist/cannonball.zip` to `<BeamNG user folder>/current/mods/`.
  BeamNG.Earth must be installed and turned on in the mod manager.
- [ ] **T0.2** Start the game and load BeamNG.Earth's level. Wait until the world has loaded round the car.
- [ ] **T0.3** Open the UI apps menu and add all the Cannonball apps: **HUD**, **Menu**, **Debug**, **Route prep**,
  **Splits and markers**, **Co-driver**, **Report a bug**.
  - Expected: all seven are listed under the gameplay or debug category and appear on screen.

## 1. Blockers (5 min)

- [ ] **T1.1** The **HUD** app shows "No run" and no warning in orange.
  - If it says BeamNG.Earth isn't installed or the API is too old: **STOP**, report it with your Earth version.
- [ ] **T1.2** Open the console (`~`) and look for red lines that mention `cannonball`.
  - Expected: none. **STOP** if an extension failed to load (the line names the file).
- [ ] **T1.3** In the Debug app press **Run self-test**.
  - Expected: every line is PASS. "Speed limit" can fail if you're off a road; drive onto a road and run it again.
- [ ] **T1.4** The self-test result is on your clipboard. Paste it somewhere (you'll put it in any report).
  - Any FAIL on "Earth API", "Player pose", "Save folder" or "UI hook" is a **STOP**.

## 2. Overpasses: the dips and AI traffic (most important, 35 min)

The fixes Aidan cares most about. Every button below is in the **Debug** app.

**The sharp "-_-" dips under overpasses.** Route prep now reads the road under a deck (not the deck), and bad
stretches get dark grey smoothing plates with collision laid on the road, ramping in and out as gently as the
headroom allows (at least 4.5 m is kept).

- [ ] **T2.1** Find an overpass with the sharp dip (one you know, or drive **Test: I-95 overpasses**). Drive through
  it at 60 mph and note how bad it is.
- [ ] **T2.2** Stop on the road under the overpass, facing through it, and press **Prep: probe here**.
  - Expected: "N under a structure" with N above 0, and issues such as `step` or `bump`, not `clearance`. If it
    says 0 under a structure while you're under the deck, the probe is still reading the deck: report it.
- [ ] **T2.3** Back up 100 m, face the overpass and press **Road: fix bumps here**.
  - Expected: "Fix here: N issues, 1 or more fixes, M plates", and plates appear on the road through the dip.
- [ ] **T2.4** Look at the plates up close (screenshot them).
  - Expected: they sit on the road, follow its line, and meet the road with no lip at either end. Not floating, not
    buried, not twisted, not across the wrong lanes.
- [ ] **T2.5** Drive through at 30, 60 and 90 mph.
  - Expected: no jolt, the car stays settled. Note if it's better, the same or worse than T2.1.
- [ ] **T2.6** Press **Prep: probe here** on the plates.
  - Expected: no `step` or `bump` issues.
- [ ] **T2.7** If you have a tall vehicle (a box truck or bus), drive it under the same overpass.
  - Expected: it clears the deck.
- [ ] **T2.8** Drive 3 km away, then come back.
  - Expected: the plates are there again when you return (they're removed when you're far away).
- [ ] **T2.9** Press **Road: remove debug fixes**.
  - Expected: the plates disappear and the dip is back.
- [ ] **T2.10** Menu: stage **Test: I-95 overpasses**, then Route prep **Start**, and wait for `done`.
  - Expected: the Route prep app says "Road fixes: N stretches"; spots under overpasses show `patched`. Note whether
    the GPS route went through the I-95 trench under the street overpasses or took surface streets.
- [ ] **T2.11** Drive the staged route through the trench at speed.
  - Expected: plates under each overpass that had a dip, and a smooth ride.

**AI traffic** (U-turns on highways, cars popping in and out next to you, darting onto stub roads). Two fixes: the AI
road graph from BeamNG.Earth is repaired before BeamNG uses it (broken carriageways joined, dead-end stubs off
highways damped), and a watchdog moves traffic cars that misbehave once they're out of your way. The watchdog
always counts, so you can compare with the fixes off and on.

- [ ] **T2.12** Turn traffic on in BeamNG.Earth (8 or more cars). Press **Traffic: road graph fixes on/off** and
  **Traffic: watchdog on/off** until the message says "Graph fixes OFF, watchdog OFF". Press **Traffic: reset
  counts**. Drive 15 minutes on an interstate. Press **Traffic: AI report** and write it down.
- [ ] **T2.13** Turn both back ON, reset the counts, and drive the same road for 15 minutes again. Press **Traffic: AI
  report** and write it down.
  - Expected: fewer U-turns and stub exits than T2.12, and cars that popped in close are moved away. "Road graph:
    builds" is above 0. If builds stays 0, the fix never saw Earth's road graph: report it with the full report text.
- [ ] **T2.14** In both drives, also count by eye what you see (U-turns, pop-ins, cars turning onto stubs).
  - Expected: your counts roughly match the report. Tell us if the report misses things or counts things that
    didn't happen.
- [ ] **T2.15** With the fixes on, watch for new problems: traffic stuck at a joined gap, cars vanishing in front of
  you, cars driving into the plates' edges.

## 3. Road checks: route prep and the validator (20 min)

This is the part that proves "you only crash from your own driving". Use the short test routes first.

- [ ] **T3.1** In the Menu app pick **Test: George Washington Bridge**, preset Standard, and press
  **Stage run here**.
  - Expected: the car is teleported to Fort Lee, NJ; the HUD says "At the start"; the GPS shows a route over the
    bridge.
- [ ] **T3.2** In the **Route prep** app press **Start**.
  - Expected: phase goes `planning` (leg 1 of 1) and then `walking` within a minute. The car hops along the route
    every few seconds and the hop counter rises.
- [ ] **T3.3** Wait for phase `done` (about 2 minutes).
  - Expected: the car is back at the start. The app shows "Route cleared" or a list of spots with severity.
- [ ] **T3.4** If there are spots: press **Go** on one.
  - Expected: you're teleported there. Look at the road: is there really a hole, step, bump, something over the
    road, or a pole in the lane? Note "real" or "false alarm" for each one you check.
- [ ] **T3.5** At a spot, press **Re-check**.
  - Expected: a message "Re-check: open" (still there) or "fixed". It shouldn't change without the world changing,
    so the same answer twice is right.
- [ ] **T3.6** Press **Report** on one spot.
  - Expected: a GitHub form titled `[Glitch] ...` with the location, OSM ways and a suggested patch in "What
    happened". Add a screenshot and submit it (or close it if it was a false alarm and say so in a normal bug).
- [ ] **T3.7** Press **Waive** on one spot.
  - Expected: it shows "waived" and the summary counts it.
- [ ] **T3.8** On any road, add the Debug app's **Prep: probe here** button (it appears after prep has loaded) and
  press it on a smooth road, then on a bridge joint or a bumpy patch.
  - Expected: "0 issues" on smooth road; issues (step, bump, clearance) on the bad patch.
- [ ] **T3.9** Repeat T3.1 to T3.3 with **Test: Manhattan streets**.
  - Expected: finishes; city streets may list "lane" or "clearance" spots near awnings and poles. Tell us which look
    wrong.
- [ ] **T3.10** Start prep again, press **Pause** halfway, quit the game, start it again, load the run (Menu,
  **Continue last run**) and press **Resume** in Route prep.
  - Expected: it carries on from the hop it paused at.

What we learn here also answers the GDD's open question 1. Smoothing plates (section 2) fix dips, lips and holes
from the add-on. Clearance and lane problems need Earth's own objects changed, so those are still only reported.

## 4. Run, clock and saves (15 min)

- [ ] **T4.1** Stage **Test: Manhattan streets** (Standard). Drive out of the start zone (or Debug **Past start
  line**).
  - Expected: "The clock is running." The HUD clock counts real seconds. Pace shows "(est.)" for the first 5
    minutes.
- [ ] **T4.2** Pause the game (Esc) for 30 seconds, then resume.
  - Expected: the clock kept running (it shows 30 s more).
- [ ] **T4.3** Check the HUD's local time against the start time you chose plus the elapsed time.
  - Expected: they match, and the sky follows (day at noon, dark at midnight).
- [ ] **T4.4** Debug **Simulate 8 h closed**.
  - Expected: "resumed after a simulated 28800 s away" and the clock jumps by 8 hours.
- [ ] **T4.5** Real close and resume: note the clock, the fuel and where the car is. Quit the game completely. Wait
  5 minutes. Start the game, load Earth, press **Continue last run**.
  - Expected: "Welcome back. You were away 5 min, and the clock kept running." The car is where you left it (it
    may take a moment to stream in), and the fuel level is the same.
- [ ] **T4.6** Finish the route (drive to the Javits Center, or Debug **Finish**).
  - Expected: "Finished! Time ..." and the clock stops.
- [ ] **T4.7** Menu **Export run file**.
  - Expected: "Run exported to settings/cannonball/exports/cannonball_<id>.json. Checks: passed" (a debug
    shortcut can cause a "jump" problem, that's fine). The file is in your BeamNG user folder.

## 5. Rules: repair, fuel, lockouts (20 min)

Stage the Manhattan test route again (Standard) and start the clock.

- [ ] **T5.1** Crash into something at speed.
  - Expected: "Crash. Stop and press Repair when you're ready."
- [ ] **T5.2** Stop and press **Repair / tow** in the Menu app.
  - Expected: the HUD shows "Repairing: ... left"; the car can't drive during the wait; when it ends the body is
    fixed in place (not teleported), and the fuel level is the same as before.
- [ ] **T5.3** Before and after a repair, look at the engine in the vehicle's damage or powertrain app.
  - Expected (Standard): engine damage and wear are still there after the repair. Tell us if they reset.
- [ ] **T5.4** Debug **Empty tank**, then stop.
  - Expected: after about 8 seconds, "Out of fuel. Towed ... back to ...", the car is moved to the last gas station
    you passed (or the start), and the HUD shows a penalty of about 30 min plus the tow time.
- [ ] **T5.5** Debug **Gas station here**, stop, press **Refuel**.
  - Expected: the fuel rises at about 9 gallons a minute (about 34 litres a minute) and stops at full with "Tank
    full."
- [ ] **T5.6** Drive to a real gas station on the map, stop at a pump, press **Refuel**.
  - Expected: it works within about 35 m of the station's point. Tell us if real stations aren't found.
- [ ] **T5.7** Press `R` (BeamNG's own reset) while the clock runs.
  - Expected: "Vehicle reset or recovered outside the repair system. This run is now unranked."
- [ ] **T5.8** Turn on slow motion, or open the world editor (F11).
  - Expected: a lockout message for each, and the Menu shows the board as Unranked.
- [ ] **T5.9** Abandon, stage with preset **Iron Man**, start the clock, Debug **Empty tank**, stop.
  - Expected: "Out of fuel. Iron Man: the run is over."
- [ ] **T5.10** Abandon, stage with preset **Arcade**, start the clock. Use **Save 1**, drive on, **Load 1**.
  - Expected: you're back at the saved spot, but the clock did not go back.

## 6. Police, countermeasures, traffic (20 min)

Stage the Manhattan test route (Standard) with the countermeasures **Radar detector**, **Laser detector** and
**Laser jammer** ticked, and start the clock. Drive on a road where the HUD shows a speed limit.

- [ ] **T6.1** Debug **Radar trap ahead**, then drive towards it well over the limit.
  - Expected: the HUD shows a K-band alert before you reach it, then "POLICE: pull over (30 s)".
- [ ] **T6.2** Stop within 30 s.
  - Expected: "Pulled over. The ticket takes about N minutes." The car is held for that long and heat rises.
- [ ] **T6.3** Another radar trap, but don't stop.
  - Expected: "You didn't stop. Pursuit!" The HUD shows the pursuer's gap. If BeamNG's police cars are in the
    traffic pool, they chase you.
- [ ] **T6.4** Stop during the pursuit.
  - Expected: "Arrested. The time penalty is added." (+2 h on Standard).
- [ ] **T6.5** Debug **Laser trap ahead**, drive at it fast.
  - Expected: a LASER alert and, thanks to the jammer, time to slow down before it reads you. Without the jammer
    (stage again without it) you're stopped right away.
- [ ] **T6.6** Debug **Aircraft zone ahead**, speed through it.
  - Expected: no immediate stop; you're stopped one or two miles later.
- [ ] **T6.7** Traffic: with BeamNG.Earth's traffic on, note how many AI cars are around at a night start time
  (stage with start time 03:00) and at a rush-hour start (17:00).
  - Expected: noticeably more at rush hour. Tell us if the traffic count never changes.
- [ ] **T6.8** Drive normally for 10 minutes at the limit plus 15 mph.
  - Expected: now and then a stop, more often in high-enforcement states. Not every mile.

## 7. Splits and markers (5 min)

- [ ] **T7.1** Open **Splits and markers** during a run. Switch between state, leg, day and driver.
  - Expected: rows appear with time, miles, average, top speed and stops. It refreshes every 5 seconds.
- [ ] **T7.2** Stage **Cannonball (C2C)** and start the clock.
  - Expected: the markers list shows the historical records (Toman 2020 25:39 ...) with a gap each, and the HUD
    shows the nearest record line after the first 5 minutes.

## 8. Multiplayer co-driver (optional, needs two players, 20 min)

- [ ] **T8.1** Install `server/beammp/Cannonball/` into your BeamMP server's `Resources/Server/`. Start the server
  with BeamNG.Earth's server package (Earth's own BeamMP instructions).
  - Expected: the server log prints `[Cannonball] co-driver relay loaded`.
- [ ] **T8.2** Both players join. The driver stages a run and presses **Open seat (driver)** in the Co-driver app.
  The co-driver presses **Ride along**.
  - Expected: each sees the other's name as partner. The co-driver spectates the driver's car with BeamMP's
    spectate and their HUD shows the driver's clock.
- [ ] **T8.3** The co-driver presses **Refuel** (at a station) and **Set GPS**.
  - Expected: they happen on the driver's car.
- [ ] **T8.4** Swap: one presses **Ask to swap**, the other **Accept swap**, the driver stops for 60 s.
  - Expected: the car disappears for the old driver and appears for the new one at the same spot with the same
    fuel; the clock carries on; roles flip.
- [ ] **T8.5** The co-driver quits.
  - Expected (driver): "... disconnected. The run goes on solo."

## 9. Soak test (optional, 1 to 2 hours)

- [ ] **T9.1** Stage Cannonball (C2C), start the clock and drive (or let BeamNG's AI drive) on an interstate for an
  hour with every app open.
  - Expected: no growing stutter, no errors in the console, the HUD keeps updating. Note your FPS with and without
    the Cannonball apps open.
- [ ] **T9.2** After the hour, check the run folder `settings/cannonball/runs/<id>/`.
  - Expected: `snapshot.json` (updated every 15 s), `events.jsonl`, and `telemetry/` with one file a minute.

## What to send back

- The self-test text (T1.4).
- Your BeamNG.drive and BeamNG.Earth versions.
- One bug per failed step, through the Report a bug button, with the step ID in the title.
- For T2 (overpasses): your screenshots of the plates, and both **Traffic: AI report** texts (T2.12, T2.13).
- For T3 (road checks): which spots were real and which were false alarms.
