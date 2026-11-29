@echo off
rem Build and run the region_probe core offline test (native\hook\region_probe.h, rgpc) into native\build\test\.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /I "%~dp0..\hook" "%~dp0region_probe_test.cpp" /Fe:region_probe_test.exe >nul || (popd & exit /b 1)
rem .\ : this shell may set NoDefaultCurrentDirectoryInExePath
.\region_probe_test.exe
set RC=%errorlevel%
popd
exit /b %RC%
