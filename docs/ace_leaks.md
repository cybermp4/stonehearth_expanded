# ACE memory growth and error paths fixed in stonehearth_expanded_acefix (2026-11-19)

User (via the memory chat): "Let's get on the memory leaks, and yes let's continue the ACE fixes." Earlier ACE items in the
memory section were text notes for the AOC dev; under the user's rule they are now fixed in `stonehearth_expanded_acefix` (every ACE
change in that one mod). Written from the ACE / stock files and our own logs only (AOC rule).

## State of the earlier ACE growth items
| item | status |
|---|---|
| FRC entries of destroyed items (fast-call caches, ~1.7 MB/min, docs\re_server_growth.md 1) | fixed engine-side (`frc_prune=2`, on) |
| one permanent spatial cache + filler job per restock errand (ACE NearbyItemSearch closure) | fixed: acefix PATCH 5 `restock_cache_leak`. dayfinal_200 (20261119_123253): 105 FRCs at the end, +38 in 15 min (was 11-30/min) |
| restock directors rebooted by ACE's watchdog, old ones never freed (docs\re_misc_growth.md 4a) | **PATCH 11 below** (on by default since 2026-11-20; frees only the idle ones, 2-4 of ~45 per 40 min on the 200 save) |
| native spatial cache + fast-call FRC + filter entry per rebooted director (`tostring(self)` key) | open: immortal by design in ai_service.lua; sharing one key would change what the new director's item finder sees (not exact) |

## PATCH 11 `restock_zombie_cleanup` (exact; on by default since its verify runs; switch `mods.stonehearth.stonehearth_expanded_restock_zombie_cleanup` = 0 off / 2 verify)
ACE's inventory watchdog (`ace_inventory.lua:169-189`, "Restock director stuck. Rebooting it...") reboots a director that
has items in its queue and no success for 3 game hours. On the 200 save that is both directors about every 2 real
minutes: 14 reboots in dayfinal_200's 15 min, 44 in hclong_200's 40 min, 65 in the 60-min run of 2026-11-18.

`RestockDirector:destroy()` (`restock_director.lua:113-135`) leaves the per-storage `fullness_changed` listeners
(`_on_storage_added`, line 472), and their closures hold the old director. So every old director stays alive for the
session with its four native item queues, refilled with the whole inventory by every new director (docs\re_misc_growth.md
4a: +0.3-0.6 MB per reboot on that stack, never freed), and its item tables.

An old director is not idle at first. Hearthlings that took one of its errands finish it there (the action keeps the
director), and a finished errand makes it generate new errands. Errands nobody took stay in its table, holding their
storage-space reservations until that storage fills (its fullness listener then fails them).

Once it has no errand, no pending errand timer, no running nearby-item search and is stopped, none of its code can run
again: its storage listeners, lease listener, finder and timers are gone, and the fullness listener only walks the empty
errand table.
- Switch = 1: the patch removes the fullness listeners then (checked at each reboot and every 30 s), and Lua frees the
  director with its queues.
- Switch = 2 (verify): frees nothing, watches every old director it would have freed and logs `VIOLATION` if one ever
  gets an errand, a timer or a search again, or restarts.
- Every reboot logs `restock_zombie_cleanup: <name> director destroyed: errands T taken / U untaken, queues a / b / c / d,
  fullness listeners F`. Every 5 min (and every 20th reboot): `N reboots; old directors still in memory A (idle I);
  freed F (L listeners); V violations`.

The census tells how many old directors become idle at all: untaken errands keep one alive. Releasing those at the
reboot would be a behaviour change and a separate opt-in, if the census shows it matters (it does not: see the verify
runs below).

CPU (corrected 2026-11-19 evening): the restock predicate's Lua time in the update phase is 0.008-0.009 ms/tick in the
15-, 40- and 60-min runs alike, but that is not the whole cost. The Lua sampler records only the update phase, and the
spatial caches' fill jobs (SpatialCacheFiller::Work) run in the job phase. The hook's SpatialCacheFiller timer is
0.9 ms/tick at 1x and grows 1.7 -> 3.7 ms/tick at 4x as caches pile up (MT A* chat). So the old directors' caches cost
CPU as well as memory. PATCH 11 cannot free a cache; PATCH 17 (shared key, below) stops making new ones.

Offline `tools\luarun\tests\restock_zombie_cleanup_test.lua` (real ACE restock_director.lua, fake services, both Lua
DLLs):
- on by default; = 0 / false / '0' turn it off;
- an old director with a taken and an untaken errand is kept, and ACE's fullness listener still fails its errand when a
  storage fills;
- the taken errand finishing on it (ACE finish_errand) and its errand timer keep it;
- once idle, its 3 listeners are removed and it is garbage-collected;
- one destroyed without errands is freed at once;
- verify mode frees nothing and logs a forced violation;
- a moved ACE function is not applied.

### Verify runs (2026-11-20; 200 save, 1x, 40 min, main 62a3021, old defaults) and the default
| run | switch | reboots | old directors in memory (idle) | freed | violations | t/s | MB at 10 / 20 / 30 / 40 min |
|---|---|---|---|---|---|---|---|
| rzverify_200 (runs\20261120_003936) | 2 verify | 47 | 47 (4) | would free 4 | 0 | 19.22 | 8,071 / 8,329 / 8,420 / 8,581 |
| rzon_200 (runs\20261120_012120) | 1 on | 45 | 45 (2) | 2 (52 listeners, 2 FRCs emptied) | 0 | 19.17 | 8,109 / 8,326 / 8,423 / 8,534 |

