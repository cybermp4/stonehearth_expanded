# ACE 0.9.6.22 ("The Mercantile Update!", Steam 2026-11-26 15:01): what it does to our fixes

Offline audit, no game run (the slot is on hold). Old = `C:\Dev\ace_workshop_0.9.6.21b`, new = `C:\Dev\ace_workshop_0.9.6.22`
(the same layout, text files only, extracted from the coordinator's copy of the smod, SHA-256 6A390A9C...1EDC). Our code:
main 3b4156b.

## How it was checked
- **Lua guards:** `tools\luarun\tests\ace_update_span_audit.lua` checks every `same_span` pin in our 9 server / client mod
  files against both ACE versions. Function spans come from the compiled chunk (`string.dump`), as `debug.getinfo` reports
  them in game. "Layout only" = the same text without comments, whitespace and a trailing comma (ACE re-indented whole
  files). Full output: `docs\ace_0.9.6.22_span_audit.txt` (364 pins).
- **Functions ACE now replaces:** the functions each changed / added ACE Lua file defines, old against new, joined with
  our stock pins by class.
- **Diff review:** every changed function by hand (old / new body against our fix's code); the JSON our fixes read; ACE's
  manifest (overrides, mixintos, ui) and server init.
- **UI fixes:** the beta3-ui chat's audit (9f52dcb, merged 3b4156b); my file diff agrees (of the ACE UI files our fixes
  target, only `component_info.js` and `shop_bulletin_dialog.js` changed).
- **Hook:** its ACE references; ACE's shader / pipeline / material files.

## Result per fix
### Lost in ACE games with 0.9.6.22, bug still in ACE (work needed)
| fix | cause | effect today | work |
|---|---|---|---|
| UI trace leak fix (baked `radiant.smod` `trace.js`; Discord item 64) | ACE now overrides `radiant/js/radiant/trace.js` (manifest). Its copy = stock + re-registering new child traces, no cascading destroy, no late-update guard | our fix is gone in every ACE game: the nested-trace leak is back (measured before: listeners 4,349 -> 48,496 in 2 min, UI out of memory when ~50 hearthlings spawn) | ship our two parts on ACE's copy from `stonehearth_expanded_ace` (an override of the same path, as PATCH 77's shim does, or a run-time wrap of `RadiantTrace`); UI test + in-game check. ~1.5-2 h |
| `stonehearth_expanded_bugfix` heal_score_gone | ACE now monkey-patches `FindHealableTargetObserver:_calculate_target_cost_benefit` (`ace_find_healable_target_observer.lua:138`), so the stock pin fails | stands down in ACE games; ACE's version still does `heal_score - leash_penalty` with a nil score: the script error is back | ACE variant (pin ACE's function, keep the `_update_target_score` fix). ~30 min + test |
| `stonehearth_expanded_bugfix` healer_observer_cleanup | same function | stands down in ACE games; ACE 0.9.6.22 still has the `ipairs` typo in `_remove_all_entities_traces`: the trace / listener leak is back | ACE variant (ACE's function already handles a healer without a location). ~30 min + test |
| PATCH 27 combat_music_hold_ace (client; item 41) | ACE added a `_combat_started` check to `recommend_combat_music` (70-104 -> 70-108) | the 20 s hold stands down (ACE's check covers only the fight-resumed part) | re-anchor and keep ACE's check. ~45 min + test |

### Only new numbers needed (same code or layout only; the fix stands down today)
| PATCH | function(s) | new lines |
|---|---|---|
| 5 restock_cache_leak (items 1; 14 / 15 switch parts of it: items 2, 3) | `restock_director.lua` `_generate_next_errand` | 753-867 (+10) |
| 17 restock_shared_cache (item 5) | `_make_is_restockable_predicate` | 1227-1330 (+10) |
| 20 restock_probe (diagnostic) | `_on_errand_failed`, `_get_max_errands`, `_are_reachable` | +10 each |
| 83 universal_storage_transfer_typo (item 52) | `universal_storage.lua` `_transfer_all_queued_items`, `_transfer_queued_items` | 432-445, 447-460 (+1) |
| 70 jungle_day_repeat (item 62) | `ace_buff.lua` `on_repeat_add` | 266-311 (+2) |
| 13 spawn_missing_uri (item 25) | `ace_entities.lua` `spawn_items` | 467-516, layout only |
| 31 reembark_missing_mod (item 23) | `ace_game_creation_service.lua` two functions | 342-395, 397-541, layout only |
| 34 miner_near_ladder (item 19) | `ace_dig_adjacent_action.lua` `_move_to_next_available_block` | 101-158, layout only |
8 fixes, 12 pins. ~1.5 h, including pointing their offline tests at the 0.9.6.22 extract.

### ACE fixed it itself; ours stands down already (nothing to do)
PATCH 90 shepherd_promote_once, 92 damage_received_target, 93 feed_quality_key, UI 85 is_material_guard;
`stonehearth_expanded_bugfix` party_attack_hostile_only (ACE now monkey-patches `party_attack_target_entity` with the same hostile +
killable rule); UI 56's global-`self` half (beta3-ui: 0.9.6.22 variant keeps the trace-once half). The offline tests now
check this on the 0.9.6.22 extract: ACE's own code gives the fixed result, ours stands down.
- **90 / 92 / 93: the reason in the log (2026-11-27).** The night safety runs (runs\beta3_verify_20261127_0117) listed
  them as "NOT applied although on by default": their span checks stood them down with "is not the ACE 0.9.6.21b one",
  which reads like a lost fix. Checked again, line by line: ACE 0.9.6.22 ships exactly the upstream fixes ours copied.
  - 90: `ace_shepherd.lua` promote 24-28, the second promote commented out (b9e95902).
  - 92: `ace_combat_service.lua` `_calculate_damage` 103-200, the received modifiers read from the target and skipped
    for a target without attributes (dc228fc1).
  - 93: `ace_eat_feed_adjacent_action.lua` stop 7-28, the `stonehearth:animal_feed` key, and `item_quality_lib`
    required at line 1 (8cd8c554).

  Each now checks ACE's version first, as the double fixes do: "NOT applied (stands down: ACE 0.9.6.22 fixed it (ACE
  version 0.9.6.22))". The night report counts that as stood down. On 0.9.6.21b nothing changes. With ACE's version
  unreadable, the span check still stands them down (batch 5 test, mutations shepver / dmgver / feedver).
