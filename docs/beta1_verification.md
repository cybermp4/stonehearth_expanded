# beta1 candidate verification (docs\beta_readiness.md C3 + C4)

State: **RUN 2026-11-22 22:09 - 2026-11-23 00:08, C3 PASS 3/3, C4 done.**
- Code: main 9558703 = `beta1-candidate` (58fa3d1) + doc-only commits, checked by the batch.
- Hook `version 1.0.0-beta1`.
- Released with `free - beta verify done`.
- Raw report: tools\beta_verify_report.ps1 on the seven run folders below.

## 1. What runs, and how

Seven bench_run runs of 15-min windows (~2 h with loading), from the main checkout:
| # | run | save | speed | build |
|---|---|---|---|---|
| 1 | c3_200_4x | 200 benchmark save (1794936607895) | 4x | ours |
| 2 | c3_100_1x | 100 benchmark save (1794936544755) | 1x | ours |
| 3 | c3_user_4x | COPY of the user's save 1794725303089 (1794999725303, or a fresh copy if the save changed) | 4x | ours |
| 4 | c4_ours_200_4x | 200 save | 4x | ours |
| 5 | c4_base_200_4x | 200 save | 4x | base game |
| 6 | c4_ours_100_1x | 100 save | 1x | ours |
| 7 | c4_base_100_1x | 100 save | 1x | base game |

- **Ours = what a player gets.**
  - Native switches: exactly `packaging\features.player.ini` at the candidate (every key through `bench_run -Set`).
  - Lua switches: `-Playtest`. Its explicit list equals the code defaults of every fix; checked 2026-11-22 20:15 for
    all 40 own-mod keys (buildfix / bugfix / aifix) and 47 ACE-side keys (expanded ACE Lua + UI, and the baked
    building / radiant fixes).
  - The segment-heap exe, the one the launcher gives players (`-SegmentHeap`). Each run's heap is checked:
    mem_heaps.tsv's first sample must be 1 heap on a round address.
  - `wsr_memo` / `rm_cache` stay 0, as in the player file.
- **How ours differs from the dev features.ini (`-Playtest` alone).** Only in the deliberate lines of
  features.player.ini: `sampler=0`, and the plain mode 1 of astar_edge_cache / astar_portal / astar_mod_memo /
  astar_heap instead of their verify mode 2.
- **Base game = `bench_run -Vanilla`.** The original Lua dll and smods, every fix off, the hook only measuring, on the
  STOCK exe.
- **The speed cap.** `speed_cap` (on by default) is turned off by bench_run in the 4x runs, so the speed asked for is
  the speed measured; its own log line says so. At 1x it runs as shipped.
- **Refusal on the wrong code.** The batch refuses (FAILED line) when main's HEAD differs from `beta1-candidate`
  outside docs\.
- **Checks during the batch.** A run whose bench_run writes no results row stops the batch, and so does a run on the
  wrong exe.

C3 pass, per run (tools\beta_verify_report.ps1):
- 0 script errors with one of our files (stonehearth_expanded_* / expanded ACE) on the stack.
- 0 asserts.
- No hook line REFUSED / stood down / OFF / FAILED.
- Every Lua fix that is on by default in the candidate's code logs that it ran.
  - "On by default": `config('k', true)` in our mods, `switch / opted_in('stonehearth_expanded_k', >= 1)` in expanded ACE.
  - These count as by design, not failures: a stock twin standing down because ACE replaces that code (the
    expanded-ACE patch does the fix), and speed_cap off in the 4x runs.
  - Default-on switches without any status line are listed for a read by hand. They are client-only fixes,
    sub-switches, or fixes that log only when they act.
- Tonight's fixes are listed with every distinct log line: save_keep_old, net_zlib_level, level_cap_on_big_xp,
  food_quality_first (the food quality tie-break), tracker_quality_loop, raid_count_after_load, storage_count_repair,
  lent_worker_items. A line is marked NEW when the noon safety run (20261122_123857) has no line like it.

C4 columns: ticks/s and real speed, ours vs base, frames > 66 ms, Lua updates >= 100 ms, private bytes at the end of
the window, and the exe each run had. Runs 1 + 4 and 2 + 6 are the same build on the same save, so they also show
run-to-run noise.

## 2. C3 results: PASS 3/3

| run | folder | t/s | frames > 66 ms | Lua upd >= 100 ms | asserts | script errors (ours) | AI CHECK failures | hook REFUSED / OFF / FAILED | Lua fixes: ran / off by design / stood down for ACE / PROBLEM | verdict |
|---|---|---|---|---|---|---|---|---|---|---|
| 200 save 4x | 20261122_220930 | 16.14 | 11.8 % | 161 | 0 | 0 (0) | 0 | 0 | 113 / 11 / 12 / 0 | PASS |
| 100 save 1x | 20261122_222602 | 19.48 | 1.3 % | 32 | 0 | 0 (0) | 0 | 0 | 114 / 10 / 12 / 0 | PASS |
| user save copy 4x (1794999725303, 34 citizens) | 20261122_224231 | 19.61 | 0.2 % | 4 | 0 | 1 (0) | 0 | 0 | 113 / 11 / 12 / 0 | PASS |

