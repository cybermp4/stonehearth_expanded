/*
** $Id: lgc.h,v 2.15.1.1 2007/12/27 13:02:25 roberto Exp $
** Garbage Collector
** See Copyright Notice in lua.h
*/

#ifndef lgc_h
#define lgc_h


#include "lobject.h"
#include "lradiant_gcphase.h"  /* [perf] item 21: atomic() phase record */


/*
** Possible states of the Garbage Collector
*/
#define GCSpause	0
#define GCSpropagate	1
#define GCSsweepstring	2
#define GCSsweep	3
#define GCSfinalize	4


/*
** some userful bit tricks
*/
#define resetbits(x,m)	((x) &= cast(lu_byte, ~(m)))
#define setbits(x,m)	((x) |= (m))
#define testbits(x,m)	((x) & (m))
#define bitmask(b)	(1<<(b))
#define bit2mask(b1,b2)	(bitmask(b1) | bitmask(b2))
#define l_setbit(x,b)	setbits(x, bitmask(b))
#define resetbit(x,b)	resetbits(x, bitmask(b))
#define testbit(x,b)	testbits(x, bitmask(b))
#define set2bits(x,b1,b2)	setbits(x, (bit2mask(b1, b2)))
#define reset2bits(x,b1,b2)	resetbits(x, (bit2mask(b1, b2)))
#define test2bits(x,b1,b2)	testbits(x, (bit2mask(b1, b2)))



/*
** Layout for bit use in `marked' field:
** bit 0 - object is white (type 0)
** bit 1 - object is white (type 1)
** bit 2 - object is black
** bit 3 - for userdata: has been finalized
** bit 3 - for tables: has weak keys
** bit 4 - for tables: has weak values
** bit 5 - object is fixed (should not be collected)
** bit 6 - object is "super" fixed (only the main thread)
*/


#define WHITE0BIT	0
#define WHITE1BIT	1
#define BLACKBIT	2
#define FINALIZEDBIT	3
#define KEYWEAKBIT	3
#define VALUEWEAKBIT	4
#define FIXEDBIT	5
#define SFIXEDBIT	6
#define WHITEBITS	bit2mask(WHITE0BIT, WHITE1BIT)


#define iswhite(x)      test2bits((x)->gch.marked, WHITE0BIT, WHITE1BIT)
#define isblack(x)      testbit((x)->gch.marked, BLACKBIT)
#define isgray(x)	(!isblack(x) && !iswhite(x))

#define otherwhite(g)	(g->currentwhite ^ WHITEBITS)
#define isdead(g,v)	((v)->gch.marked & otherwhite(g) & WHITEBITS)

#define changewhite(x)	((x)->gch.marked ^= WHITEBITS)
#define gray2black(x)	l_setbit((x)->gch.marked, BLACKBIT)

#define valiswhite(x)	(iscollectable(x) && iswhite(gcvalue(x)))

#define luaC_white(g)	cast(lu_byte, (g)->currentwhite & WHITEBITS)


/*
** [perf] Generational mode (Lua 5.5 design, docs\lua_generational_gc.md). Object age in the header byte `gcage'
** (lobject.h CommonHeader), same values and meaning as 5.5's lgc.h:
**   new: created since the last young collection; survival: survived one; old0: made old by a forward barrier this
**   cycle (may still point to young objects); old1: first cycle as old (may point to survivals); old: not visited by young
**   collections; touched1: old, caught by a back barrier this cycle (in a gray list); touched2: touched in the previous one.
** In incremental mode (gckind KGC_INC, the default) ages are written at creation and never read.
*/
#define G_NEW		0
#define G_SURVIVAL	1
#define G_OLD0		2
#define G_OLD1		3
#define G_OLD		4
#define G_TOUCHED1	5
#define G_TOUCHED2	6
/* [perf] userdata only, "userdata age" K > 2 (RADIANT_LUA_GCUDATAAGE, lstate.h genudage): survived k = 2 .. K-1 young
** collections and still young (white after each one, swept, separated for finalization like new / survival). Value
** G_USURV2 + k - 2. With K = 2 (5.5) never used. */
#define G_USURV2	7

#define getage(o)	((o)->gch.gcage)
#define setage(o,a)	((o)->gch.gcage = cast_byte(a))
#define isold(o)	(cast_byte(getage(o) - G_OLD0) <= (G_TOUCHED2 - G_OLD0))  /* old0 .. touched2 */

