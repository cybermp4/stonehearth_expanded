@echo off
rem Build the T0 Discord probe + its offline fake server (docs\discord_presence.md section 11) into native\build\discord\
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\discord
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 "%~dp0discord_ipc_probe.cpp" /Fe:discord_ipc_probe.exe || (popd & exit /b 1)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 "%~dp0discord_fake_server.cpp" /Fe:discord_fake_server.exe || (popd & exit /b 1)
popd
echo BUILD OK
