@echo off
rem Build the sound cache cap test (native\hook\sound_cache.h, SNDC_TEST core only) into native\build\test\sound_cache_test.exe
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 "%~dp0sound_cache_test.cpp" /Fe:sound_cache_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
