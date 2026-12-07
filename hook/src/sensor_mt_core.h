// sensor_mt_core.h - engine-independent core of sensor_mt (server_phases.h, docs\server_phases.md 6.8), shared with the
// offline test hook\test\sensor_mt_test.cpp (which passes models of the engine's functions).
//
// The physics loop 0x662030 calls the contents update 0x683C50 once per dirty sensor, in the dirty list's order. Each
// update = (1) a read-only scan of the sensor's tiles (the same steps as sensor_nochange's qc_scan) into a local hash
// map, (2) the diff against the Sensor's contents Map: adds (dm_map_adding, in the local map's iteration order, each
// after a find), then removes (dm_map_removing, in the Map's iteration order AFTER the adds). sensor_mt does (1) for all
// sensors of a tick on worker threads (phase A), then (2) on the server thread in list order (phase B).
//
// The local map of 0x683C50 (a tr1-style unordered_map<int, weak_ptr<Entity>> on a node pool):
//   bucket count B = 0x2D23A0(lower_bound) of 0x2D24C0(0x41) (the largest table prime <= 0x41) over the engine's 256-entry
//   prime table; max load factor 10000, so it rehashes only past B * 10000 elements (never in practice; refused here
//   long before). Insert (in scan order, ids already distinct) = a new node at the HEAD of bucket (uint64)(int64)id % B.
//   Iteration = buckets 0..B-1, each chain from its head. -> add order = bucket ascending, scan order descending.
// Every node holds a weak_ptr copy of the tile entry's {ptr, ctrl} (weak + 1, released when the map is freed).
#pragma once
#include "sensor_nochange_core.h"

struct MtEntry { int id; uint32_t bucket; uint64_t p, c; };   // a passing entity: the tile entry's weak_ptr {ptr, ctrl}

// 0x2D24C0 (upper_bound - 1) then 0x2D23A0 (lower_bound) on the engine's prime table. 0 = unusable table.
static uint32_t mt_bucket_count(const uint32_t* primes, uint32_t hint = 0x41) {
    const uint32_t* first = primes; int64_t count = 256;
    while (count > 0) {
        const int64_t half = count >> 1;
        if (hint < first[half]) count = half; else { first += half + 1; count -= half + 1; }
    }
    if (first == primes) return 0;                         // the engine would read before the table
    const uint32_t v = first[-1];
    if (v < 2) return 1;                                   // the engine's one-bucket case
    first = primes; count = 256;
    while (count > 0) {
        const int64_t half = count >> 1;
        if (first[half] < v) { first += half + 1; count -= half + 1; } else count = half;
    }
    if (first == primes + 256) return 0;
    return *first;
}
static inline uint32_t mt_bucket_of(int id, uint32_t B) { return (uint32_t)((uint64_t)(int64_t)id % (uint64_t)B); }

// qc_scan with the passing entries' weak_ptr values (read from the tile entry after the filter, as the engine's insert
// does), appended to out.
static void mt_scan_values(const QcEngine& E, uint64_t s, const uint64_t* tiles, size_t ntiles, QcSet& seen,
                           std::vector<MtEntry>& out, std::vector<int>* multiOut) {
    alignas(16) uint8_t cube[64];
    E.cube(cube, (const void*)(s + 0x3C));
    const uint64_t grid = *(uint64_t*)(s + 0x18);
    seen.reset();
    for (size_t t = 0; t < ntiles; t++) {
        const uint64_t tile = tiles[t];
        const uint64_t cnt = *(volatile uint64_t*)(tile + 0xD0);
        if (!cnt) continue;
        const uint64_t e0 = *(volatile uint64_t*)(tile + 0xC8);
        for (uint64_t i = 0; i < cnt; i++) {
            const uint64_t ent = e0 + i * 24;
            const int id = *(const int*)ent;
            if (!seen.insert(id)) continue;
            QcHeld lk{ &E };
            E.weakLock((void*)(ent + 8), &lk.sp);
            if (lk.sp.p) {
                if (multiOut && E.recCount && E.recCount(grid, id, *(const int*)(lk.sp.p + 0xC)) != 1) multiOut->push_back(id);
                if (lk.sp.c) E.addUse(lk.sp.c);
                QcSp arg = lk.sp;                          // consumed by the filter
                if (E.filter(grid, &arg, cube))
                    out.push_back({ id, 0, *(volatile uint64_t*)(ent + 8), *(volatile uint64_t*)(ent + 16) });
            }
        }
    }
}

