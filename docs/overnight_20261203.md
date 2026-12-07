# Overnight 2026-12-03 / 04 (user asleep: "continue, on")

All game runs: ace22_load_check, ACE 0.9.6.22c, copy of the 200 save, 4x, player feature set of main + the run's
switches. Base game (c4_base_200_4x, 11-27 / 11-28): 11.94-12.75 t/s, Lua update 34.4-35.6 ms/t, frames > 66 ms
17.7-21.8 %.

## Landed in main tonight
| commit | what |
|---|---|
| 02358cd | aifix tracker_loop on by default again (verify run 20261203_191917: 1.19 M timers fast, 0 mismatches, 0 script errors) |
| 7842618 | merge backpack-storage-1-1 e14c837 (item 19: no carried item on the ground; options 3 + 4, review fixes A-F) |
| c53055b | lua_gc_sepsweep on by default (user "okay"); hook\features.ini + packaging\features.player.ini |
| 40bedfe | aifix: always_clear_timers read through game_config (switch_rule_test had failed since the timer-loop merge) |
| ed9d099 | ace22_load_check: bench_run cap = measure time + 25 min (a fixed 40 min cap cut the first 2-hour run) |
| 6335ea6 | merge backpack-storage-path 95e6e24: backpack_to_storage trip limits in pathfinder time |
| 23e8647 | merge settings-gameplay-place-1-1: 1.1 item 2, our Gameplay block right under ACE's "Stonehearth" (+ long-label fix 342e59c) |
| dfdfbcd | merge menu-music-option-1-1: 1.1 item 1, Settings > Sound "Restore default main menu music", applied at once |
| f656fcc, fb5296b | tools\settings_gameplay_game_test.ps1: items 1 + 2 in game (Modern + Classic) |

Offline suite on the merged tree: ACE 22b 116 / 0 / 1 skip, 22c 115 / 1 (the known ace_batch2 PATCH 47) / 1 skip.

## Runs
| run | switches on top of the player set | ticks/s | Lua update ms/t | jobs ms/t | frames > 66 ms | Lua updates >= 100 ms | notes |
|---|---|---|---|---|---|---|---|
| 20261203_201129 ref_main40bedfe | frame_clock=1, client_phases=1 | 16.25 | 26.54 | 19.28 | 13.3 % | 161 | load check PASS; after load 61.5 fps, frame 16.3 ms (render 7.4, send msgs 3.7, fog of war 1.98, client GC 1.3) |
| 20261203_202839 fowverify | fow_skip=2, msgs_probe=1, frame_clock=1, client_phases=1 | - | - | - | - | - | not a timing run; load check PASS, 0 script errors |
| 20261203_204114 mem2h (main 40bedfe) | - (player set) | - | - | - | - | - | cut at 40 min by the harness's fixed bench_run cap (fixed in ed9d099; no crash); memory data good to 2,399 s |
| 20261203_212421 mem2h (main ed9d099) | - (player set) | 16.41 | 25.57 | 15.65 | 14.4 % | 244 | **game CRASHED at 28 min** (stock LuaThread use-after-free, see below) |
| 20261203_224026 mem2h_ltguard (main 456b533) | lt_uaf_guard=1 | 17.46 | 16.32 | 16.01 | 7.2 % | 649 | full 2 hours, no crash; not a timing row (2 h at 4x: the town shrinks in fights, so the load is not the 15-min load) |
| 20261204_005405 bts_audio (main ac49993, the four branches merged) | audio_probe=1 | 17.13 | 19.59 | 18.97 | 8.6 % | 401 | 60 min, not a timing row; 0 script errors of ours; the harness's 1 FAIL = 60 audio_probe lines with the word "FAILED" (fixed on al-sources-1-1) |
| 20261204_015829 combat_probe (main 34ed651) | audio_probe=1, mods.stonehearth stonehearth_expanded_combat_probe=1 | - | - | - | - | - | 30 min, not a timing run; 2 FAILs = the 2 Swamp Goblins timer errors again + 30 old-wording probe lines |
| 20261204_023136 al_sources_verify (main aa55891) | al_sources=1024, audio_probe=1 | - | - | - | - | - | 60 min, not a timing run; all checks PASS |
| 20261204_033401 kite_stop_probe (main d07721d) | mods.stonehearth stonehearth_expanded_combat_probe=1 | - | - | - | - | - | 30 min, not a timing run; all checks PASS |

