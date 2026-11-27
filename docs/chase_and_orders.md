# Chases to a target's old spot, and crossbows ignoring attack orders (play-test notes 28 / 29; 2026-11-21)

Both came from the same 1x session on the 200 save (loaded 00:19 via the mods dialog, stonehearth_expanded_acefix not loaded). Both
are base-game code, so both opt-in fixes are in **stonehearth_expanded_bugfix**. ACE overrides neither file:
- `chase_entity_action.lua` is not in ACE's manifest overrides or monkey patches;
- ACE's `ace_attack_ranged_action.lua` only replaces `_shoot`, and its `_choose_attack_action` copy is commented out.

So the fixes apply with ACE as well. Neither is on by default; both are for the next play test.

## Note 28: "The AI did seem to path to a moving target's 'old path'" (1x)
### Not row 2
- `path_restart_scaled` (buildfix) changes when `find_path_to_entity` throws away a running *search* because the
  *searcher* moved. It is stock's rule at 1x, and the user was at 1x.
- It never touches the chase. `chase_entity` runs its own A* with no restart rule.
- Its visible effect at 2x / 4x: a solved path may start up to 2 x speed cells behind the walker (stock: 2 cells),
  and `follow_path` joins it from where the walker stands (intercept to the closest point on the path). That is a
  short catch-up walk, not a walk to the target's old spot.

### The cause: stock chase_entity (`chase_entity_action.lua`)
Used by melee attacks (`attack_melee_action.lua`), ranged chase-until-targetable (ACE override, the same
`stonehearth:chase_entity`), join combat, animal collection and conversations.
- The first path is a direct (line of sight) path, or an A* path to where the target was at the solve (`:70-79`,
  `:216-235`).
- While running, each target move of 1.4+ blocks calls `_try_recalculate_path`. That tries a **direct path only**: to
  the target, then to its last 10 spots (`:142-187`). The comment explains why: "don't use astar_path_finder here
  because it could stall for a long time, leaving the entity frozen".
- So once the target is round a corner or behind a building, the walker keeps the old A* path to the target's old
  spot. Only there, with no direct path, does the run end (`:350-357`) and the AI think again (a new A*).
- That is exactly "walks to the old path".

### Fix: `chase_repath` (bugfix, on by default, gameplay)
`mods.stonehearth_expanded_bugfix.chase_repath = true` (4 blocks), or a number of blocks (at least 2).
- **When it starts a re-plan.** All of these hold:
  - stock's direct re-path has just found nothing;
  - the walker is moving (the mover runs);
  - the target is more than 4 blocks from the current path's end;
  - the walker is still 2 or more blocks from that end (closer than that, stock's own end-of-path re-think follows).
- **The re-plan.** One background A* to the target: one at a time per chase, at most one start per 2 s of game
  simulation.
  - The walker **keeps walking the old path** meanwhile, so it never freezes, which was stock's concern.
  - When the A* solves, the mover restarts on the new path with stock's own restart steps (`:108-116`): new path,
    history cleared, old mover stopped, the AI resumed. follow_path joins the new path from where the walker is.
- **Ignored or cleaned up.**
  - A solved path outside the leash is ignored, as stock ignores such paths.
  - A search still running when the chase ends (stop / destroy / the target destroyed) is stopped.
  - A search that ends without a path is stopped and dropped, and the chase may re-plan again 2 s later. That covers
    a search the engine marks exhausted (open set empty or max_steps exceeded: the target briefly out of reach), one
    that fails to start, and one that has neither solved nor exhausted after 10 s of game simulation (checked at the
    next re-plan chance). Pre-beta review item 9, 2026-11-22: before, only a solve or the chase's end cleared the
    search, so one unreachable moment ended all re-plans of that chase.
  - A late solve or exhaust of a stopped or dropped search changes nothing.
- **Cost.** At most one A* per 2 s per chasing unit, and only while its target is out of a straight line. Fights at
  4x already start ~200 chase A* searches a minute (rs4xh), so the play test should watch the frame rate in big
  fights.
- **Offline test** `tools\luarun\tests\chase_repath_test.lua` runs the REAL stock file in a fake world (coroutine AI
  thread, direct and A* finders, a fake mover, target traces), both DLLs:
  - off: the stock bug reproduced;
  - on: one search, none while it runs, the switch to the new path;
  - no re-plan near the end, with a direct path, or within 2 s;
  - stop during a search; outside the leash; number mode;
  - exhausted, failed to start, and given up after 10 s: each is dropped, the chase re-plans 2 s later, and a late
    solve or exhaust of the dropped search changes nothing (H).

  Three mutations fail it: no re-plan call, no stop on destroy, no interval. Seven more fail H: no exhausted
  callback, the flag kept, no timeout, a failed start kept, no 2 s wait after a drop, no identity check, no log line.

## Note 29: "archers with crossbows don't obey targeting commands"
### How an attack order reaches the unit
`combat_server_commands_service.lua:289-331, 171-210`: the order becomes a once-task
`stonehearth:combat:attack_after_cooldown_ignoring_threats { target }` in the unit's `combat_unit_control` task group.
When it completes and the target still lives, a new one is issued (`:611-613`).

Priorities in `solo_combat_unit_control_task_group.lua`:
- the order: **0.45**;
- the unit's own target (the find-target observer's `attack_after_cooldown` task): **0.33**.

