// geo_cache_test.cpp - offline test of the shared-geometry cache fixes (native\hook\geo_cache.h, geo_cache_key /
// geo_cache_evict) on a synthetic MSVC-layout unordered_map like GeometryCreationUtils+0x50: list head node, list size,
// bucket vector with 2 node pointers per bucket ([lo, hi], empty = {head, head}), mask, bucket count; 0x48-byte nodes
// (next, prev, key, hash +0x30, GeometryMap* +0x38, control block +0x40); fake control blocks (uses at +8) and fake
// GeometryMaps (inner list head +8, size +0x10; inner node geometry +0x38, control block +0x40).
// Covers: erase of the first / last / middle / only node of a bucket (bucket [lo, hi] invariants, list links, size), the
// destruction through a list clear that behaves like the engine's 0x180866A30 on the one-node fake list, the two-strike
// selection, the inner-refcount / scene test, the key choice of the insert detour, the generator check, whole passes.
#define GEOC_TEST
#include "../hook/geo_cache.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <set>
#include <map>
#include <random>
#include <string>

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

using geoc::rp; using geoc::rq; using geoc::wp;

struct Ctrl { void* vt; int32_t uses; int32_t weaks; };      // MSVC _Ref_count_base layout
static std::set<uint8_t*> g_freedNodes;                      // nodes our fake clear freed
static std::set<Ctrl*> g_released;                           // control blocks whose last use went

// list clear with the semantics of the engine's 0x180866A30 (list* = {head*, size}): unlink all, release each node's
// control block at +0x40, free each node, never the head
static void fake_clear(geoc::FakeList* fl) {
    uint8_t* head = fl->head;
    uint8_t* n = rp(head, 0);
    wp(head, 0, head); wp(head, 8, head); fl->size = 0;
    while (n != fl->head) {
        uint8_t* next = rp(n, 0);
        Ctrl* c = (Ctrl*)rp(n, 0x40);
        if (c && --c->uses == 0) g_released.insert(c);
        g_freedNodes.insert(n);
        free(n);
        n = next;
    }
}

