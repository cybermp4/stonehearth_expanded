// codemem.h - the machine code the hook makes, W^X (beta 4; the beta 3 security re-check's O3).
// Every byte of code we make (relays, trampolines, pre-call / gate / Lua-guard stubs) is written while its pages are
// only writable (PAGE_READWRITE), then switched to PAGE_EXECUTE_READ with the instruction cache flushed BEFORE anything
// can jump to it, and never written again. No region we allocate is ever writable and executable at once.
//   page_near(from):  a fresh committed RW page whose every byte a rel32 jmp / call ending at `from` (the next
//                     instruction, site + 5) can reach. From 1 MB reservations near the modules, one page per use: a
//                     page already in use is never made writable again (a live relay may be running in it).
//   page_any(bytes):  a fresh RW block anywhere (code reached only by absolute jumps), whole pages.
//   seal(p, bytes):   RW -> RX + FlushInstructionCache; false = the switch failed: the memory is given back (decommitted
//                     / released) and must not be used.
//   owns(p):          p lies in memory made here (the W^X scan; the tests).
//   rwx_scan(...):    every committed writable + executable region of the process: ours (in memory made here, holding a
//                     site we patched (note_patch), or in a module image we name) or others' (a driver's JIT, an
//                     overlay), for the hook's log after init.
// Patching the ENGINE's own code is not "making" code: those writes go through stonehearth_expanded.cpp write_code (a few bytes,
// other threads suspended, the page's old protection restored at once and checked by rwx_scan).
// Self-contained (windows.h only): native\test\codemem_test.cpp builds it on its own.
#pragma once
#include <windows.h>
#include <stdint.h>
#include <string.h>

