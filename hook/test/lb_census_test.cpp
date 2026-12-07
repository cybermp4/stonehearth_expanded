// lb_census_test.cpp - offline test of the luabind boundary census (hook\src\lb_census.h, docs\lb_census_item23.md).
// Maps the REAL stonehearthd.dll as an image (LoadLibraryEx DONT_RESOLVE_DLL_REFERENCES) for the install checks and runs
// the hooks on a REAL Lua state (the Lua DLL given; use copies, not the dev copy's own files).
//  A. install on the real image: the 4 luabind sites are asked for at their RVAs with the real 16-byte prologues and the
//     stolen sizes; the 3 engine imports (lua_cpcall, luaL_ref, luaL_unref) are found in the import table; lb_fin_skip=1's
//     2-byte patch at 0x10D9F29 does not disturb the destroy_instance site; lb_census=0 installs and allocates nothing
//  B. one changed byte in any checked prologue (4 sites + get_instance) -> that family "NOT applied", the others still go
//  C. the hooks on a real Lua state with luabind-shaped instances (0x40-byte userdata, +0x28 class_rep, class_rep +0x20
//     name; metatable [1] = the tag function, __index / __gc / operator closures with luabind's upvalues): counts by class,
//     operator and key are exact; the engine function (a stand-in) gets the same stack (top, argument types; a number key
//     stays a number); raw-equal == calls nothing; other threads are not counted; cpcall / ref / unref give the real API's
//     results and are counted by caller; summary.txt keys and lb_census.tsv rows
//  D. tables: a writer thread with 300k events over 40k keys (more than the table holds) while a reader writes summaries
//     and minute rows: totals add up (stored + table full), names stay intact, the table never exceeds 3/4
// Usage: lb_census_test.exe <stonehearthd.dll> <lua-5.1.5.dll> <temp dir>
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cstdarg>
#include <string>
#include <vector>
#include <thread>

struct lua_State;
static std::vector<std::string> g_log;
static void logf(const char* fmt, ...) { char b[1024]; va_list a; va_start(a, fmt); vsnprintf(b, sizeof b, fmt, a); va_end(a); g_log.push_back(b); }
static wchar_t g_tmp[MAX_PATH];
static FILE* open_run_file(const wchar_t* name, const wchar_t* mode) {
    wchar_t p[MAX_PATH]; swprintf_s(p, L"%s\\%s", g_tmp, name);
    return _wfsopen(p, mode, _SH_DENYNO);
}
// install_hook stand-in: records the request and hands back a stand-in "engine function" per site
struct HookReq { uint8_t* target; uint8_t expect[16]; size_t stolen; void* detour; };
static std::vector<HookReq> g_reqs;
static uint8_t* g_imgBase;
static void* g_fakeFor[4]; static uint32_t g_fakeRva[4];
static void* install_hook(uint8_t* target, const uint8_t* expect, size_t stolen, void* detour, const char*, void** trampOut = nullptr) {
    HookReq r{ target, {}, stolen, detour }; memcpy(r.expect, expect, 16); g_reqs.push_back(r);
    void* fake = nullptr;
    for (int i = 0; i < 4; i++) if (target == g_imgBase + g_fakeRva[i]) fake = g_fakeFor[i];
    if (trampOut) *trampOut = fake;
    return fake;
}
// the hook's patch_iat (same code as stonehearth_expanded.cpp)
static bool patch_iat(HMODULE mod, const char* dll, const char* func, void* detour, void** orig) {
    auto base = (uint8_t*)mod;
    auto nt = (IMAGE_NT_HEADERS64*)(base + ((IMAGE_DOS_HEADER*)base)->e_lfanew);
    auto& dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    for (auto imp = (IMAGE_IMPORT_DESCRIPTOR*)(base + dir.VirtualAddress); imp->Name; imp++) {
        if (_stricmp((char*)(base + imp->Name), dll) != 0) continue;
        auto names = (IMAGE_THUNK_DATA64*)(base + imp->OriginalFirstThunk);
        auto iat = (IMAGE_THUNK_DATA64*)(base + imp->FirstThunk);
        for (; names->u1.AddressOfData; names++, iat++) {
            if (IMAGE_SNAP_BY_ORDINAL64(names->u1.Ordinal)) continue;
            auto ibn = (IMAGE_IMPORT_BY_NAME*)(base + names->u1.AddressOfData);
            if (strcmp((char*)ibn->Name, func) != 0) continue;
            DWORD old; VirtualProtect(&iat->u1.Function, 8, PAGE_READWRITE, &old);
            *orig = (void*)iat->u1.Function;
            InterlockedExchangePointer((PVOID*)&iat->u1.Function, detour);
            VirtualProtect(&iat->u1.Function, 8, old, &old);
            return true;
        }
    }
    return false;
}
#include "../src/lb_census.h"

