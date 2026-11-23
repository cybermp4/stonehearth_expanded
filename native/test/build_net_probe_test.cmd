@echo off
rem Build and run the net_probe core offline test (native\hook\net_probe_core.h) into native\build\test\.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "%~dp0..\hook" "%~dp0net_probe_test.cpp" /Fe:net_probe_test.exe >nul || (popd & exit /b 1)
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
.\net_probe_test.exe
set RC=%errorlevel%
popd
exit /b %RC%
