@echo off
rem Build the dm trace weak_ptr compaction test (hook\src\trace_prune_core.h: trace_registry=2, trace_client_prune=1) into hook\build\test\tr_vec_test.exe
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 "%~dp0tr_vec_test.cpp" /Fe:tr_vec_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
