// net_probe_core.h - the engine-free parts of net_probe (net_probe.h), so they can be tested offline
// (native\test\net_probe_test.cpp): the per-update batching of the host's frames, the FNV-1a hash, the capture window.
#pragma once
#include <cstdint>
#include <cstddef>
#include <vector>

namespace netpc {

inline uint64_t fnv1a(const uint8_t* p, size_t n, uint64_t h = 14695981039346656037ull) {   // FNV-1a 64 offset basis
    for (size_t i = 0; i < n; i++) { h ^= p[i]; h *= 1099511628211ull; }
    return h;
}

// The frames the host sends for one server update, in SendQueue order: BeginUpdate (type 1) .. EndUpdate (type 9), then
// the queued call replies, then SendQueue::Flush hands them to the transport. The next update starts with the next
// BeginUpdate, so a Begin closes the previous batch. A batch is laid out as the SendQueue buffer is: per frame a 4-byte
// little-endian length, then the serialized Update.
struct Batcher {
    std::vector<uint8_t> cur;
    // adds one frame; when it is a Begin and a batch is open, the finished batch is moved into `done` first (true)
    bool add(int type, const uint8_t* p, uint32_t n, std::vector<uint8_t>& done) {
        bool closed = false;
        if (type == 1 && !cur.empty()) { done.swap(cur); cur.clear(); closed = true; }
        const uint8_t len[4] = { (uint8_t)n, (uint8_t)(n >> 8), (uint8_t)(n >> 16), (uint8_t)(n >> 24) };
        cur.insert(cur.end(), len, len + 4);
        if (n) cur.insert(cur.end(), p, p + n);
        return closed;
    }
};

// frames per Update type (1 Begin, 2 SetServerTick, 4 UpdateObject, 5 Remove, 6 Alloc, 7 DebugShapes, 8 ObjectsInfo,
// 9 End; anything else in slot 0)
struct TypeAgg { uint64_t frames = 0, bytes = 0; };
inline int type_slot(int type) { return (type >= 1 && type <= 15) ? type : 0; }

// the capture window: [start, start + length) seconds after the first update
struct Window {
    double start_s = 300.0, length_s = 60.0;
    bool in(double t_s) const { return length_s > 0 && t_s >= start_s && t_s < start_s + length_s; }
    bool over(double t_s) const { return t_s >= start_s + length_s; }
};

}  // namespace netpc