struct Syn {                                                 // a synthetic cache map
    uint8_t m[0x40] = {};
    uint8_t* head = nullptr;
    uint8_t** vec = nullptr;
    uint64_t nb = 0;
    std::vector<Ctrl*> ctrls; std::vector<uint8_t*> gms;     // owned fakes (freed at the end)
    explicit Syn(uint64_t buckets) {
        nb = buckets;
        head = (uint8_t*)calloc(1, 0x48); wp(head, 0, head); wp(head, 8, head);
        vec = (uint8_t**)malloc(sizeof(uint8_t*) * 2 * nb);
        for (uint64_t i = 0; i < 2 * nb; i++) vec[i] = head;
        wp(m, geoc::kMapHead, head); *(uint64_t*)(m + geoc::kMapSize) = 0;
        wp(m, geoc::kMapVec, (uint8_t*)vec); wp(m, geoc::kMapVecEnd, (uint8_t*)(vec + 2 * nb));
        *(uint64_t*)(m + geoc::kMapMask) = nb - 1; *(uint64_t*)(m + geoc::kMapBuckets) = nb;
    }
    ~Syn() {
        std::vector<uint8_t*> all; geoc::walk(m, all);
        for (uint8_t* n : all) free(n);
        free(head); free(vec);
        for (Ctrl* c : ctrls) delete c;
        for (uint8_t* g : gms) { uint8_t* ih = rp(g, 8); for (uint8_t* in = rp(ih, 0); in != ih;) { uint8_t* nx = rp(in, 0); free(in); in = nx; } free(ih); free(g); }
    }
    uint64_t size() const { return rq(m, geoc::kMapSize); }
    Ctrl* ctrl(int uses) { Ctrl* c = new Ctrl{ nullptr, uses, 1 }; ctrls.push_back(c); return c; }
    // a GeometryMap with geometries g (each with its own control block of `use` uses); nullptr entries = no geometry
    uint8_t* gm(const std::vector<std::pair<uint8_t*, int>>& geos) {
        uint8_t* g = (uint8_t*)calloc(1, 0x40); uint8_t* ih = (uint8_t*)calloc(1, 0x48);
        wp(ih, 0, ih); wp(ih, 8, ih); wp(g, 8, ih); *(uint64_t*)(g + 0x10) = 0;
        for (auto& x : geos) {
            uint8_t* in = (uint8_t*)calloc(1, 0x48);
            wp(in, 0x38, x.first); wp(in, 0x40, x.first ? (uint8_t*)ctrl(x.second) : nullptr);
            uint8_t* last = rp(ih, 8); wp(in, 0, ih); wp(in, 8, last); wp(last, 0, in); wp(ih, 8, in);
            *(uint64_t*)(g + 0x10) += 1;
        }
        gms.push_back(g);
        return g;
    }
    // MSVC-style insert: an empty bucket's node goes to the list end, otherwise before the bucket's first node
    uint8_t* insert(uint64_t hash, uint8_t* gmp, Ctrl* c) {
        uint8_t* n = (uint8_t*)calloc(1, 0x48);
        *(uint64_t*)(n + 0x30) = hash; wp(n, 0x38, gmp); wp(n, 0x40, (uint8_t*)c);
        const uint64_t b = hash & (nb - 1);
        uint8_t* where = vec[2 * b] == head ? head : vec[2 * b];
        uint8_t* pv = rp(where, 8);
        wp(n, 0, where); wp(n, 8, pv); wp(pv, 0, n); wp(where, 8, n);
        if (vec[2 * b] == head) { vec[2 * b] = n; vec[2 * b + 1] = n; } else vec[2 * b] = n;
        *(uint64_t*)(m + geoc::kMapSize) += 1;
        return n;
    }
    // every invariant of an MSVC unordered_map: list links + size, buckets contiguous, [lo, hi] exact
    bool check(std::string& why) const {
        std::vector<uint8_t*> all;
        if (!geoc::walk(m, all)) { why = "walk"; return false; }
        std::map<uint64_t, std::vector<uint8_t*>> byBucket;
        for (uint8_t* n : all) byBucket[rq(n, 0x30) & (nb - 1)].push_back(n);
        for (uint64_t b = 0; b < nb; b++) {
            uint8_t* lo = vec[2 * b]; uint8_t* hi = vec[2 * b + 1];
            auto it = byBucket.find(b);
            if (it == byBucket.end()) { if (lo != head || hi != head) { why = "empty bucket not {head, head}: " + std::to_string(b); return false; } continue; }
            const std::vector<uint8_t*>& v = it->second;
            if (lo != v.front() || hi != v.back()) { why = "bucket range wrong: " + std::to_string(b); return false; }
            uint8_t* p = lo;                                 // contiguous: lo .. hi in list order are exactly v
            for (size_t i = 0; i < v.size(); i++, p = rp(p, 0)) if (p != v[i]) { why = "bucket not contiguous: " + std::to_string(b); return false; }
        }
        return true;
    }
};

static uint64_t hash_in(uint64_t bucket, uint64_t nb, uint64_t salt) { return bucket + nb * (salt + 1); }

