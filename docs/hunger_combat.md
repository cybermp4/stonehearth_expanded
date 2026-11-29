# 200 save: "starving" alerts with food in stock, and ranged units that struggle to attack

Research only (2026-11-19). Nothing was changed. Sources read:
- Vanilla: `C:\Dev\Stonehearth\mods\stonehearth.smod` (entries below are written `SH: <entry>:<line>`).
- ACE 0.9.6.21b, Workshop `1577375188\stonehearth_ace.smod` (written `ACE: <entry>:<line>`). The ACE files that matter are listed
  in its manifest `overrides` (lines 7547+) or patched with `radiant.mixin` from `stonehearth_ace_server.lua:14-260` (the
  `ace_*` list). The other Workshop mods that the 200 save loads were also checked (section 1.3).
- Run data on the 200 save: `runs\20261119_040633` (night_final_200, 1x; `stonehearth.log` only, because this run had `astar_log=0` and
  wrote no A* files). For A*, the nearest 1x runs on the 200 save with `astar_log=2`: `20261119_021201` (dstregion_200) and
  `20261118_210459` (pathprobe_200; its log also has the `stonehearth_expanded_pathprobe` lines, which tag each path search with the
  hearthling's current activity).
- Our docs: `perf_astar_findings.md`, `re_astar_waste.md` (A* cost bound), `builders_idle.md` / `stonehearth_expanded_buildprobe` (probe pattern).

Guesses are marked **(unverified)**. "Vanilla" means stock 1.1.0.949 code; "ACE" means code that ACE adds or changes.

---------------------------------------------------------------------------------------------------------------------------

## 0. Summary

**(A) "Starving" with food present.** The alert is raised once per hearthling when calories reach <= 0 (SH:
`stonehearth/components/starvation/starvation_component.lua:74-86`). Getting there takes 48 game hours of failing to eat
after a hearthling becomes hungry (calories <= 48, burn 1/h; 30 h in freezing weather). At 1x that is about 26 real minutes.
(Correction 2026-11-20, section 13: the burn is really 1-2 per game hour per hearthling, 1.386 on average, so 24-48 game
hours, about 35 on average, i.e. about 19 real minutes at 1x.)
So these alerts point to a persistent failure to eat, not a short delay. Ranked suspects:
1. **Food in crates or other storage cannot be reached while the hearthling is walking (vanilla; ACE sends food in storage
   through this code).** In the storage branch the path search is `find_path_to_entity`. It is thrown away and restarted
   every time the hearthling has moved more than 2 cells. On the 200 save, with A* saturated, these searches almost never
   finish while a hearthling moves. In pathprobe_200, storage searches solved 4 % of the time for hearthlings collecting
   building material, but 62 % for idle ones. Busy haulers and builders therefore only "see" stockpile food. (unverified
   that this is the eat branch: the pathprobe tags the activity, not the branch.)
2. **The "best food" search waits too long and keeps retrying the same item (vanilla mechanism; ACE ratings make it
   worse).** `find_best_reachable_entity_by_type` only commits early on rating 1.0. With ACE's food rating that almost
   never happens, so every hungry hearthling waits until the item finder is exhausted or has seen 200 items. The search also
   has no `on_reject` memory. If the A* path to the chosen item fails (cost bound), the search restarts and can pick the
   same item again. The rating also ignores distance. (unverified)
3. **Higher-priority behaviour outranks eating (vanilla).** Basic needs sit at {0.21, 0.3} (ACE) under combat 0.5, unit
   control 0.6, compelled 0.7 and town alert (up to 0.85). Soldiers with standing orders such as hold location, or a town
   left in alert mode, do not eat.
4. **Many alerts come from the save itself.** At `radiant:game_loaded`, every hearthling already at <= 0 calories raises the
   alert (starvation_component.lua:13-17). A burst right after loading does not prove anything about the current run.
5. **Edible food is overstated or demand is underestimated.** ACE humans only eat food containers that have a catalog
   `food_satisfaction` (ACE: `ace_eating_lib.lua:22-31`). ACE also drops the vanilla loose-food branches from the eating
   pack. Food in non-public, quest or NPC-owned storage does not count. Demand on this save is about 100-170 average
   servings per game day, which is roughly 8-13 servings per real minute at 1x.
6. Lower: leases (a storage branch whose items are all leased stays dead until it re-thinks), hearthlings racing for the
   same container (no reservation), and ACE restarting the food search at meal-hour and weather changes.

**(B) Ranged units struggle.** Ranked suspects:
1. **Leash rules (vanilla + ACE).** A unit given a "defend location" order (combat_server_commands_service.lua:401-408) or
   held at a town-alert safety point (town.lua:1024-1036) has a leash. ACE's `chase_entity_until_targetable` refuses to run
   when a leash exists, and target scoring sets targets outside the leash close to 0. The only remaining way to reposition is
   ACE's `move_to_targetable_location`. It tests one straight-line walk per height slice, which often fails among buildings,
   so the archer stands idle.
2. **The planner and the shooter use different range and line-of-sight rules (ACE).** ACE's range is elevation-adjusted:
   targets more than R/2 below the archer (15 blocks for a 30-range bow) are out of range, and targets more than R/2 above
   give NaN, so they are out of range too. The planner also uses float positions while the executor uses grid positions.
   Near the edge of range this can loop: the archer moves, the check fails, the attack aborts, and the cycle repeats.
   (unverified)
3. **Chasing a moving target rarely finishes its A* search (vanilla).** On the 200 save at 1x, `chase_entity_action.lua:226`
   created 1,924 searches in 15 minutes and solved 168, with 5,921 restarts. When a solved path ends outside the leash it is
   silently dropped.
4. **The global attack-recovery wait can stall (vanilla bug).** In `wait_for_global_attack_cooldown_action.lua:26-33`, if
   the timer fires before the cooldown has expired, the code logs "Aborting attack…" and never becomes ready. This was
   logged 5-22 times per 15-minute run on the 200 save, including for player hearthlings. How long each stall lasts is
   unknown.
5. Lower: the combat-idle path search restarts while the unit moves, ACE re-scores targets every ~2.2 blocks of movement,
   ACE lets hunter-role units target animals, and our own sight-sensor engine features could hide targets (our build only).
   Check that last one against a run with `-Vanilla`.

**Probe:** a logging-only mod, `stonehearth_expanded_hcprobe`, built like `stonehearth_expanded_buildprobe`. It wraps about 15 action/component methods
and samples state (hungry hearthlings once a minute, archers every 10 s). Each hungry hearthling and each archer gets one
"stuck at" class, which is what tells the causes apart. It also takes a food census (edible servings and calories by
location, the share that is leased, and non-edible "food") and compares it with demand. Full spec in section 4.

---------------------------------------------------------------------------------------------------------------------------

## 1. Facts that frame both problems

### 1.1 Time scale
- SH: `stonehearth/data/calendar/calendar_constants.json:2` `ticks_per_second: 9` and SH: `calendar_service.lua:240-246`
  `realtime_to_game_seconds(ms) = ms / 9`. One real second at 1x is 111 game seconds, one game hour is about 32 real
  seconds, and one game day is about 13 real minutes. A 15-minute run covers about 26-28 game hours (fewer when the server
  runs below 20 ticks/s; night_final_200 ran at 19.08).
- Calories (SH: `data/constants.json:327-341`, `mixins/base_human/base_human.json:222,477`; ACE base_human only mixes into
  it): max 100, HUNGRY <= 48, FAMISHED <= 24, STARVING <= 0 (`MALNOURISHED`), burn `HOURLY_ENERGY_LOSS 1` x attribute
  `calorie_burn_multiplier` (default 1.0, `constants.json:569`). The burn is changed by ACE weather debuffs (chilly 1.1, cold
  1.3, whiteout 1.5, freezing 1.6, hot 0.9, sweltering 0.85; ACE: `data/buffs/weather/*.json`), the glutton trait (1.2),
  satisfied_belly (0.5) and bed_ridden (0.2). Starving hearthlings lose 5 HP per hour (SH: `consumption_component.lua:290-298`).
  **Correction 2026-11-20 (section 13):** "per hour" is really "per firing of a 30-60 game-minute timer". Stock
  `set_interval` drops the `'1h'` repeat argument, so each hearthling repeats its random first delay (fixed until the next
  load). The colony mean burn is 2 ln 2 = **1.386 x the multiplier per game hour** (each hearthling 1.0-2.0), and starvation
  damage is about 6.9 HP per game hour on average.
- A hearthling that became STARVING during a 15-minute run was therefore already at about 27 calories or less at load and
  ate nothing for the whole run (or burned faster). **The probe must record calories at load.**

### 1.2 Top-level AI priority ladder (who can preempt eating)
| does `stonehearth:top` | priority | entry |
|---|---|---|
| death, be_away_from_town, hestia_run | 1.0 | SH ai/actions/... |
| ACE use_equipped_consumable | 0.96 | ACE ai/actions/use_equipped_consumable_action.lua:9 |
| become/be_incapacitated | 0.9 | SH ai/actions/incapacitate/*.lua:7 |
| town alert (via combat) | {0, 0.85} | SH ai/task_groups/town_alert_task_group.lua:4 |
| recuperate | 0.8 | SH incapacitate/recuperate_action.lua:7 |
| compelled behaviour | 0.7 | SH dispatchers/compelled_behavior_dispatcher_action.lua:5 |
| unit control, depart world | 0.6 | SH dispatchers/human_unit_control_dispatcher_action.lua:5 |
| **combat dispatcher** | 0.5 | SH ai/actions/combat/combat_action.lua:6 |
| rescue | {0.3, 0.4} | SH task_groups/rescue_task_group.lua:4 |
| **solo basic needs (eat / sleep / rest / drink)** | **{0.21, 0.3}** (vanilla {0, 0.3}) | ACE ai/task_groups/solo_basic_needs_task_group.lua:4-10 |
| ACE conversation 0.205, work {0.1, 0.2}, ACE restock {0.1, 0.12}, free time {0.05, 0.1} | | |

Inside basic needs: eat {0.4, 1.0} with utility = hunger score, goto_sleep {0.6, 1.0}, rest_when_injured {0.45, 0.9},
drink {0, 0.39}. A starving hearthling (score 1.0) beats sleep and rest. Work never outranks eating once the eat chain is
**ready**. The real question is whether it ever becomes ready.

### 1.3 Other mods on the 200 save that touch the same code
The 040633 log processes mixintos for cy_potions_plus, cm, care_cats, wizq, hunter, cy_furnitures, goblin_warfare,
swamp_goblins, nordlingmod, bantonia, goblin_foods, firefly_oresmith, archipelago_biome, mammoths_friends, cytan_valley,
easy_mode, cy_weapon_expansion, biomorph_land, serene_league, musicalltiers, gobbo, extra_map_options and cy_baker. It also
loads lostems, citizen_equipment, autoharvest_mod and cy_diplomacy. A scan of every Workshop smod for eat or combat Lua found:
- `hunter.smod: hunter/monkey_patches/hunter_combat_service.lua:17-32` (mixed in at `stonehearth_ace:server:required_loaded`):
  `_calculate_damage` returns 0 when the weapon's `base_ranged_damage` / `base_damage` is missing or < 1. This affects damage
  only, so it is low priority. It also wraps `_on_target_killed` for XP.
- `wizq` and `swamp_goblins` mix `custom_combat_service` into CombatService (wizq: extra buff helpers; swamp_goblins: replaces
  `start_cooldown` with the same logic plus a thought bubble). No change to range, line of sight or targeting.
- `care_cats` / `cm`: their own `stonehearth:eat` copies (the ACE eat_action plus a different seat action), but only in the
  feline and big-bird eating packs. Human colonists are not affected.
- `goblin_warfare` / `wizq` kite actions and `swamp_goblins` combat actions are aliases for their own unit types only.
No mod other than ACE overrides the human eating chain or the human ranged-attack chain.

---------------------------------------------------------------------------------------------------------------------------

## 2. (A) Hunger

### 2.1 How the decision is made (chain, with entries)
1. **Hunger state and score.** SH: `components/consumption/consumption_component.lua:63-75` (state), `:77-88` (score 0..1),
   `:90-114` `get_min_hunger_to_eat_now()`: 0.33 normally, lower near breakfast (7) and dinner (20), minus 0.1 if the
   hearthling ate in the last 1800 s so it eats until full. Hourly burn is at `:271-282`. ACE patches the class
   (ACE: `monkey_patches/ace_consumption_component.lua`): `consume_calories` `:169-201` (adds drink satiety), `_get_quality`
   `:117-158` (intolerances, LOVELY), and the hourly timer is held until the camp is placed (`:44-59`).
2. **The eat action (ACE override of SH `ai/actions/eat_action.lua`): ACE `ai/actions/eat_action.lua`.**
   - `start_thinking` `:13-40`. One food filter is shared by everyone (`EatingLib.make_food_filter()`). A rater depends on
     preferences, intolerances, meal-hour type and weather. A calendar interval runs `_reconsider_filter` every 25-30 game
     minutes (`:38`).
   - `_reconsider_filter` `:66-91`. When the hour type (breakfast / lunch / dinner) or the weather type changes, a hearthling
     that is ready but has not started gets `_mark_unready(true)`: `clear_think_output` followed by an immediate re-ready.
     **Every hungry hearthling's food search restarts together**, 3 times a game day plus every weather change.
   - `_rethink` `:93-106` compares the hunger score with the minimum. `_mark_ready` `:108-118` sets the think output and fires
     `stonehearth:entity:looking_for_food`. `_mark_unready` `:120-132` does nothing once `start` has run.
   - Compound: `get_food` then `find_seat_and_eat` (`:134-140`). **All steps must think-ready before the chain can run.**
3. **ACE's eating pack** (ACE: `ai/packs/eating_ai_pack.json`, `actions: override`) keeps `get_food_trivial`,
   `get_food_from_container`, `get_food_container_from_storage` and ACE's `get_food_from_container_(no_)reserve`. It
   **drops** vanilla `get_food_on_ground` and `get_food_from_storage`, the branches for loose `food`-material items.
4. **What counts as edible (ACE).** ACE: `monkey_patches/ace_eating_lib.lua:22-31` `is_edible`: the item's catalog entry must
   have `food_satisfaction`. That field is only written for food containers whose serving has `stonehearth:food.default`
   (ACE: `lib/catalog/catalog_lib.lua:447-476`, which also stores `food_servings = ceil(stacks / stacks_per_serving)`). Rating:
   `:42-108` quality from the catalog (+10 % if preferred, +4/-1 for weather, -2..+3 for meal hour), clamped at
   UNPALATABLE; `:122-129` rating = (quality - 1) / (MAXIMUM - 1), with ACE MAXIMUM = 7 (ACE: `data/constants.json:187-191`).
   Rating 1.0 needs effective quality >= 7 (a breakfast or weather bonus on cooked food). Most food rates below 1.0.
   The containers also require `player_id == hearthling's player` (ACE `get_food_from_container.lua:16-26`, same in the
   storage branch).
5. **Ground and stockpile branch.** ACE: `ai/actions/get_food_from_container.lua:41-52`:
   `find_best_reachable_entity_by_type` -> `find_path_to_reachable_entity` -> `follow_path` -> `stonehearth_ace:get_food_from_container`.
   - SH: `ai/actions/find_best_reachable_entity_by_type.lua:17-20` (`max_items_to_examine` 200), `:64-101` `consider`. Below
     rating 1.0 nothing is chosen until the item finder is **exhausted** or 200 items have been seen. The ACE mixin
     (ACE: `monkey_patches/ace_find_best_reachable_entity_by_type.lua:45-87, 104-142`) keeps this logic. **Neither version has
     `on_reject`**, unlike `find_reachable_entity_type.lua:174-177`, which remembers rejected items. The rating ignores
     distance.
   - The item finder (SH: `components/item_finder/item_finder.lua:11-66`, `item_search.lua:119-201`) judges reachability by
     topology, and **skips items leased by others** (`can_acquire_ai_lease`; it re-offers an item when its lease is released).
   - SH: `ai/actions/find_path_to_reachable_entity.lua:72-76`. When the A* search is exhausted the action calls `ai:reject`.
     The A* cost bound is `max(1024, 20*h)`, or **128 if seeding produced two or more nodes**, and it is not recomputed when
     destinations are added (`docs\re_astar_waste.md` 1.1). "Cost bound" is the only failure kind seen on this save
     (perf_astar_findings).
6. **Storage branch.** ACE: `ai/actions/get_food_container_from_storage.lua:41-61`:
   `find_reachable_storage_containing_best_entity_type` -> `find_entity_type_in_storage` -> `goto_entity_in_storage` ->
   `stonehearth_ace:get_food_from_container`.
   - ACE: `ai/actions/find_reachable_storage_containing_best_entity_type_action.lua:33-59` skips stockpiles, ACE "consumer"
     storage, non-public storage and quest storage (`allow_item_removal`). The header (`:1`) claims ignore_leases handling,
     **but no lease check exists**. A storage whose food is all leased can still be picked. The rating, `:61-87`, is the
     best item rating with no distance term.
   - ACE: `monkey_patches/ace_find_entity_type_in_storage_action.lua:6-61` picks a leasable item. If none is leasable it
     ends as "dead: no reservable matching items" and **does not retry** until the branch re-thinks.
   - SH: `ai/actions/goto_entity_in_storage_action.lua:26-58` -> SH `run_to_entity_action.lua:33-44` (`goto_entity` =
     `wait_until_reachable` + **`find_path_to_entity`** + follow_path) -> SH `ai/actions/find_path_to_entity.lua:106-113,
     144-167`. If the search is not thinking ahead, the hearthling's position is traced, and **once it has moved more than
     2 cells the search is destroyed and restarted from the new cell**.
7. **Serving.** ACE: `ai/actions/get_food_from_container_no_reserve.lua:15-22`. Only containers with `require_reservation`
   are reserved; just 3 ACE jsons set it (lingonberry basket, jerky, water well mixin). So many hearthlings can head for the
   same container. ACE `get_food_from_container_adjacent.lua:35-41` releases the lease and then aborts with "Cannot eat:
   Food container is empty" if `consume_stack` fails. When the container is destroyed (last serving taken) the others abort
   with "object monitor detected destroy".
8. **Seat.** SH: `eat_on_chair_action.lua:9` (only if calories > 1), ACE `ai/actions/sitting/sit_on_chair_action.lua:8-38`
   (`goto_entity_type` to an unused chair), SH `eat_on_ground_action.lua:9-11` (wander 3-5 cells and sit), then SH
   `eat_item_action.lua:15-51` -> `consume_calories`.
9. **Alerts.**
   - "Starving": SH `starvation_component.lua:46-96`, raised once on the transition to STARVING (`ignore_on_repeat_add`) and
     **also run at `radiant:game_loaded`** (`:13-17`).
   - "Where is food" (correction 2026-11-20: ACE's 60-80 s constants are dead code; the stock 45-60 real s timer of
     SH `food_available_observer.lua:5-6, 72` is the one that runs): ACE `monkey_patches/ace_food_available_observer.lua:6-7, 36-50, 52-102`. 60-80 real seconds after
     `looking_for_food`, it runs a ground search and a storage search, and shows the alert only if both are exhausted with
     nothing found. It also depends on a gameplay setting. **If players see "starving" without "where is food", food was
     findable but not eaten.** (Check whether the setting is off.)

### 2.2 Evidence from existing runs (200 save, 1x)
- **Path searches to storage restart while the hearthling moves.** `runs\20261118_210459` pathprobe lines, summed over the
  run (starts / solved / cancelled; tag = search kind | destination | hearthling's current activity):
  `fpte_restart|storage|collect_building_material` 10,035 / 441 / 9,587; `fpte_restart|storage|fabricate_structure`
  5,060 / 140; `fpte_restart|storage|restock` 3,936 / 158; **`fpte_restart|storage|eat` 1,456 / 55**;
  `fpte_restart|storage|drink` 489 / 37; but **`fpte_now|storage|idle` 10,913 / 6,765**. Storage searches solve while the
  hearthling stands still and almost never while it walks. These lines are a "top N per minute" list, so totals are lower
  bounds.
- **A* load and outcomes.** `runs\20261119_021201\astar_outcomes.tsv` (986 s): solved 115,010, cancelled 74,345, cost-bound
  6,453 (12.6 % of A* work), destroyed mid-search 57,706, restart threw the closed set away 219,486. Per Lua site
  (`astar_sites.tsv`): `find_path_to_reachable_entity.lua:80` created 58,000 / solved 43,649 / failed 6,957 (cost bound
  3,691) / cancelled 18,917; `find_path_to_entity.lua:100` created 72,109 / solved 20,555 / cancelled 52,560. **The sites
  are generic, so these files cannot separate eating from other branches.** Search names only carry the hearthling.
- **Native item search cost.** night_final_200 `bench.txt`: ItemFinder::Work 15.0 M calls (47.6 s), ItemPathFinder 122.8 s
  inclusive per 15 minutes. That is the backend of every `find_best_reachable_entity_by_type`.
- **Log signs in the eat chain** (`20261119_040633\stonehearth.log`, 15 min):
  - 39 x `[stonehearth:get_food] ignoring bad frame transition to "unit_ready" from "finished"`. They come in clumps:
    13 hearthlings in the same millisecond at 04:14:51.82, then 11 at 04:15:23-34, 5 at 04:21:19 and 4 at 04:22:12. A
    shared trigger (hour-type or weather reconsider, or a storage cache reset) seems likely (unverified). 021201: 37,
    210459: 65.
  - Only 4 "object monitor detected destroy" aborts in food actions (`get food from container (no reserve / adjacent)`,
    `go to entity in storage`). Racing for the same container is not frequent in the log.
  - The log has no hunger or starvation lines; the game does not log them.

### 2.3 Suspected causes, ranked
| # | cause | vanilla / ACE | mechanism (entries above) | evidence | confidence |
|---|---|---|---|---|---|
| A1 | Storage food branch never becomes ready while the hearthling moves | vanilla code (find_path_to_entity position restart); ACE routes food in storage through it; worse at 200 pop because A* wall time per search is long | 2.1 step 6 | pathprobe: storage searches solve 4 % while working vs 62 % idle; the `eat` tag 3.8 % | medium (unverified that it is the eat branch) |
| A2 | "Best" search waits for exhaustion and loops on an unreachable or failing item | vanilla (no `on_reject`, the 200-item / 1.0 rule); ACE rating rarely 1.0, ignores distance, flips at meal hour and weather | 2.1 steps 4-5 | cost-bound failures exist (6,453 per 15 min) but are not attributed | medium-low (unverified) |
| A3 | Eating outranked: soldiers with standing orders (hold location, ongoing combat), town alert, unit control, rescue | vanilla | 1.2 | combat in every 200 run (music lines, goblin raid at about 16 min) | medium for soldiers, low for workers |
| A4 | Alert burst at load from hearthlings already starving in the save | vanilla | starvation_component.lua:13-17 | not measured | medium (cheap to settle) |
| A5 | Real shortage of **edible** food: UI counts include non-edible items or the wrong places, and demand is underestimated | ACE (container-only rule, owner check, storage exclusions); vanilla score counts category `food` only (SH `inventory.lua:372-374`) | 2.1 steps 3-4, 6; section 2.4 | not measured | medium |
| A6 | Every candidate storage has its food leased by others (haulers, restock) | ACE (no lease check in the storage filter, dead branch with no retry) | 2.1 step 6 | not measured | low-medium |
| A7 | Racing to the same container with no reservation, then abort and full re-search | ACE (no_reserve) | 2.1 step 7 | 4 destroy aborts per 15 min | low |
| A8 | Synchronised restarts at meal-hour and weather changes | ACE | ACE eat_action.lua:66-91 | clumped bad-frame warnings | low (delay only) |

There is no 5 s failsafe in the eat chain. ACE's failsafes exist only in building actions (ACE
`ai/actions/fabrication/fabricate_chunk_action.lua:12,67`, `build_item_type_on_structure.lua:10,159`,
`build_item_type_tag_on_structure.lua:12,164`). In the eat chain, A* searches end only by solve, cost bound, position
restart, `stop_thinking` or the destination being destroyed.

### 2.4 "Is there genuinely not enough food?" How to count it
- (Correction 2026-11-20, section 13: multiply the demand below by ~1.39, i.e. about 33 calories per citizen per game day
  at multiplier 1, and hungry -> starving takes 24-48 game hours, about 35 on average.)
- **Demand per game day** = sum over citizens of `24 x hourly_calorie_loss (1) x calorie_burn_multiplier`. For 200
  hearthlings that is about 4,800 calories per game day, or about 7,700 in freezing weather. Measured over the 217
  vanilla+ACE serving jsons, `stonehearth:food.default.satisfaction` ranges 8-200, typically 40-60 (median about 45). That
  is **about 107-170 servings per game day**: one game day every 13 real minutes at 1x, so about 8-13 servings per real
  minute, and 3x that at 3x speed. Current backlog = sum of `max(0, 48 - calories)`.
- **Supply** = for each item in the player's inventory with catalog `food_satisfaction`:
  `ceil(stacks / stacks_per_serving) x food_satisfaction`. Split by:
  - where it is: public storage (not a stockpile), stockpile, ground, non-public or quest storage, carried or in a backpack;
  - whether it is leased by someone else;
  - whether its `player_id` differs from the player's.
  Report "days of food" as supply / demand. Also list items in categories `food`, `food_prepared` or `cooking_ingredient`
  **without** `food_satisfaction` (raw ingredients, iconic forms, mod foods that are not containers). These look like food
  in the UI, but ACE humans will not eat them.
- The probe below computes all of this live. No save parsing is needed.

---------------------------------------------------------------------------------------------------------------------------

## 3. (B) Ranged combat

### 3.1 How the decision is made
1. **Choosing a target.** ACE overrides the whole observer (ACE: `ai/observers/find_target_observer.lua`):
   - `_check_for_target` `:494-540`. A player unit only switches target if the new score is at least 2x the current one
     (SH `constants.json:468-475`).
   - `_attack_target` `:548-581` creates a one-shot `stonehearth:combat:attack_after_cooldown` task in
     `solo:combat_unit_control`. When the target changes, the old task is destroyed (`:561-563`).
   - `_calculate_target_cost_benefit` `:620-691`. The score is 0 if the target is not in the **sight sensor** (unless it is
     already the primary target), is hidden or untargetable, or is outside the leash, where the score is aggro minus
     10 x distance outside. Otherwise it is divided by distance and raised for damaged targets.
   - `_on_grid_location_changed` `:460-478` re-scores everything after each move of about 2.2 blocks (squared distance 5).
   - `_find_target` `:583-618`. Passive stance gives no target; defensive stance only answers attackers from the last 5 s.
   - ACE `:375-395`. Units with the `hunter` role (vanilla archers have it, SH `jobs/archer/archer_description.json:19`)
     accept any score above 0, which includes animals.
2. **Attack chain.** SH: `combat/attack_after_cooldown_action.lua:12-16` = `wait_for_global_attack_cooldown` (`:12-34`),
   then `stonehearth:combat:attack`, then `set_global_attack_cooldown` (1000 ms, `:9,15`). Inside
   `solo_combat_unit_control_task_group.lua:4-18` this runs at 0.33 of {0.10, 0.65}. The whole thing sits under the combat
   dispatcher at 0.5. The combat-idle dispatcher is 0.15; it first needs `find_path_to_entity` to the target
   (`combat_idle_dispatcher.lua:13`).
3. **The three ranged options** (SH `ai/packs/ranged_combat_ai_pack.json`; ACE adds `combat:idle:ready`):
   - from current location, 0.4 (`attack_ranged_from_current_location_action.lua:10-23`):
     `check_entity_targetable` (`check_entity_targetable_action.lua:32-82`: weapon, not outside leash, target not
     suspended, `in_range_and_has_line_of_sight`, not on a ladder), then bump_allies, then attack_ranged;
   - move to targetable location, 0.3 (`attack_ranged_move_to_targetable_location_action.lua:10-24`);
   - path to target, 0.2 (`attack_ranged_path_to_target_action.lua:10-24`) = `chase_entity_until_targetable`.
4. **Moving to a firing spot (ACE override).** ACE: `ai/actions/combat/move_to_targetable_location_action.lua`. It gives up
   if speed < 1 (`:67-73`) or the target is already targetable (`:77-80`). `_find_location` (`:139-190`) builds the
   supported region of the leash cube (or sight radius) for heights 0-5. For each height slice it takes the point closest
   to the target and makes **one straight-line walk** to it (`get_direct_path_end_point`, `:178`). It accepts the end point
   if `location_in_range` and `has_potential_line_of_sight` hold for that point and the target's **float** location
   (`:180-181`). It is re-evaluated on every grid move of the target. Moving there is `goto_location` with a callback that
   stops as soon as the target is targetable.
5. **Chasing (ACE override).** ACE: `ai/actions/combat/chase_entity_until_targetable_action.lua`. It does not run if speed
   < 10 (`:63-69`) or **if the entity has any leash** (`:71-75`). Then SH `ai/actions/chase_entity_action.lua`: a direct
   path first, otherwise an A* search (`:216-235`, named "chase entity"). It re-plans direct paths as the target moves
   (`:89-140`). **A path whose end is outside the leash is silently ignored** (`:247-251`): no think output and no reject.
6. **Range and line of sight.** SH `services/server/combat/combat_service.lua:837-847` `in_range_and_has_line_of_sight`
   calls `in_range`, which ACE replaces (ACE: `monkey_patches/ace_combat_service.lua:616-637`). ACE's version uses **grid**
   positions and `location_in_range` (`:639-652`) on horizontal distance with an elevation adjustment:
   - `R x sqrt(1 + 2*dy/R)`;
   - **false if the attacker is at least R/2 above the target** (`:642-645`);
   - `sqrt` of a negative number, i.e. NaN, so also false, **if the target is more than R/2 above**.
   Line of sight is vanilla `_physics:has_line_of_sight(attacker, target)` (`:807-810`). Bow ranges are 30-45 (ACE
   `entities/weapons/*`).
7. **Shooting.** SH `combat/attack_ranged_action.lua`:
   - `start_thinking` `:20-46`. `_choose_attack_action` `:48-63`: if every ranged attack is on cooldown it retries every
     1 s.
   - `run` `:74-115` aborts on a ladder, with no weapon, or when `in_range_and_has_line_of_sight` is false ("Target out of
     ranged weapon range or not in sight").
   - `_shoot`, replaced by ACE (`monkey_patches/ace_attack_ranged_action.lua:95-155`), creates the projectile and the
     damage on impact.
8. **Leashes.** Set by "defend location" orders (SH `combat_server_commands_service.lua:160-169, 401-408`; radius = default
   sight radius / 2), by town-alert safety points (SH `town/town.lua:1024-1036`, `SAFETY_POINT_LEASH_RANGE` 16) and by GM
   encounters (ACE `ace_game_master_lib.lua:14`, +10). Leashes are square (`combat_service.lua:942-971`).
9. **Kiting (ACE override).** ACE: `combat/combat_idle_kite_action.lua:16-91`. Kiting happens only between shots (idle
   priority) and only if the unit is no more than 3 blocks above the target and a direct path from the target is at most
   the weapon range. This is more restrictive than vanilla.

### 3.2 Evidence
- **Global attack-recovery stall** (SH `wait_for_global_attack_cooldown_action.lua:26-33`): the "Aborting attack.
  Global_attack_recovery on X still not expired" error appears in every checked run. 040633: 16, including player
  hearthlings `12972886` x2, `23328` and `12380676` at 04:09; the rest are goblins, summons and a giant wolf at 04:22.
  021201: 7. 210459: 11. 005207: 5. 042312 (100 save): 7. 034555 (base_speed3_200, 3x): 22. The code then never sets a
  think output, so the attack chain stays unready until something makes it re-think. How long that takes is unknown.
- **Chase A*** (021201, 15 min): `chase_entity_action.lua:226` created 1,924, solved 168, never solved 1,732, 5,921
  restarts. Earlier docs show the "dst inside closed bounding box changed" restarts come mostly from this site (a moving
  target). Melee and pets use it too, so it is not archer-specific.
- **Combat-idle path searches** (pathprobe 210459): `fpte_restart|stonehearth:monsters:forest:cougar|combat` 268 starts /
  0 solved; `...|chase_entity` 260 / 0. Path searches to the enemy are thrown away on every move while the unit is fighting
  or chasing.
- The 040633 log has 83 "in_combat = true" music-state lines, in two clusters: 04:08-04:09 and 04:20-04:23. The game was
  started at 04:06:30, so the fights come about 2 and about 14-17 minutes in. A 15-minute hands-off run does contain
  combat.

### 3.3 Suspected causes, ranked
| # | cause | vanilla / ACE | how it shows up | confidence |
|---|---|---|---|---|
| B1 | Leashed units cannot chase; targets outside the leash score about 0; ACE's straight-line firing-spot search fails in built-up areas | ACE (no chase under any leash, `_find_location`) + vanilla leash scoring | archer has a primary target or a hostile nearby, has a leash, is not targetable, `_find_location` returns nil, no shots | medium-high (unverified) |
| B2 | Planner and executor disagree (float vs grid target position, `has_potential_line_of_sight` at a hypothetical point vs real line of sight at run time) and ACE's elevation rule | ACE | repeated `attack_ranged:run` aborts "out of range or not in sight", zero-length moves to the "firing spot", AI "confused" backoffs; archers on walls or towers at least R/2 above the target never shoot | medium (unverified) |
| B3 | Chase A* never finishes for moving targets; solved paths outside the leash dropped silently | vanilla | many chase A* starts, few solved; status stays "chase" | medium |
| B4 | Global attack-recovery stall | vanilla bug | stall events, long gaps between shots while in range and in sight | low-medium |
| B5 | Target churn: re-scoring on own movement, new task per target, ACE hunters picking animals | ACE + vanilla | many `_attack_target` changes per archer per minute; targets that are animals | low |
| B6 | Our engine's sight-sensor features (`sensor_dedup/tile_skip/nochange/incr=1`) leave a hostile out of `sight_sensor` contents, so the score is 0 | ours only | hostile in weapon range and in sight, but not in the sensor; compare with `-Vanilla` | unknown |
| B7 | Kiting churn, speed limits (< 10 no chase, < 1 no repositioning), hunter-mod damage 0 | ACE / hunter | kite counts, speed values | low |

---------------------------------------------------------------------------------------------------------------------------

## 4. Probe spec: `mods\stonehearth_expanded_hcprobe` (logging only; do not write it before this spec is agreed)

### 4.1 Form and installation (same pattern as `stonehearth_expanded_buildprobe`)
- Manifest: namespace `stonehearth_expanded_hcprobe`, depends on `stonehearth`, `server_init_script`. Log with
  `radiant.log.write_('stonehearth_expanded_hcprobe', 0, 'hcprobe: ' .. msg)`. Each wrapper is `before` / `after` around the original
  with `pcall`-protected bookkeeping, as in buildprobe `wrap()`. It never changes arguments, return values, think outputs or
  call order. Get classes the buildprobe way: `radiant.mods.load_script(alias)`, then `_base_action` for compound actions
  (`compound_action_factory.lua:39`). Mark each class with `_stonehearth_expanded_hcprobe` against double wrapping. Respect the sandbox
  (no `debug.getupvalue`; memory note game-lua-sandbox).
- Install times:
  - (1) In a **synchronous** `radiant:required_loaded` handler, wrap `StarvationComponent._adjust_status` (no mod patches
    it) so the alerts raised at `radiant:game_loaded` are seen.
  - (2) Wrap everything else in `stonehearth_ace:server:required_loaded` (fired by ACE right after its mixins,
    `stonehearth_ace_server.lua:329-334`), deferred with `radiant.on_game_loop_once` so it runs after stonehearth_expanded_acefix,
    hunter and wizq.
  - (3) On `radiant:game_loaded`, take the "at load" census and hunger histogram.
  - (4) Timers: `radiant.set_realtime_interval` every 10 s (archer samples), 60 s (summary lines) and 300 s (food census;
    plus once at load and at the end).
- Per-entity state tables are keyed by entity id and hold timestamps (real time via `radiant.get_realtime()`, game time via
  `stonehearth.calendar:get_elapsed_time()`).

### 4.2 Hunger hooks
| id | wrap | condition | record |
|---|---|---|---|
| H1 | SH `components/starvation/starvation_component.lua` `_adjust_status` (:46) | — | before/after `self._is_malnourished`. false->true = `starve_on` {id, calories, burn multiplier, during_load = before the first 60 s tick}; true->false = `starve_off` |
| H2 | ConsumptionComponent `consume_calories` (ACE :169) | — | eats per minute, calories gained (after - before), food uri, posture; `last_eat_t` per hearthling |
| H3 | Eat (`stonehearth:actions:eat`, ACE eat_action.lua) `_mark_ready`, `_mark_unready(reconsidering)`, `_reconsider_filter`, `start`, `stop`, `stop_thinking` | — | t_ready; count of reconsider restarts (and whether hour type or weather changed); ready-to-start latency histogram (0.1/0.5/1/2/5/10/30/60/300 s buckets as in buildprobe); started without eating |
| H4 | FindBestReachableEntityByType (SH + ACE mixin) `start_thinking`, `_set_result`, `start`, `stop_thinking` | `args.description` in {'food container filter', 'find path to food container'}, or the filter is the ACE food or storage-food filter | per search: branch (ground or storage), t0, time to result, `self._items_examined`, `self._exhausted`, chosen item id and rating; "stopped while still searching" (duration); "exhausted with nothing"; `start` invalid (predicted in before: `not exists or not filter(result)`); **same item chosen again within 10 min** (loop counter per (hearthling, item)) |
| H5 | SH `find_path_to_reachable_entity.lua` `start_thinking`, `stop_thinking`, `_on_destination_destroyed`, plus a PATHCTX wrap of `PathFinderComponent:find_path_to_entity` (as buildprobe v5) | destination `is_edible` (ACE rule) | outcome solved / exhausted (= reject, cost bound) / cancelled by stop_thinking / destination gone, with duration; **repeat exhausted on the same (hearthling, item)**; straight-line distance to the item |
| H6 | SH `goto_entity_in_storage_action.lua` `start_thinking` (:26) to tag; SH `find_path_to_entity.lua` `_start_pathfinder` (:59), `_on_position_changed` (:144), `stop_thinking` (:185), and the PATHCTX solved/exhausted wrap | tag when `args.entity` is edible: (hearthling, storage) = eat-storage | per eat-storage search: starts, **position restarts**, solved, exhausted, time to solve; the hearthling's status-text key at each restart (what it is doing while moving) |
| H7 | ACE `ace_find_entity_type_in_storage_action.lua` `start_thinking` | filter is the food filter | after: count passing items and passing-and-leasable items (`stonehearth.ai:can_acquire_ai_lease`). **None leasable = `all_leased`**; record who holds the leases (`get_ai_lease_owner` -> that entity's status text) |
| H8 | ACE `get_food_from_container_adjacent.lua` `run`; `stop` of `stonehearth_ace:get_food_from_container(_no)_reserve` | — | before: container stacks; serves = consume_calories within the same run; runs that stopped without a serve (empty or destroyed) = race |
| H9 | FoodAvailableObserver `_set_failure` (ACE :36), `_reset_timer` (SH :83) | — | per hearthling: ground or storage search exhausted (no reachable food) vs found; whether the "where is food" alert was shown (gameplay setting) |
| H10 | 60 s snapshot of every citizen (`stonehearth.population:get_population(pid):get_citizens()`) | hunger state >= HUNGRY, or ate nothing for over 30 game hours | calories, score, min-to-eat, burn multiplier, job uri, `ai:get_status_text_key()`, `ai:get_active_activities()` (combat, unit_control, compelled_behavior, eat, work, rescue, incapacitation...), in party, has leash, carrying, incapacitated, in combat, plus the H3-H9 stage |
| H11 | Food census at load, every 300 s and at the end | player inventory `get_all_items()` | section 2.4: edible servings and calories by location class / leased / owner mismatch; top 10 food-like but non-edible uris; demand per game day, backlog, days of food. Also catalog `food_servings` total, as the ACE UI would show it. Measure its cost on the first call; drop to load-and-end only if it is over 50 ms |

**Classifying each hungry hearthling (60 s line: counts per class, plus up to 6 examples with id, calories, class and
evidence):**
- `EATING` / `ATE_RECENTLY`: the eat chain started, or the hearthling ate in the last 2 minutes.
- `OUTRANKED`: an eat food search or path was ready recently, but the current activity is combat, unit_control,
  compelled, town alert, rescue or incapacitation (A3).
- `STORAGE_PATH_CHURN`: an eat-storage search with 3 or more position restarts and 0 solves in the last minute, while the
  status is a work activity (A1).
- `SEARCHING`: an H4 search running over 30 s with no result and not exhausted (A2, slow finder).
- `PATH_LOOP`: H5 exhausted 2 or more times on the same item, or H4 re-chose an item after a reject (A2, cost bound).
- `ALL_LEASED`: H7 storage with food but nothing leasable (A6).
- `NONE_REACHABLE`: H4 exhausted with nothing on both branches, or H9 failed on both (A5 / reachability).
- `RACE`: H8 runs with no serve (A7).
- `NOT_THINKING`: Eat not ready although the state is >= HUNGRY (mealtime threshold, or no eat action, e.g. a non-human
  pack).

The **load line** gives the hunger histogram at `game_loaded` and the number of `starve_on` events during load (A4).

### 4.3 Ranged-combat hooks
| id | wrap | record |
|---|---|---|
| R0 | — | archer set, rebuilt every sample: citizens whose main weapon's `weapon_data.range` is set, or job role `ranged_combat` |
| R1 | SH `attack_ranged_action.lua` (with ACE mixin) `start_thinking`, `_choose_attack_action`, `run`, `stop`, `_shoot` | thinks; cooldown waits (`self._think_timer` set after `_choose_attack_action`); runs; **abort reason predicted in `run` before** (ladder / no weapon / not in_range / no LOS); shots per archer (last shot time) |
| R2 | SH `check_entity_targetable_action.lua` `_update_think_output` (:32) | ready / clear transitions; on clear, the reason (outside leash / suspended / not in range / no LOS / ladder), at most once per archer per second |
| R3 | ACE `move_to_targetable_location_action.lua` `_find_location` (:139), `_update_think_output` (:48) | calls, ms (avg / max), nil vs found; **found == current grid cell** (edge spin); give-ups (speed < 1, already targetable) |
| R4 | ACE `chase_entity_until_targetable_action.lua` `_update_think_output` (:45) | clears by reason: **has_leash**, speed < 10, target invalid, already targetable; readies |
| R5 | SH `chase_entity_action.lua` `start_thinking`, `_get_astar_path`, `_set_think_output`, `stop_thinking`, `run`, `_try_recalculate_path` (archers only) | direct-path start vs A* start; A* solved vs cancelled; **path dropped as outside leash** (`_path_is_outside_leash` predicted before `_set_think_output`); recalculations |
| R6 | SH `wait_for_global_attack_cooldown_action.lua` `start_thinking` (:12); while it runs, temporarily wrap `stonehearth.combat.set_timer` (SH combat_service.lua:434) so the timer callback is wrapped | **stall** = the callback fires while `state:in_cooldown('global_attack_recovery')` is still true: entity, overshoot (end_time - now), game speed; stall length = time until that entity's next wait `start_thinking` or next shot |
| R7 | ACE `find_target_observer.lua` `_attack_target` (:548), `_find_target` (:583), `_on_grid_location_changed` (:460) | target changes per archer per minute (nil->T, T->T', T->nil); stance; re-score count; target player id (`animals` = hunting) |
| R8 | ACE `combat_idle_kite_action.lua` `start_thinking` (:16) | kites decided per minute |
| R9 | 10 s sample per archer | primary target, stance, leash (center, range, target distance outside), horizontal distance, dy, weapon range, ACE `in_range`, `has_line_of_sight`, 3D distance, on ladder, global cooldown left, status-text key, active activities, speed attribute; **sensor check**: for each hostile within weapon range and in line of sight, is `get_sight_sensor(archer):contains_contents(id)` true? |

**Classifying each archer per 10 s sample (60 s line: archer-samples per class, plus shots, runs, aborts by reason, chase A*
starts / solved / dropped outside leash, `_find_location` calls / nil / ms, stalls (n, avg, max), target switches, kites;
up to 6 examples):**
- `SHOOTING`: a shot in the last 10 s.
- `NO_TARGET`: no primary target and no hostile in sight.
- `NO_TARGET_BUT_HOSTILE`: a hostile in weapon range and line of sight but no target, split by passive/defensive stance,
  outside the leash (B1), not in the sensor (`SENSOR_MISS`, B6) or hunting.
- `READY_NOT_SHOOTING`: target in range and in sight but no shot for 10 s; split by stall (B4), cooldown wait, other
  activity, or run aborts (B2).
- `OUT_OF_RANGE_LEASHED`: has a leash, `_find_location` nil (B1).
- `ELEVATION_BLOCKED`: 3D distance <= range but ACE `in_range` false because dy >= R/2 or -dy > R/2 (B2).
- `NO_LOS`: in range but no line of sight.
- `CHASING`: chase running or its A* pending (B3).
- `SPIN`: 3 or more run aborts "out of range or not in sight" in 60 s, or zero-length firing-spot moves (B2).
- `KITING` (B7).

### 4.4 How the results separate the causes
| result in a 15-min 1x hands-off run | points to |
|---|---|
| `starve_on` mostly during load, few new ones | A4 (alerts come from the save) |
| hungry hearthlings mostly `STORAGE_PATH_CHURN`, the same hearthlings eat once they stand still, stockpile eaters fine | A1 |
| long `SEARCHING` times, many "exhausted after 200 items", `PATH_LOOP` on the same items | A2 |
| hungry and starving are mostly soldiers or units in `OUTRANKED` (combat, unit_control, alert) | A3 |
| census: few edible servings in reachable public storage, or days of food < 1-2, or much "food" that is non-edible / NPC-owned / in backpacks; `NONE_REACHABLE` | A5 |
| `ALL_LEASED` with lease holders that are haulers or restockers | A6 |
| many `RACE` | A7 |
| archers `OUT_OF_RANGE_LEASHED` / `NO_TARGET_BUT_HOSTILE (outside leash)` | B1 |
| `SPIN` / `ELEVATION_BLOCKED` / run aborts | B2 |
| `CHASING` with A* solved << started | B3 |
| `READY_NOT_SHOOTING` with stalls of more than a few seconds | B4 |
| `SENSOR_MISS` > 0 in our build and 0 in the `-Vanilla` run | B6 |

### 4.5 Run plan and cost
- Two runs, each 15 minutes, hands-off at 1x on the NEW 200 save with the probe deployed to `C:\Dev\Stonehearth\mods`: one
  with our default build, one with `bench_run -Vanilla`. Base-game column rule; this also settles whether our A* budget trim
  or sensor features make A1, B3 or B6 worse. Check with the other chats before deploying or launching.
- Add a `tools\hcprobe_sum.ps1` like `pathprobe_sum.ps1` / `buildprobe_sum.ps1`. Keep the probe out of the timed benchmarks
  (it adds Lua work: one LOS raycast per archer per hostile in range every 10 s, wrappers on hot path-search functions).
- If combat in 15 minutes is too thin (the 040633 run had fights at about 2 and about 14-17 minutes), add a longer
  combat-only run, or a play test where the user orders a defend banner.

## 5. Open questions
- Which branch actually produces the `fpte_restart|storage|eat` lines: eat-from-storage or drink-from-storage (ACE drink also
  uses `goto_entity_in_storage`)? H6 answers this.
- What triggers the clumped `get_food ... ignoring bad frame transition` warnings (the frame logic is native)?
- Are many of the starving hearthlings soldiers with "hold location" orders? A player could check this in the game in a
  minute.
- Is ACE's `show_food_unfindable_notification` gameplay setting off on the user's machine? If it is off, the absence of
  "where is food" alerts means nothing.

## 6. Probe built (2026-11-19, AI chat): `mods\stonehearth_expanded_hcprobe`
Files: `stonehearth_expanded_hcprobe_server.lua` (shared helpers, install order, timers, hunger H1-H11) and `hcprobe_combat.lua`
(R0-R9, loaded by the first with `radiant.mods.require('stonehearth_expanded_hcprobe.hcprobe_combat')` since 2026-11-19, see 7.3). Logging only: every wrapper is pcall-protected bookkeeping
before / after the original and passes every argument and return value through. Never shipped or baked.
- Deploy: copy the folder to `C:\Dev\Stonehearth\mods\stonehearth_expanded_hcprobe`, run, remove it afterwards. It stays deployed in a
  `bench_run -Vanilla` run (that switch parks only our fix mods), so both runs of 4.5 carry it.
- Lines (game log, `hcprobe:`): `installed (hunger: ...; combat: R1 n, R2 n, ...)` (what was hooked, or why not);
  `starve_on <id> calories= during_load= status=`; `load citizens= states s/n/h/f/st starve_on_during_load=`;
  `hmin states ... classes CLASS=n ... counts h.* ... ex ...` (60 s); `food <load|periodic> player= citizens=
  edible_items= servings= (public, ground, other storage, carried; leased, other owner) servings/citizen=
  nonedible_foodlike ...` (load + 300 s; switches itself to load-only above 50 ms); `cmin archers= samples=
  classes[CLASS[/sub]=n] find n= nil= same_cell= ms_avg= ms_max= stalls n= avg= max= active= sensor_miss= | c.* counters
  | ex ...` (60 s); `hist <name> n= avg= max= <buckets>` (60 s, real seconds; `_gms` = game seconds).
- Summary: `powershell -File tools\hcprobe_sum.ps1 <run>\stonehearth.log [from HH:mm:ss] [to HH:mm:ss]`.
- Hunger classes as 4.2 (precedence EATING, OUTRANKED, STORAGE_PATH_CHURN, PATH_LOOP, ALL_LEASED, RACE, NONE_REACHABLE,
  SEARCHING, NOT_THINKING, OTHER). Combat classes as 4.3 plus plain `OUT_OF_RANGE` (unleashed, simply out of range);
  `ELEVATION_BLOCKED` = horizontally in range but refused by ACE's elevation cut (the spec's "3D distance <= R" misses
  targets straight above / below); R4 also counts `no_weapon`; R6 is a permanent pass-through shim on
  `stonehearth.combat.set_timer` that only wraps the next cooldown callback of an archer whose wait just started.
- Code facts found while building it (corrected 2026-11-19 06:45): `StarvationComponent._is_malnourished` is not saved and
  starts false at every load ON PURPOSE: the starving buff is `"persistent": false` (stock + ACE mixin), so it is dropped at
  load and the load-time `_adjust_status` (game_loaded) re-applies it; that is the `starve_on_during_load` count. The ALERT
  is asked for again too, but `show_notification_for_citizen` (stock and ACE) keeps the bulletin in the population's
  saved `_sv.bulletins[citizen][title]` and returns on `ignore_on_repeat_add`: an alert still showing at save is NOT
  re-posted. It IS re-posted when that entry did not survive the save - a dismissed bulletin is destroyed by the bulletin
  board while the population keeps pointing at it (in-session the stale pointer keeps it quiet; after a load it is most likely gone - not verified, the count will show).
  So A4 = alerts the player dismissed come back after every load while the hearthling still starves. The probe counts
  it: load line `alerts_posted_during_load` / `alerts_suppressed_during_load` (H1b wraps the population's
  show_notification_for_citizen after ACE's mixin, synchronously at stonehearth_ace:server:required_loaded). The "where is
  food" observer's failure kinds are 1 = ground, 2 = storage.
- Offline: `tools\luarun\tests\hcprobe_test.lua` (fake game classes, every hunger hook, all return values passed through,
  classes / counters / census / load / hist lines; with the combat file loaded too) and `hcprobe_combat_test.lua` (fake
  archers: R1 abort prediction + shot, R6 stall, SHOOTING / ELEVATION_BLOCKED / SENSOR_MISS), both Lua DLLs.

## 7. hcprobe2 pair (2026-11-19, 200 save, 15 min hands-off each)
ours = `runs\20261119_111822` (window 11:19:53-11:34:53, 19.09 t/s, 17,175 ticks), vanilla = `runs\20261119_113503`
(11:38:18-11:53:18, 12.94 t/s, 11,640 ticks; 2 script errors + 3 AI CHECKs of the base game). Hunger half installed with all
hooks in both; the combat half did not load (7.3). Nobody starved: everyone starts neutral (ours at load 0/248/4/0/0) and
15 min is too short to get from there to famished, so this pair shows the eating mechanism, not starvation.

### 7.1 Eating per real time and per game time
Per 1,000 ticks = per the same game time (1x: one tick is the same game time in both).
| | ours: 15 min (per 1,000 ticks) | vanilla: 15 min (per 1,000 ticks) |
|---|---|---|
| eat runs started (`stonehearth:eat` start) | 1,386 (80.7) | 663 (57.0) |
| ... ended without a meal | 1,205 = **87 %** (70.2) | 523 = **79 %** (44.9) |
| meals (consume_calories) / calories gained | 184 / 7,861 (**10.7 / 458**) | 133 / 5,194 (**11.4 / 446**) |
| runs that reached the serve (take a serving at the container) / serves completed | 639 / 191 (37.2 / 11.1) | 285 / 134 (24.5 / 11.5) |
| eat ready -> meal, real s (same in game s) | 32.8 (31.3) | 48.0 (31.1) |
| eat ready -> run start, real s | 1.56 | 3.44 |
| storage path searches started / restarted (eater moved > 2 cells while it worked) / solved / exhausted | 11,864 / 7,472 / 3,499 / 100 | 7,746 / 6,280 / 666 / 102 |
| food searches that found an item / of these the same item again within 10 min | 5,377 / 3,497 (65 %) | 2,391 / 1,202 (50 %) |
| eat thinking restarts (stop_thinking) | 11,206 (652) | 8,268 (710) |
| storage with food but all of it leased / serve found the container empty | 1 / 0 | 0 / 9 |
| hungry hearthling-minutes by class | PATH_LOOP 123, EATING 95, STORAGE_PATH_CHURN 12, OTHER 11, OUTRANKED 9 | EATING 52, PATH_LOOP 32, STORAGE_PATH_CHURN 18, OTHER 16, OUTRANKED 7 |

Where the failed runs end, from the counts: before reaching the serve ours 747 of 1,386 (54 %) vs vanilla 378 of 663 (57 %);
during the serve (its run_effect animation, then the stack) ours 448 of 639 serves (70 %) vs 151 of 285 (53 %); after the
serve 7 vs 1.

### 7.2 Reading
1. Per game time both eat the same: 10.7 vs 11.4 meals and 458 vs 446 calories per 1,000 ticks; ready -> meal takes 31 game
   seconds in both. Ours covers 1.48x the game time per real minute, so per real minute it eats 1.4x as much. The failed
   runs are base game + ACE behaviour, present in vanilla at 79 %; nothing here points at our changes making eating worse.
2. Ours starts 41 % more eat runs per game time because its food paths come back faster (storage paths solved 204 vs 57
   per 1,000 ticks, run start 1.6 vs 3.4 s after ready). The extra runs do not turn into meals: they end, mostly before
   the serve as in vanilla, and more often during the serve (70 % vs 53 %).
3. Leases are not the cause (1 all-leased storage check in 15 min). Paths are not either, as such: 313 exhausted food
   paths (ours) against 1,205 failed runs, and the exhaustions happen while thinking, before a run starts.
4. "PATH_LOOP", the largest hungry class, was mostly re-picking: 3,497 re-picks of the same food against 159 repeated
   path failures. A re-pick happens every time the eat chain's thinking restarts (11,206 restarts in 15 min, about one per
   citizen every 20 s), so the class meant "eat thinking keeps restarting", not "the path fails". Split since: `PATH_LOOP`
   = repeated path failure on the same food only; `RECHOOSE` = the same food found again (next in precedence, so
   PATH_LOOP + RECHOOSE = the old PATH_LOOP).
5. Not answerable from this pair: what ends a started run (the probe counted starts and stops, not the reason). Candidates
   from the code: basic-needs siblings preempting it (goto_sleep {0.6, 1.0} against eat {0.4, 1.0} by utility, 1.2), combat
   (0.5 > basic needs), a running step aborting (path blocked, serving gone: ACE get_food_from_container_adjacent aborts
   when the stack is gone after the animation), or the run restarting.

### 7.3 Probe changes after the pair (logging only)
- Combat half: `pcall(require, 'hcprobe_combat')` returned nil. The game's global require (radiant/lib/env.lua) takes the
  calling mod from its caller's source file (`debug.getinfo(3)` from inside); through pcall that caller is C, so it only
  tried the bare name and `radiant.lib.hcprobe_combat`. Now `pcall(radiant.mods.require, 'stonehearth_expanded_hcprobe.hcprobe_combat')`
  (the engine loader with the full path), and hcprobe_combat.lua returns `{ make = fn(HC) }`. hcprobe_test.lua now loads
  modules the way env.lua does, so a `pcall(require, ...)` fails the test (checked against the old file).
- H12 eat-run ends: each run records the furthest step reached (`start`, `walk_food`, `serve`, `served`, `walk_seat`,
  `eat_item`; follow_path / serve / eat_item run hooks), the food the chosen branch went for, and when it ends without a
  meal: the food's state at the stop (`gone`, `leased_other`, `empty`, `ok`, `none`) and what the hearthling does one
  game loop later (`outranked` + which, `eat_again`, `need` + which: sleep / drink / rest, `other` + its status). Counters
  in the hmin line: `er_ate`, `er_failed`, `er_stage_*`, `er_food_*`, `er_next_*`, the cross count
  `er_x_<stage>_<food>_<next>`, and `er_then_same_food` / `er_then_other_food` (the next run within 2 min goes for the same
  food or another). Histograms `h_er_ate` / `h_er_failed` (real s from the start). hcprobe_sum.ps1 sums them as any other
  counter.
- For the next pair: 40 min each (ours and vanilla) so hunger gets past hungry into famished / starving; the 7.1 numbers
  per game time plus the H12 cross counts answer what ends the runs (preempted / aborted at which step / restarted).

## 8. hclong_200 (2026-11-19, 200 save, ours, 1x, 40 min hands-off; run `20261119_131954`)
19.21 t/s, 46,101 ticks, 0 asserts. Probe with H12 and the combat half (installed: hunger all hooks; combat R1-R8).
Summary file: `<run>\hcprobe_sum.txt`. The 40-min base-game twin is not run yet.

### 8.1 Hunger
- States at load 0/248/4/0/0, after 40 min 0/239/10/0/0 (sated/neutral/hungry/famished/starving); 0 starve_on events.
  Nobody got past hungry. Food: player_1 920 -> 600 servings (4.5 -> 3.0 per citizen) over the 40 min, all reachable.
- Meals 574 (12.5 per 1,000 ticks; 15-min run 10.7), calories 21,635 (469 per 1,000 ticks; 15-min run 458). Ready -> meal
  31 s on average.
- Eat runs: 2,900 started, 537 ate, **2,346 ended without a meal (81 %)**. A run that eats takes 30 s on average; a failed
  one ends after 6.1 s on average (2-5 s: 54 %; under 2 s: 16 %; 5-30 s: 28 %; 30 s or more: 3 %).

| where a failed run ended (H12) | n | food at the stop | n | one game loop later | n |
|---|---|---|---|---|---|
| walking to the food | 1,827 (78 %) | still there, not leased by anyone else | 1,860 (79 %) | idle (status) | 2,061 (88 %) |
| taking the serving (animation) | 498 (21 %) | gone (eaten / used up by someone else) | 365 (16 %) | eating again | 228 (10 %) |
| eating / at start / walking to a seat | 21 | leased by another hearthling | 119 (5 %) | sleep 43, combat 9, talk 4, rest 1 | 57 (2.4 %) |

Cross counts: walking + food still there + not taken over 1,415 (60 % of failures); serving + food still there + not
taken over 393
(17 %); walking + food gone 292 (12 %); food leased by another 119 (5 %). The next run goes for other food 1,172 times and
for the same food 870 times.

Reading: the failed runs are **not** taken over by another activity (only 2.4 % show sleep or combat next; a takeover
starts the new activity at once, so it would show). The eat chain stops by itself, mostly a few seconds into the walk with
the food still free, and the hearthling goes back to choosing (status idle) and usually tries again within the minute.
That fits an abort inside the chain's own steps: the walk's mover reporting the path no longer traversable (paths on this
save change all the time as builders work), or the food being moved by a hauler (still valid and free at the stop, so
H12 reports it as ok). The engine keeps abort reasons only in its debug build ("Define INCLUDE_AI_DEBUG_INFO"), so the probe
cannot tell these apart. Cost: 2,346 failures x 6.1 s = ~14,300 hearthling-seconds, about 2.4 % of all hearthling time in
the run. Same pattern in the base game (79 % failed runs in the 15-min vanilla run).

### 8.2 Ranged combat
Fights in 7 of the 40 minutes; 18 archers, 280 shots in 300 attack runs. Archer samples while a fight was on (168 of
1,673): shooting 93 (55 %), out of range 22, hostile in sight but no target 19, chasing 12, ready but in another
activity / cooldown 16, kiting 4, no line of sight 2. Not seen: elevation-blocked, spin (repeated run aborts), leash-bound
out of range, sight-sensor misses (B6, our engine features: 0). Run aborts 8 of 300 (out of range 5, ladder 2, no LOS 1).
Chase A*: 1,069 started, 573 solved, 496 cancelled (moving targets). Firing-spot searches 1,379, 1,258 found no spot (the
archer was mostly already able to shoot: 446 "already targetable"). Global attack-recovery stalls (B4, vanilla): 4, three
under 1 s, **one of 78.6 s** - the cooldown timer fired 0.05 game s before the cooldown ended
(`wait_for_global_attack_cooldown_action.lua:26-33` then only logs "still not expired" and sets no think output, so the
archer waits until something else makes it re-think).

### 8.3 Verdict
(a) No eating bug that starves hearthlings on this save: 40 min hands-off at 1x, nobody got past hungry, meals per game
time equal to the base game. The wasted eat runs are base-game behaviour (81 % here, 79 % in vanilla) and cost about
2.4 % of hearthling time, not meals.
(b) Fixable:
- B4 cooldown stall (vanilla bug, all combat units): when the timer fires a hair early, wait the rest instead of giving up.
  BUILT 2026-11-19 as on by default `stonehearth_expanded_bugfix` guard `cooldown_stall` (`mods.stonehearth_expanded_bugfix.cooldown_stall = true`;
  docsstock_bug_guards.md) for the play-test list.
  A small change in one stock file. It changes behaviour (units attack again instead of standing), so play test first.
  Rare here: 1 long stall in 40 min.
- Eating: nothing worth changing on this evidence. To find what aborts the walks, the next step would be an engine-side
  log of the AI abort reason for eat runs (native hook) or a probe check whether the food moved between start and stop
  (cheap; logging only). Worth it only if a save with starving shows the same pattern.
- The load-time starving alert re-post (A4) could not be checked: no one was starving at load (0 alerts).
(c) From the user: a save where the starving alerts happen (ideally saved shortly before they start), the game speed
they play at, and whether the alerts come during play or right after loading. Without the user: the same 40-min run at
4x (the user's usual speed per the builder work) - at 4x the eat chain's food and path searches run on real-time job
budget while hunger grows 4x faster per real second, the same squeeze that cut builder throughput at 4x.

## 9. hclong4x_200 (2026-11-19, 200 save, ours = main defaults incl. job trim 8, 4x, 40 min hands-off; run `20261119_141348`)
17.53 t/s, 42,077 ticks (x4 game time = 3.65x the game time of the 1x run in section 8). 205 starve_on events, the
first 5.5 min in; states after 40 min 0/55/13/25/15. This reproduces the user's starving at 4x. 1 script error: ACE
`consumer_component.lua:157` `reserve_fuel` get_id on a destroyed fuel item (from ACE `available_for_work`), not hunger.

### 9.1 Two phases
- **Food runs out.** player_1 servings 920 -> 804 -> 565 -> 382 -> 197 -> 75 -> 17 -> 11 -> 2 (every 5 min). After ~30 min
  there is nothing left to eat, and the player_1 population count falls from 205 to 61 in the last 15 min (no death
  lines in the log; how the hearthlings leave was not checked).
- **Before that, with plenty of food, eating already falls behind.** At 14:27 (380 servings left): 15 famished, 8 starving.

### 9.2 First 15 minutes, food plentiful: 4x vs 1x per game time (1x run 131954; 1,000 game ticks = the same game time)
| | 1x (16,941 ticks) | 4x (15,882 ticks x 4 = 63,528) |
|---|---|---|
| calories eaten per 1,000 game ticks | 496 (colony in balance) | **385 (-22 %)** |
| meals per 1,000 game ticks | 12.4 | 10.8 |
| eat runs started per 1,000 game ticks | 63.9 | **23.5 (-63 %)** |
| eat runs that reach a meal | 19 % | 43 % |
| eat ready -> run start, real s (game s) | 1.1 (1.1) | **6.4 (25)** |
| food searches: found / stopped before finding anything (storage branch) | 86 % / 13 % | **43 % / 54 %** |
| same, ground branch | 86 % / 13 % | 32 % / 56 % |
| food search time, real s (storage / ground) | 0.5 / 0.8 | 1.8 / 5.5 |
| path to the storage: solved per start; restarted because the eater moved > 2 cells | 27 %; 63 % | **14 %**; 70 % |
| storage with food but all of it leased | 23 | 208 |
| food production per 1,000 game ticks (estimate: stock change + meals) | ~6.1 | **~2.3** |

### 9.3 Why hunger outruns eating at 4x
Eating needs a finished plan before it can take over from work. While the hearthling keeps working, the eat chain
searches for food (item finder) and then for a path to it (A*). Both run on the engine's job budget per tick, which is
the same in real time at every speed. At 4x each tick carries 4x the game time:
1. Searches take longer in real time (more of them share the same finder time), and the eat thinking restarts on game
   events (tasks finishing) that come 4x as often per real second. So more than half the food searches are thrown
   away before they find anything (13 % at 1x).
2. A path search restarts whenever the eater has moved more than 2 cells since it began (stock
   `find_path_to_entity.lua:144-168`). At 4x the eater walks 4x as far per real second while A* gets the same real
   time, so only 14 % of path searches solve (27 % at 1x).
3. Result: an eat run starts 25 game seconds after the hearthling becomes ready (1 at 1x), and 63 % fewer runs start per
   game hour. More of them succeed (43 % vs 19 %: less churn per run), but calorie intake falls 22 % below need.
4. The same squeeze hits the workers who make food: food production per game time is roughly 60 % lower (estimate), as
   builder throughput was at 4x. Hands-off, the colony eats down its stock and starves.
RECHOOSE (the largest hungry class) is the visible symptom: the same food found again after each restart.

### 9.4 Fixes, ranked
- **F1 engine, exact decisions, helps every AI user: more AI time per tick at speed > 1.** The job budget per tick stays
  the same at 4x, so AI work per game second is a quarter of 1x. Being measured now: hcfloor4x_200 (job_trim_speed_max=2 +
  gc_floor_ms=2; on the builders it raised builds 50 % at 4x). If it cuts starving, extend it toward "budget x game speed,
  up to a frame cap". The cost is a lower real speed on CPU-bound saves (4x runs below 4x), while the colony behaves as
  at 1x. Owner: engine / memory chat.
- **F2 Lua, on by default since 2026-11-22 (was opt-in), gameplay above 1x: path-restart distance scaled with game speed** (BUILT 2026-11-19: stonehearth_expanded_buildfix
  `path_restart_scaled`, `mods.stonehearth_expanded_buildfix.path_restart_scaled = true`; offline `path_restart_scaled_test.lua`: 1x and
  paused identical to stock on 600 random walks; 2x / 4x restart only past 4 / 8 cells). Restart a running path search
  only when the mover has gone more than 2 x speed cells (8 at 4x) from its start, so restarts per unit of A* time stay as
  at 1x. Stock already uses paths whose start the hearthling has walked away from: the position trace is dropped as soon
  as a path is found, and the hearthling keeps working until the run starts. Covers every find_path_to_entity user
  (eaters and haulers alike, so it also helps the food workers). 1x unchanged.
- **F3 Lua, opt-in: keep the chosen food across eat-thinking restarts.** When the eat chain restarts and the food it
  last found is still valid, still passes the filter and is not leased by someone else, offer it at once instead of a new
  search (73 % of storage finds at 4x were the same food again). Might keep a slightly worse food than a fresh search
  would pick.
- Not worth it: remembering food that is gone (gone food is invalid and no search finds it again); FindPathToEntity's
  real-time backoff after exhausted searches (50 ms x count; small).
Measure each with a 4x 40-min run and these numbers (calories per game time, runs started, searches stopped, path
solved per start, starving count, food stock curve).

## 10. hcfloor4x_200 = F1 at 4x (run `20261119_145635`, 25 min; main defaults + job_trim_speed_max=2 + gc_floor_ms=2)
15.69 t/s (hclong4x 17.53), A* 10.6 ms/tick (6.6), item finder 3.2 ms/tick (2.5), 0 asserts.

| first 15 min, per 1,000 game ticks | 1x (131954) | 4x baseline (141348) | 4x + F1 (145635) |
|---|---|---|---|
| game ticks in the window | 16,941 | 63,528 | 56,204 |
| calories eaten | 496 | 385 | **419 (+9 %)** |
| meals | 12.4 | 10.8 | 11.9 |
| eat runs started | 63.9 | 23.5 | **30.0 (+28 %)** |
| runs that reach a meal | 19 % | 43 % | 38 % |
| eat ready -> run start, real s (game s) | 1.1 (1.1) | 6.4 (25) | **3.5 (14)** (whole run) |
| food searches stopped before finding (storage / ground) | 13 % / 13 % | 54 % / 56 % | 48 % / 50 % |
| path to storage solved per start | 27 % | 14 % | **12.5 % (no better)** |
| storage with food but all leased | 23 | 208 | 397 |
| food production (stock change + meals) | ~6.1 | ~2.3 | **~2.5 (no better)** |
| starve_on events | 0 (40 min) | 17 (15 min), 78 (25 min) | 6 (15 min), 19 (25 min) |

Starving per game time over 25 min: 0.74 -> 0.20 per 1,000 game ticks (**-73 %**). The food stock still runs out at the
same point (920 -> 392 servings at 15 min, 59 at 25 min; baseline 382 / 75).

Reading:
- F1 works on eating as it did on builders. More A* and finder time per tick halves the planning delay (25 -> 14 game s)
  and starts 28 % more eat runs. Calorie intake rises 9 %, and near the balance point that is enough to cut starving by
  three quarters. Intake is still 16 % below 1x.
- It does not fix the path churn: paths to storage solve no more often per start (12.5 %), because the searches still
  restart whenever the eater moves past 2 cells. More A* time per tick only finishes some searches sooner. That is F2's
  target, so F1 and F2 should add up (the F1 + F2 run).
- Food production per game time is unchanged (~2.5 vs 1x ~6.1, estimate): the workers who make and haul food are
  limited by something F1 at its 2x cap does not reach. On a hands-off colony the stock runs out either way; with an
  active player it shows as less food per game day at 4x. Not measured directly. A production probe (harvest, cook,
  haul-to-storage counts per game time) would say which step it is, if F1 + F2 leave it.

## 11. hcpath4x_200 = F2 alone at 4x (run `20261119_152340`, 25 min; main defaults + path_restart_scaled)
18.02 t/s, A* 7.0 ms/tick, item finder 2.6 ms/tick. F2 was active ("patched code is running (speed 4: restart past 8
cells)" at 15:24:45). Its counter reached 240,000 by 15:49; it counts position updates that did not restart a search,
and the log text now says so.

| first 15 min | 1x | 4x base | 4x + F1 | 4x + F2 |
|---|---|---|---|---|
| calories per 1,000 game ticks | 496 | 385 | 419 | **387** |
| eat runs started per 1,000 game ticks | 63.9 | 23.5 | 30.0 | 22.8 |
| storage path searches started / restarted / solved (absolute) | 8,773 / 5,558 / 2,368 | 29,123 / 20,394 / 4,009 | 27,715 / 20,679 / 3,475 | **13,733 / 6,238 / 3,528** |
| solved per start | 27 % | 14 % | 12.5 % | **26 %** |
| food found (storage / ground, absolute) | 1,928 / 2,427 | 4,613 / 3,749 | 4,433 / 4,197 | 4,350 / 4,113 |
| food searches stopped before finding (storage) | 13 % | 54 % | 48 % | 54 % |
| eat thinking restarts (absolute) | 10,824 | 20,380 | 21,872 | 20,294 |
| starve_on, 25 min | 0 (40 min) | 78 | 19 | **75** |

Reading: F2 removed 69 % of the path restarts and brought solved-per-start back to the 1x level, but the number of solved
paths, eat runs and calories did not change. Path restarts are not what limits eating at 4x. The limit is upstream:
- in every 4x run the eat chain is restarted ~20,000 times per 15 min (about once per hearthling every 11 real s; every
  21 s at 1x);
- the food search (item finder) needs 1.8 s (storage) to 5.5 s (ground) of real time at 4x, vs 0.5-0.8 s at 1x. Half of
  the searches die unfinished, and only finished ones lead to a path; about 4,500 storage foods are found per 15 min in
  every 4x variant;
- the finder is also loaded by ground searches that scan everything and find nothing (40 min at 4x: 7,825 such vs
  10,796 ground searches that found food).
F1 helped because it added finder time (+30 %) as well as A* time (ground paths solved +88 %).
Next lever: **F3, keep the chosen food across eat-thinking restarts** (still valid, passes the filter, not leased by
another; 73 % of storage finds at 4x were the same food again). It skips the slow step for most restarts and lowers
finder load for everyone. F2 stays opt-in; it may matter once the find step is fast. Suggested runs, after the user's
play tests: F1 + F3, then F1 + F2 + F3.

### 11.1 F3 built (2026-11-19): `stonehearth_expanded_acefix` PATCH 10 `food_choice_memory` (on by default, gameplay above 1x)
Switch `mods.stonehearth.stonehearth_expanded_food_choice_memory = 1`. ACE overrides the food search action
(`ace_find_best_reachable_entity_by_type.lua`), so the patch lives in stonehearth_expanded_acefix (spans 14-102, 104-142, 144-167
checked). Above 1x, a restarted eat search (`food container filter` / `find path to food container`) first offers the
food or food storage this hearthling chose last time, if it is at most 60 real s old, still in the world, passes the same
filter, is not reserved by this plan and can be leased. The search runs as before and has the last word if it finishes
before the meal starts: the same best changes nothing; a different best switches to it; nothing found withdraws the offer.
At 1x, paused or switched off: ACE's code path.
Log: `food_choice_memory: patched code is running`, then `N offers (meal started with it N; search confirmed N, switched
N, withdrawn N)` at the first offer and every 1,000th. Probe: offers count as `memo_offer_<branch>` and searches that found
the offered food again as `memo_confirmed_<branch>`, so `found_*` / `exhausted_none_*` keep their meaning.
Offline `tools\luarun\tests\food_choice_memory_test.lua` (real stock file + real ACE override, both Lua DLLs): 1,200 thinks
at 1x / paused identical to ACE (every AI call in order); at 4x the offer comes at once, then same best / better / nothing /
1.0 hit / storage branch behave as above; no offer when too old, gone, out of the world, filtered out, leased, another
filter, a non-eat search or self-reserved; a moved ACE function is not applied.
Suggested 4x runs (after the user's play tests): F1 + F3 (`job_trim_speed_max=2`, `gc_floor_ms=2`,
`stonehearth_expanded_food_choice_memory=1`), then F1 + F2 + F3. Rows to compare: section 11's table, plus the offer counters.

## 12. Ranged combat at 1x and 4x (combat half of the same probe runs; 2026-11-19)
The probe's "archers" are every player citizen whose main weapon has a range (`weapon_data.range`), whatever the job:
archers, crossbow users, ranged mages, ACE's ranged classes. Not covered: NPC / enemy ranged units, turrets. The B4
cooldown stall below hits every combat unit, melee and enemies included.

| fight samples (ranged unit has a target or a hostile near) | 1x 40 min (131954) | 4x 40 min (141348) | 4x + F1 25 min (145635) | 4x + F2 25 min (152340) |
|---|---|---|---|---|
| samples in fights | 168 | 588 | 197 | 378 |
| shooting | **55 %** | **5 %** | **61 %** | 16 % |
| chasing (chase path search pending) | 7 % | 51 % | 10 % | 67 % |
| out of range | 13 % | 27 % | 8 % | 11 % |
| chase path searches solved / cancelled | 54 % / 46 % | **24 % / 76 %** | 35 % / 65 % | 22 % / 78 % |
| firing-spot searches with no spot | 91 % | 97 % | 83 % | 92 % |
| global-cooldown stalls (B4): n, max | 4, 78.6 s | 10, **1,286 s** | 26, 1.5 s | 17, 0.7 s |

Reading:
- At 1x ranged units shoot most of the time they fight. The only real defect is B4: the attack-recovery timer fires a
  hair early and the unit stands until something re-thinks it. Fix built: on by default `stonehearth_expanded_bugfix` `cooldown_stall`.
- **At 4x ranged combat collapses: 5 % shooting, half the fight samples "chasing".** Example: an archer whose target is
  36 -> 300 cells away and 9-10 blocks below, with a chase path search that never solves, while its status says patrol /
  idle. Same root as eating and building: the chase A* gets the same real time per tick at every speed, while the
  target moves 4x as far per real second, so 76 % of chase searches are cancelled before they solve (46 % at 1x).
- F1 (more AI time per tick) brings shooting back to the 1x level (61 %), and the stalls stay short. F2 does not help
  combat: chasing uses its own path search (`chase_entity_action.lua`), not find_path_to_entity.
- Caveat: one run per setup, and the fights differ between runs (raids are random), so compare shares, not counts.
- Next if F1 is not enough at 4x: the chase search restart on target movement (`chase_entity_action.lua`
  `_try_recalculate_path`, 9,484 recalculations in the 1x run alone) is the combat counterpart of F2.

## 13. Is hunger calculated wrongly at higher game speed? (user's question, 2026-11-20; research workflow, read-only)

Method:
- three readers: the stock / ACE / our-mod hunger code, the engine clock and timers from the decompile, and the existing
  1x / 4x runs;
- adversarial checks of every speed-related claim (51 agents; 4 claims corrected).

Script copies: scratchpad `hunger_speed.ps1`, `readysum.ps1`, `permin.ps1`, `hs\*.csv`.

**Verdict: no.** Calorie loss per game hour is the same at 1x, 2x and 4x, in the code and in the data.

The clock:
- Game speed enters game time once: GameTick adds `(int)(50 ms x speed)` per tick (Simulation.c:429).
- The tick rate is paced in real time, with no catch-up ticks.
- One `radiant:gameloop` per tick. The calendar uses game s = gamestate ms / 9.

The burn:
- One calendar interval per hearthling (SH `consumption_component.lua:19` -> `_on_hourly` -> `_burn_calories`,
  :271-298) subtracts a fixed amount per firing, without reading elapsed time or speed.
- Timers fire at most once per tick and re-arm at now + duration (no double count, no catch-up). Lateness is lost, so 4x
  burns about 0.3 % LESS per game hour.
- Ruled out: real-time hunger timers, per-tick decrements, ms/s mix-ups, our mods (clock_repair touches only the
  real-time tracker), other Workshop mods.

Data (citizens above 0 calories, from hmin samples):
- burn 1.31 per citizen per game hour at 1x vs 1.27 at 4x (ratio 0.97);
- double scaling would give ~5.2, and a real-time-tied burn ~0.33;
- the first starve_on comes 36.9-42.2 game hours after load in all six 4x runs (ours and base), so it follows game time.

**A real hunger bug, not speed-related (stock, VERIFIED):**
- `set_interval(reason, duration, fn)` takes 3 parameters, so the calorie timer's `'1h'` repeat is dropped (the stock
  comment at `calendar_service.lua:390-397` calls it "busted").
- `'30m+30m'` is rolled once (1801-3600 game s) and reused for every repeat, and re-rolled at each load.
- So each hearthling burns 1-2 calories per game hour, about 1.386 on average. Starvation damage (5 HP per firing) and
  ACE drink loss ride the same timer.
- Food balance has always shipped this way. A fix (first burn after 30-60 min, then hourly) is about 28 % less hunger at
  every speed: a gameplay change, so the user decides.
- **Built 2026-11-20 (user: "include whatever is waiting" in the play test): `stonehearth_expanded_acefix` PATCH 24
  `calorie_hourly_ace`, on by default (`mods.stonehearth.stonehearth_expanded_calorie_hourly_ace = 1`), play-test row 15.** ACE games only,
  since ACE's activate wraps the stock one and adds a camp-placed path that sets the same timer without the `'1h'`; it
  wraps ACE's activate and replaces both timers. Only this timer: the other stock 4-argument calls (eat_action
  `'10m+5m'` / `'20m'`, ACE's pasture eat actions, radiant listener) keep their stock timing, so no generic
  set_interval change. A stock-game version would go into `stonehearth_expanded_bugfix` (baked; not built).
  - Offline (`tools\luarun\tests\calorie_hourly_ace_test.lua`, real stock + ACE files): off 1.387 burns per hearthling
    per game hour; on 0.996, first burn 1801-3600 s after activate, then every 3600 s (+ at most one tick); the camp path
    waits for this player's camp; destroy before the first burn or inside a burn (a death) stops it.
  - In game (cal4x_200, 20261120_154026, 4x, 10 min, every play-test row): applied, patched code running, 0.996 / 0.999
    burns per timer per game hour (two game days), 0 script errors / VIOLATION / AI CHECK; servings eaten in minutes
    5-10: 140 vs 193 in pt4x_200 (same colony, -27 %).
  - Review (workflow, 2 lenses + a verifier per finding): no runtime defect; 3 test gaps and a skewed diagnostic fixed.
    The test now checks that the first delay is rolled per hearthling (spread 1804-3586 s; a fixed first hour fails),
    a death inside the first burn, and the live-timer count. The once-per-game-day log line now divides by the
    timer-hours lived in the window (it read 0.75 / 1.12 for a correct patch with births or deaths in the window; now
    0.996-0.998 with 50 deaths and 50 births). All of its counting runs in pcall, so it cannot block a burn or a destroy.
    The death-in-the-first-burn order cannot happen in game anyway: _on_hourly's health / calorie changes raise their
    events async, so a death destroys the component only after the timer callback returned.
  - Rerun after the review fixes (cal4x2_200, 20261120_155557, same setup): 1.000 / 1.000 per timer per game hour
    (7,017 firings in 7,017 timer-hours; 7,020 in 7,019), servings eaten in minutes 5-10: 127, 0 script errors /
    VIOLATION / AI CHECK, 16.29 t/s.

**What does differ at 4x is eating** (intake per game time ~17 % lower, 17-20 % fewer meals at matched game time).
Known: the AI gets the same real-time budget per tick (section 9.3). New speed-dependent pieces in the eating chain:
1. Real-time waits stretch 4x in game time:
   - the 1,000 ms temp leases of reserve_entity (`reserve_entity.lua:33`) and reserve_storage_space
     (`reserve_storage_space_action.lua:29`), which fit "storage with food but all leased" 208 vs 23;
   - FindPathToEntity's backoff.

   Not measured yet: count lease age and holder for food first. A game-time version (real ms x speed) would be
   identical at 1x.
2. Mealtime windows (thresholds dip around 07:00 and 20:00) last ~69 real s at 1x and ~18 at 4x, while ready -> start
   takes 1.5 -> 4.3 real s.
3. ACE `eat_action` reconsider (25m + rand) restarts ready-but-not-started eaters when the hour or weather type flips:
   2.3x more per game time at 4x (339 vs 2,983 in 40 min). Small (3.0 -> 4.5 % of searches). F3 food_choice_memory
   covers it.

Side findings:
- The NonPersistentTimer Lua constructor reads start / duration with `lua_tointeger` (truncation). Fractional durations
  fire early, and below 1 unit they fire every tick. This is the likely cause of B4 (the attack cooldown that fires a
  hair early).
- Entity 41602781 (a shepherd) sits at -18 calories, NOT_THINKING, in every 4x run, the base game too. Possibly dead but
  never removed (unverified).
- Open, unverified: an int32 game_time_ms wraps after ~149 h of 4x play (596 h at 1x); check whether game time is
  saved / carried across loads.
- Mean calorie_burn_multiplier on the 200 save is not measured, nor are drink calories.

Fix order unchanged (F1 + F3, then F1 + F2 + F3). New candidates: game-time temp leases (measure first) and the stock
'1h' repeat fix (user decision).
