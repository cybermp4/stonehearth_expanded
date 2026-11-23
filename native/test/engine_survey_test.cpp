// Offline test for native\hook\engine_survey_core.h (branch engine-survey, docs\decompile_survey.md):
//   1. calloc_fast: two copies of a fake CachingAllocator (self+0x38 -> boost-pool* per size, block+0 = next free) driven by
//      the same random allocate / free sequence, one with a replica of the engine's pop (0x155081E..: load head, empty ->
//      refill(pool), else head = *head), one with cpf_pop. Pass: every call returns the block at the same arena offset, and
//      cpf_check says 0 for pops, 1 for refills, 2 for a tampered pool.
//   2. sstr_memo: a fake intern table (stable pointers, never freed) answered through ss_find / ss_store, against the table
//      itself, for literals, one reused buffer with changing contents, prefixes, interned pointers passed back in, long
//      strings, and a string whose terminator is the last byte before a PAGE_NOACCESS page (the compare must not read past it).
//   3. exc_type_name_raw: real C++ throws caught by an SEH filter (ExceptionInformation[2] = ThrowInfo, [3] = image base).
//   4. TexProbe: free -> add = re-add (time bin), add again = not, add without a free = not, type kept apart, name bound.
// Build: cl /nologo /std:c++17 /EHsc /O2 /W4 engine_survey_test.cpp   Run: engine_survey_test.exe [ops] [seed]
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include "../hook/engine_survey_core.h"
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <new>
#include <random>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

static int g_fail;
#define CHECK(c, ...) do { if (!(c)) { g_fail++; if (g_fail <= 20) { printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } } while (0)

// ---- 1. fake CachingAllocator ------------------------------------------------------------------------------------------
struct FakePool { void* head; uint64_t size, chunkBlocks; };
struct FakeAlloc {
    std::vector<uint8_t> arena; size_t used = 0;       // chunks come from here at deterministic offsets
    uint8_t self[0x40] = {};                           // self+0x38 -> pools array
    FakePool* pools[512] = {}; FakePool poolObj[512] = {};
    explicit FakeAlloc(size_t bytes) : arena(bytes) {
        for (int i = 0; i < 512; i++) { poolObj[i] = FakePool{ nullptr, (uint64_t)(i < 8 ? 8 : (i + 7) & ~7), 32 }; pools[i] = &poolObj[i]; }
        FakePool** p = pools; memcpy(self + 0x38, &p, 8);
    }
};
static FakeAlloc* g_refillOwner;
static void* fake_refill(void* poolv) {                // boost malloc_need_resize: new chunk, segregate, pop the first block
    FakePool* pool = (FakePool*)poolv;
    FakeAlloc& a = *g_refillOwner;
    const size_t bytes = pool->size * pool->chunkBlocks;
    if (a.used + bytes > a.arena.size()) return nullptr;
    uint8_t* c = a.arena.data() + a.used; a.used += bytes;
    for (uint64_t i = 0; i < pool->chunkBlocks; i++) *(void**)(c + i * pool->size) = i + 1 < pool->chunkBlocks ? c + (i + 1) * pool->size : pool->head;
    pool->chunkBlocks = pool->chunkBlocks < 1024 ? pool->chunkBlocks * 2 : 1024;
    void* p = c; pool->head = *(void**)p;
    return p;
}
static void* engine_pop(const uint8_t* self, uint64_t n) {   // replica of the engine bytes at 0x155081E
    void** pool = *(void** const*)(*(const uint8_t* const*)(self + 0x38) + n * 8);
    void* p = *pool;
    if (!p) return fake_refill(pool);
    *pool = *(void**)p;
    return p;
}
static void fake_free(FakeAlloc& a, uint64_t n, void* p) { FakePool* pool = a.pools[n]; *(void**)p = pool->head; pool->head = p; }

