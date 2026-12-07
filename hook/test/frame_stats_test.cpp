// Offline test for the render probe's frame statistics (hook\src\frame_stats_core.h: frame_clock / client_phases).
// Percentiles (nearest rank, gfx_diag's rule), "1 % low" / "0.1 % low" FPS, the exact summary and the whole-run
// histogram (0.01 ms bins + exact frames >= 250 ms) against the exact numbers. Exit code 0 = every check passed.
#include <cmath>
#include <cstdio>
#include <vector>
#include "frame_stats_core.h"

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)
static bool near(double a, double b, double tol) { return std::fabs(a - b) <= tol; }

int main() {
    using namespace frstat;
    // percentiles: 1..100 ms -> rank floor(q * n)
    std::vector<float> v; for (int i = 1; i <= 100; i++) v.push_back((float)i);
    CHECK(pct_sorted(v.data(), v.size(), 0.50) == 51.0f, "p50 of 1..100 = v[50] = 51 (got %.1f)", pct_sorted(v.data(), v.size(), 0.50));
    CHECK(pct_sorted(v.data(), v.size(), 0.95) == 96.0f, "p95 of 1..100 = 96");
    CHECK(pct_sorted(v.data(), v.size(), 0.99) == 100.0f, "p99 of 1..100 = v[99] = 100");
    CHECK(pct_sorted(v.data(), v.size(), 1.00) == 100.0f, "p100 clamps to the last value");
    CHECK(pct_sorted(v.data(), 1, 0.99) == 1.0f, "one value: every percentile is it");
    CHECK(pct_sorted(v.data(), 0, 0.5) == 0.0f, "no values: 0");

    // 1 % low: 99 frames of 10 ms + one of 40 ms -> the slowest 1 frame -> 25 fps
    std::vector<float> a(99, 10.0f); a.push_back(40.0f);
    CHECK(near(low_fps_sorted(a.data(), a.size(), 0.01), 25.0, 1e-9), "1%% low of 99x10 ms + 40 ms = 25 fps (got %.3f)", low_fps_sorted(a.data(), a.size(), 0.01));
    // 250 frames: the slowest 2 (40 + 20 ms) -> 1000 / 30 = 33.33 fps
    std::vector<float> b(248, 5.0f); b.push_back(20.0f); b.push_back(40.0f);
    CHECK(near(low_fps_sorted(b.data(), b.size(), 0.01), 1000.0 / 30.0, 1e-9), "1%% low of 250 frames = mean of the slowest 2 (got %.3f)", low_fps_sorted(b.data(), b.size(), 0.01));
    // fewer than 100 frames: still the single slowest frame
    std::vector<float> c(49, 8.0f); c.push_back(16.0f);
    CHECK(near(low_fps_sorted(c.data(), c.size(), 0.01), 62.5, 1e-9), "50 frames: 1%% low = the slowest frame (62.5 fps)");
    CHECK(low_fps_sorted(c.data(), 0, 0.01) == 0.0, "no frames: 0 fps");

    // exact summary
    std::vector<float> s1 = { 10, 10, 10, 10, 60, 40, 10, 10, 10, 30 };   // sum 200 ms
    Summary s = summarize(s1, 0.2);
    CHECK(s.frames == 10 && near(s.fps, 50.0, 1e-9), "summary: 10 frames in 0.2 s = 50 fps (got %.3f)", s.fps);
    CHECK(near(s.meanMs, 20.0, 1e-9), "summary: mean 20 ms");
    CHECK(s.p50 == 10.0f && s.p99 == 60.0f && s.maxMs == 60.0, "summary: p50 10, p99 60, max 60 (got %.1f %.1f %.1f)", s.p50, s.p99, s.maxMs);
    CHECK(s.over33 == 2 && s.over50 == 1, "summary: 2 frames over 33.3 ms, 1 over 50 ms (got %zu %zu)", s.over33, s.over50);
    CHECK(near(s.low1, 1000.0 / 60.0, 1e-9), "summary: 1%% low = the 60 ms frame");
    std::vector<float> none; Summary s0 = summarize(none, 1.0);
    CHECK(s0.frames == 0 && s0.fps == 0.0 && s0.low1 == 0.0, "summary of nothing = zeros");

    // histogram vs exact, on a long pseudo-random run with spikes (incl. frames >= 250 ms kept exactly)
    Hist h; std::vector<float> all;
    uint32_t x = 12345;
    for (int i = 0; i < 200000; i++) {
        x = x * 1664525u + 1013904223u;
        float ms = 4.0f + (float)(x >> 8) / (float)(1u << 24) * 10.0f;          // 4..14 ms
        if (i % 997 == 0) ms = 35.0f + (float)(i % 13);                          // spikes
        if (i % 50021 == 7) ms = 300.0f + (float)(i % 7);                        // > 250 ms (hitches)
        h.add(ms); all.push_back(ms);
    }
    double secs = h.sum / 1000.0;
    Summary ex = summarize(all, secs);
    Summary hs = h.summary(secs);
    CHECK(hs.frames == ex.frames, "hist: frame count");
    CHECK(near(hs.fps, ex.fps, 1e-6), "hist: fps (%.4f vs %.4f)", hs.fps, ex.fps);
    CHECK(near(hs.p50, ex.p50, 0.0051) && near(hs.p95, ex.p95, 0.0051) && near(hs.p99, ex.p99, 0.0051),
          "hist: p50/p95/p99 within half a bin (%.4f/%.4f/%.4f vs %.4f/%.4f/%.4f)", hs.p50, hs.p95, hs.p99, ex.p50, ex.p95, ex.p99);
    CHECK(near(hs.maxMs, ex.maxMs, 1e-6), "hist: max is the exact long frame (%.3f vs %.3f)", hs.maxMs, ex.maxMs);
    CHECK(near(hs.low1, ex.low1, ex.low1 * 0.001) && near(hs.low01, ex.low01, ex.low01 * 0.001),
          "hist: 1%% / 0.1%% low within 0.1 %% (%.3f/%.3f vs %.3f/%.3f)", hs.low1, hs.low01, ex.low1, ex.low01);
    CHECK(hs.over33 == ex.over33 && hs.over50 == ex.over50, "hist: frames over 33 / 50 ms (%zu/%zu vs %zu/%zu)", hs.over33, hs.over50, ex.over33, ex.over50);
    // ranks around the exact-value tail
    Hist t; t.add(1.004f); t.add(300.0f); t.add(400.0f);
    CHECK(near(t.pct(0.99), 400.0, 1e-9) && near(t.pct(0.5), 300.0, 1e-9) && near(t.pct(0.0), 1.005, 1e-9), "hist: ranks cross into the exact tail");
    CHECK(near(t.low_fps(0.01), 2.5, 1e-9), "hist: 1%% low of 3 frames = the 400 ms one (2.5 fps)");
    t.clear();
    CHECK(t.n == 0 && t.summary(0).frames == 0 && t.max_ms() == 0.0 && t.big.empty(), "hist: clear");

    printf("%d checks, %d failed\n", g_checks, g_fail);
    return g_fail ? 1 : 0;
}