// ---- 1. erase first / last / middle / only node of a bucket
static void erase_cases() {
    for (int which = 0; which < 4; which++) {                // 0 first, 1 middle, 2 last, 3 only
        Syn s(8);
        uint8_t* b3[3]; uint8_t* only = nullptr;
        s.insert(hash_in(1, 8, 0), s.gm({}), s.ctrl(1));
        for (int i = 0; i < 3; i++) b3[i] = s.insert(hash_in(3, 8, (uint64_t)i), s.gm({}), s.ctrl(1));
        only = s.insert(hash_in(5, 8, 0), s.gm({}), s.ctrl(1));
        s.insert(hash_in(6, 8, 0), s.gm({}), s.ctrl(1)); s.insert(hash_in(6, 8, 1), s.gm({}), s.ctrl(1));
        std::string why; CHECK(s.check(why), "case %d before: %s", which, why.c_str());
        // bucket 3 in list order: insert puts each new node first, so order is b3[2], b3[1], b3[0]
        uint8_t* lo3 = s.vec[6]; uint8_t* hi3 = s.vec[7];
        CHECK(lo3 == b3[2] && hi3 == b3[0], "case %d: synthetic bucket order", which);
        uint8_t* victim = which == 0 ? lo3 : which == 1 ? rp(lo3, 0) : which == 2 ? hi3 : only;
        CHECK(geoc::in_bucket(s.m, victim), "case %d: in_bucket", which);
        const uint64_t before = s.size();
        Ctrl* vc = (Ctrl*)rp(victim, 0x40);
        geoc::unlink_node(s.m, victim);
        CHECK(s.size() == before - 1, "case %d: size %llu", which, (unsigned long long)s.size());
        CHECK(s.check(why), "case %d after unlink: %s", which, why.c_str());
        if (which == 3) CHECK(s.vec[10] == s.head && s.vec[11] == s.head, "only node: bucket 5 not emptied");
        else {
            uint8_t* lo = s.vec[6]; uint8_t* hi = s.vec[7];
            int cnt = 0; for (uint8_t* p = lo;; p = rp(p, 0)) { cnt++; if (p == hi) break; }
            CHECK(cnt == 2, "case %d: bucket 3 has %d nodes", which, cnt);
            CHECK(lo != victim && hi != victim, "case %d: bucket still points at the erased node", which);
        }
        g_freedNodes.clear(); g_released.clear();
        geoc::destroy_node(victim, fake_clear);
        CHECK(g_freedNodes.size() == 1 && g_freedNodes.count(victim), "case %d: the fake clear freed %zu nodes", which, g_freedNodes.size());
        CHECK(g_released.count(vc) && vc->uses == 0, "case %d: the entry's shared_ptr was not released", which);
        CHECK(s.check(why), "case %d after destroy: %s", which, why.c_str());
    }
    // erase every node one by one in a random order: invariants after each
    std::mt19937_64 rng(7);
    Syn s(16);
    std::vector<uint8_t*> nodes;
    for (int i = 0; i < 200; i++) nodes.push_back(s.insert(rng(), s.gm({}), s.ctrl(1)));
    std::shuffle(nodes.begin(), nodes.end(), rng);
    bool ok = true; std::string why;
    for (uint8_t* n : nodes) {
        if (!geoc::in_bucket(s.m, n)) { ok = false; why = "in_bucket"; break; }
        geoc::unlink_node(s.m, n); geoc::destroy_node(n, fake_clear);
        if (!s.check(why)) { ok = false; break; }
    }
    CHECK(ok, "random erase order: %s", why.c_str());
    CHECK(s.size() == 0, "random erase: size %llu", (unsigned long long)s.size());
    bool allEmpty = true; for (uint64_t i = 0; i < 32; i++) if (s.vec[i] != s.head) allEmpty = false;
    CHECK(allEmpty, "random erase: buckets not all {head, head}");
    CHECK(rp(s.head, 0) == s.head && rp(s.head, 8) == s.head, "random erase: head links");
}

// ---- 2. two strikes
static void strikes() {
    using geoc::Strike;
    Strike A{ 1, 10, 100 }, B{ 2, 20, 200 }, C{ 3, 30, 300 }, A2{ 1, 11, 100 };   // A2: same node, GeometryMap overwritten
    std::vector<uint8_t> drop; std::vector<Strike> next, prev;
    geoc::two_strikes({ A, B }, prev, drop, next);
    CHECK(drop.size() == 2 && !drop[0] && !drop[1] && next.size() == 2, "pass 1: nothing dropped, two strikes");
    prev = next;
    geoc::two_strikes({ A, C }, prev, drop, next);                // A: second strike -> drop; B gone; C first strike
    CHECK(drop[0] == 1 && drop[1] == 0, "pass 2: drop A only");
    CHECK(next.size() == 1 && next[0] == C, "pass 2: strikes = {C}");
    prev = next;
    geoc::two_strikes({ B }, prev, drop, next);                   // B qualified before, but not in the last pass: strike only
    CHECK(!drop[0] && next.size() == 1 && next[0] == B, "pass 3: B only struck again");
    prev = { A };
    geoc::two_strikes({ A2 }, prev, drop, next);                  // same node, other GeometryMap: not the same entry
    CHECK(!drop[0] && next.size() == 1 && next[0] == A2, "node reuse: no drop");
    prev = { Strike{ 1, 10, 999 } };
    geoc::two_strikes({ A }, prev, drop, next);                   // same node + GeometryMap, other hash
    CHECK(!drop[0], "hash change: no drop");
    geoc::two_strikes({}, { A, B }, drop, next);
    CHECK(drop.empty() && next.empty(), "no candidates: strikes cleared");
}

