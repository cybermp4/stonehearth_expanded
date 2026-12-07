/*
** [perf] Exact VM fast paths: switch, per-state counters, integer -> string (RADIANT_LUA_FASTPATHS; see lradiant_fast.h).
** The paths themselves are in lvm.c (OP_TFORLOOP, OP_CALL, luaV_tostring), ldo.c (luaD_precall) and ltable.c (luaH_next).
** Exports (not in the original dll's 126; an extra export is invisible to the game):
**   radiant_fastpaths()          -> the counters (RadiantFastStats, version 1), read by the stonehearth_expanded hook
**   radiant_fastpaths_set(mask)  -> sets the LUAI_FP_* bits that are on (mask < 0: only asks), returns the old mask
*/

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdlib.h>
#include <string.h>

#define lradiant_fast_c
#define LUA_CORE

#include "lua.h"
#include "lradiant_fast.h"

#define RFP_SLOTS 16

typedef struct RadiantFastStats {
  unsigned int version;          /* 1 */
  unsigned int built;            /* LUAI_FP_* compiled in (0: a build without RADIANT_LUA_FASTPATHS) */
  unsigned int enabled;          /* LUAI_FP_* on, as of this radiant_fastpaths() call */
  unsigned int pad0;
  unsigned long long dropped;    /* states that found no free slot (they count into `overflow') */
  unsigned char pad1[64 - 24];   /* slots start on a cache line: the server and client states count on their own lines */
  RadiantFastSlot slot[RFP_SLOTS];
  RadiantFastSlot overflow;
} RadiantFastStats;

#if defined(RADIANT_LUA_FASTPATHS)
#define RFP_BUILT LUAI_FP_ALL
#else
#define RFP_BUILT 0
#endif

static __declspec(align(64)) RadiantFastStats s_fp = { 1u, RFP_BUILT, 0u, 0u, 0, {0}, {}, {} };

#if defined(RADIANT_LUA_FASTPATHS)
int luai_fastpaths = 0;  /* off until the hook (features.ini lua_fastpaths) or RADIANT_LUA_FASTPATHS turns paths on */
#endif

extern "C" const RadiantFastStats *radiant_fastpaths (void) {
#if defined(RADIANT_LUA_FASTPATHS)
  s_fp.enabled = (unsigned int)luai_fastpaths;
#endif
  return &s_fp;
}

extern "C" int radiant_fastpaths_set (int mask) {
#if defined(RADIANT_LUA_FASTPATHS)
  int o = luai_fastpaths;
  if (mask >= 0) luai_fastpaths = mask & LUAI_FP_ALL;  /* every path is exact: switching at any time is fine */
  return o;
#else
  (void)mask;
  return 0;
#endif
}

#if defined(RADIANT_LUA_FASTPATHS)

RadiantFastSlot *luai_fpopen (const void *g) {
  char v[16];
  DWORD n = GetEnvironmentVariableA("RADIANT_LUA_FASTPATHS", v, sizeof(v));
  int i;
  if (n > 0 && n < sizeof(v)) luai_fastpaths = atoi(v) & LUAI_FP_ALL;
  for (i = 0; i < RFP_SLOTS; i++) {
    RadiantFastSlot *s = &s_fp.slot[i];
    if (s->g == NULL &&
        InterlockedCompareExchangePointer((PVOID volatile *)&s->g, (PVOID)g, NULL) == NULL) {
      s->tid = GetCurrentThreadId();
      return s;
    }
  }
  s_fp.dropped++;
  return &s_fp.overflow;
}

void luai_fpclose (const void *g) {
  int i;
  for (i = 0; i < RFP_SLOTS; i++)
    if (s_fp.slot[i].g == g && !s_fp.slot[i].closed) s_fp.slot[i].closed = 1;
}

static const char s_digits2[201] =
  "00010203040506070809101112131415161718192021222324252627282930313233343536373839"
  "40414243444546474849505152535455565758596061626364656667686970717273747576777879"
  "8081828384858687888990919293949596979899";

/*
** sprintf("%.14g", n) for an integral n with |n| < 1e14 (C99 7.19.6.1 %g: precision P = 14, exponent X = digits - 1
** <= 13 < P -> style f with P - 1 - X decimals, all 0 for an exact integer, then the zeros and the point are removed):
** "-" for a negative n (also -0, as the CRT prints it), then the digits. An integer of at most 14 digits needs no
** rounding, so the CRT (correctly rounded since VS 2015) prints exactly these digits. Anything else returns -1 (the
** caller uses sprintf): fractions, |n| >= 1e14 (exponent style), inf, nan. test\num2str_test.cpp compares the two.
*/
int luai_fpint2str (char *s, lua_Number n) {
  char buf[24];
  char *p = buf + sizeof(buf);
  unsigned long long u, bits;
  long long k;
  int len;
  if (!(n > -1e14 && n < 1e14)) return -1;  /* also nan */
  k = (long long)n;
  if ((lua_Number)k != n) return -1;  /* not integral */
  memcpy(&bits, &n, sizeof(bits));
  u = (bits >> 63) ? (unsigned long long)(-k) : (unsigned long long)k;
  while (u >= 100) {
    unsigned int d = (unsigned int)(u % 100);
    u /= 100;
    p -= 2;
    memcpy(p, s_digits2 + 2 * d, 2);
  }
  if (u >= 10) { p -= 2; memcpy(p, s_digits2 + 2 * u, 2); }
  else *--p = (char)('0' + u);
  if (bits >> 63) *--p = '-';
  len = (int)(buf + sizeof(buf) - p);
  memcpy(s, p, (size_t)len);
  s[len] = '\0';
  return len;
}

#endif
