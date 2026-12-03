# UI memory leak / lag: root cause (2026-11-16)

## Measurement (run `runs\20261116_120319`, 105+ hearthling benchmark save, idle colony, json_fix on)
- `tools\ui_leak_hunt.ps1`: one persistent DevTools connection with Chrome 54's **sampling heap profiler** (32 KB interval), GC before stop -> only allocations still ALIVE after 10 min.
- Renderer private memory 699 -> ~1,200 MB in the first 2 min, then flat (~1.2 GB) for 8 min; DOM ~28.1k and Ember views 229 flat. (Game process 6.0 -> 6.7 GB in the same 10 min = separate main-process issue.)
- Retained JS allocations (sampled): **204.7 MB**, of which jQuery `n.Callbacks` 86 MB + jQuery internals 27 MB + `Deferred` 10.7 MB ≈ **124 MB of promise/listener objects**; Ember objects/observers most of the rest.
- Inclusive chain: `radiant/js/radiant/object.js` event poll (178/184/209, `foward_fn`) -> trace update -> **`radiant/js/radiant/trace.js` `_expand_uri` (105) -> progress callback (115, 150 MB) -> `_expand_object_properties` (147, 153 MB) -> (170, 102 MB)**.
- User: severe lag appeared while spawning many hearthlings through a mod UI (creative_mode); an idle colony feels fine.

## Root cause [CONFIRMED by code + profile]
`radiant.smod` `radiant/js/radiant/trace.js`, `RadiantTrace._expand_uri`:
- each traced URI's progress callback re-expands the whole object on EVERY update (`_expand_object`, line 120), installing fresh child traces for nested URIs, then destroys the *previous* child traces (130-133);
- but destroying a child trace (`t.destroy()`, the plain radiant trace from object.js) does **not** destroy the grandchild traces that the child's own progress callback created (its `previousTraces`) — `_expand_uri` has no destroy hook for its children, and every trace stays registered in `self._traces` (143) until the top-level RadiantTrace is destroyed;
- => every update of a parent orphans a whole layer of still-active traces that keep receiving server updates, re-expanding, allocating Ember objects + jQuery Deferreds/Callbacks, and burning UI CPU for UI that no longer exists. Grows with update frequency x nesting depth -> explodes when many citizens change at once (spawning), slow growth when idle.

## Fix (proposed, ~10 lines, UI-library level -> helps vanilla, ACE, all mods, and any future UI engine)
In `_expand_uri`: give each created trace a cascading destroy — destroy its current `previousTraces` (recursively via their own cascading destroy), remove them from `self._traces`, set a `destroyed` flag, and ignore progress callbacks after destroy. Optionally destroy replaced Ember objects in `_expand_object_properties` like `_expand_array_properties` already does.
Delivery options: (a) a tiny mod that overrides `radiant/js/radiant/trace.js` (same mechanism ACE uses for stonehearth UI files), (b) upstream to ACE/AOC dev, (c) engine-side serving of the patched file by our hook.
Verification plan: spawn-50 stress test (user spawns via creative_mode) with and without the fix: renderer memory, retained-allocation profile, UI frame rate / main-thread stalls.

## Verification: spawn-50 test (2026-11-16) [CONFIRMED]
Same benchmark save (105+ hearthlings, ACE), json_fix on, `tools\ui_leak_hunt.ps1` (UI probe: rAF frame rate, 50 ms-interval lateness = main-thread stalls, `radiant._tracerMap` tracers + listeners). User spawned ~50 hearthlings via creative_mode ~2 min into each session.

| | Session 1: no fix (`runs\20261116_123220`) | Session 2: trace.js fix (`runs\20261116_124402`) |
|---|---|---|
| trace listeners idle -> peak | 4,349 -> **48,496** (tracers 2,396 -> 3,406) | 4,118 -> **6,143** (tracers 2,401 -> 3,419), flat afterwards |
| idle listener drift | +1,800 in 1.5 min without spawning | +4 in 1.5 min |
| UI fps during/after spawn | 14.7 -> 5.3 -> **0.3** | min 22.2, back to 30 within 60 s |
| main-thread stall | up to 828 ms per second, single freeze **21.5 s** | peak 463 ms/s for one sample, then 20-40 ms/s; worst freeze 0.43 s |
| outcome | **renderer killed by out-of-memory 2 min after the spawn** (WER 12:40:34: Stonehearth.exe pid = renderer, exception **0xE0000008** = Chromium OOM; dump `renderer_crash_19972.dmp`) at 1.95 GB | survived 12 min; renderer 0.7 -> 1.7 GB |

CORRECTION (same day): the game window closing 17 s after the renderer death ("window closed. exiting process" 12:40:51) was done by OUR tooling, not the engine: ui_leak_hunt.ps1 failed when the renderer vanished, the bench job was torn down and bench_run's `finally { Close-Game }` sent CloseMainWindow. The server was still ticking until then. What the game does on its own after its UI process dies (blank/frozen UI vs exit) is NOT verified yet. Session 3 (`runs\20261116_130315`) "crash" = same tooling path (DevTools connection lost after an unmatched CDP error reply -> script exited -> Close-Game); no WER event, no dump.

=> The orphan-trace explosion is the cause of the "spawn many hearthlings -> UI freezes -> UI process dies of out-of-memory" failure; the fix removes it.
Still open: renderer private memory keeps rising after the spawn (~35 MB/min, 1.4 -> 1.7 GB in 8 min) and the retained JS profile is still ~200 MB (jQuery Callbacks 62 MB, parseJSON 28 MB, still mostly under `_expand_uri` progress -> `_expand_object_properties`). Unknown yet whether that is live UI state or a second, slower leak -> session 3 measures JS heap after forced GC over time.
Delivery: `mods\stonehearth_expanded_uifix` (dev override mod, deployed in the dev copy); for ACE/AOC: `patches\radiant_trace_leak_fix.txt`.
