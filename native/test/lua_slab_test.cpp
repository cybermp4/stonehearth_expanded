// lua_slab_test.cpp - stress test for native\hook\lua_slab.h (the code the hook uses, unchanged).
// Fake "engine allocator" = malloc with a header that records the requested size, so a wrong osize on a forwarded
// free is caught. Every block carries a byte pattern that is verified on free / realloc / periodic full checks.
#ifdef LSLAB_HEADER
#include LSLAB_HEADER
#else
#include "../hook/lua_slab.h"
#endif
#include <intrin.h>
#include <queue>
#include <cstdio>
#include <cstdlib>
#include <vector>
#include <random>
#include <thread>
#include <atomic>
#include <mutex>
#include <chrono>

static int g_fail = 0;
#define CHECK(c, ...) do { if (!(c)) { g_fail++; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

struct Orig {
    std::atomic<uint64_t> allocs{0}, frees{0}, sizeErrors{0};
    void* alloc(size_t n) { uint8_t* p = (uint8_t*)malloc(n + 16); *(uint64_t*)p = n; *(uint64_t*)(p + 8) = 0xA110CA7Eull; allocs++; return p + 16; }
    void free(void* q, size_t osize) {
        uint8_t* p = (uint8_t*)q - 16;
        if (*(uint64_t*)(p + 8) != 0xA110CA7Eull || *(uint64_t*)p != osize) sizeErrors++;
        *(uint64_t*)(p + 8) = 0; ::free(p); frees++;
    }
};

struct Obj { uint8_t* p; size_t n; uint32_t seed; };
static inline uint8_t pat(uint32_t seed, size_t i) { return (uint8_t)(seed * 131u + (uint32_t)i * 7u + (uint32_t)(i >> 8)); }
static void fill(Obj& o) { for (size_t i = 0; i < o.n; i++) o.p[i] = pat(o.seed, i); }
static bool check(const Obj& o, size_t upto) { for (size_t i = 0; i < upto; i++) if (o.p[i] != pat(o.seed, i)) return false; return true; }

static size_t lua_like_size(std::mt19937_64& r) {
    unsigned x = (unsigned)(r() % 1000);
    if (x < 550) return 25 + r() % 100;                  // TStrings: 24-byte header + len + 1
    if (x < 800) { static const size_t f[] = { 40, 56, 64, 72, 80, 32, 48, 16, 8 }; return f[r() % 9]; }   // tables, closures, nodes
    if (x < 900) return 129 + r() % 384;                 // medium
    if (x < 980) return 513 + r() % 3584;                // large (forwarded)
    return 4097 + r() % 61440;
}

// the hook's lock (same algorithm as the engine's TBB spin byte)
static volatile char g_lock;
static inline void lk() { int s = 1; while (_InterlockedCompareExchange8(&g_lock, 1, 0) != 0) { if (s < 0x11) { for (int i = 0; i < s; i++) _mm_pause(); s *= 2; } else std::this_thread::yield(); } }
static inline void ulk() { _ReadWriteBarrier(); g_lock = 0; }

static void verify_stats(lslab::Heap& h, const std::vector<Obj>& live) {
    uint64_t blocks = 0, bytes = 0;
    for (auto& o : live) if (lslab::owns(h, o.p)) { blocks++; bytes += lslab::class_size(lslab::class_of(o.n)); }
    CHECK(h.st.liveBlocks == blocks, "liveBlocks %llu != %llu", (unsigned long long)h.st.liveBlocks, (unsigned long long)blocks);
    CHECK(h.st.liveBytes == bytes, "liveBytes %llu != %llu", (unsigned long long)h.st.liveBytes, (unsigned long long)bytes);
    CHECK(h.st.badFree == 0 && h.st.sizeMismatch == 0, "badFree %llu sizeMismatch %llu", (unsigned long long)h.st.badFree, (unsigned long long)h.st.sizeMismatch);
    CHECK(h.st.activeSlabs + h.st.emptySlabs + h.st.decommittedSlabs + h.st.trimmingSlabs == h.hwmSlabs, "slab accounting %llu+%llu+%llu+%llu != %zu",
          (unsigned long long)h.st.activeSlabs, (unsigned long long)h.st.emptySlabs, (unsigned long long)h.st.decommittedSlabs, (unsigned long long)h.st.trimmingSlabs, h.hwmSlabs);
}

