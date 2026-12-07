/*
** [perf] GC pause statistics for the stonehearth_expanded hook (RADIANT_LUA_GCSTATS).
** Times every atomic() (the stop-the-world end of Lua 5.1's mark phase: the game's GC stalls) per global_State, so a
** source build can be measured the same way the hook measured the original dll (whose atomic() it wraps). Read-only for
** the reader: the hook calls radiant_gcstats() and reads the counters; nothing here changes what Lua does.
** Not part of the original dll's 126 exports; an extra export is invisible to the game.
*/

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdlib.h>

#define lradiant_stats_c

#include "lradiant_gcphase.h"

#define RGC_SLOTS 16

typedef struct RadiantGCSlot {
  const void *g;                 /* global_State (key); a closed state keeps its slot, marked closed */
  unsigned long tid;             /* thread that ran the latest atomic() */
  unsigned long closed;          /* lua_close ran for this state */
  unsigned long long n;          /* atomic() calls */
  unsigned long long ticks;      /* total QPC ticks inside atomic() */
  unsigned long long maxticks;   /* longest single atomic() */
  unsigned long long hist[8];    /* <1 <5 <20 <50 <100 <250 <500 >=500 ms */
  /* (version 2) per kind of pause: 0 atomic() of an incremental/major cycle, 1 young collection, 2 sweep-to-old
  ** (major -> minor), 3 entering gen mode; and gen-mode state */
  unsigned long long kn[4], kticks[4], kmax[4];
  unsigned long long khist[4][8];
  unsigned int gckind;           /* 0 incremental, 1 gen minor, 2 gen major cycle */
  unsigned int pad;
  unsigned long long totalbytes, genbase, genpromoted;
  /* (version 3) young-collection breakdown: ticks per phase (0 markold, 1 roots+propagate+weak+grayagain, 2 separate +
  ** marktmu, 3 sweep A, 4 sweep B, 5 rest), objects swept/freed, triggers (idle vs allocation backstop), and what got
  ** re-traversed (touched tables and their slots, threads, dirty registry cards, registry fully touched) */
  unsigned long long yph[6];
  unsigned long long yswept, yfreed, ytrig_idle, ytrig_alloc;
  unsigned long long ytouched, ytouchedslots, ythreads, ycards, yregtouched, yyoungbytes;
  /* (version 4) slot-precise registry barrier: young collections that re-marked the registry's hash part, and registry
  ** slots re-marked through cards + the hash flag (instead of a whole-registry re-traversal) */
  unsigned long long yreghash, yregslots;
  /* (version 4) finalizers in gen mode: udata waiting at the end of the latest young collection, the most seen there,
  ** finalizers run in gen-mode slices and the QPC ticks spent there */
  unsigned long long ytmupending, ytmumax, yfinalized, yfinticks;
  unsigned long long yregresizes;  /* registry resizes seen in minor mode */
  /* (version 5) the player's switch: the largest heap (totalbytes) seen at the start of a pause (atomic() of an
  ** incremental / major cycle, young collection), and how often this state entered / left gen mode */
  unsigned long long peakbytes, genenter, genleave;
} RadiantGCSlot;

typedef struct RadiantGCStats {
  unsigned int version;          /* 5 */
  unsigned int flags;            /* bit 0: built with RADIANT_LUA_GCPREFETCH, bit 1: RADIANT_LUA_GENGC */
  long long qpf;                 /* QueryPerformanceFrequency (0 until the first atomic()) */
  unsigned long long dropped;    /* atomic() calls not recorded (all slots taken) */
  RadiantGCSlot slot[RGC_SLOTS];
} RadiantGCStats;

#if defined(RADIANT_LUA_GCPREFETCH)
#define RGC_FLAG_PF 1u
#else
#define RGC_FLAG_PF 0u
#endif
#if defined(RADIANT_LUA_GENGC)
#define RGC_FLAG_GEN 2u
#else
#define RGC_FLAG_GEN 0u
#endif

static RadiantGCStats s_stats = { 5u, RGC_FLAG_PF | RGC_FLAG_GEN, 0, 0, {} };

extern "C" const RadiantGCStats *radiant_gcstats (void) {
  return &s_stats;
}

/* generational-mode switch: the live process environment (GetEnvironmentVariable, not the CRT's startup copy), so a
** value set in-process before the Lua state is created (by the stonehearth_expanded hook from features.ini) is seen. */
extern int luai_gcmode_wanted (void);
int luai_gcmode_wanted (void) {
  char v[16];
  DWORD n = GetEnvironmentVariableA("RADIANT_LUA_GCMODE", v, sizeof(v));
  return n > 0 && n < sizeof(v) && lstrcmpiA(v, "gen") == 0;
}


