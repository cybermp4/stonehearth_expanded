# Food choice: "hearthlings eat raw food when better, cooked meals are available" (2026-11-22)

User report (ACE game): "hearthlings eating raw food when better quality and cooked meals are available".

## 0. Result first

- **One of ours does it, above 1x only.** It is `food_choice_memory` (stonehearth_expanded_ace PATCH 10). It has been on by
  default since 2026-11-22 (commit 078a30e, "every play-test fix default ON").
  - What it does: a restarted eat search first offers the food it chose last time, with the rating that food had then.
  - ACE starts a new food rater, and restarts the eat plan, exactly when the meal time or the weather changes. So that
    stored rating is often the previous meal time's. Example: berries rate 0.83 at breakfast but 0 at lunch.
  - `best_item_consistent` (PATCH 44, also default on) then makes the offer's rating the bar the new search must beat. The
    old breakfast fruit beats almost every lunch meal and gets eaten.
  - To turn it off now: `mods.stonehearth.stonehearth_expanded_food_choice_memory = 0`.
  - Fix on branch `food-choice`: the offer gets today's rating (section 4). Exact at 1x, where PATCH 10 never runs anyway.
- **At 1x (and in the base game with ACE) most of what the user sees is ACE's design.** ACE rates food by quality *plus a
  meal-time bonus*. At breakfast (07:00-14:00) raw fruit tagged `breakfast_time` rates 3+3 = 6. That is more than any
  cooked meal not tagged for breakfast (quality 5-6, minus 1 or 2 = 3-5).
  - So in the morning, hearthlings eat raw berries, apples or cherries before stew or roasts, on purpose.
  - Other stock and ACE limits, also not bugs: no distance in the rating, only the first 200 items rated, the first
    finished search starts, reserved meals skipped. See section 3.
- No other fix of ours changes which food is picked (section 1).
- Item quality (normal / fine / excellent / masterwork servings) is **never** used to pick food, in stock or ACE
  (section 6). Which quality gets eaten is chance. Built after the user's OK: PATCH 75 `food_quality_first`, a
  tie-break by item quality, on by default with the usual switch (no in-game setting: the build ships it on; section 6).

## 1. Our code against the eat path

Eat path in an ACE game:
- `stonehearth:eat` (ACE eat_action.lua)
- -> `stonehearth:get_food`, which is one of:
  - get_food_from_container (food on the ground or on stockpiles)
  - get_food_container_from_storage (crates and other storages)
  - get_food_trivial (already carrying food)
- -> `find_best_reachable_entity_by_type` (ACE monkey patch) / `find_reachable_storage_containing_best_entity_type` (ACE)
- -> the item finder (stock item_finder.lua / item_search.lua) and the engine's item path finder
- -> `find_path_to_reachable_entity` / `goto_entity_in_storage`
- -> `find_seat_and_eat`

| Ours | Touches the eat path? | Changes which food is picked? |
|---|---|---|
| **EA PATCH 10 `food_choice_memory`** (default on since 11-22, only above 1x) | yes: wraps ACE's find_best start_thinking / start / _set_result | **yes: offers last time's pick with last time's rating (section 2). Regression.** |
| EA PATCH 44 `best_item_consistent` (default on) | yes: wraps find_best `_set_result` | No by itself: it fixes ACE re-publishing the older item with a newer item's rating (ACE 64-74 + 38-40), i.e. picks *better*. With PATCH 10 it makes the stale offer rating the bar (section 2). |
| EA PATCH 40 `storage_rating_free` (default on) | yes: the storage rating builder | Only for reserved food: a storage is rated by the best food *this hearthling could reserve*. ACE rates by the best food reserved or not. After ACE picks the storage, its next step can take only a free item anyway. No change when cooked meals are free. |
| EA PATCH 41 `storage_lease_wake` (default on) | find_entity_type_in_storage | Timing only: wakes a pick whose matches were all reserved when a reservation ends. |
| EA PATCH 24 `calorie_hourly_ace` | consumption | When hunger starts, not what is eaten. |
| stonehearth_expanded_bugfix `nearby_search_early_finish` (stock) / EA twin | NearbyItemSearch | No: used by the restock director only (stock + ACE restock_director.lua), not by eating. |
| stonehearth_expanded_bugfix `stale_target_drop` (+ EA twin) | combat find_target_observer | No. |
| stonehearth_expanded_aifix `ipf_lease_index` | IpfSearch (ipf_search.lua) | No: eating uses the item finder (item_search.lua) and A* (find_path_to_reachable_entity), not IpfSearch. |
| stonehearth_expanded_aifix `appeal_seen_items` | appeal component | No. |
| stonehearth_expanded_buildfix `path_restart_scaled` (default on) | stock find_path_to_entity (the path to the chosen food) | Timing above 1x: path searches finish more often. The food is chosen before the path search. |
| hook `ai_rp=1` | compound-action placeholders (ai.ARGS / ai.PREV / ai.BACK carry the filter and rating fns) | No: exact, verify run 0 mismatches (docs\ai_cost.md fix 2). |
| hook `lb_fin_skip`, `frc_prune`, `door_frc` | luabind finalizers; FRC entries of destroyed items; door filters only | No. |
| hook job pacing (`job_deadline_guard`, `job_trim_speed_max`) | how much job-phase time searches get per frame | Timing only (search speed), the same kind of change as a slower or faster PC. |
| hook `filter_probe`, `churn_probe` | observe only | Off by default. |