// ---- 3. which entries nothing but the cache uses
static std::map<const uint8_t*, int> g_geoIdle;                 // fake scene state: geometry -> 1 idle / 0 in the scene / -1 unknown
static int fake_geom_idle(const uint8_t* g) { auto it = g_geoIdle.find(g); return it == g_geoIdle.end() ? -1 : it->second; }
static uint8_t g_geos[64][16];
static void inner_tests() {
    Syn s(8);
    g_geoIdle.clear();
    for (int i = 0; i < 64; i++) g_geoIdle[g_geos[i]] = 1;
    g_geoIdle[g_geos[5]] = 0;                                   // in the scene
    g_geoIdle[g_geos[6]] = -1;                                  // unresolved resource
    auto idle = [&](uint8_t* n, uint32_t* g = nullptr) { geoc::Why w; return geoc::entry_idle(n, fake_geom_idle, w, g); };
    uint32_t ng = 0;
    uint8_t* e1 = s.insert(1, s.gm({ { g_geos[0], 1 }, { g_geos[1], 1 } }), s.ctrl(1));
    CHECK(idle(e1, &ng) == 1 && ng == 2, "two idle geometries: idle (%u)", ng);
    uint8_t* e2 = s.insert(2, s.gm({ { g_geos[2], 1 } }), s.ctrl(2));
    CHECK(idle(e2) == 0, "GeometryMap held elsewhere: used");
    uint8_t* e3 = s.insert(3, s.gm({ { g_geos[3], 1 }, { g_geos[4], 2 } }), s.ctrl(1));
    CHECK(idle(e3) == 0, "a geometry held elsewhere: used");
    uint8_t* e4 = s.insert(4, s.gm({ { g_geos[7], 1 }, { g_geos[5], 1 } }), s.ctrl(1));
    CHECK(idle(e4) == 0, "a geometry in the scene: used");
    uint8_t* e5 = s.insert(5, s.gm({ { g_geos[6], 1 } }), s.ctrl(1));
    CHECK(idle(e5) == -1, "unresolved resource: unknown");
    uint8_t* e6 = s.insert(6, s.gm({ { nullptr, 0 }, { g_geos[8], 1 } }), s.ctrl(1));
    CHECK(idle(e6, &ng) == 1 && ng == 1, "a material without geometry is skipped");
    uint8_t* e7 = s.insert(7, s.gm({}), s.ctrl(1));
    CHECK(idle(e7, &ng) == 1 && ng == 0, "empty GeometryMap: idle");
    uint8_t* e8 = s.insert(8, s.gm({ { g_geos[9], 1 } }), s.ctrl(1));
    *(uint64_t*)(rp(e8, 0x38) + 0x10) = 2;                      // inner size disagrees with the list
    CHECK(idle(e8) == -1, "inner size mismatch: unknown");
    uint8_t* e9 = s.insert(9, s.gm({ { g_geos[10], 1 } }), s.ctrl(1));
    wp(rp(rp(rp(e9, 0x38), 8), 0), 0x40, nullptr);              // geometry without a control block
    CHECK(idle(e9) == -1, "geometry without control block: unknown");
    uint8_t* e10 = s.insert(10, nullptr, s.ctrl(1));
    CHECK(idle(e10) == -1, "no GeometryMap: unknown");
    geoc::Why w; for (uint8_t* n : { e1, e2, e3, e4, e5, e6, e7, e8, e9, e10 }) geoc::entry_idle(n, fake_geom_idle, w);
    CHECK(w.outerUsed == 1 && w.innerUsed == 1 && w.inScene == 1 && w.unknown == 4, "why counters %llu %llu %llu %llu",
          (unsigned long long)w.outerUsed, (unsigned long long)w.innerUsed, (unsigned long long)w.inScene, (unsigned long long)w.unknown);
    wp(e10, 0x38, s.gm({}));                                    // (so the destructor can walk it)
}

