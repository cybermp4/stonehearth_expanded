// msgs_zone_core.h: the engine-free part of msgs_probe (render_probe.h, 1.1 item 24, docs\render_probe_item24.md): the
// zone stack that pairs the engine's scoped-zone begin / end calls by the scope object's address, and the per-second
// worst-frame statistics of a row. Checked offline by hook\test\msgs_zone_test.cpp (build_msgs_zone_test.cmd, mutants).
//
// A scope object lives on the caller's stack: begin(scope, name) at its construction, end(scope) at its destruction
// (also during unwinding). An end pops the innermost entry with its address; entries above it never saw their end
// (a path that skipped the destructor, or a begin while the stack was full): they are dropped and counted. An end whose
// scope is not on the stack (it began before tracking started) changes nothing.
#pragma once
#include <algorithm>
#include <cstdint>
#include <vector>
#include "frame_stats_core.h"

namespace mzone {

struct Entry { const void* scope; int row; int64_t t0; };

struct Stack {
    static const int kMax = 32;
    Entry e[kMax];
    int n = 0;
    uint64_t overflow = 0;    // begins not tracked (stack full)
    uint64_t unpaired = 0;    // entries dropped because an outer scope ended first
    uint64_t strayEnds = 0;   // ends of scopes not on the stack
    void reset() { n = 0; }
    bool push(const void* scope, int row, int64_t t0) {
        if (n >= kMax) { overflow++; return false; }
        e[n].scope = scope; e[n].row = row; e[n].t0 = t0; n++;
        return true;
    }
    // the entry of `scope` (innermost with that address) into out; false = not on the stack
    bool pop(const void* scope, Entry& out) {
        for (int i = n - 1; i >= 0; i--) {
            if (e[i].scope != scope) continue;
            unpaired += (uint64_t)(n - 1 - i);
            out = e[i]; n = i;
            return true;
        }
        strayEnds++;
        return false;
    }
    int top_row() const { return n ? e[n - 1].row : -1; }
};

// The per-second worst frame of one row over a run / window: one value per second (the row's longest frame in that
// second, 0 when it did not run), exact; at most kMaxSeconds values (a day), later seconds only counted.
struct SecWorst {
    static const size_t kMaxSeconds = 86400;
    std::vector<float> v;
    uint64_t seconds = 0;
    float maxMs = 0.0f;
    void add(float ms) {
        seconds++;
        if (ms > maxMs) maxMs = ms;
        if (v.size() < kMaxSeconds) v.push_back(ms);
    }
    struct Result { uint64_t seconds; float maxMs, p50, p90; };
    Result get() const {
        std::vector<float> s = v; std::sort(s.begin(), s.end());
        Result r = { seconds, maxMs, frstat::pct_sorted(s.data(), s.size(), 0.5), frstat::pct_sorted(s.data(), s.size(), 0.9) };
        return r;
    }
};

}  // namespace mzone