/* 1 if the environment asks for generational mode (RADIANT_LUA_GCMODE=gen; lradiant_stats.c, live process environment).
** Tests only: such a state wants gen mode for its whole life. In the game the hook uses radiant_gc_setmode instead. */
LUAI_FUNC int luai_gcmode_wanted (void);
LUAI_FUNC int luai_gcenv_int (const char *name, int dflt);
/* [perf] the player's choice through the hook (radiant_gc_setmode, lradiant_stats.c): the wanted mode (0 incremental,
** 1 generational) and the gate epoch, bumped by every setmode(1). A state may enter gen mode only when the epoch moved
** since the state was created (global_State.gcgenepoch): the hook re-opens the gate while a game is in play, so a state
** made by a later load waits until that game runs (no switch while loading). */
LUAI_FUNC int luai_gcgen_mode (void);
LUAI_FUNC unsigned int luai_gcgen_epoch (void);
/* [perf] apply the wanted mode at a safe point (a GC step on the state's thread: luaC_step, lua_gc STEP) */
LUAI_FUNC void luaC_genapply (lua_State *L);
/* gen mode: registry array slot `i' got a young value (lapi.c lua_rawseti): dirty its card (lgc.c) */
LUAI_FUNC void luaC_regcard (lua_State *L, int i);
/* backward barrier for a store into slot `slot' of black table `t' (registry: card / hash flag; others: barrierback) */
LUAI_FUNC void luaC_barrierslot (lua_State *L, Table *t, const TValue *slot);
/* the registry was resized (ltable.c resize; oldasize = its array size before): gen mode moves the young marks along */
LUAI_FUNC void luaC_regresized (lua_State *L, Table *t, int oldasize);
/* gen mode: one idle-time GC step (lua_gc STEP); returns 1 when nothing is left to do now (lgc.c) */
LUAI_FUNC int luaC_genstep (lua_State *L);
/* gen mode, debug builds (RADIANT_LUA_GENCHECK): full heap consistency check, returns the number of violations */
LUAI_FUNC int luaC_gencheck (lua_State *L, int fatal);
/* free gen-mode side arrays at lua_close (no-op in other builds) */
struct global_State;
LUAI_FUNC void luaC_genfree (struct global_State *g);

/* collector kinds (global_State.gckind) */
#define KGC_INC		0	/* incremental (Lua 5.1, the game's original behaviour) */
#define KGC_GENMINOR	1	/* generational: young collections */
#define KGC_GENMAJOR	2	/* generational: an incremental major cycle in progress */


#define luaC_checkGC(L) { \
  condhardstacktests(luaD_reallocstack(L, L->stacksize - EXTRA_STACK - 1)); \
  if (G(L)->totalbytes >= G(L)->GCthreshold) \
	luaC_step(L); }


#define luaC_barrier(L,p,v) { if (valiswhite(v) && isblack(obj2gco(p)))  \
	luaC_barrierf(L,obj2gco(p),gcvalue(v)); }

#define luaC_barriert(L,t,v) { luaC_lifetouchv(L,t,v); \
	if (valiswhite(v) && isblack(obj2gco(t)))  \
	luaC_barrierback(L,t); }

/* [perf] same, for a store whose destination slot is known: in gen mode a store into the registry marks only that slot
** (its array card, or the small hash part) instead of re-traversing the whole ~2 M-slot table (lgc.c luaC_barrierslot) */
#if defined(RADIANT_LUA_GENGC) || defined(RADIANT_LUA_REGCARDS)
#define luaC_barriertslot(L,t,v,slot) { luaC_lifetouchv(L,t,v); \
	if (valiswhite(v) && isblack(obj2gco(t)))  \
	luaC_barrierslot(L,t,slot); }
#else
#define luaC_barriertslot(L,t,v,slot)	luaC_barriert(L,t,v)
#endif

#define luaC_objbarrier(L,p,o)  \
	{ if (iswhite(obj2gco(o)) && isblack(obj2gco(p))) \
		luaC_barrierf(L,obj2gco(p),obj2gco(o)); }

#define luaC_objbarriert(L,t,o)  \
   { luaC_lifetouch(L,t); if (iswhite(obj2gco(o)) && isblack(obj2gco(t))) luaC_barrierback(L,t); }

