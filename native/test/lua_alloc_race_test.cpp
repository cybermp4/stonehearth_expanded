// lua_alloc_race_test.cpp - play-test note 15 (start-up crash 2026-11-20): the Lua allocator's private large-block heap
// must never receive a block the engine allocated itself (before the detour was in place). Tests native\hook\lua_slab.h
// (lslab + llarge, the code the hook uses) with the hook's exact routing (hk_lua_realloc, lua_alloc_heap=1):
//   alloc  -> llarge::alloc(private heap)
//   free   -> llarge::tagged_seh(p) ? llarge::release(private heap) : the engine's own free
// The "engine" is a fake allocator on the process heap with a header that records the requested size (a wrong osize
// or a block freed twice is caught). Build + run:
//   cl /nologo /EHsc /O2 /std:c++17 lua_alloc_race_test.cpp && lua_alloc_race_test.exe
#include "../hook/lua_slab.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <random>

static int g_fail = 0;
#define CHECK(c, ...) do { if (!(c)) { g_fail++; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

struct Engine {                       // the engine's allocator stand-in (inner alloc 0xE29680 / free 0xE29F60)
    uint64_t allocs = 0, frees = 0, sizeErrors = 0;
    void* alloc(size_t n) { uint8_t* p = (uint8_t*)HeapAlloc(GetProcessHeap(), 0, n + 16); *(uint64_t*)p = n; *(uint64_t*)(p + 8) = 0xE6E6E6E6E6E6E6E6ull; allocs++; return p + 16; }
    void free(void* q, size_t osize) {
        uint8_t* p = (uint8_t*)q - 16;
        if (*(uint64_t*)(p + 8) != 0xE6E6E6E6E6E6E6E6ull || *(uint64_t*)p != osize) sizeErrors++;
        *(uint64_t*)(p + 8) = 0; HeapFree(GetProcessHeap(), 0, p); frees++;
    }
};

struct Hook {                         // hk_lua_realloc with lua_alloc_heap=1, minus the engine lock and byte counters
    lslab::Heap slab{}; lslab::Counters k{}; HANDLE heap = nullptr; Engine* eng = nullptr; uint64_t foreign = 0;
    void* realloc(void* p, size_t osize, size_t nsize) {
#ifdef OLD_ROUTING   // negative control: the routing before the fix (must fail / crash on pre-detour blocks)
        return lslab::realloc_any(slab, p, osize, nsize,
                                  [this](size_t n) { return HeapAlloc(heap, 0, n); },
                                  [this](void* q, size_t) { HeapFree(heap, 0, q); }, k);
#endif
        return lslab::realloc_any(slab, p, osize, nsize,
                                  [this](size_t n) { return llarge::alloc(heap, n); },
                                  [this](void* q, size_t n) {
                                      if (llarge::tagged_seh(q)) llarge::release(heap, q);
                                      else { foreign++; eng->free(q, n); }
                                  }, k);
    }
};

static size_t busy_blocks(HANDLE h) {   // live blocks in a Win32 heap
    size_t n = 0; PROCESS_HEAP_ENTRY e{}; HeapLock(h);
    while (HeapWalk(h, &e)) if (e.wFlags & PROCESS_HEAP_ENTRY_BUSY) n++;
    HeapUnlock(h); return n;
}
static void fill(void* p, size_t n, uint32_t seed) { for (size_t i = 0; i < n; i++) ((uint8_t*)p)[i] = (uint8_t)(seed * 131u + i * 7u); }
static bool same(const void* p, size_t n, uint32_t seed) { for (size_t i = 0; i < n; i++) if (((const uint8_t*)p)[i] != (uint8_t)(seed * 131u + i * 7u)) return false; return true; }

