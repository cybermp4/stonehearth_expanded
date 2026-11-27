// Offline test for native\hook\codemem.h (W^X, beta 4; security re-check O3): the code the hook makes is written while
// only writable, sealed execute + read before use, and never writable + executable; rwx_scan finds any region of ours
// that is. Also the three ways stonehearth_expanded.cpp uses it, end to end on synthetic functions:
//   - an inline hook: target -> relay page (page_near, sealed) -> detour; trampoline = stolen bytes + jmp back
//     (install_hook / patch_call / es_patch_jmp / sensor_dedup);
//   - a stub whose jump target is a DATA slot set after the stub's page is sealed (make_gate / install_mutator_hooks);
//   - many stubs written into one block, the block sealed, only then an IAT-like table switched (install_lua_guard_stubs).
// Exit code 0 = every check passed.
#include "../hook/codemem.h"
#include <cstdio>
#include <vector>

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

static DWORD prot_of(const void* p) { MEMORY_BASIC_INFORMATION m; return VirtualQuery(p, &m, sizeof(m)) ? m.Protect : 0; }
static int self_marker() { return 7; }                  // an address in this exe's code: "the module" for page_near
typedef unsigned long long u64;
typedef u64 (*fn2_t)(u64, u64);
typedef int (*fn0_t)();

// the hook's write_code, as in stonehearth_expanded.cpp (transient, executable, old protection restored, the site noted)
static bool write_code(uint8_t* site, const void* bytes, size_t n) {
    DWORD old = 0, tmp = 0;
    if (!VirtualProtect(site, n, PAGE_EXECUTE_READWRITE, &old)) return false;
    cm::note_patch(site);
    memcpy(site, bytes, n);
    VirtualProtect(site, n, old, &tmp);
    FlushInstructionCache(GetCurrentProcess(), site, n);
    return true;
}
static void abs_jmp(uint8_t* at, const void* to) { at[0] = 0xFF; at[1] = 0x25; memset(at + 2, 0, 4); memcpy(at + 6, &to, 8); }

static fn2_t g_tramp;
static u64 detour(u64 a, u64 b) { return g_tramp(a, b) * 10; }
static int target_a() { return 111; }
static int target_b() { return 222; }

