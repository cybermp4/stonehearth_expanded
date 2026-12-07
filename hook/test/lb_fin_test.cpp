// lb_fin_test.cpp - offline test of the hook's lb_fin_skip (hook\src\lb_finalize.h, docs\ai_cost.md section 3).
// Maps the REAL stonehearthd.dll as an image without resolving its imports (LoadLibraryEx DONT_RESOLVE_DLL_REFERENCES)
// and runs lbfin::install on it, plus the verify hook against the REAL Lua DLL.
//  A. mode 1 on the real image: the site checks pass, exactly 2 bytes change (EB 4F at 0x10D9F29), and the jump lands on
//     0x10D9F7A (the dependency loop). The skipped block is the lookup and nothing else: its two exits are both 0x10D9F7A
//     (the nil path's `jmp` at 0x10D9F5F and the fall-through after the call at 0x10D9F75), and it stores nothing on the
//     stack (its exact bytes are compared by install; they write only rcx, rdx, r8 and, through the calls, rax)
//  B. a changed byte anywhere in the checked block, the prologue, the target or the string -> OFF, nothing written
//  C. mode 2: install_hook is asked for 0x10D9F00 with the real prologue and 6 stolen bytes. The verify hook, run on a real
//     Lua state with a userdata at index 1: its __index is asked for "__finalize" once, the engine's function (a stand-in)
//     then sees the same stack, nil answers are counted as not found, a function answer as found (with a log line)
// Usage: lb_fin_test.exe <stonehearthd.dll> <lua-5.1.5.dll>
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cstdarg>
#include <string>
#include <vector>

struct lua_State;
static std::vector<std::string> g_log;
static void logf(const char* fmt, ...) { char b[1024]; va_list a; va_start(a, fmt); vsnprintf(b, sizeof b, fmt, a); va_end(a); g_log.push_back(b); }
struct ThreadSet { std::vector<HANDLE> handles; };
static bool suspend_others(ThreadSet&, uint8_t*, size_t) { return true; }
static void resume_all(ThreadSet&) {}
static bool write_code(uint8_t* site, const void* bytes, size_t n) {   // the hook's write_code without the codemem note
    DWORD old = 0, tmp = 0;
    if (!VirtualProtect(site, n, PAGE_EXECUTE_READWRITE, &old)) return false;
    memcpy(site, bytes, n);
    VirtualProtect(site, n, old, &tmp);
    FlushInstructionCache(GetCurrentProcess(), site, n);
    return true;
}
static uint8_t* g_hookTarget; static const uint8_t* g_hookExpect; static size_t g_hookStolen; static void* g_hookDetour;
static int fake_engine_fin(lua_State* L);
static void* install_hook(uint8_t* target, const uint8_t* expect, size_t stolen, void* detour, const char*, void** trampOut = nullptr) {
    g_hookTarget = target; g_hookExpect = expect; g_hookStolen = stolen; g_hookDetour = detour;
    if (trampOut) *trampOut = (void*)fake_engine_fin;
    return (void*)fake_engine_fin;
}
#include "../src/lb_finalize.h"

static int g_fail;
#define CHECK(c, ...) do { if (!(c)) { g_fail++; printf("FAILED: "); printf(__VA_ARGS__); printf("\n"); } } while (0)
static bool logged(const char* s) { for (auto& l : g_log) if (l.find(s) != std::string::npos) return true; return false; }

// the real Lua API for part C
typedef lua_State* (*newstate_t)(); typedef void (*close_t)(lua_State*); typedef void (*openlibs_t)(lua_State*);
typedef int (*loadstring_t)(lua_State*, const char*); typedef int (*pcall_t)(lua_State*, int, int, int);
typedef void* (*newuserdata_t)(lua_State*, size_t); typedef int (*setmetatable_t)(lua_State*, int);
typedef int (*gettop_t)(lua_State*); typedef void (*getglobal_t)(lua_State*, int, const char*);
typedef const char* (*tostring_t)(lua_State*, int, size_t*); typedef void* (*touserdata_t)(lua_State*, int);
static gettop_t l_gettop; static touserdata_t l_touserdata; static void* g_ud; static int g_engineCalls, g_engineTop; static bool g_engineSameUd;
static int fake_engine_fin(lua_State* L) {                  // the engine's function (stand-in): what stack does it get?
    g_engineCalls++; g_engineTop = l_gettop(L); g_engineSameUd = l_touserdata(L, 1) == g_ud;
    return 0;
}

