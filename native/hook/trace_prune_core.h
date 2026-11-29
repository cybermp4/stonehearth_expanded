// trace_prune_core.h - the engine-independent part of the dm trace leak fixes (trace_registry=2 for the server store,
// trace_client_prune=1 for the client stores 2/3, trace_client_prune.h): removing expired weak_ptrs from one
// std::vector<std::weak_ptr<Trace>> of a TracerBuffered list / the per-object trace registry.
// Shared by stonehearth_expanded.cpp (tr_vec, on engine memory under SEH) and native\test\tr_vec_test.cpp (synthetic
// vectors + fake control blocks). No Windows or engine headers here except <intrin.h>.
//
// Layouts (MSVC 2015 x64, the engine's own inlined code):
//   vector {T* begin, T* end, T* cap};  element = weak_ptr {Trace*, _Ref_count_base* ctrl}  (16 bytes)
//   ctrl {vtbl, i32 uses @8, i32 weaks @0xC};  vtbl[0] = _Destroy, vtbl[1] = _Delete_this
// An expired entry (uses == 0: the trace object is already destroyed, only the make_shared block stays allocated
// because of the weak references) is removed exactly like ~weak_ptr does it: weaks - 1 (interlocked), _Delete_this
// when that was the last weak reference. The remaining entries keep their order (the engine's fire loop removes dead
// entries the same swap-free way); end is set to the new end, capacity is untouched. uses == 0 never becomes non-zero
// again (weak_ptr::lock only increments a non-zero count), so the test is stable against other threads.
#pragma once
#include <stdint.h>
#include <intrin.h>

namespace trp {
struct Stats { uint64_t objects, entries, expired, pruned, freed, maxLen; };

// prune = false: count only (entries / expired), nothing written. The caller holds SEH (engine memory).
inline void compact_weak_vec(uint64_t* vec, bool prune, Stats* c, uint64_t* len) {
    uint64_t* b = (uint64_t*)vec[0]; uint64_t* e = (uint64_t*)vec[1];
    if (!b || e < b || (uint64_t)(e - b) > (1ull << 26)) return;
    uint64_t n = (uint64_t)(e - b) / 2, w = 0;
    *len += n;
    for (uint64_t k = 0; k < n; k++) {
        uint64_t ctrl = b[2 * k + 1];
        c->entries++;
        if (ctrl && *(volatile long*)(ctrl + 8) == 0) {                  // uses == 0: trace destroyed, block pinned
            c->expired++;
            if (prune) {
                if (_InterlockedDecrement((volatile long*)(ctrl + 0xC)) == 0) {   // last weak ref -> _Delete_this
                    (*(void(**)(uint64_t))(*(uint64_t*)ctrl + 8))(ctrl); c->freed++;
                }
                c->pruned++;
                continue;
            }
        }
        if (prune && w != k) { b[2 * w] = b[2 * k]; b[2 * w + 1] = b[2 * k + 1]; }
        w++;
    }
    if (prune && w != n) vec[1] = (uint64_t)(b + 2 * w);
}
}  // namespace trp
