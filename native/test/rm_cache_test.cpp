// rm_cache_test.cpp - offline test of native\hook\rm_cache.h against an emulated ResourceManager.
// Build: cl /nologo /std:c++17 /EHsc /MT /O2 /W4 rm_cache_test.cpp   Run: rm_cache_test.exe [ops]
//
// The emulation follows the engine's contract (docs\resource_cache.md section 1):
//   script_path(rm, out, path) / overriding_path(rm, out, path, ext): lock the RM's recursive mutex; find the key
//   (path, or path + ":ext=" + ext) in the canonicals map; a hit initializes `out` as an empty string and assigns the
//   value through the "engine" assign function; a miss computes the value from the RM's current state, inserts it and
//   constructs `out` (with a different capacity, so a wrong path is visible); a failing key throws (nothing inserted).
//   reset / hot_load clear the map (and change the state: new values); the constructor makes a new RM.
// Values encode the RM state generation ("g<gen>|..."), so a stale answer is detectable.
// Checks:
//   A  one thread, three seeds x modes 0 / 1 / 2: identical results, capacities and throws as the reference; mode 2
//      0 mismatches; mode 1 hits > 0, 0 mismatches; invalidation by reset / hot-load / constructor exercised.
//   B  a planted writer that changes map entries behind the cache's back: mode 2 and mode 1's sampled check detect it.
//   C  server thread + client thread (lookups, resets, hot-loads under the lock) at once: every server answer belongs
//      to a state generation current during the call; other-thread calls never use the cache.
//   D  nested lookup inside a miss (overriding_path calls script_path), throws through the hooks, the census hooks.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <mutex>
#include <thread>
#include <atomic>
#include <stdexcept>
#include <unordered_map>

static int g_logs = 0;
static void logf(const char* fmt, ...) { if (g_logs++ < 6) { va_list a; va_start(a, fmt); printf("  [log] "); vprintf(fmt, a); va_end(a); printf("\n"); } }
struct Site { uint32_t rva; uint8_t expect[16]; uint8_t stolen; const char* name; };
static void* install_hook(uint8_t*, const uint8_t*, size_t, void*, const char*, void** = nullptr) { return nullptr; }
#include "../hook/rm_cache.h"

static int g_fail = 0;
#define CHECK(c, ...) do { if (!(c)) { g_fail++; if (g_fail < 30) { printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } } while (0)

