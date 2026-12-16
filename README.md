
<p align="center">
  <img src="stonehearth-expanded-banner.png"
       alt="Stonehearth Expanded"
       width="100%">
</p>

# Stonehearth Expanded

Stonehearth Expanded makes **Stonehearth** run better and use less memory. It fixes engine-level bugs and memory leaks
of the base game, and includes optional bug fixes for the **Stonehearth ACE** mod.

### ⬇ [Download the latest release](https://github.com/cybermp4/stonehearth_expanded/releases) (currently 1.1.3)

## Highlights

- **Higher frame rate (new in 1.1):** about 80 frames per second instead of the base game's 65 in our 200-hearthling
  town, and 120 instead of 80 in the 100-hearthling town.
- **Faster:** our test towns ran 26–32 % faster than the base game.
- **Less memory:** 3.1–4.7 GB less in those towns, and many memory leaks fixed.
- **Updates itself:** the launcher's **UPDATE** downloads and installs new releases for you.
- **Faster loading:** loading a big save takes about 40 seconds instead of 2 minutes.
- **Fewer problems:** no more black screen at start-up, and dozens of crashes and stuck states fixed.
- **Modern interface:** an up-to-date browser for the game's UI, plus new graphics options and Discord invites.
- **Better gameplay fixes:** hearthlings no longer drop what they carry on the way, move orders work in big towns,
  stuck buildings carry on, and new options in Settings (ranged kiting, compact command buttons, a template grid and
  more). Everything new in each version is in the [release notes](https://github.com/cybermp4/stonehearth_expanded/releases).
- **Works with ACE and without it.** Your saves stay compatible with the base game.

## Measured against the base game

Measured with 1.1.1 (frames per second with 1.1.2); 1.1.3 was not measured again. Same PC, same saves, ACE 0.9.6.23 on,
15 minutes each. Your numbers depend on your PC and your town.

**Big town: 200 hearthlings at 4x speed**

| | Base game | Stonehearth Expanded | Difference |
|---|---|---|---|
| Speed reached (4x is the goal) | 2.39x | 3.16x | **32 % faster** |
| Stuttering frames (under 15 fps) | 21.8 % | 11.9 % | about 45 % fewer |
| Memory used | 11.2 GB | 6.5 GB | **4.7 GB less** |

The big town's stuttering varies from run to run (another run: 13.7 %).

**Medium town: 100 hearthlings at 1x speed**

| | Base game | Stonehearth Expanded | Difference |
|---|---|---|---|
| Speed reached (1x is the goal) | 0.77x | 0.97x | **26 % faster** |
| Stuttering frames (under 15 fps) | 20.6 % | 1.1 % | almost none left |
| Memory used | 8.7 GB | 5.5 GB | **3.1 GB less** |

**Frames per second** (game speed 1, Ultra shadows; measured with 1.1.2)

| | Base game | Stonehearth Expanded | Difference |
|---|---|---|---|
| Big town (200 hearthlings) | 65 | 80 | **23 % more** |
| Medium town (100 hearthlings) | 80 | 120 | **50 % more** |

## Install

You need Windows 10 or 11 (64-bit) and Stonehearth from Steam. ACE is optional.

1. Download the **setup** from the [Releases](https://github.com/cybermp4/stonehearth_expanded/releases) page and run it.
   No administrator needed. (Or take the **zip**, unzip it outside the game folder and run `StonehearthExpanded.exe`.)
2. Press **INSTALL**. Your saves are backed up first.
3. Press **PLAY**. Steam's own Play button opens the launcher too.

**Update:** when a new release is out, the launcher's **PLAY** turns into a yellow **UPDATE**: press it, and the launcher
downloads and installs the new release itself (from 1.1.1 on; from an older version, run the new setup once). Saves
and settings are kept.
**Uninstall:** launcher → Settings → **Uninstall…**. Every game file goes back to the original, byte for byte.

<details>
<summary><b>More install details</b></summary>

- The game folder's path must be at most about 110 characters (`D:\SteamLibrary\steamapps\common\Stonehearth` is fine).
- ACE: Workshop 0.9.6.23b (the current one) is supported; 0.9.6.23, 0.9.6.22 (up to 0.9.6.22c) and 0.9.6.21b work too.
- Save backups go to `Documents\Stonehearth Expanded\Save backups`.
- **Play without Expanded** in the launcher starts the base game (your other mods still load).
- No game files are shipped: the launcher patches your own installation and keeps the original files, so it can
  repair or remove everything.
- An older launcher never changes a newer install.

</details>

<details>
<summary><b>Linux / Steam Deck (Proton): untested</b></summary>

Stonehearth runs on Linux and the Steam Deck only through Steam's Proton (Wine). Stonehearth Expanded has not been
tested there; the launcher is a Windows program as well and is untested under Proton too.

When the game runs under Wine, Stonehearth Expanded notices it at start and turns off what cannot work there or has
never been tried there:

- **The Modern interface:** the game uses Classic (its own built-in browser) at once, with no warning; in Settings →
  Graphics → *Interface engine*, Modern is greyed out ("untested on Linux / Proton"). Modern is a second program
  (Chromium) that has never been tried under Wine.
- **Discord status and Join through Discord:** they talk to the Discord app through a Windows pipe, which does not
  reach the Linux Discord app. The Discord row in Settings is hidden.

Everything else (the speed, memory and bug fixes, the graphics options) stays on. *Lower memory use* (Windows' segment
heap) has no effect under Wine, which has its own memory manager.

To try everything anyway, add the line `wine_safe=0` to `x64/stonehearth_expanded/features.user.ini` in the game
folder (make the file if it is not there; delete the line to go back). Please report how it goes, working or not.

Where the files are (game folder = `<Steam library>/steamapps/common/Stonehearth`; the default library is
`~/.local/share/Steam`, on a Steam Deck `/home/deck/.local/share/Steam` or the library on the SD card):

- `stonehearth_expanded/logs/<date_time>/hook.log`: its `platform:` lines say what was found (Wine and Linux kernel
  version, Proton, Steam Deck) and what was turned off; `summary.txt` next to it has the same as `platform_*` lines.
- `stonehearth.log`: the game's own log.
- Windows programs see their own user folder inside a Proton prefix; the game's is
  `<Steam library>/steamapps/compatdata/253250/pfx/drive_c/users/steamuser/`. The launcher's bug report zip (Desktop)
  and save backups (Documents) land in the prefix the launcher runs in.
- Proton's own log: Steam launch options `PROTON_LOG=1 %command%` write `~/steam-253250.log`.

</details>

## What it changes

<details>
<summary><b>Speed and loading</b></summary>

- **Drawing (new in 1.1):** each frame does much less work (objects that would not change the picture are skipped, results
  that did not change are reused), with the same picture: 23 to 50 % more frames per second than the base game.
- **Start-up (new in 1.1):** the game keeps the item catalog it builds at start and reuses it at the next start.
- Faster pathfinding: the engine's path searches do much less repeated work.
- A faster script engine: the game's Lua rebuilt from source with a faster memory allocator and cheaper object
  handling; many hot engine and script paths made cheaper (sensors, regions, navigation, AI planning).
- Loading a big save: about 2 minutes → about 40 seconds. Starting the game: about 50 → under 30 seconds.
  Long start-up stalls with large unpacked mod folders are gone.
- Saving pauses the game for less time (it writes on a background thread).
- The build menu no longer streams item updates while it is closed.

</details>

<details>
<summary><b>Memory leaks fixed</b></summary>

- **Engine:** UI data streams never released; item-search results of removed objects; particle effects leaking mesh
  data and graphics buffers; an unused multiplayer copy of the game's data in single player (about 550 MB in a big
  town); UI events piling up; expired UI data on the client; a building geometry cache that never let go; script
  object pools that never gave memory back.
- **UI:** nested UI subscriptions that stayed alive after every update (helps the base game, ACE and other mods).
- **Scripts:** target lists keeping a listener on every target ever seen; a threat listener left behind at every enemy
  sighting; material lists copied per object; the item catalog's material lists built up front (about 300 MB in a big
  modded town).
