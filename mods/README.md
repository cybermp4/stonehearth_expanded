# mods/ - our own mods

These folders are installed as they are into the game's `mods\` folder. The game loads them like any other mod. How
they fit with the rest: [ARCHITECTURE.md](../ARCHITECTURE.md).

| Mod | What it does | Side |
|---|---|---|
| `stonehearth_expanded_settings` | our entries in the game's Settings window | UI (JavaScript, LESS) |
| `stonehearth_expanded_bugfix` | base-game script errors that stop an action, fixed on the error path; the speed limit by town size | server + client Lua |
| `stonehearth_expanded_aifix` | exact speed-ups of the base game's AI Lua | server Lua |
| `stonehearth_expanded_tracefix` | cheaper position tracking, same decisions | server Lua |
| `stonehearth_expanded_buildfix` | builder fixes: idle builders, trapped hearthlings, removed ladders | server Lua |
| `stonehearth_expanded_markers` | which icon the bubble over an entity shows | server Lua |
| `stonehearth_expanded_ace` | every fix for the Stonehearth ACE mod; loads only with ACE | server + client Lua, UI |

## How a fix is written

- **Replace only the exact stock function.** A fix replaces a game function only if it is exactly the stock 1.1.0.949
  one (or the ACE version it was written for). If another mod changed it first, that mod's version stays and the fix
  is skipped and the reason is logged.
- **One switch per fix.** Each mod's file starts with a list of its fixes and their switches. A fix can be turned off
  for testing with its `mods.<mod>.<switch> = false` setting.
- **ACE fixes only in `stonehearth_expanded_ace`.** It checks ACE's version and steps aside wherever ACE fixed
  something itself (see [docs/ace_separation.md](../docs/ace_separation.md),
  [docs/ace_0.9.6.22_audit.md](../docs/ace_0.9.6.22_audit.md)).
- **`manifest.json` `info.version` must be 3.** It is the engine's manifest format version, not ours; the game skips
  a mod with any other value. `tools/check_manifests.ps1` checks this.

Offline tests for these files are in `tools/luarun/tests/` (`<fix>_test.lua`).
