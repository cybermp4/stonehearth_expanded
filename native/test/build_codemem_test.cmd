@echo off
rem Build the W^X code-memory test (native\hook\codemem.h) into native\build\test\codemem_test.exe
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 "%~dp0codemem_test.cpp" /Fe:codemem_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
