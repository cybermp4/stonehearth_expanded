// sensor_nochange_test.cpp - offline test of sensor_nochange (native\hook\sensor_nochange_core.h).
// Random worlds laid out in memory like the engine's (SensorTracker, tile-tracker map groups, SensorTileTrackers,
// NavGridTiles with sorted first lists of {id, weak_ptr}, MSVC control blocks, a Sensor with its contents Map) and a
// model of the engine's 0x683C50: walk the map (groups -> entries -> tracker -> tile -> list), de-dup by id with a
// linear search BEFORE the lock, lock, copy (uses + 1), filter (consumes the copy), collect; then the diff against the
// Map (adds / removes). Checks:
//   1. qc_read_tiles gives the engine's tile order; bad layouts -> -1.
//   2. qc_scan over those tiles gives exactly the engine's passing ids in the engine's order, including entities whose
//      entries in different tiles point at different trackers (the first occurrence decides, even when it is dead or
//      filtered out) and dead trackers.
//   3. qc_same_as_map is true exactly when the engine's diff is empty (Map = result, Map perturbed by an add, a remove,
//      a swap, a size-only change).
//   4. Every lock / filter copy is released: all use counts are back to their start values after each scan.
//   5. The tile cache stays right while lists, liveness, filter outcomes and the Map change (tiles are read live);
//      only tracker-map changes need the cache dropped (the hook does that; shown here by a stale-cache case).
//   6. QcSet against std::unordered_set (growth, generation wrap).
//   7. sensor_incr (qc_incr_same): after random list inserts / removes, tracker region changes (each with the
//      notifications the engine sends) and tracker deaths (none), its answer equals "the engine's diff is empty".
// Build: cl /nologo /std:c++17 /O2 /EHsc /I ..\hook sensor_nochange_test.cpp
#include <windows.h>
#include <stdio.h>
#include <vector>
#include <set>
#include <map>
#include <unordered_set>
#include <random>
#include "sensor_nochange_core.h"

static std::mt19937_64 g_rng(20261118);
static uint64_t rnd(uint64_t n) { return n ? g_rng() % n : 0; }

// ---- fake memory -------------------------------------------------------------------------------------------------
static std::vector<std::vector<uint8_t>*> g_blocks;
static uint64_t alloc(size_t n) { auto* v = new std::vector<uint8_t>(n + 16, 0); g_blocks.push_back(v); return ((uint64_t)v->data() + 15) & ~15ull; }
static void free_all() { for (auto* v : g_blocks) delete v; g_blocks.clear(); }
template <class T> static T& at(uint64_t a) { return *(T*)a; }

struct Ctrl { uint64_t vt; LONG uses, weaks; };            // MSVC _Ref_count_base: uses at +8, weaks at +0xC
static uint64_t new_ctrl(LONG uses) { uint64_t c = alloc(sizeof(Ctrl)); at<Ctrl>(c).uses = uses; at<Ctrl>(c).weaks = 1; return c; }

