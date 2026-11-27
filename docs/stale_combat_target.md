# Stale primary combat targets (offline reading, 2026-11-20)

Asked by the memory chat, after rs4x3 / rs4x3b / rs4xh: player_1's archers held a fleeing forest cougar as their
primary target from minute 2 to minute 8, while it ran 64 -> 299 blocks away, and their running action was patrol /
idle / sleep_in_bed / talk the whole time. The user's raid report fits: fighters did not path to combat, citizens did
not reach the banner, and some enemies stopped attacking.

Read from the stock and ACE files (ACE replaces `stonehearth/ai/observers/find_target_observer.lua` with its own;
the logic below is the same in both). Engine side: only the sight sensor and the A* behind the chase are native, while
combat state, aggro and target tables are Lua.

## How a unit picks and keeps its primary target
- **Aggro table** (`aggro_observer.lua`).
  - A hostile entity entering the unit's sight sensor is added with its `menace` attribute.
  - Hits on the unit add their damage; hits on allies add damage x `ALLY_AGGRO_RATIO` 0.5.
  - Leaving sight removes only the observer's traces (`_on_removed_from_sensor` -> `_remove_entity_traces`), not the
    entry.
  - The table itself drops an entry only when the target is destroyed (`target_table.lua:126-133`, `pre_destroy`).
- **Score** (`find_target_observer.lua` `_calculate_target_cost_benefit`): aggro, minus 10 x the distance outside the
  leash (only if the unit has a leash), divided by the distance (min 4), x up to 2 for an injured target (focus fire,
  players only).
  - A target out of the unit's sight scores 0, **except the current primary target**: "we're taking an indirect path to
    our primary target which takes us temporarily out of sight range". That exception has no time or distance limit.
- **Choice** (`_check_for_target`).
  - The highest score above `MIN_MENACE_FOR_COMBAT` 0.01 wins.
  - A different target replaces the current one only if it scores more than 2x the current one's stored score
    (`CHANGE_TARGET_THRESHOLD_PLAYER` 2.0; NPCs 1.2).
  - The chosen target becomes the primary target, and an `attack_after_cooldown` task is created in the unit's
    `combat_unit_control` task group.
- **Score refresh:** scores are recomputed only when:
  - a sensor event concerns an aggro-table entry;
  - the aggro table changes;
  - the unit itself moves at least ~2.2 blocks (`MIN_DISTANCE_TO_RECALCULATE` 5, compared squared);
  - the stance changes.

  A unit that sleeps, idles or talks keeps the stored scores.

## Q1: when is the target cleared?
| event | cleared? |
|---|---|
| target dies / is destroyed | yes (`pre_destroy` removes the entry) |
| target becomes friendly or neutral | only while it is still in sight (the player-id trace ends when it leaves sight) |
| unit's stance -> passive (or defensive: retaliation only, 5 s window) | yes |
| target leaves the world (suspended, despawned) | yes, score 0 (no grid location) |
| target gets `untargetable` / the nonthreatening buff | yes, score 0 |
| unit has a leash and the target is far outside it | yes, but only at the next score refresh |
| **target flees out of sight** | **no**: the primary-target exception keeps its full score |
| **target far away** | practically no: aggro / distance stays above 0.01 out to 100 x aggro blocks |
| **chase fails or never reaches** | **no**: no combat or chase action gives up on a target (`chase_entity_action.lua` only rejects or aborts the action; the next think picks the same target again) |

## Q2: can a unit with a stale far target ignore a real threat near town?
Yes, by three effects:
1. **Switch threshold.** The near threat must score more than 2x the stale target's stored score.
   - The stale target keeps its accumulated aggro (every hit it dealt), the focus-fire multiplier, and a score
     computed at its last refresh, which may be from when it was close.
   - A fresh threat starts at its `menace` alone until it hits someone.
   - Example: a cougar that left sight at 40 blocks with aggro 40 keeps 1.0 for a sleeping archer. A raider with menace
     2 at 10 blocks scores 0.2, below the 2.0 needed, and is ignored until its hits raise its aggro.
2. **Sight.** The new threat scores only once it is inside the unit's own sight sensor. The stale target needs no
   sight at all.
3. **Busy AI.** The unit's combat task chases the stale target. A chase to a target 100-300 blocks away rarely gets
   ready:
   - rs4xh minutes 2-4: ~200 chase A* searches started per minute across the archers, ~90 % cancelled (the fleeing
     target moves, and the chase re-plans).
   - Meanwhile the unit runs patrol / idle / sleep, so it neither fights the stale target nor goes to the new one.
   - The long, cancelled A* searches are also CPU spent for nothing.

## Q3: footmen too?
Yes. The same observer runs for every combat unit (melee and ranged, player and NPC); only the chase and attack
actions differ. hcprobe classifies archers only, so the footmen case is not measured yet. NPC enemies use the same code
with a 1.2x threshold, so "some enemies stopped attacking" can be the same thing: an enemy holding a stale target (a
hearthling indoors or far away) keeps chasing it.

