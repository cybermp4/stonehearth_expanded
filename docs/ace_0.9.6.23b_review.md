# ACE 0.9.6.23b: which of our ACE fixes it makes unnecessary

The Workshop update of 2026-12-15 08:34 (version.json "0.9.6.23b"). Compared with 0.9.6.23, line ends ignored: 47 text
files changed, 10 new (the Old Khan arc's data). Extracts: `C:\Dev\ace_workshop_0.9.6.23b\stonehearth_ace` (scripts, data
and UI only) and `C:\Dev\ace_workshop_0.9.6.23\stonehearth_ace`. User 2026-12-15: "Remove any of the fixes that are now in
ace that are still in expanded". Done for 1.1.2, in `mods/stonehearth_expanded_ace` only.

**Verdict: 17 fixes removed, 9 adjusted, nothing of ours breaks on 0.9.6.23b.** A player who stays on an older ACE loses the
17 (the Workshop updates by itself, so that is rare); the other fixes still work back to 0.9.6.21b.

## Removed

| PATCH | Fix | What ACE does now |
|---|---|---|
| 5 | restock_cache_leak | `restock_director.lua`, `nearby_item_search.lua`: the extra-items search gets one lasting filter and the priority test on the side, so no new filter (with its native cache) is made per errand |
| 11 | restock_zombie_cleanup | a director that is thrown away ends its storage "fullness" listeners, so nothing keeps it in memory |
| 14 | restock_sync_search | a nearby search that ends while it is being made is no longer kept as the running one, so the director goes on |
| 15 | restock_uncover | a search that makes no errand takes the target's "covered" mark back |
| 16 | restock_full_backpack | `pickup_item_into_backpack_action.lua`: a full backpack no longer stops a restock errand from being planned |
| 17 | restock_shared_cache | the director's filter is named after the player and the director, not after the object, so a rebooted one uses the same caches |
| 37 | nearby_search_early_finish | a search that has ended starts no storage search and no timeout |
| 40 | storage_rating_free | `find_reachable_storage_containing_best_entity_type_action`: reserved items do not count |
| 42 | restock_wake_on_space | **not fixed: ACE decided to wait.** Its comment at the listener says so: items that found no space are tried again "in their own time", since more space may come free and allow a bigger errand. By the user's rule (a gameplay fix only where ACE meant the other behaviour) ours goes |
| 54 | wanderer_fallback_restore | `add_lone_wanderer.lua` works the fallback spot out when it is asked for, also after a load |
| 118 | fish_trap_setup_destroyed | the set-up stops when the trap has removed itself |
| 119 | harvest_crop_gone_ace | `ace_harvest_crop_adjacent.lua` checks the crop after the animation |
| 126 | workshop_amount_nan (UI) | `show_team_workshop.js`: an empty amount box sends nothing |
| 150 | building_demolish_exact_stacks | `ace_building_destruction_job.lua`: the last item is cut down to the rest, not a full stack |
| 151 | healer_clear_no_patient | `ace_find_healable_target_observer.lua`: "ignore the new target" now needs a new target, so no patient left ends the task |
| 206 | level_titles_event | `statistics_component.lua` `set_stat` tells its listeners, so a level-up counts for the total-level titles |
| 207 | consumable_ready_check | `use_equipped_consumable_action.lua`: item and need are checked again right before the use |

Gone before (1.1, ACE 0.9.6.23): 121, 135, 137, 141, 142, 152, 156, 157, 158.

## Adjusted

| PATCH | Fix | Why it stays, and what changed |
|---|---|---|
| 20 | restock_probe | diagnostic, off; new line numbers |
| 22 | restock_watchdog_quiet | ACE now asks for 3 game hours between the last success and the last time a hauler asked. A director whose work waits in an input bin, with empty main queues, is still rebooted: ours stays for that case, our first rule is gone |
| 46 | consumable_use_once | ACE still removes the potion only after the animation; our copy now carries ACE's new check |
| 98 | water_rain_evaporate | ACE still answers 0 ("all taken") in rain; it asks `stonehearth.weather:is_rain()` now |
| 111, 114 | kite probe, kite_path_grid_ace | new line numbers (ACE changed `start_thinking`) |
| 154 | auto_queue_off_counts | ACE resets the coin counts of a new order itself; saved orders from before stay wrong, ours puts them right at load |
| 193 | restock_extra_items_compact | ACE still leaves holes in the list of extra items. It sat in PATCH 5's copy; now a small wrapper around the search's answer |
| 208 | errand_valid_window | ACE's window is still 20 ms instead of 20 game seconds; new line numbers |

## Seen in ACE's new code, not ours to fix
- After a nearby search that ends while it is being made, ACE clears the target's covered mark even when an errand was made
  (`restock_director.lua` about 883-886), so a second errand can be planned for the same item. No effect was looked for in game.
- An uncovered target of a failed errand does not go on the failed list.

## Checks (2026-12-15, offline)
- `ace_update_span_audit.lua` over every pinned function of our mods: no pin misses ACE 0.9.6.23b. Three pinned ACE functions have a
  new body on the same lines (PATCH 43: renamed locals and the new idle test, ours wraps it; PATCH 98: above).
- `tools\luarun\run_tests.ps1` with ACE 0.9.6.23b (now its default): every test this changed passes on its own; full run 2026-12-15: 198 passed, 0 failed, 2 skipped (data missing); in game 10 minutes on the 200 save: 0 script errors.
- `ace_ui_fixes_test.html`: every UI fix applies and works with 0.9.6.23b (335 checks) and with 0.9.6.22c (which also covers 0.9.6.21b).
- In game: not yet.
