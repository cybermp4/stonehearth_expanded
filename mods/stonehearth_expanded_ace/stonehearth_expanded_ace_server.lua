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
--                          to plan, so the rest was dropped on the ground; now 5 s (errand failures counted)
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
--   drink_sated_at_max     PATCH 45 (V-607, E11): a full drink level never counted as sated; now it does
--   consumable_use_once    PATCH 46 (V-608, E12): an equipped potion was removed only after its animation, so a save
--                          during it let it be used twice; it is now removed first
--   field_growth_refresh   PATCH 47 (V-795, G1): a field kept its old growth rate after flooding or frost changed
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
--                          animation raised after the carried item had left the world; now checked again after it
--   storage_owner_change   PATCH 66 (GAMEPLAY, multiplayer; on by default, off: mods.stonehearth.stonehearth_expanded_storage_owner_change = 0;
--                          V-753, C17): a universal storage access node that changed owner stayed with the old owner
--   storage_dead_entries   PATCH 67 (exact clean-up; on by default, off: mods.stonehearth.stonehearth_expanded_storage_dead_entries = 0; V-754, C17):
--                          universal storages destroyed at load stayed in the save; listeners left at controller destroy
--   swimming_target_skip   PATCH 68 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_swimming_target_skip = 0; V-843, G5):
--                          archers and trappers took a fish in the water as a target and looped between combat and idle
--   water_merge_level      PATCH 69 (EXPERIMENTAL; opt-in mods.stonehearth.stonehearth_expanded_water_merge_level = 1; V-1186, G7;
--                          moved here from stonehearth_expanded_bugfix 2026-11-22): a merge of ACE's infinite world-edge water with a
--                          body at the same level asserted on every water tick; it now merges unevenly. Off until tested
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
--   tentacle_trap_require  PATCH 101 (error path; V-1198): ACE's Titan Gary tentacle trap required a weighted set that does not
--                          resolve from ACE's folder, so the trap never appeared; it now uses the stock one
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
--   ACE behaviour batch 5 (GAMEPLAY, user YES 2026-11-23; docs\aoc_0979_changes.md Task D), all on by default, off with
--   mods.stonehearth.stonehearth_expanded_<name> = 0; each is ACE's unreleased upstream fix (MIT, commit named in the block):
--   shepherd_promote_once  PATCH 90 (Task D 3.8): a promotion to shepherd ran the base promotion twice (double shepherd XP and
--                          perk spawns, leftover XP listeners after a job change); now once
--   healing_tracker_per_item PATCH 91 (3.10): the healing item tracker kept one item per kind (a reserved potion hid the
--                          others, a used one dropped the kind); it now keeps every item
--   damage_received_target PATCH 92 (2.2): damage-received modifiers (deployed pavise, net-trapped) were read from the
--                          attacker; now from the one who is hit
--   feed_quality_key       PATCH 93 (1.18): premium animal feed never raised animal quality (wrong data key, library not
--                          required); now it can, as its data says
--   pet_activate_not_iconic PATCH 94 (5.3): at every load a pet with an item form (cabbagelings) left that item form in town;
--                          now the pet itself is moved (ghosts already in saves stay)
--   hunt_toggle            PATCH 95 (1.4): switching a hunter's "avoid hunting" off did nothing until its AI restarted
--                          (the check was the wrong way round); now it hunts again at once
--   egg_hunt_duration      PATCH 96 (1.13): the Firstbloom egg hunts lasted 16 h instead of their data's 12 h / 10 h (the
--                          duration sits in the eggs block); new hunts now read it there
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
local function fix_canonical_path_cache()
   local res = radiant.resources
   local orig = res and res.convert_to_canonical_path
   if type(orig) ~= 'function' then
      return 'radiant.resources.convert_to_canonical_path not found'
   end
   local cache = {}
   local ran = first_run('canonical_path_cache')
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

-- PATCH 2 ---------------------------------------------------------------------------------------------------------------
-- ACE's AceShop:_item_matches_inventory_spec (mixed into the vanilla Shop class), with the canonical paths of each
-- inventory_spec.items list computed once per spec table instead of for every catalog item. Same result, including the
-- old nil == nil match.
local function fix_shop_stock_lookup()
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

local function fix_fabricate_chunk_once()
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
-- counts are kept either way (diagnostics).
local RESTOCK_SYNC = { fix = false, count = 0, uncover = false, lost = 0 }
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
                  for i, extra_item in ipairs(extra_items) do
                     if extra_item and extra_item:is_valid() then
                        if self._covered_items[extra_item:get_id()] then
                           extra_items[i] = nil
                        end
                     else
                        extra_items[i] = nil
                     end
                  end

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
   if not same_span(B.get_remaining_resource_cost, ACE_BUILDING_FILE, 123, 149)
         or not same_span(B.register_material_to_be_banked, ACE_BUILDING_FILE, 151, 169)
         or not same_span(B.unregister_material_to_be_banked, ACE_BUILDING_FILE, 171, 178)
         or not same_span(B.try_bank_resource, ACE_BUILDING_FILE, 180, 224)
         or not same_span(B._calculate_remaining_resource_cost, ACE_BUILDING_FILE, 300, 313) then
      return 'Building cost functions are not the ACE 0.9.6.21b ones (ace_building.lua:123-149, 151-224, 300-313)'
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

   if not verify then
      B.get_remaining_resource_cost = cached_get                  -- no wrapper frame on the hot path
   else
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

   -- in-place writers drop the cache before and after they run (all return values passed through)
   local function after(self, ...)
      self._stonehearth_expanded_cost_cache = nil
      return ...
   end
   for _, name in ipairs({ 'register_material_to_be_banked', 'unregister_material_to_be_banked', 'try_bank_resource',
                           '_calculate_remaining_resource_cost' }) do
      local orig = B[name]
      B[name] = function(self, ...)
         self._stonehearth_expanded_cost_cache = nil
         return after(self, orig(self, ...))
      end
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
-- mods.stonehearth.stonehearth_expanded_ai_destroyed_task_group = 0 turns it off; stands down with AOC, or when bugfix's guard
-- already wraps the function.
local AIDTG_FILE = 'stonehearth/components/ai/ai_component.lua'
local function fix_ai_destroyed_task_group()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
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
   if not same_span(AIC.remove_personal_task_group, AIDTG_FILE, 266, 276) or not same_span(user_destroy, AIDTG_FILE, 158, 218) then
      return 'AIComponent is not the stock one (' .. AIDTG_FILE .. ':158-218 as __user_destroy, 266-276), or another guard wraps it'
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
   if not same_span(FTO._calculate_target_cost_benefit, FTO_ACE_FILE, 620, 691)
         or not same_span(FTO._on_sensor_contents_changed, FTO_ACE_FILE, 397, 406)
         or not same_span(FTO._update_all_target_scores, FTO_ACE_FILE, 321, 337)
         or not same_span(FTO._update_target_score, FTO_ACE_FILE, 339, 362)
         or not same_span(FTO._check_for_target, FTO_ACE_FILE, 494, 540) then
      return 'FindTargetObserver is not the ACE 0.9.6.21b one (find_target_observer.lua:321-406, 494-540, 620-691)'
   end
   install_stale_target_drop(FTO, grace_ms, 'stale_target_drop_ace')
   stonehearth_expanded_ace._stale_target_score = FTO._calculate_target_cost_benefit   -- (PATCH 68 accepts this wrapper)
   log(string.format('stale_target_drop_ace: on (grace %d s of game simulation)', grace_ms / 1000))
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
   if not ok or type(Monitor) ~= 'table' or not same_span(Monitor._update_material_status, ACE_MONITOR_FILE, 3, 27) then
      return "BuildingMonitor:_update_material_status is not ACE's (" .. ACE_MONITOR_FILE .. ':3-27)'
   end
   local wrapped = markers.wrap(Monitor._update_material_status)
   if not wrapped then
      return 'the hammer effect file is missing, the "!" stays'
   end
   Monitor._update_material_status = wrapped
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
-- when the backpack is empty (its break condition), so only an iteration that is still planning waits longer. Not more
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
   local n = { checks = 0, errand_failures = 0 }
   stonehearth_expanded_ace._backpack_unload_wait = n                    -- (offline test)
   local ran = first_run('backpack_unload_wait')
   local report = every_minute('backpack_unload_wait', function()
      return string.format('%d backpack unload steps planned with the longer wait so far; %d restock errands failed (timed out) meanwhile (compare with the switch off)',
            n.checks, n.errand_failures)
   end)
   local ace_condition = params.break_condition
   params.break_condition = function(...)
      ran()
      n.checks = n.checks + 1
      return ace_condition(...)
   end
   params.break_timeout = wait_ms
   -- count restock errand failures (only counted: the call goes on to whatever mark_errand_failed is in force)
   local RD = radiant.mods.require('stonehearth.services.server.inventory.restock_director')
   if type(RD) == 'table' and type(RD.mark_errand_failed) == 'function' then
      local inner_mark = RD.mark_errand_failed
      RD.mark_errand_failed = function(self, ...)
         n.errand_failures = n.errand_failures + 1
         report()
         return inner_mark(self, ...)
      end
   end
   log(string.format('backpack_unload_wait: on (each item of a backpack unload may take %d s to plan, ACE: 2 s; restock errand failures counted)', wait_ms / 1000))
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