0 violations in 92 reboots, so it is on by default now. The saving is small (-47 MB at 40 min is within noise) because
almost no old director becomes idle. The reboot census of both runs:
| director | reboots | with a taken errand | with no errand at all | untaken errands (mean) | queue 3 = `_reconsider_items_queue` (mean) |
|---|---|---|---|---|---|
| RESTOCK | 41 | 1 | 0 | 12.4 | 135 |
| INPUT_BIN | 52 | 5 | 7 | 0.8 | 2,443 |

Why the other ~43 are not freed, and why extending the patch to them is not exact:
- An untaken errand stays in the old director's table. Its storage reservation lapses after 3 game hours (storage
  lease expiry `'3h'`, ace_storage_component.lua:7), but the errand only goes when that storage fills.
- When it fills, the old director's fullness listener fails the errand (`_on_errand_failed`), which makes it generate a
  new one (`_mark_ready_to_generate_new_errands` -> `_generate_next_errand`, which does not check `_started`). It
  draws from its own queues, queue 3 included through the failed-item requeue timer, reserves storage space again, runs
  a nearby-item search and fires `errand_available`, which a hearthling still thinking on that old director can take.
- So freeing its listeners or clearing its queues would change storage reservations the live director sees. That is
  a behaviour change, and the memory is small anyway: 0.3-0.6 MB per reboot (docs\re_misc_growth.md 4a), at most
  ~15-25 MB per 40 min if all were freed, against +425 / +510 MB growth from 10 to 40 min in these runs.

The real lead is the reboot itself. RESTOCK reboots with its errand table full (12-13 errands; the cap is its restock
workers, `_get_max_errands`) and nothing taken in 40 of 41 cases, with no nearby search running (so not catalogue C1).
It cannot make a new errand, nothing succeeds for 3 game hours, the watchdog reboots it, and the next one fills up the
same way. Why no hearthling takes those errands is an ACE behaviour question (reachability or priority); a fix there
would be gameplay (opt-in, play test).

## PATCH 12 `workshop_gone_crafter` (error path only, on)
hclong4x_200 (20261119_141348): `consumer_component.lua:157` reserve_fuel -> `user:get_id()` "invalid reference" (plus
the native echo), from ACE `available_for_work` (`ace_workshop_component.lua:120-141`), asked by stock
`work_at_workshop_type.lua:57` for a crafter that was already destroyed. For such a crafter ACE either answers true (no
crafting in progress, no fuel consumer: the crafter is not touched) or raises. The guard gives the same true there and
false (not available) where ACE raises; a valid crafter takes ACE's code. Offline `ace_error_guards_test.lua`: 96
combinations, identical to ACE wherever ACE answers; ACE raised in 36, the guard answered false.

## PATCH 13 `spawn_missing_uri` (error path only, on)
hcpath4x_200 (20261119_152340) and two older logs: ACE `radiant.entities.spawn_items` (`ace_entities.lua:465-510`)
raised "'stonehearth' has no alias named 'resources:bone'". The workshop hunter mod's loot drops
(`hunter_loot_drops_component.lua:89` -> `output_items`) ask for an item no installed mod defines, and the whole output
was lost. The guard leaves out uris that neither resolve nor load (checked once per uri, one log line each) and spawns
the rest as ACE does; tables without such a uri go to ACE unchanged. Offline `ace_error_guards_test.lua`: defined uris
give ACE's items; with the undefined one ACE raises and the guard spawns the defined items.

## Next
- Native attribution run (memory chat, 2026-11-19 ~17:00, 30 min) names the remaining owners. It is worth running with
  `stonehearth_expanded_restock_zombie_cleanup=2` (logging only) so the reboot census rides along.
- Then the catalogue's ACE behaviour items (docs\aoc_vanilla_bugs.md top 10), opt-in for the user's play test.

## PATCH 14 `restock_sync_search` (catalogue C1; gameplay: restores ACE's intended behaviour; on by default (off: `mods.stonehearth.stonehearth_expanded_restock_sync_search = 0`))
A likely root of the reboot loop above. `_generate_next_errand` (PATCH 5's copy of ACE 743-857) stores the new
NearbyItemSearch as the director's running search. When the restock target and its container are out of the world (a
crate being carried, say), both of the search's item finders exhaust at once (`nearby_item_search.lua:21-27, 75-81`),
so the search finishes inside its own constructor. Its done callback has already cleared the field, and ACE's
assignment then stores the finished search for good: `_generate_next_errand` returns at "We'll recurse later once
we're done" from then on, the director makes no errand again, and after 3 game hours without success ACE's watchdog
reboots it. With the switch on, the finished search is not stored. Whatever the switch, every such search is counted:
`restock_sync_search: a nearby-item search finished inside its constructor (N times)`; PATCH 11's reboot census also
names the destroyed director's search state (`nearby search none / running / finished (stuck, PATCH 14)`). So the
next runs show whether C1 is what makes the directors "stuck".
Offline `tools\luarun\tests\restock_sync_search_test.lua` (real ACE restock_director.lua and nearby_item_search.lua):
out-of-world target: off = the finished search stays stored and the next call returns before choosing (ACE), counted;
on = the field stays empty and the next call chooses again; an in-world target's running search is stored in both
modes and not counted; without PATCH 5 not applied.

