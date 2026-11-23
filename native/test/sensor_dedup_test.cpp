// sensor_dedup_test.cpp - offline test of sensor_dedup (native\hook\sensor_dedup_core.h).
// 1. Logic: random sensor-update sessions (vectors of entity ids with repeats) -> the hash-set answer must equal the engine's
//    linear search for every test, and the engine's behaviour (push the id when not seen) is replayed exactly.
// 2. Stub: the real machine-code stub from sd_build_stub runs inside a harness that enters it the way the engine loop head
//    does (r15d = id, r14 = begin, rbx = end, rsp 16-aligned) and records every register at the two exit targets: r8-r11,
//    xmm0-5, rbx, r14, r15 and rsp must be unchanged, rdx must be the vector size, and the exit taken must be the engine's.
// Build: cl /nologo /std:c++17 /O2 /EHsc /I ..\hook sensor_dedup_test.cpp
#include <windows.h>
#include <stdio.h>
#include <vector>
#include <random>
#include "sensor_dedup_core.h"

static SdSet g_set; static SdStats g_st;
static unsigned char g_scratch[512];
static int tfn(int id, const int* b, const int* e) {           // what the hook's sd_test does, plus volatile-register noise
    memset(g_scratch, id & 0xFF, sizeof(g_scratch));           // CRT memset clobbers xmm registers
    volatile double d = id * 1.5; (void)d;
    return sd_test_core(g_set, g_st, 1, id, b, e);
}

struct Out { uint64_t r8, r9, r10, r11, rdx, rbx, r14, r15; uint8_t xmm[6][16]; uint64_t rsp; };
static Out g_out; static uint64_t g_rspIn; static uint8_t g_xmmIn[6][16];