int main(int argc, char** argv) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    if (argc < 3) { printf("usage: lb_fin_test.exe <stonehearthd.dll> <lua-5.1.5.dll>\n"); return 2; }
    wchar_t wpath[MAX_PATH]; MultiByteToWideChar(CP_UTF8, 0, argv[1], -1, wpath, MAX_PATH);
    HMODULE lua = LoadLibraryA(argv[2]);
    if (!lua) { printf("cannot load %s\n", argv[2]); return 2; }

    // A: mode 1 on the real image
    {
        HMODULE eng = LoadLibraryExW(wpath, nullptr, DONT_RESOLVE_DLL_REFERENCES);
        if (!eng) { printf("cannot map %s (%lu)\n", argv[1], GetLastError()); return 2; }
        uint8_t* fn = (uint8_t*)eng + lbfin::kRvaFin;
        std::vector<uint8_t> before(fn, fn + 0xF0);
        // the block's exits and writes, on the real bytes (instruction starts from the disassembly, engine build TDS 0x5C33BC76)
        const uint8_t* b = (uint8_t*)eng + lbfin::kRvaSkipFrom;
        CHECK(b[0x5F - 0x29] == 0xEB && (uint8_t*)eng + 0x10D9F61 + (int8_t)b[0x5F - 0x29 + 1] == (uint8_t*)eng + lbfin::kRvaSkipTo + 0, "A: the nil path's jmp goes to 0x10D9F7A");
        CHECK(b[0x75 - 0x29] == 0xE8 && 0x10D9F7A == 0x10D9F75 + 5, "A: the call path falls through to 0x10D9F7A");
        CHECK(b[0x55 - 0x29] == 0x75 && 0x10D9F57 + (int8_t)b[0x55 - 0x29 + 1] == 0x10D9F61, "A: the branch stays inside the block");
        // register writes in the block: mov rcx,rbx (48 8B CB), lea/mov edx, or edx, xor r8d, lea edx,[r8+1], test eax
        // only (rcx / rdx / r8 / eax: volatile); no stack store (no 89 44/4C/54/5C/6C/74/7C 24)
        bool storeToStack = false;
        for (size_t i = 0; i + 3 < sizeof(lbfin::kSkipBlock); i++) if (b[i] == 0x89 && (b[i + 2] == 0x24) && ((b[i + 1] & 0xC7) == 0x44)) storeToStack = true;
        CHECK(!storeToStack, "A: the skipped block stores nothing on the stack");
        g_log.clear();
        lbfin::install(eng, lua, 1);
        CHECK(logged("lb_fin_skip (luabind finalizer without the __finalize lookup): ON"), "A: mode 1 ON (log: %s)", g_log.empty() ? "" : g_log.back().c_str());
        int changed = 0, firstAt = -1;
        for (size_t i = 0; i < before.size(); i++) if (fn[i] != before[i]) { changed++; if (firstAt < 0) firstAt = (int)i; }
        CHECK(changed == 2 && firstAt == 0x29 && fn[0x29] == 0xEB && fn[0x2A] == 0x4F, "A: exactly EB 4F at 0x10D9F29 (%d bytes changed, first at +0x%X)", changed, firstAt);
        CHECK(fn + 0x29 + 2 + (int8_t)fn[0x2A] == (uint8_t*)eng + lbfin::kRvaSkipTo, "A: the jump lands on 0x10D9F7A");
        // a second install sees its own patch: the block differs now -> OFF, nothing more written
        g_log.clear();
        lbfin::install(eng, lua, 1);
        CHECK(logged("OFF (engine bytes differ)") && fn[0x29] == 0xEB && fn[0x2B] == before[0x2B], "A: a second install stands down");
        FreeLibrary(eng);
    }
    printf("A ok\n");

    // B: any changed byte -> OFF and untouched
    {
        const uint32_t probes[] = { lbfin::kRvaFin + 3, lbfin::kRvaSkipFrom + 3, lbfin::kRvaSkipFrom + 40, lbfin::kRvaSkipFrom + 80,
                                    lbfin::kRvaSkipTo + 1, lbfin::kRvaFinalizeStr + 4 };
        for (uint32_t rva : probes) {
            HMODULE eng = LoadLibraryExW(wpath, nullptr, DONT_RESOLVE_DLL_REFERENCES);
            uint8_t* p = (uint8_t*)eng + rva;
            DWORD old; VirtualProtect(p, 1, PAGE_READWRITE, &old); *p ^= 0x01; VirtualProtect(p, 1, old, &old);
            uint8_t* site = (uint8_t*)eng + lbfin::kRvaSkipFrom;
            const uint8_t s0 = site[0], s1 = site[1];
            g_log.clear();
            lbfin::install(eng, lua, 1);
            CHECK(logged("OFF (engine bytes differ)") && site[0] == s0 && site[1] == s1, "B: a changed byte at 0x%X -> OFF, untouched", rva);
            FreeLibrary(eng);
        }
    }
    printf("B ok\n");

    // C: mode 2 (verify) on the real image, the hook on a real Lua state
    {
        HMODULE eng = LoadLibraryExW(wpath, nullptr, DONT_RESOLVE_DLL_REFERENCES);
        g_log.clear();
        lbfin::install(eng, lua, 2);
        CHECK(logged("VERIFY (lookup kept") && g_hookTarget == (uint8_t*)eng + lbfin::kRvaFin && g_hookStolen == 6
              && memcmp(g_hookExpect, (uint8_t*)eng + lbfin::kRvaFin, 16) == 0, "C: install_hook asked for 0x10D9F00, real prologue, 6 stolen");
        CHECK(((uint8_t*)eng)[lbfin::kRvaSkipFrom] == 0x48, "C: verify does not patch the block");
        FreeLibrary(eng);
        if (!lbfin::g_finOrig) { printf("FAIL (%d; verify did not install, so the hook was not run)\n", g_fail); return 1; }

        auto newstate = (newstate_t)GetProcAddress(lua, "luaL_newstate"); auto openlibs = (openlibs_t)GetProcAddress(lua, "luaL_openlibs");
        auto loadstr = (loadstring_t)GetProcAddress(lua, "luaL_loadstring"); auto pcall = (pcall_t)GetProcAddress(lua, "lua_pcall");
        auto newud = (newuserdata_t)GetProcAddress(lua, "lua_newuserdata"); auto setmt = (setmetatable_t)GetProcAddress(lua, "lua_setmetatable");
        auto getglobal = (getglobal_t)GetProcAddress(lua, "lua_getfield"); auto close = (close_t)GetProcAddress(lua, "lua_close");
        auto tostr = (tostring_t)GetProcAddress(lua, "lua_tolstring");
        l_gettop = (gettop_t)GetProcAddress(lua, "lua_gettop"); l_touserdata = (touserdata_t)GetProcAddress(lua, "lua_touserdata");
        lua_State* L = newstate(); openlibs(L);
        // two metatables: __index answers nil (every class in the game) / a function (what lb_fin_skip=1 must never meet)
        CHECK(loadstr(L, "asked = {} "
                         "mt_nil = { __index = function(o, k) asked[#asked + 1] = k; return nil end } "
                         "mt_fn = { __index = function(o, k) asked[#asked + 1] = k; return function() end end }") == 0 && pcall(L, 0, 0, 0) == 0, "C: setup");
        const char* mts[2] = { "mt_nil", "mt_fn" };
        for (int round = 0; round < 2; round++) {
            g_ud = newud(L, 64);
            getglobal(L, -10002, mts[round]); setmt(L, -2);
            const long long calls0 = lbfin::g_calls, found0 = lbfin::g_found;
            g_engineCalls = 0; g_log.clear();
            const int r = lbfin::hk_fin_verify(L);
            CHECK(r == 0 && g_engineCalls == 1 && g_engineTop == 1 && g_engineSameUd, "C %s: the engine's function runs once on the same stack (top %d)", mts[round], g_engineTop);
            CHECK(lbfin::g_calls == calls0 + 1 && lbfin::g_found == found0 + (round == 1 ? 1 : 0), "C %s: counted (found %lld)", mts[round], (long long)lbfin::g_found);
            CHECK(round == 0 ? g_log.empty() : logged("lb_fin_skip VERIFY: a luabind instance answered __finalize with a function value"), "C %s: log", mts[round]);
            CHECK(l_gettop(L) == 1, "C %s: stack as before", mts[round]);
            ((void (*)(lua_State*, int))GetProcAddress(lua, "lua_settop"))(L, 0);
            // the __index was asked exactly once, for "__finalize"
            const int ok = loadstr(L, "assert(#asked == 1 and asked[1] == '__finalize', 'asked ' .. #asked .. ' ' .. tostring(asked[1])); asked = {}");
            const int pr = ok == 0 ? pcall(L, 0, 0, 0) : -1;
            CHECK(pr == 0, "C %s: __index asked once for __finalize (%s)", mts[round], pr == 0 ? "" : tostr(L, -1, nullptr));
            ((void (*)(lua_State*, int))GetProcAddress(lua, "lua_settop"))(L, 0);
        }
        close(L);
    }
    printf("C ok\n");
    if (g_fail) { printf("FAIL (%d)\n", g_fail); return 1; }
    printf("PASS\n");
    return 0;
}
