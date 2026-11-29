// Offline test for native\hook\astar_waste_core.h (astar_waste_probe): a mini A* with the engine's node / pathfinder field
// layout (the one of skip_probe_test.cpp). Per trial: search A runs from S to the destinations and ends (cancelled after K pops,
// solved, or cost bound); the world may change (walls flipped near the explored area, far from it, or none); then a fresh
// search B with the same key runs and the probe classifies it against A's snapshot, as the hook does.
// Pass:
//   - cancel: every EXACT verdict is followed by the same pops in B as in A's continuation (A resumed in the current world)
//     -> a park + resume would have been exact;
//   - solved / cost bound: every EXACT verdict has the same path (solved) or ends at the same pop (cost bound) as A;
//   - interrupted, prefix matched: B's pops so far really equal A's first pops up to the checkpoint;
//   - every class kind seen at least once where expected (EXACT both ways, diverged for changed worlds).
// Build: cl /nologo /std:c++17 /EHsc /O2 /W4 astar_waste_test.cpp   Run: astar_waste_test.exe [trials] [seed]
#include "../hook/astar_waste_core.h"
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
static std::vector<Cell> g_cells;
static Cell* cell(int x, int z) { return &g_cells[(size_t)z * W + x]; }
struct PopKey { Cell* c; float g, f; bool operator==(const PopKey& o) const { return c == o.c && g == o.g && f == o.f; } };

