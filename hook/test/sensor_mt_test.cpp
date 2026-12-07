// sensor_mt_test.cpp - offline test of sensor_mt (hook\src\sensor_mt_core.h): phase A (scan + decision on threads) and
// phase B (the diff applied in list order) against a model of the engine's 0x683C50 run serially.
// Random worlds laid out in memory like the engine's (as sensor_nochange_test.cpp: SensorTracker, tile-tracker map,
// NavGridTiles with {id, weak_ptr} lists, MSVC control blocks, entities with 1-3 trackers sharing filter records) plus:
//   - contents Maps modelled as an open-addressing table whose iteration order changes when it grows or loses a key
//     (as sparsepp's can), reached only through model engine functions (find, add, remove, begin / end / != / * / ++);
//   - the engine's local hash map: B buckets, head insertion, bucket = (uint64)(int64)id % B; ids include negatives;
//   - sensor_incr records (notified ids, last multi-tracker list) kept across ticks, with notifying world changes and
//     unnotified filter-record changes in between (the multi-tracker rule);
//   - sensors sharing one Sensor (Map) and dead Sensors (both serial in sensor_mt, as in the hook).
// Per tick the dirty list runs twice from the same state: (a) the engine model, sensor by sensor; (b) sensor_mt: phase A
// on 0 or 3 worker threads + the main thread (mt_compute), phase B in list order (mt_apply / no change / the engine model
// for serial items). Checks: the same Map add / remove calls (map, key, weak value) in the same order, the same final
// Maps, the same use / weak counts, the same +0xF8 flags.
// Callback section: a "synchronous trace" fires inside the N-th Map add and changes the world (a tile list or a filter
// outcome, with its notification -> world epoch). sensor_mt must fall back to the engine for the rest of the tick and
// match; without the fallback it must differ at least once (the scenario exercises the rule).
// Build: build_sensor_mt_test.cmd (cl /std:c++17 /O2 /EHsc /I ..\src), mutants: sensor_mt_mutants.ps1.
#include <windows.h>
#include <stdio.h>
#include <vector>
#include <set>
#include <map>
#include <thread>
#include <atomic>
#include <random>
#include <algorithm>
#include "sensor_mt_core.h"

static std::mt19937_64 g_rng(20261204);
static uint64_t rnd(uint64_t n) { return n ? g_rng() % n : 0; }

// ---- fake memory -------------------------------------------------------------------------------------------------
static std::vector<std::vector<uint8_t>*> g_blocks;
static uint64_t alloc(size_t n) { auto* v = new std::vector<uint8_t>(n + 16, 0); g_blocks.push_back(v); return ((uint64_t)v->data() + 15) & ~15ull; }
template <class T> static T& at(uint64_t a) { return *(T*)a; }
struct Ctrl { uint64_t vt; volatile LONG uses, weaks; };   // MSVC _Ref_count_base: uses at +8, weaks at +0xC
static std::vector<uint64_t> g_ctrls;
static uint64_t new_ctrl(LONG uses) { uint64_t c = alloc(sizeof(Ctrl)); at<Ctrl>(c).uses = uses; at<Ctrl>(c).weaks = 1; g_ctrls.push_back(c); return c; }

// ---- model engine: locks, filter, records (thread safe for phase A: atomics + read-only containers) ----------------
static uint64_t g_grid, g_filterSeed;
static std::atomic<uint64_t> g_badArg;
static void* m_weak_lock(void* w, QcSp* out) {
    const uint64_t p = ((uint64_t*)w)[0], c = ((uint64_t*)w)[1];
    out->p = out->c = 0;
    if (!c) return out;
    volatile LONG* u = &at<Ctrl>(c).uses;
    for (;;) { const LONG x = *u; if (x == 0) return out; if (InterlockedCompareExchange(u, x + 1, x) == x) break; }
    out->p = p; out->c = c;
    return out;
}
static void m_release(uint64_t c) { if (c) InterlockedDecrement(&at<Ctrl>(c).uses); }
static void m_add_use(uint64_t c) { InterlockedIncrement(&at<Ctrl>(c).uses); }
static void m_weak_add(uint64_t c) { InterlockedIncrement(&at<Ctrl>(c).weaks); }
static void m_weak_release(uint64_t c) { InterlockedDecrement(&at<Ctrl>(c).weaks); }
static void* m_cube(void* out, const void* in) { memcpy(out, in, 28); return out; }
static std::map<uint64_t, uint64_t> g_salt;                // per tracker: changes when "its region changes"
struct TrkInfo { int id, kind; };
static std::map<uint64_t, TrkInfo> g_trk;
static std::map<std::pair<int, int>, std::vector<uint64_t>> g_rec;   // {id, kind} -> registered trackers (filter = last one)
static bool filter_outcome(uint64_t trackerP, const int* cube) {
    auto st = g_salt.find(trackerP);
    uint64_t h = trackerP * 0x9E3779B97F4A7C15ull ^ (uint64_t)(uint32_t)cube[0] * 0xC2B2AE3D27D4EB4Full ^ g_filterSeed ^ (st == g_salt.end() ? 0 : st->second);
    h ^= h >> 29; return (h % 4) != 0;
}
static bool filter_entry(uint64_t trackerP, const int* cube) {
    auto ti = g_trk.find(trackerP);
    if (ti == g_trk.end()) return false;
    auto R = g_rec.find({ ti->second.id, ti->second.kind });
    return R != g_rec.end() && !R->second.empty() && filter_outcome(R->second.back(), cube);
}
static int64_t m_rec_count(uint64_t grid, int id, int kind) {
    if (grid != g_grid) g_badArg++;
    auto it = g_rec.find({ id, kind });
    return it == g_rec.end() ? 0 : (int64_t)it->second.size();
}
static bool m_filter(uint64_t grid, QcSp* sp, void* cube) {
    if (grid != g_grid || !sp->p) g_badArg++;
    const bool r = filter_entry(sp->p, (const int*)cube);
    m_release(sp->c);
    return r;
}