// ---- emulated ResourceManager
struct FakeRM {
    std::recursive_mutex mtx;
    std::unordered_map<std::string, std::string> canon;
    std::atomic<int64_t> gen{ 1 };       // state generation: values computed now carry it
    bool planted = false;                // test B: a writer outside reset / hot-load changes entries
    uint64_t plantSeq = 0;
};
static void* fake_assign(void* dst, const void* src, size_t pos, size_t count) {   // std::string::assign(const string&, pos, n)
    ((std::string*)dst)->assign(*(const std::string*)src, pos, count);
    return dst;
}
static void init_empty(void* out) { rmc::EStr* o = (rmc::EStr*)out; o->cap = 15; o->size = 0; o->buf[0] = 0; }
static std::atomic<uint64_t> g_engineCalls{ 0 };
static void* fake_override(void* rmv, void* out, const void* pathv, const char* ext);
static void* fake_script(void* rmv, void* out, const void* pathv) {
    FakeRM* rm = (FakeRM*)rmv; const std::string& path = *(const std::string*)pathv;
    g_engineCalls++;
    std::lock_guard<std::recursive_mutex> lk(rm->mtx);
    if (rm->planted && (++rm->plantSeq % 97) == 0 && !rm->canon.empty()) {   // test B: silently rewrite one entry
        auto it = rm->canon.find(path); if (it != rm->canon.end()) it->second += "#";
    }
    auto it = rm->canon.find(path);
    if (it != rm->canon.end()) { init_empty(out); fake_assign(out, &it->second, 0, (size_t)-1); return out; }
    if (path.size() < 4 || path.compare(path.size() - 4, 4, ".lua") != 0) throw std::logic_error("expected script path to end with .lua");
    std::string v = "g" + std::to_string(rm->gen.load()) + "|s|" + path;
    rm->canon.emplace(path, v);
    std::string* o = new (out) std::string(); o->reserve(v.size() + 40); o->assign(v);   // miss: other capacity
    return out;
}
static void* fake_override(void* rmv, void* out, const void* pathv, const char* ext) {
    FakeRM* rm = (FakeRM*)rmv; const std::string& path = *(const std::string*)pathv;
    g_engineCalls++;
    std::lock_guard<std::recursive_mutex> lk(rm->mtx);
    std::string key = path; if (ext) { key += ":ext="; key += ext; }
    auto it = rm->canon.find(key);
    if (it != rm->canon.end()) { init_empty(out); fake_assign(out, &it->second, 0, (size_t)-1); return out; }
    if (path.rfind("bad", 0) == 0) throw std::runtime_error("invalid file path");
    std::string extra;
    if (path.rfind("nest", 0) == 0) {    // test D: a miss that itself looks up a script path (through the hook)
        std::string sp = path + ".lua"; alignas(8) char buf[32];
        void* r = rmc::g_mode ? rmc::hk_script(rmv, buf, &sp) : fake_script(rmv, buf, &sp); std::string* rs = (std::string*)r; extra = "<" + *rs + ">"; rs->~basic_string();
    }
    std::string v = "g" + std::to_string(rm->gen.load()) + "|o|" + key + extra;
    rm->canon.emplace(key, v);
    std::string* o = new (out) std::string(); o->reserve(v.size() + 24); o->assign(v);
    return out;
}
static void fake_reset(void* rmv) { FakeRM* rm = (FakeRM*)rmv; std::lock_guard<std::recursive_mutex> lk(rm->mtx); rm->canon.clear(); rm->gen++; }
static uint64_t fake_hot(void* rmv, void*, void*) { FakeRM* rm = (FakeRM*)rmv; std::lock_guard<std::recursive_mutex> lk(rm->mtx); rm->canon.clear(); rm->gen++; return 1; }
static void fake_ctor(void* rmv, void*) { FakeRM* rm = (FakeRM*)rmv; rm->canon.clear(); rm->gen += 1000; }
static int g_manifestCalls = 0, g_jsonCalls = 0;
static void fake_manifest(void*, void*, void*, void*) { g_manifestCalls++; }
static void fake_json(void*, void*, void*) { g_jsonCalls++; }

// what the engine's callers see: the hooked entry points (mode 0 = the engine functions directly)
static void* call_script(int mode, void* rm, void* out, const std::string& p) { return mode ? rmc::hk_script(rm, out, &p) : fake_script(rm, out, &p); }
static void* call_override(int mode, void* rm, void* out, const std::string& p, const char* e) { return mode ? rmc::hk_override(rm, out, &p, e) : fake_override(rm, out, &p, e); }
static void call_reset(int mode, void* rm) { if (mode) rmc::hk_reset(rm); else fake_reset(rm); }
static void call_hot(int mode, void* rm) { if (mode) rmc::hk_hot(rm, nullptr, nullptr); else fake_hot(rm, nullptr, nullptr); }
static void call_ctor(int mode, void* rm) { if (mode) rmc::hk_ctor(rm, nullptr); else fake_ctor(rm, nullptr); }

static volatile DWORD g_srvTid;
static void reset_cache(int mode) {
    for (uint32_t i = 0; i < rmc::g_idxCap; i++) { delete rmc::g_idx[i].e; rmc::g_idx[i] = rmc::Slot{ 0, nullptr }; }
    rmc::g_used = 0; memset(rmc::g_st, 0, sizeof(rmc::g_st)); rmc::g_mode = mode; rmc::g_mismatchLogs = 0;
}
static uint64_t sum(uint64_t rmc::Stats::* m) { uint64_t s = 0; for (int i = 0; i < rmc::F_N; i++) s += rmc::g_st[i].*m; return s; }

