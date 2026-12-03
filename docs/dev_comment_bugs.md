# Bugs the developers wrote down in comments (stock + ACE)

Written 2026-11-21. This was read-only work: no game launch, no build, nothing changed in the game folders.

The compiled engine has no comments, but the Lua, JS and HTML ship as plain source. This sweep reads the developers' own comments and looks for bugs they knew about but never fixed. The model for a real find is the hunger bug: `stonehearth/services/server/calendar/calendar_service.lua:390-397` calls the repeat-duration code "busted" and leaves it "broken" for now. That turned out to be the calorie timer running 1.386x too often. It is already fixed as stonehearth_expanded_ace PATCH 24.

**Sources**
- Stock: the ORIGINAL `C:\Dev\Stonehearth\stonehearth_expanded_smods\original\stonehearth.smod` and `radiant.smod`, not our patched ones.
- Expansions: `C:\Dev\Stonehearth\mods\northern_alliance.smod` and `rayyas_children.smod`.
- ACE: `C:\Dev\Stonehearth\mods\stonehearth_ace` (unpacked).
  - The game loads the Workshop copy (item 1577375188, `stonehearth_ace.smod`), so the ACE hits and every "ACE:" field of the findings were checked against that copy.
  - The unpacked folder is older. The two copies differ in 15 of the 107 ACE hit files, and 10 hit comments are not in the Workshop code at all. Those 10 were dropped.
  - Every file a finding names is identical in both copies, or changed only in unrelated functions (`ace_buff`, `ace_weather_state`, `ace_hydrology_service`).
- Overlap with our work was checked against:
  - `docs\aoc_vanilla_bugs.md` (rows below as `AOC Xn`) and the AOC-fix session's plan (`docs\aoc_fix_plan.md`, still uncommitted in worktree `StonehearthPerf-aocfix`);
  - `docs\stock_bug_guards.md`;
  - `mods\stonehearth_expanded_*`, `mods\stonehearth_expanded_ace`;
  - `patches\smod`, `patches\smod_new`, `patches\*.txt`.

**Method**
1. Extracted only `.lua/.js/.html/.hbs` to a scratch folder.
2. Pulled out every comment with a small tokenizer. It handles Lua `--` and `--[[ ]]` (the calendar "busted" text is inside a block comment, which a plain `grep '--.*busted'` misses), JS `//` and `/* */`, and HTML `<!-- -->`.
3. Dropped third-party libraries (ember, jquery, jquery-ui, less, handlebars, i18next, underscore, metalua and so on) and the modding guide.
4. For ACE, dropped every comment whose text also appears in stock, which leaves only what the ACE team wrote.
5. Filtered on about 60 marker words: TODO, FIXME, HACK, XXX, busted, broken, temporary, workaround, "for now", bug, crash, leak, wrong, race, "doesn't work", stuck, infinite, stale, twice, expensive and others.
6. Removed the 195 "TODO: Document" lines of `ai/activities.lua`.

| | comment lines (own code) | marked lines | findings |
|---|---|---|---|
| stock `ai/` | | 158 | 7 |
| stock `services/server/` | | 243 | 7 |
| stock `components/` | | 242 | 4 |
| stock everything else + `radiant` | | 330 | 7 |
| stock total | 17,902 | 973 | 25 |
| Northern Alliance + Rayya's Children | 6 | 0 | 0 |
| ACE's own comments | 5,905 | 168 | 1 (+1 seen in passing) |

Each hit was read in context with the code around it, following a call or two. Most hits are noise: feature wishes, design notes, removed asserts or logging, version fix-ups for old saves, guards that work, and the old pre-1.0 building system that new games never run. The developers' tone is a poor guide: "really, really terrible hack" turned out to be a real bug, while "BUG: saving leaves them in the world" turned out to be already fixed.

Notice scale: 1 = rarely or never seen, 5 = common and obvious. Fix size: S = a few lines, M = one function or file, L = a design change.

How sure each row is:
- Rows 3, 4, 5, 6, 8 and 15 were also re-read line by line in the source while this doc was written.
- The other rows come from one careful read each, per area.
- Nothing here was reproduced in a game. "Unverified" marks runtime effects that were inferred, not seen.

---

## Ranked list (most noticeable first)

