@echo off
rem Build native\test\discord_core_test.exe (offline test of native\hook\discord_core.h, fake Discord pipe) into native\build\discord\
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\discord
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4505 "%~dp0discord_core_test.cpp" /Fe:discord_core_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