local function fix_building_leftovers()
   local okc, mode = true, switch('stonehearth_expanded_building_leftovers', 1)
   if not okc or tonumber(mode) ~= 1 then
      return 'off (mods.stonehearth.stonehearth_expanded_building_leftovers = 0; default 1)'
   end
   local B = radiant.mods.require('stonehearth.components.building2.building')
   if type(B) ~= 'table' then
      return 'Building not found'
   end
   if not same_span(B._on_plan_complete, BUILDING_ACE_FILE, 347, 359)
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
   log('building_leftovers: on (unused delivered building material is dropped when the building is finished)')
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
local CSCS_FILE = 'stonehearth/services/server/combat_server_commands/combat_server_commands_service.lua'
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
   local orig_issue = CSCS._issue_move_event
   CSCS._issue_move_event = function(self, entity, target, move_type, command_type, party)
      orig_issue(self, entity, target, move_type, command_type, party)
      if move_type == 'stonehearth:unit_attack_entity' or move_type == 'stonehearth:party_unit_attack_entity' then
         local ok, err = pcall(function()
            local obs = entity and entity:is_valid() and INSTANCES[entity:get_id()]
            if obs and rawget(obs, '_running') then obs:_check_for_target() end
         end)
         if not ok then log(tag .. ': re-check error (no change): ' .. tostring(err)) end
      end
   end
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
   if not same_span(FTO._find_target, FTO_ACE_FILE, 583, 618) or not same_span(FTO._check_for_target, FTO_ACE_FILE, 494, 540)
         or not same_span(FTO._attack_target, FTO_ACE_FILE, 548, 581) then
      return 'FindTargetObserver is not the ACE 0.9.6.21b one (find_target_observer.lua:494-540, 548-581, 583-618)'
   end
   local okr, CSCS = pcall(radiant.mods.require, 'stonehearth.services.server.combat_server_commands.combat_server_commands_service')
   if not okr or type(CSCS) ~= 'table' then
      return 'CombatServerCommandsService not found'
   end
   if not same_span(CSCS._issue_move_event, CSCS_FILE, 351, 367) or not same_span(CSCS.get_current_commands, CSCS_FILE, 559, 561) then
      return 'CombatServerCommandsService is not the stock one (' .. CSCS_FILE .. ':351-367, 559-561)'
   end
   local oka, AR = pcall(radiant.mods.load_script, 'stonehearth/ai/actions/combat/attack_ranged_action.lua')
   install_follow_attack_order(FTO, CSCS, oka and type(AR) == 'table' and AR or nil, 'follow_attack_order')
   log('follow_attack_order: on (a unit under a player attack order takes its target as its own)')
end

-- AOC bug list, batch 2 (ACE side): PATCH 40-49, 51------------------------------------------------------------------------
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
-- The double fixes: PATCH 45, 47, 66, 91, 94, 95, 96 and 101. ACE 0.9.6.22 fixed each of these bugs itself, with the
-- same effect as ours (docs\ace_0.9.6.22_audit.md; 96 does nothing there), so on ACE 0.9.6.22 or later ours stands down.
-- On 0.9.6.21b, or when ACE's version cannot be read, ours applies as before (it is harmless next to ACE's fix).
-- PATCH 90, 92 and 93 use it too: ACE 0.9.6.22 ships the same upstream fixes ours copied (b9e95902, dc228fc1,
-- 8cd8c554), so their functions moved and the span checks already stood them down, but with "not the 0.9.6.21b one",
-- which reads like a lost fix (night report 2026-11-27); now they say why.
-- Returns the stand-down reason, or nil to go on.
local function ace_fixed_it_itself()
   local v = ace_version()
   if v and (compare_versions(v, '0.9.6.22') or -1) >= 0 then
      return 'stands down: ACE 0.9.6.22 fixed it (ACE version ' .. v .. ')'
   end
   return nil
end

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
   if type(RD) ~= 'table' or not same_span(RD._on_storage_added, RD_SPACE_FILE, 438, 505) or not same_span(RD._on_storage_removed, RD_SPACE_FILE, 507, 527)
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
   log('restock_wake_on_space: on (a storage that has room again offers the waiting items at once)')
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

-- PATCH 45 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_drink_sated_at_max = 0; AOC list V-607, catalogue E11) --------------
-- ACE's get_drink_satiety_state (monkey_patches/ace_consumption_component.lua 213-223) calls a hearthling sated only when
-- drink_satiety is ABOVE _thirst_sated_threshold, which is the max_drink_satiety attribute (431-433), and the resource
-- is capped at that maximum, so no drink ever makes a hearthling "sated". With the switch on, reaching the maximum
-- counts (>=). The other thirst levels are ACE's.
local function fix_drink_sated_at_max()
   if not opted_in('stonehearth_expanded_drink_sated_at_max', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_drink_sated_at_max = 0; default 1)'
   end
   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 has the same fix)
   if ace_fixed then
      return ace_fixed
   end
   local C = radiant.mods.require('stonehearth.components.consumption.consumption_component')
   local okm, ACC = pcall(radiant.mods.require, 'stonehearth_ace.monkey_patches.ace_consumption_component')
   if type(C) ~= 'table' or not same_span(C.get_drink_satiety_state, CONSUMPTION_ACE_FILE, 213, 223) then
      return 'ConsumptionComponent.get_drink_satiety_state is not the ACE 0.9.6.21b one (' .. CONSUMPTION_ACE_FILE .. ':213-223)'
   end
   if not okm or type(ACC) ~= 'table' or ACC.THIRST_SATED == nil or ACC.THIRST_NEUTRAL == nil or ACC.THIRSTY == nil or ACC.VERY_THIRSTY == nil then
      return 'the ACE thirst levels were not found'
   end
   local SATED, NEUTRAL, THIRSTY, VERY = ACC.THIRST_SATED, ACC.THIRST_NEUTRAL, ACC.THIRSTY, ACC.VERY_THIRSTY
   local n = { at_max = 0 }
   stonehearth_expanded_ace._drink_sated_at_max = n                     -- (offline test)
   local ran = first_run('drink_sated_at_max')
   local report = every_minute('drink_sated_at_max', function()
      return string.format('%d thirst checks found a full drink level and answered sated (ACE: neutral)', n.at_max)
   end)
   C.get_drink_satiety_state = function(self)                     -- ACE 213-223 with >= for the sated level
      local drink_satiety = self._expendable_resources_component:get_value('drink_satiety')
      if drink_satiety >= self._thirst_sated_threshold then
         if drink_satiety == self._thirst_sated_threshold then
            ran()
            n.at_max = n.at_max + 1
            report()
         end
         return SATED
      elseif drink_satiety <= self._very_thirsty_threshold then
         return VERY
      elseif drink_satiety <= self._thirsty_threshold then
         return THIRSTY
      end
      return NEUTRAL
   end
   log('drink_sated_at_max: on (a full drink level counts as sated)')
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
   log('consumable_use_once: on (an equipped consumable is removed before its use animation)')
end

-- PATCH 47 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_field_growth_refresh = 0; AOC list V-795, catalogue G1) ------------
-- ACE's farmer field (monkey_patches/ace_farmer_field_component.lua): the crops' growth time modifier comes from
-- _set_growth_factors (876-902), which also uses the field's flooded and frozen states. _set_flooded (977-983) stores the
-- new flooded state without calling it, and _update_climate (841-874) stores a new frozen state without counting it as
-- a change (864-867), so a field keeps its flooded / frozen growth rate (or lacks it) until humidity or sunlight next
-- changes. With the switch on, a change of either state refreshes the growth factors at once (when the field has a crop).
local FIELD_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_farmer_field_component.lua'

