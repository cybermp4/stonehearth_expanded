# First private beta: readiness checklist (coordinator, 2026-11-22 ~20:15)

User, before a nap: "Continue what you need to do then lets get ready for a beta test with everything ready so do not
rush". Correctness over speed (see also `decisions_pending.md`). Nothing is published or pushed without the user's yes on
the exact contents; the user signs in to GitHub and invites the testers.

## A. Last inputs before the freeze (tonight)
| # | item | owner | state |
|---|---|---|---|
| A1 | food-choice: our PATCH 10 regression fix + PATCH 75 quality tie-break (user yes) | batch-2 chat | regression running; merge + rebake after |
| A2 | in-game check: Multiplayer compression toggle (Settings > System shows it, saves, hook logs the level) | churn chat | PASS 21:19 (28 checks incl. the i18n texts, no JS errors; net_stream.md 11) |
| A3 | in-game check: save_keep_old (kill the game during an autosave on a COPY; restart; the old autosave is listed) | AOC chat | run 21:23: 4 of 5 PASS (kill mid-save keeps the old save byte for byte); FAIL: the "." in <id>.stonehearth_expanded_prev split the engine's save-list key and broke the load list after a crash. Fixed (<id>_stonehearth_expanded_prev, merged 676930f, offline 2095 checks + 7 mutants); hook built; rerun after launcher rerun 4 |
| A4 | in-game check: level_cap_repair on a COPY of the benchmark save (3 units back to 6, log lines); level_cap_on_big_xp smoke | batch-2 chat | run 21:30: PATCH 73 applied, 0 errors (OK). PATCH 74 (opt-in) repaired 7 units, not the expected 3 (4 extra: non-current jobs + a cy_pet_expansion pet_trainer 4 -> 3); being analysed for the user; off by default, so not blocking ; rerun 03:51-03:58 with the corrected test: repair on + off PASS (0 errors) |
| A5 | launcher rerun 3: Play Vanilla controls (stock vs Workshop folder vs ours), needs Discord CLOSED | launcher chat | running 20:24 (Discord closed by the user for the nap) |
| A6 | ui-i18n (merged 58a947b, user request in the CEF chat): texts through T(), English unchanged; in-game: the Settings rows (with A2) + launcher rerun 4 (pop-ups A / B, menu link, Discord cards) | CEF + launcher chats | i18n check PASS 20:54 (both engines); rerun 4 pending (pop-ups + menu link moved off ACE's ko-fi line) |
| A7 | was a BLOCKER: no-hook starts with our pop-up scripts crashed 3 of 7 (pure stock 0 of 2) + one start crash 20:46 (0xC0000374, A1 signature); suspected: our get_config / hook-only ajax traffic without the hook racing A1. Dumps -> script fix (no calls during start-up / load without the hook) -> crash-rate test | launcher chat | CLOSED: control run 01:06: pure stock 1 of 5, Workshop folder 1 of 5 (same A1 signature) = the stock race; README line with the rate |
| A8 | old saves show the Different Mods window once (New: stonehearth_expanded_ace): accepted for beta1, README known issue; a hook load-gate change for the user later | launcher chat | README + test expectation |
| A9 | DECIDED (user ~04:00, after the no-hook test: segment-heap exe without the hook 2 of 10 crashed, stock 0 of 10; 4 of 15 overall): x64Stonehearth.exe stays stock; PLAY runs a lower-memory COPY next to it with the hook; Steam's Play and Play Vanilla run the original. Was: hookless starts of the INSTALLED files (Steam's Play without the launch option: the segment-heap exe without json_fix) crashed at start-up 2 of 5 (rerun 3 + the zip test; A1 signatures, no frame of ours); stock Play Vanilla starts reached the title ~19 of 20. Hypothesis: the segment heap turns A1 double-frees into start-up crashes. No-hook start test (stock vs edited exe, ~10 each) booked ~03:45; then the user decides: segment heap default for beta1, or stronger README / pop-up B wording | launcher chat | launcher chat: building with A10 + A11, then release build 3 + package test + no-hook test |
| A10 | DECIDED (user, 2026-11-23 ~03:45: "Documents doesn't sync to one drive by default so that's okay. Just add a message to the launcher the file path of the backup"): keep Documents; the launcher shows the full path of each backup zip; backup-localappdata stays parked. Was: save backups go to Documents, which is OneDrive-synced on many PCs (here too): 150+ MB per backup can fill a free OneDrive. Move to a non-synced folder (%LOCALAPPDATA%)? Prepared on a branch, not merged. (The zip test put 2 test zips there for 11 min, then removed them.) | launcher chat | launcher chat: message + README |
| A11 | user YES (03:50): launcher "Set it for me" button writes the S2 launch option into Steam's localconfig.vdf (opt-in, Steam closed, file backed up, only apps«250aunchoptions, existing options kept, undo on remove / uninstall, tests on fixtures only) | launcher chat | building; then release build 3 + package test |
| A12 | user (04:05): rename "Play Vanilla" (it is not unmodded: other mods still load) -> "Play without Expanded" (the launcher chat's suggestion); player-facing texts only | launcher chat | with A9-A11 |

## B. The candidate
- `beta1-candidate` = main after A1-A4 (a local tag; moved only by the coordinator, with a note here).
- **Frozen 2026-11-22 ~22:10 at 58fa3d1** (hook sha256 60de2eed2486..., rebaked from 58fa3d1). Before the freeze: Lua regression 200/200 on both DLLs; A2 compression 28/28; A3 save_keep_old 5/5 (after the dotted-name fix); A4 PATCH 73 OK, PATCH 74 opt-in (7 units, all past their caps); A6 i18n both engines; launcher rerun 5 (all launcher checks; Play Vanilla = stock A1 crash, control run overnight); smod diffs / locale / player ini / manifests current.
- Version: hook `1.0.0-beta1` (launcher_status.h), launcher + payload the same string.

- **Moved 2026-11-23 ~01:15 to 5b0d663** (beta-package merged): only the package texts changed (README_beta, CREDITS, the full THIRD_PARTY_NOTICES); no game / hook / Lua / UI code, so the verification below stands.
- **Moved 2026-11-23 ~01:35 to c0cda47**: + uihost-nodevpath (the release build's personal scan refused ShUiHost: its standalone preview mode had C:DevStonehearth compiled in as the default game folder; in-game bridge path unchanged) + a make_release tool fix. The zip gets a clean-install test.
- **Moved 2026-11-23 ~07:10 to 6a41224** (branch beta1-rc3, merged into main d0ad659 / df7f597; beta1 fast-forwarded): launcher-beta1 (look + banner picture, red close, dark red Play without Expanded, Set it for me, exe copy, backup path message, ACE fixes mod only while ACE is installed and enabled, pop-ups A/C wrap, game folder in Settings, dev builds never back up to Documents/OneDrive) + title-corner-beta1 (version line with ACE text, ACE / Discord / Ko-fi cycle, Mods | Workshop, ACE Ko-fi hover, game cursor, support links in the default browser via the hook route open_url with a fixed table) + the Discord banner in #5865F2. Checks: launcher check 2 (offline 86/86, gui 80/80), ace check (gui 81/81, offline incl. 13 ACE checks), menu checks in game (24/24, 30/30, open_url 30/30 + 10/10 dry run, both engines), no-ACE run 4: ACE detection + auto-off + title on both engines PASS (new-world part: test driver still being fixed). The hook changed (open_url): release build 3 builds it from this commit.
- **Moved 2026-11-23 ~08:35 to d089cd5 (FINAL)** (main ff5c12b): + security review fixes (notes security_review_beta1.md: M1 Chrome 54 DevTools closed in player mode + browser factory before mh_early (start-up race), M2 elevated launcher only installs, L1 no writes through links, L2 launch-option record limited, L3 open_url cap 20, L4 ShUiHost no network / WebRTC, L5 save_keep junction, starter DEPENDENTLOADFLAG, Set it for me cleanup) + backup folder setting (Saves & backups page) + brown Bug report buttons + no-ACE test PASS (ACE auto-off, both title screens, new world 12 min 4x, 0 errors of ours, stock twins applied). Final package pkg_d089cd5279, zip sha256 62737b55a748d47c9be4fc80d9a6ad0a7699883b2d390a3db9a1b54ab3c58735 (170.1 MB): clean install 60/60, PLAY 10/10 Modern + 1/1 Classic (no crash, 1338/1339 closed), no-hook 0/10 crashes; launcher offline 283/283, gui 101/101; CEF security set PASS both engines. Public tree rebuilt (0 FAILURES). GitHub upload waits for the user.

## C. Verification on the candidate (each must pass before packaging)
1. Full Lua regression on both Lua DLLs (all tests PASS / ALL OK; ipf_lease_index's counter line as on main).
2. `make_smod_diffs -Check`; the player-file check (`shexp_payload --check-features`); `tools\check_manifests.ps1`.
3. Safety run 3/3 (200 save 4x, 100 save 1x, a copy of the user's save 4x): 0 script errors of ours, 0 asserts, every
   default-on fix logs that it ran.
4. Benchmark set WITH the base-game column (memory rule): the 100 and 200 saves, ours (segment-heap exe, as players get
   it) vs base game (`bench_run -Vanilla`), 15-min windows; ticks/s, frames > 66 ms, private bytes at 15 min.
5. Launcher on the candidate's payload: offline + gui + clean install (needs Discord closed), the `--release` personal
   scan, the one-version check; binaries free of local paths and the user's name.

- **Package (2026-11-23 01:48):** C:Devshexp_releasepkg_c0cda47395StonehearthExpanded-1.0.0-beta1.zip, 177,931,678 B, sha256 ca75e885cf8d9a07ef19648b3932fb4365f175d7071a19d5296f19698ce819aa; personal scan clean; zip test 01:50-02:02 PASS (install / backup / PLAY to Ready on ShUiHost Chrome 156 / uninstall byte for byte), hookless starts crashed (A9).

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
- Other mods' own errors seen in our runs, not ours: Swamp Goblins spirit_walker.lua:69 (a delayed spirit-ball timer reads the caster's position after it died, was knocked out or was carried off; since 11-19), and stock conversation_lib.lua:63 (a talker without talk animations; since 11-22). README line at the next package rebuild.

## G. Not in this beta (stay off / dev-only)
The "stonehearth_expanded" rename (saved user_settings keys, hook URLs, folders) with a key migration: after this beta, coordinated (CEF chat's suggestion; the user asked why things are named stonehearth_expanded).
Parallel A* (v7 gate pending), probes (filter / region / net / churn), wsr_memo, rm_cache, lua GC levers (S4: no gain),
water_merge_level (waits for the world-edge test), level_cap_repair (opt-in, off).