struct Rng { uint64_t s; uint32_t next() { s = s * 6364136223846793005ull + 1442695040888963407ull; return (uint32_t)(s >> 33); } };
static std::vector<std::string> g_paths, g_exts;
static void make_keys() {
    for (int i = 0; i < 300; i++) g_paths.push_back("stonehearth/services/server/x" + std::to_string(i) + "/thing_service.lua");
    for (int i = 0; i < 40; i++) g_paths.push_back("short" + std::to_string(i) + ".lua");            // SSO-length keys
    for (int i = 0; i < 20; i++) g_paths.push_back("stonehearth:entity_" + std::to_string(i));       // no .lua: script throws
    for (int i = 0; i < 10; i++) g_paths.push_back("bad/missing_" + std::to_string(i) + ".json");     // override throws
    for (int i = 0; i < 10; i++) g_paths.push_back("nest/mod_" + std::to_string(i));                  // nested lookup
    g_paths.push_back("ab"); g_paths.push_back("a");                                                  // "a"+ext "b" vs "ab"
    g_paths.push_back("");                                                                            // empty key
    g_paths.push_back(std::string(1100, 'L') + ".lua");                                               // over kMaxPath
    g_exts = { "", "json", "lua", "b", "qb" };
}

// one sequence: returns a trace of results ("value|cap" or "!what")
static std::vector<std::string> run_seq(int mode, uint64_t seed, int ops, FakeRM* rms[2], bool planted) {
    std::vector<std::string> trace; trace.reserve(ops);
    Rng r{ seed };
    for (int k = 0; k < 2; k++) { rms[k]->canon.clear(); rms[k]->gen = 1; rms[k]->planted = planted; rms[k]->plantSeq = 0; }
    reset_cache(mode);
    for (int i = 0; i < ops; i++) {
        const uint32_t op = r.next() % 20000; FakeRM* rm = rms[r.next() % 2];
        if (op == 0) { call_reset(mode, rm); trace.push_back("reset"); continue; }
        if (op == 1) { call_hot(mode, rm); trace.push_back("hot"); continue; }
        if (op == 2 && (r.next() % 8) == 0) { call_ctor(mode, rm); trace.push_back("ctor"); continue; }
        const std::string& p = g_paths[r.next() % g_paths.size()];
        alignas(8) char out[32];
        try {
            void* res;
            if (op < 10000) res = call_script(mode, rm, out, p);
            else { const std::string& e = g_exts[r.next() % g_exts.size()]; res = call_override(mode, rm, out, p, e.empty() ? nullptr : e.c_str()); }
            CHECK(res == out, "returned pointer is not out");
            std::string* s = (std::string*)out;
            trace.push_back(*s + "|" + std::to_string(s->capacity()));
            s->~basic_string();
        } catch (const std::exception& ex) { trace.push_back(std::string("!") + ex.what()); }
    }
    return trace;
}

