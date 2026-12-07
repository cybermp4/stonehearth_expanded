// lb_census.h - luabind boundary census (features.ini lb_census=1; 1.1 items 23/26, docs\lb_census_item23.md).
// Measurement only: counts, per server tick, what crosses the luabind / Lua C API boundary on the server Lua thread, so
// the next exact cuts can be ranked by count (the native profile gives the time per row, this gives the calls behind it).
// No change in logic: every hook counts and then runs the engine's own code with the same arguments and the same Lua stack.
// The counters never allocate Lua memory (no strings, no tables, no closures), so GC timing is unchanged too.
// Off (lb_census=0, the default): install() returns at once, nothing is hooked or allocated.
//
// Families (server Lua thread only; other threads are one interlocked total each):
//   objrep_new   luabind push_new_instance 0x10DAA70 (L, class_rep*): every new luabind instance (object_rep, 0x40 B
//                userdata), by class (class_rep +0x20 = name, the constructor 0x10E3A70 stores it there)
//   objrep_fin   luabind destroy_instance 0x10D9F00 (the __gc of every instance), by class (object_rep +0x28 = class_rep)
//   operator     luabind dispatch_operator 0x10DA030 (the instance metatable's __eq / __sub / __tostring / ... closures;
//                upvalue 1 = the operator name), by (operator, class or Lua type of argument 1, of argument 2)
//   cpcall       engine imports of lua_cpcall (one new C closure per call in Lua 5.1), by (caller RVA, function RVA)
//   luaL_ref     engine imports of luaL_ref, by caller RVA (luabind::object handles, ...)
//   luaL_unref   engine imports of luaL_unref, by caller RVA
//   index_class  luabind get_instance_value 0x10DA2C0 (the instance __index), by class
//   index_key    the same lookups by (class, key): key string, or [number] / [<type>]
// The lua_* families hook the engine's import table entries (lua-5.1.5.dll), so they work on the original and on our
// source-built Lua DLL alike and the Lua DLL is not changed. The luabind families are entry hooks (install_hook) after a
// 16-byte check of each prologue: a site whose bytes differ is skipped with "lb_census: NOT applied (...)" in hook.log,
// the others still count. destroy_instance: install after lb_finalize.h (lb_fin_skip=1 patches 0x10D9F29 inside the
// function, not the prologue; lb_fin_skip=2 hooks the prologue itself, then this family stands down).
//
// Tables: open addressing, one per family, written only by the server Lua thread (plain stores, no lock, no atomic RMW),
// read by the snapshot thread (key published with release / read with acquire; counts are aligned 64-bit loads). A key
// is never removed; a full table (3/4) counts the event in the family total and in *_table_full only.
// Output (from summary(), every snapshot = 10 s): summary.txt lb_census_* keys (per tick since the first snapshot with
// game ticks) and, once a minute, lb_census.tsv rows (per family: a #total row with the cumulative count, then the
// minute's top N keys by count).
// Self cost: 1 event in 256 per family is timed with rdtsc (lb_census_<family>_ns_per_event, lb_census_overhead_ms_per_tick);
// the hook's jump + trampoline (a few ns) are not in it.
#pragma once
#include <atomic>
#include <intrin.h>
#include <cstdio>
#include <cstring>
#include <cstdint>