## PATCH 15 `restock_uncover` (catalogue C2; gameplay: restores ACE's intended behaviour; on by default (off: `mods.stonehearth.stonehearth_expanded_restock_uncover = 0`))
`_generate_next_errand` marks the target item as covered by the coming errand before its nearby-item search
(`restock_director.lua:804`). When the search ends without an errand (target or its storage out of the world, the
destination storage gone, or no room left to reserve), the mark stays. `_eval_item_for_restocking` (line 700) rejects
covered items, so that director never restocks the item again until it is rebooted. A director with such items also
"has items in queue" with no success, which is the watchdog's reboot condition. With the switch on, the mark is removed
when no errand was made. Counted either way: `restock_uncover: a restock search ended without an errand (N times)`.
Offline (`restock_sync_search_test.lua` D, real ACE files):
- out of the world: off = the target stays covered by an errand that does not exist (ACE), counted; on = released;
- no room left: same;
- errand made: unchanged, not counted.

## PATCH 16 `restock_full_backpack` (catalogue C4; gameplay: restores ACE's intended behaviour; on by default (off: `mods.stonehearth.stonehearth_expanded_restock_full_backpack = 0`))
ACE's restock errand chain (`execute_restock_errand_action.lua`) runs drop_carrying_now -> drop_backpack_contents_on_ground
-> pickup_item_into_backpack(main item, is_restocking = true) -> fill_backpack_from_items -> fill_storage_from_backpack.
Every step thinks before any of them runs. `PickupItemIntoBackpack:start_thinking` (ACE's override,
`pickup_item_into_backpack_action.lua:20-25`) checks the hauler's backpack as it is now: if it is full there is no
think output, so the plan never gets ready, the errand's consider timeout fails it, and the item goes on the failed
list for everyone. The backpack would be empty by then, because the step before empties it. (The per-item step after
it, put_another_restockable_item_into_backpack, always sets its think output, so this is the only block.)
With the switch on, a full backpack does not block the restock chain (is_restocking = true; the chain is the only
caller that passes it; trappers' pickups do not). Every other case is ACE's code. Counted either way:
`restock_full_backpack: a hauler with a full backpack planned a restock errand (N times)`.
Offline `tools\luarun\tests\restock_full_backpack_test.lua` (real ACE file):
- fix off: every backpack state x flag gives ACE's think output, and the blocked case is counted;
- fix on: only full + restocking changes;
- a moved function is not applied.

## memattr2_200 (run 20261119_164441, native attribution, window 610-1,904 s): the two Lua-side owners
- **FilterResultCache +12.8 MB (0.59 MB/min, 44.9 MB live).** The FRC count went 66 -> 150 in 30 min (frc_prune.tsv),
  with entities flat at ~22.3k and entries 213k -> 601k. ACE's watchdog rebooted the restock directors 44 times in the
  same 28 min. Each new director registers its restock predicate under its own `tostring(self)` key, which makes one
  new fast-call FRC (its `_is_errand_valid` / lease-released checks) and one new native spatial cache
  (SpatialCacheFiller +5.0 MB, 138 MB live). About 40 of the 67 FRCs made in the 25-min stretch match reboots.
  - PATCH 11 now also empties an idle old director's fast-call FRC when it frees it. Exact: nothing can call that
    predicate any more. Counted in the census line (`fast-call FRCs emptied N`).
  - The spatial cache stays. ai_service never destroys spatial caches, and `_radiant.sim.destroy_spatial_cache` does
    not exist in this build: MT A* chat, 2026-11-19 - no such binding, the string is not in stonehearthd.dll; the
    stock call sits only in a commented-out block. The engine keeps every cache (and its filler job) in a simulation
    map keyed by the filter key for the session. Freeing one would need a native hook, which is not planned. The MT chat's
    `stonehearth_expanded_cacheprobe` counts caches per description and their idle time; a possible opt-in "dormant caches skip
    reconsiders" switch would follow from its numbers. CPU: the Lua sampler cannot see the fill jobs' filter calls
    (job phase). The hook's SpatialCacheFiller timer grows 1.7 -> 3.7 ms/tick at 4x as caches pile up. **PATCH 17**
    (below) makes rebooted directors share one cache per (player, inventory, type) instead.
  - The real cure is fewer reboots. PATCH 14/15/16 count the three stall causes in rzpair.
- **om::Effect +10.4 MB (0.48 MB/min, 28.1 MB live).** An om::Effect lives from EffectTracks:__init
  (`effect_list:add_effect`) to EffectTracks:_cleanup (stop(), or the end of a finite effect with cleanup on finish).
  So the growth is effects that loop or have cleanup switched off, started on long-lived entities and never stopped.
  No log names them. Probe E1 (stonehearth_expanded_hcprobe) counts started / cleaned-up effects per effect path and logs every 300 s
  the paths with the most live ones, with the Lua lines that started them (sampled): `hcprobe: effects live N (...) top:
  <path> live= started= {<source:line>xN}`.

## PATCH 17 `restock_shared_cache` (timing change; on by default (off: `mods.stonehearth.stonehearth_expanded_restock_shared_cache = 0`))
Each RestockDirector registers its restock predicate under `tostring(self)` (`restock_director.lua:59-60`), so every
reboot makes a new immortal native spatial cache with its fill job, a new fast-call FRC and a filter entry. The engine
has no way to destroy a cache (MT A* chat: no `destroy_spatial_cache`). The predicate (`_make_is_restockable_predicate`,
1217-1320) closes over the player id, the inventory and allow_stored only, so every director of one (player,
inventory, type) builds the same filter.
With the switch on, a director takes the key `stonehearth_expanded_restock:<player>:<RESTOCK|INPUT_BIN>:<inventory>` when it first
starts, before ACE's `_ensure_started` creates the cache and the item filter finder. A rebooted director therefore
reuses that cache, its FRC and its filter (`filter_from_key` returns the first function registered for a key).
The MT A* chat checked the engine side: `ItemFilterFinder::Work` (0x17ED920) runs ring queries over what is in the
cache, so a finder on an already-filled cache reports every entry. The new director thus sees the same items, at once
instead of after a fresh fill pass: a timing change, hence opt-in and play test. Two small things remain: the
`tostring(self)` filter entry ACE's `__init` registers before the first start (a table entry and a closure, no cache),
and PATCH 11 no longer empties a shared predicate's FRC (the live director uses it).
Offline (`restock_zombie_cleanup_test.lua` F, real ACE file, a filter registry and cache table that behave like
ai_service's): off = 4 reboots + 1 input-bin director give 5 caches, each with its own predicate; on = 2 caches (one
per type), the same predicate across reboots, no FRC emptied.

## rs4x_200 (run 20261119_183458; 4x, 40 min, defaults + hcprobe + cacheprobe + restock_shared_cache=1; acefix ba7673d)
vs hclong4x_200 (141348, same setup without the shared cache):
- spatialcache 1.77 ms/tick (2.48, -29 %); SpatialCacheFiller instances at the end 906 vs 1,143 (-21 %). 17.70 t/s
  (17.53). starve_on 238 vs 205, inside the run-to-run spread.
- Reboots: 239 "Restock director stuck" in 40 min (~6/min at 4x; 44 in 40 min at 1x). "240 restock directors
  started on a shared cache key" matches. Every 20th start is logged with its key: 9 of 13 are `steam_1`, the save's
  second faction (47 citizens), and 4 are player_1. So the watchdog mostly reboots the second faction's directors.
- Stall counts (patches off, counted): C1 `restock_sync_search` **0**, C4 `restock_full_backpack` **0**, C2
  `restock_uncover` **100-149** (lines at 1 / 50 / 100, all before 18:55, none at 150). So C1 and C4 do not drive the
  reboots on this save at 4x. C2 happens, about 3 per minute early on, fewer later.
- Cache census (cacheprobe, 906 caches at the end, +554 in 40 min). The biggest grower is not restock:
  **"find harvest layer" 43 -> 371 caches in 35 min**, only 39 used in the last 5 min, each keyed by a separate
  function. That is ACE's HarvestField making a new filter closure on every think -> **PATCH 18 below**. Others:
  periodic interaction 203 (flat after start), market stall 47, NearbyItemSearch 25, restock_director 6 (the shared
  key works).
- Effect census (hcprobe E1): live effects 317 -> 1,336 (started 733k, cleaned 731.6k). Top live:
  - `stonehearth:effects:heal:single_target` 345 live of 531 started: a leak, see below;
  - lamps 272 + 139 + 114 + 40 (most cleaned each morning; they follow the number of lit lamps);
  - `tombstone_effect` 132 of 132: one looping effect per grave, i.e. 132 hearthlings died in this 4x run;
  - `stonehearth_ace:effects:combat_heal_strong_effect` 40 of 56: the same heal leak;
  - the caller attribution stopped at radiant's class helper (`radiant/modules/commons.lua:22`); the probe now skips
    it.
- Heal leak: ACE's HealRangedInSight (`ai/actions/combat/execute_heal_action.lua:110`) runs the heal's target effect
  on the target and never stops it. The effect (`heal_single_target.json`; ACE's tome effects likewise) has cubemitter
  tracks with `"loop": true` and an end_time, and radiant's EffectTracks treats any looping generic track as endless
  (`effect_tracks.lua:145-148`: total_duration = nil, no finish timer). So every heal leaves a permanent om::Effect on
  the healed hearthling. Fix next: stop that one effect after its tracks' end times.

## PATCH 18 `harvest_filter_memo` (timing change; on by default (off: `mods.stonehearth.stonehearth_expanded_harvest_filter_memo = 0`))
ACE's HarvestField (its override of stock `ai/actions/harvest_field_action.lua`, start_thinking 20-40) builds a new
filter closure on every think of every farmer for its `find harvest layer` search. Stock used the memoized
`stonehearth:uri_to_filter_fn`; ACE added a harvest-enabled check in a fresh closure. The item finder keys a native
spatial cache (with its fill job) by the filter, and the engine never destroys one. The filter depends on the owner
only: the item's player id and uri, plus its field's `is_harvest_enabled()`, which ACE's `set_harvest_enabled` follows
with a reconsider of the harvestable layer. With the switch on, one filter per owner is registered with
filter_from_key (same body), so a player's farmers share one cache. The same layers pass; the search finds them in the
filled cache at once instead of after a fresh fill: timing, hence opt-in.
Offline `tools\luarun\tests\harvest_filter_memo_test.lua` (real ACE file): 3,000 random items give ACE's answers;
one filter per owner (ACE: a new one per think); a moved function is not applied.

## PATCH 19 `heal_effect_stop` (visual change; opt-in `mods.stonehearth.stonehearth_expanded_heal_effect_stop = 1`)
ACE's two magic heals start the heal's target effect on the healed entity in their impact timer and never keep or stop
it: HealRangedInSight (ACE's override of stock `combat/execute_heal_action.lua`, line 110) and
HealEntityAdjacentWithMagic (`health/heal_entity_adjacent_with_magic_action.lua:51`). The stock target effect
`heal_single_target.json`, and ACE's tome effects such as `combat_heal_strong_effect`, have cubemitter tracks with
`"loop": true` and an end_time. Radiant's EffectTracks treats any looping generic track as endless
(`effect_tracks.lua:145-148`: no finish timer), so every heal left a permanent om::Effect on the healed entity. rs4x_200:
345 of 531 heal:single_target and 40 of 56 combat_heal_strong_effect still live at the end.
With the switch on, right after each heal's `_heal` (the effect was started just before it), the target's endless
effects of that name are stopped once their tracks' latest end time has passed (from the effect JSON, 1.2 s for
heal_single_target; 2 s if it names none). Older ones on that entity go too. Visual only: the particles end at their
end times.
Offline `tools\luarun\tests\heal_effect_stop_test.lua` (real ACE files), both heals:
- ACE's heal still applies;
- only the target's endless effect of that name is stopped, at the JSON's latest end time (1200 ms; 3000 ms for a
  custom tome effect);
- it is not scheduled twice, and one stopped meanwhile is left alone;
- moved functions are not applied.

**Review after rs4xe_200 (2026-11-20).** Final citizens with heal_effect_stop were 14 / 4 / 5 (rs4x3, rs4x3b, rs4xe),
against 61-158 in 5 runs without it. The memory chat pulled it from the play test, and a repeat pair is queued. The
questions were whether stopping by name can hit anything else, and whether a heal effect's end triggers anything. By
the stock and ACE files:
- **Which effects the patch can stop.** Only endless effects (no finish timer) on the healed entity whose name is the
  heal's target effect:
  - `stonehearth:effects:heal:single_target` (the default; also started by heal_town and lucky weather, both as pure
    visuals);
  - `stonehearth_ace:effects:combat_heal_strong_effect` (ACE tomes and scepters).

  No buff, regen, incapacitation or recovery effect uses these names. The in-progress heal effects have their own
  names, and the actions keep and stop those themselves. `glory_wave_spawn` is a titan ward's damage aura, not a heal.
- **What they contain.** Only cubemitter, sound_effect and one_of tracks: no `trigger_effect` (the only track type that
  runs code), no animation, no unit_status, no attach_item.
- **Who waits on them.** Nobody. Both heal actions throw away `run_effect`'s return value (no finished or trigger
  callback). No Lua anywhere checks for them (`has_effect` is used only for hit_stun, idle random effects and
  mechanical revs).
- **What stop() does.** `EffectTracks:stop` -> `_cleanup`: destroys pending trigger timers (none here), removes the
  effect from the effect_list, destroys the finish timer, and removes it from the manager. It does not call the
  finished callback.
- **The heal itself.** ACE's `_heal` runs first and in full: healing, cures, buffs (heal over time would be a buff),
  the cooldown and events. The wrapper passes the same arguments, and no caller uses a result. The healer's next cast
  is gated by `start_cooldown` and the combat cooldown, not by any effect.
- **In rs4xe:** 200-399 effects stopped and no `heal_effect_stop: error` line. Its one script error is client-side mod
  content (`cy_firefly_plus` has no alias `furniture:clay_throne`).

So no code path from this patch to combat or healing was found. The 3-of-3 pattern still needs the repeat pair
(rs4xe2 / rs4xc2), and the patch stays off until then.

**Repeat pair (2026-11-20): out of v1.**
- **The runs.** rs4xe2 (on) fell 205 -> 70 citizens during a goblin + varanus raid with 129-282 servings left, then
  crashed at 39 min. The crash is an engine LuaThread use-after-free: the patch cannot change which AI thread is
  current, so it can't cause it; see docs/stock_bug_guards.md. rs4xc2 (off) starved slowly after the food ran out
  (138 at 40 min).
- **Code, second pass.** A second full read found nothing either: radiant `effects.lua`, `effect_manager.lua`,
  `effect_tracks.lua`, the gamestate timer, and both ACE heal actions.
  - `stop()` only cleans up.
  - `radiant.effects.has_effect` only checks that the JSON exists.
  - The wrapped `_heal` signatures and arguments match ACE's.
- **The base game.** The same collapse happens without the patch:

  | run | build | 25 min | 30 | 35 | 40 |
  |---|---|---|---|---|---|
  | base4x2_200 (`runs\20261120_091124`) | base game | 184 (442 servings) | 167 (384) | 120 (297) | **53 (215)** |
  | `runs\20261119_141348` | ours, no patch | 189 | 160 | 108 | **61** |

  base4x2 had a zilla + magicwolf, entling and goblin stretch. So "the colony dies in fights with food left" does not
  need this patch.
- **The odds.** The split still leans against it: 4 of 4 runs with the patch were lost vs 0 of 6 without. Leaving out
  the contaminated rs4x3, it is 3 of 3 vs 0 of 6, p ~ 0.012.
- **Decision.** It is a visual leak fix: 345 live effects, no CPU or gameplay gain. It stays off and is not part of v1.
  A v2 revisit needs several more interleaved pairs, or a placebo build (same timers, no stop) to separate the timers
  from the stop.

## rs4x3_200 (run 20261119_234332; 4x, 40 min; rs4x setup + harvest_filter_memo=1 + heal_effect_stop=1; CONTAMINATED)
The user pressed town alert during a goblin raid (about 23:50-00:10). Both colonies collapsed, so whole-run averages
compare colony sizes, not fixes. player_1 citizens at the 5-min censuses:

| run | start | ~20 min | end |
|---|---|---|---|
| rs4x | 205 | 191 | 85 (food ran out: 0 servings from 19:10) |
| rs4x3 | 205 | 128 | 14 (341 -> 176 servings still in stock) |

How rs4x3's colony died (hcprobe per-minute blockers): at 23:51-23:52 eating was outranked (41-72 times; 14 and
10 calories gained a minute: the alert). From 00:01, eat plans restarted (RECHOOSE 48-88 a minute) and path loops
(15-30) took over, the known 4x eat-planning squeeze (docs\hunger_combat.md, F1). That was on top of raid deaths with
every citizen drafted. None of the three fixes is in that path: eating uses neither the harvest nor the restock
filters, and heal_effect_stop is visual.
- **Speed:** rs4x3 was slower while its colony was alive (300-600 s: 14.9 vs 18.5 t/s, Lua 41 vs 25 ms/tick:
  the raid with everyone drafted). It was faster once the colony was gone (from 1,800 s: 19.3-19.7 t/s, Lua 6-10
  ms/tick).
