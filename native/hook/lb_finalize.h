// lb_finalize.h - luabind finalizer without the __finalize lookup (features.ini lb_fin_skip). Included by shperf_hook.cpp
// after install_hook(). Off unless lb_fin_skip = 1 | 2. Design and the exactness argument: docs\ai_cost.md section 3.
//
// luabind's destroy_instance (engine 0x10D9F00; luabind object_rep.cpp) is the __gc of every luabind instance, on the
// server and the client Lua state alike:
//   instance = lua_touserdata(L, 1)
//   lua_pushstring(L, "__finalize"); lua_gettable(L, 1)          -- through the instance's metatable / __index
//   if it is nil: lua_pop(L, 1)  else: lua_pushvalue(L, 1); lua_call(L, 1, 0)
//   release_dependency_refs (registry[(char*)instance + i] = nil); ~object_rep (the holder); setmetatable(instance, nil)
// A __finalize exists only on a class made in Lua with luabind's class() that defines one. The engine's other two uses
// of the string are exactly that machinery: Lua-class teardown 0x10E4570 and the base-member copy 0x10E5EC0, which
// skips __init / __finalize. The string occurs once in stonehearthd.dll and no C++ registration names it. No Lua, JS or
// JSON file of the dev copy's mods or of any Workshop item mentions "__finalize" (checked 2026-11-21: 67 archives,
// 35,382 files, plus 69 loose scripts; the control word __init is in 347 of them). So the lookup is always nil, and it
// only costs time: the string push and the instance __index call, ~1 % of the server thread (docs\ai_cost.md 1a).
// What a static check cannot see is a C++ class whose own __index answers any key. Verify mode counts that in game.
//   1 = skip: a 2-byte `jmp short` at 0x10D9F29 (the `lea rdx, "__finalize"` right after lua_touserdata) to the
//       dependency loop at 0x10D9F7A (`xor edi, edi`). The 81 skipped bytes and the jump target are compared first, and
//       the lea must point at "__finalize". The skipped code leaves the stack and rbx / rsi as they were on its nil
//       path, so the rest of the function runs as before.
//   2 = verify: the function stays as it is. An entry hook does the same lookup first, counts the results that are not
//       nil (logged), and then runs the engine's function.
#pragma once

