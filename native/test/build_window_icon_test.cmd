@echo off
rem Build the window_icon offline test (native\hook\window_icon.h) into native\build\test\window_icon_test.exe
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4505 "%~dp0window_icon_test.cpp" /Fe:window_icon_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
