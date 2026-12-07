/*
** $Id: lgc.c,v 2.38.1.2 2011/03/18 18:05:38 roberto Exp $
** Garbage Collector
** See Copyright Notice in lua.h
*/

#include <string.h>
#include <stdlib.h>  /* [perf] side arrays of the prefetch and gen modes (outside Lua's memory accounting) */

#define lgc_c
#define LUA_CORE

#include "lua.h"

#include "ldebug.h"
#include "ldo.h"
#include "lfunc.h"
#include "lgc.h"
#include "lmem.h"
#include "lobject.h"
#include "lstate.h"
#include "lstring.h"
#include "ltable.h"
#include "ltm.h"


#define GCSTEPSIZE	1024u
#define GCSWEEPMAX	40
#define GCSWEEPCOST	10
#define GCFINALIZECOST	100


#define maskmarks	cast_byte(~(bitmask(BLACKBIT)|WHITEBITS))

#define makewhite(g,x)	\
   ((x)->gch.marked = cast_byte(((x)->gch.marked & maskmarks) | luaC_white(g)))

#define white2gray(x)	reset2bits((x)->gch.marked, WHITE0BIT, WHITE1BIT)
#define black2gray(x)	resetbit((x)->gch.marked, BLACKBIT)

#define stringmark(s)	reset2bits((s)->tsv.marked, WHITE0BIT, WHITE1BIT)


#define isfinalized(u)		testbit((u)->marked, FINALIZEDBIT)
#define markfinalized(u)	l_setbit((u)->marked, FINALIZEDBIT)


#define KEYWEAK         bitmask(KEYWEAKBIT)
#define VALUEWEAK       bitmask(VALUEWEAKBIT)



#define markvalue(g,o) { checkconsistency(o); \
  if (iscollectable(o) && iswhite(gcvalue(o))) reallymarkobject(g,gcvalue(o)); }

#define markobject(g,t) { if (iswhite(obj2gco(t))) \
		reallymarkobject(g, obj2gco(t)); }


#define setthreshold(g)  (g->GCthreshold = (g->estimate/100) * g->gcpause)

/* [perf] generational mode is compiled only into RADIANT_LUA_GENGC builds; elsewhere the collector is exactly 5.1's */
#if defined(RADIANT_LUA_GENGC)
#define isgenminor(g)	((g)->gckind == KGC_GENMINOR)
#define isgensem(g)	(isgenminor(g) || (g)->gcsweep2old)  /* barriers follow gen-mode semantics */
#else
#define isgenminor(g)	0
#define isgensem(g)	0
#endif


static void removeentry (Node *n) {
  lua_assert(ttisnil(gval(n)));
  if (iscollectable(gkey(n)))
    setttype(gkey(n), LUA_TDEADKEY);  /* dead key; remove it */
}


#if defined(RADIANT_LUA_GCSEPSWEEP)
static int sep_pinud (global_State *g, Udata *u);  /* [perf] item 21 (below) */
#endif

static void reallymarkobject (global_State *g, GCObject *o) {
  lua_assert(iswhite(o) && !isdead(g, o));
#if defined(RADIANT_LUA_GCSEPSWEEP)
  /* [perf] item 21: past 5.1's separation point a dead finalizable userdata stays white (the sweep separates it) */
  if (g->gcpinmode && o->gch.tt == LUA_TUSERDATA && sep_pinud(g, rawgco2u(o)))
    return;
#endif
  white2gray(o);
  switch (o->gch.tt) {
    case LUA_TSTRING: {
      return;
    }
    case LUA_TUSERDATA: {
      Table *mt = gco2u(o)->metatable;
      gray2black(o);  /* udata are never gray */
      if (mt) markobject(g, mt);
      markobject(g, gco2u(o)->env);
      return;
    }
    case LUA_TUPVAL: {
      UpVal *uv = gco2uv(o);
      markvalue(g, uv->v);
      if (uv->v == &uv->u.value)  /* closed? */
        gray2black(o);  /* open upvalues are never black */
      return;
    }
    case LUA_TFUNCTION: {
      gco2cl(o)->c.gclist = g->gray;
      g->gray = o;
      break;
    }
    case LUA_TTABLE: {
      gco2h(o)->gclist = g->gray;
      g->gray = o;
      break;
    }
    case LUA_TTHREAD: {
      gco2th(o)->gclist = g->gray;
      g->gray = o;
      break;
    }
    case LUA_TPROTO: {
      gco2p(o)->gclist = g->gray;
      g->gray = o;
      break;
    }
    default: lua_assert(0);
  }
}


/*
** [perf] Prefetch hints for the two userdata walks of atomic() (RADIANT_LUA_GCPREFETCH).
** In the game the server state holds ~1.6-1.8 M userdata (luabind objects, all with __gc); atomic() walks all of them
** (luaC_separateudata) plus the to-be-finalized ones (marktmu), one cache miss per object: ~100 ms (up to 256 ms) per
** cycle, every ~4 s. The walks themselves are unchanged (same objects, order, decisions and list surgery); they only
** issue _mm_prefetch for objects a fixed distance ahead, taken from:
**   cre:  every udata put at the head of the list since the last atomic(), in order (luaS_newudata prepends new ones,
**         GCTM re-inserts finalized ones), so the head of the list is exactly `cre' reversed;
**   prev: the survivors of the last walk, in list order;
**   tmu:  this cycle's separated udata, in tmudata order (marktmu walks them in that order).
** Each udata carries a tag and an index (Udata.pftag/pfidx); a hint is used only if the array entry it names is the
** object itself. All arrays are malloc'd outside Lua's memory accounting (GC pacing unchanged); on allocation failure
** the hints are simply skipped. Measured with the equivalent binary port in the game: atomic() 100 -> ~37 ms average.
*/
#if defined(RADIANT_LUA_GCPREFETCH)
#include <stdlib.h>
#include <xmmintrin.h>

#define PF_DIST		16
#define PF_TAG_CRE	0xC5
#define PF_TAG_WALK	0xA7

typedef struct GCPfVec { GCObject **v; size_t n, cap; } GCPfVec;
typedef struct GCPf { GCPfVec cre, prev, next, tmu; } GCPf;

static GCPf *pf_get (global_State *g) {
  if (g->gcpf == NULL) g->gcpf = calloc(1, sizeof(GCPf));
  return (GCPf *)g->gcpf;
}

static int pf_reserve (GCPfVec *a, size_t cap) {
  GCObject **v;
  if (a->cap >= cap) return 1;
  v = (GCObject **)realloc(a->v, cap * sizeof(GCObject *));
  if (v == NULL) return 0;
  a->v = v; a->cap = cap;
  return 1;
}

static int pf_push (GCPfVec *a, GCObject *o) {  /* may grow; used outside atomic() */
  if (a->n == a->cap && !pf_reserve(a, a->cap ? a->cap * 2 : 65536)) return 0;
  a->v[a->n++] = o;
  return 1;
}

#define pf_push_nogrow(a,o)	((a)->n < (a)->cap ? ((a)->v[(a)->n++] = (o), 1) : 0)
#define pf_fetch(o)		_mm_prefetch((const char *)(o), _MM_HINT_T0)

void luaC_pfnote (global_State *g, GCObject *o) {  /* o was just put at the head of the udata list */
  GCPf *pf = pf_get(g);
  Udata *u = rawgco2u(o);
  if (pf == NULL) return;
  if (pf->cre.n >= ((size_t)1 << 26)) pf->cre.n = 0;  /* runaway guard: hints are optional */
  if (!pf_push(&pf->cre, o)) { u->uv.pftag = 0; return; }
  u->uv.pftag = PF_TAG_CRE;
  u->uv.pfidx = (unsigned int)(pf->cre.n - 1);
}

void luaC_pffree (global_State *g) {
  GCPf *pf = (GCPf *)g->gcpf;
  if (pf == NULL) return;
  free(pf->cre.v); free(pf->prev.v); free(pf->next.v); free(pf->tmu.v);
  free(pf);
  g->gcpf = NULL;
}

/* prefetch the object PF_DIST places ahead of `curr' in the walk (no effect on results) */
static void pf_hint (GCPf *pf, GCObject *curr) {
  Udata *u = rawgco2u(curr);
  size_t i = u->uv.pfidx;
  if (u->uv.pftag == PF_TAG_CRE && i < pf->cre.n && pf->cre.v[i] == curr) {  /* head: creation order reversed */
    if (i >= PF_DIST) pf_fetch(pf->cre.v[i - PF_DIST]);
    else if (PF_DIST - i - 1 < pf->prev.n) pf_fetch(pf->prev.v[PF_DIST - i - 1]);
  }
  else if (u->uv.pftag == PF_TAG_WALK && i < pf->prev.n && pf->prev.v[i] == curr) {  /* survivors */
    if (i + PF_DIST < pf->prev.n) pf_fetch(pf->prev.v[i + PF_DIST]);
  }
}

static void pf_kept (GCPf *pf, GCObject *curr) {  /* curr stays in the list: next cycle's hint */
  if (pf && pf_push_nogrow(&pf->next, curr)) {
    rawgco2u(curr)->uv.pftag = PF_TAG_WALK;
    rawgco2u(curr)->uv.pfidx = (unsigned int)(pf->next.n - 1);
  }
}

#if defined(RADIANT_LUA_GENGC)
/*
** [perf] Hints for a gen-mode major cycle. In minor mode the hints go stale (young collections free and relink udata and
** restart the creation log), so a major cycle's atomic() walked millions of udata with no prefetch: 300-700 ms in game
** (run 20261117_115441). While the major cycle marks (GCSpropagate: the udata list only grows at its head then; nothing
** is removed before atomic()), a cursor walks the list a few nodes per step and records it in order (pf->next, tagged
** like pf_kept); the creation log restarts with it, so at atomic() the list is exactly `cre' reversed + the snapshot,
** as in incremental mode. atomic() waits for the snapshot to finish. Only hints change: no GC decision depends on them.
*/
typedef struct GCSnap { GCObject *cur; int active; } GCSnap;

static void snap_stop (global_State *g) {
  GCSnap *s = (GCSnap *)g->gcsnap;
  if (s) s->active = 0;
}

static void snap_start (global_State *g) {
  GCPf *pf;
  GCSnap *s;
  snap_stop(g);
  if (g->gckind != KGC_GENMAJOR) return;
  pf = pf_get(g);
  if (pf == NULL) return;
  if (g->gcsnap == NULL) g->gcsnap = calloc(1, sizeof(GCSnap));
  if ((s = (GCSnap *)g->gcsnap) == NULL) return;
  pf->next.n = 0;
  pf->cre.n = 0;  /* head insertions from now on */
  s->cur = g->mainthread->next;
  s->active = 1;
}

static int snap_active (global_State *g) {
  GCSnap *s = (GCSnap *)g->gcsnap;
  return s != NULL && s->active;
}

static void snap_step (global_State *g, int maxnodes) {
  GCSnap *s = (GCSnap *)g->gcsnap;
  GCPf *pf = (GCPf *)g->gcpf;
  if (s == NULL || !s->active) return;
  if (pf == NULL) { s->active = 0; return; }
  while (maxnodes-- > 0) {
    GCObject *o = s->cur;
    if (o == NULL) {  /* done: the snapshot becomes the hints of atomic()'s walk */
      GCPfVec t = pf->prev; pf->prev = pf->next; pf->next = t;
      pf->next.n = 0;
      s->active = 0;
      return;
    }
    /* safety: never more udata than the heap can hold (a cursor gone astray must not loop) */
    if (!pf_push(&pf->next, o) || pf->next.n > g->totalbytes / sizeof(Udata) + 1024) {
      pf->next.n = 0;
      s->active = 0;
      return;
    }
    rawgco2u(o)->uv.pftag = PF_TAG_WALK;
    rawgco2u(o)->uv.pfidx = (unsigned int)(pf->next.n - 1);
    s->cur = o->gch.next;
  }
}
#endif
#endif


#if defined(RADIANT_LUA_GCLIFE)
/* [perf] probe builds only: a one-line description of a (live) table for the lifetime probe's "biggest touched tables"
** list: registry/globals, array/hash sizes, metatable, its first string keys and the metatable's first string keys. */
#include <stdio.h>
static void desc_keys (const Table *t, char *buf, size_t n, size_t *len, int max) {
  int i, k = 0;
  for (i = 0; i < sizenode(t) && k < max; i++) {
    const Node *nd = &t->node[i];
    if (!ttisnil(gval(nd)) && ttisstring(gkey(nd)) && *len + 2 < n) {
      int w = _snprintf_s(buf + *len, n - *len, _TRUNCATE, " %.28s", getstr(rawtsvalue(gkey(nd))));
      if (w < 0) { *len = n - 1; return; }
      *len += (size_t)w;
      k++;
    }
  }
}

void luai_life_describe (const void *gv, const void *tv, char *buf, size_t n) {
  const global_State *g = (const global_State *)gv;
  const Table *t = (const Table *)tv;
  size_t len = 0;
  int w = _snprintf_s(buf, n, _TRUNCATE, "%s%sarr %d hash %d mt %p keys:",
                      (ttistable(&g->l_registry) && hvalue(&g->l_registry) == t) ? "REGISTRY " : "",
                      (ttistable(gt(g->mainthread)) && hvalue(gt(g->mainthread)) == t) ? "GLOBALS " : "",
                      t->sizearray, sizenode(t), (void *)t->metatable);
  if (w < 0) return;
  len = (size_t)w;
  desc_keys(t, buf, n, &len, 6);
  if (t->metatable && len + 6 < n) {
    w = _snprintf_s(buf + len, n - len, _TRUNCATE, " | mt keys:");
    if (w < 0) return;
    len += (size_t)w;
    desc_keys(t->metatable, buf, n, &len, 4);
  }
}
#endif


#if defined(RADIANT_LUA_GENGC)
/* [perf] where a minor-mode walk of tmudata starts (the element BEFORE the first one to visit; NULL: nothing to visit).
** tmudata is FIFO (separateudata appends at the tail, GCTM takes the head), and in minor mode its head is a "settled"
** prefix up to g->tmuold: udata that are old and black, as 5.5 leaves them in tobefnz, and need no work in a young
** collection (5.5 markold only re-marks OLD1, markbeingfnz only white ones, sweepgen keeps OLD as is). Without it every
** young collection re-walked the whole backlog three times: after a major cycle (~1 M udata waiting) young collections
** took 330-460 ms (run 20261117_110309). Major cycles walk everything (5.1 marktmu). */
static GCObject *tmu_walkstart (global_State *g) {
  if (g->tmudata == NULL) return NULL;
  if (isgenminor(g) && g->tmuold != NULL)
    return g->tmuold == g->tmudata ? NULL : g->tmuold;
  return g->tmudata;  /* the tail: the walk starts at the head */
}

#if defined(RADIANT_LUA_GENCHECK)
static int gen_brk (void) {  /* checker self-tests: RADIANT_LUA_GENBREAK=n breaks rule n on purpose */
  static int brk = -1;
  if (brk < 0) brk = luai_gcenv_int("RADIANT_LUA_GENBREAK", 0);
  return brk;
}
#define ukeep_off()	(gen_brk() == 9)  /* checker self-test 9: holders of young userdata not kept visited */
#else
#define ukeep_off()	0
#endif

/*
** [perf] Userdata age K > 2 (RADIANT_LUA_GCUDATAAGE; docs\lua_generational_gc.md "Zombie fix (b)"). A userdata stays
** young for K young collections instead of 5.5's two, so a luabind object that dies a few seconds after its birth is
** finalized by a young collection, not minutes later by the next major one (its C++ side - pathfinder destinations,
** traces - keeps working until then). Stage = young collections survived: 0 new, 1 survival, k = G_USURV2 + k - 2.
** `ustays': a young userdata that is still young after the current young collection: whatever holds it must be visited
** by the next one too. 5.5 gets this for free: every object is old after two collections, exactly as long as touched1 /
** touched2, registry cards 1 / 2 and the old1 re-mark last. With K > 2 the holder stays visited instead:
**   - an old table or C closure traversed in a young collection that holds one: touched1 again (back into `grayagain');
**   - a closed upvalue made old (markold) that holds one: the value becomes old0 (5.5's forward barrier);
**   - registry cards / the hash part holding one: dirty again (and when the whole registry is traversed: their cards).
** Threads are traversed by every young collection; udata, protos and strings cannot hold userdata. With K = 2 every rule
** and branch is skipped (genudage > 2 tests): exactly the 5.5 behaviour of before.
*/
#define GEN_UDATAAGE	4
#define ustage(o)	(getage(o) == G_NEW ? 0 : getage(o) == G_SURVIVAL ? 1 : getage(o) - G_USURV2 + 2)
#define ustays(g,o)	((o)->gch.tt == LUA_TUSERDATA && !isold(o) && ustage(o) + 1 < (g)->genudage)
#define ustaysv(g,v)	(ttisuserdata(v) && ustays(g, gcvalue(v)))
/* a holder visited by a young collection that is old: markold made the old1 ones old, touched ones come from grayagain
** (old0 ones are visited again as old1 by the next markold) */
#define holder_old(o)	(getage(o) == G_OLD || getage(o) == G_TOUCHED1 || getage(o) == G_TOUCHED2)
#define ukeep_on(g)	(isgenminor(g) && (g)->genudage > 2 && !ukeep_off())

static int gen_udage (void) {
  static int k = -1;
  if (k < 0) {
    k = luai_gcenv_int("RADIANT_LUA_GCUDATAAGE", GEN_UDATAAGE);
    if (k < 2) k = 2;
    if (k > GEN_UMAXK) k = GEN_UMAXK;
  }
  return k;
}

static void o1_reset (global_State *g);

/* segment B partitions all at `p' (entering minor mode: every region before the old part is empty, nothing is old1; or
** leaving it); K is fixed here */
static void gen_setpartsB (global_State *g, GCObject *p) {
  int k;
  o1_reset(g);
  g->genudage = cast_byte(gen_udage());
  g->usurvival = g->uold1 = g->ureallyold = p;
  for (k = 0; k < GEN_UMAXK - 2; k++) g->ucohort[k] = p;
}

static int gen_tablekeeps (global_State *g, Table *h) {  /* does table h hold a userdata that stays young? */
  int i = h->sizearray;
  while (i--) if (ustaysv(g, &h->array[i])) return 1;
  i = sizenode(h);
  while (i--) {
    Node *n = gnode(h, i);
    if (!ttisnil(gval(n)) && (ustaysv(g, key2tval(n)) || ustaysv(g, gval(n)))) return 1;
  }
  return 0;
}
#if defined(RADIANT_LUA_REGCARDS)
static void gen_regkeep (global_State *g, Table *h);
#endif

/* rings of udata waiting for their finalizer (5.1 tmudata layout: pointer to the last element, circular) */
static void ring_append (GCObject **ring, GCObject *o) {
  if (*ring == NULL)
    *ring = o->gch.next = o;
  else {
    o->gch.next = (*ring)->gch.next;
    (*ring)->gch.next = o;
    *ring = o;
  }
}

static void ring_merge (GCObject **dst, GCObject **src) {  /* append ring *src after ring *dst, *src becomes empty */
  if (*src == NULL) return;
  if (*dst != NULL) {
    GCObject *dhead = (*dst)->gch.next;
    (*dst)->gch.next = (*src)->gch.next;
    (*src)->gch.next = dhead;
  }
  *dst = *src;
  *src = NULL;
}

/* this young collection's separated udata in separation order, for a prefetched aging walk (a ring walk is one cache
** miss per element, an array lets the CPU fetch ahead). `before': tmuyoung's last element before the separation. */
typedef struct TmuBatch { GCObject **v; size_t n, cap; int bad; GCObject *before; } TmuBatch;

static TmuBatch *tmub_get (global_State *g) {
  if (g->tmubatch == NULL) g->tmubatch = calloc(1, sizeof(TmuBatch));
  return (TmuBatch *)g->tmubatch;
}

/* [perf] objects that became old1 since the last young collection, for markold. 5.5 (and this port until 2026-11-17)
** finds them by walking segment A from `firstold1' and the whole young part of segment B: ~16 ms per young collection on
** the 200 save (run 20261117_180654), pointer chasing over every young object, longer with userdata age K > 2. Every way
** an object gets age old1 inside a list pushes it here: the young sweeps (gen_survive), an upvalue closed during a sweep
** and relinked as old1 (luaC_linkupval), a finalized old1 userdata relinked at the head (GCTM). Old objects are never freed
** by young collections and the list is emptied whenever minor mode is entered or left, so its entries stay valid. If it
** cannot grow (`bad', or no header) markold falls back to the walks for that collection. */
typedef struct Old1Vec { GCObject **v; size_t n, cap; int bad; } Old1Vec;

static void o1_push (global_State *g, GCObject *o) {
  Old1Vec *a = (Old1Vec *)g->old1vec;
  if (a == NULL || a->bad) return;
  if (a->n == a->cap) {
    size_t nc = a->cap ? a->cap * 2 : 65536;
    GCObject **v = (GCObject **)realloc(a->v, nc * sizeof(GCObject *));
    if (v == NULL) { a->bad = 1; return; }
    a->v = v; a->cap = nc;
  }
  a->v[a->n++] = o;
}

static void o1_reset (global_State *g) {  /* minor mode entered or left: nothing is old1 (or nothing uses the list) */
  Old1Vec *a = (Old1Vec *)g->old1vec;
  if (a == NULL) a = (Old1Vec *)(g->old1vec = calloc(1, sizeof(Old1Vec)));  /* NULL: the walks, always */
  if (a != NULL) { a->n = 0; a->bad = 0; }
}

static void tmub_push (TmuBatch *b, GCObject *o) {
  if (b == NULL || b->bad) return;
  if (b->n == b->cap) {
    size_t nc = b->cap ? b->cap * 2 : 65536;
    GCObject **v = (GCObject **)realloc(b->v, nc * sizeof(GCObject *));
    if (v == NULL) { b->bad = 1; return; }  /* the aging walk falls back to the ring */
    b->v = v; b->cap = nc;
  }
  b->v[b->n++] = o;
}
#endif

void luaC_genfree (global_State *g) {
#if defined(RADIANT_LUA_GENGC)
  TmuBatch *b = (TmuBatch *)g->tmubatch;
  Old1Vec *a = (Old1Vec *)g->old1vec;
  if (b) { free(b->v); free(b); }
  g->tmubatch = NULL;
  if (a) { free(a->v); free(a); }
  g->old1vec = NULL;
  if (g->gcsnap) free(g->gcsnap);
  g->gcsnap = NULL;
#else
  (void)g;
#endif
}