// ---- 4. the insert detour's key choice
static geoc::Key mk(const std::string& s, uint64_t hash, std::vector<char*>& heap) {
    geoc::Key k; memset(&k, 0, sizeof(k));
    k.size = s.size(); k.hash = hash;
    if (s.size() <= 15) { k.cap = 15; memcpy(k.u.buf, s.data(), s.size()); }
    else { k.cap = s.size() + 7; char* p = (char*)calloc(1, (size_t)k.cap + 1); memcpy(p, s.data(), s.size()); k.u.ptr = p; heap.push_back(p); }
    return k;
}
static void key_tests() {
    std::vector<char*> heap;
    const std::string base = "useSkeletonOrigin1matrix0x1234matrix3";
    geoc::Key orig = mk(base, 111, heap);
    geoc::Key ext = mk(base + "color=#ff0000,material=metal,", 222, heap);
    CHECK(geoc::choose_insert_key(&orig, &ext) == &ext, "appended key: use the extended copy");
    geoc::Key same = mk(base, 111, heap);
    CHECK(geoc::choose_insert_key(&orig, &same) == &same, "nothing appended, same hash: the copy (identical)");
    geoc::Key sameBadHash = mk(base, 112, heap);
    CHECK(geoc::choose_insert_key(&orig, &sameBadHash) == &orig, "nothing appended, other hash: original");
    geoc::Key shorter = mk(base.substr(0, 10), 5, heap);
    CHECK(geoc::choose_insert_key(&orig, &shorter) == &orig, "shorter: original");
    geoc::Key other = mk("useSkeletonOrigin0matrix0x9999matrix3color=#ff0000,", 7, heap);
    CHECK(geoc::choose_insert_key(&orig, &other) == &orig, "not a prefix: original");
    CHECK(geoc::choose_insert_key(&orig, nullptr) == &orig, "no copy: original");
    geoc::Key bad = ext; bad.size = bad.cap + 1;
    CHECK(geoc::choose_insert_key(&orig, &bad) == &orig, "size > capacity: original");
    geoc::Key badCap = ext; badCap.cap = 3;
    CHECK(geoc::choose_insert_key(&orig, &badCap) == &orig, "capacity < 15: original");
    geoc::Key nullHeap = ext; nullHeap.u.ptr = nullptr;
    CHECK(geoc::choose_insert_key(&orig, &nullHeap) == &orig, "heap string without buffer: original");
    geoc::Key sOrig = mk("abc", 1, heap), sExt = mk("abcmaterial=x,", 2, heap);   // SSO original, SSO extended
    CHECK(geoc::choose_insert_key(&sOrig, &sExt) == &sExt, "short strings: extended");
    geoc::Key lExt = mk("abc" + std::string(40, 'm'), 3, heap);                    // SSO original, heap extended
    CHECK(geoc::choose_insert_key(&sOrig, &lExt) == &lExt, "short original, long copy: extended");
    geoc::Key empty = mk("", 9, heap), eExt = mk("color=#00ff00,", 10, heap);
    CHECK(geoc::choose_insert_key(&empty, &eExt) == &eExt, "empty original: extended");
    for (char* p : heap) free(p);
}

// ---- 5. generator check
static void gen_tests() {
    uint8_t rri[0x200] = {}; const void* vt = (const void*)0x12345678;
    void* gen[8] = {}; gen[0] = (void*)vt; gen[1] = rri; gen[7] = gen;
    CHECK(geoc::gen_rri(gen, rri + 0x128, vt) == rri, "the known lambda for this RRI");
    CHECK(geoc::gen_rri(gen, rri + 0x120, vt) == nullptr, "material map of another RRI");
    CHECK(geoc::gen_rri(gen, rri + 0x128, (const void*)0x1) == nullptr, "other lambda type");
    void* gen2[8]; memcpy(gen2, gen, sizeof(gen)); gen2[7] = gen;   // _Impl not pointing at itself
    CHECK(geoc::gen_rri(gen2, rri + 0x128, vt) == nullptr, "heap-stored callable");
    CHECK(geoc::gen_rri(nullptr, rri + 0x128, vt) == nullptr, "no generator");
    void* gen3[8]; memcpy(gen3, gen, sizeof(gen)); gen3[1] = nullptr; gen3[7] = gen3;
    CHECK(geoc::gen_rri(gen3, (uint8_t*)0x128, vt) == nullptr, "null RRI");
}

