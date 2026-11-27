# Fix plan: new bugs from the developers' comments (#4-#8, #11)

Source: `docs\dev_comment_bugs.md` (27 findings, ranked). User, 2026-11-21: "Yes, plan fixes" for #4-#8 and #11, plan
first, no fix work before the user has seen it.

Rules for every fix:
- base-game files go in `mods\stonehearth_expanded_bugfix` (baked into stonehearth.smod once tested); ACE files only in
  `mods\stonehearth_expanded_ace`;
- each fix has its own switch, off by default until play-tested;
- line-span guards on the stock / ACE function; no AOC code;
- an offline luarun test on the real stock (and ACE) file, both Lua DLLs, plus a mutation that fails it;
- the coordinator merges, rebakes and gives the game slot.

## Who does what, in order

| # | Bug | Chat | Where the fix goes | Switch (off by default) | Gameplay change? | Size |
|---|---|---|---|---|---|---|
| 8 | Healer observer `for id in ipairs` typo: every ally listener leaks when a cleric dies or changes job; leftover observers throw at :600 | AI chat (ai-perf) | stonehearth_expanded_bugfix (stock `find_healable_target_observer.lua`; ACE does not patch these functions) | `healer_observer_cleanup` | No (exact: listeners removed, early return without a location) | S |
| 6 | Jungle Day (Cheer) divides crop growth time by 3 again on every load (3x, 9x, 27x) | animal-despawn chat (knows buff restore) | stonehearth_expanded_bugfix (stock `jungle_day_buff.lua`) | `jungle_day_restore` | Yes, small: crops no longer speed up on reload | S |
| 5 | A gift letter that expires unopened never fires its next quest step; ACE's fix is lost after a load | animal-despawn chat (game-master encounters) | two parts: stonehearth_expanded_ace (re-create ACE's listener on load) + stonehearth_expanded_bugfix (stock: the expiry calls the encounter) | `gift_letter_expiry` (one key read by both parts) | Yes: the follow-up quest step happens (e.g. the Amberstone reputation point, the bird departs) | S |
| 4 | Soldier "Move" onto a downed hearthling never rescues (client `has_buff` is always false) | AI chat | client side: needs a client entry point for stock fixes (a baked client script, or a switch-reading patch of `radiant/modules/client_entities.lua` in radiant.smod); the chat proposes which | `client_has_buff` | Yes: click-to-rescue works again; other client `has_buff` callers become correct too | S |
| 7 | Departing raiders that can't reach their exit never leave and keep path-searching | AI chat | stonehearth_expanded_bugfix (stock `raid_timeout_observer.lua` / `depart_visible_area_action.lua`; ACE's copy only adds a status text) | `raider_give_up` | Yes: after the stock `give_up_after` (1 day) a stuck raider plays the departure effect and is removed. It removes NPCs the base game meant to leave; it never touches the player's own entities | S |
| 11 | Building plan steps run in one tick: freeze when a big building starts | building-templates chat | **measured 2026-11-21** (`building_templates.md` "#11" Results): the worst freeze is a big chunk stage (240 ms for 92 + 90), and the cost grows with the square of the scaffolding count. M1 is **built** (coordinator GO 2026-11-21): a fix in stonehearth_expanded_buildfix that batches one stage's wall-shaped scaffolding updates. It is meant to be exact; the offline test compares stock and batched on 40 generated houses and a 92 + 90-size stage, both Lua DLLs, with mutations. **Re-timed in game 2026-11-21** (`-ChunkBatch`): the 92 + 90 stage went from 240 to 116 ms, and the state was checked equal to stock after all 20 starts. M (N per tick) is parked: no hot spot is left, and it would change behaviour. The dependency pass rewrite (L, 114 ms for 684 pieces) waits (a stock-file fix: the Workshop ACE 0.9.6.21b doesn't patch `compute_dependencies`) | `mods.stonehearth_expanded_buildfix.chunk_batch` (off by default) | Yes: a big stage starts without the freeze, and scaffolding and chunk order are unchanged | S-M (M1) / M / L |

Order: 8 (exact, no decision) -> 6 -> 5 -> 4 -> 7 -> 11 (measure). The AI chat and the animal-despawn chat can work
in parallel: their files don't overlap. Each fix gets a play-test row in `docs\playtest.md` when it is merged.

## Game slots needed
- None for building and the offline tests.
- One short in-game check per fix, batched where they can share a save:
  - 8: a cleric demoted mid-fight;
  - 4: a downed hearthling plus Move;
  - 7: a raider walled in;
  - 6: needs Cheer + Jungle Day; a console or debug-tools setup may be needed;
  - 5: a gift letter left to expire, a save / load in between.
- 11: measured 2026-11-21. The finish/delete lead (`building_templates.md`) needs one more slot, booked.

## Overlaps with the AOC fix batches
- #8 touches `find_healable_target_observer.lua`, the same file as aoc-fixes batch 1a's `heal_score_gone` (V-940,
  the :595 nil score race). The AI chat builds #8 on top of that guard once it is merged (different functions; both
  span-guarded), so the two compose.
- #10 (water merge assert) is aoc-fixes batch 1a's `water_merge_level` (G7; stonehearth_expanded_ace PATCH 69 since 2026-11-22); #3 (base commands) is close to H4 but
  not the same: batch 1a's H4 V-950 is "campaign added after the save".

## Not in this plan (from the same doc)
#3 (AOC H4) and #17 (AOC C16) are in `aoc_fix_plan.md`. #12-#27 and the suggested order's other steps wait for a
later round.