#if defined(RADIANT_LUA_GCCHECK)
#include <stdio.h>
#include <stdarg.h>
/* checker builds (build_lua.cmd sepcheck; restored from archive/gen-gc): messages to stderr and, in the game (no console),
** to the file named by RADIANT_LUA_GCCHECK_LOG */
extern "C" void luai_genlog (const char *fmt, ...);
void luai_genlog (const char *fmt, ...) {
  char path[MAX_PATH];
  va_list ap;
  va_start(ap, fmt);
  vfprintf(stderr, fmt, ap);
  va_end(ap);
  fflush(stderr);
  if (GetEnvironmentVariableA("RADIANT_LUA_GCCHECK_LOG", path, sizeof(path)) > 0) {
    FILE *f = NULL;
    if (fopen_s(&f, path, "a") == 0 && f) {
      va_start(ap, fmt);
      vfprintf(f, fmt, ap);
      va_end(ap);
      fclose(f);
    }
  }
}
/* failed check: exit code 3 without the error-report dialog (the test matrix runs unattended). RADIANT_LUA_GCCHECK_NOFATAL=1
** (self-tests only): report and go on, to see whether the difftest battery alone notices a broken rule */
extern "C" void luai_gcabort (void);
void luai_gcabort (void) {
  char nf[4];
  if (GetEnvironmentVariableA("RADIANT_LUA_GCCHECK_NOFATAL", nf, sizeof(nf)) > 0 && nf[0] == '1') return;
  fflush(stderr);
  _set_abort_behavior(0, _WRITE_ABORT_MSG | _CALL_REPORTFAULT);
  abort();
}
void luai_assertfail (const char *cond, const char *file, int line);
void luai_assertfail (const char *cond, const char *file, int line) {
  luai_genlog("LUA ASSERT FAILED: %s (%s:%d)\n", cond, file, line);
  luai_gcabort();
}
#endif

/* [perf] The player's choice "generational Lua GC" (Settings, System tab; hook lua_gc_mode.h). The stonehearth_expanded
** hook calls radiant_gc_setmode(1) while a game is in play (and again every 10 s while it runs) and radiant_gc_setmode(0)
** when the player turns it off. Every state applies it at its next GC step on its own thread (lgc.c luaC_genapply):
** into gen mode on the incremental cycle in progress (no stop-the-world mark), out of it through 5.5's minor2inc (an
** incremental sweep). setmode(1) also bumps the gate epoch: a state may enter only if the epoch moved since it was
** made, so a state created by a later load waits until that game runs. Tests use RADIANT_LUA_GCMODE=gen +
** RADIANT_LUA_GCGEN_MINKB instead. Returns the previous mode. */
static volatile LONG s_genmode = 0;
static volatile LONG s_genepoch = 0;
extern "C" int radiant_gc_setmode (int mode) {
  if (mode) InterlockedIncrement(&s_genepoch);  /* (before the mode: a reader that sees 1 finds the new epoch) */
  return (int)InterlockedExchange(&s_genmode, mode ? 1 : 0);
}
/* the archive's entry permission (2026-11-17): now the same as setmode */
extern "C" void radiant_gc_allowgen (int on) {
  radiant_gc_setmode(on);
}
extern int luai_gcgen_mode (void);
int luai_gcgen_mode (void) {
  return s_genmode != 0;
}
extern unsigned int luai_gcgen_epoch (void);
unsigned int luai_gcgen_epoch (void) {
  return (unsigned int)s_genepoch;
}

/* save_gc_lazy: the stonehearth_expanded hook sets this around the full GC of Simulation::Save (lgc.c luaC_fullgc). Returns the old value. */
extern int luai_fullgc_lazy;
extern "C" int radiant_fullgc_lazy (int on) {
  int o = luai_fullgc_lazy;
  luai_fullgc_lazy = on ? 1 : 0;
  return o;
}

/* fast_ref: luaL_ref / luaL_unref without the API round trips (lapi.c luaA_ref; same refs, same table). The stonehearth_expanded hook
** sets it once at start when the feature fast_ref is on. Returns the old value. */
extern int luai_fastref;
extern "C" int radiant_fastref (int on) {
  int o = luai_fastref;
  luai_fastref = on ? 1 : 0;
  return o;
}

/* integer tuning knob from the live process environment (gen-mode tests: nursery size, entry threshold) */
extern int luai_gcenv_int (const char *name, int dflt);
int luai_gcenv_int (const char *name, int dflt) {
  char v[32];
  DWORD n = GetEnvironmentVariableA(name, v, sizeof(v));
  if (n == 0 || n >= sizeof(v)) return dflt;
  return atoi(v);
}

/* internal (declared in lgc.h; C++ linkage like the rest of the core) */
extern unsigned long long luai_gcstat_now (void);
extern void luai_gcstat_atomic (const void *g, unsigned long long t0);
extern void luai_gcstat_kind (const void *g, int kind, unsigned long long t0, unsigned int gckind,
                              unsigned long long totalbytes, unsigned long long genbase, unsigned long long genpromoted);
extern void luai_gcstat_close (const void *g);
extern void luai_gcstat_phases (const void *g, const LuaiGCPhaseRec *r);
extern void luai_gcstat_sweepsep (const void *g, unsigned long long nsep, int verified, int mismatch,
                                  unsigned long long unpinned, unsigned long long anomalies);
extern void luai_gcstat_step (const void *g, int idle, const unsigned long long *st, LuaiGCStepAcc *acc);
extern void luai_gcstat_weak (const void *g, unsigned long long listed, unsigned long long retraversed, int all,
                              int verify, unsigned long long verified, unsigned long long missed);

unsigned long long luai_gcstat_now (void) {
  LARGE_INTEGER t;
  QueryPerformanceCounter(&t);
  return (unsigned long long)t.QuadPart;
}

extern unsigned long long luai_gcstat_ticks_us (void);
unsigned long long luai_gcstat_ticks_us (void) {
  static unsigned long long us = 0;
  if (us == 0) {
    LARGE_INTEGER f;
    QueryPerformanceFrequency(&f);
    us = (unsigned long long)f.QuadPart / 1000000u;
    if (us == 0) us = 1;
  }
  return us;
}

static RadiantGCSlot *slot_for (const void *g) {
  int i;
  for (i = 0; i < RGC_SLOTS; i++) {
    RadiantGCSlot *s = &s_stats.slot[i];
    if (s->g == g && !s->closed) return s;
    if (s->g == NULL) {  /* claim it (two states could race for one slot) */
      if (InterlockedCompareExchangePointer((PVOID volatile *)&s->g, (PVOID)g, NULL) == NULL) return s;
      if (s->g == g && !s->closed) return s;
    }
  }
  return NULL;
}

