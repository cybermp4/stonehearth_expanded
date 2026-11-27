// ai_fast.h - exact speed-ups of the engine's Lua AI framework (radiant::lua::ai). Included by stonehearth_expanded.cpp after
// install_hook(); everything here is off unless features.ini switches it on. Design + measurements: docs\ai_cost.md.
//
// ai_rp = 1 | 2   compound-action placeholder replacement, native `_radiant_ai_replace_placeholders` (0x1810BD290).
//   Every step of a compound action (CompoundAction::all_frames_ready -> 0x10AB170) calls it with the step's argument
//   template; it copies the table, evaluating placeholders (ai.PREV.item, ai.BACK(2).path ...). The engine version
//   wraps every key, value and proxy in luabind::object (luaL_ref + thread ref + unref each), converts the compound
//   action to a C++ shared_ptr at entry and pushes a NEW Lua wrapper of it for every placeholder it evaluates.
//   ~2.5-3 % of the server thread (100 save, run 20261118_032204).
//   This replacement does the same Lua-visible operations in the same order with plain stack operations:
//     result = {} ; for key, value in next(args) do
//       userdata whose metatable is rawequal REGISTRY.Placeholder -> r = value.__eval(value, ca); r == INVALID -> error
//                                                                    result[key] = r
//       table with value.__type == nil                             -> result[key] = replace(ca, value)   (recursive)
//       anything else                                              -> result[key] = value
//   (lookups with metamethods where the engine uses them; the same pcall wrapper 0x10D6240 for __eval). The one
//   difference: __eval receives the caller's compound-action wrapper (argument 1) instead of a fresh wrapper of the
//   same C++ object; __eval is the engine's C function (checked per call: lua_iscfunction), which converts it back to
//   the same CompoundAction. Argument 1 must carry a metatable already seen on an engine-handled call.
//   Any error or anomaly (eval error, INVALID result, non-C __eval, unknown argument type, depth > 48) restores the stack
//   and runs the engine function from the start, so error behaviour and messages are the engine's. The __type / __eval
//   lookups and the placeholders evaluated before the failure then run again; that is only visible for a placeholder
//   that is not pure (ai.CALL(rng.get_int, ...) draws again) evaluated before one that fails. The two failure
//   fallbacks were 0 in 2,452,186 calls (run 20261118_111946); unknown-argument / not-C / depth fall back before any
//   evaluation.
//   ai_rp=2 (verify): runs both and returns the ENGINE's result; compares them guided by the template (see vcmp: keys,
//   iteration order, copied values and sub-tables must be identical; positions filled by a placeholder may differ only
//   because both paths evaluate it, e.g. ai.CALL closures / random numbers: counted as impure, not as mismatch).

