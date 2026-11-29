@echo off
rem Build the open_url offline test (native\hook\open_url.h) into native\build\test\open_url_test.exe
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4505 "%~dp0open_url_test.cpp" /Fe:open_url_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
