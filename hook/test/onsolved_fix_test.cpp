// onsolved_fix_test.cpp - offline test of hook\src\onsolved_fix.h (astar_solved_uaf_fix, GitHub issue 8).
//  1. stonehearthd.dll (default C:\Dev\Stonehearth\x64\stonehearthd.dll, opened read-only; RVAs mapped through the
//     section table): osfix::state() says "stock" on the real bytes, "already patched" on a copy with the patch, and
//     "differs" when any checked byte (site, entry save, the store after, the frame setup) is changed.
//  2. OnSolved (0xB4D7E0, 6445 bytes) writes [rbp-60h] exactly once (0xB4D821, the entry save) and never takes its
//     address, so the copy is unchanged when the patched code reads it (byte scan of the function for every
//     mov/lea/imm-store encoding with ModRM [rbp+disp8 0xA0]).
//  3. The patched 15 bytes are run on a fake OnSolved frame whose destination pointer points into a DECOMMITTED page (the
//     issue 8 situation): they return the id saved at entry and never touch the page. The stock read (mov rax,[rbp+340h];
//     mov rcx,[rax]; mov rax,[rcx+8] = get_q8 inlined) on the same frame raises the access violation of the dump.
// Usage: onsolved_fix_test.exe [stonehearthd.dll]   Exit code 0 = every check passed.
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <vector>
#include "onsolved_fix.h"

static int g_checks, g_fails;
static void check(bool ok, const char* what) { g_checks++; if (!ok) { g_fails++; printf("FAIL: %s\n", what); } }

struct Image {
    std::vector<uint8_t> file;
    struct Sec { uint32_t va, vsize, raw, rawsize; };
    std::vector<Sec> secs;
    uint8_t* at(uint32_t rva) {
        for (auto& s : secs) if (rva >= s.va && rva < s.va + s.rawsize) return file.data() + s.raw + (rva - s.va);
        static uint8_t zero[64]; return zero;
    }
};
static bool load(const char* path, Image& im) {
    FILE* f = fopen(path, "rb");
    if (!f) return false;
    fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
    im.file.resize((size_t)n);
    size_t got = fread(im.file.data(), 1, (size_t)n, f); fclose(f);
    if (got != (size_t)n || n < 0x400) return false;
    auto dh = (IMAGE_DOS_HEADER*)im.file.data(); auto nh = (IMAGE_NT_HEADERS64*)(im.file.data() + dh->e_lfanew);
    auto sh = IMAGE_FIRST_SECTION(nh);
    for (int i = 0; i < nh->FileHeader.NumberOfSections; i++) im.secs.push_back({ sh[i].VirtualAddress, sh[i].Misc.VirtualSize, sh[i].PointerToRawData, sh[i].SizeOfRawData });
    return true;
}

// runs `body` (machine code using rbp as the frame) as: push rbp; mov rbp, rcx; <body>; pop rbp; ret
typedef uint64_t (*frame_fn)(uint64_t rbp);
static uint64_t run(const uint8_t* body, size_t n, uint64_t rbp, bool* faulted) {
    uint8_t* code = (uint8_t*)VirtualAlloc(nullptr, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    size_t k = 0;
    code[k++] = 0x55; code[k++] = 0x48; code[k++] = 0x89; code[k++] = 0xCD;   // push rbp; mov rbp, rcx
    memcpy(code + k, body, n); k += n;
    code[k++] = 0x5D; code[k++] = 0xC3;                                        // pop rbp; ret
    // x64 unwind data for the stub (push rbp at offset 0, prolog 1 byte), so a fault inside it unwinds to our __except
    const size_t ui = (k + 7) & ~(size_t)7;
    code[ui + 0] = 1;                  // version 1, no flags
    code[ui + 1] = 1;                  // size of prolog
    code[ui + 2] = 1;                  // one unwind code
    code[ui + 3] = 0;                  // no frame register
    code[ui + 4] = 1;                  // code offset: after push rbp
    code[ui + 5] = (uint8_t)(0 /*UWOP_PUSH_NONVOL*/ | (5 /*rbp*/ << 4));
    RUNTIME_FUNCTION* rf = (RUNTIME_FUNCTION*)(code + ui + 8);
    rf->BeginAddress = 0; rf->EndAddress = (DWORD)k; rf->UnwindData = (DWORD)ui;
    RtlAddFunctionTable(rf, 1, (DWORD64)code);
    DWORD old; VirtualProtect(code, 4096, PAGE_EXECUTE_READ, &old); FlushInstructionCache(GetCurrentProcess(), code, k);
    uint64_t r = 0; *faulted = false;
    __try { r = ((frame_fn)code)(rbp); } __except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH) { *faulted = true; }
    RtlDeleteFunctionTable(rf);
    VirtualFree(code, 0, MEM_RELEASE);
    return r;
}

