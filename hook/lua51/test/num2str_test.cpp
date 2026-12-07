// num2str_test.cpp - lua_fastpaths bit 4 (LUAI_FP_NUM2STR): luai_fpint2str (src\lradiant_fast.c, used by lvm.c
// luaV_tostring = tostring, .., lua_tolstring) must give the bytes of sprintf("%.14g") (lua_number2str) for every double
// it accepts, and decline (-1: the caller keeps sprintf) every double that is not an integer of magnitude < 1e14.
// Part A, in this process (the function compiled in from ..\src\lradiant_fast.c; reference = this exe's static-CRT
// sprintf, the same UCRT code as the DLL's - Part B checks that), 16 threads:
//   A1 every integer in [-2^31, 2^31] (4.3e9 values)
//   A2 windows of +-2^17 around +-10^k (k = 0..15) and +-2^k (k = 0..53)
//   A3 1e9 random integers (random bit length 0..53, random sign: uniform in log scale up to 2^53)
//   A4 1e9 random 64-bit patterns (every NaN / inf / subnormal / normal form; accepted ones compared, the rest checked to
//      be exactly the non-integers, |x| >= 1e14, inf and nan by an independent test: floor)
//   A5 +-64 ulps around every +-10^k (k = -30..30) and +-2^k (k = -1074..1023), x.5 ties, +-0, +-inf, NaN payloads,
//      DBL_MIN / DBL_TRUE_MIN / DBL_MAX, 1e7 random subnormals
// Part B, through the DLL (lua_pushnumber + lua_tolstring = luaV_tostring), one lua_State per thread:
//   B1 with radiant_fastpaths_set(4): every integer in [-1e7, 1e7] and 2e7 values from the A2..A5 generators, compared
//      with this exe's sprintf; B2 with the paths off: 2e6 of them through the DLL's own sprintf, compared with this exe's
//      (the reference really is the DLL's CRT). Counters from radiant_fastpaths.
//   num2str_test.exe <lua dll> [quick]   (quick: A1 = [-2^24, 2^24], A3 / A4 = 1e7 each; ~seconds)
//   build with the DLL's tie rule (B compares fractions, ties included, with the DLL's sprintf):
//   cl /std:c++17 /EHsc /O2 /MT num2str_test.cpp /link legacy_stdio_float_rounding.obj
// Mutants (built from ..\src with one change, see RESULTS.md) must FAIL. The original DLL: num2str_orig_test.cpp.
#define RADIANT_LUA
#include "../src/lradiant_fast.c"   // luai_fpint2str (RADIANT_LUA -> RADIANT_LUA_FASTPATHS via luaconf.h)

#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cmath>
#include <cfloat>
#include <atomic>
#include <thread>
#include <vector>
#include <functional>

struct Cnt { long long checked = 0, accepted = 0, declined = 0, bad = 0; char pad[32]; };   // per thread (no shared counter in the loop)
static long long g_checked, g_accepted, g_declined, g_bad;
static Cnt g_cnt[16];
static void sum_counts() { for (Cnt& c : g_cnt) { g_checked += c.checked; g_accepted += c.accepted; g_declined += c.declined; g_bad += c.bad; c = Cnt(); } }
static std::atomic<int> g_badPrinted{0};

static void report_bad(Cnt& c, const char* what, double x, const char* got, const char* want) {
    if (g_badPrinted.fetch_add(1) < 20) {
        uint64_t b; memcpy(&b, &x, 8);
        printf("MISMATCH %s: bits %016llx (%.17g): fast \"%s\" sprintf \"%s\"\n", what, (unsigned long long)b, x, got, want);
    }
    c.bad++;
}