void luai_gcstat_atomic (const void *g, unsigned long long t0) {
  unsigned long long dt = luai_gcstat_now() - t0;
  RadiantGCSlot *s;
  double ms;
  int b;
  if (s_stats.qpf == 0) {
    LARGE_INTEGER f;
    QueryPerformanceFrequency(&f);
    s_stats.qpf = f.QuadPart;
  }
  s = slot_for(g);
  if (s == NULL) { s_stats.dropped++; return; }
  ms = (double)dt * 1000.0 / (double)s_stats.qpf;
  b = ms < 1 ? 0 : ms < 5 ? 1 : ms < 20 ? 2 : ms < 50 ? 3 : ms < 100 ? 4 : ms < 250 ? 5 : ms < 500 ? 6 : 7;
  s->tid = GetCurrentThreadId();
  s->n++;
  s->ticks += dt;
  if (dt > s->maxticks) s->maxticks = dt;
  s->hist[b]++;
}

/* one pause of a given kind (gen-mode builds); also records the gen state */
void luai_gcstat_kind (const void *g, int kind, unsigned long long t0, unsigned int gckind,
                       unsigned long long totalbytes, unsigned long long genbase, unsigned long long genpromoted) {
  unsigned long long dt = luai_gcstat_now() - t0;
  RadiantGCSlot *s;
  double ms;
  int b;
  if (kind < 0 || kind > 3) return;
  if (s_stats.qpf == 0) {
    LARGE_INTEGER f;
    QueryPerformanceFrequency(&f);
    s_stats.qpf = f.QuadPart;
  }
  s = slot_for(g);
  if (s == NULL) { s_stats.dropped++; return; }
  ms = (double)dt * 1000.0 / (double)s_stats.qpf;
  b = ms < 1 ? 0 : ms < 5 ? 1 : ms < 20 ? 2 : ms < 50 ? 3 : ms < 100 ? 4 : ms < 250 ? 5 : ms < 500 ? 6 : 7;
  s->tid = GetCurrentThreadId();
  s->kn[kind]++;
  s->kticks[kind] += dt;
  if (dt > s->kmax[kind]) s->kmax[kind] = dt;
  s->khist[kind][b]++;
  s->gckind = gckind;
  s->totalbytes = totalbytes;
  s->genbase = genbase;
  s->genpromoted = genpromoted;
}

/* young-collection breakdown (gen builds): `ph' = 6 phase tick counts; the rest as named */
extern void luai_gcstat_young (const void *g, const unsigned long long *ph, unsigned long long swept,
                               unsigned long long freed, int idle, unsigned long long touched,
                               unsigned long long touchedslots, unsigned long long threads, unsigned long long cards,
                               int regtouched, unsigned long long youngbytes);
void luai_gcstat_young (const void *g, const unsigned long long *ph, unsigned long long swept,
                        unsigned long long freed, int idle, unsigned long long touched,
                        unsigned long long touchedslots, unsigned long long threads, unsigned long long cards,
                        int regtouched, unsigned long long youngbytes) {
  RadiantGCSlot *s = slot_for(g);
  int i;
  if (s == NULL) return;
  for (i = 0; i < 6; i++) s->yph[i] += ph[i];
  s->yswept += swept;
  s->yfreed += freed;
  if (idle) s->ytrig_idle++; else s->ytrig_alloc++;
  s->ytouched += touched;
  s->ytouchedslots += touchedslots;
  s->ythreads += threads;
  s->ycards += cards;
  s->yregtouched += regtouched ? 1 : 0;
  s->yyoungbytes += youngbytes;
}

extern void luai_gcstat_youngreg (const void *g, int reghash, unsigned long long regslots,
                                  unsigned long long regresizes);
void luai_gcstat_youngreg (const void *g, int reghash, unsigned long long regslots,
                           unsigned long long regresizes) {
  RadiantGCSlot *s = slot_for(g);
  if (s == NULL) return;
  s->yreghash += reghash ? 1 : 0;
  s->yregslots += regslots;
  s->yregresizes = regresizes;
}

extern void luai_gcstat_fin (const void *g, unsigned long long pending, unsigned long long finalized,
                             unsigned long long finticks);
void luai_gcstat_fin (const void *g, unsigned long long pending, unsigned long long finalized,
                      unsigned long long finticks) {
  RadiantGCSlot *s = slot_for(g);
  if (s == NULL) return;
  s->ytmupending = pending;
  if (pending > s->ytmumax) s->ytmumax = pending;
  s->yfinalized = finalized;
  s->yfinticks = finticks;
}

extern void luai_gcstat_peak (const void *g, unsigned long long totalbytes);
void luai_gcstat_peak (const void *g, unsigned long long totalbytes) {
  RadiantGCSlot *s = slot_for(g);
  if (s == NULL) return;
  if (totalbytes > s->peakbytes) s->peakbytes = totalbytes;
}

extern void luai_gcstat_switch (const void *g, int togen);
void luai_gcstat_switch (const void *g, int togen) {
  RadiantGCSlot *s = slot_for(g);
  if (s == NULL) return;
  if (togen) s->genenter++; else s->genleave++;
}

/*
** [perf] item 21: atomic() split into its phases (export radiant_gcphases; a separate export, so RadiantGCStats did not
** grow for it - it went to version 5 for the gen switch, the hook reads every version). Per global_State, summed over every atomic(): QPC ticks per phase and
** what each phase worked on, plus the "separate in the sweep" mode (lua_gc_sepsweep) counters. Read-only for the reader.
*/
#define RGC_PH_N 10