## 2-hour memory run, 3rd attempt (20261203_224026, guard on): no growth, 2 hours reached
- Private memory: 6.98 GB at 20 min, peak 7.72 at 30 min, then 7.61 at 60 min and 7.31 GB at 120 min. Fit over all
  samples after 20 min: **-138 MB/h** (second hour -477 MB/h). Beta 3 was +0.9 GB/h. Verdict: no leak left in 2 hours
  of play at 4x on the 200 save. Same caveat as before (citizens die in fights at 4x).
- lt_uaf_guard: 2,117 LuaThreads made, 1,927 freed, 190 live (made - freed = live every minute); 335,693 notifications
  with a captured thread checked, **0 dropped** (the use-after-free did not happen in this run: it is rare, 2 crashes in
  ~2 weeks of runs), 0 erase misses, 0 untrusted, 0 set broken, 0 REFUSED / FAILED hook lines. Verdict: the guard runs
  clean and costs nothing visible; default on is worth it (a crash fix with no behaviour change), needs the user's yes.
- The harness's one FAIL (3 "script errors of ours") is not ours: Swamp Goblins spirit_walker.lua:69 / beast_tamer.lua:193
  and the campaign's "root node generate_random_raiding_party not found", raised inside timer callbacks; our frame in
  the stack is aifix's inlined copy of stock's per-timer radiant.xpcall (stock catches and logs the same errors).
  Harness follow-up: label "only our timer wrapper in the stack" apart from real ours.

## 2-hour memory run: no growth seen, but the 2 hours were not reached
- Private memory, attempt 1 (40 min): 6.49 GB at 3 min, 6.91 at 10, peak 6.98 at 17, then 6.95 / 6.79 / 6.53 GB at
  24 / 30 / 40 min. Attempt 2 (28 min): 6.55 at 5 min, 6.84 at 10, 6.98 at 25, 6.87 at 28. Both rise for the first
  ~15 min (load-in, caches) and then stay flat or fall; nothing like Beta 3's +0.9 GB/h. Caveat: at 4x the 200 save
  loses citizens in fights, which also lowers memory, and the 2-hour mark was not reached.