- Optional "Lower memory use" (the Windows segment heap), in the launcher.

</details>

<details>
<summary><b>Crashes and errors</b></summary>

- The well-known start-up and loading problems: the black screen with the menu music playing (where only F5 helped),
  getting stuck on the Radiant logo, slice mode with no text after loading, code-like text in menus.
- Crashes at start-up and while loading big saves; black screens on Continue and when switching saves in multiplayer;
  an Engine Error when a third player joins a multiplayer save.
- Dozens of base-game script errors and stuck states: clerics stuck healing, settlers stranded on finished buildings,
  egg hunts, quest steps that never happened, a leaving player's colour, item ownership in multiplayer and more.

</details>

<details>
<summary><b>Interface</b></summary>

- **Modern interface:** the UI runs in an up-to-date browser (Chromium 156) instead of the game's Chrome 54 from 2016:
  about 350 MB less memory, faster UI, working dropdowns, and a UI crash restarts the UI instead of taking the game
  down. Windows 10 or 11; "Classic" stays available (Settings → System → "Interface engine").
- **Graphics options:** an "Expanded" preset above Ultra, more lights, shadows and draw distance than the game's sliders allow,
  render scale with upscaling, frame rate limit, particle amount, ambient occlusion detail,
  multi-threaded animation; the fallback renderer's white dots fixed.