- **PATCH 100 egg_hunt_nil_spot: only partly fixed by ACE (found by the tests, after the audit above).** ACE's new
  `_create_egg` skips a try without a spot instead of raising, but the egg it made for that try is neither placed nor
  destroyed (one orphan entity per failed try), and with no spot ever found it keeps trying without a cap. Ours (destroy
  the egg, at most 60 tries) stood down on 0.9.6.22. **Done (coordinator: yes):** the same function now also applies on
  0.9.6.22 (pin 101-162 / 101-164). Without its [stonehearth_expanded] lines it differs from ACE 0.9.6.22's `_create_egg` only by
  0.9.6.22's `if adjusted_location then` around the spot checks, which ours has as the else branch; the rest of the file
  is the same in both versions. So on 0.9.6.22 ours = ACE's function plus the destroyed egg and the cap. batch 4 test:
  ACE 0.9.6.22 alone leaves one orphan per failed try (and loops without end when no spot is ever found), ours leaves
  none and gives up after 60; mutations eggdestroy / eggcap fail on both extracts.

### ACE fixed it itself, with the same effect as ours: ours stands down on 0.9.6.22 by ACE's version (the double fixes)
PATCH 45 drink_sated_at_max, 47 field_growth_refresh, 66 storage_owner_change, 91 healing_tracker_per_item, 94
pet_activate_not_iconic, 95 hunt_toggle. In each function ACE's fix of the same bug is the only change, and ours has the
same effect (copy or wrapper, each checked: 94 places with `force_iconic = false` as ACE now does, 47 refreshes the growth
factors a second time with the same values, shown by the test).
- **PATCH 101 tentacle_trap_require (correction):** ACE 0.9.6.22 fixed it outside the pinned function: line 1 now requires
  `stonehearth.lib.algorithms.weighted_set` by its full name. The pin (`start`) matches; its copy of `start` gives the same
  result. A double fix too.