local function fix_field_growth_refresh()
   if not opted_in('stonehearth_expanded_field_growth_refresh', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_field_growth_refresh = 0; default 1)'
   end
   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 has the same fix)
   if ace_fixed then
      return ace_fixed
   end
   local FF = radiant.mods.require('stonehearth.components.farmer_field.farmer_field_component')
   if type(FF) ~= 'table' or not same_span(FF._set_flooded, FIELD_ACE_FILE, 977, 983) or not same_span(FF._update_climate, FIELD_ACE_FILE, 841, 874)
         or not same_span(FF._set_growth_factors, FIELD_ACE_FILE, 876, 902) then
      return 'FarmerFieldComponent is not the ACE 0.9.6.21b one (' .. FIELD_ACE_FILE .. ':841-902, 977-983)'
   end
   local n = { flooded = 0, frozen = 0 }
   stonehearth_expanded_ace._field_growth_refresh = n                   -- (offline test)
   local ran = first_run('field_growth_refresh')
   local report = every_minute('field_growth_refresh', function()
      return string.format('field growth rates refreshed at once: %d flood changes, %d frost changes (ACE: at the next humidity or sunlight change)',
            n.flooded, n.frozen)
   end)
   local function refresh(self)
      if self._sv.current_crop_details ~= nil then
         self:_set_growth_factors()
         return true
      end
      return false
   end
   local ace_flooded, ace_climate = FF._set_flooded, FF._update_climate
   FF._set_flooded = function(self, flooded)
      local before = self._sv.flooded
      local r = ace_flooded(self, flooded)
      if self._sv.flooded ~= before and refresh(self) then
         ran()
         n.flooded = n.flooded + 1
         report()
      end
      return r
   end
   FF._update_climate = function(self)
      local sv = self._sv
      local frozen, sunlight, humidity = sv.frozen, sv.sunlight_level, sv.humidity_level
      local r = ace_climate(self)
      -- ACE refreshes only when sunlight or humidity changed; a frost change alone does not
      if sv.frozen ~= frozen and sv.sunlight_level == sunlight and sv.humidity_level == humidity and refresh(self) then
         ran()
         n.frozen = n.frozen + 1
         report()
      end
      return r
   end
   log('field_growth_refresh: on (a field\'s growth rate follows its flooded and frozen states at once)')
end

-- PATCH 48 (GAMEPLAY; on by default, off: mods.stonehearth.stonehearth_expanded_cistern_roof_recheck = 0; AOC list V-368, catalogue G1) ------------
-- ACE's rainfall-based water sponge (the wooden cistern; components/water_tools/water_sponge_component.lua) decides
-- whether it is under a roof only when a weather state starts (_update_weather 250-267, from the weather listener and
-- _startup): a roof built or removed during the rain does not change its filling until the next weather. With the switch
-- on, while it rains each such sponge checks again every 30 game minutes and sets its fill rate by ACE's own rule (the
-- humidity, 0 when sheltered). Only the rate is set; whether its flow is enabled (the tap) stays as ACE left it. The
-- check stops when the rain ends, when the sponge leaves the world and when it is destroyed.
local SPONGE_ACE_FILE = 'stonehearth_ace/components/water_tools/water_sponge_component.lua'
local SPONGE_RECHECK = '30m'

local function fix_cistern_roof_recheck()
   if not opted_in('stonehearth_expanded_cistern_roof_recheck', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_cistern_roof_recheck = 0; default 1)'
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
local JUNGLE_URI = 'stonehearth:buffs:deity_town_bonus:jungle_day'
local BUFF_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_buff.lua'

local function fix_jungle_day_repeat()
   local okc, mode = true, flag('mods.stonehearth_expanded_bugfix.jungle_day_repeat', true)
   if not okc or mode ~= true then
      return 'off (mods.stonehearth_expanded_bugfix.jungle_day_repeat = false; default true)'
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
   local okr, POS = pcall(radiant.mods.require, 'stonehearth.ai.actions.place_carrying_on_structure_adjacent_action')
   if not okr or type(POS) ~= 'table' then
      return 'PlaceItemOnStructureAdjacent not found'
   end
   if not same_span(POS.run, PLACE_ACE_FILE, 5, 108) then
      return 'PlaceItemOnStructureAdjacent:run is not the ACE 0.9.6.21b one (' .. PLACE_ACE_FILE .. ':5-108)'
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
               local region_w = bregion:get():translated(options.location)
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
   log('place_on_structure_recheck: on (a placement re-checks its support and item after the animation)')
end

-- PATCH 66 (GAMEPLAY, multiplayer; on by default, off: mods.stonehearth.stonehearth_expanded_storage_owner_change = 0; AOC list V-753, catalogue C17) --
-- ACE's UniversalStorageService:register_storage (universal_storage_service.lua:126-158) watches each access node's
-- owner. On a change its callback calls unregister_storage(entity), which looks up the controller by
-- entity:get_player_id(), already the NEW owner: the node stays registered with the old owner (whose universal storage
-- keeps using the node's spot) and is registered with the new one as well. With the switch on the callback removes the
-- node from the OLD owner's controller (ACE's controller then does what it does for any removed node: if it was that
-- group's last node, its storage is emptied at the node and destroyed), then registers it with the new owner as ACE does.
local US_SERVICE_ACE_FILE = 'stonehearth_ace/services/server/universal_storage/universal_storage_service.lua'

local function fix_storage_owner_change()
   if not opted_in('stonehearth_expanded_storage_owner_change', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_storage_owner_change = 0; default 1)'
   end
   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 has the same fix)
   if ace_fixed then
      return ace_fixed
   end
   local okr, USS = pcall(radiant.mods.require, 'stonehearth_ace.services.server.universal_storage.universal_storage_service')
   if not okr or type(USS) ~= 'table' then
      return 'UniversalStorageService not found'
   end
   if not same_span(USS.register_storage, US_SERVICE_ACE_FILE, 126, 158)
         or not same_span(USS._destroy_player_trace, US_SERVICE_ACE_FILE, 40, 45) then
      return 'UniversalStorageService is not the ACE 0.9.6.21b one (' .. US_SERVICE_ACE_FILE .. ':40-45, 126-158)'
   end
   local n = { moved = 0 }
   stonehearth_expanded_ace._storage_owner_change = n                -- (offline test)
   local report = every_minute('storage_owner_change', function()
      return string.format('%d universal storage access nodes changed owner and were removed from the old owner\'s storage (ACE: they stayed)', n.moved)
   end)
   local DEFAULT_CATEGORY = 'default'                                 -- as universal_storage_service.lua:7
   USS.register_storage = function(self, entity)                     -- ACE 126-158, the owner-change callback fixed
      local us_comp = entity:get_component('stonehearth_ace:universal_storage')
      if us_comp then
         local player_id = entity:get_player_id()
         local entity_id = entity:get_id()

         if not self._player_traces[entity_id] then
            self._player_traces[entity_id] = entity:trace_player_id('universal storage service')
               :on_changed(function(new_player_id)
                  if new_player_id ~= player_id then
                     local old_player_id = player_id
                     player_id = new_player_id

                     -- [stonehearth_expanded] ACE: self:unregister_storage(entity), which finds the new owner's controller
                     local old_storage = self._sv.player_storages[old_player_id]
                     if old_storage then
                        old_storage:unregister_storage(entity)
                     end
                     self:_destroy_player_trace(entity_id)
                     n.moved = n.moved + 1
                     report()
                     us_comp:set_group_id(nil)
                     self:register_storage(entity)
                  end
               end)
         end

         local category = us_comp:get_category() or DEFAULT_CATEGORY
         local group_id = us_comp:get_group_id() or 0

         local player_storage = self:get_universal_storage_controller(player_id)
         local storage = player_storage:register_storage(entity, category, group_id)

         if group_id >= self._sv.new_group_id then
            self._sv.new_group_id = group_id + 1
         end

         return storage
      end
   end
   log('storage_owner_change: on (an access node that changes owner leaves the old owner\'s storage)')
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

-- PATCH 69 (EXPERIMENTAL, error path whose outcome is not verified yet; opt-in mods.stonehearth.stonehearth_expanded_water_merge_level = 1)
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
-- stock's code, and the merge runs exactly as before. OFF until it is tested: the uneven merge can leave open cells above
-- the lower body's old top layer, and whether that settles, or splits and merges again every tick, is not known yet (the
-- offline test fakes merge_with: the real _merge_regions works on native csg regions). To check before it can default
-- on: a world-edge merge in game. An alternative to try then: raise the lower body to the higher level (the small
-- deficit, then _normalize) and merge evenly.
local HYDRO_FILE = 'stonehearth/services/server/hydrology/hydrology_service.lua'

local function fix_water_merge_level()
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
   end
   if tonumber(switch('stonehearth_expanded_water_merge_level')) ~= 1 then
      return 'off (opt-in, experimental: mods.stonehearth.stonehearth_expanded_water_merge_level = 1)'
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
   log('water_merge_level: on (experimental: a merge whose top layers cannot be lined up goes on unevenly)')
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
local JOB_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_job_component.lua'

