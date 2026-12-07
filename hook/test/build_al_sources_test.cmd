@echo off
rem Build and run the al_sources offline test (hook\src\al_sources_core.h) plus its mutants, into hook\build\test\.
rem   build_al_sources_test.cmd [openal32.dll]
rem Default: the dev copy's C:\Dev\Stonehearth\x64\openal32.dll (OpenAL Soft 1.15.1), COPIED three times into
rem build\test\als_dlls\ (openal32_a / _b / _c: separate module instances) so the test never loads the dev copy's own
rem file. The test opens OpenAL's null output (no sound device) and writes only under %TEMP%.
rem The real header must PASS; every mutant (al_sources_mutants.ps1: one deliberate bug each) must FAIL.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
if not exist "%OUT%\als_dlls" mkdir "%OUT%\als_dlls"
set AL=%~1
if "%AL%"=="" set AL=C:\Dev\Stonehearth\x64\openal32.dll
for %%C in (a b c) do copy /y "%AL%" "%OUT%\als_dlls\openal32_%%C.dll" >nul || exit /b 1
pushd "%OUT%"
set CLF=/nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100
cl %CLF% /I "%HOOK%" "%~dp0al_sources_test.cpp" /Fe:al_sources_test.exe >nul || (popd & exit /b 1)
set BAD=0
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
.\al_sources_test.exe "%OUT%\als_dlls" || set BAD=1
for %%M in (1 2 3 4 5 6 7) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes, every mutant fails)
exit /b 0

:mutant
set M=%1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0al_sources_mutants.ps1" "%HOOK%" "%OUT%\als_mut" %M% || (echo mutant %M%: NOT WRITTEN & set BAD=1 & exit /b 0)
cl %CLF% /I "%OUT%\als_mut\mut%M%" /I "%HOOK%" "%~dp0al_sources_test.cpp" /Fe:al_sources_mut%M%.exe >nul || (echo mutant %M%: DOES NOT COMPILE & set BAD=1 & exit /b 0)
.\al_sources_mut%M%.exe "%OUT%\als_dlls" >"%OUT%\als_mut\mut%M%\out.txt" 2>&1
set RC=%errorlevel%
rem a mutant counts as caught only when it ran to its summary line and reported failures
findstr /c:" checks, " "%OUT%\als_mut\mut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN TO THE END ^(rc %RC%^) & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
