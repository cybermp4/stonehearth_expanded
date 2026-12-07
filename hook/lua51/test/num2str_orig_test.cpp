// num2str_orig_test.cpp - number -> string of our Lua DLL against the game's ORIGINAL DLL, byte for byte: lua_pushnumber +
// lua_tolstring in both (luaV_tostring -> lua_number2str = sprintf("%.14g"), or the lua_fastpaths bit-4 integer path in
// ours). The original links the static UCRT of VS 2015 (linker 14.0, built 2018): exact digits, an exact decimal tie
// rounded half away from zero. The UCRT of today's SDK (since 10.0.19041) rounds a tie half to even, so build_lua.cmd links
// legacy_stdio_float_rounding.obj for the original's rule.
//   num2str_orig_test.exe <original dll> <our dll> [quick] [ties] [mask <n>]
//     quick: small samples (seconds); ties: T + M only (no N sweep); mask: lua_fastpaths of our dll (default 4)
//   build like the dll's CRT: cl /std:c++17 /EHsc /O2 /MT num2str_orig_test.cpp /link legacy_stdio_float_rounding.obj
// Which doubles %.14g rounds as an exact tie: those whose exact decimal value has 15 significant digits, the last a 5:
// x = D * 10^k, D a 15-digit odd multiple of 5. k >= 0: an integer with exactly k factors 2, a double only if
// ulp(x) <= 2^k: k = 0, 1, 2, and k = 2 only below 2^55 (T1..T3). k = -j < 0: a double only if 5^j divides D, so
// x = M / 2^j with M odd, 10^14 <= M * 5^j < 10^15, j = 1..21 (T4). Nothing else (no subnormal, nothing above 2^55).
//   T1 15-digit integers ending in 5     x = 10 q + 5      q in [1e13, 1e14)
//   T2 16-digit integers ending in 50    x = 100 q + 50    q in [1e13, 1e14)
//   T3 17-digit integers ending in 500   x = 1000 q + 500  x < 2^55; T3b above 2^55 (the nearest doubles: non-ties)
//   T4 M / 2^j: every M for j = 9..21 (2.9e8 ties), runs + random M for j = 1..8 (j = 1: the x.5 values below 1e14)
//   T1..T3 and T4 for j <= 8: runs of 2^22 consecutive ties at both ends of the range and around every tenth of it, plus
//   random ones; every tie with both signs and its neighbours one and two ulps each way (the closest non-ties)
//   T5 +-2^20 consecutive doubles around +-m * 10^k (k = 14..17, m = 1..9)
//   T6 near ties: 15-digit decimal ties D * 10^k (D ending in 5, k = -44..2) that are no double: the nearest double
//      (strtod) and two ulps each way, both signs - the values where rounding to 17 digits first would carry into the 15th
// N  the num2str_test.cpp sweep again (A1..A5: same generators, seeds and thread split): 6.3e9 values
// M  mutants: %.14g formatters made here from exact digits (sprintf "%.40e") with a wrong tie rule; M0 (the right rule)
//    must give the original's bytes on the mutant set (T1..T4, T6 samples with +-1 ulp), every other one must differ:
//    M1 half to even (today's UCRT),
//    M2 17 digits first, then 14 (the pre-2015 CRT's double rounding), M3 half toward +inf (negative ties toward zero),
//    M4 the right rule for integers only, M5 a tie found with floating point (frac(|x| * 10^(13 - X)) == 0.5)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <cmath>
#include <cfloat>
#include <atomic>
#include <thread>
#include <vector>
#include <functional>

