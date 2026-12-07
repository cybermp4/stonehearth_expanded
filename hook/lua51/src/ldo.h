/*
** $Id: ldo.h,v 2.7.1.1 2007/12/27 13:02:25 roberto Exp $
** Stack and Call structure of Lua
** See Copyright Notice in lua.h
*/

#ifndef ldo_h
#define ldo_h


#include "lobject.h"
#include "lstate.h"
#include "lzio.h"


#define luaD_checkstack(L,n)	\
  if ((char *)L->stack_last - (char *)L->top <= (n)*(int)sizeof(TValue)) \
    luaD_growstack(L, n); \
  else condhardstacktests(luaD_reallocstack(L, L->stacksize - EXTRA_STACK - 1));


#define incr_top(L) {luaD_checkstack(L,1); L->top++;}

#define savestack(L,p)		((char *)(p) - (char *)L->stack)
#define restorestack(L,n)	((TValue *)((char *)L->stack + (n)))

#define saveci(L,p)		((char *)(p) - (char *)L->base_ci)
#define restoreci(L,n)		((CallInfo *)((char *)L->base_ci + (n)))


/* results from luaD_precall */
#define PCRLUA		0	/* initiated a call to a Lua function */
#define PCRC		1	/* did a call to a C function */
#define PCRYIELD	2	/* C funtion yielded */


/* type of protected functions, to be ran by `runprotected' */
typedef void (*Pfunc) (lua_State *L, void *ud);

LUAI_FUNC int luaD_protectedparser (lua_State *L, ZIO *z, const char *name);
LUAI_FUNC void luaD_callhook (lua_State *L, int event, int line);
LUAI_FUNC int luaD_precall (lua_State *L, StkId func, int nresults);
LUAI_FUNC void luaD_call (lua_State *L, StkId func, int nResults);
LUAI_FUNC int luaD_pcall (lua_State *L, Pfunc func, void *u,
                                        ptrdiff_t oldtop, ptrdiff_t ef);
LUAI_FUNC int luaD_poscall (lua_State *L, StkId firstResult);
LUAI_FUNC void luaD_reallocCI (lua_State *L, int newsize);
LUAI_FUNC void luaD_reallocstack (lua_State *L, int newsize);
LUAI_FUNC void luaD_growstack (lua_State *L, int n);

LUAI_FUNC void luaD_throw (lua_State *L, int errcode);
LUAI_FUNC int luaD_rawrunprotected (lua_State *L, Pfunc f, void *ud);

LUAI_FUNC void luaD_seterrorobj (lua_State *L, int errcode, StkId oldtop);


#if defined(RADIANT_LUA_FASTPATHS)
#include "lradiant_fast.h"
#include "lgc.h"  /* isdead: setobjs2s's checkliveness in lua_assert (checker) builds */

/*
** [perf] LUAI_FP_CCALL: a C-function call without the luaD_precall / luaD_poscall round trips (OP_CALL, luaD_call and
** luaD_precall's C branch). Taken only where luaD_precall's C branch does exactly these statements: no call hook (so
** no luaD_callhook), a free CallInfo (inc_ci does not grow the array) and more than LUA_MINSTACK free slots
** (luaD_checkstack does not grow the stack) - nothing can move the stack before the call. The function may move the
** stack, the CallInfo array and set hooks: everything after the call is re-read from L, and with a return hook set by
** then the stock luaD_poscall moves the results. Same values in the same places, same errors, same yields.
*/
#define luaD_ccallok(L) \
  (!((L)->hookmask & LUA_MASKCALL) && (L)->ci != (L)->end_ci && \
   (char *)(L)->stack_last - (char *)(L)->top > LUA_MINSTACK*(int)sizeof(TValue))

static __forceinline int luaD_ccallfast (lua_State *L, StkId func, int nresults) {
  CallInfo *ci;
  StkId res, firstResult;
  int n;
  L->ci->savedpc = L->savedpc;
  ci = ++L->ci;  /* = inc_ci: ci != end_ci */
  ci->func = func;
  L->base = ci->base = func + 1;
  ci->top = L->top + LUA_MINSTACK;
  ci->nresults = nresults;
  luai_fpcount(L, ccall_fast);
  n = (*clvalue(func)->c.f)(L);  /* do the actual call */
  if (n < 0)  /* yielding? */
    return PCRYIELD;
  firstResult = L->top - n;
  if (L->hookmask & LUA_MASKRET) {
    luaD_poscall(L, firstResult);
    return PCRC;
  }
  ci = L->ci--;  /* luaD_poscall without the hook */
  res = ci->func;
  n = ci->nresults;
  L->base = (ci - 1)->base;
  L->savedpc = (ci - 1)->savedpc;
  for (; n != 0 && firstResult < L->top; n--)
    setobjs2s(L, res++, firstResult++);
  while (n-- > 0)
    setnilvalue(res++);
  L->top = res;
  return PCRC;
}
#endif

#endif

