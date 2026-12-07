@echo off
rem Build and run the render probe's frame statistics test (hook\src\frame_stats_core.h: frame_clock / client_phases)
rem plus its mutants, into hook\build\test\. The real header must PASS (exit 0); every mutant (a one-line edit of the
rem real header text) must FAIL (exit 1).
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "%HOOK%" "%~dp0frame_stats_test.cpp" /Fe:frame_stats_test.exe >nul || (popd & exit /b 1)
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath, so a bare name is not found (and looks like a FAIL)
.\frame_stats_test.exe || set BAD=1
for %%M in (1 2 3 4 5 6) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
if not exist "fsmut%M%" mkdir "fsmut%M%"
rem 1 percentile rank off by one, 2 the slowest-frames window shifted, 3 low FPS from the sum instead of the mean,
rem 4 histogram rank off by one, 5 frames >= 250 ms dropped into the last bin, 6 the 33 ms count uses 50 ms
powershell -NoProfile -Command "$t = [IO.File]::ReadAllText('%HOOK%\frame_stats_core.h'); $r = @{ '1' = @('? n - 1 : (size_t)i;', '? n - 1 : (size_t)i + 1;'); '2' = @('for (size_t i = n - worst; i < n; i++) sum += v[i];', 'for (size_t i = n - worst - 1; i < n - 1; i++) sum += v[i];'); '3' = @('return sum > 0.0 ? 1000.0 * (double)worst / sum : 0.0;', 'return sum > 0.0 ? 1000.0 / sum : 0.0;'); '4' = @('if (k < c) return (b + 0.5) * kBinMs;', 'if (k <= c) return (b + 0.5) * kBinMs;'); '5' = @('if (b >= kBins) big.push_back(ms); else', 'if (b >= kBins) bins[kBins - 1]++; else'); '6' = @('{ sum += f; if (f > 33.333f) s.over33++;', '{ sum += f; if (f > 50.0f) s.over33++;') }['%M%']; if (-not $t.Contains($r[0])) { Write-Output 'MUTANT ANCHOR MISSING'; exit 2 }; [IO.File]::WriteAllText('fsmut%M%\frame_stats_core.h', $t.Replace($r[0], $r[1]))" || (set BAD=1 & exit /b 0)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "fsmut%M%" "%~dp0frame_stats_test.cpp" /Fe:frame_stats_mut%M%.exe >nul || (set BAD=1 & exit /b 0)
.\frame_stats_mut%M%.exe >"fsmut%M%\out.txt"
set RC=%errorlevel%
rem a mutant counts as caught only when it ran to its summary line and reported failures
findstr /c:" checks, " "fsmut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