- **Memory:** the same in both runs while the colonies were similar (900-1,200 s: 8.50-8.80 GB each). The rs4x
  "+1.9 GB in the last 10 min" (8,701 -> 11,276 MB at 1,200 / 2,400 s) is not growth:
  - From about 1,700 s (rs4x's raid and its starvation crash, 180 -> 85 citizens in 10 min), private memory swings
    0.5-1.7 GB between 10 s samples. The 2,400 s sample (11,276) was a peak; the neighbouring samples were 10,282 and
    10,294, and the 120 s window floor was 9,791.
  - In some samples, commit exceeds the private regions by up to 1.6 GB (1,852-1,925 s and 2,404 s).
  - Regions over 64 MB went from 9 to 16 at the end: big transient blocks. These files cannot name their owner.
  - The real floor rose steadily: 8.33 GB at 600 s, 8.66 at 1,080, 9.38 at 1,800, 9.70 at 2,040-2,400. rs4x3's
    floor was flat at 8.6-8.8 GB from 1,000 s, with ~190 fewer hearthlings. At the late floors, the gap is mostly
    native (regions of 64 MB or less: +780 MB). The Lua slab commit was equal (1,544 vs 1,553 MB).
- **heal_effect_stop works:** rs4x ended with 345 endless heal effects live of 531 started (12 -> 345 over the
  run). rs4x3 ended with 4 live of 256 started. In memory this is small: server Lua objects of a few hundred effects,
  plus their client particle systems (GL buffers 330 vs 276 MB, colony size confounded). It is not the GB item.
- **harvest_filter_memo works:** rs4x's "find harvest layer" caches grew 43 -> 371 (about 8 a minute). rs4x3 has no
  such pile (one memo filter per player). All spatial caches: rs4x 433 -> 906, rs4x3 381 -> 514.
- **Script errors:** the `_ref_counts` one (fixed since: stonehearth_expanded_bugfix `ai_destroyed_task_group`) and
  `game_master_lib.lua:115: root node generate_random_raiding_party not found`. The second comes from a
  destroy_entity encounter starting the next encounter, whose arc names a node that is not there: campaign content.
  It is in 1 of 323 logs and not in our code.
- **For rs4x3b:** read the fixes by their own counters (harvest-layer caches, live heal effects, total caches) and
  compare memory and speed only in windows with similar citizen counts.

## Why nobody does the RESTOCK errands (offline reading, 2026-11-20) and PATCH 20 `restock_probe`
Question from the memory chat: why does no hauler take the full RESTOCK errand table? Is it reachability, priority or
the restock worker count? Read from the ACE / stock files and the rzverify_200 / rzon_200 data. Any fix is opt-in and
goes on the user's play-test list.

What the files and runs show:
- **The loop is not ours.** The "vanilla" runs (ACE without our fixes) reboot at the same rate: hcprobe_vanilla_200
  12 in 11 min, rzon_200 46 in 38 min. The 100 save does it too (jobdiag_100: 19 in 13 min). RESTOCK finishes no
  errand at all: every new director is rebooted at the first watchdog check after 3 game hours (every 2.0 real min at
  1x).
- **Not C1 / C2 / C4.** Counters per 40-min run: restock_sync_search (C1) 0, restock_uncover (C2) under 50,
  restock_full_backpack (C4) under 100. The census shows no stuck search at any reboot.
- **Priority (ACE design).** ACE moves restock out of simple_labor (stock: under work, {0.2, 0.7}) to the top level
  at {0.1, 0.12} (`ai/task_groups/restock_task_group.lua`). The work dispatcher is {0.1, 0.2}, free time
  {0.05, 0.1}, idle 0. So restock sits just above free time, and if priorities scale linearly within their ranges,
  any work with a utility above 0.2 beats every restock errand. A hauler restocks only when it has no work.
- **Worker count.** The errand cap is the restock task group's haul-enabled workers, at least 10
  (`_get_max_errands`, 1109-1115). Haul is on by default for every job (`ace_work_order_component.lua`), and the save's
  settings are unknown. So the 12-15 errands are either at the cap (few haulers) or below it, with generation limited
  by items (the restockable queues are 0 / 0 at every reboot).
- **Errands are held, then dropped.** In rzon_200 the restock Lua is mostly take_errand_to_consider re-scanning the
  table: consider_errand 8.2 s and take_errand_to_consider 3.9 s of sampled time per 40 min. Most of it runs from the
  `errand_available` listener of haulers already waiting (execute_restock_errand_action.lua:71; 16k samples there
  against 2.3k from start_thinking). About 90 % of errand looks stop at the lease check (line 148: 2,015 samples
  against 221 for the validity check on line 151). The lease check itself (line 147, 18k samples) is only costly when
  an executor is set (a native entity comparison). So when a hauler looks, the errand is usually held by another
  hauler. Yet at 40 of 41 reboots none is held, and none ever finishes. Errands are taken in thought and given up
  (each give-up fires `errand_available`, which makes every waiting hauler re-scan), but no hauler runs one to the end.
- **A units bug (stock and ACE).** The action's consider timeout passes `MAX_CONSIDER_DURATION_MS = 30000` to
  `calendar:set_timer`, which takes game SECONDS (calendar_service.lua:270-278). It is 8.3 game hours, longer than the
  watchdog's 3 h, so it never fires. A hauler whose plan never gets ready keeps its errand for as long as it thinks.
  Fixing the units as written would be wrong too: 30 game seconds is ~0.3 real s at 1x on this save (1 game hour =
  34 real s), shorter than a busy server's path searches.

So reachability is the least likely cause (an errand is only made when its item is connected to its storage). Priority
starvation, possibly with a small hauler set, fits best, but the profile cannot count calls. PATCH 20 counts them.

### PATCH 20 `restock_probe` (diagnostic, logging only; opt-in `mods.stonehearth.stonehearth_expanded_restock_probe = 1`)
It wraps eight RestockDirector functions (spans checked) and passes ACE's arguments and results through unchanged.
Every 5 min, per director and player (rebooted directors on their own `old` line), it logs one line
`restock_probe: RESTOCK player_1, last 300 s: ...` with:
- consider calls, with an errand / without; 1 in 8 calls without one (`mods.stonehearth.stonehearth_expanded_restock_probe_sample`)
  is re-checked per errand: leased in thought / started by another hauler, unreachable for this hauler, open;
- distinct takers;
- starts ok / refused, and gave up in thought / after start / not held, each with the real time since the take
  (<0.05 / 0.5 / 5 / 50 s);
- finished (the watchdog's success);
- failed by cause: invalid at consider, consider timeout, restock cancelled, other (storage full);
- the live director's errands (untaken, oldest untaken by first sight), its cap and the task group's workers /
  haul-off workers;
- running totals of finished and started.

How to read it:
| pattern | cause |
|---|---|
| takes common, gave up in thought >> started, finished ~0 | priority (or the plan never gets ready: the time since the take tells which) |
| none common, mostly "unreachable" | reachability |
| few takers, cap = errands now, few workers with haul on | worker count |

Offline `tools\luarun\tests\restock_probe_test.lua` (real ACE restock_director.lua, both Lua DLLs):
- off by default, nothing wrapped;
- 300 random sequences (5,356 takes, 1,832 starts, 1,841 give-ups, 1,801 finishes, 1,756 marks, 1,872 fullness
  events) give identical results, errand tables and events with and without the probe. Two mutations (dropping the
  score, skipping a mark) fail it;
- a scripted sequence gives the exact counters in the report, including the old line and the next window;
- a moved ACE function is not applied.

Possible fixes, depending on the probe (all opt-in, play test):
- priority: restock back under work, or a higher top-level range (this reverses an ACE design choice);
- watchdog: don't reboot a director that has errands nobody takes, since a reboot only rebuilds the same errands. That
  also ends the zombie stream (PATCH 11) and the reboot's inventory reload (`_ensure_started` re-adds every item in a
  container, and the queues are refilled; not measured separately);
- the consider timeout: a real 30-60 s, not 30 game seconds.

Side finding, not reboot-related: each live director's `stonehearth:lease_released` listener (restock_director.lua:
345-350) runs on every reservation lease released anywhere in the game: 2.4 s of sampled Lua per 40 min in rzon_200
(the hottest restock function after the consider loop).