Both chains are wait for global recovery (1,000 ms) -> `stonehearth:combat:attack` -> set recovery.

### In game (2026-11-21): the first explanation below was wrong
`tools\ai_combat_game_test.ps1`, run `runs\_aicombat\20261121_081755`, 1x, the 200 save. Setup:
- archer 1951985 with an ACE steel crossbow;
- two tough test goblins, near (8 blocks) and far (21 blocks), both in range and line of sight;
- an attack order on the far one; 60 s per launch.

Results:

| launch | shots at the ordered goblin |
|---|---|
| `ranged_cooldown_exact` off (stock) | **1 of 17** |
| `ranged_cooldown_exact` on | 9 of 17 (near until 26.65 s, ordered from 29.95 s) |

The per-chain timeline (each ranged chain's attack choice and run) shows the real cause:
- **Every cycle**, at the same tick:
  1. The own-target chain (the observer's `attack_after_cooldown`, 0.33) becomes ready first and runs at once.
  2. Its run restarts the crossbow's 2.5 s attack cooldown (`start_cooldown` in `AttackRanged:run`).
  3. The ordered chain (0.45) checks right after and finds no free attack (`ord-`). It keeps polling (T+1, T+2) until
     own's run ends.
  4. The frame then restarts both chains on the same 1 s global recovery. Both waits end in the same tick, own's
     callback first, and own runs first again.
- **So the order never becomes ready**, and a chain that is not ready cannot preempt.
- **Why bows obey:** bow attacks have no cooldown of their own. The ordered chain is ready in that same tick, and its
  higher priority preempts the own shot.
- **The cadence was 3.30 s in both launches**, so the 1 s polling was never the gate. `ranged_cooldown_exact` does
  not address the cause.
- **The ON flip at 29.95 s** (the ordered chain fired first that cycle and kept winning) looks like same-tick ordering.
  One run cannot attribute it to the switch.

**Status:** `ranged_cooldown_exact` is **dropped**: it did not address the cause. It is removed from stonehearth_expanded_bugfix
(code, offline test, play-test row 19). The fix is stonehearth_expanded_ace PATCH 38 `follow_attack_order`, below.

### Fix: PATCH 38 `follow_attack_order` (stonehearth_expanded_ace, on by default, gameplay)
`mods.stonehearth.stonehearth_expanded_follow_attack_order = 1`. ACE replaces the find-target observer, so the fix lives in the ACE
mod, span-checked against the Workshop ACE 0.9.6.21b `find_target_observer.lua` (494-540, 548-581, 583-618) and the
stock `combat_server_commands_service.lua` (351-367, 559-561).
- **What changes.** The unit may have an active player attack-entity order on a valid hostile target in the world:
  its individual command, or its party's when it has no individual command (an individual move overrides a party
  attack). Then ACE's `_find_target` returns that target with a nil score. That is ACE's own "mandatory target" path,
  used for the retaliation target in defensive stance, so the 2x switch test is skipped.
  - The observer's own attack task then also targets the ordered enemy, so whichever chain wins the tick shoots it.
  - Kite and idle face it, since it is the primary target.
  - Passive stance is left alone: no own target, as in ACE.
- **When it re-checks.**
  - When an order is issued (`_issue_move_event`, individual and party).
  - While following, once a game second, it checks that the order is still there. When it ends (cancelled, replaced,
    completed), normal target choice resumes at once.
  - A dead ordered target already re-checks through ACE's aggro table.
- **With PATCH 23** (`stale_target_drop_ace`, same observer): an ordered target out of sight stays the target past
  the grace time, because the order is the player's choice. After the order ends, PATCH 23's drop applies again.
  PATCH 38 comes after PATCH 23 in ORDER.
- **Counted.** Ranged shots by units following an order, at the ordered target vs at others, plus follows and
  resumes. One log line a minute at most.
- **Offline test** `tools\luarun\tests\follow_attack_order_test.lua` runs the REAL Workshop ACE observer, the REAL
  stock commands service (its real `_issue_move_event`, the real commands lib) and the REAL ACE mod file, both DLLs:
  - off: the own target wins, as in game;
  - on: an individual order is taken at once and survives the near goblin hitting the archer;
  - the ordered goblin dies: normal choice at once; the order is cancelled: normal choice within 1 s;
  - a party order is followed; a party order under an individual move is not; passive stance is not;
  - with PATCH 23 on: kept out of sight past the grace, dropped after the cancel;
  - shot counts and the once-a-minute line;
  - not applied on the stock observer or a moved ACE file.

  Four mutations fail it: no mandatory return, no re-check on issue, no re-check on cancel, party before individual.
- **No stock copy.** Base-game bows have only attacks without their own cooldown, and the base game has no crossbows.
  So the stock race the order loses does not arise there.

The first reading follows, kept for the record.

### Why crossbows lose the order and bows don't (first reading, superseded above)
Ranged attacks pick a free attack with `choose_attack_action`. When none is free, stock `attack_ranged_action.lua:48-63`
re-checks **every 1,000 ms** ("instead of trying to guess which cooldowns to track").
- **ACE bows** (`mixins/weapons/ace_bow.json`) have two attacks with cooldown 0. They never wait there: only the shared
  1 s recovery gates them. Both chains become ready at the same tick, and priority picks the order.
- **ACE crossbows** (`ace_crossbow.json`) have one attack, `archer_xbow_shoot`, with a **2,500 ms** cooldown (priority
  1). After the recovery, both chains poll that cooldown, each on its own 1 s phase.
- The first poll after the cooldown wins: that chain runs, and its run restarts the cooldown at once
  (`start_cooldown` in `AttackRanged:run`). The order's chain then finds it busy again at its next poll, so it never
  becomes ready to preempt.
- Which chain polls first is luck of phase. So about half the crossbow shots go to the unit's own target, whatever
  the order's priority. Bows are unaffected.

### `ranged_cooldown_exact` (bugfix, opt-in; DROPPED and removed 2026-11-21, it did not address the cause)
`mods.stonehearth_expanded_bugfix.ranged_cooldown_exact = true` (no longer exists).
- **What changes.** On the "no ranged attack free" path only, the retry is set for the **earliest cooldown end** among
  the unit's ranged attacks. It reads the combat state's end times (ACE shared cooldowns included) and is never later
  than stock's 1,000 ms.
- **Why that fixes it.** Every chain waiting on that cooldown becomes ready at the same tick, and the higher priority
  (the order) wins, as with bows.
- **Kept from stock.**
  - A retry that fires a hair early (calendar timers truncate) finds nothing free and waits the rest the same way.
  - An attack blocked by something else (ACE equipment requirements) keeps stock's 1,000 ms.
- **Side effect.** Crossbow shots come at the cooldown end instead of 0-1 s after it (stock's polling slack). That is
  about 0.5 s sooner per shot on average, up to ~20 % more crossbow shots. Bows are unchanged.
- **Offline test** `tools\luarun\tests\ranged_cooldown_exact_test.lua` runs the REAL stock file, both DLLs:
  - off / AOC / moved;
  - free attack; retry at the cooldown end; an early fire; the 1,000 ms cap; blocked without a cooldown; shared
    cooldowns;
  - the race itself: stock lets the own-target chain win alone 480 ms after the cooldown end, and on, both chains are
    ready at the same tick.

  A mutation (always 1,000 ms) fails it.

### Not covered
- With row 4 (`cooldown_stall`) off, bows can also lose about 1 order in 5. Stock's early recovery timer stalls one
  chain while the other one fires on time. Row 4 on (as in the play test) removes that.
- The commanded attack does not change the unit's primary target. Kite and the idle dispatcher still use the
  observer's target, as in stock.

## In-game checks
- **Note 28, `chase_repath`: PASS** (run `runs\_aicombat\20261121_081755`, second launch).
  - Setup: a footman moved into town by the test, ordered onto a passive goblin 9 blocks away in the open. Once he
    was running, the goblin was moved 40 blocks to a spot next to a citizen, with no straight line from him.
  - One repath A* solved and switched his mover. His path end went from 1.0 block from the old spot to 1.0 block from
    the hiding spot.
  - He came only 2.0 blocks closer to the old spot (from 7 to 5), then turned, and reached the goblin after 19.6 s.
  - 0 script errors.
  - Still to watch in the play test: the frame rate in big fights.
- **Note 29, `ranged_cooldown_exact`: FAIL** (see "In game" above). Dropped and removed.
- **Note 29, PATCH 38 `follow_attack_order`: pending.** Next run: the same data run with the switch ON, crossbow and bow.
