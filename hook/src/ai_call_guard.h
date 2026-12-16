// ai_call_guard.h - ai_call_guard=1 (1.1.2, GitHub #21): a Lua error in an AI action no longer ends the game.
//
// The engine calls every method of a Lua action (start_thinking, stop_thinking, start, run, stop, should_start_thinking,
// on_reject) through LuaAction 0x10CB860, whose last step is a plain lua_call(L, 4, 0) at 0x10CB926. When no protected
// call is active on that Lua state, an error in the method goes to the engine's panic function and the game exits
// ("lua panic. forcing application exit"). Here that one call goes through our Lua DLL's radiant_guarded_call
// (hook\lua51\src\ldo.c):
//   - a protected call is active: the same lua_call as before, the error goes where it goes today;
//   - none is active: the error is caught, written to hook.log with its Lua stack, reported to the game as an ordinary
//     script error (_host:report_error, what the AI's own error handler uses), and the method counts as returned. A
//     start_thinking that failed offers nothing, as when it returns early.
// Nothing else changes: the stack, the results (none) and the engine's return value (1) are those of a method that ran.
// Also built by hook\lua51\test\guarded_call_test.cpp.
#pragma once
#include "lua_panic_report.h"

namespace acg {

using lpr::lua_State;
typedef int (*lua_CFunction)(lua_State*);
enum { kGlobals = -10002 };                                // LUA_GLOBALSINDEX
static int (*p_guarded)(lua_State*, int, lua_CFunction);
static int (*p_pcall)(lua_State*, int, int, int);
static void (*p_pushcclosure)(lua_State*, lua_CFunction, int);
static void (*p_pushvalue)(lua_State*, int);
static void (*p_gettable)(lua_State*, int);
static void (*p_call)(lua_State*, int, int);
static volatile LONG g_caught;                             // errors that would have ended the game
static volatile LONG g_bare;                               // calls made outside any protected call, with or without an error

static bool log_now(LONG n) { return n <= 5 || n == 10 || n == 100 || n == 1000 || n % 10000 == 0; }

// _host:report_error(text); runs protected (below), so a missing _host or an error in it costs only this report
static int tell_game(lua_State* L) {                       // 1 = the text
    lpr::g_api.pushstring(L, "_host"); lpr::g_api.rawget(L, kGlobals);
    if (lpr::g_api.type(L, -1) == lpr::TNIL) return 0;
    lpr::g_api.pushstring(L, "report_error"); p_gettable(L, -2);
    p_pushvalue(L, -2); p_pushvalue(L, 1);
    p_call(L, 2, 0);
    return 0;
}
// the message handler: the stack is still as the error left it. Returns the error object unchanged.
static int on_error(lua_State* L) {                        // 1 = the error object
    const LONG n = InterlockedIncrement(&g_caught);
    if (!log_now(n)) return 1;
    char what[512];
    lpr::describe(L, 1, what, sizeof(what));
    LPR_LOG("ai call guard: a Lua error in an AI action outside any protected call (without this guard the game would end "
            "here; %ld so far): %s", (long)n, what);
    lpr::log_fields(L, 1, "ai call guard");
    lpr::log_stack(L, "ai call guard", 1);                 // 0 = this handler
    const int top = lpr::g_api.gettop(L);
    p_pushcclosure(L, tell_game, 0);
    if (lpr::g_api.type(L, 1) == lpr::TSTRING) p_pushvalue(L, 1); else lpr::g_api.pushstring(L, what);
    if (p_pcall(L, 1, 0, 0) != 0) LPR_LOG("ai call guard: the game's own error report failed");
    lpr::g_api.settop(L, top);
    return 1;
}
static void call(lua_State* L, int nargs, int) {           // the one site passes 4, 0
    const int st = p_guarded(L, nargs, on_error);
    if (st < 0) return;                                    // a protected call was active: an ordinary lua_call
    const LONG bare = InterlockedIncrement(&g_bare);
    if (bare == 1 || bare == 1000 || bare % 1000000 == 0)
        LPR_LOG("ai call guard: the engine called an AI action method outside any protected call (%ld so far; an error there "
                "would end the unguarded game)", (long)bare);
    if (st == 4 || st == 5) {                              // no handler ran (out of memory), or it failed: one line at least
        const LONG n = InterlockedIncrement(&g_caught);
        if (log_now(n)) LPR_LOG("ai call guard: a Lua error in an AI action outside any protected call: %s (%ld so far)", lpr::code_name(st), (long)n);
    }
}

// after lpr::install (its API pointers); nullptr = ready, else why not
static const char* bind(HMODULE lua) {
    if (!lua || !lpr::g_api.gettop) return "the lua panic report is not installed";
    p_guarded = (int (*)(lua_State*, int, lua_CFunction))GetProcAddress(lua, "radiant_guarded_call");
    if (!p_guarded) return "the lua dll has no radiant_guarded_call (the original dll or an older build)";
    p_pcall = (int (*)(lua_State*, int, int, int))GetProcAddress(lua, "lua_pcall");
    p_pushcclosure = (void (*)(lua_State*, lua_CFunction, int))GetProcAddress(lua, "lua_pushcclosure");
    p_pushvalue = (void (*)(lua_State*, int))GetProcAddress(lua, "lua_pushvalue");
    p_gettable = (void (*)(lua_State*, int))GetProcAddress(lua, "lua_gettable");
    p_call = (void (*)(lua_State*, int, int))GetProcAddress(lua, "lua_call");
    if (!p_pcall || !p_pushcclosure || !p_pushvalue || !p_gettable || !p_call) return "a Lua API export is missing";
    return nullptr;
}

// the engine's call: xor r8d,r8d; mov rcx,rdi; lea edx,[r8+4]; call lua_call; mov al,1 (checked before the patch)
static const uint32_t kRvaCall = 0x10CB926, kRvaLuaCallThunk = 0x10E639A;
static const uint8_t kBefore[] = { 0x45,0x33,0xC0, 0x48,0x8B,0xCF, 0x41,0x8D,0x50,0x04 };
static const uint8_t kAfter[] = { 0xB0, 0x01 };
static bool site_ok(const uint8_t* eng) {
    return memcmp(eng + kRvaCall - sizeof(kBefore), kBefore, sizeof(kBefore)) == 0 && eng[kRvaCall] == 0xE8 &&
           memcmp(eng + kRvaCall + 5, kAfter, sizeof(kAfter)) == 0 && eng[kRvaLuaCallThunk] == 0xFF && eng[kRvaLuaCallThunk + 1] == 0x25;
}

}  // namespace acg
