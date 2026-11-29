// lbd_cache.h - luabind overload-dispatch cache (features.ini lbd_cache). Included by stonehearth_expanded.cpp after install_hook().
// Off unless lbd_cache = 1 | 2. Design, measurements and the exactness argument: docs\luabind_dispatch.md.
//
// How luabind (engine build: luabind master after 0.9.1, src in third_party\re_src\luabind-0.9.1) calls C++ from Lua:
//   every bound function is a C closure (f = function_object::entry, upvalue 1 = userdata holding the function_object*,
//   upvalue 2 = lightuserdata &function_tag). Overloads of one name form a chain: add_overload (0x10E0470) makes the newest
//   registration the head and links the previous head as head->next (keepalive = its closure). A call runs
//   head->entry: entry_point<T> -> invoke<T>(head): score head, then head->next->call(L, ctx) (vtable slot 1) scores the
//   rest recursively; on the way back the unique best score (ctx.candidate_index == 1) converts its arguments and calls.
//   No unique best -> format_error + lua_error. Every overload's score is computed on every call, the winner's too.
//
// lbd_cache=2 (verify / census, no behaviour change): the closure of every chain head is patched to dispatch(), which
//   counts the call and runs the engine's entry. The head's next (elem1) gets a per-object shadow vtable whose call slot
//   is elem_thunk(): it computes the argument key, runs the real chain, then reads the final ctx (= the winner of the full
//   scoring) and learns / checks key -> winner. Output: summary.txt lbd_* rows + lbd_chains.tsv (per chain).
// lbd_cache=1 (active): dispatch() computes the key first; a learned winner W > 0 is called through ITS OWN entry_point
//   (the engine's try/catch, error and yield handling) with the C call frame's function slot pointing at W's own closure,
//   so the overloads before W (whose scores are known to be worse for this key) are not scored again. W and the overloads
//   after it are scored as before. Misses, W = 0, no-match and ambiguous keys take the engine's full path. 1 in 256 hits
//   also takes the full path and is checked by the thunk (lbd_mismatches).
//
// The key (exact): argument count; per argument lua_type; strings: lua_isnumber (enum / number converters use it);
//   luabind userdata (metatable[1] == get_instance_value, as get_instance 0x10DA210 checks): holder vtable (= holder type
//   P), pointee_const, class_rep, and the holder's per-instance inputs of pointer_holder::get: held pointer null (weak_ptr:
//   expired), dynamic_id, dynamic_ptr - pointer (luabind's own cast-cache key); other userdata: its metatable pointer.
//   Holder layouts by P (from the vtable's RTTI name): weak_ptr / shared_ptr (P 16 B) or auto_ptr / raw pointer (8 B);
//   any other holder type -> no key, full path. Entries are dropped when luabind's cast graph changes (cast_graph::insert
//   0x10D9210 bumps g_epoch), as luabind drops its own cast cache there.
#include <intrin.h>
#include <cstring>
#include <vector>
#include <string>
#include <algorithm>