namespace lbfin {

static const uint32_t kRvaFin = 0x10D9F00, kRvaSkipFrom = 0x10D9F29, kRvaSkipTo = 0x10D9F7A, kRvaFinalizeStr = 0x1CB4818;
static const uint8_t kFinPrologue[16] = { 0x40,0x57,0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48 };
static const size_t kFinStolen = 6;                       // push rdi; sub rsp, 30h (whole instructions, not RIP-relative)
static const uint8_t kSkipBlock[81] = {                   // 0x10D9F29 .. 0x10D9F79 (engine build TDS 0x5C33BC76)
    0x48,0x8D,0x15,0xE8,0xA8,0xBD,0x00, 0x48,0x8B,0xCB, 0xE8,0x5A,0xC3,0x00,0x00, 0xBA,0x01,0x00,0x00,0x00, 0x48,0x8B,0xCB,
    0xE8,0x59,0xC3,0x00,0x00, 0x83,0xCA,0xFF, 0x48,0x8B,0xCB, 0xE8,0x84,0xC3,0x00,0x00, 0x48,0x8B,0xCB, 0x85,0xC0, 0x75,0x0A,
    0x8D,0x50,0xFE, 0xE8,0x1B,0xC3,0x00,0x00, 0xEB,0x19, 0xBA,0x01,0x00,0x00,0x00, 0xE8,0x15,0xC3,0x00,0x00, 0x45,0x33,0xC0,
    0x41,0x8D,0x50,0x01, 0x48,0x8B,0xCB, 0xE8,0x20,0xC4,0x00,0x00 };
static const uint8_t kSkipTarget[6] = { 0x33,0xFF, 0x48,0x39,0x7E,0x30 };   // xor edi, edi; cmp [rsi+30h], rdi

typedef int (*fin_t)(lua_State*);
typedef void (*l_pushstring_t)(lua_State*, const char*);
typedef void (*l_gettable_t)(lua_State*, int);
typedef int (*l_type_t)(lua_State*, int);
typedef void (*l_settop_t)(lua_State*, int);
static l_pushstring_t pushstring; static l_gettable_t gettable; static l_type_t type; static l_settop_t settop;
static fin_t g_finOrig;
static volatile LONG64 g_calls, g_found;

// verify: the engine's lookup, done once more before the engine's function (which then does its own)
static int hk_fin_verify(lua_State* L) {
    pushstring(L, "__finalize");
    gettable(L, 1);
    const int t = type(L, -1);
    settop(L, -2);
    const LONG64 n = InterlockedIncrement64(&g_calls);
    if (t != 0) {
        const LONG64 f = InterlockedIncrement64(&g_found);
        if (f <= 5 || (f & 0xFFFF) == 0)
            logf("lb_fin_skip VERIFY: a luabind instance answered __finalize with a %s value (%lld of %lld finalized so far): "
                 "lb_fin_skip=1 would not be exact", t == 6 ? "function" : "non-nil", (long long)f, (long long)n);
    }
    if ((n & 0xFFFFF) == 0)
        logf("lb_fin_skip VERIFY: %lld luabind instances finalized, %lld answered __finalize", (long long)n, (long long)g_found);
    return g_finOrig(L);
}

// 2-byte jmp short at site (suspending the other threads; none can be inside the 7-byte lea it overwrites the start of)
static bool write_jmp_short(uint8_t* site, uint8_t* to, const char* name) {
    const int64_t d = (int64_t)(to - (site + 2));
    if (d < -128 || d > 127) { logf("REFUSED %s: jump out of short range", name); return false; }
    const uint8_t patch[2] = { 0xEB, (uint8_t)(int8_t)d };
    DWORD oldProt;
    for (int attempt = 0; attempt < 20; attempt++) {
        ThreadSet ts;
        if (suspend_others(ts, site + 1, 6)) {
            VirtualProtect(site, 8, PAGE_EXECUTE_READWRITE, &oldProt);
            memcpy(site, patch, 2);
            VirtualProtect(site, 8, oldProt, &oldProt);
            FlushInstructionCache(GetCurrentProcess(), site, 2);
            resume_all(ts);
            logf("patched %-34s at %p (jmp short -> %p)", name, site, to);
            return true;
        }
        resume_all(ts);
        Sleep(5);
    }
    logf("REFUSED %s: a thread kept executing inside the patch", name);
    return false;
}

static void install(HMODULE eng, HMODULE lua, int mode) {
    if (mode <= 0) return;
    uint8_t* fin = (uint8_t*)eng + kRvaFin;
    uint8_t* from = (uint8_t*)eng + kRvaSkipFrom;
    uint8_t* to = (uint8_t*)eng + kRvaSkipTo;
    const char* str = (const char*)eng + kRvaFinalizeStr;
    const bool siteOk = memcmp(fin, kFinPrologue, 16) == 0 && memcmp(from, kSkipBlock, sizeof(kSkipBlock)) == 0
                        && memcmp(to, kSkipTarget, sizeof(kSkipTarget)) == 0
                        && from + 7 + *(const int32_t*)(from + 3) == (const uint8_t*)str && memcmp(str, "__finalize", 11) == 0;
    if (!siteOk) { logf("lb_fin_skip (luabind finalizer without the __finalize lookup): OFF (engine bytes differ)"); return; }
    if (mode == 1) {
        const bool ok = write_jmp_short(from, to, "luabind destroy_instance __finalize lookup");
        logf("lb_fin_skip (luabind finalizer without the __finalize lookup): %s", ok ? "ON" : "OFF (patch failed)");
        return;
    }
    pushstring = (l_pushstring_t)GetProcAddress(lua, "lua_pushstring");
    gettable = (l_gettable_t)GetProcAddress(lua, "lua_gettable");
    type = (l_type_t)GetProcAddress(lua, "lua_type");
    settop = (l_settop_t)GetProcAddress(lua, "lua_settop");
    if (!pushstring || !gettable || !type || !settop) { logf("lb_fin_skip: OFF (a lua export is missing)"); return; }
    install_hook(fin, kFinPrologue, kFinStolen, (void*)hk_fin_verify, "luabind destroy_instance (verify)", (void**)&g_finOrig);
    logf("lb_fin_skip (luabind finalizer without the __finalize lookup): %s", g_finOrig ? "VERIFY (lookup kept; counts the instances that answer __finalize)" : "OFF (hook failed)");
}

}  // namespace lbfin
