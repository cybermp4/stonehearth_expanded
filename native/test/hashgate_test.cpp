// Offline test for the Lua DLL's hash gate (native\lua51\src\lradiant_hookload.c, built here with LHL_TEST: the gate
// core without the loader). Two synthetic functions with the engine sites' first instruction (mov [rsp+10h],rdx):
//   f0(a, b) = a + b, f1(a, b) = a - b
// Each case runs in its own child process (the gate arms once per process): hashgate_test.exe child <case>.
//   - wrong bytes: not armed; radiant_hookgate returns 0 (the hook then patches as usual)
//   - register: a call before the hook registers waits, then runs the DETOUR; both detours switch in one call
//   - timeout: no registration -> the call waits ~LHL_GATE_MS, then runs the ORIGINAL; later calls do not wait
//   - release: the gate opened early (the hook not loaded / refused / mh_early off) -> originals at once; a later
//     registration still takes over
//   - concurrent: 8 threads calling both functions across the registration: no crash, every result is either the
//     original's or the detour's, and every call after the registration is the detour's
//   - image_*: the engine identity check before anything is written (lhl_arm_image, coordinator 2026-11-26), on a fake
//     stonehearthd.dll image in memory: the 1.1.0.949 stamp + size + both sites' 16 bytes -> armed (only the 5 entry
//     bytes changed, the code pages read-only again); a wrong TimeDateStamp, a wrong SizeOfImage, a broken PE header,
//     one differing byte at the .smod site or at the folder site, no engine -> not armed, not one byte written at
//     either site, the reason code in radiant_hookgate_stats [7], and radiant_hookgate returns 0
// Exit code 0 = every check passed.
#define LHL_TEST
#include "../lua51/src/lradiant_hookload.c"
#include <cstdio>
#include <cstring>
#include <thread>
#include <vector>
#include <atomic>

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

typedef unsigned long long u64;
typedef u64 (*fn_t)(u64, u64);
static unsigned char* g_code;
static fn_t f0, f1;
static void make_code() {
    g_code = (unsigned char*)VirtualAlloc(nullptr, 4096, MEM_RESERVE | MEM_COMMIT, PAGE_EXECUTE_READWRITE);
    static const unsigned char a[] = { 0x48,0x89,0x54,0x24,0x10, 0x48,0x8D,0x04,0x11, 0xC3 };            // lea rax,[rcx+rdx]; ret
    static const unsigned char b[] = { 0x48,0x89,0x54,0x24,0x10, 0x48,0x89,0xC8, 0x48,0x29,0xD0, 0xC3 }; // mov rax,rcx; sub rax,rdx; ret
    memcpy(g_code, a, sizeof(a)); memcpy(g_code + 64, b, sizeof(b));
    FlushInstructionCache(GetCurrentProcess(), g_code, 4096);
    f0 = (fn_t)g_code; f1 = (fn_t)(g_code + 64);
}
static const unsigned char kExpect[5] = { 0x48,0x89,0x54,0x24,0x10 };
static fn_t g_o0, g_o1;
static u64 d0(u64 a, u64 b) { return g_o0(a, b) * 10; }        // the "hook": the original's result times 10
static u64 d1(u64 a, u64 b) { return g_o1(a, b) * 100; }
static double ms_since(LARGE_INTEGER t0) { LARGE_INTEGER t, f; QueryPerformanceCounter(&t); QueryPerformanceFrequency(&f); return (t.QuadPart - t0.QuadPart) * 1000.0 / f.QuadPart; }
static void stats(double v[8]) { radiant_hookgate_stats(v, 8); }