// ---- 6. whole passes
static void pass_tests() {
    std::mt19937_64 rng(42);
    Syn s(256);
    g_geoIdle.clear();
    static uint8_t geos[2000][16];
    std::vector<uint8_t*> nodes; std::vector<int> geoBase;
    for (int i = 0; i < 600; i++) {
        const int k = (int)(rng() % 3) + 1;                     // 1..3 materials
        std::vector<std::pair<uint8_t*, int>> v;
        for (int j = 0; j < k; j++) { uint8_t* g = geos[i * 3 + j]; v.push_back({ g, 1 }); g_geoIdle[g] = (rng() % 3) ? 1 : 0; }
        nodes.push_back(s.insert(rng(), s.gm(v), s.ctrl(1)));
    }
    auto isIdle = [&](uint8_t* n) { geoc::Why w; return geoc::entry_idle(n, fake_geom_idle, w) == 1; };
    std::set<uint8_t*> idle1; for (uint8_t* n : nodes) if (isIdle(n)) idle1.insert(n);
    std::vector<geoc::Strike> strikes;
    geoc::PassStats st1; g_freedNodes.clear();
    geoc::run_pass(s.m, strikes, fake_geom_idle, fake_clear, st1);
    std::string why;
    CHECK(!st1.aborted && st1.dropped == 0 && st1.before == 600 && st1.after == 600, "pass 1: nothing dropped (%llu)", (unsigned long long)st1.dropped);
    CHECK(st1.idle == idle1.size() && st1.struck == idle1.size(), "pass 1: %llu idle, %llu struck, want %zu", (unsigned long long)st1.idle,
          (unsigned long long)st1.struck, idle1.size());
    // between the passes: some idle entries get used (a geometry enters the scene), one GeometryMap is overwritten in place
    std::set<uint8_t*> changed; int nChanged = 0;
    for (uint8_t* n : idle1) {
        if (nChanged >= 40) break;
        uint8_t* ih = rp(rp(n, 0x38), 8); uint8_t* in = rp(ih, 0);
        g_geoIdle[rp(in, 0x38)] = 0; changed.insert(n); nChanged++;
    }
    uint8_t* overwritten = nullptr;
    for (uint8_t* n : idle1) if (!changed.count(n)) { overwritten = n; break; }
    if (overwritten) { wp(overwritten, 0x38, s.gm({ { geos[1999], 1 } })); g_geoIdle[geos[1999]] = 1; }
    std::set<uint8_t*> idle2; for (uint8_t* n : nodes) if (isIdle(n)) idle2.insert(n);
    std::set<uint8_t*> want; for (uint8_t* n : idle2) if (idle1.count(n) && n != overwritten) want.insert(n);
    uint64_t wantGeoms = 0;                                      // geometries of the entries to drop (before they are freed)
    for (uint8_t* n : want) { uint8_t* ih = rp(rp(n, 0x38), 8); for (uint8_t* in = rp(ih, 0); in != ih; in = rp(in, 0)) if (rp(in, 0x38)) wantGeoms++; }
    geoc::PassStats st2; g_freedNodes.clear(); g_released.clear();
    geoc::run_pass(s.m, strikes, fake_geom_idle, fake_clear, st2);
    CHECK(!st2.aborted, "pass 2 aborted: %s", st2.abortWhy);
    CHECK(st2.dropped == want.size() && g_freedNodes == want, "pass 2: dropped %llu, want %zu", (unsigned long long)st2.dropped, want.size());
    CHECK(st2.after == 600 - want.size() && s.size() == st2.after, "pass 2: size %llu", (unsigned long long)s.size());
    CHECK(st2.struck == idle2.size() - want.size(), "pass 2: struck %llu, want %zu", (unsigned long long)st2.struck, idle2.size() - want.size());
    CHECK(g_released.size() == want.size(), "pass 2: %zu entries released", g_released.size());
    CHECK(s.check(why), "pass 2 invariants: %s", why.c_str());
    CHECK(st2.droppedGeoms == wantGeoms, "pass 2: geometries %llu, want %llu", (unsigned long long)st2.droppedGeoms, (unsigned long long)wantGeoms);
    // pass 3, nothing changed: the entries struck in pass 2 go now
    std::vector<uint8_t*> left; geoc::walk(s.m, left);
    std::set<uint8_t*> idle3; for (uint8_t* n : left) if (isIdle(n)) idle3.insert(n);
    geoc::PassStats st3; g_freedNodes.clear();
    geoc::run_pass(s.m, strikes, fake_geom_idle, fake_clear, st3);
    CHECK(!st3.aborted && st3.dropped == idle3.size() && g_freedNodes == idle3, "pass 3: dropped %llu, want %zu", (unsigned long long)st3.dropped, idle3.size());
    CHECK(st3.struck == 0, "pass 3: struck %llu", (unsigned long long)st3.struck);
    CHECK(s.check(why), "pass 3 invariants: %s", why.c_str());
    std::vector<uint8_t*> rest; geoc::walk(s.m, rest);
    bool noneIdle = true; for (uint8_t* n : rest) if (isIdle(n)) noneIdle = false;
    CHECK(noneIdle, "pass 3: an idle entry is left");
    // drop every remaining entry over two passes after making all geometries idle
    for (auto& x : g_geoIdle) x.second = 1;
    geoc::PassStats st4, st5;
    geoc::run_pass(s.m, strikes, fake_geom_idle, fake_clear, st4);
    geoc::run_pass(s.m, strikes, fake_geom_idle, fake_clear, st5);
    CHECK(!st4.aborted && !st5.aborted && st4.dropped == 0 && st5.dropped == rest.size() && s.size() == 0, "drop all: %llu of %zu",
          (unsigned long long)st5.dropped, rest.size());
    CHECK(s.check(why), "drop all invariants: %s", why.c_str());
}