typedef struct RadiantGCPhaseSlot {
  const void *g;                 /* global_State (key); a closed state keeps its slot, marked closed */
  unsigned long tid;             /* thread that ran the latest atomic() */
  unsigned long closed;          /* lua_close ran for this state */
  unsigned long long n;          /* atomic() calls recorded */
  unsigned long long ticks;      /* QPC ticks from the start of atomic() to its end (phase clock) */
  unsigned long long ph[RGC_PH_N];   /* ticks per phase: 0 remark (open upvalues + registry cards), 1 propagate, 2 weak
                                 ** tables again (+ running thread, basic metatables), 3 grayagain, 4 separateudata,
                                 ** 5 marktmu, 6 propagate after marktmu, 7 pins (sepsweep), 8 cleartable, 9 rest */
  unsigned long long phmax[RGC_PH_N];  /* longest single phase */
  unsigned long long udwalked;   /* userdata visited by separateudata (all of the list in a classic atomic) */
  unsigned long long sepatomic;  /* userdata separated for finalization inside atomic() */
  unsigned long long sepsweep;   /* ... by the sweep instead (sepsweep cycles) */
  unsigned long long weaktables, weakslots;   /* weak tables re-traversed in atomic() and their array + hash slots */
  unsigned long long gathreads, gatables;     /* grayagain: threads and back-barriered tables re-traversed */
  unsigned long long cardslots;  /* registry slots re-marked through cards (+ the hash part when flagged) */
  unsigned long long pins, pinswhite;  /* pinned metatables / envs marked at atomic(); those still white then */
  unsigned long long sepcycles;  /* atomic() calls that left the userdata to the sweep */
  unsigned long long fb_off, fb_lazy, fb_pins;  /* classic atomic(): switch off / save_gc_lazy full GC / pin set incomplete */
  unsigned long long verifycycles, verifymismatch;  /* lua_gc_sepsweep=2: sweeps compared with the classic walk, mismatches */
  unsigned long long verifyunpinned;   /* ... pending userdata whose metatable / env was not marked by the pins */
  unsigned long long anomalies;  /* sweep decisions made without the atomic() snapshot (should stay 0) */
} RadiantGCPhaseSlot;

typedef struct RadiantGCPhases {
  unsigned int version;          /* 1 */
  unsigned int flags;            /* bit 0: built with RADIANT_LUA_GCSEPSWEEP */
  long long qpf;                 /* QueryPerformanceFrequency (0 until the first atomic()) */
  unsigned long long dropped;    /* records not stored (all slots taken) */
  RadiantGCPhaseSlot slot[RGC_SLOTS];
} RadiantGCPhases;

#if defined(RADIANT_LUA_GCSEPSWEEP)
#define RGC_PHFLAG_SEP 1u
#else
#define RGC_PHFLAG_SEP 0u
#endif

static RadiantGCPhases s_phases = { 1u, RGC_PHFLAG_SEP, 0, 0, {} };

extern "C" const RadiantGCPhases *radiant_gcphases (void) {
  return &s_phases;
}

static RadiantGCPhaseSlot *phase_slot_for (const void *g) {
  int i;
  for (i = 0; i < RGC_SLOTS; i++) {
    RadiantGCPhaseSlot *s = &s_phases.slot[i];
    if (s->g == g && !s->closed) return s;
    if (s->g == NULL) {
      if (InterlockedCompareExchangePointer((PVOID volatile *)&s->g, (PVOID)g, NULL) == NULL) return s;
      if (s->g == g && !s->closed) return s;
    }
  }
  return NULL;
}

void luai_gcstat_phases (const void *g, const LuaiGCPhaseRec *r) {
  RadiantGCPhaseSlot *s;
  int i;
  if (s_phases.qpf == 0) {
    LARGE_INTEGER f;
    QueryPerformanceFrequency(&f);
    s_phases.qpf = f.QuadPart;
  }
  s = phase_slot_for(g);
  if (s == NULL) { s_phases.dropped++; return; }
  s->tid = GetCurrentThreadId();
  s->n++;
  s->ticks += r->total;
  for (i = 0; i < RGC_PH_N; i++) {
    s->ph[i] += r->ph[i];
    if (r->ph[i] > s->phmax[i]) s->phmax[i] = r->ph[i];
  }
  s->udwalked += r->udwalked;
  s->sepatomic += r->sepatomic;
  s->weaktables += r->weaktables;
  s->weakslots += r->weakslots;
  s->gathreads += r->gathreads;
  s->gatables += r->gatables;
  s->cardslots += r->cardslots;
  s->pins += r->pins;
  s->pinswhite += r->pinswhite;
  switch (r->mode) {
    case LUAI_GCPH_SEP: s->sepcycles++; break;
    case LUAI_GCPH_LAZY: s->fb_lazy++; break;
    case LUAI_GCPH_NOPINS: s->fb_pins++; break;
    default: s->fb_off++; break;
  }
}

void luai_gcstat_sweepsep (const void *g, unsigned long long nsep, int verified, int mismatch,
                           unsigned long long unpinned, unsigned long long anomalies) {
  RadiantGCPhaseSlot *s = phase_slot_for(g);
  if (s == NULL) { s_phases.dropped++; return; }
  s->sepsweep += nsep;
  if (verified) s->verifycycles++;
  if (mismatch) s->verifymismatch++;
  s->verifyunpinned += unpinned;
  s->anomalies += anomalies;
}

