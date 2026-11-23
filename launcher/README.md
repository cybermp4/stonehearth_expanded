# Stonehearth Expanded launcher

Design: `docs\launcher_design.md` (approved 2026-11-21). Build: `launcher\build.cmd` (dev build; refuses the folders in `launcher\dev_local.ini`, this PC's own file: copy `launcher\dev_local.example.ini` and name your live Steam library in `protect=`).

| File | What |
|---|---|
| `src\` | StonehearthExpanded.exe: window, install / repair / Play stock / uninstall, start-up handshake, bug report |
| `starter\shexp_start.cpp` | shexp_start.exe: starts `<game>\x64\Stonehearth.exe` and loads `x64\shperf\shperf_hook.dll` early |
| `tools\PayloadTool.cs` | shexp_payload.exe (dev): builds a payload folder (our files + diffs against the stock smod entries) |
| `test\offline_test.ps1` | Phase A tests on a fake game folder made from a scratch stock copy (no game launch, never the live library): `-Work <scratch> -Source <scratch stock copy>` |
| `test\game_test.ps1` | Phase C game tests on a test copy; claims the game slot only on exactly "free for launcher tests" and always writes `-ReleaseLine`; `-WindowOnly` screenshots the window (no slot, no game) |

Command line (no window): `StonehearthExpanded.exe --cli find [--steam <dir>]|status|install|play|stock|expanded|playstock|repair|uninstall|report|set [--game <dir>] [--payload <dir>]`

Environment: `SHEXP_PROTECT=<dir>;<dir>` adds protected folders (never written, refused as game folders); dev builds only: `SHEXP_TEST_FAULT=<point>` kills the launcher at a fault point (tests).

A release folder holds `StonehearthExpanded.exe`, `StonehearthExpanded.exe.config`, `shexp_start.exe` and `payload\`
(made with shexp_payload.exe). Install copies all of it into `<game>\shperf\`.
