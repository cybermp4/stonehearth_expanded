@echo off
rem Build and run the msgs_probe zone test (hook\src\msgs_zone_core.h: zone pairing, per-second worst frames) plus its
rem mutants (msgs_zone_mutants.ps1), into hook\build\test\. The real header must PASS (exit 0); every mutant must FAIL (exit 1).
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "%HOOK%" "%~dp0msgs_zone_test.cpp" /Fe:msgs_zone_test.exe >nul || (popd & exit /b 1)
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath, so a bare name is not found (and looks like a FAIL)
.\msgs_zone_test.exe || set BAD=1
for %%M in (1 2 3 4 5 6 7 8 9 10 11) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0msgs_zone_mutants.ps1" -Header "%HOOK%\msgs_zone_core.h" -Mutant %M% -OutDir "mzmut%M%" || (echo mutant %M%: NOT WRITTEN & set BAD=1 & exit /b 0)
rem the mutant folder first: its msgs_zone_core.h replaces the real one, frame_stats_core.h still comes from hook\src
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "mzmut%M%" /I "%HOOK%" "%~dp0msgs_zone_test.cpp" /Fe:msgs_zone_mut%M%.exe >nul || (echo mutant %M%: DID NOT BUILD & set BAD=1 & exit /b 0)
.\msgs_zone_mut%M%.exe >"mzmut%M%\out.txt"
set RC=%errorlevel%
rem a mutant counts as caught only when it ran to its summary line and reported failures
findstr /c:" checks, " "mzmut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