| # | finding | where | kind | notice | ACE | ours / AOC list | fix |
|---|---|---|---|---|---|---|---|
| 1 | Soldier stands idle after its attack-recovery timer fires early | `ai/actions/combat/wait_for_global_attack_cooldown_action.lua:26-33` | bug | 3 | unchanged | built, on by default: stonehearth_expanded_bugfix `cooldown_stall` (play test) | S, done |
| 2 | Soldier keeps a fled, out-of-sight enemy as primary target forever | `ai/observers/find_target_observer.lua:444-453` | bug | 3 | overrides file, bug kept | built, on by default since 2026-11-22: `stale_target_drop` / expanded_ace PATCH 23 (play test) | S, done |
| 3 | Base commands lose their saved state on load (titan-summon button enabled again) | `components/commands/commands_component.lua:20-44` | bug | 2 | unchanged | AOC H4 (V-661), not fixed; plan: "pending check" | S |
| 4 | Soldier "Move" onto a downed hearthling never rescues (client `has_buff` always false) | `radiant/modules/client_entities.lua:302-319` | bug | 2 | unchanged | **new** | S |
| 5 | Gift letter that expires unopened never fires its next quest step; ACE's fix is lost after a load | `services/server/game_master/controllers/encounters/donation_dialog_encounter.lua:87` | bug | 2 | partial fix, not restored on load | **new** | S |
| 6 | Jungle Day (Cheer) speeds crops up again on every load: 3x, 9x, 27x | `data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua:6-11` | bug | 2 | unchanged | **new** | S |
| 7 | Departing raiders that cannot reach their exit point never leave, and keep path-searching | `ai/observers/raid_timeout_observer.lua:60-70`, `ai/actions/depart_visible_area_action.lua:6-9` | bug + perf | 2 | unchanged | **new** | S |
| 8 | Healer observer: `for id in ipairs` typo leaks all ally listeners; leftover observers throw at line 600 | `ai/observers/find_healable_target_observer.lua:99, 104-113` | bug + leak | 2 | unchanged | **new** | S |
| 9 | An item can be ordered onto a spot where a placement ghost already waits | `services/client/build_editor/item_placer.lua:255-265` | bug | 2 | overrides, bug kept | AOC B9 (V-939); plan batch 2-3 | S/M |
| 10 | Water merge asserts on every merge attempt for some shapes, and the water removed before it is lost | `services/server/hydrology/hydrology_service.lua:593-627` | bug | 2 | unchanged | probably AOC G7 (medium confidence); plan: pending check | S/M |
| 11 | Building plan steps run in one tick: freeze when a big building starts | `components/building2/plan/jobs/building_piece_dependencies_job.lua:170`, `.../nodes/new_chunk_node.lua:81` | perf | 2 | unchanged (Workshop 0.9.6.21b; corrected 2026-11-21) | **new** | M/L |
| 12 | Hearthling healed to full before lying down rests until interrupted | `ai/actions/health/run_rest_effect_action.lua:11-31` | bug | 2 (1 with ACE) | ACE caps it at 4 h | **new** | S |
| 13 | Workshop order dragged back to its own place leaves the list in "sorting" state; a queue row can vanish | `ui/game/show_workshop/show_team_workshop.js:1243-1306` | UI bug | 2 | overrides, kept | **new** (maybe V-963) | S; low confidence |
| 14 | Stock restock director: an item can be skipped until the next load | `services/server/inventory/restock_director.lua:538-579` | bug | 2 (stock only) | ACE replaces the file; same bug = AOC C2 | ACE copy built, opt-in (PATCH 15); stock copy **new** | S |
| 15 | ACE pastures make animals sleepy at 00:00:01, not 01:00 | ACE `monkey_patches/ace_shepherd_pasture_component.lua:75` | bug | 1 | is ACE | **new** | S |
| 16 | Universal-storage access node that changes owner stays with the old owner's storage | ACE `services/server/universal_storage/universal_storage_service.lua:123-142` | bug + leak | 1 | is ACE | AOC C17 (V-753); plan batch 3 | S |
| 17 | `_remove_alternate_forms` passes the entity instead of its id, so both forms stay listed | `services/server/inventory/inventory.lua:1045-1066` | bug | 1 | unchanged | AOC C16; plan batch 2 | S |
| 18 | A blocked field plot is reserved until a reload | `ai/actions/plant_field_adjacent_action.lua:103-110` | bug | 1 | unchanged | **new** | S |
| 19 | Crafter's ingredient leases taken in start() are lost if the chain stops before run() | `ai/actions/drop_crafting_ingredients.lua:22-49, 85-88` | bug | 1 | unchanged | **new** | S; low confidence |
| 20 | Invisible temporary workbench left in the world after a load mid-craft | `services/server/town/orchestrators/craft_items_orchestrator.lua:301, 359` | leak | 1 | unchanged | **new** | S |
| 21 | Landmark ghost renderer never removes its two presence listeners | `renderers/landmark/landmark_renderer.lua:14-33` | leak | 1 | unchanged | **new** | S |
| 22 | `'stoneheath:stockpile'` typo: every reconsider of a stored item also reconsiders its stockpile | `services/server/ai/ai_service.lua:523-532` | perf | 1 | same typo | **new** | S |
| 23 | Building widgets are re-meshed twice per change | `services/client/widget/widget_renderer.lua:38-50` (+ `dragger_renderer.lua:18-30`) | perf | 1 | unchanged | **new** | M |
| 24 | Custom-action keys grow the C++ action index without limit | `components/ai/ai_component.lua:417` | leak | 1 | unchanged | known: `re_misc_growth.md` 4b ("small") | S/M |
| 25 | Cancelled timers stay in the timer wheel, and in saves, until their old expiry | `radiant/controllers/time_tracker_controller.lua:57-123` | memory | 1 | unchanged | **new** | M; size unknown |
| 26 | Curiosity XP bonus is a flat +0/+1 per event | `components/job/job_component.lua:249-258` | balance | 1 | fixed by ACE | stock only | S |
| 27 | Net-worth wait fires its next step twice after a resume (multiplayer) | `services/server/game_master/controllers/encounters/wait_for_net_worth_encounter.lua:56-74` | bug | 1 | fixed by ACE | stock only | S |

