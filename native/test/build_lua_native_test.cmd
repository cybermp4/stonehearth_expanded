@echo off
rem Build native\test\lua_native_test.exe (offline test of native\hook\lua_native.h)
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
pushd "%~dp0"
cl /nologo /std:c++17 /EHsc /O2 /W4 /wd4100 lua_native_test.cpp /Fe:lua_native_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