int main(int argc, char** argv) {
    const int ops = argc > 1 ? atoi(argv[1]) : 300000;
    make_keys();
    g_srvTid = GetCurrentThreadId();
    rmc::g_srvTid = &g_srvTid; rmc::g_assign = fake_assign;
    rmc::g_scriptOrig = fake_script; rmc::g_overrideOrig = fake_override; rmc::g_resetOrig = fake_reset; rmc::g_hotOrig = fake_hot;
    rmc::g_ctorOrig = fake_ctor; rmc::g_manifestOrig = fake_manifest; rmc::g_jsonOrig = fake_json;
    rmc::calibrate();
    if (!rmc::idx_alloc(rmc::kIdxInit)) return 2;
    FakeRM a, b; FakeRM* rms[2] = { &a, &b };

    // ---- A: exactness, three seeds
    for (uint64_t seed : { 1ull, 77ull, 123456789ull }) {
        const auto ref = run_seq(0, seed, ops, rms, false);
        const uint64_t refEngine = g_engineCalls.exchange(0);
        for (int mode = 1; mode <= 2; mode++) {
            const auto got = run_seq(mode, seed, ops, rms, false);
            const uint64_t eng = g_engineCalls.exchange(0);
            size_t diff = 0, first = (size_t)-1;
            for (size_t i = 0; i < ref.size() && i < got.size(); i++) if (ref[i] != got[i]) { if (!diff) first = i; diff++; }
            CHECK(ref.size() == got.size() && diff == 0, "seed %llu mode %d: %zu differences (first #%zu: ref '%.120s' got '%.120s')", seed, mode, diff,
                  first, first != (size_t)-1 ? ref[first].c_str() : "", first != (size_t)-1 ? got[first].c_str() : "");
            const uint64_t hits = sum(&rmc::Stats::hits), checks = sum(&rmc::Stats::checks), mis = sum(&rmc::Stats::mismatches);
            const uint64_t ver = sum(&rmc::Stats::verified), ins = sum(&rmc::Stats::inserted), thr = sum(&rmc::Stats::throws);
            const uint64_t unc = sum(&rmc::Stats::uncacheable), rep = sum(&rmc::Stats::replaced);
            CHECK(mis == 0, "seed %llu mode %d: %llu mismatches", seed, mode, mis);
            CHECK(thr > 0 && unc > 0 && rep > 0, "seed %llu mode %d: throws %llu, uncacheable %llu, replaced %llu (all expected > 0)", seed, mode, thr, unc, rep);
            if (mode == 1) CHECK(hits > ops / 4 && checks > 0 && eng + hits == refEngine, "seed %llu mode 1: hits %llu checks %llu engine calls %llu vs %llu", seed, hits, checks, eng, refEngine);
            if (mode == 2) CHECK(ver > ops / 4 && hits == 0 && eng == refEngine, "seed %llu mode 2: verified %llu hits %llu engine calls %llu vs %llu", seed, ver, hits, eng, refEngine);
            printf("A seed %-9llu mode %d: %zu ops, diff %zu, hits %llu, checks %llu, verified %llu, inserted %llu, replaced %llu, throws %llu, uncacheable %llu, mismatches %llu, engine calls %llu (ref %llu), entries %u\n",
                   seed, mode, got.size(), diff, hits, checks, ver, ins, rep, thr, unc, mis, eng, refEngine, rmc::g_used);
        }
    }

    // ---- B: a planted writer outside reset / hot-load must be detected
    for (int mode = 1; mode <= 2; mode++) {
        run_seq(mode, 99, ops, rms, true);
        const uint64_t mis = sum(&rmc::Stats::mismatches);
        CHECK(mis > 0, "B mode %d: planted entry changes not detected", mode);
        printf("B planted writer, mode %d: mismatches %llu (detected)\n", mode, mis);
    }
    for (int k = 0; k < 2; k++) rms[k]->planted = false;

    // ---- C: server + client threads at once (client: lookups, resets, hot-loads)
    for (int mode = 1; mode <= 2; mode++) {
        reset_cache(mode); a.canon.clear(); a.gen = 1;
        std::atomic<bool> stop{ false }; std::atomic<uint64_t> clientCalls{ 0 }, clientClears{ 0 };
        std::thread client([&] {
            Rng r{ 4242 };
            while (!stop) {
                const uint32_t op = r.next() % 400;
                if (op == 0) { rmc::hk_reset(&a); clientClears++; }
                else if (op == 1) { rmc::hk_hot(&a, nullptr, nullptr); clientClears++; }
                else {
                    alignas(8) char out[32]; const std::string& p = g_paths[r.next() % 300];
                    try { std::string* s = (std::string*)rmc::hk_script(&a, out, &p); s->~basic_string(); clientCalls++; } catch (...) {}
                }
            }
        });
        Rng r{ 777 }; uint64_t bad = 0, n = 0;
        for (int i = 0; i < ops; i++) {
            const std::string& p = g_paths[r.next() % 300];
            const int64_t g0 = a.gen.load();
            alignas(8) char out[32];
            std::string* s = (std::string*)rmc::hk_script(&a, out, &p);
            const int64_t g1 = a.gen.load();
            const int64_t g = _atoi64(s->c_str() + 1);
            if (g < g0 || g > g1) { if (bad++ < 5) printf("  stale answer: value gen %lld, call saw gens %lld..%lld (%s)\n", g, g0, g1, s->c_str()); }
            s->~basic_string(); n++;
        }
        stop = true; client.join();
        const uint64_t other = (uint64_t)rmc::g_st[rmc::F_SCRIPT].other, mis = sum(&rmc::Stats::mismatches), hits = sum(&rmc::Stats::hits);
        CHECK(bad == 0, "C mode %d: %llu stale answers", mode, bad);
        CHECK(other >= clientCalls.load(), "C mode %d: other-thread count %llu vs client calls %llu", mode, other, clientCalls.load());
        CHECK(mis == 0, "C mode %d: %llu mismatches", mode, mis);
        CHECK(clientClears > 0 && (mode != 1 || hits > 0), "C mode %d: clears %llu hits %llu", mode, clientClears.load(), hits);
        printf("C threads, mode %d: server calls %llu, stale 0/%llu, hits %llu, mismatches %llu, gen races %llu, client calls %llu (other-thread %llu), client clears %llu\n",
               mode, n, n, hits, mis, sum(&rmc::Stats::genRace), clientCalls.load(), other, clientClears.load());
    }

    // ---- E: index growth (150k distinct keys: several doublings, then the kMaxEntries bound), every answer checked
    {
        reset_cache(1); a.canon.clear(); a.gen = 1;
        const uint32_t cap0 = rmc::g_idxCap; const int N = 150000;
        std::vector<std::string> keys; keys.reserve(N);
        for (int i = 0; i < N; i++) keys.push_back("stonehearth/entities/e" + std::to_string(i * 7919) + "/e.json");
        uint64_t wrong = 0;
        for (int pass = 0; pass < 2; pass++)
            for (int i = 0; i < N; i++) {
                alignas(8) char out[32], ref[32];
                std::string* s = (std::string*)rmc::hk_override(&a, out, &keys[i], "json");
                std::string* r = (std::string*)fake_override(&a, ref, &keys[i], "json");   // the engine itself (a hit by now)
                if (*s != *r) wrong++;
                s->~basic_string(); r->~basic_string();
            }
        const uint64_t hits = rmc::g_st[rmc::F_OVERRIDE].hits, full = rmc::g_st[rmc::F_OVERRIDE].full;
        CHECK(wrong == 0 && rmc::g_used == rmc::kMaxEntries && rmc::g_idxCap > cap0 && full > 0 && hits > (uint64_t)rmc::kMaxEntries / 2,
              "E growth: wrong %llu, entries %u (max %u), index %u (start %u), full %llu, hits %llu", wrong, rmc::g_used, rmc::kMaxEntries, rmc::g_idxCap, cap0, full, hits);
        printf("E growth: %d keys x 2 passes, wrong 0/%d, entries %u (bound %u), index %u slots (start %u, %lld grows), full %llu, hits %llu, bytes %.1f MB\n",
               N, 2 * N, rmc::g_used, rmc::kMaxEntries, rmc::g_idxCap, cap0, (long long)rmc::g_grows, full, hits, rmc::g_bytes / 1048576.0);
    }
    // ---- D: census hooks; not on the server thread -> other
    {
        reset_cache(2); rmc::g_cenManifest = {}; rmc::g_cenJson = {};
        for (int i = 0; i < 10; i++) { rmc::hk_manifest(&a, nullptr, nullptr, nullptr); rmc::hk_json(&a, nullptr, nullptr); }
        std::thread t([&] { rmc::hk_manifest(&a, nullptr, nullptr, nullptr); });
        t.join();
        CHECK(rmc::g_cenManifest.srvCalls == 10 && rmc::g_cenManifest.otherCalls == 1 && rmc::g_cenJson.srvCalls == 10 && g_manifestCalls == 11 && g_jsonCalls == 10,
              "D census counts manifest %llu/%lld json %llu", rmc::g_cenManifest.srvCalls, (long long)rmc::g_cenManifest.otherCalls, rmc::g_cenJson.srvCalls);
        printf("D census hooks: manifest server %llu / other %lld, json server %llu\n", rmc::g_cenManifest.srvCalls, (long long)rmc::g_cenManifest.otherCalls, rmc::g_cenJson.srvCalls);
    }
    // ---- report functions run (no crash, sane text)
    {
        FILE* f = tmpfile(); rmc::summary(f); rmc::write_timeline(f, 1.0, true); rmc::write_timeline(f, 2.0, false);
        const long len = ftell(f); fclose(f);
        CHECK(len > 1000, "summary too short (%ld)", len);
    }
    printf(g_fail ? "FAIL (%d)\n" : "PASS\n", g_fail);
    return g_fail ? 1 : 0;
}
