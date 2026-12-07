/*
** [perf] Exact VM fast paths (RADIANT_LUA_FASTPATHS; lradiant_fast.c, docs: hook\lua51\test\RESULTS.md "Fast paths").
** Three paths, each switched at run time by one bit of luai_fastpaths (0 = the stock code path, the default):
**   LUAI_FP_NEXT     pairs / next: OP_TFORLOOP runs the base library's next inline (no C call) when it is the
**                    iterator, and luaH_next remembers the hash node of the key it returned last (no re-hash of the key
**                    on the next call when that node still holds the key). Same order, same results, same errors.
**   LUAI_FP_CCALL    C-function calls without the luaD_precall / luaD_poscall round trip (OP_CALL inline; luaD_precall's
**                    C branch for every other caller): same stack, CallInfo, hooks, yields and errors.
**   LUAI_FP_NUM2STR  number -> string (tostring, .., lua_tostring) for integral |n| < 1e14 without sprintf("%.14g"):
**                    the same bytes (an exact integer of at most 14 digits is printed exactly by %.14g).
** Each path takes the stock code whenever it could behave differently (hooks, stack or CallInfo growth, C stack limit,
** an invalid key, a value outside the integer range): the fast code only runs where stock would do the same work.
** Switch: the export radiant_fastpaths_set (the stonehearth_expanded hook, features.ini lua_fastpaths) or the environment
** variable RADIANT_LUA_FASTPATHS (read at every lua_newstate; tests). Counters per state: export radiant_fastpaths.
*/

#ifndef lradiant_fast_h
#define lradiant_fast_h

#include "lua.h"
#include "lobject.h"

#define LUAI_FP_NEXT	1
#define LUAI_FP_CCALL	2
#define LUAI_FP_NUM2STR	4
#define LUAI_FP_ALL	7

/* the stock functions a fast path shares (findindex, nextfrom) stay inlined in their stock callers */
#define LUAI_FPINLINE	__forceinline

/* per-state counters (one 128-byte slot per global_State, lradiant_fast.c; read by the hook through radiant_fastpaths) */
typedef struct RadiantFastSlot {
  const void *g;                 /* global_State (key); a closed state keeps its slot, marked closed */
  unsigned long tid;             /* thread that created the state */
  unsigned long closed;          /* lua_close ran for this state */
  unsigned long long next_fast;  /* OP_TFORLOOP steps with next run inline */
  unsigned long long next_slow;  /* ... with next as the iterator but the stock call (hooks, stack, limit, bad key) */
  unsigned long long tfor_other; /* ... with another iterator (ipairs, a Lua or C function) */
  unsigned long long next_hit;   /* luaH_next hash-key lookups answered by the last-key node */
  unsigned long long next_miss;  /* ... that walked the key's chain (stock findindex) */
  unsigned long long ccall_fast; /* C-function calls through the trimmed path */
  unsigned long long ccall_slow; /* ... through stock luaD_precall (call hook, stack or CallInfo growth) */
  unsigned long long n2s_fast;   /* number -> string without sprintf */
  unsigned long long n2s_slow;   /* ... with sprintf (not integral, |n| >= 1e14, inf, nan) */
  unsigned long long pad[5];     /* 128 bytes: two cache lines of its own */
} RadiantFastSlot;

#if defined(RADIANT_LUA_FASTPATHS)

extern int luai_fastpaths;  /* LUAI_FP_* bits that are on */
#define luai_fpon(bit)		(luai_fastpaths & (bit))
#define luai_fpcount(L,f)	((G(L)->fpstat)->f++)

/* the base library's next (lbaselib.c): OP_TFORLOOP runs it inline */
LUAI_FUNC int luaB_next (lua_State *L);
/* luaH_next without the error: -1 if the key is not in the table (the caller takes the stock path, which raises it) */
LUAI_FUNC int luaH_nextfast (lua_State *L, Table *t, TValue *key);
/* integral |n| < 1e14 -> its decimal digits in s (the bytes sprintf("%.14g") gives), returns the length; -1: not handled */
LUAI_FUNC int luai_fpint2str (char *s, lua_Number n);
/* lstate.c: claim / close a counter slot */
LUAI_FUNC RadiantFastSlot *luai_fpopen (const void *g);
LUAI_FUNC void luai_fpclose (const void *g);

#else

#define luai_fpon(bit)		0
#define luai_fpcount(L,f)	((void)0)

#endif

#endif