## Built (2026-11-20; commits 4bf76fc, 7bdbfab)
| switch | where | games |
|---|---|---|
| `mods.stonehearth.stonehearth_expanded_stale_target_drop_ace` = 1, or the grace in seconds | stonehearth_expanded_acefix PATCH 23 | ACE (ACE's observer, spans 321-406, 494-540, 620-691) |
| `mods.stonehearth_expanded_bugfix.stale_target_drop` = true, or the grace in seconds | stonehearth_expanded_bugfix | stock (stock observer, spans 147-226, 314-360, 439-506); stands down with AOC and under ACE |

Both on by default since 2026-11-22 (user: every fix on); off: `stonehearth_expanded_stale_target_drop_ace = 0` / `stale_target_drop = false`.

How it works (default grace: 10 s of game simulation, i.e. 10 real s at 1x, 2.5 at 4x; not calendar time, which runs
about 100x faster):
- When the primary target leaves the unit's sight, a gamestate timer re-scores it after the grace. If it is still out
  of sight, it scores 0: the unit drops it (its attack task is destroyed) or takes the best target in sight.
- A hostile in the aggro table that comes into sight while the primary target is out of sight makes all targets be
  re-scored first, so the 2x test compares fresh numbers.
- A target back in sight within the grace is kept. Both cases are counted and logged (1st and every 50th):
  `stale_target_drop[_ace]: a primary target out of sight past the grace time was dropped ...` / `... targets
  re-scored ...`.

Offline `tools\luarun\tests\stale_target_drop_test.lua` runs the REAL ACE and stock observers in a fake world (sight
sensor, aggro table, combat state, AI task chain, game clock), both Lua DLLs:
- off: the bug reproduced (a cougar fled to 300 blocks is still the target after 60 s, and a raider in sight at 10
  blocks is not taken: 0.3 against 2 x 1.0);
- on: dropped at the grace; kept if back in sight; the raider taken after the re-score; a fight in sight gives the
  same targets as with the fix off;
- stand-downs (the other observer's file, AOC) and the number grace.

Two mutations (no drop, no re-score) fail it.

hcprobe R10 (`cmelee` line a minute) samples footmen and knights the same way:
- classes NO_TARGET / TARGET_NOT_IN_WORLD / ENGAGED (<= 4) / TARGET_NEAR (<= 30) / TARGET_FAR;
- examples with the target uri@player#id, distance and running action.

## Opt-in fix (gameplay; play test): the design as proposed
In stonehearth_expanded_acefix (ACE replaces this observer; a stock copy would go to bugfix for non-ACE games):
- Give the out-of-sight exception for the primary target a time limit.
  - When the primary target leaves the unit's sight, note the time and set a game timer (e.g. 10-20 game seconds).
  - If it is still out of sight then, its score becomes 0, and the observer re-scores all targets and checks again.
  - So the unit drops a fled target, and a near threat in sight wins at once.
- Optionally: re-score all targets when a new hostile enters sight, so the 2x switch compares fresh numbers, not a
  stale one from minutes ago.

In-game check: hcprobe's cmin examples (target uri@player#id, distance, running action). Expected:
- no CHASING entries at h > ~60 for more than the grace time;
- fewer chase A* starts and cancels;
- archers back to NO_TARGET / patrol after a cougar flees.

## In-game evidence: base game vs ours (hcprobe cmin, 4x, 40 min, 200 save)
| run | minutes with archer chase examples > 60 blocks | such examples | CHASING samples | far targets (most common) |
|---|---|---|---|---|
| base4x2_200 (base game, runs\20261120_091124) | 21 of 41 | 75 | 186 | forest cougars #88509515 / #88510026, while the archers patrol / idle / sleep_in_bed |
| rs4xc_200 (ours, no opt-ins, runs\20261120_051646) | 11 of 40 | 22 | 55 | a goblin (sleep_in_bed), a cougar, kobolds |

The stale far target is base-game behaviour with ACE loaded, not something our changes introduced. It is more frequent
in the base game here: the same cougar ids as in rs4xh, held for half the run. stale4x_200 measures the fix.

## stale4x_200: the fix in game (runs\20261120_111747; 4x, 40 min, `stonehearth_expanded_stale_target_drop_ace` = 1)
Clean: 18.18 t/s, 0 asserts, 0 script errors. One drop and one re-score were logged. The log line is written on the 1st
and every 50th event, so there were 1-49 of each.

Encounters: cougar 1-3 and 16-21, bear 10-15, no raids. So the counts below are indicative only.

| run | archer minutes with a chase > 60 blocks | chase A* started / cancelled | footman minutes with TARGET_FAR | TARGET_FAR samples | of them cougars |
|---|---|---|---|---|---|
| stale4x (fix on) | 3 | 1,191 / 911 | 5 of 40 | 9 | 8 |
| rs4xc2 (off) | 14 | 4,729 / 3,711 | 13 of 40 | 317 | 60 |
| rs4xe2 (off) | - | - | 20 of 39 | 379 | - |
| rs4xc (off) | 11 | 6,014 / 4,336 | (no cmelee yet) | | |
| base4x2 (base game) | 21 | 2,991 / 2,154 | (no cmelee) | | |

- Footmen held a far target in 9 samples against 317 in rs4xc2. The one far bear (330 blocks, minute 12) was seen in a
  single 10 s sample, which fits the 10 s grace.
- The colony died of hunger, as in the controls: food was out at 30 min, and the census was 157 at 35 min and 90 at 40.
  stale4x ran more game time in the same 40 real minutes (44,139 ticks vs 41,778 in rs4xc, +5.6 %), so it ran out of
  food earlier. At rs4xc's tick count it would have about 118 citizens, against rs4xc's 125.
- So nothing points to harm from the fix. It is play-test row 13.
