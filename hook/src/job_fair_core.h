// job_fair_core.h: pathfinding fairness for the job pacing (job_deadline_guard / job_budget_trim_ms), issue 19.
// Engine-free, so hook\test\job_fair_test.cpp checks it offline.
//
// Why: the pacing ends the server's job phase 8 ms before its 50 ms frame deadline and skips A* slices once that point has
// passed. On a fast PC the job phase has ~30-35 ms, so 8 ms is a quarter of it and costs no solves. On a slow PC the game
// tick eats most of the frame: with 12 ms left for jobs, a fixed 8 ms trim leaves 4 ms for every pathfinder in town. A
// crafter's ingredient search then times out before it finds a path (ACE marks the order stuck and retries ~2 game hours
// later), so it never builds its workshop. Three rules keep the speed gain on fast PCs and stop the starvation on slow ones:
//   1. job_trim_pct_max=P (> 0): the trim is at most P % of the time the job phase had when it started (deadline - start).
//   2. job_astar_floor_ms=F (> 0): while pathfinding has work (an A* slice ran or was skipped in this or the last phase)
//      and has had less than F ms in this phase, neither the trim nor the guard applies: the phase runs as stock.
//   3. job_guard_skip_max=N (> 0): a pathfinder the guard skipped N times in a row is not skipped the next time.
// 0 for any of them = the 1.1.0 behaviour for that rule.
#pragma once
#include <cstdint>
#include <unordered_map>

namespace jobfair {

// rule 1: the trim to apply this phase. cfgMs = job_budget_trim_ms (after the speed rule), pct = job_trim_pct_max,
// budgetMs = ms from the phase start to its deadline (<= 0 or NaN: unknown or none -> no trim when the cap is on)
inline double effective_trim_ms(double cfgMs, int pct, double budgetMs) {
    if (!(cfgMs > 0.0)) return 0.0;
    if (pct <= 0) return cfgMs;
    if (!(budgetMs > 0.0)) return 0.0;
    const double cap = budgetMs * (double)pct / 100.0;
    return cfgMs < cap ? cfgMs : cap;
}

// Per-phase state of rule 2 (server thread only)
struct Phase {
    double astarMs = 0.0;      // top-level (scheduler-driven) A* time in this phase
    bool astarSeen = false;    // a top-level A* slice ran or was skipped in this phase
    bool astarSeenLast = false;
    void begin() { astarSeenLast = astarSeen; astarSeen = false; astarMs = 0.0; }
    void slice_ran(double ms) { astarSeen = true; if (ms > 0.0) astarMs += ms; }
    void slice_skipped() { astarSeen = true; }
    // true = pathfinding has work and is below its floor: no trim, no guard skip
    bool starved(double floorMs) const {
        if (!(floorMs > 0.0)) return false;
        return (astarSeen || astarSeenLast) && astarMs < floorMs;
    }
};

// rule 3: consecutive guard skips per pathfinder (keyed by its address; a reused address only shortens one streak)
struct Streaks {
    std::unordered_map<uint64_t, uint32_t> n;
    static const size_t kMax = 4096;   // dead pathfinders are never erased: drop everything past this
    // the guard wants to skip pf: true = skip it (streak + 1), false = run it this time (streak reset)
    bool may_skip(uint64_t pf, int skipMax) {
        if (skipMax <= 0) return true;
        auto it = n.find(pf);
        if (it != n.end() && it->second >= (uint32_t)skipMax) { n.erase(it); return false; }
        if (it == n.end()) { if (n.size() >= kMax) n.clear(); n.emplace(pf, 1u); }
        else it->second++;
        return true;
    }
    void ran(uint64_t pf) { if (!n.empty()) n.erase(pf); }
};

}  // namespace jobfair