int main(int argc, char** argv) {
    const char* path = argc > 1 ? argv[1] : "C:\\Dev\\Stonehearth\\x64\\stonehearthd.dll";
    Image im;
    if (!load(path, im)) { printf("cannot read %s\n", path); return 2; }
    auto eng = [&](uint32_t rva) { return (const uint8_t*)im.at(rva); };

    // 1. the state of the real bytes, a patched copy and broken copies
    check(osfix::state(eng) == osfix::kStockCode, "the real engine bytes are reported as stock");
    {
        Image p = im; memcpy(p.at(osfix::kRvaSite), osfix::kPatched, osfix::kLen);
        check(osfix::state([&](uint32_t rva) { return (const uint8_t*)p.at(rva); }) == osfix::kAlreadyPatched, "a patched copy is reported as already patched");
    }
    const uint32_t flips[] = { osfix::kRvaSite, osfix::kRvaSite + 7, osfix::kRvaSite + 14, osfix::kRvaEntrySave + 1, osfix::kRvaEntrySave + 8,
                               osfix::kRvaAfter + 3, osfix::kRvaPrologueRbp + 5 };
    for (uint32_t rva : flips) {
        Image b = im; b.at(rva)[0] ^= 0x01;
        char what[96]; snprintf(what, sizeof what, "a changed byte at 0x%X is refused", rva);
        check(osfix::state([&](uint32_t r2) { return (const uint8_t*)b.at(r2); }) == osfix::kDiffers, what);
    }

    // 2. [rbp-60h] in OnSolved: one write (the entry save), address never taken
    {
        const uint8_t* f = im.at(osfix::kRvaOnSolved); const uint32_t len = 6445;
        int writes = 0, leas = 0, imm = 0; uint32_t firstWrite = 0;
        for (uint32_t i = 1; i + 2 < len; i++) {
            const uint8_t op = f[i], modrm = f[i + 1], disp = f[i + 2];
            const bool rbpA0 = (modrm & 0xC7) == 0x45 && disp == 0xA0;       // mod 01, rm 101 (rbp), disp8 -0x60
            if (!rbpA0) continue;
            if (op == 0x89 || op == 0x88) { writes++; if (!firstWrite) firstWrite = osfix::kRvaOnSolved + i - 1; }
            if (op == 0x8D) leas++;
            if (op == 0xC7 || op == 0xC6) imm++;
        }
        check(writes == 1 && firstWrite == osfix::kRvaEntrySave + 5, "OnSolved writes [rbp-60h] once, at 0xB4D821 (the entry save)");
        check(leas == 0, "OnSolved never takes the address of [rbp-60h]");
        check(imm == 0, "OnSolved never stores an immediate into [rbp-60h]");
        printf("[rbp-60h] in OnSolved: %d register write(s) (first at 0x%X), %d lea, %d immediate store(s)\n", writes, firstWrite, leas, imm);
    }

    // 3. run the patched bytes and the stock read on a frame whose destination is a decommitted page
    {
        uint8_t* dstPage = (uint8_t*)VirtualAlloc(nullptr, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        uint8_t* dst = dstPage + 0x620;                                   // the dump's destination: ...620
        *(uint64_t*)(dst + 8) = 0x0102030405060708ull;                    // its id while alive
        VirtualFree(dstPage, 4096, MEM_DECOMMIT);                         // freed + decommitted (segment heap)
        static uint64_t frame[0x200];                                     // rbp = frame + 0x100 qwords
        memset(frame, 0, sizeof frame);
        const uint64_t rbp = (uint64_t)&frame[0x100];
        uint64_t closest = (uint64_t)dst;                                 // the step's local `closest`
        *(uint64_t*)(rbp - 0x60) = 0x0102030405060708ull;                 // id saved at OnSolved entry
        *(uint64_t*)(rbp + 0x340) = (uint64_t)&closest;                   // OnSolved's spilled 3rd argument (&closest)
        bool faulted = false;
        const uint64_t r = run(osfix::kPatched, osfix::kLen, rbp, &faulted);
        check(!faulted, "the patched bytes do not touch the freed destination");
        check(r == 0x0102030405060708ull, "the patched bytes return the id saved at entry");
        static const uint8_t stockInlined[] = { 0x48, 0x8B, 0x85, 0x40, 0x03, 0x00, 0x00,   // mov rax, [rbp+340h]
                                                0x48, 0x8B, 0x08,                           // mov rcx, [rax]
                                                0x48, 0x8B, 0x41, 0x08 };                   // mov rax, [rcx+8] (get_q8)
        check(memcmp(stockInlined, osfix::kStock, 10) == 0, "the inlined stock read starts with the real stock bytes");
        bool stockFault = false;
        run(stockInlined, sizeof stockInlined, rbp, &stockFault);
        check(stockFault, "the stock read faults on the decommitted destination (the issue 8 crash)");
        // and when the destination is alive, stock and patched give the same id
        uint8_t* live = (uint8_t*)VirtualAlloc(nullptr, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        *(uint64_t*)(live + 0x628) = 0x0102030405060708ull; closest = (uint64_t)(live + 0x620);
        bool f1 = false, f2 = false;
        const uint64_t a = run(stockInlined, sizeof stockInlined, rbp, &f1), b = run(osfix::kPatched, osfix::kLen, rbp, &f2);
        check(!f1 && !f2 && a == b, "with a live destination the stock and the patched read give the same id");
        VirtualFree(live, 0, MEM_RELEASE); VirtualFree(dstPage, 0, MEM_RELEASE);
    }
    printf("%d checks, %d failed\n", g_checks, g_fails);
    return g_fails ? 1 : 0;
}
