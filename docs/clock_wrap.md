# 32-bit clock wraps (catalog V-995) and `clock_wrap_fix`

Engine 1.1.0.949, from the decompile and disassembly. Branch `clock-wrap`. The switch is off by default.

## Where the engine wraps

| Clock | Code | Wraps after | Effect at the wrap |
|---|---|---|---|
| Lua `_host:get_realtime()` (seconds) | `ScriptHost::get_realtime` 0xC60C20 → 0x7A5B00: ms = QPC·1000/freq (or `timeGetTime`), then `mov eax,eax` at 0x7A5B52 | 2^32 ms = **49.7 days of PC uptime**, in QPC mode too (QPC counts from boot) | `radiant.tick_realtime` (radiant/modules/timer.lua) adds a delta of −4,294,967 s, so the Lua real-time tracker's `now` steps back 49.7 days. `TimeTracker:set_now` processes no bucket until `now` climbs back, and new timers land in the old, far-ahead bucket. **Every Lua real-time timer stalls**, e.g. AI path backoff (`find_path_to_entity` start timer) and `set_realtime_interval`. The tracker sits in `radiant._sv`, so a save made after the wrap carries the stall. |
| Lua `_host:get_realtime_us()` | 0xC60C60: `(uint32)` of ceil(QPC·1e6/freq), `mov eax,eax` at 0xC60C71 | 2^32 µs = **71.6 min of uptime** | radiant/controllers/persistent_job.lua `maybe_yield` (`now - last_yield >= 1000`) sees a negative difference, so the persistent job running at that moment never yields again and finishes its remaining work in one frame. Only the building-plan pipeline uses persistent jobs: `persistent_job_sequence` "building plan" (blueprint → building pieces → dependencies → plan jobs; ACE patches two of them). So this is **a one-off hitch, about a 0.1–2 % chance per building placed** (plan wall time over 71.6 min), as long as the rest of that plan's CPU work. It is **not a recurring stutter**. The next job in the sequence resets `last_yield` and runs normally. |
| Native real-time trackers (time_tracker.cpp) | the server loop 0x76BD30 calls `timeGetTime()` at 0x76BEC5 → 0x793F70(Simulation+0x1690); the client loop does the same at 0x261EF4 → +0xBA0. `uint32 now`, a timer fires when `!(now < expire)`, `expire = now + duration` (0x794600) | 49.7 days of uptime | A timer whose expiry lands between the last update before the wrap and 2^32 never fires. Users: `LuaThread::sleep_realtime` (ai_component.lua:542 sleeps 250 ms), TopologyService, compound-action checks. Offline model: 10.5 % of sleeping AI threads stop waking at a wrap. |
| Frame deadlines (Simulation+0x1308 …) | 0x7A5AC0: QPC (64-bit, fine) or, in the engine's `timeGetTime` mode, zero-extended `timeGetTime` | 49.7 days, **only in `timeGetTime` mode** | The deadline never expires and the server loop stalls. That mode needs `force_low_res_timer` or the startup check "QPC doesn't seem reliable; resorting to timeGetTime()" (0x7A5E70). **Not covered**: the hook logs which mode is active. |

## The fix (`clock_wrap_fix=1`)

1. **Lua clocks**: `get_realtime` and `get_realtime_us` are replaced. They return the engine's own ms / µs value computed the same way, but without the 32-bit truncation, minus a multiple of 2^32 fixed at the first call. The first value equals what the original returned, and values keep counting past 2^32. In `timeGetTime` mode the source is `timeGetTime` extended to 64 bits, under a lock.
2. **Native real-time trackers**: the two `call [timeGetTime]` sites become `call relay; nop`. The relay passes the tracker. A tracker first seen fresh (`now == 0`) counts from 4.66 h in its own domain, so it wraps only after about 49.5 days of game uptime. Timers are tracker-relative, so only the epoch changes. A tracker already running on raw `timeGetTime` when the hook installs keeps that domain (logged).

**Exact:** before a 32-bit boundary every value is identical to the original's, except a fresh tracker's epoch. A fresh tracker is the same as one created on a PC that booted 4.7 h earlier.

**Not covered by the hook:**
- `timeGetTime`-mode frame deadlines;
- the client tracker, if it started before the hook installed;
- saves that already carry the stall (handled by the Lua repair below).

## The save repair (`stonehearth_expanded_bugfix` guard `clock_repair`, default on; `mods.stonehearth_expanded_bugfix.clock_repair = false` turns it off)

It replaces radiant's `TimeTracker:increment_now` (time_tracker_controller.lua:129-132), and only if it is the stock function. `increment_now` is called only by `radiant.tick_realtime`, so only the real-time tracker is affected.
1. A negative delta counts as 0. Real time never goes back, except at this wrap, so this also guards a live wrap without the native fix.
2. A tracker whose `now` is behind its last processed bucket resumes at that bucket. A consistent tracker always has `_last_bucket_processed == floor(_now / bucket size)` after `set_now`, so this state only exists after a wrap, e.g. in a save made after one. Timers set before the wrap fire at their right relative times, and timers queued during the stall fire at once (they were overdue).

On a consistent tracker it is stock's `increment_now` plus one comparison. It stands down if AOC is installed. It logs:
- `clock_repair: applied`;
- `patched code is running` on the first frame;
- one line per hold or repair.

Offline test `tools\luarun\tests\clock_repair_test.lua` (the real stock tracker and the real `stonehearth_expanded_bugfix_server.lua`, on the original `lua-5.1.5.dll` and on our build):
- **A** (no wrap, random timer workloads): 40 workloads, 429,877 fires; the fire log is identical to stock's.
- **B** (a live wrap): stock fires 0 timers after the wrap; patched fires the 250 ms chain 2,099 times and the 1 s interval 536 times in 9 min, with one hold line.
- **C** (a save made 60 s after the wrap, loaded with the repair): repaired once; the chain fires again 1 frame after loading; a 120 s timer set 30 s before the wrap fires 90 s after the resume (frame 4201, expected about 4200).
- **D**: off, AOC installed and moved-stock cases are not applied.

`missing_effect_test.lua` still passes; its log check now searches for the line instead of a fixed position.

## Offline test (`native\test\clock_fix_test.cpp`)

It runs the stock `time_tracker_controller.lua` with the original game `lua-5.1.5.dll` and a copy of `radiant.tick_realtime`. A fake QPC starts 60 s before the 2nd 49.7-day boundary.

| Test | Original | Fixed |
|---|---|---|
| 250 ms backoff chain: fires before / after the wrap (9 min) | 239 / **0** | 239 / 2,160 |
| 1 s interval: fires before / after the wrap | 59 / **0** | 59 / 540 |
| Tracker `now` | jumps back −4,294,967 s | monotonic |
| Native tracker model (200 runs × 64 `sleep_realtime` threads, 40–70 ms frames) | stalled threads in 183 runs (10.5 % of threads) | 0 |

Also checked:
- the 64-bit extension over 200k random steps;
- the engine-exact ms/µs conversions at 4 QPC frequencies, equal to the engine's 32-bit values before the boundary.

Build: scratchpad `clocktest\run.ps1` (cl /O2, below-normal priority).
