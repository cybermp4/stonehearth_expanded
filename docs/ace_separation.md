# ACE changes only in stonehearth_expanded_acefix (user rule 2026-11-19)

User: "ACE bugs should genuinely be on a separate mod so the entire thing can be disabled." Every ACE-specific change of
ours lives in `mods\stonehearth_expanded_acefix` (a deployed mod, never baked); disabling it leaves no ACE change active. Checked
against the ACE the game actually loads: workshop 1577375188 `stonehearth_ace.smod` (0.9.6.21b; its monkey-patch map in
`stonehearth_ace_server.lua` and its manifest overrides). The unpacked `C:\Dev\Stonehearth\mods\stonehearth_ace` is an
older copy and was not used for this.

## Moved / changed (2026-11-19)
| what | before | now |
|---|---|---|
| `skip_full_chunks` (ACE fabricate action; gameplay, opt-in) | stonehearth_expanded_buildfix (baked), into ACE via acefix's hook or its own copy of ACE's function | stonehearth_expanded_acefix PATCH 7; switch `mods.stonehearth.stonehearth_expanded_skip_full_chunks = 1`; buildfix has no ACE code left |
| `building_cost_cache` (ACE ace_building.lua) | - | stonehearth_expanded_acefix PATCH 6 (switch, off by default) |
| door_frc coupling | the hook's door_frc=1 ran under ACE whether or not acefix's shepherd_door_refresh was there | acefix sets `stonehearth_expanded_acefix.door_refresh_active`; aifix `door_frc_guard` keeps door caches vanilla when ACE is loaded without it |

## door_frc both ways
The hook (`door_frc=1`, `stonehearth_expanded.cpp hk_frc_set_fn`) clears INVALIDATE_ON_MOVE on filter result caches whose
description contains `door movement_guard_shape frc`. Exact for the stock door filter (player ids only). ACE's door filter
also reads a pasture animal's `shepherded:get_following()`, which acefix's `shepherd_door_refresh` (PATCH 1 part 2)
refreshes. Picked: **a stock-side Lua guard, no hook change.** `stonehearth_expanded_aifix` (baked) wraps the stock
`AiService:create_filter_result_cache` (ai_service.lua:645-702, span-checked; ACE does not replace it): when a door cache
is created while ACE is loaded and `stonehearth_expanded_acefix.door_refresh_active` is not set (acefix disabled, or its patch refused
after an ACE update), the description is changed to `door movement_guard_shape (vanilla flags: ...) frc`, which the hook
does not match, so the cache keeps stock flags. No ACE / ACE + acefix: description untouched (door_frc as before). The
guard changes nothing about ACE. Decided per cache at creation (doors create them when they activate, after every mod's
required_loaded). Log: `stonehearth_expanded_aifix: door_frc_guard: ...` once per decision. bench_run `-Vanilla` already sets
door_frc=0; `-NoAceFix` runs now get vanilla door caches automatically.
Optional hardening for the hook owner (not needed for the rule): a positive marker instead (hook patches only caches the
guard tagged), so a game package without our baked Lua could never get door_frc under ACE either.
Offline: `tools\luarun\tests\door_frc_guard_test.lua` (real stock function at its own lines, real aifix + acefix, the
hook's text match emulated): no ACE -> hook patches both door caches; ACE without acefix -> none; ACE + acefix -> both;
ACE + acefix with the shepherd patch refused -> none; guard off / moved stock function -> untouched; other caches never
touched; the stock function still shares one cache per filter_fn.

## Audit: everything else patches stock code only
| mod / file | what it replaces | ACE |
|---|---|---|
| stonehearth_expanded_buildfix (baked) | chunk_permits.lua (permit_reap), scaffolding.lua `_update_required_ladders` (ladder_keep), chunk.lua `_update_max_workers` (builder_cap); trapped_ladder replaces nothing (calls stock build_util / `stonehearth.build:request_ladder_to`) | ACE's `ace_chunk` only adds `get_owning_structure` / `get_owning_building`; ACE patches none of these functions (span checks would refuse if it did) |
| stonehearth_expanded_aifix (baked) | ipf_search.lua, ai_component.lua `_on_position_changed` / `set_entity_state_is_stale`, task_action.lua, ai_service.lua `create_filter_result_cache` (guard) | ACE's `ace_ai_component` patches other functions (`set_status_text_key`, `suspend_entity`, `continue_entity`); `ace_ai_service` does not touch the cache helper |
| stonehearth_expanded_tracefix (baked) | radiant entities.lua `trace_grid_location`, filtered_trace.lua | ACE's `ace_entities` does not replace them |
| stonehearth_expanded_uifix (dev mod) | overrides radiant/js/radiant/trace.js | ACE does not override it |
| baked smod patches (`patches\smod`) | radiant trace.js, stonehearth material.lua, building_client_service.lua (`_collect_default_templates`, `_on_clear_focus`, new `_stonehearth_expanded_refresh_saved_template`), building_vision_service.lua, stonehearth_server.lua, ui/root app.js + loading.html | ACE overrides none of these files; its `ace_building_client_service` patches other functions (`on_server_ready`, `_on_ui_mode_changed`, `build`, grid offset) |
| stonehearth_expanded_settings (UI, baked) | adds our own block to `App.SettingsView` (vanilla's or ACE's, whichever is defined) | not an ACE change (no ACE behaviour altered); our options only |
| stonehearth_expanded_buildprobe / stonehearth_expanded_pathprobe | diagnostics, wrap ACE / stock functions for logging | dev-only, never shipped or baked |

**Renamed 2026-11-21 (user, play-test note 23):** the ACE fix mod `stonehearth_expanded_acefix` is now `mods\stonehearth_expanded_ace` (namespace `stonehearth_expanded_ace`, shown as "Stonehearth Expanded ACE"; Lua global and log tag renamed the same way; its settings keys `mods.stonehearth.stonehearth_expanded_*` are unchanged). The dev mod `stonehearth_expanded_uifix` was removed: its only file was byte-identical to the trace.js baked into radiant.smod. Older docs below still use the old names.
