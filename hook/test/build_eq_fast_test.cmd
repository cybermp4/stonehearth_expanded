@echo off
rem Build and run the eq_fast offline test (hook\src\eq_fast.h) plus its mutants, into hook\build\test\.
rem   build_eq_fast_test.cmd [stonehearthd.dll] [our lua-5.1.5.dll] [the original lua-5.1.5.dll]
rem Defaults: the dev copy's engine (C:\Dev\Stonehearth\x64\stonehearthd.dll, TDS 0x5C33BC76), the original Lua DLL
rem there (x64\lua-5.1.5.original.dll) and our build (hook\lua51\build). Copies of them can be passed instead (e.g. another
rem worktree's build\test\eqf_dlls\). All are COPIED into build\test\eqf_dlls\ first, so the test never maps or
rem locks the dev copy's own files. The real header must PASS with both Lua DLLs; every mutant (eq_fast_mutants.ps1: one
rem deliberate bug each) must FAIL (run with our Lua DLL).
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
if not exist "%OUT%\eqf_dlls\orig" mkdir "%OUT%\eqf_dlls\orig"
if not exist "%OUT%\eqf_dlls\ours" mkdir "%OUT%\eqf_dlls\ours"
set ENG=%~1
if "%ENG%"=="" set ENG=C:\Dev\Stonehearth\x64\stonehearthd.dll
set OURS=%~2
if "%OURS%"=="" set OURS=%~dp0..\lua51\build\lua-5.1.5.dll
set ORIG=%~3
if "%ORIG%"=="" set ORIG=C:\Dev\Stonehearth\x64\lua-5.1.5.original.dll
copy /y "%ENG%" "%OUT%\eqf_dlls\stonehearthd.dll" >nul || exit /b 1
copy /y "%ORIG%" "%OUT%\eqf_dlls\orig\lua-5.1.5.dll" >nul || exit /b 1
copy /y "%OURS%" "%OUT%\eqf_dlls\ours\lua-5.1.5.dll" >nul || exit /b 1
pushd "%OUT%"
set CLF=/nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996
cl %CLF% /I "%HOOK%" "%~dp0eq_fast_test.cpp" /Fe:eq_fast_test.exe >nul || (popd & exit /b 1)
set BAD=0
for %%D in (orig ours) do (
  echo == Lua DLL: %%D
  rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
  .\eq_fast_test.exe "%OUT%\eqf_dlls\stonehearthd.dll" "%OUT%\eqf_dlls\%%D\lua-5.1.5.dll" || set BAD=1
)
for %%M in (1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes with both Lua DLLs, every mutant fails)
exit /b 0

:mutant
set M=%1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0eq_fast_mutants.ps1" "%HOOK%" "%OUT%\eqf_mut" %M% || (echo mutant %M%: NOT WRITTEN & set BAD=1 & exit /b 0)
cl %CLF% /I "%OUT%\eqf_mut\mut%M%" "%~dp0eq_fast_test.cpp" /Fe:eq_fast_mut%M%.exe >nul || (echo mutant %M%: DOES NOT COMPILE & set BAD=1 & exit /b 0)
.\eq_fast_mut%M%.exe "%OUT%\eqf_dlls\stonehearthd.dll" "%OUT%\eqf_dlls\ours\lua-5.1.5.dll" >"%OUT%\eqf_mut\mut%M%\out.txt" 2>&1
set RC=%errorlevel%
rem a mutant counts as caught only when it ran to its summary line and reported failures
findstr /c:" checks, " "%OUT%\eqf_mut\mut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN TO THE END ^(rc %RC%^) & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
