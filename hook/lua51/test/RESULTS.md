# Differential test: rebuilt lua-5.1.5.dll vs the game's original (2026-11-17)

`lua_difftest.exe <lua dll> <reference lua dir> [bench]` run against both dlls, outputs diffed line by line.

- 3,289 output lines, **0 differences**.
- [bytecode] 3,195 Lua files (vanilla, ACE, ~50 other mods, from the references folder) compile to byte-identical bytecode
  (combined FNV hash e103d7fef0dd2e50 in both).
- [behaviour] number formatting, string functions and patterns, pairs order (table internals and hashing), sort, error
  messages, coroutines including Coco's yield across a C call (lua_call): identical.
- [radiant] second allocator (called with L, ud shared), GC gate (op 8; STEP returns 5 while closed), per-thread GC hook
  (balanced begin/end), invalid op -1: identical.
- [bench] (not diffed) original 0.430 s, rebuild 0.422 s: same speed.

## Prefetch build (RADIANT_LUA_GCPREFETCH) vs the game's original (2026-11-17)
- Battery extended with a GC finalization-order test: 102,000 userdata with __gc, live/dead interleaved, 6 rounds of
  incremental steps plus a full collect; the exact finalizer order is hashed.
- 3,296 lines, **0 differences**: same bytecode, same behaviour, same finalization order (hash 1772449029).
- bench: original 0.410 s, prefetch build 0.400 s (small heap; the walk gain needs the game's ~1.7 M userdata).

## In game: first rebuild (no prefetch) - run 20261117_071550 (2026-11-17)
- Benchmark save plus a user play test: +50 spawned hearthlings, a new build, a fight on a moving golem, campaign nodes.
- 15 min: 0 asserts, 0 Lua errors, no crash. 17.09 ticks/s, 95.8 % busy, 163 Lua updates >= 100 ms. Not comparable with
  earlier runs (50 more hearthlings, and no GC prefetch: the binary hooks stay off on a rebuild, by design).
- NaN tripwire: 4.8 M transform writes, 0 server NaN. 7 client events, all the ore highlight's deliberate
  Point3(MAX_INT32 x3) "far away" parking (terrain_highlight_service.lua:114); the tripwire now ignores that idiom.

## GC pause counters (RADIANT_LUA_GCSTATS, always on) - 2026-11-17
- src\lradiant_stats.c times every atomic() per global_State; extra export `radiant_gcstats` (127 exports; the game
  imports by name, so an extra one is invisible). The hook logs them every 60 s as "Lua GC atomic() server, SOURCE BUILD".
- Difftest after adding them: 3,296 lines, **0 differences** (gcfin hash 1772449029); counters recorded 997 atomic() in
  the test (all < 1 ms, small heap).

## In game: prefetch source build - run 20261117_073526 (2026-11-17, hands-off benchmark, 105 hearthlings, 20 min)
| run | Lua | atomic() avg / max | ticks/s | Lua updates >= 100 ms | frames > 66 ms |
|---|---|---|---|---|---|
| 062634 | original + binary port (hook) | 35.9 / 72.1 ms | 19.15 | 24 | 1.5 % |
| 065116 | original + binary port (hook) | 38.7 / 79.0 ms | 19.06 | 29 | 1.7 % |
| 073526 | **source build, prefetch** | 38.9 / 92.7 ms | 18.94 | 30 | 1.9 % |

Same range as the binary port (stock: ~100 ms avg, 256 ms max). 0 asserts, 0 NaN events, no crash. 50-100 ms pauses: 57
(vs 24 / 53) - a slightly heavier tail, within what two port runs already differ by; watch it on the 200-hearthling save.

## Hook loader + /Brepro (2026-11-26, branch lua-hookload)
- `src\lradiant_hookload.c`: DllMain starts a thread that loads `<game>d\stonehearth_expanded\stonehearth_expanded.dll` (guards: the game exe
  next to the DLL, no ` --type=`, SHEXP_NO_HOOK / hook_off, the file exists, no hook loaded yet). Exports unchanged (131).
- Difftest after the change: 3,313 lines, **0 differences** for build\ and build_nopf\ (lua_difftest.exe is not the game exe,
  so the loader stays idle there).
- `/Brepro` + fresh PDBs: two builds of the same sources give the same DLL (SHA-256 cd1eaaa3341a0568...).

### In game (dev copy, game slot 11:10-11:32, plain CreateProcess, no injector; logs moved to runs\)
- The hook in `x64\stonehearth_expanded\` loaded by the Lua DLL in every start; Classic UI: the CEF renderer subprocess had no hook;
  `SHEXP_NO_HOOK=1`: no hook anywhere (crash reporter -> modules 14.0 s: the engine hashed everything itself); the dev
  injector with the new DLL and no `x64\stonehearth_expanded` hook still works (hook from hook\build, mh_early 154 ms).
- First runs (20261126_111035 .. 111843): mh_early hooks 92-171 ms after process start, but behind the pipeline / UI
  patches: the first folder hash came only 9-13 ms after them. The hook now installs the mod hash hooks first.
- After that (20261126_113039 / 113111 / 113143: 2 Modern, 1 Classic): hooks in 85-127 ms after process start, ~70 ms
  before the engine's "Initializing crash reporter" line and ~90 ms before the first folder hash; 0 misses, 0 REFUSED,
  init complete ~6 s, the UI up in ~30 s, crash reporter -> modules 0.33-0.35 s.

## Control Flow Guard (2026-11-27, branch uihost-hardening; coordinator: next-update hardening, not beta 3)
- `build_lua.cmd`: `/guard:cf` for the compiler and the linker; the build fails if dumpbin does not show "Control Flow
  Guard". The game exe has no CFG, so in the game the checks are the loader's no-op (an indirect call - a C function,
  the allocator - goes through `__guard_dispatch_icall_fptr` = `jmp rax`). Exports unchanged.
- Difftest vs the game's original DLL: 3,316 lines, **0 differences** - with the normal difftest exe and with a
  `/guard:cf` difftest exe (CFG enforced in that process: every indirect call of the DLL is checked; none stopped).
- A `/guard:cf` probe exe: a call through a pointer to `lua_gettop + 1` stops the process (0xC0000409) with this DLL;
  with the DLL before (no CFG) it just runs. So the checks are real where a process enforces CFG.
- Hook loader and hash gate with the CFG DLL: `hookload_test` 29/29 (normal and `/guard:cf` child exes), `hashgate_test`
  12/12 cases (normal and `/guard:cf`: the gate's calls to its trampolines and to the hook's detours are checked).
- bench (8 interleaved runs each, median; the machine ran a game benchmark at the time): before 0.414 s, CFG 0.416 s
  total (fib27 0.010 / 0.010, strings 0.103 / 0.102, sort 0.051 / 0.051, objects 0.164 / 0.168, hash 0.085 / 0.084):
  same speed within the noise.
- `/Brepro`: two builds give the same DLL (SHA-256 4d5beec9f78df2b8...).
- In game (2026-11-28, the dev copy's lua-5.1.5.dll = this DLL, main's hardened hook\build): one "on" run as the
  beta 3 verify's c4_ours_200_4x, run 20261128_015252: 16.22 t/s vs the release 16.12 / 16.22 (runs 20261127_134126 /
  20261127_021017), lua_update 26.42 ms/t (26.78 / 26.52), Lua updates >= 100 ms 178 (172 / 152), private 7.52 GB
  (7.41 / 7.49), 0 asserts; hook.log "Lua source build: GC pause counters found, built WITH the GC prefetch". Same as
  the release within run-to-run spread. hardening_ingame_check PASSED (docs\ui_host.md "Binary hardening").

## Item 21: "separate in the sweep" (lua_gc_sepsweep, design A) - offline (2026-12-03, branch gc-sepsweep)
- `run_matrix.ps1` (all DLLs from copies in `test\dll_*`): normal, nopf (switch 0), sep (=1), sepverify (=2), nopf_sep,
  check_off / check_sep (`build_lua.cmd sepcheck`: heap checker after every atomic() and sweep, the classic walk compared
  in every cycle, lua_assert on): 2,591 lines each, **0 differences** vs the original DLL, no checker line. Includes
  gcround, `gcfin 102000 2098912205 133 6`, `gcfinset ... 0`, t4 / t5 / t14 and the new [sepsweep] battery.
- sepverify: 1,098 sweeps compared with 5.1's walk, 0 mismatches, 0 unpinned, 0 anomalies (pins 308,590, white upper
  bound 68,387: per-object metatables / envs of t14 / t16 / sep_c / sep_g).
- [sepsweep] battery, one fresh state per chunk: a weak key kept / weak value cleared in every finalizer; b resurrection
  through a weak key after every single step; c per-object metatables / envs replaced every cycle (finalizer sees the
  latest); c2 a shared metatable's __gc toggled between steps (decided at atomic()); d finalizers that allocate or run a
  full collect, full collects mid-cycle; e lua_close at 7 points (4 inside a sweep with separations pending); f 112k
  userdata under weak-key and weak-value tables; g env chains a -> b -> c -> z separated together, in list order.
  Tables keyed by userdata are made big enough up front and nothing allocates inside a pairs() loop: their rehash
  points and an in-loop GC step depend on heap addresses (ASLR), which made b / c differ run to run on the original.
- Checker-build findings in 5.1 itself, relaxed in lgc.c / lobject.h: luaC_barrierf's "not in GCSfinalize" fails for a
  userdata waiting in tmudata (black) that gets a new metatable / env; with =1, checkliveness allows an old-white
  userdata that this sweep will separate (5.1 had it black).
- Self-tests `RADIANT_LUA_SEPBREAK` (each must FAIL): 1 separation counts toward the step -> 24 lines differ; 2 one pin
  skipped -> GCCHECK UNPINNED; 3 no cleartable key rule -> 44 lines differ; 4 no pin mode -> GCCHECK PINMODE (battery:
  sep_g chains 0); 5 sweep uses the current __gc -> GCCHECK ORDER (battery: sep_c2 differs).
- bench (3 runs): ours =0 0.355-0.366 s, =1 0.359-0.364 s, original 0.347-0.356 s.
- Other tests, switch 0 and 1 (DLL copies): fullgc_lazy_test, gcdue_test, fastref_test PASS on ours (their `mutate`
  controls FAIL; the original lacks the exports they test); lb_fin_test PASS on ours and the original. luarun suite
  (`tools\luarun\run_tests.ps1 -LuaDll ours,original`): 222 passed, 0 failed, 1 skipped (material_memory_test, no
  -MatEntries) with =1 and with =0.

## Exact VM fast paths (lua_fastpaths, 2026-12-03, branch lua-fastpaths-1-1; item 25 study section 4 (d))
`src\lradiant_fast.h/.c`: each path is one bit of a run-time mask (features.ini `lua_fastpaths`, export
`radiant_fastpaths_set`, or the environment variable RADIANT_LUA_FASTPATHS for tests), off by default; per-state hit
counters in the NEW export `radiant_fastpaths` (radiant_gcstats unchanged), logged by the hook every 60 s and in
summary.txt. The difftest switches all paths on (mask 7) unless RADIANT_LUA_FASTPATHS is set; its new `[fastpaths]`
battery (chunk "fastnext") prints the counters to stderr.

### 1. pairs / next (bit 1)
- OP_TFORLOOP runs luaB_next inline (luaH_next, no C call) when the iterator is the base library's `next` and the state
  a table; luaH_next answers findindex from the node it returned last (g->nextt / g->nexti) when that node still holds
  the key as a live key (proof in ltable.c: it is then the node the chain walk finds). Stock path whenever it could
  differ: call / return hooks, LUAI_MAXCCALLS, a full CallInfo array, < LUA_MINSTACK free stack, a key not in the table
  (the stock call raises "invalid key to 'next'"); luaC_checkGC at the same point as luaD_call's.
- Exactness: difftest 2,675 lines, **0 differences** vs the original DLL with mask 7 and mask 0 (references folder now
  2,418 files). New cases f1-f10: order for sizes 0..257 over string / number / negative / fractional / boolean / table /
  mixed keys with holes, deletes, dead keys, re-inserts and rehashes; assigning existing fields and nil-ing during the
  loop (8 modes x 3 GC paces); every error form; debug.setlocal on the control variable; call / return / line / count
  hooks incl. one set mid-loop; the C-stack limit; stack and CallInfo growth to the byte (f7a-e); finalization order with
  pairs-driven GC steps; yields in the loop; address-ordered keys. Mutants (each must change the output): no C-stack
  check (f6, f8), no stack check (f7a-d), no CallInfo check (f7e), no hook check (f5), no GC check (f8), hint accepts
  dead keys (f2), unchecked hint (f2-f8), bad key ends the loop (f2-f4), no nil fill (f3f): all caught; removing the
  `ci->savedpc` store is an equivalent mutant (the running frame's savedpc is always re-read from L->savedpc).
  RADIANT_LUA_FASTVERIFY build (every hint hit checked against the chain walk, abort on a difference): 7 x 3,000 rounds
  of random insert / delete / nil-during-pairs / rehash torture, no abort; deterministic-mode outputs identical off / on.
- Counters (difftest battery): 47,616 inline steps, 395 stock, 225 other iterators; hint 44,550 hits / 2,166 misses.
- ns per key (ljprobe, best of 3, off -> on): 200 string keys 21.1 -> 9.0, 200 array 13.9 -> 8.4-9.3, 200 number keys
  21.9 -> 9.7-10.1, 200 table keys 21.1 -> 9.2-9.6, mixed 18.8 -> 8.7-8.9, 20,000 keys 32.2 -> 12.4; pairs over a 5-key
  table incl. the pairs() call 131 -> 68 per loop; `next(t, k)` called from Lua 30.5 -> 24.4 (hint only). Off: same as
  a DLL without the change (findindex / nextfrom force-inlined so the stock caller keeps its code).

### 2. C-function calls (bit 2)
- `ldo.h luaD_ccallfast`: luaD_precall's C branch + luaD_poscall as one force-inlined piece, used inline by OP_CALL,
  by luaD_call (metamethods, lua_call, pcall) and by luaD_precall's own C branch (tail calls, coroutine bodies). Taken
  only where precall does exactly these statements: no call hook, a free CallInfo, > LUA_MINSTACK free slots (nothing can
  move the stack before the call). After the call everything is re-read from L (the function may move the stack /
  CallInfo array or set hooks); a return hook set by then goes through the stock luaD_poscall; n < 0 = yield as before.
- Exactness: difftest 2,699 lines, **0 differences** vs the original DLL with all paths on (the whole battery runs with
  them: 860,739 fast C calls, 28,499 stock) and off. New `[fastpaths]` chunk "fastcall" (C helpers cmulti / cgrow /
  cthread): results with nil fill / truncation / multret through OP_CALL, metamethods, lua_call, gsub, sort; error
  messages and positions (OP_CALL, OP_TAILCALL, metamethod, pcall, error levels), debug.getinfo / traceback; call,
  return, line and count hooks incl. hooks set and cleared inside C calls; stack / CallInfo growth before a C call to the
  byte (OP_CALL and luaD_call) and inside one (lua_checkstack 10..5000, a 5,000-deep Lua recursion under lua_call);
  LUAI_MAXCCALLS and LUAI_MAXCALLS limits; yields from Coco coroutines and from lua_newthread threads (PCRYIELD, the
  "yield across metamethod/C-call boundary" errors), C functions as coroutine bodies; GC pace and finalization order.
  f8 / c8 now carry the proxy ids in the userdata environment (a weak table keyed by the proxies hashed by address and
  made the GC pace differ between two runs of the original DLL). Mutants: no call-hook check, no return-hook check,
  no stack check, stale `func` after the call, no nil fill, no `ci->savedpc` save (crash), no GC check in luaD_call,
  no top adjust, yield taken as a return, stale `base`, `L->base` not set: all change the output; no CallInfo check
  writes past the array (crash). Removing the `L->savedpc` restore is equivalent (the C function leaves it unchanged).
- ns per call (ljprobe, off -> on): Lua -> C no args 10.2-10.9 -> 8.4, from a local 8.8 -> 6.5, 2 args 2 results
  14.4 -> 13.2-13.6, math.floor 13.4 -> 11.5, C `__index` + C method 36 -> 30.5, luabind `p:get_x()` 39-42 -> 34-35,
  luabind `p.x` (getter via lua_call) 41-44 -> 38-39.5: about 2 ns per C call. Off: same as without the change.

### 3. number -> string (bit 4)
- `lradiant_fast.c luai_fpint2str` in `lvm.c luaV_tostring` (tostring, `..`, table.concat, lua_tolstring, string library
  arguments): an integer n with |n| < 1e14 (and -0) is written as its digits (2-digit table) instead of
  sprintf("%.14g"); everything else (fractions, |n| >= 1e14, inf, nan) still goes to sprintf. Why it is the same: %.14g of
  an integer of at most 14 digits is style f with 13 - X decimals, no rounding, zeros and point removed (C99 7.19.6.1).
- Proof (`test\num2str_test.cpp <dll>`, the function compiled in from src, reference = the static UCRT sprintf the DLL
  links): A1 every integer in [-2^31, 2^31]; A2 +-2^17 around every +-10^k (k <= 15) and +-2^k (k <= 53); A3 1e9 random
  integers up to 2^53; A4 1e9 random 64-bit patterns (10,880 accepted and compared; every declined one checked to be a
  non-integer, |x| >= 1e14, inf or nan by floor()); A5 +-64 ulps around every +-10^k (k = -30..30) and +-2^k
  (k = -1074..1023), x.5 ties, +-0, +-inf, 8 NaN forms, DBL_MIN / TRUE_MIN / MAX, 1e7 subnormals: **6,342,624,658
  values, 5,223,698,867 compared, 0 differences** (150 s, 16 threads). Through the DLL (12 lua_States):
  40,000,001 values with the path on vs sprintf, 2,200,001 with it off (the DLL's sprintf = the harness's): 0. Mutants
  (sign of -0 from k < 0, range 1e15, no integer check, range including 1e14, two loop-bound slips) all FAIL; in the DLL
  difftest -0 / range / length mutants change n1 / n2 / n3. Integers below 1e14 also match the ORIGINAL DLL
  (ljprobe hash over [-1e6, 1e6] + 1e6 random up to 1e14 + -0 + 10^k edges: identical; all of A1..A5 in 4. below).
- Found on the way (not this change, the rebuild since 2026-11-17): exact decimal ties at the 15th significant digit
  printed differently from the original DLL - its static CRT rounds half away from zero, the UCRT of our build half to
  even: tostring(123456789012345) "1.2345678901235e+14" (original) vs "1.2345678901234e+14" (ours); 13,362 of 60,001
  values i * 2^-15 differ the same way (-0.91543579101563 vs ...562). Fixed in 4. below; the fast path never rounds.
- difftest 2,704 lines, **0 differences** vs the original DLL with mask 7, 4 and 0 (new chunk "fastnum": edges, 10^k / 2^k
  -+1, every way into luaV_tostring, a 248,004-value sweep with an in-state off / on A/B). Battery counters with mask 7:
  1,093,434 fast, 110,927 sprintf.
- ns per conversion (ljprobe, off -> on): tostring of new 6-7 digit integers 262-274 -> 108-112 (the rest is interning
  the new string), "entity_" .. i 320-333 -> 165-188, tostring(-i) of existing strings 202-209 -> 43, table.concat of
  100 integers 175-184 -> 20-21 per item; fractions and >= 1e14 unchanged (sprintf).

### 4. CRT ties (always on: a correctness fix, not a fast path)
- Cause: the original DLL (linker 14.0, built 2018) links the static UCRT of VS 2015: exact digits (string.format('%.20f',
  0.1) = "0.10000000000000000555", no 17-digit double rounding: 0.123456789012344997358 -> "0.12345678901234"), an exact
  decimal tie rounded half away from zero. The UCRT of today's SDK (since 10.0.19041) rounds a tie half to even, so every
  rebuild since 2026-11-17 printed ties differently: tostring(123456789012345) "1.2345678901234e+14" (original
  "...235e+14"), 12345678901234.5 -> "12345678901234" ("...235"), and string.format: '%.0f' 0.5 / 2.5 "0" / "2" ("1" /
  "3"), '%.2f' 1.125 "1.12" ("1.13"), '%.1e' 1.25 "1.2e+00" ("1.3e+00").
- Fix: build_lua.cmd links `legacy_stdio_float_rounding.obj` (the MSVC-supplied switch back to the old rule; a CRT
  initializer in this DLL's static CRT, nothing else changes). Covers every printf-family call of the DLL: lua_number2str
  ("%.14g": tostring, .., lua_tolstring, io.write) and string.format. The mask-4 fast path prints only integers below 1e14
  (no rounding) and is unchanged.
- Proof against the ORIGINAL DLL (`test\num2str_orig_test.cpp`: lua_pushnumber + lua_tolstring in both DLLs, 16
  threads). A double is a 15th-digit tie only as x = D * 10^k (D 15 digits, ending in 5): integers with 15, 16 or 17 digits
  (the 17-digit ones only below 2^55) or M / 2^j (M odd, M * 5^j with 15 digits, j = 1..21). Sets, each tie with both signs
  and +-1 / +-2 ulps: T1 10q+5, T2 100q+50, T3 1000q+500 (2^22-runs at 11 places + 1e8 random each: 1.46e9 values each),
  T3b the non-tie doubles above 2^55, T4 every M / 2^j for j = 9..21 + runs / random for j = 1..8 (4.6e9), T5 +-2^20
  doubles around +-m * 10^k (k = 14..17), T6 the nearest doubles to 1e8 random decimal ties D * 10^k (k = -44..2: where a
  17-digit first rounding would carry), then the num2str_test sweep A1..A5 again (same generators and seeds, 6.3e9):
  **16,609,322,694 values, 0 differences** (1,485 s, our DLL at mask 4); quick run at mask 0 (stock path for integers):
  122,667,430, 0. Mutants (formatters built in the test from exact digits, checked on 1,888,296 ties / near ties): M0 the
  right rule 0 differences; M1 half to even 222,638, M2 17 digits then 14 (pre-2015 CRT) 15,124, M3 half toward +inf
  222,155, M4 rule for integers only 124,258, M5 tie found in floating point 135,488: all caught. The DLL without
  the obj (fp3) differs on T1 at once. difftest chunk "crtties" (ct1..ct4: ties as values, one ulp off, string.format
  ties, a 264,045-value hash): 0 differences vs the original at mask 7 / 4 / 0; without the obj 3 lines differ.
- Also with the fix: run_matrix 2,708 lines, 0 differences (normal and nopf); num2str_test (built with the same obj) full
  PASSED again (6,342,624,658 values; B1 / B2 through the DLL 0); luarun suite (-Ace 22c) at mask 7 and 0: 112 passed,
  1 skipped (material_memory_test, no -MatEntries), 1 failed = the known ace_batch2_fixes_test PATCH 47 on 22c (the same
  two lines with the DLL before this change).

## Gen GC as a player option (2026-12-03, branch gen-gc-option-1-1, on gc-sepsweep) - offline
The archived generational collector back in the default DLL behind `radiant_gc_setmode` (docs\lua_generational_gc.md
"Player option (1.1)"). All DLLs from copies in `test\dll_*`; `run_matrix.ps1` now runs item 21's and the gen configs
together and ends in one line (`matrix: ALL OK`, run 2026-12-03 15:55-16:05 on gc-sepsweep; again 17:12-17:32 with main
ec1c18f merged: lua_fastpaths mask 7 in every config, the tie-rounding obj, cpcall_reuse / eq_fast; numbers below from
the first run, the second: 2,762 lines, same results, sepverify 9,133 sweeps 0 mismatches, flips 124-870 in and out).
- Incremental (diff must be 0): normal, nopf, nogen, sep, sepverify, nopf_sep, check_off, check_sep, gen_I and gen_Isep
  (gendebug, mode off: both checkers on every cycle): 2,591 lines each, **0 differences**, no checker line. sepverify
  1,101 sweeps verified, 0 mismatches.
- With the fast paths merged: their [fastpaths] GC-timing cases f8 / c8 / c8b count as timing in gen mode when the same
  number was finalized; [gentorture] runs right after the battery (before [fastpaths]) - behind the fast-path chunks,
  GENBREAK 7 was not caught.
- Hook tests on the merged DLL (copies): cpcall_reuse_test 13 checks PASS, 5 mutants fail (the mutant lapi.c is now
  compiled with the default build's GCSEPSWEEP / GENGC flags and linked with the tie-rounding obj); eq_fast_test PASS,
  13 mutants fail; lb_fin_test PASS; lua_gc_mode_test PASS. Gen forced: cpcall_reuse and lb_fin PASS; eq_fast 131 of 132 -
  its "F: finalizers ran > 100" needs a collection rate a 24 MB nursery does not reach in its small world (3 ran; nursery
  64 KB: 132 of 132; its stock-vs-fast GC trace comparison passes either way).
- Gen mode (forced, `RADIANT_LUA_GCMODE=gen`, gate 0 KB): A, B, D, F, K2, K8 (gendebug), R (release), FA / FB / FS / FR /
  FRS (the player's switch flipped every 64 / 512 KB, FS / FRS with sepsweep 1): **0 non-GC-timing differences**, no
  checker line, each state entered gen mode (flip configs 88-539 times in and out). GC-timing lines: gcround / gcfin, the
  [sepsweep] "(t)" lines, the step result while a cycle is open, and sep_b / sep_g when their gen invariants hold (made,
  finalized once, sums equal; GCTM finalizes the young first, so the order across cycles differs by design).
  Young pauses max 0.6-2.9 ms (gendebug, checker included), sweep-to-old steps max 0.18 ms.
- Self-tests (each must be caught): SEPBREAK 1-5; GENBREAK 1-7, 9, 10 at nursery 16 and 64 KB, 8 (incremental), 11
  (switch without minor2inc) at flip 64 / 512: **all caught**. genswitch_test.exe (the hook's call sequence: load gate,
  on / off / on, full collect, small state): release and gendebug PASS, nogen and the original SKIP, mutants 11 / 12 / 13
  FAIL as required.
- Found and fixed on the way: (1) a finalizer running `collectgarbage('collect')` inside a young collection's finalizer
  loop ([sepsweep] chunk d) left minor mode mid-loop -> lua_assert in youngcollection (gendebug); gen_finalize / gen_step
  now stop there. (2) The difftest's minor-mode phases t13 / t15 / t16 assumed a full collection ends in minor mode; since
  luaC_fullgc in gen mode now continues through a major cycle they add `collectgarbage('step', 1000000)` - without it
  self-tests 3 and 7 at nursery 16 ran in a major cycle and were not caught.
- Other tests on DLL copies, gen off and gen forced: fastref_test, fullgc_lazy_test, gcdue_test PASS (gcdue gen off
  only: it tests the incremental debt), the fastref / fullgc_lazy `mutate` controls FAIL (on the final DLL).
- Micro-benchmark (scratchpad gcbench.lua: 200 MB old heap + table / closure churn, 9 rounds interleaved, machine shared
  with two other test runs): medians ours (gen compiled in, off) 2.49 / 2.45 s (two columns, same DLL), nogen 2.44 s,
  original 2.55 s: no difference above the noise (same-DLL spread 1.7 %). Gen forced: 2.35 s median, heap 143 vs 205 MB at
  the end (5 rounds).
