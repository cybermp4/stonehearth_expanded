# Stonehearth Expanded

Stonehearth Expanded is a performance and bug-fix package for **Stonehearth** (Radiant Entertainment, on Steam). It
makes big towns run faster and fixes crashes, leaks and long-standing bugs, while keeping saves compatible with the base
game. It has three parts:

- **a launcher** (`StonehearthExpanded.exe`) that installs, repairs, switches and uninstalls everything, starts the game,
  and writes bug reports;
- **a native hook** (`shperf_hook.dll`) loaded into the game at start: engine fixes, faster code paths, memory fixes,
  graphics options, a modern UI host (Chromium 156) and load-time fixes;
- **game-side fixes**: Lua and UI changes applied to your own copy of the game's files, plus fixes for the Stonehearth
  ACE mod in their own mod.

Branches: **`stable`** will hold the stable releases and **`dev`** the newest development changes; both are empty for
now. **`beta`** has the code of the current test build; its download is on the **Releases** page.

## Requirements

- Windows 10 or 11, 64-bit.
- Stonehearth from Steam (version 1.1.0.949, the current Steam build).
- Recommended: the **Stonehearth ACE** mod from the Steam Workshop. Expanded works with and without it; its ACE fixes
  only load with ACE.

No game files are shipped here: the launcher patches your own installation, and keeps the original files so it can
repair or remove everything.

## Install

1. Download the latest release zip from this repository's **Releases** page and unzip the whole folder.
2. Start `StonehearthExpanded.exe`. It finds your Steam library; check the game folder it shows.
3. Click **Install**. Then **Play** starts Stonehearth Expanded; **Play without Expanded** starts the game with
   Expanded's files off (your other mods still load).
4. **Uninstall** in the launcher puts back the original files and removes everything it added.

### Unsigned files

The release files are not code-signed. Windows SmartScreen, Microsoft Defender or other antivirus software may warn
about `StonehearthExpanded.exe`, `shexp_start.exe` or `shperf_inject.exe` (a program that loads a DLL into a game looks
like that to them). Check the SHA-256 checksums on the release page against your download. If you are unsure, build it
yourself from this source (below).

## Reporting bugs

- In the launcher, click **Bug report**: it collects the logs of the last runs, removes your paths and names (you can
  look at everything before it is saved), writes a zip and opens a prefilled issue here. Attach the zip.
- Or open an issue with the **Bug report** template on this repository's Issues page.
- Please say which branch / release you use, whether ACE was on, and what you did right before the problem.

## Building from source

Tools: Visual Studio 2026 (version 18) Community with "Desktop development with C++" and the .NET Framework 4.8
targeting pack (the launcher builds with the Roslyn `csc` that comes with Visual Studio).

Third-party sources, not part of this repository (put them under `third_party\` next to the repository folders):

- `third_party\mimalloc\mimalloc-<version>\` - mimalloc 3.6.1 source (MIT), linked into the hook;
- `third_party\cef_156\sdk\cef_binary_156.0.30+...windows64_minimal\` - the CEF 156 binary distribution (BSD), for the
  UI host.

Builds:

- `native\build.cmd` - the hook (`shperf_hook.dll`) and the dev injector, into `native\build\`;
- `native\lua51\build_lua.cmd` - the game's Lua 5.1.5 rebuilt from source with our changes (`native\lua51`, MIT);
- `native\uihost\build_uihost.cmd` - the UI host `ShUiHost.exe` (CEF);
- `launcher\build.cmd` - the launcher, `shexp_start.exe` and the payload tool (`launcher\README.md`).

Game-side changes: `patches\smod_diff\` holds our changes to the game's own files as line diffs, `patches\smod_new\` and
`patches\smod_add.txt` our new files; the launcher applies them to the player's own copy (`docs\smod_payload.md`).
`mods\` holds our Lua mods. Original Stonehearth and ACE files are never stored here.

Tests: `launcher\test\offline_test.ps1` (the launcher on a scratch copy of the game), `native\test\` (offline C++
tests of hook parts), `tools\luarun\` (offline Lua tests), `tools\*_js_test.ps1` (UI scripts).

The developer tools assume a game copy at `C:\Dev\Stonehearth` and this repository at `C:\Dev\StonehearthPerf`; the
launcher and the hook in player mode use the game folder they are installed into.

## Licence and credits

- Our own code: MIT (`LICENSE`).
- Stonehearth is (c) Radiant Entertainment. This project is not affiliated with or endorsed by Radiant Entertainment.
  Where our changes are based on the game's Lua / UI code, they are distributed as changes only.
- Stonehearth ACE is (c) its authors, MIT; our ACE fixes are in their own mod.
- Third-party software in the release: `packaging\THIRD_PARTY_NOTICES.txt`.