static void test_calloc(int ops, uint32_t seed) {
    FakeAlloc A(64u << 20), B(64u << 20);
    std::mt19937 rng(seed);
    std::vector<std::pair<uint64_t, size_t>> live;     // (size, arena offset), the same in both
    uint64_t pops = 0, refills = 0;
    for (int i = 0; i < ops; i++) {
        const bool alloc = live.empty() || (rng() % 100) < 55;
        if (alloc) {
            const uint64_t n = (rng() % 4 == 0) ? (rng() % 512) : (uint64_t)(0x38 + 8 * (rng() % 3));   // A* nodes: a few hot sizes
            FakePool* pa = A.pools[n];
            void* h0 = pa->head;
            g_refillOwner = &A; void* pa_p = engine_pop(A.self, n);
            g_refillOwner = &B; void* pb_p = cpf_pop(B.self, n, fake_refill);
            if (!pa_p || !pb_p) { CHECK(!pa_p && !pb_p, "one side out of arena"); break; }
            const size_t oa = (uint8_t*)pa_p - A.arena.data(), ob = (uint8_t*)pb_p - B.arena.data();
            CHECK(oa == ob, "op %d size %llu: engine block +%zx, fast block +%zx", i, (unsigned long long)n, oa, ob);
            CHECK(cpf_check(h0, pa_p, pa->head) == (h0 ? 0 : 1), "op %d: cpf_check on an engine pop", i);
            const size_t ha = pa->head ? (uint8_t*)pa->head - A.arena.data() : 0, hb = B.pools[n]->head ? (uint8_t*)B.pools[n]->head - B.arena.data() : 0;
            CHECK(ha == hb, "op %d: heads differ after the pop", i);
            (h0 ? pops : refills)++;
            live.emplace_back(n, oa);
        } else {
            const size_t k = rng() % live.size();
            const auto e = live[k]; live[k] = live.back(); live.pop_back();
            fake_free(A, e.first, A.arena.data() + e.second);
            fake_free(B, e.first, B.arena.data() + e.second);
        }
    }
    // a pool whose head moved under the engine's feet (the verify mode's mismatch case)
    uint8_t blk[2][16] = {}; *(void**)blk[0] = blk[1];
    CHECK(cpf_check(blk[0], blk[1], nullptr) == 2, "tampered pop not flagged");
    CHECK(cpf_check(blk[0], blk[0], blk[0]) == 2, "head not advanced not flagged");
    CHECK(cpf_check(nullptr, blk[0], nullptr) == 1, "refill case");
    printf("calloc_fast: %llu pops + %llu refills compared (same blocks in the same order)\n", (unsigned long long)pops, (unsigned long long)refills);
}