All paths are in-game paths: `stonehearth/...` without the `stonehearth/stonehearth` doubling of the smod, or `radiant/...`. Rows 1-2 already have our fixes waiting on the play test. Rows 3, 9, 10, 16 and 17 are AOC-list rows that the AOC-fix session has already planned. **Rows 4-8 and 11-15 are new and are the main yield of this sweep.**

---

## Details

### 1. Soldier stands idle after an early cooldown timer
- where: `stonehearth/ai/actions/combat/wait_for_global_attack_cooldown_action.lua:26-33`
- comment: "this is a bug, or some other effect/spell increased our attack recovery time"
- code does: the combat timer can fire while `global_attack_recovery` has not quite ended (rounding). The code then only logs an error. It sets no think output and does not re-arm, so the attack chain stays unready until something else restarts the unit's thinking. One archer was seen standing for 78.6 s.
- kind: player-visible bug. Notice 3: soldiers freeze mid-fight, and the error line is in every combat log.
- ACE: unchanged. Ours: stonehearth_expanded_bugfix `cooldown_stall` (on by default gameplay switch, `docs\stock_bug_guards.md`), waiting on the play test.
- fix: S, already built. Turn it on after the play test.

### 2. Fled enemy kept as primary target with no time limit
- where: `stonehearth/ai/observers/find_target_observer.lua:444-453` (ACE copy `ai/observers/find_target_observer.lua:625-634`)
- comment: "taking an indirect path to our primary target ... temporarily out of sight range"
- code does: a target out of sight scores 0, except the current primary target, and that exception has no time limit. A new target must beat 2x the stale target's score, so a unit keeps chasing, or standing at, an enemy that left its sight.
- kind: player-visible bug. Notice 3, during and after raids.
- ACE: overrides the file and keeps the exception. Ours: `stale_target_drop` (stock games) and expanded_ace PATCH 23 `stale_target_drop_ace` (both on by default since 2026-11-22), both with a 10 s grace (`docs\stale_combat_target.md`).
- fix: S, already built. The healer's copy at `find_healable_target_observer.lua:563-572` is intended and should stay.

### 3. Base commands lose their saved state on load
- where: `stonehearth/components/commands/commands_component.lua:20-44` (hits at :123, :147)
- comment: "A hack so that certain callers of set command can lock..."
- code does: `restore()` first re-adds the base commands from the entity JSON. It then calls `add_command(uri)` for each saved command, and that returns nil for a command that already exists ("Trying to add command ... when it already exists"). So for every base command the saved `enabled`, `locked_value`, `previous_value` and `event_data` are dropped.
  - A button disabled at runtime comes back enabled after a load, unless its owner sets it again on load.
  - Confirmed cases: the titan-summon button, disabled in `call_handlers/town_call_handler.lua:90` and enabled again after a load, so it may be pressed a second time; the legacy market stall's `call_trader` while its return timer runs.
  - Most other callers re-apply their state in `post_activate` or on the next change.
- ACE: `ace_commands_component.lua` only adds `is_command_enabled`, so the bug is kept. Ours: AOC H4 (V-661), "pending check" in the fix plan.
- fix: S. When the command already exists, copy the saved fields onto it and call `_update_description`, instead of skipping it.

