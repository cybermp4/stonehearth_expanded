@echo off
rem Build and run the lua_encode_fast offline test (hook\src\lua_encode.h) plus its mutants, into hook\build\test\.
rem   build_lua_encode_test.cmd [stonehearthd.dll] [our lua-5.1.5.dll] [the original lua-5.1.5.dll]
rem Defaults: the copies already in build\test\senc_dlls\ when they are there, else the dev copy's engine
rem (C:\Dev\Stonehearth\x64\stonehearthd.dll, TDS 0x5C33BC76), the original Lua DLL there (x64\lua-5.1.5.original.dll)
rem and the dev copy's Lua DLL (x64\lua-5.1.5.dll = the game's). They are COPIED into build\test\senc_dlls\ first, so the
rem test never maps or locks the dev copy's own files. The real header must PASS with both Lua DLLs; every mutant
rem (lua_encode_mutants.ps1: one deliberate bug each) must FAIL (run with our Lua DLL).
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
set HOOK=%~dp0..\src
set DLLS=%OUT%\senc_dlls
if not exist "%DLLS%\orig" mkdir "%DLLS%\orig"
if not exist "%DLLS%\ours" mkdir "%DLLS%\ours"
set ENG=%~1
if "%ENG%"=="" if not exist "%DLLS%\stonehearthd.dll" set ENG=C:\Dev\Stonehearth\x64\stonehearthd.dll
set OURS=%~2
if "%OURS%"=="" if not exist "%DLLS%\ours\lua-5.1.5.dll" set OURS=C:\Dev\Stonehearth\x64\lua-5.1.5.dll
set ORIG=%~3
if "%ORIG%"=="" if not exist "%DLLS%\orig\lua-5.1.5.dll" set ORIG=C:\Dev\Stonehearth\x64\lua-5.1.5.original.dll
if not "%ENG%"=="" copy /y "%ENG%" "%DLLS%\stonehearthd.dll" >nul || exit /b 1
if not "%ORIG%"=="" copy /y "%ORIG%" "%DLLS%\orig\lua-5.1.5.dll" >nul || exit /b 1
if not "%OURS%"=="" copy /y "%OURS%" "%DLLS%\ours\lua-5.1.5.dll" >nul || exit /b 1
pushd "%OUT%"
set CLF=/nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996
cl %CLF% /I "%HOOK%" "%~dp0lua_encode_test.cpp" /Fe:lua_encode_test.exe >"%OUT%\lua_encode_cl.txt" 2>&1 || (type "%OUT%\lua_encode_cl.txt" & popd & exit /b 1)
set BAD=0
for %%D in (orig ours) do (
  echo == Lua DLL: %%D
  rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
  .\lua_encode_test.exe "%DLLS%\stonehearthd.dll" "%DLLS%\%%D\lua-5.1.5.dll" || set BAD=1
)
if "%LENC_NO_MUTANTS%"=="1" goto done
rem the mutants only need the checks: timing loops 100x shorter
set LENC_QUICK=1
for %%M in (1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29) do call :mutant %%M
:done
popd
if %BAD%==1 (echo RESULT: FAIL & exit /b 1)
echo RESULT: PASS (real header passes with both Lua DLLs, every mutant fails)
exit /b 0

:mutant
set M=%1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0lua_encode_mutants.ps1" "%HOOK%" "%OUT%\senc_mut" %M% || (echo mutant %M%: NOT WRITTEN & set BAD=1 & exit /b 0)
cl %CLF% /I "%OUT%\senc_mut\mut%M%" "%~dp0lua_encode_test.cpp" /Fe:lua_encode_mut%M%.exe >nul || (echo mutant %M%: DOES NOT COMPILE & set BAD=1 & exit /b 0)
.\lua_encode_mut%M%.exe "%DLLS%\stonehearthd.dll" "%DLLS%\ours\lua-5.1.5.dll" >"%OUT%\senc_mut\mut%M%\out.txt" 2>&1
set RC=%errorlevel%
rem a mutant counts as caught only when it ran to its summary line and reported failures
findstr /c:" checks, " "%OUT%\senc_mut\mut%M%\out.txt" >nul || (echo mutant %M%: DID NOT RUN TO THE END ^(rc %RC%^) & set BAD=1 & exit /b 0)
if "%RC%"=="1" (echo mutant %M%: FAILS as it should) else (echo mutant %M%: PASSED - the test misses it & set BAD=1)
exit /b 0