// A fake stonehearthd.dll image in memory for lhl_arm_image (the engine identity check before any byte is written):
// SizeOfImage reserved, the header page and the two hash sites' pages committed; MZ / PE / x64 headers with the given
// stamp and size; the expected 16 bytes at both sites (bad0 / bad1: one byte of that site differs)
static const unsigned char kE0[16] = { 0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x53,0x56,0x57,0x48,0x81,0xEC };
static const unsigned char kE1[16] = { 0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x53,0x56,0x57,0x41,0x54,0x41 };
static unsigned char* make_image(DWORD stamp, DWORD size, bool peOk, bool bad0, bool bad1) {
    unsigned char* b = (unsigned char*)VirtualAlloc(nullptr, LHL_ENGINE_SIZE, MEM_RESERVE, PAGE_NOACCESS);
    if (!b) return nullptr;
    VirtualAlloc(b, 4096, MEM_COMMIT, PAGE_READWRITE);
    VirtualAlloc(b + 0x70E000, 0x2000, MEM_COMMIT, PAGE_EXECUTE_READ);   // the engine's code pages: not writable
    auto* dos = (IMAGE_DOS_HEADER*)b; dos->e_magic = IMAGE_DOS_SIGNATURE; dos->e_lfanew = 0x100;
    auto* nt = (IMAGE_NT_HEADERS64*)(b + 0x100);
    nt->Signature = peOk ? IMAGE_NT_SIGNATURE : 0x4550 + 0x10000; nt->FileHeader.Machine = IMAGE_FILE_MACHINE_AMD64;
    nt->FileHeader.TimeDateStamp = stamp; nt->OptionalHeader.Magic = IMAGE_NT_OPTIONAL_HDR64_MAGIC; nt->OptionalHeader.SizeOfImage = size;
    DWORD old; VirtualProtect(b + 0x70E000, 0x2000, PAGE_EXECUTE_READWRITE, &old);
    memcpy(b + LHL_RVA_HASH_SMOD, kE0, 16); memcpy(b + LHL_RVA_HASH_FOLDER, kE1, 16);
    if (bad0) b[LHL_RVA_HASH_SMOD + 15] ^= 0x01;
    if (bad1) b[LHL_RVA_HASH_FOLDER + 13] ^= 0x01;
    VirtualProtect(b + 0x70E000, 0x2000, PAGE_EXECUTE_READ, &old);
    return b;
}
// the image cases: armed (want 1) or not (want the reason code), and with no arming not one byte changed at either site
static void image_case(const char* name, unsigned char* img, int wantResult) {
    unsigned char before0[16] = {}, before1[16] = {};
    if (img) { memcpy(before0, img + LHL_RVA_HASH_SMOD, 16); memcpy(before1, img + LHL_RVA_HASH_FOLDER, 16); }
    int armed = lhl_arm_image(img);
    double v[8]; stats(v);
    CHECK(armed == (wantResult == 1) && (int)v[7] == wantResult, "%s: arm %d, reason %d (want %d)", name, armed, (int)v[7], wantResult);
    if (!img) return;
    if (wantResult == 1) {
        CHECK(img[LHL_RVA_HASH_SMOD] == 0xE9 && img[LHL_RVA_HASH_FOLDER] == 0xE9, "%s: both sites are jmp -> gate", name);
        CHECK(!memcmp(img + LHL_RVA_HASH_SMOD + 5, before0 + 5, 11) && !memcmp(img + LHL_RVA_HASH_FOLDER + 5, before1 + 5, 11), "%s: only the 5 bytes of each entry changed", name);
        MEMORY_BASIC_INFORMATION m0, m1; VirtualQuery(img + LHL_RVA_HASH_SMOD, &m0, sizeof(m0)); VirtualQuery(img + LHL_RVA_HASH_FOLDER, &m1, sizeof(m1));
        CHECK(m0.Protect == PAGE_EXECUTE_READ && m1.Protect == PAGE_EXECUTE_READ, "%s: the code pages are read-only again (%lx, %lx)", name, m0.Protect, m1.Protect);
        MEMORY_BASIC_INFORMATION ms; VirtualQuery((void*)lhl_orig[0], &ms, sizeof(ms));
        CHECK(ms.Protect == PAGE_EXECUTE_READ, "%s: the gate's stub page is execute + read only, never writable (%lx)", name, ms.Protect);
    } else {
        CHECK(!memcmp(img + LHL_RVA_HASH_SMOD, before0, 16) && !memcmp(img + LHL_RVA_HASH_FOLDER, before1, 16), "%s: not one byte written at either site", name);
        void* o0 = (void*)1; CHECK(radiant_hookgate((void*)d0, (void*)d1, &o0, nullptr) == 0 && o0 == (void*)1, "%s: radiant_hookgate returns 0 (the hook patches by its own checks)", name);
    }
}

