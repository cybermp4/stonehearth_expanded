// server_phases.h - server-thread phases physics / lua_traces / timers_real (branch server-phases, docs\server_phases.md).
// Included once by stonehearth_expanded.cpp (after the native sampler and the Lua GC diagnostics); uses its helpers
// (install_hook, patch_call, codemem.h's pages, write_code, suspend_others, logf, open_run_file, g_engBase, g_serverTid,
// g_simPtr, ...).
//
// Features (features.ini, all off by default):
//   sensor_dedup=1|2      exact: the sensor-contents update 0x683C50 de-duplicates the entities it finds in its nav tiles
//                         with a LINEAR search over every id seen so far (quadratic in the entities a 64-block sight cube
//                         covers). Same decision from a hash set (2 = also run the linear search and use its answer).
//   sensor_tile_skip=1|2  exact: every 1-voxel move of a sensor's entity re-walks all nav tiles of its cube (0x683330,
//                         ~700 hash lookups for a 64-radius sight sensor) although the tile cube rarely changes. Skipped
//                         when the tile cube, the grid bounds and the sensor's tracker map are unchanged and no nav tile
//                         was constructed since the last full walk (nothing could be added or removed); the "mark sensor
//                         dirty" tail still runs. 2 = run the original anyway and count would-be-wrong skips.
//   sensor_nochange=1|2   exact: ~88 % of contents updates (0x683C50) change nothing. Re-scan with the engine's own steps
//                         over cached tile pointers; Map unchanged -> skip the original (its no-change effects done
//                         here), else the original runs. Needs sensor_tile_skip. 2 = original always, decisions compared.
//   sensor_incr=1|2       exact under the notification conditions (docs 6.6): sensors that did not move re-test only the
//                         entities named in their tiles' change notifications, liveness for the rest. Needs
//                         sensor_nochange. 2 = every "no change" answer checked by the full re-scan.
//   sensor_mt=1|2         exact (docs 6.8): the scans of one physics tick's contents updates run on worker threads
//                         (phase A, read only), the Map changes on the server thread in list order with the engine's
//                         own steps (phase B). Needs sensor_nochange. 2 = the original applies, phase A's result compared.
//   phase_prof=1         with native_prof>=2: collapsed native stacks per phase (physics, lua_traces, timers) ->
//                         phase_stacks.tsv; name them with tools\phase_stacks_report.ps1.
//   phase_diag=1          counters: sensor updates (0x683C50) per tick and their time, trace flushes (0x4CBEE0) per tracer
//                         with rounds (0x4CD580) / objects / time, real-time timer census once a minute; sensor dirty
//                         census (why each contents update ran, tile notifications, Map adds / removes, sampled tiles).

// g_spProf (phase_prof on), g_phaseNow and the sp_prof_add / sp_prof_dump prototypes live in stonehearth_expanded.cpp (the
// sampler and hk_phase come before this file).
#include "sensor_dedup_core.h"
#include "lua_cb_core.h"
#include "sensor_nochange_core.h"
#include "sensor_mt_core.h"

// ------------------------------------------------------------------------------------------------------------------
// shared bits
// ------------------------------------------------------------------------------------------------------------------
struct SpSp { uint64_t p, c; };                           // MSVC std::shared_ptr: {T*, _Ref_count_base*}; uses at c+8, weaks at c+0xC
static void sph_release(uint64_t c) {                      // == the engine's inlined shared_ptr release
    if (!c) return;
    if (InterlockedDecrement((volatile LONG*)(c + 8)) == 0) {
        (*(void (**)(uint64_t))(*(uint64_t*)c))(c);                      // _Destroy
        if (InterlockedDecrement((volatile LONG*)(c + 0xC)) == 0)
            (*(void (**)(uint64_t))(*(uint64_t*)c + 8))(c);              // _Delete_this
    }
}
static inline bool sp_on_server() { return GetCurrentThreadId() == g_serverTid; }
// sensor_mt's world epoch: bumped on the server thread by everything that can change a contents scan's result (tile
// notifications, sensor tile walks, nav tile constructors, SensorTracker destructors, contents Map loads / clears, and
// any luabind pcall while the physics loop runs: a synchronous trace). Phase B uses phase A's results only while it
// has not moved.
static volatile LONG g_mtWorld;
static bool g_mtActive;                                   // inside the 0x662030 loop with phase A results (server thread)

// ------------------------------------------------------------------------------------------------------------------
// sensor_dedup: the inner loop at 0x684060 (inside 0x683C50)
//   684060 mov r15d,[rdi]            ; entity id of this tile entry {id, weak_ptr<CollisionTracker>} (24 B)
//   684063 mov rdx,rbx / sub rdx,r14 / sar rdx,2 / lea eax,[rdx-1] / movsxd rcx,eax / test / js 684090
//   684080 cmp r15d,[r14+rcx*4] / je 6849AA (seen: next entry) / sub rcx,1 / jns 684080
//   684090 not seen: push_back(id) (r14 = begin, rbx = end of the local vector<int>; rdx = size is used by the grow path)
// The vector only grows during one update (new update = empty vector), and every "not seen" is followed by the push, so
// a hash set synced lazily from the vector's contents gives the same answer for every test.
// ------------------------------------------------------------------------------------------------------------------
static const uint32_t kRvaSdLoop = 0x684060, kRvaSdPatch = 0x684063, kRvaSdNotSeen = 0x684090, kRvaSdSeen = 0x6849AA;
static const uint8_t kSdExpect[48] = { 0x44,0x8B,0x3F, 0x48,0x8B,0xD3, 0x49,0x2B,0xD6, 0x48,0xC1,0xFA,0x02, 0x8D,0x42,0xFF,
    0x48,0x63,0xC8, 0x85,0xC0, 0x78,0x19, 0x66,0x0F,0x1F,0x84,0x00,0x00,0x00,0x00,0x00, 0x45,0x3B,0x3C,0x8E,
    0x0F,0x84,0x20,0x09,0x00,0x00, 0x48,0x83,0xE9,0x01, 0x79,0xF0 };
static const uint8_t kSdSeenExpect[4] = { 0x48,0x83,0xC7,0x18 };        // 6849AA add rdi,18h
static thread_local SdSet t_sd;                          // per thread (a client-side sensor update would get its own)
static thread_local SdStats t_sdStats;
static SdStats* g_sdServerStats;                         // the server thread's t_sdStats (read by the per-minute log)
static int g_sdMode;
static int sd_test(int id, const int* b, const int* e) {
    if (!g_sdServerStats && GetCurrentThreadId() == g_serverTid) g_sdServerStats = &t_sdStats;
    return sd_test_core(t_sd, t_sdStats, g_sdMode, id, b, e);
}
static bool g_sdOn;
static void sd_install(uint8_t* eng) {
    if (memcmp(eng + kRvaSdLoop, kSdExpect, sizeof(kSdExpect)) != 0 || memcmp(eng + kRvaSdSeen, kSdSeenExpect, 4) != 0) {
        logf("REFUSED sensor_dedup: loop bytes differ"); return;
    }
    uint8_t* site = eng + kRvaSdPatch;
    uint8_t* mem = cm::page_near(site + 5);                // codemem.h: the stub written, sealed, then the site (W^X)
    if (!mem) { logf("REFUSED sensor_dedup: no near memory"); return; }
    const size_t stubLen = sd_build_stub(mem, (const void*)&sd_test, (uint64_t)(eng + kRvaSdNotSeen), (uint64_t)(eng + kRvaSdSeen));
    if (stubLen > cm::kPage || !cm::seal(mem, cm::kPage)) { logf("REFUSED sensor_dedup: the stub page could not be made executable"); return; }
    uint8_t patch[6] = { 0xE9, 0, 0, 0, 0, 0x90 };
    *(int32_t*)(patch + 1) = (int32_t)(mem - (site + 5));
    for (int attempt = 0; attempt < 20; attempt++) {
        ThreadSet ts;
        if (suspend_others(ts, site + 1, 5)) {                            // nobody inside 684064..684068
            const bool wrote = write_code(site, patch, 6);
            resume_all(ts);
            if (!wrote) { logf("REFUSED sensor_dedup: the loop's page could not be made writable"); return; }
            g_sdOn = true;
            logf("patched sensor contents de-dup loop at %p (stub %p, %zu bytes)", site, mem, stubLen);
            return;
        }
        resume_all(ts); Sleep(5);
    }
    logf("REFUSED sensor_dedup: a thread kept executing inside the loop head");
}

// ------------------------------------------------------------------------------------------------------------------
// sensor_tile_skip: 0x683330 (SensorTracker, called by "sensor moved to" 0x682B40 whenever the sensor's voxel bounds
// change). Sensor fields: +0x08 weak this, +0x18 NavGrid, +0x20 last bounds (Cube<int,3>, 7 ints), +0x3C new bounds,
// +0x68 weak entity, +0x98 sparse map tile point -> SensorTileTracker (groups [+0xD0, +0xD8), 0x18 B, u8 count at +0x10),
// +0xF8 "queued dirty". Body (entity alive): (1) tiles of tilecube(last) not in tilecube(new) -> erase (0x6837DA);
// (2) tiles of tilecube(new) without a tracker and FindTile(grid, p) != 0 (0x6531B0: inside tilecube(grid+0x348) and in
// the grid's tile map) -> new tracker (0x6838ED); (3) if !+0xF8: grid dirty-list insert 0x6490D0(grid, shared_from_this);
// +0xF8 = 1. tilecube(c) = {min >> 4, (max + 15) >> 4} (0x361390).
// Skip (1)+(2) when tilecube(last) == tilecube(new) == the cube of this sensor's last full walk, the grid and its bounds
// are the same, the map has the same groups pointer and size, and no GridTile was constructed since (0x678840 hook):
// then (1) erases nothing and every tile without a tracker still can't be found, so (2) adds nothing.
// ------------------------------------------------------------------------------------------------------------------
static const Site kSiteSensorTiles  = { 0x683330, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xAC,0x24}, 6, "SensorTracker::TrackTiles" };
static const Site kSiteGridTileCtor = { 0x678840, {0x48,0x89,0x4C,0x24,0x08,0x53,0x55,0x56,0x57,0x41,0x54,0x41,0x56,0x41,0x57,0x48}, 5, "GridTile::GridTile" };
static const uint32_t kRvaStEraseCall = 0x6837DA, kRvaStEraseThunk = 0x84833;      // -> 0x687A00 map erase
static const uint32_t kRvaStInsertCall = 0x6838ED, kRvaStInsertThunk = 0x6742C;    // -> 0x680580 map insert
static const uint32_t kRvaSpFromWeak = 0x688330, kRvaGridMarkDirty = 0x6490D0, kRvaLogSensor = 0x2626AE0;
typedef void (*st_fn_t)(uint64_t sensor);
typedef void* (*sp_from_weak_t)(void* weakSrc, SpSp* out);
typedef void (*grid_mark_dirty_t)(uint64_t grid, SpSp* sp);
static st_fn_t g_stOrig; static gen4_t g_gridTileCtorOrig;
static sp_from_weak_t g_spFromWeak; static grid_mark_dirty_t g_gridMarkDirty;
static gen4_t g_stEraseThunk, g_stInsertThunk;
static volatile LONG g_navTileCtors;
static int g_stMode;
struct StRec { uint64_t grid, groups; int cube[6]; int gb[7]; LONG epoch; uint32_t mapN; };
static std::unordered_map<uint64_t, StRec>* g_stRecs;
static uint64_t g_stCalls, g_stSkips, g_stFull, g_stCubeChanged, g_stNoRec, g_stEpochMiss, g_stOtherMiss, g_stOffThread, g_stDead,
                g_stVerified, g_stMismatch, g_stErases, g_stInserts, g_stRecResets;
static int64_t g_stFullTicks, g_stSkipTicks;
static thread_local uint32_t t_stErase, t_stInsert;
static uint64_t hk_grid_tile_ctor(uint64_t a, uint64_t b, uint64_t c, uint64_t d) { InterlockedIncrement(&g_navTileCtors); if (sp_on_server()) g_mtWorld++; return g_gridTileCtorOrig(a, b, c, d); }
static uint64_t hk_st_erase(uint64_t a, uint64_t b, uint64_t c, uint64_t d) { t_stErase++; return g_stEraseThunk(a, b, c, d); }
static uint64_t hk_st_insert(uint64_t a, uint64_t b, uint64_t c, uint64_t d) { t_stInsert++; return g_stInsertThunk(a, b, c, d); }
static inline void st_tilecube(const int* c, int* out) {
    out[0] = c[0] >> 4; out[1] = c[1] >> 4; out[2] = c[2] >> 4;
    out[3] = (c[3] + 15) >> 4; out[4] = (c[4] + 15) >> 4; out[5] = (c[5] + 15) >> 4;
}
static inline uint32_t st_map_size(uint64_t s) {
    uint64_t g = *(uint64_t*)(s + 0xD0), e = *(uint64_t*)(s + 0xD8);
    if (!g || e < g || e - g > 0x18ull * 65536) return 0xFFFFFFFFu;     // unexpected: never matches a record
    uint32_t n = 0;
    for (; g < e; g += 0x18) n += *(uint8_t*)(g + 0x10);
    return n;
}
static void st_record(uint64_t s, const int* cube, LONG epoch) {
    if (g_stRecs->size() > 200000) { g_stRecs->clear(); g_stRecResets++; }   // dead sensors' records: start over
    StRec& r = (*g_stRecs)[s];
    r.grid = *(uint64_t*)(s + 0x18); r.groups = *(uint64_t*)(s + 0xD0); r.mapN = st_map_size(s); r.epoch = epoch;
    memcpy(r.cube, cube, sizeof(r.cube));
    memcpy(r.gb, (const void*)(r.grid + 0x348), sizeof(r.gb));
}
static void (*g_qcForgetFn)(uint64_t s);                 // sensor_nochange: drop the sensor's tile cache (the walk may change its map)
static volatile LONG g_qcDropAll;                         // sensor_nochange: drop every tile cache (bumped off the server thread)
static void hk_sensor_tiles(uint64_t s) {
    if (!sp_on_server()) { g_stOffThread++; InterlockedIncrement(&g_qcDropAll); g_stOrig(s); return; }
    g_mtWorld++;                                         // sensor_mt: the tile walk may change the tracker map
    g_stCalls++;
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    const LONG epoch = g_navTileCtors;
    int cn[6], co[6];
    st_tilecube((const int*)(s + 0x3C), cn); st_tilecube((const int*)(s + 0x20), co);
    const uint64_t ectl = *(uint64_t*)(s + 0x70);
    const bool alive = ectl && *(volatile LONG*)(ectl + 8) != 0;
    bool skip = false;
    if (!alive) g_stDead++;
    else if (*(volatile uint32_t*)(g_engBase + kRvaLogSensor) >= 5) g_stOtherMiss++;            // its debug log would differ
    else if (memcmp(cn, co, sizeof(cn)) != 0) g_stCubeChanged++;
    else {
        auto it = g_stRecs->find(s);
        if (it == g_stRecs->end()) g_stNoRec++;
        else {
            const StRec& r = it->second;
            const uint64_t grid = *(uint64_t*)(s + 0x18);
            if (r.epoch != epoch) g_stEpochMiss++;
            else if (r.grid != grid || memcmp(r.cube, cn, sizeof(cn)) != 0 || memcmp(r.gb, (const void*)(grid + 0x348), sizeof(r.gb)) != 0 ||
                     r.groups != *(uint64_t*)(s + 0xD0) || r.mapN != st_map_size(s)) g_stOtherMiss++;
            else skip = true;
        }
    }
    if (skip && g_stMode >= 2) {                         // verify: the original must neither erase nor add a tracker
        t_stErase = t_stInsert = 0;
        if (g_qcForgetFn) g_qcForgetFn(s);               // the original walk may change the tracker map
        g_stOrig(s);
        g_stVerified++;
        if (t_stErase || t_stInsert) { g_stMismatch++; g_stErases += t_stErase; g_stInserts += t_stInsert; }
        st_record(s, cn, epoch);
        LARGE_INTEGER q1; QueryPerformanceCounter(&q1); g_stFullTicks += q1.QuadPart - q0.QuadPart; g_stFull++;
        return;
    }
    if (skip) {                                          // (3) only: queue the sensor for its contents update
        if (*(volatile uint8_t*)(s + 0xF8) == 0) {
            SpSp sp{};
            g_spFromWeak((void*)(s + 8), &sp);           // shared_from_this (throws bad_weak_ptr like the engine would)
            g_gridMarkDirty(*(uint64_t*)(s + 0x18), &sp);
            sph_release(sp.c);
        }
        *(volatile uint8_t*)(s + 0xF8) = 1;
        g_stSkips++;
        LARGE_INTEGER q1; QueryPerformanceCounter(&q1); g_stSkipTicks += q1.QuadPart - q0.QuadPart;
        return;
    }
    if (g_qcForgetFn) g_qcForgetFn(s);                   // the original walk may change the tracker map
    g_stOrig(s);
    if (alive) st_record(s, cn, epoch);
    g_stFull++;
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1); g_stFullTicks += q1.QuadPart - q0.QuadPart;
}
static bool g_stOn;
static void st_install(uint8_t* eng) {
    g_spFromWeak = (sp_from_weak_t)(eng + kRvaSpFromWeak);
    g_gridMarkDirty = (grid_mark_dirty_t)(eng + kRvaGridMarkDirty);
    g_stEraseThunk = (gen4_t)(eng + kRvaStEraseThunk);
    g_stInsertThunk = (gen4_t)(eng + kRvaStInsertThunk);
    g_stRecs = new (std::nothrow) std::unordered_map<uint64_t, StRec>();
    if (!g_stRecs) return;
    g_stRecs->reserve(8192);
    if (g_stMode >= 2) {
        bool a = patch_call(eng + kRvaStEraseCall, eng + kRvaStEraseThunk, (void*)hk_st_erase, "sensor tiles: erase (verify)");
        bool b = a && patch_call(eng + kRvaStInsertCall, eng + kRvaStInsertThunk, (void*)hk_st_insert, "sensor tiles: insert (verify)");
        if (!b) { logf("REFUSED sensor_tile_skip verify: call sites differ"); return; }
    }
    install_hook(eng + kSiteGridTileCtor.rva, kSiteGridTileCtor.expect, kSiteGridTileCtor.stolen, (void*)hk_grid_tile_ctor, kSiteGridTileCtor.name, (void**)&g_gridTileCtorOrig);
    if (!g_gridTileCtorOrig) return;                     // without the tile epoch a skip could miss a new tile
    install_hook(eng + kSiteSensorTiles.rva, kSiteSensorTiles.expect, kSiteSensorTiles.stolen, (void*)hk_sensor_tiles, kSiteSensorTiles.name, (void**)&g_stOrig);
    g_stOn = g_stOrig != nullptr;
}

