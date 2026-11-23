// Offline exactness test for the hook's cube_round_fix (SSE4.1 floor/ceil + truncating int conversion) against the C runtime's
// floor/ceil + (int) cast the engine's 0x34ECC0 uses. Build: cl /O2 /EHsc cube_round_test.cpp ; run: cube_round_test.exe
#include <smmintrin.h>
#include <intrin.h>
#include <cmath>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <limits>
#include <random>
__declspec(noinline) static void ref_round(int* out, const double* in) {   // what the engine does (same compiler, same CRT)
    out[0] = (int)floor(in[0]); out[1] = (int)floor(in[1]); out[2] = (int)floor(in[2]);
    out[3] = (int)ceil(in[3]);  out[4] = (int)ceil(in[4]);  out[5] = (int)ceil(in[5]);
}
static inline void cube_round_fast(int* out, const double* in) {   // copy of the hook's version
    __m128d lo = _mm_floor_pd(_mm_loadu_pd(in));
    __m128d z0 = _mm_floor_sd(_mm_setzero_pd(), _mm_load_sd(in + 2));
    __m128d x1 = _mm_ceil_sd(_mm_setzero_pd(), _mm_load_sd(in + 3));
    __m128d hi = _mm_ceil_pd(_mm_loadu_pd(in + 4));
    __m128i a = _mm_cvttpd_epi32(lo), b = _mm_cvttpd_epi32(hi);
    out[0] = _mm_cvtsi128_si32(a); out[1] = _mm_extract_epi32(a, 1);
    out[2] = _mm_cvttsd_si32(z0);  out[3] = _mm_cvttsd_si32(x1);
    out[4] = _mm_cvtsi128_si32(b); out[5] = _mm_extract_epi32(b, 1);
}
int main() {
    int cpu[4]; __cpuid(cpu, 1);
    if (!((cpu[2] >> 19) & 1)) { printf("no SSE4.1\n"); return 2; }
    const double inf = std::numeric_limits<double>::infinity(), nan = std::numeric_limits<double>::quiet_NaN();
    double edge[] = { 0.0, -0.0, 0.5, -0.5, 1.0, -1.0, 1e-300, -1e-300, 4.9e-324, -4.9e-324, 0.49999999999999994, -0.49999999999999994,
                      2147483647.0, 2147483647.5, 2147483648.0, -2147483648.0, -2147483648.5, -2147483649.0, 4503599627370496.0,
                      -4503599627370496.5, 9.2e18, -9.2e18, 1e300, -1e300, inf, -inf, nan, -nan, 123.999999999, -123.000000001 };
    const int ne = sizeof(edge) / sizeof(edge[0]);
    uint64_t n = 0, bad = 0;
    double in[6]; int r[6], m[6];
    for (int i = 0; i < ne; i++) for (int j = 0; j < ne; j++) {
        for (int k = 0; k < 6; k++) in[k] = (k % 2) ? edge[j] : edge[i];
        ref_round(r, in); cube_round_fast(m, in); n++;
        if (memcmp(r, m, sizeof(r))) { if (bad++ < 10) printf("edge mismatch %g %g\n", edge[i], edge[j]); }
    }
    std::mt19937_64 rng(12345);
    std::uniform_real_distribution<double> wide(-4e9, 4e9), narrow(-2048.0, 2048.0);
    for (uint64_t t = 0; t < 50000000ull; t++) {
        for (int k = 0; k < 6; k++) {
            double v = (t & 1) ? narrow(rng) : wide(rng);
            if ((t % 7) == 0) v = std::nearbyint(v) + ((t % 3) == 0 ? 1e-9 : ((t % 3) == 1 ? -1e-9 : 0.0));   // near / at integers
            in[k] = v;
        }
        ref_round(r, in); cube_round_fast(m, in); n++;
        if (memcmp(r, m, sizeof(r))) { if (bad++ < 10) printf("mismatch %.17g %.17g %.17g %.17g %.17g %.17g\n", in[0], in[1], in[2], in[3], in[4], in[5]); }
    }
    printf("cube_round_test: %llu cubes compared, %llu mismatches\n", (unsigned long long)n, (unsigned long long)bad);
    return bad ? 1 : 0;
}
