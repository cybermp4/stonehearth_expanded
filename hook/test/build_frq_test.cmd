@echo off
rem Build and run the filter_req_comp offline test (hook\src\filter_req.h, stonehearth_expanded_ace PATCH 76) plus its
rem mutants, into hook\build\test\. Usage: build_frq_test.cmd [lua-5.1.5.dll] (default hook\lua51\build\lua-5.1.5.dll).
rem The real header must PASS (exit 0); every mutant (a one-line edit of the real header text) must FAIL (exit 1).
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
set LUADLL=%~1
if "%LUADLL%"=="" set LUADLL=%~dp0..\lua51\build\lua-5.1.5.dll
if not exist "%LUADLL%" (echo Lua DLL not found: %LUADLL% & exit /b 1)
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "%HOOK%" "%~dp0frq_test.cpp" /Fe:frq_test.exe >nul || (echo BUILD FAILED & popd & exit /b 1)
echo BUILD OK
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath, so a bare name is not found (and looks like a FAIL)
.\frq_test.exe "%LUADLL%" || set BAD=1
rem 1 no per-call listing check, 2 no marker check, 3 no Lua component lookup, 4 an expired entity taken as "no component"
for %%M in (1 2 3 4) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
if not exist "frqmut%M%" mkdir "frqmut%M%"
powershell -NoProfile -Command "$t = [IO.File]::ReadAllText('%HOOK%\filter_req.h'); $r = @{ '1' = @('const int listed = frq_listed_seh(a, h.name);', 'const int listed = 1;'); '2' = @('const bool marked = g_frqLua.type(L, -1) == FRQ_TSTRING && !strcmp(g_frqLua.tolstring(L, -1, nullptr), kFrqMarker);', 'const bool marked = true;'); '3' = @('g_frqLuaComp((void*)ent, out, name, 0);', '(void)0;'); '4' = @('if (u == 0) return 2;', 'if (u == 0) return 0;') }['%M%']; if (-not $t.Contains($r[0])) { Write-Output 'MUTANT ANCHOR MISSING'; exit 2 }; [IO.File]::WriteAllText('frqmut%M%\filter_req.h', $t.Replace($r[0], $r[1]))" || (set BAD=1 & exit /b 0)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "frqmut%M%" "%~dp0frq_test.cpp" /Fe:frq_mut%M%.exe >nul || (echo mutant %M%: DID NOT BUILD & set BAD=1 & exit /b 0)
.\frq_mut%M%.exe "%LUADLL%" >"frqmut%M%\out.txt"
set RC=%errorlevel%
rem a mutant counts as caught only when it ran to its summary line and reported failures
findstr /c:"frq_test: " "frqmut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
