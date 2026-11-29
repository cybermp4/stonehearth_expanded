@echo off
rem Build the shared-geometry cache test (native\hook\geo_cache.h, GEOC_TEST core only) into native\build\test\geo_cache_test.exe
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 "%~dp0geo_cache_test.cpp" /Fe:geo_cache_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