static int g_fail, g_checks;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)
static bool logged(const char* s) { for (auto& l : g_log) if (l.find(s) != std::string::npos) return true; return false; }
static volatile DWORD g_tid;

static void reset_lbc() {                                  // the header keeps its state in globals: back to "never installed"
    for (int f = 0; f < lbc::F_COUNT; f++) {
        if (lbc::g_t[f].s) VirtualFree(lbc::g_t[f].s, 0, MEM_RELEASE);
        if (lbc::g_t[f].prev) VirtualFree(lbc::g_t[f].prev, 0, MEM_RELEASE);
        lbc::g_t[f] = lbc::Table();
        lbc::g_total[f] = lbc::g_full[f] = lbc::g_seq[f] = lbc::g_selfTsc[f] = lbc::g_selfN[f] = lbc::g_prevTotal[f] = lbc::g_baseTotal[f] = 0;
        lbc::g_other[f] = 0; lbc::g_siteOn[f] = false;
    }
    lbc::g_mode = 0; lbc::g_on = false; lbc::g_baseSet = false; lbc::g_baseTicks = 0; lbc::g_lastMinuteS = -1.0; lbc::g_lastMinuteTicks = 0;
    lbc::g_tsvHeader = true;
    lbc::g_newOrig = nullptr; lbc::g_finOrig = lbc::g_opOrig = lbc::g_indexOrig = nullptr;
    lbc::g_cpcallOrig = nullptr; lbc::g_refOrig = nullptr; lbc::g_unrefOrig = nullptr; lbc::g_getInstance = nullptr;
    g_reqs.clear(); g_log.clear();
}
static uint64_t count_of(int fam, const char* name) {
    const lbc::Table& t = lbc::g_t[fam];
    for (uint32_t i = 0; t.s && i <= t.mask; i++) if (t.s[i].key && !strcmp(t.s[i].name, name)) return t.s[i].count;
    return 0;
}
static std::string read_file(const wchar_t* name) {
    wchar_t p[MAX_PATH]; swprintf_s(p, L"%s\\%s", g_tmp, name);
    FILE* f = _wfopen(p, L"r"); if (!f) return "";         // text mode, as written (\r\n -> \n)
    std::string s; char b[4096]; size_t n; while ((n = fread(b, 1, sizeof b, f)) > 0) s.append(b, n); fclose(f); return s;
}

