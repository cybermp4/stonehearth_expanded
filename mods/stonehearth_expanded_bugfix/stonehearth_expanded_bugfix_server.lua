-- Stonehearth Expanded bug guards: stock (base game / radiant) script errors that abort an action, fixed on the error path only.
-- Stock code only (user rule 2026-11-19: ACE-specific guards go to stonehearth_expanded_ace). Each guard replaces a stock function
-- only if it is exactly the stock 1.1.0.949 one (source file + line span); when the error would not happen it runs the
-- stock code with the same calls. With the other mod: one fix per bug, the better one (PAIRS below, our notes). Written from the stock
-- files and our own logs only (the bug list comes from our notes, the other mod's README in our words; no other mod code).
-- Baked into stonehearth.smod as stonehearth/stonehearth_expanded/bugfix_server.lua (patches\smod_add.txt, loaded by the patched
-- stonehearth_server.lua); this file in mods\stonehearth_expanded_bugfix stays the single source, and a deployed dev copy next to the
-- baked one does nothing. Settings (user_settings.json, optional): mods.stonehearth_expanded_bugfix.<guard> = false switches it off.
--
--   missing_effect radiant effect_tracks.lua:16-191 EffectTracks:__init: an effect whose JSON file
--                   does not exist (seen in run 20261118_225351: the cy_pet_expansion alligator pet's sit_on_ground,
--                   missing from its rig) raised three script errors (load_json "invalid file path", effect_manager.lua:77
--                   verify, effect_tracks.lua:41 indexing nil), aborted the calling AI action and left the effect in the
--                   entity's effect list for good. Now such an effect plays nothing for 1 s (stock's own fallback for a
--                   missing animation inside an effect, effect_tracks.lua:56-63: 1 s so the AI does not loop) and then
--                   finishes like any effect (finished callback, removed from the manager); no effect-list entry is
--                   made for a file that does not exist. One log line per missing path. Existence is checked once per
--                   effect path with radiant.resources.load_json(path, true, false) (quiet; for a file that exists it
--                   caches the same table stock's own load_json(path) returns), so effects that exist run stock's
--                   __init unchanged.
--   clock_repair    (docs\clock_wrap.md) radiant time_tracker_controller.lua:129-132
--                   TimeTracker:increment_now, called only by radiant.tick_realtime for the real-time tracker. The
--                   engine's real time (_host:get_realtime) is a 32-bit ms count of the PC's uptime, so every 49.7 days
--                   of uptime it steps back 49.7 days: increment_now gets a delta of about -4294967 s, the tracker's
--                   now falls far behind the buckets it already processed, and every Lua real-time timer stalls. The
--                   tracker is saved (radiant._sv.time_tracker), so the stall stays in that save for 49.7 days of play.
--                   Now (1) a negative delta counts as 0 (real time never goes back otherwise), and (2) a tracker whose
--                   now is behind its last processed bucket (only possible after such a wrap, e.g. a save made after
--                   one) resumes at that bucket: timers set before the wrap fire at their right times, timers queued
--                   during the stall fire at once (they were overdue). A consistent tracker always has
--                   _last_bucket_processed == floor(_now / bucket size), so for it this is stock's increment_now with
--                   one extra comparison. The native clock_wrap_fix (hook) keeps the clock from stepping back at all.
--   cooldown_stall  (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.cooldown_stall = false; our catalogue B4) stock
--                   wait_for_global_attack_cooldown_action.lua:12-34: when the attack-recovery timer fires a hair before
--                   the cooldown ends, stock gives up (error line, no think output) and the unit stands until something
--                   else re-thinks it (78.6 s seen); now it waits the rest. Off until the user's play test.
--   death_effect_unplaced  stock run_death_effect_action.lua:8-20: a unit that dies while outside the world threw
--                   "No matching overload found" (terrain.lua:78) and leaked the unplaced death effect proxy; now it
--                   makes no proxy and aborts the action (the AI waits for the world, as after stock's error).
--   ai_destroyed_task_group  stock ai_component.lua:266-276: a buff with injected AI removed after the entity's AI
--                   component was destroyed threw "attempt to index field '_ref_counts'" and aborted the rest of the
--                   buffs component's destroy; now that call returns (nothing is left to count down).
--   stale_target_drop  (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.stale_target_drop = false, or the grace in seconds; stock
--                   games only, ACE games use stonehearth_expanded_ace stale_target_drop_ace) stock find_target_observer.lua: a
--                   combat unit kept a fled enemy as its primary target indefinitely (out-of-sight exception without a
--                   time limit); now it drops it after the grace time out of sight (default 10 s of game simulation),
--                   and re-scores all targets when a hostile comes into sight meanwhile.
--   animal_despawn  (on by default, GAMEPLAY; Settings > Gameplay "Leftover animals leave", live; off: mods.stonehearth_expanded_bugfix.animal_despawn = false; docs\animal_despawn.md) leftover
--                   animals: hunt animals of game-master missions for npc 'animals' (Northern Alliance hunting, ACE's
--                   additions, the hunter mod) are never removed; a critter freed from a trap (zone removed, trap
--                   killed or re-armed) roams for good. Both now get the stock despawn buffs at spawn / release (the
--                   rule of the user's mod hunting_for_all_v2); a tamed pet drops both despawn buffs; the stock
--                   despawn action never takes a pet or a pastured, trapped / carried or fighting animal, nor one
--                   marked for a town task (a hunt mark); a create_camp's citizens (care_cats) are not tagged. Applied at
--                   load (before ACE wraps create_citizens / convert_to_pet) whatever the switch says; the switch is read
--                   at every call (off: no new hunt / trap tags; the pet clean-up and the despawn guard stay on for
--                   animals already tagged, review 2026-12-04). Old saves: cleaned up too, at a
--                   load with the switch on (on by default since 2026-11-22, user; off:
--                   mods.stonehearth_expanded_bugfix.animal_despawn_old_saves = false: report only). With the user's
--                   Hunter Tweaks (cy_hunter_changes) installed, ours stands down for The Hunter's hunt animals that mod
--                   tags itself and tags only the ones it leaves untagged (AD.take_cy_spawn).
--   speed_cap      (on by default since 2026-11-22, user; GAMEPLAY; off: mods.stonehearth_expanded_bugfix.speed_cap = false; play-test note 26,
--                   docs\speed_cap.md) game
--                   speed capped by town size: above speed_cap_4x_off_above hearthlings (default 80) the top speed is 2x,
--                   above speed_cap_2x_off_above (default 100) it is 1x; pause always works. Enforced in the game speed
--                   service (requests clamped, a step-down once when the town grows past a cap while faster); the
--                   patched speed widget greys the buttons out. Works on the stock service and on ACE's patch of it.
--   chase_repath    (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.chase_repath = false, or the distance in blocks; play-test
--                   note 28) stock chase_entity_action.lua: a chase re-paths only along straight lines, so a walker kept
--                   the old A* path to where the target was once it turned a corner; now a background A* to the target
--                   starts when the target is more than 4 blocks from the path's end, and the walker switches to it.
--   target_table_untrace (on by default; exact; off: mods.stonehearth_expanded_bugfix.target_table_untrace = false; Beta 4
--                   heap census) stock target_table.lua: destroy and clear dropped the entries but kept each target's
--                   pre_destroy listener (held in the Lua registry), so a dead unit's target tables stayed alive until
--                   every target it ever had was destroyed; now they take those listeners down too.
--   threat_menace_listener (on by default, AI decision change, user yes 2026-11-28; off:
--                   mods.stonehearth_expanded_bugfix.threat_menace_listener = false; Beta 4 heap census) stock
--                   avoid_threatening_entities_observer.lua saved the location trace twice and
--                   dropped the menace listener: one more registry-held listener per sighting of a threat, for good, still
--                   able to make the citizen avoid a threat that left sight. On: it is kept with the threat and taken down.
--   combat_music_threat  (on by default, AUDIO; off: mods.stonehearth_expanded_bugfix.combat_music_threat = false, or "log" for stock behaviour with
--                   a log of what it would change; our catalogue B11, the ACE "combat music without a
--                   fight" report; docs\music_bugs.md) stock population_faction.lua:963-983 _update_threat_level and
--                   1328-1336 _create_combat_listener (ACE replaces neither): the threat level behind the combat music
--                   counted every seen thing of a hostile player, tents, totems, banners and dropped loot (0.1 each)
--                   and NPC workers (menace 20 each) included, and any engagement report (a hearthling shying away from
--                   a goblin worker, a hunted critter fighting back) switched the music on while that sum was above
--                   0.05; the music then stayed on as long as any of them was seen. Now that threat level counts only
--                   hostiles that can fight (an AI, and no job, a combat job, or a primary target right now), and only
--                   an engagement by such a hostile switches it on. Global vision, sighting events, missions and every
--                   combat decision are unchanged (they do not read this threat level). USER DECISION: the kitty
--                   protectors (Jacko, ACE's Mila) leave when in_combat goes off, so with this on they can leave sooner.
--   drop_all_once   (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.drop_all_once = false; catalogue C12; stock
--                   games only, stands down under ACE: stonehearth_expanded_ace drop_all_once) moving a full crate set
--                   off one drop_all per item, each placing all of them; now the first call alone places each item.
--   heal_score_gone (catalogue E16) stock find_healable_target_observer.lua: an async 'modify' for a
--                   patient already removed from a healer's list raised "arithmetic on nil" (:595); a missing value now
--                   counts as 0 (every call that worked before gives the same result). Error path only. Also with ACE
--                   0.9.6.22, whose own _calculate_target_cost_benefit still raises on a missing value.
--   healer_observer_cleanup (on by default; off: mods.stonehearth_expanded_bugfix.healer_observer_cleanup = false; dev-comment
--                   bug #8; exact) stock find_healable_target_observer.lua: an `ipairs` typo left every ally's traces and
--                   listeners on a destroyed healer observer (and its work-order listener was never kept); now they are
--                   removed, and a healer without a location scores 0 instead of throwing at :600 (ACE 0.9.6.22 replaces
--                   that function and handles it itself; the traces / listener part applies there too).
--   rescue_order_done (on by default, GAMEPLAY / visual; off: mods.stonehearth_expanded_bugfix.rescue_order_done = false; play test 2026-11-22 row 34)
--                   stock combat_server_commands_service.lua: a finished rescue order (reachable with client_has_buff)
--                   kept its rescue icon on the hearthling, stayed saved and came back after loads; now it ends like a
--                   finished move order, and an order whose hearthling is no longer down is cancelled.
--   rescue_firepit_filter (on by default, GAMEPLAY compatibility; off: mods.stonehearth_expanded_bugfix.rescue_firepit_filter = false;
--                   2026-12-10) only when another mod replaces stock's material_to_filter_fn (Swamp Goblins: its version
--                   rejects placed items): the rescue's fire-pit step uses stock's own fire-pit check, so a rescue with
--                   no free bed goes to the fire pit again. With stock's file in place nothing is changed.
--   raider_give_up  (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.raider_give_up = false; dev-comment bug #7) stock
--                   raid_timeout_observer.lua: a departing raider that cannot reach its exit never leaves and keeps
--                   path-searching when the base game's in-place fallback (every monster has it) keeps
--                   restarting, e.g. after loads; now, one game day after the depart started (a saved deadline), it
--                   plays the depart effect and is removed. Only NPCs the game meant to leave, never the player's.
--   campaign_subtype_late (catalogue H4) stock game_master.lua set_campaign_completed: a campaign
--                   added after the save was made raised "table index is nil" when it finished (its subtype was not in
--                   the save's map); it is now looked up in the current index on that path only. Error path only.
--   feed_data_missing (catalogue G3) stock eat_feed_adjacent_action.lua: food without animal feed data
--                   (ACE's grass seed, matched by the graze search) raised a script error on every try; the eat action
--                   now aborts the stock way instead. Error path only.
--   ladder_worker_unplaced (catalogue F8) stock build / teardown ladder actions indexed the worker's
--                   world location without a check (a worker not in the world raised); they now abort first. Error path.
--   ingredient_no_conversation (catalogue E16; stock games: ACE overrides the file, see
--                   stonehearth_expanded_ace PATCH 33) a crafter without a conversation component raised in the
--                   ingredient timeout handler; it now counts as not talking. Error path only.
--   ingredient_search_busy (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.ingredient_search_busy = false;
--                   GitHub issue #19) the crafter's "can't reach an ingredient" clock also ran while it did other work
--                   (a restock errand, feeding a trough), gave up and marked the order stuck; a timeout while the crafter
--                   runs another task is now skipped, the next one (45-50 game minutes later) asks again. Stock and ACE.
--   crafter_ladders (GAMEPLAY OPTION, ON by default: Settings > Gameplay "Ladders to unreachable ingredients";
--                   mods.stonehearth_expanded_bugfix.crafter_ladders = false to turn off; GitHub #19, user 2026-12-14)
--                   stock counts items loose on the ground as ingredients even where nobody can walk (a pit's floor), so a
--                   crafter takes the order, gives up, and takes it again; a crafter that really gives up on such items
--                   now builds a ladder to them (two at most, climbing ladders that stand; the top is checked with a
--                   path search first), which stays. Stock and ACE.
--   crafter_stuck_status (on by default; off: mods.stonehearth_expanded_bugfix.crafter_stuck_status = false; GitHub #19,
--                   user 2026-12-14) a crafter stuck that way showed "idle"; now its activity (Citizens window, its
--                   panel) says "stuck: can't reach <ingredient>" (or "stuck: waiting for a ladder to ..." while ours is
--                   built) whenever it idles, until it crafts again. Part of crafter_ladders' code; works with the
--                   ladders off. Stock and ACE.
--   crafter_auto_retry (on by default, AI decision change, user ask 2026-12-14; off:
--                   mods.stonehearth_expanded_bugfix.crafter_auto_retry = false) a stuck order waits for the game's own
--                   retry timer (stock 30-35 game minutes once the crafter has nothing else to do; ACE also 2h10m); a
--                   crafter stuck that way now tries again as soon as enough of the ingredient is in reach (looked at
--                   every 10 game minutes) or its ladders stand; and a crafter that gave up while it ran another task
--                   (an errand) with enough in reach tries again at the next look. After a give-up while it idled the
--                   game's own retry goes first; ours follows if the order is still marked stuck an hour later. The
--                   game's timers all stay. Stock and ACE.
--   sleep_interrupted_rest (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.sleep_interrupted_rest = false;
--                   catalogue E8) a sleep stopped before the hearthling lay down counted as a full rest, measured from
--                   the previous sleep's start (never cleared); the start is now cleared once used.
--   path_backoff_per_target (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.path_backoff_per_target = false;
--                   catalogue D1) the wait after failed path searches (up to 30 s) was counted per AI action, so
--                   unreachable items delayed searches for reachable ones; it is now counted per destination.
--   nearby_search_early_finish (on by default, GAMEPLAY, rare; off: mods.stonehearth_expanded_bugfix.nearby_search_early_finish = false; our finding
--                   under catalogue C11, not the other mod's fix; games without ACE: ACE overrides
--                   the file and fixed the same in 0.9.6.23b) a restock nearby-item search that had already ended still started a storage search (which
--                   could add a late item to the errand) or a 30-minute timeout; now it starts neither.
--   social_value_missing (catalogue E16) the talk-starting AI action read the social_satisfaction
--                   resource unchecked, so a creature whose social component has no such resource failed on each of its
--                   thinks; such a creature now just never starts a talk. Error path.
--   combat_shuffle_level (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.combat_shuffle_level = false; catalogue D6)
--                   a fighter's sidestep between swings could pick a spot 2+ blocks below or above (off a wall); such
--                   spots are no longer used.
--   combat_keep_backpack (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.combat_keep_backpack = false; catalogue D6)
--                   a fighter that fell back to patrol or idle while it still had a live target emptied its backpack on
--                   the ground; the backpack now stays packed until the fight is over.
--   panic_second_threat (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.panic_second_threat = false; catalogue
--                   D7) the end of a flight cleared the threat even when a second attacker had replaced it meanwhile; a
--                   newer threat now stays and the citizen flees from it next.
--   permit_earliest_expiry (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.permit_earliest_expiry = false;
--                   catalogue E7) a full work project (mining zone, building) waited for the LAST released worker permit
--                   to run out before it took a new worker; it now opens at the first one.
--   safety_point_shared (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.safety_point_shared = false; catalogue
--                   E9) a safety point reserved by any hearthling was invisible to the town alarm, so citizens stood in
--                   combat stance; the search now accepts reserved points.
--   talk_under_orders (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.talk_under_orders = false; catalogue E10)
--                   units under a player combat order started or joined talks and walked off; they no longer do.
--   opinion_keep_extreme (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.opinion_keep_extreme = false; catalogue
--                   E11) the Opinionated trait re-rolled every opinion at random (its helper got its arguments shifted);
--                   strong opinions now stay.
--   nearby_items_early_end (catalogue C11) a nearby-item search that ended while it was being set up
--                   raised a script error and left its callbacks on the shared search for good; that callback now does
--                   nothing after the end, so the search is cleaned up as usual. Error path only.
--   jungle_day_restore (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.jungle_day_restore = false; dev-comment #6;
--                   in ACE games stonehearth_expanded_ace PATCH 216 does it while that is on) Jungle Day (Cheer
--                   hearth) divided the weather's crop growth time by 3 again on every load (3x, 9x, 27x faster); now the
--                   divide happens once, when the buff is first added.
--   jungle_day_repeat (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.jungle_day_repeat = false; decision 17; stock games, the same
--                   key turns on stonehearth_expanded_ace PATCH 70 for ACE games) Jungle Day picked two days in a row
--                   only renewed the buff, so the second day's weather got no crop bonus; now it gets its 3x too (never
--                   9x: only a weather without the divide gets it).
--   gift_letter_expiry (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.gift_letter_expiry = false; dev-comment #5; stock games, the
--                   same key turns on stonehearth_expanded_ace PATCH 39 for ACE games) a gift letter left to expire
--                   unopened never moved its quest on (e.g. the Amberstone reputation point); now its next step happens.
--   gift_letter_expired_repair (on by default, GAMEPLAY, changes an old save's quest state:
--                   mods.stonehearth_expanded_bugfix.gift_letter_expired_repair = true; decision 16; stock games, the same key turns on
--                   stonehearth_expanded_ace PATCH 69 for ACE games) a gift letter that had already expired unopened in
--                   an older save left its quest waiting for good; at load such a quest now takes its next step once.
--   formation_speed_nan (mods.stonehearth_expanded_bugfix.formation_speed_nan = false; default true; forum cross-check) a patrol member and its
--                   leader both at their waypoints got the speed 0/0 = NaN, which math.min keeps; now that case walks at
--                   the patrol cap, as stock does when only the leader has arrived.
--   blueprint_fixup_nil (on by default, error path; off: mods.stonehearth_expanded_bugfix.blueprint_fixup_nil = false; forum 2b #10) a saved blueprint
--                   without its component stopped every service after building at load (seasons, weather, ...); now it is
--                   skipped and logged. blueprint_bid_ge (on by default, changes ids) bumps the next id past a bid equal to it.
--   immigrant_fallback_restore (mods.stonehearth_expanded_bugfix.immigrant_fallback_restore = false; default true; forum 2b #12; ACE fixed
--                   its lone wanderer the same way in 0.9.6.23b) an immigrant search resumed after a load
--                   used a nil fallback spot; now the spot is worked out again as start() does.
--   pasture_feed_spot (on by default, error path; off: mods.stonehearth_expanded_bugfix.pasture_feed_spot = false; forum 2b #13; ACE games:
--                   stonehearth_expanded_ace PATCH 55, the same key) feed dropped outside its pasture now goes by its centre.
--   territory_batch (on by default; off: mods.stonehearth_expanded_bugfix.territory_batch = false; meant to be exact;
--                   docs\building_templates.md "Profile results" / "T1") deleting a building or a failed building plan
--                   froze the game for seconds: the town territory was rebuilt from scratch once per removed structure
--                   (8.5 s for a deleted 684-piece Cathedral, 14.6 s after a failed Castle plan, 100 save). Now it is
--                   rebuilt once per burst, still inside the same engine trace flush, with stock's own code.
--   tracker_quality_loop (on by default, error path; off: mods.stonehearth_expanded_bugfix.tracker_quality_loop = false; forum 2b #19) an
--                   item whose quality was set after a tracker took it in broke that tracker ("invalid key to 'next'"); the
--                   stock handler now stops its loop after the move and skips destroyed items. Applied at load.
--   lent_worker_items (on by default, GAMEPLAY, multiplayer; off: mods.stonehearth_expanded_bugfix.lent_worker_items = false; user report
--                   2026-11-22) a hearthling lent to another town ("Working for") no longer hands items to the wrong town: a
--                   carried item keeps its owner when it goes into the backpack, and a pickup without an owner goes to the
--                   town it works for. Stock put_carrying_in_backpack + radiant.entities.pickup_item; ACE games too.
--   storage_count_repair (on by default, error path; off: mods.stonehearth_expanded_bugfix.storage_count_repair = false; forum 2b #24) a
--                   storage whose count is higher than the items it holds (a destroyed item it never heard of) is recounted
--                   when the save loads. Applied at load.
--   raid_count_after_load (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.raid_count_after_load = false; forum 2b #17)
--                   raid sizes that grow with each run of an encounter no longer freeze at a save's count after a load: the
--                   encounter context is linked to its arc's live counts again before citizens are made.
--   level_cap_on_big_xp (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.level_cap_on_big_xp = false; user bug report
--                   2026-11-22, docs\level_cap_bug.md; ACE games: stonehearth_expanded_ace PATCH 73) one big XP gain
--                   levelled a unit past its job's max level; add_exp now stops levelling at the max level.
--   food_quality_first (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.food_quality_first = false; user decision
--                   2026-11-22, docs\food_choice.md 6) among foods that rate the same, the eat search takes the best-made
--                   one (masterwork, excellent, fine, normal); stock ignored item quality when choosing food. Base game
--                   only; ACE games: stonehearth_expanded_ace PATCH 75 (a mod setting there).
--   faction_destroyed_listeners (on by default, error path; off: mods.stonehearth_expanded_bugfix.faction_destroyed_listeners = false)
--                   a removed multiplayer player's population kept its listeners; an amenity change, entity
--                   destroyed or engagement report delivered after its removal raised "index field 'threat_data'". Those
--                   now return for a population whose threat datastore is gone (combat_music_threat's replacements too).
--   desires_tracker_log_warn (on by default, error path; off: mods.stonehearth_expanded_bugfix.desires_tracker_log_warn = false)
--                   taking a need off the town's list more often than it was put on called log:warn, which loggers do not
--                   have (a script error in the caller); it now writes the same text as a warning.
--   attributes_untyped_entries (on by default, error path; off: mods.stonehearth_expanded_bugfix.attributes_untyped_entries = false)
--                   a block in a mod's "stonehearth:attributes" JSON that is not an attribute (no type, no value)
--                   stopped the entity's attribute restore at load; it is now skipped. Applied at load.
--   daily_report_bulletin_pair (on by default, exact, save size; off: mods.stonehearth_expanded_bugfix.daily_report_bulletin_pair = false)
--                   every finished daily report and its bulletin held each other and stayed in every save; a
--                   finished report now drops its bulletin. Forward only (old ones stay). Beta 3: applies in ACE games too
--                   (ACE's class library keeps destroy as __user_destroy; beta 2 stood down there).
--   worldgen_flora_leftovers (on by default, new worlds only; off: mods.stonehearth_expanded_bugfix.worldgen_flora_leftovers = false)
--                   world generation kept every tree / bush / plant / boulder that did not fit, unplaced, in the
--                   save; such an entity is now destroyed at once (same random draws, same world). No sweep of saves.
--   party_attack_hostile_only (on by default, GAMEPLAY, user decision 2026-11-23; off: mods.stonehearth_expanded_bugfix.party_attack_hostile_only
--                   = false) a party could be ordered to attack its own or friendly units, trees, furniture or itself; a
--                   party attack order now needs a target that is hostile and can be killed (ACE upstream 05448f85's rule,
--                   MIT; stock and ACE 0.9.6.21b games; stands down once ACE ships its own).
--   commands_restore_state (on by default, GAMEPLAY; catalogue H4) stock commands_component.lua restore:
--                   a base command (nearly every command) lost its saved enabled / locked state and event data at every
--                   load (add_command refuses a command already re-added); the saved values are now moved over to it.
--   titan_summon_cancel (on by default, GAMEPLAY; catalogue H4) stock wait_for_requirements_met_encounter:
--                   the titan waits listened for stonehearth:summon_titan on the population, but it is sent to the game
--                   master, so the placement instructions still showed after the summon; now heard on both.
--   player_color_release (error path; catalogue I1) stock client_state_service.lua: a player who left
--                   (or changed colour) kept the colour booked, so after enough of them a join found no free colour and
--                   raised; leaving frees it, a change moves it, a join with none free drops absent players' bookings.
--   backpack_unload_wait (on by default, GAMEPLAY; catalogue C5) the stock-game twin of
--                   stonehearth_expanded_ace PATCH 35: a backpack unload gives each item 5 s to plan instead of 2 s, and
--                   ends at once when no backpack item left fits the storage (1.1 item 19 leftovers).
--   build_site_drops (on by default, GAMEPLAY; user request 2026-11-26) an item a citizen puts down where it stands (drop
--                   now: sleep, combat, eating, a job change, idle; a builder's wrong material; incapacitation's carried,
--                   backpack and equipment items; leaving the town) inside an active building's box (bounds + 2) is placed
--                   at the nearest spot outside it. Deliberate placements unchanged. ACE's equipment drop: PATCH 109.
--   sleep_off_build_site (on by default, GAMEPLAY; user decision 2026-11-26) an exhausted citizen without a
--                   bed, standing on an active build site, first walks to the nearest spot outside it the topology
--                   connects, then lies down; else where it stands, as stock. One walk per exhaustion: a walk with no
--                   way off is given up (time limit) and the citizen lies down where it stands. ACE's pass-out: PATCH 108.
--   wrong_material_backpack (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.wrong_material_backpack = false;
--                   1.1 item 19) a builder carrying the wrong material for its next chunk put it on the ground; it now
--                   goes into its backpack (as before building a ladder), over its capacity by one when it is full and
--                   backpack_to_storage is on; a backpack already over its capacity (or full with backpack_to_storage
--                   off) still drops it (counted as forced). The item keeps its owner (a
--                   lent worker's material stays its town's, as on the ground).
--   task_start_backpack (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.task_start_backpack = false; 1.1 item
--                   19 option 3; ACE's task starts: stonehearth_expanded_ace PATCH 112) the task starts that first put the
--                   carried item on the ground (eating, sleeping, combat, run to safety, mining, repair, job change,
--                   equipment upgrade, collecting an ingredient, patrols, admiring a fire, the clear_carrying_now
--                   fallback, a conversation, the safety-point wait, ...) put it into the backpack, as the base game does
--                   before a ladder. A full backpack: first into storage (backpack_to_storage's trip) where the task can
--                   wait, else over its capacity by one; only a backpack already over it, or an item no backpack holds,
--                   still goes on the ground (counted as forced). Goes with backpack_to_storage (option 4).
--   backpack_to_storage (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.backpack_to_storage = false; 1.1 item
--                   19 option 4; ACE's callers: stonehearth_expanded_ace PATCH 113) the restock errand start, the idle
--                   drop, a crafter's workshop start, the patrol start (ACE: and the training start) emptied the hands and
--                   backpack on the ground where the citizen stood; it now takes each item to the nearest storage that
--                   takes it, has room and is reachable (the restock director's own storages and filters, one
--                   reservation per item, the next storage when one is full on arrival); what none takes stays in the
--                   backpack. A restock errand waits for the idle unload. Only a backpack left full by such items puts
--                   down as few as frees one place (counted as forced). A trip waits for its path up to an hour of
--                   pathfinder time (game time / game speed: the same number of game ticks at every speed).
--   idle_drop_grace (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.idle_drop_grace = false; 1.1 item 19)
--                   a citizen idle for a moment between two tasks emptied its hands and backpack on the spot; the idle
--                   now breathes twice (about 6 game seconds) first, so the next task takes the items along. ACE: PATCH 110.
--   unreachable_storage_warning (a Settings entry from Beta 4: Gameplay > "Stonehearth Expanded"; applies at once;
--                   OFF by default (opt-in, user 2026-11-28; stonehearth/stonehearth_expanded/defaults.json); switch:
--                   mods.stonehearth_expanded_bugfix.unreachable_storage_warning; a WARNING only, user decision 2026-11-26)
--                   a placed storage nobody can stand next to is never used, silently; its storage window now
--                   says "Nobody can reach this storage" (only there: no notification, no marker), gone once it is
--                   reachable again. The engine's own topology about the storage's adjacent cells (the region the
--                   restock errands' are_connected uses), strict-aware: reachable = strictly connected; unreachable =
--                   no standable cell next to it, or every citizen a definite "no"; a queued colouring = no verdict
--                   (Beta 3 shipped it off because the non-strict answer said "connected" while recolouring). A few
--                   storages every 2 s. Stock and ACE games alike (the window part: baked
--                   stonehearth/ui/stonehearth_expanded/storage_unreachable.js).
--   combat_order_probe, combat_order_probe_path, combat_order_probe_reach (diagnostic, logging only; OFF by default,
--                   opt-in: mods.stonehearth_expanded_bugfix.combat_order_probe = true; 1.1 item 18) counts combat orders
--                   that made no task (stock _issue_command_to_unit's silent returns: a task record already there, no
--                   task group), the order path's search (time to solved, restarts, exhausted) and order spots the
--                   topology does not connect. A report every 5 min; nothing changes. ACE's half: its PATCH 111.
--   kite_finish     (GAMEPLAY OPTION, ON by default since 2026-12-05: Settings > Gameplay "Expanded's Ranged Kiting";
--                   mods.stonehearth_expanded_bugfix.kite_finish = false to turn off; user yes 2026-12-04 + 12-05, item 29)
--                   a ranged unit's kite walk away from a melee target within 10 blocks holds its next shot until the
--                   unit is 12 blocks from it, the walk ends, the target changes or the unit leaves its leash, at most
--                   1.5 game s, once per shot (stock: the next ready shot stops the walk at once). Stock and ACE games.
--   order_hold      (on by default, GAMEPLAY: move orders; mods.stonehearth_expanded_bugfix.order_hold = false to turn
--                   off; user yes 2026-12-04, Public release 1.0 item 18) a unit given a move order (individual or party)
--                   stands still while its order path is planned, at most 30 real s, instead of going on with its task:
--                   stock restarts the path search whenever the unit has moved 2 blocks, so a patrolling or hauling
--                   fighter in a big town never got a long order path. Stock and ACE games.
--   party_spot_fallback (on by default, GAMEPLAY: party move orders; mods.stonehearth_expanded_bugfix.party_spot_fallback
--                   = false to turn off; user yes 2026-12-04, Public release 1.0 item 18 follow-up) a party member whose
--                   formation spot for a party MOVE order is not connected to it (the topology question the order's
--                   own wait asks) goes to the party's own spot (the point the player clicked) when that one is
--                   connected; stock's order waits for its spot and the member keeps working ("ignores" the order).
--                   Connected spots, other orders and members for whom neither spot is connected: stock. Stock and ACE.
--   topo_probe      (diagnostic, logging only; OFF by default, opt-in: mods.stonehearth_expanded_bugfix.topo_probe = true;
--                   Public release 1.0 item 18) for a unit whose order spot the topology does not connect (the order
--                   waits): the cells' nav state, an A* of its own, a line and a two-sided walk over standable cells,
--                   doors / ladders around an enclosed side: one verdict line per unit (cut off, a topology artefact,
--                   off the nav grid). A report every 5 min; TP.check_orders() for the kite test. Stock and ACE games.
--   The other mod (0.99.1) comparison, stock half (each on by default, switch mods.stonehearth_expanded_bugfix.<name> = false to turn
--   off; with the other mod: see PAIRS near the top; details in its section near the end of this file):
--   remove_children_gone (error path, the twin) taking a parent's children out skips a child a sibling's removal destroyed.
--   storage_filter_dead_item (error path, the twin) a storage filter change goes on past a destroyed item still listed.
--   cancel_rescue_task (BEHAVIOUR, needs a play test; the twin) the Cancel tool on a downed hearthling ends the rescue (its
--                   task too, not only its mark), as the Rescue toggle does.
--   combat_shuffle_offworld (error path, the twin) no combat sidestep for a fighter or target that is not in the world.
--   join_combat_offworld (error path, the twin; games without ACE) a party member not in the world is left out of the
--                   join-the-fight choice.
--   water_top_layer_height (error path, the twin stock half; games without ACE) a removed top water layer takes the
--                   height down with it (stock: an assert at every evaporation check afterwards).
--   reembark_reject_once (error path, the twin) the re-embark offer takes one answer.
--   sleep_alarm_sweep (leak, exact; the twin stock half; games without ACE) dead go-to-sleep alarms are swept out of the
--                   calendar's lists now and then (stock keeps them until their hour / midnight, thousands a day).
--   calendar_whole_units (display, the twin) exactly one hour / day counts as one ("1 h", not "0 h 60 min").
--   ladder_builder_requests (save size, forward only; the twin) a destroyed support-ladder builder lets go of its
--                   requests (pairs already in a save stay).
--   teleport_cooldown_alarm (leak + display, the twin; applied at load) a teleporter's midnight cooldown alarm ends with
--                   the cooldown, and the "on cooldown" note is updated.
--   hostility_memo_dead (leak, memory only; the twin) a town's hostility memo drops destroyed visitors now and then.
--   trade_release_once (exact, multiplayer; the twin) a finished trade does not release its items again at its clean-up.
--   trade_empty_request (exact, multiplayer; the twin) an item taken back out of a trade request no longer fails it.
--   harvest_crop_gone (error path, the twin stock half; games without ACE) a crop that is gone after the harvest
--                   animation is not harvested.
--   ingredient_pack_match (BEHAVIOUR, needs a play test; the twin; stock and ACE games) a crafting order that goes on with
--                   ingredients already in the crafter's pack crosses off the recipe rows those items really are (uri or
--                   material, by the rules of the game's own pickups), not the first rows of the list; an item that is no
--                   ingredient crosses off nothing; the items are matched to the rows all at once (since 2026-12-12; with
--                   the other mod ours runs in place of the twin).
--   fixture_ghost_cancel (BEHAVIOUR, needs a play test; the twin, forward only; stock and ACE games; applied at load) a
--                   building no longer waits forever for a furniture ghost the player cancelled: the node lets go of
--                   it, as a reload does.
--   sales_shelf_root_quality (BEHAVIOUR, economy, needs a play test; the twin stock half; games without ACE) the sales shelf
--                   prices a packed item with the quality of its full-sized form (the higher of the two).
--   placed_count_nil_uri (error path, exact; the twin; stock and ACE games; applied at load) a placement whose item has no
--                   root form in the catalog is not counted as placed (stock: a script error per placement).
--   restore_pile_release (exact; the twin; stock and ACE games; applied at load) a dirt pile whose Restore terrain project
--                   is gone (cancelled) gets its button back (stock: restoring for good); old stuck piles at load while
--                   no restore project exists.
--   The other mod gameplay fixes, stock half (GAMEPLAY, user decision 2026-12-05, on by default, play test follows;
--   our notes; stock and ACE games):
--   trap_spawn_ground (the twin; applied at load) a trapped animal is not spawned where it would be lifted 2+ blocks (onto
--                   a tree crown): the straight walk from the trap is tried to nearer points, else no spot this try.
--   shuffle_list_uniform (the twin; applied at load) radiant.util.shuffle_list gives every order the same chance (new
--                   worlds' tile order, travelers' itineraries, conversation partners); saved orders stay.
--   scenario_random_order (the twin; applied at load) world generation really shuffles the "random" priority scenarios
--                   (with the world's generator); new worlds only.
--   storm_pick_town (the twin, multiplayer; applied at load) a lightning strike's citizen is picked evenly across the
--                   players' towns (single player: the same pick as stock).
--   stairs_hole_keep (the twin; applied at load, template part at required_loaded) stairs keep the holes cut into them, in
--                   copies, turned placements and template previews / placements.
--   stairs_material_change (BUILDING, own find 2026-12-05 play test; no other mod twin; applied at load) a material picked for
--                   placed stairs in the building editor is kept (stock drops it: a stairs copy with only another
--                   material counts as unchanged).
--   chase_far_route (the twins; games without ACE, or without the other mod) a hostile chase more than 16 blocks away takes
--                   an A* route (roads, firmer ground) when it is at least 15 % faster than the straight line.
--   chase_continue_path (the twin; games without ACE, or without the other mod) a chase at the end of a partial path walks the found
--                   next part instead of the old path.

if rawget(_G, 'stonehearth_expanded_bugfix') ~= nil then
   radiant.log.write_('stonehearth_expanded_bugfix', 0, 'stonehearth_expanded_bugfix: already loaded (baked copy), this copy does nothing')
   return stonehearth_expanded_bugfix
end

stonehearth_expanded_bugfix = {}

local function log(msg)
   -- write_ uses its third argument as a string.format format (radiant/modules/log.lua:28-38), so '%' is escaped: a
   -- percentage or an error text in msg must not throw inside the caller
   radiant.log.write_('stonehearth_expanded_bugfix', 0, (('stonehearth_expanded_bugfix: ' .. tostring(msg)):gsub('%%', '%%%%')))
end

-- Switches: the one rule of all our mods (pre-beta review 2026-11-22): off = false / 0 / "0" / "false" / "off" (gives
-- false), on = true / 1 / "1" / "true" / "on" (gives true), unset = the default. A valued setting passes `valid`, a test
-- that lets it give other values too (a number, a numeric string as its number, or a lower-case word such as "log").
-- Anything else is the default, with one log line. number_config is for settings that are a number, not a switch.
local SWITCH_OFF = { ['0'] = true, ['false'] = true, ['off'] = true }
local SWITCH_ON = { ['1'] = true, ['true'] = true, ['on'] = true }
local switch_warned = {}
local function not_a_value(full_key, raw, default, want)
   if not switch_warned[full_key] then
      switch_warned[full_key] = true
      log(string.format('setting %s = %s is not %s; its default (%s) is used', full_key, tostring(raw), want, tostring(default)))
   end
   return default
end
local function config(key, default, valid)
   -- (a key that starts with "mods." is a whole setting name, e.g. one the UI half of a fix reads too)
   local full_key = key:find('^mods%.') and key or ('mods.stonehearth_expanded_bugfix.' .. key)
   local ok, raw = pcall(radiant.util.get_global_config, full_key, nil)
   if not ok or raw == nil then
      return default
   end
   local v = raw
   if type(v) == 'string' then
      local s = v:lower():match('^%s*(.-)%s*$')
      if SWITCH_OFF[s] then
         v = false
      elseif SWITCH_ON[s] then
         v = true
      else
         v = tonumber(s) or s
      end
   end
   if v == false or v == 0 then
      return false
   elseif v == true or v == 1 then
      return true
   elseif valid and valid(v) then
      return v
   end
   return not_a_value(full_key, raw, default,
         'a switch value (off: false / 0 / "0" / "false" / "off"; on: true / 1 / "1" / "true" / "on")')
end
local function number_config(key, default)
   local full_key = 'mods.stonehearth_expanded_bugfix.' .. key
   local ok, raw = pcall(radiant.util.get_global_config, full_key, nil)
   if not ok or raw == nil then
      return default
   end
   if raw == false then
      return 0
   end
   return tonumber(raw) or not_a_value(full_key, raw, default, 'a number')
end
stonehearth_expanded_bugfix._config_rule = { config = config, number_config = number_config }   -- (offline test)

local function same_span(fn, file, first, last)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string' and info.source:find(file, 1, true) ~= nil
         and info.linedefined == first and info.lastlinedefined == last
end

-- The other mod fixes some of the same bugs as this mod. One fix per bug, the better one,
-- in either load order (our notes, 2026-12-05). Only the path of the file a function was defined in is read
-- (debug.getinfo, as same_span does); nothing of the other mod's code is used. Per fix, by its name in PAIRS.ROWS:
--   pair  the other mod's fix of the bug replaces the same function and checks first that it is the stock one (else it skips).
--         Ours stands down only when the function in that slot was defined in the other mod's patch file for the bug (the other mod went
--         first); otherwise ours applies and the other mod's check then skips the other mod's. Either order: exactly one fix. Where ours can
--         take the slot exactly with the other mod first (best-of-2 (d), user rule 2026-12-05: ours runs), it does instead of
--         standing down: death_effect_unplaced (over the twin), combat_music_threat (takes the twin's slot); see each fix.
--   keep  the other mod's fix is the better one, or ours would make the other mod skip more fixes than this one: ours stands down whenever
--         another mod is installed ("another mod is installed"), and at the first game loop a check logs whether the other mod's fix really holds
--         the slot (a WARNING when it does not: then neither mod fixes that bug in this game).
--   ace   the other mod installs its fix of this bug in games with ACE only: there as keep; in games without ACE as pair when
--         the other mod's file for those games is listed (noace), else ours applies.
--   later (D.0, the user's rule of 2026-12-06: ours overtakes the other mod's twin of a bug both mods fix, the other mod's fixes of other
--         bugs keep running) with the other mod installed the fix is decided at the first game loop (PAIRS.later): the other mod installs on
--         radiant:required_loaded (no ACE) or on ACE's event inside it, so by then the other mod is in place in either load order.
--         The fix then takes from the other mod's twin (row.files) only the slot of this bug, or goes over it, and leaves the rest
--         of the other mod's; it applies as usual when the other mod's twin is off. The fix returns PAIRS.LATER, which _apply logs as such.
--         Where the other mod installs its twin in games with ACE only (permit_earliest_expiry), only those games wait for the loop.
-- A fix with no row has no twin in the other mod (the other mod has no fix of that bug): it applies with the other mod too.
local PAIRS = { watched = {}, order = {}, OTHER_MOD = 'aoc',   -- OTHER_MOD: the name the other mod uses (its global, mod-list entry, patch folder)
               LATER = setmetatable({}, { __tostring = function() return 'decided at the first game loop' end }) }
stonehearth_expanded_bugfix._pairs = PAIRS                                               -- (offline test)
do
   local function R(mode, slot, files, get, noace)
      return { mode = mode, slot = slot, files = files, get = get, noace = noace }
   end
   local function M(path, method)                -- the function in a slot, read when the check runs
      return function()
         local cls = radiant.mods.require(path)
         if type(cls) == 'table' and type(rawget(cls, '_base_action')) == 'table' then
            cls = rawget(cls, '_base_action')    -- (a compound action's factory: the action class is its base action)
         end
         return cls[method]
      end
   end
   PAIRS.ROWS = {
      clock_repair = R('pair', 'TimeTracker:increment_now', { 'v995_realtime_clock.lua' }),
      cooldown_stall = R('pair', 'WaitForGlobalAttackCooldown:start_thinking', { 'v376_waiter.lua' }),
      death_effect_unplaced = R('pair', 'RunDeathEffect:run', { 'v689_nearbyunits.lua' }),
      target_table_untrace = R('pair', 'TargetTable:clear / destroy', { 'v290_wins.lua' }),
      combat_music_threat = R('pair', 'PopulationFaction:_update_threat_level', { 'v926_workermusic.lua' }),
      faction_destroyed_listeners = R('pair', 'PopulationFaction:_update_threat_level', { 'v926_workermusic.lua' }),
      feed_data_missing = R('pair', 'EatFeedAdjacent:run', { 'v1120_dashguards.lua' }),
      ladder_worker_unplaced = R('pair', 'BuildLadderAdjacent:run', { 'v1120_dashguards.lua' }),
      combat_shuffle_level = R('pair', 'CombatIdleShuffle:_calculate_destination', { 'v180_ledgeshuffle.lua' }),
      panic_second_threat = R('pair', 'PanicWatcher:_set_panicking / StopPanicking:run', { 'v1057_panicowner.lua' }),
      safety_point_shared = R('pair', 'RunToSafety:start', { 'v1115_alarmbanner.lua' }),
      opinion_keep_extreme = R('pair', 'OpinionatedTrait:_get_extreme_sentiment', { 'v554_opinionated.lua' }),
      desires_tracker_log_warn = R('pair', 'DesiresTracker:unrequest_item / unrequest_material', { 'v1224_logwarn.lua' }),
      daily_report_bulletin_pair = R('pair', 'the daily report script\'s destroy', { 'v1238_dailyreportpair.lua' }),
      -- (worldgen_flora_leftovers: D.0 2026-12-11, the other mod first: ours takes place_flora from the twin; ours first: the twin skips)
      worldgen_flora_leftovers = R('pair', 'Landscaper:place_flora', { 'v1227_floraorphan.lua' }),
      commands_restore_state = R('pair', 'CommandsComponent:restore', { 'v661_cmdrestore.lua' }),
      titan_summon_cancel = R('pair', 'WaitForRequirementsMetEncounter:_create_cancellation_listener', { 'v505_titancancel.lua' }),
      player_color_release = R('pair', 'ClientStateService:add_player / remove_player', { 'v621_colorfree.lua' }),
      remove_children_gone = R('pair', 'radiant.entities.remove_all_children', { 'v1281_childgone.lua' }),
      storage_filter_dead_item = R('pair', 'StorageComponent:_filter_item', { 'v1343_steam.lua' }),
      combat_shuffle_offworld = R('pair', 'CombatIdleShuffle:_choose_destination', { 'v1407_shuffle.lua' }),
      join_combat_offworld = R('pair', 'JoinCombat:_update_think_output', { 'v1282_stab.lua' }),
      reembark_reject_once = R('pair', 'ReembarkationEncounter:_on_reject', { 'v1355_reembark_no.lua' }),
      calendar_whole_units = R('pair', 'CalendarService:convert_to_date / get_converted_elapsed_time', { 'v1097_world.lua' }),
      hostility_memo_dead = R('pair', 'PopulationFaction:_get_threat_level', { 'v733_memory.lua' }),
      trade_release_once = R('pair', 'Trade:destroy', { 'v1496_closed_trade.lua' }),
      trade_empty_request = R('pair', 'Trade:accept / remove_requests', { 'v1498_trade_requests.lua' }),
      sales_shelf_root_quality = R('pair', 'PlayerMarketStallComponent:sell_next_items', { 'v1348_trade.lua' }),
      placed_count_nil_uri = R('pair', 'Inventory:update_placeable_items_placed', { 'v1157_placedcount.lua' }),
      restore_pile_release = R('pair', 'BuildingService:restore_terrain_command / TerrainRestoration:restore', { 'v1344_terrainrestore.lua' }),
      -- The other mod gameplay fixes, stock half (our notes; applied at file load, before the other mod's install)
      trap_spawn_ground = R('pair', 'TrappingGroundsComponent:_get_actual_spawn_location', { 'v1519_trapspawn.lua' }),
      shuffle_list_uniform = R('pair', 'radiant.util.shuffle_list', { 'v581_shuffle.lua' }),
      scenario_random_order = R('pair', 'ScenarioIndex:_sort_scenarios', { 'v582_scenarioshuffle.lua' }),
      storm_pick_town = R('pair', 'ThunderstormWeather / TitanstormWeather:_select_random_player_character', { 'v611_stormpick.lua' }),
      stairs_hole_keep = R('pair', 'StairsData:_new / dangerous_rotate', { 'v520_stairshole.lua' }),

      missing_effect = R('keep', 'EffectTracks (a stand-in for a missing effect)', { 'v1120_dashguards.lua' }),
      threat_menace_listener = R('later', 'AvoidThreateningEntities:_observe_threat', { 'v120_wins.lua' }),
      -- (heal_score_gone: no row since best-of-2; ours runs over the other mod's scorer, see its section)
      healer_observer_cleanup = R('keep', 'FindHealableTargetObserver:destroy', { 'v200_wins.lua' }),
      -- (campaign_subtype_late: no row since D.0 2026-12-12: ours runs with the other mod; it holds CampaignCategoryManager:activate with a
      -- stock copy at its apply, so the other mod's fix steps aside at its install, or takes it back from the twin; see the fix)
      -- (sleep_interrupted_rest: no row since D.0 2026-12-12: ours runs with the other mod, also clears an old ACE save's stale start;
      -- with the other mod first it puts back the function under the other mod's fix in finish_sleeping, see the fix)
      path_backoff_per_target = R('keep', 'FindPathToEntity:start_thinking', { 'v821_pathbackoff.lua' },
            M('stonehearth.ai.actions.find_path_to_entity', 'start_thinking')),
      -- (social_value_missing: D.0 2026-12-11, with the other mod decided at the first game loop: ours goes over the twins)
      social_value_missing = R('later', 'ConversationInitiate:_on_social_attr_changed', { 'v1120_dashguards.lua' },
            M('stonehearth.ai.actions.conversation.conversation_initiate_action', '_on_social_attr_changed')),
      combat_keep_backpack = R('keep', 'DropBackpackContentsOnGround:run', { 'v839_combatdrop.lua' },
            M('stonehearth.ai.actions.drop_backpack_contents_on_ground_action', 'run')),
      -- (talk_under_orders: D.0 2026-12-12, with the other mod decided at the first game loop: ours takes can_talk_to_entity from the twin
      -- and wraps the stock one captured at file load)
      talk_under_orders = R('later', 'ConversationService:can_talk_to_entity', { 'v923_ordertalk.lua' },
            M('stonehearth.services.server.conversation.conversation_service', 'can_talk_to_entity')),
      -- (cancel_rescue_task: no row since D.0, 2026-12-11: ours runs with the other mod. Ours wraps remove_previous_task_on_item, one
      -- level above the twin's slot (remove_town_tasks_on_item), and ends the rescue before stock's cancel runs, so the twin
      -- finds no rescue request and passes through, in either load order.)
      ladder_builder_requests = R('keep', 'LadderBuilder', { 'v1421_ladderhandles.lua' }),
      -- (backpack_unload_wait: D.0 2026-12-11, the user: our 5 s replaces the other mod's 30 s; with the other mod decided at the first game loop:
      -- ours goes over the twin's get_break_timeout for our loop only; see the fix)
      backpack_unload_wait = R('later', 'LooperAction:get_break_timeout ("empty backpack")', { 'v838_backpackloop.lua' }),
      task_start_backpack = R('keep', 'the drop actions', {}),
      backpack_to_storage = R('keep', 'the drop actions', {}),
      speed_cap = R('keep', 'the game speed (feature, not a bug fix)', {}),

      chase_repath = R('ace', 'ChaseEntity:run', { 'v584_chasecontinue.lua' },
            M('stonehearth.ai.actions.chase_entity_action', 'run')),
      -- (permit_earliest_expiry: D.0 2026-12-11, the other mod installs its fixes in ACE games only: there decided at the first
      -- game loop, ours takes _start_expire_timer from the twin, its other fix keeps running; see the fix)
      permit_earliest_expiry = R('later', 'WorkerPermitManager:_start_expire_timer', { 'v973_permitearly.lua' },
            M('stonehearth.lib.worker.worker_permit_manager', '_start_expire_timer')),
      nearby_items_early_end = R('ace', 'GetNearbyItems:start_thinking', { 'v878_nearbyowner.lua' },
            M('stonehearth.ai.actions.get_nearby_items_action', 'start_thinking')),
      -- best-of-3 (the user's rule of 2026-12-05 ~14:50: the BETTER fix runs): the other mod's fix is the better fix of this
      -- bug (graded in our notes; see the fix's section), and the other mod installs it only in games with ACE: there
      -- ours stands down, without ACE ours applies. (ingredient_pack_match left this list on 2026-12-12, D.0: ours does
      -- what the twin does and runs in its place.)
      jungle_day_restore = R('ace', 'Buff:_create_script_controller (its Jungle Day takeover)', { 'v369_sproutingowner.lua' },
            M('stonehearth.components.buffs.buff', '_create_script_controller')),
      attributes_untyped_entries = R('ace', 'AttributesComponent:_recalculate', { 'v565_visibleclamp.lua' },
            M('stonehearth.components.attributes.attributes_component', '_recalculate')),
      -- (dispatch_abandon_keep: D.0 2026-12-11, ours goes over the other mod's fix (and the twin, another bug) in either load order;
      -- with ACE at the first game loop; see the fix)
      dispatch_abandon_keep = R('later', 'DispatchQuestEncounter:_on_abandon', { 'v547_dispatch_abandon.lua' }),
      -- The other mod installs its whole chase family (the twin run copy, the twins) in games with ACE only:
      -- there ours stands down like chase_repath (taking the slots would make the other mod skip the twins, fixes of
      -- other bugs); without ACE the other mod has no twin and ours applies
      chase_continue_path = R('ace', 'ChaseEntity:run', { 'v584_chasecontinue.lua' },
            M('stonehearth.ai.actions.chase_entity_action', 'run')),
      chase_far_route = R('ace', 'ChaseEntity:_get_direct_path_to_entity', { 'v868_chaseroads.lua' },
            M('stonehearth.ai.actions.chase_entity_action', '_get_direct_path_to_entity')),
   }
end
-- true when fn was defined in the other mod's file <file>
function PAIRS.holds(fn, file)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string'
         and (info.source:gsub('\\', '/')):find(PAIRS.OTHER_MOD .. '/patches/' .. file, 1, true) ~= nil
end
function PAIRS.ace()                              -- ACE loaded, or in the mod list (fixes applied at file load)
   if rawget(_G, 'stonehearth_ace') ~= nil then
      return true
   end
   local ok, mods = pcall(function() return radiant.resources.get_mod_list() end)
   if ok and type(mods) == 'table' then
      for _, name in ipairs(mods) do
         if name == 'stonehearth_ace' then
            return true
         end
      end
   end
   return false
end
-- At the top of a fix: 'another mod is installed' for a keep row (an ace row: in a game with ACE) when another mod is installed (other mod:
-- whether it is, for fixes applied at file load, before the other mod's global exists), and its slot check is registered; else nil.
function PAIRS.early(name, other_mod)
   local row = PAIRS.ROWS[name]
   if other_mod == nil then
      other_mod = rawget(_G, PAIRS.OTHER_MOD) ~= nil
   end
   if row == nil or not other_mod or row.mode == 'pair' or row.mode == 'later' or (row.mode == 'ace' and not PAIRS.ace()) then
      return nil
   end
   if row.get ~= nil and not PAIRS.watched[name] then
      PAIRS.watched[name] = true
      PAIRS.order[#PAIRS.order + 1] = name
   end
   return 'another mod is installed'
end
-- The other mod installed: its global (set when its server script loaded), or in the mod list
function PAIRS.installed()
   if rawget(_G, PAIRS.OTHER_MOD) ~= nil then
      return true
   end
   local ok, mods = pcall(function() return radiant.resources.get_mod_list() end)
   if ok and type(mods) == 'table' then
      for _, name in ipairs(mods) do
         if name == PAIRS.OTHER_MOD then
            return true
         end
      end
   end
   return false
end
-- The row's file of the other mod that defined fn (the other mod's twin of this bug holds that slot), or nil
function PAIRS.file(name, fn)
   local row = PAIRS.ROWS[name]
   for _, file in ipairs(row and row.files or {}) do
      if PAIRS.holds(fn, file) then
         return file
      end
   end
   return nil
end
-- A 'later' row with the other mod installed: decide() runs at the first game loop (after the other mod's install, in either load order) and
-- returns nil (applied) or the reason; the fix returns PAIRS.LATER, which _apply logs as such.
function PAIRS.later(name, decide)
   radiant.on_game_loop_once('stonehearth_expanded_bugfix ' .. name .. ' (after the other mod)', function()
      local ok, why = pcall(decide)
      if not ok then
         log(name .. ': NOT applied at the first game loop (error: ' .. tostring(why) .. ')')
      elseif why then
         log(name .. ': NOT applied at the first game loop (' .. tostring(why) .. ')')
      else
         log(name .. ': applied at the first game loop (after the other mod\'s install)')
      end
   end)
   return PAIRS.LATER
end
-- After a fix found its class, before its own stock check: the reason to stand down when one of the given slot functions
-- was defined in the other mod's patch file for this bug (the other mod went first); else nil, and ours applies (the other mod's check then skips).
function PAIRS.pair(name, ...)
   local row = PAIRS.ROWS[name]
   local files = row and row.files
   if row and row.mode == 'ace' then
      files = row.noace                          -- (in a game with ACE and the other mod, PAIRS.early stood down already)
   elseif row and row.mode ~= 'pair' then
      files = nil
   end
   if files == nil then
      return nil
   end
   for i = 1, select('#', ...) do
      local fn = select(i, ...)
      for _, file in ipairs(files) do
         if PAIRS.holds(fn, file) then
            return string.format('another mod\'s fix of this bug holds %s (%s)', row.slot, file)
         end
      end
   end
   return nil
end
function PAIRS.where(fn)
   if type(fn) ~= 'function' then
      return 'a ' .. type(fn)
   end
   local info = debug and debug.getinfo and debug.getinfo(fn, 'S')
   if not info then
      return 'a function'
   end
   local src = (tostring(info.source):gsub('\\', '/'):gsub('^@', ''))
   if #src > 120 then
      src = '...' .. src:sub(-117)
   end
   return string.format('%s:%s-%s', src, tostring(info.linedefined), tostring(info.lastlinedefined))
end
-- The other mod's fix of a bug can sit under a wrapper: a third mod (or another patch of the other mod) that replaced the
-- function later and calls the one it replaced (one user's game, 2026-12-16: Prioritize wraps FabricateChunk:_start_item_finder
-- and CollectBuildingMaterial:start_thinking over the other mod's fixes, and the slot check called that "neither mod fixes
-- this bug"). Looks through the functions fn keeps as upvalues, at most 4 levels down and 64 functions, for one defined in
-- the other mod's file; returns the first one found, or nil. Only debug.getupvalue / debug.getinfo are read; nothing is
-- called or changed.
function PAIRS.under(fn, file)
   if type(fn) ~= 'function' or not debug or type(debug.getupvalue) ~= 'function' then
      return nil
   end
   local seen, queue, head, n = { [fn] = true }, { { fn, 0 } }, 1, 0
   while queue[head] ~= nil do
      local f, depth = queue[head][1], queue[head][2]
      head = head + 1
      for i = 1, 255 do
         local ok, name, v = pcall(debug.getupvalue, f, i)
         if not ok or name == nil then
            break
         end
         if type(v) == 'function' and not seen[v] then
            seen[v] = true
            n = n + 1
            if PAIRS.holds(v, file) then
               return v
            end
            if n >= 64 then
               return nil
            end
            if depth + 1 < 4 then
               queue[#queue + 1] = { v, depth + 1 }
            end
         end
      end
   end
   return nil
end
-- At the first game loop: for each fix of ours that stood down for "another mod is installed" (and has a slot to look at), is
-- the other mod's fix of the bug really in that slot (or under a wrapper that calls it)?
function PAIRS.check()
   for _, name in ipairs(PAIRS.order) do
      local row = PAIRS.ROWS[name]
      local ok, fn = pcall(row.get)
      local held, under
      for _, file in ipairs(row.files) do
         if ok and PAIRS.holds(fn, file) then
            held = file
            break
         end
      end
      if ok and not held then
         for _, file in ipairs(row.files) do
            if PAIRS.under(fn, file) ~= nil then
               under = file
               break
            end
         end
      end
      local where = ok and PAIRS.where(fn) or ('not found: ' .. tostring(fn))
      if held then
         log(string.format('%s: the other mod\'s fix holds %s (%s)', name, row.slot, held))
      elseif under then
         log(string.format('%s: the other mod\'s fix (%s) is under a wrapper in %s (%s); the wrapper calls it, so it still runs',
               name, under, row.slot, where))
      elseif ok and where:find(PAIRS.OTHER_MOD .. '/patches/', 1, true) then
         log(string.format('%s: %s is held by another patch of the other mod (%s); its fix may sit under it', name, row.slot,
               (where:gsub('^.*' .. PAIRS.OTHER_MOD .. '/patches/', ''))))
      else
         log(string.format('%s: WARNING: the other mod\'s fix does not hold %s (%s): ours stood down, so neither mod fixes this bug in this game',
               name, row.slot, where))
      end
   end
end

-- For the opt-in gameplay fixes: returns a function to call whenever the fix changed a decision; it writes
-- "<tag>: <describe()>" at most once per real-time minute (the first call writes at once), so a play-test log shows what
-- the fix did. radiant.get_realtime is the real-time tracker's clock in seconds.
local function every_minute(tag, describe)
   local last
   return function()
      local ok, now = pcall(radiant.get_realtime)
      if not ok or type(now) ~= 'number' then
         return
      end
      if last == nil or now - last >= 60 then
         last = now
         local okd, text = pcall(describe)
         log(tag .. ': ' .. (okd and tostring(text) or ('(no count: ' .. tostring(text) .. ')')))
      end
   end
end

-- GUARD missing_effect ---------------------------------------------------------------------------------------------------
local TRACKS_FILE = 'radiant/modules/effects/effect_tracks.lua'
local MISSING_EFFECT_MS = 1000          -- as stock's missing-animation fallback (effect_tracks.lua:63)

local function fix_missing_effect()
   local other_early = PAIRS.early('missing_effect')
   if other_early then
      return other_early
   end
   if not config('missing_effect', true) then
      return 'off (mods.stonehearth_expanded_bugfix.missing_effect = false)'
   end
   local ok, ET = pcall(radiant.mods.require, 'radiant.modules.effects.effect_tracks')
   if not ok or type(ET) ~= 'table' then
      return 'EffectTracks not found'
   end
   if not same_span(ET.__init, TRACKS_FILE, 16, 191) or type(ET._cleanup) ~= 'function' then
      return 'EffectTracks is not the stock one (effect_tracks.lua:16-191)'
   end
   local load_json = radiant.resources.load_json
   local set_timer = radiant.gamestate.set_timer
   local stock_init = ET.__init
   local exists = {}            -- effect path -> true / false (resources do not change after loading)
   local missing_runs = 0
   local ran = false

   -- a missing effect: what stock sets up before reading the file, minus the effect-list entry, and a 1 s finish timer
   -- that does what stock's finish timer does (effect_tracks.lua:167-187)
   local function start_missing(self, mgr, entity, effect_path, effect_name)
      self._mgr = mgr
      self._name = effect_name
      self._running = true
      self._entity = entity
      self._effect_path = effect_path
      self._cleanup_on_finish = true
      self._finish_timer = set_timer(effect_name, MISSING_EFFECT_MS, function()
            self._finish_timer = nil
            if self._running then
               self._running = false
               if self._cleanup_on_finish then
                  self:_cleanup()
               end
               local finished_cb = self._finished_cb
               if finished_cb then
                  finished_cb()
               end
            end
         end)
   end

   ET.__init = function(self, mgr, entity, effect_path, effect_name, start_time, trigger_handler, args)
      if effect_path == nil then                                      -- (stock always passes a path)
         return stock_init(self, mgr, entity, effect_path, effect_name, start_time, trigger_handler, args)
      end
      local known = exists[effect_path]
      if known == nil then
         known = effect_path ~= nil and load_json(effect_path, true, false) ~= nil
         exists[effect_path] = known
         if not ran then
            ran = true
            log('missing_effect: patched code is running')
         end
         if not known then
            local okuri, uri = pcall(function() return entity:get_uri() end)
            log(string.format('missing_effect: %s asked for effect "%s" (%s), which does not exist: played as a 1 s pause instead of three script errors (logged once per path)',
                  okuri and tostring(uri) or '?', tostring(effect_name), tostring(effect_path)))
         end
      end
      if known then
         return stock_init(self, mgr, entity, effect_path, effect_name, start_time, trigger_handler, args)
      end
      missing_runs = missing_runs + 1
      stonehearth_expanded_bugfix._missing_effect_runs = missing_runs                -- (offline test)
      start_missing(self, mgr, entity, effect_path, effect_name)
   end
end

-- GUARD clock_repair -----------------------------------------------------------------------------------------------------
local TRACKER_FILE = 'radiant/controllers/time_tracker_controller.lua'

local function fix_clock_repair()
   if not config('clock_repair', true) then
      return 'off (mods.stonehearth_expanded_bugfix.clock_repair = false)'
   end
   local ok, TT = pcall(radiant.mods.require, 'radiant.controllers.time_tracker_controller')
   if not ok or type(TT) ~= 'table' then
      return 'TimeTracker not found'
   end
   local twin_why = PAIRS.pair('clock_repair', TT.increment_now)
   if twin_why then
      return twin_why
   end
   if not same_span(TT.increment_now, TRACKER_FILE, 129, 132) or not same_span(TT.set_now, TRACKER_FILE, 54, 108) then
      return 'TimeTracker is not the stock one (time_tracker_controller.lua:54-108, 129-132)'
   end
   local floor = math.floor
   local ran, held, repaired = false, 0, 0

   TT.increment_now = function(self, delta)
      local sv = self._sv
      if delta < 0 then                                              -- the engine's 32-bit real time wrapped
         held = held + 1
         stonehearth_expanded_bugfix._clock_held = held                            -- (offline test)
         if held == 1 then
            log(string.format('clock_repair: real time stepped back %.3f s (32-bit clock wrap): held instead', -delta))
         end
         delta = 0
      end
      local size, last = sv._bucket_size, sv._last_bucket_processed
      if size and size > 0 and last and last > floor(sv._now / size) + 1 then
         local from = sv._now
         sv._now = last * size
         repaired = repaired + 1
         stonehearth_expanded_bugfix._clock_repaired = repaired                    -- (offline test)
         local waiting = 0
         for _, bucket in pairs(sv._buckets) do
            waiting = waiting + #bucket
         end
         log(string.format('clock_repair: %s tracker now %.3f s was behind its last processed bucket (stalled since a 32-bit clock wrap): resumed at %.3f s, %d timer(s) waiting',
               tostring(self._name or 'a'), from, sv._now, waiting))
      end
      if not ran then
         ran = true
         log('clock_repair: patched code is running')
      end
      self:set_now(sv._now + delta)
   end
end

-- GUARD cooldown_stall (on by default: GAMEPLAY change) ------------------------------------------------------
-- Our catalogue B4 (docs\hunger_combat.md 3.3 / 8.2). Stock wait_for_global_attack_cooldown_action.lua:12-34: a unit
-- that just attacked waits for its global attack recovery with a combat timer of the remaining time. When that timer
-- fires while the cooldown has not quite ended (hclong_200: 0.05 game s early), stock only logs "Aborting attack.
-- Global_attack_recovery on X still not expired." (an error-level line seen in every run) and sets no think output, so the
-- attack chain stays unready and the unit stands there until something else makes it re-think (hclong_200: one archer
-- 78.6 s). Now, on that path only, it waits the rest of the cooldown (the same timer, re-armed for the time left) and then
-- sets the think output as stock does when the timer fires after the end. A cooldown that something extended is waited
-- out the same way (stock's own comment names that case). With the timer on time, stock's code path is unchanged.
local COOLDOWN_FILE = 'stonehearth/ai/actions/combat/wait_for_global_attack_cooldown_action.lua'
local COOLDOWN_EPSILON = 0.000001       -- as stock (line 10)

local function fix_cooldown_stall()
   if config('cooldown_stall', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.cooldown_stall = false; default true)'
   end
   local ok, W = pcall(radiant.mods.load_script, COOLDOWN_FILE)
   if not ok or type(W) ~= 'table' then
      return 'WaitForGlobalAttackCooldown not found'
   end
   local twin_why = PAIRS.pair('cooldown_stall', W.start_thinking)
   if twin_why then
      return twin_why
   end
   if not same_span(W.start_thinking, COOLDOWN_FILE, 12, 34) or not same_span(W.stop_thinking, COOLDOWN_FILE, 36, 41) then
      return 'WaitForGlobalAttackCooldown is not the stock one (' .. COOLDOWN_FILE .. ':12-34, 36-41)'
   end
   local rearmed = 0
   function W:start_thinking(ai, entity, args)
      local state = stonehearth.combat:get_combat_state(entity)

      if not state:in_cooldown('global_attack_recovery') then
         ai:set_think_output()
         return
      end

      local arm
      arm = function()
         local end_time = state:get_cooldown_end_time('global_attack_recovery')
         local duration = end_time - radiant.gamestate.now() + COOLDOWN_EPSILON
         self._timer = stonehearth.combat:set_timer("WaitForGlobalAttackCooldown attack recover", duration, function ()
               if not state:in_cooldown('global_attack_recovery') then
                  ai:set_think_output()
                  return
               end
               rearmed = rearmed + 1                 -- [stonehearth_expanded] stock: log:error('Aborting attack ...') and nothing
               if rearmed == 1 or rearmed % 100 == 0 then
                  log(string.format('cooldown_stall: the recovery timer fired before the cooldown ended; waiting the rest (%d times)', rearmed))
               end
               arm()
            end)
      end
      arm()
   end
end

-- GUARD death_effect_unplaced -------------------------------------------------------------------------------------------
-- Stock run_death_effect_action.lua:8-20 (the first step of both stonehearth:die actions, die_citizen and die_generic):
-- RunDeathEffect:run makes a transient proxy entity, then places it at the dying entity's world grid location. When the
-- dying entity is not in the world (no parent), that location is nil and radiant terrain.lua:78 get_standable_point
-- throws "No matching overload found" (run 20261119_225946, hcpar4x2_200, 23:17:50; 1 of 322 logs). The error unwinds the
-- AI thread to ai_component.lua's loop, which waits until the entity is back in the world and thinks again (the death
-- action is ready at once, health <= 0, and the death then plays out in the world); the proxy, never placed and never
-- given its finished callback, stays for good. Now, on that path only, no proxy is made and the action aborts with
-- ai:abort (the stock way an action gives up, e.g. bump_against_entity_action.lua:20 "no longer in world"): the AI
-- unwinds and waits for the world the same way, without the script error and the leaked entity. A plain return would
-- not be exact: the die chain would go on outside the world (memorialize_death_action.lua:32 throws on the same nil
-- location after making a tombstone; die_generic would kill the entity at once instead of when it is back). With the
-- entity in the world, stock's run is called unchanged (one extra location read first, no side effects).
local DEATH_FILE = 'stonehearth/ai/actions/run_death_effect_action.lua'

local function fix_death_effect_unplaced()
   if not config('death_effect_unplaced', true) then
      return 'off (mods.stonehearth_expanded_bugfix.death_effect_unplaced = false)'
   end
   local ok, RDE = pcall(radiant.mods.load_script, DEATH_FILE)
   if not ok or type(RDE) ~= 'table' then
      return 'RunDeathEffect not found'
   end
   -- best-of-2 (d): another mod loaded first, its fix (the twin, v689_nearbyunits.lua) wraps stock's run in
   -- this slot. Ours goes over it: every unplaced death aborts here first, so the twin's own branch for it never runs, and a
   -- placed death reaches stock's run through the twin as before. (Ours first: the twin's stock check then skips the twin.)
   local over_v689 = PAIRS.holds(RDE.run, 'v689_nearbyunits.lua')
   if not over_v689 and not same_span(RDE.run, DEATH_FILE, 8, 20) then
      return 'RunDeathEffect is not the stock one (' .. DEATH_FILE .. ':8-20)'
   end
   if over_v689 then
      log('death_effect_unplaced: on (another mod loaded first: ours goes over the other mod\'s fix (v689_nearbyunits.lua), whose branch for an unplaced entity then never runs)')
   end
   local stock_run = RDE.run
   local unplaced = 0
   function RDE:run(ai, entity, args)
      if radiant.entities.get_world_grid_location(entity) == nil then
         unplaced = unplaced + 1
         if unplaced == 1 or unplaced % 100 == 0 then
            log(string.format('death_effect_unplaced: %s died outside the world; no death effect proxy, the death waits until it is back (%d times)',
                  tostring(entity), unplaced))
         end
         ai:abort('stonehearth_expanded_bugfix: dying entity is not in the world')
         return
      end
      return stock_run(self, ai, entity, args)
   end
end

-- GUARD ai_destroyed_task_group -----------------------------------------------------------------------------------------
-- Stock ai_component.lua:266-276 AIComponent:remove_personal_task_group calls self._ref_counts:dec_ref(uri) first.
-- AIComponent:destroy (158-218) sets self._ref_counts = nil (200-202). When an entity is destroyed, the engine destroys
-- its components one by one; if the AI component goes first and the buffs component after it, the buffs component's
-- destroy removes each buff (buffs_component.lua:36), a buff with injected AI destroys its AiInjector (buff.lua:294),
-- and AiInjector:destroy (ai_injector.lua:101-130) calls remove_personal_task_group for each injected task group
-- (line 119) on the destroyed AI component: "attempt to index field '_ref_counts' (a nil value)". Seen once, live in
-- rs4x3_200 (4x, goblin raid, town alert on; 00:09:23, via ACE kill_entity -> destroy_entity). The error aborts the
-- rest of that injector's destroy (its observers and components are not removed) and, through the engine's
-- "c++ exception: lua runtime error", the rest of the buffs component's destroy (the remaining buffs are not destroyed).
-- Now, with the AI component destroyed (_ref_counts nil), the call returns: there are no counts left to drop, and
-- stock reaches nothing after the dec_ref on this path either (the task group stays as stock leaves it). Everything
-- else then runs as on a normal destroy. With the component alive, stock's function runs unchanged.
-- The other dec_ref (remove_action, line 323) is already guarded in stock: it returns first when _action_index is nil
-- (lines 313-316), which destroy clears too (_terminate_thread, 669-671). ACE does not override either function.
local AI_FILE = 'stonehearth/components/ai/ai_component.lua'

local function fix_ai_destroyed_task_group()
   if not config('ai_destroyed_task_group', true) then
      return 'off (mods.stonehearth_expanded_bugfix.ai_destroyed_task_group = false)'
   end
   local ok, AIC = pcall(radiant.mods.require, 'stonehearth.components.ai.ai_component')
   if not ok or type(AIC) ~= 'table' then
      return 'AIComponent not found'
   end
   -- With the other mod (best-of-2): the other mod has no fix of this bug. Its fix (v128_slots.lua, another bug: pool
   -- book-keeping) wraps destroy as a pass-through (calls the destroy under it, returns its results, then its own work);
   -- ours does not replace destroy, it only checks the file. When another mod loaded first, the twin in destroy is accepted and the
   -- file is checked through add_action / add_personal_task_group instead.
   local destroy_v128 = PAIRS.holds(AIC.destroy, 'v128_slots.lua')
   if not same_span(AIC.remove_personal_task_group, AI_FILE, 266, 276)
         or not (same_span(AIC.destroy, AI_FILE, 158, 218) or (destroy_v128 and same_span(AIC.add_action, AI_FILE, 244, 253)
            and same_span(AIC.add_personal_task_group, AI_FILE, 255, 264))) then
      return 'AIComponent is not the stock one (' .. AI_FILE .. ':158-218, 266-276; or the other mod\'s fix in destroy with 244-253, 255-264)'
   end
   if destroy_v128 then
      log('ai_destroyed_task_group: on (AIComponent:destroy is the other mod\'s pass-through, v128_slots.lua, another bug, left in place)')
   end
   local stock_remove = AIC.remove_personal_task_group
   local skipped = 0
   AIC.remove_personal_task_group = function(self, uri)
      if self._ref_counts == nil then
         skipped = skipped + 1
         if skipped == 1 or skipped % 100 == 0 then
            log(string.format('ai_destroyed_task_group: task group %s removed from %s after its AI component was destroyed; nothing to do (%d times)',
                  tostring(uri), tostring(self._entity), skipped))
         end
         return
      end
      return stock_remove(self, uri)
   end
end

-- -----------------------------------------------------------------------------------------------------------------------
-- stale_target_drop (on by default since 2026-11-22, GAMEPLAY): stock find_target_observer.lua scores a target out of the unit's sight as 0,
-- except the current primary target ("indirect path to our primary target", 439-506), with no time limit. Without a
-- leash, aggro / distance stays above MIN_MENACE_FOR_COMBAT out to 100 x aggro blocks; no action gives up on a target;
-- and a new target must beat 2x the current one's stored score, which is refreshed only when the unit moves or aggro
-- changes. So a unit keeps a fled enemy as its primary target indefinitely (docs\stale_combat_target.md). With the switch
-- (true = a 10 s grace of game simulation; a number = that many seconds):
--  - when the primary target leaves sight, a timer re-scores it after the grace time; still out of sight, it scores 0
--    and the unit drops it (or takes the best target in sight);
--  - a hostile in the aggro table that comes into sight while the primary target is out of sight makes all targets be
--    re-scored first, so the 2x switch test compares fresh scores.
-- Everything else is stock. Stock file only (ACE replaces the observer: stonehearth_expanded_ace stale_target_drop_ace); with
-- the other mod see below (the other mod has no fix of this bug).
local FTO_FILE = 'stonehearth/ai/observers/find_target_observer.lua'
local function fix_stale_target_drop()
   local mode = config('stale_target_drop', true, function(v) return type(v) == 'number' and v > 0 end)
   if mode ~= true and not (tonumber(mode) and tonumber(mode) > 0) then
      return 'off (mods.stonehearth_expanded_bugfix.stale_target_drop = false; default true, or the grace in seconds)'
   end
   local grace_ms = ((tonumber(mode) or 10) > 1 and tonumber(mode) or 10) * 1000
   local FTO
   for _, uri in ipairs({ 'stonehearth:observers:find_target', FTO_FILE }) do
      local ok, obj = pcall(radiant.mods.load_script, uri)
      if ok and type(obj) == 'table' then FTO = obj; break end
   end
   if type(FTO) ~= 'table' then
      return 'FindTargetObserver not found'
   end
   -- With the other mod (best-of-2): the other mod has no fix of this bug. Its fix (v1447_empty_aggro.lua, a cost fix)
   -- wraps _on_sensor_contents_changed: with an empty aggro table it returns at once (stock only reads then), otherwise
   -- it calls the function under it with the same arguments. When another mod loaded first, ours goes over it (ours must be on
   -- top: its own work runs before and after the function under it); the other four spans check the file. With ours
   -- first, the twin's own check refuses ours (a cost fix only).
   local sensor_v1447 = PAIRS.holds(FTO._on_sensor_contents_changed, 'v1447_empty_aggro.lua')
   if not same_span(FTO._calculate_target_cost_benefit, FTO_FILE, 439, 506)
         or not (sensor_v1447 or same_span(FTO._on_sensor_contents_changed, FTO_FILE, 217, 226))
         or not same_span(FTO._update_all_target_scores, FTO_FILE, 147, 163)
         or not same_span(FTO._update_target_score, FTO_FILE, 165, 188)
         or not same_span(FTO._check_for_target, FTO_FILE, 314, 360) then
      return 'FindTargetObserver is not the stock one (' .. FTO_FILE .. ':147-226, 314-360, 439-506)'
   end
   local now = radiant.gamestate.now
   local n = { dropped = 0, rescored = 0 }
   local orig_score, orig_sensor = FTO._calculate_target_cost_benefit, FTO._on_sensor_contents_changed
   local function primary(self)
      local cs = rawget(self, '_combat_state')
      return cs and cs:get_primary_target()
   end
   local function out_of_sight(self, target)
      local sensor = rawget(self, '_sight_sensor')
      return sensor ~= nil and not sensor:contains_contents(target:get_id())
   end
   local function count(kind, self, target)
      n[kind] = n[kind] + 1
      if n[kind] == 1 or n[kind] % 50 == 0 then
         log(string.format('stale_target_drop: %s (%s, target %s); %d times',
               kind == 'dropped' and 'a primary target out of sight past the grace time was dropped' or
               'a hostile came into sight while the primary target was out of sight; targets re-scored',
               tostring(rawget(self, '_entity')), tostring(target), n[kind]))
      end
   end
   local arm
   arm = function(self, target)
      if rawget(self, '_stonehearth_expanded_oos_timer') then return end
      self._stonehearth_expanded_oos_timer = radiant.gamestate.set_timer('stonehearth_expanded stale target', grace_ms + 1, function()
            self._stonehearth_expanded_oos_timer = nil
            local ok, err = pcall(function()
               local entity = rawget(self, '_entity')
               if not entity or not entity:is_valid() or not rawget(self, '_running') then return end
               if target:is_valid() and primary(self) == target and out_of_sight(self, target) then
                  self:_update_target_score(target:get_id(), target)
                  self:_check_for_target()
                  if primary(self) == target then arm(self, target) end   -- e.g. an assault in progress: later
               end
            end)
            if not ok then log('stale_target_drop: timer error (no change): ' .. tostring(err)) end
         end)
   end
   FTO._calculate_target_cost_benefit = function(self, entity_location, target, aggro)
      if target and target:is_valid() and target == primary(self) then
         if out_of_sight(self, target) then
            local t = now()
            if rawget(self, '_stonehearth_expanded_oos_target') ~= target then
               self._stonehearth_expanded_oos_target, self._stonehearth_expanded_oos_since = target, t
            elseif t - self._stonehearth_expanded_oos_since >= grace_ms then
               count('dropped', self, target)
               return 0
            end
         elseif rawget(self, '_stonehearth_expanded_oos_target') == target then
            self._stonehearth_expanded_oos_target, self._stonehearth_expanded_oos_since = nil, nil          -- back in sight
         end
      end
      return orig_score(self, entity_location, target, aggro)
   end
   FTO._on_sensor_contents_changed = function(self, id, target)
      local p = primary(self)
      if p and p:is_valid() and out_of_sight(self, p) then
         local t = target or radiant.entities.get_entity(id)
         if t and t ~= p and t:is_valid() and not out_of_sight(self, t) and self._aggro_table:contains(t) then
            count('rescored', self, t)
            self:_update_all_target_scores()
         end
      end
      orig_sensor(self, id, target)
      p = primary(self)
      if p and p:is_valid() and p:get_id() == id and out_of_sight(self, p) then
         if rawget(self, '_stonehearth_expanded_oos_target') ~= p then
            self._stonehearth_expanded_oos_target, self._stonehearth_expanded_oos_since = p, now()
         end
         arm(self, p)
      end
   end
   log(string.format('stale_target_drop: on (grace %d s of game simulation%s)', grace_ms / 1000,
         sensor_v1447 and '; over the other mod\'s pass-through, v1447_empty_aggro.lua, another bug' or ''))
end

-- GUARD animal_despawn (on by default: GAMEPLAY change) ------------------------------------------------------
-- docs\animal_despawn.md. Stock's despawn chain: stonehearth:buffs:despawn:after_day (persistent, 24 h; on expiry the
-- add_buff_on_expire script adds stonehearth:buffs:despawn) -> the injected action stonehearth:actions:trapping:despawn
-- (idle:bored at priority 1) destroys the animal the first time it is idle. Both buffs are saved with the entity. Parts
-- (each its own switch, all under the master switch; each replaces a stock function only if it is exactly the stock
-- 1.1.0.949 one):
--  hunt   game_master_lib.lua:235-364 create_citizens: a member made for ctx.npc_player_id 'animals' without a despawn
--         buff gets despawn:after_day. Stock: mission.lua "Party stays in the world on destroy", and no observer reads
--         the members' raid timeout, so un-hunted hunt animals stay for good. Hunts are create_mission (NA, ACE) or
--         script encounters (The Hunter's wild_game_spawn). A create_camp encounter's citizens are not tagged (G1,
--         user 2026-11-26): care_cats' (Workshop 2976091472) lost pit is a create_camp for 'animals' whose rabbit the
--         next quest letter zooms to; the mod removes it itself after 72 h, and a tag would take it (and an unopened
--         letter, bulletin.lua:119-126) after about 24 h.
--  trap   bait_trap_component.lua:125-145 release: a critter put back in the world that is still player 'critters'
--         (trapping grounds' own id; a tamed one is the player's by then) and has no despawn buff gets the plain
--         despawn buff (stock tags trapping critters with it at spawn; the trapped-listener removed it).
--  pet    pet_component.lua:60-91 convert_to_pet: also removes every stack of stonehearth:buffs:despawn (stock removes
--         only despawn:after_day, so a re-tamed released pet or a critter trapped after a load vanished at its next idle).
--  guard  despawn_action.lua:14-16 start_thinking: for an animal (player animals / critters, a pet component or a
--         pasture tag) it offers no despawn while it is a pet, it wears a pasture tag, it is not directly in the world
--         (trap, carried, mounted), it has a combat target, or a town task is requested on it (G2, user 2026-11-26:
--         stock task_tracker_component.lua:128-130 has_any_task, e.g. ACE's or The Hunter's hunt mark, so a marked
--         animal stays until it is hunted or the mark is cancelled); the other bored actions run and it asks again at
--         the next idle. Player-owned animals stock despawns on purpose (freed from a pasture, made for a pasture and never
--         claimed) still go. Anything else (e.g. cy_expedition's returning citizens) runs stock unchanged.
-- Old saves (radiant:game_loaded): the number of untagged hunt animals (members of 'animals' npc parties) is logged;
-- with mods.stonehearth_expanded_bugfix.animal_despawn_old_saves (on by default since 2026-11-22, user; false = report only) they are tagged (despawn:after_day), and so are the free untagged 'critters'
-- (plain despawn). mods.stonehearth_expanded_bugfix.animal_despawn_census = <game hours> logs a count of the animals in the world
-- every that many game hours (debug; one scan of the world's entities each time).
-- Applied when this file loads: ACE's monkey patching (radiant:required_loaded, whose listeners run in hash order) then
-- wraps our create_citizens / convert_to_pet and calls through. With the other mod too (best-of-2 (b), user rule 2026-12-05:
-- a bug both mods fix -> ours runs, the other mod's twin off at runtime): the other mod has no twin of the trap / pet / guard parts, of
-- non-mission hunts or of anything in games without ACE; its fix (ACE games) is the twin of the hunt part for ACE's
-- missions and is taken out at the first game loop (AD.take_v502).
-- With the user's Hunter Tweaks (cy_hunter_changes) installed: it tags The Hunter's hunt animals itself (all but a single
-- animal of a kind) and released dog companions (the base game tags those too); at the first game loop ours stands down
-- for the hunt animals it tags and tags only the ones it left (AD.take_cy_spawn); ours never tags a companion.
-- The master switch (Settings > Gameplay > "Stonehearth Expanded" > "Leftover animals leave", user 2026-12-04; the
-- Settings page saves it under this same key, so a hand-written user_settings.json value is the same setting) is read
-- LIVE at every tagging call (AD.active): the parts are put in at load whatever it says, and while it is off the hunt
-- and trap wrappers pass straight through to stock. So turning it off or on applies at once, also mid-game (off: no new
-- tags; on: new hunt animals and freed critters are tagged again). The pet clean-up and the guard do NOT read the
-- switch (review 2026-12-04): they act whenever they are put in (AD.on), because animals
-- tagged while it was on keep their buff, and without them a switch turned off would leave those to stock's chain with
-- none of the holds (a hunt-marked or tamed tagged animal would vanish: worse than either setting). Our tags are stock's
-- own buffs, so ours and stock's cannot be told apart; both protections only ever keep an animal, never remove one, so
-- they cover every tagged animal. Animals already tagged still leave by stock's chain when nothing holds them. The
-- old-save clean-up runs when a save is loaded, only with the switch on, so with the switch turned on mid-game it
-- catches the leftovers at the next load. Unset: the package default from
-- stonehearth/stonehearth_expanded/defaults.json (animal_despawn: true, ON), the ONE place the Settings page reads it
-- from too; that file unreadable: on (the default since 2026-11-22). In multiplayer the host's setting counts.
local AD = {
   GML_FILE = 'stonehearth/lib/game_master/game_master_lib.lua',
   TRAP_FILE = 'stonehearth/components/trapping/bait_trap_component.lua',
   PET_FILE = 'stonehearth/components/pet/pet_component.lua',
   DESPAWN_FILE = 'stonehearth/ai/actions/trapping/despawn_action.lua',
   DEFAULTS = 'stonehearth/stonehearth_expanded/defaults.json',
   AFTER_DAY = 'stonehearth:buffs:despawn:after_day',
   DESPAWN = 'stonehearth:buffs:despawn',
   PASTURE_TAG = 'stonehearth:pasture_equipment:tag',
   n = { hunt = 0, trap = 0, pet = 0, held = 0, despawned = 0, old_hunt = 0, old_trap = 0, cy_hunts = 0, cy_theirs = 0, cy_ours = 0 },
   held_why = {},
   on = false,            -- set once a part is applied (false: every wrapper passes straight through)
   default = true,        -- the master switch's package default (defaults.json, read at load)
   parts = {},
}
stonehearth_expanded_bugfix._animal_despawn = AD

-- the package default (defaults.json animal_despawn: ON); the file missing or broken: on, the default since 2026-11-22.
-- (Fields of AD, not locals: the main chunk is at its 200 active locals.)
AD.read_default = function()
   local load = radiant.resources and radiant.resources.load_json
   local ok, d = false, nil
   if type(load) == 'function' then ok, d = pcall(load, AD.DEFAULTS, true, false) end
   if ok and type(d) == 'table' and type(d.animal_despawn) == 'boolean' then
      return d.animal_despawn, 'defaults.json'
   end
   return true, 'defaults.json not readable: on'
end

-- the TAGGING parts (hunt, trap, the old-save clean-up) act only while this is true: put in at load (no other mod) and the
-- master switch on NOW (read at every call). The pet clean-up and the guard check AD.on alone (see above).
AD.active = function()
   return AD.on and config('animal_despawn', AD.default) == true
end

local function ad_tagged(e)
   return radiant.entities.has_buff(e, AD.AFTER_DAY) or radiant.entities.has_buff(e, AD.DESPAWN)
end

local function ad_pasture_tag(e)
   local eq = e:get_component('stonehearth:equipment')
   return eq ~= nil and eq:has_item_type(AD.PASTURE_TAG) and true or false
end

-- an animal: the entities the guard looks at (everything else that carries the buff runs stock unchanged)
local function ad_is_animal(e)
   local pid = e:get_player_id()
   if pid == 'animals' or pid == 'critters' then
      return true
   end
   return e:get_component('stonehearth:pet') ~= nil or ad_pasture_tag(e)
end

-- why an animal may not despawn now (nil = it may). Not "owned by a player" in general: stock's own despawn targets
-- include player-owned animals (freed from a pasture, or made for a pasture and never claimed: both keep the player id)
local function ad_hold_reason(e)
   local pet = e:get_component('stonehearth:pet')
   if pet and pet:is_pet() then
      return 'a pet'
   end
   if ad_pasture_tag(e) then
      return 'in a pasture'
   end
   if radiant.entities.get_parent(e) ~= radiant.entities.get_root_entity() then
      return 'not directly in the world'
   end
   if stonehearth.combat:get_primary_target(e) ~= nil then
      return 'has a combat target'
   end
   local tt = e:get_component('stonehearth:task_tracker')         -- G2: a hunt mark (ACE, The Hunter) or any town task
   if tt then
      local okt, marked = pcall(tt.has_any_task, tt)
      if okt and marked then
         return 'a town task is requested on it'
      end
   end
   return nil
end

-- G1: the citizens of a create_camp encounter (its ctx.encounter's saved info, encounter.lua:153-155) are camp
-- members, not hunt animals
local function ad_camp_member(ctx)
   local enc = ctx.encounter
   local ok, etype = pcall(function() return enc._sv._info.encounter_type end)
   return ok and etype == 'create_camp'
end

local function ad_part_hunt()
   local ok, G = pcall(radiant.mods.require, 'stonehearth.lib.game_master.game_master_lib')
   if not ok or type(G) ~= 'table' then
      return 'game_master_lib not found'
   end
   if not same_span(G.create_citizens, AD.GML_FILE, 235, 364) then
      return 'create_citizens is not the stock one (' .. AD.GML_FILE .. ':235-364)'
   end
   local stock_create = G.create_citizens
   G.create_citizens = function(population, info, origin, ctx)
      local citizens = stock_create(population, info, origin, ctx)
      if AD.active() and ctx and ctx.npc_player_id == 'animals' and type(citizens) == 'table' and not ad_camp_member(ctx) then
         local cy = AD.cy_spawn
         if cy and cy.ctx == ctx then
            -- inside The Hunter's spawn under Hunter Tweaks' patch (AD.take_cy_spawn): that mod tags these itself; ours
            -- tags only the ones it leaves untagged, once it is done
            for _, citizen in ipairs(citizens) do
               cy.members[#cy.members + 1] = citizen
            end
            return citizens
         end
         for _, citizen in ipairs(citizens) do
            if citizen and citizen:is_valid() and not ad_tagged(citizen) then
               radiant.entities.add_buff(citizen, AD.AFTER_DAY)
               AD.n.hunt = AD.n.hunt + 1
               if AD.n.hunt == 1 or AD.n.hunt % 100 == 0 then
                  log(string.format('animal_despawn: hunt animal %s tagged (despawns 24 h on, at its next idle moment; %d tagged)',
                        tostring(citizen), AD.n.hunt))
               end
            end
         end
      end
      return citizens
   end
   AD.hunt_create = G.create_citizens                             -- (raid_count_after_load accepts this wrapper)
end

local function ad_part_trap()
   local ok, B = pcall(radiant.mods.require, 'stonehearth.components.trapping.bait_trap_component')
   if not ok or type(B) ~= 'table' then
      return 'BaitTrapComponent not found'
   end
   if not same_span(B.release, AD.TRAP_FILE, 125, 145) then
      return 'BaitTrapComponent:release is not the stock one (' .. AD.TRAP_FILE .. ':125-145)'
   end
   local stock_release = B.release
   B.release = function(self, ...)
      local critter = self._sv and self._sv.trapped_entity
      local r = stock_release(self, ...)
      if AD.active() and critter and critter:is_valid() and critter:get_player_id() == 'critters' and not ad_tagged(critter)
            and radiant.entities.get_world_grid_location(critter) ~= nil then
         radiant.entities.add_buff(critter, AD.DESPAWN)
         AD.n.trap = AD.n.trap + 1
         if AD.n.trap == 1 or AD.n.trap % 100 == 0 then
            log(string.format('animal_despawn: critter %s freed from a trap, tagged (despawns at its next idle moment; %d tagged)',
                  tostring(critter), AD.n.trap))
         end
      end
      return r
   end
end

local function ad_part_pet()
   local ok, P = pcall(radiant.mods.require, 'stonehearth.components.pet.pet_component')
   if not ok or type(P) ~= 'table' then
      return 'PetComponent not found'
   end
   if not same_span(P.convert_to_pet, AD.PET_FILE, 60, 91) then
      return 'PetComponent:convert_to_pet is not the stock one (' .. AD.PET_FILE .. ':60-91)'
   end
   local stock_convert = P.convert_to_pet
   P.convert_to_pet = function(self, ...)
      local r = stock_convert(self, ...)
      local e = self._entity
      if AD.on and e and e:is_valid() and ad_tagged(e) then   -- (not the switch: animals tagged while it was on)
         radiant.entities.remove_buff(e, AD.DESPAWN, true)
         radiant.entities.remove_buff(e, AD.AFTER_DAY, true)
         AD.n.pet = AD.n.pet + 1
         if AD.n.pet == 1 or AD.n.pet % 100 == 0 then
            log(string.format('animal_despawn: new pet %s still had a despawn buff; removed (%d times)', tostring(e), AD.n.pet))
         end
      end
      return r
   end
end

local function ad_part_guard()
   local ok, D = pcall(radiant.mods.load_script, AD.DESPAWN_FILE)
   if not ok or type(D) ~= 'table' then
      return 'Despawn action not found'
   end
   if not same_span(D.start_thinking, AD.DESPAWN_FILE, 14, 16) or not same_span(D.run, AD.DESPAWN_FILE, 18, 20) then
      return 'the Despawn action is not the stock one (' .. AD.DESPAWN_FILE .. ':14-20)'
   end
   local stock_start, stock_run = D.start_thinking, D.run
   D.start_thinking = function(self, ai, entity, args)
      if AD.on and entity and entity:is_valid() and ad_is_animal(entity) then   -- (not the switch: see the section)
         local why = ad_hold_reason(entity)
         if why then
            AD.n.held = AD.n.held + 1
            AD.held_why[why] = (AD.held_why[why] or 0) + 1
            if AD.n.held == 1 or AD.n.held % 500 == 0 then
               log(string.format('animal_despawn: %s not despawned (%s); asked again at its next idle moment (%d holds)',
                     tostring(entity), why, AD.n.held))
            end
            return                                   -- no think output: the other bored actions run instead
         end
      end
      return stock_start(self, ai, entity, args)
   end
   D.run = function(self, ai, entity, args)
      if not AD.on then
         return stock_run(self, ai, entity, args)
      end
      AD.n.despawned = AD.n.despawned + 1
      if AD.n.despawned == 1 or AD.n.despawned % 100 == 0 then
         log(string.format('animal_despawn: %s (%s) despawned (%d so far this session)', tostring(entity),
               tostring(entity and entity:is_valid() and entity:get_player_id()), AD.n.despawned))
      end
      return stock_run(self, ai, entity, args)
   end
end

AD.PARTS = { 'hunt', 'trap', 'pet', 'guard' }
AD.APPLY = { hunt = ad_part_hunt, trap = ad_part_trap, pet = ad_part_pet, guard = ad_part_guard }

local function ad_other_in_mod_list()
   local ok, mods = pcall(function() return radiant.resources.get_mod_list() end)
   if not ok or type(mods) ~= 'table' then
      return nil
   end
   for _, name in ipairs(mods) do
      if name == PAIRS.OTHER_MOD then
         return true
      end
      local ok2, manifest = pcall(function() return radiant.resources.load_manifest(name) end)
      if ok2 and type(manifest) == 'table' and type(manifest.info) == 'table' and manifest.info.namespace == PAIRS.OTHER_MOD then
         return true
      end
   end
   return false
end

-- applied at load; returns nil when at least one part is on, else why not. The master switch is NOT read here: the
-- parts go in whatever it says (each wrapper reads it live, AD.active), so the Settings toggle applies at once.
local function fix_animal_despawn()
   AD.default, AD.default_src = AD.read_default()
   local on = {}
   for _, part in ipairs(AD.PARTS) do
      if config('animal_despawn_' .. part, true) ~= true then
         AD.parts[part] = 'off (mods.stonehearth_expanded_bugfix.animal_despawn_' .. part .. ' = false)'
      else
         local okp, why = pcall(AD.APPLY[part])
         AD.parts[part] = (not okp and ('error: ' .. tostring(why))) or why or 'applied'
         if okp and not why then
            on[#on + 1] = part
         end
      end
   end
   AD.on = #on > 0
   local parts = {}
   for _, part in ipairs(AD.PARTS) do
      parts[#parts + 1] = part .. ' ' .. AD.parts[part]
   end
   AD.summary = table.concat(parts, '; ')
   if not AD.on then
      return 'no part applied (' .. AD.summary .. ')'
   end
end

-- best-of-2 (b): the other mod's fix (ACE games only, v502_huntleave.lua) is the twin of the hunt part for ACE's
-- missions: it replaces Mission:_create_party (ACE's, stonehearth_ace .../missions/mission.lua 186-235) in the two role
-- classes that copied it at load (radiant.mixin: spawn_enemies_mission, raid_crops_mission) with a function that gives
-- the party's animals a raid timeout. Ours tags those animals in create_citizens already, so at the first game loop (the other mod
-- has installed by then in either load order; this file always loads first) each role slot that the twin's function holds
-- gets ACE's own function back (only the path of the file a function was defined in is read; nothing of the other mod's code).
-- 's other half (its RaidTimeoutObserver wrapper, with the twin, another bug; animals it bound in earlier sessions)
-- is not touched. Only while the hunt part is in and the master switch is on at that moment (else the twin stays, as the
-- one fix of those hunts). Returns what was done and true when the twin was left in place. (Fields of AD, not locals.)
AD.MISSIONS = 'stonehearth.services.server.game_master.controllers.missions.'
AD.ACE_MISSION_FILE = 'stonehearth_ace/services/server/game_master/controllers/missions/mission.lua'
AD.take_v502 = function()
   if rawget(_G, 'stonehearth_ace') == nil then
      return 'with the other mod, no ACE: the other mod\'s fix is ACE only, nothing to take'
   end
   if AD.parts.hunt ~= 'applied' then
      return 'the hunt part is not in (' .. tostring(AD.parts.hunt) .. ')', true
   end
   if not AD.active() then
      return 'switched off (Settings > Gameplay) at the first game loop', true
   end
   local Mission = radiant.mods.require(AD.MISSIONS .. 'mission')
   local base = type(Mission) == 'table' and rawget(Mission, '_create_party') or nil
   if not same_span(base, AD.ACE_MISSION_FILE, 186, 235) then
      return 'Mission:_create_party is not ACE\'s (' .. AD.ACE_MISSION_FILE .. ' 186-235)', true
   end
   local took = {}
   for _, role in ipairs({ 'spawn_enemies_mission', 'raid_crops_mission' }) do
      local R = radiant.mods.require(AD.MISSIONS .. role)
      local fn = type(R) == 'table' and rawget(R, '_create_party') or nil
      if PAIRS.holds(fn, 'v502_huntleave.lua') then
         R._create_party = base
         took[#took + 1] = role
      elseif fn ~= base then
         log('animal_despawn: ' .. role .. ':_create_party is neither ACE\'s nor the other mod\'s fix (left as it is)')
      end
   end
   if #took == 0 then
      return 'the other mod\'s fix does not hold Mission:_create_party (off or skipped): nothing to take'
   end
   return 'with the other mod: ours took Mission:_create_party back from the other mod\'s fix (v502_huntleave.lua) on ' ..
         table.concat(took, ', ') .. ' (ACE\'s hunt animals get ours only; the twin\'s raid-timeout half stays)'
end

-- Hunter Tweaks (cy_hunter_changes: the user's own "[Sub-mod] Hunter Tweaks", Workshop 3761607718, for The Hunter,
-- Workshop 2232330782; docs\animal_despawn.md section 3). Its two despawn parts next to ours:
--  1. monkey_patches/cy_wild_game_spawn.lua: after The Hunter's WildGameSpawn:_spawn_commence it adds despawn:after_day
--     to the members it finds in ctx[<the mission's ctx_entity_registration_path>]. Ours tags those hunts already (The
--     Hunter's _create_party makes them with create_citizens for ctx.npc_player_id 'animals'), so with both mods each
--     member got the buff twice. And stock's register_entities (game_master_lib.lua:498-536) stores a kind with ONE
--     member as the entity itself, not a list, which the mod's loop skips (type ~= 'table'): a lone boar, caribou, duck,
--     fox, racoon or squirrel (6 of The Hunter's 9 hunts can spawn one) gets no tag from it.
--  2. monkey_patches/cy_dog_companion.lua: when a DogCompanionComponent is destroyed, its companion gets
--     despawn:after_day; The Hunter's destroy (dog_companion_component.lua:59-64) then calls release_pet, which adds it in
--     the base game too (pet_component.lua:121). Ours adds nothing there, with or without the mod.
-- So with the mod in the mod list, at the first game loop (its patch goes in at radiant:required_loaded, or at ACE's
-- stonehearth_ace:server:required_loaded, which ACE triggers inside its own required_loaded) ours wraps The Hunter's
-- slot, only when the function there was defined in the mod's file (only that file's path is read, as for the other mod): during
-- that spawn the hunt part only collects the members, and once the mod's tags are on, a member still untagged gets
-- ours. One tag per animal either way. The mod in the list but its function not in the slot: ours tags those hunts as
-- usual. Returns the log text. (Fields of AD, not locals.)
AD.CY_MOD = 'cy_hunter_changes'
AD.CY_SPAWN_FILE = 'cy_hunter_changes/monkey_patches/cy_wild_game_spawn.lua'
AD.HUNTER_SPAWN = 'hunter.services.server.game_master.controllers.scripts.wild_game_spawn_script'
-- a mod in the game's mod list, by folder name or manifest namespace (nil: the list could not be read)
AD.mod_installed = function(name)
   local ok, mods = pcall(function() return radiant.resources.get_mod_list() end)
   if not ok or type(mods) ~= 'table' then
      return nil
   end
   for _, mod in ipairs(mods) do
      if mod == name then
         return true
      end
      local okm, manifest = pcall(function() return radiant.resources.load_manifest(mod) end)
      if okm and type(manifest) == 'table' and type(manifest.info) == 'table' and manifest.info.namespace == name then
         return true
      end
   end
   return false
end
AD.cy_holds = function(fn)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string' and (info.source:gsub('\\', '/')):find(AD.CY_SPAWN_FILE, 1, true) ~= nil
end
AD.take_cy_spawn = function()
   if AD.parts.hunt ~= 'applied' then
      return 'with Hunter Tweaks (cy_hunter_changes): the hunt part is not in (' .. tostring(AD.parts.hunt) .. '), nothing to stand down from'
   end
   local ok, WGS = pcall(radiant.mods.require, AD.HUNTER_SPAWN)
   local cy_fn = ok and type(WGS) == 'table' and rawget(WGS, '_spawn_commence') or nil
   if not AD.cy_holds(cy_fn) then
      return 'Hunter Tweaks (cy_hunter_changes) is in the mod list, but The Hunter\'s WildGameSpawn:_spawn_commence is not its function (' ..
            ((ok and type(WGS) == 'table') and PAIRS.where(cy_fn) or ('The Hunter\'s script not found: ' .. tostring(WGS))) ..
            '): ours tags those hunt animals as usual'
   end
   WGS._spawn_commence = function(self, ctx, info)
      local mine, before = { ctx = ctx, members = {} }, AD.cy_spawn
      AD.cy_spawn = mine
      local r = cy_fn(self, ctx, info)                 -- The Hunter's spawn, then the mod's tags
      AD.cy_spawn = before
      local theirs, ours = 0, 0
      for _, e in ipairs(mine.members) do
         if e and e:is_valid() then
            if ad_tagged(e) then
               theirs = theirs + 1
            else
               radiant.entities.add_buff(e, AD.AFTER_DAY)
               ours = ours + 1
            end
         end
      end
      if #mine.members > 0 then
         AD.n.cy_hunts, AD.n.cy_theirs, AD.n.cy_ours = AD.n.cy_hunts + 1, AD.n.cy_theirs + theirs, AD.n.cy_ours + ours
         if AD.n.cy_hunts == 1 or AD.n.cy_hunts % 100 == 0 then
            local okn, name = pcall(function() return ctx.encounter_name end)
            log(string.format('animal_despawn: The Hunter\'s hunt %s: %d animals tagged by Hunter Tweaks, %d by ours (left untagged by it); %d hunts so far (%d / %d)',
                  tostring(okn and name or '?'), theirs, ours, AD.n.cy_hunts, AD.n.cy_theirs, AD.n.cy_ours))
         end
      end
      return r
   end
   AD.cy_wrap = WGS._spawn_commence
   return 'with Hunter Tweaks (cy_hunter_changes): it tags The Hunter\'s hunt animals itself (' .. AD.CY_SPAWN_FILE ..
         '), so ours stands down there and tags only the ones it leaves untagged (a single animal of a kind); a released ' ..
         'dog companion is tagged by the base game\'s release_pet (and by the mod), never by ours; everything else as usual'
end

-- old saves and the census --------------------------------------------------------------------------------------------
local function ad_hunt_members()
   local uc = stonehearth.unit_control
   local controllers = uc and uc._sv and uc._sv.unit_controllers
   local controller = controllers and controllers['animals']
   local parties = controller and controller._sv and controller._sv.parties
   local members = {}
   if type(parties) ~= 'table' then
      return members
   end
   for _, party in pairs(parties) do
      local pc = party and party:is_valid() and party:get_component('stonehearth:party')
      if pc then
         for _, member in pc:each_member() do
            if member and member:is_valid() then
               members[#members + 1] = member
            end
         end
      end
   end
   return members
end

local function ad_world_entities()
   local Cube3, Point3 = _radiant.csg.Cube3, _radiant.csg.Point3
   local bounds = radiant.terrain.get_terrain_component():get_bounds()
   local cube = Cube3(Point3(bounds.min.x, bounds.min.y - 64, bounds.min.z), Point3(bounds.max.x, bounds.max.y + 256, bounds.max.z))
   return radiant.terrain.get_entities_in_cube(cube)
end

-- free trap critters: player 'critters', directly in the world, not owned
local function ad_free_critter(e)
   return e:get_player_id() == 'critters' and e:get_component('stonehearth:ai') ~= nil
         and radiant.entities.get_parent(e) == radiant.entities.get_root_entity()
end

function AD.census()
   local c = { animals = 0, natural = 0, hunt = 0, hunt_tagged = 0, critters = 0, critters_tagged = 0, critters_trapped = 0,
               released = 0, released_tagged = 0, pets = 0, other_tagged = 0, entities = 0, lua_kb = collectgarbage('count') }
   local in_party = {}
   for _, m in ipairs(ad_hunt_members()) do
      in_party[m:get_id()] = true
   end
   for id, e in pairs(ad_world_entities()) do
      c.entities = c.entities + 1
      if e:is_valid() and e:get_component('stonehearth:ai') ~= nil and ad_is_animal(e) then
         c.animals = c.animals + 1
         local tagged = ad_tagged(e)
         local pet = e:get_component('stonehearth:pet')
         local pid = e:get_player_id()
         if pet and pet:is_pet() then
            c.pets = c.pets + 1
         elseif in_party[id] then
            c.hunt = c.hunt + 1
            c.hunt_tagged = c.hunt_tagged + (tagged and 1 or 0)
         elseif pid == 'critters' then
            c.critters = c.critters + 1
            c.critters_tagged = c.critters_tagged + (tagged and 1 or 0)
            if radiant.entities.get_parent(e) ~= radiant.entities.get_root_entity() then
               c.critters_trapped = c.critters_trapped + 1
            end
         elseif pet and pet:get_owner() == nil and pet._sv and pet._sv.is_pet == false then
            c.released = c.released + 1
            c.released_tagged = c.released_tagged + (tagged and 1 or 0)
         elseif tagged then
            c.other_tagged = c.other_tagged + 1
         elseif not radiant.entities.is_owned_by_non_npc(e) then
            c.natural = c.natural + 1
         end
      end
   end
   return c
end

local function ad_census_line(c)
   return string.format('%d animals with AI in the world: hunt %d (%d tagged), trap critters %d (%d tagged, %d in traps), ' ..
         'released pets %d (%d tagged), other tagged %d, pets %d, wild untagged %d; this session: %d hunt / %d trap tags, ' ..
         '%d pet buffs cleared, %d despawned, %d holds; %d entities in the world, Lua heap %.1f MB',
         c.animals, c.hunt, c.hunt_tagged, c.critters, c.critters_tagged, c.critters_trapped, c.released, c.released_tagged,
         c.other_tagged, c.pets, c.natural, AD.n.hunt, AD.n.trap, AD.n.pet, AD.n.despawned, AD.n.held, c.entities,
         c.lua_kb / 1024)
end

function AD.on_game_loaded()
   local ok, err = pcall(function()
      local untagged = {}
      for _, m in ipairs(ad_hunt_members()) do
         if not ad_tagged(m) then
            untagged[#untagged + 1] = m
         end
      end
      if config('animal_despawn_old_saves', true) == true then
         for _, m in ipairs(untagged) do
            radiant.entities.add_buff(m, AD.AFTER_DAY)
            AD.n.old_hunt = AD.n.old_hunt + 1
         end
         for _, e in pairs(ad_world_entities()) do
            if e:is_valid() and ad_free_critter(e) and not radiant.entities.is_owned_by_non_npc(e) and not ad_tagged(e) then
               radiant.entities.add_buff(e, AD.DESPAWN)
               AD.n.old_trap = AD.n.old_trap + 1
            end
         end
         log(string.format('animal_despawn: old save: %d hunt animals tagged (despawn in 24 h), %d free trap critters tagged (despawn at their next idle moment) [animal_despawn_old_saves = true]',
               AD.n.old_hunt, AD.n.old_trap))
      else
         log(string.format('animal_despawn: this save holds %d untagged hunt animals from before the fix; left alone (off: mods.stonehearth_expanded_bugfix.animal_despawn_old_saves = false; default true)',
               #untagged))
      end
   end)
   if not ok then
      log('animal_despawn: old-save check failed (no change): ' .. tostring(err))
   end
end

function AD.start_census(hours)
   if AD.census_timer then
      return
   end
   local function run()
      local ok, c = pcall(AD.census)
      log('animal_despawn census: ' .. (ok and ad_census_line(c) or ('failed: ' .. tostring(c))))
   end
   run()
   AD.census_timer = stonehearth.calendar:set_interval('stonehearth_expanded animal_despawn census', string.format('%dm', math.floor(hours * 60)), run)
end

-- GUARD speed_cap (on by default since 2026-11-22, GAMEPLAY) -------------------------------------------------------------------------------------
-- Play-test note 26 (2026-11-20, user decision; docs\speed_cap.md): the AI gets the same real-time job budget per tick at
-- every game speed, so at 4x each unit gets about a quarter of the pathfinding per game second. On the 200 save at 4x the
-- fighters reached a fight one at a time (2x still struggled, 1x was fine). With mods.stonehearth_expanded_bugfix.speed_cap on (default; = false off):
--   town above speed_cap_4x_off_above hearthlings (default 80): top speed 2x (the 4x button is off);
--   town above speed_cap_2x_off_above (default 100): top speed 1x (2x and 4x are off). Pause always works.
-- Town (citizens: population service get_non_npc_populations, get_citizen_count) follows the multiplayer option "Enable
-- Client Game Speed Control" (stock game speed service _sv.anarchy_enabled, read with is_anarchy_enabled(); the call
-- handler lets only the host set the speed when it is off) - user decision 2026-11-21, play-test note 26:
--   on (all players control the speed; the stock default): the sum of all player towns;
--   off (only the host controls it): the host's town (_radiant.sim.get_host_player_id(), as validator.is_host_player).
-- Single player: the one town either way. No host id, or a host without a population: the sum (the server's load).
-- Read at every count, so a change in the in-game Multiplayer settings applies at the next check (<= 1 s while running).
-- Server side, so the cap holds for whatever asks for a speed (widget, hotkeys, pause toggle, dialog resume, other mods):
-- the game speed service instance (stonehearth.game_speed) gets two wrappers that call whichever class methods are live
-- after every mod's required_loaded - stock game_speed_service.lua or ACE's ace_game_speed_service.lua patch of it
-- (load-paused option, speed-changed event), both span-checked - so stock's and ACE's behaviour stays as it is:
--   set_game_speed(speed, user_set): a speed above the cap is lowered to the cap (pause and allowed speeds unchanged);
--   on_game_load_complete_command: a saved speed above the cap is lowered before the class method restores it.
-- A 1 s real-time check (real-time timers run while the game runs) recounts the town. When it has grown past a cap while
-- the game runs faster, the game steps down to the allowed speed once, through the class's set_game_speed (ACE's event
-- fires), and the requested speed is lowered too (a later unpause or dialog resume comes back at the allowed speed).
-- While a save is still loading (engine paused, curr_speed only shown) the saved speed is lowered quietly instead.
-- The widget reads the cap from the service's datastore: _sv.stonehearth_expanded_speed_cap = { population, max_speed (absent: no cap),
-- no_4x_above, no_2x_above, count_mode ('all' / 'host'), towns (player towns), stepdowns, last_from, last_to,
-- last_population, last_limit }; the patched game_speed.js
-- (patches\smod\stonehearth\ui\game\widgets\game_speed\) greys the buttons out with a tooltip and shows a notice on a
-- step-down. The other mod installed, or standing down: not installed, the field is removed, server and widget are stock.
-- The switch is read LIVE (user decision 2026-11-26, beta 3: "Speed limit by town size" in our Settings page's System
-- block, saved under this same key with radiant:set_config; the engine's ScriptHost get_config / set_config share one
-- process-wide config, so the server sees the new value at its next read). The wrappers are installed whatever the
-- switch says at load, and every count reads it: off = no cap (requests pass, no step-down, nothing lowered on load) and
-- the widget field is removed (buttons back to stock); on again = capped at the next count. A count runs on every speed
-- request (pause included, so a dialog's pause / resume picks a change up) and every 1 s while the game runs. With the
-- switch off from the start the game behaves exactly as stock (offline test A). In multiplayer the host's setting counts.
-- Installed at the first game loop, after every mod's required_loaded (ACE mixes its patch in during its own).
local GS_FILE = 'stonehearth/services/server/game_speed/game_speed_service.lua'
local GS_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_game_speed_service.lua'
local GS_MODULE = 'stonehearth.services.server.game_speed.game_speed_service'
local SPEED_CAP_CHECK_MS = 1000

-- a save made with the switch on keeps the widget field; without the switch nothing may be greyed out
local function speed_cap_clear()
   local sh = rawget(_G, 'stonehearth')
   local svc = type(sh) == 'table' and rawget(sh, 'game_speed') or nil
   local sv = type(svc) == 'table' and rawget(svc, '_sv') or nil
   if type(sv) == 'table' and sv.stonehearth_expanded_speed_cap ~= nil then
      sv.stonehearth_expanded_speed_cap = nil
      svc.__saved_variables:mark_changed()
   end
   if type(sv) == 'table' and sv.shperf_speed_cap ~= nil then   -- old-name-ok: the field of a beta 1 save (unread now)
      sv.shperf_speed_cap = nil                               -- old-name-ok
      svc.__saved_variables:mark_changed()
   end
end

local function fix_speed_cap()
   pcall(speed_cap_clear)
   local other_early = PAIRS.early('speed_cap')
   if other_early then
      return other_early
   end
   -- the switch, read at every count (Settings page "Speed limit by town size"); only true is on, as before
   local function enabled()
      return config('speed_cap', true) == true
   end
   local no4 = tonumber(number_config('speed_cap_4x_off_above', 80))
   local no2 = tonumber(number_config('speed_cap_2x_off_above', 100))
   if not no4 or not no2 or no4 < 0 or no2 < 0 then
      return 'bad thresholds (mods.stonehearth_expanded_bugfix.speed_cap_4x_off_above / speed_cap_2x_off_above: numbers >= 0)'
   end
   local ok, GSS = pcall(require, GS_MODULE)
   if not ok or type(GSS) ~= 'table' then
      return 'GameSpeedService not found'
   end
   local st = { max = false, clamps = 0, stepdowns = 0, changes = 0, errors = 0 }
   stonehearth_expanded_bugfix._speed_cap = st               -- for the offline test and debugging

   -- returns the count, the mode ('host' = the host's town, 'all' = all player towns together) and the number of towns
   local function town_size(svc)
      local pops = stonehearth.population:get_non_npc_populations()
      local towns, total = 0, 0
      for _, pop in pairs(pops) do
         towns = towns + 1
         total = total + (pop:get_citizen_count() or 0)
      end
      if not svc:is_anarchy_enabled() then                -- only the host controls the speed: the host's town
         local host = _radiant.sim.get_host_player_id()
         local pop = type(host) == 'string' and host ~= '' and pops[host] or nil
         if pop then
            return pop:get_citizen_count() or 0, 'host', towns, host
         end
      end
      return total, 'all', towns
   end
   local function cap_for(n)
      if n > no2 then return 1 end
      if n > no4 then return 2 end
      return nil
   end
   local function limit_for(max)
      return max == 1 and no2 or no4
   end
   local function err_once(where, e)
      st.errors = st.errors + 1
      if st.errors <= 3 then
         log(string.format('speed_cap: %s failed (no cap this time): %s', where, tostring(e)))
      end
   end
   -- recount the town, publish the cap to the widget when it changed; returns the top speed (nil = no cap) and the count.
   -- Switch off: no cap, and the widget field is removed (the buttons are stock again).
   local function update(svc)
      local sv = svc._sv
      if not enabled() then
         if sv.stonehearth_expanded_speed_cap ~= nil then
            sv.stonehearth_expanded_speed_cap = nil
            svc.__saved_variables:mark_changed()
         end
         if st.on ~= false then
            if st.on ~= nil then
               log('speed_cap: switched off in the settings (mods.stonehearth_expanded_bugfix.speed_cap): no cap')
            end
            st.on, st.max, st.counting = false, false, nil
         end
         return nil
      end
      if st.on ~= true then
         if st.on ~= nil then
            log('speed_cap: switched on in the settings (mods.stonehearth_expanded_bugfix.speed_cap): capped again')
         end
         st.on = true
      end
      local n, mode, towns, host = town_size(svc)
      local max = cap_for(n)
      local info = sv.stonehearth_expanded_speed_cap
      if type(info) ~= 'table' then
         info = { stepdowns = 0 }
         sv.stonehearth_expanded_speed_cap = info
      end
      if info.population ~= n or info.max_speed ~= max or info.no_4x_above ~= no4 or info.no_2x_above ~= no2
            or info.count_mode ~= mode or info.towns ~= towns then
         info.population, info.max_speed, info.no_4x_above, info.no_2x_above = n, max, no4, no2
         info.count_mode, info.towns = mode, towns
         svc.__saved_variables:mark_changed()
      end
      st.population, st.towns = n, towns
      local what = mode == 'host' and ("the host's town (" .. tostring(host) .. ')') or
            string.format('all player towns together (%d)', towns)
      if what ~= st.counting then
         st.counting = what
         st.mode_changes = (st.mode_changes or 0) + 1
         if st.mode_changes <= 20 then
            log('speed_cap: counting ' .. what .. ': ' .. n .. ' hearthlings')
         end
      end
      if (max or false) ~= st.max then
         st.max = max or false
         st.changes = st.changes + 1
         if st.changes <= 20 or st.changes % 50 == 0 then
            log(string.format('speed_cap: %d hearthlings: top speed %s (%d changes)', n,
                  max and (tostring(max) .. 'x') or 'any', st.changes))
         end
      end
      return max, n
   end
   local function lower_request(sv, max)
      local req = sv._user_requested_speed
      if type(req) == 'number' and req > max then
         sv._user_requested_speed = max
         return true
      end
      return false
   end
   -- the 1 s check: step down once when the town grew past a cap while the game runs faster
   local function check(svc)
      local max, n = update(svc)
      if not max then
         return
      end
      local sv = svc._sv
      local cur = sv.curr_speed
      if type(cur) == 'number' and cur > max then
         if rawget(svc, '_wait_for_game_loaded_command') then
            -- a save still loading: the engine is paused and curr_speed is only shown; the wrapped
            -- on_game_load_complete_command then restores the lowered request
            sv.curr_speed = max
            lower_request(sv, max)
            svc.__saved_variables:mark_changed()
            log(string.format('speed_cap: the save loads with %d hearthlings: saved speed %s -> %s', n, tostring(cur),
                  tostring(max)))
            return
         end
         local info = sv.stonehearth_expanded_speed_cap
         st.stepdowns = st.stepdowns + 1
         info.stepdowns = (info.stepdowns or 0) + 1
         info.last_from, info.last_to, info.last_population, info.last_limit = cur, max, n, limit_for(max)
         lower_request(sv, max)
         GSS.set_game_speed(svc, max, false)                 -- the live class method (stock or ACE's); marks changed
         log(string.format('speed_cap: the town grew to %d hearthlings (above %d): speed %s -> %s (step-down %d)', n,
               limit_for(max), tostring(cur), tostring(max), st.stepdowns))
         return
      end
      if lower_request(sv, max) then                         -- paused (by the player or a dialog): resume at the cap
         svc.__saved_variables:mark_changed()
      end
   end

   local function install()
      local svc = rawget(stonehearth, 'game_speed')
      if type(svc) ~= 'table' or getmetatable(svc) ~= GSS then
         return 'stonehearth.game_speed is not a GameSpeedService'
      end
      if rawget(svc, 'set_game_speed') ~= nil or rawget(svc, 'on_game_load_complete_command') ~= nil then
         return 'the game speed service is already patched by something else'
      end
      local which
      if same_span(GSS.set_game_speed, GS_FILE, 91, 103) and same_span(GSS.on_game_load_complete_command, GS_FILE, 64, 69) then
         which = 'stock service'
      elseif same_span(GSS.set_game_speed, GS_ACE_FILE, 25, 35) and same_span(GSS._ace_old_set_game_speed, GS_FILE, 91, 103)
            and same_span(GSS.on_game_load_complete_command, GS_ACE_FILE, 7, 22) then
         which = "ACE's patch of the service"
      else
         return 'GameSpeedService is neither the stock one (' .. GS_FILE .. ':64-69, 91-103) nor ACE\'s patch of it ('
               .. GS_ACE_FILE .. ':7-22, 25-35)'
      end
      if not same_span(GSS.is_anarchy_enabled, GS_FILE, 129, 131) then   -- the count follows it (stock in ACE too)
         return 'GameSpeedService:is_anarchy_enabled is not the stock one (' .. GS_FILE .. ':129-131)'
      end
      if enabled() then
         svc._sv.stonehearth_expanded_speed_cap = { stepdowns = 0 }        -- fresh per session: the widget notices only new step-downs
      end
      rawset(svc, 'set_game_speed', function(self, speed, user_set)
         -- every request recounts (pause too: a dialog's pause / resume then picks up a settings change); only a speed
         -- above the cap is changed
         if self == svc and type(speed) == 'number' then
            local ok, max, n = pcall(update, self)
            if not ok then
               err_once('set_game_speed', max)
            elseif max and speed > max then
               st.clamps = st.clamps + 1
               if st.clamps <= 5 or st.clamps % 50 == 0 then
                  log(string.format('speed_cap: speed %s asked for with %d hearthlings: set to %s (%d times)',
                        tostring(speed), n, tostring(max), st.clamps))
               end
               speed = max
            end
         end
         return GSS.set_game_speed(self, speed, user_set)
      end)
      rawset(svc, 'on_game_load_complete_command', function(self, session, response, ...)
         if self == svc then
            local ok, e = pcall(function()
                  local max = update(self)
                  if max and lower_request(self._sv, max) then
                     self.__saved_variables:mark_changed()
                  end
               end)
            if not ok then
               err_once('on_game_load_complete_command', e)
            end
         end
         return GSS.on_game_load_complete_command(self, session, response, ...)
      end)
      st.check = function()
         local ok, e = pcall(check, svc)
         if not ok then
            err_once('check', e)
         end
      end
      st.check()
      st.timer = radiant.set_realtime_interval('stonehearth_expanded_bugfix speed_cap', SPEED_CAP_CHECK_MS, st.check)
      if st.on then
         log(string.format('speed_cap: on (%s; 4x off above %s, 2x off above %s hearthlings; counting %s; town now %s, top speed %s)',
               which, tostring(no4), tostring(no2), tostring(st.counting), tostring(st.population),
               st.max and (tostring(st.max) .. 'x') or 'any'))
      else
         log(string.format('speed_cap: installed, off in the settings (%s; mods.stonehearth_expanded_bugfix.speed_cap = false; read live)', which))
      end
   end

   radiant.on_game_loop_once('stonehearth_expanded_bugfix speed_cap install', function()
         local ok, e = pcall(install)
         if not ok or e then
            log('speed_cap: NOT installed (' .. (ok and tostring(e) or ('error: ' .. tostring(e))) .. ')')
            pcall(speed_cap_clear)
         end
      end)
   -- (first status line: tools\beta_verify_report.ps1 classifies "switched on" as ran, "speed_cap = false" as off by design)
   if enabled() then
      log(string.format('speed_cap: switched on (4x off above %s, 2x off above %s hearthlings); installs at the first game loop; the switch is read live',
            tostring(no4), tostring(no2)))
   else
      log(string.format('speed_cap: off in the settings now (mods.stonehearth_expanded_bugfix.speed_cap = false); installs at the first game loop anyway (4x off above %s, 2x off above %s hearthlings) and caps once switched on',
            tostring(no4), tostring(no2)))
   end
end

-- GUARD chase_repath (on by default: GAMEPLAY change) --------------------------------------------------------
-- Play-test note 28 ("the AI did seem to path to a moving target's old path", 1x). Stock chase_entity_action.lua (used
-- by melee attacks, ranged chase-until-targetable, join combat, animal collection, ...): the first path is a direct
-- (line of sight) path or an A* path to where the target was. While running, it re-paths only with DIRECT paths, to the
-- target or its last 10 spots ("don't use astar_path_finder here because it could stall for a long time, leaving the
-- entity frozen", :156). So once the target is around a corner or a building, the walker follows the old A* path to
-- the old spot, finds no direct path there, and only then re-thinks (a new A* from there). Now, when stock's direct
-- re-path finds nothing while the mover runs, the target is more than N blocks (default 4) from the current path's end
-- and the walker is still 2 or more blocks from that end, a background A* to the target starts (one at a time per
-- chase, at most one every 2 s of game simulation). The walker keeps walking the old path meanwhile, so it never
-- freezes, which was stock's concern. When the A* solves, the mover restarts on the new path with stock's own restart
-- steps (:108-116; follow_path joins the path from where the walker is now). A solved path outside the leash is
-- ignored, as stock ignores such paths. A search that ends without a path (exhausted: the target briefly out of
-- reach), fails to start, or has neither solved nor exhausted after 10 s of game simulation is stopped and dropped;
-- the chase may then re-plan again 2 s later (pre-beta review item 9: before, such a search blocked every further
-- re-plan of that chase). Without the switch, or when the conditions do not hold, stock's code path is unchanged.
-- Cost: at most one A* per 2 s per chasing unit, only while its target is out of a straight line.
local CHASE_FILE = 'stonehearth/ai/actions/chase_entity_action.lua'
local CHASE_FAR_DEFAULT = 4               -- blocks between the target and the current path's end
local CHASE_NEAR_END = 2                  -- the walker this close to the end: stock's own end-of-path re-think follows
local CHASE_MIN_INTERVAL_MS = 2000        -- per chase, game simulation ms between two re-plan starts (or since the
                                          -- last search ended without a path)
local CHASE_REPATH_TIMEOUT_MS = 10000     -- a re-plan neither solved nor exhausted after this long is given up

local function fix_chase_repath()
   local other_early = PAIRS.early('chase_repath')
   if other_early then
      return other_early
   end
   local mode = config('chase_repath', true, function(v) return type(v) == 'number' and v >= 2 end)
   if mode ~= true and (type(mode) ~= 'number' or mode < 2) then
      return 'off (mods.stonehearth_expanded_bugfix.chase_repath = false; default true, or the distance in blocks, at least 2)'
   end
   local far = (mode == true) and CHASE_FAR_DEFAULT or mode
   local ok, CE = pcall(radiant.mods.load_script, CHASE_FILE)
   if not ok or type(CE) ~= 'table' then
      return 'ChaseEntity not found'
   end
   -- With the other mod, games without ACE (best-of-2): the other mod's fix (v1495_chasequiet.lua, a cost fix of another
   -- bug: the debug line's arguments) puts its own copy of stock's _try_recalculate_path there, same search, same history
   -- update, same result. Ours only tests that result for nil, so when another mod loaded first ours goes over it; the other
   -- five spans check the file. (With ours first, the twin's own check refuses ours: a cost fix only.)
   local try_v1495 = PAIRS.holds(CE._try_recalculate_path, 'v1495_chasequiet.lua')
   if not (try_v1495 or same_span(CE._try_recalculate_path, CHASE_FILE, 142, 154)) or not same_span(CE._trace_target_location, CHASE_FILE, 89, 140)
         or not same_span(CE.run, CHASE_FILE, 277, 399) or not same_span(CE.destroy, CHASE_FILE, 451, 467)
         or not same_span(CE._destroy_mover, CHASE_FILE, 491, 496) or not same_span(CE._path_is_outside_leash, CHASE_FILE, 237, 245) then
      return 'ChaseEntity is not the stock one (' .. CHASE_FILE .. ' spans differ)'
   end
   local started, switched, leash, stale = 0, 0, 0, 0
   local exhausted, timed_out, failed = 0, 0, 0
   local function report()
      if started == 1 or started % 100 == 0 then
         log(string.format('chase_repath: %d background re-plans started, %d switched the walker, %d outside the leash, %d no longer needed',
               started, switched, leash, stale))
      end
   end
   -- the chase's background search ended without a path (or is given up): stop it and let the chase re-plan again
   local function drop_repath(self, pf, why, err)
      if rawget(self, '_stonehearth_expanded_repath') ~= pf then
         return                               -- already solved, dropped or replaced: nothing to do
      end
      self._stonehearth_expanded_repath = nil
      self._stonehearth_expanded_repath_t = radiant.gamestate.now()   -- the next start waits CHASE_MIN_INTERVAL_MS from here
      pcall(pf.stop, pf)
      if why == 'exhausted' then
         exhausted = exhausted + 1
      elseif why == 'timed out' then
         timed_out = timed_out + 1
      else
         failed = failed + 1
      end
      local ended = exhausted + timed_out + failed
      if ended == 1 or ended % 100 == 0 or (why == 'failed' and failed == 1) then
         log(string.format('chase_repath: %d background re-plans ended without a path (%d exhausted, %d timed out after %d s, %d failed to start%s); the chase may re-plan again after %d s',
               ended, exhausted, timed_out, CHASE_REPATH_TIMEOUT_MS / 1000, failed, err and (': ' .. tostring(err)) or '',
               CHASE_MIN_INTERVAL_MS / 1000))
      end
   end
   local function on_solved(self, pf, path)
      if rawget(self, '_stonehearth_expanded_repath') ~= pf then
         return
      end
      self._stonehearth_expanded_repath = nil
      pf:stop()
      if not (self._is_suspended and self._mover and self._ai and self._target and self._target:is_valid()) then
         stale = stale + 1                    -- the run moved on meanwhile (stock re-pathed, arrived or stopped)
         return
      end
      if self:_path_is_outside_leash(path) then
         leash = leash + 1
         return
      end
      -- stock's restart (chase_entity_action.lua:108-116), with the A* path to the target itself
      switched = switched + 1
      self._path = path
      self._target_location_history = {}
      self._last_recalculated_target_location = self._target:add_component('mob'):get_world_location()
      self._mover_stop_time = radiant.gamestate.now()
      self:_destroy_mover()
      self._is_suspended = false
      self._ai:resume('restarting mover')
   end
   local function maybe_repath(self)
      if not (self._is_suspended and self._mover and self._ai and self._entity and self._target and self._path) then
         return
      end
      local now = radiant.gamestate.now()
      local pending = rawget(self, '_stonehearth_expanded_repath')
      if pending then
         local since = rawget(self, '_stonehearth_expanded_repath_t')
         if since and now - since < CHASE_REPATH_TIMEOUT_MS then
            return                            -- one at a time per chase
         end
         drop_repath(self, pending, 'timed out')   -- neither solved nor exhausted: give it up
      end
      local last = rawget(self, '_stonehearth_expanded_repath_t')
      if last and now - last < CHASE_MIN_INTERVAL_MS then
         return
      end
      local target_loc = radiant.entities.get_world_grid_location(self._target)
      local entity_loc = radiant.entities.get_world_grid_location(self._entity)
      if not target_loc or not entity_loc then
         return
      end
      local finish = self._path:get_finish_point()
      if finish:distance_to(target_loc) <= far or entity_loc:distance_to(finish) < CHASE_NEAR_END then
         return
      end
      local pf = _radiant.sim.create_astar_path_finder(self._entity, 'chase entity repath')
      local id = (rawget(self, '_stonehearth_expanded_repath_id') or 0) + 1
      self._stonehearth_expanded_repath, self._stonehearth_expanded_repath_t, self._stonehearth_expanded_repath_id = pf, now, id
      local target = self._target
      -- The callbacks hold the chase and this search's number, NEVER the path finder: the engine keeps them in the Lua
      -- registry until the path finder's destructor, so a path finder in their upvalues kept itself, its callbacks and
      -- the chase alive for good (Beta 4 heap census, run 20261128_073657: ~1.7k path finders + their closures per hour
      -- on the 200 save at 1x). As stock's own chase (on_solved holds self; self._path_finder is cleared after stop):
      -- once the chase drops its reference, nothing in Lua holds the path finder.
      local function current()                -- this search's path finder while the chase still has it, else nil
         local p = rawget(self, '_stonehearth_expanded_repath')
         if p ~= nil and rawget(self, '_stonehearth_expanded_repath_id') == id then return p end
         return nil
      end
      local oks, err = pcall(function()
            pf:set_solved_cb(function(path)
                  local p = current()
                  if p ~= nil then
                     local okp, perr = pcall(on_solved, self, p, path)
                     if not okp then log('chase_repath: error ' .. tostring(perr)) end
                  end
                  return true
               end)
            -- the engine's A* calls this when the open set is empty or max_steps is exceeded (no path for now)
            pf:set_search_exhausted_cb(function()
                  local p = current()
                  if p ~= nil then
                     local oke, eerr = pcall(drop_repath, self, p, 'exhausted')
                     if not oke then log('chase_repath: error ' .. tostring(eerr)) end
                  end
               end)
            pf:add_destination(target)
            pf:start()
         end)
      if not oks then
         drop_repath(self, pf, 'failed', err)
         return
      end
      started = started + 1
      report()
   end
   local stock_try, stock_destroy = CE._try_recalculate_path, CE.destroy
   function CE:_try_recalculate_path()
      local path = stock_try(self)
      if path == nil then                     -- [stonehearth_expanded] stock: keep the old path until its end
         local okr, err = pcall(maybe_repath, self)
         if not okr then log('chase_repath: error ' .. tostring(err)) end
      end
      return path
   end
   function CE:destroy()
      local pf = rawget(self, '_stonehearth_expanded_repath')
      if pf then
         self._stonehearth_expanded_repath = nil
         pcall(pf.stop, pf)
      end
      return stock_destroy(self)
   end
   stonehearth_expanded_bugfix._chase_repath_try = CE._try_recalculate_path   -- (chase_far_route / chase_continue_path go over it)
   log(string.format('chase_repath: on (re-plan when the target is more than %s blocks from the path end%s)', tostring(far),
         try_v1495 and '; over the other mod\'s copy of _try_recalculate_path, v1495_chasequiet.lua, another bug' or ''))
end

-- GUARD target_table_untrace (on by default; exact; Beta 4 heap census) -------------------------------------------------
-- Stock components/target_tables/target_table.lua gives every target a 'radiant:entity:pre_destroy' listener
-- (_trace_target :126-133; the event list keeps the closure in the Lua registry) whose only job is remove_entry(id).
-- remove_entry (:60-70) takes the listener down, but only while the entry exists. destroy (:29-31: unpublish only) and
-- clear (:52-58: a new empty targets table) drop entries and keep every listener. So a unit's target tables, destroyed
-- with it (TargetTables:destroy, target_tables_component.lua:9-14), stay alive through their listeners on each target
-- they had (closure -> table -> its targets) until every one of those targets is destroyed, and a cleared table keeps
-- listeners for targets it no longer has. Heap census run 20261128_073657 (200 save, 1x, minutes 2 / 32 / 62): the
-- listener closures (target_table.lua:129, all registry-held) 379 -> 2,110 -> 8,190, the {entity,value} entries they keep
-- up to 8.2k. Here destroy and clear also take down every listener of the table (stock's own _untrace_target). Exact: a
-- listener for an id without an entry only calls remove_entry, which then does nothing; a target added again gets a new
-- listener from set_value's _trace_target, as any new target does in stock. ACE does not change TargetTable.
-- Off: mods.stonehearth_expanded_bugfix.target_table_untrace = false.
local TT_FILE = 'stonehearth/components/target_tables/target_table.lua'
local function fix_target_table_untrace()
   if config('target_table_untrace', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.target_table_untrace = false; default true)'
   end
   local ok, TT = pcall(radiant.mods.load_script, TT_FILE)
   if not ok or type(TT) ~= 'table' then
      return 'TargetTable not found'
   end
   local stock_destroy = rawget(TT, '__user_destroy') or TT.destroy      -- (ACE's class library keeps destroy as __user_destroy)
   local twin_why = PAIRS.pair('target_table_untrace', TT.clear, stock_destroy)
   if twin_why then
      return twin_why
   end
   if not same_span(stock_destroy, TT_FILE, 29, 31) or not same_span(TT.clear, TT_FILE, 52, 58)
         or not same_span(TT.remove_entry, TT_FILE, 60, 70) or not same_span(TT._trace_target, TT_FILE, 126, 133)
         or not same_span(TT._untrace_target, TT_FILE, 135, 141) then
      return 'TargetTable is not the stock one (' .. TT_FILE .. ' spans differ)'
   end
   local stock_clear, untrace = TT.clear, TT._untrace_target
   local n = { untraced = 0 }
   stonehearth_expanded_bugfix._target_table_untrace = n                 -- (offline test)
   local function untrace_all(self)
      local traces = rawget(self, '_destroy_traces')
      if type(traces) ~= 'table' or next(traces) == nil then
         return
      end
      local ids = {}
      for id in pairs(traces) do
         ids[#ids + 1] = id
      end
      for _, id in ipairs(ids) do
         untrace(self, id)
      end
      n.untraced = n.untraced + #ids
      if n.untraced == #ids or (n.untraced - #ids) % 1000 > n.untraced % 1000 then
         log(string.format('target_table_untrace: patched code is running: %d target listeners taken down with their table', n.untraced))
      end
   end
   TT.destroy = function(self, ...)
      untrace_all(self)                                                  -- [stonehearth_expanded] stock keeps them
      return stock_destroy(self, ...)
   end
   TT.clear = function(self, ...)
      untrace_all(self)                                                  -- [stonehearth_expanded] the entries go: their listeners too
      return stock_clear(self, ...)
   end
end

-- GUARD threat_menace_listener (on by default: an AI decision change, user yes 2026-11-28; Beta 4 heap census) ----------
-- Stock ai/observers/avoid_threatening_entities_observer.lua _observe_threat (:235-256) makes, per threat it starts to
-- watch, a location trace and a 'stonehearth:attribute_changed:menace' listener (:248-251), and then saves the location
-- trace twice (:252 save_trace('menace', location_trace)): the menace listener is kept by nobody but the event list (the
-- Lua registry) and is never destroyed. Every sighting of a threat adds one, for good. Heap census run 20261128_073657
-- (200 save, 1x): the listener closures (:248) 4.0k -> 6.6k in 30 min.
-- Those stale listeners still run: on a menace change of a threat that left sight (or of a dead citizen's observer) they
-- call _on_threat_menace_changed, which can make the citizen avoid that threat again (_check_avoid_entity), once per
-- past sighting. Taking them down stops that: an AI decision change. User 2026-11-28 (through the coordinator): "Yes",
-- knowing it also stops citizens avoiding threats that left their sight.
-- Here: stock's _observe_threat runs as it is; while it runs, radiant.events.listen is wrapped only to catch the menace
-- listener it makes for that threat, which is then saved in the threat's tracker too (a third key), so stock's own
-- ThreatTracker:destroy takes it down with the others: when the threat leaves sight (_unobserve_threat) and when the
-- observer is destroyed. While a threat is watched its menace listener runs as in stock. ACE does not change this file.
-- Off: mods.stonehearth_expanded_bugfix.threat_menace_listener = false.
-- With the other mod (D.0, the user's rule of 2026-12-06: ours overtakes the other mod's twin of a bug both fix): the other mod's fix
-- (v120_wins.lua, a bundle without a switch) replaces _observe_threat with its own version and checks nothing
-- under it, so it goes over ours in either load order. With the other mod installed ours is therefore decided at the first game loop
-- (the other mod has installed by then): it takes _observe_threat back from k3 and wraps stock's, captured when this file loaded
-- (before any mod's install; TML.STOCK below). k3 holds nothing else in this class; the other mod's fix (ACE games) checked k3's
-- version at its own install, wraps other methods and reads the threats through get_threat, which stock's tracker has too.
-- Threats k3 started to watch during the load keep k3's tracker until they leave sight.
local TML = { FILE = 'stonehearth/ai/observers/avoid_threatening_entities_observer.lua',
              PATH = 'stonehearth.ai.observers.avoid_threatening_entities_observer', STOCK = nil }   -- (STOCK: stock _observe_threat, captured at file load)
do
   local ok, ATE = pcall(function() return radiant.mods.require(TML.PATH) end)   -- (never raises at file load)
   if ok and type(ATE) == 'table' and same_span(ATE._observe_threat, TML.FILE, 235, 256) then
      TML.STOCK = ATE._observe_threat
   end
end
function TML.install(ATE, stock_observe)
   local n = { kept = 0 }
   stonehearth_expanded_bugfix._threat_menace_listener = n                -- (offline test)
   ATE._observe_threat = function(self, threat)
      local threats = rawget(self, '_threats')
      if type(threats) ~= 'table' or not threat or threats[threat:get_id()] ~= nil then
         return stock_observe(self, threat)                              -- stock does nothing new here
      end
      local events = radiant.events
      local real_listen, caught = events.listen, nil
      events.listen = function(obj, ev, ...)
         local l = real_listen(obj, ev, ...)
         if caught == nil and obj == threat and ev == 'stonehearth:attribute_changed:menace' then
            caught = l
         end
         return l
      end
      local oks, err = pcall(stock_observe, self, threat)
      events.listen = real_listen
      if not oks then
         error(err, 0)
      end
      local tracker = threats[threat:get_id()]
      if caught ~= nil and tracker ~= nil and type(tracker.save_trace) == 'function' then
         tracker:save_trace('menace_listener', caught)                   -- [stonehearth_expanded] stock drops it
         n.kept = n.kept + 1
         if n.kept == 1 or n.kept % 1000 == 0 then
            log(string.format('threat_menace_listener: patched code is running: %d menace listeners kept with their threat (taken down when it leaves sight)', n.kept))
         end
      end
   end
end
function TML.others_stock(ATE)          -- the methods ours relies on: stock, or (destroy) the other mod's wrapper over it
   local destroy = rawget(ATE, '__user_destroy') or ATE.destroy
   return same_span(ATE._unobserve_threat, TML.FILE, 258, 265)
         and (same_span(destroy, TML.FILE, 74, 82) or PAIRS.holds(destroy, 'v534_threat_revalidate.lua'))
end
function TML.decide(ATE)                -- with the other mod, at the first game loop
   if not TML.others_stock(ATE) then
      return 'AvoidThreateningEntities _unobserve_threat / destroy are not the stock ones (' .. TML.FILE .. ':258-265, 74-82)'
   end
   local current = ATE._observe_threat
   if same_span(current, TML.FILE, 235, 256) then
      return TML.install(ATE, current)        -- The other mod's fix off or skipped: stock holds the slot
   end
   local file = PAIRS.file('threat_menace_listener', current)
   if file == nil then
      return '_observe_threat is held by ' .. PAIRS.where(current) .. ', neither stock nor the other mod\'s fix: ours stays out'
   end
   if TML.STOCK == nil then
      return 'the other mod\'s fix holds _observe_threat and the stock one was not captured at load: the other mod\'s fix fixes this bug in this game'
   end
   TML.install(ATE, TML.STOCK)
   log(string.format('threat_menace_listener: took _observe_threat from the other mod\'s fix (%s); ours wraps the stock one', file))
end
local function fix_threat_menace_listener()
   if config('threat_menace_listener', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.threat_menace_listener = false; default true)'
   end
   local ok, ATE = pcall(radiant.mods.require, TML.PATH)
   if not ok or type(ATE) ~= 'table' then
      return 'AvoidThreateningEntities not found'
   end
   -- RC 3: the same fix is baked into our copy of the stock file (patches\smod ...\avoid_threatening_entities_observer.lua
   -- :252, which saves the menace listener in place of the second location trace; its own switch
   -- mods.stonehearth.stonehearth_expanded_threat_menace_listener). That file marks its class when it loads; then this
   -- wrapper would only save the same listener a second time, so it stands down.
   if rawget(ATE, '_stonehearth_expanded_baked_threat_menace_listener') ~= nil then
      return 'stands down: baked into the stock file (' .. TML.FILE .. ':252, switch mods.stonehearth.stonehearth_expanded_threat_menace_listener)'
   end
   if PAIRS.installed() then
      return PAIRS.later('threat_menace_listener', function() return TML.decide(ATE) end)
   end
   if not same_span(ATE._observe_threat, TML.FILE, 235, 256) or not TML.others_stock(ATE) then
      return 'AvoidThreateningEntities is not the stock one (' .. TML.FILE .. ' spans differ)'
   end
   return TML.install(ATE, ATE._observe_threat)
end

-- GUARD combat_music_threat ----------------------------------------------------------------------------------------------
-- docs\music_bugs.md. The combat music follows the faction's threat datastore (threat_level, in_combat), which only the
-- client sound service and the kitty encounters' "fight over" checks read. Stock counts every seen entity of a hostile
-- player (its menace, or 0.1 without one) and turns in_combat on at any engagement report while that sum is > 0.05;
-- in_combat then stays on until the sum is <= 0.05. Here only hostiles that can fight count, for that datastore only:
-- global vision, the 'new_threat' sighting events, missions and every AI decision are untouched. The kitty protectors
-- (Jacko, ACE's Mila) leave when in_combat goes off, so with this fix they can leave sooner (user decision).
-- Both replacements return at once for a removed population (destroy drops its threat datastore, population_faction.lua
-- 243-246; stock raised at :969 / :757 there): the error-path guard of faction_destroyed_listeners, built in here.
local PF_FILE = 'stonehearth/services/server/population/population_faction.lua'
local ENGAGED = 'stonehearth:population:engaged_in_combat'

-- Why a hostile does not count for the combat music (nil: it counts), and whether it has a job without the 'combat' role.
-- No AI: tents, totems, banners, dropped loot. A job without the combat role (NPC workers, harvesters, thieves): counts
-- only while it fights (has a primary target, CombatStateComponent:is_in_combat). "A job" means a job uri: the monster
-- mixin (mixins/monster/monster.json) gives every monster a job component, and one whose tuning sets no job (zombies,
-- skeletons, wolves, ogres, default goblins / kobolds / orcs, ACE undead and bears) has no job uri and no roles; those
-- are fighters and always count.
local function music_skip_reason(entity)
   if not entity or not entity:is_valid() then
      return 'gone', false
   end
   if not entity:get_component('stonehearth:ai') then
      return 'no AI', false
   end
   local job = entity:get_component('stonehearth:job')
   local job_uri = job and type(job.get_job_uri) == 'function' and job:get_job_uri()
   if job_uri and type(job.has_role) == 'function' and not job:has_role('combat') then
      if not stonehearth.combat:is_in_combat(entity) then
         return 'non-combat job, not fighting', true
      end
      return nil, true
   end
   return nil, false
end

local function describe(entity)
   if not entity or not entity:is_valid() then
      return 'a removed entity'
   end
   return string.format('%s (%s)', tostring(entity:get_uri()), tostring(radiant.entities.get_player_id(entity)))
end

local function summary(skipped)   -- "2x uri [reason], ..." of the hostiles left out, sorted
   local parts = {}
   for key, count in pairs(skipped or {}) do
      parts[#parts + 1] = count .. 'x ' .. key
   end
   table.sort(parts)
   return #parts > 0 and table.concat(parts, ', ') or 'none'
end

local function fix_combat_music_threat()
   local mode = config('combat_music_threat', true, function(v) return v == 'log' end)
   local verify = mode == 'log'
   if mode ~= true and not verify then
      return 'off (mods.stonehearth_expanded_bugfix.combat_music_threat = false; default true; "log" = stock behaviour, logs what it would change)'
   end
   local PF = radiant.mods.require('stonehearth.services.server.population.population_faction')
   -- best-of-2 (d): another mod loaded first, its fix (the twin, v926_workermusic.lua; the twin's guard, the twin
   -- of faction_destroyed_listeners, inside it) holds _update_threat_level. Ours is a full copy of stock's 963-983 that
   -- never calls the function it replaces, so it takes the slot (the twin goes with it); faction_destroyed_listeners then
   -- finds ours there. "log" mode is stock behaviour: there the twin stays. (Ours first: the twin's stock check skips it.)
   local twin_why = PAIRS.pair('combat_music_threat', type(PF) == 'table' and PF._update_threat_level)
   local took_v926 = false
   if twin_why then
      if verify then
         return twin_why
      end
      took_v926 = true
   end
   if type(PF) ~= 'table' or not (took_v926 or same_span(PF._update_threat_level, PF_FILE, 963, 983))
         or not same_span(PF._create_combat_listener, PF_FILE, 1328, 1336) then
      return 'PopulationFaction is not the stock one (' .. PF_FILE .. ':963-983, 1328-1336)'
   end
   local n = { engagement = 0, threat = 0, gone = 0 }
   local function removed_population(self)   -- an event for a population whose destroy ran (faction_destroyed_listeners)
      n.gone = n.gone + 1
      if n.gone == 1 or n.gone % 100 == 0 then
         log(string.format('combat_music_threat: an event for the removed population %s ignored (its threat datastore is gone; stock: script error) (%d times)',
               tostring(self._sv.player_id), n.gone))
      end
   end

   -- A hostile with a non-combat job counts while it fights: watch its combat state while it is in global vision, and
   -- recount at once when it changes (so a worker that gives up drops out at once; stock's 10 s "escaped" delay is only
   -- for hostiles that go out of sight, which still applies). Not in "log" mode: stock never recounts on combat state.
   local function watch(self, id, entity)
      if verify then
         return
      end
      local w = rawget(self, '_stonehearth_expanded_music_watch')
      if not w then
         w = {}
         self._stonehearth_expanded_music_watch = w
      end
      if not w[id] then
         w[id] = radiant.events.listen(entity, 'stonehearth:combat:in_combat_changed', function()
               if self._global_vision and self._global_vision[id] and self._sv.threat_data then
                  self:_update_threat_level()
               end
            end)
      end
   end
   local function sweep(self)
      local w = rawget(self, '_stonehearth_expanded_music_watch')
      if w then
         for id, listener in pairs(w) do
            if not self._global_vision[id] then
               listener:destroy()
               w[id] = nil
            end
         end
      end
   end

   local last_state = setmetatable({}, { __mode = 'k' })   -- faction -> last logged 'stock counts / we count' state
   local ran = false
   PF._update_threat_level = function(self)
      if self._sv.threat_data == nil then   -- a removed population: its datastore is gone (see faction_destroyed_listeners)
         removed_population(self)
         return
      end
      local stock_level, threat_level, skipped = 0, 0, nil
      for id, entry in pairs(self._global_vision) do
         stock_level = stock_level + entry.threat_level
         local why, non_combat_job = music_skip_reason(entry.entity)
         if non_combat_job then
            watch(self, id, entry.entity)
         end
         if why then
            skipped = skipped or {}
            local key = (why ~= 'gone' and tostring(entry.entity:get_uri()) or 'removed entity') .. ' [' .. why .. ']'
            skipped[key] = (skipped[key] or 0) + 1
         else
            threat_level = threat_level + entry.threat_level
         end
      end
      sweep(self)
      self._stonehearth_expanded_stock_threat, self._stonehearth_expanded_music_threat, self._stonehearth_expanded_skipped = stock_level, threat_level, skipped
      if not ran then
         ran = true
         log('combat_music_threat: patched code is running' .. (verify and ' (log only)' or ''))
      end
      -- one line whenever leaving out the non-fighters changes the answer to "is there a threat" (stock > 0.05, ours not)
      local state = (stock_level > 0.05 and 'S' or 's') .. (threat_level > 0.05 and 'O' or 'o')
      if last_state[self] ~= state then
         last_state[self] = state
         if skipped and state == 'So' then
            n.threat = n.threat + 1
            log(string.format('combat_music_threat: %s: stock threat %.1f %s; non-fighters: %s', tostring(self._sv.player_id),
                  stock_level, verify and 'kept (log only)' or 'not counted', summary(skipped)))
         end
      end
      if verify then
         threat_level = stock_level
      end

      -- stock from here (population_faction.lua:969-982), with the sum of the hostiles that can fight
      local threat_d = self._sv.threat_data:get_data()
      local in_combat = threat_d.in_combat or false

      -- if total threat level is 0 then we are not longer in combat
      if threat_level <= 0.05 then
         self:_create_combat_listener()
         in_combat = false
      end

      -- update the threat level
      self._sv.threat_data:set_data({
         threat_level = threat_level,
         in_combat = in_combat
      })
   end

   -- an engagement report turns in_combat on only for a hostile that counts (not a critter that was hunted, not a worker
   -- a hearthling shied away from); every other report goes to the faction's own handler (stock's or ACE's) as before
   local function on_engaged(self, evt)
      if self._sv.threat_data == nil then   -- a removed population: stock's / ACE's handler would index the missing datastore
         removed_population(self)
         return
      end
      local entity = evt and evt.entity
      local why
      if not entity or not entity:is_valid() then
         why = 'gone'
      else
         local their = radiant.entities.get_player_id(entity)
         if their ~= self._sv.player_id then   -- the handler itself ignores our own units
            if not stonehearth.player:are_player_ids_hostile(self._sv.player_id, their) then
               why = 'not hostile'
            else
               why = music_skip_reason(entity)
            end
         end
      end
      if why then
         local threat_d = self._sv.threat_data and self._sv.threat_data:get_data()
         if threat_d and not threat_d.in_combat then   -- only reports that could have switched the music on
            n.engagement = n.engagement + 1
            if n.engagement <= 20 or n.engagement % 100 == 0 then
               log(string.format('combat_music_threat: %s: engagement by %s [%s] %s (threat: stock %.1f, counted %.1f; ' ..
                     'left out: %s); %d times', tostring(self._sv.player_id), describe(entity), why,
                     verify and 'passed on (log only)' or 'ignored', rawget(self, '_stonehearth_expanded_stock_threat') or 0,
                     rawget(self, '_stonehearth_expanded_music_threat') or 0, summary(rawget(self, '_stonehearth_expanded_skipped')), n.engagement))
            end
         end
         if not verify then
            return
         end
      end
      return self:_on_combat_started(evt)
   end
   PF._create_combat_listener = function(self)
      if not self._sv.is_npc and not self._combat_listener then
         -- Listen on combat engagement, npc players do not need a listener
         self._combat_listener = radiant.events.listen(self, ENGAGED, self, on_engaged)
      end
   end
   stonehearth_expanded_bugfix._music_skip_reason = music_skip_reason
   stonehearth_expanded_bugfix._music_counts = n
   stonehearth_expanded_bugfix._music_update_threat_level = PF._update_threat_level   -- (faction_destroyed_listeners: has the guard)
   log('combat_music_threat: on' .. (verify and ' (log only: stock behaviour, logs what it would change)' or ''))
   if took_v926 then
      log('combat_music_threat: another mod loaded first: ours took PopulationFaction:_update_threat_level from the other mod\'s fix (v926_workermusic.lua); the twin inside it is off with it')
   end
end

-- GUARD faction_destroyed_listeners (on by default, error path; our notes) ----------------
-- A population is destroyed when a multiplayer player is removed (player_service.lua:85-112 remove_player, :98 ->
-- population_service.lua:32-39 -> stock population_faction.lua:217-247 destroy, which destroys the faction's threat
-- datastore and sets it to nil at :243-246). Its listeners stay: activate (:130-180) keeps neither the
-- 'stonehearth:amenity_changed' listener (:154) nor the population-wide 'stonehearth:population:entity_destroyed' listener
-- (:159-165), and destroy does not remove the engagement listener (_create_combat_listener :1328-1336). These events come
-- with trigger_async (amenity: player_service.lua:359-367, :378-381; entity destroyed: population_faction.lua:913-915;
-- engagement: combat_service.lua:795-803), so one queued for that population before its removal is delivered after it:
-- _on_amenity_changed (708-715) and _on_global_vision_entity_destroyed (958-961) reach _update_threat_level (963-983),
-- which indexes self._sv.threat_data at :969, and _on_combat_started (756-772) indexes it at :757: "attempt to index
-- field 'threat_data' (a nil value)", one script error per event.
-- Here those two functions return when the threat datastore is gone. Only a destroyed population has none (create :114
-- and fixup_post_load :1346 make it), and stock raises at that line every time it is missing, so nothing else changes;
-- everything else is the game's code. (Removing the listeners at destroy instead would need a copy of activate, which ACE
-- wraps, ace_population_faction.lua:8-26, because stock keeps no handle to them.) combat_music_threat (on by default)
-- replaces _update_threat_level and the engagement listener itself; both of its replacements have the same guard, so then
-- only the stock functions it does not replace are wrapped here. ACE replaces _on_combat_started
-- (ace_population_faction.lua:623-640, the same read at :624): in ACE games that part stands down here (an ACE-side twin is
-- needed for games with combat_music_threat off; with it on, its engagement handler guards first in either game).
-- Off: mods.stonehearth_expanded_bugfix.faction_destroyed_listeners = false.
local function fix_faction_destroyed_listeners()
   if config('faction_destroyed_listeners', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.faction_destroyed_listeners = false; default true)'
   end
   local ok, PF = pcall(radiant.mods.require, 'stonehearth.services.server.population.population_faction')
   if not ok or type(PF) ~= 'table' then
      return 'PopulationFaction not found'
   end
   local music = rawget(stonehearth_expanded_bugfix, '_music_update_threat_level')
   local threat_stock = same_span(PF._update_threat_level, PF_FILE, 963, 983)
   -- The other mod's replacement of _update_threat_level (the other mod went first) has this guard too (the other mod's fix): the threat half
   -- is then the other mod's, the engagement half (no fix in the other mod) is still ours. (Only with combat_music_threat off or in "log"
   -- mode: on, it took the slot from the twin before this runs, best-of-2 (d), and ours is found here.)
   local threat_other = PAIRS.pair('faction_destroyed_listeners', PF._update_threat_level)
   if not threat_stock and not threat_other and not (music ~= nil and PF._update_threat_level == music) then
      return 'PopulationFaction:_update_threat_level is neither the stock one (' .. PF_FILE .. ':963-983) nor combat_music_threat\'s'
   end
   local combat_why
   if rawget(_G, 'stonehearth_ace') ~= nil then          -- (ACE's patching runs on required_loaded too, in hash order)
      combat_why = 'ACE is loaded: its _on_combat_started (ace_population_faction.lua:623-640) is not guarded here'
   elseif not same_span(PF._on_combat_started, PF_FILE, 756, 772) then
      combat_why = 'PopulationFaction:_on_combat_started is not the stock one (' .. PF_FILE .. ':756-772)'
   end
   if threat_other and combat_why then
      return threat_other .. '; engagement report: ' .. combat_why
   end
   local n = { threat = 0, engaged = 0 }
   stonehearth_expanded_bugfix._faction_destroyed_listeners = n                        -- (offline test)
   local ran = false
   local function gone(self, what, text)
      n[what] = n[what] + 1
      if n[what] == 1 or n[what] % 100 == 0 then
         log(string.format('faction_destroyed_listeners: %s for the removed population %s ignored (its threat datastore is gone; stock: script error) (%d times)',
               text, tostring(self._sv.player_id), n[what]))
      end
   end
   local function running()
      if not ran then
         ran = true
         log('faction_destroyed_listeners: patched code is running')
      end
   end
   if threat_stock then
      local stock_update = PF._update_threat_level
      PF._update_threat_level = function(self, ...)
         running()
         if self._sv.threat_data == nil then                              -- destroyed (population_faction.lua:243-246)
            gone(self, 'threat', 'a threat update (amenity change, entity destroyed, sighting)')
            return
         end
         return stock_update(self, ...)
      end
   end
   if not combat_why then
      -- the stock listener holds the function it was given (:1331-1334): this applies to listeners made after it, which is
      -- every listener of a loaded game (activate runs after required_loaded) and of a population made later
      local stock_started = PF._on_combat_started
      PF._on_combat_started = function(self, ...)
         running()
         if self._sv.threat_data == nil then                              -- destroyed (population_faction.lua:243-246)
            gone(self, 'engaged', 'an engagement report')
            return
         end
         return stock_started(self, ...)
      end
   end
   log(string.format('faction_destroyed_listeners: on (threat update: %s; engagement report: %s)',
         threat_stock and 'stock function guarded' or threat_other or 'combat_music_threat\'s replacement, guarded there',
         combat_why and ('not guarded here: ' .. combat_why .. (music and '; combat_music_threat\'s handler guards it' or ''))
               or 'stock function guarded'))
end

-- GUARD drop_all_once (on by default, GAMEPLAY) -----------------------------------------------------------------------------------
-- Catalogue C12 (our notes). In stock storage_component.lua, emptying a storage that is
-- flagged for restocking (the player told the crate to be moved) goes through drop_all (150-180), which takes the items
-- out with remove_item (447-497) one at a time. Each remove_item reports the change through _on_contents_changed
-- (541-559); seeing items still inside and the restock flag, that starts another drop_all. So one drop_all call per item
-- piles up on the stack, and each places every item it listed: a quadratic number of placements in one frame. Here the
-- storage is marked while its drop_all runs, and a drop_all asked for the same storage in that time does nothing and
-- answers an empty list. The first call then handles every item exactly once (its placements were the final ones before
-- as well). Calls that do not overlap go straight to stock's code. Games without ACE only: ACE ships its own drop_all,
-- whose counterpart is stonehearth_expanded_ace PATCH 30 (drop_all_once), and this guard stands down when ACE is loaded.
-- On by default since 2026-11-22 (user: every fix on; the stock twin of the ACE fix; off: mods.stonehearth_expanded_bugfix.drop_all_once = false). It was opt-in until a play test, because item spots are random and the placements
-- of the overlapping calls no longer happen.
local STORAGE_FILE = 'stonehearth/components/storage/storage_component.lua'

local function fix_drop_all_once()
   if config('drop_all_once', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.drop_all_once = false; default true)'
   end
   if rawget(_G, 'stonehearth_ace') ~= nil then
      return 'ACE is loaded (its drop_all is fixed by stonehearth_expanded_ace drop_all_once)'
   end
   local ok, SC = pcall(radiant.mods.require, 'stonehearth.components.storage.storage_component')
   if not ok or type(SC) ~= 'table' then
      return 'StorageComponent not found'
   end
   if not same_span(SC.drop_all, STORAGE_FILE, 150, 180) or not same_span(SC.remove_item, STORAGE_FILE, 447, 497)
         or not same_span(SC._on_contents_changed, STORAGE_FILE, 541, 559) then
      return 'StorageComponent is not the stock one (' .. STORAGE_FILE .. ':150-180, 447-497, 541-559; ACE games: stonehearth_expanded_ace drop_all_once)'
   end
   local stock_drop_all = SC.drop_all
   local n = { outer = 0, nested = 0 }
   stonehearth_expanded_bugfix._drop_all_once = n                                      -- (offline test)
   local ran = false
   SC.drop_all = function(self, ...)
      if rawget(self, '_stonehearth_expanded_in_drop_all') then
         n.nested = n.nested + 1
         if n.nested == 1 or n.nested % 1000 == 0 then
            log(string.format('drop_all_once: a storage asked to drop all again while dropping all; skipped (%d nested calls in %d drops)',
                  n.nested, n.outer))
         end
         return {}
      end
      if not ran then
         ran = true
         log('drop_all_once: patched code is running')
      end
      n.outer = n.outer + 1
      self._stonehearth_expanded_in_drop_all = true
      local args, nargs = { ... }, select('#', ...)
      local okd, r = xpcall(function() return stock_drop_all(self, unpack(args, 1, nargs)) end, function(e)
            log('drop_all_once: error inside drop_all (raised again): ' .. debug.traceback(tostring(e), 2))
            return e
         end)
      self._stonehearth_expanded_in_drop_all = nil
      if not okd then
         error(r, 0)                         -- stock's own error, raised again once the mark is cleared (traceback logged)
      end
      return r
   end
end

-- GUARD heal_score_gone (error path only) -------------------------------------------------------------------------------
-- catalogue E16 (our words; docs\stock_bug_guards.md "v2 backlog", seen once in rs4xc2). Stock
-- find_healable_target_observer.lua: TargetTable:set_value announces a change with an async 'modify' event; when the
-- patient's entry is removed before that event arrives, _on_target_table_changed (404-424) calls _update_target_score
-- (357-375), get_value answers nil for a target that is still valid, and _calculate_target_cost_benefit (558-613) raises
-- at "heal_score - leash_penalty" (:595) for a patient in sight: a script error, and that event's _check_for_target is
-- lost. Now a missing value counts as 0. Every branch of _calculate_target_cost_benefit that returns before :595 returns 0
-- without reading the value, so every call that worked before gives the same result; the one that raised now scores the
-- patient 0 (as for a patient who needs nothing), and the 'remove' event that follows clears the entry as before. ACE
-- 0.9.6.21b does not replace these functions (its mixin changes activate, _get_target_score, _heal_target, _find_target).
-- ACE 0.9.6.22 also replaces _calculate_target_cost_benefit (ace_find_healable_target_observer.lua:138-194: nil checks for
-- the target, its mob and the healer's location). It still computes "heal_score - leash_penalty" with the value it is
-- given, so the error stays and this guard applies with either function: ACE's early returns are 0 too, so a missing
-- value counted as 0 again changes only the call that raised.
-- Same file as docs\dev_comment_fix_plan.md #8 (the healer observer's ipairs listener leak, planned for the AI chat): that fix
-- touches other functions of this observer; both are span-checked against stock, so they compose (whichever applies
-- second must check the stock span of its own functions only).
local HEALER_FILE = 'stonehearth/ai/observers/find_healable_target_observer.lua'
local HEALER_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_find_healable_target_observer.lua'
-- the healer's scoring function: stock's (558-613) or ACE 0.9.6.22's (138-194); nil for any other
local function healer_score_kind(FHT)
   if same_span(FHT._calculate_target_cost_benefit, HEALER_FILE, 558, 613) then
      return 'stock'
   elseif same_span(FHT._calculate_target_cost_benefit, HEALER_ACE_FILE, 138, 194) then
      return 'ace'
   end
   return nil
end

-- With the other mod (our notes, best-of-2): the other mod's fix of this bug (the twin) is a branch inside its copy of
-- _calculate_target_cost_benefit (v688_healerpos.lua; one body with the twins, fixes of other bugs), not
-- in our slot. Ours only calls that method: with the other mod first it goes over the twin's copy (accepted here), with ours first
-- installs later (it does not pin _update_target_score). Either way ours runs and never passes a nil value, so
-- 's branch stays dormant while the twin's other fixes keep running.
local function fix_heal_score_gone()
   if not config('heal_score_gone', true) then
      return 'off (mods.stonehearth_expanded_bugfix.heal_score_gone = false)'
   end
   local ok, FHT = pcall(radiant.mods.require, 'stonehearth.ai.observers.find_healable_target_observer')
   if not ok or type(FHT) ~= 'table' then
      return 'FindHealableTargetObserver not found'
   end
   local over_v688 = PAIRS.holds(FHT._calculate_target_cost_benefit, 'v688_healerpos.lua')
   if not same_span(FHT._update_target_score, HEALER_FILE, 357, 375) or not (over_v688 or healer_score_kind(FHT)) then
      return 'FindHealableTargetObserver is not the stock one (' .. HEALER_FILE .. ':357-375, 558-613; or with ACE 0.9.6.22\'s '
         .. HEALER_ACE_FILE .. ':138-194; or the other mod\'s scorer, v688_healerpos.lua)'
   end
   local gone = 0
   -- stock _update_target_score (357-375) with "or 0" on the value
   FHT._update_target_score = function(self, id, target)
      local location = radiant.entities.get_world_location(self._entity)
      local heal_score = self._target_table:get_value(target)
      if heal_score == nil then
         gone = gone + 1
         stonehearth_expanded_bugfix._heal_score_gone = gone                       -- (offline test)
         if gone == 1 or gone % 100 == 0 then
            log(string.format('heal_score_gone: a healer re-scored a patient no longer in its list (async change after the removal); scored 0 (%d times)', gone))
         end
         heal_score = 0
      end
      local score = self:_calculate_target_cost_benefit(location, target, heal_score)

      self._scored_targets[id] = {
         target = target,
         score = score
      }

      if target == self._highest_scored_target and score < self._highest_score then
         -- targe may no longer be the highest scored target
         self:_update_highest_scored_target()
      elseif score > self._highest_score then
         -- target has become the highest scored target
         self._highest_score = score
         self._highest_scored_target = target
      end
   end
   if over_v688 then
      log('heal_score_gone: on (a missing value scores 0; another mod loaded first: ours goes over the other mod\'s scorer, v688_healerpos.lua, whose branch then never runs)')
   end
end

-- GUARD healer_observer_cleanup (on by default; exact) ----------------------------------------------------
-- docs\dev_comment_bugs.md #8 (fix plan item 8). Stock find_healable_target_observer.lua:
--  - _remove_all_entities_traces (104-114) copies the trace ids into an array and then loops `for id in ipairs(trace_ids)`,
--    so id is 1, 2, 3 ... and no real trace is removed (aggro_observer.lua:166 has the correct `for _, id in ipairs`).
--    destroy() therefore leaves, for every entity the healer could see, its player-id trace and its health and
--    incapacitation listeners, all pointing at the dead observer;
--  - _initialize_running (85-102) adds a work_order:status_changed listener it never keeps, so it is never destroyed;
--  - after the cleric dies, is demoted or changes job, every health change of those allies still re-scores on the dead
--    observer, and _calculate_target_cost_benefit (558-613) reads the healer's location (nil by then) at :600: "No
--    matching overload ... distance_to" (run 20261120_025341, stack :279 -> :308 -> :360 -> :600).
-- With mods.stonehearth_expanded_bugfix.healer_observer_cleanup = true:
--  - the loop takes the ids (`for _, id in ipairs`), and stock's own _remove_entity_traces does the rest;
--  - the work-order listener is kept in a field (an older one is destroyed first, so it is never doubled) and destroyed in
--    _unsubscribe_from_events (134-155), which stock's destroy calls (also under ACE's class library, whose destroy calls
--    the class's own destroy);
--  - _calculate_target_cost_benefit returns 0 when the healer has no location, where stock throws at :600; every branch
--    that returned before :600 returned 0 too, so every call that worked gives the same result.
-- A live observer with a location makes the same calls with the same results as stock. Composes with heal_score_gone, which
-- replaces _update_target_score (this guard does not touch it). ACE 0.9.6.21b does not replace these four functions; ACE
-- 0.9.6.22 replaces _calculate_target_cost_benefit (138-194, a healer without a location handled), so there only the
-- traces / listener parts apply (stonehearth_expanded_bugfix._healer_observer_cleanup_variant = 'ace'). ACE's own
-- medic-capabilities listener (its activate) is not destroyed either; that is ACE's code, so it is a
-- stonehearth_expanded_ace item, not part of this guard.
local function fix_healer_observer_cleanup()
   local other_early = PAIRS.early('healer_observer_cleanup')
   if other_early then
      return other_early
   end
   if config('healer_observer_cleanup', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.healer_observer_cleanup = false; default true)'
   end
   local ok, FHT = pcall(radiant.mods.require, 'stonehearth.ai.observers.find_healable_target_observer')
   if not ok or type(FHT) ~= 'table' then
      return 'FindHealableTargetObserver not found'
   end
   -- ACE 0.9.6.22 replaces _calculate_target_cost_benefit (ace_find_healable_target_observer.lua:138-194) and handles a
   -- healer without a location itself; the other three functions stay stock's, the ipairs typo included
   local score_kind = healer_score_kind(FHT)
   if not same_span(FHT._remove_all_entities_traces, HEALER_FILE, 104, 114)
         or not same_span(FHT._initialize_running, HEALER_FILE, 85, 102)
         or not same_span(FHT._unsubscribe_from_events, HEALER_FILE, 134, 155)
         or not score_kind then
      return 'FindHealableTargetObserver is not the stock one (' .. HEALER_FILE .. ':85-114, 134-155, 558-613; or with ACE 0.9.6.22\'s '
         .. HEALER_ACE_FILE .. ':138-194)'
   end
   local n = { traces = 0, listeners = 0, no_location = 0 }
   stonehearth_expanded_bugfix._healer_observer_cleanup = n                          -- (offline test)
   local function note(kind, msg)
      n[kind] = n[kind] + 1
      if n[kind] == 1 or n[kind] % 100 == 0 then
         log(string.format('healer_observer_cleanup: %s (%d times)', msg, n[kind]))
      end
   end
   -- stock 104-114 with the loop fixed
   FHT._remove_all_entities_traces = function(self)
      local trace_ids = {}
      for id in pairs(self._entity_traces) do
         -- have to make a new table of the ids, or we will be modifying while iterating.
         table.insert(trace_ids, id)
      end

      for _, id in ipairs(trace_ids) do                                 -- [stonehearth_expanded] stock: for id in ipairs(trace_ids)
         self:_remove_entity_traces(id)
      end
      if #trace_ids > 0 then
         note('traces', string.format("a healer's observer removed its %d allies' traces (stock left them)", #trace_ids))
      end
   end
   -- stock 85-102 with the listener kept
   FHT._initialize_running = function(self)
      local set_running_from_work_order = function()
         local work_order = self._sv._entity:get('stonehearth:work_order')
         if work_order and not work_order:is_work_order_enabled('job') then
            self._running = false
         else
            self._running = true
            if self._entity then
               self:_check_for_target()
            end
         end
      end

      set_running_from_work_order()
      local old = rawget(self, '_stonehearth_expanded_work_order_listener')             -- [stonehearth_expanded] stock: the listener is not kept
      if old then
         old:destroy()
      end
      self._stonehearth_expanded_work_order_listener = radiant.events.listen(self._sv._entity, 'stonehearth:work_order:status_changed', function(e)
            set_running_from_work_order()
         end)
   end
   local stock_unsubscribe, stock_score = FHT._unsubscribe_from_events, FHT._calculate_target_cost_benefit
   FHT._unsubscribe_from_events = function(self)
      stock_unsubscribe(self)
      local l = rawget(self, '_stonehearth_expanded_work_order_listener')
      if l then
         self._stonehearth_expanded_work_order_listener = nil
         l:destroy()
         note('listeners', "a healer's observer destroyed its work-order listener (stock kept it)")
      end
   end
   if score_kind == 'stock' then                                     -- (ACE 0.9.6.22's own function needs no guard)
      FHT._calculate_target_cost_benefit = function(self, entity_location, target, heal_score)
         if entity_location == nil then
            note('no_location', 'a healer without a location scored a patient 0 (stock: script error at :600)')
            return 0
         end
         return stock_score(self, entity_location, target, heal_score)
      end
   end
   stonehearth_expanded_bugfix._healer_observer_cleanup_variant = score_kind      -- (offline test)
end

-- GUARD rescue_order_done (on by default, GAMEPLAY / visual: goes with client_has_buff) --------------------------------
-- Play test 2026-11-22, row 34: "The revive icon remained on the hearthling even after being fully recovered." Stock
-- combat_server_commands_service.lua: a soldier's rescue order (the Move order on a downed hearthling of its own player,
-- which the client offers only with client_has_buff) goes _issue_individual_event -> _initiate_rescue (333-348) and
-- _place_marker, whose "ghost" is the downed hearthling itself: 'stonehearth:effects:rescue_effect' runs on it. The
-- order's task (stonehearth:rescue_citizen, once) reports to check_command_complete (564-648), which ends only move and
-- attack orders. For 'stonehearth:rescue_target' it ends nothing: after the rescue the effect stays on the hearthling, the
-- order stays in _sv.individual_commands (after every load it is issued again and its marker effect run again, :91-106),
-- and the soldier's party orders are not given back. Only a new order for that soldier, or its death, ends it. An order
-- whose hearthling is rescued by someone else, recovers or dies stays open the same way. (The town's own rescue request,
-- IncapacitationComponent:_toggle_rescue, uses the same effect but is cleared when the hearthling is put in bed.)
-- With mods.stonehearth_expanded_bugfix.rescue_order_done = true:
--  - when the order's task completes, the order ends the way stock ends a finished move order (the move branch of
--    564-648): marker removed, order and task record cleared; stock's check then runs and gives party orders back;
--  - when an open rescue order's hearthling is no longer waiting for rescue (recuperating, back to normal, dead or gone),
--    the order is cancelled with stock's _cancel_order_on_entity (805-823, what the UI's cancel does). This is checked
--    when that hearthling's 'stonehearth:entity:incapacitate_state_changed' fires (stock fires it on every way out of the
--    downed states), and once, one game loop after a load (so saves that already hold such an order are cleaned up).
-- An order whose hearthling is still down (waiting, or being carried) is left alone. ACE does not replace these functions
-- (ace_combat_server_commands_service.lua adds cancel_order_on_target and party-command checks).
local COMBAT_ORDERS_FILE = 'stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua'
local RESCUE_ORDER = 'stonehearth:rescue_target'

local function fix_rescue_order_done()
   if config('rescue_order_done', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.rescue_order_done = false; default true)'
   end
   local ok, CSC = pcall(radiant.mods.require, 'stonehearth.services.server.combat_server_commands.combat_server_commands_service')
   if not ok or type(CSC) ~= 'table' then
      return 'CombatServerCommandsService not found'
   end
   -- _cancel_order_on_entity is only called, never replaced: the other mod's (0.99.7) twin (v1534_civmove.lua, "Move
   -- orders for every hearthling", on by default in the other mod) wraps it to release its own hold and then calls the function it
   -- found, so with another mod loaded first that wrapper is accepted too (the other mod review 2026-12-11: before, this fix stood down in
   -- the loads where the other mod came first, and the other mod does not fix this bug)
   local cancel_ok = same_span(CSC._cancel_order_on_entity, COMBAT_ORDERS_FILE, 805, 823)
         or PAIRS.holds(CSC._cancel_order_on_entity, 'v1534_civmove.lua')
   if not same_span(CSC._initiate_rescue, COMBAT_ORDERS_FILE, 333, 348)
         or not same_span(CSC._remove_marker, COMBAT_ORDERS_FILE, 446, 484)
         or not same_span(CSC.check_command_complete, COMBAT_ORDERS_FILE, 564, 648)
         or not cancel_ok then
      return 'CombatServerCommandsService is not the stock one (' .. COMBAT_ORDERS_FILE .. ':333-348, 446-484, 564-648, 805-823'
             .. '; _cancel_order_on_entity may also be the other mod\'s wrapper)'
   end
   local n = { done = 0, moot = 0, loaded = 0 }
   stonehearth_expanded_bugfix._rescue_order_done = n                                -- (offline test)
   local function note(kind, msg)
      n[kind] = n[kind] + 1
      if n[kind] <= 20 or n[kind] % 100 == 0 then
         log(string.format('rescue_order_done: %s (%d times)', msg, n[kind]))
      end
   end
   local function still_down(target)
      if target == nil or not target:is_valid() then
         return false
      end
      local ic = target:get_component('stonehearth:incapacitation')
      if not ic or not ic:is_incapacitated() or ic:is_rescued() then
         return false
      end
      local okd, state = pcall(function() return ic._sv.sm:get_current_state() end)
      return not (okd and state == 'dead')
   end
   local watching = {}                                                -- downed hearthling id -> state listener
   local sweep
   local function watch(service, target)
      if target == nil or not target:is_valid() or watching[target:get_id()] then
         return
      end
      watching[target:get_id()] = radiant.events.listen(target, 'stonehearth:entity:incapacitate_state_changed', function()
            sweep(service, 'moot')
         end)
   end
   -- cancel every open rescue order whose hearthling is no longer down; keep watching the others
   sweep = function(service, kind)
      local open = {}
      for _, cmd in pairs(service._sv.individual_commands) do
         if cmd.command_type == RESCUE_ORDER then
            open[#open + 1] = cmd
         end
      end
      local keep = {}
      for _, cmd in ipairs(open) do
         if still_down(cmd.target) then
            keep[cmd.target:get_id()] = cmd.target
         elseif cmd.entity and cmd.entity:is_valid() then
            service:_cancel_order_on_entity(cmd.entity)
            note(kind, string.format('a rescue order of %s ended: %s is no longer down (stock: the order and its icon stay)',
                  tostring(cmd.entity), tostring(cmd.target)))
         end
      end
      for id, listener in pairs(watching) do
         if not keep[id] then
            watching[id] = nil
            listener:destroy()
         end
      end
      for _, target in pairs(keep) do
         watch(service, target)
      end
   end
   local stock_complete, stock_initiate = CSC.check_command_complete, CSC._initiate_rescue
   CSC.check_command_complete = function(self, entity, command_type)
      if command_type == RESCUE_ORDER and entity and entity:is_valid() then
         local id = entity:get_id()
         local cmd = self._sv.individual_commands[id]
         if cmd and cmd.command_type == RESCUE_ORDER then
            -- [stonehearth_expanded] as stock's finished move order: marker, order and task record (stock: nothing for a rescue)
            self:_remove_marker(id, cmd, 'individual')
            self._sv.individual_commands[id] = nil
            self._tasks_by_entity[id] = nil
            note('done', string.format('%s finished a rescue order; its icon on %s was removed (stock: it stays)',
                  tostring(entity), tostring(cmd.target)))
         end
      end
      return stock_complete(self, entity, command_type)
   end
   CSC._initiate_rescue = function(self, rescuer, rescuee)
      stock_initiate(self, rescuer, rescuee)
      watch(self, rescuee)
   end
   radiant.events.listen_once(radiant, 'radiant:game_loaded', function()
         -- one game loop later: after stock's own game_loaded listener has issued the saved orders again
         radiant.on_game_loop_once('stonehearth_expanded rescue_order_done load check', function()
               local service = rawget(stonehearth, 'combat_server_commands')
               if service then
                  sweep(service, 'loaded')
               end
            end)
      end)
end

-- GUARD rescue_firepit_filter (on by default, GAMEPLAY compatibility: only when another mod replaces stock's filter) ----
-- Stock return_carried_citizen_to_hearth_site_action.lua:15-22, the last choice of a rescue (priority 0, after the owned
-- and the unowned bed): step 1 stonehearth:material_to_filter_fn { material = 'firepit', owner = the citizen's player },
-- step 2 goto_entity_type with that filter (stop_distance 6), step 3 drop_carried_citizen. Filters are shared by key
-- (stonehearth.ai:filter_from_key), and a mod can replace the material_to_filter_fn action file through its manifest.
-- Swamp Goblins (Workshop 1620908839) does: its fixed_material_to_filter_fn_action.lua (lines 30-38) also rejects every
-- placed item, meant for picking up materials. A fire pit in the world is placed, so the fire-pit step never finds one:
-- with no free bed, nobody is rescued until a bed frees (in game 2026-12-10, docs\roadmap_1.1.md "Rescue without a free
-- bed": the filter returned false for the town hearth and a fresh fire pit, the search stayed "searching..."). ACE keeps
-- its pickup variant as its own action (stonehearth_ace:material_to_filter_fn_for_pickup) and is not affected.
-- Now, only when stock's material_to_filter_fn file is replaced (convert_to_canonical_path of the stock path is another
-- file), the fire-pit step makes stock's filter itself (stock material_to_filter_fn_action.lua:18-29 with material
-- 'firepit': the material and the owner, nothing else) under its own filter key, and its first step is the action's own
-- think output, as stock's owned-bed step does (return_carried_citizen_to_owned_bed_action.lua:15-28, ai.PREV of the first
-- step). Steps 2 and 3 are stock's unchanged. With stock's file in place nothing is changed (log "not needed").
do   -- (a block: the main chunk is at its 200 locals)
local HEARTH_SITE_FILE = 'stonehearth/ai/actions/rescue/return_carried_citizen_to_hearth_site_action.lua'
local MATERIAL_FILTER_FILE = 'stonehearth/ai/actions/material_to_filter_fn_action.lua'
local FIREPIT_FILTER_KEY = 'stonehearth_expanded:rescue_firepit_filter'

local function firepit_filter_fn(owner)      -- stock material_to_filter_fn_action.lua:18-29, material 'firepit'
   return function(item)
         if not radiant.entities.is_material(item, 'firepit') then
            return false
         end
         if owner ~= '' and radiant.entities.get_player_id(item) ~= owner then
            return false
         end
         return true
      end
end

stonehearth_expanded_bugfix._fix_rescue_firepit_filter = function()
   if config('rescue_firepit_filter', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.rescue_firepit_filter = false; default true)'
   end
   local okp, resolved = pcall(function() return _radiant.res.convert_to_canonical_path(MATERIAL_FILTER_FILE) end)
   if not okp then
      return 'not applied: the material_to_filter_fn file was not resolved (' .. tostring(resolved) .. ')'
   end
   if resolved == nil or resolved == MATERIAL_FILTER_FILE then
      return 'not needed (stonehearth\'s own material_to_filter_fn)'
   end
   local okh, H = pcall(radiant.mods.load_script, HEARTH_SITE_FILE)
   if not okh or type(H) ~= 'table' then
      return 'not applied: the hearth-site rescue step was not found (' .. tostring(H) .. ')'
   end
   local seq, base = rawget(H, '_activity_sequence'), rawget(H, '_base_action')
   local function step(i, name)
      return type(seq[i]) == 'table' and seq[i].name == name and type(seq[i].args) == 'table'
   end
   if type(seq) ~= 'table' or #seq ~= 3 or type(base) ~= 'table' or rawget(H, '_think_output_placeholders') ~= nil
         or not step(1, 'stonehearth:material_to_filter_fn') or seq[1].args.material ~= 'firepit'
         or not step(2, 'stonehearth:goto_entity_type') or not step(3, 'stonehearth:drop_carried_citizen')
         or rawget(base, 'start_thinking') ~= nil or rawget(base, 'does') ~= 'stonehearth:return_carried_citizen_to_town' then
      return 'not applied: the hearth-site rescue step is not the stock one (' .. HEARTH_SITE_FILE .. ':15-22)'
   end
   local made = 0
   stonehearth_expanded_bugfix._rescue_firepit_filter = function() return made end      -- (offline test)
   function base:start_thinking(ai, entity, args)
      local owner = args.citizen:get_player_id()
      local key = string.format('material:%s owner:%s', 'firepit', owner)                    -- (stock's key text)
      made = made + 1
      ai:set_think_output({
            filter_fn = stonehearth.ai:filter_from_key(FIREPIT_FILTER_KEY, key, firepit_filter_fn(owner)),
            description = 'material is "firepit"',
         })
   end
   table.remove(seq, 1)
   log('rescue_firepit_filter: on (stonehearth\'s material_to_filter_fn is ' .. tostring(resolved)
         .. '; the rescue fire-pit step uses stock\'s check)')
end
end

-- GUARD raider_give_up (on by default, GAMEPLAY: a stuck departing raider is removed) ---------------------------------
-- docs\dev_comment_bugs.md #7 (fix plan item 7). Stock raid_timeout_observer.lua (the observer of thieves and wolf riders):
-- when the raid timer runs out, _create_depart_task (60-74) starts a stonehearth:depart_visible_area task and never checks
-- its result ("TODO: ... Sometimes, goto_location in depart_visible_area can fail, so entity ends up just standing around
-- instead of despawning. If failed, just destroy the entity with some effect."). The exit point comes from
-- choose_location_outside_town with no reachability test, so a raider walled in or across water re-thinks with a new
-- point forever, each round a failed path search. The action's give_up_after = '1d' is marked "Unused in this action"
-- (depart_visible_area_action.lua:6-9; ACE's copy, which only adds a status text, keeps it unused). Every raider also
-- gets the base game's depart_visible_area_in_place (priority 0; the thief abilities and mixins/monster/monster.json,
-- which wolf raiders and goblins mix in): it removes them in place after its own give_up_after, but its interval starts
-- over each time that action restarts (after every load, or when the real depart action gets ready and then fails).
-- In game (2026-11-21) a plain walled-in thief and wolf rider were both removed by it after about 1 day.
-- With mods.stonehearth_expanded_bugfix.raider_give_up = true, when the depart task is created (after the timer, and again after a load:
-- stock's post_activate re-creates it), a give-up timer is armed for the action's own give_up_after (read from the loaded
-- action class; 1 day if it names none). The deadline is kept in the observer's saved variables, so a load continues the
-- count. When it runs out and the raider is still there, still departing and still an NPC (never a player's entity), it
-- plays the depart chain's own last two steps: the fursplosion effect on a transient proxy at its spot (as
-- run_detached_effect does), then radiant.entities.destroy_entity (as the destroy_entity action does). A raider that
-- leaves normally, or dies, is destroyed first: its observer's destroy calls _destroy_task (91-96), which also cancels the
-- timer. Stock's code runs unchanged around it. ACE does not replace the observer.
local RAID_FILE = 'stonehearth/ai/observers/raid_timeout_observer.lua'
local DEPART_EFFECT = 'stonehearth:effects:fursplosion_effect'      -- depart_visible_area's run_detached_effect

local function fix_raider_give_up()
   if config('raider_give_up', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.raider_give_up = false; default true)'
   end
   local ok, RTO = pcall(radiant.mods.require, 'stonehearth.ai.observers.raid_timeout_observer')
   if not ok or type(RTO) ~= 'table' then
      return 'RaidTimeoutObserver not found'
   end
   if not same_span(RTO._create_depart_task, RAID_FILE, 60, 74) or not same_span(RTO._destroy_task, RAID_FILE, 91, 96) then
      return 'RaidTimeoutObserver is not the stock one (' .. RAID_FILE .. ':60-74, 91-96)'
   end
   local give_up_after = '1d'
   local oka, DVA = pcall(radiant.mods.load_script, 'stonehearth/ai/actions/depart_visible_area_action.lua')
   if oka and type(DVA) == 'table' and type(DVA._base_action) == 'table' then
      DVA = DVA._base_action
   end
   local arg = oka and type(DVA) == 'table' and type(DVA.args) == 'table' and DVA.args.give_up_after
   if type(arg) == 'table' and type(arg.default) == 'string' then
      give_up_after = arg.default
   end
   local give_up_s = stonehearth.calendar:parse_duration(give_up_after)
   local n = { armed = 0, removed = 0, skipped = 0 }
   stonehearth_expanded_bugfix._raider_give_up = n                                    -- (offline test)
   local function give_up_now(self)
      local e = self._sv.entity
      if not (e and e:is_valid()) or not self._sv.departing then
         return
      end
      if not stonehearth.player:is_npc(e) then                         -- never a player's entity (e.g. one that changed sides)
         n.skipped = n.skipped + 1
         return
      end
      local location = radiant.entities.get_world_grid_location(e)
      if location then                                                  -- run_detached_effect_action.lua, as the depart chain
         local proxy = radiant.entities.create_entity('stonehearth:object:transient', { debug_text = 'detached effect anchor' })
         radiant.terrain.place_entity_at_exact_location(proxy, location)
         local effect = radiant.effects.run_effect(proxy, DEPART_EFFECT)
         effect:set_finished_cb(function()
            radiant.entities.destroy_entity(proxy)
         end)
      end
      n.removed = n.removed + 1
      if n.removed == 1 or n.removed % 20 == 0 then
         log(string.format('raider_give_up: a departing raider still here after %s was removed (%s at %s; %d times)',
               give_up_after, tostring(e), tostring(location), n.removed))
      end
      radiant.entities.destroy_entity(e)
   end
   local function arm(self)
      if rawget(self, '_stonehearth_expanded_give_up_timer') then
         return
      end
      local now = stonehearth.calendar:get_elapsed_time()
      local at = self._sv.stonehearth_expanded_give_up_at
      if not at and self._sv.shperf_give_up_at then   -- old-name-ok: a raider saved by beta 1 keeps its deadline
         at = self._sv.shperf_give_up_at              -- old-name-ok
         self._sv.shperf_give_up_at = nil             -- old-name-ok
         self._sv.stonehearth_expanded_give_up_at = at
         self.__saved_variables:mark_changed()
      end
      if not at then
         at = now + give_up_s
         self._sv.stonehearth_expanded_give_up_at = at
         self.__saved_variables:mark_changed()
      end
      n.armed = n.armed + 1
      self._stonehearth_expanded_give_up_timer = stonehearth.calendar:set_timer('stonehearth_expanded raider give up', math.max(at - now, 1), function()
            self._stonehearth_expanded_give_up_timer = nil
            local okg, err = pcall(give_up_now, self)
            if not okg then log('raider_give_up: error (raider left as stock would): ' .. tostring(err)) end
         end)
   end
   local stock_create, stock_destroy_task = RTO._create_depart_task, RTO._destroy_task
   RTO._create_depart_task = function(self)
      stock_create(self)
      local oka2, err = pcall(arm, self)
      if not oka2 then log('raider_give_up: could not arm the give-up timer (stock behaviour): ' .. tostring(err)) end
   end
   RTO._destroy_task = function(self)
      local t = rawget(self, '_stonehearth_expanded_give_up_timer')
      if t then
         self._stonehearth_expanded_give_up_timer = nil
         t:destroy()
      end
      return stock_destroy_task(self)
   end
   log(string.format('raider_give_up: on (a departing raider still here after %s is removed with the depart effect)', give_up_after))
end

-- GUARD campaign_subtype_late (error path only) --------------------------------------------------------------------------
-- catalogue H4 (our words). Stock campaign_category_manager.lua builds its campaign name -> subtype map
-- (node_name_to_subtype_map, saved) only in create (16-30), from the game-master index of that moment; activate (12-14)
-- reloads the index but never the map. GameMaster:post_activate starts campaigns that were added to the index since
-- (game_master.lua:30-41: a mod or ACE update adds one). When such a campaign finishes, GameMaster:set_campaign_completed
-- (game_master.lua:158-168) gets nil from get_subtype: the completion is not recorded and remove_campaign(nil) raises
-- "table index is nil" (campaign_category_manager.lua:154), so the campaign stays registered as running. Now, on that
-- path only, a name the save's map does not know is looked up in the current game-master index (what create would have
-- stored had the campaign existed then); the campaign is then marked complete and removed under that subtype, with one
-- log line. If the index does not know it either, the completion is skipped (logged) instead of the error. Nothing else
-- changes: get_subtype and the saved map stay stock, and a campaign the map knows takes stock's path. ACE does not replace
-- these functions. Since 2026-12-12 (D.0) the arcs of such a campaign are recorded too: set_arc_completed (113-129) looks
-- a name the map does not know up in the index the same way (stock records nothing for it). With the other mod installed: the other mod's
-- fixes the same bug by adding the missing names to the saved map in activate (12-14); ours holds activate with a
-- stock copy defined here, so the twin's own check of activate refuses it at its install ("PATCH v950_fix SKIPPED"), or,
-- if the other mod installed first, ours takes activate back from the twin. Nothing is written to the save at load.
local GM_FILE = 'stonehearth/services/server/game_master/controllers/game_master.lua'
local CAMPAIGN_FILE = 'stonehearth/services/server/game_master/controllers/util/campaign_category_manager.lua'

local function fix_campaign_subtype_late()
   if not config('campaign_subtype_late', true) then
      return 'off (mods.stonehearth_expanded_bugfix.campaign_subtype_late = false)'
   end
   local okg, GM = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.game_master')
   local okc, CCM = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.util.campaign_category_manager')
   if not okg or type(GM) ~= 'table' or not okc or type(CCM) ~= 'table' then
      return 'GameMaster / CampaignCategoryManager not found'
   end
   if not same_span(GM.set_campaign_completed, GM_FILE, 158, 168) or not same_span(CCM.get_subtype, CAMPAIGN_FILE, 68, 70)
         or not same_span(CCM.get_gm_index, CAMPAIGN_FILE, 51, 53) or not same_span(CCM.set_arc_completed, CAMPAIGN_FILE, 113, 129) then
      return 'the campaign functions are not the stock ones (' .. GM_FILE .. ':158-168, ' .. CAMPAIGN_FILE .. ':51-53, 68-70, 113-129)'
   end
   local other_mod = PAIRS.installed()
   local v950 = other_mod and PAIRS.holds(CCM.activate, 'v950_campaignmap.lua')
   if other_mod and not v950 and not same_span(CCM.activate, CAMPAIGN_FILE, 12, 14) then
      return 'CampaignCategoryManager:activate is held by ' .. PAIRS.where(CCM.activate) .. ', neither stock nor the other mod\'s fix: ours stays out'
   end
   local n = { resolved = 0, unknown = 0, arcs = 0 }
   stonehearth_expanded_bugfix._campaign_subtype_late = n                               -- (offline test)
   local function from_index(campaign_mgr, campaign_node_name)
      local index = campaign_mgr:get_gm_index()
      local campaigns = type(index) == 'table' and index.campaigns or nil
      if type(campaigns) == 'table' then
         for st, nodes_data in pairs(campaigns) do
            if type(nodes_data) == 'table' and nodes_data[campaign_node_name] ~= nil then
               return st
            end
         end
      end
      return nil
   end
   -- stock set_campaign_completed (game_master.lua:158-168), with the subtype looked up in the index when the save's map
   -- has none
   GM.set_campaign_completed = function(self, campaign_node_name, campaign)
      local campaign_mgr = self._sv._campaign_mgr
      if not campaign_mgr:has_running_campaigns() then
         self._log:error('No campaigns of type %s are running. Ignore set campaign complete request', tostring(subtype))
         return
      end
      local subtype = campaign_mgr:get_subtype(campaign_node_name)
      if subtype == nil then
         subtype = from_index(campaign_mgr, campaign_node_name)       -- [stonehearth_expanded] stock goes on with nil and raises
         if subtype == nil then
            n.unknown = n.unknown + 1
            log(string.format('campaign_subtype_late: campaign %s finished but no game-master index lists it; completion skipped instead of a script error',
                  tostring(campaign_node_name)))
            return
         end
         n.resolved = n.resolved + 1
         log(string.format('campaign_subtype_late: campaign %s (added after this save was made) finished; completed as subtype %s (%d times)',
               tostring(campaign_node_name), tostring(subtype), n.resolved))
      end
      campaign_mgr:set_campaign_completed(subtype)

      self:remove_campaign(subtype, campaign)
   end
   -- stock set_arc_completed (campaign_category_manager.lua:113-129) for a name the save's map does not know: the subtype
   -- from the index, then stock's lines (stock: nothing recorded)
   local stock_arc = CCM.set_arc_completed
   CCM.set_arc_completed = function(self, campaign_node_name, arc_type)
      if self:get_subtype(campaign_node_name) == nil then
         local subtype = from_index(self, campaign_node_name)
         if subtype ~= nil then
            n.arcs = n.arcs + 1
            if n.arcs == 1 or n.arcs % 20 == 0 then
               log(string.format('campaign_subtype_late: arc %s of campaign %s (added after this save was made) recorded under subtype %s (%d times)',
                     tostring(arc_type), tostring(campaign_node_name), tostring(subtype), n.arcs))
            end
            local completion_data = self._sv.campaign_completion[subtype]
            if completion_data then
               completion_data.arcs[arc_type] = true
            else
               self._sv.campaign_completion[subtype] = {
                  completed = false,
                  arcs = {
                     [arc_type] = true
                  }
               }
               self.__saved_variables:mark_changed()
            end
            return
         end
      end
      return stock_arc(self, campaign_node_name, arc_type)
   end
   if other_mod then
      -- stock activate (campaign_category_manager.lua:12-14), defined here (see above)
      CCM.activate = function(self)
         self._index = radiant.resources.load_json('stonehearth:data:gm_index')
      end
      log('campaign_subtype_late: ' .. (v950 and 'took CampaignCategoryManager:activate from the other mod\'s fix (v950_campaignmap.lua): ours fixes this bug'
            or 'holds CampaignCategoryManager:activate with a stock copy, so the other mod\'s fix steps aside at its install: ours fixes this bug'))
   end
end

-- GUARD feed_data_missing (error path only) ------------------------------------------------------------------------------
-- catalogue G3 (our words). Stock eat_feed_adjacent_action.lua EatFeedAdjacent:run (11-21) reads the
-- food's stonehearth:animal_feed entity data and indexes it (effect_loops, :19) without a check. Food that has no such
-- data raises "attempt to index field '_animal_feed_data'" on every try: under ACE the graze search matches pasture grass
-- by uri prefix, which also takes the grass's seed item (no feed data). The error unwinds the eat action. Now run aborts
-- the action the stock way (ai:abort) before touching the food when there is no feed data, with one log line per food
-- uri: no script error, and stop (ACE's wrapper and stock's) does nothing, as after the error (it only acts when the feed
-- data was read). As stock's run would (:14 always assigns it, nil for such food), run first clears the instance's
-- _animal_feed_data, so a value left over from an earlier run of the same instance cannot make stop eat this food. Food
-- with feed data runs stock's code unchanged. Which food the animal picks is not changed here (ACE's graze filter:
-- our notes, G3 batch 2).
local FEED_FILE = 'stonehearth/ai/actions/pasture_animal/eat_feed_adjacent_action.lua'

local function fix_feed_data_missing()
   if not config('feed_data_missing', true) then
      return 'off (mods.stonehearth_expanded_bugfix.feed_data_missing = false)'
   end
   local ok, EFA = pcall(radiant.mods.require, 'stonehearth.ai.actions.pasture_animal.eat_feed_adjacent_action')
   if not ok or type(EFA) ~= 'table' then
      return 'EatFeedAdjacent not found'
   end
   local twin_why = PAIRS.pair('feed_data_missing', EFA.run)
   if twin_why then
      return twin_why
   end
   if not same_span(EFA.run, FEED_FILE, 11, 21) then
      return 'EatFeedAdjacent is not the stock one (' .. FEED_FILE .. ':11-21)'
   end
   local stock_run = EFA.run
   local seen, aborted = {}, 0
   EFA.run = function(self, ai, entity, args)
      local food = args and args.food
      if food ~= nil and radiant.entities.get_entity_data(food, 'stonehearth:animal_feed') == nil then
         aborted = aborted + 1
         stonehearth_expanded_bugfix._feed_data_missing = aborted                       -- (offline test)
         local okuri, uri = pcall(function() return food:get_uri() end)
         uri = okuri and tostring(uri) or '?'
         if not seen[uri] then
            seen[uri] = true
            log(string.format('feed_data_missing: %s tried to eat %s, which has no animal feed data; the eat action is aborted instead of a script error (logged once per food)',
                  tostring(entity), uri))
         end
         self._animal_feed_data = nil                     -- what stock's :14 leaves for such food, before it raises
         ai:abort('stonehearth_expanded_bugfix: food has no stonehearth:animal_feed data')
         return
      end
      return stock_run(self, ai, entity, args)
   end
end

-- GUARD ladder_worker_unplaced (error path only) -------------------------------------------------------------------------
-- catalogue F8 (our words). Stock BuildLadderAdjacent:run (build_ladder_adjacent_action.lua:29-76) and
-- TeardownLadderAdjacent:run (teardown_ladder_adjacent_action.lua:29-72) take the worker's world grid location and call
-- location:is_adjacent_to(...) on it (:48 / :41) without a check; a worker that is not in the world at that moment (picked
-- up, carried, just removed) raised "attempt to index local 'location'" and the error unwound the AI. Now, with no world
-- location, run aborts the action the stock way (ai:abort, as stock does a few lines later for a worker that is not next
-- to the ladder) before anything else; nothing before :48 / :41 yields or changes the world, so this is the same outcome
-- without the script error. A worker in the world runs stock's code unchanged. ACE lists a mixin for the build action
-- but ships no such file in 0.9.6.21b (its log says the monkey patch is INVALID), so the stock functions are the live
-- ones. Each of the two actions is checked and guarded on its own: if one stock function changes, the other is still
-- guarded (the result names both).
local LADDER_BUILD_FILE = 'stonehearth/ai/actions/build_ladder_adjacent_action.lua'
local LADDER_TEARDOWN_FILE = 'stonehearth/ai/actions/teardown_ladder_adjacent_action.lua'

local function fix_ladder_worker_unplaced()
   if not config('ladder_worker_unplaced', true) then
      return 'off (mods.stonehearth_expanded_bugfix.ladder_worker_unplaced = false)'
   end
   local n = 0
   local function guard(stock_run, what)
      return function(self, ai, entity, args)
         if radiant.entities.get_world_grid_location(entity) == nil then
            n = n + 1
            stonehearth_expanded_bugfix._ladder_worker_unplaced = n                      -- (offline test)
            if n == 1 or n % 100 == 0 then
               log(string.format('ladder_worker_unplaced: %s started to %s a ladder while not in the world; aborted instead of a script error (%d times)',
                     tostring(entity), what, n))
            end
            ai:abort('stonehearth_expanded_bugfix: ladder worker is not in the world')
            return
         end
         return stock_run(self, ai, entity, args)
      end
   end
   -- each action on its own: load, span check, guard
   local function install(file, first, last, what)
      local ok, A = pcall(radiant.mods.load_script, file)
      if not ok or type(A) ~= 'table' then
         return what .. ': not found'
      end
      -- The other mod's fix guards the build action only (the other mod went first: the other mod's holds it); the tear-down has no fix in the other mod
      local twin_why = what == 'build' and PAIRS.pair('ladder_worker_unplaced', A.run)
      if twin_why then
         return what .. ': ' .. twin_why
      end
      if not same_span(A.run, file, first, last) then
         return string.format('%s: not the stock one (%s:%d-%d)', what, file, first, last)
      end
      local stock = A.run
      A.run = guard(stock, what)
      -- guard -> the stock run it calls (stonehearth_expanded_ace miner_near_ladder checks that stock's run is in force)
      stonehearth_expanded_bugfix._ladder_guarded = stonehearth_expanded_bugfix._ladder_guarded or {}
      stonehearth_expanded_bugfix._ladder_guarded[A.run] = stock
      return nil
   end
   local e1 = install(LADDER_BUILD_FILE, 29, 76, 'build')
   local e2 = install(LADDER_TEARDOWN_FILE, 29, 72, 'tear down')
   if e1 and e2 then
      return 'neither ladder action guarded (' .. e1 .. '; ' .. e2 .. ')'
   elseif e1 or e2 then
      log('ladder_worker_unplaced: only part applied (' .. (e1 or e2) .. ')')
   end
end

-- GUARD ingredient_no_conversation (error path only; stock games) ---------------------------------------------------------
-- catalogue E16 (our words). Stock collect_ingredient.lua CollectIngredient:_stop_searching (49-63), the
-- handler of the crafter's "stop looking for ingredients" timeout, reads self._entity:get_component(
-- 'stonehearth:conversation'):get_target() without a check (:54); a crafter without a conversation component raised in that
-- async handler, so the stuck order was never reset. Now such a crafter counts as not talking (no conversation target),
-- which is what the check is for: stock's handler copied with that one check; with the component, stock's own handler
-- runs. ACE overrides this file with its own copy (fixed by stonehearth_expanded_ace PATCH 33 ingredient_no_conversation);
-- there the loaded function is ACE's, the stock span check fails and this guard stands down by itself.
local COLLECT_FILE = 'stonehearth/ai/actions/collect_ingredient.lua'

local function fix_ingredient_no_conversation()
   if not config('ingredient_no_conversation', true) then
      return 'off (mods.stonehearth_expanded_bugfix.ingredient_no_conversation = false)'
   end
   local CI
   local ok, obj = pcall(radiant.mods.load_script, COLLECT_FILE)
   if ok and type(obj) == 'table' then
      CI = type(obj._base_action) == 'table' and obj._base_action or obj
   end
   if type(CI) ~= 'table' then
      return 'CollectIngredient not found'
   end
   if not same_span(CI._stop_searching, COLLECT_FILE, 49, 63) then
      return 'CollectIngredient is not the stock one (' .. COLLECT_FILE .. ':49-63; ACE games: stonehearth_expanded_ace ingredient_no_conversation)'
   end
   local stock_stop = CI._stop_searching
   local n = 0
   CI._stop_searching = function(self, ingredient)
      if self._entity:get_component('stonehearth:conversation') ~= nil then
         return stock_stop(self, ingredient)                    -- stock's code, unchanged
      end
      n = n + 1
      stonehearth_expanded_bugfix._ingredient_no_conversation = n                        -- (offline test)
      if n == 1 or n % 100 == 0 then
         log(string.format('ingredient_no_conversation: crafter %s has no conversation component; counted as not talking (%d times)',
               tostring(self._entity), n))
      end
      -- stock's _stop_searching (49-63) with no conversation target; its file-local root_entity is
      -- radiant.entities.get_root_entity(), taken here when the handler runs
      local parent = radiant.entities.get_parent(self._entity)
      if parent == radiant.entities.get_root_entity() then
         radiant.events.trigger_async(self._entity, 'stonehearth:entity:stopped_looking_for_ingredients', {ingredient = ingredient})
         radiant.events.trigger_async(self._entity, 'stonehearth:stop_missing_ingredient_timer', {ingredient = ingredient})
         self._ai:clear_think_output()
      end
   end
end

-- GUARD ingredient_search_busy (on by default, GAMEPLAY: crafting; GitHub issue #19, 1.1.1) -------------------------------------
-- Stock crafter_component.lua: collect_ingredient's start_thinking sends started_looking_for_ingredients, and
-- _on_started_looking_for_ingredients (174-183) starts ONE interval timer (constants SEARCH_FOR_INGREDIENTS_TIMEOUT, 45m+5m)
-- that every later stop and start of thinking keeps; each firing, _abort_looking_for_ingredient (185-190) sends
-- abort_looking_for_ingredients, and collect_ingredient's _stop_searching (stock :49-63; ACE's copy the same) gives up when
-- the crafter stands on the ground and is not talking: the order is marked stuck and reset, and the player sees "can't
-- reach <ingredient>". The timer is meant for "if we can't reach an ingredient" (its comment, :34), and _stop_searching
-- already keeps trying while the crafter sits in a bed or chair or talks. But the clock also ran while the crafter did
-- other work. In game (2026-12-14, runs\_issue111\20261214_005209, 9 crafters each given a workbench order) every
-- give-up came while the crafter walked a restock errand or fed a pasture trough, never while it searched; a blacksmith
-- gave up on wood twice in 100 game minutes, and each give-up costs the order a reconsider wait (30m+5m, ACE: up to
-- 2h+10m) before the same thing can happen again. That loop is issue #19: "will do anything except actually craft".
-- Now a firing while the crafter runs a task (its AI run stack holds a frame below the top one and no idle or free time
-- activity: stonehearth:idle, :idle:bored, :idle:breathe, :free_time) is skipped and counted; the same interval asks again
-- 45-50 game minutes later. A crafter with nothing else to do that still finds no path to an ingredient idles, and
-- gives up at the next firing as stock. A crafter that runs its own ingredient pickup (stonehearth:collect_ingredient)
-- passes on as well:
-- collect_ingredient stopped thinking when it started running, so stock's handler is not listening and nothing gives up
-- (seen in game: a shepherd's clock fired while it carried the wood it had come for). One search skips at most
-- MAX_BUSY_SKIPS (2) firings: in a busy town a crafter is rarely idle when its clock fires (the same run: 0.8 of 34
-- citizens idle on average), so without a cap an ingredient that really cannot be reached would never be given up and
-- would hold that crafter's queue. The third busy firing of one clock (about 2.5 game hours in) goes to stock as before;
-- a new clock (the next ingredient, or the order restarted) counts from 0. (The "on" run without the cap,
-- runs\_issue111\20261214_012804: a cook's search for poyo meat was skipped 7 times over 6 game hours.) Free time
-- (stonehearth:free_time) passes on like idling: its dispatcher's priority (0.05-0.1) is below work's (0.1-0.2), so a
-- crafter whose crafting chain had found its ingredient would have left free time for it (in the base-game run a cook
-- gave up on poyo meat while admiring a fire: a real failed search). ACE changes neither function (its
-- collect_ingredient copy listens to the same event), so this works under ACE too.
-- mods.stonehearth_expanded_bugfix.ingredient_search_busy = false: stock.
do   -- (a block: the file's main chunk is at Lua 5.1's 200 locals)
local CRAFTER_FILE = 'stonehearth/components/crafter/crafter_component.lua'
local PASS_ON = { ['stonehearth:idle'] = true, ['stonehearth:idle:bored'] = true, ['stonehearth:idle:breathe'] = true,
                  ['stonehearth:collect_ingredient'] = true,
                  ['stonehearth:free_time'] = true }
local MAX_BUSY_SKIPS = 2                               -- busy firings skipped in one search; the next goes to stock

-- true + what it runs: the crafter runs another task; false: it idles, has free time, runs nothing or picks up its
-- ingredient (stock decides); nil: no AI run stack to read
local function crafter_runs_task(entity)
   local ai = entity:get_component('stonehearth:ai')
   local stack = ai and rawget(ai, '_run_stack')
   if not stack then
      return nil
   end
   local size = stack:get_size()
   if size <= 1 then
      return false                                    -- the top frame alone: thinking, nothing running
   end
   local chain = {}
   for i = 0, size - 1 do
      local activity = stack:get(i):get_activity()
      if PASS_ON[activity] then
         return false
      end
      if i > 0 and i <= 4 then
         chain[#chain + 1] = (tostring(activity):gsub('^stonehearth:', ''))
      end
   end
   return true, table.concat(chain, '>')
end
stonehearth_expanded_bugfix._crafter_runs_task = crafter_runs_task                    -- (offline test)

stonehearth_expanded_bugfix._fix_ingredient_search_busy = function()
   if not config('ingredient_search_busy', true) then
      return 'off (mods.stonehearth_expanded_bugfix.ingredient_search_busy = false)'
   end
   local ok, CC = pcall(radiant.mods.require, 'stonehearth.components.crafter.crafter_component')
   if not ok or type(CC) ~= 'table' then
      return 'CrafterComponent not found'
   end
   if not same_span(CC._abort_looking_for_ingredient, CRAFTER_FILE, 185, 190) then
      return 'CrafterComponent._abort_looking_for_ingredient is not the stock one (' .. CRAFTER_FILE .. ':185-190)'
   end
   local stock_abort = CC._abort_looking_for_ingredient
   local n = { skipped = 0, capped = 0, passed = 0, unknown = 0 }
   local searches = setmetatable({}, { __mode = 'k' })   -- crafter component -> { clock = its interval, skips = n }
   stonehearth_expanded_bugfix._ingredient_search_busy = n                            -- (offline test, game probe)
   local report = every_minute('ingredient_search_busy', function()
      return string.format('%d ingredient search timeouts skipped while the crafter ran another task (stock: gave up, the order '
            .. 'marked stuck, "can\'t reach"); %d passed on after %d skips in one search; %d passed on (idle, or picking up its '
            .. 'ingredient); %d passed on, no AI to read', n.skipped, n.capped, MAX_BUSY_SKIPS, n.passed, n.unknown)
   end)
   CC._abort_looking_for_ingredient = function(self, ingredient, ...)
      local entity = self._entity
      local okr, busy, chain = pcall(crafter_runs_task, entity)
      local search = nil
      if okr and busy == true then
         local clock = rawget(self, '_missing_ingredient_timer')
         search = searches[self]
         -- rawequal: the clock is a C++ object, and its == raises "No such operator defined" when the two differ (a
         -- crafter's next search compared with its last one)
         if not search or not rawequal(search.clock, clock) then
            search = { clock = clock, skips = 0 }
            searches[self] = search
         end
      end
      if search and search.skips < MAX_BUSY_SKIPS then
         search.skips = search.skips + 1
         n.skipped = n.skipped + 1
         if n.skipped <= 5 or n.skipped % 100 == 0 then
            local ing = type(ingredient) == 'table' and (ingredient.uri or ingredient.material) or ingredient
            log(string.format('ingredient_search_busy: %s still looks for %s but runs %s: the search goes on (%d of %d in this '
                  .. 'search, %d skipped)', tostring(entity), tostring(ing), tostring(chain), search.skips, MAX_BUSY_SKIPS, n.skipped))
         end
         report()
         return
      end
      if search then
         n.capped = n.capped + 1                      -- busy again, but this search has had its skips: stock decides
         if n.capped <= 5 or n.capped % 100 == 0 then
            local ing = type(ingredient) == 'table' and (ingredient.uri or ingredient.material) or ingredient
            log(string.format('ingredient_search_busy: %s still looks for %s and runs %s, but this search had its %d skips: '
                  .. 'stock decides (%d capped)', tostring(entity), tostring(ing), tostring(chain), MAX_BUSY_SKIPS, n.capped))
         end
      elseif okr and busy == false then
         n.passed = n.passed + 1
      else
         n.unknown = n.unknown + 1
      end
      report()
      return stock_abort(self, ingredient, ...)
   end
   log('ingredient_search_busy: on (a crafter that runs another task when its ingredient search times out keeps its order)')
end
end   -- do (ingredient_search_busy)

-- GAMEPLAY OPTION crafter_ladders (ON by default; Settings > Gameplay "Ladders to unreachable ingredients"; GitHub #19,
-- 1.1.1, user 2026-12-14) ----------------------------------------------------------------------------------------------
-- Stock counts every item in public storage plus every item loose on the ground as a usable ingredient
-- (services/server/inventory/useable_item_tracker.lua: its header and _is_item_on_ground), reachable or not, and hands a
-- crafter an order once that count is enough (craft_order_list.lua:147; ACE's get_next_order as well). Stone left at the
-- bottom of a dug-out pit counts too: the crafter takes the order, finds no path, its clock gives up ("can't reach";
-- crafter_component.lua:185-190 sends stonehearth:entity:abort_looking_for_ingredients), the order waits and comes back,
-- over and over (the #19 reporter's save: all 94 stone of the town 40 blocks below it, no path down).
-- Now, when a crafter really gives up on an ingredient (that event; ingredient_search_busy's skipped firings send none),
-- and its items in storage or reachable on the ground fall short of the recipe while unreachable ones on the ground
-- would make up the count, ONE ladder is requested from the stock ladder manager (stonehearth.build:request_ladder_to)
-- at the nearest spot from one of those items where a ladder joins that item's ground to ground the crafter reaches: a
-- wall (a pit: the ladder climbs to one below the rim) or a drop at an edge (as stock's pick-up ladder,
-- entity_forms_component.lua:467). The spot search is the egg-hunt ladders' (stonehearth_expanded_ace PATCH 200), here
-- asking whether the crafter reaches a cell, with ladders of up to 64 rungs.
-- Built by the crafter (user 2026-12-14: "made by the crafter that needs them"): the request has a category of its own,
-- and only a task group of ours builds that category. It is a 'stonehearth:crafting' group (the dispatcher the crafter's
-- own orchestrated crafting group uses, orchestrated_crafting_task_group.lua) whose workers are the crafters that gave
-- up there. Once the ladder stands its category becomes stock's 'common', so a later "Remove ladder" is done by any
-- hauler, as for every player ladder (common_tasks_task_group.lua).
-- The ladder STAYS (user 2026-12-14: it does not delete itself): we never release the request. It carries the stock
-- "Remove ladder" command (user_removable). A spot whose ladder the player removed is not asked for again (kept in the
-- build service's saved variables).
-- Limits: at most MAX_BUILDING ladders being built at once per player; none for an item in water, on an unfinished
-- building or scaffolding, or with no spot within SEARCH_RADIUS blocks; a give-up that gets no ladder is looked at again
-- for that crafter and ingredient after RETRY game seconds.
-- Saves: the request is the stock ladder manager's own (a ladder_builder destructor, saved with it), tagged in its _sv
-- with our record (the crafters, the walked box); a load adopts the tagged ones (a ladder still being built gets its
-- crafters back; if none is left, it becomes 'common').
-- The switch (Settings > Gameplay > "Stonehearth Expanded"): mods.stonehearth_expanded_bugfix.crafter_ladders, read at
-- every give-up and check; unset: defaults.json (ON). Off: no new ladders; a ladder being built becomes 'common' (any
-- hauler finishes it); standing ladders stay.
do   -- (a block: the file's main chunk is at Lua 5.1's 200 locals)
local CL = {
   CRAFTER_FILE = 'stonehearth/components/crafter/crafter_component.lua',
   EVENT = 'stonehearth:entity:abort_looking_for_ingredients',
   CATEGORY = 'stonehearth_expanded:crafter_ladder',
   TAG = '_stonehearth_expanded_crafter_ladder',      -- key in the request's _sv (a leading _: not sent to the client)
   REFUSED = '_stonehearth_expanded_crafter_ladder_refused',   -- key in the build service's _sv: { [climb_to key] = true }
   REASON = 'stonehearth_expanded_bugfix crafter_ladders',
   DEFAULTS = 'stonehearth/stonehearth_expanded/defaults.json',
   CHECK_EVERY = '5m',      -- game time between two checks of the ladders being built
   RETRY = 7200,            -- game seconds before a give-up that got no ladder is looked at again (crafter + ingredient)
   MAX_BUILDING = 2,        -- routes (one or two ladders) being built at once per player
   MAX_RUNGS = 64,
   SEARCH_CELLS = 400,      -- cells of the item's ground walked at most (from a first ladder's top: twice that)
   SEARCH_RADIUS = 20,      -- blocks from the item, across (from a first ladder's top: twice that)
   SEARCH_DY = 12,          -- blocks up or down
   SEARCH_QUERIES = 20000,  -- terrain questions per route search at most
   CANDIDATES = 3,          -- unreachable places tried per give-up (the next ones at the next give-up)
   AREA = 24,               -- blocks across one place (with its height)
   HOPS = 2,                -- ladders one route may need (the second one from ground the first one reaches)
   HOP_TRIES = 4,           -- first ladders a second one is looked for from (the cheapest)
   -- crafter_stuck_status: the status texts (stonehearth/locales/en.json, ours: ai.actions.status_text.stonehearth_expanded_*)
   IDLE_KEY = 'stonehearth:ai.actions.status_text.idle',
   STUCK_KEY = 'stonehearth:ai.actions.status_text.stonehearth_expanded_stuck',
   STUCK_LADDER_KEY = 'stonehearth:ai.actions.status_text.stonehearth_expanded_stuck_ladder',
   STUCK_FOR = 6 * 3600,    -- game seconds a "can't reach" give-up shows (a stuck crafter gives up again every ~3 hours)
   CRAFTED = 'stonehearth:crafter:craft_item',   -- produce_crafted_items.lua:140 (ACE: crafting_lib.lua:145)
   -- crafter_auto_retry
   RETRY_EVERY = '10m',     -- game time between two looks at the stuck crafters' ingredients
   IDLE_AFTER = 3600,       -- game seconds: an idle give-up's order is ours to retry only once the game's own retry
                            -- (stock 30-35 game minutes) has had its turn and the order is still marked stuck
   RETRY_REASON = 'stonehearth_expanded_bugfix crafter_auto_retry',
   ORDERS_CHANGED = 'stonehearth:order_list_changed',   -- what stock's / ACE's own retry timer sends (craft_order_list.lua:169)
   STOPPED = 'stonehearth:entity:stopped_looking_for_ingredients',   -- the real give-up: collect_ingredient.lua:57 sends it,
                                                        -- collect_ingredients_orchestrator.lua:18/95 marks the order stuck
}
stonehearth_expanded_bugfix._crafter_ladders = CL                                    -- (offline test)
-- recs: ladders of ours being built, by climb_to key: { key, route, player, handle, builder, climb_to, box, workers =
-- { [id] = entity } } (route: the key of the route's last ladder; the ladders of a two-ladder route share it); done:
-- standing ones, by key: { key, player, box }; wait: [crafter id .. '|' .. ingredient] = game time
-- bad: ground the path search found no way to ([cell key] = game time it expires); verify: path searches running, by
-- crafter id .. '|' .. ingredient
-- stuck: crafters stuck on an ingredient they cannot reach, by crafter id: { at, ing, name, listener } (crafter_stuck_status)
local S = { recs = {}, done = {}, wait = {}, groups = {}, bad = {}, verify = {}, rot = {}, stuck = {},
            n = { gave_up = 0, enough = 0, short = 0, asked = 0, joined = 0, no_spot = 0, capped = 0, refused = 0,
                  stands = 0, finished = 0, removed = 0, gone = 0, adopted = 0, two = 0, no_way = 0,
                  stuck = 0, shown = 0, unstuck = 0, retried = 0, errand = 0, errand_retried = 0,
                  idled = 0, idle_retried = 0, game_retried = 0 } }
CL.state = S
local Point3, Cube3, DIRS, build_util                  -- set when the fix applies

local function valid(e)
   return e ~= nil and e:is_valid()
end
local function now()
   local ok, t = pcall(stonehearth.calendar.get_elapsed_time, stonehearth.calendar)
   return ok and type(t) == 'number' and t or 0
end
local function key(p)
   return p.x .. ',' .. p.y .. ',' .. p.z
end
local function name_of(e)
   local ok, n = pcall(radiant.entities.get_custom_name, e)
   return (ok and n and n ~= '' and n or tostring(e))
end
local function cl_default()      -- the package default (defaults.json crafter_ladders; ON); unreadable: off (stock)
   local load = radiant.resources and radiant.resources.load_json
   local ok, d = false, nil
   if type(load) == 'function' then ok, d = pcall(load, CL.DEFAULTS, true, false) end
   if ok and type(d) == 'table' and type(d.crafter_ladders) == 'boolean' then
      return d.crafter_ladders
   end
   return false
end
local DEFAULT
local function switched_on()
   return config('crafter_ladders', DEFAULT) == true
end

-- the crafter reaches target (an entity or a point): stock's own question (ai/actions/check_if_reachable.lua:13); a call
-- that throws counts as reached (no ladder on an error)
local function reaches(crafter, target)
   local ok, r = pcall(_radiant.sim.topology.are_connected, crafter, target)
   return not ok or r == true
end

local function on_ground(item)   -- stock's test (useable_item_tracker.lua _is_item_on_ground)
   local ok, r = pcall(function()
      local parent = item:add_component('mob'):get_parent()
      return parent ~= nil and parent:get_id() == radiant._root_entity_id
   end)
   return ok and r == true
end

local function matching_uris(ing)   -- the uris stock's order counts for this ingredient (craft_order.lua:197-235)
   if ing.uri then
      local ok, data = pcall(radiant.entities.get_component_data, ing.uri, 'stonehearth:entity_forms')
      return { [ok and data and data.iconic_form or ing.uri] = true }
   end
   local ok, cache = pcall(function()
      local mid = stonehearth.catalog:get_material_object(ing.material):get_id()
      return stonehearth.catalog:get_materials_to_matching_uris()[mid]
   end)
   return ok and cache or {}
end

-- the ingredient's items for this crafter: have = in storage or reachable on the ground (stacks for a min_stacks
-- ingredient), far = { item } loose on the ground that it cannot reach; stops counting once have is enough
local function survey(player, crafter, ing)
   local need = ing.min_stacks or ing.count or 1
   local have, far, far_n = 0, {}, 0
   local ok, data = pcall(function()
      return stonehearth.inventory:get_inventory(player):get_item_tracker('stonehearth:usable_item_tracker'):get_tracking_data()
   end)
   if not ok or not data then
      return need, have, far, far_n
   end
   for uri in pairs(matching_uris(ing)) do
      local okc, entry = pcall(function() return data:contains(uri) and data:get(uri) end)
      for _, item in pairs(okc and entry and entry.items or {}) do
         if valid(item) then
            local w = 1
            if ing.min_stacks then
               local sc = item:get_component('stonehearth:stacks')
               w = sc and sc:get_stacks() or 0
            end
            if on_ground(item) and not reaches(crafter, item) then
               far[#far + 1] = item
               far_n = far_n + w
            else
               have = have + w
               if have >= need then
                  return need, have, far, far_n
               end
            end
         end
      end
   end
   return need, have, far, far_n
end

local function on_building_site(loc)   -- (egg_hunt_ladders' test) in or on scaffolding, a fabricator or an unfinished building
   for _, p in ipairs({ loc, loc - Point3.unit_y }) do
      local ok, ents = pcall(radiant.terrain.get_entities_at_point, p)
      if ok and type(ents) == 'table' then
         for _, e in pairs(ents) do
            if valid(e) then
               local uri = e:get_uri()
               if uri == 'stonehearth:build2:entities:scaffolding' or uri == 'stonehearth:build:prototypes:scaffolding'
                     or e:get_component('stonehearth:fabricator') then
                  return true
               end
               local st = e:get_component('stonehearth:build2:structure')
               local b = st and st:get_owning_building()
               local bc = b and valid(b) and b:get_component('stonehearth:build2:building')
               if bc and not bc:completed() then
                  return true
               end
               local cp = e:get_component('stonehearth:construction_progress')
               if cp and not cp:get_finished() then
                  return true
               end
            end
         end
      end
   end
   return false
end

local function wet(p)   -- water in the two cells from p up
   local ok, ents = pcall(radiant.terrain.get_entities_in_cube, Cube3(p, p + Point3(1, 2, 1)), function(e)
         return e:get_component('stonehearth:water') ~= nil
      end)
   return ok and type(ents) == 'table' and next(ents) ~= nil
end

-- Spots whose ladder would end where the path search found no way (bad): { [cell key] = game time it expires }
local function is_bad(k)
   local t = S.bad[k]
   if t and t > now() then
      return true
   end
   S.bad[k] = nil
   return false
end

-- The ladders that stand now (the stock ladder manager's, any category, a vertical pathing region of at least one
-- rung), by column "x,z": { { x, z, y0 = the foot, y1 = the cell above the top rung } }. A walker on a cell next to such
-- a ladder (or on its foot) climbs it and steps off onto any standable cell beside it, its foot or the cell above it.
local function standing_ladders()
   local cols = {}
   pcall(function()
      for _, b in pairs(stonehearth.build._sv.ladder_manager._sv.ladder_builders) do
         local l = type(b) == 'table' and type(b._sv) == 'table' and b._sv.ladder
         if l and l:is_valid() then
            local vpr = l:get_component('vertical_pathing_region')
            local h = vpr and vpr:get_region():get():get_area() or 0
            local lc = l:get_component('stonehearth:ladder')
            local base = radiant.entities.get_world_grid_location(l)
            -- (a ladder being taken down, its wanted height below its rungs, ladder_builder.lua:300-333, does not count)
            if h > 0 and base and lc and lc:get_desired_height() >= h then
               local c = base.x .. ',' .. base.z
               cols[c] = cols[c] or {}
               table.insert(cols[c], { x = base.x, z = base.z, y0 = base.y, y1 = base.y + h })
            end
         end
      end
   end)
   return cols
end

-- The route from the item to ground the crafter reaches: { spots = { spot, ... }, box, check = the far end of the last
-- ladder (the crafter's side), cost }, or nil and why ('reach': in reach from the ground below its own edge; 'none';
-- 'budget'). A spot: { climb_to, normal, base, rungs, kind }.
-- The walk: egg_hunt_ladders' walk over the item's ground (a standable cell on the same level, one up or one down),
-- plus every ladder already standing (climbed, stepped off at any rung). A ladder spot: a wall (the ladder climbs to
-- one below the next open cell up the wall) or a drop at an edge (the ladder stands below and climbs to one below the
-- edge). Its far end must be dry, standable ground. Ground the crafter reaches: one ladder (the nearest by walk steps
-- + rungs; the spots of the first three walk steps after the nearest one compete). Ground it does not reach, nor a spot
-- the path search refused: a first ladder up (or down) to it, then a walk from there for a second one (at most
-- CL.HOPS = 2 ladders; the CL.HOP_TRIES cheapest first ladders are tried). The far end of the last ladder is checked by the caller
-- (the topology's strict answer, else a path search).
local function find_route(crafter, item, loc)
   local up = Point3.unit_y
   local queries = 0
   local function standable(p)
      queries = queries + 1
      local ok, r = pcall(radiant.terrain.is_standable, p)
      return ok and r == true
   end
   local function blocked(p)
      queries = queries + 1
      local ok, r = pcall(radiant.terrain.is_blocked, p)
      return not ok or r ~= false
   end
   local function ladder_base(climb_to)   -- where the stock ladder manager would put the foot (ladder_manager.lua:25)
      queries = queries + 1
      local ok, b = pcall(build_util.get_ladder_base, climb_to)
      return ok and b or nil
   end
   local town = {}
   local seen = {}
   local function town_side(p)
      local k = key(p)
      if seen[k] then
         return false      -- ground the walk reached from the item is the item's (are_connected says yes to it as well
      end                  -- while a colouring is queued)
      if town[k] == nil then
         local ok, r = pcall(_radiant.sim.topology.are_connected, crafter, p)
         town[k] = not is_bad(k) and standable(p) and not wet(p) and ok and r == true
      end
      return town[k]
   end
   local function dry_ground(p)
      return standable(p) and not wet(p)
   end
   local okm, item_min = pcall(build_util.get_min_ladder_height, item)
   item_min = okm and type(item_min) == 'number' and item_min or 0
   local cols = standing_ladders()
   local box = { x0 = loc.x, x1 = loc.x, y0 = loc.y, y1 = loc.y, z0 = loc.z, z1 = loc.z }
   local best                                  -- { spots, cost, check }
   local hops = {}                             -- first ladders to ground the crafter does not reach: { spot, far, cost }

   -- one walk from the start cells; level 0: the item's own ground (its box), 1: after a first ladder (via)
   local function walk_from(starts, level, via, via_cost)   -- (each walk its own cells, out from its own start; level 1:
      local cells, o = 0, starts[1]                            -- twice the cells and the radius)
      local queue, head = {}, 1
      local used = {}
      local stop_at
      local function walk(q, d, oy)
         local k = key(q)
         if not seen[k] and cells < CL.SEARCH_CELLS * (level + 1) and math.abs(q.x - o.x) <= CL.SEARCH_RADIUS * (level + 1)
               and math.abs(q.z - o.z) <= CL.SEARCH_RADIUS * (level + 1) and math.abs(q.y - oy) <= CL.SEARCH_DY then
            seen[k] = true
            cells = cells + 1
            queue[#queue + 1] = { p = q, d = d, oy = oy }
         end
      end
      local function offer(spot, depth)
         local cost = via_cost + depth + spot.rungs
         if not best or cost < best.cost then
            local spots = {}
            if via then spots[1] = via end
            spots[#spots + 1] = spot
            best = { spots = spots, cost = cost, check = spot.far }
         end
         stop_at = stop_at or depth + 3
      end
      local function hop(spot, depth)   -- (only the item's own walk collects first ladders: CL.HOPS = 2)
         if level == 0 and #hops < 64 then
            hops[#hops + 1] = { spot = spot, far = spot.far, cost = depth + spot.rungs }
         end
      end
      for _, s in ipairs(starts) do
         walk(s, 0, s.y)
      end
      while head <= #queue and queries < CL.SEARCH_QUERIES do
         local cur = queue[head]
         head = head + 1
         if stop_at and cur.d > stop_at then
            break
         end
         local p = cur.p
         if level == 0 then
            box.x0, box.x1 = math.min(box.x0, p.x), math.max(box.x1, p.x)
            box.y0, box.y1 = math.min(box.y0, p.y), math.max(box.y1, p.y)
            box.z0, box.z1 = math.min(box.z0, p.z), math.max(box.z1, p.z)
         end
         for _, dir in ipairs(DIRS) do
            local side = p + dir
            if not blocked(side) then
               local climb_to = side - up
               local base = ladder_base(climb_to)
               local rungs = base and climb_to.y - base.y + 1 or 0
               if rungs >= 2 and rungs <= CL.MAX_RUNGS then
                  local spot = { climb_to = climb_to, normal = dir, base = base, rungs = rungs, kind = 'edge', far = base }
                  if town_side(base) then
                     if level == 0 and cur.d == 0 and rungs < item_min then
                        return 'reach'
                     end
                     offer(spot, cur.d)
                  elseif dry_ground(base) and not seen[key(base)] then
                     hop(spot, cur.d)
                  end
               end
               if standable(side) then
                  walk(side, cur.d + 1, cur.oy)
               elseif standable(side - up) then
                  walk(side - up, cur.d + 1, cur.oy)
               end
            elseif standable(side + up) then
               walk(side + up, cur.d + 1, cur.oy)
            else
               local top
               for dy = 2, CL.MAX_RUNGS do
                  local c = Point3(side.x, p.y + dy, side.z)
                  if not blocked(c) then
                     if standable(c) then
                        top = c
                     end
                     break
                  end
               end
               if top then
                  local climb_to = Point3(p.x, top.y - 1, p.z)
                  local base = ladder_base(climb_to)
                  if base and base.y == p.y then
                     local spot = { climb_to = climb_to, normal = Point3(-dir.x, 0, -dir.z), base = base, rungs = top.y - p.y,
                                    kind = 'wall', far = top }
                     if town_side(top) then
                        offer(spot, cur.d)
                     elseif not wet(top) and not seen[key(top)] then
                        hop(spot, cur.d)
                     end
                  end
               end
            end
         end
         -- a ladder standing on this cell or beside it: climbed, stepped off at any rung, its foot or the cell above it
         for _, d in ipairs({ Point3(0, 0, 0), DIRS[1], DIRS[2], DIRS[3], DIRS[4] }) do
            local c = p + d
            for _, lad in ipairs(cols[c.x .. ',' .. c.z] or {}) do
               if not used[lad] and p.y >= lad.y0 and p.y <= lad.y1 then
                  used[lad] = true
                  for y = lad.y0, lad.y1 do
                     for _, e in ipairs({ Point3(0, 0, 0), DIRS[1], DIRS[2], DIRS[3], DIRS[4] }) do
                        local q = Point3(lad.x + e.x, y, lad.z + e.z)
                        if (e.x ~= 0 or e.z ~= 0 or y == lad.y0 or y == lad.y1) and standable(q) then
                           walk(q, cur.d + math.abs(y - p.y), y)
                        end
                     end
                  end
               end
            end
         end
      end
      return nil
   end
   local r = walk_from({ loc }, 0, nil, 0)
   if r == 'reach' then
      return nil, 'reach'
   end
   if not best and #hops > 0 then
      table.sort(hops, function(a, b) return a.cost < b.cost end)
      for i = 1, math.min(#hops, CL.HOP_TRIES) do
         local h = hops[i]
         walk_from({ h.far }, 1, h.spot, h.cost)
      end
   end
   if not best then
      return nil, queries >= CL.SEARCH_QUERIES and 'budget' or 'none'
   end
   best.box = box
   return best
end
CL.find_route = function(...) return find_route(...) end                           -- (offline test)
CL.find_spot = function(...)                                                        -- (the first ladder; probes)
   local r, why = find_route(...)
   if not r then
      return nil, why
   end
   local s = r.spots[1]
   s.box = r.box
   return s
end

-- After the path search found no way to a far end: that cell and the ground joined to it by steps (at most
-- CL.SEARCH_CELLS cells, CL.SEARCH_RADIUS blocks out) are no ground the crafter reaches for CL.RETRY game seconds.
local function mark_bad(p)
   local until_t = now() + CL.RETRY
   local seen, queue, head = { [key(p)] = true }, { p }, 1
   while head <= #queue and #queue < CL.SEARCH_CELLS do
      local c = queue[head]
      head = head + 1
      S.bad[key(c)] = until_t
      for _, dir in ipairs(DIRS) do
         for _, dy in ipairs({ 0, 1, -1 }) do
            local q = c + dir + Point3(0, dy, 0)
            local k = key(q)
            if not seen[k] and math.abs(q.x - p.x) <= CL.SEARCH_RADIUS and math.abs(q.z - p.z) <= CL.SEARCH_RADIUS then
               local ok, st = pcall(radiant.terrain.is_standable, q)
               if ok and st == true then
                  seen[k] = true
                  queue[#queue + 1] = q
               end
            end
         end
      end
   end
   return #queue
end
CL.mark_bad = function(...) return mark_bad(...) end                               -- (offline test)

local function refused()   -- the build service's saved list of spots whose ladder the player removed
   local ok, sv = pcall(function() return stonehearth.build._sv end)
   if not ok or type(sv) ~= 'table' then
      return {}
   end
   if type(sv[CL.REFUSED]) ~= 'table' then
      sv[CL.REFUSED] = {}
   end
   return sv[CL.REFUSED]
end
local function refuse(k)
   refused()[k] = true
   pcall(function() stonehearth.build.__saved_variables:mark_changed() end)
end

-- our tagged requests in the stock ladder manager (ladder_manager.lua _sv.ladder_builders, ladder_builder.lua
-- _sv.ladder_handles): { { handle, builder, tag } }
local function saved_requests()
   local out = {}
   pcall(function()
      for _, b in pairs(stonehearth.build._sv.ladder_manager._sv.ladder_builders) do
         local hs = b._sv and b._sv.ladder_handles
         if type(hs) == 'table' then
            for _, h in ipairs(hs) do
               local t = h._sv and h._sv[CL.TAG]
               if type(t) == 'table' then
                  out[#out + 1] = { handle = h, builder = b, tag = t }
               end
            end
         end
      end
   end)
   return out
end

-- 'building' / 'standing' / 'removed' (by the player: "Remove ladder" destroys our handle, ladder_builder.lua:225-252
-- and ACE's) / 'gone'. A destroyed controller has no methods left (stock's LadderBuilderDestructor:is_valid says so):
-- every call is looked up first.
local function callable(o, m)
   return type(o) == 'table' and type(o[m]) == 'function'
end
local function builder_state(rec)
   local b, h = rec.builder, rec.handle
   local ok, st = pcall(function()
      if not (callable(h, 'is_valid') and h:is_valid()) then
         local who = type(b) == 'table' and type(b._sv) == 'table' and b._sv.user_requested_removal
         return (type(who) == 'string' and who ~= '') and 'removed' or 'gone'
      end
      local ladder = callable(b, 'get_ladder') and b:get_ladder()
      if not ladder or not ladder:is_valid() then
         return 'gone'
      end
      return b:is_ladder_finished('build') and 'standing' or 'building'
   end)
   return ok and st or 'gone'
end

local function to_common(b)   -- the ladder becomes a stock 'common' one (any hauler builds / takes it down)
   pcall(function()
      if b._sv.category ~= 'common' then
         b._sv.category = 'common'
         b.__saved_variables:mark_changed()
         stonehearth.ai:reconsider_entity(b._sv.ladder_dst_proxy, 'crafter ladder now common')
      end
   end)
end

local GROUP_CLASS = { name = 'stonehearth expanded crafter ladders', does = 'stonehearth:crafting', priority = 0 }
local spec
local function sync_groups()   -- each player's group: the crafters of its ladders being built, none left: no group
   local want = {}
   for _, rec in pairs(S.recs) do
      want[rec.player] = want[rec.player] or {}
      for id, c in pairs(rec.workers) do
         if valid(c) then
            want[rec.player][id] = c
         else
            rec.workers[id] = nil
         end
      end
   end
   for player, g in pairs(S.groups) do
      if not want[player] then
         pcall(g.group.destroy, g.group)
         S.groups[player] = nil
      end
   end
   for player, list in pairs(want) do
      local g = S.groups[player]
      if not g then
         if not spec then
            spec = stonehearth.ai:create_task_group(GROUP_CLASS)
                     :declare_permanent_task('stonehearth:build_ladder', { category = CL.CATEGORY }, 1)
                     :declare_permanent_task('stonehearth:teardown_ladder', { category = CL.CATEGORY }, 1)
         end
         g = { group = spec:instantiate(), workers = {} }
         S.groups[player] = g
      end
      for id, c in pairs(list) do
         if not g.workers[id] then
            g.group:add_worker(c)
            g.workers[id] = c
         end
      end
      for id, c in pairs(g.workers) do
         if not list[id] then
            if valid(c) then
               pcall(g.group.remove_worker, g.group, c)
            end
            g.workers[id] = nil
         end
      end
   end
end

local function tag_of(rec)
   local ids = {}
   for id in pairs(rec.workers) do
      ids[#ids + 1] = id
   end
   return { player = rec.player, box = rec.box, crafters = ids, key = rec.key, route = rec.route }
end
local function save_tag(rec)
   pcall(function()
      rec.handle._sv[CL.TAG] = tag_of(rec)
      rec.handle.__saved_variables:mark_changed()
   end)
end

local function in_box(b, p)
   return type(b) == 'table' and b.x0 and p.x >= b.x0 - 1 and p.x <= b.x1 + 1 and p.z >= b.z0 - 1 and p.z <= b.z1 + 1
         and p.y >= b.y0 - 1 and p.y <= b.y1 + 1
end

local tick
local function start()   -- the checks run every CHECK_EVERY while a ladder of ours is being built
   if S.timer or not next(S.recs) then
      return
   end
   local ok, t = pcall(stonehearth.calendar.set_interval, stonehearth.calendar, CL.REASON, CL.CHECK_EVERY, function()
         local okt, err = pcall(tick)
         if not okt then
            S.errors = (S.errors or 0) + 1
            if S.errors <= 3 then log('crafter_ladders: check failed: ' .. tostring(err)) end
         end
      end)
   if ok and t then
      S.timer = t
   else
      log('crafter_ladders: no check timer: ' .. tostring(t))
   end
end

tick = function()
   local on = switched_on()
   local freed = {}                                                    -- crafters of a ladder that now stands
   for k, rec in pairs(S.recs) do
      local st = builder_state(rec)
      if st == 'standing' then
         S.recs[k] = nil
         S.done[k] = { key = k, player = rec.player, box = rec.box, handle = rec.handle, builder = rec.builder }
         to_common(rec.builder)
         S.n.finished = S.n.finished + 1
         for wid in pairs(rec.workers) do freed[wid] = true end
         log(string.format('crafter_ladders: the ladder up to %s stands (built by %s); it stays',
               tostring(rec.climb_to), rec.built_by or 'its crafters'))
      elseif st == 'removed' then
         S.recs[k] = nil
         to_common(rec.builder)                                       -- (its teardown: any hauler, our group goes)
         refuse(k)
         S.n.removed = S.n.removed + 1
         log('crafter_ladders: the player removed the ladder up to ' .. tostring(rec.climb_to) .. '; none is asked for there again')
      elseif st == 'gone' then
         S.recs[k] = nil
         S.n.gone = S.n.gone + 1
         log('crafter_ladders: the ladder up to ' .. tostring(rec.climb_to) .. ' is gone (destroyed)')
      elseif not on then
         S.recs[k] = nil
         to_common(rec.builder)
         log('crafter_ladders: switched off; the ladder being built up to ' .. tostring(rec.climb_to) .. ' is now any hauler\'s')
      end
   end
   -- a crafter whose ladders all stand may reach its ingredient now: crafter_auto_retry has it try its order again at
   -- once; else crafter_stuck_status shows "idle" again until it gives up
   for wid in pairs(freed) do
      local busy = false
      for _, rec in pairs(S.recs) do
         if rec.workers[wid] then busy = true; break end
      end
      local st = S.stuck[wid]
      if not busy and st then
         if CL.retry_on() and valid(st.crafter) then
            CL.retry(st.crafter, st, 'has its ladders standing')
         else
            CL.unstick(wid)
         end
      end
   end
   sync_groups()
   if not next(S.recs) and S.timer then
      S.timer:destroy()
      S.timer = nil
   end
end
CL.tick = function() return tick() end                                                -- (offline test)

local function tell(wk, text)
   if S.told ~= wk .. text then
      S.told = wk .. text
      log('crafter_ladders: ' .. text)
   end
end

local function building_of(player)   -- routes being built (a two-ladder route counts once)
   local c, seen = 0, {}
   for _, rec in pairs(S.recs) do
      local r = rec.route or rec.key
      if rec.player == player and not seen[r] then
         seen[r] = true
         c = c + 1
      end
   end
   return c
end

-- The far end of a route's last ladder is ground the crafter reaches: the topology's strict answer (both cells coloured,
-- the same colour: are_connected also says yes while a colouring is queued, and it did for the whole cut-off mine of the
-- #19 save), else a path search of the crafter's own pathfinder (pathfinder_component.lua:127 find_path_to_entity) to a
-- transient marker on that cell. cb(true / false); returns the running search ({ done, started, cancel }) or nil.
local function verify(crafter, p, cb)
   local topo = _radiant.sim.topology
   if type(topo.are_strictly_connected) == 'function' then
      local ok, r = pcall(topo.are_strictly_connected, crafter, p, 0)
      if ok and r == true then
         cb(true)
         return nil
      end
   end
   local pfc = crafter:get_component('stonehearth:pathfinder')
   local okf, from = pcall(radiant.entities.get_world_location, crafter)
   if not pfc or not okf or not from then
      cb(false)
      return nil
   end
   local okm, marker = pcall(radiant.entities.create_entity, 'stonehearth:object:transient',
         { debug_text = 'stonehearth_expanded crafter ladder reach marker' })
   if not okm or not marker then
      cb(false)
      return nil
   end
   pcall(radiant.terrain.place_entity_at_exact_location, marker, p)
   local v = { started = now() }
   local function close()
      if v.search then
         pcall(v.search.destroy, v.search)
         v.search = nil
      end
      pcall(radiant.entities.destroy_entity, marker)
   end
   local function finish(ok)
      if v.done then
         return
      end
      v.done = true
      close()
      cb(ok)
   end
   function v.cancel()
      v.done = true
      close()
   end
   local oks, search = pcall(pfc.find_path_to_entity, pfc, from, marker, function() finish(true) end, function() finish(false) end)
   if not oks then
      finish(false)
      return nil
   end
   if v.done then
      pcall(search.destroy, search)
      return nil
   end
   v.search = search
   return v
end

-- Requests the route's ladders (our category, the stock "Remove ladder" command) and keeps a record of each; a route of
-- two shares the key of its last ladder. A spot where a ladder of ours is being built gets this crafter as a worker. A
-- spot whose foot already has a ladder with the player's own "Remove ladder" handle (a ladder the player placed there)
-- joins it without the command (stock's add_point asserts a second removable point is not lower). true, or false + why.
local function request_route(crafter, player, route, who)
   local rid = key(route.spots[#route.spots].climb_to)
   local made = {}
   local function undo()
      for _, m in ipairs(made) do
         pcall(m.h.destroy, m.h)
      end
   end
   for _, spot in ipairs(route.spots) do
      local k = key(spot.climb_to)
      if not S.recs[k] then
         local removable = true
         pcall(function()
            local b = stonehearth.build._sv.ladder_manager._sv.ladder_builders[spot.base:key_value()]
            if b and b._sv.user_extension_handle then
               removable = false
            end
         end)
         local ok, h = pcall(stonehearth.build.request_ladder_to, stonehearth.build, player, spot.climb_to, spot.normal,
               { category = CL.CATEGORY, user_removable = removable })
         local okb, b = false, nil
         if ok and h then
            okb, b = pcall(h.get_builder, h)
         end
         if not (okb and b) then
            if ok and h then
               pcall(h.destroy, h)                                        -- the stock manager's empty request
            end
            undo()
            return false, 'the ladder manager took no ladder to ' .. tostring(spot.climb_to)
         end
         made[#made + 1] = { k = k, h = h, b = b, spot = spot }
      end
   end
   for _, spot in ipairs(route.spots) do
      local k = key(spot.climb_to)
      local rec = S.recs[k]
      if rec then
         rec.workers[crafter:get_id()] = crafter
         save_tag(rec)
      end
   end
   for _, m in ipairs(made) do
      local rec = { key = m.k, route = rid, player = player, handle = m.h, builder = m.b, climb_to = m.spot.climb_to,
                    box = route.box, workers = { [crafter:get_id()] = crafter }, built_by = who }
      S.recs[m.k] = rec
      save_tag(rec)
   end
   sync_groups()
   start()
   return true
end

local function route_text(route)
   local parts = {}
   for _, s in ipairs(route.spots) do
      parts[#parts + 1] = string.format('up to %s (foot %s, %d rungs, %s)', tostring(s.climb_to), tostring(s.base), s.rungs, s.kind)
   end
   return table.concat(parts, ', then ')
end

-- crafter_stuck_status (user 2026-12-14: "Instead of Idle we can add Stuck"). A crafter waiting on an ingredient it cannot
-- reach runs the idle action, whose status text (stock ai/actions/idle_action.lua:20) is "idle": while it searches (its
-- collect_ingredient thinks, finds no path) and while its order waits as stuck. After a give-up where its reachable items
-- fall short and the unreachable ones on the ground would make up the count (survey: the case crafter_ladders is for),
-- that idle text is replaced by ours, with the ingredient's name. It goes when the crafter crafts something (the stock
-- event), when none of its job's orders needs that ingredient any more, or STUCK_FOR game seconds after the last such
-- give-up (a crafter still stuck gives up again long before). Not saved: after a load it shows from the next give-up.
-- Off: mods.stonehearth_expanded_bugfix.crafter_stuck_status = false (read at every give-up and every idle start).
function CL.stuck_on()
   return config('crafter_stuck_status', true) ~= false
end
function CL.unstick(id)
   local st = S.stuck[id]
   if st then
      S.stuck[id] = nil
      S.n.unstuck = S.n.unstuck + 1
      if st.listener and st.listener ~= true then pcall(function() st.listener:destroy() end) end
   end
end
function CL.ingredient_name(ing)                     -- as the game names it: catalog display name / resource constants
   if ing.uri then
      local ok, cd = pcall(stonehearth.catalog.get_catalog_data, stonehearth.catalog, ing.uri)
      return ok and type(cd) == 'table' and cd.display_name or tostring(ing.uri)
   end
   local m = tostring(ing.material or '')
   if CL.resources == nil then
      local ok, rc = pcall(radiant.resources.load_json, 'stonehearth:data:resource_constants')
      CL.resources = ok and type(rc) == 'table' and type(rc.resources) == 'table' and rc.resources or false
   end
   local r = CL.resources and CL.resources[m]
   return type(r) == 'table' and type(r.name) == 'string' and r.name or (m:gsub(' resource$', ''))
end
function CL.order_list(crafter)                    -- its job's craft order list (stock job_info_controller:get_order_list)
   local job = crafter:get_component('stonehearth:job')
   local player = radiant.entities.get_work_player_id(crafter) or crafter:get_player_id()
   local info = job and stonehearth.job:get_job_info(player, job:get_job_uri())
   return info and info:get_order_list()
end
function CL.orders_needing(list, ing)              -- the list's orders whose recipe needs ing
   local out, sv = {}, list and rawget(list, '_sv')
   for _, k in ipairs({ 'orders', 'secondary_orders' }) do          -- (secondary_orders: ACE's maintain orders)
      for _, order in ipairs(type(sv) == 'table' and sv[k] or {}) do
         local recipe = order:get_recipe()
         for _, ri in ipairs(recipe and recipe.ingredients or {}) do
            if (ing.uri and ri.uri == ing.uri) or (ing.material and ri.material == ing.material) then
               out[#out + 1] = order
               break
            end
         end
      end
   end
   return out
end
function CL.has_order_for(crafter, ing)             -- one of its job's orders needs ing (unreadable: yes)
   local ok, yes = pcall(function()
      local list = CL.order_list(crafter)
      if type(list and rawget(list, '_sv')) ~= 'table' then
         return true
      end
      return #CL.orders_needing(list, ing) > 0
   end)
   return not ok or yes
end
-- crafter_auto_retry (user 2026-12-14: "an auto retry function ... or just fallback to" base / ACE). Stock and ACE retry
-- a stuck order on a timer: stock once the crafter has nothing else to do (craft_order_list.lua:163-170: the stuck marks
-- cleared, stonehearth:order_list_changed RECONSIDER_ORDERS_COOLDOWN = 30-35 game minutes later), ACE also 2h10m after
-- the first stuck mark (ace_craft_order_list.lua:704-717, PERIODIC_RECONSIDER_ORDERS_COOLDOWN). Both stay as they are:
-- they are the fallback. On top, every RETRY_EVERY a crafter shown as stuck (crafter_stuck_status) is looked at: once its
-- reachable items make up the recipe (survey, as at its give-up: stone carried into storage, stairs or a ladder built),
-- the stuck marks of its job's orders that need that ingredient are cleared and stonehearth:order_list_changed is sent,
-- what stock's own retry timer does (from a calendar timer too, so outside the crafter's thread, as stock wants); the
-- crafter takes the order again at once. Also when the ladders we built for it stand. One retry per stuck spell: a
-- crafter that gives up again is marked again, and is retried again only once its reach changed.
-- Errand give-ups (user 2026-12-14, after the #19 save's run: 18 of 21 give-ups had enough stone in reach): the game's
-- real give-up (STOPPED, the event that marks the order stuck) while the crafter runs another task (a restock errand to
-- far storage, a patrol: ingredient_search_busy's crafter_runs_task, after that fix's 2 skips) with enough of the
-- ingredient in reach is not a failed search. It gets the same record without the "stuck" text, and the next look
-- retries it while enough stays in reach; an errand give-up needs a new clock's 3 busy firings (about 2.5 game hours),
-- so a retried order costs at most one more search per crafter in that time.
-- Idle give-ups (user 2026-12-14: "It should be a fallback instead of not using them", idle crafters being the worry):
-- the crafter idled at the give-up, so it searched and found nothing although enough is in reach. The game's own retry
-- goes first; IDLE_AFTER (1 game hour) later, a look that finds the order still marked stuck retries it (the fallback),
-- and one that finds the mark gone (the game retried it, or the order went) drops the record without a word. An
-- order the crafter cannot fetch so comes back at most once an hour plus its 45-minute search, about stock's own pace.
-- Off: mods.stonehearth_expanded_bugfix.crafter_auto_retry = false (read at every look).
function CL.retry_on()
   return config('crafter_auto_retry', true) ~= false
end
function CL.retry(crafter, st, why)
   local id = crafter:get_id()
   local ok, cleared = pcall(function()
      local list = CL.order_list(crafter)
      if not list then
         return 0
      end
      local marks, n = rawget(list, '_stuck_orders'), 0
      for _, order in ipairs(CL.orders_needing(list, st.ing)) do
         local oid = order:get_id()
         if type(marks) == 'table' and marks[oid] then
            marks[oid] = nil
            n = n + 1
         end
      end
      radiant.events.trigger(list, CL.ORDERS_CHANGED)
      return n
   end)
   CL.unstick(id)
   S.n.retried = S.n.retried + 1
   log(string.format('crafter_auto_retry: %s %s: it tries its order again now (%s stuck mark(s) cleared; the game\'s own '
         .. 'retry timer would have waited)', name_of(crafter), why, ok and tostring(cleared) or ('error: ' .. tostring(cleared))))
end
function CL.marked(crafter, ing)                  -- how many of its orders needing ing are marked stuck
   local list = CL.order_list(crafter)
   local marks, n = list and rawget(list, '_stuck_orders'), 0
   if type(marks) == 'table' then
      for _, order in ipairs(CL.orders_needing(list, ing)) do
         if marks[order:get_id()] then n = n + 1 end
      end
   end
   return n
end
function CL.fallback(crafter, st, what, have, need)  -- an idle give-up an hour on
   local ok, marked = pcall(CL.marked, crafter, st.ing)
   if ok and marked == 0 then
      S.n.game_retried = S.n.game_retried + 1        -- the game's own retry came first (or the order went)
      CL.unstick(crafter:get_id())
      return
   end
   S.n.idle_retried = S.n.idle_retried + 1
   CL.retry(crafter, st, string.format('gave up on %s while it idled, and the game\'s own retry had not brought it back '
         .. 'in %d game minutes (%d of %d in reach)', what, CL.IDLE_AFTER / 60, have, need))
end
function CL.retry_tick()
   if not next(S.stuck) then
      if CL.retry_timer then
         pcall(function() CL.retry_timer:destroy() end)
         CL.retry_timer = nil
      end
      return
   end
   if not CL.retry_on() then
      return
   end
   for id, st in pairs(S.stuck) do
      local crafter = st.crafter
      if not valid(crafter) or CL.stale(crafter, st) then
         CL.unstick(id)
      else
         local player = radiant.entities.get_work_player_id(crafter) or crafter:get_player_id()
         local need, have = survey(player, crafter, st.ing)
         if have >= need then
            local what = tostring(st.ing.uri or st.ing.material)
            if st.idled then
               if now() >= st.at + CL.IDLE_AFTER then
                  CL.fallback(crafter, st, what, have, need)
               end
            elseif st.errand then
               S.n.errand_retried = S.n.errand_retried + 1
               CL.retry(crafter, st, string.format('gave up on %s while it ran %s, with enough in reach (%d of %d)', what,
                     tostring(st.errand), have, need))
            else
               CL.retry(crafter, st, string.format('can reach enough %s now (%d of %d)', what, have, need))
            end
         end
      end
   end
end
-- The ingredient of a STOPPED event. collect_ingredient's _stop_searching is a listener of the abort event, so its
-- "ingredient" is that event's whole args table, and the game sends { ingredient = { ingredient = <ingredient> } }
-- (stock collect_ingredient.lua:49/57, ACE's :54/62; the abort itself is flat, crafter_component.lua:189). The flat
-- shape is taken as well (a mod that fixes it).
function CL.stopped_ingredient(args)
   local ing = type(args) == 'table' and args.ingredient or nil
   if type(ing) == 'table' and ing.uri == nil and ing.material == nil and type(ing.ingredient) == 'table' then
      ing = ing.ingredient
   end
   return ing
end
function CL.on_stopped(crafter, ing)              -- the game's real give-up (STOPPED): an errand give-up?
   if not CL.retry_on() or not valid(crafter) or type(ing) ~= 'table' then
      return
   end
   local id = crafter:get_id()
   if S.stuck[id] and not (S.stuck[id].errand or S.stuck[id].idled) then
      return                                        -- "can't reach": retried once its reach changes
   end
   local runs = stonehearth_expanded_bugfix._crafter_runs_task
   local okr, busy, chain = pcall(runs, crafter)
   local idled = not (okr and busy == true)         -- it searched and found nothing: our retry only as the fallback
   local player = radiant.entities.get_work_player_id(crafter) or crafter:get_player_id()
   local need, have = survey(player, crafter, ing)
   if have < need then
      return
   end
   local st = S.stuck[id]
   if not st then
      st = {}
      local ok, l = pcall(radiant.events.listen, crafter, CL.CRAFTED, function() CL.unstick(id) end)
      st.listener = ok and l or true
      S.stuck[id] = st
   end
   st.at, st.ing, st.name, st.crafter = now(), ing, CL.ingredient_name(ing), crafter
   if idled then
      st.errand, st.idled = nil, true
      S.n.idled = S.n.idled + 1
   else
      st.errand, st.idled = chain or true, nil
      S.n.errand = S.n.errand + 1
   end
   CL.start_retry_timer()
end
function CL.start_retry_timer()
   if CL.retry_timer then
      return
   end
   local ok, t = pcall(stonehearth.calendar.set_interval, stonehearth.calendar, CL.RETRY_REASON, CL.RETRY_EVERY, function()
         local okt, err = pcall(CL.retry_tick)
         if not okt then
            S.errors = (S.errors or 0) + 1
            if S.errors <= 3 then log('crafter_auto_retry: look failed: ' .. tostring(err)) end
         end
      end)
   CL.retry_timer = ok and t or nil
end
function CL.stale(entity, st)                       -- the stuck record no longer holds
   return st.at + CL.STUCK_FOR < now() or not entity:get_component('stonehearth:crafter') or not CL.has_order_for(entity, st.ing)
end
function CL.stuck_status(entity)                    -- the key and data to show instead of "idle", or nil
   local id = valid(entity) and entity:get_id()
   local st = id and S.stuck[id]
   if not st then
      return nil
   end
   if CL.stale(entity, st) then
      CL.unstick(id)
      return nil
   end
   if not CL.stuck_on() or st.errand or st.idled then
      return nil                                                 -- (the record stays for crafter_auto_retry)
   end
   local key = CL.STUCK_KEY
   for _, rec in pairs(S.recs) do
      if rec.workers[id] then
         key = CL.STUCK_LADDER_KEY                              -- a ladder of ours is being built for it
         break
      end
   end
   S.n.shown = S.n.shown + 1
   return key, { target_display_name = st.name, target_custom_name = '' }
end
function CL.wrap_status()                           -- once, at the first stuck crafter: ACE's own version is in place then
   if CL.status_wrapped then
      return
   end
   CL.status_wrapped = true
   local ok, AIC = pcall(radiant.mods.require, 'stonehearth.components.ai.ai_component')
   if not ok or type(AIC) ~= 'table' or type(AIC.set_status_text_key) ~= 'function' then
      log('crafter_stuck_status: AIComponent.set_status_text_key not found; the activity stays "idle"')
      return
   end
   local inner = AIC.set_status_text_key
   AIC.set_status_text_key = function(self, key, data, ...)
      if key == CL.IDLE_KEY and next(S.stuck) ~= nil then
         local okc, k, d = pcall(CL.stuck_status, self._entity)
         if okc and k then
            return inner(self, k, d, ...)
         end
      end
      return inner(self, key, data, ...)
   end
end
function CL.set_stuck(crafter, ing, stuck)
   local id = crafter:get_id()
   if not stuck then
      CL.unstick(id)
      return
   end
   local st = S.stuck[id]
   if st and (st.errand or st.idled) then
      st.errand, st.idled = nil, nil
      log(string.format('crafter_stuck_status: %s is stuck: it cannot reach %s', name_of(crafter), tostring(ing.uri or ing.material)))
   end
   if not st then
      st = {}
      local ok, l = pcall(radiant.events.listen, crafter, CL.CRAFTED, function() CL.unstick(id) end)
      st.listener = ok and l or true
      S.stuck[id] = st
      log(string.format('crafter_stuck_status: %s is stuck: it cannot reach %s', name_of(crafter), tostring(ing.uri or ing.material)))
   end
   st.at, st.ing, st.name, st.crafter = now(), ing, CL.ingredient_name(ing), crafter
   S.n.stuck = S.n.stuck + 1
   CL.wrap_status()
   if CL.retry_on() then
      CL.start_retry_timer()
   end
end

local function on_give_up(crafter, ing)
   S.n.gave_up = S.n.gave_up + 1
   local ladders_on, stuck_on = switched_on(), CL.stuck_on() or CL.retry_on()      -- (the stuck record serves both)
   if not (ladders_on or stuck_on) or not valid(crafter) or type(ing) ~= 'table' then
      return
   end
   local player = radiant.entities.get_work_player_id(crafter) or crafter:get_player_id()
   local what = tostring(ing.uri or ing.material)
   local wk = crafter:get_id() .. '|' .. what
   local need, have, far, far_n = survey(player, crafter, ing)
   if stuck_on then
      CL.set_stuck(crafter, ing, have < need and have + far_n >= need)
   end
   if not ladders_on then
      return
   end
   if (S.wait[wk] or -1) > now() then
      return
   end
   local pending = S.verify[wk]
   if pending then
      if not pending.done and pending.started + CL.RETRY / 4 > now() then
         return                                                       -- its path search is still running
      end
      pcall(pending.cancel)
      S.verify[wk] = nil
   end
   if have >= need then
      S.n.enough = S.n.enough + 1
      return                                                          -- it reaches enough: given up for another reason
   end
   if have + far_n < need then
      S.n.short = S.n.short + 1
      return                                                          -- not enough even with the unreachable ones
   end
   local who = name_of(crafter)
   -- a ladder of ours already there: being built: this crafter helps; standing: it does not join them for this crafter
   for _, item in ipairs(far) do
      local loc = radiant.entities.get_world_grid_location(item)
      if loc then
         for _, rec in pairs(S.recs) do
            if rec.player == player and in_box(rec.box, loc) then
               if not rec.workers[crafter:get_id()] then
                  rec.workers[crafter:get_id()] = crafter
                  save_tag(rec)
                  sync_groups()
                  S.n.joined = S.n.joined + 1
                  log(string.format('crafter_ladders: %s cannot reach %s at %s either; it helps build the ladder up to %s',
                        who, what, tostring(loc), tostring(rec.climb_to)))
               end
               return
            end
         end
         for k, d in pairs(S.done) do
            if d.player == player and in_box(d.box, loc) then
               local st = builder_state(d)
               if st == 'standing' or st == 'building' then
                  S.n.stands = S.n.stands + 1
                  S.wait[wk] = now() + CL.RETRY
                  return tell(wk, string.format('%s cannot reach %s at %s although our ladder there stands; no second one',
                        who, what, tostring(loc)))
               end
               S.done[k] = nil                                     -- taken down: by the player, never asked for again
               if st == 'removed' then
                  refuse(k)
                  S.n.removed = S.n.removed + 1
               end
            end
         end
      end
   end
   if building_of(player) >= CL.MAX_BUILDING then
      S.n.capped = S.n.capped + 1
      S.wait[wk] = now() + CL.RETRY / 4
      return tell(wk, string.format('%s cannot reach %s; %d ladders are being built already (it waits)', who, what, CL.MAX_BUILDING))
   end
   -- the places: the far items by height and CL.AREA-block area, the most first; one item of each is tried, CL.CANDIDATES
   -- at a give-up, the next ones at the next (the #19 save: 93 stones along an 80-block tunnel, its only shaft at one end)
   local by_place, order = {}, {}
   for _, item in ipairs(far) do
      local loc = radiant.entities.get_world_grid_location(item)
      if loc then
         local pk = loc.y .. ',' .. math.floor(loc.x / CL.AREA) .. ',' .. math.floor(loc.z / CL.AREA)
         local g = by_place[pk]
         if not g then
            g = { n = 0, item = item, loc = loc }
            by_place[pk] = g
            order[#order + 1] = g
         end
         g.n = g.n + 1
      end
   end
   table.sort(order, function(a, b)
      if a.n ~= b.n then
         return a.n > b.n
      end
      return key(a.loc) < key(b.loc)
   end)
   local first = (S.rot[wk] or 0) % math.max(#order, 1)
   S.rot[wk] = first + CL.CANDIDATES
   local why = 'none'
   for j = 1, math.min(#order, CL.CANDIDATES) do
      local g = order[(first + j - 1) % #order + 1]
      if on_building_site(g.loc) then
         why = 'on an unfinished building'
      else
         local route, w = find_route(crafter, g.item, g.loc)
         local refused_at
         for _, s in ipairs(route and route.spots or {}) do
            if refused()[key(s.climb_to)] then
               refused_at = s.climb_to
            end
         end
         if refused_at then
            S.n.refused = S.n.refused + 1
            why = 'the player removed our ladder at ' .. tostring(refused_at)
         elseif route then
            -- the far end of the last ladder must be ground the crafter reaches: checked first (strict topology, else a path
            -- search); the ladders are asked for only then
            local function go(ok)
               S.verify[wk] = nil
               if not ok then
                  local cells = mark_bad(route.check)
                  S.n.no_way = S.n.no_way + 1
                  S.wait[wk] = nil                                        -- the next give-up looks again, without that ground
                  log(string.format('crafter_ladders: %s cannot reach %s; a ladder %s would end at %s, but %s finds no way '
                        .. 'there; that ground (%d cells) counts as out of reach for %d game hours', who, what, route_text(route),
                        tostring(route.check), who, cells, CL.RETRY / 3600))
                  return
               end
               if not switched_on() or not valid(crafter) then
                  return
               end
               if building_of(player) >= CL.MAX_BUILDING then
                  S.n.capped = S.n.capped + 1
                  S.wait[wk] = now() + CL.RETRY / 4
                  return tell(wk, string.format('%s cannot reach %s; %d ladders are being built already (it waits)', who, what,
                        CL.MAX_BUILDING))
               end
               local okr, err = request_route(crafter, player, route, who)
               if not okr then
                  S.n.no_spot = S.n.no_spot + 1
                  S.wait[wk] = now() + CL.RETRY
                  return tell(wk, string.format('%s cannot reach %d %s; no ladder: %s', who, far_n, what, tostring(err)))
               end
               S.n.asked = S.n.asked + 1
               if #route.spots > 1 then
                  S.n.two = S.n.two + 1
                  log(string.format('crafter_ladders: %s cannot reach %d %s (%d at %s); it builds %d ladders: %s', who, far_n,
                        what, g.n, tostring(g.loc), #route.spots, route_text(route)))
               else
                  log(string.format('crafter_ladders: %s cannot reach %d %s (%d at %s); it builds a ladder %s', who, far_n,
                        what, g.n, tostring(g.loc), route_text(route)))
               end
            end
            local v = verify(crafter, route.check, go)
            if v and not v.done then
               S.verify[wk] = v
            end
            return
         else
            why = w == 'reach' and 'in reach from the ground below its edge' or ('no ladder spot within ' .. CL.SEARCH_RADIUS
                  .. ' blocks (' .. tostring(w) .. ')')
         end
      end
   end
   S.n.no_spot = S.n.no_spot + 1
   S.wait[wk] = now() + CL.RETRY
   tell(wk, string.format('%s cannot reach %d %s; no ladder: %s', who, far_n, what, why))
end
CL.on_give_up = function(...) return on_give_up(...) end                             -- (offline test)

local function adopt_saved()   -- at a load: our saved requests (being built: their crafters back; standing: known)
   local building, standing = 0, 0
   for _, s in ipairs(saved_requests()) do
      local t = s.tag
      local k = t.key or '?'
      local rec = { key = k, route = t.route or k, player = t.player, handle = s.handle, builder = s.builder, box = t.box,
                    workers = {}, climb_to = k }
      local st = builder_state(rec)
      if st == 'building' then
         for _, id in ipairs(type(t.crafters) == 'table' and t.crafters or {}) do
            local okg, c = pcall(radiant.entities.get_entity, id)
            if okg and valid(c) then
               rec.workers[id] = c
            end
         end
         if next(rec.workers) and switched_on() then
            S.recs[k] = rec
            building = building + 1
         else
            to_common(s.builder)
         end
      elseif st == 'standing' then
         S.done[k] = { key = k, player = t.player, box = t.box, handle = s.handle, builder = s.builder }
         to_common(s.builder)
         standing = standing + 1
      end
   end
   S.n.adopted = S.n.adopted + building + standing
   if building + standing > 0 then
      log(string.format('crafter_ladders: the loaded game holds %d crafter ladder(s): %d being built, %d standing',
            building + standing, building, standing))
   end
   sync_groups()
   start()
end
CL.adopt = function() return adopt_saved() end                                       -- (offline test)

stonehearth_expanded_bugfix._fix_crafter_ladders = function()
   DEFAULT = cl_default()
   local ok, CC = pcall(radiant.mods.require, 'stonehearth.components.crafter.crafter_component')
   if not ok or type(CC) ~= 'table' then
      return 'CrafterComponent not found'
   end
   if not same_span(CC._on_started_looking_for_ingredients, CL.CRAFTER_FILE, 174, 183) then
      return 'CrafterComponent._on_started_looking_for_ingredients is not the stock one (' .. CL.CRAFTER_FILE .. ':174-183)'
   end
   local okb, BU = pcall(radiant.mods.require, 'stonehearth.lib.build_util')
   local topo = _radiant.sim and _radiant.sim.topology
   if not okb or type(BU) ~= 'table' or type(BU.get_ladder_base) ~= 'function' or type(BU.get_min_ladder_height) ~= 'function'
         or not topo or not topo.are_connected then
      return 'build_util.get_ladder_base / get_min_ladder_height or _radiant.sim.topology.are_connected not found'
   end
   build_util = BU
   Point3, Cube3 = _radiant.csg.Point3, _radiant.csg.Cube3
   DIRS = { Point3(1, 0, 0), Point3(-1, 0, 0), Point3(0, 0, 1), Point3(0, 0, -1) }
   -- our listener on a crafter's stock give-up event: added when its search starts (the wrapper below), and at a load
   -- for every crafter already there (stock's listen at activate, crafter_component.lua:78, holds the function it found
   -- then: a crafter activated before this wrapper never calls it)
   local listening = setmetatable({}, { __mode = 'k' })   -- crafter component -> our listener
   local function ensure_listener(cc)
      if listening[cc] or not valid(cc._entity) then
         return
      end
      local entity = cc._entity
      local okl, l = pcall(radiant.events.listen, entity, CL.EVENT, function(args)
            local okg, err = pcall(on_give_up, entity, type(args) == 'table' and args.ingredient or nil)
            if not okg then
               S.errors = (S.errors or 0) + 1
               if S.errors <= 3 then log('crafter_ladders: give-up check failed: ' .. tostring(err)) end
            end
         end)
      listening[cc] = okl and l or true
      pcall(radiant.events.listen, entity, CL.STOPPED, function(args)
            local okg, err = pcall(CL.on_stopped, entity, CL.stopped_ingredient(args))
            if not okg then
               S.errors = (S.errors or 0) + 1
               if S.errors <= 3 then log('crafter_auto_retry: give-up check failed: ' .. tostring(err)) end
            end
         end)
   end
   local stock_started = CC._on_started_looking_for_ingredients
   CC._on_started_looking_for_ingredients = function(self, event_args, ...)
      local r = stock_started(self, event_args, ...)
      ensure_listener(self)
      return r
   end
   radiant.events.listen_once(radiant, 'radiant:game_loaded', function()
         local oka, err = pcall(adopt_saved)
         if not oka then
            log('crafter_ladders: saved ladders not read: ' .. tostring(err))
         end
         local n = 0
         local okp, errp = pcall(function()
            for _, pop in pairs(stonehearth.population:get_all_populations()) do
               for _, c in pop:get_citizens():each() do
                  local cc = valid(c) and c:get_component('stonehearth:crafter')
                  if cc and not listening[cc] then
                     ensure_listener(cc)
                     n = n + 1
                  end
               end
            end
         end)
         if not okp then
            log('crafter_ladders: the crafters of the loaded game not read: ' .. tostring(errp))
         elseif n > 0 then
            log(string.format('crafter_ladders: listening to %d crafter(s) of the loaded game', n))
         end
      end)
   local report = every_minute('crafter_ladders', function()
      local n = S.n
      return string.format('%d real give-ups: %d with enough in reach, %d short even with the unreachable ones; %d routes '
            .. 'asked (%d of two ladders), %d joined, %d standing, %d removed by the player, %d gone; %d without a spot, '
            .. '%d with no way to the ladder\'s top, %d waited (cap), %d at a refused spot, %d where ours stands; switch %s; '
            .. 'stuck status: %d "can\'t reach" give-ups, %d idle texts replaced, %d cleared, %d crafters stuck now (%s); '
            .. 'auto retry: %d (%d of them after %d errand give-ups; %d after idle give-ups the game had not retried in '
            .. 'an hour, %d it had) (%s)',
            n.gave_up, n.enough, n.short, n.asked, n.two, n.joined, n.finished, n.removed, n.gone, n.no_spot, n.no_way,
            n.capped, n.refused, n.stands, switched_on() and 'on' or 'off',
            n.stuck, n.shown, n.unstuck, (function() local c = 0; for _, st in pairs(S.stuck) do if not (st.errand or st.idled) then c = c + 1 end end; return c end)(),
            CL.stuck_on() and 'on' or 'off', n.retried, n.errand_retried, n.errand, n.idle_retried, n.game_retried,
            CL.retry_on() and 'on' or 'off')
   end)
   CL.report = report
   local prev = on_give_up
   on_give_up = function(...)
      prev(...)
      report()
   end
   log(string.format('crafter_ladders: %s (Settings > Gameplay; a crafter that gives up on an ingredient lying where it '
         .. 'cannot walk builds a ladder to it, two at most, climbing ladders that stand; at most %d being built at once; '
         .. 'the ladders stay)',
         switched_on() and 'on' or 'off for now', CL.MAX_BUILDING))
   log(string.format('crafter_stuck_status: %s (a crafter that gives up on an ingredient it cannot reach shows "stuck: '
         .. 'can\'t reach ..." instead of "idle" until it crafts again; mods.stonehearth_expanded_bugfix.crafter_stuck_status)',
         CL.stuck_on() and 'on' or 'off'))
   log(string.format('crafter_auto_retry: %s (a stuck crafter tries its order again as soon as enough of the ingredient is '
         .. 'in reach, looked at every %s, or when its ladders stand, or after a give-up during an errand; after an idle give-up only if the game\'s own retry has not come in an hour; '
         .. 'mods.stonehearth_expanded_bugfix.crafter_auto_retry)', CL.retry_on() and 'on' or 'off', CL.RETRY_EVERY))
end
end   -- do (crafter_ladders)

-- GUARD sleep_interrupted_rest (on by default, GAMEPLAY: balance) ------------------------------------------------------------------
-- catalogue E8 (our words). Stock sleepiness_observer.lua: start_sleeping (179-201) stores
-- _sv.started_sleeping_time when a hearthling lies down, and nothing ever clears it. Every sleep action's stop calls
-- finish_sleeping (stock sleep_in_bed_adjacent:48, sleep_on_ground_adjacent:17; ACE's stop wrappers), also when the
-- chain stops before the hearthling lay down (alarm, hunger, the bed taken: sleep_in_bed_adjacent_action.lua:29 never
-- reached). _update_sleepiness (241-264) then measures from the PREVIOUS sleep's start, the ratio is capped at 1, and the
-- hearthling counts as fully rested (sleepiness to the rested value, "finished sleeping" thoughts for the old bed, the
-- finished_sleeping event). A sleep stopped in the same tick (duration 0) left the start too, for the next one to use.
-- With mods.stonehearth_expanded_bugfix.sleep_interrupted_rest = true, the start is cleared once a finish has used it, so a stop
-- without a new start counts as no sleep (stock's own "never ran" answer, :242-245). A real sleep, also one resumed after
-- a load (resume_sleeping reads the start while the sleep runs), is measured exactly as before. ACE wraps start_sleeping
-- and finish_sleeping but not _update_sleepiness, so this works under ACE too.
-- (D.0, 2026-12-12) Old saves: a game saved without this fix can carry a start time left over from a sleep that already
-- ended. ACE marks a sleep in progress: its start_sleeping sets _sv.asleep, and its finish_sleeping removes the mark only
-- after stock's finish has run (ace_sleepiness_observer.lua:42-54). So in an ACE game a finish that sees a start time
-- while _sv.asleep is not set cannot belong to a sleep that began at that time; ours drops that start before stock's
-- _update_sleepiness reads it, and the first interrupted sleep after loading such a save is not a full rest either. A
-- sleep that was running when the game was saved has both the start and the mark, and is measured as before. Stock
-- alone saves no such mark: there a leftover start from an old save is still used once, by the next finish.
-- With the other mod (D.0): ours runs and the other mod's fix (the same fix, v958_sleepreset.lua) steps aside. Ours first: its
-- own check sees ours in _update_sleepiness and skips. The other mod first: the twin wraps finish_sleeping, and ours puts back the
-- function under it (ACE's, read from ACE's module; without ACE stock's, captured when this file loaded). Until
-- 2026-12-12 ours stood down whenever the other mod was installed.
local SLEEP_FILE = 'stonehearth/ai/observers/sleepiness_observer.lua'
do   -- stock finish_sleeping, captured at file load (before any mod's install): the function under the twin without ACE
   local ok, SO = pcall(function() return radiant.mods.require('stonehearth.ai.observers.sleepiness_observer') end)
   if ok and type(SO) == 'table' and same_span(SO.finish_sleeping, SLEEP_FILE, 222, 238) then
      stonehearth_expanded_bugfix._sleep_stock_finish = SO.finish_sleeping
   end
end

local function fix_sleep_interrupted_rest()
   if config('sleep_interrupted_rest', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.sleep_interrupted_rest = false; default true)'
   end
   local ok, SO = pcall(radiant.mods.require, 'stonehearth.ai.observers.sleepiness_observer')
   if not ok or type(SO) ~= 'table' then
      return 'SleepinessObserver not found'
   end
   if not same_span(SO._update_sleepiness, SLEEP_FILE, 241, 264) or not same_span(SO.resume_sleeping, SLEEP_FILE, 203, 220) then
      return 'SleepinessObserver is not the stock one (' .. SLEEP_FILE .. ':203-220, 241-264)'
   end
   local took_v958 = PAIRS.holds(SO.finish_sleeping, 'v958_sleepreset.lua')
   local under_v958 = nil
   if took_v958 then
      if rawget(_G, 'stonehearth_ace') ~= nil then
         local okm, ACEM = pcall(radiant.mods.require, 'stonehearth_ace.monkey_patches.ace_sleepiness_observer')
         under_v958 = okm and type(ACEM) == 'table' and rawget(ACEM, 'finish_sleeping') or nil
         if not same_span(under_v958, 'stonehearth_ace/monkey_patches/ace_sleepiness_observer.lua', 49, 54) then
            return 'the other mod\'s fix holds SleepinessObserver:finish_sleeping (v958_sleepreset.lua) and ACE\'s function '
                  .. 'under it is not the 0.9.6.21b-0.9.6.23 one (ace_sleepiness_observer.lua:49-54): the twin does the fix'
         end
      else
         under_v958 = rawget(stonehearth_expanded_bugfix, '_sleep_stock_finish')
         if not same_span(under_v958, SLEEP_FILE, 222, 238) then
            return 'the other mod\'s fix holds SleepinessObserver:finish_sleeping (v958_sleepreset.lua) and the stock one '
                  .. 'was not captured at file load (' .. SLEEP_FILE .. ':222-238): the twin does the fix'
         end
      end
   end
   local stock_update = SO._update_sleepiness
   local n = { finishes = 0, cleared = 0, not_rest = 0, stale = 0 }
   stonehearth_expanded_bugfix._sleep_interrupted_rest = n                            -- (offline test)
   local ran = false
   local report = every_minute('sleep_interrupted_rest', function()
      return string.format('%d sleep finishes so far; %d of them came without lying down after an earlier sleep and were not counted as rest (stock: a full rest)',
            n.finishes, n.not_rest)
   end)
   SO._update_sleepiness = function(self)
      if not ran then
         ran = true
         log('sleep_interrupted_rest: patched code is running')
      end
      n.finishes = n.finishes + 1
      local sv = self._sv
      if sv.started_sleeping_time ~= nil and sv.asleep ~= true and type(self.is_asleep) == 'function' then
         sv.started_sleeping_time = nil                      -- ACE: a start but no asleep flag: stale (see above)
         self.__saved_variables:mark_changed()
         n.stale = n.stale + 1
         n.not_rest = n.not_rest + 1                         -- stock would have measured from the stale start
         report()
      elseif sv.started_sleeping_time == nil and rawget(self, '_stonehearth_expanded_sleep_used') then
         n.not_rest = n.not_rest + 1                         -- stock would have measured from the used start
         report()
      end
      local slept = stock_update(self)
      if sv.started_sleeping_time ~= nil then
         sv.started_sleeping_time = nil                     -- used: the next finish needs a new start_sleeping
         self._stonehearth_expanded_sleep_used = true
         n.cleared = n.cleared + 1
         self.__saved_variables:mark_changed()
      end
      return slept
   end
   if took_v958 then
      SO.finish_sleeping = under_v958
   end
   log('sleep_interrupted_rest: on (a sleep stopped before lying down no longer counts as rest)'
         .. (took_v958 and '; with the other mod: ours replaced its fix (v958_sleepreset.lua, the same fix) in finish_sleeping' or ''))
end

-- GUARD path_backoff_per_target (on by default, GAMEPLAY: timing) -------------------------------------------------------------------
-- catalogue D1 (our words; docs\re_astar_waste.md). Stock find_path_to_entity.lua: before each search,
-- start_thinking (24-57) waits count x 50 ms plus a random part of that (at most 30 s), where count is
-- self._search_exhausted_count: +1 for every exhausted search (_start_pathfinder's on_exhausted, :86), back to 0 only on a
-- success (:67). The count belongs to the action instance, and an instance is asked for many destinations over its life
-- (args come with every start_thinking), so after a run of unreachable items a worker waits up to 30 s before even
-- searching for a reachable one. With mods.stonehearth_expanded_bugfix.path_backoff_per_target = true each instance keeps one count per
-- destination entity: start_thinking runs with that destination's count, and the count stock's callbacks leave behind is
-- stored back for that destination when thinking stops (or the next start comes). So a destination that keeps failing
-- still backs off as stock intends, and the others do not inherit its wait. The per-instance memory is made at the
-- instance's first failure (an instance that never fails keeps none), destinations that are destroyed are dropped from
-- it (checked when it grows past 32), and at most 256 are remembered (then it starts over: shorter waits, never longer).
-- Stock's code runs unchanged around it. A line once per real-time minute while it acts counts the searches whose wait
-- differed from stock's.
local FPE_BACKOFF_FILE = 'stonehearth/ai/actions/find_path_to_entity.lua'
local BACKOFF_MEMORY = 256
local BACKOFF_PRUNE_AT = 32

local function fix_path_backoff_per_target()
   local other_early = PAIRS.early('path_backoff_per_target')
   if other_early then
      return other_early
   end
   if config('path_backoff_per_target', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.path_backoff_per_target = false; default true)'
   end
   local ok, FPE = pcall(radiant.mods.load_script, FPE_BACKOFF_FILE)
   if ok and type(FPE) == 'table' and type(FPE._base_action) == 'table' then
      FPE = FPE._base_action
   end
   if not ok or type(FPE) ~= 'table' then
      return 'FindPathToEntity not found'
   end
   if not same_span(FPE.start_thinking, FPE_BACKOFF_FILE, 24, 57) or not same_span(FPE.stop_thinking, FPE_BACKOFF_FILE, 185, 196)
         or not same_span(FPE._start_pathfinder, FPE_BACKOFF_FILE, 59, 114) or not same_span(FPE.__init, FPE_BACKOFF_FILE, 20, 22) then
      return 'FindPathToEntity is not the stock one (' .. FPE_BACKOFF_FILE .. ':20-22, 24-114, 185-196)'
   end
   local stock_start, stock_stop = FPE.start_thinking, FPE.stop_thinking
   local n = { starts = 0, shorter = 0, longer = 0 }
   stonehearth_expanded_bugfix._path_backoff_per_target = n                            -- (offline test)
   local ran = false
   local report = every_minute('path_backoff_per_target', function()
      return string.format("%d searches so far; %d waited less than stock's per-action count would have made them, %d longer (their own destination's failures)",
            n.starts, n.shorter, n.longer)
   end)
   -- the instance's memory (made at its first failure): counts[id] = failures, ents[id] = that destination
   local function prune(self)
      local counts, ents, size = self._stonehearth_expanded_backoff, self._stonehearth_expanded_backoff_ents, 0
      for id, e in pairs(ents) do
         if e:is_valid() then
            size = size + 1
         else
            counts[id], ents[id] = nil, nil
         end
      end
      self._stonehearth_expanded_backoff_size = size
   end
   -- store the count stock left for the destination this instance last thought about
   local function store(self)
      local id = rawget(self, '_stonehearth_expanded_backoff_id')
      if id == nil then
         return
      end
      local dest = self._stonehearth_expanded_backoff_dest
      self._stonehearth_expanded_backoff_id, self._stonehearth_expanded_backoff_dest = nil, nil
      local c = self._search_exhausted_count or 0
      local counts = rawget(self, '_stonehearth_expanded_backoff')
      if c > 0 and dest:is_valid() then
         if counts == nil then
            counts = {}
            self._stonehearth_expanded_backoff, self._stonehearth_expanded_backoff_ents, self._stonehearth_expanded_backoff_size = counts, {}, 0
         end
         if counts[id] == nil then
            if self._stonehearth_expanded_backoff_size >= BACKOFF_PRUNE_AT then
               prune(self)
            end
            if self._stonehearth_expanded_backoff_size >= BACKOFF_MEMORY then
               counts = {}
               self._stonehearth_expanded_backoff, self._stonehearth_expanded_backoff_ents, self._stonehearth_expanded_backoff_size = counts, {}, 0
            end
            self._stonehearth_expanded_backoff_size = self._stonehearth_expanded_backoff_size + 1
            self._stonehearth_expanded_backoff_ents[id] = dest
         end
         counts[id] = c
      elseif counts ~= nil and counts[id] ~= nil then
         counts[id], self._stonehearth_expanded_backoff_ents[id] = nil, nil
         self._stonehearth_expanded_backoff_size = self._stonehearth_expanded_backoff_size - 1
      end
   end
   FPE.start_thinking = function(self, ai, entity, args)
      if not ran then
         ran = true
         log('path_backoff_per_target: patched code is running')
      end
      store(self)
      local dest = args and args.destination
      if dest ~= nil and dest:is_valid() then
         local id = dest:get_id()
         local counts = rawget(self, '_stonehearth_expanded_backoff')
         local mine = counts and counts[id] or 0
         local stock_count = self._search_exhausted_count or 0      -- what stock would wait with
         n.starts = n.starts + 1
         if mine < stock_count then
            n.shorter = n.shorter + 1
         elseif mine > stock_count then
            n.longer = n.longer + 1
         end
         report()
         self._search_exhausted_count = mine
         self._stonehearth_expanded_backoff_id, self._stonehearth_expanded_backoff_dest = id, dest
      end
      return stock_start(self, ai, entity, args)
   end
   FPE.stop_thinking = function(self, ai, entity, args)
      local r = stock_stop(self, ai, entity, args)
      store(self)
      return r
   end
   -- (combat_order_probe accepts these two in place of stock's)
   stonehearth_expanded_bugfix._path_backoff_fns = { start_thinking = FPE.start_thinking, stop_thinking = FPE.stop_thinking }
   log('path_backoff_per_target: on (the wait after failed path searches is counted per destination)')
end

-- GUARD nearby_search_early_finish (on by default, GAMEPLAY, rare: a finished search stops adding items) -------------------------
-- Our own finding while checking catalogue C11 (: its script error is in stock get_nearby_items_action.lua
-- and is NOT fixed here; ACE overrides this file and ended the same leftovers in 0.9.6.23b). Stock
-- nearby_item_search.lua (the restock director's search for extra items next to the one it restocks) can end its search
-- and still start or keep work for it:
--  - the source's own storage: _exhausted_ground_item_finder (36-69) looks into the source itself first (62-64); when that
--    fills the results, _done_searching (103-109) runs, and the storage search (66) is started anyway, for a search that
--    is over. Until it runs out, each storage it finds can append an item to the result list the director already used
--    (an errand's extra items: no storage space reserved, not marked as covered), and only then is it destroyed
--  - a source out of the world: _search (71-88) calls the exhausted callback at once (73-77), the whole search ends inside
--    __init (7-30), and __init then still starts its 30-minute timeout
-- With mods.stonehearth_expanded_bugfix.nearby_search_early_finish = true, a search that has ended (done or destroyed) starts no
-- further item search, and the timeout of a search that ended in its constructor is removed. The director gets the same
-- results at the same time; only the late additions are gone. Also guarded, though the engine never does it
-- (item_finder:start() only schedules its work): an item search that would answer while _search adds its callbacks and
-- end the search there is destroyed at once (its count stays 0 in game). Counted (one line per real-time minute at most).
local NEARBY_FILE = 'stonehearth/services/server/inventory/nearby_item_search.lua'

local function fix_nearby_search_early_finish()
   if config('nearby_search_early_finish', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.nearby_search_early_finish = false; default true)'
   end
   local ok, NIS = pcall(radiant.mods.require, 'stonehearth.services.server.inventory.nearby_item_search')
   if not ok or type(NIS) ~= 'table' then
      return 'NearbyItemSearch not found'
   end
   if not same_span(NIS.__init, NEARBY_FILE, 7, 30) or not same_span(NIS.destroy, NEARBY_FILE, 32, 34)
         or not same_span(NIS._exhausted_ground_item_finder, NEARBY_FILE, 36, 69) or not same_span(NIS._search, NEARBY_FILE, 71, 88)
         or not same_span(NIS._done_searching, NEARBY_FILE, 103, 109) or not same_span(NIS._cleanup, NEARBY_FILE, 111, 124) then
      return 'NearbyItemSearch is not the stock one (' .. NEARBY_FILE .. ':7-88, 103-124; ACE games: the file is ACE\'s there, fixed in 0.9.6.23b)'
   end
   local stock_init, stock_destroy, stock_search, stock_done = NIS.__init, NIS.destroy, NIS._search, NIS._done_searching
   local n = { searches = 0, late = 0, skipped = 0, timers = 0 }
   stonehearth_expanded_bugfix._nearby_search_early_finish = n                          -- (offline test)
   local report = every_minute('nearby_search_early_finish', function()
      return string.format('%d nearby-item searches so far; item searches for a search that had already ended: %d destroyed at once, %d not started; %d timeouts removed',
            n.searches, n.late, n.skipped, n.timers)
   end)
   NIS._done_searching = function(self)
      self._stonehearth_expanded_ended = true
      return stock_done(self)
   end
   NIS.destroy = function(self)
      self._stonehearth_expanded_ended = true
      return stock_destroy(self)
   end
   NIS._search = function(self, src_entity, filter_fn, found_cb, exhausted_cb)
      if self._stonehearth_expanded_ended then
         if radiant.entities.get_world_location(src_entity) then
            n.skipped = n.skipped + 1       -- over already: stock would start one more item search for it
            report()
         end                                -- (out of the world: stock calls exhausted_cb, which does nothing now)
         return nil
      end
      local search = stock_search(self, src_entity, filter_fn, found_cb, exhausted_cb)
      if search ~= nil and self._stonehearth_expanded_ended then
         n.late = n.late + 1                -- it ended the search while its callbacks were being added (not seen in game)
         report()
         search:destroy()
         return nil
      end
      return search
   end
   NIS.__init = function(self, ...)
      n.searches = n.searches + 1
      stock_init(self, ...)
      if self._stonehearth_expanded_ended and self._timeout_timer ~= nil then
         n.timers = n.timers + 1            -- stock started the timeout after the search had ended
         report()
         self._timeout_timer:destroy()
         self._timeout_timer = nil
      end
   end
   log('nearby_search_early_finish: on (a nearby-item search that has ended keeps no item search or timeout running)')
end

-- GUARD social_value_missing (error path only) ---------------------------------------------------------------------------
-- catalogue E16 (written from the stock file). Stock conversation_initiate_action.lua:
-- _on_social_attr_changed (33-80) runs from start_thinking (10-20) and again whenever the resource changes; it reads the
-- social_satisfaction expendable resource and compares it with the talk threshold (:44-50) with no nil check. Yet
-- social_component.lua post_activate (34-44) is written for creatures that lack the resource (it only sets up the
-- hourly loss when the value exists), which modded creatures do. For those the comparison (or the missing
-- expendable_resources component) raised on each think. The guard treats them like a creature that is not lonely,
-- which is stock's own outcome when no talk is due: a debug progress line, no think output (cleared if one was set),
-- nothing more. Creatures that have the resource run stock's code unchanged. One log line the first time, then every
-- 100th.
local CONVERSATION_FILE = 'stonehearth/ai/actions/conversation/conversation_initiate_action.lua'

-- D.0 (2026-12-11, the user's rule: ours overtakes the other mod's twin, the other mod's fixes of other bugs keep running): the other mod's fix
-- (v1120_dashguards.lua) is the twin, a wrapper on _on_social_attr_changed. The other mod's fix (v971_lonelyretry.lua, another
-- bug: a citizen already at zero satisfaction never gets stock's retry) wraps the same function first and checks at its
-- install that the slot is stock's; the twin goes over stock's or the twin's. The other mod installs both with and without ACE. So with
-- the other mod ours is put in at the first game loop (the twin always finds stock's at its install), outermost over whatever of these
-- is there: a creature without the resource gets ours, every other call passes on (the twin -> the twin -> stock's).
local function fix_social_value_missing()
   if not config('social_value_missing', true) then
      return 'off (mods.stonehearth_expanded_bugfix.social_value_missing = false)'
   end
   local ok, IC = pcall(radiant.mods.load_script, CONVERSATION_FILE)
   if not ok or type(IC) ~= 'table' then
      return 'InitiateConversation not found'
   end
   local function twin_file(fn)
      return PAIRS.file('social_value_missing', fn) or (PAIRS.holds(fn, 'v971_lonelyretry.lua') and 'v971_lonelyretry.lua') or nil
   end
   local function slot_ok()
      local fn = IC._on_social_attr_changed
      return (same_span(fn, CONVERSATION_FILE, 33, 80) or twin_file(fn) ~= nil) and same_span(IC.start_thinking, CONVERSATION_FILE, 10, 20)
   end
   local function install()
      local inner = IC._on_social_attr_changed
      local n = 0
      IC._on_social_attr_changed = function(self, ai, entity, args)
         local resources = entity:get_component('stonehearth:expendable_resources')
         if resources == nil or resources:get_value('social_satisfaction') == nil then
            -- (a creature with neither social component gets stock's own "dead" answer, before the resource is read)
            if entity:get_component('stonehearth:social') or entity:get_component('stonehearth:animal_social') then
               n = n + 1
               stonehearth_expanded_bugfix._social_value_missing = n                     -- (offline test)
               if n == 1 or n % 100 == 0 then
                  log(string.format('social_value_missing: %s lacks the social_satisfaction resource, so it does not start talks (%d times)',
                        tostring(entity), n))
               end
               ai:set_debug_progress('dead: no social_satisfaction resource.')
               if self._ready then
                  self._ready = false
                  ai:clear_think_output()
               end
               return
            end
         end
         return inner(self, ai, entity, args)                     -- stock's code (or the other mod's wrappers over it), unchanged
      end
      stonehearth_expanded_bugfix._social_attr_wrapper = IC._on_social_attr_changed   -- (offline test)
      local over = twin_file(inner)
      if over then
         log('social_value_missing: ours goes over the other mod\'s _on_social_attr_changed (' .. over
               .. '); creatures with the resource pass on to it')
      end
   end
   -- RC 3: our copy of the stock file has lonely_retry baked into _on_social_attr_changed (patches\smod
   -- ...\conversation_initiate_action.lua :60-64: the zero-satisfaction retry whenever no talk can start) and names that
   -- function in its class when it loads. The two other-mod wrappers the slot check above accepts (one for a creature
   -- without the resource, one for the retry) then only repeat what ours and the baked function do, the retry one a
   -- second time over the baked retry: when they hold the slot at the first game loop, ours goes over the baked function
   -- in their place. Without them ours wraps the baked function at apply, as it wrapped stock's (same lines 33-80).
   local baked = rawget(IC, '_stonehearth_expanded_baked_lonely_retry')
   if PAIRS.installed() then
      return PAIRS.later('social_value_missing', function()
         local current = IC._on_social_attr_changed
         if baked ~= nil and current ~= baked and twin_file(current) ~= nil and same_span(IC.start_thinking, CONVERSATION_FILE, 10, 20) then
            IC._on_social_attr_changed = baked
            install()
            log('social_value_missing: ' .. PAIRS.where(current) .. ' held _on_social_attr_changed over the baked lonely_retry; '
                  .. 'ours wraps the baked function in its place')
            return
         end
         if not slot_ok() then
            return '_on_social_attr_changed / start_thinking held by ' .. PAIRS.where(IC._on_social_attr_changed) .. ' / '
                  .. PAIRS.where(IC.start_thinking) .. ', neither stock nor the other mod\'s fixes: ours stays out'
         end
         install()
      end)
   end
   if not slot_ok() then
      return 'InitiateConversation is not the stock one (' .. CONVERSATION_FILE .. ':10-20, 33-80)'
   end
   install()
end

-- GUARD combat_shuffle_level (on by default, GAMEPLAY) ----------------------------------------------------------------------------
-- catalogue D6 (our words). Stock combat_idle_shuffle_action.lua: between swings a fighter takes a short
-- sidestep. _choose_destination (52-101) tries four directions; _calculate_destination (103-110) asks
-- radiant.terrain.get_standable_point for the nearest standable spot below or above the proposed point, with no limit on
-- the height difference, and run (31-50) walks there straight (go_toward_location, no path search). On a wall, a ledge
-- or a roof edge that spot can be the ground 2+ blocks below, so the fighter steps off. With
-- mods.stonehearth_expanded_bugfix.combat_shuffle_level = true a spot more than 1 block above or below the fighter's own block counts
-- as no spot for that direction (stock's answer when get_standable_point finds none); the other directions are still
-- tried in stock's order. ACE replaces only _no_shuffle in this file. Counted once per real-time minute.
local SHUFFLE_FILE = 'stonehearth/ai/actions/combat/combat_idle_shuffle_action.lua'

local function fix_combat_shuffle_level()
   if config('combat_shuffle_level', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.combat_shuffle_level = false; default true)'
   end
   local ok, CIS = pcall(radiant.mods.require, 'stonehearth.ai.actions.combat.combat_idle_shuffle_action')
   if not ok or type(CIS) ~= 'table' then
      return 'CombatIdleShuffle not found'
   end
   -- best-of-2 (runner 7, item 28 B: the other mod first in a game without ACE, this bug was fixed by neither). The other mod loaded
   -- first: its fix (another bug, v1407_shuffle.lua) wraps _choose_destination and calls stock's body,
   -- which asks _calculate_destination as before, so ours accepts it there; its fix (the twin of this fix,
   -- v180_ledgeshuffle.lua; the other mod skips it itself when its fix went first) wraps _calculate_destination with the same
   -- rule for player units only, so ours goes over it: every spot the twin turns down ours turns down too, so the answer is
   -- ours. (Ours first: the twin's pin on _calculate_destination skips it; the twin's pin on _choose_destination still holds.)
   local over_v180 = PAIRS.holds(CIS._calculate_destination, 'v180_ledgeshuffle.lua')
   local with_v1407 = PAIRS.holds(CIS._choose_destination, 'v1407_shuffle.lua')
   if not (over_v180 or same_span(CIS._calculate_destination, SHUFFLE_FILE, 103, 110))
         or not (with_v1407 or same_span(CIS._choose_destination, SHUFFLE_FILE, 52, 101)) then
      return 'CombatIdleShuffle is not the stock one (' .. SHUFFLE_FILE .. ':52-110)'
   end
   if over_v180 or with_v1407 then
      log('combat_shuffle_level: on (another mod loaded first: ' .. (over_v180 and 'ours goes over the other mod\'s fix (v180_ledgeshuffle.lua), whose turned-down spots ours turns down too' or 'the other mod\'s fix is not in _calculate_destination') ..
            (with_v1407 and '; _choose_destination is the other mod\'s pass-through (v1407_shuffle.lua, another bug), which calls stock\'s body)' or ')'))
   end
   local stock_calc = CIS._calculate_destination
   local n = { spots = 0, refused = 0 }
   stonehearth_expanded_bugfix._combat_shuffle_level = n                          -- (offline test)
   local report = every_minute('combat_shuffle_level', function()
      return string.format('%d sidestep spots so far; %d of them more than 1 block up or down were not used (stock: the fighter steps off)',
            n.spots, n.refused)
   end)
   CIS._calculate_destination = function(self, entity, start_location, direction, angle, distance)
      local dest = stock_calc(self, entity, start_location, direction, angle, distance)
      if dest ~= nil then
         n.spots = n.spots + 1
         local mob = entity:get_component('mob')
         local here = mob and mob:get_world_grid_location()
         if here ~= nil and math.abs(dest.y - here.y) > 1 then
            n.refused = n.refused + 1
            report()
            return nil
         end
      end
      return dest
   end
   log('combat_shuffle_level: on (a sidestep between swings stays within 1 block of height)')
end

-- GUARD combat_keep_backpack (on by default, GAMEPLAY) ----------------------------------------------------------------------------
-- catalogue D6 (our words; the path is our reading of the stock / ACE files, not seen in a log). A fighter
-- whose target it cannot reach right now falls back to lower activities: its job's patrol (stock and ACE patrol_action.lua
-- start with stonehearth:drop_backpack_contents_on_ground) or idle (drop_carrying_when_idle_action.lua start_thinking
-- 17-28 offers itself whenever the backpack holds anything). Stock drop_backpack_contents_on_ground_action.lua run (7-28)
-- then walks around and drops the backpack's items one by one, in the middle of the fight. With
-- mods.stonehearth_expanded_bugfix.combat_keep_backpack = true, while the unit has a live primary target (its combat state) the
-- backpack stays packed: the drop action only does its first step (stock's drop of a carried item), and the idle drop no
-- longer offers itself for a backpack alone (a carried item still counts, as stock). Once the fight is over (no primary
-- target), stock's drops happen as before. ACE replaces only DropCarryingWhenIdle:run. Counted once per real-time minute.
local BACKPACK_DROP_FILE = 'stonehearth/ai/actions/drop_backpack_contents_on_ground_action.lua'
local IDLE_DROP_FILE = 'stonehearth/ai/actions/drop_carrying_when_idle_action.lua'

local function fix_combat_keep_backpack()
   local other_early = PAIRS.early('combat_keep_backpack')
   if other_early then
      return other_early
   end
   if config('combat_keep_backpack', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.combat_keep_backpack = false; default true)'
   end
   local ok1, DBC = pcall(radiant.mods.require, 'stonehearth.ai.actions.drop_backpack_contents_on_ground_action')
   local ok2, DCI = pcall(radiant.mods.require, 'stonehearth.ai.actions.drop_carrying_when_idle_action')
   if not ok1 or type(DBC) ~= 'table' or not ok2 or type(DCI) ~= 'table' then
      return 'DropBackpackContentsOnGround / DropCarryingWhenIdle not found'
   end
   -- (backpack_to_storage's wrapper of the stock run, when stonehearth_expanded_ace PATCH 113 installed it first)
   local bts = rawget(stonehearth_expanded_bugfix, '_backpack_to_storage')
   local bts_run = type(bts) == 'table' and type(bts.installed) == 'table' and bts.installed.run or nil
   if (not same_span(DBC.run, BACKPACK_DROP_FILE, 7, 28) and not (bts_run ~= nil and DBC.run == bts_run))
         or not same_span(DCI.start_thinking, IDLE_DROP_FILE, 17, 28) then
      return 'the backpack drop actions are not the stock ones (' .. BACKPACK_DROP_FILE .. ':7-28, ' .. IDLE_DROP_FILE .. ':17-28)'
   end
   local stock_run, stock_think = DBC.run, DCI.start_thinking
   local n = { drops_kept = 0, idles_kept = 0 }
   stonehearth_expanded_bugfix._combat_keep_backpack = n                          -- (offline test)
   local report = every_minute('combat_keep_backpack', function()
      return string.format('backpacks kept packed during a fight: %d drop actions, %d idle offers (stock: emptied on the ground)',
            n.drops_kept, n.idles_kept)
   end)
   local function fighting(entity)
      local okt, target = pcall(stonehearth.combat.get_primary_target, stonehearth.combat, entity)
      return okt and target ~= nil and target:is_valid()
   end
   local function packed(entity)
      local backpack = entity:get_component('stonehearth:storage')
      return backpack ~= nil and not backpack:is_empty()
   end
   DBC.run = function(self, ai, entity, args)
      if packed(entity) and fighting(entity) then
         if bts_run ~= nil and stock_run == bts_run and type(args) == 'table' and args[bts.ARG] ~= nil and bts.on() then
            return stock_run(self, ai, entity, args)             -- (a marked caller: backpack_to_storage keeps it packed too
         end                                                     -- and puts the hands into it)
         n.drops_kept = n.drops_kept + 1
         report()
         ai:execute('stonehearth:drop_carrying_now')              -- stock's first step (:9); the backpack stays as it is
         return
      end
      return stock_run(self, ai, entity, args)
   end
   stonehearth_expanded_bugfix._combat_keep_backpack_run = DBC.run                -- (backpack_to_storage accepts this wrapper)
   DCI.start_thinking = function(self, ai, entity, args)
      if args and not args.hold_position and not ai.CURRENT.carrying and packed(entity) and fighting(entity) then
         n.idles_kept = n.idles_kept + 1
         report()
         return                                                   -- stock's answer for an empty backpack
      end
      return stock_think(self, ai, entity, args)
   end
   stonehearth_expanded_bugfix._combat_keep_backpack_think = DCI.start_thinking   -- (backpack_to_storage accepts this wrapper)
   log('combat_keep_backpack: on (a unit with a live target does not empty its backpack on the ground)')
end

-- GUARD panic_second_threat (on by default, GAMEPLAY) -----------------------------------------------------------------------------
-- catalogue D7 (our words). Stock panic_dispatcher.lua runs panic_watcher (its threat = the combat
-- state's panicking_from), the flight from that threat, then stop_panicking_action.lua run (7-9), which sets
-- panicking_from to nil whatever it is by then. A second attacker that hits the citizen during the flight replaces
-- panicking_from (combat_panic_observer.lua _on_battery 52-80; the dispatcher's abort filter only stops the flight when
-- the threat is gone, not when it changes), and the end of the first flight erases it: the citizen walks back towards
-- the attacker it was just fleeing from. With mods.stonehearth_expanded_bugfix.panic_second_threat = true the watcher's threat is
-- remembered per entity (_set_panicking 55-61), and stop_panicking clears panicking_from only if it is still that threat
-- (or gone); a newer valid threat stays, and the dispatcher's next think flees from it. ACE replaces none of these files.
-- Counted once per real-time minute.
local PANIC_WATCH_FILE = 'stonehearth/ai/actions/combat/panic_watcher_action.lua'
local STOP_PANIC_FILE = 'stonehearth/ai/actions/combat/stop_panicking_action.lua'

local function fix_panic_second_threat()
   if config('panic_second_threat', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.panic_second_threat = false; default true)'
   end
   local ok1, PW = pcall(radiant.mods.require, 'stonehearth.ai.actions.combat.panic_watcher_action')
   local ok2, SP = pcall(radiant.mods.require, 'stonehearth.ai.actions.combat.stop_panicking_action')
   if not ok1 or type(PW) ~= 'table' or not ok2 or type(SP) ~= 'table' then
      return 'PanicWatcher / StopPanicking not found'
   end
   local twin_why = PAIRS.pair('panic_second_threat', PW._set_panicking, SP.run)
   if twin_why then
      return twin_why
   end
   if not same_span(PW._set_panicking, PANIC_WATCH_FILE, 55, 61) or not same_span(SP.run, STOP_PANIC_FILE, 7, 9) then
      return 'the panic actions are not the stock ones (' .. PANIC_WATCH_FILE .. ':55-61, ' .. STOP_PANIC_FILE .. ':7-9)'
   end
   local stock_set, stock_stop = PW._set_panicking, SP.run
   local fled_from = {}                     -- entity id -> id of the threat its current flight started from
   local n = { stops = 0, kept = 0 }
   stonehearth_expanded_bugfix._panic_second_threat = n                           -- (offline test)
   local report = every_minute('panic_second_threat', function()
      return string.format('%d flights ended; at %d of them a newer attacker was kept as the threat (stock: forgotten)', n.stops, n.kept)
   end)
   PW._set_panicking = function(self, threat)
      local okid, eid = pcall(function() return self._entity:get_id() end)
      local oktid, tid = pcall(function() return threat:get_id() end)
      if okid and oktid then
         fled_from[eid] = tid
      end
      return stock_set(self, threat)
   end
   SP.run = function(self, ai, entity, args)
      n.stops = n.stops + 1
      local eid = entity:get_id()
      local began = fled_from[eid]
      fled_from[eid] = nil
      if began ~= nil then
         local now = stonehearth.combat:get_panicking_from(entity)
         if now ~= nil and now:is_valid() and now:get_id() ~= began then
            n.kept = n.kept + 1
            report()
            return                                                -- the newer threat stays; the next think flees from it
         end
      end
      return stock_stop(self, ai, entity, args)
   end
   log('panic_second_threat: on (a flight that ends keeps an attacker that came during it as the threat)')
end

-- GUARD permit_earliest_expiry (on by default, GAMEPLAY: timing) --------------------------------------------------------------------
-- catalogue E7 (our words). Stock worker_permit_manager.lua (mining zones, fabricators, building chunks):
-- a project with all its worker permits taken keeps a released permit for 4 real seconds (end_working 112-133), and
-- _start_expire_timer (142-160) sets ONE timer for the LONGEST remaining time of the released permits (math.max), so with
-- several released permits the project stays "full" until the last of them runs out, though a place was free since the
-- first. The timer's own check (_expire_work_permits 27-54) also needs expire_time < now, so a permit that ends exactly
-- at the timer's moment is not counted yet. With mods.stonehearth_expanded_bugfix.permit_earliest_expiry = true the timer is set for the
-- EARLIEST remaining time (plus 1 game second, so that permit has ended when it fires) and, if the project is still full
-- when it fires, set again for the next one. Permits, their 4 s grace and the reconsider of the project are stock's.
-- Counted once per real-time minute.
local PERMIT_FILE = 'stonehearth/lib/worker/worker_permit_manager.lua'
local PERMIT_STEP_S = 1

-- D.0 (2026-12-11, the user's rule: ours overtakes the other mod's twin, the other mod's fixes of other bugs keep running): the other mod installs two
-- fixes here, in games with ACE only. Its fix (v973_permitearly.lua) is the twin: it replaces _start_expire_timer with
-- an earliest-deadline one. Its fix (v622_permitwake.lua) fixes OTHER bugs (a full project's query that stops the
-- timer without setting it again; a permit that ends exactly at the timer's moment): it wraps is_work_available /
-- begin_working / _expire_work_permits, and at its install it checks that _start_expire_timer is still stock's. So
-- there ours is never put in at apply (that would make the twin skip): at the first game loop, after the other mod's install in either
-- load order, ours takes _start_expire_timer (stock's or the twin's; ours never calls the one it replaces) and accepts
-- 's _expire_work_permits, which our timer then calls as stock's (the twin sets its timer again through
-- self:_start_expire_timer, so that is ours too).
local function fix_permit_earliest_expiry()
   if config('permit_earliest_expiry', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.permit_earliest_expiry = false; default true)'
   end
   local ok, WPM = pcall(radiant.mods.require, 'stonehearth.lib.worker.worker_permit_manager')
   if not ok or type(WPM) ~= 'table' then
      return 'WorkerPermitManager not found'
   end
   -- RC 3: our copy of the stock file has permit_wake baked in (patches\smod ...\worker_permit_manager.lua :29, :36, :52,
   -- :143, :150; switch mods.stonehearth.stonehearth_expanded_permit_wake): the timer for the EARLIEST released permit, a
   -- permit ending right at the timer's moment released, and the timer set again whenever a sweep leaves the project
   -- full. That covers this fix, and this one would replace the baked _start_expire_timer, so it stands down when the
   -- file marks its class.
   if rawget(WPM, '_stonehearth_expanded_baked_permit_wake') ~= nil then
      return 'stands down: baked into the stock file (' .. PERMIT_FILE .. ':143-150, switch mods.stonehearth.stonehearth_expanded_permit_wake)'
   end
   local function others_ok()
      return (same_span(WPM._expire_work_permits, PERMIT_FILE, 27, 54) or PAIRS.holds(WPM._expire_work_permits, 'v622_permitwake.lua'))
            and same_span(WPM.end_working, PERMIT_FILE, 112, 133)
   end
   local n = { timers = 0, sooner = 0, rearmed = 0 }
   local report
   local start_timer
   start_timer = function(self)
      assert(not self._expire_timer)                               -- (stock's first line)
      local now = stonehearth.calendar:get_elapsed_time()
      local first, last
      for _, permit in pairs(self._work_permits) do
         local t = permit.expire_time
         if t and t >= now then                                 -- (also one ending right now: stock skips it)
            local d = t - now
            if first == nil or d < first then first = d end
            if last == nil or d > last then last = d end
         end
      end
      if first ~= nil then
         n.timers = n.timers + 1
         if last > first then
            n.sooner = n.sooner + 1
            report()
         end
         self._expire_timer = stonehearth.calendar:set_timer('worker permit expire', first + PERMIT_STEP_S, function()
               local valid = self:_expire_work_permits()           -- stops this timer first, as in stock
               if valid == self._max_workers and not self._expire_timer then
                  n.rearmed = n.rearmed + 1
                  start_timer(self)                               -- still full: wait for the next released permit
               end
            end)
      end
   end
   local function install()
      stonehearth_expanded_bugfix._permit_earliest_expiry = n                     -- (offline test)
      report = every_minute('permit_earliest_expiry', function()
         return string.format('%d permit timers; %d of them fire before the last released permit ends (stock: at the last), %d set again for the next one',
               n.timers, n.sooner, n.rearmed)
      end)
      WPM._start_expire_timer = start_timer
      log('permit_earliest_expiry: on (a full work project frees a place when the first released permit ends)')
   end
   if PAIRS.installed() and PAIRS.ace() then
      return PAIRS.later('permit_earliest_expiry', function()
         local took = PAIRS.file('permit_earliest_expiry', WPM._start_expire_timer)
         if not took and not same_span(WPM._start_expire_timer, PERMIT_FILE, 142, 160) then
            return '_start_expire_timer is held by ' .. PAIRS.where(WPM._start_expire_timer) .. ', neither stock nor the other mod\'s fix: ours stays out'
         end
         if not others_ok() then
            return 'WorkerPermitManager _expire_work_permits / end_working are not the stock ones (nor the other mod\'s sweep)'
         end
         install()
         if took then
            log('permit_earliest_expiry: took WorkerPermitManager:_start_expire_timer from the other mod\'s fix (' .. took
                  .. '); ours replaces stock\'s whole')
         end
      end)
   end
   if not same_span(WPM._start_expire_timer, PERMIT_FILE, 142, 160) or not others_ok() then
      return 'WorkerPermitManager is not the stock one (' .. PERMIT_FILE .. ':27-54, 112-160)'
   end
   install()
end

-- GUARD safety_point_shared (on by default, GAMEPLAY) -------------------------------------------------------------------------------
-- catalogue E9 (our words). Stock run_to_safety_action.lua (town alarm): the search for a safety point
-- (step 2, find_path_to_entity_type, 52-56) leaves ignore_leases at its default false, so a banner that any hearthling has
-- reserved is invisible to all the others; with no point found the run-to-safety choice never gets ready and the citizen
-- stands in combat stance instead (stand-ground). Many citizens may use one safety point at once (the town binds each to
-- it, no reservation is taken), so the reservation says nothing about the point. With
-- mods.stonehearth_expanded_bugfix.safety_point_shared = true the search also accepts a reserved safety point. Counted (runs to a point
-- that another holds a reservation on) once per real-time minute.
local SAFETY_FILE = 'stonehearth/ai/actions/town_alert/run_to_safety_action.lua'

local function fix_safety_point_shared()
   if config('safety_point_shared', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.safety_point_shared = false; default true)'
   end
   local ok, factory = pcall(radiant.mods.load_script, SAFETY_FILE)
   if not ok or type(factory) ~= 'table' or type(factory._activity_sequence) ~= 'table' or type(factory._base_action) ~= 'table' then
      return 'RunToSafety not found'
   end
   local RTS = factory._base_action
   local twin_why = PAIRS.pair('safety_point_shared', RTS.start)
   if twin_why then
      return twin_why
   end
   if not same_span(RTS.start_thinking, SAFETY_FILE, 10, 31) or not same_span(RTS.start, SAFETY_FILE, 33, 37) then
      return 'RunToSafety is not the stock one (' .. SAFETY_FILE .. ':10-37)'
   end
   local step
   for _, activity in ipairs(factory._activity_sequence) do
      if activity.name == 'stonehearth:find_path_to_entity_type' and type(activity.args) == 'table'
            and activity.args.description == 'find a safety point to run to' then
         step = activity
         break
      end
   end
   if step == nil or step.args.ignore_leases ~= nil then
      return 'the safety point search is not the stock one (' .. SAFETY_FILE .. ':52-56)'
   end
   step.args.ignore_leases = true
   local n = { runs = 0, reserved = 0 }
   stonehearth_expanded_bugfix._safety_point_shared = n                           -- (offline test)
   local report = every_minute('safety_point_shared', function()
      return string.format('%d runs to a safety point; %d of them to a point someone else had reserved (stock: not found)', n.runs, n.reserved)
   end)
   local stock_start = RTS.start
   RTS.start = function(self, ai, entity, args)
      n.runs = n.runs + 1
      local point = self._safety_point
      local okl, free = pcall(stonehearth.ai.can_acquire_ai_lease, stonehearth.ai, point, entity)
      if okl and free == false then
         n.reserved = n.reserved + 1
         report()
      end
      return stock_start(self, ai, entity, args)
   end
   log('safety_point_shared: on (a reserved safety point is still found by the town alarm)')
end

-- GUARD talk_under_orders (on by default, GAMEPLAY) ---------------------------------------------------------------------------------
-- catalogue E10 (our words). Stock lets a unit that has a player combat order chat like anyone else.
-- Whether a unit can be talked to is decided by ConversationComponent:is_available (conversation_component.lua:130-143):
-- not in a talk already, not carrying anything, and busy with one of the interruptable activities; a combat order is not
-- looked at. The unit that starts a talk is not checked at all. So a soldier told to hold a spot, defend or attack (by
-- its own order or its party's) wanders off for a chat, or a citizen walks up and pulls it into one. With
-- mods.stonehearth_expanded_bugfix.talk_under_orders = true both sides consult combat_server_commands: a unit with a
-- current order (its own or its party's) answers is_available with false, and ConversationService:can_talk_to_entity
-- (conversation_service.lua:92-119) answers false when the unit asking has one; otherwise stock answers. That second
-- check is the one the social component runs over its candidate partners (social_component.lua:131) and the one
-- InitiateConversation:run makes before the talk begins (conversation_initiate_action.lua:83-87), so such a unit neither
-- picks a partner nor begins a talk it had lined up (run aborts, stock's own way out when a partner is no longer free).
-- Once the order is cleared, stock's answers come back. Counted once per real-time minute.
-- Since 2026-12-12 (D.0) the starter's check sits on can_talk_to_entity (before: a wrapper on the talk action's
-- _on_social_attr_changed, the slot social_value_missing and the other mod's fixes use). With the other mod installed it is decided
-- at the first game loop: the other mod's fix (a wrapper on can_talk_to_entity, single player only) is taken out of the slot and
-- ours wraps stock's, captured when this file loaded (before any mod's install; TUO.STOCK below).
local TUO = { COMP_FILE = 'stonehearth/components/conversation/conversation_component.lua',
              FILE = 'stonehearth/services/server/conversation/conversation_service.lua',
              PATH = 'stonehearth.services.server.conversation.conversation_service', STOCK = nil }   -- (STOCK: captured at file load)
do
   local ok, CS = pcall(function() return radiant.mods.require(TUO.PATH) end)   -- (never raises at file load)
   if ok and type(CS) == 'table' and same_span(CS.can_talk_to_entity, TUO.FILE, 92, 119) then
      TUO.STOCK = CS.can_talk_to_entity
   end
end
function TUO.install(CC, CS, stock_can_talk)
   local n = { refused = 0, held = 0 }
   stonehearth_expanded_bugfix._talk_under_orders = n                             -- (offline test)
   local report = every_minute('talk_under_orders', function()
      return string.format('talks refused for units under a combat order: %d as a partner, %d as the one starting it', n.refused, n.held)
   end)
   local function under_orders(entity)
      local cscs = stonehearth.combat_server_commands
      if cscs == nil or entity == nil or not entity:is_valid() then
         return false
      end
      local okc, individual, party = pcall(cscs.get_current_commands, cscs, entity)
      return okc and (individual ~= nil or party ~= nil)
   end
   local stock_available = CC.is_available
   CC.is_available = function(self)
      if under_orders(self._entity) then
         n.refused = n.refused + 1
         report()
         return false
      end
      return stock_available(self)
   end
   CS.can_talk_to_entity = function(self, entity, target)
      if target ~= nil and target:is_valid() and under_orders(entity) then   -- (no valid target: stock's nil answer)
         n.held = n.held + 1
         report()
         return false
      end
      return stock_can_talk(self, entity, target)
   end
   log('talk_under_orders: on (a unit under a player combat order neither starts nor joins talks)')
end
function TUO.decide(CC, CS)             -- with the other mod, at the first game loop
   if not same_span(CC.is_available, TUO.COMP_FILE, 130, 143) then
      return 'ConversationComponent:is_available is held by ' .. PAIRS.where(CC.is_available) .. ', not the stock one: ours stays out'
   end
   local current = CS.can_talk_to_entity
   if same_span(current, TUO.FILE, 92, 119) then
      return TUO.install(CC, CS, current)    -- The other mod's fix off or skipped: stock holds the slot
   end
   local file = PAIRS.file('talk_under_orders', current)
   if file == nil then
      return 'can_talk_to_entity is held by ' .. PAIRS.where(current) .. ', neither stock nor the other mod\'s fix: ours stays out'
   end
   if TUO.STOCK == nil then
      return 'the other mod\'s fix holds can_talk_to_entity and the stock one was not captured at load: the other mod\'s fix fixes this bug in this game'
   end
   TUO.install(CC, CS, TUO.STOCK)
   log(string.format('talk_under_orders: took can_talk_to_entity from the other mod\'s fix (%s); ours wraps the stock one', file))
end
local function fix_talk_under_orders()
   if config('talk_under_orders', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.talk_under_orders = false; default true)'
   end
   local ok1, CC = pcall(radiant.mods.require, 'stonehearth.components.conversation.conversation_component')
   local ok2, CS = pcall(radiant.mods.require, TUO.PATH)
   if not ok1 or type(CC) ~= 'table' or not ok2 or type(CS) ~= 'table' then
      return 'ConversationComponent / ConversationService not found'
   end
   if PAIRS.installed() then
      return PAIRS.later('talk_under_orders', function() return TUO.decide(CC, CS) end)
   end
   if not same_span(CC.is_available, TUO.COMP_FILE, 130, 143) or not same_span(CS.can_talk_to_entity, TUO.FILE, 92, 119) then
      return 'the conversation code is not the stock one (' .. TUO.COMP_FILE .. ':130-143, ' .. TUO.FILE .. ':92-119)'
   end
   return TUO.install(CC, CS, CS.can_talk_to_entity)
end

-- GUARD opinion_keep_extreme (on by default, GAMEPLAY) ------------------------------------------------------------------------------
-- catalogue E11 (our words). Stock opinionated_trait.lua post_activate (12-17) hands the subject matter
-- component the method _get_extreme_sentiment (26-37) as a plain function; subject_matter_component.lua
-- _transform_sentiment calls it as fn(sentiment), so inside it the sentiment arrives as `self` and `sentiment` is nil. The
-- "already extreme?" test then always fails and every new or refreshed opinion is re-rolled to the top or the bottom at
-- random: an Opinionated hearthling's strong like can turn into a strong dislike each time the subject comes up again.
-- With mods.stonehearth_expanded_bugfix.opinion_keep_extreme = true the function also takes that call form, so an opinion at either end
-- stays where it is and only the ones in between are pushed to an end at random (the trait's own rule). Saves keep their
-- opinions; only later updates differ. Counted once per real-time minute.
local OPINION_FILE = 'stonehearth/data/traits/opinionated/opinionated_trait.lua'

local function fix_opinion_keep_extreme()
   if config('opinion_keep_extreme', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.opinion_keep_extreme = false; default true)'
   end
   local ok, OT = pcall(radiant.mods.require, 'stonehearth.data.traits.opinionated.opinionated_trait')
   if not ok or type(OT) ~= 'table' then
      return 'OpinionatedTrait not found'
   end
   local twin_why = PAIRS.pair('opinion_keep_extreme', OT._get_extreme_sentiment)
   if twin_why then
      return twin_why
   end
   if not same_span(OT._get_extreme_sentiment, OPINION_FILE, 26, 37) or not same_span(OT.post_activate, OPINION_FILE, 12, 17) then
      return 'OpinionatedTrait is not the stock one (' .. OPINION_FILE .. ':12-17, 26-37)'
   end
   local sentiment = stonehearth.constants and stonehearth.constants.sentiment
   if type(sentiment) ~= 'table' or sentiment.MAX == nil or sentiment.MIN == nil then
      return 'stonehearth.constants.sentiment not found'
   end
   local stock_fn = OT._get_extreme_sentiment
   local n = { calls = 0, kept = 0 }
   stonehearth_expanded_bugfix._opinion_keep_extreme = n                          -- (offline test)
   local report = every_minute('opinion_keep_extreme', function()
      return string.format('%d Opinionated sentiment updates; %d of them kept an opinion at its end (stock: re-rolled at random)', n.calls, n.kept)
   end)
   OT._get_extreme_sentiment = function(a, b)
      if b == nil and type(a) ~= 'table' then                     -- the subject matter's fn(sentiment) call
         n.calls = n.calls + 1
         if a == sentiment.MAX or a == sentiment.MIN then
            n.kept = n.kept + 1
            report()
         end
         return stock_fn(nil, a)
      end
      return stock_fn(a, b)                                       -- a method call: stock's arguments
   end
   log('opinion_keep_extreme: on (an Opinionated hearthling keeps its strong opinions)')
end

-- GUARD nearby_items_early_end (error path) ---------------------------------------------------------------------------------
-- catalogue C11 (our words). Stock get_nearby_items_action.lua (used by ACE's input-bin fill and by
-- stock): start_thinking (31-66) registers a ground item search and only then stores its handle; when the item finder
-- already has the same search running (same place, filter and options: item_finder.lua:17-39), registering replays its
-- found items and, if it ran out already, its exhausted callback, synchronously (item_search.lua:58-88). If the replayed
-- items reach the limit (16), _done_searching (121-129) publishes the result and _cleanup (135-150) sets _results and the
-- other fields to nil while the search is still being registered; the replayed exhausted callback then reaches
-- _exhausted_ground_item_finder (68-88), which reads #self._results: script error. The registration is cut off before
-- it returns its handle, so the action's callbacks stay on the shared search for good (nothing can remove them). Now that
-- callback does nothing once the search has ended (stock's own _done_searching also does nothing a second time); the
-- registration returns, its handle is stored and stop_thinking's _cleanup removes the callbacks as for any search. Also
-- guarded, though stock never reaches it after an end (the shared search counts an ended caller as served): _add_result
-- after the end answers "done" instead of inserting into nil. On unless mods.stonehearth_expanded_bugfix.nearby_items_early_end = false.
-- ACE replaces only _consider_storage in this file.
local NEARBY_ITEMS_FILE = 'stonehearth/ai/actions/get_nearby_items_action.lua'

local function fix_nearby_items_early_end()
   local other_early = PAIRS.early('nearby_items_early_end')
   if other_early then
      return other_early
   end
   if not config('nearby_items_early_end', true) then
      return 'off (mods.stonehearth_expanded_bugfix.nearby_items_early_end = false)'
   end
   local ok, GNI = pcall(radiant.mods.require, 'stonehearth.ai.actions.get_nearby_items_action')
   if not ok or type(GNI) ~= 'table' then
      return 'GetNearbyItems not found'
   end
   if not same_span(GNI.start_thinking, NEARBY_ITEMS_FILE, 31, 66) or not same_span(GNI._exhausted_ground_item_finder, NEARBY_ITEMS_FILE, 68, 88)
         or not same_span(GNI._add_result, NEARBY_ITEMS_FILE, 90, 104) or not same_span(GNI._done_searching, NEARBY_ITEMS_FILE, 121, 129)
         or not same_span(GNI._cleanup, NEARBY_ITEMS_FILE, 135, 150) then
      return 'GetNearbyItems is not the stock one (' .. NEARBY_ITEMS_FILE .. ':31-150)'
   end
   local stock_exhausted, stock_add = GNI._exhausted_ground_item_finder, GNI._add_result
   local n = { guarded = 0 }
   stonehearth_expanded_bugfix._nearby_items_early_end = n                        -- (offline test)
   local function note(what)
      n.guarded = n.guarded + 1
      if n.guarded == 1 or n.guarded % 100 == 0 then
         log(string.format('nearby_items_early_end: a nearby-item search got a callback (%s) after it had ended; ignored (%d times; stock: script error)',
               what, n.guarded))
      end
   end
   GNI._exhausted_ground_item_finder = function(self)
      if rawget(self, '_results') == nil then
         note('ran out')
         return
      end
      return stock_exhausted(self)
   end
   GNI._add_result = function(self, item, location)
      if rawget(self, '_results') == nil then
         note('found')
         return true
      end
      return stock_add(self, item, location)
   end
end

-- GUARD jungle_day_restore (on by default, GAMEPLAY: crops no longer speed up again on each load) -------------------------------
-- Dev-comment #6 (docs\dev_comment_bugs.md). Stock data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua:3-13
-- JungleDayBuffScript:on_buff_added divides the current weather state's _sv.plant_growth_time_multiplier by 3 (the
-- developers' "really, really terrible hack"). The buff is persistent. On load, Buff:restore sets buff._is_restore
-- (buff.lua:52), and post_activate -> _create_buff -> _create_script_controller calls on_buff_added again
-- (buff.lua:93-110, 303-311). The weather state saved the divided value and does not re-read it on restore
-- (weather_state.lua; ACE's restore only reloads its own values). So every load during a Jungle Day divided by 3 again:
-- crops grew 3x, 9x, 27x faster until the next weather change. Now, on a restore (buff._is_restore set by stock), the
-- divide is skipped, because the saved multiplier already holds it; the growth-rate event is still sent as stock does.
-- A first add runs stock's function unchanged. ACE (Workshop 0.9.6.21b) changes none of this (it wraps _create_buff and
-- calls stock first). Saves: nothing is written; a save that already holds a compounded value keeps it until the next
-- weather change, which makes a new weather state from its JSON (weather_state.lua:50). Jungle Day picked two days in a
-- row only renews the buff (repeat_add_action renew_duration), so the second day's new weather gets no divide: that is
-- jungle_day_repeat (below, its own switch).
-- With the other mod (our notes, best-of-3; ace row in PAIRS): the other mod's fix (ACE games; v369_sproutingowner.lua) is
-- the better fix of this bug: it never touches the weather's saved multiplier, keeps one 3x bonus per player in ACE's
-- growth getter for as long as the Jungle Day buff lives (also across a weather change, which ours leaves to
-- jungle_day_repeat / ACE PATCH 70) and takes a Jungle Day over only while the jungle script's on_buff_added is the stock
-- one. So in a game with ACE and the other mod ours stands down (in either load order: ours is applied at required_loaded, the other mod's
-- global is there by then), the twin takes every Jungle Day over, and the first game loop logs whether the twin holds Buff's
-- script controller. ACE PATCH 70 stands down with the other mod too (else the renewed day's weather would get our divide on top of
-- 's bonus). Without ACE the other mod has no fix of this bug: ours applies as always.
-- Since 2026-12-12, in ACE games with stonehearth_expanded_ace loaded and its PATCH 216 (jungle_day_bonus) switched on
-- (mods.stonehearth.stonehearth_expanded_jungle_day_bonus, default 1), this stands down for that patch, with and without
-- the other mod: it keeps Jungle Day's 3x in ACE's growth getter while the buff lives and never touches the weather (restores
-- included). Decided by the switch, so in either apply order; if this applied first anyway, PATCH 216 replaces this
-- wrapper (stonehearth_expanded_bugfix._jungle_day_restore_fn).
local JUNGLE_FILE = 'stonehearth/data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua'

function PAIRS.jungle_bonus_in_ace()           -- the reason to stand down for stonehearth_expanded_ace PATCH 216, or nil
   if not PAIRS.ace() then
      return nil
   end
   local listed = rawget(_G, 'stonehearth_expanded_ace') ~= nil
   if not listed then
      local ok, mods = pcall(function() return radiant.resources.get_mod_list() end)
      if ok and type(mods) == 'table' then
         for _, name in ipairs(mods) do
            if name == 'stonehearth_expanded_ace' then
               listed = true
            end
         end
      end
   end
   if not listed then
      return nil
   end
   if config('mods.stonehearth.stonehearth_expanded_jungle_day_bonus', true) ~= true then
      return nil                                                    -- PATCH 216 switched off: as before (the one switch rule)
   end
   return 'ACE is installed (stonehearth_expanded_ace PATCH 216 jungle_day_bonus keeps Jungle Day\'s 3x in ACE\'s growth getter; restores included)'
end

local function fix_jungle_day_restore()
   local ace216 = PAIRS.jungle_bonus_in_ace()
   if ace216 then
      return ace216
   end
   local other_early = PAIRS.early('jungle_day_restore')
   if other_early then
      return other_early
   end
   if config('jungle_day_restore', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.jungle_day_restore = false; default true)'
   end
   local ok, J = pcall(radiant.mods.load_script, JUNGLE_FILE)
   if not ok or type(J) ~= 'table' then
      return 'JungleDayBuffScript not found'
   end
   if not same_span(J.on_buff_added, JUNGLE_FILE, 3, 13) then
      return 'JungleDayBuffScript is not the stock one (' .. JUNGLE_FILE .. ':3-13)'
   end
   local stock_added = J.on_buff_added
   local n = 0
   local function on_buff_added(self, entity, buff)
      if buff == nil or not buff._is_restore then
         return stock_added(self, entity, buff)                    -- first add: stock's code, unchanged
      end
      -- restore: stock lines 4-12 without the divide (the weather state saved the divided value)
      local weather = stonehearth.weather:get_current_weather()
      if weather then
         n = n + 1
         stonehearth_expanded_bugfix._jungle_day_restore = n                        -- (offline test)
         if n == 1 or n % 100 == 0 then
            log(string.format('jungle_day_restore: Jungle Day restored on load; crop growth multiplier kept at %s instead of divided by 3 again (%d times)',
                  tostring(weather._sv.plant_growth_time_multiplier), n))
         end
         radiant.events.trigger(radiant, 'stonehearth:growth_rate_may_have_changed')
      end
   end
   J.on_buff_added = on_buff_added
   stonehearth_expanded_bugfix._jungle_day_restore_fn = on_buff_added     -- (stonehearth_expanded_ace PATCH 216 replaces it)
end

-- GUARD jungle_day_repeat (on by default, GAMEPLAY: a Jungle Day picked again the next day speeds that day's crops too) --------
-- Decision 17 (docs\decisions_pending.md; the follow-up of dev-comment #6). The Cheer hearth adds one deity buff each day
-- at 06:00 (cheer_town_bonus.lua:7, 27-42); the weather switches to a new weather state at 04:30 (weather_service.lua:8,
-- 146-160), whose crop growth multiplier comes fresh from its weather JSON (weather_state.lua:50). Jungle Day (24h,
-- persistent, "repeat_add_action": "renew_duration") divides the current weather's crop growth time by 3 when it is
-- added (jungle_day_buff.lua:3-13). Picked again the next morning while the first one still runs, stock's
-- Buff:on_repeat_add (buff.lua:183-211) only renews the timer and returns (a script's on_repeat_add is never reached for
-- renew_duration), so the second day's new weather keeps x1: no crop bonus that day. Now, with
-- mods.stonehearth_expanded_bugfix.jungle_day_repeat = true, after stock's renew of the Jungle Day buff the current weather gets
-- stock's divide (lines 4-11, with its growth-rate event), but only while its multiplier is still its weather JSON's own
-- value (a missing one counts as 1, as in stock). A weather state that already holds the divide (the first add, a
-- restore without jungle_day_restore, a renew on the same weather) is left alone, so it never goes to 9x; a load
-- renews nothing (Buff:restore / post_activate), so this adds nothing on a load, and with jungle_day_restore on a load
-- keeps the 3x on either day. Any other buff: stock unchanged. Saves: the divided multiplier is in the weather state, as
-- stock's own divide is. Stock games only: in an ACE game Buff:on_repeat_add is ACE's (ace_buff.lua:264-309, the same
-- early return for renew_duration) and stonehearth_expanded_ace PATCH 70 does this there (the same key).
local JUNGLE_URI = 'stonehearth:buffs:deity_town_bonus:jungle_day'
local BUFF_FILE = 'stonehearth/components/buffs/buff.lua'

-- ACE in the mod list (or its global already there): the stock-only parts of jungle_day_repeat, gift_letter_expiry and
-- gift_letter_expired_repair stand down
local function ace_listed()
   if rawget(_G, 'stonehearth_ace') ~= nil then
      return true
   end
   local ok, mods = pcall(function() return radiant.resources.get_mod_list() end)
   if ok and type(mods) == 'table' then
      for _, name in ipairs(mods) do
         if name == 'stonehearth_ace' then
            return true
         end
      end
   end
   return false
end

local function fix_jungle_day_repeat()
   if config('jungle_day_repeat', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.jungle_day_repeat = false; default true)'
   end
   if ace_listed() then
      return 'ACE is installed (Buff:on_repeat_add is ACE\'s; stonehearth_expanded_ace PATCH 70 jungle_day_repeat does it there)'
   end
   local okj, json = pcall(function() return radiant.resources.load_json(JUNGLE_URI, true, false) end)   -- (inside the pcall: radiant.resources too)
   if not okj or type(json) ~= 'table' or json.repeat_add_action ~= 'renew_duration' then
      return 'the Jungle Day buff is not the stock one (' .. JUNGLE_URI .. ' with repeat_add_action renew_duration)'
   end
   local okb, B = pcall(radiant.mods.require, 'stonehearth.components.buffs.buff')
   if not okb or type(B) ~= 'table' then
      return 'Buff not found'
   end
   if not same_span(B.on_repeat_add, BUFF_FILE, 183, 211) then
      return 'Buff:on_repeat_add is not the stock one (' .. BUFF_FILE .. ':183-211)'
   end
   local stock_repeat = B.on_repeat_add
   local n, kept = 0, 0
   B.on_repeat_add = function(self, ...)
      local r = stock_repeat(self, ...)                            -- stock's renew, unchanged
      local sv, bjson = self._sv, self._json
      if not sv or sv.uri ~= JUNGLE_URI or type(bjson) ~= 'table' or bjson.repeat_add_action ~= 'renew_duration' then
         return r
      end
      local weather = stonehearth.weather:get_current_weather()
      local wsv = weather and weather._sv
      local okw, wjson = pcall(radiant.resources.load_json, wsv and wsv.uri, true, false)
      if not wsv or not okw or type(wjson) ~= 'table' then
         return r
      end
      local cur = wsv.plant_growth_time_multiplier or 1
      if cur ~= (wjson.plant_growth_time_multiplier or 1) then       -- this weather already has its divide
         kept = kept + 1
         stonehearth_expanded_bugfix._jungle_day_repeat_kept = kept                -- (offline test)
         if kept == 1 or kept % 100 == 0 then
            log(string.format('jungle_day_repeat: Jungle Day renewed on a weather that already has its 3x (multiplier %s); left as it is (%d times)', tostring(cur), kept))
         end
         return r
      end
      wsv.plant_growth_time_multiplier = cur / 3                     -- stock jungle_day_buff.lua:10
      n = n + 1
      stonehearth_expanded_bugfix._jungle_day_repeat = n                          -- (offline test)
      if n == 1 or n % 100 == 0 then
         log(string.format('jungle_day_repeat: Jungle Day picked again; the new day\'s weather gets its 3x crop growth too (multiplier %s -> %s) (%d times)',
               tostring(cur), tostring(wsv.plant_growth_time_multiplier), n))
      end
      radiant.events.trigger(radiant, 'stonehearth:growth_rate_may_have_changed')   -- stock jungle_day_buff.lua:11
      return r
   end
end

-- GUARD gift_letter_expiry (on by default, GAMEPLAY: the next quest step after an expired gift letter happens; stock games) ------
-- Dev-comment #5 (docs\dev_comment_bugs.md). Stock donation_dialog_encounter.lua:26-103 start gives the gift letter's
-- bulletin its expiration_timeout through Bulletin:set_active_duration ("TODO: on Tuesday, test this!", :87). When that
-- persistent timer fires, bulletin.lua:150-155 _on_remove_bulletin_timer removes the bulletin and nothing tells the
-- encounter, so its _destroy_bulletin (154-163: ctx.arc:trigger_next_encounter) never runs: the out-edge is lost
-- (12_heirbloom_outro_repeated: the Amberstone reputation point; town_founding_food_donation: bird_departs;
-- ent_donation_dialog: its destroy_tree cleanup) and the node stays. Now, after stock's removal, when the bulletin's
-- callback instance is a donation-dialog encounter still holding this bulletin, its stock _destroy_bulletin runs on the
-- next game loop (as ACE does it, through an async event): the remove inside is a no-op (already removed,
-- bulletin_board_service.lua:111-114) and the next encounter is triggered once. Any other bulletin: stock unchanged. An
-- accepted or declined letter is removed (Bulletin:destroy stops the timer), so it cannot fire twice. Stock games only:
-- ACE fires its own event and advances the encounter itself (ace_bulletin.lua, ace_donation_dialog_encounter.lua:76), and
-- stonehearth_expanded_ace PATCH 39 (the same switch) keeps that after a load; with ACE in the mod list this part stands
-- down, at apply time and again at every expiry (so the two never both advance). Saves: nothing written. A letter that
-- expired before this fix left its node waiting for good; gift_letter_expired_repair (below, its own switch) moves such
-- a node on at load.
local BULLETIN_FILE = 'stonehearth/services/server/bulletin_board/bulletin.lua'
local DONATION_FILE = 'stonehearth/services/server/game_master/controllers/encounters/donation_dialog_encounter.lua'

local function fix_gift_letter_expiry()
   if config('gift_letter_expiry', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.gift_letter_expiry = false; default true)'
   end
   if ace_listed() then
      return 'ACE is installed (ACE advances the encounter itself; stonehearth_expanded_ace PATCH 39 gift_letter_expiry keeps that after a load)'
   end
   local okb, B = pcall(radiant.mods.require, 'stonehearth.services.server.bulletin_board.bulletin')
   local okd, DDE = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.encounters.donation_dialog_encounter')
   if not okb or type(B) ~= 'table' or not okd or type(DDE) ~= 'table' then
      return 'Bulletin / DonationDialogEncounter not found'
   end
   if not same_span(B._on_remove_bulletin_timer, BULLETIN_FILE, 150, 155) then
      return 'Bulletin:_on_remove_bulletin_timer is not the stock one (' .. BULLETIN_FILE .. ':150-155)'
   end
   -- With the other mod (best-of-2): the other mod has no fix of this bug in games without ACE. Its fix donation part
   -- (v1225_c.lua, another bug: the dialog's portrait) puts its own copy of stock's start in DDE.start, with
   -- the same bulletin, callback instance and set_active_duration; ours does not replace start, it only checks the
   -- file. When another mod loaded first that copy is accepted and the file is checked through activate / initialize instead.
   local start_v1225 = PAIRS.holds(DDE.start, 'v1225_c.lua')
   if start_v1225 then
      if not same_span(DDE.activate, DONATION_FILE, 21, 23) or not same_span(DDE.initialize, DONATION_FILE, 12, 19)
            or not same_span(DDE._destroy_bulletin, DONATION_FILE, 154, 163) then
         return 'DonationDialogEncounter is not the stock one (the other mod\'s fix holds start; ' .. DONATION_FILE .. ':12-19, 21-23, 154-163)'
      end
   elseif not same_span(DDE.start, DONATION_FILE, 26, 103) or not same_span(DDE._destroy_bulletin, DONATION_FILE, 154, 163) then
      return 'DonationDialogEncounter is not the stock one (' .. DONATION_FILE .. ':26-103, 154-163)'
   end
   local stock_timer, destroy_bulletin = B._on_remove_bulletin_timer, DDE._destroy_bulletin
   local n = 0
   B._on_remove_bulletin_timer = function(self, ...)
      local sv = self._sv
      local inst = sv and sv.callback_instance
      local r = stock_timer(self, ...)                             -- stock's removal, unchanged
      if inst and inst._destroy_bulletin == destroy_bulletin and not ace_listed() then
         local bulletin = self
         radiant.on_game_loop_once('stonehearth_expanded gift_letter_expiry', function()
               local isv = inst._sv
               if isv and isv.bulletin == bulletin then             -- not answered or destroyed meanwhile
                  n = n + 1
                  stonehearth_expanded_bugfix._gift_letter_expiry = n               -- (offline test)
                  if n == 1 or n % 100 == 0 then
                     log(string.format('gift_letter_expiry: a gift letter expired unopened; its encounter moves on (%d times)', n))
                  end
                  inst:_destroy_bulletin()
               end
            end)
      end
      return r
   end
   if start_v1225 then
      log('gift_letter_expiry: on (an expired gift letter moves its encounter on; DonationDialogEncounter:start is the other mod\'s copy, v1225_c.lua, another bug, left in place)')
   end
end

-- GUARD gift_letter_expired_repair (on by default, GAMEPLAY, changes an old save's quest state; stock games) -------------------
-- Decision 16 (docs\decisions_pending.md; the follow-up of dev-comment #5). gift_letter_expiry moves a quest on when its
-- gift letter expires from now on. A letter that expired unopened before that left its donation-dialog encounter waiting
-- for good: stock's timer (bulletin.lua:150-155) took the letter off the board and stopped its timer, and nothing ran the
-- encounter's _destroy_bulletin (donation_dialog_encounter.lua:154-163: ctx.arc:trigger_next_encounter), so the out-edge
-- never came (12_heirbloom_outro_repeated: the Amberstone reputation point; town_founding_food_donation /
-- starting_food_donation: bird_departs; ent_donation_dialog: its destroy_tree). Such an encounter is plain in a save: its
-- _sv.bulletin is a letter no longer on the board (bulletin_board_service.lua:131-139 get_bulletin of its id is nil) with
-- no timer left (_sv.active_duration_timer nil, bulletin.lua:142-148). An answered letter is not held any more
-- (_destroy_bulletin sets _sv.bulletin = nil), no gift letter has a zoom-to target (bulletin.lua:119-126, the only other
-- way off the board in play), and a removed player's town is gone with its letters (player_service.lua:85-98), so that
-- state is an expired letter. With mods.stonehearth_expanded_bugfix.gift_letter_expired_repair = true: each donation-dialog encounter
-- the load restores is noted at its activate (stock :21-23, which runs for every restored controller); at
-- radiant:game_loaded (after every restore, as stock's observers wait for it) those in that state are taken, and on the
-- next game loop (not inside game_loaded, where what it makes would race the other listeners, ai_service.lua:57) each
-- one still holding that same letter runs its stock _destroy_bulletin once: the remove inside is a no-op (already
-- removed, :111-114), _sv.bulletin becomes nil, and the next encounter is triggered, as on a live expiry with
-- gift_letter_expiry. A script error in one is logged and the others still run. A letter still on the board, or with
-- its timer still set, is left alone (it moves on when it expires, with gift_letter_expiry); encounters made after the
-- load are not looked at. Each load logs how many moved on. Saves: nothing is written; the quest that moved on is in the
-- save only once the player saves. Stock games only: with ACE in the mod list this part stands down and
-- stonehearth_expanded_ace PATCH 69 does it (the same key).
local BOARD_FILE = 'stonehearth/services/server/bulletin_board/bulletin_board_service.lua'

local function fix_gift_letter_expired_repair()
   if config('gift_letter_expired_repair', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.gift_letter_expired_repair = false; default true)'
   end
   if ace_listed() then
      return 'ACE is installed (stonehearth_expanded_ace PATCH 69 gift_letter_expired_repair does it there)'
   end
   local okb, B = pcall(radiant.mods.require, 'stonehearth.services.server.bulletin_board.bulletin')
   local okd, DDE = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.encounters.donation_dialog_encounter')
   if not okb or type(B) ~= 'table' or not okd or type(DDE) ~= 'table' then
      return 'Bulletin / DonationDialogEncounter not found'
   end
   if not same_span(B.get_id, BULLETIN_FILE, 37, 39) or not same_span(B._stop_duration_timer, BULLETIN_FILE, 142, 148) then
      return 'Bulletin is not the stock one (' .. BULLETIN_FILE .. ':37-39, 142-148)'
   end
   if not same_span(DDE.activate, DONATION_FILE, 21, 23) or not same_span(DDE._destroy_bulletin, DONATION_FILE, 154, 163) then
      return 'DonationDialogEncounter is not the stock one (' .. DONATION_FILE .. ':21-23, 154-163)'
   end
   local stock_activate, destroy_bulletin = DDE.activate, DDE._destroy_bulletin
   -- the letter an encounter waits on when that letter expired unopened: off the board, no timer left, the town still there
   local function expired_letter(e)
      local sv = e._sv
      local b = sv and sv.bulletin
      if not b or not sv.ctx or not sv.ctx.arc or e._destroy_bulletin ~= destroy_bulletin then
         return nil
      end
      local bsv = b._sv
      if type(bsv) ~= 'table' or bsv.id == nil or bsv.active_duration_timer ~= nil then
         return nil
      end
      local board = stonehearth.bulletin_board
      if not same_span(board and board.get_bulletin, BOARD_FILE, 131, 139) or board:get_bulletin(bsv.id) ~= nil then
         return nil
      end
      if not stonehearth.town:get_town(sv.player_id) then
         return nil
      end
      return b
   end
   local loaded = setmetatable({}, { __mode = 'k' })              -- the encounters this load restores
   local n_loaded = 0
   DDE.activate = function(self, ...)
      local r = stock_activate(self, ...)                          -- stock's activate, unchanged
      if loaded and not loaded[self] then
         loaded[self] = true
         n_loaded = n_loaded + 1
      end
      return r
   end
   radiant.events.listen_once(radiant, 'radiant:game_loaded', function()
         local seen = loaded
         loaded = nil                                              -- encounters made from now on are new ones
         local stuck = {}
         for e in pairs(seen) do
            local okx, b = pcall(expired_letter, e)
            if okx and b then
               stuck[#stuck + 1] = { e = e, b = b }
            end
         end
         if #stuck == 0 then
            stonehearth_expanded_bugfix._gift_letter_expired_repair = 0             -- (offline test)
            log(string.format('gift_letter_expired_repair: %d gift-letter encounters loaded; none waits on a letter that expired unopened', n_loaded))
            return
         end
         radiant.on_game_loop_once('stonehearth_expanded gift_letter_expired_repair', function()
               local ran, failed, why = 0, 0, nil
               for _, s in ipairs(stuck) do
                  local okx, b = pcall(expired_letter, s.e)
                  if okx and b == s.b then                          -- not answered, destroyed or moved on meanwhile
                     ran = ran + 1
                     local ok, err = pcall(s.e._destroy_bulletin, s.e)   -- stock's next step, once
                     if not ok then
                        failed = failed + 1
                        why = why or tostring(err)
                     end
                  end
               end
               stonehearth_expanded_bugfix._gift_letter_expired_repair = ran         -- (offline test)
               log(string.format('gift_letter_expired_repair: %d of %d gift-letter encounters loaded waited on a letter that expired unopened; %d ran their next quest step once%s',
                     #stuck, n_loaded, ran, failed > 0 and (' (' .. failed .. ' raised a script error: ' .. why .. ')') or ''))
            end)
      end)
end

-- GUARD formation_speed_nan (on by default; exact for every finite speed) --------------------------------------------------------
-- Forum cross-check (docs\forum_dev_notes.md: patrol formation NaN speed; the likely root of "units stuck at 0,0,0, the item
-- pathfinder at 75-90 % CPU, RAM to 16 GB"). Stock ai/actions/walk_in_formation_action.lua:85-98 _get_intercept_speed
-- returns member_distance / leader_distance * leader_speed (:95). With the leader at its waypoint (leader_distance 0) that
-- is +inf, or NaN (0/0) when the member is at its own waypoint too; the caller (:66) caps it with math.min(speed,
-- _max_patrol_speed), which turns +inf into the cap but keeps NaN in Lua 5.1 (math.min keeps its first argument when no
-- other is smaller, and nothing is smaller than NaN), so the mover gets set_speed(NaN). Now a NaN result becomes
-- _max_patrol_speed. Why that value: it is what stock itself gives in both neighbouring cases, the leader at its waypoint
-- with the member anywhere else (+inf, capped at :66) and no intercept speed with the member within 2 blocks of its
-- destination (:53-58); the 0/0 case is the member already at its destination with the leader at its own. Every other
-- result (finite or +inf) is returned unchanged, so the cap at :66 and everything after it run as stock. A NaN leader
-- speed (any distance) gets the same fallback. ACE (Workshop 0.9.6.21b) has no copy of this file.
local FORMATION_FILE = 'stonehearth/ai/actions/walk_in_formation_action.lua'

local function fix_formation_speed_nan()
   if config('formation_speed_nan', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.formation_speed_nan = false; default true)'
   end
   local WF
   local ok, obj = pcall(radiant.mods.load_script, FORMATION_FILE)
   if ok and type(obj) == 'table' then
      WF = type(obj._base_action) == 'table' and obj._base_action or obj      -- compound action: patch its base class
   end
   if type(WF) ~= 'table' then
      return 'WalkInFormation not found'
   end
   if not same_span(WF._get_intercept_speed, FORMATION_FILE, 85, 98) then
      return 'WalkInFormation is not the stock one (' .. FORMATION_FILE .. ':85-98)'
   end
   local stock_speed = WF._get_intercept_speed
   local n = 0
   WF._get_intercept_speed = function(self)
      local speed = stock_speed(self)                                 -- stock's code, unchanged
      if speed ~= speed then                                          -- NaN
         n = n + 1
         stonehearth_expanded_bugfix._formation_speed_nan = n                       -- (offline test)
         if n == 1 or n % 100 == 0 then
            log(string.format('formation_speed_nan: %s got a NaN formation speed (leader and member at their waypoints); walks at the patrol cap instead (%d times)',
                  tostring(rawget(self, '_entity')), n))
         end
         return rawget(self, '_max_patrol_speed') or self._max_patrol_speed
      end
      return speed
   end
end

-- GUARD blueprint_fixup_nil (on by default; error path only) + blueprint_bid_ge (on by default; changes ids) -------------------------
-- Forum cross-check (docs\forum_dev_notes.md 2b #10; forum t/38741). Stock services/server/building/building_service.lua:33-45
-- _fixup_bidcount, called from BuildingService:initialize (:63), reads bp:get('stonehearth:build2:blueprint'):get_bid()
-- for every saved blueprint (:39) with no check. A blueprint entity that is gone or has no blueprint component raised there;
-- the error escapes create_service (stonehearth_server.lua:21-35, no pcall) and ends the creation loop (:86-90), so every
-- service after building (seasons, weather, ...) is never made and radiant:services:init never fires: such a save never
-- runs right again. With blueprint_fixup_nil = true, such an entry is skipped (left in the save as it is) and logged; every
-- good one is handled exactly as stock, in the same order. Separately, stock bumps _next_id only when bid > _next_id
-- (:40), so a blueprint whose bid equals _next_id gets a twin: get_next_bid (:995-999) hands out _next_id and counts on.
-- With blueprint_bid_ge = true the test is bid >= _next_id (its own switch: it changes the ids later blueprints get).
-- Applied when this file loads: the services are made in stonehearth's radiant:init, before radiant:required_loaded.
-- ACE (Workshop 0.9.6.21b) does not replace either function.
local BUILDING_FILE = 'stonehearth/services/server/building/building_service.lua'
local BP_FIXUP = {}                                                -- mode / load result, reported by _apply

local function fix_blueprint_fixup()
   local skip = config('blueprint_fixup_nil', true) == true
   local ge = config('blueprint_bid_ge', true) == true
   if not skip and not ge then
      return 'off (mods.stonehearth_expanded_bugfix.blueprint_fixup_nil = false; ids: mods.stonehearth_expanded_bugfix.blueprint_bid_ge = false; both default true)'
   end
   local ok, BS = pcall(radiant.mods.require, 'stonehearth.services.server.building.building_service')
   if not ok or type(BS) ~= 'table' then
      return 'BuildingService not found'
   end
   if not same_span(BS._fixup_bidcount, BUILDING_FILE, 33, 45) then
      return 'BuildingService:_fixup_bidcount is not the stock one (' .. BUILDING_FILE .. ':33-45)'
   end
   local skipped = 0
   BS._fixup_bidcount = function(self)
      if not self._sv.blueprints then
         return
      end
      for id, bp in self._sv.blueprints:each() do
         local bid
         if skip then
            local okv, valid = pcall(function() return bp ~= nil and bp:is_valid() end)
            local comp = okv and valid and bp:get('stonehearth:build2:blueprint')
            bid = comp and comp:get_bid()
            if type(bid) ~= 'number' then
               skipped = skipped + 1
               stonehearth_expanded_bugfix._blueprint_fixup_skipped = skipped           -- (offline test)
               log(string.format('blueprint_fixup_nil: saved blueprint %s (%s) has no blueprint component or bid; skipped, left in the save as it is (%d skipped)',
                     tostring(id), tostring(bp), skipped))
               bid = nil
            end
         else
            bid = bp:get('stonehearth:build2:blueprint'):get_bid()      -- stock's line 39, unchanged
         end
         if bid ~= nil and (bid > self._sv._next_id or (ge and bid == self._sv._next_id)) then
            self._sv._next_id = bid + 1
         end
      end
   end
   BP_FIXUP.mode = (skip and 'skip bad blueprints' or '') .. ((skip and ge) and ', ' or '') .. (ge and 'bid >= next id' or '')
end

-- GUARD immigrant_fallback_restore (on by default; exact) -----------------------------------------------------------------------
-- Forum cross-check (docs\forum_dev_notes.md 2b #12). Stock add_citizen_encounter.lua:14-24 start keeps the town's fallback
-- spawn spot in a plain field (self._fallback_location, :18), not in _sv. The searcher it starts is saved and resumes after
-- a load (choose_location_outside_town.lua:49-55), and its callback then runs _check_location with a nil fallback
-- (are_connected(location, nil, 0), :55) or, on 'abort', places the new citizen at nil (:32). Now, when the callback runs
-- with no fallback spot, the spot is worked out first with stock's own _get_fallback_spawn_location (:62-68), as start()
-- does; then stock's callback (:26-36) runs unchanged. With the field set (no load in between) nothing changes. ACE games:
-- this stock encounter is used as it is; ACE's own add_lone_wanderer has the same field (stonehearth_expanded_ace PATCH
-- 54, the same switch).
-- No other mod stand-down (other0992-fixes, comparison B2): the other mod's fix fixes only ACE's add_lone_wanderer, never this stock
-- encounter (used by 7 stock encounter files), so with the other mod the stock path was left unfixed. The span checks below still
-- stand it down if anything else holds these functions.
local ADD_CITIZEN_FILE = 'stonehearth/services/server/game_master/controllers/encounters/add_citizen_encounter.lua'

local function fix_immigrant_fallback_restore()
   if config('immigrant_fallback_restore', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.immigrant_fallback_restore = false; default true)'
   end
   local ok, E = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.encounters.add_citizen_encounter')
   if not ok or type(E) ~= 'table' then
      return 'AddCitizenEncounter not found'
   end
   if not same_span(E._find_location_callback, ADD_CITIZEN_FILE, 26, 36) or not same_span(E._get_fallback_spawn_location, ADD_CITIZEN_FILE, 62, 68)
         or not same_span(E.start, ADD_CITIZEN_FILE, 14, 24) then
      return 'AddCitizenEncounter is not the stock one (' .. ADD_CITIZEN_FILE .. ':14-36, 62-68)'
   end
   local stock_cb = E._find_location_callback
   local n = 0
   E._find_location_callback = function(self, op, location)
      if self._fallback_location == nil and self._sv and self._sv.ctx and (op == 'check_location' or op == 'abort') then
         self._fallback_location = self:_get_fallback_spawn_location()   -- as start() does (:18)
         n = n + 1
         stonehearth_expanded_bugfix._immigrant_fallback_restore = n               -- (offline test)
         if n == 1 or n % 100 == 0 then
            log(string.format('immigrant_fallback_restore: an immigrant search resumed after a load; its fallback spawn spot was worked out again (%s; %d times)',
                  tostring(self._fallback_location), n))
         end
      end
      return stock_cb(self, op, location)                              -- stock's callback, unchanged
   end
end

-- GUARD pasture_feed_spot (on by default; error path only) ----------------------------------------------------------------------
-- Forum cross-check (docs\forum_dev_notes.md 2b #13; forum t/36326, t/38093). Stock ai/actions/feed_pasture_adjacent_action.lua
-- :32-53 FeedPastureAdjacent:run drops the feed where the carried feed is (:43 get_world_grid_location(feed), :46), never
-- checked. Stock found such feed "at weird coordinates on the edge of the map" and only deletes it at load when it is
-- outside the pasture (shepherd_pasture_component.lua:63-75, bounds = the pasture inflated by 1 block, :68-70); until then
-- the herd walks to it. Now the spot is checked against those same bounds: inside (the normal case), stock's spot is used
-- and the run is stock's, call for call; outside or nowhere (no location), the feed goes where stock puts a new animal in
-- the pasture, find_placement_point(get_center_point(), 0, 2) (shepherd_pasture_component.lua:178-184, 587), and it is
-- logged. The run below is stock's 32-53 with that one check at :43. ACE games: ACE overrides this file with its own copy
-- (stonehearth_expanded_ace PATCH 55, the same switch); the stock span check then fails and this part stands down.
local FEED_FILE = 'stonehearth/ai/actions/feed_pasture_adjacent_action.lua'

-- the drop spot: stock's when it is inside the pasture's load-time bounds (shepherd_pasture_component.lua:68-70), else a
-- placement point by the pasture's centre (as :587 places a new animal). Shared idea with PATCH 55.
local function pasture_feed_spot(pasture, pasture_component, feed_location)
   local origin = radiant.entities.get_world_grid_location(pasture)
   local size = pasture_component:get_size()
   if not origin or not size then
      return feed_location, false                                   -- pasture not in the world: stock's spot
   end
   local Cube3, Point3 = _radiant.csg.Cube3, _radiant.csg.Point3
   local world_bounds = Cube3(Point3(-1, 0, -1), Point3(size.x + 1, 1, size.z + 1)):translated(origin)
   if feed_location and world_bounds:contains(feed_location) then
      return feed_location, false
   end
   return radiant.terrain.find_placement_point(pasture_component:get_center_point(), 0, 2), true
end
stonehearth_expanded_bugfix._pasture_feed_spot = pasture_feed_spot                -- (offline test)

local function fix_pasture_feed_spot()
   if config('pasture_feed_spot', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.pasture_feed_spot = false; default true)'
   end
   local ok, F = pcall(radiant.mods.load_script, FEED_FILE)
   if not ok or type(F) ~= 'table' then
      return 'FeedPastureAdjacent not found'
   end
   if not same_span(F.run, FEED_FILE, 32, 53) then
      return 'FeedPastureAdjacent is not the stock one (' .. FEED_FILE .. ':32-53; ACE games: stonehearth_expanded_ace PATCH 55)'
   end
   local n = 0
   F.run = function(self, ai, entity, args)                            -- stock's run (32-53), the drop spot checked at :43
      ai:execute('stonehearth:run_effect', { effect = 'fiddle' })
      local pasture = args.pasture
      local feed = args.feed
      if not self:_is_correct_feed(feed, pasture) then
        ai:abort('not carrying the correct type of feed')
        return
      end

      local pasture_component = pasture:get_component('stonehearth:shepherd_pasture')
      local feed_uri = pasture_component:get_animal_feed_uri()
      local feed_location, moved = pasture_feed_spot(pasture, pasture_component, radiant.entities.get_world_grid_location(feed))
      if moved then
         n = n + 1
         stonehearth_expanded_bugfix._pasture_feed_spot_n = n                       -- (offline test)
         if n == 1 or n % 100 == 0 then
            log(string.format('pasture_feed_spot: %s would have dropped feed outside %s; put by the pasture centre at %s instead (%d times)',
                  tostring(entity), tostring(pasture), tostring(feed_location), n))
         end
      end

      local feed_on_ground = radiant.entities.create_entity(feed_uri..":ground", { owner = entity })
      radiant.terrain.place_entity_at_exact_location(feed_on_ground, feed_location)
      pasture_component:set_feed(feed_on_ground)

      radiant.events.trigger_async(entity, 'stonehearth:feed_pasture', {pasture = pasture})

      ai:unprotect_argument(feed)
      radiant.entities.destroy_entity(feed)
   end
end

-- GUARD lent_worker_items (on by default, GAMEPLAY, multiplayer) ----------------------------------------------------------
-- User report 2026-11-22: after a hearthling's "Working for" is changed, items it restocks or hauls can end up owned by
-- the other town. "Working for" is stock: the hearthling's stonehearth:work_order component keeps working_for (its
-- player_id stays its home town's). Two stock defaults give an item to the wrong town while the two differ:
--  1. put_carrying_in_backpack (stonehearth/ai/actions/put_carrying_in_backpack_action.lua:38-55) adds the carried item
--     to the backpack under the owner it is given, or the backpack's own town (the home town) when none is given; the
--     storage then puts the item into that town's inventory, which sets its player id. A carried item already has its
--     owner (pickup_item set it). The switch itself is safe: it drops the hands (work_order_component.lua:178-180) and
--     the backpack (storage_component.lua:677-684) synchronously, owners kept. But the old town's errand is aborted only
--     by an async event, so it can still pick up an old-town item; the next new-town pickup's clear_carrying_now then puts
--     it into the backpack under the NEW town (stonehearth.ai:prepare_to_pickup_item passes the work town). And a lent
--     hearthling's work-town item goes to its home town when no owner is passed (stonehearth.ai:pickup_item calls
--     prepare_to_pickup_item without its owner, ai_service.lua:297). Here an item that has an owner with an inventory
--     keeps it when it goes into the backpack; an unowned item goes where stock puts it.
--  2. radiant.entities.pickup_item (radiant/modules/entities.lua:944-984) gives a picked-up foreign item to the owner it
--     is given, or to the carrier's own (home) town when none is given ("We've touched it! It's now ours"). For a lent
--     hearthling the work town is meant (stock's pickups for work orders pass it; the rest pass nothing: a teardown's
--     resources, for one). Here a pickup without an owner uses the town the hearthling works for (the same as stock for
--     every hearthling that works for its own town).
-- Both stock functions are used by ACE too (ACE replaces neither), so this applies in ACE games as well. Stands down if
-- either function is not stock (the other mod has no fix of this bug). Off: mods.stonehearth_expanded_bugfix.lent_worker_items = false.
local PCB_FILE = 'stonehearth/ai/actions/put_carrying_in_backpack_action.lua'
local ENTITIES_FILE = 'radiant/modules/entities.lua'

local function fix_lent_worker_items()
   if config('lent_worker_items', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.lent_worker_items = false; default true)'
   end
   local ok, PCB = pcall(radiant.mods.load_script, PCB_FILE)
   if not ok or type(PCB) ~= 'table' then
      return 'PutCarryingInBackpack not found'
   end
   if not same_span(PCB.run, PCB_FILE, 38, 55) then
      return 'PutCarryingInBackpack:run is not the stock one (' .. PCB_FILE .. ':38-55)'
   end
   local ents = radiant.entities
   if not same_span(ents.pickup_item, ENTITIES_FILE, 944, 984) or type(ents.get_work_player_id) ~= 'function' then
      return 'radiant.entities.pickup_item is not the stock one (' .. ENTITIES_FILE .. ':944-984)'
   end
   local n = { kept = 0, work_default = 0 }
   stonehearth_expanded_bugfix._lent_worker_items = n                                  -- (offline test)
   local ran = false
   local function running()
      if not ran then
         ran = true
         log('lent_worker_items: patched code is running')
      end
   end

   -- 1. stock 38-55; the owner handed to the backpack is the item's own when it has one (a town with an inventory)
   PCB.run = function(self, ai, entity, args)
      radiant.check.is_entity(entity)

      if not radiant.entities.get_carrying(entity) then
         return
      end

      local storage_component = entity:get_component('stonehearth:storage')
      if not storage_component or storage_component:is_full() then
         ai:abort('cannot put carrying in backpack when backpack is full')
         return
      end

      local item = radiant.entities.remove_carrying(entity)
      if item then
         local owner = args.owner_player_id
         local item_owner = item:get_player_id()
         if item_owner and item_owner ~= '' and stonehearth.inventory:get_inventory(item_owner) then
            -- where stock would put it: the given owner's inventory, else the backpack's (the carrier's town)
            local stock_owner = (owner and owner ~= '' and stonehearth.inventory:get_inventory(owner)) and owner or entity:get_player_id()
            if stock_owner ~= item_owner then
               running()
               n.kept = n.kept + 1
               if n.kept == 1 or n.kept % 100 == 0 then
                  log(string.format('lent_worker_items: an item put into a backpack kept its owner %s (stock: %s) (%d times)',
                        tostring(item_owner), tostring(stock_owner), n.kept))
               end
               owner = item_owner
            end
         end
         storage_component:add_item(item, nil, owner)
      end
   end

   -- 2. a pickup without an owner: the town the carrier works for (stock: its home town)
   local stock_pickup = ents.pickup_item
   local get_work_player_id = ents.get_work_player_id
   ents.pickup_item = function(entity, item, opt_relative_orientation, owner_player_id)
      local et = type(entity)
      if owner_player_id == nil and (et == 'userdata' or et == 'table') and entity:is_valid() then
         local work = get_work_player_id(entity)
         if work and work ~= '' and work ~= entity:get_player_id() then
            running()
            n.work_default = n.work_default + 1
            if n.work_default == 1 or n.work_default % 100 == 0 then
               log(string.format('lent_worker_items: a pickup without an owner by a hearthling working for %s goes to that town (stock: its home town %s) (%d times)',
                     tostring(work), tostring(entity:get_player_id()), n.work_default))
            end
            owner_player_id = work
         end
      end
      return stock_pickup(entity, item, opt_relative_orientation, owner_player_id)
   end
end
-- GUARD territory_batch (on by default; meant to be exact) -------------------------------------------
-- docs\building_templates.md "Profile results" (run 20261122_000335). Stock lib/player/territory.lua:94-103
-- Territory:remove_entity rebuilds the whole territory for every removed structure: _recalculate_region_and_hull
-- (126-154) clears the region, adds back the footprint of every remaining structure (a mark_changed per footprint),
-- optimizes it and recomputes the convex hull from every footprint's corners. The terrain service calls it for the
-- player's territory and for the total territory whenever an entity leaves the world (terrain_service.lua:197-213, a
-- trace on the root entity container, fired in the engine's Lua trace flush). So N structures removed in one go cost N
-- rebuilds the size of the whole town, twice: a deleted Cathedral (104 structures, one level per destruction step) spent
-- 8.5 s in the trace flush, a failed Castle plan (all its structures at once) 14.6 s in one tick (100 save).
-- With mods.stonehearth_expanded_bugfix.territory_batch = true:
--  - remove_entity untraces and drops the entry as stock does, but only notes the territory as waiting for a rebuild, and
--    marks a private datastore changed. That datastore has an ASYNC trace (the engine's Lua tracer). The engine fires the
--    traces of objects changed during its trace flush in the next round of the same flush (docs\server_phases.md section 2),
--    so that trace runs stock's _recalculate_region_and_hull and the mark_changed (stock remove_entity's tail, :100-101)
--    once for each waiting territory, still inside the flush: before the client send at the next frame start and before
--    any save, which both come before the next trace flush;
--  - get_region, get_centroid, get_convex_hull, _get_footprint_hull, _on_entity_changed and destroy rebuild a waiting
--    territory first, so every reader and every change sees exactly the state stock has at that moment. add_entity
--    stays stock's: its first step that needs the territory is _get_footprint_hull (:75; its early returns before that
--    read and write nothing of the territory), and its only other caller is _on_entity_changed (:197);
--  - a rebuild reads only the structures table, which gets the same assignments in the same order as in stock (rebuilds
--    never write it), so its pairs order, and with it the rebuilt region, hull and centroid, are stock's.
-- Self-check: a territory still waiting at the next game loop means the trace did not fire inside the flush. It is then
-- rebuilt there, the log says "territory_batch: LATE ...", and every later removal rebuilds at once (stock) for the rest
-- of the session. ACE does not touch territory.lua. One log line per real-time minute with the counts while it works.
-- With the other mod (best-of-2): the other mod has no fix of this bug. Its fix (v205_territory.lua, a cost fix) wraps
-- add_entity (it returns early for an entity that marks no territory, where stock's own early return comes a few lines
-- later, else it calls the function under it). Ours no longer wraps add_entity, so the twin installs in either order (its
-- check wants stock's add_entity, which ours leaves alone), and when another mod loaded first it is accepted in that slot.
local TERRITORY_FILE = 'stonehearth/lib/player/territory.lua'
local TERRITORY_SPANS = { { 'remove_entity', 94, 103 }, { 'get_region', 43, 45 }, { 'get_centroid', 47, 50 },
                          { 'get_convex_hull', 52, 54 }, { 'add_entity', 62, 88 }, { 'destroy', 56, 60 },
                          { '_on_entity_changed', 191, 204 }, { '_untrace_entity', 181, 189 },
                          { '_recalculate_region_and_hull', 126, 129 }, { '_recalculate_region', 131, 140 },
                          { '_recalculate_convex_hull', 142, 154 }, { '_get_footprint_hull', 250, 278 } }
local TB = { stats = { removed = 0, rebuilds = 0, for_reader = 0, late = 0 } }
stonehearth_expanded_bugfix._territory_batch = TB                                   -- (offline test)

local function fix_territory_batch()
   if config('territory_batch', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.territory_batch = false; default true)'
   end
   local ok, T = pcall(radiant.mods.require, 'stonehearth.lib.player.territory')
   if not ok or type(T) ~= 'table' then
      return 'Territory not found'
   end
   local add_v205 = PAIRS.holds(T.add_entity, 'v205_territory.lua')     -- another mod loaded first: its pass-through
   for _, s in ipairs(TERRITORY_SPANS) do
      if not same_span(T[s[1]], TERRITORY_FILE, s[2], s[3]) and not (s[1] == 'add_entity' and add_v205) then
         return 'Territory is not the stock one (' .. TERRITORY_FILE .. ' ' .. s[1] .. ' :' .. s[2] .. '-' .. s[3] .. ')'
      end
   end
   local TC = _radiant and _radiant.dm and _radiant.dm.TraceCategories
   if TC == nil or TC.ASYNC_TRACE == nil then
      return 'no _radiant.dm.TraceCategories.ASYNC_TRACE'
   end
   local stats = TB.stats
   local stock = { remove_entity = T.remove_entity, _get_footprint_hull = T._get_footprint_hull, destroy = T.destroy,
                   _on_entity_changed = T._on_entity_changed, get_region = T.get_region,
                   get_centroid = T.get_centroid, get_convex_hull = T.get_convex_hull }
   local waiting = {}            -- territory -> true: entries removed, rebuild not done yet
   local batching = true         -- false after a LATE: stock for the rest of the session
   local check_armed = false
   local note = every_minute('territory_batch', function()
         return string.format('%d structures removed -> %d territory rebuilds (%d of them first for a reader or a change), late %d',
            stats.removed, stats.rebuilds, stats.for_reader, stats.late)
      end)

   local function rebuild(territory)
      waiting[territory] = nil
      stats.rebuilds = stats.rebuilds + 1
      -- stock remove_entity's tail (territory.lua:100-101), once for the whole burst
      territory:_recalculate_region_and_hull()
      territory.__saved_variables:mark_changed()
   end
   local function rebuild_waiting()
      local any = false
      for territory in pairs(waiting) do             -- rebuild() clears the field; clearing during traversal is allowed
         rebuild(territory)
         any = true
      end
      return any
   end

   local ds = radiant.create_datastore({})                          -- with data, as the controllers whose datastores mark_changed
   local trace = ds:trace_data('stonehearth_expanded_bugfix territory_batch', TC.ASYNC_TRACE)
   trace:on_changed(function()
         if rebuild_waiting() then
            note()
         end
      end)
   TB.datastore, TB.trace = ds, trace                                 -- kept alive for the session

   local function check()
      check_armed = false
      local n = 0
      for _ in pairs(waiting) do
         n = n + 1
      end
      if n > 0 then
         stats.late = stats.late + 1
         rebuild_waiting()
         batching = false
         log(string.format('territory_batch: LATE - %d territories still waited for their rebuild at the game loop (the batch trace did not run inside the trace flush); rebuilt now, and every removal rebuilds at once (stock) for the rest of this session', n))
      end
   end

   -- stock remove_entity (94-103) with the rebuild and the mark_changed moved to the batch
   T.remove_entity = function(self, id)
      if not batching then
         return stock.remove_entity(self, id)
      end
      self:_untrace_entity(id)

      local entry = self._sv._structures[id]
      if entry then
         self._sv._structures[id] = nil
         stats.removed = stats.removed + 1
         waiting[self] = true
         ds:mark_changed()
         if not check_armed then
            check_armed = true
            radiant.on_game_loop_once('stonehearth_expanded_bugfix territory_batch check', check)
         end
      end
   end
   for _, name in ipairs({ 'get_region', 'get_centroid', 'get_convex_hull', '_get_footprint_hull', '_on_entity_changed', 'destroy' }) do
      local stock_fn = stock[name]
      T[name] = function(self, ...)
         if waiting[self] then
            stats.for_reader = stats.for_reader + 1
            rebuild(self)
         end
         return stock_fn(self, ...)
      end
   end
   if add_v205 then
      log('territory_batch: on (Territory:add_entity is the other mod\'s pass-through, v205_territory.lua, another bug, left in place)')
   end
end

-- GUARD raid_count_after_load (on by default, GAMEPLAY; forum_dev_notes.md 2b #17, t/38189: staff confirmed "the counter keeps
-- increasing, but after a reload it sticks at its last value") ------------------------------------------------------------
-- An arc counts how often each of its encounters ran in its context's arc_encounters table (stock
-- services/server/game_master/controllers/arc.lua:399-405). Every child context gets that table by reference
-- (controllers/node_context.lua:31-54), so in a running game they all see the live counts. A save stores each context on
-- its own, so after a load every child holds a frozen copy (and contexts made from it inherit the copy). Raid sizes read
-- the copy: lib/game_master/game_master_lib.lua:192-206 (_create_or_load_citizens, scale_with_run:
-- ctx.arc_encounters[ctx.encounter_name]), so after a load raids stop growing as the campaign meant. Stock's own
-- node.lua:208-222 already reads the arc's live table ("Need to get the arc ctx in order to check all arc_encounters").
-- Here, before game_master_lib.create_citizens runs, a context whose arc_encounters is not its arc's live table is linked
-- to that table again (nothing changes in a game that was not reloaded: it already is that table). ACE wraps
-- create_citizens (monkey_patches/ace_game_master_lib.lua:9-50) and calls stock's through; either order works.
-- Stands down if create_citizens is neither stock's nor ACE's wrapper. Off:
-- mods.stonehearth_expanded_bugfix.raid_count_after_load = false.
local GM_LIB_FILE = 'stonehearth/lib/game_master/game_master_lib.lua'
local ACE_GM_LIB_FILE = 'stonehearth_ace/monkey_patches/ace_game_master_lib.lua'

-- GUARD level_cap_on_big_xp (on by default, GAMEPLAY) ------------------------------------------------------------------------
-- User bug report 2026-11-22, docs\level_cap_bug.md. Stock JobComponent:add_exp (job_component.lua 234-276) checks
-- can_level_up once, adds the XP, then levels up while the XP covers the next level (270-273) without asking again;
-- BaseJob:level_up (base_job.lua 102-109) sets is_max_level at the job's max_level but does not stop there, so one gain
-- worth several levels takes a unit past the cap. Now a level-up that add_exp asks for once the job can no longer level up
-- (can_level_up false: max level or no_levels) is skipped; the loop still takes the XP off in steps of xp_to_next_lv, so the
-- unit keeps less than one level's worth, as when the cap is reached normally. Below the cap nothing changes. Units already
-- past the cap in a save are left as they are. How: for the length of one add_exp call the component gets its own
-- level_up field, which calls stock's level_up (426-502) unless the job is maxed; removed again on every exit path.
-- ACE replaces add_exp (stonehearth_expanded_ace PATCH 73 covers it), so this stands down there.
-- No other mod stand-down (other0992-fixes, comparison B1): the other mod has no level-cap fix and does not touch stock's add_exp /
-- level_up (checked in the other mod (0.99.2)), so standing down for it left the bug in every game with the other mod. The span checks below
-- still stand it down if anything else holds either function.
local JOB_COMPONENT_FILE = 'stonehearth/components/job/job_component.lua'

local function fix_level_cap_on_big_xp()
   if not config('level_cap_on_big_xp', true) then
      return 'off (mods.stonehearth_expanded_bugfix.level_cap_on_big_xp = false)'
   end
   -- ACE's patching runs on radiant:required_loaded like this file's _apply, in hash order: checked by name, so an ACE
   -- game never wraps stock's add_exp first (ACE's mixin would replace the wrapper, but the log would say "applied")
   if rawget(_G, 'stonehearth_ace') ~= nil then
      return 'ACE is loaded (ACE games: stonehearth_expanded_ace level_cap_on_big_xp)'
   end
   local JC = radiant.mods.require('stonehearth.components.job.job_component')
   if type(JC) ~= 'table' or not same_span(JC.add_exp, JOB_COMPONENT_FILE, 234, 276)
         or not same_span(JC.level_up, JOB_COMPONENT_FILE, 426, 502) then
      return 'JobComponent add_exp / level_up are not the stock ones (' .. JOB_COMPONENT_FILE .. ':234-276, 426-502; ACE games: stonehearth_expanded_ace level_cap_on_big_xp)'
   end
   local n = { capped = 0, skipped = 0 }
   stonehearth_expanded_bugfix._level_cap_on_big_xp = n                              -- (offline test)
   local ran = false
   local report = every_minute('level_cap_on_big_xp', function()
      return string.format('%d XP gains reached a job\'s max level with XP left for %d more level-ups, which were not done (stock: done, past the cap)',
         n.capped, n.skipped)
   end)
   local stock_add_exp = JC.add_exp
   JC.add_exp = function(self, ...)
      if rawget(self, 'level_up') ~= nil then                          -- nested call: the outer call's field already guards
         return stock_add_exp(self, ...)
      end
      local skipped = 0
      self.level_up = function(me, ...)
         if me == self and not self:can_level_up() then
            skipped = skipped + 1
            return
         end
         return JC.level_up(me, ...)
      end
      local ok, err = pcall(stock_add_exp, self, ...)
      self.level_up = nil
      if skipped > 0 then
         if not ran then
            ran = true
            log('level_cap_on_big_xp: patched code is running')
         end
         n.capped = n.capped + 1
         n.skipped = n.skipped + skipped
         local sv = self._sv
         log(string.format('level_cap_on_big_xp: %s (%s) stopped at level %s; %d more level-ups not done',
            tostring(self._entity), tostring(sv and sv.job_uri), tostring(sv and sv.curr_job_level), skipped))
         report()
      end
      if not ok then
         error(err, 0)
      end
   end
   log('level_cap_on_big_xp: on (a big XP gain stops at the job\'s max level)')
end

local function fix_raid_count_after_load()
   if config('raid_count_after_load', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.raid_count_after_load = false; default true)'
   end
   local ok, GML = pcall(radiant.mods.require, 'stonehearth.lib.game_master.game_master_lib')
   if not ok or type(GML) ~= 'table' or type(GML.create_citizens) ~= 'function' then
      return 'game_master_lib not found'
   end
   -- With the other mod (best-of-2): the other mod has no fix of this bug. Its fix (ACE games; v665_npcgear.lua, another
   -- bug: campaign NPCs' gear) wraps whatever create_citizens holds when the other mod installs (after ACE's mixin, so ACE's
   -- wrapper), calls it with the same four arguments, returns its citizens and then equips them; ours goes over it (the
   -- relink must come before the citizens are made, which it still does); ACE's own create_quest_storage (52-105) checks
   -- that ACE's file is under it. stonehearth_expanded_ace's npc_entity_gear (PATCH 209, the same fix as the twin) takes the
   -- slot from the twin with its own wrapper over ACE's (published as stonehearth_expanded_ace._npc_gear_create): accepted
   -- the same way. In ACE games with the other mod ours goes in at the first game loop, after the other mod's install and PATCH 209's take,
   -- so neither of them meets ours in the slot in any load order (until 2026-12-12 ours stood down in the game session,
   -- PATCH 209's wrapper being in the slot, and in the other order PATCH 209 would have refused).
   local function slot_ok(prev)                                     -- true, and what ours goes over (nil: stock / ACE / hunt)
      local ace_under = same_span(GML.create_quest_storage, ACE_GM_LIB_FILE, 52, 105)
      if PAIRS.holds(prev, 'v665_npcgear.lua') and ace_under then
         return true, 'v665'
      end
      local expanded_ace = rawget(_G, 'stonehearth_expanded_ace')
      local gear = type(expanded_ace) == 'table' and rawget(expanded_ace, '_npc_gear_create') or nil
      if gear ~= nil and prev == gear and ace_under then
         return true, 'gear'
      end
      -- stock's (235-364), animal_despawn's hunt wrapper (it checked stock's span before wrapping it) or ACE's wrapper (9-50)
      return same_span(prev, GM_LIB_FILE, 235, 364) or same_span(prev, ACE_GM_LIB_FILE, 9, 50)
            or (AD.hunt_create ~= nil and prev == AD.hunt_create), nil
   end
   local REFUSED = 'game_master_lib.create_citizens is not the stock one (' .. GM_LIB_FILE .. ':235-364), animal_despawn\'s wrapper, ACE\'s ('
         .. ACE_GM_LIB_FILE .. ':9-50), stonehearth_expanded_ace\'s npc_entity_gear over ACE\'s or the other mod\'s fix over ACE\'s'
   local OVER = {
      v665 = 'raid_count_after_load: on (game_master_lib.create_citizens is the other mod\'s pass-through over ACE\'s, v665_npcgear.lua, another bug; ours goes over it)',
      gear = 'raid_count_after_load: on (game_master_lib.create_citizens is stonehearth_expanded_ace\'s npc_entity_gear over ACE\'s; ours goes over it)',
   }
   local n = { relinked = 0 }
   stonehearth_expanded_bugfix._raid_count_after_load = n                              -- (offline test)
   local function live_counts(ctx)
      if type(ctx) ~= 'table' then
         return nil
      end
      local sv = rawget(ctx, '_sv')                                    -- a node context (plain tables have none)
      if type(sv) ~= 'table' or type(sv.arc_encounters) ~= 'table' then
         return nil
      end
      local arc = sv.arc
      local arc_sv = type(arc) == 'table' and rawget(arc, '_sv')
      local arc_ctx = type(arc_sv) == 'table' and arc_sv.ctx
      local arc_ctx_sv = type(arc_ctx) == 'table' and rawget(arc_ctx, '_sv')
      local live = type(arc_ctx_sv) == 'table' and arc_ctx_sv.arc_encounters
      if type(live) == 'table' and live ~= sv.arc_encounters then
         return sv, live
      end
   end
   local function install(prev)
      GML.create_citizens = function(population, info, origin, ctx, ...)
         local sv, live = live_counts(ctx)
         if sv then
            local name = sv.encounter_name
            local was = name and sv.arc_encounters[name]
            sv.arc_encounters = live
            local saved = rawget(ctx, '__saved_variables')
            if saved then
               saved:mark_changed()
            end
            n.relinked = n.relinked + 1
            if n.relinked == 1 or n.relinked % 100 == 0 then
               log(string.format('raid_count_after_load: an encounter context held the counts as of the last load; linked to its arc\'s live counts again (%s: %s -> %s) (%d times)',
                     tostring(name), tostring(was), tostring(name and live[name]), n.relinked))
            end
         end
         return prev(population, info, origin, ctx, ...)
      end
   end
   if PAIRS.installed() and PAIRS.ace() and type(radiant.on_game_loop_once) == 'function' then
      return PAIRS.later('raid_count_after_load', function()
         local prev = GML.create_citizens
         local ok_slot, over = slot_ok(prev)
         if not ok_slot then
            return REFUSED
         end
         install(prev)
         if over then
            log(OVER[over])
         end
         return nil
      end)
   end
   local prev = GML.create_citizens
   local ok_slot, over = slot_ok(prev)
   if not ok_slot then
      return REFUSED
   end
   install(prev)
   if over then
      log(OVER[over])
   end
end
-- GUARD storage_count_repair (on by default, error path; forum_dev_notes.md 2b #24, t/38726: "the item is not in the storage
-- after loading, but the storage still counts 1") ----------------------------------------------------------------------
-- A storage keeps its item count in _sv.num_items next to its _sv.items table (stock
-- components/storage/storage_component.lua add_item / remove_item). When an item in a storage is destroyed without the
-- storage hearing of it (no inventory lists the storage as its container: Inventory:remove_item, inventory.lua:615-653,
-- is what takes it out), the entry stays; a save cannot keep a reference to an entity that no longer exists, so after a
-- load the entry is gone while num_items still counts it: the storage shows an item it does not hold, is_full / is_empty
-- are off by that many, and it can never be emptied. Neither stock's restore (76-83) nor ACE's recounts. Here a storage's
-- count is set to the number of valid items it holds when it is restored (and a dead entry, if one is still there, is
-- dropped: stock's restore would assert on it, inventory_tracker's create_key_for_entity). A storage whose count is right
-- is not touched. Set when this file loads (components are restored with the save, after it); ACE's restore calls
-- stock's through. Stands down if restore is not stock's (the other mod has no fix of this bug). Off: mods.stonehearth_expanded_bugfix.storage_count_repair = false.
local STORAGE_FILE_RESTORE = 'stonehearth/components/storage/storage_component.lua'
local STORAGE_FIX = {}                                               -- load result, reported by _apply

local function fix_storage_count_repair()
   if config('storage_count_repair', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.storage_count_repair = false; default true)'
   end
   local ok, SC = pcall(radiant.mods.require, 'stonehearth.components.storage.storage_component')
   if not ok or type(SC) ~= 'table' then
      return 'StorageComponent not found'
   end
   if not same_span(SC.restore, STORAGE_FILE_RESTORE, 76, 83) then
      return 'StorageComponent:restore is not the stock one (' .. STORAGE_FILE_RESTORE .. ':76-83)'
   end
   local n = { repaired = 0, dropped = 0 }
   stonehearth_expanded_bugfix._storage_count_repair = n                               -- (offline test)
   local stock_restore = SC.restore
   SC.restore = function(self, ...)
      local sv = self._sv
      local items = sv and sv.items
      if type(items) == 'table' then
         local valid, dead = 0, nil
         for id, item in pairs(items) do
            local okv, alive = pcall(function() return item ~= nil and item:is_valid() end)
            if okv and alive then
               valid = valid + 1
            else
               dead = dead or {}
               dead[#dead + 1] = id
            end
         end
         if dead then
            for _, id in ipairs(dead) do
               items[id] = nil
            end
            n.dropped = n.dropped + #dead
         end
         if dead or sv.num_items ~= valid then
            local was = sv.num_items
            sv.num_items = valid
            n.repaired = n.repaired + 1
            if n.repaired <= 10 or n.repaired % 100 == 0 then
               log(string.format('storage_count_repair: %s counted %s items, holds %d (%d dead entries dropped) (%d storages repaired)',
                     tostring(self._entity), tostring(was), valid, dead and #dead or 0, n.repaired))
            end
         end
      end
      return stock_restore(self, ...)
   end
end
-- GUARD tracker_quality_loop (on by default, error path; forum_dev_notes.md 2b #19, t/39200/2, t/39062/3) -----------------
-- An item whose quality is set after an inventory tracker took it in (the event is async, stock
-- components/item_quality/item_quality_component.lua:40; ACE's quality crafting does this often) is moved to its new quality
-- entry by stock services/server/inventory/inventory_tracker.lua:163-197 _on_item_quality_added, from inside a pairs() over
-- the same item_qualities table: update_item_quality_entry (200-234) drops the old entry when it empties and adds the new
-- one, and Lua 5.1 cannot go on with a traversal after a key was added ("invalid key to 'next'"): the handler stops with a
-- script error. Here the loop ends after that one move (an item is in one entry only; stock's further steps change
-- nothing), and an item destroyed before the async event arrives is left alone. ACE's own copy (ace_inventory_tracker.lua
-- 76-116) already has both (patched in at radiant:required_loaded), so in ACE games this matters only for a tracker that
-- activates before ACE's patch: each tracker hands the method to its event listener when it activates
-- (inventory_tracker.lua:35-37). Set when this file loads (ScriptHost::LoadGame runs every mod's server init before the
-- datastores are restored, load_time.md step 3), so every tracker gets a fixed method in either order. Exact apart from the
-- error. Off: mods.stonehearth_expanded_bugfix.tracker_quality_loop = false.
local TRACKER_FILE = 'stonehearth/services/server/inventory/inventory_tracker.lua'
local TRACKER_FIX = {}                                               -- load result, reported by _apply

local function fix_tracker_quality_loop()
   if config('tracker_quality_loop', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.tracker_quality_loop = false; default true)'
   end
   local ok, IT = pcall(radiant.mods.require, 'stonehearth.services.server.inventory.inventory_tracker')
   if not ok or type(IT) ~= 'table' then
      return 'InventoryTracker not found'
   end
   if not same_span(IT._on_item_quality_added, TRACKER_FILE, 163, 197) or type(IT.update_item_quality_entry) ~= 'function' then
      return 'InventoryTracker:_on_item_quality_added is not the stock one (' .. TRACKER_FILE .. ':163-197)'
   end
   local okf, entity_forms = pcall(radiant.mods.require, 'stonehearth.lib.entity_forms.entity_forms_lib')
   if not okf or type(entity_forms) ~= 'table' or type(entity_forms.get_forms) ~= 'function' then
      return 'entity_forms_lib not found'
   end
   local n = { moved = 0, gone = 0 }
   stonehearth_expanded_bugfix._tracker_quality_loop = n                               -- (offline test)
   local ran = false
   IT._on_item_quality_added = function(self, e)                     -- stock 163-197; the two changes are marked
      local entity = e.entity
      if not (entity and entity:is_valid()) then                     -- (1) destroyed before the async event came
         n.gone = n.gone + 1
         return
      end
      local tracking_data = self._sv.tracking_data
      local key = e.uri
      if key and tracking_data:contains(key) then
         local data = tracking_data:get(key)
         if data.item_qualities then
            local entity_id = entity:get_id()
            if not data.items[entity_id] then
               local _, iconic = entity_forms.get_forms(entity)
               if iconic and data.items[iconic:get_id()] then
                  entity = iconic
                  entity_id = iconic:get_id()
               else
                  return
               end
            end
            for _, entry in pairs(data.item_qualities) do
               if entry.items[entity_id] then
                  if entry.item_quality ~= e.item_quality then
                     data = self.update_item_quality_entry(entity, data, self._sv.controller)
                     self._sv.tracking_data:add(key, data)
                     self.__saved_variables:mark_changed()
                     if not ran then
                        ran = true
                        log('tracker_quality_loop: patched code is running')
                     end
                     n.moved = n.moved + 1
                     break                                           -- (2) the table was changed: stop the traversal
                  end
               end
            end
         end
      end
   end
end

-- GUARD attributes_untyped_entries (on by default, error path; our notes) ------------------
-- An entity's attributes come from its "stonehearth:attributes" JSON: stock components/attributes/attributes_component.lua
-- create (80-90) makes one entry per key with _update_attribute (182-220), which gives the entry a value only for the types
-- basic, random_range, derived, variable and initialized (:187-213). A block a mod put there that is not an attribute (no
-- "type" and no "value") becomes an entry with neither. When the save loads, restore (92-125) finds that entry unchanged
-- (_data_has_changed 153-179) and calls _recalculate (421-517) for it (:112), which does arithmetic on the missing value
-- (:489) and raises: the loop stops there, so the rest of that entity's attributes are not restored, and the game-loaded
-- listener that ends _restoring (:117-124) is never made (its attribute events then stay queued for good). The same entry
-- raises at a modify_attribute (:355) and at a modifier's removal (:382).
-- Here _recalculate returns for an entry that has neither a type nor a value, as stock does for a name without an entry
-- (:423-426). Stock raises for such an entry every time, so that is all that changes; a typed attribute without a value
-- still goes to stock's code (and raises as before), and everything else is the game's code. Nothing is removed from the
-- save. ACE does not touch either function (ace_attributes_component.lua only adds get_unmodified_attribute). Set when
-- this file loads (components are restored with the save, after it). Off: mods.stonehearth_expanded_bugfix.attributes_untyped_entries = false.
local ATTRIBUTES_FIX = {}                                            -- load result, reported by _apply

local function fix_attributes_untyped_entries()
   if config('attributes_untyped_entries', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.attributes_untyped_entries = false; default true)'
   end
   -- The other mod fixes this bug in games with ACE only (the other mod's fix, in its copy of _recalculate for the twin, which ours would make
   -- skip): with ACE and the other mod ours stands down; without ACE, the other mod has no fix of it and ours applies
   local other_mod = rawget(_G, PAIRS.OTHER_MOD) ~= nil or ad_other_in_mod_list()
   if other_mod == nil then
      return 'the mod list is not readable at load (the other mod unknown)'
   end
   local other_early = PAIRS.early('attributes_untyped_entries', other_mod)
   if other_early then
      return other_early
   end
   local ATTRIBUTES_FILE = 'stonehearth/components/attributes/attributes_component.lua'
   local ok, AC = pcall(radiant.mods.require, 'stonehearth.components.attributes.attributes_component')
   if not ok or type(AC) ~= 'table' then
      return 'AttributesComponent not found'
   end
   if not same_span(AC._recalculate, ATTRIBUTES_FILE, 421, 517) then
      return 'AttributesComponent:_recalculate is not the stock one (' .. ATTRIBUTES_FILE .. ':421-517)'
   end
   local n = { skipped = 0 }
   stonehearth_expanded_bugfix._attributes_untyped_entries = n                         -- (offline test)
   local stock_recalculate = AC._recalculate
   AC._recalculate = function(self, name, ...)
      local data = self._sv._attribute_data[name]
      if type(data) == 'table' and data.type == nil and data.value == nil then   -- not an attribute: stock raises at :489
         n.skipped = n.skipped + 1
         if n.skipped <= 10 or n.skipped % 100 == 0 then
            log(string.format('attributes_untyped_entries: patched code is running: %s has a "stonehearth:attributes" entry "%s" without a type and a value (not an attribute): skipped (stock: script error) (%d times)',
                  tostring(self._entity), tostring(name), n.skipped))
         end
         return
      end
      return stock_recalculate(self, name, ...)
   end
end

-- GUARD food_quality_first (on by default, GAMEPLAY; user decision 2026-11-22, docs\food_choice.md 6) ----------------------
-- Stock eating_lib.lua make_food_rater (30-35) rates a food by its type only: get_quality (3-22) reads the food's quality
-- from its entity data (UNPALATABLE when the hearthling has a preference the food does not match). So a normal and a
-- masterwork crate of the same meal rate the same, and the eat search (find_best_reachable_entity_by_type.lua 91: only a
-- strictly better rating replaces the best) takes whichever the item finder reports first. Item quality matters only
-- after eating (consumption_component.lua 251-260: a thought for fine or better).
-- With the switch on, a rating below 1 gets 0.0001 x (item quality - 1) on top (normal 1 .. masterwork 4), capped at 1:
--  - it decides only between foods that rate the same (stock ratings are steps of 1/5 = 0.2 apart);
--  - a rating of 1 stays 1 (it still ends the search at once).
-- Base game only. With ACE loaded it stands down: ACE replaces the rater, and stonehearth_expanded_ace PATCH 75 does the
-- same there, with a mod setting in ACE's gameplay settings. ACE's patching runs on radiant:required_loaded like this
-- file's _apply, in hash order, so ACE is checked by name, not only by the span. The base game has no mod settings screen,
-- so the switch here is only mods.stonehearth_expanded_bugfix.food_quality_first = false.
local EATING_FILE = 'stonehearth/ai/lib/eating_lib.lua'
local FOOD_QUALITY_STEP = 0.0001

local function fix_food_quality_first()
   if config('food_quality_first', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.food_quality_first = false; default true)'
   end
   if rawget(_G, 'stonehearth_ace') ~= nil then
      return 'ACE is loaded (its food rater gets the tie-break from stonehearth_expanded_ace food_quality_first)'
   end
   local ok, EL = pcall(radiant.mods.require, 'stonehearth.ai.lib.eating_lib')
   if not ok or type(EL) ~= 'table' or not same_span(EL.make_food_rater, EATING_FILE, 30, 35) then
      return 'EatingLib.make_food_rater is not the stock one (' .. EATING_FILE .. ':30-35)'
   end
   local n = { rated = 0, lifted = 0 }
   stonehearth_expanded_bugfix._food_quality_first = n                                -- (offline test)
   local ran = false
   local report = every_minute('food_quality_first', function()
      return string.format('%d foods of fine or better quality rated; %d got the item-quality tie-break', n.rated, n.lifted)
   end)
   local stock_make = EL.make_food_rater
   EL.make_food_rater = function(...)
      local rate = stock_make(...)
      return function(item, ...)
         local r = rate(item, ...)
         if type(r) ~= 'number' or r >= 1 or item == nil then
            return r
         end
         local qc = item:get_component('stonehearth:item_quality')
         local q = qc and qc:get_quality()
         if type(q) ~= 'number' or q <= 1 then
            return r
         end
         if not ran then
            ran = true
            log('food_quality_first: patched code is running')
         end
         n.rated = n.rated + 1
         n.lifted = n.lifted + 1
         report()
         return math.min(1, r + FOOD_QUALITY_STEP * (math.min(q, 10) - 1))
      end
   end
   log('food_quality_first: on (among foods that rate the same, the best-made one first)')
end

-- GUARD desires_tracker_log_warn (on by default, error path; our notes) --------------------
-- Stock services/server/inventory/desires_tracker.lua unrequest_item (63-76) and unrequest_material (80-94) take a request
-- off the town's needs list (what the AI uses to rank harvesting and crafting). When the list holds fewer of that item /
-- material than is taken off, both end with log:warn(...) (:75, :93). Game loggers have no 'warn': radiant
-- modules/log.lua:11-19 and create_logger (:124-185) give always, error, warning, info, debug, detail and spam only. So that
-- line raises "attempt to call method 'warn' (a nil value)" in the caller (a request's destructor, :41-43 / :57-59, run by
-- whoever cancels the request), after the list was left as it was. The logger is a file-local of that file, so both
-- methods are replaced by copies, line for line, whose last line writes the same text at warning level with log:warning
-- (our own logger, same sub-category 'town_desires'; the changed lines are marked [stonehearth_expanded]). Everything else is the game's
-- code. ACE replaces neither function nor the file. Off: mods.stonehearth_expanded_bugfix.desires_tracker_log_warn = false.
local function fix_desires_tracker_log_warn()
   if config('desires_tracker_log_warn', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.desires_tracker_log_warn = false; default true)'
   end
   local DESIRES_FILE = 'stonehearth/services/server/inventory/desires_tracker.lua'
   local ok, DT = pcall(radiant.mods.require, 'stonehearth.services.server.inventory.desires_tracker')
   if not ok or type(DT) ~= 'table' then
      return 'DesiresTracker not found'
   end
   local twin_why = PAIRS.pair('desires_tracker_log_warn', DT.unrequest_item, DT.unrequest_material)
   if twin_why then
      return twin_why
   end
   if not same_span(DT.unrequest_item, DESIRES_FILE, 63, 76) or not same_span(DT.unrequest_material, DESIRES_FILE, 80, 94) then
      return 'DesiresTracker unrequest_item / unrequest_material are not the stock ones (' .. DESIRES_FILE .. ':63-76, 80-94)'
   end
   local desires_log = radiant.log.create_logger('town_desires')
   local n = { item = 0, material = 0 }
   stonehearth_expanded_bugfix._desires_tracker_log_warn = n                           -- (offline test)
   local function note(what, key)
      n[what] = n[what] + 1
      if n[what] == 1 or n[what] % 100 == 0 then
         log(string.format('desires_tracker_log_warn: patched code is running: a cancelled %s request for %s asked to remove more than the needs list held; logged at warning level, no script error (%d times)',
               what, tostring(key), n[what]))
      end
   end

   -- stock 63-76
   DT.unrequest_item = function(self, item_uri, count)
      if self._item_desires[item_uri] then
         count = (count or 1)
         if self._item_desires[item_uri] >= count then
            self._item_desires[item_uri] = self._item_desires[item_uri] - count
            self:_trigger_item_changed_event(item_uri)
            if self._item_desires[item_uri] == 0 then
               self._item_desires[item_uri] = nil
            end
            return
         end
      end
      note('item', item_uri)                                                                     -- [stonehearth_expanded]
      desires_log:warning('Tried to unrequest item %s even though none are requested.', item_uri)   -- [stonehearth_expanded] stock: log:warn
   end

   -- stock 80-94
   DT.unrequest_material = function(self, material, count)
      local material_id = stonehearth.catalog:get_material_object(material):get_id()
      if self._material_desires[material_id] then
         count = (count or 1)
         if self._material_desires[material_id] >= count then
            self._material_desires[material_id] = self._material_desires[material_id] - count
            self:_trigger_material_changed_event(material)
            if self._material_desires[material_id] == 0 then
               self._material_desires[material_id] = nil
            end
            return
         end
      end
      note('material', material)                                                                     -- [stonehearth_expanded]
      desires_log:warning('Tried to unrequest material %s even though none are requested.', material)   -- [stonehearth_expanded] stock: log:warn
   end
end

-- GUARD daily_report_bulletin_pair (on by default, exact, save size, forward only) -------------------------
-- The daily town report is an encounter script, stock data/gm/campaigns/game_events/arcs/trigger/game_events/encounters/
-- daily_report_script.lua. start (40-70) keeps its bulletin in _sv.immigration_bulletin (:61-65), and the bulletin keeps
-- the report as its callback instance (services/server/bulletin_board/bulletin.lua:199-205, _sv.callback_instance). When
-- the report ends (accepted and the immigrant placed :232-247, declined :261-266, or expired :274-280; all through
-- _destroy_node :282-286, and the encounter's own destroy calls destroy again, encounter.lua:60-69), destroy (288-298)
-- clears the timer and the searcher but not the bulletin, and the bulletin's destroy (:31-34, when it leaves the board:
-- bulletin_board_service.lua:101-129) does not clear the report. So the two saved objects hold each other and are never
-- freed: every finished report, its bulletin and, through the report's ctx, its encounter stay in every save, one more
-- each game day.
-- Here the report's destroy, after stock's, drops its bulletin reference (one [stonehearth_expanded] step); everything else is the
-- game's code. Nothing reads it after destroy: its only reader, _timer_callback (274-280), runs from the timer that destroy
-- has just destroyed. Accept, decline and expiry run as before (each removes the bulletin from the board as before). A
-- bulletin still on the board keeps the report as before (its callback instance is not touched: an open dialog calls the
-- report through it, base_bulletin_dialog.js:79-95); once it leaves the board, both are freed. Forward only: reports that
-- ended before are left in the save as they are (nothing is deleted). ACE replaces start (it keeps the bulletin the same
-- way, ace_daily_report_script.lua:3-34), not destroy or _timer_callback, so this applies in ACE games too.
-- ACE games: ACE's class library (stonehearth_ace/radiant/lib/unclasslib.lua, which replaces radiant's through ACE's
-- manifest) stores a class's own destroy as __user_destroy (:83-89) and answers R.destroy with its common wrapper
-- (class_mt:destroy, :285-295, which calls __user_destroy once per object). So stock's destroy is read at __user_destroy
-- first (stock's class library has no such field), and the assignment below lands there again through ACE's __newindex.
-- Until beta 3 the fix read R.destroy, saw ACE's wrapper and stood down in every ACE game (beta 2 in-game check).
-- A stand-down names what the span check saw (source and lines of both functions).
-- Off: mods.stonehearth_expanded_bugfix.daily_report_bulletin_pair = false.
local function fix_daily_report_bulletin_pair()
   if config('daily_report_bulletin_pair', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.daily_report_bulletin_pair = false; default true)'
   end
   local REPORT_FILE = 'stonehearth/data/gm/campaigns/game_events/arcs/trigger/game_events/encounters/daily_report_script.lua'
   local ok, R = pcall(radiant.mods.require, 'stonehearth.data.gm.campaigns.game_events.arcs.trigger.game_events.encounters.daily_report_script')
   if not ok or type(R) ~= 'table' then
      return 'the daily report script not found'
   end
   local stock_destroy = rawget(R, '__user_destroy') or R.destroy          -- (ACE's class library: see above)
   local twin_why = PAIRS.pair('daily_report_bulletin_pair', stock_destroy)
   if twin_why then
      return twin_why
   end
   if not same_span(stock_destroy, REPORT_FILE, 288, 298) or not same_span(R._timer_callback, REPORT_FILE, 274, 280) then
      local function seen(fn)                                              -- what the span check saw, for the log line
         if type(fn) ~= 'function' then
            return 'a ' .. type(fn)
         end
         local info = debug and debug.getinfo and debug.getinfo(fn, 'S')
         if not info then
            return 'a function (no debug info)'
         end
         local src = tostring(info.source):gsub('^@', '')
         if #src > 160 then                                                -- (a stock path is ~100 characters)
            src = '...' .. src:sub(-157)
         end
         return string.format('%s:%s-%s', src, tostring(info.linedefined), tostring(info.lastlinedefined))
      end
      return 'the daily report script destroy / _timer_callback are not the stock ones (' .. REPORT_FILE .. ':288-298, 274-280; seen: destroy '
            .. seen(stock_destroy) .. (rawget(R, '__user_destroy') and ' (as __user_destroy)' or '') .. ', _timer_callback ' .. seen(R._timer_callback) .. ')'
   end
   local n = { dropped = 0 }
   stonehearth_expanded_bugfix._daily_report_bulletin_pair = n                         -- (offline test)
   R.destroy = function(self, ...)
      stock_destroy(self, ...)
      local sv = self._sv
      if sv and sv.immigration_bulletin ~= nil then
         sv.immigration_bulletin = nil                                    -- [stonehearth_expanded] stock keeps it: the pair is never freed
         local saved = rawget(self, '__saved_variables')
         if saved then
            saved:mark_changed()
         end
         n.dropped = n.dropped + 1
         if n.dropped == 1 or n.dropped % 100 == 0 then
            log(string.format('daily_report_bulletin_pair: patched code is running: a finished daily report dropped its bulletin, so both can be freed (%d reports)', n.dropped))
         end
      end
   end
end

-- GUARD worldgen_flora_leftovers (on by default, new worlds only) ------------------------------------------
-- Stock Landscaper:place_flora (services/server/world_generation/landscaper.lua:722-739) gives place_features a
-- local place_item(uri, x, y): it creates the entity and gives it a random facing; the terrain placement (:731-733)
-- happens only if the standable test for that spot passes. Placed or not, the entity is what place_item returns;
-- _place_feature (639-685) never looks at that value: not for 'single' (:658), nor through try_place_item
-- (:663-666) for 'dense' and 'pattern'. A tree, bush, plant or boulder that did not fit is thus alive but nowhere, and
-- every save of that world carries it. Ours swaps in a copy of place_flora that matches stock line for line except
-- the [stonehearth_expanded] else-branch, where place_item destroys the entity it could not place (a local function
-- cannot be wrapped on its own, hence the copy). Creation order and rng draws do not change (destroy_entity draws
-- nothing from the landscaper's rng, and later entity ids stay as they were), so a seed still yields the same world.
-- Worlds made from now on only: saves are not swept, and loading removes nothing. ACE leaves the landscaper alone.
-- Off: mods.stonehearth_expanded_bugfix.worldgen_flora_leftovers = false.
local function fix_worldgen_flora_leftovers()
   if config('worldgen_flora_leftovers', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.worldgen_flora_leftovers = false; default true)'
   end
   local LANDSCAPER_FILE = 'stonehearth/services/server/world_generation/landscaper.lua'
   local ok, LS = pcall(radiant.mods.require, 'stonehearth.services.server.world_generation.landscaper')
   if not ok or type(LS) ~= 'table' then
      return 'Landscaper not found'
   end
   -- D.0 (2026-12-11, the user's rule: ours overtakes the other mod's twin): another mod loaded first, its fix holds place_flora (a
   -- wrapper over stock's that cleans up after it). Ours is a full copy of stock's that never calls the function it
   -- replaces, so it takes the slot; the twin's old-save sweep (its own part, a game_loaded listener) keeps running. Ours
   -- first: the twin's own stock check skips its wrapper.
   local took = PAIRS.file('worldgen_flora_leftovers', LS.place_flora)
   if (not took and not same_span(LS.place_flora, LANDSCAPER_FILE, 722, 739)) or not same_span(LS.place_features, LANDSCAPER_FILE, 713, 720)
         or not same_span(LS._place_feature, LANDSCAPER_FILE, 639, 685) then
      return 'Landscaper place_flora / place_features / _place_feature are not the stock ones (' .. LANDSCAPER_FILE .. ':722-739, 713-720, 639-685)'
   end
   if took then
      log('worldgen_flora_leftovers: another mod loaded first: ours took Landscaper:place_flora from the other mod\'s fix (' .. took
            .. '); ours is a full copy of stock\'s')
   end
   local Point3 = _radiant.csg.Point3
   local n = { destroyed = 0 }
   stonehearth_expanded_bugfix._worldgen_flora_leftovers = n                           -- (offline test)
   local report = every_minute('worldgen_flora_leftovers', function()
      return string.format('patched code is running: %d world generation entities that did not fit were destroyed (stock: kept unplaced in the save)', n.destroyed)
   end)

   -- stock 722-739
   LS.place_flora = function(self, tile_map, feature_map, tile_offset_x, tile_offset_y)
      local place_item = function(uri, x, y)
         local entity = radiant.entities.create_entity(uri)
         self:_set_random_facing(entity)

         local elevation = tile_map:get(x, y)
         local world_x, world_z = self:_to_world_coordinates(x, y, tile_offset_x, tile_offset_y)
         local location = radiant.terrain.get_point_on_terrain(Point3(world_x, elevation, world_z))

         if radiant.terrain.is_standable(entity, location) then
            radiant.terrain.place_entity(entity, location, {force_iconic=false})
         else                                                            -- [stonehearth_expanded] stock keeps it, unplaced, for good
            radiant.entities.destroy_entity(entity)                      -- [stonehearth_expanded]
            n.destroyed = n.destroyed + 1                                -- [stonehearth_expanded]
            report()                                                     -- [stonehearth_expanded]
         end

         return entity
      end

      self:place_features(tile_map, feature_map, place_item)
   end
end

-- GUARD party_attack_hostile_only (on by default, GAMEPLAY; user decision 2026-11-23) -----------------------------------------
-- Stock services/server/combat_server_commands/combat_server_commands_service.lua party_attack_target_entity (668-675) is
-- the server side of a party's attack-entity order (the client sends it from its attack command,
-- services/client/combat_commands/combat_commands_service.lua:180-188). It only checks that the target is an entity (:672)
-- and sends every member to attack it, so a party could be ordered (with the attack hotkey) to attack its own or friendly
-- units, trees, furniture or the party itself. ACE 0.9.6.21b-0.9.6.22c do not override it; ACE 0.9.6.23 ships its own
-- fix (upstream commit 05448f85 by DaniAngione): its party_attack_target_entity (monkey_patches/
-- ace_combat_server_commands_service.lua:76-89, holding the slot in ACE 0.9.6.23 games, so this stands down there) refuses a target that is not hostile to the party
-- (stonehearth.player:are_entities_hostile) or cannot be killed (no 'health' value in its stonehearth:expendable_resources).
-- Here the same rule (ACE upstream 05448f85, MIT), for games without ACE 0.9.6.23 (no ACE, or an older one), with one change: the party
-- and the target must be valid first (ACE reads the target's components at :80-81 before its entity check at :86, and a
-- target destroyed after the client sent the order is exactly the case stock's comment at :671 names). A refused order
-- does nothing, like stock's own early return. A target that passes goes to stock's function unchanged, and arguments
-- that are not entities go to stock's validator (:669) as before; everything else is the game's code. Individual attack
-- orders (attack_target_entity 289-297) are not changed (ACE's commit leaves them too).
-- When ACE ships its own version it replaces this function: patched before this file's required_loaded handler, the span
-- check fails and this stands down; patched after it, ACE's function replaces our wrapper (ACE's rule is then in use) and a
-- check at the first game loop logs that. PATCH 38 follow_attack_order (stonehearth_expanded_ace) and rescue_order_done
-- pin other functions of this file. Off: mods.stonehearth_expanded_bugfix.party_attack_hostile_only = false.
local function fix_party_attack_hostile_only()
   if config('party_attack_hostile_only', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.party_attack_hostile_only = false; default true)'
   end
   local ok, CSC = pcall(radiant.mods.require, 'stonehearth.services.server.combat_server_commands.combat_server_commands_service')
   if not ok or type(CSC) ~= 'table' then
      return 'CombatServerCommandsService not found'
   end
   if not same_span(CSC.party_attack_target_entity, COMBAT_ORDERS_FILE, 668, 675) then
      return 'CombatServerCommandsService:party_attack_target_entity is not the stock one (' .. COMBAT_ORDERS_FILE .. ':668-675; e.g. ACE\'s own version, which is then used)'
   end
   local n = { refused = 0, gone = 0 }
   stonehearth_expanded_bugfix._party_attack_hostile_only = n                          -- (offline test)
   local ran = false
   local stock_attack = CSC.party_attack_target_entity
   local function refuse(party, target_entity, why)
      n.refused = n.refused + 1
      if why == 'gone' then
         n.gone = n.gone + 1
      end
      if n.refused <= 10 or n.refused % 100 == 0 then
         log(string.format('party_attack_hostile_only: a party attack order on %s refused: %s (stock: the party was sent to attack it) (%d times)',
               describe(target_entity), why, n.refused))
      end
   end
   local function party_attack_target_entity(self, session, response, party, target_entity, ...)
      local ents = radiant.entities
      if ents.is_entity(party) and ents.is_entity(target_entity) then  -- (anything else: stock's validator, :669)
         if not ran then
            ran = true
            log('party_attack_hostile_only: patched code is running')
         end
         if not party:is_valid() or not target_entity:is_valid() then
            refuse(party, target_entity, 'gone')
            return
         end
         -- ACE upstream 05448f85 (MIT), ace_combat_server_commands_service.lua:80-83: hostile and killable targets only
         local resources = target_entity:get_component('stonehearth:expendable_resources')
         local target_killable = resources and resources:get_value('health')
         if not stonehearth.player:are_entities_hostile(party, target_entity) then
            refuse(party, target_entity, 'not hostile to the party')
            return
         elseif not target_killable then
            refuse(party, target_entity, 'cannot be killed (no health)')
            return
         end
      end
      return stock_attack(self, session, response, party, target_entity, ...)
   end
   CSC.party_attack_target_entity = party_attack_target_entity
   if type(radiant.on_game_loop_once) == 'function' then
      -- ACE's patching runs on required_loaded too, in hash order: a version ACE ships may replace ours after this
      radiant.on_game_loop_once('stonehearth_expanded_bugfix party_attack_hostile_only check', function()
            if CSC.party_attack_target_entity ~= party_attack_target_entity then
               log('party_attack_hostile_only: replaced after it was applied (ACE\'s own version or another mod\'s): that one is in use, this fix does nothing')
            end
         end)
   end
   log('party_attack_hostile_only: on (a party attack order needs a hostile target that can be killed; ACE upstream 05448f85, MIT)')
end

-- GUARD commands_restore_state (on by default, GAMEPLAY: the saved state the stock code means to keep;
-- catalogue H4) ----------------------------------------------------------------------------------------------------------
-- Stock components/commands/commands_component.lua restore (20-44) rebuilds an entity's command list at every load: it
-- first adds the entity's base commands (its JSON's "commands", _add_base_commands 46-53), then walks the saved commands
-- to "move over old values" (enabled, locked_value, previous_value, event_data). But add_command (65-83) returns nil for a
-- command that is already there (with a warning line), so for every base command, i.e. nearly every command, the saved
-- values are dropped: a command a script had disabled or locked (a titan summoner's used button, a harvest toggle) comes
-- back enabled with its default description after each load. Now a saved command that is already in the new list (a
-- base command) gets its saved values the same way stock gives them to a command it adds; a saved command that is not
-- a base command takes stock's path (add_command). Commands whose JSON no longer exists stay dropped, as in stock. ACE
-- mixes only is_command_enabled into this class (ace_commands_component.lua, both versions). Off:
-- mods.stonehearth_expanded_bugfix.commands_restore_state = false.
local COMMANDS_FILE = 'stonehearth/components/commands/commands_component.lua'

local function fix_commands_restore_state()
   if config('commands_restore_state', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.commands_restore_state = false; default true)'
   end
   local ok, CC = pcall(radiant.mods.require, 'stonehearth.components.commands.commands_component')
   if not ok or type(CC) ~= 'table' then
      return 'CommandsComponent not found'
   end
   local twin_why = PAIRS.pair('commands_restore_state', CC.restore)
   if twin_why then
      return twin_why
   end
   if not same_span(CC.restore, COMMANDS_FILE, 20, 44) or not same_span(CC.add_command, COMMANDS_FILE, 65, 83) then
      return 'CommandsComponent restore / add_command are not the stock ones (' .. COMMANDS_FILE .. ':20-44, 65-83)'
   end
   local n = { kept = 0, not_default = 0 }
   stonehearth_expanded_bugfix._commands_restore_state = n                           -- (offline test)
   local report = every_minute('commands_restore_state', function()
      return string.format('%d saved command states kept on base commands at load (%d of them not the default enabled state)',
            n.kept, n.not_default)
   end)
   -- stock restore (commands_component.lua:20-44), with a base command's saved values moved over too
   CC.restore = function(self)
      -- validate saved commands and make sure they still exist
      local old_commands = self._sv.commands
      self._sv.commands = {}
      self:_add_base_commands()
      if old_commands then
         for uri, data in pairs(old_commands) do
            -- Patch up command data using newly fetched json. Move over old values.
            local enabled = data.enabled
            local event_data = data.event_data
            local locked_value = data.locked_value
            local previous_value = data.previous_value
            local command = self._sv.commands[uri]                    -- [stonehearth_expanded] a base command, already added
            if command then
               n.kept = n.kept + 1
               if enabled ~= command.enabled then
                  n.not_default = n.not_default + 1
               end
               report()
            else
               command = self:add_command(uri)
            end
            if command then
               command.enabled = enabled
               command.locked_value = locked_value
               command.previous_value = previous_value
               self:_update_description(command)
               self:set_command_event_data(uri, event_data)
            end
         end
         old_commands = nil
      end
      self.__saved_variables:mark_changed()
   end
   log('commands_restore_state: on (a base command keeps its saved enabled / locked state and event data at load)')
end

-- GUARD titan_summon_cancel (on by default, GAMEPLAY: the cancellation the data asks for; catalogue H4) ---
-- Stock services/server/game_master/controllers/encounters/wait_for_requirements_met_encounter.lua: a wait whose data
-- names a "cancellation_event" listens for it on the player's population (_create_cancellation_listener 76-86). The two
-- titan waits (amberstone 56_wait_for_titan_arbalest_placed, orc_war wait_for_titan_summoner_placed) name
-- "stonehearth:summon_titan", which the summon command triggers on the player's GAME MASTER
-- (call_handlers/town_call_handler.lua:87), so they are never cancelled: after the titan is summoned their next step,
-- the placement instructions, still shows. Now the same listener is also made on the player's game master (the
-- population one stays): whichever fires first cancels the wait as stock does (_destroy_node), and stop() removes both.
-- When the game master is not there yet (a wait restored during the load), its listener is made at radiant:game_loaded.
-- No stock or ACE Lua triggers the other cancellation event in the data (stonehearth:tier_2_reached) on a game master.
-- ACE does not override this file. Off: mods.stonehearth_expanded_bugfix.titan_summon_cancel = false.
local WAIT_REQ_FILE = 'stonehearth/services/server/game_master/controllers/encounters/wait_for_requirements_met_encounter.lua'

local function fix_titan_summon_cancel()
   if config('titan_summon_cancel', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.titan_summon_cancel = false; default true)'
   end
   local ok, WRM = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.encounters.wait_for_requirements_met_encounter')
   if not ok or type(WRM) ~= 'table' then
      return 'WaitForRequirementsMetEncounter not found'
   end
   local twin_why = PAIRS.pair('titan_summon_cancel', WRM._create_cancellation_listener)
   if twin_why then
      return twin_why
   end
   if not same_span(WRM._create_cancellation_listener, WAIT_REQ_FILE, 76, 86) or not same_span(WRM.stop, WAIT_REQ_FILE, 88, 94) then
      return 'WaitForRequirementsMetEncounter cancellation / stop are not the stock ones (' .. WAIT_REQ_FILE .. ':76-86, 88-94)'
   end
   local n = { cancelled = 0, deferred = 0 }
   stonehearth_expanded_bugfix._titan_summon_cancel = n                             -- (offline test)
   local stock_create, stock_stop = WRM._create_cancellation_listener, WRM.stop
   local function drop_extra(self)
      if self._stonehearth_expanded_gm_cancel_listener then
         self._stonehearth_expanded_gm_cancel_listener:destroy()
         self._stonehearth_expanded_gm_cancel_listener = nil
      end
      if self._stonehearth_expanded_gm_cancel_wait then
         self._stonehearth_expanded_gm_cancel_wait:destroy()
         self._stonehearth_expanded_gm_cancel_wait = nil
      end
   end
   local function listen_on_game_master(self, game_master)
      local event = self._sv._info.cancellation_event
      self._stonehearth_expanded_gm_cancel_listener = radiant.events.listen_once(game_master, event, function(e)
         self._stonehearth_expanded_gm_cancel_listener = nil
         if self._sv._cancellation_event_happened then
            return
         end
         n.cancelled = n.cancelled + 1
         log(string.format('titan_summon_cancel: %s on the game master of %s cancelled a wait (as its data asks)', tostring(event),
               tostring(self._sv.ctx and self._sv.ctx.player_id)))
         -- as stock's population listener (wait_for_requirements_met_encounter.lua:79-84)
         self._sv._cancellation_event_happened = true
         self:_destroy_node()
      end)
   end
   WRM._create_cancellation_listener = function(self, ...)
      local r = stock_create(self, ...)
      if self._sv._info and self._sv._info.cancellation_event and self._sv.ctx and not self._stonehearth_expanded_gm_cancel_listener then
         local player_id = self._sv.ctx.player_id
         local game_master = stonehearth.game_master and stonehearth.game_master:get_game_master(player_id)
         if game_master then
            listen_on_game_master(self, game_master)
         elseif not self._stonehearth_expanded_gm_cancel_wait then
            n.deferred = n.deferred + 1
            self._stonehearth_expanded_gm_cancel_wait = radiant.events.listen_once(radiant, 'radiant:game_loaded', function()
               self._stonehearth_expanded_gm_cancel_wait = nil
               if self._sv._cancellation_event_happened or self._stonehearth_expanded_gm_cancel_listener then
                  return
               end
               local gm = stonehearth.game_master and stonehearth.game_master:get_game_master(player_id)
               if gm then
                  listen_on_game_master(self, gm)
               end
            end)
         end
      end
      return r
   end
   WRM.stop = function(self, ...)
      drop_extra(self)
      return stock_stop(self, ...)
   end
   log('titan_summon_cancel: on (a wait cancelled by an event also hears it on the player\'s game master, where the titan summon is sent)')
end

-- GUARD player_color_release (error path: a later join; catalogue I1) -------------------------------------
-- Stock services/server/client_state/client_state_service.lua books each player's colour in _sv._colors (name -> player)
-- when the player is added (add_player 96-109) and frees it when the player is removed (remove_player 111-122) by the
-- colour NAME in the player's client state. But the client state is created with the colour only (client_state.lua
-- create 49-53: color_name stays ''), so removing a player frees '' and the player's colour stays booked; and the colour
-- picker (set_color_command 299-307) changes the client state's colour without moving the booking (the old name stays
-- booked, the new one is not). Every player who leaves keeps a colour, and once _get_next_unused_color (86-94) finds
-- none of the 8 free, add_player books a nil name: "table index is nil", and the player cannot join. Now: removing a
-- player also frees every booking that player holds; a colour change moves the booking (this player's other bookings
-- are freed, the new name is booked if no other player holds it, then stock's function as before); and when a join
-- finds no colour free, the bookings of players no longer here are dropped first (a save from before the fix keeps its
-- leaked ones); if still none is free, stock's error is replaced by the first colour, shared, with one log line. ACE
-- does not change these functions (ace_client_state_service.lua, both versions). Off:
-- mods.stonehearth_expanded_bugfix.player_color_release = false.
local CLIENT_STATE_FILE = 'stonehearth/services/server/client_state/client_state_service.lua'

local function fix_player_color_release()
   if config('player_color_release', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.player_color_release = false; default true)'
   end
   local ok, CSS = pcall(radiant.mods.require, 'stonehearth.services.server.client_state.client_state_service')
   if not ok or type(CSS) ~= 'table' then
      return 'ClientStateService not found'
   end
   local twin_why = PAIRS.pair('player_color_release', CSS.add_player, CSS.remove_player)
   if twin_why then
      return twin_why
   end
   if not same_span(CSS.set_color_command, CLIENT_STATE_FILE, 299, 307) or not same_span(CSS.add_player, CLIENT_STATE_FILE, 96, 109)
         or not same_span(CSS._get_next_unused_color, CLIENT_STATE_FILE, 86, 94) or not same_span(CSS.remove_player, CLIENT_STATE_FILE, 111, 122) then
      return 'ClientStateService colour functions are not the stock ones (' .. CLIENT_STATE_FILE .. ':86-94, 96-109, 111-122, 299-307)'
   end
   local n = { freed = 0, moved = 0, rebuilt = 0, shared = 0 }
   stonehearth_expanded_bugfix._player_color_release = n                            -- (offline test)
   local stock_set_color, stock_remove, stock_next = CSS.set_color_command, CSS.remove_player, CSS._get_next_unused_color
   CSS.remove_player = function(self, player_id, ...)
      local r = stock_remove(self, player_id, ...)
      local colors = self._sv._colors
      if type(colors) == 'table' and player_id ~= nil and not (self._sv.client_states or {})[player_id] then
         for name, owner in pairs(colors) do
            if owner == player_id then                                  -- [stonehearth_expanded] stock frees the client state's name only ('')
               colors[name] = nil
               n.freed = n.freed + 1
            end
         end
         self.__saved_variables:mark_changed()
      end
      return r
   end
   CSS.set_color_command = function(self, session, response, color_name, ...)
      local player_id = session and session.player_id
      local colors = self._sv._colors
      if type(colors) == 'table' and player_id ~= nil and type(color_name) == 'string' and self._color_data and self._color_data[color_name] then
         for name, owner in pairs(colors) do
            if owner == player_id and name ~= color_name then          -- [stonehearth_expanded] the colour this player had
               colors[name] = nil
            end
         end
         if colors[color_name] == nil then
            colors[color_name] = player_id
         end
         n.moved = n.moved + 1
         self.__saved_variables:mark_changed()
      end
      return stock_set_color(self, session, response, color_name, ...)
   end
   local function rebuild(self)                                       -- drop the bookings of players no longer here
      local states = self._sv.client_states or {}
      for name, owner in pairs(self._sv._colors) do
         if states[owner] == nil then
            self._sv._colors[name] = nil
         end
      end
      n.rebuilt = n.rebuilt + 1
   end
   CSS._get_next_unused_color = function(self, ...)
      local name = stock_next(self, ...)
      if name == nil and type(self._sv._colors) == 'table' then
         rebuild(self)                                                  -- [stonehearth_expanded] leaked bookings of players not here
         name = stock_next(self, ...)
         if name == nil then
            for color_name in pairs(self._color_data or {}) do
               if name == nil or color_name < name then name = color_name end
            end
            if name ~= nil then
               n.shared = n.shared + 1
               self._stonehearth_expanded_color_shared = { name = name, owner = self._sv._colors[name] }   -- (add_player books it: put back)
               log(string.format('player_color_release: no free player colour left; %s is shared (stock: a script error and no join)', name))
            end
         else
            log(string.format('player_color_release: a join found no free colour; bookings of players no longer here released, %s given', name))
         end
      end
      return name
   end
   -- a shared colour (the last branch above) stays booked to the player who had it: stock's add_player (:102) books it to
   -- the newcomer, so the old booking is put back right after (the newcomer then holds none, and leaving frees nothing)
   local stock_add_player = CSS.add_player
   CSS.add_player = function(self, player_id, ...)
      self._stonehearth_expanded_color_shared = nil
      local r = stock_add_player(self, player_id, ...)
      local shared = rawget(self, '_stonehearth_expanded_color_shared')
      if shared then
         self._stonehearth_expanded_color_shared = nil
         if shared.owner ~= nil and type(self._sv._colors) == 'table' then
            self._sv._colors[shared.name] = shared.owner
         end
      end
      return r
   end
   log('player_color_release: on (a player who leaves frees the colour; a colour change moves the booking; a join never runs out of colours)')
end

-- GUARD backpack_unload_wait (on by default, GAMEPLAY: restores the intended unload; catalogue C5) --------
-- The stock-game twin of stonehearth_expanded_ace PATCH 35 (same reasoning, written from the stock file). Stock
-- ai/actions/fill_storage_from_backpack_action.lua unloads a backpack into a storage with a loop "empty backpack" whose
-- break_timeout is 2000 ms (:19-25): stock loop_action.lua gives every iteration after the first that long, real time,
-- to finish planning (pick the next item, plan the walk and the drop), and keeps only the iterations planned by then;
-- under load the hauler puts one or two items in and the rest is dropped next to the storage when the errand ends. Now
-- this one loop gets 5 s (or the seconds given). The loop still ends at once when the backpack is empty (its break
-- condition), or when no item left in it fits the storage (its filter; 1.1 item 19: leftovers of backpack_to_storage),
-- so only an iteration that is still planning waits longer. Not more than 5 s by default: a restock errand
-- has MAX_CONSIDER_DURATION_MS of game time to start (execute_restock_errand_action.lua:72), 7.5 s of real time at 4x.
-- Restock errand failures are counted (one line a minute at most). In ACE games ACE's override of this file is loaded
-- (span check fails) and PATCH 35 does this instead. Off: mods.stonehearth_expanded_bugfix.backpack_unload_wait = false (or a number
-- of seconds).
-- With the other mod (D.0, the user 2026-12-11: our 5 s replaces the other mod's 30 s): decided at the first game loop, ours goes over the other mod's
-- (see install below); the errand failure count stays off.
local FILL_STOCK_FILE = 'stonehearth/ai/actions/fill_storage_from_backpack_action.lua'

local function fix_backpack_unload_wait()
   local mode = config('backpack_unload_wait', true, function(v) return type(v) == 'number' and v > 0 end)
   if mode ~= true and type(mode) ~= 'number' then
      return 'off (mods.stonehearth_expanded_bugfix.backpack_unload_wait = false; default true, or the wait in seconds)'
   end
   local wait_ms = (type(mode) == 'number' and mode or 5) * 1000
   local ok, factory = pcall(radiant.mods.load_script, FILL_STOCK_FILE)
   if not ok or type(factory) ~= 'table' or type(factory._activity_sequence) ~= 'table' then
      return 'FillStorageFromBackpack not found'
   end
   local params
   for _, activity in ipairs(factory._activity_sequence) do
      local looper = activity.name == 'stonehearth:loop' and type(activity.args) == 'table' and activity.args.looper
      if looper and type(looper.get_args) == 'function' then
         params = looper:get_args()
         break
      end
   end
   if type(params) ~= 'table' or params.name ~= 'empty backpack' or params.break_timeout ~= 2000
         or factory.does ~= 'stonehearth:fill_storage_from_backpack'
         or not same_span(params.break_condition, FILL_STOCK_FILE, 22, 24) then
      return 'the backpack unload loop is not the stock one (' .. FILL_STOCK_FILE .. ':22-24, "empty backpack", break_timeout 2000; in ACE games stonehearth_expanded_ace PATCH 35 does this)'
   end
   local function install(with_other)
      local n = { checks = 0, errand_failures = 0, none_fit = 0 }
      stonehearth_expanded_bugfix._backpack_unload_wait = n                            -- (offline test)
      local report = every_minute('backpack_unload_wait', function()
         return string.format('%d backpack unload steps planned with the longer wait so far (%d loops ended at once: no item left in the backpack fits that storage); %d restock errands failed (timed out) meanwhile (compare with the switch off)',
               n.checks, n.none_fit, n.errand_failures)
      end)
      -- The loop also ends when no item still in the think-time backpack passes the step's filter. Exact: the next
      -- iteration's pickup_item_type_from_backpack think (stock 34-52) would find none, and the loop would only wait out its
      -- break_timeout and keep the same iterations. Items the storage does not take (backpack_to_storage's leftovers) would
      -- otherwise hold every restock errand's unload for the whole wait (1.1 item 19 review). The filter comes in the loop's
      -- own arguments: an ARGS placeholder, replaced from the action's arguments at every loop start (loop_action.lua 153).
      local FILTER = 'stonehearth_expanded_filter_fn'
      if params[FILTER] == nil then
         local okp, ph = pcall(function() return stonehearth.ai.ARGS.filter_fn end)
         if okp and ph ~= nil then params[FILTER] = ph end
      end
      local function none_fit(ai, args)
         local filter_fn = type(args) == 'table' and args[FILTER]
         local state = type(filter_fn) == 'function' and ai and ai.CURRENT
         local items = state and state.storage and state.storage.items
         if type(items) ~= 'table' then
            return false
         end
         for _, item in pairs(items) do
            local okf, fits = pcall(filter_fn, item)
            if not okf or fits then
               return false
            end
         end
         n.none_fit = n.none_fit + 1
         report()
         return true
      end
      local stock_condition = params.break_condition
      params.break_condition = function(ai, entity, args)
         n.checks = n.checks + 1
         return stock_condition(ai, entity, args) or none_fit(ai, args)
      end
      params.break_timeout = wait_ms
      -- count restock errand failures (only counted: the call goes on to whatever mark_errand_failed is in force). Not
      -- with the other mod, as PATCH 35: a count only, and the other mod's own fixes of mark_errand_failed sit there
      if not with_other then
         local okr, RD = pcall(radiant.mods.require, 'stonehearth.services.server.inventory.restock_director')
         if okr and type(RD) == 'table' and type(RD.mark_errand_failed) == 'function' then
            local inner_mark = RD.mark_errand_failed
            RD.mark_errand_failed = function(self, ...)
               n.errand_failures = n.errand_failures + 1
               report()
               return inner_mark(self, ...)
            end
         end
      end
      -- With the other mod (D.0): the other mod's fix wraps stock LooperAction:get_break_timeout (loop_action.lua 134-137) and answers 30 s
      -- for every loop named "empty backpack"; that is all that fix does. Ours goes over it (installed at the first game
      -- loop, after the other mod's): our loop (that name, our wait) gets stock's answer, its own break_timeout; any other loop is
      -- passed on to the other mod's wrapper unchanged.
      local over
      if with_other then
         local okl, LA = pcall(radiant.mods.require, 'stonehearth.ai.actions.loop_action')
         over = okl and type(LA) == 'table' and PAIRS.file('backpack_unload_wait', LA.get_break_timeout)
         if over then
            local inner = LA.get_break_timeout
            LA.get_break_timeout = function(self, ...)
               local args = type(self) == 'table' and rawget(self, '_args')
               if type(args) == 'table' and args.name == 'empty backpack' and args.break_timeout == wait_ms then
                  return args.break_timeout                -- (stock's answer, loop_action.lua 135-136)
               end
               return inner(self, ...)
            end
         end
      end
      log(string.format('backpack_unload_wait: on (each item of a backpack unload may take %d s to plan, stock: 2 s; the loop ends at once when no backpack item fits the storage%s; %s%s)',
            wait_ms / 1000, params[FILTER] == nil and ' - NOT: no ARGS placeholder' or '',
            with_other and 'restock errand failures not counted (the other mod)' or 'restock errand failures counted',
            over and ('; ours goes over the other mod\'s fix (' .. over .. '), which would make it 30 s') or ''))
   end
   if PAIRS.installed() then
      return PAIRS.later('backpack_unload_wait', function() install(true) end)
   end
   install(false)
end

-- GUARD dispatch_abandon_keep (on by default, GAMEPLAY, the user 2026-11-26; catalogue H4) ------------------
-- Stock services/server/game_master/controllers/encounters/dispatch_quest_encounter.lua: the quest dialog always has an
-- Abandon button, and _on_abandon (124-131) destroys the quest's bulletin; only a quest whose data has an
-- "abandon_out_edge" then moves its arc on. Four quests have none (stock amberstone 30_geomancy_quest,
-- 40_recipe_sharing_quest, 50_titan_weapon_quest; ACE 11_shook_down_quest_c), so Abandon deleted them for good and their
-- arc never went on. Now an abandon request for such a quest keeps it (bulletin and quest as they are, one log line),
-- and the dialog shows no Abandon button for it (our baked stock dispatch_quest_dialog.js; ACE's copy of the dialog:
-- stonehearth_expanded_ace PATCH 107, the same switch). Quests with an abandon edge are unchanged. The switch is
-- mods.stonehearth.stonehearth_expanded_dispatch_abandon_keep (the UI parts read the same key): off = stock. ACE does not override
-- this Lua file (only the dialog).
local DISPATCH_FILE = 'stonehearth/services/server/game_master/controllers/encounters/dispatch_quest_encounter.lua'

local function stonehearth_switch(name, default)   -- mods.stonehearth.stonehearth_expanded_<name>, read by config() (the one rule)
   return config('mods.stonehearth.stonehearth_expanded_' .. name, default)
end
stonehearth_expanded_bugfix._stonehearth_switch = stonehearth_switch              -- (offline test)

-- D.0 (2026-12-11, the user's rule: ours overtakes the other mod's twin, the other mod's fixes of other bugs keep running): the other mod's fix
-- (v547_dispatch_abandon.lua) is the twin: it wraps _on_abandon and keeps four known quests (by their text). In games
-- with ACE, the other mod's fix (v546_onceonly.lua, another bug: a dispatch quest's journal) also wraps _on_abandon first; it
-- checks at its install that the slot is stock's, and for a quest without an abandon edge it runs stock's unchanged. Ours
-- never takes the slot: it goes over whatever of these is there (stock's, the twin's, the twin's over either), returns first
-- for a quest without an abandon edge (any quest, not only the four) and passes every other request on, so the twin keeps
-- its part. Without ACE the other mod installs the twin only, at radiant:required_loaded: ours goes over it at apply (the other mod first) or
-- 's own check skips it (ours first). With ACE the other mod installs inside ACE's event: there ours is put in at the first
-- game loop, so the twin always finds stock's at its install.
local function fix_dispatch_abandon_keep()
   if stonehearth_switch('dispatch_abandon_keep', true) ~= true then
      return 'off (mods.stonehearth.stonehearth_expanded_dispatch_abandon_keep = 0; default 1)'
   end
   local ok, DQ = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.encounters.dispatch_quest_encounter')
   if not ok or type(DQ) ~= 'table' then
      return 'DispatchQuest not found'
   end
   local function twin_file(fn)
      return PAIRS.file('dispatch_abandon_keep', fn) or (PAIRS.holds(fn, 'v546_onceonly.lua') and 'v546_onceonly.lua') or nil
   end
   local function stock_or_other(fn)
      return same_span(fn, DISPATCH_FILE, 124, 131) or twin_file(fn) ~= nil
   end
   local n = { kept = 0 }
   local function install()
      stonehearth_expanded_bugfix._dispatch_abandon_keep = n                        -- (offline test)
      local inner = DQ._on_abandon
      local over = twin_file(inner)
      DQ._on_abandon = function(self, session, request, ...)
         local info = self._sv._info
         if type(info) == 'table' and not info.abandon_out_edge then
            n.kept = n.kept + 1                                         -- [stonehearth_expanded] stock deletes the quest for good
            log(string.format('dispatch_abandon_keep: an abandon request for a quest without an abandon edge (%s) kept the quest',
                  tostring(info.title or info.ctx_registration_variable or '?')))
            return
         end
         return inner(self, session, request, ...)
      end
      if over then
         log('dispatch_abandon_keep: ours goes over the other mod\'s _on_abandon (' .. over
               .. '); quests with an abandon edge pass on to it')
      end
      log('dispatch_abandon_keep: on (a dispatch quest without an abandon edge keeps its quest; its dialog shows no Abandon)')
   end
   if PAIRS.installed() and PAIRS.ace() then
      return PAIRS.later('dispatch_abandon_keep', function()
         if not stock_or_other(DQ._on_abandon) then
            return '_on_abandon is held by ' .. PAIRS.where(DQ._on_abandon) .. ', neither stock nor the other mod\'s fixes: ours stays out'
         end
         install()
      end)
   end
   if not stock_or_other(DQ._on_abandon) then
      return 'DispatchQuest:_on_abandon is not the stock one (' .. DISPATCH_FILE .. ':124-131)'
   end
   install()
end

-- BUILD SITES (shared by build_site_drops and sleep_off_build_site; user request 2026-11-26 + ) ---------------
-- An active build site is a building2 building whose status is BUILDING or PAUSED (data/constants.json building_status 2
-- / 3: its structures, scaffolding and ladders stand in the world), in the box stock's completion job uses for "around
-- the building": its bounds grown by 2 (building_completion_job.lua:33-34). A spot outside the site: the columns just
-- outside that box, nearest first, each dropped to its standable point from the building's floor level, outside every
-- active box and not above the box's top.
local SITE = { grow = 2, tries = 96 }
local function site_boxes()
   local out = {}
   local svc = stonehearth and rawget(stonehearth, 'building')
   if type(svc) ~= 'table' or type(svc.get_buildings) ~= 'function' then
      return out
   end
   local statuses = stonehearth.constants.building.building_status
   local ok, buildings = pcall(svc.get_buildings, svc)
   if not ok or not buildings then
      return out
   end
   local g = SITE.grow
   for _, b in buildings:each() do
      local bc = b and b:is_valid() and b:get_component('stonehearth:build2:building')
      local st = bc and bc:get_building_status()
      if st == statuses.BUILDING or st == statuses.PAUSED then
         local okb, bounds = pcall(bc.get_bounds, bc)
         if okb and bounds and bounds.max.x > bounds.min.x and bounds.max.y > bounds.min.y and bounds.max.z > bounds.min.z then
            out[#out + 1] = { id = b:get_id(), floor_y = bounds.min.y,
                              x0 = bounds.min.x - g, y0 = bounds.min.y - g, z0 = bounds.min.z - g,
                              x1 = bounds.max.x + g, y1 = bounds.max.y + g, z1 = bounds.max.z + g }
         end
      end
   end
   return out
end
local function in_box(b, p)
   return p.x >= b.x0 and p.x < b.x1 and p.y >= b.y0 and p.y < b.y1 and p.z >= b.z0 and p.z < b.z1
end
local function site_at(p, boxes)
   for _, b in ipairs(boxes or site_boxes()) do
      if in_box(b, p) then
         return b, boxes
      end
   end
   return nil, boxes
end
-- the nearest spot outside the site box b from p, standable for entity (the item, or the citizen that walks there)
local function spot_outside(b, p, entity, boxes)
   local Point3 = _radiant.csg.Point3
   local cands = {}
   local function add(x, z)
      cands[#cands + 1] = { x = x, z = z, d = math.abs(x - p.x) + math.abs(z - p.z) }
   end
   for x = b.x0 - 1, b.x1 do
      add(x, b.z0 - 1)
      add(x, b.z1)
   end
   for z = b.z0, b.z1 - 1 do
      add(b.x0 - 1, z)
      add(b.x1, z)
   end
   table.sort(cands, function(u, v)
      if u.d ~= v.d then return u.d < v.d end
      if u.x ~= v.x then return u.x < v.x end
      return u.z < v.z
   end)
   for i = 1, math.min(#cands, SITE.tries) do
      local c = cands[i]
      local ok, s = pcall(function() return _physics:get_standable_point(entity, Point3(c.x, b.floor_y + 1, c.z)) end)
      if ok and s and s.y < b.y1 and radiant.terrain.is_standable(entity, s) and not site_at(s, boxes) then
         return s
      end
   end
   return nil
end
SITE.boxes, SITE.at, SITE.spot_outside = site_boxes, site_at, spot_outside
stonehearth_expanded_bugfix._site = SITE                                                -- (offline test; stonehearth_expanded_ace)

-- FIX build_site_drops (on by default, GAMEPLAY; user request 2026-11-26: no items dropped or left on an ongoing build) ---
-- Every way a carried or held item is put down where its holder stands (stock 1.1.0.949; Workshop ACE 0.9.6.21b and
-- 0.9.6.22 override none of these, ACE's own drops go through them, except its _drop_equipment: stonehearth_expanded_ace):
--   drop_carrying_now_action.lua:35-62 DropCarryingNow:run: stonehearth:drop_carrying_now, used before sleeping on the
--     ground, passing out (ACE), combat, eating, talking, a job change with a talisman, harvest, mining, restock and
--     fabricate starts, the idle "drop what I carry" (stock and ACE: drop_backpack_contents_on_ground drops the backpack
--     one item at a time through it), ACE's drop-and-pickup actions;
--   maybe_drop_carrying_now.lua:37-67 MaybeDropCarryingNow:run: a builder carrying the wrong material puts it down;
--   incapacitation_component.lua:209-228 _drop_carried (carried item + backpack) and :159-189 _drop_equipment (equipment)
--     when a citizen is incapacitated or dies;
--   radiant/modules/entities.lua:1007-1021 drop_carrying_nearby: a citizen leaving the town (multiplayer disconnect,
--     town.lua:1547) or starting to help another town (work_order_component.lua:177).
-- Now, when such an item lands inside an active build site's box, it is placed at the nearest spot outside it instead
-- (the drop itself, its animation and everything else as stock). Not changed: deliberate placements (drop_carrying_at /
-- adjacent / into storage, a player's place-item command, ACE's material delivery), a creature that is carried (rescue),
-- items a destroyed storage spills (storage drop_all outside the incapacitation path), and the town's own leftover sweep
-- at completion (stock already teleports those to the landing point). No spot outside within reach: the item stays as
-- stock dropped it (counted).
local INCAP_FILE = 'stonehearth/components/incapacitation/incapacitation_component.lua'
local SITE_DROPS = { moved = 0, no_spot = 0 }

local function relocate_off_site(item, why)
   if not item or not item:is_valid() or item:get_component('stonehearth:ai') then
      return false
   end
   local loc = radiant.entities.get_world_grid_location(item)
   if not loc then
      return false
   end
   local b, boxes = site_at(loc)
   if not b then
      return false
   end
   local s = spot_outside(b, loc, item, boxes)
   if not s then
      SITE_DROPS.no_spot = SITE_DROPS.no_spot + 1
      return false
   end
   radiant.terrain.place_entity_at_exact_location(item, s)
   SITE_DROPS.moved = SITE_DROPS.moved + 1
   if SITE_DROPS.report then SITE_DROPS.report() end
   return true
end
SITE.relocate = relocate_off_site

local function fix_build_site_drops()
   if not config('build_site_drops', true) then
      return 'off (mods.stonehearth_expanded_bugfix.build_site_drops = false)'
   end
   if not (stonehearth and rawget(stonehearth, 'building')) then
      return 'no building service'
   end
   SITE_DROPS.report = every_minute('build_site_drops', function()
      return string.format('%d items put down on an active build site placed outside it instead; %d with no spot outside (left as dropped)',
            SITE_DROPS.moved, SITE_DROPS.no_spot)
   end)
   stonehearth_expanded_bugfix._site_drops = SITE_DROPS                                 -- (offline test)
   local pieces = {}
   local function carried_by(entity)
      local c = radiant.entities.get_carrying(entity)
      return (c and c:is_valid()) and c or nil
   end
   -- a drop that runs its holder's AI: post-place what it put down
   local function wrap_drop_run(file, first, last, label)
      local ok, A = pcall(radiant.mods.load_script, file)
      if not ok or type(A) ~= 'table' or not same_span(A.run, file, first, last) then
         pieces[#pieces + 1] = label .. ' not the stock one (' .. file .. ':' .. first .. '-' .. last .. ')'
         return
      end
      local stock_run = A.run
      function A:run(ai, entity, args)
         local carried = carried_by(entity)
         local r = stock_run(self, ai, entity, args)
         if carried and carried_by(entity) ~= carried then
            relocate_off_site(carried)
         end
         return r
      end
      SITE_DROPS.wrapped = SITE_DROPS.wrapped or {}
      SITE_DROPS.wrapped[file] = A.run                            -- (task_start_backpack accepts this wrapper of stock's run)
      pieces[#pieces + 1] = label
   end
   wrap_drop_run('stonehearth/ai/actions/drop_carrying_now_action.lua', 35, 62, 'drop_carrying_now')
   wrap_drop_run('stonehearth/ai/actions/maybe_drop_carrying_now.lua', 37, 67, 'maybe_drop_carrying_now')
   local okc, IC = pcall(radiant.mods.require, 'stonehearth.components.incapacitation.incapacitation_component')
   if okc and type(IC) == 'table' and same_span(IC._drop_carried, INCAP_FILE, 209, 228) then
      local stock_drop = IC._drop_carried
      function IC:_drop_carried(...)
         local carried = carried_by(self._entity)
         local storage = self._entity:get_component('stonehearth:storage')
         local held = {}
         if storage then
            for _, item in pairs(storage:get_items() or {}) do held[#held + 1] = item end
         end
         local r = stock_drop(self, ...)
         if carried then relocate_off_site(carried) end
         for _, item in ipairs(held) do relocate_off_site(item) end
         return r
      end
      pieces[#pieces + 1] = 'incapacitation carried + backpack'
   else
      pieces[#pieces + 1] = 'incapacitation _drop_carried not the stock one (' .. INCAP_FILE .. ':209-228)'
   end
   -- (ACE replaces _drop_equipment with its own: its twin is stonehearth_expanded_ace PATCH 109)
   if okc and type(IC) == 'table' and same_span(IC._drop_equipment, INCAP_FILE, 159, 189) then
      local stock_equip = IC._drop_equipment
      function IC:_drop_equipment(...)
         local ec = self._entity:get_component('stonehearth:equipment')
         local held = {}
         if ec and ec.get_all_dropable_items then
            for _, item in pairs(ec:get_all_dropable_items() or {}) do held[#held + 1] = item end
         end
         local r = stock_equip(self, ...)
         for _, item in ipairs(held) do relocate_off_site(item) end
         return r
      end
      pieces[#pieces + 1] = 'incapacitation equipment'
   else
      pieces[#pieces + 1] = 'incapacitation _drop_equipment not the stock one (ACE: PATCH 109)'
   end
   if same_span(radiant.entities.drop_carrying_nearby, 'radiant/modules/entities.lua', 1007, 1021) then
      local stock_nearby = radiant.entities.drop_carrying_nearby
      radiant.entities.drop_carrying_nearby = function(entity, ...)
         local carried = carried_by(entity)
         local r = stock_nearby(entity, ...)
         if carried then relocate_off_site(carried) end
         return r
      end
      pieces[#pieces + 1] = 'drop_carrying_nearby'
   else
      pieces[#pieces + 1] = 'drop_carrying_nearby not the stock one (radiant/modules/entities.lua:1007-1021)'
   end
   log('build_site_drops: on (' .. table.concat(pieces, '; ') .. ')')
end

-- FIX sleep_off_build_site (on by default, GAMEPLAY; the twins; user decision 2026-11-26) --------------
-- An exhausted citizen without a bed lies down where it stands (sleep_when_exhausted_action.lua: wait for sleepiness
-- >= MIN_SLEEPINESS_TO_SLEEP_ON_GROUND, set the sleeping posture, stonehearth:sleep_exhausted = drop what it carries,
-- yawn, lie down): on scaffolding, a ladder or an unfinished roof, where it then sleeps through the end of the build
-- (buildfix unveil_rescue gets such sleepers down afterwards). Now a step runs between the wait and the posture:
-- standing in an active build site's box (see BUILD SITES) with a spot outside it that the engine's topology strictly
-- connects to where it stands, it first walks there (stonehearth:goto_location), then lies down as stock. Anywhere
-- else, or with no connected spot (the topology not coloured yet counts as not connected), the step does nothing and it
-- lies down where it stands, as stock. The step is an action of its own (stonehearth:stonehearth_expanded_leave_build_site), added to
-- every entity that is given the stock action (ai_component.lua:244-253 add_action; packs are added again at every
-- load) and put into the stock compound's sequence (its shape checked); stonehearth_expanded_ace PATCH 108 puts it into
-- ACE's pass-out the same way. Beds, sleep on purpose and every other decision as stock.
-- One walk per exhaustion (1.1, player report 2026-12-10 "hearthlings stop working", GitHub issue #12: citizens stood in
-- place at night): the topology's "connected" does not promise a path (doors, drops, colours behind a building change,
-- the path search's cost limit), and a walk with no way off either failed (the compound failed, started again, the
-- sleepiness wait passed at once, the same walk again) or waited for a path forever: the citizen never lay down, and
-- sleep outranks work then. Now a walk that has not moved the citizen for NO_PATH of pathfinder time (game time / game
-- speed, as backpack_to_storage's trips), or stood still for STILL after it moved, is given up (the AI aborted, counted),
-- and a citizen whose walk did not end at the spot (given up, failed, stopped) lies down where it stands (as stock) at
-- every run within FORGET of game time since then: one walk per exhaustion. A walk that arrives is forgotten. None of it
-- is saved.
local LEAVE_SITE = { uris = { ['stonehearth:actions:sleep_when_exhausted'] = true }, walked = 0, stayed = 0,
                     gave_up = 0, again = 0, tried = {}, trieds = 0, durations = {},
                     CHECK = '1m', NO_PATH = '1h', STILL = '30m', FORGET = '6h' }
local SLEEP_EXHAUSTED_FILE = 'stonehearth/ai/actions/sleeping/sleep_when_exhausted_action.lua'

-- game time now; a duration of LEAVE_SITE (game seconds, parsed once); the game speed (pathfinder time = game time / it)
function LEAVE_SITE.now()
   local ok, now = pcall(stonehearth.calendar.get_elapsed_time, stonehearth.calendar)
   return ok and type(now) == 'number' and now or 0
end
function LEAVE_SITE.dur(name)
   local d = LEAVE_SITE.durations[name]
   if d == nil then
      local ok, v = pcall(stonehearth.calendar.parse_duration, stonehearth.calendar, LEAVE_SITE[name])
      d = ok and type(v) == 'number' and v or 3600
      LEAVE_SITE.durations[name] = d
   end
   return d
end
function LEAVE_SITE.speed()
   local ok, speed = pcall(function() return stonehearth.game_speed:get_game_speed() end)
   if ok and type(speed) == 'number' and speed > 1 then return speed end
   return 1
end
-- a walk of this citizen began within FORGET and did not arrive
function LEAVE_SITE.walked_recently(eid, now)
   local t = LEAVE_SITE.tried[eid]
   return t ~= nil and now - t < LEAVE_SITE.dur('FORGET')
end
function LEAVE_SITE.remember(eid, now)
   if LEAVE_SITE.tried[eid] == nil then
      if LEAVE_SITE.trieds >= 1024 then LEAVE_SITE.tried, LEAVE_SITE.trieds = {}, 0 end
      LEAVE_SITE.trieds = LEAVE_SITE.trieds + 1
   end
   LEAVE_SITE.tried[eid] = now
end
function LEAVE_SITE.forget(eid)
   if LEAVE_SITE.tried[eid] ~= nil then
      LEAVE_SITE.tried[eid], LEAVE_SITE.trieds = nil, LEAVE_SITE.trieds - 1
   end
end
-- the walk's watchdog (every CHECK of game time; ended by the run or the action's stop)
function LEAVE_SITE.unwatch(self)
   local w = rawget(self, '_stonehearth_expanded_leave_watch')
   self._stonehearth_expanded_leave_watch = nil
   if w and w.interval then pcall(w.interval.destroy, w.interval) end
end
function LEAVE_SITE.watch(self, ai, entity)
   LEAVE_SITE.unwatch(self)
   local w = { last = LEAVE_SITE.now(), waited = 0, moved = false, pos = radiant.entities.get_world_grid_location(entity) }
   local ok, interval = pcall(stonehearth.calendar.set_interval, stonehearth.calendar, 'stonehearth_expanded leave build site',
                              LEAVE_SITE.CHECK, function()
      if rawget(self, '_stonehearth_expanded_leave_watch') ~= w then return end
      if not entity:is_valid() then
         LEAVE_SITE.unwatch(self)
         return
      end
      local now = LEAVE_SITE.now()
      local dt = now - w.last
      if dt > 0 then w.waited = w.waited + dt / LEAVE_SITE.speed() end
      w.last = now
      local here = radiant.entities.get_world_grid_location(entity)
      if here and w.pos and (here.x ~= w.pos.x or here.y ~= w.pos.y or here.z ~= w.pos.z) then
         w.pos, w.moved, w.waited = here, true, 0
         return
      end
      if w.waited >= LEAVE_SITE.dur(w.moved and 'STILL' or 'NO_PATH') then
         LEAVE_SITE.gave_up = LEAVE_SITE.gave_up + 1
         LEAVE_SITE.remember(entity:get_id(), now)   -- FORGET from the give-up (a long walk may outlast it)
         LEAVE_SITE.unwatch(self)
         if LEAVE_SITE.report then LEAVE_SITE.report() end
         pcall(ai.abort, ai, 'stonehearth_expanded: no way off the build site; lying down here')
      end
   end)
   if ok and interval then
      w.interval = interval
      self._stonehearth_expanded_leave_watch = w
   end
end

-- the step's action class (made once, when the hook is installed)
local function leave_action()
   if LEAVE_SITE.action then
      return LEAVE_SITE.action
   end
   local LeaveBuildSite = radiant.class()
   LeaveBuildSite.name = 'leave the build site before lying down (stonehearth_expanded_bugfix)'
   LeaveBuildSite.does = 'stonehearth:stonehearth_expanded_leave_build_site'
   LeaveBuildSite.args = {}
   LeaveBuildSite.priority = 0
   -- Ready at once (no thinking of its own); it decides when it runs, from where the citizen stands then (the compound
   -- can be chosen a while after it got ready, and the citizen may have walked onto or off a site meanwhile).
   function LeaveBuildSite:start_thinking(ai, entity, args)
      ai:set_think_output()
   end
   function LeaveBuildSite:run(ai, entity, args)
      local ok, target = pcall(function()
            local here = radiant.entities.get_world_grid_location(entity)
            if not here then return nil end
            local b, boxes = site_at(here)
            if not b then return nil end
            local s = spot_outside(b, here, entity, boxes)
            if s and _radiant.sim.topology.are_strictly_connected(here, s, 0) then
               return s
            end
            LEAVE_SITE.stayed = LEAVE_SITE.stayed + 1
            return nil
         end)
      if not ok or not target then
         return                                -- off any site, or no connected spot outside: lie down here, as stock
      end
      local eid, now = entity:get_id(), LEAVE_SITE.now()
      if LEAVE_SITE.walked_recently(eid, now) then
         LEAVE_SITE.again = LEAVE_SITE.again + 1  -- this exhaustion's walk did not get there: lie down here, as stock
         if LEAVE_SITE.report then LEAVE_SITE.report() end
         return
      end
      LEAVE_SITE.walked = LEAVE_SITE.walked + 1
      if LEAVE_SITE.report then LEAVE_SITE.report() end
      LEAVE_SITE.remember(eid, now)
      LEAVE_SITE.watch(self, ai, entity)
      ai:execute('stonehearth:goto_location', { reason = 'leave the build site before lying down', location = target })
      LEAVE_SITE.unwatch(self)
      LEAVE_SITE.forget(eid)                   -- arrived
   end
   function LeaveBuildSite:stop(ai, entity, args)
      if rawget(self, '_stonehearth_expanded_leave_watch') and entity and entity:is_valid() then
         LEAVE_SITE.remember(entity:get_id(), LEAVE_SITE.now())   -- stopped on the way (failed, aborted): FORGET from now
      end
      LEAVE_SITE.unwatch(self)
   end
   LEAVE_SITE.action = LeaveBuildSite
   return LeaveBuildSite
end

-- the compound's sequence: the activity names (and the wait's / posture's args) must be exactly these
local function insert_leave_step(factory, shape)
   local seq = type(factory) == 'table' and rawget(factory, '_activity_sequence')
   if type(seq) ~= 'table' or #seq ~= #shape then
      return false
   end
   for i, want in ipairs(shape) do
      local a = seq[i]
      if type(a) ~= 'table' or a.name ~= want.name then
         return false
      end
      for k, v in pairs(want.args or {}) do
         if type(a.args) ~= 'table' or a.args[k] ~= v then
            return false
         end
      end
   end
   table.insert(seq, 2, stonehearth.ai:create_activity('stonehearth:stonehearth_expanded_leave_build_site', {}))
   return true
end
LEAVE_SITE.insert = insert_leave_step

-- The step's action is added to every entity given one of LEAVE_SITE.uris (ai_component.lua:244-253 add_action, also at
-- every load, as packs are added again). Installed once, by whichever applies first: this fix or stonehearth_expanded_ace
-- PATCH 108 (its apply can run before or after this file's: both follow required_loaded). false = could not be.
-- The same hook gives the actions of LEAVE_SITE.more (uri -> { { key, action, on } }: backpack_to_storage's unload
-- action) to every entity given that uri, once each, while its on() says so; LEAVE_SITE.hook installs the hook alone.
LEAVE_SITE.more = {}
function LEAVE_SITE.hook()
   if LEAVE_SITE.hooked ~= nil then
      return LEAVE_SITE.hooked, LEAVE_SITE.why
   end
   local okc, AIC = pcall(radiant.mods.require, 'stonehearth.components.ai.ai_component')
   if not okc or type(AIC) ~= 'table' or not same_span(AIC.add_action, 'stonehearth/components/ai/ai_component.lua', 244, 253) then
      LEAVE_SITE.hooked, LEAVE_SITE.why = false, 'AIComponent.add_action is not the stock one (stonehearth/components/ai/ai_component.lua:244-253)'
      return false, LEAVE_SITE.why
   end
   local stock_add = AIC.add_action
   function AIC:add_action(uri, ...)
      local r = stock_add(self, uri, ...)
      if LEAVE_SITE.action then                        -- (made by ensure: the build-site step wanted)
         if LEAVE_SITE.uris[uri] and not rawget(self, '_stonehearth_expanded_leave_site') then
            rawset(self, '_stonehearth_expanded_leave_site', true)
            self:add_custom_action(LEAVE_SITE.action)
         end
      end
      local more = LEAVE_SITE.more[uri]
      if more then
         for _, m in ipairs(more) do
            if not rawget(self, m.key) and m.on() then
               rawset(self, m.key, true)
               self:add_custom_action(m.action)
            end
         end
      end
      return r
   end
   LEAVE_SITE.hooked = true
   return true
end
function LEAVE_SITE.ensure()
   local hooked, why = LEAVE_SITE.hook()
   if hooked then
      leave_action()
   end
   return hooked, why
end
LEAVE_SITE.report = every_minute('sleep_off_build_site', function()
   return string.format('%d exhausted citizens walked off an active build site before lying down (%d walks given up: no way off; %d lay down there after their walk did not get off); %d had no connected spot outside (lay down there)',
         LEAVE_SITE.walked, LEAVE_SITE.gave_up, LEAVE_SITE.again, LEAVE_SITE.stayed)
end)
stonehearth_expanded_bugfix._leave_site = LEAVE_SITE                                     -- (offline test; stonehearth_expanded_ace PATCH 108)

local function fix_sleep_off_build_site()
   if not config('sleep_off_build_site', true) then
      return 'off (mods.stonehearth_expanded_bugfix.sleep_off_build_site = false)'
   end
   if not (stonehearth and rawget(stonehearth, 'building')) then
      return 'no building service'
   end
   local okf, by_path = pcall(radiant.mods.load_script, SLEEP_EXHAUSTED_FILE)
   local oka, by_alias = pcall(radiant.mods.load_script, 'stonehearth:actions:sleep_when_exhausted')
   if not okf or not oka or type(by_path) ~= 'table' or by_path ~= by_alias then
      return 'the AI\'s sleep_when_exhausted is not the stock file (' .. SLEEP_EXHAUSTED_FILE .. ')'
   end
   local shape = { { name = 'stonehearth:wait_for_expendable_resource_above',
                     args = { resource_name = 'sleepiness', value = stonehearth.constants.sleep.MIN_SLEEPINESS_TO_SLEEP_ON_GROUND } },
                   { name = 'stonehearth:set_posture', args = { posture = 'stonehearth:sleeping' } },
                   { name = 'stonehearth:sleep_exhausted' } }
   local hooked, why = LEAVE_SITE.ensure()
   if not hooked then
      return why
   end
   if not insert_leave_step(by_path, shape) then
      return 'sleep_when_exhausted\'s steps are not the stock ones (wait for sleepiness, sleeping posture, sleep_exhausted)'
   end
   log('sleep_off_build_site: on (an exhausted citizen on an active build site walks off it before lying down)')
end

-- FIX wrong_material_backpack (on by default, GAMEPLAY; 1.1 item 19, user report: hearthlings drop what they carry when
-- they start another task) -----------------------------------------------------------------------------------------------
-- maybe_drop_carrying_now.lua (stonehearth:maybe_drop_carrying_now; stock fabricate_chunk_action.lua:197, ACE's
-- collect_building_material.lua:85 - ACE uses the stock file): a builder whose next chunk needs another material put the
-- one it carried on the ground where it stood, often on the scaffolding. It now goes into the builder's backpack when
-- the item is a backpack item (task_start_backpack's TSB.can_take), as stock's put_carrying_in_backpack does
-- (clear_carrying_now, e.g. before building a ladder); a full backpack takes it over its capacity by one (user
-- 2026-12-03: no item on the ground on the way to a task; backpack_to_storage's next unload takes it out; with that
-- switch off a full backpack keeps the stock drop, as before). Only a backpack already over its capacity still gets the
-- stock drop (and build_site_drops' placement): counted as forced.
-- start_thinking is stock's (12-32) with that one branch; run puts it from the hands into the backpack (TSB.stow_now:
-- an item the backpack refuses stays in the hands), or calls the run it found (stock's, or build_site_drops' wrapper of
-- it). The item keeps its owner in the backpack, as on the ground (since 2026-12-03: before, a lent worker's material
-- went to its home town; see backpack_owner).
-- FIX idle_drop_grace (on by default, GAMEPLAY; 1.1 item 19) ----------------------------------------------------------
-- drop_carrying_when_idle_action.lua (stonehearth:idle, priority 1): a citizen with anything in its hands or backpack
-- that is idle for a moment - the gap after a task while the next one is still planning its path - empties the hands
-- and the whole backpack on the spot (drop_backpack_contents_on_ground), so the items stay where the last task ended
-- (a ladder, an enemy fire pit). The idle now breathes IDLE_GRACE_BREATHS times first (stonehearth:idle:breathe, the
-- human rig's idle_breathe effect answers at frame 90: about 3 game seconds each), as ACE does once; a task that gets
-- ready meanwhile takes over and the items stay carried. A citizen still idle afterwards drops them as stock. ACE
-- replaces this run (one breath, then the drop): its twin is stonehearth_expanded_ace PATCH 110 (idle_drop_grace_ace),
-- which adds the breaths missing from ACE's one. combat_keep_backpack wraps start_thinking of the same action.
local fix_wrong_material_backpack, fix_idle_drop_grace
do   -- (its locals stay in this block: the main chunk may hold at most 200 locals)
local MAYBE_DROP_FILE = 'stonehearth/ai/actions/maybe_drop_carrying_now.lua'
local IDLE_GRACE_BREATHS = 2
local DROPS = { to_backpack = 0, over = 0, forced = 0, idle_grace_runs = 0 }
stonehearth_expanded_bugfix._carried_drops = DROPS                                    -- (offline test)

-- The owner a carried item keeps when it goes into a backpack instead of onto the ground: its own (the ground keeps it).
-- The storage's add_item without an owner gives it to the backpack's town (storage_component.lua:419-427 -> inventory
-- _add_item_internal set_player_id), so a hearthling lent to another town ("Working for") would move that town's item
-- into its home town (the lent_worker_items case). An unowned item: nil, the backpack's town, as stock's backpack.
local function backpack_owner(item)
   local okp, owner = pcall(function() return item:get_player_id() end)
   if okp and type(owner) == 'string' and owner ~= '' and stonehearth.inventory:get_inventory(owner) then
      return owner
   end
   return nil
end
-- the grace for ACE's run (stonehearth_expanded_ace PATCH 110), set when this file loads: that patch and this file's apply
-- both follow a required_loaded, in either order
stonehearth_expanded_bugfix._idle_grace = { breaths = IDLE_GRACE_BREATHS, counts = DROPS,
                                            on = function() return config('idle_drop_grace', true) == true end }

fix_wrong_material_backpack = function()
   if not config('wrong_material_backpack', true) then
      return 'off (mods.stonehearth_expanded_bugfix.wrong_material_backpack = false)'
   end
   local ok, A = pcall(radiant.mods.load_script, MAYBE_DROP_FILE)
   if not ok or type(A) ~= 'table' or type(A.run) ~= 'function' then
      return 'MaybeDropCarryingNow not found (' .. MAYBE_DROP_FILE .. ')'
   end
   if not same_span(A.start_thinking, MAYBE_DROP_FILE, 12, 32) then
      return 'MaybeDropCarryingNow:start_thinking is not the stock one (' .. MAYBE_DROP_FILE .. ':12-32)'
   end
   local report = every_minute('wrong_material_backpack', function()
      return string.format('a builder\'s wrong material put into its backpack instead of on the ground: %d (%d of them over its capacity by one); forced on the ground: %d (backpack already over its capacity or full with backpack_to_storage off, or not a backpack item)',
            DROPS.to_backpack, DROPS.over, DROPS.forced)
   end)
   local prev_run = A.run
   local tsb = rawget(stonehearth_expanded_bugfix, '_task_start_backpack')     -- (its stow_now; set when the file loads)
   function A:start_thinking(ai, entity, args)                -- stock 12-32, plus the backpack branch
      self._should_drop = false
      self._shexp_backpack = false
      local carrying = ai.CURRENT.carrying
      if not carrying then
         ai:set_think_output()
         return
      end
      if radiant.entities.is_material(carrying, args.material) then
         ai:set_think_output()
         return
      end
      if args.material == stonehearth.constants.construction.NO_MATERIAL then
         ai:set_think_output()
         return
      end
      self._should_drop = true
      local storage = ai.CURRENT.storage
      if storage and tsb.can_take(carrying) then
         if not storage.full then
            storage:add_item(carrying)                          -- (as put_carrying_in_backpack_action.lua start_thinking)
         end
         self._shexp_backpack = true                            -- (a full one: over its capacity by one at the run)
      elseif storage then
         self._shexp_backpack = 'refused'                       -- (no backpack holds it: the stock drop, counted)
      end
      ai.CURRENT.carrying = nil
      ai:set_think_output()
   end
   function A:run(ai, entity, args)
      local carried = self._should_drop and self._shexp_backpack and radiant.entities.get_carrying(entity)
      if carried then
         local got = self._shexp_backpack == true and tsb.stow_now(entity, true)   -- keeps its owner, as on the ground
         if got then
            DROPS.to_backpack = DROPS.to_backpack + 1
            if got == 'over' then DROPS.over = DROPS.over + 1 end
            report()
            return
         end
         if radiant.entities.get_carrying(entity) ~= carried then
            return
         end
         DROPS.forced = DROPS.forced + 1
         report()
      end
      return prev_run(self, ai, entity, args)                   -- stock's drop (build_site_drops' wrapper when on)
   end
   log('wrong_material_backpack: on (a builder\'s wrong material goes into its backpack, over its capacity by one when it is full)')
end

fix_idle_drop_grace = function()
   if not config('idle_drop_grace', true) then
      return 'off (mods.stonehearth_expanded_bugfix.idle_drop_grace = false)'
   end
   local ok, DCI = pcall(radiant.mods.require, 'stonehearth.ai.actions.drop_carrying_when_idle_action')
   if not ok or type(DCI) ~= 'table' then
      return 'DropCarryingWhenIdle not found'
   end
   if not same_span(DCI.run, IDLE_DROP_FILE, 30, 32) then
      return 'DropCarryingWhenIdle:run is not the stock one (' .. IDLE_DROP_FILE .. ':30-32; ACE\'s: stonehearth_expanded_ace PATCH 110)'
   end
   local stock_run = DCI.run
   DCI.run = function(self, ai, entity, args)
      DROPS.idle_grace_runs = DROPS.idle_grace_runs + 1
      for _ = 1, IDLE_GRACE_BREATHS do
         ai:execute('stonehearth:idle:breathe')                 -- a task that gets ready meanwhile takes over
      end
      return stock_run(self, ai, entity, args)
   end
   stonehearth_expanded_bugfix._idle_grace.wrapped = DCI.run                     -- (backpack_to_storage accepts this wrapper)
   log(string.format('idle_drop_grace: on (an idle citizen breathes %d times before it empties its hands and backpack on the ground)',
         IDLE_GRACE_BREATHS))
end

-- FIX task_start_backpack (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.task_start_backpack = false; 1.1
-- item 19 option 3) --------------------------------------------------------------------------------------------------------
-- Many task starts first put what the citizen carries on the ground (a stonehearth:drop_carrying_now step:
-- drop_carrying_now_action.lua 27-30 / 35-62). With the switch on, the steps of the task starts in TSB.stock (and
-- stonehearth_expanded_ace PATCH 112's ACE list) put it into the citizen's backpack instead, as the base game's own
-- clear_carrying_now already does before a ladder, chopping, tilling, trapping or resting in bed when there is room
-- (put_carrying_in_backpack_action.lua 13-36 / 38-55). The step keeps its activity, so every creature that runs the task
-- keeps its action: it only gets the argument stonehearth_expanded_stow, which DropCarryingNow reads. Each task start is
-- pinned by its whole step list and, where its class has one, its own start_thinking span; a start that changed keeps the
-- stock drop.
--  A full backpack (user 2026-12-03: no item goes on the ground on the way to a task): at a task start that can wait, the
--  carried item is first taken into storage (backpack_to_storage's trip to the nearest storage of the town that takes it;
--  the task then plans again from there); at one that cannot (TSB.STAY: combat, run to safety, siege, a party's march, the
--  clear_carrying_now fallback, a conversation, the safety-point wait), or when no storage takes it, it goes into the
--  backpack over its capacity by TSB.OVER (storage_component.lua add_item's force_add, as stock's food decay puts rotten
--  food into a full storage) and the next unload takes it out (only while backpack_to_storage unloads: with it off a full
--  backpack keeps the stock drop, TSB.over_ok). Only a backpack already over its capacity, or an item a backpack cannot
--  hold (a creature, a root form with an icon), still puts it on the ground: counted as forced. A forced add calls the
--  AI's reconsider_entity for the item as an unforced add_item does.
--  Covered: eating (the first drop: food on the ground, from storage, from a container), sleeping (own bed, any bed, on
--  the ground), combat, run to safety, siege, mining, repair, equipment upgrade, job change, collecting a crafting
--  ingredient, party patrol / chase, admiring a fire, celebrating, a shepherd's stray / new pasture animal; the
--  clear_carrying_now fallback (clear_carrying_drop_now_action.lua, chosen when the backpack cannot take the item: before
--  a ladder, chopping, resting in bed, falling unconscious, ...); a conversation's move into position; and two drops
--  inside a run, marked by a proxy of the AI there: the safety-point wait (town_alert/wait_at_safety_point_action.lua
--  9-21) and a conversation's talk (conversation/conversation_talk_action.lua 29-39).
--  Stock as before: drops that are the point (drop_item_near_workshop, a full stack / harvest basket / teardown output,
--  feed put down in a pasture, the food container put down to eat from; drop_backpack_contents_on_ground is
--  backpack_to_storage's) and the Clear order (it never starts while carrying: clear_item_action.lua 28-34). The restock
--  errand's own drop (its step 2) is marked by backpack_to_storage (STAY).
--  The backpack only for a player's citizen (not an NPC: a thief's loot stays on the ground for the town), a real backpack
--  (storage type "backpack"), a catalog item the backpack's add_item takes (no creature, no root form with an icon); the
--  item keeps its owner (backpack_owner). Afterwards it is backpack content like any other: a task that needs it takes it
--  out (pickup_item_type's backpack proxy, e.g. a builder resuming the same material), else backpack_to_storage takes it
--  into storage at the next idle (after idle_drop_grace), workshop, patrol or training start. Counted (once a minute):
--  into the backpack (over its capacity), into storage first, forced on the ground and why, and of the put-away items
--  later put down by a plain drop, how many more than TSB.far blocks from where they were put away.
-- (one local, TSB: the main chunk may hold at most 200 locals, this block's included)
local TSB = { ARG = 'stonehearth_expanded_stow', STAY = 'stonehearth_expanded_stay', DROP = 'stonehearth:drop_carrying_now',
              DCN_FILE = 'stonehearth/ai/actions/drop_carrying_now_action.lua', far = 16, OVER = 1,
              counts = { stowed = 0, over = 0, to_storage = 0, no_backpack = 0, npc = 0, forced = 0, forced_over = 0,
                         forced_item = 0, dumped = 0, dumped_far = 0 },
              stowed_at = {}, tracked = 0 }
-- { file under stonehearth/ai/actions/, the class's pinned function (nil: the class has none), first, last, the steps,
-- stay }: steps are the compound's activities in order, "stonehearth:" left out ("ace:" = "stonehearth_ace:"); DROP = the
-- drop_carrying_now step to mark (a plain drop_carrying_now stays stock); stay: TSB.STAY (no walk to storage first)
TSB.stock = {
   { 'admire_fire_action.lua', 'start_thinking', 9, 37, 'DROP goto_entity_type reserve_entity admire_fire_adjacent' },
   { 'celebrate_congregate_action.lua', 'start_thinking', 12, 16, 'DROP goto_location' },
   { 'change_job_using_talisman_action.lua', 'start_thinking', 11, 40, 'DROP pickup_item_with_uri run_effect' },
   { 'chase_patrol_party_action.lua', 'start_thinking', 9, 20, 'abort_on_event_triggered DROP chase_entity', true },
   { 'collect_animal_for_pasture_from_world.lua', 'start_thinking', 12, 18, 'create_animal_for_pasture DROP goto_entity run_effect' },
   { 'collect_ingredient.lua', 'start_thinking', 16, 29, 'DROP pickup_ingredient call_method call_method' },
   { 'combat/combat_action.lua', nil, 0, 0, 'DROP set_posture combat', true },
   { 'find_stray_animal_action.lua', 'start_thinking', 15, 24,
     'DROP add_buff goto_entity reserve_entity turn_to_face_entity run_effect claim_animal_for_pasture' },
   { 'get_food_container_from_storage.lua', 'start_thinking', 26, 32,
     'DROP find_reachable_storage_containing_best_entity_type pickup_item_type_from_storage reserve_entity drop_carrying_now get_food_from_container_adjacent' },
   { 'get_food_from_container.lua', 'start_thinking', 27, 33,
     'DROP find_best_reachable_entity_by_type find_path_to_reachable_entity follow_path reserve_entity get_food_from_container_adjacent' },
   { 'get_food_from_storage.lua', 'start_thinking', 26, 32, 'DROP find_reachable_storage_containing_best_entity_type pickup_item_type_from_storage' },
   { 'get_food_on_ground_action.lua', 'start_thinking', 24, 30, 'DROP find_best_reachable_entity_by_type pickup_item' },
   { 'mining/dig_action.lua', 'start_thinking', 57, 59,
     'abort_on_event_triggered find_path_to_entity_type get_work_permit DROP follow_path mining:dig_adjacent' },
   { 'patrol_as_party_action.lua', 'start_thinking', 9, 20, 'abort_on_event_triggered DROP set_posture walk_in_formation log_patrol_time', true },
   { 'repair_entity_action.lua', 'start_thinking', 8, 37,
     'DROP find_path_to_entity_type abort_on_reconsider_rejected reserve_entity follow_path repair_entity_adjacent' },
   { 'siege/run_to_siege_object.lua', 'start_thinking', 8, 31, 'DROP find_path_to_entity_type follow_path combat:attack_siege_object', true },
   { 'sleeping/sleep_in_own_bed_action.lua', 'start_thinking', 13, 23, 'DROP reserve_entity goto_entity set_posture sleep_in_bed_adjacent' },
   { 'sleeping/sleep_in_unowned_bed_action.lua', nil, 0, 0, 'DROP goto_entity_type reserve_entity set_posture sleep_in_bed_adjacent' },
   { 'sleeping/sleep_on_ground_action.lua', nil, 0, 0, 'DROP run_effect run_effect set_posture sleep_on_ground_adjacent' },
   { 'town_alert/run_to_safety_action.lua', 'start_thinking', 10, 31, 'DROP find_path_to_entity_type stop_on_within_radius follow_path', true },
   { 'upgrade_equipment/upgrade_equipment_action.lua', nil, 0, 0, 'find_equipment_upgrade DROP pickup_item equip_carrying' },
   { 'clear_carrying_drop_now_action.lua', nil, 0, 0, 'DROP', true },
   { 'conversation/conversation_move_into_position_action.lua', nil, 0, 0,
     'DROP wait_until_reachable find_path_to_entity chase_entity reserve_entity turn_to_face_entity', true },
}
-- the drops inside a run: { file under stonehearth/ai/actions/, its run's first and last line } (marked STAY)
TSB.runs = {
   { 'town_alert/wait_at_safety_point_action.lua', 9, 21 },
   { 'conversation/conversation_talk_action.lua', 29, 39 },
}
-- (stonehearth_expanded_ace PATCH 112 marks ACE's task starts with TSB.mark; both applies follow a required_loaded, in
-- either order, so this is set when the file loads)
stonehearth_expanded_bugfix._task_start_backpack = TSB
TSB.on = function() return config('task_start_backpack', true) == true end
-- Task starts whose file reads, when it loads, a function ACE replaces in its monkey patching (on radiant:required_loaded,
-- like this file's _apply, in hash order). Loaded before that, the AI keeps stock's function for good:
-- sleep_in_unowned_bed_action.lua 13 takes shared_filters.make_is_unowned_available_bed_filter, and stock's filter has
-- none of ACE's checks (beds reserved for soldiers / patients, beds a task targets) and indexes a nil ownable_object on
-- ACE's beds without one (shared_filters.lua:13, an Engine Error at each load of an ACE town with a pasture bed: runs
-- 20261203_201129 on, the merge of this fix). In an ACE game these are marked once ACE's patching is done (ACE's event
-- stonehearth_ace:server:required_loaded, listened to when this file loads, so neither order misses it). Audit
-- 2026-12-04: no other file this file or stonehearth_expanded_ace loads early reads a value ACE's patching changes.
TSB.AFTER_ACE = { ['sleeping/sleep_in_unowned_bed_action.lua'] = true }
TSB.ace_patched, TSB.late = false, {}
function TSB.mark_late()
   local late = TSB.late
   TSB.late = {}
   local marked, skipped = 0, {}
   for _, s in ipairs(late) do
      local path = 'stonehearth/ai/actions/' .. s[1]
      local okm, whym = TSB.mark(path, path, s[2], s[3], s[4], s[5], s[6])
      if okm or whym == 'marked' or whym == 'ace' then
         marked = marked + 1
      else
         skipped[#skipped + 1] = s[1] .. ': ' .. tostring(whym)
      end
   end
   if #late > 0 then
      log(string.format('task_start_backpack: %d of %d task starts marked after ACE\'s monkey patching%s', marked, #late,
            #skipped > 0 and ('; stock drop kept for ' .. table.concat(skipped, '; ')) or ''))
   end
end
radiant.events.listen(radiant, 'stonehearth_ace:server:required_loaded', function()
      TSB.ace_patched = true
      local ok, err = pcall(TSB.mark_late)
      if not ok then
         log('task_start_backpack: marking after ACE\'s monkey patching failed (' .. tostring(err) .. ')')
      end
      return radiant.events.UNLISTEN
   end)

-- DropCarryingNow as the AI uses it, when its start_thinking is stock's and its run stock's or build_site_drops'
-- wrapper of it (or this fix's own wrappers, once installed); nil + why otherwise
function TSB.dcn()
   local ok, DCN = pcall(radiant.mods.load_script, TSB.DCN_FILE)
   if not ok or type(DCN) ~= 'table' then
      return nil, 'DropCarryingNow not found (' .. TSB.DCN_FILE .. ')'
   end
   if TSB.installed and DCN.start_thinking == TSB.installed.think and DCN.run == TSB.installed.run then
      return DCN
   end
   if not same_span(DCN.start_thinking, TSB.DCN_FILE, 27, 30) then
      return nil, 'DropCarryingNow:start_thinking is not the stock one (' .. TSB.DCN_FILE .. ':27-30)'
   end
   local site_run = SITE_DROPS.wrapped and SITE_DROPS.wrapped[TSB.DCN_FILE]
   if not same_span(DCN.run, TSB.DCN_FILE, 35, 62) and not (site_run ~= nil and DCN.run == site_run) then
      return nil, 'DropCarryingNow:run is neither the stock one (' .. TSB.DCN_FILE .. ':35-62) nor build_site_drops\' wrapper of it'
   end
   return DCN
end

-- the arguments, for DEBUG's argument check (ai_service.lua process_action_arguments: a NIL default is not filled in)
function TSB.declare(DCN)
   if type(DCN.args) == 'table' then
      if DCN.args[TSB.ARG] == nil then DCN.args[TSB.ARG] = { type = 'boolean', default = stonehearth.ai.NIL } end
      if DCN.args[TSB.STAY] == nil then DCN.args[TSB.STAY] = { type = 'boolean', default = stonehearth.ai.NIL } end
   end
end

-- Marks the drop step(s) of one task start. load: the script as the AI loads it (a stock path gives ACE's file where ACE
-- overrides it); file / fn / first / last: the pin of the class's own function (fn nil: none, the step list alone);
-- steps: as in TSB.stock; stay: TSB.STAY. true, or false + why ('marked': already marked, e.g. by the other mod).
function TSB.mark(load, file, fn, first, last, steps, stay)
   local DCN, why = TSB.dcn()
   if not DCN then
      return false, why
   end
   local ok, f = pcall(radiant.mods.load_script, load)
   if not ok or type(f) ~= 'table' then
      return false, 'not found'
   end
   if rawget(f, '_stonehearth_expanded_stow') then
      return false, 'marked'
   end
   local cls = rawget(f, '_base_action')
   local seq = rawget(f, '_activity_sequence')
   if type(cls) ~= 'table' or type(seq) ~= 'table' then
      return false, 'not a compound action'
   end
   if fn and not same_span(cls[fn], file, first, last) then
      local info = type(cls[fn]) == 'function' and debug.getinfo(cls[fn], 'S')
      if info and type(info.source) == 'string' and not file:find('^stonehearth_ace/') and info.source:find('stonehearth_ace/', 1, true) then
         return false, 'ace'                                   -- ACE overrides this file: PATCH 112's list
      end
      return false, fn .. ' is not ' .. file .. ':' .. first .. '-' .. last
   end
   local want, marks = {}, {}
   for token in steps:gmatch('%S+') do
      if token == 'DROP' then
         marks[#marks + 1] = #want + 1
         want[#want + 1] = TSB.DROP
      elseif token:find('^ace:') then
         want[#want + 1] = 'stonehearth_ace:' .. token:sub(5)
      else
         want[#want + 1] = 'stonehearth:' .. token
      end
   end
   if #seq ~= #want then
      return false, 'its steps changed (' .. #seq .. ' instead of ' .. #want .. ')'
   end
   for i, name in ipairs(want) do
      local a = seq[i]
      if type(a) ~= 'table' or a.name ~= name then
         return false, 'its steps changed (step ' .. i .. ')'
      end
   end
   for _, i in ipairs(marks) do
      if type(seq[i].args) == 'table' and next(seq[i].args) ~= nil then
         return false, 'its drop step has arguments (step ' .. i .. ')'
      end
   end
   TSB.declare(DCN)
   for _, i in ipairs(marks) do
      seq[i] = stonehearth.ai:create_activity(TSB.DROP, { [TSB.ARG] = true, [TSB.STAY] = stay and true or nil })
   end
   rawset(f, '_stonehearth_expanded_stow', true)
   return true
end

-- an AI whose calls of `name` without arguments get `marks` (a fresh table per call); everything else is the AI's own
function TSB.proxy(ai, name, marks)
   local function execute(_, n, args, ...)
      if n == name and (args == nil or (type(args) == 'table' and next(args) == nil)) then
         local a = {}
         for k, v in pairs(marks) do a[k] = v end
         return ai:execute(n, a, ...)
      end
      return ai:execute(n, args, ...)
   end
   return setmetatable({}, {
      __index = function(_, k)
         if k == 'execute' then return execute end
         local v = ai[k]
         if type(v) == 'function' then return function(_, ...) return v(ai, ...) end end
         return v
      end,
      __newindex = function(_, k, v) ai[k] = v end })
end

-- Marks the drop inside one action's run (TSB.runs): the run gets a proxy of the AI whose drop_carrying_now is marked
-- STAY. true, or false + why
function TSB.wrap_run(path, first, last)
   local ok, cls = pcall(radiant.mods.load_script, path)
   if not ok or type(cls) ~= 'table' then
      return false, 'not found'
   end
   if rawget(cls, '_stonehearth_expanded_stow') then
      return false, 'marked'
   end
   if not same_span(cls.run, path, first, last) then
      return false, 'run is not ' .. path .. ':' .. first .. '-' .. last
   end
   local inner = cls.run
   cls.run = function(self, ai, entity, args)
      return inner(self, TSB.proxy(ai, TSB.DROP, { [TSB.ARG] = true, [TSB.STAY] = true }), entity, args)
   end
   rawset(cls, '_stonehearth_expanded_stow', true)
   return true
end

-- what a backpack's add_item takes (storage_component.lua 382-412; ACE's add_item the same) and put_carrying_in_backpack
-- asks (a catalog item); never a creature
function TSB.can_take(item)
   if not item or not item:is_valid() or item:get_component('stonehearth:ai') then
      return false
   end
   local oku, uri = pcall(function() return item:get_uri() end)
   if not oku or not stonehearth.catalog:is_item(uri) then
      return false
   end
   if not TSB.forms_looked then
      TSB.forms_looked = true
      local okf, lib = pcall(radiant.mods.require, 'stonehearth.lib.entity_forms.entity_forms_lib')
      TSB.forms_lib = (okf and type(lib) == 'table') and lib or nil
   end
   if not TSB.forms_lib then
      return false
   end
   local root, iconic = TSB.forms_lib.get_forms(item)
   if iconic and item == root then
      return false                                          -- add_item refuses a root form that has an icon
   end
   if iconic and item == iconic and TSB.forms_lib.get_in_world_form(item) == root then
      return false                                          -- ... and an icon whose root stands in the world
   end
   return true
end

-- nil: into the backpack; else why not (a key of TSB.counts, or 'backpack_full': storage first / over its capacity)
function TSB.refusal(entity, item, think_storage)
   if not think_storage then
      return 'no_backpack'
   end
   local real = entity:get_component('stonehearth:storage')
   if not real or real:get_type() ~= 'backpack' then
      return 'no_backpack'
   end
   if not TSB.can_take(item) then
      return 'not_backpack_item'
   end
   local okn, npc = pcall(stonehearth.player.is_npc, stonehearth.player, entity)
   if not okn or npc then
      return 'npc'
   end
   if think_storage.full then
      return 'backpack_full'
   end
   return nil
end

-- Puts what the citizen carries into its backpack, as put_carrying_in_backpack_action.lua:51-54 does (the item keeps its
-- owner): 'stowed', 'over' (the backpack was full: over its capacity by at most TSB.OVER, allow_over), or nil + why
-- ('gone', 'no_backpack', 'not_backpack_item', 'over': already over its capacity, 'not_taken'). An item the backpack
-- does not take stays in the hands.
-- over its capacity only while backpack_to_storage unloads backpacks (its next unload takes the extra item out); with it
-- off, or not applied, a full backpack keeps the earlier answer: the stock drop
function TSB.over_ok()
   local bts = rawget(stonehearth_expanded_bugfix, '_backpack_to_storage')
   return type(bts) == 'table' and bts.installed ~= nil and bts.installed ~= false and bts.on() == true
end

function TSB.stow_now(entity, allow_over)
   local item = radiant.entities.get_carrying(entity)
   if not item then
      return nil, 'gone'
   end
   local storage = entity:get_component('stonehearth:storage')
   if not storage or storage:get_type() ~= 'backpack' then
      return nil, 'no_backpack'
   end
   if not TSB.can_take(item) then
      return nil, 'not_backpack_item'
   end
   local over = storage:is_full()
   if over and (not allow_over or not TSB.over_ok() or storage:get_num_items() >= storage:get_capacity() + TSB.OVER) then
      return nil, 'over'
   end
   item = radiant.entities.remove_carrying(entity)
   if not item then
      return nil, 'gone'
   end
   if storage:add_item(item, over or nil, backpack_owner(item)) then
      if over and item:is_valid() then
         -- (add_item skips this for a forced add, storage_component.lua 429-432; as an unforced add does)
         pcall(stonehearth.ai.reconsider_entity, stonehearth.ai, item, 'added item to storage')
      end
      return over and 'over' or 'stowed'
   end
   local cb = item:is_valid() and entity:get_component('stonehearth:carry_block')
   if cb then cb:set_carrying(item) end                    -- (refused: back into the hands, as remove_carrying found it)
   return nil, 'not_taken'
end

stonehearth_expanded_bugfix._fix_task_start_backpack = function()
   local other_early = PAIRS.early('task_start_backpack')
   if other_early then
      return other_early
   end
   if not TSB.on() then
      return 'off (mods.stonehearth_expanded_bugfix.task_start_backpack = false; default true)'
   end
   local DCN, why = TSB.dcn()
   if not DCN then
      return why
   end
   local marked, runs, ace, skipped = 0, 0, 0, {}
   local wait_ace = rawget(_G, 'stonehearth_ace') ~= nil and not TSB.ace_patched
   TSB.late = {}
   for _, s in ipairs(TSB.stock) do
      local path = 'stonehearth/ai/actions/' .. s[1]
      local okm, whym
      if wait_ace and TSB.AFTER_ACE[s[1]] then
         TSB.late[#TSB.late + 1] = s                           -- (not loaded yet: TSB.mark_late, after ACE's patching)
         okm = true
      else
         okm, whym = TSB.mark(path, path, s[2], s[3], s[4], s[5], s[6])
      end
      if okm then
         marked = marked + 1
      elseif whym == 'marked' or whym == 'ace' then
         ace = ace + 1                                         -- ACE's file (already marked, or to be, by PATCH 112)
      else
         skipped[#skipped + 1] = s[1] .. ': ' .. whym
      end
   end
   for _, s in ipairs(TSB.runs) do
      local okm, whym = TSB.wrap_run('stonehearth/ai/actions/' .. s[1], s[2], s[3])
      if okm or whym == 'marked' then
         runs = runs + 1
      else
         skipped[#skipped + 1] = s[1] .. ': ' .. whym
      end
   end
   if marked == 0 then
      return 'no stock task start matched (' .. table.concat(skipped, '; ') .. ')'
   end
   if not TSB.installed then
      local c = TSB.counts
      local report = every_minute('task_start_backpack', function()
         return string.format('a carried item put into the backpack at a task start: %d (%d of them over its capacity by one); taken into storage first (backpack full): %d; forced on the ground: %d (%d backpack already over its capacity or full with backpack_to_storage off, %d not a backpack item); left to the stock drop: %d without a backpack, %d NPCs; of the put-away items later put down by a drop: %d (%d more than %d blocks from where they were put away)',
               c.stowed + c.over, c.over, c.to_storage, c.forced, c.forced_over, c.forced_item, c.no_backpack, c.npc,
               c.dumped, c.dumped_far, TSB.far)
      end)
      local function track(item, here)
         local id = item:get_id()
         if TSB.tracked >= 2048 then
            TSB.stowed_at, TSB.tracked = {}, 0                 -- (a cap: items taken out by a task are never seen again)
         end
         if not TSB.stowed_at[id] then
            TSB.tracked = TSB.tracked + 1
         end
         TSB.stowed_at[id] = here
      end
      local stock_think, prev_run = DCN.start_thinking, DCN.run
      local function think(self, ai, entity, args)
         self._stonehearth_expanded_stow, self._stonehearth_expanded_why, self._stonehearth_expanded_stay = nil, nil, nil
         local carrying = ai.CURRENT.carrying
         if carrying and type(args) == 'table' and args[TSB.ARG] then
            local okr, refusal = pcall(TSB.refusal, entity, carrying, ai.CURRENT.storage)
            if not okr then
               refusal = 'not_backpack_item'
            end
            if refusal == nil then
               ai.CURRENT.storage:add_item(carrying)            -- (as put_carrying_in_backpack_action.lua:33)
               self._stonehearth_expanded_stow = true
            elseif refusal == 'backpack_full' then
               self._stonehearth_expanded_stow = true          -- (run: into storage first, or over its capacity)
            else
               self._stonehearth_expanded_why = refusal
            end
            self._stonehearth_expanded_stay = args[TSB.STAY] == true
         end
         return stock_think(self, ai, entity, args)           -- stock 27-30: CURRENT.carrying = nil, the think output
      end
      local replan = 'stonehearth_expanded: the carried item went towards storage; the task plans again from here'
      local function run(self, ai, entity, args)
         local carried = radiant.entities.get_carrying(entity)
         local walked = false
         if carried and self._stonehearth_expanded_stow then
            local storage = entity:get_component('stonehearth:storage')
            local got, why
            if storage and storage:get_type() == 'backpack' and not storage:is_full() then
               got, why = TSB.stow_now(entity, false)
            elseif not self._stonehearth_expanded_stay then
               local bts = rawget(stonehearth_expanded_bugfix, '_backpack_to_storage')
               if type(bts) == 'table' and type(bts.room) == 'function' then
                  local stored
                  stored, walked = bts.room(self, ai, entity)
                  if stored then
                     c.to_storage = c.to_storage + 1
                     report()
                     ai:abort(replan)                         -- (its path was planned from where the citizen stood)
                     return
                  end
               end
            end
            if not got and radiant.entities.get_carrying(entity) == carried then
               got, why = TSB.stow_now(entity, true)
            end
            if got then
               c[got] = c[got] + 1
               local here = radiant.entities.get_world_grid_location(entity)
               if here then track(carried, here) end
               report()
               if walked then ai:abort(replan) end
               return
            end
            if radiant.entities.get_carrying(entity) ~= carried then
               if walked then ai:abort(replan) end
               return
            end
            c.forced = c.forced + 1
            if why == 'not_backpack_item' or why == 'not_taken' then c.forced_item = c.forced_item + 1 else c.forced_over = c.forced_over + 1 end
            report()
         elseif carried and self._stonehearth_expanded_why then
            local why = self._stonehearth_expanded_why
            if why == 'not_backpack_item' then
               c.forced, c.forced_item = c.forced + 1, c.forced_item + 1
            else
               c[why] = (c[why] or 0) + 1
            end
            report()
         end
         local id = carried and carried:get_id()
         local from = id and TSB.stowed_at[id]
         local r = prev_run(self, ai, entity, args)                -- stock's drop (build_site_drops' wrapper when on)
         if from then
            TSB.stowed_at[id] = nil
            TSB.tracked = TSB.tracked - 1
            local at = carried:is_valid() and radiant.entities.get_world_grid_location(carried)
            if at then
               c.dumped = c.dumped + 1
               local dx, dz = at.x - from.x, at.z - from.z
               if dx * dx + dz * dz > TSB.far * TSB.far then
                  c.dumped_far = c.dumped_far + 1
               end
               report()
            end
         end
         if walked then ai:abort(replan) end
         return r
      end
      -- (stock has no stop: a trip into storage cut short ends its lease and watchdog here)
      local prev_stop = DCN.stop
      local function stop(self, ai, entity, args)
         local bts = rawget(stonehearth_expanded_bugfix, '_backpack_to_storage')
         if type(bts) == 'table' and type(bts.release) == 'function' then bts.release(self, entity, true) end
         if prev_stop then return prev_stop(self, ai, entity, args) end
      end
      DCN.start_thinking, DCN.run, DCN.stop = think, run, stop
      TSB.installed = { think = think, run = run, stop = stop }
   end
   log(string.format('task_start_backpack: on (%d stock task starts and %d drops inside a run put a carried item into the backpack; a full one: into storage first, or over its capacity by one%s%s%s)',
         marked, runs, #TSB.late > 0 and string.format('; %d of them marked once ACE\'s monkey patching is done', #TSB.late) or '',
         ace > 0 and string.format('; %d are ACE\'s files (stonehearth_expanded_ace PATCH 112)', ace) or '',
         #skipped > 0 and ('; stock drop kept for ' .. table.concat(skipped, '; ')) or ''))
end

-- FIX backpack_to_storage (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.backpack_to_storage = false; 1.1
-- item 19 option 4; ACE's callers: stonehearth_expanded_ace PATCH 113) -----------------------------------------------------
-- Every caller of drop_backpack_contents_on_ground_action.lua (run 7-28: the carried item, then the backpack item by item,
-- wandering up to 3 blocks) empties a citizen's hands and backpack on the ground where it stands: the idle drop
-- (drop_carrying_when_idle_action.lua 30-32, after idle_drop_grace; ACE's run 4-9), the restock errand start (step 3 of
-- execute_restock_errand_action.lua 139-167; ACE 193-224), a crafter's work start (work_at_workshop_action.lua 56-71,
-- work_at_workshop_type.lua 108-127; ACE's work_at_workshop 66), the patrol start (patrol_action.lua 87-100; ACE 128) and
-- ACE's training start (training/train_action.lua 57). The restock director never looks into a backpack
-- (_make_is_restockable_predicate: a container that is not public), so the items waited on the ground until it found them
-- there: the piles at dining halls, beds and safety points. With the switch on (user 2026-12-03: no item on the ground on
-- the way to a task) each caller's drop step is marked (the argument stonehearth_expanded_unload = its site) and the
-- citizen takes what it can into storage, one item per trip, with the game's own actions (pickup_item_type_from_backpack,
-- then drop_carrying_in_storage: the walk, the putdown, add_item); the rest STAYS in the backpack.
--  Storage choice: the storages of the town's RESTOCK director whose own filter for the item passes (its list: public,
--  no input / output crate; ACE: not "ignore restock", the high-quality storages too, a universal storage at its nearest
--  access node), with room counting reservations (can_reserve_space; one reservation per item, held until it is in) and
--  connected by the topology (are_connected, the director's own test): the nearest first, then the next ones (TRIES in
--  all) when one is full on arrival. Only items the director would carry go (its restockable test as far as it applies to
--  an item in a backpack: the town's own, no ghost or building part, should_restock, an empty / undeployable container;
--  ACE's no_restock material).
--  Kept in the backpack: what no storage takes, all full, none reachable, not restockable, another town's item (a lent
--  worker's: it keeps its owner), everything during a fight (combat_keep_backpack). The hands are always emptied (the
--  caller's next step needs them empty): into storage, else into the backpack, over its capacity by one when it is full
--  (TSB.stow_now). NPCs: the stock drop.
--  Leftovers (BTS.left): what an unload left in a backpack that is not full is remembered for RETRY of game time
--  (RETRY_ROOM when one was kept because the storages were full or out of reach: they may have room by then); while it
--  is all that is in the backpack, the idle drop does not offer itself (it would only plan them again) and the other
--  callers go on without planning. A plan that fails counts as tried too. The restock errand is not taken
--  (start_thinking gives no output, no errand is leased) while the backpack is full, or the hands hold an item that
--  would fill it (the errand's pickup step could not think: stock pickup_item_into_backpack_action.lua 16-21; the
--  consider timeout would fail the errand for every hauler; ACE 0.9.6.23b lets its own think pass, the gate is first),
--  and for at most GATE of game time while the citizen carries something or has items no unload has tried within RETRY,
--  so the idle unload comes first (no errand is held during the walks); a busy worker that does not idle within GATE
--  takes the errand with the items in its backpack: step 3 does not walk (switch backpack_to_storage_errand_stay, on by
--  default; issue #16: a walk from that step never started), they wait for the unload action at idle. The workshop,
--  patrol and training starts do the same (BTS.STAY: a switch each, on by default; their walk hung the same way). Leftovers that
--  fail the errand storage's filter no longer hold its unload loop (backpack_unload_wait / PATCH 35 end it when no
--  backpack item fits).
--  The full-backpack rule (the one way leftovers could stop a hauler for good): an unload that leaves the backpack FULL
--  puts down there as few of the items it could not store as frees one place (forced, counted; what no storage of the
--  town takes at all first): the stock drop, for exactly the items nothing in the town can take now. Not during a fight.
--  The same when the unload action has not emptied a full backpack within FULL_GATE of pathfinder time counted at the
--  idle drops (BTS.full_stuck: storages the topology connects but no path reaches kept a hauler idle for good, 1.1).
--  The trips: path first (goto_entity to the storage while the item is still in the backpack; then, if the storage
--  still has room, pickup_item_type_from_backpack and drop_carrying_in_storage from where it stands), so a trip stopped
--  before or during the walk leaves the item in the backpack, never in the hands (the carried item walks in the hands).
--  A watchdog (every CHECK of game time) gives a trip up when the citizen has not moved since its step began for
--  PATH_LIMIT (no path) or has stood still for STILL_LIMIT since it last moved; that storage is skipped for this citizen
--  for FORGET and the AI aborted. All three are pathfinder time: game time divided by the game speed (the path search
--  runs per game tick, and at 4x a tick is 4 times the game time; a game-time limit gave the search 40 ticks at 4x, 2.4 s,
--  and no trip of a 200-citizen town got its path in time: 2026-12-03 run, 762 no path, 0 stored). A trip cut short (the
--  drop action's stop) counts against its storage when the citizen got to the storage (the drop failed there); CUTS of
--  them within FORGET skip it too. One stopped on the way (a preemption) only counts as interrupted; one stopped before its
--  first step (the path still searched) is counted, not held against the storage (2026-12-03 run 215629: adding those
--  waits up made 12 of 40 "no path" give-ups out of preemptions, and their skips 159 "none reachable" leftovers). The
--  first give-up of each kind is logged with its step and storage, and the first PROBES no-path give-ups with the A*
--  search's own state (switch backpack_to_storage_probe; logging only); both also with the AI's run stack, and every
--  unload-action trip that ends without storing its item is tallied by kind, its run stack at the stop and 10 game
--  seconds later (the first PROBES logged one by one; GitHub issue #16, 2026-12-10: trips cut off and hearthlings
--  standing 33 s, "hearthlings freeze"). A caller that runs a task afterwards (errand, workshop, patrol, training with
--  its BTS.STAY switch off; a task start with a full backpack with its room switch off or already over its capacity) is
--  aborted after a walk and plans again from where the citizen now stands
--  (its path was planned from the old spot). Counted once a minute; leases and the watchdog end with the drop action
--  (its stop); none of it is saved, so a load mid-unload starts over.
--  The unload action (switch backpack_to_storage_top, on by default; 2026-12-03 run 215629: 0 stored in 504 unloads, 459
--  of them idle drops, 337 trips stopped before their first step): the idle drop runs inside IdleTop (priority 0), which
--  every ready task, free-time action or errand preempts, and a trip's path was searched only once the drop ran (a
--  foreground search: 4.4 s real on average in a busy town), so nearly every idle trip was stopped before it moved. Now
--  a top-level action of its own ('stonehearth:top', priority TOP_PRIORITY: above idle and most free time, below every
--  work task; TOP_SUNK sunk-cost boost while it runs, the restock group's, so work does not cut a started trip) plans one
--  backpack item at a time at THINK time, the way the restock errand plans: goto_entity to the storage (the path
--  searched before it is chosen), pickup_item_type_from_backpack, drop_carrying_in_storage. It is given to every entity
--  given the stock idle drop (LEAVE_SITE's add_action hook) and thinks only with the switch on, the idle drop wrapped
--  (BTS.idle_ready), empty hands, a player's citizen with a backpack, outside a fight, and items an unload has not tried
--  within RETRY. Its storage is leased when it starts (a ready action that is not chosen holds no space); no path within
--  PATH_LIMIT of thinking: that storage skipped for FORGET and the next one planned. A stop before the putdown leaves
--  the item in the backpack (taken out already: put back, over its capacity by one if need be). With it on, the idle
--  drop only empties the hands into the backpack (and keeps the full-backpack rule for a backpack nothing more can leave);
--  the task starts still unload (path first) as above.
-- (one local, BTS: the main chunk may hold at most 200 locals, this block's included)
local BTS = { ARG = 'stonehearth_expanded_unload', DROP = 'stonehearth:drop_backpack_contents_on_ground',
              ERRAND_FILE = 'stonehearth/ai/actions/execute_restock_errand_action.lua',
              ERRAND_STEPS = 'abort_on_event_triggered DROP DUMP pickup_item_into_backpack fill_backpack_from_items fill_storage_from_backpack call_method',
              -- (PATH_LIMIT, STILL_LIMIT, FORGET: pathfinder time, game time / game speed; 1h = 648 game ticks, 32 s at 1x)
              CHECK = '1m', PATH_LIMIT = '1h', STILL_LIMIT = '30m', FORGET = '2h', CUTS = 2, RETRY = '4h', RETRY_ROOM = '1h',
              GATE = '30m', TRIES = 3, NEAR = 3, PROBES = 8,
              -- a full backpack the idle drop leaves to the unload action: FULL_GATE of pathfinder time (each gap between
              -- two idle drops counted as FULL_GAP of game time at most) and the full-backpack rule frees one place
              FULL_GATE = '4h', FULL_GAP = '10m', full = {}, fulls = 0,
              -- the unload action: 'stonehearth:top' between free time {0.05, 0.1} and work {0.1, 0.2}; while it runs
              -- + the restock task group's sunk-cost boost (the engine's default is 0.05: mods.stonehearth.ai_sunk_cost_boost)
              -- after a trip that ended without storing its item, that citizen's unload action waits TOP_COOL of game time
              -- before it plans again (switch backpack_to_storage_top_cooldown): the stutter-detector launch of 2026-12-10
              -- 22:31 had 627 such trips against 51 stored, most cut within 0.1 s real and planned again at once, the citizen
              -- stopping and turning every 0.2-0.5 s real. Short (10 game minutes, about 5.5 s real at 1x): a full backpack
              -- holds the restock errands, so a hauler may wait for it at idle
              TOP_COOL = '10m', top_cool = {},
              TOP_PRIORITY = 0.09, TOP_SUNK = 0.15, TOP_KEY = '_stonehearth_expanded_unload_top',
              TOP_URI = 'stonehearth:actions:drop_carrying_when_idle',
              LEASE = 'stonehearth_expanded backpack unload',
              sites = { idle = true, errand = true, workshop = true, patrol = true, training = true },
              -- leftovers kept for want of room or a way: tried again after RETRY_ROOM (storages fill and empty all day)
              room_reasons = { storages_full = true, unreachable = true, full_at_drop = true, stuck = true },
              counts = { unloaded = 0, unloads = 0, walk = 0, replans = 0, next_storage = 0,
                         idle = 0, errand = 0, workshop = 0, patrol = 0, training = 0, room = 0,
                         kept = 0, no_storage = 0, storages_full = 0, unreachable = 0, not_restockable = 0, other_owner = 0,
                         fighting = 0, full_at_drop = 0, no_path = 0, gave_up = 0, cut = 0, interrupted = 0, failed = 0,
                         waits = 0, gate_opened = 0, walks = 0, path_stops = 0,
                         forced = 0, forced_full = 0, forced_stuck = 0, forced_over = 0, forced_item = 0, npc = 0, stock_site = 0,
                         top = 0, top_stored = 0, top_thinks = 0, top_ready = 0, top_no_path = 0, top_back = 0, probes = 0, errand_stay = 0, patrol_stay = 0, workshop_stay = 0, training_stay = 0, room_stay = 0, room_over_stay = 0, top_cooled = 0, top_lease_fail = 0,
                         sync_walks = 0, sync_no_path = 0, sync_fallback = 0 },
              walk_real = 0, walk_real_max = 0, logged = {},
              skip = {}, skips = 0, left = {}, lefts = 0, waiting = {}, waitings = 0, durations = {}, idle_runs = {}, hooks = {},
              report = function() end }
-- the other stock callers: { file under stonehearth/ai/actions/, the site, the class's pinned functions { name, first,
-- last }, the steps (TSB.mark's form; DUMP = the drop_backpack_contents_on_ground step), the name in the log }
BTS.stock = {
   { 'work_at_workshop_action.lua', 'workshop', { { 'start_thinking', 28, 50 } },
     'DUMP goto_entity drop_crafting_ingredients run_crafting_effect produce_crafted_items', 'the workshop start' },
   { 'work_at_workshop_type.lua', 'workshop', { { 'start_thinking', 65, 88 }, { 'stop', 96, 105 } },
     'DUMP find_path_to_entity_type reserve_entity goto_entity drop_crafting_ingredients run_crafting_effect produce_crafted_items',
     'the workshop start (by type)' },
   { 'patrol_action.lua', 'patrol', { { 'start_thinking', 9, 22 }, { 'stop', 73, 85 } },
     'abort_on_event_triggered DUMP set_posture add_buff get_patrol_route follow_path log_patrol_time patrol:idle', 'the patrol start' },
}
-- (stonehearth_expanded_ace PATCH 113 uses this table; both applies follow a required_loaded, in either order)
stonehearth_expanded_bugfix._backpack_to_storage = BTS
BTS.on = function() return config('backpack_to_storage', true) == true end
BTS.top_on = function() return config('backpack_to_storage_top', true) == true end
BTS.top_cool_on = function() return config('backpack_to_storage_top_cooldown', true) == true end
BTS.probe_on = function() return config('backpack_to_storage_probe', true) == true end
-- no walk at these task starts (their switches, on by default): the items stay in the backpack for the unload action
BTS.STAY = { errand = 'backpack_to_storage_errand_stay', patrol = 'backpack_to_storage_patrol_stay',
             workshop = 'backpack_to_storage_workshop_stay', training = 'backpack_to_storage_training_stay',
             room = 'backpack_to_storage_room_stay', room_over = 'backpack_to_storage_room_over_stay' }
BTS.stay_on = function(site) local key = BTS.STAY[site]; return key ~= nil and config(key, true) == true end

-- THE SYNC WALK (switch backpack_to_storage_sync_walk, OFF by default: a test of a theory, not a fix yet). An outside
-- proposal (2026-12-13, reviewed 2026-12-14): BTS.trips' in-run walk searched its path inside
-- ai:execute('stonehearth:goto_entity'), an asynchronous A* whose "ready" the waiting run thread was, at task starts, never
-- handed (walk probe 2, 2026-12-10: goto_entity and all its steps ready, never started). Here the path is searched
-- synchronously (pathfinder:find_path_to_entity_sync, as ACE's mining copy does), then follow_path walks it. Unproven:
-- the same async walk does start at idle, workshop and patrol unloads, so the async search alone does not explain the
-- stall. Test: errand stay off, this switch off then on (unload_game_test), compare the no-path give-ups.
-- SYNC_MAX: the third argument of find_path_to_entity_sync is stock's max_distance (pathfinder_component.lua:109-117:
-- assert(max_distance < 10), then search_until_travelled(max_distance)); stock mining / harvest / fabricate and ACE's
-- mining pass 8. In the game (tools\sync_path_probe.lua, 2026-12-13): with 8 a path was found to storages 18-19 blocks
-- away and to none 31 or more away, 9 reached two at 38-39, 10 fails the assert. So this walk reaches nearby storages
-- only: a farther one counts as no path (sync_no_path) and is skipped.
-- No path: that storage skipped for FORGET at once (counted no_path, sync_no_path), the next storage tried.
-- Returns walked, no_path. Both false: not handled (switch off, no API, an error), the caller walks as before.
BTS.SYNC_REASON = 'stonehearth_expanded backpack unload (sync path)'
BTS.SYNC_MAX = 8
function BTS.sync_walk(ai, entity, storage)
   local c = BTS.counts
   if config('backpack_to_storage_sync_walk', false) ~= true then
      return false, false
   end
   local pf = entity:get_component('stonehearth:pathfinder')
   local fn = pf and pf.find_path_to_entity_sync
   if type(fn) ~= 'function' or not storage or not storage:is_valid() then
      c.sync_fallback = c.sync_fallback + 1
      return false, false
   end
   local ok, path = pcall(fn, pf, BTS.SYNC_REASON, storage, BTS.SYNC_MAX)
   if not ok then
      c.sync_fallback = c.sync_fallback + 1
      BTS.report()
      return false, false
   end
   if not path then
      c.sync_no_path, c.no_path = c.sync_no_path + 1, c.no_path + 1
      BTS.remember(entity, storage, true)
      BTS.report()
      return false, true
   end
   c.sync_walks = c.sync_walks + 1
   ai:execute('stonehearth:follow_path', { path = path })
   return true, false
end

function BTS.describe()
   local c = BTS.counts
   return string.format('items put into storage instead of on the ground: %d (%d by the unload action; %d unloads: %d idle, %d restock errand, %d workshop, %d patrol, %d training, %d task start with a full backpack; %d tasks planned again; walk %.1f blocks per item; the next storage %d times); left in the backpack (per unload): %d (%d no storage takes it, %d storages full, %d none reachable, %d not restockable, %d another town\'s, %d during a fight, %d full on arrival); trips given up: %d no path, %d no progress, %d cut short at the storage (%d more interrupted on the way, not held against the storage; %d stopped before the first step, the path still searched, the item still in the backpack); walks started: %d (first step %.1f s real after the walk began on average, at most %.1f s); unload action: %d trips started (%d plans, %d ready with a path search, %d storages given up without a path while thinking, %d items put back into the backpack at a stop); errand thinks that waited for an unload: %d (%d let through after the wait limit); forced on the ground: %d (%d backpack left full by items no storage takes, %d full backpacks the unload action could not empty in time, %d hands with the backpack over its capacity, %d not a backpack item); failed: %d; NPCs (stock drop): %d; other callers (stock drop): %d items; restock errand starts that left the backpack for the idle unload (no walk): %d; patrol, workshop, training starts the same: %d, %d, %d; task starts with a full backpack that put the carried item into it over its capacity by one instead of walking it to storage: %d; unload action: plans held back by the cool-down after a trip that did not store its item: %d, runs given up at the start because the storage filled up since the plan: %d; task starts with a backpack already over its capacity that put the carried item on the ground instead of walking it to storage: %d; sync walk (test switch): %d walks with the path searched at once, %d storages with no path, %d fell back to the old walk',
         c.unloaded, c.top_stored, c.unloads, c.idle, c.errand, c.workshop, c.patrol, c.training, c.room, c.replans,
         c.unloaded > 0 and c.walk / c.unloaded or 0, c.next_storage, c.kept, c.no_storage, c.storages_full, c.unreachable,
         c.not_restockable, c.other_owner, c.fighting, c.full_at_drop, c.no_path, c.gave_up, c.cut,
         c.interrupted, c.path_stops, c.walks, c.walks > 0 and BTS.walk_real / c.walks or 0, BTS.walk_real_max,
         c.top, c.top_thinks, c.top_ready, c.top_no_path, c.top_back, c.waits,
         c.gate_opened, c.forced, c.forced_full, c.forced_stuck, c.forced_over, c.forced_item, c.failed, c.npc, c.stock_site,
         c.errand_stay, c.patrol_stay, c.workshop_stay, c.training_stay, c.room_stay, c.top_cooled, c.top_lease_fail, c.room_over_stay, c.sync_walks, c.sync_no_path, c.sync_fallback)
end

-- game time now, and a duration of BTS (game seconds; parsed once)
function BTS.now()
   local ok, now = pcall(stonehearth.calendar.get_elapsed_time, stonehearth.calendar)
   return ok and type(now) == 'number' and now or 0
end
function BTS.dur(name)
   local d = BTS.durations[name]
   if d == nil then
      local ok, v = pcall(stonehearth.calendar.parse_duration, stonehearth.calendar, BTS[name])
      d = ok and type(v) == 'number' and v or 600
      BTS.durations[name] = d
   end
   return d
end
-- the game speed (1 when unknown or below 1), and real time in seconds (0 when unknown; for the minute line only)
function BTS.speed()
   local ok, s = pcall(function() return stonehearth.game_speed:get_game_speed() end)
   return ok and type(s) == 'number' and s > 1 and s or 1
end
function BTS.real()
   local ok, t = pcall(radiant.get_realtime)
   return ok and type(t) == 'number' and t or 0
end
-- a trip's pathfinder time since its start or last step: game time / game speed, added up at each check
function BTS.tick(trip)
   local now = BTS.now()
   local dt = now - (trip.last or now)
   if dt > 0 then trip.waited = (trip.waited or 0) + dt / BTS.speed() end
   trip.last = now
end

-- items in the hands and backpack
function BTS.count(entity)
   local ok, n = pcall(function()
      local bp = entity:get_component('stonehearth:storage')
      return (radiant.entities.get_carrying(entity) and 1 or 0) + (bp and bp:get_num_items() or 0)
   end)
   return ok and n or 0
end

function BTS.dist(a, b)
   local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
   return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function BTS.unlease(trip)
   local lease = trip.lease
   trip.lease = nil
   if lease then pcall(lease.destroy, lease) end
end

-- a storage a trip gave up on (hard), or one whose trip was cut short (CUTS of them), is skipped for this citizen for FORGET
-- of pathfinder time (FORGET x the game speed in game time: at 4x a game-time FORGET was 324 ticks, half a PATH_LIMIT, so
-- a storage with no path would take most of a citizen's idle time)
function BTS.entry(entity, storage)
   if not storage or not storage:is_valid() or not entity:is_valid() then return nil end
   local now = BTS.now()
   local key = entity:get_id() .. ':' .. storage:get_id()
   local e = BTS.skip[key]
   if not e then
      if BTS.skips >= 512 then BTS.skip, BTS.skips = {}, 0 end
      BTS.skips = BTS.skips + 1
   end
   if not e or e.till <= now then
      e = { cuts = 0 }
      BTS.skip[key] = e
   end
   e.till = now + BTS.dur('FORGET') * BTS.speed()
   return e
end
function BTS.remember(entity, storage, hard)
   local e = BTS.entry(entity, storage)
   if not e then return end
   e.cuts = e.cuts + 1
   if hard or e.cuts >= BTS.CUTS then e.skip = true end
end
-- The probe (switch backpack_to_storage_probe, on by default; logging only, the first PROBES no-path give-ups of a game
-- session): what the engine's A* searches of this citizen say about that storage at the give-up (PathFinderComponent's
-- _astar_pathfinders, keyed by start location; each AStarSearch's get_progress = AStarPathFinder's description: its idle
-- reason "yes. all destinations idle." / "search exhausted" / "no. still work to do!" ..., #dst, open, closed, steps),
-- and the topology both ways (are_connected counts a queued colouring as connected, are_strictly_connected does not).
-- Tells a search that never ran (no job time; destination region empty) from one that ran out of nodes.
-- The AI's run stack of a citizen (diagnostics, logging only): the activities of its running frames in the stack's own
-- order (AIComponent._run_stack, the stock ExecutionFrameStack: get_size, get(i):get_activity()), 'stonehearth:' left
-- out, at most 10; '?' when it cannot be read.
function BTS.stack_text(entity)
   local ok, s = pcall(function()
      local aic = entity:get_component('stonehearth:ai')
      local rs = type(aic) == 'table' and rawget(aic, '_run_stack') or nil
      if not rs then return '? (no run stack)' end
      local names, n = {}, rs:get_size()
      for i = 0, math.min(n, 10) - 1 do
         local f = rs:get(i)
         names[#names + 1] = (tostring(f and f:get_activity()):gsub('^stonehearth:', ''))
      end
      if n > 10 then names[#names + 1] = '... (' .. n .. ')' end
      return #names > 0 and table.concat(names, ' > ') or '(empty)'
   end)
   return ok and s or ('? (' .. tostring(s) .. ')')
end
-- Unload trips that ended without the item in storage (switch backpack_to_storage_probe; issue #16 "hearthlings freeze",
-- 2026-12-10: in a minute 39 trips started, 3 stored, 30 cut off on the way, 7 stood 33 s): the run stack at the stop and
-- what runs 10 game seconds later, tallied (a once-a-minute line), the first PROBES of them logged one by one.
BTS.diag = { n = 0, logged = 0, kinds = {}, at = {}, after = {} }
function BTS.diag_tally(t, key)
   if t[key] == nil then
      local size = 0
      for _ in pairs(t) do size = size + 1 end
      if size >= 64 then key = '(other)' end
   end
   t[key] = (t[key] or 0) + 1
end
function BTS.diag_top(t, k)
   local list = {}
   for key, n in pairs(t) do list[#list + 1] = { key, n } end
   table.sort(list, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
   local out = {}
   for i = 1, math.min(#list, k) do out[#out + 1] = list[i][2] .. 'x ' .. list[i][1] end
   return #out > 0 and table.concat(out, ' | ') or 'none'
end
BTS.diag_report = every_minute('backpack_to_storage_stops', function()
   local d = BTS.diag
   return string.format('%d unload trips ended without storing their item (%s); the run stack at the stop: %s; 10 game s later: %s',
         d.n, BTS.diag_top(d.kinds, 8), BTS.diag_top(d.at, 5), BTS.diag_top(d.after, 5))
end)
function BTS.diag_stop(entity, trip, kind)
   if not BTS.probe_on() then return end
   local d = BTS.diag
   d.n = d.n + 1
   BTS.diag_tally(d.kinds, kind)
   local at = BTS.stack_text(entity)
   BTS.diag_tally(d.at, at)
   local here = entity:is_valid() and radiant.entities.get_world_grid_location(entity) or nil
   local dist = (here and trip.at) and string.format('%.1f', BTS.dist(here, trip.at)) or '?'
   local waited, real = trip.waited or 0, BTS.real() - (trip.real or BTS.real())
   local okt = pcall(stonehearth.calendar.set_timer, stonehearth.calendar, 'stonehearth_expanded unload stop probe', 10, function()
      local after = entity:is_valid() and BTS.stack_text(entity) or '(gone)'
      BTS.diag_tally(d.after, after)
      if d.logged < BTS.PROBES then
         d.logged = d.logged + 1
         log(string.format('backpack_to_storage: unload trip stopped %d of %d (%s): %s, %s blocks from the storage %s, %.0f s of pathfinder time / %.1f s real since its step began; run stack at the stop: %s; 10 game s later: %s',
               d.logged, BTS.PROBES, kind, tostring(entity), dist, tostring(trip.storage), waited, real, at, after))
      end
      BTS.diag_report()
   end)
   if not okt then BTS.diag_report() end
end
-- The walk probe (switch backpack_to_storage_probe; logging only. 2026-12-10 play test: every no-path give-up was the walk
-- of a task start, execute_restock_errand > drop_backpack_contents_on_ground > goto_entity, with no A* search on the
-- citizen): the stock find_path_to_entity instance of a citizen's walk to its storage (stonehearth:goto_entity's first
-- step), seen at its start_thinking, wrapped at the first walk (after the fixes that check stock's code at file load).
-- Kept per walk: its starts to that storage, the exhausted count each starts with (stock waits count x 50 ms plus up to as
-- much again, at most 30 s real, before it searches: find_path_to_entity.lua 44-56) and whether it returned early (no
-- CURRENT.location: 28-31). At a no-path give-up, what that instance is doing (waiting on its backoff timer, searching,
-- holding a path, not thinking) is tallied (a once-a-minute line) and added to the probe lines.
BTS.walking = {}
BTS.fp_n = { given_up = 0, states = {}, counts = {} }
function BTS.fp_forget(trip)
   if trip and trip.eid and BTS.walking[trip.eid] == trip then BTS.walking[trip.eid] = nil end
end
function BTS.fp_install()
   if BTS.fp_installed ~= nil then return end
   BTS.fp_installed = false
   local ok, FPE = pcall(radiant.mods.load_script, 'stonehearth/ai/actions/find_path_to_entity.lua')
   if ok and type(FPE) == 'table' and type(FPE._base_action) == 'table' then FPE = FPE._base_action end
   if not ok or type(FPE) ~= 'table' or type(FPE.start_thinking) ~= 'function' then return end
   local inner = FPE.start_thinking
   FPE.start_thinking = function(self, ai, entity, args)
      if next(BTS.walking) == nil then return inner(self, ai, entity, args) end
      local r = inner(self, ai, entity, args)
      pcall(BTS.fp_seen, self, entity, args)
      return r
   end
   BTS.fp_installed = true
end
function BTS.fp_watch(trip, entity)
   BTS.fp_install()
   local s = trip.storage
   if not BTS.fp_installed or not s or not s:is_valid() then return end
   trip.eid, trip.sid = entity:get_id(), s:get_id()
   trip.fp, trip.fp_starts, trip.fp_first, trip.fp_count, trip.fp_last, trip.fp_early = nil, 0, nil, nil, nil, false
   BTS.walking[trip.eid] = trip
end
function BTS.fp_seen(self, entity, args)
   local trip = BTS.walking[entity:get_id()]
   local dest = args and args.destination
   if not trip or trip.phase ~= 'walk' or not dest or not dest:is_valid() or dest:get_id() ~= trip.sid then return end
   local count = rawget(self, '_search_exhausted_count') or 0
   trip.fp, trip.fp_starts, trip.fp_count, trip.fp_last = self, trip.fp_starts + 1, count, BTS.real()
   trip.fp_first = trip.fp_first or count
   if rawget(self, '_thinking') ~= true then trip.fp_early = true end
end
function BTS.fp_state(trip)
   local f = trip.fp
   if not BTS.fp_installed then return 'not watched' end
   if not f then return 'never started for this storage' end
   if rawget(f, '_timer') then return 'waiting on its backoff timer' end
   if rawget(f, '_pathfinder') then return 'searching' end
   if rawget(f, '_thinking') == true and rawget(f, '_destination') == nil then return 'holding a path (found)' end
   if rawget(f, '_thinking') == true then return 'thinking, no search, no timer' end
   return 'not thinking'
end
function BTS.fp_bucket(n)
   if n == nil then return 'none' elseif n == 0 then return '0' elseif n < 10 then return '1-9' elseif n < 100 then return '10-99'
   elseif n < 600 then return '100-599' end
   return '600+ (the 30 s cap)'
end
function BTS.fp_text(trip)
   local state = BTS.fp_state(trip)
   if not trip.fp then return 'find_path_to_entity: ' .. state end
   local count = trip.fp_count or 0
   return string.format('find_path_to_entity: %s; %d starts to this storage since the walk began (the last %.1f s real ago%s), '
         .. 'exhausted count %d at the first, %d at the last (stock waits %d-%d ms before it searches), %s now',
         state, trip.fp_starts, BTS.real() - (trip.fp_last or BTS.real()), trip.fp_early and '; one returned early: no CURRENT.location' or '',
         trip.fp_first or 0, count, math.min(30000, count * 50), math.min(30000, count * 100),
         tostring(rawget(trip.fp, '_search_exhausted_count')))
end
BTS.fp_report = every_minute('backpack_to_storage_walks', function()
   local n = BTS.fp_n
   return string.format('%d walks to storage given up without a path; their find_path_to_entity at the give-up: %s; '
         .. 'its exhausted count at the last start: %s', n.given_up, BTS.diag_top(n.states, 6), BTS.diag_top(n.counts, 6))
end)
function BTS.fp_tally(trip)
   if not BTS.probe_on() then return end
   local n = BTS.fp_n
   n.given_up = n.given_up + 1
   BTS.diag_tally(n.states, BTS.fp_state(trip))
   BTS.diag_tally(n.counts, BTS.fp_bucket(trip.fp and trip.fp_count or nil))
   BTS.fp_report()
end
function BTS.probe(why, entity, trip)
   local c = BTS.counts
   if c.probes >= BTS.PROBES or not BTS.probe_on() then return end
   c.probes = c.probes + 1
   local okl, line = pcall(function()
      local s = trip.storage
      local sid = s and s:is_valid() and s:get_id() or nil
      local okc, conn = pcall(_radiant.sim.topology.are_connected, entity, s)
      local oks, strict = pcall(_radiant.sim.topology.are_strictly_connected, entity, s, 0)
      local found, all = {}, 0
      local okp, err = pcall(function()
         local pfc = entity:get_component('stonehearth:pathfinder')
         local searches = pfc and pfc._astar_pathfinders
         for key, search in pairs(type(searches) == 'table' and searches or {}) do
            all = all + 1
            local dsts = type(search) == 'table' and rawget(search, '_destinations') or nil
            if sid and type(dsts) == 'table' and dsts[sid] ~= nil then
               local okg, progress = pcall(search.get_progress, search)
               found[#found + 1] = string.format('from %s: %s', tostring(key), okg and tostring(progress) or ('error ' .. tostring(progress)))
            end
         end
      end)
      return string.format('backpack_to_storage: probe %d of %d (%s): %s, its %s step, %.0f s of pathfinder time, %.1f s real; the storage %s (%s) at %s; connected: %s, strictly connected: %s; A* searches of this citizen to it: %d of %d%s',
            c.probes, BTS.PROBES, why, tostring(entity), tostring(trip.phase), trip.waited or 0, BTS.real() - (trip.real or BTS.real()),
            tostring(s), sid and tostring(s:get_uri()) or 'gone', tostring(trip.at), okc and tostring(conn) or 'error',
            oks and tostring(strict) or 'error', #found, all,
            okp and (#found > 0 and (' [' .. table.concat(found, ' | ') .. ']') or '') or (' (reading them failed: ' .. tostring(err) .. ')'))
   end)
   local okf, fp = pcall(BTS.fp_text, trip)
   log(okl and (line .. '; run stack: ' .. BTS.stack_text(entity) .. '; ' .. (okf and fp or ('find_path_to_entity: reading it failed: ' .. tostring(fp))))
         or ('backpack_to_storage: probe (' .. tostring(why) .. ') failed: ' .. tostring(line)))
end
-- the first give-up of each kind, with its step and storage (once per game session)
function BTS.first_failure(why, entity, trip)
   if why ~= 'gave_up' then BTS.probe(why, entity, trip) end
   if BTS.logged[why] then return end
   BTS.logged[why] = true
   local okl, line = pcall(function()
      local s = trip.storage
      local valid = s ~= nil and s:is_valid()
      local here = entity:is_valid() and radiant.entities.get_world_grid_location(entity) or nil
      local okc, conn = pcall(_radiant.sim.topology.are_connected, entity, s)
      local sc = valid and s:get_component('stonehearth:storage')
      local carried = radiant.entities.get_carrying(entity)
      return string.format('backpack_to_storage: first trip given up (%s): %s in its %s step; waited %.0f s of pathfinder time (game time / speed %g; the limit %.0f s), %.1f s real since the step began; the storage %s (%s) at %s, %s blocks away; connected now: %s, full: %s; carrying the item: %s',
            why, tostring(entity), tostring(trip.phase), trip.waited or 0, BTS.speed(), BTS.dur(why == 'gave_up' and 'STILL_LIMIT' or 'PATH_LIMIT'),
            BTS.real() - (trip.real or BTS.real()), tostring(s), valid and tostring(s:get_uri()) or 'gone', tostring(trip.at),
            (here and trip.at) and string.format('%.1f', BTS.dist(here, trip.at)) or '?',
            okc and tostring(conn) or 'error', sc and tostring(sc:is_full()) or '?', tostring(carried ~= nil and carried == trip.item))
   end)
   log(okl and (line .. '; run stack: ' .. BTS.stack_text(entity)) or ('backpack_to_storage: first trip given up (' .. tostring(why) .. '); describing it failed: ' .. tostring(line)))
end
function BTS.skipped(eid, sid, now)
   local e = BTS.skip[eid .. ':' .. sid]
   return e ~= nil and e.skip == true and e.till > now
end

-- Why the restock director would not carry this backpack item to storage (nil: it would): its restockable test
-- (restock_director.lua _make_is_restockable_predicate; ACE's the same, + is_undeployable) without the container and
-- in-world checks (it is in a backpack), and ACE's no_restock material (ACE restock_director.lua _on_item_added)
function BTS.refuse(item, player_id)
   if not TSB.can_take(item) then
      return 'no_storage'
   end
   if radiant.entities.get_player_id(item) ~= player_id then
      return 'other_owner'                                  -- (a lent worker's home-town item; a loaned one stays its town's)
   end
   if item:get_component('stonehearth:ghost_form') or item:get_component('stonehearth:construction_progress') then
      return 'not_restockable'
   end
   local efc = item:get_component('stonehearth:entity_forms')
   if efc and type(efc.get_should_restock) == 'function' and not efc:get_should_restock() then
      return 'not_restockable'
   end
   local ifc = item:get_component('stonehearth:iconic_form')
   local root = ifc and type(ifc.get_root_entity) == 'function' and ifc:get_root_entity() or item
   local rsc = root:get_component('stonehearth:storage')
   if rsc then
      if type(rsc.is_undeployable) == 'function' then
         if not rsc:is_undeployable() then return 'not_restockable' end
      elseif not rsc:is_empty() then
         return 'not_restockable'
      end
   end
   if radiant.entities.is_material(root, 'no_restock') then
      return 'not_restockable'
   end
   return nil
end

-- the storages that would take the item, nearest first (at most TRIES); also whether a filter passed and one had room
function BTS.candidates(it, entries, ctx)
   local list, seen, passed, room = {}, {}, false, false
   for _, entry in pairs(entries) do
      if type(entry) == 'table' and type(entry.filter_fn) == 'function' and entry.filter_fn(it) then
         passed = true
         for _, sl in ipairs({ entry.storages, entry.high_quality_storages or false }) do   -- (ACE keeps two lists)
            for sid, storage in pairs(sl or {}) do
               local sc = not seen[sid] and storage:is_valid() and storage:get_component('stonehearth:storage')
               seen[sid] = true
               if sc and sc:can_reserve_space() then
                  room = true
                  if ctx.connected[sid] == nil then
                     local okr, r = pcall(_radiant.sim.topology.are_connected, ctx.entity, storage)
                     ctx.connected[sid] = okr and r == true
                  end
                  if ctx.connected[sid] and not BTS.skipped(ctx.eid, sid, ctx.now) then
                     if ctx.places[sid] == nil then
                        ctx.places[sid] = (BTS.hooks.place and BTS.hooks.place(storage, ctx.from))
                              or radiant.entities.get_world_grid_location(storage) or false
                     end
                     local at = ctx.places[sid]
                     if at then list[#list + 1] = { storage = storage, at = at, d = BTS.dist(ctx.from, at), sid = sid } end
                  end
               end
            end
         end
      end
   end
   table.sort(list, function(a, b) if a.d ~= b.d then return a.d < b.d end return a.sid < b.sid end)
   for i = #list, BTS.TRIES + 1, -1 do list[i] = nil end
   return list, passed, room
end

-- the trip's next storage that still has room: its lease, true; false when none is left
function BTS.lease(trip, eid, now)
   while trip.ci < #trip.cands do
      trip.ci = trip.ci + 1
      local cand = trip.cands[trip.ci]
      local s = cand.storage
      local sc = s:is_valid() and s:get_component('stonehearth:storage')
      if sc and not BTS.skipped(eid, cand.sid, now) then
         local lease = sc:reserve_space(nil, BTS.LEASE, 1)
         if lease then
            trip.storage, trip.at, trip.lease = s, cand.at, lease
            return true
         end
      end
   end
   trip.storage, trip.lease = nil, nil
   return false
end

-- The unload plan: { trips = { { item, cands, storage, lease, at, carried } in walking order }, kept = { id -> why },
-- carried, from, all (one reason for every item), stock (an NPC / no backpack: the stock drop) } or nil when the hands
-- and backpack are empty. only_carried: the hands alone. Refusals are counted here (quiet: not; the unload action's
-- thinks). leases: every lease taken, for the caller to drop if this errors half way.
function BTS.plan(entity, leases, only_carried, quiet)
   local c = quiet and setmetatable({}, { __index = function() return 0 end }) or BTS.counts
   local backpack = entity:get_component('stonehearth:storage')
   local carried = radiant.entities.get_carrying(entity)
   local items = {}
   if not only_carried and backpack and not backpack:is_empty() then
      for _, it in pairs(backpack:get_items()) do items[#items + 1] = it end
      table.sort(items, function(a, b) return a:get_id() < b:get_id() end)
   end
   if carried then table.insert(items, 1, carried) end
   if #items == 0 then return nil end
   local plan = { trips = {}, kept = {}, carried = carried, from = radiant.entities.get_world_grid_location(entity) }
   local function keep_all(why)
      for _, it in ipairs(items) do plan.kept[it:get_id()] = why end
      c.kept, c[why] = c.kept + #items, c[why] + #items
      plan.all = why
      return plan
   end
   if not backpack or backpack:get_type() ~= 'backpack' then plan.stock = true; return plan end
   local okn, npc = pcall(stonehearth.player.is_npc, stonehearth.player, entity)
   if not okn or npc then plan.stock = true; return plan end
   local okt, target = pcall(stonehearth.combat.get_primary_target, stonehearth.combat, entity)
   if okt and target ~= nil and target:is_valid() then return keep_all('fighting') end
   local player_id = radiant.entities.get_work_player_id(entity)
   local inventory = player_id and stonehearth.inventory:get_inventory(player_id)
   local okd, types = pcall(function() return stonehearth.constants.inventory.restock_director.types end)
   local director = inventory and okd and type(types) == 'table' and inventory:get_restock_director(types.RESTOCK)
   local entries = director and rawget(director, '_storages_by_filter')
   if not plan.from or type(entries) ~= 'table' then return keep_all('no_storage') end
   local ctx = { entity = entity, eid = entity:get_id(), now = BTS.now(), from = plan.from, connected = {}, places = {} }
   local trips, first = {}, nil
   for _, it in ipairs(items) do
      local why = BTS.refuse(it, player_id)
      if not why then
         local cands, passed, room = BTS.candidates(it, entries, ctx)
         local trip = { item = it, cands = cands, ci = 0, carried = it == carried }
         if BTS.lease(trip, ctx.eid, ctx.now) then
            leases[#leases + 1] = trip.lease
            if trip.carried then first = trip else trips[#trips + 1] = trip end
         else
            why = (not passed and 'no_storage') or (not room and 'storages_full') or (#cands == 0 and 'unreachable') or 'storages_full'
         end
      end
      if why then
         plan.kept[it:get_id()] = why
         c.kept, c[why] = c.kept + 1, c[why] + 1
      end
   end
   -- walking order: the carried item first, then always the nearest next storage
   local cur = plan.from
   if first then plan.trips[1] = first; cur = first.at end
   while #trips > 0 do
      local bi, bd
      for i, trip in ipairs(trips) do
         local d = BTS.dist(cur, trip.at)
         if not bi or d < bd then bi, bd = i, d end
      end
      local trip = table.remove(trips, bi)
      plan.trips[#plan.trips + 1] = trip
      cur = trip.at
   end
   return plan
end

-- the hands into the backpack (over its capacity by one when it is full), else the stock drop (forced, counted)
function BTS.into_backpack(ai, entity)
   local got, why = TSB.stow_now(entity, true)
   if got or why == 'gone' then return end
   local c = BTS.counts
   c.forced = c.forced + 1
   if why == 'not_backpack_item' or why == 'not_taken' then c.forced_item = c.forced_item + 1 else c.forced_over = c.forced_over + 1 end
   ai:execute('stonehearth:drop_carrying_now')
end

-- a trip's step begins ('walk': to the storage, the item still in the backpack; 'pickup': out of the backpack at the
-- storage; 'drop': drop_carrying_in_storage from there; the unload action's: 'think', then 'walk' for its whole run)
function BTS.start_trip(trip, entity, phase)
   trip.started = BTS.now()
   trip.last, trip.waited, trip.moved, trip.phase, trip.real = trip.started, 0, false, phase, BTS.real()
   trip.pos = radiant.entities.get_world_grid_location(entity)
   trip.from_pos = trip.pos
   BTS.fp_forget(trip)
   if phase == 'walk' and BTS.probe_on() then pcall(BTS.fp_watch, trip, entity) end
end

-- The trips, path first (goto_entity with the item still in the backpack, then out of it and into the storage there);
-- true when the citizen walked (a task is then planned again). room: the hands alone (task_start_backpack's full
-- backpack; an item that does not go in stays in the hands for its caller)
function BTS.trips(self, ai, entity, plan, room)
   local c = BTS.counts
   local moved, from, eid = false, plan.from, entity:get_id()
   local backpack = entity:get_component('stonehearth:storage')
   local carried = plan.carried
   if not room and carried and plan.kept[carried:get_id()] and radiant.entities.get_carrying(entity) == carried then
      BTS.into_backpack(ai, entity)                          -- (the hands must be empty to take from the backpack)
   end
   for _, trip in ipairs(plan.trips) do
      local item = trip.item
      local carrying = radiant.entities.get_carrying(entity)
      local skip
      if not item:is_valid() then
         skip = 'gone'
      elseif trip.carried then
         skip = carrying ~= item and 'gone' or nil
      elseif carrying then
         skip = 'failed'                                     -- (something else in the hands)
      elseif not backpack or not backpack:contains_item(item:get_id()) then
         skip = 'gone'
      end
      if skip then
         BTS.unlease(trip)
         if skip == 'failed' then
            c.failed = c.failed + 1
            break
         end
      else
         self._stonehearth_expanded_trip = trip
         local stored, took, failed, no_path = false, trip.carried, false, false
         while trip.storage do
            local sc = trip.storage:is_valid() and trip.storage:get_component('stonehearth:storage')
            no_path = false
            if sc and not sc:is_full() then
               BTS.start_trip(trip, entity, 'walk')
               local walked                                   -- (the sync walk, test switch: see BTS.sync_walk)
               walked, no_path = BTS.sync_walk(ai, entity, trip.storage)
               if not no_path then
                  moved = true
                  if not walked then
                     ai:execute('stonehearth:goto_entity', { entity = trip.storage })
                  end
               end
               if not no_path and not sc:is_full() then
                  if not took then
                     BTS.start_trip(trip, entity, 'pickup')
                     ai:execute('stonehearth:pickup_item_type_from_backpack', {
                        filter_fn = function(e) return e == item end,
                        description = 'unloading the backpack into storage',
                        keep_item_player_id = true,          -- (as stock's unload: the item keeps its owner)
                     })
                     if radiant.entities.get_carrying(entity) ~= item then
                        failed = true
                        break
                     end
                     took = true
                  end
                  BTS.start_trip(trip, entity, 'drop')
                  ai:execute('stonehearth:drop_carrying_in_storage', { storage = trip.storage })
                  stored = radiant.entities.get_carrying(entity) ~= item
               end
            end
            BTS.unlease(trip)
            if stored then
               break
            end
            if not no_path then
               c.full_at_drop = c.full_at_drop + 1            -- (full by then: the next storage that takes it)
            end
            if not BTS.lease(trip, eid, BTS.now()) then break end
            c.next_storage = c.next_storage + 1
         end
         self._stonehearth_expanded_trip = nil
         if failed then
            BTS.unlease(trip)
            c.failed = c.failed + 1
            break
         end
         if stored then
            c.unloaded = c.unloaded + 1
            local at = trip.at or radiant.entities.get_world_grid_location(entity)
            if from and at then
               c.walk = c.walk + BTS.dist(from, at)
               from = at
            end
         else
            plan.kept[item:get_id()] = no_path and 'unreachable' or 'full_at_drop'   -- (both retried after RETRY_ROOM)
            c.kept = c.kept + 1
            if room then break end
            if took and radiant.entities.get_carrying(entity) == item then
               BTS.into_backpack(ai, entity)                  -- (back where it came from; one never taken out is there)
            end
         end
      end
   end
   return moved
end

-- one watchdog per unload (checks every CHECK of game time): a trip with no move for PATH_LIMIT of pathfinder time since
-- its step began (no path), or none for STILL_LIMIT since its last move -> that storage skipped for FORGET, the AI aborted
function BTS.watch(self, ai, entity)
   local okw, w = pcall(stonehearth.calendar.set_interval, stonehearth.calendar, 'stonehearth_expanded backpack unload', BTS.CHECK, function()
      if not self._stonehearth_expanded_watch then return end
      if not entity:is_valid() then
         BTS.release(self)
         return
      end
      local trip = self._stonehearth_expanded_trip
      if not trip or not trip.started then return end
      local here = radiant.entities.get_world_grid_location(entity)
      BTS.tick(trip)
      if here and (not trip.pos or here.x ~= trip.pos.x or here.y ~= trip.pos.y or here.z ~= trip.pos.z) then
         if trip.pos and not trip.moved and trip.phase == 'walk' then
            local c, r = BTS.counts, BTS.real() - (trip.real or BTS.real())
            c.walks = c.walks + 1
            BTS.walk_real = BTS.walk_real + r
            if r > BTS.walk_real_max then BTS.walk_real_max = r end
         end
         if trip.pos then trip.moved = true end
         trip.pos, trip.waited = here, 0
         return
      end
      local why
      if not trip.moved and trip.waited >= BTS.dur('PATH_LIMIT') then
         why = 'no_path'
      elseif trip.moved and trip.waited >= BTS.dur('STILL_LIMIT') then
         why = 'gave_up'
      end
      if why then
         BTS.counts[why] = BTS.counts[why] + 1
         if why == 'no_path' and trip.phase == 'walk' then pcall(BTS.fp_tally, trip) end
         BTS.first_failure(why, entity, trip)
         BTS.remember(entity, trip.storage, true)
         BTS.release(self)
         BTS.report()
         pcall(ai.abort, ai, 'stonehearth_expanded: the backpack unload made no progress')
      end
   end)
   if okw then self._stonehearth_expanded_watch = w end
end

-- the leases and the watchdog of an unload (its end, or the drop action's stop: cut). A trip cut short counts against its
-- storage when the citizen got there (within NEAR of the storage: the drop itself failed); a citizen stopped on the way
-- (a preemption: eating, a task, an alarm) or while taking the item out of the backpack is only counted as interrupted;
-- one stopped before the first step of its walk (the path still searched; the item still in the backpack) is counted,
-- not held against the storage (the 12-03 run: summed up, those waits made "no path" out of preemptions)
function BTS.release(self, entity, cut)
   local plan, trip = self._stonehearth_expanded_unload, self._stonehearth_expanded_trip
   self._stonehearth_expanded_unload, self._stonehearth_expanded_trip = nil, nil
   BTS.fp_forget(trip)
   if cut and plan and trip and trip.storage and entity then
      local c = BTS.counts
      local here = entity:is_valid() and radiant.entities.get_world_grid_location(entity) or nil
      local walked = here and trip.from_pos and BTS.dist(here, trip.from_pos) >= 1
      local arrived = here and trip.at and BTS.dist(here, trip.at) <= BTS.NEAR
      if trip.phase == 'drop' and arrived then
         c.cut = c.cut + 1
         BTS.remember(entity, trip.storage, false)
      elseif walked or trip.phase ~= 'walk' then
         c.interrupted = c.interrupted + 1
      else
         c.path_stops = c.path_stops + 1
      end
   end
   if plan then
      for _, t in ipairs(plan.trips) do BTS.unlease(t) end
   end
   local w = self._stonehearth_expanded_watch
   self._stonehearth_expanded_watch = nil
   if w then pcall(w.destroy, w) end
end

-- the full-backpack rule: a backpack this unload left full puts down as few of the items it could not store as frees one
-- place (forced, counted): first what no storage of the town takes at all, then the rest
BTS.UNBLOCK_RANK = { no_storage = 1, other_owner = 2, not_restockable = 3, unreachable = 4, storages_full = 5, full_at_drop = 6,
                     stuck = 7 }
function BTS.unblock(ai, entity, plan)
   if plan.all == 'fighting' or radiant.entities.get_carrying(entity) then return end
   local bp = entity:get_component('stonehearth:storage')
   if not bp or not bp:is_full() then return end
   local ids = {}
   for id in pairs(bp:get_items()) do
      if plan.kept[id] then ids[#ids + 1] = id end
   end
   local rank = BTS.UNBLOCK_RANK
   table.sort(ids, function(a, b)
      local ra, rb = rank[plan.kept[a]] or 7, rank[plan.kept[b]] or 7
      if ra ~= rb then return ra < rb end
      return a < b
   end)
   local c = BTS.counts
   for _, id in ipairs(ids) do
      if not bp:is_full() then break end
      local it = bp:get_items()[id]
      if it and it:is_valid() then
         ai:execute('stonehearth:pickup_item_type_from_backpack', {
            filter_fn = function(e) return e == it end,
            description = 'putting down what no storage takes',
            keep_item_player_id = true,
         })
         if radiant.entities.get_carrying(entity) ~= it then break end
         c.forced, c.forced_full = c.forced + 1, c.forced_full + 1
         ai:execute('stonehearth:drop_carrying_now')
      end
   end
end

-- what an unload left in the backpack, for RETRY, or RETRY_ROOM when one of them was kept for want of room or a way (a
-- storage may have room by then); not during a fight (the unload after it plans them). The errand gate's wait ends here.
function BTS.settle(entity, plan)
   local eid = entity:get_id()
   BTS.wait_end(eid)
   local bp = entity:get_component('stonehearth:storage')
   if plan.all == 'fighting' or not bp or bp:is_empty() then
      if BTS.left[eid] then BTS.left[eid], BTS.lefts = nil, BTS.lefts - 1 end
      return
   end
   local ids, retry = {}, 'RETRY'
   for id in pairs(bp:get_items()) do
      ids[id] = true
      if BTS.room_reasons[plan.kept[id] or ''] then retry = 'RETRY_ROOM' end
   end
   if not BTS.left[eid] then
      if BTS.lefts >= 1024 then BTS.left, BTS.lefts = {}, 0 end
      BTS.lefts = BTS.lefts + 1
   end
   BTS.left[eid] = { ids = ids, till = BTS.now() + BTS.dur(retry) }
end
-- The idle drop's clock for a full backpack it leaves to the unload action (full: still full with trips planned; false
-- ends it): pathfinder time added up at each idle drop, a gap counted as FULL_GAP of game time at most (work, meals and
-- sleep in between do not count); true once it reaches FULL_GATE. Without it a hauler whose full backpack's storages the
-- topology connects but no path reaches stood idle for good: the errand gate waits while the backpack is full, the unload
-- action's give-up per storage may start over with each of its thinks (not checked: the engine's side), its skips
-- (FORGET) end before a third storage is given up, and the full-backpack rule ran only when no trip was planned (1.1,
-- player report 2026-12-10).
function BTS.full_stuck(entity, full)
   local eid = entity:get_id()
   local f = BTS.full[eid]
   if not full then
      if f then BTS.full[eid], BTS.fulls = nil, BTS.fulls - 1 end
      return false
   end
   local now = BTS.now()
   if not f then
      if BTS.fulls >= 1024 then BTS.full, BTS.fulls = {}, 0 end
      BTS.fulls = BTS.fulls + 1
      BTS.full[eid] = { last = now, waited = 0 }
      return false
   end
   local dt = math.min(now - f.last, BTS.dur('FULL_GAP'))
   if dt > 0 then f.waited = f.waited + dt / BTS.speed() end
   f.last = now
   return f.waited >= BTS.dur('FULL_GATE')
end
-- the errand gate's wait of a citizen: since when (started now when start), or ended
function BTS.wait_since(eid)
   local since = BTS.waiting[eid]
   if not since then
      if BTS.waitings >= 1024 then BTS.waiting, BTS.waitings = {}, 0 end
      BTS.waitings = BTS.waitings + 1
      since = BTS.now()
      BTS.waiting[eid] = since
   end
   return since
end
function BTS.wait_end(eid)
   if BTS.waiting[eid] then BTS.waiting[eid], BTS.waitings = nil, BTS.waitings - 1 end
end
-- true when the backpack holds only what an unload left in it (fresh: within RETRY) and is not full (a full one is
-- planned again: the full-backpack rule)
function BTS.settled(entity, fresh)
   local left = BTS.left[entity:get_id()]
   if not left or (fresh and left.till <= BTS.now()) then return false end
   local bp = entity:get_component('stonehearth:storage')
   if not bp or bp:is_empty() or bp:is_full() then return false end
   for id in pairs(bp:get_items()) do
      if not left.ids[id] then return false end
   end
   return true
end
-- why the restock errand waits (nil: it does not); only once the idle drop unloads into storage (its idle offer is the way
-- out of every wait). Always: a full backpack, or the hands with a backpack the carried item would fill (the errand's
-- step 2 puts it in at think time; its pickup step then cannot think: stock pickup_item_into_backpack_action.lua 16-21,
-- put_carrying_in_backpack_action.lua 24-27, and the consider timeout would fail the errand for every hauler). For at most
-- GATE of game time since the first wait (a busy worker may not idle soon; it then takes the errand with the items in its
-- backpack, for the unload action at idle; backpack_to_storage_errand_stay off: the errand's own step 3 unloads): the
-- hands, items no unload has tried within RETRY.
function BTS.blocked(entity, carrying)
   if not BTS.idle_ready then return nil end
   local eid = entity:get_id()
   local bp = entity:get_component('stonehearth:storage')
   if bp and bp:get_type() ~= 'backpack' then bp = nil end
   local why, hard
   if bp and (bp:is_full() or (carrying and bp:get_num_items() + 1 >= bp:get_capacity())) then
      why, hard = carrying and 'the hands and a backpack they would fill' or 'a full backpack', true
   elseif carrying then
      why = 'the hands'
   elseif bp and not bp:is_empty() and not BTS.settled(entity, true) then
      why = 'the backpack'
   end
   if not why then
      BTS.wait_end(eid)
      return nil
   end
   local okn, npc = pcall(stonehearth.player.is_npc, stonehearth.player, entity)
   if not okn or npc then return nil end
   if not hard and BTS.now() - BTS.wait_since(eid) >= BTS.dur('GATE') then
      BTS.counts.gate_opened = BTS.counts.gate_opened + 1
      return nil
   end
   return why
end

function BTS.unload(prev_run, self, ai, entity, args, site)
   local c = BTS.counts
   if site ~= 'idle' and not radiant.entities.get_carrying(entity) and BTS.settled(entity, true) then
      return                                                 -- leftovers only, tried within RETRY: the task goes on
   end
   local leases = {}
   local okp, plan = pcall(BTS.plan, entity, leases)
   if not okp then
      for _, lease in ipairs(leases) do pcall(lease.destroy, lease) end
      c.failed = c.failed + 1
      if not BTS.plan_error then
         BTS.plan_error = true
         log('backpack_to_storage: an unload plan failed; the backpack was kept, the hands emptied into it (' .. tostring(plan) .. ')')
      end
      if radiant.entities.get_carrying(entity) then BTS.into_backpack(ai, entity) end
      -- tried: the gate and the idle drop wait for new items or RETRY (a lasting error would otherwise stop this citizen's
      -- hauling and replan at every idle); a full backpack still frees one place
      local okf, failed = pcall(function()
         local kept, bp = {}, entity:get_component('stonehearth:storage')
         for id in pairs(bp and bp:get_items() or {}) do kept[id] = 'failed' end
         return { trips = {}, kept = kept }
      end)
      if okf then
         BTS.settle(entity, failed)
         BTS.unblock(ai, entity, failed)
      end
      BTS.report()
      return
   end
   if not plan then
      return
   end
   if plan.stock then
      c.npc = c.npc + 1
      return prev_run(self, ai, entity, args)               -- an NPC: the stock drop
   end
   c.unloads, c[site] = c.unloads + 1, c[site] + 1
   local idle_top = site == 'idle' and BTS.top_for(entity)
   if idle_top or BTS.stay_on(site) then
      -- the unload action takes the backpack into storage (its path planned before it runs, at its own priority): here
      -- the hands go into the backpack, and a backpack nothing more can leave keeps the full-backpack rule.
      -- The restock errand start (switch backpack_to_storage_errand_stay, on by default; GitHub issue #16 "hearthlings
      -- freeze"): no walk either. A walk from this step never started (walk probe 2, 2026-12-10: the nested goto_entity
      -- and its steps ready, never started, while the errand's steps 4-5 were already started: the item reserved, the
      -- walk to it under way), so the hauler stood until the watchdog gave the trip up (1 game hour of pathfinder time,
      -- 33 s real at 1x) and the errand started over into the same walk: 128 such unloads stored 0 items. The items stay
      -- in the backpack, untried, for the unload action (or the idle drop) to store at idle; the errand goes on from
      -- where the citizen stands, as planned. Its think already counted them (stock's drop step changes no think state;
      -- step 2 put the hands in at think time), the gate keeps a full backpack or hands that would fill it from taking
      -- an errand, and the errand's own unload loop ends when no backpack item fits its storage (backpack_unload_wait /
      -- ACE PATCH 35). The full-backpack clock (full_stuck) stays the idle drop's.
      -- The patrol start (switch backpack_to_storage_patrol_stay, on by default): the same hang (errand-stay launch
      -- 2026-12-10 20:12: with the errand fixed, every walk given up without a path was patrol > drop_backpack_contents
      -- _on_ground > goto_entity, the path found and the walk never started; 11 stands of 33 s in 13 minutes). No walk:
      -- the patrol goes on as planned, the hands into the backpack (over its capacity by one when it is full, as the
      -- idle drop does), the items for the unload action at idle. A patrol has no errand gate; a full backpack is the
      -- idle drop's (full_stuck and the full-backpack rule there).
      -- The workshop start and ACE's training start (switches backpack_to_storage_workshop_stay / _training_stay, on by
      -- default; user 2026-12-10 "Yes"): the same (errand + patrol stay launch 20:49: all 9 walks given up without a
      -- path were one wizard's craft_item > drop_backpack_contents_on_ground > goto_entity; training has the same kind
      -- of step). A craft does not need the backpack: the ingredients and the products are the crafter's own pouch
      -- (stock work_at_workshop_action.lua 7-9, produce_crafted_items.lua 40-54: add_carrying_to_crafting_items).
      for _, t in ipairs(plan.trips) do BTS.unlease(t) end
      if plan.carried and radiant.entities.get_carrying(entity) == plan.carried then
         BTS.into_backpack(ai, entity)
      end
      if not idle_top then c[site .. '_stay'] = (c[site .. '_stay'] or 0) + 1 end
      local bp = entity:get_component('stonehearth:storage')
      local stuck = idle_top and BTS.full_stuck(entity, #plan.trips > 0 and bp ~= nil and bp:is_full())
      if stuck then
         -- the unload action has not emptied this full backpack within FULL_GATE (no path to a storage the topology
         -- connects, or every storage it tries skipped in turn): the planned items count as kept, the rule frees a place
         for _, t in ipairs(plan.trips) do
            local id = t.item and t.item:is_valid() and t.item:get_id()
            if id and not plan.kept[id] then plan.kept[id] = 'stuck' end
         end
         c.forced_stuck = c.forced_stuck + 1
         BTS.full_stuck(entity, false)
      end
      if #plan.trips == 0 or stuck then
         BTS.unblock(ai, entity, plan)
         BTS.settle(entity, plan)
      end
      BTS.report()
      return
   end
   self._stonehearth_expanded_unload = plan
   BTS.watch(self, ai, entity)
   local moved = BTS.trips(self, ai, entity, plan)
   BTS.release(self)
   BTS.unblock(ai, entity, plan)
   BTS.settle(entity, plan)
   BTS.report()
   if moved and site ~= 'idle' then
      c.replans = c.replans + 1
      ai:abort('stonehearth_expanded: the backpack went into storage; the ' .. site .. ' plans again from here')
   end
end

-- task_start_backpack's full backpack at a task start that can wait: the carried item into storage (or, the default, no
-- walk: false, and the caller puts it over the capacity by one); true when it went
-- in, and whether the citizen walked (an item that does not go in stays in the hands)
function BTS.room(self, ai, entity)
   if not BTS.installed or not BTS.on() then
      return false
   end
   local bp = entity:get_component('stonehearth:storage')
   if BTS.stay_on('room') and bp and bp:get_type() == 'backpack' and TSB.over_ok()
      and bp:get_num_items() < bp:get_capacity() + TSB.OVER then
      -- (switch backpack_to_storage_room_stay, on by default; all task-start stay launch 2026-12-10 21:48: the 2 walks
      -- given up without a path were this walk, `eat > get_food > drop_carrying_now > goto_entity` and the same before
      -- sleep, 2 of 9 such starts: the path found, the walk never started, as at the errand start; after the give-up
      -- the item went over the capacity anyway.) No walk: the caller puts the carried item into the backpack over its
      -- capacity by one (task_start_backpack's STAY answer, TSB.stow_now); the full backpack holds the errand gate and
      -- goes to the unload action at idle. A backpack already over its capacity: see below.
      BTS.counts.room_stay = BTS.counts.room_stay + 1
      BTS.report()
      return false
   end
   if BTS.stay_on('room') and BTS.stay_on('room_over') and bp and bp:get_type() == 'backpack' then
      -- (switch backpack_to_storage_room_over_stay, on by default; issue 16 reopened 2026-12-14: the one task-start walk
      -- left in 1.1, the same nested goto_entity that hung at every other task start: path found, walk never started,
      -- 33 s real until the watchdog per storage tried. Any task start that can wait reaches it: eat, sleep, a crafter's
      -- collect_ingredient.) A backpack already over its capacity: no walk either. The caller finds no room over the
      -- capacity (TSB.stow_now's 'over') and drops the carried item on the ground where stock drops it (counted forced,
      -- forced_over), which is where it went after the hang anyway; a hauler restocks it and the unload action empties
      -- the backpack at idle.
      BTS.counts.room_over_stay = BTS.counts.room_over_stay + 1
      BTS.report()
      return false
   end
   local leases = {}
   local okp, plan = pcall(BTS.plan, entity, leases, true)
   if not okp then
      for _, lease in ipairs(leases) do pcall(lease.destroy, lease) end
      return false
   end
   if not plan or plan.stock or #plan.trips == 0 then
      return false
   end
   local c = BTS.counts
   c.unloads, c.room = c.unloads + 1, c.room + 1
   self._stonehearth_expanded_unload = plan
   BTS.watch(self, ai, entity)
   local moved = BTS.trips(self, ai, entity, plan, true)
   BTS.release(self)
   BTS.report()
   return radiant.entities.get_carrying(entity) ~= plan.carried, moved
end

-- THE UNLOAD ACTION (see the header): one backpack item per run, its path searched at think time.
-- true while it takes this citizen's backpack: the switch on, the action given to this citizen, the idle drop wrapped
function BTS.top_active()
   return BTS.top_hooked == true and BTS.idle_ready == true and BTS.on() and BTS.top_on()
end
function BTS.top_for(entity)
   if not BTS.top_active() then return false end
   local ok, has = pcall(function()
      local aic = entity:get_component('stonehearth:ai')
      return type(aic) == 'table' and rawget(aic, BTS.TOP_KEY) == true
   end)
   return ok and has == true
end
-- its think state (self._ttu = { ai, entity, cur = the think's CURRENT, trip, timer, watch, started }): timers ended
function BTS.top_clear(st)
   for _, k in ipairs({ 'timer', 'watch' }) do
      local h = st[k]
      st[k] = nil
      if h then pcall(h.destroy, h) end
   end
end
-- look again after secs of game time (leftovers' RETRY, a skip's FORGET, new room)
function BTS.top_later(self, secs)
   local st = self._ttu
   local okt, t = pcall(stonehearth.calendar.set_timer, stonehearth.calendar, 'stonehearth_expanded backpack unload later',
                        math.max(secs or 0, 60), function()
      if self._ttu == st and st.thinking and not st.started then
         st.timer = nil
         BTS.top_plan(self)
      end
   end)
   if okt then st.timer = t end
end
-- Plans the nearest backpack item that goes into storage (BTS.plan, uncounted; no lease while thinking: it is taken at
-- the start) and sets the think output (the compound's goto_entity then searches the path), or waits: leftovers tried
-- within RETRY, nothing that goes now (tried: BTS.settle, as an unload). A storage with no path within PATH_LIMIT of
-- thinking (pathfinder time) is skipped for FORGET and the next one planned.
function BTS.top_plan(self)
   local st = self._ttu
   if not st or not st.thinking or st.started then return end
   BTS.top_clear(st)
   st.trip = nil
   local ai, entity, c = st.ai, st.entity, BTS.counts
   if not entity:is_valid() or not BTS.top_active() or radiant.entities.get_carrying(entity) then return end
   local bp = entity:get_component('stonehearth:storage')
   if not bp or bp:is_empty() then return end
   local left = BTS.left[entity:get_id()]
   if left and BTS.settled(entity, true) then
      return BTS.top_later(self, left.till - BTS.now())
   end
   local cool = BTS.top_cool[entity:get_id()]
   if cool then
      if BTS.top_cool_on() and cool > BTS.now() then         -- (a trip of this citizen just ended without storing)
         c.top_cooled = c.top_cooled + 1
         return BTS.top_later(self, cool - BTS.now())
      end
      BTS.top_cool[entity:get_id()] = nil
   end
   c.top_thinks = c.top_thinks + 1
   local leases = {}
   local okp, plan = pcall(BTS.plan, entity, leases, false, true)
   if not okp then
      for _, lease in ipairs(leases) do pcall(lease.destroy, lease) end
      if not BTS.top_error then
         BTS.top_error = true
         log('backpack_to_storage: an unload action plan failed (' .. tostring(plan) .. ')')
      end
      return BTS.top_later(self, BTS.dur('RETRY_ROOM'))
   end
   if not plan or plan.stock or plan.all then return end    -- (empty, an NPC / no backpack, a fight)
   local cur = type(st.cur) == 'table' and st.cur.storage or nil
   local items = type(cur) == 'table' and type(cur.items) == 'table' and cur.items or nil
   local trip
   for _, t in ipairs(plan.trips) do
      BTS.unlease(t)
      local known = items == nil
      if not known then                                     -- (the pickup step thinks from CURRENT: an item it lacks
         for _, i in pairs(items) do                         -- could never be picked; the next think has it)
            if i == t.item then known = true; break end
         end
      end
      if not trip and known and not t.carried then trip = t end
   end
   if not trip then
      if #plan.trips == 0 then BTS.settle(entity, plan) end
      return BTS.top_later(self, BTS.dur('RETRY_ROOM'))
   end
   st.trip = trip
   trip.lease = nil
   BTS.start_trip(trip, entity, 'think')
   local okw, w = pcall(stonehearth.calendar.set_interval, stonehearth.calendar, 'stonehearth_expanded backpack unload think', BTS.CHECK, function()
      if self._ttu ~= st or not st.thinking or st.started or st.trip ~= trip then return end
      BTS.tick(trip)
      if trip.waited >= BTS.dur('PATH_LIMIT') then
         c.top_no_path = c.top_no_path + 1
         BTS.first_failure('no_path while thinking (unload action)', entity, trip)
         BTS.remember(entity, trip.storage, true)
         BTS.report()
         st.trip = nil
         pcall(ai.clear_think_output, ai)
         BTS.top_plan(self)
      end
   end)
   if okw then st.watch = w end
   c.top_ready = c.top_ready + 1
   local item = trip.item
   ai:set_think_output({ storage = trip.storage, item = item, filter_fn = function(e) return e == item end })
end
function BTS.top_think(self, ai, entity)
   BTS.top_unthink(self)
   self._ttu = { ai = ai, entity = entity, cur = ai.CURRENT, thinking = true }
   if type(ai.CURRENT) == 'table' and ai.CURRENT.carrying then
      return                                                 -- (the hands first: the idle drop, a task's drop step)
   end
   BTS.top_plan(self)
end
-- (stop_thinking also comes right after start: a started run keeps its trip)
function BTS.top_unthink(self)
   local st = self._ttu
   if not st then return end
   st.thinking = false
   if not st.started then BTS.top_clear(st) end
end
-- the run starts: the storage's lease now (full since the think: abort, the next think plans another), the watchdog
function BTS.top_start(self, ai, entity)
   local st = self._ttu
   local trip = st and st.trip
   if not trip then
      ai:abort('stonehearth_expanded: the backpack unload has nothing planned')
      return
   end
   st.started = true
   BTS.top_clear(st)
   local s = trip.storage
   local sc = s and s:is_valid() and s:get_component('stonehearth:storage')
   local lease = sc and sc:reserve_space(nil, BTS.LEASE, 1)
   if not lease then
      BTS.counts.top_lease_fail = BTS.counts.top_lease_fail + 1
      ai:abort('stonehearth_expanded: the storage filled up before the backpack unload started')
      return
   end
   trip.lease = lease
   local c = BTS.counts
   c.top = c.top + 1
   st.from = radiant.entities.get_world_grid_location(entity)
   self._stonehearth_expanded_unload, self._stonehearth_expanded_trip = { trips = { trip } }, trip
   BTS.start_trip(trip, entity, 'walk')
   BTS.watch(self, ai, entity)
end
-- the run ends (done, aborted or preempted): stored, or counted as the drop action's stops are; an item taken out of
-- the backpack and not stored goes back into it (over its capacity by one if need be)
function BTS.top_stop(self, entity)
   local st = self._ttu
   self._ttu = nil
   if not st then return end
   BTS.top_clear(st)
   local trip = st.trip
   if not st.started or not trip then return end
   local c, item = BTS.counts, trip.item
   local s = trip.storage
   local sc = s and s:is_valid() and s:get_component('stonehearth:storage')
   local valid = entity:is_valid()
   if item:is_valid() and sc and sc:contains_item(item:get_id()) then
      c.unloaded, c.top_stored = c.unloaded + 1, c.top_stored + 1
      if st.from and trip.at then c.walk = c.walk + BTS.dist(st.from, trip.at) end
      BTS.release(self)
   else
      local holding = valid and radiant.entities.get_carrying(entity) == item
      if holding then trip.phase = 'drop' end
      local before = { cut = c.cut, interrupted = c.interrupted, path_stops = c.path_stops }
      local kind
      if holding and sc and sc:is_full() then
         c.full_at_drop = c.full_at_drop + 1                 -- (full when it got there: the next think plans another)
         BTS.release(self)
         kind = 'full at the storage'
      else
         BTS.release(self, entity, true)
         kind = (c.cut > before.cut and 'cut short at the storage') or (c.interrupted > before.interrupted and 'interrupted on the way')
               or (c.path_stops > before.path_stops and 'stopped before the first step') or 'given up (watchdog) or the storage gone'
      end
      if valid then
         BTS.diag_stop(entity, trip, kind)
         if BTS.top_cool_on() then BTS.top_cool[entity:get_id()] = BTS.now() + BTS.dur('TOP_COOL') end
      end
      if holding then
         local okb, got = pcall(TSB.stow_now, entity, true)
         if okb and got then c.top_back = c.top_back + 1 end
      end
   end
   BTS.report()
end
-- the action (one class and compound for every citizen: its key in the AI's action index is the same for all)
function BTS.top_action()
   if BTS.top_factory then
      return BTS.top_factory
   end
   local Unload = radiant.class()
   Unload.name = 'unload the backpack into storage (stonehearth_expanded_bugfix)'
   Unload.does = 'stonehearth:top'
   Unload.args = {}
   Unload.priority = BTS.TOP_PRIORITY
   Unload.sunk_cost_boost = BTS.TOP_SUNK
   function Unload:start_thinking(ai, entity, args) BTS.top_think(self, ai, entity) end
   function Unload:stop_thinking(ai, entity, args) BTS.top_unthink(self) end
   function Unload:start(ai, entity, args) BTS.top_start(self, ai, entity) end
   function Unload:stop(ai, entity, args) BTS.top_stop(self, entity) end
   local A = stonehearth.ai
   local factory = A:create_compound_action(Unload)
            :execute('stonehearth:goto_entity', { entity = A.PREV.storage })
            :execute('stonehearth:pickup_item_type_from_backpack', {
               filter_fn = A.BACK(2).filter_fn,
               description = 'unloading the backpack into storage',
               keep_item_player_id = true,
            })
            :execute('stonehearth:drop_carrying_in_storage', { storage = A.BACK(3).storage })
   BTS.top_cls, BTS.top_factory = Unload, factory
   return factory
end
-- gives the action to every entity given the stock idle drop (LEAVE_SITE's add_action hook); nil, or why not
function BTS.install_top()
   if BTS.top_hooked ~= nil then
      return BTS.top_why
   end
   if not BTS.top_on() then
      BTS.top_hooked, BTS.top_why = false, 'off (mods.stonehearth_expanded_bugfix.backpack_to_storage_top = false; default true)'
      return BTS.top_why
   end
   local hooked, why = LEAVE_SITE.hook()
   if not hooked then
      BTS.top_hooked, BTS.top_why = false, why
      return why
   end
   local okf, factory = pcall(BTS.top_action)
   if not okf then
      BTS.top_hooked, BTS.top_why = false, 'the action could not be made (' .. tostring(factory) .. ')'
      return BTS.top_why
   end
   local list = LEAVE_SITE.more[BTS.TOP_URI] or {}
   LEAVE_SITE.more[BTS.TOP_URI] = list
   list[#list + 1] = { key = BTS.TOP_KEY, action = factory, on = function() return BTS.on() and BTS.top_on() end }
   BTS.top_hooked = true
   return nil
end

-- wraps DropBackpackContentsOnGround:run (the stock one, or combat_keep_backpack's wrapper of it); once, for both mods
function BTS.install()
   if BTS.installed then
      return true
   end
   local ok, DBC = pcall(radiant.mods.require, 'stonehearth.ai.actions.drop_backpack_contents_on_ground_action')
   if not ok or type(DBC) ~= 'table' then
      return false, 'DropBackpackContentsOnGround not found'
   end
   local combat = rawget(stonehearth_expanded_bugfix, '_combat_keep_backpack_run')
   if not same_span(DBC.run, BACKPACK_DROP_FILE, 7, 28) and not (combat ~= nil and DBC.run == combat) then
      return false, 'DropBackpackContentsOnGround:run is neither the stock one (' .. BACKPACK_DROP_FILE .. ':7-28) nor combat_keep_backpack\'s wrapper of it'
   end
   if DBC.start_thinking ~= nil or DBC.stop ~= nil or type(DBC.args) ~= 'table' then
      return false, 'DropBackpackContentsOnGround is not the stock action (a start_thinking / stop of its own, or no argument list)'
   end
   local prev_run = DBC.run
   -- the argument, for DEBUG's argument check (ai_service.lua process_action_arguments: a NIL default is not filled in)
   DBC.args[BTS.ARG] = { type = 'string', default = stonehearth.ai.NIL }
   BTS.report = every_minute('backpack_to_storage', BTS.describe)
   local function run(self, ai, entity, args)
      local site = type(args) == 'table' and args[BTS.ARG] or nil
      if site and BTS.sites[site] and BTS.on() then
         return BTS.unload(prev_run, self, ai, entity, args, site)
      end
      local before = BTS.count(entity)
      prev_run(self, ai, entity, args)                       -- a caller no pin matched: stock's drop, counted
      if before > 0 then
         local dumped = before - BTS.count(entity)
         if dumped > 0 then
            BTS.counts.stock_site = BTS.counts.stock_site + dumped
            BTS.report()
         end
      end
   end
   local function stop(self, ai, entity, args)
      BTS.release(self, entity, true)
   end
   DBC.run, DBC.stop = run, stop
   BTS.installed = { run = run, stop = stop, prev = prev_run, DBC = DBC }
   return true
end

-- back to what install found (no caller matched); not when someone wrapped it since
function BTS.uninstall()
   local I = BTS.installed
   if I and I.DBC.run == I.run and I.DBC.stop == I.stop then
      I.DBC.run, I.DBC.stop, I.DBC.args[BTS.ARG] = I.prev, nil, nil
      BTS.installed, BTS.report = nil, function() end
   end
end

-- Marks one caller: its DUMP step (drop_backpack_contents_on_ground) gets the site, its DROP step (drop_carrying_now, if
-- any) TSB.STAY when task_start_backpack is on. Pinned by the class's functions { name, first, last } and the whole step
-- list. true + the compound, or false + why ('marked': already, by the other mod; 'ace': ACE's file, PATCH 113's)
function BTS.mark_site(load, file, site, pins, steps)
   if not BTS.installed then
      return false, 'not installed'
   end
   local ok, f = pcall(radiant.mods.load_script, load)
   if not ok or type(f) ~= 'table' then
      return false, 'not found'
   end
   if rawget(f, '_stonehearth_expanded_unload') then
      return false, 'marked'
   end
   local cls, seq = rawget(f, '_base_action'), rawget(f, '_activity_sequence')
   if type(cls) ~= 'table' or type(seq) ~= 'table' then
      return false, 'not a compound action'
   end
   for _, p in ipairs(pins) do
      if not same_span(cls[p[1]], file, p[2], p[3]) then
         local info = type(cls[p[1]]) == 'function' and debug.getinfo(cls[p[1]], 'S')
         if info and type(info.source) == 'string' and not file:find('^stonehearth_ace/') and info.source:find('stonehearth_ace/', 1, true) then
            return false, 'ace'
         end
         return false, p[1] .. ' is not ' .. file .. ':' .. p[2] .. '-' .. p[3]
      end
   end
   local want, dump, drop = {}, nil, nil
   for token in steps:gmatch('%S+') do
      if token == 'DUMP' then
         dump = #want + 1
         want[#want + 1] = BTS.DROP
      elseif token == 'DROP' then
         drop = #want + 1
         want[#want + 1] = TSB.DROP
      elseif token:find('^ace:') then
         want[#want + 1] = 'stonehearth_ace:' .. token:sub(5)
      else
         want[#want + 1] = 'stonehearth:' .. token
      end
   end
   if #seq ~= #want then
      return false, 'its steps changed (' .. #seq .. ' instead of ' .. #want .. ')'
   end
   for i, name in ipairs(want) do
      if type(seq[i]) ~= 'table' or seq[i].name ~= name then
         return false, 'its steps changed (step ' .. i .. ')'
      end
   end
   for _, i in ipairs({ dump, drop or dump }) do
      if type(seq[i].args) == 'table' and next(seq[i].args) ~= nil then
         return false, 'its drop steps have arguments'
      end
   end
   local DCN = drop and TSB.on() and TSB.dcn() or nil
   if DCN then
      TSB.declare(DCN)
      seq[drop] = stonehearth.ai:create_activity(TSB.DROP, { [TSB.ARG] = true, [TSB.STAY] = true })
   end
   seq[dump] = stonehearth.ai:create_activity(BTS.DROP, { [BTS.ARG] = site })
   rawset(f, '_stonehearth_expanded_unload', true)
   return true, f
end

-- Marks a restock errand start (BTS.mark_site with its start_thinking and stop pinned), and makes its start_thinking wait
-- (no output, no errand taken) while BTS.blocked says so. true, or false + why
function BTS.mark_errand(load, file, think_first, think_last, stop_first, stop_last)
   local ok, f = BTS.mark_site(load, file, 'errand', { { 'start_thinking', think_first, think_last }, { 'stop', stop_first, stop_last } },
                               BTS.ERRAND_STEPS)
   if not ok then
      return false, f
   end
   local cls = rawget(f, '_base_action')
   local inner = cls.start_thinking
   cls.start_thinking = function(self, ai, entity, args)
      if BTS.on() then
         local why = BTS.blocked(entity, ai.CURRENT.carrying)
         if why then
            if not self._started then self._errand_id = nil end
            BTS.counts.waits = BTS.counts.waits + 1
            ai:set_debug_progress('waiting: ' .. why .. ' into storage first (backpack_to_storage)')
            return
         end
      end
      return inner(self, ai, entity, args)
   end
   BTS.errand_think = cls.start_thinking   -- (stonehearth_expanded_ace PATCH 115 accepts this wrapper of ACE's start_thinking)
   return true
end

-- the idle drop's run, given an AI whose drop_backpack_contents_on_ground call is marked 'idle'
function BTS.proxy(ai)
   return TSB.proxy(ai, BTS.DROP, { [BTS.ARG] = 'idle' })
end
function BTS.wrap_idle(DCI)
   local inner = DCI.run
   local function run(self, ai, entity, args)
      return inner(self, BTS.proxy(ai), entity, args)
   end
   DCI.run = run
   BTS.idle_runs[run] = true
   BTS.idle_ready = true
end
-- the idle drop's think: no offer for the backpack alone while it holds only leftovers tried within RETRY (stock's
-- answer for an empty backpack), or while the unload action takes it (a full one still: the full-backpack rule); the
-- hands still count, as stock
function BTS.idle_waits(entity)
   if BTS.settled(entity, true) then return true end
   if not BTS.top_for(entity) then return false end
   local bp = entity:get_component('stonehearth:storage')
   return bp ~= nil and bp:get_type() == 'backpack' and not bp:is_full()
end
function BTS.gate_idle(DCI)
   local inner = DCI.start_thinking
   DCI.start_thinking = function(self, ai, entity, args)
      if type(args) == 'table' and not args.hold_position and not ai.CURRENT.carrying and BTS.on() and BTS.idle_waits(entity) then
         return
      end
      return inner(self, ai, entity, args)
   end
   BTS.idle_think = DCI.start_thinking
end
-- ACE's run of the idle drop, or PATCH 110's wrapper of it
function BTS.is_ace(fn)
   local ea = rawget(_G, 'stonehearth_expanded_ace')
   if type(ea) == 'table' and fn ~= nil and rawget(ea, '_idle_grace_ace_run') == fn then return true end
   local info = type(fn) == 'function' and debug.getinfo(fn, 'S')
   return info and type(info.source) == 'string' and info.source:find('stonehearth_ace/', 1, true) ~= nil or false
end

stonehearth_expanded_bugfix._fix_backpack_to_storage = function()
   local other_early = PAIRS.early('backpack_to_storage')
   if other_early then
      return other_early
   end
   if not BTS.on() then
      return 'off (mods.stonehearth_expanded_bugfix.backpack_to_storage = false; default true)'
   end
   local fresh = not BTS.installed
   local ok, why = BTS.install()
   if not ok then
      return why
   end
   local sites, kept, ace = {}, {}, 0
   local function note(name, okm, whym)
      if okm then
         sites[#sites + 1] = name
      elseif whym == 'ace' or whym == 'marked' then
         ace = ace + 1                                       -- ACE's file (marked, or to be, by PATCH 113)
      else
         kept[#kept + 1] = name .. ': ' .. tostring(whym)
      end
   end
   note('the restock errand start', BTS.mark_errand(BTS.ERRAND_FILE, BTS.ERRAND_FILE, 11, 41, 126, 137))
   for _, s in ipairs(BTS.stock) do
      local path = 'stonehearth/ai/actions/' .. s[1]
      note(s[5], BTS.mark_site(path, path, s[2], s[3], s[4]))
   end
   local okd, DCI = pcall(radiant.mods.require, 'stonehearth.ai.actions.drop_carrying_when_idle_action')
   local grace = stonehearth_expanded_bugfix._idle_grace
   if not okd or type(DCI) ~= 'table' then
      kept[#kept + 1] = 'the idle drop: DropCarryingWhenIdle not found'
   elseif BTS.idle_runs[DCI.run] then
      ace = ace + 1                                         -- (PATCH 113 wrapped ACE's run already)
   elseif same_span(DCI.run, IDLE_DROP_FILE, 30, 32) or (grace.wrapped ~= nil and DCI.run == grace.wrapped) then
      BTS.wrap_idle(DCI)
      sites[#sites + 1] = 'the idle drop'
   elseif BTS.is_ace(DCI.run) then
      ace = ace + 1
   else
      kept[#kept + 1] = 'the idle drop: DropCarryingWhenIdle:run is neither the stock one (' .. IDLE_DROP_FILE .. ':30-32) nor idle_drop_grace\'s wrapper of it'
   end
   if #sites == 0 and ace == 0 then
      if fresh then BTS.uninstall() end
      return 'no caller matched (' .. table.concat(kept, '; ') .. ')'
   end
   local gate = 'the idle drop waits for new items'
   if okd and type(DCI) == 'table' and DCI.start_thinking ~= BTS.idle_think then
      local combat_think = rawget(stonehearth_expanded_bugfix, '_combat_keep_backpack_think')
      if same_span(DCI.start_thinking, IDLE_DROP_FILE, 17, 28) or (combat_think ~= nil and DCI.start_thinking == combat_think) then
         BTS.gate_idle(DCI)
      else
         gate = 'the idle drop plans leftovers again at every idle (DropCarryingWhenIdle:start_thinking is neither the stock one (' .. IDLE_DROP_FILE .. ':17-28) nor combat_keep_backpack\'s wrapper of it)'
      end
   end
   local top_why = BTS.install_top()
   local top = top_why == nil
         and string.format('the unload action takes the backpack between tasks (its path planned before it runs; priority %g, sunk-cost boost %g)', BTS.TOP_PRIORITY, BTS.TOP_SUNK)
         or ('no unload action (' .. tostring(top_why) .. '): the idle drop walks')
   log(string.format('backpack_to_storage: on (%s: the hands and backpack go into storage first, what no storage takes stays in the backpack%s; %s; %s%s)',
         #sites > 0 and table.concat(sites, ', ') or 'no stock caller',
         ace > 0 and string.format('; %d are ACE\'s (stonehearth_expanded_ace PATCH 113)', ace) or '', gate, top,
         #kept > 0 and ('; stock drop kept for ' .. table.concat(kept, '; ')) or ''))
end
end

-- GUARD unreachable_storage_warning (a WARNING only: no decision changes; Beta 4: opt-in in Settings, strict-aware) -----
-- Why: stock restocking asks are_connected(item, storage_or_executor) (restock_director.lua:838, the engine's
-- _radiant.sim.topology.are_connected; ACE does the same in _are_reachable), so a storage beside which no cell can be
-- stood on, e.g. a barrel walled in under a low roof slope, quietly never gets anything. The user's rules for it
-- (2026-11-26; our notes C13): only a warning, no gameplay change, shown in that storage's window
-- and nowhere else (nothing in notifications or bulletins, no sound, no marker in the world). The engine
-- answers that (0xE9F6D0 -> topology_b037f0) from both entities' adjacent regions (MovementHelpers 0xB2B420: the
-- destination's adjacent region in world space, else the collision shape's adjacent region, else the cells next to the
-- location) with the region / region test 0xB03030, always NON-strict: a cell without a nav subspace never connects, two
-- coloured subspaces connect when their colours are equal, and a subspace whose colouring is queued counts as connected.
-- Beta 3 asked that entity form and took one "connected" as reachable; in a town that recolours often the verdict never
-- came (runs\_storage_check\20261127_055937: a crate walled in by 24 blocks), so it shipped off. Now each check asks the
-- engine's point / region forms (0xEA0020 non-strict and 0xEA0260 strict -> 0xB02F40 -> 0xB02310) and its region /
-- region form (0xEA00E0 -> 0xB03030) about the storage's adjacent region R, read the way MovementHelpers reads it
-- (destination:get_adjacent() in world space; else the collision shape's adjacency; else the four cells around it):
--   - are_connected(R, R) false: no cell next to it has a nav subspace, nobody can stand next to it. This needs no
--     citizen and no colour, so a recolouring town cannot hide it;
--   - else per citizen in the world that stands in a subspace (are_connected(p, {p}); one on a ladder or in a bed would
--     answer "no" to everything and is not asked): are_strictly_connected(p, R) = REACHABLE (both coloured, same colour);
--     are_connected(p, R) false = a definite NO; anything else (a colouring is queued) = NO ANSWER;
--   - one REACHABLE: no warning (the field removed). At least one citizen asked, every one a definite NO: one
--     "unreachable" check. Anything else: no verdict - the warning stays as it is and the count starts again.
--   - every CHECK_MS real time (not while paused), a few public storages per step (inventory:get_all_public_storage(),
--     placed in the world; stockpiles are not in that list), at most CALLS_PER_STEP engine calls per step (PER_CITIZEN
--     for one citizen): first the citizen that last answered REACHABLE, then the town's other citizens until one does;
--   - 1.1 (Beta 4 leftover; a round took ~1.5 min in a 74-storage town): a storage just placed (the inventory's
--     'stonehearth:inventory:storage_added', stock inventory.lua:423, ACE keeps it) is checked ahead of the round,
--     NEW_DELAY_STEPS steps after it was placed (its nav cells are made first), and storages that carry the warning are
--     re-checked every WARNED_EVERY steps (the warning goes soon after the player opens a way to it). This lane spends
--     at most URGENT_CALLS of a step's calls; a storage gets at most one verdict per step in either lane, so CONFIRM
--     checks stay CHECK_MS apart. Something built next to a reachable storage is still found by the round;
--   - a storage hanging from a wall (radiant.terrain.is_supported false) counts as reachable (ACE's own rule);
--   - "unreachable" CONFIRM checks in a row: the storage component's saved field shexp_unreachable = true. The storage
--     window (App.StonehearthStockpileView, stock and ACE's) shows "Nobody can reach this storage" through our T() while
--     it is set (baked stonehearth/ui/stonehearth_expanded/storage_unreachable.js);
--   - reachable again, picked up, destroyed or out of the inventory: the field is removed.
-- The field is saved with the storage, so a load shows it at once; the next checks keep or clear it.
-- The switch (user 2026-11-28, Beta 4: an optional gameplay setting, Settings > Gameplay > "Stonehearth Expanded",
-- mods\stonehearth_expanded_settings): mods.stonehearth_expanded_bugfix.unreachable_storage_warning = true / false, read
-- at EVERY step, so it applies at once: off -> within one step (also while paused) every storage's field is removed and
-- no engine call is made while it stays off (a save loaded with it off is cleaned at the first step after the first game
-- loop); on again -> the checks resume. Unset: the package default from stonehearth/stonehearth_expanded/defaults.json
-- (mods\stonehearth_expanded_bugfix\defaults.json), the ONE place the Settings page reads it from too: OFF (user 2026-11-28:
-- the warning is opt-in).
local USW = { CHECK_MS = 2000, CALLS_PER_STEP = 16, PER_CITIZEN = 3, CONFIRM = 2, FIELD = 'shexp_unreachable',
              NEW_DELAY_STEPS = 2, WARNED_EVERY = 5, URGENT_CALLS = 8,
              DEFAULTS = 'stonehearth/stonehearth_expanded/defaults.json' }
stonehearth_expanded_bugfix._usw = USW   -- (offline test)

-- the package default (defaults.json; OFF from Beta 4, user 2026-11-28: opt-in); the file missing or broken: off, logged
local function usw_default()
   local load = radiant.resources and radiant.resources.load_json
   local ok, d = false, nil
   if type(load) == 'function' then ok, d = pcall(load, USW.DEFAULTS, true, false) end
   if ok and type(d) == 'table' and type(d.unreachable_storage_warning) == 'boolean' then
      return d.unreachable_storage_warning, 'defaults.json'
   end
   return false, 'defaults.json not readable: off'
end

local function usw_valid(e)   -- an entity that is still there (userdata in the game; any object with is_valid in tests)
   if e == nil then
      return false
   end
   local ok, v = pcall(function() return e:is_valid() end)
   return ok and v == true
end

-- sets / removes the window's field; true when it changed
local function usw_mark(e, on)
   local sc = e:get_component('stonehearth:storage')
   local sv = sc and sc._sv
   if type(sv) ~= 'table' then
      return false
   end
   local want = on and true or nil
   if sv[USW.FIELD] == want then
      return false
   end
   sv[USW.FIELD] = want
   sc.__saved_variables:mark_changed()
   return true
end

-- every player's placed public storages
local function usw_each_storage(fn)
   for player_id in pairs(stonehearth.population:get_non_npc_populations()) do
      local inv = stonehearth.inventory:get_inventory(player_id)
      for id, e in pairs(inv and inv:get_all_public_storage() or {}) do
         if usw_valid(e) then
            fn(player_id, id, e)
         end
      end
   end
end

local function fix_unreachable_storage_warning()
   local got, topo = pcall(function() return _radiant.sim.topology end)
   local are_connected = got and topo and topo.are_connected
   local are_strictly_connected = got and topo and topo.are_strictly_connected
   if type(are_connected) ~= 'function' or type(are_strictly_connected) ~= 'function' then
      return '_radiant.sim.topology.are_connected / are_strictly_connected not found'
   end
   local got_csg, csg = pcall(function() return _radiant.csg end)
   csg = got_csg and csg or nil
   local Point3, Cube3, Region3 = csg and csg.Point3, csg and csg.Cube3, csg and csg.Region3
   if not (Point3 and Cube3 and Region3) then
      return 'the game has no _radiant.csg Point3 / Cube3 / Region3'
   end
   local ALL = csg.AdjacencyFlags and csg.AdjacencyFlags.ALL
   for _, need in ipairs({ { stonehearth.population, 'get_non_npc_populations' }, { stonehearth.inventory, 'get_inventory' },
                           { radiant, 'set_realtime_interval' }, { radiant.entities, 'local_to_world' } }) do
      if type(need[1]) ~= 'table' or type(need[1][need[2]]) ~= 'function' then
         return 'the game has no ' .. tostring(need[2])
      end
   end
   local DEFAULT, default_from = usw_default()
   local function switched_on() return config('unreachable_storage_warning', DEFAULT) and true or false end
   local is_supported = radiant.terrain and radiant.terrain.is_supported
   local get_loc = radiant.entities.get_world_grid_location
   local ONE = Point3(1, 1, 1)
   local AROUND = { Point3(1, 0, 0), Point3(-1, 0, 0), Point3(0, 0, 1), Point3(0, 0, -1) }
   local st = { storages = {}, players = {}, queue = {}, qi = 1, calls = 0, steps = 0, warned = 0, cleared = 0, errors = 0,
                yes = 0, no = 0, unknown = 0, skipped = 0, blocked = 0, on = nil, off_clean = false, looped = false,
                urgent = {}, urgent_ids = {}, listening = {}, placed = 0, urgent_checks = 0 }
   USW.state = st
   -- the storages are loaded by the first game loop: an "off" clean-up before it would find nothing
   radiant.on_game_loop_once('stonehearth_expanded_bugfix unreachable_storage_warning loop', function() st.looped = true end)

   local function err_once(where, e)
      st.errors = st.errors + 1
      if st.errors <= 3 then
         log(string.format('unreachable_storage_warning: %s failed: %s', where, tostring(e)))
      end
   end
   local note = every_minute('unreachable_storage_warning', function()
         local now = 0
         for _, s in pairs(st.storages) do
            if s.warned then now = now + 1 end
         end
         return string.format('%d storage(s) nobody can reach now; %d warned, %d cleared so far (%d engine calls; answers: %d reachable, %d no, %d no answer, %d not standing in a subspace; %d checks with no standable cell next to it; %d storages placed, %d checks ahead of the round)',
               now, st.warned, st.cleared, st.calls, st.yes, st.no, st.unknown, st.skipped, st.blocked, st.placed, st.urgent_checks)
      end)

   local function clear(s, gone)
      local ok, changed = pcall(usw_mark, s.entity, false)
      if ok and changed then
         st.cleared = st.cleared + 1
         note()
      end
      s.warned, s.bad = false, 0
      if gone then
         st.storages[s.id] = nil
      end
   end
   local function warn(s)
      s.warned = true
      local ok, changed = pcall(usw_mark, s.entity, true)
      if not ok then
         err_once('the window field', changed)
      elseif changed then
         st.warned = st.warned + 1
         note()
      end
   end
   local function unreachable(s)   -- one "unreachable" check; the warning after CONFIRM in a row
      s.bad = s.bad + 1
      if s.bad >= USW.CONFIRM and not s.warned then
         warn(s)
      end
   end

   -- the storage's adjacent region in world space, read the way MovementHelpers (0xB2B420) reads it
   local function adjacent_region(e, loc)
      local dst = e:get_component('destination')
      local adj = dst and dst:get_adjacent()
      local r = adj and adj:get()
      if r and r:get_area() > 0 then
         return radiant.entities.local_to_world(r, e)
      end
      local rcs = e:get_component('region_collision_shape')
      local cr = rcs and rcs:get_region()
      cr = cr and cr:get()
      if ALL and cr and cr:get_area() > 0 then
         local w = radiant.entities.local_to_world(cr, e):get_adjacent(ALL)
         if w and w:get_area() > 0 then
            return w
         end
      end
      local w = Region3()
      for _, d in ipairs(AROUND) do
         local p = loc + d
         w:add_cube(Cube3(p, p + ONE))
      end
      return w
   end

   -- one citizen standing at p: 'yes' / 'no' / 'unknown', or 'skip' (not standing in a subspace: not asked)
   local function ask(p, R)
      st.calls = st.calls + 1
      if not are_connected(p, Region3(Cube3(p, p + ONE)), 0) then
         st.skipped = st.skipped + 1
         return 'skip'
      end
      st.calls = st.calls + 1
      if are_strictly_connected(p, R, 0) then
         st.yes = st.yes + 1
         return 'yes'
      end
      st.calls = st.calls + 1
      if not are_connected(p, R, 0) then
         st.no = st.no + 1
         return 'no'
      end
      st.unknown = st.unknown + 1
      return 'unknown'
   end

   -- the state of one storage (made on first sight; a field from the save is shown until a check says otherwise: no
   -- flicker after a load)
   local function track(id, e, player_id)
      local s = st.storages[id]
      if not s then
         local sc = e:get_component('stonehearth:storage')
         local saved = sc and type(sc._sv) == 'table' and sc._sv[USW.FIELD] == true
         s = { id = id, entity = e, player_id = player_id, bad = saved and USW.CONFIRM or 0, warned = saved }
         st.storages[id] = s
      end
      s.entity, s.player_id = e, player_id
      return s
   end

   -- ahead of the round: a storage just placed (after NEW_DELAY_STEPS) or one that carries the warning
   local function want_soon(id, e, player_id, delay)
      if st.urgent_ids[id] then
         return
      end
      st.urgent_ids[id] = true
      st.urgent[#st.urgent + 1] = { id = id, entity = e, player_id = player_id, due = st.steps + delay }
   end
   -- one listener per player's inventory (made with that player's first round); cheap: no engine call in it
   local function listen_inventory(player_id, inv)
      if st.listening[player_id] or not inv or type(radiant.events) ~= 'table' or type(radiant.events.listen) ~= 'function' then
         return
      end
      local ok, l = pcall(radiant.events.listen, inv, 'stonehearth:inventory:storage_added', function(e)
            local ent = type(e) == 'table' and e.storage or nil
            if st.on and usw_valid(ent) then
               st.placed = st.placed + 1
               want_soon(ent:get_id(), ent, player_id, USW.NEW_DELAY_STEPS)
            end
         end)
      if ok and l then
         st.listening[player_id] = l
      else
         st.listening[player_id] = false   -- (no event: the round finds it)
      end
   end

   -- the next round: every player's placed public storages, in id order (a fixed order: tests, and no player starves)
   local function new_round()
      local pops = stonehearth.population:get_non_npc_populations()
      local seen, queue = {}, {}
      local pids = {}
      for player_id in pairs(pops) do pids[#pids + 1] = player_id end
      table.sort(pids)
      for _, player_id in ipairs(pids) do
         local p = st.players[player_id] or {}
         st.players[player_id] = p
         p.pop = pops[player_id]
         local inv = stonehearth.inventory:get_inventory(player_id)
         listen_inventory(player_id, inv)
         local list = inv and inv:get_all_public_storage() or {}
         local ids = {}
         for id, e in pairs(list) do
            if usw_valid(e) and e:get_component('stonehearth:stockpile') then
               -- a stockpile zone: its items lie on the ground and are reached one by one (not this question)
            elseif usw_valid(e) and get_loc(e) then
               ids[#ids + 1] = id
            elseif usw_valid(e) then
               pcall(usw_mark, e, false)   -- picked up (iconic, carried): no warning
            end
         end
         table.sort(ids)
         for _, id in ipairs(ids) do
            seen[id] = true
            queue[#queue + 1] = track(id, list[id], player_id)
         end
      end
      for id, s in pairs(st.storages) do   -- destroyed or out of the inventory: no warning
         if not seen[id] then
            if usw_valid(s.entity) then
               clear(s, true)
            else
               st.storages[id] = nil
            end
         end
      end
      st.queue, st.qi = queue, 1
   end

   -- one storage: true = done with it this round, false = the call budget ran out (go on with it next step)
   local function check(s, budget)
      local e = s.entity
      if not usw_valid(e) then
         st.storages[s.id] = nil
         return true, budget
      end
      if not s.scan and s.step == st.steps then   -- one verdict per step (the round and the lane ahead of it)
         return true, budget
      end
      local loc = get_loc(e)
      if not loc then
         clear(s, true)
         return true, budget
      end
      if is_supported and not is_supported(loc) then   -- hanging from a wall: ACE treats it as reachable
         s.scan, s.R, s.bad = nil, nil, 0
         if s.warned then clear(s) end
         return true, budget
      end
      if not s.scan then
         if budget < 1 then
            return false, budget
         end
         s.step = st.steps
         local R = adjacent_region(e, loc)
         if not R or R:get_area() <= 0 then   -- nothing to ask about: no verdict
            s.bad = 0
            return true, budget
         end
         budget = budget - 1
         st.calls = st.calls + 1
         if not are_connected(R, R, 0) then   -- no cell next to it has a nav subspace: nobody can stand next to it
            st.blocked = st.blocked + 1
            unreachable(s)
            return true, budget
         end
         -- the citizens in the world, the one that answered REACHABLE last time first; asked across steps if needed
         local list = {}
         local last = s.last_ok
         if last and usw_valid(last) and get_loc(last) then
            list[1] = last
         end
         local p = st.players[s.player_id]
         local cits = p and p.pop and p.pop:get_citizens()
         if cits then
            for _, c in cits:each() do
               if usw_valid(c) and c ~= last and get_loc(c) then
                  list[#list + 1] = c
               end
            end
         end
         s.scan, s.si, s.R, s.no, s.unknown = list, 1, R, 0, 0
      end
      while s.si <= #s.scan do
         if budget < USW.PER_CITIZEN then
            return false, budget
         end
         local c = s.scan[s.si]
         s.si = s.si + 1
         local p = usw_valid(c) and get_loc(c)
         if p then
            local before = st.calls
            local answer = ask(p, s.R)
            budget = budget - (st.calls - before)
            if answer == 'yes' then
               s.scan, s.R, s.last_ok, s.bad, s.step = nil, nil, c, 0, st.steps
               if s.warned then clear(s) end
               return true, budget
            elseif answer == 'no' then
               s.no = s.no + 1
            elseif answer == 'unknown' then
               s.unknown = s.unknown + 1
            end
         end
      end
      local no, unknown = s.no, s.unknown
      s.scan, s.R, s.step = nil, nil, st.steps
      if no > 0 and unknown == 0 then
         unreachable(s)
      else
         s.bad = 0   -- no verdict (nobody asked, or a colouring queued): the warning stays as it is, the count restarts
      end
      return true, budget
   end

   -- switched off: every storage's field removed (once; again after a switch on / off), no engine call
   local function off_step()
      if st.on ~= false then
         st.on, st.off_clean = false, false
         st.storages, st.queue, st.qi = {}, {}, 1
         st.urgent, st.urgent_ids = {}, {}
         log('unreachable_storage_warning: switched off (no checks; the warning is removed from every storage)')
      end
      if not st.off_clean and st.looped then
         local removed = 0
         pcall(usw_each_storage, function(_, _, e)
               if usw_mark(e, false) then removed = removed + 1 end
            end)
         st.off_clean = true
         if removed > 0 then
            log(string.format('unreachable_storage_warning: off; the warning removed from %d storage(s)', removed))
         end
      end
   end

   -- an entry of the lane that the round would not check: gone, a stockpile zone, not in the world, or not (or no longer)
   -- one of its player's public storages (the event also comes for private ones)
   local function not_for_lane(u)
      local e = u.entity
      if not usw_valid(e) or e:get_component('stonehearth:stockpile') or not get_loc(e) then
         return true
      end
      local inv = stonehearth.inventory:get_inventory(u.player_id)
      local list = inv and inv:get_all_public_storage()
      return not (list and list[u.id] == e)
   end
   -- the lane ahead of the round (see the header): due entries in order, at most URGENT_CALLS of the step's calls
   local function urgent_step(budget)
      if st.steps % USW.WARNED_EVERY == 0 then
         for id, s in pairs(st.storages) do
            if s.warned then
               want_soon(id, s.entity, s.player_id, 0)
            end
         end
      end
      if #st.urgent == 0 then
         return budget
      end
      local lane = budget < USW.URGENT_CALLS and budget or USW.URGENT_CALLS
      local spent = 0
      local keep = {}
      for _, u in ipairs(st.urgent) do
         local done = false
         if u.due <= st.steps and lane > 0 then
            if not_for_lane(u) then
               done = true   -- (the round deals with it, or forgets it)
            else
               local s = track(u.id, u.entity, u.player_id)
               local ok, fin, left = pcall(check, s, lane)
               if not ok then
                  err_once('a check', fin)
                  s.scan, s.R = nil, nil
                  done = true
               else
                  spent, lane = spent + (lane - left), left
                  if fin then
                     st.urgent_checks = st.urgent_checks + 1
                     -- one "unreachable" check of a storage without the warning: the confirming one next step, here too
                     if s.bad > 0 and not s.warned then
                        u.due = st.steps + 1
                     else
                        done = true
                     end
                  end
               end
            end
         end
         if done then
            st.urgent_ids[u.id] = nil
         else
            keep[#keep + 1] = u
         end
      end
      st.urgent = keep
      return budget - spent
   end

   local function step()
      st.steps = st.steps + 1
      if not switched_on() then   -- (before the pause test: turning it off clears the windows while paused too)
         off_step()
         return
      end
      if st.on == false then
         log('unreachable_storage_warning: switched on again (the checks resume)')
      end
      st.on = true
      local gs = rawget(stonehearth, 'game_speed')
      if type(gs) == 'table' and type(gs.get_game_speed) == 'function' and gs:get_game_speed() == 0 then
         return   -- paused: nothing changes
      end
      if st.qi > #st.queue then   -- a new round starts with a step (at most one round per step)
         new_round()
      end
      local budget = urgent_step(USW.CALLS_PER_STEP)
      while budget > 0 and st.qi <= #st.queue do
         local s = st.queue[st.qi]
         local ok, done, left = pcall(check, s, budget)
         if not ok then
            err_once('a check', done)
            s.scan, s.R = nil, nil
            st.qi = st.qi + 1
            break
         end
         budget = left
         if not done then
            break
         end
         st.qi = st.qi + 1
      end
   end
   USW.step = step   -- (offline test)
   st.timer = radiant.set_realtime_interval('stonehearth_expanded_bugfix unreachable_storage_warning', USW.CHECK_MS, function()
         local ok, e = pcall(step)
         if not ok then err_once('a step', e) end
      end)
   log(string.format('unreachable_storage_warning: %s (opt-in, Settings > Gameplay; setting %s, default %s from %s; applies at once, installed for that; every %d ms, at most %d engine calls per step; strict topology: reachable = strictly connected, unreachable = no standable cell next to it or every citizen a definite no, %d checks in a row; a storage just placed is checked ahead of the round, warned ones every %d steps; the storage window says when nobody can reach it)',
         switched_on() and 'on' or 'off', tostring(config('unreachable_storage_warning', nil)), tostring(DEFAULT), default_from,
         USW.CHECK_MS, USW.CALLS_PER_STEP, USW.CONFIRM, USW.WARNED_EVERY))
end

-- PROBE combat_order_probe (diagnostic, logging only; OFF by default, opt-in: mods.stonehearth_expanded_bugfix.combat_order_probe
-- = true; 1.1 item 18, "fighters ignore move orders in late-game towns") -----------------------------------------------
-- Counters before any change. No decision changes: every wrapper calls the stock function with the same arguments and
-- returns its results unchanged (callbacks it hands on call the original callback with the same arguments); the counting
-- runs in pcall (a probe error is logged, at most 5 times, and changes nothing). Stock and ACE games alike: ACE replaces
-- none of these files (manifest) and monkey-patches none of these functions (its _issue_individual_party_command is
-- counted by stonehearth_expanded_ace PATCH 111).
--  combat_order_probe: stock combat_server_commands_service.lua _issue_command_to_unit (171-210), where every order
--    (move, attack-move, hold, attack, rescue; individual or a party member's) becomes the unit's once-task. Counted: a
--    task made; an order that made none because the unit already has a task record (178-182: a party order under an
--    individual one is stock's rule; any other case is a silent drop, logged with the stored and the new order type);
--    no task group for it (188-191: "pending commands after a hearthling is demoted or switches active jobs"); no
--    data / entity / target. Seen by reading _tasks_by_entity before and after the stock call.
--  combat_order_probe_path: the order path's A*: stock FindPathToEntity (find_path_to_entity.lua: start_thinking 24-57 and
--    stop_thinking 185-196, or path_backoff_per_target's wrappers of them; _start_pathfinder 59-114) and
--    PathFinderComponent:find_path_to_entity (pathfinder_component.lua:127-141), for a search whose destination is the spot
--    of the unit's current order task (its _tasks_by_entity target, a Point3; the proxy's debug_text 'combat command'
--    is not used: create_entity reuses cached proxies whose text is that of their first use). Per search: real
--    seconds from start_thinking to solved (back-off wait included), restarts (the unit moved more than 2 cells while
--    it searched, more above 1x with buildfix path_restart_scaled: each restart throws the search away), exhausted
--    (ai:reject), destination gone, stopped before a result (searching / still in the back-off wait).
--  combat_order_probe_reach: stock WaitUntilReachable (wait_until_reachable.lua: start_thinking 12-28, stop_thinking 38-43,
--    the step before that A* in run_to_entity): an order spot the topology does not connect to the unit waits for
--    the topology; counted: connected at once, waiting, and a wait that ended still unconnected.
-- Order events (a silent drop, no task group, each order path's result, an unconnected order spot) are logged as they
-- happen (the first 30 of each kind, then every 25th); a summary every 5 min.
(function()   -- (a function of its own: the main chunk has no room left for more active locals, at most 200)
local PFC_PROBE_FILE = 'stonehearth/components/pathfinder/pathfinder_component.lua'
local WUR_PROBE_FILE = 'stonehearth/ai/actions/wait_until_reachable.lua'
local OP_REPORT_S = 300
local OP_EVENT_LOGS, OP_EVENT_EVERY = 30, 25
local OP_BUCKETS = { 0.5, 2, 10, 30 }                     -- real seconds
local OP = { errors = 0, events = {}, last = nil, timer = nil }
stonehearth_expanded_bugfix._combat_order_probe = OP                                -- (offline test)

local function op_off()
   if rawget(_G, PAIRS.OTHER_MOD) ~= nil then
      return 'another mod is installed'
   end
   if config('combat_order_probe', false) ~= true then
      return 'off (diagnostic, opt-in: mods.stonehearth_expanded_bugfix.combat_order_probe = true; default false)'
   end
   return nil
end
local function op_error(err)
   OP.errors = OP.errors + 1
   if OP.errors <= 5 then log('combat_order_probe: probe error (the game is unaffected): ' .. tostring(err)) end
end
local function op_event(kind, msg)                       -- the first OP_EVENT_LOGS of a kind, then every OP_EVENT_EVERY-th
   local n = (OP.events[kind] or 0) + 1
   OP.events[kind] = n
   if n <= OP_EVENT_LOGS or n % OP_EVENT_EVERY == 0 then
      log(string.format('combat_order_probe: %s (%s #%d)', msg, kind, n))
   end
end
local function op_side(data)
   return data and data.party and 'party' or 'individual'
end
-- the command type of the entity's current order task when its target is the spot `dest` stands on, else nil
local function op_order(entity, dest)
   if entity == nil or dest == nil or not dest:is_valid() then
      return nil
   end
   local svc = rawget(stonehearth, 'combat_server_commands')
   local tasks = svc and svc._tasks_by_entity
   local rec = tasks and tasks[entity:get_id()]
   local data = rec and rec.data
   local target = data and data.target
   if target == nil or not radiant.util.is_a(target, OP.Point3) then
      return nil
   end
   local loc = radiant.entities.get_world_grid_location(dest)
   if loc == nil or loc.x ~= target.x or loc.y ~= target.y or loc.z ~= target.z then
      return nil
   end
   return tostring(data.command_type) .. ' (' .. op_side(data) .. ')'
end
local function new_commands() return { created = 0, under_individual = 0, dropped = 0, no_group = 0, no_data = 0, pairs = {} } end
local function new_paths()
   return { searches = 0, solved = 0, exhausted = 0, gone = 0, stopped = 0, stopped_waiting = 0, restarts = 0, max_restarts = 0,
            d = { 0, 0, 0, 0, 0 }, max_s = 0 }
end
local function new_reach() return { at_once = 0, waiting = 0, connected_later = 0, stopped_unconnected = 0 } end
local function op_report()
   local now = radiant.get_realtime()
   local secs = now - (OP.last or now)
   local c = OP.commands
   if c then
      local w = c.win
      local list = {}
      for k, v in pairs(w.pairs) do list[#list + 1] = k .. ' x' .. v end
      table.sort(list)
      log(string.format('combat_order_probe: orders, last %.0f s: task made %d; no task: party order under an individual one %d '
            .. '(stock rule), dropped (a task record already there) %d%s, no task group %d, no data %d; since on: made %d, dropped %d, no task group %d',
            secs, w.created, w.under_individual, w.dropped, #list > 0 and (' [' .. table.concat(list, '; ') .. ']') or '', w.no_group,
            w.no_data, c.tot.created, c.tot.dropped, c.tot.no_group))
      c.win = new_commands()
   end
   local p = OP.path
   if p then
      local w = p.win
      log(string.format('combat_order_probe: order paths, last %.0f s: %d searches; solved %d (from start_thinking: <0.5 s %d, <2 s %d, '
            .. '<10 s %d, <30 s %d, more %d; longest %.1f s), exhausted %d, destination gone %d, stopped while searching %d, '
            .. 'stopped in the back-off wait %d; restarts %d (most in one search %d); since on: %d searches, %d solved, %d exhausted',
            secs, w.searches, w.solved, w.d[1], w.d[2], w.d[3], w.d[4], w.d[5], w.max_s, w.exhausted, w.gone, w.stopped,
            w.stopped_waiting, w.restarts, w.max_restarts, p.tot.searches, p.tot.solved, p.tot.exhausted))
      p.win = new_paths()
   end
   local r = OP.reach
   if r then
      local w = r.win
      log(string.format('combat_order_probe: order spots, last %.0f s: connected at once %d, not connected (waits for the topology) %d, '
            .. 'connected later %d, wait ended still unconnected %d', secs, w.at_once, w.waiting, w.connected_later, w.stopped_unconnected))
      r.win = new_reach()
   end
   OP.last = now
end
OP.report = op_report
local function op_start_reports()
   OP.Point3 = _radiant.csg.Point3
   if OP.timer then return end
   OP.last = radiant.get_realtime()
   OP.timer = radiant.set_realtime_interval('stonehearth_expanded_bugfix combat_order_probe', 30000, function()
         if radiant.get_realtime() - OP.last >= OP_REPORT_S then
            local ok, err = pcall(op_report)
            if not ok then op_error(err) end
         end
      end)
end

stonehearth_expanded_bugfix._fix_combat_order_probe = function()
   local off = op_off()
   if off then
      return off
   end
   local ok, CSC = pcall(radiant.mods.require, 'stonehearth.services.server.combat_server_commands.combat_server_commands_service')
   if not ok or type(CSC) ~= 'table' then
      return 'CombatServerCommandsService not found'
   end
   if not same_span(CSC._issue_command_to_unit, COMBAT_ORDERS_FILE, 171, 210) then
      return 'CombatServerCommandsService:_issue_command_to_unit is not the stock one (' .. COMBAT_ORDERS_FILE .. ':171-210)'
   end
   local C = { win = new_commands(), tot = { created = 0, dropped = 0, no_group = 0 } }
   OP.commands = C
   local stock_issue = CSC._issue_command_to_unit
   local function before(self, data)
      if not (data and data.entity and data.target) then
         return { no_data = true }
      end
      local id = data.entity:get_id()
      return { id = id, existing = self._tasks_by_entity and self._tasks_by_entity[id] }
   end
   local function after(self, data, pre)
      local w = C.win
      if pre.no_data then
         w.no_data = w.no_data + 1
         return
      end
      local now = self._tasks_by_entity and self._tasks_by_entity[pre.id]
      local new_type = tostring(data.command_type) .. ' (' .. op_side(data) .. ')'
      if pre.existing then
         local old = pre.existing.data
         if old and not old.party and data.party then                   -- stock :180-181
            w.under_individual = w.under_individual + 1
            return
         end
         local key = tostring(old and old.command_type) .. ' (' .. op_side(old) .. ') -> ' .. new_type
         w.dropped, C.tot.dropped = w.dropped + 1, C.tot.dropped + 1
         w.pairs[key] = (w.pairs[key] or 0) + 1
         op_event('dropped', string.format('an order made no task: %s already has a task record (%s), the new order (%s) was dropped',
               tostring(data.entity), tostring(old and old.command_type) .. ' (' .. op_side(old) .. ')', new_type))
      elseif now ~= nil then
         w.created, C.tot.created = w.created + 1, C.tot.created + 1
      else
         w.no_group, C.tot.no_group = w.no_group + 1, C.tot.no_group + 1
         op_event('no_task_group', string.format('an order made no task: %s has no task group for it (%s)', tostring(data.entity), new_type))
      end
   end
   local function issue_done(self, data, pre, ...)
      if pre then
         local ok2, err = pcall(after, self, data, pre)
         if not ok2 then op_error(err) end
      end
      return ...
   end
   CSC._issue_command_to_unit = function(self, data, ...)
      local okb, pre = pcall(before, self, data)
      if not okb then
         op_error(pre)
         pre = nil
      end
      return issue_done(self, data, pre, stock_issue(self, data, ...))
   end
   op_start_reports()
   log('combat_order_probe: on (diagnostic: combat orders that made no task; a report every 5 min)')
end

stonehearth_expanded_bugfix._fix_combat_order_probe_path = function()
   local off = op_off()
   if off then
      return off
   end
   local ok, FPE = pcall(radiant.mods.load_script, FPE_BACKOFF_FILE)
   if ok and type(FPE) == 'table' and type(FPE._base_action) == 'table' then
      FPE = FPE._base_action
   end
   if not ok or type(FPE) ~= 'table' then
      return 'FindPathToEntity not found'
   end
   local backoff = stonehearth_expanded_bugfix._path_backoff_fns or {}
   local function stock_or_backoff(name, first, last)
      local fn = FPE[name]
      return same_span(fn, FPE_BACKOFF_FILE, first, last) or (fn ~= nil and fn == backoff[name])
   end
   if not stock_or_backoff('start_thinking', 24, 57) or not stock_or_backoff('stop_thinking', 185, 196)
         or not same_span(FPE._start_pathfinder, FPE_BACKOFF_FILE, 59, 114) then
      return 'FindPathToEntity is not the stock one (' .. FPE_BACKOFF_FILE .. ':24-57, 59-114, 185-196; or path_backoff_per_target\'s start / stop)'
   end
   local okp, PFC = pcall(radiant.mods.require, 'stonehearth.components.pathfinder.pathfinder_component')
   if not okp or type(PFC) ~= 'table' or not same_span(PFC.find_path_to_entity, PFC_PROBE_FILE, 127, 141) then
      return 'PathFinderComponent:find_path_to_entity is not the stock one (' .. PFC_PROBE_FILE .. ':127-141)'
   end
   local P = { win = new_paths(), tot = { searches = 0, solved = 0, exhausted = 0 } }
   OP.path = P
   local state = setmetatable({}, { __mode = 'k' })     -- FindPathToEntity instance -> its order search (this think)
   local current = nil                                   -- the order search whose _start_pathfinder is running
   local stock_start, stock_stop, stock_sp, stock_find = FPE.start_thinking, FPE.stop_thinking, FPE._start_pathfinder, PFC.find_path_to_entity
   local LABEL = { solved = 'solved', exhausted = 'exhausted (rejected)', gone = 'destination gone',
                   stopped = 'stopped while searching', stopped_waiting = 'stopped in the back-off wait' }
   local function finish(st, outcome)
      if st.done then
         return
      end
      st.done = true
      local w = P.win
      w[outcome] = w[outcome] + 1
      w.restarts = w.restarts + st.restarts
      if st.restarts > w.max_restarts then w.max_restarts = st.restarts end
      local dt = radiant.get_realtime() - st.t0
      if outcome == 'solved' then
         P.tot.solved = P.tot.solved + 1
         local i = 1
         while OP_BUCKETS[i] and dt >= OP_BUCKETS[i] do i = i + 1 end
         w.d[i] = w.d[i] + 1
         if dt > w.max_s then w.max_s = dt end
      elseif outcome == 'exhausted' then
         P.tot.exhausted = P.tot.exhausted + 1
      end
      op_event('path', string.format('%s %s order path: %s after %.2f s, %d restarts', tostring(st.unit), st.kind, LABEL[outcome], dt, st.restarts))
   end
   local function begin(self, entity, args)
      local old = state[self]
      if old and not old.done then finish(old, old.starts == 0 and 'stopped_waiting' or 'stopped') end
      local kind = op_order(entity, args and args.destination)
      if kind then
         state[self] = { t0 = radiant.get_realtime(), kind = kind, unit = entity, starts = 0, restarts = 0, pf = 0, in_start = false, done = false }
         P.win.searches, P.tot.searches = P.win.searches + 1, P.tot.searches + 1
      else
         state[self] = nil
      end
   end
   FPE.start_thinking = function(self, ai, entity, args, ...)
      local okb, err = pcall(begin, self, entity, args)
      if not okb then op_error(err) end
      return stock_start(self, ai, entity, args, ...)
   end
   local function sp_after(st, pf_before)
      if current == st then current = nil end
      st.in_start = false
      if not st.done and st.pf == pf_before then
         finish(st, 'gone')                                    -- stock :91-94: on_exhausted for a destination no longer valid
      end
   end
   local function sp_done(st, pf_before, ...)
      local oka, err = pcall(sp_after, st, pf_before)
      if not oka then op_error(err) end
      return ...
   end
   FPE._start_pathfinder = function(self, ai, ...)
      local st = state[self]
      if st == nil or st.done then
         current = nil
         return stock_sp(self, ai, ...)
      end
      st.starts = st.starts + 1
      if st.starts > 1 then st.restarts = st.restarts + 1 end
      current, st.in_start = st, true
      return sp_done(st, st.pf, stock_sp(self, ai, ...))
   end
   local function result(st, gen, outcome)
      if gen == st.pf then finish(st, outcome) end           -- (a callback of a search thrown away by a restart: not counted)
   end
   PFC.find_path_to_entity = function(self, location, item, solved_cb, exhausted_cb, ...)
      local st = current
      if st == nil or st.done or self._entity ~= st.unit then
         return stock_find(self, location, item, solved_cb, exhausted_cb, ...)
      end
      current = nil                                            -- (one search per _start_pathfinder)
      st.pf = st.pf + 1
      local gen = st.pf
      local solved, exhausted = solved_cb, exhausted_cb
      if type(solved_cb) == 'function' then
         solved = function(...)
            local okr, err = pcall(result, st, gen, 'solved')
            if not okr then op_error(err) end
            return solved_cb(...)
         end
      end
      if type(exhausted_cb) == 'function' then
         exhausted = function(...)
            local okr, err = pcall(result, st, gen, 'exhausted')
            if not okr then op_error(err) end
            return exhausted_cb(...)
         end
      end
      return stock_find(self, location, item, solved, exhausted, ...)
   end
   local function stop_note(self)
      local st = state[self]
      if st and not st.done then
         finish(st, st.in_start and 'gone' or (st.starts == 0 and 'stopped_waiting' or 'stopped'))
      end
   end
   FPE.stop_thinking = function(self, ...)
      local oks, err = pcall(stop_note, self)
      if not oks then op_error(err) end
      return stock_stop(self, ...)
   end
   op_start_reports()
   log('combat_order_probe_path: on (diagnostic: the A* of order paths: time to solved, restarts, exhausted; a report every 5 min)')
end

stonehearth_expanded_bugfix._fix_combat_order_probe_reach = function()
   local off = op_off()
   if off then
      return off
   end
   local ok, WUR = pcall(radiant.mods.load_script, WUR_PROBE_FILE)
   if ok and type(WUR) == 'table' and type(WUR._base_action) == 'table' then
      WUR = WUR._base_action
   end
   if not ok or type(WUR) ~= 'table' or not same_span(WUR.start_thinking, WUR_PROBE_FILE, 12, 28)
         or not same_span(WUR.stop_thinking, WUR_PROBE_FILE, 38, 43) then
      return 'WaitUntilReachable is not the stock one (' .. WUR_PROBE_FILE .. ':12-28, 38-43)'
   end
   local R = { win = new_reach() }
   OP.reach = R
   local waits = setmetatable({}, { __mode = 'k' })     -- action instance -> { unit, order, since } while it waits
   local stock_start, stock_stop = WUR.start_thinking, WUR.stop_thinking
   local function after(self, entity, kind)
      waits[self] = nil
      if not kind then
         return
      end
      if self._guard == nil then                               -- stock :13-16: connected, think output at once
         R.win.at_once = R.win.at_once + 1
      else
         R.win.waiting = R.win.waiting + 1
         waits[self] = { unit = entity, kind = kind, since = radiant.get_realtime() }
         op_event('unconnected', string.format('%s %s order spot is not connected to it (topology): the order waits', tostring(entity), kind))
      end
   end
   local function start_done(self, entity, kind, ...)
      local oka, err = pcall(after, self, entity, kind)
      if not oka then op_error(err) end
      return ...
   end
   WUR.start_thinking = function(self, ai, entity, args, ...)
      local okk, kind = pcall(op_order, entity, args and args.entity)
      if not okk then
         op_error(kind)
         kind = nil
      end
      return start_done(self, entity, kind, stock_start(self, ai, entity, args, ...))
   end
   local function stop_note(self)
      local w = waits[self]
      if not w then
         return
      end
      waits[self] = nil
      if self._guard == nil then
         R.win.connected_later = R.win.connected_later + 1
      else
         R.win.stopped_unconnected = R.win.stopped_unconnected + 1
         op_event('unconnected_end', string.format('%s %s order spot: the wait ended after %.1f s, still not connected',
               tostring(w.unit), w.kind, radiant.get_realtime() - w.since))
      end
   end
   WUR.stop_thinking = function(self, ...)
      local oks, err = pcall(stop_note, self)
      if not oks then op_error(err) end
      return stock_stop(self, ...)
   end
   OP.wur_start = WUR.start_thinking                         -- (topo_probe accepts this wrapper in place of stock's)
   op_start_reports()
   log('combat_order_probe_reach: on (diagnostic: order spots the topology does not connect; a report every 5 min)')
end
end)()

-- GAMEPLAY OPTION kite_finish (ON by default since 2026-12-05, user; item 29 / GitHub #7) --------------------------
-- Between shots a ranged unit whose target is closer than its weapon range - 1 takes a combat idle kite: it walks
-- straight away from the target (stock combat_idle_kite_action.lua; ACE's replacement of that file in ACE games). The
-- next ranged attack (attack_after_cooldown, utility 0.33 against combat idle 0.15) is ready as soon as its cooldowns
-- allow and stops the walk at once: in game a kite walk lasts 0.4 game s on average and covers 1-4 blocks, in the base
-- game + ACE and in Expanded alike (runs\_kite\20261204_093704 / _091331, PATCH 111 probe), so archers hardly back off
-- from a melee enemy. With mods.stonehearth_expanded_bugfix.kite_finish = true (Settings > Gameplay > "Stonehearth
-- Expanded"; unset: stonehearth/stonehearth_expanded/defaults.json, ON since 2026-12-05), a kite walk that starts while the target is
-- within KF.NEAR blocks holds the unit's next ranged attack until the first of: the unit is KF.CLEAR blocks from that
-- target (out of melee reach), the walk ends (arrived, or stopped by anything else: a hit stun, an order, panic, the
-- target gone), the unit's primary target changes, the unit steps outside its combat leash (a defend order's zone), or
-- KF.HOLD_MS of game time passed; then the attack gets ready as before. No hold when the target's main weapon has a
-- range (a ranged unit: ACE's in_range tells ranged from melee by the same field) or when the unit already stands
-- outside its leash. One hold per shot: after a hold ends, the next kite walk holds nothing until the unit's next
-- ranged attack has begun (no endless retreat). The switch is read at every kite start, so the setting applies at once
-- (off: no new holds; a running one ends as above). In multiplayer the host's setting counts.
-- Trimmed 2026-12-05 after the user's play test (notes kite_review_20261205.md): holds ran until the walk's end, up to
-- 3 s (~20 blocks) toward range - 1, into a second enemy group or out of a defend zone with the shot held, and two
-- archers paused each other; now a hold ends 12 blocks from the target, at a target switch or the leash edge, at 1.5 s
-- at most, and only a melee target starts one. The kite's own destination (stock / ACE) is unchanged.
-- Where: stock AttackRanged._choose_attack_action (attack_ranged_action.lua:48-63; ACE keeps it, its start_thinking calls
-- it), the step that makes a ranged attack ready, waits while its unit holds and is called again when the hold ends (one
-- game loop later: not inside the engine's stop of the kite); stock AttackRanged.stop_thinking (65-72) drops the wait;
-- AttackRanged.run (pass-through tail call) clears the "one hold per shot" mark. The kite class gets start / stop (the
-- engine calls them by name per run; neither the stock nor ACE's class has its own; stonehearth_expanded_ace PATCH 111's
-- probe chains them). While a hold runs: a grid-location trace on the unit (every block it walks: the distance to the
-- target and the leash) and a listener for its 'stonehearth:combat:primary_target_changed' (stock combat_state_component
-- set_primary_target, only on a real change); both go with the hold. Counted once per real-time minute while it holds.
;(function()   -- (a function of its own: the main chunk has no room left for more active locals, at most 200)
local KF = { HOLD_MS = 1500, NEAR = 10, CLEAR = 12, ATTACK_FILE = 'stonehearth/ai/actions/combat/attack_ranged_action.lua',
             KITE_URIS = { 'stonehearth:actions:combat:idle:kite', 'stonehearth/ai/actions/combat/combat_idle_kite_action.lua' },
             DEFAULTS = 'stonehearth/stonehearth_expanded/defaults.json', errors = 0 }
stonehearth_expanded_bugfix._kite_finish = KF                                       -- (offline test)

local function kf_default()      -- the package default (defaults.json kite_finish; ON); unreadable: off (stock)
   local load = radiant.resources and radiant.resources.load_json
   local ok, d = false, nil
   if type(load) == 'function' then ok, d = pcall(load, KF.DEFAULTS, true, false) end
   if ok and type(d) == 'table' and type(d.kite_finish) == 'boolean' then
      return d.kite_finish
   end
   return false
end
local function kf_error(where, err)
   KF.errors = KF.errors + 1
   if KF.errors <= 5 then log(string.format('kite_finish: %s failed (the kite and the attack go on as stock): %s', where, tostring(err))) end
end

stonehearth_expanded_bugfix._fix_kite_finish = function()
   local okA, AR = pcall(radiant.mods.load_script, KF.ATTACK_FILE)
   if not okA or type(AR) ~= 'table' then
      return 'AttackRanged not found'
   end
   if not same_span(AR._choose_attack_action, KF.ATTACK_FILE, 48, 63) or not same_span(AR.stop_thinking, KF.ATTACK_FILE, 65, 72)
         or type(AR.run) ~= 'function' then
      return 'AttackRanged is not the stock one (' .. KF.ATTACK_FILE .. ':48-63, 65-72)'
   end
   local KITE
   for _, uri in ipairs(KF.KITE_URIS) do
      local ok, obj = pcall(radiant.mods.load_script, uri)
      if ok and type(obj) == 'table' then
         KITE = type(obj._base_action) == 'table' and obj._base_action or obj
         break
      end
   end
   if type(KITE) ~= 'table' or KITE.does ~= 'stonehearth:combat:idle' or type(KITE.start_thinking) ~= 'function' then
      return 'the combat idle kite action not found'
   end
   local prev_start, prev_stop = rawget(KITE, 'start'), rawget(KITE, 'stop')
   if (prev_start ~= nil or prev_stop ~= nil) and not rawget(KITE, '_shexp_kite_probe') then
      return 'the combat idle kite action already has a start / stop of its own (not the stock one, nor ACE 0.9.6.21b-0.9.6.22c\'s)'
   end
   local DEFAULT = kf_default()
   local function switched_on() return config('kite_finish', DEFAULT) == true end
   local stock_choose, stock_stop, prev_run = AR._choose_attack_action, AR.stop_thinking, AR.run
   local holds = {}                                       -- unit id -> its hold { kite = action instance, target, timer, trace, switch }
   local owed = {}                                        -- unit id -> true: a hold ended; no new one before its next attack
   local waiting = setmetatable({}, { __mode = 'k' })     -- AttackRanged instance -> { ai, entity, args, id, live }
   local n = { holds = 0, far = 0, ranged = 0, outside = 0, owed = 0, waited = 0,
               by_end = 0, by_clear = 0, by_switch = 0, by_leash = 0, by_limit = 0 }
   KF.state = { holds = holds, owed = owed, waiting = waiting, n = n }
   local report = every_minute('kite_finish', function()
      return string.format('%d kite walks held the next shot (ended: %d by the walk\'s end, %d at %d blocks from the target, %d by a '
            .. 'target switch, %d at the leash edge, %d by the %.1f s limit; %d attacks waited); not held: %d walks with the target '
            .. 'farther than %d blocks, %d against a ranged target, %d outside the leash, %d walks before the next shot after a hold',
            n.holds, n.by_end, n.by_clear, KF.CLEAR, n.by_switch, n.by_leash, n.by_limit, KF.HOLD_MS / 1000, n.waited, n.far,
            KF.NEAR, n.ranged, n.outside, n.owed)
   end)
   local function ranged_target(target)       -- its main weapon has a range (ACE's in_range: range = ranged, else reach)
      local weapon = stonehearth.combat:get_main_weapon(target)
      if not weapon or not weapon:is_valid() then
         return false
      end
      local data = radiant.entities.get_entity_data(weapon, 'stonehearth:combat:weapon_data')
      return type(data) == 'table' and data.range ~= nil
   end
   local function outside_leash(entity)       -- (stock is_entity_outside_leash: false without a leash)
      local combat = stonehearth.combat
      return type(combat.is_entity_outside_leash) == 'function' and combat:is_entity_outside_leash(entity) == true
   end

   local function wake(w)                                 -- the held attack thinks again (the hold is over)
      if w.live then
         w.live = false
         if waiting[w.inst] == w then waiting[w.inst] = nil end
         AR._choose_attack_action(w.inst, w.ai, w.entity, w.args)
      end
   end
   local function release(id, hold, why)
      if holds[id] ~= hold then
         return
      end
      holds[id] = nil
      owed[id] = true
      for _, key in ipairs({ 'timer', 'trace', 'switch' }) do
         local t = hold[key]
         if t then
            hold[key] = nil
            t:destroy()
         end
      end
      n[why] = n[why] + 1
      local woken = {}
      for _, w in pairs(waiting) do
         if w.id == id and w.live then woken[#woken + 1] = w end
      end
      if #woken > 0 then
         radiant.on_game_loop_once('stonehearth_expanded_bugfix kite_finish wake', function()
               for _, w in ipairs(woken) do
                  local ok, err = pcall(wake, w)
                  if not ok then kf_error('waking the held attack', err) end
               end
            end)
      end
   end
   KF.release = release                                                               -- (offline test)

   local function on_hold_step(id, hold, entity)          -- the held unit entered another block
      if holds[id] ~= hold then
         return
      end
      local target = hold.target
      local el = radiant.entities.get_world_location(entity)
      local tl = target:is_valid() and radiant.entities.get_world_location(target)
      if el and tl and el:distance_to(tl) >= KF.CLEAR then
         return release(id, hold, 'by_clear')
      end
      if outside_leash(entity) then
         return release(id, hold, 'by_leash')
      end
   end
   local function on_target_switch(id, hold, entity)      -- (the event is async: compare with the target now)
      if holds[id] == hold and stonehearth.combat:get_primary_target(entity) ~= hold.target then
         release(id, hold, 'by_switch')
      end
   end

   local function on_kite_start(kite, entity, args)
      if not switched_on() then
         return
      end
      local id = entity:get_id()
      if owed[id] then
         n.owed = n.owed + 1
         return
      end
      local target = args and args.target
      local el = radiant.entities.get_world_location(entity)
      local tl = target and target:is_valid() and radiant.entities.get_world_location(target)
      if not el or not tl or el:distance_to(tl) > KF.NEAR then
         n.far = n.far + 1
         return
      end
      if ranged_target(target) then                       -- an archer duel: stock (no mutual pauses)
         n.ranged = n.ranged + 1
         return
      end
      if outside_leash(entity) then                       -- already outside its defend zone: stock
         n.outside = n.outside + 1
         return
      end
      local old = holds[id]
      if old then release(id, old, 'by_end') end          -- (a start without the last run's stop)
      local hold = { kite = kite, target = target }
      holds[id] = hold
      owed[id] = nil
      n.holds = n.holds + 1
      hold.timer = stonehearth.combat:set_timer('stonehearth_expanded_bugfix kite_finish limit', KF.HOLD_MS, function()
            hold.timer = nil
            local ok, err = pcall(release, id, hold, 'by_limit')
            if not ok then kf_error('the time limit', err) end
         end)
      -- every block walked: out of melee reach (KF.CLEAR from the target) or outside the leash -> the shot is free again
      hold.trace = radiant.entities.trace_grid_location(entity, 'stonehearth_expanded_bugfix kite_finish')
            :on_changed(function()
                  local ok, err = pcall(on_hold_step, id, hold, entity)
                  if not ok then kf_error('the walk step', err) end
               end)
      -- another primary target (a nearer enemy, the old one dead): the shot at it is not held
      hold.switch = radiant.events.listen(entity, 'stonehearth:combat:primary_target_changed', function()
            local ok, err = pcall(on_target_switch, id, hold, entity)
            if not ok then kf_error('the target switch', err) end
         end)
      report()
   end
   local function on_kite_stop(kite, entity)
      for id, hold in pairs(holds) do
         if hold.kite == kite then
            return release(id, hold, 'by_end')
         end
      end
   end

   KITE._shexp_kite_finish = true
   KITE.start = function(self, ai, entity, args, ...)
      local ok, err = pcall(on_kite_start, self, entity, args)
      if not ok then kf_error('the kite start', err) end
      if prev_start then return prev_start(self, ai, entity, args, ...) end
   end
   KITE.stop = function(self, ai, entity, args, ...)
      local ok, err = pcall(on_kite_stop, self, entity)
      if not ok then kf_error('the kite stop', err) end
      if prev_stop then return prev_stop(self, ai, entity, args, ...) end
   end
   AR._choose_attack_action = function(self, ai, entity, args)
      local id = entity:get_id()
      if holds[id] then
         local w = waiting[self]
         if w then w.live = false end
         waiting[self] = { inst = self, ai = ai, entity = entity, args = args, id = id, live = true }
         n.waited = n.waited + 1
         return                                           -- [stonehearth_expanded] no think output while the kite walk runs
      end
      return stock_choose(self, ai, entity, args)
   end
   AR.stop_thinking = function(self, ai, entity, args)
      local w = waiting[self]
      if w then
         w.live = false
         waiting[self] = nil
      end
      return stock_stop(self, ai, entity, args)
   end
   AR.run = function(self, ai, entity, args, ...)
      owed[entity:get_id()] = nil
      return prev_run(self, ai, entity, args, ...)
   end
   log(string.format('kite_finish: ready (%s now; Settings > Gameplay; a kite walk with a melee target within %d blocks holds the next shot until the unit is %d blocks away, the walk ends, the target changes or the unit leaves its leash, at most %.1f game s, once per shot)',
         switched_on() and 'ON' or 'off', KF.NEAR, KF.CLEAR, KF.HOLD_MS / 1000))
end
end)()

-- FIX order_hold (on by default, GAMEPLAY: move orders; Public release 1.0 item 18, "fighters ignore move orders in late-game
-- towns"; user yes 2026-12-04) ------------------------------------------------------------------------------------------
-- A move order (individual or party: stock combat_server_commands_service.lua _get_action_and_data_for_command, the task
-- 'stonehearth:goto_location_ignoring_threats' with reason 'combat command') takes over only once its path is found;
-- until then the unit goes on with what it did, and stock find_path_to_entity.lua:144-168 throws a running search away
-- whenever the unit has moved more than 2 blocks since it began. A fighter that patrols or hauls restarts a long path
-- across a big town over and over and "ignores" the order (runs\_kite\20261204_120710, 200 save: 430 order path restarts
-- in 330 s, up to 51 in one search; the base game + ACE and Expanded alike; short orders solve in under 0.5 s).
-- Now the order's frame has a second action, ready at once: the unit stands where it is (stock's idle with
-- hold_position, as stock's hold order waits at its banner) while the order's own run thinks, so its path search is not
-- restarted. The engine replaces a running unit of a frame only with a ready one of a strictly higher priority (clamped
-- to 0..1), so the stock run (RunToLocationIgnoringThreats, priority 0, the only other action of that frame) gets
-- priority 1 and replaces the stand-still step the moment its path is ready. At most OH.HOLD_S real seconds per order
-- (an unreachable or unconnected spot): then the step aborts (TaskAction:run never reaches __action_completed, the
-- order stays) and is not ready again for that order, so the unit goes back to work while the order waits, as stock.
;(function()   -- (a function of its own: the main chunk has no room left for more active locals, at most 200)
local OH = { HOLD_S = 30, FILE = 'stonehearth/ai/actions/combat/run_to_location_ignoring_threats_action.lua',
             URI = 'stonehearth:actions:combat:run_to_location_ignoring_threats_action',
             KEY = '_stonehearth_expanded_order_hold', DOES = 'stonehearth:goto_location_ignoring_threats',
             REASON = 'combat command', state = {}, made = 0,
             held = 0, ended = 0, expired = 0, waits = { 0, 0, 0, 0 }, longest = 0 }
OH.report = function() end
stonehearth_expanded_bugfix._order_hold = OH                                         -- (offline test)
local OH_BUCKETS = { 1, 5, 15 }                                                      -- real seconds

-- the hold record of the unit's current order: a new one for a new order (the stock order record changed) or another
-- spot; since = when its first hold began (one HOLD_S budget per order, however often it is held)
function OH.state_for(entity, args)
   local id = entity:get_id()
   local cs = stonehearth.combat_server_commands
   local tasks = cs and cs._tasks_by_entity
   local rec = type(tasks) == 'table' and tasks[id] or nil
   local loc = args.location
   local key = string.format('%s,%s,%s', tostring(loc.x), tostring(loc.y), tostring(loc.z))
   local st = OH.state[id]
   if st == nil or st.key ~= key or (rec ~= nil and st.rec ~= nil and st.rec ~= rec) then
      OH.made = OH.made + 1
      if OH.made % 64 == 0 and type(tasks) == 'table' then             -- drop the records of finished orders now and then
         for k in pairs(OH.state) do
            if tasks[k] == nil then OH.state[k] = nil end
         end
      end
      st = { key = key, rec = rec }
      OH.state[id] = st
   elseif st.rec == nil then
      st.rec = rec
   end
   return st
end

local function make_hold_action()
   local OrderHold = radiant.class()
   OrderHold.name = 'stonehearth_expanded stand still while the order path is planned'
   OrderHold.does = OH.DOES
   OrderHold.args = { location = _radiant.csg.Point3, reason = 'string' }
   OrderHold.priority = 0
   function OrderHold:start_thinking(ai, entity, args)
      if args.reason ~= OH.REASON then
         return
      end
      local st = OH.state_for(entity, args)
      if st.expired or (st.since and radiant.get_realtime() - st.since >= OH.HOLD_S) then
         st.expired = true
         return
      end
      ai:set_think_output()
   end
   function OrderHold:start(ai, entity, args)
      local st = OH.state_for(entity, args)
      local now = radiant.get_realtime()
      st.since = st.since or now
      self._st, self._t0, self._expired = st, now, false
      OH.held = OH.held + 1
   end
   function OrderHold:run(ai, entity, args)
      local st = self._st
      while radiant.get_realtime() - st.since < OH.HOLD_S do
         ai:execute('stonehearth:idle', { hold_position = true, set_status_text = false })
      end
      st.expired = true
      self._expired = true
      ai:abort('stonehearth_expanded order_hold: the order path was not ready in ' .. OH.HOLD_S .. ' s; back to work, the order still waits (as stock)')
   end
   function OrderHold:stop(ai, entity, args)
      if self._t0 then
         local s = radiant.get_realtime() - self._t0
         local b = #OH_BUCKETS + 1
         for i, lim in ipairs(OH_BUCKETS) do
            if s < lim then b = i; break end
         end
         OH.waits[b] = OH.waits[b] + 1
         if s > OH.longest then OH.longest = s end
         if self._expired then OH.expired = OH.expired + 1 else OH.ended = OH.ended + 1 end
         self._t0 = nil
         OH.report()
      end
   end
   return OrderHold
end

stonehearth_expanded_bugfix._fix_order_hold = function()
   if config('order_hold', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.order_hold = false; default true)'
   end
   local ok, RUN = pcall(radiant.mods.load_script, OH.FILE)
   if not ok or type(RUN) ~= 'table' then
      return 'the move order action not found (' .. OH.FILE .. ')'
   end
   local base, seq = rawget(RUN, '_base_action'), rawget(RUN, '_activity_sequence')
   if RUN.does ~= OH.DOES or RUN.priority ~= 0 or type(base) ~= 'table' or base.priority ~= 0 or type(seq) ~= 'table'
         or #seq ~= 1 or type(seq[1]) ~= 'table' or seq[1].name ~= 'stonehearth:goto_location' then
      return 'the move order action is not the stock one (' .. OH.FILE .. ': priority 0, one stonehearth:goto_location step)'
   end
   local LS = stonehearth_expanded_bugfix._leave_site
   local hooked, why = LS.hook()
   if not hooked then
      return why
   end
   local okh, hold = pcall(make_hold_action)
   if not okh then
      return 'the stand-still action could not be made (' .. tostring(hold) .. ')'
   end
   OH.action = hold
   local list = LS.more[OH.URI] or {}
   LS.more[OH.URI] = list
   list[#list + 1] = { key = OH.KEY, action = hold, on = function() return true end }
   RUN.priority, base.priority = 1, 1      -- (the compound copies its class's priority when made: both)
   OH.report = every_minute('order_hold', function()
      return string.format('%d move orders held their unit while the path was planned: %d ended by the order run (or another task), %d hit the %d s limit; waits <1 s %d, <5 s %d, <15 s %d, longer %d (longest %.1f s)',
            OH.held, OH.ended, OH.expired, OH.HOLD_S, OH.waits[1], OH.waits[2], OH.waits[3], OH.waits[4], OH.longest)
   end)
   log(string.format('order_hold: on (a unit given a move order stands still while its path is planned, at most %d s)', OH.HOLD_S))
end
end)()

-- The other mod (0.99.1) comparison, stock half (our notes, branch other0991-fixes, 2026-12-04) --------------------------------
-- Each bug re-read in the stock 1.1.0.949 files (and radiant's); our own code, no other mod code. Every fix has its own switch
-- mods.stonehearth_expanded_bugfix.<name> (default on), pins the exact stock function by its line span (stands down with
-- the reason when the code differs), meets the other mod as PAIRS (near the top) says, and logs "patched code is running" when it changes
-- what stock would do (the first time, then every 100th). Where ACE replaces the stock code, the fix stands down in ACE
-- games (the ACE half is in stonehearth_expanded_ace). Applied at radiant:required_loaded with the others, except
-- teleport_cooldown_alarm (at file load: teleporters make their alarm while the save loads) and fixture_ghost_cancel
-- (at file load: buildings restore their ghost listeners while the save loads).
;(function()   -- (a function of its own: the main chunk has no room left for more active locals, at most 200)
local A9 = { n = {}, FILES = {
   entities = 'radiant/modules/entities.lua',
   storage = 'stonehearth/components/storage/storage_component.lua',
   town = 'stonehearth/services/server/town/town.lua',
   incap = 'stonehearth/components/incapacitation/incapacitation_component.lua',
   shuffle = 'stonehearth/ai/actions/combat/combat_idle_shuffle_action.lua',
   join = 'stonehearth/ai/actions/combat/join_combat_action.lua',
   water = 'stonehearth/components/water/water_component.lua',
   reembark = 'stonehearth/services/server/game_master/controllers/encounters/reembarkation_encounter.lua',
   sleep = 'stonehearth/ai/actions/sleeping/goto_sleep_action.lua',
   calendar = 'stonehearth/services/server/calendar/calendar_service.lua',
   ladder = 'stonehearth/services/server/build/ladder_builder.lua',
   teleport = 'stonehearth/components/teleportation/teleportation_component.lua',
   faction = 'stonehearth/services/server/population/population_faction.lua',
   trade = 'stonehearth/services/server/trade/trade.lua',
   harvest = 'stonehearth/ai/actions/harvest_crop_adjacent.lua',
   ingredients = 'stonehearth/components/workshop/ingredient_list.lua',
   fixture_node = 'stonehearth/components/building2/plan/nodes/new_fixture_node.lua',
   stall = 'stonehearth/components/player_market_stall/player_market_stall_component.lua',
} }
stonehearth_expanded_bugfix._other0991 = A9                                          -- (offline test)

local function a9_off(name)
   local other_early = PAIRS.early(name)          -- keep / ace rows only; pair rows check their slot after the class is found
   if other_early then
      return other_early
   end
   if config(name, true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.' .. name .. ' = false; default true)'
   end
   return nil
end
local function a9_require(path)
   local ok, M = pcall(radiant.mods.require, path)
   if ok and type(M) == 'table' then
      return M
   end
   return nil
end
local function a9_ran(name, what)
   local c = (A9.n[name] or 0) + 1
   A9.n[name] = c
   if c == 1 or c % 100 == 0 then
      log(string.format('%s: patched code is running: %s (%d times)', name, what, c))
   end
end
local function a9_seen(fn)                                                         -- what a span check saw, for the log line
   if type(fn) ~= 'function' then
      return 'a ' .. type(fn)
   end
   local info = debug and debug.getinfo and debug.getinfo(fn, 'S')
   if not info then
      return 'a function (no debug info)'
   end
   local src = tostring(info.source):gsub('^@', '')
   if #src > 160 then
      src = '...' .. src:sub(-157)
   end
   return string.format('%s:%s-%s', src, tostring(info.linedefined), tostring(info.lastlinedefined))
end

-- FIX remove_children_gone (error path; the twin) radiant entities.lua:210-222 remove_all_children lists the parent's
-- children first and then removes them one by one. A removal can destroy a sibling (with ACE: an extensible object's
-- extensions go when it leaves its parent, extensible_object_component.lua:46-52), and remove_child then fails
-- radiant.check.is_entity (check.lua:3-9) on that sibling: the error stops the caller, e.g. a building structure's destroy
-- (structure.lua:86) before the items on it are dropped. Now a child that is already destroyed is skipped.
A9.remove_children_gone = function()
   local why = a9_off('remove_children_gone')
   if why then
      return why
   end
   local E = radiant.entities
   local twin_why = PAIRS.pair('remove_children_gone', type(E) == 'table' and E.remove_all_children)
   if twin_why then
      return twin_why
   end
   if type(E) ~= 'table' or not same_span(E.remove_all_children, A9.FILES.entities, 210, 222) then
      return 'radiant.entities.remove_all_children is not the stock one (' .. A9.FILES.entities .. ':210-222)'
   end
   -- stock 210-222
   E.remove_all_children = function(parent)
      local ec = parent:get('entity_container')
      if not ec then
         return
      end
      local ec_children = {}
      for id, child in ec:each_child() do
         ec_children[id] = child
      end
      for id, child in pairs(ec_children) do
         if child:is_valid() then                                                          -- [stonehearth_expanded]
            radiant.entities.remove_child(parent, child)
         else
            a9_ran('remove_children_gone', 'a child destroyed by the removal of a sibling was skipped')   -- [stonehearth_expanded]
         end
      end
   end
   log('remove_children_gone: on (taking a parent\'s children out skips a child that is already destroyed)')
end

-- FIX storage_filter_dead_item (error path; the twin) storage_component.lua:533-539 _filter_item asks the storage's filter
-- about an item and files it by id; for an item destroyed while still listed in the storage that raises, and set_filter
-- (:611-640; ACE wraps it and calls it) stops in its loop: the items after it end up in neither list. Now a destroyed
-- item is filed in neither list and the loop goes on (our storage_count_repair drops such entries at load). ACE does
-- not replace _filter_item: stock and ACE games.
A9.storage_filter_dead_item = function()
   local why = a9_off('storage_filter_dead_item')
   if why then
      return why
   end
   local SC = a9_require('stonehearth.components.storage.storage_component')
   if not SC then
      return 'StorageComponent not found'
   end
   local twin_why = PAIRS.pair('storage_filter_dead_item', SC._filter_item)
   if twin_why then
      return twin_why
   end
   if not same_span(SC._filter_item, A9.FILES.storage, 533, 539) then
      return 'StorageComponent:_filter_item is not the stock one (' .. A9.FILES.storage .. ':533-539)'
   end
   -- stock 533-539
   SC._filter_item = function(self, item)
      if not item:is_valid() then                                                          -- [stonehearth_expanded]
         a9_ran('storage_filter_dead_item', 'a destroyed item still listed in a storage was left out of its filter lists')
         return
      end
      if self:passes(item) then
         self._passed_items[item:get_id()] = item
      else
         self._filtered_items[item:get_id()] = item
      end
   end
   log('storage_filter_dead_item: on (a storage filter change goes on past a destroyed item)')
end

-- FIX cancel_rescue_task (BEHAVIOUR, needs a play test; the twin) the Cancel tool on a downed hearthling (town.lua:714-728
-- remove_previous_task_on_item -> its task tracker's cancel_current_task) clears the rescue mark but not the
-- incapacitation component's rescue task: a worker still comes for the patient, and ordering Rescue again fails the assert
-- in _start_rescue_task (incapacitation_component.lua:140). Now, where stock clears the mark, the rescue ends as the
-- Rescue toggle and the party commands end it (clear_rescue_task :101-111: the mark and the task); a worker on the way or
-- carrying stops as when Rescue is toggled off. ACE keeps stock's rescue code: stock and ACE games.
A9.cancel_rescue_task = function()
   local why = a9_off('cancel_rescue_task')
   if why then
      return why
   end
   local T = a9_require('stonehearth.services.server.town.town')
   local IC = a9_require('stonehearth.components.incapacitation.incapacitation_component')
   if not T or not IC then
      return 'Town / IncapacitationComponent not found'
   end
   if not same_span(T.remove_previous_task_on_item, A9.FILES.town, 714, 728) or not same_span(T._can_cancel_tasks_on_item, A9.FILES.town, 730, 761)
         or not same_span(IC.clear_rescue_task, A9.FILES.incap, 101, 111) or not same_span(IC._start_rescue_task, A9.FILES.incap, 139, 152) then
      return 'Town remove_previous_task_on_item / _can_cancel_tasks_on_item, IncapacitationComponent clear_rescue_task / _start_rescue_task are not the stock ones ('
            .. A9.FILES.town .. ':714-728, 730-761; ' .. A9.FILES.incap .. ':101-111, 139-152)'
   end
   local stock_remove = T.remove_previous_task_on_item
   T.remove_previous_task_on_item = function(self, item, ...)
      if item and item:is_valid() then
         local ic = item:get_component('stonehearth:incapacitation')
         -- [stonehearth_expanded] the rescue task too, not only its mark (only where stock would clear the mark)
         if ic and ic._rescue_task and self:_can_cancel_tasks_on_item(item) and ic:clear_rescue_task() then
            a9_ran('cancel_rescue_task', 'the Cancel tool ended a rescue (its mark and its task)')
         end
      end
      return stock_remove(self, item, ...)
   end
   log('cancel_rescue_task: on (the Cancel tool ends a rescue, not only its mark; behaviour change)')
end

-- FIX combat_shuffle_offworld (error path; the twin) combat_idle_shuffle_action.lua:52-101 _choose_destination reads the
-- fighter's and the target's world positions without a check: a fighter or a target that is not in the world raises in
-- start_thinking. Now there is no sidestep then (stock's answer when it finds no spot). ACE replaces only _no_shuffle in
-- this file; our combat_shuffle_level (same span pinned) is applied first. Stock and ACE games.
A9.combat_shuffle_offworld = function()
   local why = a9_off('combat_shuffle_offworld')
   if why then
      return why
   end
   local CIS = a9_require('stonehearth.ai.actions.combat.combat_idle_shuffle_action')
   if not CIS then
      return 'CombatIdleShuffle not found'
   end
   -- best-of-2 (runner 7, item 28 B): another mod loaded first, its fix (the twin, v1407_shuffle.lua) wraps
   -- stock's _choose_destination with the same three reads. Ours goes over it: a fighter or target out of the world
   -- returns here first, so the twin's own branch never runs, and everything else reaches stock's body through it.
   -- (Ours first: the twin's pin skips it.)
   local over_v1407 = PAIRS.holds(CIS._choose_destination, 'v1407_shuffle.lua')
   if not over_v1407 and not same_span(CIS._choose_destination, A9.FILES.shuffle, 52, 101) then
      return 'CombatIdleShuffle:_choose_destination is not the stock one (' .. A9.FILES.shuffle .. ':52-101)'
   end
   if over_v1407 then
      log('combat_shuffle_offworld: on (another mod loaded first: ours goes over the other mod\'s fix (v1407_shuffle.lua), whose branch for a fighter or target out of the world then never runs)')
   end
   local stock_choose = CIS._choose_destination
   CIS._choose_destination = function(self, entity, target)
      local here = entity:add_component('mob')                                          -- (stock's own reads, :53-55)
      local there = target:add_component('mob')
      if not (here:get_world_grid_location() and there:get_world_location()) then           -- [stonehearth_expanded]
         a9_ran('combat_shuffle_offworld', 'no sidestep: the fighter or its target is not in the world')
         return nil
      end
      return stock_choose(self, entity, target)
   end
   log('combat_shuffle_offworld: on (no sidestep for a fighter or target that is not in the world)')
end

-- FIX join_combat_offworld (error path; the twin; games without ACE) join_combat_action.lua:23-70 _update_think_output
-- measures the distance to every party member that is fighting an enemy without checking that the member (or the unit
-- itself) is in the world: such a member raises while the unit decides whether to join the fight. Now such a member is
-- not a candidate (no position, no distance). ACE 0.9.6.22c replaces this file with its own, which has the checks.
A9.join_combat_offworld = function()
   local why = a9_off('join_combat_offworld')
   if why then
      return why
   end
   if rawget(_G, 'stonehearth_ace') ~= nil then
      return 'ACE is installed (its own join_combat_action.lua replaces the stock file and checks the positions)'
   end
   local obj = a9_require('stonehearth.ai.actions.combat.join_combat_action')
   local JC = obj and (type(obj._base_action) == 'table' and obj._base_action or obj)
   if not JC then
      return 'JoinCombat not found'
   end
   local twin_why = PAIRS.pair('join_combat_offworld', JC._update_think_output)
   if twin_why then
      return twin_why
   end
   if not same_span(JC._update_think_output, A9.FILES.join, 23, 70) then
      return 'JoinCombat:_update_think_output is not the stock one (' .. A9.FILES.join .. ':23-70)'
   end
   -- stock 23-70
   JC._update_think_output = function(self, ai, entity, args)
      local party_component = radiant.entities.get_party_component(entity)
      if not party_component then
         return
      end

      local target = stonehearth.combat:get_primary_target(entity)
      if target then
         -- already in combat, nothing to do
         -- no need to clear think output
         return
      end

      local stance = stonehearth.combat:get_stance(entity)
      if stance ~= 'aggressive' then
         return
      end

      local closest_distance_sq = nil
      local closest_member = nil
      local location = radiant.entities.get_world_location(entity)

      for id, member in party_component:each_member() do
         if member ~= entity then
            local target = stonehearth.combat:get_primary_target(member)
            local targeting_an_enemy = target ~= nil
                                   and target:get_player_id() ~= member:get_player_id()
                                   -- to avoid combat units chasing hunters into "combat" with animals
                                   and radiant.entities.get_attribute(target, 'menace', 1) >= stonehearth.constants.combat.MIN_MENACE_FOR_COMBAT
            if targeting_an_enemy then
               local member_location = radiant.entities.get_world_location(member)
               if location ~= nil and member_location ~= nil then                        -- [stonehearth_expanded]
                  local distance_sq = location:distance_to_squared(member_location)
                  if not closest_distance_sq or distance_sq < closest_distance_sq then
                     closest_distance_sq = distance_sq
                     closest_member = member
                  end
               else                                                                       -- [stonehearth_expanded]
                  a9_ran('join_combat_offworld', 'a party member or unit not in the world was left out of the join-the-fight choice')
               end
            end
         end
      end

      -- don't chase if we're already close to our ally, looks silly and can ai spin when
      -- chase entity executes trivially
      if closest_member and closest_distance_sq > 4 then
         self._ready = true
         ai:set_think_output({ entity = closest_member })
         self:_cleanup()
      end
   end
   log('join_combat_offworld: on (a party member that is not in the world is left out when a unit decides to join a fight)')
end

-- FIX water_top_layer_height (error path; the twin; games without ACE) water_component.lua:812-860 _remove_from_region_impl:
-- when a removal empties the top layer it lowers the layer index by one (:837) but leaves the height, so a top layer that
-- was partly filled leaves the height above the new top layer; the next evaporation check (top_layer_in_wetting_mode ->
-- _normalize, :545-546) then fails its assert, at every check. Now, after an index drop, a height above the new top
-- layer is set to its top (index + 1), the value stock's own layer lowering (_lower_layer) leaves. ACE replaces this
-- function (ace_water_component.lua): its half is in stonehearth_expanded_ace.
A9.water_top_layer_height = function()
   local why = a9_off('water_top_layer_height')
   if why then
      return why
   end
   if rawget(_G, 'stonehearth_ace') ~= nil then
      return 'ACE is installed (ACE replaces WaterComponent:_remove_from_region_impl; the ACE half is in stonehearth_expanded_ace)'
   end
   local WC = a9_require('stonehearth.components.water.water_component')
   if not WC then
      return 'WaterComponent not found'
   end
   if not same_span(WC._remove_from_region_impl, A9.FILES.water, 812, 860) then
      return 'WaterComponent:_remove_from_region_impl is not the stock one (' .. A9.FILES.water .. ':812-860)'
   end
   local stock_impl = WC._remove_from_region_impl
   WC._remove_from_region_impl = function(self, region_to_remove, destroy_orphaned_channels, force_top_layer_changed)
      local index_before = self._sv._top_layer_index
      stock_impl(self, region_to_remove, destroy_orphaned_channels, force_top_layer_changed)
      local index = self._sv._top_layer_index
      if index < index_before and self._sv.height > index + 1 then                          -- [stonehearth_expanded]
         self._sv.height = index + 1
         self.__saved_variables:mark_changed()
         a9_ran('water_top_layer_height', 'a water body\'s top layer was removed: its height now matches the new top layer')
      end
   end
   log('water_top_layer_height: on (a removed top water layer takes the height down with it)')
end

-- FIX reembark_reject_once (error path; the twin) reembarkation_encounter.lua:64-74 _on_reject has no answered check
-- (_on_confirm :76-79 has one): a second "no", or a "no" after "yes", on the re-embark offer moves the campaign on again.
-- Now a "no" on an offer that was already answered (accepted, celebrating, or declined) does nothing. ACE keeps stock's
-- _on_reject: stock and ACE games.
A9.reembark_reject_once = function()
   local why = a9_off('reembark_reject_once')
   if why then
      return why
   end
   local RE = a9_require('stonehearth.services.server.game_master.controllers.encounters.reembarkation_encounter')
   if not RE then
      return 'ReembarkationEncounter not found'
   end
   local twin_why = PAIRS.pair('reembark_reject_once', RE._on_reject)
   if twin_why then
      return twin_why
   end
   if not same_span(RE._on_reject, A9.FILES.reembark, 64, 74) then
      return 'ReembarkationEncounter:_on_reject is not the stock one (' .. A9.FILES.reembark .. ':64-74)'
   end
   local stock_reject = RE._on_reject
   RE._on_reject = function(self, session, request, ...)
      local sv = self._sv
      if sv.is_celebrating or sv.departees ~= nil or sv.resolved_out_edge ~= nil then        -- [stonehearth_expanded] already answered
         a9_ran('reembark_reject_once', 'a "no" on a re-embark offer that was already answered was ignored')
         return
      end
      return stock_reject(self, session, request, ...)
   end
   log('reembark_reject_once: on (the re-embark offer takes one answer)')
end

-- FIX sleep_alarm_sweep (leak, exact; the twin; games without ACE) goto_sleep_action.lua:8-34 start_thinking makes two
-- calendar alarms (bedtime start and end) each time the action starts thinking, and stop_thinking (:36-56) destroys them,
-- which only marks them dead: the calendar drops a dead alarm only when its hour comes (_fire_alarms :445-461) or at
-- midnight (_reset_all_alarms :463-472), so with hearthlings re-thinking all day thousands of dead alarms sit in its
-- lists, in memory and in the save (the other mod: 8,725 in 5 min at 105 citizens). Now, once more alarms were destroyed by this
-- action since the last sweep than the calendar had live ones (at least 256), the dead alarms (of any owner) are taken
-- out of both lists. Those lists only ever skip or drop a dead alarm, so every live alarm still goes off when it would
-- (only the order among alarms set for the very same second may differ: stock's heap keeps no order there either).
-- Chosen over sharing one alarm per bedtime: that changes when a new alarm first goes off in edge cases. ACE replaces
-- this file: the ACE half is in stonehearth_expanded_ace.
A9.sleep_alarm_sweep = function()
   local why = a9_off('sleep_alarm_sweep')
   if why then
      return why
   end
   if rawget(_G, 'stonehearth_ace') ~= nil then
      return 'ACE is installed (its own goto_sleep_action.lua replaces the stock file; the ACE half is in stonehearth_expanded_ace)'
   end
   local obj = a9_require('stonehearth.ai.actions.sleeping.goto_sleep_action')
   local GS = obj and (type(obj._base_action) == 'table' and obj._base_action or obj)
   local CS = a9_require('stonehearth.services.server.calendar.calendar_service')
   if not GS or not CS then
      return 'GoToSleep / CalendarService not found'
   end
   if not same_span(GS.start_thinking, A9.FILES.sleep, 8, 34) or not same_span(GS.stop_thinking, A9.FILES.sleep, 36, 56) then
      return 'GoToSleep start_thinking / stop_thinking are not the stock ones (' .. A9.FILES.sleep .. ':8-34, 36-56)'
   end
   if not same_span(CS._queue_alarm, A9.FILES.calendar, 428, 435) or not same_span(CS._fire_alarms, A9.FILES.calendar, 445, 461)
         or not same_span(CS._reset_all_alarms, A9.FILES.calendar, 463, 472) then
      return 'CalendarService _queue_alarm / _fire_alarms / _reset_all_alarms are not the stock ones (' .. A9.FILES.calendar .. ':428-435, 445-461, 463-472)'
   end
   local S = { dead = 0, live = 0, sweeps = 0, dropped = 0 }
   A9.sleep = S                                                                       -- (offline test)
   local function is_dead(alarm)
      return type(alarm) == 'table' and type(alarm.is_dead) == 'function' and alarm:is_dead()
   end
   local function sweep()
      local calendar = stonehearth.calendar
      local sv = type(calendar) == 'table' and calendar._sv or nil
      local heap, past = sv and sv._future_alarms, sv and sv._past_alarms
      if type(heap) ~= 'table' or type(heap.getSize) ~= 'function' or type(heap.pop) ~= 'function' or type(heap.insert) ~= 'function'
            or type(past) ~= 'table' then
         return
      end
      local keep, dropped = {}, 0
      while heap:getSize() > 0 do
         local expire_time, alarm = heap:pop()
         if is_dead(alarm) then
            dropped = dropped + 1
         else
            keep[#keep + 1] = { expire_time, alarm }
         end
      end
      for i = 1, #keep do
         heap:insert(keep[i][1], keep[i][2])
      end
      local n = 0
      for i = 1, #past do
         local alarm = past[i]
         if is_dead(alarm) then
            dropped = dropped + 1
         else
            n = n + 1
            past[n] = alarm
         end
      end
      for i = #past, n + 1, -1 do
         past[i] = nil
      end
      calendar.__saved_variables:mark_changed()
      S.dead, S.live = 0, #keep + n
      S.sweeps, S.dropped = S.sweeps + 1, S.dropped + dropped
      a9_ran('sleep_alarm_sweep', string.format('%d dead calendar alarms taken out of the calendar\'s lists (%d live kept)', dropped, S.live))
   end
   local stock_stop = GS.stop_thinking
   GS.stop_thinking = function(self, ai, entity, args)
      local made = (self._bedtime_start_alarm ~= nil and 1 or 0) + (self._bedtime_end_alarm ~= nil and 1 or 0)
      stock_stop(self, ai, entity, args)
      if made > 0 then
         S.dead = S.dead + made
         if S.dead > 256 and S.dead > S.live then
            sweep()
         end
      end
   end
   log('sleep_alarm_sweep: on (dead go-to-sleep alarms are swept out of the calendar now and then)')
end

-- FIX calendar_whole_units (display; the twin) calendar_service.lua:210-221 convert_to_date and :224-236
-- get_converted_elapsed_time count a unit only when the time is MORE than one of it (`>`), so exactly one hour reads
-- "0 h 60 min" and exactly one day "0 d 24 h" (quest timers, happiness durations, ACE's crop growth times, the save's
-- play time). Now `>=`. One caller decides on it: the nutrition observer's "a full day without food"
-- (nutrition_score_observer.lua:87-88) now counts at exactly 1.000 day instead of the next check. ACE does not replace
-- them: stock and ACE games.
A9.calendar_whole_units = function()
   local why = a9_off('calendar_whole_units')
   if why then
      return why
   end
   local CS = a9_require('stonehearth.services.server.calendar.calendar_service')
   if not CS then
      return 'CalendarService not found'
   end
   local twin_why = PAIRS.pair('calendar_whole_units', CS.convert_to_date, CS.get_converted_elapsed_time)
   if twin_why then
      return twin_why
   end
   if not same_span(CS.convert_to_date, A9.FILES.calendar, 210, 221) or not same_span(CS.get_converted_elapsed_time, A9.FILES.calendar, 224, 236) then
      return 'CalendarService convert_to_date / get_converted_elapsed_time are not the stock ones (' .. A9.FILES.calendar .. ':210-221, 224-236)'
   end
   local SHORT = { 'day', 'hour', 'minute', 'second' }                  -- stock TIMESTEPS (:209)
   local LONG = { 'year', 'month', 'day', 'hour' }                      -- stock LONG_TIMESTEPS (:223)
   local function split(self, elapsed_seconds, steps)
      local durations = self:get_time_durations()                        -- stock's TIME_DURATIONS table
      local values = {}
      for _, v in ipairs(steps) do
         local count = 0
         if elapsed_seconds >= durations[v] then                          -- [stonehearth_expanded] stock: >
            if elapsed_seconds == durations[v] then
               a9_ran('calendar_whole_units', 'a time of exactly one ' .. v .. ' counted as one ' .. v)
            end
            count = math.floor(elapsed_seconds / durations[v])
            elapsed_seconds = elapsed_seconds - (count * durations[v])
         end
         values[v] = count
      end
      return values
   end
   -- stock 210-221
   CS.convert_to_date = function(self, elapsed_seconds)
      return split(self, elapsed_seconds, SHORT)
   end
   -- stock 224-236
   CS.get_converted_elapsed_time = function(self)
      return split(self, self:get_elapsed_time(), LONG)
   end
   log('calendar_whole_units: on (exactly one hour / day / ... counts as one)')
end

-- FIX ladder_builder_requests (save size, forward only; the twin) building.lua:208-213 (destroy), :712-723 (instabuild)
-- and :956-967 (_unveil_done) destroy a building's support-ladder builders and then just empty their request list. The
-- requests (ladder_builder_destructor controllers, reachability_node.lua:46-48) are never released, so each dead builder
-- keeps them in its saved request list (ladder_builder.lua:166-189) and each request keeps its builder: a pair that
-- nothing else holds stays in every later save. Now a ladder builder that is destroyed (ladder_builder.lua:129-156)
-- forgets its requests: each entry of its list becomes `false`, so the list keeps its length and every answer about it
-- stays stock's (has_point :217-219, get_num_handles :221-223, a request's is_last_handle; release_handle of a builder
-- without a ladder returns before reading the list, :193-197, and only a builder with a ladder reads the entries,
-- _get_climb_to :275-290). The user-extension request is forgotten too (only remove_user_extension reads it, a command
-- of the ladder entity, which the destroy took away). Only builders destroyed from now on; pairs already in a save stay
-- (no clean-up). ACE keeps stock's destroy (its class library keeps it as __user_destroy): stock and ACE games.
A9.ladder_builder_requests = function()
   local why = a9_off('ladder_builder_requests')
   if why then
      return why
   end
   local LB = a9_require('stonehearth.services.server.build.ladder_builder')
   if not LB then
      return 'LadderBuilder not found'
   end
   local stock_destroy = rawget(LB, '__user_destroy') or LB.destroy                   -- (ACE's class library keeps destroy as __user_destroy)
   if not same_span(stock_destroy, A9.FILES.ladder, 129, 156) then
      return 'LadderBuilder:destroy is not the stock one (' .. A9.FILES.ladder .. ':129-156; seen: ' .. a9_seen(stock_destroy)
            .. (rawget(LB, '__user_destroy') and ' (as __user_destroy)' or '') .. ')'
   end
   LB.destroy = function(self, ...)
      local sv = self._sv
      local alive = sv.ladder ~= nil                                                   -- (a builder destroyed earlier, or loaded dead, is left as it is)
      stock_destroy(self, ...)
      if alive and (next(sv.ladder_handles) ~= nil or sv.user_extension_handle ~= nil) then   -- [stonehearth_expanded]
         local placeholders = {}
         for i = 1, #sv.ladder_handles do
            placeholders[i] = false                                                  -- (same length: the same answers)
         end
         sv.ladder_handles = placeholders
         sv.user_extension_handle = nil
         self.__saved_variables:mark_changed()
         a9_ran('ladder_builder_requests', 'a destroyed ladder builder let go of its ladder requests')
      end
   end
   log('ladder_builder_requests: on (a destroyed ladder builder lets go of its requests; forward only)')
end

-- FIX teleport_cooldown_alarm (leak + display; the twin) teleportation_component.lua:39-56 update_enabled: while on
-- cooldown it sets a midnight alarm whose callback drops the alarm without destroying it. A calendar alarm goes off every
-- day until destroyed, so that alarm fires every midnight for the rest of the session, and each later cooldown adds
-- another; the callback never updates the "on cooldown" note either (the UI shows it until something else calls
-- update_enabled). Now the alarm is kept while the cooldown lasts (multi-day cooldowns are re-checked every midnight, as
-- before) and destroyed when it is over, and the note is updated at each check. The "enabled" result is stock's at every
-- check. Applied at file load (teleporters set the alarm while the save loads). ACE only wraps set_teleported: stock and
-- ACE games.
A9.teleport_cooldown_alarm = function()
   if config('teleport_cooldown_alarm', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.teleport_cooldown_alarm = false; default true)'
   end
   local TC = a9_require('stonehearth.components.teleportation.teleportation_component')
   if not TC then
      return 'TeleportationComponent not found'
   end
   if not same_span(TC.update_enabled, A9.FILES.teleport, 39, 56) then
      return 'TeleportationComponent:update_enabled is not the stock one (' .. A9.FILES.teleport .. ':39-56)'
   end
   -- stock 39-56
   TC.update_enabled = function(self)
      self._sv.enabled = self:_should_be_enabled()
      local is_past_cooldown = self:_is_past_cooldown()
      self._sv.on_cooldown = not is_past_cooldown
      self.__saved_variables:mark_changed()

      if self._sv.enabled then
         return
      end

      if not is_past_cooldown and not self._reenable_alarm then
         self._reenable_alarm = stonehearth.calendar:set_alarm('0:00', function()
               self._sv.enabled = self:_should_be_enabled()
               local past = self:_is_past_cooldown()                                     -- [stonehearth_expanded]
               self._sv.on_cooldown = not past                                            -- [stonehearth_expanded] the note too
               if past then                                                               -- [stonehearth_expanded] stock: = nil, alarm left running
                  local alarm = self._reenable_alarm
                  self._reenable_alarm = nil
                  if alarm then
                     alarm:destroy()
                     a9_ran('teleport_cooldown_alarm', 'a teleporter\'s cooldown alarm was destroyed when the cooldown ended')
                  end
               end
               self.__saved_variables:mark_changed()
            end)
      end
   end
   log('teleport_cooldown_alarm: on, applied at load (a teleporter\'s midnight cooldown alarm ends with the cooldown)')
end

-- FIX hostility_memo_dead (leak, memory only; the twin) population_faction.lua:774-787 _get_threat_level remembers per
-- visitor id whether the visitor is hostile (self._entity_hostility), and the memo is emptied only on an amenity change
-- (:713) or a load: one entry for every entity a citizen ever saw. Entity ids are never reused and only a valid visitor
-- is looked up (:790-793), so an entry for a destroyed entity is never read again. Now, when the memo has gained more new
-- entries than it had live ones (at least 256) since the last look, the entries of destroyed entities are dropped. Every
-- answer is stock's. ACE does not replace it: stock and ACE games.
A9.hostility_memo_dead = function()
   local why = a9_off('hostility_memo_dead')
   if why then
      return why
   end
   local PF = a9_require('stonehearth.services.server.population.population_faction')
   if not PF then
      return 'PopulationFaction not found'
   end
   local twin_why = PAIRS.pair('hostility_memo_dead', PF._get_threat_level)
   if twin_why then
      return twin_why
   end
   if not same_span(PF._get_threat_level, A9.FILES.faction, 774, 787) then
      return 'PopulationFaction:_get_threat_level is not the stock one (' .. A9.FILES.faction .. ':774-787)'
   end
   local M = { swept = 0, dropped = 0 }
   A9.memo = M                                                                        -- (offline test)
   local state = setmetatable({}, { __mode = 'k' })                                  -- memo table -> { new = n, live = n }
   local function sweep(memo, st)
      local get_entity = radiant.entities.get_entity
      local live, dropped = 0, 0
      for id in pairs(memo) do
         local e = get_entity(id)
         if e == nil or not e:is_valid() then
            memo[id] = nil                                                              -- (clearing a field during pairs is allowed)
            dropped = dropped + 1
         else
            live = live + 1
         end
      end
      st.new, st.live = 0, live
      M.swept, M.dropped = M.swept + 1, M.dropped + dropped
      if dropped > 0 then
         a9_ran('hostility_memo_dead', string.format('%d entries of destroyed visitors dropped from a town\'s hostility memo (%d kept)', dropped, live))
      end
   end
   local stock_threat = PF._get_threat_level
   PF._get_threat_level = function(self, visitor, visitor_id)
      local memo = self._entity_hostility
      if memo ~= nil and memo[visitor_id] == nil then                                   -- stock adds an entry now
         local st = state[memo]
         if st == nil then
            st = { new = 0, live = 0 }
            state[memo] = st
         end
         st.new = st.new + 1
         if st.new > 256 and st.new > st.live then
            sweep(memo, st)
         end
      end
      return stock_threat(self, visitor, visitor_id)
   end
   log('hostility_memo_dead: on (a town\'s hostility memo drops destroyed visitors now and then)')
end

-- FIX trade_release_once (exact, multiplayer; the twin) trade.lua:81-109 destroy releases the trade's offered items
-- (release_all_items :267-275) although accept, reject and cancel_open_trade (:366-371, :373-487, :489-494) released them
-- when the trade ended; the list is never emptied. So the clean-up of a finished trade (20 min later, or at the next
-- load) puts its items back into the sender's item trackers and re-enables their commands, also for an item that a newer
-- trade holds now. Now destroy releases the items only of a trade that never ended (no end bulletin, :130-149, which all
-- three end paths post right after their release). ACE does not change trades: stock and ACE games.
A9.trade_release_once = function()
   local why = a9_off('trade_release_once')
   if why then
      return why
   end
   local TR = a9_require('stonehearth.services.server.trade.trade')
   if not TR then
      return 'Trade not found'
   end
   local stock_destroy = rawget(TR, '__user_destroy') or TR.destroy                   -- (ACE's class library keeps destroy as __user_destroy)
   local twin_why = PAIRS.pair('trade_release_once', stock_destroy)
   if twin_why then
      return twin_why
   end
   -- The other mod first with its fix off and the twin on (best-of-2): accept holds the other mod's fix (
   -- v1498_trade_requests.lua, the twin of our trade_empty_request: it drops emptied request groups, then calls stock's
   -- accept with the same arguments). Ours does not change accept (it relies on accept's release before the end
   -- bulletin, which the twin keeps), so it goes on over it; the other spans check the file.
   local accept_v1498 = PAIRS.holds(TR.accept, 'v1498_trade_requests.lua')
   if not same_span(stock_destroy, A9.FILES.trade, 81, 109) or not same_span(TR.post_trade_end_bulletin, A9.FILES.trade, 130, 149)
         or not same_span(TR.cancel_open_trade, A9.FILES.trade, 366, 371)
         or not (accept_v1498 or same_span(TR.accept, A9.FILES.trade, 373, 487))
         or not same_span(TR.reject, A9.FILES.trade, 489, 494) then
      return 'Trade destroy / post_trade_end_bulletin / cancel_open_trade / accept / reject are not the stock ones (' .. A9.FILES.trade
            .. ':81-109, 130-149, 366-371, 373-487, 489-494; seen: destroy ' .. a9_seen(stock_destroy)
            .. (rawget(TR, '__user_destroy') and ' (as __user_destroy)' or '') .. ')'
   end
   -- stock 81-109
   TR.destroy = function(self)
      if self._sv._trade_end_bulletin == nil then                                        -- [stonehearth_expanded] ended trades released at their end
         self:release_all_items()
      else
         a9_ran('trade_release_once', 'a finished trade was cleaned up without releasing its items a second time')
      end

      self:_close_open_trade_bulletins()

      if self._sv._trade_end_bulletin then
         stonehearth.bulletin_board:remove_bulletin(self._sv._trade_end_bulletin)
         self._sv._trade_end_bulletin = nil
      end

      if self._cleanup_trade_timer then
         self._cleanup_trade_timer:destroy()
         self._cleanup_trade_timer = nil
      end

      if self._source_gold_trace then
         self._source_gold_trace:destroy()
         self._source_gold_trace = nil
      end

      if self._target_gold_trace then
         self._target_gold_trace:destroy()
         self._target_gold_trace = nil
      end

      if radiant.entities.exists(self._sv.trade_entity) then
         radiant.entities.destroy_entity(self._sv.trade_entity)
      end
   end
   log('trade_release_once: on (a finished trade does not release its items again when it is cleaned up'
         .. (accept_v1498 and '; Trade:accept is the other mod\'s fix, v1498_trade_requests.lua, left in place)' or ')'))
end

-- FIX trade_empty_request (exact, multiplayer; the twin) trade.lua:310-324 remove_requests leaves an empty entry when the
-- last requested count of an item is taken back, and accept (:392-397) fails the whole trade on any requested item the
-- other town does not have, empty entry or not: a trade with an item added to the request and taken back again fails
-- (even a gift of gold) when the other town has none of that item. Now accept first drops request entries that ask for
-- nothing. ACE does not change trades: stock and ACE games.
A9.trade_empty_request = function()
   local why = a9_off('trade_empty_request')
   if why then
      return why
   end
   local TR = a9_require('stonehearth.services.server.trade.trade')
   if not TR then
      return 'Trade not found'
   end
   local twin_why = PAIRS.pair('trade_empty_request', TR.accept, TR.remove_requests)
   if twin_why then
      return twin_why
   end
   if not same_span(TR.accept, A9.FILES.trade, 373, 487) or not same_span(TR.remove_requests, A9.FILES.trade, 310, 324) then
      return 'Trade accept / remove_requests are not the stock ones (' .. A9.FILES.trade .. ':373-487, 310-324)'
   end
   local stock_accept = TR.accept
   TR.accept = function(self, ...)
      local requested = self._sv.requested_items
      if type(requested) == 'table' then
         local dropped = false
         for uri, qualities in pairs(requested) do
            if type(qualities) == 'table' and next(qualities) == nil then                 -- [stonehearth_expanded] asks for nothing
               requested[uri] = nil
               dropped = true
            end
         end
         if dropped then
            self.__saved_variables:mark_changed()
            a9_ran('trade_empty_request', 'a request entry taken back to nothing was dropped before the trade was checked')
         end
      end
      return stock_accept(self, ...)
   end
   log('trade_empty_request: on (an item taken back out of a trade request no longer fails the trade)')
end

-- FIX harvest_crop_gone (error path; the twin, stock half; games without ACE) harvest_crop_adjacent.lua:65-124
-- _harvest_one_time plays the harvest animation and then reads the crop again without a check: a crop destroyed during
-- the animation (its field removed, another farmer) raises there (:88, :121) or in run (:136), and with a full hand the
-- farmer's carried stack had already grown by one for a crop that is gone. Now, when the crop is gone after the
-- animation, nothing is harvested and the harvest loop ends (run's own end: nothing is dropped unless the hand is full,
-- as stock). ACE replaces this function with its own (ACE half: stonehearth_expanded_ace).
-- (2026-12-12) A crop entity that is still there but no longer has its crop component counts as gone too (the line
-- after reads that component), as the ACE half does since D.0.
A9.harvest_crop_gone = function()
   local why = a9_off('harvest_crop_gone')
   if why then
      return why
   end
   if rawget(_G, 'stonehearth_ace') ~= nil then
      return 'ACE is installed (ACE replaces HarvestCropAdjacent:_harvest_one_time; the ACE half is in stonehearth_expanded_ace)'
   end
   local HC = a9_require('stonehearth.ai.actions.harvest_crop_adjacent')
   if not HC then
      return 'HarvestCropAdjacent not found'
   end
   if not same_span(HC._harvest_one_time, A9.FILES.harvest, 65, 124) then
      return 'HarvestCropAdjacent:_harvest_one_time is not the stock one (' .. A9.FILES.harvest .. ':65-124)'
   end
   -- stock 65-124
   HC._harvest_one_time = function(self, ai, entity)
      assert(self._crop and self._crop:is_valid())

      local carrying = radiant.entities.get_carrying(entity)

      -- make sure we can pick up more of the crop
      if carrying then
         if not self:_can_carry_more(entity, carrying) then
            return false
         end
      end

      -- all good!  harvest once
      radiant.entities.turn_to_face(entity, self._crop)
      ai:execute('stonehearth:run_effect', { effect = 'fiddle' })

      if not (self._crop and self._crop:is_valid())                                     -- [stonehearth_expanded] gone during the animation
            or self._crop:get_component('stonehearth:crop') == nil then                  -- [stonehearth_expanded] or no longer a crop
         a9_ran('harvest_crop_gone', 'a crop destroyed during the harvest animation was not harvested')
         return false
      end

      -- bump up the count on the one we're carrying.
      if carrying then
         radiant.entities.increment_carrying(entity, self._spawn_count)
         return true
      end

      -- oops, not carrying!  stick something in our hands.
      local product_uri = self._crop:get_component('stonehearth:crop')
                                       :get_product()

      if not product_uri then
         -- Product is nil likely because the crop has rotted in the field.
         -- We should just destroy it and keep going.
         return true
      end

      local product = radiant.entities.create_entity(product_uri, { owner = entity })
      local entity_forms = product:get_component('stonehearth:entity_forms')

      --If there is an entity_forms component, then you want to put the iconic version
      --in the farmer's arms, not the actual entity (ie, if we had a chair crop)
      --This also prevents the item component from being added to the full sized versions of things.
      if entity_forms then
         local iconic = entity_forms:get_iconic_entity()
         if iconic then
            product = iconic
         end
      end
      local stacks_component = product:get_component('stonehearth:stacks')
      if stacks_component then
         stacks_component:set_stacks(1)
      end

      radiant.entities.pickup_item(entity, product)

      -- newly harvested drops go into your inventory immediately unless your inventory is full
      stonehearth.inventory:get_inventory(radiant.entities.get_player_id(entity))
                              :add_item_if_not_full(product)

      --Fire the event that describes the harvest
      radiant.events.trigger(entity, 'stonehearth:harvest_crop', {crop_uri = self._crop:get_uri()})
      self._log:detail('destroying crop %s', tostring(self._crop))
      return true
   end
   log('harvest_crop_gone: on (a crop that is gone after the harvest animation is not harvested)')
end

-- (2d) behaviour fixes, the user's decisions 2026-12-04 (each "behaviour, needs a play test") ----------------------------

-- FIX ingredient_pack_match (BEHAVIOUR, needs a play test; the twin) When a crafting order is taken up again (after a
-- load, a failed craft, the crafter being knocked out), CollectIngredients:_check_off_crafter_pack_ingredients
-- (collect_ingredients_orchestrator.lua:80-87) first counts what the crafter already carries: it passes every carried
-- entity to IngredientList:check_off_ingredient (ingredient_list.lua:43-50). That function was written for recipe rows
-- (tables): it removes the first row whose material or uri equals the argument's. An entity has neither field, and its
-- nil equals the nil of whichever field the row leaves out, so every carried entity removes the first row still left,
-- whatever the entity is. That is only right when the pack holds exactly the first rows' items in that order; once a
-- carried item was destroyed, or the items came in another order, the wrong rows go: the crafter does not fetch
-- something it lacks, fetches again something it has, and the craft then uses up whatever the pack holds.
-- Ours (fits, below) asks the questions the pickup actions ask before they take an item:
--  - uri rows (stock and ACE pickup_item_with_uri_action.lua, ACE pickup_item_stacks_with_uri_action.lua): equal uri,
--    and for an item with forms only its iconic entity counts, by its own uri or its root's; ACE's min_stacks, when
--    set, also needs a stacks component with at least that many;
--  - material rows (ACE material_to_filter_fn_for_pickup_action.lua): radiant.entities.is_material, where an item
--    with forms again counts only as its iconic entity;
--  - a row with a uri and a material: passing either test is enough.
-- Then (match, since 2026-12-12) the whole pack is shared out at once rather than entity by entity: rows in recipe
-- order, each given an entity by augmenting paths, i.e. a maximum matching in which a row once served stays served
-- (its entity may change). Entity by entity, one that fits two rows could take the row that was some other entity's
-- only fit. A row no entity serves stays on the list and gets fetched; a destroyed entity serves none. The usual
-- resume (the pack holds the first rows' items) still crosses off exactly those rows. Stock's code still handles a
-- table argument (a recipe row from the AI's collect action), a pack with a non-entity in it, and a list whose
-- check_off_ingredient was replaced by someone else. Stock and ACE games: ACE replaces
-- neither function (its collect_ingredients run calls stock's _check_off_crafter_pack_ingredients on stock's
-- IngredientList).
-- With the other mod (D.0, 2026-12-12; until then ours stood down in ACE games for the other mod's fix, graded better for the matching,
-- min_stacks and the iconic rule, which ours now has): the other mod's fix (v1335_craft.lua, ACE games) fixes the
-- same bug; ours runs in its place. Ours first (this file applies before the other mod's install): the twin pins both functions,
-- finds ours and skips; the other fixes of that the other mod file pin other functions and stay. The other mod first: the twin holds
-- _check_off_crafter_pack_ingredients over stock's (its pin); ours replaces it and never calls it.
A9.FILES.collect = 'stonehearth/services/server/town/orchestrators/collect_ingredients_orchestrator.lua'
A9.ingredient_pack_match = function()
   local why = a9_off('ingredient_pack_match')
   if why then
      return why
   end
   local IL = a9_require('stonehearth.components.workshop.ingredient_list')
   if not IL then
      return 'IngredientList not found'
   end
   if not same_span(IL.check_off_ingredient, A9.FILES.ingredients, 43, 50) then
      return 'IngredientList:check_off_ingredient is not the stock one (' .. A9.FILES.ingredients .. ':43-50; saw ' ..
             a9_seen(IL.check_off_ingredient) .. ')'
   end
   local CI = a9_require('stonehearth.services.server.town.orchestrators.collect_ingredients_orchestrator')
   if not CI then
      return 'CollectIngredients not found'
   end
   local took_v1342 = PAIRS.holds(CI._check_off_crafter_pack_ingredients, 'v1335_craft.lua')
   if not took_v1342 and not same_span(CI._check_off_crafter_pack_ingredients, A9.FILES.collect, 80, 87) then
      return 'CollectIngredients:_check_off_crafter_pack_ingredients is not the stock one (' .. A9.FILES.collect .. ':80-87; saw ' ..
             a9_seen(CI._check_off_crafter_pack_ingredients) .. ')'
   end
   local forms = a9_require('stonehearth.lib.entity_forms.entity_forms_lib')
   if not forms or type(forms.get_forms) ~= 'function' then
      return 'entity_forms_lib.get_forms not found'
   end
   local function fits(row, item)                 -- the game's pickup rules (see above)
      if type(row) ~= 'table' or not item:is_valid() then
         return false
      end
      local root, iconic = forms.get_forms(item)
      if row.uri ~= nil then                     -- (a row with both a uri and a material: either pickup takes it)
         local same
         if root and iconic then
            same = item == iconic and (item:get_uri() == row.uri or root:get_uri() == row.uri)
         else
            same = item:get_uri() == row.uri
         end
         if same and type(row.min_stacks) == 'number' and row.min_stacks > 0 then
            local stacks = item:get_component('stonehearth:stacks')
            same = stacks ~= nil and stacks:get_stacks() >= row.min_stacks
         end
         if same then
            return true
         end
      end
      if row.material ~= nil then
         if root and iconic then
            if item ~= iconic then
               return false
            end
         elseif (root or iconic) and root ~= item and iconic ~= item then
            return false
         end
         return radiant.entities.is_material(item, row.material) and true or false
      end
      return false
   end
   -- a maximum matching of items to rows, the rows in order (augmenting paths: a row that has an item keeps one);
   -- returns row index -> item index
   local function match(rows, items)
      local fit = {}
      for r, row in ipairs(rows) do
         local l = {}
         for k, it in ipairs(items) do
            if fits(row, it) then
               l[#l + 1] = k
            end
         end
         fit[r] = l
      end
      local row_of_item, item_of_row, seen = {}, {}, nil
      local function augment(r)
         for _, k in ipairs(fit[r]) do
            if not seen[k] then
               seen[k] = true
               if row_of_item[k] == nil or augment(row_of_item[k]) then
                  row_of_item[k], item_of_row[r] = r, k
                  return true
               end
            end
         end
         return false
      end
      for r = 1, #rows do
         if #fit[r] > 0 then
            seen = {}
            augment(r)
         end
      end
      return item_of_row
   end
   local ours_check_off
   -- stock ingredient_list.lua:43-50
   ours_check_off = function(self, new_ingredient)
      if type(new_ingredient) ~= 'table' then                                              -- [stonehearth_expanded]
         local rows = self._remaining_ingredients
         local i = match(rows, { new_ingredient })
         i = next(i)
         if i ~= 1 then              -- stock crosses off the first row for an entity (no material / uri: nil == nil)
            a9_ran('ingredient_pack_match', i and 'a pack item crossed off the recipe row it is, not the first one'
                                            or 'a pack item no recipe row needs crossed off nothing')
         end
         if i then
            table.remove(rows, i)
         end
         return
      end
      for i, ingredient in ipairs(self._remaining_ingredients) do
         if ingredient.material == new_ingredient.material or ingredient.uri == new_ingredient.uri then
            table.remove(self._remaining_ingredients, i)
            return
         end
      end
   end
   IL.check_off_ingredient = ours_check_off
   -- stock collect_ingredients_orchestrator.lua:80-87
   CI._check_off_crafter_pack_ingredients = function(self, ingredient_list)
      local crafting_ingredients = self._crafter:get_component('stonehearth:crafter'):get_crafting_ingredients()
      if crafting_ingredients then
         local items, entities = {}, true                                                  -- [stonehearth_expanded]
         for id, ingredient in pairs(crafting_ingredients) do
            items[#items + 1] = ingredient
            if type(ingredient) == 'table' then
               entities = false
            end
         end
         local rows = ingredient_list._remaining_ingredients
         if not entities or ingredient_list.check_off_ingredient ~= ours_check_off or type(rows) ~= 'table' then
            for _, ingredient in ipairs(items) do                                     -- stock's loop
               ingredient_list:check_off_ingredient(ingredient)
            end
            return
         end
         local gone = {}
         for r in pairs(match(rows, items)) do
            gone[#gone + 1] = r
         end
         table.sort(gone)
         local stock_like = true                 -- stock crosses off the first rows, one per item
         for k, r in ipairs(gone) do
            if r ~= k then
               stock_like = false
            end
         end
         if not stock_like or #gone ~= math.min(#items, #rows) then
            a9_ran('ingredient_pack_match', string.format('%d pack items crossed off %d recipe rows they are (stock: the first %d)',
                  #items, #gone, math.min(#items, #rows)))
         end
         for k = #gone, 1, -1 do
            table.remove(rows, gone[k])
         end
      end
   end
   log('ingredient_pack_match: on (an item already in a crafter\'s pack crosses off the recipe row it really is)'
         .. (took_v1342 and '; another mod loaded first: ours took CollectIngredients:_check_off_crafter_pack_ingredients from its fix (v1335_craft.lua, the same fix)' or ''))
end

-- FIX fixture_ghost_cancel (BEHAVIOUR, needs a play test; the twin, forward only) a building's furniture step
-- (new_fixture_node.lua) asks the town to place each fixture and listens, per ghost, for its placement only
-- (_create_listener :93-95, stonehearth:item_placed_on_structure); the step is done when no fixture waits any more
-- (_on_item_placed :129-143). A ghost the player cancels (or that goes any other way without a placement) never sends
-- that event: the step, and the building, waits forever. Only a load lets go of it (restore :37-61 drops a fixture whose
-- ghost is gone). Now each ghost's destroy is watched too; on the next game loop, if the node still waits for that
-- ghost through the same listener (a placement takes the listener out first, :132, before the ghost is destroyed; a pause
-- or the node's own destroy clear the listeners after destroying their ghosts, :80-87 / :26-34), its fixture is dropped
-- as restore drops it, and the step completes when none is left (as :140-142). ACE replaces only restore
-- (ace_new_fixture_node.lua), which calls _create_listener too: stock and ACE games. Applied at file load (buildings
-- restore their listeners while the save loads). With the other mod (best-of-2): this file loads before the other mod installs, so ours
-- is always first; the other mod's fix (v1516_skip_furniture.lua, a fix of this bug) pins _create_listener and checks all its
-- pins before it writes anything, so it skips as a whole and nothing else of the other mod's goes with it. Ours runs, the other mod's twin
-- is off, in every boot (no other mod stand-down any more).
A9.fixture_ghost_cancel = function()
   if config('fixture_ghost_cancel', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.fixture_ghost_cancel = false; default true)'
   end
   local NFN = a9_require('stonehearth.components.building2.plan.nodes.new_fixture_node')
   if not NFN then
      return 'NewFixtureNode not found'
   end
   if not same_span(NFN._create_listener, A9.FILES.fixture_node, 93, 95) then
      return 'NewFixtureNode:_create_listener is not the stock one (' .. A9.FILES.fixture_node .. ':93-95; saw ' ..
             a9_seen(NFN._create_listener) .. ')'
   end
   if not same_span(NFN._on_item_placed, A9.FILES.fixture_node, 129, 143) then
      return 'NewFixtureNode:_on_item_placed is not the stock one (' .. A9.FILES.fixture_node .. ':129-143; saw ' ..
             a9_seen(NFN._on_item_placed) .. ')'
   end
   if type(radiant.on_game_loop_once) ~= 'function' then
      return 'radiant.on_game_loop_once not found'
   end
   local FIXTURE = 'stonehearth:build2:fixture'                                   -- stock :9
   local errors = 0
   local function let_go(node, ghost_id, placement)
      local listeners, fixtures = node._listeners, node._fixtures
      if type(listeners) ~= 'table' or listeners[ghost_id] ~= placement or type(fixtures) ~= 'table' then
         return                                    -- placed, paused or destroyed: the node let go of it itself
      end
      for id, fixture in pairs(fixtures) do
         if fixture:get(FIXTURE):get_waiting_ghost_id() == ghost_id then
            listeners[ghost_id] = nil
            fixtures[id] = nil                     -- as restore (:52)
            a9_ran('fixture_ghost_cancel', 'a building step let go of a furniture ghost that went without a placement')
            if node:empty() then                   -- as _on_item_placed (:140-142)
               radiant.events.trigger_async(node, 'stonehearth:build2:plan:node_complete')
            end
            return
         end
      end
   end
   -- stock 93-95
   NFN._create_listener = function(self, ghost)
      local placement = radiant.events.listen_once(ghost, 'stonehearth:item_placed_on_structure', self, self._on_item_placed)
      local ghost_id = ghost:get_id()                                                       -- [stonehearth_expanded]
      radiant.events.listen_once(ghost, 'radiant:entity:pre_destroy', function()
            radiant.on_game_loop_once('stonehearth_expanded fixture_ghost_cancel', function()
                  local ok, err = pcall(let_go, self, ghost_id, placement)
                  if not ok then
                     errors = errors + 1
                     if errors <= 5 then
                        log('fixture_ghost_cancel: error (the node waits, as stock): ' .. tostring(err))
                     end
                  end
               end)
         end)
      return placement
   end
   log('fixture_ghost_cancel: on (a building step lets go of a furniture ghost that is gone without a placement)')
end

-- FIX sales_shelf_root_quality (BEHAVIOUR, economy, needs a play test; the twin stock half; games without ACE) the sales shelf
-- sells to travelers (player_market_stall_component.lua:93-127 sell_next_items) and prices each item with
-- radiant.entities.get_item_quality(entity) (:116). The shelf holds furniture and other placeable items in their packed
-- (iconic) form, but a crafted item's quality is set on its full-sized (root) form only (crafter_component.lua:208-212):
-- a masterwork chair sells at the normal price. Now the higher quality of the item and its root form (never lower than
-- stock's); everything else is stock's function line for line. ACE replaces sell_next_items (its half:
-- ACE 0.9.6.23 fixed it there itself; our ACE half, PATCH 158, was removed in 1.1).
A9.sales_shelf_root_quality = function()
   local why = a9_off('sales_shelf_root_quality')
   if why then
      return why
   end
   if rawget(_G, 'stonehearth_ace') ~= nil then
      return 'ACE is installed (ACE replaces PlayerMarketStall:sell_next_items; ACE 0.9.6.23 prices with the root form quality itself)'
   end
   local MSC = a9_require('stonehearth.components.player_market_stall.player_market_stall_component')
   if not MSC then
      return 'PlayerMarketStall not found'
   end
   local twin_why = PAIRS.pair('sales_shelf_root_quality', MSC.sell_next_items)
   if twin_why then
      return twin_why
   end
   if not same_span(MSC.sell_next_items, A9.FILES.stall, 93, 127) then
      return 'PlayerMarketStall:sell_next_items is not the stock one (' .. A9.FILES.stall .. ':93-127; saw ' ..
             a9_seen(MSC.sell_next_items) .. ')'
   end
   local forms = a9_require('stonehearth.lib.entity_forms.entity_forms_lib')
   if not forms or type(forms.get_root_entity) ~= 'function' then
      return 'entity_forms_lib.get_root_entity not found'
   end
   local function quality_of(entity)               -- the item's quality, or its root form's if higher
      local quality = radiant.entities.get_item_quality(entity)
      local okg, root = pcall(forms.get_root_entity, entity)
      if okg and root ~= nil and root ~= entity and root:is_valid() then
         local root_quality = radiant.entities.get_item_quality(root)
         if type(root_quality) == 'number' and type(quality) == 'number' and root_quality > quality then
            a9_ran('sales_shelf_root_quality', 'a packed item was priced with its full-sized form\'s quality')
            return root_quality
         end
      end
      return quality
   end
   -- stock 93-127
   MSC.sell_next_items = function(self, max_quantity)
      local storage = self._entity:get_component('stonehearth:storage')

      local item_list = {}
      local item_count = 0
      for id, item in pairs(storage:get_items()) do
         item_count = item_count + 1
         item_list[item_count] = item

         if item_count >= max_quantity then
            break
         end
      end

      if item_count <= 0 then
         return false
      end

      local player_id = radiant.entities.get_player_id(self._entity)
      local from_inventory = stonehearth.inventory:get_inventory(player_id)

      for _, entity in ipairs(item_list) do
         local item_catalog_data = stonehearth.catalog.get_catalog_data(stonehearth.catalog, entity:get_uri())
         local quality = quality_of(entity)                         -- [stonehearth_expanded] stock: get_item_quality(entity)
         local item_cost = radiant.entities.apply_item_quality_bonus('net_worth', item_catalog_data.net_worth, quality)

         from_inventory:remove_item(entity:get_id())
         from_inventory:add_gold(item_cost)
         radiant.effects.run_effect(self._entity, 'stonehearth:effects:poof_sell_effect:small')
         radiant.entities.destroy_entity(entity)
      end

      stonehearth.ai:reconsider_entity(self._entity, 'purchased item was removed from storage')
      return true
   end
   log('sales_shelf_root_quality: on (the sales shelf prices a packed item with its full-sized form\'s quality)')
end

-- teleport_cooldown_alarm and fixture_ghost_cancel apply right here, at load (see their sections); reported with the others
do
   local ok, why = pcall(A9.teleport_cooldown_alarm)
   A9.teleport_result = (not ok and ('error: ' .. tostring(why))) or why
   ok, why = pcall(A9.fixture_ghost_cancel)
   A9.fixture_result = (not ok and ('error: ' .. tostring(why))) or why
end
stonehearth_expanded_bugfix._fix_fixture_ghost_cancel = function()
   return A9.fixture_result
end
stonehearth_expanded_bugfix._fix_teleport_cooldown_alarm = function()
   return A9.teleport_result
end
for _, name in ipairs({ 'remove_children_gone', 'storage_filter_dead_item', 'cancel_rescue_task', 'combat_shuffle_offworld',
                        'join_combat_offworld', 'water_top_layer_height', 'reembark_reject_once', 'sleep_alarm_sweep',
                        'calendar_whole_units', 'ladder_builder_requests', 'hostility_memo_dead', 'trade_release_once',
                        'trade_empty_request', 'harvest_crop_gone', 'ingredient_pack_match', 'sales_shelf_root_quality' }) do
   stonehearth_expanded_bugfix['_fix_' .. name] = A9[name]
end
end)()

-- FIX party_spot_fallback (on by default, GAMEPLAY: party move orders; Public release 1.0 item 18 follow-up, "fighters
-- ignore move orders in late-game towns"; user yes 2026-12-04: "get started on the party formation fallback") ----------
-- A party move order (stock combat_server_commands_service.lua move_party_to_target_location 653-658 -> _issue_party_event
-- 707-716) gives each member its own spot in _issue_individual_party_command (718-735): PartyComponent:
-- get_desired_member_location (party_component.lua:200-205) = the party's spot + the member's formation offset, cut back
-- to where a direct path from the party's spot ends (:731), handed straight to _issue_move_event (351-367, :732): the
-- member's order task 'stonehearth:goto_location_ignoring_threats' to that spot, and the saved target by which
-- check_command_complete (564-648) sees it arrive (within 1.5 blocks). The order's run (run_to_location_action.lua: a
-- proxy at the spot whose destination and adjacent region are that one cell, then run_to_entity) waits in
-- WaitUntilReachable (wait_until_reachable.lua:12-28) until _radiant.sim.topology.are_connected(unit, proxy); until then
-- the member does its other work. In the item 18 verify run (runs\_kite\20261204_132311, order_hold on) 8 of a party's 10
-- members got a formation spot the topology did not connect to them, and 2 of 10 came to the town centre.
-- Now, when stock hands a member such a spot, the member is asked the order's own question first: are_connected(member,
-- a proxy at the spot made as RunToLocation makes it: destination and adjacent region the origin cell, run_to_location_
-- action.lua:20-33; placed with add_child at the exact point, create_entity_action.lua:56-64). Connected, or the spot is
-- the party's spot itself (the patrol lead): stock's spot. Not connected: the same question for the party's own spot (the
-- point the player clicked, where stock sends the patrol lead); connected -> the member's order goes there instead (its
-- task, saved target and arrival check all use it), so it comes. Neither connected (the member on a ladder or in a bed,
-- or both spots cut off from it): stock's spot, the order waits as stock. A check that fails: stock's spot.
-- The engine's answer (decompile: the binding calls_topology_e9f6d0 -> topology_b037f0): from the unit's grid location to
-- each cell of the proxy's adjacent region the unit can stand on (navgrid_652850: the region clipped by its nav filter),
-- non-strict: a cell without a nav subspace never connects, two coloured subspaces connect when their colours match, and
-- a colouring still queued counts as connected. So "not connected" is the topology's definite answer at that moment, the
-- one the order's wait gets right after. (The point form are_connected(unit, Point3) skips the clip: not used here.
-- Stock's proxy cache, create_entity_action.lua:39-50, reuses proxies without applying the options again, so an order
-- now and then gets one a stop_when_adjacent run made, whose region is the cells around the spot; the question asked
-- here is the one RunToLocation means to ask for a move order.)
-- When: every time stock picks a member's spot for a party move order: the order itself, a member who joins while it
-- stands (apply_party_commands_to_entity 738-756), a member whose individual order ended or was cancelled (stock gives the
-- party order back, :636-645, :814-820), ACE giving it back when the member's job is enabled again. A loaded game issues
-- the saved target again as it is (:91-106; stock does not recompute formation spots either). Only party MOVE orders
-- ('stonehearth:move_party_unit_to_location'); party attack-move / hold / attack orders, individual orders, formation
-- walks and the combat leash keep stock's spots.
-- How the two calls are tied: the wrapper of get_desired_member_location keeps its last result (member, the party's spot,
-- the spot object); the wrapper of _issue_move_event checks a party move order only when its unit and target are those
-- very objects (rawequal), which stock's :731-732 hand straight on. ACE's _issue_individual_party_command (its job
-- gate, ace_combat_server_commands_service.lua:28-40) calls stock's, whichever is mixed in first; ACE itself replaces
-- neither wrapped function (its get_formation_offset gives other offsets: used as they are). Stock and ACE games.
-- Shared with stonehearth_expanded_ace PATCH 38 follow_attack_order, which wraps _issue_move_event too (it re-checks the
-- unit's target after an attack order). The two applies follow different required_loaded events, so either may come
-- first; until 2026-12-04 each wanted stock's function in the slot and the second stood down (in the game log of an ACE
-- save, follow_attack_order: NOT applied). Now they stack in either order: the first of ours records stock's function
-- and its own wrapper on the class (CombatServerCommandsService._stonehearth_expanded_issue_move_event = { stock = fn,
-- ours = { [wrapper] = name } }), each checks the recorded stock function (else the slot) by its span and that the slot holds it or one of
-- our recorded wrappers (anything else: stands down), then calls what was in the slot: stock <- first <- second. The
-- wrappers touch different orders (this one party move orders, before stock; PATCH 38 attack orders, after it).
-- Off: mods.stonehearth_expanded_bugfix.party_spot_fallback = false.
;(function()   -- (a function of its own: the main chunk has no room left for more active locals, at most 200)
local PSF = { PARTY_FILE = 'stonehearth/components/party/party_component.lua', MOVE = 'stonehearth:move_party_unit_to_location',
              PARTY = 'party', PROXY_URI = 'stonehearth:object:transient', LOG_FIRST = 20, LOG_EVERY = 50, ERR_LOGS = 5,
              ISSUE_MOVE_SHARED = '_stonehearth_expanded_issue_move_event',   -- (the same key in stonehearth_expanded_ace PATCH 38)
              n = { checked = 0, kept = 0, fallback = 0, neither = 0, same = 0, errors = 0 } }
PSF.report = function() end
stonehearth_expanded_bugfix._party_spot_fallback = PSF                              -- (offline test)

local function psf_error(err)
   PSF.n.errors = PSF.n.errors + 1
   if PSF.n.errors <= PSF.ERR_LOGS then
      log('party_spot_fallback: the check failed (' .. tostring(err) .. '); the member keeps stock\'s spot')
   end
end

local function psf_note(kind, msg)
   local c = PSF.n[kind]
   if c <= PSF.LOG_FIRST or c % PSF.LOG_EVERY == 0 then
      log(string.format('party_spot_fallback: %s (%d times)', msg, c))
   end
end

-- the order's own question about spot p: wait_until_reachable.lua:13 on a proxy placed as create_entity_action.lua:64
local function psf_connected(entity, proxy, p)
   radiant.entities.add_child(radiant._root_entity, proxy, p)
   return _radiant.sim.topology.are_connected(entity, proxy) and true or false
end

-- the spot of a member's party move order: stock's, or the party's own when stock's is not connected to the member and
-- the party's is
function PSF.choose(entity, spot, party_spot)
   local n = PSF.n
   if spot == party_spot then
      n.same = n.same + 1
      return spot
   end
   n.checked = n.checked + 1
   local proxy
   local ok, verdict = pcall(function()
      proxy = radiant.entities.create_entity(PSF.PROXY_URI, { debug_text = 'stonehearth_expanded party_spot_fallback',
            destination_region = PSF.origin, adjacent_region = PSF.origin })
      if psf_connected(entity, proxy, spot) then
         return 'kept'
      elseif psf_connected(entity, proxy, party_spot) then
         return 'fallback'
      end
      return 'neither'
   end)
   if proxy ~= nil then
      pcall(radiant.entities.destroy_entity, proxy)
   end
   if not ok then
      psf_error(verdict)
      PSF.report()
      return spot
   end
   n[verdict] = n[verdict] + 1
   if verdict == 'fallback' then
      psf_note('fallback', string.format('%s: its formation spot %s is not connected to it (topology), the party\'s own spot %s is: its order goes there',
            tostring(entity), tostring(spot), tostring(party_spot)))
      PSF.report()
      return _radiant.csg.Point3(party_spot.x, party_spot.y, party_spot.z)
   elseif verdict == 'neither' then
      local okl, here = pcall(radiant.entities.get_world_grid_location, entity)
      psf_note('neither', string.format('%s at %s: neither its formation spot %s nor the party\'s spot %s is connected to it (topology): stock\'s spot, the order waits as stock',
            tostring(entity), okl and tostring(here) or '?', tostring(spot), tostring(party_spot)))
   end
   PSF.report()
   return spot
end

stonehearth_expanded_bugfix._fix_party_spot_fallback = function()
   if config('party_spot_fallback', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.party_spot_fallback = false; default true)'
   end
   local okp, PC = pcall(radiant.mods.require, 'stonehearth.components.party.party_component')
   if not okp or type(PC) ~= 'table' then
      return 'PartyComponent not found'
   end
   local okc, CSC = pcall(radiant.mods.require, 'stonehearth.services.server.combat_server_commands.combat_server_commands_service')
   if not okc or type(CSC) ~= 'table' then
      return 'CombatServerCommandsService not found'
   end
   if not same_span(PC.get_desired_member_location, PSF.PARTY_FILE, 200, 205) then
      return 'PartyComponent:get_desired_member_location is not the stock one (' .. PSF.PARTY_FILE .. ':200-205)'
   end
   -- stock's function: the one recorded by stonehearth_expanded_ace PATCH 38 when it wrapped first, else the slot's
   local shared = rawget(CSC, PSF.ISSUE_MOVE_SHARED)
   if shared ~= nil and (type(shared) ~= 'table' or type(shared.ours) ~= 'table') then
      return 'CombatServerCommandsService.' .. PSF.ISSUE_MOVE_SHARED .. ' is not our record ({ stock, ours })'
   end
   local prev_move = CSC._issue_move_event
   if not same_span(shared and shared.stock or prev_move, COMBAT_ORDERS_FILE, 351, 367) then
      return 'CombatServerCommandsService:_issue_move_event is not the stock one (' .. COMBAT_ORDERS_FILE .. ':351-367)'
   end
   if shared and prev_move ~= shared.stock and shared.ours[prev_move] == nil then
      return 'CombatServerCommandsService:_issue_move_event was replaced over the stock one by something other than stonehearth_expanded_ace PATCH 38'
   end
   local okt, are_connected = pcall(function() return _radiant.sim.topology.are_connected end)
   if not okt or type(are_connected) ~= 'function' then
      return '_radiant.sim.topology.are_connected not found'
   end
   local okr, origin = pcall(function()                     -- RunToLocation's own (run_to_location_action.lua:20-23)
      local r = _radiant.sim.alloc_region3()
      r:modify(function(cursor)
            cursor:add_point(_radiant.csg.Point3.zero)
         end)
      return r
   end)
   if not okr or origin == nil then
      return 'the one-cell region could not be made (' .. tostring(origin) .. ')'
   end
   PSF.origin = origin
   local stock_spot, stock_move = PC.get_desired_member_location, prev_move   -- (stock_move: stock's, or PATCH 38's wrapper of it)
   PC.get_desired_member_location = function(self, party_location, member, ...)
      local spot = stock_spot(self, party_location, member, ...)
      PSF.member, PSF.party_spot, PSF.spot = member, party_location, spot
      return spot
   end
   CSC._issue_move_event = function(self, entity, target, move_type, command_type, party, ...)
      local member, party_spot, spot = PSF.member, PSF.party_spot, PSF.spot
      PSF.member, PSF.party_spot, PSF.spot = nil, nil, nil
      if command_type == PSF.PARTY and move_type == PSF.MOVE and party ~= nil and target ~= nil and party_spot ~= nil
            and rawequal(target, spot) and rawequal(entity, member) then
         local okd, chosen = pcall(PSF.choose, entity, target, party_spot)
         if not okd then
            psf_error(chosen)
         elseif chosen ~= nil then
            target = chosen
         end
      end
      return stock_move(self, entity, target, move_type, command_type, party, ...)
   end
   shared = shared or { stock = prev_move, ours = {} }
   shared.ours[CSC._issue_move_event] = 'party_spot_fallback'
   CSC[PSF.ISSUE_MOVE_SHARED] = shared
   PSF.fns = { spot = PC.get_desired_member_location, move = CSC._issue_move_event }   -- (offline test)
   PSF.on = true
   PSF.report = every_minute('party_spot_fallback', function()
      local n = PSF.n
      return string.format('%d party move spots checked: %d connected (stock\'s spot), %d not connected -> the party\'s own spot, %d neither connected (stock\'s spot, the order waits as stock), %d check errors; %d were the party\'s spot itself',
            n.checked, n.kept, n.fallback, n.neither, n.errors, n.same)
   end)
   log('party_spot_fallback: on (a party member whose formation spot for a move order is not connected to it goes to the party\'s own spot when that one is)')
end
end)()

-- PROBE topo_probe (diagnostic, logging only; OFF by default, opt-in: mods.stonehearth_expanded_bugfix.topo_probe = true;
-- Public release 1.0 item 18, "fighters ignore move orders in late-game towns"; docs\release_1.1_plan.md) ---------------
-- Asks why the topology says a unit's order spot is not connected to it: really cut off, or a stale / wrong colouring?
-- When: stock WaitUntilReachable (wait_until_reachable.lua:12-28, or combat_order_probe_reach's wrapper of it) starts
--   waiting because the unit's current order spot (its _tasks_by_entity target, the test combat_order_probe uses) is not
--   connected (stock set self._guard); and TP.check_orders() (the kite test's -TopoProbe) for every unit with an order
--   spot the order's own question (are_connected(unit, proxy at the spot)) says no to. At most 2 probes at a time, 6
--   queued, a unit at most once per 120 real s, NPC units at most 4 per 5 min.
-- Per unit, spread over game loops (at most about 4 ms and 1500 engine calls a loop):
--   1. the answers when it starts: the unit's cell U and the spot S each classed (no nav subspace / uncoloured /
--      coloured: the point form are_connected and are_strictly_connected of the cell with itself), are_connected(U, S),
--      the strict form, and the order's own question again (connected by now: the probe ends there; the wait only asks
--      again on the next topology-processed signal).
--   2. an A* from the unit to the spot (a pathfinder of its own on the same graph and cost bound as the order's, at
--      most 25 real s): solved (time, length; the walked path is bisected for a step whose two cells the topology
--      colours apart), exhausted (time) or no answer.
--   3. a straight line U -> S: every 2 blocks or more (at most 200 columns) the cells the unit can stand on within the
--      y range of both ends +-4, each connected to U, to S, to both (uncoloured), to neither; a run-length string.
--   4. a walk from both ends over cells the unit can stand on (4 directions with a step of -1 / 0 / +1 block, and
--      straight up / down for ladders), greedy towards the other end, at most 12000 cells a side and 30 real s: met
--      (a walk exists; bisected as the A* path), or a side enclosed (all its cells seen: count, box, the doors / locked
--      doors / ladders in that box).
--   Verdict: unit / spot off the nav grid (no subspace at its cell), spot not standable for the unit (the order's
--   question clips it away), REACHABLE (the A* solved: a topology artefact), WALKABLE (the walk met but the A* did
--   not: a door or guard only the A* sees, or its cost bound), CUT OFF (a side enclosed, no A* path), connected by the
--   probe start, INCONCLUSIVE. One line per probe (the first 30, then every 10th), a summary every 5 min (plus
--   TP.report()) with the topology-processed signal's count and longest gap.
-- Side effects: the probe's own pathfinder and proxy, destroyed when it ends; a point question about an uncoloured
-- subspace queues its colouring, as any are_connected does. No decision changes: stock's wait runs as it is.
;(function()   -- (a function of its own: the main chunk has no room left for more active locals, at most 200)
local TP = { FILE = 'stonehearth/ai/actions/wait_until_reachable.lua', PROXY_URI = 'stonehearth:object:transient',
             MAX_RUNNING = 2, MAX_QUEUE = 6, COOLDOWN_S = 120, NPC_PER_WINDOW = 4, TICK_MS = 4, TICK_CALLS = 1500,
             WALK_CAP = 12000, WALK_S = 30, ASTAR_S = 25, LINE_STEP = 2, LINE_PAD = 4, LINE_COLUMNS = 200, LINE_RUNS = 16,
             LOG_FIRST = 30, LOG_EVERY = 10, REPORT_S = 300, BOX_MAX = 400000, BOX_PAD = 2, ERR_LOGS = 5,
             queue = {}, running = {}, last_probe = {}, seq = 0, errors = 0, npc_since = nil, npc_count = 0, on = false,
             calls_left = 0, since_clock = 0, slice_end = 0, heart = { calls = 0, win_calls = 0, last = nil, max_gap = 0 } }
stonehearth_expanded_bugfix._topo_probe = TP                                        -- (offline test; the kite test)
local TP_VERDICTS = { 'unit_off_grid', 'spot_off_grid', 'spot_unstandable', 'reachable', 'walkable', 'cut_off', 'connected_now', 'inconclusive', 'gone', 'error' }
local TP_LABEL = { unit_off_grid = 'UNIT OFF THE NAV GRID (no subspace at its cell)', spot_off_grid = 'SPOT OFF THE NAV GRID (no subspace at the spot)',
                   spot_unstandable = 'SPOT NOT STANDABLE for the unit (the order\'s question keeps only spot cells it can stand on: none)',
                   reachable = 'REACHABLE (the A* found a path: a topology artefact)',
                   walkable = 'WALKABLE (the walk met, the A* found no path: a door / guard only the A* sees, or its cost bound)',
                   cut_off = 'CUT OFF (a side is enclosed and the A* found no path)', connected_now = 'CONNECTED BY THE PROBE START (the wait asks again only on the next topology-processed signal)',
                   inconclusive = 'INCONCLUSIVE', gone = 'unit gone', error = 'probe error' }
-- unit cell steps of the walk: the A* graph's (4 directions, -1 / 0 / +1 block; ladders: straight up / down)
local TP_STEPS = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 1, 1, 0 }, { -1, 1, 0 }, { 0, 1, 1 }, { 0, 1, -1 },
                   { 1, -1, 0 }, { -1, -1, 0 }, { 0, -1, 1 }, { 0, -1, -1 }, { 0, 1, 0 }, { 0, -1, 0 } }

local function tp_new()
   local c = { events = 0, probes = 0, cooldown = 0, npc_cap = 0, queue_full = 0, dup = 0 }
   for _, v in ipairs(TP_VERDICTS) do c[v] = 0 end
   return c
end
TP.win = tp_new()
local function tp_error(err)
   TP.errors = TP.errors + 1
   if TP.errors <= TP.ERR_LOGS then log('topo_probe: probe error (the game is unaffected): ' .. tostring(err)) end
end
local function tp_clock()                                 -- ms; _host's clock moves within a game loop, radiant's does not
   local host = rawget(_G, '_host')
   if host ~= nil then return host:get_realtime() * 1000 end
   return radiant.get_realtime() * 1000
end
local function tp_spend(n)                                -- false once this game loop's share is used up
   TP.calls_left = TP.calls_left - n
   if TP.calls_left <= 0 then return false end
   TP.since_clock = TP.since_clock + n
   if TP.since_clock >= 64 then
      TP.since_clock = 0
      if tp_clock() >= TP.slice_end then
         TP.calls_left = 0
         return false
      end
   end
   return true
end
local function tp_key(x, y, z) return ((x + 8192) * 16384 + (z + 8192)) * 1024 + (y + 512) end
local function tp_unkey(k)
   local y = k % 1024
   local t = (k - y) / 1024
   local z = t % 16384
   return (t - z) / 16384 - 8192, y - 512, z - 8192
end
local function tp_pt(p) return string.format('(%d,%d,%d)', p.x, p.y, p.z) end
local function tp_yes(b) return b and 'yes' or 'no' end
-- a cell's nav state: point-form are_connected of the cell with itself is false only without a subspace there; the
-- strict form is false for an uncoloured one too
local function tp_class(p)
   local topo = _radiant.sim.topology
   if not topo.are_connected(p, p, 0) then return 'no_subspace' end
   if topo.are_strictly_connected(p, p, 0) then return 'coloured' end
   return 'uncoloured'
end
-- the unit's current order: its spot (a Point3) and kind, else nil
local function tp_order(entity)
   local svc = rawget(stonehearth, 'combat_server_commands')
   local tasks = svc and svc._tasks_by_entity
   local rec = entity and tasks and tasks[entity:get_id()]
   local data = rec and rec.data
   local target = data and data.target
   if target == nil or not radiant.util.is_a(target, TP.Point3) then
      return nil
   end
   return target, tostring(data.command_type) .. ' (' .. (data.party and 'party' or 'individual') .. ')'
end

local function tp_enqueue(unit, spot, kind, why)
   local id = unit:get_id()
   local now = radiant.get_realtime()
   local w = TP.win
   for _, list in ipairs({ TP.running, TP.queue }) do
      for _, j in ipairs(list) do
         if j.id == id then
            w.dup = w.dup + 1
            return false
         end
      end
   end
   local last = TP.last_probe[id]
   if last ~= nil and now - last < TP.COOLDOWN_S then
      w.cooldown = w.cooldown + 1
      return false
   end
   if #TP.queue >= TP.MAX_QUEUE then
      w.queue_full = w.queue_full + 1
      return false
   end
   local okn, npc = pcall(function() return stonehearth.player:is_npc(unit) end)
   npc = okn and npc == true
   if npc then
      if TP.npc_since == nil or now - TP.npc_since >= TP.REPORT_S then
         TP.npc_since, TP.npc_count = now, 0
      end
      if TP.npc_count >= TP.NPC_PER_WINDOW then
         w.npc_cap = w.npc_cap + 1
         return false
      end
      TP.npc_count = TP.npc_count + 1
   end
   TP.last_probe[id] = now
   TP.queue[#TP.queue + 1] = { unit = unit, id = id, spot = TP.Point3(spot.x, spot.y, spot.z), kind = kind, why = why, npc = npc }
   if TP.loop == nil then
      TP.loop = radiant.on_game_loop('stonehearth_expanded_bugfix topo_probe', TP.on_loop)
   end
   return true
end

local function tp_solved(job, path)
   if job.astar == nil and not job.closed then
      job.astar, job.astar_ms = 'solved', tp_clock() - job.t_astar
      job.path_len = path:get_path_length()
      job.path = path:get_points()
   end
end
local function tp_exhausted(job)
   if job.astar == nil and not job.closed then
      job.astar, job.astar_ms = 'exhausted', tp_clock() - job.t_astar
   end
end

-- 1. the answers, the proxy, the A*
local function tp_begin(job)
   local unit, S = job.unit, job.spot
   local topo = _radiant.sim.topology
   local here = radiant.entities.get_world_grid_location(unit)
   if here == nil then
      job.verdict, job.stage = 'gone', 'done'
      return
   end
   local U = TP.Point3(here.x, here.y, here.z)
   job.U, job.t0 = U, radiant.get_realtime()
   job.cls_u, job.cls_s = tp_class(U), tp_class(S)
   job.conn, job.strict = topo.are_connected(U, S, 0) and true or false, topo.are_strictly_connected(U, S, 0) and true or false
   job.stand_u, job.stand_s = radiant.terrain.is_standable(unit, U) and true or false, radiant.terrain.is_standable(unit, S) and true or false
   local ai = unit:get_component('stonehearth:ai')
   job.status = ai and ai.get_status_text_key and ai:get_status_text_key()
   job.proxy = radiant.entities.create_entity(TP.PROXY_URI, { debug_text = 'stonehearth_expanded topo_probe',
         destination_region = TP.origin, adjacent_region = TP.origin })
   radiant.entities.add_child(radiant._root_entity, job.proxy, S)
   job.order_form = topo.are_connected(unit, job.proxy) and true or false
   if job.order_form then
      job.verdict, job.stage = 'connected_now', 'done'
      return
   end
   job.t_astar = tp_clock()
   local pf = _radiant.sim.create_astar_path_finder(unit, 'stonehearth_expanded topo_probe')
   job.pf = pf
   pf:set_source(U)
   pf:set_solved_cb(function(path)
         local ok, err = pcall(tp_solved, job, path)
         if not ok then tp_error(err) end
         return true
      end)
   pf:set_search_exhausted_cb(function()
         local ok, err = pcall(tp_exhausted, job)
         if not ok then tp_error(err) end
      end)
   pf:add_destination(job.proxy)
   pf:start()
   job.stage = 'line'
end

-- 3. the straight line U -> S
local function tp_line(job)
   local L = job.line
   local U, S = job.U, job.spot
   if L == nil then
      local len = math.max(math.abs(S.x - U.x), math.abs(S.z - U.z))
      local step = math.max(TP.LINE_STEP, math.ceil(len / TP.LINE_COLUMNS))
      L = { c = 0, n = math.max(1, math.floor(len / step)), step = step, runs = {},
            ylo = math.min(U.y, S.y) - TP.LINE_PAD, yhi = math.max(U.y, S.y) + TP.LINE_PAD }
      job.line = L
   end
   local unit, P, topo = job.unit, TP.scratch, _radiant.sim.topology
   while L.c <= L.n do
      if not tp_spend(L.yhi - L.ylo + 1) then
         return
      end
      local t = L.c / L.n
      local x, z = math.floor(U.x + (S.x - U.x) * t + 0.5), math.floor(U.z + (S.z - U.z) * t + 0.5)
      local fu, fs, fx, asked = false, false, false, 0
      for y = L.ylo, L.yhi do
         P.x, P.y, P.z = x, y, z
         if radiant.terrain.is_standable(unit, P) then
            local cu, cs = topo.are_connected(U, P, 0), topo.are_connected(S, P, 0)
            asked = asked + 2
            if cu then fu = true end
            if cs then fs = true end
            if not cu and not cs then fx = true end
         end
      end
      TP.calls_left = TP.calls_left - asked
      local mark = (fu and fs) and 'b' or fu and 'u' or fs and 's' or fx and 'x' or '.'
      local last = L.runs[#L.runs]
      if last ~= nil and last.m == mark then
         last.n = last.n + 1
      else
         L.runs[#L.runs + 1] = { m = mark, n = 1, x = x, z = z }
      end
      L.c = L.c + 1
   end
   job.stage = 'walk'
end

-- 4. the walk from both ends (greedy best-first: a binary heap on the distance to the other end)
local function tp_side(from, to)
   local k = tp_key(from.x, from.y, from.z)
   return { seen = { [k] = 0 }, hk = { k }, hp = { 0 }, size = 1, count = 1, tx = to.x, ty = to.y, tz = to.z, state = 'open',
            x0 = from.x, x1 = from.x, y0 = from.y, y1 = from.y, z0 = from.z, z1 = from.z }
end
local function tp_push(s, k, pri)
   local hk, hp = s.hk, s.hp
   local i = s.size + 1
   s.size = i
   while i > 1 do
      local up = math.floor(i / 2)
      if hp[up] <= pri then break end
      hk[i], hp[i] = hk[up], hp[up]
      i = up
   end
   hk[i], hp[i] = k, pri
end
local function tp_pop(s)
   local hk, hp = s.hk, s.hp
   local top, n = hk[1], s.size
   local k, pri = hk[n], hp[n]
   hk[n], hp[n] = nil, nil
   n = n - 1
   s.size = n
   if n > 0 then
      local i = 1
      while true do
         local c = i * 2
         if c > n then break end
         if c < n and hp[c + 1] < hp[c] then c = c + 1 end
         if hp[c] >= pri then break end
         hk[i], hp[i] = hk[c], hp[c]
         i = c
      end
      hk[i], hp[i] = k, pri
   end
   return top
end
local function tp_expand(unit, s, other)                  -- one cell of side s; the key where it meets the other side, else nil
   local k = tp_pop(s)
   local x, y, z = tp_unkey(k)
   local P, seen, oseen = TP.scratch, s.seen, other.seen
   for i = 1, #TP_STEPS do
      local d = TP_STEPS[i]
      local nx, ny, nz = x + d[1], y + d[2], z + d[3]
      local nk = tp_key(nx, ny, nz)
      if seen[nk] == nil then
         P.x, P.y, P.z = nx, ny, nz
         if radiant.terrain.is_standable(unit, P) then
            seen[nk] = k
            s.count = s.count + 1
            if nx < s.x0 then s.x0 = nx elseif nx > s.x1 then s.x1 = nx end
            if ny < s.y0 then s.y0 = ny elseif ny > s.y1 then s.y1 = ny end
            if nz < s.z0 then s.z0 = nz elseif nz > s.z1 then s.z1 = nz end
            if oseen[nk] ~= nil then
               return nk
            end
            tp_push(s, nk, math.abs(nx - s.tx) + math.abs(ny - s.ty) + math.abs(nz - s.tz))
         end
      end
   end
   return nil
end
local function tp_walk(job)
   local Wk = job.walk
   if Wk == nil then
      Wk = { a = tp_side(job.U, job.spot), b = tp_side(job.spot, job.U), turn = false, t0 = radiant.get_realtime() }
      job.walk = Wk
      if Wk.a.seen[tp_key(job.spot.x, job.spot.y, job.spot.z)] ~= nil then
         Wk.met = tp_key(job.spot.x, job.spot.y, job.spot.z)
      end
   end
   while Wk.met == nil do
      if Wk.a.state == 'enclosed' or Wk.b.state == 'enclosed' or (Wk.a.state ~= 'open' and Wk.b.state ~= 'open') then
         break
      end
      if radiant.get_realtime() - Wk.t0 > TP.WALK_S then
         if Wk.a.state == 'open' then Wk.a.state = 'time' end
         if Wk.b.state == 'open' then Wk.b.state = 'time' end
         break
      end
      Wk.turn = not Wk.turn
      local s, o = Wk.a, Wk.b
      if not Wk.turn then s, o = Wk.b, Wk.a end
      if s.state == 'open' then
         if s.size == 0 then
            s.state = 'enclosed'
         elseif s.count >= TP.WALK_CAP then
            s.state = 'cap'
         else
            if not tp_spend(#TP_STEPS) then
               return
            end
            Wk.met = tp_expand(job.unit, s, o)
         end
      end
   end
   job.stage = 'wait'
end

-- a step of a walk from U's side (cells 1..n, get(i) its i-th cell) whose two cells the topology colours apart
local function tp_bisect(U, n, get)
   local topo = _radiant.sim.topology
   if n < 2 then return 'too short to bisect' end
   if not topo.are_connected(U, get(1), 0) then return 'its first cell is not connected to the unit cell' end
   if topo.are_connected(U, get(n), 0) then return 'its last cell is connected to the unit cell now (the topology caught up)' end
   local lo, hi = 1, n
   while hi - lo > 1 do
      local mid = math.floor((lo + hi) / 2)
      if topo.are_connected(U, get(mid), 0) then lo = mid else hi = mid end
   end
   local a, b = get(lo), get(hi)
   return string.format('step %d of %d, %s -> %s, crosses colours (cells %s / %s, the topology connects them: %s)', lo, n, tp_pt(a), tp_pt(b),
         tp_class(a), tp_class(b), tp_yes(topo.are_connected(a, b, 0)))
end
local function tp_walk_cells(Wk)                          -- the walk's keys from U to S through the meeting cell
   local back, list = {}, {}
   local k = Wk.met
   while k ~= nil and k ~= 0 do
      back[#back + 1] = k
      k = Wk.a.seen[k]
   end
   for i = #back, 1, -1 do list[#list + 1] = back[i] end
   k = Wk.b.seen[Wk.met]
   while k ~= nil and k ~= 0 do
      list[#list + 1] = k
      k = Wk.b.seen[k]
   end
   return list
end
local function tp_box(s)                                  -- doors / locked doors / ladders in a side's box
   local pad = TP.BOX_PAD
   local x0, y0, z0, x1, y1, z1 = s.x0 - pad, s.y0 - pad, s.z0 - pad, s.x1 + pad + 1, s.y1 + pad + 1, s.z1 + pad + 1
   if (x1 - x0) * (y1 - y0) * (z1 - z0) > TP.BOX_MAX then
      return 'box too big to list doors'
   end
   local cube = _radiant.csg.Cube3(TP.Point3(x0, y0, z0), TP.Point3(x1, y1, z1))
   local doors, locked, ladders = 0, 0, 0
   for _, e in pairs(radiant.terrain.get_entities_in_cube(cube) or {}) do
      local door = e:get_component('stonehearth:door')
      if door ~= nil then
         doors = doors + 1
         if door.is_lockable and door:is_lockable() and door.is_locked and door:is_locked() then locked = locked + 1 end
      end
      if e:get_component('stonehearth:ladder') ~= nil then ladders = ladders + 1 end
   end
   return string.format('doors %d (locked %d), ladders %d in its box', doors, locked, ladders)
end
local function tp_side_text(name, s)
   if s == nil then return name .. ' -' end
   local text = string.format('%s %s %d cells, box (%d,%d,%d)-(%d,%d,%d)', name, s.state == 'enclosed' and 'ENCLOSED' or (s.state == 'cap' and 'at the cell cap,' or
         (s.state == 'time' and 'out of time,' or 'open,')), s.count, s.x0, s.y0, s.z0, s.x1, s.y1, s.z1)
   if s.state == 'enclosed' then
      local ok, things = pcall(tp_box, s)
      text = text .. ', ' .. (ok and things or ('doors not listed: ' .. tostring(things)))
   end
   return text
end

local function tp_finish(job)
   local Wk, v = job.walk, job.verdict
   if job.err ~= nil then
      v = 'error'
   elseif v == nil then
      if job.cls_u == 'no_subspace' then v = 'unit_off_grid'
      elseif job.cls_s == 'no_subspace' then v = 'spot_off_grid'
      elseif not job.stand_s then v = 'spot_unstandable'
      elseif job.astar == 'solved' then v = 'reachable'
      elseif Wk ~= nil and Wk.met ~= nil then v = 'walkable'
      elseif Wk ~= nil and (Wk.a.state == 'enclosed' or Wk.b.state == 'enclosed') then v = 'cut_off'
      else v = 'inconclusive' end
   end
   local w = TP.win
   w.probes, w[v] = w.probes + 1, w[v] + 1
   local c = w[v]
   TP.probed = (TP.probed or 0) + 1
   if TP.probed > TP.LOG_FIRST and TP.probed % TP.LOG_EVERY ~= 0 then
      return
   end
   local parts = { string.format('topo_probe: #%d %s %s (%s)%s at %s -> spot %s (%.0f blocks), status %s: %s', job.n, tostring(job.unit), tostring(job.kind),
         tostring(job.why), job.npc and ' [NPC]' or '', job.U and tp_pt(job.U) or '?', tp_pt(job.spot), job.U and job.U:distance_to(job.spot) or -1,
         tostring(job.status), TP_LABEL[v]) }
   if job.err ~= nil then parts[#parts + 1] = 'error ' .. job.err end
   if job.cls_u ~= nil then
      parts[#parts + 1] = string.format('topology at the start: unit cell %s (standable %s), spot cell %s (standable %s), connected %s (strict %s), the order\'s question %s',
            job.cls_u, tp_yes(job.stand_u), job.cls_s, tp_yes(job.stand_s), tp_yes(job.conn), tp_yes(job.strict), tp_yes(job.order_form))
   end
   if job.pf ~= nil then
      if job.astar == 'solved' then
         local path = job.path or {}
         local okb, cut = pcall(tp_bisect, job.U, #path, function(i) return path[i] end)
         parts[#parts + 1] = string.format('A* solved in %.2f s, length %.0f; its path: %s', job.astar_ms / 1000, job.path_len or -1, okb and cut or ('not bisected: ' .. tostring(cut)))
      elseif job.astar == 'exhausted' then
         parts[#parts + 1] = string.format('A* exhausted after %.2f s', job.astar_ms / 1000)
      else
         parts[#parts + 1] = string.format('A* no answer within %d s', TP.ASTAR_S)
      end
   end
   local L = job.line
   if L ~= nil then
      local runs = {}
      for i, r in ipairs(L.runs) do
         if i > TP.LINE_RUNS then
            runs[#runs + 1] = '...'
            break
         end
         runs[#runs + 1] = string.format('%s%d@(%d,%d)', r.m, r.n, r.x, r.z)
      end
      parts[#parts + 1] = string.format('line every %d blocks, y %d..%d (u to the unit, s to the spot, b both, x neither, . nothing to stand on)%s: %s',
            L.step, L.ylo, L.yhi, L.c <= L.n and ' [cut short]' or '', table.concat(runs, ' '))
   end
   if Wk ~= nil then
      local text = 'walk: ' .. tp_side_text('unit side', Wk.a) .. '; ' .. tp_side_text('spot side', Wk.b)
      if Wk.met ~= nil then
         local keys = tp_walk_cells(Wk)
         local okb, cut = pcall(tp_bisect, job.U, #keys, function(i) local x, y, z = tp_unkey(keys[i]); return TP.Point3(x, y, z) end)
         text = text .. string.format('; MET, a walk of %d cells: %s', #keys, okb and cut or ('not bisected: ' .. tostring(cut)))
      end
      parts[#parts + 1] = text
   end
   local h = TP.heart
   parts[#parts + 1] = h.last and string.format('last topology-processed signal %.1f s ago', radiant.get_realtime() - h.last) or 'no topology-processed signal yet'
   log(table.concat(parts, '; ') .. string.format(' (%s #%d)', v, c))
end
local function tp_close(job)
   job.closed = true
   if job.pf ~= nil then
      local pf = job.pf
      local ok, err = pcall(function() pf:destroy() end)
      if not ok then tp_error(err) end
      job.pf_destroyed = true
   end
   if job.proxy ~= nil then
      local ok, err = pcall(radiant.entities.destroy_entity, job.proxy)
      if not ok then tp_error(err) end
   end
   job.walk, job.path, job.line = nil, nil, nil
end
local function tp_advance(job)
   if not job.unit:is_valid() then
      job.verdict, job.stage = 'gone', 'done'
      return
   end
   if job.stage == 'start' then tp_begin(job) end
   if job.stage == 'line' then tp_line(job) end
   if job.stage == 'walk' then tp_walk(job) end
   if job.stage == 'wait' and (job.astar ~= nil or radiant.get_realtime() - job.t0 >= TP.ASTAR_S) then
      job.stage = 'done'
   end
end
local function tp_step()
   TP.calls_left, TP.since_clock, TP.slice_end = TP.TICK_CALLS, 0, tp_clock() + TP.TICK_MS
   while #TP.running < TP.MAX_RUNNING and #TP.queue > 0 do
      local job = table.remove(TP.queue, 1)
      TP.seq = TP.seq + 1
      job.n, job.stage = TP.seq, 'start'
      TP.running[#TP.running + 1] = job
   end
   local i = 1
   while i <= #TP.running do
      local job = TP.running[i]
      if TP.calls_left > 0 or job.stage == 'wait' then
         local ok, err = pcall(tp_advance, job)
         if not ok then
            job.err, job.stage = tostring(err), 'done'
            tp_error(err)
         end
      end
      if job.stage == 'done' then
         table.remove(TP.running, i)
         local ok, err = pcall(tp_finish, job)
         if not ok then tp_error(err) end
         tp_close(job)
      else
         i = i + 1
      end
   end
end
TP.on_loop = function()
   local ok, err = pcall(tp_step)
   if not ok then tp_error(err) end
   if #TP.running == 0 and #TP.queue == 0 and TP.loop ~= nil then
      local l = TP.loop
      TP.loop = nil
      pcall(function() l:destroy() end)
   end
end
TP.busy = function() return #TP.queue + #TP.running end

-- the kite test: every unit with an order spot the order's own question says no to is queued (limits as above)
function TP.check_orders()
   if not TP.on then
      return 'topo_probe is off'
   end
   local svc = rawget(stonehearth, 'combat_server_commands')
   local tasks = svc and svc._tasks_by_entity
   if tasks == nil then
      return 'no combat orders service'
   end
   local n, unconnected, queued = 0, 0, 0
   local proxy = radiant.entities.create_entity(TP.PROXY_URI, { debug_text = 'stonehearth_expanded topo_probe scan',
         destination_region = TP.origin, adjacent_region = TP.origin })
   local ok, err = pcall(function()
      for _, rec in pairs(tasks) do
         local data = rec.data
         local unit, target = data and data.entity, data and data.target
         if unit ~= nil and unit:is_valid() and target ~= nil and radiant.util.is_a(target, TP.Point3) then
            n = n + 1
            radiant.entities.add_child(radiant._root_entity, proxy, target)
            if not _radiant.sim.topology.are_connected(unit, proxy) then
               unconnected = unconnected + 1
               if tp_enqueue(unit, target, tostring(data.command_type) .. ' (' .. (data.party and 'party' or 'individual') .. ')', 'scan') then
                  queued = queued + 1
               end
            end
         end
      end
   end)
   pcall(radiant.entities.destroy_entity, proxy)
   local msg = string.format('order scan: %d units with an order spot, %d not connected (topology), %d queued for a probe', n, unconnected, queued)
   if not ok then msg = msg .. ' (scan stopped: ' .. tostring(err) .. ')' end
   log('topo_probe: ' .. msg)
   return msg
end
function TP.report()
   local now = radiant.get_realtime()
   local w, h = TP.win, TP.heart
   log(string.format('topo_probe: last %.0f s: %d order waits seen, %d probed (not probed: cooldown %d, NPC cap %d, queue full %d, already queued %d; '
         .. 'waiting %d, running %d): unit off the nav grid %d, spot off the nav grid %d, spot not standable %d, REACHABLE (A* path) %d, WALKABLE (walk met, no A* path) %d, '
         .. 'CUT OFF %d, connected by the probe start %d, inconclusive %d, unit gone %d, errors %d; topology-processed signal %d times '
         .. '(longest gap %.1f s, %s)', now - (TP.last_report or now), w.events, w.probes, w.cooldown, w.npc_cap, w.queue_full, w.dup,
         #TP.queue, #TP.running, w.unit_off_grid, w.spot_off_grid, w.spot_unstandable, w.reachable, w.walkable, w.cut_off, w.connected_now, w.inconclusive,
         w.gone, w.error, h.win_calls, h.max_gap, h.last and string.format('the last %.1f s ago', now - h.last) or 'none yet'))
   TP.win, h.win_calls, h.max_gap, TP.last_report = tp_new(), 0, 0, now
end

local function tp_note(self, entity, args)
   if self._guard == nil or entity == nil then                -- stock :13-16: connected, the think output is set
      return
   end
   local target, kind = tp_order(entity)
   local dest = args and args.entity
   if target == nil or dest == nil or not dest:is_valid() then
      return
   end
   local loc = radiant.entities.get_world_grid_location(dest)
   if loc == nil or loc.x ~= target.x or loc.y ~= target.y or loc.z ~= target.z then
      return
   end
   TP.win.events = TP.win.events + 1
   tp_enqueue(entity, target, kind, 'wait')
end
local function tp_after(self, entity, args, ...)
   local ok, err = pcall(tp_note, self, entity, args)
   if not ok then tp_error(err) end
   return ...
end

stonehearth_expanded_bugfix._fix_topo_probe = function()
   if config('topo_probe', false) ~= true then
      return 'off (diagnostic, opt-in: mods.stonehearth_expanded_bugfix.topo_probe = true; default false)'
   end
   local okt, topo = pcall(function() return _radiant.sim.topology end)
   if not okt or topo == nil or type(topo.are_connected) ~= 'function' or type(topo.are_strictly_connected) ~= 'function'
         or type(topo.on_topology_processed) ~= 'function' or type(_radiant.sim.create_astar_path_finder) ~= 'function' then
      return '_radiant.sim.topology (are_connected, are_strictly_connected, on_topology_processed) or create_astar_path_finder not found'
   end
   local ok, WUR = pcall(radiant.mods.load_script, TP.FILE)
   if ok and type(WUR) == 'table' and type(WUR._base_action) == 'table' then
      WUR = WUR._base_action
   end
   if not ok or type(WUR) ~= 'table' then
      return 'WaitUntilReachable not found'
   end
   local prev = WUR.start_thinking
   local probe = rawget(stonehearth_expanded_bugfix, '_combat_order_probe')
   if not same_span(prev, TP.FILE, 12, 28) and not (prev ~= nil and probe ~= nil and rawequal(prev, probe.wur_start)) then
      return 'WaitUntilReachable:start_thinking is not the stock one (' .. TP.FILE .. ':12-28; or combat_order_probe_reach\'s wrapper of it)'
   end
   local okr, origin = pcall(function()                     -- RunToLocation's own (run_to_location_action.lua:20-23)
      local r = _radiant.sim.alloc_region3()
      r:modify(function(cursor)
            cursor:add_point(_radiant.csg.Point3.zero)
         end)
      return r
   end)
   if not okr or origin == nil then
      return 'the one-cell region could not be made (' .. tostring(origin) .. ')'
   end
   TP.origin, TP.Point3, TP.scratch = origin, _radiant.csg.Point3, _radiant.csg.Point3(0, 0, 0)
   TP.heart_guard = topo.on_topology_processed(0, function()
         local okh, now = pcall(radiant.get_realtime)
         if okh and type(now) == 'number' then
            local h = TP.heart
            if h.last ~= nil and now - h.last > h.max_gap then h.max_gap = now - h.last end
            h.last, h.calls, h.win_calls = now, h.calls + 1, h.win_calls + 1
         end
      end)
   WUR.start_thinking = function(self, ai, entity, args, ...)
      return tp_after(self, entity, args, prev(self, ai, entity, args, ...))
   end
   TP.wur_start = WUR.start_thinking                                                   -- (offline test)
   TP.on, TP.last_report = true, radiant.get_realtime()
   TP.timer = radiant.set_realtime_interval('stonehearth_expanded_bugfix topo_probe', 30000, function()
         if radiant.get_realtime() - TP.last_report >= TP.REPORT_S then
            local okp, err = pcall(TP.report)
            if not okp then tp_error(err) end
         end
      end)
   log('topo_probe: on (diagnostic: why an order spot is not connected: A*, a line and a walk per unit; a report every 5 min)')
end
end)()
-- other-mod-missing fixes, stock half (our notes, branch other-missing-fixes, 2026-12-05) --------------------------------
-- Base-game bugs that the other mod fixes and we did not. Each bug re-read in the stock 1.1.0.949 files; our own code, no other mod code
-- (the other mod was read only to learn which bug an id names). Each fix has its own switch mods.stonehearth_expanded_bugfix.<name>
-- (default on: exact), pins the stock functions it changes by their line span (stands down with the reason), meets the other mod
-- as a pair row of PAIRS (the other mod's fix of the bug in the slot: ours stands down, logged; ours first: the other mod's pin then skips
-- the other mod's twin), and logs "patched code is running" the first time (then every 100th). Both apply at file load (before
-- the save loads: piles restore their component, ghosts re-add themselves to the town), and are reported with the
-- others at radiant:required_loaded.
;(function()   -- (a function of its own: the main chunk has no room left for more active locals, at most 200)
local AM = { n = {}, FILES = {
   inventory = 'stonehearth/services/server/inventory/inventory.lua',
   building = 'stonehearth/services/server/building/building_service.lua',
   restoration = 'stonehearth/components/terrain_restoration/terrain_restoration.lua',
} }
stonehearth_expanded_bugfix._other_missing = AM                                      -- (offline test)

local function am_ran(name, what)
   local c = (AM.n[name] or 0) + 1
   AM.n[name] = c
   if c == 1 or c % 100 == 0 then
      log(string.format('%s: patched code is running: %s (%d times)', name, what, c))
   end
end
local function am_require(path)
   local ok, M = pcall(radiant.mods.require, path)
   if ok and type(M) == 'table' then
      return M
   end
   return nil
end

-- FIX placed_count_nil_uri (error path, exact; the twin) stock inventory.lua:744-759 Inventory:update_placeable_items_placed.
-- GhostFormComponent:_calculate_root_uri (ghost_form_component.lua:207-220) reads root_entity_uri from the catalog
-- data of the order's iconic uri. If that data has none (another mod's furniture has done this), radiant.verify
-- reports it and _root_entity_uri is left nil; _add_to_town (:151-159) and _remove_from_town (:128-136), stock's and
-- ACE's, then pass the nil on as the uri to count. At :747 the tracker map, keyed by strings, is asked contains(nil),
-- which the binding rejects: a script error per such ghost. Ours returns false for a nil uri before stock runs, the
-- same answer stock gives a uri it does not track; so nothing is counted, _added_to_town is false, and the ghost's
-- removal has no count to undo. A uri that is set is passed to stock unchanged; radiant.verify still reports the
-- catalog entry at fault. ACE's half (its placement-task request then reads catalog data for a uri the catalog lacks):
-- stonehearth_expanded_ace PATCH 202 placement_task_no_catalog.
AM.placed_count_nil_uri = function()
   if config('placed_count_nil_uri', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.placed_count_nil_uri = false; default true)'
   end
   local Inv = am_require('stonehearth.services.server.inventory.inventory')
   if not Inv then
      return 'Inventory not found'
   end
   local other_mod = PAIRS.pair('placed_count_nil_uri', Inv.update_placeable_items_placed)
   if other_mod then
      return other_mod
   end
   if not same_span(Inv.update_placeable_items_placed, AM.FILES.inventory, 744, 759) then
      return 'Inventory:update_placeable_items_placed is not the stock one (' .. AM.FILES.inventory .. ':744-759)'
   end
   local stock_update = Inv.update_placeable_items_placed
   Inv.update_placeable_items_placed = function(self, iconic_uri, quality, update_amount)
      if iconic_uri == nil then
         am_ran('placed_count_nil_uri', 'a placement without a catalog root form was not counted (stock: script error)')
         return false
      end
      return stock_update(self, iconic_uri, quality, update_amount)
   end
   AM.placed_update = Inv.update_placeable_items_placed                             -- (offline test)
   log('placed_count_nil_uri: on (a placement whose item has no catalog root form is not counted as placed)')
end

-- FIX restore_pile_release (exact; the twin) stock building_service.lua:290-321 BuildingService:restore_terrain_command.
-- The Restore terrain command of a dirt pile (left by a goblin camp or any other dig) creates a building project that
-- fills the hole and sets the pile restoring, which removes the command from the pile (terrain_restoration.lua:65-79).
-- Only the pile sets it back: TerrainRestoration traces the projects it was given with set_buildings (:85-95) and calls
-- set_restoring(false) when the last of them is destroyed (:97-110). The old build service gave the pile its projects
-- (build_service.lua:1741); the building service's command never calls set_buildings. So when the project goes away
-- without filling the hole (the player cancels it, or it is destroyed some other way), the pile stays restoring with no
-- project and no command, for good: the flag is saved with it.
-- Ours wraps the command. The id that stock's call newly put into _self_destruct_buildings (:315) is the pile's
-- project; it is saved on the pile as _sv.stonehearth_expanded_restore_project, and the project's pre_destroy starts a
-- 10-minute game timer. When that ends, the pile gets set_restoring(false), and with it the command, only if it is
-- still valid, still carries that very id, still restoring, and its own _buildings list is empty. The wait is for a
-- finished project: stock removes it after 'building_complete' (:317-320), and then stock's terrain check does away
-- with the filled pile first. set_buildings is not used, so the pile never owns the project (a destroyed pile leaves
-- it to the service). On load each saved id is watched again, or released at once if the project is gone. Piles that
-- an older save left stuck (restoring, linked to nothing at all) are set free at load only if the service has no live
-- restore project; if one exists, nothing says which pile it serves, so those piles are kept as they are and logged.
-- Applied at file load (piles restore during the save's load).
AM.restore_pile_release = function()
   if config('restore_pile_release', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.restore_pile_release = false; default true)'
   end
   local BS = am_require('stonehearth.services.server.building.building_service')
   local TR = am_require('stonehearth.components.terrain_restoration.terrain_restoration')
   if not BS or not TR then
      return 'BuildingService / TerrainRestoration not found'
   end
   local other_mod = PAIRS.pair('restore_pile_release', BS.restore_terrain_command, TR.restore)
   if other_mod then
      return other_mod
   end
   if not same_span(BS.restore_terrain_command, AM.FILES.building, 290, 321)
         or not same_span(TR.restore, AM.FILES.restoration, 22, 29)
         or not same_span(TR.set_restoring, AM.FILES.restoration, 65, 79)
         or not same_span(TR.get_buildings, AM.FILES.restoration, 81, 83) then
      return 'BuildingService:restore_terrain_command / TerrainRestoration restore, set_restoring, get_buildings are not the stock ones ('
            .. AM.FILES.building .. ':290-321, ' .. AM.FILES.restoration .. ':22-29, 65-79, 81-83)'
   end
   local KEY = 'stonehearth_expanded_restore_project'
   local RP = { pending = {}, unlinked = {} }
   AM.rp = RP                                                                       -- (offline test)
   local function pile_ok(comp)
      return comp ~= nil and comp._entity ~= nil and comp._entity:is_valid()
   end
   -- the project with this id went (or is not there after a load): the pile gets its button back if it still waits
   function RP.release(comp, id)
      if not pile_ok(comp) or comp._sv[KEY] ~= id then
         return                                       -- pile gone, or a newer project linked meanwhile
      end
      comp._sv[KEY] = nil
      comp.__saved_variables:mark_changed()
      if comp:is_restoring() and next(comp:get_buildings()) == nil then
         am_ran('restore_pile_release', 'a dirt pile whose restore project is gone has its Restore terrain button back')
         comp:set_restoring(false)
      end
   end
   function RP.watch(comp, building, id)
      radiant.events.listen_once(building, 'radiant:entity:pre_destroy', function()
            stonehearth.calendar:set_timer('stonehearth_expanded_bugfix restore_pile_release', '10m', function()
                  RP.release(comp, id)
               end)
         end)
   end
   local stock_command = BS.restore_terrain_command
   BS.restore_terrain_command = function(self, session, response, entity)
      local list = self._sv._self_destruct_buildings
      local before = {}
      for id in pairs(list or {}) do
         before[id] = true
      end
      local r = stock_command(self, session, response, entity)
      list = self._sv._self_destruct_buildings
      local new_id
      for id in pairs(list or {}) do
         if not before[id] then
            new_id = id
         end
      end
      local building = new_id ~= nil and self:get_building(new_id) or nil
      local okf, forms = pcall(radiant.mods.require, 'stonehearth.lib.entity_forms.entity_forms_lib')
      local root = building and okf and type(forms) == 'table' and forms.get_root_entity(entity) or nil
      local comp = root and root:get_component('stonehearth:terrain_restoration')
      if comp and comp:is_restoring() and next(comp:get_buildings()) == nil then
         local bid = building:get_id()
         comp._sv[KEY] = bid
         comp.__saved_variables:mark_changed()
         RP.watch(comp, building, bid)
      end
      return r
   end
   local stock_restore = TR.restore
   TR.restore = function(self, ...)
      local r = stock_restore(self, ...)
      if self._sv._restoring then
         if self._sv[KEY] ~= nil then
            RP.pending[#RP.pending + 1] = self
         elseif next(self._sv._buildings or {}) == nil then
            RP.unlinked[#RP.unlinked + 1] = self
         end
      end
      return r
   end
   -- after the load: the saved links are watched again; old stuck piles are released when no restore project is alive
   function RP.on_loaded()
      local pending, unlinked = RP.pending, RP.unlinked
      RP.pending, RP.unlinked = {}, {}
      for _, comp in ipairs(pending) do
         local id = pile_ok(comp) and comp._sv[KEY]
         if id ~= nil then
            local b = radiant.entities.get_entity(id)
            if b and b:is_valid() then
               RP.watch(comp, b, id)
            else
               RP.release(comp, id)
            end
         end
      end
      if #unlinked > 0 then
         local alive = 0
         local service = rawget(stonehearth, 'building')
         local list = service and service._sv and service._sv._self_destruct_buildings
         for id in pairs(list or {}) do
            if service:get_building(id) then
               alive = alive + 1
            end
         end
         for _, comp in ipairs(unlinked) do
            if pile_ok(comp) and comp:is_restoring() and next(comp:get_buildings()) == nil and comp._sv[KEY] == nil then
               if alive == 0 then
                  am_ran('restore_pile_release', 'a dirt pile left restoring without a project by an older save has its Restore terrain button back')
                  comp:set_restoring(false)
               else
                  log(string.format('restore_pile_release: %s is restoring without a known project while %d restore project(s) exist; left as it is',
                        tostring(comp._entity), alive))
               end
            end
         end
      end
   end
   radiant.events.listen(radiant, 'radiant:game_loaded', function()
         local ok, err = pcall(RP.on_loaded)
         if not ok then
            log('restore_pile_release: the load check failed: ' .. tostring(err))
         end
      end)
   log('restore_pile_release: on (a dirt pile whose restore project is gone gets its Restore terrain button back)')
end

do
   local ok, why = pcall(AM.placed_count_nil_uri)
   AM.placed_result = (not ok and ('error: ' .. tostring(why))) or why
   ok, why = pcall(AM.restore_pile_release)
   AM.restore_result = (not ok and ('error: ' .. tostring(why))) or why
end
stonehearth_expanded_bugfix._fix_placed_count_nil_uri = function()
   return AM.placed_result
end
stonehearth_expanded_bugfix._fix_restore_pile_release = function()
   return AM.restore_result
end
end)()
-- The other mod gameplay fixes, stock half (our notes, branch other-gp-stock, 2026-12-05) -----------------------------
-- Base-game bugs that the other mod fixes too; the user approved each one on 2026-12-05 (they change what happens in a game: on by
-- default, each with its own switch mods.stonehearth_expanded_bugfix.<name>, a play test follows). Each bug was re-read in
-- the stock 1.1.0.949 files and the fix written from those; the other mod was read only to learn which bug an id names. Each fix
-- pins the stock functions it changes by their line span (stands down with the reason) and logs "patched code is
-- running" the first time it changes something (then every 100th). With the other mod: the pair rows of PAIRS above (the other mod's fix of
-- the bug already in the slot: ours stands down; ours first: the other mod's own pin then skips the other mod's twin). The world, trap,
-- storm and stairs fixes apply at file load (before any other mod's script, so before the other mod's install); the template
-- import part of stairs_hole_keep and the two chase fixes apply at radiant:required_loaded with the others.
;(function()   -- (a function of its own: the main chunk has no room left for more active locals, at most 200)
local GP = { n = {}, result = {}, FILES = {
   trapping = 'stonehearth/components/trapping/trapping_grounds_component.lua',
   util = 'radiant/lib/util.lua',
   scenario_index = 'stonehearth/services/server/world_generation/scenario_index.lua',
   thunderstorm = 'stonehearth/data/weather/thunderstorm/thunderstorm.lua',
   titanstorm = 'stonehearth/data/weather/titanstorm/titanstorm.lua',
   stairs = 'stonehearth/lib/building/stairs_data.lua',
   building_data = 'stonehearth/lib/building/building_data.lua',
   template = 'stonehearth/lib/building/template_utils.lua',
   template_ace = 'stonehearth_ace/lib/building/template_utils.lua',
   chase = 'stonehearth/ai/actions/chase_entity_action.lua',
} }
stonehearth_expanded_bugfix._other_gameplay = GP                                     -- (offline test)

local function gp_ran(name, what)
   local c = (GP.n[name] or 0) + 1
   GP.n[name] = c
   if c == 1 or c % 100 == 0 then
      log(string.format('%s: patched code is running: %s (%d times)', name, what, c))
   end
end
local function gp_require(path)
   local ok, M = pcall(radiant.mods.require, path)
   if ok and type(M) == 'table' then
      return M
   end
   return nil
end
local function default_rng()
   return _radiant.math.get_default_rng()
end

-- FIX trap_spawn_ground (GAMEPLAY; the twin) stock trapping_grounds_component.lua:603-607 _get_actual_spawn_location.
-- Where a trapped critter appears, in stock: _get_spawn_location (:586-590) picks a point at the spawn distance from a
-- trap in a random xz direction (_get_proposed_spawn_location, :592-601), and _get_actual_spawn_location answers with
-- the point where radiant.terrain.get_direct_path_end_point from the trap towards it stops. The caller hands that point
-- to radiant.terrain.place_entity (:500; ACE ace_trapping_grounds_component.lua:232-240 first asks up to five times for
-- a point), which stands the critter on _physics:get_standable_point (radiant terrain.lua:66-80): the first spot going
-- up where the whole body fits. A path that stopped under a low tree crown thus puts the critter, and after the kill its
-- loot, up on the crown.
-- Ours measures that lift (get_standable_point's y minus the point's y). 0 or 1 block (flat ground, a step, a slope):
-- stock's point stays. 2 or more: the direct path from the trap is aimed again at points on the way to stock's point,
-- at 4/5, 3/5, 2/5 and 1/5 of the distance, giving up once such a point is closer than 4 blocks to the trap; the first
-- path end lifting the critter less than 2 blocks is used, still a direct-path end the trapper and the bait task can
-- walk to. If none does, the answer is nil, as stock gives for a path with no end (ACE asks again; stock loses this
-- spawn).
local TRAP_LIFT = 2
local TRAP_TRIES = 4
local TRAP_MIN_BLOCKS = 4
GP.trap_spawn_ground = function()
   if config('trap_spawn_ground', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.trap_spawn_ground = false; default true)'
   end
   local TG = gp_require('stonehearth.components.trapping.trapping_grounds_component')
   if not TG then
      return 'TrappingGroundsComponent not found'
   end
   local other_mod = PAIRS.pair('trap_spawn_ground', TG._get_actual_spawn_location)
   if other_mod then
      return other_mod
   end
   if not same_span(TG._get_actual_spawn_location, GP.FILES.trapping, 603, 607)
         or not same_span(TG._get_spawn_location, GP.FILES.trapping, 586, 590)
         or not same_span(TG._get_proposed_spawn_location, GP.FILES.trapping, 592, 601) then
      return 'TrappingGroundsComponent _get_actual_spawn_location / _get_spawn_location / _get_proposed_spawn_location are not the stock ones ('
            .. GP.FILES.trapping .. ':603-607, 586-590, 592-601)'
   end
   local Point3 = _radiant.csg.Point3
   local stock_actual = TG._get_actual_spawn_location
   local function lift(animal, spot)
      local p = radiant.terrain.get_standable_point(animal, spot)
      return p and (p.y - spot.y) or 0
   end
   GP.trap_lift = lift                                                              -- (offline test)
   TG._get_actual_spawn_location = function(self, trap, proposed, animal, ...)
      local spot = stock_actual(self, trap, proposed, animal, ...)
      if spot == nil or animal == nil or lift(animal, spot) < TRAP_LIFT then
         return spot
      end
      local from = radiant.entities.get_world_grid_location(trap)
      if from then
         local dx, dz = spot.x - from.x, spot.z - from.z
         local length = math.sqrt(dx * dx + dz * dz)
         for k = 1, TRAP_TRIES do
            local f = 1 - k / (TRAP_TRIES + 1)
            if length * f < TRAP_MIN_BLOCKS then
               break
            end
            local nearer = Point3(math.floor(from.x + dx * f + 0.5), from.y, math.floor(from.z + dz * f + 0.5))
            local cand = radiant.terrain.get_direct_path_end_point(from, nearer, animal)
            if cand and lift(animal, cand) < TRAP_LIFT then
               gp_ran('trap_spawn_ground', 'a trapped animal spawns nearer the trap instead of on top of a tree crown')
               return cand
            end
         end
      end
      gp_ran('trap_spawn_ground', 'no spawn spot this try (every spot on the way would lift the animal onto something)')
      return nil
   end
   log('trap_spawn_ground: on (a trapped animal is not spawned where it would be lifted 2 or more blocks, onto a tree crown)')
end

-- FIX shuffle_list_uniform (GAMEPLAY: new worlds and later random orders; the twin) radiant/lib/util.lua:51-57
-- Stock picks the swap partner of every place i (going from #list down to 1) with get_int(1, size), the whole list,
-- where Fisher-Yates uses get_int(1, i). Stock's n draws give n^n equally likely outcomes; for n >= 3, n! does not
-- divide n^n, so the n! orders cannot be equally likely (n = 3: 27 outcomes on 6 orders, 5 / 5 / 5 / 4 / 4 / 4).
-- Ours is Fisher-Yates: the same count of draws, taken in the same order from the same rng (opt_rng, else the default
-- one, as stock). It changes every base-game caller's order: the tile order of world generation
-- (world_generation_service.lua:280-282, shuffled so the guaranteed landmarks are not always on the first tile), a
-- traveler's attraction list (traveler_component.lua:78), and whom citizens and pets pick to talk to
-- (social_component.lua:126, animal_social_component.lua:81). Orders kept in a save are not shuffled again; only new
-- shuffles are even. Because the tile order differs, a world seed no longer gives the base game's world.
GP.shuffle_list_uniform = function()
   if config('shuffle_list_uniform', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.shuffle_list_uniform = false; default true)'
   end
   local U = radiant.util
   if type(U) ~= 'table' or type(U.shuffle_list) ~= 'function' then
      return 'radiant.util.shuffle_list not found'
   end
   local other_mod = PAIRS.pair('shuffle_list_uniform', U.shuffle_list)
   if other_mod then
      return other_mod
   end
   if not same_span(U.shuffle_list, GP.FILES.util, 51, 57) then
      return 'radiant.util.shuffle_list is not the stock one (' .. GP.FILES.util .. ':51-57)'
   end
   U.shuffle_list = function(list, opt_rng)
      local rng = opt_rng or default_rng()
      for i = #list, 1, -1 do
         local j = rng:get_int(1, i)                    -- [stonehearth_expanded] stock: rng:get_int(1, size)
         list[i], list[j] = list[j], list[i]
      end
      if not GP.n.shuffle_list_uniform then
         gp_ran('shuffle_list_uniform', 'a list was shuffled evenly')
      end
   end
   log('shuffle_list_uniform: on (radiant.util.shuffle_list gives every order the same chance)')
end

-- FIX scenario_random_order (GAMEPLAY: new worlds only; the twin) stock scenario_index.lua:62-105 ScenarioIndex:_sort_scenarios.
-- The order of this list is the order in which world generation places the scenarios chosen for a tile. Stock splits
-- them in two: scenarios of a category whose priority is 'random' (the 'random' entries in stock's scenario_index.json;
-- ACE has its own list) go to a list that is meant to be shuffled and appended last, the others are sorted by priority,
-- area and weight. The shuffle at :99 is radiant.util.shuffle(shuffled_scenarios, self._rng), but util.shuffle
-- (radiant/lib/util.lua:29-49) takes a single map, ignores the generator passed with it, draws from the default
-- generator and builds a NEW table, and the caller drops that return value. So the 'random' scenarios are appended in
-- the order they were chosen in, in every world. Now, after stock's code has run (its default-generator draws included),
-- the places of the 'random' entries in the result are refilled in an even random order drawn from the index's own
-- generator (the world's, seeded from the world seed); the sorted entries do not move. Only world generation calls
-- this: saves are untouched, and a new world from the same seed differs from the base game's.
GP.scenario_random_order = function()
   if config('scenario_random_order', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.scenario_random_order = false; default true)'
   end
   local SI = gp_require('stonehearth.services.server.world_generation.scenario_index')
   if not SI then
      return 'ScenarioIndex not found'
   end
   local other_mod = PAIRS.pair('scenario_random_order', SI._sort_scenarios)
   if other_mod then
      return other_mod
   end
   if not same_span(SI._sort_scenarios, GP.FILES.scenario_index, 62, 105) then
      return 'ScenarioIndex:_sort_scenarios is not the stock one (' .. GP.FILES.scenario_index .. ':62-105)'
   end
   local stock_sort = SI._sort_scenarios
   SI._sort_scenarios = function(self, scenarios, ...)
      local result = stock_sort(self, scenarios, ...)
      local categories, rng = self._categories, self._rng
      if type(result) ~= 'table' or type(categories) ~= 'table' or rng == nil then
         return result
      end
      local places = {}
      for i, scenario in ipairs(result) do
         local category = type(scenario) == 'table' and categories[scenario.category]
         if category and category.priority == 'random' then
            places[#places + 1] = i
         end
      end
      for k = #places, 2, -1 do
         local m = rng:get_int(1, k)
         local a, b = places[k], places[m]
         result[a], result[b] = result[b], result[a]
      end
      if #places > 1 then
         gp_ran('scenario_random_order', 'world generation put its random-order scenarios in a random order')
      end
      return result
   end
   log('scenario_random_order: on (world generation shuffles the "random" priority scenarios with the world\'s generator)')
end

-- FIX storm_pick_town (multiplayer; the twin) stock thunderstorm.lua:114-140 and titanstorm.lua:379-405
-- _select_random_player_character, the citizen a lightning strike goes for. It draws one number from 1 to the citizen
-- count of all player towns together, then goes through the towns to find that citizen. When the number is higher than
-- a town's count it subtracts that count, as it should, but then still counts down through that same town's citizens
-- before moving on, so the number runs out too early. Example, town A (2 citizens) visited before town B (3): draws 1 to
-- 5 strike A1, A2, A1, A2, B1; B2 and B3 are never picked, and B1 only once in five. Now a town the number is past is
-- skipped as a whole, and the count-down only runs through the town the number falls in. Still one draw, from the same
-- generator. With one player town (single player) every draw picks the same citizen as stock; NPC populations stay out,
-- as in stock. With no player citizens at all, stock's code runs (with its own draw).
GP.storm_pick_town = function()
   if config('storm_pick_town', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.storm_pick_town = false; default true)'
   end
   local TS = gp_require('stonehearth.data.weather.thunderstorm.thunderstorm')
   local TT = gp_require('stonehearth.data.weather.titanstorm.titanstorm')
   if not TS or not TT then
      return 'ThunderstormWeather / TitanstormWeather not found'
   end
   local other_mod = PAIRS.pair('storm_pick_town', TS._select_random_player_character, TT._select_random_player_character)
   if other_mod then
      return other_mod
   end
   if not same_span(TS._select_random_player_character, GP.FILES.thunderstorm, 114, 140)
         or not same_span(TT._select_random_player_character, GP.FILES.titanstorm, 379, 405) then
      return '_select_random_player_character is not the stock one (' .. GP.FILES.thunderstorm .. ':114-140, '
            .. GP.FILES.titanstorm .. ':379-405)'
   end
   local function pick_with(stock_pick)
      return function(self, ...)
         local pops = stonehearth.population:get_all_populations()
         local total, players = 0, 0
         for _, pop in pairs(pops) do
            if not pop:is_npc() then
               total = total + pop:get_citizen_count()
               players = players + 1
            end
         end
         if total < 1 then
            return stock_pick(self, ...)
         end
         local n = default_rng():get_int(1, total)
         for _, pop in pairs(pops) do
            if not pop:is_npc() then
               local count = pop:get_citizen_count()
               if n > count then
                  n = n - count                          -- [stonehearth_expanded] past this town: skip it whole
               else
                  for _, citizen in pop:get_citizens():each() do
                     n = n - 1
                     if n == 0 then
                        if players > 1 then
                           gp_ran('storm_pick_town', 'a lightning strike picked its citizen across the towns evenly')
                        end
                        return citizen
                     end
                  end
               end
            end
         end
         return nil
      end
   end
   TS._select_random_player_character = pick_with(TS._select_random_player_character)
   TT._select_random_player_character = pick_with(TT._select_random_player_character)
   log('storm_pick_town: on (a lightning strike\'s citizen is picked evenly across the players\' towns)')
end

-- FIX stairs_hole_keep (BUILDING; the twin) stock stairs_data.lua:232-276 StairsData:_new and :310-355 dangerous_rotate, and
-- the template import StairsData_FromJson (template_utils.lua:118-147; ACE's copy of the file :121-150, the same body).
-- Every building part keeps the holes cut into it (the hole tool, mutation_utils add_hole: BuildingData:add_hole makes a
-- copy with the new hole through _new) in hole_region, and walls, rooms and roofs pass it on. Stairs do not:
-- StairsData:_new reads params.hole_region (:250) and never hands it to the new StairsData (:255-273), so a hole cut into
-- stairs is dropped at once, and every other copy (set_style, set_facing, rotate, the template save's _new({}) copy)
-- drops it too; dangerous_rotate (a template placed turned) computes the turned hole (:334) and drops it; and
-- StairsData_FromJson reads the template's hole (BuildingData_FromJson) and drops it, so a template's stairs lose their
-- holes in the preview (the twin) and when placed. Now _new and dangerous_rotate are stock's bodies with the hole passed on
-- (the constructor's own last argument, StairsData:__init :53-64), and the template import gives a stairs part the hole
-- its template entry has. Holes cut into stairs before (stock: none survived) stay as they were.
local function stairs_new(SD)
   local Point3 = _radiant.csg.Point3
   return function(self, params)                                               -- stock stairs_data.lua:232-276
      local p1 = params.p1 or self.p1
      local p2 = params.p2 or self.p2
      local origin = params.origin or (self.origin + Point3(0, 0, 0))
      local stride = params.stride or self.stride
      local height = params.height or self.height
      local style = params.style or self.style
      local facing = params.facing or self.facing
      local fixtures = params.fixtures or self.fixtures
      local masks = params.masks or self.masks
      local masked = params.masked or self.masked
      local color_region = params.color_region or self.color_region
      local supported = params.supported or self.supported
      local supports = params.supports or self.supports
      local adjacent = params.adjacent or self.adjacent
      local stairs_brush = params.stairs_brush or self.stairs_brush
      local invalid_placement = self.invalid_placement
      local hole_region = params.hole_region or self.hole_region
      if params.invalid_placement ~= nil then
         invalid_placement = params.invalid_placement
      end
      return SD(self.building_id, self.bid, p1, p2, origin, height, stride, style, facing, stairs_brush,
            fixtures, masks, masked, supports, supported, adjacent, color_region, invalid_placement,
            hole_region)                                                       -- [stonehearth_expanded] stock drops it
   end
end
local function stairs_rotate(SD, BuildingData, wall_utils)
   return function(self, point_w, degrees)                                     -- stock stairs_data.lua:310-355
      degrees = degrees % 360
      degrees = (degrees + 360) % 360

      local new_p1 = wall_utils.rotate_point(self.p1, degrees, (point_w - self:get_world_origin()).xz)
      local new_p2 = wall_utils.rotate_point(self.p2, degrees, (point_w - self:get_world_origin()).xz)

      if degrees == 90 then
         new_p1.x = new_p1.x + 1
         new_p2.x = new_p2.x + 1
      elseif degrees == 180 then
         new_p1.x = new_p1.x + 1
         new_p2.x = new_p2.x + 1

         new_p1.y = new_p1.y + 1
         new_p2.y = new_p2.y + 1
      elseif degrees == 270 then
         new_p1.y = new_p1.y + 1
         new_p2.y = new_p2.y + 1
      end

      local new_facing = SD.rotate_facing(self.facing, degrees)
      local new_color_region, new_hole_region = BuildingData.rotate(self, point_w, degrees)

      return self:__init(self.building_id, self.bid, new_p1, new_p2, self.origin, self.height, self.stride, self.style,
            new_facing, self.stairs_brush, self.fixtures, self.masks, self.masked, self.supports, self.supported,
            self.adjacent, new_color_region, self.invalid_placement,
            new_hole_region)                                                   -- [stonehearth_expanded] stock drops it
   end
end
GP.stairs_hole_keep = function()
   if config('stairs_hole_keep', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.stairs_hole_keep = false; default true)'
   end
   local SD = gp_require('stonehearth.lib.building.stairs_data')
   local BD = gp_require('stonehearth.lib.building.building_data')
   local WU = gp_require('stonehearth.lib.building.wall_utils')
   if not SD or not BD or not WU then
      return 'StairsData / BuildingData / wall_utils not found'
   end
   local other_mod = PAIRS.pair('stairs_hole_keep', SD._new, SD.dangerous_rotate)
   if other_mod then
      return other_mod
   end
   if not same_span(SD._new, GP.FILES.stairs, 232, 276) or not same_span(SD.dangerous_rotate, GP.FILES.stairs, 310, 355)
         or not same_span(SD.__init, GP.FILES.stairs, 53, 64) or not same_span(BD.rotate, GP.FILES.building_data, 37, 44)
         or not same_span(BD._init, GP.FILES.building_data, 46, 61) then
      return 'StairsData _new / dangerous_rotate / __init or BuildingData rotate / _init are not the stock ones ('
            .. GP.FILES.stairs .. ':232-276, 310-355, 53-64; ' .. GP.FILES.building_data .. ':37-44, 46-61)'
   end
   SD._new = stairs_new(SD)
   SD.dangerous_rotate = stairs_rotate(SD, BD, WU)
   GP.stairs_core = true
   log('stairs_hole_keep: on (stairs keep the holes cut into them: copies and turned placements pass the hole on)')
end
-- the template import part (at radiant:required_loaded: the template utils file is loaded by then, stock's or ACE's).
-- StairsData_FromJson is a global function of that file (the game's scripts share one global table), looked up at each
-- call by _json_to_data, so the global is wrapped: the stock import runs, then a stairs part without a hole gets the
-- hole of its template entry (the same Region3:load as BuildingData_FromJson's).
GP.stairs_hole_template = function()
   if not GP.stairs_core then
      return nil
   end
   gp_require('stonehearth.lib.building.template_utils')
   local from_json = rawget(_G, 'StairsData_FromJson')
   if not (same_span(from_json, GP.FILES.template, 118, 147) or same_span(from_json, GP.FILES.template_ace, 121, 150)) then
      return 'the template import StairsData_FromJson is not the stock / ACE one (' .. GP.FILES.template .. ':118-147, '
            .. GP.FILES.template_ace .. ':121-150); holes cut into stairs are kept, a template\'s stairs holes are not'
   end
   local Region3 = _radiant.csg.Region3
   rawset(_G, 'StairsData_FromJson', function(json, building_id, bidmap, ...)
      local data = from_json(json, building_id, bidmap, ...)
      if type(json) == 'table' and json.hole_region ~= nil and type(data) == 'table' then
         local ok, hole = pcall(function()
               local r = Region3()
               r:load(json.hole_region)
               return r
            end)
         if ok and hole and not hole:empty() and (data.hole_region == nil or data.hole_region:empty()) then
            data.hole_region = hole
            gp_ran('stairs_hole_keep', 'a template\'s stairs part keeps its hole')
         end
      end
      return data
   end)
   return nil
end

-- FIX stairs_material_change (BUILDING; no other mod twin: the other mod (0.99.1) has no fix of this bug) stock stairs_data.lua:208-230
-- StairsData:value_equals. A material picked for placed stairs in the building editor (material list -> the client's
-- set_brush_command 'stairs' -> the server's set_stairs_brush_command, building_service.lua:743-746 ->
-- mutation_utils.set_stairs_brushes :1408-1410 -> StairsData:set_brushes :398-404) makes a copy with the new brush, but a
-- building keeps a changed part only when the copy is not :equals the old one (building.lua:370,
-- Building:commit_transaction). StairsData:equals (:200-206) is BuildingData:_equals (building_data.lua:283-376: no
-- brush) and value_equals (p1, p2, height, stride, style: no brush), so the new material is dropped without a word (stock
-- and ACE, with or without a hole; the style works, it is compared). Walls, roofs and rooms compare their brushes
-- (wall_data.lua:198-204, roof_data.lua:679-689, room_data.lua:398). Now stairs with another brush are not equal, the
-- rest is stock's: the material change is an ordinary building edit (undo puts the old material back). Server only: the
-- client's own uses (stairs_widget.lua:138 / :147, the drag preview and its rulers) stay stock. The other mod's fix and our
-- stairs_hole_keep replace _new / dangerous_rotate, not this, so all of them hold in either load order.
GP.stairs_material_change = function()
   if config('stairs_material_change', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.stairs_material_change = false; default true)'
   end
   local SD = gp_require('stonehearth.lib.building.stairs_data')
   if not SD then
      return 'StairsData not found'
   end
   if not same_span(SD.value_equals, GP.FILES.stairs, 208, 230) then
      return 'StairsData:value_equals is not the stock one (' .. GP.FILES.stairs .. ':208-230)'
   end
   local stock_value_equals = SD.value_equals
   SD.value_equals = function(self, other)
      if self.stairs_brush ~= other.stairs_brush then                        -- [stonehearth_expanded] stock: not compared
         gp_ran('stairs_material_change', 'a stairs part with another material counts as changed (the new material is kept)')
         return false
      end
      return stock_value_equals(self, other)
   end
   log('stairs_material_change: on (a material picked for placed stairs is kept)')
end

do
   for _, name in ipairs({ 'trap_spawn_ground', 'shuffle_list_uniform', 'scenario_random_order', 'storm_pick_town', 'stairs_hole_keep',
                           'stairs_material_change' }) do
      local ok, why = pcall(GP[name])
      GP.result[name] = (not ok and ('error: ' .. tostring(why))) or why
   end
end
for _, name in ipairs({ 'trap_spawn_ground', 'shuffle_list_uniform', 'scenario_random_order', 'storm_pick_town', 'stairs_material_change' }) do
   stonehearth_expanded_bugfix['_fix_' .. name] = function()
      return GP.result[name]
   end
end
stonehearth_expanded_bugfix._fix_stairs_hole_keep = function()
   if GP.result.stairs_hole_keep ~= nil then
      return GP.result.stairs_hole_keep
   end
   local why = GP.stairs_hole_template()
   if why then
      log('stairs_hole_keep: template part NOT applied (' .. why .. ')')
   else
      log('stairs_hole_keep: template part on (a template\'s stairs keep their holes in the preview and when placed)')
   end
   return nil
end

-- The chase fixes (D5 in our notes; next to chase_repath above, which covers the stale route when there
-- is no straight line). Stock chase_entity_action.lua (melee attacks, ranged chase until in range, join combat, animal
-- collection, ...): the first path is a straight (direct) path when one exists, else an A* path; while running it
-- re-paths with straight paths only. Both fixes go over stock's _try_recalculate_path (:142-154), or the other mod's copy of
-- it (games without ACE), or chase_repath's wrapper of either; chase_continue_path goes over chase_far_route's.
local CHASE_RUN, CHASE_TRY = { 277, 399 }, { 142, 154 }
local function chase_try_known(CE, accept)
   local fn = CE._try_recalculate_path
   if fn == rawget(stonehearth_expanded_bugfix, '_chase_repath_try') or (accept and fn == accept)
         or PAIRS.holds(fn, 'v1495_chasequiet.lua') then
      return true
   end
   return same_span(fn, GP.FILES.chase, CHASE_TRY[1], CHASE_TRY[2])
end
local function chase_class()
   local ok, CE = pcall(radiant.mods.load_script, GP.FILES.chase)
   if ok and type(CE) == 'table' then
      return CE
   end
   return nil
end

-- FIX chase_far_route (GAMEPLAY: combat movement; the twin with the twin) A chase of a hostile target more than 16 blocks away
-- (straight, across the ground) walks the straight line whenever one exists, and re-aims along straight lines while the
-- target moves: roads (faster ground) are never used, and slower ground (mud, brambles, fields, water) is walked through
-- at its slow speed (raider and soldier both: "the enemy went past everything along the roads while mine went straight
-- at them, and they were faster"). The engine's A* weighs ground speed (roads) and the ground's nav preference; the
-- straight line weighs nothing. Now, for such a far hostile chase, a background A* from where the walker is to the
-- target starts when the run starts and then at most every 4 s of game time while the target moves; the walker keeps
-- walking meanwhile (no freeze, stock's concern at :156). When it solves, both routes are timed: the A* path and a fresh
-- straight path from the walker's spot, each by walk_time below (every step of the path at the ground speed of the
-- blocks it joins, the speed the walker moves with, follow_path.lua:211-217). The A* path is taken only when it is at
-- least 15 % faster; so a road or firmer ground that saves time is used, and an A* detour that only follows the
-- ground's nav preference (ACE: doors, gates, fields, counters; the other mod's fix) is not. A taken route is kept while the
-- target stays within 8 blocks of its end and the chase is still far (a straight re-aim would throw it away); else
-- stock's re-aim runs again. Within 16 blocks, non-hostile chases (pets, followers, herding) and without the switch:
-- stock. Cost: at most one A* per 4 s per far hostile chase.
local ROUTE_FAR = 16
local ROUTE_STALE = 8
local ROUTE_GAIN = 0.85
local ROUTE_INTERVAL_MS = 4000
local ROUTE_TIMEOUT_MS = 10000
local ROUTE_FAR_SQ, ROUTE_STALE_SQ = ROUTE_FAR * ROUTE_FAR, ROUTE_STALE * ROUTE_STALE
-- Squared distance between two spots across the ground (x and z; the height difference is left out).
local function ground_gap_sq(p, q)
   local gx, gz = p.x - q.x, p.z - q.z
   return gx * gx + gz * gz
end
-- Walking time of a path in blocks at normal speed, from the path's own points. The engine's path finders hand out one
-- point per block of the walk, each in a column next to the one before (follow_path.lua:337-356 refuses any other),
-- and the walker moves at the ground speed of the spot it is on (follow_path.lua:211-217). A step from one block to
-- the next crosses into the new block halfway, so half of the step's length is walked at the pace (1 / speed) of the
-- block it leaves and half at the pace of the block it reaches. A step that jumps more than one column (the engine
-- makes none; hand-made paths can) is cut into one-column pieces along its line, each piece's end rounded to its block.
-- Ground slower than a tenth of normal speed counts as a tenth; no number counts as normal speed. nil: no points.
local SLOWEST_GROUND = 0.1
local function ground_pace(spot)
   local speed = tonumber(radiant.terrain.get_movement_speed_modifier(spot))
   if speed == nil then
      return 1
   end
   if not (speed >= SLOWEST_GROUND) then
      speed = SLOWEST_GROUND
   end
   return 1 / speed
end
local function walk_time(path)
   local ok, points = pcall(path.get_points, path)
   if not ok or type(points) ~= 'table' or points[1] == nil then
      return nil
   end
   local Point3 = _radiant.csg.Point3
   local floor = math.floor
   local from = points[1]
   local from_pace = ground_pace(from)
   local blocks = 0
   for i = 2, #points do
      local to = points[i]
      local dx, dy, dz = to.x - from.x, to.y - from.y, to.z - from.z
      local pieces = math.max(1, math.ceil(math.max(math.abs(dx), math.abs(dz))))
      local piece_len = math.sqrt(dx * dx + dy * dy + dz * dz) / pieces
      for k = 1, pieces do
         local at = to
         if k < pieces then
            local f = k / pieces
            at = Point3(floor(from.x + dx * f + 0.5), floor(from.y + dy * f + 0.5), floor(from.z + dz * f + 0.5))
         end
         local at_pace = ground_pace(at)
         blocks = blocks + piece_len * 0.5 * (from_pace + at_pace)
         from_pace = at_pace
      end
      from = to
   end
   return blocks
end
GP.walk_time = walk_time                                                            -- (offline test)
GP.chase_far_route = function()
   local other_early = PAIRS.early('chase_far_route')
   if other_early then
      return other_early
   end
   if config('chase_far_route', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.chase_far_route = false; default true)'
   end
   local CE = chase_class()
   if not CE then
      return 'ChaseEntity not found'
   end
   local other_mod = PAIRS.pair('chase_far_route', CE._get_direct_path_to_entity)
   if other_mod then
      return other_mod
   end
   if not chase_try_known(CE) or not same_span(CE.run, GP.FILES.chase, CHASE_RUN[1], CHASE_RUN[2])
         or not same_span(CE._should_start, GP.FILES.chase, 401, 418) or not same_span(CE._get_direct_path_to_entity, GP.FILES.chase, 189, 200)
         or not same_span(CE._destroy_mover, GP.FILES.chase, 491, 496) or not same_span(CE._path_is_outside_leash, GP.FILES.chase, 237, 245)
         or not same_span(CE._destroy_path_finder, GP.FILES.chase, 505, 510) then
      return 'ChaseEntity is not the stock one (' .. GP.FILES.chase .. ' spans differ)'
   end
   local st = { started = 0, taken = 0, kept_straight = 0, kept_route = 0, stale = 0, ended = 0 }
   GP.route = st                                                                    -- (offline test)
   local function drop(self, pf)
      if not rawequal(rawget(self, '_stonehearth_expanded_route'), pf) then
         return
      end
      self._stonehearth_expanded_route = nil
      pcall(pf.stop, pf)
   end
   local function far_and_hostile(self)
      local entity, target = rawget(self, '_entity'), rawget(self, '_target')
      if not (entity and target and target:is_valid()) then
         return false
      end
      local a = radiant.entities.get_world_grid_location(entity)
      local b = radiant.entities.get_world_grid_location(target)
      if not (a and b) or ground_gap_sq(a, b) <= ROUTE_FAR_SQ then
         return false
      end
      return stonehearth.player:are_entities_hostile(entity, target) == true
   end
   local function on_solved(self, pf, path)
      if not rawequal(rawget(self, '_stonehearth_expanded_route'), pf) then
         return
      end
      self._stonehearth_expanded_route = nil
      pf:stop()
      if not (self._is_suspended and self._mover and self._ai and self._target and self._target:is_valid()) then
         st.stale = st.stale + 1                         -- the run moved on meanwhile
         return
      end
      if self:_path_is_outside_leash(path) then
         st.stale = st.stale + 1
         return
      end
      local t_route = walk_time(path)
      local straight = self:_get_direct_path_to_entity(self._entity, self._target)
      local t_straight = straight and walk_time(straight)
      if not t_route or (t_straight and t_route > ROUTE_GAIN * t_straight) then
         st.kept_straight = st.kept_straight + 1
         return
      end
      -- stock's restart (chase_entity_action.lua:108-116) with the timed route
      st.taken = st.taken + 1
      gp_ran('chase_far_route', 'a far chase took a faster route (roads or firmer ground) instead of the straight line')
      self._path = path
      self._stonehearth_expanded_route_path = path
      self._target_location_history = {}
      self._last_recalculated_target_location = self._target:add_component('mob'):get_world_location()
      self._mover_stop_time = radiant.gamestate.now()
      self:_destroy_mover()
      self._is_suspended = false
      self._ai:resume('restarting mover')
   end
   local function maybe_route(self)
      if not (rawget(self, '_selected_to_run') and rawget(self, '_ai') and rawget(self, '_path')) then
         return
      end
      if rawget(self, '_stonehearth_expanded_repath') then
         return                                          -- chase_repath's search runs: one search at a time
      end
      local now = radiant.gamestate.now()
      local pending = rawget(self, '_stonehearth_expanded_route')
      local since = rawget(self, '_stonehearth_expanded_route_t')
      if pending then
         if since and now - since < ROUTE_TIMEOUT_MS then
            return
         end
         drop(self, pending)
         st.ended = st.ended + 1
      end
      if since and now - since < ROUTE_INTERVAL_MS then
         return
      end
      if not far_and_hostile(self) then
         return
      end
      local pf = _radiant.sim.create_astar_path_finder(self._entity, 'chase entity route')
      local id = (rawget(self, '_stonehearth_expanded_route_id') or 0) + 1
      self._stonehearth_expanded_route, self._stonehearth_expanded_route_t, self._stonehearth_expanded_route_id = pf, now, id
      -- the callbacks hold the chase and the search's number, never the path finder (see chase_repath: the engine keeps
      -- them in the registry until the path finder's destructor)
      local function current()
         local p = rawget(self, '_stonehearth_expanded_route')
         if p ~= nil and rawget(self, '_stonehearth_expanded_route_id') == id then return p end
         return nil
      end
      local oks, err = pcall(function()
            pf:set_solved_cb(function(found)
                  local p = current()
                  if p ~= nil then
                     local okp, perr = pcall(on_solved, self, p, found)
                     if not okp then log('chase_far_route: error ' .. tostring(perr)) end
                  end
                  return true
               end)
            pf:set_search_exhausted_cb(function()
                  local p = current()
                  if p ~= nil then
                     drop(self, p)
                     st.ended = st.ended + 1
                  end
               end)
            pf:add_destination(self._target)
            pf:start()
         end)
      if not oks then
         drop(self, pf)
         st.ended = st.ended + 1
         log('chase_far_route: a route search failed to start: ' .. tostring(err))
         return
      end
      st.started = st.started + 1
      if st.started == 1 or st.started % 100 == 0 then
         log(string.format('chase_far_route: %d route searches started, %d routes taken, %d straight lines kept (faster or as fast), %d re-aims kept on a route, %d no longer needed',
               st.started, st.taken, st.kept_straight, st.kept_route, st.stale))
      end
   end
   local inner_try, stock_should, stock_destroy_pf = CE._try_recalculate_path, CE._should_start, CE._destroy_path_finder
   local function try_route(self)
      local path = inner_try(self)
      if path ~= nil then
         local route = rawget(self, '_stonehearth_expanded_route_path')
         if route ~= nil and rawequal(rawget(self, '_path'), route) then
            local target_loc = radiant.entities.get_world_grid_location(self._target)
            local finish = route:get_finish_point()
            if target_loc and finish and ground_gap_sq(finish, target_loc) <= ROUTE_STALE_SQ and far_and_hostile(self) then
               st.kept_route = st.kept_route + 1
               return nil                                -- [stonehearth_expanded] keep walking the faster route
            end
         end
      end
      local okr, err = pcall(maybe_route, self)
      if not okr then log('chase_far_route: error ' .. tostring(err)) end
      return path
   end
   CE._try_recalculate_path = try_route
   CE._should_start = function(self, entity, args, ...)
      local r = stock_should(self, entity, args, ...)
      if r then
         local okr, err = pcall(maybe_route, self)
         if not okr then log('chase_far_route: error ' .. tostring(err)) end
      end
      return r
   end
   CE._destroy_path_finder = function(self, ...)
      local pf = rawget(self, '_stonehearth_expanded_route')
      if pf then
         self._stonehearth_expanded_route = nil
         pcall(pf.stop, pf)
      end
      self._stonehearth_expanded_route_path = nil
      return stock_destroy_pf(self, ...)
   end
   GP.chase_far_try = try_route
   log(string.format('chase_far_route: on (a hostile chase more than %d blocks away takes an A* route when it is at least %d %% faster than the straight line)',
         ROUTE_FAR, math.floor((1 - ROUTE_GAIN) * 100 + 0.5)))
end

-- FIX chase_continue_path (GAMEPLAY: combat movement; the twin) stock chase_entity_action.lua:350-366, ChaseEntity:run's
-- arrival callback. A walker that reaches the end of a path to an older spot of the target (a partial path) asks
-- _try_recalculate_path for the next part; a found path only sets `finished = false` (:356) and is never stored, so the
-- next mover (:347) is built on the OLD path, which ends where the walker already stands: it arrives at once, and the
-- walker re-asks every time, or (when that arrival comes during mover:start) waits suspended until the target moves
-- again: the chaser stands still next to where the target was. Now a path found while the chase runs is stored as the
-- chase's path, so the next mover walks it (what stock's own target-moved restart does, :111). A found path that ends
-- where the walker already stands is not handed on (nothing to walk; the chase then ends and the AI thinks again, as
-- stock does when nothing is found).
GP.chase_continue_path = function()
   local other_early = PAIRS.early('chase_continue_path')
   if other_early then
      return other_early
   end
   if config('chase_continue_path', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.chase_continue_path = false; default true)'
   end
   local CE = chase_class()
   if not CE then
      return 'ChaseEntity not found'
   end
   local other_mod = PAIRS.pair('chase_continue_path', CE.run)
   if other_mod then
      return other_mod
   end
   if not chase_try_known(CE, GP.chase_far_try) or not same_span(CE.run, GP.FILES.chase, CHASE_RUN[1], CHASE_RUN[2]) then
      return 'ChaseEntity:run / _try_recalculate_path are not the stock ones (' .. GP.FILES.chase .. ':277-399, 142-154)'
   end
   local inner_try = CE._try_recalculate_path
   CE._try_recalculate_path = function(self)
      local path = inner_try(self)
      if path ~= nil and rawget(self, '_selected_to_run') and rawget(self, '_mover') ~= nil then
         local here = rawget(self, '_entity') and radiant.entities.get_world_grid_location(self._entity)
         local finish = path:get_finish_point()
         if here and finish and finish.x == here.x and finish.y == here.y and finish.z == here.z then
            return nil                                   -- [stonehearth_expanded] nothing left to walk
         end
         if not rawequal(rawget(self, '_path'), path) then
            gp_ran('chase_continue_path', 'a chase walks the next part of its path instead of the old one')
         end
         self._path = path                               -- [stonehearth_expanded] stock: the next mover gets the old path
      end
      return path
   end
   log('chase_continue_path: on (a chase that reaches the end of a partial path walks the found next part)')
end

stonehearth_expanded_bugfix._fix_chase_far_route = function() return GP.chase_far_route() end
stonehearth_expanded_bugfix._fix_chase_continue_path = function() return GP.chase_continue_path() end
end)()
-- -----------------------------------------------------------------------------------------------------------------------
local ORDER = { 'missing_effect', 'clock_repair', 'cooldown_stall', 'death_effect_unplaced', 'ai_destroyed_task_group',
                'stale_target_drop', 'speed_cap', 'chase_repath', 'target_table_untrace', 'threat_menace_listener', 'combat_music_threat',
                'faction_destroyed_listeners',   -- after combat_music_threat (it recognises that fix's replacement)
                'drop_all_once', 'heal_score_gone', 'healer_observer_cleanup', 'rescue_order_done', 'rescue_firepit_filter', 'raider_give_up', 'campaign_subtype_late', 'feed_data_missing',
                'ladder_worker_unplaced', 'sleep_interrupted_rest', 'path_backoff_per_target', 'ingredient_no_conversation', 'ingredient_search_busy',
                'crafter_ladders',
                'nearby_search_early_finish', 'social_value_missing', 'combat_shuffle_level',
                'combat_shuffle_offworld',   -- after combat_shuffle_level (that one pins _choose_destination, this one wraps it)
                'combat_keep_backpack',
                'panic_second_threat', 'permit_earliest_expiry', 'safety_point_shared',
                'talk_under_orders',   -- after social_value_missing (it wraps that guard's wrapper)
                'opinion_keep_extreme', 'nearby_items_early_end', 'jungle_day_restore', 'jungle_day_repeat', 'gift_letter_expiry',
                'gift_letter_expired_repair', 'formation_speed_nan', 'immigrant_fallback_restore', 'pasture_feed_spot', 'territory_batch',
                'lent_worker_items', 'raid_count_after_load', 'level_cap_on_big_xp', 'food_quality_first',
                'desires_tracker_log_warn', 'daily_report_bulletin_pair', 'worldgen_flora_leftovers', 'party_attack_hostile_only',
                'commands_restore_state', 'titan_summon_cancel', 'player_color_release', 'backpack_unload_wait', 'dispatch_abandon_keep',
                'build_site_drops', 'sleep_off_build_site',
                'wrong_material_backpack',   -- after build_site_drops (calls its run wrapper for the ground drop)
                'idle_drop_grace',
                'task_start_backpack',   -- after build_site_drops (accepts its wrapper of DropCarryingNow:run)
                'backpack_to_storage',   -- after combat_keep_backpack, idle_drop_grace (accepts their wrappers), task_start_backpack
                'unreachable_storage_warning',
                'combat_order_probe',
                'combat_order_probe_path',   -- after path_backoff_per_target (accepts its start / stop wrappers)
                'combat_order_probe_reach',
                'kite_finish',
                'order_hold',
                'party_spot_fallback',
                'topo_probe',   -- after combat_order_probe_reach (accepts its wrapper of WaitUntilReachable:start_thinking)
                'remove_children_gone', 'storage_filter_dead_item', 'cancel_rescue_task', 'join_combat_offworld',
                'water_top_layer_height', 'reembark_reject_once', 'sleep_alarm_sweep', 'calendar_whole_units',
                'ladder_builder_requests', 'teleport_cooldown_alarm', 'hostility_memo_dead', 'trade_release_once',
                'trade_empty_request', 'harvest_crop_gone', 'ingredient_pack_match', 'fixture_ghost_cancel',
                'sales_shelf_root_quality',
                'placed_count_nil_uri', 'restore_pile_release',
                'trap_spawn_ground', 'shuffle_list_uniform', 'scenario_random_order', 'storm_pick_town', 'stairs_hole_keep',
                'stairs_material_change',
                'chase_far_route', 'chase_continue_path' }   -- (the two chase fixes after chase_repath, continue_path last)
local APPLY = { missing_effect = fix_missing_effect, clock_repair = fix_clock_repair, cooldown_stall = fix_cooldown_stall,
                death_effect_unplaced = fix_death_effect_unplaced, ai_destroyed_task_group = fix_ai_destroyed_task_group,
                stale_target_drop = fix_stale_target_drop, speed_cap = fix_speed_cap,
                chase_repath = fix_chase_repath, target_table_untrace = fix_target_table_untrace, threat_menace_listener = fix_threat_menace_listener,
                combat_music_threat = fix_combat_music_threat,
                faction_destroyed_listeners = fix_faction_destroyed_listeners,
                drop_all_once = fix_drop_all_once, heal_score_gone = fix_heal_score_gone, healer_observer_cleanup = fix_healer_observer_cleanup,
                rescue_order_done = fix_rescue_order_done,
                rescue_firepit_filter = stonehearth_expanded_bugfix._fix_rescue_firepit_filter,
                raider_give_up = fix_raider_give_up,
                campaign_subtype_late = fix_campaign_subtype_late,
                feed_data_missing = fix_feed_data_missing, ladder_worker_unplaced = fix_ladder_worker_unplaced, ingredient_no_conversation = fix_ingredient_no_conversation,
                ingredient_search_busy = stonehearth_expanded_bugfix._fix_ingredient_search_busy,
                crafter_ladders = stonehearth_expanded_bugfix._fix_crafter_ladders,
                sleep_interrupted_rest = fix_sleep_interrupted_rest, path_backoff_per_target = fix_path_backoff_per_target,
                nearby_search_early_finish = fix_nearby_search_early_finish, social_value_missing = fix_social_value_missing,
                combat_shuffle_level = fix_combat_shuffle_level, combat_keep_backpack = fix_combat_keep_backpack,
                panic_second_threat = fix_panic_second_threat, permit_earliest_expiry = fix_permit_earliest_expiry,
                safety_point_shared = fix_safety_point_shared, talk_under_orders = fix_talk_under_orders,
                opinion_keep_extreme = fix_opinion_keep_extreme, nearby_items_early_end = fix_nearby_items_early_end,
                jungle_day_restore = fix_jungle_day_restore, jungle_day_repeat = fix_jungle_day_repeat,
                gift_letter_expiry = fix_gift_letter_expiry, gift_letter_expired_repair = fix_gift_letter_expired_repair,
                formation_speed_nan = fix_formation_speed_nan, immigrant_fallback_restore = fix_immigrant_fallback_restore,
                pasture_feed_spot = fix_pasture_feed_spot,
                territory_batch = fix_territory_batch, lent_worker_items = fix_lent_worker_items,
                raid_count_after_load = fix_raid_count_after_load, level_cap_on_big_xp = fix_level_cap_on_big_xp,
                food_quality_first = fix_food_quality_first,
                desires_tracker_log_warn = fix_desires_tracker_log_warn,
                daily_report_bulletin_pair = fix_daily_report_bulletin_pair,
                worldgen_flora_leftovers = fix_worldgen_flora_leftovers,
                party_attack_hostile_only = fix_party_attack_hostile_only,
                commands_restore_state = fix_commands_restore_state, titan_summon_cancel = fix_titan_summon_cancel,
                player_color_release = fix_player_color_release, backpack_unload_wait = fix_backpack_unload_wait,
                dispatch_abandon_keep = fix_dispatch_abandon_keep,
                build_site_drops = fix_build_site_drops, sleep_off_build_site = fix_sleep_off_build_site,
                wrong_material_backpack = fix_wrong_material_backpack, idle_drop_grace = fix_idle_drop_grace,
                task_start_backpack = stonehearth_expanded_bugfix._fix_task_start_backpack,
                backpack_to_storage = stonehearth_expanded_bugfix._fix_backpack_to_storage,
                unreachable_storage_warning = fix_unreachable_storage_warning,
                combat_order_probe = stonehearth_expanded_bugfix._fix_combat_order_probe,
                combat_order_probe_path = stonehearth_expanded_bugfix._fix_combat_order_probe_path,
                combat_order_probe_reach = stonehearth_expanded_bugfix._fix_combat_order_probe_reach,
                kite_finish = stonehearth_expanded_bugfix._fix_kite_finish,
                order_hold = stonehearth_expanded_bugfix._fix_order_hold,
                party_spot_fallback = stonehearth_expanded_bugfix._fix_party_spot_fallback,
                topo_probe = stonehearth_expanded_bugfix._fix_topo_probe }
;(function()   -- The other mod (0.99.1) comparison fixes (a function: a loop here would add main-chunk locals, at most 200)
   for _, name in ipairs({ 'remove_children_gone', 'storage_filter_dead_item', 'cancel_rescue_task', 'combat_shuffle_offworld',
                           'join_combat_offworld', 'water_top_layer_height', 'reembark_reject_once', 'sleep_alarm_sweep',
                           'calendar_whole_units', 'ladder_builder_requests', 'teleport_cooldown_alarm', 'hostility_memo_dead',
                           'trade_release_once', 'trade_empty_request', 'harvest_crop_gone', 'ingredient_pack_match',
                           'fixture_ghost_cancel', 'sales_shelf_root_quality',
                           'placed_count_nil_uri', 'restore_pile_release',
                           'trap_spawn_ground', 'shuffle_list_uniform', 'scenario_random_order', 'storm_pick_town', 'stairs_hole_keep',
                           'stairs_material_change',
                           'chase_far_route', 'chase_continue_path' }) do
      APPLY[name] = stonehearth_expanded_bugfix['_fix_' .. name]
   end
end)()
stonehearth_expanded_bugfix._fix_blueprint_fixup = fix_blueprint_fixup             -- (offline test; applied at load, below)
stonehearth_expanded_bugfix._fixes = APPLY

function stonehearth_expanded_bugfix:_apply()
   for _, name in ipairs(ORDER) do
      local ok, err = pcall(APPLY[name])
      if not ok then
         log(name .. ': NOT applied (error: ' .. tostring(err) .. ')')
      elseif err == PAIRS.LATER then
         log(name .. ': another mod is installed: decided at the first game loop, after its install')
      elseif err then
         log(name .. ': NOT applied (' .. tostring(err) .. ')')
      else
         log(name .. ': applied')
      end
   end
   -- the fixes that stood down for "another mod is installed": is the other mod's fix of the bug in the slot once everything is installed?
   if #PAIRS.order > 0 and type(radiant.on_game_loop_once) == 'function' then
      radiant.on_game_loop_once('stonehearth_expanded_bugfix twin check', PAIRS.check)
   end
   -- animal_despawn was applied (or not) when this file loaded; report it here with the others. With the other mod (its global
   -- here now, or in the mod list) every part stays in (best-of-2 (b)); the other mod's fix is taken out of ACE's mission
   -- roles at the first game loop, after the other mod's install in either order (AD.take_v502).
   if AD.on and (rawget(_G, PAIRS.OTHER_MOD) ~= nil or ad_other_in_mod_list()) and type(radiant.on_game_loop_once) == 'function' then
      radiant.on_game_loop_once('stonehearth_expanded_bugfix animal_despawn (after the other mod)', function()
            local ok, msg, kept = pcall(AD.take_v502)
            if not ok then
               log('animal_despawn: the other mod\'s fix left in place (error: ' .. tostring(msg) .. ')')
            elseif kept then
               log('animal_despawn: the other mod\'s fix left in place (' .. tostring(msg) .. ')')
            else
               log('animal_despawn: ' .. tostring(msg))
            end
         end)
   end
   -- Hunter Tweaks (cy_hunter_changes) in the mod list: at the first game loop, after its patch went in, ours stands
   -- down for The Hunter's hunt animals it tags itself (AD.take_cy_spawn)
   if AD.on and AD.mod_installed(AD.CY_MOD) and type(radiant.on_game_loop_once) == 'function' then
      radiant.on_game_loop_once('stonehearth_expanded_bugfix animal_despawn (with Hunter Tweaks)', function()
            local ok, msg = pcall(AD.take_cy_spawn)
            log('animal_despawn: ' .. (ok and tostring(msg) or ('with Hunter Tweaks: not set up (error: ' .. tostring(msg) ..
                  '); ours tags The Hunter\'s hunt animals as usual')))
         end)
   end
   if AD.on then
      log('animal_despawn: applied at load (' .. AD.summary .. '); switch ' ..
            (AD.active() and 'on' or 'off (no new tags and no old-save clean-up until it is turned on; the pet clean-up and the guard stay on for animals already tagged)') ..
            ' (Settings > Gameplay, mods.stonehearth_expanded_bugfix.animal_despawn, read live; unset: ' ..
            tostring(AD.default) .. ', ' .. tostring(AD.default_src) .. ')')
   else
      log('animal_despawn: NOT applied (' .. tostring(AD.load_result) .. ')')
   end
   if STORAGE_FIX.result then
      log('storage_count_repair: NOT applied (' .. tostring(STORAGE_FIX.result) .. ')')
   else
      log('storage_count_repair: applied at load')
   end
   if TRACKER_FIX.result then
      log('tracker_quality_loop: NOT applied (' .. tostring(TRACKER_FIX.result) .. ')')
   else
      log('tracker_quality_loop: applied at load')
   end
   if ATTRIBUTES_FIX.result then
      log('attributes_untyped_entries: NOT applied (' .. tostring(ATTRIBUTES_FIX.result) .. ')')
   else
      log('attributes_untyped_entries: applied at load')
   end
   -- blueprint_fixup was applied (or not) when this file loaded, too
   if BP_FIXUP.result then
      log('blueprint_fixup: NOT applied (' .. tostring(BP_FIXUP.result) .. ')')
   else
      log('blueprint_fixup: applied at load (' .. tostring(BP_FIXUP.mode) .. ')' .. (BP_FIXUP.late and ' (late: the building service already existed, so a load that already started is not covered)' or ''))
   end
end

-- blueprint_fixup applies at load as well: the building service is made in stonehearth's radiant:init, before
-- radiant:required_loaded (baked, this file loads at the end of stonehearth_server.lua, before that event)
do
   BP_FIXUP.late = type(stonehearth) == 'table' and rawget(stonehearth, 'building') ~= nil
   local ok, why = pcall(fix_blueprint_fixup)
   BP_FIXUP.result = (not ok and ('error: ' .. tostring(why))) or why
end

-- storage_count_repair applies at load too (storages are restored with the save, after this file loads)
do
   local ok, why = pcall(fix_storage_count_repair)
   STORAGE_FIX.result = (not ok and ('error: ' .. tostring(why))) or why
end

-- tracker_quality_loop applies at load too (see its section: trackers take the method when they activate)
do
   local ok, why = pcall(fix_tracker_quality_loop)
   TRACKER_FIX.result = (not ok and ('error: ' .. tostring(why))) or why
end

-- attributes_untyped_entries applies at load too (attributes components are restored with the save, after this file loads)
do
   local ok, why = pcall(fix_attributes_untyped_entries)
   ATTRIBUTES_FIX.result = (not ok and ('error: ' .. tostring(why))) or why
end

-- animal_despawn applies right here, at load (see its section)
do
   local ok, why = pcall(fix_animal_despawn)
   AD.load_result = (not ok and ('error: ' .. tostring(why))) or why
   if not ok then
      AD.on = false
   end
end
radiant.events.listen(radiant, 'radiant:game_loaded', function()
      if not AD.on then
         return
      end
      if AD.active() then
         AD.on_game_loaded()
      else
         log('animal_despawn: switched off (Settings > Gameplay); no old-save clean-up at this load')
      end
      local hours = tonumber(number_config('animal_despawn_census', 0))
      if hours and hours > 0 then
         AD.start_census(hours)
      end
   end)

radiant.events.listen(radiant, 'radiant:required_loaded', stonehearth_expanded_bugfix, stonehearth_expanded_bugfix._apply)

return stonehearth_expanded_bugfix
