// lt_guard_core.h - lt_uaf_guard logic with no engine dependency (hook\test\lt_guard_test.cpp builds it offline).
// The engine side (hooks, install, logs) is lt_guard.h; the mechanism and the RE are in docs\stock_bug_guards.md
// ("Guard lt_uaf_guard").
//
// What it guards (stonehearthd.dll 1.1.0.949, TDS 0x5C33BC76):
//  - ExecutionFrame callbacks installed through FUN_181050090 (ExecutionFrame::set_utility_changed_cb 0x104FF90 and the
//    native child-frame path 0x10A90E0) are wrapped in lambda cb68e7ef: { std::function inner (0x40 B, impl at +0x38),
//    LuaThread* thread (+0x40, the thread current at install, a RAW pointer: no reference held), ExecutionFrame* frame
//    (+0x48) }.
//  - Its operator() 0x100AFE0 (rcx = the lambda, rdx = L): thread null or LuaThread::is_running(thread, L) -> call inner(L);
//    else -> 0xF8CAC0 posts a copy into the thread through LuaThread::interrupt 0xF8B8B0.
//  - Think-progress callbacks (ExecutionFrame::set_think_progress_cb 0x104DD00 and the CompoundAction paths 0x10A7FC0,
//    0x10B0C30, 0x10B27F0, all through 0x104DE00 -> 0xFF7830) are wrapped the same way in lambda fdad3fc7 (same layout:
//    inner std::function +0x00, thread +0x40 = get_current_thread at install, frame +0x48). Its operator() 0x100C460
//    (rcx = the lambda, rdx = L, r8 = the state name "ready" / "unready" / "rejected", r9 = luabind::object* - a
//    reference: std::function::operator() 0x100E760 owns and unrefs it after the call) does the same test at 0x100CF7B:
//    thread null or running -> inner(L, frame, name, obj) at 0x100D846; else (debug-level log lines only) -> builds lambda
//    93ed80a8 and posts it through 0xF8CAC0 at 0x100D83C. Crash run 20261205_062550: lua_status on 0xC066A00000000000.
//  - A LuaThread is freed by _Ref_count<LuaThread>::_Destroy 0xF18E10 (dtor 0xF85AE0, then free 0x1D00 bytes) when Lua
//    collects its userdata, so the raw pointer can outlive it: is_running then reads co = thread+0x18 from reused memory
//    (crashes rs4xe2 2026-11-20 and 20261203_212421: lua_status on 0x79616C707369642E ".display" / 0x4044000000000000).
//  - No other engine closure keeps a LuaThread* from install time: get_current_thread 0xF8B730 has 10 call sites and
//    only these two installers store its result (the rest are asserts, id logs and the current thread itself); every
//    other is_running / post caller reads the frame's or unit's own thread (ExecutionFrame+0x48, ExecutionUnit+0x40).
// The guard keeps the set of LIVE LuaThread objects (inserted after the ctor 0xF85560 returns, erased when the dtor
// 0xF85AE0 starts, i.e. before the memory is freed) and drops a notification whose captured thread is not in the set.
// Exactness (RE in the doc): for every LuaThread that reaches the free, stock's own post path discards the call -
// interrupt returns at 0xF8B8EC when finished (+0x40, set by has_finished 0xF8E9AB, which also clears co at 0xF8EA95),
// and discards it too when co is null or dead - so the drop is what stock does whenever it does not read freed memory.
// Both wrappers reach that post path for a not-running thread, so the same argument covers both.
// The set is only usable if every LuaThread went through the ctor hook: its hooks go in before the engine can start Lua
// (install_set at the end), the wrappers later.
#pragma once
#include <windows.h>
#include <cstdint>
#include <cstring>

