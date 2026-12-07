@echo off
rem Build and run the "Lua garbage collector" choice test (hook\src\lua_gc_mode.h) plus its mutants, into hook\build\test\.
rem The real header must PASS (exit 0); every mutant (a one-line edit of the real header text) must FAIL (exit 1):
rem 1 forced off ignored, 2 benchmark run reads the Settings, 3 "false" not parsed, 4 the default Generational,
rem 5 the gate opens while paused, 6 the gate opens before kMinTicks, 7 choice off does not switch off, 8 a forced
rem choice changeable from the page, 9 any digit accepted by the endpoint.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996 /I "%HOOK%" "%~dp0lua_gc_mode_test.cpp" /Fe:lua_gc_mode_test.exe >nul || (popd & exit /b 1)
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
.\lua_gc_mode_test.exe || set BAD=1
for %%M in (1 2 3 4 5 6 7 8 9) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
if not exist "gmut%M%" mkdir "gmut%M%"
powershell -NoProfile -Command "$t = [IO.File]::ReadAllText('%HOOK%\lua_gc_mode.h'); $r = @{ '1' = @('return feat == 0 || feat == 1;', 'return feat == 1;'); '2' = @('if (noUser) {', 'if (false) {'); '3' = @('if (t.compare(p, 5, \"false\") == 0) return 0;', ''); '4' = @('nothing saved, Standard (the default)\"; return 0;', 'nothing saved, Standard (the default)\"; return 1;'); '5' = @('ticksNow >= ticksBefore + kWindowTicks', 'ticksNow >= ticksBefore'); '6' = @('ticksNow >= kMinTicks && ', ''); '7' = @('if (!choice) return 0;', 'if (!choice) return -1;'); '8' = @('return src == ''s'';', 'return src != ''b'';'); '9' = @('(tail[1] == ''0'' || tail[1] == ''1'')', '(tail[1] >= ''0'')') }['%M%']; if (-not $t.Contains($r[0])) { Write-Output 'MUTANT ANCHOR MISSING'; exit 2 }; [IO.File]::WriteAllText('gmut%M%\lua_gc_mode.h', $t.Replace($r[0], $r[1]))" || (set BAD=1 & exit /b 0)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996 /I "gmut%M%" "%~dp0lua_gc_mode_test.cpp" /Fe:lua_gc_mode_mut%M%.exe >nul || (set BAD=1 & exit /b 0)
.\lua_gc_mode_mut%M%.exe >"gmut%M%\out.txt"
set RC=%errorlevel%
findstr /c:" checks, " "gmut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
