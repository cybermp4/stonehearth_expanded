// Offline test for the job pacing's pathfinding fairness (hook\src\job_fair_core.h, issue 19): the trim cap by the job
// phase's own length, the A* floor and the per-pathfinder skip streak. Exit code 0 = every check passed.
#include <cmath>
#include <cstdio>
#include "job_fair_core.h"

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)
static bool near(double a, double b) { return std::fabs(a - b) <= 1e-9; }

int main() {
    using namespace jobfair;
    // rule 1: fast PC (35 ms job phase): 25 % cap = 8.75, the 8 ms trim stays
    CHECK(near(effective_trim_ms(8.0, 25, 35.0), 8.0), "35 ms phase: trim stays 8 (got %.3f)", effective_trim_ms(8.0, 25, 35.0));
    CHECK(near(effective_trim_ms(8.0, 25, 32.0), 8.0), "32 ms phase: cap is exactly 8");
    // slow PC (12 ms job phase): 3 ms, not 8
    CHECK(near(effective_trim_ms(8.0, 25, 12.0), 3.0), "12 ms phase: trim 3 (got %.3f)", effective_trim_ms(8.0, 25, 12.0));
    CHECK(near(effective_trim_ms(8.0, 50, 12.0), 6.0), "50 %% cap of 12 ms = 6");
    CHECK(near(effective_trim_ms(8.0, 0, 12.0), 8.0), "pct 0 = the old fixed trim");
    CHECK(effective_trim_ms(0.0, 25, 35.0) == 0.0, "trim off stays off");
    CHECK(effective_trim_ms(8.0, 25, 0.0) == 0.0, "no phase time left: no trim");
    CHECK(effective_trim_ms(8.0, 25, -3.0) == 0.0, "phase started past its deadline: no trim");
    CHECK(effective_trim_ms(8.0, 25, std::nan("")) == 0.0, "unknown phase length: no trim");

    // rule 2
    Phase p;
    p.begin();
    CHECK(!p.starved(4.0), "no A* demand in this or the last phase: pacing applies");
    p.slice_ran(1.5);
    CHECK(p.starved(4.0), "A* had 1.5 of 4 ms: starved");
    CHECK(!p.starved(0.0), "floor 0 = rule off");
    p.slice_ran(2.5);
    CHECK(!p.starved(4.0), "A* had 4 ms: floor met (got %.2f ms)", p.astarMs);
    p.begin();
    CHECK(p.astarMs == 0.0, "a new phase starts at 0 ms");
    CHECK(p.starved(4.0), "A* ran last phase, nothing yet in this one: still has work, so starved");
    p.begin();
    CHECK(!p.starved(4.0), "two phases with no A* at all: no demand");
    p.slice_skipped();
    CHECK(p.starved(4.0), "a skipped slice is demand too");
    p.slice_ran(-1.0);
    CHECK(p.astarMs == 0.0, "a negative time is not counted");

    // rule 3
    Streaks s;
    const uint64_t a = 0x1000, b = 0x2000;
    CHECK(s.may_skip(a, 2), "1st skip of a: allowed");
    CHECK(s.may_skip(a, 2), "2nd skip of a: allowed");
    CHECK(!s.may_skip(a, 2), "3rd in a row: a runs instead");
    CHECK(s.may_skip(a, 2), "after it ran, a may be skipped again");
    CHECK(s.may_skip(b, 2), "b has its own streak");
    s.ran(a);
    CHECK(s.may_skip(a, 2) && s.may_skip(a, 2) && !s.may_skip(a, 2), "a ran normally: its streak starts over");
    Streaks off;
    bool all = true; for (int i = 0; i < 10; i++) all = all && off.may_skip(a, 0);
    CHECK(all, "skipMax 0 = always skip (old behaviour)");
    Streaks big;
    for (uint64_t i = 0; i < Streaks::kMax; i++) big.may_skip(0x10000 + i * 16, 3);
    CHECK(big.n.size() == Streaks::kMax, "map holds kMax entries");
    big.may_skip(0x9, 3);
    CHECK(big.n.size() == 1, "past kMax the map is cleared (got %zu)", big.n.size());

    printf("%d checks, %d failed\n", g_checks, g_fail);
    return g_fail ? 1 : 0;
}
