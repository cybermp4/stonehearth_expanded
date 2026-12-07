@echo off
rem Build the discord_join_flash offline test (hook\src\discord_join_flash.h) into hook\build\test\discord_join_flash_test.exe
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4505 "%~dp0discord_join_flash_test.cpp" /Fe:discord_join_flash_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
