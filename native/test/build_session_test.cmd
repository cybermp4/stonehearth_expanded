@echo off
rem Build the session_file offline test (native\hook\session.h) into native\build\test: session_test.exe + session_test_dll.dll
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4505 /LD "%~dp0session_test_dll.cpp" /Fe:session_test_dll.dll || (popd & exit /b 1)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /wd4100 /wd4505 "%~dp0session_test.cpp" /Fe:session_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