- **Discord:** a Rich Presence card; friends can ask to join your multiplayer game and you can invite them.
- The shadow setting no longer resets; crafter and workload panels fixed; ACE's interface fixes also work in Classic.

</details>

<details>
<summary><b>Gameplay changes (minor)</b></summary>

Most of these fix a base-game bug.

- **Speed limit by town size:** above 80 hearthlings 4x is off, above 100 only 1x (Settings → Gameplay).
- **Unreachable storage warning** (optional, off by default): a storage nobody can reach says so (Settings → Gameplay).
- **Ladders built by themselves:**
  - **Ingredients nobody can reach**, for example stone at the bottom of a pit: the crafter builds up to two ladders to
    them. The ladders stay; remove them like any other ladder (on by default, can be turned off: Settings → Gameplay →
    "Ladders to unreachable ingredients").
  - **A hearthling walled in by a building**, for example in a window gap, or left on top of a finished one gets a ladder
    down. It is removed afterwards.
  - **Firstbloom eggs** (with ACE): an egg you ordered collected on a cliff or a roof, or down a pit, gets a ladder. It
    comes down once the egg is gone.
- **You can see what they are doing:** "grabbing equipment" while a hearthling puts on armor, a weapon, a tool or clothes
  (before: often "restocking items"); "stuck: can't reach Stone" or "stuck: waiting for a ladder to Stone" instead of
  "idle" when a crafter cannot get an ingredient; the citizens window shows the new job title right after a change of job.
- **Crafters** no longer give up on an ingredient because they were busy with other work, and try a stuck order again as
  soon as the ingredient is in reach instead of up to two hours later. A crafter already carrying some of the ingredients
  fetches only what is still missing.
- **Carrying and hauling:**
  - A hearthling goes straight to its next task instead of emptying its backpack first; the items go into storage when it
    has nothing else to do.
  - A hearthling that starts something else puts what it carries into its backpack instead of on the ground. Builders do
    the same with material they cannot use right now.
  - An idle hearthling waits about 6 game seconds before it puts things away, so its next task can take them along.
- **Move orders:** a fighter stands still while its path is worked out (at most 30 seconds), then goes; in big towns such
  orders often seemed ignored. A party member that cannot reach its own place in the formation goes to the spot you
  clicked.