### 4. Soldier "Move" cannot rescue a downed hearthling
- where: `radiant/modules/client_entities.lua:302-319`; caller `stonehearth/services/client/combat_commands/combat_commands_service.lua:271-283`
- comment: "TODO: SUPER DUPER HACK! ... sometimes ref_counts is user_data, and sometimes its a table"
- code does: the client `has_buff` returns false unless `buffs.ref_counts` has a `get_data` method. Since the buffs component's `REF_COUNT_TABLE` save version (`components/buffs/buffs_component.lua:6-30`), `ref_counts` is always a plain `{uri = count}` table, and old saves are converted in `restore`. So the client `has_buff` is false for every buff. `_do_move_or_rescue` accepts an own hearthling as a rescue target only if `has_buff(target, 'stonehearth:buffs:incapacitated')`. The downed hearthling is therefore always ignored, the click goes through to the ground, and the soldier just walks there; `rescue_target` is never sent.
- kind: player-visible bug. Notice 2: the "click a fallen hearthling to rescue" feature does nothing, silently. Any other client-side `radiant.entities.has_buff` caller is affected the same way.
- ACE: `ace_client_entities.lua` does not touch `has_buff`, and the client combat commands are stock. Ours: none.
- fix: S. Accept the plain table: `local rc = buff_data.ref_counts; if rc and rc.get_data then rc = rc:get_data().ref_counts end; return rc ~= nil and rc[buff_name] ~= nil`. This changes gameplay (rescue works again), so it needs a short play test.
- Follow-up (play test 2026-11-22, row 34): "The revive icon remained on the hearthling even after being fully recovered."
  - Cause: a gap in the base game that the fix made reachable. The rescue order puts `stonehearth:effects:rescue_effect` on
    the downed hearthling: in `_place_marker` the marker's ghost is the target itself
    (`combat_server_commands_service.lua:370-443`). The order's task then reports to `check_command_complete` (564-648),
    which ends only move and attack orders.
  - So after the rescue, the effect stays on the hearthling and the order stays in `_sv.individual_commands`. After every
    load it is issued again and its effect runs again (:91-106). The soldier's party orders are not given back.
  - The same happens when the hearthling is rescued by someone else, recovers or dies. The town's own rescue request
    (`_toggle_rescue`) uses the same effect but is cleared when the hearthling is put in bed.
  - Fix: stonehearth_expanded_bugfix `rescue_order_done` (on by default, on in the play test with `client_has_buff`).
    - A finished rescue order ends like a finished move order: marker, order and task record are cleared, then stock's
      check gives the party orders back.
    - An open order whose hearthling is no longer down is cancelled with stock's `_cancel_order_on_entity`. This runs on
      the hearthling's `incapacitate_state_changed`, and once one game loop after a load.
  - Offline test `tools\luarun\tests\rescue_order_done_test.lua`, on the real stock service:
    - it reproduces the stock gap, including the icon and order coming back after a load;
    - it covers the fix's done, rescued-by-someone-else, dead / gone and save cases, and a replacement order;
    - move and attack orders stay the same as stock;
    - 6 mutations fail it.

### 5. Gift letters that expire unopened lose their next step
- where: `stonehearth/services/server/game_master/controllers/encounters/donation_dialog_encounter.lua:87`
- comment: "TODO: on Tuesday, test this!"
- code does: with `expiration_timeout`, the bulletin's own timer (`bulletin.lua:136/150`) removes the bulletin. The encounter is never told, so `trigger_next_encounter` never runs and the node stays alive. Stock data that hits this:
  - `12_heirbloom_outro_repeated` (6 h): the `add_reputation_1` out-edge is skipped, so the Amberstone reputation point is lost.
  - `town_founding_food_donation` (24 h): the `bird_departs` follow-up never comes.
  - `ent_donation_dialog` (5 h): its `destroy_tree` cleanup never runs, so finished ent-event nodes pile up.
- kind: player-visible bug. Notice 2: anyone who leaves a gift letter unopened for hours.
- ACE: `ace_donation_dialog_encounter.lua:76` listens for its own `on_remove_bulletin_timer` event and then advances. The listener is a plain Lua field created only in `start()`, with no activate or restore. After a save and load while a letter is pending, expiry drops the out-edge again. Ours: none.
- fix: S. ACE: re-create the listener in `activate()` when `self._sv.bulletin` is set (fits in stonehearth_expanded_ace). Stock: have the remove timer call the callback instance.

### 6. Jungle Day speeds crops up again on every load
- where: `stonehearth/data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua:6-11`, with `components/buffs/buff.lua:39-52, 93-110, 303-311`
- comment: "This is a really, really terrible hack."
- code does: `on_buff_added` divides the current weather's `_sv.plant_growth_time_multiplier` by 3.
  - The buff is `persistent: true`, and on load `Buff:restore` -> `_create_buff` -> `_create_script_controller` calls `on_buff_added` again.
  - The weather state saves the already-divided value. Neither stock nor ACE `restore` (`ace_weather_state.lua:21`) re-reads it from JSON.
  - So each load during a Jungle Day divides by 3 again: crops grow 3x, then 9x, then 27x faster until the next weather change. `town_service.lua:84` multiplies growth periods by this value.
  - Also, Jungle Day picked two days in a row only renews the duration (`renew_duration`, no `on_repeat_add`), while the new day's weather starts at x1, so the second day gets no bonus.
- kind: player-visible bug. Notice 2: only with the Cheer hearth choice (a random daily deity buff on the hearth, about 1 day in 9.05), and only after loading a save made during that day. Then fields ripen absurdly fast.
- ACE: unchanged. ACE overrides `deity_town_bonus.lua` (a different hearth choice), but Cheer and Jungle Day are stock. Ours: none.
- fix: S. Skip the division when `buff._is_restore` is set, or move the factor out of the weather `_sv` into `calculate_growth_period` while the hearth has the buff. Not checked: that `stonehearth.weather:get_current_weather()` is already restored when the hearth's buffs are. If it is nil at that moment, the reload compounding does not happen, but the one-time divide is then lost instead.

