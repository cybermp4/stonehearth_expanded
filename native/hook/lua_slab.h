// lua_slab.h - slab allocator for the engine's Lua small blocks (<= 512 bytes).
//
// Replaces what radiant::lua::LuaCachingAllocator does for small blocks: 512 boost pools, one per EXACT request size
// (FUN_180e2bfd0 -> pool[size]), each growing to its own peak and never returning memory; a freed 37-byte block can
// only ever be reused by another 37-byte request (sizes 33..40 all use 40-byte blocks but in 8 separate pools).
//
// Here:
//  - one reserved virtual address range, carved into 64 KB slabs; 64 size classes (8, 16, ... 512 bytes) = the same
//    block sizes the engine pools use (8-byte rounding), so per-block memory is unchanged;
//  - a slab that becomes completely free goes to a shared list of empty slabs that ANY class can reuse;
//  - trim_detach / trim_attach decommit empty slabs beyond a limit (memory goes back to Windows);
//  - pointers outside the range are not ours (blocks allocated before the hook was installed, blocks > 512 bytes)
//    -> realloc_any() forwards them to the engine's own allocator with the exact size, exactly as before.
//
// NOT thread-safe: the caller holds the engine's Lua allocator lock around every call (trim takes it twice and does
// the decommit syscalls in between, unlocked). Header-only so native\test\lua_slab_test.cpp tests the same code.
#pragma once
#include <windows.h>
#include <stdint.h>
#include <string.h>

