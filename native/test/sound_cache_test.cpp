// sound_cache_test.cpp - offline test of the sound cache cap core (native\hook\sound_cache.h, SNDC_TEST: sndc namespace only).
//
// A synthetic MSVC 2015 unordered_map<std::string, sf::SoundBuffer*> laid out like the AudioManager's (AM+0x08): the
// insert (operator[] 0x1807D20E0 = push_front + _Insert 0x1807D1AC0 + _Check_size / rehash 0x1807D6200), the find
// 0x1807D86B0 and the erase 0x180286AF0 the hook calls in game are modelled here from their decompiled code, so the walk,
// the bucket check, the LRU choice and evict_one run on the same memory layout. Synthetic sf::SoundBuffers (0x38 bytes:
// samples begin / end / capacity +0x08 / +0x10 / +0x18, m_sounds size +0x30).
#define SNDC_TEST
#include "../hook/sound_cache.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <set>
#include <map>
#include <random>

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

using sndc::rd;
template <class T> static void wr(uintptr_t a, T v) { *(T*)a = v; }

// ---- MSVC 2015 std::string (0x20 bytes)
static void str_init(uintptr_t s, const std::string& v) {
    memset((void*)s, 0, 0x20);
    if (v.size() <= 15) { memcpy((void*)s, v.data(), v.size()); wr<size_t>(s + 0x18, 15); }
    else { char* p = (char*)malloc(v.size() + 1); memcpy(p, v.c_str(), v.size() + 1); wr<char*>(s, p); wr<size_t>(s + 0x18, v.size() | 15); }
    wr<size_t>(s + 0x10, v.size());
}
static void str_free(uintptr_t s) { if (rd<size_t>(s + 0x18) > 15) free(rd<char*>(s)); }
static std::string str_get(uintptr_t s) { const char* p; size_t n; if (!sndc::str_view(s, &p, &n)) return "<bad>"; return std::string(p, n); }

// ---- synthetic sf::SoundBuffer
static uintptr_t make_buf(size_t samples, uint64_t sounds) {
    uintptr_t b = (uintptr_t)calloc(1, 0x38);
    uintptr_t s = samples ? (uintptr_t)malloc(samples * 2) : 0;
    wr<uintptr_t>(b + 0x08, s); wr<uintptr_t>(b + 0x10, s + samples * 2); wr<uintptr_t>(b + 0x18, s + samples * 2);
    wr<uint64_t>(b + 0x30, sounds);
    return b;
}
static void free_buf(uintptr_t b) { if (rd<uintptr_t>(b + 0x08)) free((void*)rd<uintptr_t>(b + 0x08)); free((void*)b); }

