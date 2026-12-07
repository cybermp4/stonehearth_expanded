// frame_stats_core.h: the frame-time statistics of the render probe (render_probe.h: frame_clock / client_phases).
// Engine-free, so hook\test\frame_stats_test.cpp checks it offline.
//
// Definitions (the same as gfx_diag's gfx_frames.tsv, gfx.h minute_stats, so both files compare one to one):
//   percentile q of n frame times sorted ascending = v[min(n - 1, floor(q * n))]
//   "1 % low" FPS = 1000 / (mean of the slowest max(1, n / 100) frame times); "0.1 % low" the same with n / 1000
//   fps = frames / seconds of the interval they cover
// Hist keeps a whole run / window without storing every frame: 0.01 ms bins up to kHistMs, exact values above it.
#pragma once
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <vector>

namespace frstat {

// q-th percentile of sorted ascending values (nearest rank, gfx_diag's rule)
inline float pct_sorted(const float* v, size_t n, double q) {
    if (!n) return 0.0f;
    double i = q * (double)n;
    size_t k = i >= (double)(n - 1) ? n - 1 : (size_t)i;
    return v[k];
}
// FPS of the slowest `frac` of the frames (at least one frame); 0 when there are none
inline double low_fps_sorted(const float* v, size_t n, double frac) {
    if (!n) return 0.0;
    size_t worst = (size_t)((double)n * frac);
    if (worst < 1) worst = 1;
    double sum = 0.0;
    for (size_t i = n - worst; i < n; i++) sum += v[i];
    return sum > 0.0 ? 1000.0 * (double)worst / sum : 0.0;
}

struct Summary {
    size_t frames = 0;
    double secs = 0.0, fps = 0.0, meanMs = 0.0, p50 = 0.0, p95 = 0.0, p99 = 0.0, maxMs = 0.0, low1 = 0.0, low01 = 0.0;
    size_t over33 = 0, over50 = 0;                          // frames longer than 33.3 / 50 ms (below 30 / 20 fps)
};

// exact summary of the frame times in v (sorted in place); secs = the wall time they cover
inline Summary summarize(std::vector<float>& v, double secs) {
    Summary s;
    s.frames = v.size(); s.secs = secs;
    if (v.empty()) return s;
    std::sort(v.begin(), v.end());
    double sum = 0.0;
    for (float f : v) { sum += f; if (f > 33.333f) s.over33++; if (f > 50.0f) s.over50++; }
    s.meanMs = sum / (double)v.size();
    s.fps = secs > 0.0 ? (double)v.size() / secs : 0.0;
    s.p50 = pct_sorted(v.data(), v.size(), 0.50);
    s.p95 = pct_sorted(v.data(), v.size(), 0.95);
    s.p99 = pct_sorted(v.data(), v.size(), 0.99);
    s.maxMs = v.back();
    s.low1 = low_fps_sorted(v.data(), v.size(), 0.01);
    s.low01 = low_fps_sorted(v.data(), v.size(), 0.001);
    return s;
}

// Whole run / window histogram: 0.01 ms bins below kHistMs (bin value = its midpoint, so percentiles and lows are
// within 0.005 ms of the exact ones), every longer frame kept exactly. ~100 KB, no growth with run length except the
// rare frames >= kHistMs.
struct Hist {
    static constexpr double kBinMs = 0.01;
    static constexpr int kBins = 25000;                    // 0 .. 250 ms
    static constexpr double kHistMs = kBinMs * kBins;
    std::vector<uint32_t> bins;
    std::vector<float> big;                                // frames >= kHistMs, exact
    uint64_t n = 0;
    double sum = 0.0;
    size_t over33 = 0, over50 = 0;
    Hist() : bins(kBins, 0) {}
    void clear() { std::fill(bins.begin(), bins.end(), 0u); big.clear(); n = 0; sum = 0.0; over33 = over50 = 0; }
    void add(float ms) {
        if (!(ms >= 0.0f)) ms = 0.0f;                     // (NaN / negative: a clock glitch counts as 0)
        n++; sum += ms;
        if (ms > 33.333f) over33++;
        if (ms > 50.0f) over50++;
        int b = (int)(ms / kBinMs);
        if (b >= kBins) big.push_back(ms); else bins[(size_t)b]++;
    }
    // value of rank k (0-based, ascending)
    double at_rank(uint64_t k) const {
        uint64_t c = 0;
        for (int b = 0; b < kBins; b++) {
            c += bins[(size_t)b];
            if (k < c) return (b + 0.5) * kBinMs;
        }
        std::vector<float> s = big; std::sort(s.begin(), s.end());
        uint64_t i = k - c;
        return i < s.size() ? s[(size_t)i] : (s.empty() ? 0.0 : s.back());
    }
    double pct(double q) const {
        if (!n) return 0.0;
        double i = q * (double)n;
        return at_rank(i >= (double)(n - 1) ? n - 1 : (uint64_t)i);
    }
    double low_fps(double frac) const {                    // 1000 / mean of the slowest max(1, n * frac) frames
        if (!n) return 0.0;
        uint64_t worst = (uint64_t)((double)n * frac);
        if (worst < 1) worst = 1;
        std::vector<float> s = big; std::sort(s.begin(), s.end());
        double total = 0.0; uint64_t left = worst;
        for (size_t i = s.size(); i > 0 && left; i--, left--) total += s[i - 1];
        for (int b = kBins - 1; b >= 0 && left; b--) {
            uint64_t take = std::min<uint64_t>(left, bins[(size_t)b]);
            total += (double)take * (b + 0.5) * kBinMs; left -= take;
        }
        return total > 0.0 ? 1000.0 * (double)worst / total : 0.0;
    }
    double max_ms() const {
        if (!big.empty()) return *std::max_element(big.begin(), big.end());
        for (int b = kBins - 1; b >= 0; b--) if (bins[(size_t)b]) return (b + 0.5) * kBinMs;
        return 0.0;
    }
    Summary summary(double secs) const {
        Summary s;
        s.frames = (size_t)n; s.secs = secs;
        if (!n) return s;
        s.meanMs = sum / (double)n;
        s.fps = secs > 0.0 ? (double)n / secs : 0.0;
        s.p50 = pct(0.50); s.p95 = pct(0.95); s.p99 = pct(0.99); s.maxMs = max_ms();
        s.low1 = low_fps(0.01); s.low01 = low_fps(0.001);
        s.over33 = over33; s.over50 = over50;
        return s;
    }
};

}  // namespace frstat
