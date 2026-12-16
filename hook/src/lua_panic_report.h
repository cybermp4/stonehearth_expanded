// lua_panic_report.h - the Lua stack of a "lua panic" in hook.log (2026-12-12, roadmap 1.1 F "Find what causes the crash
// dumps"). A Lua error raised outside any protected call ends the game: our Lua DLL's luaD_throw calls the engine's panic
// function (stonehearthd 0xC6B0C0: "lua panic. forcing application exit", and for a non-string error object "error
// string missing at top of stack in PCallCallbackFn"), then exit. Two such ends (runs 20261118_184605, 20261205_080227)
// left no cause: the dump holds only the exit path. With our Lua DLL's export radiant_set_panic_report (hook\lua51\src\
// ldo.c) this report runs once before the engine's panic function: the error code, the error object (type; a string or
// number as text; a table's message / msg / error / [1] fields read raw, no metamethods) and every Lua stack level
// (source:line, what, name). Read only: nothing on the Lua stack is changed (pushed values are popped again), no Lua
// function is called, no error can be raised (only raw reads). The whole body runs under SEH: a fault in it ends the
// report, never the panic path. The original Lua DLL (no export): no report, as before.
// Also built by hook\lua51\test\panic_report_test.cpp (the includer defines LPR_LOG: printf-style, one line per call).
#pragma once
#include <windows.h>
#include <cstdio>
#include <cstring>

