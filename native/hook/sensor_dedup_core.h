// sensor_dedup_core.h - the pure parts of sensor_dedup (server_phases.h): the hash set that replaces the engine's linear
// id search in the sensor contents update (0x683C50, loop 0x684060), and the machine-code stub patched over the loop head.
// Shared with native\test\sensor_dedup_test.cpp (random sessions vs the engine's search + the real stub run in a harness).
#pragma once
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include <initializer_list>

struct SdSet { int* key = nullptr; uint32_t* gen = nullptr; uint32_t cap = 0, cur = 1, synced = 0; };
struct SdStats { uint64_t tests = 0, seen = 0, sessions = 0, work = 0, maxN = 0, verified = 0, mismatch = 0, grow = 0; };

static inline uint32_t sd_slot(int id, uint32_t mask) { return ((uint32_t)id * 0x9E3779B1u >> 7) & mask; }
static inline bool sd_insert(SdSet& s, int id) {          // true = newly inserted
    const uint32_t mask = s.cap - 1;
    for (uint32_t h = sd_slot(id, mask);; h = (h + 1) & mask) {
        if (s.gen[h] != s.cur) { s.gen[h] = s.cur; s.key[h] = id; return true; }
        if (s.key[h] == id) return false;
    }
}
static inline bool sd_contains(const SdSet& s, int id) {
    const uint32_t mask = s.cap - 1;
    for (uint32_t h = sd_slot(id, mask);; h = (h + 1) & mask) {
        if (s.gen[h] != s.cur) return false;
        if (s.key[h] == id) return true;
    }
}
static inline void sd_new_gen(SdSet& s) { if (++s.cur == 0) { memset(s.gen, 0, (size_t)s.cap * 4); s.cur = 1; } s.synced = 0; }
static inline bool sd_reserve(SdSet& s, SdStats& st, uint32_t n) {   // capacity >= 4 n: load <= 1/4 .. 1/2
    if ((uint64_t)n * 4 <= s.cap) return true;
    uint32_t cap = 1024; while (cap < n * 4u) cap <<= 1;
    int* k = (int*)malloc((size_t)cap * 4); uint32_t* g = (uint32_t*)calloc(cap, 4);
    if (!k || !g) { free(k); free(g); return false; }
    free(s.key); free(s.gen); s.key = k; s.gen = g; s.cap = cap; s.cur = 1; s.synced = 0; st.grow++;
    return true;
}
static inline int sd_linear(int id, const int* b, uint32_t n) {   // the engine's loop: newest id first
    for (int64_t k = (int64_t)n - 1; k >= 0; k--) if (b[k] == id) return 1;
    return 0;
}
// One test of the loop: is `id` among the ids b[0..n) collected so far in this update? The set mirrors the vector: it is
// synced from the vector's own contents (so it never depends on what the engine did after an earlier answer); a new
// update starts with an empty vector (n == 0). mode >= 2: run the engine's search as well and return ITS answer.
static inline int sd_test_core(SdSet& s, SdStats& st, int mode, int id, const int* b, const int* e) {
    const uint32_t n = (uint32_t)(e - b);
    if (n == 0) st.sessions++;
    if (n > st.maxN) st.maxN = n;
    st.tests++; st.work += n;
    if (!sd_reserve(s, st, n + 1)) return sd_linear(id, b, n);   // no memory: the engine's search
    if (n == 0 || n < s.synced) sd_new_gen(s);
    for (uint32_t i = s.synced; i < n; i++) sd_insert(s, b[i]);
    s.synced = n;
    int seen = sd_contains(s, id) ? 1 : 0;
    if (mode >= 2) {
        const int lin = sd_linear(id, b, n);
        st.verified++;
        if (lin != seen) { st.mismatch++; seen = lin; }
    }
    st.seen += (uint64_t)seen;
    return seen;
}
// Stub entered by `jmp` from the loop head (0x684063) with r15d = id, r14 = begin, rbx = end, rsp 16-byte aligned (mid
// function body). Calls fn(id, begin, end) with every volatile register the function body may hold (r8-r11, xmm0-5)
// saved, sets rdx = (end - begin) >> 2 like the engine's code, then jumps to `seen` or `notSeen`. Returns the size.
static inline size_t sd_build_stub(uint8_t* mem, const void* fn, uint64_t notSeen, uint64_t seen) {
    uint8_t* p = mem;
    auto put = [&](std::initializer_list<uint8_t> b) { for (uint8_t x : b) *p++ = x; };
    auto put64 = [&](uint64_t v) { memcpy(p, &v, 8); p += 8; };
    put({ 0x41,0x50, 0x41,0x51, 0x41,0x52, 0x41,0x53 });                 // push r8 r9 r10 r11 (rsp stays 16-aligned)
    put({ 0x48,0x81,0xEC, 0x80,0x00,0x00,0x00 });                        // sub rsp,80h (shadow 20h + xmm0-5)
    put({ 0xF3,0x0F,0x7F,0x44,0x24,0x20, 0xF3,0x0F,0x7F,0x4C,0x24,0x30, 0xF3,0x0F,0x7F,0x54,0x24,0x40,
          0xF3,0x0F,0x7F,0x5C,0x24,0x50, 0xF3,0x0F,0x7F,0x64,0x24,0x60, 0xF3,0x0F,0x7F,0x6C,0x24,0x70 });   // movdqu [rsp+20h..70h],xmm0..5
    put({ 0x44,0x89,0xF9 });                                             // mov ecx,r15d   (id)
    put({ 0x4C,0x89,0xF2 });                                             // mov rdx,r14    (begin)
    put({ 0x49,0x89,0xD8 });                                             // mov r8,rbx     (end)
    put({ 0x48,0xB8 }); put64((uint64_t)fn); put({ 0xFF,0xD0 });         // mov rax,fn ; call rax
    put({ 0xF3,0x0F,0x6F,0x44,0x24,0x20, 0xF3,0x0F,0x6F,0x4C,0x24,0x30, 0xF3,0x0F,0x6F,0x54,0x24,0x40,
          0xF3,0x0F,0x6F,0x5C,0x24,0x50, 0xF3,0x0F,0x6F,0x64,0x24,0x60, 0xF3,0x0F,0x6F,0x6C,0x24,0x70 });   // movdqu xmm0..5,[rsp+20h..70h]
    put({ 0x48,0x81,0xC4, 0x80,0x00,0x00,0x00 });                        // add rsp,80h
    put({ 0x41,0x5B, 0x41,0x5A, 0x41,0x59, 0x41,0x58 });                 // pop r11 r10 r9 r8
    put({ 0x48,0x8B,0xD3, 0x49,0x2B,0xD6, 0x48,0xC1,0xFA,0x02 });        // mov rdx,rbx ; sub rdx,r14 ; sar rdx,2
    put({ 0x85,0xC0, 0x75,0x0E });                                       // test eax,eax ; jnz seen
    put({ 0xFF,0x25,0,0,0,0 }); put64(notSeen);                          // jmp [rip] -> not seen (push_back)
    put({ 0xFF,0x25,0,0,0,0 }); put64(seen);                             // seen: jmp [rip] -> next entry
    return (size_t)(p - mem);
}