### rprobe_200 result (runs\20261120_040838; 200 save, 1x, 15 min, today's main, probe on)
**player_1's restocking works; the director ACE keeps rebooting is another faction's.**
- player_1's RESTOCK director was never rebooted (no `old` line).
  - It started 594 errands and finished 124 in 15 min, with 21-67 errands at a time.
  - Its cap is 203 (206 restock workers, 3 with haul off), so the worker count is not the limit.
- player_1's INPUT_BIN started 52 and finished 19; it was rebooted at least once.
- The 7 RESTOCK reboots of this run (20-21 per 40 min before) do not match player_1's director. Their census is
  12-13 untaken errands, 0 taken, 7 storages and 100-200 reconsider items.
  - They are another faction's director: it has storages and items, but no hauler ever looked at its errands (the
    probe, which registers a director at its first call, saw none).
  - The reboot census now names the player (PATCH 11 log: `..., nearby search none, player <id>`), so the next run
    says which faction.
- So priority, reachability and the worker count are not why "nobody does the RESTOCK errands": player_1's haulers do
  them. The earlier reading took the rebooted director for player_1's.

**What the probe does show for player_1 (per 5-min window):**
- **Contention:** 116-163k considers (~450 a second) for 2.5-4.3k errands handed out. A re-checked consider finds
  all ~25 errands leased: in thought (~10) or started (~15). Each give-up fires `errand_available`, which makes every
  waiting hauler re-scan.
