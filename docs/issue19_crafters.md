# GitHub issue 19: "Hearthlings with jobs still don't craft"

Issue: cybermp4/stonehearth_expanded issue 19, opened 2026-12-13 on 1.1.0 (launcher, payload and hook 1.1.0), game
1.1.0.949 x64, Windows build 19045, ACE on, 9 mods (ACE, AOC, Bantonia, wizq, ru_lang, four of the user's cy_* mods).
The player: "The blacksmith, the cook and the others - when they need to build themselves a workshop to work at, like a
furnace - will do anything except actually craft that very workshop." No script errors in the report, no zip yet; a
helper could not reproduce it on a fresh 1.1 save with ACE and AOC.

## Verdict

**The main cause is a base-game bug in the crafter's "can't reach an ingredient" clock. It shows without Stonehearth
Expanded too.** The clock counts time the crafter spends on other work. When it fires during a restock errand or while
feeding a pasture trough, the crafter gives up on its ingredient, the order is marked stuck, and the order waits before
it is tried again. A crafter that is often busy elsewhere goes round that loop again and again: from the outside, it
"will do anything except craft".

1.1.1 has these changes for this issue (the last four after the reporter's save, below):
- `ingredient_search_busy` (stonehearth_expanded_bugfix, on by default): the clock no longer gives up while the crafter
  runs another task (at most 2 firings per search). This is the fix for the cause found here.
- The job pacing fix (hook switches `job_trim_pct_max`, `job_astar_floor_ms`, `job_guard_skip_max`): Expanded's pacing
  could starve pathfinding on slow PCs, so ingredient searches took longer and the clock fired more often.
- `best_item_restart_ms` (stonehearth_expanded_ace PATCH 44): a stalled best-item plan restarts again, as in ACE
  without our patch.
- `crafter_ladders` (stonehearth_expanded_bugfix, gameplay option, on): a crafter that gives up on an ingredient lying
  where nobody can walk builds a ladder to it, up to two in a row, climbing ladders that stand; the ladders stay.
- `mine_ladders_bottom_up` (stonehearth_expanded_ace PATCH 219, ACE add-on): with ACE's "Auto Remove Mining Zone
  Ladders" on, an ended zone's ladders come down bottom-up once the mined items are carried off; a hanging ladder that
  is the only way to a place stays.
- `crafter_stuck_status` (stonehearth_expanded_bugfix, on): such a crafter shows "stuck: can't reach Stone" or "stuck:
  waiting for a ladder to Stone" instead of "idle" until it crafts again.
- `crafter_auto_retry` (stonehearth_expanded_bugfix, on): the order is tried again as soon as enough of the ingredient
  is in reach or its ladders stand, and after a give-up during an errand with enough in reach, instead of waiting for
  the game's own retry timer (stock 30-35 game minutes once the crafter has nothing else to do, ACE also 2h10m). After
  a give-up while the crafter idled, the game's retry goes first and ours is the fallback: an order still marked stuck
  an hour later is brought back (user 2026-12-14: "It should be a fallback").

## The clock (stock 1.1.0.949; ACE 0.9.6.23 changes none of it)

- `ai/actions/collect_ingredient.lua` start_thinking sends `stonehearth:entity:started_looking_for_ingredients`
  (ACE's copy of the file does the same).
- `components/crafter/crafter_component.lua:174-183` `_on_started_looking_for_ingredients` starts ONE interval timer,
  `SEARCH_FOR_INGREDIENTS_TIMEOUT` = 45m+5m (`data/constants.json:631`), and only if none runs: every later stop and
  start of thinking keeps the same clock.
- Each firing, `_abort_looking_for_ingredient` (`:185-190`) sends `abort_looking_for_ingredients`.
- `collect_ingredient` `_stop_searching` (stock `:49-63`) listens only while the action is thinking. It gives up when the
  crafter stands on the ground and is not talking: `stopped_looking_for_ingredients`, and the clock stops.
- The orchestrator (`collect_ingredients_orchestrator.lua:98`, ACE's `ace_collect_ingredients_orchestrator.lua:181`)
  marks the order stuck, posts "can't reach <ingredient>" (ACE: a bulletin if the player turned on
  `show_unreachable_ingredients_notification`, off by default) and destroys the collect task.
- A stuck order comes back after `RECONSIDER_ORDERS_COOLDOWN` 30m+5m (stock) or ACE's periodic
  `PERIODIC_RECONSIDER_ORDERS_COOLDOWN` 2h+10m.

The design shows the intent: the timer's own comment (`crafter_component.lua:34`) says "if we can't reach an ingredient",
and `_stop_searching` already keeps trying while the crafter sits in a bed or chair or talks. The clock was meant to
measure a search that finds nothing. It was not meant to count a restock errand.

## In game: Expanded 1.1.1 before the fix (2026-12-14, runs\_issue111\20261214_005209, itimer1x)

Save 1794725303089 (34 citizens, ACE, the user's mod set), 1x, 15 minutes measured (1,552 game minutes). The new probe
`tools\ingredient_timer_probe.lua` gave every crafter job a workbench order at the top of its queue (9 jobs) and logged
each start, firing, give-up and stop of the clock, with what the crafter was running at that moment.

| job | order finished (game min) | give-ups | what the crafter ran when it gave up |
|---|---|---|---|
| carpenter, herbalist, potter | by 63 | 0 | |
| cook, weaver | by 93 | 0 | |
| mason | by 93 | 1 | a restock errand: walking to storage with a seed (48) |
| blacksmith | 184 | 2 | a restock errand: walking to an item (49), setting down a roast poultry (100) |
| shepherd | 306 | 2 | feeding a pasture trough, carrying fodder (92, 139) |
| engineer | not in 26 game hours | 0 | none: the workbench needs 2 iron ingots (stock recipe), and the town had none |

Every give-up came while the crafter ran another task, and none came while it searched. One more firing (shepherd, 190)
came while it was already carrying the wood it had come for: stock does nothing then, because the action is running and
its handler is not listening. No script errors.

## In game: the base game (the same evening, itimervan: bench_run -Vanilla, the same save, orders and probe)

The same 9 orders, Play without Expanded (stock and ACE files, ACE and the user's mods loaded), 1x, 1,543 game minutes:
8 of 9 finished (mason 30, weaver 60, potter 90, cook / herbalist / carpenter / blacksmith by 149, shepherd 453; the
engineer again lacked the iron ingots). 4 give-ups, again none while searching:

| game min | job | ingredient | what the crafter ran |
|---|---|---|---|
| 50 | blacksmith | wood | a restock errand, walking to storage |
| 106 | shepherd | wood | feeding a pasture trough |
| 1128 | cook | poyo meat (a later order) | planting crops |
| 1186 | cook | poyo meat | free time: admiring a fire |

Three more firings came during the crafter's own ingredient pickup (no effect). So the bug is the base game's, at the
same rate as in Expanded (5 give-ups there). The base game also shows two more kinds of "other work" the clock counts:
farming and free time. No script errors.

## The fix: ingredient_search_busy

`stonehearth_expanded_bugfix` wraps `CrafterComponent._abort_looking_for_ingredient` (span-checked against stock
185-190; another mod's version is left alone). When the clock fires, it reads the crafter's AI run stack:

- the crafter runs another task (a frame below the top one, none of them idle and none its own ingredient pickup): the
  firing is skipped and counted, and the same clock asks again 45-50 game minutes later;
- it idles (stonehearth:idle, :idle:bored, :idle:breathe), has free time (stonehearth:free_time), runs nothing, or is
  already picking up its ingredient (stonehearth:collect_ingredient), or there is no run stack to read: stock's handler
  runs unchanged;
- one search skips at most 2 busy firings. The third (about 2.5 game hours in) goes to stock, so an ingredient that
  really cannot be reached is still given up. In a busy town a crafter is rarely idle when its clock fires (0.8 of 34
  citizens idle on average in these runs), so without the cap such an order would hold that crafter's queue for good.
  A new clock (the next ingredient, or a restarted order) counts from 0.

Switch: `mods.stonehearth_expanded_bugfix.ingredient_search_busy = false` in user_settings.json gives stock. The bugfix
log says each minute how many firings were skipped, capped and passed on, and names the first 5 skips (crafter,
ingredient, what it ran).

Offline: `tools\luarun\tests\ingredient_search_busy_test.lua` on the real stock crafter_component.lua (every AI state
against stock, the real interval with skips, the cap and the reset, the log lines, off, another mod's override). Six
mutants (never skip, no idle check, busy with the top frame alone, no stock call, no pickup pass-on, no cap) all fail it.

## In game: the fix (2026-12-14)

**Without the cap** (the first version, runs\_issue111\20261214_012804, itimer1x, the same save and orders, 1,556 game
minutes): 0 give-ups (5 before the fix, 4 in the base game). 13 firings were skipped while the crafter ran another task
(drinking, a restock errand, feeding a pasture trough), and 8 passed on to stock; the 5 of those the probe saw (it
watches one crafter per job, from its setup on) all came during the crafter's own ingredient pickup, where stock does
nothing, and no order list marked an order stuck. Workbenches: 8 of 9 (the engineer again lacked iron), blacksmith 63,
potter 63, cook and weaver 93, mason, herbalist and carpenter 124, shepherd 551. The shepherd's came later than before
the fix (306) because it no longer dropped its vegetable and bone orders for the workbench: it finished them first. No
script errors.

That run also showed why a cap is needed: a cook's search for poyo meat was skipped 7 times over 6 game hours before
the cook found the meat. In the base-game run the same cook gave up on poyo meat while admiring a fire in its free time.
So the final version passes free time on to stock as well (the free-time dispatcher's priority, 0.05-0.1, is below
work's, 0.1-0.2: a crafter whose crafting had found its ingredient would have left free time for it), and caps a
search at 2 skips.

**The final version** (runs\_issue111\20261214_020935, the same save and orders, 1,555 game minutes): 1 give-up, the
cook's search for venison while it had free time, after 2 skipped firings (137 game minutes): a search that really
failed, as the clock is meant for. 6 firings skipped (drinking, a restock errand, eating twice, planting crops), none
capped, 6 passed on (the 4 the probe saw: the crafter's own ingredient pickup). Workbenches: 9 of 9: mason 32, weaver,
carpenter and potter 63, cook and herbalist 93, blacksmith 154, shepherd 336, engineer 915 (iron ingots came in at about
824 this time). No script errors.

| the same save, 9 workbench orders, 1x, about 1,550 game minutes | base game | Expanded 1.1.1 before the fix | fix without the cap | **final fix** |
|---|---|---|---|---|
| give-ups while the crafter ran another task | 3 | 5 | 0 | **0** |
| give-ups in free time (a real failed search) | 1 | 0 | 0 | **1** |
| busy firings skipped / capped | | | 13 / - | **6 / 0** |
| workbenches done | 8 of 9 | 8 of 9 | 8 of 9 | **9 of 9** |
| last of the first 8 done (game min) | 453 | 306 | 551 | **336** |

One run each, so the finish times vary from run to run (where the ingredients lie, who is hungry); the give-up counts
are the measure. Verdict: **worth it**. The false give-ups behind "will do anything except craft" are gone, a search
that really fails still gives up, and the change is one wrapped function with a switch.

## The reporter's save (2026-12-14, GitHub #19 comment 7699019406)

The save (Expanded 1.1.0, 20 citizens, ACE, AOC and about ten other mods) ran in the dev copy with
`issue_111_game_test.ps1 -Cases watch2x`: 2x speed, no orders added, the crafter state probe
(`tools\crafter_state_probe.lua`) sampling every crafter's craft loop.

**First run** (runs\_issue111\20261214_055511, 1,200 s, about 69 game hours): 7 crafters, no craft loop ended (a loop
that dies keeps its crafter idle until a reload), so that cause is ruled out. Wood, cloth and food orders were made
(the carpenter's shields 50 -> 1 left, the weaver's cloth 9 -> 4, the cook's stews). Every order that needs stone
looped: the blacksmith's forge, the cook's oven and mill, the mason's stone sword, the wizard's workbench. The crafter
took the order, searched for about 45-50 game minutes, gave up, the order was parked as stuck for 2 hours and 10
minutes, and then the same thing happened again. The blacksmith made nothing: his first order is his own forge.

**Our script error.** The same run logged one script error, in ingredient_search_busy: `search.clock ~= clock`,
"No such operator defined". The clock is a C++ timer, and comparing two different ones raises that error. It only
happens when a crafter is busy at a clock firing in two different searches. In the 9-order runs above only 6 firings
were skipped, so no crafter got that far. In this town seven crafters loop their stone orders, and it happened 20
seconds in. From then on the fix failed for that crafter (no skip counted, no hand-over to stock). Fixed with
`rawequal` (7e9cbe89). The offline test now fakes C++ clocks: it fails on the old line with the game's own message
and passes with the fix. **Second run** (runs\_issue111\20261214_062022, 600 s, about 34 game hours, with the fix): 0
script errors, 56 firings skipped and 37 handed to stock after their 2 skips, no craft loop ended.

**Where the stone is** (third run, runs\_issue111\20261214_063145; the probe groups every usable matching item by
place and asks the stock pathfinder component for a path from the cook to one item of each place). The town stands at
y=40.

| ingredient | usable (the count crafting checks) | where | path from the cook |
|---|---|---|---|
| stone (hunks of stone, shale clay, marble) | 94 | 93 on the ground at y=0 (a strip x -240..-233, z -253..-180) and 1 at y=35 | **none** to either place |
| ore | 22 | 10 on the ground at y=0, 12 in two stockpiles | stockpiles 54 and 75 blocks |
| wood | 108 | three stockpiles | 54-76 blocks |
| thread (the mason's sword needs 5) | 1 | on the ground at y=43 | none |

All the stone the town counts lies 40 blocks below it, where no path leads. Stock counts it anyway: the usable item
tracker counts "every item ... in public storage plus the stuff on the ground" (`useable_item_tracker.lua`, its header
and `_is_item_on_ground`: an item whose parent is the root entity), reachable or not, and `CraftOrderList:get_next_order`
hands out an order once `has_ingredients()` finds enough of that count (`craft_order_list.lua:147`). So the crafter takes
the order, cannot reach an ingredient, and the clock ends the search: the "can't reach" give-up, this time for real.
ingredient_search_busy does not change that. It skips at most 2 firings while the crafter is busy, then hands over to
stock.

The mason had no place in the world in all three runs (its loop waits for ingredients, its clock off, no AI chain). We
have not looked into why.

**First verdict (morning of 2026-12-14, replaced):** base-game behaviour (items on the ground count, reachable or not)
plus a town whose stone lies out of reach; a known issue for 1.1.1. The user asked for a fix instead ("Maybe we can
auto ladder for unreachable materials? Made by the crafter that needs them?"), so 1.1.1 got the four changes below.

## The fixes for the reporter's town (2026-12-14)

- `crafter_ladders` (2f173145, f1fc27b1): at a real give-up, the fix counts the ingredient the crafter can reach and the
  one it cannot. Short, but enough with the unreachable items: the crafter asks for a ladder from the nearest place it
  can stand to the items, checked by a path search, two ladders at most (a ladder's top on a ledge, then the next).
  Other crafters that give up on the same items join. The ladders stay (stock "Remove ladder" works on them).
- `mine_ladders_bottom_up` (649c021e, ACE add-on): ACE's "Auto Remove Mining Zone Ladders" took an ended zone's ladders
  down all at once, the top one often first, which can strand what was mined below (a likely way for the reporter's
  stone to end up 40 blocks down). Now they
  wait for the mined items and come down bottom-up; at the load, 4 hanging mine ladders that are a place's only way
  stayed ("kept: no hearthling of player_1 can reach it").
- `crafter_stuck_status` (33479ba6): a crafter given up on an ingredient it cannot reach shows "stuck: can't reach
  <the game's name of the ingredient>" (or "stuck: waiting for a ladder to ...") in the Citizens window and the unit
  frame while it idles, until it crafts, no order needs the ingredient any more, or 6 game hours pass. Two strings in
  the base game's `stonehearth/locales/en.json` (ACE and AOC mix into that file, so the keys stay).
- `crafter_auto_retry` (f3cc8c08 and the errand retry): see the list above. The game's own timers stay as the fallback.

**Run with the ladders** (runs\_issue111\20261214_091850, watch2x, 1,200 s, 69 game hours, 0 script errors): Freya
Cooper (blacksmith) asked for 2 ladders at the load, two other crafters joined, both stood within the first game hour.
The stone was carried up to the stockpiles at y=40. Every stone order was made: the mill after about 16 game hours,
the oven 18, the crucible 21, the forge 23, the mason's stone swords 21 and 31, the bird baths by 41.

**Run with the stuck status** (runs\_issue111\20261214_095157, stuck2x, the ladders off, 0 script errors): the
Citizens window showed "stuck: can't reach Stone" for the three crafters, "idle" for the others.

**Run with the auto retry** (runs\_issue111\20261214_100214, watch2x, 600 s, 32 game hours, 0 script errors): the three
crafters retried the moment the second ladder stood. The oven was made after about 8 game hours (18 before), the mill
by 15 (16), the crucible 20 (21), the forge 21 (23). 18 of the run's 21 give-ups came with enough stone in reach,
while the crafter walked a restock errand to the far stockpiles or patrolled, after ingredient_search_busy's 2 skips;
those waited for the game's timer. The errand retry (user 2026-12-14: yes) retries them at the next look; idle
give-ups get ours as the fallback an hour on.