static void marktmu (global_State *g) {
  GCObject *u = g->tmudata;
#if defined(RADIANT_LUA_GCPREFETCH)
  GCPf *pf = (GCPf *)g->gcpf;
  size_t k = 0;
#endif
#if defined(RADIANT_LUA_GENGC)
  u = tmu_walkstart(g);
#endif
  if (u) {
    do {
      u = u->gch.next;
#if defined(RADIANT_LUA_GCPREFETCH)
      if (pf && k < pf->tmu.n && pf->tmu.v[k] == u) {  /* this cycle's separated udata, in order */
        k++;
        if (k + PF_DIST < pf->tmu.n) pf_fetch(pf->tmu.v[k + PF_DIST]);
      }
#endif
      makewhite(g, u);  /* may be marked, if left from previous GC */
      reallymarkobject(g, u);
    } while (u != g->tmudata);
  }
}


/* [perf] item 21 statistics: what the latest luaC_separateudata on this thread walked and moved */
static thread_local unsigned long long sep_walked, sep_moved;
#if defined(RADIANT_LUA_GCSEPSWEEP)
static void sep_finish (global_State *g);  /* [perf] item 21 (below) */
#endif

/* move `dead' udata that need finalization to list `tmudata' */
size_t luaC_separateudata (lua_State *L, int all) {
  global_State *g = G(L);
  size_t deadmem = 0;
  unsigned long long nwalk = 0, nmove = 0;  /* [perf] statistics */
#if defined(RADIANT_LUA_GCSEPSWEEP)
  /* [perf] item 21, lua_close during a sepsweep sweep: first the separations the sweep has not reached yet, in list
  ** order (5.1 had them in tmudata already, in front of everything lua_close separates) */
  if (all && g->gcsepsweep) sep_finish(g);
#endif
  GCObject **p = &g->mainthread->next;
  GCObject *curr;
  GCObject *stop = NULL;  /* [perf] gen mode: a young collection only checks young udata (5.5 separatetobefnz) */
#if defined(RADIANT_LUA_GENGC)
  if (isgenminor(g) && !all) stop = g->uold1;
#if defined(RADIANT_LUA_GCPREFETCH)
  snap_stop(g);  /* this walk removes nodes: a snapshot cursor must never outlive it (finished before atomic() anyway) */
#endif
  if (all && g->gckind != KGC_INC) {
    /* lua_close separates every udata, the partition nodes included: leave gen mode first, so GCTM relinks at the head
    ** like 5.1 (relinking after a `ureallyold' that is now in the ring put objects back into it: finalized twice, lost) */
    ring_merge(&g->tmudata, &g->tmuyoung);
    g->gckind = KGC_INC;
    g->gcsweep2old = 0;
    g->survival = g->old1 = g->reallyold = g->firstold1 = NULL;
    gen_setpartsB(g, NULL);
    g->tmuold = NULL;
  }
#endif
#if defined(RADIANT_LUA_GCPREFETCH)
  /* [perf] hints for every walk except lua_close's. Young collections too (since 2026-11-17 evening): their walk is the young
  ** part of the list = `cre' reversed + the last young walk's survivors, and what it keeps (pf->next -> prev) is exactly the
  ** list the young userdata sweep visits next, which prefetches from it (ys_hint) */
  GCPf *pf = all ? NULL : pf_get(g);
  if (pf) {
    size_t need = pf->prev.n + pf->cre.n;  /* the list can only hold these (plus any unlogged) */
    need += need / 4 + 65536;
    pf->next.n = 0; pf->tmu.n = 0;
    if (!pf_reserve(&pf->next, need) || !pf_reserve(&pf->tmu, need)) pf = NULL;  /* no hints this cycle */
  }
#endif
  while ((curr = *p) != stop) {
#if defined(RADIANT_LUA_GCPREFETCH)
    if (pf) pf_hint(pf, curr);
#endif
    nwalk++;
    if (!(iswhite(curr) || all) || isfinalized(gco2u(curr))) {
#if defined(RADIANT_LUA_GCPREFETCH)
      pf_kept(pf, curr);
#endif
      p = &curr->gch.next;  /* don't bother with them */
    }
    else if (fasttm(L, gco2u(curr)->metatable, TM_GC) == NULL) {
      markfinalized(gco2u(curr));  /* don't need finalization */
#if defined(RADIANT_LUA_GCPREFETCH)
      pf_kept(pf, curr);
#endif
      p = &curr->gch.next;
    }
    else {  /* must call its gc method */
      deadmem += sizeudata(gco2u(curr));
      markfinalized(gco2u(curr));
#if defined(RADIANT_LUA_GENGC)
      if (curr == g->usurvival)  /* removing the first survival udata: keep the partition pointer valid */
        g->usurvival = curr->gch.next;
      if (g->genudage > 2) {  /* [perf] userdata age K > 2: the older young regions' starts too */
        int k;
        for (k = 0; k < g->genudage - 2; k++)
          if (curr == g->ucohort[k]) g->ucohort[k] = curr->gch.next;
      }
#endif
      *p = curr->gch.next;
      g->tmucount++;  /* [perf] */
      nmove++;
#if defined(RADIANT_LUA_GENGC)
      if (isgenminor(g) && !all) {
        /* [perf] young collection: its own ring (finalized before a major cycle's backlog), and marked right here while
        ** the object is in cache (5.1 marktmu: makewhite + reallymarkobject; gen_atomic re-marked the older waiting
        ** ones before this walk, and marking only grays tables, so no separation decision changes) */
        ring_append(&g->tmuyoung, curr);
#if defined(RADIANT_LUA_GENCHECK)
        if (gen_brk() != 5)  /* checker self-test: RADIANT_LUA_GENBREAK=5 leaves new ones unmarked */
#endif
        { makewhite(g, curr); reallymarkobject(g, curr); }
        tmub_push((TmuBatch *)g->tmubatch, curr);
        continue;
      }
      if (g->gckind == KGC_GENMAJOR)  /* [perf] major cycle of gen mode: its survivors all turn old (sweep-to-old), and
                                      ** these are kept alive by marktmu: old now, so the switch back needs no walk */
        setage(curr, G_OLD);
#endif
      /* link `curr' at the end of `tmudata' list */
      if (g->tmudata == NULL)  /* list is empty? */
        g->tmudata = curr->gch.next = curr;  /* creates a circular list */
      else {
        curr->gch.next = g->tmudata->gch.next;
        g->tmudata->gch.next = curr;
        g->tmudata = curr;
      }
#if defined(RADIANT_LUA_GCPREFETCH)
      if (pf) pf_push_nogrow(&pf->tmu, curr);
#endif
    }
  }
#if defined(RADIANT_LUA_GCPREFETCH)
  if (pf) {  /* survivors become the next cycle's hints; the head log starts over */
    GCPfVec t = pf->prev; pf->prev = pf->next; pf->next = t;
    pf->cre.n = 0;
  }
  else if (!all && g->gcpf) ((GCPf *)g->gcpf)->cre.n = 0;
#endif
  sep_walked = nwalk;
  sep_moved = nmove;
  return deadmem;
}


/* relink 0 ([perf] GC 2a): atomic() re-traverses a table already linked in g->weak (its gclist is the link): it is not
** linked again, and a table that is no longer weak loses its weak bits so cleartable() leaves it alone. */
static int traversetable_ (global_State *g, Table *h, int relink) {
  int i;
  int weakkey = 0;
  int weakvalue = 0;
  const TValue *mode;
#if defined(RADIANT_LUA_GENGC)
  /* [perf] userdata age K > 2: an old table holding a userdata that stays young is visited by the next young
  ** collection too (touched1). The registry keeps its young userdata in dirty cards / the hash flag instead. */
  int ychk = ukeep_on(g) && holder_old(obj2gco(h)), yfound = 0;
#if defined(RADIANT_LUA_REGCARDS)
  if (ychk && ttistable(&g->l_registry) && h == hvalue(&g->l_registry)) { gen_regkeep(g, h); ychk = 0; }
#endif
#endif
  if (h->metatable)
    markobject(g, h->metatable);
  mode = gfasttm(g, h->metatable, TM_MODE);
  if (mode && ttisstring(mode)) {  /* is there a weak mode? */
    weakkey = (strchr(svalue(mode), 'k') != NULL);
    weakvalue = (strchr(svalue(mode), 'v') != NULL);
    if (weakkey || weakvalue) {  /* is really weak? */
      h->marked &= ~(KEYWEAK | VALUEWEAK);  /* clear bits */
      h->marked |= cast_byte((weakkey << KEYWEAKBIT) |
                             (weakvalue << VALUEWEAKBIT));
      if (relink) {
        h->gclist = g->weak;  /* must be cleared after GC, ... */
        g->weak = obj2gco(h);  /* ... so put in the appropriate list */
      }
    }
  }
  if (!relink) {  /* [perf] GC 2a: still linked in g->weak */
    if (!(weakkey || weakvalue)) h->marked &= ~(KEYWEAK | VALUEWEAK);  /* no longer weak: cleartable skips it */
  }
  else if (g->gcwkon)
    h->gcwk = cast_byte(weakkey || weakvalue);  /* [perf] GC 2a: linked in g->weak (read for black tables only) */
  if (weakkey && weakvalue) {
#if defined(RADIANT_LUA_GENGC)
    if (ychk && gen_tablekeeps(g, h)) setage(obj2gco(h), G_TOUCHED1);  /* its dead entries must be cleared then */
#endif
    return 1;
  }
  if (!weakvalue) {
    i = h->sizearray;
    while (i--) {
      markvalue(g, &h->array[i]);
#if defined(RADIANT_LUA_GENGC)
      if (ychk && !yfound) yfound = ustaysv(g, &h->array[i]);
#endif
    }
  }
#if defined(RADIANT_LUA_GENGC)
  else if (ychk) {
    i = h->sizearray;
    while (i-- && !yfound) yfound = ustaysv(g, &h->array[i]);
  }
#endif
  i = sizenode(h);
  while (i--) {
    Node *n = gnode(h, i);
    lua_assert(ttype(gkey(n)) != LUA_TDEADKEY || ttisnil(gval(n)));
    if (ttisnil(gval(n)))
      removeentry(n);  /* remove empty entries */
    else {
      lua_assert(!ttisnil(gkey(n)));
      if (!weakkey) markvalue(g, gkey(n));
      if (!weakvalue) markvalue(g, gval(n));
#if defined(RADIANT_LUA_GENGC)
      if (ychk && !yfound) yfound = ustaysv(g, key2tval(n)) || ustaysv(g, gval(n));
#endif
    }
  }
#if defined(RADIANT_LUA_GENGC)
  if (yfound) setage(obj2gco(h), G_TOUCHED1);  /* genlink (strong) / correctgraylists (weak) keep it listed */
#endif
  return weakkey || weakvalue;
}
#define traversetable(g,h)	traversetable_((g), (h), 1)


/*
** All marks are conditional because a GC may happen while the
** prototype is still being created
*/
static void traverseproto (global_State *g, Proto *f) {
  int i;
  if (f->source) stringmark(f->source);
  for (i=0; i<f->sizek; i++)  /* mark literals */
    markvalue(g, &f->k[i]);
  for (i=0; i<f->sizeupvalues; i++) {  /* mark upvalue names */
    if (f->upvalues[i])
      stringmark(f->upvalues[i]);
  }
  for (i=0; i<f->sizep; i++) {  /* mark nested protos */
    if (f->p[i])
      markobject(g, f->p[i]);
  }
  for (i=0; i<f->sizelocvars; i++) {  /* mark local-variable names */
    if (f->locvars[i].varname)
      stringmark(f->locvars[i].varname);
  }
}



static void traverseclosure (global_State *g, Closure *cl) {
  markobject(g, cl->c.env);
  if (cl->c.isC) {
    int i;
#if defined(RADIANT_LUA_GENGC)
    int ychk = ukeep_on(g) && holder_old(obj2gco(cl)), yfound = 0;  /* [perf] userdata age K > 2 (traversetable) */
#endif
    for (i=0; i<cl->c.nupvalues; i++) {  /* mark its upvalues */
      markvalue(g, &cl->c.upvalue[i]);
#if defined(RADIANT_LUA_GENGC)
      if (ychk && !yfound) yfound = ustaysv(g, &cl->c.upvalue[i]);
#endif
    }
#if defined(RADIANT_LUA_GENGC)
    if (yfound) setage(obj2gco(cl), G_TOUCHED1);  /* genlink keeps it in `grayagain' */
#endif
  }
  else {
    int i;
    lua_assert(cl->l.nupvalues == cl->l.p->nups);
    markobject(g, cl->l.p);
    for (i=0; i<cl->l.nupvalues; i++)  /* mark its upvalues */
      markobject(g, cl->l.upvals[i]);
  }
}


static void checkstacksizes (lua_State *L, StkId max) {
  int ci_used = cast_int(L->ci - L->base_ci);  /* number of `ci' in use */
  int s_used = cast_int(max - L->stack);  /* part of stack in use */
  if (L->size_ci > LUAI_MAXCALLS)  /* handling overflow? */
    return;  /* do not touch the stacks */
  if (4*ci_used < L->size_ci && 2*BASIC_CI_SIZE < L->size_ci)
    luaD_reallocCI(L, L->size_ci/2);  /* still big enough... */
  condhardstacktests(luaD_reallocCI(L, ci_used + 1));
  if (4*s_used < L->stacksize &&
      2*(BASIC_STACK_SIZE+EXTRA_STACK) < L->stacksize)
    luaD_reallocstack(L, L->stacksize/2);  /* still big enough... */
  condhardstacktests(luaD_reallocstack(L, s_used));
}


static void traversestack (global_State *g, lua_State *l) {
  StkId o, lim;
  CallInfo *ci;
  markvalue(g, gt(l));
  lim = l->top;
  for (ci = l->base_ci; ci <= l->ci; ci++) {
    lua_assert(ci->top <= l->stack_last);
    if (lim < ci->top) lim = ci->top;
  }
  for (o = l->stack; o < l->top; o++)
    markvalue(g, o);
  for (; o <= lim; o++)
    setnilvalue(o);
  checkstacksizes(l, lim);
}


/*
** traverse one gray object, turning it to black.
** Returns `quantity' traversed.
*/
#if defined(RADIANT_LUA_GENGC)
/*
** [perf] gen mode (5.5 genlink): a strong table just traversed in a young collection goes back to `grayagain' if it was
** touched in this cycle (it must be visited again next cycle: its new references are only "survival" then); a table
** touched in the previous cycle becomes regular old.
*/
static void genlink (global_State *g, GCObject *o, GCObject **gclist) {
  if (getage(o) == G_TOUCHED1) {
    black2gray(o);
    *gclist = g->grayagain;
    g->grayagain = o;
  }
  else if (getage(o) == G_TOUCHED2)
    setage(o, G_OLD);
}
#endif

static l_mem propagatemark (global_State *g) {
  GCObject *o = g->gray;
  /* [perf] gen mode: touched2 tables wait in `grayagain' black on purpose (5.5 correctgraylist) and are traversed again */
  lua_assert(isgray(o) || (isgenminor(g) && getage(o) == G_TOUCHED2));
  gray2black(o);
  switch (o->gch.tt) {
    case LUA_TTABLE: {
      Table *h = gco2h(o);
      g->gray = h->gclist;
      if (traversetable(g, h)) {  /* table is weak? */
        if (!g->gcwkon)
          black2gray(o);  /* keep it gray */
        /* [perf] GC 2a: black; the first barrier after this re-grays it and files it for atomic() (wk_push) */
      }
#if defined(RADIANT_LUA_GENGC)
      else if (isgenminor(g))
        genlink(g, o, &h->gclist);
#endif
      return sizeof(Table) + sizeof(TValue) * h->sizearray +
                             sizeof(Node) * sizenode(h);
    }
    case LUA_TFUNCTION: {
      Closure *cl = gco2cl(o);
      g->gray = cl->c.gclist;
      traverseclosure(g, cl);
#if defined(RADIANT_LUA_GENGC)
      if (isgenminor(g) && g->genudage > 2)  /* [perf] a C closure kept for its young userdata (traverseclosure) */
        genlink(g, o, &cl->c.gclist);
#endif
      return (cl->c.isC) ? sizeCclosure(cl->c.nupvalues) :
                           sizeLclosure(cl->l.nupvalues);
    }
    case LUA_TTHREAD: {
      lua_State *th = gco2th(o);
      g->gray = th->gclist;
      th->gclist = g->grayagain;
      g->grayagain = o;
      black2gray(o);
      traversestack(g, th);
      return sizeof(lua_State) + sizeof(TValue) * th->stacksize +
                                 sizeof(CallInfo) * th->size_ci;
    }
    case LUA_TPROTO: {
      Proto *p = gco2p(o);
      g->gray = p->gclist;
      traverseproto(g, p);
      return sizeof(Proto) + sizeof(Instruction) * p->sizecode +
                             sizeof(Proto *) * p->sizep +
                             sizeof(TValue) * p->sizek + 
                             sizeof(int) * p->sizelineinfo +
                             sizeof(LocVar) * p->sizelocvars +
                             sizeof(TString *) * p->sizeupvalues;
    }
    default: lua_assert(0); return 0;
  }
}


static size_t propagateall (global_State *g) {
  size_t m = 0;
  while (g->gray) m += propagatemark(g);
  return m;
}


/*
** [perf] Item 21: "separate in the sweep" (RADIANT_LUA_GCSEPSWEEP; switch RADIANT_LUA_GCSEPSWEEP = features.ini
** lua_gc_sepsweep: 0 off, 1 on, 2 verify). Read at every atomic().
** 5.1's atomic() walks the whole userdata list (luaC_separateudata) to move the dead ones with __gc to `tmudata', then
** marks them again (marktmu): in game ~1.7 M userdata, most of a ~72 ms pause. With the switch on, atomic() leaves them
** in the list; the incremental sweep, which visits every userdata header anyway, moves each dead one that 5.1 would have
** separated to the end of `tmudata' when it reaches it. The same set in the same order (between atomic() and the sweep
** nothing reorders the userdata list: new ones go to its head, only the sweep unlinks), and GCSfinalize starts after the
** same number of sweep steps (a separated userdata does not count toward a step's GCSWEEPMAX: 5.1 had removed it).
** What keeps 5.1's results:
**  - pins: every table that is the metatable or env of a not-finalized userdata, collected since the previous atomic()
**    (new userdata, lua_setmetatable / lua_setfenv on one, the sweep for every one it keeps), is marked where 5.1 ran
**    marktmu: what a separated userdata's finalizer can reach stays alive (tables are swept before the userdata segment);
**  - pin mode: marking from 5.1's separation point on (pins, leftovers in tmudata) leaves a dead userdata that has __gc
**    white (the sweep separates it; its metatable / env are marked as marktmu would) and gives a dead one without __gc
**    FINALIZEDBIT, as luaC_separateudata did before marktmu resurrected it;
**  - cleartable keeps a white userdata KEY that is not finalized and has __gc (iscleared; 5.1 had made it black);
**  - the sweep decides with atomic()'s view: each pin's __gc presence is snapshotted there, and a dead userdata whose
**    metatable is replaced before the sweep reaches it keeps the decision in its header (SEPDECIDEDBIT / SEPGCBIT);
**  - estimate: a separated userdata's size is taken off when it is separated (5.1: in atomic()); equal by the sweep's end.
** The one allowed difference (GC timing): a pinned table that 5.1 would have freed in this cycle (metatable / env of a
** userdata that died without needing finalization, or one replaced since) lives one more cycle, with what it reaches
** (pinswhite counts white pins: an upper bound). Today's atomic() (classic) runs when the switch is off, during the save's
** lazy full GC, and while the pin set is incomplete (first cycle, an allocation failure); lua_close first finishes the
** sweep's pending separations (sep_finish), then separates as before.
** Verify (2): atomic() also walks the list read-only as 5.1 would (count + order hash, and every such userdata's
** metatable / env marked after the pins: if not, they are marked then and counted); the sweep's separations are compared
** at its end (radiant_gcphases verifycycles / verifymismatch).
*/
#if defined(RADIANT_LUA_GCSEPSWEEP)
#include <stddef.h>

extern int luai_fullgc_lazy;  /* (below) */

#if defined(RADIANT_LUA_GCCHECK)
/* checker builds: RADIANT_LUA_SEPBREAK=n breaks rule n on purpose (run_matrix.ps1 self-tests; each must be caught):
** 1 a separated userdata counts toward the sweep step, 2 the first white pin of every atomic() is not marked, 3 no
** cleartable key rule, 4 no pin mode (pins mark dead finalizable userdata black), 5 the sweep decides with the current
** metatable / __gc instead of atomic()'s snapshot */
extern "C" void luai_genlog (const char *fmt, ...);  /* lradiant_stats.c */
extern "C" void luai_gcabort (void);  /* lradiant_stats.c: abort() with exit code 3, no error-report dialog */
static int sep_brk (void) {
  static int b = -1;
  if (b < 0) b = luai_gcenv_int("RADIANT_LUA_SEPBREAK", 0);
  return b;
}
#define SEPBRK(n)	(sep_brk() == (n))
/* lobject.h checkliveness: a dead (old-white) object reached by the mutator is allowed only as a userdata waiting for
** this sweep to separate it */
int luaC_seppending (const void *gv, const GCObject *o) {
  const global_State *g = (const global_State *)gv;
  return g->gcsepsweep && o->gch.tt == LUA_TUSERDATA && !testbit(o->gch.marked, FINALIZEDBIT);
}
#else
#define SEPBRK(n)	0
#endif

#define SEP_CACHE	256
#define SEP_HASH0	0xCBF29CE484222325ull
#define sep_hashstep(h,o)	(((h) ^ (unsigned long long)(size_t)(o)) * 0x100000001B3ull)

typedef struct PinSet { Table **k; lu_byte *gc; size_t cap, n; } PinSet;  /* open addressing, cap a power of two */

typedef struct GCSep {
  PinSet build;              /* pins collected since the latest atomic(), for the next one */
  PinSet mark;               /* the latest atomic()'s pins, with their __gc presence then (the sweep's decisions) */
  Table *bcache[SEP_CACHE];  /* build: recently inserted (most inserts are the same few class metatables / envs) */
  Table *mcache[SEP_CACHE];  /* mark: recently looked up, and their __gc presence */
  lu_byte mcgc[SEP_CACHE];
  int mode;                  /* the switch at the latest atomic(): 0 off, 1 on, 2 verify */
  int collecting;            /* the build set is being filled (the switch was on at the latest atomic()) */
  int ok;                    /* ... and no insert failed since it was cleared */
  int swept;                 /* ... and a whole sweep has added its userdata since */
  unsigned long long nsep, hash, anomalies;  /* this sweep: separated, their order hash, decisions without a snapshot */
  int verifying;             /* this sweep is compared with atomic()'s 5.1 walk */
  int shadowfail;            /* ... which could not be recorded (allocation) or found a userdata marked by the pins */
  GCObject **shadow;         /* verify: the userdata 5.1 would have separated, in order */
  size_t nshadow, capshadow;
  unsigned long long shash, unpinned;
} GCSep;