namespace lpr {

struct lua_State;
struct Debug {                       // = Lua 5.1 lua_Debug (LUA_IDSIZE 60)
    int event; const char* name; const char* namewhat; const char* what; const char* source;
    int currentline; int nups; int linedefined; int lastlinedefined; char short_src[60]; int i_ci;
};
typedef void (*report_t)(lua_State*, int);
struct Api {
    int (*gettop)(lua_State*);
    void (*settop)(lua_State*, int);
    int (*type)(lua_State*, int);
    const char* (*tolstring)(lua_State*, int, size_t*);
    double (*tonumber)(lua_State*, int);
    int (*toboolean)(lua_State*, int);
    const void* (*topointer)(lua_State*, int);
    void (*pushstring)(lua_State*, const char*);
    void (*rawget)(lua_State*, int);
    void (*rawgeti)(lua_State*, int, int);
    int (*getstack)(lua_State*, int, Debug*);
    int (*getinfo)(lua_State*, const char*, Debug*);
    void (*set_report)(report_t);
};
static Api g_api;
static volatile LONG g_reports;

enum { TNIL = 0, TBOOLEAN = 1, TLIGHTUSERDATA = 2, TNUMBER = 3, TSTRING = 4, TTABLE = 5, TFUNCTION = 6, TUSERDATA = 7, TTHREAD = 8 };
static const char* type_name(int t) {
    static const char* const k[] = { "nil", "boolean", "lightuserdata", "number", "string", "table", "function", "userdata", "thread" };
    return t >= 0 && t <= 8 ? k[t] : "none";
}
static const char* code_name(int c) {
    return c == 1 ? "yield" : c == 2 ? "runtime error" : c == 3 ? "syntax error" : c == 4 ? "out of memory" : c == 5 ? "error in the error handler" : "?";
}

// one value as short text (no conversion in place, no metamethods): out must hold n bytes
static void describe(lua_State* L, int idx, char* out, size_t n) {
    int t = g_api.type(L, idx);
    if (t == TSTRING) {
        size_t len = 0; const char* s = g_api.tolstring(L, idx, &len);
        if (!s) { snprintf(out, n, "string (unreadable)"); return; }
        size_t show = len < 400 ? len : 400;
        char buf[408]; size_t j = 0;
        for (size_t i = 0; i < show; i++) buf[j++] = (s[i] == '\n' || s[i] == '\r' || s[i] == '\t') ? ' ' : (s[i] >= 32 || s[i] < 0 ? s[i] : '?');
        buf[j] = 0;
        snprintf(out, n, "string \"%s\"%s", buf, len > show ? " ..." : "");
    } else if (t == TNUMBER) snprintf(out, n, "number %.17g", g_api.tonumber(L, idx));
    else if (t == TBOOLEAN) snprintf(out, n, "boolean %s", g_api.toboolean(L, idx) ? "true" : "false");
    else if (t == TNIL) snprintf(out, n, "nil");
    else snprintf(out, n, "%s %p", type_name(t), g_api.topointer(L, idx));
}

// a table error object: its usual message fields, read raw; one "<tag>:   .field = value" line each
static void log_fields(lua_State* L, int idx, const char* tag) {
    if (g_api.type(L, idx) != TTABLE) return;
    const int top = g_api.gettop(L);
    char what[512];
    static const char* const keys[] = { "message", "msg", "error", "what", "reason" };
    for (const char* key : keys) {
        g_api.pushstring(L, key); g_api.rawget(L, idx);
        if (g_api.type(L, -1) != TNIL) { describe(L, -1, what, sizeof(what)); LPR_LOG("%s:   .%s = %s", tag, key, what); }
        g_api.settop(L, top);
    }
    g_api.rawgeti(L, idx, 1);
    if (g_api.type(L, -1) != TNIL) { describe(L, -1, what, sizeof(what)); LPR_LOG("%s:   [1] = %s", tag, what); }
    g_api.settop(L, top);
}
// every Lua stack level from `level` on, "<tag>:   #n source:line (what namewhat name)"; returns the count (60 at most)
static int log_stack(lua_State* L, const char* tag, int level = 0) {
    for (; level < 60; level++) {
        Debug ar; memset(&ar, 0, sizeof(ar));
        if (!g_api.getstack(L, level, &ar)) break;
        if (!g_api.getinfo(L, "Sln", &ar)) { LPR_LOG("%s:   #%d (no info)", tag, level); continue; }
        ar.short_src[sizeof(ar.short_src) - 1] = 0;
        const char* nw = ar.namewhat && *ar.namewhat ? ar.namewhat : "";
        const char* nm = ar.name ? ar.name : "";
        LPR_LOG("%s:   #%d %s:%d (%s%s%s%s%s)", tag, level, ar.short_src, ar.currentline, ar.what ? ar.what : "?",
                *nw ? " " : "", nw, *nm ? " " : "", nm);
    }
    return level;
}

static void report_body(lua_State* L, int errcode) {
    int top = g_api.gettop(L);
    char what[512];
    if (top > 0) describe(L, top, what, sizeof(what)); else snprintf(what, sizeof(what), "none (empty stack)");
    LPR_LOG("lua panic: a Lua error outside any protected call ends the game (code %d, %s); state %p, the error object: %s",
            errcode, code_name(errcode), (void*)L, what);
    if (top > 0) log_fields(L, top, "lua panic");
    const int level = log_stack(L, "lua panic");
    LPR_LOG("lua panic: %d stack level(s)%s; the engine's panic function ends the game now", level, level >= 60 ? " shown (more not shown)" : "");
}

static void report(lua_State* L, int errcode) {
    if (InterlockedIncrement(&g_reports) > 1) return;      // once (the Lua DLL also guards it)
    __try { report_body(L, errcode); }
    __except (EXCEPTION_EXECUTE_HANDLER) { LPR_LOG("lua panic: the report stopped on an exception (code 0x%08lX)", GetExceptionCode()); }
}

// bind to the Lua DLL and register; the status text for the hook's log
static const char* install(HMODULE lua) {
    if (!lua) return "OFF (no lua dll)";
    Api a = {};
    a.set_report = (void (*)(report_t))GetProcAddress(lua, "radiant_set_panic_report");
    if (!a.set_report) return "OFF (the lua dll has no radiant_set_panic_report: the original dll or an older build)";
    a.gettop = (int (*)(lua_State*))GetProcAddress(lua, "lua_gettop");
    a.settop = (void (*)(lua_State*, int))GetProcAddress(lua, "lua_settop");
    a.type = (int (*)(lua_State*, int))GetProcAddress(lua, "lua_type");
    a.tolstring = (const char* (*)(lua_State*, int, size_t*))GetProcAddress(lua, "lua_tolstring");
    a.tonumber = (double (*)(lua_State*, int))GetProcAddress(lua, "lua_tonumber");
    a.toboolean = (int (*)(lua_State*, int))GetProcAddress(lua, "lua_toboolean");
    a.topointer = (const void* (*)(lua_State*, int))GetProcAddress(lua, "lua_topointer");
    a.pushstring = (void (*)(lua_State*, const char*))GetProcAddress(lua, "lua_pushstring");
    a.rawget = (void (*)(lua_State*, int))GetProcAddress(lua, "lua_rawget");
    a.rawgeti = (void (*)(lua_State*, int, int))GetProcAddress(lua, "lua_rawgeti");
    a.getstack = (int (*)(lua_State*, int, Debug*))GetProcAddress(lua, "lua_getstack");
    a.getinfo = (int (*)(lua_State*, const char*, Debug*))GetProcAddress(lua, "lua_getinfo");
    if (!a.gettop || !a.settop || !a.type || !a.tolstring || !a.tonumber || !a.toboolean || !a.topointer || !a.pushstring ||
        !a.rawget || !a.rawgeti || !a.getstack || !a.getinfo) return "OFF (a Lua API export is missing)";
    g_api = a;
    a.set_report(report);
    return "ON (a Lua error outside any protected call: its error object and Lua stack go here before the game ends)";
}

}  // namespace lpr
