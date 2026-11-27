// region_iter_test.cpp - offline check of region_iter_fix's step (stonehearth_expanded.cpp, ri_step) against a replica of the engine's
// csg point iterator step 0x36C420 (decompile: z, then x, then y, then the next cube; a point is skipped while ANY earlier cube
// contains it). The replica tests every earlier cube; ri_step only the earlier cubes whose box can hold a visited point of the
// current cube. Random regions: overlapping, duplicated, degenerate (min >= max on an axis), negative coordinates.
// The in-game verify mode (region_iter_fix=2) compares against the engine's real step.
// Build: cl /nologo /O2 /EHsc /std:c++17 region_iter_test.cpp
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <vector>
#include <random>

struct RegIt { uint8_t finished; uint8_t pad_[3]; uint32_t cube; const uint8_t* region; int c[7]; int pos[3]; };
static const uint32_t RI_MAXN = 1024;
struct RiCtx { uint32_t n = 0; int cubes[RI_MAXN][7]; uint32_t relStart[RI_MAXN + 1]; std::vector<uint16_t> rel; };

static inline bool ri_contains(const int* b, const int* p) {
    return b[0] <= p[0] && p[0] < b[3] && b[1] <= p[1] && p[1] < b[4] && b[2] <= p[2] && p[2] < b[5];
}
// --- copy of the hook's step ---
static void ri_step(RegIt* it, const RiCtx& c) {
    for (;;) {
        if (++it->pos[2] < it->c[5]) goto check;
        it->pos[2] = it->c[2];
        if (++it->pos[0] < it->c[3]) goto check;
        it->pos[2] = it->c[2]; it->pos[0] = it->c[0];
        if (++it->pos[1] < it->c[4]) goto check;
        if (++it->cube >= c.n) { it->finished = 1; return; }
        memcpy(it->c, c.cubes[it->cube], sizeof(it->c));
        it->pos[0] = it->c[0]; it->pos[1] = it->c[1]; it->pos[2] = it->c[2];
    check:
        if (it->cube == 0) return;
        {
            bool dup = false;
            const uint16_t* r = c.rel.data();
            for (uint32_t j = c.relStart[it->cube], e = c.relStart[it->cube + 1]; j < e; j++)
                if (ri_contains(c.cubes[r[j]], it->pos)) { dup = true; break; }
            if (!dup) return;
        }
    }
}
// --- copy of the hook's cache build (relevance lists) ---
static void build(RiCtx& c) {
    c.rel.clear();
    for (uint32_t k = 0; k < c.n; k++) {
        int* q = c.cubes[k];
        int vmax[3] = { q[3] > q[0] ? q[3] : q[0] + 1, q[4] > q[1] ? q[4] : q[1] + 1, q[5] > q[2] ? q[5] : q[2] + 1 };
        c.relStart[k] = (uint32_t)c.rel.size();
        for (uint32_t i = 0; i < k; i++) {
            const int* o = c.cubes[i];
            if (o[0] < vmax[0] && o[3] > q[0] && o[1] < vmax[1] && o[4] > q[1] && o[2] < vmax[2] && o[5] > q[2]) c.rel.push_back((uint16_t)i);
        }
    }
    c.relStart[c.n] = (uint32_t)c.rel.size();
}
// --- replica of the engine's step (0x36C420) ---
static void eng_step(RegIt* it, const RiCtx& c) {
    for (;;) {
        bool next = false;
        if (++it->pos[2] < it->c[5]) {}
        else {
            it->pos[2] = it->c[2];
            if (++it->pos[0] < it->c[3]) {}
            else {
                it->pos[2] = it->c[2]; it->pos[0] = it->c[0];
                if (++it->pos[1] < it->c[4]) {}
                else next = true;
            }
        }
        if (next) {
            it->cube++;
            if (c.n <= it->cube) { it->finished = 1; return; }
            memcpy(it->c, c.cubes[it->cube], sizeof(it->c));
            it->pos[0] = it->c[0]; it->pos[1] = it->c[1]; it->pos[2] = it->c[2];
        }
        if (it->cube == 0) return;
        uint32_t i = 0;
        for (; i < it->cube; i++) if (ri_contains(c.cubes[i], it->pos)) break;
        if (i == it->cube) return;                     // in no earlier cube: a new point
    }
}

int main() {
    std::mt19937_64 rng(12345);
    static RiCtx c;
    uint64_t regions = 0, steps = 0, mism = 0, relTotal = 0, pairTotal = 0;
    for (int t = 0; t < 200000; t++) {
        uint32_t n = 1 + (uint32_t)(rng() % (t % 50 == 0 ? 200 : 12));
        int span = 1 + (int)(rng() % 24);
        for (uint32_t k = 0; k < n; k++) {
            int* q = c.cubes[k];
            if (k && rng() % 8 == 0) { memcpy(q, c.cubes[rng() % k], 28); continue; }   // exact duplicate cube
            for (int a = 0; a < 3; a++) {
                int lo = (int)(rng() % (2 * span)) - span;
                int len = (int)(rng() % 7) - (rng() % 6 == 0 ? 3 : 0);                 // sometimes degenerate / inverted
                q[a] = lo; q[3 + a] = lo + len;
            }
            q[6] = (int)(rng() % 5);
        }
        c.n = n;
        build(c);
        relTotal += c.rel.size(); pairTotal += (uint64_t)n * (n - 1) / 2;
        RegIt a{}, b{};
        a.cube = 0; memcpy(a.c, c.cubes[0], 28); a.pos[0] = a.c[0]; a.pos[1] = a.c[1]; a.pos[2] = a.c[2];
        b = a;
        regions++;
        for (int s = 0; s < 100000 && !a.finished; s++) {
            eng_step(&a, c); ri_step(&b, c); steps++;
            if (memcmp(&a, &b, sizeof(a))) {
                if (++mism <= 10) printf("MISMATCH region %llu step %d: eng fin %d cube %u (%d %d %d) ours fin %d cube %u (%d %d %d)\n",
                    (unsigned long long)regions, s, a.finished, a.cube, a.pos[0], a.pos[1], a.pos[2], b.finished, b.cube, b.pos[0], b.pos[1], b.pos[2]);
                break;
            }
        }
    }
    printf("%llu regions, %llu steps compared, %llu mismatches; earlier-cube checks kept %.1f %% of all pairs\n",
           (unsigned long long)regions, (unsigned long long)steps, (unsigned long long)mism, pairTotal ? 100.0 * relTotal / pairTotal : 0.0);
    return mism ? 1 : 0;
}