// ---- synthetic map: hash object = am + 8 (+0 max_load, +8 head, +0x10 size, +0x18/+0x20/+0x28 vector, +0x30 mask, +0x38 buckets)
struct Map {
    uint8_t am[0x230] = {};
    uintptr_t h = 0, head = 0;
    std::vector<uintptr_t> vec;
    Map() {
        h = (uintptr_t)am + 8;
        head = (uintptr_t)calloc(1, 0x38); wr(head + 0, head); wr(head + 8, head);
        wr<float>(h + 0x00, 1.0f); wr(h + 0x08, head); wr<uint64_t>(h + 0x10, 0);
        init_buckets(8);
    }
    ~Map() {
        for (uintptr_t n = rd<uintptr_t>(head); n != head;) { uintptr_t nx = rd<uintptr_t>(n); uintptr_t b = rd<uintptr_t>(n + 0x30); if (b) free_buf(b); str_free(n + 0x10); free((void*)n); n = nx; }
        free((void*)head);
    }
    void init_buckets(uint64_t nb) {
        vec.assign((size_t)nb * 2, head);
        wr<uintptr_t>(h + 0x18, (uintptr_t)vec.data()); wr<uintptr_t>(h + 0x20, (uintptr_t)(vec.data() + vec.size())); wr<uintptr_t>(h + 0x28, (uintptr_t)(vec.data() + vec.size()));
        wr<uint64_t>(h + 0x30, nb - 1); wr<uint64_t>(h + 0x38, nb);
    }
    uint64_t size() const { return rd<uint64_t>(h + 0x10); }
    uint64_t mask() const { return rd<uint64_t>(h + 0x30); }
    uintptr_t* bucket(uint64_t b) { return (uintptr_t*)(rd<uintptr_t>(h + 0x18) + b * 16); }
    static uint64_t node_hash(uintptr_t n) { uint64_t kh = 0; sndc::key_hash(n + 0x10, &kh); return kh; }
    static void unlink(uintptr_t n) { uintptr_t p = rd<uintptr_t>(n + 8), x = rd<uintptr_t>(n); wr(p, x); wr(x + 8, p); }
    static void link_before(uintptr_t where, uintptr_t n) { uintptr_t p = rd<uintptr_t>(where + 8); wr(n, where); wr(n + 8, p); wr(p, n); wr(where + 8, n); }
    // _Insert 0x1807D1AC0 for a node already in the list (no duplicate keys in these tests)
    void place(uintptr_t node) {
        const uint64_t b = node_hash(node) & mask();
        uintptr_t* v = bucket(b);
        const uintptr_t lo = v[0];
        uintptr_t where = lo == head ? head : rd<uintptr_t>(v[1]);
        while (where != lo) {
            where = rd<uintptr_t>(where + 8);
            if (str_get(where + 0x10) == str_get(node + 0x10)) { printf("duplicate key in the model\n"); abort(); }
        }
        if (rd<uintptr_t>(node) != where) { unlink(node); link_before(where, node); }
        if (v[0] == head) { v[0] = node; v[1] = node; }
        else if (v[0] == where) v[0] = node;
        else { uintptr_t hi = rd<uintptr_t>(v[1]); v[1] = hi; if (hi != node) v[1] = rd<uintptr_t>(hi + 8); }
    }
    void check_size() {   // 0x1807D6200
        const uint64_t nb = rd<uint64_t>(h + 0x38);
        if ((float)size() / (float)nb <= rd<float>(h)) return;
        init_buckets(nb < 512 ? nb * 8 : nb * 2);
        if (rd<uintptr_t>(head) == head) return;
        const uintptr_t last = rd<uintptr_t>(head + 8);
        for (;;) { const uintptr_t first = rd<uintptr_t>(head); place(first); if (first == last) break; }
    }
    uintptr_t insert(const std::string& key, uintptr_t value) {   // operator[] 0x1807D20E0 + the value store
        uintptr_t n = (uintptr_t)calloc(1, 0x38);
        str_init(n + 0x10, key);
        link_before(rd<uintptr_t>(head), n);                       // push_front
        wr<uint64_t>(h + 0x10, size() + 1);
        place(n);
        check_size();
        wr<uintptr_t>(n + 0x30, value);
        return n;
    }
    uintptr_t find(const std::string& key) {                       // 0x1807D86B0
        const uint64_t b = sndc::fnv1a(key.data(), key.size()) & mask();
        uintptr_t* v = bucket(b);
        const uintptr_t end = v[0] == head ? head : rd<uintptr_t>(v[1]);
        for (uintptr_t x = v[0]; x != end; x = rd<uintptr_t>(x)) if (str_get(x + 0x10) == key) return x;
        return head;
    }
    bool invariants(std::string* why) {
        std::vector<uintptr_t> list; uintptr_t prev = head;
        for (uintptr_t n = rd<uintptr_t>(head); n != head; prev = n, n = rd<uintptr_t>(n)) {
            if (rd<uintptr_t>(n + 8) != prev) { *why = "prev link"; return false; }
            list.push_back(n); if (list.size() > size()) { *why = "list longer than size"; return false; }
        }
        if (list.size() != size() || rd<uintptr_t>(head + 8) != prev) { *why = "size / tail"; return false; }
        std::map<uint64_t, std::vector<size_t>> pos;              // bucket -> list positions
        for (size_t i = 0; i < list.size(); i++) pos[node_hash(list[i]) & mask()].push_back(i);
        for (uint64_t b = 0; b <= mask(); b++) {
            uintptr_t* v = bucket(b);
            auto it = pos.find(b);
            if (it == pos.end()) { if (v[0] != head || v[1] != head) { *why = "empty bucket not (head, head)"; return false; } continue; }
            const std::vector<size_t>& p = it->second;
            for (size_t k = 1; k < p.size(); k++) if (p[k] != p[k - 1] + 1) { *why = "bucket not contiguous"; return false; }
            if (v[0] != list[p.front()] || v[1] != list[p.back()]) { *why = "bucket range"; return false; }
        }
        return true;
    }
};
// the engine's erase 0x180286AF0, as decompiled (bucket fix-up, unlink, --size, key dtor, node delete)
static int g_eraseCalls = 0;
static uintptr_t* erase_model(uintptr_t h, uintptr_t* out, uintptr_t node) {
    g_eraseCalls++;
    const uintptr_t head = rd<uintptr_t>(h + 8);
    const uint64_t b = Map::node_hash(node) & rd<uint64_t>(h + 0x30);
    uintptr_t* v = (uintptr_t*)(rd<uintptr_t>(h + 0x18) + b * 16);
    if (v[1] == node) { if (v[0] == node) { v[0] = head; v[1] = head; } else v[1] = rd<uintptr_t>(node + 8); }
    else if (v[0] == node) v[0] = rd<uintptr_t>(node);
    const uintptr_t next = rd<uintptr_t>(node);
    Map::unlink(node);
    wr<uint64_t>(h + 0x10, rd<uint64_t>(h + 0x10) - 1);
    str_free(node + 0x10); free((void*)node);
    *out = next; return out;
}
static std::vector<uintptr_t> g_dtorBufs; static std::vector<std::pair<uintptr_t, size_t>> g_delBufs;
static void dtor_model(void* b) { g_dtorBufs.push_back((uintptr_t)b); uintptr_t s = rd<uintptr_t>((uintptr_t)b + 8); if (s) free((void*)s); wr<uintptr_t>((uintptr_t)b + 8, 0); }
static void del_model(void* b, size_t n) { g_delBufs.push_back({ (uintptr_t)b, n }); free(b); }

