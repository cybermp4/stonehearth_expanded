// rm_cache.h - server-thread cache of the resource manager's two path lookups (features.ini rm_cache). Included by
// stonehearth_expanded.cpp after install_hook(). Off unless rm_cache = 1 | 2. Design, exactness and runs: docs\resource_cache.md.
//
// The engine (stonehearthd.dll TDS 0x5C33BC76) already memoizes both lookups in the ResourceManager's "canonicals" map
// (rm+0x590, sparse hash std::string key -> std::string), under the process-wide recursive mutex rm+0x450 that the
// client and UI threads also take (and hold while they parse JSON or call a callback with the JSON):
//   0x7165F0 script_path(rm, std::string* out, const std::string& path)                 key = path (require_script)
//   0x70FD10 overriding_path(rm, std::string* out, const std::string& path, const char* ext)  key = path [+ ":ext=" ext]
// Hit path of both: lock, find(key), `out` = empty string + engine std::string::assign(value, 0, npos) (0xE5560), unlock,
// return out. A miss computes the value (mod list, overrides, path canonicalisation), inserts it under the key and returns
// it; a failure throws and inserts nothing. An entry never changes once inserted. The map is cleared only by the
// ResourceManager reset 0x72B5A0 and manifest hot-loading 0x71A8B0, and set up by the constructor 0x727130.
//
// rm_cache keeps, for the server Lua thread only (the hook's g_serverTid), a copy of each (lookup, rm, path, ext) -> value
// that the engine returned, and drops them all whenever one of those three functions runs (a generation counter bumped
// on their entry and exit; a lookup that overlaps a bump is not stored).
//   1 = on: a server-thread hit builds `out` the way the engine's hit path does, without the mutex. 1 in 256 hits also
//       runs the engine's function and compares (a mismatch is logged and that entry is never used again). Misses,
//       other threads, over-long paths and throws take the engine's path.
//   2 = verify / census: the engine's function runs on every call. Server-thread results of keys that mode 1 would answer
//       are compared with the copy (rmc_*_mismatches) and timed (what mode 1 would save). Also times the manifest
//       (0x724860) and JSON (0x723C80) lookups, which run a callback under the mutex (census only, never cached).
#pragma once
#include <intrin.h>
#include <string>