### 7. Departing raiders that cannot reach an exit never leave
- where: `stonehearth/ai/observers/raid_timeout_observer.lua:60-70`; `stonehearth/ai/actions/depart_visible_area_action.lua:6-9, 41-45`
- comment: "Sometimes, goto_location in depart_visible_area can fail, so entity ends up just standing around"
- code does: when the raid timeout fires, the observer starts a repeating `depart_visible_area` task and never checks its result.
  - The exit point comes from `choose_location_outside_town`, whose `check_location` always answers true, so there is no reachability test.
  - If the raider cannot path there, the action thinks again with a new point, forever. Each round is a full failed A* search.
  - The `give_up_after = '1d'` argument is marked "Unused in this action".
  - Correction (2026-11-21): thieves do have a base-game fallback. The thief abilities (`entities/abilities/transient_thief_abilities.json`) also inject `depart_visible_area_in_place` (priority 0, same activity). While the real depart action never gets ready, it idles, and after its own `give_up_after` (1 d, a calendar interval) it removes the thief with the same effect.
  - Correction 2 (2026-11-21, in game): wolf riders have the same fallback. `wolf_rider_abilities.json` doesn't inject it, but every monster does: `mixins/monster/monster.json` (the wolf raider `goblins/goblin_wolf` and the goblins mix it in) lists `depart_visible_area` and `depart_visible_area_in_place`. ACE's monster mixinto only adds damage attributes. tools\dev_comment_game_test on the 200 save: a walled-in thief and a walled-in wolf rider, both removed by the base game 86,466 game s after they started to depart (with the fix: 86,400).
  - So the gap is the same for every raider: the in-place timer starts over whenever the action restarts. That happens when the depart action gets ready and then fails, and after every load. So a raider that keeps flipping, or a game loaded more than once a game day, never reaches it.
- kind: player-visible bug plus repeated failed path searches. Notice 2: thieves and wolf riders (the only units with this observer) left standing on the map after a raid, when walled in or across water, only in the restart cases above. A plain walled-in raider leaves after about 1 day in the base game. How often the restart cases happen is unverified.
- ACE: its copy of depart_visible_area only adds a status text key, and it keeps the stock in-place action, so the bug is kept. Ours: stonehearth_expanded_bugfix raider_give_up (on by default, play-test row 35). It keeps one saved deadline per depart, so it covers the restart cases. For a plainly walled-in raider, it and the base-game fallback both come due at about 1 day, and whichever runs first removes it. The in-game test covers only that plain case; the load-restart case is untested in game. The animal despawn work (`docs\animal_despawn.md`) does not cover raiders. Related to AOC D1/D2, but not the same bug.
- fix: S. Honour `give_up_after`: a timer that plays the departure effect and destroys the raider in place.

### 8. Healer observer leaks all ally listeners (ipairs typo)
- where: `stonehearth/ai/observers/find_healable_target_observer.lua:104-113` and `:99`. Found next to the hit at :126 ("could cause the cleric to try to heal forever").
- code does: `_remove_all_entities_traces` copies the ids into an array, then loops `for id in ipairs(trace_ids)`, so `id` is 1, 2, 3 and no real trace is removed (`aggro_observer.lua:166` has the correct `for _, id in ipairs`).
  - destroy() therefore leaves, for every entity the healer could see, a player-id trace plus health and incapacitation listeners that point at the dead observer.
  - `_initialize_running` also adds a `work_order:status_changed` listener that is never kept or destroyed.
  - After a cleric dies, is demoted or changes job, every health change of those allies still runs `_update_target_score` on the leftover observer. With the healer gone, line 600 throws "No matching overload ... distance_to". That error is in run 20261120_025341 (stack :279 -> :308 -> :360 -> :600); the link to a leftover observer is likely but not proven.
- kind: rare script error plus a listener leak per healer death or demotion. Notice 2.
- ACE: patches activate, `_get_target_score`, `_heal_target` and `_find_target` only, so the bug is kept. Ours: stonehearth_expanded_bugfix healer_observer_cleanup (on by default, play-test row 33). The "v2 backlog" in `stock_bug_guards.md` covers only the separate :595 nil `heal_score` race.
  - ACE's own `_medic_capabilities_changed_listener` is not a leak (checked 2026-11-21). ACE's activate (`ace_find_healable_target_observer.lua:5-10`) listens on `self._entity` before it calls the stock activate, and the stock activate is what sets `self._entity` (:37; nothing sets it earlier). So the sender is always nil.
  - The engine's events (`mods.radiant.use_cpp_events`, default on) return an empty handle (nil in Lua) for a nil sender and register nothing (`EventManager::listen_shared_fedd80`, 0x180fedd80). The listener never exists, so nothing leaks and nothing runs on a dead observer.
  - ACE's side bug: the observer never hears `stonehearth_ace:medic_capabilities_changed`. That has no effect, because the observer's scoring never reads the capabilities (`self._medic_capabilities` is set and never read). No fix.
- fix: S. Use `for _, id in ipairs(trace_ids)`, keep the work-order listener in a field and destroy it, and return early in `_update_target_score` when the healer has no location. Exact; no gameplay change.

### 9. An item can be ordered onto a waiting placement ghost
- where: `stonehearth/services/client/build_editor/item_placer.lua:255-265` (ACE `monkey_patches/ace_item_placer.lua:267`, same TODO and check)
- comment: "TODO: prohibit placement when placing over other ghost entities"
- code does: the location filter rejects only `get_blocking_entities`. Placement ghosts get collision type NONE (`lib/entity_forms/entity_forms_lib.lua:129-136`), so they never block a second order on the same spot. What the server then does (overlap, or a stuck place task) is unverified.
- notice 2. ACE: overrides `_location_filter` and keeps the gap. Ours: AOC B9 (V-939, "same item ordered twice on one spot"), in the fix plan's batch 2-3.
- fix: S/M. Also reject a spot whose region intersects a `stonehearth:ghost_form` entity, other than `forms_to_ignore`.

