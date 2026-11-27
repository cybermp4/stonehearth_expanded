# Memory use: Normal / More for speed

**REMOVED 2026-11-22 (user, after S4).** The S4 scaling runs found no memory lever that pays on the 405 town, so the
toggle had nothing to put in it. Removed on ai-churn:
- the Settings row, its hint and the System block's RAM bar;
- `native\hook\memory_mode.h`, `native\test\memory_mode_test.cpp`, the `.../memmode` endpoint in `brand.h`;
- `memory_mode` in `native\features.ini` and `packaging\features.player.ini`.

`astar_shrink` keeps its default (1024). Testers who saved `mods.stonehearth.stonehearth_expanded_memory_mode` keep a harmless key in
`user_settings.json` that nothing reads, and an old ini's `memory_mode=` line is ignored (unknown key). The text below
is the design as it was, kept for the record.

User request (2026-11-22): a Settings choice that lets the game use more memory for speed. Budget: up to about 2 GB
more RAM ("1 GB more seems little, we should do 2"). The default is Normal.

## Status: placeholder table

"More for speed" currently sets only **`astar_shrink=0`**. That keeps the A* bucket arrays between searches instead of
giving them back. It is exact (same paths, same results) and costs about 170 MB. On the 200 save, run
`20261118_080055` vs `best_200`, the shrink saved 145-162 MB at 14-18 min.

The real set is filled in after the S4 measurement on the 400 town (scaling chat). The candidates are:
- `lua_gc_stepmul`;
- `gc_idle_pause` + `lua_gc_pause`;
- `astar_shrink`;
- `wsr_memo` and `rm_cache`, once they pass.

Only `native\hook\memory_mode.h` changes for that: the table `kMoreForSpeed`, its RAM figure `kMoreForSpeedMB`, and
each row's letter for what it buys:
- `p` = faster pathfinding;
- `g` = fewer clean-up pauses.

The Settings page takes the RAM figure and the hint text from the hook, so nothing in the UI needs editing.

## Where and how

- **Settings:** System tab, "Stonehearth Expanded" block, row "Memory use" with the choices Normal and More for speed
  (`mods\stonehearth_expanded_settings\ui\stonehearth_expanded_settings.js`).
  - The block has its own RAM bar. It shows the change before OK (≈ = estimate), like the Graphics tab's header.
  - The hint under the row comes from the hook, e.g. "More for speed uses about 170 MB more RAM for faster
    pathfinding; needs a restart."
- **Saved:** `user_settings.json` `mods.stonehearth.stonehearth_expanded_memory_mode` = 0 / 1, written on OK.
- **Hook:** `memmode::apply()` runs right after `features.ini` is read, before anything is installed.
  - "More" sets the table's switches through `set_feature()`, over the values in `features.ini`.
  - A change applies after a restart. The levers are installed at start.
- **`features.ini` `memory_mode`:**
  - -1 (default): the Settings choice decides;
  - 0: Normal, forced;
  - 1: More for speed, forced (tests).
- **Not applied, unless `features.ini` forces it:**
  - on PCs with less than 16 GB of RAM installed (`GetPhysicallyInstalledSystemMemory`; 512 MB slack). The Settings
    page greys More out there and gives the reason, e.g. "needs 16 GB of RAM (this PC has 8 GB)". A saved More counts
    as Normal there;
  - in benchmark runs (`SHEXP_NO_USER_SETTINGS=1`).
- **Hook reply:** the Settings page asks `GET /stonehearth/ui/stonehearth_expanded_hook/memmode` (`brand.h`) and gets
  `m<running>_<MB>_<GB>_<what>`, e.g. `m0_170_32_p`. The fields are:
  - whether More runs in this session (a saved More that has not been restarted yet still shows as a change);
  - the table's extra RAM in MB;
  - the RAM installed in GB;
  - the "what" letters.
- **Log:** `memory_mode: Normal (Settings; 32768 MB RAM installed)` or `memory_mode: More for speed (...) ->
  astar_shrink=0 (about 170 MB more RAM)`.

## Checks

- **`native\test\memory_mode_test.cpp`** (16 checks):
  - the decision (`features.ini`, benchmark runs, the saved choice, the 16 GB rule);
  - the saved-choice parser;
  - the table applied through `set_feature`;
  - the reply format.
- **`tools\settings_harness`:**
  - the row, the hint, the System-tab RAM bar (≈+170 MB) and the Graphics header's RAM bar;
  - OK saves 1 / 0, and the restart note shows until the hook runs it;
  - `?ram=8`: More greyed out with the reason, and a saved More shows as Normal;
  - `?memsaved=1`: a saved More that is not running yet.
- Not run in game yet.
