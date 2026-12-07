@echo off
rem Build and run the astar_solved_uaf_fix offline test (hook\src\onsolved_fix.h, GitHub issue 8) plus its mutants, into
rem hook\build\test\. Optional argument: the stonehearthd.dll to read (default C:\Dev\Stonehearth\x64\stonehearthd.dll).
rem The real header must PASS (exit 0); every mutant (a one-line edit of the real header text) must FAIL (exit 1):
rem 1 the site is not compared, 2 the entry save is not checked, 3 the patch reads the wrong frame slot,
rem 4 the store after the site is not checked, 5 the patch reads through the destination pointer again.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
set DLL=%~1
if "%DLL%"=="" set DLL=C:\Dev\Stonehearth\x64\stonehearthd.dll
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996 /I "%HOOK%" "%~dp0onsolved_fix_test.cpp" /Fe:onsolved_fix_test.exe >nul || (popd & exit /b 1)
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
.\onsolved_fix_test.exe "%DLL%" || set BAD=1
for %%M in (1 2 3 4 5) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
if not exist "osmut%M%" mkdir "osmut%M%"
powershell -NoProfile -Command "$t = [IO.File]::ReadAllText('%HOOK%\onsolved_fix.h'); $r = @{ '1' = @('if (memcmp(site, kStock, kLen) == 0) return kStockCode;', 'return kStockCode;'); '2' = @('if (memcmp(eng(kRvaEntrySave), kEntrySave, sizeof(kEntrySave)) != 0) return kDiffers;', ''); '3' = @('0x48, 0x8B, 0x45, 0xA0, 0x0F', '0x48, 0x8B, 0x45, 0xA8, 0x0F'); '4' = @('if (memcmp(eng(kRvaAfter), kAfter, sizeof(kAfter)) != 0) return kDiffers;', ''); '5' = @('kPatched[kLen] = { 0x48, 0x8B, 0x45, 0xA0, 0x0F, 0x1F, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00, 0x0F, 0x1F, 0x00 }', 'kPatched[kLen] = { 0x48, 0x8B, 0x85, 0x40, 0x03, 0x00, 0x00, 0x48, 0x8B, 0x00, 0x48, 0x8B, 0x40, 0x08, 0x90 }') }['%M%']; if (-not $t.Contains($r[0])) { Write-Output 'MUTANT ANCHOR MISSING'; exit 2 }; [IO.File]::WriteAllText('osmut%M%\onsolved_fix.h', $t.Replace($r[0], $r[1]))" || (set BAD=1 & exit /b 0)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996 /I "osmut%M%" "%~dp0onsolved_fix_test.cpp" /Fe:onsolved_fix_mut%M%.exe >nul || (set BAD=1 & exit /b 0)
.\onsolved_fix_mut%M%.exe "%DLL%" >"osmut%M%\out.txt"
set RC=%errorlevel%
findstr /c:" checks, " "osmut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
