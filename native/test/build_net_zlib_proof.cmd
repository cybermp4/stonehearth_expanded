@echo off
rem Build and run the net_zlib_level proof (native\test\net_zlib_proof.cpp) on a net_probe capture.
rem Usage: build_net_zlib_proof.cmd <net_frames.bin> [stonehearthd.dll]
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4996 "%~dp0net_zlib_proof.cpp" /Fe:net_zlib_proof.exe >nul || (popd & exit /b 1)
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
.\net_zlib_proof.exe %*
set RC=%errorlevel%
popd
exit /b %RC%
