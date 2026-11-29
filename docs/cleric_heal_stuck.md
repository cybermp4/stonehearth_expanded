# Cleric stuck in its healing animation (ACE Discord, 2023-24)

Branch `cleric-heal-stuck` (worktree `C:\Dev\StonehearthPerf-heal`), PATCH 104 `cleric_heal_unstick` in
`stonehearth_expanded_ace` (on by default; off: `mods.stonehearth.stonehearth_expanded_cleric_heal_unstick = 0`). Beta 3 targets ACE
0.9.6.22; both heal action files are the same, line for line, in 0.9.6.21b and 0.9.6.22.

## 1. The reports

- "When the cleric is healing someone their animation may get stuck ... the cleric then stays stuck forever until you
  tell them to move or you restart the game. their healing aura still goes off if someone injured enters that range."
- "it happens a lot when the targeted person gets the 'requiring medical attention' activity in the middle of the
  cleric healing animation. about the range, that doesn't matter."
- "enemy clerics get stuck in animation healing themselves."

"Requiring medical attention" is stock's status text `resting_from_injuries`
(`rest_in_bed_adjacent_action.lua`, `rest_in_current_bed_action.lua`, `recuperate_in_current_bed_action.lua`): the
patient lies down in a bed. `rest_in_bed_adjacent_action.lua:22-39` mounts the patient first (it becomes a child of the
bed), plays `goto_sleep`, and only then adds the hidden `needs_medical_attention` buff.

## 2. The heal paths (ACE 0.9.6.21b, stock 1.1.0.949)

- Combat and (ACE) out-of-combat ranged heal: the healer's `find_healable_target_observer` (stock, ACE
  `ace_find_healable_target_observer.lua`) makes a `stonehearth:combat:heal_after_cooldown` task, in the combat unit
  control group when the target is in combat, else (ACE) in the town's `healing` task group. That runs
  `wait_for_global_attack_cooldown` -> `stonehearth:combat:heal` (from current location 0.3, by moving to a targetable
  location 0.2, by chasing until targetable 0.1) -> `stonehearth:combat:execute_heal` = ACE's HealRangedInSight
  (`ai/actions/combat/execute_heal_action.lua`).
- HealRangedInSight `start_thinking` refuses a target that already has `needs_medical_attention` (:19-22, stock
  likewise). `run` (:71-117): range + line of sight check, cooldown, two in-progress effects, the impact timer
  (`time_to_impact`, 2.2 s for the 3.0 s `combat_1h_heal`), then `ai:execute('stonehearth:run_effect', heal effect)`,
  which suspends the AI thread until the effect's finish timer resumes it (`run_effect_action.lua:77-100`).
  `stop` (:119-128) destroys the impact timer and the in-progress effects.
- ACE's magic heal of a bedridden patient: `stonehearth:healing` (priority 1 in the `healing` task group, above the
  out-of-combat ranged heal at 0) = HealEntityWithMagic -> HealEntityAdjacentWithMagic
  (`ai/actions/health/heal_entity_adjacent_with_magic_action.lua`), the same timer + `run_effect` pattern.
- Every heal effect has a finite finish time: `combat_1h_heal` (3.0 s), ACE's `combat_heal_quick` / `_long` /
  `_spin` (their looping sound tracks have an `end_time`), the goblin `combat_1h_heal`; no posture or mood map renames
  them.

## 3. In-game reproduction

`tools\cleric_heal_game_test.ps1` + `.lua` (test scaffolding only; on the 200 save, restored afterwards):
pass-through recorders of every `stonehearth:run_effect` unit and of both heal actions, a scripted heal (a patient at
70 % 4 blocks from a cleric; when a ranged heal on it starts, a change is applied 0.7 s later, mid-animation), then
natural heals at 4x with a stuck scan every 30 s. Variants: `full` (healed to full: control), `hit` (to 30 %: goes to
bed), `incap`, `buff`, `mount` (into a bed, buff 3 s later, as stock does), `bedbuff` (bed + buff 0.5 s later),
`self` (self-heal, hit mid-cast), `npc` (a goblin NPC cleric healing itself).

