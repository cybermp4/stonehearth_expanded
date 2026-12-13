@echo off
rem Build stonehearth_expanded.dll + stonehearth_expanded_inject.exe (x64, static CRT, optimized, with PDBs) into hook\build\
rem mimalloc (MIT) is compiled from third_party\mimalloc\<release>\src\static.c (as C++, like its MSVC projects).
rem Control Flow Guard (/guard:cf) on the hook, mimalloc and the injector; checked with dumpbin. The game exe has no CFG,
rem so in the game process the checks are the loader's no-op (an indirect call becomes call [dispatch] + jmp rax).
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set ROOT=%~dp0
for /d %%D in ("%ROOT%..\third_party\mimalloc\mimalloc-*") do set MIMALLOC=%%~fD
if not defined MIMALLOC (echo mimalloc source missing under third_party\mimalloc & exit /b 1)
if not exist "%ROOT%build" mkdir "%ROOT%build"
pushd "%ROOT%build"
cl /nologo /c /TP /std:c++17 /O2 /MT /DNDEBUG /W0 /Zi /Brepro /guard:cf /I "%MIMALLOC%\include" "%MIMALLOC%\src\static.c" /Fo:mimalloc_static.obj /Fd:mimalloc_static.pdb || (popd & exit /b 1)
cl /nologo /std:c++17 /EHsc /MT /O2 /Zi /W4 /wd4100 /bigobj /Brepro /guard:cf /I "%MIMALLOC%\include" /LD "%ROOT%src\stonehearth_expanded.cpp" mimalloc_static.obj /Fe:stonehearth_expanded.dll /link /DEBUG /Brepro /GUARD:CF /PDBALTPATH:%%_PDB%% /OPT:REF advapi32.lib || (popd & exit /b 1)
cl /nologo /std:c++17 /EHsc /MT /O2 /Zi /W4 /guard:cf "%ROOT%injector\stonehearth_expanded_inject.cpp" /Fe:stonehearth_expanded_inject.exe /link /DEBUG /GUARD:CF psapi.lib || (popd & exit /b 1)
for %%B in (stonehearth_expanded.dll stonehearth_expanded_inject.exe) do (
  dumpbin /nologo /headers "%ROOT%build\%%B" | findstr /c:"Control Flow Guard" >nul || (echo %%B has no Control Flow Guard & popd & exit /b 1)
)
popd
echo BUILD OK