// one value: accepted -> must equal sprintf; declined -> must be a non-integer, |x| >= 1e14, inf or nan
static inline void check(Cnt& c, double x, const char* what) {
    char f[32], r[64];
    int n = luai_fpint2str(f, x);
    bool integral_small = std::isfinite(x) && std::fabs(x) < 1e14 && std::floor(x) == x;
    c.checked++;
    if (n < 0) {
        c.declined++;
        if (integral_small) { snprintf(r, sizeof(r), "%.14g", x); report_bad(c, what, x, "(declined)", r); }
        return;
    }
    c.accepted++;
    snprintf(r, sizeof(r), "%.14g", x);
    if (!integral_small || (size_t)n != strlen(f) || strcmp(f, r) != 0) report_bad(c, what, x, f, r);
}

static uint64_t splitmix(uint64_t& s) { uint64_t z = (s += 0x9E3779B97F4A7C15ull); z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull; z = (z ^ (z >> 27)) * 0x94D049BB133111EBull; return z ^ (z >> 31); }
static double from_bits(uint64_t b) { double x; memcpy(&x, &b, 8); return x; }
static double rand_int53(uint64_t& s) {   // random bit length 0..53, random sign
    uint64_t r = splitmix(s); int len = (int)(r % 54); uint64_t m = len ? (splitmix(s) >> (64 - len)) : 0;
    double x = (double)m; return (r >> 63) ? -x : x;
}
static void par(int threads, long long n, const std::function<void(long long, long long, int)>& body) {
    std::vector<std::thread> ts;
    for (int t = 0; t < threads; t++) {
        long long a = n * t / threads, b = n * (t + 1) / threads;
        ts.emplace_back([=, &body] { body(a, b, t); });
    }
    for (auto& th : ts) th.join();
}
static void a5_values(std::vector<double>& v) {   // the hand-picked set (also used by Part B)
    double sp[] = { 0.0, -0.0, INFINITY, -INFINITY, NAN, -NAN, DBL_MIN, -DBL_MIN, DBL_TRUE_MIN, -DBL_TRUE_MIN, DBL_MAX, -DBL_MAX,
                    1e14, -1e14, 99999999999999.0, -99999999999999.0, 99999999999999.5, 1e14 - 1, 1e14 + 1, 0.5, -0.5, 1.5, 2.5,
                    1e15, 1e16, 9007199254740992.0, 9007199254740993.0, 4503599627370495.5, 1e-5, 0.1, 123456789012345.0 };
    for (double x : sp) v.push_back(x);
    uint64_t nanb[] = { 0x7FF0000000000001ull, 0x7FF8000000000000ull, 0x7FFFFFFFFFFFFFFFull, 0xFFF0000000000001ull, 0xFFF8000000000000ull,
                        0xFFFFFFFFFFFFFFFFull, 0x7FF4000000000000ull, 0xFFF4000000000123ull };
    for (uint64_t b : nanb) v.push_back(from_bits(b));
    for (int k = -30; k <= 30; k++) {
        double c = std::pow(10.0, k);
        for (int sg = 0; sg < 2; sg++) {
            double x = sg ? -c : c, lo = x, hi = x;
            v.push_back(x);
            for (int u = 0; u < 64; u++) { lo = std::nextafter(lo, -INFINITY); hi = std::nextafter(hi, INFINITY); v.push_back(lo); v.push_back(hi); }
        }
    }
    for (int k = -1074; k <= 1023; k++) {
        double c = std::ldexp(1.0, k);
        for (int sg = 0; sg < 2; sg++) {
            double x = sg ? -c : c, lo = x, hi = x;
            v.push_back(x);
            for (int u = 0; u < 64; u++) { lo = std::nextafter(lo, -INFINITY); hi = std::nextafter(hi, INFINITY); v.push_back(lo); v.push_back(hi); }
        }
    }
    uint64_t s = 12345;
    for (int i = 0; i < 200000; i++) { double n = std::floor(std::fabs(rand_int53(s)) / 2); v.push_back(n + 0.5); v.push_back(-n - 0.5); }
    for (int i = 0; i < 10000000; i++) { uint64_t m = splitmix(s) & 0x000FFFFFFFFFFFFFull; v.push_back(from_bits(m | (splitmix(s) & 0x8000000000000000ull))); }
}