/*
** [perf] GC step probe (lua_gc_stepprobe; export radiant_gcsteps, version 1). Per global_State, summed over every probed
** luaC_step: the calls and QPC ticks by caller (0 an allocation-driven step inside Lua code, 1 the engine's idle-time loop,
** lua_gc STEP) and collector state (LUAI_GCST_N; propagate without atomic(), which is counted apart), and the objects the
** steps freed by type with a 1-in-16 timing sample of the frees (plus the timer's own cost, to subtract). Read-only for
** the reader; written only by the state's own thread.
*/
typedef struct RadiantGCStepSlot {
  const void *g;                 /* global_State (key); a closed state keeps its slot, marked closed */
  unsigned long tid;             /* thread that ran the latest step */
  unsigned long closed;          /* lua_close ran for this state */
  unsigned long long calls[2];   /* probed luaC_step calls: 0 allocation-driven, 1 idle loop */
  unsigned long long ticks[2][LUAI_GCST_N];  /* QPC ticks by caller and state */
  unsigned long long atomicticks[2];         /* atomic() inside those steps */
  unsigned long long freed[LUAI_GCST_TYPES]; /* objects freed inside the steps, by type (tt - LUA_TSTRING) */
  unsigned long long sampn, sampticks;       /* frees timed and their ticks */
  unsigned long long emptyn, emptyticks;     /* empty timer pairs and their ticks */
} RadiantGCStepSlot;

typedef struct RadiantGCSteps {
  unsigned int version;          /* 1 */
  unsigned int nstates;          /* LUAI_GCST_N */
  long long qpf;                 /* QueryPerformanceFrequency (0 until the first probed step) */
  unsigned long long dropped;    /* steps not recorded (all slots taken) */
  RadiantGCStepSlot slot[RGC_SLOTS];
} RadiantGCSteps;

static RadiantGCSteps s_steps = { 1u, LUAI_GCST_N, 0, 0, {} };

extern "C" const RadiantGCSteps *radiant_gcsteps (void) {
  return &s_steps;
}

static RadiantGCStepSlot *step_slot_for (const void *g) {
  int i;
  for (i = 0; i < RGC_SLOTS; i++) {
    RadiantGCStepSlot *s = &s_steps.slot[i];
    if (s->g == g && !s->closed) return s;
    if (s->g == NULL) {
      if (InterlockedCompareExchangePointer((PVOID volatile *)&s->g, (PVOID)g, NULL) == NULL) return s;
      if (s->g == g && !s->closed) return s;
    }
  }
  return NULL;
}

void luai_gcstat_step (const void *g, int idle, const unsigned long long *st, LuaiGCStepAcc *acc) {
  RadiantGCStepSlot *s;
  int i, c = idle ? 1 : 0;
  unsigned long long at = acc->atomicticks;
  if (s_steps.qpf == 0) {
    LARGE_INTEGER f;
    QueryPerformanceFrequency(&f);
    s_steps.qpf = f.QuadPart;
  }
  s = step_slot_for(g);
  if (s != NULL) {
    s->tid = GetCurrentThreadId();
    s->calls[c]++;
    for (i = 0; i < LUAI_GCST_N; i++) s->ticks[c][i] += st[i];
    if (at > st[1]) at = st[1];  /* (atomic() runs inside a propagate interval) */
    s->ticks[c][1] -= at;
    s->atomicticks[c] += at;
    for (i = 0; i < LUAI_GCST_TYPES; i++) s->freed[i] += acc->freed[i];
    s->sampn += acc->sampn; s->sampticks += acc->sampticks;
    s->emptyn += acc->emptyn; s->emptyticks += acc->emptyticks;
  }
  else s_steps.dropped++;
  for (i = 0; i < LUAI_GCST_TYPES; i++) acc->freed[i] = 0;
  acc->sampn = acc->sampticks = acc->emptyn = acc->emptyticks = 0;
  acc->atomicticks = 0;
}

/*
** [perf] GC 2a weak-table cards (lua_gc_weakcards; export radiant_gcweak, version 1). Per global_State, summed over every
** atomic() of a mark that ran with the cards: weak tables linked at cleartable, those traversed again (written since
** their first traversal), marks whose dirty array could not grow (every weak table traversed again, 5.1's work), and in
** verify mode (=2) the weak tables checked and those where 5.1's second traversal would have marked something (missed
** barrier: 0 expected). Read-only for the reader; written only by the state's own thread.
*/
typedef struct RadiantGCWeakSlot {
  const void *g;                 /* global_State (key); a closed state keeps its slot, marked closed */
  unsigned long tid;             /* thread that ran the latest atomic() */
  unsigned long closed;          /* lua_close ran for this state */
  unsigned long long cycles;     /* atomic() calls with weak-table cards */
  unsigned long long listed;     /* weak tables in g->weak at cleartable (5.1 traverses all of them again) */
  unsigned long long retraversed;  /* ... traversed again (filed by a barrier / lua_setmetatable) */
  unsigned long long allcycles;  /* marks where the dirty array could not grow */
  unsigned long long verifycycles, verified, missed;  /* verify mode */
} RadiantGCWeakSlot;

typedef struct RadiantGCWeak {
  unsigned int version;          /* 1 */
  unsigned int reserved;
  unsigned long long dropped;    /* records not stored (all slots taken) */
  RadiantGCWeakSlot slot[RGC_SLOTS];
} RadiantGCWeak;

static RadiantGCWeak s_weak = { 1u, 0u, 0, {} };

extern "C" const RadiantGCWeak *radiant_gcweak (void) {
  return &s_weak;
}

