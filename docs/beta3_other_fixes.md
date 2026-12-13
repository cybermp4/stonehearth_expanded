# Beta 3 fixes from the beta 2 play test (AOC / batch chat, branch beta3-aoc, 2026-11-26)

Items from `docs\beta2_feedback.md` (M5, D4) and the beta 3 carry-over list (daily_report_bulletin_pair). Our own code
throughout; ACE's code (MIT) is copied only where a function had to be replaced, with the changed lines marked. Every fix:
own switch, default on, pinned to the exact stock / ACE function (it stands down with a logged reason when that changes),
switch in `tools\playtest.ps1`, offline tests with mutations that must fail.

## M5 (P1): Engine Error when a third player embarks in an existing multiplayer save

**The error** (the user's notes, release-949): `stonehearth/renderers/presence/presence_renderer.lua:280: attempt to index
local 'render_entity' (a nil value)`, in the function that starts at line 274.

**What runs there.** `PresenceRenderer:_start_beacon_effects` (stock 272-288) runs on the client of a player who has not
placed a camp yet (`initialize` 46-51, and 305 when a camp is taken back). It asks the server for the banner of every
non-NPC player's town (`town_service.lua:172-182`) and starts a client-only "town beacon" effect on each other player's
banner, through the banner's render entity on this client (`_radiant.client.get_render_entity`, 279). Line 280 uses that
render entity without a check. Stock code elsewhere checks it (`camera_call_handler.lua:27-30`, `client_building.lua:121-122`).

**Why the banner has no render entity yet.**
- A joining client gets the whole world streamed by the host (`Store::AddStreamer`, every object to every client:
  `docs\net_stream.md` 1).
- It makes the render entities of those objects on its following updates (`docs\load_time.md` 4).
- The banner list is a separate call. Its answer can arrive before the banner's render entity exists.
- In a new game no banner exists while the players join, so the loop has nothing to do. In an existing save the other
  players' banners exist at once, so the joining player's first answer names entities this client has not rendered yet.
  That matches the user's case: a new third player in a save where two players had already settled.
- A banner entity that is not in the world never gets a render entity on any client.

**The fix:** `stonehearth_expanded_bugfix` client, `presence_beacon_wait` (`mods.stonehearth_expanded_bugfix.presence_beacon_wait`, error path, on).
- A banner without a render entity is left out for now and asked for again every 2 s, at most 30 times.
- Each try asks the server exactly as stock does, and starts only the beacons that are still missing.
- Waiting ends when the camp is placed (the timer is cancelled before stock's `_stop_beacon_effects`) or when the renderer
  is gone (stock's `destroy` ends its datastore trace).
- A banner that has its render entity gets its beacon exactly as in stock. Stock raised in the answer's callback, so the
  banners after the missing one got no beacon either.
- ACE patches three other functions of this renderer (`ace_presence_renderer.lua`), so the fix applies in ACE games too.
- Not tested in game: it needs three players. Offline: `tools\luarun\tests\presence_beacon_wait_test.lua`.

## D4 (P2): items removed from mods still listed in a hearthling's Appeal

**What it was.** The character sheet's Appeal tab (`_updateItemPreferences`) lists every entry of the hearthling's
`stonehearth:appeal` `item_preferences` (item uri -> love / like / dislike). Preferences are rolled from the catalog when
a hearthling is made and stay in the save. After a mod is removed, its items have no catalog data, and the list showed
them anyway: the raw uri as the name, with no icon. ACE's copy of the file (which replaces the stock one through ACE's
manifest) does the same.

**The fix:** `appeal_missing_items` (`mods.stonehearth.stonehearth_expanded_appeal_missing_items`, on by default).
- A preference whose item has no catalog data is left out of the list. Its category stays, so the list keeps its three
  entries; a category with nothing left shows its title only.
- Nothing in the save changes: with its mod back, the preference is listed again (no save content is deleted).
- ACE games: `stonehearth_expanded_ace` PATCH 102 in `ui\expanded_ace_ui.js` replaces ACE's `_updateItemPreferences`
  with a line-for-line copy plus the skip (print guard `3315/1deccfbe`).
- Stock games: our baked copy of `stonehearth/ui/game/character_sheets/citizen_character_sheet/citizen_character_sheet.js`
  (`patches\smod`, `.shdiff`), the same skip.
- Not changed: the appeal itself. A preference for an item that no longer exists never matches an item in the world,
  in stock or here.

## daily_report_bulletin_pair: stood down in every ACE game (beta 2 in-game check)

**The cause.**
- ACE replaces radiant's class library through its manifest (`"radiant/lib/unclasslib.lua"`).
- ACE's version keeps a class's own `destroy` as `__user_destroy` (`unclasslib.lua:83-89`). It answers `Class.destroy`
  with its common wrapper (`class_mt:destroy`, 285-295), which calls `__user_destroy` once per object.
- The daily report script is a `class()` class, so in an ACE game `R.destroy` was ACE's wrapper. Our span check (stock
  288-298) failed, and the fix stood down: "not the stock ones".
- Classes made with `radiant.class()` (AI actions, for example) are not affected. Of the stock fixes that pin a `destroy`
  or `__init`, only this one stood down in the beta 2 game log.
- The offline test had used a plain `class()` for its ACE runs too, so it never saw this.

**The fix.**
- Stock's `destroy` is read at `__user_destroy` first (stock's class library has no such field). The assignment lands
  there again through ACE's `__newindex`. Our `party_outline_release` and `stonehearth_expanded_aifix` already did this.
- A stand-down now names what the span check saw: source and lines of both functions, plus "(as __user_destroy)" with
  ACE.
- `stock_batch4_fixes_test.lua` loads ACE's real class library for its ACE runs. Main's code (d957cc0) fails 23 checks
  there; mutation `report_ace_destroy` (reading `R.destroy` again) fails 22.

## Tests

- `presence_beacon_wait_test.lua`: the real stock renderer, a plain `class()` and ACE's class library with ACE's real
  renderer patch. Stock raises the user's error; fixed: B late banner, C camp placed while waiting, D renderer destroyed,
  E never rendered (30 tries, then stops), F everything rendered = stock, G camp placed before the first answer.
  5 mutations fail it.
- `stock_batch4_fixes_test.lua`: as above. 13 mutations fail it.
- `ace_ui_fixes_test.html` case `appeal_missing_items` (stock / fixed / default / switch words / stand-down / 2 mutations),
  `stock_ui_batch4_test.html` case `appeal_missing_items` (stock / off / on / default / words / junk / 1 mutation).
- The Lua regression (`aoc_fixes_regress.sh`, now with `presence_beacon_wait_test`) on copies of both Lua DLLs.
- `ace_classlib_pins_test.lua` (static, in the regression): every span pin on `destroy` / `__init` / `__get` / `__set`
  in our five mod files, checked against how the pinned class is made. A `class()` class needs the ACE handling, an ACE
  stand-down or an allowlist entry with its reason. Today: 15 pins judged, all `radiant.class()` or handled. Main
  d957cc0's stonehearth_expanded_bugfix fails it (daily_report_bulletin_pair).

## In-game load check (main 67ab629, 2026-11-26)

`tools\beta3_other_load_test.ps1`, run `runs\20261126_113704`, output `runs\_beta3_aoc\20261126_113648`.
- Setup: `mods\stonehearth_expanded_ace` mirrored from main, smods rebaked (`-Restore`, `-Build -Apply`, `-Check`
  passed); one bench_run on a copy of the 200 save at 4x, 10-min window, `-Playtest -SegmentHeap` with every
  `features.player.ini` key, `discord=0`. 16.33 ticks/s.
- **All checks PASS**:
  - server, the save's init: `daily_report_bulletin_pair: applied` in the ACE game (it stood down there up to beta 2);
    the 17 ACE fixes of the AOC 0.97.9 batch and the other 5 stock ones still applied;
  - client: `presence_beacon_wait: applied`;
  - live UI: `appeal_missing_items` (PATCH 102) and PATCH 85-89 "applied", no ACE UI fix in another state;
  - 0 script errors since the save's load, 0 JS error lines, 0 hook REFUSED / FAILED.
- Not seen in 10 minutes: the patched code of either fix running (no report finished, no joining player).
- bench.txt notes `EXE_HEAP_MISMATCH(exe=segment,heap=nt)`. This is not from this batch. It is the first-sample rule
  that also flagged the AOC runs on 11-23; main now loads the hook from our Lua DLL in-process, and its allocator heaps
  are made early. Passed to the coordinator.
- For the user's test: D4 (a save whose hearthlings had items of a removed mod) and M5 (a third player joining an
  existing multiplayer save before placing a camp).
