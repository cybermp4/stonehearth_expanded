# "Working for" and item ownership (multiplayer; user report 2026-11-22)

Report: "sometimes if changing a hearthling's 'Working for' it might convert the items' ownership when restocking".
Base game vs ACE unknown. Researched offline against stock 1.1.0.949 and Workshop ACE 0.9.6.21b; fix
`stonehearth_expanded_bugfix lent_worker_items` (on by default, off: `mods.stonehearth_expanded_bugfix.lent_worker_items = false`). No game run yet.

## 1. What "Working for" is
- **Stock**, not ACE: the citizen command "Change Working For" (locale `working_for`). It sets
  `stonehearth:work_order` `_sv.working_for` (`components/work_order/work_order_component.lua:129-193`,
  `radiant.entities.set_working_for_player_id` / `get_work_player_id`, radiant `modules/entities.lua:915-927`).
- The hearthling's own `player_id` does **not** change. Only its work player does.
- On a change, `_update_work_order_player_id` (143-193) does three things:
  - it saves and restores the per-town work-order switches;
  - it triggers `stonehearth:work_player_id_changing` (sync);
  - it triggers `stonehearth:work_order:<name>:work_player_id_changed` (async), which aborts running errands.
- Listeners on that event:
  - **Job component** (`job_component.lua:556-565`, 732-795): the hearthling leaves its task groups and joins the other town's *assistable* ones.
    - Assistable work orders are `haul`, `build` and `mine` (`data/constants.json:544-548`).
    - Job tasks (crafting, farming) are turned off while it helps another town: "we do not currently support helping other towns with job tasks".
  - **Backpack** (`storage_component.lua:677-684`, stock): it drops its whole contents, "so that we don't hold onto another town's items and so that we don't accidentally restock new town using items in our backpack".
    - Stock `drop_all` (stock 150-180) keeps each item's owner.
    - ACE's `drop_all` (`ace_storage_component.lua:518-564`) spills a backpack on the ground (backpacks are `"public": false`, `base_human.json:47-51`, so no default storage), owners kept too.
  - **The hands** are emptied too, before that event: `_update_work_order_player_id` calls
    `radiant.entities.drop_carrying_nearby` (`work_order_component.lua:178-180`, "Drop whatever we are holding so that we don't
    restock it for the other player"; ACE's `ace_work_order_component.lua` does not replace it). The item lands on the
    ground with its owner kept. (Corrected 2026-11-22 after the in-game check, run 20261122_153151: right after the switch
    the hearthling carried nothing.)

## 2. Where an item's player id is set on the haul / restock path
- **`radiant.entities.pickup_item`** (radiant `modules/entities.lua:944-984`): a picked-up item owned by anyone other than the carrier's own (home) town is taken out of that town's inventory and given to `owner_player_id`, or to the carrier's home town when none is passed ("We've touched it! It's now ours").
  - Pickups for work orders pass the work town: `pickup_item_adjacent`, the restock errand, harvests (`harvest_resource_node.lua:55`) and others.
  - Some pass nothing:
    - `teardown_structure_adjacent_action.lua:162` (build is assistable);
    - `stonehearth.ai:pickup_item`'s own clear (`ai_service.lua:297`, below);
    - food and drink pickups (eaten anyway).
- **Stock storage `add_item(item, force_add, owner_player_id)`** (`storage_component.lua`; ACE's copy `ace_storage_component.lua:587-650` is the same): the item goes into the inventory of `owner_player_id`, else the storage's own town's. `Inventory:_add_item_internal` (`inventory.lua:578-583`) then **sets the item's player id** to that town.
  - It never takes the item out of another town's inventory (`Inventory:add_item` 551-575), so a converted item is then listed by both towns.
- **`put_carrying_in_backpack`** (`ai/actions/put_carrying_in_backpack_action.lua:38-55`, ACE does not replace it): `backpack:add_item(item, nil, args.owner_player_id)`.
  - It runs from `clear_carrying_now` (`clear_carrying_into_backpack_action.lua`, priority 1.0, preferred over dropping), the restock errand, and `put_restockable_item_into_backpack`.
- **`drop_carrying_in_storage_adjacent`** (stock 64-67, ACE `ace_drop_carrying_in_storage_adjacent_action.lua:41-50`): `storage:add_item(item)`, so the item becomes the storage owner's.
- **Restock errand** (stock and ACE `execute_restock_errand_action.lua`): passes the work town everywhere and starts with `drop_carrying_now` + `drop_backpack_contents_on_ground`.
  - The restock director (ACE `restock_director.lua:1219-1275`) only takes its own town's items, or items marked for looting.
- **Crafting** (stock `produce_crafted_items.lua:120`, ACE `crafting_lib.lua:98-99`) gives products to the crafter's home town. It doesn't matter here: job tasks are off while helping.

## 3. What goes wrong (all stock; ACE uses the same stock functions, so both games)
1. **An item picked up for the old town after the switch.** The switch empties the hands and the backpack synchronously,
   but the old town's errand is aborted only by the async `work_player_id_changed` event. Until that arrives it can pick
   up one more of the old town's items (its owner argument is the old town, so the pickup itself is right).
   - The next pickup for the new town runs `prepare_to_pickup_item(…, owner = B)`, then
     `clear_carrying_now { owner_player_id = B }`, then `put_carrying_in_backpack(B)`, then `backpack:add_item(item, nil, 'B')`.
   - **A's item is now B's** (and still listed by A's inventory). B's restock then stores it in B's town.
   - A narrow window; the restock errand itself starts with `drop_carrying_now`, so it needs another new-town pickup
     (a haul task, an input bin) to come first. (Corrected 2026-11-22: earlier this said the switch leaves the hands full.)
2. **No owner given.** `stonehearth.ai:pickup_item` (`ai_service.lua:292-309`) calls `prepare_to_pickup_item(ai, entity, item)` without the owner it got (line 297).
   - A lent hearthling that finds itself carrying something stows it with no owner, so the backpack's town (its home town) takes the work town's item.
3. **Pickup default.** A lent hearthling's pickup without an owner (a teardown's resources, for one) gives the work town's item to the hearthling's home town.

None of these is a gift by design. Stock clearly means a lent hearthling not to carry one town's items into the other (the backpack comment above). The defaults just predate "Working for".

## 4. Fix: `stonehearth_expanded_bugfix lent_worker_items` (stock part, applies in ACE games too)
- **`put_carrying_in_backpack.run`** (span 38-55): an item that already has an owner with an inventory keeps that owner when it goes into the backpack. Unowned items go where stock puts them. For a hearthling working for its own town this is identical: its carried items are its town's, or were re-owned at pickup.
- **`radiant.entities.pickup_item`** (span 944-984, wrapped): a pickup without an owner uses the town the hearthling works for. That is identical for every hearthling that works for its own town.
- Stands down with AOC, or if either function is not stock. One log line per kind, then every 100th.
- **Test** `tools\luarun\tests\lent_worker_items_test.lua` runs the real stock functions at their real lines on a town / inventory / backpack model, on both Lua DLLs:
  - **A**: on by default, off, AOC, moved functions.
  - **B**: the three cases above plus a switch back. Stock is wrong in each, fixed is right.
  - **C1**: 3000 own-town cases identical to stock.
  - **C2**: 3000 lent cases, where every difference is one of the two fixed kinds.
  - **D**: end to end, both directions.
  - Mutations `nokeep` / `nowork` fail.

## Not fixed (found on the way)
- **Items drop out of the work town's inventory.** `pickup_item` compares the item's owner with the carrier's *home* town, so a lent hearthling's pickup takes the work town's item out of the work town's inventory while carrying it (owner unchanged).
  - If it then lands on the ground (a dropped errand), it stays out of that inventory. The work town no longer restocks or counts it until something adds it again.
  - Not an ownership change; left alone for now.
- **Extra items of stored candidates are skipped.** Stock and ACE `put_another_restockable_item_into_backpack` look up stored candidates in the carrier's *home* inventory (stock 182 and 96). A lent hearthling therefore skips extra items that sit in the work town's crates (fewer items per trip, no ownership change).

## In-game check (needs a slot)
Two towns are needed. The benchmark saves have `steam_1` (not connected), so on a copy: lend a hearthling to `steam_1` while it carries an item, then read the item's player id and both inventories with debugtools. Expected:
- with the fix: the item keeps its town;
- with `lent_worker_items = false`: it changes town.