local function fix_level_cap_on_big_xp()
   if not opted_in('stonehearth_expanded_level_cap_on_big_xp', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_level_cap_on_big_xp = 0; default 1)'
   end
   local JC = radiant.mods.require('stonehearth.components.job.job_component')
   if type(JC) ~= 'table' or not same_span(JC.add_exp, JOB_ACE_FILE, 39, 102) or not same_span(JC.level_up, JOB_ACE_FILE, 162, 249) then
      return 'JobComponent add_exp / level_up are not the ACE 0.9.6.21b ones (' .. JOB_ACE_FILE .. ':39-102, 162-249)'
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
   log('level_cap_on_big_xp: on (a big XP gain stops at the job\'s max level)')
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

-- The fixes from here on (PATCH 98-101, 80-84, 90-97 in this order) each sit in a do-block and put their fix_<name> function into LATE_FIXES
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
   if type(DO) ~= 'table' or not same_span(DO.run, DROP_OFF_ACE_FILE, 11, 29) then
      return 'DropOffBuildingMaterial:run is not the ACE 0.9.6.21b one (' .. DROP_OFF_ACE_FILE .. ':11-29)'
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
   -- ACE 0.9.6.21b: 101-162; 0.9.6.22: 101-164 (upstream 8cd8c554: the spot checks moved inside "if adjusted_location then")
   if not same_span(EH._create_egg, EGG_ACE_FILE, 101, 162, 101, 164) then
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
   log('egg_hunt_nil_spot: on (an egg try without a spot is destroyed and tried again, at most ' .. EGG_SPOT_TRIES .. ' times)')
end
LATE_FIXES.egg_hunt_nil_spot = fix_egg_hunt_nil_spot
end

-- PATCH 101 (error path; on unless mods.stonehearth.stonehearth_expanded_tentacle_trap_require = 0; AOC list V-1198) -----------------
-- ACE's AceTentacleTrapSpawnScript (monkey_patches/ace_tentacle_trap_spawn_script.lua, mixed into the stock Titan Gary
-- tentacle trap script) starts with require 'lib.algorithms.weighted_set' (:1), copied from the stock file, where it
-- works. From ACE's folder radiant's require (radiant/lib/env.lua:45-74) tries stonehearth_ace.lib.algorithms.
-- weighted_set, lib.algorithms.weighted_set and radiant.lib.lib.algorithms.weighted_set, none of which exists, so its
-- WeightedSet is nil and start (15-55) raises "attempt to call upvalue 'WeightedSet' (a nil value)" at :24: the tentacle
-- trap of the Titan Gary campaign never appears. If those three names (or package.loaded) give ACE a module after all,
-- ACE is left alone. Otherwise start is ACE's function line for line with the stock weighted set
-- (stonehearth/lib/algorithms/weighted_set.lua, the one the stock script gets) and the same file locals as ACE's
-- (rng, MAX_TRIES_TO_SPAWN, SNARED_BUFF, STATE.SPAWNING). ACE's other functions of the script are not touched.
do   -- PATCH 101: its locals stay in this block (the main chunk may hold at most 200 locals)
local TENTACLE_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_tentacle_trap_spawn_script.lua'
local TENTACLE_MODULE = 'stonehearth.data.gm.campaigns.titan_gary.arcs.trigger.titan_gary.encounters.tentacle_trap_spawn_script'

local function fix_tentacle_trap_require()
   if not opted_in('stonehearth_expanded_tentacle_trap_require', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_tentacle_trap_require = 0; default 1)'
   end
   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 has the same fix)
   if ace_fixed then
      return ace_fixed
   end
   local okr, TTS = pcall(radiant.mods.require, TENTACLE_MODULE)
   if not okr or type(TTS) ~= 'table' then
      return 'TentacleTrapSpawnScript not found'
   end
   if not same_span(TTS.start, TENTACLE_ACE_FILE, 15, 55) then
      return 'TentacleTrapSpawnScript:start is not the ACE 0.9.6.21b one (' .. TENTACLE_ACE_FILE .. ':15-55)'
   end
   local function host_module(name)                                  -- radiant.mods.require = _host:require: nil if none
      local ok, m = pcall(radiant.mods.require, name)
      if ok then return m end
      return nil
   end
   -- what ACE's line 1 got, in env.lua's order: package.loaded, the calling file's mod, the full name, radiant.lib
   local loaded = type(package) == 'table' and type(package.loaded) == 'table' and package.loaded['lib.algorithms.weighted_set'] or nil
   local ace_gets = loaded or host_module('stonehearth_ace.lib.algorithms.weighted_set') or host_module('lib.algorithms.weighted_set')
         or host_module('radiant.lib.lib.algorithms.weighted_set')
   if ace_gets ~= nil then
      return 'not needed: ACE\'s require \'lib.algorithms.weighted_set\' (' .. TENTACLE_ACE_FILE .. ':1) resolves'
   end
   local WeightedSet = host_module('stonehearth.lib.algorithms.weighted_set')
   if WeightedSet == nil then
      return 'the stock weighted set (stonehearth.lib.algorithms.weighted_set) not found'
   end
   local rng = _radiant.math.get_default_rng()                         -- the file locals of ace_tentacle_trap_spawn_script.lua:2-11
   local MAX_TRIES_TO_SPAWN = 10
   local SNARED_BUFF = 'stonehearth:buffs:tentacle_snared'
   local STATE = { SPAWNING = 'spawning' }
   local n = { started = 0 }
   stonehearth_expanded_ace._tentacle_trap_require = n                 -- (offline test)
   local ran = first_run('tentacle_trap_require')
   TTS.start = function(self, ctx, data)                              -- ACE 15-55, with the stock WeightedSet
      ran()                                                           -- [stonehearth_expanded]
      n.started = n.started + 1                                       -- [stonehearth_expanded]
      self._sv.ctx = ctx

      --don't bother trying to spawn for a disconnected player
      if not stonehearth.presence:is_player_connected(ctx.player_id) then
         return
      end

      local population = stonehearth.population:get_population(ctx.player_id)
      local citizens = WeightedSet(rng)                               -- [stonehearth_expanded] the stock module (ACE's local: nil)
      local town_center = stonehearth.town:get_town(ctx.player_id):get_landing_location()
      for _, citizen in population:get_citizens():each() do
         if ((not data.excluded_role or not citizen:get_component('stonehearth:job'):get_roles()[data.excluded_role])
             and not radiant.entities.has_buff(citizen, SNARED_BUFF)) then
            local distance = radiant.entities.distance_between(citizen, town_center)
            citizens:add(citizen, distance * distance)
         end
      end

      local tries_remaining = MAX_TRIES_TO_SPAWN
      while tries_remaining > 0 and not citizens:is_empty() do
         local citizen = citizens:choose_random()
         citizens:remove(citizen)

         local location = radiant.entities.get_world_location(citizen)
         if location then
            self._sv.target = citizen
            radiant.entities.add_buff(self._sv.target, SNARED_BUFF)

            self._sv.tentacle = radiant.entities.create_entity(data.uri, { owner = data.enemy_player_id })
            self._sv.tentacle:add_component('mob'):turn_to(rng:get_int(0,3)*90)
            radiant.entities.add_buff(self._sv.tentacle, 'stonehearth_ace:buffs:invulnerability')
            radiant.terrain.place_entity_at_exact_location(self._sv.tentacle, location)
            ctx[data.ctx_registration_variable] = self._sv.tentacle

            self:_start_state(STATE.SPAWNING)
            return
         end
         tries_remaining = tries_remaining - 1
      end
   end
   log('tentacle_trap_require: on (the Titan Gary tentacle trap uses the stock weighted set; ACE\'s require gave nil)')
end
LATE_FIXES.tentacle_trap_require = fix_tentacle_trap_require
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
do   -- PATCH 83: its locals stay in this block (the main chunk may hold at most 200 locals)
local US_TRANSFER_ACE_FILE = 'stonehearth_ace/services/server/universal_storage/universal_storage.lua'

local function fix_universal_storage_transfer_typo()
   if not opted_in('stonehearth_expanded_universal_storage_transfer_typo', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_universal_storage_transfer_typo = 0; default 1)'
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
   local n = { refreshed = 0 }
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
         destination:get_component('stonehearth:storage'):reset_storage_filter_caches()   -- [stonehearth_expanded] ACE: desination
         ran()                                                        -- [stonehearth_expanded]
         n.refreshed = n.refreshed + 1                                -- [stonehearth_expanded]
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

-- ACE behaviour batch 5 (aoc0979-fixes, 2026-11-23; docs\aoc_0979_changes.md "Task D", behaviour table): GAMEPLAY
-- changes the user approved on 2026-11-23, each on by default and off with mods.stonehearth.stonehearth_expanded_<name> = 0. Each one
-- is ACE's own unreleased upstream change (ACE is MIT; the commit is named in each block), improved where noted. PATCH
-- 85-89 are UI fixes (ui\expanded_ace_ui.js).

-- PATCH 90 (GAMEPLAY, user YES 2026-11-23; on by default, off: mods.stonehearth.stonehearth_expanded_shepherd_promote_once = 0; Task D 3.8)
-- ACE's AceShepherdClass:promote (monkey_patches/ace_shepherd.lua:24-27, mixed into the stock shepherd job) calls the
-- crafting job's promote (ACE's jobs/crafting_job.lua 16-21: BaseJob.promote, then the crafter component) and then
-- ShepherdClass.promote, which the stock shepherd never defines: it is BaseJob.promote again (ACE's jobs/base_job.lua
-- 113-140, mixed into the stock class). So every promotion to shepherd runs the base promotion twice: _create_listeners
-- twice (the first set of XP / perk listeners is overwritten but stays live: double shepherd XP for taming, feeding and
-- harvesting, the extra-harvest perk spawns twice; demote removes only the second set, so the first keeps giving XP to
-- the next job until a reload) and the promote commands twice. Now promote is ACE's line 25 alone (ACE upstream
-- b9e95902, MIT, comments line 26 out). Demote (31-34) is left as ACE has it: it also runs BaseJob.demote twice (via the
-- crafting demote and the stock ShepherdClass.demote, shepherd.lua 14-21), but the second run finds the listeners
-- already gone and only removes again what is already removed; the stock demote is the one that frees the following
-- animals, so it is needed.
do   -- PATCH 90: its locals stay in this block (the main chunk may hold at most 200 locals)
local SHEP_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_shepherd.lua'
local CRAFTING_JOB_ACE_FILE = 'stonehearth_ace/jobs/crafting_job.lua'
local BASE_JOB_ACE_FILE = 'stonehearth_ace/jobs/base_job.lua'

