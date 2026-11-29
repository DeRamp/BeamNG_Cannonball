# BeamNG Cannonball

A BeamNG.drive mod for running the Cannonball Run coast to coast across the real USA, in real time, built as an add-on for [BeamNG.Earth](https://github.com/TecnaGamer/BeamNG.Earth).

Status: public beta build, not yet tested in game. See the [game design document](docs/GDD.md) and the
[in-game test procedure](docs/TESTING.md).

## Install

1. Install BeamNG.Earth (modding API 1.6 or newer).
2. Run `./tools/build.sh` and copy `dist/cannonball.zip` into `<BeamNG user folder>/current/mods/`.
3. Load BeamNG.Earth's level and add the Cannonball apps (Menu, HUD, Route prep, Splits and markers, Co-driver,
   Debug, Report a bug) from the UI apps menu.
4. For co-driving over BeamMP, put `server/beammp/Cannonball/` in your server's `Resources/Server/`.

Data sources and licences are in [CREDITS.md](CREDITS.md).

## Feedback

Found a bug or have an idea? Use the in-game **Report a bug** button or open an [issue](https://github.com/DeRamp/BeamNG_Cannonball/issues/new/choose). Agents: see [FEEDBACK.md](FEEDBACK.md). Contributors and coding agents: see [CLAUDE.md](CLAUDE.md).
