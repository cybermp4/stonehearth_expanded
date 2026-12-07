@echo off
rem Build and run the lb_census offline test (hook\src\lb_census.h) into hook\build\test\.
rem   build_lb_census_test.cmd [stonehearthd.dll] [lua-5.1.5.dll ...]
rem Defaults: the dev copy's engine (C:\Dev\Stonehearth\x64\stonehearthd.dll, TDS 0x5C33BC76) and both Lua DLLs there
rem (lua-5.1.5.original.dll and our build lua-5.1.5.dll). All are COPIED into build\test\lbc_dlls\ first, so the test never
rem maps or locks the dev copy's own files.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%\lbc_dlls\orig" mkdir "%OUT%\lbc_dlls\orig"
if not exist "%OUT%\lbc_dlls\ours" mkdir "%OUT%\lbc_dlls\ours"
if not exist "%OUT%\lbc_tmp" mkdir "%OUT%\lbc_tmp"
set ENG=%~1
if "%ENG%"=="" set ENG=C:\Dev\Stonehearth\x64\stonehearthd.dll
copy /y "%ENG%" "%OUT%\lbc_dlls\stonehearthd.dll" >nul || exit /b 1
if "%~2"=="" (
  copy /y "C:\Dev\Stonehearth\x64\lua-5.1.5.original.dll" "%OUT%\lbc_dlls\orig\lua-5.1.5.dll" >nul || exit /b 1
  copy /y "C:\Dev\Stonehearth\x64\lua-5.1.5.dll" "%OUT%\lbc_dlls\ours\lua-5.1.5.dll" >nul || exit /b 1
) else (
  copy /y "%~2" "%OUT%\lbc_dlls\ours\lua-5.1.5.dll" >nul || exit /b 1
)
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996 /I "%~dp0..\src" "%~dp0lb_census_test.cpp" /Fe:lb_census_test.exe >nul || (popd & exit /b 1)
set RC=0
for %%D in (orig ours) do (
  if exist "lbc_dlls\%%D\lua-5.1.5.dll" (
    echo == Lua DLL: %%D
    del /q lbc_tmp\* 2>nul
    rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
    .\lb_census_test.exe "%OUT%\lbc_dlls\stonehearthd.dll" "%OUT%\lbc_dlls\%%D\lua-5.1.5.dll" "%OUT%\lbc_tmp" || set RC=1
  )
)
popd
exit /b %RC%