## 2. The regression (PATCH 10 + PATCH 44, above 1x)

- ACE eat_action.lua 38: `_reconsider_filter` runs every 25-30 game minutes. When the meal time
  (`get_current_hour_type`, eating_lib 6-20) or the weather type has changed, it makes a new rater (77-81). If the plan is
  ready but has not started, it marks it unready (83-87), so the whole get_food chain thinks again with the new rater,
  right at the change.
- Our PATCH 10 (`remembered`, EA 1245; offer EA ~1410-1427): above 1x, the restarted search first offers the item it
  chose last time, if that is at most 60 real seconds old. One game hour is about 32 real s at 1x, so about 8 real s at
  4x (docs\hunger_combat.md 82-83). 60 s is several game hours, and the offer is made exactly at the meal-time change.
  - Before this fix the offer used `e.rating`, the rating stored when the item was chosen: the previous meal time's.
  - The memo filter is the same function across meal times (`filter_from_key`), so nothing invalidated it.
- PATCH 44's `_set_result` (EA 4051-) sets `_best_item / _best_rating` from every published result, including the
  offer. The search (consider, "Record this item if it's better") then needs `rating > _best_rating`, i.e. it has to beat
  the old rating.
  - When the search runs out, the memo is still `_best_item`, so it counts as "confirmed" and nothing changes.
  - The search no longer has "the last word" that PATCH 10's own description promises.
- Without PATCH 44 the search does publish today's best, but only if it finishes before the meal starts. When it
  confirms the same item, the plan keeps the old rating as its priority (utility). So a better food storage
  (get_food_container_from_storage, today's rating) cannot replace it in the engine's frame (IsUnitBetter compares
  utilities, section 3).

Example with ACE's own numbers (section 3), at 14:00, breakfast -> lunch:

| | breakfast | lunch |
|---|---|---|
| berry basket (raw quality 3, `breakfast_time`) | 6 -> 0.83 | 1 -> 0.00 |
| meat stew (cooked 5, `dinner_time`) | 4 -> 0.50 | 4 -> 0.50 |
| roast poultry (cooked 6, `lunch_time`) | 4 -> 0.50 | 7 -> 1.00 |

- A hearthling who had picked berries before 14:00 and restarts at 14:00 is offered berries at 0.83.
- With PATCH 44 the stew (0.50) cannot beat that, so the berries are eaten. Today they rate 0.
- Only a lunch-tagged dish rating above 0.83 (e.g. quality 6 + lunch = 7 -> 1.0) wins.
- The same happens at weather changes: hot gives `refreshing` +4, cold gives `warming` +4.

## 3. How stock + ACE pick food (ACE 0.9.6.21b, stock 1.1.0.949)

**Whether to eat:**
- Stock consumption_component.lua 77-88: hunger score 0..1 from calories.
- 90-115: eat threshold 0.33, lower around mealtimes and after eating recently.
- ACE eat_action.lua 93-106: ready when hunger >= that threshold. The eat utility is the hunger score.
- Hunger does **not** change which food is picked. There is no "very hungry -> nearest food" rule in stock or ACE.

**Rating** (ACE eating_lib 42-108, rater 122-129: `(quality - 1) / (7 - 1)`, capped at 1 by the search):
- Base quality comes from the food (stock constants.json 417-427): raw 1-3, cooked 4-6. ACE adds LOVELY 7 and MAXIMUM 7.
  ACE catalog_lib 447-473 gives each food container its food's quality and meal-time / weather tags (material tags
  `breakfast_time`, `lunch_time`, `dinner_time`, `night_time`, `warming`, `refreshing`).
