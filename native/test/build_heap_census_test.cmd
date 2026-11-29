@echo off
rem Build native\test\heap_census_test.exe (offline test of the lua dll's radiant_heapcensus, native\lua51\src\lradiant_census.c)
rem Run: heap_census_test.exe <a COPY of native\lua51\build\lua-5.1.5.dll>
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
pushd "%~dp0"
cl /nologo /std:c++17 /EHsc /O2 /W4 /wd4100 heap_census_test.cpp /Fe:heap_census_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