namespace cm {

static const size_t kPage = 4096, kReserve = 1u << 20;    // 256 pages per reservation
struct Res { uint8_t* base; size_t used; };               // used = pages handed out (never handed out again)
struct Blk { uint8_t* base; size_t bytes; };
static Res g_res[32]; static int g_resN;
static Blk g_blk[128]; static int g_blkN;
static SRWLOCK g_lock = SRWLOCK_INIT;
static volatile LONG g_pagesMade, g_sealFails;

static bool reach(const uint8_t* from, const uint8_t* to) {   // a rel32 at `from` (next instruction) reaches `to`
    const int64_t d = (int64_t)(to - from);
    return d >= INT32_MIN && d <= INT32_MAX;
}
static bool reach_page(const uint8_t* from, const uint8_t* p) { return reach(from, p) && reach(from, p + kPage); }

// a 1 MB reservation (no access yet) within +-1.75 GB of `target`
static uint8_t* reserve_near(const uint8_t* target) {
    SYSTEM_INFO si; GetSystemInfo(&si);
    const uintptr_t gran = si.dwAllocationGranularity, span = 0x70000000;
    const uintptr_t t = (uintptr_t)target & ~(gran - 1);
    for (int dir = -1; dir <= 1; dir += 2)
        for (uintptr_t off = gran; off < span; off += gran) {
            if (dir < 0 && off > t) break;
            const uintptr_t a = dir < 0 ? t - off : t + off;
            MEMORY_BASIC_INFORMATION mbi;
            if (!VirtualQuery((void*)a, &mbi, sizeof(mbi)) || mbi.State != MEM_FREE) continue;
            void* p = VirtualAlloc((void*)a, kReserve, MEM_RESERVE, PAGE_NOACCESS);
            if (p) return (uint8_t*)p;
        }
    return nullptr;
}

static uint8_t* page_near(const uint8_t* from) {
    AcquireSRWLockExclusive(&g_lock);
    uint8_t* got = nullptr;
    for (int pass = 0; pass < 2 && !got; ++pass) {
        for (int i = 0; i < g_resN && !got; ++i) {
            Res& r = g_res[i];
            while (r.used < kReserve / kPage) {
                uint8_t* p = r.base + r.used * kPage;
                if (!reach_page(from, p)) break;           // (pages further on are further away from this site too, mostly)
                r.used++;
                if (VirtualAlloc(p, kPage, MEM_COMMIT, PAGE_READWRITE)) { got = p; break; }
            }
        }
        if (!got && pass == 0 && g_resN < (int)(sizeof(g_res) / sizeof(g_res[0]))) {
            uint8_t* b = reserve_near(from);
            if (b) g_res[g_resN++] = Res{ b, 0 };
            else break;
        }
    }
    ReleaseSRWLockExclusive(&g_lock);
    if (got) InterlockedIncrement(&g_pagesMade);
    return got;
}

static uint8_t* page_any(size_t bytes) {
    const size_t n = (bytes + kPage - 1) & ~(kPage - 1);
    AcquireSRWLockExclusive(&g_lock);
    uint8_t* p = nullptr;
    if (g_blkN < (int)(sizeof(g_blk) / sizeof(g_blk[0]))) {
        p = (uint8_t*)VirtualAlloc(nullptr, n, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
        if (p) g_blk[g_blkN++] = Blk{ p, n };
    }
    ReleaseSRWLockExclusive(&g_lock);
    if (p) InterlockedAdd(&g_pagesMade, (LONG)(n / kPage));
    return p;
}

// Sites of existing code we wrote (stonehearth_expanded.cpp write_code): their pages count as ours in rwx_scan too, whatever
// module they are in
static const void* g_patched[1024]; static volatile LONG g_patchedN;
static void note_patch(const void* site) {
    const LONG i = InterlockedIncrement(&g_patchedN) - 1;
    if (i < (LONG)(sizeof(g_patched) / sizeof(g_patched[0]))) g_patched[i] = site;
}
static bool patched_in(const void* base, size_t bytes) {
    const LONG n = g_patchedN < (LONG)(sizeof(g_patched) / sizeof(g_patched[0])) ? g_patchedN : (LONG)(sizeof(g_patched) / sizeof(g_patched[0]));
    for (LONG i = 0; i < n; ++i) if ((const uint8_t*)g_patched[i] >= (const uint8_t*)base && (const uint8_t*)g_patched[i] < (const uint8_t*)base + bytes) return true;
    return false;
}

static bool owns(const void* q) {
    const uint8_t* a = (const uint8_t*)q;
    AcquireSRWLockShared(&g_lock);
    bool r = false;
    for (int i = 0; i < g_resN && !r; ++i) r = a >= g_res[i].base && a < g_res[i].base + kReserve;
    for (int i = 0; i < g_blkN && !r; ++i) r = a >= g_blk[i].base && a < g_blk[i].base + g_blk[i].bytes;
    ReleaseSRWLockShared(&g_lock);
    return r;
}

static bool seal(uint8_t* p, size_t bytes) {
    DWORD old = 0;
    if (p && bytes && VirtualProtect(p, bytes, PAGE_EXECUTE_READ, &old)) {
        FlushInstructionCache(GetCurrentProcess(), p, bytes);
        return true;
    }
    InterlockedIncrement(&g_sealFails);
    if (p && owns(p)) VirtualFree(p, (bytes + kPage - 1) & ~(kPage - 1), MEM_DECOMMIT);   // never leave it usable
    return false;
}

static bool is_rwx(DWORD prot) {
    prot &= 0xFF;                                          // without PAGE_GUARD / NOCACHE / WRITECOMBINE
    return prot == PAGE_EXECUTE_READWRITE || prot == PAGE_EXECUTE_WRITECOPY;
}
struct Scan { int oursRegions = 0, otherRegions = 0; size_t oursBytes = 0, otherBytes = 0;
              void* firstOurs = nullptr; void* firstOursBase = nullptr; void* firstOther = nullptr; void* firstOtherBase = nullptr; };
// `mods`: module images whose code we patch (and our own): an RWX page inside one of them counts as ours
static Scan rwx_scan(const HMODULE* mods, int nMods) {
    Scan s;
    SYSTEM_INFO si; GetSystemInfo(&si);
    uint8_t* a = (uint8_t*)si.lpMinimumApplicationAddress;
    uint8_t* const end = (uint8_t*)si.lpMaximumApplicationAddress;
    MEMORY_BASIC_INFORMATION mbi;
    while (a < end && VirtualQuery(a, &mbi, sizeof(mbi)) == sizeof(mbi)) {
        if (mbi.State == MEM_COMMIT && is_rwx(mbi.Protect)) {
            bool ours = owns(mbi.BaseAddress) || patched_in(mbi.BaseAddress, mbi.RegionSize);
            for (int i = 0; i < nMods && !ours; ++i) ours = mods[i] && mbi.AllocationBase == (void*)mods[i];
            if (ours) { if (!s.oursRegions++) { s.firstOurs = mbi.BaseAddress; s.firstOursBase = mbi.AllocationBase; } s.oursBytes += mbi.RegionSize; }
            else { if (!s.otherRegions++) { s.firstOther = mbi.BaseAddress; s.firstOtherBase = mbi.AllocationBase; } s.otherBytes += mbi.RegionSize; }
        }
        uint8_t* next = (uint8_t*)mbi.BaseAddress + mbi.RegionSize;
        if (next <= a) break;
        a = next;
    }
    return s;
}

}   // namespace cm