static size_t pin_hash (const Table *t) {
  return (size_t)((((unsigned long long)(size_t)t >> 4) * 0x9E3779B97F4A7C15ull) >> 32);
}
#define pin_ci(t)	((((size_t)(t) >> 4) ^ ((size_t)(t) >> 12)) & (SEP_CACHE - 1))

static int pinset_grow (PinSet *s) {
  size_t ncap = s->cap ? s->cap * 2 : 1024, i;
  Table **nk = (Table **)calloc(ncap, sizeof(Table *));
  lu_byte *ng = (lu_byte *)calloc(ncap, 1);
  if (nk == NULL || ng == NULL) { free(nk); free(ng); return 0; }
  for (i = 0; i < s->cap; i++) {
    if (s->k[i]) {
      size_t j = pin_hash(s->k[i]) & (ncap - 1);
      while (nk[j]) j = (j + 1) & (ncap - 1);
      nk[j] = s->k[i];
      ng[j] = s->gc[i];
    }
  }
  free(s->k); free(s->gc);
  s->k = nk; s->gc = ng; s->cap = ncap;
  return 1;
}

static int pinset_add (PinSet *s, Table *t) {
  size_t j;
  if (2 * (s->n + 1) > s->cap && !pinset_grow(s)) return 0;
  j = pin_hash(t) & (s->cap - 1);
  while (s->k[j]) {
    if (s->k[j] == t) return 1;
    j = (j + 1) & (s->cap - 1);
  }
  s->k[j] = t;
  s->gc[j] = 0;
  s->n++;
  return 1;
}

static ptrdiff_t pinset_find (const PinSet *s, const Table *t) {
  size_t j;
  if (s->cap == 0) return -1;
  j = pin_hash(t) & (s->cap - 1);
  while (s->k[j]) {
    if (s->k[j] == t) return (ptrdiff_t)j;
    j = (j + 1) & (s->cap - 1);
  }
  return -1;
}

static void pinset_clear (PinSet *s) {
  if (s->k) memset(s->k, 0, s->cap * sizeof(Table *));
  s->n = 0;
}

void luaC_sepfree (global_State *g) {
  GCSep *s = (GCSep *)g->gcsep;
  if (s == NULL) return;
  free(s->build.k); free(s->build.gc); free(s->mark.k); free(s->mark.gc); free(s->shadow);
  free(s);
  g->gcsep = NULL;
}

static void sep_pin (GCSep *s, Table *t) {
  size_t c = pin_ci(t);
  if (s->bcache[c] == t) return;
  s->bcache[c] = t;
  if (!pinset_add(&s->build, t)) s->ok = 0;  /* incomplete: the next atomic() is a classic one */
}

void luaC_sepnote_ (global_State *g, Udata *u, Table *t) {
  GCSep *s = (GCSep *)g->gcsep;
  if (t == NULL || !s->collecting || isfinalized(&u->uv) || isdead(g, obj2gco(u))) return;
  sep_pin(s, t);
}

/* atomic()'s decision for a dead, not finalized userdata: had it __gc then? */
static int sep_hasgc (global_State *g, GCSep *s, Udata *u) {
  Table *mt;
  size_t c;
  ptrdiff_t j;
  if (SEPBRK(5)) return gfasttm(g, u->uv.metatable, TM_GC) != NULL;  /* checker self-test */
  if (testbit(u->uv.marked, SEPDECIDEDBIT)) return testbit(u->uv.marked, SEPGCBIT) != 0;
  mt = u->uv.metatable;
  if (mt == NULL) return 0;
  c = pin_ci(mt);
  if (s->mcache[c] == mt) return s->mcgc[c];
  j = pinset_find(&s->mark, mt);
  if (j < 0) {  /* not pinned: cannot happen with a complete pin set (verify counts it as a mismatch) */
    s->anomalies++;
    return gfasttm(g, mt, TM_GC) != NULL;
  }
  s->mcache[c] = mt;
  s->mcgc[c] = s->mark.gc[j];
  return s->mark.gc[j];
}

void luaC_sepsetmt (lua_State *L, Udata *u) {
  global_State *g = G(L);
  GCSep *s = (GCSep *)g->gcsep;
  if (!g->gcsepsweep || s == NULL) return;
  if (!isdead(g, obj2gco(u)) || isfinalized(&u->uv) || testbit(u->uv.marked, SEPDECIDEDBIT)) return;
  if (sep_hasgc(g, s, u)) l_setbit(u->uv.marked, SEPGCBIT);  /* a dead one waiting for the sweep: decide now */
  l_setbit(u->uv.marked, SEPDECIDEDBIT);
}

/* pin mode (reallymarkobject): 1 = u stays white for the sweep to separate (5.1 had separated it before this point) */
static int sep_pinud (global_State *g, Udata *u) {
  if (isfinalized(&u->uv) || SEPBRK(4)) return 0;
  if (gfasttm(g, u->uv.metatable, TM_GC) == NULL) {
    markfinalized(&u->uv);  /* 5.1: no __gc -> finalized by luaC_separateudata, then marked like any reachable one */
    return 0;
  }
  if (u->uv.metatable) markobject(g, u->uv.metatable);  /* what marktmu did */
  markobject(g, u->uv.env);
  return 1;
}

/* append a userdata to the end of the `tmudata' ring (luaC_separateudata's list surgery) */
static void sep_tmu_append (global_State *g, GCObject *curr) {
  if (g->tmudata == NULL)
    g->tmudata = curr->gch.next = curr;
  else {
    curr->gch.next = g->tmudata->gch.next;
    g->tmudata->gch.next = curr;
    g->tmudata = curr;
  }
}

/* separate dead userdata `curr' (unlinked by the caller): black + FINALIZEDBIT like 5.1's marktmu left it */
static void sep_separate (global_State *g, GCSep *s, GCObject *curr) {
  curr->gch.marked = cast_byte((curr->gch.marked & maskmarks &
                                ~(bitmask(SEPDECIDEDBIT) | bitmask(SEPGCBIT))) | bitmask(BLACKBIT) | bitmask(FINALIZEDBIT));
  g->tmucount++;
  sep_tmu_append(g, curr);
  g->estimate -= sizeudata(gco2u(curr));  /* 5.1: atomic()'s udsize */
  s->nsep++;
  s->hash = sep_hashstep(s->hash, curr);
}

/* the switch, at every atomic(); returns how this atomic() treats the userdata (LUAI_GCPH_*) */
static int sep_begin (global_State *g) {
  int mode = luai_gcenv_int("RADIANT_LUA_GCSEPSWEEP", 0);
  GCSep *s = (GCSep *)g->gcsep;
  if (g->gckind != KGC_INC) {
    /* [perf] gen mode (the atomic() of a major cycle; young collections have their own): sepsweep is incremental-only.
    ** No pins are collected while in gen mode; back in incremental mode the first atomic() starts a new set (NOPINS),
    ** as when the switch is turned on. (A sweep left to sepsweep by an incremental atomic() finishes as it began.) */
    if (s) { s->collecting = 0; s->swept = 0; }
    return LUAI_GCPH_OFF;
  }
  if (mode <= 0) {
    if (s) { s->mode = 0; s->collecting = 0; s->swept = 0; }
    return LUAI_GCPH_OFF;
  }
  if (s == NULL) {
    s = (GCSep *)calloc(1, sizeof(GCSep));
    if (s == NULL) return LUAI_GCPH_NOPINS;
    g->gcsep = s;
  }
  s->mode = mode >= 2 ? 2 : 1;
  if (luai_fullgc_lazy) return LUAI_GCPH_LAZY;  /* luaC_fullgc runs the finalizers right after this atomic() */
  if (!s->collecting || !s->ok || !s->swept) return LUAI_GCPH_NOPINS;
  return LUAI_GCPH_SEP;
}

/* a new build set, filled from this atomic() on */
static void sep_restart (GCSep *s) {
  pinset_clear(&s->build);
  memset(s->bcache, 0, sizeof(s->bcache));
  s->collecting = 1;
  s->ok = 1;
  s->swept = 0;
}

/* mark the pins collected since the previous atomic(); they become this cycle's snapshot */
static void sep_markpins (global_State *g, GCSep *s, LuaiGCPhaseRec *r) {
  size_t i;
  int skip = SEPBRK(2);  /* checker self-test */
  PinSet t = s->mark;
  s->mark = s->build;
  s->build = t;
  memset(s->mcache, 0, sizeof(s->mcache));
  for (i = 0; i < s->mark.cap; i++) {
    Table *h = s->mark.k[i];
    if (h == NULL) continue;
    r->pins++;
    if (iswhite(obj2gco(h))) {
      r->pinswhite++;
      if (skip) skip = 0;
      else reallymarkobject(g, obj2gco(h));
    }
    s->mark.gc[i] = cast_byte(gfasttm(g, h, TM_GC) != NULL);
  }
  sep_restart(s);
}

/* verify: the userdata 5.1's luaC_separateudata would separate now (read-only), in list order */
static void sep_shadow (global_State *g, GCSep *s, LuaiGCPhaseRec *r) {
  GCObject *o;
  s->nshadow = 0;
  s->shash = SEP_HASH0;
  s->shadowfail = 0;
  s->unpinned = 0;
  s->verifying = 1;
  for (o = g->mainthread->next; o; o = o->gch.next) {
    r->udwalked++;
    if (iswhite(o) && !isfinalized(gco2u(o)) && gfasttm(g, gco2u(o)->metatable, TM_GC) != NULL) {
      if (s->nshadow == s->capshadow) {
        size_t nc = s->capshadow ? s->capshadow * 2 : 65536;
        GCObject **nv = (GCObject **)realloc(s->shadow, nc * sizeof(GCObject *));
        if (nv == NULL) { s->shadowfail = 1; s->nshadow = 0; s->capshadow = 0; free(s->shadow); s->shadow = NULL; }
        else { s->shadow = nv; s->capshadow = nc; }
      }
      if (s->nshadow < s->capshadow) s->shadow[s->nshadow++] = o;
      s->shash = sep_hashstep(s->shash, o);
    }
  }
}

/* verify, after the pins: each of them still white (left to the sweep), its metatable / env marked (if not: marked now,
** so nothing is freed before its finalizer runs, and counted) */
static size_t sep_shadowcheck (global_State *g, GCSep *s) {
  size_t i;
#if defined(RADIANT_LUA_GCCHECK)
  {  /* checker builds: fatal, before anything is repaired */
    size_t bad = 0, black = 0;
    for (i = 0; i < s->nshadow; i++) {
      Udata *u = rawgco2u(s->shadow[i]);
      if (!iswhite(s->shadow[i])) black++;
      if ((u->uv.metatable && iswhite(obj2gco(u->uv.metatable))) || iswhite(obj2gco(u->uv.env))) bad++;
    }
    if (bad || black) {
      if (bad) luai_genlog("GCCHECK UNPINNED: %zu userdata waiting for the sweep have a white metatable / env\n", bad);
      if (black) luai_genlog("GCCHECK PINMODE: %zu userdata 5.1 separates were marked by the pins\n", black);
      luai_gcabort();
    }
  }
#endif
  for (i = 0; i < s->nshadow; i++) {
    Udata *u = rawgco2u(s->shadow[i]);
    if (!iswhite(s->shadow[i])) s->shadowfail = 2;
    if (u->uv.metatable && iswhite(obj2gco(u->uv.metatable))) { s->unpinned++; reallymarkobject(g, obj2gco(u->uv.metatable)); }
    if (iswhite(obj2gco(u->uv.env))) { s->unpinned++; reallymarkobject(g, obj2gco(u->uv.env)); }
  }
  return propagateall(g);
}

/* lua_close during a sepsweep sweep: the separations the sweep has not reached yet, in list order */
static void sep_finish (global_State *g) {
  GCSep *s = (GCSep *)g->gcsep;
  GCObject **p = &g->mainthread->next;
  GCObject *curr;
  while ((curr = *p) != NULL) {
    if (isdead(g, curr) && !isfinalized(gco2u(curr))) {
      if (sep_hasgc(g, s, rawgco2u(curr))) {
        *p = curr->gch.next;
        sep_separate(g, s, curr);
        continue;
      }
      markfinalized(gco2u(curr));  /* 5.1: no __gc at atomic() -> finalized there, freed by the sweep */
    }
    p = &curr->gch.next;
  }
  g->gcsepsweep = 0;
}

/* the sweep reached the end of the list */
static void sep_sweepend (global_State *g) {
  GCSep *s = (GCSep *)g->gcsep;
  if (s == NULL) return;
  if (s->collecting) s->swept = 1;  /* every userdata of the list was seen: the build set is complete */
  if (g->gcsepsweep) {
    int mismatch = 0;
    if (s->verifying)
      mismatch = s->shadowfail || s->nsep != s->nshadow || s->hash != s->shash || s->unpinned || s->anomalies;
    luai_gcstat_sweepsep(g, s->nsep, s->verifying, mismatch, s->unpinned, s->anomalies);
#if defined(RADIANT_LUA_GCCHECK)
    if (mismatch || s->anomalies) {
      luai_genlog("GCCHECK ORDER: the sweep separated %llu (hash %016llx), 5.1's walk %zu (hash %016llx); anomalies %llu, "
                  "shadow %d, unpinned %llu\n", s->nsep, s->hash, s->nshadow, s->shash, s->anomalies, s->shadowfail, s->unpinned);
      luai_gcabort();
    }
#endif
    g->gcsepsweep = 0;
  }
  s->verifying = 0;
}
#endif


/*
** The next function tells whether a key or value can be cleared from
** a weak table. Non-collectable objects are never removed from weak
** tables. Strings behave as `values', so are never removed too. for
** other objects: if really collected, cannot keep them; for userdata
** being finalized, keep them in keys, but not in values
*/
static int iscleared (global_State *g, const TValue *o, int iskey) {
  if (!iscollectable(o)) return 0;
  if (ttisstring(o)) {
    stringmark(rawtsvalue(o));  /* strings are `values', so are never weak */
    return 0;
  }
#if defined(RADIANT_LUA_GCSEPSWEEP)
  /* [perf] item 21: a white userdata key that is not finalized and has __gc waits for the sweep to separate it; 5.1's
  ** marktmu had made it black, so it stays as a key (as a value it is cleared: white, like 5.1's "finalized") */
  if (iskey && g->gcsepsweep && ttisuserdata(o) && iswhite(gcvalue(o)) && !isfinalized(uvalue(o)) &&
      gfasttm(g, uvalue(o)->metatable, TM_GC) != NULL && !SEPBRK(3))
    return 0;
#else
  UNUSED(g);
#endif
  return iswhite(gcvalue(o)) ||
    (ttisuserdata(o) && (!iskey && isfinalized(uvalue(o))));
}


/*
** clear collected entries from weaktables
*/
static unsigned long long cleartable (global_State *g, GCObject *l) {
  unsigned long long nlisted = 0;  /* [perf] tables in the list (GC 2a statistics) */
  while (l) {
    Table *h = gco2h(l);
    int i = h->sizearray;
    nlisted++;
    if (!(h->marked & (KEYWEAK | VALUEWEAK))) {  /* [perf] GC 2a: linked, then no longer weak (5.1 never lists one) */
      l = h->gclist;
      continue;
    }
    if (testbit(h->marked, VALUEWEAKBIT)) {
      while (i--) {
        TValue *o = &h->array[i];
        if (iscleared(g, o, 0))  /* value was collected? */
          setnilvalue(o);  /* remove value */
      }
    }
    i = sizenode(h);
    while (i--) {
      Node *n = gnode(h, i);
      if (!ttisnil(gval(n)) &&  /* non-empty entry? */
          (iscleared(g, key2tval(n), 1) || iscleared(g, gval(n), 0))) {
        setnilvalue(gval(n));  /* remove value ... */
        removeentry(n);  /* remove entry from table */
      }
    }
    l = h->gclist;
  }
  return nlisted;
}


static void freeobj_ (lua_State *L, GCObject *o);

/* [perf] GC step probe (lua_gc_stepprobe): inside a probed luaC_step every free is counted by type, 1 in 16 is timed, and 1 in
** 1024 also times an empty pair (the timer's own cost, which the reader subtracts). Off: one byte test per freed object. */
static void freeobj (lua_State *L, GCObject *o) {
#if defined(RADIANT_LUA_GCSTATS)
  global_State *g = G(L);
  if (g->gcstepin) {
    LuaiGCStepAcc *a = &g->gcstepacc;
    unsigned int k = (unsigned int)(o->gch.tt - LUA_TSTRING);
    if (k < LUAI_GCST_TYPES) a->freed[k]++;
    if ((++a->nfree & 15) == 0) {
      unsigned long long t0 = luai_gcstat_now(), t1;
      freeobj_(L, o);
      t1 = luai_gcstat_now();
      a->sampticks += t1 - t0;
      a->sampn++;
      if ((a->nfree & 1023) == 0) {
        t0 = luai_gcstat_now();
        t1 = luai_gcstat_now();
        a->emptyticks += t1 - t0;
        a->emptyn++;
      }
      return;
    }
  }
#endif
  freeobj_(L, o);
}

static void freeobj_ (lua_State *L, GCObject *o) {
  luaC_lifedeath(G(L), o, o->gch.tt);  /* [perf] probe builds only */
  switch (o->gch.tt) {
    case LUA_TPROTO: luaF_freeproto(L, gco2p(o)); break;
    case LUA_TFUNCTION: luaF_freeclosure(L, gco2cl(o)); break;
    case LUA_TUPVAL: luaF_freeupval(L, gco2uv(o)); break;
    case LUA_TTABLE: luaH_free(L, gco2h(o)); break;
    case LUA_TTHREAD: {
      lua_assert(gco2th(o) != L && gco2th(o) != G(L)->mainthread);
      luaE_freethread(L, gco2th(o));
      break;
    }
    case LUA_TSTRING: {
      G(L)->strt.nuse--;
      luaM_freemem(L, o, sizestring(gco2ts(o)));
      break;
    }
    case LUA_TUSERDATA: {
      luaM_freemem(L, o, sizeudata(gco2u(o)));
      break;
    }
    default: lua_assert(0);
  }
}



#define sweepwholelist(L,p)	sweeplist(L,p,MAX_LUMEM)


static GCObject **sweeplist (lua_State *L, GCObject **p, lu_mem count) {
  GCObject *curr;
  global_State *g = G(L);
  int deadmask = otherwhite(g);
  while ((curr = *p) != NULL && count-- > 0) {
    if (curr->gch.tt == LUA_TTHREAD)  /* sweep open upvalues of each thread */
      sweepwholelist(L, &gco2th(curr)->openupval);
    if ((curr->gch.marked ^ WHITEBITS) & deadmask) {  /* not dead? */
      lua_assert(!isdead(g, curr) || testbit(curr->gch.marked, FIXEDBIT));
      makewhite(g, curr);  /* make it white (for next cycle) */
#if defined(RADIANT_LUA_GENGC)
      setage(curr, G_NEW);  /* [perf] incremental sweeps reset ages (5.5 sweeplist); unused in incremental mode */
#endif
      p = &curr->gch.next;
    }
    else {  /* must erase `curr' */
      lua_assert(isdead(g, curr) || deadmask == bitmask(SFIXEDBIT));
      *p = curr->gch.next;
      if (curr == g->rootgc)  /* is the first element of the list? */
        g->rootgc = curr->gch.next;  /* adjust first */
      freeobj(L, curr);
    }
  }
  return p;
}


#if defined(RADIANT_LUA_GCSEPSWEEP)
/*
** [perf] item 21: sweeplist for the main list while the pin set is collected or a sepsweep sweep runs. A dead userdata
** that is not finalized and had __gc at atomic() is separated (sep_separate) instead of freed, and does not count toward
** `count' (5.1 removed it in atomic()): the step stops right before the next object 5.1's sweep would visit, so the
** sweep ends in the same step. A userdata kept that is not finalized adds its metatable / env to the next pin set.
*/
static GCObject **sweeplist_sep (lua_State *L, GCObject **p, lu_mem count) {
  GCObject *curr;
  global_State *g = G(L);
  GCSep *s = (GCSep *)g->gcsep;
  int deadmask = otherwhite(g);
  int sep = g->gcsepsweep, collect = s->collecting;
  while ((curr = *p) != NULL) {
    int alive = ((curr->gch.marked ^ WHITEBITS) & deadmask) != 0;
    if (curr->gch.tt == LUA_TUSERDATA) {
      Udata *u = rawgco2u(curr);
      if (!alive) {
        if (sep && !isfinalized(&u->uv) && sep_hasgc(g, s, u)) {
          *p = curr->gch.next;  /* (never the first element: the main thread precedes the userdata) */
          sep_separate(g, s, curr);
          if (SEPBRK(1) && count > 0) count--;  /* checker self-test: counted */
          continue;  /* not counted */
        }
      }
      else if (collect && !isfinalized(&u->uv)) {
        if (u->uv.metatable) sep_pin(s, u->uv.metatable);
        sep_pin(s, u->uv.env);
      }
    }
    if (count == 0) break;
    count--;
    if (curr->gch.tt == LUA_TTHREAD)  /* sweep open upvalues of each thread */
      sweepwholelist(L, &gco2th(curr)->openupval);
    if (alive) {  /* not dead? */
      lua_assert(!isdead(g, curr) || testbit(curr->gch.marked, FIXEDBIT));
      makewhite(g, curr);  /* make it white (for next cycle) */
      p = &curr->gch.next;
    }
    else {  /* must erase `curr' */
      lua_assert(isdead(g, curr) || deadmask == bitmask(SFIXEDBIT));
      *p = curr->gch.next;
      if (curr == g->rootgc)  /* is the first element of the list? */
        g->rootgc = curr->gch.next;  /* adjust first */
      freeobj(L, curr);
    }
  }
  return p;
}
#endif


static void checkSizes (lua_State *L) {
  global_State *g = G(L);
  /* check size of string hash */
  if (g->strt.nuse < cast(lu_int32, g->strt.size/4) &&
      g->strt.size > MINSTRTABSIZE*2)
    luaS_resize(L, g->strt.size/2);  /* table is too big */
  /* check size of buffer */
  if (luaZ_sizebuffer(&g->buff) > LUA_MINBUFFER*2) {  /* buffer too big? */
    size_t newsize = luaZ_sizebuffer(&g->buff) / 2;
    luaZ_resizebuffer(L, &g->buff, newsize);
  }
}


