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
#define isgenminor(g)	0
#define isgensem(g)	0


static void removeentry (Node *n) {
  lua_assert(ttisnil(gval(n)));
  if (iscollectable(gkey(n)))
    setttype(gkey(n), LUA_TDEADKEY);  /* dead key; remove it */
}


static void reallymarkobject (global_State *g, GCObject *o) {
  lua_assert(iswhite(o) && !isdead(g, o));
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



void luaC_genfree (global_State *g) {
  (void)g;
}

static void marktmu (global_State *g) {
  GCObject *u = g->tmudata;
#if defined(RADIANT_LUA_GCPREFETCH)
  GCPf *pf = (GCPf *)g->gcpf;
  size_t k = 0;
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


/* move `dead' udata that need finalization to list `tmudata' */
size_t luaC_separateudata (lua_State *L, int all) {
  global_State *g = G(L);
  size_t deadmem = 0;
  GCObject **p = &g->mainthread->next;
  GCObject *curr;
  GCObject *stop = NULL;  /* [perf] gen mode: a young collection only checks young udata (5.5 separatetobefnz) */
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
      *p = curr->gch.next;
      g->tmucount++;  /* [perf] */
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
  return deadmem;
}


static int traversetable (global_State *g, Table *h) {
  int i;
  int weakkey = 0;
  int weakvalue = 0;
  const TValue *mode;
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
      h->gclist = g->weak;  /* must be cleared after GC, ... */
      g->weak = obj2gco(h);  /* ... so put in the appropriate list */
    }
  }
  if (weakkey && weakvalue) {
    return 1;
  }
  if (!weakvalue) {
    i = h->sizearray;
    while (i--) {
      markvalue(g, &h->array[i]);
    }
  }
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
    }
  }
  return weakkey || weakvalue;
}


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
    for (i=0; i<cl->c.nupvalues; i++) {  /* mark its upvalues */
      markvalue(g, &cl->c.upvalue[i]);
    }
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

