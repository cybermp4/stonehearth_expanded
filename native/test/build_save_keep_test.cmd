@echo off
rem Build and run the save_keep_old offline test (native\hook\save_keep.h) plus its mutants, into native\build\test\.
rem The real header must PASS (exit 0); every mutant (a one-line edit of the real header text) must FAIL (exit 1).
rem   1 the old copy deleted without checking the new metadata.json      4 the delete guard accepts any _stonehearth_expanded_prevN
rem   2 a taken _stonehearth_expanded_prev name reused                                 5 read_wpath accepts folders outside saved_games
rem   3 no retries on a failing rename                                    6 an unfinished folder treated as a complete save
rem   7 the kept name with a '.' again (.stonehearth_expanded_prev: the load list splits names at the first '.', in-game check 2026-11-22)
rem   8 win_remove_tree without the link check: a junctioned folder is entered and its TARGET's files deleted (security
rem     review of beta1, L5; the test's junctions point only into its own scratch folder under %TEMP%)
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\hook
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "%HOOK%" "%~dp0save_keep_test.cpp" /Fe:save_keep_test.exe >nul || (popd & exit /b 1)
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath, so a bare name is not found (and looks like a FAIL)
.\save_keep_test.exe || set BAD=1
for %%M in (1 2 3 4 5 6 7 8) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
if not exist "skmut%M%" mkdir "skmut%M%"
powershell -NoProfile -Command "$t = [IO.File]::ReadAllText('%HOOK%\save_keep.h'); $r = @{ '1' = @('if (fs.file_size(dir + L\"\\metadata.json\") <= 0) {', 'if (false) {'); '2' = @('if (!fs.exists(t)) target = t;', 'target = t;'); '3' = @('static constexpr int kRetries = 10;', 'static constexpr int kRetries = 1;'); '4' = @('return k >= 2 && k <= kMaxPrev && rest[0] != L''0'';', 'return true;'); '5' = @('return k.find(L\"saved_games\\\\\") != std::wstring::npos;', 'return true;'); '6' = @('const bool complete = fs.file_size(dir + L\"\\metadata.json\") > 0;', 'const bool complete = true;'); '7' = @('kPrevSuffix = L\"_stonehearth_expanded_prev\";', 'kPrevSuffix = L\".stonehearth_expanded_prev\";'); '8' = @('if (is_link) {', 'if (false) {') }['%M%']; if (-not $t.Contains($r[0])) { Write-Output 'MUTANT ANCHOR MISSING'; exit 2 }; [IO.File]::WriteAllText('skmut%M%\save_keep.h', $t.Replace($r[0], $r[1]))" || (set BAD=1 & exit /b 0)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "skmut%M%" "%~dp0save_keep_test.cpp" /Fe:save_keep_mut%M%.exe >nul || (echo mutant %M%: DID NOT BUILD & set BAD=1 & exit /b 0)
.\save_keep_mut%M%.exe >"skmut%M%\out.txt"
set RC=%errorlevel%
rem a mutant counts as caught only when it ran to its summary line and reported failures
findstr /c:" checks, " "skmut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