struct Search {
    alignas(16) uint8_t pf[0x300] = {};
    std::vector<Node*> open; std::unordered_map<Cell*, Node*> closed, openLookup; std::deque<Node> pool;
    std::vector<Cell*> dsts; Cell* src = nullptr; float costCap = 1e9f;
    bool pending = true, solved = false, exhausted = false, costBound = false, heapDirty = false;
    uint32_t steps = 0; float maxCost = 0; Node* goal = nullptr;
    SpSeg seg; SpTarget unused; AwPf aw; int verdict = -1;
    std::vector<PopKey> pops; std::vector<uint64_t> hashes;   // every pop, and the segment hash after it
    static bool cmp(Node* a, Node* b) { return a->f > b->f; }
    float h(int x, int z) const {
        float best = 3.4e38f;
        for (Cell* d : dsts) { float dx = (float)(d->x - x), dz = (float)(d->z - z); float v = std::sqrt(dx * dx + dz * dz); if (v < best) best = v; }
        return best;
    }
    void sync() {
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
        maxCost = std::min(costCap, std::max(1024.0f, 20.0f * (s->f - s->g)));
        open.push_back(s); openLookup[src] = s; steps = 0; pending = false;
    }
    // the probe's per-pop work, as hk_pf_pop + aw_before_pop do it (the key match is the trial's own: same S, same dsts)
    void probe_before_pop() {
        sync();
        spc_before_pop(seg, unused, (uint64_t)pf, steps);
        if (seg.popN == 0) aw.ck.n = 0;
        awc_checkpoint(aw.ck, seg);
        if (aw.tgt && seg.popN == aw.snap.n) { verdict = awc_at_n(aw.tgtKind, aw.snap, seg, (uint64_t)pf); aw.tgt = false; }
    }
    void probe_end(int endKind) { if (aw.tgt) { sync(); verdict = awc_at_end(aw.tgtKind, aw.snap, seg, aw.ck, endKind); aw.tgt = false; } }
    bool step() {
        if (solved || exhausted) return false;
        steps++;
        if (pending) reseed();
        if (heapDirty) { std::make_heap(open.begin(), open.end(), cmp); heapDirty = false; }   // engine: in the step, before the pop call
        if (open.empty()) { exhausted = true; probe_end(-2); return false; }
        probe_before_pop();                                // the hook runs at PopClosestOpenNode entry (0xB47F70 has no re-heapify)
        std::pop_heap(open.begin(), open.end(), cmp); Node* n = open.back(); open.pop_back();
        openLookup.erase(n->ss); closed[n->ss] = n;
        *(uint64_t*)(pf + 0x2D8) = (uint64_t)n;
        spc_after_pop(seg, (uint64_t)pf); hashes.push_back(seg.popHash);
        pops.push_back(PopKey{ n->ss, n->g, n->f });
        for (Cell* d : dsts) if (d == n->ss) { solved = true; goal = n; probe_end(AWK_SOLVED); return false; }
        if (n->f > maxCost) { exhausted = true; costBound = true; probe_end(AWK_COSTBOUND); return false; }
        static const int dx[4] = { 1, -1, 0, 0 }, dz[4] = { 0, 0, 1, -1 };
        for (int i = 0; i < 4; i++) {
            int x = n->ss->x + dx[i], z = n->ss->z + dz[i];
            if (x < 0 || z < 0 || x >= W || z >= H) continue;
            Cell* c = cell(x, z); if (c->wall || closed.count(c)) continue;
            float g = n->g + 1.0f + 0.25f * (float)((x * 7 + z * 3) % 3);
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
    std::vector<Cell*> path() const { std::vector<Cell*> p; for (Node* n = goal; n; n = n->parent) p.push_back(n->ss); return p; }
};

int main(int argc, char** argv) {
    const int trials = argc > 1 ? atoi(argv[1]) : 6000;
    const unsigned seed = argc > 2 ? (unsigned)atoi(argv[2]) : 1u;
    std::mt19937 rng(seed);
    long cnt[AWK_N][3][AW_N] = {};                         // prev kind x world change (0 none, 1 far, 2 near) x class
    long falseExact = 0, falseMatch = 0, exactChecked = 0, matchChecked = 0, ckBad = 0;
    for (int t = 0; t < trials; t++) {
        g_cells.assign((size_t)W * H, Cell{});
        for (int z = 0; z < H; z++) for (int x = 0; x < W; x++) { Cell* c = cell(x, z); c->x = x; c->z = z; c->wall = (rng() % 100) < 18; }
        Cell* src = cell(W / 2, H / 2); src->wall = false;
        std::vector<Cell*> d0; const int nd = 1 + (int)(rng() % 3);
        for (int i = 0; i < nd; i++) { Cell* c = cell((int)(rng() % W), (int)(rng() % H)); c->wall = false; d0.push_back(c); }
        const int kind = (int)(rng() % AWK_N);
        const float cap = kind == AWK_COSTBOUND ? 6.0f + (float)(rng() % 20) : 1e9f;
        Search A; A.src = src; A.dsts = d0; A.costCap = cap;
        const int K = 5 + (int)(rng() % 400);
        AwSnap snap;
        if (kind == AWK_CANCEL) {
            int i = 0; for (; i < K && A.step(); i++) {}
            if (i < K || A.seg.popN == 0) { t--; continue; }
            A.sync(); awc_snap(snap, A.seg, A.aw.ck, (uint64_t)A.pf, true);   // the state before the removal
        } else {
            for (int i = 0; i < 20000 && A.step(); i++) {}
            if (kind == AWK_SOLVED && !A.solved) { t--; continue; }
            if (kind == AWK_COSTBOUND && !A.costBound) { t--; continue; }
            A.sync(); awc_snap(snap, A.seg, A.aw.ck, (uint64_t)A.pf, false);
        }
        for (int k = 0; k < A.aw.ck.n; k++) if (A.aw.ck.h[k] != A.hashes[((size_t)1 << k) - 1]) ckBad++;   // checkpoint k = hash after 2^k pops
        // world change: none, far from the explored area, or near / inside it
        const int change = (int)(rng() % 3);
        if (change) {
            for (int i = 0; i < 6; i++) {
                Cell* c;
                if (change == 1) c = cell((rng() % 2) ? (int)(rng() % 3) : W - 1 - (int)(rng() % 3), (rng() % 2) ? (int)(rng() % 3) : H - 1 - (int)(rng() % 3));
                else { auto it = A.closed.begin(); std::advance(it, (long)(rng() % std::max<size_t>(1, A.closed.size()))); c = it->first;
                       const int ox = (int)(rng() % 3) - 1, oz = (int)(rng() % 3) - 1; c = cell(std::clamp(c->x + ox, 0, W - 1), std::clamp(c->z + oz, 0, H - 1)); }
                if (c == src || std::find(d0.begin(), d0.end(), c) != d0.end()) continue;
                c->wall = !c->wall;
            }
        }
        // B: fresh search, same key; the probe compares it with A's snapshot
        Search B; B.src = src; B.dsts = d0; B.costCap = cap;
        B.aw.tgt = true; B.aw.tgtKind = (uint8_t)kind; B.aw.snap = snap;
        const bool interrupt = (rng() % 4) == 0;
        const int stopAt = interrupt ? 1 + (int)(rng() % std::max<uint32_t>(1, snap.n)) : 1 << 30;
        int bs = 0;
        for (; bs < 30000 && B.verdict < 0 && B.step(); bs++) if ((int)B.seg.popN >= stopAt && B.aw.tgt) { B.probe_end(-1); break; }
        if (B.verdict < 0 && B.aw.tgt) B.probe_end(-1);
        if (B.verdict < 0) { t--; continue; }
        cnt[kind][change][B.verdict]++;
        if (B.verdict == AW_EXACT) {
            exactChecked++;
            bool same = true;
            if (kind == AWK_CANCEL) {                      // A resumed in the current world vs B going on
                Search& R = A; const size_t base = R.pops.size(), bBase = snap.n;   // (the verdict came inside B.step: B already made pop N+1)
                for (int i = 0; i < 3000 && R.step(); i++) {}
                for (int i = 0; i < 3000 && B.step(); i++) {}
                std::vector<PopKey> ra(R.pops.begin() + (long)base, R.pops.end()), rb(B.pops.begin() + (long)bBase, B.pops.end());
                same = ra.size() == rb.size() || (ra.size() >= 3000 && rb.size() >= 3000);
                for (size_t i = 0; same && i < std::min(ra.size(), rb.size()); i++) same = ra[i] == rb[i];
                same = same && R.solved == B.solved && (!R.solved || R.path() == B.path());
            } else if (kind == AWK_SOLVED) same = B.solved && A.path() == B.path();
            else same = B.costBound && B.pops.size() == A.pops.size();
            if (!same && ++falseExact <= 5) printf("FALSE EXACT: trial %d kind %s change %d K %d N %u\n", t, kAwKindName[kind], change, K, snap.n);
        }
        if (B.verdict == AW_INT_MATCH) {                   // B's pops so far equal A's first pops (up to its length)
            matchChecked++;
            const int k = (int)std::min(A.aw.ck.n, B.aw.ck.n) - 1;   // the checkpoint the verdict used
            const size_t pw = k >= 0 ? (size_t)1 << k : 0;
            bool same = true; for (size_t i = 0; i < pw && same; i++) same = A.pops[i] == B.pops[i];
            if (!same && ++falseMatch <= 5) printf("FALSE PREFIX MATCH: trial %d kind %s\n", t, kAwKindName[kind]);
        }
    }
    static const char* const chg[3] = { "no change", "far change", "near change" };
    printf("astar_waste offline test: %d trials (seed %u)\n", trials, seed);
    for (int k = 0; k < AWK_N; k++) for (int c = 0; c < 3; c++) {
        printf("  %-10s %-11s:", kAwKindName[k], chg[c]);
        for (int v = 0; v < AW_N; v++) if (cnt[k][c][v]) printf("  %s %ld", kAwClassName[v], cnt[k][c][v]);
        printf("\n");
    }
    printf("  exact verdicts checked %ld, FALSE EXACT %ld; prefix matches checked %ld, FALSE MATCH %ld; checkpoint count errors %ld\n",
           exactChecked, falseExact, matchChecked, falseMatch, ckBad);
    bool seen = true;
    for (int k = 0; k < AWK_N; k++) seen = seen && cnt[k][0][AW_EXACT] > 0;                 // unchanged world: reuse is exact
    seen = seen && (cnt[AWK_CANCEL][2][AW_DIV_POPS] + cnt[AWK_CANCEL][2][AW_DIV_OPEN]) > 0;   // changed near: diverges
    const bool ok = falseExact == 0 && falseMatch == 0 && ckBad == 0 && seen && exactChecked > 0;
    printf("%s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