- Intolerance (52-56): -1. **Preference (60-64): quality x 1.1, returned before the meal-time and weather terms.**
- Weather (69-81): cold: warming +4, refreshing -1. Hot: refreshing +4, warming -1.
- Meal time (85-105; stock constants 334-336: breakfast 7:00, lunch 14:00, dinner/night 20:00):

  | Meal time | Tag | Change |
  |---|---|---|
  | Breakfast | `dinner_time` | -1 |
  | Breakfast | `breakfast_time` | +3 |
  | Breakfast | neither | -2 |
  | Lunch | `dinner_time` | -1 |
  | Lunch | `lunch_time` | +1 |
  | Lunch | neither | -2 |
  | Night | not `night_time` | -2 (no food in ACE 0.9.6.21b has `night_time`) |

- Result: at breakfast, raw fruit (berries, apples, cherries, pears, plums, dates, watermelon: raw 3 + `breakfast_time`)
  rates **6**. That beats every cooked meal not tagged for breakfast (quality 5-6 -> 3-5). It loses only to breakfast
  cooked food (flat bread 8, pies, cakes, bacon and eggs 9). At lunch and at night, cooked beats raw.
  - Selected rows computed from the data: see the appendix.
- Only when the hearthling's consumption data has `food_qualities` (stock 28, 345-347; ACE eat_action 77-81).
  Otherwise there is no rater, and every food rates 1 (the first one found is taken).

**Search:**
- ACE ace_find_best_reachable_entity_by_type.lua 14-102.
- The item finder runs unsorted (99, `should_sort = false`).
- The best rating wins. **Distance is not in the rating**, so it only matters through which items are found first.
- The search stops at a rating of 1.0, or when the finder has run out.
- Or after `max_items_to_examine` = 200 items (stock 17-20; ACE 56-60): then the best of the first 200 found wins.
  In a big town with more than 200 food containers on the ground or on stockpiles, the best meal may not be among them.
- Leased items are skipped and offered again when the lease ends (stock item_search.lua 130-141, 178-200).
- Storages (crates, not stockpiles) are searched separately:
  - ACE find_reachable_storage_containing_best_entity_type 33-59 (no stockpiles, public only).
  - Each storage is rated by its best food (61-87).
  - Then the best food in that storage is taken (find_entity_type_in_storage).

**Choice between ground and storage:**
- The `stonehearth:get_food` candidates (ACE eating_ai_pack.json) have priority {0, 1}, and their utility is the
  rating they found (get_food_from_container 36-38, get_food_container_from_storage 36-38).
- In the engine (execution_frame.cpp; docs\ai_churn.md 2):
  - The first candidate that is ready is taken.
  - A better ready candidate replaces it: before the start, and **while running** (UnitReadyFromRunning 0x1071cc0, log
    "replacing unit ... with better active unit ... while running!!").
  - It can do so until get_food has picked the food up.
- So if raw food lies on a stockpile right next to the hearthling and the crate search is still running, the hearthling
  can pick the raw food up before the better crate is known. Stock design, more visible at 4x (searches take longer in
  real time, hearthlings walk 4x faster).

**Reservations:** a meal another hearthling (or a hauler) has reserved is not offered. Containers that need a
reservation (ACE get_food_from_container_reserve) serve one hearthling at a time. At a dinner rush with few cooked
containers the rest eat what is free.

**Verdict:**
- Raw fruit at breakfast: ACE's intent, not a bug.
- 200-item cap, unsorted search, first-ready start, reserved meals: stock design (performance / fairness).
- The one real bug: our PATCH 10 offering a stale rating, made sticky by PATCH 44. It turns breakfast choices into
  lunch choices for up to about 60 real seconds per restart at the meal-time change, above 1x.