static void do_trim(lslab::Heap& h, size_t keep, bool locked) {
    size_t n = 0;
    if (locked) lk();
    lslab::Slab* c = lslab::trim_detach(h, keep, 4096, &n);
    if (locked) ulk();
    lslab::trim_decommit(h, c);
    if (locked) lk();
    lslab::trim_attach(h, c);
    if (locked) ulk();
}

// ---- 1. single thread: GC-like waves, pre-hook blocks, reallocs across classes / small<->large, trims
static void test_single() {
    lslab::Heap h; CHECK(lslab::init(h, (size_t)8 << 30, true), "init");
    Orig orig; lslab::Counters k = {};
    auto oa = [&](size_t n) { return orig.alloc(n); };
    auto of = [&](void* p, size_t n) { orig.free(p, n); };
    std::mt19937_64 r(12345);
    std::vector<Obj> live; live.reserve(400000);
    for (int i = 0; i < 20000; i++) { Obj o; o.n = lua_like_size(r); o.seed = (uint32_t)r(); o.p = (uint8_t*)orig.alloc(o.n); fill(o); live.push_back(o); }   // "allocated before the hook"
    size_t target = 300000; uint64_t peakCommittedSlabs = 0;
    const int kOps = 12000000;
    for (int op = 0; op < kOps; op++) {
        if (op % 2000000 == 0) target = target == 300000 ? 60000 : 300000;     // grow / collect waves
        unsigned what = (unsigned)(r() % 100);
        if (live.size() < target ? what < 55 : what < 15) {                    // alloc
            Obj o; o.n = lua_like_size(r); o.seed = (uint32_t)r();
            o.p = (uint8_t*)lslab::realloc_any(h, nullptr, 0, o.n, oa, of, k); CHECK(o.p, "alloc null"); fill(o); live.push_back(o);
        } else if (what < 80 && !live.empty()) {                                // free
            size_t i = r() % live.size(); Obj o = live[i];
            CHECK(check(o, o.n), "pattern broken before free (n=%zu)", o.n);
            void* x = lslab::realloc_any(h, o.p, o.n, 0, oa, of, k); CHECK(!x, "free returned non-null");
            live[i] = live.back(); live.pop_back();
        } else if (!live.empty()) {                                             // realloc
            size_t i = r() % live.size(); Obj& o = live[i];
            long long d = (long long)o.n + (long long)(r() % 64) - 24;      // Lua-like grow/shrink by a few bytes
            size_t nn = (r() % 4 == 0) ? lua_like_size(r) : (size_t)(d < 1 ? 1 : d);
            uint8_t* np = (uint8_t*)lslab::realloc_any(h, o.p, o.n, nn, oa, of, k); CHECK(np, "realloc null");
            Obj t = o; t.p = np; CHECK(check(t, o.n < nn ? o.n : nn), "realloc lost data (%zu -> %zu)", o.n, nn);
            o.p = np; o.n = nn; o.seed = (uint32_t)r(); fill(o);
        }
        uint64_t committed = h.st.activeSlabs + h.st.emptySlabs; if (committed > peakCommittedSlabs) peakCommittedSlabs = committed;
        if (op % 250000 == 0) do_trim(h, 16, false);
        if (op % 1000000 == 0) {
            for (auto& o : live) if (!check(o, o.n)) { CHECK(false, "periodic pattern check failed (n=%zu)", o.n); break; }
            verify_stats(h, live);
        }
    }
    verify_stats(h, live);
    for (auto& o : live) { CHECK(check(o, o.n), "final pattern"); lslab::realloc_any(h, o.p, o.n, 0, oa, of, k); }
    live.clear();
    CHECK(h.st.liveBlocks == 0 && h.st.liveBytes == 0, "not empty at the end");
    CHECK(orig.sizeErrors == 0, "engine allocator got a wrong osize %llu times", (unsigned long long)orig.sizeErrors.load());
    CHECK(orig.allocs == orig.frees, "engine allocator leak %llu vs %llu", (unsigned long long)orig.allocs.load(), (unsigned long long)orig.frees.load());
    do_trim(h, 0, false);
    printf("single: hwm %zu slabs (%.0f MB), peak committed %.0f MB, now active %llu (kept-empty per class) empty %llu decommitted %llu, commits %llu decommits %llu\n",
           h.hwmSlabs, h.hwmSlabs * 64 / 1024.0, peakCommittedSlabs * 64 / 1024.0, (unsigned long long)h.st.activeSlabs, (unsigned long long)h.st.emptySlabs,
           (unsigned long long)h.st.decommittedSlabs, (unsigned long long)h.st.commits, (unsigned long long)h.st.decommits);
    printf("        allocs %llu frees %llu moves %llu in-place %llu fallbacks %llu forwarded frees %llu\n", (unsigned long long)k.allocs, (unsigned long long)k.frees,
           (unsigned long long)k.moves, (unsigned long long)k.inPlace, (unsigned long long)k.fallbackAllocs, (unsigned long long)k.origFrees);
    CHECK(h.st.activeSlabs <= lslab::kClasses, "more kept-empty slabs than classes: %llu", (unsigned long long)h.st.activeSlabs);
}