struct lua_State;
struct Api {
    HMODULE h = nullptr;
    lua_State* (*newstate)(void) = nullptr;
    void (*close)(lua_State*) = nullptr;
    void (*settop)(lua_State*, int) = nullptr;
    void (*pushnumber)(lua_State*, double) = nullptr;
    const char* (*tolstring)(lua_State*, int, size_t*) = nullptr;
    int (*fpset)(int) = nullptr;
    bool load(const char* path) {
        h = LoadLibraryA(path);
        if (!h) return false;
        newstate = (lua_State* (*)(void))GetProcAddress(h, "luaL_newstate");
        close = (void (*)(lua_State*))GetProcAddress(h, "lua_close");
        settop = (void (*)(lua_State*, int))GetProcAddress(h, "lua_settop");
        pushnumber = (void (*)(lua_State*, double))GetProcAddress(h, "lua_pushnumber");
        tolstring = (const char* (*)(lua_State*, int, size_t*))GetProcAddress(h, "lua_tolstring");
        fpset = (int (*)(int))GetProcAddress(h, "radiant_fastpaths_set");
        return newstate && close && settop && pushnumber && tolstring;
    }
};
static Api g_orig, g_ours;

struct Cnt { long long n = 0, bad = 0, mut[6] = {}; char pad[64]; };
static Cnt g_cnt[16];
static std::atomic<int> g_printed{0};
static long long g_total_n, g_total_bad;

struct Pair {
    lua_State* o; lua_State* m;
    Pair() : o(g_orig.newstate()), m(g_ours.newstate()) {}
    ~Pair() { g_orig.close(o); g_ours.close(m); }
};

static void show(const char* what, double x, const char* a, size_t la, const char* b, size_t lb) {
    if (g_printed.fetch_add(1) < 30) {
        uint64_t bits; memcpy(&bits, &x, 8);
        printf("MISMATCH %s: bits %016llx (%.17g): original \"%.*s\" ours \"%.*s\"\n", what, (unsigned long long)bits, x, (int)la, a, (int)lb, b);
    }
}

// one value through both dlls
static inline void one(Pair& p, Cnt& c, double x, const char* what) {
    size_t lo = 0, lm = 0;
    g_orig.pushnumber(p.o, x);
    const char* so = g_orig.tolstring(p.o, -1, &lo);
    g_ours.pushnumber(p.m, x);
    const char* sm = g_ours.tolstring(p.m, -1, &lm);
    c.n++;
    if (lo != lm || memcmp(so, sm, lo) != 0) { c.bad++; show(what, x, so, lo, sm, lm); }
    g_orig.settop(p.o, 0);
    g_ours.settop(p.m, 0);
}

// a tie: both signs, and its neighbours nb ulps each way
static inline void tie(Pair& p, Cnt& c, double t, int nb, const char* what) {
    for (int s = 0; s < 2; s++) {
        double x = s ? -t : t, lo = x, hi = x;
        one(p, c, x, what);
        for (int k = 0; k < nb; k++) { lo = std::nextafter(lo, -INFINITY); hi = std::nextafter(hi, INFINITY); one(p, c, lo, what); one(p, c, hi, what); }
    }
}

