@echo off
rem Build tools\luarun\luarun.exe (x64, static CRT). Single-threaded compile.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
pushd "%~dp0"
cl /nologo /O2 /MT /EHsc /W3 luarun.cpp /Fe:luarun.exe || (popd & exit /b 1)
popd
echo BUILD OK