// The local map's iteration order for v[0..n) (in scan order): counting sort by bucket, each bucket's run newest first.
static void mt_hash_order(MtEntry* v, uint32_t n, uint32_t B, std::vector<MtEntry>& tmp, std::vector<uint32_t>& cnt) {
    if (n < 2) { if (n) v[0].bucket = mt_bucket_of(v[0].id, B); return; }
    cnt.assign((size_t)B + 1, 0);
    for (uint32_t i = 0; i < n; i++) { v[i].bucket = mt_bucket_of(v[i].id, B); cnt[v[i].bucket + 1]++; }
    for (uint32_t b = 0; b < B; b++) cnt[b + 1] += cnt[b];
    tmp.resize(n);
    for (uint32_t i = n; i-- > 0;) tmp[cnt[v[i].bucket]++] = v[i];   // later scan index first within a bucket
    memcpy(v, tmp.data(), (size_t)n * sizeof(MtEntry));
}

// Passing ids (distinct) == the contents Map's keys? (qc_same_as_map over entries)
static bool mt_same_as_map(const QcEngine& E, uint64_t sensorObj, const MtEntry* v, uint32_t n) {
    const uint64_t cnt = *(uint64_t*)(sensorObj + 0xB8) & 0xFFFFFFFFull;
    if (cnt != (uint64_t)n) return false;
    for (uint32_t i = 0; i < n; i++) if (!E.contains(sensorObj + 0x50, &v[i].id)) return false;
    return true;
}

// ---- phase A: one item per call, on any thread -------------------------------------------------------------------
enum : uint8_t { MT_TODO = 0, MT_NOCHANGE = 1, MT_CHANGED = 2, MT_FAILED = 3, MT_TOOBIG = 4 };
struct MtItem {
    // prep (server thread)
    uint64_t s = 0, obj = 0;
    const uint64_t* tiles = nullptr; uint32_t ntiles = 0;  // the sensor_nochange tile cache (read only in phase A)
    const int* pend = nullptr; uint32_t npend = 0;         // sensor_incr: notified ids since the last update
    const int* wasMulti = nullptr; uint32_t nWasMulti = 0; // sensor_incr: last update's multi-tracker ids
    uint8_t incr = 0;                                      // sensor_incr eligible (qc_update's rule)
    uint8_t wantMulti = 0;                                 // sensor_incr on: collect this update's multi list
    uint8_t serial = 0;                                    // != 0: phase B runs the serial path (reason code)
    uint8_t why = 0;                                       // the caller's note (hook: why sensor_incr is not eligible)
    // phase A
    uint8_t res = MT_TODO, viaIncr = 0, incrChanged = 0, worker = 0;
    uint32_t entBegin = 0, entN = 0, multiBegin = 0, multiN = 0, pass = 0, retested = 0;
};
struct MtArena {                                           // per worker; items point into ent / multi by offset
    QcSet seen, pend, was;
    std::vector<MtEntry> ent, tmp;
    std::vector<int> multi;
    std::vector<uint32_t> cnt;
    void clear() { ent.clear(); multi.clear(); }
    uint8_t pad_[64] = {};                                 // keeps the next arena's vector headers off this cache line
};
// sensor_incr's answer first when eligible (provably no change -> NOCHANGE with its multi list); else the full scan:
// Map equal -> NOCHANGE, else CHANGED with the passing entries in the local map's iteration order.
static void mt_compute(const QcEngine& E, uint32_t B, MtItem& it, MtArena& a) {
    const uint32_t mb = (uint32_t)a.multi.size(), eb = (uint32_t)a.ent.size();
    it.entBegin = eb; it.entN = 0; it.multiBegin = mb; it.multiN = 0; it.pass = 0; it.retested = 0; it.viaIncr = 0; it.incrChanged = 0;
    std::vector<int>* mo = it.wantMulti ? &a.multi : nullptr;
    if (it.incr) {
        a.pend.reset();
        for (uint32_t k = 0; k < it.npend; k++) a.pend.insert(it.pend[k]);
        a.was.reset();
        for (uint32_t k = 0; k < it.nWasMulti; k++) a.was.insert(it.wasMulti[k]);
        uint64_t rt = 0;
        const bool same = qc_incr_same(E, it.s, it.obj, it.tiles, it.ntiles, a.pend, it.pend, it.npend, &a.was, a.seen, &rt, mo);
        it.retested = (uint32_t)rt;
        if (same) { it.viaIncr = 1; it.multiN = (uint32_t)a.multi.size() - mb; it.res = MT_NOCHANGE; return; }
        it.incrChanged = 1;
        a.multi.resize(mb);                                // the full scan makes the list again
    }
    mt_scan_values(E, it.s, it.tiles, it.ntiles, a.seen, a.ent, mo);
    it.multiN = (uint32_t)a.multi.size() - mb;
    const uint32_t n = (uint32_t)a.ent.size() - eb;
    it.pass = n;
    if (mt_same_as_map(E, it.obj, a.ent.data() + eb, n)) { a.ent.resize(eb); it.res = MT_NOCHANGE; return; }
    if ((uint64_t)n >= (uint64_t)B * 5000) { a.ent.resize(eb); it.res = MT_TOOBIG; return; }   // the local map could rehash
    mt_hash_order(a.ent.data() + eb, n, B, a.tmp, a.cnt);
    it.entN = n;
    it.res = MT_CHANGED;
}