// ---- the real Lua API -------------------------------------------------------------------------------------------------
#define API(name, ret, ...) typedef ret (*name##_t)(__VA_ARGS__); static name##_t name;
API(luaL_newstate, lua_State*) API(luaL_openlibs, void, lua_State*) API(luaL_loadstring, int, lua_State*, const char*)
API(lua_pcall, int, lua_State*, int, int, int) API(lua_newuserdata, void*, lua_State*, size_t) API(lua_setmetatable, int, lua_State*, int)
API(lua_getfield, void, lua_State*, int, const char*) API(lua_setfield, void, lua_State*, int, const char*)
API(lua_pushcclosure, void, lua_State*, lbc::cfn_t, int) API(lua_pushstring, void, lua_State*, const char*)
API(lua_pushboolean, void, lua_State*, int) API(lua_createtable, void, lua_State*, int, int) API(lua_rawseti, void, lua_State*, int, int)
API(lua_settop, void, lua_State*, int) API(lua_gettop, int, lua_State*) API(lua_touserdata, void*, lua_State*, int)
API(lua_getmetatable, int, lua_State*, int) API(lua_rawgeti, void, lua_State*, int, int) API(lua_tocfunction, lbc::cfn_t, lua_State*, int)
API(lua_type, int, lua_State*, int) API(lua_tolstring, const char*, lua_State*, int, size_t*) API(lua_pushvalue, void, lua_State*, int)
API(lua_close, void, lua_State*) API(lua_cpcall, int, lua_State*, lbc::cfn_t, void*) API(luaL_ref, int, lua_State*, int)
API(luaL_unref, void, lua_State*, int, int) API(lua_pushnumber, void, lua_State*, double) API(lua_gc, int, lua_State*, int, int)
static bool load_api(HMODULE lua) {
#define G(name) name = (name##_t)GetProcAddress(lua, #name); if (!name) { printf("missing %s\n", #name); return false; }
    G(luaL_newstate) G(luaL_openlibs) G(luaL_loadstring) G(lua_pcall) G(lua_newuserdata) G(lua_setmetatable) G(lua_getfield) G(lua_setfield)
    G(lua_pushcclosure) G(lua_pushstring) G(lua_pushboolean) G(lua_createtable) G(lua_rawseti) G(lua_settop) G(lua_gettop) G(lua_touserdata)
    G(lua_getmetatable) G(lua_rawgeti) G(lua_tocfunction) G(lua_type) G(lua_tolstring) G(lua_pushvalue) G(lua_close) G(lua_cpcall)
    G(luaL_ref) G(luaL_unref) G(lua_pushnumber) G(lua_gc)
#undef G
    return true;
}
static const int REG = -10000, GLOB = -10002;

// ---- luabind stand-ins ------------------------------------------------------------------------------------------------
struct FakeCrep { uint8_t raw[0x90]; };
static FakeCrep g_crepEntity, g_crepPoint;
static void crep_init(FakeCrep& c, const char* name) { memset(c.raw, 0, sizeof c.raw); *(const char**)(c.raw + lbc::kClassName) = name; }
static int giv_tag(lua_State*) { return 0; }               // metatable[1]: the "is a luabind instance" tag (the engine's get_instance_value)
static int g_mtRef;
static int g_newCalls, g_finCalls, g_finTop, g_opCalls, g_opTop, g_opUpvType, g_idxCalls, g_idxTop, g_idxKeyType;
static void* fake_new(lua_State* L, void* crep) {           // the engine's push_new_instance: 0x40-byte object_rep + metatable
    g_newCalls++;
    uint8_t* p = (uint8_t*)lua_newuserdata(L, 0x40);
    memset(p, 0, 0x40); *(void**)(p + lbc::kRepClass) = crep;
    lua_rawgeti(L, REG, g_mtRef); lua_setmetatable(L, -2);
    return p;
}
static int fake_fin(lua_State* L) { g_finCalls++; g_finTop = lua_gettop(L); return 0; }
static int fake_op(lua_State* L) { g_opCalls++; g_opTop = lua_gettop(L); g_opUpvType = lua_type(L, lbc::kUpv1); return 0; }
static int fake_index(lua_State* L) { g_idxCalls++; g_idxTop = lua_gettop(L); g_idxKeyType = lua_type(L, 2); lua_pushvalue(L, 2); return 1; }
static void* fake_get_instance(lua_State* L, int idx) {    // the engine's get_instance 0x10DA210
    void* p = lua_touserdata(L, idx);
    if (!p || !lua_getmetatable(L, idx)) return nullptr;
    lua_rawgeti(L, -1, 1);
    if (lua_tocfunction(L, -1) != giv_tag) p = nullptr;
    lua_settop(L, -3);
    return p;
}
static int lua_mk(lua_State* L) {                          // mk('Entity' | 'Point3'): a new instance through the census hook
    const char* n = lua_tolstring(L, 1, nullptr);
    lbc::hk_new(L, !strcmp(n, "Entity") ? (void*)&g_crepEntity : (void*)&g_crepPoint);
    return 1;
}
static int g_cpcallSeen; static void* g_cpcallUd;
static int cp_body(lua_State* L) { g_cpcallSeen++; g_cpcallUd = lua_touserdata(L, 1); return 0; }
static int run(lua_State* L, const char* code) {
    if (luaL_loadstring(L, code) != 0 || lua_pcall(L, 0, 0, 0) != 0) { printf("  lua: %s\n", lua_tolstring(L, -1, nullptr)); lua_settop(L, 0); return 1; }
    return 0;
}