- **Starts that do not finish:** of 594 starts, 124 finished and 452 were given up after the start. The hauler
  started restocking when it had nothing better, and higher work (ACE's top-level 0.10-0.12 range) then took over.
- **Given up in thought:** 472-799, mostly 0.05-5 s after the take. "Not held" give-ups: 2.2-6.1k (a hauler gives up
  an errand that another hauler took over after the 1 s consider lease expired).
- **Failed:** invalid at consider 250-746; consider timeout 0 (as expected: 8.3 game hours); restock cancelled 0.

**INPUT_BIN watchdog misfire.** player_1's INPUT_BIN keeps ~2,760 items in its reconsider set (items that no input bin
takes). `has_items_in_queue` counts the reconsider and failed sets (restock_director.lua:310-313), so 3 quiet game
hours without one input-bin delivery is enough for a reboot.

**Opt-in candidate (gameplay, play test).** Don't let ACE's watchdog reboot a director whose main queues are empty
(only reconsider / failed items), or none of whose errands anyone considered in the last 3 game hours. A reboot
there rebuilds the same errands. Each reboot otherwise leaves a zombie that stays non-idle (0.3-0.6 MB) and costs an
inventory reload. That is 15 reboots per 15 min at 1x here, and 240 per 40 min in rs4x3b at 4x.

