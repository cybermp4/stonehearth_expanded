// lt_guard.h - lt_uaf_guard (features.ini; 0 = off, nothing installed; 1 = guard): a stock-engine use-after-free of an AI
// LuaThread in the two ExecutionFrame callback wrappers that keep a raw LuaThread* from install time - utility-changed
// (lambda cb68e7ef, operator() 0x100AFE0: crashes rs4xe2 2026-11-20, run 20261203_212421) and think-progress (lambda
// fdad3fc7, operator() 0x100C460: crash run 20261205_062550) - lua_status+0 on a coroutine pointer read from reused memory.
// Logic: lt_guard_core.h; RE and exactness: docs\stock_bug_guards.md "Guard lt_uaf_guard".
//   - LuaThread::LuaThread 0xF85560 (after it returns): the object joins the live set.
//   - LuaThread::~LuaThread 0xF85AE0 (before it runs; the memory is freed after it): the object leaves the set; its id and
//     name (tostring(entity)) go to a ring of the last 1024 freed threads.
//   - the wrappers 0x100AFE0 and 0x100C460: a captured thread (+0x40) that is not null and not live -> the notification is
//     dropped (the engine's wrapper does not run: no is_running on freed memory, no post). Null or live -> the engine's
//     wrapper.
// Install, two steps (ltg::install_set): every byte the guard relies on is compared first (lt_guard_core.h kSpans + the
// four prologues). Step 1, ltg_install_set, at the first point of init_thread before its 3 s wait (until 2026-12-05 it
// came after the wait, among ~30 other detours, and a fast load had made LuaThreads before it - REFUSED, guard off): the
// dtor hook, then the ctor hook, then the engine's LuaThread id counter must show that every LuaThread made so far went
// through the ctor hook. Step 2, ltg_install_wrappers, with the other detours: the wrappers, only over a proven set. Any
// failure: REFUSED / OFF in hook.log, the wrappers stay stock. The same count is checked again every minute
// (ltg::gap_stable): LuaThreads made without the hook -> the guard stops dropping (stock).
// Counters: hook.log once a minute (lt_uaf_guard: ..., per wrapper), the first 5 drops of each wrapper with the frame's
// details, summary.txt rows. Included by stonehearth_expanded.cpp after install_hook() / logf() / ms_since_start().
#pragma once
#include "lt_guard_core.h"

static ltg::Guard g_ltg;
static volatile bool g_ltgOn;                              // at least one wrapper hook is live
static volatile bool g_ltgUtilOn, g_ltgProgOn;             // the utility-changed / think-progress wrapper hook is live
static ltg::ctor_fn g_ltgCtorOrig;
static ltg::dtor_fn g_ltgDtorOrig;
static ltg::notify_fn g_ltgNotifyOrig;
static ltg::progress_fn g_ltgProgOrig;
static volatile LONG g_ltgDropLogged[ltg::kPathCount];     // per wrapper
static const LONG kLtgDropLogMax = 5;

static void* ltg_alloc(size_t bytes) { return VirtualAlloc(nullptr, bytes, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE); }   // zeroed
static void ltg_free(void* p, size_t) { if (p) VirtualFree(p, 0, MEM_RELEASE); }

