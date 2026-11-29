@echo off
rem Build native\lua51\build\lua-5.1.5.dll: source rebuild of the game's Lua (Lua 5.1.5 + LuaCoco 1.1.9 + the Radiant
rem additions, see [Radiant] comments in src\). x64, static CRT (the original imports only KERNEL32), exports the
rem original's 126 names (lua51.def) plus our radiant_* statistics exports. RADIANT_LUA = the game's configuration (no
rem dynamic C-module loading).
rem   build_lua.cmd          -> build\       (prefetch on: the dev-copy Lua)
rem   build_lua.cmd nopf     -> build_nopf\  (prefetch off; tests only)
rem   build_lua.cmd life     -> build_life\  (prefetch on + object lifetime probe; measurement runs only)
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul 2>nul || exit /b 1
set S=%~dp0src
rem /TP: compiled as C++ like the original (Lua errors are C++ exceptions, class lua_exception);
rem /EHs: C++ exceptions, and extern "C" functions (the API) may throw them.
rem RADIANT_LUA_GCSTATS: atomic() pause counters for the hook (lradiant_stats.c, export radiant_gcstats; always on).
rem RADIANT_LUA_GCPREFETCH: prefetch hints for atomic()'s userdata walks (lgc.c; same results). Pass "nopf" to leave it out.
rem RADIANT_LUA_GCLIFE: object births/deaths/lifetimes (export radiant_gclife; measurement runs only).
rem RADIANT_LUA_REGCARDS: registry card table also for the incremental collector (lgc.c; always on): atomic() re-marks
rem   only the registry slots written since the registry was traversed instead of re-traversing its ~2 M slots.
rem /guard:cf (compiler + linker): Control Flow Guard, checked with dumpbin below. The game exe has no CFG, so in the game
rem   process the checks are the loader's no-op (an indirect call - a C function, the allocator - gets one extra jmp).
set PF=/DRADIANT_LUA_GCPREFETCH
set OUTD=build
if /i "%~1"=="nopf" set PF=
if /i "%~1"=="nopf" set OUTD=build_nopf
if /i "%~1"=="life" set OUTD=build_life
if /i "%~1"=="life" set PF=/DRADIANT_LUA_GCPREFETCH /DRADIANT_LUA_GCLIFE
rem The generational collector (flavours gen / gendebug) was archived on 2026-11-18: branch archive/gen-gc, tag gen-gc-archive.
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
cl /nologo /c /TP /EHs /O2 /MT /Brepro /guard:cf %GL% /DNDEBUG /DRADIANT_LUA /DRADIANT_LUA_GCSTATS /DRADIANT_LUA_REGCARDS %PF% /D_CRT_SECURE_NO_WARNINGS /W3 /Zi /Fd:lua51.pdb ^
  "%S%\lapi.c" "%S%\lcode.c" "%S%\ldebug.c" "%S%\ldo.c" "%S%\ldump.c" "%S%\lfunc.c" "%S%\lgc.c" "%S%\llex.c" ^
  "%S%\lmem.c" "%S%\lobject.c" "%S%\lopcodes.c" "%S%\lparser.c" "%S%\lstate.c" "%S%\lstring.c" "%S%\ltable.c" ^
  "%S%\ltm.c" "%S%\lundump.c" "%S%\lvm.c" "%S%\lzio.c" "%S%\lcoco.c" "%S%\lauxlib.c" "%S%\lbaselib.c" ^
  "%S%\ldblib.c" "%S%\liolib.c" "%S%\lmathlib.c" "%S%\loslib.c" "%S%\ltablib.c" "%S%\lstrlib.c" "%S%\loadlib.c" ^
  "%S%\linit.c" "%S%\lradiant_stats.c" "%S%\lradiant_hookload.c" "%S%\lradiant_census.c" || (popd & exit /b 1)
:link
del /q lua-5.1.5.pdb 2>nul
link /nologo /DLL /DEF:"%~dp0lua51.def" /OUT:lua-5.1.5.dll /DEBUG /PDBALTPATH:%%_PDB%% /PDB:lua-5.1.5.pdb /MAP:lua-5.1.5.map /OPT:REF /OPT:ICF /DYNAMICBASE /HIGHENTROPYVA /NXCOMPAT /Brepro /GUARD:CF %LINKX% *.obj kernel32.lib || (popd & exit /b 1)
dumpbin /nologo /headers lua-5.1.5.dll | findstr /c:"Control Flow Guard" >nul || (echo lua-5.1.5.dll has no Control Flow Guard & popd & exit /b 1)
popd
echo LUA BUILD OK (%OUTD%)