namespace ltg {

// ---- engine layout (read by lt_guard.h; the test builds synthetic objects with it)
static const uint32_t kCapThread = 0x40, kCapFrame = 0x48;      // lambda cb68e7ef and lambda fdad3fc7 captures
static const uint32_t kThreadId = 0x10, kThreadCo = 0x18, kThreadFinished = 0x40, kThreadName = 0x58;   // LuaThread
static const uint32_t kThreadSize = 0x1D00;                     // operator new(0x1D00) at 0xF0F5D0, free(.., 0x1D00) at 0xF18E34
static const uint32_t kFrameActivity = 0x40, kFrameThread = 0x48;   // ExecutionFrame (ctor 0xFFD8F0: +0x40 interned
                                                                    // activity, +0x48 = the LuaThread& it was made with)
static const uint32_t kRvaIdCounter = 0x2400A18;                // int next LuaThread id (static 1, ++ in the ctor only)
static const int32_t kIdCounterStart = 1;

// ---- the patch sites and the code they rely on (verified byte for byte at install; the test checks them against the file)
struct SiteSpec { uint32_t rva; uint8_t expect[16]; uint8_t stolen; const char* name; };
// LuaThread::LuaThread() (this) -> this. 48 89 4C 24 08 | 57 = 6 bytes, no RIP-relative operand.
static const SiteSpec kSiteCtor = { 0xF85560, {0x48,0x89,0x4C,0x24,0x08,0x57,0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0xFE}, 6,
                                    "LuaThread::LuaThread (lt_uaf_guard)" };
// LuaThread::~LuaThread() (this). 48 8B C4 | 55 | 41 56 | 41 57 = 8 bytes (the following lea rbp,[rax-58h] uses rax = rsp at entry)
static const SiteSpec kSiteDtor = { 0xF85AE0, {0x48,0x8B,0xC4,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x68,0xA8,0x48,0x81,0xEC,0x40}, 8,
                                    "LuaThread::~LuaThread (lt_uaf_guard)" };
// lambda cb68e7ef operator()(lua_State*) const. 48 8B C4 | 57 | 48 81 EC B0 00 00 00 = 11 bytes.
static const SiteSpec kSiteNotify = { 0x100AFE0, {0x48,0x8B,0xC4,0x57,0x48,0x81,0xEC,0xB0,0x00,0x00,0x00,0x48,0xC7,0x44,0x24,0x20}, 11,
                                      "utility-changed callback wrapper (lt_uaf_guard)" };
// lambda fdad3fc7 operator()(lua_State*, const char*, luabind::object&). 4C 89 4C 24 20 (mov [rsp+20h],r9) = 5 bytes,
// rsp-relative only: in the trampoline it writes the home slot of the call from the detour, as at the real entry.
static const SiteSpec kSiteProgress = { 0x100C460, {0x4C,0x89,0x4C,0x24,0x20,0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x54,0x24,0x10,0x48}, 5,
                                        "think-progress callback wrapper (lt_uaf_guard)" };
struct Span { uint32_t rva; uint16_t len; const uint8_t* bytes; const char* what; };
// the whole wrapper 0x100AFE0..0x100B0A4 (rel32 calls only: no relocation inside): +0x40 null test, is_running thunk 0x337A3,
// +0x48 frame read, the post thunk 0x3B868, the direct-call path through the inner std::function's impl at +0x38
static const uint8_t kWrapBody[] = {
    0x48,0x8B,0xC4,0x57,0x48,0x81,0xEC,0xB0,0x00,0x00,0x00,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48,0x89,0x58,0x10,
    0x48,0x89,0x70,0x18,0x48,0x8B,0xFA,0x48,0x8B,0xD9,0x48,0x8B,0x49,0x40,0x48,0x85,0xC9,0x74,0x60,0xE8,0x93,0x87,0x02,0xFF,
    0x84,0xC0,0x75,0x57,0x48,0x8B,0x73,0x48,0x48,0x8D,0x44,0x24,0x28,0x48,0x89,0x84,0x24,0xC0,0x00,0x00,0x00,0x48,0xC7,0x44,
    0x24,0x60,0x00,0x00,0x00,0x00,0x48,0x8B,0x4B,0x38,0x48,0x85,0xC9,0x74,0x0F,0x48,0x8B,0x01,0x48,0x8D,0x54,0x24,0x28,0xFF,
    0x10,0x48,0x89,0x44,0x24,0x60,0x48,0x89,0x74,0x24,0x68,0x48,0x8D,0x54,0x24,0x28,0x48,0x8D,0x4C,0x24,0x70,0xE8,0xFC,0x91,
    0x03,0xFF,0x4C,0x8B,0xC0,0x48,0x8B,0xD7,0x48,0x8B,0x4B,0x40,0xE8,0xFF,0x07,0x03,0xFF,0xEB,0x25,0x48,0x89,0xBC,0x24,0xC0,
    0x00,0x00,0x00,0x48,0x8B,0x4B,0x38,0x48,0x85,0xC9,0x75,0x06,0xE8,0x04,0xAA,0x07,0xFF,0xCC,0x48,0x8B,0x01,0x48,0x8D,0x94,
    0x24,0xC0,0x00,0x00,0x00,0xFF,0x50,0x10,0x4C,0x8D,0x9C,0x24,0xB0,0x00,0x00,0x00,0x49,0x8B,0x5B,0x18,0x49,0x8B,0x73,0x20,
    0x49,0x8B,0xE3,0x5F,0xC3 };
// the ctor's id lines: mov eax,[rip -> 0x2400A18]; mov [rcx+10h],eax; inc [rip -> 0x2400A18]  (0xF85584..0xF85593)
static const uint8_t kCtorIdBytes[] = { 0x8B,0x05,0x8E,0xB4,0x47,0x01,0x89,0x41,0x10,0xFF,0x05,0x85,0xB4,0x47,0x01 };
// _Ref_count<LuaThread>::_Destroy 0xF18E10: if (p) { dtor thunk 0x46E25 (-> 0xF85AE0); free(p, 0x1D00) } = the only
// delete of a constructed LuaThread besides two exception paths (0xF0D020, Catch_All 0x181A4E540) that also run the dtor first
static const uint8_t kDestroyBody[] = {
    0x40,0x53,0x48,0x83,0xEC,0x20,0x48,0x8B,0x59,0x10,0x48,0x85,0xDB,0x74,0x1A,0x48,0x8B,0xCB,0xE8,0xFE,0xDF,0x12,0xFF,0xBA,
    0x00,0x1D,0x00,0x00,0x48,0x8B,0xCB,0x48,0x83,0xC4,0x20,0x5B,0xE9,0xC4,0x0E,0x16,0xFF };
// ILT thunks the wrapper and _Destroy call: is_running, post (0xF8CAC0 -> interrupt), the dtor
static const uint8_t kThunkIsRunning[] = { 0xE9,0xE8,0x94,0xF5,0x00 };   // 0x337A3 -> 0xF8CC90 LuaThread::is_running
static const uint8_t kThunkPost[]      = { 0xE9,0x53,0x12,0xF5,0x00 };   // 0x3B868 -> 0xF8CAC0 (copy + LuaThread::interrupt)
static const uint8_t kThunkDtor[]      = { 0xE9,0xB6,0xEC,0xF3,0x00 };   // 0x46E25 -> 0xF85AE0 LuaThread::~LuaThread
// interrupt 0xF8B8EC: cmp byte [rcx+40h],sil (sil = 0); je -> a finished thread takes the discard branch (unref, return 1)
static const uint8_t kInterruptFinished[] = { 0x40,0x38,0x71,0x40,0x74,0x41 };
// the think-progress wrapper 0x100C460 (5 KB, mostly ai.execution_frame log lines; no relocation in these spans):
//  - entry to 0x100C4A0: the four home stores, eight pushes, frame, r15 = L (rdx), r14 = the lambda (rcx). The log blocks
//    that reuse r14 / r15 reload them from the home slots [rbp+6D0h] / [rbp+6D8h] before the code below.
static const uint8_t kProgEntry[] = {
    0x4C,0x89,0x4C,0x24,0x20,0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,
    0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xAC,0x24,0x78,0xF9,0xFF,0xFF,0x48,0x81,0xEC,0x88,0x07,0x00,0x00,0x48,
    0xC7,0x85,0xD0,0x01,0x00,0x00,0xFE,0xFF,0xFF,0xFF,0x4C,0x8B,0xFA,0x4C,0x8B,0xF1 };
//  - 0x100CF7B: rcx = [r14+40h] (the captured thread); null -> 0x100D846 (direct call); is_running thunk 0x337A3; running
//    -> 0x100D846; else on to the (log-only) not-running branch
static const uint8_t kProgTest[] = {
    0x49,0x8B,0x4E,0x40,0x48,0x85,0xC9,0x0F,0x84,0xBE,0x08,0x00,0x00,0x49,0x8B,0xD7,0xE8,0x13,0x68,0x02,0xFF,0x84,0xC0,0x0F,
    0x85,0xAE,0x08,0x00,0x00 };
//  - 0x100D7FD: lambda 93ed80a8 = { frame, copy of inner, name, copy of obj } (0xFFD260 + thunk 0x12B34 -> 0xFF73C0), then
//    the post thunk 0x3B868 (0xF8CAC0 -> interrupt) into [r14+40h], then the epilogue (jmp 0x100DFCB): nothing else
static const uint8_t kProgPost[] = {
    0x48,0x8B,0x95,0xE8,0x06,0x00,0x00,0x48,0x89,0x54,0x24,0x20,0x4C,0x8D,0x8D,0xE0,0x06,0x00,0x00,0x4D,0x8B,0xC6,0x49,0x8B,
    0x56,0x48,0x48,0x8D,0x8D,0x38,0x05,0x00,0x00,0xE8,0x3D,0xFA,0xFE,0xFF,0x48,0x8B,0xD0,0x48,0x8D,0x8D,0xF8,0x04,0x00,0x00,
    0xE8,0x02,0x53,0x00,0xFF,0x4C,0x8B,0xC0,0x49,0x8B,0xD7,0x49,0x8B,0x4E,0x40,0xE8,0x27,0xE0,0x02,0xFF,0xE9,0x85,0x07,0x00,
    0x00 };
//  - _Func_impl<lambda fdad3fc7>::_Do_call 0x1086440, the only way into 0x100C460 (no ILT thunk, call or pointer to it;
//    the _Do_call itself is reached through ILT thunk 0x6E2B8 in one vtable): r8 = *name&, rcx = the lambda (impl + 8),
//    rdx = *L&, r9 = the object reference passed through, jmp 0x100C460
static const uint8_t kProgDoCall[] = { 0x4D,0x8B,0x00,0x48,0x83,0xC1,0x08,0x48,0x8B,0x12,0xE9,0x11,0x60,0xF8,0xFF };
//  - 0x100DFCB, where the post path jumps: the epilogue (add rsp,788h; the eight pops; ret)
static const uint8_t kProgEpilogue[] = {
    0x48,0x81,0xC4,0x88,0x07,0x00,0x00,0x41,0x5F,0x41,0x5E,0x41,0x5D,0x41,0x5C,0x5F,0x5E,0x5B,0x5D,0xC3 };
static const Span kSpans[] = {
    { 0x100AFE0, (uint16_t)sizeof(kWrapBody), kWrapBody, "wrapper body 0x100AFE0" },
    { 0xF85584, (uint16_t)sizeof(kCtorIdBytes), kCtorIdBytes, "ctor id counter 0xF85584" },
    { 0xF18E10, (uint16_t)sizeof(kDestroyBody), kDestroyBody, "_Ref_count<LuaThread>::_Destroy 0xF18E10" },
    { 0x337A3, (uint16_t)sizeof(kThunkIsRunning), kThunkIsRunning, "is_running thunk 0x337A3" },
    { 0x3B868, (uint16_t)sizeof(kThunkPost), kThunkPost, "post thunk 0x3B868" },
    { 0x46E25, (uint16_t)sizeof(kThunkDtor), kThunkDtor, "dtor thunk 0x46E25" },
    { 0xF8B8EC, (uint16_t)sizeof(kInterruptFinished), kInterruptFinished, "interrupt finished test 0xF8B8EC" },
    { 0x100C460, (uint16_t)sizeof(kProgEntry), kProgEntry, "think-progress wrapper entry 0x100C460" },
    { 0x100CF7B, (uint16_t)sizeof(kProgTest), kProgTest, "think-progress thread test 0x100CF7B" },
    { 0x100D7FD, (uint16_t)sizeof(kProgPost), kProgPost, "think-progress post 0x100D7FD" },
    { 0x1086440, (uint16_t)sizeof(kProgDoCall), kProgDoCall, "think-progress _Do_call 0x1086440" },
    { 0x100DFCB, (uint16_t)sizeof(kProgEpilogue), kProgEpilogue, "think-progress epilogue 0x100DFCB" },
};
static const size_t kSpanCount = sizeof(kSpans) / sizeof(kSpans[0]);

// Every LuaThread made so far went through the ctor hook: the engine's id counter (static 1, incremented once per ctor)
// minus its start equals the ctors the hook saw. Anything else (a thread made before the hook) -> the guard stays off,
// because such a thread would look freed.
inline bool all_tracked(int32_t idCounterNow, int64_t ctorsSeen) { return (int64_t)idCounterNow - kIdCounterStart == ctorsSeen; }
// The same count, checked once a minute while the guard is on: gap = (id counter - start) - (ctors the hook saw return +
// ctors that threw). A ctor in flight makes a short-lived gap; the same non-zero gap in two samples in a row means a
// LuaThread was made without the hook (one already inside its ctor while the hook went in, or a path we do not know):
// that thread would look freed, so the guard then stops dropping (every notification goes to the engine, stock).
inline bool gap_stable(int64_t gapNow, int64_t gapBefore) { return gapNow != 0 && gapNow == gapBefore; }

// ---- PtrSet: open addressing, linear probing, power-of-two capacity, load <= 1/2, backward-shift deletion (no
// tombstones). Lookups never allocate. Growth (only in insert, i.e. in the ctor path) allocates through `alloc`; a failed
// allocation marks the set broken and the guard then passes every notification to the engine (stock behaviour).
typedef void* (*alloc_fn)(size_t bytes);                 // zero-filled memory or nullptr
typedef void (*free_fn)(void* p, size_t bytes);
struct PtrSet {
    uintptr_t* slots = nullptr;
    size_t cap = 0, n = 0;
    bool broken = false;
    alloc_fn alloc = nullptr;
    free_fn release = nullptr;
    static size_t home(uintptr_t k, size_t mask) {       // 64-bit finalizer (murmur3 fmix): heap pointers share low bits
        uint64_t x = (uint64_t)k;
        x ^= x >> 33; x *= 0xFF51AFD7ED558CCDull; x ^= x >> 33; x *= 0xC4CEB9FE1A85EC53ull; x ^= x >> 33;
        return (size_t)x & mask;
    }
    bool init(size_t cap0, alloc_fn a, free_fn f) {
        alloc = a; release = f; n = 0; broken = false;
        size_t c = 16; while (c < cap0) c <<= 1;
        slots = (uintptr_t*)alloc(c * sizeof(uintptr_t));
        if (!slots) { cap = 0; broken = true; return false; }
        cap = c; return true;
    }
    bool contains(uintptr_t k) const {
        if (!k || !cap) return false;
        const size_t m = cap - 1;
        for (size_t i = home(k, m);; i = (i + 1) & m) {
            const uintptr_t s = slots[i];
            if (s == k) return true;
            if (!s) return false;
        }
    }
    static void put(uintptr_t* t, size_t c, uintptr_t k) {
        const size_t m = c - 1;
        size_t i = home(k, m);
        while (t[i]) i = (i + 1) & m;
        t[i] = k;
    }
    bool grow() {
        const size_t nc = cap * 2;
        uintptr_t* nt = (uintptr_t*)alloc(nc * sizeof(uintptr_t));
        if (!nt) return false;
        for (size_t i = 0; i < cap; i++) if (slots[i]) put(nt, nc, slots[i]);
        release(slots, cap * sizeof(uintptr_t));
        slots = nt; cap = nc; return true;
    }
    // 1 = inserted, 0 = already there, -1 = no memory (the set is broken from now on)
    int insert(uintptr_t k) {
        if (broken || !k) return -1;
        if (contains(k)) return 0;
        if ((n + 1) * 2 > cap && !grow()) { broken = true; return -1; }
        put(slots, cap, k); n++;
        return 1;
    }
    bool erase(uintptr_t k) {
        if (!k || !cap) return false;
        const size_t m = cap - 1;
        size_t i = home(k, m);
        for (;; i = (i + 1) & m) {
            if (slots[i] == k) break;
            if (!slots[i]) return false;
        }
        slots[i] = 0; n--;
        for (size_t j = (i + 1) & m; slots[j]; j = (j + 1) & m) {   // backward shift: close the hole for the run after it
            const size_t h = home(slots[j], m);
            if (((j - h) & m) >= ((j - i) & m)) { slots[i] = slots[j]; slots[j] = 0; i = j; }
        }
        return true;
    }
};

// ---- the last freed threads (dtor hook), so a drop can name the dead thread: id and name (tostring(entity), set by
// ai_component.lua) as they were when it was freed
struct DeadRec { uintptr_t ptr; int32_t id; uint32_t freedMs; char name[48]; };
static const uint32_t kDeadRing = 1024;

// counters (written under the guard's lock or with interlocked ops; the minute log reads them racily)
struct PathStats {                                         // one guarded wrapper
    volatile LONG64 checked, nullCap, passedLive, passedBroken, dropped;
};
enum Path { kPathUtility = 0, kPathProgress = 1, kPathCount = 2 };
struct Stats {
    volatile LONG64 made, freed, eraseMiss, dupInsert, foreign, ctorThrew;
    PathStats util, prog;                                  // utility-changed 0x100AFE0, think-progress 0x100C460
};

enum Verdict { kNull = 0, kLive = 1, kDead = 2, kBroken = 3 };

struct Guard {
    SRWLOCK lock = SRWLOCK_INIT;
    PtrSet set;
    Stats st = {};
    volatile LONG untrusted = 0;                          // gap_stable() fired: every notification goes to the engine
    DWORD ownerTid = 0;                                 // the OS thread of the first ctor (the server thread in practice)
    DeadRec ring[kDeadRing] = {};
    uint32_t ringNext = 0;