static void test_decision() {
    int dummy; const void* some = &dummy;
    CHECK(llarge::use_private_heap(true, true, nullptr), "early + NULL singleton must use the private heap");
    CHECK(!llarge::use_private_heap(true, false, nullptr), "a late install must never use the private heap");
    CHECK(!llarge::use_private_heap(true, true, some), "a non-NULL singleton (Lua blocks exist) must not");
    CHECK(!llarge::use_private_heap(true, false, some), "late + non-NULL must not");
    CHECK(!llarge::use_private_heap(false, true, nullptr), "feature off must not");
    printf("decision: 5 cases checked\n");
}

// The race of note 15: blocks the engine allocated before the detour, then freed / reallocated through it.
static void test_pre_detour_blocks() {
    Engine eng; Hook h; h.eng = &eng; h.heap = HeapCreate(0, 0, 0);
    CHECK(lslab::init(h.slab, (size_t)1 << 30, true), "slab init");
    const size_t sizes[] = { 24, 100, 512, 513, 1000, 4096, 70000, 2u << 20 };
    std::vector<void*> pre; std::vector<size_t> preN;
    for (size_t i = 0; i < sizeof(sizes) / sizeof(sizes[0]); i++) { void* p = eng.alloc(sizes[i]); fill(p, sizes[i], (uint32_t)i); pre.push_back(p); preN.push_back(sizes[i]); }
    // a) plain frees through the detour: all must go to the engine's free with the right size
    for (size_t i = 0; i < pre.size(); i += 2) h.realloc(pre[i], preN[i], 0);
    CHECK(eng.frees == (pre.size() + 1) / 2, "pre-detour frees reached the engine: %llu", (unsigned long long)eng.frees);
    CHECK(h.foreign == 4, "untagged frees counted: %llu", (unsigned long long)h.foreign);   // 24 / 512 / 1000 / 70000
    // b) reallocs through the detour: grow, shrink, to small; data kept; the old engine block freed by the engine
    for (size_t i = 1; i < pre.size(); i += 2) {
        size_t n = preN[i], g = n * 3 + 7;
        void* q = h.realloc(pre[i], n, g);
        CHECK(q && same(q, n, (uint32_t)i), "grow keeps data (size %zu)", n);
        CHECK(lslab::owns(h.slab, q) || llarge::tagged_seh(q), "the new block is ours (slab or tagged)");
        void* r = h.realloc(q, g, 200);
        CHECK(r && same(r, n < 200 ? n : 200, (uint32_t)i), "shrink keeps data");
        h.realloc(r, 200, 0);
    }
    CHECK(eng.sizeErrors == 0, "engine size / double-free errors: %llu", (unsigned long long)eng.sizeErrors);
    CHECK(eng.frees == eng.allocs, "every engine block went back to the engine (%llu / %llu)", (unsigned long long)eng.frees, (unsigned long long)eng.allocs);
    CHECK(HeapValidate(h.heap, 0, nullptr), "private heap intact");
    CHECK(busy_blocks(h.heap) == 0, "private heap empty at the end: %zu", busy_blocks(h.heap));
    printf("pre-detour blocks: %llu engine frees, %llu untagged frees routed to the engine, private heap valid + empty\n",
           (unsigned long long)eng.frees, (unsigned long long)h.foreign);
    HeapDestroy(h.heap);
}

