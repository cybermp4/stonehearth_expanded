// Offline test for msgs_probe's zone pairing and per-second worst-frame statistics (hook\src\msgs_zone_core.h).
// Exit code 0 = every check passed.
#include <cmath>
#include <cstdio>
#include "msgs_zone_core.h"

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

using namespace mzone;

static const void* S(uintptr_t a) { return (const void*)(0x1000 + a * 0x40); }

int main() {
    // ---- nested begin / end pairs: process msgs > read queue > update object (x2) > end update
    {
        Stack z; Entry e{};
        CHECK(z.top_row() == -1, "empty stack: no top row");
        z.push(S(0), 10, 100); z.push(S(1), 11, 110);
        CHECK(z.top_row() == 11, "top row = the innermost zone");
        z.push(S(2), 12, 120);
        CHECK(z.pop(S(2), e) && e.row == 12 && e.t0 == 120 && z.n == 2, "update object ends: its own entry");
        z.push(S(2), 12, 130);                             // the next object's scope at the same stack address
        CHECK(z.pop(S(2), e) && e.t0 == 130 && z.top_row() == 11, "second object: the new entry");
        CHECK(z.pop(S(1), e) && e.row == 11 && z.top_row() == 10, "read queue ends");
        z.push(S(3), 13, 140);
        CHECK(z.pop(S(3), e) && e.row == 13, "end update ends");
        CHECK(z.pop(S(0), e) && e.row == 10 && e.t0 == 100 && z.n == 0, "process msgs ends: stack empty");
        CHECK(z.unpaired == 0 && z.strayEnds == 0 && z.overflow == 0, "clean pairs: no counts (%llu %llu %llu)",
              (unsigned long long)z.unpaired, (unsigned long long)z.strayEnds, (unsigned long long)z.overflow);
    }
    // ---- an outer end before inner ends: the inner entries are dropped and counted
    {
        Stack z; Entry e{};
        z.push(S(0), 1, 0); z.push(S(1), 2, 1); z.push(S(2), 3, 2); z.push(S(3), 4, 3);
        CHECK(z.pop(S(1), e) && e.row == 2 && z.n == 1 && z.unpaired == 2, "outer end drops 2 inner entries (n %d, unpaired %llu)", z.n,
              (unsigned long long)z.unpaired);
        CHECK(z.top_row() == 1, "the stack continues below the ended scope");
        CHECK(!z.pop(S(2), e) && z.strayEnds == 1 && z.n == 1, "a dropped scope's late end: stray, nothing popped");
        CHECK(!z.pop(S(9), e) && z.strayEnds == 2, "an end never begun: stray");
    }
    // ---- the same address twice on the stack: the innermost one ends first
    {
        Stack z; Entry e{};
        z.push(S(5), 1, 10); z.push(S(6), 2, 20); z.push(S(5), 3, 30);
        CHECK(z.pop(S(5), e) && e.row == 3 && e.t0 == 30 && z.n == 2 && z.unpaired == 0, "innermost of two equal addresses");
        CHECK(z.pop(S(5), e) && e.row == 1 && z.n == 0 && z.unpaired == 1, "then the outer one (drops the one between)");
    }
    // ---- full stack: begins are not tracked, counted; reset
    {
        Stack z; Entry e{};
        for (int i = 0; i < Stack::kMax; i++) CHECK(z.push(S(i), i, i), "push %d", i);
        CHECK(!z.push(S(99), 99, 99) && z.overflow == 1 && z.n == Stack::kMax, "the 33rd begin: not tracked, overflow counted");
        CHECK(z.pop(S(Stack::kMax - 1), e) && e.row == Stack::kMax - 1, "the last tracked one still pairs");
        z.reset();
        CHECK(z.n == 0 && z.top_row() == -1 && z.overflow == 1, "reset empties the stack, keeps the counts");
    }
    // ---- per-second worst frames
    {
        SecWorst w;
        const float v[] = { 5.0f, 1.0f, 9.0f, 3.0f, 7.0f, 2.0f, 8.0f, 4.0f, 6.0f, 10.0f };   // 1..10 in no order
        for (float x : v) w.add(x);
        SecWorst::Result r = w.get();
        CHECK(r.seconds == 10 && r.maxMs == 10.0f, "10 seconds, worst 10 ms");
        CHECK(r.p50 == 6.0f, "median of the seconds' worst frames (nearest rank, gfx_diag's rule): 6 (got %.1f)", r.p50);
        CHECK(r.p90 == 10.0f, "p90: 10 (got %.1f)", r.p90);
        SecWorst w2; for (int i = 1; i <= 20; i++) w2.add((float)i);
        SecWorst::Result r2 = w2.get();
        CHECK(r2.p50 == 11.0f && r2.p90 == 19.0f, "20 seconds: p50 11, p90 19 (got %.1f %.1f)", r2.p50, r2.p90);
        CHECK(w.v[0] == 5.0f, "get() leaves the stored order alone");
        SecWorst e; SecWorst::Result re = e.get();
        CHECK(re.seconds == 0 && re.maxMs == 0.0f && re.p50 == 0.0f && re.p90 == 0.0f, "no seconds: zeros");
        SecWorst c;
        for (size_t i = 0; i < SecWorst::kMaxSeconds; i++) c.add(1.0f);
        c.add(50.0f);
        SecWorst::Result rc = c.get();
        CHECK(c.v.size() == SecWorst::kMaxSeconds && rc.seconds == SecWorst::kMaxSeconds + 1, "the list stops at a day, seconds still counted");
        CHECK(rc.maxMs == 50.0f, "a worst frame after the cap still counts as the max");
    }
    printf("%d checks, %d failed\n", g_checks, g_fail);
    return g_fail ? 1 : 0;
}
