# Stonehearth Expanded

Stonehearth Expanded makes **Stonehearth** run better and use less memory. It fixes engine-level bugs and memory leaks
of the base game, and includes optional bug fixes for the **Stonehearth ACE** mod.

**Download:** the newest build is on the [Releases](https://github.com/cybermp4/stonehearth_expanded/releases) page
(currently **Beta 4**), with install steps and the full list of changes.

It has three parts:

- **a launcher** (`StonehearthExpanded.exe`) that installs, updates, repairs, switches and uninstalls everything, starts
  the game, backs up your saves and writes bug reports;
- **a native hook** (`stonehearth_expanded.dll`), loaded inside the game by the game's own Lua library (our rebuilt
  `lua-5.1.5.dll`): engine fixes, faster code paths, memory-leak fixes, graphics options, a modern UI host (Chromium 156)
  and load-time fixes. Nothing is injected into the game from outside;
- **game-side fixes**: Lua and UI changes applied to your own copy of the game's files, plus fixes for Stonehearth ACE
  in their own mod (`stonehearth_expanded_ace`), which loads only with ACE.

## Measured against the base game

Beta 4 and the base game on the same PC, the same saves and ACE 0.9.6.22b, 15 minutes each. Your numbers depend on
your PC and your town.

**A big town: 200 hearthlings, game speed set to 4x**

| | Base game | Stonehearth Expanded | Difference |
|---|---|---|---|
| Speed the game actually reaches (4x is the goal) | 2.39x | 3.20x | 34 % faster |
| Frames that stutter (slower than 15 frames per second) | 21.8 % | 15.0 % | about 30 % fewer |
| Memory used | 11.2 GB | 7.0 GB | 4.2 GB less |

**A medium town: 100 hearthlings, game speed set to 1x**

| | Base game | Stonehearth Expanded | Difference |
|---|---|---|---|
| Speed the game actually reaches (1x is the goal) | 0.77x | 0.98x | 27 % faster |
| Frames that stutter (slower than 15 frames per second) | 20.6 % | 1.1 % | almost none left |
| Memory used | 8.7 GB | 6.1 GB | 2.6 GB less |

## Major fixes and improvements

**Speed**
- Faster pathfinding: the engine's path searches do much less repeated work.
- A faster script engine: the game's Lua 5.1.5 rebuilt from source with a faster memory allocator and cheaper object
  handling, and many hot engine and script paths made cheaper (sensors, regions, navigation filters, AI planning).
- Much faster loading and start-up: in our big test towns, loading a save from the click to playing went from about
  2 minutes to about 40 seconds, and starting the game from about 50 to under 30 seconds (the game's mod check is cached,
  file paths are looked up once, and the loading screen ends as soon as the game is ready). Long start-up stalls with
  large unpacked mod folders are gone.
- Saves are written on a background thread, so saving pauses the game for less time.
- The build menu no longer streams item updates to the interface while it is closed.

**Memory leaks fixed**
- In the engine: UI data streams that were never released; item-search results of removed objects; particle effects
  that leaked their mesh data and graphics buffers; an unused multiplayer copy of the game's data in single player
  (about 550 MB in a big town); UI events that piled up without limit; expired UI data on the client; a shared building
  geometry cache that never let go of old entries; script object pools that never gave memory back.
- In the game's UI: nested UI subscriptions that stayed alive after every update (fixed in the UI library, so it helps
  the base game, ACE and other mods' windows).
- In the game's scripts: unit target lists that kept a listener on every target they ever had; a threat listener left
  behind at every sighting of an enemy; material tag lists copied per object instead of shared; the item catalog's
  material lists built for every item up front (about 300 MB of script memory in a big modded town).
- Optional "Lower memory use" for the game (the Windows segment heap), set in the launcher.

**Crashes and errors**
- The well-known start-up and loading problems are fixed: the black screen with the menu music playing (where only F5
  helped), getting stuck on the Radiant logo, the world staying in slice mode with no text after loading a save, and
  code-like text in menus.
- Engine fixes for crashes at start-up and while loading big saves, a black screen on Continue and when switching saves
  in multiplayer, and an Engine Error when a third player joins a multiplayer save.
- Dozens of base-game script errors and stuck states fixed (many found by comparing with the AOC bug list, without using
  its code): clerics stuck in their heal animation, settlers stranded on finished buildings, egg hunts, quest steps that
  never happened, a leaving player's colour, item ownership in multiplayer and more.

**Interface**
- A modern interface: the game's UI now runs in a separate, up-to-date browser (Chromium 156) instead of the outdated
  Chrome 54 from 2016 that is built into the game. It uses about 350 MB less memory, runs the UI scripts faster, makes
  dropdown menus work, and if the interface ever crashes it restarts by itself instead of taking the game down.
  Windows 10 or 11; the old browser stays available as "Classic" (Settings → System → "Interface engine") and is used
  automatically if the new one cannot start.
- Graphics options: render scale with upscaling, a frame rate limit, particle amount, ambient occlusion detail and a
  multi-threaded animation option; the fallback renderer's white dots fixed.
- The shadow setting no longer resets; the crafter and workload panels are fixed; ACE's interface fixes also work in the
  Classic UI.
