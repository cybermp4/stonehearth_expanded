# Our ACE fixes before 1.1: are they all still needed? (review 2026-12-11)

User 2026-12-11: "Before 1.1 is ready too we need to review the ace fixes we have and make sure they are all still
needed and aoc got updated again so we need to review that after." This is the first part; AOC 0.99.7 comes next
(roadmap G).

Scope: everything in `mods\stonehearth_expanded_ace` (the only place for ACE fixes): 124 server fixes
(`stonehearth_expanded_ace_server.lua`), 2 client fixes (PATCH 25 menu music, 27 combat music) and 38 UI fixes
(`ui\expanded_ace_ui.js`). ACE = Workshop 0.9.6.23 ("Frostfeast", live since 2026-12-08 09:11; still the current
smod today).

## How it was checked
1. **Does ACE still have the bug?** The arrival audit of 2026-12-10 (`docs\ace_0.9.6.23_review.md`): every pin of every
   fix against ACE 0.9.6.23 (span audit: 585 pins, all MATCH or explained), every UI print, and a diff of each changed
   ACE file our fixes touch. A fix whose pinned ACE code is unchanged still meets the same ACE code, so the bug it fixes
   is still there; where ACE changed the code, the audit read the new code.
2. **Does the fix really install in a real game?** Every fix writes "applied" or "NOT applied (why)" to stonehearth.log
   at load. Read from all 76 dev-copy game runs since 0.9.6.23 went live (12-08 to today, main with the user's mod
   set: ACE + the user's Workshop mods) and from 120 runs since 12-05 for the one surprise below.
3. **Does the fixed code run?** 77 fixes log "patched code is running" the first time their code runs. 38 of them did
   in those 76 runs (most runs are 5-15 minute benchmark sessions on the 100 / 200 saves).

## Result
Today's game log (run 20261211_111108, 0.9.6.23): **114 server fixes applied, 13 not applied**. Of the 114, 113 are
still needed; the other one (PATCH 157) runs next to ACE's own fix of the same bug. The 13: 4 whose bug ACE fixed,
PATCH 160 (needed, but its check fails in game: below) and 8 that are off by default on purpose. UI: 35 of the 38
install, 34 of them still needed. Both client fixes are needed and install.

So **9 fixes are not needed any more** (ACE 0.9.6.23 fixed their bugs itself), **one needed fix has not been
installing in the user's games since 12-05** (PATCH 160), and everything else is still needed.

### Fixed by ACE itself in 0.9.6.23 (not needed any more)
| Fix | What ACE did | In game today |
|---|---|---|
| PATCH 121 `jacko_raycast_require` | requires RaycastLib at the top of its Jacko script | stands down by itself |
| PATCH 152 `transform_one_roll` | rolls the extra transform items once (our body, line for line) | steps aside (ACE >= 0.9.6.23) |
| PATCH 156 `merchant_draw_repeat` | removes a drawn tier merchant from every lower tier | stands down by itself |
| PATCH 158 `sales_shelf_root_quality` | prices with the root form's quality | stands down by itself |
| PATCH 157 `pet_owner_real_pets` | the pet owner picker follows only pets | runs next to ACE's fix (harmless) |
| UI PATCH 135 `farm_size_refresh` | the field panel redraws for another field or size | stands down by itself |
| UI PATCH 137 `farm_light_edge` | light at the top of the best range shows "average" | stands down by itself |
| UI PATCH 142 `pet_picker_real_pets` | same as 157, in the picker | stands down by itself |
| UI PATCH 141 `preset_enter_valid` | Enter on a preset name needs a valid preset | runs next to ACE's fix (harmless) |

Nothing breaks with them in place. ACE has a single Workshop item and players get 0.9.6.23 automatically, so these only
help someone who kept an older ACE copy by hand. **Proposal: remove them in 1.1** (less code to check at every ACE
update; no change for players on 0.9.6.23).

### Needed, but not installing in the user's games: PATCH 160 `unequip_to_storage`
Gear that turned bad for a hearthling (out of season, another job's) goes into its backpack and then into storage
instead of onto the ground or being destroyed (AOC 0.99.1 V-454 bug, on by default since 12-05). ACE's
`consider_unequipping_action.lua` is the same file in 0.9.6.22c and 0.9.6.23, and no other mod in the user's
Workshop folder ships that file. Yet in game:
- 120 runs since 12-05: **applied in 1** (20261205_033626, the AOC 0.99.1 check run), "AOC is installed" in 20 (correct:
  it steps aside for AOC), and in **99** "ConsiderUnequipping is not ACE 0.9.6.21b-0.9.6.22c's": one of the four ACE
  methods it pins was not ACE's original when the check ran.
- The offline tests pass (they load ACE's file directly), so whatever wraps or replaces the method exists only in the
  real game. ~~The 12-05 runs that applied and that did not use the same mod set~~ (wrong: the one run that applied,
  20261205_033626, had Citizen Equipment Manager switched off in user_settings for that run; the 336 "mods hashed"
  are folders on disk, not the enabled mods).
- Change on this branch (log text only): the stand-down message now names each method that differs and the file and
  lines it comes from.
- **Cause (dev-copy verify run 2026-12-11 13:16, runs\_aoc0991\20261211_131555):** `run from
  @citizen_equipment/lib/patches.lua:139-150`. The Workshop mod **Citizen Equipment Manager** (3816688239, not ours,
  loaded in the user's games) wraps ACE's `ConsiderUnequipping.run`: before calling ACE's run it drops the queued
  pieces that are no longer worn or may no longer come off (its "Keep" button). It installs in ACE's
  `post_monkey_patching` scripts, before our fixes apply (`stonehearth_ace:server:required_loaded`), so PATCH 160 always
  finds the wrapper and steps aside, as designed. The night runner found the same on 12-05 (night_queue_20261205.md
  10 / 10b: with that mod off, PATCH 160 applied and stored a piece). **Not an anchor bug.** With the mod, the
  player's games keep ACE's behaviour (the piece goes on the ground, or is destroyed), with the mod's check before it.
- **Decided 2026-12-11 (user: "if its fixable then yes"): PATCH 160 works with that mod installed.** Three thin methods
  (start_thinking, _consider_unequipping, run) now go into ACE's class at our file load, before ACE's load scripts run
  (ACE's action file needs only `_radiant.om.Entity` and `radiant.class`, so loading it early is safe). Each calls ours once
  the usual late check has passed, else ACE's own. So the mod's wrapper wraps ours: its check first (pieces no longer
  worn or kept by its "Keep"), then ours puts the piece into the backpack. The late check accepts on `run` only ours or
  the mod's wrapper (by its file, `citizen_equipment/lib/patches.lua`); anything else, AOC (also when it turns up after
  file load), or a missing backpack_to_storage leaves ACE's methods running. Not at file load with the switch off, AOC
  in the mod list or ACE's file changed. Offline: `ace_other0991_behaviour_test` 60 / 0 on ACE 0.9.6.23 with 6 new cases
  (the mod's wrapper modelled, an unknown wrapper, no backpack_to_storage, AOC late, switch off); the mutations
  cemwrap / earlyimpl / earlystart fail as they must. **In-game check with the mod on: pending** (after the 12-11 play
  test; `tools\other0991_game_test.ps1` no longer accepts the stand-down).
- So 1.0 players never had this fix (unless they do not use that mod). Nothing else depends on it.

### Off by default on purpose (no change proposed, listed so the review is complete)
| Fix | Why it is off |
|---|---|
| PATCH 7 `skip_full_chunks` | gameplay change, opt-in |
| PATCH 8 `speed_scaled_waits` | parked 11-19: measured worse at 4x. **Proposal: remove** (dead code since 11-19) |
| PATCH 19 `heal_effect_stop` | visual change, opt-in |
| PATCH 20 `restock_probe` | diagnostic (logging only) |
| `combat_probe_kite`, `combat_probe_party_skip` | diagnostics (logging only) |
| `level_cap_repair` | changes save content, opt-in (user rule: save content never changed automatically) |
| PATCH 190 `mining_tostring_cut` | exact performance fix, off until its in-game verify run (1.0 plan item 26, 12-04). ~~the verify run was never done~~ Correction 12-11: verified 12-05 (night runner, 0 raised, 0 level changes), then timed with the rest of Lua round 2: not worth it, so it stays off (roadmap E.2) |

### Older ACE versions
25 pins accept more than one ACE version (e.g. 0.9.6.21b and 0.9.6.22c line numbers), and many texts name older
versions. They cost nothing at run time and keep the fixes working for a hand-kept older ACE. Not worth removing
one by one; they go with the fix the next time ACE changes that code.

### Which fixes run in real games (evidence for "still needed")
Ran in every one of the 76 runs (the patched code is hot): `restock_wake_on_space`, `party_destroy_patrol`,
`graze_needs_feed`, `food_quality_first`, `errand_valid_window`, `catalog_lazy_materials`, `canonical_path_cache`,
`calorie_hourly_ace`, `building_cost_cache`, `backpack_unload_wait`. In most runs (48-69 of 76): the storage, restock,
fabricate, builder material, cleric, miner and level title fixes. Rarely: `shop_alias_targets` 36, `host_only_settings`
11, `healing_item_lease_wake` 9, `shepherd_door_refresh` 5, `restock_extra_items_compact` 1.
The 37 other marked (and applied) fixes that never ran in these runs are rare paths, not dead ones: seasonal events (egg hunt, Frostfeast,
Elbezar), water, pets and pastures, gift letters, reembark, error paths (destroyed entities, missing mods), and
multiplayer. Their bugs are still in ACE's code (point 1); a 5-15 minute session on two saves simply does not reach
them.

## What is left
- AOC 0.99.7 review: DONE (docs\aoc_0997_review.md).
- PATCH 160: read in the 12-11 verify run: Citizen Equipment Manager wraps ACE's `run` (not an anchor bug, above);
  since 12-11 installed at file load so it works with that mod (above); in-game check pending.
- REMOVED 2026-12-11 (user: yes): the 9 ACE-fixed fixes (server PATCH 121, 152, 156, 157, 158; UI PATCH 135, 137,
  141, 142) and the parked PATCH 8 speed_scaled_waits, with their offline test cases and switch lines. The stock
  half of 158 (stonehearth_expanded_bugfix sales_shelf_root_quality, games without ACE) stays. PATCH 4 keeps ACE's
  2.5 s retry wait as a constant. Still open: PATCH 190's verify run (E).

## UI test page after the removal (2026-12-11 13:30, `ace_ui_fixes_test.html`, /ace/ = 0.9.6.23)
Every remaining UI fix passes. Two older failures, also on main:
- `trace_nested_cascade` variant "our baked trace.js": its print was 2673/9c7b6fdc; the 11-27 rename (shperf ->
  stonehearth_expanded in three comment lines of the baked trace.js) made it 2701/d96a2028, so since then the log said
  "NOT applied" for ACE 0.9.6.21b players. That variant installs nothing (the baked file has the fix), so only the log
  line was wrong. **Fixed:** print updated (the case and `classic_prints` pass).
- Open (test coverage only): ACE 0.9.6.21b's `stockpile.js` differs from 0.9.6.23's and no 21b case tests
  `stockpile_window_teardown` there (before 0.9.6.23 the two files' relevant parts matched). The fix stands down on a
  different print, so 21b players are safe; a 21b twin case would show whether it applies there.