struct lua_State;
namespace lbd {
typedef int (*lua_cfn_t)(lua_State*);
typedef int (*l_gettop_t)(lua_State*);
typedef void (*l_settop_t)(lua_State*, int);
typedef int (*l_type_t)(lua_State*, int);
typedef void* (*l_touserdata_t)(lua_State*, int);
typedef int (*l_getmetatable_t)(lua_State*, int);
typedef void (*l_rawgeti_t)(lua_State*, int, int);
typedef lua_cfn_t (*l_tocfunction_t)(lua_State*, int);
typedef const void* (*l_topointer_t)(lua_State*, int);
typedef const char* (*l_getupvalue_t)(lua_State*, int, int);
typedef int (*l_isnumber_t)(lua_State*, int);
typedef int (*l_iscfunction_t)(lua_State*, int);
typedef int (*l_checkstack_t)(lua_State*, int);
typedef void (*l_getfenv_t)(lua_State*, int);
typedef int (*l_rawequal_t)(lua_State*, int, int);
static l_gettop_t gettop; static l_settop_t settop; static l_type_t type; static l_touserdata_t touserdata;
static l_getmetatable_t getmetatable; static l_rawgeti_t rawgeti; static l_tocfunction_t tocfunction; static l_topointer_t topointer;
static l_getupvalue_t getupvalue; static l_isnumber_t isnumber; static l_iscfunction_t iscfunction; static l_checkstack_t checkstack;
static l_getfenv_t getfenv; static l_rawequal_t rawequal;

static const int kRegistry = -10000, kUpvalue1 = -10003;      // LUA_REGISTRYINDEX, lua_upvalueindex(1) (LUA_GLOBALSINDEX - 1)
static const int kTNil = 0, kTLightUd = 2, kTString = 4, kTFunction = 6, kTUserdata = 7;
// luabind layouts (engine build, checked against the decompile; see the file comment):
static const int kFoEntry = 0x08, kFoName = 0x10, kFoNext = 0x30, kFoKeep = 0x38;   // function_object
static const int kCtxCand = 0x08, kCtxIdx = 0x58;                                    // invoke_context (best_score at +0)
static const int kRepHolder = 0x00, kRepCrep = 0x28;                                 // object_rep
// Lua 5.1 x64 (original and source-built lua-5.1.5.dll): lua_State +0x18 base, +0x28 ci; CallInfo +0x08 func;
// Closure +0x18 env, +0x20 f (C closure); TValue 16 bytes (value +0, tt +8)
static const int kLBase = 0x18, kLCi = 0x28, kCiFunc = 0x08, kClF = 0x20;

static int g_mode;                     // 0 off, 1 active, 2 verify
static uint64_t g_getInstanceValue;    // luabind get_instance_value (0x10DA2C0): metatable[1] of every instance metatable
static uint64_t g_functionTag;         // &luabind::detail::function_tag (upvalue 2 of every luabind function)
static volatile LONG64 g_epoch = 1;    // bumped by cast_graph::insert
static double g_nsPerTick = 0.3;       // rdtsc calibration (install)
static uint64_t g_imageBase, g_imageSize;   // stonehearthd.dll image (offline: the test exe)
static volatile LONG64 g_keyFault;          // compute_key read an engine object it could not (access violation): full path

// ---- holder layouts (pointer_holder<P, ...>: +0 vtable, +8 pointee_const, +0x10 P, then weak, dynamic_id, dynamic_ptr)
enum HolderKind { HK_NONE = 0, HK_WEAK = 1, HK_SHARED = 2, HK_PTR8 = 3, HK_UNKNOWN = 4 };
static const int kHolderSlots = 4096;
static volatile LONG64* g_holderKinds;   // [kHolderSlots] vtable | kind (vtables are 8-aligned), insert-only, lock-free; allocated by install()
static int holder_kind_from_name(const char* n) {
    static const char kPre[] = ".?AV?$pointer_holder@";
    if (strncmp(n, kPre, sizeof(kPre) - 1) != 0) return HK_UNKNOWN;
    const char* p = n + sizeof(kPre) - 1;
    if (!strncmp(p, "V?$weak_ptr@", 12)) return HK_WEAK;
    if (!strncmp(p, "V?$shared_ptr@", 14)) return HK_SHARED;
    if (!strncmp(p, "V?$auto_ptr@", 12)) return HK_PTR8;
    if (!strncmp(p, "PEAV", 4) || !strncmp(p, "PEBV", 4) || !strncmp(p, "PEAU", 4) || !strncmp(p, "PEBU", 4)) return HK_PTR8;
    return HK_UNKNOWN;
}
static void rtti_name(uint64_t vt, char* out, size_t outLen) {   // MSVC x64: vt[-1] = complete object locator
    out[0] = 0;
    __try {
        uint64_t col = *(uint64_t*)(vt - 8);
        if (*(uint32_t*)col != 1) return;
        uint64_t base = col - *(uint32_t*)(col + 0x14);
        const char* nm = (const char*)(base + *(uint32_t*)(col + 0xC) + 0x10);
        size_t i = 0; for (; i + 1 < outLen && nm[i]; i++) out[i] = nm[i];
        out[i] = 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) { out[0] = 0; }
}
static int holder_kind(uint64_t vt) {
    if (!g_holderKinds) return HK_UNKNOWN;
    uint32_t h = (uint32_t)((vt >> 3) * 0x9E3779B1u) & (kHolderSlots - 1);
    for (int i = 0; i < 64; i++) {
        volatile LONG64* s = &g_holderKinds[(h + i) & (kHolderSlots - 1)];
        uint64_t w = (uint64_t)*s;
        if (w && (w & ~7ull) == vt) return (int)(w & 7);
        if (!w) {
            char nm[512]; rtti_name(vt, nm, sizeof(nm));
            int k = nm[0] ? holder_kind_from_name(nm) : HK_UNKNOWN;
            uint64_t prev = (uint64_t)InterlockedCompareExchange64(s, (LONG64)(vt | (uint64_t)k), 0);
            if (!prev || (prev & ~7ull) == vt) return prev ? (int)(prev & 7) : k;
        }
    }
    return HK_UNKNOWN;
}

// ---- the key
static const int kMaxArgs = 8, kMaxElems = 12, kSlots = 16;
struct ArgKey { uint8_t type, flags, pconst, pad[5]; uint64_t vt, crep, dyn; int64_t off; };   // 40 bytes
struct Key { uint32_t n, hash; ArgKey a[kMaxArgs]; };
static inline uint64_t mix(uint64_t h, uint64_t v) { h ^= v + 0x9E3779B97F4A7C15ull + (h << 6) + (h >> 2); return h * 0xFF51AFD7ED558CCDull; }
static uint64_t weak_lock_ptr(uint64_t wp) {      // std::weak_ptr<T>::lock().get() without the refcount traffic
    uint64_t ptr = *(uint64_t*)wp, rep = *(uint64_t*)(wp + 8);
    if (!rep || *(volatile int32_t*)(rep + 8) == 0) return 0;   // _Ref_count_base: +8 _Uses
    return ptr;
}
static bool compute_key_raw(lua_State* L, Key& k, const int n) {
    k.n = (uint32_t)n;
    uint64_t h = 0x84222325CBF29CE4ull ^ (uint64_t)n;
    for (int i = 1; i <= n; i++) {
        ArgKey& a = k.a[i - 1];
        memset(&a, 0, sizeof(a));
        const int t = type(L, i);
        a.type = (uint8_t)t;
        if (t == kTString) a.flags = isnumber(L, i) ? 1 : 0;
        else if (t == kTUserdata) {
            uint8_t* p = (uint8_t*)touserdata(L, i);
            if (p && getmetatable(L, i)) {
                rawgeti(L, -1, 1);
                const uint64_t cf = (uint64_t)tocfunction(L, -1);
                const uint64_t mt = (uint64_t)topointer(L, -2);
                settop(L, -3);
                if (cf == g_getInstanceValue) {            // a luabind instance (object_rep)
                    const uint64_t holder = *(uint64_t*)(p + kRepHolder);
                    a.crep = *(uint64_t*)(p + kRepCrep);
                    if (!holder) a.flags = 2;
                    else {
                        const uint64_t vt = *(uint64_t*)holder;
                        const int kind = holder_kind(vt);
                        if (kind != HK_WEAK && kind != HK_SHARED && kind != HK_PTR8) return false;
                        a.vt = vt; a.pconst = *(uint8_t*)(holder + 8);
                        const int oWeak = kind == HK_PTR8 ? 0x18 : 0x20, oDyn = oWeak + 8, oDynPtr = oWeak + 0x10;
                        uint64_t naked = *(uint64_t*)(holder + oWeak);
                        if (!naked) naked = kind == HK_WEAK ? weak_lock_ptr(holder + 0x10) : *(uint64_t*)(holder + 0x10);
                        if (!naked) a.flags = 3;
                        else { a.flags = 4; a.dyn = *(uint64_t*)(holder + oDyn); a.off = (int64_t)(*(uint64_t*)(holder + oDynPtr) - naked); }
                    }
                } else { a.flags = 5; a.crep = mt; }         // userdata with a non-luabind metatable
            } else a.flags = 6;                            // userdata without a metatable
        }
        h = mix(h, (uint64_t)a.type | ((uint64_t)a.flags << 8) | ((uint64_t)a.pconst << 16));
        if (a.vt | a.crep) { h = mix(h, a.vt); h = mix(h, a.crep); h = mix(h, a.dyn); h = mix(h, (uint64_t)a.off); }
    }
    k.hash = (uint32_t)(h ^ (h >> 32));
    return true;
}
// The engine-memory reads (object_rep, holder, weak_ptr control block) are guarded: an access violation (a layout this code
// does not know) means "no key", i.e. the engine's full path, counted in lbd_key_faults. The Lua stack is balanced again.
static bool compute_key(lua_State* L, Key& k) {
    const int n = gettop(L);
    if (n < 0 || n > kMaxArgs) return false;
    __try { return compute_key_raw(L, k, n); }
    __except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH) {
        InterlockedIncrement64(&g_keyFault); settop(L, n); return false;
    }
}
static inline bool key_eq(const Key& a, const Key& b) { return a.n == b.n && a.hash == b.hash && !memcmp(a.a, b.a, sizeof(ArgKey) * a.n); }