static uint64_t splitmix(uint64_t& s) { uint64_t z = (s += 0x9E3779B97F4A7C15ull); z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull; z = (z ^ (z >> 27)) * 0x94D049BB133111EBull; return z ^ (z >> 31); }
static double from_bits(uint64_t b) { double x; memcpy(&x, &b, 8); return x; }
static double rand_int53(uint64_t& s) {   // = num2str_test.cpp
    uint64_t r = splitmix(s); int len = (int)(r % 54); uint64_t m = len ? (splitmix(s) >> (64 - len)) : 0;
    double x = (double)m; return (r >> 63) ? -x : x;
}
static const int T = 16;
static void par(long long n, const std::function<void(long long, long long, int)>& body) {   // = num2str_test.cpp
    std::vector<std::thread> ts;
    for (int t = 0; t < T; t++) {
        long long a = n * t / T, b = n * (t + 1) / T;
        ts.emplace_back([=, &body] { body(a, b, t); });
    }
    for (auto& th : ts) th.join();
}
static void a5_values(std::vector<double>& v) {   // = num2str_test.cpp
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

// ---- mutants: %.14g from the exact digits with a chosen tie rule (mode 0 = the original's)
static int fmt14(char* out, double x, int mode) {
    if (!std::isfinite(x)) return snprintf(out, 64, "%.14g", x);
    if (x == 0) return snprintf(out, 64, "%s", std::signbit(x) ? "-0" : "0");
    char e[96]; snprintf(e, sizeof(e), "%.40e", x);
    const char* p = e; bool neg = false;
    if (*p == '-') { neg = true; p++; }
    char d[48]; int nd = 0;
    d[nd++] = *p; p += 2;
    while (*p != 'e') d[nd++] = *p++;
    int X = atoi(p + 1);
    bool rest = false;
    for (int i = 15; i < nd; i++) if (d[i] != '0') { rest = true; break; }
    int d15 = d[14] - '0', odd = (d[13] - '0') & 1;
    bool even_up = d15 > 5 || (d15 == 5 && (rest || odd));
    bool up = false;
    switch (mode) {
    case 0: up = d15 >= 5; break;                                   // half away from zero (the digits after the 5 do not matter)
    case 1: up = even_up; break;
    case 2: { int v = (d[14] - '0') * 100 + (d[15] - '0') * 10 + (d[16] - '0') + (d[17] >= '5'); up = v >= 500; break; }
    case 3: up = d15 > 5 || (d15 == 5 && (rest || !neg)); break;
    case 4: up = std::floor(x) == x ? d15 >= 5 : even_up; break;
    case 5: { double s = std::fabs(x) * std::pow(10.0, 13 - X); up = (s - std::floor(s) == 0.5) ? true : even_up; break; }
    }
    char r[16]; memcpy(r, d, 14);
    if (up) {
        int i = 13;
        while (i >= 0 && r[i] == '9') { r[i] = '0'; i--; }
        if (i < 0) { r[0] = '1'; X++; } else r[i]++;
    }
    int last = 13;
    while (last > 0 && r[last] == '0') last--;
    char* o = out;
    if (neg) *o++ = '-';
    if (X < -4 || X >= 14) {
        *o++ = r[0];
        if (last > 0) { *o++ = '.'; memcpy(o, r + 1, (size_t)last); o += last; }
        o += sprintf(o, "e%c%02d", X < 0 ? '-' : '+', X < 0 ? -X : X);
    } else if (X >= 0) {
        for (int i = 0; i <= X; i++) *o++ = r[i];
        if (last > X) { *o++ = '.'; for (int i = X + 1; i <= last; i++) *o++ = r[i]; }
    } else {
        *o++ = '0'; *o++ = '.';
        for (int i = 0; i < -X - 1; i++) *o++ = '0';
        for (int i = 0; i <= last; i++) *o++ = r[i];
    }
    *o = 0;
    return (int)(o - out);
}
static std::atomic<int> g_mutShown[6];
static inline void mut_one(Pair& p, Cnt& c, double x) {
    size_t lo = 0;
    g_orig.pushnumber(p.o, x);
    const char* so = g_orig.tolstring(p.o, -1, &lo);
    char f[64];
    c.n++;
    for (int m = 0; m < 6; m++) {
        int n = fmt14(f, x, m);
        if ((size_t)n != lo || memcmp(f, so, lo) != 0) {
            c.mut[m]++;
            if (g_mutShown[m].fetch_add(1) < 2) printf("  M%d differs: %.17g original \"%.*s\" M%d \"%s\"\n", m, x, (int)lo, so, m, f);
        }
    }
    g_orig.settop(p.o, 0);
}

// ---- the tie sets (visit(p, c, t) is called for every tie t > 0)
using Visit = std::function<void(Pair&, Cnt&, double)>;
// R consecutive q from 11 places in [lo, hi) + nr random q; x = mul * q + add
static void int_ties(uint64_t lo, uint64_t hi, uint64_t mul, uint64_t add, long long R, long long nr, uint64_t seed, const Visit& v) {
    std::vector<uint64_t> starts = { lo, hi - (uint64_t)R };
    for (int m = 1; m <= 9; m++) starts.push_back(lo + (hi - lo) / 10 * m - (uint64_t)R / 2);
    long long nruns = (long long)starts.size() * R;
    par(nruns + nr, [&](long long a, long long b, int t) {
        Pair p; uint64_t s = seed * (t + 1);
        for (long long i = a; i < b; i++) {
            uint64_t q = i < nruns ? starts[(size_t)(i / R)] + (uint64_t)(i % R) : lo + splitmix(s) % (hi - lo);
            v(p, g_cnt[t], (double)(mul * q + add));
        }
    });
}
// M / 2^j, M odd, 1e14 <= M * 5^j < 1e15: all of them (R < 0), or R consecutive from 11 places + nr random
static void frac_ties(int j, long long R, long long nr, const Visit& v) {
    uint64_t p5 = 1; for (int i = 0; i < j; i++) p5 *= 5;
    uint64_t mlo = (100000000000000ull + p5 - 1) / p5, mhi = (1000000000000000ull + p5 - 1) / p5;   // M in [mlo, mhi)
    uint64_t first = mlo | 1, count = mhi > first ? (mhi - first + 1) / 2 : 0;   // odd M = first + 2 i, i < count
    if (count == 0) return;
    if (R < 0 || (uint64_t)(11 * R + nr) >= count) {
        par((long long)count, [&](long long a, long long b, int t) { Pair p; for (long long i = a; i < b; i++) v(p, g_cnt[t], std::ldexp((double)(first + 2 * (uint64_t)i), -j)); });
        return;
    }
    std::vector<uint64_t> starts = { 0, count - (uint64_t)R };
    for (int m = 1; m <= 9; m++) starts.push_back(count / 10 * m - (uint64_t)R / 2);
    long long nruns = (long long)starts.size() * R;
    par(nruns + nr, [&](long long a, long long b, int t) {
        Pair p; uint64_t s = 0xF4F4ull * (uint64_t)j * (t + 1);
        for (long long i = a; i < b; i++) {
            uint64_t k = i < nruns ? starts[(size_t)(i / R)] + (uint64_t)(i % R) : splitmix(s) % count;
            v(p, g_cnt[t], std::ldexp((double)(first + 2 * k), -j));
        }
    });
}
// the double nearest to a random 15-digit decimal tie D * 10^k (D ending in 5, k = -44..2): mostly no exact tie
static void near_ties(long long nr, uint64_t seed, const Visit& v) {
    par(nr, [&](long long a, long long b, int t) {
        Pair p; uint64_t s = seed * (t + 1); char buf[48];
        for (long long i = a; i < b; i++) {
            unsigned long long d = 100000000000005ull + 10 * (splitmix(s) % 90000000000000ull);
            int k = (int)(splitmix(s) % 47) - 44;
            snprintf(buf, sizeof(buf), "%llue%d", d, k);
            v(p, g_cnt[t], strtod(buf, nullptr));
        }
    });
}
static void sum(const char* what, DWORD t0) {
    long long n = 0, bad = 0;
    for (Cnt& c : g_cnt) { n += c.n; bad += c.bad; c.n = 0; c.bad = 0; }
    g_total_n += n; g_total_bad += bad;
    printf("%-58s %13lld values, %lld differ (%.0f s)\n", what, n, bad, (GetTickCount() - t0) / 1000.0);
    fflush(stdout);
}

int main(int argc, char** argv) {
    if (argc < 3) { printf("usage: num2str_orig_test <original dll> <our dll> [quick] [ties] [mask <n>]\n"); return 2; }
    bool quick = false, tiesOnly = false; int mask = 4;
    for (int i = 3; i < argc; i++) {
        if (!strcmp(argv[i], "quick")) quick = true;
        else if (!strcmp(argv[i], "ties")) tiesOnly = true;
        else if (!strcmp(argv[i], "mask") && i + 1 < argc) mask = atoi(argv[++i]);
    }
    SetPriorityClass(GetCurrentProcess(), BELOW_NORMAL_PRIORITY_CLASS);
    SetEnvironmentVariableA("RADIANT_LUA_FASTPATHS", nullptr);   // the mask comes from radiant_fastpaths_set only
    if (!g_orig.load(argv[1]) || !g_ours.load(argv[2])) { printf("cannot load %s / %s\n", argv[1], argv[2]); return 2; }
    if (g_orig.h == g_ours.h) { printf("both paths loaded the same module\n"); return 2; }
    if (g_orig.fpset) printf("note: the 'original' has radiant_fastpaths_set - not the game's original dll?\n");
    if (g_ours.fpset) g_ours.fpset(mask);
    printf("original %s\nours     %s (lua_fastpaths %d)\n", argv[1], argv[2], g_ours.fpset ? mask : -1);
    DWORD t0 = GetTickCount();

    // ---- M: mutants on a small tie set (+ neighbours), against the original's output
    {
        Visit mv = [](Pair& p, Cnt& c, double t) {
            for (int s = 0; s < 2; s++) {
                double x = s ? -t : t;
                mut_one(p, c, x); mut_one(p, c, std::nextafter(x, -INFINITY)); mut_one(p, c, std::nextafter(x, INFINITY));
            }
        };
        long long R = 1 << 10, nr = 20000;
        int_ties(10000000000000ull, 100000000000000ull, 10, 5, R, nr, 0x1111, mv);
        int_ties(10000000000000ull, 100000000000000ull, 100, 50, R, nr, 0x2222, mv);
        int_ties(10000000000000ull, 36028797018964ull, 1000, 500, R, nr, 0x3333, mv);
        for (int j = 1; j <= 21; j++) frac_ties(j, R / 4, nr / 4, mv);
        near_ties(nr * 5, 0x6666, mv);
        long long n = 0, m[6] = {};
        for (Cnt& c : g_cnt) { n += c.n; for (int i = 0; i < 6; i++) { m[i] += c.mut[i]; c.mut[i] = 0; } c.n = 0; }
        static const char* name[6] = { "M0 half away from zero (the original's rule)", "M1 half to even", "M2 17 digits, then 14",
                                       "M3 half toward +inf", "M4 right rule for integers only", "M5 tie found in floating point" };
        bool ok = m[0] == 0;
        for (int i = 0; i < 6; i++) {
            bool want = i == 0 ? m[i] == 0 : m[i] > 0;
            if (i > 0) ok = ok && want;
            printf("%-48s %9lld of %lld differ from the original -> %s\n", name[i], m[i], n, i == 0 ? (want ? "PASS (must match)" : "FAIL (must match)") : (want ? "caught" : "NOT CAUGHT"));
        }
        if (!ok) g_total_bad++;
        printf("mutants: %s (%.0f s)\n", ok ? "M0 matches, M1..M5 caught" : "FAILED", (GetTickCount() - t0) / 1000.0);
        fflush(stdout);
    }

    // ---- T: ties (and neighbours) through both dlls
    {
        long long R = quick ? (1 << 12) : (1 << 22), nr = quick ? 100000 : 100000000;
        Visit v2 = [](Pair& p, Cnt& c, double t) { tie(p, c, t, 2, "T"); };
        int_ties(10000000000000ull, 100000000000000ull, 10, 5, R, nr, 0xA1, v2);
        sum("T1 15-digit integers ending in 5 (+-, +-1/2 ulps)", t0);
        int_ties(10000000000000ull, 100000000000000ull, 100, 50, R, nr, 0xA2, v2);
        sum("T2 16-digit integers ending in 50", t0);
        int_ties(10000000000000ull, 36028797018964ull, 1000, 500, R, nr, 0xA3, v2);
        sum("T3 17-digit integers ending in 500 (< 2^55)", t0);
        int_ties(36028797018964ull, 100000000000000ull, 1000, 500, R / 16, nr / 10, 0xA4, v2);
        sum("T3b the same above 2^55 (nearest doubles: non-ties)", t0);
        for (int j = 1; j <= 21; j++) frac_ties(j, j >= 9 && !quick ? -1 : R / 4, quick ? nr : nr / 10, v2);
        sum(quick ? "T4 M / 2^j, j = 1..21 (sampled)" : "T4 M / 2^j: all for j = 9..21, sampled for j = 1..8", t0);
        std::vector<double> centers;
        for (int k = 14; k <= 17; k++) for (int m = 1; m <= 9; m++) centers.push_back(m * std::pow(10.0, k));
        long long W = quick ? (1 << 12) : (1 << 20);
        par((long long)centers.size() * 2, [&](long long a, long long b, int t) {
            Pair p;
            for (long long i = a; i < b; i++) {
                double c = (i & 1) ? -centers[(size_t)(i / 2)] : centers[(size_t)(i / 2)], lo = c, hi = c;
                one(p, g_cnt[t], c, "T5");
                for (long long k = 0; k < W; k++) { lo = std::nextafter(lo, -INFINITY); hi = std::nextafter(hi, INFINITY); one(p, g_cnt[t], lo, "T5"); one(p, g_cnt[t], hi, "T5"); }
            }
        });
        sum("T5 +-2^20 doubles around +-m * 10^k, k = 14..17", t0);
        near_ties(nr, 0xA6, v2);
        sum("T6 nearest doubles to decimal ties D * 10^k, k = -44..2", t0);
    }

    // ---- N: the num2str_test sweep through both dlls
    if (!tiesOnly) {
        long long r1 = quick ? (1ll << 24) : (1ll << 31);
        par(2 * r1 + 1, [&](long long a, long long b, int t) { Pair p; for (long long i = a; i < b; i++) one(p, g_cnt[t], (double)(i - r1), "A1"); });
        sum("A1 every integer in [-2^31, 2^31]", t0);
        std::vector<double> centers;
        for (int k = 0; k <= 15; k++) centers.push_back(std::pow(10.0, k));
        for (int k = 0; k <= 53; k++) centers.push_back(std::ldexp(1.0, k));
        const long long W = 1 << 17;
        par((long long)centers.size(), [&](long long a, long long b, int t) {
            Pair p;
            for (long long c = a; c < b; c++) for (long long d = -W; d <= W; d++) { double x = centers[(size_t)c] + (double)d; one(p, g_cnt[t], x, "A2"); one(p, g_cnt[t], -x, "A2"); }
        });
        sum("A2 +-2^17 around 10^k and 2^k", t0);
        long long n3 = quick ? 10000000 : 1000000000;
        par(n3, [&](long long a, long long b, int t) { Pair p; uint64_t s = 0xA3A3A3A3ull * (t + 1); for (long long i = a; i < b; i++) one(p, g_cnt[t], rand_int53(s), "A3"); });
        sum("A3 random integers up to 2^53", t0);
        par(n3, [&](long long a, long long b, int t) { Pair p; uint64_t s = 0xA4A4A4A4ull * (t + 1); for (long long i = a; i < b; i++) one(p, g_cnt[t], from_bits(splitmix(s)), "A4"); });
        sum("A4 random 64-bit patterns", t0);
        std::vector<double> v5; a5_values(v5);
        par((long long)v5.size(), [&](long long a, long long b, int t) { Pair p; for (long long i = a; i < b; i++) one(p, g_cnt[t], v5[(size_t)i], "A5"); });
        sum("A5 powers / ulps / x.5 / specials / subnormals", t0);
    }
    printf("%s: %lld values, %lld differ from the original (%.0f s)\n", g_total_bad ? "FAILED" : "PASSED", g_total_n, g_total_bad, (GetTickCount() - t0) / 1000.0);
    return g_total_bad ? 1 : 0;
}
