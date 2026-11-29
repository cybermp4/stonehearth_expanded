// Offline test for native\hook\skip_probe_core.h (astar_skip_probe): a mini A* with the engine's node / pathfinder field layout
// (min-heap on f without tie-break, closed map, restart = clear + reseed, steps counter reset by the reseed, heap-dirty flag
// on a g improvement). For random grids it runs a search K steps, adds a destination X, and then
//   (a) continues without a restart (what a skip would do), recording the pops that follow, and
//   (b) restarts (the probe starts a comparison) and runs until the probe gives its verdict, then records the pops that follow.
// Pass: every EQUIVALENT verdict is followed by exactly the same pops as the continuation (no false "would skip"), and both
// verdict kinds occur (far destinations: equivalent; near ones: diverged).
// Build: cl /nologo /std:c++17 /EHsc /O2 /W4 skip_probe_test.cpp   Run: skip_probe_test.exe [trials] [seed]
#include "../hook/skip_probe_core.h"
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <random>
#include <unordered_map>
#include <vector>

struct Cell { int x, z; bool wall; };
struct Node { Node* parent; int32_t pt[3]; int32_t pad0; Cell* ss; uint64_t pad1; float f, g, mod; uint32_t pad2; };
static_assert(offsetof(Node, pt) == 0x08 && offsetof(Node, ss) == 0x18 && offsetof(Node, f) == 0x28 && offsetof(Node, g) == 0x2C &&
              offsetof(Node, mod) == 0x30 && sizeof(Node) == 0x38, "engine node layout");

static const int W = 48, H = 48;
static std::vector<Cell> g_cells;                          // shared by every search: stable "Subspace" addresses
static Cell* cell(int x, int z) { return &g_cells[(size_t)z * W + x]; }

struct PopKey { Cell* c; float g, f; bool operator==(const PopKey& o) const { return c == o.c && g == o.g && f == o.f; } };

struct Search {
    alignas(16) uint8_t pf[0x300] = {};                    // fake pathfinder memory for the probe
    std::vector<Node*> open; std::unordered_map<Cell*, Node*> closed, openLookup; std::deque<Node> pool;
    std::vector<Cell*> dsts; Cell* src = nullptr;
    bool pending = true, solved = false, exhausted = false, heapDirty = false;
    uint32_t steps = 0; float maxCost = 0;
    SpSeg seg; SpTarget tgt; int verdict = -1;             // probe state (verdict: first class it gave)
    std::vector<PopKey> pops;                              // every pop, in order
    bool recordAfterVerdict = false; std::vector<PopKey> after;
    static bool cmp(Node* a, Node* b) { return a->f > b->f; }
    float h(int x, int z) const {
        float best = 3.4e38f;
        for (Cell* d : dsts) { float dx = (float)(d->x - x), dz = (float)(d->z - z); float v = std::sqrt(dx * dx + dz * dz); if (v < best) best = v; }
        return best;
    }
    void sync() {                                          // the fields the probe reads
        *(uint64_t*)(pf + 0x1A0) = (uint64_t)open.data(); *(uint64_t*)(pf + 0x1A8) = (uint64_t)(open.data() + open.size());
        memcpy(pf + 0x13C, &maxCost, 4); *(uint32_t*)(pf + 0x144) = steps; pf[0x14C] = heapDirty ? 1 : 0; pf[0x14F] = 0;
    }
    Node* make(Cell* c, Node* parent, float g) {
        pool.push_back(Node{}); Node* n = &pool.back();
        n->parent = parent; n->pt[0] = c->x; n->pt[1] = 0; n->pt[2] = c->z; n->ss = c; n->g = g; n->mod = 0.0f; n->f = g + h(c->x, c->z);
        return n;
    }
    void reseed() {
        open.clear(); closed.clear(); openLookup.clear(); pool.clear(); heapDirty = false; exhausted = false;
        Node* s = make(src, nullptr, 0.0f);
        maxCost = std::max(1024.0f, 20.0f * (s->f - s->g));
        open.push_back(s); openLookup[src] = s; steps = 0; pending = false;
    }
    void restart() {                                       // engine Restart: acts unless pending; the probe starts a comparison first
        if (pending) return;
        sync(); spc_start(tgt, seg, (uint64_t)pf, closed.size(), 0.0, 0);
        open.clear(); closed.clear(); openLookup.clear(); pool.clear(); pending = true;
    }
    void resolve(int cls) { if (tgt.active) { if (verdict < 0) verdict = cls; tgt.active = false; if (cls == SP_EQUIV) recordAfterVerdict = true; } }
    bool step() {                                          // one expansion; false when the search ended
        if (solved || exhausted) return false;
        steps++;
        if (pending) reseed();
        if (heapDirty) { std::make_heap(open.begin(), open.end(), cmp); heapDirty = false; }
        if (open.empty()) { exhausted = true; resolve(SP_END_EXHAUSTED); return false; }
        sync();
        int cls = spc_before_pop(seg, tgt, (uint64_t)pf, steps);
        if (cls >= 0) resolve(cls);
        std::pop_heap(open.begin(), open.end(), cmp); Node* n = open.back(); open.pop_back();
        openLookup.erase(n->ss); closed[n->ss] = n;
        *(uint64_t*)(pf + 0x2D8) = (uint64_t)n;
        spc_after_pop(seg, (uint64_t)pf);
        PopKey k{ n->ss, n->g, n->f }; pops.push_back(k); if (recordAfterVerdict) after.push_back(k);
        for (Cell* d : dsts) if (d == n->ss) { solved = true; resolve(SP_END_SOLVED); return false; }
        if (n->f > maxCost) { exhausted = true; resolve(SP_END_EXHAUSTED); return false; }
        static const int dx[4] = { 1, -1, 0, 0 }, dz[4] = { 0, 0, 1, -1 };
        for (int i = 0; i < 4; i++) {
            int x = n->ss->x + dx[i], z = n->ss->z + dz[i];
            if (x < 0 || z < 0 || x >= W || z >= H) continue;
            Cell* c = cell(x, z); if (c->wall || closed.count(c)) continue;
            float g = n->g + 1.0f + 0.25f * (float)((x * 7 + z * 3) % 3);   // uneven costs: ties and g improvements happen
            auto it = openLookup.find(c);
            if (it != openLookup.end()) {
                if (g < it->second->g) { it->second->g = g; it->second->f = g + h(x, z); it->second->parent = n; heapDirty = true; }
                continue;
            }
            Node* m = make(c, n, g); open.push_back(m); openLookup[c] = m;
            if (!heapDirty) std::push_heap(open.begin(), open.end(), cmp);
        }
        return true;
    }
};