static int child(const char* c) {
    make_code();
    if (!strcmp(c, "wrongbytes")) {
        static const unsigned char other[5] = { 0x40,0x53,0x48,0x83,0xEC };
        CHECK(!lhl_arm(g_code, g_code + 64, other, other, 5), "different prologue bytes: not armed");
        CHECK(g_code[0] == 0x48, "the site is untouched");
        void* o0 = (void*)1; CHECK(radiant_hookgate((void*)d0, (void*)d1, &o0, nullptr) == 0, "unarmed: radiant_hookgate returns 0");
        CHECK(f0(2, 3) == 5, "the function still runs as before");
    } else if (!strcmp(c, "register")) {
        CHECK(lhl_arm(g_code, g_code + 64, kExpect, kExpect, 5), "armed");
        CHECK(g_code[0] == 0xE9 && g_code[64] == 0xE9, "both sites are jmp -> gate");
        u64 r = 0; LARGE_INTEGER t0; QueryPerformanceCounter(&t0); double took = 0;
        std::thread t([&] { r = f0(2, 3); took = ms_since(t0); });
        Sleep(150);
        CHECK(r == 0, "a call before the registration waits");
        CHECK(radiant_hookgate((void*)d0, (void*)d1, (void**)&g_o0, (void**)&g_o1) == 1, "registered");
        t.join();
        CHECK(r == 50, "the waiting call ran the detour: %llu (want 50)", r);
        CHECK(took >= 140 && took < 1000, "it waited ~150 ms (%.0f ms)", took);
        CHECK(f0(7, 1) == 80 && f1(7, 1) == 600, "both detours in: f0 %llu, f1 %llu", f0(7, 1), f1(7, 1));
        CHECK(g_o0(7, 1) == 8 && g_o1(7, 1) == 6, "the trampolines run the originals");
        double v[8]; stats(v);
        CHECK(v[0] == 1 && v[2] == 1 && v[3] == 0 && v[4] >= 140, "stats: armed, 1 wait (%.0f ms), 0 timeouts", v[4]);
    } else if (!strcmp(c, "timeout")) {
        CHECK(lhl_arm(g_code, g_code + 64, kExpect, kExpect, 5), "armed");
        LARGE_INTEGER t0; QueryPerformanceCounter(&t0);
        u64 r = f0(2, 3); double took = ms_since(t0);
        CHECK(r == 5, "no registration: the original after the wait (%llu)", r);
        CHECK(took >= LHL_GATE_MS - 50 && took < LHL_GATE_MS + 1000, "waited the bound (%.0f ms, bound %d)", took, LHL_GATE_MS);
        QueryPerformanceCounter(&t0); r = f1(9, 4); took = ms_since(t0);
        CHECK(r == 5 && took < 50, "after the timeout no call waits (%.1f ms)", took);
        double v[8]; stats(v);
        CHECK(v[3] == 1, "stats: 1 timeout");
        CHECK(radiant_hookgate((void*)d0, (void*)d1, (void**)&g_o0, (void**)&g_o1) == 1 && f0(2, 3) == 50, "a late registration still takes over");
    } else if (!strcmp(c, "release")) {
        CHECK(lhl_arm(g_code, g_code + 64, kExpect, kExpect, 5), "armed");
        lhl_release();
        LARGE_INTEGER t0; QueryPerformanceCounter(&t0);
        u64 r = f0(2, 3); double took = ms_since(t0);
        CHECK(r == 5 && took < 50, "released: the original at once (%llu, %.1f ms)", r, took);
        CHECK(radiant_hookgate((void*)d0, (void*)d1, (void**)&g_o0, (void**)&g_o1) == 1 && f0(2, 3) == 50 && f1(3, 2) == 100, "a later registration takes over");
        CHECK(radiant_hookgate(nullptr, nullptr, nullptr, nullptr) == 1 && f0(2, 3) == 5, "registering NULL goes back to the originals");
    } else if (!strcmp(c, "concurrent")) {
        CHECK(lhl_arm(g_code, g_code + 64, kExpect, kExpect, 5), "armed");
        std::atomic<bool> stop{ false }, registered{ false };
        std::atomic<int> bad{ 0 }, lateOriginal{ 0 }; std::atomic<long long> calls{ 0 };
        std::vector<std::thread> ts;
        for (int i = 0; i < 8; i++) ts.emplace_back([&, i] {
            while (!stop) {
                bool after = registered.load();
                u64 a = 100 + i, b = i;
                u64 r0 = f0(a, b), r1 = f1(a, b);
                calls += 2;
                if ((r0 != a + b && r0 != (a + b) * 10) || (r1 != a - b && r1 != (a - b) * 100)) bad++;
                if (after && (r0 != (a + b) * 10 || r1 != (a - b) * 100)) lateOriginal++;
            }
        });
        Sleep(100);
        radiant_hookgate((void*)d0, (void*)d1, (void**)&g_o0, (void**)&g_o1);
        registered = true;
        Sleep(300); stop = true;
        for (auto& t : ts) t.join();
        CHECK(bad == 0, "every result is the original's or the detour's (%d bad)", bad.load());
        CHECK(lateOriginal == 0, "after the registration every call runs the detours (%d did not)", lateOriginal.load());
        CHECK(calls > 1000, "the threads ran (%lld calls)", calls.load());
        double v[8]; stats(v);
        CHECK(v[2] >= 1 && v[3] == 0, "stats: %.0f waits, 0 timeouts", v[2]);
    } else if (!strcmp(c, "image_ok")) {
        image_case(c, make_image(LHL_ENGINE_STAMP, LHL_ENGINE_SIZE, true, false, false), 1);
    } else if (!strcmp(c, "image_stamp")) {
        image_case(c, make_image(LHL_ENGINE_STAMP + 1, LHL_ENGINE_SIZE, true, false, false), -2);
    } else if (!strcmp(c, "image_size")) {
        image_case(c, make_image(LHL_ENGINE_STAMP, LHL_ENGINE_SIZE + 0x1000, true, false, false), -2);
    } else if (!strcmp(c, "image_pe")) {
        image_case(c, make_image(LHL_ENGINE_STAMP, LHL_ENGINE_SIZE, false, false, false), -2);
    } else if (!strcmp(c, "image_bytes0")) {
        image_case(c, make_image(LHL_ENGINE_STAMP, LHL_ENGINE_SIZE, true, true, false), -3);
    } else if (!strcmp(c, "image_bytes1")) {
        image_case(c, make_image(LHL_ENGINE_STAMP, LHL_ENGINE_SIZE, true, false, true), -3);
    } else if (!strcmp(c, "image_none")) {
        image_case(c, nullptr, -1);
    } else { printf("unknown case %s\n", c); return 2; }
    printf("%s: %d checks, %d failed\n", c, g_checks, g_fail);
    return g_fail ? 1 : 0;
}

