// res_query_memo.h - skip Horde's "is any resource still unloaded?" walk when nothing could have changed the answer
// (1.1 B.5).
//
//   res_query_memo=1   skip the walk while the last one found nothing, no resource was unloaded since and every one
//                      added since is loaded (or not queryable)
//   res_query_memo=2   verify: every 16th walk the memo would skip runs anyway and must find nothing (summary.txt
//                      rq_verify_wrong must stay 0; hook.log "res_query_memo verify: MISS")
//
// Every frame HordeRenderer's resource step (vfunc_11, 0x883890) runs `while ((r = h3dQueryUnloadedResource(0)))
// h3dLoadResource(r)`. Radiant's resource manager keeps its resources in an unordered_map, and the query (0x123E770)
// walks the map's whole node list for the first resource with loaded == 0 (+0x60) and noQuery == 0 (+0x61), so
// a frame with nothing to load (nearly all: addResource loads new resources at once through its loader callback)
// pays one walk of every resource: ~0.26 ms per frame on the 200 save (client native profile 20261211_105047, 2.2 %
// of the client thread).
//
// What can make the answer non-zero again (decompile r43, all Horde code searched for writes of +0x60 / +0x61):
//   - a resource entering the map: every insertion goes through 0x123C310 (from addResource 0x123C3F0, 0x123C2F0,
//     0x123CBB0); a new resource is unloaded until loaded;
//   - a resource being unloaded: the only post-insertion write of loaded = 0 is the unload helper 0x123F640 (vtable
//     release + initDefault, then +0x60 = 0), called by h3dUnloadResource;
//   - nothing writes noQuery (+0x61) back to 0.
// Loads and removals only shrink the set. So after a walk that returned 0, the next walk returns 0 again unless one
// of the two hooks below ran in between - or, for adds, unless an added resource is still unloaded (checked by handle,
// the next block); then the stock walk runs. Same return value, same frame.
namespace rqmemo {

static const Site kSiteQuery = { 0x123E770, {0x40,0x55,0x56,0x57,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24,0xC0,0x48,0x81,0xEC}, 8,
                                 "ResourceManager::queryUnloadedResource (res_query_memo)" };
static const Site kSiteInsert = { 0x123C310, {0x48,0x89,0x5C,0x24,0x10,0x48,0x89,0x6C,0x24,0x18,0x56,0x57,0x41,0x56,0x48,0x83}, 5,
                                  "ResourceManager resource insert (res_query_memo)" };
static const Site kSiteUnload = { 0x123F640, {0x40,0x53,0x48,0x83,0xEC,0x20,0x48,0x8B,0x01,0x48,0x8B,0xD9,0xFF,0x50,0x18,0x48}, 6,
                                  "Resource unload helper (res_query_memo)" };

typedef uint32_t (*query_t)(void* mgr, int index, uint64_t a3, uint64_t a4);
typedef uint32_t (*insert_t)(void* mgr, void* res);
typedef void (*unload_t)(void* res);
static query_t g_queryOrig;
static insert_t g_insertOrig;
static unload_t g_unloadOrig;

// Resources added on the querying thread since the last walk: recorded by handle and checked one by one at the next
// query (~60 adds a second on the 200 save, nearly all loaded at once by addResource's loader callback); still
// unloaded and queryable = the stock walk (which returns the first in list order). Handles, not pointers: one released
// in between no longer resolves. More than kNewMax, or an add on another thread = the walk.
static const uint32_t kRvaResolve = 0x123F430;   // handle -> Resource (pure hash lookup; refill_memo uses it too)
static const uint8_t kResolveHead[16] = {0x48,0x89,0x5C,0x24,0x08,0x48,0x8B,0xD9,0x89,0x54,0x24,0x10,0x48,0xB9,0xB3,0x01};
typedef const uint8_t* (*resolve_t)(void* mgr, uint32_t handle);
static resolve_t g_resolve;
static DWORD g_tid;                      // the querying thread (first query)
static const int kNewMax = 64;
static uint32_t g_new[kNewMax];
static int g_newN;
static uint64_t g_newChecked;

static int g_mode;                       // 0 off, 1 skip, 2 verify
static bool g_on;                        // all three hooks in
static volatile LONG g_dirty = 1;        // a resource was added or unloaded since the last walk
static bool g_none;                      // the last index-0 walk returned 0
static uint64_t g_walks, g_skips, g_inserts, g_unloads, g_vChecked, g_vWrong, g_seq;
static uint64_t g_mWalks, g_mSkips;      // this minute
static int64_t g_minuteT;

static uint32_t hk_query(void* mgr, int index, uint64_t a3, uint64_t a4) {
    if (index != 0 || !g_on) return g_queryOrig(mgr, index, a3, a4);
    if (!g_tid) g_tid = GetCurrentThreadId();
    LARGE_INTEGER qpc; QueryPerformanceCounter(&qpc);
    const int64_t now = qpc.QuadPart;
    if (!g_minuteT) g_minuteT = now;
    else if (now - g_minuteT > 60 * g_qpf.QuadPart) {
        logf("res_query_memo: last minute %llu resource walks, %llu skipped (%llu adds, %llu unloads so far)%s", (unsigned long long)g_mWalks,
             (unsigned long long)g_mSkips, (unsigned long long)g_inserts, (unsigned long long)g_unloads, g_mode == 2 ? " - verify" : "");
        g_mWalks = g_mSkips = 0; g_minuteT = now;
    }
    bool none = g_none && !g_dirty;
    for (int i = 0; none && i < g_newN; i++) {   // the resources added since: each loaded or not queryable?
        const uint8_t* const res = g_resolve(mgr, g_new[i]);
        if (res && !res[0x60] && !res[0x61]) none = false;
        g_newChecked++;
    }
    if (none) {
        g_newN = 0;
        if (g_mode == 2 && (++g_seq & 15) == 0) {   // verify: the stock walk, which must agree
            g_vChecked++;
            const uint32_t r = g_queryOrig(mgr, index, a3, a4);
            if (r) {
                g_none = false;
                if (++g_vWrong <= 5) logf("res_query_memo verify: MISS - resource %u is unloaded although no resource was unloaded and every one added since was loaded", r);
                return r;
            }
        }
        g_skips++; g_mSkips++;
        return 0;
    }
    InterlockedExchange(&g_dirty, 0);    // before the walk: an add during it marks the next one
    g_newN = 0;
    const uint32_t r = g_queryOrig(mgr, index, a3, a4);
    g_none = r == 0;
    g_walks++; g_mWalks++;
    return r;
}
static uint32_t hk_insert(void* mgr, void* res) {
    const uint32_t h = g_insertOrig(mgr, res);
    if (h && g_resolve && g_newN < kNewMax && GetCurrentThreadId() == g_tid) g_new[g_newN++] = h;
    else InterlockedExchange(&g_dirty, 1);
    g_inserts++;
    return h;
}
static void hk_unload(void* res) {
    g_unloadOrig(res);
    InterlockedExchange(&g_dirty, 1);
    g_unloads++;
}

static void install(uint8_t* eng) {
    g_mode = g_feat.resQueryMemo;
    if (!memcmp(eng + kRvaResolve, kResolveHead, sizeof kResolveHead)) g_resolve = (resolve_t)(eng + kRvaResolve);
    else logf("res_query_memo: resource lookup 0x123F430 not as expected: every add forces the next walk");
    // the two "changed" hooks first; the skip goes live only when both are in
    install_hook(eng + kSiteInsert.rva, kSiteInsert.expect, kSiteInsert.stolen, (void*)hk_insert, kSiteInsert.name, (void**)&g_insertOrig);
    install_hook(eng + kSiteUnload.rva, kSiteUnload.expect, kSiteUnload.stolen, (void*)hk_unload, kSiteUnload.name, (void**)&g_unloadOrig);
    if (!g_insertOrig || !g_unloadOrig) { logf("res_query_memo: OFF (an add / unload hook did not install)"); return; }
    install_hook(eng + kSiteQuery.rva, kSiteQuery.expect, kSiteQuery.stolen, (void*)hk_query, kSiteQuery.name, (void**)&g_queryOrig);
    g_on = g_queryOrig != nullptr;
    logf("res_query_memo=%d: %s", g_mode, g_on ? (g_mode == 2 ? "ON, verify (every 16th skipped walk runs and must find nothing)" : "ON")
                                              : "OFF (query hook not installed)");
}

static void summary(FILE* f) {
    if (!g_feat.resQueryMemo) return;
    fprintf(f, "rq_active\t%d\nrq_walks\t%llu\nrq_skips\t%llu\nrq_inserts\t%llu\nrq_unloads\t%llu\n", g_on ? 1 : 0, (unsigned long long)g_walks,
            (unsigned long long)g_skips, (unsigned long long)g_inserts, (unsigned long long)g_unloads);
    if (g_mode == 2) fprintf(f, "rq_verify_checked\t%llu\nrq_verify_wrong\t%llu\n", (unsigned long long)g_vChecked, (unsigned long long)g_vWrong);
}

}  // namespace rqmemo

static void rq_summary(FILE* f) { rqmemo::summary(f); }
