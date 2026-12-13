# Action-aborting script errors from the AOC README list: which happen to us (2026-11-19)

Source of the list: `docs\aoc_vanilla_bugs.md` (AOC 0.97.1 README in our words; no AOC code read). Top-10 #5 and #9.
Checked against our own logs: every `stonehearth.log` under `C:\Dev\StonehearthPerf\runs\` (198 logs: benchmarks since
2026-11-16 and both builder play tests) plus the dev copy's current log; 655 script-error blocks in all, grouped by message
and first Lua frame. The Steam game's own `stonehearth.log` (2026-11-15) ran with AOC installed, which already patches
these, so it says nothing. ACE checked in the workshop smod the game loads (1577375188), not the older unpacked copy.

| item | in our logs | code check | verdict |
|---|---|---|---|
| V-1122 effect missing from the rig (vanilla radiant) | **1 time = 3 errors, 1 of 198 logs** (run 20261118_225351, 23:06:13, server: cy_pet_expansion alligator pet, `sit_on_ground` effect not in its rig; via `sit_on_ground_action` -> `run_effect_action`) | radiant `effect_tracks.lua:38-41`: load_json reports the missing file, `effect_manager.lua:77` verify reports again, then `effect.tracks` on nil throws; the effect was already added to the entity's effect list (line 20) and is never removed | **real** -> guard `missing_effect` (stonehearth_expanded_bugfix, below) |
| V-1187 promotion with an empty talisman string (ACE) | 0 | ACE `ace_job_component.lua` `_drop_talisman`: `talisman_uri = current_talisman_uri or old_job_json.talisman_uri`, an empty string passes `if talisman_uri` and `spawn_items({[''] = 1})` would throw inside demote. But no job in the base game, ACE, the dev copy's mods or any of the 55 workshop smods has `"talisman_uri": ""`, and `current_talisman_uri` is always a real uri | not reachable with the installed content; no guard |
| V-1127 farmer without a world position (vanilla + engine) | 0 | harvest goes through the standard compound actions (ACE `harvest_field_action.lua` override); needs a farmer outside the world while harvesting | not seen; no guard |
| V-1189 loot-table entry without items (vanilla) | 0 | `loot_table.lua:132` `pairs(data.items)` would throw on an entry without `items` | not seen; no guard (would need a scan of every installed loot table) |
| V-111 ACE is_multiplayer after the presence component is gone (in-game load) | **2 of 2 in-game loads** (ingameload2_200, run 20261119_115357, 2026-11-19): `ace_presence_service.lua:5` via `ace_storage_component.lua:713` `_consider_marking_changed` <- `remove_item` (storage destroy, inventory remove), each followed by the engine's native echo "c++ exception: lua runtime error" (no frame; the same echo follows other Lua errors raised under a C++ call in 20 earlier logs) | ACE `is_multiplayer` (ace_presence_service.lua:3-6) indexes `get_component('stonehearth:presence')` without a check | **real** -> guard `presence_teardown` (stonehearth_expanded_acefix PATCH 9, below) |
| V-111_collect / V-807 (ACE) | 0 in 2 in-game loads | | not seen; no guard |
| V-1156 saved timer of a controller that was not restored (radiant) | 0 in 2 in-game loads ("zombie" never logged) | | not seen; no guard |
| V-469 building removed while the client waits for terrain (client) | 0 in 2 in-game loads | | not seen; no guard |

Other script errors in the logs, not on the list: 210 `storage_component` "No inventory found" asserts + 83 AI CHECK
cascades (2 runs each), 15 `set_think_output() multiple times` CHECKs (15 runs; the base/ACE race diagnosed earlier),
8 `cy_firefly_plus` missing alias `furniture:clay_throne` (client thought bubbles), and a block of "service is nil"
errors from four load-profiling runs (2026-11-18 10:46-10:57) whose startup broke at our then-patched `material.lua`
(`util.keys(nil)` in catalog init); later runs do not show it.

## Guard `missing_effect` (new baked mod `stonehearth_expanded_bugfix`, stock code only)
`mods\stonehearth_expanded_bugfix\stonehearth_expanded_bugfix_server.lua`, baked as `stonehearth/stonehearth_expanded/bugfix_server.lua` (`patches\smod_add.txt`,
loaded by the patched `stonehearth_server.lua` with aifix / tracefix / buildfix). Replaces radiant
`EffectTracks:__init` (`effect_tracks.lua:16-191`, span-checked) with: the first time an effect path is used, check it
quietly with `radiant.resources.load_json(path, true, false)` (for an existing file this caches the same table stock's own
`load_json(path)` then gets) and remember the answer. Existing effect: stock `__init`, unchanged. Missing effect: no
errors, no effect-list entry, a 1 s finish timer that does what stock's does (finished callback, cleanup, removed from the
manager) - 1 s as stock's own fallback for a missing animation inside an effect (`effect_tracks.lua:56-63`, so the AI does
not loop); one log line per missing path. Behaviour change only where stock threw: the calling action now finishes after a
1 s pause instead of aborting with three errors. Switch `mods.stonehearth_expanded_bugfix.missing_effect = false`; stands down with AOC.
In game, the first effect played logs `stonehearth_expanded_bugfix: missing_effect: patched code is running`, which also proves the
patched class is the one the game uses.

Offline `tools\luarun\tests\missing_effect_test.lua` (real radiant effect_manager.lua + effect_tracks.lua, both Lua DLLs):
200 random sequences x 400 steps with every track type (animation with and without its file, sound, trigger, light,
generic, looping), args, stops and time: stock and patched event logs identical; missing effects: stock 2 reported errors +
throw + entry left, patched 0 errors, no entry, finished at exactly 1000 ms, stop() works, one log line per path; mixed
sequences 0 errors; off / AOC / moved function -> not applied.

## Guard `presence_teardown` (stonehearth_expanded_acefix PATCH 9, ACE, error path only; 2026-11-19)
In-game load test ingameload2_200 (run `20261119_115357`; `tools\ingame_load.ps1`, the save loaded twice from inside the
game; the load menu's mods check answered `different_mods` and opened its dialog, so both loads went through the tool's
direct `radiant:client:load_game` fallback - the same call the dialog's "continue anyway" button makes, stock
`load_match_mods.js:143-153`). Three script errors per load:
1. ACE `ace_presence_service.lua:5` "attempt to index local 'presence' (a nil value)" in `is_multiplayer`, asked by ACE
   storage (`_consider_marking_changed`) while the old world's storages and inventory are destroyed = AOC V-111.
2. "c++ exception: lua runtime error", no frame: the engine's echo of error 1 (load 1: the same timestamp; load 2: 0.5 s
   later with nothing logged between). The same echo directly follows other Lua errors raised under a C++ call in 20
   earlier logs (AI CHECKs, town.lua). Expected to go with 1.
3. Workshop mod Citizen Equipment Manager (3816688239) `equipment_policy.lua:299` `available_item`: `get_id()` on an
   item already destroyed in the teardown ("invalid reference in native get_id"). Third-party; not ours, no fix.
The fix replaces ACE's `is_multiplayer` (span 3-6 checked) with the same lookup plus a check: when there is no presence
entity, it is invalid, or it has no presence component (ACE would raise), it answers the last value it answered in this
session, or false (a new presence component starts with `is_multiplayer = false`, stock `presence_component.lua:8`: the
single-player answer), and logs it once (`presence_teardown: is_multiplayer asked without a presence component`).
Otherwise it returns ACE's value. Offline `tools\luarun\tests\presence_teardown_test.lua` (real workshop ACE file mixed
into a fake stock service, both Lua DLLs): 2,000 random states identical to ACE; component gone / entity invalid / no
entity / no `_sv` / never answered: ACE raises, the guard answers the last value or false, one log line; moved function ->
not applied. In-game check: the next in-game load run should show errors 1 and 2 gone and the log line once per load.

## Guard `cooldown_stall` (stonehearth_expanded_bugfix, stock code only; ON by default, gameplay: play test first; 2026-11-19)
Our hunger / combat catalogue B4 (`docs\hunger_combat.md` 3.2, 8.2). Stock `wait_for_global_attack_cooldown_action.lua:12-34`
waits for a unit's global attack recovery with a combat timer of the time left. When that timer fires while the
cooldown has not quite ended, stock logs "Aborting attack. Global_attack_recovery on X still not expired." and sets no
think output: the attack chain stays unready until something else makes the unit re-think. The error line is in every
run we checked (5-22 per run). hclong_200 (run `20261119_131954`, 1x, 40 min) measured the effect with the probe: 4
stalls, the timer 0.05 game s early, one archer standing 78.6 s. With `mods.stonehearth_expanded_bugfix.cooldown_stall = true` that path
re-arms the same timer for the time left (+ stock's epsilon) and sets the think output once the cooldown has ended,
as stock does when the timer is on time. A cooldown that something extended is waited out the same way. On-time timers
take stock's path unchanged. Log: `cooldown_stall: the recovery timer fired before the cooldown ended; waiting the rest
(N times)` (first, then every 100th). Applies only to the stock function (spans 12-34 and 36-41 checked); stands down
with AOC. Offline `tools\luarun\tests\cooldown_stall_test.lua` (real stock action file, both Lua DLLs): 2,000 on-time /
late waits identical to stock (same set_timer calls, same think output); early fire: stock stalls, patched re-arms for
exactly the time left and becomes ready; several early fires; extended cooldown; stop_thinking destroys the re-armed
timer; off by default / AOC / moved -> not applied. Not a default: units on both sides (player and enemies) attack again
instead of standing, which changes
fights (a play-test item).

## Guard `death_effect_unplaced` (stonehearth_expanded_bugfix, stock code only; default on, error path only; 2026-11-19)
Seen once in 322 logs: hcpar4x2_200 (run `20261119_225946`, 4x, 23:17:50), "No matching overload found" in
`get_standable_point`, from radiant `terrain.lua:78` `place_entity`, from stock `run_death_effect_action.lua:12`. ACE
does not override this file. The death action is stock `death_action.lua` (ACE's override has the same steps) ->
`stonehearth:die` (`die_citizen`: death effect, then memorialize; `die_generic`: death effect only) -> `kill_entity`.
`RunDeathEffect:run` (lines 8-20) makes a transient proxy entity first and then places it at the dying unit's world
grid location. A unit that dies while it is outside the world (no parent) has no location, so the place call throws.
What stock does then: the error unwinds the AI thread to `ai_component.lua`'s loop (533-621). That loop sleeps while
the unit is not in the world (539-543). When the unit is back, the death action is ready at once (health <= 0) and
the death plays out normally. So the error itself changes nothing for the game, but the proxy is never placed and
never destroyed: one leaked entity per such death, plus the error report.
The guard: when the location is nil, make no proxy and abort the action with `ai:abort`. That is the stock way an
action gives up, as in `bump_against_entity_action.lua:20` ("no longer in world"). The AI unwinds and waits for the
world as before. A plain `return` would not be exact: the die chain would go on outside the world.
`memorialize_death_action.lua:32` would throw on the same nil location after making a tombstone, and `die_generic`
would kill the unit at once instead of when it is back. With the unit in the world, stock's `run` is called unchanged
(one extra location read first). Log: `death_effect_unplaced: <entity> died outside the world; no death effect proxy,
the death waits until it is back (N times)` (first, then every 100th). Applies only to the stock function (span 8-20
checked); stands down with AOC; off with `mods.stonehearth_expanded_bugfix.death_effect_unplaced = false`.
Offline `tools\luarun\tests\death_effect_unplaced_test.lua` (real stock action file, both Lua DLLs):
- 1,000 deaths in the world give the same calls in the same order as stock: create the proxy, place it, run
  `stonehearth:effects:death`, destroy the proxy when the effect finishes.
- Outside the world, stock throws after making a proxy it leaks; the patch makes no entity and aborts, with one log line
  for the 1st and every 100th death.
- Back in the world, the patch acts as stock.
- Switched off, with AOC, or with the stock function moved, the patch is not applied.
In-game check: the error block should be gone and the log line should show instead. The run that saw the error, or
any 4x run with deaths, can show it; it is rare (1 of 322 logs).
Checked and ruled out, the same pattern one level down: radiant `entities.lua:106-122` `_run_kill_effect` (the effect
an entity's `stonehearth:on_destroy` entity data names, run when it is killed) also makes its proxy before it checks the
location. It would leak only when that location is nil. The location there is `get_location_aligned` (`entities.lua:405-410`),
which is `mob:get_grid_location()`: the position relative to the parent, not the world position. So an entity killed
outside the world still has one, and the effect plays at that position; the proxy is destroyed when the effect ends.
It is nil only for an entity without a mob component. The 14 base game and ACE files with `stonehearth:on_destroy` are
all world objects with a mob: trees, the destructible-object mixin, the rabbit statue, three ACE traps, the undead crypt
and seven ACE door / gate mixins. No guard.

## Guard `ai_destroyed_task_group` (stonehearth_expanded_bugfix, stock code only; default on, error path only; 2026-11-20)
Seen once, live in rs4x3_200 (4x, goblin raid, town alert on; dev copy log 00:09:23, 2026-11-20); in none of the 322
run logs before it. Error: `ai_component.lua:267: attempt to index field '_ref_counts' (a nil value)` in
`remove_personal_task_group`. Then the engine's native echo `c++ exception: lua runtime error` in `[C] destroy`.
The chain:
- ACE `kill_entity.lua:41` -> `ace_entities` `kill_entity` -> `destroy_entity`;
- -> the engine destroys the entity's components one by one;
- -> the buffs component's destroy (stock `buffs_component.lua:36`, via ACE's wrapper) -> `remove_buff` -> buff
  destroy (stock `buff.lua:118`) -> `_destroy_injected_ai` (`buff.lua:294`);
- -> `AiInjector:destroy` (`ai_injector.lua:101-130`, line 119) -> `AIComponent:remove_personal_task_group`
  (`ai_component.lua:266-276`).

The AI component had been destroyed already: `AIComponent:destroy` (158-218) sets `_ref_counts = nil` (200-202), and
`remove_personal_task_group` calls `self._ref_counts:dec_ref(uri)` first. What the error cost:
- The rest of that injector's destroy did not run (its observers and components were not removed).
- Through the native echo, the rest of the buffs component's destroy did not run either: the remaining buffs, with
  their timers, listeners and injected AI, were not destroyed.

The guard: with the AI component destroyed (`_ref_counts` nil), the call returns. There are no counts left to drop, and
stock reaches nothing after that dec_ref on this path either. The personal task group stays as stock leaves it:
destroying it from here would call into components that are already gone. Everything after it then runs as in a
normal destroy. With the component alive, stock's function runs unchanged.

The other dec_ref (`remove_action`, line 323) needs no guard: it returns first when `_action_index` is nil (313-316),
and destroy clears that too (`_terminate_thread`, 669-671). The observers component that runs next is safe: its
`ReferenceCounter:destroy()` does nothing (`reference_counter.lua:7-8`). ACE does not override either AI component
function (its `ace_ai_component.lua` only replaces `set_status_text_key` and adds suspend / continue).
Log: `ai_destroyed_task_group: task group <uri> removed from <entity> after its AI component was destroyed; nothing to
do (N times)` (first, then every 100th). Applies only to the stock functions (spans 158-218 and 266-276 checked);
stands down with AOC; off with `mods.stonehearth_expanded_bugfix.ai_destroyed_task_group = false`.

Offline `tools\luarun\tests\ai_destroyed_task_group_test.lua` (real stock `ai_component.lua`, `ai_injector.lua`,
`reference_counter.lua`, both Lua DLLs):
- 2,000 random sequences on a live component (two injectors with overlapping task groups, plus direct add / remove
  calls) give the same task group calls and counts as stock: 11,886 instantiated, 6,156 destroyed.
- In the rs4x3 order (AI component destroyed, then the injector), stock throws at line 267 and removes nothing more.
  The patch returns, removes the injector's observers and components, makes no task group call, and logs the 1st and
  every 100th.
- Switched off, with AOC, or with the stock function moved, the patch is not applied.

**It never applied in ACE games (found in rs4x3b, 2026-11-20), fixed by an ACE copy in stonehearth_expanded_acefix (PATCH 21).**
- valid_100, valid_200, jobdiag2_100 and rs4x3b_200 all log `ai_destroyed_task_group: NOT applied (AIComponent is not
  the stock one ...)`.
- The reason is ACE's class library (`stonehearth_ace/radiant/lib/unclasslib.lua:88, 285-295`). It stores a class's own
  `destroy` as `__user_destroy` and answers `AIComponent.destroy` with its own wrapper, which calls the base classes
  and then `__user_destroy`. So the span check of `AIComponent.destroy` cannot match with ACE.
- The offline test above built the class with a plain class helper and missed this. "ACE does not override either
  function" was true; ACE's class library wraps every class's `destroy`.
- Per the ACE-only-in-acefix rule, bugfix stays as it is (stock games). acefix PATCH 21 `ai_destroyed_task_group` is
  the same guard, checking `__user_destroy` (158-218) and `remove_personal_task_group` (266-276). It stands down
  without ACE's class library, with AOC, or when another guard already wraps the function. Off with
  `mods.stonehearth.stonehearth_expanded_ai_destroyed_task_group = 0`.
- Offline `tools\luarun\tests\ai_destroyed_task_group_ace_test.lua` loads ACE's real unclasslib.lua, with the stock
  files under it (both Lua DLLs):
  - bugfix stands down there (as in game) and acefix applies;
  - the 2,000 random sequences are identical to stock;
  - in the rs4x3 order, stock throws at 267 inside the injector's `__user_destroy`, and the patch finishes the
    injector's destroy;
  - off / AOC / no ACE class library (where bugfix applies instead) / already wrapped / moved are not applied.

In-game check: the error pair should be gone and the log line should show instead. It needs a death during a raid
with an AI-injecting buff, such as the run that saw it.
Not covered (stock behaviour, unchanged): the personal task group of such an entity is never destroyed (its datastore
and the worker reference stay). This happens whenever the AI component is destroyed before a buff that injected a task
group. Error-free in stock, so not seen in logs; a possible memory follow-up.

- **ACE games (pre-beta review #11, 2026-11-22):** this stock guard never applies in an ACE game: ACE's class library
  wraps `destroy` (see the audit below), so its span check fails and it stands down; there the error is covered only by
  stonehearth_expanded_ace PATCH 21 `ai_destroyed_task_group`. Disabling stonehearth_expanded_ace in an ACE game therefore
  brings the `_ref_counts` error back. Known and by design (ACE fixes live only in that mod); nothing to change.

## Guard `animal_despawn` (stonehearth_expanded_bugfix, stock code only; ON by default, gameplay: play test first; 2026-11-21)
Leftover animals; design and every detail in `docs\animal_despawn.md` (user's request, their mod `hunting_for_all_v2` as
the reference). `mods.stonehearth_expanded_bugfix.animal_despawn = true` turns on four parts (each with its own
`animal_despawn_<part>` switch, default on under the master switch): `hunt` tags game-master hunt animals (npc
`animals`: NA hunting, ACE's additions, the hunter mod) with stock `despawn:after_day` at spawn (stock leaves them for
good); `trap` tags a critter freed from a trap with the plain `despawn` (stock frees it untagged); `pet` makes
`convert_to_pet` drop both despawn buffs (stock keeps the plain one, so a re-tamed pet or a critter caught after a load
vanished); `guard` keeps the stock despawn action off pets, pasture-tagged, trapped / carried and fighting animals.
Old saves: `animal_despawn_old_saves` (on by default since 2026-11-22, user; `= false` reports only) tags the leftovers already there. `animal_despawn_census =
<game hours>` logs a count. Applied at file load (before ACE wraps two of the functions); spans checked; stands down
with AOC. Offline `tools\luarun\tests\animal_despawn_test.lua` (real stock files, both Lua DLLs).
**Settings row since 2026-12-04** (user: "should be a toggle too"): Settings > Gameplay > "Leftover animals leave", On /
Off, default On (`defaults.json` `animal_despawn: true`), saved under the same key `mods.stonehearth_expanded_bugfix.
animal_despawn` (a hand-written value is the same setting). The parts now go in at load whatever the switch says and
the tagging wrappers read it live, so the toggle applies at once (off = no new tags; the pet clean-up and the guard
stay on for animals already tagged, review 2026-12-04); the old-save clean-up runs at a load with it on. Details:
`docs\animal_despawn.md` section 5.

## Guard `jungle_day_restore` (stonehearth_expanded_bugfix, stock code only; ON by default, gameplay: play test first; 2026-11-21)
Dev-comment #6 (`docs\dev_comment_bugs.md`). Stock `jungle_day_buff.lua:3-13` divides the current weather state's
`plant_growth_time_multiplier` by 3. The buff is persistent, and on load stock's `Buff:restore` sets `_is_restore` and
calls the script's `on_buff_added` again, while the weather state saved the divided value. So every load during a
Jungle Day sped crops up 3x more (3x, 9x, 27x). With `mods.stonehearth_expanded_bugfix.jungle_day_restore = true`, a restore skips
the divide; it still sends stock's growth-rate event. A first add runs stock unchanged. ACE (Workshop 0.9.6.21b)
changes none of the files involved. Old saves: nothing is written; a save that is already sped up recovers by itself
at the next weather change (a new weather state reads its JSON), so no repair is needed. A Jungle Day two days running
only renews the buff, so the second day gets no bonus (stock): that is `jungle_day_repeat` (below). Offline
`tools\luarun\tests\jungle_day_restore_test.lua`: the real stock `buff.lua` add / restore path with the real script,
both Lua DLLs; the `always_divide` mutation fails it.

## Guard `gift_letter_expiry` (stonehearth_expanded_bugfix stock part + stonehearth_expanded_ace PATCH 39; ON by default, gameplay; 2026-11-21)
Dev-comment #5. One key, `mods.stonehearth_expanded_bugfix.gift_letter_expiry = true`, turns on both parts.
- **Stock part.** A gift letter (donation-dialog encounter) with an `expiration_timeout` that the player leaves
  unopened: stock `bulletin.lua:150-155` removes it when the timer fires, and the encounter's
  `_destroy_bulletin` (`trigger_next_encounter`) never runs, so the next step is lost. Now, after stock's removal, a
  donation-dialog encounter that still holds that bulletin runs its own stock `_destroy_bulletin` on the next game loop:
  the removal inside is a no-op, and the next step happens once. This part runs in stock games only; with ACE in the
  mod list it stands down.
- **ACE part (PATCH 39).** ACE already fixes the stock bug through an event and a listener. But that listener lives only
  in `start()`, so a load drops it. PATCH 39 makes the same listener again in the encounter's `activate()` when it still
  holds its bulletin.
- **Saves.** Nothing is written. A letter that already expired in an older save left its quest step waiting; that is
  `gift_letter_expired_repair` (below, its own switch; the user said "build it, opt-in", decision 16; on by default since 2026-11-22, user: every fix on).
- **Offline test.** `tools\luarun\tests\gift_letter_expiry_test.lua`: real stock `bulletin.lua` and
  `donation_dialog_encounter.lua`, real Workshop ACE `ace_bulletin.lua` and `ace_donation_dialog_encounter.lua`, both
  Lua DLLs. It covers accept, expire, expire after a load, other bulletins, and both apply orders against ACE (always
  exactly one next step). The `stock_no_call` and `ace_no_relisten` mutations fail it.
- **In-game check (both guards).** `tools\devfix_game_test.ps1` runs two launches with the dev probe
  `mods\stonehearth_expanded_devfixprobe` (deployed for the run only). The setup launch puts a Jungle Day on the hearth, posts a real
  gift letter with a 4 h expiry, pauses and saves as a probe save. The check launch loads that save, reads the
  multiplier, and lets the letter expire. `-Baseline` first shows both bugs with the switches off. An ACE game, so the
  stock part of `gift_letter_expiry` is covered offline only. The probe's own offline test is
  `tools\luarun\tests\devfixprobe_test.lua`.
- **First in-game run** (`runs\_devfix\20261121_210644`, main c729229, 100 save, `-Baseline`):
  - **`jungle_day_restore`: PASS.** With the switch off, the load divided again (1/3 -> 1/9). With it on, the
    multiplier stayed at 1/3 under the same weather, and the restore line was logged. The one FAIL there was the
    script's own check: `has_buff` reads `nil` (no buffs component yet) where the script wanted `false`. Fixed.
  - **`gift_letter_expiry`: FAIL.** PATCH 39 stood down in game ("not ACE 0.9.6.21b's"). ACE's class library
    (`stonehearth_ace/radiant/lib/unclasslib.lua:83-89, 284-295`) keeps a class's own `destroy` as `__user_destroy`
    and puts its wrapper at `Class.destroy`, and PATCH 39 read `Class.destroy`. The offline test missed it because
    its classes kept `destroy` in place. The fix: PATCH 39 reads `__user_destroy` first, as PATCH 21 does. The test now
    emulates the class library in ACE games, covers a plain class (A8), and has an `old_destroy_check` mutation that
    fails it. The baseline matched the bug: the letter expired after the load and nothing moved on.
- **Second in-game run** (`runs\_devfix\20261121_223448`, main b78d589, 100 save, switches on, no baseline):
  - **`jungle_day_restore`: PASS** again (the multiplier stayed at 1/3 after the load; restore logged once).
  - **`gift_letter_expiry`: FAIL** again, with the `__user_destroy` fix in place: PATCH 39 still stood down at
    the same check on both boots, so the letter that expired after the load did not move on (0 next-step lines).
    The cause is not found yet. Offline, a build like the game's passes both checks: ACE's real class library,
    the stock file, ACE's patch and `radiant.mixin`. The Workshop `.smod` copies of the patch file and of
    `unclasslib.lua` match the test copies, ACE's monkey patching runs first, nothing else in our mods or the cy_*
    mods touches the class, and PATCH 65 span-checks an ACE monkey-patch file the same way and applies in game. The
    refusal now names what it found (`found start <source:lines>, __user_destroy ..., destroy ...`), so the next run
    shows which check fails and why.
- **Gift diag run** (`runs\_devfix\giftdiag_20261121_225300`, main aaf0c42, one launch of the 100 save, only
  `gift_letter_expiry` on). The cause is **The Hunter** (Workshop 2232330782, by DaniAngione, depends on ACE):
  - The title-screen boot refused with `found start @hunter/monkey_patches/hunter_donation_dialog_encounter.lua:7-127`
    (`__user_destroy` was ACE's 117-124, as expected). The save-load boot applied and re-made the listener of a letter
    pending in the 100 save.
  - Hunter mixes its own `start` into the class at the same `stonehearth_ace:server:required_loaded` as PATCH 39, always
    after ACE's patching. So Hunter's start is the live one, and whether PATCH 39 sees ACE's or Hunter's start depends
    on the listeners' hash order, boot by boot.
  - Hunter's start is stock's start with its own loot handling. It makes **no** expiry listener (ACE's `:75-77`), so in
    a game with Hunter, ACE's fix for #5 is gone even without a load.
  - Fix (PATCH 39, same key): either start is accepted. Which one is live is settled at the first encounter's
    `activate`, after every mod's patching. With Hunter's start live, the same listener is made right after it, for a
    letter with an expiry only, as ACE's start does. The activate part (after a load) is unchanged.
  - Log: `The Hunter's start is the live one ...` once, then `a new gift letter with an expiry got ACE's expiry
    listener after The Hunter's start (N times)`.
  - Test: `gift_letter_expiry_test.lua` H1-H6 on the real Workshop Hunter file, with Hunter mixed in before and after
    PATCH 39; mutations `hunter_refused` and `no_hunter_listen`. The test now takes Hunter's file as its 5th argument.