(results: section 4)

## 4. Run 1 (runs\_clericheal\20261126_133352; main 681ed7a, the 200 save, mode unset = no fix)

- No stuck cleric. `full`, `hit`, `incap` and `self` each started a ranged heal, the change was applied 0.7 s in,
  and the cleric went on (patrol, idle, combat) at once. At 4x (8 min) no stuck scan line either.
- Heals recorded: ranged 32 finished, 50 stopped (mostly the target reached full health at the impact, the
  observer destroyed the task and the heal was stopped mid-animation: that path recovers normally), 1 + 1
  self-heals; magic 3 finished, 1 stopped. One scan saw 4 run_effect units with a finished effect that had not
  resumed yet; none was still there 3 s later.
- Not exercised: `buff`, `mount`, `bedbuff`, `npc`. The save loads in the evening and both player clerics went to
  bed; no free bed was within 40 blocks; the goblin cleric had no tome and died within 5 s.
- Changes for run 2: wait at 4x for daytime first, awake clerics first, a test bed spawned next to the patient, the
  goblin gets a tome and 20,000 max health (and stays passive, so the defenders keep it in combat), the bed variants
  first, the trigger at 1.0 s (after the quick heal's impact at 0.7 s, before its end at 1.5 s).

## 5. Run 2 (runs\_clericheal\20261126_162414; main 31237a9, ACE 0.9.6.22 before and after, mode unset)

- PASS, no stuck cleric. `hit`, `incap`, `buff` (the bed buff mid-animation) and `self` started heals on the test
  patient and the cleric went on each time; 6 min at 4x: no stuck line. About 30 ranged heals (5 done, 26 stopped:
  target full at the impact) and self-heals. Transient "finished, not resumed" counts (3, 6) were gone 5 s later.
- The one "STUCK" count was a false alarm: a cleric asleep in bed had no effect for 66 s ("idle-of-effects").
- Not exercised: `bedbuff` and `mount` (the test's own `mount()` of the spawned bed was refused: `can_mount` said
  no), `npc` (the goblin cleric was set passive, and ACE's healer observer returns no target for a passive stance
  (`_find_target`), so it never healed itself; at 50 % it panicked and fled).

## 6. What the code says

- Every wait in both heal runs is the `run_effect` one. An effect ends only by its finish timer
  (`radiant/modules/effects/effect_tracks.lua:165-187`); a stopped effect never calls its finished callback. While the
  wait lasts, the heal animation stays in the healer's effect list (`run_effect` sets `cleanup_on_finish(false)` and
  removes it only after the resume, `:76`, `:101`). A wait that never ends therefore looks exactly like the report: the
  cleric holds the heal pose, its other effects (aura) keep going, and only a preemption (a move order) or a reload
  (the AI restarts) ends it.
- Heal animations: 3.0 s (`combat_1h_heal`, `combat_heal_quick` at speed 2 = 1.5 s) up to 7.6 s (`combat_heal_long`,
  speed 0.4); every enemy cleric's rig has the animation its spell names (orcs use the humanoid rig). No target effect
  or in-progress effect has an animation track (cubemitters and sounds only).
- `ai:resume` with the unit not running is a CHECK (`execution_unit.cpp:0x42e`), logged as `ai.assert`; none in the
  369 run logs, and none of the AI CHECKs there (execution_frame 2174 / 879 / 200 / 1704 / 1646, execution_unit 862)
  names a heal or `run_effect` frame.
- So the cause is still not proven. The bed path (`rest_in_bed_adjacent`: mount, `goto_sleep`, then the buff; ACE's
  magic heal at priority 1 in the same `healing` group then becomes ready and preempts the ranged heal at 0) is the
  likely one, and the one the probes have not hit in its real timing.
