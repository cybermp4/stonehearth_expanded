@echo off
rem Build the platform / wine_safe offline test (hook\src\platform_core.h + platform.h) into hook\build\test\platform_test.exe
rem The exe gets platform_test.manifest (heapType SegmentHeap) merged into its manifest: the test reads it back.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4505 "%~dp0platform_test.cpp" /Fe:platform_test.exe /link /MANIFEST:EMBED /MANIFESTINPUT:"%~dp0platform_test.manifest" || (popd & exit /b 1)
popd
echo BUILD OK
