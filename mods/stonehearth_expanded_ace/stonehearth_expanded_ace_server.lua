-- Stonehearth Expanded ACE fixes (dev): runtime patches of ACE (Pre-Release 0.9.6.21b, workshop 1577375188), applied right after ACE's
-- own monkey patching ('stonehearth_ace:server:required_loaded'). ACE's files are not touched. To run without any of
-- them, disable this mod: every ACE-specific change of ours lives here and nowhere else (user rule 2026-11-19), so with
-- this mod off no ACE change is active (the engine's door_frc then stays vanilla under ACE, see PATCH 1 part 2). Every
-- fix logs "applied" (or why not) at load, and once when its patched code first runs, so the game log shows which ones
-- are live. Designs, measurements and the plain patches for the ACE / AOC devs: the patches\ folder of the Stonehearth Expanded repo.
--   canonical_path_cache   PATCH 3: cache radiant.resources.convert_to_canonical_path (engine call + mutex + scan)
--   shop_stock_lookup      PATCH 2: shop stocking matched every listed uri for every catalog item (1.2 s stalls)
--   fabricate_chunk_once   PATCH 4: bug, set_think_output twice -> "CHECK failed" / script error popups
--   shepherd_door_refresh  PATCH 1 part 2: makes the engine-side door filter fix (hook door_frc=1) safe with ACE
--   restock_cache_leak     PATCH 5: one permanent spatial cache + filler job per restock errand (leak)
--   building_cost_cache    PATCH 6 (on by default since 2026-11-19; mods.stonehearth.stonehearth_expanded_building_cost_cache = 0 off,
--                          2 verify):
--                          building material checks redid every hauler's drop-off sum on every cost event
--   skip_full_chunks       PATCH 7 (GAMEPLAY change, opt-in: mods.stonehearth.stonehearth_expanded_skip_full_chunks = 1; moved here
--                          from stonehearth_expanded_buildfix 2026-11-19): the chunk finder passes on a chunk whose builder spots are
--                          all taken when this builder could not get in even with the shortest possible path
--   speed_scaled_waits     PATCH 8 (PARKED 2026-11-19, off; opt-in mods.stonehearth.stonehearth_expanded_speed_scaled_waits = 1): ACE's
--                          real-time 2.5 s builder retry divided by the game speed. Measured worse at 4x, keep it off
--   presence_teardown      PATCH 9 (error path only): an in-game load's world teardown asked ACE's is_multiplayer after
--                          the presence component was gone (V-111): script error on every in-game load
--   food_choice_memory     PATCH 10 (GAMEPLAY change above 1x, on by default; off: mods.stonehearth.stonehearth_expanded_food_choice_memory = 0;
--                          4x hunger F3): a restarted eat food search first offers last time's choice (at today's
--                          rating) while it runs
--   restock_zombie_cleanup PATCH 11 (exact; on by default: mods.stonehearth.stonehearth_expanded_restock_zombie_cleanup = 0 off /
--                          2 verify): restock directors rebooted by ACE's watchdog stayed in memory for good
--   workshop_gone_crafter  PATCH 12 (error path only): a destroyed crafter asking for a fuelled workshop raised get_id
--   spawn_missing_uri      PATCH 13 (error path only): an undefined item alias in a loot / output table lost the output
--   restock_sync_search    PATCH 14 (GAMEPLAY: restores ACE's intended behaviour; opt-in mods.stonehearth.
--                          stonehearth_expanded_restock_sync_search = 1): a restock search that finished at once left its director
--                          stuck until ACE's watchdog rebooted it (catalogue C1); the count is logged either way
--   restock_uncover        PATCH 15 (GAMEPLAY: restores ACE's intended behaviour; opt-in mods.stonehearth.
--                          stonehearth_expanded_restock_uncover = 1): a restock search that made no errand left its target marked
--                          taken, so it was never restocked again until a reboot (catalogue C2); counted either way
--   restock_full_backpack  PATCH 16 (GAMEPLAY: restores ACE's intended behaviour; opt-in mods.stonehearth.
--                          stonehearth_expanded_restock_full_backpack = 1): a full backpack blocked planning a restock errand that
--                          empties the backpack first (catalogue C4); counted either way
--   restock_shared_cache   PATCH 17 (timing change; on by default, off: mods.stonehearth.stonehearth_expanded_restock_shared_cache = 0): rebooted
--                          restock directors share one predicate / native cache / FRC per (player, inventory, type)
--                          instead of making new immortal ones at every reboot
--   harvest_filter_memo    PATCH 18 (timing change; on by default, off: mods.stonehearth.stonehearth_expanded_harvest_filter_memo = 0): ACE's
--                          harvest search made a new filter (and an immortal native cache) at every think; now one
--                          filter per player
--   heal_effect_stop       PATCH 19 (visual; opt-in mods.stonehearth.stonehearth_expanded_heal_effect_stop = 1): ACE's magic heals
--                          left an endless (looping) target effect on every healed entity; now stopped at its end time
--   restock_probe          PATCH 20 (diagnostic, logging only; opt-in mods.stonehearth.stonehearth_expanded_restock_probe = 1): counts
--                          each restock director's errand life cycle (consider / start / give up / finish / fail)
--   ai_destroyed_task_group PATCH 21 (error path only, on): stonehearth_expanded_bugfix's guard of the same name for ACE games, where
--                          ACE's class library hides AIComponent's destroy behind its wrapper and bugfix's check fails
--   restock_watchdog_quiet PATCH 22 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_restock_watchdog_quiet = 0): ACE's watchdog
--                          no longer reboots a restock director that is still working (main queues empty) or whose
--                          errands no hauler asked for in 3 game hours
--   stale_target_drop_ace  PATCH 23 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_stale_target_drop_ace = 0, or the grace in
--                          seconds): a combat unit drops a primary target that stays out of its sight past the grace
--                          (10 s of game simulation), and re-scores when a hostile comes into sight meanwhile
--   calorie_hourly_ace     PATCH 24 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_calorie_hourly_ace = 0): stock bug, the
--                          calorie timer's '1h' repeat was dropped, so hunger (and ACE thirst) ran 1.386x the stock
--                          rate; now the first burn after 30-60 game min as stock, then hourly
--   needs_materials_marker_ace PATCH 26 (visual, on; mods.stonehearth_expanded_markers.needs_materials = false off): ACE's copy of the
--                          building material check shows the red hammer sign instead of the "!" (as stonehearth_expanded_markers does
--                          for stock's two checks)
--   dynasty_gong           PATCH 28 (audio; on by default, off: mods.stonehearth.stonehearth_expanded_dynasty_gong = 0; catalogue B11, AOC README
--                          V-597): a gong's 12 h stop timer cut any server music asked for since (another strike, a
--                          celebration), and if the gong was removed meanwhile its stop went to no player (the destroyed
--                          entity's player id reads ''), so the dynasty music never ended; now it reads the player at the
--                          strike and stops only its own track
--   celebration_music      PATCH 29 (audio; on by default, off: mods.stonehearth.stonehearth_expanded_celebration_music = 0): a celebration whose
--                          custom_music is not in the sound constants (ACE's Firstbloom: 'firstbloom_celebration') had
--                          no music of its own; now it plays ACE's default celebration track. Missing keys logged at load
--   (client side, stonehearth_expanded_ace_client.lua: event_menu_music PATCH 25, combat_music_hold_ace PATCH 27)
--   drop_all_once          PATCH 30 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_drop_all_once = 0; AOC list V-1058,
--                          catalogue C12): moving a full crate set off one drop_all per item, each outputting all of
--                          them (528 outputs for 32 items); now the first call alone takes out and outputs each item
--   reembark_missing_mod   PATCH 31 (error path only; AOC list V-1147, catalogue E16): a re-embark file naming a trait,
--                          equipment piece or job from a mod no longer installed left the embark roster hanging; such
--                          uris are now left out of that citizen (one log line per uri)
--   job_index_not_entity   PATCH 32 (error path only; AOC list V-1188, catalogue E16): the promotion tree's job-index
--                          call with a value that is not a live entity raised (empty window); it now gets the player's index
--   ingredient_no_conversation PATCH 33 (error path only; AOC list V-1148): a crafter without a conversation component
--                          raised in the ingredient timeout handler (order never reset); it now counts as not talking
--   miner_near_ladder      PATCH 34 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_miner_near_ladder = 0; AOC list V-979,
--                          catalogue F7): a miner out of blocks tried to build the zone's closest unfinished ladder from
--                          wherever it stood and the build action's abort ended the dig; now only when standing at it
--   backpack_unload_wait   PATCH 35 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_backpack_unload_wait = 0, or seconds;
--                          AOC list V-838, catalogue C5): unloading a backpack into a storage gave each further item 2 s
--                          to plan, so the rest was dropped on the ground; now 5 s (errand failures counted); the loop
--                          ends at once when no backpack item left fits the storage (1.1 item 19 leftovers)
--   building_leftovers     PATCH 36 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_building_leftovers = 0; AOC list V-908,
--                          catalogue F5): material delivered to a building but not used vanished when it was finished;
--                          whole items of it are now dropped at the delivery area
--   nearby_search_early_finish PATCH 37 (GAMEPLAY, rare; on by default, off: mods.stonehearth.stonehearth_expanded_nearby_search_early_finish = 0;
--                          our finding under catalogue C11, not AOC's V-878): a restock nearby-item search that had
--                          already ended still started a storage search (which could add a late item to the errand)
--                          or a 30-minute timeout; now it starts neither
--   follow_attack_order    PATCH 38 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_follow_attack_order = 0; play-test note 29):
--                          a unit under a player attack order (individual, or its party's) takes the ordered enemy as
--                          its own target, so crossbow archers obey orders (stock: the own target won 16 of 17 shots)
--   (PATCH 39 belongs to another branch, 50 is unused: see patch_numbers.md)
--   AOC bug list batch 2, all opt-in with mods.stonehearth.stonehearth_expanded_<name> = 1:
--   storage_rating_free    PATCH 40 (AOC list V-566, catalogue C6): a storage whose matching items are all reserved was
--                          rated like one with free items, so the fetch picked it and stalled; it now rates 0
--   storage_lease_wake     PATCH 41 (V-1048, C7): a storage pick with every match reserved set nothing that woke it; it
--                          now waits for a reservation to end and chooses again on the next game loop
--   restock_wake_on_space  PATCH 42 (V-848, C10): items the restock director could not place waited 5-10 game minutes
--                          even when a storage got room; "has room again" now offers them at once
--   restock_watchdog_spread PATCH 43 (V-288, C9): every restock watchdog fired in the same frame every 30 game minutes;
--                          each now starts after its own 1-29 minute offset
--   best_item_consistent   PATCH 44 (V-1050, E6): the best-item search could publish its old item with a newer item's
--                          rating, and re-published identical results; both fixed
--   consumable_use_once    PATCH 46 (V-608, E12): an equipped potion was removed only after its animation, so a save
--                          during it let it be used twice; it is now removed first
--   cistern_roof_recheck   PATCH 48 (V-368, G1): a cistern noticed a roof only when the weather changed; it now checks
--                          every 30 game minutes while it rains
--   graze_needs_feed       PATCH 49 (G3, ACE part of V-1121): grazing animals picked the grass seed, which has no feed data
--   rabbit_chop_length     PATCH 51 (V-638, G9): the rabbit iron / steel axe chop effects counted a track with no type
--                          in their length, so those chops took longer
--   gift_letter_expiry     PATCH 39 (GAMEPLAY; opt-in mods.stonehearth_expanded_bugfix.gift_letter_expiry = true, the one key also read
--                          by stonehearth_expanded_bugfix's stock part; dev-comment #5): ACE's listener that moves a gift letter's
--                          quest on when the letter expires unopened was lost on every load; it is made again on load,
--                          and with The Hunter (whose start makes none) after each new letter's start too.
--                          Also: ACE's destroy reaches stock's destroy again (ace_donation_dialog_encounter.lua:116 kept
--                          the class library's wrapper), so a pending letter goes with its destroyed encounter
--   gift_letter_expired_repair PATCH 71 (GAMEPLAY, changes an old save's quest state; opt-in
--                          mods.stonehearth_expanded_bugfix.gift_letter_expired_repair = true, the one key also read by stonehearth_expanded_bugfix's
--                          stock part; decision 16): a gift letter that already expired unopened in an older save (lost
--                          listener after a load, or The Hunter's start) left its quest waiting for good; at load such a
--                          quest takes its next step once
--   jungle_day_repeat      PATCH 70 (GAMEPLAY; opt-in mods.stonehearth_expanded_bugfix.jungle_day_repeat = true, the one key also read
--                          by stonehearth_expanded_bugfix's stock part; decision 17): Jungle Day picked two days in a row only renewed
--                          the buff, so the second day's weather got no crop bonus; now it gets its 3x too (never 9x)
--   fabricate_failsafe_wait PATCH 52 (GAMEPLAY, the failsafe's timing; opt-in mods.stonehearth.stonehearth_expanded_fabricate_failsafe_wait =
--                          1, or the number of extra waits 2-11): ACE's 5 s fabricate-chunk failsafe no longer throws away
--                          a path search the builder started for that chunk while it still runs: up to N more 5 s waits
--                          (1 = 3, at most 20 s); a chain stuck without a running search is still dropped at 5 s
--   wanderer_fallback_restore PATCH 54 (exact; opt-in mods.stonehearth_expanded_bugfix.immigrant_fallback_restore = true, the key of
--                          stonehearth_expanded_bugfix's stock part; forum 2b #12): ACE's lone wanderer search resumed after a load with
--                          a nil fallback spawn spot; the spot is worked out again, as ACE's _find_spawn_location does
--   pasture_feed_spot_ace  PATCH 55 (error path; opt-in mods.stonehearth_expanded_bugfix.pasture_feed_spot = true, the key of
--                          stonehearth_expanded_bugfix's stock part; forum 2b #13): ACE's feed action dropped feed outside the pasture
--                          (e.g. at the map edge); such feed now goes by the pasture's centre
--   path_points_reuse      PATCH 53 (exact; on by default, off: mods.stonehearth.stonehearth_expanded_path_points_reuse = 0, 2 = verify): ACE's
--                          follow_path reads a mover's path points once per mover instead of on every path step. The mover is
--                          held weakly (2026-11-28: a strong reference leaked every mover through the engine's registry ref to
--                          the callback; docs\path_vector_leak.md). Diagnostic: mods.stonehearth.stonehearth_expanded_mover_census = 1
--                          logs live / made movers every 5 min (off by default)
--   AOC bug list batch 3 (PATCH 56-64 are ACE UI fixes in ui\expanded_ace_ui.js):
--   place_on_structure_recheck PATCH 65 (error path; on unless mods.stonehearth.stonehearth_expanded_place_on_structure_recheck = 0;
--                          AOC list V-1128, catalogue F8): a support torn down or an item destroyed during the placement
--                          animation raised after the carried item had left the world; now checked again after it. With AOC:
--                          runs in either load order while PATCH 204 is on (takes the slot from AOC's V-936 copy), else
--                          stands down for AOC's copy
--   storage_dead_entries   PATCH 67 (exact clean-up; on by default, off: mods.stonehearth.stonehearth_expanded_storage_dead_entries = 0; V-754, C17):
--                          universal storages destroyed at load stayed in the save; listeners left at controller destroy
--   swimming_target_skip   PATCH 68 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_swimming_target_skip = 0; V-843, G5):
--                          archers and trappers took a fish in the water as a target and looped between combat and idle
--   water_merge_level      PATCH 69 (on by default since 2026-12-05, play test pending; off: mods.stonehearth.stonehearth_expanded_water_merge_level = 0;
--                          V-1186, G7; moved here from stonehearth_expanded_bugfix 2026-11-22): a merge of ACE's infinite world-edge water
--                          with a body at the same level asserted on every water tick; it now merges unevenly
--   level_cap_on_big_xp    PATCH 73 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_level_cap_on_big_xp = 0; user
--                          bug report 2026-11-22, docs\level_cap_bug.md): one big XP gain levelled a unit past its job's
--                          max level (care_cats felines with the XP town bonus reached 7 and 8 of 6); it now stops at the
--                          max level
--   level_cap_repair       PATCH 74 (changes save content; OFF by default, on: mods.stonehearth.stonehearth_expanded_level_cap_repair =
--                          1; user YES 2026-11-22, docs\level_cap_bug.md section 6): once at each load, a unit already
--                          past its job's max level goes back to it (job level, total level and so max HP, XP kept below
--                          the new next-level cost); units at or below the cap are not touched
--   food_quality_first     PATCH 75 (GAMEPLAY, user decision 2026-11-22; on by default, off:
--                          mods.stonehearth.stonehearth_expanded_food_quality_first = 0): among foods that rate the same, the eat search
--                          takes the one of the best item quality (masterwork, excellent, fine, normal); ACE ignored item
--                          quality when choosing food (docs\food_choice.md 6)
--   pi_filter_native       PATCH 76 (exact; on by default, off: mods.stonehearth.stonehearth_expanded_pi_filter_native = 0;
--                          filter_cache_cb probe 2026-11-22, docs\filter_cache_cb.md): lists ACE's per-hearthling
--                          periodic-interaction filters for the hook (hook\features.ini filter_req_comp), which answers
--                          them itself for entities without that component; same calls, same answers
--   catalog_lazy_materials PATCH 77 (exact; on by default, off: mods.stonehearth.stonehearth_expanded_catalog_lazy_materials = 0, 2 =
--                          verify; AOC V-1220): the catalog's material id -> uris map is built per id on its first lookup
--                          instead of for every subset of every item at load (200 save: 2.17 M subset ids in game). Lives
--                          in services\server\catalog\catalog_service_shim.lua (manifest override; see that file)
--   AOC 0.97.9 / ACE upstream batch 4 (docs\aoc_0979_changes.md), all on by default, off with mods.stonehearth.stonehearth_expanded_<name> = 0:
--   water_rain_evaporate   PATCH 98 (error path; AOC list V-1222, Task D 4.1): a water sponge or pump drawing from a puddle
--                          raised a script error on every hydrology tick of rain; it now takes nothing then (ACE
--                          0.9.6.22 returns 0 there, which makes water from nothing: answered "nothing taken" too)
--   drop_off_delivery_gone PATCH 99 (error path; V-1266): a material drop-off at a building whose delivery point was gone
--                          banked the material, then raised with the item still carried (counted twice); now it aborts first
--   egg_hunt_nil_spot      PATCH 100 (error path; V-1160, Task D 1.25): a Firstbloom egg hunt raised at its start when an egg
--                          spot came out nil; that try's egg is destroyed and another spot tried (at most 60 tries per egg).
--                          ACE 0.9.6.22 skips the nil spot itself but leaves the egg and has no cap: ours applies there too
--                          (with AOC, ours in either load order: AOC loaded first, ours takes the slot from its V-1160 / V-842)
--   party_destroy_patrol   PATCH 80 (error path; V-1199): a party destroyed with members raised in ACE's patrol code and the
--                          destroy stopped (enemy units stayed in the world); it now runs to the end
--   crafter_info_no_population PATCH 81 (error path; V-1271): crafter info for a player without a population raised at every
--                          load and kingdom change; its maps now stay empty
--   quest_storage_bulletin_gone PATCH 82 (error path; V-1278): a quest storage whose bulletin is gone raised at every item
--                          change (no all-requirements event); the bulletin row is now written only to a live bulletin
--   universal_storage_transfer_typo PATCH 83 (exact; V-1225): ACE's filter cache reset after the load-time transfer into
--                          universal storages never ran (and names `desination`); each filled storage now gets it once
--   craft_order_self_list  PATCH 84 (exact, save size; V-1237): a finished crafting order kept its list of linked orders
--                          (itself included), so finished orders stayed in every save; the list now goes with the order
--   faction_destroyed_combat PATCH 97 (error path, on by default; off: mods.stonehearth.stonehearth_expanded_faction_destroyed_combat = 0;
--                          V-1277, the ACE twin of stonehearth_expanded_bugfix faction_destroyed_listeners): an engagement report for a
--                          population removed in multiplayer raised in ACE's _on_combat_started; it is now ignored
--   cleric_heal_unstick    PATCH 104 (stuck state only, on by default; off: mods.stonehearth.stonehearth_expanded_cleric_heal_unstick = 0;
--                          ACE Discord 2023-24): a cleric could stay stuck in its heal animation until given an order; a
--                          heal still running 30 s (game time) after it started is now ended, and the log says where it hung
--   healing_item_lease_wake PATCH 106 (timing, on by default; off: mods.stonehearth.stonehearth_expanded_healing_item_lease_wake = 0; AOC
--                          V-974, E16): a healer whose medicine was all reserved waited for unrelated new medicine; it now
--                          looks again one game loop after one of those reservations ends
--   pass_out_off_build_site PATCH 108 (GAMEPLAY, on by default; off: mods.stonehearth.stonehearth_expanded_pass_out_off_build_site = 0;
--                          AOC list E13): a citizen passing out from exhaustion on an active build site first walks to the
--                          nearest connected spot outside it (stonehearth_expanded_bugfix sleep_off_build_site's step in ACE's pass-out)
--   drop_equipment_off_build_site PATCH 109 (GAMEPLAY, on by default; off: mods.stonehearth.stonehearth_expanded_drop_equipment_off_build_site
--                          = 0; user request 2026-11-26): equipment ACE's _drop_equipment drops on an active build site is
--                          placed at the nearest spot outside it
--   idle_drop_grace_ace    PATCH 110 (GAMEPLAY, on by default; off: mods.stonehearth.stonehearth_expanded_idle_drop_grace_ace = 0; 1.1
--                          item 19): ACE's idle drop breathed once, then emptied the hands and backpack on the spot; it now
--                          breathes as long as stonehearth_expanded_bugfix idle_drop_grace (2 breaths, about 6 game seconds)
--   combat_probe_kite, combat_probe_party_skip PATCH 111 (diagnostic, logging only; OFF by default, opt-in:
--                          mods.stonehearth.stonehearth_expanded_combat_probe = 1; 1.1 items 29 / 18): counts why ACE's combat
--                          idle kite chose no destination (friendly, no weapon, > 3 above, range, already at range-1, no
--                          direct path, blocked end point), destinations, kite runs arrived / stopped early (and why
--                          they stopped: unit gone, target gone, no target, target switched, attack ready, attack not
--                          ready; an attack begun within 2 s); and party orders ACE does not give to members with job
--                          work off. A report every 5 min; nothing changes
--   task_start_backpack_ace PATCH 112 (GAMEPLAY; follows mods.stonehearth_expanded_bugfix.task_start_backpack, on by default; own
--                          off: mods.stonehearth.stonehearth_expanded_task_start_backpack_ace = 0; 1.1 item 19 option 3):
--                          ACE's task starts that first put the carried item on the ground (drinking, eating, passing
--                          out, a military bed, patrols, repair, job change, collecting an ingredient, ...) put it into
--                          the backpack (a full one: into storage first, or over its capacity by one), as the bugfix's
--                          task_start_backpack does for the stock ones
--   backpack_to_storage_ace PATCH 113 (GAMEPLAY; follows mods.stonehearth_expanded_bugfix.backpack_to_storage, on by default; own
--                          off: mods.stonehearth.stonehearth_expanded_backpack_to_storage_ace = 0; 1.1 item 19 option 4):
--                          ACE's restock errand start, idle drop, workshop, patrol and training starts take the hands
--                          and backpack into storage (nearest storage that takes the item, has room and is reachable;
--                          ACE's universal storage measured at its nearest access node); what none takes stays in the
--                          backpack
--   kite_path_grid_ace     PATCH 114 (GAMEPLAY, an ACE bug; on by default; off: mods.stonehearth.stonehearth_expanded_kite_path_grid_ace
--                          = 0; 1.1 item 29, GitHub #7): ACE's combat idle kite checked its "direct path from the target"
--                          rule between off-grid world locations, which nearly always fails, so ranged units almost never
--                          stepped back on open ground; the check now runs between the blocks the two stand on (a wall,
--                          fence or moat still stops the kite)
--   restock_rescan_ace     PATCH 115 (GAMEPLAY timing, a performance change; on by default; off:
--                          mods.stonehearth.stonehearth_expanded_restock_rescan_ace = 0; RS1, user 2026-12-04): a hauler
--                          waiting for a restock errand checks only the errand an "errand available" event names, with a
--                          full re-scan of all errands at most every 5 game s (and one at the end of that window when an
--                          event found nothing), instead of re-scanning every errand on every event
--   field_sky_rays         PATCH 116 (exact, a performance change; on by default; off:
--                          mods.stonehearth.stonehearth_expanded_field_sky_rays = 0, 2 = verify; AOC idea v1482, clean-room):
--                          the farm sunlight check's sky rays are answered by the engine's shoot_ray (ACE's block-by-block
--                          walk only past a blocked block it ignores, e.g. crops) and its 5 ray directions are built once;
--                          same answers, same calls of the ignore function
--   AOC 0.99.1 comparison, (2a)-(2c) (docs\aoc_0991_fixes.md; PATCH numbers provisional; each on by default, off:
--                          mods.stonehearth.stonehearth_expanded_<name> = 0; with AOC as docs\aoc_best_of.md says: one fix,
--                          whichever loads first, for 117-121, 123-125, 143, 150-153, 157, 158; ours in both orders for 122
--                          and 155 (AOC first: ours takes the slot from AOC's twin); AOC's kept for 154, 156, 159, 160):
--   projectile_offworld_target PATCH 117 (error path, V-1408): a projectile whose target is out of the world waits
--                          instead of a script error on every game loop
--   fish_trap_setup_destroyed PATCH 118 (error path, V-1282): a fish trap that removes itself for lack of water stops
--                          its setup
--   harvest_crop_gone_ace  PATCH 119 (error path, V-1464 ACE half): a crop gone during the harvest animation is not
--                          harvested (the loop ends; no drop)
--   water_top_layer_height_ace PATCH 120 (error path, V-1343 ACE half): a water body whose whole top layer is removed
--                          takes its height down with it
--   jacko_raycast_require  PATCH 121 (error path, V-1396; ACE 0.9.6.22+): Jacko the protector's thought interval gets
--                          its RaycastLib
--   sleep_alarm_sweep_ace  PATCH 122 (leak, exact, V-1420 ACE half): dead go-to-sleep alarms swept out of the calendar
--   reembark_pets_release  PATCH 123 (leak, exact, V-757): the re-embark pet list is dropped once the camp is placed
--   vine_season_first_model PATCH 124 (display, V-1490): a seasonal vine made during a season change gets a model
--   engineer_recipe_texts  PATCH 125 (text, V-1321): the Golden Gourd Gun / Potato Pounder recipes show their own texts
--   elbezar_return_edge    PATCH 143 (stuck quest, V-1287; Candledark add-on): "We'll do it" after a "no" goes on with
--                          Elbezar's dialog
--   AOC 0.99.1 comparison, (2d) behaviour changes (user decisions 2026-12-04; behaviour, needs play test; on by default
--                          (161 since 2026-12-05, was opt-in); off: mods.stonehearth.stonehearth_expanded_<name> = 0):
--   building_demolish_exact_stacks PATCH 150 (V-1348), healer_clear_no_patient PATCH 151 (V-1487), transform_one_roll
--                          PATCH 152 (V-1401), maintain_auto_order_items PATCH 153 (V-1284), auto_queue_off_counts PATCH
--                          154 (V-1484), pasture_type_old_animals PATCH 155 (V-1395), merchant_draw_repeat PATCH 156
--                          (V-1314), pet_owner_real_pets PATCH 157 (V-1313), sales_shelf_root_quality PATCH 158 (V-1349),
--                          combat_rest_until_start PATCH 159 (V-1485), unequip_to_storage PATCH 160 (V-454; the removed
--                          gear goes into storage, "Equipping Gear"), builder_material_rerate PATCH 161 (V-1051;
--                          on by default since 2026-12-05, was opt-in)
--   mining_tostring_cut    PATCH 190 (exact, a performance change; OFF until its in-game verify run; on:
--                          mods.stonehearth.stonehearth_expanded_mining_tostring_cut = 1, 2 = verify; 1.1 item 26): ACE's
--                          mining loot functions pretty-print the loot tables for log lines that are not written (0.3-0.45
--                          ms per tick on the 200 save); the copies make that text only when the line is written
--   egg_hunt_ladders       PATCH 200 (GAMEPLAY, the user's request 2026-12-05; on by default, off: mods.stonehearth.
--                          stonehearth_expanded_egg_hunt_ladders = 0): a Firstbloom egg ordered collected that no hearthling
--                          can reach (a cliff top, ledge, roof or pit) gets one ladder, as mining does; released once the
--                          egg is gone and nobody is up there (at most 3 at once). Only the player's order starts it: a
--                          hidden egg (basket, sack, urn, ...: Reveal only) or an egg nobody ordered is never looked at
--   AOC 0.99.2 comparison (docs\aoc_0992_compare.md; on by default except 197; off: mods.stonehearth.stonehearth_expanded_<name>
--                          = 0; each stands down only when AOC's own fix holds the function):
--   roots_release_after_load PATCH 191 (load, V-1419): a rooted target is freed at its drawn time also after a load
--   skep_timer_saved       PATCH 192 (load, V-1418; ACE 0.9.6.22+): a bee skep's pollination interval is kept in the save
--   restock_extra_items_compact PATCH 193 (exact, V-567): a restock errand's extra-item list has no holes after its trim
--   drop_off_bank_after_putdown PATCH 194 (exact, V-590): building material is banked once the put-down is done
--   material_release_costs_changed PATCH 195 (exact, V-679): a material booking given back wakes waiting haulers
--   fabricate_filter_per_player PATCH 196 (exact, V-737): the chunk filter is made from the player, not the first builder
--   egg_hunt_spacing       PATCH 197 (GAMEPLAY, V-842; on unless mods.stonehearth.stonehearth_expanded_egg_hunt_spacing = 0):
--                          Firstbloom eggs keep ACE's 15 blocks from each other (30 tries per egg); with AOC ours, AOC's V-842 off
--   egg_hunt_after_load    PATCH 201 (bug, V-628 + V-630; on unless mods.stonehearth.stonehearth_expanded_egg_hunt_after_load = 0):
--                          a Firstbloom egg hunt in progress across a save / load gets its collection listener back
--                          (exactly one, also with AOC in either order) and its egg list made dense, so eggs count again
--   Also from that comparison: PATCH 117 / 123 stand down only when AOC's V-687 / V-757 holds the slot; PATCH 73 accepts
--                          AOC's V-1375 level_up wrapper; PATCH 83 skips a storage without filter caches
--   AOC-missing fixes (docs\aoc_missing_fixes.md, 2026-12-05; ACE bugs AOC fixes and we did not; all exact, on by default):
--   placement_task_no_catalog PATCH 202 (error path, V-1157 ACE half): an item the catalog does not know gets ACE's own
--                          "no root entity" answer for its placement task, not a script error
--   vine_walk_ground       PATCH 203 (V-1489): a spreading vine's (daisies, lingonberry) last-resort spot needs a growable
--                          surface within its drop, as the walk's end does; the walk's random draws stay ACE's
--   dead_hive_extra_honey  PATCH 299 (GAMEPLAY, loot; V-531; user decision 2026-12-05; on unless
--                          mods.stonehearth.stonehearth_expanded_dead_hive_extra_honey = 0): a dead beehive's 0-1 extra
--                          honey (listed under a field no harvest reads) is in the loot table its harvest rolls
--   place_turned_envelope  PATCH 204 (V-936): the worker tests a turned item against building sites turned, as the cursor
--                          did (a turned gate next to a site was refused and dropped); lives in PATCH 65's copy, and with
--                          it PATCH 65 runs with AOC too (AOC's V-936 / V-1128 copy off in either load order)
--   AOC gameplay fixes (docs\aoc_gameplay_fixes_ace.md, 2026-12-05; ACE bugs AOC fixes and we did not; GAMEPLAY, the
--   user's yes for each, all on by default; mods.stonehearth.stonehearth_expanded_<name> = 0 turns one off):
--   level_titles_event     PATCH 206 (V-1375): a level-up tells the titles the new total level, so the six total-level
--                          titles (6 / 11 / 16 / 31 / 61 / 91) are given; with AOC ours, AOC's V-1375 off
--   consumable_ready_check PATCH 207 (V-1486): an equipped consumable is used only while it is the item the action readied
--                          with and its condition still holds (a healed hearthling no longer drinks its potion); with
--                          AOC ours, AOC's V-1486 off
--   errand_valid_window    PATCH 208 (V-1104): a restock errand found valid skips the topology query for 20 game seconds
--                          (ACE's window was 20 ms); everything else is checked each time; with AOC ours, AOC's V-1104 off
--   npc_entity_gear        PATCH 209 (V-665): Thorulf and Karuna get the gear their entity files list; with AOC ours,
--                          AOC's V-665 adds nothing
--   shop_alias_targets     PATCH 210 (V-648): 16 ACE shop aliases no manifest registers are matched as their registered
--                          items (more goods in shops); lives in PATCH 2, so with AOC AOC's V-648 is the one used
--   host_only_settings     PATCH 212 (V-121, multiplayer): host-only settings are the host's for every player, and a
--                          guest cannot change the host's network setting; with AOC both run (the same decisions)
--   title_criteria_sender  PATCH 213 (V-119, multiplayer): one player's settings OK re-selects only that player's titles;
--                          with AOC both run (the same decisions)
--   (PATCH 211 planter_unlock_sort is in ui\expanded_ace_ui.js. V-922, meteors outside the map: ACE 0.9.6.22 fixed it.)

stonehearth_expanded_ace = {}

local function log(msg)
   -- write_ uses its third argument as a string.format format (radiant/modules/log.lua:28-38), so '%' is escaped: a
   -- percentage or an error text in msg must not throw inside the caller
   radiant.log.write_('stonehearth_expanded_ace', 0, (('stonehearth_expanded_ace: ' .. tostring(msg)):gsub('%%', '%%%%')))
end

-- Version guard (as AOC does it): a function is replaced only if it is exactly the ACE 0.9.6.21b one, checked by its
-- source file and line span. After an ACE update the fix stands down and logs why, instead of overwriting newer code.
-- the function is defined in that file at lines first-last, or at one of the further line pairs (first2, last2, ...): a
-- fix that works on more than one ACE version lists one pair per version (0.9.6.21b first, then 0.9.6.22)
local function same_span(fn, file, first, last, ...)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   if info == nil or type(info.source) ~= 'string' or info.source:find(file, 1, true) == nil then
      return false
   end
   local spans = { first, last, ... }
   for i = 1, #spans - 1, 2 do
      if info.linedefined == spans[i] and info.lastlinedefined == spans[i + 1] then
         return true
      end
   end
   return false
end

-- AOC (Workshop 3783969029) stand-downs that look at the slot, not at the mod (AOC 0.99.2 comparison, aoc0992-fixes):
-- true when fn was defined in AOC's own file aoc/patches/<aoc_file>, i.e. AOC's fix of that bug really holds the
-- function. AOC being installed is not enough: AOC skips a fix of its own when another patch holds a function that fix
-- pins (also patches of ours, e.g. PATCH 38 / 31), and on such boots a fix of ours that stood down for "AOC is
-- installed" left the bug to nobody (night check 2026-12-05). Only the file's path is read (debug.getinfo, as same_span).
local function aoc_holds(fn, aoc_file)
   if type(fn) ~= 'function' or not debug or not debug.getinfo then
      return false
   end
   local info = debug.getinfo(fn, 'S')
   return info ~= nil and type(info.source) == 'string'
         and (info.source:gsub('\\', '/')):find('aoc/patches/' .. aoc_file, 1, true) ~= nil
end

-- One fix per bug, the better one, in either load order (docs\aoc_best_of.md, branch aoc-best-of): where AOC's fix is the
-- better one, or ours would make AOC skip more of its fixes, ours stands down whenever AOC is installed and registers
-- the slot here; at the first game loop each one logs whether AOC's fix really holds it (a WARNING when not: then neither
-- mod fixes that bug in this game). get() reads the slot's function then; aoc_file is AOC's patch file for that bug.
local aoc_watch = { list = {} }
stonehearth_expanded_ace._aoc_watch = aoc_watch                        -- (offline test)
function aoc_watch.add(name, id, slot, aoc_file, get)
   aoc_watch.list[#aoc_watch.list + 1] = { name = name, id = id, slot = slot, file = aoc_file, get = get }
   return 'AOC is installed (AOC\'s ' .. id .. ' fix of this bug is the one used)'
end
function aoc_watch.check()
   for _, w in ipairs(aoc_watch.list) do
      local ok, fn = pcall(w.get)
      local info = ok and type(fn) == 'function' and debug and debug.getinfo and debug.getinfo(fn, 'S')
      local src = info and (tostring(info.source):gsub('\\', '/'):gsub('^@', '')) .. ':' .. tostring(info.linedefined) or tostring(fn)
      if ok and aoc_holds(fn, w.file) then
         log(string.format('%s: AOC\'s %s fix holds %s (aoc/patches/%s)', w.name, w.id, w.slot, w.file))
      elseif ok and src:find('aoc/patches/', 1, true) then
         log(string.format('%s: %s is held by another AOC patch (%s); AOC\'s %s fix may sit under it', w.name, w.slot, src, w.id))
      else
         log(string.format('%s: WARNING: AOC\'s %s fix does not hold %s (%s): ours stood down, so neither mod fixes this bug in this game',
               w.name, w.id, w.slot, src))
      end
   end
end

local function first_run(tag)   -- returns a function that logs once, the first time patched code runs
   local done = false
   return function()
      if not done then
         done = true
         log(tag .. ': patched code is running')
      end
   end
end

-- For the opt-in gameplay patches: returns a function to call whenever the patch changed a decision; it writes
-- "<tag>: <describe()>" at most once per real-time minute (the first call writes at once), so a play-test log shows what
-- the patch did. radiant.get_realtime is the real-time tracker's clock in seconds.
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

-- Switches (user_settings.json). ONE rule for every switch of our mods (pre-beta review 2026-11-22; stonehearth_expanded_bugfix /
-- aifix / buildfix / markers / tracefix and the UI files use the same one):
--   off = false / 0 / "0" / "false" / "off",  on = true / 1 / "1" / "true" / "on"  (any case, spaces ignored);
--   a number, or a string that is one, is that number (switches that take a value: seconds, counts, 2 = verify);
--   a word the switch itself accepts (its `words`) is that word; anything else counts as unset (the switch's default),
--   with one log line for that key.
-- switch(key, default, words): mods.stonehearth.<key> as a number (off 0, on 1), the default when unset (0 if not given).
-- flag(full_key, default): any key as true / false (numbers other than 0 / 1 are not a flag: the default).
local SWITCH_OFF = { ['0'] = true, ['false'] = true, ['off'] = true }
local SWITCH_ON = { ['1'] = true, ['true'] = true, ['on'] = true }
local switch_warned = {}
local function switch_read(full_key, default, as_flag, words, valid)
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
      elseif tonumber(s) ~= nil then
         v = tonumber(s)
      elseif words and words[s] then
         return s
      else
         v = nil
      end
   end
   if v == false or v == 0 then
      if as_flag then return false end   -- (not "as_flag and false or 0": that gives 0, which Lua counts as true)
      return 0
   elseif v == true or v == 1 then
      if as_flag then return true end
      return 1
   elseif type(v) == 'number' and not as_flag and valid and valid(v) then
      return v
   end
   if not switch_warned[full_key] then
      switch_warned[full_key] = true
      log(string.format('setting %s = %s is not a switch value (off: false / 0 / "0" / "false" / "off"; on: true / 1 / "1" / "true" / "on"); its default (%s) is used',
            full_key, tostring(raw), tostring(default)))
   end
   return default
end
-- switch(key, default, words, valid): an on/off switch gives 0 or 1; `valid` (a test on a number) lets a valued switch
-- (a mode, seconds, a count) give other numbers too; `words` lists the words it accepts besides on / off.
local function switch(key, default, words, valid)
   return switch_read('mods.stonehearth.' .. key, default or 0, false, words, valid)
end
local function upto(lo, hi)
   return function(n) return n >= lo and n <= hi end
end
local function at_least(lo)
   return function(n) return n >= lo end
end
local function flag(full_key, default)
   return switch_read(full_key, default, true)
end
local function is_on(mode)
   return mode == true or (tonumber(mode) or 0) > 0
end
stonehearth_expanded_ace._switch, stonehearth_expanded_ace._flag = switch, flag   -- (offline test)

-- PATCH 3 ----------------------------------------------------------------------------------------------------------------- Results never change once the mods are loaded; failures (nil) are not cached, so missing aliases behave as before.
-- With AOC (aoc-best-of-3): AOC's V-355 (PATCH 2's twin, the better one; see there) pins ACE's converter when it installs
-- (ACE's event, in either order with ours) and skips, with V-1132 and V-648, when it is not ACE's. So with AOC installed
-- the cache goes in at the first game loop, after AOC's install; until then ACE's converter answers (the same results).
-- V-355 then calls the converter in the slot (ours) instead of its own per-stocking memo: the same paths.
local function fix_canonical_path_cache()
   local res = radiant.resources
   if type(res and res.convert_to_canonical_path) ~= 'function' then
      return 'radiant.resources.convert_to_canonical_path not found'
   end
   local cache = {}
   local ran = first_run('canonical_path_cache')
   local function put_in()
      local orig = res.convert_to_canonical_path
      res.convert_to_canonical_path = function(uri)
         local path = cache[uri]
         if path == nil then
            path = orig(uri)
            if path ~= nil and uri ~= nil then
               cache[uri] = path
            end
            ran()
         end
         return path
      end
   end
   if rawget(_G, 'aoc') ~= nil and type(radiant.on_game_loop_once) == 'function' then
      radiant.on_game_loop_once('stonehearth_expanded_ace canonical_path_cache (after AOC)', function()
            if type(res.convert_to_canonical_path) == 'function' then
               put_in()
               log('canonical_path_cache: with AOC: the cache went in at the first game loop, after AOC\'s install (AOC\'s V-355 pins ACE\'s converter there)')
            end
         end)
      log('canonical_path_cache: on (AOC is installed: the cache goes in at the first game loop, after AOC\'s V-355 pinned ACE\'s converter)')
      return
   end
   put_in()
end

-- PATCH 2 ---------------------------------------------------------------------------------------------------------------
-- ACE's AceShop:_item_matches_inventory_spec (mixed into the vanilla Shop class), with the canonical paths of each
-- inventory_spec.items list computed once per spec table instead of for every catalog item. Same result, including the
-- old nil == nil match.
-- With AOC (docs\aoc_best_of.md, aoc-best-of-3: AOC kept): AOC's V-355 (aoc/patches/v355_shop_uri.lua) is the better fix
-- of this cost: its stock_shop wrapper memoizes every conversion of one stocking (also the aliases that do not resolve),
-- its V-1132 (v1132_shopcandidates.lua, needs V-355) asks the matcher only for the catalog items that can match an entry
-- instead of the whole catalog per entry, and its V-648 (v648_shopalias.lua, needs V-355; another bug, which ours does
-- not fix) stocks the items of 16 ACE shop aliases that no manifest registers. V-355 pins this function and PATCH 3's
-- converter, so ours going first made all three skip, and with AOC first ours refused on V-355's replica. So with AOC
-- installed ours stands down in either load order (PATCH 3 then wraps the converter only at the first game loop, after
-- V-355 pinned it); the first game loop logs whether V-355 holds the slot.
local function fix_shop_stock_lookup()
   if rawget(_G, 'aoc') ~= nil then
      return aoc_watch.add('shop_stock_lookup', 'V-355 (with V-1132 / V-648)', 'Shop:_item_matches_inventory_spec', 'v355_shop_uri.lua',
            function() return radiant.mods.require('stonehearth.services.server.shop.shop')._item_matches_inventory_spec end)
   end
   local Shop = radiant.mods.require('stonehearth.services.server.shop.shop')
   if not Shop or not same_span(Shop._item_matches_inventory_spec, 'ace_shop.lua', 48, 91) then
      return 'Shop._item_matches_inventory_spec is not the ACE 0.9.6.21b one (ace_shop.lua:48-91)'
   end
   local spec_paths = setmetatable({}, { __mode = 'k' })
   local function get_spec_item_paths(inventory_spec)
      local set = spec_paths[inventory_spec]
      if not set then
         set = { paths = {}, has_nil = false }
         for _, sellable_uri in ipairs(inventory_spec.items) do
            local item_path = radiant.resources.convert_to_canonical_path(sellable_uri)
            local alias_target = item_path == nil and stonehearth_expanded_ace._shop_alias_targets   -- PATCH 210 (V-648)
            if alias_target then
               item_path = alias_target(sellable_uri)
            end
            if item_path == nil then
               set.has_nil = true
            else
               set.paths[item_path] = true
            end
         end
         spec_paths[inventory_spec] = set
      end
      return set
   end
   local ran = first_run('shop_stock_lookup')
   Shop._item_matches_inventory_spec = function(self, inventory_spec, uri, entity_description, is_material_sellable)
      ran()
      -- check if entity matches shop rarity
      local rarities = self._sv.rarity
      if entity_description.rarity then
         if not rarities[entity_description.rarity] then
            return false
         end
      end

      local matches = false
      -- check if the entity in the list of items
      if inventory_spec.items then
         local entity_path = radiant.resources.convert_to_canonical_path(uri)
         local set = get_spec_item_paths(inventory_spec)
         if entity_path == nil then
            matches = set.has_nil
         else
            matches = set.paths[entity_path] == true
         end
      end

      if not matches then
         -- check if the entity passes any filter
         if is_material_sellable and inventory_spec.items_matching then
            for key, filter in pairs(inventory_spec.items_matching) do
               if stonehearth.shop:inventory_filter_fn(entity_description, filter) then
                  matches = true
                  break
               end
            end
         end
      end

      if not matches then
         return false
      end

      if entity_description.shopkeeper_level and entity_description.shopkeeper_level > self._sv.shopkeeper_level then
         return false
      end

      return true
   end
   stonehearth_expanded_ace._shop_stock_lookup_on = true                 -- (PATCH 210 lives in this matcher)
end

-- PATCH 4 ---------------------------------------------------------------------------------------------------------------
-- ACE's FabricateChunk: an item search can report a second, different chunk before the AI acted on the first one;
-- found_cb then called ai:set_think_output() again (engine CHECK, script error, action restarts) and overwrote its
-- failsafe timer. Now one think output per think pass. The engine's AI loads the action by alias through the script
-- host's cache; the compound action factory keeps the class as _base_action, patched in place.
-- Hook for PATCH 7 skip_full_chunks (a gameplay change, opt-in): found_cb asks the class's optional
-- _stonehearth_expanded_skip_chunk(action, chunk, entity) whether to pass on a chunk (true = pass, chunk not marked, offered again
-- later). It is nil unless PATCH 7 is switched on, so otherwise this patch behaves exactly as before. The function must
-- not throw.
local RETRY_TIMEOUT = 2500      -- as in ACE's fabricate_chunk_action.lua
local FAILSAFE_TIMEOUT = 5000

-- PATCH 8 (speed_scaled_waits, opt-in) switches this on: ACE's real-time 2.5 s retry wait divided by the game speed
-- when it is above 1x. Off (default), at 1x or paused: the stock value. Only the retry: the 5 s failsafe stays in real
-- time (it bounds the builder's think chain - material wait and A* path search - which runs no faster at 4x).
local SCALE_WAITS = false
local scaled_ran = false
local function retry_ms()
   local ms = RETRY_TIMEOUT
   if not SCALE_WAITS then
      return ms
   end
   local gs = stonehearth and stonehearth.game_speed
   local ok, speed = pcall(function() return gs and gs:get_game_speed() end)
   if ok and type(speed) == 'number' and speed > 1 then
      if not scaled_ran then
         scaled_ran = true
         log(string.format('speed_scaled_waits: patched code is running (speed %s: %d ms -> %.0f ms)', tostring(speed), ms, ms / speed))
      end
      return ms / speed
   end
   return ms
end
stonehearth_expanded_ace._retry_ms = retry_ms                              -- (offline test)

-- PATCH 52 (fabricate_failsafe_wait, opt-in) sets FAILSAFE_WAIT.extra > 0: when the 5 s failsafe fires while a path
-- search that this builder started after it found the chunk is still running, the failsafe waits another 5 s instead of
-- dropping the chunk, at most `extra` times. 0 (default): ACE's failsafe exactly. "Started after the chunk was found" =
-- a shared A* search (stock PathFinderComponent._astar_pathfinders, one per start cell) that was not there when the
-- failsafe was armed, still has its engine pathfinder (AStarSearch._pathfinder) and at least one destination.
local FAILSAFE_WAIT = { extra = 0, waits = 0, released = 0 }
local function failsafe_searches(entity)   -- the builder's live shared A* searches, or nil
   local pfc = entity and entity:is_valid() and entity:get_component('stonehearth:pathfinder')
   local t = pfc and pfc._astar_pathfinders
   return type(t) == 'table' and t or nil
end
local function failsafe_snapshot(entity)   -- the searches there when the failsafe is armed (weak: never kept alive here)
   local seen = setmetatable({}, { __mode = 'k' })
   local ok, t = pcall(failsafe_searches, entity)
   if ok and t then
      for _, s in pairs(t) do
         seen[s] = true
      end
   end
   return seen
end
local function failsafe_chain_searching(entity, seen)   -- a search started since the snapshot is still running
   local ok, t = pcall(failsafe_searches, entity)
   if not ok or not t then
      return false
   end
   for _, s in pairs(t) do
      if type(s) == 'table' and not seen[s] and s._pathfinder ~= nil and type(s._destinations) == 'table'
            and next(s._destinations) ~= nil then
         return true
      end
   end
   return false
end
stonehearth_expanded_ace._failsafe_wait = FAILSAFE_WAIT                     -- (offline test)

local FAB_CLASSES = {}          -- classes patched here (PATCH 7 sets its check on these)

local function patch_fabricate_class(cls, ran)
   if cls._stonehearth_expanded_patched then
      return
   end
   cls._stonehearth_expanded_patched = true
   FAB_CLASSES[#FAB_CLASSES + 1] = cls
   local orig_start_thinking = cls.start_thinking
   cls.start_thinking = function(self, ai, entity, args)
      self._stonehearth_expanded_think_output_set = false
      return orig_start_thinking(self, ai, entity, args)
   end
   cls._stonehearth_expanded_start_thinking = cls.start_thinking      -- this wrapper (PATCH 196 accepts it in the slot)
   cls._start_item_finder = function(self, ai, entity, args)
      local exhausted_cb = function()
         if self._chunk_if == nil then
            return
         end

         self._chunk_if:destroy()
         self._chunk_if = nil
         self._found_chunks = {}

         -- We exhausted the universe.  But something might have become useful in the
         -- intervening time!  Loop around after waiting for a spell, and try again.
         self._retry_timer = radiant.set_realtime_timer('fabricate chunk retry', retry_ms(), function()   -- [stonehearth_expanded] retry_ms: PATCH 8
               self:_start_item_finder(ai, entity, args)
            end)
      end

      local found_cb = function(chunk)
         if self._stonehearth_expanded_think_output_set then   -- [stonehearth_expanded] only one think output per think pass
            return false
         end
         if self._found_chunks[chunk:get_id()] then
            return false
         end
         local skip = cls._stonehearth_expanded_skip_chunk     -- [stonehearth_expanded] optional check (PATCH 7 skip_full_chunks), see above
         if skip and skip(self, chunk, entity) then
            return false
         end
         self._found_chunks[chunk:get_id()] = true
         ran()

         -- Wait, and then restart the search.  This probably only happens (mostly) when
         -- downstream thinking stalls (probably inside pickup_item, because its looking
         -- for a resource that no longer exists anywhere.)
         local function release()        -- ACE's failsafe (fabricate_chunk_action.lua:67-72)
            ai:clear_think_output()
            self._stonehearth_expanded_think_output_set = false
            ai:reject('fail safe timeout hit')
         end
         local extra = FAILSAFE_WAIT.extra                        -- [stonehearth_expanded] PATCH 52 (opt-in); 0 = ACE's failsafe
         local seen = extra > 0 and failsafe_snapshot(entity) or nil
         local function fired(left)
            if left > 0 and failsafe_chain_searching(entity, seen) then
               FAILSAFE_WAIT.waits = FAILSAFE_WAIT.waits + 1
               if FAILSAFE_WAIT.note then FAILSAFE_WAIT.note() end
               self._failsafe_timer = radiant.set_realtime_timer('fabricate chunk failsafe', FAILSAFE_TIMEOUT, function()
                     fired(left - 1)
                  end)
               return
            end
            if left < extra then
               FAILSAFE_WAIT.released = FAILSAFE_WAIT.released + 1   -- released after at least one wait
            end
            release()
         end
         self._failsafe_timer = radiant.set_realtime_timer('fabricate chunk failsafe', FAILSAFE_TIMEOUT, function()
               fired(extra)
            end)

         local building = chunk:get_component('stonehearth:build2:chunk'):get_owning_building()

         self._stonehearth_expanded_think_output_set = true
         ai:set_think_output({
            filter_fn = self._filter_fn,
            owner_player_id = self._work_player_id,
            description = 'fabricate chunks',
            action = self,
            chunk = chunk,
            building = building,
         })

         return true
      end

      if self._chunk_if then
         self._chunk_if:destroy()
      end
      self._chunk_if = entity:add_component('stonehearth:item_finder'):find_reachable_entity_type(
            self._location,
            self._filter_fn,
            found_cb,
            {
               description = 'Finding chunk',
               owner_player_id = args.owner_player_id,
               exhausted_cb = exhausted_cb,
            })
   end
end

-- With AOC (docs\aoc_best_of.md; aoc-best-of-2, runner 7's in-game finding 2026-12-05): AOC kept. AOC's V-451 copy of
-- _start_item_finder (aoc/patches/v451_fix.lua) carries V-1138 (this bug) together with fixes of bugs ours does not fix
-- (V-451's keep-alive finder, V-915's failsafe, V-921's teardown-first and V-910's far rule hooks). Ours replaces the same
-- function with a copy of its own, so it can neither take that slot exactly (AOC first) nor go in first without making
-- V-451 and the four with it skip (its pin reads ACE's 37-100; the night run saw "v451 SKIPPED", v910_far_fix / v921_fix
-- lost). So with AOC installed ours stands down in either order and AOC's V-1138 fixes this bug; the first-game-loop
-- check logs whether V-451 really holds the slot (a WARNING when not). PATCH 52 and PATCH 7, which hook into this patch's
-- copy, are off with it ("needs fabricate_chunk_once"); AOC has no fix of their bugs. Without AOC: unchanged.
local function fix_fabricate_chunk_once()
   if rawget(_G, 'aoc') ~= nil then
      return aoc_watch.add('fabricate_chunk_once', 'V-1138 (inside V-451, with V-915 / V-921 / V-910)', 'FabricateChunk:_start_item_finder',
            'v451_fix.lua', function()
               local factory = radiant.mods.require('stonehearth.ai.actions.fabrication.fabricate_chunk_action')
               return (factory._base_action or factory)._start_item_finder
            end)
   end
   local ran = first_run('fabricate_chunk_once')
   local patched = 0
   for _, uri in ipairs({ 'stonehearth:actions:fabricate_chunk', 'stonehearth/ai/actions/fabrication/fabricate_chunk_action.lua' }) do
      local ok, obj = pcall(radiant.mods.load_script, uri)
      local cls = ok and type(obj) == 'table' and obj._base_action
      if type(cls) == 'table' and cls.name == 'fabricate chunk' and not cls._stonehearth_expanded_patched then
         if not same_span(cls._start_item_finder, 'fabricate_chunk_action.lua', 37, 100)
               or not same_span(cls.start_thinking, 'fabricate_chunk_action.lua', 14, 35) then
            return 'FabricateChunk is not the ACE 0.9.6.21b one (fabricate_chunk_action.lua:14-35, 37-100)'
         end
         patch_fabricate_class(cls, ran)
         patched = patched + 1
      end
   end
   if patched == 0 then
      return 'fabricate chunk action class not found'
   end
end

-- PATCH 1, part 2 -------------------------------------------------------------------------------------------------------
-- With the engine-side door fix (door filter caches no longer invalidated on every step), a pasture animal's cached door
-- answer must refresh when it starts or stops following a shepherd: reconsider it then.
-- Coupling: once this is in place, stonehearth_expanded_ace.door_refresh_active = true. The stock-side guard in stonehearth_expanded_aifix
-- (door_frc_guard, baked) keeps every door filter cache vanilla while ACE is loaded and that flag is not set (this mod
-- disabled, or this patch refused after an ACE update), so the engine's door_frc never runs under ACE without it.
local function fix_shepherd_door_refresh()
   local C = radiant.mods.require('stonehearth.components.shepherd_pasture.shepherded_animal_component')
   local orig = C and C.set_following
   if not same_span(orig, 'ace_shepherded_animal_component.lua', 5, 17) then
      return 'ShepherdedAnimalComponent.set_following is not the ACE 0.9.6.21b one (ace_shepherded_animal_component.lua:5-17)'
   end
   local ran = first_run('shepherd_door_refresh')
   C.set_following = function(self, should_follow, shepherd)
      orig(self, should_follow, shepherd)
      local animal = self._sv and self._sv.animal
      if animal and animal:is_valid() then
         ran()
         stonehearth.ai:reconsider_entity(animal, 'shepherded animal follow status changed')
      end
   end
   stonehearth_expanded_ace.door_refresh_active = true                  -- read by stonehearth_expanded_aifix door_frc_guard
end

-- PATCH 5 ---------------------------------------------------------------------------------------------------------------
-- RestockDirector:_generate_next_errand passed a fresh closure (best_filter_fn = priority check + the storage's filter) to
-- NearbyItemSearch, which makes a native spatial cache keyed by that closure: one permanent cache + filler job per errand
-- (and the closure, with the director / source entity / storage, stays referenced forever). Now the storage's own
-- (memoized) filter goes to the search, and the per-errand priority check is applied to each result instead: the same
-- items are accepted. ACE's errand function below is the 0.9.6.21b one verbatim (restock_director.lua:743-857) except
-- for the lines marked [stonehearth_expanded]. (The game's Lua has no debug.getupvalue, so the closure cannot be unwrapped instead.)
-- PATCH 14 (restock_sync_search) switches RESTOCK_SYNC.fix on, PATCH 15 (restock_uncover) RESTOCK_SYNC.uncover; the
-- counts are kept either way (diagnostics). PATCH 193 (restock_extra_items_compact) sets RESTOCK_SYNC.compact and its
-- compact_fn.
local RESTOCK_SYNC = { fix = false, count = 0, uncover = false, lost = 0, compact = false }
local function restock_sync_seen()
   RESTOCK_SYNC.count = RESTOCK_SYNC.count + 1
   local c = RESTOCK_SYNC.count
   if c == 1 or c % 50 == 0 then
      log(string.format('restock_sync_search: a nearby-item search finished inside its constructor (%d times); %s', c,
            RESTOCK_SYNC.fix and 'the director goes on (fix on)'
            or 'ACE now keeps it as the running search, and that director starts no errand again until it is rebooted'))
   end
end
local function restock_lost_seen()
   RESTOCK_SYNC.lost = RESTOCK_SYNC.lost + 1
   local c = RESTOCK_SYNC.lost
   if c == 1 or c % 50 == 0 then
      log(string.format('restock_uncover: a restock search ended without an errand (%d times); %s', c,
            RESTOCK_SYNC.uncover and 'its target item was released (fix on)'
            or 'ACE keeps its target item marked as taken, so that director never restocks it again until it is rebooted'))
   end
end

local function fix_restock_cache_leak()
   local RD = radiant.mods.require('stonehearth.services.server.inventory.restock_director')
   local NIS = radiant.mods.require('stonehearth.services.server.inventory.nearby_item_search')
   if not RD or not same_span(RD._generate_next_errand, 'restock_director.lua', 743, 857, 753, 867) then
      return 'RestockDirector._generate_next_errand is not the ACE 0.9.6.21b one or the 0.9.6.22 one (restock_director.lua:743-857 / 753-867)'
   end
   if not NIS or not same_span(NIS.__init, 'nearby_item_search.lua', 7, 33) or not same_span(NIS._add_result, 'nearby_item_search.lua', 94, 112) then
      return 'NearbyItemSearch is not the ACE 0.9.6.21b one (nearby_item_search.lua:7-33, 94-112)'
   end
   local constants = radiant.mods.require('stonehearth.constants')
   local get_world_location = radiant.entities.get_world_location
   local get_item_quality = radiant.entities.get_item_quality
   local MAX_EXTRA_ITEMS = constants and constants.inventory and constants.inventory.restock_director
         and constants.inventory.restock_director.MAX_EXTRA_ITEMS
   if type(get_world_location) ~= 'function' or type(get_item_quality) ~= 'function' or MAX_EXTRA_ITEMS == nil then
      return 'restock_director helpers not found'
   end
   local log = radiant.log.create_logger('restock_director')
   local NearbyItemSearch = NIS
   local ran = first_run('restock_cache_leak')

   -- NearbyItemSearch: an optional extra check per result (9th constructor argument)
   local orig_init, orig_add = NIS.__init, NIS._add_result
   NIS.__init = function(self, player_id, src_entity, filter_fn, inclusion_filter_fn, exclusion_filter, max_results, done_cb, rating_fn, extra_check_fn)
      self._stonehearth_expanded_extra_check = extra_check_fn   -- before the original __init: it starts the ground search right away
      return orig_init(self, player_id, src_entity, filter_fn, inclusion_filter_fn, exclusion_filter, max_results, done_cb, rating_fn)
   end
   NIS._add_result = function(self, item)
      local check = self._stonehearth_expanded_extra_check
      if check and item ~= self._entity and not check(item) then
         return false   -- what the per-errand filter rejected before
      end
      return orig_add(self, item)
   end

   RD._generate_next_errand = function(self)
      if not next(self._storages_by_filter) then
         return  -- We have nowhere to restock things to.
      end
      if self._active_nearby_item_search then
         return  -- We'll recurse later once we're done.
      end
      -- Check size.
      local num_errands = 0
      local max_errands = self:_get_max_errands()
      for _ in pairs(self._errands) do
         num_errands = num_errands + 1
         if num_errands >= max_errands then
            return
         end
      end

      -- Select a valid item.
      local target_item, best_storage, filter_fn = self:_get_next_restockable_item()
      if not target_item then
         -- After a delay, requeue failed items.
         if next(self._failed_items) then
            self:_request_process_failed_items()
         end
         return
      end

      -- Find nearby items that we can opportunistically include.
      local search_src_entity
      if get_world_location(target_item) then
         search_src_entity = target_item
      else
         search_src_entity = self._inventory:container_for(target_item)
      end

      local best_storage_component = best_storage:get('stonehearth:storage')
      local storage_priority = best_storage_component:get_input_bin_priority()
      -- [stonehearth_expanded] the per-errand priority check, applied to each search result (never a cache key)
      local is_higher_priority = function(item)
         return self:_is_higher_priority_for_item(item, search_src_entity, storage_priority)
      end
      ran()

      local prioritize_high_quality = best_storage_component:get_prioritize_restocking_high_quality()
      local rating_fn = function(item)
         local item_quality = get_item_quality(item)
         if prioritize_high_quality then
            return item_quality - 1
         elseif item_quality == stonehearth.constants.item_quality.NORMAL then
            return 1
         else
            return 0
         end
      end

      local errand_id = self._current_errand_id
      local target_item_id = target_item:get_id()
      self._covered_items[target_item_id] = errand_id  -- Need to do this before the search so we don't choose this as an extra item.
      local storage_space_lease = best_storage:get_component('stonehearth:storage'):reserve_space(nil, 'restock errand')  -- Get an initial lease for one item.
      -- [stonehearth_expanded] the storage's filter_fn (memoized) instead of a per-errand closure, + is_higher_priority as the extra check
      local search_done = false                                    -- [stonehearth_expanded] PATCH 14 / diagnostic
      local search = NearbyItemSearch(self._player_id, search_src_entity, filter_fn, self._is_restockable_predicate, self._covered_items, MAX_EXTRA_ITEMS, function(extra_items)
            search_done = true                                     -- [stonehearth_expanded]
            local item_location = get_world_location(search_src_entity)
            if item_location and get_world_location(best_storage) then  -- The target item may have gotten moved/destroyed while we were searching.
               -- Replace the initial lease with one that also includes the extra items, if possible.
               storage_space_lease:destroy()
               local best_storage_component = best_storage:get_component('stonehearth:storage')
               if best_storage_component then  -- storage might be destroyed while searching for nearby items
                  -- trim down the extra items to only those that are still valid and not already covered by another errand
                  local listed = #extra_items                       -- [stonehearth_expanded] PATCH 193: the list's length before the trim
                  for i, extra_item in ipairs(extra_items) do
                     if extra_item and extra_item:is_valid() then
                        if self._covered_items[extra_item:get_id()] then
                           extra_items[i] = nil
                        end
                     else
                        extra_items[i] = nil
                     end
                  end
                  if RESTOCK_SYNC.compact then                      -- [stonehearth_expanded] PATCH 193: close the holes the trim left
                     RESTOCK_SYNC.compact_fn(extra_items, listed)   -- [stonehearth_expanded]
                  end                                               -- [stonehearth_expanded]

                  storage_space_lease = best_storage_component:reserve_space(nil, 'restock errand', 1 + radiant.size(extra_items))
                  if storage_space_lease then
                     -- Create the errand.
                     self._errands[errand_id] = {
                        id = errand_id,
                        filter_fn = filter_fn,
                        filter_key = self._storage_filters[best_storage:get_id()],
                        main_item = target_item,
                        item_location = item_location,
                        extra_items = extra_items,
                        storage = best_storage,
                        storage_space_lease = storage_space_lease,
                     }

                     for _, extra_item in ipairs(extra_items) do
                        self._covered_items[extra_item:get_id()] = errand_id
                     end

                     self._errands[errand_id].score = self:_rate_errand(self._errands[errand_id])
                     self._current_errand_id = (self._current_errand_id + 1) % 999999  -- avoid the (unlikely) float mantissa limit.

                     radiant.events.trigger_async(self, 'stonehearth:restock:errand_available', errand_id)
                  end
               end
            else
               storage_space_lease:destroy()
               log:debug('Item/storage %s or destination storage %s not in world, marking %s as failed', search_src_entity, best_storage, target_item)
               self._failed_items[target_item_id] = target_item
            end

            -- [stonehearth_expanded] PATCH 15 / diagnostic: no errand was made, but the target is still marked as covered by it
            if not self._errands[errand_id] and self._covered_items[target_item_id] == errand_id then
               restock_lost_seen()
               if RESTOCK_SYNC.uncover then
                  self._covered_items[target_item_id] = nil
               end
            end

            self._active_nearby_item_search = nil
            self:_mark_ready_to_generate_new_errands()
         end, rating_fn, is_higher_priority)
      -- [stonehearth_expanded] ACE: self._active_nearby_item_search = NearbyItemSearch(...). When the search finished inside its
      -- constructor (its done callback already cleared the field), that assignment stores a finished search for good.
      if search_done then
         restock_sync_seen()
         if not RESTOCK_SYNC.fix then
            self._active_nearby_item_search = search                -- as ACE
         end
      else
         self._active_nearby_item_search = search
      end
   end
   RESTOCK_SYNC.nis_init = NIS.__init           -- this patch's __init wrapper (PATCH 37 checks it is still in force)
   RESTOCK_SYNC.patched = true
end

-- ---------------------------------------------------------------------------------------------------------------------
-- PATCH 6 (on by default since 2026-11-19; switch 0 = off) ---------------------------------------------------------------
-- AceBuilding:get_remaining_resource_cost(entity) (ace_building.lua:123-149) subtracts, for every material still needed,
-- every hearthling's registered drop-off of that material except the caller's own. ACE's collect_building_material
-- action calls it from check_fn (collect_building_material.lua:32) for every thinking hauler x material x building on
-- every 'costs_changed' event, so the same sums are redone hundreds of times between two changes (night_final_200:
-- ~7.9 s of 265 s Lua update time on the inner loop, lines 130-143). Now the "everyone subtracted" amount per material
-- is computed once per building and reused until something changes:
--   * the cache is keyed on the identity of the building's resource_cost and registered-materials tables (stock code
--     only ever assigns new resource_cost tables; ACE's activate assigns a new registered table);
--   * the only in-place writers (ACE register_material_to_be_banked, unregister_material_to_be_banked,
--     try_bank_resource, _calculate_remaining_resource_cost; all of ACE checked by grep) drop the cache before and
--     after they run;
--   * a caller with its own registration for a material gets ACE's loop for that material (skipping its own entry), so
--     every amount is computed by exactly the same subtractions in the same order: bit-identical results, same keys
--     in the same insertion order, a new table per call, and ACE's own table back when nothing is needed (as ACE).
-- Switch: user_settings mods.stonehearth.stonehearth_expanded_building_cost_cache = 1 (on, the default since 2026-11-19), 0 or false
-- (off) or 2 (verify: runs ACE's function and the cached one on every call, compares, returns ACE's result, logs
-- mismatches). On by default after the 200-save runs (docs\ace_building_cost.md): 0 mismatches in 3.8 M verified calls,
-- about half of ACE's cost per call (the same calls in bcc2_verify_200: ACE 6.8 s, cached 3.3 s), 0 script errors.
local ACE_BUILDING_FILE = 'stonehearth_ace/monkey_patches/ace_building.lua'

local function fix_building_cost_cache()
   local ok, mode = true, switch('stonehearth_expanded_building_cost_cache', 1, nil, upto(0, 2))
   if not ok then
      mode = 1
   end
   if mode == false or tonumber(mode) == 0 then
      return 'switched off (mods.stonehearth.stonehearth_expanded_building_cost_cache = 0; 1 on, 2 verify)'
   end
   mode = tonumber(mode) == 2 and 2 or 1
   local B = radiant.mods.require('stonehearth.components.building2.building')
   if type(B) ~= 'table' then
      return 'Building not found'
   end
   -- AOC loaded first (aoc-best-of-3; runner 7 item 32 saw "NOT applied" in that order): AOC's V-908
   -- (aoc/patches/v908_bankreturn.lua, on by default; its read-only census v908_census.lua, off by default) wraps
   -- try_bank_resource and AOC's V-679 (v679_release_signal.lua) wraps unregister_material_to_be_banked, both over ACE's
   -- function. Each calls the function under it exactly once and writes neither the cost table nor the registrations
   -- (V-908 records deliveries in its own saved field, V-679 sends costs_changed asynchronously, after the call), so
   -- our writer wrappers go over them as they go over ACE's: the cache is dropped before and after, and every write still
   -- happens inside. V-203 / V-1474 / V-1051 do not replace any of these five functions; they keep running (the getter:
   -- below). The functions under our writers are kept in stonehearth_expanded_ace._building_cost_under (PATCH 36 / 194 /
   -- 195 read them, so they still see AOC's twin of their bug there).
   local aoc = rawget(_G, 'aoc') ~= nil
   local over_aoc = {}
   local function ace_or_aoc(name, first, last, aoc_files)
      local fn = B[name]
      if same_span(fn, ACE_BUILDING_FILE, first, last) then
         return true
      end
      for _, file in ipairs(aoc and aoc_files or {}) do
         if aoc_holds(fn, file) then
            over_aoc[#over_aoc + 1] = name .. ' (aoc/patches/' .. file .. ')'
            return true
         end
      end
      return false
   end
   if not ace_or_aoc('get_remaining_resource_cost', 123, 149)
         or not ace_or_aoc('register_material_to_be_banked', 151, 169)
         or not ace_or_aoc('unregister_material_to_be_banked', 171, 178, { 'v679_release_signal.lua' })
         or not ace_or_aoc('try_bank_resource', 180, 224, { 'v908_bankreturn.lua', 'v908_census.lua' })
         or not ace_or_aoc('_calculate_remaining_resource_cost', 300, 313) then
      return 'Building cost functions are not the ACE 0.9.6.21b ones (ace_building.lua:123-149, 151-224, 300-313'
            .. (aoc and '; AOC\'s V-908 / V-679 pass-throughs accepted)' or ')')
   end
   local ace_get = B.get_remaining_resource_cost
   local verify = mode == 2
   local running = false
   local calls, builds, own, mismatches = 0, 0, 0, 0
   local next_report = 100000

   -- v2 (2026-11-19, after bcc_on_200: v1 saved only ~1.1 s of ACE's 8.9 s because the cost is the call count, not the
   -- registration loop): per cache version the finished answer for every caller WITHOUT a registration of its own is
   -- kept as a flat list (material, amount) in ACE's pairs() order with ACE's amount > 0 filter, plus the set of entity
   -- ids that have a registration in one of the needed materials. Such a caller gets a fresh table filled from the list
   -- (same keys, same insertion order, same values); a caller with a registration of its own takes ACE's loop for the
   -- materials it registered. The per-call cost check of v1 is gone: only ACE (the four wrapped writers) and stock
   -- (new tables, caught by the identity check) write these tables - every installed mod checked (55 workshop smods, the
   -- dev copy's mods) - and verify mode compared 1.9 M calls with 0 mismatches.
   local function build(remaining, reg)
      local all, list, has_own = {}, {}, {}
      local n = 0
      for material, cost in pairs(remaining) do
         local amount = cost
         local registered = reg and reg[material]
         if registered then
            for id, reg_amt in pairs(registered) do                -- as ACE with no caller excluded
               amount = amount - reg_amt
               has_own[id] = true
            end
         end
         all[material] = amount
         if amount > 0 then
            list[n + 1] = material
            list[n + 2] = amount
            n = n + 2
         end
      end
      builds = builds + 1
      return { rc = remaining, reg = reg, all = all, list = list, n = n, has_own = has_own }
   end

   local function cached_get(self, entity)
      calls = calls + 1
      if calls >= next_report then
         next_report = next_report + 100000
         log(string.format('building_cost_cache: %d calls, %d cache builds, %d own-registration recounts%s', calls,
               builds, own, verify and string.format(', %d mismatches', mismatches) or ''))
      end
      if not running then
         running = true
         log('building_cost_cache: patched code is running')
      end
      local remaining = self._sv.resource_cost
      if not next(remaining) then
         return remaining
      end
      local entity_id = entity and entity:get_id()
      local reg = self._registered_materials_to_be_banked
      local c = rawget(self, '_stonehearth_expanded_cost_cache')
      if c == nil or c.rc ~= remaining or c.reg ~= reg then
         c = build(remaining, reg)
         self._stonehearth_expanded_cost_cache = c
      end
      local resources = {}
      if entity_id == nil or not c.has_own[entity_id] then
         local list = c.list
         for i = 1, c.n, 2 do
            resources[list[i]] = list[i + 1]
         end
         return resources
      end
      local all = c.all
      for material, cost in pairs(remaining) do
         local amount
         local registered = reg and reg[material]
         if registered and registered[entity_id] ~= nil then
            own = own + 1
            amount = cost                                           -- ACE's loop, skipping the caller's own entry
            for id, reg_amt in pairs(registered) do
               if id ~= entity_id then
                  amount = amount - reg_amt
               end
            end
         else
            amount = all[material]
         end
         if amount > 0 then
            resources[material] = amount
         end
      end
      return resources
   end

   local function same_result(a, b)
      if a == b then
         return true
      end
      if type(a) ~= 'table' or type(b) ~= 'table' then
         return false
      end
      for k, v in pairs(a) do
         if b[k] ~= v then
            return false
         end
      end
      for k in pairs(b) do
         if a[k] == nil then
            return false
         end
      end
      return true
   end

   local function describe(t)
      if type(t) ~= 'table' then
         return tostring(t)
      end
      local parts = {}
      for k, v in pairs(t) do
         parts[#parts + 1] = tostring(k) .. '=' .. tostring(v)
      end
      return '{' .. table.concat(parts, ', ') .. '}'
   end

   local function set_getter()
      ace_get = B.get_remaining_resource_cost
      if not verify then
         B.get_remaining_resource_cost = cached_get               -- no wrapper frame on the hot path
         return
      end
      B.get_remaining_resource_cost = function(self, entity)
         local want = ace_get(self, entity)
         local got = cached_get(self, entity)
         local want_empty = want == self._sv.resource_cost
         if not same_result(want, got) or want_empty ~= (got == self._sv.resource_cost) then
            mismatches = mismatches + 1
            if mismatches <= 20 then
               log(string.format('building_cost_cache: MISMATCH %d (building %s, entity %s): ACE %s, cached %s', mismatches,
                     tostring(self._entity), tostring(entity), describe(want), describe(got)))
            end
         end
         return want
      end
   end
   -- With AOC (aoc-best-of-2, runner 7's in-game finding 2026-12-05): AOC's V-203 (aoc/patches/v203_material.lua) pins
   -- this getter at ACE's 123-149 when it installs (ACE's event, in either order with ours) and skips as a whole when it
   -- is not ACE's; V-1474 and V-1051 (builders re-rate the material to fetch: the bug of PATCH 161, which stands down
   -- for it with AOC installed) install only with it. V-203 reads the getter but never replaces it. So with AOC the getter goes in at the
   -- first game loop, after AOC's install, if ACE's getter is still in the slot; the writers below go in now (until then
   -- they only clear a cache that is never built), so the later patches that accept them (194 / 195) see them as before.
   -- Exact: until the first game loop ACE's own getter answers (the same results). Afterwards V-203's collect check keeps
   -- its own one-material count (V-1051 lives in that function), and V-1474 finds a getter that is not ACE's and runs
   -- ACE's drop-off bodies, which call ours.
   if rawget(_G, 'aoc') ~= nil and type(radiant.on_game_loop_once) == 'function' then
      radiant.on_game_loop_once('stonehearth_expanded_ace building_cost_cache (after AOC)', function()
            if same_span(B.get_remaining_resource_cost, ACE_BUILDING_FILE, 123, 149) then
               set_getter()
               log('building_cost_cache: with AOC: the cached getter went in at the first game loop, after AOC\'s install (AOC\'s V-203 / V-1474 / V-1051 pin ACE\'s getter there)')
            else
               log('building_cost_cache: with AOC: NOT applied at the first game loop (Building:get_remaining_resource_cost is no longer ACE\'s (' ..
                     ACE_BUILDING_FILE .. ':123-149); the writer wrappers only clear a cache that is never built)')
            end
         end)
   else
      set_getter()
   end

   -- in-place writers drop the cache before and after they run (all return values passed through)
   local function after(self, ...)
      self._stonehearth_expanded_cost_cache = nil
      return ...
   end
   local writers = {}                                                 -- these wrappers (PATCH 194 / 195 accept them in the slot)
   local under = {}                                                   -- the function each one wraps (ACE's, or AOC's pass-through)
   stonehearth_expanded_ace._building_cost_writers = writers
   stonehearth_expanded_ace._building_cost_under = under
   for _, name in ipairs({ 'register_material_to_be_banked', 'unregister_material_to_be_banked', 'try_bank_resource',
                           '_calculate_remaining_resource_cost' }) do
      local orig = B[name]
      B[name] = function(self, ...)
         self._stonehearth_expanded_cost_cache = nil
         return after(self, orig(self, ...))
      end
      writers[name] = B[name]
      under[name] = orig
   end
   if #over_aoc > 0 then
      log('building_cost_cache: on (AOC loaded first: the cache\'s writer wrappers go over AOC\'s pass-throughs of other bugs: '
            .. table.concat(over_aoc, ', ') .. ')')
   end
   if verify then
      log('building_cost_cache: verify mode on (ACE result returned, cached result compared on every call)')
   end
end

-- PATCH 7 (GAMEPLAY change, opt-in) ------------------------------------------------------------------------------------
-- Moved from stonehearth_expanded_buildfix on 2026-11-19 (it changes ACE's fabricate action, so it belongs here). Written from the
-- stock / ACE files and the probe's measurements only (docs\builders_idle.md). ACE fabricate_chunk_action.lua: a
-- builder's decision is find chunk -> select material -> wait until that material is banked -> path to the chunk ->
-- work permit (stock chunk_permits.lua can_acquire_permit). On the 200 save 5 of 6 attempts were refused at the permit
-- step, each after an item search AND an A* path search, because the chunk already had its builder cap. With this on,
-- PATCH 4's found callback first asks the chunk the stock permit question with the SHORTEST path this builder could
-- possibly have (straight-line distance from where it stands to the chunk's adjacent region, minus a 2-block margin; a
-- path's length is the sum of its straight steps, so it is never shorter). The answer only gets harder with a longer
-- path, so "no" means stock would refuse it at the permit step too, given the same permits: the chunk is passed on
-- (the finder goes on to the next one; the chunk is offered again when a spot frees). Behaviour change: decided at
-- find time instead of after the material wait and the path search. Play test 2 (2026-11-18): refusals -74 % but no
-- fewer idle builders (the wait moved), so it stays opt-in. Needs PATCH 4 (fabricate_chunk_once).
-- Switch: user_settings mods.stonehearth.stonehearth_expanded_skip_full_chunks = 1 (default 0 = off).
local SKIP_MARGIN = 2

local function gap(p, lo, hi)
   if p < lo then return lo - p elseif p > hi then return p - hi end
   return 0
end

-- true = let the stock chain go on with this chunk; false = stock would refuse the permit for any path it can find
local function chunk_has_room(chunk, worker, location, stats)
   local cc = chunk:get_component('stonehearth:build2:chunk')
   if not cc or not location then
      return true
   end
   if cc:can_acquire_work_permit(worker, math.huge) then          -- below the cap, or its own permit: no path needed
      return true
   end
   stats.full = stats.full + 1
   local dst = chunk:get_component('destination')
   local adj = dst and dst:get_adjacent()
   local region = adj and adj:get()
   if not region or region:empty() then
      return true
   end
   local b = radiant.entities.local_to_world(region, chunk):get_bounds()   -- max is exclusive
   local dx = gap(location.x, b.min.x, b.max.x - 1)
   local dy = gap(location.y, b.min.y, b.max.y - 1)
   local dz = gap(location.z, b.min.z, b.max.z - 1)
   local shortest = math.sqrt(dx * dx + dy * dy + dz * dz) - SKIP_MARGIN
   if shortest <= 0 then
      return true
   end
   return cc:can_acquire_work_permit(worker, shortest)
end
stonehearth_expanded_ace._chunk_has_room = chunk_has_room                    -- (offline test)

local function fix_skip_full_chunks()
   local ok, mode = true, switch('stonehearth_expanded_skip_full_chunks', 0)
   if not ok or tonumber(mode) ~= 1 then
      return 'off (opt-in: mods.stonehearth.stonehearth_expanded_skip_full_chunks = 1)'
   end
   if #FAB_CLASSES == 0 then
      return 'needs fabricate_chunk_once (PATCH 4), which is not applied'
   end
   local stats = { offered = 0, full = 0, skipped = 0, errors = 0 }
   stonehearth_expanded_ace._skip_full_stats = stats
   local ran = false

   -- true = pass on this chunk (stock would refuse the permit for any path this builder can find); false = go on as
   -- stock. Never throws (PATCH 4 calls it unprotected): an error is counted and means "go on as stock".
   local function skip_chunk(action, chunk, entity)
      stats.offered = stats.offered + 1
      local pok, room = pcall(chunk_has_room, chunk, entity, action._location, stats)
      if not pok then
         stats.errors = stats.errors + 1
         return false
      end
      if room then
         return false
      end
      stats.skipped = stats.skipped + 1
      if not ran then
         ran = true
         log('skip_full_chunks: patched code is running')
      end
      if stats.skipped % 2000 == 0 then
         log(string.format('skip_full_chunks: %d chunks offered, %d full, %d skipped, %d errors',
               stats.offered, stats.full, stats.skipped, stats.errors))
      end
      return true
   end
   stonehearth_expanded_ace._skip_chunk = skip_chunk                         -- (offline test)
   for _, cls in ipairs(FAB_CLASSES) do
      cls._stonehearth_expanded_skip_chunk = skip_chunk
   end
end

-- PATCH 8 (GAMEPLAY change above 1x, opt-in; PARKED 2026-11-19: both versions built less at 4x, keep it off) -------------
-- v2 (retry only), probe4x_retry_200 (run 20261119_121613) vs probe4x_floor_200: builds started 4,018 -> 2,646, paths
-- solved 10.1k -> 6.9k, item finder 3.2 -> 7.2 ms/tick, A* 10.0 -> 8.5 ms/tick. Faster retries mean more finder searches,
-- and at 4x they take job time from the A* path searches builders need (jobs +2 ms per tick, finder +4, A* -1.5; v1 showed
-- the same finder cost).
-- Details: docs\builders_idle.md.
-- ACE's builder decision waits in REAL time: after the chunk finder runs out of chunks it waits 2.5 s before searching
-- again, and a found chunk whose think chain (material wait, path) is not done in 5 s is dropped (fabricate_chunk_action
-- .lua:11-12, kept in PATCH 4). At 4x every such wait costs a builder 4x the game time (the 4x builder probe pair: builds
-- per game hour 3.5-6x below 1x). With mods.stonehearth.stonehearth_expanded_speed_scaled_waits = 1 the 2.5 s retry is divided by the
-- current game speed when it is above 1x, so it lasts the same game time as at 1x (4x: 625 ms). At 1x, when paused, or
-- with the switch off nothing changes.
-- v1 (2026-11-19) also scaled the 5 s failsafe and stonehearth_expanded_buildfix's 0.75 s permit hold. probe4x_waits_200 (run
-- 20261119_101447 vs probe4x_floor_200 055339): builds started -14 %, chunk searches 25.2k -> 50.8k, AI rejects
-- 17.3k -> 44.8k, paths stopped before done 7.1k -> 29.2k; path times max 5.0 s -> 1.0 s. The failsafe bounds the think
-- chain (material wait + A* path), which runs on a real-time job budget per tick and is no faster at 4x: 17 % of the
-- paths needed 1-5 s and were all cut at 1.25 s. The permit hold covers the builder's re-think after each piece (find +
-- path, also real time). So both stay in real time; only the retry - a pure wait for the world to change - scales.
local function fix_speed_scaled_waits()
   local ok, mode = true, switch('stonehearth_expanded_speed_scaled_waits', 0)
   if not ok or tonumber(mode) ~= 1 then
      return 'off (opt-in: mods.stonehearth.stonehearth_expanded_speed_scaled_waits = 1)'
   end
   if #FAB_CLASSES == 0 then
      return 'needs fabricate_chunk_once (PATCH 4), which is not applied'
   end
   SCALE_WAITS = true
end

-- PATCH 52 (GAMEPLAY: the failsafe's timing; on by default, off: mods.stonehearth.stonehearth_expanded_fabricate_failsafe_wait = 0, or the number of
-- extra 5 s waits, 2-11) ---------------------------------------------------------------------------------------------
-- ACE drops a found chunk when the builder's think chain is not done 5 s later (fabricate_chunk_action.lua:64-72): its
-- comment says this is for chains that stall ("probably inside pickup_item, because its looking for a resource that no
-- longer exists anywhere"). On a busy save the A* job budget is shared, and a path search to the piece or its material
-- can need longer than 5 s while it is still making progress; the failsafe then throws that search away and the builder
-- starts over. astar_waste_probe (docs\wasted_searches.md, run 20261121_053536): on the 200 save these failsafe cuts are
-- 33 % of all cancelled A* work at 1x (15.4 s per 15 min, 5.4 % of all A* work) and 20 % at 4x; on the 100 save 1 %.
-- With the switch on, a failsafe that fires while a path search the builder started after finding the chunk is still
-- running waits 5 s more, up to N times (= 1: N = 3, so at most 20 s). What changes, exactly:
--   - a chain stuck without a running search of its own (ACE's case: waiting for a material that no longer exists, or a
--     chain whose search already ended) is dropped at 5 s, as now;
--   - a chain whose new search is still running when the failsafe fires keeps its chunk for another 5 s, at most N times;
--     if that search never finishes (an unreachable piece whose search runs on), the builder is released after
--     5 x (N + 1) s instead of 5 s (20 s with = 1), then exactly as now (clear_think_output, reject);
--   - nothing else: the chunk finder, the retry, permits and the path searches themselves are untouched. The check reads
--     the stock pathfinder component's search table; any search of this builder started since the chunk was found
--     counts (one from another of its think branches too, which the bound limits).
local function fix_fabricate_failsafe_wait()
   local ok, mode = true, switch('stonehearth_expanded_fabricate_failsafe_wait', 1, nil, at_least(0))   -- (more than 11 is capped at 11 below)
   local n = ok and tonumber(mode) or 0
   if not n or n < 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_fabricate_failsafe_wait = 0; default 1, or the number of extra 5 s waits 2-11)'
   end
   if #FAB_CLASSES == 0 then
      return 'needs fabricate_chunk_once (PATCH 4), which is not applied'
   end
   -- the fields the check reads: PathFinderComponent._astar_pathfinders (made in __init, pathfinder_component.lua:80-86),
   -- AStarSearch._destinations (add_destination :39-61) and ._pathfinder (cleared by _stop_pathfinder :160-169). Stock
   -- files; a diagnostic wrapper of find_path_to_entity (dev probes) does not change them.
   local okp, PFC = pcall(radiant.mods.require, 'stonehearth.components.pathfinder.pathfinder_component')
   local oka, AS = pcall(radiant.mods.require, 'stonehearth.components.pathfinder.astar_search')
   if not okp or type(PFC) ~= 'table' or not same_span(PFC.__init, 'pathfinder_component.lua', 80, 86) then
      return 'PathFinderComponent is not the stock one (pathfinder_component.lua:80-86)'
   end
   if not oka or type(AS) ~= 'table' or not same_span(AS.add_destination, 'astar_search.lua', 39, 61)
         or not same_span(AS._stop_pathfinder, 'astar_search.lua', 160, 169) then
      return 'AStarSearch is not the stock one (astar_search.lua:39-61, 160-169)'
   end
   FAILSAFE_WAIT.extra = n == 1 and 3 or math.min(math.floor(n), 11)
   FAILSAFE_WAIT.note = every_minute('fabricate_failsafe_wait', function()
      return string.format('%d extra waits so far, %d chunks dropped after waiting', FAILSAFE_WAIT.waits, FAILSAFE_WAIT.released)
   end)
   log(string.format('fabricate_failsafe_wait: on (a running path search gets up to %d more 5 s waits)', FAILSAFE_WAIT.extra))
end

-- PATCH 9 (error path only) ---------------------------------------------------------------------------------------------
-- AOC list V-111 / our catalogue H1: loading a save from inside a running game tears the old world down, and ACE's storage
-- (ace_storage_component.lua:713 _consider_marking_changed, from remove_item while storages and the inventory are
-- destroyed) asks stonehearth.presence:is_multiplayer() after the presence entity's component is gone. ACE's
-- is_multiplayer (ace_presence_service.lua:3-6) indexes the nil component: a script error plus its native echo
-- ("c++ exception: lua runtime error") on every in-game load (ingameload2_200, run 20261119_115357, both loads).
-- Now, only where ACE's function would raise (no presence entity, an invalid one, or no presence component), it answers
-- the last value it answered in this session, or false (a new presence component starts with is_multiplayer = false,
-- stock presence_component.lua:8 - what a single-player game answers). With the component there it returns exactly ACE's
-- value. Written from the stock / ACE files only (AOC rule).
local ACE_PRESENCE_FILE = 'stonehearth_ace/monkey_patches/ace_presence_service.lua'
local function fix_presence_teardown()
   local PS = radiant.mods.require('stonehearth.services.server.presence.presence_service')
   if type(PS) ~= 'table' then
      return 'PresenceService not found'
   end
   if not same_span(PS.is_multiplayer, ACE_PRESENCE_FILE, 3, 6) then
      return 'is_multiplayer is not the ACE 0.9.6.21b one (ace_presence_service.lua:3-6)'
   end
   local guarded = 0
   PS.is_multiplayer = function(self)
      local sv = self._sv
      local e = sv and sv._presence_entity
      local presence = e ~= nil and e:is_valid() and e:get_component('stonehearth:presence') or nil
      if presence == nil then                                    -- ACE raises here
         guarded = guarded + 1
         if guarded == 1 or guarded % 1000 == 0 then
            log(string.format('presence_teardown: is_multiplayer asked without a presence component (%d times; answered %s)',
                  guarded, tostring(rawget(self, '_stonehearth_expanded_last_mp') or false)))
         end
         return rawget(self, '_stonehearth_expanded_last_mp') or false
      end
      local mp = presence._sv.is_multiplayer
      self._stonehearth_expanded_last_mp = mp
      return mp
   end
end

-- PATCH 10 (GAMEPLAY change above 1x, on by default since 2026-11-22, off: mods.stonehearth.stonehearth_expanded_food_choice_memory = 0) --
-- docs\hunger_combat.md 9-11: at 4x a hungry hearthling's eat plan is restarted about every 11 real seconds, and its food
-- search (find_best_reachable_entity_by_type with the eat descriptions; ACE ace_find_best_reachable_entity_by_type.lua)
-- needs 1.8-5.5 real seconds, so half the searches die unfinished and eating falls behind (hcpath4x: removing the path
-- restarts did not help, the food search is the limit). 73 % of the finished storage searches picked the same food as
-- the one before. With mods.stonehearth.stonehearth_expanded_food_choice_memory = 1, above 1x, a restarted eat search first offers the
-- food (or food storage) it chose last time, if that is at most 60 real s old, still in the world, passes the same
-- filter, is not reserved by this hearthling's plan and can be leased, at the rating the search gives it now (until
-- 2026-11-22: the rating stored with it, often the previous meal time's; docs\food_choice.md). The search still runs as before: if it finishes
-- before the meal starts it has the last word (a different best -> it switches; nothing found -> the offer is withdrawn),
-- the same choice -> nothing changes. At 1x, paused or with the switch off: ACE's code path (the memo is never offered).
-- Written from the ACE / stock files only; start_thinking is ACE's (lines 14-102) with the offer and the "same item"
-- checks added.
local FB_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_find_best_reachable_entity_by_type.lua'
local MEMO_DESCRIPTIONS = { ['food container filter'] = true, ['find path to food container'] = true }
local MEMO_TTL_S = 60

-- With AOC (docs\aoc_best_of.md, 2026-12-05 look): pins only, first loaded wins. AOC's V-599 is a copy of the same ACE
-- start_thinking tied to its _set_result / stop_thinking copies (V-1050, V-1305 inside); no exact take in either order.
local function fix_food_choice_memory()
   local okc, mode = true, switch('stonehearth_expanded_food_choice_memory', 1)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_food_choice_memory = 0; default 1)'
   end
   local FB
   for _, uri in ipairs({ 'stonehearth:actions:find_best_reachable_entity_by_type', 'stonehearth/ai/actions/find_best_reachable_entity_by_type.lua' }) do
      local ok, obj = pcall(radiant.mods.load_script, uri)
      if ok and type(obj) == 'table' then
         FB = type(obj._base_action) == 'table' and obj._base_action or obj
         break
      end
   end
   if type(FB) ~= 'table' then
      return 'FindBestReachableEntityByType not found'
   end
   if not same_span(FB.start_thinking, FB_ACE_FILE, 14, 102) or not same_span(FB.start, FB_ACE_FILE, 104, 142)
         or not same_span(FB._set_result, FB_ACE_FILE, 144, 167) then
      return 'FindBestReachableEntityByType is not the ACE 0.9.6.21b one (' .. FB_ACE_FILE .. ':14-102, 104-142, 144-167)'
   end

   local fb_log = radiant.log.create_logger('find_best_reachable_entity_by_type')
   local memo = {}                                   -- hearthling id -> description -> { item, rating, filter, t }
   local function same_offer(self, item)             -- the item is the offer and already the result
      return self._stonehearth_expanded_memo ~= nil and item == self._stonehearth_expanded_memo and self._result == item
   end
   local n = { offered = 0, started = 0, confirmed = 0, switched = 0, withdrawn = 0, rerated = 0 }
   local ran = false
   local NIL = stonehearth.ai and stonehearth.ai.NIL
   local function speed()
      local gs = stonehearth and stonehearth.game_speed
      local oks, s = pcall(function() return gs and gs:get_game_speed() end)
      return (oks and type(s) == 'number') and s or 1
   end
   local function report()
      local total = n.offered
      if total == 1 or total % 1000 == 0 then
         log(string.format('food_choice_memory: %d offers (meal started with it %d; search confirmed %d, switched %d, withdrawn %d; rated anew, rating changed %d)',
               total, n.started, n.confirmed, n.switched, n.withdrawn, n.rerated))
      end
   end
   local function remembered(ai, entity, args)
      if not MEMO_DESCRIPTIONS[args.description] or speed() <= 1 then
         return nil
      end
      local m = memo[entity:get_id()]
      local e = m and m[args.description]
      if not e or e.filter ~= args.filter_fn or radiant.get_realtime() - e.t > MEMO_TTL_S then
         return nil
      end
      local item = e.item
      if not radiant.entities.exists_in_world(item) or not args.filter_fn(item) then
         return nil
      end
      local cur = ai.CURRENT
      if cur and cur.self_reserved and cur.self_reserved[item:get_id()] then
         return nil
      end
      if not args.ignore_leases then
         local owner = args.owner_player_id
         if owner == NIL then
            owner = nil
         end
         if not stonehearth.ai:can_acquire_ai_lease(item, entity, owner) then
            return nil
         end
      end
      -- offered at the rating the search itself gives it NOW (ACE's consider line 62), not the one stored with the memo
      -- (docs\food_choice.md): ACE makes a new food rater when the meal time or the weather changes and restarts the eat
      -- plan right then, so the stored rating was often the previous meal time's (breakfast fruit offered at lunch with
      -- its breakfast rating, which PATCH 44 then also made the bar the search had to beat)
      local rating = args.rating_fn and math.min(1.0, args.rating_fn(item, entity)) or 1
      return e, rating
   end

   local ace_set_result = FB._set_result
   FB._set_result = function(self, item, rating, args, entity)
      ace_set_result(self, item, rating, args, entity)
      -- a search result is remembered (and its 60 s start then), not this patch's own offer of the remembered item:
      -- otherwise every offer renewed the limit and the same food could be offered for good without a search finding it
      if item ~= nil and not rawget(self, '_stonehearth_expanded_offering') and self._ready and self._result == item and MEMO_DESCRIPTIONS[args.description]
            and entity and entity:is_valid() then
         local id = entity:get_id()
         local m = memo[id]
         if not m then
            m = {}
            memo[id] = m
         end
         m[args.description] = { item = item, rating = rating, filter = args.filter_fn, t = radiant.get_realtime() }
      end
   end

   local ace_start = FB.start
   FB.start = function(self, ai, entity, args)
      local memo_item = rawget(self, '_stonehearth_expanded_memo')
      if memo_item ~= nil and self._result == memo_item then
         n.started = n.started + 1
      end
      return ace_start(self, ai, entity, args)
   end

   FB.start_thinking = function(self, ai, entity, args)                 -- ACE 14-102, [stonehearth_expanded] lines marked
      assert(args.filter_fn)

      -- Constant state
      self._ai = ai
      self._description = args.description
      self._log = fb_log

      -- Mutable state
      self._ready = false
      self._exhausted = false
      self._result = nil
      self._best_item = nil
      self._best_rating = 0
      self._location = ai.CURRENT.location
      self._items_examined = 0
      self._stonehearth_expanded_memo = nil                                            -- [stonehearth_expanded]

      local exhausted = function()
         self._log:debug('exhausted item finder for %s @ %s', self._description, self._location)
         self._exhausted = true
         if self._best_item then
            if not same_offer(self, self._best_item) then              -- [stonehearth_expanded] the offer already is the best
               if self._stonehearth_expanded_memo ~= nil and self._result == self._stonehearth_expanded_memo then
                  n.switched = n.switched + 1
               end
               self:_set_result(self._best_item, self._best_rating, args, entity)
            else
               n.confirmed = n.confirmed + 1                             -- [stonehearth_expanded] the search found the offer again
            end
         else
            if self._stonehearth_expanded_memo ~= nil and self._result == self._stonehearth_expanded_memo and self._ready and not self._started then
               self._ready = false                                       -- [stonehearth_expanded] the search found nothing: withdraw
               self._result = nil
               n.withdrawn = n.withdrawn + 1
               ai:clear_think_output()
            end
            ai:set_debug_progress('exhausted with no results')
         end
      end

      local consider = function(item)
         if not ai.CURRENT then
            self._log:debug('ai.CURRENT == %s', tostring(ai.CURRENT))
            return false
         end

         if ai.CURRENT.self_reserved[item:get_id()] then
            self._log:debug('already reserved')
            return false
         end

         self._items_examined = self._items_examined + 1
         if self._items_examined > args.max_items_to_examine then
            exhausted()
            return true  -- We reached the limit of how many items we are willing to examine.
         end

         local rating = args.rating_fn and math.min(1.0, args.rating_fn(item, entity)) or 1  -- If no rating function, accept first item.
         self._log:spam('considering %s => %f for %s', item, rating, self._description)
         if self._exhausted then
            -- We exhausted previously, so we will definitely be ready after this.
            -- Perhaps we just found something better (or had exhausted with no results).
            if not self._result or rating > self._best_rating then
               self._best_rating = rating
               if not same_offer(self, item) then                       -- [stonehearth_expanded] (stock: always)
                  self:_set_result(item, rating, args, entity)
               end
               if rating == 1.0 then
                  return true  -- We found the best thing ever!
               end
            end
            return false  -- We might still find something better.
         else
            -- Record this item if it's better than the best one we've found so far.
            if not self._best_item or rating > self._best_rating then
               self._best_item = item
               self._best_rating = rating
               if rating == 1.0 then
                  if not same_offer(self, item) then                    -- [stonehearth_expanded] (stock: always)
                     if self._stonehearth_expanded_memo ~= nil and self._result == self._stonehearth_expanded_memo then
                        n.switched = n.switched + 1
                     end
                     self:_set_result(item, rating, args, entity)
                  end
                  return true  -- We found the best thing ever!
               end
            end
            return false  -- Can't determine the best item until we've exhausted everything.
         end
      end

      -- Make sure any clear_think_outputs that might happen happen asynchronously.
      self._delay_start_timer = radiant.on_game_loop_once('FindBestReachableEntityByType start_thinking', function()
            -- Too expensive: self._log:debug('creating item finder for %s @ %s', self._description, self._location)
            self._if = entity:add_component('stonehearth:item_finder'):find_reachable_entity_type(
                  self._location, args.filter_fn, consider, {
                     description = self._description,     -- for those of us in meat space
                     ignore_leases = args.ignore_leases,
                     exhausted_cb = exhausted,
                     reappraise_cb = consider,
                     owner_player_id = args.owner_player_id,
                     should_sort = false                  -- we'll be sorting ourselves
                  })
            -- [stonehearth_expanded] above 1x: offer the food chosen last time while the search runs
            if self._if and not self._ready and not self._started and entity:is_valid() then
               local ok, e, now_rating = pcall(remembered, ai, entity, args)
               if ok and e and type(now_rating) == 'number' then
                  if not ran then
                     ran = true
                     log('food_choice_memory: patched code is running')
                  end
                  self._stonehearth_expanded_memo = e.item
                  n.offered = n.offered + 1
                  if now_rating ~= e.rating then
                     n.rerated = n.rerated + 1
                  end
                  report()
                  self._stonehearth_expanded_offering = true          -- (the offer must not stamp the memo again: pre-beta review #8)
                  self:_set_result(e.item, now_rating, args, entity)
                  self._stonehearth_expanded_offering = nil
               end
            end
         end)
   end
   -- best_item_consistent (PATCH 44) accepts these three in place of ACE's functions (it wraps start_thinking and
   -- _set_result, and checks start: this patch replaces all three)
   stonehearth_expanded_ace._food_memo_fns = { start_thinking = FB.start_thinking, _set_result = FB._set_result, start = FB.start }
end

-- PATCH 11 (exact; on by default since its verify runs, 2026-11-20) -----------------------------------------------------
-- ACE's inventory watchdog (ace_inventory.lua:169-189) reboots a restock director that "has items in queue but no
-- success for 3 game hours": director:destroy() and a new RestockDirector. On the 200 save that happens to both directors
-- about every 2 real minutes (44 reboots in 40 min at 1x). destroy() (restock_director.lua:113-135) leaves the
-- per-storage 'fullness_changed' listeners in place, and their closures hold the old director, so every old director
-- stays alive for the session with its four native item queues (the whole inventory, pushed again by every new director:
-- docs\re_misc_growth.md 4a) and its item tables. It is not idle at first: errands that hearthlings already took finish
-- on it, and a finished errand makes it generate new errands. Once it has no errand, no pending errand timer, no running
-- nearby-item search and is stopped, none of its code can run again (its other listeners, finder and timers are gone and
-- the fullness listener only walks its - empty - errand table), so removing those listeners changes nothing but lets Lua
-- free it. With mods.stonehearth.stonehearth_expanded_restock_zombie_cleanup = 1 (the default) that is done (checked at each reboot
-- and every 30 s); = 0 turns it off; = 2 (verify) frees nothing, keeps watching every old director it would have freed
-- and logs a VIOLATION if one ever gets an errand, a timer, a search or restarts. Every reboot logs a census line
-- (errands taken / untaken, queue sizes). Verify runs rzverify_200 / rzon_200 (1x, 40 min): 92 reboots, 0 violations.
-- Not covered: the native spatial cache, fast-call FRC and filter entry each new director registers under its own
-- tostring(self) key stay (ai_service.lua: immortal by design); sharing one key would change what the new director's
-- item finder sees - not exact. Also not covered, and not exact to free: an old director that still has untaken
-- errands (most of them on the 200 save). When a storage fills, its fullness listener fails that errand and the old
-- director generates a new one from its queues, with a fresh 3-game-hour storage reservation the live director sees.
local RD_FILE = 'stonehearth_ace/services/server/inventory/restock_director.lua'

local function fix_restock_zombie_cleanup()
   local okc, mode = true, switch('stonehearth_expanded_restock_zombie_cleanup', 1, nil, upto(0, 2))
   if not okc then mode = 1 end
   mode = mode == false and 0 or tonumber(mode) or 1
   if mode ~= 1 and mode ~= 2 then
      return 'off (mods.stonehearth.stonehearth_expanded_restock_zombie_cleanup = 0; 1 on (default) / 2 verify)'
   end
   local RD = radiant.mods.require('stonehearth.services.server.inventory.restock_director')
   if type(RD) ~= 'table' then
      return 'RestockDirector not found'
   end
   if not same_span(RD.destroy, RD_FILE, 113, 135) or not same_span(RD._on_storage_added, RD_FILE, 438, 505)
         or not same_span(RD._on_storage_removed, RD_FILE, 507, 527) or not same_span(RD._ensure_stopped, RD_FILE, 366, 392)
         or not same_span(RD._mark_ready_to_generate_new_errands, RD_FILE, 394, 401) then
      return 'RestockDirector is not the ACE 0.9.6.21b one (restock_director.lua:113-135, 366-401, 438-527)'
   end
   local verify = mode == 2
   local zombies = setmetatable({}, { __mode = 'k' })        -- old director -> { name, t, inert_t, freed }
   local n = { reboots = 0, freed = 0, violations = 0, listeners = 0 }

   local function qsize(q)
      local ok, s = pcall(function() return q and q:get_size() or 0 end)
      return ok and s or -1
   end
   local function inert(d)
      return not d._started and next(d._errands) == nil and not d._generate_on_next_frame_timer
            and not d._active_nearby_item_search and not d._failed_item_requeue_timer
   end
   local function free_listeners(d)
      local count = 0
      for _, entry in pairs(d._storages_by_filter or {}) do
         for id, listener in pairs(entry.fullness_listeners or {}) do
            listener:destroy()
            entry.fullness_listeners[id] = nil
            count = count + 1
         end
      end
      -- Its own restock predicate (unique per director: tostring(self) key) has a fast-call FRC in ai_service that
      -- holds an entry per item ever checked; nothing can call it now (its lease listener, finder and searches are
      -- gone), so emptying it changes no result (memattr2_200: ~1 new FRC per reboot, FRC +0.59 MB/min).
      local pred = rawget(d, '_is_restockable_predicate')
      -- (not when PATCH 17 gave it the shared key: the live director uses the same predicate and FRC)
      if pred and rawget(d, '_stonehearth_expanded_shared_key') == nil and stonehearth.ai and stonehearth.ai.clear_fast_call_cache then
         local ok = pcall(stonehearth.ai.clear_fast_call_cache, stonehearth.ai, pred, 'stonehearth_expanded_ace restock_zombie_cleanup')
         if ok then n.frcs_cleared = (n.frcs_cleared or 0) + 1 end
      end
      return count
   end
   local function check_all()
      local now = radiant.get_realtime()
      for d, z in pairs(zombies) do
         if not z.inert_t then
            if inert(d) then
               z.inert_t = now
               if not verify then
                  n.listeners = n.listeners + free_listeners(d)
                  z.freed = true
                  n.freed = n.freed + 1
               end
            end
         elseif verify and not inert(d) then
            n.violations = n.violations + 1
            if n.violations <= 20 then
               log(string.format('restock_zombie_cleanup: VIOLATION %d: old %s director became active again %.0f s after it was idle',
                     n.violations, tostring(z.name), now - z.inert_t))
            end
            z.inert_t = nil                                      -- watch it again from here
         end
      end
   end
   local function census()
      local alive, idle = 0, 0
      for _, z in pairs(zombies) do
         alive = alive + 1
         if z.inert_t then idle = idle + 1 end
      end
      log(string.format('restock_zombie_cleanup: %d reboots; old directors still in memory %d (idle %d); %s %d (%d listeners); %d violations; fast-call FRCs emptied %d',
            n.reboots, alive, idle, verify and 'would free' or 'freed', verify and idle or n.freed, n.listeners, n.violations, n.frcs_cleared or 0))
   end

   local ace_destroy = RD.destroy
   RD.destroy = function(self, ...)
      local s = rawget(self, '_active_nearby_item_search')         -- before ACE's destroy clears it
      local search_state = s == nil and 'none' or (rawget(s, '_done_cb') == nil and 'finished (stuck, PATCH 14)' or 'running')
      local r = { ace_destroy(self, ...) }
      local ok, err = pcall(function()
         n.reboots = n.reboots + 1
         local taken, untaken = 0, 0
         for _, errand in pairs(self._errands or {}) do
            if errand.executor then taken = taken + 1 else untaken = untaken + 1 end
         end
         local listeners = 0
         for _, entry in pairs(self._storages_by_filter or {}) do
            for _ in pairs(entry.fullness_listeners or {}) do listeners = listeners + 1 end
         end
         zombies[self] = { name = self._director_name, t = radiant.get_realtime() }
         log(string.format('restock_zombie_cleanup: %s director destroyed: errands %d taken / %d untaken, queues %d / %d / %d / %d, fullness listeners %d, nearby search %s, player %s',
               tostring(self._director_name), taken, untaken, qsize(self._restockable_items_queue),
               qsize(self._restockable_high_quality_items_queue), qsize(self._reconsider_items_queue),
               qsize(self._reconsider_high_quality_items_queue), listeners, search_state, tostring(rawget(self, '_player_id'))))
         check_all()
         if n.reboots % 20 == 0 then census() end
      end)
      if not ok then
         log('restock_zombie_cleanup: bookkeeping error: ' .. tostring(err))
      end
      return unpack(r)
   end
   stonehearth_expanded_ace._restock_zombie_check = check_all           -- (offline test)
   stonehearth_expanded_ace._restock_zombie_census = census

   local last_census = radiant.get_realtime()
   radiant.set_realtime_interval('stonehearth_expanded_ace restock_zombie_cleanup', 30000, function()
         local ok, err = pcall(check_all)
         if not ok then log('restock_zombie_cleanup: check error: ' .. tostring(err)) end
         if radiant.get_realtime() - last_census >= 300 then
            last_census = radiant.get_realtime()
            pcall(census)
         end
      end)
   if verify then
      log('restock_zombie_cleanup: verify mode on (nothing is freed; old directors are watched for any activity)')
   end
end

-- PATCH 12 (error path only) ---------------------------------------------------------------------------------------------
-- ACE AceWorkshopComponent:available_for_work(crafter) (ace_workshop_component.lua:120-141), asked by stock
-- work_at_workshop_type.lua:57, raised "invalid reference in native get_id" when the crafter entity was already destroyed
-- while its AI still thought (hclong4x_200: consumer_component.lua:157 reserve_fuel -> user:get_id(), plus the native
-- echo). For a crafter that is no longer valid ACE either returns true (no crafting in progress and no fuel consumer: it
-- never touches the crafter) or raises (reserve_fuel, crafter:get_id(), crafter:get_component). Now: the same true in the
-- first case, false (not available) wherever ACE would raise. A valid crafter takes ACE's code unchanged.
local WORKSHOP_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_workshop_component.lua'
local function fix_workshop_gone_crafter()
   local WC = radiant.mods.require('stonehearth.components.workshop.workshop_component')
   if type(WC) ~= 'table' then
      return 'WorkshopComponent not found'
   end
   if not same_span(WC.available_for_work, WORKSHOP_ACE_FILE, 120, 141) then
      return 'available_for_work is not the ACE 0.9.6.21b one (ace_workshop_component.lua:120-141)'
   end
   local ace_available = WC.available_for_work
   local guarded = 0
   WC.available_for_work = function(self, crafter)
      if crafter ~= nil and not crafter:is_valid() then
         if not self._sv.crafting_progress and not self._consumer_component then
            return true                                          -- as ACE (line 122-123, the crafter is not used)
         end
         guarded = guarded + 1
         if guarded == 1 or guarded % 100 == 0 then
            log(string.format('workshop_gone_crafter: a destroyed crafter asked for a workshop (%d times; answered not available)', guarded))
         end
         return false                                            -- ACE raises here
      end
      return ace_available(self, crafter)
   end
end

-- PATCH 13 (error path only) ---------------------------------------------------------------------------------------------
-- ACE radiant.entities.spawn_items (ace_entities.lua:465-510) creates every uri of its table with create_entity, which
-- raises for an alias that no installed mod defines; the whole output is then lost (nothing after it spawns) and the
-- caller's event handler is aborted. Seen in 3 of our run logs: the workshop hunter mod's loot drops
-- (hunter_loot_drops_component.lua:89 -> output_items) ask for 'stonehearth:resources:bone'. Now a uri that neither
-- resolves (radiant.resources.convert_to_canonical_path) nor loads (quiet load_json) is left out, with one log line per
-- uri; the rest spawns as ACE does. A table without such a uri goes to ACE unchanged (each uri checked once).
local ENTITIES_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_entities.lua'
local function fix_spawn_missing_uri()
   local E = radiant.entities
   if type(E) ~= 'table' or not same_span(E.spawn_items, ENTITIES_ACE_FILE, 465, 510, 467, 516) then
      return 'radiant.entities.spawn_items is not the ACE 0.9.6.21b one or the 0.9.6.22 one (ace_entities.lua:465-510 / 467-516)'
   end
   local res = radiant.resources
   if type(res) ~= 'table' or type(res.convert_to_canonical_path) ~= 'function' or type(res.load_json) ~= 'function' then
      return 'radiant.resources lookups not found'
   end
   local known = {}                                              -- uri -> true (exists) / false (missing)
   local skipped = 0
   local function exists(uri)
      if type(uri) ~= 'string' then
         return true                                             -- not ours to judge: ACE decides
      end
      local ok, path = pcall(res.convert_to_canonical_path, uri)
      if ok and path ~= nil then
         return true
      end
      local okj, json = pcall(res.load_json, uri, true, false)
      return okj and json ~= nil
   end
   local ace_spawn = E.spawn_items
   E.spawn_items = function(uris, ...)
      if type(uris) == 'table' then
         local missing = false
         for uri in pairs(uris) do
            local k = known[uri]
            if k == nil then
               k = exists(uri)
               known[uri] = k
               if not k then
                  log('spawn_missing_uri: ' .. tostring(uri) .. ' is not defined by any installed mod; left out of the items to spawn')
               end
            end
            if not k then
               missing = true
            end
         end
         if missing then
            local copy = {}
            for uri, detail in pairs(uris) do
               if known[uri] then
                  copy[uri] = detail
               end
            end
            skipped = skipped + 1
            uris = copy
         end
      end
      return ace_spawn(uris, ...)
   end
end

-- PATCH 14 (GAMEPLAY change: restores ACE's intended behaviour; opt-in, play test) --------------------------------------
-- Our catalogue C1 (AOC's list V-783; written from ACE's files only). RestockDirector:_generate_next_errand (PATCH 5's
-- copy) stores the new NearbyItemSearch as the director's running search. When the search finishes inside its own
-- constructor (the restock target and its container are out of the world, so both item finders "exhaust" at once:
-- nearby_item_search.lua:21-27, 75-81), its done callback has already cleared the field, and the assignment then stores
-- a finished search for good: _generate_next_errand returns at "We'll recurse later once we're done" from then on, and
-- that director makes no errand again until ACE's watchdog reboots it (no success for 3 game hours). With
-- mods.stonehearth.stonehearth_expanded_restock_sync_search = 1 the finished search is not stored. The count of such searches is
-- logged either way ("restock_sync_search: a nearby-item search finished inside its constructor (N times)").
local function fix_restock_sync_search()
   local okc, mode = true, switch('stonehearth_expanded_restock_sync_search', 1)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_restock_sync_search = 0; default 1; the count is logged anyway)'
   end
   if not RESTOCK_SYNC.patched then
      return 'needs restock_cache_leak (PATCH 5), which is not applied'
   end
   RESTOCK_SYNC.fix = true
end

-- PATCH 15 (GAMEPLAY change: restores ACE's intended behaviour; opt-in, play test) --------------------------------------
-- Our catalogue C2 (AOC's list V-779; written from ACE's files only). _generate_next_errand marks the target item as
-- covered by the coming errand before its nearby-item search starts (restock_director.lua:804). When the search ends
-- without an errand (target or its storage out of the world, the destination storage gone, or no room left to reserve),
-- the mark stays, and _eval_item_for_restocking (line 700) rejects covered items: that director never restocks the item
-- again until it is rebooted (and a director with such items "has items in queue" but no success - the watchdog's
-- reboot condition). With mods.stonehearth.stonehearth_expanded_restock_uncover = 1 the mark is removed when no errand was made.
-- Counted either way ("restock_uncover: a restock search ended without an errand (N times)").
local function fix_restock_uncover()
   local okc, mode = true, switch('stonehearth_expanded_restock_uncover', 1)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_restock_uncover = 0; default 1; the count is logged anyway)'
   end
   if not RESTOCK_SYNC.patched then
      return 'needs restock_cache_leak (PATCH 5), which is not applied'
   end
   RESTOCK_SYNC.uncover = true
end

-- PATCH 16 (GAMEPLAY change: restores ACE's intended behaviour; opt-in, play test) --------------------------------------
-- Our catalogue C4 (AOC's list V-824; written from ACE's files only). ACE's restock errand chain
-- (execute_restock_errand_action.lua) runs drop_carrying_now -> drop_backpack_contents_on_ground ->
-- pickup_item_into_backpack(main item, is_restocking = true) -> ... But every step thinks before any of them runs, and
-- PickupItemIntoBackpack:start_thinking (ACE's override, pickup_item_into_backpack_action.lua:20-25) checks the
-- hauler's backpack as it is now: full -> no think output, so the plan never gets ready, the errand's consider timeout
-- fails it, and the item goes on the failed list for everyone. The backpack would be empty by then (the step before
-- empties it). On by default (off: mods.stonehearth.stonehearth_expanded_restock_full_backpack = 0), a full backpack does not block the
-- restock chain (is_restocking = true; the only caller that passes it is that chain); everything else as ACE. Counted. When
-- off, nothing is installed (until 2026-11-22 a counting wrapper stayed in when off).
local PIB_ACE_FILE = 'stonehearth_ace/ai/actions/pickup_item_into_backpack_action.lua'
local function fix_restock_full_backpack()
   local okc, mode = true, switch('stonehearth_expanded_restock_full_backpack', 1)
   local on = okc and tonumber(mode) == 1
   if not on then                                   -- nothing installed when off (pre-beta review #7: no wrapper for others to see)
      return 'off (mods.stonehearth.stonehearth_expanded_restock_full_backpack = 0; default 1)'
   end
   local PIB
   for _, uri in ipairs({ 'stonehearth:actions:pickup_item_into_backpack', 'stonehearth/ai/actions/pickup_item_into_backpack_action.lua' }) do
      local ok, obj = pcall(radiant.mods.load_script, uri)
      if ok and type(obj) == 'table' then
         PIB = type(obj._base_action) == 'table' and obj._base_action or obj
         break
      end
   end
   if type(PIB) ~= 'table' then
      return 'PickupItemIntoBackpack not found'
   end
   if not same_span(PIB.start_thinking, PIB_ACE_FILE, 20, 25) then
      return 'PickupItemIntoBackpack is not the ACE 0.9.6.21b one (pickup_item_into_backpack_action.lua:20-25)'
   end
   local ace_start_thinking = PIB.start_thinking
   local seen = 0
   PIB.start_thinking = function(self, ai, entity, args)
      if args and args.is_restocking == true then
         local sc = entity:get_component('stonehearth:storage')
         if sc and sc:is_full() then
            seen = seen + 1
            if seen == 1 or seen % 100 == 0 then
               log(string.format('restock_full_backpack: a hauler with a full backpack planned a restock errand (%d times); %s', seen,
                     on and 'planned on (the chain empties the backpack first; fix on)'
                     or 'ACE: the plan never gets ready and the errand times out'))
            end
            if on then
               ai:set_think_output()
               return
            end
         end
      end
      return ace_start_thinking(self, ai, entity, args)
   end
   log('restock_full_backpack: fix on (a full backpack no longer blocks the restock chain)')
end

-- PATCH 17 (timing change; opt-in, play test) ---------------------------------------------------------------------------
-- Every RestockDirector registers its restock predicate under its own key, tostring(self) (restock_director.lua:59-60),
-- so each director ACE's watchdog reboots (about every 2 min on the 200 save) makes a new immortal native spatial cache
-- with its fill job (engine: no destroy, MT A* chat), a new fast-call FRC and a filter entry. memattr2_200: FRC
-- +0.59 MB/min, SpatialCacheFiller 138 MB live; the fill jobs' time grows 1.7 -> 3.7 ms/tick at 4x as caches pile up.
-- The predicate (_make_is_restockable_predicate, 1217-1320) closes over the player id, the inventory and allow_stored
-- only, so every director of one (player, inventory, type) builds the same filter. With
-- mods.stonehearth.stonehearth_expanded_restock_shared_cache = 1, a director takes the shared key 'stonehearth_expanded_restock:<player>:<type>:
-- <inventory>' when it first starts (before ACE's _ensure_started creates the cache and the item filter finder), so a
-- rebooted director reuses the cache, its FRC and its filter. The engine's item filter finder reads what is in the cache
-- (ring queries over its quadtree, MT A* chat, ItemFilterFinder::Work 0x17ED920), so the new director gets every item
-- already in it at once instead of after a fresh fill pass: same items, earlier - a timing change, hence opt-in.
local function fix_restock_shared_cache()
   local okc, mode = true, switch('stonehearth_expanded_restock_shared_cache', 1)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_restock_shared_cache = 0; default 1)'
   end
   local RD = radiant.mods.require('stonehearth.services.server.inventory.restock_director')
   if type(RD) ~= 'table' then
      return 'RestockDirector not found'
   end
   if not same_span(RD._ensure_started, RD_FILE, 319, 364) or not same_span(RD._make_is_restockable_predicate, RD_FILE, 1217, 1320, 1227, 1330)
         or not same_span(RD.__init, RD_FILE, 52, 111) then
      return 'RestockDirector is not the ACE 0.9.6.21b one or the 0.9.6.22 one (restock_director.lua:52-111, 319-364, 1217-1320 / 1227-1330)'
   end
   local shared = 0
   local ace_ensure_started = RD._ensure_started
   RD._ensure_started = function(self)
      if not self._started and rawget(self, '_stonehearth_expanded_shared_key') == nil then
         local allow_stored = self._director_name == 'INPUT_BIN'               -- ACE __init line 56
         local key = string.format('stonehearth_expanded_restock:%s:%s:%s', tostring(self._player_id), tostring(self._director_name),
               tostring(self._inventory))
         self._stonehearth_expanded_shared_key = key
         self._is_restockable_predicate_key = key
         self._is_restockable_predicate = stonehearth.ai:filter_from_key('restock_director', key,
               self:_make_is_restockable_predicate(allow_stored))
         shared = shared + 1
         if shared == 1 or shared % 20 == 0 then
            log(string.format('restock_shared_cache: %d restock directors started on a shared cache key (%s)', shared, key))
         end
      end
      return ace_ensure_started(self)
   end
end

-- PATCH 18 (timing change; opt-in, play test) ---------------------------------------------------------------------------
-- ACE's HarvestField (its override of stock ai/actions/harvest_field_action.lua, start_thinking 20-40) builds a new
-- filter closure on every think of every farmer and hands it to find_best_reachable_entity_by_type ('find harvest
-- layer'). Stock used the memoized stonehearth:uri_to_filter_fn; ACE added a harvest-enabled check in a fresh closure.
-- The item finder keys a native spatial cache by the filter (tostring(fn)), and the engine never destroys one, so every
-- think left an immortal cache with its fill job: rs4x_200 (20261119_183458) 43 -> 371 'find harvest layer' caches in
-- 35 min at 4x, 39 of them used in the last 5 min (cacheprobe). The filter depends on the owner only: the item's player
-- id and uri, and its field's is_harvest_enabled(), which ACE's set_harvest_enabled follows with a reconsider of the
-- harvestable layer (ace_farmer_field_component.lua). With mods.stonehearth.stonehearth_expanded_harvest_filter_memo = 1 one
-- filter per owner is registered with filter_from_key, with the same body, so all farmers of a player share one cache.
-- The same items pass; the search finds them in the filled cache at once instead of after a fresh fill: timing, opt-in.
local HARVEST_ACE_FILE = 'stonehearth_ace/ai/actions/harvest_field_action.lua'
local function fix_harvest_filter_memo()
   local okc, mode = true, switch('stonehearth_expanded_harvest_filter_memo', 1)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_harvest_filter_memo = 0; default 1)'
   end
   local HF
   for _, uri in ipairs({ 'stonehearth:actions:harvest_field', 'stonehearth/ai/actions/harvest_field_action.lua' }) do
      local ok, obj = pcall(radiant.mods.load_script, uri)
      if ok and type(obj) == 'table' then
         HF = type(obj._base_action) == 'table' and obj._base_action or obj
         break
      end
   end
   if type(HF) ~= 'table' then
      return 'HarvestField not found'
   end
   if not same_span(HF.start_thinking, HARVEST_ACE_FILE, 20, 40) then
      return 'HarvestField is not the ACE 0.9.6.21b one (harvest_field_action.lua:20-40)'
   end
   local made = 0
   local function make_filter(owner)                              -- ACE's closure body (lines 22-35), per owner
      return function(item)
         if owner ~= '' and item:get_player_id() ~= owner then
            -- not owned by the right person
            return false
         end
         if item:get_uri() == 'stonehearth:farmer:field_layer:harvestable' then
            -- ACE: verify that the field has harvesting enabled!
            local farmer_field_layer = item:get_component('stonehearth:farmer_field_layer')
            local farmer_field = farmer_field_layer and farmer_field_layer:get_farmer_field()
            return farmer_field and farmer_field:is_harvest_enabled()
         end

         return false
      end
   end
   HF.start_thinking = function(self, ai, entity, args)
      local owner = entity:get_player_id()
      local filter_fn = stonehearth.ai:filter_from_key('stonehearth_expanded_ace:harvest_field', tostring(owner), make_filter(owner))
      ai:set_think_output({
         filter_fn = filter_fn
      })
      made = made + 1
      if made == 1 then
         log('harvest_filter_memo: patched code is running (one harvest filter per player)')
      end
   end
end

-- PATCH 19 (visual change; opt-in) ---------------------------------------------------------------------------------------
-- ACE's two magic heals - HealRangedInSight (its override of stock combat/execute_heal_action.lua) and
-- HealEntityAdjacentWithMagic (health/heal_entity_adjacent_with_magic_action.lua) - start the heal's target effect on the
-- healed entity in their impact timer and never keep or stop it (execute_heal_action.lua:110, ..._magic_action.lua:51).
-- The stock target effect heal_single_target.json (and ACE's tome effects, e.g. combat_heal_strong_effect) has
-- cubemitter tracks with "loop": true plus an end_time, and radiant's EffectTracks treats any looping generic track as
-- endless (effect_tracks.lua:145-148: no finish timer). So every heal left a permanent om::Effect on the healed entity:
-- rs4x_200 effect census 345 of 531 heal:single_target and 40 of 56 combat_heal_strong_effect still live at the end.
-- With mods.stonehearth.stonehearth_expanded_heal_effect_stop = 1, right after each heal (the effect was started just before _heal),
-- the target's endless effects of that name are stopped once their tracks' latest end time has passed (from the effect
-- JSON; 2 s if it names none). Older ones on that entity go too. Visual only: the particles end at their end times.
local HEAL_RANGED_FILE = 'stonehearth_ace/ai/actions/combat/execute_heal_action.lua'
local HEAL_MAGIC_FILE = 'stonehearth_ace/ai/actions/health/heal_entity_adjacent_with_magic_action.lua'
local function fix_heal_effect_stop()
   local okc, mode = true, switch('stonehearth_expanded_heal_effect_stop', 0)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (opt-in: mods.stonehearth.stonehearth_expanded_heal_effect_stop = 1)'
   end
   local function class_of(uris)
      for _, uri in ipairs(uris) do
         local ok, obj = pcall(radiant.mods.load_script, uri)
         if ok and type(obj) == 'table' then
            return type(obj._base_action) == 'table' and obj._base_action or obj
         end
      end
   end
   local Ranged = class_of({ 'stonehearth/ai/actions/combat/execute_heal_action.lua' })
   local Magic = class_of({ 'stonehearth_ace:actions:health:heal_entity_adjacent_with_magic', HEAL_MAGIC_FILE })
   if type(Ranged) ~= 'table' or not same_span(Ranged._heal, HEAL_RANGED_FILE, 141, 159) then
      return 'HealRangedInSight._heal is not the ACE 0.9.6.21b one (execute_heal_action.lua:141-159)'
   end
   if type(Magic) ~= 'table' or not same_span(Magic._heal, HEAL_MAGIC_FILE, 83, 128) then
      return 'HealEntityAdjacentWithMagic._heal is not the ACE 0.9.6.21b one (heal_entity_adjacent_with_magic_action.lua:83-128)'
   end
   local default_name = stonehearth.constants and stonehearth.constants.effects and stonehearth.constants.effects.SINGLE_TARGET_HEAL
         or 'stonehearth:effects:heal:single_target'
   local end_ms_cache = {}
   local function end_ms(eff)
      local path = rawget(eff, '_effect_path') or rawget(eff, '_name')
      local ms = end_ms_cache[path]
      if ms == nil then
         ms = 0
         local ok, json = pcall(radiant.resources.load_json, path, true, false)
         if ok and type(json) == 'table' and type(json.tracks) == 'table' then
            for _, info in pairs(json.tracks) do
               local t = tonumber(info.end_time) or (tonumber(info.end_frame) and tonumber(info.end_frame) * 33.33333333)
                     or ((tonumber(info.start_time) or 0) + (tonumber(info.duration) or 0))
               if t and t > ms then ms = t end
            end
         end
         if ms <= 0 then ms = 2000 end
         end_ms_cache[path] = ms
      end
      return ms
   end
   local stopped = 0
   local function stop_endless(target, name)
      if not target or not target:is_valid() then return end
      local mgr = radiant.effects.get_effect_mgr(target)
      local list = mgr and rawget(mgr, '_effects')
      if type(list) ~= 'table' then return end
      for eff in pairs(list) do
         if (rawget(eff, '_name') == name or rawget(eff, '_effect_path') == name) and rawget(eff, '_finish_timer') == nil
               and not rawget(eff, '_stonehearth_expanded_stop_timer') then
            eff._stonehearth_expanded_stop_timer = radiant.gamestate.set_timer('stonehearth_expanded_ace heal effect stop', end_ms(eff), function()
                  if list[eff] then                                -- not stopped meanwhile
                     eff:stop()
                     stopped = stopped + 1
                     if stopped == 1 or stopped % 200 == 0 then
                        log(string.format('heal_effect_stop: %d endless heal effects stopped after their end time', stopped))
                     end
                  end
               end)
         end
      end
   end
   local ace_ranged_heal, ace_magic_heal = Ranged._heal, Magic._heal
   Ranged._heal = function(self, healer, target, weapon_data)
      local name = (self._heal_info and self._heal_info.target_effect) or default_name
      ace_ranged_heal(self, healer, target, weapon_data)
      local ok, err = pcall(stop_endless, target, name)
      if not ok then log('heal_effect_stop: error ' .. tostring(err)) end
   end
   Magic._heal = function(self, healer, target, medic_capabilities)
      local name = (medic_capabilities and medic_capabilities.target_effect) or default_name
      ace_magic_heal(self, healer, target, medic_capabilities)
      local ok, err = pcall(stop_endless, target, name)
      if not ok then log('heal_effect_stop: error ' .. tostring(err)) end
   end
end

-- PATCH 20 (diagnostic, logging only; opt-in) ----------------------------------------------------------------------------
-- Why are restock errands never done on the 100 / 200 saves? PATCH 11's reboot census: the RESTOCK director is rebooted
-- every ~3.5 game hours with 12-15 untaken errands and nothing taken (40 of 41 reboots), so it never finishes one. With
-- mods.stonehearth.stonehearth_expanded_restock_probe = 1 this counts each director's errand life cycle and logs it every 5 min. It
-- changes nothing: every wrapper passes ACE's arguments and results through unchanged.
--  - consider: take_errand_to_consider calls, with an errand / without. Every Nth call without one (default 8,
--    mods.stonehearth.stonehearth_expanded_restock_probe_sample) re-checks each errand as ACE's consider_errand did: leased to a
--    hauler that is thinking about it / that started it, not reachable for this hauler (topology), or open (should not
--    happen). Distinct takers.
--  - try_start_errand ok / refused; give_up_on_errand in thought / after start, with the real time since the take;
--    finish_errand (= a success, what ACE's watchdog waits for).
--  - _on_errand_failed by cause: invalid at consider, consider timeout, restock cancelled (should_restock), other
--    (storage full etc.). The consider timeout cannot fire before a reboot: ACE passes MAX_CONSIDER_DURATION_MS = 30000
--    to calendar:set_timer, which takes game SECONDS (calendar_service.lua:270-278), so it is 8.3 game hours.
--  - the live director's errands (untaken, the oldest untaken by first sight), its cap (_get_max_errands) and the
--    restock task group's workers / haul-off workers.
-- Rebooted directors are counted on their own 'old' line.
local PROBE_TYPE_IDS = { RESTOCK = 'restock', INPUT_BIN = 'input_bin' }   -- constants.json inventory.restock_director.types
local function fix_restock_probe()
   local okc, mode = true, switch('stonehearth_expanded_restock_probe', 0)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (diagnostic, opt-in: mods.stonehearth.stonehearth_expanded_restock_probe = 1)'
   end
   local oks, every = true, switch('stonehearth_expanded_restock_probe_sample', 8, nil, at_least(1))
   every = oks and math.max(1, math.floor(tonumber(every) or 8)) or 8
   local RD = radiant.mods.require('stonehearth.services.server.inventory.restock_director')
   if type(RD) ~= 'table' then
      return 'RestockDirector not found'
   end
   if not same_span(RD.take_errand_to_consider, RD_FILE, 141, 189) or not same_span(RD.give_up_on_errand, RD_FILE, 191, 198)
         or not same_span(RD.mark_errand_failed, RD_FILE, 200, 204) or not same_span(RD.try_start_errand, RD_FILE, 207, 222)
         or not same_span(RD.finish_errand, RD_FILE, 275, 308) or not same_span(RD._on_errand_failed, RD_FILE, 909, 938, 919, 948)
         or not same_span(RD._get_max_errands, RD_FILE, 1109, 1115, 1119, 1125) or not same_span(RD._are_reachable, RD_FILE, 1189, 1215, 1199, 1225) then
      return 'RestockDirector is not the ACE 0.9.6.21b one or the 0.9.6.22 one (restock_director.lua:141-308, 909-938, 1109-1115, 1189-1215 / 919-948, 1119-1125, 1199-1225)'
   end

   local BUCKETS = { 0.05, 0.5, 5, 50 }                     -- real seconds
   local dirs = setmetatable({}, { __mode = 'k' })          -- every director seen
   local taken_at = setmetatable({}, { __mode = 'k' })      -- errand -> { [hauler id] = real time of the take }
   local first_seen = setmetatable({}, { __mode = 'k' })    -- errand -> real time it was first seen in a live director
   local win, total = {}, {}
   local ctx = nil                                           -- what _on_errand_failed is being called from
   local nones, errors = 0, 0
   local last_report = radiant.get_realtime()

   local function probe_error(err)
      errors = errors + 1
      if errors <= 5 then log('restock_probe: probe error (ACE unaffected): ' .. tostring(err)) end
   end
   local function new_stats()
      return { calls = 0, got = 0, none = 0, empty = 0, sampled = 0, l_think = 0, l_started = 0, unreach = 0, open = 0,
               start_ok = 0, start_refused = 0, gave_thought = 0, gave_started = 0, gave_other = 0, finished = 0,
               f_consider = 0, f_timeout = 0, f_cancel = 0, f_other = 0, takers = {}, ntakers = 0,
               d_gave = { 0, 0, 0, 0, 0 }, d_start = { 0, 0, 0, 0, 0 } }
   end
   local function is_live(d)
      local inv, type_id = rawget(d, '_inventory'), PROBE_TYPE_IDS[rawget(d, '_director_name')]
      if not inv or not type_id then return false end
      local ok, cur = pcall(inv.get_restock_director, inv, type_id)
      return ok and cur == d
   end
   local function key_of(d)                                  -- 'RESTOCK player_1', 'INPUT_BIN player_1 old', ...
      return tostring(rawget(d, '_director_name')) .. ' ' .. tostring(rawget(d, '_player_id'))
   end
   local function stats(d)
      dirs[d] = true
      local k = key_of(d) .. (is_live(d) and '' or ' old')
      local s = win[k]
      if not s then s = new_stats(); win[k] = s end
      local t = total[k]
      if not t then t = { finished = 0, start_ok = 0 }; total[k] = t end
      return s, t
   end
   local function bucket(b, dt)
      local i = 1
      while BUCKETS[i] and dt >= BUCKETS[i] do i = i + 1 end
      b[i] = b[i] + 1
   end
   local function id_of(entity)
      local ok, id = pcall(function() return entity:get_id() end)
      return ok and id or nil
   end
   local function since_take(e, entity)                     -- real seconds since this hauler took e; forgets the take
      local m = e and taken_at[e]
      local id = m and id_of(entity)
      local t0 = id and m[id]
      if not t0 then return nil end
      m[id] = nil
      return radiant.get_realtime() - t0
   end
   local function classify(self, entity, s)                 -- why this hauler got no errand (ACE consider_errand order)
      s.sampled = s.sampled + 1
      local now_ms = radiant.gamestate.now()
      for _, e in pairs(self._errands) do
         local ex = e.executor
         if ex and ex ~= entity and (not e.lease_expiry or e.lease_expiry > now_ms) then
            if e.lease_expiry then s.l_think = s.l_think + 1 else s.l_started = s.l_started + 1 end
         elseif not self:_are_reachable(e.main_item, entity) then
            s.unreach = s.unreach + 1
         else
            s.open = s.open + 1
         end
      end
   end
   local function after_take(self, entity, errand_id, errand)
      local s = stats(self)
      s.calls = s.calls + 1
      if errand_id then
         s.got = s.got + 1
         local id = id_of(entity)
         if id then
            if not s.takers[id] then s.takers[id] = true; s.ntakers = s.ntakers + 1 end
            local m = taken_at[errand]
            if not m then m = {}; taken_at[errand] = m end
            m[id] = radiant.get_realtime()
         end
      else
         s.none = s.none + 1
         if next(self._errands) == nil then
            s.empty = s.empty + 1
         else
            nones = nones + 1
            if nones % every == 0 then classify(self, entity, s) end
         end
      end
   end
   local function before_give_up(self, entity, errand_id)
      local s = stats(self)
      local e = self._errands[errand_id]
      if e and e.executor == entity then                      -- ACE's own condition (line 193)
         local dt = since_take(e, entity)
         if e.lease_expiry == nil then                       -- try_start_errand cleared it: given up after start
            s.gave_started = s.gave_started + 1
         else
            s.gave_thought = s.gave_thought + 1
            if dt then bucket(s.d_gave, dt) end
         end
      else
         s.gave_other = s.gave_other + 1
      end
   end
   local function after_start(self, entity, errand_id, started)
      local s, t = stats(self)
      if started then
         s.start_ok, t.start_ok = s.start_ok + 1, t.start_ok + 1
         local dt = since_take(self._errands[errand_id], entity)
         if dt then bucket(s.d_start, dt) end
      else
         s.start_refused = s.start_refused + 1
      end
   end
   local function before_finish(self, errand_id)
      if self._errands[errand_id] then                       -- ACE returns at once otherwise (line 278-281)
         local s, t = stats(self)
         s.finished, t.finished = s.finished + 1, t.finished + 1
      end
   end
   local function before_failed(self, errand_id)
      local s = stats(self)
      local c = ctx
      if c == 'consider' then s.f_consider = s.f_consider + 1
      elseif c == 'timeout' then s.f_timeout = s.f_timeout + 1
      elseif c == 'cancel' then s.f_cancel = s.f_cancel + 1
      else s.f_other = s.f_other + 1 end
   end

   local ace_take, ace_give_up, ace_try_start = RD.take_errand_to_consider, RD.give_up_on_errand, RD.try_start_errand
   local ace_finish, ace_mark, ace_failed = RD.finish_errand, RD.mark_errand_failed, RD._on_errand_failed
   RD.take_errand_to_consider = function(self, entity, maybe_errand_id)
      ctx = 'consider'
      local errand_id, errand, score = ace_take(self, entity, maybe_errand_id)
      ctx = nil
      local ok, err = pcall(after_take, self, entity, errand_id, errand)
      if not ok then probe_error(err) end
      return errand_id, errand, score
   end
   RD.give_up_on_errand = function(self, entity, errand_id)
      local ok, err = pcall(before_give_up, self, entity, errand_id)
      if not ok then probe_error(err) end
      return ace_give_up(self, entity, errand_id)
   end
   RD.try_start_errand = function(self, entity, errand_id)
      local started = ace_try_start(self, entity, errand_id)
      local ok, err = pcall(after_start, self, entity, errand_id, started)
      if not ok then probe_error(err) end
      return started
   end
   RD.finish_errand = function(self, entity, errand_id)
      local ok, err = pcall(before_finish, self, errand_id)
      if not ok then probe_error(err) end
      return ace_finish(self, entity, errand_id)
   end
   RD.mark_errand_failed = function(self, errand_id)
      -- its two ACE callers: the action's consider timeout (execute_restock_errand_action.lua:109, errand still in
      -- thought) and the should_restock listener of a started errand (restock_director.lua:258)
      local e = self._errands[errand_id]
      ctx = e and (e.should_restock_listeners and 'cancel' or 'timeout') or 'other'
      ace_mark(self, errand_id)
      ctx = nil
   end
   RD._on_errand_failed = function(self, errand_id)
      local ok, err = pcall(before_failed, self, errand_id)
      if not ok then probe_error(err) end
      return ace_failed(self, errand_id)
   end

   local function fmt_b(b)
      return string.format('<0.05 s %d, <0.5 s %d, <5 s %d, <50 s %d, more %d', b[1], b[2], b[3], b[4], b[5])
   end
   local function scan()                                     -- first sight of each live errand (30 s resolution)
      local now = radiant.get_realtime()
      for d in pairs(dirs) do
         if is_live(d) then
            for _, e in pairs(d._errands) do
               if not first_seen[e] then first_seen[e] = now end
            end
         end
      end
   end
   local function live_state(d, now)
      local n, untaken, oldest = 0, 0, 0
      for _, e in pairs(d._errands) do
         n = n + 1
         local seen = first_seen[e]
         if not seen then seen = now; first_seen[e] = now end
         if not e.executor then
            untaken = untaken + 1
            if now - seen > oldest then oldest = now - seen end
         end
      end
      local okc, cap = pcall(d._get_max_errands, d)
      local workers, off = -1, -1
      pcall(function()
         local tg = stonehearth.town:get_town(d._player_id):get_task_group('stonehearth:task_groups:restock')
         workers, off = radiant.size(tg:get_workers()), radiant.size(tg:get_disabled_workers())
      end)
      return string.format('errands now %d (untaken %d, oldest untaken first seen %.0f s ago), cap %s (restock workers %d, haul off %d)',
            n, untaken, oldest, okc and tostring(cap) or '?', workers, off)
   end
   local function report()
      local now = radiant.get_realtime()
      local lines = {}
      for d in pairs(dirs) do
         if is_live(d) then lines[key_of(d)] = live_state(d, now) end
      end
      local keys = {}
      for k in pairs(win) do keys[#keys + 1] = k end
      for k in pairs(lines) do if not win[k] then keys[#keys + 1] = k end end
      table.sort(keys)
      for _, k in ipairs(keys) do
         local s = win[k] or new_stats()
         local t = total[k] or { finished = 0, start_ok = 0 }
         log(string.format('restock_probe: %s, last %.0f s: consider %d (errand %d, none %d: no errands %d; 1 in %d checked, %d calls: '
               .. 'errands leased in thought %d / started %d, unreachable %d, open %d); takers %d; start %d ok / %d refused '
               .. '(since take %s); gave up %d in thought (since take %s) / %d after start / %d not held; finished %d; failed: '
               .. 'invalid %d, consider timeout %d, restock cancelled %d, other %d; %s; total finished %d, started %d',
               k, now - last_report, s.calls, s.got, s.none, s.empty, every, s.sampled, s.l_think, s.l_started, s.unreach,
               s.open, s.ntakers, s.start_ok, s.start_refused, fmt_b(s.d_start), s.gave_thought, fmt_b(s.d_gave),
               s.gave_started, s.gave_other, s.finished, s.f_consider, s.f_timeout, s.f_cancel, s.f_other,
               lines[k] or 'not live', t.finished, t.start_ok))
      end
      win = {}
      last_report = now
   end
   stonehearth_expanded_ace._restock_probe_report = report             -- (offline test)
   stonehearth_expanded_ace._restock_probe_scan = scan
   radiant.set_realtime_interval('stonehearth_expanded_ace restock_probe', 30000, function()
         local ok, err = pcall(scan)
         if not ok then probe_error(err) end
         if radiant.get_realtime() - last_report >= 300 then
            ok, err = pcall(report)
            if not ok then probe_error(err) end
         end
      end)
   log(string.format('restock_probe: on (1 in %d considers without an errand is re-checked; a report every 5 min)', every))
end

-- PATCH 21 (error path only) ---------------------------------------------------------------------------------------------
-- stonehearth_expanded_bugfix's ai_destroyed_task_group for ACE games. ACE's class library (stonehearth_ace/radiant/lib/unclasslib.lua:
-- 88, 285-295) stores a class's own destroy as __user_destroy and answers AIComponent.destroy with its wrapper, so
-- bugfix's check of AIComponent.destroy against stock ai_component.lua:158-218 never matches with ACE, and that guard
-- stands down in every ACE game (valid_100, valid_200, jobdiag2_100, rs4x3b_200). This is the same guard, checking
-- __user_destroy instead.
-- The bug (stock): rs4x3_200 00:09:23, ACE kill_entity -> buffs destroy -> buff -> AiInjector:destroy
-- (ai_injector.lua:119) -> AIComponent:remove_personal_task_group (266-276) after the AI component was destroyed, which
-- sets _ref_counts = nil (200-202): line 267 threw, and the rest of that buffs teardown was skipped. With the guard, the
-- call returns (nothing is left to count down), and the live path is stock's function unchanged.
-- mods.stonehearth.stonehearth_expanded_ai_destroyed_task_group = 0 turns it off; stands down when bugfix's guard already
-- wraps the function. With AOC (docs\aoc_best_of.md): AOC has no fix of this bug. Its V-128 (task-group slot pool, another
-- bug; aoc/patches/v128_slots.lua) wraps __user_destroy with a pass-through (calls the destroy under it with the same
-- arguments, returns its results, then its own bookkeeping); this guard only reads that slot to know the file. So when
-- AOC loaded first, __user_destroy may be V-128's and the file is checked through add_personal_task_group (255-264, which
-- no AOC patch touches) instead: ours applies in both orders, V-128 too (it pins other slots).
local AIDTG_FILE = 'stonehearth/components/ai/ai_component.lua'
local function fix_ai_destroyed_task_group()
   local okc, mode = true, switch('stonehearth_expanded_ai_destroyed_task_group', 1)
   if not okc then mode = 1 end
   mode = mode == false and 0 or tonumber(mode) or 1
   if mode ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_ai_destroyed_task_group = 0)'
   end
   local ok, AIC = pcall(radiant.mods.require, 'stonehearth.components.ai.ai_component')
   if not ok or type(AIC) ~= 'table' then
      return 'AIComponent not found'
   end
   local user_destroy = rawget(AIC, '__user_destroy')
   if user_destroy == nil then
      return "AIComponent's destroy is not behind ACE's class library (stonehearth_expanded_bugfix's guard covers that case)"
   end
   local over_v128 = aoc_holds(user_destroy, 'v128_slots.lua')                     -- AOC loaded first (see above)
   local destroy_ok = same_span(user_destroy, AIDTG_FILE, 158, 218)
         or (over_v128 and same_span(AIC.add_personal_task_group, AIDTG_FILE, 255, 264))
   if not same_span(AIC.remove_personal_task_group, AIDTG_FILE, 266, 276) or not destroy_ok then
      return 'AIComponent is not the stock one (' .. AIDTG_FILE .. ':158-218 as __user_destroy, 266-276), or another guard wraps it'
            .. (over_v128 and ' (AOC\'s V-128 holds __user_destroy and add_personal_task_group is not stock 255-264)' or '')
   end
   if over_v128 then
      log('ai_destroyed_task_group: AIComponent __user_destroy is AOC\'s V-128 pass-through (aoc/patches/v128_slots.lua, another bug); the file is checked through add_personal_task_group')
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

-- PATCH 22 (GAMEPLAY change; opt-in, play test) --------------------------------------------------------------------------
-- ACE's inventory watchdog (ace_inventory.lua:169-189, every 30 game minutes) reboots a restock director that "has items
-- in queue" and has had no success for 3 game hours. "Items in queue" (restock_director.lua:310-313) is either main queue,
-- or ANY reconsider or failed item. rprobe_200 (docs\ace_leaks.md) shows two kinds of director rebooted for nothing:
--  - another faction's RESTOCK director, whose 12-13 errands no hauler ever asks for (7 reboots in 15 min at 1x);
--  - player_1's INPUT_BIN director: its main queues are empty, and its ~2,760 reconsider items fit no input bin.
-- A reboot rebuilds the same errands from the same inventory. It also keeps the old director in memory while that has
-- errands (PATCH 11 frees idle ones only), and reloads the inventory: 15 reboots per 15 min at 1x, 240 per 40 min at 4x.
-- With mods.stonehearth.stonehearth_expanded_restock_watchdog_quiet = 1, the watchdog's question has_items_in_queue() answers "no"
-- (so ACE skips the reboot) when ACE would reboot and either:
--  a) both main queues are empty and the director is still working: it has an errand, a failed-item requeue timer, an
--     errand timer or a running nearby-item search, so its reconsider items come back on their own; or
--  b) it has errands and no hauler has asked it for one (take_errand_to_consider) for 3 game hours.
-- Otherwise ACE decides as before. A wedged director (main-queue items but nothing to do with them, nothing left that
-- could run, or a finished search left stored: catalogue C1) is still rebooted. has_items_in_queue has no other caller
-- (only ACE's and stock's watchdogs). Each skip is counted and logged (1st and every 20th per reason).
local function fix_restock_watchdog_quiet()
   local okc, mode = true, switch('stonehearth_expanded_restock_watchdog_quiet', 1)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_restock_watchdog_quiet = 0; default 1)'
   end
   local RD = radiant.mods.require('stonehearth.services.server.inventory.restock_director')
   if type(RD) ~= 'table' then
      return 'RestockDirector not found'
   end
   if not same_span(RD.has_items_in_queue, RD_FILE, 310, 313) or not same_span(RD.get_last_success_time, RD_FILE, 315, 317)
         or type(RD.take_errand_to_consider) ~= 'function' then
      return 'RestockDirector is not the ACE 0.9.6.21b one (restock_director.lua:310-317)'
   end
   local cal = stonehearth.calendar
   local MAX_IDLE = cal:parse_duration('3h')                 -- ACE's RESTOCK_DIRECTOR_MAX_IDLE_TIME (ace_inventory.lua:171)
   local skipped = { working = 0, unasked = 0 }

   -- stamp each director when a hauler asks it for an errand (wraps ACE's function or PATCH 20's pass-through)
   local prev_take = RD.take_errand_to_consider
   RD.take_errand_to_consider = function(self, entity, maybe_errand_id)
      rawset(self, '_stonehearth_expanded_asked_at', cal:get_elapsed_time())
      return prev_take(self, entity, maybe_errand_id)
   end

   local function quiet_reason(self)
      local now = cal:get_elapsed_time()
      if now - self:get_last_success_time() <= MAX_IDLE then
         return nil                                            -- ACE's watchdog will not reboot it anyway
      end
      local errands = 0
      for _ in pairs(self._errands) do errands = errands + 1 end
      local search = rawget(self, '_active_nearby_item_search')
      local search_running = search ~= nil and rawget(search, '_done_cb') ~= nil   -- a finished one left stored is C1
      if self._restockable_high_quality_items_queue:get_size() == 0 and self._restockable_items_queue:get_size() == 0
            and (errands > 0 or rawget(self, '_failed_item_requeue_timer') or rawget(self, '_generate_on_next_frame_timer')
                 or search_running) then
         return 'working', string.format('main queues empty, still working: %d errands%s%s%s', errands,
               rawget(self, '_failed_item_requeue_timer') and ', requeue timer' or '',
               rawget(self, '_generate_on_next_frame_timer') and ', errand timer' or '', search_running and ', search' or '')
      end
      if errands > 0 then
         local at = rawget(self, '_stonehearth_expanded_asked_at')
         if at == nil or now - at > MAX_IDLE then
            return 'unasked', string.format('%d errands no hauler asked for in %s', errands,
                  at and string.format('%.1f game hours', (now - at) / 3600) or 'its life')
         end
      end
      return nil
   end
   local ace_has_items = RD.has_items_in_queue
   RD.has_items_in_queue = function(self)
      local has = ace_has_items(self)
      if not has then
         return has
      end
      local ok, reason, detail = pcall(quiet_reason, self)
      if not ok then
         log('restock_watchdog_quiet: error (ACE decides): ' .. tostring(reason))
         return has
      end
      if reason then
         local n = skipped[reason] + 1
         skipped[reason] = n
         if n == 1 or n % 20 == 0 then
            log(string.format('restock_watchdog_quiet: %s director of %s not rebooted (%s); %d times for this reason',
                  tostring(rawget(self, '_director_name')), tostring(rawget(self, '_player_id')), detail, n))
         end
         return false
      end
      return has
   end
end

-- PATCH 23 (GAMEPLAY change; opt-in, play test) --------------------------------------------------------------------------
-- A combat unit keeps a fled enemy as its primary target indefinitely (docs\stale_combat_target.md). ACE's
-- find_target_observer.lua (its replacement of the stock observer) scores a target out of the unit's sight as 0, except
-- the current primary target ("indirect path to our primary target"), with no time limit. Without a leash, aggro /
-- distance stays above MIN_MENACE_FOR_COMBAT out to 100 x aggro blocks, and no action gives up on a target. A new
-- target must also beat 2x the current one's stored score, and that score is only refreshed when the unit moves or
-- aggro changes. rs4xh: archers held a fleeing cougar from minute 2 to 8 at 64 -> 299 blocks, while they patrolled or
-- slept; ~200 chase A* searches a minute, ~90 % cancelled.
-- With mods.stonehearth.stonehearth_expanded_stale_target_drop_ace = 1 (or N > 1 = a grace of N seconds of game simulation;
-- default 10 s):
--  - the out-of-sight exception for the primary target ends after the grace time. When the primary target leaves the
--    unit's sight, a timer re-scores it then, and if it is still out of sight it scores 0, so the unit drops it (or
--    takes the best target in sight);
--  - when a hostile in the aggro table enters sight while the primary target is out of sight, all targets are
--    re-scored first, so the 2x switch test compares fresh scores, not one from when the old target was close.
-- Everything else is ACE's code. A target back in sight within the grace time is kept as before. Counted and logged.
local FTO_ACE_FILE = 'stonehearth_ace/ai/observers/find_target_observer.lua'
local function install_stale_target_drop(FTO, grace_ms, tag)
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
         log(string.format('%s: %s (%s, target %s); %d times', tag,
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
            if not ok then log(tag .. ': timer error (no change): ' .. tostring(err)) end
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
   return n
end
local function fix_stale_target_drop_ace()
   local okc, mode = true, switch('stonehearth_expanded_stale_target_drop_ace', 1, nil, at_least(0))
   mode = okc and tonumber(mode) or 0
   if mode <= 0 then
      return 'off (mods.stonehearth.stonehearth_expanded_stale_target_drop_ace = 0; default 1, or the grace in seconds)'
   end
   local grace_ms = (mode > 1 and mode or 10) * 1000
   local FTO
   for _, uri in ipairs({ 'stonehearth:observers:find_target', 'stonehearth/ai/observers/find_target_observer.lua' }) do
      local ok, obj = pcall(radiant.mods.load_script, uri)
      if ok and type(obj) == 'table' then FTO = obj; break end
   end
   if type(FTO) ~= 'table' then
      return 'FindTargetObserver not found'
   end
   -- With AOC (docs\aoc_best_of.md): AOC has no fix of this bug. Its V-1447 (a fighter with an empty aggro table skips
   -- the sensor lookup, a cost; aoc/patches/v1447_empty_aggro.lua) wraps _on_sensor_contents_changed: with an empty aggro
   -- table it returns at once, where ACE's body would only have looked things up; otherwise it calls ACE's body with the
   -- same arguments. Ours does its own work before and after the function under it, so when AOC loaded first ours goes
   -- over V-1447 (the other four spans check ACE's file) and the result is ours over ACE's. Ours first: V-1447's pin sees
   -- ours and skips (a cost only, nothing else of AOC's).
   local over_v1447 = aoc_holds(FTO._on_sensor_contents_changed, 'v1447_empty_aggro.lua')
   if not same_span(FTO._calculate_target_cost_benefit, FTO_ACE_FILE, 620, 691)
         or not (over_v1447 or same_span(FTO._on_sensor_contents_changed, FTO_ACE_FILE, 397, 406))
         or not same_span(FTO._update_all_target_scores, FTO_ACE_FILE, 321, 337)
         or not same_span(FTO._update_target_score, FTO_ACE_FILE, 339, 362)
         or not same_span(FTO._check_for_target, FTO_ACE_FILE, 494, 540) then
      return 'FindTargetObserver is not the ACE 0.9.6.21b one (find_target_observer.lua:321-406, 494-540, 620-691)'
   end
   install_stale_target_drop(FTO, grace_ms, 'stale_target_drop_ace')
   stonehearth_expanded_ace._stale_target_score = FTO._calculate_target_cost_benefit   -- (PATCH 68 accepts this wrapper)
   log(string.format('stale_target_drop_ace: on (grace %d s of game simulation%s)', grace_ms / 1000,
         over_v1447 and '; over AOC\'s V-1447 pass-through (aoc/patches/v1447_empty_aggro.lua)' or ''))
end

-- PATCH 24 --------------------------------------------------------------------------------------------------------------
-- Stock bug (base game; docs\hunger_combat.md section 13, VERIFIED 2026-11-20). Stock consumption_component.lua:19 sets
-- the calorie timer with set_interval("CalorieObserver on_hourly", '30m+30m', fn, '1h'), but CalendarService:set_interval
-- takes 3 parameters (calendar_service.lua:284-286; stock's own comment at :390-397 calls the repeat "busted"), so the
-- '1h' repeat is dropped: '30m+30m' is rolled once (1801-3600 game s) and that interval is reused for every repeat, and
-- rolled again at each load. Each hearthling therefore burns its hourly calorie loss 1-2 times per game hour, 2 ln 2 =
-- 1.386 on average; ACE's drink satiety loss and stock's starvation damage ride the same timer. ACE's camp-placed path
-- (ace_consumption_component.lua:54, a new game before the camp is placed) sets the same timer without the '1h'.
-- Now, after ACE's activate (both paths): first firing after '30m+30m' as stock, then every game hour, as the stock call
-- asks. Only this timer: other stock 4-argument calls (eat_action '10m+5m' / '20m', ACE's pasture eat actions, radiant
-- listener) keep their stock timing. GAMEPLAY: about 28 % less hunger and thirst at every speed. The stock-game version
-- (no ACE) would go into stonehearth_expanded_bugfix. Logs once per game day: firings per live timer per game hour (1.0 expected).
local CALORIE_REASON = 'CalorieObserver on_hourly'
local CONSUMPTION_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_consumption_component.lua'
local CONSUMPTION_FILE = 'stonehearth/components/consumption/consumption_component.lua'
local GAME_DAY_S = 24 * 3600

local function fix_calorie_hourly_ace()
   local okc, mode = true, switch('stonehearth_expanded_calorie_hourly_ace', 1)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_calorie_hourly_ace = 0; default 1)'
   end
   local C = radiant.mods.require('stonehearth.components.consumption.consumption_component')
   if type(C) ~= 'table' then
      return 'ConsumptionComponent not found'
   end
   if not same_span(C.activate, CONSUMPTION_ACE_FILE, 14, 60) or not same_span(C._ace_old_activate, CONSUMPTION_FILE, 14, 32)
         or type(C._on_hourly) ~= 'function' then
      return 'ConsumptionComponent:activate is not the ACE 0.9.6.21b one over the stock 1.1.0.949 one '
            .. '(ace_consumption_component.lua:14-60, consumption_component.lua:14-32)'
   end
   local ran = first_run('calorie_hourly_ace')
   -- the day line divides firings by the timer-hours actually lived in the window (each timer counts from its creation
   -- to its destroy), so births and deaths in the window do not skew it. Diagnostics only: always called in pcall, so
   -- an error here can never keep a burn or a destroy from happening.
   local live, fired, day_start, day_fired = 0, 0, nil, 0
   local live_s, live_at, day_live_s = 0, nil, 0
   local function elapsed()
      local ok, now = pcall(stonehearth.calendar.get_elapsed_time, stonehearth.calendar)
      return ok and type(now) == 'number' and now or nil
   end
   local function add_live(d)
      local now = elapsed()
      if now then
         if live_at then
            live_s = live_s + live * (now - live_at)
         end
         live_at = now
      end
      live = live + d
   end
   local function count_firing()
      fired = fired + 1
      local now = elapsed()
      if not now then
         return
      end
      add_live(0)
      if not day_start then
         day_start, day_fired, day_live_s = now, fired, live_s
      elseif now - day_start >= GAME_DAY_S then
         local hours, timer_h = (now - day_start) / 3600, (live_s - day_live_s) / 3600
         log(string.format('calorie_hourly_ace: %d firings in %.1f game hours, %d live timers (%.0f timer-hours): %.3f per timer per game hour',
               fired - day_fired, hours, live, timer_h, timer_h > 0 and (fired - day_fired) / timer_h or 0))
         day_start, day_fired, day_live_s = now, fired, live_s
      end
   end
   local function hourly_timer(owner)
      local h = { _stonehearth_expanded_calorie_hourly = true }
      pcall(add_live, 1)
      local function fire()
         pcall(count_firing)
         owner:_on_hourly()                 -- as stock's callback (consumption_component.lua:19)
      end
      h._first = stonehearth.calendar:set_timer(CALORIE_REASON, '30m+30m', function()
            h._first = nil
            if h._dead then
               return
            end
            ran()
            h._interval = stonehearth.calendar:set_interval(CALORIE_REASON, '1h', fire)   -- armed first: fire() may destroy h
            fire()
         end)
      function h:destroy()
         if not self._dead then
            self._dead = true
            pcall(add_live, -1)
         end
         if self._first then
            self._first:destroy()
            self._first = nil
         end
         if self._interval then
            self._interval:destroy()
            self._interval = nil
         end
      end
      return h
   end
   local ace_activate = C.activate
   function C:activate()
      ace_activate(self)
      if self._hour_listener and not self._hour_listener._stonehearth_expanded_calorie_hourly then   -- stock's (camp placed, or no population)
         self._hour_listener:destroy()
         self._hour_listener = hourly_timer(self)
      end
      if self._camp_placed_listener then    -- ACE's (camp not placed yet): the same listener, with the hourly timer
         self._camp_placed_listener:destroy()
         self._camp_placed_listener = radiant.events.listen(stonehearth.population, 'stonehearth:population:camp_placed', function(args)
               if args.player_id == self._entity:get_player_id() then
                  self._hour_listener = self._hour_listener or hourly_timer(self)
                  self._camp_placed_listener:destroy()
                  self._camp_placed_listener = nil
               end
            end)
      end
   end
end

-- PATCH 26 --------------------------------------------------------------------------------------------------------------
-- needs_materials_marker_ace (visual, on; off with mods.stonehearth_expanded_markers.needs_materials = false, the same switch as the
-- stock part): user request 2026-11-21, a building that needs materials shows the base game's red hammer sign instead
-- of the "!". The stock part (stonehearth_expanded_markers in stonehearth.smod, stonehearth/stonehearth_expanded/markers_server.lua) swaps the
-- marker in stock's two material checks; ACE replaces one of them, BuildingMonitor:_update_material_status, with its
-- own copy (monkey_patches/ace_building_monitor.lua:3-27, still the stock "!" effect), so this wraps ACE's copy the
-- same way (stonehearth_expanded_markers.wrap). Needs the baked stock part (it holds the effect file); without it the "!" stays.
local ACE_MONITOR_FILE = 'monkey_patches/ace_building_monitor.lua'

local function fix_needs_materials_marker_ace()
   local okc, on = true, flag('mods.stonehearth_expanded_markers.needs_materials', true)
   if okc and on == false then
      return 'off (mods.stonehearth_expanded_markers.needs_materials = false)'
   end
   local markers = rawget(_G, 'stonehearth_expanded_markers')
   if type(markers) ~= 'table' or type(markers.wrap) ~= 'function' then
      return 'stonehearth.smod has no Stonehearth Expanded markers (stonehearth/stonehearth_expanded/markers_server.lua), the "!" stays'
   end
   local ok, Monitor = pcall(radiant.mods.require, 'stonehearth.components.building2.building_monitor')
   -- With AOC (docs\aoc_best_of.md): AOC has no fix of this bug. Its V-1088 (a cost: no remaining-cost map; plus a quiet
   -- return when the resource tracker is missing; aoc/patches/v1021_wins.lua) puts its own copy of ACE's function in this
   -- slot. Its copy asks radiant.effects.run_effect for the same "!" effect at call time, so the hammer swap of the
   -- markers' wrap works over it the same way. When AOC loaded first, ours goes over V-1088's copy, and ACE's own function
   -- in ACE's monkey-patch module (3-27) shows the ACE version under it. Ours first: V-1088's pin sees ours and skips.
   local over_v1088 = false
   if ok and type(Monitor) == 'table' and aoc_holds(Monitor._update_material_status, 'v1021_wins.lua') then
      local oka, AceMonitor = pcall(radiant.mods.require, 'stonehearth_ace.monkey_patches.ace_building_monitor')
      over_v1088 = oka and type(AceMonitor) == 'table'
            and same_span(rawget(AceMonitor, '_update_material_status'), ACE_MONITOR_FILE, 3, 27)
   end
   if not ok or type(Monitor) ~= 'table' or not (over_v1088 or same_span(Monitor._update_material_status, ACE_MONITOR_FILE, 3, 27)) then
      return "BuildingMonitor:_update_material_status is not ACE's (" .. ACE_MONITOR_FILE .. ':3-27)'
   end
   local wrapped = markers.wrap(Monitor._update_material_status)
   if not wrapped then
      return 'the hammer effect file is missing, the "!" stays'
   end
   Monitor._update_material_status = wrapped
   if over_v1088 then
      log('needs_materials_marker_ace: over AOC\'s V-1088 copy of BuildingMonitor:_update_material_status (aoc/patches/v1021_wins.lua, another bug)')
   end
end

-- (switch / flag / is_on: see the switch rule near the top of this file)


-- PATCH 28 --------------------------------------------------------------------------------------------------------------
-- ACE's dynasty gong script (data/transform/dynasty_gong/transform_dynasty_gong.lua:3-10; transform_lib.lua:331-334 runs
-- it through radiant.mods.load_script): a strike asks the server music for the 'dynasty' track and sets a 12 h calendar
-- timer whose callback asks for '' (no server track, the client then plays the normal music again), with the player id
-- read from the gong entity at that time.
--  1. The timer stops whatever server music was asked for since: a second strike (the first strike's timer ends the
--     second strike's 12 h early), a town-tier or season-event celebration, ACE's re-embark track.
--  2. A gong removed within the 12 h: entity:get_player_id() on the destroyed entity returns '' in 1.1.0.949 (checked in
--     game, run 20261121_063847; AOC's README calls it an error), so the stop goes to no player and the dynasty music
--     then never ends (until the save is loaded again).
-- Now the player id is read at the strike, and the timer ends the music only if nothing asked for server music since.
-- The 12 h are game time (ACE's own length: about 6.5 real minutes at normal speed, a game day is 12.96 min; a pause
-- stops the clock). Each strike and each end is logged with the game time, so a play test can check it from the log
-- (play test 2026-11-22, row 22c "The music did not end": the session ended about 6 game hours after the strike).
-- Switch (audio): user_settings mods.stonehearth.stonehearth_expanded_dynasty_gong = 1 (default 0 = off).
local GONG_URI = 'stonehearth_ace:scripts:transform:dynasty_gong'
local GONG_HOURS = 12              -- ACE's '12h' timer

-- the game clock as "hh:mm" (and the clock `hours` later), or '?' when the calendar cannot be read
local function game_clock(hours)
   local ok, date = pcall(function() return stonehearth.calendar:get_time_and_date() end)
   if not ok or type(date) ~= 'table' or type(date.hour) ~= 'number' or type(date.minute) ~= 'number' then
      return '?'
   end
   return string.format('%02d:%02d', (date.hour + (hours or 0)) % 24, date.minute)
end
local function fix_dynasty_gong()
   local ok, gong = pcall(radiant.mods.load_script, GONG_URI)
   if not ok or type(gong) ~= 'table' or not same_span(gong.transform, 'transform_dynasty_gong.lua', 3, 10) then
      return 'the dynasty gong script is not the ACE 0.9.6.21b one (transform_dynasty_gong.lua:3-10)'
   end
   local ok2, again = pcall(radiant.mods.load_script, GONG_URI)
   local shared = ok2 and again == gong
   if not is_on(switch('stonehearth_expanded_dynasty_gong', 1)) then
      return 'off (mods.stonehearth.stonehearth_expanded_dynasty_gong = 0; default 1); load_script shares the script table: ' .. tostring(shared)
   end
   if not shared then
      return 'radiant.mods.load_script returned a new table on the second call, so a patch would not reach transform_lib'
   end
   local seq = {}   -- player id -> server music requests so far (any source)
   radiant.events.listen(radiant, 'stonehearth:request_music_track', function(e)
         if type(e) == 'table' and e.player_id ~= nil then
            seq[e.player_id] = (seq[e.player_id] or 0) + 1
         end
      end)
   local n = { struck = 0, stopped = 0, kept = 0 }
   local ran = first_run('dynasty_gong')
   gong.transform = function(entity, options, finish_cb)
      ran()
      local player_id = entity:get_player_id()
      radiant.events.trigger(radiant, 'stonehearth:request_music_track', { player_id = player_id, track = 'dynasty' })
      local mine = seq[player_id]
      n.struck = n.struck + 1
      log(string.format('dynasty_gong: strike for %s at %s game time; the dynasty music ends %d game hours later, at ' ..
            '%s (about 6.5 min of unpaused normal speed) (%d strikes)', tostring(player_id), game_clock(), GONG_HOURS,
            game_clock(GONG_HOURS), n.struck))
      local stop_fn = function()
         if seq[player_id] ~= mine then
            n.kept = n.kept + 1
            log(string.format('dynasty_gong: 12 h after a strike for %s other music was asked for meanwhile, it keeps ' ..
                  'playing (%d times)', tostring(player_id), n.kept))
            return
         end
         n.stopped = n.stopped + 1
         radiant.events.trigger(radiant, 'stonehearth:request_music_track', { player_id = player_id, track = '' })
         log(string.format('dynasty_gong: 12 h after the strike for %s the dynasty music ends at %s game time, the ' ..
               'normal music plays again (%d times)', tostring(player_id), game_clock(), n.stopped))
      end
      stonehearth.calendar:set_timer('Dynasty_gong_stop', GONG_HOURS .. 'h', stop_fn)
   end
   stonehearth_expanded_ace._dynasty_gong_counts = n
end

-- PATCH 29 --------------------------------------------------------------------------------------------------------------
-- ACE's AceTownUpgradeEncounter:_start_music (ace_town_upgrade_encounter.lua:118-121) asks the server music for the
-- celebration's custom_music key (else 'celebration'). The client plays it only if the key is in the sound constants
-- (stock sound_service.lua:103-107; ACE mixes its keys into stock's file), otherwise it clears the server track and the
-- normal music goes on. ACE 0.9.6.21b's Firstbloom celebration (data/gm/campaigns/firstbloom/.../firstbloom_celebration.json)
-- names 'firstbloom_celebration', which neither file has, so that celebration has no music of its own; Frostfeast's and
-- Candledark's keys exist. Now a key the sound constants do not have falls back to ACE's own default, 'celebration' (the
-- town-tier celebration track). The missing keys are logged at load either way.
-- Switch (audio): user_settings mods.stonehearth.stonehearth_expanded_celebration_music = 1 (default 0 = off).
local CELEBRATION_KEYS = { 'firstbloom_celebration', 'frostfeast_celebration', 'candledark_celebration' }
local function fix_celebration_music()
   local TUE = radiant.mods.require('stonehearth.services.server.game_master.controllers.encounters.town_upgrade_encounter')
   if type(TUE) ~= 'table' or not same_span(TUE._start_music, 'ace_town_upgrade_encounter.lua', 118, 121) then
      return 'TownUpgradeEncounter._start_music is not the ACE 0.9.6.21b one (ace_town_upgrade_encounter.lua:118-121)'
   end
   local ok, constants = pcall(radiant.resources.load_json, 'stonehearth:data:sound_constants')
   local music = ok and type(constants) == 'table' and constants.music
   if type(music) ~= 'table' then
      return 'the sound constants are not readable'
   end
   local missing = {}
   for _, key in ipairs(CELEBRATION_KEYS) do
      if music[key] == nil then
         missing[#missing + 1] = key
      end
   end
   local missing_text = #missing > 0 and table.concat(missing, ', ') or 'none'
   if not is_on(switch('stonehearth_expanded_celebration_music', 1)) then
      return 'off (mods.stonehearth.stonehearth_expanded_celebration_music = 0; default 1); ACE celebration music keys missing from the ' ..
            'sound constants: ' .. missing_text
   end
   if music.celebration == nil then
      return 'the sound constants have no default celebration track'
   end
   local warned = {}
   TUE._start_music = function(self)
      local track = self._sv._info.custom_music or 'celebration'
      if music[track] == nil then
         if not warned[track] then
            warned[track] = true
            log('celebration_music: ' .. tostring(track) .. ' is not in the sound constants, the default celebration ' ..
                  'track plays instead')
         end
         track = 'celebration'
      end
      radiant.events.trigger(radiant, 'stonehearth:request_music_track', { player_id = self._sv.ctx.player_id, track = track })
   end
   log('celebration_music: on; ACE celebration music keys missing from the sound constants: ' .. missing_text)
end

-- PATCH 30 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_drop_all_once = 0) -----------------------------------------------------
-- Catalogue C12 (AOC list V-1058; docs\aoc_vanilla_bugs.md); read from the ACE file only. ACE's own drop_all
-- (ace_storage_component.lua:518-564, mixed into stock's StorageComponent) makes a list of the storage's items, takes
-- them out with remove_item (652-708), then hands the whole list to output_spawned_items (the town's default storage, or
-- spilled on the ground). remove_item ends in _on_contents_changed (270-299), and for a storage flagged for restocking
-- (a crate or chest the player ordered moved) that still holds items it starts drop_all once more. Taking out the first
-- item therefore starts a drop_all for the remaining n-1, whose first removal starts one for n-2, and so on: every one of
-- these calls outputs the list it made, n(n+1)/2 outputs for n items (528 for a full 32-slot crate) plus a reconsider each,
-- in one frame, while the outer calls' later removals find nothing left to take. With the switch on, the storage is
-- marked while its drop_all runs, and a drop_all asked for it in that time touches nothing and answers an empty list (no
-- caller reads that answer: _on_contents_changed ignores it). The first call then takes out and outputs every item once.
-- Its outputs were the last ones before too, so items end up where that call sends them; what is gone is the work and
-- the state the overlapping calls produced on the way (the default storage filling up with the same items, extra random
-- spill spots), which is why this waits for a play test. drop_all calls that do not overlap (undeploy, transform,
-- universal storage, buffs) run ACE's code as before.
local STORAGE_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_storage_component.lua'

local function fix_drop_all_once()
   local okc, mode = true, switch('stonehearth_expanded_drop_all_once', 1)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_drop_all_once = 0; default 1)'
   end
   local SC = radiant.mods.require('stonehearth.components.storage.storage_component')
   if type(SC) ~= 'table' then
      return 'StorageComponent not found'
   end
   if not same_span(SC.drop_all, STORAGE_ACE_FILE, 518, 564) or not same_span(SC._on_contents_changed, STORAGE_ACE_FILE, 270, 299)
         or not same_span(SC.remove_item, STORAGE_ACE_FILE, 652, 708) then
      return 'StorageComponent is not the ACE 0.9.6.21b one (ace_storage_component.lua:270-299, 518-564, 652-708)'
   end
   local ace_drop_all = SC.drop_all
   local n = { outer = 0, nested = 0 }
   stonehearth_expanded_ace._drop_all_once = n                           -- (offline test)
   local ran = first_run('drop_all_once')
   SC.drop_all = function(self, ...)
      if rawget(self, '_stonehearth_expanded_in_drop_all') then
         n.nested = n.nested + 1
         if n.nested == 1 or n.nested % 1000 == 0 then
            log(string.format('drop_all_once: a storage asked to drop all again while dropping all; skipped (%d nested calls in %d drops)',
                  n.nested, n.outer))
         end
         return {}
      end
      ran()
      n.outer = n.outer + 1
      self._stonehearth_expanded_in_drop_all = true
      local args, nargs = { ... }, select('#', ...)
      local ok, r = xpcall(function() return ace_drop_all(self, unpack(args, 1, nargs)) end, function(e)
            log('drop_all_once: error inside drop_all (raised again): ' .. debug.traceback(tostring(e), 2))
            return e
         end)
      self._stonehearth_expanded_in_drop_all = nil
      if not ok then
         error(r, 0)                         -- ACE's own error, raised again once the mark is cleared (traceback logged)
      end
      return r
   end
end

-- PATCH 31 (error path only) ---------------------------------------------------------------------------------------------
-- AOC list V-1147, catalogue E16 (our words; written from the ACE file only). ACE's re-embark
-- (AceGameCreationService:generate_citizens_for_reembark_command, ace_game_creation_service.lua:284-330) builds each
-- saved citizen with _apply_reembark_settings_to_citizen (332-462), straight from the re-embark file. A trait, an
-- equipment piece or a job in that file that came from a mod which is no longer installed raises inside that function
-- (Trait:create indexes the nil JSON, trait.lua:31-35; create_entity / get_component_data / promote_to raise for an
-- undefined alias), so the command never answers and the embark roster stays empty / hangs. Now, before ACE's function
-- runs, every trait uri (array or map form), equipment uri, current_job and job_levels key that neither resolves
-- (radiant.resources.convert_to_canonical_path) nor loads (quiet load_json) is left out of a copy of that citizen's spec,
-- with one log line per uri; the citizen is then made by ACE's code without them (no such trait, no such piece). A
-- current_job left out is replaced by the player's default base job (stonehearth.player:get_default_base_job, the
-- worker job a fresh citizen has): ACE promotes the citizen through every job_levels entry first and to current_job
-- last, so without a replacement the citizen would keep whichever job_levels entry pairs() visited last. If the base job
-- cannot be read, current_job is left out. A spec without such a uri goes to ACE unchanged (each uri checked once per
-- session).
local GAME_CREATION_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_game_creation_service.lua'

local function fix_reembark_missing_mod()
   local GCS = radiant.mods.require('stonehearth.services.server.game_creation.game_creation_service')
   if type(GCS) ~= 'table' then
      return 'GameCreationService not found'
   end
   if not same_span(GCS._apply_reembark_settings_to_citizen, GAME_CREATION_ACE_FILE, 332, 462, 397, 541)
         or not same_span(GCS.generate_citizens_for_reembark_command, GAME_CREATION_ACE_FILE, 284, 330, 342, 395) then
      return 'the re-embark functions are not the ACE 0.9.6.21b ones or the 0.9.6.22 ones (ace_game_creation_service.lua:284-330, 332-462 / 342-395, 397-541)'
   end
   local res = radiant.resources
   if type(res) ~= 'table' or type(res.convert_to_canonical_path) ~= 'function' or type(res.load_json) ~= 'function' then
      return 'radiant.resources lookups not found'
   end
   local known = {}                                              -- uri -> true (defined) / false (missing)
   local n = { specs = 0, left_out = 0 }
   stonehearth_expanded_ace._reembark_missing_mod = n            -- (offline test)
   local function defined(uri, what, name)
      if type(uri) ~= 'string' then
         return true                                             -- not ours to judge: ACE decides
      end
      local k = known[uri]
      if k == nil then
         local ok, path = pcall(res.convert_to_canonical_path, uri)
         k = ok and path ~= nil
         if not k then
            local okj, json = pcall(res.load_json, uri, true, false)
            k = okj and json ~= nil
         end
         known[uri] = k
         if not k then
            log(string.format('reembark_missing_mod: %s %s of re-embarked citizen %s is not defined by any installed mod; left out',
                  what, uri, tostring(name)))
         end
      end
      if not k then
         n.left_out = n.left_out + 1
      end
      return k
   end
   -- a copy of spec without the undefined uris, or nil when every uri is defined
   local function cleaned(spec, player_id)
      local name = spec.name
      local changed = {}
      local traits = spec.traits
      if type(traits) == 'table' and next(traits) ~= nil then
         local copy, drop = {}, false
         if #traits > 0 then                                     -- array form, as ACE tells them apart (:363)
            for _, uri in ipairs(traits) do
               if defined(uri, 'trait', name) then copy[#copy + 1] = uri else drop = true end
            end
         else
            for uri, args in pairs(traits) do
               if defined(uri, 'trait', name) then copy[uri] = args else drop = true end
            end
         end
         if drop then changed.traits = copy end
      end
      local equipment = spec.equipment
      if type(equipment) == 'table' then
         local copy, drop = {}, false
         for _, e in ipairs(equipment) do
            local uri = type(e) == 'table' and e.uri or e
            if defined(uri, 'equipment', name) then copy[#copy + 1] = e else drop = true end
         end
         if drop then changed.equipment = copy end
      end
      if spec.current_job ~= nil and not defined(spec.current_job, 'job', name) then
         -- the job a fresh citizen has; ACE promotes to current_job after the job_levels entries, so it ends up there
         local okb, base = pcall(function() return stonehearth.player:get_default_base_job(player_id) end)
         if okb and type(base) == 'string' and defined(base, 'base job', name) then
            changed.current_job = base
         else
            changed.current_job = false                          -- (false = remove)
         end
      end
      local levels = spec.job_levels
      if type(levels) == 'table' then
         local copy, drop = {}, false
         for uri, level in pairs(levels) do
            if defined(uri, 'job', name) then copy[uri] = level else drop = true end
         end
         if drop then changed.job_levels = copy end
      end
      if next(changed) == nil then
         return nil
      end
      local out = {}
      for k, v in pairs(spec) do out[k] = v end
      for k, v in pairs(changed) do
         if v == false then out[k] = nil else out[k] = v end
      end
      return out
   end
   local ace_apply = GCS._apply_reembark_settings_to_citizen
   local ran = first_run('reembark_missing_mod')
   GCS._apply_reembark_settings_to_citizen = function(self, session, kingdom, citizen, citizen_spec)
      ran()
      if type(citizen_spec) == 'table' then
         local copy = cleaned(citizen_spec, session and session.player_id)
         if copy then
            n.specs = n.specs + 1
            citizen_spec = copy
         end
      end
      return ace_apply(self, session, kingdom, citizen, citizen_spec)
   end
end

-- PATCH 32 (error path only) ---------------------------------------------------------------------------------------------
-- AOC list V-1188, catalogue E16 (our words; written from the ACE file only). ACE's promotion tree
-- (ui/game/promotion_tree/promotion_tree.js:541) asks the server for the job index with the citizen it shows;
-- AcePlayerService:get_job_index (ace_player_service.lua:48-52) calls entity:get_component on whatever arrives. A value
-- that is not a live entity (a destroyed citizen, or a non-entity value from the window) raises, the JS only logs "error
-- getting job index", and the promotion window stays empty. Now such a value is treated as no entity: the answer is the
-- player's own job index, exactly what ACE answers when no entity is passed (the stock call passes none). A live entity
-- takes ACE's code unchanged.
local PLAYER_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_player_service.lua'

local function fix_job_index_not_entity()
   local PS = radiant.mods.require('stonehearth.services.server.player.player_service')
   if type(PS) ~= 'table' then
      return 'PlayerService not found'
   end
   if not same_span(PS.get_job_index, PLAYER_ACE_FILE, 48, 52) then
      return 'get_job_index is not the ACE 0.9.6.21b one (ace_player_service.lua:48-52)'
   end
   local Entity = _radiant and _radiant.om and _radiant.om.Entity
   if Entity == nil or type(radiant.util.is_a) ~= 'function' then
      return 'the entity type check is not available'
   end
   local ace_get = PS.get_job_index
   local n = 0
   PS.get_job_index = function(self, session, response, entity)
      if entity ~= nil and not (radiant.util.is_a(entity, Entity) and entity:is_valid()) then
         n = n + 1
         stonehearth_expanded_ace._job_index_not_entity = n               -- (offline test)
         if n == 1 or n % 100 == 0 then
            log(string.format('job_index_not_entity: the job index was asked for %s, which is not a live entity; answered with the player\'s own index (%d times)',
                  type(entity), n))
         end
         entity = nil
      end
      return ace_get(self, session, response, entity)
   end
end

-- PATCH 33 (error path only) ---------------------------------------------------------------------------------------------
-- AOC list V-1148, catalogue E16 (our words; written from the ACE file only). ACE's collect_ingredient.lua (an override
-- of the stock action) CollectIngredient:_stop_searching (54-68), the handler of the crafter's "stop looking for
-- ingredients" timeout, reads self._entity:get_component('stonehearth:conversation'):get_target() without a check. A
-- crafter without a conversation component (modded or non-hearthling crafters) raised in that async handler, so the stuck
-- order was never reset and the crafter kept looking. Now a crafter without the component counts as not talking (no
-- conversation target), which is what the check is for; with the component, ACE's code runs unchanged.
local COLLECT_ACE_FILE = 'stonehearth_ace/ai/actions/collect_ingredient.lua'

local function fix_ingredient_no_conversation()
   local CI
   local ok, obj = pcall(radiant.mods.load_script, 'stonehearth/ai/actions/collect_ingredient.lua')
   if ok and type(obj) == 'table' then
      CI = type(obj._base_action) == 'table' and obj._base_action or obj
   end
   if type(CI) ~= 'table' then
      return 'CollectIngredient not found'
   end
   if not same_span(CI._stop_searching, COLLECT_ACE_FILE, 54, 68) then
      return 'CollectIngredient is not the ACE 0.9.6.21b one (collect_ingredient.lua:54-68)'
   end
   local ace_stop = CI._stop_searching
   local n = 0
   CI._stop_searching = function(self, ingredient)
      local conversation = self._entity:get_component('stonehearth:conversation')
      if conversation ~= nil then
         return ace_stop(self, ingredient)                     -- ACE's code, unchanged
      end
      n = n + 1
      stonehearth_expanded_ace._ingredient_no_conversation = n            -- (offline test)
      if n == 1 or n % 100 == 0 then
         log(string.format('ingredient_no_conversation: crafter %s has no conversation component; counted as not talking (%d times)',
               tostring(self._entity), n))
      end
      -- ACE's _stop_searching (collect_ingredient.lua:54-68) with no conversation target; its file-local root_entity is
      -- radiant.entities.get_root_entity(), taken here when the handler runs
      local parent = radiant.entities.get_parent(self._entity)
      if parent == radiant.entities.get_root_entity() then
         radiant.events.trigger_async(self._entity, 'stonehearth:entity:stopped_looking_for_ingredients', {ingredient = ingredient})
         radiant.events.trigger_async(self._entity, 'stonehearth:stop_missing_ingredient_timer', {ingredient = ingredient})
         self._ai:clear_think_output()
      end
   end
end

-- PATCH 34 (GAMEPLAY: restores the intended mining loop; on by default, off: mods.stonehearth.stonehearth_expanded_miner_near_ladder = 0) ------------
-- AOC list V-979, catalogue F7 (our words; written from the ACE file only). ACE's DigAdjacent:_move_to_next_available_block
-- (ace_dig_adjacent_action.lua:93-150) runs when a miner has no block left in reach. Before walking on, it takes the
-- zone's closest unfinished ladder (mining_zone get_closest_ladder_handle, no distance limit) and runs
-- stonehearth:build_ladder_adjacent at once, without walking there. Stock BuildLadderAdjacent:run
-- (build_ladder_adjacent_action.lua:44-57) aborts with "Not adjacent to ladder" unless the worker stands at or next to the
-- ladder's base or top, and that abort ends the whole dig action: in a zone with an unfinished ladder (tall mines) the
-- miner drops the dig each time it runs out of blocks at its spot, instead of walking to the next block. With the switch
-- on, the ladder is built from here only when the miner stands where the build action would accept it (the same
-- adjacency test); otherwise it walks on to the next block as ACE does next (the far ladder is left to the ladder
-- builders and to a later pass that does stand next to it). Everything else is ACE's function line for line. The
-- adjacency test is a copy of stock BuildLadderAdjacent:run's, so the patch also checks that stock's run is the one in
-- force (ACE 0.9.6.21b lists a mixin for it but ships none: its log says INVALID), directly or under stonehearth_expanded_bugfix's
-- ladder_worker_unplaced guard. A line once per real-time minute while it acts counts what it changed.
local DIG_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_dig_adjacent_action.lua'
local BUILD_LADDER_FILE = 'stonehearth/ai/actions/build_ladder_adjacent_action.lua'

local function fix_miner_near_ladder()
   local okc, mode = true, switch('stonehearth_expanded_miner_near_ladder', 1)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_miner_near_ladder = 0; default 1)'
   end
   local DA = radiant.mods.require('stonehearth.ai.actions.mining.dig_adjacent_action')
   if type(DA) ~= 'table' then
      return 'DigAdjacent not found'
   end
   if not same_span(DA._move_to_next_available_block, DIG_ACE_FILE, 93, 150, 101, 158) then
      return '_move_to_next_available_block is not the ACE 0.9.6.21b one or the 0.9.6.22 one (ace_dig_adjacent_action.lua:93-150 / 101-158)'
   end
   local okb, BLA = pcall(radiant.mods.load_script, BUILD_LADDER_FILE)
   local live_run = okb and type(BLA) == 'table' and BLA.run or nil
   local bugfix = rawget(_G, 'stonehearth_expanded_bugfix')
   local guarded = type(bugfix) == 'table' and type(bugfix._ladder_guarded) == 'table' and bugfix._ladder_guarded[live_run]
   if not same_span(guarded or live_run, BUILD_LADDER_FILE, 29, 76) then
      return 'BuildLadderAdjacent:run in force is not the stock one (' .. BUILD_LADDER_FILE .. ':29-76), whose adjacency test this copies'
   end
   local n = { built_here = 0, skipped_far = 0 }
   stonehearth_expanded_ace._miner_near_ladder = n                          -- (offline test)
   local ran = first_run('miner_near_ladder')
   local report = every_minute('miner_near_ladder', function()
      return string.format('a miner out of blocks built the zone ladder from beside it %d times; skipped a far ladder and walked on %d times (ACE: the dig aborted)',
            n.built_here, n.skipped_far)
   end)
   -- the build action's own test (stock build_ladder_adjacent_action.lua:44-57): at or next to the base or the top
   local function at_ladder(builder, location)
      local ladder = builder:get_ladder()
      local lc = ladder and ladder:is_valid() and ladder:get_component('stonehearth:ladder')
      if not lc then
         return false
      end
      local base, top = lc:get_base(), lc:get_top()
      return (base ~= nil and (location:is_adjacent_to(base) or location == base))
          or (top ~= nil and (location:is_adjacent_to(top) or location == top))
   end
   DA._move_to_next_available_block = function(self, ai, entity, mining_zone, current_adjacent_location, harvest_range)
      ran()
      if not mining_zone:is_valid() then
         return nil, nil
      end

      local worker_location = radiant.entities.get_world_grid_location(entity)
      if not worker_location then  --  The entity is not in world (e.g. suspended)
         return nil, nil
      end
      local next_block, next_adjacent_location, reserved_region_for_block

      -- check to see if there are more reachable blocks from our current_adjacent_location
      next_block, reserved_region_for_block = stonehearth.mining:get_block_to_mine(current_adjacent_location, mining_zone)
      if self:_is_eligible_block(next_block, worker_location) then
         next_adjacent_location = current_adjacent_location
         self:_reserve_blocks(reserved_region_for_block, mining_zone)
         return next_block, next_adjacent_location
      end

      -- check for ladder before checking for pathable block
      local mining_zone_component = mining_zone:get_component('stonehearth:mining_zone')
      local ladder_handle = mining_zone_component:get_closest_ladder_handle(worker_location)
      local builder = ladder_handle and ladder_handle:get_builder()
      if builder then
         if at_ladder(builder, worker_location) then                  -- [stonehearth_expanded] ACE: always, from anywhere
            n.built_here = n.built_here + 1
            report()
            local proxy = builder:get_ladder_proxy()
            ai:execute('stonehearth:build_ladder_adjacent', {
               ladder_builder_entity = proxy,
            })
         else
            n.skipped_far = n.skipped_far + 1
            report()
         end
      end

      -- no more work at current_adjacent_location, move to another
      local path = entity:get_component('stonehearth:pathfinder')
                              :find_path_to_entity_sync('find another block to mine', mining_zone, 8)

      if not path then
         return nil, nil
      end

      next_adjacent_location = path:get_finish_point()
      next_block, reserved_region_for_block = stonehearth.mining:get_block_to_mine(next_adjacent_location, mining_zone)
      if not next_block then
         return nil, nil
      end

      -- reserve the block and any supporting blocks before yielding
      self:_reserve_blocks(reserved_region_for_block, mining_zone)

      ai:execute('stonehearth:follow_path', {
         path = path,
         stop_distance = harvest_range,
      })

      return next_block, next_adjacent_location
   end
   log('miner_near_ladder: on (a miner builds a mining ladder only when standing at it)')
end

-- PATCH 35 (GAMEPLAY: restores the intended unload; on by default, off: mods.stonehearth.stonehearth_expanded_backpack_unload_wait = 0, or seconds) ----
-- AOC list V-838, catalogue C5 (our words; written from the ACE file only). ACE's fill_storage_from_backpack_action.lua (an
-- override of the stock action, same loop) unloads a backpack into a storage with a loop "empty backpack" whose
-- break_timeout is 2000 ms (:23-29): stock loop_action.lua gives every iteration after the first that long, real time, to
-- finish planning (pick the next item from the backpack, plan the walk and the drop into the storage), and when the timer
-- fires it keeps only the iterations already planned (_create_think_timer 277-287). Under load, or for a storage a few
-- steps away, planning one more item takes longer than that (and the real-time timer is cut to whole seconds, catalogue
-- A15, so it is 1-2 s), so the hauler puts one or two items in and the rest is dropped on the ground next to it at the end
-- of the errand. With the switch on, this one loop gets 5 s (or the number of seconds given); the loop still ends at once
-- when the backpack is empty (its break condition), or when no item left in it fits the storage (its filter; 1.1 item
-- 19: leftovers of the bugfix's backpack_to_storage), so only an iteration that is still planning waits longer. Not more
-- than 5 s by default: ACE gives a whole restock errand 30 s of GAME time to start (execute_restock_errand_action.lua:108,
-- MAX_CONSIDER_DURATION_MS), which is 7.5 s of real time at 4x, and an errand that runs out of it is marked failed and its
-- item kept off the restock list for 5-10 game minutes; a longer wait at high speed would turn a partial unload into a
-- failed errand. Side effects to watch: when no item can be planned at all (the storage refuses the items, is full or
-- unreachable), the loop waits the whole time before the errand goes on, and the hauler holds the errand meanwhile. The
-- patch counts restock errand failures (ACE does not log mark_errand_failed) and writes a counter line at most once per
-- real-time minute, so the play test can compare the counts with the switch off. Used by ACE's restock errand and
-- input-bin fill. Version check: the loop's break condition must be ACE's function (span 26-28) and the loop ACE's
-- ("empty backpack", 2000 ms); stock's own file has the same values.
local FILL_ACE_FILE = 'stonehearth_ace/ai/actions/fill_storage_from_backpack_action.lua'

local function fix_backpack_unload_wait()
   local okc, mode = true, switch('stonehearth_expanded_backpack_unload_wait', 1, nil, at_least(0))
   mode = okc and tonumber(mode) or 0
   if mode <= 0 then
      return 'off (mods.stonehearth.stonehearth_expanded_backpack_unload_wait = 0; default 1, or the wait in seconds)'
   end
   local wait_ms = (mode > 1 and mode or 5) * 1000
   local ok, factory = pcall(radiant.mods.load_script, 'stonehearth/ai/actions/fill_storage_from_backpack_action.lua')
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
         or not same_span(params.break_condition, FILL_ACE_FILE, 26, 28) then
      return 'the backpack unload loop is not the ACE 0.9.6.21b one (' .. FILL_ACE_FILE .. ':26-28, "empty backpack", break_timeout 2000)'
   end
   local n = { checks = 0, errand_failures = 0, none_fit = 0 }
   stonehearth_expanded_ace._backpack_unload_wait = n                    -- (offline test)
   local ran = first_run('backpack_unload_wait')
   local report = every_minute('backpack_unload_wait', function()
      return string.format('%d backpack unload steps planned with the longer wait so far (%d loops ended at once: no item left in the backpack fits that storage); %d restock errands failed (timed out) meanwhile (compare with the switch off)',
            n.checks, n.none_fit, n.errand_failures)
   end)
   -- The loop also ends when no item still in the think-time backpack passes the step's filter. Exact: the next
   -- iteration's pickup_item_type_from_backpack think (stock 34-52; ACE's monkey patch changes only its run) would find
   -- none, and the loop would only wait out its break_timeout and keep the same iterations. Items the storage does not
   -- take (stonehearth_expanded_bugfix backpack_to_storage's leftovers) would otherwise hold every restock errand's unload
   -- for the whole wait (1.1 item 19 review). The filter comes in the loop's own arguments: an ARGS placeholder,
   -- replaced from the action's arguments at every loop start (stock loop_action.lua 153).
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
   local ace_condition = params.break_condition
   params.break_condition = function(ai, entity, args)
      ran()
      n.checks = n.checks + 1
      return ace_condition(ai, entity, args) or none_fit(ai, args)
   end
   params.break_timeout = wait_ms
   -- count restock errand failures (only counted: the call goes on to whatever mark_errand_failed is in force). Not with
   -- AOC: AOC's own fixes of mark_errand_failed (V-831, V-835, V-1143, V-1305) check that it is ACE's function and skip
   -- when this counting wrapper got there first, for a count only (aoc-best-of, docs\aoc_best_of.md)
   local RD = rawget(_G, 'aoc') == nil and radiant.mods.require('stonehearth.services.server.inventory.restock_director')
   if type(RD) == 'table' and type(RD.mark_errand_failed) == 'function' then
      local inner_mark = RD.mark_errand_failed
      RD.mark_errand_failed = function(self, ...)
         n.errand_failures = n.errand_failures + 1
         report()
         return inner_mark(self, ...)
      end
   end
   log(string.format('backpack_unload_wait: on (each item of a backpack unload may take %d s to plan, ACE: 2 s; the loop ends at once when no backpack item fits the storage%s; restock errand failures counted)',
         wait_ms / 1000, params[FILTER] == nil and ' - NOT: no ARGS placeholder' or ''))
end

-- PATCH 36 (GAMEPLAY: delivered material is not lost; on by default, off: mods.stonehearth.stonehearth_expanded_building_leftovers = 0) ---------------
-- AOC list V-908, catalogue F5 (our words; written from the ACE files only). ACE banks the material haulers deliver to a
-- building: ai/actions/fabrication/drop_off_building_material.lua adds the carried item's stacks to the building's
-- _sv._banked_resources[material].count (AceBuilding:try_bank_resource, ace_building.lua:180-224) and then, after the
-- put-down effect, destroys the item; building spends from that count (spend_banked_resource). A material stops being
-- banked once its cost is covered, so the last item delivered usually overshoots (the default items hold 60 stacks for
-- wood and stone, 120 for thatch and clay bricks), and estimate slack adds to it. When the building is finished, ACE's
-- _on_plan_complete (347-359) sets the bank to {} and destroys the delivery area: that remainder is gone. ACE's own cancel
-- path does give leftovers back (ace_building_destruction_job.lua:7-49: default resource items spilled at the delivery
-- area). With the switch on, just before ACE's _on_plan_complete runs, each material with a positive count is noted
-- together with the delivery area, and after it runs that count is spilled there the same way as items of the
-- material's default resource: full items, and the rest as one item holding exactly the stacks left (set_stacks), so
-- never more than the bank says. Counts of 0 or below (spent more than banked, which ACE allows) give nothing; a
-- material without a default resource gives nothing. If making or spilling the items fails part-way, the items not yet
-- spilled are destroyed (no stray entities). Known limit: a drop-off interrupted during its put-down effect leaves the
-- carried item alive although its stacks are already banked (ACE's own double count); such stacks are given back too.
-- Everything else is ACE's function. (try_bank_resource is not span-checked here: PATCH 6 wraps it, and this patch only
-- reads the bank's counts.)
local BUILDING_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_building.lua'

-- Building Expansion (the user's mod cy_build_expansion, Workshop 3766836432; user 2026-12-06: players get it from the
-- Workshop) wraps _on_plan_complete twice on the same 'stonehearth_ace:server:required_loaded' event as this apply: its
-- edit pass (scripts/cy_building_edit_server.lua) and its shell-first pass (scripts/cy_shell_first_server.lua), each
-- calling the function it found first, i.e. ACE's. The listeners' order changes from boot to boot. When this apply runs
-- first, the mod's wrappers go over this one (nothing to do). When the mod's ran first, its wrapper holds the slot and
-- the span check below would stand this fix down for that boot, so delivered material was lost again; such a slot is
-- accepted (only the defining file's path is read, as aoc_holds does). ACE's file is still pinned through
-- get_resource_delivery_entity (same file). The mod's edit pass also spends from ACE's bank, so edits get their
-- leftovers back too. (The helper is local to the fix: the main chunk may hold at most 200 locals.)
local function fix_building_leftovers()
   local okc, mode = true, switch('stonehearth_expanded_building_leftovers', 1)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_building_leftovers = 0; default 1)'
   end
   local B = radiant.mods.require('stonehearth.components.building2.building')
   if type(B) ~= 'table' then
      return 'Building not found'
   end
   local function cy_build_holds(fn)
      if type(fn) ~= 'function' or not debug or not debug.getinfo then
         return false
      end
      local info = debug.getinfo(fn, 'S')
      if info == nil or type(info.source) ~= 'string' then
         return false
      end
      local source = info.source:gsub('\\', '/')
      for _, file in ipairs({ 'cy_build_expansion/scripts/cy_shell_first_server.lua', 'cy_build_expansion/scripts/cy_building_edit_server.lua' }) do
         if source:find(file, 1, true) then
            return true
         end
      end
      return false
   end
   local over_cy_build = cy_build_holds(B._on_plan_complete)
   if not (same_span(B._on_plan_complete, BUILDING_ACE_FILE, 347, 359) or over_cy_build)
         or not same_span(B.get_resource_delivery_entity, BUILDING_ACE_FILE, 92, 94) then
      return 'Building is not the ACE 0.9.6.21b one (ace_building.lua:92-94, 347-359)'
   end
   local ace_complete = B._on_plan_complete
   local n = { buildings = 0, items = 0, stacks = 0 }
   stonehearth_expanded_ace._building_leftovers = n                      -- (offline test)
   -- what is left, and where to put it (as ace_building_destruction_job.lua:13-21)
   local function note(self)
      local banked = self._sv._banked_resources
      if type(banked) ~= 'table' then
         return nil
      end
      local left = {}
      for material, resource in pairs(banked) do
         if type(resource) == 'table' and type(resource.count) == 'number' and resource.count > 0 then
            left[material] = resource.count
         end
      end
      if next(left) == nil then
         return nil
      end
      local delivery = self:get_resource_delivery_entity()
      if not delivery or not delivery:is_valid() then
         return nil
      end
      local region = delivery:get_component('destination'):get_region():get()
      local bounds = region:get_bounds()
      local location = radiant.terrain.get_standable_point(bounds:get_centroid())
      local radius = math.ceil(math.min(bounds.max.x - bounds.min.x, bounds.max.z - bounds.min.z) / 3)
      return { left = left, location = location, radius = radius, player_id = radiant.entities.get_player_id(self._entity) }
   end
   local function make_items(plan, items)
      local count, stacks_total = 0, 0
      for material, num in pairs(plan.left) do
         local resource_data = stonehearth.constants.resources[material]
         local uri = resource_data and resource_data.default_resource
         while uri and num > 0 do
            local item = radiant.entities.create_entity(uri, { owner = plan.player_id })
            items[item:get_id()] = item
            count = count + 1
            local stacks_comp = item:get_component('stonehearth:stacks')
            local full = stacks_comp and stacks_comp:get_stacks() or 1
            if full > num then
               stacks_comp:set_stacks(num)                       -- the rest, exactly
               full = num
            end
            num = num - full
            stacks_total = stacks_total + full
         end
      end
      return count, stacks_total
   end
   local function give_back(self, plan)
      local items = {}
      local okm, count, stacks_total = pcall(make_items, plan, items)
      if okm and count > 0 then
         okm = (pcall(radiant.entities.output_spawned_items, items, plan.location, 0, plan.radius, { spill_fail_items = true }))
      end
      if not okm then
         for _, item in pairs(items) do                          -- nothing half-made stays around
            if item:is_valid() and radiant.entities.get_world_grid_location(item) == nil then
               radiant.entities.destroy_entity(item)
            end
         end
         log('building_leftovers: could not drop the leftovers of ' .. tostring(self._entity) .. '; the items made so far were removed')
         return
      end
      if count > 0 then
         n.buildings, n.items, n.stacks = n.buildings + 1, n.items + count, n.stacks + stacks_total
         log(string.format('building_leftovers: %s finished with %d stacks of unused delivered material; dropped at its delivery area as %d item(s) (%d buildings, %d items so far)',
               tostring(self._entity), stacks_total, count, n.buildings, n.items))
      end
   end
   B._on_plan_complete = function(self)
      -- AOC's V-908 (the same bug) records each delivery in try_bank_resource and gives the surplus back at plan
      -- completion itself; when its try_bank_resource is in force (PATCH 6 off), AOC's wrapper may sit over this one,
      -- and both would give the same stacks back: then only AOC's does (aoc-best-of); PATCH 6's writer wrapper may sit
      -- over AOC's (aoc-best-of-3: it goes over V-908 when AOC loaded first), so the function under it counts too
      local bank = B.try_bank_resource
      local cw, cu = stonehearth_expanded_ace._building_cost_writers, stonehearth_expanded_ace._building_cost_under
      if cw and bank ~= nil and bank == cw.try_bank_resource then
         bank = cu and cu.try_bank_resource
      end
      if aoc_holds(bank, 'v908_bankreturn.lua') then
         return ace_complete(self)
      end
      local okn, plan = pcall(note, self)
      if not okn then
         log('building_leftovers: could not read the leftovers (nothing dropped): ' .. tostring(plan))
         plan = nil
      end
      ace_complete(self)
      if plan then
         local okg, err = pcall(give_back, self, plan)
         if not okg then
            log('building_leftovers: could not drop the leftovers: ' .. tostring(err))
         end
      end
   end
   log('building_leftovers: on (unused delivered building material is dropped when the building is finished'
         .. (over_cy_build and '; over Building Expansion\'s plan completion, which calls ACE\'s)' or ')'))
end

-- PATCH 37 (GAMEPLAY, rare: a finished search stops adding items; on by default, off: mods.stonehearth.stonehearth_expanded_nearby_search_early_finish = 0)
-- Our own finding while checking catalogue C11 (AOC list V-878: its script error is in stock get_nearby_items_action.lua
-- and is NOT fixed here); written from ACE's and the stock files only; stock games: stonehearth_expanded_bugfix
-- nearby_search_early_finish. ACE's nearby_item_search.lua (the restock director's search for extra items next to the one
-- it restocks) can end its search and still start or keep work for it:
--  - the source's own storage: _exhausted_ground_item_finder (39-73) looks into the source itself first (66-68); when that
--    fills the results, _done_searching (114-132) runs, and the storage search (70) is started anyway, for a search that
--    is over. Until it runs out, each storage it finds can append an item to the result list the director already used
--    (an errand's extra items: no storage space reserved, not marked as covered), and only then is it destroyed
--  - a source out of the world: _search (75-92) calls the exhausted callback at once (77-81), the whole search ends inside
--    __init (7-33), and __init then still starts its 30-minute timeout
-- With the switch on, a search that has ended (done or destroyed) starts no further item search, and the timeout of a
-- search that ended in its constructor is removed. The director gets the same results at the same time; only the late
-- additions are gone. Also guarded, though the engine never does it (item_finder:start() only schedules its work): an
-- item search that would answer while _search adds its callbacks and end the search there is destroyed at once (its
-- count stays 0 in game). Counted (one line per real-time minute at most). PATCH 5 wraps __init and _add_result; this
-- wraps PATCH 5's __init.
local NEARBY_ACE_FILE = 'stonehearth_ace/services/server/inventory/nearby_item_search.lua'

local function fix_nearby_search_early_finish()
   if tonumber(switch('stonehearth_expanded_nearby_search_early_finish', 1)) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_nearby_search_early_finish = 0; default 1)'
   end
   local NIS = radiant.mods.require('stonehearth.services.server.inventory.nearby_item_search')
   if type(NIS) ~= 'table' then
      return 'NearbyItemSearch not found'
   end
   local init_ok = same_span(NIS.__init, NEARBY_ACE_FILE, 7, 33)
         or (RESTOCK_SYNC.patched and NIS.__init == RESTOCK_SYNC.nis_init)
   if not init_ok or not same_span(NIS.destroy, NEARBY_ACE_FILE, 35, 37)
         or not same_span(NIS._exhausted_ground_item_finder, NEARBY_ACE_FILE, 39, 73)
         or not same_span(NIS._search, NEARBY_ACE_FILE, 75, 92)
         or not same_span(NIS._done_searching, NEARBY_ACE_FILE, 114, 132)
         or not same_span(NIS._cleanup, NEARBY_ACE_FILE, 134, 147) then
      return 'NearbyItemSearch is not the ACE 0.9.6.21b one (nearby_item_search.lua:7-92, 114-147; or PATCH 5\'s __init)'
   end
   local ace_init, ace_destroy, ace_search, ace_done = NIS.__init, NIS.destroy, NIS._search, NIS._done_searching
   local n = { searches = 0, late = 0, skipped = 0, timers = 0 }
   stonehearth_expanded_ace._nearby_search_early_finish = n              -- (offline test)
   local ran = first_run('nearby_search_early_finish')
   local report = every_minute('nearby_search_early_finish', function()
      return string.format('%d nearby-item searches so far; item searches for a search that had already ended: %d destroyed at once, %d not started; %d timeouts removed',
            n.searches, n.late, n.skipped, n.timers)
   end)
   NIS._done_searching = function(self)
      self._stonehearth_expanded_ended = true
      return ace_done(self)
   end
   NIS.destroy = function(self)
      self._stonehearth_expanded_ended = true
      return ace_destroy(self)
   end
   NIS._search = function(self, src_entity, filter_fn, found_cb, exhausted_cb)
      if self._stonehearth_expanded_ended then
         if radiant.entities.get_world_location(src_entity) then
            n.skipped = n.skipped + 1       -- over already: ACE would start one more item search for it
            ran()
            report()
         end                                -- (out of the world: ACE calls exhausted_cb, which does nothing now)
         return nil
      end
      local search = ace_search(self, src_entity, filter_fn, found_cb, exhausted_cb)
      if search ~= nil and self._stonehearth_expanded_ended then
         n.late = n.late + 1                -- it ended the search while its callbacks were being added (not seen in game)
         ran()
         report()
         search:destroy()
         return nil
      end
      return search
   end
   NIS.__init = function(self, ...)
      n.searches = n.searches + 1
      ace_init(self, ...)
      if self._stonehearth_expanded_ended and self._timeout_timer ~= nil then
         n.timers = n.timers + 1            -- ACE started the timeout after the search had ended
         ran()
         report()
         self._timeout_timer:destroy()
         self._timeout_timer = nil
      end
   end
   log('nearby_search_early_finish: on (a nearby-item search that has ended keeps no item search or timeout running)')
end

-- PATCH 38 (GAMEPLAY change; opt-in, play test) --------------------------------------------------------------------------
-- Play-test note 29 ("archers with crossbows don't obey targeting commands"), measured in game (docs\chase_and_orders.md,
-- run 20261121_081755: 1 of 17 crossbow shots at the ordered goblin). A player's attack order is a once-task
-- attack_after_cooldown_ignoring_threats (0.45) in combat_unit_control; the unit's own target is ACE's find-target
-- observer's attack_after_cooldown task (0.33). Both chains end their 1 s global recovery wait in the same tick, and the
-- own chain's callback comes first: it runs and restarts the crossbow's own 2.5 s attack cooldown, so the ordered chain
-- finds no free attack and never becomes ready to preempt. A bow's attacks have no own cooldown, so there the ordered
-- chain is ready in that tick and wins by priority.
-- With mods.stonehearth.stonehearth_expanded_follow_attack_order = 1, while a unit has an active player attack-entity order (its
-- individual command, or its party's when it has no individual command; combat_server_commands' current commands) on a
-- valid hostile target in the world, ACE's find-target observer takes that target as its own: _find_target returns it
-- with a nil score, the "mandatory target" path ACE already uses for a retaliation target, so the 2x switch test is
-- skipped. Both chains then shoot the ordered enemy, whichever wins the tick; kite and idle face it. Passive stance is
-- left alone (no own target). The observer re-checks when an order is issued (_issue_move_event), and while it follows
-- an order it checks once a game second whether the order is still there: when it ends (cancelled, replaced,
-- completed), normal target choice resumes at once (a dead target already re-checks through ACE's aggro table). An
-- ordered target wins over PATCH 23's out-of-sight drop: the order is the player's choice. Ranged shots by units under
-- a followed order are counted (ordered target vs others), one log line a minute at most.
-- stonehearth_expanded_bugfix party_spot_fallback wraps _issue_move_event too (a party member's move order to the party's
-- own spot when its formation spot is not connected to it). The two applies follow different required_loaded events, so
-- either may come first; until 2026-12-04 each wanted stock's function in the slot and the second stood down (in the game
-- log of an ACE save: follow_attack_order NOT applied, the archer fix off). Now they stack in either order: the first of
-- ours records stock's function and its own wrapper on the class (CombatServerCommandsService.
-- _stonehearth_expanded_issue_move_event = { stock = fn, ours = { [wrapper] = name } }), each checks the recorded stock
-- function (else the slot) by its span and that the slot holds it or one of our recorded wrappers (anything else: stands
-- down), then calls what was in the slot: stock <- first <- second. Each works alone (this mod off, or no ACE).
local CSCS_FILE = 'stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua'
local ISSUE_MOVE_SHARED = '_stonehearth_expanded_issue_move_event'   -- (the same key in stonehearth_expanded_bugfix party_spot_fallback)
local FOLLOW_CHECK_MS = 1000
local function install_follow_attack_order(FTO, CSCS, AR, tag)
   local Entity = _radiant.om.Entity
   local INSTANCES = setmetatable({}, { __mode = 'v' })      -- entity id -> its find-target observer
   local n = { follows = 0, resumes = 0, ordered = 0, other = 0, last_log = nil }
   local function attack_order_target(entity)
      local svc = stonehearth.combat_server_commands
      if not svc or not entity or not entity:is_valid() then return nil end
      local ind, party = svc:get_current_commands(entity)
      local cmd = ind or party                                -- any individual command overrides the party's
      if type(cmd) ~= 'table' then return nil end
      local ct = cmd.command_type
      if ct ~= 'stonehearth:unit_attack_entity' and ct ~= 'stonehearth:party_unit_attack_entity' then return nil end
      local t = cmd.target
      if not (radiant.util.is_a(t, Entity) and t:is_valid() and radiant.entities.exists_in_world(t)) then return nil end
      return t
   end
   local arm
   arm = function(self)
      if rawget(self, '_stonehearth_expanded_order_timer') then return end
      self._stonehearth_expanded_order_timer = radiant.gamestate.set_timer('stonehearth_expanded follow attack order', FOLLOW_CHECK_MS, function()
            self._stonehearth_expanded_order_timer = nil
            local ok, err = pcall(function()
               local entity = rawget(self, '_entity')
               local followed = rawget(self, '_stonehearth_expanded_order_target')
               if not followed or not entity or not entity:is_valid() or not rawget(self, '_running') then return end
               if attack_order_target(entity) ~= followed then
                  self:_check_for_target()                     -- the order ended or changed: choose again now
               else
                  arm(self)
               end
            end)
            if not ok then log(tag .. ': check error (no change): ' .. tostring(err)) end
         end)
   end
   local orig_find = FTO._find_target
   FTO._find_target = function(self)
      local entity = rawget(self, '_entity')
      if entity then INSTANCES[entity:get_id()] = self end
      local t = entity and rawget(self, '_enable_combat') ~= false and attack_order_target(entity)
      if t and stonehearth.combat:get_stance(entity) ~= 'passive' and stonehearth.player:are_entities_hostile(t, entity) then
         if rawget(self, '_stonehearth_expanded_order_target') ~= t then
            self._stonehearth_expanded_order_target = t
            n.follows = n.follows + 1
            if n.follows == 1 or n.follows % 50 == 0 then
               log(string.format('%s: a unit took its attack order target as its own (%s -> %s); %d times', tag,
                     tostring(entity), tostring(t), n.follows))
            end
         end
         arm(self)
         return t, nil                                         -- nil score: mandatory, as ACE's retaliation target
      end
      if rawget(self, '_stonehearth_expanded_order_target') then
         self._stonehearth_expanded_order_target = nil
         n.resumes = n.resumes + 1
      end
      return orig_find(self)
   end
   local orig_issue = CSCS._issue_move_event                  -- stock's, or stonehearth_expanded_bugfix party_spot_fallback's wrapper of it
   CSCS._issue_move_event = function(self, entity, target, move_type, command_type, party, ...)
      orig_issue(self, entity, target, move_type, command_type, party, ...)
      if move_type == 'stonehearth:unit_attack_entity' or move_type == 'stonehearth:party_unit_attack_entity' then
         local ok, err = pcall(function()
            local obs = entity and entity:is_valid() and INSTANCES[entity:get_id()]
            if obs and rawget(obs, '_running') then obs:_check_for_target() end
         end)
         if not ok then log(tag .. ': re-check error (no change): ' .. tostring(err)) end
      end
   end
   local shared = rawget(CSCS, ISSUE_MOVE_SHARED) or { stock = orig_issue, ours = {} }   -- (checked by the caller)
   shared.ours[CSCS._issue_move_event] = tag
   CSCS[ISSUE_MOVE_SHARED] = shared
   if AR and type(AR._shoot) == 'function' then               -- counting only; arguments and result passed through
      local orig_shoot = AR._shoot
      AR._shoot = function(self, attacker, target, ...)
         local ok = pcall(function()
            local obs = attacker and attacker:is_valid() and INSTANCES[attacker:get_id()]
            local followed = obs and rawget(obs, '_stonehearth_expanded_order_target')
            if followed then
               if target == followed then n.ordered = n.ordered + 1 else n.other = n.other + 1 end
               local rt = radiant.get_realtime()
               if not n.last_log or rt - n.last_log >= 60 then
                  n.last_log = rt
                  log(string.format('%s: ranged shots by units following an attack order: %d at the ordered target, %d at others; %d follows, %d resumes',
                        tag, n.ordered, n.other, n.follows, n.resumes))
               end
            end
         end)
         return orig_shoot(self, attacker, target, ...)
      end
   end
   return n
end
local function fix_follow_attack_order()
   local okc, mode = true, switch('stonehearth_expanded_follow_attack_order', 1)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_follow_attack_order = 0; default 1)'
   end
   local FTO
   for _, uri in ipairs({ 'stonehearth:observers:find_target', 'stonehearth/ai/observers/find_target_observer.lua' }) do
      local ok, obj = pcall(radiant.mods.load_script, uri)
      if ok and type(obj) == 'table' then FTO = obj; break end
   end
   if type(FTO) ~= 'table' then
      return 'FindTargetObserver not found'
   end
   -- With AOC (docs\aoc_best_of.md): AOC has no fix of this bug. Its k4 (a trace only while there is a target, a cost;
   -- aoc/patches/v120_wins.lua) wraps _attack_target, which this patch only checks: a pass-through that calls the
   -- function under it with the same target. When AOC loaded first, _attack_target may be k4's; _find_target (the slot
   -- ours wraps) and _check_for_target still show ACE's file. k4 installs in both orders (it does not pin ours).
   local over_k4 = aoc_holds(FTO._attack_target, 'v120_wins.lua')
   if not same_span(FTO._find_target, FTO_ACE_FILE, 583, 618) or not same_span(FTO._check_for_target, FTO_ACE_FILE, 494, 540)
         or not (over_k4 or same_span(FTO._attack_target, FTO_ACE_FILE, 548, 581)) then
      return 'FindTargetObserver is not the ACE 0.9.6.21b one (find_target_observer.lua:494-540, 548-581, 583-618)'
   end
   local okr, CSCS = pcall(radiant.mods.require, 'stonehearth.services.server.combat_server_commands.combat_server_commands_service')
   if not okr or type(CSCS) ~= 'table' then
      return 'CombatServerCommandsService not found'
   end
   -- _issue_move_event: stock's, or stock's under stonehearth_expanded_bugfix party_spot_fallback's wrapper (see above)
   local shared = rawget(CSCS, ISSUE_MOVE_SHARED)
   if shared ~= nil and (type(shared) ~= 'table' or type(shared.ours) ~= 'table') then
      return 'CombatServerCommandsService.' .. ISSUE_MOVE_SHARED .. ' is not our record ({ stock, ours })'
   end
   local live_issue = CSCS._issue_move_event
   if not same_span(shared and shared.stock or live_issue, CSCS_FILE, 351, 367) or not same_span(CSCS.get_current_commands, CSCS_FILE, 559, 561) then
      return 'CombatServerCommandsService is not the stock one (' .. CSCS_FILE .. ':351-367, 559-561)'
   end
   if shared and live_issue ~= shared.stock and shared.ours[live_issue] == nil then
      return 'CombatServerCommandsService:_issue_move_event was replaced over the stock one by something other than stonehearth_expanded_bugfix party_spot_fallback'
   end
   local oka, AR = pcall(radiant.mods.load_script, 'stonehearth/ai/actions/combat/attack_ranged_action.lua')
   install_follow_attack_order(FTO, CSCS, oka and type(AR) == 'table' and AR or nil, 'follow_attack_order')
   log('follow_attack_order: on (a unit under a player attack order takes its target as its own'
         .. (over_k4 and '; AOC\'s k4 pass-through holds _attack_target (aoc/patches/v120_wins.lua, another bug))' or ')'))
end

-- AOC bug list, batch 2 (ACE side): PATCH 40-44, 46, 48, 49, 51------------------------------------------------------------
-- All opt-in (gameplay / timing), switch mods.stonehearth.stonehearth_expanded_<name> = 1. Written from the ACE 0.9.6.21b and stock files
-- and the row descriptions of docs\aoc_vanilla_bugs.md, in our own words (no AOC code).
local function load_action(uris)   -- an AI action's class (a compound action's base action), or nil
   for _, uri in ipairs(uris) do
      local ok, obj = pcall(radiant.mods.load_script, uri)
      if ok and type(obj) == 'table' then
         return type(obj._base_action) == 'table' and obj._base_action or obj
      end
   end
   return nil
end
local function opted_in(key, default)   -- default 1: on unless the setting is 0 (user 2026-11-22: every fix on by default)
   return tonumber(switch(key, default)) == 1
end

-- ACE's own version: "version" in stonehearth_ace/version.json ("0.9.6.21b", "0.9.6.22"), read as ACE's server script
-- reads it (stonehearth_ace_server.lua:360), once. nil when it cannot be read.
local ace_version_read = nil                                     -- (false: not readable)
local function ace_version()
   if ace_version_read == nil then
      local ok, data = pcall(function() return radiant.resources.load_json('stonehearth_ace/version.json') end)
      local v = ok and type(data) == 'table' and data.version
      ace_version_read = type(v) == 'string' and v or false
   end
   return ace_version_read or nil
end
-- -1 / 0 / 1: version a against b, part by part ('.'-separated, each a number and then any letters, so
-- 0.9.6.21 < 0.9.6.21b < 0.9.6.22 < 0.9.7); nil when either is not of that form
local function compare_versions(a, b)
   local function parts(v)
      local r = {}
      for p in (tostring(v) .. '.'):gmatch('([^%.]*)%.') do
         local num, letters = p:match('^%s*(%d+)(%a*)%s*$')
         if not num then
            return nil
         end
         r[#r + 1] = { tonumber(num), letters:lower() }
      end
      return #r > 0 and r or nil
   end
   local pa, pb = parts(a), parts(b)
   if not pa or not pb then
      return nil
   end
   for i = 1, math.max(#pa, #pb) do
      local x, y = pa[i] or { 0, '' }, pb[i] or { 0, '' }
      if x[1] ~= y[1] then
         return x[1] < y[1] and -1 or 1
      end
      if x[2] ~= y[2] then
         return x[2] < y[2] and -1 or 1
      end
   end
   return 0
end
stonehearth_expanded_ace._compare_versions = compare_versions      -- (offline test)

-- PATCH 40 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_storage_rating_free = 0; AOC list V-566, catalogue C6) -------------
-- ACE's find_reachable_storage_containing_best_entity_type_action.lua rates each candidate storage (rating builder
-- 61-87) by the best matching item in it, reserved or not, and with no item rating every storage gets 1, so the first
-- storage found wins even when another worker has reserved every match in it; the next step (find_entity_type_in_storage)
-- then finds nothing to take and the fetch stalls. With the switch on, the rating counts only the matches this worker
-- could reserve (stonehearth.ai:can_acquire_ai_lease, as that next step asks); a storage whose matches are all reserved
-- rates 0, so any storage with a free match beats it. The storage filter (cached per key, 33-59) is ACE's own closure,
-- and reservations stay out of it (they change without a filter refresh). start_thinking is ACE's lines 89-97 with the
-- new rating builder.
local FRS_ACE_FILE = 'stonehearth_ace/ai/actions/find_reachable_storage_containing_best_entity_type_action.lua'

local function fix_storage_rating_free()
   if not opted_in('stonehearth_expanded_storage_rating_free', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_storage_rating_free = 0; default 1)'
   end
   local FRS = load_action({ 'stonehearth:actions:find_reachable_storage_containing_best_entity_type',
                             'stonehearth/ai/actions/find_reachable_storage_containing_best_entity_type_action.lua' })
   if type(FRS) ~= 'table' or not same_span(FRS.start_thinking, FRS_ACE_FILE, 89, 97) then
      return 'FindReachableStorageContainingBestEntityType is not the ACE 0.9.6.21b one (' .. FRS_ACE_FILE .. ':89-97)'
   end
   local n = { rated = 0, all_reserved = 0 }
   stonehearth_expanded_ace._storage_rating_free = n                    -- (offline test)
   local ran = first_run('storage_rating_free')
   local report = every_minute('storage_rating_free', function()
      return string.format('%d storages rated; %d had matches but all reserved by others and rated 0 (ACE: rated as free)', n.rated, n.all_reserved)
   end)
   -- ACE's storage filter builder (lines 33-59), unchanged
   local function make_storage_filter_fn(entity, args_filter_fn, owner_player_id, ignore_consumers)
      return function(storage)
            local storage_comp = storage:get_component('stonehearth:storage')
            if not storage_comp then
               return false
            end
            if storage:get_component('stonehearth:stockpile') then
               return false
            end
            if ignore_consumers and storage:get_component('stonehearth_ace:consumer') then
               return false
            end
            if not storage_comp:is_public() or not storage_comp:allow_item_removal() then
               return false
            end
            return storage_comp:storage_contains_filter_fn(args_filter_fn)
         end
   end
   -- ACE's rating builder (lines 61-87) counting only matches the worker could reserve; no item rating = 1 per free match
   local function make_storage_rating_fn(item_filter_fn, item_rating_fn, owner_player_id)
      return function(storage_entity, entity)
            local storage = storage_entity:get_component('stonehearth:storage')
            local storage_location = radiant.entities.get_world_grid_location(storage_entity)
            local best_rating, reserved = 0, 0
            local is_max_rating_fn = function(id, item)
                  if not stonehearth.ai:can_acquire_ai_lease(item, entity, owner_player_id) then
                     reserved = reserved + 1
                     return
                  end
                  local rating = 1
                  if item_rating_fn then
                     rating = item_rating_fn(item, entity, nil, storage_location)  -- (ACE: 3rd/4th args for rate_item)
                  end
                  if rating > best_rating then
                     best_rating = rating
                     if rating == 1 then
                        return true
                     end
                  end
               end
            storage:eval_best_passing_item(item_filter_fn, is_max_rating_fn)
            n.rated = n.rated + 1
            if best_rating == 0 and reserved > 0 then
               n.all_reserved = n.all_reserved + 1
               report()
            end
            return best_rating
         end
   end
   FRS.start_thinking = function(self, ai, entity, args)
      ran()
      local key = tostring(args.filter_fn) .. '|' .. tostring(args.owner_player_id) .. '|' .. tostring(args.ignore_consumers)
      local storage_filter_fn = stonehearth.ai:filter_from_key('stonehearth:find_reachable_storage_containing_best_entity_type', key,
                                                               make_storage_filter_fn(entity, args.filter_fn, args.owner_player_id, args.ignore_consumers))
      ai:set_think_output({
         storage_filter_fn = storage_filter_fn,
         storage_rating_fn = make_storage_rating_fn(args.filter_fn, args.rating_fn, args.owner_player_id),
      })
   end
   log('storage_rating_free: on (a storage whose matches are all reserved rates below one with a free match)')
end

-- PATCH 41 (GAMEPLAY: timing; on by default, off: mods.stonehearth.stonehearth_expanded_storage_lease_wake = 0; AOC list V-1048, catalogue C7) ------
-- ACE's find_entity_type_in_storage (monkey_patches/ace_find_entity_type_in_storage_action.lua start_thinking 6-61) picks
-- the best match in a storage that this worker can reserve. When every match is reserved by someone else it only sets a
-- debug text (58-60): no output, nothing that wakes it when a reservation ends, so the worker stands until its plan is
-- re-thought (seconds). Stock's item search listens for such a release (item_search.lua:130-140). With the switch on,
-- that case listens on (up to 8 of) those reserved matches for 'stonehearth:lease_released_entity_provider' and, one game
-- loop after a reservation ends (not inside the release itself, which can come in the middle of another AI pass),
-- chooses again exactly as ACE does. The new stop_thinking / destroy drop the listeners. start_thinking is ACE's lines
-- 9-60 with the reserved matches recorded.
local FETS_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_find_entity_type_in_storage_action.lua'
local STORAGE_WAKE_ITEMS = 8

local function fix_storage_lease_wake()
   if not opted_in('stonehearth_expanded_storage_lease_wake', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_storage_lease_wake = 0; default 1)'
   end
   local FETS = load_action({ 'stonehearth:actions:find_entity_type_in_storage', 'stonehearth/ai/actions/find_entity_type_in_storage_action.lua' })
   if type(FETS) ~= 'table' or not same_span(FETS.start_thinking, FETS_ACE_FILE, 6, 61)
         or FETS.stop_thinking ~= nil or FETS.destroy ~= nil then
      return 'FindEntityTypeInStorage is not the ACE 0.9.6.21b one (' .. FETS_ACE_FILE .. ':6-61, no stop_thinking)'
   end
   local LEASE = stonehearth.constants and stonehearth.constants.ai and stonehearth.constants.ai.RESERVATION_LEASE_NAME
   if type(LEASE) ~= 'string' then
      return 'stonehearth.constants.ai.RESERVATION_LEASE_NAME not found'
   end
   local n = { waits = 0, woken = 0, found = 0 }
   stonehearth_expanded_ace._storage_lease_wake = n                     -- (offline test)
   local ran = first_run('storage_lease_wake')
   local report = every_minute('storage_lease_wake', function()
      return string.format('%d storage picks found every match reserved and waited; %d were woken by a release, %d of them then found an item (ACE: no wake)',
            n.waits, n.woken, n.found)
   end)
   local function drop(self)
      local listeners = rawget(self, '_stonehearth_expanded_lease_wait')
      if listeners then
         self._stonehearth_expanded_lease_wait = nil
         for _, l in ipairs(listeners) do
            l:destroy()
         end
      end
      local timer = rawget(self, '_stonehearth_expanded_lease_timer')
      if timer then
         self._stonehearth_expanded_lease_timer = nil
         timer:destroy()
      end
   end
   -- ACE's lines 9-60; returns true when it set an output. `reserved` collects matches reserved by others.
   local function choose(ai, entity, args, reserved)
      local storage = args.storage:get_component('stonehearth:storage')
      if not storage then
         ai:set_debug_progress('dead: argument has no storage')
         return false
      end
      local best_rating = -1
      local best_item = nil
      local storage_location = radiant.entities.get_world_grid_location(args.storage)
      local is_max_rating_fn = function(id, item)
         if item and item:is_valid() then
            local reserved_by_self = false
            if args.ignore_reserved_from_self then
               reserved_by_self = ai.CURRENT.self_reserved[id] ~= nil
            end
            if not reserved_by_self then
               if stonehearth.ai:can_acquire_ai_lease(item, entity, args.owner_player_id) then
                  if args.rating_fn then
                     local rating = args.rating_fn(item, entity, nil, storage_location)  -- (ACE: 3rd/4th args for rate_item)
                     if rating > best_rating then
                        best_rating = rating
                        best_item = item
                        if rating == 1 then
                           return true
                        end
                     end
                  else
                     best_item = item
                     return true
                  end
               elseif #reserved < STORAGE_WAKE_ITEMS then
                  reserved[#reserved + 1] = item                          -- [stonehearth_expanded]
               end
            end
         end
      end
      storage:eval_best_passing_item(args.filter_fn, is_max_rating_fn)
      if best_item then
         if best_rating ~= -1 then
            ai:set_debug_progress('selecting ' .. tostring(best_item) .. '; rating = ' .. tostring(best_rating))
            ai:set_utility(best_rating)
         else
            ai:set_debug_progress('selecting ' .. tostring(best_item))
            ai:set_utility(1)
         end
         ai:set_think_output({ item = best_item })
         return true
      end
      ai:set_debug_progress('dead: no reservable matching items')
      return false
   end
   local think
   think = function(self, ai, entity, args)
      local reserved = {}
      if choose(ai, entity, args, reserved) or #reserved == 0 then
         return
      end
      n.waits = n.waits + 1
      report()
      local listeners = {}
      self._stonehearth_expanded_lease_wait = listeners
      local function released(e)
         if rawget(e, 'lease_name') ~= LEASE or rawget(self, '_stonehearth_expanded_lease_wait') ~= listeners then
            return
         end
         drop(self)
         self._stonehearth_expanded_lease_timer = radiant.on_game_loop_once('stonehearth_expanded_ace storage lease wake', function()
               self._stonehearth_expanded_lease_timer = nil
               if rawget(self, '_stonehearth_expanded_thinking') and args.storage and args.storage:is_valid() and ai.CURRENT then
                  n.woken = n.woken + 1
                  think(self, ai, entity, args)
                  if rawget(self, '_stonehearth_expanded_lease_wait') == nil then
                     n.found = n.found + 1
                  end
                  report()
               end
            end)
      end
      for i, item in ipairs(reserved) do
         listeners[i] = radiant.events.listen(item, 'stonehearth:lease_released_entity_provider', released)
      end
   end
   FETS.start_thinking = function(self, ai, entity, args)
      ran()
      drop(self)
      self._stonehearth_expanded_thinking = true
      think(self, ai, entity, args)
   end
   FETS.stop_thinking = function(self, ai, entity, args)
      self._stonehearth_expanded_thinking = nil
      drop(self)
   end
   FETS.destroy = function(self)
      self._stonehearth_expanded_thinking = nil
      drop(self)
   end
   log('storage_lease_wake: on (a storage pick with every match reserved waits for a release instead of idling)')
end

-- PATCH 42 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_restock_wake_on_space = 0; AOC list V-848, catalogue C10) ----------
-- ACE's restock director (services/server/inventory/restock_director.lua): items it could not place go to _failed_items
-- and are only offered again by a timer every 5 or 10 game minutes (_request_process_failed_items 577-604). Each storage
-- has a 'stonehearth:storage:fullness_changed' listener (_on_storage_added 472-481), but it acts only on "full" (cancel
-- that storage's errands); the "has room again" event (ace_storage_component.lua:661) is ignored, so items wait for the
-- timer though space is free. With the switch on, that listener (same slot, so ACE's storage-removed path and PATCH 11
-- still destroy it) keeps ACE's "full" branch and, on "has room again", re-offers the waiting items that pass that
-- storage's filter, as ACE does for a new storage (486-498); several such events in one tick are handled once, on the
-- next game loop. A stopped (rebooted) director does nothing.
local RD_SPACE_FILE = 'stonehearth_ace/services/server/inventory/restock_director.lua'

local function fix_restock_wake_on_space()
   if not opted_in('stonehearth_expanded_restock_wake_on_space', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_restock_wake_on_space = 0; default 1)'
   end
   local RD = radiant.mods.require('stonehearth.services.server.inventory.restock_director')
   -- With AOC (docs\aoc_best_of.md): AOC has no fix of this bug. Its V-1027 (a cost: a removed storage is taken out of its
   -- own filter bucket only; aoc/patches/v1021_wins.lua) puts its copy in _on_storage_removed, which this patch only
   -- checks; that copy destroys the storage's fullness listener in the same slot as ACE's does, so ours is still cleaned
   -- up. When AOC loaded first, _on_storage_removed may be V-1027's; ours wraps _on_storage_added (ACE's, checked) as
   -- before. Ours first: V-1027's pin on _on_storage_added sees ours and skips (a cost only).
   local over_v1027 = type(RD) == 'table' and aoc_holds(RD._on_storage_removed, 'v1021_wins.lua')
   if type(RD) ~= 'table' or not same_span(RD._on_storage_added, RD_SPACE_FILE, 438, 505)
         or not (over_v1027 or same_span(RD._on_storage_removed, RD_SPACE_FILE, 507, 527))
         or not same_span(RD._on_item_added, RD_SPACE_FILE, 404, 436) or not same_span(RD._mark_ready_to_generate_new_errands, RD_SPACE_FILE, 394, 401) then
      return 'RestockDirector is not the ACE 0.9.6.21b one (' .. RD_SPACE_FILE .. ':394-436, 438-527)'
   end
   local n = { events = 0, offered = 0 }
   stonehearth_expanded_ace._restock_wake_on_space = n                  -- (offline test)
   local ran = first_run('restock_wake_on_space')
   local report = every_minute('restock_wake_on_space', function()
      return string.format('%d "storage has room again" events; %d waiting items offered again at once (ACE: at the next 5-10 game min requeue)',
            n.events, n.offered)
   end)
   local function process(self)
      self._stonehearth_expanded_space_timer = nil
      local keys = rawget(self, '_stonehearth_expanded_space_keys')
      self._stonehearth_expanded_space_keys = nil
      if not self._started or keys == nil then
         return
      end
      local offer = {}
      for key in pairs(keys) do
         local entry = self._storages_by_filter[key]
         if entry then
            local filter_fn = entry.filter_fn
            for item_id, item in pairs(self._reconsidering_items) do
               if not offer[item_id] and stonehearth.ai:fast_call_filter_fn(filter_fn, item) then
                  offer[item_id] = { 'reconsidering', item }
               end
            end
            for item_id, item in pairs(self._failed_items) do
               if not offer[item_id] and stonehearth.ai:fast_call_filter_fn(filter_fn, item) then
                  offer[item_id] = { 'failed', item }
               end
            end
         end
      end
      local count = 0
      for item_id, o in pairs(offer) do                    -- (as restock_director.lua:486-498)
         if o[1] == 'reconsidering' then
            self._reconsidering_items[item_id] = nil
         else
            self._failed_items[item_id] = nil
         end
         self:_on_item_added(o[2])
         count = count + 1
      end
      if count > 0 then
         n.offered = n.offered + count
         report()
         self:_mark_ready_to_generate_new_errands()
      end
   end
   local function room_again(self, key)
      ran()
      n.events = n.events + 1
      if not self._started then
         return
      end
      local keys = rawget(self, '_stonehearth_expanded_space_keys')
      if keys == nil then
         keys = {}
         self._stonehearth_expanded_space_keys = keys
      end
      keys[key] = true
      if rawget(self, '_stonehearth_expanded_space_timer') == nil then
         self._stonehearth_expanded_space_timer = radiant.on_game_loop_once('stonehearth_expanded_ace restock room again', function()
               process(self)
            end)
      end
   end
   local ace_added = RD._on_storage_added
   RD._on_storage_added = function(self, storage_entity)
      local r = ace_added(self, storage_entity)
      local storage_id = storage_entity:get_id()
      local key = self._storage_filters[storage_id]
      local entry = key and self._storages_by_filter[key]
      local old = entry and entry.fullness_listeners[storage_id]
      if old then
         old:destroy()
         entry.fullness_listeners[storage_id] = radiant.events.listen(storage_entity, 'stonehearth:storage:fullness_changed', function(is_full)
               if is_full then
                  -- ACE's listener (restock_director.lua:473-480): cancel the errands for this storage
                  for errand_id, errand in pairs(self._errands) do
                     if errand.storage == storage_entity then
                        self:_on_errand_failed(errand_id)
                     end
                  end
               else
                  room_again(self, key)
               end
            end)
      end
      return r
   end
   log('restock_wake_on_space: on (a storage that has room again offers the waiting items at once'
         .. (over_v1027 and '; AOC\'s V-1027 copy holds _on_storage_removed (aoc/patches/v1021_wins.lua, another bug))' or ')'))
end

-- PATCH 43 (timing; on by default, off: mods.stonehearth.stonehearth_expanded_restock_watchdog_spread = 0; AOC list V-288, catalogue C9) ----------
-- ACE's Inventory:_create_restock_directors (monkey_patches/ace_inventory.lua 169-201) starts a 30-game-minute watchdog
-- interval per director type for every inventory (players and NPC factions), all in the same frame at load, so all of
-- them fire in the same frame every 30 game minutes, and when several decide to reboot a director (a new
-- RestockDirector walks every public storage) the cost lands in one frame. With the switch on, each watchdog starts its
-- (unchanged) interval after a fixed offset of 1-29 game minutes, from the player id and the watchdog's place in the call,
-- so they fall into different frames; each check comes at the same 30-minute pace, never earlier than ACE's. The watchdog
-- closure is ACE's; the handle ACE keeps answers destroy() as before.
local INV_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_inventory.lua'

local function fix_restock_watchdog_spread()
   if not opted_in('stonehearth_expanded_restock_watchdog_spread', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_restock_watchdog_spread = 0; default 1)'
   end
   local INV = radiant.mods.require('stonehearth.services.server.inventory.inventory')
   if type(INV) ~= 'table' or not same_span(INV._create_restock_directors, INV_ACE_FILE, 169, 201) then
      return 'Inventory._create_restock_directors is not the ACE 0.9.6.21b one (' .. INV_ACE_FILE .. ':169-201)'
   end
   local n = { spread = 0 }
   stonehearth_expanded_ace._restock_watchdog_spread = n                -- (offline test)
   local function offset_minutes(player_id, k)
      local h = 0
      local s = tostring(player_id)
      for i = 1, #s do
         h = (h * 31 + s:byte(i)) % 997
      end
      return 1 + (h + 13 * k) % 29
   end
   local function delayed_interval(cal, set_interval, reason, duration, fn, offset_s)
      local handle = {}
      handle._start = cal:set_timer(reason .. ' (spread start)', offset_s, function()
            handle._start = nil
            if not handle._dead then
               handle._interval = set_interval(cal, reason, duration, fn)
            end
         end)
      function handle:destroy()
         self._dead = true
         if self._start then
            self._start:destroy()
            self._start = nil
         end
         if self._interval then
            self._interval:destroy()
            self._interval = nil
         end
      end
      return handle
   end
   local ace_create = INV._create_restock_directors
   INV._create_restock_directors = function(self, ...)
      local cal = stonehearth.calendar
      local set_interval = cal.set_interval
      local before = rawget(cal, 'set_interval')
      local okp, player_id = pcall(self.get_player_id, self)
      local k = 0
      cal.set_interval = function(c, reason, duration, fn)
         if reason == 'restock director watchdog' and duration == '30m' then
            local minutes = offset_minutes(okp and player_id or '', k)
            k = k + 1
            n.spread = n.spread + 1
            if n.spread <= 20 then
               log(string.format('restock_watchdog_spread: %s watchdog %d starts after %d game minutes', tostring(player_id), k, minutes))
            end
            return delayed_interval(c, set_interval, reason, duration, fn, minutes * 60)
         end
         return set_interval(c, reason, duration, fn)
      end
      local ok, err = pcall(ace_create, self, ...)
      cal.set_interval = before                                   -- the service's own method again
      if not ok then
         error(err, 0)
      end
   end
   log('restock_watchdog_spread: on (restock watchdogs start their 30-minute checks at different times)')
end

-- PATCH 44 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_best_item_consistent = 0; AOC list V-1050, catalogue E6) ------------
-- ACE's find_best_reachable_entity_by_type (monkey_patches/ace_find_best_reachable_entity_by_type.lua): after the search
-- has run out once, a better item found later is published (consider, 64-74), but only _best_rating is updated, not
-- _best_item; when exhausted() runs again (the 200-item limit, 57-59, calls it on every further item) it publishes the
-- OLD item with the NEW rating (38-40), so the worker fetches the worse item at the better item's priority. Each such
-- repeat also clears and sets an identical output (_set_result 144-167), which restarts the rest of the worker's plan.
-- With the switch on, _set_result keeps _best_item / _best_rating equal to what it published, and an output identical to
-- the current one (same item, same rating, not started) is not cleared and set again. Works with PATCH 10 (applied
-- before; its start_thinking, _set_result and start are accepted in place of ACE's; until 2026-11-22 its start was not,
-- so with PATCH 10 on this one stood down).
local function fix_best_item_consistent()
   if not opted_in('stonehearth_expanded_best_item_consistent', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_best_item_consistent = 0; default 1)'
   end
   local FB = load_action({ 'stonehearth:actions:find_best_reachable_entity_by_type', 'stonehearth/ai/actions/find_best_reachable_entity_by_type.lua' })
   if type(FB) ~= 'table' then
      return 'FindBestReachableEntityByType not found'
   end
   local memo = stonehearth_expanded_ace._food_memo_fns or {}
   local ok_start = same_span(FB.start_thinking, FB_ACE_FILE, 14, 102) or (memo.start_thinking ~= nil and FB.start_thinking == memo.start_thinking)
   local ok_set = same_span(FB._set_result, FB_ACE_FILE, 144, 167) or (memo._set_result ~= nil and FB._set_result == memo._set_result)
   local ok_run = same_span(FB.start, FB_ACE_FILE, 104, 142) or (memo.start ~= nil and FB.start == memo.start)
   if not ok_start or not ok_set or not ok_run then
      return 'FindBestReachableEntityByType is not the ACE 0.9.6.21b one (' .. FB_ACE_FILE .. ':14-167; PATCH 10 accepted)'
   end
   local n = { published = 0, realigned = 0, same = 0 }
   stonehearth_expanded_ace._best_item_consistent = n                   -- (offline test)
   local ran = first_run('best_item_consistent')
   local report = every_minute('best_item_consistent', function()
      return string.format('%d results published; %d times the remembered best item was brought in line with it (ACE: kept the older item), %d identical re-publishes skipped',
            n.published, n.realigned, n.same)
   end)
   local prev_start, prev_set = FB.start_thinking, FB._set_result
   FB.start_thinking = function(self, ai, entity, args)
      self._stonehearth_expanded_rating = nil
      return prev_start(self, ai, entity, args)
   end
   FB._set_result = function(self, item, rating, args, entity)
      ran()
      if not self._started and self._if and self._ready and item ~= nil and self._result == item
            and rawget(self, '_stonehearth_expanded_rating') == rating then
         n.same = n.same + 1
         report()
         self._best_item, self._best_rating = item, rating
         return                                                    -- ACE would clear and set this same output again
      end
      prev_set(self, item, rating, args, entity)
      if self._ready and item ~= nil and self._result == item then
         n.published = n.published + 1
         if self._best_item ~= item then
            n.realigned = n.realigned + 1
            report()
         end
         self._best_item, self._best_rating = item, rating
         self._stonehearth_expanded_rating = rating
      end
   end
   log('best_item_consistent: on (the best-item search keeps its remembered best in line with what it published)')
end

-- PATCH 46 (GAMEPLAY: closes an exploit; on by default, off: mods.stonehearth.stonehearth_expanded_consumable_use_once = 0; AOC list V-608, E12) ---
-- ACE's use_equipped_consumable_action.lua run (124-136) applies the consumable (use_consumable), plays its use effect,
-- and only then destroys it. A save made during that animation keeps the item in the equipment slot with its effect
-- already applied, so after loading it is used again. With the switch on the item is destroyed right after it was
-- applied, before the animation (which then plays without the item in the slot).
local UEC_ACE_FILE = 'stonehearth_ace/ai/actions/use_equipped_consumable_action.lua'

local function fix_consumable_use_once()
   if not opted_in('stonehearth_expanded_consumable_use_once', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_consumable_use_once = 0; default 1)'
   end
   local UEC = load_action({ 'stonehearth_ace:actions:use_equipped_consumable', UEC_ACE_FILE })
   local okl, ConsumablesLib = pcall(radiant.mods.require, 'stonehearth.ai.lib.consumables_lib')
   if type(UEC) ~= 'table' or not same_span(UEC.run, UEC_ACE_FILE, 124, 136) then
      return 'UseEquippedConsumable is not the ACE 0.9.6.21b one (' .. UEC_ACE_FILE .. ':124-136)'
   end
   if not okl or type(ConsumablesLib) ~= 'table' or type(ConsumablesLib.use_consumable) ~= 'function' then
      return 'ConsumablesLib not found'
   end
   local n = { used = 0 }
   stonehearth_expanded_ace._consumable_use_once = n                    -- (offline test)
   local ran = first_run('consumable_use_once')
   local report = every_minute('consumable_use_once', function()
      return string.format('%d equipped consumables used and removed before their animation (ACE: after it)', n.used)
   end)
   UEC.run = function(self, ai, entity, args)                     -- ACE 124-136, the destroy moved before the effect
      local equipment_comp = entity:get_component('stonehearth:equipment')
      local consumable = equipment_comp and equipment_comp:get_item_in_slot('consumable')
      if consumable then
         if ConsumablesLib.use_consumable(consumable, entity, entity) then
            ran()
            local data = ConsumablesLib.get_consumable_data(consumable)
            local use_effect = data and data.use_effect
            radiant.entities.destroy_entity(consumable)
            n.used = n.used + 1
            report()
            if use_effect then
               ai:execute('stonehearth:run_effect', { effect = use_effect })
            end
         end
      end
   end
   stonehearth_expanded_ace._consumable_use_once_run = UEC.run          -- (PATCH 207 goes around this copy)
   log('consumable_use_once: on (an equipped consumable is removed before its use animation)')
end

-- PATCH 48 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_cistern_roof_recheck = 0; AOC list V-368, catalogue G1) ------------
-- ACE's rainfall-based water sponge (the wooden cistern; components/water_tools/water_sponge_component.lua) decides
-- whether it is under a roof only when a weather state starts (_update_weather 250-267, from the weather listener and
-- _startup): a roof built or removed during the rain does not change its filling until the next weather. With the switch
-- on, while it rains each such sponge checks again every 30 game minutes and sets its fill rate by ACE's own rule (the
-- humidity, 0 when sheltered). Only the rate is set; whether its flow is enabled (the tap) stays as ACE left it. The
-- check stops when the rain ends, when the sponge leaves the world and when it is destroyed.
-- With AOC (docs\aoc_best_of.md, aoc-best-of-3: AOC kept): AOC's V-368 (aoc/patches/v368_cistern.lua) is the better fix:
-- one trace on the terrain's water-tight region re-runs ACE's own _update_weather for each rainfall-based sponge whose
-- column a roof change touches, at the change itself (ours: a 30-minute check per sponge while it rains). V-368 registers the sponges in WaterSpongeComponent:_startup and pins _update_weather, so ours going first made
-- it skip, and with AOC first both ran. So with AOC installed ours stands down in either load order; the first game loop
-- logs whether V-368 holds _startup.
local SPONGE_ACE_FILE = 'stonehearth_ace/components/water_tools/water_sponge_component.lua'
local SPONGE_RECHECK = '30m'

local function fix_cistern_roof_recheck()
   if not opted_in('stonehearth_expanded_cistern_roof_recheck', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_cistern_roof_recheck = 0; default 1)'
   end
   if rawget(_G, 'aoc') ~= nil then
      return aoc_watch.add('cistern_roof_recheck', 'V-368', 'WaterSpongeComponent:_startup', 'v368_cistern.lua',
            function() return radiant.mods.require('stonehearth_ace.components.water_tools.water_sponge_component')._startup end)
   end
   local okr, WSC = pcall(radiant.mods.require, 'stonehearth_ace.components.water_tools.water_sponge_component')
   -- ACE's class library (stonehearth_ace/radiant/lib/unclasslib.lua 83-89, 284-295) keeps a class's own destroy at
   -- __user_destroy and answers WSC.destroy with its wrapper (see PATCH 21 / PATCH 39), so ACE's destroy is read there
   -- first; assigning WSC.destroy below lands at __user_destroy again, where the wrapper calls it.
   local ace_destroy = okr and type(WSC) == 'table' and (rawget(WSC, '__user_destroy') or WSC.destroy) or nil
   if not okr or type(WSC) ~= 'table' or not same_span(WSC._update_weather, SPONGE_ACE_FILE, 250, 267)
         or not same_span(WSC._shutdown, SPONGE_ACE_FILE, 186, 190) or not same_span(ace_destroy, SPONGE_ACE_FILE, 95, 118) then
      return 'WaterSpongeComponent is not the ACE 0.9.6.21b one (' .. SPONGE_ACE_FILE .. ':95-118 as __user_destroy, 186-190, 250-267)'
   end
   local n = { checks = 0, changed = 0 }
   stonehearth_expanded_ace._cistern_roof_recheck = n                   -- (offline test)
   local ran = first_run('cistern_roof_recheck')
   local report = every_minute('cistern_roof_recheck', function()
      return string.format('%d roof checks during rain; %d changed a cistern\'s fill rate (ACE: only at the next weather)', n.checks, n.changed)
   end)
   local function stop(self)
      local t = rawget(self, '_stonehearth_expanded_roof_timer')
      if t then
         self._stonehearth_expanded_roof_timer = nil
         t:destroy()
      end
   end
   local function raining()
      local okw, rain = pcall(function() return stonehearth.weather:get_current_weather():is_rain() end)
      return okw and rain == true
   end
   local function rate_now(self)                                  -- ACE's rate rule (lines 251-263) while it rains
      local weather = stonehearth.weather:get_current_weather()
      local new_rate = self._json.output_rate * weather:get_humidity()
      local location = radiant.entities.get_world_grid_location(self._entity)
      if location then
         location.y = location.y + (self._json.height_offset or 0)
         if stonehearth.terrain:is_sheltered(location) then
            new_rate = 0
         end
      end
      return new_rate
   end
   local ace_update, ace_shutdown = WSC._update_weather, WSC._shutdown
   WSC._update_weather = function(self)
      local r = ace_update(self)
      if self._rainfall_based and raining() and radiant.entities.get_world_grid_location(self._entity) then
         if rawget(self, '_stonehearth_expanded_roof_timer') == nil then
            self._stonehearth_expanded_roof_timer = stonehearth.calendar:set_interval('stonehearth_expanded_ace cistern roof check', SPONGE_RECHECK, function()
                  if not raining() or not self._entity:is_valid() then
                     stop(self)
                     return
                  end
                  ran()
                  n.checks = n.checks + 1
                  local rate = rate_now(self)
                  if rate ~= self:get_output_rate() then
                     n.changed = n.changed + 1
                     report()
                     self:set_output_rate(rate)
                  end
               end)
         end
      else
         stop(self)
      end
      return r
   end
   WSC._shutdown = function(self, ...)
      stop(self)
      return ace_shutdown(self, ...)
   end
   WSC.destroy = function(self, ...)
      stop(self)
      return ace_destroy(self, ...)
   end
   log('cistern_roof_recheck: on (a cistern notices a roof built or removed during rain)')
end

-- PATCH 49 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_graze_needs_feed = 0; catalogue G3, the ACE part of AOC list V-1121) -
-- ACE's graze_on_grass_action.lua start_thinking (18-54) finds grass by uri prefix ('stonehearth_ace:terrain:pasture_grass',
-- 34-43), which also matches the grass seed item ('...pasture_grass:seed'), the only one of them without animal feed
-- data; an animal that picks it fails in the eat step every time (stonehearth_expanded_bugfix feed_data_missing turns that error into
-- an abort, but the animal keeps choosing the seed). With the switch on, while ACE's start_thinking runs, its grazing
-- filter is registered under our own cache key with one more condition: the food has 'stonehearth:animal_feed' data. The
-- rest is ACE's code (same owner rule, same prefix, same rating and timers).
local GRAZE_ACE_FILE = 'stonehearth_ace/ai/actions/pasture_animal/graze_on_grass_action.lua'
local GRAZE_FILTER_NS = 'food_filter:grazing_grass'
local GRAZE_OUR_NS = 'stonehearth_expanded_ace:grazing_grass_with_feed'

local function fix_graze_needs_feed()
   if not opted_in('stonehearth_expanded_graze_needs_feed', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_graze_needs_feed = 0; default 1)'
   end
   local GG = load_action({ 'stonehearth_ace:actions:pasture_animal:graze_on_grass', GRAZE_ACE_FILE })
   if type(GG) ~= 'table' or not same_span(GG.start_thinking, GRAZE_ACE_FILE, 18, 54) then
      return 'GrazeOnGround is not the ACE 0.9.6.21b one (' .. GRAZE_ACE_FILE .. ':18-54)'
   end
   local svc = stonehearth.ai
   if type(svc) ~= 'table' or type(svc.filter_from_key) ~= 'function' then
      return 'stonehearth.ai.filter_from_key not found'
   end
   local n = { excluded = 0 }
   stonehearth_expanded_ace._graze_needs_feed = n                       -- (offline test)
   local ran = first_run('graze_needs_feed')
   local report = every_minute('graze_needs_feed', function()
      return string.format('%d grazing filter checks turned down food without feed data (the grass seed; ACE: accepted)', n.excluded)
   end)
   local function has_feed(food)
      return radiant.entities.get_entity_data(food, 'stonehearth:animal_feed') ~= nil
   end
   local ace_start = GG.start_thinking
   GG.start_thinking = function(self, ai, entity, args)
      ran()
      local filter_from_key = svc.filter_from_key
      local before = rawget(svc, 'filter_from_key')
      svc.filter_from_key = function(s, namespace, key, fn)
         if namespace == GRAZE_FILTER_NS then
            return filter_from_key(s, GRAZE_OUR_NS, key, function(food)
                  if not fn(food) then
                     return false
                  end
                  if not has_feed(food) then
                     n.excluded = n.excluded + 1
                     report()
                     return false
                  end
                  return true
               end)
         end
         return filter_from_key(s, namespace, key, fn)
      end
      local ok, err = pcall(ace_start, self, ai, entity, args)
      svc.filter_from_key = before                                 -- the service's own method again
      if not ok then
         error(err, 0)
      end
   end
   log('graze_needs_feed: on (grazing animals no longer pick grass items without feed data)')
end

-- PATCH 51 (GAMEPLAY: faster chops; on by default, off: mods.stonehearth.stonehearth_expanded_rabbit_chop_length = 0; AOC list V-638, catalogue G9) -
-- ACE's rabbit chop effects for the iron and steel axe (data/rigs/entities/rabbit_biped/effects/chop_block_2.json and
-- _3.json, put over stonehearth's paths by ACE's manifest) set a start time for a track 'sound2' that their base effect
-- (the rabbit chop_block.json) does not have, so the merged effect has a track with no type. radiant's effect_tracks.lua
-- counts a typeless track's start time in the effect length (_get_duration 271-288: 1750 / 1325 ms), longer than the
-- animation and the real chop sound, so a rabbit with a better axe chops more slowly than it should. With the switch
-- on, those two effects lose that typeless track when the server first reads them (EffectManager.get_effect_json,
-- radiant/modules/effects/effect_manager.lua 71-81; the change stays in the cached JSON). Nothing played comes from that
-- track, so the client is unaffected; other effects are not touched.
local EM_FILE = 'radiant/modules/effects/effect_manager.lua'

local function fix_rabbit_chop_length()
   if not opted_in('stonehearth_expanded_rabbit_chop_length', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_rabbit_chop_length = 0; default 1)'
   end
   local okr, EM = pcall(radiant.mods.require, 'radiant.modules.effects.effect_manager')
   if not okr or type(EM) ~= 'table' or not same_span(EM.get_effect_json, EM_FILE, 71, 81) or type(EM._get_effect_path) ~= 'function' then
      return 'EffectManager.get_effect_json is not the stock one (' .. EM_FILE .. ':71-81)'
   end
   local checked = setmetatable({}, { __mode = 'k' })              -- effect JSON tables already looked at
   local n = { fixed = 0 }
   stonehearth_expanded_ace._rabbit_chop_length = n                     -- (offline test)
   local orig = EM.get_effect_json
   EM.get_effect_json = function(self, effect_name, effect_path)
      local effect = orig(self, effect_name, effect_path)
      if type(effect) == 'table' and not checked[effect] then
         checked[effect] = true
         local okp, path = pcall(function() return effect_path or self:_get_effect_path(effect_name) end)
         if okp and type(path) == 'string' and path:find('rabbit_biped/effects/chop_block_[23]%.json$') then
            local tracks = effect.tracks
            local t = type(tracks) == 'table' and tracks.sound2
            if type(t) == 'table' and t.type == nil then
               tracks.sound2 = nil
               n.fixed = n.fixed + 1
               log(string.format('rabbit_chop_length: %s: dropped its typeless "sound2" track (start %s ms) from the effect length',
                     path, tostring(t.start_time)))
            end
         end
      end
      return effect
   end
   log('rabbit_chop_length: on (the rabbit iron / steel axe chop lasts as long as its animation and sound)')
end

-- PATCH 39 (GAMEPLAY change; opt-in, play test) --------------------------------------------------------------------------
-- Dev-comment #5 (docs\dev_comment_bugs.md). A gift letter (donation-dialog encounter) with an expiration_timeout: stock
-- removes the bulletin when its timer fires and never tells the encounter, so the quest's next step is lost. ACE fixed
-- that: ace_bulletin.lua:25-30 fires 'stonehearth:bulletin:on_remove_bulletin_timer' (async) before stock's removal, and
-- ace_donation_dialog_encounter.lua:8-90 start listens once for it (:76) and runs the encounter's _destroy_bulletin
-- (stock donation_dialog_encounter.lua:154-163: trigger_next_encounter). But the listener is a plain Lua field made only in
-- start(): after a save and load while a letter is pending it is gone, and the expiry drops the out-edge again (e.g. the
-- Amberstone reputation point of 12_heirbloom_outro_repeated). With mods.stonehearth_expanded_bugfix.gift_letter_expiry = true (one key
-- for both parts; stonehearth_expanded_bugfix's stock part stands down when ACE is installed) the encounter's activate (stock :21-23,
-- which ACE leaves alone; it runs on load, and on a new encounter before start) makes the same listener again when the
-- encounter still holds its bulletin and has none: the same event, the same handler, the same field, so ACE's destroy
-- (ace_donation_dialog_encounter.lua:117-124) still cleans it up. A letter with no expiry never fires the event, so the
-- extra listener does nothing there. Saves: nothing written. A letter that expired in an earlier session left its node
-- waiting; PATCH 71 (its own switch) moves such a node on at load. With The Hunter (Workshop 2232330782) its start is live
-- and makes no listener at all, so the same listener is also made right after that start for a letter with an expiry,
-- as ACE's start does (:75-77). And ACE's destroy reaches stock's destroy again (see below).
local DONATION_STOCK_FILE = 'stonehearth/services/server/game_master/controllers/encounters/donation_dialog_encounter.lua'
local DONATION_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_donation_dialog_encounter.lua'
local BULLETIN_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_bulletin.lua'
local UNCLASSLIB_FILE = 'radiant/lib/unclasslib.lua'              -- ACE's, in place of radiant's (either chunk name matches)
local HUNTER_DDE_FILE = 'hunter/monkey_patches/hunter_donation_dialog_encounter.lua'   -- The Hunter, Workshop 2232330782
local GIFT_EVENT = 'stonehearth:bulletin:on_remove_bulletin_timer'
local gift_expiry_activate                                         -- PATCH 39's activate wrapper, once it is on (PATCH 71)

local function fix_gift_letter_expiry()
   local okc, mode = true, flag('mods.stonehearth_expanded_bugfix.gift_letter_expiry', true)
   if not okc or mode ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.gift_letter_expiry = false; default true)'
   end
   local okd, DDE = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.encounters.donation_dialog_encounter')
   local okb, B = pcall(radiant.mods.require, 'stonehearth.services.server.bulletin_board.bulletin')
   if not okd or type(DDE) ~= 'table' or not okb or type(B) ~= 'table' then
      return 'DonationDialogEncounter / Bulletin not found'
   end
   -- ACE's class library (stonehearth_ace/radiant/lib/unclasslib.lua:83-89, 284-295) keeps a class's own destroy as
   -- __user_destroy and answers Class.destroy with its wrapper (see PATCH 21), so in game ACE's destroy is found there;
   -- the first in-game check (runs\_devfix\20261121_210644) stood down because this read Class.destroy
   local ace_destroy = rawget(DDE, '__user_destroy') or DDE.destroy
   local function where(f)
      if type(f) ~= 'function' or not debug or not debug.getinfo then
         return type(f)
      end
      local okg, info = pcall(debug.getinfo, f, 'S')
      if not okg or type(info) ~= 'table' then
         return 'function (no debug info)'
      end
      return tostring(info.source) .. ':' .. tostring(info.linedefined) .. '-' .. tostring(info.lastlinedefined)
   end
   -- The Hunter (Workshop 2232330782, depends on ACE) mixes its own start into the class at the same
   -- 'stonehearth_ace:server:required_loaded' as this apply, always after ACE's patching, so in a game with it Hunter's
   -- start is the live one, and whether this apply sees ACE's or Hunter's start depends on the listeners' hash order
   -- (the diag run runs\_devfix\giftdiag_20261121_225300 saw both, one per boot). Hunter's start is stock's start with
   -- its own loot handling and makes no expiry listener (ACE's :75-77), so with it ACE's fix is gone even without a load.
   -- Either start is accepted here; which one is live is settled at the first encounter's activate, after every mod's
   -- patching.
   local function start_kind(f)
      if same_span(f, DONATION_ACE_FILE, 8, 90) then
         return 'ace'
      elseif same_span(f, HUNTER_DDE_FILE, 7, 127) then
         return 'hunter'
      end
      return nil
   end
   if not start_kind(DDE.start) or not same_span(ace_destroy, DONATION_ACE_FILE, 117, 124) then
      return 'DonationDialogEncounter is not ACE 0.9.6.21b\'s (ace_donation_dialog_encounter.lua:8-90 or The Hunter\'s start'
         .. ' hunter_donation_dialog_encounter.lua:7-127; 117-124 as __user_destroy; found start ' .. where(DDE.start)
         .. ', __user_destroy ' .. where(rawget(DDE, '__user_destroy')) .. ', destroy ' .. where(DDE.destroy) .. ')'
   end
   if not same_span(DDE.activate, DONATION_STOCK_FILE, 21, 23) or not same_span(DDE._destroy_bulletin, DONATION_STOCK_FILE, 154, 163) then
      return 'DonationDialogEncounter activate / _destroy_bulletin are not the stock ones (' .. DONATION_STOCK_FILE .. ':21-23, 154-163)'
   end
   if not same_span(B._on_remove_bulletin_timer, BULLETIN_ACE_FILE, 25, 30) then
      return 'Bulletin:_on_remove_bulletin_timer is not ACE 0.9.6.21b\'s (ace_bulletin.lua:25-30)'
   end
   -- ACE's own slip, same key: ace_donation_dialog_encounter.lua:116 keeps DonationDialogEncounter.destroy as
   -- _ace_old_destroy when its file loads, and in an ACE game that is the class library's wrapper (unclasslib.lua:285-295),
   -- not stock's destroy (:168-175). ACE's destroy then calls a wrapper that returns at once (__destroyed is already set),
   -- so stock's destroy never runs: a letter still pending when its encounter is destroyed stays on the board. When
   -- _ace_old_destroy is that wrapper, it becomes stock's destroy, line for line (stock's own function is no longer on the
   -- class once ACE's destroy took its place; the file is pinned by the spans above and stop at 165-166). Without ACE's
   -- class library _ace_old_destroy is stock's destroy itself and is left alone.
   local fix_old_destroy = same_span(rawget(DDE, '_ace_old_destroy'), UNCLASSLIB_FILE, 285, 295)
   if fix_old_destroy and not same_span(DDE.stop, DONATION_STOCK_FILE, 165, 166) then
      return 'DonationDialogEncounter stop is not the stock one (' .. DONATION_STOCK_FILE .. ':165-166; destroy expected at 168-175)'
   end
   if fix_old_destroy then
      local removed = 0
      DDE._ace_old_destroy = function(self)                         -- stock donation_dialog_encounter.lua:168-175
         local bulletin = self._sv.bulletin
         if bulletin then
            stonehearth.bulletin_board:remove_bulletin(bulletin)
            self._sv.bulletin = nil
            self.__saved_variables:mark_changed()
            removed = removed + 1
            stonehearth_expanded_ace._gift_letter_destroyed = removed  -- (offline test)
            if removed == 1 or removed % 100 == 0 then
               log(string.format('gift_letter_expiry: an encounter destroyed with its letter pending removed the letter, as stock does (%d times)', removed))
            end
         end
      end
   end
   local stock_activate = DDE.activate
   local n, n_start = 0, 0
   local function listen(self)
      -- the listener ACE's start makes (ace_donation_dialog_encounter.lua:76): same event, handler and field, so ACE's
      -- destroy (117-124) cleans it up
      local bulletin = self._sv and self._sv.bulletin
      if bulletin and not self._active_duration_listener then
         self._active_duration_listener = radiant.events.listen_once(bulletin, GIFT_EVENT, self, self._destroy_bulletin)
         return true
      end
      return false
   end
   local live                                                      -- 'ace' / 'hunter' / false, at the first activate
   local function settle()
      if live ~= nil then
         return live
      end
      live = start_kind(DDE.start) or false
      if live == 'hunter' then
         local hunter_start = DDE.start
         DDE.start = function(self, ctx, info, ...)
            local r = hunter_start(self, ctx, info, ...)
            if type(info) == 'table' and info.expiration_timeout and listen(self) then   -- as ACE's :75-77
               n_start = n_start + 1
               stonehearth_expanded_ace._gift_letter_start = n_start   -- (offline test)
               if n_start == 1 or n_start % 100 == 0 then
                  log(string.format('gift_letter_expiry: a new gift letter with an expiry got ACE\'s expiry listener after The Hunter\'s start (%d times)', n_start))
               end
            end
            return r
         end
         log('gift_letter_expiry: The Hunter\'s start is the live one (it makes no expiry listener); the listener is made after it')
      elseif not live then
         log('gift_letter_expiry: stood down at the first encounter: its start is ' .. where(DDE.start) .. ', neither ACE\'s nor The Hunter\'s')
      end
      return live
   end
   DDE.activate = function(self, ...)
      local r = stock_activate(self, ...)                          -- stock's activate, unchanged
      if settle() and listen(self) then                            -- made again after a load
         n = n + 1
         stonehearth_expanded_ace._gift_letter_expiry = n         -- (offline test)
         if n == 1 or n % 100 == 0 then
            log(string.format('gift_letter_expiry: a pending gift letter was loaded; its expiry listener is back (%d times)', n))
         end
      end
      return r
   end
   gift_expiry_activate = DDE.activate                             -- PATCH 71 accepts this wrapper of stock's activate
   log('gift_letter_expiry: on (a gift letter that expires unopened after a load still moves its quest on)'
       .. (fix_old_destroy and '; ACE\'s destroy reaches stock\'s destroy again (ace_donation_dialog_encounter.lua:116)' or ''))
end

-- PATCH 71 (GAMEPLAY change, changes an old save's quest state; opt-in, play test) ---------------------------------------
-- Decision 16 (docs\decisions_pending.md; the follow-up of dev-comment #5), the ACE side of stonehearth_expanded_bugfix's
-- gift_letter_expired_repair (one key, mods.stonehearth_expanded_bugfix.gift_letter_expired_repair; that part stands down in ACE
-- games). In an ACE game a gift letter's expiry was lost whenever a load came between the letter and its expiry (ACE's
-- listener lived only in start; PATCH 39 makes it again from now on), and with The Hunter (Workshop 2232330782) even
-- without a load (its start makes none). The expiry then ran only the removal (ace_bulletin.lua:25-30 fires the event
-- nobody hears, then stock's bulletin.lua:150-155), so the encounter keeps holding a letter that is off the board with no
-- timer left, for good: the quest's next step never comes. The repair is the stock part's: each donation-dialog
-- encounter the load restores is noted at activate (stock :21-23, or PATCH 39's wrapper of it; neither ACE nor The
-- Hunter changes activate or _destroy_bulletin, so either start may be the live one), at radiant:game_loaded those in
-- that state are taken (off the board: bulletin_board_service.lua:131-139 get_bulletin of its id is nil, which ACE
-- leaves to stock; no timer: _sv.active_duration_timer nil, bulletin.lua:142-148; the town still there), and on the next
-- game loop each one still holding that same letter runs stock's _destroy_bulletin (154-163) once: the next encounter is
-- triggered. A script error in one is logged and the others still run. ACE-specific: PATCH 39 (when on) gave such an
-- encounter ACE's expiry listener again at activate, on a letter whose timer is gone, so it can never fire; it is removed
-- first, as ACE's destroy (117-124) would. A letter still on the board, or with its timer still set, is left alone.
-- Each load logs how many moved on. Saves: nothing is written; the quest that moved on is in the save only once the
-- player saves.
-- With AOC (docs\aoc_best_of.md, 2026-12-05 look): left as it is. AOC's V-518 (PATCH 39's twin) wraps
-- _on_remove_bulletin_timer and _destroy_bulletin, so this repair's pins refuse when AOC loaded first, and when ours loaded
-- first V-518 still installs and the identity test at the repair finds nothing. Making it exact needs the repair to
-- accept V-518's functions at game_loaded; not done yet.
local BULLETIN_STOCK_FILE = 'stonehearth/services/server/bulletin_board/bulletin.lua'
local BOARD_STOCK_FILE = 'stonehearth/services/server/bulletin_board/bulletin_board_service.lua'

local function fix_gift_letter_expired_repair()
   local okc, mode = true, flag('mods.stonehearth_expanded_bugfix.gift_letter_expired_repair', true)
   if not okc or mode ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.gift_letter_expired_repair = false; default true)'
   end
   local okd, DDE = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.encounters.donation_dialog_encounter')
   local okb, B = pcall(radiant.mods.require, 'stonehearth.services.server.bulletin_board.bulletin')
   if not okd or type(DDE) ~= 'table' or not okb or type(B) ~= 'table' then
      return 'DonationDialogEncounter / Bulletin not found'
   end
   local stock_or_39 = same_span(DDE.activate, DONATION_STOCK_FILE, 21, 23) or (gift_expiry_activate ~= nil and DDE.activate == gift_expiry_activate)
   if not stock_or_39 or not same_span(DDE._destroy_bulletin, DONATION_STOCK_FILE, 154, 163) then
      return 'DonationDialogEncounter activate / _destroy_bulletin are not the stock ones (' .. DONATION_STOCK_FILE
         .. ':21-23 or PATCH 39\'s wrapper of it, 154-163)'
   end
   if not same_span(B.get_id, BULLETIN_STOCK_FILE, 37, 39) or not same_span(B._stop_duration_timer, BULLETIN_STOCK_FILE, 142, 148)
      or not same_span(B._on_remove_bulletin_timer, BULLETIN_ACE_FILE, 25, 30) then
      return 'Bulletin is not ACE 0.9.6.21b\'s (' .. BULLETIN_STOCK_FILE .. ':37-39, 142-148; ace_bulletin.lua:25-30)'
   end
   local inner_activate, destroy_bulletin = DDE.activate, DDE._destroy_bulletin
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
      if not same_span(board and board.get_bulletin, BOARD_STOCK_FILE, 131, 139) or board:get_bulletin(bsv.id) ~= nil then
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
      local r = inner_activate(self, ...)                          -- stock's activate (or PATCH 39's wrapper), unchanged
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
            stonehearth_expanded_ace._gift_letter_expired_repair = 0  -- (offline test)
            log(string.format('gift_letter_expired_repair: %d gift-letter encounters loaded; none waits on a letter that expired unopened', n_loaded))
            return
         end
         radiant.on_game_loop_once('stonehearth_expanded gift_letter_expired_repair', function()
               local ran, failed, why, unlistened = 0, 0, nil, 0
               for _, s in ipairs(stuck) do
                  local okx, b = pcall(expired_letter, s.e)
                  if okx and b == s.b then                          -- not answered, destroyed or moved on meanwhile
                     ran = ran + 1
                     local l = s.e._active_duration_listener        -- PATCH 39's, on a letter that can never fire
                     if l then
                        s.e._active_duration_listener = nil
                        pcall(function() l:destroy() end)
                        unlistened = unlistened + 1
                     end
                     local ok, err = pcall(s.e._destroy_bulletin, s.e)   -- stock's next step, once
                     if not ok then
                        failed = failed + 1
                        why = why or tostring(err)
                     end
                  end
               end
               stonehearth_expanded_ace._gift_letter_expired_repair = ran   -- (offline test)
               log(string.format('gift_letter_expired_repair: %d of %d gift-letter encounters loaded waited on a letter that expired unopened; %d ran their next quest step once (%d dead expiry listeners removed)%s',
                     #stuck, n_loaded, ran, unlistened, failed > 0 and (' (' .. failed .. ' raised a script error: ' .. why .. ')') or ''))
            end)
      end)
   log('gift_letter_expired_repair: on (at load, a quest left waiting by a gift letter that expired unopened takes its next step once)')
end

-- PATCH 70 (GAMEPLAY change; opt-in, play test) --------------------------------------------------------------------------
-- Decision 17 (docs\decisions_pending.md; the follow-up of dev-comment #6), the ACE side of stonehearth_expanded_bugfix's
-- jungle_day_repeat (one key, mods.stonehearth_expanded_bugfix.jungle_day_repeat; that part stands down in ACE games). The Cheer
-- hearth (stock cheer_town_bonus.lua:27-42, which ACE leaves alone) adds a deity buff at 06:00; Jungle Day (stock
-- jungle_day_buff.lua:3-13) divides the current weather's crop growth time by 3 when it is added. Picked again the next
-- morning while the first one still runs, ACE's Buff:on_repeat_add (ace_buff.lua:264-309) renews the timer and returns
-- for renew_duration (:277-282), as stock's does, so the second day's new weather (switched at stock's 04:30) keeps x1:
-- no crop bonus that day. Now, after ACE's renew of the Jungle Day buff, the current weather gets stock's divide (:10-11,
-- with its growth-rate event), but only while its multiplier is still its weather JSON's own value (ACE's weather state
-- copies it from the JSON through stock's create and never changes it; a missing one counts as 1, as in stock). A
-- weather that already holds the divide is left alone, so it never goes to 9x: the first add, a restore without
-- jungle_day_restore, ACE's own on_repeat_add call for extra stacks right after a first add (ace_buff.lua:68-72), a
-- renew on the same weather. A load renews nothing, so with jungle_day_restore on a load keeps the 3x on either day.
-- Any other buff: ACE's code unchanged. Saves: the divided multiplier is in the weather state, as stock's own divide is.
-- With AOC (docs\aoc_best_of.md, aoc-best-of-3: AOC kept): AOC's V-369 (aoc/patches/v369_sproutingowner.lua), the better
-- fix of the Jungle Day load bug (stonehearth_expanded_bugfix jungle_day_restore stands down for it in ACE games), keeps
-- the 3x in ACE's growth getter for as long as the buff lives, so a renewed buff keeps it on the next day's weather too:
-- it fixes this bug as well (also for the hour and a half between the 04:30 weather switch and the 06:00 renew, which
-- ours leaves at 1x). Ours on top would divide that weather again (9x). So with AOC installed ours stands down in either
-- load order, and AOC's V-634 (another bug; it pins Buff:on_repeat_add, which ours wrapped first) installs too. The first
-- game loop logs whether V-369 holds Buff's script controller.
local JUNGLE_URI = 'stonehearth:buffs:deity_town_bonus:jungle_day'
local BUFF_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_buff.lua'

local function fix_jungle_day_repeat()
   local okc, mode = true, flag('mods.stonehearth_expanded_bugfix.jungle_day_repeat', true)
   if not okc or mode ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.jungle_day_repeat = false; default true)'
   end
   if rawget(_G, 'aoc') ~= nil then
      return aoc_watch.add('jungle_day_repeat', 'V-369', 'Buff:_create_script_controller (its Jungle Day takeover)', 'v369_sproutingowner.lua',
            function() return radiant.mods.require('stonehearth.components.buffs.buff')._create_script_controller end)
   end
   local okj, json = pcall(radiant.resources.load_json, JUNGLE_URI, true, false)
   if not okj or type(json) ~= 'table' or json.repeat_add_action ~= 'renew_duration' then
      return 'the Jungle Day buff is not the stock one (' .. JUNGLE_URI .. ' with repeat_add_action renew_duration)'
   end
   local okb, B = pcall(radiant.mods.require, 'stonehearth.components.buffs.buff')
   if not okb or type(B) ~= 'table' then
      return 'Buff not found'
   end
   if not same_span(B.on_repeat_add, BUFF_ACE_FILE, 264, 309, 266, 311) then
      return 'Buff:on_repeat_add is not ACE 0.9.6.21b\'s or 0.9.6.22\'s (' .. BUFF_ACE_FILE .. ':264-309 / 266-311)'
   end
   local ace_repeat = B.on_repeat_add
   local n, kept = 0, 0
   B.on_repeat_add = function(self, ...)
      local r = ace_repeat(self, ...)                              -- ACE's renew, unchanged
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
         stonehearth_expanded_ace._jungle_day_repeat_kept = kept     -- (offline test)
         if kept == 1 or kept % 100 == 0 then
            log(string.format('jungle_day_repeat: Jungle Day renewed on a weather that already has its 3x (multiplier %s); left as it is (%d times)', tostring(cur), kept))
         end
         return r
      end
      wsv.plant_growth_time_multiplier = cur / 3                     -- stock jungle_day_buff.lua:10
      n = n + 1
      stonehearth_expanded_ace._jungle_day_repeat = n               -- (offline test)
      if n == 1 or n % 100 == 0 then
         log(string.format('jungle_day_repeat: Jungle Day picked again; the new day\'s weather gets its 3x crop growth too (multiplier %s -> %s) (%d times)',
               tostring(cur), tostring(wsv.plant_growth_time_multiplier), n))
      end
      radiant.events.trigger(radiant, 'stonehearth:growth_rate_may_have_changed')   -- stock jungle_day_buff.lua:11
      return r
   end
   log('jungle_day_repeat: on (a Jungle Day picked again the next day gives that day\'s weather its 3x crop growth too)')
end

-- PATCH 54 (exact; opt-in) -----------------------------------------------------------------------------------------------
-- Forum cross-check (docs\forum_dev_notes.md 2b #12). ACE's own encounter script data/gm/campaigns/game_events/arcs/trigger/
-- game_events/encounters/add_lone_wanderer.lua keeps the fallback spawn spot in a plain field, set only in
-- _find_spawn_location (:71-78, from start). The searcher it makes is saved and resumes after a load, and its callback
-- (:35-45) then checks are_strictly_connected(location, nil, 0) (:64) or, on 'abort', places the wanderer at nil (:41).
-- With mods.stonehearth_expanded_bugfix.immigrant_fallback_restore = true (the same key as stonehearth_expanded_bugfix's stock add_citizen part), a
-- callback that finds no fallback spot first works it out with ACE's own _get_fallback_spawn_location (:23-33), as
-- _find_spawn_location does; then ACE's callback runs unchanged. With the field set nothing changes.
local WANDERER_FILE = 'stonehearth_ace/data/gm/campaigns/game_events/arcs/trigger/game_events/encounters/add_lone_wanderer.lua'

local function fix_wanderer_fallback_restore()
   local okc, mode = true, flag('mods.stonehearth_expanded_bugfix.immigrant_fallback_restore', true)
   if not okc or mode ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.immigrant_fallback_restore = false; default true)'
   end
   local ok, W = pcall(radiant.mods.load_script, WANDERER_FILE)
   if not ok or type(W) ~= 'table' then
      return 'AddLoneWanderer not found'
   end
   if not same_span(W._find_location_callback, WANDERER_FILE, 35, 45) or not same_span(W._get_fallback_spawn_location, WANDERER_FILE, 23, 33)
         or not same_span(W._find_spawn_location, WANDERER_FILE, 71, 78) then
      return 'AddLoneWanderer is not ACE 0.9.6.21b\'s (add_lone_wanderer.lua:23-45, 71-78)'
   end
   local ace_cb = W._find_location_callback
   local n = 0
   W._find_location_callback = function(self, op, location)
      if self._fallback_location == nil and self._sv and self._sv.player_id and (op == 'check_location' or op == 'abort') then
         self._fallback_location = self:_get_fallback_spawn_location()   -- as _find_spawn_location does (:72)
         n = n + 1
         stonehearth_expanded_ace._wanderer_fallback_restore = n     -- (offline test)
         if n == 1 or n % 100 == 0 then
            log(string.format('wanderer_fallback_restore: a lone wanderer search resumed after a load; its fallback spawn spot was worked out again (%s; %d times)',
                  tostring(self._fallback_location), n))
         end
      end
      return ace_cb(self, op, location)                                -- ACE's callback, unchanged
   end
   log('wanderer_fallback_restore: on (a lone wanderer search resumed after a load gets its fallback spawn spot back)')
end

-- PATCH 55 (error path; opt-in) ------------------------------------------------------------------------------------------
-- Forum cross-check (docs\forum_dev_notes.md 2b #13; forum t/36326, t/38093). ACE overrides
-- stonehearth/ai/actions/feed_pasture_adjacent_action.lua with its own copy; its run (:39-61) drops the feed where the
-- carried feed is (:50 get_world_grid_location(feed), :54), never checked; stock's shepherd_pasture_component.lua:63-75
-- (which ACE's restore calls first) only deletes feed outside the pasture at load. With mods.stonehearth_expanded_bugfix.pasture_feed_spot
-- = true (the same key as stonehearth_expanded_bugfix's stock part, which stands down here because the file is ACE's), the spot is
-- checked against those same bounds (the pasture inflated by 1 block, :68-70): inside, ACE's spot and ACE's run call for
-- call; outside or nowhere, the feed goes where stock puts a new animal in the pasture, find_placement_point(
-- get_center_point(), 0, 2) (:178-184, :587; ACE keeps get_center_point), and it is logged. The run below is ACE's 39-61
-- with that one check at :50.
local FEED_ACE_FILE = 'stonehearth_ace/ai/actions/feed_pasture_adjacent_action.lua'

local function fix_pasture_feed_spot_ace()
   local okc, mode = true, flag('mods.stonehearth_expanded_bugfix.pasture_feed_spot', true)
   if not okc or mode ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.pasture_feed_spot = false; default true)'
   end
   local F
   for _, uri in ipairs({ 'stonehearth:actions:shepherd:feed_pasture_adjacent', 'stonehearth/ai/actions/feed_pasture_adjacent_action.lua' }) do
      local ok, obj = pcall(radiant.mods.load_script, uri)
      if ok and type(obj) == 'table' then F = obj; break end
   end
   if type(F) ~= 'table' then
      return 'FeedPastureAdjacent not found'
   end
   if not same_span(F.run, FEED_ACE_FILE, 39, 61) then
      return 'FeedPastureAdjacent is not ACE 0.9.6.21b\'s (feed_pasture_adjacent_action.lua:39-61)'
   end
   local okq, item_quality_lib = pcall(radiant.mods.require, 'stonehearth_ace.lib.item_quality.item_quality_lib')
   if not okq or type(item_quality_lib) ~= 'table' or type(item_quality_lib.copy_quality) ~= 'function' then
      return 'ACE item_quality_lib not found'
   end
   local Cube3, Point3 = _radiant.csg.Cube3, _radiant.csg.Point3
   local function spot(pasture, pasture_component, feed_location)   -- shepherd_pasture_component.lua:68-70, else :587
      local origin = radiant.entities.get_world_grid_location(pasture)
      local size = pasture_component:get_size()
      if not origin or not size then
         return feed_location, false
      end
      local world_bounds = Cube3(Point3(-1, 0, -1), Point3(size.x + 1, 1, size.z + 1)):translated(origin)
      if feed_location and world_bounds:contains(feed_location) then
         return feed_location, false
      end
      return radiant.terrain.find_placement_point(pasture_component:get_center_point(), 0, 2), true
   end
   local n = 0
   F.run = function(self, ai, entity, args)                            -- ACE's run (39-61), the drop spot checked at :50
      local pasture = args.pasture
      local feed = args.feed
      if not self:_is_correct_feed(feed, pasture) then
         ai:abort('not carrying the correct type of feed')
         return
      end
      ai:execute('stonehearth:run_effect', { effect = 'fiddle' })

      local pasture_component = pasture:get_component('stonehearth:shepherd_pasture')
      local feed_uri = feed:get_uri()
      local feed_location, moved = spot(pasture, pasture_component, radiant.entities.get_world_grid_location(feed))
      if moved then
         n = n + 1
         stonehearth_expanded_ace._pasture_feed_spot_ace = n          -- (offline test)
         if n == 1 or n % 100 == 0 then
            log(string.format('pasture_feed_spot_ace: %s would have dropped feed outside %s; put by the pasture centre at %s instead (%d times)',
                  tostring(entity), tostring(pasture), tostring(feed_location), n))
         end
      end

      local feed_on_ground = radiant.entities.create_entity(feed_uri..":ground", { owner = entity })
      item_quality_lib.copy_quality(feed, feed_on_ground)
      radiant.terrain.place_entity_at_exact_location(feed_on_ground, feed_location)
      pasture_component:set_feed(feed_on_ground)

      radiant.events.trigger_async(entity, 'stonehearth:feed_pasture', {pasture = pasture})

      ai:unprotect_argument(feed)
      radiant.entities.destroy_entity(feed)
   end
   log('pasture_feed_spot_ace: on (feed that would land outside its pasture goes by the pasture centre)')
end

-- PATCH 53 (exact; opt-in until measured) --------------------------------------------------------------------------------
-- docs\ai_cost.md section 3, item 4. ACE's follow_path run (monkey_patches/ace_follow_path_action.lua:18-174, which
-- replaces the stock run) calls self._mover:get_path_points() in its pursuing-changed callback, once at the start and
-- again every time the mover moves on to its next path point. Each call is the engine's FollowPath::get_path_points
-- (0xE9D750): it turns the mover's whole point list (the member at +0xF8) into a new Lua table of new Point3s. The list
-- is set when the mover is made and never changes. The engine's only writer of +0xF8 in the FollowPath code is its
-- constructor, and the Lua version (stonehearth/ai/lib/follow_path.lua) sets self._points only in __init. The callback
-- only reads the table: two neighbouring points for the ladder test, then pathfinder_component:set_current_path, which
-- copies the points it keeps into a new table (the client's path preview reads that table, unchanged).
-- With mods.stonehearth.stonehearth_expanded_path_points_reuse = 1, run is ACE's function line for line, except that the callback
-- reads the points once per mover and reuses that table for the mover's later steps. 2 = verify: it also reads them
-- every step, compares them point by point and logs any difference (it never happened offline). ACE's file-level
-- values are made again the same way. The logger gets ACE's category 'stonehearth_ace.follow_path' and that category's
-- level (see below: the game's loadstring drops chunk names, so it cannot come from a chunk named after ACE's file).
local FPA_FILE = 'stonehearth/ai/actions/follow_path_action.lua'
local ACE_FPA_FILE = 'stonehearth_ace/monkey_patches/ace_follow_path_action.lua'
local function fix_path_points_reuse()
   local log_fix = log   -- this mod's log (the name log is ACE's logger below, as in ACE's run)
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   local okc, mode = true, switch('stonehearth_expanded_path_points_reuse', 1, nil, upto(0, 2))
   mode = okc and tonumber(mode) or 0
   if mode ~= 1 and mode ~= 2 then
      return 'off (mods.stonehearth.stonehearth_expanded_path_points_reuse = 0; default 1; 2 = verify)'
   end
   local okl, FPA = pcall(radiant.mods.load_script, FPA_FILE)
   if not okl or type(FPA) ~= 'table' or not same_span(FPA.run, ACE_FPA_FILE, 18, 174) then
      return 'FollowPathAction:run is not ACE 0.9.6.21b\'s (' .. ACE_FPA_FILE .. ':18-174)'
   end
   -- ACE's file-level values (ace_follow_path_action.lua:1-11), made the same way. ACE's logger is
   -- radiant.log.create_logger('follow_path') in ACE's file: category 'stonehearth_ace.follow_path'. A chunk named after
   -- ACE's file cannot make it: the game's loadstring (stonehearthd 0xC68890) calls luaL_loadstring and drops the chunk
   -- name, so create_logger's module lookup finds no '@' source and falls back to 'c' (2026-11-22 verify run:
   -- "category c.follow_path", the patch stood down). The logger is a plain table (radiant/modules/log.lua
   -- create_logger): its methods read _category, _prefix and _entity, and set_log_level makes the level functions from
   -- the level. So a logger made here, given ACE's category, a clear prefix / entity and ACE's category's level, is the
   -- logger ACE's file holds. (Made in this file, its own category is this mod's: no other code returns loggers to it.)
   local ACE_FP_CATEGORY = 'stonehearth_ace.follow_path'
   local fp_log = radiant.log.create_logger('follow_path')
   if type(fp_log) ~= 'table' or type(fp_log.set_log_level) ~= 'function' or type(fp_log.write) ~= 'function'
         or type(radiant.log.get_log_level) ~= 'function' then
      return "could not make ACE's follow_path logger (radiant.log is not stock's)"
   end
   fp_log._category = ACE_FP_CATEGORY
   fp_log._prefix = nil
   fp_log._entity = nil
   fp_log._log_level = radiant.log.get_log_level(ACE_FP_CATEGORY)
   fp_log:set_log_level(fp_log._log_level)
   local log = fp_log
   local build_util = radiant.mods.require('stonehearth.lib.build_util')
   local FollowPath = radiant.mods.require('stonehearth.ai.lib.follow_path')
   local Point3 = _radiant.csg.Point3
   local get_parent = radiant.entities.get_parent
   local get_root_entity = radiant.entities.get_root_entity
   local get_world_speed = radiant.entities.get_world_speed
   local get_posture = radiant.entities.get_posture
   if type(build_util) ~= 'table' or FollowPath == nil then
      return 'build_util / FollowPath not found'
   end

   local announce = first_run('path_points_reuse')
   local stats = { reused = 0, checked = 0, differ = 0 }
   stonehearth_expanded_ace._path_points_reuse = stats            -- (offline test)
   local WEAK_VALUES = { __mode = 'v' }

   -- Mover census (diagnostic, off by default: mods.stonehearth.stonehearth_expanded_mover_census = 1). Every mover this
   -- run makes goes into a weak-key table, so the table holds only movers something else still keeps alive. Every 5 min
   -- (real time) it logs "mover census: N alive of M made". N stays near the walking hearthlings when movers are freed and
   -- grows with M when they leak. One table write per walk; the count walks the table once per 5 min.
   local census_add
   if switch('stonehearth_expanded_mover_census', 0) == 1 then
      local census_movers = setmetatable({}, { __mode = 'k' })
      local census_made, census_last = 0, nil
      local function census_count()
         local live = 0
         for _ in pairs(census_movers) do live = live + 1 end
         return live, census_made
      end
      stonehearth_expanded_ace._mover_census = census_count       -- (offline test)
      census_add = function(mover)
         if mover == nil then return end
         census_movers[mover] = true
         census_made = census_made + 1
         local ok, now = pcall(radiant.get_realtime)
         if not ok or type(now) ~= 'number' then return end
         if census_last == nil then census_last = now end
         if now - census_last >= 300 then
            census_last = now
            local live, made = census_count()
            log_fix(string.format('path_points_reuse: mover census: %d alive of %d made (weak table; movers freed by the GC drop out)', live, made))
         end
      end
      log_fix('path_points_reuse: mover census on (mods.stonehearth.stonehearth_expanded_mover_census = 1; a line every 5 min)')
   end
   local function same_points(a, b)
      if #a ~= #b then return false end
      for i = 1, #a do
         if a[i] ~= b[i] then return false end
      end
      return true
   end
   local on_reuse = function(mover, points)
      announce()
      stats.reused = stats.reused + 1
      if mode == 2 then
         stats.checked = stats.checked + 1
         if not same_points(mover:get_path_points(), points) then
            stats.differ = stats.differ + 1
            if stats.differ <= 5 or stats.differ % 1000 == 0 then
               log_fix(string.format('path_points_reuse VERIFY: a mover\'s path points changed after it was made (%d of %d checked steps)', stats.differ, stats.checked))
            end
         end
         if stats.checked % 100000 == 0 then
            log_fix(string.format('path_points_reuse VERIFY: %d steps checked, %d differed', stats.checked, stats.differ))
         end
      end
   end

   -- ACE 0.9.6.21b ace_follow_path_action.lua:18-174, line for line; only the PATCH 53 lines differ
   local function run(self, ai, entity, args)
      local parent = get_parent(entity)

      if parent ~= get_root_entity() then
         local mount_component = parent and parent:get_component('stonehearth:mount')
         local user = mount_component and mount_component:get_user()
         if entity == user then
            log:error('%s auto dismounting from %s', entity, parent)
            mount_component:dismount()
         else
            log:error('%s cannot follow path because it is not a child of the root entity; parent = %s', tostring(entity), tostring(parent))
            ai:abort('cannot follow path because entity is not a child of the root entity')
         end
      end

      local path = args.path

      log:detail('following path: %s', path)
      if path:is_empty() then
         log:detail('path is empty. returning')
         return
      end

      local pathfinder_component = entity:add_component('stonehearth:pathfinder')
      local speed = get_world_speed(entity)
      local arrived = false
      self._is_suspended = false

      local arrived_fn = function()
         arrived = true
         if self._is_suspended then
            self._is_suspended = false
            ai:resume('mover finished')
         end
      end

      local aborted_fn = function(message)
         log:detail('mover aborted (path may no longer be traversable)')
         ai:abort('follow_path mover aborted reason: ' .. tostring(message))
      end

      local unstick_cb = function()
         stonehearth.physics:unstick_entity(entity)
      end

      -- see if the path from prev_point to next_point overlaps a ladder
      local get_ladder_normal = function(prev_point, next_point)
         -- prev_point.y may be > or < next_point.y.  construct_cube3 will work
         -- for either case (the Cube3 constructor will not)
         local cube = _radiant.csg.construct_cube3(prev_point, next_point + Point3(1, 0, 1), 0)
         local entities = radiant.terrain.get_entities_in_cube(cube)
         for id, entity in pairs(entities) do
            local ladder = entity:get_component('stonehearth:ladder')
            if ladder then
               return ladder:get_normal()
            elseif entity:get_component('vertical_pathing_region') then
               -- if there's a vertical_pathing_region component, try to get the normal from the entity's facing
               local rotation = 0
               -- recursively check up until the root entity, adding facing at every step
               while entity and entity ~= radiant.entities.get_root_entity() do
                  rotation = rotation + entity:add_component('mob'):get_facing()
                  entity = get_parent(entity)
               end

               return build_util.rotation_to_normal(rotation)
            end
         end 
         return false;
      end

      -- (PATCH 53: the mover's path points, read once per mover. The mover is held WEAKLY: the engine keeps this callback
      -- as a Lua registry ref inside the C++ FollowPath until the mover is destroyed, so a strong reference to the mover
      -- from here is a cycle through the registry that the collector never frees: every mover leaked, with its Path,
      -- its point vectors and this closure; docs\path_vector_leak.md.)
      local points_ref = setmetatable({}, WEAK_VALUES)
      local mover_points
      local pursuing_changed_cb = function()
         if self._mover then
            local points
            if points_ref.mover == self._mover then
               points = mover_points
               on_reuse(self._mover, points)
            else
               points = self._mover:get_path_points()
               points_ref.mover, mover_points = self._mover, points
            end
            local index = self._mover:get_current_path_index()
            local stop_index = self._mover:get_stop_index()

            local posture_override = nil
            local last_point, next_point = points[index-1], points[index]

            if next_point and last_point then
               -- if we're moving directly up or down and are standing on a 
               -- ladder, switch our posture to stonehearth:climb_ladder_*
               if next_point.x == last_point.x and
                  next_point.z == last_point.z and
                  math.abs(next_point.y - last_point.y) == 1 then
                  local normal = get_ladder_normal(next_point, last_point)
                  if normal then
                     local degrees = build_util.normal_to_rotation(normal:scaled(-1))
                     radiant.entities.turn_to(entity, degrees)
                     if next_point.y > last_point.y then
                        posture_override = 'stonehearth:climb_ladder_up'
                     else
                        posture_override = 'stonehearth:climb_ladder_down'
                     end
                  end
               end
            end
            
            if posture_override ~= self._posture_override then
               if self._posture_override then
                  self._posture_component:unset_posture(self._posture_override)
               end
               if posture_override then
                  self._posture_component:set_posture(posture_override)
               end
               self._posture_override = posture_override
            end
            pathfinder_component:set_current_path(points, index, stop_index)
         end
      end

      self._mover = FollowPath(entity, speed, path)
                        :set_stop_distance(args.stop_distance)
                        :set_arrived_cb(arrived_fn)
                        :set_aborted_cb(aborted_fn)
                        :set_unstick_cb(unstick_cb)
                        :set_pursuing_changed_cb(pursuing_changed_cb)
                        :start()
      if census_add then census_add(self._mover) end

      pathfinder_component:set_mover(self._mover)

      if args.grid_location_changed_cb then
         -- trace entity location before checking early exit, so that we fire the callback at least once
         self._grid_location_trace = radiant.entities.trace_grid_location(entity, 'chase entity')
            :on_changed(function()
                  local stop = args.grid_location_changed_cb()
                  if stop then
                     if self._mover then
                        self._mover:stop()
                        log:debug('grid location changed callback requested stop')
                     end
                     arrived_fn()
                  end
               end)
            :push_object_state()
      end

      if arrived then
         log:detail('mover finished synchronously because entity is already at destination')
      else
         self._posture = get_posture(entity)
         self._posture_listener = radiant.events.listen(entity, 'stonehearth:posture_changed', self, self._on_posture_changed)

         self._animation_mood = self:_get_animation_mood(entity)
         self._mood_listener = radiant.events.listen(entity, 'stonehearth:mood_changed', self, self._on_mood_changed)

         self._speed_listener = radiant.events.listen(entity, 'stonehearth:attribute_changed:speed', self, self._on_speed_changed)
         self:_start_move_effect()

         pursuing_changed_cb()
         self._is_suspended = true
         ai:suspend('waiting for mover to finish')
      end

      -- stop isn't called until all actions in a compound action finish, so stop the effect here now
      self:stop(ai, entity, args)
   end

   FPA.run = run
   log_fix('path_points_reuse: on (' .. (mode == 2 and 'VERIFY: also compares the points every step' or 'a follow-path mover\'s points are read once') .. ')')
end

-- AOC bug list batch 3 (aoc-fixes, 2026-11-21 night). Written from the ACE 0.9.6.21b files and the row descriptions of
-- docs\aoc_vanilla_bugs.md, in our own words (no AOC code).

-- PATCH 65 (error path; on unless mods.stonehearth.stonehearth_expanded_place_on_structure_recheck = 0; AOC list V-1128, catalogue F8) --
-- ACE's PlaceItemOnStructureAdjacent:run (ace_place_carrying_on_structure_adjacent_action.lua:5-108, mixed into the stock
-- action) checks the supporting structure and the carried item before the worker turns and plays the placement
-- animation (two ai:execute calls that yield), and not after. A structure torn down or an item destroyed during that
-- animation then raised in the lines that follow (add_child / "location - get_world_grid_location(structure)" on a
-- structure that is gone, remove_carrying / add_child of an item that is gone), and the error came after remove_carrying,
-- so the carried item was dropped out of the world. Now, right after the animation, the same checks run again: a
-- structure gone ends the placement as ACE's own early check does (ghost destroyed, abort), except for an item that must
-- sit on the terrain (ACE parents it to the root entity, the structure is not used); a carried item gone or
-- swapped ends the action and keeps the ghost (another worker can bring an item). Everything else is ACE's function
-- line for line.
local PLACE_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_place_carrying_on_structure_adjacent_action.lua'

local function fix_place_on_structure_recheck()
   local okc, mode = true, switch('stonehearth_expanded_place_on_structure_recheck', 1)
   if okc and (mode == false or (mode ~= nil and tonumber(mode) == 0)) then
      return 'off (switched off: mods.stonehearth.stonehearth_expanded_place_on_structure_recheck)'
   end
   -- With AOC (docs\aoc_missing_fixes.md, 2026-12-05): AOC's V-936 copy of this function (aoc/patches/v936_envelopeturn.lua)
   -- carries its V-1128 (this bug) and V-936 (a turned item checked unrotated). With PATCH 204 place_turned_envelope on
   -- (default) this copy does both, so ours runs in either load order: ours first, AOC's pin of ACE's lines then skips its
   -- copy; AOC first, ours takes the slot (ACE's own function, read from ACE's module, must be the pinned one; nothing
   -- else of AOC sits in that copy). With 204 off, AOC's copy is the better one and ours stands down while AOC is installed.
   local turn_on = opted_in('stonehearth_expanded_place_turned_envelope', 1)
   if rawget(_G, 'aoc') ~= nil and not turn_on then
      return aoc_watch.add('place_on_structure_recheck', 'V-1128 / V-936', 'PlaceItemOnStructureAdjacent:run', 'v936_envelopeturn.lua',
            function() return radiant.mods.require('stonehearth.ai.actions.place_carrying_on_structure_adjacent_action').run end)
   end
   local okr, POS = pcall(radiant.mods.require, 'stonehearth.ai.actions.place_carrying_on_structure_adjacent_action')
   if not okr or type(POS) ~= 'table' then
      return 'PlaceItemOnStructureAdjacent not found'
   end
   local over_v936 = turn_on and aoc_holds(POS.run, 'v936_envelopeturn.lua')
   if over_v936 then
      local okm, ACEM = pcall(radiant.mods.require, 'stonehearth_ace.monkey_patches.ace_place_carrying_on_structure_adjacent_action')
      if not okm or type(ACEM) ~= 'table' or not same_span(ACEM.run, PLACE_ACE_FILE, 5, 108) then
         return 'AOC\'s V-936 copy holds PlaceItemOnStructureAdjacent:run and ACE\'s own run is not the ACE 0.9.6.21b one ('
               .. PLACE_ACE_FILE .. ':5-108)'
      end
   elseif not same_span(POS.run, PLACE_ACE_FILE, 5, 108) then
      return 'PlaceItemOnStructureAdjacent:run is not the ACE 0.9.6.21b one (' .. PLACE_ACE_FILE .. ':5-108)'
   end
   if over_v936 then
      log('place_on_structure_recheck: AOC loaded first: ours takes PlaceItemOnStructureAdjacent:run from AOC\'s V-936 / V-1128 copy '
            .. '(aoc/patches/v936_envelopeturn.lua; ours does both with place_turned_envelope): AOC\'s twin is off')
   end
   -- PATCH 204 place_turned_envelope (V-936): the envelope test with the item's shape turned as placed (see its section)
   local turn = { on = false, turned = 0 }
   stonehearth_expanded_ace._place_turn = turn
   local turned_ran = first_run('place_turned_envelope')
   local function envelope_region(bregion, ghost, options)
      local region = bregion:get()
      if turn.on and (tonumber(options.rotation) or 0) % 360 ~= 0 then
         local okw, at = pcall(radiant.entities.get_world_grid_location, ghost)
         local loc = options.location
         if okw and at and at.x == loc.x and at.y == loc.y and at.z == loc.z then
            local okt, turned = pcall(radiant.entities.local_to_world, region, ghost)
            if okt and turned then
               turn.turned = turn.turned + 1
               turned_ran()
               return turned
            end
         end
      end
      return region:translated(options.location)                     -- ACE's test (also for an item placed unturned)
   end
   local Point3 = _radiant.csg.Point3
   local n = { structure_gone = 0, item_gone = 0 }
   stonehearth_expanded_ace._place_on_structure_recheck = n           -- (offline test)
   local function structure_there(options)
      return options.structure and options.structure:is_valid() and radiant.entities.get_world_location(options.structure)
   end
   POS.run = function(self, ai, entity, args)                        -- ACE 5-108, the re-check after the animation added
      local ghost = args.ghost
      local ghost_comp = ghost:get_component('stonehearth:ghost_form')
      local options = ghost_comp:get_placement_info()
      if not options or not options.location or not radiant.util.is_a(options.location, Point3) then
         ai:abort('placement cancelled before arriving?')
      end

      local carrying = radiant.entities.get_carrying(entity)
      if not carrying then
         ai:abort('Not actually carrying anything.')
      end
      if not ghost_comp:can_iconic_be_used(carrying:get_uri()) then
         ai:abort('carrying wrong item to place on structure adjacent.')
      end
      local iconic_component = carrying:get_component('stonehearth:iconic_form')
      local root_entity = iconic_component:get_root_entity()
      local requested_quality = ghost_comp:get_requested_quality()
      if requested_quality and radiant.entities.get_item_quality(root_entity) ~= requested_quality then
         ai:abort('carrying wrong item quality to place on structure adjacent.')
      end
      if not structure_there(options) then
         ai:unprotect_argument(ghost)
         radiant.entities.destroy_entity(ghost)
         ai:abort('supporting structure no longer exists')
      end

      if not options.ignore_envelope then
         local rcs = root_entity:get('region_collision_shape')
         if rcs then
            local bregion = rcs:get_region()
            if bregion then
               local region_w = envelope_region(bregion, ghost, options)   -- [stonehearth_expanded] PATCH 204; ACE: bregion:get():translated(options.location)
               local es = radiant.terrain.get_entities_in_region(region_w, function(e)
                     return e:get_uri() == 'stonehearth:build2:entities:envelope'
                  end)
               if not radiant.empty(es) then
                  local town = stonehearth.town:get_town(root_entity)
                  town:remove_town_tasks_on_item(root_entity)
                  town:remove_town_tasks_on_item(carrying)
                  ai:unprotect_argument(ghost)
                  radiant.entities.destroy_entity(ghost)
                  ai:abort('tried placing an item in a building envelope')
               end
            end
         end
      end

      assert(ghost:is_valid())
      assert(root_entity:is_valid())

      local placement_effect = 'work'
      local placement_data = radiant.entities.get_entity_data(root_entity, 'stonehearth:placement')
      if placement_data and placement_data.effect then
         placement_effect = placement_data.effect
      end

      ai:execute('stonehearth:turn_to_face_entity', { entity = ghost })
      ai:execute('stonehearth:run_effect', { effect = placement_effect })

      -- [stonehearth_expanded] the two calls above yield: check again what ACE checked before them. An item that must sit on the
      -- terrain is parented to the root entity below, not to the structure, so a structure gone meanwhile is no error for
      -- it (pre-beta review #1)
      local forms = root_entity:is_valid() and root_entity:get_component('stonehearth:entity_forms')
      if not (forms and forms:must_parent_to_terrain()) and not structure_there(options) then
         n.structure_gone = n.structure_gone + 1
         log(string.format('place_on_structure_recheck: the support of %s went during the placement animation; placement ended (%d times)',
               tostring(root_entity), n.structure_gone))
         ai:unprotect_argument(ghost)
         if ghost:is_valid() then
            radiant.entities.destroy_entity(ghost)
         end
         ai:abort('supporting structure no longer exists')
      end
      if not (carrying:is_valid() and root_entity:is_valid() and radiant.entities.get_carrying(entity) == carrying) then
         n.item_gone = n.item_gone + 1
         log(string.format('place_on_structure_recheck: the item carried by %s went during the placement animation; action ended (%d times)',
               tostring(entity), n.item_gone))
         ai:abort('carried item gone during the placement animation')
      end

      radiant.effects.run_effect(entity, 'stonehearth:effects:place_item')

      radiant.entities.remove_carrying(entity)

      if radiant.entities.exists_in_world(root_entity) then
         ai:abort('root already in the world; removed iconic from world')
      end

      local structure = options.structure
      local entity_forms = root_entity:get_component('stonehearth:entity_forms')
      if entity_forms and entity_forms:must_parent_to_terrain() then
         structure = radiant._root_entity
      end
      radiant.entities.add_child(structure, root_entity)

      local position = options.location - radiant.entities.get_world_grid_location(structure)
      root_entity:add_component('mob')
                           :move_to_grid_aligned(position)
                           :turn_to(options.rotation)

      if options.ignore_gravity then
         root_entity:get_component('mob'):set_ignore_gravity(true)
      end

      radiant.verify(ghost:is_valid(), "Ghost is no longer valid after putting down the item")

      local event_args = {ghost_id = ghost:get_id(), placed_item = root_entity, structure = structure, options = options}
      radiant.events.trigger_async(entity, 'stonehearth:item_placed', event_args)
      radiant.events.trigger(ghost, 'stonehearth:item_placed_on_structure', event_args)
      ai:unprotect_argument(ghost)
      radiant.entities.destroy_entity(ghost)
   end
   turn.copy = POS.run                                                -- (PATCH 204 checks that this copy holds the slot)
   log('place_on_structure_recheck: on (a placement re-checks its support and item after the animation)')
end

-- PATCH 67 (exact clean-up; on by default, off: mods.stonehearth.stonehearth_expanded_storage_dead_entries = 0; AOC list V-754, catalogue C17) ------
-- ACE's UniversalStorage controller (universal_storage.lua): at load, post_activate (46-75) destroys every universal
-- storage that has no access node left, but leaves it in _sv.storages and in its category's group map (the storage's own
-- pre_destroy listener, which clears both, is only added for the storages that are kept), so the save keeps pointing at
-- destroyed storages; and destroy (77-81) leaves those pre_destroy listeners behind (their clean-up is commented out).
-- With the switch on: after ACE's post_activate, entries whose storage is no longer a valid entity are removed the way
-- the listener removes them; after ACE's destroy, the controller's listeners are destroyed. A group whose entry is gone
-- gets a new storage on its next registration exactly as with a dead entry (ACE's _add_storage checks is_valid).
local US_ACE_FILE = 'stonehearth_ace/services/server/universal_storage/universal_storage.lua'

local function fix_storage_dead_entries()
   if not opted_in('stonehearth_expanded_storage_dead_entries', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_storage_dead_entries = 0; default 1)'
   end
   local okr, US = pcall(radiant.mods.require, 'stonehearth_ace.services.server.universal_storage.universal_storage')
   if not okr or type(US) ~= 'table' then
      return 'UniversalStorage not found'
   end
   -- ACE's class library keeps a class's own destroy at __user_destroy and answers US.destroy with its wrapper (see
   -- PATCH 21 / PATCH 39), so ACE's destroy is read there first; assigning US.destroy below lands there again.
   local ace_destroy = rawget(US, '__user_destroy') or US.destroy
   if not same_span(US.post_activate, US_ACE_FILE, 46, 75) or not same_span(ace_destroy, US_ACE_FILE, 77, 81)
         or not same_span(US._add_storage_destroyed_listener, US_ACE_FILE, 101, 117) then
      return 'UniversalStorage is not the ACE 0.9.6.21b one (' .. US_ACE_FILE .. ':46-81 (77-81 as __user_destroy), 101-117)'
   end
   local n = { entries = 0, listeners = 0 }
   stonehearth_expanded_ace._storage_dead_entries = n                -- (offline test)
   local ace_post_activate = US.post_activate
   US.post_activate = function(self)
      ace_post_activate(self)
      local sv = self._sv
      local removed = 0
      for id, storage in pairs(sv.storages or {}) do
         if not (storage and storage.is_valid and storage:is_valid()) then
            sv.storages[id] = nil
            for _, category in pairs(sv.categories or {}) do
               for group_id, storage_id in pairs(category) do
                  if storage_id == id then
                     category[group_id] = nil
                  end
               end
            end
            removed = removed + 1
         end
      end
      if removed > 0 then
         n.entries = n.entries + removed
         self.__saved_variables:mark_changed()
         log(string.format('storage_dead_entries: %d entries of destroyed universal storages removed (%s)', removed, tostring(sv.player_id)))
      end
   end
   US.destroy = function(self)
      ace_destroy(self)
      local listeners = self._storage_destroyed_listeners
      if listeners then
         self._storage_destroyed_listeners = {}
         for _, l in pairs(listeners) do
            l:destroy()
            n.listeners = n.listeners + 1
         end
      end
   end
   log('storage_dead_entries: on (destroyed universal storages leave no entries behind)')
end

-- PATCH 68 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_swimming_target_skip = 0; AOC list V-843, catalogue G5) -----------
-- ACE's FindTargetObserver:_update_highest_scored_target (find_target_observer.lua:375-395) takes any target scoring
-- above 0 for a unit with the 'hunter' job role (archers and trappers, unless set to avoid hunting); other units need
-- MIN_MENACE_FOR_COMBAT. A fish (ACE's aquatic swimming objects) has a tiny but positive score, so an archer or trapper
-- near a lake takes a fish at the bottom as its target, cannot reach it, and goes back and forth between combat and idle.
-- With the switch on, _calculate_target_cost_benefit (ACE 620-691, or PATCH 23's wrapper of it) scores 0 for a target
-- that is an aquatic swimming object while it is in the water. A fish on land is scored as before.
local function fix_swimming_target_skip()
   if not opted_in('stonehearth_expanded_swimming_target_skip', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_swimming_target_skip = 0; default 1)'
   end
   local FTO
   for _, uri in ipairs({ 'stonehearth:observers:find_target', 'stonehearth/ai/observers/find_target_observer.lua' }) do
      local ok, obj = pcall(radiant.mods.load_script, uri)
      if ok and type(obj) == 'table' then FTO = obj; break end
   end
   if type(FTO) ~= 'table' then
      return 'FindTargetObserver not found'
   end
   local score = FTO._calculate_target_cost_benefit
   local by_patch_23 = score ~= nil and score == rawget(stonehearth_expanded_ace, '_stale_target_score')
   if not by_patch_23 and not same_span(score, FTO_ACE_FILE, 620, 691) then
      return 'FindTargetObserver:_calculate_target_cost_benefit is neither the ACE 0.9.6.21b one (find_target_observer.lua:620-691) nor PATCH 23\'s'
   end
   if not same_span(FTO._update_highest_scored_target, FTO_ACE_FILE, 375, 395) then
      return 'FindTargetObserver:_update_highest_scored_target is not the ACE 0.9.6.21b one (find_target_observer.lua:375-395)'
   end
   local n = { skipped = 0 }
   stonehearth_expanded_ace._swimming_target_skip = n                -- (offline test)
   local report = every_minute('swimming_target_skip', function()
      return string.format('%d target scores of a fish in the water set to 0 (ACE: a tiny score, which hunters accept)', n.skipped)
   end)
   local function swimming(target)
      local aquatic = target:get_component('stonehearth_ace:aquatic_object')
      if type(aquatic) ~= 'table' then                               -- (a Lua component is its own table)
         return false
      end
      local sv = aquatic._sv                                          -- in_the_water: set by the component's water signal
      return aquatic._swimming_object ~= nil and type(sv) == 'table' and sv.in_the_water == true
   end
   FTO._calculate_target_cost_benefit = function(self, entity_location, target, aggro)
      if target and target:is_valid() and swimming(target) then
         n.skipped = n.skipped + 1
         report()
         return 0
      end
      return score(self, entity_location, target, aggro)
   end
   log('swimming_target_skip: on (a fish in the water is not a combat target)')
end

-- PATCH 69 (error path; on by default since 2026-12-05 (user), play test pending; off: mods.stonehearth.stonehearth_expanded_water_merge_level = 0)
-- AOC list V-1186, catalogue G7 (our words; written from the stock and ACE files). Moved here from stonehearth_expanded_bugfix on
-- 2026-11-22 (user decision: the only way to reach it is ACE's water, and ACE fixes live in this mod). Stock
-- hydrology_service.lua merge_water_bodies (572-591) calls _pre_merge_fixup (593-628) first: for two bodies at about the
-- same water level whose top layers sit at different heights, it takes the part above the lower layer out of the higher
-- body so the two top layers line up, and then asserts that they do (:626). A stock game never gets there with layers
-- that cannot line up: _can_equalize_water_levels (630-...) only lets such a pair merge when the higher body can lower its
-- layer. ACE's infinite world-edge water cannot: removals do nothing to it (ace_water_component.lua:262-270, _remove_height
-- returns 0 when _is_infinite), so the higher body stays put, the assert fires, the merge is dropped and the same merge is
-- tried again on the next water tick, one script error per tick. ACE's own hydrology mixin (ace_hydrology_service.lua)
-- replaces other functions of the service, not these three, so the stock spans are what an ACE game runs.
-- With the switch on, when the layers still differ after the fixup the merge goes on in the water code's own uneven mode
-- (WaterComponent:_merge_regions with allow_uneven_top_layers, as stock's bounded merges use it: the merged body takes
-- the higher layer's level) instead of the assert. A fixup that lines the layers up (every merge that worked before) runs
-- stock's code, and the merge runs exactly as before. Off until 2026-12-05, on by default since (user: "yes", a play
-- test follows): the uneven merge can leave open cells above the lower body's old top layer, and whether that settles,
-- or splits and merges again every tick, is not known yet (the offline test fakes merge_with: the real _merge_regions
-- works on native csg regions). To check in the play test: a world-edge merge in game. An alternative to try if it
-- does not settle: raise the lower body to the higher level (the small deficit, then _normalize) and merge evenly.
local HYDRO_FILE = 'stonehearth/services/server/hydrology/hydrology_service.lua'

local function fix_water_merge_level()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if tonumber(switch('stonehearth_expanded_water_merge_level', 1)) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_water_merge_level = 0; default 1)'
   end
   local ok, HS = pcall(radiant.mods.require, 'stonehearth.services.server.hydrology.hydrology_service')
   if not ok or type(HS) ~= 'table' then
      return 'HydrologyService not found'
   end
   if not same_span(HS.merge_water_bodies, HYDRO_FILE, 572, 591) or not same_span(HS._pre_merge_fixup, HYDRO_FILE, 593, 628)
         or not same_span(HS._merge_water_bodies_impl, HYDRO_FILE, 726, 731) then
      return 'HydrologyService is not the stock one (' .. HYDRO_FILE .. ':572-628, 726-731)'
   end
   local uneven = 0
   local ran = first_run('water_merge_level')
   -- stock _pre_merge_fixup (593-628); only its final assert is replaced, by "merge this pair unevenly"
   HS._pre_merge_fixup = function(self, entity1, entity2, allow_uneven_top_layers)
      self._stonehearth_expanded_merge_uneven = nil
      if allow_uneven_top_layers then
         -- no fixup defined for this case
         return
      end
      local hydrology = stonehearth.constants.hydrology

      -- we assume the water bodies have passed the check for mergability
      local water_component1 = entity1:add_component('stonehearth:water')
      local water_component2 = entity2:add_component('stonehearth:water')
      local layer_elevation1 = water_component1:get_top_layer_elevation()
      local layer_elevation2 = water_component2:get_top_layer_elevation()

      if layer_elevation1 ~= layer_elevation2 then
         local fixup_entity = layer_elevation1 > layer_elevation2 and entity1 or entity2
         local water_component = fixup_entity:add_component('stonehearth:water')
         local water_level = water_component:get_water_level()
         local height_to_remove = water_level - math.floor(water_level)
         local top_layer_area = water_component._sv._top_layer:get():get_area()
         local volume_to_remove = height_to_remove * top_layer_area

         -- add a little more in case of rounding error
         volume_to_remove = volume_to_remove + hydrology.STOP_FLOW_THRESHOLD

         if volume_to_remove < hydrology.MERGE_VOLUME_THRESHOLD then
            volume_to_remove = hydrology.MERGE_VOLUME_THRESHOLD
         end

         -- TODO: to be precise, we could add this water back post-merge
         water_component:remove_water(volume_to_remove)

         -- make sure we were successful
         layer_elevation1 = water_component1:get_top_layer_elevation()
         layer_elevation2 = water_component2:get_top_layer_elevation()
         if layer_elevation1 ~= layer_elevation2 then                -- [stonehearth_expanded] stock: assert(...)
            self._stonehearth_expanded_merge_uneven = true
            uneven = uneven + 1
            stonehearth_expanded_ace._water_merge_uneven = uneven      -- (offline test)
            ran()
            if uneven == 1 or uneven % 100 == 0 then
               log(string.format('water_merge_level: two water bodies at one level could not be lined up (the higher one does not go down: ACE infinite water); merged unevenly instead of the assert (%d times)', uneven))
            end
         end
      end
   end
   local stock_impl = HS._merge_water_bodies_impl
   HS._merge_water_bodies_impl = function(self, master, mergee, allow_uneven_top_layers)
      if rawget(self, '_stonehearth_expanded_merge_uneven') then
         self._stonehearth_expanded_merge_uneven = nil
         allow_uneven_top_layers = true
      end
      return stock_impl(self, master, mergee, allow_uneven_top_layers)
   end
   log('water_merge_level: on (a merge whose top layers cannot be lined up goes on unevenly)')
end

-- PATCH 73 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_level_cap_on_big_xp = 0; user bug report 2026-11-22) ---------
-- docs\level_cap_bug.md. ACE's add_exp (monkey_patches/ace_job_component.lua 39-102) checks can_level_up once, adds the XP,
-- then levels up while the XP covers the next level (93-96) without asking again; BaseJob:level_up (ACE's jobs/base_job.lua
-- 142-149) sets is_max_level at the job's max_level but does not stop there. So one gain worth several levels takes a unit
-- past the cap (the benchmark saves: three care_cats felines of the second player, with the XP town bonus (x4), at 7, 7 and
-- 8 of 6). With the switch on, a level-up that add_exp asks for once the job can no longer level up (can_level_up false:
-- max level or no_levels) is skipped; the loop still takes the XP off in steps of xp_to_next_lv, so the unit keeps less
-- than one level's worth, as when the cap is reached normally. Below the cap nothing changes. Units already past the cap
-- in a save are left as they are (their job reports max level, so they get no more XP); the repair is a separate choice.
-- How: for the length of one add_exp call the component gets its own level_up field (found before the class method), which
-- calls ACE's level_up (162-249) unless the job is maxed; the field is removed again on every exit path.
-- With AOC (aoc0992-fixes, comparison B1): AOC's V-1375 wraps ACE's level_up (it checks ACE's 162-249 before it wraps).
-- When AOC applied first, its wrapper in the slot is accepted; the field above calls the class's level_up as it is at
-- that moment, so in either order both run: AOC's wrapper around ACE's level-up, and no level-up past the cap. (Before,
-- this refused AOC's wrapper, and on such boots nobody capped the level.) Any other function there still stands it down.
local JOB_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_job_component.lua'

local function fix_level_cap_on_big_xp()
   if not opted_in('stonehearth_expanded_level_cap_on_big_xp', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_level_cap_on_big_xp = 0; default 1)'
   end
   local JC = radiant.mods.require('stonehearth.components.job.job_component')
   local aoc_level_up = type(JC) == 'table' and aoc_holds(JC.level_up, 'v1375_leveltitles.lua')
   if type(JC) ~= 'table' or not same_span(JC.add_exp, JOB_ACE_FILE, 39, 102)
         or not (aoc_level_up or same_span(JC.level_up, JOB_ACE_FILE, 162, 249)) then
      return 'JobComponent add_exp / level_up are not the ACE 0.9.6.21b ones (' .. JOB_ACE_FILE .. ':39-102, 162-249; AOC\'s V-1375 level_up wrapper accepted)'
   end
   local n = { capped = 0, skipped = 0 }
   stonehearth_expanded_ace._level_cap_on_big_xp = n                     -- (offline test)
   local ran = first_run('level_cap_on_big_xp')
   local report = every_minute('level_cap_on_big_xp', function()
      return string.format('%d XP gains reached a job\'s max level with XP left for %d more level-ups, which were not done (ACE: done, past the cap)',
         n.capped, n.skipped)
   end)
   local ace_add_exp = JC.add_exp
   JC.add_exp = function(self, ...)
      if rawget(self, 'level_up') ~= nil then                          -- nested call: the outer call's field already guards
         return ace_add_exp(self, ...)
      end
      local skipped = 0
      self.level_up = function(me, ...)
         if me == self and not self:can_level_up() then
            skipped = skipped + 1
            return
         end
         return JC.level_up(me, ...)
      end
      local ok, err = pcall(ace_add_exp, self, ...)
      self.level_up = nil
      if skipped > 0 then
         ran()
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
   log('level_cap_on_big_xp: on (a big XP gain stops at the job\'s max level'
         .. (aoc_level_up and '; around AOC\'s V-1375 level_up wrapper' or '') .. ')')
end

-- PATCH 74 (changes save content; OFF by default, on: mods.stonehearth.stonehearth_expanded_level_cap_repair = 1; user YES 2026-11-22) -------
-- docs\level_cap_bug.md section 6, option A. Units that PATCH 73's bug already took past their job's cap (the benchmark
-- saves: steam_1's knights at 8 and 7 and archer at 7, cap 6) keep that level for good: their job reports max level, so
-- add_exp never runs again for them. With the switch on, each job component this load restores is noted at activate (ACE's
-- AceJobComponent:activate, ace_job_component.lua 8-13, unchanged); at radiant:game_loaded, on the next game loop, every
-- job controller of such a unit whose last_gained_lv is above its max_level (the controller's _max_level from its job
-- description, BaseJob:_load_json_tuning, ACE base_job.lua; > 0 only) goes back to max_level, current job or not. If any
-- did: the component's curr_job_level follows its current controller, total_level (the component's _sv and the
-- total_level attribute, so max HP: 90 + total_level * 10 + stamina) is lowered by the levels taken away, xp_to_next_lv is
-- worked out again (stock _calculate_xp_to_next_lv, job_component.lua 719-728), the XP into the level is kept but below
-- that new cost, ACE's statistics stat totals / levels gets the new total, and the job title is set again. One log line per
-- unit. Units at or below the cap are not touched at all. Nothing is written to disk; the change is in the save once the
-- player saves.
local JOB_STOCK_FILE = 'stonehearth/components/job/job_component.lua'

local function fix_level_cap_repair()
   if not opted_in('stonehearth_expanded_level_cap_repair', 0) then
      return 'off (opt-in, changes save content: mods.stonehearth.stonehearth_expanded_level_cap_repair = 1)'
   end
   local JC = radiant.mods.require('stonehearth.components.job.job_component')
   if type(JC) ~= 'table' or not same_span(JC.activate, JOB_ACE_FILE, 8, 13)
         or not same_span(JC._calculate_xp_to_next_lv, JOB_STOCK_FILE, 719, 728) then
      return 'JobComponent activate / _calculate_xp_to_next_lv are not the ACE 0.9.6.21b ones (' .. JOB_ACE_FILE .. ':8-13, '
         .. JOB_STOCK_FILE .. ':719-728)'
   end
   local function cap_of(ctrl)
      local m = ctrl._max_level
      if type(m) ~= 'number' then
         local csv = ctrl._sv
         local path = csv and (csv.json_path or csv._json_path)
         local ok, json = pcall(radiant.resources.load_json, path, true)
         m = ok and type(json) == 'table' and json.max_level or nil
      end
      return type(m) == 'number' and m > 0 and m or nil
   end
   -- one unit: nil if nothing is past its cap, else a description of what changed
   local function repair(jc)
      local sv = jc._sv
      if type(sv) ~= 'table' or type(sv.job_controllers) ~= 'table' then
         return nil
      end
      local taken, jobs = 0, {}
      for uri, ctrl in pairs(sv.job_controllers) do
         local csv = type(ctrl) == 'table' and ctrl._sv
         local lv = csv and csv.last_gained_lv
         local cap = csv and type(lv) == 'number' and cap_of(ctrl)
         if cap and lv > cap then
            taken = taken + (lv - cap)
            jobs[#jobs + 1] = string.format('%s %d -> %d%s', tostring(uri), lv, cap, ctrl == sv.curr_job_controller and ' (current job)' or '')
            csv.last_gained_lv = cap
            csv.is_max_level = true
            if ctrl.__saved_variables then
               ctrl.__saved_variables:mark_changed()
            end
         end
      end
      if taken == 0 then
         return nil
      end
      local entity = jc._entity
      local old_level, old_total, old_exp = sv.curr_job_level, sv.total_level, sv.current_level_exp
      local cur = sv.curr_job_controller
      if type(cur) == 'table' and cur._sv and type(cur._sv.last_gained_lv) == 'number' then
         sv.curr_job_level = cur._sv.last_gained_lv
      end
      if type(sv.total_level) == 'number' then
         sv.total_level = math.max(1, sv.total_level - taken)
      end
      local attrs = entity and entity:get_component('stonehearth:attributes')
      local attr_total = attrs and attrs:get_attribute('total_level')
      local old_hp = attrs and attrs:get_attribute('max_health')       -- (logged: derived from total_level in the race data)
      if type(attr_total) == 'number' then
         attrs:set_attribute('total_level', math.max(1, attr_total - taken))   -- recalculates its dependents at once
      end
      local new_hp = attrs and attrs:get_attribute('max_health')
      local okx, next_lv = pcall(jc._calculate_xp_to_next_lv, jc)
      if okx and type(next_lv) == 'number' then
         sv.xp_to_next_lv = next_lv
         if type(sv.current_level_exp) == 'number' then
            sv.current_level_exp = math.max(0, math.min(sv.current_level_exp, next_lv - 1))   -- option A: kept, below the new cost
         end
      end
      local stats = entity and entity:get_component('stonehearth_ace:statistics')
      if stats and type(sv.total_level) == 'number' then
         pcall(stats.set_stat, stats, 'totals', 'levels', sv.total_level)
      end
      if jc._job_json then
         pcall(function() jc:_set_custom_description(jc:_get_current_job_title(jc._job_json)) end)
      end
      if jc.__saved_variables then
         jc.__saved_variables:mark_changed()
      end
      return string.format('%s: %s; level %s -> %s, total level %s -> %s, XP %s -> %s / %s, max HP %s -> %s', tostring(entity),
         table.concat(jobs, ', '), tostring(old_level), tostring(sv.curr_job_level), tostring(old_total), tostring(sv.total_level),
         tostring(old_exp), tostring(sv.current_level_exp), tostring(sv.xp_to_next_lv), tostring(old_hp), tostring(new_hp))
   end
   stonehearth_expanded_ace._level_cap_repair_unit = repair               -- (offline test)
   local loaded = setmetatable({}, { __mode = 'k' })              -- the job components this load restores
   local n_loaded = 0
   local inner_activate = JC.activate
   JC.activate = function(self, ...)
      local r = inner_activate(self, ...)                          -- ACE's activate, unchanged
      if loaded and not loaded[self] then
         loaded[self] = true
         n_loaded = n_loaded + 1
      end
      return r
   end
   radiant.events.listen_once(radiant, 'radiant:game_loaded', function()
         local seen = loaded
         loaded = nil                                              -- components made from now on are new units
         radiant.on_game_loop_once('stonehearth_expanded level_cap_repair', function()
               local fixed, failed, why = 0, 0, nil
               for jc in pairs(seen) do
                  local e = jc._entity
                  if e and e:is_valid() then
                     local ok, what = pcall(repair, jc)
                     if not ok then
                        failed = failed + 1
                        why = why or tostring(what)
                     elseif what then
                        fixed = fixed + 1
                        log('level_cap_repair: ' .. what)
                     end
                  end
               end
               stonehearth_expanded_ace._level_cap_repair = fixed       -- (offline test)
               log(string.format('level_cap_repair: %d job components loaded; %d units were past their job\'s max level and went back to it%s',
                     n_loaded, fixed, failed > 0 and (' (' .. failed .. ' raised a script error: ' .. why .. ')') or ''))
            end)
      end)
   log('level_cap_repair: on (at load, a unit past its job\'s max level goes back to it; changes the save once you save)')
end

-- PATCH 75 (GAMEPLAY, user decision 2026-11-22; on by default, off: mods.stonehearth.stonehearth_expanded_food_quality_first = 0) -------
-- (No in-game setting: the user dropped the mod setting of the first build the same day, since the build ships it on.)
-- docs\food_choice.md 6: ACE's food rater (monkey_patches/ace_eating_lib.lua make_food_rater 122-129, get_quality 42-108)
-- rates a food by its TYPE only (the catalog data of its uri). So a normal and a masterwork crate of the same stew rate
-- the same, and the eat search (which keeps the first of equal ratings, ace_find_best_reachable_entity_by_type.lua 77)
-- takes whichever its unsorted item finder reports first. Item quality matters only after the choice: the serving
-- inherits it (get_food_from_container_adjacent.lua 33-48) and fine or better gives a happiness thought (stock
-- consumption_component.lua 251-260).
-- With the switch on, a rating below 1 gets 0.0001 x (item quality - 1) on top (normal 1 .. masterwork 4):
--  - it decides only between foods that already rate the same: two different ACE ratings are at least 0.1 / 6 = 0.0167
--    apart (the x 1.1 preference step), and the tie-break adds at most 0.0003;
--  - a rating of 1 or more is left as it is (it still ends the search at once);
--  - storages, rated by their best food (ACE / PATCH 40 storage rating), follow.
local EATING_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_eating_lib.lua'
local FOOD_QUALITY_STEP = 0.0001
local function fix_food_quality_first()
   if not opted_in('stonehearth_expanded_food_quality_first', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_food_quality_first = 0; default 1)'
   end
   local EL = radiant.mods.require('stonehearth.ai.lib.eating_lib')
   if type(EL) ~= 'table' or not same_span(EL.make_food_rater, EATING_ACE_FILE, 122, 129) then
      return 'EatingLib.make_food_rater is not the ACE 0.9.6.21b one (' .. EATING_ACE_FILE .. ':122-129)'
   end
   local n = { lifted = 0 }
   stonehearth_expanded_ace._food_quality_first = n                     -- (offline test)
   local ran = first_run('food_quality_first')
   local report = every_minute('food_quality_first', function()
      return string.format('%d ratings of fine or better food got the item-quality tie-break', n.lifted)
   end)
   local ace_make = EL.make_food_rater
   EL.make_food_rater = function(...)
      local rate = ace_make(...)
      return function(item, entity, ...)
         local r = rate(item, entity, ...)
         if type(r) ~= 'number' or r >= 1 or item == nil then
            return r
         end
         local qc = item:get_component('stonehearth:item_quality')
         local q = qc and qc:get_quality()
         if type(q) ~= 'number' or q <= 1 then
            return r
         end
         ran()
         n.lifted = n.lifted + 1
         report()
         return math.min(1, r + FOOD_QUALITY_STEP * (math.min(q, 10) - 1))
      end
   end
   log('food_quality_first: on (among foods that rate the same, the best-made one first)')
end

-- PATCH 77 catalog_lazy_materials lives in services\server\catalog\catalog_service_shim.lua, loaded through this mod's
-- manifest override of stonehearth/services/server/catalog/catalog_service.lua: stonehearth's radiant:init makes the
-- catalog service before this file loads, so nothing in this file can patch it in time (docs\material_memory.md).

-- The fixes from here on (PATCH 98-100, 80-84, 97 in this order) each sit in a do-block and put their fix_<name> function into LATE_FIXES
-- (for APPLY below): Lua 5.1 allows a function, so also this file's main chunk, at most 200 local variables.
local LATE_FIXES = {}

-- AOC 0.97.9 / ACE upstream batch 4 (aoc0979-fixes, 2026-11-23; docs\aoc_0979_changes.md "Server / ACE items" and
-- "Task D"). Written from the ACE 0.9.6.21b and stock files in our own words (no AOC code); where ACE's own unreleased
-- upstream change is the base, the comment says so (ACE is MIT). All on by default; each one is off with
-- mods.stonehearth.stonehearth_expanded_<name> = 0.

-- PATCH 98 (error path; on unless mods.stonehearth.stonehearth_expanded_water_rain_evaporate = 0; AOC list V-1222, Task D 4.1) --------
-- ACE's AceWaterComponent:evaporate (monkey_patches/ace_water_component.lua:329-343, mixed into the stock water
-- component) returns nothing while it rains (:333-335). ACE's water sponge (components/water_tools/
-- water_sponge_component.lua _try_remove_water 508-517; sponges and pumps) asks it, for a water body without height
-- (only a wetting layer), how much of the asked amount was NOT taken and multiplies the answer (:513): in rain that is
-- nil * number, a script error inside the hydrology tick for every such sponge on every tick of rain. Now a call WITH an
-- amount that gets nothing back (only the rain branch does) answers that amount: nothing taken, as ACE answers for a body
-- that is not in wetting mode (:336-338). A call without an amount (stock check_evaporate, wet stone) still gets nothing
-- back; everything else is ACE's function, called as it is.
-- ACE 0.9.6.22 (upstream 4870a491, "fix to water evaporation nil error") returns 0 there instead, which the sponge reads
-- as "all taken": in rain a sponge then gets its full rate from a puddle that loses nothing, water from nothing. ACE
-- makes rain a water source only on purpose elsewhere (rainfall-based sponges fill in rain, unsheltered), so that 0 is
-- taken as a slip, not a design (user rule 2026-11-26: "if ACE is correct then do ACE's way"; it is not here): a 0 in
-- rain is answered "nothing taken" too. Same line span in both versions. Reported to ACE (docs\ace_discord_0.9.6.22).
do   -- PATCH 98: its locals stay in this block (the main chunk may hold at most 200 locals)
local WATER_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_water_component.lua'

local function fix_water_rain_evaporate()
   if not opted_in('stonehearth_expanded_water_rain_evaporate', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_water_rain_evaporate = 0; default 1)'
   end
   local okr, WC = pcall(radiant.mods.require, 'stonehearth.components.water.water_component')
   if not okr or type(WC) ~= 'table' then
      return 'WaterComponent not found'
   end
   if not same_span(WC.evaporate, WATER_ACE_FILE, 329, 343) then
      return 'WaterComponent:evaporate is not the ACE 0.9.6.21b one (' .. WATER_ACE_FILE .. ':329-343)'
   end
   local n = { rain = 0 }
   stonehearth_expanded_ace._water_rain_evaporate = n                  -- (offline test)
   local ran = first_run('water_rain_evaporate')
   local report = every_minute('water_rain_evaporate', function()
      return string.format('%d sponge / pump draws from a puddle in rain answered "nothing taken" (ACE 0.9.6.21b: a script error each; 0.9.6.22: "all taken", water from nothing)', n.rain)
   end)
   local ace_evaporate = WC.evaporate
   WC.evaporate = function(self, amount, ...)
      if amount == nil then
         return ace_evaporate(self, amount, ...)
      end
      local left = ace_evaporate(self, amount, ...)
      -- 0.9.6.21b answers nothing in rain, 0.9.6.22 answers 0 (its rain branch returns before taking anything, and 0
      -- reads as "all taken"); either way the puddle was not touched: nothing taken. Outside rain a 0 is ACE's real
      -- "all taken" and is passed on.
      if left == nil or (left == 0 and stonehearth.weather:get_current_weather():is_rain()) then
         ran()
         n.rain = n.rain + 1
         report()
         return amount
      end
      return left
   end
   log('water_rain_evaporate: on (a sponge or pump takes nothing from a puddle while it rains, instead of a script error or water from nothing)')
end
LATE_FIXES.water_rain_evaporate = fix_water_rain_evaporate
end

-- PATCH 99 (error path; on unless mods.stonehearth.stonehearth_expanded_drop_off_delivery_gone = 0; AOC list V-1266) ----------------
-- ACE's DropOffBuildingMaterial:run (ai/actions/fabrication/drop_off_building_material.lua:11-29) banks the carried
-- material first (:19, try_bank_resource adds its stacks to the building's banked count) and only then reads the
-- building's resource delivery entity (:23), unchecked. ACE's building clears that entity at destroy, at plan complete
-- and at instabuild (monkey_patches/ace_building.lua:57-68, 347-359, 371-375), so a hauler arriving after that banks the
-- stacks, then raises at radiant/modules/entities.lua:374 (get_world_grid_location of nil): the item is still carried
-- and its stacks are counted as delivered too. Now, when the delivery entity is gone (nil or no longer valid), the
-- action aborts BEFORE the banking: nothing banked, the item stays carried, as ACE's own abort at :20 leaves it. A
-- building with a delivery entity runs ACE's function as it is.
do   -- PATCH 99: its locals stay in this block (the main chunk may hold at most 200 locals)
local DROP_OFF_ACE_FILE = 'stonehearth_ace/ai/actions/fabrication/drop_off_building_material.lua'

local function fix_drop_off_delivery_gone()
   if not opted_in('stonehearth_expanded_drop_off_delivery_gone', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_drop_off_delivery_gone = 0; default 1)'
   end
   local DO = load_action({ 'stonehearth_ace:actions:fabrication:drop_off_building_material', DROP_OFF_ACE_FILE })
   if type(DO) ~= 'table' or not (same_span(DO.run, DROP_OFF_ACE_FILE, 11, 29)
         or (DO.run ~= nil and DO.run == stonehearth_expanded_ace._drop_off_bank_after_run)) then   -- (PATCH 194's copy of ACE's run)
      return 'DropOffBuildingMaterial:run is not the ACE 0.9.6.21b one (' .. DROP_OFF_ACE_FILE .. ':11-29; PATCH 194 accepted)'
   end
   local n = { aborted = 0 }
   stonehearth_expanded_ace._drop_off_delivery_gone = n                -- (offline test)
   local ran = first_run('drop_off_delivery_gone')
   local report = every_minute('drop_off_delivery_gone', function()
      return string.format('%d material drop-offs at a building without a delivery point aborted before banking (ACE: banked, then a script error)', n.aborted)
   end)
   local ace_run = DO.run
   DO.run = function(self, ai, entity, args)
      local building = args and args.building
      local building_comp = building and building:is_valid() and building:get_component('stonehearth:build2:building')
      if building_comp then
         local container = building_comp:get_resource_delivery_entity()
         if not (container and container:is_valid()) then
            ran()
            n.aborted = n.aborted + 1
            report()
            ai:abort('building has no resource delivery entity')
            return
         end
      end
      return ace_run(self, ai, entity, args)
   end
   log('drop_off_delivery_gone: on (a drop-off at a building whose delivery point is gone aborts before banking)')
end
LATE_FIXES.drop_off_delivery_gone = fix_drop_off_delivery_gone
end

-- PATCH 100 (error path; on unless mods.stonehearth.stonehearth_expanded_egg_hunt_nil_spot = 0; AOC list V-1160, Task D 1.25) ----------
-- ACE's EggHunt:_create_egg (services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua
-- 101-162) makes an egg entity, then looks for its spot: near a random citizen (:116, nil when that hearthling is not in
-- the world, e.g. carried or inside a mod's shelter) or near the town's landing location (:126, nil when there is none),
-- and passes the result to radiant.terrain.find_closest_standable_point_to (:140) unchecked: with nil, radiant's
-- terrain.lua:436-440 raises "No matching overload ... is_standable". start_hunt (52-71) stops there: the remaining eggs,
-- the hunt's listener and its bulletin are never made. ACE 0.9.6.22 (upstream 8cd8c554, MIT; the function is 101-164
-- there) skips the nil spot, but leaves that try's egg entity unplaced and never destroyed (one orphan per try, kept in
-- the save) and retries without a cap. Ours: a try without a spot destroys its egg and tries again (a new placement
-- roll, as ACE's own retry for a spot in water or near another egg); after 60 tries without a spot the egg is not made
-- (start_hunt then stores nil: one egg less in that hunt, one log line). A spot found runs ACE's lines 140-161 as they
-- are; the function is ACE's line for line otherwise (changed lines marked [stonehearth_expanded]). The same function serves both
-- versions: without the [stonehearth_expanded] lines it differs from ACE 0.9.6.22's only by 0.9.6.22's "if adjusted_location then"
-- around the spot checks, which ours has as the else branch (checked 2026-11-26; the rest of the file is the same in
-- both). Reported to ACE: docs\ace_discord_0.9.6.22 item 66.
-- With AOC (docs\aoc_best_of.md; the rule of 2026-12-05: for a bug both mods fix, ours runs and AOC's twin is off in
-- either load order, nothing of AOC's changed or saved): AOC's V-1160 (the same unplaced eggs, ACE 0.9.6.22 only) and
-- V-842 (egg spacing; ours is PATCH 197) are pass-throughs over ACE's own _create_egg that pin ACE 0.9.6.22's 101-164.
-- Ours first: their pins see ours and both skip. AOC first: ours takes the slot exactly. Ours is a full copy of ACE's
-- function and never calls the one it replaces, so AOC's two pass-throughs (the only AOC patches of that slot) drop
-- out; AOC installs them only over ACE's 101-164, and start_hunt at ACE's 52-71 confirms the file under them.
do   -- PATCH 100: its locals stay in this block (the main chunk may hold at most 200 locals)
local EGG_ACE_FILE = 'stonehearth_ace/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua'
local EGG_SPOT_TRIES = 60

local function fix_egg_hunt_nil_spot()
   if not opted_in('stonehearth_expanded_egg_hunt_nil_spot', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_egg_hunt_nil_spot = 0; default 1)'
   end
   local okr, EH = pcall(radiant.mods.require, 'stonehearth_ace.services.server.game_master.controllers.encounters.firstbloom.egg_hunt_encounter')
   if not okr or type(EH) ~= 'table' then
      return 'EggHunt encounter not found'
   end
   -- AOC loaded first: its V-1160 (installed after V-842, over it) or its V-842 holds the slot
   local over_aoc = aoc_holds(EH._create_egg, 'v1160_eggplace.lua') or aoc_holds(EH._create_egg, 'v842_eggspacing.lua')
   if over_aoc then
      if not same_span(EH.start_hunt, EGG_ACE_FILE, 52, 71) then
         return 'AOC\'s V-1160 / V-842 hold EggHunt:_create_egg and EggHunt:start_hunt is not the ACE 0.9.6.21b-0.9.6.22c one ('
               .. EGG_ACE_FILE .. ':52-71)'
      end
   -- ACE 0.9.6.21b: 101-162; 0.9.6.22: 101-164 (upstream 8cd8c554: the spot checks moved inside "if adjusted_location then")
   elseif not same_span(EH._create_egg, EGG_ACE_FILE, 101, 162, 101, 164) then
      return 'EggHunt:_create_egg is not the ACE 0.9.6.21b one or the 0.9.6.22 one (' .. EGG_ACE_FILE .. ':101-162 / 101-164)'
   end
   local Point3 = _radiant.csg.Point3
   local Cube3 = _radiant.csg.Cube3
   local rng = _radiant.math.get_default_rng()                         -- as egg_hunt_encounter.lua:8
   local n = { no_spot = 0, given_up = 0 }
   stonehearth_expanded_ace._egg_hunt_nil_spot = n                     -- (offline test)
   local ran = first_run('egg_hunt_nil_spot')
   EH._create_egg = function(self, uri, hidden_uris)                  -- ACE 101-162 (0.9.6.22: 101-164), a try without a spot retried
      local found = nil
      local egg, location, adjusted_location
      local tries_without_spot = 0                                    -- [stonehearth_expanded]
      local tries_too_close = 0                                       -- [stonehearth_expanded] PATCH 197's cap (unused while it is off)

      while not found do
         local placement = rng:get_int(1,6)
         if placement < 4 then
            egg = radiant.entities.create_entity(uri)
            local population = stonehearth.population:get_population(self._sv.ctx.player_id)
            local citizens = {}
            for _, citizen in population:get_citizens():each() do
               table.insert(citizens, citizen)
            end
            if #citizens > 0 then
               local random_citizen = citizens[rng:get_int(1, #citizens)]
               location = radiant.entities.get_world_grid_location(random_citizen)
            end
            adjusted_location = location and radiant.terrain.find_placement_point(location, 1, 70)
         elseif placement < 6 then
            if hidden_uris.town then
               egg = radiant.entities.create_entity(hidden_uris.town[rng:get_int(1, #hidden_uris.town)])
            else
               egg = radiant.entities.create_entity(uri)
            end
            local town = stonehearth.town:get_town(self._sv.ctx.player_id)
            location = town:get_landing_location()
            adjusted_location = location and radiant.terrain.find_placement_point(location, 15, 120)
         else
            if hidden_uris.wild then
               egg = radiant.entities.create_entity(hidden_uris.wild[rng:get_int(1, #hidden_uris.wild)])
            else
               egg = radiant.entities.create_entity(uri)
            end
            local bounds = stonehearth.terrain:get_territory(self._sv.ctx.player_id):get_region():get_bounds()
            local x = rng:get_int(bounds.min.x, bounds.max.x)
            local z = rng:get_int(bounds.min.y, bounds.max.y)
            adjusted_location = radiant.terrain.get_point_on_terrain(Point3(x, 0, z))
         end

         if not adjusted_location then                               -- [stonehearth_expanded] ACE 0.9.6.21b raised here; 0.9.6.22 skips the try
            radiant.entities.destroy_entity(egg)                      -- [stonehearth_expanded]
            egg = nil                                                 -- [stonehearth_expanded]
            tries_without_spot = tries_without_spot + 1               -- [stonehearth_expanded]
            n.no_spot = n.no_spot + 1                                 -- [stonehearth_expanded]
            ran()                                                     -- [stonehearth_expanded]
            if tries_without_spot >= EGG_SPOT_TRIES then              -- [stonehearth_expanded]
               n.given_up = n.given_up + 1                            -- [stonehearth_expanded]
               log(string.format('egg_hunt_nil_spot: no spot for an egg of %s after %d tries (no citizen in the world, no landing location); this hunt has one egg less (%d times)',   -- [stonehearth_expanded]
                     tostring(self._sv.ctx and self._sv.ctx.player_id), tries_without_spot, n.given_up))   -- [stonehearth_expanded]
               return nil                                             -- [stonehearth_expanded]
            end                                                       -- [stonehearth_expanded]
         else                                                         -- [stonehearth_expanded]
            adjusted_location = radiant.terrain.find_closest_standable_point_to(adjusted_location, 10, egg, true)

            local search_cube = Cube3(adjusted_location - Point3(1, 2, 1), adjusted_location + Point3(1, 2, 1))
            local is_in_water = next(radiant.terrain.get_entities_in_cube(search_cube, function(e)
                              return e:get_component('stonehearth:water') ~= nil
                              end)) ~= nil
            local is_close_to_other_eggs = false
            for _, existing_egg in ipairs(self._sv.eggs) do
               if radiant.entities.distance_between(existing_egg, adjusted_location) <= 15 then
                  is_close_to_other_eggs = true
               end
            end
            if is_close_to_other_eggs and not is_in_water then        -- [stonehearth_expanded] PATCH 197 (egg_hunt_spacing): once
               local cap = stonehearth_expanded_ace._egg_spacing_tries  -- [stonehearth_expanded] the eggs are seen, a tight map
               tries_too_close = tries_too_close + 1                  -- [stonehearth_expanded] gets at most `cap` tries per egg
               if cap ~= nil and tries_too_close > cap then           -- [stonehearth_expanded] for a spot 15+ away; then the
                  is_close_to_other_eggs = false                      -- [stonehearth_expanded] next dry spot is taken, as ACE does
                  stonehearth_expanded_ace._egg_spacing_capped = (stonehearth_expanded_ace._egg_spacing_capped or 0) + 1   -- [stonehearth_expanded]
               end                                                    -- [stonehearth_expanded]
            end                                                       -- [stonehearth_expanded]
            if is_in_water or is_close_to_other_eggs then
               radiant.entities.destroy_entity(egg)
               egg = nil
            else
               found = true
            end
         end                                                          -- [stonehearth_expanded]
      end

      radiant.terrain.place_entity(egg, adjusted_location)
      return egg
   end
   stonehearth_expanded_ace._egg_create_copy = EH._create_egg          -- (PATCH 197 needs this copy: its spacing cap)
   log('egg_hunt_nil_spot: on (an egg try without a spot is destroyed and tried again, at most ' .. EGG_SPOT_TRIES .. ' times'
         .. (over_aoc and '; AOC loaded first: ours took EggHunt:_create_egg, AOC\'s V-1160 / V-842 there are off)' or ')'))
end
LATE_FIXES.egg_hunt_nil_spot = fix_egg_hunt_nil_spot
end

-- PATCH 80 (error path; on unless mods.stonehearth.stonehearth_expanded_party_destroy_patrol = 0; AOC list V-1199) ------------------
-- ACE's AcePartyComponent:destroy (monkey_patches/ace_party_component.lua:9-16) destroys its stop-patrolling timers,
-- sets the timer table to nil (:13) and then runs the stock destroy (stonehearth/components/party/party_component.lua
-- 49-70, kept as _ace_old_destroy), whose first lines remove every member (:50-54). Each removal goes through ACE's
-- remove_member (46-49) to ACE's unregister_patroller (114-132), which indexes the timer table (:115): a script error that
-- stops the destroy after the first member, so the party's task group is never destroyed, the party never disbanded and
-- its lease listener stays (a Titan Gary campaign party: the enemy units stay in the world). Now the stock destroy, when
-- ACE's destroy calls it, runs with an empty timer table, which is cleared to nil again right after (timers set meanwhile
-- are destroyed first), as ACE leaves it. ACE's destroy and the stock destroy run as they are.
do   -- PATCH 80: its locals stay in this block (the main chunk may hold at most 200 locals)
local PARTY_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_party_component.lua'
local PARTY_STOCK_FILE = 'stonehearth/components/party/party_component.lua'

local function fix_party_destroy_patrol()
   if not opted_in('stonehearth_expanded_party_destroy_patrol', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_party_destroy_patrol = 0; default 1)'
   end
   local okr, PC = pcall(radiant.mods.require, 'stonehearth.components.party.party_component')
   if not okr or type(PC) ~= 'table' then
      return 'PartyComponent not found'
   end
   -- ACE's class library keeps a class's own destroy at __user_destroy (see PATCH 67); the stock destroy is the one ACE
   -- read from there into _ace_old_destroy (ace_party_component.lua:8)
   local ace_destroy = rawget(PC, '__user_destroy') or PC.destroy
   local stock_destroy = rawget(PC, '_ace_old_destroy')
   if not same_span(ace_destroy, PARTY_ACE_FILE, 9, 16) or not same_span(stock_destroy, PARTY_STOCK_FILE, 49, 70)
         or not same_span(PC.remove_member, PARTY_ACE_FILE, 46, 49) or not same_span(PC.unregister_patroller, PARTY_ACE_FILE, 114, 132) then
      return 'PartyComponent destroy / remove_member / unregister_patroller are not the ACE 0.9.6.21b ones (' .. PARTY_ACE_FILE
         .. ':9-16 (as __user_destroy), 46-49, 114-132; ' .. PARTY_STOCK_FILE .. ':49-70 as _ace_old_destroy)'
   end
   local n = { destroys = 0 }
   stonehearth_expanded_ace._party_destroy_patrol = n                  -- (offline test)
   local ran = first_run('party_destroy_patrol')
   PC._ace_old_destroy = function(self, ...)
      if self._stop_patrolling_timers ~= nil then
         return stock_destroy(self, ...)
      end
      ran()
      n.destroys = n.destroys + 1
      local timers = {}
      self._stop_patrolling_timers = timers
      local ok, err = pcall(stock_destroy, self, ...)
      for _, timer in pairs(timers) do
         timer:destroy()
      end
      self._stop_patrolling_timers = nil
      if not ok then
         error(err, 0)
      end
   end
   log('party_destroy_patrol: on (a party destroyed with members removes them all and is disbanded)')
end
LATE_FIXES.party_destroy_patrol = fix_party_destroy_patrol
end

-- PATCH 81 (error path; on unless mods.stonehearth.stonehearth_expanded_crafter_info_no_population = 0; AOC list V-1271) ------------
-- ACE's CrafterInfoController:_create_maps (services/server/crafter_info/crafter_info_controller.lua:54-113) clears the
-- recipe map and the order lists, then indexes the player's population (:61-62) unchecked. A player without one (e.g. a
-- multiplayer player who was removed) raises there at post_activate (28-33), so on every load, and at every kingdom
-- change of that player (47-52). Now, when the player has no population, the maps are cleared as ACE's first lines do
-- (the state ACE's error leaves) and the function returns; with a population ACE's function runs as it is.
do   -- PATCH 81: its locals stay in this block (the main chunk may hold at most 200 locals)
local CRAFTER_INFO_ACE_FILE = 'stonehearth_ace/services/server/crafter_info/crafter_info_controller.lua'

local function fix_crafter_info_no_population()
   if not opted_in('stonehearth_expanded_crafter_info_no_population', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_crafter_info_no_population = 0; default 1)'
   end
   local okr, CIC = pcall(radiant.mods.require, 'stonehearth_ace.services.server.crafter_info.crafter_info_controller')
   if not okr or type(CIC) ~= 'table' then
      return 'CrafterInfoController not found'
   end
   if not same_span(CIC._create_maps, CRAFTER_INFO_ACE_FILE, 54, 113) then
      return 'CrafterInfoController:_create_maps is not the ACE 0.9.6.21b one (' .. CRAFTER_INFO_ACE_FILE .. ':54-113)'
   end
   local n = { no_population = 0 }
   stonehearth_expanded_ace._crafter_info_no_population = n            -- (offline test)
   local ran = first_run('crafter_info_no_population')
   local ace_create_maps = CIC._create_maps
   CIC._create_maps = function(self, ...)
      local player_id = self._sv.player_id
      if type(player_id) == 'string' and stonehearth.population:get_population(player_id) == nil then
         self._recipe_map:clear()                                     -- ACE's 55-56
         self._sv._order_lists = {}
         ran()
         n.no_population = n.no_population + 1
         log(string.format('crafter_info_no_population: player %s has no population; its crafter info stays empty (%d times)', player_id, n.no_population))
         return
      end
      return ace_create_maps(self, ...)
   end
   log('crafter_info_no_population: on (crafter info for a player without a population stays empty)')
end
LATE_FIXES.crafter_info_no_population = fix_crafter_info_no_population
end

-- PATCH 82 (error path; on unless mods.stonehearth.stonehearth_expanded_quest_storage_bulletin_gone = 0; AOC list V-1278) -----------
-- ACE's QuestStorageComponent keeps the quest's bulletin it is given (components/quest_storage/quest_storage_component.lua
-- set_bulletin 127-135, called by ace_collection_quest_encounter.lua:103 and ace_game_master_lib.lua:88) and writes a row
-- into it at every item change: _evaluate_requirements_satisfied (312-330, from the storage listeners 287-297) calls
-- add_i18n_data on it (:319). A bulletin that is gone meanwhile (its controller destroyed, or no longer a bulletin) raises
-- there, so the item change's quantity is counted but the all-requirements event (:327-329) never comes. Now the row is
-- written only to a bulletin that is still live: not marked destroyed (__destroyed, as ACE itself checks a bulletin in
-- merchant_component.lua:113; a controller restored dead answers every field, so it reads as destroyed too) and with an
-- add_i18n_data method; the check cannot raise. Quantity, satisfied flag and the event are ACE's lines; the function is
-- ACE's line for line otherwise (changed lines marked [stonehearth_expanded]).
do   -- PATCH 82: its locals stay in this block (the main chunk may hold at most 200 locals)
local QUEST_STORAGE_ACE_FILE = 'stonehearth_ace/components/quest_storage/quest_storage_component.lua'

local function fix_quest_storage_bulletin_gone()
   if not opted_in('stonehearth_expanded_quest_storage_bulletin_gone', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_quest_storage_bulletin_gone = 0; default 1)'
   end
   local okr, QSC = pcall(radiant.mods.require, 'stonehearth_ace.components.quest_storage.quest_storage_component')
   if not okr or type(QSC) ~= 'table' then
      return 'QuestStorageComponent not found'
   end
   if not same_span(QSC._evaluate_requirements_satisfied, QUEST_STORAGE_ACE_FILE, 312, 330) then
      return 'QuestStorageComponent:_evaluate_requirements_satisfied is not the ACE 0.9.6.21b one (' .. QUEST_STORAGE_ACE_FILE .. ':312-330)'
   end
   local n = { skipped = 0 }
   stonehearth_expanded_ace._quest_storage_bulletin_gone = n           -- (offline test)
   local ran = first_run('quest_storage_bulletin_gone')
   local report = every_minute('quest_storage_bulletin_gone', function()
      return string.format('%d quest storage rows not written to a bulletin that is gone (ACE: a script error each)', n.skipped)
   end)
   local function bulletin_live(bulletin)
      local ok, live = pcall(function()
         if bulletin.__destroyed then
            return false
         end
         return type(bulletin.add_i18n_data) == 'function'
      end)
      return ok and live == true
   end
   QSC._evaluate_requirements_satisfied = function(self, changed)     -- ACE 312-330, the row only for a live bulletin
      changed.quantity = changed.entity:add_component('stonehearth:storage'):get_num_items()
      changed.satisfied = changed.quantity >= changed.requirement.quantity
      if self._sv.bulletin and not bulletin_live(self._sv.bulletin) then   -- [stonehearth_expanded] a bulletin that is gone: no row
         ran()                                                        -- [stonehearth_expanded]
         n.skipped = n.skipped + 1                                    -- [stonehearth_expanded]
         report()                                                     -- [stonehearth_expanded]
      elseif self._sv.bulletin then                                   -- [stonehearth_expanded] (ACE: if)
         local copied = radiant.shallow_copy(changed)
         copied.entity = nil
         copied.items_cached_class = copied.satisfied and 'fullyCached' or 'notFullyCached'
         self._sv.bulletin:add_i18n_data('req_' .. changed.id, copied)
      end

      local all_satisfied = true
      for _, storage in ipairs(self._sv.storages) do
         all_satisfied = all_satisfied and storage.satisfied
      end

      if all_satisfied then
         radiant.events.trigger(self._entity, 'stonehearth_ace:quest_storage:all_requirements_satisfied')
      end
   end
   log('quest_storage_bulletin_gone: on (a quest storage writes its rows only to a bulletin that is still there)')
end
LATE_FIXES.quest_storage_bulletin_gone = fix_quest_storage_bulletin_gone
end

-- PATCH 83 (exact; on unless mods.stonehearth.stonehearth_expanded_universal_storage_transfer_typo = 0; AOC list V-1225) -------------
-- ACE's UniversalStorage:_transfer_all_queued_items (services/server/universal_storage/universal_storage.lua:431-444,
-- run once the player's inventory is loaded, 83-99) moves the items queued for access nodes into their universal
-- storages with the per-item filter cache reset skipped (:434, skip_reset), meaning to reset each destination storage's
-- filter caches once afterwards (:439-441). That loop names `desination` (:440, a typo for destination, a nil global:
-- an error if it ever ran), but it never runs: _transfer_queued_items (446-459) returns nothing, so the destination list
-- is always empty. So in ACE 0.9.6.21b there is no error (the queues are cleared, :442-443), and the storages' filter
-- caches (ace_storage_component.lua 328-349) are never told about the items that went in. Now the function is ACE's line
-- for line with the right name, and each destination is the storage that _transfer_queued_items filled (the one it was
-- given, when it had items and a storage): every such storage gets one reset_storage_filter_caches, as ACE's own
-- non-bulk path does per item (:454-456). Separate functions from PATCH 67 (post_activate, destroy): both apply.
-- Nil guard (aoc0992-fixes, comparison Q2): ACE's reset_storage_filter_caches (ace_storage_component.lua 344-349) walks
-- self._storage_filter_cache, a table its activate makes (:69). A storage whose component has not activated yet (the
-- inventory's load can come first), or whose activation was skipped while it was destroyed, has no such table: the walk
-- would raise inside this load-time transfer. Such a storage (or a destination no longer valid) is skipped: it has no
-- filter cache to refresh, and the caches it makes later start from its items (_get_filter_cache).
do   -- PATCH 83: its locals stay in this block (the main chunk may hold at most 200 locals)
local US_TRANSFER_ACE_FILE = 'stonehearth_ace/services/server/universal_storage/universal_storage.lua'
local function has_filter_caches(destination)                        -- the storage component exists and has activated
   local storage = destination:is_valid() and destination:get_component('stonehearth:storage')
   if not storage then
      return false
   end
   return type(storage) ~= 'table' or rawget(storage, '_storage_filter_cache') ~= nil
end

local function fix_universal_storage_transfer_typo()
   if not opted_in('stonehearth_expanded_universal_storage_transfer_typo', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_universal_storage_transfer_typo = 0; default 1)'
   end
   -- AOC kept (docs\aoc_best_of.md, 2026-12-05 look): AOC's s9b copies of both functions carry its V-332 deferral and a saved
   -- pending journal that V-526 shares; replacing them (AOC first) or making them skip (ours first) loses those. Not exact.
   if rawget(_G, 'aoc') ~= nil then          -- AOC's fix of this function also keeps the items (its V-526); ours would make it skip
      return aoc_watch.add('universal_storage_transfer_typo', 's9b / V-526', 'UniversalStorage:_transfer_all_queued_items', 'v080_wins.lua',
            function() return radiant.mods.require('stonehearth_ace.services.server.universal_storage.universal_storage')._transfer_all_queued_items end)
   end
   local okr, US = pcall(radiant.mods.require, 'stonehearth_ace.services.server.universal_storage.universal_storage')
   if not okr or type(US) ~= 'table' then
      return 'UniversalStorage not found'
   end
   if not same_span(US._transfer_all_queued_items, US_TRANSFER_ACE_FILE, 431, 444, 432, 445)
         or not same_span(US._transfer_queued_items, US_TRANSFER_ACE_FILE, 446, 459, 447, 460) then
      return 'UniversalStorage _transfer_all_queued_items / _transfer_queued_items are not the ACE 0.9.6.21b ones or the 0.9.6.22 ones ('
         .. US_TRANSFER_ACE_FILE .. ':431-444, 446-459 / 432-445, 447-460)'
   end
   local n = { refreshed = 0, not_active = 0 }
   stonehearth_expanded_ace._universal_storage_transfer_typo = n       -- (offline test)
   local ran = first_run('universal_storage_transfer_typo')
   US._transfer_all_queued_items = function(self)                     -- ACE 431-444, its cache reset made to run
      local destinations = {}
      for id, items in pairs(self._queued_items) do
         local storage = self._queued_destination_storage[id]          -- [stonehearth_expanded] (ACE: inline in the next line)
         local destination = self:_transfer_queued_items(items, storage, true)   -- [stonehearth_expanded] (ACE: the lookup inline)
         destination = destination or (items and storage) or nil     -- [stonehearth_expanded] it returns nothing: the storage it filled
         if destination then
            destinations[destination:get_id()] = destination
         end
      end
      for id, destination in pairs(destinations) do
         if has_filter_caches(destination) then                       -- [stonehearth_expanded] nil guard (aoc0992-fixes)
            destination:get_component('stonehearth:storage'):reset_storage_filter_caches()   -- [stonehearth_expanded] ACE: desination
            ran()                                                     -- [stonehearth_expanded]
            n.refreshed = n.refreshed + 1                             -- [stonehearth_expanded]
         else                                                         -- [stonehearth_expanded]
            n.not_active = n.not_active + 1                           -- [stonehearth_expanded]
            if n.not_active == 1 or n.not_active % 100 == 0 then      -- [stonehearth_expanded]
               log(string.format('universal_storage_transfer_typo: a storage filled at load has no filter caches yet (not activated); nothing to refresh there (%d times)', n.not_active))   -- [stonehearth_expanded]
            end                                                       -- [stonehearth_expanded]
         end                                                          -- [stonehearth_expanded]
      end
      self._queued_destination_storage = {}
      self._queued_items = {}
   end
   log('universal_storage_transfer_typo: on (universal storages filled at load refresh their filter caches once)')
end
LATE_FIXES.universal_storage_transfer_typo = fix_universal_storage_transfer_typo
end

-- PATCH 84 (exact, save size; on unless mods.stonehearth.stonehearth_expanded_craft_order_self_list = 0; AOC list V-1237) ----------
-- ACE links the crafting orders made for one request (an order and the orders for its missing ingredients): its
-- add_order gives each of them its own shallow copy of the full list, itself included (monkey_patches/
-- ace_craft_order_list.lua:346-355, set_associated_orders). When an order is finished or cancelled, ACE's
-- AceCraftOrder:destroy (monkey_patches/ace_craft_order.lua:100-118) calls remove_associated_order (649-678), which takes
-- it out of the OTHER orders' lists but keeps its own (the clearing line :675 is commented out). So a destroyed order
-- keeps a list that holds itself and the orders it was linked with: it references itself (and dead orders reference each
-- other), so it is never let go and stays in every save. Now, after ACE's destroy has run as it is, the destroyed
-- order's own list is dropped (ACE's commented-out line). The live orders' lists (and the entries, which the copies
-- share) are not touched. Forward only: orders already dead in a save stay there.
do   -- PATCH 84: its locals stay in this block (the main chunk may hold at most 200 locals)
local CRAFT_ORDER_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_craft_order.lua'

local function fix_craft_order_self_list()
   if not opted_in('stonehearth_expanded_craft_order_self_list', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_craft_order_self_list = 0; default 1)'
   end
   local okr, CO = pcall(radiant.mods.require, 'stonehearth.components.workshop.craft_order')
   if not okr or type(CO) ~= 'table' then
      return 'CraftOrder not found'
   end
   -- ACE's class library keeps a class's own destroy at __user_destroy and answers CO.destroy with its wrapper (see
   -- PATCH 67); assigning CO.destroy below lands at __user_destroy again
   local ace_destroy = rawget(CO, '__user_destroy') or CO.destroy
   if not same_span(ace_destroy, CRAFT_ORDER_ACE_FILE, 100, 118)
         or not same_span(CO.remove_associated_order, CRAFT_ORDER_ACE_FILE, 649, 678) then
      return 'CraftOrder destroy / remove_associated_order are not the ACE 0.9.6.21b ones (' .. CRAFT_ORDER_ACE_FILE
         .. ':100-118 (as __user_destroy), 649-678)'
   end
   local n = { dropped = 0 }
   stonehearth_expanded_ace._craft_order_self_list = n                 -- (offline test)
   local ran = first_run('craft_order_self_list')
   CO.destroy = function(self, ...)
      ace_destroy(self, ...)
      local sv = self._sv
      if type(sv) == 'table' and sv.associated_orders ~= nil then
         sv.associated_orders = nil                                   -- ace_craft_order.lua:675, commented out there
         self.__saved_variables:mark_changed()
         ran()
         n.dropped = n.dropped + 1
      end
   end
   log('craft_order_self_list: on (a finished crafting order lets go of its list of linked orders)')
end
LATE_FIXES.craft_order_self_list = fix_craft_order_self_list
end

-- PATCH 97 (error path; on unless mods.stonehearth.stonehearth_expanded_faction_destroyed_combat = 0; AOC list V-1277) -----------------
-- The ACE twin of stonehearth_expanded_bugfix's faction_destroyed_listeners (which stands down for this function when ACE is loaded).
-- A population destroyed when a multiplayer player is removed (stock population_faction.lua destroy 217-247 destroys its
-- threat datastore and sets self._sv.threat_data to nil, :243-246) keeps its engagement listener (stock
-- _create_combat_listener 1328-1336, never removed at destroy), and engagement reports come with trigger_async
-- (combat_service.lua:795-803), so one queued before the removal is delivered after it. ACE replaces the handler:
-- AcePopulationFaction:_on_combat_started (monkey_patches/ace_population_faction.lua:623-640) reads
-- self._sv.threat_data:get_data() in its first line (:624): "attempt to index field 'threat_data' (a nil value)", one
-- script error per report. Now it returns at once when the threat datastore is gone. Only a destroyed population has
-- none (stock create :114 and fixup_post_load :1346 make it) and ACE raises every time it is missing, so nothing else
-- changes; a population with one runs ACE's function as it is. The stock listener holds the function it was given
-- (:1331-1334), so this reaches listeners made after the patch: every listener of a loaded game (populations activate
-- after required_loaded, when this applies) and of a population made later. (With stonehearth_expanded_bugfix's combat_music_threat
-- on, its own engagement handler, guarded the same way, replaces the listener.)
do   -- PATCH 97: its locals stay in this block (the main chunk may hold at most 200 locals)
local FACTION_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_population_faction.lua'

local function fix_faction_destroyed_combat()
   if not opted_in('stonehearth_expanded_faction_destroyed_combat', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_faction_destroyed_combat = 0; default 1)'
   end
   local okr, PF = pcall(radiant.mods.require, 'stonehearth.services.server.population.population_faction')
   if not okr or type(PF) ~= 'table' then
      return 'PopulationFaction not found'
   end
   if not same_span(PF._on_combat_started, FACTION_ACE_FILE, 623, 640) then
      return 'PopulationFaction:_on_combat_started is not the ACE 0.9.6.21b one (' .. FACTION_ACE_FILE .. ':623-640)'
   end
   local n = { ignored = 0 }
   stonehearth_expanded_ace._faction_destroyed_combat = n              -- (offline test)
   local ran = first_run('faction_destroyed_combat')
   local ace_started = PF._on_combat_started
   PF._on_combat_started = function(self, ...)
      if self._sv.threat_data == nil then                              -- destroyed (population_faction.lua:243-246)
         ran()
         n.ignored = n.ignored + 1
         if n.ignored == 1 or n.ignored % 100 == 0 then
            log(string.format('faction_destroyed_combat: an engagement report for the removed population %s ignored (its threat datastore is gone; ACE: script error) (%d times)',
                  tostring(self._sv.player_id), n.ignored))
         end
         return
      end
      return ace_started(self, ...)
   end
   log('faction_destroyed_combat: on (an engagement report for a removed population is ignored)')
end
LATE_FIXES.faction_destroyed_combat = fix_faction_destroyed_combat
end

-- PATCH 104 (stuck state only; on unless mods.stonehearth.stonehearth_expanded_cleric_heal_unstick = 0; ACE Discord 2023-24) ---------
-- Reported on ACE's Discord: a cleric healing someone can get stuck in its heal animation and stay so "until you tell
-- them to move or you restart the game", often when the patient goes to bed ("requiring medical attention") during the
-- animation; enemy clerics too, healing themselves. Both heals do their wait the same way: ACE's HealRangedInSight.run
-- (execute_heal_action.lua:71-117) and HealEntityAdjacentWithMagic.run (heal_entity_adjacent_with_magic_action.lua:
-- 14-61) start the in-progress effects, arm the impact timer and then wait in stonehearth:run_effect for the heal
-- animation (stock run_effect_action.lua:73-100: ai:suspend until the effect's finish timer resumes the thread; the
-- effect stays in the healer's effect list until then, cleanup_on_finish is false). The animations take 3.0 s
-- (combat_1h_heal) to 7.6 s (combat_heal_long, speed 0.4). If that wait never ends, nothing in the heal ends it: the
-- cleric holds the pose until something of higher priority preempts it (a move order: the report's way out) or a reload
-- restarts its AI. Two in-game probes (docs\cleric_heal_stuck.md: about 100 heals, the patient hit, knocked out or given
-- the bed buff mid-animation, self-heals) did not reproduce it, so the cause is not proven. This ends the stuck state
-- whatever the cause: every heal run gets a game-time watchdog of 30 s (4x the longest heal animation). A run that has
-- neither returned nor been stopped by then is aborted (ai:abort from the timer, as stock abort_on_event_triggered aborts
-- from a listener) and logged with the healer's effects at that moment, so a tester's log shows which wait hung. A heal
-- that ends in time (every heal of both probes) is not changed: the timer goes when the run returns or stops.
do   -- PATCH 104: its locals stay in this block (the main chunk may hold at most 200 locals)
local UNSTICK_RANGED_FILE = 'stonehearth_ace/ai/actions/combat/execute_heal_action.lua'
local UNSTICK_MAGIC_FILE = 'stonehearth_ace/ai/actions/health/heal_entity_adjacent_with_magic_action.lua'
local UNSTICK_MS = 30000

local function fix_cleric_heal_unstick()
   if not opted_in('stonehearth_expanded_cleric_heal_unstick', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_cleric_heal_unstick = 0; default 1)'
   end
   -- the same functions (same lines) in ACE 0.9.6.21b and 0.9.6.22
   local Ranged = load_action({ 'stonehearth/ai/actions/combat/execute_heal_action.lua' })
   local Magic = load_action({ 'stonehearth_ace:actions:health:heal_entity_adjacent_with_magic', UNSTICK_MAGIC_FILE })
   if type(Ranged) ~= 'table' or not same_span(Ranged.run, UNSTICK_RANGED_FILE, 71, 117)
         or not same_span(Ranged.stop, UNSTICK_RANGED_FILE, 119, 128) then
      return 'HealRangedInSight run / stop are not the ACE 0.9.6.21b / 0.9.6.22 ones (' .. UNSTICK_RANGED_FILE .. ':71-117, 119-128)'
   end
   if type(Magic) ~= 'table' or not same_span(Magic.run, UNSTICK_MAGIC_FILE, 14, 61)
         or not same_span(Magic.stop, UNSTICK_MAGIC_FILE, 63, 70) then
      return 'HealEntityAdjacentWithMagic run / stop are not the ACE 0.9.6.21b / 0.9.6.22 ones (' .. UNSTICK_MAGIC_FILE .. ':14-61, 63-70)'
   end
   local n = { runs = 0, aborted = 0 }
   stonehearth_expanded_ace._cleric_heal_unstick = n                  -- (offline test)
   local ran = first_run('cleric_heal_unstick')

   local function name_of(e)
      local ok, s = pcall(tostring, e)
      return ok and s or '?'
   end
   local function effects_of(e)   -- the healer's effects now: a finished one still listed = a wait that was never resumed
      local ok, text = pcall(function()
         local mgr = radiant.effects.get_effect_mgr(e)
         local list = mgr and rawget(mgr, '_effects')
         local parts = {}
         if type(list) == 'table' then
            for eff in pairs(list) do
               local state = rawget(eff, '_running') == false and 'finished'
                     or (rawget(eff, '_finish_timer') == nil and 'endless' or 'running')
               parts[#parts + 1] = tostring(rawget(eff, '_name')) .. ' (' .. state .. ')'
               if #parts >= 8 then break end
            end
         end
         return #parts > 0 and table.concat(parts, ', ') or 'none'
      end)
      return ok and text or ('? ' .. tostring(text))
   end
   local function end_watch(self, w)
      if w == nil then
         return
      end
      if rawget(self, '_stonehearth_expanded_heal_watch') == w then
         self._stonehearth_expanded_heal_watch = nil
      end
      if w.timer then
         w.timer:destroy()
         w.timer = nil
      end
   end
   local function guard(Class, kind, effect_of)
      local ace_run, ace_stop = Class.run, Class.stop
      Class.run = function(self, ai, entity, args)
         ran()
         n.runs = n.runs + 1
         end_watch(self, rawget(self, '_stonehearth_expanded_heal_watch'))           -- left by an earlier run of this instance
         local w = {}
         self._stonehearth_expanded_heal_watch = w
         w.timer = radiant.gamestate.set_timer('stonehearth_expanded_ace cleric heal unstick', UNSTICK_MS, function()
               w.timer = nil
               if rawget(self, '_stonehearth_expanded_heal_watch') ~= w then
                  return                                               -- that run ended meanwhile
               end
               self._stonehearth_expanded_heal_watch = nil
               if not entity:is_valid() then
                  return
               end
               n.aborted = n.aborted + 1
               if n.aborted <= 20 or n.aborted % 100 == 0 then   -- (a stuck state that keeps coming back: not every 30 s)
                  local oke, effect = pcall(effect_of, self, entity)
                  log(string.format('cleric_heal_unstick: %s heal of %s by %s still running after %d s (heal effect %s; healer effects: %s): aborted (%d so far)',
                        kind, name_of(args and (args.target or args.container)), name_of(entity), UNSTICK_MS / 1000,
                        oke and tostring(effect) or '?', effects_of(entity), n.aborted))
               end
               local ok, err = pcall(ai.abort, ai, 'stonehearth_expanded_ace: heal still running after 30 s (stuck in its animation)')
               if not ok then
                  log('cleric_heal_unstick: abort failed: ' .. tostring(err))
               end
            end)
         ace_run(self, ai, entity, args)
         end_watch(self, w)                                            -- returned (an abort or a preemption goes through stop)
      end
      Class.stop = function(self, ai, entity, args)
         end_watch(self, rawget(self, '_stonehearth_expanded_heal_watch'))
         return ace_stop(self, ai, entity, args)
      end
   end
   guard(Ranged, 'ranged', function(self)
         return self._heal_info and self._heal_info.effect
      end)
   guard(Magic, 'magic', function(self, entity)
         local job = entity:get_component('stonehearth:job')
         local caps = job and job:get_curr_job_controller():get_medic_capabilities()
         return (caps and caps.cast_effect) or (stonehearth.constants.effects and stonehearth.constants.effects.CAST_HEAL)
      end)
   log('cleric_heal_unstick: on (a heal still running 30 s after it started is ended)')
end
LATE_FIXES.cleric_heal_unstick = fix_cleric_heal_unstick

-- PATCH 106 (GAMEPLAY: timing; on by default, off: mods.stonehearth.stonehearth_expanded_healing_item_lease_wake = 0; AOC list V-974,
-- catalogue E16) -----------------------------------------------------------------------------------------------------------
-- ACE's find_healing_item (ai/actions/health/find_healing_item_action.lua, the same file in 0.9.6.21b and 0.9.6.22) looks
-- through the healing item tracker for a medicine that cures the patient's conditions and that this healer can reserve
-- (_check_healing_item 63-78: a match reserved by someone else is skipped at :72-74). When none is free, start_thinking
-- (15-33) waits only for a NEW medicine in the tracker or the healer's level-up (:28-31); when the other healer's
-- reservation ends, nothing wakes it, so the healer stands by its patient until some unrelated medicine is made or moved.
-- With the switch on, the matches skipped only for their reservation (up to 8) are recorded, and while no medicine is
-- chosen the action listens on them for 'stonehearth:lease_released_entity_provider' (as PATCH 41 does for storage
-- picks, and stock's item search); one game loop after a reservation ends (not inside the release) it looks again with
-- ACE's own _check_all_tracker_items. _check_healing_item is ACE's lines 63-78 with the recording line; start_thinking,
-- _check_all_tracker_items, _on_healing_item_added are ACE's, called through; destroy drops our listeners first.
local HEAL_ITEM_ACE_FILE = 'stonehearth_ace/ai/actions/health/find_healing_item_action.lua'
local HEAL_WAKE_ITEMS = 8

local function fix_healing_item_lease_wake()
   if not opted_in('stonehearth_expanded_healing_item_lease_wake', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_healing_item_lease_wake = 0; default 1)'
   end
   local FHI = load_action({ 'stonehearth_ace:actions:health:find_healing_item', HEAL_ITEM_ACE_FILE })
   if type(FHI) ~= 'table' or not same_span(FHI.start_thinking, HEAL_ITEM_ACE_FILE, 15, 33)
         or not same_span(FHI._check_all_tracker_items, HEAL_ITEM_ACE_FILE, 39, 49)
         or not same_span(FHI._on_healing_item_added, HEAL_ITEM_ACE_FILE, 51, 61)
         or not same_span(FHI._check_healing_item, HEAL_ITEM_ACE_FILE, 63, 78)
         or not same_span(FHI.destroy, HEAL_ITEM_ACE_FILE, 105, 115) then
      return 'FindHealingItem is not the ACE 0.9.6.21b / 0.9.6.22 one (' .. HEAL_ITEM_ACE_FILE .. ':15-33, 39-49, 51-61, 63-78, 105-115)'
   end
   local okh, healing_lib = pcall(radiant.mods.require, 'stonehearth_ace.ai.lib.healing_lib')
   if not okh or type(healing_lib) ~= 'table' or type(healing_lib.filter_healing_item) ~= 'function'
         or type(healing_lib.get_filter_guts_health_missing) ~= 'function' then
      return 'ACE\'s healing_lib not found'
   end
   local LEASE = stonehearth.constants and stonehearth.constants.ai and stonehearth.constants.ai.RESERVATION_LEASE_NAME
   if type(LEASE) ~= 'string' then
      return 'stonehearth.constants.ai.RESERVATION_LEASE_NAME not found'
   end
   local n = { waits = 0, woken = 0, found = 0 }
   stonehearth_expanded_ace._healing_item_lease_wake = n                -- (offline test)
   local ran = first_run('healing_item_lease_wake')
   local report = every_minute('healing_item_lease_wake', function()
      return string.format('%d medicine searches found every match reserved and waited; %d were woken by a release, %d of them then found one (ACE: no wake)',
            n.waits, n.woken, n.found)
   end)
   local ace_start, ace_check_all, ace_added, ace_destroy = FHI.start_thinking, FHI._check_all_tracker_items,
         FHI._on_healing_item_added, FHI.destroy
   local function drop(self)
      local listeners = rawget(self, '_stonehearth_expanded_heal_wait')
      if listeners then
         self._stonehearth_expanded_heal_wait = nil
         for _, l in ipairs(listeners) do
            l:destroy()
         end
      end
      local timer = rawget(self, '_stonehearth_expanded_heal_timer')
      if timer then
         self._stonehearth_expanded_heal_timer = nil
         timer:destroy()
      end
   end
   local arm
   arm = function(self)                                                -- listen on the recorded matches while nothing is chosen
      drop(self)
      local reserved = rawget(self, '_stonehearth_expanded_heal_reserved')
      if self._ready or not rawget(self, '_stonehearth_expanded_heal_thinking') or not reserved or #reserved == 0 then
         return
      end
      n.waits = n.waits + 1
      report()
      local listeners = {}
      self._stonehearth_expanded_heal_wait = listeners
      local function released(e)
         if rawget(e, 'lease_name') ~= LEASE or rawget(self, '_stonehearth_expanded_heal_wait') ~= listeners then
            return
         end
         drop(self)
         self._stonehearth_expanded_heal_timer = radiant.on_game_loop_once('stonehearth_expanded_ace healing item lease wake', function()
               self._stonehearth_expanded_heal_timer = nil
               if rawget(self, '_stonehearth_expanded_heal_thinking') and not self._ready and self._tracker then
                  n.woken = n.woken + 1
                  self:_check_all_tracker_items()
                  if self._ready then
                     n.found = n.found + 1
                  else
                     arm(self)
                  end
                  report()
               end
            end)
      end
      for i, item in ipairs(reserved) do
         listeners[i] = radiant.events.listen(item, 'stonehearth:lease_released_entity_provider', released)
      end
   end
   FHI.start_thinking = function(self, ai, entity, args, ...)
      ran()
      drop(self)
      self._stonehearth_expanded_heal_thinking = true
      self._stonehearth_expanded_heal_reserved = {}
      local r = ace_start(self, ai, entity, args, ...)
      arm(self)
      return r
   end
   FHI._check_all_tracker_items = function(self, ...)
      self._stonehearth_expanded_heal_reserved = {}
      return ace_check_all(self, ...)
   end
   FHI._on_healing_item_added = function(self, ...)
      local r = ace_added(self, ...)
      if not self._ready and rawget(self, '_stonehearth_expanded_heal_thinking') then
         arm(self)
      end
      return r
   end
   -- ACE's _check_healing_item (find_healing_item_action.lua:63-78), with a match reserved by someone else recorded
   FHI._check_healing_item = function(self, item, guts, health)
      if not self._ready then
         if not guts or not health then
            guts, health = healing_lib.get_filter_guts_health_missing(self._target)
         end
         if not healing_lib.filter_healing_item(item, self._conditions, self._level, guts, health) then
            return
         end

         if not stonehearth.ai:can_acquire_ai_lease(item, self._entity) then
            local reserved = rawget(self, '_stonehearth_expanded_heal_reserved')                  -- [stonehearth_expanded]
            if reserved and #reserved < HEAL_WAKE_ITEMS then
               reserved[#reserved + 1] = item
            end
            return
         end

         table.insert(self._items, item)
      end
   end
   FHI.destroy = function(self, ...)
      self._stonehearth_expanded_heal_thinking = nil
      drop(self)
      return ace_destroy(self, ...)
   end
   log('healing_item_lease_wake: on (a healer waiting for reserved medicine looks again when a reservation ends)')
end
LATE_FIXES.healing_item_lease_wake = fix_healing_item_lease_wake
end

-- PATCH 108 (GAMEPLAY, on by default; off: mods.stonehearth.stonehearth_expanded_pass_out_off_build_site = 0; AOC list E13, V-146 /
-- V-919; user decision 2026-11-26) -------------------------------------------------------------------------------------
-- ACE's pass-out (ai/actions/sleeping/pass_out_when_exhausted_action.lua, the same file in 0.9.6.21b and 0.9.6.22: wait
-- for sleepiness >= MAX_SLEEPINESS, the passed_out posture, stonehearth:pass_out_exhausted = drop what it carries and
-- lie down where it stands) gets the step of stonehearth_expanded_bugfix sleep_off_build_site between the wait and the posture: a
-- citizen standing on an active build site, with a spot outside it that the topology connects, walks there first. The
-- step's action, its build-site test and the hook that gives every such entity the action are stonehearth_expanded_bugfix's (stock
-- code; defined when that file loads, so the order of the two applies does not matter). Anywhere else as ACE.
do   -- PATCH 108: its locals stay in this block (the main chunk may hold at most 200 locals)
local PASS_OUT_FILE = 'stonehearth_ace/ai/actions/sleeping/pass_out_when_exhausted_action.lua'
local PASS_OUT_URI = 'stonehearth_ace:actions:pass_out_when_exhausted'

local function fix_pass_out_off_build_site()
   if not opted_in('stonehearth_expanded_pass_out_off_build_site', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_pass_out_off_build_site = 0; default 1)'
   end
   local bugfix = rawget(_G, 'stonehearth_expanded_bugfix')
   local leave = type(bugfix) == 'table' and rawget(bugfix, '_leave_site') or nil
   if type(leave) ~= 'table' or type(leave.ensure) ~= 'function' or type(leave.insert) ~= 'function' then
      return 'needs stonehearth_expanded_bugfix\'s build-site step (not loaded)'
   end
   local okf, by_path = pcall(radiant.mods.load_script, PASS_OUT_FILE)
   local oka, by_alias = pcall(radiant.mods.load_script, PASS_OUT_URI)
   if not okf or not oka or type(by_path) ~= 'table' or by_path ~= by_alias then
      return 'the AI\'s pass_out_when_exhausted is not ACE\'s file (' .. PASS_OUT_FILE .. ')'
   end
   local shape = { { name = 'stonehearth:wait_for_expendable_resource_above',
                     args = { resource_name = 'sleepiness', value = stonehearth.constants.sleep.MAX_SLEEPINESS } },
                   { name = 'stonehearth:set_posture', args = { posture = 'stonehearth:passed_out' } },
                   { name = 'stonehearth:pass_out_exhausted' } }
   local hooked, why = leave.ensure()
   if not hooked then
      return why
   end
   leave.uris[PASS_OUT_URI] = true             -- (an entity with ACE's action and not stock's gets the step too)
   if not leave.insert(by_path, shape) then
      return 'pass_out_when_exhausted\'s steps are not the ACE 0.9.6.21b / 0.9.6.22 ones (wait for max sleepiness, passed_out posture, pass_out_exhausted)'
   end
   log('pass_out_off_build_site: on (an exhausted citizen on an active build site walks off it before passing out)')
end
LATE_FIXES.pass_out_off_build_site = fix_pass_out_off_build_site
end

-- PATCH 109 (GAMEPLAY, on by default; off: mods.stonehearth.stonehearth_expanded_drop_equipment_off_build_site = 0; user request
-- 2026-11-26: no items dropped or left on an ongoing build) -----------------------------------------------------------
-- ACE replaces the stock IncapacitationComponent:_drop_equipment with its own (monkey_patches/ace_incapacitation_component.lua
-- 16-38, the same lines in 0.9.6.21b and 0.9.6.22): an incapacitated or dying citizen's droppable equipment is dropped
-- where it lies. The ACE twin of stonehearth_expanded_bugfix build_site_drops' equipment piece: equipment that lands inside an active
-- build site's box is placed at the nearest spot outside it (stonehearth_expanded_bugfix's build-site test and placement). ACE's
-- function runs unchanged first; anywhere else nothing changes.
do   -- PATCH 109: its locals stay in this block (the main chunk may hold at most 200 locals)
local ACE_INCAP_FILE = 'stonehearth_ace/monkey_patches/ace_incapacitation_component.lua'

local function fix_drop_equipment_off_build_site()
   if not opted_in('stonehearth_expanded_drop_equipment_off_build_site', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_drop_equipment_off_build_site = 0; default 1)'
   end
   local bugfix = rawget(_G, 'stonehearth_expanded_bugfix')
   local site = type(bugfix) == 'table' and rawget(bugfix, '_site') or nil
   if type(site) ~= 'table' or type(site.relocate) ~= 'function' then
      return 'needs stonehearth_expanded_bugfix\'s build-site placement (not loaded)'
   end
   local okc, IC = pcall(radiant.mods.require, 'stonehearth.components.incapacitation.incapacitation_component')
   if not okc or type(IC) ~= 'table' or not same_span(IC._drop_equipment, ACE_INCAP_FILE, 16, 38) then
      return 'IncapacitationComponent._drop_equipment is not ACE 0.9.6.21b / 0.9.6.22\'s (' .. ACE_INCAP_FILE .. ':16-38)'
   end
   local ace_drop = IC._drop_equipment
   function IC:_drop_equipment(...)
      local ec = self._entity:get_component('stonehearth:equipment')
      local held = {}
      if ec and ec.get_all_dropable_items then
         for _, item in pairs(ec:get_all_dropable_items() or {}) do held[#held + 1] = item end
      end
      local r = ace_drop(self, ...)
      for _, item in ipairs(held) do site.relocate(item) end
      return r
   end
   log('drop_equipment_off_build_site: on (equipment an incapacitated citizen drops on an active build site is placed outside it)')
end
LATE_FIXES.drop_equipment_off_build_site = fix_drop_equipment_off_build_site
end

-- PATCH 110 (GAMEPLAY, on by default; off: mods.stonehearth.stonehearth_expanded_idle_drop_grace_ace = 0, or the base-game
-- switch mods.stonehearth_expanded_bugfix.idle_drop_grace = false; 1.1 item 19) --------------------------------------
-- ACE replaces DropCarryingWhenIdle:run (monkey_patches/ace_drop_carrying_when_idle_action.lua 4-9, the same lines in
-- 0.9.6.21b and 0.9.6.22b): one stonehearth:idle:breathe, then drop_backpack_contents_on_ground. The ACE twin of
-- stonehearth_expanded_bugfix idle_drop_grace: the idle breathes as often as that fix's grace before ACE's run (whose own
-- breath is counted), so a citizen idle for a moment between two tasks keeps its hands and backpack; a task that gets
-- ready meanwhile takes over. Still idle afterwards: ACE's breath and drop as before.
do   -- PATCH 110: its locals stay in this block (the main chunk may hold at most 200 locals)
local ACE_IDLE_DROP_FILE = 'stonehearth_ace/monkey_patches/ace_drop_carrying_when_idle_action.lua'

local function fix_idle_drop_grace_ace()
   if not opted_in('stonehearth_expanded_idle_drop_grace_ace', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_idle_drop_grace_ace = 0; default 1)'
   end
   local bugfix = rawget(_G, 'stonehearth_expanded_bugfix')
   local grace = type(bugfix) == 'table' and rawget(bugfix, '_idle_grace') or nil
   if type(grace) ~= 'table' or type(grace.breaths) ~= 'number' or type(grace.on) ~= 'function' or not grace.on() then
      return 'stonehearth_expanded_bugfix idle_drop_grace is off or not loaded (this is its ACE twin)'
   end
   local ok, DCI = pcall(radiant.mods.require, 'stonehearth.ai.actions.drop_carrying_when_idle_action')
   if not ok or type(DCI) ~= 'table' or not same_span(DCI.run, ACE_IDLE_DROP_FILE, 4, 9) then
      return 'DropCarryingWhenIdle:run is not ACE 0.9.6.21b / 0.9.6.22b\'s (' .. ACE_IDLE_DROP_FILE .. ':4-9)'
   end
   local ace_run = DCI.run
   local extra = math.max(0, grace.breaths - 1)                 -- ACE's run breathes once itself
   DCI.run = function(self, ai, entity, args)
      if grace.counts then grace.counts.idle_grace_runs = (grace.counts.idle_grace_runs or 0) + 1 end
      for _ = 1, extra do
         ai:execute('stonehearth:idle:breathe')                 -- a task that gets ready meanwhile takes over
      end
      return ace_run(self, ai, entity, args)
   end
   stonehearth_expanded_ace._idle_grace_ace_run = DCI.run                       -- (PATCH 113 accepts this wrapper)
   log(string.format('idle_drop_grace_ace: on (an idle citizen breathes %d times in all before ACE empties its hands and backpack)',
         extra + 1))
end
LATE_FIXES.idle_drop_grace_ace = fix_idle_drop_grace_ace
end

-- PATCH 111 (diagnostic, logging only; OFF by default, opt-in: mods.stonehearth.stonehearth_expanded_combat_probe = 1; 1.1 items
-- 29 / 18) ---------------------------------------------------------------------------------------------------------------
-- Counters before any combat change (research: ranged units that do not kite back, fighters that "ignore" orders). No
-- decision changes: every wrapper calls ACE's function with the same arguments and returns its results unchanged; the
-- counting runs afterwards, in pcall (a probe error is logged, at most 5 times, and changes nothing).
--  combat_probe_kite: ACE's CombatIdleKite (ai/actions/combat/combat_idle_kite_action.lua, the same text in 0.9.6.21b to
--    0.9.6.22c: start_thinking 16-45, _choose_destination 47-91; it replaces the stock file through ACE's manifest). Per
--    think: a destination chosen, or why not, in ACE's order: the target is friendly; no main weapon; more than 3 blocks
--    above the target (archers on walls never kite); weapon range 1 or less; already at range - 1 or farther (no need);
--    no direct path from the target to the unit, or one longer than the weapon range (a wall, fence, moat between them);
--    the direct-path end point is where the unit stands (blocked). The last two are told apart by whether ACE got as far
--    as radiant.terrain.get_direct_path_end_point (a pass-through wrapper notes the call while _choose_destination
--    runs). Kite runs: the compound's start (a goto to the destination began) and its stop: arrived (within 1 block of
--    the destination) or stopped early (preempted, e.g. by the next attack getting ready, or the goto failed). ACE's
--    class has no start / stop of its own; the probe adds counting-only ones (the engine looks them up by name per call;
--    stonehearth_expanded_bugfix kite_finish's, when already there, are accepted and called after ours, and the other way
--    round).
--    Why a run stopped early (2026-12-04; run 20261204_015829: 92 of 428 runs arrived), read at the stop, first match,
--    read-only (no add_component, no cooldown clean-up, no random draw): the unit is gone (died); the target is gone (not
--    valid); the unit has no primary target (out of combat or lost sight); its primary target is another entity (the
--    idle dispatcher's get_primary_target changed); the attack was ready (the combat state's saved cooldowns:
--    global_attack_recovery over and one attack of the unit's compiled ranged list, else melee list, off its own and its
--    shared cooldown - ACE's in_cooldown without its clean-up; equipment requirements not checked); the attack was not ready (something else
--    stopped the run: a failed goto, the leash, panic, an order, a stun, a higher idle action); cooldowns unreadable.
--    Also "no step taken" (the grid location at the stop is the one at the start) and the game seconds per run. Exact
--    check of the "attack ready" case: stock AttackRanged:run (attack_ranged_action.lua:74, ACE keeps it) is wrapped
--    pass-through (a tail call) and counts an attack begun by a unit within 2 s (game time) after its kite stopped early.
--  combat_probe_party_skip: ACE's _issue_individual_party_command (monkey_patches/ace_combat_server_commands_service.lua
--    28-39 in 0.9.6.21b, 29-40 since 0.9.6.22): a party order is not given to a member whose "job" work order is off
--    while the player's ACE gameplay setting issue_party_commands_when_job_disabled is off. Seen as: ACE did not call the
--    stock function it keeps (_ace_old__issue_individual_party_command = stock combat_server_commands_service.lua:718-735,
--    wrapped pass-through). The first 10 skips are logged at once.
-- One report every 5 min ("combat_probe: kite ..." / "combat_probe: party orders ..."). The base-game half of item 18 (the
-- order bookkeeping and the order's path search) is stonehearth_expanded_bugfix combat_order_probe.
do   -- PATCH 111: its locals stay in this block (the main chunk may hold at most 200 locals)
local KITE_ACE_FILE = 'stonehearth_ace/ai/actions/combat/combat_idle_kite_action.lua'
local ACE_ORDERS_FILE = 'stonehearth_ace/monkey_patches/ace_combat_server_commands_service.lua'
local STOCK_ORDERS_FILE = 'stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua'
local CP_REPORT_S = 300
local CP_SKIP_LOGS = 10
local CP = { errors = 0, kite = nil, party = nil, last = nil, timer = nil }
stonehearth_expanded_ace._combat_probe = CP                                  -- (offline test)

local function cp_off()
   if not opted_in('stonehearth_expanded_combat_probe', 0) then
      return 'off (diagnostic, opt-in: mods.stonehearth.stonehearth_expanded_combat_probe = 1)'
   end
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   return nil
end
local function cp_error(err)
   CP.errors = CP.errors + 1
   if CP.errors <= 5 then log('combat_probe: probe error (ACE unaffected): ' .. tostring(err)) end
end
local function new_kite_counts()
   return { thinks = 0, chosen = 0, friendly = 0, no_weapon = 0, above = 0, no_range = 0, in_range = 0, no_path = 0,
            blocked = 0, other = 0, runs = 0, arrived = 0, early = 0,
            unit_gone = 0, gone = 0, no_target = 0, switched = 0, ready = 0, not_ready = 0, unread = 0, no_step = 0, attack_after = 0,
            early_ms = 0, arrived_ms = 0 }
end
local CP_ATTACK_AFTER_MS = 2000                -- an attack begun this soon (game time) after a kite stopped early follows it
local function per_run(ms, n) return n > 0 and ms / n / 1000 or 0 end
local function cp_report()
   local now = radiant.get_realtime()
   local secs = now - (CP.last or now)
   local k = CP.kite
   if k then
      local w, t = k.win, k.tot
      log(string.format('combat_probe: kite, last %.0f s: %d thinks, destination chosen %d; no kite: friendly target %d, no weapon %d, '
            .. 'more than 3 above the target %d, weapon range 1 or less %d, already at range-1 or farther %d, no direct path '
            .. 'or one longer than the weapon range %d, blocked end point %d, other %d; kite runs started %d: arrived %d, '
            .. 'stopped early %d; since on: %d thinks, %d chosen, %d runs, %d arrived',
            secs, w.thinks, w.chosen, w.friendly, w.no_weapon, w.above, w.no_range, w.in_range, w.no_path, w.blocked,
            w.other, w.runs, w.arrived, w.early, t.thinks, t.chosen, t.runs, t.arrived))
      local after = k.attack_hooked and tostring(w.attack_after) or 'n/a (AttackRanged:run not wrapped)'
      local after_t = k.attack_hooked and tostring(t.attack_after) or 'n/a'
      log(string.format('combat_probe: kite stops, last %.0f s: stopped early %d: unit gone %d, target gone %d, no target %d, '
            .. 'target switched %d, attack ready %d, attack not ready %d, cooldowns unreadable %d (no step taken %d); an '
            .. 'attack begun within 2 s of an early stop %s; game seconds per run: stopped early %.1f, arrived %.1f; since on: '
            .. 'stopped early %d: unit gone %d, target gone %d, no target %d, target switched %d, attack ready %d, attack not '
            .. 'ready %d, cooldowns unreadable %d (no step taken %d); an attack begun within 2 s %s',
            secs, w.early, w.unit_gone, w.gone, w.no_target, w.switched, w.ready, w.not_ready, w.unread, w.no_step, after,
            per_run(w.early_ms, w.early), per_run(w.arrived_ms, w.arrived), t.early, t.unit_gone, t.gone, t.no_target,
            t.switched, t.ready, t.not_ready, t.unread, t.no_step, after_t))
      k.win = new_kite_counts()
      local gnow = radiant.gamestate.now()
      for id, at in pairs(k.early_at) do
         if gnow - at > CP_ATTACK_AFTER_MS then k.early_at[id] = nil end
      end
   end
   local p = CP.party
   if p then
      log(string.format('combat_probe: party orders, last %.0f s: given to %d members, not given %d (job work order off and ACE\'s '
            .. '"issue party commands when job disabled" off); since on: given %d, not given %d',
            secs, p.win.issued, p.win.skipped, p.tot.issued, p.tot.skipped))
      p.win = { issued = 0, skipped = 0 }
   end
   CP.last = now
end
CP.report = cp_report
local function cp_start_reports()
   if CP.timer then return end
   CP.last = radiant.get_realtime()
   CP.timer = radiant.set_realtime_interval('stonehearth_expanded_ace combat_probe', 30000, function()
         if radiant.get_realtime() - CP.last >= CP_REPORT_S then
            local ok, err = pcall(cp_report)
            if not ok then cp_error(err) end
         end
      end)
end

local function fix_combat_probe_kite()
   local off = cp_off()
   if off then
      return off
   end
   local KITE = load_action({ 'stonehearth:actions:combat:idle:kite', 'stonehearth/ai/actions/combat/combat_idle_kite_action.lua' })
   -- (a start / stop already there is accepted only from stonehearth_expanded_bugfix kite_finish, which chains ours too)
   local prev_start = type(KITE) == 'table' and rawget(KITE, 'start') or nil
   local prev_stop = type(KITE) == 'table' and rawget(KITE, 'stop') or nil
   if type(KITE) ~= 'table' or not same_span(KITE.start_thinking, KITE_ACE_FILE, 16, 45)
         or not same_span(KITE._choose_destination, KITE_ACE_FILE, 47, 91)
         or ((prev_start ~= nil or prev_stop ~= nil) and not rawget(KITE, '_shexp_kite_finish')) then
      return 'CombatIdleKite is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. KITE_ACE_FILE .. ':16-45, 47-91, no start / stop)'
   end
   local terrain = radiant.terrain
   if type(terrain) ~= 'table' or type(terrain.get_direct_path_end_point) ~= 'function' then
      return 'radiant.terrain.get_direct_path_end_point not found'
   end
   local K = { win = new_kite_counts(), tot = new_kite_counts(), early_at = {}, attack_hooked = false }
   CP.kite = K
   local ace_start, ace_choose, ace_end_point = KITE.start_thinking, KITE._choose_destination, terrain.get_direct_path_end_point
   local dests = setmetatable({}, { __mode = 'k' })     -- action instance -> the destination its last think chose
   local running = setmetatable({}, { __mode = 'k' })   -- action instance -> its run's destination (false: none known)
   local choosing, reached_end, choose_calls = false, false, 0
   local function note(reason)
      K.win[reason] = K.win[reason] + 1
   end
   terrain.get_direct_path_end_point = function(...)
      if choosing then reached_end = true end
      return ace_end_point(...)
   end
   -- after ACE's _choose_destination: a destination, or why none (ACE's checks in its order, :50-88)
   local function after_choose(self, dest, entity_location, target_location, weapon_range)
      choose_calls = choose_calls + 1
      if dest then
         dests[self] = dest
         K.win.chosen, K.tot.chosen = K.win.chosen + 1, K.tot.chosen + 1
         return
      end
      local dd = (tonumber(weapon_range) or 0) - 1
      if dd <= 0 then
         note('no_range')
      elseif (entity_location - target_location):length_squared() >= dd * dd then
         note('in_range')
      elseif reached_end then
         note('blocked')
      else
         note('no_path')
      end
   end
   local function choose_done(self, entity_location, target_location, weapon_range, ...)
      choosing = false
      local ok, err = pcall(after_choose, self, (...), entity_location, target_location, weapon_range)
      if not ok then cp_error(err) end
      return ...
   end
   KITE._choose_destination = function(self, entity, target, entity_location, target_location, weapon_range, ...)
      choosing, reached_end = true, false
      return choose_done(self, entity_location, target_location, weapon_range,
                         ace_choose(self, entity, target, entity_location, target_location, weapon_range, ...))
   end
   -- after ACE's start_thinking: when it returned before _choose_destination, why (ACE's checks in its order, :19-36)
   local function after_think(entity, args, calls_before)
      K.win.thinks, K.tot.thinks = K.win.thinks + 1, K.tot.thinks + 1
      if choose_calls ~= calls_before then
         return                                              -- counted by after_choose
      end
      local target = args and args.target
      if stonehearth.player:are_entities_friendly(entity, target) then
         return note('friendly')
      end
      local weapon = stonehearth.combat:get_main_weapon(entity)
      if not weapon or not weapon:is_valid() then
         return note('no_weapon')
      end
      local el, tl = radiant.entities.get_world_location(entity), radiant.entities.get_world_location(target)
      if el and tl and el.y > tl.y + 3 then
         return note('above')
      end
      note('other')
   end
   local function think_done(entity, args, calls_before, ...)
      local ok, err = pcall(after_think, entity, args, calls_before)
      if not ok then cp_error(err) end
      return ...
   end
   KITE.start_thinking = function(self, ai, entity, args, ...)
      dests[self] = nil
      return think_done(entity, args, choose_calls, ace_start(self, ai, entity, args, ...))
   end
   CP.kite_think, CP.kite_choose = KITE.start_thinking, KITE._choose_destination   -- (PATCH 114 accepts these wrappers)
   local function both(key, n)
      n = n or 1
      K.win[key], K.tot[key] = K.win[key] + n, K.tot[key] + n
   end
   local function on_start(self, entity, args)
      both('runs')
      running[self] = { dest = dests[self] or false, target = args and args.target, t0 = radiant.gamestate.now(),
                        from = radiant.entities.get_world_grid_location(entity) }
   end
   -- read-only cooldown check (ACE's in_cooldown: the name or its shared name, on the saved table, without the clean-up
   -- of expired entries that get_cooldown_end_time does)
   local function cd_on(cds, name, t)
      local e = name ~= nil and cds[name] or nil
      return type(e) == 'number' and t < e
   end
   local function attack_ready(cs, t)                       -- true / false; nil: the cooldowns are not readable
      local sv = cs._sv
      local cds = type(sv) == 'table' and sv.cooldowns
      if type(cds) ~= 'table' then
         return nil
      end
      if cd_on(cds, 'global_attack_recovery', t) then
         return false
      end
      local lists = cs._combat_actions
      for _, key in ipairs({ 'stonehearth:combat:ranged_attacks', 'stonehearth:combat:melee_attacks' }) do
         local list = type(lists) == 'table' and lists[key]
         if type(list) == 'table' and #list > 0 then
            for _, info in ipairs(list) do
               if not cd_on(cds, info.name, t) and not cd_on(cds, info.shared_cooldown_name, t) then
                  return true
               end
            end
            return false
         end
      end
      return true                                            -- no attack list compiled yet: the global recovery alone
   end
   local function early_reason(entity, target, t)
      if not entity:is_valid() then
         return 'unit_gone'
      elseif not (target and target:is_valid()) then
         return 'gone'
      end
      local cs = entity:get_component('stonehearth:combat_state')
      if not cs then
         return 'unread'
      end
      local primary = cs:get_primary_target()
      if primary == nil then
         return 'no_target'
      elseif primary ~= target then
         return 'switched'
      end
      local ready = attack_ready(cs, t)
      if ready == nil then
         return 'unread'
      end
      return ready and 'ready' or 'not_ready'
   end
   local function on_stop(self, entity)
      local rec = running[self]
      if rec == nil then
         return                                              -- (a stop without a start: not a run)
      end
      running[self] = nil
      local dest = rec.dest
      local t = radiant.gamestate.now()
      local loc = entity:is_valid() and radiant.entities.get_world_grid_location(entity) or nil
      if dest and loc and loc:distance_to(dest) <= 1 then
         K.win.arrived, K.tot.arrived = K.win.arrived + 1, K.tot.arrived + 1
         both('arrived_ms', t - rec.t0)
      else
         both('early')
         both('early_ms', t - rec.t0)
         both(early_reason(entity, rec.target, t))
         if loc and rec.from and loc == rec.from then
            both('no_step')
         end
         if entity:is_valid() then
            K.early_at[entity:get_id()] = t
         end
      end
   end
   KITE._shexp_kite_probe = true                            -- (stonehearth_expanded_bugfix kite_finish accepts and chains these)
   KITE.start = function(self, ai, entity, args, ...)       -- (counting only; ACE's class has none)
      local ok, err = pcall(on_start, self, entity, args)
      if not ok then cp_error(err) end
      if prev_start then return prev_start(self, ai, entity, args, ...) end
   end
   KITE.stop = function(self, ai, entity, args, ...)
      local ok, err = pcall(on_stop, self, entity)
      if not ok then cp_error(err) end
      if prev_stop then return prev_stop(self, ai, entity, args, ...) end
   end
   -- an attack begun soon after an early stop: stock AttackRanged:run (ACE keeps it), wrapped pass-through; the tail call
   -- leaves its yields (ai:execute) as they are
   local AR = load_action({ 'stonehearth/ai/actions/combat/attack_ranged_action.lua' })
   if type(AR) == 'table' and type(AR.run) == 'function' then
      local ar_run = AR.run
      local function on_attack(entity)
         local id = entity and entity:is_valid() and entity:get_id()
         local at = id and K.early_at[id]
         if at then
            K.early_at[id] = nil
            if radiant.gamestate.now() - at <= CP_ATTACK_AFTER_MS then
               both('attack_after')
            end
         end
      end
      AR.run = function(self, ai, entity, args, ...)
         local ok, err = pcall(on_attack, entity)
         if not ok then cp_error(err) end
         return ar_run(self, ai, entity, args, ...)
      end
      K.attack_hooked = true
   end
   cp_start_reports()
   log('combat_probe_kite: on (diagnostic: why ACE\'s combat idle kite chose no destination, kite runs arrived / stopped early and why; a report every 5 min)')
end
LATE_FIXES.combat_probe_kite = fix_combat_probe_kite

local function fix_combat_probe_party_skip()
   local off = cp_off()
   if off then
      return off
   end
   local okr, CSCS = pcall(radiant.mods.require, 'stonehearth.services.server.combat_server_commands.combat_server_commands_service')
   if not okr or type(CSCS) ~= 'table' then
      return 'CombatServerCommandsService not found'
   end
   local stock_issue = rawget(CSCS, '_ace_old__issue_individual_party_command')
   if not same_span(CSCS._issue_individual_party_command, ACE_ORDERS_FILE, 28, 39, 29, 40)
         or not same_span(stock_issue, STOCK_ORDERS_FILE, 718, 735) then
      return '_issue_individual_party_command is not ACE 0.9.6.21b-0.9.6.22c\'s around the stock one (' .. ACE_ORDERS_FILE
            .. ':28-39 / 29-40, ' .. STOCK_ORDERS_FILE .. ':718-735)'
   end
   local P = { win = { issued = 0, skipped = 0 }, tot = { issued = 0, skipped = 0 } }
   CP.party = P
   local ace_issue = CSCS._issue_individual_party_command
   local passed = false
   CSCS._ace_old__issue_individual_party_command = function(...)
      passed = true
      return stock_issue(...)
   end
   local function after_issue(member, given)
      if given then
         P.win.issued, P.tot.issued = P.win.issued + 1, P.tot.issued + 1
         return
      end
      P.win.skipped, P.tot.skipped = P.win.skipped + 1, P.tot.skipped + 1
      if P.tot.skipped <= CP_SKIP_LOGS then
         log(string.format('combat_probe: a party order was not given to %s: its job work order is off and ACE\'s gameplay setting '
               .. '"issue party commands when job disabled" is off (%d times)', tostring(member), P.tot.skipped))
      end
   end
   local function issue_done(member, ...)
      local given = passed
      passed = false
      local ok, err = pcall(after_issue, member, given)
      if not ok then cp_error(err) end
      return ...
   end
   CSCS._issue_individual_party_command = function(self, member, ...)
      passed = false
      return issue_done(member, ace_issue(self, member, ...))
   end
   cp_start_reports()
   log('combat_probe_party_skip: on (diagnostic: party orders ACE does not give to members with job work off; a report every 5 min)')
end
LATE_FIXES.combat_probe_party_skip = fix_combat_probe_party_skip
end

-- PATCH 112 (GAMEPLAY; follows the base-game switch mods.stonehearth_expanded_bugfix.task_start_backpack, on by default; own
-- off: mods.stonehearth.stonehearth_expanded_task_start_backpack_ace = 0; 1.1 item 19 option 3) ---------------------------
-- The ACE twin of stonehearth_expanded_bugfix task_start_backpack: ACE's own task starts, and the stock ones ACE
-- overrides, that first put the carried item on the ground get the same marked drop step (that fix's TSB.mark; its
-- DropCarryingNow wrappers put the item into the backpack; a full one: into storage first where the task can wait, else
-- over its capacity by one; user 2026-12-03: no item on the ground on the way to a task). Each pinned by its class's
-- start_thinking span (where it has one) and its whole step list; the same text in 0.9.6.22b and 0.9.6.22c.
-- Covered: eating (food from storage / a container), drinking (from storage / a container), admiring a fire, job change,
-- party patrol / chase, collecting an ingredient, repair, passing out, a military bed, the siege run, a transform with an
-- ingredient (the party's march, the siege run and passing out cannot wait: TSB.STAY). Stock as before: the pets' bed
-- (pets only), ACE's drop-and-pickup swaps (the swap is the point), and the drink put down to drink from (drinking
-- adjacent: the container is the point).
do   -- PATCH 112: its locals stay in this block (the main chunk may hold at most 200 locals)
-- { the script as the AI loads it (a stock path: ACE's override), the ACE file, the pinned function (nil: none), first,
--   last, the steps (TSB.mark's form: "stonehearth:" left out, "ace:" = "stonehearth_ace:", DROP = the step to mark),
--   stay (no walk to storage first) }
local TSB_ACE = {
   { 'stonehearth/ai/actions/admire_fire_action.lua', 'admire_fire_action.lua', 'start_thinking', 9, 39,
     'DROP goto_entity_type reserve_entity admire_fire_adjacent' },
   { 'stonehearth/ai/actions/change_job_using_talisman_action.lua', 'change_job_using_talisman_action.lua', 'start_thinking', 57, 87,
     'DROP pickup_item_type run_effect' },
   { 'stonehearth/ai/actions/chase_patrol_party_action.lua', 'chase_patrol_party_action.lua', 'start_thinking', 9, 24,
     'abort_on_event_triggered abort_on_event_triggered abort_on_event_triggered abort_on_event_triggered DROP chase_entity', true },
   { 'stonehearth/ai/actions/collect_ingredient.lua', 'collect_ingredient.lua', 'start_thinking', 21, 34,
     'DROP pickup_ingredient call_method call_method' },
   { 'stonehearth/ai/actions/get_food_container_from_storage.lua', 'get_food_container_from_storage.lua', 'start_thinking', 27, 34,
     'DROP find_reachable_storage_containing_best_entity_type find_entity_type_in_storage goto_entity_in_storage ace:get_food_from_container' },
   { 'stonehearth/ai/actions/get_food_from_container.lua', 'get_food_from_container.lua', 'start_thinking', 28, 34,
     'DROP find_best_reachable_entity_by_type find_path_to_reachable_entity follow_path ace:get_food_from_container' },
   { 'stonehearth/ai/actions/patrol_as_party_action.lua', 'patrol_as_party_action.lua', 'start_thinking', 9, 24,
     'abort_on_event_triggered abort_on_event_triggered abort_on_event_triggered abort_on_event_triggered DROP set_posture walk_in_formation log_patrol_time', true },
   { 'stonehearth/ai/actions/repair_entity_action.lua', 'repair_entity_action.lua', 'start_thinking', 91, 115,
     'abort_on_event_triggered abort_on_event_triggered DROP find_best_reachable_entity_by_type find_path_to_reachable_entity abort_on_reconsider_rejected reserve_entity follow_path repair_entity_adjacent' },
   { 'stonehearth_ace/ai/actions/drinking/get_drink_container_from_storage.lua', 'drinking/get_drink_container_from_storage.lua', 'start_thinking', 30, 37,
     'DROP find_reachable_storage_containing_best_entity_type find_entity_type_in_storage goto_entity_in_storage ace:get_drink_from_container' },
   { 'stonehearth_ace/ai/actions/drinking/get_drink_from_container.lua', 'drinking/get_drink_from_container.lua', 'start_thinking', 36, 42,
     'DROP find_best_reachable_entity_by_type find_path_to_reachable_entity follow_path ace:get_drink_from_container' },
   { 'stonehearth_ace/ai/actions/sleeping/pass_out_action.lua', 'sleeping/pass_out_action.lua', nil, 0, 0,
     'DROP run_effect set_posture sleep_on_ground_adjacent', true },
   { 'stonehearth_ace/ai/actions/sleeping/sleep_in_military_bed_action.lua', 'sleeping/sleep_in_military_bed_action.lua', 'start_thinking', 12, 19,
     'DROP goto_entity_type reserve_entity set_posture sleep_in_bed_adjacent' },
   { 'stonehearth_ace/ai/actions/siege/basic_run_to_siege_object.lua', 'siege/basic_run_to_siege_object.lua', 'start_thinking', 8, 31,
     'DROP find_path_to_entity_type follow_path combat:attack_siege_object', true },
   { 'stonehearth_ace/ai/actions/transform/transform_entity_with_ingredient_action.lua', 'transform/transform_entity_with_ingredient_action.lua', 'start_thinking', 12, 17,
     'abort_on_event_triggered abort_on_event_triggered DROP pickup_ingredient goto_entity reserve_entity ace:transform_adjacent' },
}

local function fix_task_start_backpack_ace()
   if not opted_in('stonehearth_expanded_task_start_backpack_ace', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_task_start_backpack_ace = 0; default 1)'
   end
   -- AOC kept (docs\aoc_best_of.md, 2026-12-05 look): no AOC twin, but it follows bugfix's task_start_backpack, whose marks
   -- would make AOC's V-146 / V-919 (sleep_on_ground) skip and do nothing over AOC's private step lists.
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   local bugfix = rawget(_G, 'stonehearth_expanded_bugfix')
   local tsb = type(bugfix) == 'table' and rawget(bugfix, '_task_start_backpack') or nil
   if type(tsb) ~= 'table' or type(tsb.mark) ~= 'function' or type(tsb.on) ~= 'function' then
      return 'stonehearth_expanded_bugfix task_start_backpack is not loaded (this is its ACE twin)'
   end
   if not tsb.on() then
      return 'off (it follows mods.stonehearth_expanded_bugfix.task_start_backpack, which is off)'
   end
   local marked, skipped = 0, {}
   for _, s in ipairs(TSB_ACE) do
      local okm, why = tsb.mark(s[1], 'stonehearth_ace/ai/actions/' .. s[2], s[3], s[4], s[5], s[6], s[7])
      if okm or why == 'marked' then
         marked = marked + 1
      else
         skipped[#skipped + 1] = s[2] .. ': ' .. tostring(why)
      end
   end
   if marked == 0 then
      return 'no ACE task start matched ACE 0.9.6.22b / 0.9.6.22c\'s (' .. table.concat(skipped, '; ') .. ')'
   end
   log(string.format('task_start_backpack_ace: on (%d ACE task starts put a carried item into the backpack; a full one: into storage first, or over its capacity by one%s)',
         marked, #skipped > 0 and ('; stock drop kept for ' .. table.concat(skipped, '; ')) or ''))
end
LATE_FIXES.task_start_backpack_ace = fix_task_start_backpack_ace
end

-- PATCH 113 (GAMEPLAY; follows the base-game switch mods.stonehearth_expanded_bugfix.backpack_to_storage, on by default; own
-- off: mods.stonehearth.stonehearth_expanded_backpack_to_storage_ace = 0; 1.1 item 19 option 4) ---------------------------
-- The ACE twin of stonehearth_expanded_bugfix backpack_to_storage (its BTS table: the unload into storage, the marking,
-- the errand gate, the counts). ACE replaces the callers that fix marks, and adds one: the restock errand
-- (ai/actions/execute_restock_errand_action.lua over the stock path; start_thinking 47-77, stop 178-189, the same seven
-- steps, step 3 = the dump at 198), the idle drop's run (monkey_patches/ace_drop_carrying_when_idle_action.lua 4-9, or
-- PATCH 110's wrapper of it), the crafter's workshop start (ai/actions/work_at_workshop_action.lua, start_thinking 30-58,
-- the dump at 66), the patrol start (ai/actions/patrol_action.lua, start_thinking 9-25, stop 94-107, the dump at 128) and
-- the training start (ai/actions/training/train_action.lua, start_thinking 19-40, the dump at 57); the same text in
-- 0.9.6.22b and 0.9.6.22c. All get the bugfix's marks (user 2026-12-03: no item on the ground on the way to a task). ACE's
-- universal storage stands at the world's origin and is used at its access nodes, so its distance is the one to its
-- nearest access node in the world. ACE's restock director already leaves out storages marked "ignore restock" and its
-- input bins (the RESTOCK director's own list is used), and its no_restock material (well water) is never carried.
do   -- PATCH 113: its locals stay in this block (the main chunk may hold at most 200 locals)
local BTS_ACE = { ERRAND = 'stonehearth_ace/ai/actions/execute_restock_errand_action.lua',
                  IDLE = 'stonehearth_ace/monkey_patches/ace_drop_carrying_when_idle_action.lua' }
-- { the script as the AI loads it, the ACE file, the site, the pinned functions, the steps (BTS.mark_site's form), the name }
BTS_ACE.SITES = {
   { 'stonehearth/ai/actions/work_at_workshop_action.lua', 'stonehearth_ace/ai/actions/work_at_workshop_action.lua', 'workshop',
     { { 'start_thinking', 30, 58 } }, 'DUMP goto_entity drop_crafting_ingredients run_crafting_effect produce_crafted_items',
     'ACE\'s workshop start' },
   { 'stonehearth/ai/actions/patrol_action.lua', 'stonehearth_ace/ai/actions/patrol_action.lua', 'patrol',
     { { 'start_thinking', 9, 25 }, { 'stop', 94, 107 } },
     'abort_on_event_triggered abort_on_event_triggered abort_on_event_triggered DUMP set_posture add_buff get_patrol_route follow_path log_patrol_time patrol:idle',
     'ACE\'s patrol start' },
   { 'stonehearth_ace/ai/actions/training/train_action.lua', 'stonehearth_ace/ai/actions/training/train_action.lua', 'training',
     { { 'start_thinking', 19, 40 } }, 'abort_on_event_triggered abort_on_event_triggered DUMP set_posture ace:find_training_dummy ace:train_with_entity',
     'ACE\'s training start' },
}

-- the nearest in-world access node of a universal storage; nil for any other storage
function BTS_ACE.place(storage, from)
   local sa = rawget(_G, 'stonehearth_ace')
   local us = type(sa) == 'table' and sa.universal_storage or nil
   if not us or not from then return nil end
   local okn, nodes = pcall(us.get_access_nodes_from_storage, us, storage)
   if not okn or type(nodes) ~= 'table' then return nil end
   local best, best_d
   for _, node in pairs(nodes) do
      local e = node.in_world and node.entity
      local at = e and e:is_valid() and radiant.entities.get_world_grid_location(e)
      if at then
         local dx, dy, dz = at.x - from.x, at.y - from.y, at.z - from.z
         local d = dx * dx + dy * dy + dz * dz
         if not best or d < best_d then best, best_d = at, d end
      end
   end
   return best
end

local function fix_backpack_to_storage_ace()
   if not opted_in('stonehearth_expanded_backpack_to_storage_ace', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_backpack_to_storage_ace = 0; default 1)'
   end
   -- AOC kept (docs\aoc_best_of.md, 2026-12-05 look): no AOC twin, but bugfix's backpack_to_storage on DropBackpackContents
   -- OnGround.run / DropCarryingWhenIdle would make AOC's V-839 skip and with it V-1108 (a builder keeps a fixture it still
   -- places); going over V-839 would skip V-1108's hold. Not exact.
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   local bugfix = rawget(_G, 'stonehearth_expanded_bugfix')
   local bts = type(bugfix) == 'table' and rawget(bugfix, '_backpack_to_storage') or nil
   if type(bts) ~= 'table' or type(bts.install) ~= 'function' or type(bts.on) ~= 'function' or type(bts.mark_errand) ~= 'function'
         or type(bts.mark_site) ~= 'function' then
      return 'stonehearth_expanded_bugfix backpack_to_storage is not loaded (this is its ACE twin)'
   end
   if not bts.on() then
      return 'off (it follows mods.stonehearth_expanded_bugfix.backpack_to_storage, which is off)'
   end
   local fresh = not bts.installed
   local ok, why = bts.install()
   if not ok then
      return why
   end
   local sites, kept = {}, {}
   local function note(name, okm, whym)
      if okm or whym == 'marked' then
         sites[#sites + 1] = name
      else
         kept[#kept + 1] = name .. ': ' .. tostring(whym)
      end
   end
   note('ACE\'s restock errand start', bts.mark_errand('stonehearth/ai/actions/execute_restock_errand_action.lua', BTS_ACE.ERRAND, 47, 77, 178, 189))
   for _, s in ipairs(BTS_ACE.SITES) do
      note(s[6], bts.mark_site(s[1], s[2], s[3], s[4], s[5]))
   end
   local okd, DCI = pcall(radiant.mods.require, 'stonehearth.ai.actions.drop_carrying_when_idle_action')
   local grace_run = rawget(stonehearth_expanded_ace, '_idle_grace_ace_run')
   if okd and type(DCI) == 'table' and bts.idle_runs[DCI.run] then
      sites[#sites + 1] = 'ACE\'s idle drop'
   elseif okd and type(DCI) == 'table' and (same_span(DCI.run, BTS_ACE.IDLE, 4, 9) or (grace_run ~= nil and DCI.run == grace_run)) then
      bts.wrap_idle(DCI)
      sites[#sites + 1] = 'ACE\'s idle drop'
   else
      kept[#kept + 1] = 'ACE\'s idle drop: DropCarryingWhenIdle:run is neither ACE 0.9.6.22b / 0.9.6.22c\'s (' .. BTS_ACE.IDLE .. ':4-9) nor PATCH 110\'s wrapper of it'
   end
   if #sites == 0 then
      if fresh then bts.uninstall() end
      return 'no ACE caller matched (' .. table.concat(kept, '; ') .. ')'
   end
   bts.hooks.place = BTS_ACE.place
   log(string.format('backpack_to_storage_ace: on (%s: the hands and backpack go into storage first, what no storage takes stays in the backpack%s)',
         table.concat(sites, ', '), #kept > 0 and ('; ACE\'s drop kept for ' .. table.concat(kept, '; ')) or ''))
end
LATE_FIXES.backpack_to_storage_ace = fix_backpack_to_storage_ace
end

-- PATCH 76 (exact; on by default, off: mods.stonehearth.stonehearth_expanded_pi_filter_native = 0; filter_cache_cb probe 2026-11-22) -----
-- ACE's "periodic interaction (current user)" action (periodic_interaction_current_action.lua:32-60, the same file in ACE
-- 0.9.6.21b, 0.9.6.22b and 0.9.6.22c) takes its filter from filter_from_key once per hearthling (line 38, keyed by the
-- hearthling's id), so every hearthling gets its own spatial cache, and each cache runs that filter on every entity when it
-- is made and again on every reconsider (fprobe_405_4x, 405 town: 368 caches, 7.55 M calls, 51 % of all Lua filter time,
-- most of the burst after a load; docs\filter_cache_cb.md).
-- The filter (_interact_filter_fn, lines 8-16) returns false for any entity without the stonehearth_ace:periodic_interaction
-- component. With the switch on, while ACE's start_thinking runs, the function filter_from_key returns for that namespace
-- is listed in stonehearth_expanded_ace._req_component (function -> 'stonehearth_ace:periodic_interaction'; [0] is the
-- marker the hook checks), once it is shown to be ACE's closure of lines 38-40. The hook (hook\features.ini
-- filter_req_comp=1, hook\src\filter_req.h) then answers a listed filter's calls itself with false for a live entity that
-- has no component of that name, using the same lookups as Entity:get_component; every other entity still runs ACE's
-- filter. Same calls, same answers. Nothing else changes: filter_from_key's result is passed through, start_thinking is
-- ACE's, and without the hook (or with filter_req_comp=0) the list is not read.
do   -- PATCH 76: its locals stay in this block (the main chunk may hold at most 200 locals)
local PI_CUR_FILE = 'stonehearth_ace/ai/actions/periodic_interaction/periodic_interaction_current_action.lua'
local PI_CUR_NAMESPACE = 'stonehearth_ace:periodic_interaction (current user)'
local PI_COMPONENT = 'stonehearth_ace:periodic_interaction'
local REQ_MARKER = 'stonehearth_expanded_req_component'       -- the hook's check (filter_req.h kFrqMarker)

local function fix_pi_filter_native()
   if not opted_in('stonehearth_expanded_pi_filter_native', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_pi_filter_native = 0; default 1)'
   end
   -- AOC kept (docs\aoc_best_of.md, 2026-12-05 look): V-113 covers more than ours (the generic periodic interaction action
   -- and parking users without a target, one transaction): ours first would make all of it skip; AOC first, ours could only
   -- go over it (both run). Not a twin to switch off exactly.
   if rawget(_G, 'aoc') ~= nil then          -- AOC's V-113 replaces this start_thinking (memory: its index); ours would make it skip
      return aoc_watch.add('pi_filter_native', 'V-113', 'PeriodicInteraction (current user):start_thinking', 'v113_shadow.lua',
            function() return load_action({ PI_CUR_FILE }).start_thinking end)
   end
   local PI = load_action({ PI_CUR_FILE })
   if type(PI) ~= 'table' or not same_span(PI.start_thinking, PI_CUR_FILE, 32, 60) then
      return 'PeriodicInteraction (current user) is not the ACE 0.9.6.21b / 0.9.6.22 one (' .. PI_CUR_FILE .. ':32-60)'
   end
   local svc = stonehearth.ai
   if type(svc) ~= 'table' or type(svc.filter_from_key) ~= 'function' then
      return 'stonehearth.ai.filter_from_key not found'
   end
   local list = rawget(stonehearth_expanded_ace, '_req_component')
   if type(list) ~= 'table' then
      list = { [0] = REQ_MARKER }
      stonehearth_expanded_ace._req_component = list
   end
   local n = { listed = 0, other = 0 }
   stonehearth_expanded_ace._pi_filter_native = n                       -- (offline test)
   local function note(fn)                                              -- list ACE's closure; anything else is marked false
      if rawget(list, fn) ~= nil then
         return
      end
      if same_span(fn, PI_CUR_FILE, 38, 40) then
         list[fn] = PI_COMPONENT
         n.listed = n.listed + 1
         if n.listed == 1 then
            log('pi_filter_native: patched code is running (first periodic-interaction filter listed for the hook)')
         end
      else
         list[fn] = false
         n.other = n.other + 1
         if n.other == 1 then
            log('pi_filter_native: filter_from_key returned a function that is not ACE\'s closure (lines 38-40); not listed')
         end
      end
   end
   local ace_start = PI.start_thinking
   PI.start_thinking = function(self, ai, entity, args)
      local filter_from_key = svc.filter_from_key
      local before = rawget(svc, 'filter_from_key')
      svc.filter_from_key = function(s, namespace, key, fn)
         local r = filter_from_key(s, namespace, key, fn)
         if namespace == PI_CUR_NAMESPACE and type(r) == 'function' then
            note(r)
         end
         return r
      end
      local ok, err = pcall(ace_start, self, ai, entity, args)
      svc.filter_from_key = before                                 -- the service's own method again
      if not ok then
         error(err, 0)
      end
   end
   log('pi_filter_native: on (ACE\'s per-hearthling periodic-interaction filters are listed for the hook, which answers them for entities without that component)')
end
LATE_FIXES.pi_filter_native = fix_pi_filter_native
end

-- PATCH 114 (GAMEPLAY, an ACE bug; on by default; off: mods.stonehearth.stonehearth_expanded_kite_path_grid_ace = 0; 1.1
-- item 29, GitHub #7 "ranged units may not kite back to make distance") ----------------------------------------------
-- ACE's CombatIdleKite:_choose_destination (ai/actions/combat/combat_idle_kite_action.lua 47-91, the same text in
-- 0.9.6.21b to 0.9.6.22c) has a rule the stock kite does not have: no kite when a direct path finder made for the target
-- finds no complete path from the target's location to the unit's, or one longer than the weapon range (a wall, fence
-- or moat in between). Its start_thinking (16-45) hands it the WORLD locations (radiant.entities.get_world_location,
-- "not grid locations, for a better angle"), and the finder gets those. A unit in a fight nearly never stands on a whole
-- block (19.29, 40, 672.69); the finder's path ends on the nearest whole block, which with incomplete paths not allowed
-- is no path, so on open ground the rule refuses nearly every kite. Measured 2026-12-04 on an open flat field (3 archers
-- vs 3 goblin thugs): runs\_kite\20261204_103622, 1264 of 1274 checks refused, every one with the unit off the grid,
-- while the same check between whole-block locations passed 1002; probe run 20261204_102652, 444 of 546 kite thinks
-- refused this way and 20 destinations chosen in 141 game s.
-- The fix: ACE's function gets the blocks the unit and the target stand on (radiant.entities.get_world_grid_location:
-- the nearest block, where the finder's own paths end; Point3:to_int cuts the fraction off and can name a neighbouring
-- block that is blocked - in run 20261204_105802 the nearest blocks passed 893 checks, to_int's 764), so the finder runs
-- between blocks; the direction away from the target and the range check use them too (at most half a block off). A
-- unit and target on the same block keep their world locations (ACE as before; the direction would be zero). ACE's
-- rule itself stays: a real wall, fence or moat, or a path longer than the weapon range, still stops the kite. Wraps
-- ACE's function or PATCH 111's counting wrapper of it (the probe then counts what ACE decides with the block locations).
-- In game 2026-12-04 (run 20261204_105802, the to_int version, 143 game s): moving away 9 % of the time in kite range
-- (1-2 % without), 242 blocks away, mean distance 24 (~10), melee contact 9 s (27-29 s), 107 shots (127-132); ACE chose
-- 133 destinations of 520 thinks (20 of 546 without).
do   -- PATCH 114: its locals stay in this block (the main chunk may hold at most 200 locals)
local KITE_GRID_FILE = 'stonehearth_ace/ai/actions/combat/combat_idle_kite_action.lua'
local KG = { checks = 0, off_grid = 0, same_block = 0 }
stonehearth_expanded_ace._kite_path_grid = KG                    -- (offline test)

local function fix_kite_path_grid_ace()
   if not opted_in('stonehearth_expanded_kite_path_grid_ace', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_kite_path_grid_ace = 0; default 1)'
   end
   local KITE = load_action({ 'stonehearth:actions:combat:idle:kite', 'stonehearth/ai/actions/combat/combat_idle_kite_action.lua' })
   local cp = rawget(stonehearth_expanded_ace, '_combat_probe')
   local think = type(KITE) == 'table' and KITE.start_thinking or nil
   local choose = type(KITE) == 'table' and KITE._choose_destination or nil
   local think_ok = same_span(think, KITE_GRID_FILE, 16, 45) or (type(cp) == 'table' and think ~= nil and think == cp.kite_think)
   local choose_ok = same_span(choose, KITE_GRID_FILE, 47, 91) or (type(cp) == 'table' and choose ~= nil and choose == cp.kite_choose)
   if not (think_ok and choose_ok) then
      return 'CombatIdleKite is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. KITE_GRID_FILE .. ':16-45, 47-91) or PATCH 111\'s wrappers of it'
   end
   local report = every_minute('kite_path_grid_ace', function()
      return string.format('%d kite checks so far between whole blocks (%d with the unit or target off the grid, %d on the same block: as before)',
            KG.checks, KG.off_grid, KG.same_block)
   end)
   local grid_of = radiant.entities.get_world_grid_location
   KITE._choose_destination = function(self, entity, target, entity_location, target_location, weapon_range, ...)
      local el, tl = entity_location, target_location
      local ei = el ~= nil and grid_of(entity) or nil
      local ti = tl ~= nil and grid_of(target) or nil
      if ei ~= nil and ti ~= nil then
         if ei == ti then
            KG.same_block = KG.same_block + 1
         else
            KG.checks = KG.checks + 1
            if el.x ~= ei.x or el.z ~= ei.z or tl.x ~= ti.x or tl.z ~= ti.z then
               KG.off_grid = KG.off_grid + 1
            end
            el, tl = ei, ti
         end
         report()
      end
      return choose(self, entity, target, el, tl, weapon_range, ...)
   end
   KG.fn = KITE._choose_destination
   log('kite_path_grid_ace: on (ACE\'s combat idle kite checks the direct path between whole-block locations, so ranged units step back on open ground; a wall, fence or moat between still stops it)')
end
LATE_FIXES.kite_path_grid_ace = fix_kite_path_grid_ace
end

-- PATCH 115 (GAMEPLAY timing, a performance change; on by default; off: mods.stonehearth.stonehearth_expanded_restock_rescan_ace
-- = 0; RS1, user 2026-12-04 "Rs1 looks good though") ------------------------------------------------------------------------
-- ACE's ExecuteRestockErrand (ai/actions/execute_restock_errand_action.lua over the stock path; start_thinking 47-77,
-- _try_take_errand 79-142, stop_thinking 156-176; the same text in 0.9.6.21b to 0.9.6.22c): a hauler that found no errand
-- listens to its director's 'stonehearth:restock:errand_available' and on EVERY event re-scans every errand
-- (take_errand_to_consider without an errand id; ACE's own comment: "Ideally we would only try the new errand", but old
-- errands may have become valid). An errand taken in thought and given up fires that event; restock sits just above free
-- time, so a work task wins within 0.5 s and the give-up makes every waiting hauler re-scan the town: ~2.4 events/s x ~390
-- haulers, 11-20 % of server Lua on the 405 town and most of its Lua spikes of 100 ms or more (probe runs 20261122_200634,
-- 20261123_001043; the coordinator's filter_cache_cb_plan.md section 14, option b).
-- The change: on an event, a hauler whose last full scan is less than 5 game s old checks only the errand the event names
-- (ACE's own take_errand_to_consider(entity, errand_id) path: lease, validity, reach, score). If that finds nothing, one
-- catch-up full scan runs when those 5 s are up (game time; dropped when the hauler takes an errand or stops thinking).
-- start_thinking and later events do a full scan as before. So a new or given-up errand is still seen at once; an OLD
-- errand that became takeable for this hauler without an event (its consider lease ran out, a path opened) is seen up to
-- 5 game s later, never later; within those 5 s a hauler takes the named errand, not the best-scored of all. A decision
-- change: it needs the user's play test. mods.stonehearth.stonehearth_expanded_restock_rescan_ms sets the window (0 = ACE's
-- full scan on every event). Wraps start_thinking (ACE's, or PATCH 113's gate wrapper of it, which the bugfix records as
-- _backpack_to_storage.errand_think) and stop_thinking; after ACE's start_thinking made its listener, it is swapped for
-- this patch's (ACE's code destroys whatever self._errand_created_listener holds).
do   -- PATCH 115: its locals stay in this block (the main chunk may hold at most 200 locals)
local RESCAN_FILE = 'stonehearth_ace/ai/actions/execute_restock_errand_action.lua'
local RS = { FULL_MS = 5000, waits = 0, events = 0, full = 0, full_got = 0, single = 0, single_got = 0, catchup = 0, catchup_got = 0 }
stonehearth_expanded_ace._restock_rescan = RS                    -- (offline test)

-- With AOC (docs\aoc_best_of.md): AOC has no fix of this re-scan, so ours runs with AOC too (the old broad "AOC is
-- installed" stand-down is gone). AOC wraps two of the slots this patch reads, for other bugs, with pass-throughs that
-- hand on every argument: its V-852 (restock fail-fast; v852_restockfailfast.lua) on stop_thinking and _try_take_errand;
-- its V-275 (consider timeout; v275_errand.lua) replaces _try_take_errand with a version that takes the same optional
-- errand id, and its V-564 (v564_nearcap.lua) wraps that. When AOC loaded first, ours goes over V-852's stop_thinking
-- and calls whichever _try_take_errand is there; ACE's start_thinking at 47-77 (no AOC patch replaces it) shows the
-- file. When ours loaded first, AOC's wrappers go over ours. Both orders: ours and AOC's fixes of the other bugs run.
local AOC_ERRAND_WRAPPERS = { 'v852_restockfailfast.lua', 'v275_errand.lua', 'v564_nearcap.lua' }
local function aoc_errand_wrapper(fn, files)
   for _, f in ipairs(files) do
      if aoc_holds(fn, f) then
         return f
      end
   end
   return nil
end

local function fix_restock_rescan_ace()
   if not opted_in('stonehearth_expanded_restock_rescan_ace', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_restock_rescan_ace = 0; default 1)'
   end
   local ERR = load_action({ 'stonehearth/ai/actions/execute_restock_errand_action.lua' })
   if type(ERR) ~= 'table' then
      return 'the restock errand action could not be loaded'
   end
   local bugfix = rawget(_G, 'stonehearth_expanded_bugfix')
   local bts = type(bugfix) == 'table' and rawget(bugfix, '_backpack_to_storage') or nil
   local bts_think = type(bts) == 'table' and rawget(bts, 'errand_think') or nil
   local think, stop_thinking = ERR.start_thinking, ERR.stop_thinking
   local think_ok = same_span(think, RESCAN_FILE, 47, 77) or (bts_think ~= nil and think == bts_think)
   local aoc_take = aoc_errand_wrapper(ERR._try_take_errand, AOC_ERRAND_WRAPPERS)
   local aoc_stop = aoc_errand_wrapper(stop_thinking, { 'v852_restockfailfast.lua', 'v275_errand.lua' })
   local take_ok = aoc_take ~= nil or same_span(ERR._try_take_errand, RESCAN_FILE, 79, 142)
   local stop_ok = aoc_stop ~= nil or same_span(stop_thinking, RESCAN_FILE, 156, 176)
   if not (think_ok and take_ok and stop_ok) then
      return 'ExecuteRestockErrand is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. RESCAN_FILE .. ':47-77, 79-142, 156-176) or PATCH 113\'s gate wrapper of its start_thinking'
            .. ' (AOC\'s V-852 / V-275 / V-564 pass-throughs accepted)'
   end
   local over_aoc = {}
   if aoc_stop then over_aoc[#over_aoc + 1] = 'stop_thinking: ' .. aoc_stop end
   if aoc_take then over_aoc[#over_aoc + 1] = '_try_take_errand: ' .. aoc_take end
   local window = tonumber(switch('stonehearth_expanded_restock_rescan_ms', RS.FULL_MS))
   RS.FULL_MS = (window ~= nil and window >= 0) and window or RS.FULL_MS
   local now = radiant.gamestate.now
   local report = every_minute('restock_rescan_ace', function()
      return string.format('%d haulers waited; %d errand events to them: %d full re-scans (%d got an errand), %d checks of the named errand only (%d got it), %d catch-up full scans (%d got an errand)',
            RS.waits, RS.events, RS.full, RS.full_got, RS.single, RS.single_got, RS.catchup, RS.catchup_got)
   end)
   local function drop_timer(self)
      local t = rawget(self, '_stonehearth_expanded_rescan_timer')
      if t ~= nil then
         self._stonehearth_expanded_rescan_timer = nil
         t:destroy()
      end
   end

   ERR.start_thinking = function(self, ai, entity, args)
      drop_timer(self)
      local before = self._errand_created_listener
      local result = think(self, ai, entity, args)
      local ace_listener = self._errand_created_listener
      if ace_listener == nil or ace_listener == before then
         return result                                          -- took an errand, or did not look (ACE's early returns)
      end
      -- ACE found no errand (a full scan just now) and listens: listen to the same director instead
      local work_player_id = radiant.entities.get_work_player_id(entity)
      local inventory = stonehearth.inventory:get_inventory(work_player_id)
      local director = inventory and inventory:get_restock_director(args.type_id)
      if not director then
         return result                                          -- (ACE's listener stays)
      end
      ace_listener:destroy()
      self._stonehearth_expanded_rescan_full = now()
      RS.waits = RS.waits + 1
      local listener
      listener = radiant.events.listen(director, 'stonehearth:restock:errand_available', function(errand_id)
         if self._errand_created_listener ~= listener then
            return                                              -- (as ACE: only while still listening)
         end
         RS.events = RS.events + 1
         local t = now()
         local last = self._stonehearth_expanded_rescan_full or t
         if t - last >= RS.FULL_MS or errand_id == nil then
            drop_timer(self)
            self._stonehearth_expanded_rescan_full = t
            RS.full = RS.full + 1
            local got = self:_try_take_errand(ai, entity, director, work_player_id)
            if got then RS.full_got = RS.full_got + 1 end
            report()
            if got then return radiant.events.UNLISTEN end
            return
         end
         RS.single = RS.single + 1
         if self:_try_take_errand(ai, entity, director, work_player_id, errand_id) then
            RS.single_got = RS.single_got + 1
            drop_timer(self)
            report()
            return radiant.events.UNLISTEN
         end
         if rawget(self, '_stonehearth_expanded_rescan_timer') == nil then
            self._stonehearth_expanded_rescan_timer = radiant.gamestate.set_timer('stonehearth_expanded_ace restock catch-up scan',
                  math.max(1, last + RS.FULL_MS - t), function()
               self._stonehearth_expanded_rescan_timer = nil
               if self._errand_created_listener ~= listener then
                  return
               end
               self._stonehearth_expanded_rescan_full = now()
               RS.catchup = RS.catchup + 1
               if self:_try_take_errand(ai, entity, director, work_player_id) then
                  RS.catchup_got = RS.catchup_got + 1
               end
               report()
            end)
         end
         report()
      end)
      self._errand_created_listener = listener
      return result
   end
   ERR.stop_thinking = function(self, ai, entity, args)
      drop_timer(self)
      return stop_thinking(self, ai, entity, args)
   end
   RS.think, RS.stop_thinking = ERR.start_thinking, ERR.stop_thinking
   log(string.format('restock_rescan_ace: on (a hauler waiting for a restock errand checks only the errand an event names; a full re-scan at most every %d game ms, with a catch-up scan at the end of that window%s)', RS.FULL_MS,
         #over_aoc > 0 and ('; over AOC\'s pass-throughs of other bugs (' .. table.concat(over_aoc, ', ') .. ')') or ''))
end
LATE_FIXES.restock_rescan_ace = fix_restock_rescan_ace
end

-- PATCH 116 (exact, a performance change; on by default; off: mods.stonehearth.stonehearth_expanded_field_sky_rays = 0,
-- 2 = verify; needs its in-game verify run; AOC's idea v1482 "field sunlight rays built once", clean-room: no AOC code
-- read) -------------------------------------------------------------------------------------------------------------------
-- docs\aoc_perf_items.md item 2. ACE's farm sunlight check (ace_farmer_field_component.lua _check_sky_visibility; every 3
-- game h per field and once per field at every load; 8.4 ms per fire on the 405 town) asks
-- TerrainService:get_sky_visibility (ace_terrain_service.lua:34-56) for every block of the field's centre line. That
-- builds 5 rays of 100 blocks (30 to 150 degrees) and gives each to ACE's raycast_lib.is_sight_blocked
-- (ace_raycast_lib.lua:4-27), which walks it with stock's shoot_ray_filtered (raycast_lib.lua:27-42): _physics:walk_line
-- and an engine -> Lua call per block, each asking _physics:is_blocked - about 100 Lua calls for an open ray.
-- With the switch on:
--  - is_sight_blocked asks the engine's _physics:shoot_ray first. shoot_ray (stonehearthd 0xE11550) and walk_line
--    (0xE116B0) run the same line walker (0xB2FA80) between the same two blocks (both convert their points with 0x35FCC0),
--    so they visit the same blocks in the same order, the start first and the end last; shoot_ray's per-block test
--    (0xDFE980) is the nav grid's blocked test (0x653DB0) on grid 0, which is what _physics:is_blocked(p, 0) asks (0xE10CC0).
--    With "keep the blocked block" true it returns the first blocked block, or the end block when none is; with false the
--    open block before the first blocked one, or nil. ACE's callback answers "go on" for an open block without any other
--    call, so up to the first blocked block q ACE's walk only reads. Then:
--    (a) q is not blocked (no block of the line is): ACE's walk visits every block; its last point is the end block, q.
--    (b) q is blocked and ACE's callback at q says stop (terrain there, or an entity the ignore function does not ignore;
--        the callback's own code runs on q): ACE's last point is the open block before q or nil, which is what shoot_ray
--        with false returns.
--    (c) q is blocked and the callback says go on (only ignored entities there, e.g. crops): ACE's walk is run as ACE runs
--        it (shoot_ray_filtered, its callback's code), except that at q the answer already known is used.
--    In each case the result is ACE's expression on ACE's last point (the same values: both are made from the same whole
--    block), and get_entities_at_point and the ignore function are called for the same blocks, in the same order, the
--    same number of times as in ACE's walk. Everything else the fast path calls only reads.
--  - get_sky_visibility builds its rays once: the ray for angle i is Point3(cos a, sin a, 0) * distance with a =
--    (i / n) * pi, as ACE computes it (its sine / cosine caches hold the same values); those points are kept per (n,
--    distance) and only read (location + ray). The weights and sums are ACE's, in ACE's order.
-- Error path: an error raised by the ignore function at q comes straight from Lua instead of through walk_line (the
-- farm's crop test cannot raise). Mode 2 (verify) runs ACE's functions too and returns ACE's answers, counting
-- mismatches. Stands down when the three functions are not ACE's / stock's (identical in ACE 0.9.6.21b to 0.9.6.22c) and
-- with AOC; per call, ACE's is_sight_blocked runs if shoot_ray_filtered was replaced since the load.
do   -- PATCH 116: its locals stay in this block (the main chunk may hold at most 200 locals)
local SKY_RAY_FILE = 'stonehearth_ace/monkey_patches/ace_raycast_lib.lua'
local SKY_TERRAIN_FILE = 'stonehearth_ace/monkey_patches/ace_terrain_service.lua'
local SKY_STOCK_RAY_FILE = 'stonehearth/ai/lib/raycast_lib.lua'
local SKY_DISTANCE = 100          -- ACE's SKYRAY_DISTANCE (ace_terrain_service.lua:8)
local SKY_SETS_MAX = 16           -- ray sets kept ((angles, distance) pairs); a further pair builds its rays per call
local SKY = { calls = 0, open = 0, stopped = 0, walked = 0, ace = 0, vis_calls = 0, sets = 0,
              verified = 0, mismatches = 0, vis_verified = 0, vis_mismatches = 0 }
stonehearth_expanded_ace._field_sky_rays = SKY                     -- (offline test)

local function fix_field_sky_rays()
   local mode = switch('stonehearth_expanded_field_sky_rays', 1, nil, upto(0, 2))
   if mode == 0 then
      return 'off (mods.stonehearth.stonehearth_expanded_field_sky_rays = 0; default 1, 2 = verify)'
   end
   local okl, RL = pcall(radiant.mods.require, 'stonehearth.ai.lib.raycast_lib')
   local okt, TS = pcall(radiant.mods.require, 'stonehearth.services.server.terrain.terrain_service')
   if not okl or type(RL) ~= 'table' or not okt or type(TS) ~= 'table' then
      return 'raycast_lib or the terrain service class not found'
   end
   local ace_blocked, filtered, ace_vis = RL.is_sight_blocked, RL.shoot_ray_filtered, TS.get_sky_visibility
   if aoc_holds(ace_blocked, 'v156_ray.lua') or aoc_holds(ace_vis, 'v1482_skyrays.lua') then
      return 'AOC\'s V-1482 / V-156 fix of this bug holds raycast_lib.is_sight_blocked or TerrainService:get_sky_visibility (aoc/patches/v156_ray.lua, v1482_skyrays.lua)'
   end
   if not same_span(ace_blocked, SKY_RAY_FILE, 4, 27) or not same_span(ace_vis, SKY_TERRAIN_FILE, 34, 56)
         or not same_span(filtered, SKY_STOCK_RAY_FILE, 27, 42) then
      return 'raycast_lib.is_sight_blocked / shoot_ray_filtered or TerrainService.get_sky_visibility are not ACE 0.9.6.21b-0.9.6.22c\'s / stock\'s ('
            .. SKY_RAY_FILE .. ':4-27, ' .. SKY_TERRAIN_FILE .. ':34-56, ' .. SKY_STOCK_RAY_FILE .. ':27-42)'
   end
   local verify = mode == 2
   local Point3 = _radiant.csg.Point3
   local ran = first_run('field_sky_rays')
   local report = every_minute('field_sky_rays', function()
      return string.format('%d visibility checks, %d sky rays: %d open (1 engine ray), %d stopped at their first blocked block (2 engine rays), %d walked on past an ignored block (ACE\'s walk), %d by ACE\'s function%s',
            SKY.vis_calls, SKY.calls, SKY.open, SKY.stopped, SKY.walked, SKY.ace,
            verify and string.format('; verify: %d rays compared, %d mismatches; %d checks compared, %d mismatches',
                  SKY.verified, SKY.mismatches, SKY.vis_verified, SKY.vis_mismatches) or '')
   end)

   -- ACE's callback (ace_raycast_lib.lua:10-23) for a block whose is_blocked answer is known to be true
   local function stops_at(location, ignore_entity_fn)
      local entities = radiant.terrain.get_entities_at_point(location)
      for id, entity in pairs(entities) do
         -- check for terrain
         if id == radiant._root_entity_id then
            return true
         end
         -- check for entities that aren't part of the ignore function
         if ignore_entity_fn and not ignore_entity_fn(entity) then
            return true
         end
      end
      return false
   end

   local function fast_blocked(source_point, destination_point, ignore_entity_fn)
      local physics = _physics
      local q = physics:shoot_ray(source_point, destination_point, true, 0)   -- the first blocked block, or the end block
      if q == nil then                                 -- (the engine always records the first block; ACE's code to be safe)
         SKY.ace = SKY.ace + 1
         return ace_blocked(source_point, destination_point, ignore_entity_fn)
      end
      if not physics:is_blocked(q, 0) then             -- (a) no block of the line is blocked: ACE's last point is q
         SKY.open = SKY.open + 1
         return q:to_closest_int() ~= destination_point:to_closest_int()
      end
      if stops_at(q, ignore_entity_fn) then            -- (b) ACE stops at q: its last point is the open block before q, or nil
         SKY.stopped = SKY.stopped + 1
         local result = physics:shoot_ray(source_point, destination_point, false, 0)
         return not result or result:to_closest_int() ~= destination_point:to_closest_int()
      end
      SKY.walked = SKY.walked + 1                      -- (c) ACE goes on past q: ACE's walk, q's answer reused
      local first = true
      local result = filtered(source_point, destination_point, function(location)
            if not _physics:is_blocked(location, 0) then
               return false
            end
            if first then                              -- q, the first blocked block (known: go on)
               first = false
               return false
            end
            return stops_at(location, ignore_entity_fn)
         end)
      return not result or result:to_closest_int() ~= destination_point:to_closest_int()
   end

   local function sight_blocked(source_point, destination_point, ignore_entity_fn)
      ran()
      SKY.calls = SKY.calls + 1
      if RL.shoot_ray_filtered ~= filtered then        -- the walker was replaced since the load: ACE's code
         SKY.ace = SKY.ace + 1
         return ace_blocked(source_point, destination_point, ignore_entity_fn)
      end
      if not verify then
         return fast_blocked(source_point, destination_point, ignore_entity_fn)
      end
      local want = ace_blocked(source_point, destination_point, ignore_entity_fn)
      local got = fast_blocked(source_point, destination_point, ignore_entity_fn)
      SKY.verified = SKY.verified + 1
      if want ~= got then
         SKY.mismatches = SKY.mismatches + 1
         if SKY.mismatches <= 5 then
            log(string.format('field_sky_rays: VERIFY mismatch %d: %s -> %s: ACE %s, patched %s', SKY.mismatches,
                  tostring(source_point), tostring(destination_point), tostring(want), tostring(got)))
         end
      end
      return want
   end

   -- the rays of get_sky_visibility, built once per (angles, distance): ace_terrain_service.lua:41-44
   local ray_sets = {}
   local function rays_for(num_angles, distance)
      local by_n = ray_sets[num_angles]
      local set = by_n ~= nil and by_n[distance] or nil
      if set ~= nil then
         return set
      end
      set = { y = {}, ray = {} }
      for i = 1, num_angles - 1 do
         local pi_coeff = i / num_angles
         local x = math.cos(pi_coeff * math.pi)
         local y = math.sin(pi_coeff * math.pi)
         set.y[i] = y
         set.ray[i] = Point3(x, y, 0) * distance
      end
      if SKY.sets < SKY_SETS_MAX then
         SKY.sets = SKY.sets + 1
         if by_n == nil then
            by_n = {}
            ray_sets[num_angles] = by_n
         end
         by_n[distance] = set
      end
      return set
   end

   -- ace_terrain_service.lua:34-56 with the rays built once
   local function sky_visibility(self, location, distance, ignore_entity_fn)
      local d = distance or SKY_DISTANCE
      local num_angles = stonehearth.constants.terrain.NUM_SUNLIGHT_CHECK_ANGLES
      if type(num_angles) ~= 'number' or num_angles ~= num_angles or type(d) ~= 'number' or d ~= d then
         SKY.ace = SKY.ace + 1
         return ace_vis(self, location, distance, ignore_entity_fn)   -- (not a number: ACE's code, its result or error)
      end
      SKY.vis_calls = SKY.vis_calls + 1
      local set = rays_for(num_angles, d)
      local ys, rays = set.y, set.ray
      local total_weight = 0
      local vis_weight = 0
      for i = 1, num_angles - 1 do
         local y = ys[i]
         local target = location + rays[i]
         if not RL.is_sight_blocked(location, target, ignore_entity_fn) then
            vis_weight = vis_weight + y
         end
         total_weight = total_weight + y
      end
      local vis = vis_weight / total_weight
      if verify then
         local want = ace_vis(self, location, distance, ignore_entity_fn)
         SKY.vis_verified = SKY.vis_verified + 1
         if want ~= vis and (want == want or vis == vis) then
            SKY.vis_mismatches = SKY.vis_mismatches + 1
            if SKY.vis_mismatches <= 5 then
               log(string.format('field_sky_rays: VERIFY visibility mismatch %d at %s: ACE %.17g, patched %.17g', SKY.vis_mismatches,
                     tostring(location), want, vis))
            end
         end
         vis = want
      end
      report()
      return vis
   end

   RL.is_sight_blocked = sight_blocked
   TS.get_sky_visibility = sky_visibility
   SKY.sight_blocked, SKY.sky_visibility = sight_blocked, sky_visibility
   local inst = rawget(stonehearth, 'terrain')
   local unseen = inst ~= nil and inst.get_sky_visibility ~= sky_visibility
   log('field_sky_rays: on (sky rays answered by the engine\'s shoot_ray, ACE\'s walk only past an ignored block; rays built once'
         .. (verify and '; VERIFY: ACE\'s answers returned, mismatches counted' or '')
         .. (unseen and '; the terrain service instance does not see the class function: only the ray answers are faster' or '') .. ')')
end
LATE_FIXES.field_sky_rays = fix_field_sky_rays
end

-- AOC 0.99.1 comparison, (2a)-(2c) (aoc0991-fixes, 2026-12-04; docs\aoc_0991_changes.md, docs\aoc_0991_fixes.md). Each bug
-- re-read in the Workshop ACE 0.9.6.22c files (and 0.9.6.21b-0.9.6.22b where a block says so); our own code, no AOC code.
-- PATCH numbers are provisional. All on by default; each one is off with mods.stonehearth.stonehearth_expanded_<name> = 0,
-- and each stands down when AOC is installed (117 and 123: since aoc0992-fixes only when AOC's own fix holds the slot).

-- PATCH 117 (error path; on unless mods.stonehearth.stonehearth_expanded_projectile_offworld_target = 0; AOC 0.99.1 list V-1408) --
-- ACE's ProjectileComponent:start (monkey_patches/ace_projectile_component.lua:15-57, written straight onto the stock
-- class) aims on every game loop through _get_vector_to_target (:118-133), which reads the target's world location (:121)
-- whenever the target entity is valid. A target that is valid but out of the world has none: nil + offset is a script
-- error on every game loop while the arrow flies, and again after the hit. Now start is ACE's function with one guard:
-- while the projectile, or a valid target, has no world location (or an invalid target left no last known spot), that
-- game loop is skipped: the arrow waits where it is, and no hit happens on a guessed spot; the first aim at start waits
-- for the first loop that knows it. An invalid target still ends the arrow as ACE does. The rest is ACE's text line for
-- line; the same lines in ACE 0.9.6.21b-0.9.6.22c. Not covered: get_estimated_flight_time (asked when a shot starts).
-- With AOC (aoc0992-fixes): stands down only when AOC's V-687 (its V-1408 part covers the same loop) holds start. AOC
-- skips V-687 in boots where our PATCH 38 wraps AttackRanged:_shoot first, and when this applies first AOC's own check
-- of start refuses V-687; either way exactly one of the two fixes holds start.
do   -- PATCH 117: its locals stay in this block (the main chunk may hold at most 200 locals)
local PROJECTILE_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_projectile_component.lua'

local function fix_projectile_offworld_target()
   if not opted_in('stonehearth_expanded_projectile_offworld_target', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_projectile_offworld_target = 0; default 1)'
   end
   local okr, PC = pcall(radiant.mods.require, 'stonehearth.components.projectile.projectile_component')
   if not okr or type(PC) ~= 'table' then
      return 'ProjectileComponent not found'
   end
   if aoc_holds(PC.start, 'v687_projectile_abort.lua') then
      return 'AOC\'s V-687 / V-1408 fix holds ProjectileComponent:start (aoc/patches/v687_projectile_abort.lua)'
   end
   if not same_span(PC.start, PROJECTILE_ACE_FILE, 15, 57) or not same_span(PC._get_vector_to_target, PROJECTILE_ACE_FILE, 118, 133) then
      return 'ProjectileComponent start / _get_vector_to_target are not the ACE 0.9.6.21b-0.9.6.22c ones (' .. PROJECTILE_ACE_FILE .. ':15-57, 118-133)'
   end
   local n = { skipped = 0, start_unaimed = 0 }
   stonehearth_expanded_ace._projectile_offworld_target = n                  -- (offline test)
   local ran = first_run('projectile_offworld_target')
   local report = every_minute('projectile_offworld_target', function()
      return string.format('%d projectile game loops waited for a target out of the world (ACE: a script error each), %d first aims waited', n.skipped, n.start_unaimed)
   end)
   local function aim_known(self)                                   -- _get_vector_to_target can aim now
      if self._mob:get_world_location() == nil then
         return false
      end
      local target = self._target
      if target and target:is_valid() then
         local mob = target:get_component('mob')
         return mob ~= nil and mob:get_world_location() ~= nil
      end
      return self._target_location ~= nil
   end
   -- ACE 15-57
   PC.start = function(self)
      if self._gameloop_trace then
         return
      end

      if aim_known(self) then                                       -- [stonehearth_expanded] (ACE: always)
         local vector = self:_get_vector_to_target()
         self:_face_direction(vector)
      else
         ran()
         n.start_unaimed = n.start_unaimed + 1
         report()
      end
      self:_load_json_options()

      self._gameloop_trace = radiant.on_game_loop('projectile movement', function()
            if not self._target:is_valid() and not self._impacted then
               self:_destroy_gameloop_trace()
               radiant.entities.destroy_entity(self._entity)
               return
            end

            if not aim_known(self) then                             -- [stonehearth_expanded] out of the world: this loop waits
               ran()
               n.skipped = n.skipped + 1
               report()
               return
            end

            local vector = self:_get_vector_to_target()
            local distance = vector:length()
            local move_distance = self:_get_distance_per_gameloop(self._speed)

            -- projectile moves speed units every gameloop
            if not self._impacted and distance <= move_distance then
               self:_trigger_impact()
            end

            if self._impacted then
               -- if it's already impacted, just move it along with the target
               local rotated_vector = radiant.math.rotate_about_y_axis(vector, self._target_facing - self._impact_facing)

               self._mob:move_to(self._target_location)
               self:_face_direction(rotated_vector)
            else
               vector:normalize()
               vector:scale(move_distance)

               local projectile_location = self._mob:get_world_location()
               local new_projectile_location = projectile_location + vector

               self._mob:move_to(new_projectile_location)
               self:_face_direction(vector)
            end
         end)
   end
   log('projectile_offworld_target: on (a projectile waits while its target is out of the world, instead of a script error on every game loop)')
end
LATE_FIXES.projectile_offworld_target = fix_projectile_offworld_target
end

-- PATCH 118 (error path; on unless mods.stonehearth.stonehearth_expanded_fish_trap_setup_destroyed = 0; AOC 0.99.1 list V-1282) -----
-- ACE's FishTrapComponent:_perform_server_setup (components/fish_trap/fish_trap_component.lua:43-75; it runs when a placed
-- trap gets its parent) looks for its water (recheck_water_entity, :61). With no water in front of it, or none left in
-- its square, _update_water_region destroys the trap entity (:421), and the setup goes on with the destroyed entity:
-- get_component on it is a script error, and the transform listener it would add belongs to nothing. Now the setup stops
-- right there when the trap is gone (its destroy has already taken down the season listener). The rest is ACE's text
-- line for line; the same lines in ACE 0.9.6.21b-0.9.6.22c.
do   -- PATCH 118: its locals stay in this block (the main chunk may hold at most 200 locals)
local FISH_TRAP_ACE_FILE = 'stonehearth_ace/components/fish_trap/fish_trap_component.lua'

local function fix_fish_trap_setup_destroyed()
   if not opted_in('stonehearth_expanded_fish_trap_setup_destroyed', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_fish_trap_setup_destroyed = 0; default 1)'
   end
   local okr, FTC = pcall(radiant.mods.require, 'stonehearth_ace.components.fish_trap.fish_trap_component')
   if not okr or type(FTC) ~= 'table' then
      return 'FishTrapComponent not found'
   end
   if aoc_holds(FTC._perform_server_setup, 'v1282_stab.lua') then
      return 'AOC\'s V-1282 fix of this bug holds FishTrapComponent:_perform_server_setup (aoc/patches/v1282_stab.lua)'
   end
   if not same_span(FTC._perform_server_setup, FISH_TRAP_ACE_FILE, 43, 75) then
      return 'FishTrapComponent:_perform_server_setup is not the ACE 0.9.6.21b-0.9.6.22c one (' .. FISH_TRAP_ACE_FILE .. ':43-75)'
   end
   local n = { gone = 0 }
   stonehearth_expanded_ace._fish_trap_setup_destroyed = n                  -- (offline test)
   local ran = first_run('fish_trap_setup_destroyed')
   local report = every_minute('fish_trap_setup_destroyed', function()
      return string.format('%d fish traps without water stopped their setup after removing themselves (ACE: a script error each)', n.gone)
   end)
   -- ACE 43-75
   FTC._perform_server_setup = function(self)
      self:_destroy_parent_listener()

      local biome = stonehearth.world_generation:get_biome_alias()
      local settings = radiant.shallow_copy(self._json)

      local biome_settings = biome and settings.biomes and (settings.biomes[biome] or settings.biomes['*'])
      if biome_settings then
         settings.biomes = nil
         radiant.util.merge_into_table(settings, biome_settings)
      end
      self._biome_settings = settings

      self._season_listener = radiant.events.listen(stonehearth.seasons, 'stonehearth:seasons:changed', function()
            self:_update_settings_for_season()
            self:_recalc_effective_water_volume()
         end)
      self:_update_settings_for_season()
      self:recheck_water_entity(true)

      if not self._entity:is_valid() then                          -- [stonehearth_expanded] no water: the trap removed itself
         ran()
         n.gone = n.gone + 1
         report()
         return
      end

      if not self._entity:get_component('stonehearth:ghost_form') then
         self._transform_listener = radiant.events.listen(self._entity, 'stonehearth_ace:on_transformed', function()
            self:reset_trap()
         end)

         if self._is_create then
            self:reset_trap()
         else
            self:_drop_trap()
            self:_run_trip_effects()
         end
      end
   end
   log('fish_trap_setup_destroyed: on (a fish trap that removes itself for lack of water stops its setup)')
end
LATE_FIXES.fish_trap_setup_destroyed = fix_fish_trap_setup_destroyed
end

-- PATCH 119 (error path; on unless mods.stonehearth.stonehearth_expanded_harvest_crop_gone_ace = 0; AOC 0.99.1 list V-1464, ACE half) --
-- ACE's HarvestCropAdjacent:_harvest_one_time (monkey_patches/ace_harvest_crop_adjacent.lua:45-129, mixed into the stock
-- action) plays the harvest animation (:59) and then reads the crop again without a check (:61-66): the stock run has
-- unprotected the crop (harvest_crop_adjacent.lua:134), so a crop destroyed during the animation (its field removed,
-- the field's crop changed) is a script error there, and a crop that is no longer the one at that spot would be harvested
-- from the field by the old crop's count. Now, when after the animation the crop is gone or is not the field's crop at
-- that spot any more, nothing is harvested and the harvest loop ends, as stonehearth_expanded_bugfix harvest_crop_gone
-- does for stock (run's own end: the hand was not full, so nothing is dropped). The rest is ACE's text (its commented-out
-- lines 82-128 left out); the same lines in ACE 0.9.6.21b-0.9.6.22c.
do   -- PATCH 119: its locals stay in this block (the main chunk may hold at most 200 locals)
local HARVEST_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_harvest_crop_adjacent.lua'

local function fix_harvest_crop_gone_ace()
   if not opted_in('stonehearth_expanded_harvest_crop_gone_ace', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_harvest_crop_gone_ace = 0; default 1)'
   end
   local okr, HCA = pcall(radiant.mods.require, 'stonehearth.ai.actions.harvest_crop_adjacent')
   if not okr or type(HCA) ~= 'table' then
      return 'HarvestCropAdjacent not found'
   end
   if aoc_holds(HCA._harvest_one_time, 'v1464_harvestguard.lua') then
      return 'AOC\'s V-1464 fix of this bug holds HarvestCropAdjacent:_harvest_one_time (aoc/patches/v1464_harvestguard.lua)'
   end
   if not same_span(HCA._harvest_one_time, HARVEST_ACE_FILE, 45, 129) then
      return 'HarvestCropAdjacent:_harvest_one_time is not the ACE 0.9.6.21b-0.9.6.22c one (' .. HARVEST_ACE_FILE .. ':45-129)'
   end
   local n = { gone = 0 }
   stonehearth_expanded_ace._harvest_crop_gone_ace = n                    -- (offline test)
   local ran = first_run('harvest_crop_gone_ace')
   local report = every_minute('harvest_crop_gone_ace', function()
      return string.format('%d harvests found their crop gone after the animation and stopped (ACE: a script error, or another crop harvested)', n.gone)
   end)
   local function crop_still_here(self)
      local crop = self._crop
      if crop == nil or not crop:is_valid() then
         return false
      end
      local ok, at = pcall(function() return self._farmer_field:crop_at(self._location) end)
      return ok and at == crop
   end
   -- ACE 45-81
   HCA._harvest_one_time = function(self, ai, entity)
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

      if not crop_still_here(self) then                            -- [stonehearth_expanded] gone during the animation
         ran()
         n.gone = n.gone + 1
         report()
         return false
      end

      local crop_uri = self._crop:get_uri()
      local crop_comp = self._crop:get_component('stonehearth:crop')
      local is_megacrop = crop_comp and crop_comp:is_megacrop()

      local harvest_count = self:_get_actual_spawn_count(entity)
      local result = self._farmer_field:try_harvest_crop(entity, self._location.x - self._origin.x + 1, self._location.z - self._origin.z + 1, harvest_count)

      if result then
         if is_megacrop then
            local megacrop_data = radiant.entities.get_entity_data(self._crop, 'stonehearth_ace:megacrop') or {}
            if megacrop_data.effect then
               ai:execute('stonehearth:run_effect', { effect = megacrop_data.effect })
            end
         end

         --Fire the event that describes the harvest
         radiant.events.trigger(entity, 'stonehearth:harvest_crop', {crop_uri = crop_uri})
         return true
      end
   end
   log('harvest_crop_gone_ace: on (a crop gone during the harvest animation is not harvested)')
end
LATE_FIXES.harvest_crop_gone_ace = fix_harvest_crop_gone_ace
end

-- PATCH 120 (error path; on unless mods.stonehearth.stonehearth_expanded_water_top_layer_height_ace = 0; AOC 0.99.1 list V-1343, ACE half)
-- ACE's WaterComponent:_remove_from_region_impl (monkey_patches/ace_water_component.lua:489-538, mixed into the stock
-- component; stock has the same lines) takes a region out of a water body. When that empties the top layer it moves the
-- layer index one down (:512-516) but leaves the height (the water level) where it was, above the new top layer + 1;
-- the next normalize (evaporation, merging) asserts index <= height <= index + 1 (stock water_component.lua:545-546): a
-- script error in the hydrology tick for that body from then on. Now, when the call broke that rule this way, the height
-- comes down to the top of the new top layer (index + 1: the removed layer's water went with the removed region). Moving
-- the body's origin (:574) shifts height and index together, so the check compares height - index. ACE's own
-- _lower_layer path (the height already at the old index) never trips it. The rest is ACE's function, called as it is;
-- the same span in ACE 0.9.6.21b-0.9.6.22c. The stock half is stonehearth_expanded_bugfix water_top_layer_height.
do   -- PATCH 120: its locals stay in this block (the main chunk may hold at most 200 locals)
local WATER_LAYER_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_water_component.lua'

local function fix_water_top_layer_height_ace()
   if not opted_in('stonehearth_expanded_water_top_layer_height_ace', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_water_top_layer_height_ace = 0; default 1)'
   end
   local okr, WC = pcall(radiant.mods.require, 'stonehearth.components.water.water_component')
   if not okr or type(WC) ~= 'table' then
      return 'WaterComponent not found'
   end
   if aoc_holds(WC._remove_from_region_impl, 'v1343_steam.lua') then
      return 'AOC\'s V-1343 fix of this bug holds WaterComponent:_remove_from_region_impl (aoc/patches/v1343_steam.lua)'
   end
   if not same_span(WC._remove_from_region_impl, WATER_LAYER_ACE_FILE, 489, 538) then
      return 'WaterComponent:_remove_from_region_impl is not the ACE 0.9.6.21b-0.9.6.22c one (' .. WATER_LAYER_ACE_FILE .. ':489-538)'
   end
   local n = { lowered = 0 }
   stonehearth_expanded_ace._water_top_layer_height_ace = n               -- (offline test)
   local ran = first_run('water_top_layer_height_ace')
   local report = every_minute('water_top_layer_height_ace', function()
      return string.format('%d water bodies lost their whole top layer and got their height lowered with it (ACE: a failed height check later)', n.lowered)
   end)
   local ace_remove = WC._remove_from_region_impl
   WC._remove_from_region_impl = function(self, region_to_remove, destroy_orphaned_channels, force_top_layer_changed, ...)
      local sv = self._sv
      local before = type(sv.height) == 'number' and type(sv._top_layer_index) == 'number' and sv.height - sv._top_layer_index or nil
      local result = ace_remove(self, region_to_remove, destroy_orphaned_channels, force_top_layer_changed, ...)
      if before ~= nil and before <= 1 and type(sv.height) == 'number' and type(sv._top_layer_index) == 'number'
            and sv.height > sv._top_layer_index + 1 then
         ran()
         n.lowered = n.lowered + 1
         sv.height = sv._top_layer_index + 1
         report()
      end
      return result
   end
   log('water_top_layer_height_ace: on (a water body whose whole top layer is removed takes its height down with it)')
end
LATE_FIXES.water_top_layer_height_ace = fix_water_top_layer_height_ace
end

-- PATCH 121 (error path; on unless mods.stonehearth.stonehearth_expanded_jacko_raycast_require = 0; AOC 0.99.1 list V-1396) ------
-- New in ACE 0.9.6.22: Jacko the protector cat (Kitties campaign) grants a thought to friends around her every 15 game
-- minutes (monkey_patches/ace_jacko_script.lua _start_protecting 56-75, mixed into the stock jacko script). The interval
-- calls RaycastLib.get_visible_items_in_radius (:59), but the file never requires RaycastLib: a script error every 15
-- game minutes while she protects, and no thought. Now _start_protecting is ACE's text with RaycastLib required here
-- (stonehearth.ai.lib.raycast_lib, as ACE's mila_script.lua requires it for the same call). ACE 0.9.6.21b has no such
-- function (stands down there); stands down too if a global RaycastLib exists (then ACE's line works).
do   -- PATCH 121: its locals stay in this block (the main chunk may hold at most 200 locals)
local JACKO_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_jacko_script.lua'

local function fix_jacko_raycast_require()
   if not opted_in('stonehearth_expanded_jacko_raycast_require', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_jacko_raycast_require = 0; default 1)'
   end
   if rawget(_G, 'RaycastLib') ~= nil then
      return 'stands down: a global RaycastLib exists (ACE\'s own line works)'
   end
   local okr, JS = pcall(radiant.mods.require, 'stonehearth.data.gm.campaigns.kitties.arcs.trigger.kitties.encounters.jacko_script')
   if not okr or type(JS) ~= 'table' then
      return 'the jacko script not found'
   end
   if aoc_holds(JS._start_protecting, 'v1396_jackoraycast.lua') then
      return 'AOC\'s V-1396 fix of this bug holds the jacko script\'s _start_protecting (aoc/patches/v1396_jackoraycast.lua)'
   end
   if not same_span(JS._start_protecting, JACKO_ACE_FILE, 56, 75) then
      return 'the jacko script\'s _start_protecting is not the ACE 0.9.6.22-0.9.6.22c one (' .. JACKO_ACE_FILE .. ':56-75)'
   end
   local okl, RaycastLib = pcall(radiant.mods.require, 'stonehearth.ai.lib.raycast_lib')
   if not okl or type(RaycastLib) ~= 'table' or type(RaycastLib.get_visible_items_in_radius) ~= 'function' then
      return 'RaycastLib.get_visible_items_in_radius not found'
   end
   local n = { thoughts = 0 }
   stonehearth_expanded_ace._jacko_raycast_require = n                    -- (offline test)
   local ran = first_run('jacko_raycast_require')
   -- ACE 56-75
   JS._start_protecting = function(self)
      -- Start granting thoughts.
      self._thought_grant_interval = stonehearth.calendar:set_interval('grant jacko thought', '15m', function()
         ran()
         n.thoughts = n.thoughts + 1
         local friends = RaycastLib.get_visible_items_in_radius(radiant.entities.get_world_location(self._sv.jacko), 20, function(e)
               return e:get_player_id() == self._sv.player_id and e:get('stonehearth:thoughts')
            end)
         for _, friend in pairs(friends) do
            radiant.entities.add_thought(friend, 'stonehearth:thoughts:kitties:jacko')
         end
      end)

      local threat_data = stonehearth.population:get_population(self._sv.player_id)._sv.threat_data
      self._threat_trace = threat_data:trace('jacko combat end')
                                       :on_changed(function()
                                             if not threat_data:get_data().in_combat then
                                                self:_despawn()
                                             end
                                          end)
      return threat_data:get_data().in_combat
   end
   log('jacko_raycast_require: on (Jacko the protector grants her thought every 15 game minutes, instead of a script error)')
end
LATE_FIXES.jacko_raycast_require = fix_jacko_raycast_require
end

-- PATCH 122 (leak, exact; on unless mods.stonehearth.stonehearth_expanded_sleep_alarm_sweep_ace = 0; AOC 0.99.1 list V-1420, ACE half) --
-- ACE's GoToSleep (ai/actions/sleeping/goto_sleep_action.lua, which replaces the stock file) makes two calendar alarms
-- (bedtime start and end, :30-42) every time the action starts thinking, and stop_thinking (:46-67) destroys them, which
-- only marks them dead: the calendar drops a dead alarm only when its hour comes (stock calendar_service.lua _fire_alarms
-- 445-461) or at midnight (_reset_all_alarms 463-472), so with hearthlings re-thinking all day thousands of dead alarms
-- sit in its lists, in memory and in the save (AOC: 8,725 in 5 min at 105 citizens). Now, the same way as the stock
-- half (stonehearth_expanded_bugfix sleep_alarm_sweep, games without ACE): once this action has destroyed more alarms
-- since the last sweep than the calendar had live ones (and at least 256), the dead alarms (of any owner) are taken out
-- of both lists. Those lists only ever skip or drop a dead alarm, so every live alarm still goes off when it would (only
-- the order among alarms set for the very same second may differ; the heap keeps no order there either). ACE's
-- functions are called as they are; ACE 0.9.6.21b-0.9.6.22c have the same lines; the calendar functions are stock's
-- (ACE's calendar patch leaves them).
do   -- PATCH 122: its locals stay in this block (the main chunk may hold at most 200 locals)
local SLEEP_ACE_FILE = 'stonehearth_ace/ai/actions/sleeping/goto_sleep_action.lua'
local CALENDAR_FILE = 'stonehearth/services/server/calendar/calendar_service.lua'

local function fix_sleep_alarm_sweep_ace()
   if not opted_in('stonehearth_expanded_sleep_alarm_sweep_ace', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_sleep_alarm_sweep_ace = 0; default 1)'
   end
   -- With AOC (docs\aoc_best_of.md, aoc-best-of-3: AOC kept): AOC's V-1420 (aoc/patches/v1420_sleep_alarms.lua) is the
   -- better fix of this leak: the sleep tasks share one calendar alarm per bedtime, so no dead alarms are made at all
   -- (ours makes them and sweeps them out now and then). Its pin reads ACE's start_thinking / stop_thinking, so ours
   -- (which wraps stop_thinking) going first made it skip, and with AOC first ours (aoc-best-of-2) put ACE's start_thinking
   -- back over it. So with AOC installed ours stands down in either load order; the first game loop logs whether V-1420
   -- holds GoToSleep:start_thinking.
   if rawget(_G, 'aoc') ~= nil then
      return aoc_watch.add('sleep_alarm_sweep_ace', 'V-1420', 'GoToSleep:start_thinking', 'v1420_sleep_alarms.lua', function()
            return load_action({ 'stonehearth/ai/actions/sleeping/goto_sleep_action.lua' }).start_thinking
         end)
   end
   local GS = load_action({ 'stonehearth/ai/actions/sleeping/goto_sleep_action.lua' })
   local okc, CS = pcall(radiant.mods.require, 'stonehearth.services.server.calendar.calendar_service')
   if not GS or not okc or type(CS) ~= 'table' then
      return 'GoToSleep / CalendarService not found'
   end
   if not same_span(GS.start_thinking, SLEEP_ACE_FILE, 16, 44) or not same_span(GS.stop_thinking, SLEEP_ACE_FILE, 46, 67) then
      return 'GoToSleep start_thinking / stop_thinking are not the ACE 0.9.6.21b-0.9.6.22c ones (' .. SLEEP_ACE_FILE .. ':16-44, 46-67)'
   end
   if not same_span(CS._queue_alarm, CALENDAR_FILE, 428, 435) or not same_span(CS._fire_alarms, CALENDAR_FILE, 445, 461)
         or not same_span(CS._reset_all_alarms, CALENDAR_FILE, 463, 472) then
      return 'CalendarService _queue_alarm / _fire_alarms / _reset_all_alarms are not the stock ones (' .. CALENDAR_FILE .. ':428-435, 445-461, 463-472)'
   end
   local S = { dead = 0, live = 0, sweeps = 0, dropped = 0 }
   stonehearth_expanded_ace._sleep_alarm_sweep_ace = S                     -- (offline test)
   local ran = first_run('sleep_alarm_sweep_ace')
   local report = every_minute('sleep_alarm_sweep_ace', function()
      return string.format('%d sweeps took %d dead calendar alarms out of the calendar\'s lists (%d live kept at the last one)', S.sweeps, S.dropped, S.live)
   end)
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
      local live_past = 0
      for i = 1, #past do
         local alarm = past[i]
         if is_dead(alarm) then
            dropped = dropped + 1
         else
            live_past = live_past + 1
            past[live_past] = alarm
         end
      end
      for i = #past, live_past + 1, -1 do
         past[i] = nil
      end
      calendar.__saved_variables:mark_changed()
      S.dead, S.live = 0, #keep + live_past
      S.sweeps, S.dropped = S.sweeps + 1, S.dropped + dropped
      ran()
      report()
   end
   local ace_stop = GS.stop_thinking
   GS.stop_thinking = function(self, ai, entity, args, ...)
      local made = (self._bedtime_start_alarm ~= nil and 1 or 0) + (self._bedtime_end_alarm ~= nil and 1 or 0)
      local result = ace_stop(self, ai, entity, args, ...)
      if made > 0 then
         S.dead = S.dead + made
         if S.dead > 256 and S.dead > S.live then
            sweep()
         end
      end
      return result
   end
   log('sleep_alarm_sweep_ace: on (dead go-to-sleep alarms are swept out of the calendar now and then)')
end
LATE_FIXES.sleep_alarm_sweep_ace = fix_sleep_alarm_sweep_ace
end

-- PATCH 123 (leak, exact; on unless mods.stonehearth.stonehearth_expanded_reembark_pets_release = 0; AOC 0.99.1 list V-757) --------
-- ACE keeps the pets it made for a re-embarking player's citizens (generate_citizens_for_reembark_command, monkey_patches/
-- ace_game_creation_service.lua:342-395, and :409-428) in self._reembark_pets[player_id], so that a new roll destroys
-- the last roll's pets. Its create_camp_command (:60-339; 0.9.6.21b :46-281) has the clean-up step as an empty comment
-- (:334), so the list holds the town's real pets for the whole session (and a late reroll call would destroy them). Now,
-- after the camp is placed, the player's list is dropped. ACE's function is called as it is.
-- aoc0992-fixes: the drop now listens to ACE's own 'stonehearth_ace:player_camp_placed' (radiant.events.trigger, so
-- synchronous; create_camp_command fires it at :332, 0.9.6.21b :275, right above the empty clean-up step) instead of
-- wrapping create_camp_command: the same moment, and the function stays free for AOC, whose V-1145 guard and V-757 both
-- pin it. Stands down only when AOC's V-757 really holds create_camp_command (AOC skips V-757 in boots where our PATCH 31
-- holds _apply_reembark_settings_to_citizen, so "AOC is installed" left the list to nobody there). AOC's V-1145 guard
-- around ACE's function (AOC pins ACE's 60-339 first) is accepted; V-757 installed after this: both drop the same entry.
do   -- PATCH 123: its locals stay in this block (the main chunk may hold at most 200 locals)
local CREATION_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_game_creation_service.lua'

local function fix_reembark_pets_release()
   if not opted_in('stonehearth_expanded_reembark_pets_release', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_reembark_pets_release = 0; default 1)'
   end
   local okr, GCS = pcall(radiant.mods.require, 'stonehearth.services.server.game_creation.game_creation_service')
   if not okr or type(GCS) ~= 'table' then
      return 'GameCreationService not found'
   end
   local camp = GCS.create_camp_command
   if aoc_holds(camp, 'v733_memory.lua') then
      return 'AOC\'s V-757 fix holds GameCreationService:create_camp_command (aoc/patches/v733_memory.lua)'
   end
   if not same_span(camp, CREATION_ACE_FILE, 46, 281, 60, 339) and not aoc_holds(camp, 'v1145_dashguards2.lua') then
      return 'GameCreationService:create_camp_command is not the ACE 0.9.6.21b-0.9.6.22c one (' .. CREATION_ACE_FILE .. ':46-281 / 60-339; AOC\'s V-1145 guard accepted)'
   end
   if not same_span(GCS.generate_citizens_for_reembark_command, CREATION_ACE_FILE, 284, 330, 342, 395) then
      return 'GameCreationService:generate_citizens_for_reembark_command is not the ACE 0.9.6.21b-0.9.6.22c one (' .. CREATION_ACE_FILE .. ':284-330 / 342-395)'
   end
   local n = { released = 0 }
   stonehearth_expanded_ace._reembark_pets_release = n                    -- (offline test)
   local ran = first_run('reembark_pets_release')
   radiant.events.listen(radiant, 'stonehearth_ace:player_camp_placed', function(player_id)
      local service = rawget(stonehearth, 'game_creation')
      local pets = type(service) == 'table' and rawget(service, '_reembark_pets') or nil
      if type(pets) == 'table' and player_id ~= nil and pets[player_id] ~= nil then
         ran()
         n.released = n.released + 1
         pets[player_id] = nil
      end
   end)
   log('reembark_pets_release: on (the re-embark pet list is let go once the camp is placed)'
         .. (aoc_holds(camp, 'v1145_dashguards2.lua') and '; AOC\'s V-1145 guard holds create_camp_command' or ''))
end
LATE_FIXES.reembark_pets_release = fix_reembark_pets_release
end

-- PATCH 124 (display; on unless mods.stonehearth.stonehearth_expanded_vine_season_first_model = 0; AOC 0.99.1 list V-1490) --------
-- A seasonal vine (Highland Vine) gets its model only from VineComponent:_update_season (components/vine/vine_component.lua
-- 265-290, called at post_activate, :142-148, and on each season transition step). A vine made during a season change,
-- before its own switch point (:268-272) or in daytime (:273-274), leaves it with no model at all (create, :83-112, sets
-- none), so it stays invisible until its switch. Now, when after ACE's call a vine has no model on any face and has not
-- switched to the new season, it gets the season it is switching from (the model the other vines still show). A loaded
-- vine keeps its saved model (it has one). ACE's function is called as it is; the same lines in ACE 0.9.6.21b-0.9.6.22c.
do   -- PATCH 124: its locals stay in this block (the main chunk may hold at most 200 locals)
local VINE_ACE_FILE = 'stonehearth_ace/components/vine/vine_component.lua'

local function fix_vine_season_first_model()
   if not opted_in('stonehearth_expanded_vine_season_first_model', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_vine_season_first_model = 0; default 1)'
   end
   local okr, VC = pcall(radiant.mods.require, 'stonehearth_ace.components.vine.vine_component')
   if not okr or type(VC) ~= 'table' then
      return 'VineComponent not found'
   end
   if aoc_holds(VC.post_activate, 'v1490_vine_season.lua') then
      return 'AOC\'s V-1490 fix of this bug holds VineComponent:post_activate (aoc/patches/v1490_vine_season.lua)'
   end
   if not same_span(VC._update_season, VINE_ACE_FILE, 265, 290) or not same_span(VC._update_models, VINE_ACE_FILE, 256, 263) then
      return 'VineComponent _update_season / _update_models are not the ACE 0.9.6.21b-0.9.6.22c ones (' .. VINE_ACE_FILE .. ':265-290, 256-263)'
   end
   local n = { given = 0 }
   stonehearth_expanded_ace._vine_season_first_model = n                  -- (offline test)
   local ran = first_run('vine_season_first_model')
   local report = every_minute('vine_season_first_model', function()
      return string.format('%d new seasonal vines got the current season\'s model during a season change (ACE: none until their switch)', n.given)
   end)
   local function has_no_model(self)
      local sv = self._sv
      local faces = type(sv.render_options) == 'table' and sv.render_options.faces
      if type(faces) ~= 'table' or type(sv._render_models) ~= 'table' or next(sv._render_models) == nil then
         return false
      end
      for position in pairs(sv._render_models) do
         if type(faces[position]) == 'table' and faces[position].model ~= nil then
            return false
         end
      end
      return true
   end
   local ace_update_season = VC._update_season
   VC._update_season = function(self, transition, ...)
      local result = ace_update_season(self, transition, ...)
      if type(transition) == 'table' and transition.from ~= nil and self._current_season ~= transition.to and has_no_model(self) then
         local biomes = self._sv.render_options.seasonal_model_switcher
         local biome_seasons = type(biomes) == 'table' and (biomes[stonehearth.world_generation:get_biome_alias()] or biomes['*'])
         local variant = type(biome_seasons) == 'table' and biome_seasons[transition.from] or nil
         if variant then
            ran()
            n.given = n.given + 1
            self:_update_models(variant)
            report()
         end
      end
      return result
   end
   log('vine_season_first_model: on (a seasonal vine made during a season change shows the current season until its switch)')
end
LATE_FIXES.vine_season_first_model = fix_vine_season_first_model
end

-- PATCH 125 (text; on unless mods.stonehearth.stonehearth_expanded_engineer_recipe_texts = 0; AOC 0.99.1 list V-1321) --------------
-- ACE's engineer recipes for the Golden Gourd Gun (jobs/engineer/recipes/gourd_shooter_recipe.json:5-7) and the Potato
-- Pounder (potato_shooter_recipe.json:5-7) name the Turnip Thrower's texts (turnip_shooter_recipe.recipe_name /
-- description / flavor), so the workshop shows "Turnip Thrower" for both; their own keys are in ACE's locales
-- (en.json gourd_shooter_recipe / potato_shooter_recipe). Now, when ACE's JobInfoController:_initialize_recipe_data
-- (monkey_patches/ace_job_info_controller.lua:308-352; it fills the recipe list the workshop shows) has set up one of these
-- two recipes (by its product) and a text still names the turnip key, that text names the recipe's own key. The data
-- check is the pin: once ACE fixes the json, nothing matches. The same lines and data in ACE 0.9.6.21b-0.9.6.22c.
do   -- PATCH 125: its locals stay in this block (the main chunk may hold at most 200 locals)
local JOB_INFO_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_job_info_controller.lua'
local TURNIP_TEXT = 'i18n(stonehearth_ace:jobs.engineer.recipes.turnip_shooter_recipe.'
local OWN_TEXT = { ['stonehearth_ace:gizmos:gourd_shooter'] = 'gourd_shooter_recipe',
                   ['stonehearth_ace:gizmos:potato_shooter'] = 'potato_shooter_recipe' }
local TEXT_FIELDS = { 'recipe_name', 'description', 'flavor' }

local function fix_engineer_recipe_texts()
   if not opted_in('stonehearth_expanded_engineer_recipe_texts', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_engineer_recipe_texts = 0; default 1)'
   end
   local okr, JIC = pcall(radiant.mods.require, 'stonehearth.services.server.job.job_info_controller')
   if not okr or type(JIC) ~= 'table' then
      return 'JobInfoController not found'
   end
   if aoc_holds(JIC._initialize_recipe_data, 'v1321_data.lua') then
      return 'AOC\'s V-1321 fix of this bug holds JobInfoController:_initialize_recipe_data (aoc/patches/v1321_data.lua)'
   end
   if not same_span(JIC._initialize_recipe_data, JOB_INFO_ACE_FILE, 308, 352) then
      return 'JobInfoController:_initialize_recipe_data is not the ACE 0.9.6.21b-0.9.6.22c one (' .. JOB_INFO_ACE_FILE .. ':308-352)'
   end
   local n = { renamed = 0 }
   stonehearth_expanded_ace._engineer_recipe_texts = n                    -- (offline test)
   local ran = first_run('engineer_recipe_texts')
   local ace_init = JIC._initialize_recipe_data
   JIC._initialize_recipe_data = function(self, recipe_key, recipe_data, ...)
      local result = ace_init(self, recipe_key, recipe_data, ...)
      local own = type(recipe_data) == 'table' and OWN_TEXT[recipe_data.product_uri]
      if own then
         local renamed = false
         for _, field in ipairs(TEXT_FIELDS) do
            if recipe_data[field] == TURNIP_TEXT .. field .. ')' then
               recipe_data[field] = 'i18n(stonehearth_ace:jobs.engineer.recipes.' .. own .. '.' .. field .. ')'
               renamed = true
            end
         end
         if renamed then
            ran()
            n.renamed = n.renamed + 1
         end
      end
      return result
   end
   log('engineer_recipe_texts: on (the Golden Gourd Gun and Potato Pounder recipes show their own names and texts)')
end
LATE_FIXES.engineer_recipe_texts = fix_engineer_recipe_texts
end

-- PATCH 143 (stuck quest; on unless mods.stonehearth.stonehearth_expanded_elbezar_return_edge = 0; AOC 0.99.1 list V-1287) -------
-- Candledark add-on only. Elbezar's return (ACE data/gm/campaigns/candledark_ace/arcs/trigger/encounters/return_quest/
-- elbezar_return.json): answering "no" leads to the rejection page, whose first answer (choice_000, "We'll do it") has
-- out_edge "msg2" (:81): a page of this same dialog, not an encounter of the arc. Stock's
-- DialogTreeEncounter:_on_dialog_tree_choice (services/server/game_master/controllers/encounters/dialog_tree_encounter.lua
-- 132-160; ACE leaves it) ends the encounter on that edge, nothing listens to it, and the festival's story stops there.
-- Now that one answer, when its data is still exactly that (out_edge "msg2", no next_node, a page msg2 in the dialog),
-- goes to the page msg2 as next_node would, the way the dialog's other "yes" goes on. Every other choice is stock's
-- function as it is. A save already past that answer stays stuck (nothing to resume there). The same data in ACE
-- 0.9.6.21b-0.9.6.22c.
do   -- PATCH 143: its locals stay in this block (the main chunk may hold at most 200 locals)
local DIALOG_TREE_FILE = 'stonehearth/services/server/game_master/controllers/encounters/dialog_tree_encounter.lua'
local ELBEZAR_YES = 'i18n(stonehearth_ace:data.gm.campaigns.candledark_ace.elbezar_return.dialog_tree_info.dialog_nodes.rejection.choice_000)'

local function fix_elbezar_return_edge()
   if not opted_in('stonehearth_expanded_elbezar_return_edge', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_elbezar_return_edge = 0; default 1)'
   end
   local okr, DTE = pcall(radiant.mods.require, 'stonehearth.services.server.game_master.controllers.encounters.dialog_tree_encounter')
   if not okr or type(DTE) ~= 'table' then
      return 'DialogTreeEncounter not found'
   end
   if aoc_holds(DTE._on_dialog_tree_choice, 'v1321_data.lua') then
      return 'AOC\'s V-1287 fix of this bug holds DialogTreeEncounter:_on_dialog_tree_choice (aoc/patches/v1321_data.lua)'
   end
   if not same_span(DTE._on_dialog_tree_choice, DIALOG_TREE_FILE, 132, 160) then
      return 'DialogTreeEncounter:_on_dialog_tree_choice is not the stock one (' .. DIALOG_TREE_FILE .. ':132-160)'
   end
   local n = { routed = 0 }
   stonehearth_expanded_ace._elbezar_return_edge = n                      -- (offline test)
   local ran = first_run('elbezar_return_edge')
   local stock_choice = DTE._on_dialog_tree_choice
   DTE._on_dialog_tree_choice = function(self, session, response, choice, ...)
      if choice == ELBEZAR_YES then
         local bulletin = self._sv.bulletin
         local data = bulletin and bulletin:get_data()
         local choice_data = type(data) == 'table' and type(data.choices) == 'table' and data.choices[choice] or nil
         local tree = self._sv.dialog_tree
         if type(choice_data) == 'table' and choice_data.out_edge == 'msg2' and choice_data.next_node == nil
               and type(tree) == 'table' and tree.msg2 ~= nil then
            ran()
            n.routed = n.routed + 1
            self:_transition_to_node('msg2')
            return
         end
      end
      return stock_choice(self, session, response, choice, ...)
   end
   log('elbezar_return_edge: on (Elbezar\'s return: "We\'ll do it" after a "no" goes on with the dialog instead of ending the festival story)')
end
LATE_FIXES.elbezar_return_edge = fix_elbezar_return_edge
end

-- [aoc0991 batch: 2a-2c blocks above this line]

-- PATCH 150 (GAMEPLAY: behaviour, needs play test; on by default, off: mods.stonehearth.stonehearth_expanded_building_demolish_exact_stacks = 0;
-- AOC 0.99.1 list V-1348) ---------------------------------------------------------------------------------------------
-- Demolishing a started building gives its banked material back: ACE's BuildingDestructionJob:start
-- (ace_building_destruction_job.lua:7-26) makes items of each material's default resource for the banked count in
-- _create_banked_resource_entities (28-49) and spills them at the delivery area. Its loop (39-43) makes whole items until
-- the count is covered, so the last item holds a full stack whatever is left: 48 banked thatch come back as one bale of
-- 120, 10 wood as a 60-stack (material made from nothing, again at every demolish). Fixed as PATCH 36 does it for a
-- finished building: full items, and the last one holds exactly the stacks left (set_stacks). An item without stacks
-- counts as one (ACE raises there). The same function in ACE 0.9.6.21b, 0.9.6.22, 0.9.6.22b and 0.9.6.22c; the spill
-- and the bank's destruction stay ACE's.
do   -- PATCH 150: its locals stay in this block (the main chunk may hold at most 200 locals)
local DEMOLISH_FILE = 'stonehearth_ace/monkey_patches/ace_building_destruction_job.lua'

local function fix_building_demolish_exact_stacks()
   if not opted_in('stonehearth_expanded_building_demolish_exact_stacks', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_building_demolish_exact_stacks = 0; default 1)'
   end
   local okr, BDJ = pcall(radiant.mods.require, 'stonehearth.components.building2.building_destruction_job')
   if okr and type(BDJ) == 'table' and aoc_holds(BDJ._create_banked_resource_entities, 'v1348_trade.lua') then
      return 'AOC\'s V-1348 fix of this bug holds BuildingDestructionJob:_create_banked_resource_entities (aoc/patches/v1348_trade.lua)'
   end
   if not okr or type(BDJ) ~= 'table' or not same_span(BDJ._create_banked_resource_entities, DEMOLISH_FILE, 28, 49) then
      return 'BuildingDestructionJob._create_banked_resource_entities is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. DEMOLISH_FILE .. ':28-49)'
   end
   local n = { items = 0, trimmed = 0, saved = 0 }
   stonehearth_expanded_ace._building_demolish_exact_stacks = n          -- (offline test)
   local ran = first_run('building_demolish_exact_stacks')
   local told = every_minute('building_demolish_exact_stacks', function()
         return string.format('%d last item(s) cut to the banked count: %d stacks not made from nothing (%d items made so far)',
               n.trimmed, n.saved, n.items)
      end)
   BDJ._create_banked_resource_entities = function(self, banked_resources)
      ran()
      local player_id = radiant.entities.get_player_id(self._building_entity)
      local items = {}
      for material, resource in pairs(banked_resources) do
         local num = resource.count
         if num > 0 then
            local resource_data = stonehearth.constants.resources[material]
            local res = resource_data and resource_data.default_resource
            if res then
               while num > 0 do
                  local item = radiant.entities.create_entity(res, { owner = player_id })
                  items[item:get_id()] = item
                  n.items = n.items + 1
                  local stacks_comp = item:get_component('stonehearth:stacks')
                  local full = stacks_comp and stacks_comp:get_stacks() or 1
                  if full < 1 then
                     full = 1                                       -- (never loops forever)
                  end
                  if stacks_comp and full > num then
                     stacks_comp:set_stacks(num)                    -- the rest, exactly (ACE: a full item)
                     n.trimmed, n.saved = n.trimmed + 1, n.saved + (full - num)
                     told()
                     full = num
                  end
                  num = num - full
               end
            end
         end
      end
      return items
   end
   log('building_demolish_exact_stacks: on (a demolished building gives back exactly its banked material, the last item holds the rest)')
end
LATE_FIXES.building_demolish_exact_stacks = fix_building_demolish_exact_stacks
end

-- PATCH 151 (GAMEPLAY: behaviour, needs play test; on by default, off: mods.stonehearth.stonehearth_expanded_healer_clear_no_patient = 0;
-- AOC 0.99.1 list V-1487) ---------------------------------------------------------------------------------------------
-- ACE's FindHealableTargetObserver:_heal_target (ace_find_healable_target_observer.lua:43-101; 38-96 in 0.9.6.21b) gets
-- the best patient, or nil when nobody needs healing. Its early return "keep healing the combat patient, ignore a
-- non-combat one" (57-60: `current_target_in_combat and not target_in_combat`) is also true for nil (not
-- target_in_combat), so when the combat patient is healed up the healer keeps its heal task for a patient who needs
-- nothing and keeps the healed friend as its primary target; it looks for nobody else until that task ends some other way
-- (maybe one cause of the "cleric stuck" reports; PATCH 104 only ends a heal still running after 30 s). Fixed: that
-- return only for a real non-combat patient (`target and ...`); nil goes on as before ACE's change: the friendly primary
-- target is cleared and the task ends. Everything else is ACE's function, line for line (the same text in 0.9.6.21b to
-- 0.9.6.22c).
do   -- PATCH 151: its locals stay in this block (the main chunk may hold at most 200 locals)
local HEALER_FILE = 'stonehearth_ace/monkey_patches/ace_find_healable_target_observer.lua'

local function fix_healer_clear_no_patient()
   if not opted_in('stonehearth_expanded_healer_clear_no_patient', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_healer_clear_no_patient = 0; default 1)'
   end
   local okr, FHT = pcall(radiant.mods.require, 'stonehearth.ai.observers.find_healable_target_observer')
   if okr and type(FHT) == 'table' and aoc_holds(FHT._heal_target, 'v1487_heal_release.lua') then
      return 'AOC\'s V-1487 fix of this bug holds FindHealableTargetObserver:_heal_target (aoc/patches/v1487_heal_release.lua)'
   end
   if not okr or type(FHT) ~= 'table' or not same_span(FHT._heal_target, HEALER_FILE, 38, 96, 43, 101) then
      return 'FindHealableTargetObserver._heal_target is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. HEALER_FILE .. ':38-96 / 43-101)'
   end
   local n = { cleared = 0 }
   stonehearth_expanded_ace._healer_clear_no_patient = n                -- (offline test)
   local ran = first_run('healer_clear_no_patient')
   local told = every_minute('healer_clear_no_patient', function()
         return string.format('%d heal task(s) of a healed combat patient ended (ACE kept them)', n.cleared)
      end)
   FHT._heal_target = function(self, target)
      self._log:info('setting target to %s', tostring(target))

      -- in order to not have to override a bunch of other functions that deal with self._task and self._current_target,
      -- only handle either combat or non-combat at a time; any combat target is prioritized over a non-combat target,
      -- and if there's an active non-combat task, it will be canceled if a combat target is found
      local target_in_combat = target and target:is_valid() and stonehearth.combat:is_in_combat(target)
      local current_target_in_combat = self._current_target and self._current_target:is_valid() and stonehearth.combat:is_in_combat(self._current_target)

      if self._task then
         if target == self._current_target then
            -- we're already healing that target, nothing to do
            assert(target == self._task:get_args().target)
            return
         elseif target and current_target_in_combat and not target_in_combat then   -- [stonehearth_expanded] `target and`
            -- we're currently healing a combat target, and we found a non-combat target, so ignore the new one
            return
         elseif not target and current_target_in_combat then
            ran()                                                  -- (ACE returned here: no patient, the task stays)
            n.cleared = n.cleared + 1
            told()
         end
      end
      local current_target = stonehearth.combat:get_primary_target(self._entity)
      if current_target and current_target:is_valid() and not target then
         -- if we are trying to clear the primary target but the primary target is not friendly
         -- that target is set by the other target observer and we should leave it as is.
         -- TODO(yshan): consolidate the target observers.
         if stonehearth.player:are_entities_friendly(current_target, self._entity) then
            stonehearth.combat:set_primary_target(self._entity, target)
         end
      elseif current_target ~= target and (not target or target_in_combat) then
         stonehearth.combat:set_primary_target(self._entity, target)
      end

      if target ~= self._current_target then
         self:_destroy_task()
         self._current_target = target
      end

      if target and target:is_valid() then
         assert(not self._task)
         if target_in_combat then
            self._task = self._entity:add_component('stonehearth:ai')
                              :get_task_group('stonehearth:task_groups:solo:combat_unit_control')
                              :create_task('stonehearth:combat:heal_after_cooldown', { target = target })
         else
            self._task = stonehearth.town:get_town(self._entity)
                              :create_task_for_group('stonehearth:task_groups:healing',
                                                     'stonehearth:combat:heal_after_cooldown',
                                                     { target = target })
         end

         self._task:once()
            :notify_completed(
               function ()
                  self._task = nil
                  self:_check_for_target()
               end
            )
            :start()
      end
   end
   log('healer_clear_no_patient: on (a healer whose combat patient is healed up drops that heal task and looks for others)')
end
LATE_FIXES.healer_clear_no_patient = fix_healer_clear_no_patient
end

-- PATCH 152 (GAMEPLAY: behaviour, needs play test; on by default, off: mods.stonehearth.stonehearth_expanded_transform_one_roll = 0;
-- AOC 0.99.1 list V-1401) ---------------------------------------------------------------------------------------------
-- New in ACE 0.9.6.22: TransformComponent:_place_additional_items (components/transform/transform_component.lua:604-629)
-- rolls the extra loot of a transform (cheese vat, cask, skep...) once for the spawns (615: `local loot, spawns =
-- loot_table:roll_loot()`) and then rolls again for the items it outputs (623: `output_items(loot_table:roll_loot(),
-- ...)`): the items come from a second, independent roll, and the first roll's items are thrown away while its spawns
-- are used. Fixed: the items of the same roll (`loot`). Everything else is ACE's function, line for line (the same text
-- in 0.9.6.22, 0.9.6.22b and 0.9.6.22c; 0.9.6.21b rolled once, 593-616: not pinned, the fix stands down there).
do   -- PATCH 152: its locals stay in this block (the main chunk may hold at most 200 locals)
local TRANSFORM_FILE = 'stonehearth_ace/components/transform/transform_component.lua'

local function fix_transform_one_roll()
   if not opted_in('stonehearth_expanded_transform_one_roll', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_transform_one_roll = 0; default 1)'
   end
   local okr, TC = pcall(radiant.mods.require, 'stonehearth_ace.components.transform.transform_component')
   if okr and type(TC) == 'table' and aoc_holds(TC._place_additional_items, 'v1401_transformloot.lua') then
      return 'AOC\'s V-1401 fix of this bug holds TransformComponent:_place_additional_items (aoc/patches/v1401_transformloot.lua)'
   end
   if not okr or type(TC) ~= 'table' or not same_span(TC._place_additional_items, TRANSFORM_FILE, 604, 629) then
      return 'TransformComponent._place_additional_items is not ACE 0.9.6.22-0.9.6.22c\'s (' .. TRANSFORM_FILE .. ':604-629)'
   end
   local okl, LootTable = pcall(radiant.mods.require, 'stonehearth.lib.loot_table.loot_table')
   if not okl or LootTable == nil then
      return 'the loot table library was not found'
   end
   local n = { rolls = 0 }
   stonehearth_expanded_ace._transform_one_roll = n                     -- (offline test)
   local ran = first_run('transform_one_roll')
   local told = every_minute('transform_one_roll', function()
         return string.format('%d transform extra(s) rolled once (ACE rolled twice)', n.rolls)
      end)
   TC._place_additional_items = function(self, owner, collect_location)
      local data = self:get_transform_options()
      if not data.additional_items then
         return {}
      end
      local loot_table = nil
      if data.additional_items then
         loot_table = LootTable(data.additional_items, data.additional_items_quality, data.additional_items_filter_script, data.additional_items_filter_args)
      end
      local spawned_items
      if loot_table then
         local loot, spawns = loot_table:roll_loot()
         local options = {
            owner = owner,
            inputs = owner,
            output = self._entity,
            spill_fail_items = true,
            spawns = spawns
         }
         ran()
         n.rolls = n.rolls + 1
         told()
         spawned_items = radiant.entities.output_items(loot, collect_location, 1, 3, options).spilled   -- [stonehearth_expanded] ACE: loot_table:roll_loot() again
      else
         spawned_items = {}
      end

      return spawned_items
   end
   log('transform_one_roll: on (a transform\'s extra items and spawns come from one roll)')
end
LATE_FIXES.transform_one_roll = fix_transform_one_roll
end

-- PATCH 153 (GAMEPLAY: behaviour, needs play test; on by default, off: mods.stonehearth.stonehearth_expanded_maintain_auto_order_items = 0;
-- AOC 0.99.1 list V-1284) ---------------------------------------------------------------------------------------------
-- ACE's CraftOrderList:request_order_of (ace_craft_order_list.lua:382-404) makes the automatic order for a missing
-- ingredient. `amount` is the number of items needed; `num` = ceil(amount / produces) is the number of crafts. A Make
-- order counts crafts (`condition.amount = num`, 397), but a Maintain order counts items (`at_least` is compared with
-- the items in stock), and ACE stores the craft count there too (400: `condition.at_least = num`): a Maintain recipe
-- that needs 4 planks from a recipe making 2 keeps only 2 planks in stock, one portion. Fixed: `at_least = amount`. ACE's
-- add_order then treats it as any Maintain request (an existing Maintain order is raised to it, never lowered for a
-- child order). The Make branch and everything else are ACE's, line for line (0.9.6.21b to 0.9.6.22c the same text).
do   -- PATCH 153: its locals stay in this block (the main chunk may hold at most 200 locals)
local ORDER_LIST_FILE = 'stonehearth_ace/monkey_patches/ace_craft_order_list.lua'

local function fix_maintain_auto_order_items()
   if not opted_in('stonehearth_expanded_maintain_auto_order_items', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_maintain_auto_order_items = 0; default 1)'
   end
   local okr, COL = pcall(radiant.mods.require, 'stonehearth.components.workshop.craft_order_list')
   if okr and type(COL) == 'table' and aoc_holds(COL.request_order_of, 'v1284_merch.lua') then
      return 'AOC\'s V-1284 fix of this bug holds CraftOrderList:request_order_of (aoc/patches/v1284_merch.lua)'
   end
   if not okr or type(COL) ~= 'table' or not same_span(COL.request_order_of, ORDER_LIST_FILE, 382, 404) then
      return 'CraftOrderList.request_order_of is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. ORDER_LIST_FILE .. ':382-404)'
   end
   local order_log = radiant.log.create_logger('craft_order_list')
   local n = { maintain = 0, changed = 0 }
   stonehearth_expanded_ace._maintain_auto_order_items = n              -- (offline test)
   local ran = first_run('maintain_auto_order_items')
   local told = every_minute('maintain_auto_order_items', function()
         return string.format('%d automatic Maintain order(s) for an ingredient count items, %d of them more than ACE\'s craft count',
               n.maintain, n.changed)
      end)
   COL.request_order_of = function(self, player_id, recipe_info, produces, amount, building, insert_order, condition, associated_orders)
      order_log:debug('requesting order of %d %s (%s) with associated orders %s',
            amount, recipe_info.recipe.product_uri, insert_order and 'inserting at top' or 'adding to bottom', tostring(associated_orders))
      -- queue the appropriate number based on how many the recipe produces
      local num = math.ceil(amount / produces)
      if condition then
         condition = radiant.shallow_copy(condition)
      else
         condition = {
            type = 'make',
            order_index = insert_order and 1 or nil,
            auto_queued = true,
         }
      end
      if condition.type == 'make' then
         condition.amount = num
         condition.requested_amount = amount
      else -- condition.type == 'maintain'
         ran()
         condition.at_least = amount                               -- [stonehearth_expanded] items (ACE: num, the crafts)
         n.maintain = n.maintain + 1
         if amount ~= num then
            n.changed = n.changed + 1
         end
         told()
      end

      return recipe_info.order_list:add_order(player_id, recipe_info.recipe, condition, building, associated_orders)
   end
   log('maintain_auto_order_items: on (an automatic Maintain order for an ingredient keeps the items needed, not the craft count)')
end
LATE_FIXES.maintain_auto_order_items = fix_maintain_auto_order_items
end

-- PATCH 154 (GAMEPLAY: behaviour, needs play test; on by default, off: mods.stonehearth.stonehearth_expanded_auto_queue_off_counts = 0;
-- AOC 0.99.1 list V-1484) ---------------------------------------------------------------------------------------------
-- ACE's workshop window sends an ingredient with min_stacks (coins) with its count multiplied by min_stacks and the real
-- count in original_count (ui/game/show_workshop/show_team_workshop.js:1193-1196). ACE's CraftOrderList:add_order
-- (ace_craft_order_list.lua:201-359) puts the real count back (268: `ingredient.count = ingredient.original_count or
-- ingredient.count`), but only on the "auto-queue recipe dependencies" path: with that ACE setting off, add_order returns
-- through insert_order before (252-254) and the order keeps the multiplied count: 50 coins become 2500, the crafter
-- waits for coins it can never collect and the order loops. Fixed: before ACE's add_order runs, the same reset as line
-- 268 (only where original_count differs), so both paths store the real count. With the setting on (ACE's default) the
-- result is the same as ACE's: nothing before line 268 reads the counts. add_order itself is ACE's (pinned; the same text
-- in 0.9.6.21b to 0.9.6.22c).
do   -- PATCH 154: its locals stay in this block (the main chunk may hold at most 200 locals)
local ADD_ORDER_FILE = 'stonehearth_ace/monkey_patches/ace_craft_order_list.lua'

local function fix_auto_queue_off_counts()
   if not opted_in('stonehearth_expanded_auto_queue_off_counts', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_auto_queue_off_counts = 0; default 1)'
   end
   -- AOC kept (docs\aoc_best_of.md, 2026-12-05 look): V-1484 has no pin and sits on another slot (CraftOrder.activate) and
   -- also repairs loaded orders; turning it off would need an unwrap after AOC installs plus that repair in ours.
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   local okr, COL = pcall(radiant.mods.require, 'stonehearth.components.workshop.craft_order_list')
   if not okr or type(COL) ~= 'table' or not same_span(COL.add_order, ADD_ORDER_FILE, 201, 359) then
      return 'CraftOrderList.add_order is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. ADD_ORDER_FILE .. ':201-359)'
   end
   local ace_add_order = COL.add_order
   local n = { reset = 0 }
   stonehearth_expanded_ace._auto_queue_off_counts = n                  -- (offline test)
   local ran = first_run('auto_queue_off_counts')
   local told = every_minute('auto_queue_off_counts', function()
         return string.format('%d ingredient count(s) of a new order put back to the recipe\'s count before ACE\'s add_order', n.reset)
      end)
   COL.add_order = function(self, player_id, recipe, condition, building, associated_orders)
      local ingredients = type(recipe) == 'table' and recipe.ingredients
      if type(ingredients) == 'table' then
         for _, ingredient in pairs(ingredients) do
            if type(ingredient) == 'table' and ingredient.original_count ~= nil and ingredient.count ~= ingredient.original_count then
               ran()
               ingredient.count = ingredient.original_count       -- as ACE's line 268, before its auto-queue-off return
               n.reset = n.reset + 1
               told()
            end
         end
      end
      return ace_add_order(self, player_id, recipe, condition, building, associated_orders)
   end
   log('auto_queue_off_counts: on (an order keeps the recipe\'s ingredient counts also with "auto-queue recipe dependencies" off)')
end
LATE_FIXES.auto_queue_off_counts = fix_auto_queue_off_counts
end

-- PATCH 155 (GAMEPLAY: behaviour, needs play test; on by default, off: mods.stonehearth.stonehearth_expanded_pasture_type_old_animals = 0;
-- AOC 0.99.1 list V-1395) ---------------------------------------------------------------------------------------------
-- New in ACE 0.9.6.22: when a pasture's animal type changes, ACE's _release_existing_animals
-- (ace_shepherd_pasture_component.lua:779-819) moves each old animal into another pasture of the town that has room and
-- "the same type" (790: `pasture_comp:get_pasture_type() == self:get_pasture_type()`). The stock command writes the new
-- type first and then releases (stonehearth shepherd_pasture_component.lua:188-197; ACE's wrapper 165-178), so the type
-- compared is the NEW one: sheep go into a pasture for chickens, or into this same pasture, which then clears its list
-- (816), so they are nobody's. Fixed: the animals' own type is the one before the change (noted by a wrapper of
-- set_pasture_type_command around ACE's), and this pasture itself is never a target. A pasture being destroyed (the
-- other caller) keeps its type and is already off the town's list: as ACE. Everything else is ACE's, line for line (the
-- same text in 0.9.6.22 to 0.9.6.22c; 0.9.6.21b has no _release_existing_animals: stands down).
do   -- PATCH 155: its locals stay in this block (the main chunk may hold at most 200 locals)
local PASTURE_FILE = 'stonehearth_ace/monkey_patches/ace_shepherd_pasture_component.lua'

local function fix_pasture_type_old_animals()
   if not opted_in('stonehearth_expanded_pasture_type_old_animals', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_pasture_type_old_animals = 0; default 1)'
   end
   local okr, SPC = pcall(radiant.mods.require, 'stonehearth.components.shepherd_pasture.shepherd_pasture_component')
   if not okr or type(SPC) ~= 'table' then
      return 'ShepherdPastureComponent not found'
   end
   -- AOC loaded first: its V-1395 (this bug: on a type change every old animal is freed; aoc/patches/v1395_pastureretype.lua)
   -- holds both slots, as pass-throughs over ACE's two functions. Ours takes both exactly: the release gets our copy
   -- (as always), and our setter wrapper goes around ACE's own setter, read from ACE's monkey-patch module (the function
   -- ACE's mixin put in the slot), not around V-1395's. V-1395 installs both or neither, and nothing else of AOC's sits in
   -- these slots. Ours first: V-1395's pins see ours and it skips.
   local set_v1395 = aoc_holds(SPC.set_pasture_type_command, 'v1395_pastureretype.lua')
   local release_v1395 = aoc_holds(SPC._release_existing_animals, 'v1395_pastureretype.lua')
   local ace_set_type
   if set_v1395 and release_v1395 then
      local oka, ACE_SPC = pcall(radiant.mods.require, 'stonehearth_ace.monkey_patches.ace_shepherd_pasture_component')
      if not oka or type(ACE_SPC) ~= 'table' or not same_span(rawget(ACE_SPC, '_release_existing_animals'), PASTURE_FILE, 779, 819)
            or not same_span(rawget(ACE_SPC, 'set_pasture_type_command'), PASTURE_FILE, 165, 178) then
         return 'AOC\'s V-1395 holds ShepherdPastureComponent set_pasture_type_command / _release_existing_animals and ACE\'s monkey patch'
               .. ' is not ACE 0.9.6.22-0.9.6.22c\'s (' .. PASTURE_FILE .. ':779-819, 165-178)'
      end
      ace_set_type = rawget(ACE_SPC, 'set_pasture_type_command')
   elseif set_v1395 or release_v1395 then
      return 'AOC\'s V-1395 holds only one of ShepherdPastureComponent set_pasture_type_command / _release_existing_animals (aoc/patches/v1395_pastureretype.lua)'
   elseif not same_span(SPC._release_existing_animals, PASTURE_FILE, 779, 819)
         or not same_span(SPC.set_pasture_type_command, PASTURE_FILE, 165, 178) then
      return 'ShepherdPastureComponent _release_existing_animals / set_pasture_type_command are not ACE 0.9.6.22-0.9.6.22c\'s ('
            .. PASTURE_FILE .. ':779-819, 165-178)'
   else
      ace_set_type = SPC.set_pasture_type_command
   end
   local took_v1395 = set_v1395 and release_v1395
   local n = { moved = 0, released = 0 }
   stonehearth_expanded_ace._pasture_type_old_animals = n               -- (offline test)
   local ran = first_run('pasture_type_old_animals')
   local told = every_minute('pasture_type_old_animals', function()
         return string.format('pasture type changes: %d old animal(s) moved to a pasture of their own type, %d freed', n.moved, n.released)
      end)
   SPC.set_pasture_type_command = function(self, session, response, new_animal_type)
      local from = { type = self._sv.pasture_type }                -- the animals' type, before the stock command writes the new one
      self._stonehearth_expanded_release_from = from
      local ok, result = pcall(ace_set_type, self, session, response, new_animal_type)
      if rawget(self, '_stonehearth_expanded_release_from') == from then
         self._stonehearth_expanded_release_from = nil
      end
      if not ok then
         error(result, 0)
      end
      return result
   end
   SPC._release_existing_animals = function(self)
      local from = rawget(self, '_stonehearth_expanded_release_from')
      local animal_type                                            -- [stonehearth_expanded] the animals' type (ACE: the new one)
      if from ~= nil then
         ran()
         animal_type = from.type
      else
         animal_type = self:get_pasture_type()
      end
      local town = stonehearth.town:get_town(self._entity:get_player_id())
      local town_pastures = town:get_animal_pastures()

      for id, animal_data in pairs(self._sv.tracked_critters) do
         local animal = animal_data.entity

         -- ACE changes to allow animals being transferred to a new pasture:
         local transferred = false
         for _, pasture in pairs(town_pastures) do
            local pasture_comp = pasture ~= self._entity and pasture:get_component('stonehearth:shepherd_pasture')   -- [stonehearth_expanded] never this pasture
            if pasture_comp and animal_type ~= nil and pasture_comp:get_pasture_type() == animal_type and pasture_comp:get_num_animals() < pasture_comp:get_max_animals() then
               local equipment_component = animal:get_component('stonehearth:equipment')
               local pasture_tag = equipment_component and equipment_component:has_item_type('stonehearth:pasture_equipment:tag')
               local shepherded_animal_component = pasture_tag and pasture_tag:get_component('stonehearth:shepherded_animal')
               if shepherded_animal_component then
                  shepherded_animal_component:free_animal(true)
                  pasture_comp:convert_to_pasture_animal(animal)
                  transferred = true
                  n.moved = n.moved + 1
                  break
               end
            end
         end

         -- Base game procedure:
         -- If the animal is following a shepherd, remove it from the shepherd's follow queue
         if not transferred then
            local equipment_component = animal:add_component('stonehearth:equipment')
            if equipment_component then
               local pasture_tag = equipment_component:has_item_type('stonehearth:pasture_equipment:tag')
               if pasture_tag then
                  local shepherded_animal_component = pasture_tag:get_component('stonehearth:shepherded_animal')
                  shepherded_animal_component:free_animal()
               end
            end
            n.released = n.released + 1
         end
      end
      self._sv.tracked_critters = {}

      self.__saved_variables:mark_changed()
      if from ~= nil then
         told()
      end
   end
   log('pasture_type_old_animals: on (a pasture\'s old animals move only to other pastures of their own type'
         .. (took_v1395 and '; AOC loaded first: ours took set_pasture_type_command / _release_existing_animals, AOC\'s V-1395 there is off)' or ')'))
end
LATE_FIXES.pasture_type_old_animals = fix_pasture_type_old_animals
end

-- PATCH 156 (GAMEPLAY: behaviour, needs play test; on by default, off: mods.stonehearth.stonehearth_expanded_merchant_draw_repeat = 0;
-- AOC 0.99.1 list V-1314) ---------------------------------------------------------------------------------------------
-- ACE's PlayerMercantile:_get_merchants_to_spawn (services/server/mercantile/player_mercantile_controller.lua:428-518)
-- fills the town's stalls with merchants: exclusive ones first, then a draw from the highest tier bag with a free stall.
-- A tier draw that picks a merchant already chosen (the same merchant is in more than one tier's bag) adds nobody
-- (491-497), and then "nobody added" ends the whole selection (504-508: `if not added ... break`), although the bags
-- still hold merchants: a stall stays empty that morning. Fixed: the selection ends only when nothing could be drawn at
-- all; a repeat just draws again (every draw takes the merchant out of its bag, so it still ends). Everything else is
-- ACE's function, line for line (the same text in 0.9.6.21b to 0.9.6.22c). A town without stalls is unchanged (V-1285).
do   -- PATCH 156: its locals stay in this block (the main chunk may hold at most 200 locals)
local MERCHANT_FILE = 'stonehearth_ace/services/server/mercantile/player_mercantile_controller.lua'

local function fix_merchant_draw_repeat()
   if not opted_in('stonehearth_expanded_merchant_draw_repeat', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_merchant_draw_repeat = 0; default 1)'
   end
   -- AOC kept (docs\aoc_best_of.md, 2026-12-05 look): AOC's copy of this function also fixes V-1285 (no tier-1 list in a
   -- town without stalls), which ours keeps as ACE has it: ours either way would drop V-1285. Exact once ours fixes it too.
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   local okr, PM = pcall(radiant.mods.require, 'stonehearth_ace.services.server.mercantile.player_mercantile_controller')
   if not okr or type(PM) ~= 'table' or not same_span(PM._get_merchants_to_spawn, MERCHANT_FILE, 428, 518) then
      return 'PlayerMercantile._get_merchants_to_spawn is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. MERCHANT_FILE .. ':428-518)'
   end
   local okc, constants = pcall(radiant.mods.require, 'stonehearth.constants')
   if not okc or type(constants) ~= 'table' or type(constants.mercantile) ~= 'table' then
      return 'stonehearth.constants.mercantile not found'
   end
   local rng = _radiant.math.get_default_rng()
   local merchant_log = radiant.log.create_logger('player_mercantile_controller')
   local n = { repeats = 0 }
   stonehearth_expanded_ace._merchant_draw_repeat = n                   -- (offline test)
   local ran = first_run('merchant_draw_repeat')
   local told = every_minute('merchant_draw_repeat', function()
         return string.format('%d merchant draw(s) that repeated an earlier pick drew again (ACE ended the selection)', n.repeats)
      end)
   PM._get_merchants_to_spawn = function(self, num_merchants)
      local mercantile_constants = constants.mercantile
      local merchants_list = {}

      if num_merchants > 0 then
         local merchants = {}

         -- first load up the possible merchant stalls they could use
         -- if there are no stalls, we only want to get a single merchant and have them hang out by the fire
         self._sv.limited_by_stalls = self._sv.num_stalls < num_merchants
         local has_stalls = self._sv.num_stalls > 0
         if not has_stalls then
            num_merchants = 1
         end

         local pop = stonehearth.population:get_population(self._sv.player_id)
         local city_tier = pop:get_city_tier()
         local cur_weather = stonehearth.weather:get_current_weather()
         local cur_weather_uri = cur_weather and cur_weather:get_uri()

         -- generate bags of merchants to draw from and then draw them until we've reached num_merchants
         -- first get as many exclusive merchants as we can (skip if no exclusive stalls)
         local exclusives = next(self._sv.exclusive_stalls) and self:_get_available_exclusive_merchants(cur_weather_uri, self._sv.exclusive_stalls, city_tier)
         local exclusive_stalls = self._sv.exclusive_stalls
         local used_exclusive_stalls = {}
         local used_tier_stalls = {0, 0, 0}
         local max_tier = has_stalls and mercantile_constants.MAX_STALL_TIER or 1
         local tier_stalls = self._sv.tier_stalls
         local tier_category_merchants = {
            (tier_stalls[1] or 0) > 0 and self:_get_available_category_merchants(cur_weather_uri, 1, city_tier),
            max_tier > 1 and (tier_stalls[2] or 0) > 0 and self:_get_available_category_merchants(cur_weather_uri, 2, city_tier),
            max_tier > 2 and (tier_stalls[3] or 0) > 0 and self:_get_available_category_merchants(cur_weather_uri, 3, city_tier),
         }

         while num_merchants > 0 do
            -- alternate exclusive and tier merchants, starting with exclusive if possible
            local added = false
            local drew = false                                     -- [stonehearth_expanded] a tier merchant was drawn (also a repeat)
            while exclusives and not exclusives:is_empty() do
               local merchant = exclusives:choose_random()
               exclusives:remove(merchant)
               -- make sure we still have a stall that can support this merchant
               local uri = merchant.required_stall
               if (exclusive_stalls[uri] or 0) > (used_exclusive_stalls[uri] or 0) then
                  merchant_log:debug('%s selected exclusive merchant %s', self._sv.player_id, merchant.key)
                  merchants[merchant.key] = true
                  num_merchants = num_merchants - 1
                  used_exclusive_stalls[uri] = (used_exclusive_stalls[uri] or 0) + 1
                  added = true
                  break
               end
            end

            if num_merchants > 0 and max_tier > 0 then
               -- start with the highest tier stalls
               local tier = max_tier
               while tier > 0 and ((has_stalls and (tier_stalls[tier] or 0) <= used_tier_stalls[tier]) or
                     not tier_category_merchants[tier] or tier_category_merchants[tier]:is_empty()) do
                  tier = tier - 1
               end
               if tier > 0 then
                  -- we have category merchants for a valid tier
                  local merchant = tier_category_merchants[tier]:choose_random()
                  tier_category_merchants[tier]:remove(merchant)
                  drew = true
                  -- make sure we didn't get this same merchant already from a higher tier
                  if not merchants[merchant] then
                     merchant_log:debug('%s selected category tier %s merchant %s', self._sv.player_id, tier, merchant)
                     merchants[merchant] = true
                     num_merchants = num_merchants - 1
                     used_tier_stalls[tier] = used_tier_stalls[tier] + 1
                     added = true
                  else
                     ran()
                     n.repeats = n.repeats + 1
                     told()
                  end
               else
                  -- no more tier merchants, so don't keep trying
                  max_tier = 0
               end
            end

            if not added and not drew and num_merchants > 0 then    -- [stonehearth_expanded] `not drew` (ACE: a repeat ended it)
               -- not enough qualified merchants available for the stalls and num_merchants
               merchant_log:debug('%s not enough qualified merchants!', self._sv.player_id)
               break
            end
         end

         -- transform merchants table into a shuffled list
         for merchant, _ in pairs(merchants) do
            table.insert(merchants_list, rng:get_int(1, #merchants_list + 1), merchant)
         end
      end

      return merchants_list
   end
   log('merchant_draw_repeat: on (a merchant drawn twice for the stalls does not end the selection)')
end
LATE_FIXES.merchant_draw_repeat = fix_merchant_draw_repeat
end

-- PATCH 157 (GAMEPLAY: behaviour, needs play test; on by default, off: mods.stonehearth.stonehearth_expanded_pet_owner_real_pets = 0;
-- AOC 0.99.1 list V-1313) ---------------------------------------------------------------------------------------------
-- ACE's "change pet owner" picker (ui/game/people_picker/pet_ownership_picker.js on the people picker, people_picker.js:
-- 112-147) follows the selection to any entity with stonehearth:ownable_object, so with the picker open, clicking a bed
-- and then a citizen sends stonehearth_ace:set_pet_owner for the bed. ACE's handler (call_handlers/pet_call_handler.lua:
-- 5-13) checks only the players; radiant.entities.add_pet (ace_entities.lua:376-387) then adds stonehearth:pet to the
-- bed and makes it a pet. Fixed on the server: the command is refused (false, as ACE's other refusal) for an entity that
-- is not a pet already (no stonehearth:pet; the "change pet owner" command exists only on pets,
-- ace_pet_component.lua:195). The UI guard (close the picker when the new selection has no stonehearth:pet) belongs in
-- the UI fixes, not here. Everything else is ACE's handler, line for line (the same text in 0.9.6.21b to 0.9.6.22c).
do   -- PATCH 157: its locals stay in this block (the main chunk may hold at most 200 locals)
local PET_HANDLER_FILE = 'stonehearth_ace/call_handlers/pet_call_handler.lua'

local function fix_pet_owner_real_pets()
   if not opted_in('stonehearth_expanded_pet_owner_real_pets', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_pet_owner_real_pets = 0; default 1)'
   end
   local okr, PCH = pcall(radiant.mods.require, 'stonehearth_ace.call_handlers.pet_call_handler')
   if okr and type(PCH) == 'table' and aoc_holds(PCH.set_pet_owner, 'v1313_petowner.lua') then
      return 'AOC\'s V-1313 fix of this bug holds the pet call handler\'s set_pet_owner (aoc/patches/v1313_petowner.lua)'
   end
   if not okr or type(PCH) ~= 'table' or not same_span(PCH.set_pet_owner, PET_HANDLER_FILE, 5, 13) then
      return 'PetCallHandler.set_pet_owner is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. PET_HANDLER_FILE .. ':5-13)'
   end
   local n = { refused = 0 }
   stonehearth_expanded_ace._pet_owner_real_pets = n                    -- (offline test)
   local ran = first_run('pet_owner_real_pets')
   local told = every_minute('pet_owner_real_pets', function()
         return string.format('%d "set pet owner" request(s) for an entity that is not a pet refused', n.refused)
      end)
   PCH.set_pet_owner = function(self, session, response, pet, owner)
      radiant.validator.expect_argument_types({'Entity', 'Entity'}, pet, owner)

      if pet:get_component('stonehearth:pet') == nil then          -- [stonehearth_expanded] only a pet gets an owner
         ran()
         n.refused = n.refused + 1
         told()
         return false
      end
      if session.player_id ~= pet:get_player_id() or session.player_id ~= owner:get_player_id() then
         return false
      else
         radiant.entities.add_pet(owner, pet)
      end
   end
   log('pet_owner_real_pets: on ("set pet owner" only for entities that are pets)')
end
LATE_FIXES.pet_owner_real_pets = fix_pet_owner_real_pets
end

-- PATCH 158 (GAMEPLAY, economy: behaviour, needs play test; on by default, off: mods.stonehearth.stonehearth_expanded_sales_shelf_root_quality = 0;
-- AOC 0.99.1 list V-1349, the ACE twin; the stock half is stonehearth_expanded_bugfix's) ----------------------------------
-- The sales shelf sells to travelers: ACE's PlayerMarketStall:sell_next_items (ace_player_market_stall_component.lua:
-- 76-110, ACE's copy of stock's player_market_stall_component.lua:116) prices each item with
-- radiant.entities.get_item_quality(entity) (99). A shelf holds furniture and other placeable items in their packed
-- (iconic) form, and the quality component is only on the full-sized (root) form (radiant entities.lua:686-689 reads the
-- entity given; ACE's item_quality_lib puts it on the item it is given), so a masterwork chair sells at the normal
-- price. Fixed: the higher quality of the item and its root form (never lower than ACE's). Everything else is ACE's
-- function, line for line (the same text in 0.9.6.21b to 0.9.6.22c).
do   -- PATCH 158: its locals stay in this block (the main chunk may hold at most 200 locals)
local STALL_FILE = 'stonehearth_ace/monkey_patches/ace_player_market_stall_component.lua'

local function fix_sales_shelf_root_quality()
   if not opted_in('stonehearth_expanded_sales_shelf_root_quality', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_sales_shelf_root_quality = 0; default 1)'
   end
   local okr, MSC = pcall(radiant.mods.require, 'stonehearth.components.player_market_stall.player_market_stall_component')
   if okr and type(MSC) == 'table' and aoc_holds(MSC.sell_next_items, 'v1348_trade.lua') then
      return 'AOC\'s V-1349 fix of this bug holds PlayerMarketStallComponent:sell_next_items (aoc/patches/v1348_trade.lua)'
   end
   if not okr or type(MSC) ~= 'table' or not same_span(MSC.sell_next_items, STALL_FILE, 76, 110) then
      return 'PlayerMarketStall.sell_next_items is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. STALL_FILE .. ':76-110)'
   end
   local okf, forms = pcall(radiant.mods.require, 'stonehearth.lib.entity_forms.entity_forms_lib')
   if not okf or type(forms) ~= 'table' or type(forms.get_root_entity) ~= 'function' then
      return 'entity_forms_lib.get_root_entity not found'
   end
   local n = { sold = 0, raised = 0 }
   stonehearth_expanded_ace._sales_shelf_root_quality = n               -- (offline test)
   local ran = first_run('sales_shelf_root_quality')
   local told = every_minute('sales_shelf_root_quality', function()
         return string.format('%d sales shelf item(s) priced with their full-sized form\'s quality (%d of %d above the packed form\'s)',
               n.raised, n.raised, n.sold)
      end)
   local function quality_of(entity)                               -- the item's quality, or its root form's if higher
      local quality = radiant.entities.get_item_quality(entity)
      local okg, root = pcall(forms.get_root_entity, entity)
      if okg and root ~= nil and root ~= entity and root:is_valid() then
         local root_quality = radiant.entities.get_item_quality(root)
         if type(root_quality) == 'number' and type(quality) == 'number' and root_quality > quality then
            n.raised = n.raised + 1
            told()
            return root_quality
         end
      end
      return quality
   end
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
      local is_boosted = self:_is_value_booster_in_range(from_inventory)

      ran()
      for _, entity in ipairs(item_list) do
         n.sold = n.sold + 1
         local quality = quality_of(entity)                         -- [stonehearth_expanded] ACE: get_item_quality(entity)
         local item_cost = self:_calculate_item_cost(entity:get_uri(), quality, is_boosted)

         from_inventory:remove_item(entity:get_id())
         from_inventory:add_gold(item_cost)
         radiant.effects.run_effect(self._entity, 'stonehearth:effects:poof_sell_effect:small')
         radiant.entities.destroy_entity(entity)
      end

      stonehearth.ai:reconsider_entity(self._entity, 'purchased item was removed from storage')
      return true
   end
   log('sales_shelf_root_quality: on (the sales shelf prices an item with the quality of its full-sized form)')
end
LATE_FIXES.sales_shelf_root_quality = fix_sales_shelf_root_quality
end

-- PATCH 159 (GAMEPLAY: behaviour, needs play test; on by default, off: mods.stonehearth.stonehearth_expanded_combat_rest_until_start = 0;
-- AOC 0.99.1 list V-1485) ---------------------------------------------------------------------------------------------
-- ACE's RestWhenInjured (ai/actions/health/rest_when_injured_action.lua:7-22) sends a combat class to bed below
-- COMBAT_REST_WHEN_INJURED_PERCENTAGE (ACE data/constants.json: 0.9; others REST_WHEN_INJURED_PERCENTAGE, stock 0.5),
-- but the rest ends in ACE's RunRestEffect:_on_status_changed (monkey_patches/ace_run_rest_effect_action.lua:22-36) at
-- STOP_RESTING_PERCENTAGE (stock 0.85) for everyone: a soldier between 85 % and 90 % walks to bed, lies down for one
-- rest effect, gets up, and starts again, in a loop. Fixed: a combat class rests until the percentage that sent it to bed
-- (the higher of the two), so it does not go again at once; everyone else as ACE. Rests for a condition use the same
-- stop: a combat class rests until 90 % there too (at most ACE's 4 h "status unchanged" timer). Everything else is ACE's
-- function, line for line (the same text in 0.9.6.21b to 0.9.6.22c).
do   -- PATCH 159: its locals stay in this block (the main chunk may hold at most 200 locals)
local REST_FILE = 'stonehearth_ace/monkey_patches/ace_run_rest_effect_action.lua'

local function fix_combat_rest_until_start()
   if not opted_in('stonehearth_expanded_combat_rest_until_start', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_combat_rest_until_start = 0; default 1)'
   end
   -- AOC kept (docs\aoc_best_of.md, 2026-12-05 look): V-1485 wraps the live slot with no pin, over V-1012's copy (a one-pass
   -- test, another fix): ours first knocks out V-1012 and V-1485 still goes over ours; AOC first, ours would drop V-1012.
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   local okr, RRE = pcall(radiant.mods.require, 'stonehearth.ai.actions.health.run_rest_effect_action')
   if not okr or type(RRE) ~= 'table' or not same_span(RRE._on_status_changed, REST_FILE, 22, 36) then
      return 'RunRestEffect._on_status_changed is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. REST_FILE .. ':22-36)'
   end
   local okh, healing_lib = pcall(radiant.mods.require, 'stonehearth_ace.ai.lib.healing_lib')
   if not okh or type(healing_lib) ~= 'table' or type(healing_lib.get_conditions_needing_cure) ~= 'function' then
      return 'ACE\'s healing_lib not found'
   end
   local n = { longer = 0 }
   stonehearth_expanded_ace._combat_rest_until_start = n                -- (offline test)
   local ran = first_run('combat_rest_until_start')
   local told = every_minute('combat_rest_until_start', function()
         return string.format('%d time(s) a combat class rested on past the general stop until its own start percentage', n.longer)
      end)
   local function stop_at(entity)                                  -- the stop percentage; true when it is the combat start
      local health = stonehearth.constants.health
      local stop = health.STOP_RESTING_PERCENTAGE
      local start = health.COMBAT_REST_WHEN_INJURED_PERCENTAGE
      if type(start) == 'number' and type(stop) == 'number' and start > stop then
         local job = entity:get_component('stonehearth:job')
         local job_info = job and job:get_job_info()
         if job_info and job_info:is_combat_job() then
            return start, true
         end
      end
      return stop, false
   end
   RRE._on_status_changed = function(self)
      if not self._signaled then
         local percentage = radiant.entities.get_health_percentage(self._entity)
         local conditions = healing_lib.get_conditions_needing_cure(self._entity)
         local stop, combat = stop_at(self._entity)                 -- [stonehearth_expanded] ACE: STOP_RESTING_PERCENTAGE for all

         if percentage >= stop and not next(conditions) then
            self._signaled = true
            self:_destroy_status_unchanged_timer()
            -- This will wait for the effect to finish. Could abort instead, but if this action is
            -- used as a step in a compound action, this would break prevent following steps from running.
         else
            if combat and percentage >= stonehearth.constants.health.STOP_RESTING_PERCENTAGE and not next(conditions) then
               ran()                                               -- (ACE would have ended this rest here)
               n.longer = n.longer + 1
               told()
            end
            self:_create_status_unchanged_timer()
         end
      end
   end
   log('combat_rest_until_start: on (a combat class rests until the health that sent it to bed, no more bed loop between 85 and 90 %)')
end
LATE_FIXES.combat_rest_until_start = fix_combat_rest_until_start
end

-- PATCH 160 (GAMEPLAY: behaviour, needs play test; on by default, off: mods.stonehearth.stonehearth_expanded_unequip_to_storage = 0;
-- AOC 0.99.1 list V-454) ----------------------------------------------------------------------------------------------
-- ACE's ConsiderUnequipping (ai/actions/consider_unequipping_action.lua) is meant to take off gear that turned bad for
-- the hearthling (equipment value below 0: a seasonal piece out of season, gear of another job). Its check
-- (_consider_unequipping 25-50) runs only from a 2h+20m interval and the season-change listener that start_thinking
-- makes (10-19), and every stop_thinking (52-54) tears both down; a hearthling's work actions stop thinking far more
-- often than every 2 game hours, so the check almost never runs. When it does, run (67-88) drops the piece on the
-- ground next to the hearthling, or destroys it (should_drop false). With the user's change (2026-12-04): the check now
-- also runs once when the action starts thinking, at most every 2 game hours per hearthling, and a piece that comes off
-- goes into the hearthling's backpack (its packed form), from where stonehearth_expanded_bugfix backpack_to_storage
-- (BTS, PATCH 113 for ACE's callers) carries it into storage at the next unload; what no storage takes stays in the
-- backpack. Never on the ground, never destroyed:
--   * only while BTS is applied and on, only into a backpack that stays below full after it (a full backpack can lead to
--     drops on the ground), never for NPCs, and only a piece the backpack takes (task_start_backpack's can_take);
--   * a piece ACE would destroy (should_drop false: job defaults, no_drop gear) stays on, as does any piece with no room:
--     the check lists only what can be stored, so the action does not become ready for nothing.
-- unequip_item(item, true) as ACE (a job default may replace the piece). If the backpack refuses all the same (not
-- expected: checked before), the piece is put on again. Status text: ConsiderUnequipping and the stock
-- UpgradeEquipmentPiece have none, so the walk to new gear showed the text of the action before ("Restocking Items");
-- both get our "Equipping Gear" (locales/en.json of this mod) when they have none. The same ACE file in 0.9.6.21b to
-- 0.9.6.22c.
do   -- PATCH 160: its locals stay in this block (the main chunk may hold at most 200 locals)
local UNEQUIP_FILE = 'stonehearth_ace/ai/actions/consider_unequipping_action.lua'
local UPGRADE_FILE = 'stonehearth/ai/actions/upgrade_equipment/upgrade_equipment_action.lua'
local EQUIPPING_GEAR = 'stonehearth_expanded_ace:ai.actions.status_text.equipping_gear'
local FIRST_CHECK_HOURS = 2                                        -- (ACE's interval: 2h+20m)

local function fix_unequip_to_storage()
   if not opted_in('stonehearth_expanded_unequip_to_storage', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_unequip_to_storage = 0; default 1)'
   end
   -- AOC kept (docs\aoc_best_of.md, 2026-12-05 look): ours needs PATCH 113 / bugfix backpack_to_storage, which stand down with
   -- AOC (V-839 / V-1108); exact only with a fallback that leaves ACE's unequip in place while that is off.
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   local CU = load_action({ UNEQUIP_FILE })
   if type(CU) ~= 'table' or not same_span(CU.start_thinking, UNEQUIP_FILE, 10, 19)
         or not same_span(CU._consider_unequipping, UNEQUIP_FILE, 25, 50) or not same_span(CU.stop_thinking, UNEQUIP_FILE, 52, 54)
         or not same_span(CU.run, UNEQUIP_FILE, 67, 88) then
      return 'ConsiderUnequipping is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. UNEQUIP_FILE .. ':10-19, 25-50, 52-54, 67-88)'
   end
   local bugfix = rawget(_G, 'stonehearth_expanded_bugfix')
   local bts = type(bugfix) == 'table' and rawget(bugfix, '_backpack_to_storage') or nil
   local tsb = type(bugfix) == 'table' and rawget(bugfix, '_task_start_backpack') or nil
   if type(bts) ~= 'table' or type(bts.on) ~= 'function' or type(tsb) ~= 'table' or type(tsb.can_take) ~= 'function' then
      return 'stonehearth_expanded_bugfix backpack_to_storage / task_start_backpack are not loaded (the gear goes into storage through them)'
   end
   local okf, forms = pcall(radiant.mods.require, 'stonehearth.lib.entity_forms.entity_forms_lib')
   if not okf or type(forms) ~= 'table' or type(forms.get_forms) ~= 'function' then
      return 'entity_forms_lib not found'
   end
   local n = { first_checks = 0, stored = 0, kept = 0, put_back = 0 }
   local due = {}                                                  -- hearthling id -> game time (s) of its next first check
   n.due = due
   stonehearth_expanded_ace._unequip_to_storage = n                     -- (offline test)
   local ran = first_run('unequip_to_storage')
   local told = every_minute('unequip_to_storage', function()
         return string.format('%d piece(s) of gear that turned bad went into a backpack for storage, %d kept on (no room / not storable), %d put on again; %d first checks',
               n.stored, n.kept, n.put_back, n.first_checks)
      end)
   local function bts_ready()                                      -- as task_start_backpack's over_ok: BTS applied and on
      return bts.installed ~= nil and bts.installed ~= false and bts.on() == true
   end
   local function backpack_room(entity)                            -- pieces the backpack takes and stays below full; 0: none
      if not bts_ready() then
         return 0
      end
      local okn, npc = pcall(stonehearth.player.is_npc, stonehearth.player, entity)
      if not okn or npc then
         return 0
      end
      local storage = entity:get_component('stonehearth:storage')
      if not storage or storage:get_type() ~= 'backpack' then
         return 0
      end
      return storage:get_capacity() - storage:get_num_items() - 1
   end
   local function stored_form(item)                                -- a placeable piece goes in as its packed form
      local root, iconic = forms.get_forms(item)
      return iconic or item
   end
   local function storable(item, ep_comp)
      if not ep_comp:get_should_drop() then
         return false                                              -- ACE destroys these: they stay on
      end
      return tsb.can_take(stored_form(item)) == true
   end
   local function owner_of(item)                                   -- the item keeps its owner (as BTS's backpack_owner)
      local okp, owner = pcall(function() return item:get_player_id() end)
      if okp and type(owner) == 'string' and owner ~= '' and stonehearth.inventory:get_inventory(owner) then
         return owner
      end
      return nil
   end
   local function first_check_due(entity)
      local cal = stonehearth.calendar
      local okn, now = pcall(cal.get_elapsed_time, cal)
      if not okn or type(now) ~= 'number' then
         return false
      end
      local id = entity:get_id()
      local at = due[id]
      if at ~= nil and now < at then
         return false
      end
      local okd, durations = pcall(cal.get_time_durations, cal)
      local hour = okd and type(durations) == 'table' and tonumber(durations.hour) or 3600
      due[id] = now + FIRST_CHECK_HOURS * hour
      return true
   end
   local ace_start_thinking = CU.start_thinking
   CU.start_thinking = function(self, ai, entity, args)
      ace_start_thinking(self, ai, entity, args)
      if not self._ready and first_check_due(entity) then
         n.first_checks = n.first_checks + 1
         self:_consider_unequipping()                              -- the first check (ACE: only from the interval)
      end
   end
   CU._consider_unequipping = function(self)
      if self._ready then
         return
      end

      local room = backpack_room(self._entity)                     -- [stonehearth_expanded] only what can be stored
      if room <= 0 then
         return
      end
      local equipment = self._entity:get_component('stonehearth:equipment')
      if equipment then
         local items = {}
         -- go through each item and check if it should be unequipped
         for slot, item in pairs(equipment:get_all_items()) do
            local ep_comp = item:get_component('stonehearth:equipment_piece')
            if ep_comp:get_can_unequip() then
               local value = ep_comp:get_value(self._entity:get_component('stonehearth:job'))
               if value and value < 0 then
                  if #items < room and storable(item, ep_comp) then
                     table.insert(items, item)
                  else
                     n.kept = n.kept + 1
                  end
               end
            end
         end

         if #items > 0 then
            self._items = items
            self._ready = true
            self._ai:set_think_output()
         end
      end
   end
   local function stow(entity, equipment, unequipped)
      local storage = entity:get_component('stonehearth:storage')
      local form = stored_form(unequipped)
      local oka, added = pcall(storage.add_item, storage, form, nil, owner_of(unequipped))
      if oka and added then
         n.stored = n.stored + 1
         told()
         return
      end
      n.put_back = n.put_back + 1                                  -- (not expected: checked before) on again, not lost
      log('unequip_to_storage: the backpack of ' .. tostring(entity) .. ' did not take ' .. tostring(form) .. ' ('
            .. tostring(added) .. '); it is equipped again')
      local oke, err = pcall(equipment.equip_item, equipment, unequipped)
      if not oke then
         log('unequip_to_storage: equipping ' .. tostring(unequipped) .. ' again failed: ' .. tostring(err))
      end
   end
   CU.run = function(self, ai, entity, args)
      ran()
      local equipment = self._entity:get_component('stonehearth:equipment')
      if equipment then
         for _, item in ipairs(self._items) do
            local ep_comp = item:is_valid() and item:get_component('stonehearth:equipment_piece')
            if ep_comp and backpack_room(entity) > 0 and storable(item, ep_comp) then
               local unequipped = equipment:unequip_item(item, true)  -- true to try replacing with a default item
               if unequipped then
                  stow(entity, equipment, unequipped)                -- [stonehearth_expanded] ACE: dropped on the ground / destroyed
               end
            else
               n.kept = n.kept + 1
            end
         end
      end
   end
   local keyed = {}
   for _, cls in ipairs({ CU, load_action({ UPGRADE_FILE }) or false }) do
      if type(cls) == 'table' and rawget(cls, 'status_text_key') == nil then
         cls.status_text_key = EQUIPPING_GEAR
         keyed[#keyed + 1] = tostring(rawget(cls, 'name'))
      end
   end
   log(string.format('unequip_to_storage: on (gear that turned bad is checked at the first think too and goes into storage through the backpack, never on the ground; backpack_to_storage is %s now; "Equipping Gear" for: %s)',
         bts_ready() and 'on' or 'not on yet', #keyed > 0 and table.concat(keyed, ', ') or 'none'))
end
LATE_FIXES.unequip_to_storage = fix_unequip_to_storage
end

-- PATCH 161 (GAMEPLAY: behaviour, needs play test; on by default since 2026-12-05 (user), was opt-in; off: mods.stonehearth.stonehearth_expanded_builder_material_rerate = 0;
-- AOC 0.99.1 list V-1051) ---------------------------------------------------------------------------------------------
-- ACE's CollectBuildingMaterial:start_thinking (ai/actions/fabrication/collect_building_material.lua:22-54) rates a
-- hauler's material for a building by how much of it is banked (MIN_BANKED 50 .. MAX_BANKED 250: less banked = higher
-- utility), but its check_fn (31-49), run on every costs_changed / building_resumed event, sets the utility only when the
-- action becomes ready; while it stays ready the rating is never updated as the bank fills or drains, so a material that
-- has meanwhile banked plenty keeps its first, high rating. Fixed: while ready, each event re-rates the
-- material and sets the new utility when it changed (set_utility on a ready action, as stock
-- wait_for_expendable_resource_above_percentage.lua:45 does). It was off by default until 2026-12-05 because check_fn is on our hottest building path
-- (every thinking hauler x material x building, every cost change; PATCH 6's note), and this adds a
-- get_banked_resource_count per ready hauler per event plus the AI's re-ranking on each changed utility; the user called
-- the change debatable, then turned it on for a play test (2026-12-05). Everything else is ACE's function, line for line (the same text in 0.9.6.21b to 0.9.6.22c).
-- AOC kept (runner 8's in-game finding 2026-12-05, docs\aoc_best_of.md): AOC's V-203 (aoc/patches/v203_material.lua) pins
-- this start_thinking at ACE's 22-54 and carries V-1051 (this bug) with V-1474 (another one, which ours does not fix);
-- ours loaded first made all three skip ("start_thinking moved/wrapped"). So with AOC installed ours stands down in either
-- load order and AOC's V-1051 fixes this bug; the first game loop logs whether V-203 really holds the slot.
do   -- PATCH 161: its locals stay in this block (the main chunk may hold at most 200 locals)
local COLLECT_FILE = 'stonehearth_ace/ai/actions/fabrication/collect_building_material.lua'
local MIN_BANKED, MAX_BANKED = 50, 250                             -- (ACE's file, 19-20)

local function fix_builder_material_rerate()
   if not opted_in('stonehearth_expanded_builder_material_rerate', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_builder_material_rerate = 0; default 1)'
   end
   if rawget(_G, 'aoc') ~= nil then
      return aoc_watch.add('builder_material_rerate', 'V-1051 (inside V-203, with V-1474)', 'CollectBuildingMaterial:start_thinking',
            'v203_material.lua', function()
               local C = load_action({ COLLECT_FILE })
               return C and C.start_thinking
            end)
   end
   local CBM = load_action({ COLLECT_FILE })
   if type(CBM) ~= 'table' or not same_span(CBM.start_thinking, COLLECT_FILE, 22, 54) then
      return 'CollectBuildingMaterial.start_thinking is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. COLLECT_FILE .. ':22-54)'
   end
   local n = { rerated = 0 }
   stonehearth_expanded_ace._builder_material_rerate = n                -- (offline test)
   local ran = first_run('builder_material_rerate')
   local told = every_minute('builder_material_rerate', function()
         return string.format('%d building material rating(s) updated while ready (ACE kept the first)', n.rerated)
      end)
   CBM.start_thinking = function(self, ai, entity, args)
      local material = args.material
      local building = args.building
      local work_player_id = radiant.entities.get_work_player_id(entity)
      local building_comp = building:get_component('stonehearth:build2:building')
      local ready = false
      local utility = nil                                          -- [stonehearth_expanded] the utility set last

      local bank_range = MAX_BANKED - MIN_BANKED

      local function rating()
         -- also set the priority based on how many resources of that type are already banked
         local banked, prebanked = building_comp:get_banked_resource_count(material)
         local banked_pos = math.min(MAX_BANKED, math.max(MIN_BANKED, banked + prebanked)) - MIN_BANKED
         return 1 - (banked_pos / bank_range)
      end
      local check_fn = function()
         local resources = building_comp:currently_building() and building_comp:get_remaining_resource_cost(entity)
         local now_ready = resources and resources[material] ~= nil
         if now_ready ~= ready then
            ready = now_ready
            if ready then
               utility = rating()
               ai:set_utility(utility)
               ai:set_think_output({
                  owner_player_id = work_player_id,
                  resource_delivery_entity = building_comp:get_resource_delivery_entity(),   -- the resource delivery entity has the destination region for the building
               })
            else
               utility = nil
               ai:clear_think_output()
            end
         elseif ready then                                         -- [stonehearth_expanded] still ready: re-rate
            local u = rating()
            if u ~= utility then
               ran()
               utility = u
               ai:set_utility(u)
               n.rerated = n.rerated + 1
               told()
            end
         end
      end
      check_fn()

      self._building_costs_changed_listener = radiant.events.listen(building, 'stonehearth:build2:costs_changed', check_fn)
      self._building_resumed_listener = radiant.events.listen(building, 'stonehearth_ace:building_resumed', check_fn)
   end
   log('builder_material_rerate: on (a ready hauler\'s building material is re-rated as the bank changes)')
end
LATE_FIXES.builder_material_rerate = fix_builder_material_rerate
end

-- [aoc0991 batch: 2d behaviour blocks above this line]

-- PATCH 190 (exact, a performance change; OFF until its in-game verify run; on: mods.stonehearth.stonehearth_expanded_mining_tostring_cut
-- = 1, 2 = verify; 1.1 item 26) -----------------------------------------------------------------------------------------
-- docs\lua_update_item26_round2.md section 7. For every block a miner digs, four ACE 0.9.6.22 functions log the loot:
-- AceMiningService:roll_loot (ace_mining_service.lua:23), AceLootTable:roll_loot (ace_loot_table.lua:356, also for each
-- loot bag inside), AceMiningZoneComponent:mine_point (ace_mining_zone_component.lua:336 / 340) and
-- AceDigAdjacent:_mine_block (ace_dig_adjacent_action.lua:72). Each call passes radiant.util.table_tostring(...) of the
-- loot tables as arguments, so Lua builds the pretty-printed text (4 closures, a line table, string joins, a gsub) before
-- the call, also when the line is not written: log:detail / log:debug of a logger below that level is
-- `function () end` (radiant/modules/log.lua create_logger -> set_log_level). On the 200 save at 4x that is 0.31-0.45 ms
-- per tick (sampler runs 20261203_215629, 20261127_135808, 20261128_152552); none of these lines is in their logs.
-- With the switch on, the four functions are copies of ACE's, line for line, except that each of the five log lines runs
-- only when it would be written (or when radiant.util.table_tostring is no longer stock's); otherwise the pretty-prints
-- are skipped. Why that is exact:
--  - The loggers. ACE's file-level loggers are radiant.log.create_logger('mining') / ('loot_table') in ACE's files:
--    categories 'stonehearth_ace.mining' / 'stonehearth_ace.loot_table' (as for PATCH 53 path_points_reuse's
--    'stonehearth_ace.follow_path'). Their level functions are made once from Log.get_log_level(category), which caches
--    the first answer for the session (LOG_LEVELS is written only there); nothing calls set_log_level on them (they are
--    file locals; grep of stock, ACE 0.9.6.22c: set_log_level only inside create_logger, return_logger never called). So
--    "this line is written" is a constant per category, read here once; the copies log through a logger made the same
--    way (ACE's category, no prefix / entity, that category's level), which writes the same text as ACE's.
--  - The skipped work. table_tostring (stock radiant/lib/util.lua:288-395, checked at load and per call) reads its
--    argument with ipairs / pairs (raw: no metamethods in Lua 5.1), calls tostring on non-table, non-string values and
--    keys, and builds strings: no other effect. The arguments here are the loot tables ACE builds: uri -> { quality ->
--    count }, a list of { uri, options = deep copy of JSON options }, a landmark loot table or nil (table_tostring(nil)
--    is 'nil'): strings, numbers, booleans and plain tables, so it cannot raise either. Skipping it changes only the
--    Lua objects made (GC timing; allowed).
--  - Everything else is ACE's text (the offline test compares the copies with ACE's lines) with ACE's file-level values:
--    _radiant.csg Point3 / Cube3 / Region3, and stonehearth.lib.loot_table.loot_table / landmark.landmark_lib /
--    build_util as radiant.mods.require gives them (the tables ACE's require gives, the ones these functions live in).
--    Calls to other functions stay method / field lookups at call time, as in ACE (stonehearth.mining:roll_loot reaches
--    this copy only if the service instance sees the class field; the log says so when it does not). An error raised
--    inside a copy (ACE's own, e.g. its pairs(nil) for a landmark block without loot in a town with the strength
--    bonus) names this file and line instead of ACE's; its text after that is the same.
-- Mode 2 (verify): the skipped pretty-prints are made anyway (results dropped) and counted; one that raises is counted,
-- logged and raised again, as ACE would raise it; a change of the categories' levels is counted. Stands down with AOC,
-- for each function that is not ACE 0.9.6.22b / c's (these four files are the same in both), and when table_tostring
-- or radiant.log is not stock's.
-- PATCH 190 lives in a function of its own: its ~30 locals would not fit in the main chunk's 200 (not even in a do block)
LATE_FIXES.mining_tostring_cut = (function()
local mod_log = log
local MTC_MS_FILE = 'stonehearth_ace/monkey_patches/ace_mining_service.lua'
local MTC_LT_FILE = 'stonehearth_ace/monkey_patches/ace_loot_table.lua'
local MTC_MZ_FILE = 'stonehearth_ace/monkey_patches/ace_mining_zone_component.lua'
local MTC_DA_FILE = 'stonehearth_ace/monkey_patches/ace_dig_adjacent_action.lua'
local MTC_TTS_FILE = 'radiant/lib/util.lua'
-- the five log lines: 1 mining service roll, 2 loot table roll, 3 landmark point, 4 mined point, 5 mined block
local MTC_CATEGORY = { 'stonehearth_ace.mining', 'stonehearth_ace.loot_table', 'stonehearth_ace.mining',
                       'stonehearth_ace.mining', 'stonehearth_ace.mining' }
local MTC_LEVEL_NAME = { 'DETAIL', 'DETAIL', 'DETAIL', 'DETAIL', 'DEBUG' }
local MTC = { mode = 0, written = 0, skipped = 0, sites = { 0, 0, 0, 0, 0 }, evaluated = 0, raised = 0, level_changed = 0,
              patched = {} }
stonehearth_expanded_ace._mining_tostring_cut = MTC                     -- (offline test)
local MTC_WRITE = { false, false, false, false, false }   -- per line: ACE's logger writes it (set at load)
local MTC_LEVEL = {}
local mtc_tts_stock, mtc_verify, mtc_ran, mtc_report
local mtc_raised_logged, mtc_level_logged = 0, false

-- true: run ACE's line as ACE does (it is written, or table_tostring is not stock's any more)
local function mtc_ace_line(site)
   if mtc_ran then mtc_ran() end
   if MTC_WRITE[site] or radiant.util.table_tostring ~= mtc_tts_stock then
      MTC.written = MTC.written + 1
      return true
   end
   return false
end

-- ACE's line here writes nothing: its pretty-prints are skipped (verify: made, dropped, and a raise raised again)
local function mtc_skipped(site, ...)
   MTC.skipped = MTC.skipped + 1
   MTC.sites[site] = MTC.sites[site] + 1
   if mtc_verify then
      for i = 1, select('#', ...) do
         local ok, err = pcall(mtc_tts_stock, (select(i, ...)))
         MTC.evaluated = MTC.evaluated + 1
         if not ok then
            MTC.raised = MTC.raised + 1
            if mtc_raised_logged < 5 then
               mtc_raised_logged = mtc_raised_logged + 1
               mod_log(string.format('mining_tostring_cut: VERIFY: a skipped pretty-print (line %d) raised: %s', site, tostring(err)))
            end
            error(err, 0)
         end
      end
      if radiant.log.is_enabled(MTC_CATEGORY[site], MTC_LEVEL[site]) ~= MTC_WRITE[site] then
         MTC.level_changed = MTC.level_changed + 1
         if not mtc_level_logged then
            mtc_level_logged = true
            mod_log(string.format('mining_tostring_cut: VERIFY: the level of %s changed after the load', MTC_CATEGORY[site]))
         end
      end
   end
   if mtc_report then mtc_report() end
end

-- ACE's file-level values, set by the fix before it patches (the copies below read them as ACE's functions do)
local Point3, Cube3, Region3, landmark_lib, build_util, LootTable
local MTC_COPY = {}
do   -- ace_mining_service.lua, ace_mining_zone_component.lua, ace_dig_adjacent_action.lua: logger 'mining'
local log
function MTC_COPY.set_mining_log(l) log = l end
   -- [mining_tostring_cut copy ms = ace_mining_service.lua:11-25]
   local function ace_ms_roll_loot(self, block_kind)
      if not self._loot_tables then
         self:_init_loot_tables()
      end
      local uris = {}
      local spawns = {}

      local loot_table = self._loot_tables[block_kind]
      if loot_table then
         uris, spawns = loot_table:roll_loot()
      end

      if mtc_ace_line(1) then log:detail('rolling mining loot: %s | spawns: %s', radiant.util.table_tostring(uris), radiant.util.table_tostring(spawns)) else mtc_skipped(1, uris, spawns) end
      return uris, spawns
   end
   -- [end copy ms]
   -- [mining_tostring_cut copy mz = ace_mining_zone_component.lua:324-384]
   local function ace_mz_mine_point(self, point)
      local loot = {}
      local spawns = {}

      -- When mining a point, need to inspect the specialized regions to see if the point is a part of them.
      -- Need to pull loot from the specific landmark_blocks table which was specified for this specialized region.
      local region = Region3(Cube3(point))
      local region_intersections = radiant.terrain.find_landmark_intersections(region)
      if #region_intersections > 0 then
         local region_index = region_intersections[1]
         local intersection = radiant.terrain.remove_region_from_landmark(region, region_index)
         loot = landmark_lib.get_loot_from_region(intersection, radiant.terrain._landmarks[region_index][2])
         if mtc_ace_line(3) then log:detail('mined landmark point: %s', radiant.util.table_tostring(loot)) else mtc_skipped(3, loot) end
      else
         local block_kind = radiant.terrain.get_block_kind_at(point)
         loot, spawns = stonehearth.mining:roll_loot(block_kind)
         if mtc_ace_line(4) then log:detail('mined point, loot: %s | spawns: %s', radiant.util.table_tostring(loot), radiant.util.table_tostring(spawns)) else mtc_skipped(4, loot, spawns) end
      end

      -- TODO: detect materials of loot items and only apply town bonuses if they apply
      -- If we have the strength town bonus, there's a chance we spawn more loot.
      local town = stonehearth.town:get_town(self._entity:get_player_id())
      if town then
         local strength_bonus = town:get_town_bonus('stonehearth:town_bonus:strength')
         if strength_bonus and strength_bonus:should_double_roll_mining_loot() then
            for uri, detail in pairs(loot) do
               for quality, quantity in pairs(detail) do
                  detail[quality] = (detail[quality] or 0) + quantity
               end
            end
         end
      end

      stonehearth.mining:mine_point(point)

      local location = radiant.entities.get_world_grid_location(self._entity)
      local zone_region = self._sv.region:get()
      local unsupported_region = self:get_unsupported()
      unsupported_region:subtract_point(point - location)
      -- if we mined beneath a point, add that point to unsupported, provided it's not in a ladder region
      local above = point + Point3.unit_y - location
      if zone_region:contains(above) and radiant.terrain.contains(above + location) then
         -- check that there's no terrain within max reach below the above point
         if radiant.terrain.intersect_cube(Cube3(point):extruded('y', self._max_reach_up - 1, 0)):empty() then
            local ladders_region = self:get_ladders_region()
            if not ladders_region or not ladders_region:contains(above) then
               unsupported_region:add_point(above)
            end
         end
      end
      self:_update_destination()

      if self._destination_component:get_region():get():empty() then
         local unmined_region = self:_get_working_region(zone_region, location)
         if unmined_region:empty() then
            radiant.entities.destroy_entity(self._entity)
         end
      end

      return loot, spawns
   end
   -- [end copy mz]
   -- [mining_tostring_cut copy da = ace_dig_adjacent_action.lua:33-91]
   local function ace_da_mine_block(self, ai, entity, mining_zone, block)
       if not mining_zone:is_valid() then
           return false
       end

       local worker_location = radiant.entities.get_world_grid_location(entity)

       radiant.entities.turn_to_face(entity, block)
       ai:execute('stonehearth:run_effect', {
           effect = 'mine'
       })

       -- check after yielding
       if not mining_zone:is_valid() then
           return false
       end

       -- The reserved region may include support blocks. We must release it before looking
       -- for the next block to mine so that they will be included as candidates.
       -- Also release it on any failure conditions.
       self:_release_blocks(mining_zone)

       -- any time we yield, check to make sure we're still in the same location
       if radiant.entities.get_world_grid_location(entity) ~= worker_location then
           return false
       end

       local mining_zone_component = mining_zone:get_component('stonehearth:mining_zone')
       local loot, spawns = mining_zone_component:mine_point(block)
       local work_player_id = radiant.entities.get_work_player_id(entity)
       local options = {
           owner = work_player_id,
           add_spilled_to_inventory = true,
           inputs = entity,
           output = mining_zone,
           spill_fail_items = true,
           quality = self:_get_quality_chances(entity, mining_zone, block),
           spawns = spawns
       }
       if mtc_ace_line(5) then log:debug('outputting mining loot %s', radiant.util.table_tostring(loot)) else mtc_skipped(5, loot) end
       radiant.entities.output_items(loot, worker_location, 1, 3, options)

       -- apply quality to mined items if relevant
       -- self:_apply_quality(entity, work_player_id, items, mining_zone, block)
       -- for the autotest
       radiant.events.trigger(entity, 'stonehearth:mined_location', {
           location = block
       })

       -- do a check here for whether we need a ladder based on overall height at this point
       -- log:debug('%s checking if mining ladder should be built at %s', entity, block)
       if mining_zone_component:should_have_ladders() and mining_zone_component:should_build_ladder_at(block) then
           local normal = build_util.rotation_to_normal(radiant.math.quantize(radiant.entities.get_facing(entity), 90) +
                                                            180)
           mining_zone_component:create_ladder_handle(block, normal)
       end

       return true
   end
   -- [end copy da]
MTC_COPY.ms, MTC_COPY.mz, MTC_COPY.da = ace_ms_roll_loot, ace_mz_mine_point, ace_da_mine_block
end
do   -- ace_loot_table.lua: logger 'loot_table'
local log
function MTC_COPY.set_loot_log(l) log = l end
   -- [mining_tostring_cut copy lt = ace_loot_table.lua:232-358]
   local function ace_lt_roll_loot(self, inc_recursive_uri_storage)
       local uris = {}
       local spawns = {}
       local uris_interim = {}

       for i, entry in pairs(self._entries) do
           if entry.num_rolls > 0 then
               for i = 1, entry.num_rolls do
                   if entry.roll_type == 'each_of' then
                       for entryname, entryvalue in pairs(entry.items) do
                           local uri = {}
                           uri = {
                               item_uri = entryvalue.item_uri,
                               item_type = entryvalue.item_type,
                               num_rolls = entryvalue.num_rolls,
                               quality_fn = entryvalue.quality_fn,
                               options = entryvalue.options
                           }

                           if uri and uri.item_uri ~= '' and uri.num_rolls > 0 then
                               -- this should be where we use num_rolls to add multiple of the same thing
                               uris_interim[uri] = (uris_interim[uri] or 0) + uri.num_rolls
                           end
                       end

                   elseif entry.roll_type == 'some_of' then
                       -- Changing this to 'choose_random_entry' breaks what 'uris' is supposed to be, must fix later
                       local uri = {}
                       local inc_item = entry.items:choose_random()
                       if inc_item then
                           uri = {
                               item_uri = inc_item.item_uri,
                               item_type = inc_item.item_type,
                               num_rolls = inc_item.num_rolls,
                               quality_fn = inc_item.quality_fn,
                               options = inc_item.options
                           }

                           if uri and uri.item_uri ~= '' and uri.num_rolls > 0 then
                               -- this should be where we use num_rolls to add multiple of the same thing
                               uris_interim[uri] = (uris_interim[uri] or 0) + uri.num_rolls
                           end
                       end
                   end
               end
           end
       end

       -- Need to verify that there are no 'bag' type item entries.
       -- If there are, wipe the tables, and recursively load the function with the new .json
       -- while keeping the old information to add them together at the end.
       for key, value in pairs(uris_interim) do
           if key.item_type == 'item' then
               -- if it is an 'item', then just save out the uri in uris - this cleans uris back to what it should be.
               -- this 'for loop' accounts for multiple of the same key.item_uri

               local item = uris[key.item_uri]
               if not item then
                   item = {}
                   uris[key.item_uri] = item
               end

               -- roll the quality for each item
               for i = 1, value do
                   local quality = key.quality_fn()
                   item[quality] = (item[quality] or 0) + 1
               end

           elseif key.item_type == 'spawn' then
               spawns[#spawns + 1] = {
                   uri = key.item_uri,
                   options = radiant.deep_copy(key.options)
               }

           elseif key.item_type == 'bag' then
               local bool_is_not_looping = true
               local recursive_uri_storage = {}

               -- If it is a 'bag', then call roll_loot on the passed in uri (non-uris are not allowed)
               -- Store any entry which we receive and decide to go into, and compare versus any entry which we are thinking of going into.
               -- If we find a match, cancel our dive.
               if inc_recursive_uri_storage then
                   -- check every entry into the previous storage
                   for keycheck, valuecheck in pairs(inc_recursive_uri_storage) do
                       -- if the current entry is the same as any previous entries
                       if key.item_uri == keycheck.item_uri then
                           -- then skip everything else, ignore this loot call, and throw an error
                           bool_is_not_looping = false
                       end
                   end

                   -- otherwise we haven't seen this loot bag before and we should continue searching for items.
                   -- so restore the previous storage
                   recursive_uri_storage = inc_recursive_uri_storage
               end

               if bool_is_not_looping then
                   recursive_uri_storage[key] = value
                   local recursive_uris = nil
                   -- roll the quality for the bag first to pass in as an override (minimum)
                   local bag = LootTable(radiant.deep_copy(radiant.resources.load_json(key.item_uri, true)),
                       key.quality_fn(), self._filter_script, self._filter_args)
                   recursive_uris = bag:roll_loot(recursive_uri_storage)

                   -- add the recursive_uris found back into the rest of the uris found.
                   for recursive_key, recursive_value in pairs(recursive_uris) do

                       local item = uris[recursive_key]
                       if not item then
                           item = {}
                           uris[recursive_key] = item
                       end

                       for quality, quantity in pairs(recursive_value) do
                           -- the quality was already rolled, these are end-result items
                           item[quality] = (item[quality] or 0) + quantity
                       end
                   end
               else
                   log:error('detected endless loop with recursive_uri_storage: %s', recursive_uri_storage)
               end
           end
       end

       if mtc_ace_line(2) then log:detail('rolled loot table: %s | %s', radiant.util.table_tostring(uris), radiant.util.table_tostring(spawns)) else mtc_skipped(2, uris, spawns) end
       return uris, spawns
   end
   -- [end copy lt]
MTC_COPY.lt = ace_lt_roll_loot
end

-- a logger the same as ACE's file-level radiant.log.create_logger(sub): ACE's category, no prefix / entity, that
-- category's level (made here, its own category would be this mod's; see PATCH 53)
local function mtc_ace_logger(sub)
   local lg = radiant.log.create_logger(sub)
   if type(lg) ~= 'table' or type(lg.set_log_level) ~= 'function' or type(lg.write) ~= 'function' then
      return nil
   end
   lg._category = 'stonehearth_ace.' .. sub
   lg._prefix = nil
   lg._entity = nil
   lg._log_level = radiant.log.get_log_level(lg._category)
   lg:set_log_level(lg._log_level)
   return lg
end

local function fix_mining_tostring_cut()
   local mode = switch('stonehearth_expanded_mining_tostring_cut', 0, nil, upto(0, 2))
   if mode == 0 then
      return 'off (on: mods.stonehearth.stonehearth_expanded_mining_tostring_cut = 1, 2 = verify; off until its in-game verify run)'
   end
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   local L = radiant.log
   local util = radiant.util
   if type(L) ~= 'table' or type(L.create_logger) ~= 'function' or type(L.get_log_level) ~= 'function'
         or type(L.is_enabled) ~= 'function' or L.DETAIL ~= 8 or L.DEBUG ~= 7 then
      return "radiant.log is not stock's"
   end
   if type(util) ~= 'table' or not same_span(util.table_tostring, MTC_TTS_FILE, 288, 395) then
      return "radiant.util.table_tostring is not stock's (" .. MTC_TTS_FILE .. ':288-395)'
   end
   local mining_log, loot_log = mtc_ace_logger('mining'), mtc_ace_logger('loot_table')
   if mining_log == nil or loot_log == nil then
      return "could not make ACE's mining / loot_table loggers (radiant.log is not stock's)"
   end
   local function req(path)
      local ok, m = pcall(radiant.mods.require, path)
      if ok and type(m) == 'table' then return m end
      return nil
   end
   local MS = req('stonehearth.services.server.mining.mining_service')
   local LT = req('stonehearth.lib.loot_table.loot_table')
   local MZ = req('stonehearth.components.mining_zone.mining_zone_component')
   local DA = req('stonehearth.ai.actions.mining.dig_adjacent_action')
   local LL = req('stonehearth.lib.landmark.landmark_lib')
   local BU = req('stonehearth.lib.build_util')
   local csg = _radiant and _radiant.csg
   -- each function separately: only ACE 0.9.6.22b / c's (the four files are the same in both)
   local targets = {
      { key = 'ms', cls = MS, field = 'roll_loot', file = MTC_MS_FILE, first = 11, last = 25, ok = true },
      { key = 'lt', cls = LT, field = 'roll_loot', file = MTC_LT_FILE, first = 232, last = 358, ok = true },
      { key = 'mz', cls = MZ, field = 'mine_point', file = MTC_MZ_FILE, first = 324, last = 384,
        ok = LL ~= nil and csg ~= nil and csg.Point3 ~= nil and csg.Cube3 ~= nil and csg.Region3 ~= nil },
      { key = 'da', cls = DA, field = '_mine_block', file = MTC_DA_FILE, first = 33, last = 91, ok = BU ~= nil },
   }
   local todo, skipped = {}, {}
   for _, t in ipairs(targets) do
      if t.cls ~= nil and t.ok and same_span(t.cls[t.field], t.file, t.first, t.last) then
         todo[#todo + 1] = t
      else
         skipped[#skipped + 1] = string.format('%s (%s:%d-%d)', t.field, t.file, t.first, t.last)
      end
   end
   if #todo == 0 then
      return 'none of the four functions is ACE 0.9.6.22\'s: ' .. table.concat(skipped, ', ')
   end
   -- ACE's file-level values for the copies
   Point3, Cube3, Region3 = csg and csg.Point3, csg and csg.Cube3, csg and csg.Region3
   landmark_lib, build_util, LootTable = LL, BU, LT
   MTC_COPY.set_mining_log(mining_log)
   MTC_COPY.set_loot_log(loot_log)
   for site = 1, 5 do
      MTC_LEVEL[site] = L[MTC_LEVEL_NAME[site]]
      MTC_WRITE[site] = L.is_enabled(MTC_CATEGORY[site], MTC_LEVEL[site]) == true
   end
   mtc_tts_stock = util.table_tostring
   mtc_verify = mode == 2
   MTC.mode = mode
   mtc_ran = first_run('mining_tostring_cut')
   mtc_report = every_minute('mining_tostring_cut', function()
      return string.format('%d loot pretty-prints skipped (service roll %d, loot table %d, landmark %d, mined point %d, mined block %d), %d lines run as ACE\'s%s',
            MTC.skipped, MTC.sites[1], MTC.sites[2], MTC.sites[3], MTC.sites[4], MTC.sites[5], MTC.written,
            mtc_verify and string.format('; verify: %d pretty-prints made anyway, %d raised, %d level changes', MTC.evaluated,
                  MTC.raised, MTC.level_changed) or '')
   end)
   local names = {}
   for _, t in ipairs(todo) do
      t.cls[t.field] = MTC_COPY[t.key]
      MTC.patched[t.key] = true
      names[#names + 1] = t.field .. ' (' .. t.file:match('[^/]+$') .. ')'
   end
   local inst = rawget(stonehearth, 'mining')
   local unseen = MTC.patched.ms and inst ~= nil and inst.roll_loot ~= MTC_COPY.ms
   local written = {}
   for site = 1, 5 do
      if MTC_WRITE[site] then written[#written + 1] = tostring(site) end
   end
   mod_log('mining_tostring_cut: on (' .. table.concat(names, ', ') .. ': loot pretty-prints only for log lines that are written'
         .. (#written > 0 and ('; lines written at this log level: ' .. table.concat(written, ', ')) or '')
         .. (#skipped > 0 and ('; left as they are: ' .. table.concat(skipped, ', ')) or '')
         .. (unseen and '; the mining service instance does not see the class function' or '')
         .. (mtc_verify and '; VERIFY: skipped pretty-prints made anyway' or '') .. ')')
end
return fix_mining_tostring_cut
end)()

-- PATCH 200 (GAMEPLAY: new behaviour, the user's request 2026-12-05; on by default, off: mods.stonehearth.
-- stonehearth_expanded_egg_hunt_ladders = 0; the play test decides) ------------------------------------------------------
-- ACE's Firstbloom egg hunt (services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua) hides
-- its eggs around the town: near a hearthling, near the landing spot, or anywhere in the territory's bounds on top of the
-- terrain (_create_egg). The player finds an egg and orders it collected (its "Collect egg" command; a hidden egg is
-- revealed first, which makes a plain egg). ACE's TransformComponent (components/transform/transform_component.lua) then
-- keeps a town task for it (_create_transform_tasks 141-168, the same text in 0.9.6.21b-0.9.6.22c) that a hearthling
-- takes: walk to the egg (goto_entity), collect it: the egg is destroyed (kill_entity) and the hunt counts it; nothing
-- goes into storage. An egg on a cliff top, a ledge, a roof or at the bottom of a pit that nobody can walk to is never
-- taken: the task waits without a word until the hunt ends, which destroys the egg uncounted.
-- The order is the only trigger (the user, 2026-12-05: no ladder before the egg was found and ordered collected): an
-- egg is looked at only when it has ACE's Collect request (transform data with the egg-hunt transform_script AND a
-- request_action: the plain hunt_egg; the hidden containers basket / sack / urn / bark / buried / leaves / mug /
-- planter_pot / stone have only the Reveal command, no request_action, and are never looked at, revealed or not) and
-- the player ordered it (is_transformable() is that player; auto_request is false for hunt eggs). Nothing else adds an
-- egg: no scan of the world, no reachability question about an egg that is not ordered. A cancelled order drops the
-- egg's record at once (its strikes with it; a ladder it has is released at the next check), so a new order starts
-- again from zero strikes.
-- Ours, a mining-style ladder for such an egg. Wanted: its collection is ordered (_create_transform_tasks left a task,
-- is_transformable() is the player). Unreachable: the AI's own reachability answer, the question stock's
-- check_if_reachable / wait_until_reachable ask, _radiant.sim.topology.are_connected(hearthling, egg), is "no" for every
-- hearthling of that player in the world, on two checks in a row (5 game minutes apart). Then ONE ladder is requested
-- from the stock ladder manager (stonehearth.build:request_ladder_to, category 'common' as an item placement ladder: any
-- worker builds it) at the nearest spot from the egg (a walk over the egg's own ground, at most 400 cells and 20 blocks
-- out) where a ladder joins it to ground some hearthling can reach: a drop at an edge (the ladder stands below and
-- climbs to one below the edge, as stock's pick-up ladder: cell - 1 + normal), or a wall (a pit: the ladder climbs to
-- one below the rim). None when the egg is on an unfinished building or scaffolding, the foot would stand in water or on
-- ground nobody reaches, the ladder would be over 32 rungs, or the egg is within reach from the ground below its own edge
-- (lower than stock's minimum ladder height for it, as the pick-up ladder); such an egg is looked at again an hour later.
-- At most 3 egg ladders at once per player, one per egg (a second only if the first one vanished). An egg that has an
-- owner other than the player gets none.
-- The request is released when the egg is gone (collected, or the hunt ended) or its collection is cancelled, once no
-- hearthling of that player stands on the egg's ground or on the ladder (at most 4 game hours of waiting), so nobody is
-- left up there; the ladder then comes down as any released ladder (workers take it down from the bottom).
-- Saves: the request is the stock ladder manager's own (a ladder_builder destructor, saved with it), tagged in its _sv
-- with the egg's id; ours keeps nothing else. A load adopts a tagged request whose egg is still wanted and releases the
-- others (egg gone, not wanted, a second one for the same egg); with the switch off, or when the fix stands down, every
-- tagged request is released at the load, so no egg ladder stays behind.
-- PATCH 200 lives in a function of its own (the main chunk is close to its 200 locals).
LATE_FIXES.egg_hunt_ladders = (function()
local EL_FILE = 'stonehearth_ace/components/transform/transform_component.lua'
local EL_SCRIPT = 'stonehearth_ace:scripts:transform:firstbloom:egg_hunt'
local EL_TAG = '_stonehearth_expanded_egg_ladder'     -- key in the request's _sv (a leading _: not sent to the client)
local EL_REASON = 'stonehearth_expanded_ace egg ladders'
local CHECK_EVERY = '5m'       -- game time between two checks
local STRIKES = 2              -- "nobody can reach it" answers in a row before a ladder is requested
local MAX_LADDERS = 3          -- egg ladders standing at once per player
local MAX_PER_EGG = 2          -- ladders one egg gets in all (the second only after the first vanished)
local MAX_RUNGS = 32
local SEARCH_CELLS = 400       -- cells of the egg's ground walked at most
local SEARCH_RADIUS = 20       -- blocks from the egg, across
local SEARCH_DY = 12           -- blocks up or down
local SEARCH_QUERIES = 6000    -- terrain questions per search at most
local RETRY = 12               -- checks before an egg without a ladder spot is looked at again (an hour)
local RELEASE_WAIT = 48        -- checks a release waits while somebody is up there (4 hours)
local Point3, Cube3, DIRS                                          -- set when the fix applies (not at file load:
                                                                   -- the offline tests load this file without _radiant)
local build_util                                                   -- stock's, set when the fix applies
local ran = first_run('egg_hunt_ladders')

-- eggs: the wanted eggs by id ({ egg, id, player, strikes, wait, count, handle, box }); out: requests waiting for their
-- release (egg gone / not wanted), { id, player, handle, box, waited, why }
local S = { eggs = {}, out = {}, n = { wanted = 0, asked = 0, adopted = 0, released = 0, no_spot = 0, capped = 0 } }
stonehearth_expanded_ace._egg_ladders = S                            -- (offline test)

local function valid(e)
   return e ~= nil and e:is_valid()
end

local function wanted(egg)   -- the player who ordered this egg collected, or nil
   local tc = egg:get_component('stonehearth_ace:transform')
   local p = tc and tc:is_transformable()
   if type(p) == 'string' and p ~= '' then
      return p
   end
   return nil
end

local function each_citizen(player, fn)   -- fn(citizen, its grid location) for each one in the world; true stops
   local okp, pop = pcall(stonehearth.population.get_population, stonehearth.population, player)
   local cits = okp and pop and pop:get_citizens()
   if not cits then
      return
   end
   local iter, st, k
   if type(cits.each) == 'function' then
      iter, st, k = cits:each()
   else
      iter, st, k = pairs(cits)
   end
   for _, c in iter, st, k do
      if valid(c) then
         local loc = radiant.entities.get_world_grid_location(c)
         if loc and fn(c, loc) then
            return
         end
      end
   end
end

-- true: some hearthling of the player can reach target (an entity or a point); false: none can; nil: no answer (none in
-- the world, or every call threw).
-- Stock's own question (ai/actions/check_if_reachable.lua:13); its "no" is a definite answer, its "yes" may be an area
-- not coloured yet.
local function reached(player, target)
   local answered, yes = false, false               -- (a call that throws is no answer: never a "no")
   local topo = _radiant.sim.topology
   each_citizen(player, function(c)
      local ok, r = pcall(topo.are_connected, c, target)
      if ok then
         answered = true
         if r then
            yes = true
            return true
         end
      end
   end)
   if yes then
      return true
   end
   if answered then
      return false
   end
   return nil
end

local function on_building_site(loc)   -- the egg stands in or on scaffolding, a fabricator or an unfinished building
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

local function key(p)
   return p.x .. ',' .. p.y .. ',' .. p.z
end

-- The nearest ladder spot from the egg: { climb_to, normal, base, rungs, kind, box }, or nil and why ('reach': within
-- reach from the ground below its own edge; 'none'; 'budget'). The walk over the egg's ground steps as a hearthling does
-- (to a standable cell on the same level, one up or one down); the spots of the first three walk steps after the
-- nearest one compete on walk steps + rungs. box: the cells walked (the egg's ground near the egg) and the ladder's
-- column, for the release's "nobody up there" check.
local function find_spot(player, egg, loc)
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
   local function town_side(p)   -- standable, dry, and some hearthling of the player can reach it
      local k = key(p)
      if town[k] == nil then
         town[k] = standable(p) and not wet(p) and reached(player, p) == true
      end
      return town[k]
   end
   local okm, egg_min = pcall(build_util.get_min_ladder_height, egg)
   egg_min = okm and type(egg_min) == 'number' and egg_min or 0
   local seen = { [key(loc)] = true }
   local queue, head = { { p = loc, d = 0 } }, 1
   local box = { x0 = loc.x, x1 = loc.x, y0 = loc.y, y1 = loc.y, z0 = loc.z, z1 = loc.z }
   local best, stop_at
   local function offer(climb_to, normal, base, rungs, depth, kind)
      local cost = depth + rungs
      if not best or cost < best.cost then
         best = { climb_to = climb_to, normal = normal, base = base, rungs = rungs, cost = cost, kind = kind }
      end
      stop_at = stop_at or depth + 3
   end
   local function walk(q, d)
      local k = key(q)
      if not seen[k] and #queue < SEARCH_CELLS and math.abs(q.x - loc.x) <= SEARCH_RADIUS
            and math.abs(q.z - loc.z) <= SEARCH_RADIUS and math.abs(q.y - loc.y) <= SEARCH_DY then
         seen[k] = true
         queue[#queue + 1] = { p = q, d = d }
      end
   end
   while head <= #queue and queries < SEARCH_QUERIES do
      local cur = queue[head]
      head = head + 1
      if stop_at and cur.d > stop_at then
         break
      end
      local p = cur.p
      box.x0, box.x1 = math.min(box.x0, p.x), math.max(box.x1, p.x)
      box.y0, box.y1 = math.min(box.y0, p.y), math.max(box.y1, p.y)
      box.z0, box.z1 = math.min(box.z0, p.z), math.max(box.z1, p.z)
      for _, dir in ipairs(DIRS) do
         local side = p + dir
         if not blocked(side) then
            -- open beside p: a drop there takes a ladder below the edge, up to one below `side` (stock's pick-up ladder,
            -- entity_forms_component.lua:467: location - unit_y + normal); its top rung is one step below p
            local climb_to = side - up
            local base = ladder_base(climb_to)
            local rungs = base and climb_to.y - base.y + 1 or 0
            if rungs >= 2 and rungs <= MAX_RUNGS and town_side(base) then
               if cur.d == 0 and rungs < egg_min then
                  return nil, 'reach'                                 -- reached from the ground there (as no pick-up ladder)
               end
               offer(climb_to, dir, base, rungs, cur.d, 'edge')
            end
            if standable(side) then
               walk(side, cur.d + 1)
            elseif standable(side - up) then
               walk(side - up, cur.d + 1)                             -- a step down
            end
         elseif standable(side + up) then
            walk(side + up, cur.d + 1)                                -- a step up
         else
            -- a wall beside p: a ladder on p's own column, up to one below the first standable cell on top of the wall
            local top
            for dy = 2, MAX_RUNGS do
               local c = Point3(side.x, p.y + dy, side.z)
               if not blocked(c) then
                  if standable(c) then
                     top = c
                  end
                  break
               end
            end
            if top and town_side(top) then
               local climb_to = Point3(p.x, top.y - 1, p.z)
               local base = ladder_base(climb_to)
               if base and base.y == p.y then
                  offer(climb_to, Point3(-dir.x, 0, -dir.z), base, top.y - p.y, cur.d, 'wall')
               end
            end
         end
      end
   end
   if not best then
      return nil, queries >= SEARCH_QUERIES and 'budget' or 'none'
   end
   box.lx, box.lz, box.ly0, box.ly1 = best.climb_to.x, best.climb_to.z, best.base.y, best.climb_to.y
   best.box = box
   return best
end

-- our tagged requests in the stock ladder manager (ladder_manager.lua _sv.ladder_builders, ladder_builder.lua
-- _sv.ladder_handles): { { handle, tag } }
local function saved_requests()
   local out = {}
   local ok, err = pcall(function()
      local lm = stonehearth.build._sv.ladder_manager
      for _, b in pairs(lm._sv.ladder_builders) do
         local hs = b._sv and b._sv.ladder_handles
         if type(hs) == 'table' then
            for _, h in ipairs(hs) do
               local t = h._sv and h._sv[EL_TAG]
               if type(t) == 'table' then
                  out[#out + 1] = { handle = h, tag = t }
               end
            end
         end
      end
   end)
   return out
end

local function alive(h)   -- the request still holds a ladder (ladder_builder_destructor.lua is_valid, get_builder)
   local ok, r = pcall(function()
      if not h:is_valid() then
         return false
      end
      local b = h:get_builder()
      local l = b and b:get_ladder()
      return l ~= nil and l:is_valid()
   end)
   return ok and r == true
end

local function release(rec, why)
   local h = rec.handle
   rec.handle = nil
   if h then
      local ok, err = pcall(h.destroy, h)                            -- the builder takes the ladder down once no request is left
      S.n.released = S.n.released + 1
      log(string.format('egg_hunt_ladders: released the ladder of egg %s (%s)%s', tostring(rec.id), tostring(why),
            ok and '' or ('; error: ' .. tostring(err))))
   end
end

local function up_there(rec)   -- a hearthling of the player on the egg's ground (the cells walked) or on the ladder
   local b = rec.box
   if type(b) ~= 'table' or not b.x0 then
      return false
   end
   local found = false
   each_citizen(rec.player, function(_, p)
      if (p.x >= b.x0 - 1 and p.x <= b.x1 + 1 and p.z >= b.z0 - 1 and p.z <= b.z1 + 1 and p.y >= b.y0 - 1 and p.y <= b.y1 + 2)
            or (p.x == b.lx and p.z == b.lz and p.y >= b.ly0 and p.y <= b.ly1 + 1) then
         found = true
         return true
      end
   end)
   return found
end

local function ladders_of(player)
   local c = 0
   for _, r in pairs(S.eggs) do
      if r.handle and r.player == player then
         c = c + 1
      end
   end
   for _, r in ipairs(S.out) do
      if r.handle and r.player == player then
         c = c + 1
      end
   end
   return c
end

local function tell(rec, text)   -- once per egg and text
   if rec.told ~= text then
      rec.told = text
      log(string.format('egg_hunt_ladders: no hearthling of %s can reach egg %s; no ladder: %s', tostring(rec.player), tostring(rec.id), text))
   end
end

local function ask(rec, spot, loc)
   for _, s in ipairs(saved_requests()) do                           -- one of ours for this egg is there already
      if s.tag.egg == rec.id and alive(s.handle) then
         rec.handle, rec.box = s.handle, s.tag.box
         return
      end
   end
   local ok, h = pcall(stonehearth.build.request_ladder_to, stonehearth.build, rec.player, spot.climb_to, spot.normal, { category = 'common' })
   local okb, builder = false, nil
   if ok and h then
      okb, builder = pcall(h.get_builder, h)
   end
   if not okb or not builder then
      if ok and h then
         pcall(h.destroy, h)                                          -- the stock manager's empty request (no ladder there)
      end
      tell(rec, 'the ladder manager took no ladder to ' .. tostring(spot.climb_to) .. (ok and '' or (': ' .. tostring(h))))
      rec.wait = RETRY
      return
   end
   h._sv[EL_TAG] = { egg = rec.id, player = rec.player, box = spot.box }
   if h.__saved_variables then
      h.__saved_variables:mark_changed()
   end
   rec.handle, rec.box, rec.count, rec.told = h, spot.box, rec.count + 1, nil
   S.n.asked = S.n.asked + 1
   log(string.format('egg_hunt_ladders: no hearthling of %s can reach egg %s at %s; ladder requested up to %s (foot %s, %d rungs, %s)',
         rec.player, tostring(rec.id), tostring(loc), tostring(spot.climb_to), tostring(spot.base), spot.rungs, spot.kind))
end

local function to_release(rec, why)
   S.eggs[rec.id] = nil
   if rec.handle then
      rec.why, rec.waited = why, 0
      S.out[#S.out + 1] = rec
   end
end

local function check(rec)
   local egg = rec.egg
   if not valid(egg) then
      return to_release(rec, 'the egg is gone: collected, or the hunt ended')
   end
   local player = wanted(egg)
   if not player then
      return to_release(rec, 'its collection was cancelled')
   end
   rec.player = player
   if rec.handle then
      if not alive(rec.handle) then
         rec.handle, rec.strikes = nil, 0
         log('egg_hunt_ladders: the ladder of egg ' .. tostring(rec.id) .. ' is gone (taken down or destroyed)')
      end
      return
   end
   if rec.wait > 0 then
      rec.wait = rec.wait - 1
      return
   end
   local loc = radiant.entities.get_world_grid_location(egg)
   if not loc then
      return
   end
   if reached(player, egg) ~= false then
      rec.strikes = 0
      return
   end
   rec.strikes = rec.strikes + 1
   if rec.strikes < STRIKES then
      return
   end
   if rec.count >= MAX_PER_EGG then
      rec.wait = RETRY
      return tell(rec, 'it had ' .. MAX_PER_EGG .. ' ladders already')
   end
   if on_building_site(loc) then
      rec.wait = RETRY
      return tell(rec, 'it is on an unfinished building or scaffolding')
   end
   if ladders_of(player) >= MAX_LADDERS then
      S.n.capped = S.n.capped + 1
      return tell(rec, MAX_LADDERS .. ' egg ladders stand already (it gets one when one of them comes down)')
   end
   local spot, why = find_spot(player, egg, loc)
   if not spot then
      S.n.no_spot = S.n.no_spot + 1
      rec.wait = RETRY
      return tell(rec, why == 'reach' and 'it is within reach from the ground below its edge'
            or ('no ladder spot within ' .. SEARCH_RADIUS .. ' blocks (' .. tostring(why) .. ')'))
   end
   ask(rec, spot, loc)
end

local function tick()
   for _, rec in pairs(S.eggs) do                                    -- (check only clears entries: allowed in pairs)
      local ok, err = pcall(check, rec)
      if not ok then
         S.errors = (S.errors or 0) + 1
         if S.errors <= 3 then
            log('egg_hunt_ladders: check of egg ' .. tostring(rec.id) .. ' failed: ' .. tostring(err))
         end
      end
   end
   for i = #S.out, 1, -1 do
      local rec = S.out[i]
      rec.waited = rec.waited + 1
      if not alive(rec.handle) then
         table.remove(S.out, i)
         rec.handle = nil
      elseif not up_there(rec) then
         table.remove(S.out, i)
         release(rec, rec.why)
      elseif rec.waited > RELEASE_WAIT then
         table.remove(S.out, i)
         release(rec, tostring(rec.why) .. '; somebody still stood up there after 4 game hours')
      end
   end
   if next(S.eggs) == nil and #S.out == 0 and S.timer then
      S.timer:destroy()
      S.timer = nil
   end
end
local function guarded_tick()
   local ok, err = pcall(tick)
   if not ok then
      S.errors = (S.errors or 0) + 1
      if S.errors <= 3 then
         log('egg_hunt_ladders: check failed: ' .. tostring(err))
      end
   end
end
S._tick = guarded_tick                                               -- (offline test)

local function start()   -- the checks run (every 5 game minutes) while an egg is wanted or a release waits
   if S.timer or S.pending then
      return
   end
   local function arm()
      S.pending = nil
      if not S.timer then
         local ok, t = pcall(stonehearth.calendar.set_interval, stonehearth.calendar, EL_REASON, CHECK_EVERY, guarded_tick)
         if ok and t then
            S.timer = t
         else
            log('egg_hunt_ladders: no check timer: ' .. tostring(t))
         end
      end
   end
   local ok, h = pcall(radiant.on_game_loop_once, EL_REASON, arm)   -- (not inside a load's activation)
   if ok then
      S.pending = S.timer == nil and (h or true) or nil
   else
      arm()
   end
end

local function note_egg(tc)   -- after ACE's _create_transform_tasks: a hunt egg wanted, or not any more
   local egg = tc._entity
   if not valid(egg) then
      return
   end
   local data = tc:get_transform_options()
   if type(data) ~= 'table' or data.transform_script ~= EL_SCRIPT or not data.request_action then
      return
   end
   local id = egg:get_id()
   local player = wanted(egg)
   local rec = S.eggs[id]
   if player then
      local owner = egg:get_player_id()
      if owner ~= nil and owner ~= '' and owner ~= player then
         return                                                       -- another player's egg
      end
      if not rec then
         rec = { egg = egg, id = id, player = player, strikes = 0, wait = 0, count = 0 }
         for i = #S.out, 1, -1 do                                     -- ordered again before its ladder came down
            local o = S.out[i]
            if o.id == id and o.handle then
               table.remove(S.out, i)
               rec.handle, rec.box, rec.count = o.handle, o.box, 1
            end
         end
         S.eggs[id] = rec
         S.n.wanted = S.n.wanted + 1
         ran()
      end
      start()
   elseif rec then                                                    -- the order was cancelled
      rec.strikes = 0
      if rec.handle then
         start()                                                      -- the next check releases its ladder
      else
         S.eggs[id] = nil                                             -- no ladder: nothing left to do for it
      end
   end
end

local function adopt_saved()   -- at a load: our saved requests; a wanted egg keeps its own, the others are released
   local kept, freed = 0, 0
   for _, s in ipairs(saved_requests()) do
      local t = s.tag
      local okg, egg = pcall(radiant.entities.get_entity, t.egg)
      egg = okg and egg or nil
      local player = egg and valid(egg) and wanted(egg)
      local rec = S.eggs[t.egg]
      if player and alive(s.handle) and not (rec and rec.handle) then
         if not rec then
            rec = { egg = egg, id = t.egg, strikes = 0, wait = 0, count = 0 }
            S.eggs[t.egg] = rec
         end
         rec.player, rec.handle, rec.box, rec.count = player, s.handle, t.box, math.max(rec.count, 1)
         kept = kept + 1
      else
         S.out[#S.out + 1] = { id = t.egg, player = t.player, handle = s.handle, box = t.box, waited = 0,
                               why = (player and 'a second saved request for this egg' or 'saved; its egg is gone or not wanted any more') }
         freed = freed + 1
      end
   end
   S.n.adopted = S.n.adopted + kept
   if kept + freed > 0 then
      log(string.format('egg_hunt_ladders: the loaded game holds %d egg ladder request(s): %d kept for their eggs, %d to be released', kept + freed, kept, freed))
      start()
   end
end
S._adopt = adopt_saved                                               -- (offline test)

local function release_saved_at_load(why)   -- the fix does not run: every saved request of ours is released at the load
   radiant.events.listen_once(radiant, 'radiant:game_loaded', function()
         local list = saved_requests()
         for _, s in ipairs(list) do
            pcall(s.handle.destroy, s.handle)
         end
         if #list > 0 then
            log(string.format('egg_hunt_ladders: released %d egg ladder request(s) saved by an earlier session (%s)', #list, why))
         end
      end)
end

local function fix_egg_hunt_ladders()
   if not opted_in('stonehearth_expanded_egg_hunt_ladders', 1) then
      pcall(release_saved_at_load, 'egg_hunt_ladders is switched off')
      return 'off (mods.stonehearth.stonehearth_expanded_egg_hunt_ladders = 0; default 1)'
   end
   local okr, TC = pcall(radiant.mods.require, 'stonehearth_ace.components.transform.transform_component')
   if not okr or type(TC) ~= 'table' or not same_span(TC._create_transform_tasks, EL_FILE, 141, 168) then
      pcall(release_saved_at_load, 'egg_hunt_ladders stood down')
      return 'TransformComponent._create_transform_tasks is not ACE 0.9.6.21b-0.9.6.22c\'s (' .. EL_FILE .. ':141-168)'
   end
   local okb, BU = pcall(radiant.mods.require, 'stonehearth.lib.build_util')
   local topo = _radiant.sim and _radiant.sim.topology
   if not okb or type(BU) ~= 'table' or type(BU.get_ladder_base) ~= 'function' or type(BU.get_min_ladder_height) ~= 'function'
         or not topo or not topo.are_connected then
      pcall(release_saved_at_load, 'egg_hunt_ladders stood down')
      return 'build_util.get_ladder_base / get_min_ladder_height or _radiant.sim.topology.are_connected not found'
   end
   build_util = BU
   Point3, Cube3 = _radiant.csg.Point3, _radiant.csg.Cube3
   DIRS = { Point3(1, 0, 0), Point3(-1, 0, 0), Point3(0, 0, 1), Point3(0, 0, -1) }
   local inner = TC._create_transform_tasks
   TC._create_transform_tasks = function(self, ...)
      local r = inner(self, ...)                                      -- ACE's, unchanged
      local ok, err = pcall(note_egg, self)
      if not ok and not S.told_error then
         S.told_error = true
         log('egg_hunt_ladders: egg check failed: ' .. tostring(err))
      end
      return r
   end
   radiant.events.listen_once(radiant, 'radiant:game_loaded', function()
         local ok, err = pcall(adopt_saved)
         if not ok then
            log('egg_hunt_ladders: saved requests not read: ' .. tostring(err))
         end
      end)
   log('egg_hunt_ladders: on (an egg ordered collected that no hearthling can reach gets one ladder, as mining does; '
         .. MAX_LADDERS .. ' at most at once; released once the egg is gone and nobody is up there)')
end
return fix_egg_hunt_ladders
end)()

-- AOC 0.99.2 comparison, bug-only candidates (aoc0992-fixes, 2026-12-05; docs\aoc_0992_compare.md Q3 / Q4). Each bug was
-- re-read in the Workshop ACE 0.9.6.22c files (0.9.6.21b-0.9.6.22b where a block says so); our own code, AOC's was read
-- only to see which bug it names. On by default (197: OFF, it changes where the eggs land); each one is off with
-- mods.stonehearth.stonehearth_expanded_<name> = 0. AOC: each stands down only when AOC's own fix holds the function;
-- AOC skips all of these today because patches of ours hold a function its fix pins (PATCH 4, 5, 6, 99, 100), or (191,
-- 192) applies its own around ACE's function, which these blocks then find in the slot.

-- PATCH 191 (load; on unless mods.stonehearth.stonehearth_expanded_roots_release_after_load = 0; AOC 0.99.2 list V-1419) ---------
-- ACE's RootsScript:start (data/combat/summon_scripts/roots/roots.lua:7-35; the young ent's and the Candledark pumpling
-- boss's root summons) gives each target its root buff (speed 0) and frees it with a plain calendar timer (45m+5m for
-- 100 max health, less for more). A save keeps the buff (persistent, 1h / 3h of its own) but not that timer: after a load
-- the target stays rooted until the buff's own end. Now start is ACE's text with one addition: after ACE's timer is set,
-- the buff's own (saved) end is moved to 1 game second after that timer's time, unless it ends earlier anyway (an earlier
-- root of the same target, or its own duration). Without a load ACE's timer still frees the target first, as before;
-- after a load the buff ends by itself at the drawn time. The duration roll is ACE's call, unchanged. The same start in
-- ACE 0.9.6.21b-0.9.6.22c; the buff's end is moved with ACE's own Buff:_create_timer (ace_buff.lua 219-254 / 221-256).
do   -- PATCH 191: its locals stay in this block (the main chunk may hold at most 200 locals)
local ROOTS_ACE_FILE = 'stonehearth_ace/data/combat/summon_scripts/roots/roots.lua'
local BUFF_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_buff.lua'
local RELEASE_MARGIN_S = 1                                            -- game seconds after ACE's own release timer

local function fix_roots_release_after_load()
   if not opted_in('stonehearth_expanded_roots_release_after_load', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_roots_release_after_load = 0; default 1)'
   end
   local RS = load_action({ 'stonehearth_ace:summon_scripts:roots', ROOTS_ACE_FILE })
   if type(RS) ~= 'table' then
      return 'RootsScript not found'
   end
   if aoc_holds(RS.start, 'v1419_rootsrelease.lua') then
      return 'AOC\'s V-1419 fix holds RootsScript:start (aoc/patches/v1419_rootsrelease.lua)'
   end
   if not same_span(RS.start, ROOTS_ACE_FILE, 7, 35) then
      return 'RootsScript:start is not the ACE 0.9.6.21b-0.9.6.22c one (' .. ROOTS_ACE_FILE .. ':7-35)'
   end
   local okb, Buff = pcall(radiant.mods.require, 'stonehearth.components.buffs.buff')
   if not okb or type(Buff) ~= 'table' or not same_span(Buff._create_timer, BUFF_ACE_FILE, 219, 254, 221, 256) then
      return 'Buff:_create_timer is not the ACE 0.9.6.21b-0.9.6.22c one (' .. BUFF_ACE_FILE .. ':219-254 / 221-256)'
   end
   local n = { held = 0 }
   stonehearth_expanded_ace._roots_release_after_load = n             -- (offline test)
   local ran = first_run('roots_release_after_load')
   -- the target's buff of that uri ends by the release timer's time (+ the margin): its own end, which a save keeps
   local function hold_release(target, uri, timer)
      local okt, at = pcall(function() return timer:get_expire_time() end)
      if not okt or type(at) ~= 'number' or not (target and target:is_valid()) then
         return
      end
      local buffs = target:get_component('stonehearth:buffs')
      local all = buffs and buffs.get_buffs and buffs:get_buffs()
      local buff = type(all) == 'table' and all[uri] or nil
      local sv = type(buff) == 'table' and rawget(buff, '_sv') or nil
      if type(sv) ~= 'table' then
         return
      end
      local want = at + RELEASE_MARGIN_S
      if type(sv.expire_time) == 'number' and sv.expire_time <= want then
         return                                                       -- it ends by then anyway
      end
      sv.expire_time = want
      buff:_create_timer()                                            -- ACE's: replaces the buff's timer, keeps the time in _sv
      ran()
      n.held = n.held + 1
   end
   RS.start = function(self, entity, location, info)                 -- ACE 7-35, [stonehearth_expanded] lines marked
      if entity and entity:is_valid() then
         if not location then
            return
         end

         local all_targets = self:get_closeby_targets(entity, location, info)

         for i, current_target in ipairs(all_targets) do
            radiant.entities.add_buff(current_target, info.root_buff)

            local timer                                               -- [stonehearth_expanded] (ACE: not kept)
            if info.max_health_based_duration then
               local hp_timer = radiant.entities.get_attribute(current_target, "max_health")
               hp_timer = math.ceil( math.max(50 - math.sqrt(hp_timer)/2, 5) ) .. "m+5m"
               -- some example ranges:
               -- 100hp = 45m, 200hp = 42m, 500hp = 38m
               -- 1000hp = 34m, 2000hp = 27m, 5000hp = 15m
               timer = stonehearth.calendar:set_timer("roots on target "..i, hp_timer, function()   -- [stonehearth_expanded] timer =
                  radiant.entities.remove_buff(current_target, info.root_buff)
               end)
            else
               local duration = info.duration or '30m'
               timer = stonehearth.calendar:set_timer("roots on target "..i, duration, function()   -- [stonehearth_expanded] timer =
                  radiant.entities.remove_buff(current_target, info.root_buff)
               end)
            end
            hold_release(current_target, info.root_buff, timer)       -- [stonehearth_expanded]
         end
      end
   end
   log('roots_release_after_load: on (a rooted target\'s root buff ends by its release time also after a load)')
end
LATE_FIXES.roots_release_after_load = fix_roots_release_after_load
end

-- PATCH 192 (load; on unless mods.stonehearth.stonehearth_expanded_skep_timer_saved = 0; AOC 0.99.2 list V-1418) ---------------
-- ACE's BeeSkepComponent:_create_timers (components/bee_skep/bee_skep_component.lua:77-82, ACE 0.9.6.22+) keeps the
-- skep's pollination interval (6h+90m by default) in _sv but makes it with set_interval, a timer the save does not keep
-- (radiant time_tracker_controller: a NonPersistentTimer "isn't saved"). After a load _sv._update_timer is gone, the
-- seasonality check at post_activate (:236-249) makes a new one, and the next pollination is a full new period from the
-- load: a load pushes it back by up to a whole period (or brings it forward). Now the interval is made with
-- set_persistent_interval and radiant.bind(self, '_update'), stock's way for a saved timer (health / sleepiness
-- observers, growing component): the save keeps its next time, and the seasonality check finds it after the load.
-- Winter pause and destroy are ACE's (they destroy the handle, persistent or not). A skep saved before this fix gets one
-- new interval at its first load, as ACE does. Stands down on ACE 0.9.6.21b (no skeps).
do   -- PATCH 192: its locals stay in this block (the main chunk may hold at most 200 locals)
local SKEP_ACE_FILE = 'stonehearth_ace/components/bee_skep/bee_skep_component.lua'

local function fix_skep_timer_saved()
   if not opted_in('stonehearth_expanded_skep_timer_saved', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_skep_timer_saved = 0; default 1)'
   end
   local okr, BSC = pcall(radiant.mods.require, 'stonehearth_ace.components.bee_skep.bee_skep_component')
   if not okr or type(BSC) ~= 'table' then
      return 'BeeSkepComponent not found (ACE 0.9.6.22+ only)'
   end
   if aoc_holds(BSC._create_timers, 'v1418_skeptimer.lua') then
      return 'AOC\'s V-1418 fix holds BeeSkepComponent:_create_timers (aoc/patches/v1418_skeptimer.lua)'
   end
   if not same_span(BSC._create_timers, SKEP_ACE_FILE, 77, 82)
         or not same_span(BSC._seasonality_check, SKEP_ACE_FILE, 235, 248, 236, 249) then
      return 'BeeSkepComponent _create_timers / _seasonality_check are not the ACE 0.9.6.22-0.9.6.22c ones (' .. SKEP_ACE_FILE .. ':77-82, 235-248 / 236-249)'
   end
   local n = { made = 0 }
   stonehearth_expanded_ace._skep_timer_saved = n                     -- (offline test)
   local ran = first_run('skep_timer_saved')
   BSC._create_timers = function(self)                               -- ACE 77-82, the interval saved
      -- log:info('creating bee skep timer')
      self._sv._update_timer = stonehearth.calendar:set_persistent_interval('bee skep update timer', self._update_period, radiant.bind(self, '_update'))   -- [stonehearth_expanded] ACE: set_interval with a closure
      ran()
      n.made = n.made + 1
   end
   log('skep_timer_saved: on (a bee skep\'s pollination interval is kept in the save)')
end
LATE_FIXES.skep_timer_saved = fix_skep_timer_saved
end

-- PATCH 193 (exact; on unless mods.stonehearth.stonehearth_expanded_restock_extra_items_compact = 0; AOC list V-567) ------------
-- ACE's restock errand (RestockDirector:_generate_next_errand, restock_director.lua 753-867; our PATCH 5 copy runs it)
-- trims the nearby items it found for the errand by setting list slots to nil inside the loop (:824-831): invalid ones
-- and ones another errand covers. The list then has holes, and every later ipairs stops at the first: the items after it
-- are not marked as covered (:848, so another errand can take them too), the hauler's pick-up list (execute_restock_
-- errand_action :133 / :205) never sees them, the errand's rating counts #list of a list with holes (:984), and the
-- storage space reserved for them (radiant.size, :833) is never used. Now, right after the trim, the remaining items
-- move up to close the holes, in their order; nothing else changes (the same items, the same lease count). In PATCH 5's
-- copy of the function (ACE's own runs only with PATCH 5 off): needs restock_cache_leak (PATCH 5).
do   -- PATCH 193: its locals stay in this block (the main chunk may hold at most 200 locals)
local function fix_restock_extra_items_compact()
   if not opted_in('stonehearth_expanded_restock_extra_items_compact', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_restock_extra_items_compact = 0; default 1)'
   end
   if not RESTOCK_SYNC.patched then
      local okr, RD = pcall(radiant.mods.require, 'stonehearth.services.server.inventory.restock_director')
      if okr and type(RD) == 'table' and aoc_holds(RD._generate_next_errand, 'v567_restockholes.lua') then
         return 'AOC\'s V-567 fix holds RestockDirector:_generate_next_errand (aoc/patches/v567_restockholes.lua)'
      end
      return 'needs restock_cache_leak (PATCH 5), which is not applied'
   end
   local n = { compacted = 0, moved = 0 }
   stonehearth_expanded_ace._restock_extra_items_compact = n          -- (offline test)
   local ran = first_run('restock_extra_items_compact')
   RESTOCK_SYNC.compact_fn = function(list, listed)
      local kept = 0
      for i = 1, listed do
         local item = list[i]
         if item ~= nil then
            kept = kept + 1
            if kept ~= i then
               list[kept] = item
               list[i] = nil
               n.moved = n.moved + 1
            end
         end
      end
      if kept < listed then
         ran()
         n.compacted = n.compacted + 1
      end
   end
   RESTOCK_SYNC.compact = true
   log('restock_extra_items_compact: on (a restock errand\'s extra-item list has no holes after its trim)')
end
LATE_FIXES.restock_extra_items_compact = fix_restock_extra_items_compact
end

-- PATCH 194 (exact; on unless mods.stonehearth.stonehearth_expanded_drop_off_bank_after_putdown = 0; AOC list V-590) ------------
-- ACE's DropOffBuildingMaterial:run (ai/actions/fabrication/drop_off_building_material.lua:11-29) banks the carried
-- material into the building (:19, try_bank_resource: the stacks count as delivered) BEFORE the put-down animation
-- (:26), and destroys the item after it (:28). A drop-off stopped during the animation (the hauler interrupted, the
-- action ended) keeps the stacks banked while the item stays in the hauler's hands, to be delivered and banked again:
-- material counted twice. Now run is ACE's text with the bank moved after the animation: before it, the same question
-- without banking (the material, a hauler's id resolved as ACE resolves it, still has a remaining cost: ace_building.lua
-- 180-187), and ACE's abort when not; after it, try_bank_resource itself, aborting as ACE's :20 does when the material
-- was covered meanwhile (the item stays carried, as there). Applied before PATCH 99, which accepts this copy and wraps
-- it. The same file in ACE 0.9.6.21b-0.9.6.22c.
do   -- PATCH 194: its locals stay in this block (the main chunk may hold at most 200 locals)
local DROP_OFF_ACE_FILE = 'stonehearth_ace/ai/actions/fabrication/drop_off_building_material.lua'
local BUILDING_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_building.lua'

local function fix_drop_off_bank_after_putdown()
   if not opted_in('stonehearth_expanded_drop_off_bank_after_putdown', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_drop_off_bank_after_putdown = 0; default 1)'
   end
   local DO = load_action({ 'stonehearth_ace:actions:fabrication:drop_off_building_material', DROP_OFF_ACE_FILE })
   if type(DO) ~= 'table' then
      return 'DropOffBuildingMaterial not found'
   end
   if aoc_holds(DO.run, 'v590_bankafter.lua') then
      return 'AOC\'s V-590 fix holds DropOffBuildingMaterial:run (aoc/patches/v590_bankafter.lua)'
   end
   if not same_span(DO.run, DROP_OFF_ACE_FILE, 11, 29) then
      return 'DropOffBuildingMaterial:run is not the ACE 0.9.6.21b-0.9.6.22c one (' .. DROP_OFF_ACE_FILE .. ':11-29)'
   end
   local B = radiant.mods.require('stonehearth.components.building2.building')
   local writers = stonehearth_expanded_ace._building_cost_writers or {}
   local under = stonehearth_expanded_ace._building_cost_under or {}   -- (PATCH 6's writer may sit over AOC's V-908: not accepted)
   if type(B) ~= 'table' or not (same_span(B.try_bank_resource, BUILDING_ACE_FILE, 180, 224)
         or (B.try_bank_resource ~= nil and B.try_bank_resource == writers.try_bank_resource
             and same_span(under.try_bank_resource, BUILDING_ACE_FILE, 180, 224))) then
      return 'Building:try_bank_resource is not the ACE 0.9.6.21b-0.9.6.22c one (' .. BUILDING_ACE_FILE .. ':180-224; PATCH 6 accepted)'
   end
   local n = { banked = 0, covered_meanwhile = 0 }
   stonehearth_expanded_ace._drop_off_bank_after_putdown = n          -- (offline test)
   local ran = first_run('drop_off_bank_after_putdown')
   -- try_bank_resource's own test (ace_building.lua 181-187) without banking: the material still has a remaining cost
   local function still_needed(building_comp, material)
      if radiant.util.is_number(material) then
         local by_entity = building_comp._registered_materials_by_entity
         material = by_entity and by_entity[material]
      end
      local sv = building_comp._sv
      return material ~= nil and type(sv) == 'table' and type(sv.resource_cost) == 'table' and sv.resource_cost[material] ~= nil
   end
   DO.run = function(self, ai, entity, args)                         -- ACE 11-29, the bank moved after the put-down
      local building_comp = args.building:get_component('stonehearth:build2:building')
      if not building_comp then
         ai:abort('no building!')
      end

      -- verify that the carried item exists and has a material needed by the building
      local item = radiant.entities.get_carrying(entity)
      if not item or not still_needed(building_comp, args.material) then   -- [stonehearth_expanded] ACE: try_bank_resource here
         ai:abort('no carried resource or can no longer be banked')
      end

      local container = building_comp:get_resource_delivery_entity()
      radiant.entities.turn_to_face(entity, container)
      local container_location = radiant.entities.get_world_grid_location(container)
      ai:execute('stonehearth:run_putdown_effect', { location = container_location })

      ran()                                                           -- [stonehearth_expanded]
      if not building_comp:try_bank_resource(item, args.material) then   -- [stonehearth_expanded] banked once the item is down
         n.covered_meanwhile = n.covered_meanwhile + 1                -- [stonehearth_expanded]
         ai:abort('no carried resource or can no longer be banked')   -- [stonehearth_expanded] (as ACE's :20)
      end                                                             -- [stonehearth_expanded]
      n.banked = n.banked + 1                                         -- [stonehearth_expanded]

      radiant.entities.destroy_entity(item)
   end
   stonehearth_expanded_ace._drop_off_bank_after_run = DO.run         -- (PATCH 99 accepts it)
   log('drop_off_bank_after_putdown: on (delivered building material is banked once the put-down is done)')
end
LATE_FIXES.drop_off_bank_after_putdown = fix_drop_off_bank_after_putdown
end

-- PATCH 195 (exact; on unless mods.stonehearth.stonehearth_expanded_material_release_costs_changed = 0; AOC list V-679) ---------
-- ACE's building tells waiting haulers about material with 'stonehearth:build2:costs_changed' (their collect-material
-- action re-checks the remaining cost on it). register_material_to_be_banked (ace_building.lua 151-169) sends it when a
-- hauler books a delivery, but unregister_material_to_be_banked (171-178), which gives the booking back when the hauler
-- stops, sends nothing: the material it held stays out of everyone's remaining cost until some other change sends the
-- event, so waiting haulers are not woken for it. Now, when unregister really removes a booking, the same event is sent
-- the same way (trigger_async) after ACE's function. A call that removes nothing sends nothing. PATCH 6 wraps this
-- function (its cost cache); its wrapper is accepted. The same lines in ACE 0.9.6.21b-0.9.6.22c.
do   -- PATCH 195: its locals stay in this block (the main chunk may hold at most 200 locals)
local BUILDING_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_building.lua'

local function fix_material_release_costs_changed()
   if not opted_in('stonehearth_expanded_material_release_costs_changed', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_material_release_costs_changed = 0; default 1)'
   end
   local B = radiant.mods.require('stonehearth.components.building2.building')
   if type(B) ~= 'table' then
      return 'Building not found'
   end
   local writers = stonehearth_expanded_ace._building_cost_writers or {}
   local under = stonehearth_expanded_ace._building_cost_under or {}
   local unreg = B.unregister_material_to_be_banked
   if unreg ~= nil and unreg == writers.unregister_material_to_be_banked then
      unreg = under.unregister_material_to_be_banked                  -- (aoc-best-of-3: PATCH 6's writer may sit over V-679)
   end
   if aoc_holds(unreg, 'v679_release_signal.lua') then
      return 'AOC\'s V-679 fix holds Building:unregister_material_to_be_banked (aoc/patches/v679_release_signal.lua)'
   end
   local function ace_or_cache(name, first, last)                     -- ACE's function, or PATCH 6's cache wrapper of it
      local fn = B[name]
      return same_span(fn, BUILDING_ACE_FILE, first, last)
            or (fn ~= nil and fn == writers[name] and same_span(under[name], BUILDING_ACE_FILE, first, last))
   end
   local prev = B.unregister_material_to_be_banked
   if not ace_or_cache('unregister_material_to_be_banked', 171, 178) or not ace_or_cache('register_material_to_be_banked', 151, 169) then
      return 'Building register / unregister_material_to_be_banked are not the ACE 0.9.6.21b-0.9.6.22c ones (' .. BUILDING_ACE_FILE .. ':151-178; PATCH 6 accepted)'
   end
   local n = { sent = 0 }
   stonehearth_expanded_ace._material_release_costs_changed = n       -- (offline test)
   local ran = first_run('material_release_costs_changed')
   B.unregister_material_to_be_banked = function(self, entity_id, material, ...)
      local mat = material
      local by_entity = self._registered_materials_by_entity
      if mat == nil and type(by_entity) == 'table' then
         mat = by_entity[entity_id]                                   -- (as ACE's :172)
      end
      local registered = self._registered_materials_to_be_banked
      local booked = mat ~= nil and type(registered) == 'table' and type(registered[mat]) == 'table' and registered[mat][entity_id] ~= nil
      local r = prev(self, entity_id, material, ...)
      if booked then
         ran()
         n.sent = n.sent + 1
         radiant.events.trigger_async(self._entity, 'stonehearth:build2:costs_changed')   -- (as register, ace_building.lua :165)
      end
      return r
   end
   log('material_release_costs_changed: on (a building material booking given back wakes waiting haulers, as a new booking does)')
end
LATE_FIXES.material_release_costs_changed = fix_material_release_costs_changed
end

-- PATCH 196 (exact; on unless mods.stonehearth.stonehearth_expanded_fabricate_filter_per_player = 0; AOC list V-737) ------------
-- ACE's FabricateChunk:start_thinking (ai/actions/fabrication/fabricate_chunk_action.lua:14-35) gets its chunk filter
-- with stonehearth.ai:filter_from_key under the key 'fabricate_chunk for <work player>'. filter_from_key keeps the FIRST
-- function made for a key for the whole session (stock ai_service.lua 548-565), and ACE's function reads
-- self._work_player_id of the action that made it (:31): every builder of that player then filters chunks with the
-- first builder's action, whose player is set again at each of its own start_thinking (:24). When that builder's work
-- player changes (a worker lent to another player), every builder of the first player looks for the other player's
-- chunks; the first action also stays referenced for good. Now, before ACE's start_thinking, the filter for that key is
-- made from the player id itself (the same two tests as ACE's :27-31), so the cached function holds no action. With no
-- change of work player the answers are the same. PATCH 4 wraps start_thinking; its wrapper is accepted.
do   -- PATCH 196: its locals stay in this block (the main chunk may hold at most 200 locals)
local FAB_ACE_FILE = 'fabricate_chunk_action.lua'
local CHUNK_URI = 'stonehearth:build2:entities:chunk'

local function fix_fabricate_filter_per_player()
   if not opted_in('stonehearth_expanded_fabricate_filter_per_player', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_fabricate_filter_per_player = 0; default 1)'
   end
   local n = { made = 0 }
   stonehearth_expanded_ace._fabricate_filter_per_player = n          -- (offline test)
   local ran = first_run('fabricate_filter_per_player')
   local made = {}                                                    -- keys this patch made a filter for
   local patched = 0
   for _, uri in ipairs({ 'stonehearth:actions:fabricate_chunk', 'stonehearth/ai/actions/fabrication/fabricate_chunk_action.lua' }) do
      local ok, obj = pcall(radiant.mods.load_script, uri)
      local cls = ok and type(obj) == 'table' and (type(obj._base_action) == 'table' and obj._base_action or obj)
      if type(cls) == 'table' and cls.name == 'fabricate chunk' and not rawget(cls, '_stonehearth_expanded_filter_per_player') then
         local prev = cls.start_thinking
         if aoc_holds(prev, 'v737_chunkfilter.lua') then
            return 'AOC\'s V-737 fix holds FabricateChunk:start_thinking (aoc/patches/v737_chunkfilter.lua)'
         end
         if not same_span(prev, FAB_ACE_FILE, 14, 35) and not (prev ~= nil and prev == rawget(cls, '_stonehearth_expanded_start_thinking')) then
            return 'FabricateChunk:start_thinking is not the ACE 0.9.6.21b-0.9.6.22c one (' .. FAB_ACE_FILE .. ':14-35; PATCH 4 accepted)'
         end
         cls._stonehearth_expanded_filter_per_player = true
         cls.start_thinking = function(self, ai, entity, args)
            local work_player_id = radiant.entities.get_work_player_id(entity)   -- (as ACE's :24)
            local key = string.format('fabricate_chunk for %s', work_player_id)   -- (ACE's :25)
            if not made[key] then
               made[key] = true
               stonehearth.ai:filter_from_key('stonehearth:fabricate_chunk', key, function(item)
                     if item:get_uri() ~= CHUNK_URI then
                        return false
                     end
                     return radiant.entities.get_player_id(item) == work_player_id
                  end)
               ran()
               n.made = n.made + 1
            end
            return prev(self, ai, entity, args)
         end
         patched = patched + 1
      end
   end
   if patched == 0 then
      return 'fabricate chunk action class not found'
   end
   log('fabricate_filter_per_player: on (each player\'s chunk filter is made from the player, not from the first builder\'s action)')
end
LATE_FIXES.fabricate_filter_per_player = fix_fabricate_filter_per_player
end

-- PATCH 197 (GAMEPLAY: where the eggs land; on unless mods.stonehearth.stonehearth_expanded_egg_hunt_spacing = 0;
-- AOC list V-842) ---------------------------------------------------------------------------------------------------------
-- ACE's EggHunt:start_hunt (services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua:52-71)
-- puts each new egg into the list at index `amount`, counting down from the egg count (:59), so the list fills from its
-- top. _create_egg's spacing check (:148-152: no egg within 15 blocks of another) walks the list with ipairs, which stops
-- at the empty slot 1: it never sees an egg, and the eggs can land next to each other. (Those inserts also leave a hole
-- once the table rehashes, Lua 5.1: 4 eggs end as e4, nil, e3, e2, e1; the encounter's other uses walk it with pairs.)
-- Now each egg goes in at the end of the list as it is made (the next egg's check sees it), and once all are made the
-- new part is put into ACE's order (the last one made first), without a hole. Since the check now works, a tight map
-- could look for a spaced spot for ever: PATCH 100's copy of _create_egg gives each egg at most 30 tries rejected for
-- spacing alone, then takes the next spot that is not in water, as ACE does today. Needs egg_hunt_nil_spot (PATCH 100).
-- On by default (user 2026-12-05: "We should fix it"); spread-out eggs change the hunt the player plays, so it has its
-- own switch. With AOC: AOC's V-842 is the same fix (a pass-through on _create_egg). PATCH 100 holds that slot in either
-- load order (see there), so AOC's V-842 is off and this one is the spacing fix; with this one switched off, an AOC game
-- has no spacing fix either (AOC's V-842 cannot sit over PATCH 100's copy).
do   -- PATCH 197: its locals stay in this block (the main chunk may hold at most 200 locals)
local EGG_ACE_FILE = 'stonehearth_ace/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua'
local EGG_SPACING_TRIES = 30

local function fix_egg_hunt_spacing()
   if not opted_in('stonehearth_expanded_egg_hunt_spacing', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_egg_hunt_spacing = 0; default 1)'
   end
   local okr, EH = pcall(radiant.mods.require, 'stonehearth_ace.services.server.game_master.controllers.encounters.firstbloom.egg_hunt_encounter')
   if not okr or type(EH) ~= 'table' then
      return 'EggHunt encounter not found'
   end
   if not same_span(EH.start_hunt, EGG_ACE_FILE, 52, 71) then
      return 'EggHunt:start_hunt is not the ACE 0.9.6.21b-0.9.6.22c one (' .. EGG_ACE_FILE .. ':52-71)'
   end
   if EH._create_egg == nil or EH._create_egg ~= stonehearth_expanded_ace._egg_create_copy then
      return 'needs egg_hunt_nil_spot (PATCH 100), which is not applied (its copy of _create_egg holds the spacing cap)'
   end
   local n = { hunts = 0, eggs = 0 }
   stonehearth_expanded_ace._egg_hunt_spacing = n                     -- (offline test)
   local ran = first_run('egg_hunt_spacing')
   stonehearth_expanded_ace._egg_spacing_tries = EGG_SPACING_TRIES
   EH.start_hunt = function(self, eggs, duration)                    -- ACE 52-71, [stonehearth_expanded] lines marked
      local amount = eggs.amount

      self._sv.duration = stonehearth.calendar:set_persistent_timer('egg hunt duration', duration, radiant.bind(self, '_end_hunt'))

      local list = self._sv.eggs                                      -- [stonehearth_expanded]
      local first = #list + 1                                         -- [stonehearth_expanded]
      while amount > 0 do
         local egg = self:_create_egg(eggs.uri, eggs.hidden_uris or nil)
         if egg ~= nil then                                           -- [stonehearth_expanded] (PATCH 100 may give up on one)
            list[#list + 1] = egg                                     -- [stonehearth_expanded] ACE: table.insert(self._sv.eggs, amount, egg)
         end                                                          -- [stonehearth_expanded]
         amount = amount - 1
         egg = nil
      end
      local i, j = first, #list                                       -- [stonehearth_expanded] ACE's order: the last one made first
      while i < j do                                                  -- [stonehearth_expanded]
         list[i], list[j] = list[j], list[i]                          -- [stonehearth_expanded]
         i, j = i + 1, j - 1                                          -- [stonehearth_expanded]
      end                                                             -- [stonehearth_expanded]
      ran()                                                           -- [stonehearth_expanded]
      n.hunts = n.hunts + 1                                           -- [stonehearth_expanded]
      n.eggs = n.eggs + (#list - first + 1)                           -- [stonehearth_expanded]

      self._listener = radiant.events.listen(stonehearth.game_master, 'firstbloom:egg_hunt', self, self._resolve_interaction)

      if self._sv._info.bulletins and self._sv._info.bulletins.start then
         self:create_bulletin(self._sv._info.bulletins.start)
      end

      self.__saved_variables:mark_changed()
   end
   log('egg_hunt_spacing: on (each new egg keeps 15 blocks from the others, at most ' .. EGG_SPACING_TRIES .. ' spacing retries per egg)')
end
LATE_FIXES.egg_hunt_spacing = fix_egg_hunt_spacing
end

-- PATCH 201 (bug, ACE V-628 + V-630; on unless mods.stonehearth.stonehearth_expanded_egg_hunt_after_load = 0) ------------
-- ACE's Firstbloom EggHunt (services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua, the
-- same in 0.9.6.21b-0.9.6.22c) listens for collected / revealed eggs ('firstbloom:egg_hunt' on stonehearth.game_master,
-- -> _resolve_interaction :73-99) only from start_hunt (:64). The class has no restore / activate / post_activate, and
-- the listener is not saved. A hunt in progress across a save / load (V-628) keeps its eggs, score and end timer but has
-- no listener: collected eggs are destroyed uncounted, a revealed egg is not put into the list, and the hunt ends at its
-- timer with the score from before the load (and a lower reward tier).
-- ACE's start_hunt fills the egg list from the top (table.insert(list, amount, egg), :59); in Lua 5.1 that list can end
-- with holes (V-630; PATCH 197 makes NEW lists dense, a save made mid-hunt keeps its old list). _resolve_interaction
-- finds the egg with pairs and edits the list with table.remove / table.insert, which work on the border, not on the key:
-- on a list with holes a collected egg above the border stays listed, and a reveal re-inserts at a re-measured border:
-- when that falls below the key, the form overwrites the egg shifted into the slot, which then counts nothing when
-- collected (offline, a 14-egg list: collect eggs 10, 6 and 12, reveal egg 11 -> egg 13 drops out, best score 13 of 14).
-- Ours: at the load, a hunt still in progress (ctx, _info.eggs, an egg list and a score saved, not finished) gets its
-- listener back exactly as start_hunt makes it (self._listener, which ACE's destroy :241-244 releases), and its egg list
-- is made dense first (the same entries in key order; gone eggs stay listed, as ACE keeps them). It runs from a
-- restore / post_activate pair added to the class (the class has none; they run for saved hunts only, after this
-- applies), and once more at radiant:game_loaded over the game master's saved hunts for any hunt still without a listener.
-- EXACTLY ONE listener: a hunt that has one (self._listener, or AOC's v628 listener) gets none.
-- With AOC (rule 2026-12-05: ours runs, AOC's twin is off, nothing of AOC's changed or saved): ours first: AOC's V-628
-- (v628_egghuntrebind.lua) skips (PATCH 197 holds start_hunt: "start_hunt drifted"; it also refuses a class with
-- lifecycle methods); its V-630 (v630_legacylist.lua) skips while PATCH 197 holds start_hunt (with 197 off it installs
-- over _resolve_interaction and finds loaded lists dense). AOC first:
-- ours wraps AOC's restore / post_activate and binds BEFORE AOC's post_activate runs; AOC's V-628 then sees the hunt's
-- listener and binds none. Should AOC's bind anyway, ours releases its own at once: one listener either way.
-- Eggs collected while no listener ran (an earlier load without this fix) stay uncounted; the load logs how many listed
-- eggs are gone already.
do   -- PATCH 201: its locals stay in this block (the main chunk may hold at most 200 locals)
local EGG_ACE_FILE = 'stonehearth_ace/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua'
local EHL_AOC_FILE = 'v628_egghuntrebind.lua'
local EHL_SWEEP_NODES = 50000

local function fix_egg_hunt_after_load()
   if not opted_in('stonehearth_expanded_egg_hunt_after_load', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_egg_hunt_after_load = 0; default 1)'
   end
   local okr, EH = pcall(radiant.mods.require, 'stonehearth_ace.services.server.game_master.controllers.encounters.firstbloom.egg_hunt_encounter')
   if not okr or type(EH) ~= 'table' then
      return 'EggHunt encounter not found'
   end
   if not same_span(EH._end_hunt, EGG_ACE_FILE, 166, 188, 164, 186) then
      return 'EggHunt:_end_hunt is not the ACE 0.9.6.21b-0.9.6.22c one (' .. EGG_ACE_FILE .. ':166-188 / 0.9.6.21b 164-186)'
   end
   if type(EH._resolve_interaction) ~= 'function' then
      return 'EggHunt:_resolve_interaction not found'
   end
   -- ACE's destroy (unclasslib keeps it as __user_destroy) releases self._listener; AOC's V-628 wraps it and calls it
   local destroy_fn = rawget(EH, '__user_destroy')
   if not same_span(destroy_fn, EGG_ACE_FILE, 231, 254, 229, 252) and not aoc_holds(destroy_fn, EHL_AOC_FILE) then
      return 'EggHunt:destroy is not the ACE 0.9.6.21b-0.9.6.22c one (' .. EGG_ACE_FILE .. ':231-254 / 0.9.6.21b 229-252), which releases the listener'
   end
   local prev_restore, prev_post = rawget(EH, 'restore'), rawget(EH, 'post_activate')
   local aoc_first = aoc_holds(prev_post, EHL_AOC_FILE)
   if rawget(EH, 'activate') ~= nil or (not aoc_first and (prev_restore ~= nil or prev_post ~= nil))
         or (aoc_first and not aoc_holds(prev_restore, EHL_AOC_FILE)) then
      return 'EggHunt has a restore / activate / post_activate that is not AOC\'s V-628 (the ACE class has none)'
   end
   local n = { restored = 0, bound = 0, had_one = 0, not_running = 0, compacted = 0, gone = 0, ours_released = 0,
               swept = 0, errors = 0 }
   stonehearth_expanded_ace._egg_hunt_after_load = n                   -- (offline test)
   local ran = first_run('egg_hunt_after_load')
   local restored = setmetatable({}, { __mode = 'k' })                 -- hunts restored from the save, until post_activate
   local ours = setmetatable({}, { __mode = 'k' })                     -- hunt -> the listener ours made

   local function running(self)   -- a hunt in progress: what _resolve_interaction / _end_hunt read is there
      local sv = self._sv
      return type(sv) == 'table' and not sv.already_finished and type(sv.ctx) == 'table' and type(sv._info) == 'table'
            and type(sv._info.eggs) == 'table' and type(sv.eggs) == 'table' and type(sv.score) == 'number'
            and not rawget(self, '__destroyed')
   end
   local function compact(self)   -- the egg list dense, the same entries in key order; returns the highest key before
      local list = self._sv.eggs
      local keys = {}
      for k in pairs(list) do
         if type(k) ~= 'number' or k < 1 or k ~= math.floor(k) then
            return nil                                                -- not a list: left as it is
         end
         keys[#keys + 1] = k
      end
      table.sort(keys)
      local top = keys[#keys] or 0
      if top == #keys then
         return false
      end
      local vals = {}
      for i, k in ipairs(keys) do
         vals[i] = list[k]
         list[k] = nil
      end
      for i, v in ipairs(vals) do
         list[i] = v
      end
      self.__saved_variables:mark_changed()
      return top
   end
   local function has_listener(self)
      return self._listener ~= nil or rawget(self, '_aoc_v628_listener') ~= nil
   end
   -- Each hunt counts once in the load summary (aoc-best-of-3; runner 7 item 31: a hunt was counted by both passes, the
   -- restore at the load and the radiant:game_loaded check): what the first pass that looked at it found.
   local seen = setmetatable({}, { __mode = 'k' })                    -- hunt -> 'bound' / 'had_one' / 'not_running'
   local function note(self, what)
      if seen[self] == nil then
         seen[self] = what
         n[what] = n[what] + 1
      end
   end
   local function bind(self, when)   -- the listener back, exactly as start_hunt (:64) makes it
      if has_listener(self) then
         note(self, 'had_one')                                        -- (ours from the restore pass: counted as bound there)
         return
      end
      if not running(self) then
         note(self, 'not_running')
         return
      end
      local before = seen[self]
      if before ~= nil and before ~= 'bound' then                    -- (an earlier pass counted it otherwise: now bound)
         n[before] = n[before] - 1
      end
      seen[self] = 'bound'
      local top = compact(self)
      local listed, gone = 0, 0
      for _, egg in pairs(self._sv.eggs) do
         listed = listed + 1
         if not (egg ~= nil and egg:is_valid()) then
            gone = gone + 1
         end
      end
      self._listener = radiant.events.listen(stonehearth.game_master, 'firstbloom:egg_hunt', self, self._resolve_interaction)
      ours[self] = self._listener
      n.bound = n.bound + 1
      n.gone = n.gone + gone
      if top then
         n.compacted = n.compacted + 1
      end
      ran()
      local sv = self._sv
      log(string.format('egg_hunt_after_load: a Firstbloom egg hunt in progress (%s, score %d of %s, %d eggs listed%s%s) has its collection listener back (%s)',
            tostring(sv.ctx.player_id), sv.score, tostring(sv._info.eggs.amount), listed,
            top and string.format(', list made dense: it had holes up to %d', top) or '',
            gone > 0 and string.format(', %d of them gone already: collected while no listener ran, not counted', gone) or '', when))
   end
   local function guarded(self, when)
      local ok, err = pcall(bind, self, when)
      if not ok then
         n.errors = n.errors + 1
         if n.errors <= 3 then
            log('egg_hunt_after_load: ' .. when .. ' failed: ' .. tostring(err))
         end
      end
   end

   EH.restore = function(self, ...)
      restored[self] = true
      n.restored = n.restored + 1
      if prev_restore then
         return prev_restore(self, ...)
      end
   end
   EH.post_activate = function(self, ...)
      if restored[self] then
         restored[self] = nil
         guarded(self, 'at the load')
      end
      if not prev_post then
         return
      end
      local r = prev_post(self, ...)                                   -- AOC's V-628 (AOC first): sees the listener, binds none
      local mine = ours[self]
      if mine ~= nil and rawget(self, '_aoc_v628_listener') ~= nil and self._listener == mine then
         pcall(mine.destroy, mine)                                     -- AOC's bound one too: ours goes, one listener left
         self._listener, ours[self] = nil, nil
         n.ours_released = n.ours_released + 1
         log('egg_hunt_after_load: AOC\'s V-628 bound a listener of its own; ours released (one listener)')
      end
      return r
   end

   local function is_hunt(t)
      return getmetatable(t) == EH or (t._end_hunt == EH._end_hunt and t._resolve_interaction == EH._resolve_interaction)
   end
   local function safe_is_hunt(t)   -- (a destroyed controller throws on a missing field)
      local ok, r = pcall(is_hunt, t)
      return ok and r == true
   end

   -- radiant:game_loaded: any saved hunt still without a listener (the game master's saved state, walked once)
   radiant.events.listen_once(radiant, 'radiant:game_loaded', function()
      local seen, count, found = {}, 0, {}
      local function walk(t, depth)
         if type(t) ~= 'table' or seen[t] or depth > 16 or count >= EHL_SWEEP_NODES then
            return
         end
         seen[t] = true
         count = count + 1
         if safe_is_hunt(t) then
            found[#found + 1] = t
            return
         end
         local sv = rawget(t, '_sv')
         for _, v in pairs(type(sv) == 'table' and sv or t) do
            if type(v) == 'table' then
               walk(v, depth + 1)
            end
         end
      end
      local ok, err = pcall(walk, rawget(stonehearth, 'game_master'), 0)
      if not ok then
         log('egg_hunt_after_load: the load check failed: ' .. tostring(err))
      end
      local before = n.bound
      for _, h in ipairs(found) do
         guarded(h, 'at radiant:game_loaded')
      end
      n.swept = n.swept + (n.bound - before)
      -- the hunts either pass looked at, each once (runner 8, 2026-12-05: "8 ... 17 not running" counted the walk's
      -- finds only, while the restore pass also sees finished hunts the game master's state no longer leads to)
      local total = n.bound + n.had_one + n.not_running
      if total > 0 then
         log(string.format('egg_hunt_after_load: %d Firstbloom egg hunt(s) in the loaded game (%d restored at the load, %d found at radiant:game_loaded): %d listener(s) put back in all (%d at radiant:game_loaded), %d had one, %d not running, %d list(s) made dense%s',
               total, n.restored, #found, n.bound, n.bound - before, n.had_one, n.not_running, n.compacted,
               count >= EHL_SWEEP_NODES and '; the walk stopped at its limit' or ''))
      end
   end)
   log('egg_hunt_after_load: on (a Firstbloom egg hunt in progress gets its collection listener back after a load, its egg list made dense'
         .. (aoc_first and '; AOC loaded first: ours binds before AOC\'s V-628, which then binds none' or '') .. ')')
end
LATE_FIXES.egg_hunt_after_load = fix_egg_hunt_after_load
end

-- AOC-missing fixes, ACE half (docs\aoc_missing_fixes.md, branch aoc-missing-fixes, 2026-12-05) --------------------------------
-- ACE bugs that AOC fixes and we did not. Each bug re-read in ACE 0.9.6.21b, 0.9.6.22, 0.9.6.22b and 0.9.6.22c; our own
-- code, no AOC code (AOC was read only to learn which bug an id names). Each has its own switch (default on: exact),
-- pins the ACE function it changes, and stands down only when AOC's own fix of that bug holds the function (AOC went
-- first); ours first, AOC's pin of ACE's lines then skips AOC's twin.

-- PATCH 202 (error path, exact; on unless mods.stonehearth.stonehearth_expanded_placement_task_no_catalog = 0; V-1157 ACE half)
-- ACE's Town:_request_placement_task (monkey_patches/ace_town.lua:1102-1134; 0.9.6.21b 1098-1130) reads
-- stonehearth.catalog:get_catalog_data(iconic_uri).root_entity_uri. A ghost whose iconic uri the catalog does not know
-- at all (another mod's data; the ghost already reported "Could not find root entity uri") made that index nil: a
-- script error in the ghost's _add_to_town on every such placement, after the stock half (stonehearth_expanded_bugfix
-- placed_count_nil_uri) has counted nothing. Now such an uri gets ACE's own answer for a catalog entry without a root:
-- its error line and no task. Every other request is ACE's.
do   -- PATCH 202: its locals stay in this block (the main chunk may hold at most 200 locals)
local TOWN_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_town.lua'

local function fix_placement_task_no_catalog()
   if not opted_in('stonehearth_expanded_placement_task_no_catalog', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_placement_task_no_catalog = 0; default 1)'
   end
   local okr, Town = pcall(radiant.mods.require, 'stonehearth.services.server.town.town')
   if not okr or type(Town) ~= 'table' then
      return 'Town not found'
   end
   if aoc_holds(Town._request_placement_task, 'v1157_placedcount.lua') then
      return 'AOC\'s V-1157 fix holds Town:_request_placement_task (aoc/patches/v1157_placedcount.lua)'
   end
   if not same_span(Town._request_placement_task, TOWN_ACE_FILE, 1102, 1134, 1098, 1130) then
      return 'Town:_request_placement_task is not the ACE 0.9.6.21b-0.9.6.22c one (' .. TOWN_ACE_FILE .. ':1098-1130 / 1102-1134)'
   end
   local ace_request = Town._request_placement_task
   local n = { refused = 0 }
   stonehearth_expanded_ace._placement_task_no_catalog = n            -- (offline test)
   local ran = first_run('placement_task_no_catalog')
   Town._request_placement_task = function(self, tasks, iconic_uri, ...)
      if iconic_uri ~= nil and stonehearth.catalog:get_catalog_data(iconic_uri) == nil then
         n.refused = n.refused + 1
         ran()
         self._log:error('%s cannot create placement task for iconic %s: it has no root entity!', self._sv.player_id, iconic_uri)   -- ACE's line
         return
      end
      return ace_request(self, tasks, iconic_uri, ...)
   end
   log('placement_task_no_catalog: on (an item the catalog does not know gets ACE\'s "no root entity" answer, not a script error)')
end
LATE_FIXES.placement_task_no_catalog = fix_placement_task_no_catalog
end

-- PATCH 203 (exact; on unless mods.stonehearth.stonehearth_expanded_vine_walk_ground = 0; V-1489) -----------------------------
-- ACE's VineComponent:_grow_via_horizontal_walk (components/vine/vine_component.lua:476-521, the same in 0.9.6.21b-22c;
-- the daisies and lingonberry bushes spread this way) walks max_steps random steps and grows at the end only where
-- there is a growable surface (one of the vine's terrain types) at most max_drop blocks below (476-488). When the walk
-- from a step at least min_steps out finds no such end, it grows at that step instead (515-516) with no check at all: a
-- daisy on stone or dirt, or one that falls further than max_drop off a ledge (gravity). Now that last-resort spot gets
-- the same check as the walk's end: the spot on the first growable surface within max_drop + 1 below, else no growth
-- this time. The walk's random draws are ACE's, one for one: where ACE would have grown at an unchecked spot that fails
-- the check, the walk ends there as ACE's does (no new tries, so no extra draws); only the growth (and the new vine's
-- own facing draw) does not happen. A spot that passes is the one ACE's vine reached (it falls to that surface).
do   -- PATCH 203: its locals stay in this block (the main chunk may hold at most 200 locals)
local VINE_ACE_FILE = 'stonehearth_ace/components/vine/vine_component.lua'

local function fix_vine_walk_ground()
   if not opted_in('stonehearth_expanded_vine_walk_ground', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_vine_walk_ground = 0; default 1)'
   end
   local okr, VC = pcall(radiant.mods.require, 'stonehearth_ace.components.vine.vine_component')
   if not okr or type(VC) ~= 'table' then
      return 'VineComponent not found'
   end
   if aoc_holds(VC._grow_via_horizontal_walk, 'v1489_vineground.lua') then
      return 'AOC\'s V-1489 fix holds VineComponent:_grow_via_horizontal_walk (aoc/patches/v1489_vineground.lua)'
   end
   if not same_span(VC._grow_via_horizontal_walk, VINE_ACE_FILE, 476, 521) then
      return 'VineComponent:_grow_via_horizontal_walk is not the ACE 0.9.6.21b-0.9.6.22c one (' .. VINE_ACE_FILE .. ':476-521)'
   end
   local Point3 = _radiant.csg.Point3
   local rng = _radiant.math.get_default_rng()                        -- ACE's (vine_component.lua:11)
   local NO_SPOT = {}                                                 -- the walk ended at a last-resort spot without ground
   local n = { refused = 0, kept = 0 }
   stonehearth_expanded_ace._vine_walk_ground = n                     -- (offline test)
   local ran = first_run('vine_walk_ground')
   -- ACE's test of the walk's end (476-488), for a last-resort spot
   local function ground_spot(self, location)
      for i = 1, self._spread_function.max_drop + 1 do
         local test_location = location:translated(Point3(0, -i, 0))
         local neighbor = self:_eval_neighbor_at(test_location)
         if neighbor.is_growable_surface then
            return test_location:translated(Point3(0, 1, 0))
         elseif neighbor.blocked then
            return nil
         end
      end
      return nil
   end
   local opposite = { ['x-'] = 'x+', ['x+'] = 'x-', ['z-'] = 'z+', ['z+'] = 'z-', ['y-'] = 'y+', ['y+'] = 'y-' }   -- ACE's _opposite_direction
   local directions = { ['x-'] = Point3(-1, 0, 0), ['x+'] = Point3(1, 0, 0), ['z-'] = Point3(0, 0, -1), ['z+'] = Point3(0, 0, 1),
                        ['y-'] = Point3(0, -1, 0), ['y+'] = Point3(0, 1, 0) }                                    -- ACE's _directions
   VC._grow_via_horizontal_walk = function(self, neighbors, location, step_num, step_dirs)   -- ACE 476-521
      if step_num >= self._spread_function.max_steps then
         -- try to grow here; since min_steps >= 1, we already know that this space is clear of obstacles
         -- just need to check if the max_drop and terrain type constraints are met
         for i = 1, self._spread_function.max_drop + 1 do
            local test_location = location:translated(Point3(0, -i, 0))
            local neighbor = self:_eval_neighbor_at(test_location)
            if neighbor.is_growable_surface then
               return test_location:translated(Point3(0, 1, 0))
            elseif neighbor.blocked then
               return
            end
         end
      else

         while true do
            if #step_dirs < 1 then
               return
            end

            local try_dir_index = rng:get_int(1, #step_dirs)
            local try_dir = step_dirs[try_dir_index]
            local new_dirs = {}
            for _, dir in ipairs(step_dirs) do
               if dir ~= opposite[try_dir] then
                  table.insert(new_dirs, dir)
               end
            end
            table.remove(step_dirs, try_dir_index)

            local step_location = location:translated(directions[try_dir])
            local neighbor = neighbors[tostring(step_location)] or self:_eval_neighbor_at(step_location)
            neighbors[tostring(step_location)] = neighbor

            if not neighbor.blocked then
               local grow_location = self:_grow_via_horizontal_walk(neighbors, step_location, step_num + 1, new_dirs)

               if grow_location == NO_SPOT then                         -- [stonehearth_expanded] the walk ended without a spot
                  if step_num == 0 then return nil end
                  return NO_SPOT
               elseif grow_location then
                  return grow_location, try_dir
               elseif step_num >= self._spread_function.min_steps then
                  local spot = ground_spot(self, location)               -- [stonehearth_expanded] ACE: return location, try_dir
                  if spot then
                     n.kept = n.kept + 1
                     return spot, try_dir
                  end
                  n.refused = n.refused + 1
                  ran()
                  if step_num == 0 then return nil end
                  return NO_SPOT
               end
            end
         end
      end
   end
   log('vine_walk_ground: on (a spreading vine\'s last-resort spot needs a growable surface within its drop, as the walk\'s end does)')
end
LATE_FIXES.vine_walk_ground = fix_vine_walk_ground
end

-- PATCH 299 (GAMEPLAY: loot; on unless mods.stonehearth.stonehearth_expanded_dead_hive_extra_honey = 0; V-531; user decision
-- 2026-12-05, branch aoc-gp-stock, docs\aoc_gameplay_fixes_stock.md) -------------------------------------------------------
-- ACE's dead beehive (entities/critters/beehive_dead/beehive_dead.json, the same in 0.9.6.21b-22c) lists its extra wild
-- honey (0-1) under stonehearth:resource_node.additional_items. No harvest reads that field: ACE's harvest
-- (monkey_patches/ace_resource_node_component.lua:222-259, _place_spawned_items; 21b :222-256) rolls resource_loot_table
-- and adds the one resource, as stock's does (resource_node_component.lua:65-80). So a dead hive always gives one honey;
-- the living hive gives its extra honey through resource_loot_table. Now the dead hive's node data (the cached JSON that
-- every harvest reads through radiant.entities.get_json -> load_json(uri, true)) gets resource_loot_table = its own
-- additional_items table, so the harvest rolls it as it rolls the living hive's. Only when the data still has that
-- shape (additional_items with entries, no resource_loot_table: a changed ACE file is left as it is). Data only: no
-- function slot is replaced (AOC's V-579 replica of _place_spawned_items, a fix of another bug, keeps its slot). With AOC:
-- AOC's V-531 makes the same data change; whichever runs first sets the table and the other finds it set (one fix).
do   -- PATCH 299: its locals stay in this block (the main chunk may hold at most 200 locals)
local DEAD_HIVE_URI = 'stonehearth_ace:beehive:dead'
local RESOURCE_NODE_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_resource_node_component.lua'

local function fix_dead_hive_extra_honey()
   if not opted_in('stonehearth_expanded_dead_hive_extra_honey', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_dead_hive_extra_honey = 0; default 1)'
   end
   local okr, RN = pcall(radiant.mods.require, 'stonehearth.components.resource_node.resource_node_component')
   if not okr or type(RN) ~= 'table' then
      return 'ResourceNodeComponent not found'
   end
   -- the harvest that reads the loot table: ACE's (or AOC's V-579 replica of it, which reads the same fields)
   local place = RN._place_spawned_items
   if not (same_span(place, RESOURCE_NODE_ACE_FILE, 222, 256, 222, 259) or aoc_holds(place, 'v579_autoharvest.lua')) then
      return 'ResourceNodeComponent:_place_spawned_items is not ACE\'s 0.9.6.21b-0.9.6.22c one (' .. RESOURCE_NODE_ACE_FILE .. ':222-256 / 222-259)'
   end
   local okj, json = pcall(radiant.resources.load_json, DEAD_HIVE_URI, true, false)
   local node = okj and type(json) == 'table' and type(json.components) == 'table' and json.components['stonehearth:resource_node']
   if type(node) ~= 'table' then
      return 'the dead beehive (' .. DEAD_HIVE_URI .. ') has no resource node'
   end
   local extra = node.additional_items
   if node.resource_loot_table ~= nil then
      if rawequal(node.resource_loot_table, extra) and rawget(_G, 'aoc') ~= nil then
         return 'AOC\'s V-531 fix already gave the dead beehive its extra honey (aoc/patches/v531_deadhive.lua): one fix'
      end
      return 'the dead beehive already has a resource_loot_table (ACE changed it): left as it is'
   end
   if type(extra) ~= 'table' or type(extra.entries) ~= 'table' or next(extra.entries) == nil then
      return 'the dead beehive has no additional_items entries (ACE changed it): left as it is'
   end
   node.resource_loot_table = extra
   stonehearth_expanded_ace._dead_hive_node = node                    -- (offline test)
   log('dead_hive_extra_honey: on (a dead beehive\'s extra honey is in the loot its harvest rolls)')
end
LATE_FIXES.dead_hive_extra_honey = fix_dead_hive_extra_honey
end

-- PATCH 204 (exact: what the cursor accepted is what the worker places; on unless
-- mods.stonehearth.stonehearth_expanded_place_turned_envelope = 0; V-936) -----------------------------------------------------
-- ACE's PlaceItemOnStructureAdjacent:run (ace_place_carrying_on_structure_adjacent_action.lua:33-52) refuses an item whose
-- collision shape overlaps a building envelope (a building site): it destroys the ghost, aborts, and the worker then
-- drops the carried item. The shape it tests is the item's region only moved to the spot (:38), not turned; the
-- cursor's test (ace_item_placer.lua:297-306) uses the shape turned as placed. So a turned gate or fence next to a
-- building site was accepted by the cursor and refused by the worker (the item dropped on the ground), and a turned
-- item whose turned shape reaches into a site was placed into it. Now the worker tests the shape turned and placed like
-- the ghost it puts the item into (the ghost stands at the spot with the order's rotation: entity_forms_lib.lua:199-200),
-- radiant.entities.local_to_world as the cursor does. An unturned item, or a ghost not at the spot, gets ACE's test.
-- Lives in PATCH 65's copy of run (place_on_structure_recheck must be on); with it, that copy fixes everything AOC's
-- V-936 copy fixes, so PATCH 65 runs with AOC too (see PATCH 65).
do   -- PATCH 204: its locals stay in this block (the main chunk may hold at most 200 locals)
local function fix_place_turned_envelope()
   if not opted_in('stonehearth_expanded_place_turned_envelope', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_place_turned_envelope = 0; default 1)'
   end
   local turn = stonehearth_expanded_ace._place_turn
   local okr, POS = pcall(radiant.mods.require, 'stonehearth.ai.actions.place_carrying_on_structure_adjacent_action')
   if type(turn) ~= 'table' or not okr or type(POS) ~= 'table' or POS.run ~= turn.copy then
      return 'needs PATCH 65 place_on_structure_recheck\'s copy of PlaceItemOnStructureAdjacent:run (it is not in the slot: see that patch\'s line)'
   end
   turn.on = true
   log('place_turned_envelope: on (a placement tests the building-site overlap with the item turned as placed, as the cursor did)')
end
LATE_FIXES.place_turned_envelope = fix_place_turned_envelope
end

-- AOC gameplay fixes, ACE half (docs\aoc_gameplay_fixes_ace.md, branch aoc-gp-ace, 2026-12-05) --------------------------------
-- ACE bugs that AOC fixes and we did not; they change what happens in a game, so each waited for the user's yes (given
-- 2026-12-05, all default on, each with its own switch; a play test follows). Each bug re-read in ACE 0.9.6.21b, 0.9.6.22,
-- 0.9.6.22b and 0.9.6.22c; our own code, no AOC code (AOC was read only to learn which bug an id names). Pairing with
-- AOC (user rule): where both fix a bug, the better fix runs and the other is off at runtime (AOC's settings are never
-- written), in either load order; where ours would have to knock out AOC fixes of other bugs, AOC's runs. Each block
-- says which case it is.

-- PATCH 206 (GAMEPLAY, the user's yes 2026-12-05; on unless mods.stonehearth.stonehearth_expanded_level_titles_event = 0; V-1375)
-- ACE's JobComponent:level_up (monkey_patches/ace_job_component.lua:162-249, the same in 0.9.6.21b-22c) records the
-- hearthling's total level with StatisticsComponent:set_stat('totals', 'levels', ...) (:173). set_stat
-- (statistics_component.lua:38-40) sends no stonehearth_ace:stat_changed, unlike increment_stat (:43-50, :79-87), and the
-- titles component gives titles only on that event (titles_component.lua:19, :225-235). The six population titles of
-- totals / levels (data/titles/population_titles.json: total level 6, 11, 16, 31, 61, 91) were never given. Now, after
-- ACE's level_up, when the statistic holds the new total level, the event set_stat leaves out is sent (ACE's own
-- _trigger_on_changed, async as increment_stat sends it); the titles component then gives every rank that level reached
-- (ACE's rule for numbers). A hearthling of an older save gets its level titles at its next level-up. Single player and
-- multiplayer alike.
-- PATCH 73 (level_cap_on_big_xp) calls the class's level_up as it is at each level-up, so it calls this one.
-- With AOC: its V-1375 (aoc/patches/v1375_leveltitles.lua, nothing else in that file) is the same fix, single player
-- only; ours does it in multiplayer too, so ours runs. Ours first: AOC's pin of ACE's level_up sees ours and skips its
-- V-1375. AOC first: ours takes the slot (goes around ACE's own level_up, read from ACE's monkey-patch module), so AOC's
-- wrapper is no longer called.
do   -- PATCH 206: its locals stay in this block (the main chunk may hold at most 200 locals)
local JOB_FILE_206 = 'stonehearth_ace/monkey_patches/ace_job_component.lua'
local STATS_FILE_206 = 'stonehearth_ace/components/statistics/statistics_component.lua'

local function fix_level_titles_event()
   if not opted_in('stonehearth_expanded_level_titles_event', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_level_titles_event = 0; default 1)'
   end
   local okj, JC = pcall(radiant.mods.require, 'stonehearth.components.job.job_component')
   if not okj or type(JC) ~= 'table' then
      return 'JobComponent not found'
   end
   local oks, SC = pcall(radiant.mods.require, 'stonehearth_ace.components.statistics.statistics_component')
   if not oks or type(SC) ~= 'table' or not same_span(SC.set_stat, STATS_FILE_206, 38, 40)
         or not same_span(SC._trigger_on_changed, STATS_FILE_206, 79, 87) then
      return 'StatisticsComponent set_stat / _trigger_on_changed are not the ACE 0.9.6.21b-0.9.6.22c ones (' .. STATS_FILE_206 .. ':38-40, 79-87)'
   end
   local ace_level_up, over_aoc = JC.level_up, false
   if aoc_holds(ace_level_up, 'v1375_leveltitles.lua') then
      local okm, ACEJ = pcall(radiant.mods.require, 'stonehearth_ace.monkey_patches.ace_job_component')
      ace_level_up = okm and type(ACEJ) == 'table' and rawget(ACEJ, 'level_up') or nil
      if not same_span(ace_level_up, JOB_FILE_206, 162, 249) then
         return 'AOC\'s V-1375 holds JobComponent:level_up and ACE\'s own level_up is not the ACE 0.9.6.21b-0.9.6.22c one (' .. JOB_FILE_206 .. ':162-249)'
      end
      over_aoc = true
   elseif not same_span(ace_level_up, JOB_FILE_206, 162, 249) then
      return 'JobComponent:level_up is not the ACE 0.9.6.21b-0.9.6.22c one (' .. JOB_FILE_206 .. ':162-249)'
   end
   local n = { sent = 0 }
   stonehearth_expanded_ace._level_titles_event = n                    -- (offline test)
   local ran = first_run('level_titles_event')
   JC.level_up = function(self, ...)
      ace_level_up(self, ...)                                         -- (ACE's level_up returns nothing)
      local sv = rawget(self, '_sv')
      local total = sv and sv.total_level
      local entity = rawget(self, '_entity')
      local stats = type(total) == 'number' and entity and entity:is_valid() and entity:get_component('stonehearth_ace:statistics')
      if stats and stats:get_stat('totals', 'levels') == total then   -- what ACE's line 173 just wrote
         stats:_trigger_on_changed('totals', 'levels', total)
         n.sent = n.sent + 1
         ran()
      end
   end
   log('level_titles_event: on (a level-up tells the titles the new total level, so the level titles are given)'
         .. (over_aoc and '; AOC loaded first: ours took JobComponent:level_up, AOC\'s V-1375 there is off' or ''))
end
LATE_FIXES.level_titles_event = fix_level_titles_event
end

-- PATCH 207 (GAMEPLAY, the user's yes 2026-12-05; on unless mods.stonehearth.stonehearth_expanded_consumable_ready_check = 0; V-1486)
-- ACE's UseEquippedConsumable (ai/actions/use_equipped_consumable_action.lua, the same file in 0.9.6.21b-22c) readies
-- itself when the equipped consumable reports it is usable (:22-39): it keeps the item it saw (_equipped_consumable,
-- :55-75) and the condition check the event handed over (_recheck_fn). Its run (:124-136) then uses whatever item is in
-- the slot at that moment and does not ask the condition again. Ready and run can be apart (combat, other work first),
-- so a hearthling healed in between still drank its healing potion, and a potion swapped into the slot (an antidote for
-- a healing potion) was drunk with no need. Now, before the use, the item in the slot must be the one the action readied
-- with and the condition (when there is one) must still hold; else nothing is used and the run ends. The action is
-- then no longer ready (ACE's own flag; its _unready_up is not called, because the engine takes clear_think_output only
-- while an action thinks or is ready, not while it runs), and the next usable event readies it again as in ACE.
-- A run without an item, without a readied item or without a condition keeps ACE's path.
-- PATCH 46 (consumable_use_once): this goes around its copy of run (or around ACE's run with 46 off).
-- With AOC: its V-1486 (aoc/patches/v1486_potioncheck.lua) is the same check, single player only, and it calls
-- _unready_up while the action runs (the engine logs a bad unit transition and ignores it); ours does neither, so ours
-- runs. AOC's V-1486 wraps whatever run is live, without a pin:
--   ours first: AOC's V-608 (PATCH 46's twin) skips at its pin, and AOC's V-1486 goes over ours; at the first game loop
--   ours is put back into the slot (AOC's V-1486 off);
--   AOC first: its V-1486 sits over its V-608. With PATCH 46's switch on, ours takes the slot with its own copy of ACE's
--   run in PATCH 46's order (both AOC twins off: ours fixes both bugs); ACE's run is gone from the slot then, so the ACE
--   version (0.9.6.22c or older) and ACE's functions around it are checked instead. With PATCH 46 off, AOC's run stays.
--   AOC first with only its V-608 in the slot: ours goes around it (PATCH 46 / V-608: the first one loaded runs).
do   -- PATCH 207: its locals stay in this block (the main chunk may hold at most 200 locals)
local UEC_FILE_207 = 'stonehearth_ace/ai/actions/use_equipped_consumable_action.lua'

-- why the run must not use the item in the slot now, or nil
local function not_ready_reason(self, entity)
   local equipment = entity and entity:get_component('stonehearth:equipment')
   local item = equipment and equipment:get_item_in_slot('consumable')
   if not item then
      return nil                                                       -- ACE's run does nothing either
   end
   local readied = rawget(self, '_equipped_consumable')
   if readied ~= nil and (not readied:is_valid() or readied:get_id() ~= item:get_id()) then
      return 'swapped'
   end
   local recheck = rawget(self, '_recheck_fn')
   if type(recheck) == 'function' then
      local ok, still = pcall(recheck)
      if ok and not still then
         return 'not_needed'
      end
   end
   return nil
end

local function fix_consumable_ready_check()
   if not opted_in('stonehearth_expanded_consumable_ready_check', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_consumable_ready_check = 0; default 1)'
   end
   local UEC = load_action({ 'stonehearth_ace:actions:use_equipped_consumable', UEC_FILE_207 })
   if type(UEC) ~= 'table' then
      return 'UseEquippedConsumable not found'
   end
   -- what ACE keeps while ready: the readied item and the condition check (read above)
   if not same_span(UEC.start_thinking, UEC_FILE_207, 13, 20) or not same_span(UEC._on_equipped_consumable_usable, UEC_FILE_207, 22, 39)
         or not same_span(UEC._update_equipped_consumable, UEC_FILE_207, 55, 75) or not same_span(UEC._ready_up, UEC_FILE_207, 77, 83) then
      return 'UseEquippedConsumable is not the ACE 0.9.6.21b-0.9.6.22c one (' .. UEC_FILE_207 .. ':13-20, 22-39, 55-75, 77-83)'
   end
   local okl, ConsumablesLib = pcall(radiant.mods.require, 'stonehearth.ai.lib.consumables_lib')
   if not okl or type(ConsumablesLib) ~= 'table' or type(ConsumablesLib.use_consumable) ~= 'function' then
      return 'ConsumablesLib not found'
   end
   local inner, took = UEC.run, nil
   local use_once_run = stonehearth_expanded_ace._consumable_use_once_run   -- PATCH 46's copy, when it holds the slot
   if use_once_run ~= nil and inner == use_once_run then
      took = nil
   elseif same_span(inner, UEC_FILE_207, 124, 136) or aoc_holds(inner, 'v608_potiononce.lua') then
      took = nil
   elseif aoc_holds(inner, 'v1486_potioncheck.lua') then
      if not opted_in('stonehearth_expanded_consumable_use_once', 1) then
         return aoc_watch.add('consumable_ready_check', 'V-1486', 'UseEquippedConsumable:run', 'v1486_potioncheck.lua',
               function() return UEC.run end)
      end
      local v = ace_version()
      if not v or (compare_versions(v, '0.9.6.22c') or 1) > 0 or not same_span(UEC._destroy_listeners, UEC_FILE_207, 113, 122) then
         return 'AOC\'s V-1486 holds UseEquippedConsumable:run and this ACE (' .. tostring(v) .. ') is not 0.9.6.22c or older: ACE\'s run cannot be checked'
      end
      inner = function(self, ai, entity, args)                         -- ACE 124-136 in PATCH 46's order (item removed before its effect)
         local equipment_comp = entity:get_component('stonehearth:equipment')
         local consumable = equipment_comp and equipment_comp:get_item_in_slot('consumable')
         if consumable then
            if ConsumablesLib.use_consumable(consumable, entity, entity) then
               local data = ConsumablesLib.get_consumable_data(consumable)
               local use_effect = data and data.use_effect
               radiant.entities.destroy_entity(consumable)
               if use_effect then
                  ai:execute('stonehearth:run_effect', { effect = use_effect })
               end
            end
         end
      end
      took = 'AOC loaded first: ours took UseEquippedConsumable:run with its own copy of ACE\'s run in PATCH 46\'s order; AOC\'s V-1486 / V-608 there are off'
   else
      return 'UseEquippedConsumable:run is neither ACE\'s (' .. UEC_FILE_207 .. ':124-136) nor PATCH 46\'s copy'
   end
   local n = { checked = 0, swapped = 0, not_needed = 0 }
   stonehearth_expanded_ace._consumable_ready_check = n                 -- (offline test)
   local ran = first_run('consumable_ready_check')
   local report = every_minute('consumable_ready_check', function()
      return string.format('%d equipped consumables not used: %d another item was in the slot, %d no longer needed (ACE: used)',
         n.swapped + n.not_needed, n.swapped, n.not_needed)
   end)
   local ours
   ours = function(self, ai, entity, args)
      n.checked = n.checked + 1
      local why = not_ready_reason(self, entity)
      if why then
         n[why] = n[why] + 1
         ran()
         report()
         self._ready = false                                           -- ACE's flag (_unready_up's call is not allowed while running)
         return
      end
      return inner(self, ai, entity, args)
   end
   UEC.run = ours
   if rawget(_G, 'aoc') ~= nil and type(radiant.on_game_loop_once) == 'function' then
      radiant.on_game_loop_once('stonehearth_expanded_ace consumable_ready_check (AOC)', function()
         if UEC.run ~= ours and aoc_holds(UEC.run, 'v1486_potioncheck.lua') then
            UEC.run = ours
            log('consumable_ready_check: AOC\'s V-1486 went over ours after our install: ours is back in UseEquippedConsumable:run (AOC\'s V-1486 off)')
         end
      end)
   end
   log('consumable_ready_check: on (an equipped consumable is used only while it is the readied one and still needed)'
         .. (took and ('; ' .. took) or ''))
end
LATE_FIXES.consumable_ready_check = fix_consumable_ready_check
end

-- PATCH 208 (GAMEPLAY: CPU, and what a hauler is offered; the user's yes 2026-12-05; on unless
-- mods.stonehearth.stonehearth_expanded_errand_valid_window = 0; V-1104, docs\aoc_vanilla_bugs.md C8)
-- ACE's RestockDirector:_is_errand_valid (services/server/inventory/restock_director.lua:950-970; 0.9.6.21b 940-960)
-- remembers when it last found an errand valid and answers true without looking again while
-- now - stamp <= ERRAND_VALIDITY_CACHE_EXPIRY_SEC (20). now is radiant.gamestate.now(), game milliseconds, so the 20 s
-- window was 20 ms (less than a tick): every hauler that looked for a restock errand validated every errand from
-- scratch, the topology query between item and storage the dearest part (0.45 % of the server thread on a large save).
-- ACE's answer inside its window (true, nothing checked) would, over 20 game seconds, hand out errands whose item was
-- stored meanwhile (an input bin's errand delivered first) or whose storage changed its filter. So the window now is
-- 20 game seconds and inside it only the topology query is skipped: the item and the storage must still exist, the item
-- must still pass the restock predicate and the errand's own filter, and the storage must still have the errand's
-- filter. Anything failing there gets ACE's full check (which then prunes it as before). Each hauler still checks that
-- it can reach the item (take_errand_to_consider). What changes: a wall built between an item and its storage is seen
-- up to 20 game seconds later (the errand's hauler then fails it, as ACE handles a lost path).
-- Our own copy of ACE's function (ACE's window test would answer true inside ACE's 20 ms after ours said no).
-- With AOC: its V-1104 (aoc/patches/v1104_validwindow.lua; its V-1381 follow-up in the same wrapper is a fix of its own
-- V-1104 window, which ours does not have) does the same; ours runs in multiplayer too. Ours first: AOC's pin of ACE's
-- function skips V-1104. AOC first: ours takes the slot (our copy; ACE's file checked through the functions next to it).
do   -- PATCH 208: its locals stay in this block (the main chunk may hold at most 200 locals)
local RD_FILE_208 = 'stonehearth_ace/services/server/inventory/restock_director.lua'

local function fix_errand_valid_window()
   if not opted_in('stonehearth_expanded_errand_valid_window', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_errand_valid_window = 0; default 1)'
   end
   local okr, RD = pcall(radiant.mods.require, 'stonehearth.services.server.inventory.restock_director')
   if not okr or type(RD) ~= 'table' then
      return 'RestockDirector not found'
   end
   local okc, constants = pcall(radiant.mods.require, 'stonehearth.constants')
   local rdc = okc and type(constants) == 'table' and type(constants.inventory) == 'table' and constants.inventory.restock_director
   local window_s = type(rdc) == 'table' and rdc.ERRAND_VALIDITY_CACHE_EXPIRY_SEC
   if type(window_s) ~= 'number' then
      return 'constants.inventory.restock_director.ERRAND_VALIDITY_CACHE_EXPIRY_SEC not found'
   end
   local over_aoc = aoc_holds(RD._is_errand_valid, 'v1104_validwindow.lua')
   if over_aoc then
      if not (same_span(RD.get_errand, RD_FILE_208, 137, 139)
              and (same_span(RD._rate_errand_for_entity_location, RD_FILE_208, 972, 979)
                   or same_span(RD._rate_errand_for_entity_location, RD_FILE_208, 962, 969))) then
         return 'AOC\'s V-1104 holds RestockDirector:_is_errand_valid and ACE\'s file is not 0.9.6.21b-0.9.6.22c\'s (' .. RD_FILE_208
               .. ':137-139, 962-969 / 972-979)'
      end
   elseif not same_span(RD._is_errand_valid, RD_FILE_208, 950, 970, 940, 960) then
      return 'RestockDirector:_is_errand_valid is not the ACE 0.9.6.21b-0.9.6.22c one (' .. RD_FILE_208 .. ':940-960 / 950-970)'
   end
   local window_ms = window_s * 1000
   local gamestate_now = radiant.gamestate.now
   local n = { inside = 0, full = 0, recheck_failed = 0 }
   stonehearth_expanded_ace._errand_valid_window = n                    -- (offline test)
   local ran = first_run('errand_valid_window')
   RD._is_errand_valid = function(self, errand_id, errand)            -- ACE 950-970, the window in milliseconds
      local errand_last_validated = rawget(self, '_errand_last_validated')
      local timestamp = rawget(errand_last_validated, errand_id)
      local now = gamestate_now()
      local main_item = rawget(errand, 'main_item')
      local storage = rawget(errand, 'storage')
      local ai_service = rawget(stonehearth, 'ai')
      local fast_call_filter_fn = ai_service.fast_call_filter_fn
      if timestamp and now - timestamp <= window_ms then
         -- [stonehearth_expanded] inside the window: everything but the topology query
         if main_item and main_item:is_valid() and storage and storage:is_valid()
               and fast_call_filter_fn(ai_service, self._is_restockable_predicate, main_item)
               and self._storage_filters[storage:get_id()] == rawget(errand, 'filter_key')
               and fast_call_filter_fn(ai_service, rawget(errand, 'filter_fn'), main_item) then
            n.inside = n.inside + 1
            ran()
            return true
         end
         n.recheck_failed = n.recheck_failed + 1
      end
      n.full = n.full + 1
      local result = fast_call_filter_fn(ai_service, self._is_restockable_predicate, main_item)
         and self:_are_reachable(main_item, storage)
         and self._storage_filters[storage:get_id()] == rawget(errand, 'filter_key')
         and fast_call_filter_fn(ai_service, rawget(errand, 'filter_fn'), main_item)
      if result then
         rawset(errand_last_validated, errand_id, now)
      end
      return result
   end
   log(string.format('errand_valid_window: on (a restock errand found valid skips the topology query for %d game seconds%s)',
         window_s, over_aoc and '; AOC loaded first: ours took RestockDirector:_is_errand_valid, AOC\'s V-1104 there is off' or ''))
end
LATE_FIXES.errand_valid_window = fix_errand_valid_window
end

-- PATCH 209 (GAMEPLAY, the user's yes 2026-12-05; on unless mods.stonehearth.stonehearth_expanded_npc_entity_gear = 0; V-665)
-- Two ACE campaign NPCs list their gear in their entity file under a bare "equipment" entry (slot -> list of uris):
-- Thorulf (entities/npc/bonecarving/male/thorulf.json: a bow) and Karuna (entities/npc/mountain_folk/female/karuna.json:
-- an iron axe and a light iron shield). Nothing reads that entry: the equipment component reads "items" (stock
-- equipment_component.lua:10-17), jobs leave NPC gear to the game master (ACE job_component :277-280), and the game
-- master equips from the spawn info's or tuning file's "equipment" only (game_master_lib.lua:259-279), which their camps
-- (setting_camp.json, spawn_dwarf_entities.json) do not have. Both spawned unarmed. Now, after ACE's create_citizens
-- (monkey_patches/ace_game_master_lib.lua:9-50) made new citizens from a population (no tuning file, no equipment in
-- the spawn info), each one whose entity file has such an entry gets those pieces the way the game master's tuning path
-- equips (EquipmentComponent:equip_item). Only an entry with one candidate is used (no random draw added), and a slot
-- that is already filled is left alone. NPCs already in a save keep what they have.
-- With AOC: its V-665 (aoc/patches/v665_npcgear.lua, nothing else in that file) does the same, single player only; ours
-- runs in multiplayer too. AOC has no pin there: ours first, AOC's V-665 goes around ours and finds every slot filled
-- (it adds nothing); AOC first, ours takes the slot (goes around ACE's own create_citizens, read from ACE's module).
do   -- PATCH 209: its locals stay in this block (the main chunk may hold at most 200 locals)
local GML_FILE_209 = 'stonehearth_ace/monkey_patches/ace_game_master_lib.lua'

-- the gear an entity file lists under its bare "equipment" entry, equipped; returns how many pieces
local function gear_from_entity_file(citizen, n)
   local spec = radiant.entities.get_component_data(citizen, 'equipment')
   if type(spec) ~= 'table' then
      return 0
   end
   local equipment, put = nil, 0
   for _, entry in pairs(spec) do
      local uri = entry
      if type(entry) == 'table' then
         uri = #entry == 1 and entry[1] or nil                          -- one candidate only (no random draw)
      end
      local piece = type(uri) == 'string' and radiant.entities.get_component_data(uri, 'stonehearth:equipment_piece')
      local slot = type(piece) == 'table' and piece.slot
      if type(slot) ~= 'string' then
         n.skipped = n.skipped + 1
      else
         equipment = equipment or citizen:add_component('stonehearth:equipment')
         if equipment:get_item_in_slot(slot) then
            n.slot_filled = n.slot_filled + 1
         else
            equipment:equip_item(uri)
            put = put + 1
         end
      end
   end
   return put
end

local function fix_npc_entity_gear()
   if not opted_in('stonehearth_expanded_npc_entity_gear', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_npc_entity_gear = 0; default 1)'
   end
   local okg, G = pcall(radiant.mods.require, 'stonehearth.lib.game_master.game_master_lib')
   if not okg or type(G) ~= 'table' then
      return 'game_master_lib not found'
   end
   local ace_create, over_aoc = G.create_citizens, false
   if aoc_holds(ace_create, 'v665_npcgear.lua') then
      local okm, ACEG = pcall(radiant.mods.require, 'stonehearth_ace.monkey_patches.ace_game_master_lib')
      ace_create = okm and type(ACEG) == 'table' and rawget(ACEG, 'create_citizens') or nil
      if not same_span(ace_create, GML_FILE_209, 9, 50) then
         return 'AOC\'s V-665 holds game_master_lib.create_citizens and ACE\'s own is not the ACE 0.9.6.21b-0.9.6.22c one (' .. GML_FILE_209 .. ':9-50)'
      end
      over_aoc = true
   elseif not same_span(ace_create, GML_FILE_209, 9, 50) then
      return 'game_master_lib.create_citizens is not the ACE 0.9.6.21b-0.9.6.22c one (' .. GML_FILE_209 .. ':9-50)'
   end
   local n = { geared = 0, pieces = 0, skipped = 0, slot_filled = 0 }
   stonehearth_expanded_ace._npc_entity_gear = n                        -- (offline test)
   local ran = first_run('npc_entity_gear')
   G.create_citizens = function(population, info, origin, ctx)
      local citizens = ace_create(population, info, origin, ctx)
      if type(info) == 'table' and info.from_population ~= nil and info.tuning == nil and info.equipment == nil
            and type(citizens) == 'table' then
         for _, citizen in ipairs(citizens) do
            if citizen and citizen:is_valid() then
               local put = gear_from_entity_file(citizen, n)
               if put > 0 then
                  n.geared = n.geared + 1
                  n.pieces = n.pieces + put
                  ran()
                  log(string.format('npc_entity_gear: %s got %d piece(s) of the gear its entity file lists', tostring(citizen), put))
               end
            end
         end
      end
      return citizens
   end
   log('npc_entity_gear: on (a campaign NPC made from a population gets the gear its entity file lists: Thorulf, Karuna)'
         .. (over_aoc and '; AOC loaded first: ours took game_master_lib.create_citizens, AOC\'s V-665 there is off' or ''))
end
LATE_FIXES.npc_entity_gear = fix_npc_entity_gear
end

-- PATCH 210 (GAMEPLAY: what shops offer; the user's yes 2026-12-05; on unless mods.stonehearth.stonehearth_expanded_shop_alias_targets = 0; V-648)
-- ACE's trader shop files name 16 item aliases that no manifest registers (checked against the stock and ACE manifests
-- of 0.9.6.21b-0.9.6.22c; 51 item lists in data/gm/campaigns/trader/arcs/encounters/tier_1-3_shops): the containers
-- under their old names (ACE registers them as containers:*), the oak / juniper / pine logs under ACE's namespace (they
-- are stock aliases), millet bales under food:wheat (registered as food:millet), boar jerky misspelt, bear and cougar
-- jerky under the stock namespace (ACE's), and "fox jerky" (the one fox jerky is the red fox's). Such an alias converts to
-- no path, so the shop's matcher never matched it and those goods were never stocked. Now PATCH 2's matcher, where
-- an alias of this list converts to nothing, uses its registered target. A pair is used only while its alias still
-- converts to nothing and its target to a path (checked at load), so an ACE that fixes its data (or a mod that registers
-- the old name) takes the pair out by itself. Rarity, material filters, quantities and prices are the shop's own.
-- Lives in PATCH 2 (shop_stock_lookup). With AOC: PATCH 2 stands down for AOC's V-355 (the better fix of that cost) and
-- AOC's V-648 (aoc/patches/v648_shopalias.lua, the same fix, inside V-355) is the one used; ours would have to knock out
-- AOC's V-355 / V-1132 (other bugs) to run, so it stands down too (AOC's V-648 is single player only).
do   -- PATCH 210: its locals stay in this block (the main chunk may hold at most 200 locals)
-- unregistered alias in ACE's shop files -> the registered alias of that item (our own reading of the manifests)
local SHOP_ALIAS_TARGETS = {
   ['stonehearth_ace:amphora'] = 'stonehearth_ace:containers:amphora',
   ['stonehearth_ace:amphora_blue'] = 'stonehearth_ace:containers:amphora_blue',
   ['stonehearth_ace:amphora_green'] = 'stonehearth_ace:containers:amphora_green',
   ['stonehearth_ace:amphora_red'] = 'stonehearth_ace:containers:amphora_red',
   ['stonehearth_ace:barrel'] = 'stonehearth_ace:containers:barrel',
   ['stonehearth_ace:barrel_small'] = 'stonehearth_ace:containers:barrel:small',
   ['stonehearth_ace:tank'] = 'stonehearth_ace:containers:tank',
   ['stonehearth_ace:tank_small'] = 'stonehearth_ace:containers:tank:small',
   ['stonehearth_ace:food:wheat:millet_bale'] = 'stonehearth_ace:food:millet:millet_bale',
   ['stonehearth_ace:resources:wood:oak_log'] = 'stonehearth:resources:wood:oak_log',
   ['stonehearth_ace:resources:wood:juniper_log'] = 'stonehearth:resources:wood:juniper_log',
   ['stonehearth_ace:resources:wood:pine_log'] = 'stonehearth:resources:wood:pine_log',
   ['stonehearth:boarjerky'] = 'stonehearth:boar_jerky',
   ['stonehearth:bear_jerky'] = 'stonehearth_ace:bear_jerky',
   ['stonehearth:cougar_jerky'] = 'stonehearth_ace:cougar_jerky',
   ['stonehearth:fox_jerky'] = 'stonehearth:red_fox_jerky',
}

local function fix_shop_alias_targets()
   if not opted_in('stonehearth_expanded_shop_alias_targets', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_shop_alias_targets = 0; default 1)'
   end
   if rawget(_G, 'aoc') ~= nil then
      return aoc_watch.add('shop_alias_targets', 'V-648 (inside its V-355)', 'Shop:_item_matches_inventory_spec', 'v355_shop_uri.lua',
            function() return radiant.mods.require('stonehearth.services.server.shop.shop')._item_matches_inventory_spec end)
   end
   if not stonehearth_expanded_ace._shop_stock_lookup_on then
      return 'needs PATCH 2 shop_stock_lookup (its matcher is where the aliases are converted; see its line)'
   end
   local convert = radiant.resources.convert_to_canonical_path
   local armed, count, kept = {}, 0, {}
   for alias, target in pairs(SHOP_ALIAS_TARGETS) do
      local oka, from = pcall(convert, alias)
      local okt, to = pcall(convert, target)
      if oka and from == nil and okt and to ~= nil then
         armed[alias] = target
         count = count + 1
      else
         kept[#kept + 1] = alias
      end
   end
   if count == 0 then
      return 'none of the 16 aliases is broken any more (or no target resolves): nothing to do'
   end
   table.sort(kept)
   local n = { converted = 0 }
   stonehearth_expanded_ace._shop_alias_targets_n = n                   -- (offline test)
   local ran = first_run('shop_alias_targets')
   stonehearth_expanded_ace._shop_alias_targets = function(alias)       -- PATCH 2 asks this for an alias that converts to nothing
      local target = armed[alias]
      if target then
         n.converted = n.converted + 1
         ran()
         return convert(target)
      end
      return nil
   end
   log(string.format('shop_alias_targets: on (%d unregistered ACE shop aliases are matched as their registered items%s)',
         count, #kept > 0 and ('; left as they are: ' .. table.concat(kept, ', ')) or ''))
end
LATE_FIXES.shop_alias_targets = fix_shop_alias_targets
end

-- PATCH 212 (GAMEPLAY, multiplayer; the user's yes 2026-12-05; on unless mods.stonehearth.stonehearth_expanded_host_only_settings = 0; V-121)
-- ACE marks some gameplay settings host_only (data/gameplay_settings/gameplay_settings.json: limit_network_data,
-- water_signal_update_frequency, auto_save_*) and only hides them from guests in the settings screen (settings.js:1203).
-- The server keeps every player's settings, host-only ones included: each client uploads all of its settings at load
-- (services/client/gameplay_settings/gameplay_settings_service.lua:40-52) and on every OK, and
-- AceClientStateService:get_client_gameplay_setting (monkey_patches/ace_client_state_service.lua:10-18) answers each
-- player's own value. So a guest's own limit_network_data (from its single-player games) decided how its storages are
-- sent (ace_storage_component.lua:711-717), and the handler limit_network_data_setting_changed
-- (call_handlers/settings_call_handler.lua:46-49) changed the host's network setting for any caller (its neighbour
-- water_signal_update_frequency_setting_changed, :59-63, checks the host; this one does not). Now a host-only setting
-- is read from the host's settings for every player (an NPC faction, which has no settings, keeps ACE's default), and
-- that handler does nothing for a guest. The host-only list is
-- read from ACE's settings file (alias stonehearth_ace:data:modded_settings) at load. Single player: unchanged.
-- With AOC: its V-121 (aoc/patches/v121_hostauth.lua) works on the writes instead (strips a guest's host-only values
-- from its uploads, rejects guests in those handlers). The two touch different functions except the handler, and they
-- decide the same: with both, a guest's host-only values are ignored either way and the handler refuses guests twice.
-- AOC's cannot be turned off alone without copies of four ACE call-handler functions, for no change in what happens, so
-- both run (no double effect).
do   -- PATCH 212: its locals stay in this block (the main chunk may hold at most 200 locals)
local CSS_FILE_212 = 'stonehearth_ace/monkey_patches/ace_client_state_service.lua'
local SCH_FILE_212 = 'stonehearth_ace/call_handlers/settings_call_handler.lua'

local function host_player_id()
   local ok, id = pcall(_radiant.sim.get_host_player_id)
   if ok and type(id) == 'string' and id ~= '' then
      return id
   end
   return nil                                                         -- unknown: nothing is refused or redirected
end

local function fix_host_only_settings()
   if not opted_in('stonehearth_expanded_host_only_settings', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_host_only_settings = 0; default 1)'
   end
   local okc, CSS = pcall(radiant.mods.require, 'stonehearth.services.server.client_state.client_state_service')
   if not okc or type(CSS) ~= 'table' or not same_span(CSS.get_client_gameplay_setting, CSS_FILE_212, 10, 18) then
      return 'ClientStateService:get_client_gameplay_setting is not the ACE 0.9.6.21b-0.9.6.22c one (' .. CSS_FILE_212 .. ':10-18)'
   end
   local okh, SCH = pcall(radiant.mods.require, 'stonehearth_ace.call_handlers.settings_call_handler')
   local limit_fn = okh and type(SCH) == 'table' and SCH.limit_network_data_setting_changed
   if not (aoc_holds(limit_fn, 'v121_hostauth.lua') or same_span(limit_fn, SCH_FILE_212, 46, 49)) then
      return 'SettingsCallHandler:limit_network_data_setting_changed is not the ACE 0.9.6.21b-0.9.6.22c one (' .. SCH_FILE_212 .. ':46-49)'
   end
   local okj, schema = pcall(radiant.resources.load_json, 'stonehearth_ace:data:modded_settings', true, false)
   local host_only, count = {}, 0
   if okj and type(schema) == 'table' then
      for mod, settings in pairs(schema) do
         if type(settings) == 'table' then
            for field, spec in pairs(settings) do
               if type(spec) == 'table' and spec.host_only == true then
                  host_only[mod] = host_only[mod] or {}
                  host_only[mod][field] = true
                  count = count + 1
               end
            end
         end
      end
   end
   if count == 0 then
      return 'no host-only setting found in stonehearth_ace:data:modded_settings'
   end
   local n = { host_read = 0, refused = 0 }
   stonehearth_expanded_ace._host_only_settings = n                     -- (offline test)
   local ran = first_run('host_only_settings')
   local ace_get = CSS.get_client_gameplay_setting
   CSS.get_client_gameplay_setting = function(self, player_id, mod, field, default)
      local fields = host_only[mod]
      if fields and fields[field] then
         local host = host_player_id()
         -- a player with a client state (ACE's own call below makes it as ACE would); an NPC faction has none and keeps
         -- ACE's answer (the default)
         if host and player_id ~= host and self:get_client_state(player_id) ~= nil then
            n.host_read = n.host_read + 1
            ran()
            return ace_get(self, host, mod, field, default)
         end
      end
      return ace_get(self, player_id, mod, field, default)
   end
   SCH.limit_network_data_setting_changed = function(self, session, response, ...)
      local host = host_player_id()
      if host and not (session and session.player_id == host) then     -- as ACE's water_signal handler (:59-63)
         n.refused = n.refused + 1
         log(string.format('host_only_settings: %s is not the host: its limit_network_data change is ignored', tostring(session and session.player_id)))
         return
      end
      return limit_fn(self, session, response, ...)
   end
   log(string.format('host_only_settings: on (%d host-only settings are the host\'s for every player; a guest cannot change the host\'s network setting)', count))
end
LATE_FIXES.host_only_settings = fix_host_only_settings
end

-- PATCH 213 (GAMEPLAY, multiplayer; the user's yes 2026-12-05; on unless mods.stonehearth.stonehearth_expanded_title_criteria_sender = 0; V-119)
-- ACE's settings screen sends title_selection_criteria_changed at every OK, changed or not (settings.js:640-650). The
-- handler (call_handlers/settings_call_handler.lua:42-44) drops the session and triggers the global event with the
-- sender's criterion; every titles component listens (titles_component.lua:20) and _select_new_title (:163-191)
-- re-selects its entity's title with that criterion, whoever owns it. In multiplayer one player's OK re-selected every
-- other player's titles with the sender's criterion (and undid their own picks). Now, while ACE's handler triggers (the
-- trigger is synchronous), the sender is known, and a criterion re-selection of an entity of another player's kingdom
-- does nothing; the sender's own entities, NPC factions' entities, a newly earned title (no criterion) and an event
-- not sent by that handler are ACE's. Single player: unchanged.
-- With AOC: its V-119 title part (aoc/patches/v119_settings_apply.lua; the same file has an opt-in, default-off
-- settings no-op of another function) applies the same rule to the same two functions. Ours does not pin out AOC's
-- (either may sit under the other) and the two decide the same, so both run (no double effect); turning AOC's off
-- would need copies of both ACE functions for no change in what happens.
do   -- PATCH 213: its locals stay in this block (the main chunk may hold at most 200 locals)
local SCH_FILE_213 = 'stonehearth_ace/call_handlers/settings_call_handler.lua'
local TITLES_FILE_213 = 'stonehearth_ace/components/titles/titles_component.lua'

local function fix_title_criteria_sender()
   if not opted_in('stonehearth_expanded_title_criteria_sender', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_title_criteria_sender = 0; default 1)'
   end
   local okh, SCH = pcall(radiant.mods.require, 'stonehearth_ace.call_handlers.settings_call_handler')
   local handler = okh and type(SCH) == 'table' and SCH.title_selection_criteria_changed
   if not (aoc_holds(handler, 'v119_settings_apply.lua') or same_span(handler, SCH_FILE_213, 42, 44)) then
      return 'SettingsCallHandler:title_selection_criteria_changed is not the ACE 0.9.6.21b-0.9.6.22c one (' .. SCH_FILE_213 .. ':42-44)'
   end
   local okt, TC = pcall(radiant.mods.require, 'stonehearth_ace.components.titles.titles_component')
   local select_title = okt and type(TC) == 'table' and TC._select_new_title
   if not (aoc_holds(select_title, 'v119_settings_apply.lua') or same_span(select_title, TITLES_FILE_213, 163, 191)) then
      return 'TitlesComponent:_select_new_title is not the ACE 0.9.6.21b-0.9.6.22c one (' .. TITLES_FILE_213 .. ':163-191)'
   end
   local sender = nil                                                 -- set only while ACE's handler triggers
   local n = { kept = 0 }
   stonehearth_expanded_ace._title_criteria_sender = n                  -- (offline test)
   local ran = first_run('title_criteria_sender')
   SCH.title_selection_criteria_changed = function(self, session, response, ...)
      local before = sender
      sender = session and session.player_id or nil
      local ok, err = pcall(handler, self, session, response, ...)
      sender = before
      if not ok then
         error(err, 0)
      end
   end
   TC._select_new_title = function(self, criteria_change, title)
      if criteria_change ~= nil and sender ~= nil then
         local entity = rawget(self, '_entity')
         local owner = entity and entity:is_valid() and entity:get_player_id()
         if owner and owner ~= '' and owner ~= sender then
            local okn, npc = pcall(stonehearth.player.is_player_npc, stonehearth.player, owner)
            if okn and npc == false then
               n.kept = n.kept + 1
               ran()
               return                                                 -- another player's kingdom: its titles stay as they are
            end
         end
      end
      return select_title(self, criteria_change, title)
   end
   log('title_criteria_sender: on (a title criterion sent from one player\'s settings re-selects only that player\'s titles)')
end
LATE_FIXES.title_criteria_sender = fix_title_criteria_sender
end

local ORDER = { 'canonical_path_cache', 'shop_stock_lookup', 'fabricate_chunk_once', 'shepherd_door_refresh', 'restock_cache_leak',
                'building_cost_cache', 'skip_full_chunks', 'speed_scaled_waits', 'presence_teardown', 'food_choice_memory',
                'restock_zombie_cleanup', 'workshop_gone_crafter', 'spawn_missing_uri', 'restock_sync_search', 'restock_uncover',
                'restock_full_backpack', 'restock_shared_cache', 'harvest_filter_memo', 'heal_effect_stop', 'restock_probe',
                'ai_destroyed_task_group', 'restock_watchdog_quiet',   -- restock_watchdog_quiet after restock_probe (it wraps the probe's take)
                'stale_target_drop_ace', 'calorie_hourly_ace', 'needs_materials_marker_ace', 'dynasty_gong', 'celebration_music',
                'drop_all_once', 'reembark_missing_mod', 'job_index_not_entity', 'ingredient_no_conversation', 'miner_near_ladder',
                'backpack_unload_wait', 'building_leftovers',
                'nearby_search_early_finish',   -- after restock_cache_leak (wraps its __init)
                'follow_attack_order',   -- after stale_target_drop_ace (both wrap ACE's find-target observer)
                'storage_rating_free', 'storage_lease_wake', 'restock_wake_on_space', 'restock_watchdog_spread',
                'best_item_consistent',   -- after food_choice_memory (accepts its wrappers)
                'consumable_use_once', 'cistern_roof_recheck', 'graze_needs_feed',
                'rabbit_chop_length',
                'gift_letter_expiry',
                'gift_letter_expired_repair',   -- after gift_letter_expiry (accepts PATCH 39's activate wrapper)
                'jungle_day_repeat',
                'fabricate_failsafe_wait',   -- after fabricate_chunk_once (PATCH 4 holds the failsafe)
                'wanderer_fallback_restore', 'pasture_feed_spot_ace',
                'path_points_reuse',
                'place_on_structure_recheck', 'storage_dead_entries',
                'swimming_target_skip',   -- after stale_target_drop_ace (accepts its wrapper of the target score)
                'water_merge_level',
                'level_cap_on_big_xp', 'level_cap_repair', 'food_quality_first',
                'water_rain_evaporate',
                'drop_off_bank_after_putdown',   -- before drop_off_delivery_gone (PATCH 99 accepts this copy and wraps it)
                'drop_off_delivery_gone', 'egg_hunt_nil_spot',
                'party_destroy_patrol', 'crafter_info_no_population', 'quest_storage_bulletin_gone',
                'universal_storage_transfer_typo',   -- after storage_dead_entries (other functions of the same controller)
                'craft_order_self_list',
                'faction_destroyed_combat',
                'cleric_heal_unstick',    -- (wraps run / stop; heal_effect_stop wraps _heal of the same classes)
                'healing_item_lease_wake', 'pass_out_off_build_site', 'drop_equipment_off_build_site',
                'idle_drop_grace_ace',
                'combat_probe_kite', 'combat_probe_party_skip',
                'task_start_backpack_ace',
                'backpack_to_storage_ace',   -- after idle_drop_grace_ace (accepts its wrapper)
                'pi_filter_native',
                'kite_path_grid_ace',   -- after combat_probe_kite (accepts its wrappers; the probe pins ACE's own functions)
                'restock_rescan_ace',   -- after backpack_to_storage_ace (accepts its start_thinking gate wrapper)
                'field_sky_rays',
                'mining_tostring_cut',
                'egg_hunt_ladders',
                'projectile_offworld_target', 'fish_trap_setup_destroyed', 'harvest_crop_gone_ace', 'water_top_layer_height_ace',
                'jacko_raycast_require', 'sleep_alarm_sweep_ace', 'reembark_pets_release', 'vine_season_first_model',
                'engineer_recipe_texts', 'elbezar_return_edge',
                'building_demolish_exact_stacks', 'healer_clear_no_patient', 'transform_one_roll', 'maintain_auto_order_items',
                'auto_queue_off_counts', 'pasture_type_old_animals', 'merchant_draw_repeat', 'pet_owner_real_pets',
                'sales_shelf_root_quality', 'combat_rest_until_start',
                'unequip_to_storage',   -- after task_start_backpack_ace and backpack_to_storage_ace (uses their storage machinery)
                'builder_material_rerate',
                'roots_release_after_load', 'skep_timer_saved',
                'restock_extra_items_compact',   -- after restock_cache_leak (works in its copy of the errand function)
                'material_release_costs_changed',   -- after building_cost_cache (accepts its wrappers)
                'fabricate_filter_per_player',   -- after fabricate_chunk_once (accepts its start_thinking wrapper)
                'egg_hunt_spacing',   -- after egg_hunt_nil_spot (its copy of _create_egg holds the spacing cap)
                'egg_hunt_after_load',
                'placement_task_no_catalog', 'vine_walk_ground',
                'place_turned_envelope',   -- after place_on_structure_recheck (lives in its copy)
                'level_titles_event',   -- after level_cap_on_big_xp (PATCH 73 calls the class's level_up, so it calls this one)
                'consumable_ready_check',   -- after consumable_use_once (goes around its copy of run)
                'errand_valid_window', 'npc_entity_gear',
                'shop_alias_targets',   -- after shop_stock_lookup (lives in its matcher)
                'host_only_settings', 'title_criteria_sender' }
local APPLY = {
   canonical_path_cache  = fix_canonical_path_cache,
   shop_stock_lookup     = fix_shop_stock_lookup,
   fabricate_chunk_once  = fix_fabricate_chunk_once,
   shepherd_door_refresh = fix_shepherd_door_refresh,
   restock_cache_leak    = fix_restock_cache_leak,
   building_cost_cache   = fix_building_cost_cache,
   skip_full_chunks      = fix_skip_full_chunks,
   speed_scaled_waits    = fix_speed_scaled_waits,
   presence_teardown     = fix_presence_teardown,
   food_choice_memory    = fix_food_choice_memory,
   restock_zombie_cleanup = fix_restock_zombie_cleanup,
   workshop_gone_crafter = fix_workshop_gone_crafter,
   spawn_missing_uri     = fix_spawn_missing_uri,
   restock_sync_search   = fix_restock_sync_search,
   restock_uncover       = fix_restock_uncover,
   restock_full_backpack = fix_restock_full_backpack,
   restock_shared_cache  = fix_restock_shared_cache,
   harvest_filter_memo   = fix_harvest_filter_memo,
   heal_effect_stop      = fix_heal_effect_stop,
   restock_probe         = fix_restock_probe,
   ai_destroyed_task_group = fix_ai_destroyed_task_group,
   restock_watchdog_quiet = fix_restock_watchdog_quiet,
   stale_target_drop_ace = fix_stale_target_drop_ace,
   calorie_hourly_ace    = fix_calorie_hourly_ace,
   needs_materials_marker_ace = fix_needs_materials_marker_ace,
   dynasty_gong          = fix_dynasty_gong,
   celebration_music     = fix_celebration_music,
   drop_all_once         = fix_drop_all_once,
   reembark_missing_mod  = fix_reembark_missing_mod,
   job_index_not_entity  = fix_job_index_not_entity,
   ingredient_no_conversation = fix_ingredient_no_conversation,
   miner_near_ladder     = fix_miner_near_ladder,
   backpack_unload_wait  = fix_backpack_unload_wait,
   building_leftovers    = fix_building_leftovers,
   nearby_search_early_finish = fix_nearby_search_early_finish,
   follow_attack_order   = fix_follow_attack_order,
   storage_rating_free   = fix_storage_rating_free,
   storage_lease_wake    = fix_storage_lease_wake,
   restock_wake_on_space = fix_restock_wake_on_space,
   restock_watchdog_spread = fix_restock_watchdog_spread,
   best_item_consistent  = fix_best_item_consistent,
   consumable_use_once   = fix_consumable_use_once,
   cistern_roof_recheck  = fix_cistern_roof_recheck,
   graze_needs_feed      = fix_graze_needs_feed,
   rabbit_chop_length    = fix_rabbit_chop_length,
   gift_letter_expiry    = fix_gift_letter_expiry,
   gift_letter_expired_repair = fix_gift_letter_expired_repair,
   jungle_day_repeat     = fix_jungle_day_repeat,
   fabricate_failsafe_wait = fix_fabricate_failsafe_wait,
   wanderer_fallback_restore = fix_wanderer_fallback_restore,
   pasture_feed_spot_ace = fix_pasture_feed_spot_ace,
   path_points_reuse     = fix_path_points_reuse,
   place_on_structure_recheck = fix_place_on_structure_recheck,
   storage_dead_entries  = fix_storage_dead_entries,
   swimming_target_skip  = fix_swimming_target_skip,
   water_merge_level     = fix_water_merge_level,
   level_cap_on_big_xp   = fix_level_cap_on_big_xp,
   level_cap_repair      = fix_level_cap_repair,
   food_quality_first    = fix_food_quality_first,
   water_rain_evaporate  = LATE_FIXES.water_rain_evaporate,
   drop_off_delivery_gone = LATE_FIXES.drop_off_delivery_gone,
   egg_hunt_nil_spot     = LATE_FIXES.egg_hunt_nil_spot,
   party_destroy_patrol  = LATE_FIXES.party_destroy_patrol,
   crafter_info_no_population = LATE_FIXES.crafter_info_no_population,
   quest_storage_bulletin_gone = LATE_FIXES.quest_storage_bulletin_gone,
   universal_storage_transfer_typo = LATE_FIXES.universal_storage_transfer_typo,
   craft_order_self_list = LATE_FIXES.craft_order_self_list,
   faction_destroyed_combat = LATE_FIXES.faction_destroyed_combat,
   cleric_heal_unstick   = LATE_FIXES.cleric_heal_unstick,
   healing_item_lease_wake = LATE_FIXES.healing_item_lease_wake,
   pass_out_off_build_site = LATE_FIXES.pass_out_off_build_site,
   drop_equipment_off_build_site = LATE_FIXES.drop_equipment_off_build_site,
   idle_drop_grace_ace   = LATE_FIXES.idle_drop_grace_ace,
   combat_probe_kite     = LATE_FIXES.combat_probe_kite,
   combat_probe_party_skip = LATE_FIXES.combat_probe_party_skip,
   task_start_backpack_ace = LATE_FIXES.task_start_backpack_ace,
   backpack_to_storage_ace = LATE_FIXES.backpack_to_storage_ace,
   pi_filter_native      = LATE_FIXES.pi_filter_native,
   kite_path_grid_ace    = LATE_FIXES.kite_path_grid_ace,
   restock_rescan_ace    = LATE_FIXES.restock_rescan_ace,
   field_sky_rays        = LATE_FIXES.field_sky_rays,
   mining_tostring_cut   = LATE_FIXES.mining_tostring_cut,
   egg_hunt_ladders      = LATE_FIXES.egg_hunt_ladders,
   projectile_offworld_target = LATE_FIXES.projectile_offworld_target,
   fish_trap_setup_destroyed = LATE_FIXES.fish_trap_setup_destroyed,
   harvest_crop_gone_ace = LATE_FIXES.harvest_crop_gone_ace,
   water_top_layer_height_ace = LATE_FIXES.water_top_layer_height_ace,
   jacko_raycast_require = LATE_FIXES.jacko_raycast_require,
   sleep_alarm_sweep_ace = LATE_FIXES.sleep_alarm_sweep_ace,
   reembark_pets_release = LATE_FIXES.reembark_pets_release,
   vine_season_first_model = LATE_FIXES.vine_season_first_model,
   engineer_recipe_texts = LATE_FIXES.engineer_recipe_texts,
   elbezar_return_edge   = LATE_FIXES.elbezar_return_edge,
   building_demolish_exact_stacks = LATE_FIXES.building_demolish_exact_stacks,
   healer_clear_no_patient = LATE_FIXES.healer_clear_no_patient,
   transform_one_roll    = LATE_FIXES.transform_one_roll,
   maintain_auto_order_items = LATE_FIXES.maintain_auto_order_items,
   auto_queue_off_counts = LATE_FIXES.auto_queue_off_counts,
   pasture_type_old_animals = LATE_FIXES.pasture_type_old_animals,
   merchant_draw_repeat  = LATE_FIXES.merchant_draw_repeat,
   pet_owner_real_pets   = LATE_FIXES.pet_owner_real_pets,
   sales_shelf_root_quality = LATE_FIXES.sales_shelf_root_quality,
   combat_rest_until_start = LATE_FIXES.combat_rest_until_start,
   unequip_to_storage    = LATE_FIXES.unequip_to_storage,
   builder_material_rerate = LATE_FIXES.builder_material_rerate,
   roots_release_after_load = LATE_FIXES.roots_release_after_load,
   skep_timer_saved      = LATE_FIXES.skep_timer_saved,
   restock_extra_items_compact = LATE_FIXES.restock_extra_items_compact,
   drop_off_bank_after_putdown = LATE_FIXES.drop_off_bank_after_putdown,
   material_release_costs_changed = LATE_FIXES.material_release_costs_changed,
   fabricate_filter_per_player = LATE_FIXES.fabricate_filter_per_player,
   egg_hunt_spacing      = LATE_FIXES.egg_hunt_spacing,
   egg_hunt_after_load   = LATE_FIXES.egg_hunt_after_load,
   placement_task_no_catalog = LATE_FIXES.placement_task_no_catalog,
   vine_walk_ground      = LATE_FIXES.vine_walk_ground,
   place_turned_envelope = LATE_FIXES.place_turned_envelope,
   level_titles_event    = LATE_FIXES.level_titles_event,
   consumable_ready_check = LATE_FIXES.consumable_ready_check,
   errand_valid_window   = LATE_FIXES.errand_valid_window,
   npc_entity_gear       = LATE_FIXES.npc_entity_gear,
   shop_alias_targets    = LATE_FIXES.shop_alias_targets,
   host_only_settings    = LATE_FIXES.host_only_settings,
   title_criteria_sender = LATE_FIXES.title_criteria_sender,
}
stonehearth_expanded_ace._fixes = APPLY   -- (offline tests)
-- PATCH 299 (branch aoc-gp-stock; registered here, after the table, so that it merges next to other branches' entries)
ORDER[#ORDER + 1] = 'dead_hive_extra_honey'
APPLY.dead_hive_extra_honey = LATE_FIXES.dead_hive_extra_honey

function stonehearth_expanded_ace:_apply()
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
   -- the patches that stood down for AOC's better fix: is it in the slot once everything is installed?
   if #aoc_watch.list > 0 and type(radiant.on_game_loop_once) == 'function' then
      radiant.on_game_loop_once('stonehearth_expanded_ace aoc check', aoc_watch.check)
   end
end

radiant.events.listen(radiant, 'stonehearth_ace:server:required_loaded', stonehearth_expanded_ace, stonehearth_expanded_ace._apply)


return stonehearth_expanded_ace