// ---- model engine functions --------------------------------------------------------------------------------------
static uint64_t g_grid, g_filterSeed, g_badFilterArg, g_locks, g_filters;
static std::map<uint64_t, std::set<int>> g_maps;           // Map address -> keys
static void* m_weak_lock(void* w, QcSp* out) {
    const uint64_t p = ((uint64_t*)w)[0], c = ((uint64_t*)w)[1];
    g_locks++;
    if (c && at<Ctrl>(c).uses > 0) { at<Ctrl>(c).uses++; out->p = p; out->c = c; } else { out->p = 0; out->c = 0; }
    return out;
}
static void m_release(uint64_t c) { if (c) at<Ctrl>(c).uses--; }
static void m_add_use(uint64_t c) { at<Ctrl>(c).uses++; }
static void* m_cube(void* out, const void* in) { memcpy(out, in, 28); return out; }
static std::map<uint64_t, uint64_t> g_salt;                // per tracker: changes when "its region changes"
static bool filter_outcome(uint64_t trackerP, const int* cube) {
    auto st = g_salt.find(trackerP);
    uint64_t h = trackerP * 0x9E3779B97F4A7C15ull ^ (uint64_t)(uint32_t)cube[0] * 0xC2B2AE3D27D4EB4Full ^ g_filterSeed ^ (st == g_salt.end() ? 0 : st->second);
    h ^= h >> 29; return (h % 5) != 0;
}
// The engine's filter is per {entity id, tracker kind} record (grid+0x1E8): the intersect result of the LAST registered
// tracker of that record (0x64FA00 keeps the last callback result), false when the record is empty.
struct TrkInfo { int id, kind; };
static std::map<uint64_t, TrkInfo> g_trk;                   // tracker object -> entity id, kind (kind also at p+0xC)
static std::map<std::pair<int, int>, std::vector<uint64_t>> g_rec;   // {id, kind} -> registered trackers in table order
static bool filter_entry(uint64_t trackerP, const int* cube) {
    const TrkInfo& ti = g_trk[trackerP];
    const auto& R = g_rec[{ ti.id, ti.kind }];
    return !R.empty() && filter_outcome(R.back(), cube);
}
static int64_t m_rec_count(uint64_t grid, int id, int kind) {
    if (grid != g_grid) g_badFilterArg++;
    auto it = g_rec.find({ id, kind });
    return it == g_rec.end() ? 0 : (int64_t)it->second.size();
}
static bool m_filter(uint64_t grid, QcSp* sp, void* cube) {
    g_filters++;
    if (grid != g_grid || !sp->p) g_badFilterArg++;
    const bool r = filter_entry(sp->p, (const int*)cube);
    m_release(sp->c);                                      // the engine's 0x654C90 releases its argument
    return r;
}
static bool m_contains(uint64_t map, const int* key) { auto it = g_maps.find(map); return it != g_maps.end() && it->second.count(*key) != 0; }
static const QcEngine kE = { m_weak_lock, m_filter, m_cube, m_contains, m_release, m_add_use, m_rec_count };