- **Every Lua fix on by default in the candidate's code (111 switches) reported in.**
  - The 12 stock twins stood down because ACE replaces that code: ai_destroyed_task_group, stale_target_drop,
    drop_all_once, ingredient_no_conversation, nearby_search_early_finish, jungle_day_repeat, gift_letter_expiry,
    gift_letter_expired_repair, pasture_feed_spot, level_cap_on_big_xp, food_quality_first, combat_music_hold. Each
    one's expanded-ACE patch logs "applied" / "on".
  - "Off by design" = opt-in and diagnostic switches, plus speed_cap in the 4x runs (bench_run turns it off there).
  - Five default-on switches have no `<mod>: <key>:` line of their own, and all five are accounted for:
    - animal_despawn_old_saves logs inside animal_despawn's line ("old save: 0 hunt animals tagged ...
      [animal_despawn_old_saves = true]");
    - blueprint_fixup_nil + blueprint_bid_ge report together as "blueprint_fixup: applied at load (skip bad
      blueprints, bid >= next id)";
    - ACE's combat_music_hold logs as combat_music_hold_ace "on (20 s)";
    - restock_probe_sample is a probe's sample rate, not a fix.
- **The one script error (user save copy) is not ours.**
  - Error: `No matching overload found ... __add(Point3, Point3)` at `swamp_goblins/jobs/spirit_walker/spirit_walker.lua:69`
    (create_ball), from a calendar timer.
  - No file of ours is on the stack. This is the Swamp Goblins mod, which the user's save loads: a Point3 sum gets a
    non-Point3, most likely a spirit walker without a world location.
  - It happened once in 15 min, and not in the noon safety run on the same save. A candidate for the testers' known
    issues if it shows up again.
- At the start the dev user_settings.json held only `stonehearth_expanded_event_menu_music` (1 = its default) and `stonehearth_expanded_gfx` (the
  graphics settings, not used in bench runs). No opt-in was left on.

Tonight's fixes, first-time lines. Every line below is NEW against the noon safety run (20261122_123857), and each
fix logged the same in all three runs:
| fix | what the log says |
|---|---|
| save_keep_old | `save_keep_old: ON (an existing save is renamed aside and deleted only after the new metadata.json is written)`, plus its two `patched call` lines (metadata.json writer 0x247B2C, Client::Save remove_all 0x236855). No save was made in these runs, so the rename path itself did not run here (that is check A3). |
| net_zlib_level | `multiplayer compression level 6 (benchmark run: Settings not used, Enhanced)` and `SendQueue zlib level 6 (windowBits 15, method 8; stock 9 / 15 / 8)` |
| level_cap_on_big_xp | expanded ACE `applied` + `on (a big XP gain stops at the job's max level)`; the stock twin `NOT applied (ACE is loaded ...)` (by design). No big XP gain happened, so no "stopped at level" line. |
| food_quality_first (tie-break) | expanded ACE `applied`, `on (among foods that rate the same, the best-made one first)` and `patched code is running`; the stock twin stands down for ACE |
| tracker_quality_loop | `applied at load` |
| raid_count_after_load | `applied`. The 100 save and the user copy also logged it acting once: "an encounter context held the counts as of the last load; linked to its arc's live counts again" (cy_zilla_raid_e..., cy_create_firef...). |
| storage_count_repair | `applied at load` |
| lent_worker_items | `applied` |

## 3. C4 results: ours vs the base game

Base game = the STOCK exe, `-Vanilla`: the original Lua dll and smods, every fix off, the hook only measuring. Ours =
every fix at its shipped default on the segment-heap exe. Private bytes = the last mem_timeline.tsv sample, at the end
of the 15-min window.

| town, speed | ours t/s (real speed) | base game t/s (real speed) | ours vs base | frames > 66 ms ours / base | Lua updates >= 100 ms ours / base | private bytes ours / base | exe ours / base | folders ours / base |
|---|---|---|---|---|---|---|---|---|
| 200 save, 4x | 16.24 (3.25x) | 12.35 (2.47x) | **+31 %** | 10.1 / 21.0 % | 179 / 315 | **8.08 / 11.45 GB** | segment heap / stock | 20261122_225856 / 20261122_231531 |
| 100 save, 1x | 19.53 (0.98x) | 15.25 (0.76x) | **+28 %** | 1.2 / 21.0 % | 33 / 214 | **6.62 / 8.75 GB** | segment heap / stock | 20261122_233351 / 20261122_235024 |

- **Run-to-run noise (same build, same save).** 200 save 4x: 16.14 (C3) vs 16.24 t/s, 0.6 %, frames > 66 ms 11.8 vs
  10.1 %. 100 save 1x: 19.48 vs 19.53 t/s, 0.3 %. The ours-vs-base gaps are ~50x the noise.
- **The base game matches its earlier runs.** 100 save 1x 15.31 t/s on 2026-11-17 (20261117_093108), 200 save 4x
  12.5 t/s on 2026-11-20 (20261120_091124, 40-min window).
- **Ours uses less memory: 2.1-3.4 GB less** private bytes than the base game at the end of the window (-24 / -29 %).
