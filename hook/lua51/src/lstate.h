/*
** $Id: lstate.h,v 2.24.1.2 2008/01/03 15:20:39 roberto Exp $
** Global State
** See Copyright Notice in lua.h
*/

#ifndef lstate_h
#define lstate_h

#include "lua.h"

#include "lobject.h"
#include "ltm.h"
#include "lzio.h"
#include "lradiant_gcphase.h"  /* [perf] LuaiGCStepAcc (plain C types) */
#ifndef COCO_DISABLE
#include "lcoco.h"
#endif



struct lua_longjmp;  /* defined in ldo.c */


/* table of globals */
#define gt(L)	(&L->l_gt)

/* registry */
#define registry(L)	(&G(L)->l_registry)


/* extra stack space to handle TM calls and some other extras */
#define EXTRA_STACK   5


#define BASIC_CI_SIZE           8

#define BASIC_STACK_SIZE        (2*LUA_MINSTACK)



typedef struct stringtable {
  GCObject **hash;
  lu_int32 nuse;  /* number of elements */
  int size;
} stringtable;


/*
** informations about a call
*/
typedef struct CallInfo {
  StkId base;  /* base for this function */
  StkId func;  /* function index in the stack */
  StkId	top;  /* top for this function */
  const Instruction *savedpc;
  int nresults;  /* expected number of results from this function */
  int tailcalls;  /* number of tail calls lost under this entry */
} CallInfo;



#define curr_func(L)	(clvalue(L->ci->func))
#define ci_func(ci)	(clvalue((ci)->func))
#define f_isLua(ci)	(!ci_func(ci)->c.isC)
#define isLua(ci)	(ttisfunction((ci)->func) && f_isLua(ci))


