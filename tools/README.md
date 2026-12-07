# tools/ - build, test and measurement tools

The parts themselves build with their own scripts (`hook\build.cmd`, `launcher\build.cmd`, ...; see
[ARCHITECTURE.md](../ARCHITECTURE.md)). The tools here are what you need around them.

## Game-side patches

| Tool | What it does |
|---|---|
| `make_smod_diffs.ps1` | rewrites `patches/smod_diff/*.shdiff` from the working copies; `-Check` lists stale diffs |
| `smod_patch.ps1` | builds a patched `stonehearth.smod` / `radiant.smod` from the stock archives (`-Build`), verifies one (`-Check`), or restores the originals of a test copy |
| `smod_lib.ps1`, `smod_gen_entry.ps1` | shared code of the two above (the same C# the launcher uses) |
| `check_manifests.ps1` | checks every `mods/*/manifest.json` before a mod is deployed |

## Offline tests

| Tool | What it tests |
|---|---|
| `luarun/run_tests.ps1` | **runs all Lua tests** (`luarun/tests/run_list.txt`): `-StockSmods <folder with the stock stonehearth.smod + radiant.smod> -Ace <stonehearth_ace folder>`. It unpacks the game's scripts into a scratch folder, rebuilds our changed game files from `patches/smod_diff`, and runs each test with `luarun.exe` on our Lua DLL (add the game's original with `-LuaDll a.dll,b.dll`). Tests whose optional input is missing are skipped with the reason |
| `luarun/` | `luarun.exe` runs one Lua test with a given `lua-5.1.5.dll`. The tests in `luarun/tests/` load our mods together with the game's own scripts and, for ACE fixes, ACE's scripts; each test's first lines say what it checks |
| `luasyntax/` | syntax check of Lua files with the game's own Lua DLL |
| `luarun/tests/*.html` | UI script tests: open in a browser through a local test server that also serves the game's own UI files (not in this repository) |
| `settings_harness/` | the Settings window (ACE's markup, the game's styles, our settings page) with the engine mocked |
| `load_match_mods_js_test.ps1`, `presence_js_test.ps1` | two UI scripts, run under Windows' own script engine (cscript) |

## Measurement

| Tool | What it does |
|---|---|
| `bench_run.ps1` | one benchmark run on the developer copy of the game: set the switches, load a save, unpause, measure a fixed window, close; one row in `runs\bench_results.tsv`. `-Vanilla` measures the base game: every hook key written 0 except the stopwatch (`-Vanilla -DryRun` lists the set), and the run's `hook.log` is checked (`VANILLA_NOT_STOCK` in the note if anything else is on) |
| `bench_report.ps1` | the numbers of one run folder over a window (ticks per second, frame times, memory) |
| `ab_report.ps1` | in-run A/B analysis (a switch toggled every N seconds in the same run) |

## Assets and notices

| Tool | What it makes |
|---|---|
| `make_notices.ps1` | `packaging/THIRD_PARTY_NOTICES.txt` from the licences of everything we ship |
| `make_expanded_logo.ps1`, `make_expanded_banner_logo.ps1` | the logo images |
| `make_needs_materials_icon.ps1`, `make_needs_materials_effect.ps1`, `make_light_once_material.ps1` | game assets derived from stock files at build time |
| `openssl/` | the OpenSSL 1.0.2u build that replaces the game's 1.0.2h, with its tests |

The developer checkout has more tools that are not published: game tests that drive a developer copy of the game,
profilers and probes, release packaging and reverse-engineering scripts. They assume this PC's folders
(`C:\Dev\Stonehearth`, `C:\Dev\StonehearthPerf`).
