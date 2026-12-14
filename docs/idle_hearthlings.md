# Hearthlings stop working / stand idle after a while (1.1, from 2026-12-10)

Report: a player on 1.0, passed on by the user 2026-12-10: "hearthlings stop working and possibly idle after a certain
point". No bug report zip (no log, setup or game day). Related: GitHub issue #12 (hearthlings stand in place at night
without beds; ACE 0.9.6.22c + AOC 0.99.3, day 7; `sleep_off_build_site` logged 21 walks in 25 minutes in a town of 8).

First step: two read-only code sweeps of every player-on change (native hook; Lua fixes), 2026-12-10, on main
bdbd2522. Nothing was run in game. Suspects 1 and 2 were checked in the code by hand afterwards.

## Suspects, most likely first

1. **`sleep_off_build_site` (bugfix) and its ACE twin `pass_out_off_build_site` (PATCH 108): a walk that can fail,
   retried forever.** `stonehearth_expanded_bugfix_server.lua` LeaveBuildSite:run (~6261-6279): an exhausted citizen
   without a bed, standing in an active build site's box (bounds + 2; a PAUSED building counts as active), walks to a
   spot outside that the topology calls strictly connected, then lies down. The step keeps no memory: when the walk
   fails (doors are not in the topology, a drop counts as connected both ways, topology colours lag behind building
   changes, the path search hits its cost limit), the sleep compound fails and restarts, the sleepiness wait passes at
   once, and the same walk starts again; or the walk waits for a path that never comes. Either way the citizen never
   lies down, and sleep outranks work then, so it never works again. Stock lies down where it stands. Fits issue #12.
   Save + reload: clears it only for a topology lag. Shows as: the per-minute `sleep_off_build_site: ... walked ...`
   count climbing while citizens stand. Fix idea: one walk per exhaustion per citizen; after a failed or unfinished
   walk, lie down where it stands (stock). (`docs\build_site_items.md` says these stand down with AOC; the code has no
   AOC check, which matches the walks logged in the AOC game of issue #12.)
2. **`backpack_to_storage` full-backpack gate: no time limit.** BTS.blocked (~7715-7739): a full backpack (or hands +
   a backpack they would fill) blocks the hauler's restock errands with no GATE timeout (`hard`). If no reachable
   storage takes those items (storage full, or a chest the topology calls connected that no path reaches), that hauler
   never restocks again; "no ground drops" (user 12-03) leaves nothing else to empty it. A late game whose storage fills
   up matches "after a certain point". The unload action gives up on a storage only after a full game hour of path
   search, and a fast-failing search restarts that clock, so the same storage is picked again (sweep's reading). Save +
   reload: does not clear it. Shows as: idle unloads / errand waits climbing while items stored stay flat. Fix idea: a
   time limit (or "no storage takes it") for the hard gate too; remember failed storages per item.
3. **`backpack_to_storage` trips at task start (with `task_start_backpack`, ACE PATCH 112)**: PATH_LIMIT 1h, FORGET 2h
   (~7106): with 3+ unreachable storages nearest, the first is forgotten before the third gives up, so the task never
   runs. Reload makes it worse (the skip list is lost).
4. **Job pacing in big towns** (native `job_budget_trim_ms=8`, `job_trim_speed_max=2`, `job_deadline_guard=1`): past
   the (trimmed) deadline a tick gets no pathfinding / item search; at 405 citizens 12 % of ticks at 1x and 47 % at 4x
   (docs\scaling_study.md). Slower work, not a stop; grows with the town; reload does not clear it. hook.log: `job budget
   trim:` / `job deadline guard:`. A player game of 12-05 (99 min) ended about 5,200 job phases early.
5. **`lt_uaf_guard`**: drops a think-progress "ready" whose captured AI thread was freed (stock drops it too, or reads
   freed memory and crashes); a hearthling's task action could then never get ready. hook.log `lt_uaf_guard: ...
   DROPPED`: 0 in all 1,903 per-minute lines on this PC (short runs only). Reload clears it.
6. Lower: sensor skips (`sensor_nochange` / `sensor_incr` / `sensor_mt`; ~9 M verified, 0 mismatches; a missed removal
   would show as alarm / fleeing), per-tile A* caches (0 mismatches in 2.7 M), `restock_watchdog_quiet` (PATCH 22),
   `restock_shared_cache` (PATCH 17), `task_wait_wake`, `tracker_loop`.

Ruled out by the sweeps (bounded, exact or stateless): path_backoff_per_target, PATCH 52, 10, 18, 6, 115 and other ACE
restock items, sleep_interrupted_rest, permit fixes, buildfix, ai_rp, topo_wake_fix, frc_prune, the A* ports, the Lua
fast paths and GC settings.

## GitHub issue #16 (2026-12-10 18:04 UTC; zip in C:\Dev\issue16_report)
A player: "Hearthlings freeze when they are supposed to be working, restocking, etc." Stonehearth Expanded 1.0, ACE
(Workshop), no AOC, 6 mods (the user's cy_build_expansion, cy_followcam, cy_hearthling_names, cy_pet_expansion,
cy_weapon_expansion + ACE), no switch changed, no script errors, 11 hearthlings, game speed 2, 9800X3D. The user
(2026-12-10) thinks it is a separate bug from the two fixed above; GitHub: hold off until we have a fix.
- **Native side clean:** a 34-minute session (hook log 13:16:40): job phases ended early 38,587 times and reached the
  deadline 12 times (no job starving: suspect 4 ruled out here); lt_uaf_guard 0 dropped (suspect 5 ruled out); the
  job deadline guard skipped nothing.
- **The game log covers only the last 1.5 minutes** (a reload at 13:54, the report at 13:56). In that minute:
  - backpack_to_storage's unload action started 39 trips and stored 3 items (45 blocks walked per item): 30 trips
    were interrupted on the way, 7 given up "no path" after 3600 s of pathfinder time (33 s real each: the hearthling
    stood still with the item in its backpack), 3 cut short at the storage.
  - The 7 no-path give-ups: 7 different hearthlings, storages the embark wagon (3.0 blocks away) and two large crates;
    connected: true, "strictly connected: error" (the probe's call failed), "A* searches of this citizen to it: 0 of
    0" (no live search: the path was found at think time, yet the citizen did not move).
  - The restock errand gate held 37 errand thinks, 51 let through after GATE.
  - ACE rebooted its RESTOCK director ("stuck": errands 2 taken / 9 untaken, queue 361) and its INPUT_BIN director
    within the first minute.
- **Reading:** the hearthlings' "freeze" fits our backpack unload action (backpack_to_storage_top, on by default since
  1.0): trips that start and are cut off, and trips that stand still for 33 s, again and again; hauling nearly stops.
  This is wider than the full-backpack stall fixed above (their backpacks were not full). Not yet known: which step of
  the unload compound (goto_entity, pickup from the backpack, drop into storage) a 33-s stand is in, and what
  interrupts the 30 trips.
- **Next:** (1) the unload trips log which compound step they are in at a give-up / stop, and what took over; (2) a
  play test on an ACE save with the player's mods, the unload action on vs off (`mods.stonehearth_expanded_bugfix.
  backpack_to_storage_top = false`), and Play without Expanded; (3) the player's save would help most.

## Play test 2026-12-10: unload action on / off / base game (runs\_unload\20261210_124030)
`tools\unload_game_test.ps1` on branch unload-steps (main 0fce144d + the stop logging c7138f00; the dev copy's smods
built from it): a copy of the user's 34-hearthling ACE save 1794725303089, the dev copy's mod set (ACE + the reporter's
5 cy mods + the user's others), speed 1, bench_run's 15-minute window (about 27 game hours), a census every 20 s.
| per census (of 34) | unload on | unload off | base game |
|---|---|---|---|
| idle | 1.02 | 2.43 | 0.91 |
| standing still (not idle, not asleep, same spot and stack 20 s apart) | 1.86 | 2.73 | 0.18 |
| items in backpacks | 29.7 | 36.3 | 17.0 (the rest dropped on the ground) |
| ACE "Restock director stuck" reboots | 0 | 2 | 19 |
backpack_to_storage's own counts (15 min): **items stored 35 (on: all by the unload action) / 0 (off)**; unloads 470 / 475
(409 at a restock errand start in both); walks to storage given up "no path" 92 / 114, walks that took a first step
24 / 1, stopped before the first step 667 / 335. Unload action (on): 726 trips started, 697 ended without storing (377
interrupted on the way, 304 before the first step; 10 game s later mostly the restock errand itself, patrols, eating).
- **The freeze is the walk at a task start, not the unload action.** Every no-path give-up (all 8 probes) was in
  `execute_restock_errand > drop_backpack_contents_on_ground > goto_entity`: our backpack_to_storage step that replaces
  ACE's "drop the backpack on the ground" at the errand start with a walk to storage. The walk never gets a path: 1 game
  hour (32.8 s real at 1x) with no A* search on the citizen, then the watchdog gives up, the errand starts again and the
  next storage stalls the same way. Longest "still" stretches in the off run: 8.8 game hours (5 real minutes, a potter),
  5.6, 4.4, 3.8 h, all in that step. These walks stored nothing in either run. The issue #16 zip shows the same (19
  unloads, 3 walks started, 7 no-path give-ups of 33 s; storages: base-game large crates and ACE's embark wagon, so not
  storage-type specific). The 33 s in that zip are these stalls (the earlier reading "unload action trips stand still"
  named the wrong caller).
- **The unload action helps:** it stores what is stored (plans its path at think time) and lowers the still count
  (1.86 vs 2.73), though it starts and drops ~46 trips a minute. Turning it off makes things worse.
- **Base game:** nobody stands still; backpacks are dropped on the ground at task starts (the restock director picks
  them up later), and ACE's restock director gets "stuck" and rebooted 19 times in 15 minutes (our restock fixes: 0-2).
- Not the per-target path backoff fix (path_backoff_per_target: 7 of 15,043 searches waited longer than stock's).
- **Next:** why the in-run walk (`ai:execute('stonehearth:goto_entity')` from the drop step's run: a foreground search
  from the current spot) never gets a path while think-time plans to the same storages do. Stock find_path_to_entity
  waits `exhausted count x 50 ms` (+ random, at most 30 s) before each search and rejects on an exhausted one; a probe
  of the stuck citizen's execution frames (`set_debug_progress` text: "waiting N ms", "search exhausted (count N)")
  tells which. Candidate fixes: plan the task-start walk at think time as the unload action does, or leave the items
  in the backpack at a task start (no walk, no ground drop) for the unload action to take later.

## Walk probe 2026-12-10 (runs\_unload\20261210_145141)
Same save and settings, unload on, the dev copy's smods built from unload-steps 00bbff1b (the walk probe, 8da6f4d6,
on by default: logging only). 25 game hours: idle 1.00 per census (second half 0.43), still 1.41 (12-10 run: 1.02 /
1.86); episodes of 1 game hour or more: 3 idle, 3 still.
- **The path is found; the walk never starts.** 77 walks to storage given up as "no path" (the watchdog: no movement
  for 1 game hour of pathfinder time, 33 s real). At the give-up their find_path_to_entity was **holding a found path
  in 72** and not thinking in 5; its exhausted count was **0 in all 77** (no backoff wait, no failed search). All 8
  detailed probes: `top > task_group > execute_restock_errand > drop_backpack_contents_on_ground > goto_entity`,
  path found, 1 start to that storage, the last 33 s before. 316 unloads (281 at a restock errand start, 13 workshop,
  14 patrol, 8 idle), 404 trips, 22 walks started, 25 items stored, 412 trips stopped before their first step.
- So the stall is not the path search. stock `goto_entity` = run_to_entity_action.lua: wait_until_reachable ->
  find_path_to_entity -> follow_path. find_path_to_entity's success handler (find_path_to_entity.lua 63-83) sets its
  think output and keeps `_thinking` until the engine calls stop_thinking, which it does when the unit is started.
  "Holding a path" 33 s later means the goto_entity frame never started its unit: either follow_path never became ready
  (its start_thinking returns early only when the citizen is not in the world, follow_path_action.lua 36-39; its
  utility is 0 only beyond 1000 blocks) or the frame does not run a ready unit while its parent, the restock errand,
  is in this state. Only at the restock errand start: workshop / patrol / idle unloads do walk.
- **Next:** a probe of the frame itself at the give-up (the goto_entity frame's state and its units': thinking / ready /
  started, follow_path's think output), or the candidate fix that needs no engine answer: at a restock errand start
  leave the items in the backpack (no walk, no ground drop; the errand's pickup step already needs a backpack with room,
  the gate covers a full one) for the idle unload to store later. Behaviour change: the user decides, then a play test.

## Walk probe 2: the AI thinking tree at the stall (2026-12-10 evening, runs\_unload\20261210_180613)
`tools\unload_game_test.ps1 -Modes on -SampleSeconds 10 -Frames -Bedless 2` (user: "Yes"), same save and mod set, the dev
copy's smods = unload-steps + rescue_firepit_filter. The census read the AI debugger's tree (get_debug_info(0)) of every
citizen standing still for 2 samples (20 s real, ~37 game minutes) with `drop_backpack_contents_on_ground` in its run
stack: 10 trees from 7 citizens (baker, worker, engineer, potter, carpenter, knight, pet trainer), all the same:
- `drop_backpack_contents_on_ground` (the errand's step 3, our unload: `BTS.trips` -> `ai:execute('stonehearth:goto_entity')`
  to the storage, straight from the action's run): frame and action **running** (utility 0, effective 0.05 = the sunk-cost
  boost);
- its child `goto_entity` frame, the "run to entity" compound and all three steps (wait_until_reachable,
  find_path_to_entity, follow_path; follow_path utility 0.795): **ready, never started**, for the whole 20-30 s; the
  engine never hands the ready child back to the waiting run thread.
- The errand's own steps (tree from `execute_restock_errand`, 3 trees): 1 abort_on_event_triggered finished, 2
  drop_carrying_now finished, 3 our unload running (as above), **4 pickup_item_into_backpack STARTED** (pickup_item ->
  reserve_entity started = the item reserved, goto_entity to the item started, pickup_item_adjacent started),
  **5 fill_backpack_from_items started**. The compound starts its later steps before step 3 ends; the extra walk that
  step 3 asks for is then never started (why exactly is in the engine: not read further; stock's own nested executes in
  that step, wander_within_leash / pickup / drop, do run in the base game).
- Counts in the first ~4 minutes: 128 unloads at an errand start, 0 items stored by them (the 8 stored all came from the
  unload action at idle), 23 walks given up "no path" (the watchdog after 1 game hour; the errand then starts over and
  the same walk hangs again). Workshop / patrol / idle unloads walk.
- So the errand-start walk cannot work as built: it only makes the hauler stand 33 s per try. **Candidate fix** (user
  decides): at a restock errand start, no walk: the hands go into the backpack, the errand goes on at once, the items wait
  for the unload action at idle (the gate's GATE wait, the full-backpack rule and the other sites unchanged).
- Side effect: reading the tree switches on the frames' debug info: 3 AI script errors in this launch (stock
  task_group_action.lua 193 / 205 update_debug_info, as in the rescue launch): debug launches only.
- Whole launch (25.4 game hours, 78 samples of 34 citizens): idle 0.90 (second half 0.49), still 3.40, asleep 6.54,
  episodes of 1 game hour or more: idle 2, still 8 (the 26 beds taken out made more citizens sleep on the ground and
  look for beds: not comparable with the earlier runs).

**Bedless sleep (issue #12), same launch:** `-Bedless 2` cleared two citizens' bed ownership, took all 26 free beds out of
the test copy and set their sleepiness to the maximum (32). The save has **no building under construction** (0 active
build site boxes), so the walk-off case of issue #12 was not tested. Both lay down where they stood within 117 game s
(one ACE pass-out, one stock sleep on the ground); both later moved into beds that sleepers had left and went back to
work. Issue #12's in-game check still needs a save with a building under construction (BUILDING or PAUSED).

**Bedless sleep on a build site (issue #12), 2026-12-14 00:11, hotfix-1.1.1:** no benchmark save has a building under
construction, so `tools\unload_game_test.ps1 -Site` makes one on the test copy: the stock tiny cottage template, loaded
and built through the building service's own calls (unload_game_census.lua BUILD SITE FOR THE BEDLESS CHECK); then
`-Bedless 3` (save 1794725303089, speed 1, 600 s, worktree's bench_run: `-BenchRoot`). The plan took under 6 s (building
88863237 BUILDING, box x -102..-87 z 695..709); 26 free beds out; three citizens, sleepiness 32, placed in the box.
- Naoki Gaijin and Caterina Palaia first dug the new building's (sunk) foundation, then lay down where they were, in the
  pit (walk-off step: no connected spot outside, so stock's lie-down; counted 2).
- Camilla Crocetti started our walk off the site (walked 1) and stood still about 30 real s (about one game hour is
  35 s at 1x) while the diggers took the ground from under her (y 40 -> 39); the AI then thought again and she walked
  to a bed (the walk stopped from outside: no give-up counted, as designed).
- All three were asleep (ground or bed) within 80 real s of the setup; later all three moved into beds sleepers had
  left (the bed census sees only inventory beds), as in the launch above.
- Not seen: the give-up after NO_PATH (a walk that stays connected and never moves for a full game hour); the stall here
  ended earlier on its own. Its logic has the offline test (build_site_items_test.lua).

## Fix: no walk at a restock errand start (2026-12-10 evening, user: "Yes")
`backpack_to_storage_errand_stay` (stonehearth_expanded_bugfix, on by default): at a restock errand start (the errand's
step 3, site 'errand'), BTS.unload takes the idle drop's short path: the planned trips are unleased, the hands go into
the backpack (step 2 has usually done that already), the errand goes on at once from where the citizen stands, as its
later steps were planned. The items stay in the backpack, untried, for the unload action (or the idle drop) to store at
idle. Nothing else changes: the errand gate (a full backpack or hands that would fill it: no errand; untried items: at
most GATE), the full-backpack rule (unblock + settle when nothing in the backpack can be stored), PATCH 35 /
backpack_unload_wait (the errand's unload loop ends when no backpack item fits its storage), the workshop / patrol /
training / task starts (they walk, and the walk works there). The full-backpack clock (full_stuck) stays the idle
drop's. Counted: `restock errand starts that left the backpack for the idle unload (no walk): N` at the end of the
per-minute backpack_to_storage line. Switch off: the old errand-start walk.
- Why it should hold: the hang is that nested walk only (probe 2); stock's drop step changes no think state, so the
  errand's later steps already planned with these items in the backpack; the path is the one the errand already takes
  whenever the leftovers were tried within RETRY (BTS.unload's early return).
- Side effects: a busy hauler that does not idle carries its leftovers through errands (less room per errand) until it
  idles; worst case its backpack fills and the gate holds errands until the unload action empties it (or the
  full-backpack rule frees a place). Leftovers the errand's storage accepts go into it at the errand's end.
- Offline: backpack_storage_test (B: errand: goes on, no walk, both stay, no space held, untried, the unload action
  plans and stores them; the switch off: the old walk, abort, give_up_on_errand; C: ACE's errand the same) PASS on ACE
  0.9.6.22b and 0.9.6.23; mutations errand_walks (9 failures), errand_stay_settles (6), errand_stay_ignores_switch (3)
  each fail; no_replan / no_errand_skip / no_path_first / no_release still fail. Full offline suite: 159 passed, 0 failed, 1
  skipped (material_memory_test: no {mat_entries}, as always).
- **In game (runs\_unload\20261210_201247, user: "Yes"):** `unload_game_test.ps1 -Modes on`, same save, mod set and
  settings as the 12-10 afternoon runs, the dev copy's smods = unload-steps cc13fce7. 41 samples, 25.1 game hours, 0
  script errors. **362 restock errand starts went on without a walk, 0 tasks planned again, 0 errand-start stalls.**
  Standing still 0.71 per census (12-10 runs: 1.86 / 1.41; base game 0.19), by activity (citizen-samples): 13 one
  footman in `patrol > walk_in_formation > goto_location > goto_entity > follow_path` (3.77 game h, the only stall of an
  hour or more; his party's knight stood in a patrol-start walk at the same time: likely waiting for his leader), 8
  admire_fire (free time), 6 crafting effects, **5 patrol-start walks** (`patrol > drop_backpack_contents_on_ground >
  goto_entity`, archer 0.63 h, knight), 1 workshop-start walk (one sample). All 16 walks given up "no path" were
  patrol starts (holding a found path, never moved: the errand's hang). The base game's 0.19 is the same kinds of
  activity (a cook crafting, the fire, a fisher): about the floor for this save, not stalls.
  Idle 1.34 (second half 0.86; 12-10 on runs 1.02 / 1.00, base 0.88): mostly the weaver (in the base game too, 9.37 h
  there), footmen, crafters; one worker 2.52 h. The errand gate's waits are as before (182 waited / 2136 let through;
  12-10 runs 169 / 2589, 226 / 1783), stored by the unload action 29 (35, 36). Worth it: the errand freeze is gone.

## Fix: no walk at a patrol start (2026-12-10 evening, user: "Yes I think")
`backpack_to_storage_patrol_stay` (on by default), the same short path as the errand start (BTS.STAY lists the sites
and their switches; BTS.stay_on(site)): no walk, the hands into the backpack (over its capacity by one when it is
full, as the idle drop does), the patrol goes on as planned, the items for the unload action at idle. A patrol has no
errand gate; a full backpack stays the idle drop's (full_stuck, the full-backpack rule). Counted: `patrol starts the
same: N` after the errand count. Workshop and training starts keep their walk (no stall seen there yet: workshop 1
sample in the errand-stay launch, training none).
- Offline: backpack_storage_test B: patrol (goes on, no walk, the hands in, nothing stored, no space held, untried,
  the unload action plans them), a full backpack with the hands (over capacity by one, no walk), the switch off (the
  old walk, the patrol planned again); PASS on ACE 0.9.6.22b and 0.9.6.23. Mutations errand_walks, patrol_walks,
  stay_everywhere (79 failures), errand_stay_settles, errand_stay_ignores_switch each fail. Full suite: 159 passed, 0
  failed, 1 skipped.
- **In game (runs\_unload\20261210_204959):** same save and settings, the dev copy's smods = unload-steps bad51f91.
  41 samples, 25.1 game hours, 0 script errors. **Standing still 0.39** (errand-stay launch 0.71, afternoon 1.86 /
  1.41, base game 0.19), **idle 0.98, second half 0.33** (base 0.88 / 0.38), episodes of 1 game hour or more: idle 1,
  still 1 (the weaver admiring the fire, 2.52 h). 324 errand and 23 patrol starts without a walk; **0 patrol stalls**,
  the formation footman gone. Still by activity (citizen-samples): 10 admire_fire, 2 fishing, 2 conversation, 1
  crafting, and **10 one wizard at a workshop start** (`crafting > craft_item > drop_backpack_contents_on_ground >
  goto_entity`): all 9 walks given up "no path" were his, the same hang (12 workshop unloads). Without him: about
  0.15, the base game's kind of activity only. Stored by the unload action 24, forced on the ground 0, gate 196 waited
  / 1711 let through. **Left: the workshop start** (and ACE's training start: same kind of step, no data yet).

## Fix: no walk at the workshop and training starts (2026-12-10 night, user: "Yes")
`backpack_to_storage_workshop_stay` and `backpack_to_storage_training_stay` (on by default) join BTS.STAY: every task
start that unloaded now takes the short path (no walk, the hands into the backpack, the task goes on, the items for
the unload action at idle); only a task start with a full backpack (task_start_backpack's 'room') and the idle drop
with the unload action off still walk. A craft does not need the backpack: ingredients and products are the crafter's
own pouch (stock work_at_workshop_action.lua 7-9, produce_crafted_items.lua 40-54). Counted: `patrol, workshop,
training starts the same: N, N, N`.
- Stutter stepping (user: seen on some crafters): not measured by the census (20 s samples). Likely sources: the walk
  and replan at a craft start (gone with this fix), and the unload action's trips cut off by work after 0-2 steps
  (errand + patrol stay launch: 361 trips ended without storing in 15 minutes, 186 interrupted on the way, 163 before
  the first step; 10 game s later 134 were in a patrol, 102 in a restock errand). Candidate (user decides): a
  cool-down after a cut-off trip.
- Offline: backpack_storage_test B: workshop (goes on, no walk, the hands in, untried; switch off: the old walk), C:
  ACE's training, patrol and workshop starts (no walk; training switch off: the old walk); PASS on ACE 0.9.6.22b and
  0.9.6.23. Mutations workshop_walks (8 failures), training_walks (12), patrol_walks (14), errand_walks (9),
  stay_everywhere (74), errand_stay_settles, errand_stay_ignores_switch, no_replan, no_release each fail. Full suite: 159
  passed, 0 failed, 1 skipped.
- **In game (runs\_unload\20261210_214810):** same save and settings, the dev copy's smods = unload-steps 9c99639a. 41
  samples, 25.0 game hours. **No task-start stall left:** 218 errand, 14 patrol, 2 workshop starts without a walk, 0
  unload walks among the still samples. **Idle 0.80, second half 0.29** (base game 0.88 / 0.38). Standing still 0.76,
  but 17 of its 31 citizen-samples are one cleric knocked out in a fight (`loop_incapacitated`, 10.0 game hours, still
  open at the end: nobody carried him; not seen in the five earlier launches). **Not a bug:** a knocked-out citizen
  waits in `awaiting_rescue` until the player orders the rescue (stock incapacitation_component.lua: the rescue task is
  made only by the `toggle_rescue` command, guts -1 per game hour meanwhile); ACE starts it on its own only with its
  gameplay setting "auto rescue" (ace_incapacitation_component.lua 82-85), which is off in the dev copy's and the
  user's user_settings.json. A hands-off run never orders it. Without him 0.34,
  all activity (the fire, crafting, eating, drinking, healing). Stored by the unload action 33, forced on the ground 0.
  The 2 walks given up "no path" were task starts with a full backpack (task_start_backpack's 'room': `eat > get_food >
  drop_carrying_now > goto_entity`, `goto_sleep > sleep > drop_carrying_now > goto_entity`; 9 such starts): the same
  hang, the one task-start walk left. The unload action: 287 trips ended without storing (134 interrupted on the way,
  134 before the first step, 10 given up). Worth it: the task-start freezes are gone.

## Fix: no walk at a task start with a full backpack (2026-12-10 night, user: "For those 2 bugs can you look into it?")

- **What:** task_start_backpack's full-backpack answer (`BTS.room`, any task start that can wait: eat, sleep, ...) walked
  the carried item to storage first. In the launch above it hung the same way 2 times of 9 (`eat > get_food >
  drop_carrying_now > goto_entity`, `goto_sleep > sleep > drop_carrying_now > goto_entity`): path found, walk never
  started, 33 s until the watchdog, after which the item went over the backpack's capacity anyway.
- **Fix (switch `backpack_to_storage_room_stay`, on by default):** no walk; the item goes into the backpack over its
  capacity by one at once (task_start_backpack's STAY answer, TSB.stow_now), the task goes on, and the full backpack
  goes to the unload action at idle (it already holds the errand gate). A backpack that is already over its capacity
  keeps the walk: with no room over the capacity the item would go on the ground. Counted in the backpack_to_storage
  minute line ("task starts with a full backpack that put the carried item into it over its capacity by one instead of
  walking it to storage").
- **Offline:** backpack_storage_test PASS on ACE 0.9.6.22b and 0.9.6.23 (new cases: the default stays, already over
  walks; the old walk cases run with the switch off). Mutations room_walks (4 failures), room_stay_over (2),
  room_stay_ignores_switch (8), no_room (12), room_no_replan (1) each fail.

## Stutter detector (test tool, 2026-12-10 night, user: "Sure yeah")
The user has seen crafters "stutter step" (stop and go within about 3 s, not every time; no log of it yet). Suspect:
the unload action's trips cut off by other actions (the launch above: 287 trips ended without storing, 134 before the
first step). `tools\unload_game_test.ps1 -Stutter` makes the census read every citizen every 200 real ms (position +
AI run stack; logging only) and flag stop-go / turn-back walking: 2 events within 4 real s, classed 'walk switch' (the
run stack after the stop differs: another walk or action took over), 'walk stall' (same stack, stopped inside a walk),
'turn back'. Flagged citizens are logged with their timeline; `<mode>_stutter.txt` has the totals and the event
signatures (activities before -> after). Smoke-tested offline with fake citizens (a switcher and a turner flagged, a
steady walker and a crafter at work not).

## Launch 4: full-backpack fix + stutter detector (2026-12-10 22:31, runs\_unload\20261210_223149)
Same save and mod set as above, dev copy smods = unload-steps 0bad2db6, `-Modes on -Stutter`.
| per census (of 34) | 1.0 | launch 3 (errand, patrol, workshop fixes) | launch 4 (+ full backpack) | base game |
|---|---|---|---|---|
| standing still | 1.86 | 0.27 | 0.23 | 0.18 |
| idle | 1.02 | 0.80 (second half 0.29) | 1.10 (second half 0.70) | 0.91 |
- **Full backpack:** 0 task starts hit a full backpack this time (the minute line's count is 0), so the new path did
  not run in game; offline-tested only. Nothing forced on the ground, 0 "no path" give-ups, 0 real script errors.
- **Idle:** mostly the weaver (bored, 7.75 + 3.90 + 1.28 game h); the weaver idles the same way in the base game (9.37 h
  in its run), so this is the save's floor, not a stall. The still list is the fire and conversations.
- **Stutter detector:** 16784 reads over 848 real s; 33 citizens flagged 585 times. Most flags are normal: turn-backs
  inside one walk (path corners) and restock pickups (stop for the pickup effect, walk on). Too sensitive as it stands.
- **Stutter stepping found: the unload action restarting.** 627 unload trips ended without storing (300 stopped before
  the first step, 299 on the way, 24 at the storage) against 51 stored; most within 0.1 s real of their start. 10 game
  s later: 153x idle:breathe, 113x a restock errand pickup, ~137x patrol walks. The timelines show the loop: the
  citizen turns towards a storage (unload walk), another action takes over, then idle, then the unload action plans and
  starts again, every 0.2-0.5 s real. Worst case a shepherd: 27 stop-go's in 4 s between idle:breathe and the unload
  walk. Soldiers, clerics and the ruler cycle the same way between patrol and the unload walk. That is the "stutter
  step" the user saw (a crafter would do the same between workshop steps).

## Fix: a cool-down after an unload trip that did not store (2026-12-10 night; on by default, user 12-11: "Yes if it's promising")
- **What:** after a trip of the unload action that ends without storing its item (cut, interrupted, given up), that
  citizen's unload action plans nothing for 10 game minutes (`TOP_COOL`, about 5.5 s real at 1x), then plans again.
  The citizen does its other work in between instead of turning back to storage every half second. Short on purpose: a
  full backpack holds the restock errands, so a hauler may wait for the unload at idle.
- **Switch:** `mods.stonehearth_expanded_bugfix.backpack_to_storage_top_cooldown`, on by default. Counted in the
  backpack_to_storage minute line ("plans held back by the cool-down ..."), with a new count of runs given up at the
  start because the storage filled up since the plan.
- **Offline:** backpack_storage_test PASS on ACE 0.9.6.22b and 0.9.6.23 (new cases: held back after a cut trip and
  planned again after TOP_COOL, the next trip stores; switch off: planned at once; switched off mid-game while one
  waits: planned at once). Mutations no_top_cool (3 failures), top_cool_forever (3), top_cool_ignores_switch (1) each
  fail.
- **In game (launch 5, 2026-12-10 23:13, runs\_unload\20261210_231254, dev copy = unload-steps 329046c1):**
  | | launch 4 (no cool-down) | launch 5 (cool-down) |
  |---|---|---|
  | unload trips started | 713 | 220 |
  | ended without storing | 627 | 197 |
  | stored by the unload action | 51 | 28 |
  | items in backpacks (avg) | 42.0 | 31.8 |
  | unload walk in the flagged stutter timelines | 163 of 961 stretches (30 of 39 sampled lines) | 88 of 905 (21 of 39) |
  | stutter events (walk stall / walk switch) | 613 / 1045 | 454 / 966 |
  | standing still / idle per census | 0.23 / 1.10 | 0.25 / 1.07 |
  203 plans held back by the cool-down; 2 runs given up at the start (storage filled since the plan); 0 no-path, 0
  forced on the ground, 0 real script errors; idle again mostly the weaver. Fewer items were stored by the unload
  action, but backpacks held fewer items too (the restock errands put theirs away), so nothing piles up. **Worth it:**
  unload restarts down by about 70 %, the unload walk in stutter episodes about halved, everything else unchanged.

## Fixed on branch idle-loops (2026-12-10, user: "Yes for number 1", "2. Yes")
The user thinks the player had no building going on, so suspect 1 probably does not explain this report (it does fit
issue #12); fixed anyway. Suspect 2 is the likelier one for this report.
- **1, sleep walk-off:** one walk per exhaustion. A watchdog gives the walk up when the citizen has not moved for 1 hour
  of pathfinder time, or stood still 30 minutes after moving (AI aborted, counted); a citizen whose walk did not arrive
  lies down where it stands for the next 6 game hours, as stock. Covers ACE's pass-out (PATCH 108) too: same step.
  New counts in the per-minute line: `G walks given up: no way off; A lay down there after their walk did not get off`.
- **2, full backpack:** the idle drop now times a full backpack it leaves to the unload action (pathfinder time at the
  idle drops; a gap counts 10 game minutes at most). After 4 hours of it (about 2 real minutes of idling at any
  speed) the full-backpack rule frees one place even though trips are planned; the rest stay as leftovers (retried
  after 1 hour) and the errand gate opens: the hauler hauls again. New count: `N full backpacks the unload action
  could not empty in time`.
- **Tests:** `build_site_items_test` (H) and `backpack_storage_test` (E) reproduce both loops: on the 1.0 code they
  fail (the citizen walks again after a failed walk and waits for ever with no path; the full backpack is never
  emptied, the errand gate never opens); on the fixed code they pass. 6 new mutations, each fails.
- Suspect 3 (task-start trips, PATH_LIMIT 1h vs FORGET 2h with 3+ unreachable storages) is not changed: the task
  aborts and the citizen does other things meanwhile. Left as it is for now.
- Not checked in game yet.

## Long hands-off run: Expanded vs base game (2026-12-12 night, runs\_unload\20261212_013447)
`tools\unload_game_test.ps1 -Modes on,base -Speed 4 -MeasureSeconds 2700`: main 4e16fcb2 (all of the above, the
idle-loops fixes included) on the same save copy 1794725303089 and mod set (ACE + the user's ~110 mods, no AOC), 45 real
minutes per mode at 4x = about 13 game days hands-off, a census every 20 s.
| per census (player_1) | Expanded | base game |
|---|---|---|
| citizens at the start / at the end | 34 / 32 | 34 / 7 |
| citizens on average | 33.8 | 16.2 |
| idle (all) | 7.29 (second half 8.74) | 1.02 (0.68) |
| idle share of the awake, first ~45 game h | 4 % | 6 % |
| idle share of the awake, game h ~45-280 | 27-37 % | 7-12 % (of 7-29 left) |
| standing still (not idle, not asleep) | 0.22 | 1.44 |
| stretches of 1+ game h: idle / still | 210 / 3 | 20 / 30 |
| items in backpacks | 16.5 | 3.0 |
| ACE "Restock director stuck" reboots | 27 | 420 |
- **The base-game town lost a fight and most of its people.** From game h ~45 hearthlings went down
  (`loop_incapacitated` 17 citizen-samples by census 17, 196 by census 125; a footman down 14.6 game h, never picked
  up) and died: 31 left at h ~67, 20 at h 90, 7 from h ~270 on. Expanded's town had a short fight at the start, nobody
  stayed down, 34 until h ~280, then 2 lost (a herbalist down 12.5 h at the end, still open). The base game has the
  Swamp Goblins rescue bug (its material_to_filter_fn blocks the rescue fire-pit step; our rescue_firepit_filter is on
  in Expanded), which fits "downed and never picked up". One run each: the cause is likely, not proven.
- **No freeze with Expanded.** Still 0.22 (base 1.44), 3 still stretches of an hour or more (base 30), 2 "no path"
  give-ups in 2016 unload trips, 0 full backpacks the unload action could not empty, 0 real script errors. The
  idle-loops fixes ran in game (14 task starts with a full backpack, unloads stored 228 items).
- **But the idle count grows.** First ~45 game h: 1.1 idle of 34 (as in the 15-minute runs of 12-10). From the second
  game day on: 7-9 idle of 34 (27-37 % of those awake), 15 in the last census. They stand in `idle:breathe` /
  `idle:bored` for 10-17 game h at a time: crafters (weaver, blacksmith, mason, herbalist, potter, baker, engineer)
  and workers. That is the AI finding no work, not a stuck walk. Hands-off, the town runs out of work: player_1's
  restock director had both main queues empty whenever ACE's watchdog looked (11 checks), 37 unloads found the storage
  full, and nobody gives craft or build orders. The base half cannot confirm this: with 7-16 people left and the dead
  ones' gear to haul it has far more work per head.
- **Verdict:** worth it as a check; no Expanded stall found in 13 game days. The idle growth is most likely a
  hands-off town out of work, not proven. To prove it: a base-game run on a save without the fight (or with the fight
  over), or a census that records whether work existed (open restock items, craft orders, storage room) while each
  idles.

## Questions for the player
- Does a save and reload get them working again? (yes: runtime state, 5/6; no: 1-4)
- Are the idle ones exhausted / standing at night, near an unfinished or paused building? (1)
- Is storage full, are the idle ones carrying a full backpack? (2, 3)
- Town size, game speed, ACE / AOC. Their `hook.log` answers 4 and 5 directly.

## Next
1. Offline tests that reproduce 1 and 2 (a walk that always fails; a full backpack with no storage taking it).
2. Fix them (one walk per exhaustion; a time limit for the hard gate), then a play test.
3. DONE 2026-12-12 (section above; no stall, idle grows as work runs out). A long hands-off run on a save copy, Expanded vs Play without Expanded, with a probe that logs idle citizens and what
   each last tried.

## Fix: no walk at a task start with a backpack already over its capacity (issue 16 reopened, 2026-12-14)

- **What:** the one task-start walk left in 1.1.0. `BTS.room` kept the walk to storage when the backpack was already
  over its capacity (the room stay above skips only a backpack that is full, not over). It is the same nested
  `goto_entity` that hung at every other task start, reachable from any task start that can wait (eat, sleep, a
  crafter's `collect_ingredient`), and after the hang the item went on the ground anyway.
- **Fix (switch `backpack_to_storage_room_over_stay`, on by default; needs `backpack_to_storage_room_stay` on too):** no
  walk; the caller finds no room over the capacity and drops the carried item where stock drops it (counted forced,
  forced_over), a hauler restocks it, and the unload action empties the backpack at idle. Counted in the
  backpack_to_storage minute line ("task starts with a backpack already over its capacity that put the carried item on
  the ground instead of walking it to storage").
- **Offline:** backpack_storage_test updated (the default: no walk, on the ground; the over stay off and the room stay
  off: the old walk). New mutations room_over_walks, room_over_ignores_switch, room_over_not_counted. Not yet run (needs
  the stock and ACE files on the PC).
