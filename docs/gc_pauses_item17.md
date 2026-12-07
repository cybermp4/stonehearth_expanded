# 1.1 item 17: how much of the stutter is Lua GC? (2026-12-03)

Question (user 2026-12-01, after a Discord talk on async GC / JIT): how much of a big town's stutter comes from Lua GC
pauses, especially the atomic step at the end of each cycle? Only if that share is real: item 21 (a collector whose
marking / sweeping / freeing runs off the game thread).

## Probe (main 6e068c6 / fef5db1)

The source-built lua dll already counts the QPC ticks of its own `atomic()` per Lua state (`radiant_gcstats`). The hook
now reads the server state's total before and after every game-loop iteration:
- `slow_iterations.tsv` and `timeline.tsv`: a `gc_atomic_ms` column (last; the other columns unchanged);
- `summary.txt`: `gc_atomic_ticked_iterations` / `_ms`, and `frames>=66ms` (the ticked frame periods bench_report
  calls "frames > 66 ms") with / without an atomic() in the iteration that started the period.
Measurement only; always on with the phase hooks; 0 with the original dll.

## Run

`runs\20261203_131939` (ace22_load_check, main fef5db1, ACE 0.9.6.22c, copy of the 200 save, 4x, 900 s window, player
features, segment heap): 16.16 t/s, server busy 58.8 ms/t, Lua update 26.8 ms/t, frames > 66 ms 12.8 %, Lua updates
>= 100 ms 152. (Beta 4 run 20261128_185036: 16.0 t/s, 15.0 %, 166 - the same build class.)

## Result

| | count | with a GC atomic() | note |
|---|---|---|---|
| ticked iterations | 14 961 | 169 (one every ~5.5 s) | atomic avg 71.9 ms; total 12.1 s = 0.81 ms/t |
| frames >= 66 ms | 1 915 | 169 (8.8 %) | every atomic makes a slow frame; they hold 24.8 of 172.3 s (14.4 %) of slow-frame time |
| iterations 66-100 ms | 802 | 16 | |
| iterations 100-250 ms | 353 | 147 (42 %) | gc avg 73 ms in them |
| iterations >= 250 ms | 16 | 8 | mostly the load / first minute |
| Lua updates >= 100 ms | 152 | 48 | the atomic lands in the Lua update or the idle GC |

Where the atomic lands: the GC iterations average idle GC 34 ms and Lua update 86 ms with 71.5 ms of atomic, so about
half of the atomic time runs in the idle GC (gc_floor_ms=2 moves it between the updates) and the rest inside the Lua
update (an allocation-driven step). (Averages over all 171 GC iterations, 2 of them during the load.)

The other big spikes: 214 iterations >= 100 ms have no atomic; they are Lua-update spikes (avg 115 ms of Lua, 13 ms of
messages) - plain game Lua (AI, events, restock waves), items 26 / 23.

## Answer

- GC atomic() is **~40 % of the visible hitches** (iterations >= 100 ms) and ~9 % of the 66-100 ms slow frames.
- As throughput it is small: 0.81 ms/t of the atomic + 2.5 ms/t idle GC steps; removing the atomic from the game thread
  entirely is worth ~+1.3 % t/s at most.
- So item 21 is a **smoothness** project (a ~72 ms hitch every ~5.5 s at 200 / 4x), not a speed project. Its target is
  the atomic step: known from the 11-17 census (docs\roadmap.md, docs\lua_generational_gc.md) to be the walk over every
  userdata (1.6-1.8 M on the server, 61-65 % garbage per cycle: luaC_separateudata) plus marktmu() of the dead ones
  with __gc (15.8 % of GC time), registry re-traversal (cards) and weak tables. The generational collector (archived)
  made pauses worse; an incremental / threaded separation of finalizable userdata is the lever.
- Next for item 21: a design note (separate the userdata walk from atomic(): either an incremental "separate" phase
  after the mark that keeps 5.1's finalizer order and weak-table semantics, or a worker-thread scan of the udata list
  with the game thread only applying the result), then a prototype on an experimental branch with the same atomic()
  counters, the luarun suite on both DLLs, and this run as the reference.