// ---- 7. a pass changes nothing when the cache does not look as expected
static void abort_tests() {
    std::string why;
    {
        Syn s(16); g_geoIdle.clear();
        for (int i = 0; i < 20; i++) s.insert((uint64_t)i * 7919, s.gm({}), s.ctrl(1));
        std::vector<geoc::Strike> strikes; geoc::PassStats a; geoc::run_pass(s.m, strikes, fake_geom_idle, fake_clear, a);
        CHECK(a.struck == 20, "setup: 20 struck");
        *(uint64_t*)(s.m + geoc::kMapMask) = 7;                  // mask does not fit the bucket count
        geoc::PassStats b; g_freedNodes.clear();
        geoc::run_pass(s.m, strikes, fake_geom_idle, fake_clear, b);
        CHECK(b.aborted && b.dropped == 0 && g_freedNodes.empty() && strikes.empty() && s.size() == 20, "bad mask: nothing changed");
        *(uint64_t*)(s.m + geoc::kMapMask) = 15;
        *(uint64_t*)(s.m + geoc::kMapSize) = 21;                 // size disagrees with the list
        geoc::PassStats c; geoc::run_pass(s.m, strikes, fake_geom_idle, fake_clear, c);
        CHECK(c.aborted && c.dropped == 0, "size mismatch: aborted");
        *(uint64_t*)(s.m + geoc::kMapSize) = 20;
        wp(s.m, geoc::kMapVecEnd, (uint8_t*)(s.vec + 30));       // bucket vector too short
        geoc::PassStats d; geoc::run_pass(s.m, strikes, fake_geom_idle, fake_clear, d);
        CHECK(d.aborted && d.dropped == 0, "bucket vector size: aborted");
        wp(s.m, geoc::kMapVecEnd, (uint8_t*)(s.vec + 32));
        CHECK(s.check(why), "abort cases: map intact: %s", why.c_str());
    }
    {   // a node whose bucket range does not contain it: the pass stops before it (earlier drops complete)
        Syn s(16); g_geoIdle.clear();
        std::vector<uint8_t*> n;
        for (int i = 0; i < 4; i++) n.push_back(s.insert((uint64_t)i, s.gm({}), s.ctrl(1)));   // buckets 0..3, one node each
        std::vector<geoc::Strike> strikes; geoc::PassStats a; geoc::run_pass(s.m, strikes, fake_geom_idle, fake_clear, a);
        s.vec[2 * 2] = s.head; s.vec[2 * 2 + 1] = s.head;        // corrupt: bucket 2 claims to be empty
        geoc::PassStats b; g_freedNodes.clear();
        geoc::run_pass(s.m, strikes, fake_geom_idle, fake_clear, b);
        CHECK(b.aborted && b.dropped == 2 && g_freedNodes.size() == 2 && !g_freedNodes.count(n[2]) && !g_freedNodes.count(n[3]),
              "bucket range miss: stopped before the node (%llu dropped)", (unsigned long long)b.dropped);
        CHECK(strikes.empty(), "bucket range miss: strikes cleared");
        s.vec[4] = n[2]; s.vec[5] = n[2];
        CHECK(s.check(why), "bucket range miss: rest intact: %s", why.c_str());
    }
}

int main() {
    erase_cases(); strikes(); inner_tests(); key_tests(); gen_tests(); pass_tests(); abort_tests();
    printf("geo_cache_test: %d checks, %d failed: %s\n", g_checks, g_fail, g_fail ? "FAIL" : "PASS");
    return g_fail ? 1 : 0;
}