int main(int argc, char** argv) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    if (argc < 4) { printf("usage: lb_census_test.exe <stonehearthd.dll> <lua-5.1.5.dll> <temp dir>\n"); return 2; }
    wchar_t wpath[MAX_PATH]; MultiByteToWideChar(CP_UTF8, 0, argv[1], -1, wpath, MAX_PATH);
    MultiByteToWideChar(CP_UTF8, 0, argv[3], -1, g_tmp, MAX_PATH);
    HMODULE lua = LoadLibraryA(argv[2]);
    if (!lua || !load_api(lua)) { printf("cannot load %s\n", argv[2]); return 2; }
    g_fakeRva[0] = lbc::kRvaNew; g_fakeRva[1] = lbc::kRvaFin; g_fakeRva[2] = lbc::kRvaOp; g_fakeRva[3] = lbc::kRvaIndex;
    g_fakeFor[0] = (void*)fake_new; g_fakeFor[1] = (void*)fake_fin; g_fakeFor[2] = (void*)fake_op; g_fakeFor[3] = (void*)fake_index;
    static_assert(lbc::kRvaFin + lbc::kStolenFin <= 0x10D9F29, "the destroy_instance entry hook ends before lb_fin_skip's jump");

    // A: the real image
    {
        reset_lbc();
        lbc::install(nullptr, lua, 0, &g_tid);
        CHECK(g_reqs.empty() && g_log.empty() && !lbc::g_t[0].s && !lbc::g_mode, "A: lb_census=0 installs and allocates nothing");
        HMODULE eng = LoadLibraryExW(wpath, nullptr, DONT_RESOLVE_DLL_REFERENCES);
        if (!eng) { printf("cannot map %s (%lu)\n", argv[1], GetLastError()); return 2; }
        g_imgBase = (uint8_t*)eng;
        uint8_t* jmp = g_imgBase + 0x10D9F29;               // what lb_fin_skip=1 writes before lb_census installs
        DWORD old; VirtualProtect(jmp, 2, PAGE_EXECUTE_READWRITE, &old); jmp[0] = 0xEB; jmp[1] = 0x4F; VirtualProtect(jmp, 2, old, &old);
        lbc::install(eng, lua, 1, &g_tid);
        CHECK(g_reqs.size() == 4, "A: 4 entry hooks asked for (%zu)", g_reqs.size());
        const uint32_t rvas[4] = { lbc::kRvaNew, lbc::kRvaFin, lbc::kRvaOp, lbc::kRvaIndex };
        const size_t stolen[4] = { 10, 6, 10, 6 };
        for (size_t i = 0; i < g_reqs.size() && i < 4; i++)
            CHECK(g_reqs[i].target == g_imgBase + rvas[i] && memcmp(g_reqs[i].expect, g_imgBase + rvas[i], 16) == 0 && g_reqs[i].stolen == stolen[i],
                  "A: site 0x%X asked with its real prologue and %zu stolen bytes", rvas[i], stolen[i]);
        CHECK(lbc::g_getInstance == (lbc::getinstance_t)(g_imgBase + lbc::kRvaGetInstance), "A: get_instance taken from the image");
        CHECK(logged("lb_census (luabind boundary census, measurement only; server Lua thread): ON (objrep_new,objrep_fin,operator,cpcall,luaL_ref,luaL_unref,index_class,index_key)"),
              "A: all families on (log: %s)", g_log.empty() ? "" : g_log.back().c_str());
        CHECK(!logged("NOT applied"), "A: nothing refused");
        CHECK(lbc::g_cpcallOrig && lbc::g_refOrig && lbc::g_unrefOrig, "A: the 3 engine imports found and redirected");
        // stolen bytes are whole instructions (from the disassembly): next instruction starts right after them
        CHECK(g_imgBase[lbc::kRvaNew + 10] == 0x57 && g_imgBase[lbc::kRvaOp + 10] == 0x48 && g_imgBase[lbc::kRvaOp + 11] == 0x89
              && g_imgBase[lbc::kRvaFin + 6] == 0x48 && g_imgBase[lbc::kRvaIndex + 6] == 0xBA, "A: stolen sizes end on instruction starts");
        FreeLibrary(eng);
    }
    printf("A ok\n");

    // B: one changed byte per checked prologue
    {
        const uint32_t probes[5] = { lbc::kRvaNew + 3, lbc::kRvaFin + 9, lbc::kRvaOp + 12, lbc::kRvaIndex + 7, lbc::kRvaGetInstance + 2 };
        const char* expectLog[5] = { "push_new_instance 0x10DAA70: engine bytes differ", "destroy_instance 0x10D9F00: engine bytes differ",
                                     "dispatch_operator 0x10DA030: engine bytes differ", "get_instance_value 0x10DA2C0: engine bytes differ",
                                     "dispatch_operator: get_instance 0x10DA210 bytes differ" };
        const int offFam[5] = { lbc::F_NEW, lbc::F_FIN, lbc::F_OP, lbc::F_IDXCLS, lbc::F_OP };
        for (int k = 0; k < 5; k++) {
            reset_lbc();
            HMODULE eng = LoadLibraryExW(wpath, nullptr, DONT_RESOLVE_DLL_REFERENCES);
            g_imgBase = (uint8_t*)eng;
            uint8_t* p = g_imgBase + probes[k];
            DWORD old; VirtualProtect(p, 1, PAGE_EXECUTE_READWRITE, &old); *p ^= 0x01; VirtualProtect(p, 1, old, &old);
            lbc::install(eng, lua, 1, &g_tid);
            CHECK(logged(expectLog[k]) && !lbc::g_siteOn[offFam[k]], "B%d: '%s' and the family off", k, expectLog[k]);
            CHECK(g_reqs.size() == 3, "B%d: the other 3 sites still asked for (%zu)", k, g_reqs.size());
            for (auto& r : g_reqs) CHECK(!(probes[k] >= (uint32_t)(r.target - g_imgBase) && probes[k] < (uint32_t)(r.target - g_imgBase) + 16), "B%d: the changed site not hooked", k);
            CHECK(lbc::g_on && lbc::g_siteOn[lbc::F_CPCALL], "B%d: the rest counts", k);
            FreeLibrary(eng);
        }
    }
    printf("B ok\n");

    // C: the hooks on a real Lua state
    {
        reset_lbc();
        HMODULE eng = LoadLibraryExW(wpath, nullptr, DONT_RESOLVE_DLL_REFERENCES);
        g_imgBase = (uint8_t*)eng;
        lbc::install(eng, lua, 1, &g_tid);
        // the image's own code cannot run (imports unresolved): the stand-ins and the real Lua API take its place
        lbc::g_getInstance = fake_get_instance;
        lbc::g_cpcallOrig = lua_cpcall; lbc::g_refOrig = luaL_ref; lbc::g_unrefOrig = luaL_unref;
        HMODULE self = GetModuleHandleW(nullptr);
        const IMAGE_NT_HEADERS64* nt = (const IMAGE_NT_HEADERS64*)((uint8_t*)self + ((const IMAGE_DOS_HEADER*)self)->e_lfanew);
        lbc::g_engLo = (uint64_t)self; lbc::g_engHi = lbc::g_engLo + nt->OptionalHeader.SizeOfImage;   // callers = this exe
        g_tid = GetCurrentThreadId();
        crep_init(g_crepEntity, "Entity"); crep_init(g_crepPoint, "Point3");

        lua_State* L = luaL_newstate(); luaL_openlibs(L);
        lua_createtable(L, 0, 8);                           // the instance metatable, luabind-shaped
        lua_pushcclosure(L, giv_tag, 0); lua_rawseti(L, -2, 1);
        lua_pushcclosure(L, lbc::hk_index, 0); lua_setfield(L, -2, "__index");
        lua_pushcclosure(L, lbc::hk_fin, 0); lua_setfield(L, -2, "__gc");
        const char* ops[4] = { "__eq", "__sub", "__unm", "__tostring" };
        for (int i = 0; i < 4; i++) {
            lua_pushstring(L, ops[i]); lua_pushboolean(L, i == 2); lua_pushcclosure(L, lbc::hk_op, 2); lua_setfield(L, -2, ops[i]);
        }
        g_mtRef = luaL_ref(L, REG);
        lua_pushcclosure(L, lua_mk, 0); lua_setfield(L, GLOB, "mk");
        CHECK(run(L, "e1, e2, p = mk('Entity'), mk('Entity'), mk('Point3') "
                     "for i = 1, 10 do local _ = (e1 == e2) end "
                     "for i = 1, 4 do local _ = (e1 == e1) end "   // raw-equal: no metamethod
                     "for i = 1, 3 do local _ = p - p end "
                     "local _ = p - 1 "
                     "local _ = -p "
                     "for i = 1, 7 do assert(e1.get_component == 'get_component') end "
                     "assert(e1[5] == 5 and type(e1[5]) == 'number') "
                     "assert(p['a\\tb'] == 'a\\tb')") == 0, "C: script runs");
        CHECK(g_newCalls == 3 && count_of(lbc::F_NEW, "Entity") == 2 && count_of(lbc::F_NEW, "Point3") == 1, "C: objrep_new by class (Entity %llu, Point3 %llu)",
              (unsigned long long)count_of(lbc::F_NEW, "Entity"), (unsigned long long)count_of(lbc::F_NEW, "Point3"));
        CHECK(count_of(lbc::F_OP, "__eq Entity Entity") == 10, "C: __eq Entity Entity = 10 (%llu)", (unsigned long long)count_of(lbc::F_OP, "__eq Entity Entity"));
        CHECK(count_of(lbc::F_OP, "__sub Point3 Point3") == 3 && count_of(lbc::F_OP, "__sub Point3 <number>") == 1, "C: __sub by operand");
        CHECK(count_of(lbc::F_OP, "__unm Point3 Point3") == 1, "C: __unm");
        CHECK(lbc::g_total[lbc::F_OP] == 15 && g_opCalls == 15 && g_opTop == 2 && g_opUpvType == 4, "C: every operator call reached the engine with its stack and upvalue (%llu / %d, top %d)",
              (unsigned long long)lbc::g_total[lbc::F_OP], g_opCalls, g_opTop);
        CHECK(count_of(lbc::F_IDXKEY, "Entity.get_component") == 7 && count_of(lbc::F_IDXKEY, "Entity.[number]") == 2, "C: index_key");
        CHECK(count_of(lbc::F_IDXKEY, "Point3.a?b") == 1, "C: a key with a tab is one TSV field");
        CHECK(count_of(lbc::F_IDXCLS, "Entity") == 9 && count_of(lbc::F_IDXCLS, "Point3") == 1, "C: index_class");
        CHECK(g_idxCalls == 10 && g_idxTop == 2 && g_idxKeyType == 4, "C: get_instance_value stand-in got the same stack (%d calls)", g_idxCalls);
        // other threads: not counted in the tables
        const uint64_t idx0 = lbc::g_total[lbc::F_IDXKEY];
        g_tid = GetCurrentThreadId() + 1;
        CHECK(run(L, "local _ = e1.x; _ = e1 == e2") == 0, "C: off-thread script");
        g_tid = GetCurrentThreadId();
        CHECK(lbc::g_total[lbc::F_IDXKEY] == idx0 && lbc::g_other[lbc::F_IDXCLS] == 1 && lbc::g_other[lbc::F_OP] == 1, "C: other threads only in *_other_threads");
        // finalizers
        CHECK(run(L, "e1, e2, p = nil, nil, nil; collectgarbage('collect')") == 0, "C: collect");
        CHECK(g_finCalls == 3 && g_finTop == 1 && count_of(lbc::F_FIN, "Entity") == 2 && count_of(lbc::F_FIN, "Point3") == 1, "C: objrep_fin by class (%d calls)", g_finCalls);
        // cpcall / ref / unref: the real API's results, counted by caller
        int ud = 0;
        const int rc = lbc::hk_cpcall(L, cp_body, &ud);
        CHECK(rc == 0 && g_cpcallSeen == 1 && g_cpcallUd == &ud && lua_gettop(L) == 0, "C: cpcall runs the function with its ud");
        lua_pushstring(L, "v1");
        const int r1 = lbc::hk_ref(L, REG);
        lua_rawgeti(L, REG, r1);
        CHECK(r1 > 0 && lua_type(L, -1) == 4 && !strcmp(lua_tolstring(L, -1, nullptr), "v1"), "C: ref stores the value");
        lua_settop(L, 0);
        lbc::hk_unref(L, REG, r1);
        lua_rawgeti(L, REG, r1);
        CHECK(lua_type(L, -1) != 4, "C: unref frees it");
        lua_settop(L, 0);
        CHECK(lbc::g_total[lbc::F_CPCALL] == 1 && lbc::g_total[lbc::F_REF] == 1 && lbc::g_total[lbc::F_UNREF] == 1, "C: cpcall / ref / unref counted");
        bool cpName = false;
        for (uint32_t i = 0; i <= lbc::g_t[lbc::F_CPCALL].mask; i++)
            if (lbc::g_t[lbc::F_CPCALL].s[i].key && !strncmp(lbc::g_t[lbc::F_CPCALL].s[i].name, "caller 0x", 9) && strstr(lbc::g_t[lbc::F_CPCALL].s[i].name, " fn 0x")) cpName = true;
        CHECK(cpName, "C: cpcall keyed by caller RVA + function RVA");
        // summary + minute rows
        FILE* sf = open_run_file(L"summary.txt", L"w");
        lbc::summary(sf, 0, 5.0);                           // no ticks yet: no base, no rows
        fclose(sf);
        std::string s0 = read_file(L"summary.txt");
        CHECK(s0.find("lb_census\t1\n") != std::string::npos && s0.find("lb_census_ticks\t0") != std::string::npos && s0.find("_top01") == std::string::npos, "C: summary before game ticks");
        sf = open_run_file(L"summary.txt", L"w"); lbc::summary(sf, 100, 10.0); fclose(sf);   // base at 100 ticks
        CHECK(run(L, "q = mk('Entity'); r = mk('Entity'); for i = 1, 20 do local _ = (q == r) end for i = 1, 5 do local _ = q.foo end") == 0, "C: second script");
        sf = open_run_file(L"summary.txt", L"w"); lbc::summary(sf, 110, 75.0); fclose(sf);   // 10 ticks later; a minute after the first call
        std::string s1 = read_file(L"summary.txt");
        CHECK(s1.find("lb_census_ticks\t10\n") != std::string::npos, "C: ticks since the base");
        CHECK(s1.find("lb_census_operator_per_tick\t2.00\n") != std::string::npos && s1.find("lb_census_operator_top01\t__eq Entity Entity\t20\t2.00\n") != std::string::npos,
              "C: operator per tick + top 1 since the base");
        CHECK(s1.find("lb_census_index_key_top01\tEntity.foo\t5\t0.50\n") != std::string::npos && s1.find("lb_census_objrep_new_top01\tEntity\t2\t0.20\n") != std::string::npos,
              "C: index_key / objrep_new top 1");
        CHECK(s1.find("lb_census_overhead_ms_per_tick\t") != std::string::npos && s1.find("lb_census_operator_all_run\t35\n") != std::string::npos, "C: all-run total + overhead key");
        std::string t1 = read_file(L"lb_census.tsv");
        CHECK(t1.find("t_s\tgame_ticks\tticks_in_minute\tfamily\trank\tkey\tcount\tper_tick\tcum_count\n") == 0, "C: tsv header");
        CHECK(t1.find("75\t110\t110\toperator\t0\t#total (table full 0, other threads 1)\t35\t0.32\t35\n") != std::string::npos, "C: tsv #total row");
        CHECK(t1.find("75\t110\t110\toperator\t1\t__eq Entity Entity\t30\t0.27\t30\n") != std::string::npos, "C: tsv top row (whole first minute)");
        CHECK(run(L, "for i = 1, 4 do local _ = (q == r) end") == 0, "C: third script");
        sf = open_run_file(L"summary.txt", L"w"); lbc::summary(sf, 130, 140.0); fclose(sf);
        std::string t2 = read_file(L"lb_census.tsv");
        CHECK(t2.find("140\t130\t20\toperator\t1\t__eq Entity Entity\t4\t0.20\t34\n") != std::string::npos, "C: next minute = deltas");
        CHECK(t2.find("140\t130\t20\tindex_key\t0\t#total") != std::string::npos && t2.find("140\t130\t20\tindex_key\t1\t") == std::string::npos,
              "C: a family without events in the minute has only its #total row");
        CHECK(run(L, "for i = 1, 3000 do local _ = q.bar end") == 0, "C: overhead script");   // 1 in 256 timed
        sf = open_run_file(L"summary.txt", L"w"); lbc::summary(sf, 140, 150.0); fclose(sf);
        std::string s2 = read_file(L"summary.txt");
        const size_t at = s2.find("lb_census_index_key_ns_per_event\t");
        const double ns = at != std::string::npos ? atof(s2.c_str() + at + 33) : 0.0;
        CHECK(lbc::g_selfN[lbc::F_IDXKEY] >= 11 && ns > 0.0 && ns < 100000.0, "C: self time sampled (%llu samples, %.1f ns per event)", (unsigned long long)lbc::g_selfN[lbc::F_IDXKEY], ns);
        lua_close(L);
        FreeLibrary(eng);
    }
    printf("C ok\n");

    // D: a full table, a writer and a reader at once
    {
        reset_lbc();
        lbc::g_mode = 1; lbc::g_on = true;
        CHECK(lbc::alloc_tables(), "D: tables");
        for (int f = 0; f < lbc::F_COUNT; f++) lbc::g_siteOn[f] = true;
        const int fam = lbc::F_REF;                         // 2048 slots, 1536 usable
        const int kEvents = 300000, kKeys = 40000;
        volatile bool done = false;
        std::thread reader([&] {
            double t = 0; uint64_t ticks = 1;
            while (!done) {
                FILE* sf = open_run_file(L"summary_d.txt", L"w");
                if (sf) { lbc::summary(sf, ticks, t); fclose(sf); }
                t += 61.0; ticks += 7;
            }
        });
        uint32_t x = 12345;
        for (int i = 0; i < kEvents; i++) {
            x = x * 1103515245u + 12345u;
            const uint32_t k = (x >> 8) % (i < kEvents / 2 ? 1000u : (uint32_t)kKeys);
            lbc::bump(fam, ((uint64_t)k + 1) * 0x9E3779B97F4A7C15ull, [&](char* o, int cap) { _snprintf_s(o, cap, _TRUNCATE, "k%u", k); });
        }
        done = true; reader.join();
        const lbc::Table& t = lbc::g_t[fam];
        uint64_t stored = 0; bool namesOk = true; uint32_t used = 0;
        for (uint32_t i = 0; i <= t.mask; i++) {
            if (!t.s[i].key) continue;
            used++; stored += t.s[i].count;
            unsigned k = 0;
            if (sscanf_s(t.s[i].name, "k%u", &k) != 1 || ((((uint64_t)k + 1) * 0x9E3779B97F4A7C15ull) | 1) != t.s[i].key) namesOk = false;
        }
        CHECK(lbc::g_total[fam] == (uint64_t)kEvents && stored + lbc::g_full[fam] == (uint64_t)kEvents, "D: stored %llu + full %llu = %d", (unsigned long long)stored,
              (unsigned long long)lbc::g_full[fam], kEvents);
        CHECK(namesOk, "D: every name belongs to its key");
        CHECK(used == t.limit && lbc::g_full[fam] > 0, "D: the table stops at 3/4 (%u of %u)", used, t.mask + 1);
        std::string td = read_file(L"lb_census.tsv");
        CHECK(td.find("luaL_ref\t0\t#total (table full") != std::string::npos, "D: minute rows written while counting");
    }
    printf("D ok\n");
    printf("%s (%d checks, %d failed)\n", g_fail ? "FAIL" : "PASS", g_checks, g_fail);
    return g_fail ? 1 : 0;
}