- **ACE's own slip, fixed under the same key** (2026-11-21). `ace_donation_dialog_encounter.lua:116` keeps
  `DonationDialogEncounter.destroy` as `_ace_old_destroy` when its file loads. In an ACE game that is the class library's
  wrapper (`unclasslib.lua:285-295`), not stock's destroy (`:168-175`). So ACE's destroy calls a wrapper that returns at
  once (`__destroyed` is already set), stock's destroy never runs, and a letter still pending when its encounter is
  destroyed stays on the board.
  - With the switch on, and only when `_ace_old_destroy` is that wrapper, PATCH 39 puts stock's destroy body there,
    line for line. It removes the pending bulletin, clears `_sv.bulletin` and marks it changed. Stock's own function is
    gone from the class once ACE's destroy has taken its place; the file is pinned by the spans already checked and by
    `stop` at 165-166.
  - Without ACE's class library, `_ace_old_destroy` is stock's destroy itself and is left alone.
  - Log: `gift_letter_expiry: an encounter destroyed with its letter pending removed the letter, as stock does (N times)`.
  - Test A9 in `gift_letter_expiry_test.lua`, whose ACE games are now built by ACE's real `unclasslib.lua`:
    - off: ACE's destroy runs, the letter stays (the bug);
    - on: the letter goes, and stock's body runs exactly once, also across a second destroy;
    - a plain class: left alone;
    - the `no_stock_destroy` mutation fails it.