// ---- chains
struct Entry { uint64_t epoch; int win; uint32_t pad; Key k; };   // win: overload position, -1 = no unique winner (full path)
struct Chain {
    // The engine objects (head, elems, closures) are used only by the state's own thread while it calls them; they die
    // with their Lua state (e.g. the title screen's at load). The report thread reads only the copies made at registration.
    uint64_t head, closure[kMaxElems], elems[kMaxElems]; lua_cfn_t entries[kMaxElems];
    int n;                              // elements recorded (chains longer than kMaxElems are cut; their tail is never skipped to)
    bool skipOk[kMaxElems];             // position may be called directly (closure checked: upvalue 1, f, same env as the head)
    DWORD tid;                          // the Lua state's thread (first dispatch)
    DWORD regTid;                       // registering thread
    uint32_t gen;                       // Lua state generation (one per global_State seen at registration, in order)
    uint32_t headVtRva;                 // head's vtable (RVA in stonehearthd.dll), copied at registration
    const char* sig[4];                 // RTTI names of elements 0..3 (static strings in the engine image), copied at registration
    char name[48];
    Entry* cache;                       // kSlots entries, allocated at the first learn (state's thread only)
    // stats (state's thread; read torn by the summary writer)
    uint64_t calls, foreign, keyFail, win[kMaxElems + 2];   // win[kMaxElems] = no unique winner, [kMaxElems+1] = beyond kMaxElems
    uint64_t noMatch, ambiguous, verified, mismatch, inserted, full, stale;
    uint64_t headTicks, headSamples, headMin, keyTicks, keySamples, lookTicks, lookSamples;
    uint64_t hit0, hitSkip, hitCheck, miss, slotBad, skipped;   // skipped = overload scorings not run (sum of W over skips)
};
static SRWLOCK g_regLock = SRWLOCK_INIT;
static std::vector<Chain*>* g_chains;   // every chain ever registered (never freed; small)
static const int kTableSlots = 1 << 14;
static volatile LONG64 *g_tabKey, *g_tabVal;   // [kTableSlots] function_object* -> Chain*, insert / update under g_regLock; install()
static uint64_t g_regCalls, g_regHeads, g_regBadClosure, g_regBadEnv, g_regTableFull, g_regLong, g_regFault, g_regCleared, g_shadowed, g_castInserts;
static inline uint32_t tab_hash(uint64_t p) { return (uint32_t)((p >> 4) * 0x9E3779B97F4A7C15ull >> 49) & (kTableSlots - 1); }
static inline Chain* find_chain(uint64_t head) {
    if (!g_tabKey) return nullptr;
    uint32_t h = tab_hash(head);
    for (int i = 0; i < 128; i++) {
        const uint32_t s = (h + i) & (kTableSlots - 1);
        const uint64_t key = (uint64_t)g_tabKey[s];
        if (key == head) { _ReadWriteBarrier(); return (Chain*)g_tabVal[s]; }
        if (!key) return nullptr;
    }
    return nullptr;
}
static bool table_put(uint64_t head, Chain* c) {      // under g_regLock; value first, then key (readers check the key first)
    if (!g_tabKey) return false;
    uint32_t h = tab_hash(head);
    for (int i = 0; i < 128; i++) {
        const uint32_t s = (h + i) & (kTableSlots - 1);
        const uint64_t key = (uint64_t)g_tabKey[s];
        if (key == head || !key) {
            if (!key && !c) return true;                  // nothing to clear
            if (!c && g_tabVal[s]) g_regCleared++;        // a stale chain record dropped
            InterlockedExchange64(&g_tabVal[s], (LONG64)c); if (!key) InterlockedExchange64(&g_tabKey[s], (LONG64)head); return true;
        }
    }
    return false;
}
// Lua state generations: one number per global_State, in the order their first registration is seen (registration lock)
static uint64_t g_genState[64]; static uint32_t g_genN;
// The three tables, allocated by install() (offline: by the test) so that an unused hook costs no memory
static bool alloc_tables() {
    if (g_tabKey) return true;
    g_holderKinds = (volatile LONG64*)calloc(kHolderSlots, sizeof(LONG64));
    g_tabVal = (volatile LONG64*)calloc(kTableSlots, sizeof(LONG64));
    volatile LONG64* keys = (volatile LONG64*)calloc(kTableSlots, sizeof(LONG64));
    if (!g_holderKinds || !g_tabVal || !keys) return false;
    g_tabKey = keys;                                     // last: find_chain / table_put test it
    return true;
}
static uint32_t state_gen(lua_State* L) {
    const uint64_t g = *(uint64_t*)((uint8_t*)L + 0x20);     // L->l_G (both lua-5.1.5.dll builds)
    if (g_genN && g_genState[(g_genN - 1) & 63] == g) return g_genN;
    for (uint32_t i = g_genN > 64 ? g_genN - 64 : 0; i < g_genN; i++) if (g_genState[i & 63] == g) return i + 1;
    g_genState[g_genN & 63] = g;
    return ++g_genN;
}
// The TypeDescriptor name of a vtable's class, if it is a NUL-terminated string inside the engine image (static, so the
// report thread may read it later); nullptr otherwise
static const char* rtti_name_ptr(uint64_t vt) {
    __try {
        const uint64_t col = *(uint64_t*)(vt - 8);
        if (*(uint32_t*)col != 1) return nullptr;
        const uint64_t base = col - *(uint32_t*)(col + 0x14);
        const char* s = (const char*)(base + *(uint32_t*)(col + 0xC) + 0x10);
        const uint64_t end = g_imageBase + g_imageSize;
        if ((uint64_t)s < g_imageBase || (uint64_t)s >= end) return nullptr;
        for (int i = 0; i < 1024 && (uint64_t)(s + i) < end; i++) if (!s[i]) return s;
        return nullptr;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return nullptr; }
}