// ---- world ---------------------------------------------------------------------------------------------------------
struct Tracker { uint64_t p, c; };                         // a collision tracker: object address + control block
struct Entity { int id; std::vector<Tracker> trackers; };
struct World {
    std::vector<Entity> ents;
    std::vector<uint64_t> tiles;                           // NavGridTile objects
    std::vector<std::vector<std::pair<int, Tracker>>> lists;   // per tile: sorted by id
};
static void write_tile(World& w, size_t t) {
    auto& L = w.lists[t];
    std::sort(L.begin(), L.end(), [](const auto& a, const auto& b) { return a.first < b.first; });
    const uint64_t arr = L.empty() ? 0 : alloc(L.size() * 24);
    for (size_t i = 0; i < L.size(); i++) {
        at<int>(arr + i * 24) = L[i].first;
        at<uint64_t>(arr + i * 24 + 8) = L[i].second.p;
        at<uint64_t>(arr + i * 24 + 16) = L[i].second.c;
    }
    at<uint64_t>(w.tiles[t] + 0xC8) = arr;
    at<uint64_t>(w.tiles[t] + 0xD0) = L.size();
}
static World make_world() {
    World w;
    const int ne = 1 + (int)rnd(300), nt = 1 + (int)rnd(120);
    std::set<int> used;
    for (int i = 0; i < ne; i++) {
        int id; do { id = 1 + (int)rnd(100000); } while (used.count(id)); used.insert(id);
        Entity e; e.id = id;
        const int ntr = rnd(6) == 0 ? 2 + (int)rnd(2) : 1;  // some entities have 2-3 trackers, often of the same kind
        for (int k = 0; k < ntr; k++) {
            const Tracker tr{ alloc(0x40), new_ctrl(rnd(8) == 0 ? 0 : 1 + (LONG)rnd(3)) };
            const int kind = (int)rnd(2);
            at<int>(tr.p + 0xC) = kind;
            g_trk[tr.p] = { id, kind };
            g_rec[{ id, kind }].push_back(tr.p);           // registered
            e.trackers.push_back(tr);
        }
        w.ents.push_back(e);
    }
    w.tiles.resize(nt); w.lists.resize(nt);
    for (int t = 0; t < nt; t++) {
        w.tiles[t] = alloc(0x100);
        const int k = rnd(3) == 0 ? 0 : (int)rnd(25);       // many tiles have empty lists
        std::set<int> ids;
        for (int j = 0; j < k; j++) {
            const Entity& e = w.ents[rnd(w.ents.size())];
            if (ids.count(e.id)) continue;
            ids.insert(e.id);
            w.lists[t].push_back({ e.id, e.trackers[rnd(e.trackers.size())] });
        }
        write_tile(w, t);
    }
    return w;
}
struct Sensor { uint64_t s, obj, map; std::vector<uint64_t> order; std::vector<uint64_t> trackers; };
// The sensor's tile-tracker map: groups of up to 32 entries (some empty), entries -> SensorTileTracker -> tile.
static Sensor make_sensor(World& w) {
    Sensor S;
    S.s = alloc(0x100); S.obj = alloc(0x100); S.map = S.obj + 0x50;
    at<uint64_t>(S.s + 0x18) = g_grid;
    for (int i = 0; i < 7; i++) at<int>(S.s + 0x3C + i * 4) = (int)rnd(1000) - 500;
    at<uint64_t>(S.s + 0x68) = S.obj; at<uint64_t>(S.s + 0x70) = new_ctrl(1);
    std::vector<uint64_t> pick;
    for (size_t t = 0; t < w.tiles.size(); t++) if (rnd(3)) pick.push_back(w.tiles[t]);
    std::shuffle(pick.begin(), pick.end(), g_rng);
    const size_t ng = 1 + pick.size() / 16 + rnd(4);
    const uint64_t groups = alloc((ng + 1) * 0x18);
    size_t used = 0;
    for (size_t g = 0; g < ng; g++) {
        size_t k = (g + 1 == ng) ? pick.size() - used : std::min<size_t>(pick.size() - used, rnd(33));
        k = std::min<size_t>(k, 255);
        const uint64_t gp = groups + g * 0x18;
        if (k) {
            const uint64_t ent = alloc(k * 0x20);
            for (size_t i = 0; i < k; i++) {
                const uint64_t trk = alloc(0x60);
                at<uint64_t>(trk + 0x48) = pick[used + i];
                at<uint64_t>(ent + i * 0x20 + 0x10) = trk;
                S.order.push_back(pick[used + i]); S.trackers.push_back(trk);
            }
            at<uint64_t>(gp) = ent;
        } else at<uint64_t>(gp) = rnd(2) ? 0 : alloc(0x20);   // empty groups: pointer unused
        at<uint8_t>(gp + 0x10) = (uint8_t)k;
        used += k;
    }
    at<uint64_t>(groups + ng * 0x18) = ~0ull;              // sentinel group (outside [begin, end))
    at<uint64_t>(S.s + 0xD0) = groups; at<uint64_t>(S.s + 0xD8) = groups + ng * 0x18;
    return S;
}
// The engine's 0x683C50 scan (model): passing ids in insertion order.
static std::vector<int> engine_scan(const Sensor& S) {
    std::vector<int> seen, out;
    const int* cube = (const int*)(S.s + 0x3C);
    for (uint64_t g = at<uint64_t>(S.s + 0xD0); g < at<uint64_t>(S.s + 0xD8); g += 0x18) {
        const uint32_t k = at<uint8_t>(g + 0x10);
        for (uint32_t i = 0; i < k; i++) {
            const uint64_t tile = at<uint64_t>(at<uint64_t>(at<uint64_t>(g) + i * 0x20 + 0x10) + 0x48);
            const uint64_t arr = at<uint64_t>(tile + 0xC8), cnt = at<uint64_t>(tile + 0xD0);
            for (uint64_t j = 0; j < cnt; j++) {
                const int id = at<int>(arr + j * 24);
                bool dup = false;
                for (int x : seen) if (x == id) { dup = true; break; }   // linear search, before the lock
                if (dup) continue;
                seen.push_back(id);
                const uint64_t p = at<uint64_t>(arr + j * 24 + 8), c = at<uint64_t>(arr + j * 24 + 16);
                if (!(c && at<Ctrl>(c).uses > 0)) continue;
                if (filter_entry(p, cube)) out.push_back(id);
            }
        }
    }
    return out;
}
static void set_map(const Sensor& S, const std::set<int>& keys) { g_maps[S.map] = keys; at<uint64_t>(S.obj + 0xB8) = keys.size(); }
static std::vector<LONG> uses_snapshot(const World& w) {
    std::vector<LONG> v;
    for (const auto& e : w.ents) for (const auto& t : e.trackers) v.push_back(at<Ctrl>(t.c).uses);
    return v;
}

