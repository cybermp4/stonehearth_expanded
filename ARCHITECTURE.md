# How Stonehearth Expanded works (start here)

This page is for developers. It explains what runs where, which files matter for each part, and how a change is
built, guarded and tested. Player information is in [README.md](README.md); the design notes and measurements are
listed in [docs/README.md](docs/README.md).

Stonehearth Expanded targets one game build: **Stonehearth 1.1.0.949, 64-bit, from Steam** (the last release, 2019).
The game's own source code is not available, so every engine change is made against that exact binary.

## The big picture

```
 StonehearthExpanded.exe  (launcher/, C#)
   │  installs into the player's game folder, keeps every original file, starts the game
   ▼
 Stonehearth.exe  ──loads──►  x64\lua-5.1.5.dll        (hook/lua51/: our rebuild of the game's Lua DLL)
                                 │  DllMain starts a thread that loads the hook
                                 ▼
                              x64\stonehearth_expanded\stonehearth_expanded.dll   (hook/src/)
                                 │  checks the engine build, reads features.ini, patches stonehearthd.dll in memory
                                 ├──► engine fixes: speed, memory leaks, crashes, load / save time, graphics options
                                 └──► Modern interface: starts ShUiHost.exe   (hook/uihost/, Chromium 156)
                                                         and replaces the engine's built-in Chrome 54 browser

 Game-side files (Lua / JavaScript / JSON), loaded by the game itself:
   stonehearth.smod + radiant.smod  ◄── our line diffs, applied by the launcher   (patches/)
   mods\stonehearth_expanded_*      ◄── our own small mods                         (mods/)
```

## Where things are

```
hook/            everything native that runs in or next to the game
  src/             the hook DLL (stonehearth_expanded.cpp + one header per feature)
  lua51/           our rebuild of the game's Lua DLL (it loads the hook)
  uihost/          ShUiHost.exe, the Modern interface (Chromium 156)
  test/            offline tests of the hook's logic
  injector/        developer tool: load a fresh hook build into a developer copy of the game
  build.cmd        builds the hook;  features.ini: the developer defaults of its switches
launcher/        StonehearthExpanded.exe: install, update, uninstall, PLAY, bug reports
patches/         our changes to the game's own files (line diffs + new files), applied by the launcher
mods/            our own mods; the same folders the launcher installs into the game's mods\ folder
packaging/       what ships besides the code: player switches, licence notices, installer, Workshop item
tools/           build, benchmark and test tools (see tools/README.md)
docs/            design notes and measurements (see docs/README.md)
```

Each folder has a README with more detail. The parts below can be read on their own.

### 1. Launcher - `launcher/`

`StonehearthExpanded.exe`, a C# WinForms program (.NET Framework 4.8). It installs, updates, repairs and uninstalls,
starts the game, and makes bug reports. It never ships any of Radiant's files: everything is made on the player's PC
from the player's own copy of the game.

| File | What it does |
|---|---|
| `src/Program.cs`, `src/MainForm.cs` | entry point and the window |
| `src/Manager.cs` | install / update / repair / uninstall: what goes where, the backup of every original file |
| `src/GameLocator.cs`, `src/SteamConfig.cs` | finds the game folder through Steam's library files |
| `src/SmodPatcher.cs`, `src/LineDiff.cs`, `src/SmodGen.cs` | patches `stonehearth.smod` / `radiant.smod` from the player's stock archives, with a hash check before and after |
| `src/GameStarter.cs` | PLAY: checks the files and the engine build, then a plain `CreateProcess` (nothing is injected) |
| `src/BugReport.cs`, `src/ReportData.cs` | the Bug report button: collects logs, removes names and paths, opens a prefilled GitHub issue |
| `src/SaveBackup.cs` | save backups before install and update |
| `src/SegHeap.cs` | the optional "Lower memory use" (Windows segment heap) setting |
| `src/DiscordPresence.cs` | the launcher's own Discord card |
| `tools/PayloadTool.cs` | `shexp_payload.exe`: builds the payload folder a release ships, and checks the player switches |
| `test/` | offline tests on a fake game folder (`offline_test.ps1`), and game tests on a test copy |

More: [launcher/README.md](launcher/README.md), [docs/distribution_architecture.md](docs/distribution_architecture.md).

What the launcher installs:

| In the game folder | What it is |
|---|---|
| `x64\lua-5.1.5.dll` | our Lua DLL (the original is kept and put back on uninstall) |
| `x64\stonehearth_expanded\stonehearth_expanded.dll` | the hook |
| `x64\stonehearth_expanded\features.ini` | the switches the hook reads (from `packaging/features.player.ini`) |
| `x64\stonehearth_expanded\ShUiHost.exe` + CEF files | the Modern interface |
| `mods\stonehearth.smod`, `mods\radiant.smod` | the game's own archives with our line diffs applied |
| `mods\stonehearth_expanded_*` | our mods |
| `stonehearth_expanded\` | the launcher's copy of itself, the payload, backups of the original files, logs |

Because the Lua DLL loads the hook, the game also starts with Expanded from Steam's own Play button.

### 2. Lua DLL - `hook/lua51/`

The game loads `lua-5.1.5.dll` at start-up. We rebuild it from the Lua 5.1.5 source with the same exports
(`lua51.def`) and the engine's own extras (Coco coroutines, its allocator and GC hooks), so the engine cannot tell the
difference. [hook/lua51/test/RESULTS.md](hook/lua51/test/RESULTS.md) shows the differential test against the
original DLL: 3,195 Lua files compile to identical bytecode and every behaviour test matches.

Our own files in `src/` start with `lradiant_`:

- `lradiant_hookload.c` loads the hook. It is the only way the hook gets into the game. It runs only inside
  `Stonehearth.exe` (not in its browser subprocesses), only when the hook file is there, and not when a kill switch is
  set (`SHEXP_NO_HOOK=1`, or a `hook_off` file). It also holds the engine's first mod-hash calls for a moment, so the
  hook's load-time cache sees them.
- `lradiant_stats.c`, `lradiant_census.c`: GC and heap counters the hook reads for its logs.

Build: `hook/lua51/build_lua.cmd`.

### 3. Native hook - `hook/src/`

`stonehearth_expanded.dll`. It patches the engine (`stonehearthd.dll`) in memory. Nothing on disk is changed.

How it patches:

- At start it checks the engine's `TimeDateStamp` and `SizeOfImage`. Any other build: nothing is installed.
- Each patch site is a `Site` record: an address (RVA), the first 16 bytes expected there, and how many bytes the
  detour replaces. A site whose bytes do not match is skipped and logged; the game runs without that one patch.
- A detour jumps to our function, and a trampoline calls the original code where needed. The code the hook makes is
  written first and made executable afterwards, never both at once (`codemem.h`).
- Engine function names in comments (`Simulation::ProcessJobs`, `0x77B4B0`) come from our reverse-engineering of the
  binary. The decompiled engine is not part of this repository.

Settings: the hook reads `features.ini` next to the DLL (one `name=value` per line). The developer defaults are in
[hook/features.ini](hook/features.ini); what players get is
[packaging/features.player.ini](packaging/features.player.ini). `shexp_payload.exe --check-features` refuses a release
when the two disagree without a reason, or when a developer-only probe or profiler is on in the player file.
Players do not edit these files; options a player can change live in the game's Settings window.

Logs: `<game>\stonehearth_expanded\logs\` (the last 5 sessions). Kill switch: a file named `DISABLE` next to the DLL.

| File | What it holds |
|---|---|
| `stonehearth_expanded.cpp` | the core (~9,400 lines): build check, settings, logging, the detour installer, the server-loop timing, pathfinding (A*) fixes, memory-leak fixes, the init sequence (search for `// Init`). Sections start with `// ---- name (switch)` |
| `server_phases.h`, `sensor_*_core.h`, `lua_cb_core.h` | cheaper server phases: physics, sensors, Lua trace firing, timers |
| `ai_fast.h` | exact speed-ups of the engine's Lua AI framework |
| `lua_slab.h`, `lb_finalize.h`, `lbd_cache.h`, `pool_release.h` | Lua memory: small-block allocator, luabind finalizers, dispatch cache, pool fixes |
| `rm_cache.h`, `wsr_memo*.h`, `geo_cache.h`, `json_cache.h` | caches of repeated engine lookups |
| `load_fixes.h`, `save_async.h`, `save_keep.h` | load time, background saving, keeping the old autosave until the new one is complete |
| `trace_*`, `dobj_drop.h` | memory leaks in the engine's data store and UI data streams |
| `clock_fix.h` | the 32-bit clock wrap |
| `gfx.h`, `client_perf.h` | graphics options and client / render thread fixes |
| `ui_remote.h` | the engine side of the Modern interface (see part 4) |
| `discord*.h` | Discord Rich Presence and Join |
| `launcher_status.h`, `session.h`, `names_*.h` | what the launcher needs: start-up handshake, "did the last game crash", names for bug reports |
| `brand.h`, `window_icon.h`, `open_url.h`, `base_hash.h`, `net_zlib.h`, `sound_cache.h` | smaller player-facing items |
| `*_probe.h`, `load_prof.h`, `save_prof.h`, `engine_survey*.h`, `lb_census.h` | measurement only; off for players |

Files named `*_core.h` hold logic with no engine dependency, so `hook/test/` can test it offline.

