@echo off
rem Build and run the lt_uaf_guard offline test (hook\src\lt_guard_core.h) plus its mutants, into hook\build\test\.
rem   build_lt_guard_test.cmd [stonehearthd.dll]
rem Default engine: the dev copy's C:\Dev\Stonehearth\x64\stonehearthd.dll (TDS 0x5C33BC76), COPIED into build\test\ltg_dlls\
rem first so the test never opens the dev copy's own file. The real header must PASS (including every byte the install
rem compares, read from that file, and where hook\src\stonehearth_expanded.cpp calls the two install steps); every mutant
rem (lt_guard_mutants.ps1: one deliberate bug each, in the header or - 24 and up - in a copy of that source) must FAIL.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
if not exist "%OUT%\ltg_dlls" mkdir "%OUT%\ltg_dlls"
set ENG=%~1
if "%ENG%"=="" set ENG=C:\Dev\Stonehearth\x64\stonehearthd.dll
copy /y "%ENG%" "%OUT%\ltg_dlls\stonehearthd.dll" >nul || exit /b 1
pushd "%OUT%"
set CLF=/nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100
cl %CLF% /I "%HOOK%" "%~dp0lt_guard_test.cpp" /Fe:lt_guard_test.exe >nul || (popd & exit /b 1)
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
.\lt_guard_test.exe "%OUT%\ltg_dlls\stonehearthd.dll" "%HOOK%\stonehearth_expanded.cpp" || set BAD=1
for %%M in (1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header + source pass, every mutant fails)
exit /b 0

:mutant
set M=%1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0lt_guard_mutants.ps1" "%HOOK%" "%OUT%\ltg_mut" %M% || (echo mutant %M%: NOT WRITTEN & set BAD=1 & exit /b 0)
cl %CLF% /I "%OUT%\ltg_mut\mut%M%" "%~dp0lt_guard_test.cpp" /Fe:lt_guard_mut%M%.exe >nul || (echo mutant %M%: DOES NOT COMPILE & set BAD=1 & exit /b 0)
set SRCF=%HOOK%\stonehearth_expanded.cpp
if exist "%OUT%\ltg_mut\mut%M%\stonehearth_expanded.cpp" set SRCF=%OUT%\ltg_mut\mut%M%\stonehearth_expanded.cpp
.\lt_guard_mut%M%.exe "%OUT%\ltg_dlls\stonehearthd.dll" "%SRCF%" >"%OUT%\ltg_mut\mut%M%\out.txt" 2>&1
set RC=%errorlevel%
rem a mutant counts as caught only when it ran to its summary line and reported failures
findstr /c:" checks, " "%OUT%\ltg_mut\mut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN TO THE END ^(rc %RC%^) & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
