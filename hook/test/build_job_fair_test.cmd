@echo off
rem Build and run the job pacing's pathfinding fairness test (hook\src\job_fair_core.h, issue 19) plus its mutants, into
rem hook\build\test\. The real header must PASS (exit 0); every mutant (a one-line edit of the real header text) must FAIL.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "%HOOK%" "%~dp0job_fair_test.cpp" /Fe:job_fair_test.exe >nul || (popd & exit /b 1)
set BAD=0
.\job_fair_test.exe || set BAD=1
for %%M in (1 2 3 4 5 6 7 8) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
if not exist "jfmut%M%" mkdir "jfmut%M%"
rem 1 pct 0 turns the trim off, 2 no cap, 3 last phase's demand ignored, 4 floor reached counts as starved,
rem 5 one skip too many, 6 the streak is not reset after the forced run, 7 unknown phase length keeps the full trim,
rem 8 a normal run does not reset the streak
powershell -NoProfile -Command "$t = [IO.File]::ReadAllText('%HOOK%\job_fair_core.h'); $r = @{ '1' = @('if (pct <= 0) return cfgMs;', 'if (pct <= 0) return 0.0;'); '2' = @('return cfgMs < cap ? cfgMs : cap;', 'return cfgMs;'); '3' = @('return (astarSeen || astarSeenLast) && astarMs < floorMs;', 'return astarSeen && astarMs < floorMs;'); '4' = @('astarMs < floorMs;', 'astarMs <= floorMs;'); '5' = @('it->second >= (uint32_t)skipMax', 'it->second > (uint32_t)skipMax'); '6' = @('{ n.erase(it); return false; }', '{ return false; }'); '7' = @('if (!(budgetMs > 0.0)) return 0.0;', 'if (!(budgetMs > 0.0)) return cfgMs;'); '8' = @('void ran(uint64_t pf) { if (!n.empty()) n.erase(pf); }', 'void ran(uint64_t) { }') }['%M%']; if (-not $t.Contains($r[0])) { Write-Output 'MUTANT ANCHOR MISSING'; exit 2 }; [IO.File]::WriteAllText('jfmut%M%\job_fair_core.h', $t.Replace($r[0], $r[1]))" || (set BAD=1 & exit /b 0)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "jfmut%M%" "%~dp0job_fair_test.cpp" /Fe:job_fair_mut%M%.exe >nul || (set BAD=1 & exit /b 0)
.\job_fair_mut%M%.exe >"jfmut%M%\out.txt"
set RC=%errorlevel%
findstr /c:" checks, " "jfmut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