static RadiantGCWeakSlot *weak_slot_for (const void *g) {
  int i;
  for (i = 0; i < RGC_SLOTS; i++) {
    RadiantGCWeakSlot *s = &s_weak.slot[i];
    if (s->g == g && !s->closed) return s;
    if (s->g == NULL) {
      if (InterlockedCompareExchangePointer((PVOID volatile *)&s->g, (PVOID)g, NULL) == NULL) return s;
      if (s->g == g && !s->closed) return s;
    }
  }
  return NULL;
}

void luai_gcstat_weak (const void *g, unsigned long long listed, unsigned long long retraversed, int all,
                       int verify, unsigned long long verified, unsigned long long missed) {
  RadiantGCWeakSlot *s = weak_slot_for(g);
  if (s == NULL) { s_weak.dropped++; return; }
  s->tid = GetCurrentThreadId();
  s->cycles++;
  s->listed += listed;
  s->retraversed += retraversed;
  if (all) s->allcycles++;
  if (verify) { s->verifycycles++; s->verified += verified; s->missed += missed; }
}

void luai_gcstat_close (const void *g) {
  int i;
  for (i = 0; i < RGC_SLOTS; i++)
    if (s_stats.slot[i].g == g && !s_stats.slot[i].closed) s_stats.slot[i].closed = 1;
  for (i = 0; i < RGC_SLOTS; i++)
    if (s_phases.slot[i].g == g && !s_phases.slot[i].closed) s_phases.slot[i].closed = 1;
  for (i = 0; i < RGC_SLOTS; i++)
    if (s_steps.slot[i].g == g && !s_steps.slot[i].closed) s_steps.slot[i].closed = 1;
  for (i = 0; i < RGC_SLOTS; i++)
    if (s_weak.slot[i].g == g && !s_weak.slot[i].closed) s_weak.slot[i].closed = 1;
}


/*
** [perf] Object lifetime probe (RADIANT_LUA_GCLIFE; measurement builds only, never the default).
** Input for the generational-GC design: how many objects of each type are born per second, how many bytes are allocated,
** and how long objects live. Every object birth/death is counted; 1 in 64 objects (chosen by a hash of its address) gets
** its birth time recorded in a private open-addressing map, and its death adds its lifetime to a histogram. Nothing here
** feeds back into Lua: the map lives outside Lua's memory accounting, GC decisions are untouched.
*/
#if defined(RADIANT_LUA_GCLIFE)

#define LIFE_TYPES	8	/* string table closure udata thread proto upval other */
#define LIFE_BUCKETS	12	/* lifetime < 0.1 0.25 0.5 1 2 4 8 16 32 64 128 s, >= 128 s */
#define LIFE_MAPBITS	21	/* 2 M entries x 16 B = 32 MB per state */
#define LIFE_SHIFT	6	/* sample 1 in 64 */

typedef struct LifeEnt { const void *k; long long t; } LifeEnt;

typedef struct RadiantLifeSlot {
  const void *g;
  unsigned long tid;
  unsigned long closed;
  unsigned long long births[LIFE_TYPES], deaths[LIFE_TYPES];      /* every object */
  unsigned long long sbirths[LIFE_TYPES], sdeaths[LIFE_TYPES];    /* sampled objects */
  unsigned long long hist[LIFE_TYPES][LIFE_BUCKETS];              /* sampled deaths by lifetime */
  unsigned long long allocs, allocbytes, freebytes;              /* luaM_realloc_ traffic */
  unsigned long long mapfull, maplive;
  /* reachability at the end of each atomic() (version 2): a sampled object that is still white there is garbage. The
  ** age is taken at that moment. "first" = the object's first atomic() after its birth (ages 0 .. one GC cycle,
  ** unbiased survival curve); "all" = every atomic() it is seen at, until it is found dead. */
  unsigned long long first_alive[LIFE_TYPES][LIFE_BUCKETS], first_dead[LIFE_TYPES][LIFE_BUCKETS];
  unsigned long long all_alive[LIFE_TYPES][LIFE_BUCKETS], all_dead[LIFE_TYPES][LIFE_BUCKETS];
  unsigned long long atomics, scan_us;
  /* (version 3) "touched old tables" estimate for a generational mode with young collections every 0.5 s: per 0.5 s
  ** epoch, the distinct tables older than 1 s (= survived two young collections) that got a collectable value stored
  ** into them, and their size (array + hash slots: what a young collection would re-traverse). Table birth tick and last
  ** touched epoch live in Table's header padding (+12/+14, probe builds only). */
  unsigned long long tw_writes, tw_writes_old;         /* collectable stores into tables / into tables older than 1 s */
  unsigned long long tw_epochs, tw_tables, tw_slots;   /* closed epochs; sums over them */
  unsigned long long tw_max_tables, tw_max_slots;
  unsigned long long tw_hist[6];                       /* epochs by touched slots: <1k <10k <100k <1M <10M >=10M */
  unsigned long long tw_cur_epoch, tw_cur_tables, tw_cur_slots;
  /* (version 4) which tables: per-epoch first touches by table size (<64 <1k <16k <256k <4M >=4M slots), count and slots;
  ** and the 16 biggest touched tables seen, described (registry/globals, sizes, first string keys) while alive */
  unsigned long long tw_bn[6], tw_bslots[6];
  struct LifeTop { const void *t; unsigned long long slots, epochs; char desc[232]; } top[16];
  LifeEnt *map;                                                   /* internal */
} RadiantLifeSlot;

typedef struct RadiantLifeStats {
  unsigned int version;          /* 4 */
  unsigned int sample_shift;     /* LIFE_SHIFT */
  long long qpf;
  RadiantLifeSlot slot[RGC_SLOTS];
} RadiantLifeStats;