LUAI_FUNC size_t luaC_separateudata (lua_State *L, int all);
LUAI_FUNC void luaC_callGCTM (lua_State *L);
LUAI_FUNC void luaC_freeall (lua_State *L);
LUAI_FUNC void luaC_step (lua_State *L);
LUAI_FUNC void luaC_fullgc (lua_State *L);
LUAI_FUNC void luaC_link (lua_State *L, GCObject *o, lu_byte tt);
LUAI_FUNC void luaC_linkupval (lua_State *L, UpVal *uv);
LUAI_FUNC void luaC_barrierf (lua_State *L, GCObject *o, GCObject *v);
LUAI_FUNC void luaC_barrierback (lua_State *L, Table *t);
/* [perf] GC 2a: lua_setmetatable on a table (its weak mode may change): a black weak table is filed for atomic() */
LUAI_FUNC void luaC_wkmeta (lua_State *L, Table *t);

/*
** [perf] item 21, "separate in the sweep" (RADIANT_LUA_GCSEPSWEEP, lgc.c; switch RADIANT_LUA_GCSEPSWEEP = features.ini
** lua_gc_sepsweep). The pin set: the tables that are the metatable or env of a userdata not yet finalized, collected
** since the latest atomic() (new userdata, lua_setmetatable / lua_setfenv on one, and the sweep for every one it keeps).
** Userdata header bits (bits 4 and 7 are unused by userdata in 5.1): the sweep's separation decision for a dead userdata
** whose metatable changed after atomic() (taken then, from atomic()'s snapshot).
*/
#define SEPDECIDEDBIT	4	/* (= tables' VALUEWEAKBIT) */
#define SEPGCBIT	7
#if defined(RADIANT_LUA_GCSEPSWEEP)
struct global_State;
LUAI_FUNC void luaC_sepnote_ (struct global_State *g, Udata *u, Table *t);
/* t became the metatable / env of userdata u: a pin for the next atomic() (unless u is finalized or dead) */
#define luaC_sepnote(g,u,t)	{ if ((g)->gcsep) luaC_sepnote_((g), (u), (t)); }
/* u's metatable is about to change (lua_setmetatable): a dead userdata waiting for the sweep keeps atomic()'s decision */
LUAI_FUNC void luaC_sepsetmt (lua_State *L, Udata *u);
LUAI_FUNC void luaC_sepfree (struct global_State *g);
#else
#define luaC_sepnote(g,u,t)	((void)0)
#define luaC_sepsetmt(L,u)	((void)0)
#define luaC_sepfree(g)	((void)0)
#endif

/* [perf] userdata-walk prefetch hints (RADIANT_LUA_GCPREFETCH; no-ops otherwise) */
#if defined(RADIANT_LUA_GCPREFETCH)
struct global_State;
LUAI_FUNC void luaC_pfnote (struct global_State *g, GCObject *o);
LUAI_FUNC void luaC_pffree (struct global_State *g);
#else
#define luaC_pfnote(g,o)	((void)0)
#define luaC_pffree(g)	((void)0)
#endif

/* [perf] atomic() pause statistics read by the stonehearth_expanded hook (RADIANT_LUA_GCSTATS, lradiant_stats.c; no-ops otherwise) */
#if defined(RADIANT_LUA_GCSTATS)
LUAI_FUNC unsigned long long luai_gcstat_now (void);
LUAI_FUNC unsigned long long luai_gcstat_ticks_us (void);  /* luai_gcstat_now ticks per microsecond (>= 1) */
LUAI_FUNC void luai_gcstat_atomic (const void *g, unsigned long long t0);
LUAI_FUNC void luai_gcstat_kind (const void *g, int kind, unsigned long long t0, unsigned int gckind,
                                 unsigned long long totalbytes, unsigned long long genbase, unsigned long long genpromoted);
LUAI_FUNC void luai_gcstat_close (const void *g);
LUAI_FUNC void luai_gcstat_young (const void *g, const unsigned long long *ph, unsigned long long swept,
                                  unsigned long long freed, int idle, unsigned long long touched,
                                  unsigned long long touchedslots, unsigned long long threads, unsigned long long cards,
                                  int regtouched, unsigned long long youngbytes);
LUAI_FUNC void luai_gcstat_youngreg (const void *g, int reghash, unsigned long long regslots,
                                     unsigned long long regresizes);
LUAI_FUNC void luai_gcstat_fin (const void *g, unsigned long long pending, unsigned long long finalized,
                                unsigned long long finticks);
/* (version 5) heap size at the start of a pause (the slot keeps the largest), and mode switches (1 into gen, 0 out) */
LUAI_FUNC void luai_gcstat_peak (const void *g, unsigned long long totalbytes);
LUAI_FUNC void luai_gcstat_switch (const void *g, int togen);
/* [perf] item 21: one atomic() by phase (lradiant_gcphase.h), and what a sepsweep sweep separated (export radiant_gcphases) */
LUAI_FUNC void luai_gcstat_phases (const void *g, const LuaiGCPhaseRec *r);
LUAI_FUNC void luai_gcstat_sweepsep (const void *g, unsigned long long nsep, int verified, int mismatch,
                                     unsigned long long unpinned, unsigned long long anomalies);