int main() {
    const uint8_t* from = (const uint8_t*)&self_marker;
    // ---- 1. a page near the module: writable, not executable, in rel32 reach of the whole page
    uint8_t* p = cm::page_near(from);
    CHECK(p != nullptr, "page_near gives a page");
    if (!p) return 1;
    CHECK(prot_of(p) == PAGE_READWRITE, "a fresh page is only writable (%lx)", prot_of(p));
    CHECK(cm::reach_page(from, p), "every byte of it is in rel32 reach of the module");
    static const uint8_t ret42[] = { 0xB8, 0x2A, 0x00, 0x00, 0x00, 0xC3 };   // mov eax, 42 ; ret
    memcpy(p, ret42, sizeof(ret42));
    CHECK(cm::seal(p, cm::kPage), "sealed");
    CHECK(prot_of(p) == PAGE_EXECUTE_READ, "after seal: execute + read only (%lx)", prot_of(p));
    CHECK(((fn0_t)p)() == 42, "the sealed code runs");
    CHECK(cm::owns(p), "owns() knows the page");
    CHECK(cm::seal(p, cm::kPage) && prot_of(p) == PAGE_EXECUTE_READ && ((fn0_t)p)() == 42, "sealing twice changes nothing (no decommit of live code)");

    // ---- 2. many pages: never the same one twice, all in reach, more than one reservation
    std::vector<uint8_t*> pages;
    for (int i = 0; i < 600; ++i) { uint8_t* q = cm::page_near(from); if (!q) break; pages.push_back(q); }
    CHECK(pages.size() == 600, "600 more pages (%zu)", pages.size());
    bool distinct = true, inReach = true, allRw = true;
    for (size_t i = 0; i < pages.size(); ++i) {
        if (pages[i] == p) distinct = false;
        if (!cm::reach_page(from, pages[i])) inReach = false;
        if (prot_of(pages[i]) != PAGE_READWRITE) allRw = false;
        for (size_t j = i + 1; j < pages.size() && distinct; ++j) if (pages[i] == pages[j]) distinct = false;
    }
    CHECK(distinct, "no page is handed out twice (a used page is never made writable again)");
    CHECK(inReach && allRw, "all in reach, all only writable until sealed");
    CHECK(cm::g_resN >= 3, "601 pages took %d reservations of 256 pages", cm::g_resN);
    for (uint8_t* q : pages) { memcpy(q, ret42, sizeof(ret42)); cm::seal(q, cm::kPage); }

    // ---- 3. a block anywhere
    uint8_t* blk = cm::page_any(64 * 1024);
    CHECK(blk && prot_of(blk) == PAGE_READWRITE, "page_any: a writable block");
    CHECK(blk && cm::seal(blk, 64 * 1024), "block sealed");
    bool blkRx = true; for (size_t off = 0; blk && off < 64 * 1024; off += cm::kPage) if (prot_of(blk + off) != PAGE_EXECUTE_READ) blkRx = false;
    CHECK(blkRx, "every page of the block is execute + read only");
    int onStack = 0; void* onHeap = malloc(64);
    CHECK(cm::owns(blk) && !cm::owns(&onStack) && !cm::owns(onHeap), "owns(): our block yes, the stack and the heap no");
    free(onHeap);

    // ---- 4. the W^X scan
    const HMODULE mods[1] = { GetModuleHandleW(nullptr) };
    cm::Scan s0 = cm::rwx_scan(mods, 1);
    CHECK(s0.oursRegions == 0, "after sealing everything: 0 writable + executable regions of ours (%d)", s0.oursRegions);
    DWORD old;
    VirtualProtect(pages[100], cm::kPage, PAGE_EXECUTE_READWRITE, &old);       // one of ours left RWX by mistake
    cm::Scan s1 = cm::rwx_scan(mods, 1);
    CHECK(s1.oursRegions == 1 && s1.firstOurs == pages[100], "an RWX page of ours is found (%d, %p)", s1.oursRegions, s1.firstOurs);
    VirtualProtect(pages[100], cm::kPage, PAGE_EXECUTE_READ, &old);
    void* foreign = VirtualAlloc(nullptr, cm::kPage, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);   // someone else's (a JIT)
    cm::Scan s2 = cm::rwx_scan(mods, 1);
    CHECK(s2.oursRegions == 0 && s2.otherRegions == s0.otherRegions + 1, "someone else's RWX memory counts as others' (%d ours, %d others)", s2.oursRegions, s2.otherRegions);
    // a page of existing code we patched (write_code notes it) left RWX: ours, wherever it is
    uint8_t* site = (uint8_t*)foreign;
    VirtualProtect(foreign, cm::kPage, PAGE_EXECUTE_READ, &old);
    const uint8_t nop = 0x90;
    write_code(site + 8, &nop, 1);
    cm::Scan s3 = cm::rwx_scan(mods, 1);
    CHECK(s3.oursRegions == 0, "write_code restores the page: not RWX (%d)", s3.oursRegions);
    VirtualProtect(foreign, cm::kPage, PAGE_EXECUTE_READWRITE, &old);
    cm::Scan s4 = cm::rwx_scan(mods, 1);
    CHECK(s4.oursRegions == 1, "a patched page left RWX is ours (note_patch) (%d)", s4.oursRegions);
    VirtualFree(foreign, 0, MEM_RELEASE);
    // a page of a module we name (this exe's own code) made RWX
    uint8_t* code = (uint8_t*)&self_marker;
    VirtualProtect(code, 1, PAGE_EXECUTE_READWRITE, &old);
    cm::Scan s5 = cm::rwx_scan(mods, 1);
    CHECK(s5.oursRegions >= 1, "an RWX page in a module image we name is ours (%d)", s5.oursRegions);
    VirtualProtect(code, 1, old, &old);
    CHECK(cm::rwx_scan(mods, 1).oursRegions == 0, "restored: 0 again");

    // ---- 5. an inline hook through a sealed relay (install_hook's way)
    uint8_t* fnPage = cm::page_any(cm::kPage);
    static const uint8_t addFn[] = { 0x48,0x89,0x54,0x24,0x10, 0x48,0x8D,0x04,0x11, 0xC3 };   // mov [rsp+10h],rdx ; lea rax,[rcx+rdx] ; ret
    memcpy(fnPage, addFn, sizeof(addFn));
    cm::seal(fnPage, cm::kPage);
    fn2_t f = (fn2_t)fnPage;
    CHECK(f(2, 3) == 5, "the target before the hook: 2 + 3");
    uint8_t* relay = cm::page_near(fnPage + 5);
    uint8_t* tramp = relay + 16;
    abs_jmp(relay, (void*)&detour);
    memcpy(tramp, fnPage, 5); abs_jmp(tramp + 5, fnPage + 5);
    CHECK(cm::seal(relay, cm::kPage), "relay sealed before the site is patched");
    g_tramp = (fn2_t)tramp;
    uint8_t patch[5] = { 0xE9 }; int32_t rel = (int32_t)(relay - (fnPage + 5)); memcpy(patch + 1, &rel, 4);
    CHECK(write_code(fnPage, patch, 5), "site patched");
    CHECK(f(2, 3) == 50 && f(7, 1) == 80, "hooked: the detour runs and calls the original through the trampoline (%llu)", f(2, 3));
    CHECK(prot_of(relay) == PAGE_EXECUTE_READ && prot_of(fnPage) == PAGE_EXECUTE_READ, "relay and target pages: execute + read only");

    // ---- 6. a stub that jumps through a DATA slot set after sealing (make_gate / install_mutator_hooks)
    static void* slot = nullptr;
    uint8_t* stub = cm::page_any(cm::kPage);
    uint8_t* q = stub; void** sp = &slot;
    *q++ = 0x48; *q++ = 0xB8; memcpy(q, &sp, 8); q += 8;             // mov rax, &slot
    *q++ = 0xFF; *q++ = 0x20;                                        // jmp qword ptr [rax]
    CHECK(cm::seal(stub, cm::kPage), "stub sealed with an empty slot");
    slot = (void*)&target_a;                                         // a plain data write: the code page stays sealed
    CHECK(((fn0_t)stub)() == 111, "the stub jumps where the slot points");
    slot = (void*)&target_b;
    CHECK(((fn0_t)stub)() == 222 && prot_of(stub) == PAGE_EXECUTE_READ, "slot changed, stub unchanged and sealed");

    // ---- 7. many stubs in one block, sealed, then the table switched (install_lua_guard_stubs)
    uint8_t* gb = cm::page_any(64 * 1024);
    std::vector<fn0_t> table(126, (fn0_t)&target_a);                 // the "IAT" before the switch
    std::vector<uint8_t*> stubs;
    for (int i = 0; i < 126; ++i) {
        uint8_t* t = gb + i * 16;
        t[0] = 0xB8; int v = 1000 + i; memcpy(t + 1, &v, 4); t[5] = 0xC3;   // mov eax, 1000 + i ; ret
        stubs.push_back(t);
    }
    CHECK(prot_of(gb) == PAGE_READWRITE, "all stubs written while the block is only writable");
    CHECK(cm::seal(gb, 64 * 1024), "block sealed");
    for (int i = 0; i < 126; ++i) table[i] = (fn0_t)stubs[i];        // only now the switch
    bool allOk = true; for (int i = 0; i < 126; ++i) if (table[i]() != 1000 + i) allOk = false;
    CHECK(allOk, "every switched entry runs its stub");

    // ---- 8. a failed seal never leaves usable memory
    LONG f0 = cm::g_sealFails;
    CHECK(!cm::seal(nullptr, cm::kPage) && cm::g_sealFails == f0 + 1, "seal(nullptr) fails and is counted");

    CHECK(cm::rwx_scan(mods, 1).oursRegions == 0, "at the end: 0 writable + executable regions of ours");
    printf("%s: %d checks, %d failed (%ld pages made, %d reservations, %d blocks)\n", g_fail ? "FAILED" : "PASSED", g_checks, g_fail,
           (long)cm::g_pagesMade, cm::g_resN, cm::g_blkN);
    return g_fail ? 1 : 0;
}