// ---- phase B: the diff of 0x683C50 for a CHANGED item, server thread ------------------------------------------------
struct MtApplyEngine {
    void* (*sensorLock)(void* weakSrc, QcSp* out);         // 0x687E30 weak_ptr<Sensor>::lock (SensorTracker+0x68)
    void (*release)(uint64_t ctrl);                        // shared_ptr release
    bool (*contains)(uint64_t map, const int* key);        // 0x467FA0 (find != end)
    void (*mapAdd)(uint64_t map, const int* key, const void* weak);   // thunk 0x3F1D9 -> dm_map_adding 0x44B110
    void (*mapRemove)(uint64_t map, uint64_t key);         // thunk 0x18525 -> dm_map_removing 0x4869E0 (key by value)
    void (*itBegin)(uint64_t map, void* it);               // thunk 0x58602 -> 0x4AE0E0
    void (*itEnd)(uint64_t map, void* it);                 // thunk 0x237C7 -> 0x4B1B10
    bool (*itNeq)(const void* a, const void* b);           // thunk 0x7E541 -> 0x4D2BC0
    void (*itDeref)(const void* it, void* out);            // thunk 0x7B29C -> 0x4D7070: {int key; ptr at +8; ctrl at +0x10}, weak + 1
    void (*itNext)(void* it);                              // thunk 0x4CF5F -> 0x4DB550
    void (*weakAdd)(uint64_t ctrl);                        // weak count + 1 (a local map node's copy)
    void (*weakRelease)(uint64_t ctrl);                    // weak count - 1, _Delete_this at 0
};
struct MtDeref { int key; int pad; uint64_t p, c; uint64_t spare[5]; };
// The engine's steps after its scan (0x684A28 on), with the scan's result: lock the Sensor, node copies (weak + 1), for
// each entry in the local map's order "not in the Map -> add", then walk the Map with the engine's own iterator and
// collect the keys not passing, remove them in that order, free the nodes, release the Sensor.
// Returns false = the Sensor could not be locked (the engine then does nothing either). adds / rems = calls made.
static bool mt_apply(const MtApplyEngine& A, uint64_t s, const MtEntry* v, uint32_t n, QcSet& passSet, std::vector<int>& rem,
                     uint32_t* adds, uint32_t* rems) {
    *adds = *rems = 0;
    QcSp sensor{};
    A.sensorLock((void*)(s + 0x68), &sensor);
    if (!sensor.p) { A.release(sensor.c); return false; }
    const uint64_t map = sensor.p + 0x50;
    for (uint32_t i = 0; i < n; i++) if (v[i].c) A.weakAdd(v[i].c);
    for (uint32_t i = 0; i < n; i++) {
        if (A.contains(map, &v[i].id)) continue;
        const QcSp w{ v[i].p, v[i].c };
        A.mapAdd(map, &v[i].id, &w);
        (*adds)++;
    }
    passSet.reset();
    for (uint32_t i = 0; i < n; i++) passSet.insert(v[i].id);
    rem.clear();
    alignas(16) uint8_t it[64] = {}, end[64] = {};
    A.itBegin(map, it);
    A.itEnd(map, end);
    while (A.itNeq(it, end)) {
        MtDeref d{};
        A.itDeref(it, &d);
        if (!passSet.contains(d.key)) rem.push_back(d.key);
        if (d.c) A.weakRelease(d.c);
        A.itNext(it);
    }
    for (const int k : rem) { A.mapRemove(map, (uint64_t)(uint32_t)k); (*rems)++; }
    for (uint32_t i = 0; i < n; i++) if (v[i].c) A.weakRelease(v[i].c);
    A.release(sensor.c);
    return true;
}