// ---- 2. range exhaustion: tiny reserve -> fallbacks to the engine allocator, frees still routed correctly
static void test_exhaustion() {
    lslab::Heap h; CHECK(lslab::init(h, 16 * lslab::kSlabSize, true), "init small");
    Orig orig; lslab::Counters k = {};
    auto oa = [&](size_t n) { return orig.alloc(n); };
    auto of = [&](void* p, size_t n) { orig.free(p, n); };
    std::vector<Obj> live; std::mt19937_64 r(7);
    for (int i = 0; i < 200000; i++) { Obj o; o.n = 1 + r() % 512; o.seed = (uint32_t)r(); o.p = (uint8_t*)lslab::realloc_any(h, nullptr, 0, o.n, oa, of, k); fill(o); live.push_back(o); }
    CHECK(k.fallbackAllocs > 0, "expected fallbacks");
    for (auto& o : live) { CHECK(check(o, o.n), "pattern"); lslab::realloc_any(h, o.p, o.n, 0, oa, of, k); }
    CHECK(h.st.liveBlocks == 0 && orig.sizeErrors == 0 && orig.allocs == orig.frees, "exhaustion accounting");
    printf("exhaustion: %zu slabs max, fallbacks %llu (ok)\n", h.maxSlabs, (unsigned long long)k.fallbackAllocs);
}

// ---- 3. no thrash: one object allocated/freed repeatedly must not commit/decommit
static void test_thrash() {
    lslab::Heap h; CHECK(lslab::init(h, (size_t)1 << 30, true), "init");
    Orig orig; lslab::Counters k = {};
    auto oa = [&](size_t n) { return orig.alloc(n); };
    auto of = [&](void* p, size_t n) { orig.free(p, n); };
    for (int i = 0; i < 1000000; i++) { void* p = lslab::realloc_any(h, nullptr, 0, 40, oa, of, k); lslab::realloc_any(h, p, 40, 0, oa, of, k); }
    CHECK(h.st.commits == 1, "thrash: %llu commits", (unsigned long long)h.st.commits);
    printf("thrash: commits %llu (ok)\n", (unsigned long long)h.st.commits);
}

