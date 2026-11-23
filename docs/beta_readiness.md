# First private beta: readiness checklist (coordinator, 2026-11-22 ~20:15)

User, before a nap: "Continue what you need to do then lets get ready for a beta test with everything ready so do not
rush". Correctness over speed (see also `decisions_pending.md`). Nothing is published or pushed without the user's yes on
the exact contents; the user signs in to GitHub and invites the testers.

## A. Last inputs before the freeze (tonight)
| # | item | owner | state |
|---|---|---|---|
| A1 | food-choice: our PATCH 10 regression fix + PATCH 75 quality tie-break (user yes) | batch-2 chat | regression running; merge + rebake after |
| A2 | in-game check: Multiplayer compression toggle (Settings > System shows it, saves, hook logs the level) | churn chat | PASS 21:19 (28 checks incl. the i18n texts, no JS errors; net_stream.md 11) |
| A3 | in-game check: save_keep_old (kill the game during an autosave on a COPY; restart; the old autosave is listed) | AOC chat | run 21:23: 4 of 5 PASS (kill mid-save keeps the old save byte for byte); FAIL: the "." in <id>.shperf_prev split the engine's save-list key and broke the load list after a crash. Fixed (<id>_shperf_prev, merged 676930f, offline 2095 checks + 7 mutants); hook built; rerun after launcher rerun 4 |
| A4 | in-game check: level_cap_repair on a COPY of the benchmark save (3 units back to 6, log lines); level_cap_on_big_xp smoke | batch-2 chat | run 21:30: PATCH 73 applied, 0 errors (OK). PATCH 74 (opt-in) repaired 7 units, not the expected 3 (4 extra: non-current jobs + a cy_pet_expansion pet_trainer 4 -> 3); being analysed for the user; off by default, so not blocking |
| A5 | launcher rerun 3: Play Vanilla controls (stock vs Workshop folder vs ours), needs Discord CLOSED | launcher chat | running 20:24 (Discord closed by the user for the nap) |
| A6 | ui-i18n (merged 58a947b, user request in the CEF chat): texts through T(), English unchanged; in-game: the Settings rows (with A2) + launcher rerun 4 (pop-ups A / B, menu link, Discord cards) | CEF + launcher chats | i18n check PASS 20:54 (both engines); rerun 4 pending (pop-ups + menu link moved off ACE's ko-fi line) |
| A7 | was a BLOCKER: no-hook starts with our pop-up scripts crashed 3 of 7 (pure stock 0 of 2) + one start crash 20:46 (0xC0000374, A1 signature); suspected: our get_config / hook-only ajax traffic without the hook racing A1. Dumps -> script fix (no calls during start-up / load without the hook) -> crash-rate test | launcher chat | CLOSED: control run 01:06: pure stock 1 of 5, Workshop folder 1 of 5 (same A1 signature) = the stock race; README line with the rate |
| A8 | old saves show the Different Mods window once (New: stonehearth_expanded_ace): accepted for beta1, README known issue; a hook load-gate change for the user later | launcher chat | README + test expectation |

## B. The candidate
- `beta1-candidate` = main after A1-A4 (a local tag; moved only by the coordinator, with a note here).
- **Frozen 2026-11-22 ~22:10 at 58fa3d1** (hook sha256 60de2eed2486..., rebaked from 58fa3d1). Before the freeze: Lua regression 200/200 on both DLLs; A2 compression 28/28; A3 save_keep_old 5/5 (after the dotted-name fix); A4 PATCH 73 OK, PATCH 74 opt-in (7 units, all past their caps); A6 i18n both engines; launcher rerun 5 (all launcher checks; Play Vanilla = stock A1 crash, control run overnight); smod diffs / locale / player ini / manifests current.
- Version: hook `1.0.0-beta1` (launcher_status.h), launcher + payload the same string.

- **Moved 2026-11-23 ~01:15 to 5b0d663** (beta-package merged): only the package texts changed (README_beta, CREDITS, the full THIRD_PARTY_NOTICES); no game / hook / Lua / UI code, so the verification below stands.

## C. Verification on the candidate (each must pass before packaging)
1. Full Lua regression on both Lua DLLs (all tests PASS / ALL OK; ipf_lease_index's counter line as on main).
2. `make_smod_diffs -Check`; the player-file check (`shexp_payload --check-features`); `tools\check_manifests.ps1`.
3. Safety run 3/3 (200 save 4x, 100 save 1x, a copy of the user's save 4x): 0 script errors of ours, 0 asserts, every
   default-on fix logs that it ran.
4. Benchmark set WITH the base-game column (memory rule): the 100 and 200 saves, ours (segment-heap exe, as players get
   it) vs base game (`bench_run -Vanilla`), 15-min windows; ticks/s, frames > 66 ms, private bytes at 15 min.
5. Launcher on the candidate's payload: offline + gui + clean install (needs Discord closed), the `--release` personal
   scan, the one-version check; binaries free of local paths and the user's name.

**Results (2026-11-22/23, `docs\beta1_verification.md`):**
- C1 PASS: 200/200 (100 tests x 2 Lua DLLs) on main d5173f8; nothing Lua changed after it before the freeze.
- C2 PASS: 22 smod diffs current, locale current (158 texts), player ini valid, manifests ok (at the freeze).
- C3 PASS 3/3:
  - 200 4x 16.14 t/s, 100 1x 19.48, the user's copy 4x 19.61;
  - 0 script errors of ours, 0 asserts, 0 hook REFUSED / OFF;
  - all 111 default-on Lua switches accounted for, and every one of tonight's fixes logged.
  - One Swamp Goblins error (spirit_walker.lua:69) on the user copy, not ours: a known-issue candidate if it recurs.
- C4 (ours on the segment-heap exe vs the base game on the stock exe):
  - 200 save at 4x: 16.24 vs 12.35 t/s (+31 %); frames > 66 ms 10.1 vs 21.0 %; 8.08 vs 11.45 GB.
  - 100 save at 1x: 19.53 vs 15.25 t/s (+28 %); 1.2 vs 21.0 %; 6.62 vs 8.75 GB.
  - Run noise 0.3-0.6 %.
- C5: launcher rerun 5 on a843f1e (merged before the freeze): every launcher check PASS. Failures only from the stock A1
  crash under Play Vanilla; the control run is pending.

## D. The package (launcher chat; nothing uploaded by us)
- Release folder: `StonehearthExpanded.exe` + config, `shexp_start.exe`, `payload\`; zipped, with SHA-256 checksums.
- README for testers: install / PLAY / Play Vanilla (what it really does: our files off, other mods still load), the save
  backups, bug reports (Bug report button -> GitHub Issues), known issues (section F), uninstall.
- LICENSE (MIT), THIRD_PARTY_NOTICES, CREDITS (the credit line for copied base-game / ACE functions). Unsigned for now
  (user: signing "maybe not"): the README explains the SmartScreen prompt.

## E. GitHub (user signs in with `gh auth login --web`; the coordinator shows each branch's contents first)
- Keep the repository PRIVATE while the beta is a private test (branches of a public repository are public).
- `stable` = README + LICENSE only; `unstable` = main's public tree; `beta` = the candidate's public tree
  (`tools\make_public_tree.ps1 -StableEmpty -UnstableRef main -BetaRef beta1-candidate`; report 0 FAILURES at a271bc2+).
- The beta zip as a GitHub pre-release asset (binaries never in a branch). The user invites the two testers.

## F. Known issues to list for testers (grows with the checks)
- Old saves open the Different Mods window once ("New: stonehearth_expanded_ace"); Continue Anyway is safe.
- Play Vanilla, and Steam's Play button without the launcher, run the base game without our engine fixes: it can crash
  while loading a save (about 1 in 5 loads of a big modded save in our control run, the same with and without our files:
  the stock shared-settings race); start with PLAY to avoid it. Other mods still load there.
- The Workshop pop-up item is not published yet.
- Built and supported for ACE Workshop 0.9.6.21b.

## G. Not in this beta (stay off / dev-only)
The "shperf" rename (saved user_settings keys, hook URLs, folders) with a key migration: after this beta, coordinated (CEF chat's suggestion; the user asked why things are named shperf).
Parallel A* (v7 gate pending), probes (filter / region / net / churn), wsr_memo, rm_cache, lua GC levers (S4: no gain),
water_merge_level (waits for the world-edge test), level_cap_repair (opt-in, off).
