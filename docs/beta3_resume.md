# Beta 3: where it stands at the pause (coordinator, 2026-11-26 ~20:05)

The user paused Stonehearth Expanded after the cleric run 3 (started 19:54), in favour of Battalion Wars. The game slot was
handed to Battalion Wars ("free for battalion wars (coordinator: Stonehearth Expanded is PAUSED ...)").

**User 2026-11-26 ~20:40: beta 3 takes beta 4's content and becomes the possible RELEASE CANDIDATE.**
- Folded in: the same-layout UPDATE path (867b133), the native hardening W^X / allow-list / System32 DLLs (wx-beta4,
  merged bfa9d8f; needs an in-game check before the freeze), and a per-user Inno Setup installer next to the zip (user
  approved the Inno Setup 7.1.1 download; the launcher chat builds it; the zip stays the main download while unsigned).
- Still not possible for beta 3: code signing (no certificate yet; SignPath application is the user's) and therefore the
  WDSI submission of signed files. If the certificate arrives, signing goes in the final release.

## Done and on main (5088ef5 + later merges)
- All beta 2 feedback items except U3 (Wooden Wagon: needs a screenshot) and the D2 look (nothing found); see
  docs\beta2_feedback.md.
- Defender fix (A1 Lua-DLL hook loader, hash gate, A2 plain CreateProcess, no injection; A3 start tests all PASS, Defender
  0 detections); docs\distribution_architecture.md.
- ACE 0.9.6.22 adaptation (the in-game ACE baseline since 15:01): audit docs\ace_0.9.6.22_audit.md, every fix re-anchored or
  given a 0.9.6.22 variant, in-game load check PASS; UI fixes incl. the Classic fingerprint fix; PATCH 105 trace leak.
- Discord: presence + Join (default ON for beta 3; parse fix and pipe-owner check merged).
- Speed limit option (S3), cursor fix (U5), PATCH 77 shim in game (-300 MB Lua on the 200 save), PATCH 104 cleric watchdog.
- Security re-checks: launcher (S1-S3 fixed), Lua/UI (clean), native (Discord owner check, flood caps). Notes in the notes
  folder: security_review_beta3*.md.
- Release notes draft: docs\beta3_release_notes_draft.md (user to review).

## Open when resuming (in this order)
1. Cleric run 3 DONE (20:15, merged): PATCH 104 applied, aborted 0 of 28 normal heals, no errors; the forced stuck heal
   was ended by combat after 0.9 s, so the 30 s watchdog itself is proven offline only. Optional on resume: a 'force'
   case that also destroys the heal's impact timer and keeps the cleric out of combat (off stays stuck, on ends at ~30 s).
2. PATCH 77 shim hardening (AOC chat, security finding 1: pcall + fallback so a future ACE that moves catalog_service.lua
   cannot stop the game loading): committed as ace0922 c283892, MERGED (regression 212/212 on both ACE versions). catalog_shim_fallback_test PASS on both
   ACE versions / both DLLs (8 mutations caught); regression 212/212 on 0.9.6.21b, 157/212 (0 fails) on 0.9.6.22 when
   stopped. Left: the short in-game check (ace22_load_check.ps1), the note to ai-perf.
3. Discord pipe-owner check with the user's Discord ON (~5 min; "Discord took both join subscriptions").
4. Code freeze. Rename: fresh worktree of final main, `git cherry-pick rename-beta3-script` (1cda4c3; a35c1ea is superseded), then
   `powershell -File tools\rename_shperf.ps1 -Commit` (docs\rename_stonehearth_expanded.md); then
   `rename_shperf.ps1 -DevCopy C:\Dev\Stonehearth`, the new Lua DLL into the dev copy, and the regression script's paths
   (sed line in the migration note).
5. Version 1.0.0-beta3 (launcher\src\Util.cs Version), release build: make_release -Steps export,build,payload,stage,zip,verify
   (+ check_no_injection runs in stage); in-game checks after the rename: a real beta 2 install upgraded, both title
   screens, an old save.
6. Overnight verification: tools\beta3_verify_night.ps1 (AI chat; dry run passed) = safety run 3/3 + benchmark 100/200 with
   the base-game column; plus the start-path test on the release build (launcher chat) and the repro check (two builds).
   Ask Battalion Wars first to keep the PC free (no compiles during the benchmark).
7. Release notes final, the user's yes, GitHub pre-release v1.0.0-beta3 + the beta branch (fast-forward commit).
8. For the user: post docs\ace_discord + docs\ace_discord_0.9.6.22; Pet Expansion two-line fix; SignPath application.

## Background work started during the pause (user yes, offline, low CPU, no game)
- AOC chat: the last 27 regression tests on 0.9.6.22 for c283892, then the PATCH 77 note to ai-perf.
- Launcher chat: the same-layout update path (beta 3 -> 4), coordinated with the rename script; the Inno Setup design - DONE, merged (867b133: offline 321/321, rename rehearsal clean; gui_test still to run in the verification)
  (paper only, the download needs the user's OK).
- Start-up stall chat: native hardening O3 (W^X, no RWX) and O2 (allow-list by more than the file name), for beta 4.

## Beta 4 (release candidate) carry-overs
Signing + WDSI submission, Inno Setup per-user installer (needs the download OK), the launcher's same-layout update path
(rename note), native hardening O2/O3, U3 screenshot, the optional ACE double-fix stand-downs.

## Added during the pause (~21:00)
- Installer merged (c27630d): packaging\installer\stonehearth_expanded.iss, make_release optional step "installer"
  (-InnoSetup C:\Dev\tools\InnoSetup), launcher\test\installer_test.ps1 22/22 (scratch install + uninstall, nothing left).
  Inno Setup 7.1.1 installed per user (hash + Pyrsys signature checked; notes\inno_setup_install.md). Tonight: the real
  install on the clean copy; the setup's GUI pages.
- Hardening in-game check script merged (6deccce): tools\hardening_ingame_check.ps1, run it first on resume.
- After the rename: fix the after-INSTALL text "delete the downloaded folder" (wrong for a setup install; in the compat
  patch's hunk).
- Main's launcher offline_test: fixed (2c46092), 323/323; Chromium's DLLs pinned to the CEF Release bytes.

## AOC bug list fixes (user ~21:30: "start on the fixes, leave the removed mod leftovers for the end")
Count: notes\aoc_open_rows_20261126.md (102 rows: 52 done, 22 partly, 24 open). Offline during the pause, in-game checks
on resume; each lands in beta 3 only if checked before the freeze.
- AOC chat: H4, C5, I1, E16, then G10 + G2/H2, then the ~25 small rows, A18 (removed-mod leftovers) LAST.
- ai-perf: E13 (sleepers stranded on scaffolding / ladders / roofs) + F4 (roof builder down a support ladder).
- wasted-searches chat: C13 (storage with no standable neighbour).
- Also pending from the AOC chat: the 8 double-fix stand-downs on ACE 0.9.6.22 (tests green; commit after its regression).
- Merged tonight for beta 3 (in-game "applied" check before the freeze): ace22-standdown 5ae277c, AOC batch 1 fd125e8
  (regression must be green before the freeze, else revert), unveil_rescue 90fc047 (E13/F4 rescue ladder).
- Next update (user ~22:45): exhausted citizens walk off scaffolding/roofs before sleeping; NO items dropped or left inside
  an unfinished building (carry them off site first); closed-in citizens are NOT moved (log only). Owner: ai-perf.
- User ~23:05-23:15: the release is "Public Beta 1" (display name; machine version 1.0.0-beta3; assets
  StonehearthExpanded-PublicBeta1.zip / -setup.exe) and it is a PRIVATE test of the release candidate (correction ~23:20; private repo pre-release as before). The
  later public build is "Stonehearth Expanded Beta" (repo visibility, VirusTotal, Workshop pointer, WDSI then, each on
  the user's yes). Verification
  adds a read-only Defender scan of the zip, the installer and an installed copy. Launcher chat: the naming commit and the
  public-readiness report (make_public_tree -ReportOnly, public README texts).
- FINAL naming (user ~23:30, replaces "Public Beta 1"): this build is "Beta 3" (DisplayName "Beta 3", machine version
  1.0.0-beta3, assets StonehearthExpanded-1.0.0-beta3.zip / -setup.exe), a private test. The later public build is
  "Stonehearth Expanded Beta 1". The launcher chat reworks e005df0 into that; it merges at the freeze.

## Overnight plan (user asleep from ~23:45, back ~05:45; nothing published without the user)
1. AOC load check (running) -> Discord owner check -> FREEZE.
2. Merge the launcher chat's Beta 3 naming commit; the rename chat runs rename_shperf.ps1 -Commit in a fresh worktree of
   the frozen main; the coordinator fast-forwards main; offline checks on the renamed main.
3. Release build: make_release -Steps export,build,payload,stage,zip,verify,installer (+ wdsi kit), slot claimed.
4. Launcher chat on the release package: clean install, start paths (all), the real installer install/uninstall, gui_test,
   UPDATE from beta 2, a read-only Defender scan.
5. ai-perf's runner: safety run 3/3 + benchmark 100/200 with the base game.
6. Repro: a second build of the same commit, the repro step.
Morning: results summary + release notes final for the user's yes.
- After the release build, merge into main for the NEXT update (not in beta 3): unreachable-storage f2dc096 (storage
  warning, window only; add `run unreachable_storage_warning_test $BF` to aoc_fixes_regress.sh; in-game row 90).
- The AOC chat stopped (context full). Remaining AOC rows (G10, G2/H2, ~25 small, A18 last) need a FRESH chat in the
  morning, with the user's OK: handover notes\aoc_rows_handover.md + notes\aoc_open_rows_20261126.md.
- Discord owner check 23:26-23:35: FAILED only because the Discord app was closed (no process, no pipe). Evidence kept for
  beta 3: owner rule accepted the real pipe 23:16 ("both join subscriptions"), hardening check Discord-on rows ~23:10,
  card + "open to joins through Steam" in the 23:26 run. The two-player join test is beta 3 itself.
- FREEZE at main 66657c5 (~23:40). Rename running in the rename chat.
- Next update, after the rename lands: ai-perf ports build-site-items 1f20445 (no item drops on active build sites,
  sleep / pass-out off the site; PATCH 108/109; regress lines in its message) to the renamed main.
- 00:18: Beta 3 release built from main eb774f0 (renamed): C:\Dev\shexp_release\pkg_eb774f0292\ -
  StonehearthExpanded-1.0.0-beta3.zip (e9125499...eba4d, 170.6 MB), StonehearthExpanded-1.0.0-beta3-setup.exe
  (23cc6747...4cb5, unsigned), SHA256SUMS.txt (verify passed), wdsi kit. make_release's ISCC call fixed (d04409c).
  Dev copy migrated (rename -DevCopy). Next: launcher package tests, then the night runner. The repro build (second build
  of eb774f0 + the repro step) after the night runner.
- 00:50: all 7 package tests PASS on pkg_eb774f0292 (clean install 64/0, start paths 120/0, setup 23/0, update from
  beta 2 40/40, gui 118/0, Defender 9 scans 0 detections, injection 36 PE 0 hits). Test fixes merged (1a82deb).
- Night runner: ai-perf claims, prepares the dev copy to equal the payload (backup in runs\_parked\pre_night_*), runs.
- Next update (merge AFTER the night run): build-site-items-renamed 8c0ad43 (supersedes 1f20445); unreachable-storage-2 540e63e (supersedes f2dc096);
  the shared aoc_fixes_regress.sh (notes of local_e2e4efd5) is RENAMED (01:25, backup .pre_rename_*); at merge add the
  build_site_items / unreachable_storage_warning lines.
- 03:20 night verification: 6 of 7 runs ran (runs\beta3_verify_20261127_0117, summary.md + report.md).
  - Safety C3 (200 4x / 100 1x / user 4x): 0 asserts, 0 script errors, 0 AI CHECK failures, 0 hook problems; verdict PASS 3/3 (the report says CHECK only
    because PATCH 90/92/93 stand down on 0.9.6.22, which the audit lists as fixed by ACE itself; the report's by-design
    list should learn them).
  - Benchmark C4 100 save 1x: ours 19.56 t/s vs base 15.32 (+28 %); frames > 66 ms 1.2 % vs 23.8 %; private 6.38 vs 8.58 GB.
    Ours 200 4x 16.22 (and 15.57 in C3). Base 200 4x rerun 03:26-03:45: 12.03 t/s, so ours +35 % (frames > 66 ms 11.5 vs 18.1 %, private 7.49 vs
    11.42 GB). Run 5 failed because the force-killed base game still held the Lua DLL at the restore (runner fix bd2845c;
    main's bench_run Close-Game / Restore-Parked should wait: follow-up).
  - lua_gc: small towns spend spare time on GC (user save: gc_idle 22 %, idle_wait 47 % still free), big towns ~4 %.
- Public readiness for the later "Stonehearth Expanded Beta 1" (launcher chat, notes\public_readiness_report.md): 0 req
  failures, no copies of stock/ACE/AOC files. For the user's review before any public repo: 19 files with personal data to
  scrub (launcher_design.md live path, distribution_plan.md, startup_stall.md, offline_test.ps1 fixture path), internal
  docs (beta3_resume, beta2_feedback, ...), the ACE Discord posts, 15 docs citing AOC changelog IDs, 11 docs naming engine
  functions by address. Drafts merged (9043c12): docs\public_release_drafts\ (README.txt, README.md, Workshop text).
- Next update (after Beta 3): ace22-span-fixes fb3635a (cleric chat) - PATCH 90/92/93 log "stands down: ACE 0.9.6.22 fixed
  it" so beta_verify_report counts them as stood down (regression not finished: run it before merging).
- 03:53 reproducibility: a second build of eb774f0 (C:\Dev\shexp_repro\pkg_eb774f0292) equals the release in 90 of 91
  staged files, every binary included (hook 5866ab18, ShUiHost 43d31be1, launcher 5cced549, payload tool, Lua/OpenSSL/CEF
  copies). The only difference: payload\payload.json's "Built" timestamp (00:16:26 vs 03:50:26), which also changes the
  zip and setup hashes. Follow-up (next update): PayloadTool takes the build time from the commit (make_release passes it).

## Morning status (for the user)
Beta 3 = main eb774f0, package C:\Dev\shexp_release\pkg_eb774f0292\ (zip e9125499..., setup 23cc6747..., unsigned).
All checks passed: hardening, ACE/AOC load, package tests 7/7, Defender clean, safety 3/3, benchmark +35 % / +28 %,
reproducible except one timestamp. Waiting for the user: read docs\beta3_release_notes_draft.md (fill in the hashes),
then the GitHub pre-release v1.0.0-beta3 on the private repo + the beta branch update (yes needed). The PC is idle.

## Morning: the user's "3 things" go into Beta 3 (user ~05:50: "If there's nothing else to do then include the 3 things")
- Merged on main: build-site items 8c0ad43 (e96191d; no drops on active build sites, sleepers walk off; PATCH 108/109),
  ace22-span-fixes fb3635a (9621749; PATCH 90/92/93 log "stands down: ACE 0.9.6.22 fixed it"), load-check expectations
  6f38eca (24ac6e0), storage warning 540e63e (efd05f2) then OFF by default 6ea49c2 (19ca3ee): it never fired in game
  (the engine answers "connected" while it recomputes), so it is not in Beta 3; RE + a strict version next update.
- Load check on main 64830b9: build_site_drops / sleep_off_build_site / PATCH 108/109 applied, 90/92/93 stand down, 0 errors.
- Build-site behaviour check (ai-perf, tools\build_site_game_test.ps1): the first run failed reading stonehearth.log
  (locked by the game; harness bug), rerun from 06:13.
- Full regression on the combined tree (wasted-searches, DLL copies): 0.9.6.21b 202/222 PASS at 06:16, then 0.9.6.22.
- Then: rebuild Beta 3 from main (version stays 1.0.0-beta3), package retest subset + one safety run, new hashes in the
  release notes, then the user's yes for the pre-release.
- 06:18 build-site behaviour check PASS (ai-perf, runs\_buildsite\20261127_061325): drops on a site land just outside, the
  same drop off a site is unchanged, the exhausted sleeper walked off (then went to its bed), 0 script errors. Harness fix
  + load-check expectation merged (ebc029e, tools only).
- 06:25 Beta 3 REBUILT from main cdc201c: C:\Dev\shexp_release\pkg_cdc201c569\ - zip 0b2c74ed...917a71d (170.6 MB),
  setup 0ffb80d2...362427 (unsigned), verify passed, wdsi kit. Hook / ShUiHost / launcher byte-identical to pkg_eb774f0292;
  the payload (Lua mods, smod diffs, storage_unreachable.js inert, payload.json) changed. Release notes hashes updated.
  The old pkg_eb774f0292 is superseded (keep until the release is out).
- Next: launcher chat package retest (no gui_test: launcher identical), then one safety run (ai-perf; the dev copy must be
  synced to the new payload first: its smods are the 05:56 bake of 64830b9, storage warning ON), the 0.9.6.22 regression.
- 06:27 pkg_cdc201c569 SUPERSEDED: the storage check's screenshots (runs\_storage_check\20261127_055937) show the ACE storage
  window frame BLANK with storage_unreachable.js loaded (cause unknown: the script or the script-made crate; no control,
  console not read). The warning is off, so the script has nothing to show -> wasted-searches drops it from app.js /
  smod_add for Beta 3 (file kept), then a storage-window UI check (existing storages, Modern + Classic, ACE + no ACE, a
  base-game control). Then rebuild, full package retest, one safety run. Regression on 9621749: 0.9.6.21b 222/222 PASS.
- 06:30 merged drop-storage-window-js f05cea7 (main 3c55f81): app.js + its .shdiff byte-identical to d04409c again,
  smod_add line gone, locale regenerated (172 texts), the Lua switch stays OFF. Storage-window UI check: ACE only (all dev
  saves are ACE saves; the stock window stays unseen, as with row 90), Modern + Classic, our bake vs a base-game control.
- 06:50 full Lua regression (wasted-searches, tree 9621749, DLL copies): ACE 0.9.6.21b 222/222 PASS, ACE 0.9.6.22 222/222
  PASS (111 tests x 2 DLLs incl. build_site_items + unreachable_storage_warning). Lua since then: only the storage
  warning's default (off; its own test covers it). smod diffs / locale / manifests / features checks OK.
- Storage-window check run 1 (06:33-06:40) opened NO window (its id parse failed): restore verified, 0 JS errors, proves
  nothing. Rerun from ~06:43 with the fixed script.
- 06:50 storage window check rerun (runs\_storage_window_check\20261127_064210): with our bake, existing storages (Fine
  Large Crate + ACE Herbalist Metal Cauldron in the 100 save) draw fully in Modern AND Classic, 0 JS errors; with
  storage_unreachable.js injected by hand the window is identical -> the earlier blank was the script-made crate. Not
  covered: a stockpile, the stock (no-ACE) window; the control launch was invalid (still loading). Enough for Beta 3.
- 06:51 Beta 3 rebuild from main 5383f05 (no storage window script).
- 06:57 Beta 3 BUILT from main 5383f05: C:\Dev\shexp_release\pkg_5383f050be\ - zip 7c1cc5fa...46e137 (170.6 MB), setup
  4af97187...f086a (unsigned), verify passed, wdsi kit, 91 files. vs pkg_eb774f0292 (all checks passed overnight): only
  the ACE mod server Lua + smod_add bugfix_server.lua, payload.json, README.txt (commit line) and the sums differ; all
  binaries identical. Release notes hashes updated. pkg_cdc201c569 is dead (had storage_unreachable.js).
- Next: launcher full retest on pkg_5383f050be, then ai-perf's safety run (dev copy synced to this payload first).
- After the release (tools only, not in the build): merge report-off-by-default 98ce786 (beta_verify_report: "off by
  default in Beta 3" is not a PROBLEM) and night-runner-claims 551dcca (runner -ReportScript); ai-perf's safety run uses them.
- 07:20 package retest on pkg_5383f050be PASS (launcher chat, 06:58-07:20): clean install 64/0, start paths 120/0 (hash
  gate 75-92 ms, 0 timeouts), real setup 23/0, update from beta 2 40/40, Defender 9 scans 0 detections, injection 36 PE
  0 hits. gui_test skipped (launcher exe identical). Safety run (ai-perf, 200 save 4x) from 07:20.
- 07:25 publish prepared, NOTHING pushed: curated tree make_public_tree -BetaRef 5383f05 (0 failures, 18 opt files with
  personal paths left out; report C:\Dev\stonehearth_expanded_public_b3.report.txt); in C:\Dev\stonehearth_expanded_public the
  commit b6c689b "Stonehearth Expanded - Beta 3 (1.0.0-beta3)" on top of beta b3fe031 (= origin/beta), branch NOT moved.
  Release body: pkg_5383f050be\github_release_notes.md (the draft without its title line). On the user's yes:
  git branch -f beta b6c689b; git push origin beta; gh release create v1.0.0-beta3 --target beta --prerelease with the zip,
  the setup exe and SHA256SUMS.txt.
- 07:38 safety run on pkg_5383f050be PASS (ai-perf runner, runs\beta3_verify_20261127_0720, 200 save 4x, ACE 0.9.6.22
  before/after, pre-flight: dev copy = payload by SHA-256): 16.03 t/s, 0 asserts, 0 script errors, 0 AI CHECK failures,
  0 hook problems; Lua fixes 136 ran / 12 off by design / 26 stood down / 0 PROBLEM. build_site_drops + sleep_off_build_site
  + PATCH 108/109 (pass_out_off_build_site, drop_equipment_off_build_site) applied; sleep_off_build_site acted 9 times
  ("1 exhausted citizens walked off an active build site"); PATCH 90/92/93 "stands down: ACE 0.9.6.22 fixed it";
  unreachable_storage_warning off. Restores clean.
- BETA 3 READY (pkg_5383f050be, main 5383f05): waiting for the user's yes to publish (beta branch b6c689b + pre-release).