// ---- 4. threads: two mutator threads (cross-thread frees through a mailbox) + a trimming thread, shared lock
static void test_threads() {
    static lslab::Heap h; CHECK(lslab::init(h, (size_t)8 << 30, true), "init");
    static Orig orig; static lslab::Counters k = {};
    std::mutex mbLock; std::vector<Obj> mailbox;
    std::atomic<bool> stop{false};
    auto oa = [](size_t n) { return orig.alloc(n); };
    auto of = [](void* p, size_t n) { orig.free(p, n); };
    auto mut = [&](int id) {
        std::mt19937_64 r(1000 + id); std::vector<Obj> live; live.reserve(200000);
        for (int op = 0; op < 6000000; op++) {
            unsigned what = (unsigned)(r() % 100);
            if (what < 50 || live.size() < 1000) {
                Obj o; o.n = lua_like_size(r); o.seed = (uint32_t)r();
                lk(); o.p = (uint8_t*)lslab::realloc_any(h, nullptr, 0, o.n, oa, of, k); ulk(); fill(o); live.push_back(o);
            } else if (what < 90) {
                size_t i = r() % live.size(); Obj o = live[i]; live[i] = live.back(); live.pop_back();
                if (!check(o, o.n)) CHECK(false, "thread %d pattern before free", id);
                if (what < 60) { std::lock_guard<std::mutex> g(mbLock); mailbox.push_back(o); }   // the other thread frees it
                else { lk(); lslab::realloc_any(h, o.p, o.n, 0, oa, of, k); ulk(); }
            } else {
                size_t i = r() % live.size(); Obj& o = live[i]; size_t nn = lua_like_size(r);
                lk(); uint8_t* np = (uint8_t*)lslab::realloc_any(h, o.p, o.n, nn, oa, of, k); ulk();
                Obj t = o; t.p = np; if (!check(t, o.n < nn ? o.n : nn)) CHECK(false, "thread %d realloc data", id);
                o.p = np; o.n = nn; o.seed = (uint32_t)r(); fill(o);
            }
            if (op % 64 == 0) {
                std::vector<Obj> take; { std::lock_guard<std::mutex> g(mbLock); take.swap(mailbox); }
                for (auto& o : take) { if (!check(o, o.n)) CHECK(false, "mailbox pattern"); lk(); lslab::realloc_any(h, o.p, o.n, 0, oa, of, k); ulk(); }
            }
            if (live.size() > 150000) {                                         // "GC": drop half
                for (size_t j = 0; j < live.size() / 2; j++) { Obj o = live.back(); live.pop_back(); lk(); lslab::realloc_any(h, o.p, o.n, 0, oa, of, k); ulk(); }
            }
        }
        for (auto& o : live) { if (!check(o, o.n)) CHECK(false, "final"); lk(); lslab::realloc_any(h, o.p, o.n, 0, oa, of, k); ulk(); }
    };
    std::thread trimmer([&] { while (!stop) { do_trim(h, 8, true); std::this_thread::sleep_for(std::chrono::milliseconds(1)); } });
    auto t0 = std::chrono::steady_clock::now();
    std::thread a(mut, 1), b(mut, 2); a.join(); b.join();
    double s = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
    stop = true; trimmer.join();
    for (auto& o : mailbox) { lslab::realloc_any(h, o.p, o.n, 0, oa, of, k); }
    CHECK(h.st.liveBlocks == 0 && h.st.liveBytes == 0, "threads: not empty (%llu)", (unsigned long long)h.st.liveBlocks);
    CHECK(h.st.badFree == 0 && h.st.sizeMismatch == 0 && orig.sizeErrors == 0 && orig.allocs == orig.frees, "threads: accounting");
    printf("threads: 2 x 6M ops in %.2f s, commits %llu decommits %llu, fallbacks %llu\n", s, (unsigned long long)h.st.commits,
           (unsigned long long)h.st.decommits, (unsigned long long)k.fallbackAllocs);
}