static void GCTM (lua_State *L) {
  global_State *g = G(L);
  GCObject **ring = &g->tmudata;
  GCObject *o;
  Udata *udata;
  const TValue *tm;
#if defined(RADIANT_LUA_GENGC)
  if (g->tmuyoung != NULL)  /* [perf] young collections' udata first: finalized while young, they die young (behind a
                            ** major cycle's backlog of millions they waited until old and stayed as old garbage) */
    ring = &g->tmuyoung;
#endif
  o = (*ring)->gch.next;  /* get first element */
  udata = rawgco2u(o);
#if defined(RADIANT_LUA_GCPREFETCH)
  /* [perf] GC 2c (lua_gc_finprefetch): the finalizers run back to back, each one's first touches of its udata (header,
  ** luabind object_rep) and of the holder it points to are cache misses (405 save: ~11 k finalizers per tick, 3.3 ms/t).
  ** Hint the next ones while this one runs: the udata two ahead (header + payload lines), and the holder of the one
  ** right after (its payload was hinted one finalizer ago). Only ring members are read (o and its successor are still in
  ** the ring); a holder pointer is read only from a payload of at least 8 bytes, and prefetch never faults. Nothing
  ** else changes: same order, same calls. */
  if (g->gcfinpf && o != *ring) {
    GCObject *nx = udata->uv.next;  /* the next one to finalize */
    Udata *nu = rawgco2u(nx);
    if (nx != *ring) {  /* there is one after it (else nx->next is o itself) */
      const char *n2 = (const char *)nu->uv.next;
      pf_fetch(n2); pf_fetch(n2 + 64); pf_fetch(n2 + sizeof(Udata) + 48);
    }
    if (nu->uv.len >= sizeof(void *))
      pf_fetch(*(void *const *)(nu + 1));  /* luabind: object_rep's holder (other udata: a harmless hint) */
  }
#endif
  /* remove udata from its ring */
  if (o == *ring)  /* last element? */
    *ring = NULL;
  else
    (*ring)->gch.next = udata->uv.next;
  if (ring == &g->tmudata && (o == g->tmuold || g->tmudata == NULL))  /* [perf] the head was the last settled one */
    g->tmuold = NULL;
  g->tmucount--;  /* [perf] */
#if defined(RADIANT_LUA_GENGC)
  if (isgenminor(g) && g->ureallyold != NULL && ((getage(o) == G_OLD && isblack(o))
#if defined(RADIANT_LUA_GENCHECK)
      || gen_brk() == 6  /* checker self-test: young ones relinked into the really-old part too */
#endif
      )) {
    /* [perf] settled (old and black: a major cycle's backlog, or one that waited until old): from now on it is old
    ** garbage (or resurrected, and old), nothing a young collection does concerns it. Into the really-old part of the
    ** userdata segment instead of its young head, which every young collection walks 3-4 times. */
    udata->uv.next = g->ureallyold->gch.next;
    g->ureallyold->gch.next = o;
  }
  else
#endif
  {
    udata->uv.next = g->mainthread->next;  /* return it to `root' list */
    g->mainthread->next = o;
    luaC_pfnote(g, o);  /* [perf] it is at the head of the udata list now */
#if defined(RADIANT_LUA_GENGC)
    if (isgenminor(g) && getage(o) == G_OLD1)  /* [perf] became old1 while it waited: markold must see it (old1 list) */
      o1_push(g, o);
#endif
  }
  if (!isgenminor(g))  /* [perf] gen mode keeps its color (5.5 udata2finalize): a young sweep cannot tell white from dead */
    makewhite(g, o);
  tm = fasttm(L, udata->uv.metatable, TM_GC);
  if (tm != NULL) {
    lu_byte oldah = L->allowhook;
    lu_mem oldt = g->GCthreshold;
    L->allowhook = 0;  /* stop debug hooks during GC tag method */
    g->GCthreshold = 2*g->totalbytes;  /* avoid GC steps */
    setobj2s(L, L->top, tm);
    setuvalue(L, L->top+1, udata);
    L->top += 2;
    luaD_call(L, L->top - 2, 0);
    L->allowhook = oldah;  /* restore hooks */
    g->GCthreshold = oldt;  /* restore threshold */
  }
}


/*
** Call all GC tag methods
*/
void luaC_callGCTM (lua_State *L) {
  while (G(L)->tmudata || G(L)->tmuyoung)
    GCTM(L);
}


void luaC_freeall (lua_State *L) {
  global_State *g = G(L);
  int i;
  g->currentwhite = WHITEBITS | bitmask(SFIXEDBIT);  /* mask to collect all elements */
  sweepwholelist(L, &g->rootgc);
  for (i = 0; i < g->strt.size; i++)  /* free all string lists */
    sweepwholelist(L, &g->strt.hash[i]);
}


static void markmt (global_State *g) {
  int i;
  for (i=0; i<NUM_TAGS; i++)
    if (g->mt[i]) markobject(g, g->mt[i]);
}


/* mark root set */
#if defined(RADIANT_LUA_REGCARDS)
static void clearregcards (global_State *g);
#endif

/*
** [perf] GC 2a, weak-table cards (features.ini lua_gc_weakcards -> RADIANT_LUA_GCWEAKCARDS: 0 off = 5.1, 1 on, 2 verify;
** incremental cycles only, decided at markroot). 5.1 keeps a weak table GRAY after its traversal, so no barrier fires
** for it, and atomic() must traverse every weak table again (`g->gray = g->weak'): ~88 k tables per atomic() in a big
** town. Here a weak table turns BLACK after its traversal (still linked in g->weak); the first barrier that fires for it
** in the mark (a white value stored, or a new metatable: lua_setmetatable -> luaC_wkmeta) makes it gray - 5.1's state,
** so no further barrier fires - and files it in g->gcwkdirty. atomic() traverses only the filed ones again (strong parts,
** not linked again). Same marks as 5.1: a weak table that received no white value since its traversal has nothing
** unmarked in its strong parts, so 5.1's second traversal of it marks nothing (verify mode =2 does that traversal for
** every clean one and counts the tables where it marked something: 0 expected). No step work changes (barriers and
** atomic() count no work), so the GC pacing and the finalizer order stay 5.1's byte for byte (difftest).
*/
#if defined(RADIANT_LUA_GCCHECK)
static int wk_brk (void) {  /* checker self-test: RADIANT_LUA_WKBREAK=1 drops the barrier's filing (must be caught) */
  static int brk = -1;
  if (brk < 0) brk = luai_gcenv_int("RADIANT_LUA_WKBREAK", 0);
  return brk;
}
#else
#define wk_brk()	0
#endif

typedef char wk_table_size_check[(sizeof(Table) == 64) ? 1 : -1];  /* gcwk sits in padding: Table is still 64 bytes */

static void wk_push (global_State *g, Table *t) {
  black2gray(obj2gco(t));  /* gray: no more barriers for it in this mark (5.1's state for a weak table) */
  if (g->gcwkall) return;  /* every weak table is traversed again anyway */
  if (g->gcwkn == g->gcwkcap) {
    int ncap = g->gcwkcap ? g->gcwkcap * 2 : 1024;
    Table **nd = (Table **)realloc(g->gcwkdirty, (size_t)ncap * sizeof(Table *));
    if (nd == NULL) { g->gcwkall = 1; return; }  /* no memory: 5.1's work in atomic(), still exact */
    g->gcwkdirty = nd;
    g->gcwkcap = ncap;
  }
  g->gcwkdirty[g->gcwkn++] = t;
}

/* a black weak table linked in g->weak (GC 2a) is about to change: filed for atomic() */
#define wk_listed(g,t)	((g)->gcwkon && (t)->gcwk && (g)->gcstate == GCSpropagate)

void luaC_wkmeta (lua_State *L, Table *t) {  /* lua_setmetatable on a table: its weak mode may change */
  global_State *g = G(L);
  if (wk_listed(g, t) && isblack(obj2gco(t))) wk_push(g, t);
}

static void wk_retraverse (global_State *g, Table *h, LuaiGCPhaseRec *r) {
  if (!isblack(obj2gco(h))) gray2black(obj2gco(h));
  traversetable_(g, h, 0);
  r->weaktables++;
  r->weakslots += (unsigned long long)h->sizearray + (unsigned long long)sizenode(h);
}

/* atomic(): the weak tables written since their traversal (or all of them, when the array could not grow) */
static void wk_remark (global_State *g, LuaiGCPhaseRec *r) {
  if (g->gcwkall) {
    GCObject *o;
    for (o = g->weak; o; o = gco2h(o)->gclist) wk_retraverse(g, gco2h(o), r);
  }
  else {
    int i;
    for (i = 0; i < g->gcwkn; i++) wk_retraverse(g, g->gcwkdirty[i], r);
  }
}

/* would 5.1's second traversal of h mark something now? (its metatable or a white value in a strong part; markvalue's
** test: strings and userdata are marked without passing through the gray list, so g->gray alone would not tell) */
static int wk_haswhite (global_State *g, Table *h) {
  const TValue *mode;
  int wkey = 0, wval = 0, i;
  if (h->metatable && iswhite(obj2gco(h->metatable))) return 1;
  mode = gfasttm(g, h->metatable, TM_MODE);
  if (mode && ttisstring(mode)) {
    wkey = (strchr(svalue(mode), 'k') != NULL);
    wval = (strchr(svalue(mode), 'v') != NULL);
  }
  if (!wval) {
    for (i = 0; i < h->sizearray; i++)
      if (iscollectable(&h->array[i]) && iswhite(gcvalue(&h->array[i]))) return 1;
  }
  for (i = 0; i < sizenode(h); i++) {
    Node *n = gnode(h, i);
    if (ttisnil(gval(n))) continue;  /* (dead keys only sit beside nil values) */
    if (!wkey && iscollectable(key2tval(n)) && iswhite(gcvalue(key2tval(n)))) return 1;
    if (!wval && iscollectable(gval(n)) && iswhite(gcvalue(gval(n)))) return 1;
  }
  return 0;
}

/* verify (=2): every weak table still linked and weak gets 5.1's second traversal when it would mark something; such a
** table had a missed barrier (0 expected). Run right after atomic()'s weak remark, where 5.1 does that traversal. */
static void wk_verify (global_State *g, unsigned long long *verified, unsigned long long *missed) {
  GCObject *o;
  LuaiGCPhaseRec dummy;
  memset(&dummy, 0, sizeof(dummy));
  for (o = g->weak; o; o = gco2h(o)->gclist) {
    Table *h = gco2h(o);
    if (!(h->marked & (KEYWEAK | VALUEWEAK))) continue;  /* no longer weak (traversed as strong already) */
    (*verified)++;
    if (wk_haswhite(g, h)) {
      (*missed)++;
      wk_retraverse(g, h, &dummy);
      propagateall(g);  /* verify mode stays exact */
    }
  }
}


static void markroot (lua_State *L) {
  global_State *g = G(L);
  g->gray = NULL;
  g->grayagain = NULL;
  g->weak = NULL;
  g->gcpinmode = 0;  /* [perf] item 21 (only atomic() sets it) */
  g->gcwkn = 0;  /* [perf] GC 2a: this mark's choice */
  g->gcwkall = 0;
  g->gcwkon = g->gcwkverify = 0;
  if (g->gckind == KGC_INC) {
    int wk = luai_gcenv_int("RADIANT_LUA_GCWEAKCARDS", 0);
    if (wk > 0) {
      g->gcwkon = 1;
      g->gcwkverify = cast_byte(wk >= 2);
    }
  }
  g->gcfinpf = cast_byte(luai_gcenv_int("RADIANT_LUA_GCFINPF", 0) > 0);  /* [perf] GC 2c: hints only */
#if defined(RADIANT_LUA_REGCARDS)
  clearregcards(g);  /* [perf] a new mark: nothing traversed yet, no card can matter */
#endif
  markobject(g, g->mainthread);
  /* make global table be traversed before main stack */
  markvalue(g, gt(g->mainthread));
  markvalue(g, registry(L));
  markmt(g);
  g->gcstate = GCSpropagate;
#if defined(RADIANT_LUA_GCPREFETCH) && defined(RADIANT_LUA_GENGC)
  snap_start(g);  /* [perf] gen major cycle: fresh hints for its atomic() */
#endif
}


static void remarkupvals (global_State *g) {
  UpVal *uv;
  for (uv = g->uvhead.u.l.next; uv != &g->uvhead; uv = uv->u.l.next) {
    lua_assert(uv->u.l.next->u.l.prev == uv && uv->u.l.prev->u.l.next == uv);
    if (isgray(obj2gco(uv)))
      markvalue(g, uv->v);
  }
}


#if defined(RADIANT_LUA_REGCARDS)
static thread_local unsigned long long ys_regslots;  /* registry slots re-marked through cards / the hash-dirty flag */
static thread_local int ys_reghash;                  /* ... and whether the hash part was among them */
/*
** Registry card table (design: "The registry"). The C++ side holds its Lua references in the registry's ~2 M-slot array
** part (luaL_ref) and writes there constantly; with the plain backward barrier every young collection would re-traverse
** the whole table. lua_rawseti on the registry dirties the card of the slot instead (1 = written this cycle); a young
** collection marks only the slots of dirty cards, then 1 -> 2 (re-marked once more: the values are only survivals then,
** like touched2) and 2 -> clean. Cards are malloc'd outside Lua's accounting; if that fails the whole-table barrier is used.
** Since 2026-11-17 also for the incremental collector (RADIANT_LUA_REGCARDS, every build): while it marks (GCSpropagate),
** a store into the already-traversed (black) registry dirties a card instead of graying the whole table, and atomic()
** marks only the dirty cards' slots (+ the hash part if flagged) instead of re-traversing all ~2 M slots in its pause.
*/
#define regcards_active(g)	((g)->gcstate == GCSpropagate)  /* minor mode between collections, or an incremental mark */
#define REGCARD_SHIFT	0	/* 1 slot per card. 128 in run 20261117_115441 (luaL_ref reuses freed slots all over the 2 M-slot
                         ** array: ~9.6k dirty cards re-marked 1.26 M slots per young collection), 16 until run 20261117_184943
                         ** (~46k dirty cards, ~737k slots re-marked per young collection, nearly all old values checked at
                         ** one cache miss each). The card bytes (~2 MB) are scanned 8 at a time (regcards_next). */

/* next dirty card at or after `c' (regncards is a power of two >= 1024: whole 8-byte words), or regncards */
static size_t regcards_next (const global_State *g, size_t c) {
  size_t n = g->regncards;
  while (c < n) {
    if ((c & 7) == 0) {
      unsigned long long w;
      memcpy(&w, g->regcards + c, 8);
      if (w == 0) { c += 8; continue; }
    }
    if (g->regcards[c]) return c;
    c++;
  }
  return n;
}

static int regcards_ensure (global_State *g, size_t c) {  /* card c exists (1), or the card table could not grow (0) */
  size_t n;
  lu_byte *nc;
  if (c < g->regncards) return 1;
  n = g->regncards ? g->regncards : 1024;
  while (n <= c) n *= 2;
  nc = (lu_byte *)realloc(g->regcards, n);
  if (nc == NULL) return 0;
  memset(nc + g->regncards, 0, n - g->regncards);
  g->regcards = nc;
  g->regncards = n;
  return 1;
}

/* card / hash-flag states: 0 clean, 1 written this cycle (two more re-marks), 2 written last cycle (one more) */
static lu_byte regstate_join (lu_byte a, lu_byte b) {
  return cast_byte((a == 1 || b == 1) ? 1 : (a == 2 || b == 2) ? 2 : 0);
}

void luaC_regcard (lua_State *L, int i) {
  global_State *g = G(L);
  size_t c = (size_t)i >> REGCARD_SHIFT;
#if defined(RADIANT_LUA_GENCHECK)
  static int brk = -1;  /* checker self-test: RADIANT_LUA_GENBREAK=2 drops card marks, the checker must fire */
  if (brk < 0) brk = luai_gcenv_int("RADIANT_LUA_GENBREAK", 0);
  if (brk == 2) return;
  if (brk == 8 && g->gckind != KGC_GENMINOR) return;  /* self-test 8: incremental collector's card marks dropped */
#endif
  if (!regcards_ensure(g, c)) {  /* no cards: the plain barrier (the table is black, see lua_rawseti) */
    luaC_barrierback(L, hvalue(registry(L)));
    return;
  }
  if (g->regcards[c] == 0) g->regdirty++;
  g->regcards[c] = 1;
}

/*
** Every store into a black table whose slot is known goes through here (lvm.c settable / SETLIST, lapi.c rawset /
** rawseti, ltable.c newkey). In game (run 20261117_110309) the registry was still re-traversed whole in 99 % of the young
** collections: luaL_ref appends beyond the array part (new keys land in the hash part) and other paths than rawseti.
** Now: registry array slot -> its card; registry hash slot -> the hash-dirty flag (the hash part is small); any other
** table, or the registry outside gen mode -> the normal backward barrier.
*/
void luaC_barrierslot (lua_State *L, Table *t, const TValue *slot) {
  global_State *g = G(L);
  if (regcards_active(g) && ttistable(registry(L)) && t == hvalue(registry(L))) {
    if (slot >= t->array && slot < t->array + t->sizearray) {
      luaC_regcard(L, cast_int(slot - t->array));
      return;
    }
    {
      const char *s = (const char *)slot, *b = (const char *)gnode(t, 0), *e = (const char *)(gnode(t, 0) + sizenode(t));
      if (s >= b && s < e) {
#if defined(RADIANT_LUA_GENCHECK)
        static int brk = -1;  /* checker self-test: RADIANT_LUA_GENBREAK=3 drops hash-part marks, the checker must fire */
        if (brk < 0) brk = luai_gcenv_int("RADIANT_LUA_GENBREAK", 0);
        if (brk == 3) return;
        if (brk == 8 && g->gckind != KGC_GENMINOR) return;
#endif
        g->reghashdirty = 1;  /* a value or key in the hash part */
        return;
      }
    }
  }
  luaC_barrierback(L, t);
}

/*
** The registry was resized (ltable.c resize: its hash part rebuilt, its array maybe grown or shrunk; `oldasize' = the
** array size before). Young values can only sit in dirty cards (array, by index: indices survive the realloc) or in the
** hash part (flag), so: same array size -> only the hash part was rebuilt and the flag still covers it, nothing to do;
** array grown -> hash entries with keys in (oldasize, sizearray] moved into the array: those cards take the flag's state;
** array shrunk -> the array's tail moved into the hash part: the flag takes those cards' states. In game (run
** 20261117_123239) the whole-table barrier used here before left the registry fully re-traversed in 46 % of young
** collections: luabind's hash-part keys come and go, so its hash part fills up and is rebuilt every few seconds.
*/
void luaC_regresized (lua_State *L, Table *t, int oldasize) {
  global_State *g = G(L);
  if (!regcards_active(g) || !ttistable(registry(L)) || t != hvalue(registry(L)))
    return;
  g->regresizes++;
#if defined(RADIANT_LUA_GENCHECK)
  if (gen_brk() == 7) return;  /* checker self-test: moved values not re-flagged */
#endif
  if (t->sizearray > oldasize) {
    if (g->reghashdirty) {
      size_t c, c0 = (size_t)oldasize >> REGCARD_SHIFT, c1 = ((size_t)t->sizearray - 1) >> REGCARD_SHIFT;
      if (!regcards_ensure(g, c1)) {  /* no cards: the whole-table barrier (touched1/touched2) */
        if (isblack(obj2gco(t))) luaC_barrierback(L, t);
        return;
      }
      for (c = c0; c <= c1; c++) {
        lu_byte st = regstate_join(g->regcards[c], g->reghashdirty);
        if (g->regcards[c] == 0 && st != 0) g->regdirty++;
        g->regcards[c] = st;
      }
    }
  }
  else if (t->sizearray < oldasize) {
    size_t c, c0 = (size_t)t->sizearray >> REGCARD_SHIFT, c1 = ((size_t)oldasize - 1) >> REGCARD_SHIFT;
    for (c = c0; c <= c1 && c < g->regncards; c++)
      g->reghashdirty = regstate_join(g->reghashdirty, g->regcards[c]);
  }
}

static void markregcards (lua_State *L, global_State *g) {
  Table *h;
  size_t c;
  ys_regslots = 0;
  ys_reghash = 0;
  if (!ttistable(registry(L))) return;
  h = hvalue(registry(L));
  {
#if defined(RADIANT_LUA_GENGC)
  /* [perf] userdata age K > 2: a card / the hash part holding a userdata that stays young is dirty again (state 1, aged
  ** to 2 after this collection: re-marked by the next young collection) */
  int ychk = ukeep_on(g);
#endif
  if (g->reghashdirty) {  /* the hash part: keys and values of non-empty entries */
    int i;
#if defined(RADIANT_LUA_GENGC)
    int keep = 0;
#endif
    for (i = 0; i < sizenode(h); i++) {
      Node *n = gnode(h, i);
      if (!ttisnil(gval(n))) {
        markvalue(g, key2tval(n));
        markvalue(g, gval(n));
#if defined(RADIANT_LUA_GENGC)
        if (ychk && !keep) keep = ustaysv(g, key2tval(n)) || ustaysv(g, gval(n));
#endif
      }
    }
#if defined(RADIANT_LUA_GENGC)
    if (keep) g->reghashdirty = 1;
#endif
    ys_reghash = 1;
    ys_regslots += (unsigned long long)sizenode(h);
  }
  if (g->regcards == NULL) return;
  for (c = regcards_next(g, 0); c < g->regncards; c = regcards_next(g, c + 1)) {
    {
      int i = (int)(c << REGCARD_SHIFT), e = i + (1 << REGCARD_SHIFT);
#if defined(RADIANT_LUA_GENGC)
      int keep = 0;
#endif
      if (e > h->sizearray) e = h->sizearray;
      if (e > i) ys_regslots += (unsigned long long)(e - i);
      for (; i < e; i++) {
        markvalue(g, &h->array[i]);
#if defined(RADIANT_LUA_GENGC)
        if (ychk && !keep) keep = ustaysv(g, &h->array[i]);
#endif
      }
#if defined(RADIANT_LUA_GENGC)
      if (keep) g->regcards[c] = 1;
#endif
    }
  }
  }
}

#if defined(RADIANT_LUA_GENGC)
/* [perf] userdata age K > 2: the registry itself was traversed whole by a young collection (it was touched: no card
** could be allocated at a store). Slots holding a userdata that stays young get their cards dirty (the hash part its
** flag), so they are re-marked after the table is old again; if a card cannot be allocated the table stays touched. */
static void gen_regkeep (global_State *g, Table *h) {
  int i, all = 0;
  for (i = 0; i < h->sizearray; i++) {
    if (ustaysv(g, &h->array[i])) {
      size_t c = (size_t)i >> REGCARD_SHIFT;
      if (regcards_ensure(g, c)) {
        if (g->regcards[c] == 0) g->regdirty++;
        g->regcards[c] = 1;
      }
      else all = 1;
    }
  }
  for (i = 0; i < sizenode(h); i++) {
    Node *n = gnode(h, i);
    if (!ttisnil(gval(n)) && (ustaysv(g, key2tval(n)) || ustaysv(g, gval(n)))) { g->reghashdirty = 1; break; }
  }
  if (all) setage(obj2gco(h), G_TOUCHED1);
}
#endif

static void ageregcards (global_State *g) {
  size_t c;
  g->reghashdirty = g->reghashdirty == 1 ? 2 : 0;
  g->regdirty = 0;
  for (c = regcards_next(g, 0); c < g->regncards; c = regcards_next(g, c + 1)) {
    if (g->regcards[c] == 1) { g->regcards[c] = 2; g->regdirty++; }
    else if (g->regcards[c] == 2) g->regcards[c] = 0;
  }
}