- A question for the user, not a bug fix: ACE's preferred food skips the meal-time / weather terms (60-64). A preferred
  raw tasty food (3.3) beats a cooked quality-5 meal at night (5-2 = 3). That looks deliberate (a liked food is always
  liked); changing it would be an ACE design change.

## 4. Fix (branch `food-choice`, stonehearth_expanded_ace, inside PATCH 10, no new number)

- `remembered()` now also returns the rating the search itself gives the remembered item **now**. That is the same
  expression as ACE's consider line 62: `args.rating_fn and math.min(1.0, args.rating_fn(item, entity)) or 1`.
- The offer publishes that rating instead of the stored one.
- The storage branch re-rates the storage, which also means its current contents and, with PATCH 40, current
  reservations.
- An error in the rater means no offer (pcall), i.e. ACE's code path.
- Counter: the log line gains "rated anew, rating changed N".
- Exact: at 1x, paused or with the switch off, nothing runs (as before).
- Above 1x, the offer now carries exactly the rating ACE's search would give the item. So the search (alone or with
  PATCH 44) ends at ACE's best. The one difference is ties, which stay with the offer; ACE's tie order is the unsorted
  finder's.
- Everything else in PATCH 10 is unchanged (60 s limit, lease / filter / reservation checks, withdrawal).

What the player sees:
- Above 1x, at the meal-time changes (07:00, 14:00, 20:00) and weather changes, hearthlings no longer carry the previous
  meal time's pick into the new one. At 14:00 they go for lunch dishes and stews instead of the breakfast fruit they
  had picked.
- Within one meal time, nothing changes (the stored and current ratings are equal).
- Raw fruit at breakfast stays: that is ACE.

## 5. Tests

- `tools\luarun\tests\food_choice_memory_test.lua` (real stock + real ACE find_best, both Lua DLLs), new case **F**.
- F: a breakfast pick (fruit 0.8 over stew 0.5) re-thought at lunch (fruit 0, stew 0.5):
  - the offer comes at 0.000 and the search switches to the stew, with PATCH 44 off and on;
  - an item still best at lunch but rated lower (0.8 -> 0.6) is confirmed at 0.600;
  - the storage branch is offered at today's rating.
- F fails on the code before this fix (offer at 0.800; with PATCH 44 the berries stay). Run it against main's
  stonehearth_expanded_ace_server.lua to see that.
- Cases A-E are unchanged. A: 1x / paused give the same AI calls as ACE; with a fixed rating the offer's rating equals
  the stored one.
- Also: the regression script (aoc_fixes_regress.sh) and `make_smod_diffs -Check` (no smod changes).
- In game (only through the coordinator, after merge):
  - Load a COPY of the 200 save at 4x across 13:30-14:30 game time.
  - `food_choice_memory: N offers (...; rated anew, rating changed M)` with M > 0 near 14:00.
  - Eating at 14:00-15:00 picks lunch dishes. Compare with the base game at the same hours, ACE's design included.

## 6. The user's three cases: raw over cooked, cooked over better cooked, lower serving quality (added 2026-11-22)

The user's clarification: "cooked/raw/serving quality". What the eat search looks at, and what it does not:

| Input | Used to pick? | Where |
|---|---|---|
| Food quality (raw 1-3, cooked 4-6; per food *type*, from the serving's `stonehearth:food.quality`) | **yes**, the base of the rating | ACE catalog_lib 459-460 -> eating_lib 58 |
| Meal-time / weather tags of the food type | **yes**, +3 .. -2 (meal time), +4 / -1 (weather) | eating_lib 66-105 |
| Food preference (material) | **yes**: quality x 1.1, and then the meal-time and weather terms are skipped | eating_lib 60-64 |
| Intolerance | yes: -1 | eating_lib 52-56 |
| **Item quality of the container / serving (normal / fine / excellent / masterwork)** | **no, never**, in stock or ACE | the rater reads only `stonehearth.catalog:get_catalog_data(uri)`, i.e. the food type |
| Satisfaction (calories the food gives) | no (only "is it food at all": `food_satisfaction` must exist) | eating_lib 22-31, 45-48 |
| Distance | no (only through which items the unsorted search finds first, and the 200-item cap) | section 3 |

**1. Raw over cooked.**
- At **breakfast** this is ACE's rating: a raw food tagged `breakfast_time` rates 3+3 = 6. That beats every cooked
  meal not tagged for breakfast, which rates quality 5-6 minus 1 or 2 = 3-5 (appendix).
- At **lunch and at night**, cooked usually beats raw: raw rates 0-2, cooked 2-7. A lunch-tagged raw food (ACE's
  peasant salad, 3+1 = 4) ties or beats an off-time cooked quality-5 dish (3-4) at lunch. Other exceptions:
  - **preference**: a preferred raw tasty food rates 3.3, a cooked quality-5 meal at night 5-2 = 3;
  - **weather**: cold gives a warming raw food +4 (e.g. ACE broth 3-1+4 = 6 at breakfast); hot gives a refreshing one +4;
  - **the search limits** in section 3 (first finished search, 200-item cap, reserved meals);
  - **above 1x until the fix**: our PATCH 10 carrying breakfast picks into lunch (section 2).

**2. Cooked over better cooked.** The meal-time tags (+3 / +1 / -1 / -2) outweigh the 1-point quality step between
cooked levels:
- At lunch, a quality-5 lunch dish (5+1 = 6) beats a quality-6 dinner dish (6-1 = 5) or an untagged one (6-2 = 4).
- At breakfast, a quality-5 breakfast bread (5+3 = 8) beats any quality-6 lunch roast (6-2 = 4).
- At night every food gets -2 (no food has `night_time`), so the pure quality order holds then.
- A preferred quality-5 dish (5.5, no meal-time term) beats an unpreferred quality-6 dish that is off its meal time (4 or 5).
- Equal ratings: the first one found wins (`rating > best`, strictly), in the unsorted finder's order.

**3. Lower serving quality eaten over higher.** The search does not see item quality at all.
- Two crates of meat stew, one normal and one masterwork, rate exactly the same. The one found first is eaten.
- Item quality matters only after the choice:
  - the serving inherits its container's quality (ACE get_food_from_container_adjacent.lua 33-48);
  - a fine / excellent / masterwork serving gives a happiness thought (stock consumption_component.lua 251-260,
    constants.lua 96-99: `ate_item_quality_fine` / `_excellent` / `_masterwork`).
- So the quality of what is eaten is chance, in stock and in ACE. This is a missing feature, not broken code: neither
  game ever used it to pick.

(Side note, the other direction: with a preference *effect*, ACE eats a preferred food as LOVELY, quality 7, for its
thoughts (ace_consumption_component.lua 144-149). The rater gives it only x 1.1, e.g. 3 -> 3.3. So the search
**under**-rates the foods a hearthling loves. Not part of the report.)

### Case 3 built: PATCH 75 `food_quality_first` (user OK 2026-11-22)

**Option T, tie-break** (built; Option Q below was not):
- Food rating plus `0.0001 x (item quality - 1)`, capped at 1.
- It only decides between foods that rate the same, i.e. the same food type, or types with the same quality and tags.
- The smallest gap between two different ratings is 0.1/6 = 0.0167 (the x 1.1 preference step), far above the 0.0003
  the bonus can add. So no other choice changes.
- A food already at 1.0 stays 1.0 and still ends the search at once (no slower searches). Quality is then ignored for
  those, as now.
- Storages are rated by their best food, so a crate of masterwork stew beats a crate of normal stew.
- Where: stonehearth_expanded_ace PATCH 75 (registered in patch_numbers.md). It wraps ACE's `make_food_rater`
  (eating_lib 122-129, span-checked). Items without an item-quality component, or of normal quality, are rated exactly
  as by ACE.
- **Base game (no ACE):** stonehearth_expanded_bugfix `food_quality_first` does the same around stock eating_lib `make_food_rater`
  (30-35, span-checked). Stock ratings are steps of 1/5 = 0.2, so the tie-break also decides ties only.
  - It stands down by name when ACE is loaded. ACE's patching and stonehearth_expanded_bugfix's `_apply` both run on
    radiant:required_loaded in hash order, so a span check alone could wrap stock's rater before ACE replaces it.
  - Switch: `mods.stonehearth_expanded_bugfix.food_quality_first = false`.
- **Switches, no in-game setting.** On by default in both games:
  - ACE games: `mods.stonehearth.stonehearth_expanded_food_quality_first = 0` in user_settings.json turns it off.
  - Base game: `mods.stonehearth_expanded_bugfix.food_quality_first = false`.
  - The first build had a per-player mod setting in ACE's gameplay settings (a checkbox, with a locale file). The user
    dropped it the same day, because the build ships the change on. The setting file, the locale file and the manifest
    entries are gone; the patch reads no player setting.
- Log: `food_quality_first: applied`, `patched code is running`, then once a minute at most `N ratings of fine or better
  food got the item-quality tie-break`.
- What the player sees: among equal foods, hearthlings take the best-made one first, so the masterwork meals get eaten
  (and give their happiness thought) instead of sitting in storage while normal ones go first.
- Test `tools\luarun\tests\food_quality_first_test.lua` (real stock eating_lib + real ACE mixin, both Lua DLLs PASS):
  - A: 36 contexts (3 meal times x 3 weathers x preference x intolerance) x 66 food types x 5 item qualities, every pair
    (1.95 M). The order of different ACE ratings is kept, 251 k ties are now in item-quality order, ratings of 1
    or more and normal / no quality are unchanged, and the smallest gap between ACE ratings is 0.0167.
  - B: the masterwork stew wins in both finding orders; ACE's own rater takes the first found.
  - C: no player setting is read (a client_state that fails if asked); every player gets it; the storage-rating call;
    a call without an entity.
  - D: switch 0 and a moved ACE function: not applied.
  - A2: all 64 meal-time / weather tag combinations x quality 1-6 x 5 item qualities, which covers every food of the
    appendix table, in all 36 contexts (69,120 ratings): the lift is exact, below 1 stays below 1, and the smallest gap
    between different ACE ratings (0.0167) is above the largest lift (0.0003). So no ranking between different foods
    can change.
  - S: the stonehearth_expanded_bugfix twin on the real stock eating_lib. 3,540 pairs: order kept, ties by item quality, 1.0 stays 1.0.
    It stands down with ACE loaded, with the switch false, with AOC, and for a moved stock function.
  - Mutations (step 0.01, a no-op patch, a no-op stock twin) fail.

**Option Q, item quality as a real bonus** (e.g. +0.5 food quality per step):
- Masterwork could then beat a better food type. That changes ACE's balance.
- Not recommended without the user asking for it.

Cases 1 and 2 are ACE's rating design (plus our fixed PATCH 10 bug). Changing them, e.g. dropping the meal-time terms or
making cooked always beat raw, would overrule ACE's design. Not proposed.

## Appendix: ratings from the data (no preference, normal weather; quality -> breakfast / lunch / night)

Computed from Workshop ACE 0.9.6.21b + stock (aliases `food:*` with a food container; tags from the ACE copy where it
overrides the stock file). Selected rows:

| food | quality | breakfast | lunch | night | tags |
|---|---|---|---|---|---|
| stonehearth:food:carrot:carrot_basket | 1 | 0 | 0 | 0 | |
| stonehearth:food:berries:berry_basket | 3 | 6 | 1 | 1 | breakfast_time |
| stonehearth_ace:food:apples:apple_basket | 3 | 6 | 1 | 1 | breakfast_time |
| stonehearth_ace:food:peasant_salad | 3 | 1 | 4 | 1 | lunch_time, refreshing |
| stonehearth:food:meat_stew | 5 | 4 | 4 | 3 | dinner_time, warming |
| stonehearth:food:veggie_stew | 5 | 4 | 4 | 3 | dinner_time, warming |
| stonehearth:food:flat_bread | 5 | 8 | 3 | 3 | breakfast_time |
| stonehearth:food:roast_poultry | 6 | 4 | 7 | 4 | lunch_time |
| stonehearth:food:bacon_and_eggs | 6 | 9 | 4 | 4 | breakfast_time |
| stonehearth:food:pie_berry | 6 | 9 | 4 | 4 | breakfast_time |
| stonehearth:food:omelette | 6 | 5 | 5 | 4 | breakfast_time, dinner_time |

Rating = (value - 1) / 6, capped at 1 (so 7 and above all rate 1.0, the "best thing ever" that ends a search at once).
