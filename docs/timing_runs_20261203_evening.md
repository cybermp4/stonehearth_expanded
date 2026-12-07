# Timing runs 2026-12-03 afternoon / evening (1.1 items 21, 23, 25, 26, gen GC option)

All runs: ace22_load_check, ACE 0.9.6.22c, copy of the 200 save, 4x, 900 s measured, player feature set + the run's
switches. Nothing else ran on the PC (agents held their builds and suites), except where noted. Run-to-run noise on this
save: about +-4 % ticks/s, Lua update 26.8-28.0 ms/t, frames > 66 ms 12.1-15.2 % (same build, same settings).

| run | switches on top of the player set | ticks/s | Lua update ms/t | jobs ms/t | traces ms/t | frames > 66 ms | Lua updates >= 100 ms | private MB at end |
|---|---|---|---|---|---|---|---|---|
| references 131939 / 141257 / 151642 | - | 16.11-16.16 | 26.81-27.10 | 18.8-18.9 | 4.9-5.0 | 12.3-12.8 % | 151-175 | - |
| 165248 fastpaths_on | lua_fastpaths=7 | 16.21 | 27.68 | 18.51 | 4.63 | 12.1 % | 172 | 7,303 |
| 173411 gcsep_on2 | lua_gc_sepsweep=1 (cpcall_reuse / eq_fast 0) | 16.18 | 27.14 | 19.06 | 4.72 | 12.7 % | 158 | 7,012 |
| 175127 smallwins_batch | INVALID: tracker_loop raised a script error at 17:52 and stopped the calendar tracker | - | - | - | - | - | - | - |
| 181015 smallwins_batch2 | lua_fastpaths=7, cpcall_reuse=1, eq_fast=1 | 15.74 | 28.02 | 17.52 | 5.95 | 18.6 % | 200 | 7,219 |
| 182914 gengc_on | lua_fastpaths=7, lua_gc_gen=1 | 16.06 | 22.96 | 21.21 | 5.39 | 18.4 % | 63 | 7,839 |
| 184635 gengc_off | lua_fastpaths=7 (gen compiled in, Standard) | 16.08 | 27.32 | 18.51 | 5.03 | 13.3 % | 217 | 7,174 |
| base game (c4_base_200_4x, 11-27 / 11-28, ACE 22b) | - | 11.94-12.75 | 34.4-35.6 | - | - | 17.7-21.8 % | - | - |

## Verdicts
- **GC pause fix (lua_gc_sepsweep=1): worth it.** In-game verify run passed (161157: 150 sweeps, 0 mismatches). On the clean
  run, the atomic pause averaged 30.5 ms instead of 72-74 ms (total 5.3 s instead of 12.1 s per 15 min).
  Iterations >= 100 ms fell to 326 (from 369 / 371), and of those with an atomic to 21 (from 155 / 158).
  No throughput cost. Default ON since 2026-12-03 ~19:55 (the user's "okay"); switch kept (0 = off).
- **Fast paths (lua_fastpaths=7): worth keeping, too small to see alone.** 1.16 billion fast C calls and 72 M inline pairs steps
  per run. Times the offline per-op savings, that is about 0.2 ms/t, inside the run noise.
- **cpcall_reuse=1: works in game, gain not measurable alone.**
  - 92 % of 30.7 M lua_cpcall on a reused closure (28.4 M fewer closure allocations), 4,175 created, 534 Lua threads, 0 script errors.
  - The batch run's total is low because of a burst in minutes 10-13 (traces 8-11 ms/t, 13.8-15.3 t/s). Minutes 1-9 match the
    fast-path run minute for minute (16.4-16.7 t/s).
  - Keep it. Measuring sub-2 % items needs an in-run A/B (ask the user first).
- **eq_fast=1: fixed, verified in game.** Verify run 171145 had 0 of 9.4 M `==` on the fast path. The cause: the function
  object's f holds the operator's ILT thunk, not the operator (fix 96a460d, merged 3b73b17). Verify run 20261203_190713
  (eq_fast=2): 8,358,714 of 8,358,722 server `==` fast (Entity 5.08 M, Point3 3.28 M), all compared with the engine's
  answer, 0 mismatches; other threads 1.13 M fast, 0 mismatches; 8 fallbacks (stack growth); 0 script errors. Its gain
  is in the small-wins batch (not measured alone).
- **tracker_loop: fixed, verified in game, on by default again.** The first version was not exact: a save-loaded naked
  timer reached the fast path. The fix (ac8b80b, merged 409317b) checks each timer's own lookup. Verify run
  20261203_191917 (verify on): 1.19 M timers on the fast path, 54 k naked / other timers through stock's lookups,
  0 VERIFY mismatches, 0 script errors, the calendar kept running. About 0.1 ms/t, in the small-wins batch.
- **Generational GC (player option, default Standard): worth it as an opt-in, not as the default.**
  - On: Lua update -4.4 ms/t (-16 %), and Lua updates >= 100 ms 63 instead of 158-217 (-60 % big hitches). The freed time goes to
    pathfinding (A* 15.4 vs 12.1-13.7 ms/t), so ticks/s is unchanged (16.06).
  - The cost: 1,442 young collections (avg 26 ms, max 68 ms) push frames > 66 ms to 18.4 % (base-game level), and
    memory is +0.6-0.8 GB private at the end (server Lua heap peak 1,532 MB).
  - Off, with the collector compiled in: 16.08 t/s, Lua update 27.32, frames > 66 ms 13.3 %: no visible cost.

## Tool fix found on the way
tools\ace22_load_check.ps1 and four other game test scripts never collected a script error (`$cur -ne $null` on an empty
List is a false collection). That is why run 175127 said "all checks PASS". Fixed in main 170c78b / b4a2ab9. A recount
of every run log since 11-20 found no other script error of ours.
