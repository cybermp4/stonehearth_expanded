// clock_wrap_fix core (shared by stonehearth_expanded.cpp and native\test\clock_fix_test.cpp). Engine 1.1.0.949 clocks:
//   0x7A5AC0  clock units: QPC, or timeGetTime() zero-extended when the flag at engine+0x262A4D1 is set
//             ("force_low_res_timer" config, or "QPC doesn't seem reliable; resorting to timeGetTime()" at startup)
//   0x7A5B00  ms: QPC*1000/freq (integer) or timeGetTime(), then ALWAYS truncated to 32 bits (mov eax,eax)
//   0x7A5A10  units -> us: ceil(units * 1e6 / freq) or ms*1000; ScriptHost::get_realtime_us truncates it to 32 bits
// ScriptHost::get_realtime (Lua _host:get_realtime, seconds) = (uint32 ms) / 1000 and get_realtime_us = (uint32 us), so Lua
// real time steps back by 2^32 ms (49.7 days) / 2^32 us (71.6 min) whenever the PC's uptime crosses such a boundary (QPC
// counts from boot). radiant.tick_realtime then moves the Lua real-time tracker back 49.7 days and every Lua real-time
// timer stalls (catalog V-995); persistent_job's maybe_yield (now - last_yield >= 1000) stops yielding for up to 71.6 min.
// The native real-time trackers (Simulation+0x1690 server, client +0xBA0; time_tracker.cpp 0x793F70) get raw timeGetTime()
// each loop iteration and compare uint32 now >= expire, so their timers (LuaThread::sleep_realtime, e.g. the AI
// component's 250 ms sleeps) stall at timeGetTime's wrap (49.7 days of uptime).
#pragma once
#include <stdint.h>
#include <math.h>

// Engine-exact conversions (QPC mode) without the final 32-bit truncation.
static inline uint64_t clk_qpc_to_ms(int64_t q, int64_t freq) { return (uint64_t)((q * 1000) / freq); }   // 0x7A5B00: imul, idiv, ceil (no-op)
static inline uint64_t clk_qpc_to_us(int64_t q, int64_t freq) {                                           // 0x7A5A10
    return (uint64_t)(int64_t)ceil((double)q * 1000000.0 / (double)freq);
}
// Continuity offset: the multiple of 2^32 to subtract so that the extended value equals the truncated one right now.
static inline uint64_t clk_k0(uint64_t full) { return full & 0xFFFFFFFF00000000ull; }

// Extends a 32-bit counter to 64 bits (timeGetTime in the engine's ms mode). Exact while consecutive calls are less than
// 2^31 counts apart (24.8 days for ms); a small step back (never expected) maps back exactly. The first value equals raw.
struct ClkExt { bool init = false; uint32_t lastRaw = 0; uint64_t ext = 0; };
static inline uint64_t clk_extend(ClkExt& s, uint32_t raw) {
    if (!s.init) { s.init = true; s.lastRaw = raw; s.ext = raw; return s.ext; }
    const int32_t d = (int32_t)(raw - s.lastRaw);
    s.ext = (uint64_t)((int64_t)s.ext + d); s.lastRaw = raw;
    return s.ext;
}

// Native real-time tracker clock domain. A tracker seen fresh (stored now == 0, i.e. never updated: a new Simulation or
// client) gets its own domain: kClkTrackerStart + ms since that first update, so it wraps only after ~49.5 days of that
// tracker's lifetime instead of at the PC's next 49.7-day boundary. Timers are tracker-relative (expire = tracker now +
// duration, 0x794600), so only the epoch changes. A tracker already running on raw timeGetTime when first seen (it started
// before the hook was installed) keeps the raw domain: switching it would step its time back.
static const uint32_t kClkTrackerStart = 0x01000000u;   // 4.66 h: timers queued before the first update still fire at once
struct ClkDomain { uint64_t owner = 0; bool own = false; uint32_t raw0 = 0; };
// Returns the value to pass to the tracker update; *sight = true when this call (re)decided the domain.
static inline uint32_t clk_tracker_now(ClkDomain& s, uint64_t tracker, uint32_t storedNow, uint32_t raw, bool* sight) {
    *sight = false;
    if (tracker != s.owner || storedNow == 0) {             // first sight, or a fresh tracker (possibly at the same address);
        s.owner = tracker; s.own = storedNow == 0; s.raw0 = raw; *sight = true;   // own domain: now >= kClkTrackerStart > 0 after
    }
    return s.own ? kClkTrackerStart + (raw - s.raw0) : raw;
}
