@echo off
rem Build and run the dobj_drop_last offline test (native\hook\dobj_drop.h) plus its mutants, into native\build\test\.
rem The real header must PASS (exit 0); every mutant (a one-line edit of the real header text) must FAIL (exit 1).
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\hook
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "%HOOK%" "%~dp0dobj_drop_test.cpp" /Fe:dobj_drop_test.exe >nul || (popd & exit /b 1)
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath, so a bare name is not found (and looks like a FAIL)
.\dobj_drop_test.exe || set BAD=1
for %%M in (1 2 3 4 5) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
if not exist "mut%M%" mkdir "mut%M%"
powershell -NoProfile -Command "$t = [IO.File]::ReadAllText('%HOOK%\dobj_drop.h'); $r = @{ '1' = @('if (is_streaming(*(const uint64_t*)p)) return false;', 'return false;'); '2' = @('return s.depth <= 0 || s.last;', 'return true;'); '3' = @('return s.depth <= 0 || s.last;', 'return s.depth <= 0 || !s.last;'); '4' = @('if (p >= e) return true;', 'if (p >= e) return false;'); '5' = @('~SendScope() { state = saved; }', '~SendScope() { }') }['%M%']; if (-not $t.Contains($r[0])) { Write-Output 'MUTANT ANCHOR MISSING'; exit 2 }; [IO.File]::WriteAllText('mut%M%\dobj_drop.h', $t.Replace($r[0], $r[1]))" || (set BAD=1 & exit /b 0)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "mut%M%" "%~dp0dobj_drop_test.cpp" /Fe:dobj_drop_mut%M%.exe >nul || (set BAD=1 & exit /b 0)
.\dobj_drop_mut%M%.exe >"mut%M%\out.txt"
set RC=%errorlevel%
rem a mutant counts as caught only when it ran to its summary line and reported failures
findstr /c:" checks, " "mut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