- **Rescues:** a soldier's Move order onto a downed hearthling starts the rescue; the rescue icon goes away once it is
  done, and the Cancel tool really ends it.
- **Expanded's Ranged Kiting** (on by default, can be turned off): ranged units finish stepping back from a close enemy
  before they shoot again (Settings → Gameplay).
- **Compact command buttons** (on by default, can be turned off): hearthlings with more than 4 command buttons (workers,
  crafters, soldiers) show them smaller, in rows, so all stay in view (the Combat Expansion mod's layout; Settings →
  Gameplay).
- **Template grid and folders** (on by default, can be turned off): the building templates list as a wide grid in
  folders you open and close: yours, the base game's, one per mod (the Building Expansion mod's layout; Settings →
  Gameplay).
- **Workshop mods:** "[ACE Required] Enable Building Expansion", "... Combat Expansion", "... Pet Expansion"
  and "Enable Improved Follow Camera" turn these Steam Workshop mods on or off without the Mods screen, after a
  restart; a mod you are not subscribed to links to its Workshop page (Settings → Gameplay).
- **Hearthling names:** tap Left Alt to show or hide them; "Enable Hearthling Names" turns them off (Settings → Gameplay).
- **Multiplayer chat:** a quiet sound for new messages from other players (on by default, can be turned off: Settings →
  Gameplay → "Chat sound for new messages") and emojis (a picker next to the chat input, or typed codes such as `:)`
  and `:smile:`; players without Stonehearth Expanded see the code as typed).
- **Building:**
  - Building sites stay clear: no items dropped on buildings under construction; exhausted hearthlings walk off first.
  - More builders can work on the same wall. A finished building's scaffolding comes down as soon as nobody is on it or
    near it; before, it came down after 30 seconds, even with someone still on it.
  - A building no longer waits forever for furniture you cancelled.
  - The material you pick for placed stairs is kept, and so are holes cut into stairs. Doors, windows and paint turn with a
    rotated wall.
  - Each building keeps its newest 50 undo steps.
- **Combat:** units drop targets that fled out of sight, re-plan chases around corners, take roads on long chases, keep
  their backpacks packed in a fight and stay out of conversations under orders; party attacks need a hostile target; a
  fleeing citizen also flees a second attacker; shelter is found even when reserved; a raider that cannot find its way
  home leaves after a day.
- **Hearthlings:** the best-made food is eaten first among equal choices; a big XP gain stops at the job's max level;
  strong opinions stay; a lonely hearthling looks for company again; a sleep that was cut off before it began no longer
  counts as a full night's rest; farmers fill the basket exactly.
- **Items:** a full crate is emptied once, not once per item; backpacks are fully unloaded into storage; unreachable
  items no longer slow searches for reachable ones.
- **Trapping:** a trapped animal appears on the ground near the trap, not up in a tree; a placed trap gets the trapper's
  perk bonus.
- **Town and events:** leftover hunted / released / escaped animals despawn (quest animals stay; Settings → Gameplay →
  "Leftover animals leave" turns it off); Jungle Day and gift letters work; raid sizes keep growing after a load;
  Abandon is not offered on four story quests that would end their story line; command settings are kept on load.

</details>

<details>
<summary><b>Stonehearth ACE fixes</b> (optional, load only with ACE)</summary>

All ACE fixes are in their own mod, `stonehearth_expanded_ace`. It checks your ACE version (0.9.6.23 up to 0.9.6.23b,
0.9.6.22 up to 0.9.6.22c, 0.9.6.21b) and steps aside wherever ACE has fixed something itself. Fixes that ACE has taken over
are removed from it.

- **Performance and memory:** restocking started over although it was still working; restock checks all in one frame;
  shop stocking stalls of over a second; cached path, building-cost and harvest lookups; the item
  catalog's material lists built only when needed.
- **Bug fixes:** crafting "CHECK failed" pop-ups; double shepherd promotion XP; hidden healing items; damage modifiers
  read from the wrong unit; premium feed that never raised animal quality; pets leaving their item form in town;
  the hunter's "avoid hunting" switch; 16-hour egg hunts; a full drink never counting as sated; field growth after
  floods or frost; cistern roofs; storage and many error-path fixes.