## Guard `jungle_day_repeat` (stonehearth_expanded_bugfix stock part + stonehearth_expanded_ace PATCH 70; ON by default, gameplay; 2026-11-22)
Decision 17 (the user: "Build it, opt-in"), the follow-up of dev-comment #6. One key,
`mods.stonehearth_expanded_bugfix.jungle_day_repeat = true`, turns on both parts.
- **The gap.** The Cheer hearth adds one deity buff at 06:00 (`cheer_town_bonus.lua:7, 27-42`); the weather switches to a
  new weather state at 04:30 (`weather_service.lua:8, 146-160`), whose multiplier comes fresh from its JSON. Jungle Day
  divides the weather's crop growth time by 3 when it is added. Picked again the next morning while the first one still
  runs, `Buff:on_repeat_add` (stock `buff.lua:183-211`, ACE `ace_buff.lua:264-309`) only renews the timer and returns
  for `renew_duration`; a script's `on_repeat_add` is never reached. So the second day's weather stays x1.
- **The fix.** After the renew of the Jungle Day buff, the current weather gets stock's divide (`jungle_day_buff.lua:10-11`,
  with its growth-rate event), but only while its multiplier is still its weather JSON's own value (a missing one counts
  as 1, as in stock). A weather that already holds the divide is left alone, so nothing goes to 9x: the first add, a
  restore without `jungle_day_restore`, ACE's own `on_repeat_add` for extra stacks right after a first add, or a renew
  on the same weather. A load renews nothing, so with `jungle_day_restore` on, a load keeps 3x on either day. The stock
  part runs in stock games only (it stands down with ACE in the mod list); PATCH 70 wraps ACE's `on_repeat_add` in ACE games.
