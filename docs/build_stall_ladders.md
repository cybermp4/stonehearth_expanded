# Builds paused by one block, ladders not taken down (plan items 31 + 32)

User report 2026-12-04, seen on **Beta 4** (built from main d37b9c8, shipped as pkg_d37b9c8f97):

- item 31: a building stops near the end; one block is never dug out or never placed;
- item 32: some build ladders stay after they are no longer needed.

Offline analysis 2026-12-05 on branch `build-stall-ladders` (from main 0b72c43). Nothing was run in the game.
Stock line numbers are Stonehearth 1.1.0.949; ACE is Workshop 0.9.6.22c (the same code in 0.9.6.22b unless noted).

## What the user ran, and what changed since

- `git log d37b9c8..main -- mods/stonehearth_expanded_buildfix`: **no commits**. Every buildfix fix below is the same
  on Beta 4 and on main.
- `mods/stonehearth_expanded_bugfix` + `mods/stonehearth_expanded_ace`: 34 commits since Beta 4. None touches chunks,
  plan stages, ladders or building mining zones. Two are near the builders:
  - cf9a2ee (item 19, default on): `wrong_material_backpack` puts a builder's wrong material into its backpack instead
    of dropping it, and `idle_drop_grace`. New since Beta 4, so **not** a cause of the Beta 4 report; it changes what a
    builder carries between fabricate runs, so watch builds in the next play test.
  - ACE PATCH 190 `mining_tostring_cut` (exact, off by default): log text only.
- The user's log copy (C:\Dev\user_log_copy\stonehearth_20261204_mp.log) shows the Beta 4 build fixes applied
  (permit_reap, trapped_ladder, builder_cap, chunk_batch, path_restart_scaled, unveil_*, bugfix ladder_worker_unplaced,
  permit_earliest_expiry, ACE PATCH 34 miner_near_ladder). It ends at 22:17:50, one second after a building plan
  started (chunk_batch "patched code is running" at 22:17:49), so it does **not** cover a stall. It has one rescue
  ladder: requested at 22:13:14 (line 12358), released at 22:14:05 "left the spot" (line 12375). The request line
  did not say where the ladder's base is; it does now (see below).

## The ACE "INVALID monkey-patching" line

`***INVALID*** monkey-patching sources 'ace_build_ladder_adjacent_action'`: ACE lists the patch in its monkey-patch
table (stonehearth_ace_server.lua:31) and its loader (`monkey_patching`, from 279) logs INVALID when the patch file or the target
module is nil. ACE ships **no** `monkey_patches/ace_build_ladder_adjacent_action.lua` in any version we have
(0.9.6.21b, .22, .22b, .22c). The same holds for ace_scaffolding, ace_new_mining_node, ace_scaffolding_region,
ace_room_data and ace_height_map_renderer. So the stock action runs, as in every game. What the patch would have done
can only be guessed from its one ACE call site: ACE's dig loop (ace_dig_adjacent_action.lua:101-158) runs
`stonehearth:build_ladder_adjacent` for the zone's closest unfinished ladder **from wherever the miner stands**, and
stock BuildLadderAdjacent:run aborts unless the worker stands at the ladder's base or top
(build_ladder_adjacent_action.lua:44-57). A missing patch that dropped that check is the likely intent. Our ACE PATCH
34 `miner_near_ladder` (on since Beta 3) already handles that call site: the ladder is built from there only when the
miner stands at it, else the miner walks on. **Not a cause of either bug; nothing to do.**

## Does a released trapped_ladder rescue really come down?

Yes, if its base can be reached. `release_ladder_request` (buildfix, 478-502) destroys the stock request handle
(after undoing our own user extension); the stock ladder builder then switches to teardown (ladder_builder.lua:300-333)
and posts a `teardown_ladder` task in its category, here `common` (the common_tasks haul group). The teardown
destination is the **base only**: the top is offered only when a player asked for the removal
(`allow_top_destination = user_requested_removal ~= ''`, ladder_builder.lua:319-325; regions 443-468). We keep
`user_requested_removal` empty on purpose (no "removed by a player" marker). Play test 1 (docs\builders_idle.md):
51 requests, all released, about 25 common ladders torn down. A rescue whose base nobody can reach stays: see L1 / L2.