### 10. Water merge assert
- where: `stonehearth/services/server/hydrology/hydrology_service.lua:620` (assert at :625, `_pre_merge_fixup` 593-627)
- comment: "TODO: to be precise, we could add this water back post-merge"
- code does: before two bodies merge, the higher top layer is cut down to a whole block by removing water. The code then asserts that both top layers are at the same height. When the removal cannot reach that height (a one-layer film, or ACE water at the world edge), the assert fires on every merge attempt, and the water removed is lost each time.
- notice 2 (script-error spam, water that never settles). ACE: monkey-patches hydrology, but not this function. Ours: very probably AOC G7; the link to V-1186 is inferred from the row's wording, so medium confidence. G7 is "pending check" in the fix plan.
- fix: S/M. For that shape, raise the lower body's layer or skip the merge instead of asserting.

### 11. Building plan steps run in one tick
- where: `stonehearth/components/building2/plan/jobs/building_piece_dependencies_job.lua:170-173`; `stonehearth/components/building2/plan/nodes/new_chunk_node.lua:81`
- comment: "this completes in one go... not fast enough to not cause hitches!" / "can stall the system for ticks"
- code does: the dependency pass never yields; the developer measured 300 ms for the basilica template. `NewChunkNode:start` creates, places and starts every chunk of a stage, plus its scaffolding requests, in one loop.
- kind: performance (one-off freezes). Notice 2, on Build of a large building or template and when a big stage starts. Measured 2026-11-21 on the 100 save (`building_templates.md` "#11" Results): a 92-chunk + 90-scaffolding stage took 240 ms in one `NewChunkNode:start`, the worst build freeze, because each scaffolding cube re-updates every chunk of its structure (about S^2/2). The Cathedral's dependency pass took 114 ms (684 pieces). The plan rounds of a huge castle took up to 210 ms.
- ACE: unchanged in the Workshop 0.9.6.21b the game loads. Its `ace_building_piece_dependencies_job.lua` is 17 lines and patches only `create` / `get_results`, so the dependency pass in game is the stock one. (Corrected 2026-11-21: the 335-line rewrite of `compute_dependencies`, still in one go with the same TODO at its line 68, is only in the parked Unstable build.) `NewChunkNode` is unchanged. Ours: measurement tooling, `building_templates.md` "#11" section.
- fix: M1 first, which batches one stage's scaffolding updates (S-M, Lua; **built 2026-11-21** as stonehearth_expanded_buildfix `chunk_batch`, off by default; **re-timed in game 2026-11-21**: the 92 + 90 stage went from 240 to 116 ms, and the state was checked equal to stock after every start). Chunk spawning M (N chunks per tick) is parked: no hot spot is left, and it would change behaviour. The dependency pass L (yieldable state machine) waits. Yielding inside a planner round (Y) needs the round's state in `_sv`, like L.

### 12. Hearthling healed to full before lying down keeps resting
- where: `stonehearth/ai/actions/health/run_rest_effect_action.lua:11-31`
- comment: "if this action is used as a step in a compound action, this would break..."
- code does: the rest loop ends only from the health-changed listener, once health reaches 85 %, and health is never checked when the loop starts. A hearthling who went to bed below 50 % and was healed on the way (a cleric, regeneration) can arrive already at full health. Then no change event ever fires, and it lies in bed until a higher-priority need interrupts.
- notice 2 in stock towns with clerics; 1 with ACE. ACE: `ace_run_rest_effect_action` adds a 4 h "status unchanged" timer, so it ends after at most 4 game hours. Ours: none.
- fix: S. Run the stop check once in run(), right after the listener is created. Medium confidence; not reproduced.

### 13. Workshop order drag that ends where it started
- where: `stonehearth/ui/game/show_workshop/show_team_workshop.js:1243-1271, 1281-1306, 1357-1389` (ACE `ui/game/show_workshop/show_team_workshop.js:2968-2997, 3069-3095`)
- comment: "aha, all is explained. Wrong variable name ::sigh::"
- code does: both order sortables set `self.is_sorting` on drag start, but return early, without clearing it, when the order is dropped on its old position or into the garbage list. The next order-list update then runs the mid-drag cleanup on a drag that already ended. In stock the removal loop tests `orders[0]` instead of `orders[i]`; ACE fixed the index but inverted the test. A visible queue row can disappear although the order still exists.
- notice 2: jQuery sortable starts after a 1 px drag, so a slightly moved click is enough. Low confidence: static reading only, and the DOM result after Ember re-renders is unverified. Possibly AOC appendix V-963 ("dragged workshop order snaps back").
- fix: S. Clear `self.is_sorting` before every early return, in both handlers; ACE UI fix in stonehearth_expanded_ace.