/* [perf] GC step probe (lua_gc_stepprobe): one probed luaC_step, ticks by state (LUAI_GCST_N); adds and clears acc's free
** counters (export radiant_gcsteps) */
LUAI_FUNC void luai_gcstat_step (const void *g, int idle, const unsigned long long *st, LuaiGCStepAcc *acc);
/* [perf] GC 2a (lua_gc_weakcards): one atomic() with weak-table cards: weak tables linked, those re-traversed, whether
** the dirty array overflowed (all re-traversed), and in verify mode the tables checked / found with a missed barrier
** (export radiant_gcweak) */
LUAI_FUNC void luai_gcstat_weak (const void *g, unsigned long long listed, unsigned long long retraversed, int all,
                                 int verify, unsigned long long verified, unsigned long long missed);
#else
#define luai_gcstat_weak(g,l,r,a,v,vd,m)	((void)0)
#define luai_gcstat_phases(g,r)	((void)0)
#define luai_gcstat_sweepsep(g,n,v,m,u,a)	((void)0)
#define luai_gcstat_now()	0ull
#define luai_gcstat_ticks_us()	1ull
#define luai_gcstat_atomic(g,t0)	((void)0)
#define luai_gcstat_kind(g,k,t0,kd,tb,gb,gp)	((void)0)
#define luai_gcstat_close(g)	((void)0)
#define luai_gcstat_young(g,ph,sw,fr,idle,tc,ts,th,cd,rt,yb)	((void)0)
#define luai_gcstat_youngreg(g,rh,rs,rz)	((void)0)
#define luai_gcstat_fin(g,pd,fz,ft)	((void)0)
#define luai_gcstat_peak(g,tb)	((void)0)
#define luai_gcstat_switch(g,tg)	((void)0)
#endif
/* pause of a given kind (0 atomic, 1 young collection, 2 sweep-to-old, 3 enter gen), counted in both histograms */
#define luai_gcstat_pause(g,kind,t0) { luai_gcstat_atomic(g, t0); \
	luai_gcstat_kind(g, kind, t0, (g)->gckind, (g)->totalbytes, (g)->genbase, (g)->genpromoted); }

/* [perf] object lifetime probe (RADIANT_LUA_GCLIFE, measurement builds only; lradiant_stats.c). Needs lstate.h. */
#if defined(RADIANT_LUA_GCLIFE)
LUAI_FUNC void luai_life_birth (void **ctx, const void *g, const void *o, int tt);
LUAI_FUNC void luai_life_death (void **ctx, const void *g, const void *o, int tt);
LUAI_FUNC void luai_life_alloc (void **ctx, const void *g, size_t osize, size_t nsize);
LUAI_FUNC void luai_life_close (void **ctx, const void *g);
LUAI_FUNC void luai_life_atomic (void **ctx, const void *g);
LUAI_FUNC void luai_life_touch (void **ctx, const void *g, void *t, size_t slots);
#define luaC_lifeatomic(g)	luai_life_atomic(&(g)->gclife, (g))
/* a collectable value stored into table t (every luaC_barriert / luaC_objbarriert site) */
#define luaC_lifetouch(L,t)	luai_life_touch(&G(L)->gclife, G(L), (t), (size_t)sizenode(t) + (size_t)(t)->sizearray)
#define luaC_lifetouchv(L,t,v)	{ if (iscollectable(v)) luaC_lifetouch(L,t); }
#define luaC_lifebirth(g,o,tt)	luai_life_birth(&(g)->gclife, (g), (o), (tt))
#define luaC_lifedeath(g,o,tt)	luai_life_death(&(g)->gclife, (g), (o), (tt))
#define luaC_lifealloc(g,os,ns)	luai_life_alloc(&(g)->gclife, (g), (os), (ns))
#define luaC_lifeclose(g)	luai_life_close(&(g)->gclife, (g))
#else
#define luaC_lifetouch(L,t)	((void)0)
#define luaC_lifetouchv(L,t,v)	((void)0)
#define luaC_lifeatomic(g)	((void)0)
#define luaC_lifebirth(g,o,tt)	((void)0)
#define luaC_lifedeath(g,o,tt)	((void)0)
#define luaC_lifealloc(g,os,ns)	((void)0)
#define luaC_lifeclose(g)	((void)0)
#endif


#endif
