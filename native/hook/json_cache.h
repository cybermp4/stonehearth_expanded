// json_cache.h - census and optional eviction of the engine's JSON file cache (json_cache=1 census, 2 = census + evict).
// Included by stonehearth_expanded.cpp (needs Site, install_hook, logf, ms_since_start, g_engBase, g_feat). docs\memory_section.md 4.
//
// The resource manager (rm) keeps every JSON file it has parsed: rm+0x518 = sparse hash map path -> shared_ptr<JSONNode>,
// guarded by the mutex rm+0x450 (server, client and UI-request threads). Filled by the get-or-load 0x723D40 (called with
// the mutex held, e.g. by LookupJson 0x723C80); entries only leave through remove_from_json_cache 0x72AC40 (locks, erases
// the given and the resolved path), clear or reset. ~180-210 MB live in a 105-hearthling run (building-templates chat):
// libjson parses lazily, but a Lua load_json walks the whole tree, which then stays forever.
// Map layout (find 0x73BB50): map+0x50 / +0x58 = group array begin / end, map+0x60 = bucket count; group (0x18 bytes) =
// {values*, u32 occupied mask, u32 deleted mask}, 32 buckets per group, value index = popcount(occupied & (bit-1));
// value (0x30) = std::string key (+0, size +0x10, capacity +0x18) + shared_ptr<JSONNode> (ptr +0x20, control +0x28).
//
// json_cache=1: hook the get-or-load to record when each path was last asked for; once a minute (server thread, frame start,
//   under the cache mutex taken through the engine's own lock thunk) walk the map and log entries, distinct trees, trees only
//   the cache holds (use count == number of its keys), and how long ago they were used.
// json_cache=2: also evict trees that only the cache holds and that nobody asked for in json_cache_evict_min minutes
//   (default 10): their keys are erased with the engine's own erase-by-key 0x73B040 (what remove_from_json_cache calls)
//   while we hold the mutex - no path resolution, no disk access. A later request simply re-reads and re-parses the file
//   ("reloads" in the log = the price of eviction).
namespace jcache {

static const Site kSiteGet = { 0x723D40, {0x48,0x89,0x54,0x24,0x10,0x53,0x56,0x57,0x41,0x56,0x41,0x57,0x48,0x81,0xEC,0xC0}, 5,
                               "ResourceManager json get-or-load" };
static const uint32_t kRvaLock = 0x2450, kRvaUnlock = 0x38974, kRvaErase = 0x73B040;
static const uint32_t kMapOff = 0x518, kMutexOff = 0x450;
typedef uintptr_t (*get_t)(uintptr_t rm, const uint8_t* path);
typedef int (*mtx_t)(uintptr_t mtx);
typedef uintptr_t (*erase_t)(uintptr_t map, const std::string* key);
static get_t g_getOrig;
static mtx_t g_lock, g_unlock;
static erase_t g_erase;
static volatile uintptr_t g_rm;
struct Use { double lastMs; uint64_t calls; };
static SRWLOCK g_useLock = SRWLOCK_INIT;
static std::unordered_map<std::string, Use>* g_use;
static std::unordered_set<std::string>* g_evicted;          // keys we erased, to count re-reads
static volatile LONG64 g_calls, g_reloads, g_evictedNodes, g_evictedKeys, g_walkFail;
static double g_lastTick, g_installMs;

static inline bool read_key(const uint8_t* s, const char** p, size_t* n) {
    size_t size = *(const size_t*)(s + 0x10), cap = *(const size_t*)(s + 0x18);
    if (size > 2048 || cap < size) return false;
    *p = cap > 15 ? *(const char* const*)s : (const char*)s; *n = size;
    return true;
}
static uintptr_t hk_get(uintptr_t rm, const uint8_t* path) {
    if (!g_rm) g_rm = rm;
    InterlockedIncrement64(&g_calls);
    const char* p; size_t n;
    if (rm == g_rm && read_key(path, &p, &n)) {
        std::string k(p, n);
        double now = ms_since_start();
        AcquireSRWLockExclusive(&g_useLock);
        Use& u = (*g_use)[k]; u.lastMs = now; u.calls++;
        if (!g_evicted->empty() && g_evicted->erase(k)) InterlockedIncrement64(&g_reloads);
        ReleaseSRWLockExclusive(&g_useLock);
    }
    return g_getOrig(rm, path);
}

struct Ent { const char* key; size_t klen; uintptr_t node; uintptr_t ctrl; int uses; };
static int walk_seh(uintptr_t rm, Ent* out, int max, int* groupsOut) {   // caller holds the cache mutex
    __try {
        uint8_t* g = *(uint8_t**)(rm + kMapOff + 0x50); uint8_t* ge = *(uint8_t**)(rm + kMapOff + 0x58);
        if (!g || ge < g || (uint64_t)(ge - g) % 0x18 != 0 || (uint64_t)(ge - g) > (1ull << 28)) return -1;
        *groupsOut = (int)((ge - g) / 0x18);
        int n = 0;
        for (; g < ge; g += 0x18) {
            uint8_t* vals = *(uint8_t**)g;
            int cnt = (int)__popcnt(*(uint32_t*)(g + 8));
            if (!vals || !cnt) continue;
            for (int i = 0; i < cnt && n < max; i++) {
                uint8_t* v = vals + (size_t)i * 0x30;
                const char* p; size_t len;
                if (!read_key(v, &p, &len)) continue;
                uintptr_t node = *(uintptr_t*)(v + 0x20), ctrl = *(uintptr_t*)(v + 0x28);
                int uses = ctrl ? (int)*(volatile LONG*)(ctrl + 8) : 0;
                out[n++] = Ent{ p, len, node, ctrl, uses };
            }
        }
        return n;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -2; }
}
static bool erase_seh(uintptr_t map, const std::string* key) {
    __try { g_erase(map, key); return true; } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}

static void tick() {                                         // server thread, frame start (never inside a lookup)
    uintptr_t rm = g_rm;
    if (!rm || !g_lock || !g_unlock) return;
    double now = ms_since_start();
    if (now - g_lastTick < 60000) return;
    g_lastTick = now;
    static Ent* ents = nullptr; static const int kMax = 200000;
    if (!ents) ents = (Ent*)malloc(sizeof(Ent) * kMax);
    if (!ents) return;
    LARGE_INTEGER a, b; QueryPerformanceCounter(&a);
    if (g_lock(rm + kMutexOff) != 0) { logf("json cache: lock failed"); return; }
    int groups = 0;
    int n = walk_seh(rm, ents, kMax, &groups);
    // per tree: keys pointing at it, use count, last request (any of its keys)
    struct Tree { int keys; int uses; double last; size_t firstKey; };
    std::unordered_map<uintptr_t, Tree> trees;
    std::vector<std::string> keys;
    std::vector<size_t> victimKeys;                          // indices into keys / ents of every erased key
    int evictNodes = 0, evictKeys = 0, eraseFail = 0;
    uint64_t ageHist[6] = {};                                // trees by time since last request: <1, <5, <10, <30, >=30 min, never asked
    uint64_t cacheOnly = 0;
    if (n >= 0) {
        keys.reserve(n);
        for (int i = 0; i < n; i++) keys.emplace_back(ents[i].key, ents[i].klen);   // copies made while the map is stable
        AcquireSRWLockShared(&g_useLock);
        for (int i = 0; i < n; i++) {
            auto it = g_use->find(keys[i]);
            double last = it != g_use->end() ? it->second.lastMs : -1.0;
            auto ins = trees.emplace(ents[i].node, Tree{ 0, ents[i].uses, last, (size_t)i });
            Tree& t = ins.first->second; t.keys++; if (last > t.last) t.last = last;
        }
        ReleaseSRWLockShared(&g_useLock);
        double evictMs = (double)(g_feat.jsonCacheEvictMin > 0 ? g_feat.jsonCacheEvictMin : 10) * 60000.0;
        std::vector<size_t> victims;
        for (auto& e : trees) {
            const Tree& t = e.second;
            bool only = t.uses == t.keys;
            if (only) cacheOnly++;
            double age = t.last < 0 ? -1 : now - t.last;
            int bin = age < 0 ? 5 : age < 60000 ? 0 : age < 300000 ? 1 : age < 600000 ? 2 : age < 1800000 ? 3 : 4;
            ageHist[bin]++;
            double sinceUse = t.last < 0 ? now - g_installMs : now - t.last;
            if (g_feat.jsonCache >= 2 && only && sinceUse >= evictMs) victims.push_back(t.firstKey);
        }
        if (!victims.empty()) {                              // erase every key of each victim tree (still under the mutex)
            std::unordered_set<uintptr_t> victimNodes;
            for (size_t vi : victims) victimNodes.insert(ents[vi].node);
            for (int i = 0; i < n; i++) if (victimNodes.count(ents[i].node)) victimKeys.push_back((size_t)i);
            evictNodes = (int)victimNodes.size();
            // erase from copies (keys[]), never from the map's own strings: the erase destroys those
            for (size_t ki : victimKeys) { if (erase_seh(rm + kMapOff, &keys[ki])) evictKeys++; else eraseFail++; }
        }
    }
    g_unlock(rm + kMutexOff);
    QueryPerformanceCounter(&b);
    if (n < 0) { InterlockedIncrement64(&g_walkFail); logf("json cache: walk failed (%d) - census off", n); g_rm = 0; return; }
    if (!victimKeys.empty()) {                               // remember what we erased, to count later re-reads
        AcquireSRWLockExclusive(&g_useLock);
        for (size_t ki : victimKeys) g_evicted->insert(keys[ki]);
        ReleaseSRWLockExclusive(&g_useLock);
        InterlockedAdd64(&g_evictedNodes, evictNodes); InterlockedAdd64(&g_evictedKeys, evictKeys);
    }
    size_t distinctPaths; AcquireSRWLockShared(&g_useLock); distinctPaths = g_use->size(); ReleaseSRWLockShared(&g_useLock);
    logf("json cache: %d keys in %d groups, %zu trees (%llu only held by the cache); trees by last request <1/<5/<10/<30/>=30 min/never: "
         "%llu/%llu/%llu/%llu/%llu/%llu; get-or-load calls %lld (%zu distinct paths); evicted this pass %d trees / %d keys%s, total %lld trees, "
         "re-read after eviction %lld; %.1f ms under the cache lock",
         n, groups, trees.size(), (unsigned long long)cacheOnly, (unsigned long long)ageHist[0], (unsigned long long)ageHist[1],
         (unsigned long long)ageHist[2], (unsigned long long)ageHist[3], (unsigned long long)ageHist[4], (unsigned long long)ageHist[5],
         (long long)g_calls, distinctPaths, evictNodes, evictKeys, eraseFail ? " (erase FAILED for some)" : "", (long long)g_evictedNodes,
         (long long)g_reloads, ticks_to_ms(b.QuadPart - a.QuadPart));
}

static bool install(uint8_t* eng) {
    g_use = new (std::nothrow) std::unordered_map<std::string, Use>();
    g_evicted = new (std::nothrow) std::unordered_set<std::string>();
    if (!g_use || !g_evicted) return false;
    g_lock = (mtx_t)(eng + kRvaLock); g_unlock = (mtx_t)(eng + kRvaUnlock); g_erase = (erase_t)(eng + kRvaErase);
    // the thunks / erase entry must be what we read in the disassembly (E9 thunks, erase prologue)
    static const uint8_t kErase[8] = { 0x48,0x89,0x5C,0x24,0x20,0x55,0x41,0x54 };
    if (eng[kRvaLock] != 0xE9 || eng[kRvaUnlock] != 0xE9 || memcmp(eng + kRvaErase, kErase, 8) != 0) {
        logf("REFUSED json cache census: lock / unlock / erase bytes differ"); return false;
    }
    g_installMs = ms_since_start();
    install_hook(eng + kSiteGet.rva, kSiteGet.expect, kSiteGet.stolen, (void*)hk_get, kSiteGet.name, (void**)&g_getOrig);
    return g_getOrig != nullptr;
}

}   // namespace jcache

static void jc_tick() { jcache::tick(); }
