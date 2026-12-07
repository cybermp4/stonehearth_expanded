@echo off
rem Build and run the audio_probe offline test (hook\src\audio_probe_core.h) plus its mutants, into hook\build\test\.
rem   build_audio_probe_test.cmd [openal32.dll]
rem Default: the dev copy's C:\Dev\Stonehearth\x64\openal32.dll (OpenAL Soft 1.15.1), COPIED into build\test\aup_dlls\
rem first so the test never loads the dev copy's own file. The test opens OpenAL's null output (no sound device).
rem The real header must PASS; every mutant (audio_probe_mutants.ps1: one deliberate bug each) must FAIL.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
if not exist "%OUT%\aup_dlls" mkdir "%OUT%\aup_dlls"
set AL=%~1
if "%AL%"=="" set AL=C:\Dev\Stonehearth\x64\openal32.dll
copy /y "%AL%" "%OUT%\aup_dlls\openal32.dll" >nul || exit /b 1
pushd "%OUT%"
set CLF=/nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100
cl %CLF% /I "%HOOK%" "%~dp0audio_probe_test.cpp" /Fe:audio_probe_test.exe >nul || (popd & exit /b 1)
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
.\audio_probe_test.exe "%OUT%\aup_dlls\openal32.dll" || set BAD=1
for %%M in (1 2 3 4 5 6 7 8 9 10) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0audio_probe_mutants.ps1" "%HOOK%" "%OUT%\aup_mut" %M% || (echo mutant %M%: NOT WRITTEN & set BAD=1 & exit /b 0)
cl %CLF% /I "%OUT%\aup_mut\mut%M%" "%~dp0audio_probe_test.cpp" /Fe:audio_probe_mut%M%.exe >nul || (echo mutant %M%: DOES NOT COMPILE & set BAD=1 & exit /b 0)
.\audio_probe_mut%M%.exe "%OUT%\aup_dlls\openal32.dll" >"%OUT%\aup_mut\mut%M%\out.txt" 2>&1
set RC=%errorlevel%
rem a mutant counts as caught only when it ran to its summary line and reported failures
findstr /c:" checks, " "%OUT%\aup_mut\mut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN TO THE END ^(rc %RC%^) & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