- **Minor gameplay:**
  - **Hearthlings:** hunger and thirst burn hourly as intended (about 28 % slower than the bug); gear a hearthling takes
    off goes into storage, not on the ground; weather and wound penalties end when their stacks run out.
  - **Combat:** attack orders are followed (crossbows too); archers and trappers stop targeting fish; soldiers rest until
    90 % health instead of getting up and going back to bed in a loop; a cleric in training stops when its target walks
    away.
  - **Mining and building:** miners keep digging instead of walking to an unfinished ladder; mining ladders come down from
    the bottom up, after the mined items are carried off (with ACE's "Auto Remove Mining Zone Ladders"); unused building
    material is dropped instead of vanishing.
  - **Farms and animals:** fields follow each season change at once; on Jungle Day crops grow 3 times faster for the whole
    24 hours; after you change a pasture's animal, the old ones go to a pasture of their own kind.
  - **Crafting and trade:** an automatic Maintain order keeps that many items in stock, not that many crafts; a merchant
    comes and waits by the fire in a town without market stalls; traders also stock 16 goods that ACE's lists had under
    wrong names.
  - **Firstbloom:** the eggs are spread out, and a hunt keeps counting after you load a save.

</details>

## Bugs

Click **Bug report** in the launcher: it collects the logs (with your names and paths removed), makes a zip and opens
a prefilled issue here. Please say whether ACE was on and what you did right before the problem.

## For developers

**Start with [ARCHITECTURE.md](ARCHITECTURE.md)**: what runs where, the main files of each part, and how a change is
built and tested. The design notes and measurements are listed in [docs/README.md](docs/README.md).

<details>
<summary><b>How it works and how to build it (short version)</b></summary>

Three parts:

- **Launcher** (`launcher\`): installs, updates, repairs and uninstalls, starts the game, makes bug reports.
- **Native hook** (`hook\`): the game loads its own `lua-5.1.5.dll`; we ship a rebuilt one (`hook\lua51`) that
  loads our hook DLL. The hook patches the engine in memory (engine fixes, faster code paths, memory fixes, graphics
  options, the Chromium 156 UI host in `hook\uihost`). Nothing is injected from outside.
- **Game-side fixes** (`patches\`, `mods\`): our changes to the game's own files as line diffs, applied to the
  player's own copy, plus our Lua mods (the ACE fixes in `stonehearth_expanded_ace`).

Build tools: Visual Studio 2026 (version 18) Community with "Desktop development with C++" and the .NET Framework 4.8
targeting pack. Third-party sources go in `third_party\` next to the repository: mimalloc 3.6.1 (MIT) and the CEF 156
binary distribution (BSD).

- `hook\build.cmd` - the hook; `hook\lua51\build_lua.cmd` - the Lua DLL; `hook\uihost\build_uihost.cmd` - the
  UI host; `launcher\build.cmd` - the launcher and the payload tool.
- Tests: `launcher\test\offline_test.ps1`, `hook\test\`, `tools\luarun\run_tests.ps1` (all Lua tests), `tools\*_js_test.ps1` (UI).
- The developer tools assume a game copy at `C:\Dev\Stonehearth` and this repository at `C:\Dev\StonehearthPerf`.

Branches: **`public`** (default) is the current release; **`dev`** gets the newest changes once they are published.

</details>

## Licence

Our code is MIT (`LICENSE`). Stonehearth is (c) Radiant Entertainment; this project is not affiliated with or endorsed
by Radiant Entertainment or Riot Games, and changes to the game's files are distributed as changes only.
Stonehearth Expanded is a standalone project, not affiliated with ACE (Authorized Community Expansion) or its team.
Stonehearth ACE is (c) its authors, MIT. Third-party software: `packaging\THIRD_PARTY_NOTICES.txt`.
