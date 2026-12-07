@echo off
rem Build and run the join zlib benchmark (hook\test\join_zlib_bench.cpp).
rem Usage: build_join_zlib_bench.cmd <server_state.bin> <stonehearthd.dll COPY> [net_frames.bin]
rem Map a COPY of the engine DLL, never the dev copy's own (a mapped image locks the file for bench_run's restores).
rem Output dir: %JZB_OUT% if set, else hook\build\test.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%JZB_OUT%
if "%OUT%"=="" set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996 "%~dp0join_zlib_bench.cpp" /Fe:join_zlib_bench.exe >nul || (popd & exit /b 1)
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
.\join_zlib_bench.exe %*
set RC=%errorlevel%
popd
exit /b %RC%
