@echo off
rem Build and run the cpcall_reuse offline test (hook\lua51\src\lapi.c lua_cpcall) plus its mutants, into hook\build\test\.
rem   build_cpcall_reuse_test.cmd [stonehearthd.dll]
rem Needs a finished hook\lua51\build_lua.cmd (our DLL and its .obj files; this script never rebuilds or locks them: the
rem DLL is COPIED into build\test\cpc_dlls\ first, like the dev copy's engine and its original Lua DLL). The original DLL
rem writes the reference transcript; our DLL must give it in modes 0, 1 and 2 and pass the mode-1 checks; every mutant
rem (cpcall_reuse_mutants.ps1: lapi.c with one deliberate bug, linked with the other objects of the same build) must FAIL.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set LUA=%~dp0..\lua51
set ENG=%~1
if "%ENG%"=="" set ENG=C:\Dev\Stonehearth\x64\stonehearthd.dll
if not exist "%LUA%\build\lapi.obj" (echo run hook\lua51\build_lua.cmd first & exit /b 1)
if not exist "%OUT%\cpc_dlls\orig" mkdir "%OUT%\cpc_dlls\orig"
if not exist "%OUT%\cpc_dlls\ours" mkdir "%OUT%\cpc_dlls\ours"
copy /y "%ENG%" "%OUT%\cpc_dlls\stonehearthd.dll" >nul || exit /b 1
copy /y "C:\Dev\Stonehearth\x64\lua-5.1.5.original.dll" "%OUT%\cpc_dlls\orig\lua-5.1.5.dll" >nul || exit /b 1
copy /y "%LUA%\build\lua-5.1.5.dll" "%OUT%\cpc_dlls\ours\lua-5.1.5.dll" >nul || exit /b 1
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996 "%~dp0cpcall_reuse_test.cpp" /Fe:cpcall_reuse_test.exe >nul || (popd & exit /b 1)
set BAD=0
echo == original Lua DLL (reference transcript)
.\cpcall_reuse_test.exe "%OUT%\cpc_dlls\stonehearthd.dll" "%OUT%\cpc_dlls\orig\lua-5.1.5.dll" "%OUT%\cpc_transcript.txt" || set BAD=1
echo == our Lua DLL
.\cpcall_reuse_test.exe "%OUT%\cpc_dlls\stonehearthd.dll" "%OUT%\cpc_dlls\ours\lua-5.1.5.dll" "%OUT%\cpc_transcript.txt" || set BAD=1
for %%M in (1 2 3 4 5) do call :mutant %%M
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (the original's transcript in modes 0 / 1 / 2, mode-1 checks, every mutant fails)
exit /b 0

:mutant
set M=%1
set MD=%OUT%\cpc_mut\mut%M%
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0cpcall_reuse_mutants.ps1" "%LUA%\src" "%OUT%\cpc_mut" %M% || (echo mutant %M%: NOT WRITTEN & set BAD=1 & exit /b 0)
del /q "%MD%\*.obj" "%MD%\lua-5.1.5.dll" 2>nul
for %%O in ("%LUA%\build\*.obj") do if /i not "%%~nxO"=="lapi.obj" copy /y "%%O" "%MD%\" >nul
pushd "%MD%"
cl /nologo /c /TP /EHs /O2 /MT /guard:cf /DNDEBUG /DRADIANT_LUA /DRADIANT_LUA_GCSTATS /DRADIANT_LUA_REGCARDS /DRADIANT_LUA_GCSEPSWEEP /DRADIANT_LUA_GCPREFETCH /DRADIANT_LUA_GENGC /D_CRT_SECURE_NO_WARNINGS /W3 /I "%LUA%\src" lapi.c >nul || (popd & echo mutant %M%: DOES NOT COMPILE & set BAD=1 & exit /b 0)
link /nologo /DLL /DEF:"%LUA%\lua51.def" /OUT:lua-5.1.5.dll /OPT:REF /GUARD:CF *.obj legacy_stdio_float_rounding.obj kernel32.lib >nul || (popd & echo mutant %M%: DOES NOT LINK & set BAD=1 & exit /b 0)
popd
.\cpcall_reuse_test.exe "%OUT%\cpc_dlls\stonehearthd.dll" "%MD%\lua-5.1.5.dll" "%OUT%\cpc_transcript.txt" >"%MD%\out.txt" 2>&1
set RC=%errorlevel%
findstr /c:" checks, " "%MD%\out.txt" >nul || (echo mutant %M%: DID NOT RUN TO THE END ^(rc %RC%^) & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