namespace lslab {

static const unsigned kSlabShift = 16;
static const size_t   kSlabSize  = (size_t)1 << kSlabShift;     // 64 KB
static const size_t   kMaxSmall  = 512;
static const unsigned kClasses   = (unsigned)(kMaxSmall / 8);    // 64
static inline unsigned class_of(size_t n) { return n ? (unsigned)((n - 1) >> 3) : 0; }   // 1..512 -> 0..63
static inline unsigned class_size(unsigned c) { return (c + 1) * 8; }

enum : uint8_t { S_FRESH = 0, S_ACTIVE = 1, S_EMPTY = 2, S_DECOMMITTED = 3, S_TRIMMING = 4 };

struct Slab {               // metadata, kept outside the slab memory (32 bytes)
    void*    free;          // intrusive free list through this slab's free blocks
    Slab*    next;
    Slab*    prev;
    uint32_t used;          // live blocks
    uint16_t bump;          // blocks handed out from the never-used tail so far (<= cap)
    uint8_t  cls;
    uint8_t  state;
};
static_assert(sizeof(Slab) == 32, "slab meta size");

struct List { Slab* head; Slab* tail; size_t n; };   // doubly linked

struct Stats {
    uint64_t liveBlocks, liveBytes;                    // bytes = class sizes of live blocks
    uint64_t activeSlabs, emptySlabs, trimmingSlabs, decommittedSlabs, freshSlabs;
    uint64_t commits, decommits, allocFails, sizeMismatch, badFree;
};
struct Counters { uint64_t fallbackAllocs, origFrees, inPlace, moves, allocs, frees; };

struct Heap {
    uint8_t* base;  size_t reserve;
    size_t   maxSlabs, hwmSlabs;          // slabs ever taken from the fresh end
    Slab*    meta;  size_t metaReserve, metaCommitted;
    List     avail[kClasses];             // active slabs with at least one free block
    uint32_t cap[kClasses];
    List     empty;                       // committed, completely free slabs (head = most recently freed)
    Slab*    decommitted;                 // singly linked via next
    Stats    st;
    bool     checked;                     // validate every free (block start of that class, inside the used part)
};

static inline void list_push(List& l, Slab* s) {
    s->prev = nullptr; s->next = l.head;
    if (l.head) l.head->prev = s; else l.tail = s;
    l.head = s; l.n++;
}
static inline void list_unlink(List& l, Slab* s) {
    if (s->prev) s->prev->next = s->next; else l.head = s->next;
    if (s->next) s->next->prev = s->prev; else l.tail = s->prev;
    s->next = s->prev = nullptr; l.n--;
}
static inline size_t   slab_index(const Heap& h, const Slab* s) { return (size_t)(s - h.meta); }
static inline uint8_t* slab_addr(const Heap& h, const Slab* s)  { return h.base + (slab_index(h, s) << kSlabShift); }
static inline bool owns(const Heap& h, const void* p) { return (size_t)((const uint8_t*)p - h.base) < h.reserve; }
// meta of an owned pointer, or nullptr if it points into a slab that was never handed out
static inline Slab* slab_of(const Heap& h, const void* p) {
    size_t idx = (size_t)((const uint8_t*)p - h.base) >> kSlabShift;
    return idx < h.hwmSlabs ? &h.meta[idx] : nullptr;
}

static bool init(Heap& h, size_t reserveBytes, bool checked) {
    memset(&h, 0, sizeof(h));
    h.checked = checked;
    reserveBytes &= ~(kSlabSize - 1);
    h.base = (uint8_t*)VirtualAlloc(nullptr, reserveBytes, MEM_RESERVE, PAGE_READWRITE);
    if (!h.base) return false;
    h.maxSlabs = reserveBytes >> kSlabShift;
    h.metaReserve = (h.maxSlabs * sizeof(Slab) + kSlabSize - 1) & ~(kSlabSize - 1);
    h.meta = (Slab*)VirtualAlloc(nullptr, h.metaReserve, MEM_RESERVE, PAGE_READWRITE);
    if (!h.meta) { VirtualFree(h.base, 0, MEM_RELEASE); h.base = nullptr; return false; }
    for (unsigned c = 0; c < kClasses; c++) h.cap[c] = (uint32_t)(kSlabSize / class_size(c));
    h.reserve = reserveBytes;            // last: owns() is false until everything is ready
    return true;
}

static Slab* new_slab(Heap& h, unsigned c) {
    Slab* s = h.empty.head;
    if (s) { list_unlink(h.empty, s); h.st.emptySlabs--; }
    else if ((s = h.decommitted) != nullptr) {
        if (!VirtualAlloc(slab_addr(h, s), kSlabSize, MEM_COMMIT, PAGE_READWRITE)) { h.st.allocFails++; return nullptr; }
        h.decommitted = s->next; h.st.decommittedSlabs--; h.st.commits++;
    } else {
        if (h.hwmSlabs >= h.maxSlabs) { h.st.allocFails++; return nullptr; }
        size_t idx = h.hwmSlabs;
        if ((idx + 1) * sizeof(Slab) > h.metaCommitted) {
            if (h.metaCommitted + kSlabSize > h.metaReserve ||
                !VirtualAlloc((uint8_t*)h.meta + h.metaCommitted, kSlabSize, MEM_COMMIT, PAGE_READWRITE)) { h.st.allocFails++; return nullptr; }
            h.metaCommitted += kSlabSize;
        }
        if (!VirtualAlloc(h.base + (idx << kSlabShift), kSlabSize, MEM_COMMIT, PAGE_READWRITE)) { h.st.allocFails++; return nullptr; }
        s = &h.meta[idx];
        h.hwmSlabs++; h.st.freshSlabs++; h.st.commits++;
    }
    s->free = nullptr; s->used = 0; s->bump = 0; s->cls = (uint8_t)c; s->state = S_ACTIVE;
    list_push(h.avail[c], s); h.st.activeSlabs++;
    return s;
}

// n in 1..kMaxSmall; nullptr only if the range is exhausted or a commit failed (caller falls back)
static inline void* alloc(Heap& h, size_t n) {
    unsigned c = class_of(n);
    Slab* s = h.avail[c].head;
    if (!s && (s = new_slab(h, c)) == nullptr) return nullptr;
    void* p;
    if (s->free) { p = s->free; s->free = *(void**)p; }
    else { p = slab_addr(h, s) + (size_t)s->bump * class_size(c); s->bump++; }
    if (++s->used == h.cap[c]) list_unlink(h.avail[c], s);       // full (no free block, tail used up)
    h.st.liveBlocks++; h.st.liveBytes += class_size(c);
    return p;
}

// p must be owned; osize = the size the caller believes the block has (0 = unknown). Returns false (and leaks the
// block instead of corrupting the heap) if p is not a live block start.
static inline bool free_block(Heap& h, void* p, size_t osize) {
    Slab* s = slab_of(h, p);
    if (!s || s->state != S_ACTIVE) { h.st.badFree++; return false; }
    unsigned c = s->cls, sz = class_size(c);
    if (h.checked) {
        size_t off = (size_t)((uint8_t*)p - slab_addr(h, s));
        if (off % sz != 0 || off / sz >= s->bump || s->used == 0) { h.st.badFree++; return false; }
    }
    if (osize && osize <= kMaxSmall && class_of(osize) != c) h.st.sizeMismatch++;
    bool wasFull = s->used == h.cap[c];
    *(void**)p = s->free; s->free = p;
    s->used--; h.st.liveBlocks--; h.st.liveBytes -= sz;
    if (wasFull) list_push(h.avail[c], s);
    if (s->used == 0 && (h.avail[c].head != s || s->next)) {      // keep the class's last available slab (no thrash)
        list_unlink(h.avail[c], s);
        s->state = S_EMPTY; list_push(h.empty, s);
        h.st.activeSlabs--; h.st.emptySlabs++;
    }
    return true;
}

// Lua frealloc semantics on top of the slab heap; origAlloc(n) / origFree(p, osize) = the engine's own (unlocked)
// allocator for everything that is not ours. Nothing is changed before origAlloc returns (it may throw).
template <class A, class F>
static inline void* realloc_any(Heap& h, void* ptr, size_t osize, size_t nsize, A&& origAlloc, F&& origFree, Counters& k) {
    if (nsize == 0) {
        if (ptr) {
            k.frees++;
            if (owns(h, ptr)) free_block(h, ptr, osize); else { origFree(ptr, osize); k.origFrees++; }
        }
        return nullptr;
    }
    bool old = ptr && osize;                     // engine semantics: osize 0 = plain allocation
    if (old && owns(h, ptr)) {
        Slab* s = slab_of(h, ptr);
        if (s && s->state == S_ACTIVE && nsize <= kMaxSmall && class_of(nsize) == s->cls) { k.inPlace++; return ptr; }
    }
    void* r = nsize <= kMaxSmall ? alloc(h, nsize) : nullptr;
    if (!r) { if (nsize <= kMaxSmall) k.fallbackAllocs++; r = origAlloc(nsize); if (!r) return nullptr; }
    k.allocs++;
    if (old) {
        memcpy(r, ptr, osize < nsize ? osize : nsize);
        k.moves++;
        if (owns(h, ptr)) free_block(h, ptr, osize); else { origFree(ptr, osize); k.origFrees++; }
    }
    return r;
}

// usable size of an owned live block (0 if not ours)
static inline size_t block_size(const Heap& h, const void* p) {
    if (!owns(h, p)) return 0;
    const Slab* s = slab_of(h, p);
    return s && s->state == S_ACTIVE ? class_size(s->cls) : 0;
}

// Trim, step 1 (locked): take up to maxBatch empty slabs beyond `keep` off the cold end of the empty list.
static inline Slab* trim_detach(Heap& h, size_t keep, size_t maxBatch, size_t* count) {
    Slab* chain = nullptr; size_t n = 0;
    while (h.empty.n > keep && n < maxBatch) {
        Slab* s = h.empty.tail;
        list_unlink(h.empty, s); h.st.emptySlabs--;
        s->state = S_TRIMMING; s->next = chain; chain = s; n++;
    }
    h.st.trimmingSlabs += n;
    if (count) *count = n;
    return chain;
}
// Trim, step 2 (UNLOCKED): decommit. Touches only the slab memory (nobody references it) and the chain links.
static inline void trim_decommit(Heap& h, Slab* chain) {
    for (Slab* s = chain; s; s = s->next)
        s->bump = VirtualFree(slab_addr(h, s), kSlabSize, MEM_DECOMMIT) ? 1 : 0;   // bump reused as "decommitted ok"
}
// Trim, step 3 (locked): decommitted slabs go to the decommitted stack (recommitted on reuse); failures back to empty.
static inline void trim_attach(Heap& h, Slab* chain) {
    while (chain) {
        Slab* s = chain; chain = s->next;
        h.st.trimmingSlabs--;
        if (s->bump) { s->state = S_DECOMMITTED; s->next = h.decommitted; h.decommitted = s; h.st.decommittedSlabs++; h.st.decommits++; }
        else { s->state = S_EMPTY; list_push(h.empty, s); h.st.emptySlabs++; }
        s->bump = 0;
    }
}

} // namespace lslab

