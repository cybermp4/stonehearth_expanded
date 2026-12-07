@echo off
rem Build hook\lua51\build\lua-5.1.5.dll: source rebuild of the game's Lua (Lua 5.1.5 + LuaCoco 1.1.9 + the Radiant
rem additions, see [Radiant] comments in src\). x64, static CRT (the original imports only KERNEL32), exports the
rem original's 126 names (lua51.def) plus our radiant_* statistics exports. RADIANT_LUA = the game's configuration (no
rem dynamic C-module loading).
rem   build_lua.cmd          -> build\       (prefetch on: the dev-copy Lua)
rem   build_lua.cmd nopf     -> build_nopf\  (prefetch off; tests only)
rem   build_lua.cmd life     -> build_life\  (prefetch on + object lifetime probe; measurement runs only)
rem   build_lua.cmd sepcheck -> build_sepcheck\ (+ heap checker, sepsweep comparison, lua_assert; tests only, slow)
rem   build_lua.cmd gendebug -> build_gendebug\ (+ the same checker and the gen-mode checks; tests only, slow)
rem   build_lua.cmd nogen    -> build_nogen\ (without the generational collector; speed reference for tests)
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul 2>nul || exit /b 1
set S=%~dp0src
rem /TP: compiled as C++ like the original (Lua errors are C++ exceptions, class lua_exception);
rem /EHs: C++ exceptions, and extern "C" functions (the API) may throw them.
rem RADIANT_LUA_GCSTATS: atomic() pause counters for the hook (lradiant_stats.c, export radiant_gcstats; always on).
rem RADIANT_LUA_FASTPATHS (luaconf.h, always on): exact VM fast paths - pairs/next, C calls, number -> string
rem   (lradiant_fast.c; each switched at run time, off by default: features.ini lua_fastpaths; exports radiant_fastpaths*).
rem RADIANT_LUA_GCPREFETCH: prefetch hints for atomic()'s userdata walks (lgc.c; same results). Pass "nopf" to leave it out.
rem RADIANT_LUA_GCLIFE: object births/deaths/lifetimes (export radiant_gclife; measurement runs only).
rem RADIANT_LUA_REGCARDS: registry card table also for the incremental collector (lgc.c; always on): atomic() re-marks
rem   only the registry slots written since the registry was traversed instead of re-traversing its ~2 M slots.
rem RADIANT_LUA_GCSEPSWEEP: item 21, "separate in the sweep" (lgc.c; always built, runtime switch RADIANT_LUA_GCSEPSWEEP =
rem   features.ini lua_gc_sepsweep, 0 = today's atomic(), the default).
rem /guard:cf (compiler + linker): Control Flow Guard, checked with dumpbin below. The game exe has no CFG, so in the game
rem   process the checks are the loader's no-op (an indirect call - a C function, the allocator - gets one extra jmp).
rem RADIANT_LUA_GENGC: the generational collector (docs\lua_generational_gc.md; always in, used only when switched on: the
rem   player's "Lua garbage collector" setting through the hook's radiant_gc_setmode, or RADIANT_LUA_GCMODE=gen for tests).
rem   Off, the collector is the incremental one, byte for byte (difftest). Pass "nogen" to leave it out.
rem RADIANT_LUA_GENCHECK: + heap consistency check after every young collection and lua_assert on (tests only, slow).
rem legacy_stdio_float_rounding.obj (always linked): printf-family rounding of an exact decimal tie half away from zero,
rem   as the original dll's static UCRT (VS 2015, linker 14.0) does; the UCRT since Windows SDK 10.0.19041 rounds it half
rem   to even. Without it tostring / .. / string.format of a tie differ from the original: tostring(123456789012345)
rem   "1.2345678901234e+14" instead of "1.2345678901235e+14", string.format('%%.0f', 2.5) "2" instead of "3"
rem   (test\num2str_orig_test.cpp, test\RESULTS.md). Digits are exact in both, only the tie rule differs.
set PF=/DRADIANT_LUA_GCPREFETCH /DRADIANT_LUA_GENGC
set OUTD=build
if /i "%~1"=="nopf" set PF=/DRADIANT_LUA_GENGC
if /i "%~1"=="nopf" set OUTD=build_nopf
if /i "%~1"=="life" set OUTD=build_life
if /i "%~1"=="life" set PF=/DRADIANT_LUA_GCPREFETCH /DRADIANT_LUA_GENGC /DRADIANT_LUA_GCLIFE
rem RADIANT_LUA_GCCHECK (flavour sepcheck, tests only, slow): heap checker after every atomic() and sweep, the sepsweep
rem   comparison with the classic walk in every cycle, lua_assert on, self-tests RADIANT_LUA_SEPBREAK (test\run_matrix.ps1).
if /i "%~1"=="sepcheck" set OUTD=build_sepcheck
if /i "%~1"=="sepcheck" set PF=/DRADIANT_LUA_GCPREFETCH /DRADIANT_LUA_GENGC /DRADIANT_LUA_GCCHECK
rem gendebug: RADIANT_LUA_GCCHECK + RADIANT_LUA_GENCHECK, the gen-mode checks (young collections, ages, partitions;
rem   self-tests RADIANT_LUA_GENBREAK).
if /i "%~1"=="gendebug" set OUTD=build_gendebug
if /i "%~1"=="gendebug" set PF=/DRADIANT_LUA_GCPREFETCH /DRADIANT_LUA_GENGC /DRADIANT_LUA_GCCHECK /DRADIANT_LUA_GENCHECK
if /i "%~1"=="nogen" set OUTD=build_nogen
if /i "%~1"=="nogen" set PF=/DRADIANT_LUA_GCPREFETCH
rem Profile-guided optimization of the dev-copy Lua (same source and flags as the default build):
rem   build_lua.cmd pgoinst -> build_pgo\ instrumented dll (needs pgort140.dll next to the game exe; counts written to
rem                            build_pgo\*.pgc at exit, or flushed with pgosweep)
rem   build_lua.cmd pgo     -> build_pgo\ relinked with the counts (no recompile: the /GL objects are kept)
set GL=
set LINKX=
if /i "%~1"=="pgoinst" set OUTD=build_pgo
if /i "%~1"=="pgoinst" set GL=/GL
if /i "%~1"=="pgoinst" set LINKX=/LTCG /GENPROFILE:PGD=lua-5.1.5.pgd
if /i "%~1"=="pgo" set OUTD=build_pgo
if /i "%~1"=="pgo" set LINKX=/LTCG /USEPROFILE:PGD=lua-5.1.5.pgd
if not exist "%~dp0%OUTD%" mkdir "%~dp0%OUTD%"
pushd "%~dp0%OUTD%"
if /i "%~1"=="pgo" goto :link
del /q *.obj lua51.pdb 2>nul
rem lradiant_hookload.c: DllMain starts the hook (<game>\x64\stonehearth_expanded\stonehearth_expanded.dll) from inside the game - no injection
rem (docs\distribution_architecture.md 4.1). /Brepro (compiler + linker): the same sources give the same bytes - with
rem fresh PDBs (an old one is updated in place, its age goes up and the PDB GUID / timestamps in the DLL change).
cl /nologo /c /TP /EHs /O2 /MT /Brepro /guard:cf %GL% /DNDEBUG /DRADIANT_LUA /DRADIANT_LUA_GCSTATS /DRADIANT_LUA_REGCARDS /DRADIANT_LUA_GCSEPSWEEP %PF% /D_CRT_SECURE_NO_WARNINGS /W3 /Zi /Fd:lua51.pdb ^
  "%S%\lapi.c" "%S%\lcode.c" "%S%\ldebug.c" "%S%\ldo.c" "%S%\ldump.c" "%S%\lfunc.c" "%S%\lgc.c" "%S%\llex.c" ^
  "%S%\lmem.c" "%S%\lobject.c" "%S%\lopcodes.c" "%S%\lparser.c" "%S%\lstate.c" "%S%\lstring.c" "%S%\ltable.c" ^
  "%S%\ltm.c" "%S%\lundump.c" "%S%\lvm.c" "%S%\lzio.c" "%S%\lcoco.c" "%S%\lauxlib.c" "%S%\lbaselib.c" "%S%\lradiant_fast.c" ^
  "%S%\ldblib.c" "%S%\liolib.c" "%S%\lmathlib.c" "%S%\loslib.c" "%S%\ltablib.c" "%S%\lstrlib.c" "%S%\loadlib.c" ^
  "%S%\linit.c" "%S%\lradiant_stats.c" "%S%\lradiant_hookload.c" "%S%\lradiant_census.c" || (popd & exit /b 1)
:link
del /q lua-5.1.5.pdb 2>nul
link /nologo /DLL /DEF:"%~dp0lua51.def" /OUT:lua-5.1.5.dll /DEBUG /PDBALTPATH:%%_PDB%% /PDB:lua-5.1.5.pdb /MAP:lua-5.1.5.map /OPT:REF /OPT:ICF /DYNAMICBASE /HIGHENTROPYVA /NXCOMPAT /Brepro /GUARD:CF %LINKX% *.obj legacy_stdio_float_rounding.obj kernel32.lib || (popd & exit /b 1)
dumpbin /nologo /headers lua-5.1.5.dll | findstr /c:"Control Flow Guard" >nul || (echo lua-5.1.5.dll has no Control Flow Guard & popd & exit /b 1)
popd
echo LUA BUILD OK (%OUTD%)