- **Saves.** The divided multiplier is in the weather state, as stock's own divide is. Nothing else.
- **Offline test.** `tools\luarun\tests\jungle_day_repeat_test.lua`: the real stock `buff.lua` driven through the real
  stock `buffs_component.lua` `add_buff`, the real script and the fields of the real buff JSON, the real cloudy / rain
  weather multipliers; ACE games with the real `ace_buff.lua` and ACE's class library. It covers the bug, day 2 and day 3
  in a row, a renew on the same weather, loads with and without `jungle_day_restore`, another buff, no weather, and
  ACE's extra-stacks add. Both Lua DLLs; the `no_divide`, `no_base_check` and `ace_no_divide` mutations fail it.

## Guard `gift_letter_expired_repair` (stonehearth_expanded_bugfix stock part + stonehearth_expanded_ace PATCH 71; ON by default, gameplay, changes an old save's quest state; 2026-11-22)
Decision 16 (the user: "Build it, opt-in"), the follow-up of dev-comment #5. One key,
`mods.stonehearth_expanded_bugfix.gift_letter_expired_repair = true`, turns on both parts. It is meant together with `gift_letter_expiry`,
but each works alone.
- **The state.** A letter that expired unopened before `gift_letter_expiry` (stock; or in an ACE game after a load, or
  with The Hunter's start, which makes no listener) left its donation-dialog encounter holding a letter that is off the
  board (`bulletin_board_service.lua:131-139` `get_bulletin` of its id is nil) with no timer left
  (`_sv.active_duration_timer` nil, `bulletin.lua:142-148`). An answered letter is not held any more, no gift letter has a
  zoom-to target (the only other way off the board in play), and a removed player's town is gone with the letters. So
  that state is an expired letter.
- **The repair.** Each donation-dialog encounter the load restores is noted at its `activate` (stock `:21-23`; in ACE games
  also PATCH 39's wrapper of it). At `radiant:game_loaded`, those in that state are taken. On the next game loop (not
  inside `game_loaded`), each one still holding that same letter runs stock's `_destroy_bulletin` (`:154-163`) once: the
  removal inside is a no-op, and the next encounter is triggered (the Amberstone reputation point,
  `bird_departs`, `destroy_tree`). A script error in one is logged and the others still run. Letters still on the board,
  or with their timer still set, are left alone, and encounters made after the load are not looked at. ACE part only:
  PATCH 39's re-made listener on such a dead letter is removed first, as ACE's destroy would. Neither ACE nor The Hunter
  changes `activate` or `_destroy_bulletin`, so it works with Hunter's start live. The stock part runs in stock games
  only (it stands down with ACE in the mod list).
- **Saves.** Nothing is written. The quest that moved on is in the save only once the player saves. Every load logs a count.
- **Offline test.** `tools\luarun\tests\gift_letter_expired_repair_test.lua`: the real stock `bulletin.lua`,
  `bulletin_board_service.lua` and `donation_dialog_encounter.lua`, real Workshop ACE `ace_bulletin.lua`,
  `ace_donation_dialog_encounter.lua` and class library, and The Hunter's real file (before / after the apply). A save /
  load is a new session (new classes, the mods applied again, the controllers given their class back without their Lua
  fields, persistent timers kept). It covers:
    - the bug, and the repair exactly once, deferred to the game loop;
    - a mix (pending, answered, no expiry, removed player: untouched; the pending one later moves on once);
    - a destroyed encounter, a script error, and an encounter made after the load (repaired at the next load);
    - ACE with PATCH 39 off and on (its dead listener removed), and The Hunter.

  Both Lua DLLs; the `stock_no_repair`, `no_board_check`, `no_recheck`, `no_defer`, `ace_no_repair` and
  `ace_no_unlisten` mutations fail it.

## Forum cross-check guards (stonehearth_expanded_bugfix + stonehearth_expanded_ace PATCH 54 / 55; all OPT-IN; 2026-11-21)
From `docs\forum_dev_notes.md`. Each has its own switch, and spans are checked on the stock and Workshop ACE
0.9.6.21b files. Each has an offline test on the real files with both Lua DLLs and a mutation that fails it.
- **`formation_speed_nan`** (`walk_in_formation_action.lua:85-98`). `_get_intercept_speed` divides member distance by
  leader distance. With both at their waypoints that is 0/0 = NaN, and the caller's `math.min` cap (:66) keeps NaN in
  Lua 5.1, so the mover gets `set_speed(NaN)`. A NaN now becomes `_max_patrol_speed`: stock already gives that when only
  the leader has arrived (+inf, capped) and when the member is within 2 blocks of its goal (:53-58). Any other result is
  unchanged. ACE has no copy of the file. Test: `formation_speed_nan_test.lua`, which runs 5,000 random cases identical
  to stock and shows NaN reaching the mover in stock; mutation `no_guard`.
- **`blueprint_fixup_nil`** and **`blueprint_bid_ge`** (`building_service.lua:33-45`). A saved blueprint without its
  component raised in `_fixup_bidcount` during service creation, so seasons, weather and every later service were never
  made. Such an entry is now skipped (left in the save) and logged. Separately, `>=` replaces `>` so that a bid equal to
  `_next_id` is not handed out twice; that one changes ids, hence its own switch. Both apply when the file loads,
  because services are made at `radiant:init`. Test: `blueprint_fixup_test.lua`; mutation `no_skip`.
- **`immigrant_fallback_restore`** (stock `add_citizen_encounter.lua:26-36`, plus ACE `add_lone_wanderer.lua:35-45` as
  PATCH 54). The fallback spawn spot is a plain field, so a search resumed after a load checked against nil, or placed
  the newcomer at nil on abort. The callback now works the spot out again with the file's own
  `_get_fallback_spawn_location`, as start does. Test: `immigrant_fallback_restore_test.lua`; mutations
  `stock_no_recompute` and `ace_no_recompute`.
- **`pasture_feed_spot`** (stock `feed_pasture_adjacent_action.lua:32-53`, plus ACE's override `:39-61` as PATCH 55;
  the stock part stands down in ACE games). Feed was dropped where the carried feed was, unchecked. Now a spot outside
  stock's own load-time bounds (`shepherd_pasture_component.lua:68-70`) becomes `find_placement_point(get_center_point(),
  0, 2)`, where stock places new animals (:587). Inside the bounds the run matches stock call for call. Test:
  `pasture_feed_spot_test.lua`; mutations `stock_no_check` and `ace_no_check`.
- **In-game check (all five).** `tools\forum_game_test.ps1` uses the dev probe `mods\stonehearth_expanded_forumprobe`, deployed for
  the run only. The loaded save is backed up and restored, and a probe save is made and deleted.
  - Setup launch: the probe counts patrol intercept speeds over `-RunMinutes` at 1x and starts a real stock immigrant
    and ACE lone wanderer with their fallback spot cleared, which is the state a load leaves. A live search can't be
    held across a real save from Lua (an exhausted search destroys itself), so the encounters' real save / load is the
    offline test. The probe also runs the loaded feed action with the carried feed at a map corner. Then it adds a
    broken entry to the saved blueprints and saves.
  - Check launch: loads that probe save and lists the services after building.
  - `-Baseline` first shows the bugs with the switches off. The probe's offline test is
    `tools\luarun\tests\forumprobe_test.lua`.
  - **First run** (`runs\_forum\20261121_233329`, main 01cb728, 100 save, `-Baseline`). The baseline showed every bug
    but one:
    - the immigrant and the ACE lone wanderer with their fallback spot cleared never arrived;
    - the feed was dropped outside the pasture;
    - the probe save with a broken blueprint entry loaded without the building service or any service after it;
    - NaN never reached a caller in 4 min, so the 0/0 case did not happen in that run.
  - With the switches on, 5 of 6 checks were ok:
    - the immigrant and the wanderer arrived once each, with the fix's line;
    - the feed landed inside the pasture;
    - no NaN speed reached a caller (1120 speeds; no guard lines, because the case did not occur);
    - no script errors.
  - Blueprint: the broken entry was skipped (1 line), and the building service and seasons, weather, chat and
    traveler were all made. The check still FAILED, on the probe's own list: it also named `weights` / `idle`, which
    are the constants block after `SERVICE_CREATION_ORDER` (`data/constants.json:82-89`), not services. The probe
    list is now stock's four services, and its offline test reads the list from stock's `constants.json` (the old
    list fails it). The immigrant and wanderer checks reproduce the post-load state by clearing the fallback-spot
    field on a live search (see above), not through a real save of a pending search.

## Guard `territory_batch` (stonehearth_expanded_bugfix, stock code only; ON by default until its in-game re-time; meant to be exact; 2026-11-22)
Forum reports t/37453 and others ("game time freezes when a building finishes or is deleted"); measured and profiled in
`docs\building_templates.md` ("End-of-life results", "Profile results"); the full write-up is there under "T1 built".
- **What stock does:** `lib/player/territory.lua:94-103` `remove_entity` rebuilds the whole territory for every
  removed structure: every remaining footprint of the town, optimize, the convex hull. The terrain service's
  world-entity trace calls it twice per removed entity (the player's territory and the total one).
- **Cost:** a deleted 684-piece Cathedral spent 8.5 s in the engine's trace flush; a failed Castle plan 14.6 s in one
  tick (100 save).
- **With `mods.stonehearth_expanded_bugfix.territory_batch = true`:**
  - the rebuild runs once per burst, with stock's own function;
  - it is triggered by an ASYNC trace on a private datastore, so it fires in the next round of the same trace flush;
  - every getter and every change rebuilds a waiting territory first;
  - a self-check at the next game loop logs `LATE` and falls back to stock if the trace ever did not fire in time.
- **Test:** offline `tools\luarun\tests\territory_batch_test.lua`, both Lua DLLs:
  - 300 random scripts with order-sensitive csg stand-ins: all 13,496 compared points are equal;
  - a 206-structure burst: 360 -> 6 rebuilds;
  - the late path is covered;
  - 4 mutations are caught.
- **In game** (re-time 2026-11-22 00:58, `docs\building_templates.md` "T1 re-time results"): the freezes went from 14.6 s to
  0.14 s (failed plan) and from 8.5 s to about 1.2 s spread over ~20 ticks of at most 89 ms (deletes); 754 removals
  -> 58 rebuilds; never LATE; no script errors. Play test row 83.

## Guard `water_merge_level` (stonehearth_expanded_ace PATCH 69; on by default since 2026-12-05, was experimental and opt-in; moved from stonehearth_expanded_bugfix 2026-11-22)
AOC list V-1186, catalogue G7. It patches stock code (`hydrology_service.lua` `merge_water_bodies` 572-591,
`_pre_merge_fixup` 593-628, `_merge_water_bodies_impl` 726-731, exact spans), but only ACE's infinite world-edge water can
reach the assert at `:626` (removals do nothing to it: `ace_water_component.lua:262-270`); in a stock game
`_can_equalize_water_levels` never lets such a pair through. So, by the user's decision 2 of 2026-11-22 ("Move it, off
until tested"), it lives in stonehearth_expanded_ace, applies only on ACE's `required_loaded` event (no ACE, no change)
and stands down for AOC. ACE's hydrology mixin replaces other functions of the service, not these three.
- Switch: `mods.stonehearth.stonehearth_expanded_water_merge_level` (0 = off) (the old `mods.stonehearth_expanded_bugfix.water_merge_level` does nothing
  now). On by default since 2026-12-05 (user; was off). With it on, a merge whose top layers still differ after stock's fixup goes on in the water
  code's uneven-merge mode instead of the assert; every other merge runs stock's code.
- Not verified: whether the uneven merge settles or splits and merges again every tick. The real `_merge_regions` works on
  native csg regions, so there is no cheap offline run; it is checked by the play test: a world-edge merge in game.
- Test: `water_merge_level_test.lua` (stock hydrology file, the class built by the Workshop ACE `unclasslib.lua`, the ACE
  mod applied on ACE's event; also: nothing changes without the event, and stonehearth_expanded_bugfix no longer patches it).
## Audit: span checks of `destroy` against ACE's class library (2026-11-21, after PATCH 39's in-game miss)
ACE puts its own `radiant/lib/unclasslib.lua` in place of radiant's (manifest override), so in an ACE game every
`class()` class, stock or ACE, client or server, is built by it (`:83-89, 284-295`). A class's own `destroy` is kept
at `__user_destroy`; reading `Class.destroy` returns the library's wrapper (it sets `__destroyed`, then calls the bases
and `__user_destroy`); assigning `Class.destroy = f` stores `f` at `__user_destroy`. A span check of `Class.destroy`
therefore never matches in an ACE game, and a wrapper that captured `Class.destroy` would call the library's wrapper
again, which returns at once, so the real destroy would be skipped. `radiant.class()` classes (radiant/modules/commons.lua)
are not built by it and are not affected.
- **Were off in ACE games** (now read `rawget(Class, '__user_destroy') or Class.destroy`, for the check and the call):
  - stonehearth_expanded_bugfix client `party_outline_release` (stock `PartyRenderer`, `party_renderer.lua:20-26`);
  - stonehearth_expanded_ace PATCH 48 `cistern_roof_recheck` (ACE `WaterSpongeComponent`, `:95-118`);
  - stonehearth_expanded_ace PATCH 67 `storage_dead_entries` (ACE `UniversalStorage`, `:77-81`).
  All three were opt-in then (on by default since 2026-11-22) and none had run in a game yet (the cistern switch was off; the other two are newer than the
  last bake), so no play test saw the miss.
- **Already right:** PATCH 21 `ai_destroyed_task_group` and PATCH 39 `gift_letter_expiry` read `__user_destroy`.
  stonehearth_expanded_bugfix `ai_destroyed_task_group` stands down in ACE games by design (PATCH 21 covers them); the in-game log
  shows exactly that.
- **Not affected** (`radiant.class()`, or not a `destroy` span): aifix `task_listen_index` / `task_wait_wake`
  (TaskAction), bugfix `chase_repath` and `nearby_search_early_finish`, buildfix's ChunkPermits / BuildingCompletionJob
  guards, ACE's RestockDirector guards and PATCH 37, and `storage_lease_wake`.
- **Tests:** `ace_batch2_fixes_test.lua`, `ace_batch3_fixes_test.lua` and `client_batch3_fixes_test.lua` load the
  Workshop ACE `unclasslib.lua` under its real name and build the class under test with it. They check that the
  emulation has the wrapper at `destroy`, that the fix applies and behaves as with a plain class, and that the class's
  own destroy still runs exactly once. The `destroyspan` mutation (reading `Class.destroy` again) fails each test, and
  so do main's files from before the fix. The client test now takes the ACE dir as its third argument.

## Guard `lt_uaf_guard` (hook, engine; exact; on by default since 2026-12-04; second wrapper 2026-12-05)
A stock-engine use-after-free of an AI `LuaThread`. It crashed rs4xe2 (2026-11-20) and run 20261203_212421: `lua_status`
read a coroutine pointer from reused memory. Code: `hook/src/lt_guard.h` (engine side) and `hook/src/lt_guard_core.h`
(logic). Switch `lt_uaf_guard` in features.ini, 0 = stock, nothing installed. Addresses are stonehearthd.dll 1.1.0.949 RVAs.
The first reading of the crash (Lua side, cases (a) and (b)): side-session note `crash_rs4xe2_ai_reading.md`.
The guard first covered the utility-changed wrapper only. Run 20261205_062550 crashed the same way through the
think-progress wrapper, which it did not hook. That wrapper is covered since 2026-12-05: see "Second wrapper:
think-progress" below.

**What the engine does.**
- `ExecutionFrame:set_utility_changed_cb` (0x104FF90) and the native installer 0x10A90E0 both build the callback with
  0x1050090. It wraps the callback in a lambda: inner `std::function` at +0x00, the `LuaThread*` that is current at
  install time (`get_current_thread` 0xF8B730) at +0x40 as a raw pointer, and the frame at +0x48. 0xFF7700 stores it
  at frame+0x238.
- When the frame's utility changes, the wrapper `operator()` (0x100AFE0) runs:
  - thread null or running (`is_running` 0xF8CC90): it calls the inner callback directly;
  - otherwise 0xF8CAC0: copies the callback, pushes a C closure plus a registry ref, and calls `LuaThread::interrupt`
    (0xF8B8B0).
- On a freed thread, `is_running` already reads freed memory.
- Lua callers (stock only): `TaskAction:_start_stop_thinking` (`task_action.lua:86`) and
  `TaskGroupAction:start_thinking` (`task_group_action.lua:86`). ACE overrides neither.

**LuaThread life.**
- Made only by the luabind constructor 0xF0F5D0: `new(0x1D00)`, ctor 0xF85560.
  - The ctor takes `id = [0x2400A18]++` at 0xF85584. The counter is static 1, and nothing else writes it.
  - The object is owned by a `shared_ptr` (`_Ref_count<LuaThread>`, vtable 0x181C967D0).
- Freed by `_Ref_count::_Destroy` (0xF18E10): dtor 0xF85AE0, then `free(p, 0x1D00)`. The two exception paths of the
  constructor (0xF0D020, Catch_All 0x181A4E540) also run the dtor and then free.
- Threads come from server Lua only (`ai_component.lua:38`, `threads_service` `create_thread`) and are freed by Lua GC
  on the same thread. An AIComponent's `destroy()` tears down the frame tree, then calls `terminate()`; the object is
  freed at a later GC.

**Exactness: does a terminated LuaThread discard what is posted to it? Yes.**
- `interrupt` 0xF8B8B0:
  - finished (byte +0x40, test at 0xF8B8EC): unref, return 1, the call is dropped;
  - not finished but the coroutine is gone or dead: unref, return 0, also dropped. (The assert is behind the config
    `mods.stonehearth.enable_thread_reentrancy_check`, absent in the stock smods.)
  - only a suspended or running coroutine gets the call (`send_call_message` + resume, or `lua_call`).
- `terminate` (0xF951F0 → 0xF95210) always ends in `killing_thread` 0xF8CCD0:
  - a running or dead thread directly;
  - a suspended one through `send_exit_message` 0xF918F0 → post 0xF919A0 → message loop 0xF86BE0.
- `killing_thread` calls `has_finished` 0xF8E340, which:
  - clears the queue;
  - sets finished = 1 (0xF8E9AB);
  - sets the coroutine to 0 (0xF8EA95).
- `post` 0xF919A0 drops messages to a finished thread too ("ignoring msg sent to dead thread").
- So for a freed thread, every defined stock outcome drops the notification, and the guard drops it without running the
  wrapper. Undefined stock outcomes are excluded: the crash, or a suspended coroutine read from freed memory.
- The only difference is GC timing: stock allocates a 0x40 `std::function` copy and a Lua C closure (a possible GC
  step) and takes and releases a registry ref (ref numbers come out the same).

**The guard.**
- A set of live LuaThreads:
  - hook after the ctor returns: insert; hook at the start of the dtor: erase, and record id and name
    (`tostring(entity)`) in a ring of the last 1024 freed;
  - open addressing, backward-shift deletion, SRW lock; about 17 ns per check with 1000 live threads.
- In the wrapper: a captured thread that is not null and not live → the notification is dropped and counted. Null or
  live → the engine's wrapper runs unchanged.
- Install:
  - compares 7 byte spans first (the 197-byte wrapper, the ctor's id code, `_Destroy`, the three thunks, the
    `interrupt` finished test) plus the three prologues; any difference → `REFUSED`;
  - hooks the dtor, then the ctor;
  - hooks the wrapper only if the engine's id counter shows that every LuaThread made so far went through the ctor
    hook (otherwise `REFUSED`: an earlier thread would look freed).
  - Since 2026-12-05 this runs in two steps: the ctor / dtor hooks before the hook's 3 s wait, the wrappers after it
    (see "Early live set" below).
- Safety nets, both falling back to stock (everything goes to the engine):
  - every minute the same count is checked again; the same non-zero gap twice in a row means a thread was made
    without the hook;
  - the set running out of memory.
- `hook.log`:
  - a `lt_uaf_guard:` line every minute: live threads, made / freed, checked / passed / DROPPED, foreign-thread ctors
    and dtors;
  - the first 5 drops with details: the freed thread's id, name and age; the frame, its activity and its own thread
    (+0x48); the inner callback's vtable.
  - The frame's own thread tells the two cases apart:
    - same pointer = (b), the frame outlived its own thread;
    - another live thread = (a), installed while another entity's thread was current.
- `summary.txt`: rows `lt_uaf_*`.

**Limits.**
- A freed address reused by a new LuaThread counts as live, and the engine posts into the new thread, as stock does.
  The lambda keeps no id, so this cannot be told apart.
- The frame's debug route is not stored in this build (the ctor ignores it), so drops are named by activity and thread
  names.
- The guard stops the crash, not the stale callback: the frame keeps it until it is torn down.

**Test.** `hook\test\build_lt_guard_test.cmd`: 3075 checks, PASS. 13 mutants, one deliberate bug each, every one FAILS.
- The cases tested:
  - a live thread passes;
  - a freed thread is dropped and counted;
  - a null capture takes the engine's path;
  - address reuse;
  - a 400k-step random model against `unordered_set`;
  - the set breaking on no memory;
  - the id-counter check at install and every minute, including a throwing ctor;
  - 3 churning OS threads plus a reader.
- Every compared byte is read from a copy of the dev game's `stonehearthd.dll` (TDS 0x5C33BC76): prologues, spans,
  thunk targets, the id counter's address and static value, `_Destroy` freeing 0x1D00.
- In-game verify passed (run 20261203_224026: 2 h, made - freed = live every minute, 0 drops, no crash); on by default
  since 2026-12-04.

### Second wrapper: think-progress (0x100C460; 2026-12-05)
**The crash.** Run 20261205_062550 (night timing run, lt_uaf_guard on) crashed. Dump `Stonehearth.exe.36328.dmp`:
- `0xC0000005` reading 0xFFFFFFFFFFFFFFFF at lua-5.1.5.dll+0x2EF0 = `lua_status`+0 (export table of the run's Lua DLL,
  TimeDateStamp 0xD9EC46FC), server thread 36240.
- rcx = rbx = rdx = 0xC066A00000000000, the double -181.0: the coroutine pointer was read from memory that now holds a
  Lua number. The two earlier crashes read ".display" and 40.0 the same way.
- Stack, unwound with the DLLs' `.pdata` (not a scan):
  - #0 `lua_status`
  - #1 0xF8B6A0+0x24, the coroutine status helper
  - #2 `LuaThread::is_running`+0x18 (co = this+0x18)
  - #3 0x100C460+0xB30, the think-progress wrapper (lambda fdad3fc7). The call at 0x100CF8B passes rcx = [r14+0x40] =
    the captured thread; r14 = the lambda 0x14074DDB088 (home slot), L 0x12E0D1000F0.
  - #4 0x100E760, `std::function::operator()` of the frame's think-progress callback
  - #5 0x10487E0, #6 0x1044920, #7 `unit_ready_from_thinking` 0x1077D80, #8 0x106E9B0
  - #9 `ExecutionUnit` set_think_output 0xF6FC70, #10 `ExecutionUnit` vfunc_6
  - #11-#14 luabind `AIContext::set_think_output`, #15-#20 Lua VM, #21 the hook's `lua_pcall` caller
- The state argument (r8 home slot) is stonehearthd+0x1CA872C = "ready".
- Reading: a Lua action called `ai:set_think_output()` in a running thread. Its frame turned ready and called its
  think-progress callback. The thread captured when that callback was installed was already freed. The running thread
  is live and executes this frame, so the frame's own thread is not the freed one: case (a). The callback was
  installed while another entity's thread was current.
  - The stock installers are `TaskAction:_start_stop_thinking` (`task_action.lua:58`) and
    `TaskGroupAction:start_thinking` (`task_group_action.lua:58`).
  - `_start_stop_thinking` runs from the task's `started` / `stopped` / `work_availability_changed` listeners, so it
    can run inside any entity's thread.
  - The dump has no heap pages, so the thread pointer itself cannot be read.
- hook.log of that run: 709 made, 132 freed, 577 live at the last minute line; 0 utility-changed drops.

**What the engine does.**
- Installers, all through 0x104DE00 (`get_current_thread` 0xF8B730 at 0x104F81B), then 0xFF7830, then frame+0x1F8:
  - `ExecutionFrame:set_think_progress_cb` 0x104DD00 (Lua);
  - the CompoundAction paths 0x10A7FC0 (vfunc_20), 0x10B0C30 (all frames ready) and 0x10B27F0 (restarting thinking).
- The lambda fdad3fc7 has the same layout as cb68e7ef: inner `std::function` +0x00, thread +0x40, frame +0x48.
- Its only entry is the jump from `_Func_impl::_Do_call` 0x1086440, reached through ILT thunk 0x6E2B8 and one vtable
  slot. The registers: rcx = the lambda, rdx = L, r8 = the state name, r9 = the `luabind::object` by reference.
  `std::function::operator()` 0x100E760 owns the object and unrefs it after the call.
- `operator()` 0x100C460:
  - debug-level `ai.execution_frame` log lines (level 9, or the AI-debug entity);
  - at 0x100CF7B: thread null or `is_running` → the direct call `inner(L, frame, name, obj)` at 0x100D846;
  - else (more log lines at level 8) 0x100D7FD:
    - builds lambda 93ed80a8 = { frame, copy of inner, name, copy of obj };
    - posts it through 0xF8CAC0 into [r14+0x40];
    - jumps to the epilogue. Nothing else.

**Exactness.** The not-running branch ends in the same post (0xF8CAC0 → `interrupt`) as the utility-changed wrapper, so
the argument above holds unchanged: for every thread that reaches the free, the posted call is discarded.
- The drop touches neither name nor obj, so nothing leaks.
  - The wrapper never destroys obj: the direct path copies it, the post path copies it into the lambda.
  - The test passes both as pointers into a no-access page.
- Differences from stock, same kind as the first wrapper:
  - GC timing: stock allocates the posted lambda, `std::function` copies, a Lua C closure and several registry refs,
    and releases them inside the by-value callees before it returns. The C closure is left to the GC.
  - Registry ref numbers can come out in a different order.
  - The level 8-9 `ai.execution_frame` lines for that notification are not written. They are only on with debug AI
    logging.
- So the second wrapper is under the same switch: it changes no behaviour.

**Every closure with a captured `LuaThread*`: these two.** The inventory (pinned by the offline test against the file):
- `get_current_thread` (thunk 0x79BC7) has 10 call sites. Only 0x10500E0 (utility-changed, 0x1050090) and 0x104F81B
  (think-progress, 0x104DE00) store the result into a callback. The others:
  - asserts "frame thread running or autotest thread": 0x100FB8D, 0x101C730, 0x1031671, 0x105262E, 0x105EBC7;
  - id logs or id stores (an int, not a pointer): 0x103B192, 0x1082F2F;
  - `interrupt`'s own reentrancy check 0xF8B936.
- `is_running` (thunk 0x337A3) has 19 call sites:
  - 0x100B00B and 0x100CF8B: the two wrappers, now guarded;
  - 0x100C76C, 0x1007D50, 0x1049706, 0x104F1DA: inside `ai.execution_frame` log records only;
  - the rest read the frame's own thread (ExecutionFrame+0x48: abort, run, start, asserts, 0x104CBAC by thread id
    through the engine's id map 0xF8B820) or the unit's own thread (ExecutionUnit+0x40: 0xF41F5F, 0xF44D2E, 0xF58474,
    0xF6142A, 0xF7FE21).
- The post helper 0xF8CAC0 (thunk 0x3B868) has 8 call sites:
  - the two wrappers;
  - frame+0x48: 0x103172E, 0x103184F, 0x1036288, 0x1074436;
  - unit+0x40: 0xF4316A, 0xF45BB3.
- `interrupt` is called only from 0xF8CAC0. The coroutine status helper 0xF8B6A0 is called only from LuaThread's own
  code (no inlined `is_running` elsewhere). `resume` outside LuaThread: only the `sleep_realtime` timer lambda d85f0cab
  (0xF968D0). Its `core::Guard` removes the timer when `suspend` returns, on wake or on terminate.
- Not covered, and why:
  - The frame / unit own-thread reads are not install-time captures. A frame normally dies before its thread
    (AIComponent `destroy()` tears the tree down, then `terminate()`).
  - No crash went through them.
  - A guard there would sit in the middle of full frame methods, not in front of a post.
  - If a drop ever logs case (b) (the frame outlived its own thread), these are the next candidates.

**The guard, second wrapper.**
- Hook at 0x100C460, 5 stolen bytes (`mov [rsp+20h],r9`, rsp-relative only). The same live-set decision; a drop
  returns before the engine's wrapper.
- Install:
  - 5 more spans: the entry to `mov r14,rcx` (64 bytes), the thread test (29), the post path (73), the `_Do_call` (15)
    and the epilogue (20);
  - the prologue (16);
  - the wrapper hooks go in after the id-counter check. One failing leaves the other.
- `hook.log`:
  - the install line names both wrappers (`hooked` / `NOT hooked (stock)`);
  - the minute line has separate `utility-changed notifications:` and `think-progress notifications:` counts;
  - the first 5 drops of each wrapper are logged with the state name (`DROPPED think-progress notification 'ready'`).
- `summary.txt`: the old `lt_uaf_checked` / `_dropped` / `_null_capture` / `_passed_broken` rows stay the utility-changed
  wrapper. New rows: `lt_uaf_utility_hooked`, `lt_uaf_progress_hooked`, `lt_uaf_progress_checked`, `_dropped`,
  `_null_capture`, `_passed_broken`.

**Test (2026-12-05).** `hook\test\build_lt_guard_test.cmd <engine copy>`: 3115 checks, PASS. 19 mutants, every one
FAILS (6 new). New cases:
- the think-progress wrapper's three cases, with all four arguments passed through unchanged;
- a drop that reads neither name nor obj (no-access page under SEH);
- per-wrapper counters, untrusted and broken-set fallbacks;
- the 400k-step model over both wrappers;
- in the file:
  - the new prologue, spans and stolen size;
  - the branch targets 0x100D846, the is_running / post / builder thunks, the epilogue jump;
  - one entry each into 0x100C460 / 0x100AFE0 and no pointer to them;
  - the call-site inventory above.
- New mutants:
  - 14: never drops;
  - 15: a wrong object argument;
  - 16: counts into the other wrapper;
  - 17: a span one byte off;
  - 18: 7 stolen bytes;
  - 19: the decision reads the name.
- Not checked in game yet. The verify run should show both wrappers `hooked`, think-progress counts rising every
  minute, made - freed = live, and no crash.

### Early live set (2026-12-05)
**What went wrong.** Night run 5 item 18a (a no-ACE world, run `runs\20261205_081451`, main 7f75782) logged
`REFUSED lt_uaf_guard: 5 LuaThread(s) were made before the ctor hook (engine id counter 6, 0 seen by the hook)`.
- The ctor / dtor hooks went in with the other ~30 detours after the hook's 3 s wait, one by one (~37 ms each: every
  `install_hook` suspends all other threads).
- On a small, fast load the server had started Lua and made 5 LuaThreads before them, 3.5 s after "Loading save".
- The refusal was correct (those threads would have looked freed), but the guard stayed off all game. Players without
  ACE, or with a fast load, had no guard.

**Fix: two install steps.**
- Step 1, `ltg_install_set`: the live set, called from `init_thread` at its top level, after the engine checks and before
  the 3 s wait, in every start mode.
  - It runs after the timing-bound early patches (mod hash hooks, pipeline / UI / OpenAL, the early Lua allocator).
  - In run 20261205_081451 the early Lua allocator, the last of those, went in 317 ms after process start. The engine
    makes no LuaThread before the server runs Lua, seconds later.
  - It compares the spans, then calls `ltg::install_set`: dtor hook, then ctor hook, then the id-counter proof.
  - `hook.log`: `lt_uaf_guard: live LuaThread set ON <ms> ms after process start (... engine id counter 1, 0 LuaThread(s)
    seen by the hook = all of them)`.
  - A later start still refuses with the old `REFUSED ... made before the ctor hook` line, now with the process age.
    That covers the injector without `mh_early`. The hooks then stay in and only keep the set.
- Step 2, `ltg_install_wrappers`: the two wrappers, where `ltg_install` used to be. It runs only when step 1 returned
  `kSetOn` (`ltg::may_hook_wrappers`), and it compares the spans again (other features' detours go in between).
  - Its install line adds when the set went in and the counter at both points.
- `summary.txt`: new rows `lt_uaf_set_age_ms` and `lt_uaf_set_id_counter`.
- No engine registry of LuaThreads is used for seeding: the early set plus the counter proof is exact without one.
- Same switch, `lt_uaf_guard`. Nothing is decided differently; the ctor / dtor hooks only go in earlier.

**Why the order is the proof** (`ltg::install_set`):
- Dtor hook first. A thread made and freed between the two hooks then cannot stay in the set as a freed-but-"live"
  entry: its ctor missed the hook, so the counter shows it and the install refuses.
- The counter is read after the ctor hook is in. A ctor that took its id while the hook was being written is in it →
  refused.
- A ctor already past the stolen bytes when the hook went in, taking its id after the read, is the one case the install
  cannot see. The existing minute check (same gap twice → untrusted → stock) catches it.

**Test.** `build_lt_guard_test.cmd`: 3139 checks, PASS. 25 mutants, every one FAILS (6 new). The test now also gets
`hook\src\stonehearth_expanded.cpp`. New cases, on a fake engine whose ctor / dtor reach the guard only once hooked:
- Early install, then 40k random makes / frees / notifications through both wrappers: every decision matches the model,
  the set equals the live model, gap 0.
- The night run's case: 5 made before the install → refused with counter 6 and 0 seen, wrappers stay stock. A live
  thread made before the hook would look freed.
- Made and freed before the install → refused. A ctor while the ctor hook is written → refused. A make + free between
  the two hooks → refused and not left in the set.
- Hook failures (dtor, ctor, no memory) stop at that step and never allow the wrappers.
- An in-flight ctor across the install → install passes, the minute check hands everything to the engine.
- Source placement: step 1 once at `init_thread`'s top level, after `g_engBase` and before the first `Sleep(`; step 2
  once, after it; no old `ltg_install(` call.
- New mutants:
  - 20: no counter proof;
  - 21: the ctor hook before the dtor hook;
  - 22: the counter read before the ctor hook;
  - 23: wrappers over a refused set;
  - 24: step 1 back after the wait (a source copy);
  - 25: step 1 only with `mh_early`.
- Verify in game:
  - the step 1 line (`live LuaThread set ON`, under a second after process start, counter 1) right after the `mh_early`
    / early Lua allocator lines, before the 3 s gap in the log;
  - later, the install line with both wrappers `hooked`;
  - no `REFUSED lt_uaf_guard`, also on a no-ACE / fast load.

## Guard `rescue_firepit_filter` (stonehearth_expanded_bugfix, stock code only; ON by default, gameplay compatibility; 2026-12-10)
Roadmap 1.1 "Rescue without a free bed" (`docs\roadmap_1.1.md`). Stock's rescue has three places to take a downed
hearthling: its own bed, a free unowned bed, else the fire pit (`return_carried_citizen_to_hearth_site_action.lua:15-22`,
priority 0). The fire-pit step gets its filter from the activity `stonehearth:material_to_filter_fn` (material `firepit`,
the citizen's player). Swamp Goblins (Workshop 1620908839) replaces that action file through its manifest; its version
also rejects every placed item (meant for picking up materials), so a fire pit in the world never passes: with no free
bed nobody is rescued until a bed frees. Seen in game 2026-12-10 on the ACE save with the user's mod set
(`runs\_rescue\20261210_150820`): the filter returned false for the town hearth and a fresh fire pit, the step's path
search stayed "searching...", the AI debug tree showed every `return_carried_citizen_to_town` choice thinking and none
ready, and `_radiant.res.convert_to_canonical_path` resolved the stock action to the Swamp Goblins file. Not ACE (ACE
keeps its pickup filter as its own action), not stock.
With `mods.stonehearth_expanded_bugfix.rescue_firepit_filter = true` (default), and only when the stock
material_to_filter_fn path resolves to another mod's file, the fire-pit step's action makes stock's filter itself
(material `firepit` + owner, stock's lines 18-29, under its own filter key `stonehearth_expanded:rescue_firepit_filter`)
as its own think output, and the `material_to_filter_fn` step is dropped from its sequence; goto_entity_type (reads
`ai.PREV.filter_fn`, as stock's owned-bed step reads its own think output) and drop_carried_citizen are stock's objects
unchanged. With stock's file in place the log says `NOT applied (not needed ...)` and nothing changes. Applies only to
stock's shape (3 steps, the material, no start_thinking of its own); AOC patches the material_to_filter_fn action itself
(a key cache, V-290 z4), not this step: no overlap. Offline `tools\luarun\tests\rescue_firepit_filter_test.lua` (real
stock hearth-site, material_to_filter_fn and compound factory files): not needed with stock's filter (step objects
unchanged); with a mod's placed-rejecting stand-in (the bug reproduced) the fix's filter gives stock's answer for 6 items
x 3 owners, one filter per player under its own key, the mod's cached filter untouched, stock's description, steps 2-3
stock's own objects; off / another shape -> not applied. In game 2026-12-10 on our build (`tools\rescue_game_test.ps1
-OurBuild`): without other mods "not needed", stock's rescues (both by the fire pit with no bed; bed + fire pit with
one); on the ACE save with the user's mod set "on", 4 trials, every rescue set off at once and ended in a bed or by the
fire pit, none waited for a bed (before: 55 s to over 4 minutes). Details in the roadmap item.

## v2 backlog: `find_healable_target_observer.lua:595` heal_score nil (stock race, harmless)
Seen once, in rs4xc2 (no heal patch).
- `TargetTable:set_value` fires `'modify'` with `trigger_async` (`target_table.lua:118`). If the entry is removed
  before delivery, `_update_target_score` gets `get_value() == nil` for a still-valid target and errors.
- Only that event's `_check_for_target` is lost. The following `'remove'` event cleans up and re-checks.
- Fix: treat a nil value as 0, or skip it. Not built (v1 freeze).
