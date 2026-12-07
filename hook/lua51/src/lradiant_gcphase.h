/*
** [perf] item 21: one atomic() split into its phases (lgc.c -> lradiant_stats.c, export radiant_gcphases).
** Plain C types only: included by lgc.h and by lradiant_stats.c (which has no Lua headers).
*/
#ifndef lradiant_gcphase_h
#define lradiant_gcphase_h

#define LUAI_GCPH_N	10	/* phases, see LuaiGCPhaseRec.ph */

/* how an atomic() treated the userdata (LuaiGCPhaseRec.mode) */
#define LUAI_GCPH_OFF		0	/* classic: lua_gc_sepsweep off (or not built in) */
#define LUAI_GCPH_LAZY		1	/* classic: the save's lazy full GC (save_gc_lazy) needs the separation in atomic() */
#define LUAI_GCPH_NOPINS	2	/* classic: the pin set is not complete yet (first cycle, or an allocation failed) */
#define LUAI_GCPH_SEP		3	/* separate in the sweep */

typedef struct LuaiGCPhaseRec {
  unsigned long long ph[LUAI_GCPH_N];  /* QPC ticks: 0 remark (open upvalues + registry cards), 1 propagate, 2 weak
                                       ** tables again (+ running thread, basic metatables), 3 grayagain,
                                       ** 4 separateudata, 5 marktmu, 6 propagate after marktmu, 7 pins, 8 cleartable,
                                       ** 9 rest (flip, statistics) */
  unsigned long long total;            /* start of atomic() to its end */
  unsigned long long udwalked;         /* userdata visited by separateudata */
  unsigned long long sepatomic;        /* userdata separated for finalization in atomic() */
  unsigned long long weaktables, weakslots;  /* weak tables re-traversed, their array + hash slots */
  unsigned long long gathreads, gatables;    /* grayagain: threads, other objects (back-barriered tables) */
  unsigned long long cardslots;        /* registry slots re-marked through cards (+ the hash part when flagged) */
  unsigned long long pins, pinswhite;  /* pinned tables marked, those still white then */
  int mode;                            /* LUAI_GCPH_* */
} LuaiGCPhaseRec;

/*
** [perf] GC step probe (features.ini lua_gc_stepprobe -> RADIANT_LUA_GCSTEPPROBE, read at every atomic(); statistics
** only, export radiant_gcsteps): what the incremental steps between the atomic() pauses cost, by collector state and by
** caller, and how much of the sweep is the freeing of dead objects (the part a worker thread could take). Accumulated in
** global_State while a probed luaC_step runs, handed to lradiant_stats.c once per luaC_step.
*/
#define LUAI_GCST_N	5	/* states (lgc.h): 0 pause (markroot), 1 propagate (atomic() not included), 2 sweepstring,
				** 3 sweep, 4 finalize */
#define LUAI_GCST_TYPES	7	/* freed objects by type, tt - LUA_TSTRING: string table function userdata thread proto upval */

typedef struct LuaiGCStepAcc {
  unsigned long long freed[LUAI_GCST_TYPES];  /* objects freed inside probed steps */
  unsigned long long nfree;                   /* sampling counter */
  unsigned long long sampn, sampticks;        /* frees timed (1 in 16) and their QPC ticks */
  unsigned long long emptyn, emptyticks;      /* empty timer pairs (1 in 1024 frees): the timer's own cost, subtracted */
  unsigned long long atomicticks;             /* atomic() inside the current step (subtracted from propagate) */
} LuaiGCStepAcc;

#endif