## PATCH 22 `restock_watchdog_quiet` (gameplay; on by default (off: `mods.stonehearth.stonehearth_expanded_restock_watchdog_quiet = 0`); play test)
The candidate above, built (memory chat's go-ahead, 2026-11-20).

ACE's watchdog (`ace_inventory.lua:169-189`) asks `director:has_items_in_queue()` and reboots when the answer is yes
and nothing has succeeded for 3 game hours. Nothing else calls `has_items_in_queue` (only ACE's and stock's
watchdogs). With the switch on, that answer becomes "no", and ACE skips the reboot, when ACE would reboot and either:
- **a) still working:** both main queues are empty, and the director has an errand, a failed-item requeue timer, an
  errand timer or a running nearby-item search. So its reconsider items come back on their own; this is the INPUT_BIN
  case.
- **b) unasked:** it has errands, and no hauler has asked it for one (`take_errand_to_consider`, stamped per director)
  for 3 game hours. This is the other faction's RESTOCK case.

ACE still reboots a wedged director: one with main-queue items but no errand, one with nothing left that could run,
or one holding a finished search (catalogue C1). Each skip is logged, the 1st and every 20th per reason:
`restock_watchdog_quiet: <type> director of <player> not rebooted (<reason>); N times for this reason`.

What to look for in a play test:
- that player_1's input bins still fill;
- that no director stays stuck. A stuck one shows no finishes in `restock_probe` lines over many windows, while the
  watchdog stays silent.

