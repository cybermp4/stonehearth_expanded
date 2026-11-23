@echo off
rem Build native\test\names_core_test.exe (offline test of native\hook\names_core.h + names_file.h) into native\build\names\
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\names
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4505 "%~dp0names_core_test.cpp" /Fe:names_core_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