namespace lbc {

// ---- engine sites (stonehearthd.dll TDS 0x5C33BC76) -----------------------------------------------------------------
static const uint32_t kRvaNew = 0x10DAA70, kRvaFin = 0x10D9F00, kRvaOp = 0x10DA030, kRvaIndex = 0x10DA2C0, kRvaGetInstance = 0x10DA210;
static const uint8_t kPrologueNew[16] = { 0x48,0x89,0x5C,0x24,0x08, 0x48,0x89,0x74,0x24,0x18, 0x57, 0x48,0x83,0xEC,0x20, 0x48 };
static const uint8_t kPrologueFin[16] = { 0x40,0x57, 0x48,0x83,0xEC,0x30, 0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF, 0x48 };
static const uint8_t kPrologueOp[16] = { 0x48,0x89,0x5C,0x24,0x08, 0x48,0x89,0x6C,0x24,0x10, 0x48,0x89,0x74,0x24,0x18, 0x48 };
static const uint8_t kPrologueIndex[16] = { 0x40,0x53, 0x48,0x83,0xEC,0x20, 0xBA,0x01,0x00,0x00,0x00, 0x48,0x8B,0xD9, 0xE8,0x6F };
static const uint8_t kPrologueGetInstance[16] = { 0x48,0x89,0x5C,0x24,0x08, 0x48,0x89,0x74,0x24,0x10, 0x57, 0x48,0x83,0xEC,0x20, 0x8B };
// stolen = whole instructions, none RIP-relative: 2 x mov [rsp+x], reg (10) / push rdi; sub rsp, 30h (6) / 2 x mov (10) /
// push rbx; sub rsp, 20h (6)
static const size_t kStolenNew = 10, kStolenFin = 6, kStolenOp = 10, kStolenIndex = 6;
static const uint32_t kRepClass = 0x28;                    // object_rep: +0 holder, +0x28 class_rep*, +0x30 dependency count
static const uint32_t kClassName = 0x20;                   // class_rep: +0 type, +8 bases vector, +0x20 const char* name
static const int kUpv1 = -10003;                           // lua_upvalueindex(1) (LUA_GLOBALSINDEX - 1)
static const char* const kLuaTypeNames[11] = { "none", "nil", "boolean", "lightuserdata", "number", "string", "table",
                                               "function", "userdata", "thread", "?" };

enum Fam { F_NEW, F_FIN, F_OP, F_CPCALL, F_REF, F_UNREF, F_IDXCLS, F_IDXKEY, F_COUNT };
static const char* const kFamName[F_COUNT] = { "objrep_new", "objrep_fin", "operator", "cpcall", "luaL_ref", "luaL_unref",
                                               "index_class", "index_key" };
static const uint32_t kFamSlots[F_COUNT] = { 4096, 4096, 2048, 2048, 2048, 2048, 4096, 32768 };   // powers of two
static const int kFamTopTsv[F_COUNT] = { 25, 25, 25, 25, 25, 25, 25, 50 };
static const int kNameLen = 104;

struct Slot { std::atomic<uint64_t> key; std::atomic<uint64_t> count; char name[kNameLen]; };   // 120 bytes
static_assert(sizeof(Slot) == 120, "Slot layout");
struct Table {
    Slot* s = nullptr; uint32_t mask = 0, used = 0, limit = 0;    // used / limit: writer only
    uint64_t* prev = nullptr; uint64_t* base = nullptr;            // reader only (minute deltas, per-tick base)
};

// ---- API (lua-5.1.5.dll exports; the engine's get_instance) ----------------------------------------------------------
typedef void* (*l_touserdata_t)(lua_State*, int);
typedef int (*l_type_t)(lua_State*, int);
typedef const char* (*l_tolstring_t)(lua_State*, int, size_t*);
typedef void* (*new_t)(lua_State*, void*);
typedef int (*cfn_t)(lua_State*);
typedef int (*cpcall_t)(lua_State*, cfn_t, void*);
typedef int (*ref_t)(lua_State*, int);
typedef void (*unref_t)(lua_State*, int, int);
typedef void* (*getinstance_t)(lua_State*, int);
static l_touserdata_t p_touserdata; static l_type_t p_type; static l_tolstring_t p_tolstring;
static getinstance_t g_getInstance;
static new_t g_newOrig; static cfn_t g_finOrig, g_opOrig, g_indexOrig;
static cpcall_t g_cpcallOrig; static ref_t g_refOrig; static unref_t g_unrefOrig;
// eq_fast=1 hooks dispatch_operator first. The census then counts operators through that hook (the caller sets this
// slot pointer before install; install puts op_count into it) instead of patching the same entry a second time.
static void (*volatile* g_opChain)(lua_State*);

// ---- state -----------------------------------------------------------------------------------------------------------
static int g_mode;                                         // 0 = off (nothing installed)
static bool g_on;                                          // at least one site counts
static bool g_siteOn[F_COUNT];
static volatile DWORD* g_srvTid;
static uint64_t g_engLo, g_engHi;                          // engine image range (caller RVAs)
static Table g_t[F_COUNT];
static uint64_t g_total[F_COUNT];                          // server thread, written by the writer only
static uint64_t g_full[F_COUNT];
static volatile LONG64 g_other[F_COUNT];                   // other threads (interlocked)
static uint64_t g_seq[F_COUNT], g_selfTsc[F_COUNT], g_selfN[F_COUNT];   // 1-in-256 self timing (writer only)
static uint64_t g_tsc0; static LARGE_INTEGER g_qpc0lbc, g_qpfLbc;
static SRWLOCK g_readLock = SRWLOCK_INIT;
static bool g_baseSet; static uint64_t g_baseTicks, g_baseTotal[F_COUNT];
static double g_lastMinuteS = -1.0; static uint64_t g_lastMinuteTicks; static uint64_t g_prevTotal[F_COUNT];
static bool g_tsvHeader = true;

// ---- helpers ---------------------------------------------------------------------------------------------------------
static inline bool on_server() { const DWORD t = *g_srvTid; return t && GetCurrentThreadId() == t; }
static inline uint64_t mix(uint64_t h, uint64_t v) {
    h ^= v + 0x9E3779B97F4A7C15ull; h *= 0xBF58476D1CE4E5B9ull; h ^= h >> 31; return h;
}
static inline uint64_t fnv(const char* s, size_t n) {
    uint64_t h = 0xCBF29CE484222325ull;
    for (size_t i = 0; i < n; i++) { h ^= (uint8_t)s[i]; h *= 0x100000001B3ull; }
    return h;
}
static bool safe_u64(const void* p, uint64_t& out) {      // engine memory behind a userdata / class_rep
    __try { out = *(const uint64_t*)p; return true; } __except (EXCEPTION_EXECUTE_HANDLER) { out = 0; return false; }
}
static bool safe_cstr(const char* p, char* out, int cap) { // printable, NUL-terminated within cap-1 chars
    __try {
        int i = 0;
        for (; i < cap - 1; i++) { const char c = p[i]; if (!c) break; if ((uint8_t)c < 0x20 || (uint8_t)c > 0x7E) return false; out[i] = c; }
        if (i == cap - 1 && p[i]) { out[i] = 0; return i > 0; }   // truncated
        out[i] = 0; return i > 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) { out[0] = 0; return false; }
}
static void class_name(uint64_t crep, char* out, int cap) {
    uint64_t np = 0;
    if (crep && safe_u64((const uint8_t*)crep + kClassName, np) && np && safe_cstr((const char*)np, out, cap)) return;
    _snprintf_s(out, cap, _TRUNCATE, crep ? "class_rep@%llx" : "(no class)", (unsigned long long)crep);
}
// one side of an operator: a luabind instance's class_rep, or 1 + Lua type for anything else (< 16: never a pointer)
static void side_name(uint64_t v, char* out, int cap) {
    if (v < 16) { const int t = (int)v - 2; _snprintf_s(out, cap, _TRUNCATE, "<%s>", kLuaTypeNames[t >= -1 && t <= 8 ? t + 1 : 10]); return; }
    class_name(v, out, cap);
}
static void site_name(uint64_t ra, char* out, int cap, const char* tag) {
    if (ra >= g_engLo && ra < g_engHi) _snprintf_s(out, cap, _TRUNCATE, "%s0x%llX", tag, (unsigned long long)(ra - g_engLo));
    else _snprintf_s(out, cap, _TRUNCATE, "%sext:%llx", tag, (unsigned long long)ra);
}

// writer side: find or insert `key`; on insert `fill` writes the name first. nullptr = table full (counted by the caller).
template <class F> static inline Slot* lookup(Table& t, uint64_t key, F&& fill) {
    uint32_t i = (uint32_t)(key ^ (key >> 32)) & t.mask;
    for (int probe = 0; probe < 64; probe++, i = (i + 1) & t.mask) {
        Slot& s = t.s[i];
        const uint64_t k = s.key.load(std::memory_order_relaxed);
        if (k == key) return &s;
        if (k == 0) {
            if (t.used >= t.limit) return nullptr;
            fill(s.name, kNameLen);
            for (char* c = s.name; *c; c++) if ((uint8_t)*c < 0x20 || *c == 0x7F) *c = '?';   // one TSV field (Lua keys: any bytes)
            s.count.store(0, std::memory_order_relaxed);
            s.key.store(key, std::memory_order_release);    // publish after the name
            t.used++;
            return &s;
        }
    }
    return nullptr;
}
template <class F> static inline void bump(int f, uint64_t key, F&& fill) {
    g_total[f]++;
    Slot* s = lookup(g_t[f], key | 1, fill);
    if (s) s->count.store(s->count.load(std::memory_order_relaxed) + 1, std::memory_order_relaxed);
    else g_full[f]++;
}
struct SelfTimer {                                         // 1 event in 256 per family: rdtsc around the counting
    int f; uint64_t t0;
    explicit SelfTimer(int fam) : f(fam), t0(((++g_seq[fam]) & 255) == 0 ? __rdtsc() : 0) {}
    ~SelfTimer() { if (t0) { g_selfTsc[f] += __rdtsc() - t0; g_selfN[f]++; } }
};

static void count_class(int f, uint64_t crep) {
    SelfTimer st(f);
    uint64_t np = 0;
    if (crep) safe_u64((const uint8_t*)crep + kClassName, np);
    bump(f, mix(mix((uint64_t)f, crep), np), [&](char* o, int cap) { class_name(crep, o, cap); });
}
static uint64_t rep_class(lua_State* L, int idx) {       // object_rep at idx -> class_rep (0 if none / unreadable)
    const uint8_t* rep = (const uint8_t*)p_touserdata(L, idx);
    uint64_t c = 0;
    if (rep) safe_u64(rep + kRepClass, c);
    return c;
}

// ---- hooks -----------------------------------------------------------------------------------------------------------
static void* hk_new(lua_State* L, void* crep) {
    if (on_server()) count_class(F_NEW, (uint64_t)crep);
    else InterlockedIncrement64(&g_other[F_NEW]);
    return g_newOrig(L, crep);
}
static int hk_fin(lua_State* L) {
    if (on_server()) count_class(F_FIN, rep_class(L, 1));
    else InterlockedIncrement64(&g_other[F_FIN]);
    return g_finOrig(L);
}
static uint64_t op_side(lua_State* L, int idx) {
    if (g_getInstance(L, idx)) { const uint64_t c = rep_class(L, idx); if (c >= 16) return c; }
    const int t = p_type(L, idx);                          // -1 (none) .. 8
    return (uint64_t)(t + 2);
}
static void op_count(lua_State* L) {                       // also eq_fast's g_census when both are on (one hook there)
    if (on_server()) {
        SelfTimer st(F_OP);
        size_t n = 0;
        const char* op = p_type(L, kUpv1) == 4 ? p_tolstring(L, kUpv1, &n) : nullptr;
        const uint64_t a = op_side(L, 1), b = op_side(L, 2);
        const uint64_t key = mix(mix(mix((uint64_t)F_OP, op ? fnv(op, n) : 7), a), b);
        bump(F_OP, key, [&](char* o, int cap) {
            char sa[48], sb[48];
            side_name(a, sa, sizeof sa); side_name(b, sb, sizeof sb);
            _snprintf_s(o, cap, _TRUNCATE, "%.16s %s %s", op ? op : "?", sa, sb);
        });
    } else InterlockedIncrement64(&g_other[F_OP]);
}
static int hk_op(lua_State* L) { op_count(L); return g_opOrig(L); }
static int hk_index(lua_State* L) {
    if (on_server()) {
        const uint64_t crep = rep_class(L, 1);
        count_class(F_IDXCLS, crep);
        SelfTimer st(F_IDXKEY);
        const int t = p_type(L, 2);
        size_t n = 0;
        const char* k = t == 4 ? p_tolstring(L, 2, &n) : nullptr;   // a string only: tolstring would convert a number in place
        const uint64_t kh = k ? fnv(k, n) : (uint64_t)(0x100 + t);
        bump(F_IDXKEY, mix(mix((uint64_t)F_IDXKEY, crep), kh), [&](char* o, int cap) {
            char cn[56]; class_name(crep, cn, sizeof cn);
            if (k) _snprintf_s(o, cap, _TRUNCATE, "%s.%.*s", cn, (int)(n > 40 ? 40 : n), k);
            else _snprintf_s(o, cap, _TRUNCATE, "%s.[%s]", cn, kLuaTypeNames[t >= -1 && t <= 8 ? t + 1 : 10]);
        });
    } else InterlockedIncrement64(&g_other[F_IDXCLS]);
    return g_indexOrig(L);
}
static void count_site(int f, uint64_t ra, uint64_t fn) {
    SelfTimer st(f);
    bump(f, mix(mix((uint64_t)f, ra), fn), [&](char* o, int cap) {
        char a[48], b[48];
        site_name(ra, a, sizeof a, "caller ");
        if (fn) { site_name(fn, b, sizeof b, " fn "); _snprintf_s(o, cap, _TRUNCATE, "%s%s", a, b); }
        else _snprintf_s(o, cap, _TRUNCATE, "%s", a);
    });
}
static int hk_cpcall(lua_State* L, cfn_t func, void* ud) {
    if (on_server()) count_site(F_CPCALL, (uint64_t)_ReturnAddress(), (uint64_t)func);
    else InterlockedIncrement64(&g_other[F_CPCALL]);
    return g_cpcallOrig(L, func, ud);
}
static int hk_ref(lua_State* L, int t) {
    if (on_server()) count_site(F_REF, (uint64_t)_ReturnAddress(), 0);
    else InterlockedIncrement64(&g_other[F_REF]);
    return g_refOrig(L, t);
}
static void hk_unref(lua_State* L, int t, int ref) {
    if (on_server()) count_site(F_UNREF, (uint64_t)_ReturnAddress(), 0);
    else InterlockedIncrement64(&g_other[F_UNREF]);
    g_unrefOrig(L, t, ref);
}

// ---- install ---------------------------------------------------------------------------------------------------------
static bool alloc_tables() {
    for (int f = 0; f < F_COUNT; f++) {
        const uint32_t n = kFamSlots[f];
        g_t[f].s = (Slot*)VirtualAlloc(nullptr, (size_t)n * sizeof(Slot), MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);   // zeroed
        g_t[f].prev = (uint64_t*)VirtualAlloc(nullptr, (size_t)n * 16, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        if (!g_t[f].s || !g_t[f].prev) return false;
        g_t[f].base = g_t[f].prev + n;
        g_t[f].mask = n - 1; g_t[f].limit = n / 4 * 3; g_t[f].used = 0;
    }
    return true;
}
static void install(HMODULE eng, HMODULE lua, int mode, volatile DWORD* serverTid) {
    if (mode <= 0) return;
    g_srvTid = serverTid;
    p_touserdata = (l_touserdata_t)GetProcAddress(lua, "lua_touserdata");
    p_type = (l_type_t)GetProcAddress(lua, "lua_type");
    p_tolstring = (l_tolstring_t)GetProcAddress(lua, "lua_tolstring");
    if (!p_touserdata || !p_type || !p_tolstring) { logf("lb_census: NOT applied (a lua-5.1.5.dll export is missing)"); return; }
    if (!alloc_tables()) { logf("lb_census: NOT applied (no memory for the tables)"); return; }
    uint8_t* e = (uint8_t*)eng;
    const IMAGE_NT_HEADERS64* nt = (const IMAGE_NT_HEADERS64*)(e + ((const IMAGE_DOS_HEADER*)e)->e_lfanew);
    g_engLo = (uint64_t)e; g_engHi = g_engLo + nt->OptionalHeader.SizeOfImage;
    QueryPerformanceFrequency(&g_qpfLbc); QueryPerformanceCounter(&g_qpc0lbc); g_tsc0 = __rdtsc();
    g_mode = mode;
    struct S { int fam; uint32_t rva; const uint8_t* expect; size_t stolen; void* detour; void** orig; const char* name; };
    const S sites[4] = {
        { F_NEW, kRvaNew, kPrologueNew, kStolenNew, (void*)hk_new, (void**)&g_newOrig, "lb_census: luabind push_new_instance" },
        { F_FIN, kRvaFin, kPrologueFin, kStolenFin, (void*)hk_fin, (void**)&g_finOrig, "lb_census: luabind destroy_instance" },
        { F_OP, kRvaOp, kPrologueOp, kStolenOp, (void*)hk_op, (void**)&g_opOrig, "lb_census: luabind dispatch_operator" },
        { F_IDXCLS, kRvaIndex, kPrologueIndex, kStolenIndex, (void*)hk_index, (void**)&g_indexOrig, "lb_census: luabind get_instance_value" },
    };
    const bool getInstOk = memcmp(e + kRvaGetInstance, kPrologueGetInstance, 16) == 0;
    if (getInstOk) g_getInstance = (getinstance_t)(e + kRvaGetInstance);
    for (const S& s : sites) {
        if (s.fam == F_OP && g_opChain && getInstOk) { *g_opChain = op_count; g_siteOn[F_OP] = true; continue; }   // eq_fast's hook counts
        if (memcmp(e + s.rva, s.expect, 16) != 0) { logf("lb_census: NOT applied (%s 0x%X: engine bytes differ)", s.name + 11, s.rva); continue; }
        if (s.fam == F_OP && !getInstOk) { logf("lb_census: NOT applied (%s: get_instance 0x%X bytes differ)", s.name + 11, kRvaGetInstance); continue; }
        install_hook(e + s.rva, s.expect, s.stolen, s.detour, s.name, s.orig);
        if (*s.orig) { g_siteOn[s.fam] = true; if (s.fam == F_IDXCLS) g_siteOn[F_IDXKEY] = true; }
        else logf("lb_census: NOT applied (%s: hook failed)", s.name + 11);
    }
    struct I { int fam; const char* fn; void* detour; void** orig; };
    const I imps[3] = { { F_CPCALL, "lua_cpcall", (void*)hk_cpcall, (void**)&g_cpcallOrig },
                        { F_REF, "luaL_ref", (void*)hk_ref, (void**)&g_refOrig },
                        { F_UNREF, "luaL_unref", (void*)hk_unref, (void**)&g_unrefOrig } };
    for (const I& im : imps) {
        if (patch_iat(eng, "lua-5.1.5.dll", im.fn, im.detour, im.orig) && *im.orig) g_siteOn[im.fam] = true;
        else logf("lb_census: NOT applied (engine import %s not found)", im.fn);
    }
    char on[160] = "";
    for (int f = 0; f < F_COUNT; f++) if (g_siteOn[f]) { if (on[0]) strcat_s(on, ","); strcat_s(on, kFamName[f]); }
    g_on = on[0] != 0;
    logf("lb_census (luabind boundary census, measurement only; server Lua thread): %s%s%s -> summary.txt lb_census_*, lb_census.tsv",
         g_on ? "ON (" : "OFF", on, g_on ? ")" : " (nothing applied)");
}

// ---- reader: summary.txt keys + lb_census.tsv (called by the snapshot thread every 10 s) ------------------------------
struct Row { int slot; uint64_t n; };
static int top_rows(int f, bool sinceBase, Row* out, int cap) {   // by count since base (summary) or since the last minute
    const Table& t = g_t[f];
    int n = 0;
    for (uint32_t i = 0; i <= t.mask; i++) {
        if (!t.s[i].key.load(std::memory_order_acquire)) continue;
        const uint64_t c = t.s[i].count.load(std::memory_order_relaxed);
        const uint64_t d = c - (sinceBase ? t.base[i] : t.prev[i]);
        if (!d) continue;
        if (n < cap) { out[n++] = { (int)i, d }; }
        else if (d > out[cap - 1].n) out[cap - 1] = { (int)i, d };
        else continue;
        for (int j = n - 1; j > 0 && out[j].n > out[j - 1].n; j--) { const Row x = out[j]; out[j] = out[j - 1]; out[j - 1] = x; }
    }
    return n;
}
static double tsc_per_ns() {
    LARGE_INTEGER q; QueryPerformanceCounter(&q);
    const double ns = (q.QuadPart - g_qpc0lbc.QuadPart) * 1e9 / (double)g_qpfLbc.QuadPart;
    return ns > 1e6 ? (double)(__rdtsc() - g_tsc0) / ns : 0.0;
}
static void write_minute(uint64_t ticks, double tSec) {
    FILE* f = open_run_file(L"lb_census.tsv", L"a");
    if (!f) return;
    if (g_tsvHeader) {
        fprintf(f, "t_s\tgame_ticks\tticks_in_minute\tfamily\trank\tkey\tcount\tper_tick\tcum_count\n");
        g_tsvHeader = false;
    }
    const uint64_t dt = ticks - g_lastMinuteTicks;         // 0 (paused / loading): per_tick stays empty
    char pt[32];
    auto per = [&](uint64_t n) -> const char* { if (dt) _snprintf_s(pt, sizeof pt, _TRUNCATE, "%.2f", n / (double)dt); else pt[0] = 0; return pt; };
    static Row rows[64];
    for (int fam = 0; fam < F_COUNT; fam++) {
        if (!g_siteOn[fam]) continue;
        const uint64_t tot = g_total[fam];
        fprintf(f, "%.0f\t%llu\t%llu\t%s\t0\t#total (table full %llu, other threads %lld)\t%llu\t%s\t%llu\n", tSec, (unsigned long long)ticks,
                (unsigned long long)dt, kFamName[fam], (unsigned long long)g_full[fam], (long long)g_other[fam],
                (unsigned long long)(tot - g_prevTotal[fam]), per(tot - g_prevTotal[fam]), (unsigned long long)tot);
        g_prevTotal[fam] = tot;
        const int n = top_rows(fam, false, rows, kFamTopTsv[fam]);
        for (int r = 0; r < n; r++) {
            const Slot& s = g_t[fam].s[rows[r].slot];
            fprintf(f, "%.0f\t%llu\t%llu\t%s\t%d\t%s\t%llu\t%s\t%llu\n", tSec, (unsigned long long)ticks, (unsigned long long)dt, kFamName[fam],
                    r + 1, s.name, (unsigned long long)rows[r].n, per(rows[r].n), (unsigned long long)s.count.load(std::memory_order_relaxed));
        }
        Table& t = g_t[fam];                                // the minute's base for the next deltas
        for (uint32_t i = 0; i <= t.mask; i++) if (t.s[i].key.load(std::memory_order_acquire)) t.prev[i] = t.s[i].count.load(std::memory_order_relaxed);
    }
    fclose(f);
    g_lastMinuteTicks = ticks;
}
static void summary(FILE* f, uint64_t gameTicks, double tSec) {
    if (!g_mode) return;
    AcquireSRWLockExclusive(&g_readLock);
    if (!g_baseSet && gameTicks > 0) {                     // per-tick figures start at the first snapshot with game ticks
        g_baseSet = true; g_baseTicks = gameTicks;
        for (int fam = 0; fam < F_COUNT; fam++) {
            g_baseTotal[fam] = g_total[fam];
            Table& t = g_t[fam];
            if (t.s) for (uint32_t i = 0; i <= t.mask; i++) if (t.s[i].key.load(std::memory_order_acquire)) t.base[i] = t.s[i].count.load(std::memory_order_relaxed);
        }
    }
    const uint64_t ticks = g_baseSet ? gameTicks - g_baseTicks : 0;
    const double div = ticks ? (double)ticks : 1.0;
    fprintf(f, "lb_census\t%d\n", g_on ? 1 : 0);
    char on[160] = "";
    for (int fam = 0; fam < F_COUNT; fam++) if (g_siteOn[fam]) { if (on[0]) strcat_s(on, ","); strcat_s(on, kFamName[fam]); }
    fprintf(f, "lb_census_sites\t%s\nlb_census_ticks\t%llu\n", on[0] ? on : "-", (unsigned long long)ticks);
    if (g_on) {
        const double tpn = tsc_per_ns();
        double selfMs = 0.0;
        static Row rows[10];
        for (int fam = 0; fam < F_COUNT; fam++) {
            if (!g_siteOn[fam]) continue;
            const char* n = kFamName[fam];
            const uint64_t tot = g_total[fam] - (g_baseSet ? g_baseTotal[fam] : g_total[fam]);
            const double nsPer = g_selfN[fam] && tpn > 0 ? g_selfTsc[fam] / (double)g_selfN[fam] / tpn : 0.0;
            selfMs += nsPer * tot / 1e6;
            fprintf(f, "lb_census_%s_per_tick\t%.2f\nlb_census_%s_total\t%llu\nlb_census_%s_all_run\t%llu\nlb_census_%s_table_full\t%llu\n"
                       "lb_census_%s_other_threads\t%lld\nlb_census_%s_ns_per_event\t%.1f\n",
                    n, tot / div, n, (unsigned long long)tot, n, (unsigned long long)g_total[fam], n, (unsigned long long)g_full[fam],
                    n, (long long)g_other[fam], n, nsPer);
            const int k = g_baseSet ? top_rows(fam, true, rows, 10) : 0;
            for (int r = 0; r < k; r++)
                fprintf(f, "lb_census_%s_top%02d\t%s\t%llu\t%.2f\n", n, r + 1, g_t[fam].s[rows[r].slot].name, (unsigned long long)rows[r].n, rows[r].n / div);
        }
        fprintf(f, "lb_census_overhead_ms_per_tick\t%.3f\n", selfMs / div);
        if (g_lastMinuteS < 0) { g_lastMinuteS = tSec; g_lastMinuteTicks = gameTicks; }
        else if (tSec - g_lastMinuteS >= 59.5) { write_minute(gameTicks, tSec); g_lastMinuteS = tSec; }
    }
    ReleaseSRWLockExclusive(&g_readLock);
}

}  // namespace lbc