int main(int argc, char** argv) {
    const int trials = argc > 1 ? atoi(argv[1]) : 4000;
    const unsigned seed = argc > 2 ? (unsigned)atoi(argv[2]) : 1u;
    std::mt19937 rng(seed);
    long counts[SP_N] = {}; long falseSkip = 0, checked = 0, nearN = 0, farN = 0, eqNear = 0, eqFar = 0;
    for (int t = 0; t < trials; t++) {
        g_cells.assign((size_t)W * H, Cell{});
        for (int z = 0; z < H; z++) for (int x = 0; x < W; x++) { Cell* c = cell(x, z); c->x = x; c->z = z; c->wall = (rng() % 100) < 18; }
        Cell* src = cell(W / 2, H / 2); src->wall = false;
        std::vector<Cell*> d0;
        int nd = 1 + (int)(rng() % 3);
        for (int i = 0; i < nd; i++) { Cell* c = cell((int)(rng() % W), (int)(rng() % H)); c->wall = false; d0.push_back(c); }
        const int K = 20 + (int)(rng() % 300), M = 300;
        // the new destination: near the explored area (likely changes h) or far beyond every scored node (likely does not)
        const bool nearX = (rng() % 2) == 0;
        Cell* X;
        if (nearX) X = cell(std::min(W - 1, src->x + (int)(rng() % 9) - 4 + 2), std::min(H - 1, src->z + (int)(rng() % 9) - 4));
        else X = cell((rng() % 2) ? 0 : W - 1, (rng() % 2) ? 0 : H - 1);   // a far corner
        X->wall = false;
        auto prepare = [&](Search& s) { s.src = src; s.dsts = d0; for (int i = 0; i < K; i++) if (!s.step()) return false; return true; };
        Search C, R;
        if (!prepare(C) || !prepare(R)) { t--; continue; }   // ended before K steps: draw another case
        nearX ? nearN++ : farN++;
        const size_t base = C.pops.size();
        C.dsts.push_back(X);                               // (a) continuation: no restart
        for (int i = 0; i < M + 2000 && C.step(); i++) {}
        R.dsts.push_back(X);                               // (b) restart: the probe compares
        R.restart();
        for (int i = 0; i < 5000 && R.step(); i++) if (R.verdict >= 0 && R.after.size() >= (size_t)M) break;
        if (R.verdict < 0) R.verdict = R.tgt.active ? SP_INT_DESTROYED : R.verdict;   // never reached (counted as interrupted)
        if (R.verdict >= 0) counts[R.verdict]++;
        if (R.verdict == SP_EQUIV) {
            checked++; nearX ? eqNear++ : eqFar++;
            std::vector<PopKey> cont(C.pops.begin() + (long)base, C.pops.end());
            size_t n = std::min(cont.size(), R.after.size());
            bool same = cont.size() == R.after.size() || n >= (size_t)M;   // both ran on, or ended at the same pop
            for (size_t i = 0; i < n && same; i++) same = cont[i] == R.after[i];
            if (!same) {
                falseSkip++;
                if (falseSkip <= 5) printf("FALSE SKIP: trial %d K %d near %d, continuation %zu pops, restart-after %zu pops\n", t, K, (int)nearX, cont.size(), R.after.size());
            }
        }
    }
    // ---- astar_skip_probe=2: region hash + baseline table (no false "identical"; padding ignored; any field change seen)
    long rcFalseIdent = 0, rcIdent = 0, rcMissedIdent = 0, hashBad = 0, rcOps = 0;
    {
        auto cubes = [&](int n, std::vector<uint8_t>& buf) {
            buf.assign((size_t)n * 0x38, 0);
            for (int i = 0; i < n; i++) {
                double* d = (double*)(buf.data() + i * 0x38);
                for (int k = 0; k < 6; k++) d[k] = (double)(int)(rng() % 64) - 32.0;
                *(uint32_t*)(buf.data() + i * 0x38 + 0x30) = rng() % 4;
                *(uint32_t*)(buf.data() + i * 0x38 + 0x34) = rng();          // padding: garbage
            }
        };
        for (int t = 0; t < 20000; t++) {                  // hash properties
            std::vector<uint8_t> a, b; cubes(1 + (int)(rng() % 5), a); b = a;
            const uint64_t B = (uint64_t)b.data();
            for (size_t i = 0; i < b.size() / 0x38; i++) *(uint32_t*)(b.data() + i * 0x38 + 0x34) = rng();   // other padding
            if (spc_region_hash((uint64_t)a.data(), (uint64_t)a.data() + a.size()) != spc_region_hash(B, B + b.size())) hashBad++;
            const size_t c = rng() % (b.size() / 0x38); const int f = (int)(rng() % 7);
            if (f < 6) ((double*)(b.data() + c * 0x38))[f] += 1.0; else *(uint32_t*)(b.data() + c * 0x38 + 0x30) ^= 1u;
            if (spc_region_hash((uint64_t)a.data(), (uint64_t)a.data() + a.size()) == spc_region_hash(B, B + b.size())) hashBad++;
        }
        std::vector<RcSlot> tab((size_t)1 << kRcBits);
        std::unordered_map<uint64_t, uint64_t> model;      // exact: last hash per destination
        std::vector<uint64_t> dsts;
        for (int i = 0; i < 400000; i++) dsts.push_back(0x100000000ull + (uint64_t)i * 0x40);   // more than the slots: collisions
        for (int op = 0; op < 3000000; op++, rcOps++) {
            const uint64_t d = dsts[rng() % dsts.size()];
            const bool added = model.find(d) == model.end() || (rng() % 50) == 0;
            const uint64_t h = (rng() % 3) ? (model.count(d) ? model[d] : 1 + (rng() % 1000)) : 1 + (rng() % 1000);   // often unchanged
            const int cls = spc_rc_classify(tab.data(), d, h, added);
            const bool trulySame = !added && model.count(d) && model[d] == h;
            if (cls == DRC_IDENT) { rcIdent++; if (!trulySame) rcFalseIdent++; }
            else if (trulySame) rcMissedIdent++;           // allowed (a collision lost the baseline), only counted
            model[d] = h;
        }
    }
    printf("region probe: %ld hash property failures; table %ld ops, %ld identical, FALSE IDENTICAL %ld, missed (collisions) %ld\n",
           hashBad, rcOps, rcIdent, rcFalseIdent, rcMissedIdent);
    static const char* const names[SP_N] = { "EQUIVALENT", "diverged: pops", "diverged: open heap", "diverged: cost bound", "diverged: heap flags",
                                             "ended early: solved", "ended early: exhausted", "interrupted: dst change", "interrupted: restart",
                                             "never reached" };
    printf("skip probe offline test: %d trials (seed %u), new destination near %ld / far %ld\n", trials, seed, nearN, farN);
    for (int k = 0; k < SP_N; k++) if (counts[k]) printf("  %-24s %ld\n", names[k], counts[k]);
    printf("  equivalent: near %ld, far %ld; checked against the continuation %ld, FALSE SKIPS %ld\n", eqNear, eqFar, checked, falseSkip);
    const bool ok = falseSkip == 0 && counts[SP_EQUIV] > 0 && (counts[SP_DIV_POPS] + counts[SP_DIV_OPEN]) > 0 &&
                    hashBad == 0 && rcFalseIdent == 0 && rcIdent > 0;
    printf("%s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
