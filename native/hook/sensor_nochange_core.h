// sensor_nochange_core.h - engine-independent core of sensor_nochange (server_phases.h, docs\server_phases.md 6.5),
// shared with the offline test native\test\sensor_nochange_test.cpp (which passes a model of the engine's functions).
//
// Layouts read (engine 0x683C50 / 0x683330, see server_phases.h):
//   SensorTracker s: +0x18 NavGrid, +0x3C sensor cube (Cube<int,3>, 7 ints), +0x68 / +0x70 weak_ptr<Sensor> {ptr, ctrl},
//     +0xD0 / +0xD8 tile-tracker map groups [begin, end) (0x18 B: entries ptr at +0, u8 count at +0x10; entries 0x20 B,
//     SensorTileTracker* at +0x10), +0xF8 queued flag.
//   SensorTileTracker: +0x48 NavGridTile* (set once in its constructor 0x699220).
//   NavGridTile: +0xC8 first tracker list begin, +0xD0 count; 24-B entries {int32 entity id, pad, weak_ptr {ptr, ctrl}}.
//   Sensor object: +0x50 contents Map, +0xB8 its element count (as Sensor::num_contents reads it).
//   MSVC control block: uses at +8, weaks at +0xC.
#pragma once
#include <stdint.h>
#include <string.h>
#include <vector>
#include <algorithm>

struct QcSp { uint64_t p, c; };                            // MSVC shared_ptr {T*, _Ref_count_base*}
struct QcEngine {
    void* (*weakLock)(void* weakSrc, QcSp* out);           // 0x261450 weak_ptr::lock
    bool (*filter)(uint64_t grid, QcSp* sp, void* cube);   // 0x654C90: consumes (releases) *sp
    void* (*cube)(void* out, const void* intCube);         // 0x34EB00 Cube<int,3> -> world cube (52 B)
    bool (*contains)(uint64_t map, const int* key);        // 0x467FA0 Map::contains
    void (*release)(uint64_t ctrl);                        // shared_ptr release (uses - 1, destroy at 0)
    void (*addUse)(uint64_t ctrl);                         // uses + 1 (the engine's lock inc before the filter copy)
    int64_t (*recCount)(uint64_t grid, int id, int kind);  // trackers in the filter's grid+0x1E8 {id, kind} record (sensor_incr), may be null
};

// Open-addressing id set, cleared in O(1) by a generation stamp.
struct QcSet {
    std::vector<int> key; std::vector<uint32_t> gen; uint32_t cur = 0, mask = 0, n = 0;
    void reset() {
        if (key.empty()) { key.assign(1024, 0); gen.assign(1024, 0); mask = 1023; }
        if (++cur == 0) { std::fill(gen.begin(), gen.end(), 0u); cur = 1; }
        n = 0;
    }
    bool contains(int id) const {
        if (key.empty()) return false;
        for (uint32_t i = ((uint32_t)id * 2654435761u) & mask;; i = (i + 1) & mask) {
            if (gen[i] != cur) return false;
            if (key[i] == id) return true;
        }
    }
    bool insert(int id) {                                  // true = not seen before since reset()
        if ((n + 1) * 2 > mask + 1) grow();
        for (uint32_t i = ((uint32_t)id * 2654435761u) & mask;; i = (i + 1) & mask) {
            if (gen[i] != cur) { gen[i] = cur; key[i] = id; n++; return true; }
            if (key[i] == id) return false;
        }
    }
    void grow() {
        std::vector<int> live; live.reserve(n);
        for (size_t i = 0; i < key.size(); i++) if (gen[i] == cur) live.push_back(key[i]);
        const size_t sz = key.size() * 2;
        key.assign(sz, 0); gen.assign(sz, 0); mask = (uint32_t)sz - 1; cur = 1; n = 0;
        for (int id : live) insert(id);
    }
};

// Element count of the tile-tracker map; 0xFFFFFFFF = unexpected layout (same as server_phases.h st_map_size).
static inline uint32_t qc_map_size(uint64_t s) {
    uint64_t g = *(uint64_t*)(s + 0xD0), e = *(uint64_t*)(s + 0xD8);
    if (!g || e < g || e - g > 0x18ull * 65536) return 0xFFFFFFFFu;
    uint32_t n = 0;
    for (; g < e; g += 0x18) n += *(uint8_t*)(g + 0x10);
    return n;
}

// The tile pointers of the map in map order (the engine's iteration order); -1 = unreadable or more than cap.
static int64_t qc_read_tiles(uint64_t s, uint64_t* out, uint64_t cap) {
    uint64_t n = 0;
    __try {
        uint64_t g = *(uint64_t*)(s + 0xD0);
        const uint64_t e = *(uint64_t*)(s + 0xD8);
        if (!g || e < g || e - g > 0x18ull * 65536) return -1;
        for (; g < e; g += 0x18) {
            const uint64_t ent = *(uint64_t*)g;
            const uint32_t k = *(uint8_t*)(g + 0x10);
            if (!k) continue;
            if (!ent || ent == ~0ull) return -1;
            for (uint32_t i = 0; i < k; i++) {
                const uint64_t trk = *(uint64_t*)(ent + i * 0x20ull + 0x10);
                if (!trk || n >= cap) return -1;
                const uint64_t tile = *(uint64_t*)(trk + 0x48);
                if (!tile) return -1;
                out[n++] = tile;
            }
        }
    } __except (1) { return -1; }
    return (int64_t)n;
}