int main() {
    // ---- 1. logic
    std::mt19937 rng(12345);
    uint64_t tests = 0, mism = 0, sessions = 0;
    for (int sess = 0; sess < 20000; sess++) {
        const int len = (int)(rng() % (sess % 50 == 0 ? 20000 : 2000));
        const int range = 1 + (int)(rng() % (sess % 3 == 0 ? 50 : 100000));
        const int base = (int)(rng() % 1000000) - 500000;           // negative ids too
        std::vector<int> v;
        for (int i = 0; i < len; i++) {
            const int id = base + (int)(rng() % range);
            const int* b = v.data(); const int* e = b + v.size();
            const int got = sd_test_core(g_set, g_st, 1, id, b, e);
            const int lin = sd_linear(id, b, (uint32_t)v.size());
            tests++; if (got != lin) mism++;
            if (!lin) v.push_back(id);
        }
        sessions++;
        if (sess == 10000) g_set.cur = 0xFFFFFFF0u;                 // generation wrap-around
    }
    printf("logic: %llu sessions, %llu tests, %llu mismatches; set grows %llu, cap %u\n", (unsigned long long)sessions,
           (unsigned long long)tests, (unsigned long long)mism, (unsigned long long)g_st.grow, g_set.cap);

    // ---- 2. stub in a harness
    uint8_t* mem = (uint8_t*)VirtualAlloc(nullptr, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    uint8_t* stub = mem + 2048;
    uint8_t* h = mem; uint8_t* p = h;
    auto put = [&](std::initializer_list<uint8_t> b) { for (uint8_t x : b) *p++ = x; };
    auto put64 = [&](uint64_t v) { memcpy(p, &v, 8); p += 8; };
    put({ 0x53, 0x41,0x56, 0x41,0x57 });                                    // push rbx, r14, r15 (rsp now 16-aligned)
    put({ 0x41,0x89,0xCF });                                                // mov r15d,ecx
    put({ 0x49,0x89,0xD6 });                                                // mov r14,rdx
    put({ 0x4C,0x89,0xC3 });                                                // mov rbx,r8
    put({ 0x49,0xB8 }); put64(0x1111111111111111ull);                       // mov r8..r11, sentinels
    put({ 0x49,0xB9 }); put64(0x2222222222222222ull);
    put({ 0x49,0xBA }); put64(0x3333333333333333ull);
    put({ 0x49,0xBB }); put64(0x4444444444444444ull);
    put({ 0x48,0xB8 }); put64((uint64_t)g_xmmIn);                          // mov rax,&g_xmmIn
    put({ 0xF3,0x0F,0x6F,0x00, 0xF3,0x0F,0x6F,0x48,0x10, 0xF3,0x0F,0x6F,0x50,0x20,
          0xF3,0x0F,0x6F,0x58,0x30, 0xF3,0x0F,0x6F,0x60,0x40, 0xF3,0x0F,0x6F,0x68,0x50 });   // movdqu xmm0..5,[rax+..]
    put({ 0x48,0xB8 }); put64((uint64_t)&g_rspIn); put({ 0x48,0x89,0x20 }); // mov [&g_rspIn],rsp
    put({ 0x48,0xB8 }); put64((uint64_t)stub); put({ 0xFF,0xE0 });          // jmp stub
    uint8_t* notSeen = p; put({ 0xB9,0,0,0,0 }); put({ 0xE9 }); int32_t* jrel = (int32_t*)p; p += 4; uint8_t* afterJ = p;
    uint8_t* seen = p;    put({ 0xB9,1,0,0,0 });
    *jrel = (int32_t)(p - afterJ);                                          // -> common
    put({ 0x48,0xB8 }); put64((uint64_t)&g_out);
    put({ 0x4C,0x89,0x00, 0x4C,0x89,0x48,0x08, 0x4C,0x89,0x50,0x10, 0x4C,0x89,0x58,0x18 });   // r8..r11
    put({ 0x48,0x89,0x50,0x20, 0x48,0x89,0x58,0x28, 0x4C,0x89,0x70,0x30, 0x4C,0x89,0x78,0x38 });   // rdx rbx r14 r15
    put({ 0xF3,0x0F,0x7F,0x40,0x40, 0xF3,0x0F,0x7F,0x48,0x50, 0xF3,0x0F,0x7F,0x50,0x60, 0xF3,0x0F,0x7F,0x58,0x70,
          0xF3,0x0F,0x7F,0xA0,0x80,0,0,0, 0xF3,0x0F,0x7F,0xA8,0x90,0,0,0 });   // xmm0..5
    put({ 0x48,0x89,0xA0,0xA0,0,0,0 });                                     // mov [rax+0A0h],rsp
    put({ 0x89,0xC8, 0x41,0x5F, 0x41,0x5E, 0x5B, 0xC3 });                   // mov eax,ecx ; pop r15 r14 rbx ; ret
    const size_t stubLen = sd_build_stub(stub, (const void*)&tfn, (uint64_t)notSeen, (uint64_t)seen);
    FlushInstructionCache(GetCurrentProcess(), mem, 4096);
    typedef int (*harness_t)(int id, const int* b, const int* e);
    harness_t run = (harness_t)(void*)h;
    for (int i = 0; i < 6; i++) for (int j = 0; j < 16; j++) g_xmmIn[i][j] = (uint8_t)(0xA0 + i * 16 + j);

    uint64_t stubTests = 0, wrongExit = 0, badRegs = 0;
    g_set = SdSet(); g_st = SdStats();
    for (int sess = 0; sess < 3000; sess++) {
        const int len = (int)(rng() % 3000), range = 1 + (int)(rng() % (sess % 2 ? 200 : 50000));
        std::vector<int> v; v.reserve(4000);
        for (int i = 0; i < len; i++) {
            const int id = (int)(rng() % range);
            const int* b = v.data(); const int* e = b + v.size();
            memset(&g_out, 0, sizeof(g_out));
            const int got = run(id, b, e);
            const int lin = sd_linear(id, b, (uint32_t)v.size());
            stubTests++;
            if (got != lin) wrongExit++;
            bool ok = g_out.r8 == 0x1111111111111111ull && g_out.r9 == 0x2222222222222222ull && g_out.r10 == 0x3333333333333333ull &&
                      g_out.r11 == 0x4444444444444444ull && g_out.rdx == (uint64_t)v.size() && g_out.rbx == (uint64_t)e &&
                      g_out.r14 == (uint64_t)b && (uint32_t)g_out.r15 == (uint32_t)id && g_out.rsp == g_rspIn &&
                      memcmp(g_out.xmm, g_xmmIn, sizeof(g_xmmIn)) == 0;
            if (!ok && badRegs++ < 3)
                printf("  bad registers: r8 %llx r9 %llx r10 %llx r11 %llx rdx %llu (n %zu) rsp %llx/%llx xmm %s\n",
                       (unsigned long long)g_out.r8, (unsigned long long)g_out.r9, (unsigned long long)g_out.r10, (unsigned long long)g_out.r11,
                       (unsigned long long)g_out.rdx, v.size(), (unsigned long long)g_out.rsp, (unsigned long long)g_rspIn,
                       memcmp(g_out.xmm, g_xmmIn, sizeof(g_xmmIn)) == 0 ? "ok" : "CHANGED");
            if (!lin) v.push_back(id);
        }
    }
    printf("stub (%zu bytes): %llu tests, wrong exit %llu, register mismatches %llu\n", stubLen, (unsigned long long)stubTests,
           (unsigned long long)wrongExit, (unsigned long long)badRegs);
    const bool pass = mism == 0 && wrongExit == 0 && badRegs == 0;
    printf("%s\n", pass ? "PASS" : "FAIL");
    return pass ? 0 : 1;
}