// Random Lua-like workload: some blocks from before the detour, the rest through it; frees and reallocs in any order.
static void test_stress() {
    Engine eng; Hook h; h.eng = &eng; h.heap = HeapCreate(0, 0, 0);
    CHECK(lslab::init(h.slab, (size_t)4 << 30, true), "slab init");
    struct Obj { void* p; size_t n; uint32_t seed; };
    std::vector<Obj> live; std::mt19937_64 r(15);
    auto size = [&]() -> size_t { unsigned x = (unsigned)(r() % 100); return x < 70 ? 16 + r() % 480 : x < 97 ? 513 + r() % 8000 : 9000 + r() % 300000; };
    for (int i = 0; i < 3000; i++) { size_t n = size(); void* p = eng.alloc(n); uint32_t s = (uint32_t)r(); fill(p, n, s); live.push_back({ p, n, s }); }
    uint64_t ops = 0, bad = 0;
    for (int i = 0; i < 400000; i++) {
        unsigned op = (unsigned)(r() % 10);
        if (op < 4 || live.empty()) { size_t n = size(); void* p = h.realloc(nullptr, 0, n); uint32_t s = (uint32_t)r(); fill(p, n, s); live.push_back({ p, n, s }); }
        else {
            size_t j = (size_t)(r() % live.size()); Obj o = live[j];
            if (!same(o.p, o.n, o.seed)) bad++;
            if (op < 8) { h.realloc(o.p, o.n, 0); live[j] = live.back(); live.pop_back(); }
            else { size_t n = size(); void* q = h.realloc(o.p, o.n, n); if (!same(q, o.n < n ? o.n : n, o.seed)) bad++; uint32_t s = (uint32_t)r(); fill(q, n, s); live[j] = { q, n, s }; }
        }
        ops++;
    }
    for (auto& o : live) { if (!same(o.p, o.n, o.seed)) bad++; h.realloc(o.p, o.n, 0); }
    CHECK(bad == 0, "corrupted blocks: %llu", (unsigned long long)bad);
    CHECK(eng.sizeErrors == 0, "engine size / double-free errors: %llu", (unsigned long long)eng.sizeErrors);
    CHECK(eng.frees == eng.allocs, "engine blocks all back to the engine (%llu / %llu)", (unsigned long long)eng.frees, (unsigned long long)eng.allocs);
    CHECK(HeapValidate(h.heap, 0, nullptr), "private heap intact");
    CHECK(busy_blocks(h.heap) == 0, "private heap empty: %zu", busy_blocks(h.heap));
    printf("stress: %llu ops, 3000 pre-detour blocks (%llu reached the large-block free path as untagged), 0 errors expected\n",
           (unsigned long long)ops, (unsigned long long)h.foreign);
    HeapDestroy(h.heap);
}

// tagged_seh must not fault when the 16 bytes before a foreign pointer are not mapped, nor accept look-alikes.
static void test_tag_read() {
    SYSTEM_INFO si; GetSystemInfo(&si);
    uint8_t* r = (uint8_t*)VirtualAlloc(nullptr, 2 * si.dwPageSize, MEM_RESERVE, PAGE_NOACCESS);
    uint8_t* page2 = r + si.dwPageSize;
    VirtualAlloc(page2, si.dwPageSize, MEM_COMMIT, PAGE_READWRITE);       // page 1 stays reserved: reading it faults
    CHECK(!llarge::tagged_seh(page2), "a pointer after an unmapped page is foreign (and does not crash)");
    uint64_t* q = (uint64_t*)(page2 + 64);
    q[-2] = llarge::kTag; q[-1] = 64;                                      // the bare constant, not XORed with the address
    CHECK(!llarge::tagged_seh(q), "the bare tag constant is not a match");
    q[-2] = llarge::kTag ^ (uint64_t)(uintptr_t)(page2 + 128);             // the tag of another address
    CHECK(!llarge::tagged_seh(q), "another address's tag is not a match");
    q[-2] = llarge::kTag ^ (uint64_t)(uintptr_t)q;
    CHECK(llarge::tagged_seh(q), "its own tag matches");
    HANDLE h = HeapCreate(0, 0, 0);
    void* a = llarge::alloc(h, 777);
    CHECK(llarge::tagged(a) && ((uintptr_t)a & 15) == 0, "alloc: tagged and 16-byte aligned");
    llarge::release(h, a);
    HeapDestroy(h);
    VirtualFree(r, 0, MEM_RELEASE);
    printf("tag read: unmapped / look-alike / own tag / alignment checked\n");
}

int main() {
    setvbuf(stdout, nullptr, _IONBF, 0);   // a crash must not swallow what was already printed
    test_decision();
    test_pre_detour_blocks();
    test_stress();
    test_tag_read();
    printf(g_fail ? "RESULT: %d FAILURES\n" : "RESULT: ALL PASSED\n", g_fail);
    return g_fail ? 1 : 0;
}