// ---- contents Maps: open addressing, iteration = slot order; grows (x2) past half full, rebuilt on erase ----------
struct MMap { uint32_t cap = 0, n = 0; std::vector<int> key; std::vector<uint8_t> used; std::vector<QcSp> val; };
static std::map<uint64_t, MMap> g_mm;                      // Map address (Sensor + 0x50) -> contents
static uint32_t mm_slot(int k, uint32_t cap) { uint32_t h = (uint32_t)k * 0x9E3779B1u; h ^= h >> 15; return h & (cap - 1); }
static void mm_init(MMap& m, uint32_t cap) { m.cap = cap; m.n = 0; m.key.assign(cap, 0); m.used.assign(cap, 0); m.val.assign(cap, QcSp{}); }
static int64_t mm_find(const MMap& m, int k) {
    if (!m.cap) return -1;
    for (uint32_t i = mm_slot(k, m.cap);; i = (i + 1) & (m.cap - 1)) { if (!m.used[i]) return -1; if (m.key[i] == k) return i; }
}
static void mm_put_raw(MMap& m, int k, QcSp v) {
    for (uint32_t i = mm_slot(k, m.cap);; i = (i + 1) & (m.cap - 1))
        if (!m.used[i]) { m.used[i] = 1; m.key[i] = k; m.val[i] = v; m.n++; return; }
}
static void mm_rebuild(MMap& m, uint32_t cap, int skipSlot) {
    std::vector<std::pair<int, QcSp>> live;
    for (uint32_t i = 0; i < m.cap; i++) if (m.used[i] && (int)i != skipSlot) live.push_back({ m.key[i], m.val[i] });
    mm_init(m, cap);
    for (auto& kv : live) mm_put_raw(m, kv.first, kv.second);
}
static void mm_put(MMap& m, int k, QcSp v) {
    if (!m.cap) mm_init(m, 4);
    if ((m.n + 1) * 2 > m.cap) mm_rebuild(m, m.cap * 2, -1);
    mm_put_raw(m, k, v);
}
static void mm_count(uint64_t map) { at<uint64_t>(map - 0x50 + 0xB8) = g_mm[map].n; }
static bool m_contains(uint64_t map, const int* key) { auto it = g_mm.find(map); return it != g_mm.end() && mm_find(it->second, *key) >= 0; }
static const QcEngine kE = { m_weak_lock, m_filter, m_cube, m_contains, m_release, m_add_use, m_rec_count };

