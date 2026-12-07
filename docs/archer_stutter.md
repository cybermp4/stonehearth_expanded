# Archers "stutter step" in range at 1x (play-test note 27; reading 2026-11-21, corrected the same night)

The user said: "The archers do seem to stutter step a little even in range combat on 1x maybe just a little". That was
run 20261120_234143, on main 871fd38. stonehearth_expanded_acefix was not loaded, so `stale_target_drop_ace` was off. Our
`cooldown_stall` (bugfix, play-test row 4) was on. The user has accepted it as stock behaviour.

**Correction.** The first version of this note named stock's combat idle *shuffle* as the step. That is wrong for
archers under ACE. ACE's monkey patch `ace_combat_idle_shuffle_action.lua` makes `_no_shuffle` true for any unit whose
main weapon has `base_ranged_damage` > 0, and for slow units (speed < 10). Every ACE bow and crossbow has
`base_ranged_damage` (bow 21, crossbow 27, composite bow 32, steel crossbow 42), and the play-test log shows the patch
loaded. So archers never shuffle. Their step between shots is **ACE's kite**. The conclusion (stock / ACE behaviour,
not ours) stands. Footmen and knights do shuffle.

## What an archer does between shots (stock + ACE files)
- `stonehearth:combat` has two candidates while the unit waits:
  - the attack tasks in `combat_unit_control`: `wait_for_global_attack_cooldown` -> the attack;
  - the **combat idle dispatcher** (`combat_idle_dispatcher.lua`, priority 0.15): primary target -> path check ->
    `stonehearth:combat:idle`.
- While the global attack recovery (1,000 ms) runs, the attack is not ready, so the unit idles. Archers get these
  idles (`combat_ai_pack.json` + `ranged_combat_ai_pack.json`):
  - **kite** (ACE override `combat_idle_kite_action.lua`, priority 0.4). When the target is closer than weapon range
    - 1 and the direct path between them is no longer than the range, the archer walks (`goto_location`) to the point
    range - 1 from the target, straight away from it. With ranges of 30-45 blocks that is most of a fight. It
    stands down only when the archer is more than 3 blocks above the target.
  - **ready** (stock): turn to face the target and play the weapon's idle effect.
  - shuffle (stock): off for ranged units under ACE, see above.
  - move_to_leash and get_off_ladder.
- When the recovery ends, the attack becomes ready with the higher priority and preempts the running idle. A kite walk
  still under way stops part-way, and the archer shoots from there.
- So an archer whose target is inside its range keeps backing off a little in each gap between shots. With bows the
  gap is the 1 s recovery; with crossbows it is the 2.5 s attack cooldown. Each walk is cut short by the next shot: a
  stutter step.

That is ACE's kite cut short by stock's preemption. It is in the base game with ACE too.

## Is cooldown_stall involved?
The stock bug it fixes (`wait_for_global_attack_cooldown_action.lua:12-34`):
- The recovery wait is a calendar timer (`stonehearth.combat:set_timer`: realtime ms -> game seconds), and
  `NonPersistentTimer` truncates its start and duration to whole game seconds. So it can expire up to 2 game seconds
  before the cooldown's end: 18 gamestate ms, since calendar_constants.json has 9 gamestate ms per game second.
- It fires early when a tick (50 ms at 1x) lands in that gap, about 1 attack in 5: base4x2_200 logged 221 `Aborting
  attack` lines against 1,271 archer shots, melee included.
- Then stock sets no think output. The attack waits until the idle action finishes and the AI re-thinks, or longer
  (hclong_200: 78.6 s).

With `cooldown_stall`, only on that early path:
- It re-arms once for the remaining time. That is under one game second, so it truncates to 0 and fires at the next
  calendar pass, i.e. the next tick.
- That tick is past the cooldown end, so it sets the think output there: the same moment an on-time timer gives.
- It cannot loop every tick, because one tick (50 gamestate ms) is longer than any remainder (under 18 ms).
- The play test fits: 400+ re-arms in ~5 min of fighting (00:23:09 -> 00:27:36, about 4-7 a second with every unit,
  enemies too, attacking). That is one per early fire, not bursts.

What it changes for the eye:
- In the early-fire cases (~1 in 5), stock lets the idle walk (kite) finish, often followed by a long pause.
- With the fix the shot comes at the recovery end and cuts the walk short, as stock already does in the other 4 of 5.
- So the fix makes about 1 gap in 5 look like the rest: a little more part-stepping, a steadier rate of fire, no
  long stands.
- It does not create the step itself.

## Second candidate to rule out: anim_offscreen_skip (native row 9)
If what the user saw is jerky animation rather than real small moves, the off-screen animation skip is the other
candidate. A short 1x look with `anim_offscreen_skip` off settles that.

## Measure (built, logging only): hcprobe R11 (+ R8)
`mods/stonehearth_expanded_hcprobe/hcprobe_combat.lua` R11 wraps stock shuffle and ready `run` / `stop`.
- Stock defines no `stop()` on them, so R11 adds an empty one; the AI calls `stop()` when present.
- Counters in the `cmin` line, for archers `idle_*` and melee units `midle_*`:
  - `<kind>_run` / `_done` / `_cut`;
  - for cut shuffles, `shuffle_cut_m0 / m1 / m2` by distance moved (< 0.5 / < 1.5 / >= 1.5 blocks).
- For archers, `idle_shuffle_run` should be 0 under ACE: a check that ACE's no-shuffle patch is active.
  `idle_ready_*` counts their standing gaps. Their kites are R8 `kite_decided` and the `KITING` class. Kite is a
  compound action, so R11 can't see whether a kite walk finished or was cut.
- Early timer fires (R6 `stall`) and stall lengths (`stalls n / avg / max`) are in the same line. With row 4 on, stalls
  should be ~1 tick; with it off, they last until the next shot.
- Offline: `tools\luarun\tests\hcprobe_combat_test.lua` (both DLLs): done, cut after 1 / 0.2 blocks, stop without a
  run, melee ready done / cut, and an NPC not counted. Two mutations fail it: no cut count, and no empty stop.

## Verdict
- The step is ACE's kite (archers) and stock's shuffle (melee), cut short by the next attack. Not ours; the fix only
  shifts timing.
- If the user wants calmer archers, that would be a separate opt-in gameplay change, e.g. kite only when an enemy is
  within a few blocks, not at range - 1. That would go in the ACE mod (stonehearth_expanded_ace). Not proposed for
  v1.

## Addendum 2026-12-05: kite_finish (release plan item 29)
- Since 2026-12-04 PATCH 114 (`kite_path_grid_ace`) lets ACE's kite find its path, and the gameplay option
  `kite_finish` ("Ranged kiting", on by default since 2026-12-05) holds the next shot during a kite walk away from a
  melee target within 10 blocks.
- After the user's play test it was trimmed (notes kite_review_20261205.md): the hold ends 12 blocks from the target,
  at the walk's end, a target switch, the leash edge or 1.5 game s; no hold against a ranged target or outside the
  leash.
- The short re-planned kite steps between shots described above are still stock / ACE; kite_finish adds at most one
  held walk per shot and does not change where the kite goes.