static void hash_and_strings() {
    CHECK(sndc::fnv1a("", 0) == 0xCBF29CE484222325ull, "fnv1a empty");
    CHECK(sndc::fnv1a("a", 1) == 0xAF63DC4C8601EC8Cull, "fnv1a a = %llx", (unsigned long long)sndc::fnv1a("a", 1));
    CHECK(sndc::fnv1a("foobar", 6) == 0x85944171F73967E8ull, "fnv1a foobar");
    uint8_t s[0x20]; const char* p; size_t n;
    str_init((uintptr_t)s, "short.ogg");
    CHECK(sndc::str_view((uintptr_t)s, &p, &n) && n == 9 && p == (const char*)s && !memcmp(p, "short.ogg", 9), "SSO view");
    std::string longKey = "stonehearth/data/sounds/combat/sword_hit_03.ogg";
    str_init((uintptr_t)s, longKey);
    CHECK(sndc::str_view((uintptr_t)s, &p, &n) && n == longKey.size() && p != (const char*)s && std::string(p, n) == longKey, "heap view");
    str_free((uintptr_t)s);
    memset(s, 0, sizeof(s)); wr<size_t>((uintptr_t)s + 0x10, 20); wr<size_t>((uintptr_t)s + 0x18, 15);
    CHECK(!sndc::str_view((uintptr_t)s, &p, &n), "size > capacity accepted");
    wr<size_t>((uintptr_t)s + 0x10, 3); wr<size_t>((uintptr_t)s + 0x18, 7);
    CHECK(!sndc::str_view((uintptr_t)s, &p, &n), "capacity < 15 accepted");
}

