@echo off
rem Build ShUiHost.exe (CEF 156 out-of-process UI host) into native\build\uihost\
rem   build_uihost.cmd          build (wrapper lib only if missing)
rem   build_uihost.cmd wrapper  rebuild libcef_dll_wrapper.lib too
rem Env MP=<n> sets parallel compile jobs (default 1: other sessions run benchmarks).
rem Control Flow Guard (/guard:cf, also the wrapper lib) and CET shadow-stack compatible (/CETCOMPAT), like CEF's own
rem binaries; checked with dumpbin after the link. A wrapper lib from before /guard:cf (no libcef_dll_wrapper.guardcf
rem stamp next to it) is rebuilt.
setlocal enabledelayedexpansion
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set ROOT=%~dp0
for /d %%D in ("%ROOT%..\..\third_party\cef_156\sdk\cef_binary_*") do set CEF=%%~fD
if not defined CEF (echo CEF 156 SDK missing under third_party\cef_156\sdk & exit /b 1)
if not defined MP set MP=1
set OUT=%ROOT%..\build\uihost
if not exist "%OUT%" mkdir "%OUT%"

set DEFS=/DWIN32 /D_WIN32 /D_WINDOWS /DUNICODE /D_UNICODE /DWINVER=0x0A00 /D_WIN32_WINNT=0x0A00 /DNTDDI_VERSION=NTDDI_WIN10_FE /DNOMINMAX /DWIN32_LEAN_AND_MEAN /D_HAS_EXCEPTIONS=0 /D__STDC_CONSTANT_MACROS /D__STDC_FORMAT_MACROS /DNDEBUG /D_NDEBUG
for %%R in ("%ROOT%..\..") do set REPO=%%~fR
set CFLAGS=/nologo /c /std:c++20 /MT /O2 /Ob2 /Gy /GF /GR- /utf-8 /Zi /Brepro /guard:cf /d1trimfile:%REPO%\ /MP%MP% %DEFS% /I "%CEF%"

if "%1"=="wrapper" if exist "%OUT%\libcef_dll_wrapper.lib" del "%OUT%\libcef_dll_wrapper.lib"
if exist "%OUT%\libcef_dll_wrapper.lib" if not exist "%OUT%\libcef_dll_wrapper.guardcf" (
  echo [wrapper] libcef_dll_wrapper.lib is from before /guard:cf: rebuilding it
  del "%OUT%\libcef_dll_wrapper.lib"
)
if not exist "%OUT%\libcef_dll_wrapper.lib" (
  echo [wrapper] compiling libcef_dll_wrapper ^(MP=%MP%^)
  if exist "%OUT%\wrapper" rmdir /s /q "%OUT%\wrapper"
  for %%S in (. base cpptoc cpptoc\test cpptoc\views ctocpp ctocpp\test ctocpp\views wrapper) do (
    set SUB=%%S
    set SUB=!SUB:\=_!
    set SUB=!SUB:.=root!
    mkdir "%OUT%\wrapper\!SUB!" 2>nul
    cl %CFLAGS% /W0 /DWRAPPING_CEF_SHARED /Fd"%OUT%\wrapper\wrapper.pdb" /Fo"%OUT%\wrapper\!SUB!\\" "%CEF%\libcef_dll\%%S\*.cc" >"%OUT%\wrapper\!SUB!.log" || (type "%OUT%\wrapper\!SUB!.log" & exit /b 1)
  )
  set WRAP_LIB=1
)
if defined WRAP_LIB (
  if exist "%OUT%\wrapper\objs.rsp" del "%OUT%\wrapper\objs.rsp"
  for /r "%OUT%\wrapper" %%O in (*.obj) do echo "%%O">>"%OUT%\wrapper\objs.rsp"
  lib /nologo /OUT:"%OUT%\libcef_dll_wrapper.lib" @"%OUT%\wrapper\objs.rsp" || exit /b 1
  echo /guard:cf>"%OUT%\libcef_dll_wrapper.guardcf"
)