## Item 32: ladders not taken down - candidates

| # | Cause | Code | Whose | Beta 4 / main | Likely |
|---|---|---|---|---|---|
| L0 | The ladders belong to a building that never finished (item 31). A building's reachability ladders are destroyed only at its unveil (building.lua:950-973, `_unveil_done`), its scaffolding ladders only with its scaffolding (scaffolding.lua:93-97). A stalled plan keeps them all. | stock | stock | open on both | **high** (the user saw both bugs; one stalled building explains both) |
| L1 | A rescue ladder stands on building scaffolding. The rescue request has no `ignore_scaffolding` (buildfix pick_ladder / request, main 696-711 and 815-820), so stock `get_ladder_base` stops on top of `stonehearth:build2:entities:scaffolding` (build_util.lua:1411-1432, 1453). When the plan takes the scaffolding down the ladder's foot hangs in the air; teardown is from the base only (above), nobody can reach it, the ladder stays. Stock's own scaffolding and reachability ladders use `ignore_scaffolding` (scaffolding.lua:282, reachability_node.lua:46). AOC's V-906 note says its rescue ladder is requested "the way building ladders are" (README.md:398). | ours | open on both (buildfix unchanged) | **high** for rescue ladders |
| L2 | A released rescue whose base is reachable only through the ladder (a lower roof or floor with no other way up): base-only teardown, never reached. | ours (design) + stock rule | open on both | medium |
| L3 | ACE mining-zone ladders: with ACE's gameplay setting `auto_remove_mining_zone_ladders` off they stay with a Remove command, by design (ace_mining_zone_component.lua:26-45). With it on they get the stock player-removal path (top or base). | ACE | same | low (by design) |
| L4 | Teardown of a `common` ladder is a low-priority haul task (common_tasks, 0.16); in a busy town it waits a long time. | stock | same | low (slow, not never) |
| L5 | `_unveil_done` destroys reachability ladder builders directly (`req:get_builder():destroy()`, building.lua:956-967), not through the ladder manager, so the manager keeps a dead builder at that base; a later request there finds it (ladder nil). | stock | same | low (an error, not a standing ladder) |

Fix proposals:

- **L1: built, `rescue_ladder_ground`** (buildfix, GAMEPLAY, **off**): the rescue's base is looked for through building
  scaffolding (`ignore_scaffolding`, the same option goes into the request, so the ladder manager keys the builder at
  that base); if that base is not standable the old base is used, so no rescue is lost; without scaffolding the ladder
  is the same as before. Behaviour change (the ladder can be longer), so it needs the user's play test before it goes on.
- L2 (not built): release a rescue that is its ladder's own user extension through the stock player-removal path
  (`remove_user_extension`, ladder_builder.lua:225-252), which also offers the top. Changes the look (stock teardown
  marker on the ladder). Only worth it if the probe shows released `common` ladders with a reachable top and an
  unreachable base.
- L0: fixed by fixing item 31.

## Item 31: building stops with one block left - candidates