static void choose_rules() {
    using sndc::Item;
    const double now = 100.0 * 60000, idle = 10.0 * 60000;
    const uint64_t MB = 1 << 20;
    // under the cap: no victims, candidates still counted
    {
        std::vector<Item> it = { { 10 * MB, 0, false }, { 10 * MB, 0, true }, { 10 * MB, now, false } };
        auto c = sndc::choose(it, 30 * MB, 64 * MB, now, idle, 256);
        CHECK(c.victims.empty() && c.candidates == 1 && c.pinned == 1 && c.pinnedBytes == 10 * MB && c.reached, "under cap: %zu victims %llu cand", c.victims.size(), (unsigned long long)c.candidates);
    }
    // pinned never chosen (even the oldest), oldest first, stop at 90 % of the cap
    {
        std::vector<Item> it;
        it.push_back({ 50 * MB, 0, true });                    // 0: oldest but pinned
        for (int i = 1; i <= 10; i++) it.push_back({ 10 * MB, (double)(i * 60000), false });   // 1..10: last use i min
        it.push_back({ 10 * MB, now - idle + 1, false });       // 11: not idle long enough
        it.push_back({ 10 * MB, now - idle, false });           // 12: exactly idle -> candidate (last of all candidates)
        it.push_back({ 0, 0, false });                          // 13: no samples: never a victim
        uint64_t total = 0; for (auto& x : it) total += x.bytes;   // 50 + 120 = 170 MB
        auto c = sndc::choose(it, total, 100 * MB, now, idle, 256);   // target 90 MB: free 80 MB = 8 oldest unpinned
        CHECK(c.target == 100 * MB - 10 * MB, "target %llu", (unsigned long long)c.target);
        CHECK(c.candidates == 11 && c.candBytes == 110 * MB, "candidates %llu", (unsigned long long)c.candidates);
        CHECK(c.victims.size() == 8 && c.reached && c.after == 90 * MB && c.freed == 80 * MB, "victims %zu after %llu", c.victims.size(), (unsigned long long)c.after);
        bool order = c.victims.size() == 8; for (size_t k = 0; k < c.victims.size() && order; k++) order = c.victims[k] == k + 1;
        CHECK(order, "not oldest first");
        for (size_t v : c.victims) CHECK(v != 0 && v != 11 && v != 13, "victim %zu must not be chosen", v);
    }
    // 90 % reached exactly vs. one byte above: one more victim
    {
        std::vector<Item> it = { { 30 * MB, 1, false }, { 30 * MB, 2, false }, { 30 * MB + 1, 3, false } };
        auto c = sndc::choose(it, 90 * MB + 1 + 10 * MB, 100 * MB, now, idle, 256);   // total 100 MB + 1 > cap
        CHECK(c.victims.size() == 1 && c.victims[0] == 0 && c.after == 70 * MB + 1, "first step %zu", c.victims.size());
        std::vector<Item> it2 = { { 10 * MB + 1, 1, false }, { 10 * MB, 2, false } };
        auto c2 = sndc::choose(it2, 100 * MB + 1, 100 * MB, now, idle, 256);
        CHECK(c2.victims.size() == 1 && c2.after == 90 * MB, "exactly at the target stops: %zu after %llu", c2.victims.size(), (unsigned long long)c2.after);
    }
    // not enough candidates: all of them go, reached = false; maxVictims caps a pass
    {
        std::vector<Item> it = { { 90 * MB, 0, true }, { 10 * MB, 5, false }, { 10 * MB, 6, false }, { 10 * MB, now, false } };
        auto c = sndc::choose(it, 120 * MB, 100 * MB, now, idle, 256);   // target 90 MB; only 20 MB can go
        CHECK(c.victims.size() == 2 && !c.reached && c.after == 100 * MB && c.victims[0] == 1 && c.victims[1] == 2,
              "not reached: %zu after %llu", c.victims.size(), (unsigned long long)c.after);
        std::vector<Item> many; for (int i = 0; i < 1000; i++) many.push_back({ MB, (double)i, false });
        auto c2 = sndc::choose(many, 1000 * MB, 100 * MB, now, idle, 256);
        CHECK(c2.victims.size() == 256 && !c2.reached && c2.victims.front() == 0 && c2.victims.back() == 255, "max victims %zu", c2.victims.size());
    }
    // equal last-use: stable (map order)
    {
        std::vector<Item> it = { { 10 * MB, 7, false }, { 10 * MB, 7, false }, { 10 * MB, 7, false } };
        auto c = sndc::choose(it, 30 * MB, 20 * MB, now, idle, 256);
        CHECK(c.victims.size() == 2 && c.victims[0] == 0 && c.victims[1] == 1, "stable order");
    }
}