static void clearregcards (global_State *g) {
  if (g->regcards) memset(g->regcards, 0, g->regncards);
  g->regdirty = 0;
  g->reghashdirty = 0;
}
#endif  /* RADIANT_LUA_REGCARDS */

/* [perf] item 21 statistics: the next object of a gray list (gclist), and phase clock steps */
static GCObject *gclist_next (GCObject *o) {
  switch (o->gch.tt) {
    case LUA_TTABLE: return gco2h(o)->gclist;
    case LUA_TFUNCTION: return gco2cl(o)->c.gclist;
    case LUA_TTHREAD: return gco2th(o)->gclist;
    case LUA_TPROTO: return gco2p(o)->gclist;
    default: return NULL;
  }
}
#define phase_end(r,i,t)	{ unsigned long long t1_ = luai_gcstat_now(); (r).ph[i] = t1_ - (t); (t) = t1_; }


#if defined(RADIANT_LUA_GCCHECK)
/*
** [perf] Heap checker (checker builds only: build_lua.cmd sepcheck; restored from archive/gen-gc's RADIANT_LUA_GENCHECK
** checker, its generational parts left out). At the end of every atomic(), before the flip: the set of every listed
** object (main list, string table, tmudata ring, open upvalues), then
**  - DANGLING: every reference held by a listed object, and every root, points to a listed object;
**  - BLACK->WHITE: no black object references a white one (the tri-color invariant the sweep relies on), except a
**    userdata a sepsweep sweep will separate (white, not finalized, __gc: 5.1 had it black);
**  - UNPINNED: such a userdata's metatable and env are marked;
**  - TMU: the tmudata ring holds black, finalized userdata, as many as tmucount.
** At the end of every sweep: DEADLEFT: no dead-coloured object left in the main list or the string table.
** The first violations go to luai_genlog (stderr + RADIANT_LUA_GCCHECK_LOG), then abort().
*/
#include <stdio.h>

typedef struct GCSet { GCObject **v; size_t mask; } GCSet;
static int chk_errors;

static size_t chk_h (GCObject *o) { return (size_t)(((unsigned long long)(size_t)o >> 4) * 0x9E3779B97F4A7C15ull >> 20); }
static void chk_add (GCSet *s, GCObject *o) {
  size_t i = chk_h(o) & s->mask;
  while (s->v[i] != NULL && s->v[i] != o) i = (i + 1) & s->mask;
  s->v[i] = o;
}
static int chk_has (GCSet *s, GCObject *o) {
  size_t i = chk_h(o) & s->mask;
  while (s->v[i] != NULL) { if (s->v[i] == o) return 1; i = (i + 1) & s->mask; }
  return 0;
}
static void chk_report (const char *what, GCObject *from, GCObject *to) {
  if (chk_errors++ < 25)
    luai_genlog("GCCHECK %s: from %p (tt %d marked %02x) to %p (tt %d marked %02x)\n", what,
                (void *)from, from ? from->gch.tt : -1, from ? from->gch.marked : 0,
                (void *)to, to ? to->gch.tt : -1, to ? to->gch.marked : 0);
}
static int chk_pending (global_State *g, GCObject *o) {  /* a userdata this cycle's sepsweep sweep will separate */
  return g->gcsepsweep && o->gch.tt == LUA_TUSERDATA && !isfinalized(gco2u(o)) &&
         gfasttm(g, gco2u(o)->metatable, TM_GC) != NULL;
}
static void chk_ref (GCSet *s, global_State *g, GCObject *from, GCObject *to, int strict) {
  if (to == NULL) return;
  if (!chk_has(s, to)) { chk_report("DANGLING", from, to); return; }
  if (strict && iswhite(to) && !testbit(to->gch.marked, FIXEDBIT) && !chk_pending(g, to))
    chk_report("BLACK->WHITE", from, to);
}
static void chk_val (GCSet *s, global_State *g, GCObject *from, const TValue *v, int strict) {
  if (iscollectable(v)) chk_ref(s, g, from, gcvalue(v), strict);
}
static void chk_obj (GCSet *s, global_State *g, GCObject *o) {
  int strict = isblack(o) && o->gch.tt != LUA_TTHREAD &&
               !(o->gch.tt == LUA_TUPVAL && gco2uv(o)->v != &gco2uv(o)->u.value);
  int i;
  switch (o->gch.tt) {
    case LUA_TTABLE: {
      Table *h = gco2h(o);
      if (h->metatable) chk_ref(s, g, o, obj2gco(h->metatable), strict);
      for (i = 0; i < h->sizearray; i++) chk_val(s, g, o, &h->array[i], strict);
      for (i = 0; i < sizenode(h); i++) {
        Node *n = gnode(h, i);
        if (ttisnil(gval(n))) continue;  /* empty: the key may be dead (never read) */
        chk_val(s, g, o, key2tval(n), strict);
        chk_val(s, g, o, gval(n), strict);
      }
      break;
    }
    case LUA_TFUNCTION: {
      Closure *cl = gco2cl(o);
      chk_ref(s, g, o, obj2gco(cl->c.env), strict);
      if (cl->c.isC) { for (i = 0; i < cl->c.nupvalues; i++) chk_val(s, g, o, &cl->c.upvalue[i], strict); }
      else {
        if (cl->l.p) chk_ref(s, g, o, obj2gco(cl->l.p), strict);
        for (i = 0; i < cl->l.nupvalues; i++) if (cl->l.upvals[i]) chk_ref(s, g, o, obj2gco(cl->l.upvals[i]), strict);
      }
      break;
    }
    case LUA_TUSERDATA: {
      Udata *u = rawgco2u(o);
      if (u->uv.metatable) chk_ref(s, g, o, obj2gco(u->uv.metatable), strict);
      if (u->uv.env) chk_ref(s, g, o, obj2gco(u->uv.env), strict);
      if (chk_pending(g, o) && iswhite(o) &&
          ((u->uv.metatable && iswhite(obj2gco(u->uv.metatable))) || (u->uv.env && iswhite(obj2gco(u->uv.env)))))
        chk_report("UNPINNED", o, u->uv.metatable && iswhite(obj2gco(u->uv.metatable)) ? obj2gco(u->uv.metatable)
                                                                                         : obj2gco(u->uv.env));
      break;
    }
    case LUA_TTHREAD: {
      lua_State *th = gco2th(o);
      StkId sv;
      chk_val(s, g, o, gt(th), 0);
      if (th->stack) for (sv = th->stack; sv < th->top; sv++) chk_val(s, g, o, sv, 0);
      break;
    }
    case LUA_TPROTO: {
      Proto *f = gco2p(o);
      if (f->source) chk_ref(s, g, o, obj2gco(f->source), strict);
      for (i = 0; i < f->sizek; i++) chk_val(s, g, o, &f->k[i], strict);
      for (i = 0; i < f->sizeupvalues; i++) if (f->upvalues[i]) chk_ref(s, g, o, obj2gco(f->upvalues[i]), strict);
      for (i = 0; i < f->sizep; i++) if (f->p[i]) chk_ref(s, g, o, obj2gco(f->p[i]), strict);
      for (i = 0; i < f->sizelocvars; i++) if (f->locvars[i].varname) chk_ref(s, g, o, obj2gco(f->locvars[i].varname), strict);
      break;
    }
    case LUA_TUPVAL: {
      UpVal *uv = gco2uv(o);
      if (uv->v == &uv->u.value) chk_val(s, g, o, uv->v, strict);  /* open ones: the value is in a checked stack */
      break;
    }
    default: break;
  }
}

static void chk_fatal (void) {
  if (chk_errors) {
    luai_genlog("GCCHECK: %d violation(s) - aborting\n", chk_errors);
    fflush(stderr);
    luai_gcabort();
  }
}

/* end of atomic(), before the flip */
static void luaC_inccheck (lua_State *L) {
  global_State *g = G(L);
  GCSet s;
  GCObject *o;
  size_t n = 0, cap = 1, cnt = 0;
  int i;
  chk_errors = 0;
  for (o = g->rootgc; o; o = o->gch.next) {
    n++;
    if (o->gch.tt == LUA_TTHREAD) { GCObject *u; for (u = gco2th(o)->openupval; u; u = u->gch.next) n++; }
  }
  n += g->strt.nuse + 1024;
  if ((o = g->tmudata) != NULL) { do { o = o->gch.next; n++; } while (o != g->tmudata); }
  while (cap < 2 * n) cap <<= 1;
  s.v = (GCObject **)calloc(cap, sizeof(GCObject *));
  s.mask = cap - 1;
  if (s.v == NULL) return;
  for (o = g->rootgc; o; o = o->gch.next) {
    chk_add(&s, o);
    if (o->gch.tt == LUA_TTHREAD) { GCObject *u; for (u = gco2th(o)->openupval; u; u = u->gch.next) chk_add(&s, u); }
  }
  for (i = 0; i < g->strt.size; i++) for (o = g->strt.hash[i]; o; o = o->gch.next) chk_add(&s, o);
  if ((o = g->tmudata) != NULL) { do { o = o->gch.next; chk_add(&s, o); } while (o != g->tmudata); }
  chk_val(&s, g, NULL, registry(L), 0);  /* roots */
  chk_val(&s, g, NULL, gt(g->mainthread), 0);
  for (i = 0; i < NUM_TAGS; i++) if (g->mt[i]) chk_ref(&s, g, NULL, obj2gco(g->mt[i]), 0);
  for (o = g->rootgc; o; o = o->gch.next) {
    chk_obj(&s, g, o);
    if (o->gch.tt == LUA_TTHREAD) { GCObject *u; for (u = gco2th(o)->openupval; u; u = u->gch.next) chk_obj(&s, g, u); }
  }
  if ((o = g->tmudata) != NULL) {
    do {
      o = o->gch.next;
      cnt++;
      chk_obj(&s, g, o);
      if (o->gch.tt != LUA_TUSERDATA || !isfinalized(gco2u(o)) || !isblack(o)) chk_report("TMU", NULL, o);
    } while (o != g->tmudata);
  }
  if (cnt != g->tmucount) { luai_genlog("GCCHECK TMUCOUNT: ring %zu, counter %zu\n", cnt, g->tmucount); chk_errors++; }
  free(s.v);
  chk_fatal();
}

/* end of a sweep: nothing dead-coloured left */
static void luaC_sweepcheck (lua_State *L) {
  global_State *g = G(L);
  GCObject *o;
  int i;
  chk_errors = 0;
  for (o = g->rootgc; o; o = o->gch.next)
    if (isdead(g, o) && !testbit(o->gch.marked, FIXEDBIT)) chk_report("DEADLEFT", NULL, o);
  for (i = 0; i < g->strt.size; i++)
    for (o = g->strt.hash[i]; o; o = o->gch.next)
      if (isdead(g, o) && !testbit(o->gch.marked, FIXEDBIT)) chk_report("DEADLEFT", NULL, o);
  chk_fatal();
}
#endif


static void atomic (lua_State *L) {
  global_State *g = G(L);
  size_t udsize;  /* total size of userdata to be finalized */
  LuaiGCPhaseRec r;  /* [perf] item 21: time and work per phase (export radiant_gcphases) */
  unsigned long long t0 = luai_gcstat_now(), t = t0;
  unsigned long long wkverified = 0, wkmissed = 0, wklisted;  /* [perf] GC 2a */
  GCObject *o;
  memset(&r, 0, sizeof(r));
  /* remark occasional upvalues of (maybe) dead threads */
  remarkupvals(g);
#if defined(RADIANT_LUA_REGCARDS)
  /* [perf] registry slots written since the registry was traversed: marked here instead of re-traversing all of it */
  markregcards(L, g);
  clearregcards(g);
  r.cardslots = ys_regslots;
#endif
  phase_end(r, 0, t);
  /* traverse objects cautch by write barrier and by 'remarkupvals' */
  propagateall(g);
  phase_end(r, 1, t);
  if (g->gcwkon)  /* [perf] GC 2a: only the weak tables written since their traversal (they stay linked in g->weak) */
    wk_remark(g, &r);
  else {
    for (o = g->weak; o; o = gco2h(o)->gclist) {  /* [perf] statistics */
      r.weaktables++;
      r.weakslots += (unsigned long long)gco2h(o)->sizearray + (unsigned long long)sizenode(gco2h(o));
    }
    /* remark weak tables */
    g->gray = g->weak;
    g->weak = NULL;
  }
  lua_assert(!iswhite(obj2gco(g->mainthread)));
  markobject(g, L);  /* mark running thread */
  markmt(g);  /* mark basic metatables (again) */
  propagateall(g);
  if (g->gcwkon && g->gcwkverify)  /* [perf] GC 2a verify: 5.1's traversal of the rest, counted */
    wk_verify(g, &wkverified, &wkmissed);
  phase_end(r, 2, t);
  for (o = g->grayagain; o; o = gclist_next(o)) {  /* [perf] statistics */
    if (o->gch.tt == LUA_TTHREAD) r.gathreads++; else r.gatables++;
  }
  /* remark gray again */
  g->gray = g->grayagain;
  g->grayagain = NULL;
  propagateall(g);
  phase_end(r, 3, t);
  r.mode = LUAI_GCPH_OFF;
#if defined(RADIANT_LUA_GCSEPSWEEP)
  r.mode = sep_begin(g);  /* [perf] item 21: lua_gc_sepsweep */
  if (r.mode == LUAI_GCPH_SEP) {  /* separate in the sweep: no userdata walk here */
    GCSep *s = (GCSep *)g->gcsep;
#if defined(RADIANT_LUA_GCCHECK)
    sep_shadow(g, s, &r);  /* checker builds: always compared */
#else
    if (s->mode == 2) sep_shadow(g, s, &r);  /* verify: 5.1's separation, read-only */
#endif
    phase_end(r, 4, t);
#if defined(RADIANT_LUA_GCPREFETCH)
    if (g->gcpf) {  /* no walk: no hints to keep (the head log would only grow) */
      GCPf *pf = (GCPf *)g->gcpf;
      pf->cre.n = 0; pf->prev.n = 0; pf->tmu.n = 0;
    }
#endif
    g->gcpinmode = 1;  /* from here on: past 5.1's separation point */
    marktmu(g);  /* leftovers of an earlier cycle (normally none) */
    phase_end(r, 5, t);
    sep_markpins(g, s, &r);  /* metatables / envs of every not-finalized userdata (5.1: of the separated ones) */
    phase_end(r, 7, t);
    udsize = propagateall(g);  /* what they reach (5.1: `preserveness') */
    if (s->verifying) udsize += sep_shadowcheck(g, s);
    g->gcpinmode = 0;
    phase_end(r, 6, t);
    s->nsep = 0;
    s->hash = SEP_HASH0;
    s->anomalies = 0;
    g->gcsepsweep = 1;  /* (before cleartable: its key rule) */
  }
  else
#endif
  {
    udsize = luaC_separateudata(L, 0);  /* separate userdata to be finalized */
    r.udwalked = sep_walked;
    r.sepatomic = sep_moved;
    phase_end(r, 4, t);
    marktmu(g);  /* mark `preserved' userdata */
    phase_end(r, 5, t);
    udsize += propagateall(g);  /* remark, to propagate `preserveness' */
    phase_end(r, 6, t);
#if defined(RADIANT_LUA_GCSEPSWEEP)
    if (r.mode != LUAI_GCPH_OFF && g->gcsep)  /* switch on: collect the pins for the next atomic() */
      sep_restart((GCSep *)g->gcsep);
#endif
  }
  wklisted = cleartable(g, g->weak);  /* remove collected objects from weak tables */
  if (g->gcwkon) {  /* [perf] GC 2a: this mark is over (barriers in the sweep take 5.1's path) */
    luai_gcstat_weak(g, wklisted, r.weaktables, g->gcwkall, g->gcwkverify, wkverified, wkmissed);
    g->gcwkon = 0;
    g->gcwkn = 0;
    g->gcwkall = 0;
  }
  phase_end(r, 8, t);
#if defined(RADIANT_LUA_GCCHECK)
  luaC_inccheck(L);  /* [perf] checker builds: the heap as the sweep will see it */
#endif
  /* flip current white */
  g->currentwhite = cast_byte(otherwhite(g));
  g->sweepstrgc = 0;
  g->sweepgc = &g->rootgc;
  g->gcstate = GCSsweepstring;
  g->estimate = g->totalbytes - udsize;  /* first estimate */
  phase_end(r, 9, t);
  r.total = t - t0;
  luai_gcstat_phases(g, &r);
}


#if defined(RADIANT_LUA_GENGC)
/*
** ===================================================================================================================
** [perf] Generational mode: Lua 5.5's design (lgc.c "Generational Collector") ported onto 5.1's object lists.
** Design and every deviation from 5.5: docs\lua_generational_gc.md. Summary of the 5.1 specifics:
**  - one object chain: segment A = rootgc .. main thread (tables, closures, protos, threads, closed upvalues), segment
**    B = main thread->next .. NULL (all userdata; plays 5.5's `finobj' role). Both newest first, so the young part is
**    the head of each segment. Partition pointers: A survival/old1/reallyold/firstold1, B usurvival/uold1/ureallyold.
**  - strings live only in the string table: young collections never free them; a major cycle entered from minor mode
**    whitens them without freeing (gcstrkeep) before its full mark.
**  - "dead" in a gen sweep uses 5.1's sweep test (other white, FIXED objects never dead), not 5.5's "any white": an object
**    whitened during the sweep itself (5.1 relinks closed upvalues of a freed thread) must not die.
**  - finalizers are not all run at the end of a young collection (5.5 does): they run in the following allocation steps
**    at 5.1's GCSfinalize pace, and in idle steps; tmudata's old+black head (`tmuold') is skipped by young collections.
** ===================================================================================================================
*/

static l_mem singlestep (lua_State *L);

#include <stdlib.h>  /* realloc/free of the registry cards */

/* major cycle when bytes promoted since the last major reach this % of the bytes alive then. 5.5's default is 70; in game
** (run 20261117_115441) that let the heap reach 2-2.6 GB between majors (base ~1.5 GB) and each major's atomic() took
** 300-700 ms: 40 caps the heap and the size of each major's userdata walk. 20 since the settings run 20261117_202821
** (200 save: same speed, private peak 11.7 -> 10.2 GB, Lua server peak 3.5 -> 2.7 GB; the player option's default). */
#define GEN_MINORMAJOR	20

/* not dead in a sweep after atomic(): 5.1 sweeplist's test (marked with the current white, or non-white, or FIXED) */
#define sweepalive(g,o)	(((o)->gch.marked ^ WHITEBITS) & otherwhite(g))

/* nursery N (RADIANT_LUA_GCNURSERY_KB): a young collection when the engine's idle loop finds N/2 young bytes, or at the
** latest at 2N of allocation. Default 24 MB since the settings run 20261117_202821 (with majors at 20 %: half as many young
** collections, same total time, less promotion); 12 MB before; 6 MB in the first in-game run (20261117_110309) collected
** every ~1 s, short enough to promote many medium-lived objects. */
static lu_mem gen_nursery (void) {
  static int kb = -1;
  if (kb < 0) kb = luai_gcenv_int("RADIANT_LUA_GCNURSERY_KB", 24 * 1024);
  return (lu_mem)(kb < 16 ? 16 : kb) * 1024u;
}

#define GEN_FINSTEP	(16 * 1024)	/* while finalizers are pending: a step every 16 KB of allocation */

/* finalizers per KB of allocation while pending (RADIANT_LUA_GCFINPACE). Default 20 = 5.1's GCSfinalize rate (a GC step
** per KB of allocation, 2000 work units at stepmul 200, GCFINALIZECOST 100 each), the rate the incremental mode runs
** them at in game. */
static int gen_finpace (void) {
  static int n = -1;
  if (n < 0) n = luai_gcenv_int("RADIANT_LUA_GCFINPACE", 20);
  return n < 1 ? 1 : n;
}

/* may a state that wants gen mode switch now? Tests: RADIANT_LUA_GCGEN_MINKB = heap size threshold. Game (unset): the hook
** opened the gate (radiant_gc_setmode(1): a game in play) after this state was made, and the heap is >= 16 MB (not a tiny
** state) */
static int gen_mayenter (global_State *g) {
  static int kb = -2;
  if (kb == -2) kb = luai_gcenv_int("RADIANT_LUA_GCGEN_MINKB", -1);
  if (kb >= 0) return g->totalbytes >= (lu_mem)kb * 1024u;
#if defined(RADIANT_LUA_GENCHECK)
  if (gen_brk() == 12)  /* switch self-test (genswitch_test): the epoch ignored - a state made after setmode(1) enters */
    return g->totalbytes >= (lu_mem)16 * 1024 * 1024;
#endif
  return luai_gcgen_epoch() != g->gcgenepoch && g->totalbytes >= (lu_mem)16 * 1024 * 1024;
}

/* tests: RADIANT_LUA_GCFLIP_KB = N > 0 flips the state's wanted mode every time its heap moved N KB (up or down) since the
** last flip, so every switch (into gen at any point of an incremental cycle, out of minor mode, out of a major cycle,
** wanted out during a sweep-to-old) happens many times at arbitrary points under the checker. 0 (default): off. */
static lu_mem gen_flipkb (void) {
  static int kb = -1;
  if (kb < 0) { kb = luai_gcenv_int("RADIANT_LUA_GCFLIP_KB", 0); if (kb < 0) kb = 0; }
  return (lu_mem)kb;
}

/* the mode this state should be in: the test environment (RADIANT_LUA_GCMODE=gen at creation, or the flip knob), else
** the player's choice through the hook (radiant_gc_setmode) */
static int gen_wanted (global_State *g) {
  lu_mem fk = gen_flipkb();
  if (fk > 0) {
    lu_mem d = g->totalbytes > g->gcflipbase ? g->totalbytes - g->gcflipbase : g->gcflipbase - g->totalbytes;
    if (d >= fk * 1024u) {
      g->gcflipwant = cast_byte(!g->gcflipwant);
      g->gcflipbase = g->totalbytes;
    }
    return g->gcflipwant;
  }
#if defined(RADIANT_LUA_GENCHECK)
  if (gen_brk() == 13)  /* switch self-test (genswitch_test): the player's "off" ignored once a state is in gen mode */
    return g->gcwantgen || luai_gcgen_mode() || g->gckind != KGC_INC;
#endif
  return g->gcwantgen || luai_gcgen_mode();
}

static lu_mem gen_minormajor (void) {  /* % (RADIANT_LUA_GCMINORMAJOR; tests set it low to force frequent major cycles) */
  static int pct = -1;
  if (pct < 0) pct = luai_gcenv_int("RADIANT_LUA_GCMINORMAJOR", GEN_MINORMAJOR);
  return (lu_mem)(pct < 1 ? 1 : pct);
}

