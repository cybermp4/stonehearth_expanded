@echo off
rem Build the Lua DLL hook-loader test into native\build\test (needs native\lua51\build\lua-5.1.5.dll: build_lua.cmd):
rem   hookload_test.exe, hookload_static_child.exe (imports lua-5.1.5.dll statically), hookload_fake_hook.dll
rem The child links an import library made here with the name the game's engine imports ("lua-5.1.5.dll"): the one
rem build_lua.cmd writes says "lua-5.1.5" (LIBRARY lua-5.1.5 in lua51.def), which the loader would not find.
rem   fake_engine\stonehearthd.dll (imports lua-5.1.5.dll, like the engine) + hookload_engine_child.exe (imports it): the
rem   hash gate's engine check in the game's load order (hookload_test.cpp, the engine cases)
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
> hookload_lua_imp.def echo LIBRARY "lua-5.1.5.dll"
>> hookload_lua_imp.def echo EXPORTS
>> hookload_lua_imp.def echo   luaL_newstate
>> hookload_lua_imp.def echo   lua_close
lib /nologo /def:hookload_lua_imp.def /out:hookload_lua_imp.lib /machine:x64 || (popd & exit /b 1)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /LD "%~dp0hookload_fake_hook.cpp" /Fe:hookload_fake_hook.dll || (popd & exit /b 1)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 "%~dp0hookload_static_child.cpp" /Fe:hookload_static_child.exe /link hookload_lua_imp.lib || (popd & exit /b 1)
if not exist fake_engine mkdir fake_engine
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 /LD "%~dp0hookload_fake_engine.cpp" /Fo:fake_engine\ /Fe:fake_engine\stonehearthd.dll /link hookload_lua_imp.lib || (popd & exit /b 1)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 "%~dp0hookload_engine_child.cpp" /Fe:hookload_engine_child.exe /link fake_engine\stonehearthd.lib || (popd & exit /b 1)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 "%~dp0hookload_test.cpp" /Fe:hookload_test.exe || (popd & exit /b 1)
popd
echo BUILD OK