local function fix_shepherd_promote_once()
   if not opted_in('stonehearth_expanded_shepherd_promote_once', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_shepherd_promote_once = 0; default 1)'
   end
   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 promotes once itself: ace_shepherd.lua 24-28, line 27 commented out)
   if ace_fixed then
      return ace_fixed
   end
   local okr, SC = pcall(radiant.mods.require, 'stonehearth.jobs.shepherd.shepherd')
   if not okr or type(SC) ~= 'table' then
      return 'ShepherdClass not found'
   end
   if not same_span(SC.promote, SHEP_ACE_FILE, 24, 27) or not same_span(SC._ace_old_promote_craft, CRAFTING_JOB_ACE_FILE, 16, 21)
         or not same_span(SC._ace_old_promote_shep, BASE_JOB_ACE_FILE, 113, 140) then
      return 'ShepherdClass:promote is not the ACE 0.9.6.21b one (' .. SHEP_ACE_FILE .. ':24-27, calling '
         .. CRAFTING_JOB_ACE_FILE .. ':16-21 and ' .. BASE_JOB_ACE_FILE .. ':113-140)'
   end
   local n = { promotions = 0 }
   stonehearth_expanded_ace._shepherd_promote_once = n                 -- (offline test)
   local ran = first_run('shepherd_promote_once')
   SC.promote = function(self, json_path)                             -- ACE 24-27 without line 26
      ran()
      n.promotions = n.promotions + 1
      self:_ace_old_promote_craft(json_path)
   end
   log('shepherd_promote_once: on (a promotion to shepherd runs the base promotion once: single XP, no leftover listeners)')
end
LATE_FIXES.shepherd_promote_once = fix_shepherd_promote_once
end

-- PATCH 91 (GAMEPLAY, user YES 2026-11-23; on by default, off: mods.stonehearth.stonehearth_expanded_healing_tracker_per_item = 0; Task D 3.10)
-- ACE's HealingItemTracker:create_key_for_entity (services/server/inventory/healing_item_tracker.lua:7-28) keys a healing
-- item on the ground or in a public storage by its uri, and its add_entity_to_tracking_data (36-38) keeps only the
-- entity: so the tracker holds ONE item per kind (each new one replaces the last), healers and resting hearthlings
-- (find_healing_item_action.lua 39-61, rest_in_bed_action.lua 86-98, ace_town.lua is_any_healing_item_valid) see only
-- that one, a reserved one hides every other item of its kind, and when that item is used or moved, remove_item drops
-- the uri entry (remove_entity_from_tracking_data 40-42 answers nil), so the kind vanishes while others are still there.
-- Now the key is the item's id as a string (ACE upstream b9e95902, MIT): ACE's function still decides whether the item
-- is tracked (and caches its uri in healing_lib), only the key it returns changes. Every add / remove goes through the
-- key stored per item id at add time (ace_inventory_tracker.lua add_item 13-40, remove_item 44-72; stock
-- inventory_tracker.lua reevaluate_item 103-116, _create_keys_for_entity 248-256), so adds and removes always agree, and
-- all readers iterate the data or use the key of the event. Nothing is saved under the old key: the inventory's trackers
-- are not saved and are rebuilt from the items at every load (inventory.lua:75, 91-103). Side effect: the item-quality
-- refresh (ace_inventory_tracker.lua 76-116, keyed by uri) no longer finds a healing entry to update (its entries are
-- entities without quality tables).
do   -- PATCH 91: its locals stay in this block (the main chunk may hold at most 200 locals)
local HEAL_TRACKER_ACE_FILE = 'stonehearth_ace/services/server/inventory/healing_item_tracker.lua'
local INV_TRACKER_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_inventory_tracker.lua'
local INV_TRACKER_STOCK_FILE = 'stonehearth/services/server/inventory/inventory_tracker.lua'

local function fix_healing_tracker_per_item()
   if not opted_in('stonehearth_expanded_healing_tracker_per_item', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_healing_tracker_per_item = 0; default 1)'
   end
   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 has the same fix)
   if ace_fixed then
      return ace_fixed
   end
   local okr, HIT = pcall(radiant.mods.require, 'stonehearth_ace.services.server.inventory.healing_item_tracker')
   if not okr or type(HIT) ~= 'table' then
      return 'HealingItemTracker not found'
   end
   local oki, IT = pcall(radiant.mods.require, 'stonehearth.services.server.inventory.inventory_tracker')
   if not oki or type(IT) ~= 'table' then
      return 'InventoryTracker not found'
   end
   if not same_span(HIT.create_key_for_entity, HEAL_TRACKER_ACE_FILE, 7, 28) then
      return 'HealingItemTracker:create_key_for_entity is not the ACE 0.9.6.21b one (' .. HEAL_TRACKER_ACE_FILE .. ':7-28)'
   end
   if not same_span(IT.add_item, INV_TRACKER_ACE_FILE, 13, 40) or not same_span(IT.remove_item, INV_TRACKER_ACE_FILE, 44, 72)
         or not same_span(IT.reevaluate_item, INV_TRACKER_STOCK_FILE, 103, 116)
         or not same_span(IT._create_keys_for_entity, INV_TRACKER_STOCK_FILE, 248, 256) then
      return 'InventoryTracker add / remove / reevaluate / key functions are not the ACE 0.9.6.21b ones (' .. INV_TRACKER_ACE_FILE
         .. ':13-40, 44-72; ' .. INV_TRACKER_STOCK_FILE .. ':103-116, 248-256)'
   end
   local n = { keyed = 0 }
   stonehearth_expanded_ace._healing_tracker_per_item = n              -- (offline test)
   local ran = first_run('healing_tracker_per_item')
   local ace_key = HIT.create_key_for_entity
   HIT.create_key_for_entity = function(self, entity, storage)
      local key = ace_key(self, entity, storage)
      if key == nil then
         return nil
      end
      ran()
      n.keyed = n.keyed + 1
      return tostring(entity:get_id())
   end
   log('healing_tracker_per_item: on (the healing item tracker keeps every healing item, not one per kind)')
end
LATE_FIXES.healing_tracker_per_item = fix_healing_tracker_per_item
end

