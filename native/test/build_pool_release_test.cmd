@echo off
rem Build the luabind holder-pool chunk release test (native\hook\pool_release.h, PRC_TEST core only) into native\build\test\pool_release_test.exe
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 "%~dp0pool_release_test.cpp" /Fe:pool_release_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