// id and name of a LuaThread (name = std::string at +0x58: 16-byte buffer / pointer, size +0x10, capacity +0x18)
static bool ltg_read_thread_seh(uintptr_t t, int32_t* id, char* name, size_t cap, size_t* len) {
    *id = 0; *len = 0; if (cap) name[0] = 0;
    __try {
        *id = *(const int32_t*)(t + ltg::kThreadId);
        const uint8_t* s = (const uint8_t*)(t + ltg::kThreadName);
        const uint64_t size = *(const uint64_t*)(s + 0x10), scap = *(const uint64_t*)(s + 0x18);
        if (size > scap || scap > (1ull << 20)) return true;   // not a string: id only
        const char* p = scap > 15 ? *(const char* const*)s : (const char*)s;
        size_t n = (size_t)size < cap - 1 ? (size_t)size : cap - 1;
        for (size_t i = 0; i < n; i++) { char c = p[i]; name[i] = (c >= 32 && c < 127) ? c : '?'; }
        name[n] = 0; *len = n;
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { name[0] = 0; *len = 0; return false; }
}
static bool ltg_read_u64_seh(uintptr_t a, uint64_t* v) { __try { *v = *(const uint64_t*)a; return true; } __except (EXCEPTION_EXECUTE_HANDLER) { return false; } }
static void ltg_read_cstr_seh(uintptr_t p, char* out, size_t cap) {
    out[0] = 0;
    if (!p) return;
    __try {
        size_t i = 0;
        for (; i + 1 < cap; i++) { char c = ((const char*)p)[i]; if (!c) break; out[i] = (c >= 32 && c < 127) ? c : '?'; }
        out[i] = 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) { out[0] = 0; }
}

static void* hk_ltg_ctor(void* self) { return ltg::made(g_ltg, self, g_ltgCtorOrig); }
static void hk_ltg_dtor(void* self) {
    int32_t id = 0; char name[48]; size_t len = 0;
    ltg_read_thread_seh((uintptr_t)self, &id, name, sizeof(name), &len);
    ltg::freed(g_ltg, self, id, name, len, (uint32_t)ms_since_start(), g_ltgDtorOrig);
}

// the first kLtgDropLogMax drops of each wrapper, logged at once (server thread; reads only, under SEH): which thread was
// freed, and the frame - its own thread (+0x48) tells (a) installed while another entity's thread was current, from (b) the
// frame outlived its own thread. The frame has no debug route in this build (the ctor ignores it); its activity and the
// threads' names (tostring(entity)) identify it. The inner callback's vtable says which installer made the wrapper.
// stateName: the think-progress state ("ready" / "unready" / "rejected"), null for utility-changed.
static void ltg_note_drop(const uint8_t* cap, ltg::Path path, const char* stateName) {
    const LONG k = InterlockedIncrement(&g_ltgDropLogged[path]);
    if (k > kLtgDropLogMax) return;
    uint64_t thread = 0, frame = 0, impl = 0, implVt = 0, frameThread = 0, actPtr = 0;
    ltg_read_u64_seh((uintptr_t)(cap + ltg::kCapThread), &thread);
    ltg_read_u64_seh((uintptr_t)(cap + ltg::kCapFrame), &frame);
    if (ltg_read_u64_seh((uintptr_t)(cap + 0x38), &impl) && impl) ltg_read_u64_seh((uintptr_t)impl, &implVt);
    char act[64] = "";
    if (frame) {
        ltg_read_u64_seh((uintptr_t)(frame + ltg::kFrameThread), &frameThread);
        if (ltg_read_u64_seh((uintptr_t)(frame + ltg::kFrameActivity), &actPtr)) ltg_read_cstr_seh((uintptr_t)actPtr, act, sizeof(act));
    }
    char what[64];
    if (path == ltg::kPathProgress) {
        char st[24]; ltg_read_cstr_seh((uintptr_t)stateName, st, sizeof(st));
        _snprintf_s(what, sizeof(what), _TRUNCATE, "think-progress notification '%s'", st);
    } else _snprintf_s(what, sizeof(what), _TRUNCATE, "utility-changed notification");
    const uint32_t nowMs = (uint32_t)ms_since_start();
    char deadTxt[160];
    ltg::DeadRec d;
    if (g_ltg.dead_info((uintptr_t)thread, &d))
        _snprintf_s(deadTxt, sizeof(deadTxt), _TRUNCATE, "freed %.1f s ago, was id %d '%s'", (nowMs - d.freedMs) / 1000.0, d.id, d.name);
    else _snprintf_s(deadTxt, sizeof(deadTxt), _TRUNCATE, "not among the last %u freed threads", ltg::kDeadRing);
    char ownTxt[200];
    if (!frameThread) _snprintf_s(ownTxt, sizeof(ownTxt), _TRUNCATE, "none");
    else if (frameThread == thread) _snprintf_s(ownTxt, sizeof(ownTxt), _TRUNCATE, "the same freed thread -> case (b): the frame outlived its own thread");
    else if (g_ltg.live((uintptr_t)frameThread)) {
        int32_t id = 0; char nm[48]; size_t len = 0;
        ltg_read_thread_seh((uintptr_t)frameThread, &id, nm, sizeof(nm), &len);
        _snprintf_s(ownTxt, sizeof(ownTxt), _TRUNCATE, "%p, live, id %d '%s' -> case (a): installed while another thread was current",
                    (void*)frameThread, id, nm);
    } else {
        ltg::DeadRec o;
        if (g_ltg.dead_info((uintptr_t)frameThread, &o))
            _snprintf_s(ownTxt, sizeof(ownTxt), _TRUNCATE, "%p, freed too (id %d '%s') -> the frame outlived both", (void*)frameThread, o.id, o.name);
        else _snprintf_s(ownTxt, sizeof(ownTxt), _TRUNCATE, "%p, not live and not in the freed ring", (void*)frameThread);
    }
    const uintptr_t eng = g_engBase;
    const bool vtInEng = implVt >= eng && implVt < eng + kEngineSizeOfImage;
    logf("lt_uaf_guard: DROPPED %s %ld: captured LuaThread %p (%s); frame %p, activity '%s', own thread %s; "
         "inner callback vtable %s0x%llX",
         what, k, (void*)thread, deadTxt, (void*)frame, act, ownTxt, vtInEng ? "stonehearthd+" : "",
         (unsigned long long)(vtInEng ? implVt - eng : implVt));
}
static void hk_ltg_notify(void* cap, void* L) {
    if (ltg::notify(g_ltg, cap, L, g_ltgNotifyOrig) == ltg::kDead) ltg_note_drop((const uint8_t*)cap, ltg::kPathUtility, nullptr);
}
static void hk_ltg_progress(void* cap, void* L, const char* name, void* obj) {
    if (ltg::progress(g_ltg, cap, L, name, obj, g_ltgProgOrig) == ltg::kDead) ltg_note_drop((const uint8_t*)cap, ltg::kPathProgress, name);
}

// every byte the guard relies on (kSpans), compared at both steps: other features' detours go in between them
static bool ltg_spans_ok(const uint8_t* eng) {
    for (size_t i = 0; i < ltg::kSpanCount; i++) {
        const ltg::Span& s = ltg::kSpans[i];
        if (memcmp(eng + s.rva, s.bytes, s.len) != 0) { logf("REFUSED lt_uaf_guard: %s differs from build 1.1.0.949 -> OFF", s.what); return false; }
    }
    return true;
}
static ltg::SetResult g_ltgSet = ltg::kSetNotTried;
static int32_t g_ltgIdAtSet;
static double g_ltgSetAgeMs = -1;
static bool ltg_hook_dtor(void* eng) {
    const ltg::SiteSpec& sd = ltg::kSiteDtor;
    return install_hook((uint8_t*)eng + sd.rva, sd.expect, sd.stolen, (void*)hk_ltg_dtor, sd.name, (void**)&g_ltgDtorOrig) != nullptr;
}
static bool ltg_hook_ctor(void* eng) {
    const ltg::SiteSpec& sc = ltg::kSiteCtor;
    return install_hook((uint8_t*)eng + sc.rva, sc.expect, sc.stolen, (void*)hk_ltg_ctor, sc.name, (void**)&g_ltgCtorOrig) != nullptr;
}
static int32_t ltg_id_counter(void* eng) { return *(volatile const int32_t*)((uint8_t*)eng + ltg::kRvaIdCounter); }

// Step 1 (stonehearth_expanded.cpp init_thread, before its 3 s wait, in every start mode): the live set - the LuaThread
// dtor + ctor hooks and the id counter proof (ltg::install_set). ageMs = process age now (logged).
static void ltg_install_set(uint8_t* eng, double ageMs) {
    if (!g_feat.ltUafGuard) return;
    if (!ltg_spans_ok(eng)) return;
    g_ltgSetAgeMs = ageMs;
    const ltg::SetOps ops = { eng, ltg_hook_dtor, ltg_hook_ctor, ltg_id_counter };
    g_ltgSet = ltg::install_set(g_ltg, 4096, ltg_alloc, ltg_free, ops, &g_ltgIdAtSet);
    const int64_t seen = g_ltg.st.made + g_ltg.st.ctorThrew;
    switch (g_ltgSet) {
    case ltg::kSetOn:
        logf("lt_uaf_guard: live LuaThread set ON %.0f ms after process start (dtor + ctor hooked; engine id counter %d, %lld "
             "LuaThread(s) seen by the hook = all of them); the wrappers follow with the other hooks", ageMs, g_ltgIdAtSet, (long long)seen);
        break;
    case ltg::kSetNoMemory: logf("REFUSED lt_uaf_guard: no memory for the live LuaThread set -> OFF"); break;
    case ltg::kSetDtorFailed: logf("lt_uaf_guard: OFF (the LuaThread dtor hook failed)"); break;
    case ltg::kSetCtorFailed: logf("lt_uaf_guard: OFF (the LuaThread ctor hook failed; the dtor hook only keeps the set)"); break;
    case ltg::kSetUntracked:
        logf("REFUSED lt_uaf_guard: %lld LuaThread(s) were made before the ctor hook (engine id counter %d, %lld seen by the hook, "
             "%.0f ms after process start) -> OFF (they would look freed)", (long long)((int64_t)g_ltgIdAtSet - ltg::kIdCounterStart - seen),
             g_ltgIdAtSet, (long long)seen, ageMs);
        break;
    default: break;
    }
}

// Step 2 (with the other detours, after the wait): the two wrappers, only over a set step 1 proved
static void ltg_install_wrappers(uint8_t* eng) {
    if (!g_feat.ltUafGuard || !ltg::may_hook_wrappers(g_ltgSet)) return;   // step 1 logged why
    if (!ltg_spans_ok(eng)) return;                       // the set keeps running, unused
    const int32_t idNow = ltg_id_counter(eng);
    // the two wrappers, each on its own: one failing leaves the other (and the set) working
    const ltg::SiteSpec& sn = ltg::kSiteNotify;
    g_ltgUtilOn = install_hook(eng + sn.rva, sn.expect, sn.stolen, (void*)hk_ltg_notify, sn.name, (void**)&g_ltgNotifyOrig) != nullptr;
    const ltg::SiteSpec& sp = ltg::kSiteProgress;
    g_ltgProgOn = install_hook(eng + sp.rva, sp.expect, sp.stolen, (void*)hk_ltg_progress, sp.name, (void**)&g_ltgProgOrig) != nullptr;
    g_ltgOn = g_ltgUtilOn || g_ltgProgOn;
    logf("lt_uaf_guard (drop utility-changed and think-progress notifications whose captured LuaThread was freed; live-thread "
         "set, %zu slots): %s - utility-changed wrapper %s, think-progress wrapper %s (engine id counter %d at install; live set "
         "since %.0f ms after process start, id counter %d then; %zu live, %lld made, %lld freed)",
         g_ltg.set.cap, g_ltgOn ? "ON" : "OFF (both wrapper hooks failed)", g_ltgUtilOn ? "hooked" : "NOT hooked (stock)",
         g_ltgProgOn ? "hooked" : "NOT hooked (stock)", idNow, g_ltgSetAgeMs, g_ltgIdAtSet, g_ltg.live_count(),
         (long long)g_ltg.st.made, (long long)g_ltg.st.freed);
}

static int64_t g_ltgGapBefore;
static void ltg_log() {                                    // snapshot thread, every minute
    if (!g_ltgOn) return;
    const ltg::Stats& s = g_ltg.st;
    // every LuaThread still made through the hook? (hook counts first, then the engine's counter: a ctor in flight shows as
    // a short-lived positive gap; see ltg::gap_stable)
    const int64_t seen = s.made + s.ctorThrew;
    const int32_t idNow = *(volatile const int32_t*)(g_engBase + ltg::kRvaIdCounter);
    const int64_t gap = (int64_t)idNow - ltg::kIdCounterStart - seen;
    if (!g_ltg.untrusted && ltg::gap_stable(gap, g_ltgGapBefore)) {
        g_ltg.distrust();
        logf("lt_uaf_guard: %lld LuaThread(s) made without the ctor hook (engine id counter %d, %lld seen by the hook, two "
             "minutes in a row) -> the guard stops dropping: every notification goes to the engine from now on", (long long)gap, idNow,
             (long long)seen);
    }
    g_ltgGapBefore = gap;
    char util[256], prog[256];
    const ltg::PathStats& u = s.util;
    const ltg::PathStats& p = s.prog;
    if (g_ltgUtilOn)
        _snprintf_s(util, sizeof(util), _TRUNCATE, "%lld with a captured thread (%lld live -> engine, %lld DROPPED: thread freed, %lld "
                    "-> engine while the guard was not trusted), %lld without one (engine)", (long long)u.checked, (long long)u.passedLive,
                    (long long)u.dropped, (long long)u.passedBroken, (long long)u.nullCap);
    else _snprintf_s(util, sizeof(util), _TRUNCATE, "not hooked (stock)");
    if (g_ltgProgOn)
        _snprintf_s(prog, sizeof(prog), _TRUNCATE, "%lld with a captured thread (%lld live -> engine, %lld DROPPED: thread freed, %lld "
                    "-> engine while the guard was not trusted), %lld without one (engine)", (long long)p.checked, (long long)p.passedLive,
                    (long long)p.dropped, (long long)p.passedBroken, (long long)p.nullCap);
    else _snprintf_s(prog, sizeof(prog), _TRUNCATE, "not hooked (stock)");
    logf("lt_uaf_guard: %zu live LuaThreads (%lld made, %lld freed, %lld ctors threw); utility-changed notifications: %s; "
         "think-progress notifications: %s; erase misses %lld, duplicate inserts %lld, ctor / dtor off the first thread %lld%s%s",
         g_ltg.live_count(), (long long)s.made, (long long)s.freed, (long long)s.ctorThrew, util, prog, (long long)s.eraseMiss,
         (long long)s.dupInsert, (long long)s.foreign,
         g_ltg.set.broken ? "; SET BROKEN (no memory): every notification goes to the engine" : "",
         g_ltg.untrusted ? "; UNTRUSTED (LuaThreads made without the hook): every notification goes to the engine" : "");
}
static void ltg_summary(FILE* f) {                         // summary.txt rows (nothing when off)
    if (!g_ltgOn) return;
    const ltg::Stats& s = g_ltg.st;
    // lt_uaf_checked .. lt_uaf_passed_broken = the utility-changed wrapper (row names from before the second wrapper)
    fprintf(f, "lt_uaf_guard\t1\nlt_uaf_live_threads\t%zu\nlt_uaf_made\t%lld\nlt_uaf_freed\t%lld\nlt_uaf_checked\t%lld\nlt_uaf_dropped\t%lld\n"
               "lt_uaf_null_capture\t%lld\nlt_uaf_passed_broken\t%lld\nlt_uaf_erase_miss\t%lld\nlt_uaf_foreign\t%lld\n"
               "lt_uaf_ctor_threw\t%lld\nlt_uaf_untrusted\t%d\nlt_uaf_set_broken\t%d\n",
            g_ltg.live_count(), (long long)s.made, (long long)s.freed, (long long)s.util.checked, (long long)s.util.dropped,
            (long long)s.util.nullCap, (long long)s.util.passedBroken, (long long)s.eraseMiss, (long long)s.foreign,
            (long long)s.ctorThrew, g_ltg.untrusted ? 1 : 0, g_ltg.set.broken ? 1 : 0);
    fprintf(f, "lt_uaf_utility_hooked\t%d\nlt_uaf_progress_hooked\t%d\nlt_uaf_progress_checked\t%lld\nlt_uaf_progress_dropped\t%lld\n"
               "lt_uaf_progress_null_capture\t%lld\nlt_uaf_progress_passed_broken\t%lld\n",
            g_ltgUtilOn ? 1 : 0, g_ltgProgOn ? 1 : 0, (long long)s.prog.checked, (long long)s.prog.dropped, (long long)s.prog.nullCap,
            (long long)s.prog.passedBroken);
    fprintf(f, "lt_uaf_set_age_ms\t%.0f\nlt_uaf_set_id_counter\t%d\n", g_ltgSetAgeMs, g_ltgIdAtSet);   // step 1: when, counter then
}