// ---- 2. StaticString intern memo -----------------------------------------------------------------------------------------
static std::unordered_map<std::string, std::unique_ptr<std::string>> g_table;
static uint64_t g_engCalls;
static const char* fake_intern(const char* s) {
    g_engCalls++;
    auto& slot = g_table[std::string(s)];
    if (!slot) slot.reset(new std::string(s));
    return slot->c_str();
}
static SsTab* g_tab;
static uint64_t g_memoCalls, g_memoHits;
static const char* memo_intern(const char* s) {
    g_memoCalls++;
    if (const char* r = ss_find(g_tab, s)) { g_memoHits++; return r; }
    const char* r = fake_intern(s);
    ss_store(g_tab, s, r);
    return r;
}
static void expect_same(const char* s, const char* what) {
    const char* m = memo_intern(s);
    auto it = g_table.find(std::string(s));
    CHECK(it != g_table.end() && m == it->second->c_str(), "%s: memo answer for \"%.50s\" is not the interned pointer", what, s);
}
static void test_sstr(int ops, uint32_t seed) {
    g_tab = (SsTab*)_aligned_malloc(sizeof(SsTab), 64); memset(g_tab, 0, sizeof(SsTab));
    std::mt19937 rng(seed);
    static const char* const kLit[] = { "stonehearth:mob", "stonehearth:storage", "stonehearth_ace:crafter", "player_1", "player_2", "",
                                        "stonehearth:ai", "stonehearth:ai_x", "stonehearth:a", "a", "aa", "aaa",
                                        "a_string_that_is_exactly_forty_three_chars_", "a_string_that_is_exactly_forty_four_chars_x",
                                        "a much longer string that the memo never stores because it is over the limit" };
    const int nLit = (int)(sizeof(kLit) / sizeof(kLit[0]));
    char buf[128];                                     // one reused buffer: same pointer, changing characters
    for (int i = 0; i < ops; i++) {
        switch (rng() % 4) {
        case 0: expect_same(kLit[rng() % nLit], "literal"); break;
        case 1: { strcpy_s(buf, kLit[rng() % nLit]); if (rng() % 3 == 0) { size_t L = strlen(buf); if (L) buf[rng() % L] = 'z'; } expect_same(buf, "reused buffer"); break; }
        case 2: { const char* p = memo_intern(kLit[rng() % nLit]); expect_same(p, "interned pointer passed back"); break; }
        case 3: { strcpy_s(buf, kLit[rng() % nLit]); size_t L = strlen(buf); buf[rng() % (L + 1)] = 0; expect_same(buf, "prefix in the reused buffer"); break; }
        }
    }
    // a terminator right before a PAGE_NOACCESS page: the slot holds a longer string with the same start at the same address
    SYSTEM_INFO si; GetSystemInfo(&si);
    uint8_t* pg = (uint8_t*)VirtualAlloc(nullptr, 2 * si.dwPageSize, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
    char* end = (char*)pg + si.dwPageSize;             // first byte of the second page
    char* s = end - 4; memcpy(s, "abcdefg", 8);        // the slot for s learns "abcdefg" (runs into the second page)
    const char* r1 = memo_intern(s);
    DWORD old; VirtualProtect(end, si.dwPageSize, PAGE_NOACCESS, &old);
    memcpy(s, "abc", 4);                               // same pointer, a prefix whose terminator is the page's last byte
    const char* r2 = memo_intern(s);                   // must miss without reading past the terminator
    const uint64_t hitsBefore = g_memoHits;
    const char* r3 = memo_intern(s);                   // now a hit, still inside the page
    CHECK(r1 == g_table["abcdefg"]->c_str() && r2 == g_table["abc"]->c_str() && r3 == r2 && g_memoHits == hitsBefore + 1, "page-end strings");
    VirtualFree(pg, 0, MEM_RELEASE);
    printf("sstr_memo: %llu calls, %llu memo hits (%llu interned-pointer), %llu engine calls, every answer = the interned pointer\n",
           (unsigned long long)g_memoCalls, (unsigned long long)g_memoHits, (unsigned long long)g_tab->ptrHits, (unsigned long long)g_engCalls);
    CHECK(g_memoHits > (uint64_t)ops / 4 && g_tab->ptrHits > 0, "the memo should hit (hits %llu)", (unsigned long long)g_memoHits);
    _aligned_free(g_tab);
}

// ---- 3. thrown type names --------------------------------------------------------------------------------------------------
struct MyErr { int code; };
static ULONG_PTR g_ti, g_base;
static int capture(EXCEPTION_POINTERS* ep) {
    const EXCEPTION_RECORD* r = ep->ExceptionRecord;
    if (r->ExceptionCode != 0xE06D7363 || r->NumberParameters < 4) return EXCEPTION_CONTINUE_SEARCH;
    g_ti = r->ExceptionInformation[2]; g_base = r->ExceptionInformation[3];
    return EXCEPTION_EXECUTE_HANDLER;
}
static __declspec(noinline) void throw_kind(int k) {
    if (k == 0) throw std::runtime_error("x");
    if (k == 1) throw std::bad_alloc();
    if (k == 2) throw MyErr{ 3 };
    throw 42;
}
static void catch_kind(int k) { g_ti = g_base = 0; __try { throw_kind(k); } __except (capture(GetExceptionInformation())) {} }
static void test_exc_names() {
    static const char* const kWant[] = { ".?AVruntime_error@std@@", ".?AVbad_alloc@std@@", ".?AUMyErr@@", ".H" };
    for (int k = 0; k < 4; k++) {
        catch_kind(k);
        char nm[208]; exc_type_name_raw((const uint8_t*)g_ti, (const uint8_t*)g_base, nm, sizeof(nm));
        CHECK(!strcmp(nm, kWant[k]), "throw kind %d: got \"%s\", want \"%s\"", k, nm, kWant[k]);
        PVOID b = nullptr; RtlPcToFileHeader((PVOID)g_ti, &b);
        CHECK((ULONG_PTR)b == g_base, "RtlPcToFileHeader(ThrowInfo) gives the image base the throw passed");
    }
    char nm[64]; exc_type_name_raw(nullptr, nullptr, nm, sizeof(nm));
    CHECK(!strcmp(nm, "(rethrow)"), "rethrow name");
    printf("exc_census: thrown type names read from 4 real throws\n");
}

// ---- 4. texture re-add probe -------------------------------------------------------------------------------------------
static void test_tex() {
    TexProbe t;
    const char* a = "textures/a.png"; const char* b = "textures/b.png";
    CHECK(!t.on_add(7, a, strlen(a), 0.0), "add of a never-freed name");
    t.on_free(7, a, strlen(a), 10.0);
    CHECK(!t.on_add(4, a, strlen(a), 10.05), "same name, other type");
    CHECK(t.on_add(7, a, strlen(a), 10.05), "re-add after a free");
    CHECK(!t.on_add(7, a, strlen(a), 10.06), "second add (resource exists again)");
    t.on_free(7, a, strlen(a), 20.0);
    CHECK(t.on_add(7, a, strlen(a), 23.0), "re-add after the second free");
    t.on_free(7, b, strlen(b), 30.0);
    CHECK(t.on_add(7, b, strlen(b), 700.0), "late re-add");
    const TexType& ty = t.types[7];
    CHECK(ty.frees == 3 && ty.readds == 3 && ty.bins[0] == 1 && ty.bins[2] == 1 && ty.bins[6] == 1, "type counters / bins (%llu %llu)",
          (unsigned long long)ty.frees, (unsigned long long)ty.readds);
    CHECK(t.names[tex_fnv(7, a, strlen(a))].readds == 2, "per-name re-adds");
    TexProbe small; small.maxNames = 2;
    for (int i = 0; i < 5; i++) { char nm[32]; sprintf_s(nm, "n%d", i); small.on_free(1, nm, strlen(nm), 0); }
    CHECK(small.names.size() == 2 && small.dropped == 3, "name bound");
    printf("tex_reload_probe: free / re-add bookkeeping\n");
}

int main(int argc, char** argv) {
    const int ops = argc > 1 ? atoi(argv[1]) : 1000000;
    const uint32_t seed = argc > 2 ? (uint32_t)strtoul(argv[2], nullptr, 10) : 12345u;
    test_calloc(ops, seed);
    test_sstr(ops / 4, seed + 1);
    test_exc_names();
    test_tex();
    printf(g_fail ? "FAILED (%d)\n" : "PASS\n", g_fail);
    return g_fail ? 1 : 0;
}
