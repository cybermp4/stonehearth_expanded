@echo off
rem Build heap_kind_test.exe (no heap manifest) and heap_kind_test_seg.exe (the segment-heap manifest of tools\segheap.ps1)
rem into native\build\test, then run both: native\build\test\heap_kind_test.exe NT, heap_kind_test_seg.exe segment.
setlocal
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
set OUT=%~dp0..\build\test
if not exist "%OUT%" mkdir "%OUT%"
pushd "%OUT%"
> heap_kind_seg.manifest echo ^<?xml version="1.0" encoding="UTF-8" standalone="yes"?^>
>> heap_kind_seg.manifest echo ^<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0"^>
>> heap_kind_seg.manifest echo   ^<application xmlns="urn:schemas-microsoft-com:asm.v3"^>^<windowsSettings^>
>> heap_kind_seg.manifest echo     ^<heapType xmlns="http://schemas.microsoft.com/SMI/2020/WindowsSettings"^>SegmentHeap^</heapType^>
>> heap_kind_seg.manifest echo   ^</windowsSettings^>^</application^>
>> heap_kind_seg.manifest echo ^</assembly^>
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 "%~dp0heap_kind_test.cpp" /Fe:heap_kind_test.exe || (popd & exit /b 1)
cl /nologo /std:c++17 /EHsc /MT /O2 /W4 "%~dp0heap_kind_test.cpp" /Fe:heap_kind_test_seg.exe /link /MANIFEST:EMBED /MANIFESTINPUT:heap_kind_seg.manifest || (popd & exit /b 1)
popd
echo BUILD OK