struct lua_State;
namespace aif {
typedef int (*l_gettop_t)(lua_State*);
typedef void (*l_settop_t)(lua_State*, int);
typedef int (*l_type_t)(lua_State*, int);
typedef int (*l_next_t)(lua_State*, int);
typedef void (*l_pushnil_t)(lua_State*);
typedef void (*l_pushvalue_t)(lua_State*, int);
typedef void (*l_getfield_t)(lua_State*, int, const char*);
typedef void (*l_settable_t)(lua_State*, int);
typedef void (*l_createtable_t)(lua_State*, int, int);
typedef void* (*l_touserdata_t)(lua_State*, int);
typedef int (*l_getmetatable_t)(lua_State*, int);
typedef int (*l_rawequal_t)(lua_State*, int, int);
typedef int (*l_equal_t)(lua_State*, int, int);
typedef void (*l_insert_t)(lua_State*, int);
typedef void (*l_remove_t)(lua_State*, int);
typedef void (*l_replace_t)(lua_State*, int);
typedef int (*l_checkstack_t)(lua_State*, int);
typedef int (*l_iscfunction_t)(lua_State*, int);
typedef const void* (*l_topointer_t)(lua_State*, int);
typedef int (*lua_cfn_t)(lua_State*);
typedef int (*eng_pcall_t)(lua_State*, int, int);    // 0x10D6240: pcall with the engine's error handler

static l_gettop_t gettop; static l_settop_t settop; static l_type_t type; static l_next_t next_; static l_pushnil_t pushnil;
static l_pushvalue_t pushvalue; static l_getfield_t getfield; static l_settable_t settable; static l_createtable_t createtable;
static l_touserdata_t touserdata; static l_getmetatable_t getmetatable; static l_rawequal_t rawequal; static l_equal_t equal;
static l_insert_t insert; static l_remove_t remove_; static l_replace_t replace; static l_checkstack_t checkstack;
static l_iscfunction_t iscfunction;
static l_topointer_t topointer;
static eng_pcall_t engPcall;
static lua_cfn_t rpOrig;
static int rpMode;
// verify-only helpers (ai_rp=2); without them verify falls back to the plain deep compare
typedef void (*l_rawget_t)(lua_State*, int);
typedef double (*l_tonumber_t)(lua_State*, int);
typedef int (*l_toboolean_t)(lua_State*, int);
typedef const char* (*l_tolstring_t)(lua_State*, int, size_t*);
typedef const char* (*l_typename_t)(lua_State*, int);
static l_rawget_t rawget_; static l_tonumber_t tonumber_; static l_toboolean_t toboolean_; static l_tolstring_t tolstring_;
static l_typename_t typename_;
static bool vOk;

const int REGISTRY = -10000, GLOBALS = -10002;
const int T_NIL = 0, T_BOOLEAN = 1, T_NUMBER = 3, T_STRING = 4, T_TABLE = 5, T_FUNCTION = 6, T_USERDATA = 7;
const int kMaxDepth = 48;

// learned compound-action wrapper metatables (one per Lua state that ran the engine path successfully)
static const void* volatile g_caMt[8];
static bool ca_known(const void* mt) {
    for (int i = 0; i < 8; i++) if (g_caMt[i] == mt) return true;
    return false;
}
static void ca_learn(const void* mt) {
    if (!mt || ca_known(mt)) return;
    for (int i = 0; i < 8; i++)
        if (InterlockedCompareExchangePointer((void* volatile*)&g_caMt[i], (void*)mt, nullptr) == nullptr) return;
}

static volatile LONG64 sCalls, sFast, sPh, sFbUnknown, sFbEval, sFbInvalid, sFbNotC, sFbDepth, sFbStack, sVerified, sMismatch,
    sUdNotEqual, sImpure, sNan;

enum Fail { OK = 0, F_EVAL, F_INVALID, F_NOTC, F_DEPTH, F_STACK };

static bool is_placeholder(lua_State* L, int v) {           // engine: touserdata, getmetatable, REGISTRY.Placeholder rawequal
    if (!touserdata(L, v)) return false;
    if (!getmetatable(L, v)) return false;
    getfield(L, REGISTRY, "Placeholder");
    bool r = rawequal(L, -1, -2) != 0;
    settop(L, -3);
    return r;
}

// Pushes the replaced copy of the table at absolute index `args` (on success). On failure the caller resets the stack.
static Fail build(lua_State* L, int ca, int args, int depth) {
    if (depth > kMaxDepth) return F_DEPTH;
    if (!checkstack(L, 12)) return F_STACK;
    createtable(L, 0, 0);
    int res = gettop(L);
    pushnil(L);
    while (next_(L, args)) {                                 // res ... key value
        int v = gettop(L);
        int t = type(L, v);
        if (t == T_USERDATA && is_placeholder(L, v)) {
            getfield(L, v, "__eval");                        // engine: value["__eval"] (gettable)
            if (!iscfunction(L, -1)) return F_NOTC;
            pushvalue(L, v);
            pushvalue(L, ca);
            if (engPcall(L, 2, 1) != 0) return F_EVAL;      // engine: luabind call through the same wrapper
            getfield(L, GLOBALS, "_radiant_ai_INVALID_PLACEHOLDER");
            int inv = equal(L, -1, -2);
            settop(L, -2);
            if (inv) return F_INVALID;
            pushvalue(L, v - 1);                             // key
            insert(L, -2);                                   // key r
            settable(L, res);
            InterlockedIncrement64(&sPh);
        } else if (t == T_TABLE) {
            getfield(L, v, "__type");                        // engine: value["__type"] (gettable)
            bool plain = type(L, -1) == T_NIL;
            settop(L, -2);
            pushvalue(L, v - 1);                             // key
            if (plain) {
                Fail f = build(L, ca, v, depth + 1);         // engine: recurse first, then assign
                if (f != OK) return f;
            } else {
                pushvalue(L, v);
            }
            settable(L, res);
        } else {
            pushvalue(L, v - 1);
            pushvalue(L, v);
            settable(L, res);
        }
        settop(L, v - 1);                                    // keep the key for next()
    }
    return OK;
}

// verify: deep compare of the two results (iteration order included)
static bool same_value(lua_State* L, int a, int b, int depth);
static bool same_table(lua_State* L, int a, int b, int depth) {
    if (depth > kMaxDepth + 2 || !checkstack(L, 8)) return false;
    int base = gettop(L);
    pushnil(L);                                              // base+1: current key of b
    pushnil(L);                                              // base+2: current key of a (consumed by next)
    for (;;) {
        if (!next_(L, a)) {                                  // a exhausted (key popped): b must be exhausted too
            pushvalue(L, base + 1);
            bool done = next_(L, b) == 0;
            settop(L, base);
            return done;
        }
        // base+2 key a, base+3 value a
        pushvalue(L, base + 1);
        if (!next_(L, b)) { settop(L, base); return false; }
        // base+4 key b, base+5 value b
        bool ok = rawequal(L, base + 2, base + 4) && same_value(L, base + 3, base + 5, depth + 1);
        if (!ok) { settop(L, base); return false; }
        pushvalue(L, base + 4);
        replace(L, base + 1);                                // b's key advances
        settop(L, base + 2);                                 // keep a's key for next(a)
    }
}
static bool is_nan_pair(lua_State* L, int a, int b) {
    if (!vOk || type(L, a) != T_NUMBER || type(L, b) != T_NUMBER) return false;
    double x = tonumber_(L, a), y = tonumber_(L, b);
    return x != x && y != y;                                 // NaN is never rawequal to itself, but it is the same value
}
static bool same_value(lua_State* L, int a, int b, int depth) {
    if (rawequal(L, a, b)) return true;
    int ta = type(L, a), tb = type(L, b);
    if (ta != tb) return false;
    if (ta == T_NUMBER && is_nan_pair(L, a, b)) { InterlockedIncrement64(&sNan); return true; }
    if (ta == T_TABLE) {                                     // two different tables: both must be copies (no metatable
        bool ma = getmetatable(L, a) != 0;                   // each, or the same one) with the same content
        bool mb = getmetatable(L, b) != 0;
        bool mt_ok = (!ma && !mb) || (ma && mb && rawequal(L, -1, -2));
        settop(L, -1 - (ma ? 1 : 0) - (mb ? 1 : 0));
        return mt_ok && same_table(L, a, b, depth);
    }
    if (ta == T_USERDATA) {
        if (equal(L, a, b)) return true;
        // two different userdata of the same type: an __eval that returns a fresh wrapper on every call (both paths
        // then hold different wrappers of the same object). Counted, not a mismatch; different types are a mismatch.
        bool ma = getmetatable(L, a) != 0;
        bool mb = getmetatable(L, b) != 0;
        bool same = ma && mb && rawequal(L, -1, -2);
        settop(L, -1 - (ma ? 1 : 0) - (mb ? 1 : 0));
        if (same) InterlockedIncrement64(&sUdNotEqual);
        return same;
    }
    return false;                                            // numbers / strings / booleans: rawequal decides
}

// ---- verify v2: compare guided by the argument template ------------------------------------------------------------
// Verify runs BOTH paths, so every placeholder is evaluated twice. Some placeholders are not pure: ai.CALL(fn, ...)
// calls a Lua function at evaluation time, e.g. ai.CALL(rng.get_int, ...) draws a new random number and
// ai.CALL(make_..._predicate, ...) builds a new closure each time. Their two values legitimately differ (with ai_rp=1
// each placeholder is evaluated once, in the engine's order). So a position filled by a placeholder only counts as
// "impure" when the two values differ; everything else must be identical: the keys, their iteration order, every value
// copied from the template (rawequal, NaN = NaN), and every copied sub-table (recursively, by the same rules).
struct VCtx { int impure; bool mismatch; char what[480]; };

static void val_repr(lua_State* L, int v, char* out, size_t n) {
    int t = type(L, v);
    if (t == T_STRING) snprintf(out, n, "\"%.48s\"", tolstring_(L, v, nullptr));
    else if (t == T_NUMBER) snprintf(out, n, "%.17g", tonumber_(L, v));
    else if (t == T_BOOLEAN) snprintf(out, n, "%s", toboolean_(L, v) ? "true" : "false");
    else if (t == T_NIL) snprintf(out, n, "nil");
    else if (t == T_FUNCTION) snprintf(out, n, "%s function %p", iscfunction(L, v) ? "C" : "Lua", topointer(L, v));
    else snprintf(out, n, "%s %p", typename_(L, t), topointer(L, v));
}
static void key_path(lua_State* L, int k, const char* base, char* out, size_t n) {
    int t = type(L, k);
    if (t == T_STRING) snprintf(out, n, "%s.%.40s", base, tolstring_(L, k, nullptr));
    else if (t == T_NUMBER) snprintf(out, n, "%s[%.17g]", base, tonumber_(L, k));
    else snprintf(out, n, "%s[%s %p]", base, typename_(L, t), topointer(L, k));
}
static void v_mismatch(lua_State* L, VCtx& c, const char* p, const char* what, int fv, int ev) {
    c.mismatch = true;
    if (c.what[0]) return;
    char a[112], b[112];
    val_repr(L, fv, a, sizeof a);
    val_repr(L, ev, b, sizeof b);
    snprintf(c.what, sizeof c.what, "%s: %s (fast %s, engine %s)", p, what, a, b);
}

// t = template, f = fast result, e = engine result (absolute indices); restores the stack
static void vcmp(lua_State* L, int t, int f, int e, const char* path, int depth, VCtx& c) {
    if (c.mismatch) return;
    if (depth > kMaxDepth + 2 || !checkstack(L, 12)) {
        c.mismatch = true;
        snprintf(c.what, sizeof c.what, "%s: too deep to compare", path);
        return;
    }
    int base = gettop(L);
    bool keysDiffer = false;                                 // a placeholder gave nil in one evaluation only
    char p[200];
    pushnil(L);
    while (next_(L, t)) {                                    // base+1 key, base+2 template value
        int k = base + 1, v = base + 2, fv = base + 3, ev = base + 4;
        pushvalue(L, k); rawget_(L, f);
        pushvalue(L, k); rawget_(L, e);
        key_path(L, k, path, p, sizeof p);
        int tt = type(L, v);
        if (tt == T_USERDATA && is_placeholder(L, v)) {
            if (!same_value(L, fv, ev, depth + 1)) {
                if ((type(L, fv) == T_NIL) != (type(L, ev) == T_NIL)) keysDiffer = true;
                c.impure++;
                LONG64 n = InterlockedIncrement64(&sImpure);
                if (n <= 10) {
                    char a[112], b[112];
                    val_repr(L, fv, a, sizeof a);
                    val_repr(L, ev, b, sizeof b);
                    logf("ai_rp VERIFY: placeholder at %s gave different values in the two evaluations (not pure, "
                         "e.g. ai.CALL): fast %s, engine %s", p, a, b);
                }
            }
        } else if (tt == T_TABLE && !rawequal(L, fv, v)) {   // plain sub-table: each result holds its own copy
            if (type(L, fv) != T_TABLE || type(L, ev) != T_TABLE || rawequal(L, fv, ev))
                v_mismatch(L, c, p, "copied sub-table expected in both", fv, ev);
            else
                vcmp(L, v, fv, ev, p, depth + 1, c);
        } else if (!rawequal(L, fv, ev) && !is_nan_pair(L, fv, ev)) {
            v_mismatch(L, c, p, "copied value differs", fv, ev);
        }
        settop(L, base + 1);                                 // keep the key for next()
        if (c.mismatch) { settop(L, base); return; }
    }
    for (int which = 0; which < 2; which++) {                // no key outside the template
        pushnil(L);
        while (next_(L, which ? e : f)) {                    // base+1 key, base+2 value
            pushvalue(L, base + 1);
            rawget_(L, t);
            bool known = type(L, -1) != T_NIL;
            settop(L, base + 1);
            if (!known) {
                key_path(L, base + 1, path, p, sizeof p);
                c.mismatch = true;
                snprintf(c.what, sizeof c.what, "%s: key only in the %s result", p, which ? "engine" : "fast");
                settop(L, base);
                return;
            }
        }
    }
    pushnil(L);                                              // base+1: current key of e
    pushnil(L);                                              // base+2: current key of f
    bool ordered;
    for (;;) {                                               // iteration order (visible to Lua code)
        if (!next_(L, f)) { pushvalue(L, base + 1); ordered = next_(L, e) == 0; break; }
        pushvalue(L, base + 1);
        if (!next_(L, e)) { ordered = false; break; }
        if (!rawequal(L, base + 2, base + 4)) { ordered = false; break; }
        pushvalue(L, base + 4);
        replace(L, base + 1);
        settop(L, base + 2);
    }
    settop(L, base);
    if (!ordered && !keysDiffer) {                           // (with an impure nil the key sets differ: not counted)
        c.mismatch = true;
        snprintf(c.what, sizeof c.what, "%s: same keys and values, different iteration order", path);
    }
}

static int hk_replace_placeholders(lua_State* L) {
    InterlockedIncrement64(&sCalls);
    int top = gettop(L);
    const void* mt = nullptr;
    if (type(L, 1) == T_USERDATA && getmetatable(L, 1)) { mt = topointer(L, -1); settop(L, -2); }
    if (!mt || !ca_known(mt) || type(L, 2) != T_TABLE) {
        InterlockedIncrement64(&sFbUnknown);
        int n = rpOrig(L);                                   // the engine converts / rejects argument 1 itself
        if (mt) ca_learn(mt);                                // reached only if the engine accepted it
        return n;
    }
    Fail f = build(L, 1, 2, 0);
    if (f != OK) {
        settop(L, top);
        switch (f) {
            case F_EVAL: InterlockedIncrement64(&sFbEval); break;
            case F_INVALID: InterlockedIncrement64(&sFbInvalid); break;
            case F_NOTC: InterlockedIncrement64(&sFbNotC); break;
            case F_DEPTH: InterlockedIncrement64(&sFbDepth); break;
            default: InterlockedIncrement64(&sFbStack); break;
        }
        return rpOrig(L);
    }
    InterlockedIncrement64(&sFast);
    if (rpMode == 2) {                                       // verify: engine result wins
        int fast = gettop(L);
        int n = rpOrig(L);
        if (n == 1 && gettop(L) == fast + 1) {
            LONG64 nr = InterlockedIncrement64(&sVerified);
            VCtx c;
            c.impure = 0; c.mismatch = false; c.what[0] = 0;
            if (vOk && type(L, fast + 1) == T_TABLE) vcmp(L, 2, fast, fast + 1, "args", 0, c);
            else c.mismatch = !same_value(L, fast, fast + 1, 0);
            if (c.mismatch) {
                LONG64 m = InterlockedIncrement64(&sMismatch);
                if (m <= 20) logf("ai_rp VERIFY: result #%lld differs from the engine's: %s", (long long)nr, c.what);
            }
            remove_(L, fast);
            return 1;
        }
        return n;
    }
    return 1;
}

static const Site kSiteReplacePlaceholders = { 0x10BD290, {0x48,0x8B,0xC4,0x57,0x48,0x81,0xEC,0x90,0x00,0x00,0x00,0x48,0xC7,0x40,0xF0,0xFE}, 11,
                                               "ai _radiant_ai_replace_placeholders" };
static const uint32_t kRvaEngLuaPcall = 0x10D6240;

static void install(HMODULE eng, HMODULE lua, int mode) {
    rpMode = mode;
    if (mode <= 0) return;
#define AIF_GET(var, T, name) var = (T)GetProcAddress(lua, name); if (!var) { logf("ai_rp: lua export %s missing, off", name); return; }
    AIF_GET(gettop, l_gettop_t, "lua_gettop") AIF_GET(settop, l_settop_t, "lua_settop") AIF_GET(type, l_type_t, "lua_type")
    AIF_GET(next_, l_next_t, "lua_next") AIF_GET(pushnil, l_pushnil_t, "lua_pushnil") AIF_GET(pushvalue, l_pushvalue_t, "lua_pushvalue")
    AIF_GET(getfield, l_getfield_t, "lua_getfield") AIF_GET(settable, l_settable_t, "lua_settable")
    AIF_GET(createtable, l_createtable_t, "lua_createtable") AIF_GET(touserdata, l_touserdata_t, "lua_touserdata")
    AIF_GET(getmetatable, l_getmetatable_t, "lua_getmetatable") AIF_GET(rawequal, l_rawequal_t, "lua_rawequal")
    AIF_GET(equal, l_equal_t, "lua_equal") AIF_GET(insert, l_insert_t, "lua_insert") AIF_GET(remove_, l_remove_t, "lua_remove")
    AIF_GET(replace, l_replace_t, "lua_replace")
    AIF_GET(checkstack, l_checkstack_t, "lua_checkstack") AIF_GET(iscfunction, l_iscfunction_t, "lua_iscfunction")
    AIF_GET(topointer, l_topointer_t, "lua_topointer")
#undef AIF_GET
    rawget_ = (l_rawget_t)GetProcAddress(lua, "lua_rawget");
    tonumber_ = (l_tonumber_t)GetProcAddress(lua, "lua_tonumber");
    toboolean_ = (l_toboolean_t)GetProcAddress(lua, "lua_toboolean");
    tolstring_ = (l_tolstring_t)GetProcAddress(lua, "lua_tolstring");
    typename_ = (l_typename_t)GetProcAddress(lua, "lua_typename");
    vOk = rawget_ && tonumber_ && toboolean_ && tolstring_ && typename_;
    if (mode == 2 && !vOk) logf("ai_rp: verify helpers missing, plain deep compare");
    engPcall = (eng_pcall_t)((uint8_t*)eng + kRvaEngLuaPcall);
    void* tramp = install_hook((uint8_t*)eng + kSiteReplacePlaceholders.rva, kSiteReplacePlaceholders.expect, kSiteReplacePlaceholders.stolen,
                               (void*)hk_replace_placeholders, kSiteReplacePlaceholders.name, (void**)&rpOrig);
    logf("ai_rp (compound-action placeholder replacement): %s", tramp ? (mode == 2 ? "VERIFY" : "ON") : "OFF (hook failed)");
    if (!tramp) rpMode = 0;
}

static void summary(FILE* f) {
    fprintf(f, "ai_rp\t%d\nai_rp_calls\t%lld\nai_rp_fast\t%lld\nai_rp_placeholders\t%lld\nai_rp_fallback_unknown_arg\t%lld\n"
               "ai_rp_fallback_eval_error\t%lld\nai_rp_fallback_invalid\t%lld\nai_rp_fallback_not_c\t%lld\nai_rp_fallback_depth\t%lld\n"
               "ai_rp_fallback_stack\t%lld\nai_rp_verified\t%lld\nai_rp_mismatches\t%lld\nai_rp_userdata_not_equal\t%lld\n"
               "ai_rp_impure_placeholder_values\t%lld\nai_rp_nan_pairs\t%lld\n",
            rpMode, (long long)sCalls, (long long)sFast, (long long)sPh, (long long)sFbUnknown, (long long)sFbEval, (long long)sFbInvalid,
            (long long)sFbNotC, (long long)sFbDepth, (long long)sFbStack, (long long)sVerified, (long long)sMismatch, (long long)sUdNotEqual,
            (long long)sImpure, (long long)sNan);
}
}  // namespace aif