- **Done (branch ace22-standdown, 2026-11-26; coordinator, user-approved): these 7 and 96 (below) stand down on ACE
  0.9.6.22.** One shared check in `stonehearth_expanded_ace_server.lua` (`ace_fixed_it_itself`, after the switch check of
  each of the 8 fixes): ACE's version from `stonehearth_ace/version.json` (read with `radiant.resources.load_json`, as ACE's
  own server script does), compared part by part (0.9.6.21b < 0.9.6.22 < 0.9.7). At 0.9.6.22 or later the fix logs
  `<name>: NOT applied (stands down: ACE 0.9.6.22 fixed it (ACE version 0.9.6.22))`; on 0.9.6.21b, or when the version
  cannot be read, ours applies as before (harmless next to ACE's fix). Switch 0 still says "off" on both versions.
  - Tests (batch 2: 45, 47 + the version compare; batch 3: 66; batch 4: 101; batch 5: 91, 94, 95, 96) serve the extract's
    real `version.json`. On 0.9.6.22: ours stands down by default and ACE's own code gives the fixed result; the cases of
    our own code (fixed result, ACE's require resolving, a changed ACE file) run there with the version unreadable, so
    they still test ours (e.g. batch 3's `owner`, batch 4's `wset` / `acealone`, batch 5's `iconic` / `huntnot` still
    fail on 0.9.6.22). On 0.9.6.21b: unchanged, plus "applied". Mutations `nostanddown` (fails on the 0.9.6.22 extract)
    and `alwaysstanddown` (fails on the 0.9.6.21b one) in all four.
  - `tools\ace22_load_check.ps1`: the 8 are expected to stand down (`$AceDouble`), each with the version reason.
  - In game: with the resume's load check.
- **PATCH 82 quest_storage_bulletin_gone (correction): still needed.** ACE's new check (`bulletin.add_i18n_data`) skips a
  plain data table, but reading that field of a destroyed (tracked) bulletin still raises "accessing destroyed controller",
  which ours avoids (the batch 4 test shows both).
- PATCH 96 egg_hunt_duration: ACE moved the duration in the data; ours reads the top level first, so it did nothing on
  0.9.6.22: it stands down there now with the 7 above.
- PATCH 97 faction_destroyed_combat: ACE's change is layout only; still applies and still needed.
- **PATCH 98 water_rain_evaporate (decided 2026-11-26: ours on 0.9.6.22 too).** ACE now returns 0 in rain (upstream
  4870a491). 0 means "all taken", so in rain a sponge gets its full rate from a puddle that loses nothing (our 11-23
  finding). User rule: "if ACE is correct then do ACE's way". It is not here:
  - the commit is titled "fix to water evaporation nil error";
  - the value means "volume NOT taken" (the dry branch returns `amount`, `_remove_from_wetting_layer` returns what it
    left);
  - ACE makes rain a water source only on purpose elsewhere (rainfall-based sponges fill at output rate x humidity in
    rain, unsheltered).
  So a 0 in rain is answered "nothing taken" on 0.9.6.22 as well (0.9.6.21b as in beta 2). Outside rain a 0 is ACE's
  real "all taken" and passes. Reported: `docs\ace_discord_0.9.6.22` item 65.

### Data
- PATCH 25 event_menu_music: ACE's `gm_index` moved Firstbloom to "inactive" (and adds an inactive `living_world`). The
  title screen no longer picks Firstbloom from ACE's own list; the Candledark add-on still switches Candledark on. Not a
  break.

### Unaffected
- 58 fixes whose ACE pins all match (117 pins), 212 stock pins: ACE overrides no new Lua file. The one new monkey patch
  (`periodic_attribute_modification`) touches nothing we pin. `stonehearth_expanded_bugfix` ACE pins: speed_cap (2) and
  raid_count_after_load match.
- PATCH 77 shim: ACE's `catalog_service.lua` is unchanged, both pins match, and ACE's override of that path is unchanged.
- UI: 16 of 18 apply unchanged (beta3-ui).
- Hook: its ACE references are dev probes by function name (`lua_native` ln_probe, off) and comments. All 90 ACE
  shader / pipeline / material entries are dated before 0.9.6.21b's smod (the one match after it is an item's JSON), so the
  shader patches see the same files.
- The 9 table-driven pins checked by hand: stock files, or ACE's `ace_buffs_component.lua` (unchanged), or another mod's
  file (PATCH 39's Hunter mod pin).

## Discord report (64 items): none taken in 0.9.6.22
The release carries ACE's upstream commits up to about Nov 19, which we had already ported (the "ACE fixed it" rows
above). Items 41 and 42 named their already-fixed halves (dc228fc1, efb2bb7b); the halves we reported are not in it. Item 64
(`trace.js`) was not taken, and ACE shipped efb2bb7b's override without it (first row above). Items whose fixes now need
re-anchoring: 1, 2, 3, 5, 19, 23, 25, 41, 52, 62. Every other item's ACE code is unchanged.

## File diff 0.9.6.21b -> 0.9.6.22
- Text files: 576 changed, 704 added, 2 removed (json 488 / 697 / 1).
- Code:
  - Lua: 75 changed, 3 added (bee skep component, periodic attribute monkey patch, living world setup script), 1 removed
    (critter colony component).
  - JS: 4 changed (shop bulletin dialog, component info, team workshop, town), 2 added (`radiant/js/radiant/trace.js`,
    debug campaign browser).
  - Also 1 html and 8 less changed, 2 less added.
- Most changes are in entities / data (trees 168, construction 53, gm 29, monsters 27 ...); `data/rigs` adds 435.
- Non-text: 409 of 13,086 entries are dated after 2026-04-02 (models 160, sounds 134, images 115). That is an upper bound:
  the old smod was not kept, and dates over-count (text: 1,429 dated vs 1,280 that differ).
- Manifest:
  - overrides add rig / entity JSON and `radiant/js/radiant/trace.js`;
  - ui adds 2 less files;
  - `stonehearth_ace_server.lua` adds the periodic attribute monkey patch.

## Estimate
- The four regressions: ~3.5-4 h.
- The 8 re-anchors: ~1.5 h.
- Optional stand-down of the 7 doubles: ~45 min. (Done with 96 as well: branch ace22-standdown, above.)
- PATCH 98: decided (ours on 0.9.6.22 too, done on branch ace0922).
- Then the Lua regression on the 0.9.6.22 extract (the offline tests' ACE paths point at 0.9.6.21b today) and one
  in-game load check on 0.9.6.22 (~15 min of slot).
- About 6-7 h in one chat, or ~3 h split between two.
- Players already have 0.9.6.22, so in their games today the four regressions and the 8 re-anchor fixes are off. Nothing
  found that breaks a game: no fix lands on a changed body in a way that conflicts.

## Done offline (branch ace0922 from main 86399f8, 2026-11-26; user: beta 3 adapts to 0.9.6.22)
Every fix below works on both versions: a player on 0.9.6.21b keeps beta 2's behaviour, one on 0.9.6.22 gets the fix too.
- **Two-version pins.** `same_span` in `stonehearth_expanded_ace` (server and client) takes further line pairs:
  `same_span(fn, file, a, b, c, d)` = lines a-b (0.9.6.21b) or c-d (0.9.6.22). A function's own lines decide, so a pin
  can only match the version it was checked against. Stand-down messages name both ("not the ACE 0.9.6.21b one or the
  0.9.6.22 one (...)").
- **The 8 re-anchors:** PATCH 5 (with 14 / 15), 17, 20, 83, 70, 13, 31, 34: each pin lists its 0.9.6.22 lines (the table
  above). ACE's other changes in those files are outside the pinned functions (checked: a dig loot change, a buff
  reorder, one storage cleanup line, new spawn handling after `spawn_items`, the restock `_transfer_reconsider...` fix).
- **PATCH 27 combat_music_hold_ace:** 70-104 or 70-108; our fade timer also checks `_combat_started` now (ACE 0.9.6.22's
  own line; on 0.9.6.21b it changes nothing: `_combat_started` turns true only where our timer counter is bumped too).
- **`stonehearth_expanded_bugfix` heal_score_gone:** applies with stock's `_calculate_target_cost_benefit` (558-613) or ACE 0.9.6.22's
  (`ace_find_healable_target_observer.lua:138-194`), which still raises on a missing score.
- **`stonehearth_expanded_bugfix` healer_observer_cleanup:** the same two functions accepted; with ACE's (variant 'ace') only the
  trace / listener parts apply, ACE's scoring function is left as it is (it handles a healer without a location).
- **Tests on both extracts** (`ACE=<extract> bash aoc_fixes_regress.sh`; the script's default stays 0.9.6.21b):
  - heal_score_gone_test: new case D, ACE 0.9.6.22's scoring function mixed in (ACE still raises, ours applies, same
    state wherever ACE works; a moved ACE function -> not applied). Main 86399f8's bugfix fails D.
  - healer_observer_cleanup_test: the 'ace' variant on 0.9.6.22 (ACE's function untouched, a moved one -> not applied).
  - Where ACE 0.9.6.22 fixed a bug itself, the tests now check ACE's own result there and ours: stands down (90, 92, 93)
    or the same result (45, 47 with its second refresh, 66, 91, 94, 95, 96, 101, 82's data case; since ace22-standdown
    the double fixes stand down there by ACE's version, see above); PATCH 100 applies on
    both (ACE alone leaves the orphan eggs). PATCH 98: ACE's 0
    in rain is answered "nothing taken" (mutation rain22 fails on the 0.9.6.22 extract only).
  - Test environments got ACE 0.9.6.22's new file-level requires (`_radiant.math` rng, population faction,
    game-master lib, item-quality lib). batch 4's "changed ACE file" now shifts 7 lines (1 line is PATCH 83's
    0.9.6.22 position).
- **Span audit after the change** (`ace_update_span_audit.lua`, which now reads two-version pins): MATCH 130, BOTH-VERSIONS 1
  (PATCH 27), CHANGED 4 (ACE-fixed: 90, 92, 93, 100), SAME-SPAN-NEW-BODY 9 (the double fixes and 98), stock 211, by hand 9.
- **Not done here:** the trace.js loss (CEF chat: PATCH 105); the double-fix stand-downs (done later on branch ace22-standdown, above). PATCH 100's 0.9.6.22 variant: done afterwards (above;
  reported: `docs\ace_discord_0.9.6.22` items 66, 67 with PATCH 82).

## In game on ACE 0.9.6.22 (main ac79dfb = 25e1437's game code, 2026-11-26 18:10-18:22): all checks PASS
`tools\ace22_load_check.ps1` (made from `beta3_other_load_test.ps1`), output `runs\_ace22_load\20261126_181002`, run
`runs\20261126_181017`.
- Setup: main's `stonehearth_expanded_ace` mirrored, smods rebaked (`-Restore`, `-Build -Apply`, `-Check` passed), one
  bench_run on a copy of the 200 save at 4x, 10 minutes, `-Playtest -SegmentHeap` + every `features.player.ini` key,
  `discord=0`. ACE 0.9.6.22 (453085835 bytes, 15:01:11) before and after.
- **Applied:**
  - server `stonehearth_expanded_ace`: the re-anchored 5, 14, 15, 17, 83, 70, 13, 31, 34; 98, 100, 104; the AOC 0.97.9
    batch that still applies (party_destroy_patrol, crafter_info_no_population, quest_storage_bulletin_gone,
    craft_order_self_list, healing_tracker_per_item, pet_activate_not_iconic, hunt_toggle, egg_hunt_duration,
    faction_destroyed_combat, drop_off_delivery_gone, tentacle_trap_require); the PATCH 77 shim
    (catalog_lazy_materials);
  - server `stonehearth_expanded_bugfix`: daily_report_bulletin_pair, heal_score_gone, healer_observer_cleanup and the other 4 of the
    batch;
  - client: presence_beacon_wait, combat_music_hold_ace (PATCH 27);
  - UI: appeal_missing_items, promotion_tree_no_date, task_manager_chart_paragraphs, save_view_unbind,
    settlement_biome_trace, cost_list_hidden, component_panel_traces (variant 0.9.6.22), task_manager_details_clear,
    trace_nested_cascade (PATCH 105, variant "0.9.6.22 (its own trace.js)": 41,543 child traces ended with their parent
    in the 10 minutes).
- **Stood down as they should (ACE 0.9.6.22 fixed them itself):** shepherd_promote_once (90), damage_received_target
  (92), feed_quality_key (93), `stonehearth_expanded_bugfix` party_attack_hostile_only, UI is_material_guard (85).
- **Off by default:** restock_probe (PATCH 20, a diagnostic).
- 0 script errors since the save's load, 0 JS error lines, 0 hook REFUSED / FAILED. Not seen in 10 minutes: the
  patched code of the daily report and presence beacon fixes running (no report finished, no player joined).

## Removed 2026-12-06 (user: 'No you can remove them')
Branch `remove-dead-ace-fixes` (from main 0c54e379). These fixes only stood down on ACE 0.9.6.22 / 22c ("ACE 0.9.6.22
fixed it"): ACE 0.9.6.22 and later fix the same bugs itself, so they are gone from the code. Players still on ACE
0.9.6.21b or older lose them (accepted).
- Server (`stonehearth_expanded_ace_server.lua`): PATCH 45 drink_sated_at_max, 47 field_growth_refresh, 66
  storage_owner_change, 90 shepherd_promote_once, 91 healing_tracker_per_item, 92 damage_received_target, 93
  feed_quality_key, 94 pet_activate_not_iconic, 95 hunt_toggle, 96 egg_hunt_duration, 101 tentacle_trap_require, the
  shared stand-down helper `ace_fixed_it_itself`, and the locals only they used (FIELD_ACE_FILE, US_SERVICE_ACE_FILE);
  their header entries and ORDER / APPLY registrations.
- UI (`ui/expanded_ace_ui.js`): PATCH 85 is_material_guard (ACE's half), and PATCH 56 component_panel_traces' 0.9.6.21b
  variant (both halves, with its own `_destroyTraces`); the 0.9.6.22 variant stays.
- Their offline test parts and mutations (`ace_batch2` / `3` / `4` / `5` tests, `ace_ui_fixes_test.html`) and the
  expectations in the game-test tools (`ace22_load_check`, `ace22_ui_game_test`, `other0979_game_test`,
  `other_fixes_game_test`, `beta3_other_load_test`, `playtest`).
- Kept: `ace_version` / `compare_versions` (PATCH 207's version check), PATCH 100 egg_hunt_nil_spot, the stock
  `object.js` is_material_guard and its switch, `stonehearth_expanded_bugfix` party_attack_hostile_only.