/*
** `global state', shared by all threads of this state
*/
typedef struct global_State {
  stringtable strt;  /* hash table for strings */
  lua_Alloc frealloc;  /* function to reallocate memory */
  lua_Alloc2 frealloc2;  /* [Radiant] second allocator (+0x18), preferred when set */
  void *ud;         /* auxiliary data to `frealloc' and `frealloc2' (+0x20) */
  lu_byte currentwhite;
  lu_byte gcgate;   /* [Radiant] GC gate (+0x29): non-zero = luaC_step does nothing */
  lu_byte gcstate;  /* state of garbage collector */
  int sweepstrgc;  /* position of sweep in `strt' */
  GCObject *rootgc;  /* list of all collectable objects */
  GCObject **sweepgc;  /* position of sweep in `rootgc' */
  GCObject *gray;  /* list of gray objects */
  GCObject *grayagain;  /* list of objects to be traversed atomically */
  GCObject *weak;  /* list of weak tables (to be cleared) */
  GCObject *tmudata;  /* last element of list of userdata to be GC */
  Mbuffer buff;  /* temporary buffer for string concatentation */
  lu_mem GCthreshold;
  lu_mem totalbytes;  /* number of bytes currently allocated */
  lu_mem estimate;  /* an estimate of number of bytes actually in use */
  lu_mem gcdept;  /* how much GC is `behind schedule' */
  int gcpause;  /* size of pause between successive GCs */
  int gcstepmul;  /* GC `granularity' */
  lua_CFunction panic;  /* to be called in unprotected errors */
  TValue l_registry;
  struct lua_State *mainthread;
  UpVal uvhead;  /* head of double-linked list of all open upvalues */
  struct Table *mt[NUM_TAGS];  /* metatables for basic types */
  TString *tmname[TM_N];  /* array with tag-method names */
  void *gcpf;  /* [perf] GC prefetch hint arrays (lgc.c), malloc'd outside Lua's accounting; NULL until first use */
  void *gclife;  /* [perf] lifetime probe slot (RADIANT_LUA_GCLIFE builds only; lradiant_stats.c) */
  struct RadiantFastSlot *fpstat;  /* [perf] fast-path counters (lradiant_fast.c); set by lua_newstate, never NULL */
  struct Table *nextt;  /* [perf] luaH_next's last key (ltable.c, LUAI_FP_NEXT): the table and the hash node it */
  int nexti;            /* returned last - a hint only, checked against the node's key before use */
  /* [perf] generational mode (lgc.c; docs\lua_generational_gc.md). gckind KGC_INC = the original collector. */
  lu_byte gckind;     /* KGC_INC / KGC_GENMINOR / KGC_GENMAJOR */
  lu_byte gcwantgen;  /* RADIANT_LUA_GCMODE=gen at creation: switch to gen mode once the heap is big enough */
  lu_byte gcstrkeep;  /* sweep of a major cycle entered from minor mode: strings are whitened, not freed */
  lu_byte gcsweep2old;  /* incremental sweep-to-old in progress (major -> minor switch, lgc.c) */
  lu_byte g2o_bstarted; /* ... the sweep has passed the start of the userdata segment */
  GCObject *g2o_ahead, *g2o_bhead;    /* list heads when it began: objects in front of them are new, never swept */
  GCObject *g2o_firstA, *g2o_firstB;  /* first object made old in each segment (the young/old boundary afterwards) */
  GCObject *survival, *old1, *reallyold, *firstold1;  /* partitions of segment A (rootgc .. main thread) */
  GCObject *usurvival, *uold1, *ureallyold;           /* partitions of segment B (userdata after the main thread) */
  lu_mem genbase;      /* bytes alive after the last major collection (5.5 GCmajorminor) */
  lu_mem genpromoted;  /* bytes that became old since then (5.5 GCmarked in minor mode) */
  lu_mem genyoung;     /* totalbytes right after the last young collection */
  lu_byte *regcards;   /* registry card table (gen mode): one byte per REGCARD slots of its array part, malloc'd */
  size_t regncards;    /* allocated cards */
  size_t regdirty;     /* cards currently dirty (any state), for statistics */
  lu_byte reghashdirty;  /* registry hash part written this cycle (1) / last cycle (2): re-marked like a card */
  GCObject *tmuold;    /* minor mode: last element of tmudata's settled prefix (old + black, nothing to do), NULL: none */
  size_t tmucount;     /* udata waiting in tmudata + tmuyoung (pacing, statistics) */
  unsigned long long fincount, finticks;  /* finalizers run in gen-mode slices, ticks spent there (statistics) */
  GCObject *tmuyoung;  /* minor mode: ring (last element) of udata a young collection separated; finalized before
                       ** tmudata (a major cycle's backlog), merged into tmudata when a major cycle starts */
  void *tmubatch;      /* minor mode: this young collection's separated udata as an array (lgc.c TmuBatch), malloc'd */
  void *gcsnap;        /* gen major cycles: incremental snapshot of the udata list for atomic()'s prefetch (lgc.c) */
  unsigned long long regresizes;  /* registry resizes seen in minor mode (statistics) */
  /* [perf] userdata age K (RADIANT_LUA_GCUDATAAGE, 2 .. GEN_UMAXK; 2 = 5.5): young collections a userdata survives before
  ** it is old. Luabind objects that die after promotion are finalized only by the next major cycle, and their C++ side
  ** keeps working until then ("zombies", docs\lua_generational_gc.md); kept young, they are finalized by a young one. */
  lu_byte genudage;
  GCObject *ucohort[GEN_UMAXK - 2];  /* K > 2: start of the segment-B region that survived 2 .. K-1 young collections */
  void *old1vec;       /* minor mode: objects that became old1 since the last young collection (lgc.c Old1Vec), malloc'd */
  /* [perf] runtime switch (the player's choice, lgc.c luaC_genapply): the hook's gate epoch when this state was made
  ** (lgc.h luai_gcgen_epoch), and the test knob RADIANT_LUA_GCFLIP_KB (wanted mode flipped every N KB the heap moves) */
  unsigned int gcgenepoch;
  lu_byte gcflipwant;
  lu_mem gcflipbase;
  /* [perf] item 21, "separate in the sweep" (RADIANT_LUA_GCSEPSWEEP, lgc.c; features.ini lua_gc_sepsweep) */
  lu_byte gcsepsweep;  /* this cycle's atomic() left the dead finalizable userdata to the sweep (cleared at its end) */
  lu_byte gcpinmode;   /* atomic(): marking after 5.1's separation point (pins, leftovers): see reallymarkobject */
  void *gcsep;         /* pin sets, verify shadow, counters (lgc.c GCSep), malloc'd; NULL until the switch is seen on */
  /* [perf] GC step probe (lua_gc_stepprobe, statistics only; lradiant_gcphase.h) */
  lu_byte gcstepprobe;  /* RADIANT_LUA_GCSTEPPROBE > 0 (read at every atomic()) */
  lu_byte gcstepidle;   /* inside lua_gc(LUA_GCSTEP), the engine's idle-time loop (else: an allocation-driven step) */
  lu_byte gcstepin;     /* a probed luaC_step is running: freeobj counts and samples */
  LuaiGCStepAcc gcstepacc;
  /* [perf] GC 2a weak-table cards (features.ini lua_gc_weakcards -> RADIANT_LUA_GCWEAKCARDS, read at every markroot;
  ** lgc.c "weak-table cards"). Incremental cycles only; from markroot to the end of atomic(). */
  lu_byte gcwkon;       /* this mark keeps weak tables black after their traversal (0 = 5.1: gray, all re-traversed) */
  lu_byte gcwkverify;   /* =2: atomic() also re-traverses every clean weak table and counts what that marks (0 expected) */
  lu_byte gcwkall;      /* the dirty array could not grow: atomic() re-traverses every weak table (5.1's work) */
  struct Table **gcwkdirty;  /* weak tables written (white value / metatable) after their traversal; malloc'd, outside
                             ** Lua's accounting like regcards */
  int gcwkn, gcwkcap;
  /* [perf] GC 2c finalizer prefetch (features.ini lua_gc_finprefetch -> RADIANT_LUA_GCFINPF, read at every markroot;
  ** lgc.c GCTM): hints only, no decision depends on it */
  lu_byte gcfinpf;
} global_State;