int main() {
    g_grid = 0x1234567800ull;
    uint64_t worlds = 0, scans = 0, orderBad = 0, setBad = 0, sameBad = 0, refBad = 0, tilesBad = 0, layoutBad = 0, cacheBad = 0,
             sameTrue = 0, sameFalse = 0, staleShown = 0, firstOccDiff = 0;
    QcSet seen; std::vector<int> ids;
    for (int wi = 0; wi < 3000; wi++, worlds++) {
        World w = make_world();
        g_filterSeed = g_rng();
        for (int si = 0; si < 4; si++) {
            Sensor S = make_sensor(w);
            // 1. tile order
            std::vector<uint64_t> tiles(S.order.size() + 1);
            const int64_t got = qc_read_tiles(S.s, tiles.data(), tiles.size());
            if (got != (int64_t)S.order.size() || !std::equal(S.order.begin(), S.order.end(), tiles.begin())) tilesBad++;
            tiles.resize(S.order.size());
            // 5. the same cache through a series of world changes that keep the tracker map
            for (int step = 0; step < 12; step++) {
                if (step) {
                    switch (rnd(8)) {
                    case 0: {                              // list change: insert / remove an entry
                        const size_t t = rnd(w.tiles.size());
                        auto& L = w.lists[t];
                        if (!L.empty() && rnd(2)) L.erase(L.begin() + rnd(L.size()));
                        else {
                            const Entity& e = w.ents[rnd(w.ents.size())];
                            bool has = false; for (auto& x : L) if (x.first == e.id) has = true;
                            if (!has) L.push_back({ e.id, e.trackers[rnd(e.trackers.size())] });
                        }
                        write_tile(w, t); break; }
                    case 1: {                              // a tracker dies or its uses change
                        Entity& e = w.ents[rnd(w.ents.size())];
                        at<Ctrl>(e.trackers[rnd(e.trackers.size())].c).uses = rnd(3) ? 0 : 2; break; }
                    case 2: g_filterSeed = g_rng(); break;   // filter outcomes change (entities moved)
                    case 3: at<int>(S.s + 0x3C) += (int)rnd(7) - 3; break;   // the sensor cube changes (filter input)
                    default: break;                        // only the Map below
                    }
                }
                const std::vector<int> ref = engine_scan(S);
                const std::vector<LONG> before = uses_snapshot(w);
                std::set<int> refSet(ref.begin(), ref.end());
                // 3. Map states: equal, + one, - one, swapped, size only
                const int variant = (int)rnd(5);
                std::set<int> m = refSet;
                bool expectSame = true;
                if (variant == 1) { int x; do { x = 1 + (int)rnd(100000); } while (m.count(x)); m.insert(x); expectSame = false; }
                if (variant == 2 && !m.empty()) { auto it = m.begin(); std::advance(it, rnd(m.size())); m.erase(it); expectSame = false; }
                if (variant == 3 && !m.empty()) { auto it = m.begin(); std::advance(it, rnd(m.size())); m.erase(it); int x; do { x = 1 + (int)rnd(100000); } while (refSet.count(x) || m.count(x)); m.insert(x); expectSame = false; }
                set_map(S, m);
                if (variant == 4) { at<uint64_t>(S.obj + 0xB8) = m.size() + 1; expectSame = false; }
                qc_scan(kE, S.s, tiles.data(), tiles.size(), seen, ids);
                scans++;
                if (ids != ref) { orderBad++; if (std::set<int>(ids.begin(), ids.end()) != refSet) setBad++; }
                if (uses_snapshot(w) != before) refBad++;
                const bool same = qc_same_as_map(kE, S.obj, ids);
                if (same != expectSame) sameBad++;
                (same ? sameTrue : sameFalse)++;
            }
            // first-occurrence cases seen in this world (an id whose entries point at different trackers)
            std::map<int, std::set<uint64_t>> trk;
            for (uint64_t t : S.order) { const uint64_t arr = at<uint64_t>(t + 0xC8), cnt = at<uint64_t>(t + 0xD0); for (uint64_t j = 0; j < cnt; j++) trk[at<int>(arr + j * 24)].insert(at<uint64_t>(arr + j * 24 + 8)); }
            for (auto& kv : trk) if (kv.second.size() > 1) firstOccDiff++;
            // 5b. a tracker-map change behind the cache's back (same groups, same count, another tile): the stale cache
            //     can disagree with the engine - why the hook drops the cache whenever the original walk runs.
            if (!S.trackers.empty() && w.tiles.size() > 1) {
                const uint64_t trk0 = S.trackers[rnd(S.trackers.size())];
                at<uint64_t>(trk0 + 0x48) = w.tiles[rnd(w.tiles.size())];
                const std::vector<int> ref = engine_scan(S);
                qc_scan(kE, S.s, tiles.data(), tiles.size(), seen, ids);
                if (ids != ref) staleShown++;
                std::vector<uint64_t> fresh(S.order.size());
                if (qc_read_tiles(S.s, fresh.data(), fresh.size()) != (int64_t)fresh.size()) cacheBad++;
                qc_scan(kE, S.s, fresh.data(), fresh.size(), seen, ids);
                if (ids != ref) cacheBad++;               // a rebuilt cache must agree again
            }
            // 1b. bad layouts
            {
                const uint64_t g0 = at<uint64_t>(S.s + 0xD0);
                for (uint64_t g = g0; g < at<uint64_t>(S.s + 0xD8); g += 0x18) {
                    if (!at<uint8_t>(g + 0x10)) continue;
                    const uint64_t keep = at<uint64_t>(g);
                    at<uint64_t>(g) = 0;
                    std::vector<uint64_t> tmp(S.order.size() + 1);
                    if (qc_read_tiles(S.s, tmp.data(), tmp.size()) != -1) layoutBad++;
                    at<uint64_t>(g) = keep;
                    const uint64_t trk = at<uint64_t>(keep + 0x10);
                    at<uint64_t>(keep + 0x10) = 0;
                    if (qc_read_tiles(S.s, tmp.data(), tmp.size()) != -1) layoutBad++;
                    at<uint64_t>(keep + 0x10) = trk;
                    if (S.order.size() > 1 && qc_read_tiles(S.s, tmp.data(), S.order.size() - 1) != -1) layoutBad++;   // too small
                    break;
                }
            }
        }
        free_all(); g_maps.clear(); g_trk.clear(); g_rec.clear();
    }
    // 6. QcSet
    uint64_t setOps = 0, setOpsBad = 0;
    {
        QcSet q; std::unordered_set<int> ref;
        for (int round = 0; round < 20000; round++) {
            q.reset(); ref.clear();
            if (round == 10000) q.cur = 0xFFFFFFF0u;        // run through the generation wrap
            const int n = (int)rnd(round % 100 == 0 ? 5000 : 300);
            for (int i = 0; i < n; i++) {
                const int id = (int)rnd(round % 7 == 0 ? 50 : 1000000) - 100;
                const bool a = q.insert(id), b = ref.insert(id).second;
                setOps++; if (a != b) setOpsBad++;
            }
        }
    }
    // 7. sensor_incr: qc_incr_same after random changes that send the engine's notifications (list insert / remove in a
    //    tile -> that tile + the id; a tracker's region change -> every tile listing it + the id; a tracker dies -> none)
    //    must equal "the engine's diff is empty"; an outcome change without notification shows the dependency.
    uint64_t incrMulti = 0, incrChecks = 0, incrBad = 0, incrSame = 0, incrDiff = 0, incrRefBad = 0, incrRetested = 0, incrEntries = 0, unnotified = 0, unnotifiedMissed = 0;
    for (int wi = 0; wi < 3000; wi++) {
        World w = make_world();
        g_filterSeed = g_rng(); g_salt.clear();
        Sensor S = make_sensor(w);
        std::vector<uint64_t> tiles(S.order);
        std::set<uint64_t> tracked(S.order.begin(), S.order.end());
        std::vector<int> ref0 = engine_scan(S);
        set_map(S, std::set<int>(ref0.begin(), ref0.end()));   // valid: the Map holds the engine's result
        std::vector<int> multi;                            // ids whose filter record had != 1 tracker at the last update
        { std::vector<int> tmp; qc_scan(kE, S.s, tiles.data(), tiles.size(), seen, tmp, &multi); }
        for (int upd = 0; upd < 10; upd++) {
            std::vector<uint64_t> dirty; std::vector<int> idsv; bool violated = false;
            auto note = [&](uint64_t tile, int id) {
                if (!tracked.count(tile)) return;          // only tiles the sensor tracks call its callbacks
                if (std::find(dirty.begin(), dirty.end(), tile) == dirty.end()) dirty.push_back(tile);
                if (std::find(idsv.begin(), idsv.end(), id) == idsv.end()) idsv.push_back(id);
            };
            const int nmut = (int)rnd(4);
            for (int m = 0; m < nmut; m++) {
                switch (rnd(8)) {
                case 0: {                                  // insert an entry (kind 8 on that tile)
                    const size_t t = rnd(w.tiles.size()); auto& L = w.lists[t];
                    const Entity& e = w.ents[rnd(w.ents.size())];
                    bool has = false; for (auto& x : L) if (x.first == e.id) has = true;
                    if (!has) { L.push_back({ e.id, e.trackers[rnd(e.trackers.size())] }); write_tile(w, t); note(w.tiles[t], e.id); }
                    break; }
                case 1: {                                  // remove an entry (kind 0x10 / 1 on that tile)
                    const size_t t = rnd(w.tiles.size()); auto& L = w.lists[t];
                    if (!L.empty()) { const size_t j = rnd(L.size()); const int id = L[j].first; L.erase(L.begin() + j); write_tile(w, t); note(w.tiles[t], id); }
                    break; }
                case 2: {                                  // a tracker's region changes: every tile listing it is notified
                    const Entity& e = w.ents[rnd(w.ents.size())];
                    const Tracker& X = e.trackers[rnd(e.trackers.size())];
                    g_salt[X.p] = g_rng();
                    for (size_t t = 0; t < w.tiles.size(); t++) for (auto& x : w.lists[t]) if (x.second.p == X.p) note(w.tiles[t], e.id);
                    if (rnd(2)) note(w.tiles[rnd(w.tiles.size())], e.id);   // its tile cube can be larger
                    break; }
                case 5: {                                  // a tracker no list holds is (un)registered: no notification
                    Entity& e = w.ents[rnd(w.ents.size())];
                    const Tracker& X = e.trackers[rnd(e.trackers.size())];
                    bool listed = false;
                    for (auto& L : w.lists) for (auto& x : L) if (x.second.p == X.p) listed = true;
                    if (listed) break;
                    auto& R = g_rec[{ e.id, g_trk[X.p].kind }];
                    auto it = std::find(R.begin(), R.end(), X.p);
                    if (it != R.end()) R.erase(it); else R.push_back(X.p);
                    break; }
                case 6: {                                  // a record's table order changes (rehash): no notification
                    const Entity& e = w.ents[rnd(w.ents.size())];
                    auto& R = g_rec[{ e.id, g_trk[e.trackers[0].p].kind }];
                    if (R.size() > 1) std::rotate(R.begin(), R.begin() + 1, R.end());
                    break; }
                case 3: {                                  // a tracker dies: no notification
                    const Entity& e = w.ents[rnd(w.ents.size())];
                    at<Ctrl>(e.trackers[rnd(e.trackers.size())].c).uses = 0;
                    break; }
                default:
                    if (rnd(8) == 0) {                     // a violation: outcome change without any notification
                        const Entity& e = w.ents[rnd(w.ents.size())];
                        g_salt[e.trackers[0].p] = g_rng(); violated = true;
                    }
                    break;
                }
            }
            const std::vector<int> ref = engine_scan(S);
            const std::set<int> refSet(ref.begin(), ref.end());
            const bool engineSame = refSet == g_maps[S.map];
            QcSet pend; pend.reset(); for (int id : idsv) pend.insert(id);
            const std::vector<LONG> before = uses_snapshot(w);
            uint64_t retested = 0;
            QcSet was; was.reset(); for (int id : multi) was.insert(id);
            std::vector<int> multiNew;
            const bool same = qc_incr_same(kE, S.s, S.obj, tiles.data(), tiles.size(), pend, idsv.data(), idsv.size(), &was, seen, &retested, &multiNew);
            multi.swap(multiNew);
            incrMulti += multi.size();
            if (uses_snapshot(w) != before) incrRefBad++;
            incrRetested += retested;
            for (uint64_t t : tiles) incrEntries += at<uint64_t>(t + 0xD0);
            if (violated) { unnotified++; if (same != engineSame) unnotifiedMissed++; }
            else { incrChecks++; if (same != engineSame) incrBad++; (engineSame ? incrSame : incrDiff)++; }
            set_map(S, refSet);                            // the update ends with the engine's result (skip or original)
        }
        free_all(); g_maps.clear(); g_salt.clear(); g_trk.clear(); g_rec.clear();
    }
    printf("sensor_incr: multi-tracker ids per check %.2f; ", incrChecks + unnotified ? (double)incrMulti / (double)(incrChecks + unnotified) : 0.0);
    printf("sensor_incr: %llu checks (no change %llu / changed %llu), wrong %llu, use counts unbalanced %llu, re-tested %llu of %llu entries; "
           "with an unnotified outcome change: %llu checks, %llu disagreed (expected > 0: notifications are the precondition)\n",
           (unsigned long long)incrChecks, (unsigned long long)incrSame, (unsigned long long)incrDiff, (unsigned long long)incrBad,
           (unsigned long long)incrRefBad, (unsigned long long)incrRetested, (unsigned long long)incrEntries,
           (unsigned long long)unnotified, (unsigned long long)unnotifiedMissed);    printf("worlds %llu, scans %llu (Map equal %llu / different %llu), entities with entries on different trackers %llu\n",
           (unsigned long long)worlds, (unsigned long long)scans, (unsigned long long)sameTrue, (unsigned long long)sameFalse, (unsigned long long)firstOccDiff);
    printf("engine calls in scans: %llu locks, %llu filters, %llu bad filter args\n", (unsigned long long)g_locks, (unsigned long long)g_filters, (unsigned long long)g_badFilterArg);
    printf("tile order bad %llu, bad layouts not refused %llu, scan order bad %llu (set bad %llu), use counts unbalanced %llu, no-change decision wrong %llu\n",
           (unsigned long long)tilesBad, (unsigned long long)layoutBad, (unsigned long long)orderBad, (unsigned long long)setBad,
           (unsigned long long)refBad, (unsigned long long)sameBad);
    printf("stale cache after a hidden tracker-map change disagreed %llu times (expected > 0: the hook drops the cache); rebuilt cache wrong %llu\n",
           (unsigned long long)staleShown, (unsigned long long)cacheBad);
    printf("QcSet: %llu inserts, %llu wrong\n", (unsigned long long)setOps, (unsigned long long)setOpsBad);
    const bool pass = !tilesBad && !layoutBad && !orderBad && !refBad && !sameBad && !cacheBad && !setOpsBad && !g_badFilterArg && staleShown > 0 && sameTrue && sameFalse && firstOccDiff
                   && incrChecks && !incrBad && !incrRefBad && incrSame && incrDiff && unnotifiedMissed > 0;
    printf("%s\n", pass ? "PASS" : "FAIL");
    return pass ? 0 : 1;
}