static void model_matches_engine_rules() {   // the model's own bucket invariants through inserts + rehashes
    Map m; std::string why;
    for (int i = 0; i < 5000; i++) {
        m.insert("stonehearth/data/sounds/s" + std::to_string(i * 7919 % 100003) + ".ogg", 0);
        if ((i & 255) == 0 || i < 70) { if (!m.invariants(&why)) { CHECK(false, "model invariant after insert %d: %s", i, why.c_str()); return; } }
    }
    CHECK(m.invariants(&why), "model invariants: %s", why.c_str());
    CHECK(rd<uint64_t>(m.h + 0x38) >= 4096 && (float)m.size() / rd<uint64_t>(m.h + 0x38) <= 1.0f, "rehash grew the table: %llu buckets", (unsigned long long)rd<uint64_t>(m.h + 0x38));
    int found = 0; for (int i = 0; i < 5000; i++) found += m.find("stonehearth/data/sounds/s" + std::to_string(i * 7919 % 100003) + ".ogg") != m.head;
    CHECK(found == 5000, "find %d", found);
    CHECK(sndc::layout_ok(m.h), "layout_ok on the model");
}

static void walk_choose_evict() {
    std::mt19937_64 rng(4242);
    Map m;
    const int N = 3000;
    std::vector<std::string> keys; std::map<std::string, uintptr_t> bufOf; std::set<std::string> nullKeys;
    uint64_t total = 0, pinnedCnt = 0;
    for (int i = 0; i < N; i++) {
        std::string k = (i % 3 ? "stonehearth/data/sounds/fx_" : "s") + std::to_string(i) + (i % 3 ? ".ogg" : "");   // SSO and heap keys
        keys.push_back(k);
        uintptr_t b = 0;
        if (i % 97 == 13) nullKeys.insert(k);                   // failed loads: NULL value
        else { const size_t samples = 1000 + (size_t)(rng() % 200000); const uint64_t snd = rng() % 5 == 0 ? 1 + rng() % 3 : 0; b = make_buf(samples, snd); total += samples * 4; pinnedCnt += snd != 0; bufOf[k] = b; }
        m.insert(k, b);
    }
    std::string why;
    CHECK(m.invariants(&why), "before: %s", why.c_str());
    CHECK(sndc::layout_ok(m.h), "layout_ok");
    std::vector<sndc::Entry> ents(N + 16); uint64_t nulls = 0;
    const int64_t n = sndc::walk(m.h, ents.data(), ents.size(), &nulls);
    CHECK(n == (int64_t)bufOf.size() && nulls == nullKeys.size(), "walk n %lld nulls %llu", (long long)n, (unsigned long long)nulls);
    uint64_t wt = 0, wp = 0; bool allIn = true, hashOk = true;
    for (int64_t i = 0; i < n; i++) {
        wt += ents[(size_t)i].bytes; wp += ents[(size_t)i].pinned;
        allIn = allIn && sndc::in_bucket(m.h, ents[(size_t)i].node);
        hashOk = hashOk && ents[(size_t)i].hash == Map::node_hash(ents[(size_t)i].node) && bufOf[str_get(ents[(size_t)i].node + 0x10)] == ents[(size_t)i].buf;
    }
    CHECK(wt == total && wp == pinnedCnt, "walk total %llu vs %llu, pinned %llu vs %llu", (unsigned long long)wt, (unsigned long long)total, (unsigned long long)wp, (unsigned long long)pinnedCnt);
    CHECK(allIn && hashOk, "in_bucket / hash / buffer per entry");
    // last use: random minutes ago (some never = hook start 0)
    const double now = 120.0 * 60000, idle = 10.0 * 60000;
    std::vector<sndc::Item> items((size_t)n);
    for (int64_t i = 0; i < n; i++) items[(size_t)i] = { ents[(size_t)i].bytes, rng() % 8 == 0 ? 0.0 : (double)(rng() % 7200000), ents[(size_t)i].pinned };
    const uint64_t cap = total / 2;                             // target 45 % of the total; ~74 % of it is idle + unpinned
    const sndc::Choice c = sndc::choose(items, total, cap, now, idle, 1u << 30);
    CHECK(!c.victims.empty() && c.reached, "victims %zu reached %d", c.victims.size(), (int)c.reached);
    std::set<std::string> evicted; std::set<uintptr_t> victimBufs;
    g_dtorBufs.clear(); g_delBufs.clear(); g_eraseCalls = 0;
    size_t k = 0; bool okAll = true;
    for (size_t vi : c.victims) {
        const sndc::Entry& e = ents[vi];
        CHECK(!e.pinned && now - items[vi].lastMs >= idle, "victim pinned / recent");
        const std::string key = str_get(e.node + 0x10);
        const int r = sndc::evict_one(m.h, e.node, e.buf, dtor_model, del_model, erase_model);
        if (r != 0) { okAll = false; CHECK(false, "evict_one %d for %s", r, key.c_str()); break; }
        evicted.insert(key); victimBufs.insert(e.buf);
        if ((++k & 63) == 0 && !m.invariants(&why)) { CHECK(false, "invariant after %zu evictions: %s", k, why.c_str()); okAll = false; break; }
    }
    CHECK(okAll && m.invariants(&why), "after: %s", why.c_str());
    CHECK(m.size() == (uint64_t)N - c.victims.size(), "size %llu", (unsigned long long)m.size());
    CHECK(g_eraseCalls == (int)c.victims.size() && g_dtorBufs.size() == c.victims.size() && g_delBufs.size() == c.victims.size(), "calls erase %d dtor %zu del %zu",
          g_eraseCalls, g_dtorBufs.size(), g_delBufs.size());
    bool pair = true; for (size_t i = 0; i < g_delBufs.size(); i++) pair = pair && g_delBufs[i].first == g_dtorBufs[i] && g_delBufs[i].second == 0x38 && victimBufs.count(g_dtorBufs[i]);
    CHECK(pair, "dtor + delete(0x38) of each victim buffer, in that order");
    int foundOk = 0, goneOk = 0;
    for (const std::string& key : keys) {
        const uintptr_t x = m.find(key);
        if (evicted.count(key)) goneOk += x == m.head;
        else foundOk += x != m.head && rd<uintptr_t>(x + 0x30) == (nullKeys.count(key) ? 0 : bufOf[key]);
    }
    CHECK(goneOk == (int)evicted.size() && foundOk == N - (int)evicted.size(), "find after: kept %d / %d, gone %d / %zu", foundOk, N - (int)evicted.size(), goneOk, evicted.size());
    uint64_t nulls2 = 0;
    const int64_t n2 = sndc::walk(m.h, ents.data(), ents.size(), &nulls2);
    uint64_t t2 = 0; for (int64_t i = 0; i < n2; i++) t2 += ents[(size_t)i].bytes;
    CHECK(n2 == n - (int64_t)c.victims.size() && nulls2 == nulls && t2 == c.after && t2 <= c.target, "walk after: n %lld nulls %llu total %llu (choice %llu)",
          (long long)n2, (unsigned long long)nulls2, (unsigned long long)t2, (unsigned long long)c.after);
    // an evicted track is acquired again: the insert path makes a new node, the map stays consistent
    if (!evicted.empty()) {
        const std::string again = *evicted.begin();
        m.insert(again, make_buf(500, 1));
        CHECK(m.find(again) != m.head && m.invariants(&why), "reload insert: %s", why.c_str());
    }
    for (const std::string& key : keys) if (evicted.count(key)) bufOf.erase(key);   // freed by the models
}