// The engine's scan (0x683C50 up to 0x684A2C) over the given tiles: per first-list entry, de-dup by id BEFORE the
// lock (the first occurrence decides), lock, hand a copy (uses + 1) to the filter, release the lock. -> ids that pass,
// in walk order. multiOut (sensor_incr): ids of locked entries whose filter record does not hold exactly 1 tracker.
struct QcHeld { const QcEngine* e; QcSp sp{}; ~QcHeld() { e->release(sp.c); } };
static void qc_scan(const QcEngine& E, uint64_t s, const uint64_t* tiles, size_t ntiles, QcSet& seen, std::vector<int>& ids,
                    std::vector<int>* multiOut = nullptr) {
    alignas(16) uint8_t cube[64];
    E.cube(cube, (const void*)(s + 0x3C));
    const uint64_t grid = *(uint64_t*)(s + 0x18);
    seen.reset();
    ids.clear();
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
                if (E.filter(grid, &arg, cube)) ids.push_back(id);
            }
        }
    }
}

// Ids (distinct) == the contents Map's keys?
static bool qc_same_as_map(const QcEngine& E, uint64_t sensorObj, const std::vector<int>& ids) {
    const uint64_t n = *(uint64_t*)(sensorObj + 0xB8) & 0xFFFFFFFFull;
    if (n != (uint64_t)ids.size()) return false;
    for (const int id : ids) if (!E.contains(sensorObj + 0x50, &id)) return false;
    return true;
}

// sensor_incr (docs\server_phases.md 6.6): the same walk, but only entries that may have changed since the last
// update are re-tested. Precondition (checked by the caller): after the last update the Map held exactly the engine's
// result, and since then the sensor cube, its tile-tracker map and the Map (outside 0x683C50) are unchanged.
//   pendIds / pendList = the entity ids of the change notifications this sensor's tiles sent since its last update.
//   Every kind carries the entity id: 0x679140 kinds 2 / 4 ({edi, kind, tracker}, edi = the id it looks the tile's
//   tracker list up by), 0x679D30 kinds 8 / 0x20 / 0x80, 0x67D990 kinds 0x10 / 0x40 / 0x100, 0x67C7A0 / 0x67D070 kind 1.
//   The filter (0x654C90 -> 0x64FA00) answers for the LAST tracker of the entry's {entity id, kind} record, so an entity
//   whose record holds 0 or 2+ trackers (now, or at the last update: wasMulti) can change its answer without any
//   notification to this sensor's tiles: re-tested every update. multiOut gets this update's such ids (complete list,
//   also when a change is found).
//   Per first occurrence (same de-dup as the engine): pending or multi -> lock + filter, must equal the Map's
//   membership; otherwise only its liveness can have changed (a plain load of the use count, no lock): dead and in the
//   Map -> changed. Pending ids with no entry left must not be in the Map.
// Returns true = provably no change (the original's diff would be empty). *retested = entries locked + filtered.
static bool qc_incr_same(const QcEngine& E, uint64_t s, uint64_t sensorObj, const uint64_t* tiles, size_t ntiles,
                         const QcSet& pendIds, const int* pendList, size_t npend, const QcSet* wasMulti,
                         QcSet& seen, uint64_t* retested, std::vector<int>* multiOut) {
    alignas(16) uint8_t cube[64];
    E.cube(cube, (const void*)(s + 0x3C));
    const uint64_t grid = *(uint64_t*)(s + 0x18), map = sensorObj + 0x50;
    bool changed = false;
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
            const uint64_t p = *(volatile uint64_t*)(ent + 8), c = *(volatile uint64_t*)(ent + 16);
            const bool alive = p && c && *(volatile int32_t*)(c + 8) != 0;   // lock()'s _Incref_nz + the engine's p != 0 test
            bool multiNow = false;
            if (alive && E.recCount) {
                multiNow = E.recCount(grid, id, *(const int*)(p + 0xC)) != 1;
                if (multiNow && multiOut) multiOut->push_back(id);
            }
            if (changed) continue;                         // only finishing the multi list
            if (pendIds.contains(id) || multiNow || (wasMulti && wasMulti->contains(id))) {
                bool pass = false;
                {
                    QcHeld lk{ &E };
                    E.weakLock((void*)(ent + 8), &lk.sp);
                    if (lk.sp.p) {
                        if (lk.sp.c) E.addUse(lk.sp.c);
                        QcSp arg = lk.sp;
                        pass = E.filter(grid, &arg, cube);
                    }
                }
                (*retested)++;
                if (pass != E.contains(map, &id)) changed = true;
            } else if (!alive && E.contains(map, &id)) changed = true;
        }
    }
    if (changed) return false;
    for (size_t k = 0; k < npend; k++)
        if (!seen.contains(pendList[k]) && E.contains(map, &pendList[k])) return false;
    return true;
}