// ---- per-call state passed from dispatch() to elem_thunk() (same coroutine, before any Lua runs; see the doc)
static thread_local uint64_t t_head, t_t0;             // verify mode: chain head and dispatch start (timing only)
static thread_local uint64_t t_learnHead;              // active mode: a full-path call whose key the thunk learns / checks
static thread_local const Key* t_learnKey;

static Entry* find_entry(Chain* c, const Key& k) {
    if (!c->cache) return nullptr;
    const uint64_t ep = (uint64_t)g_epoch;
    for (int i = 0; i < kSlots; i++) {
        Entry& e = c->cache[(k.hash + i) & (kSlots - 1)];
        if (!e.epoch) return nullptr;
        if (e.epoch == ep && key_eq(e.k, k)) return &e;
    }
    return nullptr;
}
static void insert_entry(Chain* c, const Key& k, int win, uint64_t ep) {
    if (!c->cache) { c->cache = (Entry*)calloc(kSlots, sizeof(Entry)); if (!c->cache) return; }
    for (int i = 0; i < kSlots; i++) {
        Entry& e = c->cache[(k.hash + i) & (kSlots - 1)];
        if (!e.epoch || e.epoch != (uint64_t)g_epoch) {     // empty or stale (cast graph changed since)
            if (e.epoch) c->stale++;
            e.k = k; e.win = win; e.epoch = ep; c->inserted++;
            return;
        }
    }
    c->full++;
}

static int g_mismatchLogged;
static void learn(Chain* c, const Key& k, const int* ctx, uint64_t ep) {
    const int idx = *(const int*)((const uint8_t*)ctx + kCtxIdx);
    int pos;
    if (idx == 1) {
        const uint64_t w = *(const uint64_t*)((const uint8_t*)ctx + kCtxCand);
        pos = -2;
        for (int i = 0; i < c->n; i++) if (c->elems[i] == w) { pos = i; break; }
        c->win[pos >= 0 ? pos : kMaxElems + 1]++;
        if (pos == -2) pos = -1;                         // beyond the recorded elements: never skipped to
    } else { pos = -1; c->win[kMaxElems]++; if (idx == 0) c->noMatch++; else c->ambiguous++; }
    if (ep != (uint64_t)g_epoch) return;                 // the cast graph changed during the call
    const uint64_t tl0 = g_mode == 2 ? __rdtsc() : 0;
    Entry* e = find_entry(c, k);
    if (g_mode == 2) { c->lookTicks += __rdtsc() - tl0; c->lookSamples++; }   // what mode 1's lookup per call costs
    if (e) {
        c->verified++;
        if (e->win != pos) {
            c->mismatch++;
            if (g_mismatchLogged < 20) {
                g_mismatchLogged++;
                logf("lbd_cache MISMATCH %s: key n=%u cached winner %d, full scoring %d (args: %d/%d %d/%d %d/%d)", c->name, k.n, e->win, pos,
                     k.n > 0 ? k.a[0].type : -1, k.n > 0 ? k.a[0].flags : -1, k.n > 1 ? k.a[1].type : -1, k.n > 1 ? k.a[1].flags : -1,
                     k.n > 2 ? k.a[2].type : -1, k.n > 2 ? k.a[2].flags : -1);
            }
            e->win = -1;                                 // never skip on this key again
        }
    } else if (pos >= 1 || g_mode == 2) insert_entry(c, k, pos, ep);   // active: slots only for keys that skip
}

// ---- the elem1 thunk (vtable slot 1 of a head's next): shadow vtable [s0, elem_thunk, s2, original vtable, magic]
typedef int (*fo_call_t)(void* self, lua_State* L, int* ctx);
static const uint64_t kShadowMagic = 0x6C62645F73686477ull;   // "lbd_shdw"
static int elem_thunk(void* self, lua_State* L, int* ctx) {
    const uint64_t t1 = __rdtsc();                       // first: the head's scoring ends here (verify-mode timing)
    const uint64_t* vt = *(const uint64_t* const*)self;
    const fo_call_t orig = (fo_call_t)((const uint64_t*)vt[3])[1];
    Chain* c = nullptr; const Key* k = nullptr; Key kb; uint64_t ep = 0;
    if (g_mode) {
        void** ud = (void**)touserdata(L, kUpvalue1);     // the running C closure = the chain head's
        const uint64_t head = ud ? (uint64_t)*ud : 0;
        if (head && *(uint64_t*)(head + kFoNext) == (uint64_t)self && (c = find_chain(head)) != nullptr && c->tid == GetCurrentThreadId()) {
            ep = (uint64_t)g_epoch;
            if (g_mode == 2) {
                if (t_head == head) {
                    const uint64_t d = t1 - t_t0;
                    c->headTicks += d; c->headSamples++;
                    if (!c->headMin || d < c->headMin) c->headMin = d;
                }
                t_head = 0;
                const uint64_t tk = __rdtsc();
                if (compute_key(L, kb)) { k = &kb; c->keyTicks += __rdtsc() - tk; c->keySamples++; } else c->keyFail++;
            } else if (t_learnHead == head) { k = t_learnKey; t_learnHead = 0; }   // the key dispatch() computed (its frame is below us)
        } else c = nullptr;
    }
    const int r = orig(self, L, ctx);
    if (c && k) learn(c, *k, ctx, ep);
    return r;
}