// Map changes, recorded in call order (main thread only)
struct Call { int op; uint64_t map; int key; uint64_t p, c; bool operator==(const Call& o) const { return op == o.op && map == o.map && key == o.key && p == o.p && c == o.c; } };
static std::vector<Call> g_calls;
static uint64_t g_addDup, g_remMissing;
static int g_cbAt = -1, g_cbAdds;                          // callback: fire inside the g_cbAt-th add of this run
static void (*g_cbFn)();
static void m_map_add(uint64_t map, const int* key, const void* weak) {
    const QcSp w = *(const QcSp*)weak;
    g_calls.push_back({ 1, map, *key, w.p, w.c });
    MMap& m = g_mm[map];
    if (mm_find(m, *key) >= 0) g_addDup++;
    else { if (w.c) m_weak_add(w.c); mm_put(m, *key, w); mm_count(map); }
    if (g_cbFn && g_cbAdds++ == g_cbAt) g_cbFn();          // a synchronous trace of this add
}
static void m_map_remove(uint64_t map, uint64_t key) {
    const int k = (int)(uint32_t)key;
    g_calls.push_back({ 2, map, k, 0, 0 });
    MMap& m = g_mm[map];
    const int64_t i = mm_find(m, k);
    if (i < 0) { g_remMissing++; return; }
    if (m.val[i].c) m_weak_release(m.val[i].c);
    mm_rebuild(m, m.cap, (int)i);
    mm_count(map);
}
struct MIt { uint64_t map; uint64_t slot; };
static uint64_t mm_next_used(const MMap& m, uint64_t from) { while (from < m.cap && !m.used[from]) from++; return from; }
static void m_it_begin(uint64_t map, void* it) { MIt& x = *(MIt*)it; x.map = map; x.slot = mm_next_used(g_mm[map], 0); }
static void m_it_end(uint64_t map, void* it) { MIt& x = *(MIt*)it; x.map = map; x.slot = g_mm[map].cap; }
static bool m_it_neq(const void* a, const void* b) { return ((const MIt*)a)->slot != ((const MIt*)b)->slot; }
static void m_it_deref(const void* it, void* out) {
    const MIt& x = *(const MIt*)it; const MMap& m = g_mm[x.map];
    MtDeref& d = *(MtDeref*)out;
    d.key = m.key[x.slot]; d.p = m.val[x.slot].p; d.c = m.val[x.slot].c;
    if (d.c) m_weak_add(d.c);
}
static void m_it_next(void* it) { MIt& x = *(MIt*)it; x.slot = mm_next_used(g_mm[x.map], x.slot + 1); }
static const MtApplyEngine kA = { m_weak_lock, m_release, m_contains, m_map_add, m_map_remove, m_it_begin, m_it_end, m_it_neq,
                                  m_it_deref, m_it_next, m_weak_add, m_weak_release };

