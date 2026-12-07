# 1.1 item 26: where the timer time goes (ln_timers, 2026-12-03)

Cost centre #2 of the server Lua update (item26_23 ranking: timers under TimeTracker:set_now, ~2.5 ms/t at 200 / 4x)
split by callback with the new `ln_timers=1` probe (hook/src/lua_native.h; rows = where the callback function was
defined + the first timer reason; persistent timers via TimerController:fire, saved bindings in one row).

## Run
`runs\20261203_161157` (ace22_load_check, main 9b2d604, ACE 0.9.6.22c, copy of the 200 save, 4x, 900 s, player set +
`lua_gc_sepsweep=2, ln_timers=1, ln_probe=1`). Not a timing run, and the numbers are high for three reasons:
- GC verify mode: atomic() averaged 210 ms (normal ~72 ms) and runs wherever an allocation triggers it, often inside a
  callback. Rows with max_ms >= 200 (10 rows, 39 of the 76 s) each caught at least one of these;
- ln_probe wrappers on the hot functions inside the callbacks (get_world_location, events, item search ...);
- ln_probe also made stonehearth_expanded_aifix pet_friend_scan stand down (it wrapped get_friends_nearby before the
  fix's same_span check). Fixed on branch timer-probe-1-1 fcdf6b9: those three functions are wrapped late now.
So use the ranking and the per-fire costs, not the totals. Totals: 158 callback rows, 90 fires and 81 new timers per
tick, 5.5 ms/t in the callbacks (inflated; ~3-4 ms/t without the verify GC and the probes). The tracker loop itself
(set_now around the callbacks: a closure + xpcall + 4 luabind timer calls per fired timer) is ~0.6 ms/t.

## Top callbacks (per game tick, 13,802 ticks)
| # | callback (defined at) | reason | fires/t | ms/t | us/fire |
|---|---|---|---|---|---|
| 1 | stonehearth/ai/observers/open_space_observer.lua:55 | open space observer | 12.2 | 0.89 | 73 |
| 2 | stonehearth/services/server/terrain/terrain_service.lua:172 (persistent) | Terrain Service | 0.17 | 0.52 | 3,110 |
| 3 | saved bindings (radiant.invoke, persistent controllers) | - | 4.2 | 0.44 | 104 |
| 4 | stonehearth_ace/ai/actions/place_item_type_on_structure_2.lua:129 | place_item_type_2 restart | 1.8 | 0.37 | 200 |
| 5 | radiant/modules/effects/effect_tracks.lua:167 | effect end (item_created_large ...) | 13.4 | 0.34 | 26 |
| 6 | stonehearth/services/server/static_scenario/static_scenario_service.lua:69 | static scenario slow poll | 0.06 | 0.29 | 4,540 |
| 7 | stonehearth/ai/actions/find_path_to_entity.lua:52 | FindPathToEntity start_thinking | 3.5 | 0.29 | 81 |
| 8 | stonehearth/data/buffs/scripts/aura_buff.lua:15 | warmth aura pulse | 1.7 | 0.25 | 147 |
| 9 | stonehearth_ace/monkey_patches/ace_farmer_field_component.lua:760 | farm sunlight check | 0.02 | 0.17 | 8,449 |
| 10 | stonehearth_expanded_buildfix trapped ladder (ours) | - | 0.02 | 0.17 | 8,527 |
| 11 | stonehearth_expanded_bugfix WaitForGlobalAttackCooldown (ours) | attack recover | 0.13 | 0.17 | 1,290 |
| 12-15 | happiness quick / calculation update, appeal update, hydrology tick | | 1-7 each | 0.10-0.13 each | 15-105 |

## Reading
- No single big lever: the time is spread over ~150 callbacks; the top one is under 1 ms/t. Each row is game logic
  (raycasts, visibility regions, AI restarts, effects), mostly engine / luabind calls - the kind an exact Lua -> C port
  does not speed up (docs\lua_native_ports.md verdict).
- open space observer (#1): per hearthling sample 9 engine raycasts (_raycast_base 0.35 ms/t of its 0.89) + the
  happiness thought. An exact skip would need to know that no block changed in the ray box since the last sample.
- Ours (#10, #11): the trapped-ladder check is already the witness-optimised version (8.5 ms per 10 s check of all
  citizens, some of it GC); the attack-cooldown row times the attack action that resumes after the cooldown, not
  our code.
- The tracker loop (~0.6 ms/t) is the one exact port target: per fired timer it makes a closure for radiant.xpcall and
  calls is_active twice, get_expire_time and fire through luabind. set_now is span-checked by the bugfix's clock_repair,
  so a port would have to sit inside that check. Estimated gain 0.2-0.3 ms/t: in the small-wins batch.

Verdict: the probe was worth it (it rules out a big single timer fix); a dedicated fix for any one row is not worth it
except the tracker loop, which joins the small-wins batch.

## The port (1.1 small-wins item 1, branch timer-loop-1-1)
stonehearth_expanded_aifix fix `tracker_loop` (on by default since 2026-12-03 19:40, after verify run 20261203_191917:
1.19 M timers fast, 54 k through stock's lookups, 0 VERIFY mismatches, 0 script errors; off:
`mods.stonehearth_expanded_aifix.tracker_loop = false`). It sits outside clock_repair's span check: it is installed at
the first game loop, after every radiant:required_loaded handler, so clock_repair sees stock's set_now in either load
order, and clock_repair's increment_now calls the new one.
- NonPersistentTimer is_active / get_expire_time / fire are read once per set_now from a probe timer made at load.
  The class object cannot be asked: luabind's class __index (static_class_gettable 0x10E4BE0) reads only the default
  table, which plain .def methods are not in, and raises "no static 'is_active'". The mod logs what the class answers.
- Per timer the loop does stock's first lookup, `timer.is_active`, once, and takes the fast path only when it is the
  probe's function. No other class has that function: luabind would copy it into a derived class, but the decompile's
  only uses of NonPersistentTimer's class id (0x1839608c8) are its own registration, method wrappers, constructor and
  holder. Everything else takes stock's lines.
- One closure for every fire (its upvalues are read first thing, so nested set_now calls from callbacks are safe);
  radiant.xpcall is inlined only while it is the stock one.
- Self-check at the first fast-path timer (rawequal of its three lookups with the probe's), else stock from then on;
  `mods.stonehearth_expanded_aifix.verify = true` checks every fast-path timer.

### In game, 2026-12-03 (first version)
Timing run 20261203_175127 (a loaded 200 save): "No matching overload found, candidates: bool is_active(NonPersistentTimer
const&)" from the calendar tracker 3 s after load, then stock's assert on every call (the calendar stopped). The first
version took the fast path for every userdata timer; a bucket also held a userdata that is no NonPersistentTimer and whose
`is_active` lookup is nil, which stock skips (its comment at time_tracker_controller.lua:76-80: a persistent timer left
"naked" without a Lua controller once its datastore was destroyed, e.g. across a save/load). Fixed by the per-timer
lookup above; the test now puts such timers (a DataStore without a controller, another luabind class, a userdata that
is no luabind object) into the buckets, and one bucket with every kind.

### Offline
tools\luarun\tests\tracker_loop_test.lua compares stock and patched worlds trace for trace (200 random worlds, 1.1 M fires,
errors and the state each error out of set_now leaves, nested set_now, class overrides, ln_probe, clock_repair in both
orders, mixed buckets in 121 worlds), a mixed bucket with a dead NonPersistentTimer / a table holding its is_active (the
same luabind error and state as stock); 22 mutations caught, among them the first version's per-userdata check.

### Gain (re-estimated)
Census run 20261203_144114: 704 NonPersistentTimer lookups per tick, get_instance_value ~0.06 us native per lookup
(+ the VM's metamethod call, ~0.1-0.15 us in all). Per fired timer the port saves 4 of stock's 5 lookups, the closure
(3 allocations) and the radiant.xpcall frame; per active timer that does not fire, 3 of 4 lookups. About 550 lookups
and 90 closures per tick: ~0.1 ms/t (0.05-0.15), not the 0.2-0.3 first written above. The per-timer lookup costs about
a fifth of that. Too small to measure alone; only as part of the small-wins batch.