// ---- the head closure's f
static int dispatch(lua_State* L) {
    void** ud = (void**)touserdata(L, kUpvalue1);
    const uint64_t head = ud ? (uint64_t)*ud : 0;          // never 0: only checked luabind closures are patched
    const lua_cfn_t entry = *(lua_cfn_t*)(head + kFoEntry);
    Chain* c = find_chain(head);
    if (!c) return entry(L);
    const DWORD tid = GetCurrentThreadId();
    if (c->tid != tid) { if (!c->tid) c->tid = tid; else { c->foreign++; return entry(L); } }
    c->calls++;
    if (g_mode == 2) { t_head = head; t_t0 = __rdtsc(); return entry(L); }
    t_learnHead = 0;                                       // a thunk learns only what this dispatch hands it below
    Key k;
    if (!compute_key(L, k)) { c->keyFail++; return entry(L); }
    Entry* e = find_entry(c, k);
    if (!e) { c->miss++; t_learnHead = head; t_learnKey = &k; return entry(L); }   // the thunk learns the full path's winner
    const int w = e->win;
    if (w <= 0 || !c->skipOk[w]) { c->hit0++; return entry(L); }
    if ((++c->hitSkip & 255) == 0) { c->hitCheck++; t_learnHead = head; t_learnKey = &k; return entry(L); }   // sampled check
    // skip overloads 0..w-1: W's own entry_point, with this C frame's function slot pointing at W's closure
    uint8_t* fs = *(uint8_t**)((uint8_t*)L + kLBase) - 16;
    uint8_t* ci = *(uint8_t**)((uint8_t*)L + kLCi);
    if (*(uint8_t**)(ci + kCiFunc) != fs || *(int*)(fs + 8) != kTFunction || *(uint64_t*)fs != c->closure[0]) { c->slotBad++; return entry(L); }
    *(uint64_t*)fs = c->closure[w];
    c->skipped += (uint64_t)w;
    return c->entries[w](L);
}

// ---- registration (post-hook of add_overload)
static void copy_name(uint64_t fo, char* out, size_t outLen) {   // MSVC std::string at fo+0x10: buf/ptr +0, size +0x10, cap +0x18
    out[0] = 0;
    __try {
        const uint64_t s = fo + kFoName, size = *(uint64_t*)(s + 0x10), cap = *(uint64_t*)(s + 0x18);
        const char* p = cap >= 16 ? *(const char**)s : (const char*)s;
        size_t i = 0; for (; i + 1 < outLen && i < size; i++) out[i] = p[i];
        out[i] = 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) { out[0] = 0; }
}
static bool is_shadowed(uint64_t obj) {
    const uint64_t* vt = *(const uint64_t* const*)obj;
    return vt[1] == (uint64_t)&elem_thunk && vt[4] == kShadowMagic;
}
static void shadow(uint64_t obj) {
    if (is_shadowed(obj)) return;
    const uint64_t* vt = *(const uint64_t* const*)obj;
    uint64_t* s = (uint64_t*)malloc(6 * sizeof(uint64_t));
    if (!s) return;
    s[0] = vt[-1]; s[1] = vt[0]; s[2] = (uint64_t)&elem_thunk; s[3] = vt[2]; s[4] = (uint64_t)vt; s[5] = kShadowMagic;
    // s[4] is "vt[3]" seen from the object (vptr = s + 1), s[5] = vt[4]
    InterlockedExchange64((volatile LONG64*)obj, (LONG64)(s + 1));
    g_shadowed++;
}
// Pushes the closure referenced by a luabind::object (+0 lua_State*, +8 registry ref); false if it is not a C closure
static bool push_object(lua_State* L, uint64_t obj) {
    const int ref = *(int*)(obj + 8);
    if (!*(uint64_t*)obj || ref == -2 || ref == -1) return false;
    rawgeti(L, kRegistry, ref);
    if (!iscfunction(L, -1)) { settop(L, -2); return false; }
    return true;
}
// The function_object* in upvalue 1 of the C closure at the top (0 if it is not a luabind function)
static uint64_t top_impl(lua_State* L) {
    uint64_t impl = 0;
    if (getupvalue(L, -1, 2)) { const bool tag = touserdata(L, -1) == (void*)g_functionTag; settop(L, -2); if (!tag) return 0; } else return 0;
    if (getupvalue(L, -1, 1)) { void** ud = (void**)touserdata(L, -1); impl = ud ? (uint64_t)*ud : 0; settop(L, -2); }
    return impl;
}
static void register_head(lua_State* L, uint64_t fnObj) {   // under g_regLock; the caller restores the stack top
    g_regCalls++;
    if (checkstack(L, 6) && push_object(L, fnObj)) {
        const uint64_t cl = (uint64_t)topointer(L, -1), head = top_impl(L);
        bool made = false;
        if (head && *(uint64_t*)(head + kFoNext)) {      // a chain head (an overload was linked below it)
            if (*(uint64_t*)(cl + kClF) != *(uint64_t*)(head + kFoEntry)) g_regBadClosure++;
            else {
                Chain* c = (Chain*)calloc(1, sizeof(Chain));
                if (c) {
                    c->head = head; c->closure[0] = cl; c->elems[0] = head; c->entries[0] = *(lua_cfn_t*)(head + kFoEntry);
                    c->skipOk[0] = true;
                    copy_name(head, c->name, sizeof(c->name));
                    c->regTid = GetCurrentThreadId(); c->gen = state_gen(L);
                    { const uint64_t hv = is_shadowed(head) ? (*(const uint64_t* const*)head)[3] : *(uint64_t*)head;   // original vtable
                      c->headVtRva = (uint32_t)(hv - g_imageBase); }
                    int n = 1;
                    for (uint64_t prev = head, e = *(uint64_t*)(head + kFoNext); e; prev = e, e = *(uint64_t*)(e + kFoNext)) {
                        if (n == kMaxElems) { g_regLong++; break; }
                        c->elems[n] = e; c->entries[n] = *(lua_cfn_t*)(e + kFoEntry);
                        // e's own closure is prev's keepalive; it must hold e, run e's entry (or our dispatch, if e was a
                        // head once) and share the head's environment (C functions see it as LUA_ENVIRONINDEX)
                        if (push_object(L, prev + kFoKeep)) {
                            const uint64_t ecl = (uint64_t)topointer(L, -1), f = *(uint64_t*)(ecl + kClF);
                            if (top_impl(L) == e && (f == (uint64_t)c->entries[n] || f == (uint64_t)&dispatch)) {
                                getfenv(L, -1); getfenv(L, -3);   // env(e's closure), env(head closure)
                                if (rawequal(L, -1, -2)) { c->closure[n] = ecl; c->skipOk[n] = true; } else g_regBadEnv++;
                                settop(L, -3);
                            }
                            settop(L, -2);
                        }
                        n++;
                    }
                    c->n = n;
                    for (int i = 0; i < 4 && i < n; i++) c->sig[i] = rtti_name_ptr(*(uint64_t*)c->elems[i]);   // before the shadow
                    if (!table_put(head, c)) { g_regTableFull++; free(c); }
                    else {
                        if (!g_chains) g_chains = new std::vector<Chain*>();
                        g_chains->push_back(c);
                        shadow(c->elems[1]);
                        InterlockedExchange64((volatile LONG64*)(cl + kClF), (LONG64)(uint64_t)&dispatch);
                        g_regHeads++; made = true;
                    }
                }
            }
        }
        if (head && !made) table_put(head, nullptr);   // a stale chain at a reused address (dead Lua state) is never used
    }
}
static void on_add_overload(uint64_t fnObj) {
    lua_State* L = nullptr;
    __try { L = *(lua_State**)fnObj; } __except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH) { L = nullptr; }
    if (!L) return;
    volatile int top = -1;
    AcquireSRWLockExclusive(&g_regLock);
    __try {                                              // __finally: also on a Lua error (C++ throw) out of the API
        __try { top = gettop(L); register_head(L, fnObj); settop(L, top); }
        __except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH) {
            g_regFault++; if (top >= 0) settop(L, top);
        }
    } __finally { ReleaseSRWLockExclusive(&g_regLock); }
}

