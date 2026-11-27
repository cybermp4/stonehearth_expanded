@echo off
rem Build and run the net_zlib_level offline test (native\hook\net_zlib.h) plus its mutants, into native\build\test\.
rem The real header must PASS (exit 0); every mutant (a one-line edit of the real header text) must FAIL (exit 1):
rem 1-3 the patch (windowBits, method, the stock-bytes check), 4-8 the choice (benchmark run, only 6 / 9 parsed,
rem saved Standard, the forced range, the default Standard).
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\hook
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996 /I "%HOOK%" "%~dp0net_zlib_test.cpp" /Fe:net_zlib_test.exe >nul || (popd & exit /b 1)
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
.\net_zlib_test.exe || set BAD=1
for %%M in (1 2 3 4 5 6 7 8) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
if not exist "zmut%M%" mkdir "zmut%M%"
powershell -NoProfile -Command "$t = [IO.File]::ReadAllText('%HOOK%\net_zlib.h'); $r = @{ '1' = @('out[8] = (uint8_t)(int8_t)(15 - level);', ''); '2' = @('out[12] = (uint8_t)(int8_t)(8 - level);', ''); '3' = @('if (memcmp(cur, kStock, 13) != 0 || level < 1 || level > 9) return false;', 'if (level < 1 || level > 9) return false;'); '4' = @('if (noUser) {', 'if (false) {'); '5' = @('? (int)v : -1;', '? (int)v : (int)v;'); '6' = @('if (saved == kStandard) {', 'if (false) {'); '7' = @('return feat >= 1 && feat <= 9;', 'return feat >= 0 && feat <= 9;'); '8' = @('static const int kDefault = kStandard;', 'static const int kDefault = kEnhanced;') }['%M%']; if (-not $t.Contains($r[0])) { Write-Output 'MUTANT ANCHOR MISSING'; exit 2 }; [IO.File]::WriteAllText('zmut%M%\net_zlib.h', $t.Replace($r[0], $r[1]))" || (set BAD=1 & exit /b 0)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996 /I "zmut%M%" "%~dp0net_zlib_test.cpp" /Fe:net_zlib_mut%M%.exe >nul || (set BAD=1 & exit /b 0)
.\net_zlib_mut%M%.exe >"zmut%M%\out.txt"
set RC=%errorlevel%
findstr /c:" checks, " "zmut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
