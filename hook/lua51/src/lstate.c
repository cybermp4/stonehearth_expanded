/*
** $Id: lstate.c,v 2.36.1.2 2008/01/03 15:20:39 roberto Exp $
** Global State
** See Copyright Notice in lua.h
*/


#include <stddef.h>
#include <stdlib.h>  /* [perf] free() of the gen-mode registry cards */
#include <string.h>  /* [perf] memset of the GC step probe counters */

#define lstate_c
#define LUA_CORE

#include "lua.h"

#include "ldebug.h"
#include "ldo.h"
#include "lfunc.h"
#include "lgc.h"
#include "llex.h"
#include "lmem.h"
#include "lradiant_fast.h"  /* [perf] */
#include "lstate.h"
#include "lstring.h"
#include "ltable.h"
#include "ltm.h"


#define state_size(x)	(sizeof(x) + LUAI_EXTRASPACE)
#define fromstate(l)	(cast(lu_byte *, (l)) - LUAI_EXTRASPACE)
#define tostate(l)   (cast(lua_State *, cast(lu_byte *, l) + LUAI_EXTRASPACE))


/*
** Main thread combines a thread state and the global state
*/
typedef struct LG {
  lua_State l;
  global_State g;
} LG;

/* [perf] Our fields at the end of global_State (from `gcpf' on) are not counted in totalbytes: Lua's GC pacing
** (thresholds from totalbytes) must stay byte-for-byte the original's. The difftest's finalization-order hash catches
** any drift (88 extra counted bytes were enough to change it). */
#define LG_ACCOUNTED	(sizeof(LG) - (sizeof(global_State) - offsetof(global_State, gcpf)))
  


static void stack_init (lua_State *L1, lua_State *L) {
  /* initialize CallInfo array */
  L1->base_ci = luaM_newvector(L, BASIC_CI_SIZE, CallInfo);
  L1->ci = L1->base_ci;
  L1->size_ci = BASIC_CI_SIZE;
  L1->end_ci = L1->base_ci + L1->size_ci - 1;
  /* initialize stack array */
  L1->stack = luaM_newvector(L, BASIC_STACK_SIZE + EXTRA_STACK, TValue);
  L1->stacksize = BASIC_STACK_SIZE + EXTRA_STACK;
  L1->top = L1->stack;
  L1->stack_last = L1->stack+(L1->stacksize - EXTRA_STACK)-1;
  /* initialize first ci */
  L1->ci->func = L1->top;
  setnilvalue(L1->top++);  /* `function' entry for this `ci' */
  L1->base = L1->ci->base = L1->top;
  L1->ci->top = L1->top + LUA_MINSTACK;
}


static void freestack (lua_State *L, lua_State *L1) {
  luaM_freearray(L, L1->base_ci, L1->size_ci, CallInfo);
  luaM_freearray(L, L1->stack, L1->stacksize, TValue);
}


/*
** open parts that may cause memory-allocation errors
*/
static void f_luaopen (lua_State *L, void *ud) {
  global_State *g = G(L);
  UNUSED(ud);
  stack_init(L, L);  /* init stack */
  sethvalue(L, gt(L), luaH_new(L, 0, 2));  /* table of globals */
  sethvalue(L, registry(L), luaH_new(L, 0, 2));  /* registry */
  luaS_resize(L, MINSTRTABSIZE);  /* initial size of string table */
  luaT_init(L);
  luaX_init(L);
  luaS_fix(luaS_newliteral(L, MEMERRMSG));
  g->GCthreshold = 4*g->totalbytes;
}


static void preinit_state (lua_State *L, global_State *g) {
  G(L) = g;
  L->stack = NULL;
  L->stacksize = 0;
  L->errorJmp = NULL;
  L->hook = NULL;
  L->gchook = NULL;  /* [Radiant] not inherited by new threads (luaE_newthread only initializes it) */
  L->hookmask = 0;
  L->basehookcount = 0;
  L->allowhook = 1;
  resethookcount(L);
  L->openupval = NULL;
  L->size_ci = 0;
  L->nCcalls = 0;
  L->status = 0;
  L->base_ci = L->ci = NULL;
  L->savedpc = NULL;
  L->errfunc = 0;
  setnilvalue(gt(L));
}