- Discord: a Rich Presence card that shows what you are doing in the game. While you host a multiplayer game, friends
  can ask to join from your card and you can send them game invites through Discord.

## Gameplay changes (minor)

These play a little differently from the base game. Most of them fix a base-game bug.

- **Game speed limited by town size:** above 80 hearthlings 4x is off, above 100 only 1x (at those speeds hearthlings
  cannot find their paths fast enough). Settings → Gameplay → "Speed limit by town size".
- **Unreachable storage warning (optional, off by default):** a storage no hearthling can reach says so in its window.
  Settings → Gameplay.
- **Building sites stay clear:** hearthlings no longer drop items on a building under construction, and an exhausted
  hearthling walks off a site before lying down.
- **Combat:** units drop a target that fled out of sight; chasing units re-plan around corners; units under a player's
  combat order stay out of conversations; a party attack order needs a hostile target; fighters keep their backpack
  packed during a fight; a fleeing citizen also flees a second attacker; citizens find shelter even when it was reserved;
  threat avoidance no longer re-checks enemies that left sight long ago.
- **Hearthlings:** among equally rated foods the best-made one is eaten first; a big XP gain stops at the job's max
  level; strong opinions stay.
- **Items and storage:** a full crate moved off a stockpile is emptied once instead of once per item; unloading a
  backpack waits long enough to store everything; unreachable items no longer slow down searches for reachable ones.
- **Town and events:** leftover hunted, released or escaped animals despawn (quest animals are kept); Jungle Day and
  gift letters work as intended; raid sizes keep growing after a load; Abandon is not offered on four story quests that
  would end their story line for good; command settings are kept when a save loads.

## Stonehearth ACE fixes

All our ACE fixes live in their own mod, `stonehearth_expanded_ace`. It loads only with ACE, is checked against the ACE
version you have (Workshop 0.9.6.22b, 0.9.6.22 and 0.9.6.21b), and steps aside wherever ACE has fixed something itself.

**Performance and memory**
- Restocking: each restock errand created a permanent search cache and background job (a leak); old restock directors
  stayed in memory with their copies of the inventory; restock searches are shared instead of repeated.
- Shop stocking compared every listed item with every catalog item (stalls of over a second); path, building-cost and
  harvest-filter lookups are cached; walking paths reuse their point lists.
- The item catalog's material lists are built only when needed.

**Bug fixes**
- "CHECK failed" / script-error pop-ups from crafting; a shepherd promotion that ran twice (double XP); healing items
  hidden by a reserved potion; damage modifiers (pavise, net traps) read from the wrong unit; premium animal feed that
  never raised animal quality; pets with an item form leaving that item in town at every load; the hunter's "avoid
  hunting" switch; Firstbloom egg hunts that lasted 16 hours instead of 12 / 10.
- A full drink level never counted as sated; fields kept their old growth rate after floods or frost; cisterns noticed a
  roof only when the weather changed; grazing animals picked a seed with no feed data.
- Storage: storages whose matching items were all reserved, universal storage owner changes in multiplayer, destroyed
  universal storages left in the save.
- Many error-path fixes (missing loot entries, removed drop-off points, quest storages, crafter info, parties, water
  pumps in rain).

**Gameplay changes (minor)**
- Hunger and thirst burn hourly as intended, about 28 % slower than the bugged rate.
- Units under a player's attack order take the ordered enemy as their target (crossbow archers too).
- Archers and trappers no longer target fish in the water.
- A miner out of blocks keeps digging instead of walking off to an unfinished ladder.
- Building material delivered but not used is dropped at the delivery area instead of vanishing.
- The restock watchdog no longer reboots a restock director that is still working.
- A restarted meal search offers last time's choice first.

## Requirements

- Windows 10 or 11, 64-bit.
- Stonehearth from Steam (version 1.1.0.949, the current Steam build), 64-bit.
- The game folder's path must be at most about 110 characters (`D:\SteamLibrary\steamapps\common\Stonehearth` is fine).
- Optional: the **Stonehearth ACE** mod from the Steam Workshop (0.9.6.22b; 0.9.6.22 and 0.9.6.21b work too).

No game files are shipped here: the launcher patches your own installation and keeps the original files, so it can
repair or remove everything, byte for byte.

## Install

1. From the **Releases** page, download either:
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

## Reporting bugs

- In the launcher, click **Bug report**: it collects the logs of the last runs, removes your paths and names (you can
  look at everything before it is saved), writes a zip and opens a prefilled issue here. Attach the zip.
- Or open an issue with the **Bug report** template on this repository's Issues page.
- Please say which release you use, whether ACE was on, and what you did right before the problem.

## Branches

- **`public`** (default): the source of the current release.
- **`dev`**: the newest development changes, once they are published.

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
- Stonehearth is (c) Radiant Entertainment. This project is not affiliated with or endorsed by Radiant Entertainment or
  Riot Games. Where our changes are based on the game's Lua / UI code, they are distributed as changes only.
- Stonehearth ACE is (c) its authors, MIT; our ACE fixes are in their own mod.
- Third-party software in the release: `packaging\THIRD_PARTY_NOTICES.txt`.