// ---- private large-block heap (lua_alloc_heap=1; play-test note 15, start-up crash 2026-11-20)
// Lua blocks > 512 B (and slab fallbacks) come from a private Win32 heap so their churn cannot fragment the engine heap.
// Two guards keep an engine block (one the engine allocated before the detour was in place) out of that heap:
//  1. the private heap is only used when the detour went in before the engine can have started Lua (use_private_heap:
//     installed early, i.e. right after an mh_early injection, and the allocator singleton still NULL);
//  2. every private block carries a 16-byte header {tag, size} with tag = kTag ^ (the address handed to Lua); a free or
//     realloc only gives a block back to the private heap if it carries its tag. Anything else goes to the engine's own
//     free. The tag is read with tagged_seh(): the 16 bytes before a foreign pointer are normally heap metadata of the
//     engine's allocator, but nothing guarantees they are mapped.
// A tag match on a foreign block would need its 8 bytes at p-16 to equal kTag ^ p exactly; heap headers do not.
namespace llarge {

static const uint64_t kTag = 0x5348504C52474B31ull;   // "SHPLRGK1"; XORed with the block address
static const size_t   kHdr = 16;                      // keeps HeapAlloc's 16-byte alignment

static inline bool use_private_heap(bool featureOn, bool installedEarly, const void* singleton) {
    return featureOn && installedEarly && !singleton;
}
static inline void* alloc(HANDLE heap, size_t n) {
    uint8_t* b = (uint8_t*)HeapAlloc(heap, 0, n + kHdr);
    if (!b) return nullptr;
    uint8_t* p = b + kHdr;
    ((uint64_t*)b)[0] = kTag ^ (uint64_t)(uintptr_t)p;
    ((uint64_t*)b)[1] = n;
    return p;
}
static inline bool tagged(const void* p) { return ((const uint64_t*)p)[-2] == (kTag ^ (uint64_t)(uintptr_t)p); }
static inline bool tagged_seh(const void* p) {
    __try { return tagged(p); } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static inline void release(HANDLE heap, void* p) {   // only for tagged blocks; clears the tag before giving it back
    uint8_t* b = (uint8_t*)p - kHdr;
    ((uint64_t*)b)[0] = 0;
    HeapFree(heap, 0, b);
}

} // namespace llarge
