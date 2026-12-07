@echo off
rem Build and run the sensor_mt offline test (hook\src\sensor_mt_core.h) plus its mutants, into hook\build\test\.
rem The real header must PASS; every mutant (sensor_mt_mutants.ps1: one deliberate bug each) must FAIL.
rem Run it at below-normal priority: cmd /c "start /belownormal /wait /b cmd /c <full path>\build_sensor_mt_test.cmd"
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul 2>nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
if not exist "%OUT%\smt_mut" mkdir "%OUT%\smt_mut"
pushd "%OUT%"
set CLF=/nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4505
cl %CLF% /I "%HOOK%" "%~dp0sensor_mt_test.cpp" /Fe:sensor_mt_test.exe >nul || (echo the test does not compile & popd & exit /b 1)
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
.\sensor_mt_test.exe || set BAD=1
for %%M in (1 2 3 4 5 6 7 8 9 10 11 12) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (the real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0sensor_mt_mutants.ps1" "%HOOK%" "%OUT%\smt_mut" %M% || (echo mutant %M%: NOT WRITTEN & set BAD=1 & exit /b 0)
rem the mutant's folder first: its sensor_mt_core.h wins, sensor_nochange_core.h comes from hook\src
cl %CLF% /I "%OUT%\smt_mut\mut%M%" /I "%HOOK%" "%~dp0sensor_mt_test.cpp" /Fe:sensor_mt_mut%M%.exe >nul || (echo mutant %M%: DOES NOT COMPILE & set BAD=1 & exit /b 0)
.\sensor_mt_mut%M%.exe >"%OUT%\smt_mut\mut%M%\out.txt" 2>&1
set RC=%errorlevel%
rem a mutant counts as caught only when it ran to its summary line and reported failures
findstr /c:"callback in a Map add: " "%OUT%\smt_mut\mut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN TO THE END ^(rc %RC%^) & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
