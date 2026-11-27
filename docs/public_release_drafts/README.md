# Stonehearth Expanded

Stonehearth Expanded is a performance and bug-fix package for **Stonehearth** (Radiant Entertainment, on Steam). It
makes big towns run faster, uses less memory, and fixes crashes, leaks and long-standing bugs of the base game and of
the Stonehearth ACE mod, while keeping saves compatible with the base game.

> **Beta.** It can still have bugs. Please report what you find (see [Reporting bugs](#reporting-bugs)).

It has three parts:

- **a launcher** (`StonehearthExpanded.exe`) that installs, updates, repairs, switches and uninstalls everything,
  starts the game, and writes bug reports;
- **a native hook** (`shperf_hook.dll`), loaded inside the game by the game's own Lua library (our rebuilt
  `lua-5.1.5.dll`): engine fixes, faster code paths, memory fixes, graphics options, a modern UI host (Chromium 156)
  and load-time fixes. Nothing is injected into the game from outside;
- **game-side fixes**: Lua and UI changes applied to your own copy of the game's files, plus fixes for the Stonehearth
  ACE mod in their own mod.

No game files are shipped here: the launcher patches your own installation and keeps the original files, so it can
repair or remove everything, byte for byte.

## Requirements

- Windows 10 or 11, 64-bit.
- Stonehearth from Steam (version 1.1.0.949, the current Steam build).
- Optional: the **Stonehearth ACE** mod from the Steam Workshop. Stonehearth Expanded works with and without it; its
  ACE fixes only load with ACE.

## Install

Download from this repository's **Releases** page, either:

- **the setup** (`StonehearthExpanded-<name>-setup.exe`): installs the launcher for your user only, no administrator
  (`%LOCALAPPDATA%\Programs\Stonehearth Expanded`), with a Start menu entry and an Apps & features entry; or
- **the zip**: unzip the whole folder anywhere outside the game folder.

Then start the launcher, check the game folder it found, and press **INSTALL** (it backs up your saves first).
**PLAY** starts Stonehearth Expanded. **Play without Expanded** starts the game with Expanded's files off; your other
mods still load. Steam's own Play button also runs Stonehearth Expanded (without the launcher's "Lower memory use");
the launcher can set Steam's Play to open it first (Settings → "Steam's Play button").

### Update

Run the new setup, or start the launcher of the new release: it shows **Update available** and an **UPDATE** button.
Settings, saves and save backups are kept. An older launcher never changes a newer install.

### Uninstall

Launcher → Settings → **Uninstall…**: every game file goes back to its original version (checked byte for byte) and
everything Stonehearth Expanded added is removed. Your saves and save backups stay. With the setup: Windows Settings →
Apps → Stonehearth Expanded, which asks whether to take it out of the game too.

### Windows SmartScreen and antivirus

The release files are not code-signed yet. Windows SmartScreen may show "Windows protected your PC": click **More
info**, then **Run anyway**. Windows Smart App Control blocks unsigned program files; while it is on, the launcher
starts the game without Stonehearth Expanded and says so. If your antivirus flags or removes a file, the launcher tells
you which one; please report it with the antivirus name. You can check every file against the SHA-256 checksums on the
release page (`SHA256SUMS.txt`), or build it yourself from this source.

## Reporting bugs

- In the launcher, click **Bug report**: it collects the logs of the last runs, removes your paths and names (you can
  look at everything before it is saved), writes a zip and opens a prefilled issue here. Attach the zip.
- Or open an issue with the **Bug report** template on this repository's Issues page.
- Please say which release you use, whether ACE was on, and what you did right before the problem.

## Building from source

Tools: Visual Studio 2026 (version 18) Community with "Desktop development with C++" and the .NET Framework 4.8
targeting pack (the launcher builds with the Roslyn `csc` that comes with Visual Studio); Inno Setup 7 for the setup.

Third-party sources, not part of this repository (put them under `third_party\` next to the repository folders):

- `third_party\mimalloc\mimalloc-<version>\` - mimalloc 3.6.1 source (MIT), linked into the hook;
- `third_party\cef_156\sdk\cef_binary_156.0.30+...windows64_minimal\` - the CEF 156 binary distribution (BSD), for the
  UI host.

Builds:

- `native\build.cmd` - the hook (`shperf_hook.dll`) and a developer injector for test setups (not shipped; antivirus
  software may flag it);
- `native\lua51\build_lua.cmd` - the game's Lua 5.1.5 rebuilt from source with our changes (`native\lua51`, MIT);
- `native\uihost\build_uihost.cmd` - the UI host `ShUiHost.exe` (CEF);
- `launcher\build.cmd` - the launcher and the payload tool (`launcher\README.md`);
- `tools\make_release.ps1` - the release zip and the setup (`packaging\installer\stonehearth_expanded.iss`).

Game-side changes: `patches\smod_diff\` holds our changes to the game's own files as line diffs, `patches\smod_new\` and
`patches\smod_add.txt` our new files; the launcher applies them to the player's own copy (`docs\smod_payload.md`).
`mods\` holds our Lua mods. Original Stonehearth and ACE files are never stored here.

Tests: `launcher\test\offline_test.ps1` (the launcher on a scratch copy of the game), `launcher\test\installer_test.ps1`
(the setup), `native\test\` (offline C++ tests of hook parts), `tools\luarun\` (offline Lua tests).

## Licence and credits

- Our own code: MIT (`LICENSE`).
- Stonehearth is © Radiant Entertainment. Stonehearth Expanded is not affiliated with or endorsed by Radiant
  Entertainment or Riot Games. Where our changes are based on the game's Lua / UI code, they are distributed as changes
  only.
- Stonehearth ACE is © its authors, MIT; our ACE fixes are in their own mod.
- Third-party software in the release: `packaging\THIRD_PARTY_NOTICES.txt`.