// ---- 5. speed: alloc/free mix of small Lua-like sizes, lock included (single thread, uncontended)
static void bench() {
    lslab::Heap h; lslab::init(h, (size_t)8 << 30, false);
    Orig orig; lslab::Counters k = {};
    auto oa = [&](size_t n) { return orig.alloc(n); };
    auto of = [&](void* p, size_t n) { orig.free(p, n); };
    std::mt19937_64 r(99); std::vector<std::pair<void*, size_t>> live; live.reserve(1 << 20);
    std::vector<size_t> sizes(1 << 20); for (auto& s : sizes) { s = lua_like_size(r); if (s > 512) s = 40; }
    for (int i = 0; i < 200000; i++) { size_t n = sizes[i]; lk(); live.push_back({ lslab::realloc_any(h, nullptr, 0, n, oa, of, k), n }); ulk(); }
    auto t0 = std::chrono::steady_clock::now();
    const int N = 20000000;
    for (int i = 0; i < N; i++) {
        size_t j = (size_t)(r() % live.size());
        lk(); lslab::realloc_any(h, live[j].first, live[j].second, 0, oa, of, k); ulk();
        size_t n = sizes[i & ((1 << 20) - 1)];
        lk(); live[j] = { lslab::realloc_any(h, nullptr, 0, n, oa, of, k), n }; ulk();
    }
    double ns = std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now() - t0).count() / (2.0 * N);
    printf("bench: %.1f ns per alloc or free (incl. lock, random order, 200k live)\n", ns);
    for (auto& e : live) lslab::realloc_any(h, e.first, e.second, 0, oa, of, k);
}

// ---- 6. fragmentation under a Lua-GC-like workload: lifetimes young / medium / permanent, frees in sweeps
static void test_frag() {
    lslab::Heap h; lslab::init(h, (size_t)16 << 30, false);
    Orig orig; lslab::Counters k = {};
    auto oa = [&](size_t n) { return orig.alloc(n); };
    auto of = [&](void* p, size_t n) { orig.free(p, n); };
    std::mt19937_64 r(4242);
    struct Ev { uint64_t at; void* p; size_t n; bool operator>(const Ev& o) const { return at > o.at; } };
    std::priority_queue<Ev, std::vector<Ev>, std::greater<Ev>> q;
    const uint64_t N = 30000000; double worst = 0, sum = 0; int samples = 0;
    for (uint64_t i = 1; i <= N; i++) {
        size_t n = lua_like_size(r); if (n > 512) n = 25 + n % 100;
        void* p = lslab::realloc_any(h, nullptr, 0, n, oa, of, k);
        unsigned x = (unsigned)(r() % 1000);
        uint64_t life = x < 700 ? r() % 60000 : x < 995 ? r() % 3000000 : ~0ull / 2;   // 70 % young, 29.5 % medium, 0.5 % permanent
        q.push({ i + life, p, n });
        if (i % 200000 == 0) {                                   // GC sweep
            while (!q.empty() && q.top().at <= i) { lslab::realloc_any(h, q.top().p, q.top().n, 0, oa, of, k); q.pop(); }
            if (i > N / 3) {
                double ratio = (double)(h.st.activeSlabs * lslab::kSlabSize) / (double)h.st.liveBytes;
                if (ratio > worst) worst = ratio; sum += ratio; samples++;
            }
        }
    }
    printf("frag (slab %zu KB): live %.0f MB, active slabs %.0f MB, empty %.0f MB -> active/live avg %.3f worst %.3f\n",
           lslab::kSlabSize / 1024, h.st.liveBytes / 1048576.0, h.st.activeSlabs * (double)lslab::kSlabSize / 1048576.0,
           h.st.emptySlabs * (double)lslab::kSlabSize / 1048576.0, sum / samples, worst);
    while (!q.empty()) { lslab::realloc_any(h, q.top().p, q.top().n, 0, oa, of, k); q.pop(); }
}

int main(int argc, char** argv) {
    if (argc > 1 && !strcmp(argv[1], "frag")) { test_frag(); return 0; }
    test_thrash();
    test_exhaustion();
    test_single();
    test_threads();
    bench();
    printf(g_fail ? "RESULT: %d FAILURES\n" : "RESULT: ALL PASSED\n", g_fail);
    return g_fail ? 1 : 0;
}
