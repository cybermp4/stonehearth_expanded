# No items dropped on an ongoing build; sleepers walk off first (2026-11-26, next update)

User request (2026-11-26): "for building can we also make sure dropping and leaving items during an ongoing build is not
allowed?" Also the user's yes to the E13 prevention: exhausted citizens walk off scaffolding and roofs before lying
down. Both are gameplay changes. They go in the update after beta 3, not in beta 3.

## What "on a build site" means
- **Active building:** a building2 building whose status is BUILDING (2) or PAUSED (3) (data/constants.json
  building_status). Its structures, scaffolding and ladders stand in the world.
- **Its box:** the bounds grown by 2, the same box the stock completion job uses (building_completion_job.lua:33-34).
  It covers the footprint, the scaffolding, the upper floors and the roof.
- **A spot outside it:** taken from the column just outside the box that is nearest to the item or citizen, at its
  standable point from the building's floor level. It must not be in any active box, and not above the box's top.

## Every way an item ends up put down where its holder stands
Checked for stock 1.1.0.949 and Workshop ACE 0.9.6.21b and 0.9.6.22.

| path | used by | covered by |
|---|---|---|
| `drop_carrying_now_action.lua:35-62` DropCarryingNow:run | before sleeping on the ground, ACE's pass-out, combat, eating, conversation, a job change with a talisman, harvest, mining, restock and fabricate starts, run to safety, the idle drop (stock and ACE `drop_carrying_when_idle` run `drop_backpack_contents_on_ground`, which drops the carried item and then each backpack item through it), ACE's drop-and-pickup actions | bugfix `build_site_drops` |
| `maybe_drop_carrying_now.lua:37-67` | a builder carrying the wrong material | bugfix `build_site_drops` |
| `incapacitation_component.lua:209-228` `_drop_carried` | an incapacitated or dying citizen's carried item and backpack | bugfix `build_site_drops` |
| `incapacitation_component.lua:159-189` `_drop_equipment` | its droppable equipment (stock game) | bugfix `build_site_drops` |
| ACE `ace_incapacitation_component.lua:16-38` `_drop_equipment` | the same in ACE games (ACE replaces the stock function) | expanded ACE PATCH 109 `drop_equipment_off_build_site` |
| `radiant/modules/entities.lua:1007-1021` `drop_carrying_nearby` | a citizen leaving the town (multiplayer disconnect, `town.lua:1547`), starting to help another town (`work_order_component.lua:177`) | bugfix `build_site_drops` |

How the fix works:
- The stock function runs unchanged, including its putdown animation.
- An item it put down inside an active box is then placed at the spot outside it.
- A carried creature (anything with an AI, e.g. a rescued citizen) is left where stock put it.
- When there is no spot outside (walled round), the item stays where stock put it; it is counted in the log line.

## Not changed, on purpose
- **Deliberate placements:**
  - drop_carrying_at / drop_carrying_adjacent / drop into a storage or stockpile;
  - a player's place-item command (furniture placed in a building under construction);
  - ACE's material delivery to the building's delivery entity.
- **Builders using their material:** fabricate consumes it, so it is never dropped.
- **A storage destroyed on the site:** `drop_all` spills its items (outside the incapacitation path). This is rare and
  not covered.
- **A multiplayer disconnect:** `Town:_suspend_citizen` also empties the citizen's backpack with `drop_all`, and that
  part is not covered. Its carried item is covered, through `drop_carrying_nearby`.
- **Leftovers at completion:** stock's own sweep already teleports them to the landing point
  (`_collect_and_teleport_resources`).

## Sleep: walk off the site first (E13)
- **The stock compound** (`sleep_when_exhausted_action.lua`) runs: wait for sleepiness >= 30, the sleeping posture, then
  `stonehearth:sleep_exhausted` (drop what it carries, yawn, lie down where it stands).
- **ACE's pass-out** (`pass_out_when_exhausted_action.lua`, the same file in both versions) is the same at max sleepiness.
- **The new step** (`stonehearth:stonehearth_expanded_leave_build_site`) goes between the wait and the posture of both compounds.
  - The compound's steps are checked to be exactly stock's / ACE's before the step is inserted.
  - Its action is added to every entity that gets either compound (`ai_component.lua:244-253 add_action`; packs are
    added again at every load).
- **What the step does when it runs:**
  - It looks where the citizen stands at that moment.
  - On an active site with a spot outside that the topology strictly connects to, the citizen walks there
    (`goto_location`) and then lies down as stock.
  - Off any site, or with no connected spot, it does nothing and the citizen lies down where it stands, as stock.
    buildfix `unveil_rescue` remains the backstop.
- **One walk per exhaustion (1.1, 2026-12-10):** the topology's "connected" does not promise a path (doors, drops,
  colours behind a building change, the path search's cost limit). Before, a walk with no way off failed and started
  again at once, or waited for a path forever: the citizen never lay down, and sleep outranks work then (player report
  "hearthlings stop working", GitHub issue #12).
  - A watchdog gives the walk up when the citizen has not moved for 1 hour of pathfinder time (game time divided by the
    game speed), or has stood still for 30 minutes after moving; the AI is aborted and it is counted.
  - A citizen whose walk did not arrive (given up, failed, stopped) lies down where it stands at every run within 6
    game hours, as stock. A walk that arrives is forgotten. Nothing of it is saved.
- **Switches:**
  - bugfix `sleep_off_build_site` for the stock compound;
  - expanded ACE PATCH 108 `pass_out_off_build_site` for ACE's pass-out.
  - The action, the site test and the hook are defined when the bugfix file loads, so the order of the two applies
    does not matter.
- Beds, sleeping on purpose and every other decision are as stock.

## Switches (all on by default)
- `mods.stonehearth_expanded_bugfix.build_site_drops`
- `mods.stonehearth_expanded_bugfix.sleep_off_build_site`
- `mods.stonehearth.stonehearth_expanded_pass_out_off_build_site`
- `mods.stonehearth.stonehearth_expanded_drop_equipment_off_build_site`

None of the four checks for AOC: they run in AOC games too (the code sweep of 2026-12-10; the walks in
GitHub issue #12 were logged in an AOC game).

## Tests
`tools/luarun/tests/build_site_items_test.lua` runs the real stock and ACE texts at their own lines.
- Cases A-H: stand-downs per piece; the site boxes; every drop path on and off a site; creatures; no spot; the sleep
  step in both compounds; the hook once; the walk when connected; nothing when not connected; one walk per
  exhaustion (a failed walk, the watchdog at 1x and 4x, a stop, an arrival); ACE applying first.
- Case I: 500 random drops against a re-typed reference.
- 14 mutations, each FAILs.
- Result: PASS on ACE 0.9.6.21b and 0.9.6.22 and on both Lua DLLs.

## In-game check (next update)
- **Log lines at load:**
  - `build_site_drops: applied`, with its piece list;
  - `sleep_off_build_site: applied`;
  - `pass_out_off_build_site: applied` and `drop_equipment_off_build_site: applied` (ACE games).
- **The once-a-minute count lines:**
  - `build_site_drops: N items put down on an active build site placed outside it instead`;
  - `sleep_off_build_site: N exhausted citizens walked off an active build site before lying down (G walks given up:
    no way off; A lay down there after their walk did not get off); S had no connected spot outside`.
- **Repro:**
  1. A big building in progress, with builders carrying materials.
  2. Interrupt them: a raid, eating time, night without beds.
  3. Nothing should be left on the scaffolding or inside, and sleepers should lie down outside the box.