int main(int argc, char** argv) {
    if (argc >= 3 && !strcmp(argv[1], "child")) return child(argv[2]);
    char exe[MAX_PATH]; GetModuleFileNameA(nullptr, exe, MAX_PATH);
    int failed = 0;
    const char* cases[] = { "wrongbytes", "register", "timeout", "release", "concurrent",
                            "image_ok", "image_stamp", "image_size", "image_pe", "image_bytes0", "image_bytes1", "image_none" };
    const int nCases = (int)(sizeof(cases) / sizeof(cases[0]));
    for (const char* c : cases) {
        char cmd[MAX_PATH + 64]; sprintf_s(cmd, "\"%s\" child %s", exe, c);
        STARTUPINFOA si = { sizeof(si) }; PROCESS_INFORMATION pi = {};
        DWORD code = 99;
        if (CreateProcessA(nullptr, cmd, nullptr, nullptr, FALSE, 0, nullptr, nullptr, &si, &pi)) {
            WaitForSingleObject(pi.hProcess, 30000); GetExitCodeProcess(pi.hProcess, &code); CloseHandle(pi.hThread); CloseHandle(pi.hProcess);
        }
        if (code != 0) { failed++; printf("[%s] FAILED (exit %lu)\n", c, code); }
    }
    printf("%s: %d of %d cases failed\n", failed ? "FAILED" : "PASSED", failed, nCases);
    return failed ? 1 : 0;
}
