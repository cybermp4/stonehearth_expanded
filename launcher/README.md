# Stonehearth Expanded launcher

Design: `docs\launcher_design.md` (approved 2026-11-21). Build: `launcher\build.cmd` (dev build; refuses the folders in `launcher\dev_local.ini`, this PC's own file: copy `launcher\dev_local.example.ini` and name your live Steam library in `protect=`).

| File | What |
|---|---|
| `src\` | StonehearthExpanded.exe: window, install / repair / Play stock / uninstall, start-up handshake, bug report |
| `tools\PayloadTool.cs` | shexp_payload.exe (dev): builds a payload folder (our files + diffs against the stock smod entries) |
| `lang\` | the window's texts: `en.txt` (made from the code by `tools\make_launcher_lang.ps1`; `-Check` before sending a branch; `-Strict`, run by tools\make_release.ps1, also fails on any missing translation) and translations (`ru.txt`), embedded by build.cmd. Rules: `docs\translation.md`, "The launcher" |
| `test\offline_test.ps1` | Phase A tests on a fake game folder made from a scratch stock copy (no game launch, never the live library): `-Work <scratch> -Source <scratch stock copy>` |
| `test\game_test.ps1` | Phase C game tests on a test copy; claims the game slot only on exactly "free for launcher tests" and always writes `-ReleaseLine`; `-WindowOnly` screenshots the window (no slot, no game) |

Command line (no window): `StonehearthExpanded.exe --cli find [--steam <dir>]|status|install|play|stock|expanded|playstock|repair|uninstall|report|set [--game <dir>] [--payload <dir>]`

Environment: `SHEXP_LANG=<code>` (`en`, `ru`) overrides the window's language (Settings -> Language: Automatic follows Windows) and makes the command line use it too (it is English otherwise); `SHEXP_PROTECT=<dir>;<dir>` adds protected folders (never written, refused as game folders); dev builds only: `SHEXP_TEST_FAULT=<point>` kills the launcher at a fault point (tests).

A release folder holds `StonehearthExpanded.exe`, `StonehearthExpanded.exe.config` and `payload\`
(made with shexp_payload.exe). Install copies all of it into `<game>\stonehearth_expanded\`.

Since beta 3 (A2, `docs\distribution_architecture.md` section 4.2) there is no native starter and nothing is injected:
PLAY starts `<game>\x64\<exe>` with a plain CreateProcess, and our `x64\lua-5.1.5.dll` loads the hook inside the game (A1).
`--cli start-check <game> <exe sha256>` runs PLAY's checks alone (folder guard, files, exe hash, engine build).
`tools\check_no_injection.ps1 -Dir "<folders>"` is the release check: no remote-thread injection functions in our binaries.