static void refusals() {
    Map m;
    uintptr_t b1 = make_buf(100, 0), b2 = make_buf(100, 1), b3 = make_buf(100, 0);
    uintptr_t n1 = m.insert("one.ogg", b1), n2 = m.insert("two.ogg", b2), n3 = m.insert("three.ogg", b3);
    for (int i = 0; i < 40; i++) m.insert("pad" + std::to_string(i), make_buf(10, 0));
    g_dtorBufs.clear(); g_delBufs.clear(); g_eraseCalls = 0;
    const uint64_t size0 = m.size();
    CHECK(sndc::evict_one(m.h, n1, b3, dtor_model, del_model, erase_model) == 1, "value changed must refuse");
    CHECK(sndc::evict_one(m.h, n2, b2, dtor_model, del_model, erase_model) == 2, "attached sound must refuse");
    // a node whose key no longer hashes to its bucket (layout misread): refused
    char* k3 = (char*)n3 + 0x10; k3[0] = 'T';
    const bool wrongBucket = (sndc::fnv1a("Three.ogg", 9) & m.mask()) != (sndc::fnv1a("three.ogg", 9) & m.mask());
    if (wrongBucket) CHECK(sndc::evict_one(m.h, n3, b3, dtor_model, del_model, erase_model) == 3, "wrong bucket must refuse");
    k3[0] = 't';
    CHECK(g_eraseCalls == 0 && g_dtorBufs.empty() && g_delBufs.empty() && m.size() == size0 && rd<uintptr_t>(n1 + 0x30) == b1 && rd<uintptr_t>(n2 + 0x30) == b2,
          "a refusal changed something");
    // a node that is not in the map at all
    uintptr_t stray = (uintptr_t)calloc(1, 0x38); str_init(stray + 0x10, "stray.ogg"); wr<uintptr_t>(stray + 0x30, b1);
    CHECK(!sndc::in_bucket(m.h, stray), "stray node found in a bucket");
    str_free(stray + 0x10); free((void*)stray);
    std::string why; CHECK(m.invariants(&why), "after refusals: %s", why.c_str());
    // the walk refuses broken structures (nothing evicted from those)
    std::vector<sndc::Entry> ents(64); uint64_t nulls;
    wr<uint64_t>(m.h + 0x10, size0 + 1);
    CHECK(sndc::walk(m.h, ents.data(), ents.size(), &nulls) < 0, "size too big accepted");
    wr<uint64_t>(m.h + 0x10, size0 - 1);
    CHECK(sndc::walk(m.h, ents.data(), ents.size(), &nulls) < 0, "size too small accepted");
    wr<uint64_t>(m.h + 0x10, size0);
    const uintptr_t second = rd<uintptr_t>(rd<uintptr_t>(m.head));
    const uintptr_t savedPrev = rd<uintptr_t>(second + 8);
    wr<uintptr_t>(second + 8, m.head);
    CHECK(sndc::walk(m.h, ents.data(), ents.size(), &nulls) == -2, "broken prev link accepted");
    wr<uintptr_t>(second + 8, savedPrev);
    CHECK(sndc::walk(m.h, ents.data(), 3, &nulls) == -5, "out of room accepted");
    const uintptr_t savedEnd = rd<uintptr_t>(b1 + 0x10);
    wr<uintptr_t>(b1 + 0x10, savedEnd - 1);
    CHECK(sndc::walk(m.h, ents.data(), ents.size(), &nulls) == -4, "odd sample bytes accepted");
    wr<uintptr_t>(b1 + 0x10, savedEnd);
    CHECK(sndc::walk(m.h, ents.data(), ents.size(), &nulls) == (int64_t)size0, "walk after restore");
    const uint64_t savedMask = rd<uint64_t>(m.h + 0x30);
    wr<uint64_t>(m.h + 0x30, savedMask >> 1);
    CHECK(!sndc::layout_ok(m.h), "wrong mask accepted");
    wr<uint64_t>(m.h + 0x30, savedMask);
    wr<float>(m.h, 0.0f);
    CHECK(!sndc::layout_ok(m.h), "max_load 0 accepted");
    wr<float>(m.h, 1.0f);
    CHECK(sndc::layout_ok(m.h), "layout after restore");
}

int main() {
    hash_and_strings();
    choose_rules();
    model_matches_engine_rules();
    walk_choose_evict();
    refusals();
    printf("sound_cache_test: %d checks, %d failed -> %s\n", g_checks, g_fail, g_fail ? "FAIL" : "PASS");
    return g_fail ? 1 : 0;
}