static RadiantLifeStats s_life = { 4u, LIFE_SHIFT, 0, {} };

extern void luai_life_describe (const void *g, const void *t, char *buf, size_t n);  /* lgc.c (probe builds) */

#define LIFE_TICK_MS	250	/* table birth / touch clock */
static unsigned short life_tick (void) { return (unsigned short)(GetTickCount64() / LIFE_TICK_MS); }

#define LIFE_SEEN	(1ll << 62)	/* in LifeEnt.t: seen by an atomic() scan already (QPC values stay far below) */

extern "C" const RadiantLifeStats *radiant_gclife (void) {
  return &s_life;
}

extern void luai_life_birth (void **ctx, const void *g, const void *o, int tt);
extern void luai_life_death (void **ctx, const void *g, const void *o, int tt);
extern void luai_life_alloc (void **ctx, const void *g, size_t osize, size_t nsize);
extern void luai_life_close (void **ctx, const void *g);
extern void luai_life_atomic (void **ctx, const void *g);

static RadiantLifeSlot *life_slot (void **ctx, const void *g) {
  int i;
  if (*ctx) return (RadiantLifeSlot *)*ctx;
  if (s_life.qpf == 0) { LARGE_INTEGER f; QueryPerformanceFrequency(&f); s_life.qpf = f.QuadPart; }
  for (i = 0; i < RGC_SLOTS; i++) {
    RadiantLifeSlot *s = &s_life.slot[i];
    if (s->g == NULL &&
        InterlockedCompareExchangePointer((PVOID volatile *)&s->g, (PVOID)g, NULL) == NULL) {
      s->tid = GetCurrentThreadId();
      *ctx = s;
      return s;
    }
  }
  return NULL;
}

static int life_type (int tt) {
  return (tt >= 4 && tt <= 10) ? tt - 4 : 7;  /* LUA_TSTRING..LUA_TUPVAL */
}

static size_t life_hash (const void *o) {
  return (size_t)(((unsigned long long)(size_t)o >> 3) * 0x9E3779B97F4A7C15ull);
}

static int life_sampled (const void *o) {
  return (life_hash(o) >> (64 - LIFE_SHIFT)) == 0;
}