// ---- hooks
typedef void (*add_overload_t)(void* context, const char* name, void* fn);
typedef uint64_t (*cast_insert_t)(void* impl, uint64_t src, uint64_t target, void* fn);
static add_overload_t g_addOverloadOrig;
static cast_insert_t g_castInsertOrig;
static void hk_add_overload(void* context, const char* name, void* fn) {
    g_addOverloadOrig(context, name, fn);
    if (g_mode) on_add_overload((uint64_t)fn);
}
static uint64_t hk_cast_insert(void* impl, uint64_t src, uint64_t target, void* fn) {
    InterlockedIncrement64(&g_epoch); g_castInserts++;
    const uint64_t r = g_castInsertOrig(impl, src, target, fn);
    InterlockedIncrement64(&g_epoch);
    return r;
}
// add_overload(object const& context, char const* name, object const& fn) 0x10E0470: mov [rsp+8],rbx (5)
static const Site kSiteAddOverload = { 0x10E0470, {0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x74,0x24,0x18,0x48,0x89,0x54,0x24,0x10,0x55}, 5, "luabind::add_overload" };
// cast_graph::impl::insert(src, target, cast) 0x10D9210 (cast_graph::insert 0x10D9200 = mov rcx,[rcx]; jmp): mov r11,rsp (3) + mov [r11+18h],r8 (4)
static const Site kSiteCastInsert = { 0x10D9210, {0x4C,0x8B,0xDC,0x4D,0x89,0x43,0x18,0x49,0x89,0x53,0x10,0x55,0x56,0x57,0x41,0x54}, 7, "luabind::cast_graph::insert" };
static const uint32_t kRvaGetInstanceValue = 0x10DA2C0, kRvaFunctionTag = 0x39628F8;

static bool resolve_lua(HMODULE lua) {
#define LBD_GET(var, T, nm) var = (T)GetProcAddress(lua, nm); if (!var) { logf("lbd_cache: lua export %s missing, off", nm); return false; }
    LBD_GET(gettop, l_gettop_t, "lua_gettop") LBD_GET(settop, l_settop_t, "lua_settop") LBD_GET(type, l_type_t, "lua_type")
    LBD_GET(touserdata, l_touserdata_t, "lua_touserdata") LBD_GET(getmetatable, l_getmetatable_t, "lua_getmetatable")
    LBD_GET(rawgeti, l_rawgeti_t, "lua_rawgeti") LBD_GET(tocfunction, l_tocfunction_t, "lua_tocfunction")
    LBD_GET(topointer, l_topointer_t, "lua_topointer") LBD_GET(getupvalue, l_getupvalue_t, "lua_getupvalue")
    LBD_GET(isnumber, l_isnumber_t, "lua_isnumber") LBD_GET(iscfunction, l_iscfunction_t, "lua_iscfunction")
    LBD_GET(checkstack, l_checkstack_t, "lua_checkstack") LBD_GET(getfenv, l_getfenv_t, "lua_getfenv")
    LBD_GET(rawequal, l_rawequal_t, "lua_rawequal")
#undef LBD_GET
    return true;
}
static void calibrate() {
    LARGE_INTEGER f, q0, q1; QueryPerformanceFrequency(&f); QueryPerformanceCounter(&q0);
    const uint64_t t0 = __rdtsc();
    do { QueryPerformanceCounter(&q1); } while ((q1.QuadPart - q0.QuadPart) * 1000 < f.QuadPart * 20);   // 20 ms
    const uint64_t t1 = __rdtsc();
    const double ns = (q1.QuadPart - q0.QuadPart) * 1e9 / (double)f.QuadPart;
    if (t1 > t0) g_nsPerTick = ns / (double)(t1 - t0);
}
static const volatile DWORD* g_srvTid;   // the hook's server Lua thread id (0 until the first server Lua update)
static void install(HMODULE eng, HMODULE lua, int mode, const volatile DWORD* serverTid) {
    if (mode <= 0) return;
    g_srvTid = serverTid;
    if (!resolve_lua(lua)) return;
    calibrate();
    g_imageBase = (uint64_t)eng;
    { MODULEINFO mi = {}; if (GetModuleInformation(GetCurrentProcess(), eng, &mi, sizeof(mi))) g_imageSize = mi.SizeOfImage; }
    if (!alloc_tables()) { logf("lbd_cache: OFF (out of memory)"); return; }
    g_getInstanceValue = (uint64_t)eng + kRvaGetInstanceValue;
    g_functionTag = (uint64_t)eng + kRvaFunctionTag;
    g_mode = mode;                                    // before the hooks: registrations seen from now on are patched
    install_hook((uint8_t*)eng + kSiteCastInsert.rva, kSiteCastInsert.expect, kSiteCastInsert.stolen, (void*)hk_cast_insert,
                 kSiteCastInsert.name, (void**)&g_castInsertOrig);
    if (!g_castInsertOrig) { g_mode = 0; logf("lbd_cache: OFF (cast_graph::insert hook failed)"); return; }
    install_hook((uint8_t*)eng + kSiteAddOverload.rva, kSiteAddOverload.expect, kSiteAddOverload.stolen, (void*)hk_add_overload,
                 kSiteAddOverload.name, (void**)&g_addOverloadOrig);
    logf("lbd_cache (luabind overload dispatch cache): %s; rdtsc %.3f ns/tick", g_addOverloadOrig ? (mode == 2 ? "VERIFY" : "ON") : "OFF (hook failed)",
         g_nsPerTick);
    if (!g_addOverloadOrig) g_mode = 0;   // the cast hook stays: it only bumps a counter
}