### 14. Stock restock director skips an item until the next load
- where: `stonehearth/services/server/inventory/restock_director.lua:538-579` (`_generate_next_errand`), behind the watchdog comment at `inventory/inventory.lua:239`
- comment: "For unclear reasons sometimes after a while the restock director gets stuck."
- code does: the target is marked covered (`_covered_items[id]`, :539) before its nearby search. The mark is cleared only when an errand completes or fails. If the search ends with no errand, the mark stays and the item is skipped until the next load: the target or storage left the world (:573-576), or the storage filled up (`reserve_space` nil, :548). There is also a second, unverified path like AOC C1: a search that finishes inside its constructor is stored as the active search (:541) and blocks all later errands (:470).
- notice 2, stock games only. ACE replaces this file, and its copy has the same bug: AOC C2, fixed for ACE by expanded_ace PATCH 15 `restock_uncover` (built, on by default), and C1 by PATCH 14. Nothing for the stock file.
- fix: S. Clear `_covered_items[target_item_id]` when the done callback makes no errand. Port PATCH 14/15 to stock as a stonehearth_expanded_bugfix guard.

### 15. ACE pastures make animals sleepy at 00:00:01 (seen in passing)
- where: ACE `monkey_patches/ace_shepherd_pasture_component.lua:75`
- code does: `set_alarm(stonehearth.constants.sleep.BEDTIME_START_HOUR, ...)` passes the number 1 (ACE `constants.json`). `calendar_alarm.lua:48-51` parses only strings, and treats a number as seconds after midnight. So `_make_animals_sleepy` runs at 00:00:01 instead of 01:00.
- notice 1 (pasture animals go to sleep an hour early). Not one of the comment hits: found while reading the calendar code.
- fix: S. Pass `string.format('%d:00', hour)` (stonehearth_expanded_ace).

### 16-27. Small ones
- **16. Universal-storage owner change** (ACE `services/server/universal_storage/universal_storage_service.lua:123-142`, "if this entity is already registered, it needs to be removed from its current group"). The player-id trace unregisters with the NEW owner's id, so the old owner's controller keeps the node, its traces and its region. If it was the group's last node, the old storage entity is never emptied or destroyed. Notice 1, multiplayer or ownership changes. AOC C17 (V-753), fix plan batch 3. Fix S: unregister from the old player's controller.
- **17. Alternate forms not removed** (`stonehearth/services/server/inventory/inventory.lua:1045-1066`). `remove_item(iconic)` passes an entity where an id is expected, so it does nothing, and both forms stay in the inventory and its trackers. Notice 1. AOC C16, fix plan batch 2. Fix S: `:get_id()`.
- **18. Blocked field plot reserved until reload** (`stonehearth/ai/actions/plant_field_adjacent_action.lua:103-110`, "HACK: If the location is blocked, this would stall"). The plot goes into the field's reserved region, which is reset only on load, so it stays unplanted after the blocker is gone. Notice 1. Fix S: skip it for this run only, or release it after a timer.
- **19. Crafter ingredient leases** (`stonehearth/ai/actions/drop_crafting_ingredients.lua:22-49, 85-88`, "TODO: Figure out exactly when this can happen."). start() takes permanent leases that are handed over only in run(), and the action has no stop(). A chain stopped in between leaves the ingredients leased by that crafter until a reload. Low confidence: this depends on the native AI running start() of later steps before earlier steps run. Fix S: a stop() that frees the leases if run() did not take them.
- **20. Temporary workbench left after a load** (`stonehearth/services/server/town/orchestrators/craft_items_orchestrator.lua:301, 359`). A no-workshop recipe puts down an invisible `stonehearth:crafter:temporary_workbench`, kept only in a Lua field. After a load mid-craft, `_cleanup_order` finds the field nil and leaves the bench in the world. ACE keeps it. Fix S: in `_cleanup_order`, also destroy the crafter's current workshop when it is a temporary workbench.
- **21. Landmark renderer listeners** (`stonehearth/renderers/landmark/landmark_renderer.lua:14-33`, "TODO: Figure out why these aren't firing."). `destroy()` never removes the `player_color` / `multiplayer_enabled` listeners, so every placed or cancelled summon-stone or monument ghost leaks two. In multiplayer they may run on a destroyed renderer (unverified). Fix S, as `mining_zone_renderer.lua:55-63` does.
- **22. Stockpile typo** (`stonehearth/services/server/ai/ai_service.lua:532`, comment at :523 "it is obnoxious how expensive this is"). `'stoneheath:stockpile'` is always nil, so every reconsider of an item in a stockpile also queues the stockpile, against the comment's intent. ACE has the same typo, but ACE's branch also calls `storage_comp:reconsider_entity_in_filter_caches`, which stockpiles may need; a fix must keep that call. Gain unmeasured. Fix S.
- **23. Widgets re-meshed twice** (`stonehearth/services/client/widget/widget_renderer.lua:38-50`, `dragger_renderer.lua:18-30`, "TODO: get rid of this trace; just rely on the datastore trace"). The datastore trace and the region trace both call `_update_shape`, which rebuilds two voxel nodes. That doubles the cost of every shape edit and template preview in the building editor. Fix M: drop or coalesce the region trace after checking that every region change also marks the datastore.
- **24. Custom-action key leak** (`stonehearth/components/ai/ai_component.lua:417`, "MEMORY LEAK: keys for custom actions ... grow indefinitely"). Every task gets a new key string, which the engine interns in the C++ ActionIndex and never frees. Already in `docs\re_misc_growth.md` 4b as "small". Fix S/M: reusable keys.
- **25. Cancelled timers retained** (`radiant/controllers/time_tracker_controller.lua:57-123`). A destroyed timer stays in its bucket, with its closure, until its old expiry. Persistent ones are written into every save. `_remove_inactive_timers` runs only under the debug switch `always_clear_timers`. Size unknown; first count inactive timers in a long session. Fix M: lazy compaction of dirty buckets.
- **26. Curiosity XP flat bonus** (`stonehearth/components/job/job_component.lua:249-258`, "should really be percentage based"). `+round(curiosity * 0.1)` per XP event favours jobs with many small events (combat). Fixed by ACE (`ace_job_component.lua:62-71`), but ACE's `crafting_job.lua:65` keeps the flat bonus. Stock only; a balance change.
- **27. Net-worth wait fires twice** (`stonehearth/services/server/game_master/controllers/encounters/wait_for_net_worth_encounter.lua:56-74`). After a multiplayer suspend and continue, `_check_net_worth()` can trigger the next encounter before a new interval is set on the stopped encounter, so the out-edge fires again. Fixed by ACE (`ace_wait_for_net_worth_encounter.lua:5-8`). Stock multiplayer only.