void luai_life_birth (void **ctx, const void *g, const void *o, int tt) {
  RadiantLifeSlot *s = life_slot(ctx, g);
  size_t mask = ((size_t)1 << LIFE_MAPBITS) - 1, i;
  LARGE_INTEGER now;
  int t = life_type(tt);
  if (s == NULL) return;
  s->births[t]++;
  if (tt == 5) {  /* LUA_TTABLE: birth tick (8 bits, +13) and "never touched" (16 bits, +14) in the header padding
                  ** (gcage +10, flags +11, lsizenode +12, metatable +16) */
    ((unsigned char *)o)[13] = (unsigned char)life_tick();
    *(unsigned short *)((unsigned char *)o + 14) = 0xFFFF;
  }
  if (!life_sampled(o)) return;
  if (s->map == NULL) {
    s->map = (LifeEnt *)VirtualAlloc(NULL, sizeof(LifeEnt) << LIFE_MAPBITS, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (s->map == NULL) { s->mapfull++; return; }
  }
  if (s->maplive * 10 >= (unsigned long long)mask * 7) { s->mapfull++; return; }  /* keep load <= 70 % */
  QueryPerformanceCounter(&now);
  for (i = (life_hash(o) >> 20) & mask; ; i = (i + 1) & mask) {
    if (s->map[i].k == o) { s->map[i].t = now.QuadPart; break; }  /* address reused, old death unseen */
    if (s->map[i].k == NULL) { s->map[i].k = o; s->map[i].t = now.QuadPart; s->maplive++; break; }
  }
  s->sbirths[t]++;
}

void luai_life_death (void **ctx, const void *g, const void *o, int tt) {
  RadiantLifeSlot *s = life_slot(ctx, g);
  size_t mask = ((size_t)1 << LIFE_MAPBITS) - 1, i, j;
  LARGE_INTEGER now;
  double sec;
  int t = life_type(tt), b;
  if (s == NULL) return;
  s->deaths[t]++;
  if (s->map == NULL || !life_sampled(o)) return;
  for (i = (life_hash(o) >> 20) & mask; s->map[i].k != o; i = (i + 1) & mask)
    if (s->map[i].k == NULL) return;  /* born before the probe saw it */
  QueryPerformanceCounter(&now);
  sec = (double)(now.QuadPart - (s->map[i].t & ~LIFE_SEEN)) / (double)s_life.qpf;
  b = sec < 0.1 ? 0 : sec < 0.25 ? 1 : sec < 0.5 ? 2 : sec < 1 ? 3 : sec < 2 ? 4 : sec < 4 ? 5 : sec < 8 ? 6 :
      sec < 16 ? 7 : sec < 32 ? 8 : sec < 64 ? 9 : sec < 128 ? 10 : 11;
  s->hist[t][b]++;
  s->sdeaths[t]++;
  /* backward-shift deletion (linear probing) */
  for (j = i;;) {
    size_t home;
    s->map[i].k = NULL;
    for (;;) {
      j = (j + 1) & mask;
      if (s->map[j].k == NULL) { s->maplive--; return; }
      home = (life_hash(s->map[j].k) >> 20) & mask;
      if (i <= j ? (i < home && home <= j) : (i < home || home <= j)) continue;  /* stays */
      break;
    }
    s->map[i] = s->map[j];
    i = j;
  }
}

void luai_life_alloc (void **ctx, const void *g, size_t osize, size_t nsize) {
  RadiantLifeSlot *s = (RadiantLifeSlot *)*ctx;
  if (s == NULL && (s = life_slot(ctx, g)) == NULL) return;
  if (nsize > osize) { s->allocbytes += nsize - osize; if (osize == 0) s->allocs++; }
  else s->freebytes += osize - nsize;
}

/* Right after atomic(): reachable objects are non-white, garbage is white (Lua 5.1 header: next at +0, tt at +8, marked
** at +9; white bits 0-1, FIXEDBIT 5). Reads only the sampled objects' headers; changes nothing. */
void luai_life_atomic (void **ctx, const void *g) {
  RadiantLifeSlot *s = (RadiantLifeSlot *)*ctx;
  size_t n = (size_t)1 << LIFE_MAPBITS, i;
  LARGE_INTEGER t0, now;
  (void)g;
  if (s == NULL || s->map == NULL) return;
  QueryPerformanceCounter(&t0);
  now = t0;
  for (i = 0; i < n; i++) {
    LifeEnt *e = &s->map[i];
    const unsigned char *o = (const unsigned char *)e->k;
    double sec;
    int t, b, dead;
    if (o == NULL) continue;
    t = life_type(o[8]);
    /* garbage = still white; for userdata also FINALIZEDBIT (3): a dead udata with __gc was just moved to tmudata and
    ** re-marked by marktmu() (kept for its finalizer), and a live udata never has the bit */
    dead = ((o[9] & 3) != 0 || (o[8] == 7 && (o[9] & 8) != 0)) && (o[9] & 0x20) == 0;
    sec = (double)(now.QuadPart - (e->t & ~LIFE_SEEN)) / (double)s_life.qpf;
    b = sec < 0.1 ? 0 : sec < 0.25 ? 1 : sec < 0.5 ? 2 : sec < 1 ? 3 : sec < 2 ? 4 : sec < 4 ? 5 : sec < 8 ? 6 :
        sec < 16 ? 7 : sec < 32 ? 8 : sec < 64 ? 9 : sec < 128 ? 10 : 11;
    if (!(e->t & LIFE_SEEN)) {
      if (dead) s->first_dead[t][b]++; else s->first_alive[t][b]++;
      e->t |= LIFE_SEEN;
    }
    if (dead) s->all_dead[t][b]++; else s->all_alive[t][b]++;
  }
  QueryPerformanceCounter(&now);
  s->atomics++;
  s->scan_us += (unsigned long long)((now.QuadPart - t0.QuadPart) * 1000000 / s_life.qpf);
}

void luai_life_touch (void **ctx, const void *g, void *t, size_t slots) {
  RadiantLifeSlot *s = (RadiantLifeSlot *)*ctx;
  unsigned char birth = ((unsigned char *)t)[13];  /* 8-bit birth tick (wraps every 64 s: ages are taken mod 64 s) */
  unsigned short *touched = (unsigned short *)((unsigned char *)t + 14);  /* last touched epoch */
  unsigned short now = life_tick(), epoch = (unsigned short)(now / 2);
  if (s == NULL && (s = life_slot(ctx, g)) == NULL) return;
  s->tw_writes++;
  if ((unsigned char)((unsigned char)now - birth) < 4) return;  /* younger than 1 s: a young collection traverses it anyway */
  s->tw_writes_old++;
  if (epoch != (unsigned short)s->tw_cur_epoch) {  /* close the previous epoch */
    if (s->tw_cur_tables) {
      unsigned long long sl = s->tw_cur_slots;
      s->tw_epochs++;
      s->tw_tables += s->tw_cur_tables;
      s->tw_slots += sl;
      if (s->tw_cur_tables > s->tw_max_tables) s->tw_max_tables = s->tw_cur_tables;
      if (sl > s->tw_max_slots) s->tw_max_slots = sl;
      s->tw_hist[sl < 1000 ? 0 : sl < 10000 ? 1 : sl < 100000 ? 2 : sl < 1000000 ? 3 : sl < 10000000 ? 4 : 5]++;
    }
    s->tw_cur_epoch = epoch;
    s->tw_cur_tables = 0;
    s->tw_cur_slots = 0;
  }
  if (*touched != epoch) {  /* first touch of this table in this epoch */
    int b = slots < 64 ? 0 : slots < 1024 ? 1 : slots < 16384 ? 2 : slots < 262144 ? 3 : slots < 4194304 ? 4 : 5, k, mink = 0;
    *touched = epoch;
    s->tw_cur_tables++;
    s->tw_cur_slots += slots;
    s->tw_bn[b]++;
    s->tw_bslots[b] += slots;
    if (slots >= 1024) {  /* big table: keep the 16 biggest, described now (it is alive: it is being written) */
      for (k = 0; k < 16; k++) {
        if (s->top[k].t == t) { s->top[k].slots = slots; s->top[k].epochs++; return; }
        if (s->top[k].slots < s->top[mink].slots) mink = k;
      }
      if (slots > s->top[mink].slots) {
        s->top[mink].t = t;
        s->top[mink].slots = slots;
        s->top[mink].epochs = 1;
        luai_life_describe(g, t, s->top[mink].desc, sizeof(s->top[mink].desc));
      }
    }
  }
}

void luai_life_close (void **ctx, const void *g) {
  RadiantLifeSlot *s = (RadiantLifeSlot *)*ctx;
  (void)g;
  if (s == NULL) return;
  s->closed = 1;
  if (s->map) { VirtualFree(s->map, 0, MEM_RELEASE); s->map = NULL; }
  *ctx = NULL;
}

#else

extern "C" const void *radiant_gclife (void) {  /* not a probe build */
  return NULL;
}

#endif