// ---- Part B: the DLL
struct lua_State;
#define API(ret, name, args) typedef ret (*name##_t) args; static name##_t p_##name;
API(lua_State*, luaL_newstate, (void))
API(void, lua_close, (lua_State*))
API(void, lua_settop, (lua_State*, int))
API(void, lua_pushnumber, (lua_State*, double))
API(const char*, lua_tolstring, (lua_State*, int, size_t*))
typedef int (*fpset_t)(int);
typedef const RadiantFastStats* (*fpstats_t)(void);

static long long dll_compare(const std::vector<double>& vals, long long intlo, long long inthi, int threads, const char* what) {
    std::atomic<long long> bad{0};
    long long nint = inthi - intlo + 1, total = nint + (long long)vals.size();
    par(threads, total, [&](long long a, long long b, int) {
        lua_State* L = p_luaL_newstate();
        char r[64];
        for (long long i = a; i < b; i++) {
            double x = i < nint ? (double)(intlo + i) : vals[(size_t)(i - nint)];
            p_lua_pushnumber(L, x);
            size_t len = 0;
            const char* s = p_lua_tolstring(L, -1, &len);
            snprintf(r, sizeof(r), "%.14g", x);
            if (len != strlen(r) || memcmp(s, r, len) != 0) {
                if (bad.fetch_add(1) < 10) { uint64_t bb; memcpy(&bb, &x, 8); printf("DLL MISMATCH %s: bits %016llx: dll \"%.*s\" sprintf \"%s\"\n", what, (unsigned long long)bb, (int)len, s, r); }
            }
            p_lua_settop(L, 0);
        }
        p_lua_close(L);
    });
    printf("%s: %lld values, %lld mismatches\n", what, total, bad.load());
    return bad.load();
}

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: num2str_test <lua dll> [quick]\n"); return 2; }
    bool quick = argc > 2 && !strcmp(argv[2], "quick");
    const int T = 16;
    DWORD t0 = GetTickCount();
    // A1
    long long r1 = quick ? (1ll << 24) : (1ll << 31);
    par(T, 2 * r1 + 1, [&](long long a, long long b, int t) { for (long long i = a; i < b; i++) check(g_cnt[t], (double)(i - r1), "A1"); });
    sum_counts();
    printf("A1 every integer in [-%lld, %lld]: checked %lld, bad %lld (%.0f s)\n", r1, r1, g_checked, g_bad, (GetTickCount() - t0) / 1000.0);
    // A2
    long long c0 = g_checked;
    std::vector<double> centers;
    for (int k = 0; k <= 15; k++) centers.push_back(std::pow(10.0, k));
    for (int k = 0; k <= 53; k++) centers.push_back(std::ldexp(1.0, k));
    const long long W = 1 << 17;
    par(T, (long long)centers.size(), [&](long long a, long long b, int t) {
        for (long long c = a; c < b; c++) for (long long d = -W; d <= W; d++) { double x = centers[(size_t)c] + (double)d; check(g_cnt[t], x, "A2"); check(g_cnt[t], -x, "A2"); }
    });
    sum_counts();
    printf("A2 windows of +-2^17 around 10^k and 2^k: checked %lld, bad %lld\n", g_checked - c0, g_bad);
    // A3
    c0 = g_checked;
    long long n3 = quick ? 10000000 : 1000000000;
    par(T, n3, [&](long long a, long long b, int t) { uint64_t s = 0xA3A3A3A3ull * (t + 1); for (long long i = a; i < b; i++) check(g_cnt[t], rand_int53(s), "A3"); });
    sum_counts();
    printf("A3 random integers up to 2^53: checked %lld, bad %lld\n", g_checked - c0, g_bad);
    // A4
    c0 = g_checked; long long acc0 = g_accepted;
    par(T, n3, [&](long long a, long long b, int t) { uint64_t s = 0xA4A4A4A4ull * (t + 1); for (long long i = a; i < b; i++) check(g_cnt[t], from_bits(splitmix(s)), "A4"); });
    sum_counts();
    printf("A4 random 64-bit patterns: checked %lld (accepted %lld), bad %lld\n", g_checked - c0, g_accepted - acc0, g_bad);
    // A5
    c0 = g_checked;
    std::vector<double> v5; a5_values(v5);
    par(T, (long long)v5.size(), [&](long long a, long long b, int t) { for (long long i = a; i < b; i++) check(g_cnt[t], v5[(size_t)i], "A5"); });
    sum_counts();
    printf("A5 powers / ulps / ties / specials / subnormals: checked %lld, bad %lld\n", g_checked - c0, g_bad);
    printf("Part A: %lld values, %lld accepted (compared), %lld declined (checked: not a small integer), %lld bad (%.0f s)\n",
           g_checked, g_accepted, g_declined, g_bad, (GetTickCount() - t0) / 1000.0);

    // Part B
    HMODULE dll = LoadLibraryA(argv[1]);
    if (!dll) { printf("cannot load %s\n", argv[1]); return 2; }
    p_luaL_newstate = (luaL_newstate_t)GetProcAddress(dll, "luaL_newstate"); p_lua_close = (lua_close_t)GetProcAddress(dll, "lua_close");
    p_lua_settop = (lua_settop_t)GetProcAddress(dll, "lua_settop"); p_lua_pushnumber = (lua_pushnumber_t)GetProcAddress(dll, "lua_pushnumber");
    p_lua_tolstring = (lua_tolstring_t)GetProcAddress(dll, "lua_tolstring");
    fpset_t fpset = (fpset_t)GetProcAddress(dll, "radiant_fastpaths_set");
    fpstats_t fpstats = (fpstats_t)GetProcAddress(dll, "radiant_fastpaths");
    if (!p_luaL_newstate || !p_lua_close || !p_lua_settop || !p_lua_pushnumber || !p_lua_tolstring) { printf("missing exports\n"); return 2; }
    std::vector<double> vb;
    { uint64_t s = 777; std::vector<double> all; a5_values(all);
      for (long long i = 0; i < (quick ? 2000000 : 20000000); i++) {
          uint64_t r = splitmix(s) % 4;
          vb.push_back(r == 0 ? rand_int53(s) : r == 1 ? from_bits(splitmix(s)) : r == 2 ? all[(size_t)(splitmix(s) % all.size())]
                                : centers[(size_t)(splitmix(s) % centers.size())] + (double)((long long)(splitmix(s) % (2 * W + 1)) - W));
      } }
    long long bad = g_bad;
    if (fpset) fpset(4);
    bad += dll_compare(vb, quick ? -1000000 : -10000000, quick ? 1000000 : 10000000, 12, "B1 dll, number->string fast path on");
    std::vector<double> vb2(vb.begin(), vb.begin() + (ptrdiff_t)(vb.size() / 10));
    if (fpset) fpset(0);
    bad += dll_compare(vb2, -100000, 100000, 12, "B2 dll, paths off (the dll's own sprintf)");
    if (fpstats) {
        const RadiantFastStats* st = fpstats();
        unsigned long long f = st->overflow.n2s_fast, sl = st->overflow.n2s_slow;
        for (int i = 0; i < RFP_SLOTS; i++) { f += st->slot[i].n2s_fast; sl += st->slot[i].n2s_slow; }
        printf("counters: num2str fast %llu, sprintf %llu (%u states dropped to the overflow slot)\n", f, sl, (unsigned)st->dropped);
    }
    printf("%s: %lld bad (%.0f s)\n", bad ? "FAILED" : "PASSED", bad, (GetTickCount() - t0) / 1000.0);
    return bad ? 1 : 0;
}