Expected effect: of rprobe's 15 reboots in 15 min at 1x, the other faction's RESTOCK (7) and most INPUT_BIN ones (8)
go. With them go their non-idle zombies (0.3-0.6 MB each) and inventory reloads; rs4x3b had 240 reboots in 40 min at 4x.

Offline `tools\luarun\tests\restock_watchdog_quiet_test.lua` (real ACE `restock_director.lua` and ACE's real watchdog
from `ace_inventory.lua`, both Lua DLLs). Every case fires the watchdog after 3 game hours without a success:
- off by default, and ACE reboots;
- errands nobody asked for: kept;
- a hauler asked 0.6 h ago: rebooted;
- main queues empty with a requeue timer: kept;
- wedged: rebooted;
- a finished stored search: rebooted; a running one: kept;
- main-queue items and no errand: rebooted;
- a success within 3 h, or nothing queued: ACE's answer, patch silent;
- `take_errand_to_consider` passes arguments and results through;
- works together with PATCH 20;
- a moved function is not applied.
Two mutations (never skip / always skip) fail it.

### rs4xc_200 reboot census by player (runs\20261120_051646; 4x, 40 min, today's main, PATCH 11 names the player)
| player / director | reboots | errands taken (all reboots) | untaken per reboot | main queues empty | reconsider items per reboot |
|---|---|---|---|---|---|
| steam_1 RESTOCK | 74 | 0 | 11.9 | 71 | 166 |
| steam_1 INPUT_BIN | 74 | 0 | 1.0 | 68 | 2,281 |
| goblins RESTOCK | 29 | 0 | 10.6 | 7 | 1 |
| cy_enclave_1 / _3 RESTOCK | 8 / 7 | 0 | 0.2-0.3 | 14 | 0-1 |
| player_1 INPUT_BIN | 55 | 47 | 0.0 | 50 | 2,372 |
| player_1 RESTOCK | 9 | 66 | 0.1 | 6 | 334 |

254 reboots: 225 old directors are still in memory at the end, and only 36 were freed (they are not idle while they hold
errands).
- **steam_1 is the faction from rprobe.** Its directors have player_1-sized inventories (2,281 reconsider items in
  INPUT_BIN), but no hauler ever takes an errand. It is most likely a second player of the save who is not in the game,
  so nothing ever restocks for them. With goblins and the two cy_enclave factions, that is 192 of the 254 reboots.
- **PATCH 22** would keep ~230 of the 254:
  - every steam_1 and goblins reboot (errands nobody asks for);
  - player_1's INPUT_BIN ones with empty main queues and a requeue timer;
  - player_1's RESTOCK ones with errands still held;
  - most cy_enclave ones.

  Its zombies (0.3-0.6 MB each, ~225 here) would mostly not happen: roughly 70-135 MB less per 40 min at 4x. It is
  still a gameplay change (the absent faction's directors keep their state instead of being rebuilt), so it waits for
  the play test.
