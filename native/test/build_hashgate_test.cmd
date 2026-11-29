@echo off
rem Build the Lua DLL hash-gate test (native\lua51\src\lradiant_hookload.c with LHL_TEST) into native\build\test\hashgate_test.exe
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W3 "%~dp0hashgate_test.cpp" /Fe:hashgate_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