-- PATCH 92 (GAMEPLAY / balance, user YES 2026-11-23; on by default, off: mods.stonehearth.stonehearth_expanded_damage_received_target = 0;
-- Task D 2.2) ACE's AceCombatService:_calculate_damage (monkey_patches/ace_combat_service.lua:103-197, mixed into the stock
-- combat service) reads the damage-RECEIVED modifiers (multiplicative / additive_dmg_received_modifier, :165-169) from
-- the ATTACKER's attributes: a deployed pavise (shield_pavise_deployed.json, -60 % received) cut its holder's own damage
-- dealt instead of the damage it takes, and a net-trapped enemy (holding_net_trapped_buff.json) dealt more instead of
-- taking more. Now they are read from the target, and skipped for a target without attributes (ACE upstream dc228fc1,
-- MIT: the same lines). The function is ACE's line for line otherwise (changed lines marked [stonehearth_expanded]), with ACE's file
-- locals rng and BASIC_SIEGE_DAMAGE (0.4, ace_combat_service.lua:2, :11).
do   -- PATCH 92: its locals stay in this block (the main chunk may hold at most 200 locals)
local COMBAT_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_combat_service.lua'
local BASIC_SIEGE_DAMAGE = 0.4

local function fix_damage_received_target()
   if not opted_in('stonehearth_expanded_damage_received_target', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_damage_received_target = 0; default 1)'
   end
   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 reads the target's received modifiers itself: _calculate_damage 103-200)
   if ace_fixed then
      return ace_fixed
   end
   local okr, CS = pcall(radiant.mods.require, 'stonehearth.services.server.combat.combat_service')
   if not okr or type(CS) ~= 'table' then
      return 'CombatService not found'
   end
   if not same_span(CS._calculate_damage, COMBAT_ACE_FILE, 103, 197) then
      return 'CombatService:_calculate_damage is not the ACE 0.9.6.21b one (' .. COMBAT_ACE_FILE .. ':103-197)'
   end
   local rng = _radiant.math.get_default_rng()
   local n = { modified = 0 }
   stonehearth_expanded_ace._damage_received_target = n                -- (offline test)
   local ran = first_run('damage_received_target')
   CS._calculate_damage = function(self, attacker, target, attack_info, base_damage_name)   -- ACE 103-197
      local weapon = stonehearth.combat:get_main_weapon(attacker)

      if not weapon or not weapon:is_valid() then
         return 0
      end

      local weapon_data = radiant.entities.get_entity_data(weapon, 'stonehearth:combat:weapon_data')
      local base_damage = weapon_data[base_damage_name]

      if not base_damage then
         return 0
      end

      local total_damage = base_damage
      local attributes_component = attacker:get_component('stonehearth:attributes')
      if not attributes_component then
         return total_damage
      end
      local additive_dmg_modifier = attributes_component:get_attribute('additive_dmg_modifier')
      local multiplicative_dmg_modifier = attributes_component:get_attribute('multiplicative_dmg_modifier')
      local muscle = attributes_component:get_attribute('muscle')

      -- ACE: Ignore this part if the weapon's custom value for muscle influence on damage is 0
      if muscle and weapon_data.muscle_multiplier ~= 0 then
         local muscle_dmg_modifier = muscle * stonehearth.constants.attribute_effects.MUSCLE_MELEE_MULTIPLIER
         muscle_dmg_modifier = muscle_dmg_modifier + stonehearth.constants.attribute_effects.MUSCLE_MELEE_MULTIPLIER_BASE
         -- ACE: Allow for weapons to have a custom value for the muscle influence on damage
         if weapon_data.muscle_multiplier then
            muscle_dmg_modifier = muscle_dmg_modifier * weapon_data.muscle_multiplier
         end
         additive_dmg_modifier = additive_dmg_modifier + muscle_dmg_modifier
      end

      if multiplicative_dmg_modifier then
         local dmg_to_add = base_damage * multiplicative_dmg_modifier
         total_damage = dmg_to_add + total_damage
      end
      if additive_dmg_modifier then
         total_damage = total_damage + additive_dmg_modifier
      end

      --Get damage from weapons
      if attack_info.damage_multiplier then
         total_damage = total_damage * attack_info.damage_multiplier
      end

      --Get the damage reduction from armor
      local total_armor = self:calculate_total_armor(target)

      -- Reduce armor if attacker has armor reduction attributes
      local multiplicative_target_armor_modifier = attributes_component:get_attribute('multiplicative_target_armor_modifier', 1)
      local additive_target_armor_modifier = attributes_component:get_attribute('additive_target_armor_modifier', 0)

      if attack_info.target_armor_multiplier then
         multiplicative_target_armor_modifier = multiplicative_target_armor_modifier * attack_info.target_armor_multiplier
      end

      total_armor = total_armor * multiplicative_target_armor_modifier + additive_target_armor_modifier

      local damage = total_damage - total_armor

      -- ACE: Now calculate any damage received modifiers!
      local target_attributes_component = target:get_component('stonehearth:attributes')   -- [stonehearth_expanded] ACE: the attacker's
      if target_attributes_component then                                                  -- [stonehearth_expanded]
         ran()                                                                             -- [stonehearth_expanded]
         n.modified = n.modified + 1                                                       -- [stonehearth_expanded]
         local multiplicative_dmg_received_modifier = target_attributes_component:get_attribute('multiplicative_dmg_received_modifier', 1)   -- [stonehearth_expanded]
         local additive_dmg_received_modifier = target_attributes_component:get_attribute('additive_dmg_received_modifier', 0)   -- [stonehearth_expanded]

         damage = damage * multiplicative_dmg_received_modifier + additive_dmg_received_modifier
      end                                                                                  -- [stonehearth_expanded]

      -- ACE: Cover siege damage
      if self:is_killable_target_of_type(target, 'siege') then
         local ec = attacker:get_component('stonehearth:equipment')
         if ec and ec:has_item_type('stonehearth_ace:abilities:basic_door_breaker_abilities') then
            damage = math.max(1, damage * BASIC_SIEGE_DAMAGE)
         end
      end

      if attack_info.minimum_damage and damage <= attack_info.minimum_damage then
         damage = attack_info.minimum_damage
      elseif damage < 1 then
         --[[ ACE: Let's not do this for now until we go over all enemy stats
         -- ACE: Make it so instead of randomly dealing 1 or 0, it will instead deal it based on how close to 1 or 0 it is
         if rng:get_real(0,1) <= damage then
            damage = 1
         else
            damage = 0
         end
         ]]
         damage = rng:get_int(0, 1)
      else
         -- ACE: Leave rounding for last, if no other rules apply, for when we go back to the other method
         damage = radiant.math.round(damage)
      end

      return damage
   end
   log('damage_received_target: on (damage-received modifiers such as a deployed pavise apply to the one who is hit)')
end
LATE_FIXES.damage_received_target = fix_damage_received_target
end

-- PATCH 93 (GAMEPLAY / balance, user YES 2026-11-23; on by default, off: mods.stonehearth.stonehearth_expanded_feed_quality_key = 0; Task D 1.18)
-- ACE's AceEatFeedAdjacent:stop (monkey_patches/ace_eat_feed_adjacent_action.lua:6-27, mixed into the stock action) looks
-- for the feed's quality_chances under the entity data key 'stonehearth_ace:animal_feed' (:10), which no feed has (ACE's
-- feeds keep them in 'stonehearth:animal_feed', e.g. hearth_fodder_ground.json:43-58), and the file never requires the
-- item_quality_lib it calls at :24-25. So premium feed never raises an animal's quality. Now the key is
-- 'stonehearth:animal_feed' and the library is ACE's own stonehearth_ace/lib/item_quality/item_quality_lib.lua (ACE
-- upstream 8cd8c554, MIT: both). apply_random_quality only ever raises a quality (item_quality_lib.lua 64-97), capped at
-- the town's max random quality. The feed buffs (:14-18, from the data the stock run read) are unchanged; the function is
-- ACE's line for line otherwise (changed lines marked [stonehearth_expanded]).
do   -- PATCH 93: its locals stay in this block (the main chunk may hold at most 200 locals)
local FEED_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_eat_feed_adjacent_action.lua'
local FEED_STOCK_FILE = 'stonehearth/ai/actions/pasture_animal/eat_feed_adjacent_action.lua'