static void close_state (lua_State *L) {
  global_State *g = G(L);
  luaF_close(L, L->stack);  /* close all upvalues for this thread */
  luaC_freeall(L);  /* collect all objects */
  lua_assert(g->rootgc == obj2gco(L));
  lua_assert(g->strt.nuse == 0);
  luaM_freearray(L, G(L)->strt.hash, G(L)->strt.size, TString *);
  luaZ_freebuffer(L, &g->buff);
#if defined(RADIANT_LUA_FASTPATHS)
  luai_fpclose(g);  /* [perf] the counter slot stays readable, marked closed */
#endif
  luaC_pffree(g);  /* [perf] */
  free(g->regcards);  /* [perf] gen-mode registry cards (malloc'd outside Lua's accounting) */
  g->regcards = NULL;
  luaC_genfree(g);  /* [perf] gen-mode side arrays (finalizer batch) */
  luaC_sepfree(g);  /* [perf] item 21: pin sets */
  free(g->gcwkdirty);  /* [perf] GC 2a dirty array (malloc'd outside Lua's accounting) */
  g->gcwkdirty = NULL;
  luai_gcstat_close(g);  /* [perf] */
  freestack(L, L);
  luaC_lifeclose(g);  /* [perf] last: every free through luaM_realloc_ is counted */
  lua_assert(g->totalbytes == LG_ACCOUNTED);
  (*g->frealloc)(g->ud, fromstate(L), state_size(LG), 0);
}


lua_State *luaE_newthread (lua_State *L) {
  lua_State *L1 = tostate(luaM_malloc(L, state_size(lua_State)));
  luaC_link(L, obj2gco(L1), LUA_TTHREAD);
  preinit_state(L1, G(L));
  stack_init(L1, L);  /* init stack */
  setobj2n(L, gt(L1), gt(L));  /* share table of globals */
  L1->hookmask = L->hookmask;
  L1->basehookcount = L->basehookcount;
  L1->hook = L->hook;
  resethookcount(L1);
  lua_assert(iswhite(obj2gco(L1)));
  return L1;
}


void luaE_freethread (lua_State *L, lua_State *L1) {
  luaF_close(L1, L1->stack);  /* close all upvalues for this thread */
  lua_assert(L1->openupval == NULL);
  luai_userstatefree(L1);
  freestack(L, L1);
  luaM_freemem(L, fromstate(L1), state_size(lua_State));
}