// ---- world ---------------------------------------------------------------------------------------------------------
struct Tracker { uint64_t p, c; };
struct Entity { int id; std::vector<Tracker> trackers; };
struct World { std::vector<Entity> ents; std::vector<uint64_t> tiles; std::vector<std::vector<std::pair<int, Tracker>>> lists; };
static void write_tile(World& w, size_t t) {
    auto& L = w.lists[t];
    const uint64_t arr = L.empty() ? 0 : alloc(L.size() * 24);
    for (size_t i = 0; i < L.size(); i++) {
        at<int>(arr + i * 24) = L[i].first; at<uint64_t>(arr + i * 24 + 8) = L[i].second.p; at<uint64_t>(arr + i * 24 + 16) = L[i].second.c;
    }
    at<uint64_t>(w.tiles[t] + 0xC8) = arr; at<uint64_t>(w.tiles[t] + 0xD0) = L.size();
}
static World make_world() {
    World w;
    const int ne = 20 + (int)rnd(200), nt = 8 + (int)rnd(60);
    std::set<int> used;
    for (int i = 0; i < ne; i++) {
        int id; do { id = (int)rnd(200000) - 100000; } while (used.count(id)); used.insert(id);   // negatives too
        Entity e; e.id = id;
        const int ntr = rnd(5) == 0 ? 2 + (int)rnd(2) : 1;
        for (int k = 0; k < ntr; k++) {
            const Tracker tr{ alloc(0x40), new_ctrl(rnd(10) == 0 ? 0 : 1 + (LONG)rnd(3)) };
            const int kind = (int)rnd(2);
            at<int>(tr.p + 0xC) = kind;
            g_trk[tr.p] = { id, kind };
            g_rec[{ id, kind }].push_back(tr.p);
            e.trackers.push_back(tr);
        }
        w.ents.push_back(e);
    }
    w.tiles.resize(nt); w.lists.resize(nt);
    for (int t = 0; t < nt; t++) {
        w.tiles[t] = alloc(0x100);
        const int k = rnd(4) == 0 ? 0 : (int)rnd(20);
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
struct Sensor { uint64_t s, obj, map, ctl; std::vector<uint64_t> order; bool shared = false; };
static Sensor make_sensor(World& w, const Sensor* shareWith) {
    Sensor S;
    S.s = alloc(0x100);
    if (shareWith) { S.obj = shareWith->obj; S.ctl = shareWith->ctl; S.shared = true; }
    else { S.obj = alloc(0x100); S.ctl = new_ctrl(rnd(12) == 0 ? 0 : 1); }   // some Sensors are gone
    S.map = S.obj + 0x50;
    at<uint64_t>(S.s + 0x18) = g_grid;
    for (int i = 0; i < 7; i++) at<int>(S.s + 0x3C + i * 4) = (int)rnd(1000) - 500;
    at<uint64_t>(S.s + 0x68) = S.obj; at<uint64_t>(S.s + 0x70) = S.ctl;
    std::vector<uint64_t> pick;
    for (size_t t = 0; t < w.tiles.size(); t++) if (rnd(2)) pick.push_back(w.tiles[t]);
    std::shuffle(pick.begin(), pick.end(), g_rng);
    const size_t ng = 1 + pick.size() / 16 + rnd(3);
    const uint64_t groups = alloc((ng + 1) * 0x18);
    size_t usedN = 0;
    for (size_t g = 0; g < ng; g++) {
        size_t k = (g + 1 == ng) ? pick.size() - usedN : std::min<size_t>(pick.size() - usedN, rnd(33));
        k = std::min<size_t>(k, 255);
        const uint64_t gp = groups + g * 0x18;
        if (k) {
            const uint64_t ent = alloc(k * 0x20);
            for (size_t i = 0; i < k; i++) {
                const uint64_t trk = alloc(0x60);
                at<uint64_t>(trk + 0x48) = pick[usedN + i];
                at<uint64_t>(ent + i * 0x20 + 0x10) = trk;
                S.order.push_back(pick[usedN + i]);
            }
            at<uint64_t>(gp) = ent;
        } else at<uint64_t>(gp) = 0;
        at<uint8_t>(gp + 0x10) = (uint8_t)k;
        usedN += k;
    }
    at<uint64_t>(groups + ng * 0x18) = ~0ull;
    at<uint64_t>(S.s + 0xD0) = groups; at<uint64_t>(S.s + 0xD8) = groups + ng * 0x18;
    if (!g_mm.count(S.map)) { MMap m; mm_init(m, 4); g_mm[S.map] = m; mm_count(S.map); }
    return S;
}

// ---- the engine's 0x683C50, serial (reference) -----------------------------------------------------------------------
static uint32_t g_engineB;                                 // the engine model's bucket count (brute force over the table)
static void engine_update(const Sensor& S) {
    at<uint8_t>(S.s + 0xF8) = 0;
    QcSp sl{}; m_weak_lock((void*)(S.s + 0x68), &sl);
    if (!sl.p) return;
    const uint64_t map = sl.p + 0x50;
    const int* cube = (const int*)(S.s + 0x3C);
    std::vector<int> seen;
    std::vector<std::vector<MtEntry>> bucket(g_engineB);
    for (uint64_t g = at<uint64_t>(S.s + 0xD0); g < at<uint64_t>(S.s + 0xD8); g += 0x18) {
        const uint32_t k = at<uint8_t>(g + 0x10);
        for (uint32_t i = 0; i < k; i++) {
            const uint64_t tile = at<uint64_t>(at<uint64_t>(at<uint64_t>(g) + i * 0x20 + 0x10) + 0x48);
            const uint64_t arr = at<uint64_t>(tile + 0xC8), cnt = at<uint64_t>(tile + 0xD0);
            for (uint64_t j = 0; j < cnt; j++) {
                const uint64_t ent = arr + j * 24;
                const int id = at<int>(ent);
                if (std::find(seen.begin(), seen.end(), id) != seen.end()) continue;   // linear de-dup before the lock
                seen.push_back(id);
                QcSp lk{}; m_weak_lock((void*)(ent + 8), &lk);
                if (!lk.p) continue;
                m_add_use(lk.c); QcSp arg = lk;
                const bool pass = m_filter(g_grid, &arg, (void*)cube);
                m_release(lk.c);
                if (!pass) continue;
                const MtEntry e{ id, 0, at<uint64_t>(ent + 8), at<uint64_t>(ent + 16) };
                if (e.c) m_weak_add(e.c);
                auto& B = bucket[(uint64_t)(int64_t)id % g_engineB];
                B.insert(B.begin(), e);                    // new node at the head of its bucket
            }
        }
    }
    std::set<int> pass;
    for (auto& B : bucket) for (auto& e : B) {
        pass.insert(e.id);
        if (!m_contains(map, &e.id)) { const QcSp w{ e.p, e.c }; m_map_add(map, &e.id, &w); }
    }
    std::vector<int> rem;
    MIt it{}, end{};
    m_it_begin(map, &it); m_it_end(map, &end);
    while (m_it_neq(&it, &end)) {
        MtDeref d{}; m_it_deref(&it, &d);
        if (!pass.count(d.key)) rem.push_back(d.key);
        if (d.c) m_weak_release(d.c);
        m_it_next(&it);
    }
    for (int k : rem) m_map_remove(map, (uint64_t)(uint32_t)k);
    for (auto& B : bucket) for (auto& e : B) if (e.c) m_weak_release(e.c);
    m_release(sl.c);
}

// ---- sensor_incr records (the hook keeps them in QcRec) ------------------------------------------------------------
struct Rec { bool valid = false, multiKnown = false, moved = false; std::vector<int> pend, multi; };
static std::map<uint64_t, Rec> g_recs;
static std::vector<Sensor>* g_sensors;
static void notify(uint64_t tile, int id) {                // the tile callback of every sensor tracking that tile
    for (const Sensor& S : *g_sensors) {
        if (std::find(S.order.begin(), S.order.end(), tile) == S.order.end()) continue;
        Rec& r = g_recs[S.s];
        if (std::find(r.pend.begin(), r.pend.end(), id) == r.pend.end()) r.pend.push_back(id);
    }
}
static volatile LONG g_epoch;                              // the hook's world epoch (notifications bump it)
static World* g_world;
static void mutate(World& w, bool allowUnnotified) {
    switch (rnd(allowUnnotified ? 8 : 4)) {
    case 0: {                                              // insert an entry
        const size_t t = rnd(w.tiles.size()); auto& L = w.lists[t];
        const Entity& e = w.ents[rnd(w.ents.size())];
        bool has = false; for (auto& x : L) if (x.first == e.id) has = true;
        if (!has) { L.insert(L.begin() + rnd(L.size() + 1), { e.id, e.trackers[rnd(e.trackers.size())] }); write_tile(w, t); notify(w.tiles[t], e.id); }
        break; }
    case 1: {                                              // remove an entry
        const size_t t = rnd(w.tiles.size()); auto& L = w.lists[t];
        if (!L.empty()) { const size_t j = rnd(L.size()); const int id = L[j].first; L.erase(L.begin() + j); write_tile(w, t); notify(w.tiles[t], id); }
        break; }
    case 2: case 3: {                                      // a tracker's region changes: every tile listing it is notified
        const Entity& e = w.ents[rnd(w.ents.size())];
        const Tracker& X = e.trackers[rnd(e.trackers.size())];
        g_salt[X.p] = g_rng();
        for (size_t t = 0; t < w.tiles.size(); t++) for (auto& x : w.lists[t]) if (x.second.p == X.p) notify(w.tiles[t], e.id);
        break; }
    case 4: {                                              // an unlisted tracker (un)registers: no notification (multi rule)
        Entity& e = w.ents[rnd(w.ents.size())];
        const Tracker& X = e.trackers[rnd(e.trackers.size())];
        bool listed = false;
        for (auto& L : w.lists) for (auto& x : L) if (x.second.p == X.p) listed = true;
        if (listed) break;
        auto& R = g_rec[{ e.id, g_trk[X.p].kind }];
        auto it = std::find(R.begin(), R.end(), X.p);
        if (it != R.end()) R.erase(it); else R.push_back(X.p);
        break; }
    case 5: {                                              // a record's table order changes: no notification (multi rule)
        const Entity& e = w.ents[rnd(w.ents.size())];
        auto& R = g_rec[{ e.id, g_trk[e.trackers[0].p].kind }];
        if (R.size() > 1) std::rotate(R.begin(), R.begin() + 1, R.end());
        break; }
    default: {                                             // a tracker dies: no notification
        const Entity& e = w.ents[rnd(w.ents.size())];
        at<Ctrl>(e.trackers[rnd(e.trackers.size())].c).uses = 0;
        break; }
    }
}
static void cb_change_world() { mutate(*g_world, false); InterlockedIncrement(&g_epoch); }

// ---- state snapshot (to run one tick twice) -------------------------------------------------------------------------
struct State {
    std::map<uint64_t, MMap> mm; std::vector<std::pair<LONG, LONG>> counts; std::vector<uint8_t> f8;
    std::vector<std::vector<std::pair<int, Tracker>>> lists; std::map<uint64_t, Rec> recs; std::map<uint64_t, uint64_t> salt;
    std::map<std::pair<int, int>, std::vector<uint64_t>> rec;
};
static State save(const World& w, const std::vector<Sensor>& ss) {
    State st; st.mm = g_mm; st.lists = w.lists; st.recs = g_recs; st.salt = g_salt; st.rec = g_rec;
    for (uint64_t c : g_ctrls) st.counts.push_back({ at<Ctrl>(c).uses, at<Ctrl>(c).weaks });
    for (const Sensor& S : ss) st.f8.push_back(at<uint8_t>(S.s + 0xF8));
    return st;
}
static void restore(World& w, const std::vector<Sensor>& ss, const State& st) {
    g_mm = st.mm; g_recs = st.recs; g_salt = st.salt; g_rec = st.rec;
    for (auto& kv : g_mm) mm_count(kv.first);
    for (size_t i = 0; i < g_ctrls.size(); i++) { at<Ctrl>(g_ctrls[i]).uses = st.counts[i].first; at<Ctrl>(g_ctrls[i]).weaks = st.counts[i].second; }
    for (size_t i = 0; i < ss.size(); i++) at<uint8_t>(ss[i].s + 0xF8) = st.f8[i];
    w.lists = st.lists;
    for (size_t t = 0; t < w.tiles.size(); t++) write_tile(w, t);
}
static bool same_state(const State& a, const State& b) {
    if (a.counts != b.counts || a.f8 != b.f8 || a.mm.size() != b.mm.size()) return false;
    for (auto& kv : a.mm) {
        auto it = b.mm.find(kv.first);
        if (it == b.mm.end()) return false;
        std::map<int, std::pair<uint64_t, uint64_t>> x, y;
        const MMap& m = kv.second; const MMap& n = it->second;
        for (uint32_t i = 0; i < m.cap; i++) if (m.used[i]) x[m.key[i]] = { m.val[i].p, m.val[i].c };
        for (uint32_t i = 0; i < n.cap; i++) if (n.used[i]) y[n.key[i]] = { n.val[i].p, n.val[i].c };
        if (x != y) return false;
    }
    return true;
}

// ---- sensor_mt for one tick (the hook's flow: prep, phase A on threads, phase B in list order) ----------------------
struct MtStats { uint64_t items = 0, serial = 0, nochange = 0, viaIncr = 0, changed = 0, fallback = 0, byWorkers = 0, incrChangedScanSame = 0; };
static MtStats g_st;
static uint32_t g_mtB;                                     // mt_bucket_count over the table
static void after_update_record(const Sensor& S, bool known, const int* multi, uint32_t nm) {
    Rec& r = g_recs[S.s];
    r.valid = true; r.moved = false; r.pend.clear();
    r.multiKnown = known && !S.shared;                     // shared Sensors: never incr (another tracker writes the Map)
    r.multi.assign(multi, multi + nm);
}
static void mt_tick(const std::vector<Sensor*>& list, int workers, bool useEpoch) {
    const size_t n = list.size();
    std::vector<MtItem> items(n);
    std::set<uint64_t> objs;
    for (size_t i = 0; i < n; i++) {                       // prep
        const Sensor& S = *list[i]; MtItem& it = items[i];
        it.s = S.s; it.obj = S.obj;
        if (at<Ctrl>(S.ctl).uses == 0) { it.serial = 1; continue; }
        if (!objs.insert(S.obj).second) { it.serial = 2; continue; }
        it.tiles = S.order.data(); it.ntiles = (uint32_t)S.order.size();
        const Rec& r = g_recs[S.s];
        it.incr = r.valid && r.multiKnown && !r.moved;
        it.pend = r.pend.data(); it.npend = (uint32_t)r.pend.size();
        it.wasMulti = r.multi.data(); it.nWasMulti = (uint32_t)r.multi.size();
        it.wantMulti = 1;
    }
    std::vector<MtArena> arenas((size_t)workers + 1);       // phase A
    std::atomic<size_t> next(0);
    auto run = [&](int w) {
        for (;;) {
            const size_t i = next++;
            if (i >= n) return;
            if (items[i].serial) continue;
            items[i].worker = (uint8_t)w;
            mt_compute(kE, g_mtB, items[i], arenas[w]);
        }
    };
    std::vector<std::thread> th;
    for (int w = 0; w < workers; w++) th.emplace_back(run, w);
    run(workers);
    for (auto& t : th) t.join();
    const LONG epoch0 = g_epoch;                           // phase B
    bool fb = false;
    QcSet passSet; std::vector<int> rem;
    for (size_t i = 0; i < n; i++) {
        const Sensor& S = *list[i]; MtItem& it = items[i];
        g_st.items++;
        if (useEpoch && g_epoch != epoch0) fb = true;
        if (fb || it.serial || it.res == MT_FAILED || it.res == MT_TOOBIG) {
            (fb ? g_st.fallback : g_st.serial)++;
            engine_update(S);
            after_update_record(S, false, nullptr, 0);
            continue;
        }
        if (it.worker != workers) g_st.byWorkers++;
        if (it.incrChanged && it.res == MT_NOCHANGE) g_st.incrChangedScanSame++;
        const MtArena& a = arenas[it.worker];
        at<uint8_t>(S.s + 0xF8) = 0;
        if (it.res == MT_CHANGED) {
            g_st.changed++;
            uint32_t ad, rm;
            mt_apply(kA, S.s, a.ent.data() + it.entBegin, it.entN, passSet, rem, &ad, &rm);
        } else { g_st.nochange++; if (it.viaIncr) g_st.viaIncr++; }
        after_update_record(S, true, a.multi.data() + it.multiBegin, it.multiN);
    }
}
static void engine_tick(const std::vector<Sensor*>& list) {
    for (const Sensor* S : list) { engine_update(*S); after_update_record(*S, false, nullptr, 0); }
}

int main() {
    g_grid = 0x1234567800ull;
    uint64_t fails = 0;
    // 1. bucket count = the engine's two prime searches (brute force) on several tables
    {
        std::vector<uint32_t> primes;
        for (uint32_t x = 2; primes.size() < 256; x++) { bool p = true; for (uint32_t d = 2; d * d <= x; d++) if (x % d == 0) { p = false; break; } if (p) primes.push_back(x); }
        std::vector<uint32_t> boostish = { 5, 11, 17, 29, 37, 53, 67, 79, 97, 131, 193, 257 };
        while (boostish.size() < 256) boostish.push_back(boostish.back() * 2 + 1);
        std::vector<uint32_t> high(256); for (int i = 0; i < 256; i++) high[i] = 100 + i;
        const uint32_t a = mt_bucket_count(primes.data()), b = mt_bucket_count(boostish.data()), c = mt_bucket_count(high.data());
        if (a != 61 || b != 53 || c != 0) { printf("bucket count wrong: %u %u %u (want 61 53 0)\n", a, b, c); fails++; }
        for (uint32_t hint = 1; hint < 300; hint++) {      // brute force: largest <= hint, then smallest >= that
            uint32_t v = 0; for (uint32_t p : primes) if (p <= hint) v = p;
            uint32_t want = v < 2 ? 1 : 0; if (v >= 2) for (uint32_t p : primes) if (p >= v) { want = p; break; }
            if (!v) want = 0;
            if (mt_bucket_count(primes.data(), hint) != want) { printf("bucket count hint %u wrong\n", hint); fails++; break; }
        }
        g_mtB = a; g_engineB = 0;
        for (uint32_t p : primes) if (p <= 0x41) g_engineB = p;   // the engine model's own computation
    }
    // 2. hash order vs an explicit head-insertion bucket list (B 1, 2, 61, 97; negative ids)
    uint64_t orderChecks = 0;
    {
        std::vector<MtEntry> tmp; std::vector<uint32_t> cnt;
        const uint32_t Bs[] = { 1, 2, 61, 97 };
        for (int round = 0; round < 4000; round++) {
            const uint32_t B = round % 4 == 2 ? g_mtB : Bs[round % 4];
            std::vector<MtEntry> v; std::set<int> used;
            const int k = (int)rnd(200);
            for (int i = 0; i < k; i++) { int id; do { id = (int)rnd(2000000) - 1000000; } while (used.count(id)); used.insert(id); v.push_back({ id, 0, (uint64_t)i, 0 }); }
            std::vector<std::vector<MtEntry>> bk(B);
            for (auto& e : v) { auto& L = bk[(uint64_t)(int64_t)e.id % B]; L.insert(L.begin(), e); }
            std::vector<int> want; for (auto& L : bk) for (auto& e : L) want.push_back(e.id);
            mt_hash_order(v.data(), (uint32_t)v.size(), B, tmp, cnt);
            std::vector<int> got; for (auto& e : v) got.push_back(e.id);
            orderChecks++;
            if (got != want) { fails++; printf("hash order wrong (B %u, %d ids)\n", B, k); break; }
        }
    }
    // 3. ticks: engine vs sensor_mt from the same state, with sensor_incr records across ticks
    uint64_t ticks = 0, tickBad = 0, callsBad = 0, stateBad = 0, calls = 0, changedItems = 0;
    for (int wi = 0; wi < 400; wi++) {
        World w = make_world(); g_world = &w;
        g_filterSeed = g_rng();
        std::vector<Sensor> ss; ss.reserve(64);
        const int nsen = 4 + (int)rnd(40);
        for (int i = 0; i < nsen; i++) {                   // some trackers share a Sensor (both marked: never incr)
            Sensor* share = (i && rnd(10) == 0) ? &ss[rnd(ss.size())] : nullptr;
            if (share) share->shared = true;
            ss.push_back(make_sensor(w, share));
        }
        g_sensors = &ss;
        for (int tk = 0; tk < 8; tk++) {
            if (tk) {                                      // world changes since the last tick (all notified, or multi-rule)
                const int nm = (int)rnd(6);
                for (int m = 0; m < nm; m++) mutate(w, true);
                for (Sensor& S : ss) if (rnd(8) == 0) { at<int>(S.s + 0x3C) += 1 + (int)rnd(3); g_recs[S.s].moved = true; }
            }
            std::vector<Sensor*> list;
            for (Sensor& S : ss) if (tk == 0 || rnd(3)) list.push_back(&S);
            std::shuffle(list.begin(), list.end(), g_rng);
            const State st0 = save(w, ss);
            g_calls.clear(); engine_tick(list);
            const std::vector<Call> ref = g_calls; const State st1 = save(w, ss);
            restore(w, ss, st0);
            g_calls.clear();
            const uint64_t ch0 = g_st.changed;
            mt_tick(list, (wi & 1) ? 3 : 0, true);
            changedItems += g_st.changed - ch0;
            const State st2 = save(w, ss);
            ticks++; calls += ref.size();
            const bool cOk = g_calls == ref, sOk = same_state(st1, st2);
            if (!cOk) callsBad++;
            if (!sOk) stateBad++;
            if (!cOk || !sOk) tickBad++;
        }
        g_recs.clear(); g_mm.clear(); g_trk.clear(); g_rec.clear(); g_salt.clear(); g_ctrls.clear();
        for (auto* v : g_blocks) delete v;
        g_blocks.clear();
    }
    // 4. a synchronous callback inside the N-th Map add changes the world (+ epoch): fallback must match the engine
    uint64_t cbTicks = 0, cbBad = 0, cbNoFbDiffer = 0, cbFired = 0;
    for (int wi = 0; wi < 300; wi++) {
        World w = make_world(); g_world = &w;
        g_filterSeed = g_rng();
        std::vector<Sensor> ss; ss.reserve(64);
        const int nsen = 6 + (int)rnd(30);
        for (int i = 0; i < nsen; i++) ss.push_back(make_sensor(w, nullptr));
        g_sensors = &ss;
        std::vector<Sensor*> list;
        for (Sensor& S : ss) list.push_back(&S);
        g_calls.clear(); engine_tick(list);               // fill the Maps
        for (int tk = 0; tk < 4; tk++) {
            for (int m = 0; m < 4; m++) mutate(w, false);
            for (Sensor& S : ss) if (rnd(4) == 0) { at<int>(S.s + 0x3C) += 1; g_recs[S.s].moved = true; }
            std::shuffle(list.begin(), list.end(), g_rng);
            const State st0 = save(w, ss);
            const uint64_t seed = g_rng();
            g_cbFn = cb_change_world; g_cbAt = (int)rnd(4); g_cbAdds = 0;
            g_rng.seed(seed); g_calls.clear(); engine_tick(list);
            const bool fired = g_cbAdds > g_cbAt;
            const std::vector<Call> ref = g_calls; const State st1 = save(w, ss);
            restore(w, ss, st0); g_cbAdds = 0;
            g_rng.seed(seed); g_calls.clear(); mt_tick(list, 3, true);
            const State st2 = save(w, ss);
            const bool ok = g_calls == ref && same_state(st1, st2);
            restore(w, ss, st0); g_cbAdds = 0;
            g_rng.seed(seed); g_calls.clear(); mt_tick(list, 3, false);   // the rule left out: must differ sometimes
            const State st3 = save(w, ss);
            if (fired && !(g_calls == ref && same_state(st1, st3))) cbNoFbDiffer++;
            restore(w, ss, st1);
            g_cbFn = nullptr;
            cbTicks++; if (fired) cbFired++;
            if (!ok) cbBad++;
        }
        g_recs.clear(); g_mm.clear(); g_trk.clear(); g_rec.clear(); g_salt.clear(); g_ctrls.clear();
        for (auto* v : g_blocks) delete v;
        g_blocks.clear();
    }
    printf("bucket count %u (engine model %u); hash order: %llu checks\n", g_mtB, g_engineB, (unsigned long long)orderChecks);
    printf("ticks %llu: %llu wrong (%llu call sequences, %llu end states); %llu engine Map calls compared; items %llu: no change %llu (%llu by sensor_incr), "
           "changed %llu (applied by mt_apply), serial %llu, fallback %llu, done by workers %llu; incr changed but scan same %llu; "
           "adds of present keys %llu, removes of absent keys %llu, bad filter args %llu\n",
           (unsigned long long)ticks, (unsigned long long)tickBad, (unsigned long long)callsBad, (unsigned long long)stateBad, (unsigned long long)calls,
           (unsigned long long)g_st.items, (unsigned long long)g_st.nochange, (unsigned long long)g_st.viaIncr, (unsigned long long)g_st.changed,
           (unsigned long long)g_st.serial, (unsigned long long)g_st.fallback, (unsigned long long)g_st.byWorkers,
           (unsigned long long)g_st.incrChangedScanSame, (unsigned long long)g_addDup, (unsigned long long)g_remMissing, (unsigned long long)g_badArg.load());
    printf("callback in a Map add: %llu ticks (%llu fired), %llu wrong with the fallback, %llu differed without it (expected > 0)\n",
           (unsigned long long)cbTicks, (unsigned long long)cbFired, (unsigned long long)cbBad, (unsigned long long)cbNoFbDiffer);
    const bool pass = !fails && !tickBad && !cbBad && cbNoFbDiffer > 0 && cbFired > 0 && changedItems > 0 && g_st.viaIncr > 0 && g_st.byWorkers > 0
                   && g_st.serial > 0 && g_st.fallback > 0 && !g_addDup && !g_remMissing && !g_badArg.load();
    printf("%s\n", pass ? "PASS" : "FAIL");
    return pass ? 0 : 1;
}
