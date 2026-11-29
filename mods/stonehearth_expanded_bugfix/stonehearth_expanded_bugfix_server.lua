-- Stonehearth Expanded bug guards: stock (base game / radiant) script errors that abort an action, fixed on the error path only.
-- Stock code only (user rule 2026-11-19: ACE-specific guards go to stonehearth_expanded_ace). Each guard replaces a stock function
-- only if it is exactly the stock 1.1.0.949 one (source file + line span); when the error would not happen it runs the
-- stock code with the same calls. Stands down if AOC is installed (AOC has its own versions). Written from the stock
-- files and our own logs only (the bug list comes from docs\aoc_vanilla_bugs.md, AOC's README in our words; no AOC code).
-- Baked into stonehearth.smod as stonehearth/stonehearth_expanded/bugfix_server.lua (patches\smod_add.txt, loaded by the patched
-- stonehearth_server.lua); this file in mods\stonehearth_expanded_bugfix stays the single source, and a deployed dev copy next to the
-- baked one does nothing. Settings (user_settings.json, optional): mods.stonehearth_expanded_bugfix.<guard> = false switches it off.
--
--   missing_effect  (AOC README V-1122) radiant effect_tracks.lua:16-191 EffectTracks:__init: an effect whose JSON file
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
--   clock_repair    (AOC README V-995; docs\clock_wrap.md) radiant time_tracker_controller.lua:129-132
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
--   animal_despawn  (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.animal_despawn = false; docs\animal_despawn.md) leftover
--                   animals: hunt animals of game-master missions for npc 'animals' (Northern Alliance hunting, ACE's
--                   additions, the hunter mod) are never removed; a critter freed from a trap (zone removed, trap
--                   killed or re-armed) roams for good. Both now get the stock despawn buffs at spawn / release (the
--                   rule of the user's mod hunting_for_all_v2); a tamed pet drops both despawn buffs; the stock
--                   despawn action never takes a pet or a pastured, trapped / carried or fighting animal, nor one
--                   marked for a town task (a hunt mark); a create_camp's citizens (care_cats) are not tagged. Applied at
--                   load (before ACE wraps create_citizens / convert_to_pet). Old saves: cleaned up too (on by default since 2026-11-22,
--                   user; off: mods.stonehearth_expanded_bugfix.animal_despawn_old_saves = false: report only).
--   speed_cap       (on by default since 2026-11-22, user; GAMEPLAY; off: mods.stonehearth_expanded_bugfix.speed_cap = false; play-test note 26,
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
--                   a log of what it would change; our catalogue B11, AOC README V-926, the ACE "combat music without a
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
--   drop_all_once   (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.drop_all_once = false; AOC list V-1058, catalogue C12; stock
--                   games only, stands down under ACE: stonehearth_expanded_ace drop_all_once) moving a full crate set
--                   off one drop_all per item, each placing all of them; now the first call alone places each item.
--   heal_score_gone (AOC list V-940, catalogue E16) stock find_healable_target_observer.lua: an async 'modify' for a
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
--   raider_give_up  (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.raider_give_up = false; dev-comment bug #7) stock
--                   raid_timeout_observer.lua: a departing raider that cannot reach its exit never leaves and keeps
--                   path-searching when the base game's in-place fallback (every monster has it) keeps
--                   restarting, e.g. after loads; now, one game day after the depart started (a saved deadline), it
--                   plays the depart effect and is removed. Only NPCs the game meant to leave, never the player's.
--   campaign_subtype_late (AOC list V-950, catalogue H4) stock game_master.lua set_campaign_completed: a campaign
--                   added after the save was made raised "table index is nil" when it finished (its subtype was not in
--                   the save's map); it is now looked up in the current index on that path only. Error path only.
--   feed_data_missing (AOC list V-1121, catalogue G3) stock eat_feed_adjacent_action.lua: food without animal feed data
--                   (ACE's grass seed, matched by the graze search) raised a script error on every try; the eat action
--                   now aborts the stock way instead. Error path only.
--   ladder_worker_unplaced (AOC list V-1120, catalogue F8) stock build / teardown ladder actions indexed the worker's
--                   world location without a check (a worker not in the world raised); they now abort first. Error path.
--   ingredient_no_conversation (AOC list V-1148, catalogue E16; stock games: ACE overrides the file, see
--                   stonehearth_expanded_ace PATCH 33) a crafter without a conversation component raised in the
--                   ingredient timeout handler; it now counts as not talking. Error path only.
--   sleep_interrupted_rest (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.sleep_interrupted_rest = false; AOC list V-958,
--                   catalogue E8) a sleep stopped before the hearthling lay down counted as a full rest, measured from
--                   the previous sleep's start (never cleared); the start is now cleared once used.
--   path_backoff_per_target (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.path_backoff_per_target = false; AOC list V-821,
--                   catalogue D1) the wait after failed path searches (up to 30 s) was counted per AI action, so
--                   unreachable items delayed searches for reachable ones; it is now counted per destination.
--   nearby_search_early_finish (on by default, GAMEPLAY, rare; off: mods.stonehearth_expanded_bugfix.nearby_search_early_finish = false; our finding
--                   under catalogue C11, not AOC's V-878; stock games: ACE overrides the file, see stonehearth_expanded_ace
--                   PATCH 37) a restock nearby-item search that had already ended still started a storage search (which
--                   could add a late item to the errand) or a 30-minute timeout; now it starts neither.
--   social_value_missing (AOC list V-1123, catalogue E16) the talk-starting AI action read the social_satisfaction
--                   resource unchecked, so a creature whose social component has no such resource failed on each of its
--                   thinks; such a creature now just never starts a talk. Error path.
--   combat_shuffle_level (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.combat_shuffle_level = false; AOC list V-180, catalogue D6)
--                   a fighter's sidestep between swings could pick a spot 2+ blocks below or above (off a wall); such
--                   spots are no longer used.
--   combat_keep_backpack (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.combat_keep_backpack = false; AOC list V-839, catalogue D6)
--                   a fighter that fell back to patrol or idle while it still had a live target emptied its backpack on
--                   the ground; the backpack now stays packed until the fight is over.
--   panic_second_threat (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.panic_second_threat = false; AOC list V-1057, catalogue
--                   D7) the end of a flight cleared the threat even when a second attacker had replaced it meanwhile; a
--                   newer threat now stays and the citizen flees from it next.
--   permit_earliest_expiry (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.permit_earliest_expiry = false; AOC list V-973,
--                   catalogue E7) a full work project (mining zone, building) waited for the LAST released worker permit
--                   to run out before it took a new worker; it now opens at the first one.
--   safety_point_shared (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.safety_point_shared = false; AOC list V-1115, catalogue
--                   E9) a safety point reserved by any hearthling was invisible to the town alarm, so citizens stood in
--                   combat stance; the search now accepts reserved points.
--   talk_under_orders (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.talk_under_orders = false; AOC list V-923, catalogue E10)
--                   units under a player combat order started or joined talks and walked off; they no longer do.
--   opinion_keep_extreme (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.opinion_keep_extreme = false; AOC list V-554, catalogue
--                   E11) the Opinionated trait re-rolled every opinion at random (its helper got its arguments shifted);
--                   strong opinions now stay.
--   nearby_items_early_end (AOC list V-878, catalogue C11) a nearby-item search that ended while it was being set up
--                   raised a script error and left its callbacks on the shared search for good; that callback now does
--                   nothing after the end, so the search is cleaned up as usual. Error path only.
--   jungle_day_restore (on by default, GAMEPLAY; off: mods.stonehearth_expanded_bugfix.jungle_day_restore = false; dev-comment #6) Jungle Day (Cheer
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
--   immigrant_fallback_restore (mods.stonehearth_expanded_bugfix.immigrant_fallback_restore = false; default true; forum 2b #12; ACE's lone
--                   wanderer: stonehearth_expanded_ace PATCH 54, the same key) an immigrant search resumed after a load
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
--   faction_destroyed_listeners (on by default, error path; off: mods.stonehearth_expanded_bugfix.faction_destroyed_listeners = false; AOC list
--                   V-1277) a removed multiplayer player's population kept its listeners; an amenity change, entity
--                   destroyed or engagement report delivered after its removal raised "index field 'threat_data'". Those
--                   now return for a population whose threat datastore is gone (combat_music_threat's replacements too).
--   desires_tracker_log_warn (on by default, error path; off: mods.stonehearth_expanded_bugfix.desires_tracker_log_warn = false; AOC list V-1224)
--                   taking a need off the town's list more often than it was put on called log:warn, which loggers do not
--                   have (a script error in the caller); it now writes the same text as a warning.
--   attributes_untyped_entries (on by default, error path; off: mods.stonehearth_expanded_bugfix.attributes_untyped_entries = false; AOC list
--                   V-1276) a block in a mod's "stonehearth:attributes" JSON that is not an attribute (no type, no value)
--                   stopped the entity's attribute restore at load; it is now skipped. Applied at load.
--   daily_report_bulletin_pair (on by default, exact, save size; off: mods.stonehearth_expanded_bugfix.daily_report_bulletin_pair = false; AOC
--                   list V-1238) every finished daily report and its bulletin held each other and stayed in every save; a
--                   finished report now drops its bulletin. Forward only (old ones stay). Beta 3: applies in ACE games too
--                   (ACE's class library keeps destroy as __user_destroy; beta 2 stood down there).
--   worldgen_flora_leftovers (on by default, new worlds only; off: mods.stonehearth_expanded_bugfix.worldgen_flora_leftovers = false; AOC list
--                   V-1227) world generation kept every tree / bush / plant / boulder that did not fit, unplaced, in the
--                   save; such an entity is now destroyed at once (same random draws, same world). No sweep of saves.
--   party_attack_hostile_only (on by default, GAMEPLAY, user decision 2026-11-23; off: mods.stonehearth_expanded_bugfix.party_attack_hostile_only
--                   = false) a party could be ordered to attack its own or friendly units, trees, furniture or itself; a
--                   party attack order now needs a target that is hostile and can be killed (ACE upstream 05448f85's rule,
--                   MIT; stock and ACE 0.9.6.21b games; stands down once ACE ships its own).
--   commands_restore_state (on by default, GAMEPLAY; AOC list V-661, catalogue H4) stock commands_component.lua restore:
--                   a base command (nearly every command) lost its saved enabled / locked state and event data at every
--                   load (add_command refuses a command already re-added); the saved values are now moved over to it.
--   titan_summon_cancel (on by default, GAMEPLAY; AOC list V-505, catalogue H4) stock wait_for_requirements_met_encounter:
--                   the titan waits listened for stonehearth:summon_titan on the population, but it is sent to the game
--                   master, so the placement instructions still showed after the summon; now heard on both.
--   player_color_release (error path; AOC list V-621, catalogue I1) stock client_state_service.lua: a player who left
--                   (or changed colour) kept the colour booked, so after enough of them a join found no free colour and
--                   raised; leaving frees it, a change moves it, a join with none free drops absent players' bookings.
--   backpack_unload_wait (on by default, GAMEPLAY; AOC list V-838, catalogue C5) the stock-game twin of
--                   stonehearth_expanded_ace PATCH 35: a backpack unload gives each item 5 s to plan instead of 2 s.
--   build_site_drops (on by default, GAMEPLAY; user request 2026-11-26) an item a citizen puts down where it stands (drop
--                   now: sleep, combat, eating, a job change, idle; a builder's wrong material; incapacitation's carried,
--                   backpack and equipment items; leaving the town) inside an active building's box (bounds + 2) is placed
--                   at the nearest spot outside it. Deliberate placements unchanged. ACE's equipment drop: PATCH 109.
--   sleep_off_build_site (on by default, GAMEPLAY; AOC list E13, user decision 2026-11-26) an exhausted citizen without a
--                   bed, standing on an active build site, first walks to the nearest spot outside it the topology
--                   connects, then lies down; else where it stands, as stock. ACE's pass-out: PATCH 108.
--   unreachable_storage_warning (a Settings entry from Beta 4: Gameplay > "Stonehearth Expanded"; applies at once;
--                   OFF by default (opt-in, user 2026-11-28; stonehearth/stonehearth_expanded/defaults.json); switch:
--                   mods.stonehearth_expanded_bugfix.unreachable_storage_warning; a WARNING only, user decision 2026-11-26; AOC list C13 /
--                   V-844) a placed storage nobody can stand next to is never used, silently; its storage window now
--                   says "Nobody can reach this storage" (only there: no notification, no marker), gone once it is
--                   reachable again. The engine's own topology about the storage's adjacent cells (the region the
--                   restock errands' are_connected uses), strict-aware: reachable = strictly connected; unreachable =
--                   no standable cell next to it, or every citizen a definite "no"; a queued colouring = no verdict
--                   (Beta 3 shipped it off because the non-strict answer said "connected" while recolouring). A few
--                   storages every 2 s. Stock and ACE games alike (the window part: baked
--                   stonehearth/ui/stonehearth_expanded/storage_unreachable.js).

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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if not config('clock_repair', true) then
      return 'off (mods.stonehearth_expanded_bugfix.clock_repair = false)'
   end
   local ok, TT = pcall(radiant.mods.require, 'radiant.controllers.time_tracker_controller')
   if not ok or type(TT) ~= 'table' then
      return 'TimeTracker not found'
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('cooldown_stall', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.cooldown_stall = false; default true)'
   end
   local ok, W = pcall(radiant.mods.load_script, COOLDOWN_FILE)
   if not ok or type(W) ~= 'table' then
      return 'WaitForGlobalAttackCooldown not found'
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if not config('death_effect_unplaced', true) then
      return 'off (mods.stonehearth_expanded_bugfix.death_effect_unplaced = false)'
   end
   local ok, RDE = pcall(radiant.mods.load_script, DEATH_FILE)
   if not ok or type(RDE) ~= 'table' then
      return 'RunDeathEffect not found'
   end
   if not same_span(RDE.run, DEATH_FILE, 8, 20) then
      return 'RunDeathEffect is not the stock one (' .. DEATH_FILE .. ':8-20)'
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if not config('ai_destroyed_task_group', true) then
      return 'off (mods.stonehearth_expanded_bugfix.ai_destroyed_task_group = false)'
   end
   local ok, AIC = pcall(radiant.mods.require, 'stonehearth.components.ai.ai_component')
   if not ok or type(AIC) ~= 'table' then
      return 'AIComponent not found'
   end
   if not same_span(AIC.remove_personal_task_group, AI_FILE, 266, 276) or not same_span(AIC.destroy, AI_FILE, 158, 218) then
      return 'AIComponent is not the stock one (' .. AI_FILE .. ':158-218, 266-276)'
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
-- Everything else is stock. Stock file only (ACE replaces the observer: stonehearth_expanded_ace stale_target_drop_ace); stands down
-- with AOC.
local FTO_FILE = 'stonehearth/ai/observers/find_target_observer.lua'
local function fix_stale_target_drop()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
   if not same_span(FTO._calculate_target_cost_benefit, FTO_FILE, 439, 506)
         or not same_span(FTO._on_sensor_contents_changed, FTO_FILE, 217, 226)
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
   log(string.format('stale_target_drop: on (grace %d s of game simulation)', grace_ms / 1000))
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
-- wraps our create_citizens / convert_to_pet and calls through. Stands down if AOC is in the mod list.
local AD = {
   GML_FILE = 'stonehearth/lib/game_master/game_master_lib.lua',
   TRAP_FILE = 'stonehearth/components/trapping/bait_trap_component.lua',
   PET_FILE = 'stonehearth/components/pet/pet_component.lua',
   DESPAWN_FILE = 'stonehearth/ai/actions/trapping/despawn_action.lua',
   AFTER_DAY = 'stonehearth:buffs:despawn:after_day',
   DESPAWN = 'stonehearth:buffs:despawn',
   PASTURE_TAG = 'stonehearth:pasture_equipment:tag',
   n = { hunt = 0, trap = 0, pet = 0, held = 0, despawned = 0, old_hunt = 0, old_trap = 0 },
   held_why = {},
   on = false,            -- set once a part is applied; false again = every wrapper passes straight through (AOC backstop)
   parts = {},
}
stonehearth_expanded_bugfix._animal_despawn = AD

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
      if AD.on and ctx and ctx.npc_player_id == 'animals' and type(citizens) == 'table' and not ad_camp_member(ctx) then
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
      if AD.on and critter and critter:is_valid() and critter:get_player_id() == 'critters' and not ad_tagged(critter)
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
      if AD.on and e and e:is_valid() and ad_tagged(e) then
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
      if AD.on and entity and entity:is_valid() and ad_is_animal(entity) then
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

local function ad_aoc_in_mod_list()
   local ok, mods = pcall(function() return radiant.resources.get_mod_list() end)
   if not ok or type(mods) ~= 'table' then
      return nil
   end
   for _, name in ipairs(mods) do
      if name == 'aoc' then
         return true
      end
      local ok2, manifest = pcall(function() return radiant.resources.load_manifest(name) end)
      if ok2 and type(manifest) == 'table' and type(manifest.info) == 'table' and manifest.info.namespace == 'aoc' then
         return true
      end
   end
   return false
end

-- applied at load; returns nil when at least one part is on, else why not
local function fix_animal_despawn()
   if config('animal_despawn', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.animal_despawn = false; default true)'
   end
   local aoc = rawget(_G, 'aoc') ~= nil or ad_aoc_in_mod_list()
   if aoc == nil then
      return 'the mod list is not readable at load (AOC unknown)'
   elseif aoc then
      return 'AOC is installed'
   end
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
-- step-down. AOC installed, or standing down: not installed, the field is removed, server and widget are stock.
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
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
   if not same_span(CE._try_recalculate_path, CHASE_FILE, 142, 154) or not same_span(CE._trace_target_location, CHASE_FILE, 89, 140)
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
   log(string.format('chase_repath: on (re-plan when the target is more than %s blocks from the path end)', tostring(far)))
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('target_table_untrace', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.target_table_untrace = false; default true)'
   end
   local ok, TT = pcall(radiant.mods.load_script, TT_FILE)
   if not ok or type(TT) ~= 'table' then
      return 'TargetTable not found'
   end
   local stock_destroy = rawget(TT, '__user_destroy') or TT.destroy      -- (ACE's class library keeps destroy as __user_destroy)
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
local ATE_FILE = 'stonehearth/ai/observers/avoid_threatening_entities_observer.lua'
local function fix_threat_menace_listener()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('threat_menace_listener', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.threat_menace_listener = false; default true)'
   end
   local ok, ATE = pcall(radiant.mods.require, 'stonehearth.ai.observers.avoid_threatening_entities_observer')
   if not ok or type(ATE) ~= 'table' then
      return 'AvoidThreateningEntities not found'
   end
   if not same_span(ATE._observe_threat, ATE_FILE, 235, 256) or not same_span(ATE._unobserve_threat, ATE_FILE, 258, 265)
         or not same_span(rawget(ATE, '__user_destroy') or ATE.destroy, ATE_FILE, 74, 82) then
      return 'AvoidThreateningEntities is not the stock one (' .. ATE_FILE .. ' spans differ)'
   end
   local stock_observe = ATE._observe_threat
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   local mode = config('combat_music_threat', true, function(v) return v == 'log' end)
   local verify = mode == 'log'
   if mode ~= true and not verify then
      return 'off (mods.stonehearth_expanded_bugfix.combat_music_threat = false; default true; "log" = stock behaviour, logs what it would change)'
   end
   local PF = radiant.mods.require('stonehearth.services.server.population.population_faction')
   if type(PF) ~= 'table' or not same_span(PF._update_threat_level, PF_FILE, 963, 983)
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
end

-- GUARD faction_destroyed_listeners (on by default, error path; AOC list V-1277, docs\aoc_0979_changes.md) ----------------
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('faction_destroyed_listeners', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.faction_destroyed_listeners = false; default true)'
   end
   local ok, PF = pcall(radiant.mods.require, 'stonehearth.services.server.population.population_faction')
   if not ok or type(PF) ~= 'table' then
      return 'PopulationFaction not found'
   end
   local music = rawget(stonehearth_expanded_bugfix, '_music_update_threat_level')
   local threat_stock = same_span(PF._update_threat_level, PF_FILE, 963, 983)
   if not threat_stock and not (music ~= nil and PF._update_threat_level == music) then
      return 'PopulationFaction:_update_threat_level is neither the stock one (' .. PF_FILE .. ':963-983) nor combat_music_threat\'s'
   end
   local combat_why
   if rawget(_G, 'stonehearth_ace') ~= nil then          -- (ACE's patching runs on required_loaded too, in hash order)
      combat_why = 'ACE is loaded: its _on_combat_started (ace_population_faction.lua:623-640) is not guarded here'
   elseif not same_span(PF._on_combat_started, PF_FILE, 756, 772) then
      combat_why = 'PopulationFaction:_on_combat_started is not the stock one (' .. PF_FILE .. ':756-772)'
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
         threat_stock and 'stock function guarded' or 'combat_music_threat\'s replacement, guarded there',
         combat_why and ('not guarded here: ' .. combat_why .. (music and '; combat_music_threat\'s handler guards it' or ''))
               or 'stock function guarded'))
end

-- GUARD drop_all_once (on by default, GAMEPLAY) -----------------------------------------------------------------------------------
-- Catalogue C12 (AOC list V-1058; docs\aoc_vanilla_bugs.md). In stock storage_component.lua, emptying a storage that is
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
-- AOC list V-940, catalogue E16 (our words; docs\stock_bug_guards.md "v2 backlog", seen once in rs4xc2). Stock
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

local function fix_heal_score_gone()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if not config('heal_score_gone', true) then
      return 'off (mods.stonehearth_expanded_bugfix.heal_score_gone = false)'
   end
   local ok, FHT = pcall(radiant.mods.require, 'stonehearth.ai.observers.find_healable_target_observer')
   if not ok or type(FHT) ~= 'table' then
      return 'FindHealableTargetObserver not found'
   end
   if not same_span(FHT._update_target_score, HEALER_FILE, 357, 375) or not healer_score_kind(FHT) then
      return 'FindHealableTargetObserver is not the stock one (' .. HEALER_FILE .. ':357-375, 558-613; or with ACE 0.9.6.22\'s '
         .. HEALER_ACE_FILE .. ':138-194)'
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('rescue_order_done', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.rescue_order_done = false; default true)'
   end
   local ok, CSC = pcall(radiant.mods.require, 'stonehearth.services.server.combat_server_commands.combat_server_commands_service')
   if not ok or type(CSC) ~= 'table' then
      return 'CombatServerCommandsService not found'
   end
   if not same_span(CSC._initiate_rescue, COMBAT_ORDERS_FILE, 333, 348)
         or not same_span(CSC._remove_marker, COMBAT_ORDERS_FILE, 446, 484)
         or not same_span(CSC.check_command_complete, COMBAT_ORDERS_FILE, 564, 648)
         or not same_span(CSC._cancel_order_on_entity, COMBAT_ORDERS_FILE, 805, 823) then
      return 'CombatServerCommandsService is not the stock one (' .. COMBAT_ORDERS_FILE .. ':333-348, 446-484, 564-648, 805-823)'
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
-- AOC list V-950, catalogue H4 (our words). Stock campaign_category_manager.lua builds its campaign name -> subtype map
-- (node_name_to_subtype_map, saved) only in create (16-30), from the game-master index of that moment; activate (12-14)
-- reloads the index but never the map. GameMaster:post_activate starts campaigns that were added to the index since
-- (game_master.lua:30-41: a mod or ACE update adds one). When such a campaign finishes, GameMaster:set_campaign_completed
-- (game_master.lua:158-168) gets nil from get_subtype: the completion is not recorded and remove_campaign(nil) raises
-- "table index is nil" (campaign_category_manager.lua:154), so the campaign stays registered as running. Now, on that
-- path only, a name the save's map does not know is looked up in the current game-master index (what create would have
-- stored had the campaign existed then); the campaign is then marked complete and removed under that subtype, with one
-- log line. If the index does not know it either, the completion is skipped (logged) instead of the error. Nothing else
-- changes: get_subtype, the saved map and set_arc_completed stay stock (such a campaign's arcs are still not recorded,
-- as before), and a campaign the map knows takes stock's path. ACE does not replace these functions.
local GM_FILE = 'stonehearth/services/server/game_master/controllers/game_master.lua'
local CAMPAIGN_FILE = 'stonehearth/services/server/game_master/controllers/util/campaign_category_manager.lua'

local function fix_campaign_subtype_late()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if not config('campaign_subtype_late', true) then
      return 'off (mods.stonehearth_expanded_bugfix.campaign_subtype_late = false)'
   end
   local okg, GM = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.game_master')
   local okc, CCM = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.util.campaign_category_manager')
   if not okg or type(GM) ~= 'table' or not okc or type(CCM) ~= 'table' then
      return 'GameMaster / CampaignCategoryManager not found'
   end
   if not same_span(GM.set_campaign_completed, GM_FILE, 158, 168) or not same_span(CCM.get_subtype, CAMPAIGN_FILE, 68, 70)
         or not same_span(CCM.get_gm_index, CAMPAIGN_FILE, 51, 53) then
      return 'the campaign functions are not the stock ones (' .. GM_FILE .. ':158-168, ' .. CAMPAIGN_FILE .. ':51-53, 68-70)'
   end
   local n = { resolved = 0, unknown = 0 }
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
end

-- GUARD feed_data_missing (error path only) ------------------------------------------------------------------------------
-- AOC list V-1121, catalogue G3 (our words). Stock eat_feed_adjacent_action.lua EatFeedAdjacent:run (11-21) reads the
-- food's stonehearth:animal_feed entity data and indexes it (effect_loops, :19) without a check. Food that has no such
-- data raises "attempt to index field '_animal_feed_data'" on every try: under ACE the graze search matches pasture grass
-- by uri prefix, which also takes the grass's seed item (no feed data). The error unwinds the eat action. Now run aborts
-- the action the stock way (ai:abort) before touching the food when there is no feed data, with one log line per food
-- uri: no script error, and stop (ACE's wrapper and stock's) does nothing, as after the error (it only acts when the feed
-- data was read). As stock's run would (:14 always assigns it, nil for such food), run first clears the instance's
-- _animal_feed_data, so a value left over from an earlier run of the same instance cannot make stop eat this food. Food
-- with feed data runs stock's code unchanged. Which food the animal picks is not changed here (ACE's graze filter:
-- docs\aoc_fix_plan.md, G3 batch 2).
local FEED_FILE = 'stonehearth/ai/actions/pasture_animal/eat_feed_adjacent_action.lua'

local function fix_feed_data_missing()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if not config('feed_data_missing', true) then
      return 'off (mods.stonehearth_expanded_bugfix.feed_data_missing = false)'
   end
   local ok, EFA = pcall(radiant.mods.require, 'stonehearth.ai.actions.pasture_animal.eat_feed_adjacent_action')
   if not ok or type(EFA) ~= 'table' then
      return 'EatFeedAdjacent not found'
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
-- AOC list V-1120, catalogue F8 (our words). Stock BuildLadderAdjacent:run (build_ladder_adjacent_action.lua:29-76) and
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
-- AOC list V-1148, catalogue E16 (our words). Stock collect_ingredient.lua CollectIngredient:_stop_searching (49-63), the
-- handler of the crafter's "stop looking for ingredients" timeout, reads self._entity:get_component(
-- 'stonehearth:conversation'):get_target() without a check (:54); a crafter without a conversation component raised in that
-- async handler, so the stuck order was never reset. Now such a crafter counts as not talking (no conversation target),
-- which is what the check is for: stock's handler copied with that one check; with the component, stock's own handler
-- runs. ACE overrides this file with its own copy (fixed by stonehearth_expanded_ace PATCH 33 ingredient_no_conversation);
-- there the loaded function is ACE's, the stock span check fails and this guard stands down by itself.
local COLLECT_FILE = 'stonehearth/ai/actions/collect_ingredient.lua'

local function fix_ingredient_no_conversation()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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

-- GUARD sleep_interrupted_rest (on by default, GAMEPLAY: balance) ------------------------------------------------------------------
-- AOC list V-958, catalogue E8 (our words). Stock sleepiness_observer.lua: start_sleeping (179-201) stores
-- _sv.started_sleeping_time when a hearthling lies down, and nothing ever clears it. Every sleep action's stop calls
-- finish_sleeping (stock sleep_in_bed_adjacent:48, sleep_on_ground_adjacent:17; ACE's stop wrappers), also when the
-- chain stops before the hearthling lay down (alarm, hunger, the bed taken: sleep_in_bed_adjacent_action.lua:29 never
-- reached). _update_sleepiness (241-264) then measures from the PREVIOUS sleep's start, the ratio is capped at 1, and the
-- hearthling counts as fully rested (sleepiness to the rested value, "finished sleeping" thoughts for the old bed, the
-- finished_sleeping event). A sleep stopped in the same tick (duration 0) left the start too, for the next one to use.
-- With mods.stonehearth_expanded_bugfix.sleep_interrupted_rest = true, the start is cleared once a finish has used it, so a stop
-- without a new start counts as no sleep (stock's own "never ran" answer, :242-245). A real sleep, also one resumed after
-- a load (resume_sleeping reads the start while the sleep runs), is measured exactly as before. ACE wraps start_sleeping
-- and finish_sleeping but not _update_sleepiness, so this works under ACE too. Old saves keep one stale start until their
-- first finished sleep.
local SLEEP_FILE = 'stonehearth/ai/observers/sleepiness_observer.lua'

local function fix_sleep_interrupted_rest()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
   local stock_update = SO._update_sleepiness
   local n = { finishes = 0, cleared = 0, not_rest = 0 }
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
      if sv.started_sleeping_time == nil and rawget(self, '_stonehearth_expanded_sleep_used') then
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
   log('sleep_interrupted_rest: on (a sleep stopped before lying down no longer counts as rest)')
end

-- GUARD path_backoff_per_target (on by default, GAMEPLAY: timing) -------------------------------------------------------------------
-- AOC list V-821, catalogue D1 (our words; docs\re_astar_waste.md). Stock find_path_to_entity.lua: before each search,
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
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
   log('path_backoff_per_target: on (the wait after failed path searches is counted per destination)')
end

-- GUARD nearby_search_early_finish (on by default, GAMEPLAY, rare: a finished search stops adding items) -------------------------
-- Our own finding while checking catalogue C11 (AOC list V-878: its script error is in stock get_nearby_items_action.lua
-- and is NOT fixed here; ACE overrides this file, ACE games: stonehearth_expanded_ace PATCH 37). Stock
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
      return 'NearbyItemSearch is not the stock one (' .. NEARBY_FILE .. ':7-88, 103-124; ACE games: stonehearth_expanded_ace nearby_search_early_finish)'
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
-- AOC list V-1123, catalogue E16 (written from the stock file). Stock conversation_initiate_action.lua:
-- _on_social_attr_changed (33-80) runs from start_thinking (10-20) and again whenever the resource changes; it reads the
-- social_satisfaction expendable resource and compares it with the talk threshold (:44-50) with no nil check. Yet
-- social_component.lua post_activate (34-44) is written for creatures that lack the resource (it only sets up the
-- hourly loss when the value exists), which modded creatures do. For those the comparison (or the missing
-- expendable_resources component) raised on each think. The guard treats them like a creature that is not lonely,
-- which is stock's own outcome when no talk is due: a debug progress line, no think output (cleared if one was set),
-- nothing more. Creatures that have the resource run stock's code unchanged. One log line the first time, then every
-- 100th.
local CONVERSATION_FILE = 'stonehearth/ai/actions/conversation/conversation_initiate_action.lua'

local function fix_social_value_missing()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if not config('social_value_missing', true) then
      return 'off (mods.stonehearth_expanded_bugfix.social_value_missing = false)'
   end
   local ok, IC = pcall(radiant.mods.load_script, CONVERSATION_FILE)
   if not ok or type(IC) ~= 'table' then
      return 'InitiateConversation not found'
   end
   if not same_span(IC._on_social_attr_changed, CONVERSATION_FILE, 33, 80) or not same_span(IC.start_thinking, CONVERSATION_FILE, 10, 20) then
      return 'InitiateConversation is not the stock one (' .. CONVERSATION_FILE .. ':10-20, 33-80)'
   end
   local stock_changed = IC._on_social_attr_changed
   local n = 0
   IC._on_social_attr_changed = function(self, ai, entity, args)
      local resources = entity:get_component('stonehearth:expendable_resources')
      if resources == nil or resources:get_value('social_satisfaction') == nil then
         -- (a creature with neither social component gets stock's own "dead" answer, before the resource is read)
         if entity:get_component('stonehearth:social') or entity:get_component('stonehearth:animal_social') then
            n = n + 1
            stonehearth_expanded_bugfix._social_value_missing = n                        -- (offline test)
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
      return stock_changed(self, ai, entity, args)                -- stock's code, unchanged
   end
   stonehearth_expanded_bugfix._social_attr_wrapper = IC._on_social_attr_changed   -- talk_under_orders accepts this wrapper
end

-- GUARD combat_shuffle_level (on by default, GAMEPLAY) ----------------------------------------------------------------------------
-- AOC list V-180, catalogue D6 (our words). Stock combat_idle_shuffle_action.lua: between swings a fighter takes a short
-- sidestep. _choose_destination (52-101) tries four directions; _calculate_destination (103-110) asks
-- radiant.terrain.get_standable_point for the nearest standable spot below or above the proposed point, with no limit on
-- the height difference, and run (31-50) walks there straight (go_toward_location, no path search). On a wall, a ledge
-- or a roof edge that spot can be the ground 2+ blocks below, so the fighter steps off. With
-- mods.stonehearth_expanded_bugfix.combat_shuffle_level = true a spot more than 1 block above or below the fighter's own block counts
-- as no spot for that direction (stock's answer when get_standable_point finds none); the other directions are still
-- tried in stock's order. ACE replaces only _no_shuffle in this file. Counted once per real-time minute.
local SHUFFLE_FILE = 'stonehearth/ai/actions/combat/combat_idle_shuffle_action.lua'

local function fix_combat_shuffle_level()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('combat_shuffle_level', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.combat_shuffle_level = false; default true)'
   end
   local ok, CIS = pcall(radiant.mods.require, 'stonehearth.ai.actions.combat.combat_idle_shuffle_action')
   if not ok or type(CIS) ~= 'table' then
      return 'CombatIdleShuffle not found'
   end
   if not same_span(CIS._calculate_destination, SHUFFLE_FILE, 103, 110) or not same_span(CIS._choose_destination, SHUFFLE_FILE, 52, 101) then
      return 'CombatIdleShuffle is not the stock one (' .. SHUFFLE_FILE .. ':52-110)'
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
-- AOC list V-839, catalogue D6 (our words; the path is our reading of the stock / ACE files, not seen in a log). A fighter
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('combat_keep_backpack', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.combat_keep_backpack = false; default true)'
   end
   local ok1, DBC = pcall(radiant.mods.require, 'stonehearth.ai.actions.drop_backpack_contents_on_ground_action')
   local ok2, DCI = pcall(radiant.mods.require, 'stonehearth.ai.actions.drop_carrying_when_idle_action')
   if not ok1 or type(DBC) ~= 'table' or not ok2 or type(DCI) ~= 'table' then
      return 'DropBackpackContentsOnGround / DropCarryingWhenIdle not found'
   end
   if not same_span(DBC.run, BACKPACK_DROP_FILE, 7, 28) or not same_span(DCI.start_thinking, IDLE_DROP_FILE, 17, 28) then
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
         n.drops_kept = n.drops_kept + 1
         report()
         ai:execute('stonehearth:drop_carrying_now')              -- stock's first step (:9); the backpack stays as it is
         return
      end
      return stock_run(self, ai, entity, args)
   end
   DCI.start_thinking = function(self, ai, entity, args)
      if args and not args.hold_position and not ai.CURRENT.carrying and packed(entity) and fighting(entity) then
         n.idles_kept = n.idles_kept + 1
         report()
         return                                                   -- stock's answer for an empty backpack
      end
      return stock_think(self, ai, entity, args)
   end
   log('combat_keep_backpack: on (a unit with a live target does not empty its backpack on the ground)')
end

-- GUARD panic_second_threat (on by default, GAMEPLAY) -----------------------------------------------------------------------------
-- AOC list V-1057, catalogue D7 (our words). Stock panic_dispatcher.lua runs panic_watcher (its threat = the combat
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('panic_second_threat', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.panic_second_threat = false; default true)'
   end
   local ok1, PW = pcall(radiant.mods.require, 'stonehearth.ai.actions.combat.panic_watcher_action')
   local ok2, SP = pcall(radiant.mods.require, 'stonehearth.ai.actions.combat.stop_panicking_action')
   if not ok1 or type(PW) ~= 'table' or not ok2 or type(SP) ~= 'table' then
      return 'PanicWatcher / StopPanicking not found'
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
-- AOC list V-973, catalogue E7 (our words). Stock worker_permit_manager.lua (mining zones, fabricators, building chunks):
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

local function fix_permit_earliest_expiry()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('permit_earliest_expiry', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.permit_earliest_expiry = false; default true)'
   end
   local ok, WPM = pcall(radiant.mods.require, 'stonehearth.lib.worker.worker_permit_manager')
   if not ok or type(WPM) ~= 'table' then
      return 'WorkerPermitManager not found'
   end
   if not same_span(WPM._start_expire_timer, PERMIT_FILE, 142, 160) or not same_span(WPM._expire_work_permits, PERMIT_FILE, 27, 54)
         or not same_span(WPM.end_working, PERMIT_FILE, 112, 133) then
      return 'WorkerPermitManager is not the stock one (' .. PERMIT_FILE .. ':27-54, 112-160)'
   end
   local n = { timers = 0, sooner = 0, rearmed = 0 }
   stonehearth_expanded_bugfix._permit_earliest_expiry = n                        -- (offline test)
   local report = every_minute('permit_earliest_expiry', function()
      return string.format('%d permit timers; %d of them fire before the last released permit ends (stock: at the last), %d set again for the next one',
            n.timers, n.sooner, n.rearmed)
   end)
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
   WPM._start_expire_timer = start_timer
   log('permit_earliest_expiry: on (a full work project frees a place when the first released permit ends)')
end

-- GUARD safety_point_shared (on by default, GAMEPLAY) -------------------------------------------------------------------------------
-- AOC list V-1115, catalogue E9 (our words). Stock run_to_safety_action.lua (town alarm): the search for a safety point
-- (step 2, find_path_to_entity_type, 52-56) leaves ignore_leases at its default false, so a banner that any hearthling has
-- reserved is invisible to all the others; with no point found the run-to-safety choice never gets ready and the citizen
-- stands in combat stance instead (stand-ground). Many citizens may use one safety point at once (the town binds each to
-- it, no reservation is taken), so the reservation says nothing about the point. With
-- mods.stonehearth_expanded_bugfix.safety_point_shared = true the search also accepts a reserved safety point. Counted (runs to a point
-- that another holds a reservation on) once per real-time minute.
local SAFETY_FILE = 'stonehearth/ai/actions/town_alert/run_to_safety_action.lua'

local function fix_safety_point_shared()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('safety_point_shared', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.safety_point_shared = false; default true)'
   end
   local ok, factory = pcall(radiant.mods.load_script, SAFETY_FILE)
   if not ok or type(factory) ~= 'table' or type(factory._activity_sequence) ~= 'table' or type(factory._base_action) ~= 'table' then
      return 'RunToSafety not found'
   end
   local RTS = factory._base_action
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
-- AOC list V-923, catalogue E10 (our words). A unit under a player combat order (an individual order, or its party's: hold
-- a place, defend, attack) still takes part in talks: stock conversation_component.lua is_available (130-143) only asks
-- whether it is idle-like (an interruptable activity), and the talk-starting action (conversation_initiate_action.lua
-- _on_social_attr_changed 33-80) does not ask at all, so a soldier holding a wall walks off to chat, or is led away by a
-- citizen who wants to talk. With mods.stonehearth_expanded_bugfix.talk_under_orders = true such a unit is not available for talks and
-- does not start one while combat_server_commands lists an order for it; when the order ends, stock's rules apply again
-- (the talk action re-checks on its next social change or think). Works with social_value_missing (applied before it).
-- Counted once per real-time minute.
local CONV_COMP_FILE = 'stonehearth/components/conversation/conversation_component.lua'

local function fix_talk_under_orders()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('talk_under_orders', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.talk_under_orders = false; default true)'
   end
   local ok1, CC = pcall(radiant.mods.require, 'stonehearth.components.conversation.conversation_component')
   local ok2, IC = pcall(radiant.mods.load_script, CONVERSATION_FILE)
   if not ok1 or type(CC) ~= 'table' or not ok2 or type(IC) ~= 'table' then
      return 'ConversationComponent / InitiateConversation not found'
   end
   local attr_fn = IC._on_social_attr_changed
   if not same_span(CC.is_available, CONV_COMP_FILE, 130, 143)
         or not (same_span(attr_fn, CONVERSATION_FILE, 33, 80) or (attr_fn ~= nil and attr_fn == stonehearth_expanded_bugfix._social_attr_wrapper)) then
      return 'the conversation code is not the stock one (' .. CONV_COMP_FILE .. ':130-143, ' .. CONVERSATION_FILE .. ':33-80)'
   end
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
   IC._on_social_attr_changed = function(self, ai, entity, args)
      if under_orders(entity) then
         n.held = n.held + 1
         report()
         ai:set_debug_progress('waiting: under a player combat order')
         if self._ready then
            self._ready = false
            ai:clear_think_output()
         end
         return
      end
      return attr_fn(self, ai, entity, args)
   end
   log('talk_under_orders: on (a unit under a player combat order neither starts nor joins talks)')
end

-- GUARD opinion_keep_extreme (on by default, GAMEPLAY) ------------------------------------------------------------------------------
-- AOC list V-554, catalogue E11 (our words). Stock opinionated_trait.lua post_activate (12-17) hands the subject matter
-- component the method _get_extreme_sentiment (26-37) as a plain function; subject_matter_component.lua
-- _transform_sentiment calls it as fn(sentiment), so inside it the sentiment arrives as `self` and `sentiment` is nil. The
-- "already extreme?" test then always fails and every new or refreshed opinion is re-rolled to the top or the bottom at
-- random: an Opinionated hearthling's strong like can turn into a strong dislike each time the subject comes up again.
-- With mods.stonehearth_expanded_bugfix.opinion_keep_extreme = true the function also takes that call form, so an opinion at either end
-- stays where it is and only the ones in between are pushed to an end at random (the trait's own rule). Saves keep their
-- opinions; only later updates differ. Counted once per real-time minute.
local OPINION_FILE = 'stonehearth/data/traits/opinionated/opinionated_trait.lua'

local function fix_opinion_keep_extreme()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('opinion_keep_extreme', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.opinion_keep_extreme = false; default true)'
   end
   local ok, OT = pcall(radiant.mods.require, 'stonehearth.data.traits.opinionated.opinionated_trait')
   if not ok or type(OT) ~= 'table' then
      return 'OpinionatedTrait not found'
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
-- AOC list V-878, catalogue C11 (our words). Stock get_nearby_items_action.lua (used by ACE's input-bin fill and by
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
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
local JUNGLE_FILE = 'stonehearth/data/buffs/deity_town_bonus/jungle_day/jungle_day_buff.lua'

local function fix_jungle_day_restore()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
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
   J.on_buff_added = function(self, entity, buff)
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
   if not same_span(DDE.start, DONATION_FILE, 26, 103) or not same_span(DDE._destroy_bulletin, DONATION_FILE, 154, 163) then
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
   local aoc = rawget(_G, 'aoc') ~= nil or ad_aoc_in_mod_list()
   if aoc == nil then
      return 'the mod list is not readable at load (AOC unknown)'
   elseif aoc then
      return 'AOC is installed'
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
local ADD_CITIZEN_FILE = 'stonehearth/services/server/game_master/controllers/encounters/add_citizen_encounter.lua'

local function fix_immigrant_fallback_restore()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
-- AOC is installed or either function is not stock. Off: mods.stonehearth_expanded_bugfix.lent_worker_items = false.
local PCB_FILE = 'stonehearth/ai/actions/put_carrying_in_backpack_action.lua'
local ENTITIES_FILE = 'radiant/modules/entities.lua'

local function fix_lent_worker_items()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
--  - get_region, get_centroid, get_convex_hull, add_entity, _on_entity_changed and destroy rebuild a waiting territory
--    first, so every reader and every change sees exactly the state stock has at that moment;
--  - a rebuild reads only the structures table, which gets the same assignments in the same order as in stock (rebuilds
--    never write it), so its pairs order, and with it the rebuilt region, hull and centroid, are stock's.
-- Self-check: a territory still waiting at the next game loop means the trace did not fire inside the flush. It is then
-- rebuilt there, the log says "territory_batch: LATE ...", and every later removal rebuilds at once (stock) for the rest
-- of the session. ACE does not touch territory.lua. One log line per real-time minute with the counts while it works.
local TERRITORY_FILE = 'stonehearth/lib/player/territory.lua'
local TERRITORY_SPANS = { { 'remove_entity', 94, 103 }, { 'get_region', 43, 45 }, { 'get_centroid', 47, 50 },
                          { 'get_convex_hull', 52, 54 }, { 'add_entity', 62, 88 }, { 'destroy', 56, 60 },
                          { '_on_entity_changed', 191, 204 }, { '_untrace_entity', 181, 189 },
                          { '_recalculate_region_and_hull', 126, 129 }, { '_recalculate_region', 131, 140 },
                          { '_recalculate_convex_hull', 142, 154 } }
local TB = { stats = { removed = 0, rebuilds = 0, for_reader = 0, late = 0 } }
stonehearth_expanded_bugfix._territory_batch = TB                                   -- (offline test)

local function fix_territory_batch()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('territory_batch', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.territory_batch = false; default true)'
   end
   local ok, T = pcall(radiant.mods.require, 'stonehearth.lib.player.territory')
   if not ok or type(T) ~= 'table' then
      return 'Territory not found'
   end
   for _, s in ipairs(TERRITORY_SPANS) do
      if not same_span(T[s[1]], TERRITORY_FILE, s[2], s[3]) then
         return 'Territory is not the stock one (' .. TERRITORY_FILE .. ' ' .. s[1] .. ' :' .. s[2] .. '-' .. s[3] .. ')'
      end
   end
   local TC = _radiant and _radiant.dm and _radiant.dm.TraceCategories
   if TC == nil or TC.ASYNC_TRACE == nil then
      return 'no _radiant.dm.TraceCategories.ASYNC_TRACE'
   end
   local stats = TB.stats
   local stock = { remove_entity = T.remove_entity, add_entity = T.add_entity, destroy = T.destroy,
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
   for _, name in ipairs({ 'get_region', 'get_centroid', 'get_convex_hull', 'add_entity', '_on_entity_changed', 'destroy' }) do
      local stock_fn = stock[name]
      T[name] = function(self, ...)
         if waiting[self] then
            stats.for_reader = stats.for_reader + 1
            rebuild(self)
         end
         return stock_fn(self, ...)
      end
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
-- Stands down with AOC or if create_citizens is neither stock's nor ACE's wrapper. Off:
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
local JOB_COMPONENT_FILE = 'stonehearth/components/job/job_component.lua'

local function fix_level_cap_on_big_xp()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('raid_count_after_load', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.raid_count_after_load = false; default true)'
   end
   local ok, GML = pcall(radiant.mods.require, 'stonehearth.lib.game_master.game_master_lib')
   if not ok or type(GML) ~= 'table' or type(GML.create_citizens) ~= 'function' then
      return 'game_master_lib not found'
   end
   local prev = GML.create_citizens
   -- stock's (235-364), animal_despawn's hunt wrapper (it checked stock's span before wrapping it) or ACE's wrapper (9-50)
   if not same_span(prev, GM_LIB_FILE, 235, 364) and not same_span(prev, ACE_GM_LIB_FILE, 9, 50)
         and not (AD.hunt_create ~= nil and prev == AD.hunt_create) then
      return 'game_master_lib.create_citizens is not the stock one (' .. GM_LIB_FILE .. ':235-364), animal_despawn\'s wrapper or ACE\'s (' .. ACE_GM_LIB_FILE .. ':9-50)'
   end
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
-- stock's through. Stands down with AOC or if restore is not stock's. Off: mods.stonehearth_expanded_bugfix.storage_count_repair = false.
local STORAGE_FILE_RESTORE = 'stonehearth/components/storage/storage_component.lua'
local STORAGE_FIX = {}                                               -- load result, reported by _apply

local function fix_storage_count_repair()
   if config('storage_count_repair', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.storage_count_repair = false; default true)'
   end
   local aoc = rawget(_G, 'aoc') ~= nil or ad_aoc_in_mod_list()
   if aoc == nil then
      return 'the mod list is not readable at load (AOC unknown)'
   elseif aoc then
      return 'AOC is installed'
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
   local aoc = rawget(_G, 'aoc') ~= nil or ad_aoc_in_mod_list()
   if aoc == nil then
      return 'the mod list is not readable at load (AOC unknown)'
   elseif aoc then
      return 'AOC is installed'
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

-- GUARD attributes_untyped_entries (on by default, error path; AOC list V-1276, docs\aoc_0979_changes.md) ------------------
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
   local aoc = rawget(_G, 'aoc') ~= nil or ad_aoc_in_mod_list()
   if aoc == nil then
      return 'the mod list is not readable at load (AOC unknown)'
   elseif aoc then
      return 'AOC is installed'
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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

-- GUARD desires_tracker_log_warn (on by default, error path; AOC list V-1224, docs\aoc_0979_changes.md) --------------------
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('desires_tracker_log_warn', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.desires_tracker_log_warn = false; default true)'
   end
   local DESIRES_FILE = 'stonehearth/services/server/inventory/desires_tracker.lua'
   local ok, DT = pcall(radiant.mods.require, 'stonehearth.services.server.inventory.desires_tracker')
   if not ok or type(DT) ~= 'table' then
      return 'DesiresTracker not found'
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
         log(string.format('desires_tracker_log_warn: patched code is running: %s %s taken off the town\'s needs list more often than it was put on: a warning, not a script error (%d times)',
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

-- GUARD daily_report_bulletin_pair (on by default, exact, save size, forward only; AOC list V-1238) -------------------------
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('daily_report_bulletin_pair', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.daily_report_bulletin_pair = false; default true)'
   end
   local REPORT_FILE = 'stonehearth/data/gm/campaigns/game_events/arcs/trigger/game_events/encounters/daily_report_script.lua'
   local ok, R = pcall(radiant.mods.require, 'stonehearth.data.gm.campaigns.game_events.arcs.trigger.game_events.encounters.daily_report_script')
   if not ok or type(R) ~= 'table' then
      return 'the daily report script not found'
   end
   local stock_destroy = rawget(R, '__user_destroy') or R.destroy          -- (ACE's class library: see above)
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

-- GUARD worldgen_flora_leftovers (on by default, new worlds only; AOC list V-1227) ------------------------------------------
-- World generation places a tile's trees, bushes, plants and boulders with stock
-- services/server/world_generation/landscaper.lua place_flora (722-739): its place_item creates the entity, turns it at
-- random and places it only where radiant.terrain.is_standable allows (:731-733); it returns the entity, and both callers
-- in _place_feature (639-685: :658, and try_place_item :663-666 for the dense and pattern layouts) throw it away. An entity
-- that did not fit is never placed and never destroyed: it lives on outside the world and is written into every save of
-- that world. Here place_flora is a copy of stock's, line for line (the place_item is a local of it, so it cannot be
-- wrapped), whose place_item destroys an entity it did not place, right there (the [stonehearth_expanded] branch). The same entities are
-- created in the same order with the same random draws (destroying one draws nothing from the landscaper's generator and
-- does not change later entity ids), so the world itself is the same. New worlds only: existing saves are not swept and
-- nothing is deleted at load. ACE does not touch the landscaper. Off: mods.stonehearth_expanded_bugfix.worldgen_flora_leftovers = false.
local function fix_worldgen_flora_leftovers()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('worldgen_flora_leftovers', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.worldgen_flora_leftovers = false; default true)'
   end
   local LANDSCAPER_FILE = 'stonehearth/services/server/world_generation/landscaper.lua'
   local ok, LS = pcall(radiant.mods.require, 'stonehearth.services.server.world_generation.landscaper')
   if not ok or type(LS) ~= 'table' then
      return 'Landscaper not found'
   end
   if not same_span(LS.place_flora, LANDSCAPER_FILE, 722, 739) or not same_span(LS.place_features, LANDSCAPER_FILE, 713, 720)
         or not same_span(LS._place_feature, LANDSCAPER_FILE, 639, 685) then
      return 'Landscaper place_flora / place_features / _place_feature are not the stock ones (' .. LANDSCAPER_FILE .. ':722-739, 713-720, 639-685)'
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
-- units, trees, furniture or the party itself. ACE 0.9.6.21b does not override it. ACE has fixed it upstream (commit
-- 05448f85 by DaniAngione, not released yet): its party_attack_target_entity (monkey_patches/
-- ace_combat_server_commands_service.lua:76-89) refuses a target that is not hostile to the party
-- (stonehearth.player:are_entities_hostile) or cannot be killed (no 'health' value in its stonehearth:expendable_resources).
-- Here the same rule (ACE upstream 05448f85, MIT), so players get the behaviour ACE will ship, with one change: the party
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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

-- GUARD commands_restore_state (on by default, GAMEPLAY: the saved state the stock code means to keep; AOC list V-661,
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('commands_restore_state', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.commands_restore_state = false; default true)'
   end
   local ok, CC = pcall(radiant.mods.require, 'stonehearth.components.commands.commands_component')
   if not ok or type(CC) ~= 'table' then
      return 'CommandsComponent not found'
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

-- GUARD titan_summon_cancel (on by default, GAMEPLAY: the cancellation the data asks for; AOC list V-505, catalogue H4) ---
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('titan_summon_cancel', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.titan_summon_cancel = false; default true)'
   end
   local ok, WRM = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.encounters.wait_for_requirements_met_encounter')
   if not ok or type(WRM) ~= 'table' then
      return 'WaitForRequirementsMetEncounter not found'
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

-- GUARD player_color_release (error path: a later join; AOC list V-621, catalogue I1) -------------------------------------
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if config('player_color_release', true) ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.player_color_release = false; default true)'
   end
   local ok, CSS = pcall(radiant.mods.require, 'stonehearth.services.server.client_state.client_state_service')
   if not ok or type(CSS) ~= 'table' then
      return 'ClientStateService not found'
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

-- GUARD backpack_unload_wait (on by default, GAMEPLAY: restores the intended unload; AOC list V-838, catalogue C5) --------
-- The stock-game twin of stonehearth_expanded_ace PATCH 35 (same reasoning, written from the stock file). Stock
-- ai/actions/fill_storage_from_backpack_action.lua unloads a backpack into a storage with a loop "empty backpack" whose
-- break_timeout is 2000 ms (:19-25): stock loop_action.lua gives every iteration after the first that long, real time,
-- to finish planning (pick the next item, plan the walk and the drop), and keeps only the iterations planned by then;
-- under load the hauler puts one or two items in and the rest is dropped next to the storage when the errand ends. Now
-- this one loop gets 5 s (or the seconds given). The loop still ends at once when the backpack is empty (its break
-- condition), so only an iteration that is still planning waits longer. Not more than 5 s by default: a restock errand
-- has MAX_CONSIDER_DURATION_MS of game time to start (execute_restock_errand_action.lua:72), 7.5 s of real time at 4x.
-- Restock errand failures are counted (one line a minute at most). In ACE games ACE's override of this file is loaded
-- (span check fails) and PATCH 35 does this instead. Off: mods.stonehearth_expanded_bugfix.backpack_unload_wait = false (or a number
-- of seconds).
local FILL_STOCK_FILE = 'stonehearth/ai/actions/fill_storage_from_backpack_action.lua'

local function fix_backpack_unload_wait()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
   local n = { checks = 0, errand_failures = 0 }
   stonehearth_expanded_bugfix._backpack_unload_wait = n                            -- (offline test)
   local report = every_minute('backpack_unload_wait', function()
      return string.format('%d backpack unload steps planned with the longer wait so far; %d restock errands failed (timed out) meanwhile (compare with the switch off)',
            n.checks, n.errand_failures)
   end)
   local stock_condition = params.break_condition
   params.break_condition = function(...)
      n.checks = n.checks + 1
      return stock_condition(...)
   end
   params.break_timeout = wait_ms
   -- count restock errand failures (only counted: the call goes on to whatever mark_errand_failed is in force)
   local okr, RD = pcall(radiant.mods.require, 'stonehearth.services.server.inventory.restock_director')
   if okr and type(RD) == 'table' and type(RD.mark_errand_failed) == 'function' then
      local inner_mark = RD.mark_errand_failed
      RD.mark_errand_failed = function(self, ...)
         n.errand_failures = n.errand_failures + 1
         report()
         return inner_mark(self, ...)
      end
   end
   log(string.format('backpack_unload_wait: on (each item of a backpack unload may take %d s to plan, stock: 2 s; restock errand failures counted)', wait_ms / 1000))
end

-- GUARD dispatch_abandon_keep (on by default, GAMEPLAY, the user 2026-11-26; AOC list V-547, catalogue H4) ------------------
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

local function fix_dispatch_abandon_keep()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if stonehearth_switch('dispatch_abandon_keep', true) ~= true then
      return 'off (mods.stonehearth.stonehearth_expanded_dispatch_abandon_keep = 0; default 1)'
   end
   local ok, DQ = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.encounters.dispatch_quest_encounter')
   if not ok or type(DQ) ~= 'table' then
      return 'DispatchQuest not found'
   end
   if not same_span(DQ._on_abandon, DISPATCH_FILE, 124, 131) then
      return 'DispatchQuest:_on_abandon is not the stock one (' .. DISPATCH_FILE .. ':124-131)'
   end
   local n = { kept = 0 }
   stonehearth_expanded_bugfix._dispatch_abandon_keep = n                           -- (offline test)
   local stock_abandon = DQ._on_abandon
   DQ._on_abandon = function(self, session, request, ...)
      local info = self._sv._info
      if type(info) == 'table' and not info.abandon_out_edge then
         n.kept = n.kept + 1                                            -- [stonehearth_expanded] stock deletes the quest for good
         log(string.format('dispatch_abandon_keep: an abandon request for a quest without an abandon edge (%s) kept the quest',
               tostring(info.title or info.ctx_registration_variable or '?')))
         return
      end
      return stock_abandon(self, session, request, ...)
   end
   log('dispatch_abandon_keep: on (a dispatch quest without an abandon edge keeps its quest; its dialog shows no Abandon)')
end

-- BUILD SITES (shared by build_site_drops and sleep_off_build_site; user request 2026-11-26 + AOC list E13) ---------------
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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

-- FIX sleep_off_build_site (on by default, GAMEPLAY; AOC list E13, V-146 / V-919; user decision 2026-11-26) --------------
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
local LEAVE_SITE = { uris = { ['stonehearth:actions:sleep_when_exhausted'] = true }, walked = 0, stayed = 0 }
local SLEEP_EXHAUSTED_FILE = 'stonehearth/ai/actions/sleeping/sleep_when_exhausted_action.lua'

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
      LEAVE_SITE.walked = LEAVE_SITE.walked + 1
      if LEAVE_SITE.report then LEAVE_SITE.report() end
      ai:execute('stonehearth:goto_location', { reason = 'leave the build site before lying down', location = target })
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
function LEAVE_SITE.ensure()
   if LEAVE_SITE.hooked ~= nil then
      return LEAVE_SITE.hooked, LEAVE_SITE.why
   end
   local okc, AIC = pcall(radiant.mods.require, 'stonehearth.components.ai.ai_component')
   if not okc or type(AIC) ~= 'table' or not same_span(AIC.add_action, 'stonehearth/components/ai/ai_component.lua', 244, 253) then
      LEAVE_SITE.hooked, LEAVE_SITE.why = false, 'AIComponent.add_action is not the stock one (stonehearth/components/ai/ai_component.lua:244-253)'
      return false, LEAVE_SITE.why
   end
   leave_action()
   local stock_add = AIC.add_action
   function AIC:add_action(uri, ...)
      local r = stock_add(self, uri, ...)
      if LEAVE_SITE.uris[uri] and not rawget(self, '_stonehearth_expanded_leave_site') then
         rawset(self, '_stonehearth_expanded_leave_site', true)
         self:add_custom_action(LEAVE_SITE.action)
      end
      return r
   end
   LEAVE_SITE.hooked = true
   return true
end
LEAVE_SITE.report = every_minute('sleep_off_build_site', function()
   return string.format('%d exhausted citizens walked off an active build site before lying down; %d had no connected spot outside (lay down there)',
         LEAVE_SITE.walked, LEAVE_SITE.stayed)
end)
stonehearth_expanded_bugfix._leave_site = LEAVE_SITE                                     -- (offline test; stonehearth_expanded_ace PATCH 108)

local function fix_sleep_off_build_site()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
-- GUARD unreachable_storage_warning (a WARNING only: no decision changes; Beta 4: opt-in in Settings, strict-aware) -----
-- AOC list C13 / V-844 (user decisions 2026-11-26: warn, do not change gameplay; the warning only in the storage's own
-- window: no notification, no bulletin, no sound, no marker). A placed storage that no hearthling can stand next to (a
-- barrel against a wall under a sloped roof) is never used: restock errands are gated by
-- _radiant.sim.topology.are_connected(container, worker) (stock restock_director.lua:838, ACE _are_reachable). The engine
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
                yes = 0, no = 0, unknown = 0, skipped = 0, blocked = 0, on = nil, off_clean = false, looped = false }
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
         return string.format('%d storage(s) nobody can reach now; %d warned, %d cleared so far (%d engine calls; answers: %d reachable, %d no, %d no answer, %d not standing in a subspace; %d checks with no standable cell next to it)',
               now, st.warned, st.cleared, st.calls, st.yes, st.no, st.unknown, st.skipped, st.blocked)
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
            local s = st.storages[id]
            if not s then
               local e = list[id]
               local sc = e:get_component('stonehearth:storage')
               local saved = sc and type(sc._sv) == 'table' and sc._sv[USW.FIELD] == true
               -- a field from the save: shown until a check says otherwise (no flicker after a load)
               s = { id = id, entity = e, player_id = player_id, bad = saved and USW.CONFIRM or 0, warned = saved }
               st.storages[id] = s
            end
            s.entity, s.player_id = list[id], player_id
            queue[#queue + 1] = s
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
               s.scan, s.R, s.last_ok, s.bad = nil, nil, c, 0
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
      s.scan, s.R = nil, nil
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
      local budget = USW.CALLS_PER_STEP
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
   log(string.format('unreachable_storage_warning: %s (opt-in, Settings > Gameplay; setting %s, default %s from %s; applies at once, installed for that; every %d ms, at most %d engine calls per step; strict topology: reachable = strictly connected, unreachable = no standable cell next to it or every citizen a definite no, %d checks in a row; the storage window says when nobody can reach it)',
         switched_on() and 'on' or 'off', tostring(config('unreachable_storage_warning', nil)), tostring(DEFAULT), default_from,
         USW.CHECK_MS, USW.CALLS_PER_STEP, USW.CONFIRM))
end
-- -----------------------------------------------------------------------------------------------------------------------
local ORDER = { 'missing_effect', 'clock_repair', 'cooldown_stall', 'death_effect_unplaced', 'ai_destroyed_task_group',
                'stale_target_drop', 'speed_cap', 'chase_repath', 'target_table_untrace', 'threat_menace_listener', 'combat_music_threat',
                'faction_destroyed_listeners',   -- after combat_music_threat (it recognises that fix's replacement)
                'drop_all_once', 'heal_score_gone', 'healer_observer_cleanup', 'rescue_order_done', 'raider_give_up', 'campaign_subtype_late', 'feed_data_missing',
                'ladder_worker_unplaced', 'sleep_interrupted_rest', 'path_backoff_per_target', 'ingredient_no_conversation',
                'nearby_search_early_finish', 'social_value_missing', 'combat_shuffle_level', 'combat_keep_backpack',
                'panic_second_threat', 'permit_earliest_expiry', 'safety_point_shared',
                'talk_under_orders',   -- after social_value_missing (it wraps that guard's wrapper)
                'opinion_keep_extreme', 'nearby_items_early_end', 'jungle_day_restore', 'jungle_day_repeat', 'gift_letter_expiry',
                'gift_letter_expired_repair', 'formation_speed_nan', 'immigrant_fallback_restore', 'pasture_feed_spot', 'territory_batch',
                'lent_worker_items', 'raid_count_after_load', 'level_cap_on_big_xp', 'food_quality_first',
                'desires_tracker_log_warn', 'daily_report_bulletin_pair', 'worldgen_flora_leftovers', 'party_attack_hostile_only',
                'commands_restore_state', 'titan_summon_cancel', 'player_color_release', 'backpack_unload_wait', 'dispatch_abandon_keep',
                'build_site_drops', 'sleep_off_build_site',
                'unreachable_storage_warning' }
local APPLY = { missing_effect = fix_missing_effect, clock_repair = fix_clock_repair, cooldown_stall = fix_cooldown_stall,
                death_effect_unplaced = fix_death_effect_unplaced, ai_destroyed_task_group = fix_ai_destroyed_task_group,
                stale_target_drop = fix_stale_target_drop, speed_cap = fix_speed_cap,
                chase_repath = fix_chase_repath, target_table_untrace = fix_target_table_untrace, threat_menace_listener = fix_threat_menace_listener,
                combat_music_threat = fix_combat_music_threat,
                faction_destroyed_listeners = fix_faction_destroyed_listeners,
                drop_all_once = fix_drop_all_once, heal_score_gone = fix_heal_score_gone, healer_observer_cleanup = fix_healer_observer_cleanup,
                rescue_order_done = fix_rescue_order_done,
                raider_give_up = fix_raider_give_up,
                campaign_subtype_late = fix_campaign_subtype_late,
                feed_data_missing = fix_feed_data_missing, ladder_worker_unplaced = fix_ladder_worker_unplaced, ingredient_no_conversation = fix_ingredient_no_conversation,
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
                unreachable_storage_warning = fix_unreachable_storage_warning }
stonehearth_expanded_bugfix._fix_blueprint_fixup = fix_blueprint_fixup             -- (offline test; applied at load, below)
stonehearth_expanded_bugfix._fixes = APPLY

function stonehearth_expanded_bugfix:_apply()
   for _, name in ipairs(ORDER) do
      local ok, err = pcall(APPLY[name])
      if not ok then
         log(name .. ': NOT applied (error: ' .. tostring(err) .. ')')
      elseif err then
         log(name .. ': NOT applied (' .. tostring(err) .. ')')
      else
         log(name .. ': applied')
      end
   end
   -- animal_despawn was applied (or not) when this file loaded; report it here with the others
   if AD.on and rawget(_G, 'aoc') ~= nil then
      -- AOC not in the mod list at load, but its global is here now. The functions are not put back: ACE may have
      -- wrapped ours by now (create_citizens, convert_to_pet) and putting stock's back would drop ACE's wrapper too.
      -- Every wrapper checks AD.on and then passes straight through to stock.
      AD.on = false
      log('animal_despawn: AOC is installed (not in the mod list at load): every part now passes straight through to stock')
   elseif AD.on then
      log('animal_despawn: applied at load (' .. AD.summary .. ')')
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
      AD.on_game_loaded()
      local hours = tonumber(number_config('animal_despawn_census', 0))
      if hours and hours > 0 then
         AD.start_census(hours)
      end
   end)

radiant.events.listen(radiant, 'radiant:required_loaded', stonehearth_expanded_bugfix, stonehearth_expanded_bugfix._apply)

return stonehearth_expanded_bugfix
