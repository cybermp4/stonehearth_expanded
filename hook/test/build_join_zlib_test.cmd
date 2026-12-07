@echo off
rem Build and run the join_zlib_level offline test (hook\src\join_zlib.h) plus its mutants, into hook\build\test\.
rem   build_join_zlib_test.cmd <stonehearthd.dll COPY> [server_state.bin net_frames.bin]
rem Map a COPY of the engine DLL, never the dev copy's own (a mapped image locks the file for bench_run's restores).
rem Without the two data files the payload is synthetic. The real header must PASS (default size); every mutant
rem (join_zlib_mutants.ps1: one deliberate bug each, run with --quick) must FAIL. Run it at below-normal priority.
setlocal
if "%~1"=="" (echo usage: build_join_zlib_test.cmd ^<stonehearthd.dll COPY^> [server_state.bin net_frames.bin] & exit /b 2)
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
set ARGS=%*
if not exist "%OUT%\jz_mut" mkdir "%OUT%\jz_mut"
pushd "%OUT%"
set CLF=/nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996
cl %CLF% /I "%HOOK%" "%~dp0join_zlib_test.cpp" /Fe:join_zlib_test.exe >nul || (popd & exit /b 1)
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
.\join_zlib_test.exe %ARGS% || set BAD=1
for %%M in (1 2 3 4 5 6 7 8 9 10 11) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0join_zlib_mutants.ps1" "%HOOK%" "%OUT%\jz_mut" %M% || (echo mutant %M%: NOT WRITTEN & set BAD=1 & exit /b 0)
cl %CLF% /I "%OUT%\jz_mut\mut%M%" "%~dp0join_zlib_test.cpp" /Fe:join_zlib_mut%M%.exe >nul || (echo mutant %M%: DOES NOT COMPILE & set BAD=1 & exit /b 0)
.\join_zlib_mut%M%.exe %ARGS% --quick >"%OUT%\jz_mut\mut%M%\out.txt" 2>&1
set RC=%errorlevel%
rem a mutant counts as caught only when it ran to its summary line and reported failures
findstr /c:" checks, " "%OUT%\jz_mut\mut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN TO THE END ^(rc %RC%^) & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
