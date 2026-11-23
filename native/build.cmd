@echo off
rem Build shperf_hook.dll + shperf_inject.exe (x64, static CRT, optimized, with PDBs) into native\build\
rem mimalloc (MIT) is compiled from third_party\mimalloc\<release>\src\static.c (as C++, like its MSVC projects).
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set ROOT=%~dp0
for /d %%D in ("%ROOT%..\third_party\mimalloc\mimalloc-*") do set MIMALLOC=%%~fD
if not defined MIMALLOC (echo mimalloc source missing under third_party\mimalloc & exit /b 1)
if not exist "%ROOT%build" mkdir "%ROOT%build"
pushd "%ROOT%build"
cl /nologo /c /TP /std:c++17 /O2 /MT /DNDEBUG /W0 /Zi /I "%MIMALLOC%\include" "%MIMALLOC%\src\static.c" /Fo:mimalloc_static.obj /Fd:mimalloc_static.pdb || (popd & exit /b 1)
cl /nologo /std:c++17 /EHsc /MT /O2 /Zi /W4 /wd4100 /I "%MIMALLOC%\include" /LD "%ROOT%hook\shperf_hook.cpp" mimalloc_static.obj /Fe:shperf_hook.dll /link /DEBUG /PDBALTPATH:%%_PDB%% /OPT:REF advapi32.lib || (popd & exit /b 1)
cl /nologo /std:c++17 /EHsc /MT /O2 /Zi /W4 "%ROOT%injector\shperf_inject.cpp" /Fe:shperf_inject.exe /link /DEBUG psapi.lib || (popd & exit /b 1)
popd
echo BUILD OK