    bool init(size_t cap0, alloc_fn a, free_fn f) { return set.init(cap0, a, f); }
    void note_thread() {
        const DWORD t = GetCurrentThreadId();
        if (!ownerTid) InterlockedCompareExchange((volatile LONG*)&ownerTid, (LONG)t, 0);
        if (t != ownerTid) InterlockedIncrement64(&st.foreign);
    }
    // after the engine's ctor returned
    void on_made(uintptr_t t) {
        note_thread();
        AcquireSRWLockExclusive(&lock);
        const int r = set.insert(t);
        ReleaseSRWLockExclusive(&lock);
        InterlockedIncrement64(&st.made);
        if (r == 0) InterlockedIncrement64(&st.dupInsert);
    }
    // when the engine's dtor starts (the memory is freed after it); id / name as the dying object holds them
    void on_freed(uintptr_t t, int32_t id, const char* name, size_t nameLen, uint32_t nowMs) {
        note_thread();
        AcquireSRWLockExclusive(&lock);
        const bool had = set.erase(t);
        DeadRec& d = ring[ringNext++ % kDeadRing];
        d.ptr = t; d.id = id; d.freedMs = nowMs;
        const size_t k = nameLen < sizeof(d.name) - 1 ? nameLen : sizeof(d.name) - 1;
        if (name && k) memcpy(d.name, name, k);
        d.name[name ? k : 0] = 0;
        ReleaseSRWLockExclusive(&lock);
        InterlockedIncrement64(&st.freed);
        if (!had) InterlockedIncrement64(&st.eraseMiss);
    }
    bool live(uintptr_t t) {
        AcquireSRWLockShared(&lock);
        const bool r = set.contains(t);
        ReleaseSRWLockShared(&lock);
        return r;
    }
    // a wrapper's decision for the lambda at cap (counted in that wrapper's ps); reads only cap + kCapThread
    Verdict check(const uint8_t* cap, PathStats& ps) {
        const uintptr_t t = *(const uintptr_t*)(cap + kCapThread);
        if (!t) { InterlockedIncrement64(&ps.nullCap); return kNull; }
        InterlockedIncrement64(&ps.checked);
        AcquireSRWLockShared(&lock);
        const bool broken = set.broken || untrusted, in = !broken && set.contains(t);
        ReleaseSRWLockShared(&lock);
        if (broken) { InterlockedIncrement64(&ps.passedBroken); return kBroken; }
        if (in) { InterlockedIncrement64(&ps.passedLive); return kLive; }
        InterlockedIncrement64(&ps.dropped);
        return kDead;
    }
    // the newest record of a freed pointer (false: not among the last kDeadRing frees)
    bool dead_info(uintptr_t t, DeadRec* out) {
        AcquireSRWLockShared(&lock);
        bool found = false;
        const uint32_t have = ringNext < kDeadRing ? ringNext : kDeadRing;
        for (uint32_t k = 1; k <= have; k++) {
            const DeadRec& d = ring[(ringNext - k) % kDeadRing];
            if (d.ptr == t) { *out = d; found = true; break; }
        }
        ReleaseSRWLockShared(&lock);
        return found;
    }
    void distrust() { AcquireSRWLockExclusive(&lock); untrusted = 1; ReleaseSRWLockExclusive(&lock); }
    size_t live_count() { AcquireSRWLockShared(&lock); const size_t r = set.n; ReleaseSRWLockShared(&lock); return r; }
};

// ---- the detour bodies, on any engine (the real one in lt_guard.h, synthetic objects in the test)
typedef void* (*ctor_fn)(void* self);
typedef void (*dtor_fn)(void* self);
typedef void (*notify_fn)(void* cap, void* L);
typedef void (*progress_fn)(void* cap, void* L, const char* name, void* obj);
inline void* made(Guard& g, void* self, ctor_fn orig) {
    void* r;
    try { r = orig(self); }
    catch (...) { InterlockedIncrement64(&g.st.ctorThrew); throw; }   // its id was taken; nothing joins the set
    g.on_made((uintptr_t)self);
    return r;
}
inline void freed(Guard& g, void* self, int32_t id, const char* name, size_t nameLen, uint32_t nowMs, dtor_fn orig) {
    g.on_freed((uintptr_t)self, id, name, nameLen, nowMs);   // before the engine's dtor: after it the memory is freed
    orig(self);
}
// kDead: dropped (the engine's wrapper is not run); otherwise the engine's wrapper ran
inline Verdict notify(Guard& g, void* cap, void* L, notify_fn orig) {
    const Verdict v = g.check((const uint8_t*)cap, g.st.util);
    if (v == kDead) return v;
    orig(cap, L);
    return v;
}
// the think-progress wrapper, the same decision. A drop touches neither name nor obj: obj is the caller's (0x100E760 unrefs
// it after the call returns, the wrapper itself only copies it), so nothing is left behind
inline Verdict progress(Guard& g, void* cap, void* L, const char* name, void* obj, progress_fn orig) {
    const Verdict pv = g.check((const uint8_t*)cap, g.st.prog);
    if (pv != kDead) orig(cap, L, name, obj);
    return pv;
}

// ---- the install, in two steps (lt_guard.h; the test drives install_set on the fake engine)
// 1. The live set (install_set): the LuaThread dtor + ctor hooks at the first point of the hook's init_thread, before its
//    3 s wait (ltg_install_set in stonehearth_expanded.cpp; the test checks where the call is). The engine makes its first
//    LuaThread only once the server runs Lua. Installed later, among ~30 other detours after the wait, a fast load had
//    made 5 before it (night run 5 item 18a 2026-12-05, a no-ACE world: REFUSED, the guard off all game). The order is
//    the proof: dtor hook first (a thread the ctor hook adds is then also removed when freed), then the ctor hook, then
//    the engine's id counter (a ctor that took its id before the ctor hook went in is in it): all_tracked, or kSetUntracked
//    (refused: such a thread would look freed). The hooks stay in either way (they only keep the set).
// 2. The wrappers, with the other detours after the wait: only over a set that step 1 proved (may_hook_wrappers).
enum SetResult { kSetOn = 0, kSetNoMemory = 1, kSetDtorFailed = 2, kSetCtorFailed = 3, kSetUntracked = 4, kSetNotTried = 5 };
struct SetOps {                                          // the real install_hook / counter read, or the test's fake engine
    void* ctx;
    bool (*hook_dtor)(void* ctx);
    bool (*hook_ctor)(void* ctx);
    int32_t (*id_counter)(void* ctx);
};
inline SetResult install_set(Guard& g, size_t cap0, alloc_fn a, free_fn f, const SetOps& ops, int32_t* idAtInstall) {
    *idAtInstall = 0;
    if (!g.init(cap0, a, f)) return kSetNoMemory;
    if (!ops.hook_dtor(ops.ctx)) return kSetDtorFailed;
    if (!ops.hook_ctor(ops.ctx)) return kSetCtorFailed;
    const int32_t idNow = ops.id_counter(ops.ctx);
    *idAtInstall = idNow;
    return all_tracked(idNow, g.st.made + g.st.ctorThrew) ? kSetOn : kSetUntracked;
}
inline bool may_hook_wrappers(SetResult r) { return r == kSetOn; }

}  // namespace ltg