#define tmupending(g)	((g)->tmudata != NULL || (g)->tmuyoung != NULL)

static void gen_setthreshold (global_State *g) {
  if (tmupending(g))  /* finalizers pending: a step every GEN_FINSTEP of allocation drains them at 5.1's rate */
    g->GCthreshold = g->totalbytes + GEN_FINSTEP;
  else  /* allocation backstop: a young collection at 2 x the nursery */
    g->GCthreshold = g->genyoung + 2 * gen_nursery();
}

/*
** Run pending finalizers: at most `maxn' (0: no count limit), for at most `budget_us' (0: no time limit).
** History: idle steps only (run 20261117_104924) let them pile up on a saturated server; then time slices (0.3 ms per
** 64 KB, 2 ms after each young collection; run 20261117_110309) still left udata waiting across young collections, where
** they age like everything else (5.5 sweepgen of tobefnz): finalized only once old, they stay as old garbage until the
** next major cycle (promotion ~4 MB/s, heap 1.3 -> 2.5 GB between majors). 5.5 runs them all right after the young
** collection; here, 5.1's own pace (count per KB allocated, like the incremental mode in game), so a young collection's
** batch is finalized long before the next one and those udata die young.
*/
static void gen_finalize (lua_State *L, global_State *g, int maxn, unsigned int budget_us) {
  unsigned long long t0 = luai_gcstat_now();
  unsigned long long lim = t0 + (unsigned long long)budget_us * luai_gcstat_ticks_us();
  int n = 0;
  while (tmupending(g)) {
    GCTM(L);
    n++;
    if (!isgenminor(g))  /* the finalizer ran a full collection: minor mode left (gen_step), the rest is the cycle's */
      break;
    if (maxn && n >= maxn)
      break;
    if (budget_us && (n & 15) == 0 && luai_gcstat_now() >= lim)
      break;
  }
  g->fincount += (unsigned long long)n;
  g->finticks += luai_gcstat_now() - t0;
}

/* bytes of one object (for the promotion counter; 5.5 objsize) */
static lu_mem gen_objsize (GCObject *o) {
  switch (o->gch.tt) {
    case LUA_TTABLE: { Table *h = gco2h(o);
      return sizeof(Table) + sizeof(TValue) * h->sizearray + sizeof(Node) * sizenode(h); }
    case LUA_TFUNCTION: { Closure *cl = gco2cl(o);
      return cl->c.isC ? sizeCclosure(cl->c.nupvalues) : sizeLclosure(cl->l.nupvalues); }
    case LUA_TUSERDATA: return sizeudata(gco2u(o));
    case LUA_TPROTO: return sizeof(Proto);
    case LUA_TTHREAD: { lua_State *th = gco2th(o);
      return sizeof(lua_State) + sizeof(TValue) * th->stacksize + sizeof(CallInfo) * th->size_ci; }
    case LUA_TUPVAL: return sizeof(UpVal);
    default: return 0;
  }
}

/* gray-list link of an object that can be in a gray list (5.1: tables, closures, threads, protos; never udata) */
static GCObject **getgclist (GCObject *o) {
  switch (o->gch.tt) {
    case LUA_TTABLE: return &gco2h(o)->gclist;
    case LUA_TFUNCTION: return &gco2cl(o)->c.gclist;
    case LUA_TTHREAD: return &gco2th(o)->gclist;
    case LUA_TPROTO: return &gco2p(o)->gclist;
    default: lua_assert(0); return NULL;
  }
}

/* re-mark a black object at the start of a young collection (its references may be young): 5.1 reallymarkobject
** for a non-white object */
static void remarkold (global_State *g, GCObject *o) {
  switch (o->gch.tt) {
    case LUA_TSTRING: break;
    case LUA_TUSERDATA: {
      Table *mt = gco2u(o)->metatable;
      if (mt) markobject(g, mt);
      markobject(g, gco2u(o)->env);
      break;
    }
    case LUA_TUPVAL: {
      UpVal *uv = gco2uv(o);
      markvalue(g, uv->v);
      /* [perf] userdata age K > 2: nothing visits this (now old) upvalue again, so a young userdata it holds becomes old
      ** at once (old0: 5.5's forward barrier; old1 next, then old) */
      if (g->genudage > 2 && !ukeep_off() && ustaysv(g, uv->v))
        setage(gcvalue(uv->v), G_OLD0);
      break;
    }
    case LUA_TFUNCTION: case LUA_TTABLE: case LUA_TTHREAD: case LUA_TPROTO: {
      GCObject **l = getgclist(o);
      black2gray(o);
      *l = g->gray;
      g->gray = o;
      break;
    }
    default: lua_assert(0);
  }
}

/* 5.5 markold: old1 objects in [from, to) become old; black ones are re-marked (they may still point to survivals) */
static void markold (global_State *g, GCObject *from, GCObject *to) {
  GCObject *p;
  for (p = from; p != to && p != NULL; p = p->gch.next) {
    if (getage(p) == G_OLD1) {
      lua_assert(!iswhite(p));
      setage(p, G_OLD);
      if (isblack(p))
        remarkold(g, p);
    }
  }
}

/* [perf] an object of a list (pfirstold1 set; NULL: open upvalues of a thread, the waiting rings) just became old1: promotion
** bytes, segment A's first old1 (the fallback walk), and the old1 list for markold */
static void gen_isold1 (global_State *g, GCObject *curr, GCObject **pfirstold1, lu_mem *paddedold) {
  *paddedold += gen_objsize(curr);
  if (pfirstold1 == NULL) return;
  if (*pfirstold1 == NULL)
    *pfirstold1 = curr;  /* first OLD1 object in the list */
#if defined(RADIANT_LUA_GENCHECK)
  if (gen_brk() == 10 && curr->gch.tt == LUA_TUSERDATA) return;  /* checker self-test 10: userdata missing from the old1 list */
#endif
  o1_push(g, curr);
}

/* [perf] markold over the old1 list (same per-object work as markold; push order instead of list order, which only
** changes the order objects are grayed in). 0: no usable list, the caller walks. */
static int markold_list (global_State *g) {
  Old1Vec *a = (Old1Vec *)g->old1vec;
  size_t i;
  if (a == NULL || a->bad) {  /* the list missed some: the walks */
    if (a) { a->n = 0; a->bad = 0; }
    return 0;
  }
  for (i = 0; i < a->n; i++) {
    GCObject *p = a->v[i];
#if defined(RADIANT_LUA_GCPREFETCH)
    if (i + PF_DIST < a->n) pf_fetch(a->v[i + PF_DIST]);
#endif
    if (getage(p) == G_OLD1) {  /* (a table touched since is touched1: in grayagain, visited anyway) */
      lua_assert(!iswhite(p));
      setage(p, G_OLD);
      if (isblack(p))
        remarkold(g, p);
    }
  }
  a->n = 0;
#if defined(RADIANT_LUA_GENCHECK)
  {  /* the walks must find nothing left (both segments are one chain) */
    GCObject *o, *first = NULL;
    int miss = 0;
    for (o = g->rootgc; o != NULL; o = o->gch.next)
      if (getage(o) == G_OLD1) { if (!miss++) first = o; }
    if (miss) {
      luai_genlog("GENCHECK OLD1MISS: %d old1 objects were not in the old1 list (first %p tt %d)\n", miss, (void *)first, first->gch.tt);
      fflush(stderr);
      luai_gcabort();
    }
  }
#endif
  return 1;
}

/* advance the age of an object that survived a young collection (5.5 sweepgen's live branch) */
static void gen_survive (global_State *g, GCObject *curr, int white, GCObject **pfirstold1, lu_mem *paddedold) {
  static const lu_byte nextage[] = {
    G_SURVIVAL,  /* from G_NEW */
    G_OLD1,      /* from G_SURVIVAL */
    G_OLD1,      /* from G_OLD0 */
    G_OLD,       /* from G_OLD1 */
    G_OLD,       /* from G_OLD (do not change) */
    G_TOUCHED1,  /* from G_TOUCHED1 (do not change) */
    G_TOUCHED2   /* from G_TOUCHED2 (do not change) */
  };
  int age = getage(curr);
  if (age == G_NEW) {  /* new objects go back to white */
    curr->gch.marked = cast_byte((curr->gch.marked & maskmarks) | white);
    setage(curr, G_SURVIVAL);
  }
  else if (g->genudage > 2 && curr->gch.tt == LUA_TUSERDATA && (age == G_SURVIVAL || age >= G_USURV2)) {
    /* [perf] userdata age K > 2: stage s (survived s young collections) -> s + 1; still young below K (white again,
    ** swept and separated like a new one), else old1 keeping its color like 5.5's survival -> old1 */
    int s = ustage(curr);
    if (s + 1 < g->genudage) {
      curr->gch.marked = cast_byte((curr->gch.marked & maskmarks) | white);
      setage(curr, G_USURV2 + s - 1);
    }
    else {
      setage(curr, G_OLD1);
      gen_isold1(g, curr, pfirstold1, paddedold);
    }
  }
  else {  /* all other objects will be old, and so keep their color */
    lua_assert(age != G_OLD1);  /* advanced in 'markold' */
    setage(curr, nextage[age]);
    if (getage(curr) == G_OLD1)
      gen_isold1(g, curr, pfirstold1, paddedold);
  }
}

/*
** 5.5 sweepgen over [*p, limit): free dead objects, advance the ages of the others. Open upvalues of every swept thread
** are swept with it (5.1 keeps them in the thread's list). freeobj of a dead thread closes its live upvalues, and 5.1
** links those at the head of rootgc: when that is where `p' points, they are skipped (already swept with the thread).
*/
static thread_local unsigned long long ys_swept, ys_freed;  /* young-collection statistics (per collection) */
#if defined(RADIANT_LUA_GCPREFETCH)
/* [perf] young userdata sweep: the separation's kept list (pf->prev after its walk) is the list in sweep order; prefetch
** PF_DIST objects ahead (a stale entry only costs a useless prefetch) */
typedef struct SweepHint { GCObject **v; size_t n, k; } SweepHint;
static thread_local SweepHint *ys_hint;
#endif

static GCObject **sweepgen (lua_State *L, global_State *g, GCObject **p, GCObject *limit,
                            GCObject **pfirstold1, lu_mem *paddedold) {
  int white = luaC_white(g);
  GCObject *curr;
  while ((curr = *p) != limit) {
    ys_swept++;
#if defined(RADIANT_LUA_GCPREFETCH)
    if (ys_hint) {
      if (ys_hint->k + PF_DIST < ys_hint->n) pf_fetch(ys_hint->v[ys_hint->k + PF_DIST]);
      ys_hint->k++;
    }
#endif
    if (curr->gch.tt == LUA_TTHREAD)
      sweepgen(L, g, &gco2th(curr)->openupval, NULL, NULL, paddedold);
    if (!sweepalive(g, curr)) {  /* dead */
      GCObject *next = curr->gch.next;
      lua_assert(!isold(curr));
      ys_freed++;
      *p = next;
      if (curr == g->rootgc)
        g->rootgc = next;
      freeobj(L, curr);
      while (*p != next)  /* objects freeobj put at the head of the list (closed upvalues of a freed thread) */
        p = &(*p)->gch.next;
    }
    else {
      gen_survive(g, curr, white, pfirstold1, paddedold);
      p = &curr->gch.next;
    }
  }
  return p;
}

/* udata waiting in tmudata are alive (marktmu marked them): only their ages advance (5.5 sweepgen of tobefnz). Past the
** settled prefix only; the prefix then grows over the ones now old and black (marked in this collection, so their
** metatable / env were marked too and age with them) */
static void gen_agetmu (global_State *g, lu_mem *paddedold) {
  GCObject *u = tmu_walkstart(g);
  int white = luaC_white(g);
  int prefix = 1;
  TmuBatch *b = (TmuBatch *)g->tmubatch;
  /* tmudata past its settled prefix (in minor mode it only gets a major cycle's backlog, all settled: normally empty) */
  if (u) {
    do {
      u = u->gch.next;
      gen_survive(g, u, white, NULL, paddedold);
      if (prefix) {
        if (getage(u) == G_OLD && isblack(u)) g->tmuold = u;
        else prefix = 0;
      }
    } while (u != g->tmudata);
  }
  /* tmuyoung: udata still waiting from earlier collections (ring; few while finalizers keep up), then this collection's
  ** batch from its array, prefetched */
  if (b != NULL && !b->bad) {
    size_t i;
    if (b->before != NULL) {  /* the older part: tmuyoung's head .. `before' (the batch was appended after it) */
      u = g->tmuyoung;
      do { u = u->gch.next; gen_survive(g, u, white, NULL, paddedold); } while (u != b->before);
    }
    for (i = 0; i < b->n; i++) {
#if defined(RADIANT_LUA_GCPREFETCH)
      if (i + PF_DIST < b->n) pf_fetch(b->v[i + PF_DIST]);
#endif
      gen_survive(g, b->v[i], white, NULL, paddedold);
    }
  }
  else if ((u = g->tmuyoung) != NULL) {
    do { u = u->gch.next; gen_survive(g, u, white, NULL, paddedold); } while (u != g->tmuyoung);
  }
}

/* young collection, before its separation: udata still waiting from earlier collections (tmuyoung, and tmudata past its
** settled prefix) go old1 -> old (5.5 markold of tobefnz) and are re-marked (5.1 marktmu: makewhite + reallymarkobject).
** The separation that follows marks the new ones itself. */
static void gen_marktmu_pending (global_State *g) {
  GCObject *u;
  int mark = 1;
#if defined(RADIANT_LUA_GENCHECK)
  if (gen_brk() == 4) mark = 0;  /* checker self-test: waiting udata not re-marked */
#endif
  if ((u = tmu_walkstart(g)) != NULL) {
    do {
      u = u->gch.next;
      if (getage(u) == G_OLD1) setage(u, G_OLD);
      if (mark) { makewhite(g, u); reallymarkobject(g, u); }
    } while (u != g->tmudata);
  }
  if ((u = g->tmuyoung) != NULL) {
    do {
      u = u->gch.next;
      if (getage(u) == G_OLD1) setage(u, G_OLD);
      if (mark) { makewhite(g, u); reallymarkobject(g, u); }
    } while (u != g->tmuyoung);
  }
}

/* 5.5 correctgraylist: drop white objects, touched1 -> touched2 (stays, black), keep threads, everything else leaves */
static GCObject **correctgraylist (GCObject **p) {
  GCObject *curr;
  while ((curr = *p) != NULL) {
    GCObject **next = getgclist(curr);
    if (iswhite(curr))
      *p = *next;  /* remove */
    else if (getage(curr) == G_TOUCHED1) {
      lua_assert(isgray(curr));
      gray2black(curr);  /* black, for the next barrier */
      setage(curr, G_TOUCHED2);
      p = next;  /* remain */
    }
    else if (curr->gch.tt == LUA_TTHREAD) {
      lua_assert(!isblack(curr));
      p = next;  /* remain: threads are visited by every young collection */
    }
    else {
      lua_assert(isold(curr));
      if (getage(curr) == G_TOUCHED2)
        setage(curr, G_OLD);
      if (!isblack(curr)) gray2black(curr);
      *p = *next;  /* remove */
    }
  }
  return p;
}

static void correctgraylists (global_State *g) {
  GCObject **list = correctgraylist(&g->grayagain);
  *list = g->weak;
  g->weak = NULL;
  correctgraylist(list);
}


/*
** atomic() of a young collection: 5.1's atomic marking, preceded by the roots (markroot is not used in gen mode, it
** would drop the gray lists kept between young collections: threads, touched tables, forward-barrier marks).
*/
static void gen_atomic (lua_State *L, unsigned long long *ph, unsigned long long *t) {
  global_State *g = G(L);
  unsigned long long n;
  markobject(g, g->mainthread);
  markvalue(g, gt(g->mainthread));
  markvalue(g, registry(L));
  markmt(g);  /* 5.1 sets mt[] without a barrier */
  markobject(g, L);  /* running thread */
  markregcards(L, g);  /* young values stored into the registry since the last two collections */
  remarkupvals(g);
  propagateall(g);
  g->gray = g->weak;
  g->weak = NULL;
  propagateall(g);
  g->gray = g->grayagain;
  g->grayagain = NULL;
  propagateall(g);
  n = luai_gcstat_now(); ph[1] += n - *t; *t = n;
  gen_marktmu_pending(g);  /* the ones waiting from earlier collections */
  {
    TmuBatch *b = tmub_get(g);
    if (b) { b->n = 0; b->bad = 0; b->before = g->tmuyoung; }
  }
  luaC_separateudata(L, 0);  /* young udata only (stops at uold1); new ones go to tmuyoung, marked there */
  propagateall(g);
  cleartable(g, g->weak);  /* (gcsepsweep is 0 here: sepsweep is incremental-only, sep_begin) */
  g->currentwhite = cast_byte(otherwhite(g));  /* flip current white */
  n = luai_gcstat_now(); ph[2] += n - *t; *t = n;
}

static void minor2inc (lua_State *L, global_State *g, lu_byte kind);

/* 5.5 youngcollection (finalizers excepted: they run in later idle steps) */
static void youngcollection (lua_State *L, global_State *g, int idle) {
  lu_mem addedold = 0;
  GCObject **psurvival;
  GCObject *dummy;
  GCObject *u;
  unsigned long long t0 = luai_gcstat_now(), t = t0, n;
  unsigned long long ph[6] = {0, 0, 0, 0, 0, 0}, touched = 0, tslots = 0, threads = 0;
  unsigned long long cards = g->regdirty, youngbytes = g->totalbytes > g->genyoung ? g->totalbytes - g->genyoung : 0;
  int regtouched = ttistable(registry(L)) && isgray(obj2gco(hvalue(registry(L))));
  lua_assert(g->gcstate == GCSpropagate);
  luai_gcstat_peak(g, g->totalbytes);  /* [perf] the heap is at its largest right before a young collection */
  for (u = g->grayagain; u != NULL; u = *getgclist(u)) {  /* [perf] statistics: what will be re-traversed */
    if (u->gch.tt == LUA_TTABLE) { touched++; tslots += (unsigned long long)sizenode(gco2h(u)) + gco2h(u)->sizearray; }
    else if (u->gch.tt == LUA_TTHREAD) threads++;
  }
  ys_swept = ys_freed = 0;
  if (!markold_list(g)) {  /* [perf] the old1 list, else 5.5's walks: */
    if (g->firstold1)  /* are there regular OLD1 objects? */
      markold(g, g->firstold1, g->reallyold);
    markold(g, g->mainthread->next, g->ureallyold);  /* userdata: young part and old1 part (5.5 finobj) */
  }
  g->firstold1 = NULL;
  n = luai_gcstat_now(); ph[0] = n - t; t = n;
  gen_atomic(L, ph, &t);
  g->gcstate = GCSsweep;  /* barriers during the sweep (closing upvalues of freed threads) must not mark */
  /* segment A: sweep nursery and get a pointer to its last live element, then the survivals */
  psurvival = sweepgen(L, g, &g->rootgc, g->survival, &g->firstold1, &addedold);
  sweepgen(L, g, psurvival, g->old1, &g->firstold1, &addedold);
  g->reallyold = g->old1;
  g->old1 = *psurvival;  /* 'survival' survivals are old now */
  g->survival = g->rootgc;  /* all news are survivals */
  n = luai_gcstat_now(); ph[3] = n - t; t = n;
  /* segment B (userdata) */
  dummy = NULL;
#if defined(RADIANT_LUA_GCPREFETCH)
  {
  SweepHint sh;
  GCPf *pfh = (GCPf *)g->gcpf;
  if (pfh != NULL && pfh->prev.n) { sh.v = pfh->prev.v; sh.n = pfh->prev.n; sh.k = 0; ys_hint = &sh; }
#endif
  if (g->genudage <= 2) {
    psurvival = sweepgen(L, g, &g->mainthread->next, g->usurvival, &dummy, &addedold);
    sweepgen(L, g, psurvival, g->uold1, &dummy, &addedold);
    g->ureallyold = g->uold1;
    g->uold1 = *psurvival;
    g->usurvival = g->mainthread->next;
  }
  else {  /* [perf] userdata age K > 2: K young regions. Region j = [start_j, start_j+1) holds what survived j collections
          ** (start_0 the head, start_1 usurvival, start_2..K-1 ucohort[0..K-3], start_K uold1); after the sweep the
          ** live part of region j starts at *pp[j] and has survived j + 1 */
    int k, K = g->genudage;
    GCObject **pp[GEN_UMAXK + 1];
    pp[0] = &g->mainthread->next;
    for (k = 0; k < K; k++)
      pp[k + 1] = sweepgen(L, g, pp[k], k == 0 ? g->usurvival : k < K - 1 ? g->ucohort[k - 1] : g->uold1, &dummy, &addedold);
    g->ureallyold = g->uold1;
    g->uold1 = *pp[K - 1];
    for (k = 1; k <= K - 2; k++) g->ucohort[k - 1] = *pp[k];
    g->usurvival = g->mainthread->next;
  }
#if defined(RADIANT_LUA_GCPREFETCH)
  ys_hint = NULL;
  }
#endif
  n = luai_gcstat_now(); ph[4] = n - t; t = n;
  gen_agetmu(g, &addedold);
  ageregcards(g);
  g->genpromoted += addedold;
  correctgraylists(g);
  g->gcstate = GCSpropagate;
  g->genyoung = g->totalbytes;
  gen_setthreshold(g);
  n = luai_gcstat_now(); ph[5] = n - t;
  luai_gcstat_young(g, ph, ys_swept, ys_freed, idle, touched, tslots, threads, cards, regtouched, youngbytes);
  luai_gcstat_youngreg(g, ys_reghash, ys_regslots, g->regresizes);
  luai_gcstat_fin(g, g->tmucount, g->fincount, g->finticks);
  luai_gcstat_pause(g, 1, t0);  /* [perf] the young collection is the pause in gen mode (finalizers below not included) */
#if defined(RADIANT_LUA_GENCHECK)
  luaC_gencheck(L, 1 | 4);  /* (4: after a young collection) */
#endif
  if (g->genpromoted >= g->genbase / 100 * gen_minormajor())  /* too much old garbage may have piled up */
    minor2inc(L, g, KGC_GENMAJOR);
  /* finalizers of this collection: from the next steps on (gen_setthreshold above), at 5.1's pace */
}

/* one live object of a sweep-to-old becomes old: threads go to `grayagain' (gray), open upvalues stay gray, a table a
** backward barrier caught during an incremental sweep-to-old stays touched1 and gray (it is in `grayagain'), everything
** else turns black */
static void sweep2old_obj (global_State *g, GCObject *curr) {
  if (getage(curr) == G_TOUCHED1 && isgray(curr))
    return;
  setage(curr, G_OLD);
  curr->gch.marked = cast_byte(curr->gch.marked & maskmarks);  /* gray (no white, no black) */
  if (curr->gch.tt == LUA_TTHREAD) {  /* threads must be watched */
    gco2th(curr)->gclist = g->grayagain;
    g->grayagain = curr;
  }
  else if (curr->gch.tt == LUA_TUPVAL && gco2uv(curr)->v != &gco2uv(curr)->u.value)
    ;  /* open upvalues are always gray */
  else
    gray2black(curr);
}

