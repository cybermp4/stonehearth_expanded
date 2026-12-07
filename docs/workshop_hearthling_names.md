# Workshop mod "Hearthling Names" (`workshop\cy_hearthling_names`)

User 2026-12-06: "hearthling names with alt as a separate mod for the steam workshop that auto deactivates when expanded
is installed". Stonehearth Expanded's own feature (Public release 1.0 item 7: `patches\smod_new\stonehearth\
stonehearth_expanded\names_client.lua`, `...\ui\stonehearth_expanded\names_toggle.js`) as a plain mod for players without
Expanded. The user uploads it to the Workshop (their account); nothing here publishes anything.

## What it does
- Tap **Left Alt** on its own: your hearthlings' names show above their heads; tap again: hidden. Alt combos (Alt+Enter,
  Alt+Z, Alt + click ping, Alt + wheel mining height, ACE's Alt+W/M/U/D/F), Ctrl/Shift + Alt, AltGr, Right Alt and Alt in
  a text field (chat, rename) never toggle. Works with and without ACE.
- Client only: nothing on the server, nothing in saves, no network traffic. Each player sees their own town's names.
- Off switch (optional, `user_settings.json`): `mods.cy_hearthling_names.alt_toggle = false`.

## Look: the game's own label, not Expanded's bubble
Expanded draws the names in a speech bubble with the Grobold font. That needs two things a Workshop mod cannot ship:
the native hook (`hook\src\name_bubble.h` gives those labels their own material; Lua cannot set a text node's material)
and the bubble font made at install from the game's font (`launcher\src\GenFont.cs`). So the mod uses the game's own
text labels, as the zone rulers do (the look of the first names build, d323a99d): white text without a background,
smaller as you zoom out, visible through roofs; letters outside printable ASCII lose their accents (Jörg -> Jorg) or
become '?'. Label 2 blocks above the hearthling's collision box.

## Stonehearth Expanded installed: the mod steps aside
- Key script: does nothing while `window.stonehearthExpandedNamesToggle === true` (set by Expanded's own names script),
  checked at every tap, so the load order of the two scripts does not matter.
- Lua: `cy_hearthling_names:toggle_names` reads the stonehearth manifest once; with Expanded's function
  `stonehearth_expanded_toggle_names` in it, it answers "Stonehearth Expanded is installed" and draws nothing (one log
  line). An unreadable manifest counts as no Expanded.
- "Play without Expanded" puts the base game's archives back: no flag, no function, so the mod works there.
- Expanded itself needs no change.

## Tests
- `tools\ws_names_toggle_js_test.ps1` (cscript Chakra, ES5): 27 checks + 7 mutations (incl. `no_expanded`) - PASS
  2026-12-06.
- `tools\luarun\tests\ws_names_test.lua` (in `run_list.txt`): Expanded's names test parts A-F with the mod's names
  and plain labels, plus part X (Expanded installed / unreadable manifest); 11 of 11 mutations caught, PASS on our Lua
  DLL and the game's 2026-12-06.
- In game: NOT run yet. Needed: the base game (`bench_run -Vanilla` style: stock archives, no hook) with the mod in
  `mods\`: tap shows / hides labels on the 100 save, combos do not toggle, Classic UI; then Expanded + the mod: only
  Expanded's bubbles, the mod's log line "Stonehearth Expanded is installed".

## Workshop page text (draft for the user)
**Hearthling Names** - tap Left Alt to show or hide your hearthlings' names above their heads. Tap again to hide them.
Alt combinations (Alt+Enter, Alt+Z, Alt+click ping, Alt+mouse wheel) do not toggle it, and neither does typing in chat.
Client only: works in multiplayer, changes nothing in your saves, and can be removed at any time. Works with and
without ACE. If Stonehearth Expanded is installed, this mod turns itself off: Expanded has the same feature built in.