// ------------------------------------------------------------------------------------------------------------------
// phase_diag: sensor contents updates, trace flushes, real-time timers
//   0x683C50 sensor contents update (one call per dirty sensor in the physics phase, 0x662030 loop)
//   0x4CBEE0 TracerBufferedWrapper::flush(tracer): loops rounds until no object is modified / destroyed any more
//   0x4CD580 one round (tracer, &modified set (count at +0x18), &destroyed vector<int>)
//   Simulation+0x12A8 = physics tracer (flushed at the start of the physics phase), +0x12B8 = Lua tracer (lua_traces)
//   TimeTracker (real-time one at Simulation+0x1690): +0x10 timer records (0x50 B: +0x38 std::function impl, +0x40 due,
//   +0x48 active), +0xA860/+0xA868 index vector (sorted, due descending), +0xA038/+0xA040 free list, +0xB088/+0xB090 new.
// ------------------------------------------------------------------------------------------------------------------
// ------------------------------------------------------------------------------------------------------------------
// phase_diag: sensor dirty census (sizes docs\server_phases.md 6.2): why each contents update ran and what it changed.
//   0x699810 = std::_Func_impl<lambda be82ed08, void(NavGridTile::ChangeNotification const&)>::_Do_call, registered by
//   every SensorTileTracker on its tile (0x67CEB0); body: 0x682990(sensor) = queue the sensor unless +0xF8. rcx = the
//   impl (+8 = SensorTileTracker*, whose +8 = SensorTracker*), rdx = &notification {int32 entity id, int32 kind, ptr}.
//   Kinds seen in the tile code: 2 tracker added to the tile (0x679140), 8 / 0x20 / 0x80 added to list 1 / 2 / 3 (0x679D30),
//   1 removed (0x67C7A0, 0x67D070); the rest are logged by value.
//   0x684E46 / 0x6859D5 = the dm_map_adding (0x44B110) / dm_map_removing (0x4869E0) calls inside 0x683C50 (via thunks).
//   Tile census (1 update in 8): the sensor's tile-tracker map (groups [+0xD0, +0xD8), 0x18 B, entries ptr at +0,
//   u8 count at +0x10; entries 0x20 B, tracker at +0x10), tracker+0x48 = NavGridTile, tile+0xC8 / +0xD0 = first list
//   begin / count - the same reads the engine makes right after.
// Server thread only, diag only: nothing here changes what the engine does.
// ------------------------------------------------------------------------------------------------------------------
static const Site kSiteTileNotify = { 0x699810, {0x40,0x57,0x48,0x83,0xEC,0x40,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6, "SensorTileTracker tile callback" };
static const uint32_t kRvaSuAddCall = 0x684E46, kRvaSuAddThunk = 0x3F1D9, kRvaSuRemCall = 0x6859D5, kRvaSuRemThunk = 0x18525;
enum { SCK_N = 9 };
static const char* kScKindNames[SCK_N] = { "1", "2", "8", "10", "20", "40", "80", "100", "other" };
static const uint32_t kScOtherListsOnly = (1u << 4) | (1u << 5) | (1u << 6) | (1u << 7);   // kinds 0x20 / 0x40 / 0x80 / 0x100
static inline int sc_kind_slot(int k) {
    switch (k) { case 1: return 0; case 2: return 1; case 8: return 2; case 0x10: return 3; case 0x20: return 4;
                 case 0x40: return 5; case 0x80: return 6; case 0x100: return 7; default: return 8; }
}
struct ScPend { uint32_t n = 0, kinds = 0; uint16_t nIds = 0; bool idsFull = false; int ids[24]; };
struct ScRec { int b[7]; };
enum { SCC_MOVED, SCC_NOTIFIED, SCC_QUIET, SCC_FIRST, SCC_N };     // why an update ran
static const char* kSccNames[SCC_N] = { "moved", "still+notified", "still, no notification", "first seen" };
struct ScCls { uint64_t n = 0, adds = 0, rems = 0, changed = 0; int64_t ticks = 0; };
static std::unordered_map<uint64_t, ScPend>* g_scPend;
static std::unordered_map<uint64_t, ScRec>* g_scRec;
static gen4_t g_scNotifyOrig, g_scAddThunk, g_scRemThunk;
static bool g_scOn, g_scChangesOn;
static ScCls g_scCls[SCC_N];
static uint64_t g_scNotifs, g_scNotifsQueued, g_scKind[SCK_N], g_scPendResets, g_scRecResets;
static volatile LONG64 g_scNotifsOff;
static int g_scOtherKind[4]; static int g_scNOtherKind;
static uint64_t g_scNotifSum, g_scNotifMax, g_scIdSum, g_scIdMax, g_scIdFull, g_scOtherOnly;     // over still+notified updates
static uint64_t g_scCensusN, g_scCensusBad, g_scTracked, g_scTrackedMax, g_scNonEmpty, g_scNonEmptyMax, g_scEntries;
static uint64_t g_scUpdateSeq;
static thread_local uint32_t t_scAdds, t_scRems;          // Map adds / removes made by 0x683C50 on this thread (census + verify)
struct MtCall { uint64_t map; int key; uint64_t p, c; };  // sensor_mt verify: the original's Map calls, in order
struct MtCalls { std::vector<MtCall> adds, rems; };
static thread_local MtCalls* t_mtRec;
static uint64_t hk_sc_add(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {   // (Map, &key, &weak_ptr)
    t_scAdds++;
    if (t_mtRec) t_mtRec->adds.push_back({ a, *(const int*)b, *(const uint64_t*)c, *(const uint64_t*)(c + 8) });
    return g_scAddThunk(a, b, c, d);
}
static uint64_t hk_sc_rem(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {   // (Map, key)
    t_scRems++;
    if (t_mtRec) t_mtRec->rems.push_back({ a, (int)(uint32_t)b, 0, 0 });
    return g_scRemThunk(a, b, c, d);
}
static void (*g_icNotifyFn)(uint64_t sensor, uint64_t tile, int id);   // sensor_incr: record a change for the sensor's next update
static volatile LONG g_icDropAll;                         // sensor_incr: a notification off the server thread -> no record can be trusted
static uint64_t g_qcInScan;                               // sensor_nochange: the sensor being re-scanned (server thread)
static bool g_qcInScanHit; static uint64_t g_qcInScanNotes;   // a notification for it during the re-scan (expected never)
static uint64_t hk_tile_notify(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (!sp_on_server()) { InterlockedIncrement64(&g_scNotifsOff); InterlockedIncrement(&g_icDropAll); return g_scNotifyOrig(a, b, c, d); }
    g_mtWorld++;                                         // sensor_mt: a tile list or a tracker region changed
    const uint64_t stt = *(uint64_t*)(a + 8);
    const uint64_t sensor = stt ? *(uint64_t*)(stt + 8) : 0;
    if (g_qcInScan && sensor == g_qcInScan) { g_qcInScanHit = true; g_qcInScanNotes++; }
    if (g_icNotifyFn) g_icNotifyFn(sensor, stt ? *(uint64_t*)(stt + 0x48) : 0, b ? *(const int*)b : 0);
    if (sensor && b && g_scPend) {
        const int id = *(const int*)b, kind = *(const int*)(b + 4);
        const int slot = sc_kind_slot(kind);
        g_scNotifs++; g_scKind[slot]++;
        if (slot == SCK_N - 1) {
            bool known = false;
            for (int i = 0; i < g_scNOtherKind; i++) if (g_scOtherKind[i] == kind) known = true;
            if (!known && g_scNOtherKind < 4) g_scOtherKind[g_scNOtherKind++] = kind;
        }
        if (*(volatile uint8_t*)(sensor + 0xF8)) g_scNotifsQueued++;
        if (g_scPend->size() > 100000) { g_scPend->clear(); g_scPendResets++; }   // dead sensors' entries: start over
        ScPend& p = (*g_scPend)[sensor];
        p.n++; p.kinds |= 1u << slot;
        if (!p.idsFull) {
            bool seen = false;
            for (int i = 0; i < p.nIds; i++) if (p.ids[i] == id) { seen = true; break; }
            if (!seen) { if (p.nIds < 24) p.ids[p.nIds++] = id; else p.idsFull = true; }
        }
    }
    return g_scNotifyOrig(a, b, c, d);
}
static bool sc_tile_census(uint64_t s, uint64_t* tracked, uint64_t* nonEmpty, uint64_t* entries) {
    *tracked = *nonEmpty = *entries = 0;
    __try {
        uint64_t g = *(uint64_t*)(s + 0xD0);
        const uint64_t e = *(uint64_t*)(s + 0xD8);
        if (!g || e < g || e - g > 0x18ull * 65536) return false;
        for (; g < e; g += 0x18) {
            const uint64_t ent = *(uint64_t*)g;
            const uint32_t n = *(uint8_t*)(g + 0x10);
            if (!n || !ent || ent == ~0ull) continue;
            for (uint32_t i = 0; i < n; i++) {
                const uint64_t trk = *(uint64_t*)(ent + i * 0x20ull + 0x10);
                if (!trk) continue;
                (*tracked)++;
                const uint64_t tile = *(uint64_t*)(trk + 0x48);
                if (!tile) continue;
                const uint64_t cnt = *(uint64_t*)(tile + 0xD0);
                if (cnt) { (*nonEmpty)++; *entries += cnt; }
            }
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
    return true;
}
// Before the original update: classify it (and take its pending notifications), sample the tile census.
static int sc_before(uint64_t s) {
    ScPend pend; bool havePend = false;
    auto it = g_scPend->find(s);
    if (it != g_scPend->end()) { pend = it->second; havePend = true; g_scPend->erase(it); }
    ScRec now; memcpy(now.b, (const void*)(s + 0x3C), sizeof(now.b));
    if (g_scRec->size() > 200000) { g_scRec->clear(); g_scRecResets++; }
    auto rit = g_scRec->find(s);
    int cls;
    if (rit == g_scRec->end()) { cls = SCC_FIRST; g_scRec->emplace(s, now); }
    else {
        cls = memcmp(rit->second.b, now.b, sizeof(now.b)) != 0 ? SCC_MOVED : (havePend ? SCC_NOTIFIED : SCC_QUIET);
        rit->second = now;
    }
    if (cls == SCC_NOTIFIED) {
        g_scNotifSum += pend.n; if (pend.n > g_scNotifMax) g_scNotifMax = pend.n;
        g_scIdSum += pend.nIds; if (pend.nIds > g_scIdMax) g_scIdMax = pend.nIds;
        if (pend.idsFull) g_scIdFull++;
        if ((pend.kinds & ~kScOtherListsOnly) == 0) g_scOtherOnly++;
    }
    if ((++g_scUpdateSeq & 7) == 0) {
        uint64_t tr, ne, en;
        if (sc_tile_census(s, &tr, &ne, &en)) {
            g_scCensusN++; g_scTracked += tr; g_scNonEmpty += ne; g_scEntries += en;
            if (tr > g_scTrackedMax) g_scTrackedMax = tr;
            if (ne > g_scNonEmptyMax) g_scNonEmptyMax = ne;
        } else g_scCensusBad++;
    }
    t_scAdds = t_scRems = 0;
    return cls;
}
static void sc_after(int cls, int64_t dt) {
    ScCls& c = g_scCls[cls];
    c.n++; c.ticks += dt; c.adds += t_scAdds; c.rems += t_scRems;
    if (t_scAdds || t_scRems) c.changed++;
}
static bool g_suChangesTried;
static void su_changes_install(uint8_t* eng) {           // once: count the Map adds / removes of 0x683C50 (census, nochange verify)
    if (g_suChangesTried) return;
    g_suChangesTried = true;
    g_scAddThunk = (gen4_t)(eng + kRvaSuAddThunk);
    g_scRemThunk = (gen4_t)(eng + kRvaSuRemThunk);
    const bool a = patch_call(eng + kRvaSuAddCall, eng + kRvaSuAddThunk, (void*)hk_sc_add, "sensor update: Map add (counter)");
    const bool r = a && patch_call(eng + kRvaSuRemCall, eng + kRvaSuRemThunk, (void*)hk_sc_rem, "sensor update: Map remove (counter)");
    g_scChangesOn = a && r;
}
static bool g_tnTried;
static void tn_install(uint8_t* eng) {                    // once: the tile callback hook (census + sensor_incr)
    if (g_tnTried) return;
    g_tnTried = true;
    install_hook(eng + kSiteTileNotify.rva, kSiteTileNotify.expect, kSiteTileNotify.stolen, (void*)hk_tile_notify, kSiteTileNotify.name, (void**)&g_scNotifyOrig);
}
static void sc_install(uint8_t* eng) {
    g_scPend = new (std::nothrow) std::unordered_map<uint64_t, ScPend>();
    g_scRec = new (std::nothrow) std::unordered_map<uint64_t, ScRec>();
    if (!g_scPend || !g_scRec) return;
    g_scPend->reserve(4096); g_scRec->reserve(4096);
    su_changes_install(eng);
    tn_install(eng);
    g_scOn = g_scNotifyOrig != nullptr;
}
static void sc_log(double qms) {
    if (!g_scOn) return;
    char cls[1024]; size_t k = 0; cls[0] = 0;
    for (int i = 0; i < SCC_N; i++) {
        const ScCls& c = g_scCls[i];
        k += (size_t)sprintf_s(cls + k, sizeof(cls) - k, "%s%s %llu (%.1f us avg, %llu adds, %llu removes, %llu with a change)", i ? "; " : "",
                               kSccNames[i], (unsigned long long)c.n, c.n ? c.ticks * qms * 1000.0 / c.n : 0.0,
                               (unsigned long long)c.adds, (unsigned long long)c.rems, (unsigned long long)c.changed);
    }
    char kinds[512]; size_t kk = 0; kinds[0] = 0;
    for (int i = 0; i < SCK_N; i++)
        kk += (size_t)sprintf_s(kinds + kk, sizeof(kinds) - kk, "%s%s:%llu", i ? " " : "", kScKindNames[i], (unsigned long long)g_scKind[i]);
    for (int i = 0; i < g_scNOtherKind; i++)
        kk += (size_t)sprintf_s(kinds + kk, sizeof(kinds) - kk, "%s%X", i ? "," : " (other values ", g_scOtherKind[i]);
    if (g_scNOtherKind) kk += (size_t)sprintf_s(kinds + kk, sizeof(kinds) - kk, ")");
    const uint64_t nn = g_scCls[SCC_NOTIFIED].n ? g_scCls[SCC_NOTIFIED].n : 1, cn = g_scCensusN ? g_scCensusN : 1;
    logf("sensor dirty census: %s%s", cls, g_scChangesOn ? "" : " [adds / removes not counted: call sites differ]");
    logf("sensor dirty census: notifications %llu (%llu while already queued, %lld off the server thread), kinds %s; "
         "still+notified updates: %.1f notifications avg (max %llu), %.1f distinct entities avg (max %llu, %llu over 24), %llu only kinds 20/40/80/100; "
         "tiles (1 update in 8, %llu sampled, %llu unreadable): tracked %.0f avg (max %llu), first list non-empty %.1f avg (max %llu), entries %.1f avg; resets %llu / %llu",
         (unsigned long long)g_scNotifs, (unsigned long long)g_scNotifsQueued, (long long)g_scNotifsOff, kinds,
         (double)g_scNotifSum / nn, (unsigned long long)g_scNotifMax, (double)g_scIdSum / nn, (unsigned long long)g_scIdMax,
         (unsigned long long)g_scIdFull, (unsigned long long)g_scOtherOnly, (unsigned long long)g_scCensusN, (unsigned long long)g_scCensusBad,
         (double)g_scTracked / cn, (unsigned long long)g_scTrackedMax, (double)g_scNonEmpty / cn, (unsigned long long)g_scNonEmptyMax,
         (double)g_scEntries / cn, (unsigned long long)g_scPendResets, (unsigned long long)g_scRecResets);
}

static const Site kSiteSensorUpdate = { 0x683C50, {0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41}, 5, "SensorTracker::UpdateContents" };
static const Site kSiteTraceFlush   = { 0x4CBEE0, {0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41}, 5, "TracerBufferedWrapper::flush" };
static const Site kSiteTraceRound   = { 0x4CD580, {0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54}, 5, "TracerBuffered::FireRound" };
static gen4_t g_suOrig, g_tfOrig, g_trOrig;
// flush_probe.h (1.1 B.2): taps for the CLIENT thread (non-server threads) in the trace flush / round / luabind pcall hooks
static uint64_t (*g_fpFlushTap)(uint64_t, uint64_t, uint64_t, uint64_t, void* ret);
static uint64_t (*g_fpRoundTap)(uint64_t, uint64_t, uint64_t, uint64_t);
static uint64_t (*g_fpPcallTap)(uint64_t, uint64_t, uint64_t, uint64_t);
static uint64_t g_suCalls; static int64_t g_suTicks, g_suMax;

// ------------------------------------------------------------------------------------------------------------------
// sensor_nochange=1|2 (docs\server_phases.md 6.2-2, 6.5): most contents updates (0x683C50) find that nothing changed.
// Before the original runs, re-scan with the engine's own steps over a cached list of the sensor's tiles and compare
// with the contents Map; equal -> do what the original does when nothing changes (clear the queued flag +0xF8, under
// the same perfmon state) and skip it; different -> the original runs and makes the changes itself.
//   Cache: the NavGridTile pointers of the sensor's tile-tracker map (+0x98; groups [+0xD0, +0xD8), 0x18 B, entries ptr
//   at +0, u8 count at +0x10; entries 0x20 B, SensorTileTracker at +0x10) in map order. tracker+0x48 = its tile, set
//   once in the tracker's constructor 0x699220. Only 0x683330 erases / inserts trackers (0x6837DA / 0x6838ED, the
//   only callers of 0x687A00 / 0x680580), so the cache is dropped whenever the original walk runs (hk_sensor_tiles:
//   sensor_tile_skip must be on) and in the SensorTracker destructor 0x681380 (its only caller is the deleting
//   destructor 0x6816B0); it is also checked against the groups pointer, end and element count before every use.
//   Re-scan = the engine's loop (0x683C50 up to 0x684A2C): per tile its first list (tile+0xC8 begin, +0xD0 count,
//   24-B entries {id, weak_ptr}), de-dup by id BEFORE the lock (the first occurrence decides), weak_ptr lock 0x261450,
//   a copied shared_ptr (uses + 1) handed to the filter 0x654C90(grid = sensor+0x18, &copy, cube) which releases it,
//   cube = 0x34EB00(sensor+0x3C). Same reads and calls as the engine; only the local hash map, the Map diff and the
//   tracker hops are left out.
//   Compare: the Sensor (locked weak at sensor+0x68) contents Map at Sensor+0x50: count == Sensor+0xB8 (as
//   Sensor::num_contents reads it) and every id passes 0x467FA0 (Sensor::contains_contents). Distinct ids, so equal.
//   Falls back to the original: off the server thread, sensor entity gone, physics.sensor_tracker log level >= 5 (the
//   engine logs per entry), unreadable map. 2 = verify: the original always runs after the decision; a mismatch is a
//   "no change" decision followed by a Map add / remove, or a re-scan whose ids differ from the Map the original left.
// ------------------------------------------------------------------------------------------------------------------
static const Site kSiteSensorTrackerDtor = { 0x681380, {0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x74,0x24,0x10,0x57,0x48,0x83,0xEC,0x20,0x48}, 5, "SensorTracker::~SensorTracker" };
static const uint32_t kRvaWeakLock = 0x261450, kRvaSensorFilter = 0x654C90, kRvaCubeToWorld = 0x34EB00, kRvaMapContains = 0x467FA0,
                      kRvaSimGet = 0x770C30, kRvaSimPerf = 0x771020;
typedef uint64_t (*sim_get_t)();
typedef uint64_t (*sim_perf_t)(uint64_t sim);
static sim_get_t g_qcSimGet; static sim_perf_t g_qcSimPerf;
static void qc_add_use(uint64_t c) { InterlockedIncrement((volatile LONG*)(c + 8)); }
static QcEngine g_qcE;                                    // the engine's functions (filled in qc_install)
static gen4_t g_qcDtorOrig;
// sensor_incr=1|2 (docs\server_phases.md 6.6; needs sensor_nochange): for a sensor that did not move since its last
// update, re-test only the entries of the entities named in its tiles' change notifications (qc_incr_same); every other
// entry can only have changed its liveness (a plain load). Usable while the record is "valid": after every update that
// went through qc_update or the original, the Map holds the engine's result; notifications are collected from then on
// (hk_tile_notify, also during an update: they count for the next one). Map writes outside 0x683C50 - the
// Map<int, weak_ptr<Entity>> load 0x480EB0 and clear 0x4628A0 (via Sensor vfunc_8), its only other writers - bump an
// epoch that invalidates every record when they run on the server thread. 2 = verify: every "no change" answer is
// checked by the full re-scan (a disagreement is counted and the full answer used).
static const Site kSiteMapLoad  = { 0x480EB0, {0x48,0x8B,0xC4,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x81,0xEC,0xB0}, 6, "dm::Map<int,weak_ptr<Entity>> load" };
static const Site kSiteMapClear = { 0x4628A0, {0x4C,0x8B,0xDC,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x83}, 6, "dm::Map<int,weak_ptr<Entity>> clear" };
enum { IC_MAX = 64 };
struct QcRec {
    uint64_t groups = 0, end = 0; uint32_t n = 0; std::vector<uint64_t> tiles;   // sensor_nochange: the tile cache
    bool valid = false, overflow = false; uint64_t grid = 0, obj = 0; int bounds[7] = {}; LONG mapEpoch = 0;   // sensor_incr
    std::vector<int> ids;                                                         // notified entity ids since the last take
    std::vector<int> multi; bool multiKnown = false;                              // ids whose filter record had != 1 tracker
};
static std::unordered_map<uint64_t, QcRec>* g_qcRecs;
static int g_qcMode; static bool g_qcOn;
static int g_icMode; static bool g_icOn;
static LONG g_qcDropAllSeen, g_icDropAllSeen;
static volatile LONG g_icMapEpoch;
static gen4_t g_icMapLoadOrig, g_icMapClearOrig;
static uint64_t g_qcCalls, g_qcSkipped, g_qcChanged, g_qcFallLog, g_qcFallDead, g_qcFallMap, g_qcOffThread, g_qcBuilds, g_qcDrops,
                g_qcVerified, g_qcMisSkip, g_qcMisSet, g_qcIds;
static uint64_t g_icCalls, g_icSkipped, g_icChanged, g_icRetested, g_icNotes, g_icNotValid, g_icMoved, g_icEpoch, g_icOverflow,
                g_icVerified, g_icMismatch, g_icMapWrites;
static int64_t g_qcSkipTicks, g_qcChangedTicks, g_icSkipTicks;
static QcSet g_qcSeen, g_icPend;                          // server thread only
static std::vector<int> g_qcIdsBuf, g_icIdsTake, g_icMultiNew;
static QcSet g_icWasMulti;
static uint64_t g_qcScanned;                              // the sensor whose update did a complete scan (multi list current)
static uint64_t g_icMultiSum, g_icMultiMax;
static void qc_forget(uint64_t s) { if (g_qcRecs && g_qcRecs->erase(s)) g_qcDrops++; }
static uint64_t hk_sensor_tracker_dtor(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (sp_on_server()) { qc_forget(a); g_mtWorld++; }
    else InterlockedIncrement(&g_qcDropAll);              // can't touch the records here: drop them all on the server thread
    return g_qcDtorOrig(a, b, c, d);
}
static uint64_t hk_ic_map_load(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (sp_on_server()) { InterlockedIncrement(&g_icMapEpoch); g_icMapWrites++; g_mtWorld++; }
    return g_icMapLoadOrig(a, b, c, d);
}
static uint64_t hk_ic_map_clear(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (sp_on_server()) { InterlockedIncrement(&g_icMapEpoch); g_icMapWrites++; g_mtWorld++; }
    return g_icMapClearOrig(a, b, c, d);
}
static void ic_notify(uint64_t sensor, uint64_t tile, int id) {   // server thread (hk_tile_notify)
    if (!sensor || !g_qcRecs) return;
    auto it = g_qcRecs->find(sensor);
    if (it == g_qcRecs->end()) return;                    // no record: its next update can't use sensor_incr anyway
    QcRec& r = it->second;
    g_icNotes++;
    if (r.overflow) return;
    (void)tile;
    bool have = false;
    for (const int x : r.ids) if (x == id) { have = true; break; }
    if (!have) { if (r.ids.size() < IC_MAX) r.ids.push_back(id); else r.overflow = true; }
}
static uint64_t g_qcClearSeq;                             // sensor_mt: record pointers / validity taken before it moved are stale
static QcRec* qc_rec(uint64_t s) {
    if (g_qcDropAll != g_qcDropAllSeen) { g_qcDropAllSeen = g_qcDropAll; g_qcDrops += g_qcRecs->size(); g_qcRecs->clear(); g_qcClearSeq++; }
    if (g_icDropAll != g_icDropAllSeen) { g_icDropAllSeen = g_icDropAll; for (auto& kv : *g_qcRecs) kv.second.valid = false; g_qcClearSeq++; }
    const uint64_t groups = *(uint64_t*)(s + 0xD0), end = *(uint64_t*)(s + 0xD8);
    const uint32_t n = qc_map_size(s);
    if (n == 0xFFFFFFFFu) return nullptr;
    auto it = g_qcRecs->find(s);
    if (it != g_qcRecs->end() && it->second.groups == groups && it->second.end == end && it->second.n == n) return &it->second;
    if (g_qcRecs->size() > 100000) { g_qcDrops += g_qcRecs->size(); g_qcRecs->clear(); g_qcClearSeq++; }
    QcRec& r = (*g_qcRecs)[s];
    r.valid = false; r.overflow = false; r.ids.clear(); r.multi.clear(); r.multiKnown = false;
    r.tiles.resize(n);
    const int64_t got = n ? qc_read_tiles(s, r.tiles.data(), n) : 0;
    if (got != (int64_t)n) { g_qcRecs->erase(s); return nullptr; }
    r.groups = groups; r.end = end; r.n = n;
    g_qcBuilds++;
    return &r;
}
// After an update whose end state is the engine's result (skip proven, or the original ran): sensor_incr may use it.
static void qc_validate(QcRec& r, uint64_t s) {
    r.valid = true; r.grid = *(uint64_t*)(s + 0x18); r.obj = *(uint64_t*)(s + 0x68); memcpy(r.bounds, (const void*)(s + 0x3C), sizeof(r.bounds));
    r.mapEpoch = g_icMapEpoch;
}
static void qc_requeue_fix(uint64_t s);
static void qc_after_original(uint64_t s) {               // hk_sensor_update, after the original ran
    if (!g_qcRecs) return;
    auto it = g_qcRecs->find(s);
    if (it != g_qcRecs->end()) { qc_validate(it->second, s); if (g_qcScanned != s) it->second.multiKnown = false; }
    g_qcScanned = 0;
    qc_requeue_fix(s);
}
// true = handled here (skipped, or verify: original run + compared); false = the caller runs the original.
// sensor_incr verify diagnostic (review 2026-11-18): the filter 0x654C90 -> 0x64FA00 looks up the {entity id, kind}
// record in grid+0x1E8 and returns the intersect result of the LAST tracker in that record, so with 2+ trackers of one
// kind a far tracker can flip the answer without notifying the sensor's tiles: such entities are re-tested every update.
static const uint32_t kRvaNavRecFind = 0x66D760;
typedef void* (*rec_find_t)(uint64_t map, uint64_t* it, const int* key);
static rec_find_t g_icRecFind;
static uint64_t g_icRecHist[7];                           // record counts read: unreadable, none, 0, 1, 2, 3, 4+ (is +0x58 the count?)
static int64_t ic_record_count_raw(uint64_t grid, int id, int kind);
static int64_t ic_record_count(uint64_t grid, int id, int kind) {
    const int64_t n = ic_record_count_raw(grid, id, kind);
    g_icRecHist[n < -1 ? 0 : n == -1 ? 1 : n > 4 ? 6 : (int)n + 2]++;
    return n;
}
static int64_t ic_record_count_raw(uint64_t grid, int id, int kind) {   // trackers in the filter record; -1 none; -2 unreadable
    uint64_t it[2] = { 0, 0 }; const int key[2] = { id, kind };
    __try {
        g_icRecFind(grid + 0x1E8, it, key);
        uint64_t eg = *(uint64_t*)(grid + 0x228), ee = 0;          // the end iterator, as 0x64FA00 computes it
        if (eg && *(uint64_t*)eg != ~0ull) {
            ee = *(uint64_t*)eg;
            while (*(uint8_t*)(eg + 0x10) == 0) { const uint64_t nx = eg + 0x18; ee = *(uint64_t*)nx; eg = nx; if (ee == ~0ull) break; }
        }
        if (it[0] == eg && (it[0] == 0 || *(uint64_t*)it[0] == ~0ull || it[1] == ee)) return -1;
        return (int64_t)*(uint64_t*)(it[1] + 0x58);
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -2; }
}static uint64_t g_qcRequeue;                              // sensor queued during its own re-scan, then the original cleared +0xF8
static void qc_scan_begin(uint64_t s) {                   // the engine clears +0xF8 first thing: a notification during the
    *(volatile uint8_t*)(s + 0xF8) = 0;                   // re-scan then queues the sensor for the next tick, as in the engine
    g_qcInScan = s; g_qcInScanHit = false;
}
static void qc_scan_end_for_original(uint64_t s) {        // the original will clear +0xF8 again: keep a mid-scan queue's flag
    g_qcInScan = 0;
    g_qcRequeue = (g_qcInScanHit && *(volatile uint8_t*)(s + 0xF8)) ? s : 0;
}
static void qc_requeue_fix(uint64_t s) {
    if (g_qcRequeue == s && *(volatile uint8_t*)(s + 0xF8) == 0) *(volatile uint8_t*)(s + 0xF8) = 1;   // it is still in the list
    g_qcRequeue = 0;
}
// true = handled here (skipped, or verify: original run + compared); false = the caller runs the original.
static bool qc_update(uint64_t s, uint64_t b, uint64_t c, uint64_t d) {
    g_qcCalls++;
    if (*(volatile uint32_t*)(g_engBase + kRvaLogSensor) >= 5) { g_qcFallLog++; return false; }
    const uint64_t obj = *(uint64_t*)(s + 0x68), ctl = *(uint64_t*)(s + 0x70);
    if (!obj || !ctl || *(volatile LONG*)(ctl + 8) == 0) { g_qcFallDead++; return false; }
    QcRec* r = qc_rec(s);
    if (!r) { g_qcFallMap++; return false; }
    // take the notifications collected since the last update (new ones, also during this update, count for the next)
    g_icIdsTake.clear(); g_icIdsTake.swap(r->ids);
    const bool overflow = r->overflow; r->overflow = false;
    const bool multiKnown = r->multiKnown; r->multiKnown = false;   // true again after a complete scan below
    g_qcScanned = 0;
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    const uint64_t perf = g_qcSimPerf(g_qcSimGet());
    const LONG prev = InterlockedExchange((volatile LONG*)(perf + 0x50), 2);   // as the engine's prologue
    qc_scan_begin(s);
    if (g_icOn) {
        bool eligible = false;
        if (!r->valid || !multiKnown) g_icNotValid++;
        else if (overflow) g_icOverflow++;
        else if (r->mapEpoch != g_icMapEpoch) g_icEpoch++;
        else if (r->grid != *(uint64_t*)(s + 0x18) || r->obj != obj || memcmp(r->bounds, (const void*)(s + 0x3C), sizeof(r->bounds)) != 0) g_icMoved++;
        else eligible = true;
        if (eligible) {
            g_icCalls++;
            g_icPend.reset();
            for (const int id : g_icIdsTake) g_icPend.insert(id);
            g_icWasMulti.reset();
            for (const int id : r->multi) g_icWasMulti.insert(id);
            g_icMultiNew.clear();
            uint64_t retested = 0;
            bool same = qc_incr_same(g_qcE, s, obj, r->tiles.data(), r->tiles.size(), g_icPend, g_icIdsTake.data(), g_icIdsTake.size(),
                                     &g_icWasMulti, g_qcSeen, &retested, &g_icMultiNew);
            g_icRetested += retested;
            g_icMultiSum += g_icMultiNew.size(); if (g_icMultiNew.size() > g_icMultiMax) g_icMultiMax = g_icMultiNew.size();
            r->multi.swap(g_icMultiNew); r->multiKnown = true; g_qcScanned = s;
            if (same && g_icMode >= 2) {                  // verify: the full re-scan must agree
                g_icVerified++;
                qc_scan(g_qcE, s, r->tiles.data(), r->tiles.size(), g_qcSeen, g_qcIdsBuf);
                if (!qc_same_as_map(g_qcE, obj, g_qcIdsBuf)) { g_icMismatch++; same = false; }
            }
            if (g_qcMode < 2) {
                if (same) {
                    g_qcInScan = 0;
                    InterlockedExchange((volatile LONG*)(perf + 0x50), prev);
                    LARGE_INTEGER q1; QueryPerformanceCounter(&q1); g_icSkipTicks += q1.QuadPart - q0.QuadPart;
                    g_icSkipped++;
                    qc_validate(*r, s);
                    return true;
                }
                qc_scan_end_for_original(s);
                InterlockedExchange((volatile LONG*)(perf + 0x50), prev);
                g_icChanged++;
                return false;                             // the original makes the changes; hk_sensor_update validates after it
            }
            (same ? g_icSkipped : g_icChanged)++;         // sensor_nochange verify: the original runs below
        }
    }
    g_icMultiNew.clear();
    qc_scan(g_qcE, s, r->tiles.data(), r->tiles.size(), g_qcSeen, g_qcIdsBuf, g_icOn ? &g_icMultiNew : nullptr);
    if (g_icOn) { r->multi.swap(g_icMultiNew); r->multiKnown = true; g_qcScanned = s; }
    const bool same = qc_same_as_map(g_qcE, obj, g_qcIdsBuf);
    g_qcIds += g_qcIdsBuf.size();
    if (same && g_qcMode < 2) {
        g_qcInScan = 0;
        InterlockedExchange((volatile LONG*)(perf + 0x50), prev);
        LARGE_INTEGER q1; QueryPerformanceCounter(&q1); g_qcSkipTicks += q1.QuadPart - q0.QuadPart;
        g_qcSkipped++;
        qc_validate(*r, s);
        return true;
    }
    qc_scan_end_for_original(s);
    InterlockedExchange((volatile LONG*)(perf + 0x50), prev);
    if (g_qcMode < 2) {
        LARGE_INTEGER q1; QueryPerformanceCounter(&q1); g_qcChangedTicks += q1.QuadPart - q0.QuadPart;
        g_qcChanged++;
        return false;
    }
    t_scAdds = t_scRems = 0;                              // verify: the original decides, we compare
    g_suOrig(s, b, c, d);
    qc_requeue_fix(s);
    g_qcVerified++;
    if (same) g_qcSkipped++; else g_qcChanged++;
    if (same && (t_scAdds || t_scRems)) g_qcMisSkip++;
    if (!qc_same_as_map(g_qcE, obj, g_qcIdsBuf)) g_qcMisSet++;   // after the original, Map == the engine's result
    qc_validate(*r, s);
    return true;
}
static void qc_install(uint8_t* eng) {
    g_qcMode = g_feat.sensorNochange;
    if (!g_stOn) { logf("REFUSED sensor_nochange: needs sensor_tile_skip (its 0x683330 hook drops the tile cache)"); return; }
    g_qcE.weakLock = (void* (*)(void*, QcSp*))(eng + kRvaWeakLock);
    g_qcE.filter = (bool (*)(uint64_t, QcSp*, void*))(eng + kRvaSensorFilter);
    g_qcE.cube = (void* (*)(void*, const void*))(eng + kRvaCubeToWorld);
    g_qcE.contains = (bool (*)(uint64_t, const int*))(eng + kRvaMapContains);
    g_qcE.release = sph_release;
    g_qcE.addUse = qc_add_use;
    g_qcSimGet = (sim_get_t)(eng + kRvaSimGet);
    g_qcSimPerf = (sim_perf_t)(eng + kRvaSimPerf);
    g_qcRecs = new (std::nothrow) std::unordered_map<uint64_t, QcRec>();
    if (!g_qcRecs) return;
    g_qcRecs->reserve(4096);
    if (g_qcMode >= 2) { su_changes_install(eng); if (!g_scChangesOn) { logf("REFUSED sensor_nochange verify: Map call sites differ"); return; } }
    install_hook(eng + kSiteSensorTrackerDtor.rva, kSiteSensorTrackerDtor.expect, kSiteSensorTrackerDtor.stolen, (void*)hk_sensor_tracker_dtor,
                 kSiteSensorTrackerDtor.name, (void**)&g_qcDtorOrig);
    if (!g_qcDtorOrig) return;                            // without it a new tracker at a freed address could reuse a stale cache
    tn_install(eng);                                      // the in-scan guard sees notifications through it
    g_qcForgetFn = qc_forget;
    g_qcOn = true;                                        // hk_sensor_update (installed by su_install) does the rest
}
static void ic_install(uint8_t* eng) {
    g_icMode = g_feat.sensorIncr;
    if (!g_qcOn) { logf("REFUSED sensor_incr: needs sensor_nochange"); return; }
    g_icRecFind = (rec_find_t)(eng + kRvaNavRecFind);
    g_qcE.recCount = ic_record_count;                    // before g_icOn: the multi-tracker rule needs it
    install_hook(eng + kSiteMapLoad.rva, kSiteMapLoad.expect, kSiteMapLoad.stolen, (void*)hk_ic_map_load, kSiteMapLoad.name, (void**)&g_icMapLoadOrig);
    install_hook(eng + kSiteMapClear.rva, kSiteMapClear.expect, kSiteMapClear.stolen, (void*)hk_ic_map_clear, kSiteMapClear.name, (void**)&g_icMapClearOrig);
    if (!g_icMapLoadOrig || !g_icMapClearOrig) return;    // an unseen Map write could leave a record "valid" with a different Map
    g_icNotifyFn = ic_notify;                             // set before the tile hook goes live
    tn_install(eng);
    if (!g_scNotifyOrig) { g_icNotifyFn = nullptr; return; }
    g_icOn = true;
}
static void qc_log(double qms) {
    if (!g_qcOn) return;
    logf("sensor nochange%s: %llu updates, %llu skipped (no change, %.1f us avg), %llu changed -> original (re-scan %.1f us avg), %.1f passing ids avg; "
         "original because: log level %llu, entity gone %llu, map unreadable %llu, off-thread %llu; tile caches built %llu, dropped %llu, live %zu; "
         "verify %llu compared, %llu mismatches (%llu skip-with-change, %llu id-set); notifications during its own re-scan %llu",
         g_qcMode >= 2 ? " (verify)" : "", (unsigned long long)g_qcCalls, (unsigned long long)g_qcSkipped,
         g_qcSkipped && g_qcMode < 2 ? g_qcSkipTicks * qms * 1000.0 / g_qcSkipped : 0.0, (unsigned long long)g_qcChanged,
         g_qcChanged && g_qcMode < 2 ? g_qcChangedTicks * qms * 1000.0 / g_qcChanged : 0.0,
         g_qcCalls ? (double)g_qcIds / (double)g_qcCalls : 0.0,
         (unsigned long long)g_qcFallLog, (unsigned long long)g_qcFallDead, (unsigned long long)g_qcFallMap, (unsigned long long)g_qcOffThread,
         (unsigned long long)g_qcBuilds, (unsigned long long)g_qcDrops, g_qcRecs ? g_qcRecs->size() : (size_t)0,
         (unsigned long long)g_qcVerified, (unsigned long long)(g_qcMisSkip + g_qcMisSet), (unsigned long long)g_qcMisSkip, (unsigned long long)g_qcMisSet,
         (unsigned long long)g_qcInScanNotes);
    if (g_icOn)
        logf("sensor incr%s: %llu eligible (still, valid), %llu no change (%.1f us avg), %llu changed -> original, %.1f entries re-tested avg, %llu notifications recorded; "
             "not eligible: not valid %llu, moved %llu, Map epoch %llu (%llu outside writes), overflow %llu; verify %llu compared, %llu mismatches; "
             "entities re-tested every update for != 1 tracker in their filter record: %.2f avg per eligible update (max %llu); "
             "record counts read: unreadable %llu, none %llu, 0: %llu, 1: %llu, 2: %llu, 3: %llu, 4+: %llu",
             g_icMode >= 2 ? " (verify)" : "", (unsigned long long)g_icCalls, (unsigned long long)g_icSkipped,
             g_icSkipped && g_qcMode < 2 ? g_icSkipTicks * qms * 1000.0 / g_icSkipped : 0.0, (unsigned long long)g_icChanged,
             g_icCalls ? (double)g_icRetested / (double)g_icCalls : 0.0, (unsigned long long)g_icNotes, (unsigned long long)g_icNotValid,
             (unsigned long long)g_icMoved, (unsigned long long)g_icEpoch, (unsigned long long)g_icMapWrites, (unsigned long long)g_icOverflow,
             (unsigned long long)g_icVerified, (unsigned long long)g_icMismatch, g_icCalls ? (double)g_icMultiSum / (double)g_icCalls : 0.0,
             (unsigned long long)g_icMultiMax, (unsigned long long)g_icRecHist[0], (unsigned long long)g_icRecHist[1], (unsigned long long)g_icRecHist[2],
             (unsigned long long)g_icRecHist[3], (unsigned long long)g_icRecHist[4], (unsigned long long)g_icRecHist[5], (unsigned long long)g_icRecHist[6]);
}

// ------------------------------------------------------------------------------------------------------------------
// sensor_mt=1|2 (docs\server_phases.md 6.8; needs sensor_nochange): the physics loop 0x662030 (the only caller of
// 0x683C50; its only caller is PhysicsUpkeep 0x77C820) moves the NavGrid's dirty set (unordered_set<shared_ptr<
// SensorTracker>> at grid+0x420: list head pointer at +0x428, size at +0x430, nodes {next, prev, shared_ptr {ptr, ctrl}})
// into a local one (0x63F3C0 keeps the list order) and calls 0x683C50 on each sensor in list order. Hook 0x662030:
//   prep (server thread): read the list, sort out the serial sensors, take the sensor_nochange tile caches and the
//     sensor_incr eligibility (qc_update's rule) from the records;
//   phase A (fork-join, workers + the server thread): sensor_mt_core.h mt_compute per sensor - sensor_incr's check or
//     the full scan, the decision, the passing entities in the engine's local-map order. Read only: tile lists,
//     weak_ptr locks (atomic), the filter 0x654C90 -> 0x64FA00 (record finds + a cube test in a native lambda), the
//     record count 0x66D760 (a find), Map finds 0x467FA0;
//   phase B: the original loop runs; hk_sensor_update takes each sensor's result in list order (mt_update):
//     no change -> what 0x683C50 does when nothing changes (+0xF8 cleared under the perfmon state), as sensor_nochange;
//     changed   -> mt_apply: the engine's own diff steps (Sensor lock 0x687E30, node copies, find + dm_map_adding per
//                  passing entity in the local map's order, the Map walked with the engine's iterator thunks after the
//                  adds, dm_map_removing in that order, releases) - the same calls, arguments and order;
//     serial    -> the existing path (sensor_nochange / sensor_incr / the original).
// Serial per sensor: Sensor gone, a second tracker of the same Sensor (its diff depends on the first one's), tile
// cache unreadable, a phase A fault, too many passing ids for the local map's load factor. Serial per tick: log level
// >= 5 (the engine logs per entry), fewer than 16 sensors, list unreadable, records dropped during prep. The rest of
// the tick is serial from the first sensor whose turn comes after the world epoch moved (g_mtWorld; or an off-thread
// drop of the records) or whose list position does not match. Records are left as the serial path leaves them
// (notifications taken, validated, this update's multi list).
// 2 = verify: phase A runs, the original applies (its Map calls recorded at the census call sites) and is compared:
// no change -> no calls; changed -> the adds (key, weak value, order) equal the prediction, removes = the Map's
// count minus the kept ids, distinct, none passing; afterwards the Map holds exactly the passing ids.
// ------------------------------------------------------------------------------------------------------------------
static const Site kSiteSensorLoop = { 0x662030, {0x40,0x57,0x48,0x83,0xEC,0x70,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6, "NavGrid sensor contents loop" };
static const uint32_t kRvaMtSensorLock = 0x687E30, kRvaMtPrimes = 0x1B8F070;
struct MtThunk { uint32_t thunk, target; const char* name; };
static const MtThunk kMtThunks[7] = { { 0x3F1D9, 0x44B110, "dm_map_adding" }, { 0x18525, 0x4869E0, "dm_map_removing" },
    { 0x58602, 0x4AE0E0, "Map begin" }, { 0x237C7, 0x4B1B10, "Map end" }, { 0x7E541, 0x4D2BC0, "iterator !=" },
    { 0x7B29C, 0x4D7070, "iterator *" }, { 0x4CF5F, 0x4DB550, "iterator ++" } };
enum { MTT_MT, MTT_LOG, MTT_SMALL, MTT_LIST, MTT_RECS, MTT_OFF, MTT_N };
static const char* kMttNames[MTT_N] = { "threaded", "log level", "under 16 sensors", "list unreadable", "records dropped in prep", "off after a fault" };
enum { MTS_NONE, MTS_DEAD, MTS_DUPOBJ, MTS_MAP, MTS_FAULT, MTS_TOOBIG, MTS_GONE, MTS_EPOCH, MTS_ORDER, MTS_N };
static const char* kMtsNames[MTS_N] = { "-", "Sensor gone", "same Sensor twice", "tile cache unreadable", "phase A fault", "too many ids",
                                        "Sensor gone in phase B", "world moved (rest of tick)", "list order (rest of tick)" };
static int g_mtMode; static bool g_mtOn;
static gen4_t g_slOrig;
static QcEngine g_mtE;                                    // g_qcE with the raw record count (workers: no shared histogram)
static MtApplyEngine g_mtA;
static uint32_t g_mtB; static int g_mtWorkers;
static std::vector<MtItem>* g_mtItems; static std::vector<uint64_t>* g_mtList; static std::vector<uint32_t>* g_mtTodo;
static std::vector<std::pair<uint64_t, uint32_t>>* g_mtObjs;
static MtArena g_mtArenas[4];                             // per worker; the server thread's is [g_mtWorkers]
static HANDLE g_mtStart[3], g_mtDone;
static volatile LONG g_mtBusy, g_mtNext, g_mtNTodo, g_mtFault;
static uint32_t g_mtN, g_mtPos; static bool g_mtSticky; static int g_mtStickyWhy;
static LONG g_mtWorld0, g_mtQcDrop0, g_mtIcDrop0;
static QcSet g_mtPassSet, g_mtRemSet; static std::vector<int> g_mtRem;
static MtCalls g_mtCalls; static std::vector<uint32_t> g_mtPred;
static uint64_t g_mtTicks[MTT_N], g_mtSerial[MTS_N], g_mtItemsMt, g_mtByWorkers, g_mtNoChange, g_mtViaIncr, g_mtChanged, g_mtAdds, g_mtRems,
                g_mtPassSum, g_mtScans, g_mtIncrScanSame, g_mtPostBad, g_mtNoSensor, g_mtNoRec, g_mtShort, g_mtParTicks,
                g_mtVerified, g_mtMisNo, g_mtMisAdd, g_mtMisRem, g_mtMisPost, g_mtMisLogged, g_mtIncrEligible, g_mtRetested, g_mtIncrNot[5];
static int64_t g_mtPrepT, g_mtAT, g_mtAMax, g_mtBT, g_mtLoopT;
static void mt_weak_add(uint64_t c) { InterlockedIncrement((volatile LONG*)(c + 0xC)); }
static void mt_weak_release(uint64_t c) {                  // == the engine's inlined weak_ptr release
    if (InterlockedDecrement((volatile LONG*)(c + 0xC)) == 0) (*(void (**)(uint64_t))(*(uint64_t*)c + 8))(c);   // _Delete_this
}
static inline bool mt_world_same() { return g_mtWorld == g_mtWorld0 && g_qcDropAll == g_mtQcDrop0 && g_icDropAll == g_mtIcDrop0; }
static int64_t mt_read_list(uint64_t grid, uint64_t* out, uint64_t cap) {   // no C++ objects here (__try)
    uint64_t n = 0;
    __try {
        const uint64_t head = *(uint64_t*)(grid + 0x428);
        if (!head) return -1;
        for (uint64_t node = *(uint64_t*)head; node != head; node = *(uint64_t*)node) {
            if (!node || n >= cap) return -1;
            const uint64_t s = *(uint64_t*)(node + 0x10);
            if (!s) return -1;
            out[n++] = s;
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
    return (int64_t)n;
}
static bool mt_compute_seh(MtItem* it, MtArena* a) {      // no C++ objects here (__try)
    __try { mt_compute(g_mtE, g_mtB, *it, *a); return true; }
    __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static void mt_run_items(int w) {                          // phase A: claim sensors until none are left
    MtArena* a = &g_mtArenas[w];
    for (;;) {
        const LONG k = InterlockedIncrement(&g_mtNext) - 1;
        if (k >= g_mtNTodo) return;
        MtItem& it = (*g_mtItems)[(*g_mtTodo)[k]];
        it.worker = (uint8_t)w;
        if (!mt_compute_seh(&it, a)) { it.res = MT_FAILED; InterlockedIncrement(&g_mtFault); }
    }
}
static DWORD WINAPI mt_worker(LPVOID p) {
    const int w = (int)(intptr_t)p;
    for (;;) {
        WaitForSingleObject(g_mtStart[w], INFINITE);
        mt_run_items(w);
        if (InterlockedDecrement(&g_mtBusy) == 0) SetEvent(g_mtDone);
    }
}
// prep + phase A; MTT_MT = the loop may take the results, else the reason this tick runs serially.
static int mt_prepare(uint64_t grid) {
    if (g_mtFault) return MTT_OFF;                         // a fault in phase A: something here is not as expected
    if (*(volatile uint32_t*)(g_engBase + kRvaLogSensor) >= 5) return MTT_LOG;
    const uint64_t n = *(volatile uint64_t*)(grid + 0x430);
    if (n < 16) return MTT_SMALL;
    if (n > 200000) return MTT_LIST;
    std::vector<uint64_t>& L = *g_mtList;
    L.resize((size_t)n + 1);
    if (mt_read_list(grid, L.data(), n + 1) != (int64_t)n) return MTT_LIST;
    std::vector<MtItem>& items = *g_mtItems;
    items.resize((size_t)n);
    auto& objs = *g_mtObjs; objs.clear();
    for (uint32_t i = 0; i < (uint32_t)n; i++) {
        MtItem& it = items[i]; it = MtItem{};
        const uint64_t s = L[i]; it.s = s;
        const uint64_t obj = *(uint64_t*)(s + 0x68), ctl = *(uint64_t*)(s + 0x70);
        if (!obj || !ctl || *(volatile LONG*)(ctl + 8) == 0) { it.serial = MTS_DEAD; continue; }
        it.obj = obj;
        objs.push_back({ obj, i });
    }
    std::sort(objs.begin(), objs.end());                  // a Sensor's first tracker in list order may run threaded
    for (size_t k = 1; k < objs.size(); k++) if (objs[k].first == objs[k - 1].first) items[objs[k].second].serial = MTS_DUPOBJ;
    for (uint32_t i = 0; i < (uint32_t)n; i++) if (!items[i].serial) qc_rec(items[i].s);   // builds; may drop every record once
    const uint64_t clear0 = g_qcClearSeq;
    auto& todo = *g_mtTodo; todo.clear();
    for (uint32_t i = 0; i < (uint32_t)n; i++) {           // the records, now stable until phase B
        MtItem& it = items[i];
        if (it.serial) continue;
        QcRec* r = qc_rec(it.s);
        if (!r) { it.serial = MTS_MAP; continue; }
        it.tiles = r->tiles.data(); it.ntiles = (uint32_t)r->tiles.size();
        it.wantMulti = g_icOn ? 1 : 0;
        if (g_icOn) {                                      // qc_update's sensor_incr rule
            const uint64_t s = it.s;
            if (!r->valid || !r->multiKnown) it.why = 1;
            else if (r->overflow) it.why = 2;
            else if (r->mapEpoch != g_icMapEpoch) it.why = 3;
            else if (r->grid != *(uint64_t*)(s + 0x18) || r->obj != it.obj || memcmp(r->bounds, (const void*)(s + 0x3C), sizeof(r->bounds)) != 0) it.why = 4;
            else {
                it.incr = 1;
                it.pend = r->ids.data(); it.npend = (uint32_t)r->ids.size();
                it.wasMulti = r->multi.data(); it.nWasMulti = (uint32_t)r->multi.size();
            }
        }
        todo.push_back(i);
    }
    if (g_qcClearSeq != clear0) return MTT_RECS;
    g_mtN = (uint32_t)n;
    for (int w = 0; w <= g_mtWorkers; w++) g_mtArenas[w].clear();
    g_mtNTodo = (LONG)todo.size(); g_mtNext = 0;
    LARGE_INTEGER a0, a1; QueryPerformanceCounter(&a0);
    if (g_mtWorkers > 0 && todo.size() >= 8) {
        g_mtBusy = g_mtWorkers;
        for (int w = 0; w < g_mtWorkers; w++) SetEvent(g_mtStart[w]);
        mt_run_items(g_mtWorkers);
        WaitForSingleObject(g_mtDone, INFINITE);
        g_mtParTicks++;
    } else mt_run_items(g_mtWorkers);
    QueryPerformanceCounter(&a1);
    const int64_t dt = a1.QuadPart - a0.QuadPart;
    g_mtAT += dt; if (dt > g_mtAMax) g_mtAMax = dt;
    return MTT_MT;
}
// verify (sensor_mt=2): the original applies; its Map calls are compared with phase A's result.
static void mt_verify(const MtItem& it, const MtArena& a, uint64_t s, uint64_t b, uint64_t c, uint64_t d) {
    const uint64_t map = it.obj + 0x50;
    const MtEntry* v = a.ent.data() + it.entBegin;
    g_mtPred.clear();
    uint64_t predRem = 0;
    if (it.res == MT_CHANGED) {
        uint32_t present = 0;
        for (uint32_t i = 0; i < it.entN; i++) { if (g_qcE.contains(map, &v[i].id)) present++; else g_mtPred.push_back(i); }
        predRem = (*(uint64_t*)(it.obj + 0xB8) & 0xFFFFFFFFull) - present;
    }
    g_mtCalls.adds.clear(); g_mtCalls.rems.clear();
    t_mtRec = &g_mtCalls;
    g_suOrig(s, b, c, d);
    t_mtRec = nullptr;
    g_mtVerified++;
    bool bad = false;
    if (it.res == MT_NOCHANGE) {
        if (!g_mtCalls.adds.empty() || !g_mtCalls.rems.empty()) { g_mtMisNo++; bad = true; }
    } else {
        bool addOk = g_mtCalls.adds.size() == g_mtPred.size();
        for (size_t k = 0; addOk && k < g_mtPred.size(); k++) {
            const MtCall& x = g_mtCalls.adds[k]; const MtEntry& e = v[g_mtPred[k]];
            addOk = x.map == map && x.key == e.id && x.p == e.p && x.c == e.c;
        }
        if (!addOk) { g_mtMisAdd++; bad = true; }
        g_mtPassSet.reset();
        for (uint32_t i = 0; i < it.entN; i++) g_mtPassSet.insert(v[i].id);
        g_mtRemSet.reset();
        bool remOk = (uint64_t)g_mtCalls.rems.size() == predRem;
        for (const MtCall& x : g_mtCalls.rems) if (x.map != map || g_mtPassSet.contains(x.key) || !g_mtRemSet.insert(x.key)) remOk = false;
        if (!remOk) { g_mtMisRem++; bad = true; }
        if (!mt_same_as_map(g_qcE, it.obj, v, it.entN)) { g_mtMisPost++; bad = true; }
        g_mtAdds += g_mtCalls.adds.size(); g_mtRems += g_mtCalls.rems.size();
    }
    if (bad && g_mtMisLogged < 20) {
        g_mtMisLogged++;
        logf("sensor mt verify MISMATCH: sensor %p, phase A said %s (%u passing, %zu adds / %llu removes predicted); the original made %zu adds / %zu removes",
             (void*)s, it.res == MT_NOCHANGE ? (it.viaIncr ? "no change (sensor_incr)" : "no change (scan)") : "changed", it.entN, g_mtPred.size(),
             (unsigned long long)predRem, g_mtCalls.adds.size(), g_mtCalls.rems.size());
    }
}
// phase B for one sensor (hk_sensor_update, server thread). true = handled here; false = the serial path runs.
static bool mt_update(uint64_t s, uint64_t b, uint64_t c, uint64_t d) {
    if (g_mtSticky) { g_mtSerial[g_mtStickyWhy]++; return false; }
    if (g_mtPos >= g_mtN || (*g_mtItems)[g_mtPos].s != s) { g_mtSticky = true; g_mtStickyWhy = MTS_ORDER; g_mtSerial[MTS_ORDER]++; return false; }
    MtItem& it = (*g_mtItems)[g_mtPos++];
    if (it.serial) { g_mtSerial[it.serial]++; return false; }
    if (!mt_world_same()) { g_mtSticky = true; g_mtStickyWhy = MTS_EPOCH; g_mtSerial[MTS_EPOCH]++; return false; }
    if (it.res == MT_TOOBIG) { g_mtSerial[MTS_TOOBIG]++; return false; }
    if (it.res != MT_NOCHANGE && it.res != MT_CHANGED) { g_mtSerial[MTS_FAULT]++; return false; }
    const uint64_t ctl = *(uint64_t*)(s + 0x70);
    if (*(uint64_t*)(s + 0x68) != it.obj || !ctl || *(volatile LONG*)(ctl + 8) == 0) { g_mtSerial[MTS_GONE]++; return false; }
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    g_mtItemsMt++;
    if (it.worker != (uint8_t)g_mtWorkers) g_mtByWorkers++;
    if (!it.viaIncr) { g_mtScans++; g_mtPassSum += it.pass; }
    if (it.incrChanged && it.res == MT_NOCHANGE) g_mtIncrScanSame++;
    if (it.incr) { g_mtIncrEligible++; g_mtRetested += it.retested; }   // (the sensor nochange / incr lines count serial updates only)
    if (it.why) g_mtIncrNot[it.why < 5 ? it.why : 0]++;
    QcRec* r = nullptr;                                   // re-found: a serial sensor's qc_rec may have dropped records
    { auto f = g_qcRecs->find(s); if (f != g_qcRecs->end()) r = &f->second; }
    if (r) { r->ids.clear(); r->overflow = false; }       // notifications taken (new ones count for the next update)
    const MtArena& a = g_mtArenas[it.worker];
    if (g_mtMode >= 2) mt_verify(it, a, s, b, c, d);
    else {
        const uint64_t perf = g_qcSimPerf(g_qcSimGet());
        const LONG prev = InterlockedExchange((volatile LONG*)(perf + 0x50), 2);   // as the engine's prologue
        *(volatile uint8_t*)(s + 0xF8) = 0;
        if (it.res == MT_CHANGED) {
            const MtEntry* v = a.ent.data() + it.entBegin;
            uint32_t ad = 0, rm = 0;
            if (!mt_apply(g_mtA, s, v, it.entN, g_mtPassSet, g_mtRem, &ad, &rm)) g_mtNoSensor++;
            else if (!mt_same_as_map(g_qcE, it.obj, v, it.entN)) g_mtPostBad++;   // self-check: Map == the passing ids
            t_scAdds += ad; t_scRems += rm; g_mtAdds += ad; g_mtRems += rm;
        }
        InterlockedExchange((volatile LONG*)(perf + 0x50), prev);
    }
    if (it.res == MT_NOCHANGE) { g_mtNoChange++; if (it.viaIncr) g_mtViaIncr++; }
    else g_mtChanged++;
    if (r) {
        qc_validate(*r, s);
        r->multi.assign(a.multi.begin() + it.multiBegin, a.multi.begin() + it.multiBegin + it.multiN);
        r->multiKnown = g_icOn;
    } else g_mtNoRec++;
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1); g_mtBT += q1.QuadPart - q0.QuadPart;
    return true;
}
struct MtActiveGuard { ~MtActiveGuard() { g_mtActive = false; } };   // also when an exception leaves the loop
static uint64_t hk_sensor_loop(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (!g_mtOn || g_mtActive || !sp_on_server()) return g_slOrig(a, b, c, d);
    g_mtWorld0 = g_mtWorld; g_mtQcDrop0 = g_qcDropAll; g_mtIcDrop0 = g_icDropAll;   // before prep: off-thread drops during it count
    LARGE_INTEGER q0, q1, q2; QueryPerformanceCounter(&q0);
    const int why = mt_prepare(a);
    QueryPerformanceCounter(&q1);
    g_mtTicks[why]++;
    if (why != MTT_MT) return g_slOrig(a, b, c, d);
    g_mtPrepT += q1.QuadPart - q0.QuadPart;
    g_mtPos = 0; g_mtSticky = false;
    uint64_t r;
    {
        MtActiveGuard guard;
        g_mtActive = true;
        r = g_slOrig(a, b, c, d);
    }
    QueryPerformanceCounter(&q2);
    g_mtLoopT += q2.QuadPart - q1.QuadPart;
    if (g_mtPos != g_mtN) g_mtShort++;
    return r;
}
static void mt_log(double qms) {
    if (!g_mtOn) return;
    const uint64_t tt = g_mtTicks[MTT_MT] ? g_mtTicks[MTT_MT] : 1;
    char tk[512]; size_t k = 0; tk[0] = 0;
    for (int i = 1; i < MTT_N; i++) k += (size_t)sprintf_s(tk + k, sizeof(tk) - k, "%s%s %llu", i > 1 ? ", " : "", kMttNames[i], (unsigned long long)g_mtTicks[i]);
    char si[768]; size_t m = 0; si[0] = 0;
    for (int i = 1; i < MTS_N; i++) m += (size_t)sprintf_s(si + m, sizeof(si) - m, "%s%s %llu", i > 1 ? ", " : "", kMtsNames[i], (unsigned long long)g_mtSerial[i]);
    logf("sensor mt%s: %d workers, %u buckets; ticks threaded %llu (workers woken %llu), serial: %s; threaded updates %llu (%.1f per tick, %llu done by workers): "
         "no change %llu (%llu by sensor_incr), changed %llu (%llu adds, %llu removes), %.1f passing ids avg per full scan; "
         "sensor_incr eligible %llu (%.1f entries re-tested avg), not: not valid %llu, overflow %llu, Map epoch %llu, moved %llu; serial updates: %s; "
         "per threaded tick: prep + phase A %.3f ms (phase A %.3f, max %.2f), phase B %.3f ms, loop %.3f ms; "
         "post-apply bad %llu, no Sensor at apply %llu, records missing %llu, loop shorter than the list %llu, sensor_incr changed but scan same %llu, phase A faults %ld; "
         "verify %llu compared, %llu mismatches (%llu no-change with calls, %llu adds, %llu removes, %llu end state)",
         g_mtMode >= 2 ? " (verify)" : "", g_mtWorkers, g_mtB, (unsigned long long)g_mtTicks[MTT_MT], (unsigned long long)g_mtParTicks, tk,
         (unsigned long long)g_mtItemsMt, (double)g_mtItemsMt / tt, (unsigned long long)g_mtByWorkers,
         (unsigned long long)g_mtNoChange, (unsigned long long)g_mtViaIncr, (unsigned long long)g_mtChanged, (unsigned long long)g_mtAdds,
         (unsigned long long)g_mtRems, g_mtScans ? (double)g_mtPassSum / (double)g_mtScans : 0.0,
         (unsigned long long)g_mtIncrEligible, g_mtIncrEligible ? (double)g_mtRetested / (double)g_mtIncrEligible : 0.0,
         (unsigned long long)g_mtIncrNot[1], (unsigned long long)g_mtIncrNot[2], (unsigned long long)g_mtIncrNot[3], (unsigned long long)g_mtIncrNot[4], si,
         g_mtPrepT * qms / tt, g_mtAT * qms / tt, g_mtAMax * qms, g_mtBT * qms / tt, g_mtLoopT * qms / tt,
         (unsigned long long)g_mtPostBad, (unsigned long long)g_mtNoSensor, (unsigned long long)g_mtNoRec, (unsigned long long)g_mtShort,
         (unsigned long long)g_mtIncrScanSame, (long)g_mtFault, (unsigned long long)g_mtVerified,
         (unsigned long long)(g_mtMisNo + g_mtMisAdd + g_mtMisRem + g_mtMisPost), (unsigned long long)g_mtMisNo, (unsigned long long)g_mtMisAdd,
         (unsigned long long)g_mtMisRem, (unsigned long long)g_mtMisPost);
}
static void smt_summary(FILE* f, uint64_t gameTicks) {   // summary.txt rows (whole run; written by the snapshot thread)
    if (!g_feat.sensorMt) return;
    const double qms = 1000.0 / (double)g_qpf.QuadPart;
    const double gt = gameTicks ? (double)gameTicks : 1.0;
    uint64_t serialTicks = 0, serialItems = 0;
    for (int i = 1; i < MTT_N; i++) serialTicks += g_mtTicks[i];
    for (int i = 1; i < MTS_N; i++) serialItems += g_mtSerial[i];
    fprintf(f, "sensor_mt\t%d\nsensor_mt_workers\t%d\nsensor_mt_ticks_threaded\t%llu\nsensor_mt_ticks_serial\t%llu\nsensor_mt_updates_threaded\t%llu\n"
               "sensor_mt_updates_serial\t%llu\nsensor_mt_updates_by_workers\t%llu\nsensor_mt_changed\t%llu\nsensor_mt_world_fallbacks\t%llu\n"
               "sensor_mt_prep_phase_a_ms_per_tick\t%.3f\nsensor_mt_phase_b_ms_per_tick\t%.3f\nsensor_mt_loop_ms_per_tick\t%.3f\n"
               "sensor_mt_post_apply_bad\t%llu\nsensor_mt_verify_compared\t%llu\nsensor_mt_verify_mismatches\t%llu\nsensor_mt_phase_a_faults\t%ld\n",
            g_mtOn ? g_mtMode : 0, g_mtWorkers, (unsigned long long)g_mtTicks[MTT_MT], (unsigned long long)serialTicks, (unsigned long long)g_mtItemsMt,
            (unsigned long long)serialItems, (unsigned long long)g_mtByWorkers, (unsigned long long)g_mtChanged, (unsigned long long)g_mtSerial[MTS_EPOCH],
            g_mtPrepT * qms / gt, g_mtBT * qms / gt, g_mtLoopT * qms / gt, (unsigned long long)g_mtPostBad, (unsigned long long)g_mtVerified,
            (unsigned long long)(g_mtMisNo + g_mtMisAdd + g_mtMisRem + g_mtMisPost), (long)g_mtFault);
}
enum { TT_PHYS, TT_LUA, TT_OTHER, TT_N };
static const char* kTtNames[TT_N] = { "physics", "lua", "other" };
struct TfAgg { uint64_t flushes = 0, rounds = 0, maxRounds = 0, modified = 0, destroyed = 0, maxObjs = 0; int64_t ticks = 0, maxTicks = 0, roundTicks = 0; };
static TfAgg g_tf[TT_N];
static int t_tfDepth; static int t_tfType; static uint64_t t_tfRounds;   // server thread only
static uint64_t g_tfNested;
static int tf_type(uint64_t tracer) {
    const uint64_t sim = g_simPtr;
    if (sim && tracer == *(uint64_t*)(sim + 0x12A8)) return TT_PHYS;
    if (sim && tracer == *(uint64_t*)(sim + 0x12B8)) return TT_LUA;
    return TT_OTHER;
}
static uint64_t hk_sensor_update(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (!sp_on_server()) { if (g_qcOn) g_qcOffThread++; return g_suOrig(a, b, c, d); }
    const int cls = g_scOn ? sc_before(a) : -1;
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    uint64_t r = 0;
    if (g_mtActive && mt_update(a, b, c, d)) {}           // sensor_mt phase B: this sensor's phase A result applied
    else if (!(g_qcOn && qc_update(a, b, c, d))) {        // 0x683C50 returns void; r is unused by the caller
        r = g_suOrig(a, b, c, d);
        if (g_qcOn) qc_after_original(a);                 // the Map now holds the engine's result
    }
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    const int64_t dt = q1.QuadPart - q0.QuadPart;
    g_suCalls++; g_suTicks += dt; if (dt > g_suMax) g_suMax = dt;
    if (cls >= 0) sc_after(cls, dt);
    return r;
}
static uint64_t hk_trace_flush(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (!sp_on_server()) return g_fpFlushTap ? g_fpFlushTap(a, b, c, d, _ReturnAddress()) : g_tfOrig(a, b, c, d);
    if (t_tfDepth) { g_tfNested++; return g_tfOrig(a, b, c, d); }   // a flush inside a flush: counted in the outer one
    const int tt = tf_type(a);
    t_tfDepth = 1; t_tfType = tt; t_tfRounds = 0;
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    uint64_t r = g_tfOrig(a, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    t_tfDepth = 0;
    TfAgg& g = g_tf[tt];
    const int64_t dt = q1.QuadPart - q0.QuadPart;
    g.flushes++; g.ticks += dt; if (dt > g.maxTicks) g.maxTicks = dt;
    if (t_tfRounds > g.maxRounds) g.maxRounds = t_tfRounds;
    return r;
}
static uint64_t hk_trace_round(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (!sp_on_server()) return g_fpRoundTap ? g_fpRoundTap(a, b, c, d) : g_trOrig(a, b, c, d);
    if (!t_tfDepth) return g_trOrig(a, b, c, d);
    const uint64_t mod = b ? *(uint64_t*)(b + 0x18) : 0;
    const uint64_t des = c ? (*(uint64_t*)(c + 8) - *(uint64_t*)c) / 4 : 0;
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    uint64_t r = g_trOrig(a, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    TfAgg& g = g_tf[t_tfType];
    g.rounds++; g.modified += mod; g.destroyed += des; g.roundTicks += q1.QuadPart - q0.QuadPart;
    if (mod + des > g.maxObjs) g.maxObjs = mod + des;
    t_tfRounds++;
    return r;
}
struct TmCount { uint32_t rva; uint64_t n; };
// Read on the snapshot thread while the server thread may change the tracker: raw reads under SEH, no C++ objects here.
static uint64_t timer_read_seh(uint64_t trk, uint32_t* vtRvas, uint64_t maxN, uint64_t* active, uint64_t* pending, uint64_t* freeN, uint32_t* now) {
    *active = *pending = *freeN = 0; *now = 0;
    uint64_t got = 0;
    __try {
        *now = *(uint32_t*)trk;
        const uint64_t ib = *(uint64_t*)(trk + 0xA860), ie = *(uint64_t*)(trk + 0xA868);
        const uint64_t nb = *(uint64_t*)(trk + 0xB088), ne = *(uint64_t*)(trk + 0xB090);
        const uint64_t fb = *(uint64_t*)(trk + 0xA038), fe = *(uint64_t*)(trk + 0xA040);
        *active = ie > ib ? (ie - ib) / 4 : 0; *pending = ne > nb ? (ne - nb) / 4 : 0; *freeN = fe > fb ? (fe - fb) / 4 : 0;
        const uint64_t recs = *(uint64_t*)(trk + 0x10);
        const uint64_t lim = *active < maxN ? *active : maxN;
        for (uint64_t i = 0; i < lim; i++) {
            const int idx = *(int*)(ib + i * 4);
            const uint64_t impl = *(uint64_t*)(recs + (uint64_t)idx * 0x50 + 0x38);
            const uint64_t vt = impl ? *(uint64_t*)impl : 0;
            vtRvas[got++] = vt ? (uint32_t)(vt - g_engBase) : 0;
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
    return got;
}
static void timer_census(uint64_t trk, uint64_t* active, uint64_t* pending, uint64_t* freeN, uint32_t* now, TmCount* top, int* ntop) {
    *ntop = 0;
    const uint64_t maxN = 200000;
    std::vector<uint32_t> rv((size_t)maxN);
    const uint64_t got = timer_read_seh(trk, rv.data(), maxN, active, pending, freeN, now);
    std::unordered_map<uint32_t, uint64_t> by;
    for (uint64_t i = 0; i < got; i++) by[rv[(size_t)i]]++;
    std::vector<TmCount> v; for (auto& kv : by) v.push_back({ kv.first, kv.second });
    std::sort(v.begin(), v.end(), [](const TmCount& x, const TmCount& y) { return x.n > y.n; });
    for (size_t i = 0; i < v.size() && i < 8; i++) top[(*ntop)++] = v[i];
}
static bool g_spDiagOn;
static bool g_suTried;
static void su_install(uint8_t* eng) {                    // once: the 0x683C50 hook (phase_diag census + sensor_nochange)
    if (g_suTried) return;
    g_suTried = true;
    install_hook(eng + kSiteSensorUpdate.rva, kSiteSensorUpdate.expect, kSiteSensorUpdate.stolen, (void*)hk_sensor_update, kSiteSensorUpdate.name, (void**)&g_suOrig);
}
static void diag_install(uint8_t* eng) {
    su_install(eng);
    install_hook(eng + kSiteTraceFlush.rva, kSiteTraceFlush.expect, kSiteTraceFlush.stolen, (void*)hk_trace_flush, kSiteTraceFlush.name, (void**)&g_tfOrig);
    install_hook(eng + kSiteTraceRound.rva, kSiteTraceRound.expect, kSiteTraceRound.stolen, (void*)hk_trace_round, kSiteTraceRound.name, (void**)&g_trOrig);
    if (g_suOrig) sc_install(eng);                        // the census classifies inside hk_sensor_update
    g_spDiagOn = true;
}

// ------------------------------------------------------------------------------------------------------------------
// phase_prof: collapsed native stacks of the server thread per phase (sampler thread; the phase comes from g_phaseNow,
// read while the server thread is suspended). Key = frames from the phase function down to the leaf: engine RVAs in hex,
// "L" = Lua VM (lua-5.1.5.dll) frames, "K" = Windows frames; hook frames dropped. "~" first = phase function not within
// the walked frames (deep stack).
// ------------------------------------------------------------------------------------------------------------------
enum { SPP_PHYS, SPP_TRACES, SPP_TIMERS_REAL, SPP_TIMERS_GAME, SPP_N };
static const char* kSppNames[SPP_N] = { "physics", "lua_traces", "timers_real", "timers_game" };
static const uint32_t kSppRoot[SPP_N] = { 0x77C820, 0x76EAC0, 0x793F70, 0x793F70 };
static std::unordered_map<std::string, uint64_t>* g_sppStacks[SPP_N];
static uint64_t g_sppTotal[SPP_N], g_sppDeep[SPP_N];
static void sp_prof_add(LONG ph, const NpFrame* fr, int n) {
    int k;
    switch (ph) { case PH_PHYS: k = SPP_PHYS; break; case PH_TRACES: k = SPP_TRACES; break;
                  case PH_TIMERS_REAL: k = SPP_TIMERS_REAL; break; case PH_TIMERS_GAME: k = SPP_TIMERS_GAME; break; default: return; }
    if (!g_sppStacks[k]) g_sppStacks[k] = new std::unordered_map<std::string, uint64_t>();
    int root = -1;
    for (int i = n - 1; i >= 0; i--) if (fr[i].mod == 0 && fr[i].fn == kSppRoot[k]) { root = i; break; }
    char key[1024]; size_t pos = 0; char last = 0;
    if (root < 0) { root = n - 1; key[pos++] = '~'; key[pos++] = ';'; g_sppDeep[k]++; }
    for (int i = root; i >= 0 && pos < sizeof(key) - 16; i--) {
        const int m = fr[i].mod;
        const char* nm = m >= 0 && m < g_pdN ? g_pdMods[m].name : "other";
        if (m == 0) { pos += (size_t)sprintf_s(key + pos, sizeof(key) - pos, "%X;", fr[i].fn); last = 0; }
        else if (!strcmp(nm, "hook")) continue;
        else {
            const char c = !strcmp(nm, "lua") ? 'L' : 'K';
            if (last != c) { key[pos++] = c; key[pos++] = ';'; last = c; }
        }
    }
    if (pos && key[pos - 1] == ';') pos--;
    key[pos] = 0;
    (*g_sppStacks[k])[key]++;
    g_sppTotal[k]++;
}
static void sp_prof_dump() {
    FILE* f = open_run_file(L"phase_stacks.tsv", L"w");
    if (!f) return;
    fprintf(f, "phase\tsamples\tstack\n");
    for (int k = 0; k < SPP_N; k++) {
        fprintf(f, "#total\t%s\t%llu\tdeep %llu\n", kSppNames[k], (unsigned long long)g_sppTotal[k], (unsigned long long)g_sppDeep[k]);
        if (!g_sppStacks[k]) continue;
        std::vector<std::pair<std::string, uint64_t>> v(g_sppStacks[k]->begin(), g_sppStacks[k]->end());
        std::sort(v.begin(), v.end(), [](const std::pair<std::string, uint64_t>& a, const std::pair<std::string, uint64_t>& b) { return a.second > b.second; });
        for (size_t i = 0; i < v.size() && i < 3000; i++) fprintf(f, "%s\t%llu\t%s\n", kSppNames[k], (unsigned long long)v[i].second, v[i].first.c_str());
    }
    fclose(f);
}

// ------------------------------------------------------------------------------------------------------------------
// phase_diag, Lua side: which Lua callbacks run inside physics / lua_traces / timers, and which AI threads wake up.
//   0x10D6240 luabind pcall(L, nargs, nresults): every C++ -> Lua callback (trace on_changed lambdas, events, ...) goes
//             through it; the callee is at index gettop - nargs. Key = closure+0x20 (Proto* of a Lua function, the C
//             function of a C closure; same offset in the original dll and our build), named once via lua_getinfo(">S").
//             Only the outermost call per phase is timed (nested calls are inside its time).
//   0xF968D0  the std::function a LuaThread::sleep_realtime timer fires (real-time tracker): resumes the AI coroutine
//             (LuaThread +0x40 finished, +0x58 name = tostring(entity), set by ai_component.lua).
//   0xF922A0  LuaThread::sleep_realtime(thread, ?, ms): ai_component.lua:584 sleeps 0 ms whenever an AI loop "thought or
//             aborted without yielding" (spins), :542 sleeps 250 ms while the entity is not in the world.
// ------------------------------------------------------------------------------------------------------------------
static const Site kSiteLuaPcall      = { 0x10D6240, {0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x6C,0x24,0x10,0x48,0x89,0x74,0x24,0x18,0x48}, 5, "luabind pcall" };
static const Site kSiteThreadWake    = { 0xF968D0, {0x40,0x53,0x48,0x83,0xEC,0x20,0x48,0x8B,0xD9,0x48,0x8B,0x49,0x08,0x80,0x79,0x40}, 6, "LuaThread wake (sleep_realtime timer)" };
static const Site kSiteSleepRealtime = { 0xF922A0, {0x48,0x8B,0xC4,0x57,0x41,0x56,0x41,0x57,0x48,0x81,0xEC,0x90,0x00,0x00,0x00,0x48}, 6, "LuaThread::sleep_realtime" };
typedef int (*sp_lua_gettop_t)(lua_State*);
typedef const void* (*sp_lua_topointer_t)(lua_State*, int);
typedef void (*sp_lua_pushvalue_t)(lua_State*, int);
typedef int (*sp_lua_type_t)(lua_State*, int);
static sp_lua_gettop_t g_lcbGettop; static sp_lua_topointer_t g_lcbTopointer; static sp_lua_pushvalue_t g_lcbPushvalue; static sp_lua_type_t g_lcbType;
static gen4_t g_lcbPcallOrig, g_lcbWakeOrig, g_lcbSleepOrig;
struct LcbAgg { std::string name; uint64_t calls = 0, sleeps0 = 0, sleepsN = 0, argsPassed = 0; int64_t ticks = 0, maxTicks = 0;
                int nparams = -1, vararg = -1;                    // Lua functions: Proto numparams / is_vararg (-1 = C / unknown)
                int grid = 0;                                     // grid-trace wrapper: 1 stock filtered_trace.lua, 2 stonehearth_expanded_tracefix
                uint64_t blockChanges = 0, gridUnknown = 0;       // per subscriber row: calls whose grid location changed
                int64_t gcTicks = 0; };                           // job_lua_diag: Lua GC atomic() ticks inside (source-built dll)
static uint64_t g_lcbAllCalls;                                   // every luabind pcall on the server thread (any phase)
static std::unordered_map<uint64_t, LcbAgg>* g_lcb[SPP_N];       // per phase: callee key -> stats
static std::unordered_map<std::string, LcbAgg>* g_lcbThreads;     // AI thread name -> wakes / sleeps
static SRWLOCK g_lcbLock = SRWLOCK_INIT;                         // server thread updates, snapshot thread dumps
static LONG g_lcbIter = -1;                                      // iteration of the open outermost call (a yield can leave it open)
static uint64_t g_lcbNoFn;
static int lcb_slot(LONG ph) {
    switch (ph) { case PH_PHYS: return SPP_PHYS; case PH_TRACES: return SPP_TRACES; case PH_TIMERS_REAL: return SPP_TIMERS_REAL;
                  case PH_TIMERS_GAME: return SPP_TIMERS_GAME; default: return -1; }
}
static void lcb_name(lua_State* L, int idx, uint64_t key, LcbAgg& a) {
    lua_Debug ar; memset(&ar, 0, sizeof(ar));
    g_lcbPushvalue(L, idx);
    char buf[128];
    if (p_lua_getinfo && p_lua_getinfo(L, ">S", &ar)) {
        if (ar.what && ar.what[0] == 'C') {
            const uint64_t eng = key - g_engBase;
            if (key > g_engBase && eng < 0x4000000) sprintf_s(buf, "[C] engine %llX", (unsigned long long)eng);
            else sprintf_s(buf, "[C] %llX", (unsigned long long)key);
        } else {
            sprintf_s(buf, "%s:%d", ar.short_src, ar.linedefined);
            // Proto (lobject.h, same offsets in the original dll and our build): linedefined +96, numparams +113, is_vararg +114;
            // the linedefined check guards the layout
            if (*(const int*)(key + 96) == ar.linedefined) { a.nparams = *(const uint8_t*)(key + 113); a.vararg = *(const uint8_t*)(key + 114); }
        }
    } else sprintf_s(buf, "? %llX", (unsigned long long)key);
    a.name = buf;
    // grid_trace ships twice: the dev mod (mods/stonehearth_expanded_tracefix/stonehearth_expanded_tracefix_server.lua) and the copy baked into
    // stonehearth.smod (stonehearth/stonehearth_expanded/tracefix_server.lua); short_src may be cut to "...<tail>", so match the tail
    if (strstr(buf, "filtered_trace.lua")) a.grid = 1;
    else if (strstr(buf, "tracefix_server.lua")) a.grid = 2;
}
static std::string lcb_thread_name(uint64_t thread) {
    const EngString* s = (const EngString*)(thread + 0x58);
    std::string n = s->size ? es_copy(s) : std::string("(unnamed)");
    std::string g; g.reserve(n.size());                             // group: digit runs -> '#'
    for (size_t i = 0; i < n.size(); i++) { if (isdigit((unsigned char)n[i])) { if (g.empty() || g.back() != '#') g += '#'; } else g += n[i]; }
    return g;
}
// ---- pcall_reuse (lua_cb_core.h): the engine's luabind pcall 0x10D6240 pushes lua_pushcclosure(handler) for every call;
//      the handler pointer lives at engine+0x39629A0 (set once at start-up, 0xC6A8E0). One hook on 0x10D6240 serves both
//      pcall_reuse and the phase_diag census (pcall_inner = the reuse path or the engine's own code).
static const uint32_t kRvaPcallHandler = 0x39629A0;
static LcApi g_lcApi; static bool g_lcApiOk;
static bool g_pcrOn;
static thread_local LcHandlerCache t_pcrCache;
static thread_local LcPcallStats t_pcrStats;
static LcPcallStats* g_pcrServerStats;
static uint64_t pcall_inner(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (g_pcrOn) {
        if (!g_pcrServerStats && sp_on_server()) g_pcrServerStats = &t_pcrStats;
        const lc_CFunction h = *(volatile lc_CFunction*)(g_engBase + kRvaPcallHandler);
        const int r = lc_pcall_reuse(g_lcApi, t_pcrCache, t_pcrStats, h, (lua_State*)a, (int)(uint32_t)b, (int)(uint32_t)c);
        if (r != INT_MIN) return (uint32_t)r;
    }
    return g_lcbPcallOrig(a, b, c, d);
}

// ---- lua_noarg: in the Transform callback proxy 0xFC7910 (trace on_changed lambda 0xFD1040):
//      0xFC7942 rawgeti(fn) ... 0xFC79A7 call 0x4057A -> 0x808960 push(L, Transform by value): operator new(0x50) C++ copy +
//      luabind userdata (finalized later) ... 0xFC79AC mov edx,1 / mov rcx,rdi / mov r8d,edx ; 0xFC79B7 call 0x862B9 ->
//      0x10D6240 pcall(L, 1, 1). The Transform copy is plain data (0x36D0B0 copies 4 qwords), so not pushing it leaves
//      nothing behind. Both call sites are redirected: if the function on top is a Lua function without fixed parameters
//      and not vararg, the push is skipped and the pcall gets nargs 0 (lua_cb_core.h: the same call for the VM).
static const uint32_t kRvaNoargPushCall = 0xFC79A7, kRvaNoargPushThunk = 0x4057A, kRvaNoargPcallCall = 0xFC79B7, kRvaNoargPcallThunk = 0x862B9;
static const uint8_t kNoargCtx[] = { 0xBA,0x01,0x00,0x00,0x00, 0x48,0x8B,0xCF, 0x44,0x8B,0xC2 };   // at 0xFC79AC
static gen4_t g_noargPushThunk, g_noargPcallThunk;
static thread_local int t_noargSkip;
static int g_noargMode; static bool g_noargOn; static volatile bool g_noargPcallPatched;
static volatile LONG g_noargLayoutBad, g_noargChecked;
static uint64_t g_noargCalls, g_noargSkipped, g_noargDry, g_noargLua;
static uint64_t hk_noarg_push(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    lua_State* L = (lua_State*)a;
    t_noargSkip = 0;
    g_noargCalls++;
    if (!g_noargLayoutBad) {
        const uint8_t* p = lc_proto(g_lcApi, L, -1);
        if (p) {
            g_noargLua++;
            if (g_noargChecked < 256) {                   // the struct offsets, checked on the first Lua functions seen
                lua_Debug ar; memset(&ar, 0, sizeof(ar));
                g_lcApi.pushvalue(L, -1);
                const bool ok = p_lua_getinfo && p_lua_getinfo(L, ">S", &ar) && lc_proto_layout_ok(p, ar.linedefined, ar.lastlinedefined);
                InterlockedIncrement(&g_noargChecked);
                if (!ok) { InterlockedExchange(&g_noargLayoutBad, 1); return g_noargPushThunk(a, b, c, d); }
            }
            if (p[kLcProtoNumparams] == 0 && p[kLcProtoVararg] == 0) {
                if (g_noargMode == 1 && g_noargPcallPatched) { t_noargSkip = 1; g_noargSkipped++; return 0; }
                g_noargDry++;
            }
        }
    }
    return g_noargPushThunk(a, b, c, d);
}
static uint64_t hk_noarg_pcall(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (t_noargSkip) { t_noargSkip = 0; b = 0; }          // the argument was not pushed
    return g_noargPcallThunk(a, b, c, d);
}

static bool g_lcbCensus;                                 // phase_diag census on the pcall hook
// ---- job_lua_diag (stonehearth_expanded.cpp t_jobNow / t_jl / jl_begin / jl_end): Lua called by native jobs in the job phase.
//      The outermost such pcall is timed per job type and callee (inclusive; nested pcalls are inside it), and the Lua
//      sampler records inside it. Same calls, same arguments, same order: only clocks and counters around the call.
static std::unordered_map<uint64_t, LcbAgg>* g_jlCb[JB_COUNT];   // per job type: callee key -> stats (under g_lcbLock)
static uint64_t g_jlCalls, g_jlNested;
static uint64_t jl_pcall(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (g_lcbCensus) g_lcbAllCalls++;
    if (t_jl.depth > 0) { t_jl.depth++; g_jlNested++; const uint64_t r = pcall_inner(a, b, c, d); t_jl.depth--; return r; }
    lua_State* L = (lua_State*)a;
    const int job = t_jobNow;
    const int idx = g_lcbGettop(L) - (int)(uint32_t)b;
    uint64_t key = 0;
    if (idx >= 1 && g_lcbType(L, idx) == 6) { const uint8_t* cl = (const uint8_t*)g_lcbTopointer(L, idx); key = cl ? *(const uint64_t*)(cl + 0x20) : 0; }
    AcquireSRWLockExclusive(&g_lcbLock);
    auto& m = *g_jlCb[job];
    if (m.find(key) == m.end()) { LcbAgg& n = m[key]; if (key) lcb_name(L, idx, key, n); else n.name = "(no function value)"; }
    ReleaseSRWLockExclusive(&g_lcbLock);
    struct Open { ~Open() { if (t_jl.depth) { t_jl.depth = 0; g_jlInCall = 0; } } } open;   // reset even if an exception escapes
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    jl_begin(q0.QuadPart);
    const uint64_t r = pcall_inner(a, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    const int64_t gcIn = jl_end(q1.QuadPart);
    const int64_t dt = q1.QuadPart - q0.QuadPart;
    AcquireSRWLockExclusive(&g_lcbLock);
    g_jlCalls++;
    LcbAgg& g = (*g_jlCb[job])[key]; g.calls++; g.argsPassed += (uint32_t)b; g.ticks += dt; if (dt > g.maxTicks) g.maxTicks = dt; g.gcTicks += gcIn;
    ReleaseSRWLockExclusive(&g_lcbLock);
    return r;
}
static uint64_t hk_lcb_pcall(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (g_fpPcallTap && !sp_on_server()) return g_fpPcallTap(a, b, c, d);   // flush_probe.h: client-thread pcalls
    if (g_mtActive && sp_on_server()) g_mtWorld++;        // sensor_mt: Lua inside the physics loop (a synchronous trace)
    if (g_jlOn && t_jobNow >= 0 && g_phaseNow == PH_JOBS && sp_on_server()) return jl_pcall(a, b, c, d);
    if (!g_lcbCensus || !sp_on_server()) return pcall_inner(a, b, c, d);
    g_lcbAllCalls++;
    const int k = lcb_slot(g_phaseNow);
    if (k < 0 || g_lcbIter == g_iterSeq) return pcall_inner(a, b, c, d);   // other phase, or nested in a timed call
    lua_State* L = (lua_State*)a;
    const int idx = g_lcbGettop(L) - (int)(uint32_t)b;
    uint64_t key = 0;
    if (idx >= 1 && g_lcbType(L, idx) == 6) { const uint8_t* cl = (const uint8_t*)g_lcbTopointer(L, idx); key = cl ? *(const uint64_t*)(cl + 0x20) : 0; }
    if (!key) { g_lcbNoFn++; return pcall_inner(a, b, c, d); }
    AcquireSRWLockExclusive(&g_lcbLock);
    auto& m = *g_lcb[k];
    auto it = m.find(key);
    if (it == m.end()) { lcb_name(L, idx, key, m[key]); it = m.find(key); }
    const LcbAgg* wrapper = &it->second;                  // element pointers survive rehashing (iterators do not)
    const int grid = wrapper->grid;
    ReleaseSRWLockExclusive(&g_lcbLock);
    // grid-trace wrapper: count the call under its real subscriber (key = subscriber Proto | 1; no callback set: key | 2)
    LcGridProbe gp; bool gridOn = false;
    if (grid && g_lcApiOk && lc_grid_probe(g_lcApi, L, idx, gp)) {
        gridOn = true;
        const uint64_t sub = gp.subProto ? ((uint64_t)gp.subProto | 1) : (key | 2);
        AcquireSRWLockExclusive(&g_lcbLock);
        if (m.find(sub) == m.end()) {
            LcbAgg& s = m[sub];
            if (gp.subProto && lc_grid_push_sub(g_lcApi, L, idx)) { lcb_name(L, g_lcbGettop(L), (uint64_t)gp.subProto, s); g_lcApi.settop(L, -2); }
            else s.name = wrapper->name + " (no callback set)";
            s.name += grid == 1 ? " [via filtered_trace]" : " [via grid_trace]";
            s.grid = 0;
        }
        ReleaseSRWLockExclusive(&g_lcbLock);
        key = sub;
    }
    g_lcbIter = g_iterSeq;
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    uint64_t r = pcall_inner(a, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    g_lcbIter = -1;
    const int64_t dt = q1.QuadPart - q0.QuadPart;
    const int changed = gridOn ? lc_grid_after(g_lcApi, L, gp) : 0;
    AcquireSRWLockExclusive(&g_lcbLock);
    LcbAgg& g = (*g_lcb[k])[key]; g.calls++; g.argsPassed += (uint32_t)b; g.ticks += dt; if (dt > g.maxTicks) g.maxTicks = dt;
    if (changed > 0) g.blockChanges++; else if (changed < 0) g.gridUnknown++;
    ReleaseSRWLockExclusive(&g_lcbLock);
    return r;
}
static uint64_t hk_lcb_wake(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    const uint64_t thread = *(uint64_t*)(a + 8);
    if (!sp_on_server() || !thread || *(volatile uint8_t*)(thread + 0x40)) return g_lcbWakeOrig(a, b, c, d);
    const std::string n = lcb_thread_name(thread);
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    uint64_t r = g_lcbWakeOrig(a, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    const int64_t dt = q1.QuadPart - q0.QuadPart;
    AcquireSRWLockExclusive(&g_lcbLock);
    LcbAgg& g = (*g_lcbThreads)[n]; g.calls++; g.ticks += dt; if (dt > g.maxTicks) g.maxTicks = dt;
    ReleaseSRWLockExclusive(&g_lcbLock);
    return r;
}
static uint64_t hk_lcb_sleep(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (sp_on_server() && a) {                           // counted before the call: the thread suspends inside it
        const std::string n = lcb_thread_name(a);
        AcquireSRWLockExclusive(&g_lcbLock);
        LcbAgg& g = (*g_lcbThreads)[n]; if ((uint32_t)c == 0) g.sleeps0++; else g.sleepsN++;
        ReleaseSRWLockExclusive(&g_lcbLock);
    }
    return g_lcbSleepOrig(a, b, c, d);
}
static bool g_lcbOn;
static void lcb_install(uint8_t* eng) {
    HMODULE lua = GetModuleHandleW(L"lua-5.1.5.dll");
    if (!lua || !p_lua_getinfo) { logf("REFUSED Lua callback census: lua-5.1.5.dll API missing"); return; }
    g_lcbGettop = (sp_lua_gettop_t)GetProcAddress(lua, "lua_gettop");
    g_lcbTopointer = (sp_lua_topointer_t)GetProcAddress(lua, "lua_topointer");
    g_lcbPushvalue = (sp_lua_pushvalue_t)GetProcAddress(lua, "lua_pushvalue");
    g_lcbType = (sp_lua_type_t)GetProcAddress(lua, "lua_type");
    if (!g_lcbGettop || !g_lcbTopointer || !g_lcbPushvalue || !g_lcbType) { logf("REFUSED Lua callback census: exports missing"); return; }
    for (int k = 0; k < SPP_N; k++) g_lcb[k] = new std::unordered_map<uint64_t, LcbAgg>();
    g_lcbThreads = new std::unordered_map<std::string, LcbAgg>();
    g_lcbCensus = g_lcbPcallOrig != nullptr;             // the pcall hook itself comes from pcall_install
    install_hook(eng + kSiteThreadWake.rva, kSiteThreadWake.expect, kSiteThreadWake.stolen, (void*)hk_lcb_wake, kSiteThreadWake.name, (void**)&g_lcbWakeOrig);
    install_hook(eng + kSiteSleepRealtime.rva, kSiteSleepRealtime.expect, kSiteSleepRealtime.stolen, (void*)hk_lcb_sleep, kSiteSleepRealtime.name, (void**)&g_lcbSleepOrig);
    g_lcbOn = g_lcbCensus || g_lcbWakeOrig || g_lcbSleepOrig;
}
// One hook on 0x10D6240 for phase_diag (census) and pcall_reuse; then lua_noarg's two call-site patches.
static void pcall_install(uint8_t* eng) {
    HMODULE lua = GetModuleHandleW(L"lua-5.1.5.dll");
    g_lcApiOk = g_lcApi.load(lua);
    if (!g_lcApiOk) { logf("REFUSED pcall hook / lua_noarg: lua-5.1.5.dll exports missing"); return; }
    if (g_feat.phaseDiag || g_feat.pcallReuse || g_feat.jobLuaDiag || g_feat.sensorMt || g_feat.flushProbe)   // sensor_mt: its world epoch
        install_hook(eng + kSiteLuaPcall.rva, kSiteLuaPcall.expect, kSiteLuaPcall.stolen, (void*)hk_lcb_pcall, kSiteLuaPcall.name, (void**)&g_lcbPcallOrig);
    if (g_feat.pcallReuse) {
        const bool handlerOk = *(uint64_t*)(eng + kRvaPcallHandler) == 0 || *(uint64_t*)(eng + kRvaPcallHandler) == (uint64_t)(eng + 0xC6A8E0);
        g_pcrOn = g_lcbPcallOrig && handlerOk;
        logf("pcall_reuse (0x10D6240: one error-handler closure per Lua state): %s", g_pcrOn ? "ON" : (handlerOk ? "OFF (hook failed)" : "OFF (unexpected handler)"));
    }
    if (g_feat.luaNoarg) {
        g_noargMode = g_feat.luaNoarg;
        g_noargPushThunk = (gen4_t)(eng + kRvaNoargPushThunk);
        g_noargPcallThunk = (gen4_t)(eng + kRvaNoargPcallThunk);
        if (memcmp(eng + kRvaNoargPushCall + 5, kNoargCtx, sizeof(kNoargCtx)) != 0) logf("REFUSED lua_noarg: call site context differs");
        else {   // the pcall site first: alone it changes nothing (t_noargSkip is only set by the push detour)
            g_noargPcallPatched = patch_call(eng + kRvaNoargPcallCall, eng + kRvaNoargPcallThunk, (void*)hk_noarg_pcall, "lua_noarg: callback pcall");
            g_noargOn = g_noargPcallPatched && patch_call(eng + kRvaNoargPushCall, eng + kRvaNoargPushThunk, (void*)hk_noarg_push, "lua_noarg: Transform push");
        }
        logf("lua_noarg (Transform callbacks 0xFC7910 without parameters get no argument): %s%s", g_noargOn ? "ON" : "OFF (patch failed)",
             g_noargOn && g_noargMode >= 2 ? " (count only)" : "");
    }
}
static void lcb_dump() {
    FILE* f = open_run_file(L"lua_callbacks.tsv", L"w");
    if (!f) return;
    const double qms = 1000.0 / (double)g_qpf.QuadPart;
    const double ticks = g_phase.gameTicks ? (double)g_phase.gameTicks : 1.0;
    fprintf(f, "kind\tphase\tname\tcalls\tcalls_per_tick\ttotal_ms\tms_per_tick\tavg_us\tmax_ms\tsleeps_0ms\tsleeps_other\targs_per_call\tnparams\tvararg\tblock_changes\n");
    fprintf(f, "#all\tany\tluabind pcalls on the server thread\t%llu\t%.1f\t\t\t\t\t\t\t\t\t\t\n", (unsigned long long)g_lcbAllCalls, g_lcbAllCalls / ticks);
    AcquireSRWLockShared(&g_lcbLock);
    for (int k = 0; k < SPP_N; k++) {
        std::vector<const LcbAgg*> v; for (auto& kv : *g_lcb[k]) v.push_back(&kv.second);
        std::sort(v.begin(), v.end(), [](const LcbAgg* x, const LcbAgg* y) { return x->ticks > y->ticks; });
        for (size_t i = 0; i < v.size() && i < 300; i++) {
            char bc[48] = "";
            if (v[i]->blockChanges || v[i]->gridUnknown || strstr(v[i]->name.c_str(), "[via ")) sprintf_s(bc, "%llu", (unsigned long long)v[i]->blockChanges);
            fprintf(f, "callback\t%s\t%s\t%llu\t%.2f\t%.1f\t%.3f\t%.1f\t%.2f\t\t\t%.2f\t%d\t%d\t%s\n", kSppNames[k], v[i]->name.c_str(), (unsigned long long)v[i]->calls,
                    v[i]->calls / ticks, v[i]->ticks * qms, v[i]->ticks * qms / ticks, v[i]->calls ? v[i]->ticks * qms * 1000.0 / v[i]->calls : 0.0, v[i]->maxTicks * qms,
                    v[i]->calls ? (double)v[i]->argsPassed / v[i]->calls : 0.0, v[i]->nparams, v[i]->vararg, bc);
        }
    }
    std::vector<std::pair<const std::string*, const LcbAgg*>> t; for (auto& kv : *g_lcbThreads) t.push_back({ &kv.first, &kv.second });
    std::sort(t.begin(), t.end(), [](const std::pair<const std::string*, const LcbAgg*>& x, const std::pair<const std::string*, const LcbAgg*>& y) { return x.second->ticks > y.second->ticks; });
    for (size_t i = 0; i < t.size() && i < 300; i++)
        fprintf(f, "ai_thread\ttimers_real\t%s\t%llu\t%.2f\t%.1f\t%.3f\t%.1f\t%.2f\t%llu\t%llu\t\t\t\t\n", t[i].first->c_str(), (unsigned long long)t[i].second->calls,
                t[i].second->calls / ticks, t[i].second->ticks * qms, t[i].second->ticks * qms / ticks,
                t[i].second->calls ? t[i].second->ticks * qms * 1000.0 / t[i].second->calls : 0.0, t[i].second->maxTicks * qms,
                (unsigned long long)t[i].second->sleeps0, (unsigned long long)t[i].second->sleepsN);
    ReleaseSRWLockShared(&g_lcbLock);
    fclose(f);
}

// ---- job_lua_diag install + dump (job_lua_callbacks.tsv, every minute; the sampler files come with write_snapshot)
static uint64_t jl_gc_ticks() {                            // server-thread Lua GC atomic() ticks so far, all states
    const SrcGcStats* s = g_srcGcStats ? g_srcGcStats() : nullptr;   // (null with the original dll: no GC split)
    if (!s) return 0;
    uint64_t sum = 0;
    for (int i = 0; i < 16; i++) {                         // g / tid / closed / n / ticks lead every slot version
        const SrcGcSlot* z = src_gc_slot(s, i);            // (stonehearth_expanded.cpp: the slot layout of the dll's version)
        if (z->g && !z->closed && z->tid == g_serverTid) sum += z->ticks;
    }
    return sum;
}
static void jl_install() {
    HMODULE lua = GetModuleHandleW(L"lua-5.1.5.dll");
    if (lua && !g_lcbGettop) {
        g_lcbGettop = (sp_lua_gettop_t)GetProcAddress(lua, "lua_gettop");
        g_lcbTopointer = (sp_lua_topointer_t)GetProcAddress(lua, "lua_topointer");
        g_lcbPushvalue = (sp_lua_pushvalue_t)GetProcAddress(lua, "lua_pushvalue");
        g_lcbType = (sp_lua_type_t)GetProcAddress(lua, "lua_type");
    }
    const bool api = g_lcbGettop && g_lcbTopointer && g_lcbPushvalue && g_lcbType && p_lua_getinfo;
    if (api) for (int j = 0; j < JB_COUNT; j++) g_jlCb[j] = new std::unordered_map<uint64_t, LcbAgg>();
    g_jlOn = api && g_lcbPcallOrig != nullptr && g_feat.jobs;   // t_jobNow comes from the job hooks
    g_jlGcRead = jl_gc_ticks;                              // reads g_srcGcStats at call time (set later in init)
    logf("job-phase Lua diagnostics (job_lua_diag: luabind pcalls made inside job Work in the job phase, per job type and callee -> "
         "job_lua_callbacks.tsv; Lua sampler inside them -> lua_stacks_jobs.tsv / lua_funcs_jobs.tsv; GC atomic() split with the "
         "source-built lua dll): %s%s%s",
         g_jlOn ? "ON" : "OFF", g_jlOn && g_feat.jobLuaDiag >= 2 ? " (mode 2: a sample at every count-hook event)" : "", !api ? " (Lua API missing)" : !g_lcbPcallOrig ? " (pcall hook failed)" : !g_feat.jobs ? " (needs jobs=1)" :
         !g_feat.sampler ? " (sampler=0: callee times only)" : "");
}
static void jl_dump() {
    FILE* f = open_run_file(L"job_lua_callbacks.tsv", L"w");
    if (!f) return;
    const double qms = 1000.0 / (double)g_qpf.QuadPart;
    const double ticks = g_phase.gameTicks ? (double)g_phase.gameTicks : 1.0;
    int64_t jobExcl[JB_COUNT];
    AcquireSRWLockShared(&g_statLock);
    for (int j = 0; j < JB_COUNT; j++) jobExcl[j] = g_jobs[j].excl[0];
    ReleaseSRWLockShared(&g_statLock);
    fprintf(f, "kind\tjob\tname\tcalls\tcalls_per_tick\ttotal_ms\tms_per_tick\tavg_us\tmax_ms\targs_per_call\tgc_atomic_ms\tgc_atomic_ms_per_tick\n");
    AcquireSRWLockShared(&g_lcbLock);
    fprintf(f, "#all\tany\touter job-phase pcalls %llu, nested %llu; GC split %s\t%llu\t%.1f\t\t\t\t\t\t\t\n", (unsigned long long)g_jlCalls,
            (unsigned long long)g_jlNested, g_srcGcStats ? "on (source-built lua dll)" : "off (original lua dll)", (unsigned long long)g_jlCalls, g_jlCalls / ticks);
    for (int j = 0; j < JB_COUNT; j++) {
        if (!g_jlCb[j] || g_jlCb[j]->empty()) continue;
        uint64_t n = 0; int64_t tk = 0, gk = 0;
        for (auto& kv : *g_jlCb[j]) { n += kv.second.calls; tk += kv.second.ticks; gk += kv.second.gcTicks; }
        // the job's exclusive job-phase time includes this Lua (it runs inside Work); the GC atomic() time is inside the Lua time
        fprintf(f, "#total\t%s\tLua %.3f ms/tick of the job's %.3f ms/tick (%.1f %%), of it GC atomic() %.3f\t%llu\t%.2f\t%.1f\t%.3f\t\t\t\t%.1f\t%.3f\n",
                jl_job_name(j), tk * qms / ticks, jobExcl[j] * qms / ticks, jobExcl[j] > 0 ? 100.0 * tk / jobExcl[j] : 0.0, gk * qms / ticks,
                (unsigned long long)n, n / ticks, tk * qms, tk * qms / ticks, gk * qms, gk * qms / ticks);
        std::vector<const LcbAgg*> v; for (auto& kv : *g_jlCb[j]) v.push_back(&kv.second);
        std::sort(v.begin(), v.end(), [](const LcbAgg* x, const LcbAgg* y) { return x->ticks > y->ticks; });
        for (size_t i = 0; i < v.size() && i < 200; i++)
            fprintf(f, "callback\t%s\t%s\t%llu\t%.2f\t%.1f\t%.3f\t%.1f\t%.2f\t%.2f\t%.1f\t%.3f\n", jl_job_name(j), v[i]->name.c_str(), (unsigned long long)v[i]->calls,
                    v[i]->calls / ticks, v[i]->ticks * qms, v[i]->ticks * qms / ticks, v[i]->calls ? v[i]->ticks * qms * 1000.0 / v[i]->calls : 0.0,
                    v[i]->maxTicks * qms, v[i]->calls ? (double)v[i]->argsPassed / v[i]->calls : 0.0, v[i]->gcTicks * qms, v[i]->gcTicks * qms / ticks);
    }
    ReleaseSRWLockShared(&g_lcbLock);
    fclose(f);
}

// ------------------------------------------------------------------------------------------------------------------
// install + per-minute log
// ------------------------------------------------------------------------------------------------------------------
// sensor_mt install (after pcall_install: the luabind pcall hook moves its world epoch)
static bool mt_install(uint8_t* eng) {
    g_mtMode = g_feat.sensorMt;
    if (!g_qcOn) { logf("REFUSED sensor_mt: needs sensor_nochange (its tile caches and records)"); return false; }
    if (!g_lcbPcallOrig) { logf("REFUSED sensor_mt: no luabind pcall hook (0x10D6240): a synchronous Lua trace in phase B would go unseen"); return false; }
    for (const MtThunk& t : kMtThunks) {
        const uint8_t* p = eng + t.thunk;
        if (p[0] != 0xE9 || p + 5 + *(const int32_t*)(p + 1) != eng + t.target) { logf("REFUSED sensor_mt: %X is not a jump to %s (%X)", t.thunk, t.name, t.target); return false; }
    }
    g_mtB = mt_bucket_count((const uint32_t*)(eng + kRvaMtPrimes));
    if (g_mtB < 1 || g_mtB > 100000) { logf("REFUSED sensor_mt: unexpected prime table (bucket count %u)", g_mtB); return false; }
    if (!g_icMapLoadOrig)                                  // contents Map loads / clears move the world epoch (sensor_incr installs them too)
        install_hook(eng + kSiteMapLoad.rva, kSiteMapLoad.expect, kSiteMapLoad.stolen, (void*)hk_ic_map_load, kSiteMapLoad.name, (void**)&g_icMapLoadOrig);
    if (!g_icMapClearOrig)
        install_hook(eng + kSiteMapClear.rva, kSiteMapClear.expect, kSiteMapClear.stolen, (void*)hk_ic_map_clear, kSiteMapClear.name, (void**)&g_icMapClearOrig);
    if (!g_icMapLoadOrig || !g_icMapClearOrig) { logf("REFUSED sensor_mt: the Map load / clear hooks failed"); return false; }
    if (g_mtMode >= 2) { su_changes_install(eng); if (!g_scChangesOn) { logf("REFUSED sensor_mt verify: Map call sites differ"); return false; } }
    const int phys = physical_cores_allowed(nullptr);
    int w = phys - 2;
    if (w > 3) w = 3;
    if (w < 1) { logf("REFUSED sensor_mt: %d physical cores allowed (needs 3: two stay with the render and UI threads)", phys); return false; }
    g_mtE = g_qcE;
    g_mtE.recCount = g_icOn ? ic_record_count_raw : nullptr;
    g_mtA.sensorLock = (void* (*)(void*, QcSp*))(eng + kRvaMtSensorLock);
    g_mtA.release = sph_release;
    g_mtA.contains = g_qcE.contains;
    g_mtA.mapAdd = (void (*)(uint64_t, const int*, const void*))(eng + kMtThunks[0].thunk);
    g_mtA.mapRemove = (void (*)(uint64_t, uint64_t))(eng + kMtThunks[1].thunk);
    g_mtA.itBegin = (void (*)(uint64_t, void*))(eng + kMtThunks[2].thunk);
    g_mtA.itEnd = (void (*)(uint64_t, void*))(eng + kMtThunks[3].thunk);
    g_mtA.itNeq = (bool (*)(const void*, const void*))(eng + kMtThunks[4].thunk);
    g_mtA.itDeref = (void (*)(const void*, void*))(eng + kMtThunks[5].thunk);
    g_mtA.itNext = (void (*)(void*))(eng + kMtThunks[6].thunk);
    g_mtA.weakAdd = mt_weak_add;
    g_mtA.weakRelease = mt_weak_release;
    g_mtItems = new (std::nothrow) std::vector<MtItem>();
    g_mtList = new (std::nothrow) std::vector<uint64_t>();
    g_mtTodo = new (std::nothrow) std::vector<uint32_t>();
    g_mtObjs = new (std::nothrow) std::vector<std::pair<uint64_t, uint32_t>>();
    if (!g_mtItems || !g_mtList || !g_mtTodo || !g_mtObjs) return false;
    g_mtItems->reserve(2048); g_mtList->reserve(2048); g_mtTodo->reserve(2048); g_mtObjs->reserve(2048);
    g_mtDone = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    if (!g_mtDone) return false;
    for (int i = 0; i < w; i++) {
        g_mtStart[i] = CreateEventW(nullptr, FALSE, FALSE, nullptr);
        HANDLE h = g_mtStart[i] ? CreateThread(nullptr, 256 * 1024, mt_worker, (LPVOID)(intptr_t)i, 0, nullptr) : nullptr;
        if (!h) { w = i; break; }
        SetThreadPriority(h, THREAD_PRIORITY_ABOVE_NORMAL);   // the server thread waits for them
        CloseHandle(h);
    }
    if (w < 1) { logf("REFUSED sensor_mt: no worker thread"); return false; }
    g_mtWorkers = w;
    install_hook(eng + kSiteSensorLoop.rva, kSiteSensorLoop.expect, kSiteSensorLoop.stolen, (void*)hk_sensor_loop, kSiteSensorLoop.name, (void**)&g_slOrig);
    g_mtOn = g_slOrig != nullptr;
    logf("sensor_mt: physical cores allowed %d -> %d worker thread(s), local map buckets %u", phys, w, g_mtB);
    return g_mtOn;
}
static void sp_install(uint8_t* eng) {
    g_sdMode = g_feat.sensorDedup; g_stMode = g_feat.sensorTileSkip;
    if (g_feat.sensorDedup) {
        sd_install(eng);
        logf("sensor contents de-dup (0x683C50 loop 0x684060, hash set instead of linear search): %s%s", g_sdOn ? "ON" : "OFF (patch failed)",
             g_sdOn && g_sdMode >= 2 ? " + verify every test" : "");
    }
    if (g_feat.sensorTileSkip) {
        st_install(eng);
        logf("sensor tile walk skip (0x683330, same tile cube + no new nav tile): %s%s", g_stOn ? "ON" : "OFF (hook failed)",
             g_stOn && g_stMode >= 2 ? " + verify (original runs, its erase/insert calls counted)" : "");
    }
    if (g_feat.sensorNochange) {
        su_install(eng);
        if (g_suOrig) qc_install(eng); else logf("REFUSED sensor_nochange: the 0x683C50 hook failed");
        if (g_feat.sensorIncr) ic_install(eng);
        logf("sensor contents no-change skip (0x683C50: re-scan over cached tiles, skip when the contents Map is unchanged): %s%s",
             g_qcOn ? "ON" : "OFF", g_qcOn && g_qcMode >= 2 ? " + verify (the original always runs, compared)" : "");
        if (g_feat.sensorIncr)
            logf("sensor contents incremental check (re-test only notified tiles / entities of sensors that did not move): %s%s", g_icOn ? "ON" : "OFF",
                 g_icOn && g_icMode >= 2 ? " + verify (every no-change answer checked by the full re-scan)" : "");
    }
    if (g_feat.phaseDiag || g_feat.pcallReuse || g_feat.luaNoarg || g_feat.jobLuaDiag || g_feat.sensorMt || g_feat.flushProbe) pcall_install(eng);   // before lcb_install (shared pcall hook)
    if (g_feat.sensorMt) {
        const bool mtOk = mt_install(eng);
        logf("sensor contents threaded scans (0x662030: scans + decisions on %d worker thread(s), Map changes in list order on the server thread): %s%s",
             g_mtWorkers, mtOk ? "ON" : "OFF", mtOk && g_mtMode >= 2 ? " + verify (the original applies, compared)" : "");
    }
    g_iterGcRead = jl_gc_ticks;                            // item 17: atomic() per loop iteration (0 with the original dll)
    if (g_feat.jobLuaDiag) jl_install();
    if (g_feat.phaseDiag) {
        diag_install(eng);
        lcb_install(eng);
        logf("server phase diagnostics (sensor updates, trace flush rounds, timer census, Lua callbacks + AI thread wakes -> lua_callbacks.tsv): %s; sensor dirty census: %s",
             g_suOrig && g_tfOrig && g_trOrig && g_lcbPcallOrig && g_lcbWakeOrig && g_lcbSleepOrig ? "ON" : "partly (hook failed)",
             g_scOn ? (g_scChangesOn ? "ON" : "ON without adds / removes") : "OFF (hook failed)");
    }
    if (g_feat.flushProbe && !g_feat.phaseDiag) {          // flush_probe.h: the flush / round hooks alone (their server branches count nothing)
        install_hook(eng + kSiteTraceFlush.rva, kSiteTraceFlush.expect, kSiteTraceFlush.stolen, (void*)hk_trace_flush, kSiteTraceFlush.name, (void**)&g_tfOrig);
        install_hook(eng + kSiteTraceRound.rva, kSiteTraceRound.expect, kSiteTraceRound.stolen, (void*)hk_trace_round, kSiteTraceRound.name, (void**)&g_trOrig);
    }
    if (g_feat.phaseProf) {
        g_spProf = g_feat.nativeProf >= 2;
        logf("phase stack profile (phase_stacks.tsv): %s", g_spProf ? "ON" : "OFF (needs native_prof=2 or 3)");
    }
}
static void sp_log() {
    const double qms = 1000.0 / (double)g_qpf.QuadPart;
    const uint64_t ticks = g_phase.gameTicks ? g_phase.gameTicks : 1;
    if (g_jlOn) jl_dump();                                 // job_lua_diag
    if (g_pcrOn && g_pcrServerStats) {
        const LcPcallStats s = *g_pcrServerStats;
        logf("pcall_reuse (server thread): %llu calls (%.0f per tick), %llu reused, %llu closures created, %llu stale refs, %llu engine fallbacks",
             (unsigned long long)s.calls, (double)s.calls / ticks, (unsigned long long)s.hits, (unsigned long long)s.creates,
             (unsigned long long)s.stale, (unsigned long long)s.fallback);
    }
    if (g_noargOn)
        logf("lua_noarg%s: %llu Transform callbacks (%.1f per tick, all threads), %llu to Lua functions, %llu without parameters %s; layout checks %ld%s",
             g_noargMode >= 2 ? " (count only)" : "", (unsigned long long)g_noargCalls, (double)g_noargCalls / ticks, (unsigned long long)g_noargLua,
             (unsigned long long)(g_noargMode >= 2 ? g_noargDry : g_noargSkipped), g_noargMode >= 2 ? "(would skip)" : "(argument skipped)",
             (long)g_noargChecked, g_noargLayoutBad ? ", LAYOUT MISMATCH -> skipping off" : "");
    if (g_sdOn && g_sdServerStats) {
        const SdStats st = *g_sdServerStats;             // racy copy of the server thread's counters (log only)
        logf("sensor de-dup: %llu updates, %llu tests (%llu seen), linear search would scan %.1f M ids (%.0f per test), max %llu ids per update, set grows %llu; verify %llu compared, %llu mismatches",
             (unsigned long long)st.sessions, (unsigned long long)st.tests, (unsigned long long)st.seen, st.work / 1e6,
             st.tests ? (double)st.work / st.tests : 0.0, (unsigned long long)st.maxN, (unsigned long long)st.grow,
             (unsigned long long)st.verified, (unsigned long long)st.mismatch);
    }
    if (g_stOn)
        logf("sensor tile skip: %llu calls (%.1f per tick), %llu skipped (%.1f us avg), %llu full walks (%.1f us avg); full because: cube changed %llu, no record %llu, new nav tile %llu, other %llu, entity gone %llu; "
             "off-thread %llu, record resets %llu, records %zu, tile epoch %ld; verify %llu compared, %llu mismatches (%llu erases, %llu inserts)",
             (unsigned long long)g_stCalls, (double)g_stCalls / ticks, (unsigned long long)g_stSkips, g_stSkips ? g_stSkipTicks * qms * 1000.0 / g_stSkips : 0.0,
             (unsigned long long)g_stFull, g_stFull ? g_stFullTicks * qms * 1000.0 / g_stFull : 0.0, (unsigned long long)g_stCubeChanged,
             (unsigned long long)g_stNoRec, (unsigned long long)g_stEpochMiss, (unsigned long long)g_stOtherMiss, (unsigned long long)g_stDead,
             (unsigned long long)g_stOffThread, (unsigned long long)g_stRecResets, g_stRecs ? g_stRecs->size() : (size_t)0, (long)g_navTileCtors,
             (unsigned long long)g_stVerified, (unsigned long long)g_stMismatch, (unsigned long long)g_stErases, (unsigned long long)g_stInserts);
    qc_log(qms);
    mt_log(qms);
    if (g_spDiagOn) {
        logf("sensor contents updates: %llu (%.1f per tick), %.1f us avg, max %.2f ms, %.2f ms per tick",
             (unsigned long long)g_suCalls, (double)g_suCalls / ticks, g_suCalls ? g_suTicks * qms * 1000.0 / g_suCalls : 0.0, g_suMax * qms, g_suTicks * qms / ticks);
        sc_log(qms);
        for (int t = 0; t < TT_N; t++) {
            const TfAgg& g = g_tf[t];
            if (!g.flushes) continue;
            logf("trace flush [%s]: %llu flushes, %.2f ms per tick (max %.1f ms), rounds %llu (avg %.2f, max %llu), objects modified %llu / destroyed %llu (%.1f per flush, max %llu in a round)",
                 kTtNames[t], (unsigned long long)g.flushes, g.ticks * qms / ticks, g.maxTicks * qms, (unsigned long long)g.rounds,
                 (double)g.rounds / g.flushes, (unsigned long long)g.maxRounds, (unsigned long long)g.modified, (unsigned long long)g.destroyed,
                 (double)(g.modified + g.destroyed) / g.flushes, (unsigned long long)g.maxObjs);
        }
        if (g_tfNested) logf("trace flush: %llu nested flushes", (unsigned long long)g_tfNested);
        if (g_lcbOn) { lcb_dump(); if (g_lcbNoFn) logf("Lua callback census: %llu calls without a function value", (unsigned long long)g_lcbNoFn); }
        if (g_simPtr) {
            uint64_t active, pending, freeN; uint32_t now; TmCount top[8]; int ntop;
            timer_census(g_simPtr + 0x1690, &active, &pending, &freeN, &now, top, &ntop);
            char buf[512]; size_t k = 0; buf[0] = 0;
            for (int i = 0; i < ntop && k < sizeof(buf) - 40; i++)
                k += (size_t)sprintf_s(buf + k, sizeof(buf) - k, "%s%X x%llu", i ? ", " : "", top[i].rva, (unsigned long long)top[i].n);
            logf("real-time timers: %llu active, %llu pending, %llu free slots, now %u; callbacks by std::function vtable: %s",
                 (unsigned long long)active, (unsigned long long)pending, (unsigned long long)freeN, now, k ? buf : "-");
        }
    }
}