- Note for the bed path: combat jobs rest below 90 % health (ACE `COMBAT_REST_WHEN_INJURED_PERCENTAGE`), other jobs
  below 50 %, so injured soldiers often reach a bed while a cleric heals them.

## 7. The fix: PATCH 104 cleric_heal_unstick (stuck state only, on by default)

- Wraps `run` / `stop` of HealRangedInSight (ACE `execute_heal_action.lua:71-117`, `119-128`) and
  HealEntityAdjacentWithMagic (`heal_entity_adjacent_with_magic_action.lua:14-61`, `63-70`); source-span guards, so
  it stands down if ACE changes them. PATCH 19 (`heal_effect_stop`, opt-in) wraps `_heal` of the same classes: no
  overlap. The stock `healer_observer_cleanup` is in the observer: untouched.
- Each heal run gets a 30 s game-time watchdog (4x the longest heal animation). When the run returns or is stopped
  (finish, preemption, abort), the watchdog is destroyed. If it fires first, the run is aborted (`ai:abort` from the
  timer, as stock `abort_on_event_triggered` aborts from a listener), so the cleric goes back to its normal AI, and one
  log line says: ranged or magic, patient, healer, the heal effect, and the healer's effects then (a "finished" one
  still listed = a wait that was never resumed; "running" / "endless" = an effect without an end). The players'
  logs from the beta then show which wait hung.
- What it changes: nothing for a heal that ends within 30 s (every heal of both probes). A stuck heal ends after
  30 s instead of never.
- Offline test `tools\luarun\tests\cleric_heal_unstick_test.lua` (real ACE files, both versions, both Lua DLLs):
  - default on, a finished heal (ACE behaviour unchanged, watchdog gone);
  - a stuck ranged heal aborted at 30 s with its log line;
  - a preempted heal (no abort later), a stuck magic heal;
  - instance reuse, a healer gone by then;
  - switch off, moved ACE functions;
  - two mutations of the fix (stop / return no longer end the watchdog), both caught.

## 8. Run 3 (runs\_clericheal\20261126_195401; main 5088ef5 mirrored into the dev copy, ACE 0.9.6.22 before and after)

`-Modes off,on -Variants force,rest,hit,buff,self`, 4 min at 4x per mode. Driver result FAILED (3), all three from
`force`, none from the fix:
- Fix on: `cleric_heal_unstick: applied`, no script error, no stuck cleric. The watchdog aborted 0 heals out of 28
  (5 done, 23 stopped), so it ended no heal that would have finished.
- Both modes: `rest`, `hit`, `buff` and `self` had no stuck cleric. `rest` never got a patient into bed during a heal
  (mid_heal 0): the reported moment is still not reproduced.
- `force`, fix off: invalid (probe bug). The trigger at 1.0 s came after the quick heal had ended (patient full at its
  impact) and hit another effect.
- `force`, fix on: the trigger (now 0.4 s, the heal's own `run_effect`) did catch the heal in its animation. 0.5 s
  later the cleric entered combat (the save's own fight) and that preemption ended the heal. That is the normal way
  out, as a move order is in the report, but it means the 30 s watchdog itself did not get to act in game. The two
  other FAILs (off: "stays stuck"; on: "1 forced, 0 aborted") follow from that.
- Next time (when Stonehearth runs resume): in `force`, also destroy the heal's impact timer (no heal, so no observer
  change), and pick a cleric out of combat with no fight in the save at that time, or set its stance so the combat
  group does not preempt; then off must stay stuck and on must end at ~30 s.

The plan as it was:
- `force` checks the fix itself. Mid-heal, the heal animation's effect loses its finish timer, so the wait cannot end.
  With the fix off it must still run after 45 s; with it on it must be stopped at about 30 s. With on, the watchdog
  must abort no heal other than the forced one.
- `rest` is the reported case in the game's own timing: a combat-job patient at 60 % walks to a bed while the cleric
  heals it. The report counts the patient's bed mounts and those during a heal on it.
- The other cases check that the fix changes nothing.