LUA_API lua_State *lua_newstate (lua_Alloc f, void *ud) {
  int i;
  lua_State *L;
  global_State *g;
  void *l = (*f)(ud, NULL, 0, state_size(LG));
  if (l == NULL) return NULL;
  L = tostate(l);
  g = &((LG *)L)->g;
  L->next = NULL;
  L->tt = LUA_TTHREAD;
  g->currentwhite = bit2mask(WHITE0BIT, FIXEDBIT);
  L->marked = luaC_white(g);
  L->gcage = G_NEW;  /* [perf] */
  set2bits(L->marked, FIXEDBIT, SFIXEDBIT);
  preinit_state(L, g);
  g->frealloc = f;
  g->frealloc2 = NULL;  /* [Radiant] */
  g->ud = ud;
  g->gcgate = 0;  /* [Radiant] gate open */
  g->gcpf = NULL;  /* [perf] */
  g->gclife = NULL;  /* [perf] */
#if defined(RADIANT_LUA_FASTPATHS)
  g->fpstat = luai_fpopen(g);  /* [perf] fast-path counters; also reads RADIANT_LUA_FASTPATHS */
#else
  g->fpstat = NULL;
#endif
  g->nextt = NULL;
  g->nexti = 0;
  g->gckind = KGC_INC;  /* [perf] generational mode: off until asked for */
  g->gcwantgen = cast_byte(luai_gcmode_wanted());
  g->gcstrkeep = 0;
  g->gcsweep2old = g->g2o_bstarted = 0;
  g->g2o_ahead = g->g2o_bhead = g->g2o_firstA = g->g2o_firstB = NULL;
  g->survival = g->old1 = g->reallyold = g->firstold1 = NULL;
  g->usurvival = g->uold1 = g->ureallyold = NULL;
  g->genbase = g->genpromoted = g->genyoung = 0;
  g->regcards = NULL;
  g->regncards = g->regdirty = 0;
  g->reghashdirty = 0;
  g->tmuold = NULL;
  g->tmucount = 0;
  g->fincount = g->finticks = 0;
  g->tmuyoung = NULL;
  g->tmubatch = NULL;
  g->gcsnap = NULL;
  g->regresizes = 0;
  g->genudage = 2;  /* [perf] set from RADIANT_LUA_GCUDATAAGE when minor mode is entered (lgc.c gen_setpartsB) */
  { int k; for (k = 0; k < GEN_UMAXK - 2; k++) g->ucohort[k] = NULL; }
  g->old1vec = NULL;
  g->gcgenepoch = luai_gcgen_epoch();  /* [perf] gen mode only after the hook's next setmode(1) (lgc.c gen_mayenter) */
  g->gcflipwant = g->gcwantgen;
  g->gcflipbase = 0;
  g->gcsepsweep = 0;  /* [perf] item 21 */
  g->gcpinmode = 0;
  g->gcsep = NULL;
  g->gcstepprobe = 0;  /* [perf] GC step probe */
  g->gcstepidle = 0;
  g->gcstepin = 0;
  memset(&g->gcstepacc, 0, sizeof(g->gcstepacc));
  g->gcwkon = g->gcwkverify = g->gcwkall = 0;  /* [perf] GC 2a */
  g->gcwkdirty = NULL;
  g->gcwkn = g->gcwkcap = 0;
  g->gcfinpf = 0;  /* [perf] GC 2c */
  g->mainthread = L;
  g->uvhead.u.l.prev = &g->uvhead;
  g->uvhead.u.l.next = &g->uvhead;
  g->GCthreshold = 0;  /* mark it as unfinished state */
  g->strt.size = 0;
  g->strt.nuse = 0;
  g->strt.hash = NULL;
  setnilvalue(registry(L));
  luaZ_initbuffer(L, &g->buff);
  g->panic = NULL;
  g->gcstate = GCSpause;
  g->rootgc = obj2gco(L);
  g->sweepstrgc = 0;
  g->sweepgc = &g->rootgc;
  g->gray = NULL;
  g->grayagain = NULL;
  g->weak = NULL;
  g->tmudata = NULL;
  g->totalbytes = LG_ACCOUNTED;  /* [perf] the original's sizeof(LG) */
  g->gcpause = LUAI_GCPAUSE;
  g->gcstepmul = LUAI_GCMUL;
  g->gcdept = 0;
  for (i=0; i<NUM_TAGS; i++) g->mt[i] = NULL;
  if (luaD_rawrunprotected(L, f_luaopen, NULL) != 0) {
    /* memory allocation error: free partial state */
    close_state(L);
    L = NULL;
  }
  else
    luai_userstateopen(L);
  return L;
}


static void callallgcTM (lua_State *L, void *ud) {
  UNUSED(ud);
  luaC_callGCTM(L);  /* call GC metamethods for all udata */
}


LUA_API void lua_close (lua_State *L) {
  L = G(L)->mainthread;  /* only the main thread can be closed */
  lua_lock(L);
  luaF_close(L, L->stack);  /* close all upvalues for this thread */
  luaC_separateudata(L, 1);  /* separate udata that have GC metamethods */
  L->errfunc = 0;  /* no error function during GC metamethods */
  do {  /* repeat until no more errors */
    L->ci = L->base_ci;
    L->base = L->top = L->ci->base;
    L->nCcalls = 0;
  } while (luaD_rawrunprotected(L, callallgcTM, NULL) != 0);
  lua_assert(G(L)->tmudata == NULL && G(L)->tmuyoung == NULL);
  luai_userstateclose(L);
  close_state(L);
}