namespace rmc {

static_assert(sizeof(std::string) == 32, "MSVC release std::string layout expected (engine is VS2015u3, x64)");

// sites (prologue bytes from C:\Dev\Stonehearth\x64\stonehearthd.dll; stolen = whole, non-RIP-relative instructions)
static const Site kSiteScript   = { 0x7165F0, {0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x4C,0x24,0x08,0x55,0x56,0x57,0x41,0x54,0x41}, 5, "ResourceManager::script_path" };
static const Site kSiteOverride = { 0x70FD10, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xAC,0x24}, 6, "ResourceManager::overriding_path" };
static const Site kSiteManifest = { 0x724860, {0x48,0x8B,0xC4,0x57,0x48,0x83,0xEC,0x60,0x48,0xC7,0x40,0xB8,0xFE,0xFF,0xFF,0xFF}, 8, "ResourceManager::lookup_manifest" };
static const Site kSiteJson     = { 0x723C80, {0x40,0x57,0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6, "ResourceManager::lookup_json" };
static const Site kSiteReset    = { 0x72B5A0, {0x40,0x56,0x57,0x41,0x56,0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF}, 5, "ResourceManager::reset" };
static const Site kSiteHotload  = { 0x71A8B0, {0x48,0x8B,0xC4,0x48,0x89,0x50,0x10,0x56,0x57,0x41,0x54,0x41,0x56,0x41,0x57,0x48}, 7, "ResourceManager::hot_load_manifests" };
static const Site kSiteCtor     = { 0x727130, {0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54}, 5, "ResourceManager::ResourceManager" };
static const uint32_t kRvaAssign = 0xE5560;              // std::string::assign(const string&, pos, count)
static const uint8_t kAssignPrologue[16] = {0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x74,0x24,0x10,0x48,0x89,0x7C,0x24,0x18,0x41};

typedef void* (*script_t)(void* rm, void* out, const void* path);
typedef void* (*override_t)(void* rm, void* out, const void* path, const char* ext);
typedef void (*manifest_t)(void* rm, void* mod, void* fn, void* x);
typedef void (*json_t)(void* rm, void* path, void* fn);
typedef void (*reset_t)(void* rm);
typedef uint64_t (*hot_t)(void* rm, void* a, void* b);
typedef void (*ctor_t)(void* rm, void* a);
typedef void* (*assign_t)(void* dst, const void* src, size_t pos, size_t count);

static int g_mode;
static const volatile DWORD* g_srvTid;
static script_t g_scriptOrig;
static override_t g_overrideOrig;
static manifest_t g_manifestOrig;
static json_t g_jsonOrig;
static reset_t g_resetOrig;
static hot_t g_hotOrig;
static ctor_t g_ctorOrig;
static assign_t g_assign;
static volatile LONG64 g_gen = 1;                         // bumped on entry and exit of reset / hot-load / constructor
static volatile LONG g_busy;                              // resets / hot-loads / constructors running now (any thread): no answers, no inserts
static volatile LONG64 g_resets, g_hotloads, g_ctors;
static double g_nsPerTick = 0.3;

// engine std::string (MSVC x64): {buf[16] | ptr}, size, capacity
struct EStr { union { char buf[16]; char* ptr; }; size_t size, cap; };
static_assert(sizeof(EStr) == 32, "EStr layout");
static inline const char* sdata(const EStr* s) { return s->cap > 15 ? s->ptr : s->buf; }

enum { F_SCRIPT = 0, F_OVERRIDE = 1, F_N = 2 };
static const char* const kFnName[F_N] = { "script", "override" };
static const size_t kMaxPath = 1024;                      // longer keys are not stored (safety bound, none expected)
static const uint32_t kIdxInit = 1u << 15;               // index slots at start (16 B each); doubles when half full
static const uint32_t kMaxEntries = 1u << 17;            // bound on stored keys (a 200-save game stores ~15-25k)

struct Entry {                                            // allocated one by one: never moves (callers keep pointers across calls)
    uint64_t hash; void* rm; int64_t gen;
    uint8_t fn, hasExt, bad;
    std::string path, ext, value;
};
struct Slot { uint64_t hash; Entry* e; };
static Slot* g_idx;                                       // server thread only (the report reads counters, never entries)
static uint32_t g_idxCap;
static uint32_t g_used;
static volatile LONG64 g_grows;
static volatile LONG64 g_bytes;                           // approximate heap bytes of the stored strings + the table

struct Stats {                                            // written by the server thread (other: any thread, interlocked)
    uint64_t calls, hits, checks, misses, inserted, replaced, mismatches, throws, uncacheable, full, genRace, verified;
    uint64_t hitSeq, origHitTicks, origHitN, origMissTicks, origMissN, lookTicks, lookN, hitTicks, hitN;
    volatile LONG64 other;
};
static Stats g_st[F_N];
struct Census { uint64_t srvCalls, srvTicks; volatile LONG64 otherCalls, otherTicks; };
static Census g_cenManifest, g_cenJson;
static volatile LONG64 g_mismatchLogs;

static inline bool is_server() { const DWORD s = g_srvTid ? *g_srvTid : 0; return s && s == GetCurrentThreadId(); }
static inline void bump() { InterlockedIncrement64(&g_gen); }
// no reset ran during the call: quiet at its start (checked by the caller) and the same generation now
static inline bool settled(int64_t gen) { return g_busy == 0 && g_gen == gen; }

static inline uint64_t hash_key(int fn, const void* rm, const char* p, size_t n, const char* ext) {
    uint64_t h = 1469598103934665603ull;
    for (size_t i = 0; i < n; i++) { h ^= (uint8_t)p[i]; h *= 1099511628211ull; }
    h ^= 0xFF; h *= 1099511628211ull;                    // separator: "a" + ext "b" differs from "ab" + no ext
    if (ext) { for (const char* e = ext; *e; e++) { h ^= (uint8_t)*e; h *= 1099511628211ull; } h ^= 0x1; h *= 1099511628211ull; }
    h ^= (uint64_t)fn * 0x9E3779B97F4A7C15ull; h ^= (uint64_t)(uintptr_t)rm * 0xC2B2AE3D27D4EB4Full;
    return h ^ (h >> 29);
}
static inline bool key_eq(const Entry& e, uint64_t h, int fn, const void* rm, const char* p, size_t n, const char* ext) {
    if (e.hash != h || e.fn != fn || e.rm != rm || e.path.size() != n) return false;
    if ((ext != nullptr) != (e.hasExt != 0)) return false;
    if (n && memcmp(e.path.data(), p, n) != 0) return false;
    return !ext || e.ext == ext;
}
// Index: open addressing over Slot {hash, Entry*}, at most half full (so a probe always ends at an empty slot), doubled
// by grow() on the server thread. Entries never move, so an Entry* stays valid across a nested insert / grow.
static bool idx_alloc(uint32_t cap) {
    Slot* s = (Slot*)calloc(cap, sizeof(Slot));
    if (!s) return false;
    g_idx = s; g_idxCap = cap; InterlockedAdd64(&g_bytes, (LONG64)cap * (LONG64)sizeof(Slot));
    return true;
}
static void grow() {
    Slot* old = g_idx; const uint32_t oldCap = g_idxCap;
    Slot* s = (Slot*)calloc((size_t)oldCap * 2, sizeof(Slot));
    if (!s) return;                                       // insert() then stops at 3/4 (probes still end)
    const uint32_t m = oldCap * 2 - 1;
    for (uint32_t k = 0; k < oldCap; k++) if (old[k].e) { uint32_t i = (uint32_t)old[k].hash & m; while (s[i].e) i = (i + 1) & m; s[i] = old[k]; }
    g_idx = s; g_idxCap = oldCap * 2; free(old);
    InterlockedAdd64(&g_bytes, (LONG64)oldCap * (LONG64)sizeof(Slot)); InterlockedIncrement64(&g_grows);
}
static Entry* find(uint64_t h, int fn, const void* rm, const char* p, size_t n, const char* ext) {
    const uint32_t m = g_idxCap - 1;
    for (uint32_t i = (uint32_t)h & m;; i = (i + 1) & m) {
        const Slot& sl = g_idx[i];
        if (!sl.e) return nullptr;
        if (sl.hash == h && key_eq(*sl.e, h, fn, rm, p, n, ext)) return sl.e;
    }
}
static void insert(Stats& s, uint64_t h, int fn, void* rm, const char* p, size_t n, const char* ext, const EStr* val, int64_t gen) {
    const uint32_t m = g_idxCap - 1;                      // probe again: nested lookups may have inserted meanwhile
    uint32_t i = (uint32_t)h & m;
    for (;; i = (i + 1) & m) {
        const Slot& sl = g_idx[i];
        if (!sl.e) break;
        if (sl.hash == h && key_eq(*sl.e, h, fn, rm, p, n, ext)) {   // same key, older generation (or a nested insert): refresh
            Entry& e = *sl.e;
            if (e.bad) return;
            const size_t old = e.value.capacity();
            e.value.assign(sdata(val), val->size); e.gen = gen;
            InterlockedAdd64(&g_bytes, (LONG64)e.value.capacity() - (LONG64)old);
            s.replaced++;
            return;
        }
    }
    if (g_used >= kMaxEntries || (uint64_t)g_used * 4 >= (uint64_t)g_idxCap * 3) { s.full++; return; }
    Entry* e = new (std::nothrow) Entry;
    if (!e) { s.full++; return; }
    e->hash = h; e->rm = rm; e->gen = gen; e->fn = (uint8_t)fn; e->hasExt = ext ? 1 : 0; e->bad = 0;
    e->path.assign(p, n); if (ext) e->ext = ext; e->value.assign(sdata(val), val->size);
    g_idx[i] = Slot{ h, e }; g_used++; s.inserted++;
    InterlockedAdd64(&g_bytes, (LONG64)(sizeof(Entry) + e->path.capacity() + e->ext.capacity() + e->value.capacity()));
    if ((uint64_t)g_used * 2 > g_idxCap) grow();
}
static inline bool same(const std::string& v, const EStr* o) { return o->size == v.size() && (!o->size || memcmp(sdata(o), v.data(), o->size) == 0); }
static void log_mismatch(int fn, const Entry* e, const EStr* got, const char* how) {
    if (InterlockedIncrement64(&g_mismatchLogs) > 10) return;
    logf("rm_cache MISMATCH (%s, %s): path=%.200s ext=%s stored=%.200s engine=%.200s", kFnName[fn], how, e->path.c_str(),
         e->hasExt ? e->ext.c_str() : "-", e->value.c_str(), got ? std::string(sdata(got), got->size).c_str() : "(threw)");
}

// One lookup through the cache. `call` runs the engine's function (it may throw: nothing is stored then).
template <class Call>
static void* serve(int fn, void* rm, void* out, const void* pathArg, const char* ext, Call&& call) {
    Stats& s = g_st[fn];
    if (!is_server()) { InterlockedIncrement64(&s.other); return call(); }
    s.calls++;
    const EStr* path = (const EStr*)pathArg;
    const size_t n = path->size;
    if (n > kMaxPath || (ext && strlen(ext) > kMaxPath)) { s.uncacheable++; return call(); }
    const char* p = sdata(path);
    const int64_t gen = g_gen;
    const bool quiet = g_busy == 0;                       // read after gen: a reset that began before gen was read is seen here
    if (g_mode == 1) {
        const bool timed = (s.calls & 63) == 0;
        const uint64_t t0 = timed ? __rdtsc() : 0;
        const uint64_t h = hash_key(fn, rm, p, n, ext);
        Entry* e = find(h, fn, rm, p, n, ext);
        if (quiet && e && e->gen == gen && !e->bad) {
            if ((++s.hitSeq & 255) != 0) {                // the engine's hit path, without the mutex
                EStr* o = (EStr*)out; o->cap = 15; o->size = 0; o->buf[0] = 0;
                g_assign(out, &e->value, 0, (size_t)-1);
                s.hits++;
                if (timed) { s.hitTicks += __rdtsc() - t0; s.hitN++; }
                return out;
            }
            s.checks++;                                   // sampled check: the engine answers, we compare
            void* r;                                      // (a reset during the call makes the engine's answer newer: no check)
            try { r = call(); }
            catch (...) { s.throws++; if (settled(gen)) { s.mismatches++; log_mismatch(fn, e, nullptr, "check"); e->bad = 1; } else s.genRace++; throw; }
            if (!settled(gen)) s.genRace++;
            else if (!same(e->value, (const EStr*)out)) { s.mismatches++; log_mismatch(fn, e, (const EStr*)out, "check"); e->bad = 1; }
            return r;
        }
        s.misses++;
        void* r;
        try { r = call(); } catch (...) { s.throws++; throw; }
        if (quiet && settled(gen)) insert(s, h, fn, rm, p, n, ext, (const EStr*)out, gen); else s.genRace++;
        return r;
    }
    // verify / census: always the engine; compare keys mode 1 would answer
    const uint64_t t0 = __rdtsc();
    const uint64_t h = hash_key(fn, rm, p, n, ext);
    Entry* e = find(h, fn, rm, p, n, ext);
    const bool valid = quiet && e && e->gen == gen && !e->bad;
    const uint64_t t1 = __rdtsc();
    s.lookTicks += t1 - t0; s.lookN++;
    void* r;
    try { r = call(); }
    catch (...) {
        s.throws++;
        if (valid && settled(gen)) { s.mismatches++; log_mismatch(fn, e, nullptr, "verify"); e->bad = 1; } else if (valid) s.genRace++;
        throw;
    }
    const uint64_t d = __rdtsc() - t1;
    if (valid) {                                          // mode 1 would have answered this call from the copy
        s.origHitTicks += d; s.origHitN++;
        if (!settled(gen)) s.genRace++;                    // a reset during the call: the engine's answer is newer
        else { s.verified++; if (!same(e->value, (const EStr*)out)) { s.mismatches++; log_mismatch(fn, e, (const EStr*)out, "verify"); e->bad = 1; } }
    } else {
        s.misses++; s.origMissTicks += d; s.origMissN++;
        if (quiet && settled(gen)) insert(s, h, fn, rm, p, n, ext, (const EStr*)out, gen); else s.genRace++;
    }
    return r;
}

static void* hk_script(void* rm, void* out, const void* path) {
    return serve(F_SCRIPT, rm, out, path, nullptr, [&]() { return g_scriptOrig(rm, out, path); });
}
static void* hk_override(void* rm, void* out, const void* path, const char* ext) {
    return serve(F_OVERRIDE, rm, out, path, ext, [&]() { return g_overrideOrig(rm, out, path, ext); });
}

// census of the two callback lookups (mode 2 only): calls and time, server thread vs others
struct CenTimer {
    Census& c; const bool srv; const uint64_t t0;
    CenTimer(Census& cc) : c(cc), srv(is_server()), t0(__rdtsc()) {}
    ~CenTimer() { const uint64_t d = __rdtsc() - t0; if (srv) { c.srvCalls++; c.srvTicks += d; } else { InterlockedIncrement64(&c.otherCalls); InterlockedAdd64(&c.otherTicks, (LONG64)d); } }
};
static void hk_manifest(void* rm, void* mod, void* fn, void* x) { CenTimer t(g_cenManifest); g_manifestOrig(rm, mod, fn, x); }
static void hk_json(void* rm, void* path, void* fn) { CenTimer t(g_cenJson); g_jsonOrig(rm, path, fn); }

// invalidation: any clear or rebuild of the canonicals map makes every stored copy stale
struct BumpGuard { BumpGuard() { InterlockedIncrement(&g_busy); bump(); } ~BumpGuard() { bump(); InterlockedDecrement(&g_busy); } };
static void hk_reset(void* rm) { InterlockedIncrement64(&g_resets); BumpGuard b; g_resetOrig(rm); }
static uint64_t hk_hot(void* rm, void* a, void* c) { InterlockedIncrement64(&g_hotloads); BumpGuard b; return g_hotOrig(rm, a, c); }
static void hk_ctor(void* rm, void* a) { InterlockedIncrement64(&g_ctors); BumpGuard b; g_ctorOrig(rm, a); }

static void calibrate() {
    LARGE_INTEGER f, q0, q1; QueryPerformanceFrequency(&f); QueryPerformanceCounter(&q0);
    const uint64_t t0 = __rdtsc();
    do { QueryPerformanceCounter(&q1); } while ((q1.QuadPart - q0.QuadPart) * 1000 < f.QuadPart * 20);   // 20 ms
    const uint64_t t1 = __rdtsc();
    if (t1 > t0) g_nsPerTick = (q1.QuadPart - q0.QuadPart) * 1e9 / (double)f.QuadPart / (double)(t1 - t0);
}

// Install order: the invalidation hooks first (a cache must never outlive a clear it did not see), then the census
// hooks, then the two lookups. The lookups go live only if every invalidation hook did.
static void install(uint8_t* eng, int mode, const volatile DWORD* serverTid) {
    if (mode < 1 || mode > 2) return;
    if (memcmp(eng + kRvaAssign, kAssignPrologue, 16) != 0) { logf("rm_cache: REFUSED (std::string::assign 0x%X bytes differ)", kRvaAssign); return; }
    calibrate();
    g_srvTid = serverTid;
    g_assign = (assign_t)(eng + kRvaAssign);
    if (!idx_alloc(kIdxInit)) { logf("rm_cache: REFUSED (no memory for the index)"); return; }
    g_mode = mode;                                       // before any hook goes live (the detours read it)
    const bool r = install_hook(eng + kSiteReset.rva, kSiteReset.expect, kSiteReset.stolen, (void*)hk_reset, kSiteReset.name, (void**)&g_resetOrig) != nullptr;
    const bool h = install_hook(eng + kSiteHotload.rva, kSiteHotload.expect, kSiteHotload.stolen, (void*)hk_hot, kSiteHotload.name, (void**)&g_hotOrig) != nullptr;
    const bool c = install_hook(eng + kSiteCtor.rva, kSiteCtor.expect, kSiteCtor.stolen, (void*)hk_ctor, kSiteCtor.name, (void**)&g_ctorOrig) != nullptr;
    if (!(r && h && c)) { logf("rm_cache: OFF (an invalidation hook failed: reset %d, hot-load %d, ctor %d)", r, h, c); g_mode = 0; return; }
    if (mode == 2) {
        install_hook(eng + kSiteManifest.rva, kSiteManifest.expect, kSiteManifest.stolen, (void*)hk_manifest, kSiteManifest.name, (void**)&g_manifestOrig);
        install_hook(eng + kSiteJson.rva, kSiteJson.expect, kSiteJson.stolen, (void*)hk_json, kSiteJson.name, (void**)&g_jsonOrig);
    }
    const bool s = install_hook(eng + kSiteScript.rva, kSiteScript.expect, kSiteScript.stolen, (void*)hk_script, kSiteScript.name, (void**)&g_scriptOrig) != nullptr;
    const bool o = install_hook(eng + kSiteOverride.rva, kSiteOverride.expect, kSiteOverride.stolen, (void*)hk_override, kSiteOverride.name, (void**)&g_overrideOrig) != nullptr;
    logf("rm_cache (server-thread copy of the resource manager's path lookups): %s; script_path %s, overriding_path %s; rdtsc %.3f ns/tick",
         mode == 2 ? "VERIFY / census" : "ON", s ? "ok" : "FAILED", o ? "ok" : "FAILED", g_nsPerTick);
    if (!s && !o) g_mode = 0;                             // nothing to report (the census hooks only count)
}

// ---- output (snapshot thread, every 10 s): counters only (torn 8-byte reads possible), never the table
static void summary(FILE* f) {
    fprintf(f, "rm_cache\t%d\nrmc_entries\t%u\nrmc_index_slots\t%u\nrmc_index_grows\t%lld\nrmc_bytes\t%lld\nrmc_generation\t%lld\nrmc_resets\t%lld\n"
               "rmc_hotloads\t%lld\nrmc_ctors\t%lld\n",
            g_mode, g_used, g_idxCap, (long long)g_grows, (long long)g_bytes, (long long)g_gen, (long long)g_resets, (long long)g_hotloads,
            (long long)g_ctors);
    for (int i = 0; i < F_N; i++) {
        const Stats& s = g_st[i]; const char* n = kFnName[i];
        const double hitNs = s.origHitN ? s.origHitTicks * g_nsPerTick / s.origHitN : 0, missNs = s.origMissN ? s.origMissTicks * g_nsPerTick / s.origMissN : 0;
        const double lookNs = s.lookN ? s.lookTicks * g_nsPerTick / s.lookN : 0, ownHitNs = s.hitN ? s.hitTicks * g_nsPerTick / s.hitN : 0;
        fprintf(f, "rmc_%s_srv_calls\t%llu\nrmc_%s_srv_hits\t%llu\nrmc_%s_srv_checks\t%llu\nrmc_%s_srv_misses\t%llu\nrmc_%s_srv_inserted\t%llu\n"
                   "rmc_%s_srv_replaced\t%llu\nrmc_%s_srv_verified\t%llu\nrmc_%s_srv_mismatches\t%llu\nrmc_%s_srv_throws\t%llu\nrmc_%s_srv_uncacheable\t%llu\n"
                   "rmc_%s_srv_full\t%llu\nrmc_%s_srv_gen_race\t%llu\nrmc_%s_other_calls\t%lld\n",
                n, s.calls, n, s.hits, n, s.checks, n, s.misses, n, s.inserted, n, s.replaced, n, s.verified, n, s.mismatches, n, s.throws,
                n, s.uncacheable, n, s.full, n, s.genRace, n, (long long)s.other);
        // verify mode: engine time on keys mode 1 would answer vs our lookup; est saving = those calls x (engine - lookup)
        // minus the copy, which both paths make (mode 1 times its whole hit path: srv_own_hit_ns_avg)
        fprintf(f, "rmc_%s_srv_engine_hit_ns_avg\t%.1f\nrmc_%s_srv_engine_miss_ns_avg\t%.1f\nrmc_%s_srv_lookup_ns_avg\t%.1f\n"
                   "rmc_%s_srv_engine_hit_ms\t%.1f\nrmc_%s_srv_own_hit_ns_avg\t%.1f\n",
                n, hitNs, n, missNs, n, lookNs, n, s.origHitTicks * g_nsPerTick / 1e6, n, ownHitNs);
    }
    const Census* cs[2] = { &g_cenManifest, &g_cenJson }; const char* cn[2] = { "manifest", "json" };
    for (int i = 0; i < 2; i++)
        fprintf(f, "rmc_%s_srv_calls\t%llu\nrmc_%s_srv_ms\t%.1f\nrmc_%s_other_calls\t%lld\nrmc_%s_other_ms\t%.1f\n", cn[i], cs[i]->srvCalls,
                cn[i], cs[i]->srvTicks * g_nsPerTick / 1e6, cn[i], (long long)cs[i]->otherCalls, cn[i], cs[i]->otherTicks * g_nsPerTick / 1e6);
}
// rmc_timeline.tsv: cumulative server-thread totals per snapshot (t_s clock of timeline.tsv), for window deltas
static void write_timeline(FILE* f, double tS, bool header) {
    if (header) {
        fprintf(f, "t_s");
        for (int i = 0; i < F_N; i++) fprintf(f, "\t%s_calls\t%s_hits\t%s_misses\t%s_verified\t%s_mismatches\t%s_engine_hit_ns\t%s_engine_miss_ns\t%s_lookup_ns\t%s_own_hit_ns\t%s_own_hit_n",
                                              kFnName[i], kFnName[i], kFnName[i], kFnName[i], kFnName[i], kFnName[i], kFnName[i], kFnName[i], kFnName[i], kFnName[i]);
        fprintf(f, "\tmanifest_calls\tmanifest_ns\tjson_calls\tjson_ns\tentries\n");
    }
    fprintf(f, "%.1f", tS);
    for (int i = 0; i < F_N; i++) {
        const Stats& s = g_st[i];
        fprintf(f, "\t%llu\t%llu\t%llu\t%llu\t%llu\t%.0f\t%.0f\t%.0f\t%.0f\t%llu", s.calls, s.hits, s.misses, s.verified, s.mismatches,
                s.origHitTicks * g_nsPerTick, s.origMissTicks * g_nsPerTick, s.lookTicks * g_nsPerTick, s.hitTicks * g_nsPerTick, s.hitN);
    }
    fprintf(f, "\t%llu\t%.0f\t%llu\t%.0f\t%u\n", g_cenManifest.srvCalls, g_cenManifest.srvTicks * g_nsPerTick, g_cenJson.srvCalls,
            g_cenJson.srvTicks * g_nsPerTick, g_used);
}

}  // namespace rmc
