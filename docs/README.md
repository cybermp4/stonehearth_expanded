# Docs index

Start with [ARCHITECTURE.md](../ARCHITECTURE.md) for how the parts fit together. This folder holds the working notes
behind each change: what was measured, what was found in the engine, and why a fix looks the way it does.

Each document is one of three kinds:

- **Design**: how something works or is built. Kept up to date when the code changes.
- **Finding**: an investigation or measurement on a given date. Read it as a record; later work may have changed the
  numbers.
- **Release**: checklists and notes for one release.

Notes often mention engine functions by address (`0x77B4B0`) and other internal notes (`roadmap.md`, `re_*.md`) that
are not published.

Folder names: until 2026-12-03 the native parts were in `native/` (the hook's code in `native/hook/`). The notes now
use the new paths (`hook/src/`, `hook/lua51/`, `hook/uihost/`, `hook/test/`); older commits and branch names still
show the old ones. The project's earlier name was "shperf" (`shperf_*` files and switches).

## Engine: where the time goes

| Doc | Kind | About |
|---|---|---|
| [server_phases.md](server_phases.md) | Design | the server loop's phases (physics, trace firing, timers) and the fixes in each |
| [perf_astar_findings.md](perf_astar_findings.md) | Finding | pathfinding (A*) load: where the server time goes |
| [wasted_searches.md](wasted_searches.md) | Finding | A* searches whose result is thrown away |
| [astar_booking.md](astar_booking.md), [astar_cancel_probe.md](astar_cancel_probe.md) | Finding | who books and cancels A* work |
| [multithreading_design.md](multithreading_design.md) | Design | running pathfinding on worker threads |
| [spatial_cache_filler.md](spatial_cache_filler.md) | Finding | the engine's spatial cache jobs |
| [ipf_cost.md](ipf_cost.md) | Finding | item finding cost ("ipf" in the perf bar) |
| [ai_cost.md](ai_cost.md), [ai_churn.md](ai_churn.md) | Finding | where the AI's server time goes; re-think churn |
| [cpu_candidates.md](cpu_candidates.md), [native_engine_review.md](native_engine_review.md) | Finding | lists of CPU candidates from profiles and reading |
| [net_stream.md](net_stream.md) | Finding | how the host sends data to clients |
| [client_perf_a9_a11.md](client_perf_a9_a11.md) | Finding | client thread: animation and terrain re-mesh |
| [scaling_study.md](scaling_study.md), [scaling_s4_405_4x.md](scaling_s4_405_4x.md) | Finding | how the game scales with town size |

## Engine: fixes and caches

| Doc | Kind | About |
|---|---|---|
| [resource_cache.md](resource_cache.md) | Design | the resource manager lookup cache |
| [wsr_memo.md](wsr_memo.md) | Design | memo of an entity's region in world space |
| [luabind_dispatch.md](luabind_dispatch.md) | Finding | luabind call dispatch: cost and cache verdict |
| [lua_native_ports.md](lua_native_ports.md) | Finding | hot Lua moved to C++: why it did not pay |
| [clock_wrap.md](clock_wrap.md) | Design | the 32-bit clock wrap fix |
| [base_hash_same.md](base_hash_same.md) | Design | stock and patched base packages count as the same mod |
| [session_file.md](session_file.md) | Design | session.json for the launcher's crash check |
| [speed_cap.md](speed_cap.md) | Design | game speed limit by town size |
| [graphics_options.md](graphics_options.md), [lights_and_gpu_animation.md](lights_and_gpu_animation.md) | Design | graphics options |

## Memory

| Doc | Kind | About |
|---|---|---|
| [engine_leaks.md](engine_leaks.md) | Finding | the engine's memory leaks |
| [memory_section.md](memory_section.md) | Finding | the memory work log |
| [memory_mode.md](memory_mode.md) | Finding | a "Normal / More for speed" memory option, removed 2026-11-22 (kept for the record) |
| [path_vector_leak.md](path_vector_leak.md) | Finding | leaked follow-path movers |
| [material_memory.md](material_memory.md) | Finding | material tag lists |
| [lua_heap_census.md](lua_heap_census.md) | Finding | Lua heap growth: what the census shows |
| [lua_generational_gc.md](lua_generational_gc.md) | Design | a generational GC for Lua 5.1 (archived) |
| [trace_router_fix_spec.md](trace_router_fix_spec.md), [ui_event_queue_fix_spec.md](ui_event_queue_fix_spec.md) | Design | UI data leak fixes |
| [ui_leak.md](ui_leak.md) | Finding | UI memory leak and lag: root cause |

## Loading and saving

| Doc | Kind | About |
|---|---|---|
| [load_time.md](load_time.md) | Finding | where a save's load time goes, and the fixes |
| [save_time.md](save_time.md) | Finding | where a save's time goes, background saving |
| [save_overwrite_design.md](save_overwrite_design.md) | Design | keeping the old autosave until the new one is complete |

## Interface (UI host, Modern / Classic)

| Doc | Kind | About |
|---|---|---|
| [ui_host.md](ui_host.md) | Design | ShUiHost: the Chromium 156 interface process |
| [ui_host_engine_side.md](ui_host_engine_side.md) | Design | how the engine drives its browser |
| [cef_upgrade_plan.md](cef_upgrade_plan.md) | Design | the plan for the browser upgrade |
| [ui_startup_race.md](ui_startup_race.md) | Finding | start-up and load races: black screen, stuck logo |
| [ui_stuck_bug.md](ui_stuck_bug.md) | Finding | "UI never loads after loading a save" |
| [ui_render_profile.md](ui_render_profile.md) | Finding | the interface's rendering cost |
| [world_markers.md](world_markers.md) | Design | the "needs materials" marker |
| [cost_list_hidden.md](cost_list_hidden.md) | Design | the build menu cost list while closed |
| [translation.md](translation.md) | Design | translating our own texts |

## Gameplay and script fixes

| Doc | Kind | About |
|---|---|---|
| [stock_bug_guards.md](stock_bug_guards.md) | Finding | base-game script errors that stop actions |
| [dev_comment_bugs.md](dev_comment_bugs.md), [dev_comment_fix_plan.md](dev_comment_fix_plan.md) | Finding | bugs the original developers noted in comments |
| [builders_idle.md](builders_idle.md), [build_site_items.md](build_site_items.md) | Finding | idle builders; items dropped on build sites |
| [chase_and_orders.md](chase_and_orders.md), [stale_combat_target.md](stale_combat_target.md), [archer_stutter.md](archer_stutter.md) | Finding | combat: chases, attack orders, stale targets |
| [hunger_combat.md](hunger_combat.md) | Finding | "starving" with food in stock, ranged units |
| [food_choice.md](food_choice.md) | Finding | which food hearthlings eat |
| [level_cap_bug.md](level_cap_bug.md) | Finding | units levelled past their job's cap |
| [cleric_heal_stuck.md](cleric_heal_stuck.md) | Finding | cleric stuck healing |
| [animal_despawn.md](animal_despawn.md) | Design | leftover animals despawn |
| [working_for_items.md](working_for_items.md) | Finding | item ownership in multiplayer |

## Stonehearth ACE

| Doc | Kind | About |
|---|---|---|
| [ace_separation.md](ace_separation.md) | Design | why every ACE fix lives in its own mod |
| [ace_0.9.6.22_audit.md](ace_0.9.6.22_audit.md), [ace_0.9.6.22_span_audit.txt](ace_0.9.6.22_span_audit.txt) | Finding | what ACE 0.9.6.22 changed for our fixes |
| [ace_leaks.md](ace_leaks.md) | Finding | ACE memory growth and error paths |
| [ace_building_cost.md](ace_building_cost.md) | Finding | ACE building cost checks |
| [ace_discord_0.9.6.22/](ace_discord_0.9.6.22/) | Release | our fix report for the ACE developers |

## Distribution, launcher and releases

| Doc | Kind | About |
|---|---|---|
| [distribution_architecture.md](distribution_architecture.md) | Design | how the game starts with Expanded, without injection |
| [smod_payload.md](smod_payload.md) | Design | how our changes to the game's archives ship as line diffs |
| [openssl_update.md](openssl_update.md) | Design | the game's OpenSSL update |
| [rename_stonehearth_expanded.md](rename_stonehearth_expanded.md) | Release | the rename from the project's old name |
| [discord_join_test.md](discord_join_test.md) | Release | the two-player Join test |
| [launcher_vanilla_crash.md](launcher_vanilla_crash.md) | Finding | a crash in the clean-install test |
| [beta_readiness.md](beta_readiness.md), [beta1_verification.md](beta1_verification.md), [beta2_feedback.md](beta2_feedback.md), [beta3_other_fixes.md](beta3_other_fixes.md) | Release | beta checklists, results and feedback |
| [public_release_drafts/](public_release_drafts/) | Release | early drafts of the public README |
