# The rename shperf -> stonehearth_expanded (beta 3; prepared 2026-11-23, redone on main 2026-11-26)

## What migrates from a beta 1 or beta 2 install (exact list, from their code: beta1-candidate d089cd5, beta 2 = main b78a14b)

Both betas use the old names. The beta 3 launcher's UPDATE does all of this in one go (Steam closed if "Set it for me"
was used); nothing else of beta 1 or beta 2 carries an old name.

**Folders and files in the game folder**
- `<game>\shperf\` -> `<game>\stonehearth_expanded\` (moved as a whole): install.json (+ .bak), preinstall_paths.txt,
  launcher.ini (launcher settings, the chosen save-backups folder), steam_launch_option.json ("Set it for me" record),
  last_run.json / session.json / names.txt (bug report records), backup\ (the stock files), smods\original +
  smods\patched, payload\, logs\, launcher.log, the launcher (StonehearthExpanded.exe, .config; the beta 1 / 2 starter
  shexp_start.exe is removed by beta 3's Install, as without the rename), and the support kill switch `hook_off` if
  someone made one (beta 3's Lua DLL looks for `<game>\stonehearth_expanded\hook_off`).
- `x64\shperf\` -> removed after the new `x64\stonehearth_expanded\` is in; carried over first: `features.user.ini`
  (the player's switch changes) and `DISABLE` (the kill switch). Everything else in it was ours (shperf_hook.dll,
  features.ini, uihost\ and what ShUiHost wrote).
- `shperf_cache\mod_hashes.tsv` -> removed (the hook rebuilds it as `stonehearth_expanded_cache\mod_hashes.tsv`); the
  folder goes when empty.
- Outside the game folder: Steam's launch option `"<game>\shperf\StonehearthExpanded.exe" %command%` ->
  `"<game>\stonehearth_expanded\StonehearthExpanded.exe" %command%` (the record of what was there before beta 1's
  Set stays, so Remove / Uninstall still restore it); the desktop shortcut "Stonehearth Expanded" -> the moved launcher.
- Not migrated, left as they are: save-keep leftovers after a crash (`saved_games\<id>_shperf_prev*`,
  `<id>_shperf_incomplete_*`: saves are never touched automatically), the save backups (zips outside the game folder).

**user_settings.json keys** (`"shperf..."` -> `"stonehearth_expanded..."`; values and every other key untouched; a key
whose new name already exists is left; the file from before: `stonehearth_expanded\backup\user_settings.before_rename.json`)
- section `shperf` -> `stonehearth_expanded_options`: `ui_host`, `ui_gpu_raster`, `discord_presence`, `discord_join`
- `shperf_gfx` -> `stonehearth_expanded_gfx`: `render_scale`, `fps_limit`, `particles`, `ao_quality`, `anim_mode`,
  `vsync_managed`
- `shperf_launcher_warning` -> `stonehearth_expanded_launcher_warning` (the pop-up's "Don't show again")
- `mods.stonehearth.shperf_<name>` -> `mods.stonehearth.stonehearth_expanded_<name>`, for these names: the Settings
  page's `net_compression`; the server switches `ai_destroyed_task_group`, `backpack_unload_wait`,
  `best_item_consistent`, `building_cost_cache`, `building_leftovers`, `calorie_hourly_ace`, `celebration_music`,
  `cistern_roof_recheck`, `click_guard`, `combat_music_hold`, `consumable_use_once`, `drink_sated_at_max`,
  `drop_all_once`, `dynasty_gong`, `event_menu_music`, `fabricate_failsafe_wait`, `fast_material`,
  `field_growth_refresh`, `follow_attack_order`, `food_choice_memory`, `food_quality_first`, `graze_needs_feed`,
  `harvest_filter_memo`, `heal_effect_stop`, `level_cap_on_big_xp`, `level_cap_repair`, `miner_near_ladder`,
  `nearby_search_early_finish`, `path_points_reuse`, `place_on_structure_recheck`, `rabbit_chop_length`,
  `restock_full_backpack`, `restock_probe`, `restock_probe_sample`, `restock_shared_cache`, `restock_sync_search`,
  `restock_uncover`, `restock_wake_on_space`, `restock_watchdog_quiet`, `restock_watchdog_spread`,
  `restock_zombie_cleanup`, `skip_full_chunks`, `speed_scaled_waits`, `stale_target_drop_ace`, `storage_dead_entries`,
  `storage_lease_wake`, `storage_owner_change`, `storage_rating_free`, `swimming_target_skip`, `template_picture_fix`,
  `tpl_default_nocache`, `tpl_save_refresh`, `vision_fix`, `water_merge_level`; the UI switches `trace_remove_pending`,
  `trace_replay_once`, `appeal_seen_on_open`, `appeal_tab_click_once`, `bulletin_dialog_prune`,
  `component_panel_traces`, `interaction_picker_once`, `mods_list_fresh`, `roster_row_destroyed`, `save_list_hidden`,
  `start_menu_animation_once`, `stockpile_window_teardown`; and the unread old `memory_mode`.
  New in beta 2 (b78a14b), the same way: the server switches `catalog_lazy_materials`, `craft_order_self_list`,
  `crafter_info_no_population`, `damage_received_target`, `drop_off_delivery_gone`, `egg_hunt_duration`,
  `egg_hunt_nil_spot`, `faction_destroyed_combat`, `feed_quality_key`, `healing_tracker_per_item`,
  `hotkeys_start_retry`, `hunt_toggle`, `is_material_guard`, `material_list_share`, `party_destroy_patrol`,
  `pet_activate_not_iconic`, `promotion_tree_no_date`, `quest_storage_bulletin_gone`, `settlement_biome_trace`,
  `shepherd_promote_once`, `tentacle_trap_require`, `tutorial_highlight_unbind`, `universal_storage_transfer_typo`,
  `water_rain_evaporate`; the UI switches `cost_list_hidden`, `save_view_unbind`, `task_manager_chart_paragraphs`.
  (New on main for beta 3, so never in an old install: `appeal_missing_items`, `cleric_heal_unstick`,
  `task_manager_details_clear`, `trace_nested_cascade`; they are written under the new names from the start.)
- mod sections `mods.shperf_bugfix`, `mods.shperf_aifix`, `mods.shperf_buildfix`, `mods.shperf_tracefix`,
  `mods.shperf_markers` -> `mods.stonehearth_expanded_<same>` (their keys keep their names: e.g.
  `mods.stonehearth_expanded_bugfix.speed_cap`, the Settings page's "Speed limit by town size" since beta 3,
  `mods.stonehearth_expanded_buildfix.ladder_keep`), and the same section
  names under `logging` if log levels were set
- any other `shperf*` key the same way (the rule is by name, not by this list)

**Saved games** (moved when the save loads; the stock game ignores the old fields, so old saves load either way)
- datastore `stonehearth._sv.shperf_buildfix` (trapped-ladder rescues, a plain datastore without a controller) ->
  `stonehearth._sv.stonehearth_expanded_buildfix`
- field `shperf_give_up_at` of a departing raider's raid_timeout_observer -> `stonehearth_expanded_give_up_at` (its
  deadline is kept)
- field `shperf_speed_cap` of the game_speed service (session only) -> cleared
- no controller, component, entity alias or manifest alias was ever saved under a shperf name

## The rename

"shperf" was the project's early working name. The user asked for every place that still said it ("I see there are
still some things named shperf_hook it really should be stonehearth_expanded") to say stonehearth_expanded, and said
"Yes" to this name table on 2026-11-23.

| What | Beta 1 | Beta 2 |
|---|---|---|
| hook DLL | `x64\shperf\shperf_hook.dll` | `x64\stonehearth_expanded\stonehearth_expanded.dll` |
| install folder (record, backups, patched smods, payload, logs, launcher) | `<game>\shperf\` | `<game>\stonehearth_expanded\` |
| the hook's mod hash cache | `<game>\shperf_cache\` | `<game>\stonehearth_expanded_cache\` |
| UI route the hook answers | `/stonehearth/ui/shperf_hook_only/...` | `/stonehearth/ui/stonehearth_expanded_hook/...` (the old one still answered in beta 2) |
| smod entries | `stonehearth/shperf/`, `stonehearth/ui/shperf/`, `.../shaders/shperf/`, `materials/shperf_post.material.json` | `.../stonehearth_expanded/`, `stonehearth_expanded_post.material.json` |
| Lua modules, log prefixes, dev mods | `shperf_bugfix`, `shperf_aifix`, `shperf_buildfix`, `shperf_tracefix`, `shperf_markers`, `shperf_settings`, ... | `stonehearth_expanded_bugfix`, ... |
| user_settings.json | `"shperf": {ui_host...}`, `shperf_gfx`, `mods.stonehearth.shperf_<fix>`, `mods.shperf_bugfix.<guard>`, `shperf_launcher_warning` | `"stonehearth_expanded_options": {...}`, `stonehearth_expanded_gfx`, `mods.stonehearth.stonehearth_expanded_<fix>`, `mods.stonehearth_expanded_bugfix.<guard>`, ... |
| saved game data | `stonehearth._sv.shperf_buildfix`, a raider's `_sv.shperf_give_up_at`, `_sv.shperf_speed_cap` | `stonehearth_expanded_...` |
| save-keep folder suffixes | `<id>_shperf_prev`, `<id>_shperf_incomplete_<time>` | `<id>_stonehearth_expanded_prev`, `<id>_stonehearth_expanded_incomplete_<time>` |
| environment variables, C macros | `SHPERF_*` | `SHEXP_*` (as the existing `SHEXP_TEST_*`) |
| camel-case code names (JS, C++, CSS ids, shader targets) | `shperfLauncherLink`, `ShperfFwd`, `SHPerfSettings` | `shexpLauncherLink`, `ShExpFwd`, `ShExpSettings` |

The settings section is `stonehearth_expanded_options`, not plain `stonehearth_expanded`: the Workshop pop-up mod is
already called `stonehearth_expanded` (so a `mods.stonehearth_expanded` section can exist), and the hook finds its
section by a text search of user_settings.json.

## Beta 1 and beta 2 installs (the testers)

- **Launcher.** A beta 1 or beta 2 install is read as it is (`Manager.OldLayout`): the window says "Stonehearth Expanded
  1.0.0-beta1 (or -beta2) is installed. Press Update ..." and its main button is **UPDATE** (PLAY and Repair say the same).
  Update, after every check and with the install marked pending:
  1. renames `<game>\shperf` to `<game>\stonehearth_expanded` in one move (a still-open beta 1 launcher window holds
     its exe: the message says to close it);
  2. gives the fingerprint cache keys the new folder name;
  3. points Steam's launch option from "Set it for me" at the moved launcher, keeping the record of what was there
     before beta 1 set it (Steam must be closed: Update asks first, as Set it for me does);
  4. re-points the desktop shortcut if it started the old launcher;
  5. renames beta 1's user_settings.json keys (text only, byte for byte otherwise; a key whose new name is already
     there is left; the file from before is kept as `stonehearth_expanded\backup\user_settings.before_rename.json`,
     which the uninstall removes);
  6. installs the new payload, keeps `features.user.ini` and `DISABLE` from `x64\shperf`, then removes
     `x64\shperf` and `shperf_cache`.
  A run killed after the move is finished by the next Update (the install is pending, PLAY refuses until then).
  Uninstall knows both layouts: on a beta 1 install it renames first, then removes everything (byte for byte back to
  the game as it was, Steam's launch option put back from beta 1's record). Code: `launcher\src\OldNames.cs`,
  `Manager.MoveOldLayout` / `FixOldReferences` / `RemoveOldHookDir`, `SteamConfig.Repoint`.
- **Old saves load.** The stock game ignores the old fields; ours move them on first use:
  `stonehearth._sv.shperf_buildfix` (trapped-ladder rescues) becomes `stonehearth_expanded_buildfix`, a raider's
  `shperf_give_up_at` deadline is read and moved, the session-only `shperf_speed_cap` field is cleared. No controller,
  component or alias was ever saved under a shperf name (checked: no `create_controller` / `add_component` /
  manifest alias with it). Save-keep leftovers of beta 1 (`_shperf_prev` folders after a crash) stay as they are; the
  hook never deleted leftovers and still does not.
- **Old route.** The hook translates `/stonehearth/ui/shperf_hook_only/<x>` to the new route before matching (one log
  line the first time), so a beta 1 page (the Workshop pop-up script) still gets its answers. Remove in beta 3.
- **Old keys in the hook.** Its three text searches of user_settings.json (`ui_host` section, graphics options,
  multiplayer compression) fall back to beta 1's key when the new one is missing. Remove in beta 3.
- Environment variables have no fallback (only benchmarks and tests set them).

## Path length

The deepest path under the game folder is now 148 characters
(`stonehearth_expanded\payload.shexp_new\smod\stonehearth\ui\game\bulletin\...\promote_bulletin_dialog.less.shdiff`,
during an update), 14 more than in beta 1. With Windows' 260-character limit the game folder may be up to 110
characters long (was 124). Steam's default `C:\Program Files (x86)\Steam\steamapps\common\Stonehearth` is 58. Tests
need a short work folder (C:\Dev\x: the session scratchpad path is too long).

## Running it (beta 3 freeze)

1. A fresh worktree / branch from the final main; `git cherry-pick rename-beta3-script` (that branch is one commit on
   main 36b65e6: the script and `tools\rename_compat.patch`, nothing else).
2. `powershell -File tools\rename_shperf.ps1 -Commit` -> two commits: the mechanical pass, then the compatibility code
   (`git apply --3way`), then `-Check` (exit 0 = nothing left). It refuses a checkout with uncommitted changes. If the
   patch conflicts (main changed the same lines), it names the files and stops: resolve them, `git add`, commit, run
   `-Check`.
3. Builds: native\build.cmd (`stonehearth_expanded.dll`, `stonehearth_expanded_inject.exe`), launcher\build.cmd,
   ShUiHost (its status route changed name), the smods rebaked, and **native\lua51\build_lua.cmd + commit
   native\lua51\build\lua-5.1.5.dll**: the DLL is tracked and its hook loader names the folders (UTF-16
   `%s\shperf\shperf_hook.dll`, `%s\shperf\hook_off` before the rename); the script lists it under "REBUILD AND COMMIT"
   and never edits a binary, and tools\make_release.ps1 refuses a Lua DLL older than its source. Not rebuilt, the
   shipped Lua DLL would look for the old folder, and every start (PLAY too: no injection since beta 3) would run
   without the hook.
4. Offline checks as below; the Lua regression with its paths renamed:
   `sed -e 's/shperf_hook_only/stonehearth_expanded_hook/g; s/shperf_hook/stonehearth_expanded/g; s/SHPERF/SHEXP/g; s/shperf/stonehearth_expanded/g' aoc_fixes_regress.sh > aoc_fixes_regress_renamed.sh`
   (run it on DLL copies, not on the dev copy's x64 DLLs).
5. Once, after the merge: `tools\rename_shperf.ps1 -DevCopy C:\Dev\Stonehearth` (below), then rebuild native\build and
   install the new Lua DLL in the dev copy before any dev run (a stale native\build would test nothing new).

Rehearsed on main 36b65e6 (2026-11-26): the run gives exactly the tree that passed the checks below; on a simulated
later main (a new `shperf_*` switch, an edit next to a compat hunk in Manager.cs) the three-way step applied cleanly and
the new switch was renamed.

## For the other chats (repeatable rename)

- `tools\rename_shperf.ps1` does the mechanical part (on main 36b65e6: 465 files, 5937 lines, 51 paths) and can be run
  again after merging a branch that still says shperf: it only touches text that says shperf, never a line tagged
  `old-name-ok`, and regenerates the `.shdiff` files. `-Check` lists what is left (exit 1 if anything).
- Lines that must keep an old name (the compatibility code above, tests of it) carry `old-name-ok`; `OldNames.cs`,
  `beta1_upgrade_test.ps1`, this note and the script itself are skipped as whole files. Run `-Check` before sending.
- `tools\rename_shperf.ps1 -DevCopy C:\Dev\Stonehearth` (coordinator, once, after the merge): renames the dev
  copy's tool folders (`shperf_smods`, `shperf_openssl`, `shperf_segheap`, `shperf_parked_mods`, `shperf_cache`),
  leaves junctions under the old names for branches that are not renamed yet (`-NoLinks`: none) and renames
  user_settings.json's keys (the file from before: `user_settings.json.before_rename`). Refuses a Steam library.
- Dev mods keep working but load after ACE now (`stonehearth_expanded_*` sorts after `stonehearth_ace`; `shperf_*`
  sorted before). Players never get them (baked into stonehearth.smod).
- Bench / test scripts read the renamed log prefixes (`[stonehearth_expanded_bugfix]` ...); runs from before the
  rename keep the old ones. `beta_verify_report.ps1` reads its pre-rename baseline run (`-Baseline 20261122_123857`)
  under the new names, so its NEW marks still mean new.
- The dev probe mods' controllers (`shperf_devfixprobe:probe_arc`, `shperf_forumprobe:probe_arc` / `probe_node`) get the
  new mod names: an old DEV save made with a probe enabled no longer finds them. Players never have these mods.
- No remote call, event or controller of the shipped code uses the old name (checked on main 074def9), so the rename
  changes nothing between the game's client and server or between players.

## Checks (2026-11-26, on main 36b65e6: the rehearsal run)

- launcher `offline_test.ps1`: 297 of 297 (one needs a ShUiHost build in native\build\uihost: the injection check);
  `beta1_upgrade_test.ps1` from a real beta 2 install (dev build of b78a14b, `-OldVersion 1.0.0-beta2`) and from a
  real beta 1 install: 35 of 35 each.
- native: hookload 29, hashgate 12 cases, heap_kind (NT + segment), window_icon 19, net_zlib (+ mutants), save_keep (+
  mutants), base_hash 51, session 111, open_url 762, names 70, discord 148, gfx_transform ALL OK.
- Lua regression (aoc_fixes_regress, 105 tests, renamed paths) on our Lua build and the original DLL (copies), with ACE
  0.9.6.21b and 0.9.6.22: output identical to main's (names aside).
- `make_smod_diffs -Check` (29), `make_expanded_locale -Check`, `check_manifests`, `shexp_payload --check-features`,
  `check_no_injection`, `rename_shperf.ps1 -Check` (0 left).

## Checks (2026-11-23, branch rename-expanded, on main 61ee697)

- launcher `offline_test.ps1`: 283 of 283; `beta1_upgrade_test.ps1` (an install by the real beta 1 launcher, then
  update / uninstall from beta 1 / an update killed after the move): 35 of 35.
- native: net_zlib (191 + 7 mutants), base_hash 51, save_keep 2113 + 8 mutants, session 762, open_url 70, names,
  discord 77, gfx_transform ALL OK.
- Lua regression (aoc_fixes_regress, renamed paths): 97 tests on our Lua build and the original DLL, output identical
  to main's (names aside); new beta 1 save cases buildfix_bake_test F and raider_give_up_test C4 PASS on both.
- `make_smod_diffs -Check`, `make_expanded_locale -Check`, `check_manifests`, `shexp_payload --check-features`,
  `make_public_tree -ReportOnly` (0 FAILURES).
