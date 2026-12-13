# ACE 0.9.6.23 ("Frostfeast", forum 2026-12-08): what it may do to our fixes

Pre-arrival review from the changelog only: forum post 248 in the ACE pre-release thread
(https://discourse.stonehearth.net/t/43079/248). Not on the Steam Workshop yet (user 2026-12-08: waiting for it to go
live), so no files: nothing below is checked against ACE's code. Our code: main 4de5cd08 (= the 1.0 release code plus
docs). The full audit runs when the files are here (see the end).

## What 1.0 players get when it goes live
- There is no ACE version gate. Every ACE fix checks the exact ACE function it replaces (its `same_span` pin). Where
  ACE changed that function, the fix stands down by itself and the game log says so; the rest keep running. A mismatch
  cannot break the game.
- So the risks are: fixes that silently stop (ACE changed their function), and drift where ACE changed code around a
  pinned function that itself stayed the same (the diff review catches those).
- Our texts say "the current Workshop version is supported" (README, Workshop description). That is true for 0.9.6.22c;
  for 0.9.6.23 it is unverified until the audit below.

## Probably the same bugs we fix (ACE's fix may replace ours)
| ACE 0.9.6.23 changelog | ours | on arrival |
|---|---|---|
| "prevented Jacko ... from giving others their happiness thought" | PATCH 121 `jacko_raycast_require` (ACE 0.9.6.22's `_start_protecting` calls RaycastLib without requiring it: a script error every 15 game minutes, no thought) | very likely the same bug. If ACE changed the function, ours stands down; if ACE only added a `require` at the top, ours still runs (same result, harmless). Remove ours once the diff confirms. |
| "the logic that selects which merchants will spawn for the day" | PATCH 156 `merchant_draw_repeat` (a tier draw that repeats a merchant ends the whole selection: a stall stays empty) | likely the same; check ACE's new `_get_merchants_to_spawn` handles the repeat, then remove ours. |
| "pet owner assignment that could conflict with bed assignment" | PATCH 157 `pet_owner_real_pets` ("Change pet owner" with a bed selected turned the bed into a pet) | likely the same; check whether ACE fixed it in the picker (UI) or the handler. If only the UI: keep ours as the server-side guard? Decide on the diff. |
| "a couple of issues with the farming UI where information could be incorrectly displayed" | our field panel UI fixes (empty panel, another field's water range, light at the edge of the best range) and the flood / frost rows for crops that ignore water | partly or wholly the same: diff ACE's field UI against each of our four. |

## Areas ACE changed that our fixes touch (re-check pins and behaviour)
| ACE 0.9.6.23 change | our fixes there |
|---|---|
| storing items that have an iconic form ("a logical issue") | storage fixes PATCH 40 `storage_rating_free`, 41 `storage_lease_wake`, 67 `storage_dead_entries`; backpacks into storage (PATCH 113) and gear into storage (PATCH 160), which pick "the nearest storage that takes the item" |
| storage presets can no longer be overwritten by accident | our UI fix "loading a storage preset with no material" (same window) |
| fish trap timer more random | PATCH 118 `fish_trap_setup_destroyed` |
| trapping grounds spawn timer more random | "Leftover animals leave" (critters freed from traps); the trapped animal placed on the ground, not in a tree crown |
| search bars stick to the window top; a search bar on the merchants' Buy tab; a "Jobs" filter in the crafting search | the market stall item pop-up fix (pop-ups close when the list scrolls away); the crafter window "undefined Crafting Orders" fix; the workshop order amount box fix; the workshop order list leak fix |
| season overrides (new: an endless season swap offered during Frostfeast, Firstbloom and Candledark) | "Restore default main menu music" (reads the active season event); the snow / chilly rain light fix; PATCH 124 `vine_season_first_model`; the calendar fixes |
| Firstbloom and Candledark campaigns get the season override node | the Firstbloom egg hunt fixes (PATCH 100 `egg_hunt_nil_spot`, 197 `egg_hunt_spacing`, 201 `egg_hunt_after_load`, the egg ladders); the Elbezar return dialog fix (Candledark) |
| generic bulletin sizes changed | the bulletin dialog leak fix; PATCH 82 `quest_storage_bulletin_gone` |
| daily raid timer more random | the raid give-up fix; PATCH 27 `combat_music_hold_ace` |
| loot spawns on transformation loot rolls | PATCH 299 `dead_hive_extra_honey` (loot) |
| merchants: the traded amount weighs more when attracting merchants; travelers now pay quality prices | PATCH 210 `shop_alias_targets` (what shops offer); none of ours on prices |

## New content to watch in game
- **Coal Golems** (enemies, in mining loot and raids) and **Ignition** (an ignited thing burns until it is destroyed;
  cocoons, net traps, golems): our combat target fixes (`stale_target_drop`, `stale_target_drop_ace`, `chase_repath`)
  meet targets destroyed by fire; "Leftover animals leave" must not touch golems or cocoons.
- **Webbed** thought / cocoon fixes, **Preserves** in the Larder preset, gift text sizes: none of ours.

## Arrival audit, from the code (2026-12-10, the first 1.1 item)

The Workshop smod of 2026-12-08 09:11 (453,147,863 bytes; still the current one on 12-10), version.json "0.9.6.23"
("The Mercantile Update! - Frostfeast", Pre-Release). Extract: `C:\Dev\ace_workshop_0.9.6.23\stonehearth_ace` (27,918
files; manifest equal to the user's extract in OneDrive\...\references\stonehearth_ace). Compared with 0.9.6.22c
(`C:\Dev\ace_workshop_0.9.6.22c`), line ends ignored: 91 files changed, 27 new, 1 removed.

**Verdict: 4 of our fixes stood down on 0.9.6.23 although ACE did not fix their bug, and a fifth (PATCH 207) did so
with AOC installed; they are re-anchored (branch `ace-0.9.6.23`). 7 fixes stand down because ACE fixed the same bug (nothing to do), 2 run next to ACE's fix
(harmless), and one more (PATCH 152) now steps aside by ACE's version. Nothing of ours breaks on 0.9.6.23.**

### What ACE changed, file by file
Code (Lua):
- `components/transform/transform_component.lua` `_place_additional_items`: the extra items come from the same loot
  roll (was a second roll). = our PATCH 152 line for line.
- `monkey_patches/ace_jacko_script.lua`: requires RaycastLib at the top (Jacko's protector thought works again). = our
  PATCH 121.
- `monkey_patches/ace_player_market_stall_component.lua` `sell_next_items`: prices with the root form's quality. =
  our PATCH 158.
- `monkey_patches/ace_storage_component.lua` `add_item`: the "root form in the world" test written out; one line
  shorter, so everything below moves up a line (`remove_item` 652-708 -> 651-707, same text).
- `services/server/mercantile/player_mercantile_controller.lua` `_get_merchants_to_spawn`: a drawn tier merchant is
  removed from its tier and every lower tier (= our PATCH 156), with a guard for tiers without merchants (the script
  error that ACE's GitHub version of 12-06 had is fixed in the Workshop release).
- `stonehearth_ace_server.lua` + new `services/server/seasons/seasons_service.lua`: the seasons service is now a full
  override of the base game's file (was a monkey patch, `monkey_patches/ace_seasons_service.lua` removed), for the
  new **season override** (an endless season, offered during Frostfeast, Firstbloom and Candledark: new
  `override_season_script.lua` encounter, `event_season_override*.json` in the three campaigns, a clock text). It still
  sends `stonehearth:seasons:changed` (our water-volume listener, ace_server.lua:8499). We bake nothing into that
  file and pin nothing in it.
- `data/buffs/scripts/buff_combination.lua` (can re-check when another buff is added), `kill_on_expire.lua` (options
  to drop loot / kill through health), new `remove_components.lua`: for Ignition. None of ours.

UI (JS):
- `farm.js`: `_selectedCropUpdated` redraws for another field or size (= our PATCH 135); light at exactly the top of
  the best range shows "average" (= our PATCH 137).
- `people_picker.js` / `pet_ownership_picker.js`: the pet owner picker follows only pets (= our PATCH 142).
- `stockpile.js`: Enter on a preset name needs a valid preset / does not overwrite (= our PATCH 141, both run); a
  search filter on the item palette.
- `show_team_workshop.js`: a "search jobs" option (find recipes by the job that uses the item).
- `item_palette.js`: the palette sits in a scroll container with the search box below it; search from 1 letter.
- `shop_bulletin_dialog.js`: search on the Buy tab; the Sell list scrolls in the new container.
- `clock_widget.js`: shows "season override" instead of the days left.

Data (JSON, 67 + new files):
- New enemies: **coal golems** (3 kinds; forest population, 5 raid encounters, mining loot) on the same golem-raid
  template as the existing ore golems. **Ignition** buffs and effects (burns until destroyed). Webbed: player
  characters only.
- Frostfeast: its recipes no longer need a manual unlock and their category moved up (ordinal 999 -> 2 in all nine
  crafters); trees can drop mistletoe (1 in 9 rolls); Preserves in the Larder storage preset.
- Trapping: fish trap timer 12h+18h -> 20h+24h; trapping grounds check 8h+4h -> 8h+6h and animal spawns about half as
  often (e.g. 120-210 -> 300-530 min).
- Merchants: town net worth counts half (0.002 -> 0.001), trade total a bit more (0.014 -> 0.015).
- Raid difficulty tables (coal golems added), gm_index (Frostfeast entry moved, same content), locales, manifest
  (new aliases; one new override = the seasons service).

### Our fixes, one by one
Span audit (`ace_update_span_audit.lua`, 25 mod files, 585 pins): MATCH 211, MOVED 2, CHANGED 2, SAME-SPAN-NEW-BODY 1,
stock 345, ? 24. The 5 non-MATCH pins are the same ones the GitHub review of 12-06 found (notes
`ace_github_1d0077c_review.md`); the 24 "?" are table-driven pins, none on a changed file. UI prints (computed from the
file text, checked equal to our expected 0.9.6.22c prints): 4 changed, the other 12 on changed files unchanged.

| Fix | On 0.9.6.23 before this branch | ACE fixed the bug? | Done |
|---|---|---|---|
| PATCH 30 drop_all_once | stood down (remove_item moved one line) | no | re-anchored: `same_span(..., 652, 708, 651, 707)` |
| PATCH 134 farm_texts_late (UI) | stood down (print 1271 -> 1570) | no: still returns early while the texts are missing | variant `1570/f75765ba`, same install |
| PATCH 136 farm_flood_rows (UI) | stood down (print 9928 -> 9929) | no: crops that ignore water still hide the flood rows | variant `9929/55ed2018`, same install |
| workshop_rebuild_handlers (UI) | stood down (print 7604 -> 7727: one tooltip line added) | no: handlers still pile up on every rebuild | variant `7727/8da35e30`, same install |
| PATCH 207 consumable_ready_check (with AOC only) | stood down when AOC's V-1486 holds the slot: a version gate accepted ACE up to 0.9.6.22c (found by the offline suite, not the span audit) | no (use_equipped_consumable_action.lua unchanged) | gate widened to 0.9.6.23 |
| PATCH 152 transform_one_roll | ran (same span), replacing ACE's identical new body | yes | steps aside on ACE >= 0.9.6.23 (version check) |
| PATCH 121, 135, 137, 142, 156, 158 | stand down by themselves | yes | none (kept for older ACE copies) |
| PATCH 141, 157 | run next to ACE's fix | yes | none (harmless second guard) |

Lua offline suite (`run_tests.ps1`, copy of the Lua DLL): main on 0.9.6.22c 156 pass / 0 fail; the branch on 0.9.6.22c
156 / 0; the branch on 0.9.6.23 152 / 4 at first (three tests that expected ACE's now-fixed bugs, and PATCH 207's
version gate, see the table), after the fixes the ACE-related part (43 tests) 43 / 0. 3 tests skip on every run (no
material entries, names files not in this checkout).

UI tests (`ace_ui_fixes_test.html`, branch, Browser pane in front: the hidden pane throttles timers and fails the
workshop case's "stock" timing check):
- `/ace/` = 0.9.6.22c, whole page: 364 ok; FAIL only the 4 PATCH 105 baked trace.js expectations, stale since 3ea0b91
  (docs\aoc_0991_fixes.md), nothing of this change.
- `/ace/` = 0.9.6.23, whole page: 337 ok; besides those 4, only farm_size_refresh (135), farm_light_edge (137) and
  pet_picker_real_pets (142) fail, all on their "stock" check (ACE's own code, switch off, now gives the fixed result:
  the second field's range, "average" at the top of the light range, the picker follows the other pet) and by
  standing down: ACE fixed those bugs. farm_texts_late, farm_flood_rows and workshop_rebuild_handlers PASS on
  0.9.6.23 in every variant (switch off still shows ACE's bug; the new variant applies; stand-down; mutations).

Not affected: every other pin (MATCH), the tooltip scroll net (document-level, not tied to the palette's elements),
our item palette users in the base game's files (same plugin calls), PATCH 143 Elbezar (ACE still has `out_edge
"msg2"`; our runtime check of the data still applies), PATCH 25 menu music (gm_index order only; the add-on rule is
its own 1.1 item).

## On arrival (as for 0.9.6.22: docs\ace_0.9.6.22_audit.md, about 1.5 h then)
1. Extract the new smod's text files to `C:\Dev\ace_workshop_0.9.6.23` (read-only copy; never from the live folder by
   writing anything).
2. `tools\luarun\tests\ace_update_span_audit.lua` against 0.9.6.22c and 0.9.6.23: MATCH / MOVED / CHANGED per pin.
3. Diff every changed ACE file our fixes touch, starting with the rows above; ACE's manifest (overrides, mixintos, ui).
4. Per fix: remove (ACE fixed it), new line numbers (moved / layout only), or port again.
5. Offline tests against the new extract; then decide with the user whether a 1.0.x update ships before 1.1.