/*
** 5.5 sweep2old over a whole list: free dead objects, everything alive becomes old.
*/
static void sweep2old (lua_State *L, GCObject **p) {
  global_State *g = G(L);
  GCObject *curr;
  while ((curr = *p) != NULL) {
    if (curr->gch.tt == LUA_TTHREAD)
      sweep2old(L, &gco2th(curr)->openupval);
    if (!sweepalive(g, curr)) {
      GCObject *next = curr->gch.next;
      *p = next;
      if (curr == g->rootgc)
        g->rootgc = next;
      freeobj(L, curr);
      while (*p != next)
        p = &(*p)->gch.next;
    }
    else {
      sweep2old_obj(g, curr);
      p = &curr->gch.next;
    }
  }
}

/*
** [perf] Incremental sweep-to-old (major -> minor switch without 5.5's stop-the-world sweep of the whole heap). After a
** major cycle's atomic() the normal incremental sweep runs, except that survivors become old instead of white; the game
** runs between steps. Rules while it lasts (gcsweep2old): barriers and closing upvalues follow gen-mode semantics (an
** unswept black parent will be old: a value it receives is marked and made old0; a table caught by the backward barrier
** stays touched1); objects created meanwhile sit in front of the sweep position and are never swept: they are the young
** generation when minor mode starts. The sweep never rests on a pointer that new objects can be inserted behind: it
** starts after the first live object of segment A, and at the start of segment B it skips the userdata created since
** and advances to the first live one in the same step.
*/
static void finish_sweep2old (lua_State *L, global_State *g);

/* sweep from *p until the first live object, which becomes old; returns the position after it (or the list end) */
static GCObject **sweep2old_tolive (lua_State *L, global_State *g, GCObject **p, GCObject **pfirst) {
  GCObject *curr;
  while ((curr = *p) != NULL) {
    if (curr->gch.tt == LUA_TTHREAD)
      sweep2old(L, &gco2th(curr)->openupval);
    if (!sweepalive(g, curr)) {
      *p = curr->gch.next;
      if (curr == g->rootgc)
        g->rootgc = curr->gch.next;
      freeobj(L, curr);
    }
    else {
      sweep2old_obj(g, curr);
      *pfirst = curr;
      return &curr->gch.next;
    }
  }
  return p;
}

static void enter_sweep2old (lua_State *L, global_State *g) {
  GCObject *w;
  /* atomic() set gcstate = GCSsweepstring, sweepstrgc = 0, sweepgc = &rootgc and flipped the white; no mutator yet.
  ** 5.1 leaves weak tables gray after atomic(), and a store into a gray table passes no barrier: while the game runs
  ** during the sweep-to-old such a table could receive a young value and then be swept to old black without it ever
  ** being traversed. So they turn black now (they are all in `weak' after atomic's cleartable): stores go through the
  ** backward barrier (touched1). Threads and open upvalues stay gray: they are traversed by every young collection. */
  for (w = g->weak; w != NULL; w = gco2h(w)->gclist)
    if (isgray(w)) gray2black(w);
  g->gray = g->grayagain = g->weak = NULL;
  clearregcards(g);
  g->gcstrkeep = 0;
  g->gcsweep2old = 1;
  g->g2o_bstarted = 0;
  g->g2o_bhead = g->mainthread->next;
  g->g2o_firstA = g->g2o_firstB = NULL;
  g->sweepgc = sweep2old_tolive(L, g, &g->rootgc, &g->g2o_firstA);  /* the main thread is live: never past A */
  if (g->sweepgc == &g->mainthread->next) {  /* A held only the main thread */
    GCObject **p = &g->mainthread->next;  /* (nothing new yet: same step) */
    g->g2o_bstarted = 1;
    g->sweepgc = sweep2old_tolive(L, g, p, &g->g2o_firstB);
  }
}

static GCObject **sweep2old_step (lua_State *L, global_State *g, GCObject **p, lu_mem count) {
  GCObject *curr;
  while ((curr = *p) != NULL && count-- > 0) {
    if (p == &g->mainthread->next && !g->g2o_bstarted) {  /* start of segment B: skip udata created since, then */
      g->g2o_bstarted = 1;                                 /* advance to the first live one in this same step */
      while (*p != g->g2o_bhead)
        p = &(*p)->gch.next;
      return sweep2old_tolive(L, g, p, &g->g2o_firstB);
    }
    if (curr->gch.tt == LUA_TTHREAD)
      sweep2old(L, &gco2th(curr)->openupval);
    if (!sweepalive(g, curr)) {
      GCObject *next = curr->gch.next;
      *p = next;
      if (curr == g->rootgc)
        g->rootgc = next;
      freeobj(L, curr);
      while (*p != next)
        p = &(*p)->gch.next;
    }
    else {
      sweep2old_obj(g, curr);
      if (!g->g2o_bstarted) { if (g->g2o_firstA == NULL) g->g2o_firstA = curr; }
      else if (g->g2o_firstB == NULL) g->g2o_firstB = curr;
      p = &curr->gch.next;
    }
  }
  return p;
}

static void sweep2old_strbucket (lua_State *L, global_State *g, int i) {
  GCObject **p = &g->strt.hash[i];
  GCObject *curr;
  while ((curr = *p) != NULL) {
    if (!sweepalive(g, curr)) {
      *p = curr->gch.next;
      freeobj(L, curr);
    }
    else {
      setage(curr, G_OLD);
      curr->gch.marked = cast_byte(curr->gch.marked & maskmarks);
      p = &curr->gch.next;
    }
  }
}

static void finish_sweep2old (lua_State *L, global_State *g) {
  GCObject *u;
  unsigned long long t0 = luai_gcstat_now();
  g->gcsweep2old = 0;
  /* tmudata = this major's atomic() separations only (its GCSfinalize drained the earlier ones before the mark began):
  ** made old when separated, black from marktmu, so all settled. (A walk here cost ~100-170 ms over millions.) */
#if defined(RADIANT_LUA_GENCHECK)
  if ((u = g->tmudata) != NULL) {
    do { u = u->gch.next; lua_assert(getage(u) == G_OLD && isblack(u)); } while (u != g->tmudata);
  }
#else
  (void)u;
#endif
  lua_assert(g->tmuyoung == NULL);
  g->tmuold = g->tmudata;
  /* young generation = everything created during the sweep-to-old (in front of the first object it made old) */
  g->survival = g->old1 = g->reallyold = g->g2o_firstA ? g->g2o_firstA : obj2gco(g->mainthread);
  g->firstold1 = NULL;
  gen_setpartsB(g, g->g2o_firstB);  /* NULL: no old userdata */
  g->gckind = KGC_GENMINOR;
  g->genbase = g->totalbytes;
  g->genpromoted = 0;
  /* `grayagain' holds the threads (swept to old) and the tables a backward barrier caught during the sweep-to-old.
  ** Those tables were touched in what is, for the young generation, the current cycle: they must stay touched1 (the
  ** first young collection traverses them, the second one again as touched2). 5.5's correctgraylists here would age
  ** them to touched2 at once (5.5's stop-the-world switch never has any), and the second traversal would be lost. */
  {
    GCObject **p = &g->grayagain, *curr;
    while ((curr = *p) != NULL) {
      GCObject **next = getgclist(curr);
      if (iswhite(curr))
        *p = *next;  /* remove */
      else if ((getage(curr) == G_TOUCHED1 && isgray(curr)) || curr->gch.tt == LUA_TTHREAD)
        p = next;  /* remain */
      else {
        if (!isblack(curr)) gray2black(curr);
        *p = *next;  /* remove */
      }
    }
  }
  checkSizes(L);
  g->gcstate = GCSpropagate;
  g->genyoung = g->totalbytes;
  g->estimate = g->totalbytes;
  g->gcdept = 0;
  gen_setthreshold(g);
  luai_gcstat_pause(g, 2, t0);  /* (only this last step: the sweep itself was incremental) */
#if defined(RADIANT_LUA_GENCHECK)
  luaC_gencheck(L, 1 | 2);  /* objects created during the sweep-to-old are legitimately new (2: skip that rule) */
#endif
}

/* strings when entering gen mode: free the dead, the others become old and non-white */
static void sweep2old_strings (lua_State *L, global_State *g) {
  int i;
  for (i = 0; i < g->strt.size; i++) {
    GCObject **p = &g->strt.hash[i];
    GCObject *curr;
    while ((curr = *p) != NULL) {
      if (!sweepalive(g, curr)) {
        *p = curr->gch.next;
        freeobj(L, curr);
      }
      else {
        setage(curr, G_OLD);
        curr->gch.marked = cast_byte(curr->gch.marked & maskmarks);
        p = &curr->gch.next;
      }
    }
  }
}

/*
** 5.5 atomic2gen, right after a full atomic(): sweep everything to old and enter minor mode. v1: one stop-the-world
** sweep (5.5 semantics); an incremental version is in the design doc if this pause matters.
*/
static void atomic2gen (lua_State *L, global_State *g) {
  GCObject *u;
  unsigned long long t0 = luai_gcstat_now();
  g->gray = g->grayagain = g->weak = NULL;
  g->gcstate = GCSsweep;
  g->gcstrkeep = 0;
  clearregcards(g);  /* the full mark covered the whole registry */
  sweep2old(L, &g->rootgc);  /* segment A, the main thread, segment B */
  sweep2old_strings(L, g);
  if ((u = g->tmudata) != NULL) {  /* marked black by atomic() (marktmu): all settled */
    do { u = u->gch.next; setage(u, G_OLD); lua_assert(isblack(u)); } while (u != g->tmudata);
  }
  g->tmuold = g->tmudata;
  g->survival = g->old1 = g->reallyold = g->rootgc;
  g->firstold1 = NULL;
  gen_setpartsB(g, g->mainthread->next);
  g->gckind = KGC_GENMINOR;
  g->genbase = g->totalbytes;
  g->genpromoted = 0;
  correctgraylists(g);
  checkSizes(L);
  g->gcstate = GCSpropagate;
  g->genyoung = g->totalbytes;
  g->estimate = g->totalbytes;
  g->gcdept = 0;
  gen_setthreshold(g);
  luai_gcstat_pause(g, 2, t0);
#if defined(RADIANT_LUA_GENCHECK)
  luaC_gencheck(L, 1);  /* stop-the-world sweep-to-old: everything must be old now */
#endif
}

/* 5.5 minor2inc: leave minor mode and continue as an incremental cycle from its sweep (it turns the old black objects
** white again; strings are whitened without being freed, see the design) */
static void minor2inc (lua_State *L, global_State *g, lu_byte kind) {
  g->gckind = kind;
  g->survival = g->old1 = g->reallyold = g->firstold1 = NULL;
  gen_setpartsB(g, NULL);
  g->tmuold = NULL;  /* major cycles walk all of tmudata */
  ring_merge(&g->tmudata, &g->tmuyoung);  /* one ring for 5.1's code (GCSfinalize drains it before the mark) */
  clearregcards(g);  /* incremental cycles use the normal barrier */
  g->gcstrkeep = 1;
  g->sweepstrgc = 0;
  g->sweepgc = &g->rootgc;
  g->gcstate = GCSsweepstring;
  g->estimate = g->totalbytes;
  g->gcdept = 0;
  g->GCthreshold = g->totalbytes;  /* continue in the next steps */
}

/*
** [perf] The runtime switch (the player's option; docs\lua_generational_gc.md "Player option"). Called at a safe point: the
** start of a GC step on the state's own thread (luaC_step, lua_gc STEP), never inside a cycle's own work.
**  - into gen mode (wanted, incremental, may enter): the cycle in progress - or the next one - runs as a major cycle of gen
**    mode; its atomic() ends in the incremental sweep-to-old, then minor mode. No stop-the-world mark (5.5's entergen).
**  - out of minor mode: 5.5 minor2inc into KGC_INC: the old objects are whitened by an incremental sweep (strings only
**    whitened), then a normal incremental cycle frees the old garbage. No stop-the-world sweep (5.4's enterinc).
**  - out of a major cycle of gen mode (KGC_GENMAJOR, before its atomic()): it just finishes as an incremental cycle.
**  - during a sweep-to-old: nothing yet (finishing it here would be a stop-the-world sweep of the heap); it ends in
**    minor mode by itself and the next step leaves from there.
*/
static void gen_applymode (lua_State *L, global_State *g) {
  if (gen_wanted(g)) {
    if (g->gckind == KGC_INC && gen_mayenter(g)) {
      g->gckind = KGC_GENMAJOR;
      luai_gcstat_switch(g, 1);
    }
  }
  else if (g->gckind != KGC_INC && !g->gcsweep2old) {
#if defined(RADIANT_LUA_GENCHECK)
    if (gen_brk() == 11)  /* checker self-test: minor mode left without minor2inc (old black objects never whitened) */
      g->gckind = KGC_INC;
    else
#endif
    if (g->gckind == KGC_GENMINOR)
      minor2inc(L, g, KGC_INC);
    else
      g->gckind = KGC_INC;  /* a major cycle in progress finishes as a plain incremental one */
    luai_gcstat_switch(g, 0);
  }
}

void luaC_genapply (lua_State *L) {
  gen_applymode(L, G(L));
}

/* one gen-mode step. idle: from the engine's idle loop (lua_gc STEP). Returns 1 when nothing is left to do now. */
static int gen_step (lua_State *L, global_State *g, int idle) {
  lu_mem young = g->totalbytes > g->genyoung ? g->totalbytes - g->genyoung : 0;
  if (tmupending(g)) {  /* pending finalizers first */
    if (idle)  /* idle time is free: 1 ms per engine STEP call, its loop calls again while some are pending */
      gen_finalize(L, g, 0, 1000);
    else  /* allocation step: 5.1's count per KB (time valve 4 ms against a pathological __gc) */
      gen_finalize(L, g, (GEN_FINSTEP / 1024) * gen_finpace(), 4000);
    if (!isgenminor(g))  /* a finalizer ran a full collection (collectgarbage('collect'); difftest [sepsweep] d): minor mode
                         ** was left for the major cycle luaC_fullgc set up, with its threshold; the next steps run it */
      return !tmupending(g);
  }
  if (young >= (idle ? gen_nursery() / 2 : 2 * gen_nursery()))
    youngcollection(L, g, idle);
  gen_setthreshold(g);
  return !tmupending(g);  /* the engine's idle loop keeps calling while finalizers are pending */
}

int luaC_genstep (lua_State *L) {
  global_State *g = G(L);
  int done;
  if (L->gchook) (*L->gchook)(L, 1);
  done = gen_step(L, g, 1);
  if (L->gchook) (*L->gchook)(L, 0);
  return done;
}
#endif


#if defined(RADIANT_LUA_GENCHECK)
/*
** [perf] The gen-mode checks (build_lua.cmd gendebug = the GCCHECK heap checker above + these; both restored from
** archive/gen-gc). After every young collection and sweep-to-old: the set of every live object (both segments, main
** thread, string table, tmudata and tmuyoung rings, open upvalues of every thread), then
**  - DANGLING: every reference held by a live object (and every root) points to a live object;
**  - OLD->YOUNG: a black, regular-old object (not touched, not a thread or open upvalue) only points to old objects
**    (strings excepted: they are never freed by young collections);
**  - after a young collection: no object is still "new", no old object is white, partition pointers are in list order.
** The end of every atomic() (incremental cycles and gen-mode major cycles alike) is the GCCHECK checker's luaC_inccheck
** (tri-color). Same set, counter and log as that checker; `fatal' ends the process (luai_gcabort) on any violation.
*/
static void gchk_report (const char *what, GCObject *from, GCObject *to) {
  if (chk_errors++ < 25)
    luai_genlog("GENCHECK %s: from %p (tt %d age %d marked %02x) to %p (tt %d age %d marked %02x)\n", what,
            (void *)from, from ? from->gch.tt : -1, from ? from->gch.gcage : -1, from ? from->gch.marked : 0,
            (void *)to, to ? to->gch.tt : -1, to ? to->gch.gcage : -1, to ? to->gch.marked : 0);
}
static void gchk_ref (GCSet *s, GCObject *from, GCObject *to, int strict) {
  if (to == NULL) return;
  if (!chk_has(s, to)) { gchk_report("DANGLING", from, NULL); return; }
  if (strict && to->gch.tt != LUA_TSTRING && !isold(to) &&
      !(to->gch.tt == LUA_TUPVAL && gco2uv(to)->v != &gco2uv(to)->u.value))  /* open upvalues: ages not tracked (above) */
    gchk_report("OLD->YOUNG", from, to);
}
static void gchk_val (GCSet *s, GCObject *from, const TValue *v, int strict) {
  if (iscollectable(v)) gchk_ref(s, from, gcvalue(v), strict);
}
static void gchk_obj (GCSet *s, global_State *g, GCObject *o) {
  int strict = (getage(o) == G_OLD && isblack(o) && o->gch.tt != LUA_TTHREAD &&
                !(o->gch.tt == LUA_TUPVAL && gco2uv(o)->v != &gco2uv(o)->u.value));
  int i;
  switch (o->gch.tt) {
    case LUA_TTABLE: {
      Table *h = gco2h(o);
      int isreg = ttistable(&g->l_registry) && h == hvalue(&g->l_registry);
      if (h->metatable) gchk_ref(s, o, obj2gco(h->metatable), strict);
      for (i = 0; i < h->sizearray; i++) {
        int st = strict;  /* registry slots in dirty cards may hold young values (they are marked through the card) */
        if (isreg && g->regcards && ((size_t)i >> REGCARD_SHIFT) < g->regncards && g->regcards[(size_t)i >> REGCARD_SHIFT]) st = 0;
        gchk_val(s, o, &h->array[i], st);
      }
      for (i = 0; i < sizenode(h); i++) {
        Node *n = gnode(h, i);
        int st = strict;  /* registry hash part while hash-dirty: marked through the flag, like a card */
        if (isreg && g->reghashdirty) st = 0;
        if (ttisnil(gval(n))) continue;  /* empty: the key may be dead (never read) */
        gchk_val(s, o, key2tval(n), st);
        gchk_val(s, o, gval(n), st);
      }
      break;
    }
    case LUA_TFUNCTION: {
      Closure *cl = gco2cl(o);
      gchk_ref(s, o, obj2gco(cl->c.env), strict);
      if (cl->c.isC) { for (i = 0; i < cl->c.nupvalues; i++) gchk_val(s, o, &cl->c.upvalue[i], strict); }
      else {
        if (cl->l.p) gchk_ref(s, o, obj2gco(cl->l.p), strict);
        for (i = 0; i < cl->l.nupvalues; i++) if (cl->l.upvals[i]) gchk_ref(s, o, obj2gco(cl->l.upvals[i]), strict);
      }
      break;
    }
    case LUA_TUSERDATA: {
      Udata *u = rawgco2u(o);
      if (u->uv.metatable) gchk_ref(s, o, obj2gco(u->uv.metatable), strict);
      if (u->uv.env) gchk_ref(s, o, obj2gco(u->uv.env), strict);
      break;
    }
    case LUA_TTHREAD: {
      lua_State *th = gco2th(o);
      StkId sv;
      gchk_val(s, o, gt(th), 0);
      if (th->stack) for (sv = th->stack; sv < th->top; sv++) gchk_val(s, o, sv, 0);
      break;
    }
    case LUA_TPROTO: {
      Proto *f = gco2p(o);
      if (f->source) gchk_ref(s, o, obj2gco(f->source), strict);
      for (i = 0; i < f->sizek; i++) gchk_val(s, o, &f->k[i], strict);
      for (i = 0; i < f->sizeupvalues; i++) if (f->upvalues[i]) gchk_ref(s, o, obj2gco(f->upvalues[i]), strict);
      for (i = 0; i < f->sizep; i++) if (f->p[i]) gchk_ref(s, o, obj2gco(f->p[i]), strict);
      for (i = 0; i < f->sizelocvars; i++) if (f->locvars[i].varname) gchk_ref(s, o, obj2gco(f->locvars[i].varname), strict);
      break;
    }
    case LUA_TUPVAL: {
      UpVal *uv = gco2uv(o);
      if (uv->v == &uv->u.value) gchk_val(s, o, uv->v, strict);  /* open ones: the value is in a checked stack */
      break;
    }
    default: break;
  }
}

/* position of each partition pointer in its segment must be in order: head <= survival <= old1 <= reallyold */
static void chk_ordern (GCObject *head, GCObject *end, GCObject **ptrs, int np, const char *seg) {
  GCObject *o; int st = 0;
  for (o = head; ; o = o->gch.next) {
    while (st < np && ptrs[st] == o) st++;
    if (o == end || o == NULL) break;
  }
  if (st < np) { luai_genlog("GENCHECK ORDER: segment %s partition pointer %d not found in order\n", seg, st); chk_errors++; }
}
static void chk_order (GCObject *head, GCObject *end, GCObject *p1, GCObject *p2, GCObject *p3, const char *seg) {
  GCObject *ptrs[3]; ptrs[0] = p1; ptrs[1] = p2; ptrs[2] = p3;
  chk_ordern(head, end, ptrs, 3, seg);
}