local function fix_feed_quality_key()
   if not opted_in('stonehearth_expanded_feed_quality_key', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_feed_quality_key = 0; default 1)'
   end
   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 reads 'stonehearth:animal_feed' and requires the quality lib itself: stop 7-28)
   if ace_fixed then
      return ace_fixed
   end
   local okr, EFA = pcall(radiant.mods.require, 'stonehearth.ai.actions.pasture_animal.eat_feed_adjacent_action')
   if not okr or type(EFA) ~= 'table' then
      return 'EatFeedAdjacent not found'
   end
   if not same_span(EFA.stop, FEED_ACE_FILE, 6, 27) or not same_span(EFA._ace_old_stop, FEED_STOCK_FILE, 23, 52) then
      return 'EatFeedAdjacent:stop is not the ACE 0.9.6.21b one (' .. FEED_ACE_FILE .. ':6-27, calling ' .. FEED_STOCK_FILE .. ':23-52)'
   end
   local okq, item_quality_lib = pcall(radiant.mods.require, 'stonehearth_ace.lib.item_quality.item_quality_lib')
   if not okq or type(item_quality_lib) ~= 'table' or type(item_quality_lib.apply_random_quality) ~= 'function' then
      return 'stonehearth_ace.lib.item_quality.item_quality_lib not found'
   end
   local n = { rolled = 0 }
   stonehearth_expanded_ace._feed_quality_key = n                      -- (offline test)
   local ran = first_run('feed_quality_key')
   EFA.stop = function(self, ai, entity, args)                        -- ACE 6-27, the data key and the library fixed
      local quality_chances

      if self._animal_feed_data then
         local animal_feed = radiant.entities.get_entity_data(args.food, 'stonehearth:animal_feed')   -- [stonehearth_expanded] ACE: 'stonehearth_ace:animal_feed'
         quality_chances = animal_feed and animal_feed.quality_chances

         -- Add the feed buff, if any
         if self._animal_feed_data.applied_buffs then
            for _, applied_buff in ipairs(self._animal_feed_data.applied_buffs) do
               radiant.entities.add_buff(entity, applied_buff)
            end
         end
      end

      self:_ace_old_stop(ai, entity, args)

      if quality_chances then
         ran()                                                        -- [stonehearth_expanded]
         n.rolled = n.rolled + 1                                      -- [stonehearth_expanded]
         item_quality_lib.apply_random_quality(entity, quality_chances,
               {max_quality = item_quality_lib.get_max_random_quality(entity:get_player_id())})
      end
   end
   log('feed_quality_key: on (premium animal feed can raise an animal\'s quality, as its data says)')
end
LATE_FIXES.feed_quality_key = fix_feed_quality_key
end

-- PATCH 94 (GAMEPLAY, user YES 2026-11-23; on by default, off: mods.stonehearth.stonehearth_expanded_pet_activate_not_iconic = 0; Task D 5.3)
-- ACE's AcePetComponent:activate (monkey_patches/ace_pet_component.lua:18-52, mixed into the stock pet component) moves a
-- loaded pet that is not on a mount to a spot near the town's landing location (:22-33) with
-- radiant.terrain.place_entity(self._entity, location) (:29). place_entity puts the ICONIC form in the world when the
-- entity has one (radiant/modules/terrain.lua:104-117, force_iconic defaults to true), so a pet with an item form
-- (cabbagelings) stayed where it was and its item form was put down in town: a ghost item at every load. Now the pet
-- itself is moved (force_iconic = false; ACE upstream 05448f85, MIT). The function is ACE's line for line otherwise
-- (changed line marked [stonehearth_expanded]). Ghost item forms already in saves are left as they are (no save content is deleted).
do   -- PATCH 94: its locals stay in this block (the main chunk may hold at most 200 locals)
local PET_ACE_FILE = 'stonehearth_ace/monkey_patches/ace_pet_component.lua'

local function fix_pet_activate_not_iconic()
   if not opted_in('stonehearth_expanded_pet_activate_not_iconic', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_pet_activate_not_iconic = 0; default 1)'
   end
   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 has the same fix)
   if ace_fixed then
      return ace_fixed
   end
   local okr, PET = pcall(radiant.mods.require, 'stonehearth.components.pet.pet_component')
   if not okr or type(PET) ~= 'table' then
      return 'PetComponent not found'
   end
   if not same_span(PET.activate, PET_ACE_FILE, 18, 52) then
      return 'PetComponent:activate is not the ACE 0.9.6.21b one (' .. PET_ACE_FILE .. ':18-52)'
   end
   local n = { moved = 0 }
   stonehearth_expanded_ace._pet_activate_not_iconic = n               -- (offline test)
   local ran = first_run('pet_activate_not_iconic')
   PET.activate = function(self)                                      -- ACE 18-52, the pet itself moved
      self._json = radiant.entities.get_json(self) or {}

      -- if restoring, and we're not mounted somewhere, find a location near the town center and move there so we don't get loaded into a stuck position
      if self._is_restore then
         if radiant.entities.exists(self._sv.owner) and radiant.entities.get_world_location(self._entity) then
            local parent = radiant.entities.get_parent(self._entity)
            if not parent or not parent:get_component('stonehearth:mount') then
               local town = stonehearth.town:get_town(self._sv.owner)
               local location = town and radiant.terrain.find_placement_point(town:get_landing_location(), 0, 10)
               if location then
                  ran()                                               -- [stonehearth_expanded]
                  n.moved = n.moved + 1                               -- [stonehearth_expanded]
                  radiant.terrain.place_entity(self._entity, location, { force_iconic = false })   -- [stonehearth_expanded] ACE: no options
               end
            end
         end
      end

      self:_ace_old_activate()

      if self._json.self_tame and not self._sv.owner then
         -- wait one game loop to try to self-tame, in case our owner is getting assigned by another process
         -- e.g., reembarkation
         self._self_tame_game_loop_listener = radiant.on_game_loop_once('pet self tame', function()
               self._self_tame_game_loop_listener = nil
               if not self._sv.owner and not self:self_tame() then
                  self._player_id_trace = self._entity:trace_player_id('owner observer')
                     :on_changed(function()
                           if self:self_tame() then
                              self:_destroy_player_id_trace()
                           end
                        end)
               end
            end)
      end
   end
   log('pet_activate_not_iconic: on (a loaded pet moved to town goes there itself, not its item form)')
end
LATE_FIXES.pet_activate_not_iconic = fix_pet_activate_not_iconic
end

-- PATCH 95 (GAMEPLAY, user YES 2026-11-23; on by default, off: mods.stonehearth.stonehearth_expanded_hunt_toggle = 0; Task D 1.4) ---------
-- ACE's HuntAnimalAction:start_thinking (ai/actions/hunt_action.lua:27-54) does not offer a hunt while the hunter has the
-- 'avoid_hunting' property and listens for 'stonehearth_ace:avoid_hunting_changed' to offer it once hunting is allowed
-- again, but the test there is the wrong way round (:47, "if has_property"): switching "avoid hunting" off did nothing
-- until the hunter's AI restarted, and switching it on again while it waited offered the hunt. Now ACE's start_thinking
-- runs as it is; when it has set up that wait (a new self._allow_hunting_listener), the listener is replaced by one with
-- the test the right way round (ACE upstream 8cd8c554, MIT: "if not has_property"), which offers the same think output as
-- ACE's (:35-40): ACE's own hunt filter (stonehearth.ai:filter_from_key, read while ACE's start_thinking runs, as
-- PATCH 49 does) and the work player. ACE's stop_thinking (56-61) destroys it as before. A hunter without the property is
-- not touched.
do   -- PATCH 95: its locals stay in this block (the main chunk may hold at most 200 locals)
local HUNT_ACE_FILE = 'stonehearth_ace/ai/actions/hunt_action.lua'
local HUNT_FILTER_NS = 'stonehearth_ace:hunt'

local function fix_hunt_toggle()
   if not opted_in('stonehearth_expanded_hunt_toggle', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_hunt_toggle = 0; default 1)'
   end
   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 has the same fix)
   if ace_fixed then
      return ace_fixed
   end
   local HA = load_action({ 'stonehearth_ace:actions:combat:hunt', HUNT_ACE_FILE })
   if type(HA) ~= 'table' or not same_span(HA.start_thinking, HUNT_ACE_FILE, 27, 54) or not same_span(HA.stop_thinking, HUNT_ACE_FILE, 56, 61) then
      return 'HuntAnimalAction start_thinking / stop_thinking are not the ACE 0.9.6.21b ones (' .. HUNT_ACE_FILE .. ':27-54, 56-61)'
   end
   local svc = stonehearth.ai
   if type(svc) ~= 'table' or type(svc.filter_from_key) ~= 'function' then
      return 'stonehearth.ai.filter_from_key not found'
   end
   local n = { waiting = 0, offered = 0 }
   stonehearth_expanded_ace._hunt_toggle = n                           -- (offline test)
   local ran = first_run('hunt_toggle')
   local ace_start = HA.start_thinking
   HA.start_thinking = function(self, ai, entity, args)
      local earlier = self._allow_hunting_listener
      local filter_fn
      local filter_from_key = svc.filter_from_key
      local before = rawget(svc, 'filter_from_key')
      svc.filter_from_key = function(s, namespace, key, fn)
         local f = filter_from_key(s, namespace, key, fn)
         if namespace == HUNT_FILTER_NS and filter_fn == nil then
            filter_fn = f
         end
         return f
      end
      local ok, err = pcall(ace_start, self, ai, entity, args)
      svc.filter_from_key = before                                 -- the service's own method again
      if not ok then
         error(err, 0)
      end
      local listener = self._allow_hunting_listener
      if listener == nil or listener == earlier or filter_fn == nil then
         return
      end
      ran()
      n.waiting = n.waiting + 1
      listener:destroy()
      local properties_comp = entity:get_component('stonehearth:properties')
      local work_player_id = radiant.entities.get_work_player_id(entity)
      self._allow_hunting_listener = radiant.events.listen(entity, 'stonehearth_ace:avoid_hunting_changed', function()
            if not properties_comp:has_property('avoid_hunting') then
               n.offered = n.offered + 1
               ai:set_think_output({
                  hunt_filter_fn = filter_fn,
                  owner_player_id = work_player_id,
               })
            end
         end)
   end
   log('hunt_toggle: on (a hunter whose "avoid hunting" is switched off hunts again at once)')