- Next: the 2-hour run again, with the LuaThread guard on (it is also that guard's in-game verify run).

## Crash: stock LuaThread use-after-free (2nd time; first 11-20, run rs4xe2)
Dump %LOCALAPPDATA%\CrashDumps\Stonehearth.exe.21144.dmp: 0xC0000005 reading 0xFFFF...FF at lua-5.1.5.dll+0x2ED0 =
lua_status+0 (map from a byte-identical rebuild of 6881b37), server thread; rcx = 0x4044000000000000 (the double 40.0;
11-20: the text ".display") = the coroutine pointer read from freed, reused memory. Chain: lua_status <-
FUN_180f8b6a0 <- LuaThread::is_running 0x180f8cc90 <- the utility-changed wrapper lambda 0x18100afe0 (captures the
installing LuaThread as a raw pointer, no refcount) <- execution_frame_sending_utility_changed_notification. Same
signature as 11-20 (notes crash_rs4xe2_luathread_uaf.md / crash_rs4xe2_ai_reading.md). The planned guard (a live
LuaThread set; drop the notification when the captured thread is gone) was never built: being built now on branch
luathread-guard-1-1, off until an in-game verify run.

Earlier references the same day (sepsweep / tracker_loop / eq_fast / cpcall_reuse off): 16.11-16.16 t/s, Lua update
26.81-27.10, frames > 66 ms 12.3-12.8 %, 151-175. Tonight's main: +0.6-0.9 % t/s, Lua update -1-2 %: within noise,
slightly better. Against the base game: +27-36 % t/s, Lua update -23-25 %.

## Item 19 (backpack): first in-game run of option 4
- task_start_backpack: 155 carried items put into the backpack at a task start, 0 forced on the ground. Works.
- Finding A (ACE PATCH 35 loop end): 79 unload loops ended at once, no "no ARGS placeholder". Works.
- **backpack_to_storage: 0 items put into storage** in 1,372 unloads; 762 trips given up "no path", 452 leftovers
  "none reachable", 4 forced on the ground. Not working in the real engine (offline tests cannot model the path
  search). Back with the item 19 agent for a diagnosis + fix; no player sees it until the user's play test.
- **Cause found and fixed (branch backpack-storage-path 95e6e24, merged main 6335ea6):** a trip gave up its path
  search after 15 game minutes, which at 4x is only ~40 ticks (2.4 s) while ~360 A* searches run per tick, so every
  trip ended before its first step. The limits now count pathfinder time (game time / speed: PATH_LIMIT 1h = 648 ticks,
  ~32 s real at every speed); a stop before the first step is no longer a cut; the first give-up of each kind is
  logged with its step and storage; the minute line adds "walks started". Suite 22b 232 / 0, 22c 230 / 2 (the known
  PATCH 47); 102 of 102 mutants caught. In-game check: the run after the memory run.
- **In-game check of 6335ea6 (run 20261203_215629, main fb5296b, 15 min): still 0 items put into storage.** Load
  check PASS, 0 script errors of ours. 504 unloads; left in the backpack 198 (159 none reachable, 15 no storage takes
  it, 24 during a fight); trips: 40 given up "no path" (12 by waits before the first step), 15 cut short at the
  storage, **337 stopped before the first step**; only 8 walks started; 6 items forced on the ground (backpack full of
  items no storage takes). First give-up: a storage 28 blocks away, "connected now: true", no path after the full
  3,600 s of pathfinder time (42 s real). So the limits were not the (only) cause: the drop step's path search does
  not succeed even with time, and most trips are stopped before they walk. task_start_backpack works (127 carried
  items into the backpack at a task start, 0 on the ground). Diagnosis with an offline agent (notes
  item19_bts_zero_stored.md).

## Item 10 (Mods menu Refresh)
`radiant:get_all_mods` (lambda 0x1801c3350 -> 0x1801f8420) copies a vector the engine built at start-up (singleton
+0xC0); it does not rescan the folders. A Refresh button needs an engine-side rescan: larger than a UI button.

## Item 24: fog-of-war skip - NOT worth it (verify run 20261203_202839)
- fow_skip=2 over 38,555 FoW frames: **0 frames unchanged**, so 0 skipped and 0 compared (0 differed, 0 unreadable).
  Every frame has reason `occlusion` (occlusion culling is on for the FoW camera, and its results depend on earlier
  frames, so the design must render); `node` alone would also block 21 % of frames (8,197; 940 M node events, 8,130
  relevant).
- The cost split shows why even a perfect skip would not pay: the FoW draw is **0.196 ms per render**; the other
  **1.92 ms per frame** is the lazy scene-node updates the FoW render's scene query runs first. Those are work the main
  render needs anyway (moved, not saved). Ceiling ~0.2 ms of a 16.3 ms frame (~1 %).
- Verdict: not worth it. fow_skip stays 0 (switch and probe kept, dev only); no fow_skip=1 timing run.

## Item 24: "send msgs" split (msgs_probe, same run)
`process msgs` 0.76 ms per frame on average; its per-second worst frame: median 16.4 ms, p90 34.9 ms (the 1 % lows).
| zone | ms / frame | per-second worst frame median / p90 | calls |
|---|---|---|---|
| end update | 0.23 | 7.4 / 17.1 ms | ~1 per 12 frames (once per server batch) |
| (other, inside process msgs) | 0.29 | 9.0 / 17.7 ms | |
| update object | 0.21 | 6.4 / 11.6 ms | 46 objects per frame |
| lua_table_rebuild | 0.11 | 3.9 / 7.9 ms | 9.6 DataStores per frame |
Next lever (research, not started): what `end update` does once per batch (the single biggest burst). The Lua table
rebuilds are small.

## Item 26: ACE find_equipment_upgrade speed-up - NOT worth it
The plan was an exact hoist inside its per-item scan: the unit's own lookups and the equipped item's value, computed
once per scan instead of per tracked item. That needs a copy of ACE's `is_upgrade_for`, with a span guard. But the
user's game also loads the `citizen_equipment` mod, which overrides `is_upgrade_for` with its own policy
(citizen_equipment/lib/patches.lua:11, equipment_policy, styles; sampler run 20261203_124246). So the guard would
stand down in that game. What is left without the copy (the outer loop's component lookups and lease checks) is a
small share of the ~0.9 ms per session. Dropped.

## 1.1 items 1 + 2 in game: PASS (runs\_settings_gp\20261203_221401, main fb5296b, Modern + Classic)
- Item 2: Gameplay tab sections Stonehearth / **Stonehearth Expanded** / Improved Follow Camera / Citizen Editor 2.0 /
  Cyber's Diplomacy / Armor Expansion 2.0 / Authorized Community Expansion; one section of ours, an accordion panel;
  a click opens it (Speed limit by town size, Unreachable storage warning; labels fit) and closes Stonehearth.
- Item 1: Sound tab ends with our "Stonehearth Expanded" block, "Restore default main menu music" On / Off showing Off
  (nothing saved); set_menu_music 0 -> the title screen's track is stonehearth:music:title_screen, 1 -> ACE's candledark
  event track (applied at once, nothing saved by the test). Screenshots of both tabs in both engines checked.
- Worth it: yes (user-requested items, done). Left: the user's own look in the play test.

## Music stops after long sessions (Beta 4 leftover): likely cause found, not proven yet
- Offline (notes music_stops_findings.md): every effect sound and music track holds an OpenAL source; the game's
  OpenAL Soft 1.15.1 allows 256. The engine keeps up to 200 effect sounds (full ~1.3 min after loading the 200 save).
  When the music changes track and no source is free, SFML's source request fails silently, the track says Playing at
  position 0 forever, and the music channel waits for it to end: silent until the next different recommendation
  (sunrise / sunset, tier change, combat). Lag is not the cause; big colonies are (more sounds, and they lag too).
- Repro run 1 (ALSOFT_CONF + ALSOFT_LOGFILE): the game died at audio start-up in OpenAL32.dll (0xC0000417; 1.15.1 opens
  its log file with fopen mode "wat", which the MSVC CRT rejects). Never set ALSOFT_LOGFILE.
- Repro run 2 (runs\20261203_222147, sources = 215 only, load check PASS): "ran out of sounds!" 37 lines in 15 min
  against 5,900-8,500 in normal runs of the same save, so the source cap was read and effect sounds lost their source
  all the time at 215. The audio log level did not take, so the music stall itself was not seen.
- Proposed fix (not built): al_sources (raise OpenAL's source limit for the game, e.g. 1024, through an alsoft.ini the
  hook points OpenAL at) + music_watchdog (restart a music / ambient track that has no source). Needs a probe run first
  (does normal play pass 256?). Verdict so far: worth it if the probe shows 256 is reached (a silent-music bug in big
  towns); the user can help with one question: do sound effects keep playing when the music stops?

## Ready on branches, not merged yet (merge after the 2-hour run: it holds main's working tree)
| branch | commit | what | checked |
|---|---|---|---|
| unreachable-storage-quick-1-1 | 84ef1cc | Beta 4 leftover: the unreachable-storage warning checks a storage just placed ahead of the slow round: warned ~6-8 s after placing (was up to ~1.5 min in a 74-storage town); warned storages re-checked every 10 s; private storages skipped | offline 71/71 (cases S-W), 15 mutations all FAIL, full suite 116 / 0 / 1 skip; not in game yet (the warning is opt-in, default off) |
| readme-1-1 | d170af3 | player README for 1.1: no "private test" / "this beta" wording, bug reports without an invite (GitHub, or the project's Discord from the title screen), ACE tested up to 0.9.6.22c, the Sound tab's menu-music row | text only; check again at the 1.1 freeze |
| readme-1-1 | 6d1f272 | make_public_tree: first branch is `public` (GitHub layout since 11-28), old parameter names kept as aliases | parse check; test write under %TEMP% after the run |
- Worth it: unreachable-storage lane yes (the warning was too slow to be useful when placing a storage); README +
  make_public_tree yes (release blockers for 1.1, no gameplay effect).
- Not done in the storage item: a storage cut off later by building / mining next to it still waits for the round.
- Settings label leftover ("Unreachable storage warning" touching its diamond): already done (342e59c, in game PASS).
| audio-probe-1-1 | 9a31656 | music stops: `audio_probe=1` (dev only, logging): OpenAL sources live / peak / limit / failed, music tracks without a source, per engine call site | offline 32 + 5 checks on the real openal32.dll (null output): 256 made, the next 20 seen as failed; an ini with `sources = 1024` reads 1024 and holds (fix (A) works in 1.15.1); 8 mutants FAIL; hook build OK |
- Next for the music item: a 60-min probe run on the 200 save at 4x with the stock limit (after the merges). It decides
  whether fix (A) (`al_sources`, raise the limit) is worth building: worth it if live sources reach 256 or a music track
  gets no source; not worth it if the peak stays well under 256.
- All four merged into main 2026-12-04 00:4x (0a0cdc5, 4247d57, 189a2d9, 52d1756); suite on main 116 / 0 / 1 skip; main's
  hook rebuilt 00:43; audio_probe test on main PASS (32 + 5, 8 mutants); features / manifests / 30 smod diffs OK;
  make_public_tree test write (%TEMP%\mpt_test_20261204): public + dev 677 files each, blob ids equal to 52d1756.

## Music stops: PROVEN - OpenAL's 256 sources run out (run 20261204_005405, 200 save 4x, stock limit)
- Live OpenAL sources: 216 after load, slowly up (220-250 at the minute marks, ~+0.6 / min), peak 254 at 47 min, **255
  (= the mono limit) at 51 min**. At 01:45:04 the first music / ambient track got **no source** (255 live, the
  silent-music case); then 10 music tracks without a source by the end (55 with one). Every non-music source comes from
  one engine site (RVA 7d2b01, the effect pool); music from the track ctor (7d9a81).
- After the first failure the probe's counts are upper bounds: tracks without a source make SFML's stream threads hit
  AL errors all the time, and those race with the probe's own alGetError checks (gen "failures" 23,859, of which most
  were real ids deleted later as "made before the probe").
- Verdict: fix (A) `al_sources` (raise the limit, e.g. 1024) **worth it** - the bug happens in under an hour on a big
  town at 4x. Being built on branch al-sources-1-1 (default 1024, needs its own in-game verify run with audio_probe=1:
  limit read back 1024, no failures). The user's question (do effects keep playing when the music stops?) is now only a
  cross-check: the probe shows the cause directly.
- Second sample (combat probe run 20261204_015829, 30 min): peak 255 again inside 30 min, 725 failed source requests
  (sound effects; no music track hit that time).
- Built: al-sources-1-1 (afeedc1 by a fork + 7a7ba74: off by default) merged into main aa55891, main's hook rebuilt
  02:31; offline al_sources test 25 checks + 7 mutants on 3 copies of the real openal32.dll (1024 read back, 1025th
  source fails, the user's own alsoft.ini kept); audio_probe test 40 + 5 checks, 10 mutants. The probe now reads a
  failed request from the ids (exact, no alGetError race) and its lines no longer say "FAILED". Default on = branch
  al-sources-default-on a4096b9 (one line in both ini files), after the verify run and the user's yes.
- **Verify run PASSED** (20261204_023136, main aa55891 + al_sources=1024, audio_probe=1, 60 min, all harness checks
  PASS): OpenAL asked for its config folder once, 5 s after start (the hook installed at 96 ms) and got ours; limit read
  back **1024**; 220,068 sources made, **0 failed**; **66 music tracks, 0 without a source**; 0 script errors of ours.
  Peak 254 live this time (stock runs: 255 = the stock limit, failures right after): the game's own demand tops out at
  ~250-255, just at the stock limit, which is why the music dies only now and then. This run did not need more than
  256; that more than 256 can be made is shown offline (1,024 made, the 1,025th refused). Verdict: **worth it**, default
  on waits for the user's yes (branch al-sources-default-on a4096b9).

## Item 29 (ranged units not kiting): first probe data (run 20261204_015829, 30 min, ACE 0.9.6.22c)
- ACE's combat idle kite thought 7,056 times, chose a destination 1,111 times (16 %). No kite because: no direct path or
  one longer than the weapon range ~45 % (ACE's own rule: walls, fences, a crowded town), already at range-1 or farther
  ~30 %, blocked end point ~4 %, more than 3 above the target ~2 %, friendly target ~2 %.
- Kite runs: 428 started, **92 arrived**; in the two busiest 5-min windows 76 of 106 and 65 of 72 stopped early.
- Party orders (item 18's ACE setting case): 746 given, 0 not given.
- Verdict so far: the no-kite cases are ACE's by-design rules, not our fixes; open question = what stops most kite runs
  early (a new attack chance, the enemy closing in, or one of our combat fixes re-planning). Next step: count the
  stop reasons in the probe (logging only), then compare one run with stonehearth_expanded_ace's combat fixes off.
- Stop reasons (fork, branch combat-probe-kite-stop e4e2754, merged d07721d; run 20261204_033401, 30 min, all checks
  PASS, 0 probe errors; fewer fights this time: 2,559 thinks, 95 runs, 32 arrived): 63 early stops = **attack ready 28**
  (the next shot was ready: kiting ends so the unit shoots - by design; 19 attacks began within 2 s), **attack not ready
  35** (something else ended the run; 12 never took a step), target gone / switched / none 0, cooldowns unreadable 0.
  Runs are short either way (0.4 game s early, 0.5 arrived).
- Verdict: no sign of our fixes cutting kites (no target switches or drops); about half the early stops are ACE's design.
  The other half (attack not ready, some without a step) is open, but 63 stops is a small sample and fights differ a
  lot between runs. Next: a fixed archers-vs-melee test save (the item's plan) rather than more 200-save runs.

## Item 19 backpack: unload action VERIFIED in game (same run 20261204_005405)
- Items put into storage: **346 in 60 min, all by the unload action** (the run before the fix, 20261203_215629: 0 stored
  in 504 unloads). 522 unload trips started, 229 unloads, walk 59.6 blocks per item; trips given up: 8 no path.
- Left in the backpack (per unload): 157 = 104 storages full, 36 none reachable, 17 no storage takes it.
- Task start: 73 carried items put into the backpack, **0 forced on the ground**.
- Still on the ground: **18 forced in 60 min** (16 = the backpack was full of items no storage in town takes, 2 = hands
  with the backpack over capacity). 3 put-away items later put down by a drop. Verdict: worth it (the fix works); the
  18 are the user's call - what should happen to an item no storage takes when the backpack is full (stock: the ground).