echo [host] compiling ShUiHost
pushd "%OUT%"
cl %CFLAGS% /W4 /wd4100 /wd4127 /wd4244 /wd4324 /wd4505 /Fd"%OUT%\shuihost.pdb" /Fo"%OUT%\\" ^
  "%ROOT%main.cpp" "%ROOT%host_client.cpp" "%ROOT%file_backend.cpp" "%ROOT%zip_archive.cpp" ^
  "%ROOT%input_win.cpp" "%ROOT%preview_window.cpp" "%ROOT%pipe_bridge.cpp" "%ROOT%gpu_publisher.cpp" || (popd & exit /b 1)
link /nologo /OUT:"%OUT%\ShUiHost.exe" /SUBSYSTEM:WINDOWS /DEBUG /Brepro /PDBALTPATH:%%_PDB%% /OPT:REF /OPT:ICF /STACK:0x800000 /GUARD:CF /CETCOMPAT ^
  /MANIFEST:EMBED /MANIFESTINPUT:"%ROOT%shuihost.manifest" ^
  main.obj host_client.obj file_backend.obj zip_archive.obj input_win.obj preview_window.obj pipe_bridge.obj gpu_publisher.obj ^
  "%OUT%\libcef_dll_wrapper.lib" "%CEF%\Release\libcef.lib" ^
  user32.lib gdi32.lib msimg32.lib ole32.lib windowscodecs.lib shell32.lib psapi.lib advapi32.lib ^
  comctl32.lib shlwapi.lib ws2_32.lib || (popd & exit /b 1)
popd
dumpbin /nologo /headers "%OUT%\ShUiHost.exe" | findstr /c:"Control Flow Guard" >nul || (echo ShUiHost.exe has no Control Flow Guard & exit /b 1)
dumpbin /nologo /headers "%OUT%\ShUiHost.exe" | findstr /c:"CET compatible" >nul || (echo ShUiHost.exe is not CET compatible & exit /b 1)

rem CEF runtime next to the exe (only en-US locale). Without dxcompiler.dll (25 MB): WebGPU's optional DXC shader compiler,
rem which the UI never loads: the http://radiant page is not a secure context, so it has no navigator.gpu (and Dawn
rem would fall back to FXC = d3dcompiler_47.dll, which stays). One left in the folder by an older build is removed, so
rem dev runs match what players get (docs\ui_host.md "Binary hardening").
for %%F in ("%CEF%\Release\*.dll" "%CEF%\Release\*.bin" "%CEF%\Release\*.json" "%CEF%\Resources\*.pak" "%CEF%\Resources\icudtl.dat") do (
  if /i not "%%~nxF"=="dxcompiler.dll" if not exist "%OUT%\%%~nxF" copy /y "%%~fF" "%OUT%\" >nul
)
if exist "%OUT%\dxcompiler.dll" del "%OUT%\dxcompiler.dll" || (echo dxcompiler.dll in %OUT% could not be removed & exit /b 1)
if not exist "%OUT%\locales" mkdir "%OUT%\locales"
if not exist "%OUT%\locales\en-US.pak" copy /y "%CEF%\Resources\locales\en-US.pak" "%OUT%\locales\" >nul
copy /y "%ROOT%mock_calls.json" "%OUT%\" >nul
echo BUILD OK: %OUT%\ShUiHost.exe

rem Bridge test (stand-in for the game; no CEF): native\build\uihost\bridge_test.exe
pushd "%OUT%"
cl /nologo /std:c++20 /MT /O2 /EHsc /W4 /wd4100 /utf-8 /Zi /DUNICODE /D_UNICODE /DNOMINMAX "%ROOT%test\bridge_test.cpp" /Fe:"%OUT%\bridge_test.exe" /Fd"%OUT%\bridge_test.pdb" /link /DEBUG user32.lib gdi32.lib msimg32.lib ole32.lib windowscodecs.lib shell32.lib opengl32.lib d3d11.lib dxgi.lib || (popd & exit /b 1)
popd
echo BRIDGE TEST OK