/*
** `per thread' state
*/
struct lua_State {
  CommonHeader;
  lu_byte status;
  StkId top;  /* first free slot in the stack */
  StkId base;  /* base of current function */
  global_State *l_G;
  CallInfo *ci;  /* call info for current function */
  const Instruction *savedpc;  /* `savedpc' of current function */
  StkId stack_last;  /* last free slot in the stack */
  StkId stack;  /* stack base */
  CallInfo *end_ci;  /* points after end of ci array*/
  CallInfo *base_ci;  /* array of CallInfo's */
  int stacksize;
  int size_ci;  /* size of array `base_ci' */
  unsigned short nCcalls;  /* number of nested C calls */
  lu_byte hookmask;
  lu_byte allowhook;
  int basehookcount;
  int hookcount;
  lua_Hook hook;
  lua_GCHook gchook;  /* [Radiant] per-thread GC hook (+0x78), see lua_setGChook */
  TValue l_gt;  /* table of globals */
  TValue env;  /* temporary place for environments */
  GCObject *openupval;  /* list of open upvalues in this stack */
  GCObject *gclist;
  struct lua_longjmp *errorJmp;  /* current error recover point */
  ptrdiff_t errfunc;  /* current error handling function (stack index) */
};


#define G(L)	(L->l_G)


/*
** Union of all collectable objects
*/
union GCObject {
  GCheader gch;
  union TString ts;
  union Udata u;
  union Closure cl;
  struct Table h;
  struct Proto p;
  struct UpVal uv;
  struct lua_State th;  /* thread */
};


/* macros to convert a GCObject into a specific value */
#define rawgco2ts(o)	check_exp((o)->gch.tt == LUA_TSTRING, &((o)->ts))
#define gco2ts(o)	(&rawgco2ts(o)->tsv)
#define rawgco2u(o)	check_exp((o)->gch.tt == LUA_TUSERDATA, &((o)->u))
#define gco2u(o)	(&rawgco2u(o)->uv)
#define gco2cl(o)	check_exp((o)->gch.tt == LUA_TFUNCTION, &((o)->cl))
#define gco2h(o)	check_exp((o)->gch.tt == LUA_TTABLE, &((o)->h))
#define gco2p(o)	check_exp((o)->gch.tt == LUA_TPROTO, &((o)->p))
#define gco2uv(o)	check_exp((o)->gch.tt == LUA_TUPVAL, &((o)->uv))
#define ngcotouv(o) \
	check_exp((o) == NULL || (o)->gch.tt == LUA_TUPVAL, &((o)->uv))
#define gco2th(o)	check_exp((o)->gch.tt == LUA_TTHREAD, &((o)->th))

/* macro to convert any Lua object into a GCObject */
#define obj2gco(v)	(cast(GCObject *, (v)))


LUAI_FUNC lua_State *luaE_newthread (lua_State *L);
LUAI_FUNC void luaE_freethread (lua_State *L, lua_State *L1);

#endif