| # | Cause | Code | Whose | Beta 4 / main | Likely |
|---|---|---|---|---|---|
| B1 | **Band lock.** A piece (chunk) is built only inside a band of `build_height` layers (chunk.lua:127-130); the band moves up ONE band per update of the piece's structure, and only when it holds no block left (`_update_allowed_mask`, 203-215, called only from `_on_structure_updated`, 609). Worker cap (552-556) and work spots (731-733) come from the blocks inside the band. If the next band is empty too (a window / door hole taller than the band inside the piece; blocks above start two bands up) or the blocks left are below the band (a block built and removed again), the piece ends with 0 workers allowed and no work spot. Nobody builds, the structure gets no update, the band never moves: the building waits for good unless another piece of the same structure still sends updates. Matches "near the end, one block, never placed". | stock | open on both | **medium-high** |
| B2 | The last block's work spot is unreachable (only from inside a finished part, blocked by the clip mask / another structure / placed items). Adjacency: chunk.lua:716-784. | stock | open | medium |
| B3 | Mining stage: the zone's last block is kept out of every miner's choice. ACE `get_block_to_mine` (ace_mining_service.lua:113-182) uses `reachable - reserved` (135): a reservation left behind by an aborted dig, or a block only mineable from a spot directly above it (assert 160), or one needing a zone ladder nobody builds (ACE dig loop + our PATCH 34). | ACE + stock (+ ours PATCH 34) | open | medium (the "never dug out" half) |
| B4 | ACE material banking: the fabricate chain waits for banked material (wait_for_building_material_banked.lua); the banked event fires only on a <=0 to >0 change and `spend_banked_resource` can go negative (ace_building.lua 96-370). A failsafe retries every 2.5-5 s. | ACE | open | low-medium |
| B5 | Permits: the last block allows ceil(1/4) = 1 builder (builder_cap); a stale permit could hold it. Stock reaps released permits after 0.75 s (chunk_permits.lua:75-83); our permit_reap keeps a per-builder timer; bugfix permit_earliest_expiry frees at the first expiry. | stock + ours | unchanged since Beta 4 | low (offline tests pass; the log shows them running) |
| B6 | chunk_batch defers wall-shaped scaffolding updates during `NewChunkNode:start` and flushes them once; a dropped flush would leave scaffolding unbuilt. Argued exact, chunk_batch_test ALL OK. | ours | unchanged since Beta 4 | low |
| B7 | A plan paused by the player, or a stage whose pieces are all done but did not advance (plan.lua:92-114, new_chunk_node.lua:164-190 fire `node_complete` async). | stock | open | low |

Fix proposals:

- **B1: built, `band_catch_up`** (buildfix, GAMEPLAY, **ON by default since 2026-12-06**, user: "Yes, turn it on" after a
  Workshop player's report of buildings stuck on an undug bottom floor; off: `band_catch_up = false`): when the band
  stock moves to holds no block left either, the band starts at the lowest block left. When it does hold one (every
  build that does not stall), the band is stock's, checked on 20000 random pieces against the real stock function. In
  game so far only the night test item 8 load (2026-12-05, before the chunk_batch stacking fix); the user's RC5 test is
  its play test.
- B2-B7: no exact fix without knowing which one it is; the probe below tells them apart.
- **B3 and stale dig zones: fallback `dig_unstick`** (buildfix, **ON by default since 2026-12-06**, user: "Yes, build it";
  off: `dig_unstick = false`). A player and the user saw foundations stay undug until a load. A load clears all dig
  claims and works out a zone's diggable blocks and standing spots again; dig_unstick does that for one zone that is
  enabled, has blocks left and has not changed for 3 checks of 60 s game time, but frees only stale claims (older than
  2 game minutes, or made by nothing it tracked), then again after 6 / 12 / 30 checks. Each refresh logs claims freed and
  diggable blocks / standing spots before and after: the log shows whether claims (B3) or the piecewise updates were
  behind it. The engine does call stop for a digger that dies mid-dig (checked in the decompile), so that is not the
  leak. Details: plan item 31 (docs/release_1.1_plan.md).

## The probe: `build_stall_probe` (logging only, off)

Every 60 s of game time (stops while paused) it reads, and changes nothing:

- a building whose running, not paused plan stage shows the same remaining work for 5 checks: one report (again every
  30 checks): per piece (smallest first, at most 8) blocks left, blocks inside the allowed band, the band, the wait /
  pause flags, permits held / allowed / released, destination / reserved / adjacent sizes, materials wanted, up to 4
  boxes in world coordinates; per mining zone the same sizes, its ladders and boxes;
- a ladder in teardown, or in build below its height, unchanged for 5 checks: once per height, with base, category,
  requests, user extension, who asked for removal, base standable or not, and what is under the base (blocked or not,
  the entities there, e.g. `stonehearth:build2:entities:scaffolding`);
- one census line every 30 checks.

How to read a report: "1 left ..., 0 in the allowed band, permits 0 of 0, ... adjacent 0" = B1. Blocks in the band,
permits allowed, adjacent > 0 but nobody comes = B2 or B4 (look at "needs"). A mining zone with "reserved" covering
the block = B3. A teardown ladder with "base standable false; under the base: not blocked, no entities" = L1 / L2;
category `building` while its building is in a stall report = L0. The rescue request line now names the base.

## Tests (offline, luarun on a DLL copy, below-normal priority)

- `trapped_ladder_test`: new section 12 (rescue_ladder_ground: off = base on the scaffolding, in the air once it is
  gone; on = base on the ground; fallback; no scaffolding = same ladder). Mutations ground_default_on,
  no_ground_request, no_ground_fallback fail; rt, always_user still fail.
- `band_catch_up_test` (new): stock chunk.lua; off = stock function; 20000 random pieces (14322 as stock, 5678 caught
  up); the window-hole and block-below stalls: stock 1 block left, fix finishes; no gap = same bands; moved function
  = not applied. Mutations default_on, no_catch, catch_always, catch_to_top fail.
- `build_stall_probe_test` (new): off by default; game-state clock; chunk / mining reports with the numbers; no
  report while progressing or paused; ladders once per height; census; a throwing building logged once; every
  stand-in read-only (a write would fail). Mutations default_on, rt, no_reset, ladder_every_check, no_repeat fail.
- Full offline suite (run_tests.ps1, our Lua DLL copy, ACE 0.9.6.22c): 130 passed, 0 failed, 2 skipped (optional inputs
  missing: material_memory_test, names_client_test).

## In-game check (needs the user; not run)

On main + this branch, dev copy, user_settings.json `mods.stonehearth_expanded_buildfix`:
`"build_stall_probe": true` first (logging only, safe to ship on). Then the two fixes for the play test:
`"band_catch_up": true`, `"rescue_ladder_ground": true`. Grep the log for `build_stall_probe:`, `band_catch_up:` and
`trapped_ladder:`. A stalled building in a save would show at once in the probe report; that save is the best test.

## band_catch_up switched chunk_batch off (fixed 2026-12-05, branch `band-chunk-stack`)

Night test item 8 (runs\_night2\item8_build_stall_20261205_034924, band_catch_up on): `chunk_batch: NOT applied (Chunk
is not the stock one (chunk.lua spans differ))`. band_catch_up applies first (ORDER) and replaces
`Chunk:_update_allowed_mask`; chunk_batch's span guard wanted stock's function there, so turning band_catch_up on
silently dropped the default-on chunk_batch. Same pattern as the 2026-12-04 issue_move_event fix: band_catch_up records
stock's function and its own on the class (`Chunk._stonehearth_expanded_update_allowed_mask = { stock = fn, ours =
{ [fn] = 'band_catch_up' } }`); chunk_batch checks the recorded stock function's span and accepts in the slot only
stock's or a recorded one of ours (anything else, or a record that is not ours: it stands down, as before). Applied the
other way round (chunk_batch first) both already worked: chunk_batch leaves the function alone. Exact with
band_catch_up underneath: chunk_batch batches only scaffolding chunks, which are unrestricted (both versions return at
once), and building chunks' updates are not batched.

Tests: `band_catch_up_test` E (the record; a record not ours = not applied; mutations no_record, record_slot_as_stock
fail); `chunk_batch_test` I (both on, both orders: both applied, band_catch_up's function in the slot; a tall-piece case
where stock's band waits one band up and band_catch_up's catches up 3 times, and 20 random cases (no catch-up there:
their pieces are at most 6 high): every snapshot equal to band_catch_up alone, fewer chunk updates in start; foreign `_update_allowed_mask` over stock's / over band_catch_up's,
a record not ours, a record of a foreign stock: chunk_batch stands down; 5 mutations of the stacking code all caught).
In-game check: the night test's settings again (`band_catch_up`, `build_stall_probe`, `rescue_ladder_ground` true);
the log must show both `band_catch_up: applied` and `chunk_batch: applied`, and `chunk_batch: patched code is running`
once a building plan starts.
