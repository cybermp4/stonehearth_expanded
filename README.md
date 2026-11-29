# Stonehearth Expanded

Stonehearth Expanded is a performance and bug-fix package for **Stonehearth** (Radiant Entertainment, on Steam). It
makes big towns run faster, uses less memory, and fixes crashes, memory leaks and long-standing bugs of the base game and
of the Stonehearth ACE mod, while keeping saves compatible with the base game. It has three parts:

- **a launcher** (`StonehearthExpanded.exe`) that installs, updates, repairs, switches and uninstalls everything, starts
  the game, and writes bug reports;
- **a native hook** (`stonehearth_expanded.dll`), loaded inside the game by the game's own Lua library (our rebuilt
  `lua-5.1.5.dll`): engine fixes, faster code paths, memory-leak fixes, graphics options, a modern UI host (Chromium 156)
  and load-time fixes. Nothing is injected into the game from outside;
- **game-side fixes**: Lua and UI changes applied to your own copy of the game's files, plus fixes for the Stonehearth
  ACE mod in their own mod.

Branches: **`stable`** will hold the stable releases and **`dev`** the newest development changes; both are empty for
now. **`beta`** has the code of the current test build; its download is on the **Releases** page, with the full list of
changes, bug fixes and memory-leak fixes.

## Requirements

- Windows 10 or 11, 64-bit.
- Stonehearth from Steam (version 1.1.0.949, the current Steam build), 64-bit.
- The game folder's path must be at most about 110 characters (`D:\SteamLibrary\steamapps\common\Stonehearth` is fine).
- Optional: the **Stonehearth ACE** mod from the Steam Workshop (0.9.6.22b; 0.9.6.22 and 0.9.6.21b work too). Stonehearth Expanded
  works with and without it; its ACE fixes only load with ACE.

No game files are shipped here: the launcher patches your own installation and keeps the original files, so it can
repair or remove everything, byte for byte.

## Install

1. From this repository's **Releases** page, download either:
   - **the installer** (`StonehearthExpanded-<version>-setup.exe`, recommended): it installs the launcher for your
     Windows account only, no administrator needed, with a Start menu entry, an optional desktop shortcut and an
     Apps & features entry, and starts it at the end; or
   - **the zip**: unzip the whole folder anywhere outside the game folder and start `StonehearthExpanded.exe`.
2. The launcher finds Stonehearth through Steam (or asks for the folder that holds `x64\Stonehearth.exe`).
3. Press **INSTALL**. It backs up your saves first (`Documents\Stonehearth Expanded\Save backups`), then installs into
   the game folder.
4. Press **PLAY**. Steam's own Play button also runs Stonehearth Expanded, with no launch option needed. **Play without
   Expanded** starts the base game (your other mods still load).

### Update

Close the game, run the new installer (or start the new zip's launcher) and press **UPDATE**. Saves, settings and save
backups are kept. An older launcher never changes a newer install.

### Uninstall

Launcher → Settings → **Uninstall…**: every game file goes back to its original version (checked byte for byte) and
everything Stonehearth Expanded added is removed. Your saves and save backups stay.

### Unsigned files

The release files are not code-signed yet. Windows SmartScreen may show "Windows protected your PC": click **More
info**, then **Run anyway**. Windows Smart App Control blocks unsigned program files; while it is on, the launcher
starts the game without Stonehearth Expanded and says so. If your antivirus flags or removes a file, the launcher tells
you which one; please report it with the antivirus name. Check your download against the SHA-256 checksums on the
release page (`SHA256SUMS.txt`), or build it yourself from this source (below).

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

- `native\build.cmd` - the hook (`stonehearth_expanded.dll`) and the dev injector, into `native\build\`;
- `native\lua51\build_lua.cmd` - the game's Lua 5.1.5 rebuilt from source with our changes (`native\lua51`, MIT);
- `native\uihost\build_uihost.cmd` - the UI host `ShUiHost.exe` (CEF);
- `launcher\build.cmd` - the launcher and the payload tool (`launcher\README.md`).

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