int luaC_gencheck (lua_State *L, int fatal) {
  global_State *g = G(L);
  GCSet s;
  GCObject *o;
  size_t n = 0, cap = 1;
  int i, younew = 0, oldwhite = 0, youngold = 0, badage = 0;
  GCObject *badageo = NULL;
  chk_errors = 0;
  for (o = g->rootgc; o; o = o->gch.next) {  /* count, for the set size */
    n++;
    if (o->gch.tt == LUA_TTHREAD) { GCObject *u; for (u = gco2th(o)->openupval; u; u = u->gch.next) n++; }
  }
  n += g->strt.nuse + 1024;
  if ((o = g->tmudata) != NULL) { do { o = o->gch.next; n++; } while (o != g->tmudata); }
  if ((o = g->tmuyoung) != NULL) { do { o = o->gch.next; n++; } while (o != g->tmuyoung); }
  while (cap < 2 * n) cap <<= 1;
  s.v = (GCObject **)calloc(cap, sizeof(GCObject *));
  s.mask = cap - 1;
  if (s.v == NULL) return -1;
  for (o = g->rootgc; o; o = o->gch.next) {
    chk_add(&s, o);
    if (o->gch.tt == LUA_TTHREAD) { GCObject *u; for (u = gco2th(o)->openupval; u; u = u->gch.next) chk_add(&s, u); }
  }
  for (i = 0; i < g->strt.size; i++) for (o = g->strt.hash[i]; o; o = o->gch.next) chk_add(&s, o);
  if ((o = g->tmudata) != NULL) { do { o = o->gch.next; chk_add(&s, o); } while (o != g->tmudata); }
  if ((o = g->tmuyoung) != NULL) { do { o = o->gch.next; chk_add(&s, o); } while (o != g->tmuyoung); }
  /* roots */
  gchk_val(&s, NULL, registry(L), 0);
  gchk_val(&s, NULL, gt(g->mainthread), 0);
  for (i = 0; i < NUM_TAGS; i++) if (g->mt[i]) gchk_ref(&s, NULL, obj2gco(g->mt[i]), 0);
  /* every object */
  {
  int pos = 0, seg = 0, region = 0;  /* region: 0 young (before survival), 1 survival, 2 old1, 3 old */
  for (o = g->rootgc; o; o = o->gch.next, pos++) {
    if (o == obj2gco(g->mainthread)) seg = 1;
    if (seg == 0) { if (o == g->survival) region = 1; if (o == g->old1) region = 2; if (o == g->reallyold) region = 3; }
    else if (o == g->mainthread->next) region = 0;
    if (seg == 1) { if (o == g->usurvival && region < 1) region = 1; if (o == g->uold1 && region < 2) region = 2; if (o == g->ureallyold && region < 3) region = 3; }
    gchk_obj(&s, g, o);
    if (getage(o) > G_TOUCHED2 &&  /* userdata stages: userdata only, below K */
        (o->gch.tt != LUA_TUSERDATA || getage(o) >= G_USURV2 + g->genudage - 2)) {
      if (!badage++) badageo = o;
    }
    if (g->gckind == KGC_GENMINOR && g->gcstate == GCSpropagate && getage(o) == G_NEW && !(fatal & 2) && younew < 6)
      luai_genlog("GENCHECK new object: %p tt %d marked %02x, list position %d, segment %c, region %d\n",
                  (void *)o, o->gch.tt, o->gch.marked, pos, seg ? 'B' : 'A', region);
    if (g->gckind == KGC_GENMINOR && g->gcstate == GCSpropagate) {
      if (getage(o) == G_NEW) younew++;
      if (isold(o) && iswhite(o) && !testbit(o->gch.marked, FIXEDBIT)) oldwhite++;
      if (region == 3 && !isold(o)) {  /* the really-old part is never swept by young collections */
        if (youngold++ < 6)
          luai_genlog("GENCHECK REGION: young object %p tt %d age %d marked %02x in the really-old part of segment %c\n",
                      (void *)o, o->gch.tt, getage(o), o->gch.marked, seg ? 'B' : 'A');
      }
    }
    if (o->gch.tt == LUA_TTHREAD) { GCObject *u; for (u = gco2th(o)->openupval; u; u = u->gch.next) gchk_obj(&s, g, u); }
  }
  }
  if ((o = g->tmudata) != NULL) { do { o = o->gch.next; gchk_obj(&s, g, o); } while (o != g->tmudata); }
  if ((o = g->tmuyoung) != NULL) { do { o = o->gch.next; gchk_obj(&s, g, o); } while (o != g->tmuyoung); }
  if (g->tmuyoung && g->gckind != KGC_GENMINOR) { luai_genlog("GENCHECK TMUYOUNG: not empty outside minor mode\n"); chk_errors++; }
  {  /* tmudata's settled prefix (head .. tmuold): only in minor mode, inside the ring, every element old and black, and
     ** the two rings' count matches tmucount */
    size_t cnt = 0;
    if ((o = g->tmuyoung) != NULL) { do { o = o->gch.next; cnt++; } while (o != g->tmuyoung); }
    int inprefix = g->tmuold != NULL, found = 0, bad = 0;
    if (g->tmuold && g->gckind != KGC_GENMINOR) { luai_genlog("GENCHECK TMUPREFIX: set outside minor mode\n"); chk_errors++; }
    if ((o = g->tmudata) != NULL) {
      do {
        o = o->gch.next;
        cnt++;
        if (inprefix) {
          if (!(getage(o) == G_OLD && isblack(o))) bad++;
          if (o == g->tmuold) { found = 1; inprefix = 0; }
        }
      } while (o != g->tmudata);
    }
    if (g->tmuold && !found) { luai_genlog("GENCHECK TMUPREFIX: tmuold %p not in tmudata\n", (void *)g->tmuold); chk_errors++; }
    if (bad) { luai_genlog("GENCHECK TMUPREFIX: %d settled udata not old+black\n", bad); chk_errors++; }
    if (cnt != g->tmucount) { luai_genlog("GENCHECK TMUCOUNT: ring %zu, counter %zu\n", cnt, g->tmucount); chk_errors++; }
  }
  if (younew && !(fatal & 2)) { luai_genlog("GENCHECK: %d objects still new after a young collection (check flags %d)\n", younew, fatal); chk_errors++; }
  if (oldwhite) { luai_genlog("GENCHECK: %d old objects are white\n", oldwhite); chk_errors++; }
  if (youngold) { luai_genlog("GENCHECK REGION: %d young objects in a really-old part\n", youngold); chk_errors++; }
  if (g->gckind == KGC_GENMINOR) {
    chk_order(g->rootgc, obj2gco(g->mainthread), g->survival, g->old1, g->reallyold, "A");
    {  /* segment B: survival, the older young regions (userdata age K > 2), old1, really old */
      GCObject *ptrs[GEN_UMAXK + 1]; int np = 0, k;
      ptrs[np++] = g->usurvival;
      for (k = 0; k < g->genudage - 2; k++) ptrs[np++] = g->ucohort[k];
      ptrs[np++] = g->uold1;
      ptrs[np++] = g->ureallyold;
      chk_ordern(g->mainthread->next, NULL, ptrs, np, "B");
    }
  }
  if (badage) { luai_genlog("GENCHECK AGE: %d objects with an invalid age (first %p)\n", badage, (void *)badageo); chk_errors++; }
  free(s.v);
  if (chk_errors && fatal) {
    luai_genlog("GENCHECK: %d violation(s) - aborting\n", chk_errors);
    fflush(stderr);
    luai_gcabort();
  }
  return chk_errors;
}
#elif defined(RADIANT_LUA_GENGC)
int luaC_gencheck (lua_State *L, int fatal) { (void)L; (void)fatal; return -1; }
#endif


static l_mem singlestep (lua_State *L) {
  global_State *g = G(L);
  /*lua_checkmemory(L);*/
  switch (g->gcstate) {
    case GCSpause: {
      markroot(L);  /* start a new collection */
      return 0;
    }
    case GCSpropagate: {
#if defined(RADIANT_LUA_GCPREFETCH) && defined(RADIANT_LUA_GENGC)
      if (snap_active(g)) {  /* [perf] gen major cycle: the udata-list snapshot advances with the mark... */
        if (g->gray) {
          l_mem w = propagatemark(g);
          snap_step(g, 32);
          return w;
        }
        snap_step(g, 4096);  /* ...and is finished before atomic() */
        return GCSWEEPMAX*GCSWEEPCOST;
      }
#endif
      if (g->gray)
        return propagatemark(g);
      else {  /* no more `gray' objects */
        unsigned long long t0 = luai_gcstat_now();  /* [perf] pause statistics */
        luai_gcstat_peak(g, g->totalbytes);  /* [perf] (the heap is about at its largest here) */
        atomic(L);  /* finish mark phase */
        luai_gcstat_pause(g, 0, t0);
#if defined(RADIANT_LUA_GCSTATS)
        g->gcstepacc.atomicticks += luai_gcstat_now() - t0;  /* [perf] GC step probe: not part of the propagate steps */
        g->gcstepprobe = (lu_byte)(luai_gcenv_int("RADIANT_LUA_GCSTEPPROBE", 0) > 0);  /* (the switch, once per cycle) */
#endif
        luaC_lifeatomic(g);  /* [perf] probe builds only: reachability of sampled objects */
#if defined(RADIANT_LUA_GENGC)
        if (g->gckind == KGC_GENMAJOR)  /* [perf] major cycle of gen mode: its sweep turns survivors old (incremental) */
          enter_sweep2old(L, g);
#endif
        return 0;
      }
    }
    case GCSsweepstring: {
      lu_mem old = g->totalbytes;
#if defined(RADIANT_LUA_GENGC)
      if (g->gcsweep2old) {  /* [perf] sweep-to-old: strings */
        sweep2old_strbucket(L, g, g->sweepstrgc++);
        if (g->sweepstrgc >= g->strt.size)
          g->gcstate = GCSsweep;
        return GCSWEEPCOST;
      }
      if (g->gcstrkeep) {  /* [perf] first sweep after minor mode: strings only turn white (an old string nothing re-marked
                           ** since a young collection flipped the white looks dead, but may still be referenced) */
        GCObject *s;
        for (s = g->strt.hash[g->sweepstrgc++]; s != NULL; s = s->gch.next)
          makewhite(g, s);
        if (g->sweepstrgc >= g->strt.size) {
          g->gcstate = GCSsweep;
          g->gcstrkeep = 0;
        }
        return GCSWEEPCOST;
      }
#endif
      sweepwholelist(L, &g->strt.hash[g->sweepstrgc++]);
      if (g->sweepstrgc >= g->strt.size)  /* nothing more to sweep? */
        g->gcstate = GCSsweep;  /* end sweep-string phase */
      lua_assert(old >= g->totalbytes);
      g->estimate -= old - g->totalbytes;
      return GCSWEEPCOST;
    }
    case GCSsweep: {
      lu_mem old = g->totalbytes;
#if defined(RADIANT_LUA_GENGC)
      if (g->gcsweep2old) {  /* [perf] sweep-to-old: objects; at the end, minor mode */
        g->sweepgc = sweep2old_step(L, g, g->sweepgc, GCSWEEPMAX);
        if (*g->sweepgc == NULL)
          finish_sweep2old(L, g);
        return GCSWEEPMAX*GCSWEEPCOST;
      }
#endif
#if defined(RADIANT_LUA_GCSEPSWEEP)
      if (g->gcsep && (g->gcsepsweep || ((GCSep *)g->gcsep)->collecting))  /* [perf] item 21 */
        g->sweepgc = sweeplist_sep(L, g->sweepgc, GCSWEEPMAX);
      else
#endif
      g->sweepgc = sweeplist(L, g->sweepgc, GCSWEEPMAX);
      if (*g->sweepgc == NULL) {  /* nothing more to sweep? */
#if defined(RADIANT_LUA_GCSEPSWEEP)
        sep_sweepend(g);  /* [perf] item 21 */
#endif
#if defined(RADIANT_LUA_GCCHECK)
        luaC_sweepcheck(L);  /* [perf] checker builds */
#endif
        checkSizes(L);
        g->gcstate = GCSfinalize;  /* end sweep phase */
      }
      lua_assert(old >= g->totalbytes);
      g->estimate -= old - g->totalbytes;
      return GCSWEEPMAX*GCSWEEPCOST;
    }
    case GCSfinalize: {
      if (g->tmudata || g->tmuyoung) {  /* ([perf] tmuyoung is merged into tmudata whenever minor mode is left) */
        GCTM(L);
        if (g->estimate > GCFINALIZECOST)
          g->estimate -= GCFINALIZECOST;
        return GCFINALIZECOST;
      }
      else {
        g->gcstate = GCSpause;  /* end collection */
        g->gcdept = 0;
        return 0;
      }
    }
    default: lua_assert(0); return 0;
  }
}


void luaC_step (lua_State *L) {
  global_State *g = G(L);
  l_mem lim = (GCSTEPSIZE/100) * g->gcstepmul;
  if (g->gcgate)  /* [Radiant] gate closed: no GC work (GCthreshold left as is) */
    return;
  if (L->gchook)  /* [Radiant] GC step begins */
    (*L->gchook)(L, 1);
#if defined(RADIANT_LUA_GENGC)
  gen_applymode(L, g);  /* [perf] the wanted mode (the player's choice / tests), at this safe point */
  if (isgenminor(g)) {  /* [perf] allocation trigger in gen mode: a young collection (backstop) */
    gen_step(L, g, 0);
    if (L->gchook) (*L->gchook)(L, 0);
    return;
  }
#endif
  if (lim == 0)
    lim = (MAX_LUMEM-1)/2;  /* no limit */
  g->gcdept += g->totalbytes - g->GCthreshold;
#if defined(RADIANT_LUA_GCSTATS)
  if (g->gcstepprobe) {  /* [perf] GC step probe: the same loop, timed by state (a clock read at entry, exit and each change) */
    unsigned long long st[LUAI_GCST_N] = { 0 }, s0 = luai_gcstat_now(), t;
    int ss = g->gcstate;
    g->gcstepacc.atomicticks = 0;
    g->gcstepin = 1;
    do {
      lim -= singlestep(L);
      if (g->gcstate != ss) {
        t = luai_gcstat_now();
        st[(unsigned)ss < LUAI_GCST_N ? ss : 0] += t - s0;
        s0 = t;
        ss = g->gcstate;
      }
      if (g->gcstate == GCSpause)
        break;
      if (isgenminor(g))
        break;
    } while (lim > 0);
    st[(unsigned)ss < LUAI_GCST_N ? ss : 0] += luai_gcstat_now() - s0;
    g->gcstepin = 0;
    luai_gcstat_step(g, g->gcstepidle, st, &g->gcstepacc);  /* (adds and clears the free counters) */
  }
  else
#endif
  do {
    lim -= singlestep(L);
    if (g->gcstate == GCSpause)
      break;
    if (isgenminor(g))  /* [perf] a gen-mode major cycle just went back to minor mode (atomic2gen set the threshold) */
      break;
  } while (lim > 0);
  if (isgenminor(g)) {
    /* nothing: gen-mode threshold already set */
  }
  else if (g->gcstate != GCSpause) {
    if (g->gcdept < GCSTEPSIZE)
      g->GCthreshold = g->totalbytes + GCSTEPSIZE;  /* - lim/g->gcstepmul;*/
    else {
      g->gcdept -= GCSTEPSIZE;
      g->GCthreshold = g->totalbytes;
    }
  }
  else {
    setthreshold(g);
  }
  if (L->gchook)  /* [Radiant] GC step ends (re-read: the hook may have changed) */
    (*L->gchook)(L, 0);
}


/* [perf] save_gc_lazy (stonehearth_expanded hook, docs\save_time.md section 5): set only around the full GC that Simulation::Save runs
** before writing the store. The collection then ends after the mark + atomic and the finalizers of every userdata found
** dead (the luabind __gc that release dm objects): exactly the objects the full collection would free die, and every
** finalizer runs, before luaC_fullgc returns. The last sweep, which only frees the dead objects' memory, is left to the
** incremental collector (the engine's idle GC steps). GC timing only. */
int luai_fullgc_lazy = 0;

void luaC_fullgc (lua_State *L) {
  global_State *g = G(L);
#if defined(RADIANT_LUA_GENGC)
#if defined(RADIANT_LUA_GCPREFETCH)
  snap_stop(g);  /* [perf] restarted cycle: no snapshot cursor survives it */
#endif
  if (g->gckind != KGC_INC) {  /* [perf] gen mode (5.5 fullgen): a full incremental-style cycle, then gen mode again */
    while (g->gcsweep2old)  /* finish a sweep-to-old first (it ends in minor mode) */
      singlestep(L);
    if (g->gckind == KGC_GENMINOR)
      minor2inc(L, g, KGC_INC);  /* sweep state, strings whitened only */
    else
      g->gckind = KGC_INC;  /* a major cycle in progress finishes as a plain one */
    luaC_fullgc(L);
    /* back to gen mode the way it is entered (gen_applymode): the next incremental cycle is a major cycle of gen mode and
    ** ends in the incremental sweep-to-old. (5.5 / the archive: entergen = a second stop-the-world full mark + a
    ** stop-the-world sweep-to-old of the whole heap here, on top of the full collection: the game's save runs one.) */
    if (gen_wanted(g))
      g->gckind = KGC_GENMAJOR;
    else
      luai_gcstat_switch(g, 0);
    return;
  }
#endif
  if (g->gcstate <= GCSpropagate) {
    /* reset sweep marks to sweep all elements (returning them to white) */
    g->sweepstrgc = 0;
    g->sweepgc = &g->rootgc;
    /* reset other collector lists */
    g->gray = NULL;
    g->grayagain = NULL;
    g->weak = NULL;
    g->gcwkon = 0;  /* [perf] GC 2a: the mark is abandoned (its filed tables are whitened by the sweep like the rest) */
    g->gcwkn = 0;
    g->gcwkall = 0;
    g->gcstate = GCSsweepstring;
  }
  lua_assert(g->gcstate != GCSpause && g->gcstate != GCSpropagate);
  /* finish any pending sweep phase */
  while (g->gcstate != GCSfinalize) {
    lua_assert(g->gcstate == GCSsweepstring || g->gcstate == GCSsweep);
    singlestep(L);
  }
  markroot(L);
  if (luai_fullgc_lazy && !isgenminor(g)) {
    while (g->gcstate != GCSsweepstring)  /* propagate + atomic (separates the dead userdata into tmudata) */
      singlestep(L);
    while (g->tmudata || g->tmuyoung)  /* the finalizers GCSfinalize would run after the sweep, in the same order */
      GCTM(L);
    setthreshold(g);
    return;  /* gcstate stays GCSsweepstring: the incremental collector sweeps, then finds tmudata empty */
  }
  while (g->gcstate != GCSpause) {
    singlestep(L);
  }
  setthreshold(g);
}


void luaC_barrierf (lua_State *L, GCObject *o, GCObject *v) {
  global_State *g = G(L);
  /* [perf] item 21: during a sepsweep sweep a dead userdata waiting to be separated can still be reached (through a weak
  ** key 5.1 kept) and stored; the sweep separates it all the same (5.1 had it black in tmudata) */
  lua_assert(isblack(o) && iswhite(v) && !isdead(g, o) &&
             (!isdead(g, v) || (g->gcsepsweep && v->gch.tt == LUA_TUSERDATA && !testbit(v->gch.marked, FINALIZEDBIT))));
  /* [perf] 5.1's check is too strict for userdata (seen by the checker build in classic mode too): a userdata waiting in
  ** tmudata stays black (marktmu) through GCSfinalize, and a finalizer or the mutator may give it a new metatable / env
  ** then; the else branch below handles it */
  lua_assert((g->gcstate != GCSfinalize && g->gcstate != GCSpause) || o->gch.tt == LUA_TUSERDATA);
  lua_assert(ttype(&o->gch) != LUA_TTABLE);
#if defined(RADIANT_LUA_GENGC)
  if (isgensem(g)) {  /* [perf] 5.5 luaC_barrier_ in generational mode */
    if (g->gcstate == GCSpropagate || g->gcsweep2old) {  /* between young collections, or during a sweep-to-old */
      reallymarkobject(g, v);
      if (isold(o) || g->gcsweep2old)  /* v cannot be old at once (it may point to young objects): old0, old next
                                       ** cycle. During a sweep-to-old an unswept black parent is about to be old. */
        setage(v, G_OLD0);
    }  /* inside a young collection's sweep: nothing; never whiten `o' (a gen sweep cannot tell white from dead) */
    return;
  }
#endif
  /* must keep invariant? */
  if (g->gcstate == GCSpropagate)
    reallymarkobject(g, v);  /* restore invariant */
  else  /* don't mind */
    makewhite(g, o);  /* mark as white just to avoid other barriers */
}


void luaC_barrierback (lua_State *L, Table *t) {
  global_State *g = G(L);
  GCObject *o = obj2gco(t);
  lua_assert(isblack(o) && !isdead(g, o));
  lua_assert(g->gcstate != GCSfinalize && g->gcstate != GCSpause);
#if defined(RADIANT_LUA_GENGC)
  if (isgensem(g)) {  /* [perf] 5.5 luaC_barrierback_ in generational mode (also during a sweep-to-old) */
#if defined(RADIANT_LUA_GENCHECK)
    static int brk = -1;  /* checker self-test: RADIANT_LUA_GENBREAK=1 disables this barrier, the checker must fire */
    if (brk < 0) brk = luai_gcenv_int("RADIANT_LUA_GENBREAK", 0);
    if (brk == 1) return;
#endif
    lua_assert(g->gcsweep2old || (isold(o) && getage(o) != G_TOUCHED1));
    black2gray(o);
    if (getage(o) != G_TOUCHED2) {  /* touched2 tables are still in `grayagain' */
      t->gclist = g->grayagain;
      g->grayagain = o;
    }
    setage(o, G_TOUCHED1);  /* re-traversed by the next young collection, and the one after */
    return;
  }
#endif
  if (wk_listed(g, t)) {  /* [perf] GC 2a: a black weak table (its gclist links g->weak): filed for atomic() */
    if (wk_brk() == 1) return;  /* checker self-test: not filed, stays black (verify must count it) */
    wk_push(g, t);
    return;
  }
  black2gray(o);  /* make table gray (again) */
  t->gclist = g->grayagain;
  g->grayagain = o;
}


void luaC_link (lua_State *L, GCObject *o, lu_byte tt) {
  global_State *g = G(L);
  o->gch.next = g->rootgc;
  g->rootgc = o;
  o->gch.marked = luaC_white(g);
  o->gch.gcage = G_NEW;  /* [perf] */
  o->gch.tt = tt;
  luaC_lifebirth(g, o, tt);  /* [perf] probe builds only */
}


void luaC_linkupval (lua_State *L, UpVal *uv) {
  global_State *g = G(L);
  GCObject *o = obj2gco(uv);
  o->gch.next = g->rootgc;  /* link upvalue into `rootgc' list */
  g->rootgc = o;
#if defined(RADIANT_LUA_GENGC)
  if (isgensem(g)) {  /* [perf] 5.5 luaF_closeupval: a marked upvalue turns black + barrier; never whitened */
    if (isgray(o)) {
      /* 5.1 keeps open upvalues in their thread's list, and an old thread's list is never swept: such an upvalue's age
      ** never advanced, yet old (untraversed) closures may hold it. Outside a sweep, a marked upvalue that closes
      ** becomes old at once (safe: at worst it waits for a major cycle); the barrier then marks its value as old0.
      ** Inside a young collection's sweep (closing the upvalues of a freed young thread) its age was advanced with the
      ** thread, as in 5.5, and is kept. */
      if (g->gcstate == GCSpropagate || g->gcsweep2old)
        setage(o, G_OLD);
      gray2black(o);
      luaC_barrier(L, uv, uv->v);
    }
    if (getage(o) == G_OLD1) {  /* an old1 object now heads the list: markold must start here */
      g->firstold1 = o;
      o1_push(g, o);  /* [perf] and it must be in the old1 list */
    }
    return;
  }
#endif
  if (isgray(o)) {
    if (g->gcstate == GCSpropagate) {
      gray2black(o);  /* closed upvalues need barrier */
      luaC_barrier(L, uv, uv->v);
    }
    else {  /* sweep phase: sweep it (turning it into white) */
      makewhite(g, o);
      lua_assert(g->gcstate != GCSfinalize && g->gcstate != GCSpause);
    }
  }
}