Build: `hook/build.cmd` (Visual Studio 2026, x64; mimalloc 3.6.1 from `third_party\`).

`hook/injector/` is a developer tool: it starts a separate developer copy of the game (`C:\Dev\Stonehearth` only) and
loads a fresh hook build into it. Players never get it.

### 4. Modern interface - `hook/uihost/`

The game draws its whole interface with a built-in Chrome 54 browser from 2016. `ShUiHost.exe` is a separate process
with an up-to-date browser (CEF 156, Chromium 156) that renders the same HTML interface instead. "Classic" (the old
browser) stays available in Settings.

- The hook (`hook/src/ui_remote.h`) takes the place of the engine's browser object, starts ShUiHost and talks to it
  over one named pipe (`ui_protocol.h`): page loads, the game's calls and answers, mouse and keyboard.
- Frames come back as a shared GPU texture (`gpu_publisher.cpp` → `ui_gpu_receiver.h`), or through shared memory when
  the GPU path is not available.
- The interface never reaches the network: every request is answered from the game's files (`file_backend.cpp`).
- If ShUiHost crashes, the hook restarts it and the game keeps running. If it keeps failing, the next starts use
  Classic until the player picks Modern again.

Files: `main.cpp` (start, browser setup), `pipe_bridge.cpp` (the game link, page loads), `host_client.cpp` (CEF
callbacks), `input_win.cpp` (input), `zip_archive.cpp` (reads the game's archives). Build:
`hook/uihost/build_uihost.cmd` (needs the CEF 156 binary distribution in `third_party\`).

More: [docs/ui_host.md](docs/ui_host.md), [docs/ui_host_engine_side.md](docs/ui_host_engine_side.md),
[docs/ui_startup_race.md](docs/ui_startup_race.md).

### 5. Game-side changes - `patches/` and `mods/`

Some fixes belong in the game's own Lua and JavaScript, not in the engine.

**`patches/`: changes to the game's own files.** We do not ship Radiant's files, only our changes to them:

- `smod_diff/<mod>/<file>.shdiff`: a line diff for each game file we change, with the hash of the stock file and of
  the result. The launcher applies it to the player's own copy and refuses if either hash does not match.
- `smod_new/` and `smod_add.txt`: files we add to the archives (our UI fixes, the settings texts, icons).
- Developers edit full working copies of those files (not published), then run `tools/make_smod_diffs.ps1` to rewrite
  the diffs and `tools/smod_patch.ps1` to build and check a patched archive. Details:
  [docs/smod_payload.md](docs/smod_payload.md).

**`mods/`: our own mods**, loaded by the game like any other mod. Each fix replaces a stock function only if that
function is exactly the stock one, so a mod that changed it first keeps its version.

| Mod | What it does |
|---|---|
| `stonehearth_expanded_settings` | our entries in the game's Settings window (JavaScript) |
| `stonehearth_expanded_bugfix` | base-game script errors that stop an action, fixed on the error path; also the speed limit by town size |
| `stonehearth_expanded_aifix` | exact speed-ups of the base game's AI Lua |
| `stonehearth_expanded_tracefix` | cheaper position tracking in Lua, same decisions |
| `stonehearth_expanded_buildfix` | builder fixes (idle builders, removed ladders) |
| `stonehearth_expanded_markers` | which icon the bubble over an entity shows |
| `stonehearth_expanded_ace` | all fixes for the Stonehearth ACE mod; loads only with ACE, checks ACE's version and skips anything ACE fixed itself ([docs/ace_separation.md](docs/ace_separation.md)) |

Rule: an ACE fix only ever goes into `stonehearth_expanded_ace`, so a player can turn all ACE fixes off at once.

## Rules every change follows

- **Exact first.** Most changes are "exact": the game makes the same decisions, only faster or with less memory. These
  are checked against the original (verify modes that run both and compare, offline tests, benchmark runs).
- **Gameplay changes are rare and named.** Anything that changes a decision (the speed limit, despawning leftover
  animals, food choice) is listed as a gameplay change in the README and was play-tested first.
- **Saves stay compatible** with the base game: a save made with Expanded loads without it.
- **Fail safe.** A patch site that does not match is skipped; a failed UI host falls back to Classic; a missing hook
  file means the plain game starts.
- **Measurement code stays off for players.** Probes and profilers are developer switches (`*_probe`, `*_prof`,
  `sampler`, ...), and the release check refuses a player file with one on.

## Building and testing

Needed: Visual Studio 2026 (version 18) with "Desktop development with C++" and the .NET Framework 4.8 targeting pack.
Third-party sources go in `third_party\` next to the repository: mimalloc 3.6.1 and the CEF 156 binary distribution.

| Build | Command |
|---|---|
| the hook | `hook\build.cmd` |
| the Lua DLL | `hook\lua51\build_lua.cmd` |
| the UI host | `hook\uihost\build_uihost.cmd` |
| the launcher and the payload tool | `launcher\build.cmd` |

| Tests | Where |
|---|---|
| hook logic, offline | `hook\test\` (one small program per `*_core.h`) |
| the Lua DLL against the original | `hook\lua51\test\` |
| UI host | `hook\uihost\test\` |
| launcher, offline (fake game folder) | `launcher\test\offline_test.ps1` |
| game-side Lua, offline | `tools\luarun\run_tests.ps1 -StockSmods <stock archives> -Ace <ACE folder>` (about 110 tests: our mods against the stock and ACE scripts) |
| UI scripts, offline | `tools\*_js_test.ps1` |
| benchmarks against the base game | `tools\bench_run.ps1`, `tools\bench_report.ps1` |

The developer tools assume a separate developer copy of the game at `C:\Dev\Stonehearth` and this repository at
`C:\Dev\StonehearthPerf`. They never write to a Steam library.

## Branches

**`public`** (default) is the current release. **`dev`** gets the newest changes once they are published.