static l_mem propagatemark (global_State *g) {
  GCObject *o = g->gray;
  /* [perf] gen mode: touched2 tables wait in `grayagain' black on purpose (5.5 correctgraylist) and are traversed again */
  lua_assert(isgray(o) || (isgenminor(g) && getage(o) == G_TOUCHED2));
  gray2black(o);
  switch (o->gch.tt) {
    case LUA_TTABLE: {
      Table *h = gco2h(o);
      g->gray = h->gclist;
      if (traversetable(g, h))  /* table is weak? */
        black2gray(o);  /* keep it gray */
      return sizeof(Table) + sizeof(TValue) * h->sizearray +
                             sizeof(Node) * sizenode(h);
    }
    case LUA_TFUNCTION: {
      Closure *cl = gco2cl(o);
      g->gray = cl->c.gclist;
      traverseclosure(g, cl);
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
** The next function tells whether a key or value can be cleared from
** a weak table. Non-collectable objects are never removed from weak
** tables. Strings behave as `values', so are never removed too. for
** other objects: if really collected, cannot keep them; for userdata
** being finalized, keep them in keys, but not in values
*/
static int iscleared (const TValue *o, int iskey) {
  if (!iscollectable(o)) return 0;
  if (ttisstring(o)) {
    stringmark(rawtsvalue(o));  /* strings are `values', so are never weak */
    return 0;
  }
  return iswhite(gcvalue(o)) ||
    (ttisuserdata(o) && (!iskey && isfinalized(uvalue(o))));
}


/*
** clear collected entries from weaktables
*/
static void cleartable (GCObject *l) {
  while (l) {
    Table *h = gco2h(l);
    int i = h->sizearray;
    lua_assert(testbit(h->marked, VALUEWEAKBIT) ||
               testbit(h->marked, KEYWEAKBIT));
    if (testbit(h->marked, VALUEWEAKBIT)) {
      while (i--) {
        TValue *o = &h->array[i];
        if (iscleared(o, 0))  /* value was collected? */
          setnilvalue(o);  /* remove value */
      }
    }
    i = sizenode(h);
    while (i--) {
      Node *n = gnode(h, i);
      if (!ttisnil(gval(n)) &&  /* non-empty entry? */
          (iscleared(key2tval(n), 1) || iscleared(gval(n), 0))) {
        setnilvalue(gval(n));  /* remove value ... */
        removeentry(n);  /* remove entry from table */
      }
    }
    l = h->gclist;
  }
}


static void freeobj (lua_State *L, GCObject *o) {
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
  o = (*ring)->gch.next;  /* get first element */
  udata = rawgco2u(o);
  /* remove udata from its ring */
  if (o == *ring)  /* last element? */
    *ring = NULL;
  else
    (*ring)->gch.next = udata->uv.next;
  if (ring == &g->tmudata && (o == g->tmuold || g->tmudata == NULL))  /* [perf] the head was the last settled one */
    g->tmuold = NULL;
  g->tmucount--;  /* [perf] */
  {
    udata->uv.next = g->mainthread->next;  /* return it to `root' list */
    g->mainthread->next = o;
    luaC_pfnote(g, o);  /* [perf] it is at the head of the udata list now */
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

static void markroot (lua_State *L) {
  global_State *g = G(L);
  g->gray = NULL;
  g->grayagain = NULL;
  g->weak = NULL;
#if defined(RADIANT_LUA_REGCARDS)
  clearregcards(g);  /* [perf] a new mark: nothing traversed yet, no card can matter */
#endif
  markobject(g, g->mainthread);
  /* make global table be traversed before main stack */
  markvalue(g, gt(g->mainthread));
  markvalue(g, registry(L));
  markmt(g);
  g->gcstate = GCSpropagate;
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
  if (g->reghashdirty) {  /* the hash part: keys and values of non-empty entries */
    int i;
    for (i = 0; i < sizenode(h); i++) {
      Node *n = gnode(h, i);
      if (!ttisnil(gval(n))) {
        markvalue(g, key2tval(n));
        markvalue(g, gval(n));
      }
    }
    ys_reghash = 1;
    ys_regslots += (unsigned long long)sizenode(h);
  }
  if (g->regcards == NULL) return;
  for (c = regcards_next(g, 0); c < g->regncards; c = regcards_next(g, c + 1)) {
    {
      int i = (int)(c << REGCARD_SHIFT), e = i + (1 << REGCARD_SHIFT);
      if (e > h->sizearray) e = h->sizearray;
      if (e > i) ys_regslots += (unsigned long long)(e - i);
      for (; i < e; i++) {
        markvalue(g, &h->array[i]);
      }
    }
  }
  }
}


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

static void atomic (lua_State *L) {
  global_State *g = G(L);
  size_t udsize;  /* total size of userdata to be finalized */
  /* remark occasional upvalues of (maybe) dead threads */
  remarkupvals(g);
#if defined(RADIANT_LUA_REGCARDS)
  /* [perf] registry slots written since the registry was traversed: marked here instead of re-traversing all of it */
  markregcards(L, g);
  clearregcards(g);
#endif
  /* traverse objects cautch by write barrier and by 'remarkupvals' */
  propagateall(g);
  /* remark weak tables */
  g->gray = g->weak;
  g->weak = NULL;
  lua_assert(!iswhite(obj2gco(g->mainthread)));
  markobject(g, L);  /* mark running thread */
  markmt(g);  /* mark basic metatables (again) */
  propagateall(g);
  /* remark gray again */
  g->gray = g->grayagain;
  g->grayagain = NULL;
  propagateall(g);
  udsize = luaC_separateudata(L, 0);  /* separate userdata to be finalized */
  marktmu(g);  /* mark `preserved' userdata */
  udsize += propagateall(g);  /* remark, to propagate `preserveness' */
  cleartable(g->weak);  /* remove collected objects from weak tables */
  /* flip current white */
  g->currentwhite = cast_byte(otherwhite(g));
  g->sweepstrgc = 0;
  g->sweepgc = &g->rootgc;
  g->gcstate = GCSsweepstring;
  g->estimate = g->totalbytes - udsize;  /* first estimate */
}






static l_mem singlestep (lua_State *L) {
  global_State *g = G(L);
  /*lua_checkmemory(L);*/
  switch (g->gcstate) {
    case GCSpause: {
      markroot(L);  /* start a new collection */
      return 0;
    }
    case GCSpropagate: {
      if (g->gray)
        return propagatemark(g);
      else {  /* no more `gray' objects */
        unsigned long long t0 = luai_gcstat_now();  /* [perf] pause statistics */
        atomic(L);  /* finish mark phase */
        luai_gcstat_pause(g, 0, t0);
        luaC_lifeatomic(g);  /* [perf] probe builds only: reachability of sampled objects */
        return 0;
      }
    }
    case GCSsweepstring: {
      lu_mem old = g->totalbytes;
      sweepwholelist(L, &g->strt.hash[g->sweepstrgc++]);
      if (g->sweepstrgc >= g->strt.size)  /* nothing more to sweep? */
        g->gcstate = GCSsweep;  /* end sweep-string phase */
      lua_assert(old >= g->totalbytes);
      g->estimate -= old - g->totalbytes;
      return GCSWEEPCOST;
    }
    case GCSsweep: {
      lu_mem old = g->totalbytes;
      g->sweepgc = sweeplist(L, g->sweepgc, GCSWEEPMAX);
      if (*g->sweepgc == NULL) {  /* nothing more to sweep? */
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
  if (lim == 0)
    lim = (MAX_LUMEM-1)/2;  /* no limit */
  g->gcdept += g->totalbytes - g->GCthreshold;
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
  if (g->gcstate <= GCSpropagate) {
    /* reset sweep marks to sweep all elements (returning them to white) */
    g->sweepstrgc = 0;
    g->sweepgc = &g->rootgc;
    /* reset other collector lists */
    g->gray = NULL;
    g->grayagain = NULL;
    g->weak = NULL;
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
  lua_assert(isblack(o) && iswhite(v) && !isdead(g, v) && !isdead(g, o));
  lua_assert(g->gcstate != GCSfinalize && g->gcstate != GCSpause);
  lua_assert(ttype(&o->gch) != LUA_TTABLE);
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