// ---- output (snapshot thread, every 10 s). Reads only Chain fields: copies made at registration and the stats the
//      state's thread increments (8-byte loads, torn values possible, no engine memory: chains outlive their Lua state).
struct Agg {
    uint64_t chains = 0, called = 0, calls = 0, win[kMaxElems + 2] = {}, keyFail = 0, ver = 0, mis = 0, noMatch = 0, amb = 0, foreign = 0;
    uint64_t hit0 = 0, hitSkip = 0, hitCheck = 0, miss = 0, slotBad = 0, full = 0, inserted = 0, skipped = 0, skippable = 0;
    double headNs = 0, headN = 0, keyNs = 0, keyN = 0, lookNs = 0, lookN = 0, saveNs = 0, headMinNs = 0;
};
static void agg_add(Agg& a, const Chain* c, double floorNs) {
    a.chains++;
    const uint64_t calls = c->calls;
    if (!calls) return;
    a.called++; a.calls += calls; a.keyFail += c->keyFail; a.ver += c->verified; a.mis += c->mismatch; a.noMatch += c->noMatch;
    a.amb += c->ambiguous; a.foreign += c->foreign; a.hit0 += c->hit0; a.hitSkip += c->hitSkip; a.hitCheck += c->hitCheck; a.miss += c->miss;
    a.slotBad += c->slotBad; a.full += c->full; a.inserted += c->inserted; a.skipped += c->skipped;
    for (int i = 0; i < kMaxElems + 2; i++) a.win[i] += c->win[i];
    for (int i = 1; i < kMaxElems; i++) a.skippable += (uint64_t)i * c->win[i];
    const uint64_t hs = c->headSamples;
    a.headNs += c->headTicks * g_nsPerTick; a.headN += (double)hs; a.keyNs += c->keyTicks * g_nsPerTick; a.keyN += (double)c->keySamples;
    a.lookNs += c->lookTicks * g_nsPerTick; a.lookN += (double)c->lookSamples;
    if (hs) {   // each skipped overload costs about the head's scoring time, minus the fixed part every call pays (floorNs)
        double per = c->headTicks * g_nsPerTick / (double)hs - floorNs;
        if (per < 0) per = 0;
        for (int i = 1; i < kMaxElems; i++) a.saveNs += per * i * (double)c->win[i];
    }
}
// floor = the smallest head interval seen (an arity mismatch: entry prologue, ctx, a virtual call; no argument checks)
static double head_floor_ns() {
    uint64_t m = 0;
    if (g_chains) for (const Chain* c : *g_chains) { const uint64_t h = c->headMin; if (h && (!m || h < m)) m = h; }
    return m * g_nsPerTick;
}
static void agg_print(FILE* f, const char* p, const Agg& a) {
    uint64_t w3 = a.win[kMaxElems + 1]; for (int i = 3; i < kMaxElems; i++) w3 += a.win[i];
    const double key = a.keyN ? a.keyNs / a.keyN : 0.0, look = a.lookN ? a.lookNs / a.lookN : 0.0;
    fprintf(f, "%s_chains\t%llu\n%s_chains_called\t%llu\n%s_calls\t%llu\n%s_foreign_thread\t%llu\n%s_key_fail\t%llu\n%s_win_pos0\t%llu\n"
               "%s_win_pos1\t%llu\n%s_win_pos2\t%llu\n%s_win_pos3plus\t%llu\n%s_no_unique_winner\t%llu\n%s_no_match\t%llu\n%s_ambiguous\t%llu\n"
               "%s_skippable_scorings\t%llu\n%s_verified\t%llu\n%s_mismatches\t%llu\n%s_inserted\t%llu\n%s_cache_full\t%llu\n",
            p, (unsigned long long)a.chains, p, (unsigned long long)a.called, p, (unsigned long long)a.calls, p, (unsigned long long)a.foreign,
            p, (unsigned long long)a.keyFail, p, (unsigned long long)a.win[0], p, (unsigned long long)a.win[1], p, (unsigned long long)a.win[2],
            p, (unsigned long long)w3, p, (unsigned long long)a.win[kMaxElems], p, (unsigned long long)a.noMatch, p, (unsigned long long)a.amb,
            p, (unsigned long long)a.skippable, p, (unsigned long long)a.ver, p, (unsigned long long)a.mis, p, (unsigned long long)a.inserted,
            p, (unsigned long long)a.full);
    // estimates (verify mode): saving = skippable scorings x (head scoring - floor); mode-1 cost per call = key + lookup
    // (+ the dispatcher's own ~10 ns, not measured here); both over the whole run, loading included (lbd_timeline.tsv has
    // cumulative rows for a measure window)
    fprintf(f, "%s_head_score_ns_avg\t%.1f\n%s_key_ns_avg\t%.1f\n%s_lookup_ns_avg\t%.1f\n%s_est_skip_saving_ms\t%.1f\n%s_est_mode1_cost_ms\t%.1f\n",
            p, a.headN ? a.headNs / a.headN : 0.0, p, key, p, look, p, a.saveNs / 1e6, p, (key + look) * (double)a.calls / 1e6);
    fprintf(f, "%s_hit_head\t%llu\n%s_hit_skip\t%llu\n%s_hit_check\t%llu\n%s_miss\t%llu\n%s_slot_bad\t%llu\n%s_skipped_scorings\t%llu\n",
            p, (unsigned long long)a.hit0, p, (unsigned long long)a.hitSkip, p, (unsigned long long)a.hitCheck, p, (unsigned long long)a.miss,
            p, (unsigned long long)a.slotBad, p, (unsigned long long)a.skipped);
}
static void summary(FILE* f) {
    Agg all, srv;
    double floorNs;
    const DWORD st = g_srvTid ? *g_srvTid : 0;
    AcquireSRWLockShared(&g_regLock);
    floorNs = head_floor_ns();
    if (g_chains) for (const Chain* c : *g_chains) { agg_add(all, c, floorNs); if (st && c->tid == st) agg_add(srv, c, floorNs); }
    ReleaseSRWLockShared(&g_regLock);
    fprintf(f, "lbd_cache\t%d\nlbd_registrations\t%llu\nlbd_heads_patched\t%llu\nlbd_bad_closure\t%llu\nlbd_bad_env\t%llu\nlbd_long_chains\t%llu\n"
               "lbd_table_full\t%llu\nlbd_reg_faults\t%llu\nlbd_reg_cleared\t%llu\nlbd_key_faults\t%lld\nlbd_shadowed\t%llu\nlbd_cast_inserts\t%llu\n"
               "lbd_lua_states\t%u\nlbd_head_floor_ns\t%.1f\n",
            g_mode, (unsigned long long)g_regCalls, (unsigned long long)g_regHeads, (unsigned long long)g_regBadClosure,
            (unsigned long long)g_regBadEnv, (unsigned long long)g_regLong, (unsigned long long)g_regTableFull, (unsigned long long)g_regFault,
            (unsigned long long)g_regCleared, (long long)g_keyFault,
            (unsigned long long)g_shadowed, (unsigned long long)g_castInserts, g_genN, floorNs);
    agg_print(f, "lbd_srv", srv);    // server Lua thread only
    agg_print(f, "lbd_all", all);    // every thread (client / title-screen states too)
}
// lbd_timeline.tsv: cumulative server-thread totals per snapshot (same t_s clock as timeline.tsv), for window deltas
static void write_timeline(FILE* f, double tS, bool header) {
    Agg srv;
    double floorNs;
    const DWORD st = g_srvTid ? *g_srvTid : 0;
    AcquireSRWLockShared(&g_regLock);
    floorNs = head_floor_ns();
    if (g_chains && st) for (const Chain* c : *g_chains) if (c->tid == st) agg_add(srv, c, floorNs);
    ReleaseSRWLockShared(&g_regLock);
    if (header) fprintf(f, "t_s\tcalls\twin0\tskippable_scorings\tno_unique\tkey_fail\thead_ns\thead_n\tkey_ns\tkey_n\tlookup_ns\tlookup_n\t"
                           "est_saving_ns\tverified\tmismatches\thit_skip\tskipped_scorings\tmiss\tslot_bad\thead_floor_ns\n");
    fprintf(f, "%.1f\t%llu\t%llu\t%llu\t%llu\t%llu\t%.0f\t%.0f\t%.0f\t%.0f\t%.0f\t%.0f\t%.0f\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%.1f\n", tS,
            (unsigned long long)srv.calls, (unsigned long long)srv.win[0], (unsigned long long)srv.skippable, (unsigned long long)srv.win[kMaxElems],
            (unsigned long long)srv.keyFail, srv.headNs, srv.headN, srv.keyNs, srv.keyN, srv.lookNs, srv.lookN, srv.saveNs,
            (unsigned long long)srv.ver, (unsigned long long)srv.mis, (unsigned long long)srv.hitSkip, (unsigned long long)srv.skipped,
            (unsigned long long)srv.miss, (unsigned long long)srv.slotBad, floorNs);
}
static void write_chains(FILE* f) {   // lbd_chains.tsv: one row per called chain, most calls first
    struct Row { uint64_t calls; const Chain* c; };
    std::vector<Row> v;
    const DWORD st = g_srvTid ? *g_srvTid : 0;
    AcquireSRWLockShared(&g_regLock);
    if (g_chains) for (const Chain* c : *g_chains) { const uint64_t n = c->calls; if (n) v.push_back(Row{ n, c }); }   // one read of calls each
    const double floorNs = head_floor_ns();
    ReleaseSRWLockShared(&g_regLock);
    std::sort(v.begin(), v.end(), [](const Row& a, const Row& b) { return a.calls > b.calls; });   // on the copies
    fprintf(f, "# head_floor_ns %.1f (subtracted in est_saving_ms)\n", floorNs);
    fprintf(f, "name\tthread\tgen\toverloads\tcalls\twin0\twin1\twin2\twin3plus\tno_unique\tkey_fail\tverified\tmismatch\tkeys\thead_score_ns\t"
               "key_ns\tlookup_ns\test_saving_ms\thit_head\thit_skip\tskipped\tmiss\tfull\tskip_ok\thead_vtable_rva\tsig0\tsig1\tsig2\tsig3\n");
    for (const Row& r : v) {
        const Chain* c = r.c;
        uint64_t w3 = c->win[kMaxElems + 1]; for (int i = 3; i < kMaxElems; i++) w3 += c->win[i];
        int keys = 0; if (c->cache) for (int i = 0; i < kSlots; i++) keys += c->cache[i].epoch == (uint64_t)g_epoch;
        char ok[kMaxElems + 1]; for (int i = 0; i < c->n; i++) ok[i] = c->skipOk[i] ? '1' : '0'; ok[c->n] = 0;
        Agg one; agg_add(one, c, floorNs);
        fprintf(f, "%s\t%s\t%u\t%d\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%d\t%.1f\t%.1f\t%.1f\t%.2f\t%llu\t%llu\t%llu\t%llu\t%llu\t%s\t%X",
                c->name[0] ? c->name : "?", st && c->tid == st ? "server" : (c->tid ? "other" : "-"), c->gen, c->n, (unsigned long long)r.calls,
                (unsigned long long)c->win[0], (unsigned long long)c->win[1], (unsigned long long)c->win[2], (unsigned long long)w3,
                (unsigned long long)c->win[kMaxElems], (unsigned long long)c->keyFail, (unsigned long long)c->verified,
                (unsigned long long)c->mismatch, keys, c->headSamples ? c->headTicks * g_nsPerTick / c->headSamples : 0.0,
                c->keySamples ? c->keyTicks * g_nsPerTick / c->keySamples : 0.0, c->lookSamples ? c->lookTicks * g_nsPerTick / c->lookSamples : 0.0,
                one.saveNs / 1e6, (unsigned long long)c->hit0, (unsigned long long)c->hitSkip, (unsigned long long)c->skipped,
                (unsigned long long)c->miss, (unsigned long long)c->full, ok, c->headVtRva);
        for (int i = 0; i < 4 && i < c->n; i++) fprintf(f, "\t%.400s", c->sig[i] && c->sig[i][0] ? c->sig[i] : "?");   // in the image (checked)
        fputc('\n', f);
    }
}
}  // namespace lbd
