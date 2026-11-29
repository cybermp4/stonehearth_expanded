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
  injector with the new DLL and no `x64\stonehearth_expanded` hook still works (hook from native\build, mh_early 154 ms).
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
- In game (2026-11-28, the dev copy's lua-5.1.5.dll = this DLL, main's hardened native\build): one "on" run as the
  beta 3 verify's c4_ours_200_4x, run 20261128_015252: 16.22 t/s vs the release 16.12 / 16.22 (runs 20261127_134126 /
  20261127_021017), lua_update 26.42 ms/t (26.78 / 26.52), Lua updates >= 100 ms 178 (172 / 152), private 7.52 GB
  (7.41 / 7.49), 0 asserts; hook.log "Lua source build: GC pause counters found, built WITH the GC prefetch". Same as
  the release within run-to-run spread. hardening_ingame_check PASSED (docs\ui_host.md "Binary hardening").