end
LATE_FIXES.hunt_toggle = fix_hunt_toggle
end

-- PATCH 96 (GAMEPLAY, user YES 2026-11-23; on by default, off: mods.stonehearth.stonehearth_expanded_egg_hunt_duration = 0; Task D 1.13) --
-- ACE's EggHunt:start (services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua:23-33) starts
-- the hunt with info.duration or '16h' (:29). The Firstbloom quest data put the duration inside the "eggs" block
-- (egg_hunt_quest.json "12h", egg_hunt_quest_hard.json "10h"), so those hunts ran 16 h; the easy hunt has none (16 h by
-- design) and the practice hunt has it at the top (8 h). ACE upstream 8cd8c554 (MIT) moves it in the data; ours reads it
-- in the code instead: the eggs block's duration when the top-level one is missing, so a data file that has it at the
-- top (practice, or ACE's fixed files later) is read as before. Only a hunt that starts from now on gets it; a running
-- hunt keeps its saved timer. The function is ACE's line for line otherwise (changed lines marked [stonehearth_expanded]); PATCH 100
-- changes _create_egg of the same file, which this does not touch.
do   -- PATCH 96: its locals stay in this block (the main chunk may hold at most 200 locals)
local EGG_ACE_FILE = 'stonehearth_ace/services/server/game_master/controllers/encounters/firstbloom/egg_hunt_encounter.lua'

local function fix_egg_hunt_duration()
   if not opted_in('stonehearth_expanded_egg_hunt_duration', 1) then
      return 'off (mods.stonehearth.stonehearth_expanded_egg_hunt_duration = 0; default 1)'
   end
   local ace_fixed = ace_fixed_it_itself()   -- (ACE 0.9.6.22 has the same fix)
   if ace_fixed then
      return ace_fixed
   end
   local okr, EH = pcall(radiant.mods.require, 'stonehearth_ace.services.server.game_master.controllers.encounters.firstbloom.egg_hunt_encounter')
   if not okr or type(EH) ~= 'table' then
      return 'EggHunt encounter not found'
   end
   if not same_span(EH.start, EGG_ACE_FILE, 23, 33) then
      return 'EggHunt:start is not the ACE 0.9.6.21b one (' .. EGG_ACE_FILE .. ':23-33)'
   end
   local n = { from_eggs = 0 }
   stonehearth_expanded_ace._egg_hunt_duration = n                     -- (offline test)
   local ran = first_run('egg_hunt_duration')
   EH.start = function(self, ctx, info)                               -- ACE 23-33
      self._sv.ctx = ctx
      self._sv._info = info
      self._sv.score = 0

      if info.eggs then
         local duration = info.duration                               -- [stonehearth_expanded]
         if duration == nil and type(info.eggs.duration) == 'string' then   -- [stonehearth_expanded] where the Firstbloom data has it
            ran()                                                     -- [stonehearth_expanded]
            n.from_eggs = n.from_eggs + 1                             -- [stonehearth_expanded]
            duration = info.eggs.duration                             -- [stonehearth_expanded]
         end                                                          -- [stonehearth_expanded]
         self:start_hunt(info.eggs, duration or '16h')                -- [stonehearth_expanded] ACE: info.duration or '16h'
      end

      self.__saved_variables:mark_changed()
   end
   log('egg_hunt_duration: on (a Firstbloom egg hunt lasts the duration its data gives in the eggs block)')
end
LATE_FIXES.egg_hunt_duration = fix_egg_hunt_duration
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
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
   if rawget(_G, 'aoc') ~= nil then
      return 'AOC is installed'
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
                'drink_sated_at_max', 'consumable_use_once', 'field_growth_refresh', 'cistern_roof_recheck', 'graze_needs_feed',
                'rabbit_chop_length',
                'gift_letter_expiry',
                'gift_letter_expired_repair',   -- after gift_letter_expiry (accepts PATCH 39's activate wrapper)
                'jungle_day_repeat',
                'fabricate_failsafe_wait',   -- after fabricate_chunk_once (PATCH 4 holds the failsafe)
                'wanderer_fallback_restore', 'pasture_feed_spot_ace',
                'path_points_reuse',
                'place_on_structure_recheck', 'storage_owner_change', 'storage_dead_entries',
                'swimming_target_skip',   -- after stale_target_drop_ace (accepts its wrapper of the target score)
                'water_merge_level',
                'level_cap_on_big_xp', 'level_cap_repair', 'food_quality_first',
                'water_rain_evaporate', 'drop_off_delivery_gone', 'egg_hunt_nil_spot', 'tentacle_trap_require',
                'party_destroy_patrol', 'crafter_info_no_population', 'quest_storage_bulletin_gone',
                'universal_storage_transfer_typo',   -- after storage_dead_entries (other functions of the same controller)
                'craft_order_self_list',
                'shepherd_promote_once', 'healing_tracker_per_item', 'damage_received_target', 'feed_quality_key',
                'pet_activate_not_iconic', 'hunt_toggle',
                'egg_hunt_duration',   -- (EggHunt:start; egg_hunt_nil_spot has _create_egg of the same file)
                'faction_destroyed_combat',
                'cleric_heal_unstick',    -- (wraps run / stop; heal_effect_stop wraps _heal of the same classes)
                'healing_item_lease_wake', 'pass_out_off_build_site', 'drop_equipment_off_build_site' }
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
   drink_sated_at_max    = fix_drink_sated_at_max,
   consumable_use_once   = fix_consumable_use_once,
   field_growth_refresh  = fix_field_growth_refresh,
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
   storage_owner_change  = fix_storage_owner_change,
   storage_dead_entries  = fix_storage_dead_entries,
   swimming_target_skip  = fix_swimming_target_skip,
   water_merge_level     = fix_water_merge_level,
   level_cap_on_big_xp   = fix_level_cap_on_big_xp,
   level_cap_repair      = fix_level_cap_repair,
   food_quality_first    = fix_food_quality_first,
   water_rain_evaporate  = LATE_FIXES.water_rain_evaporate,
   drop_off_delivery_gone = LATE_FIXES.drop_off_delivery_gone,
   egg_hunt_nil_spot     = LATE_FIXES.egg_hunt_nil_spot,
   tentacle_trap_require = LATE_FIXES.tentacle_trap_require,
   party_destroy_patrol  = LATE_FIXES.party_destroy_patrol,
   crafter_info_no_population = LATE_FIXES.crafter_info_no_population,
   quest_storage_bulletin_gone = LATE_FIXES.quest_storage_bulletin_gone,
   universal_storage_transfer_typo = LATE_FIXES.universal_storage_transfer_typo,
   craft_order_self_list = LATE_FIXES.craft_order_self_list,
   shepherd_promote_once = LATE_FIXES.shepherd_promote_once,
   healing_tracker_per_item = LATE_FIXES.healing_tracker_per_item,
   damage_received_target = LATE_FIXES.damage_received_target,
   feed_quality_key      = LATE_FIXES.feed_quality_key,
   pet_activate_not_iconic = LATE_FIXES.pet_activate_not_iconic,
   hunt_toggle           = LATE_FIXES.hunt_toggle,
   egg_hunt_duration     = LATE_FIXES.egg_hunt_duration,
   faction_destroyed_combat = LATE_FIXES.faction_destroyed_combat,
   cleric_heal_unstick   = LATE_FIXES.cleric_heal_unstick,
   healing_item_lease_wake = LATE_FIXES.healing_item_lease_wake,
   pass_out_off_build_site = LATE_FIXES.pass_out_off_build_site,
   drop_equipment_off_build_site = LATE_FIXES.drop_equipment_off_build_site,
}
stonehearth_expanded_ace._fixes = APPLY   -- (offline tests)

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
end

radiant.events.listen(radiant, 'stonehearth_ace:server:required_loaded', stonehearth_expanded_ace, stonehearth_expanded_ace._apply)


return stonehearth_expanded_ace