---

## Already handled, out of date, or harmless (worth knowing)

- `calendar_service.lua:390-397` "busted" repeat: the hunger bug, **fixed** (expanded_ace PATCH 24).
- Comments that are out of date: the code already does what they ask for.
  - `components/trapping/trapping_grounds_component.lua:502` "BUG: saving ... leaves them in the world": the critters carry the despawn buff, whose AI is injected again on restore.
  - `components/mining_zone/mining_zone_component.lua:73` "listen for changes to terrain": `mining_service.lua:66-97` traces terrain deltas.
  - `components/workshop/workshop_component.lua:102` cancel TODO: the crafter's `clean_up_order` and the orchestrator already cancel.
- Real but unreachable or harmless today:
  - `components/lease/lease_component.lua:41`: `leases.ref_count` should be `info.ref_count`, so persistent lease counts reset to 1 on load. The only persistent leases are taken once per holder.
  - `components/landmark/landmark_component.lua:101`: `radiant.entities.exists()` is called with no argument, but no landmark sets `replacement_effect`.
  - `calendar_service.lua:443`: an alarm whose flex time crosses midnight never fires, but no caller crosses it.
  - `ai/actions/restock_storage_action.lua`, `fill_input_bin_action.lua`: a real "stuck thinking" path, but the tasks are disabled (`inventory.lua:1245`, `if false`).
  - ACE `ace_weather_service.lua:110`: the all-bad-weather fallback would error on mixed weights, but ACE data never reaches it.
  - ACE `auto_craft_component.lua`: dead code, since no entity uses the mixin.
  - `ai/actions/find_direct_path_to_*.lua`: `error()` is called with format arguments, but the path is never seen in 529 run logs.
- Rare, and it heals itself: `data/weather/titanstorm/titanstorm.lua:205`. A save during the titan's death animation loses the unsaved "about to die" flag, so the titan sits at 0 HP until the next damage event runs the death again. Fix S if wanted: run the death again on load when health is 0.
- The old pre-1.0 building system (`components/building`, `fabricator`, `scaffolding/*`, `wall`, `roof` and so on, 56 hits) is not driven by the current UI. Its TODOs were not followed up.

## Suggested order for fixing

1. **Turn on what is built** after the play test: rows 1-2 (`cooldown_stall`, `stale_target_drop` / PATCH 23).
2. **New exact fixes, S, no gameplay decision:** 8 (healer ipairs), 21 (landmark listeners), 20 (temporary workbench), 17 (alternate forms, AOC C16, already planned). These go in stonehearth_expanded_bugfix (stock files) or stonehearth_expanded_ace (ACE files).
3. **New gameplay fixes, S, each needs a short play test:**
   - 4 (rescue via Move), 5 (gift-letter expiry: an ACE restore fix, plus stock), 6 (Jungle Day on load), 7 (raider give-up), 3 (base commands, AOC H4);
   - then 12, 18, 15, 13.
4. **Measure first:** 11 (building plan freeze), 23 (double widget mesh), 25 (cancelled timers), 22 (stockpile typo).
5. **Stock-only:** 14, 26, 27. Only worth it if vanilla without ACE stays a supported setup.

Per-area raw triage notes, with up to 10 borderline dismissals each: side-session notes folder `local_e2e4efd5-...\dev_comment_triage\` (`A_ai.md`, `B_services_server.md`, `C_components.md`, `D_rest.md`, `E_ace.md`).
