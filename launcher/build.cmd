@echo off
rem Build the Stonehearth Expanded launcher into launcher\build\ (docs\launcher_design.md):
rem   StonehearthExpanded.exe  C# / .NET Framework 4.8 WinForms (Roslyn csc from VS 18, 4.8 reference assemblies)
rem   shexp_payload.exe        dev tool: builds a payload folder (not shipped)
rem Default: DEV build: refuses the folders named in launcher\dev_local.ini (protect=: this PC's live Steam library; the
rem file is not in the repo, see dev_local.example.ini; without it there is no dev build). "build.cmd release" defines
rem SHEXP_RELEASE (no dev folders; SHEXP_PROTECT still applies); build it only for a release, with the user's OK.
setlocal
set ROOT=%~dp0
set OUT=%ROOT%build
set DEF=
set CDEF=
set GENREL=
rem a release build goes to its own folder (the tests only ever use launcher\build and refuse a release exe:
rem StonehearthExpanded.exe --version prints "<version> release")
if /i "%~1"=="release" (set DEF=/define:SHEXP_RELEASE& set CDEF=/DSHEXP_RELEASE& set GENREL=-Release& set OUT=%ROOT%build_release& echo RELEASE build into build_release)
if not exist "%OUT%" mkdir "%OUT%"
rem the dev build's protected folders (DevProtect.cs, dev_protect.h) from launcher\dev_local.ini; fails closed
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\gen_dev_protect.ps1" -Out "%OUT%\gen" %GENREL% || exit /b 1
set CSC="C:\Program Files\Microsoft Visual Studio\18\Community\MSBuild\Current\Bin\Roslyn\csc.exe"
set REF=C:\Program Files (x86)\Reference Assemblies\Microsoft\Framework\.NETFramework\v4.8
set REFS=/reference:"%REF%\System.dll" /reference:"%REF%\System.Core.dll" /reference:"%REF%\System.Drawing.dll" ^
 /reference:"%REF%\System.Windows.Forms.dll" /reference:"%REF%\System.IO.Compression.dll" /reference:"%REF%\System.IO.Compression.FileSystem.dll" ^
 /reference:"%REF%\System.Web.Extensions.dll" /reference:"%REF%\System.Management.dll" /reference:"%REF%\Microsoft.CSharp.dll" ^
 /reference:"%REF%\mscorlib.dll" /reference:"%REF%\Facades\System.Runtime.dll"
rem /pathmap: the exes keep no build path (the PDB path in their debug entry and source paths read launcher\...; the payload
rem tool's --scan-personal checks them)
set CSOPT=/nologo /noconfig /nostdlib+ /langversion:latest /optimize+ /debug:portable /platform:anycpu /deterministic+ /warn:4 /nowarn:1591,1701 "/pathmap:%ROOT:~0,-1%=launcher" %DEF%

rem the launcher's translations (release item 13; launcher\src\Lang.cs, docs\translation.md "The launcher"): every
rem launcher\lang\<code>.txt but en.txt (the English is in the code) is embedded as ShExp.lang.<code>.txt
set LANGRES=
for %%F in ("%ROOT%lang\*.txt") do if /i not "%%~nF"=="en" call set LANGRES=%%LANGRES%% /resource:"%%~fF",ShExp.lang.%%~nF.txt
rem the banner picture is embedded (user 2026-11-23; assets\launcher\README.md): GameAssets reads ShExp.banner_town.jpg
rem our icon (user, beta 2: assets\logo\stonehearth_expanded.ico): the exe's Win32 icon (Explorer, the desktop shortcut)
rem and ShExp.app.ico (ExeIcon.cs: the window's icon, the lower-memory copy's icon)
rem and the main page's link icons ShExp.link_NAME.png (assets\links, tools\make_link_icons.ps1: the marks in their logos' colours, user 2026-12-14)
%CSC% %CSOPT% /target:winexe /win32manifest:"%ROOT%src\app.manifest" /win32icon:"%ROOT%..\assets\logo\stonehearth_expanded.ico" /resource:"%ROOT%..\assets\launcher\banner_town.jpg",ShExp.banner_town.jpg /resource:"%ROOT%..\assets\links\steam.png",ShExp.link_steam.png /resource:"%ROOT%..\assets\links\discord.png",ShExp.link_discord.png /resource:"%ROOT%..\assets\links\github.png",ShExp.link_github.png /resource:"%ROOT%..\assets\links\kofi.png",ShExp.link_kofi.png /resource:"%ROOT%..\assets\logo\stonehearth_expanded.ico",ShExp.app.ico %LANGRES% /out:"%OUT%\StonehearthExpanded.exe" %REFS% "%ROOT%src\*.cs" "%OUT%\gen\DevProtect.cs" || exit /b 1
copy /y "%ROOT%src\App.config" "%OUT%\StonehearthExpanded.exe.config" >nul
%CSC% %CSOPT% /target:exe /out:"%OUT%\shexp_payload.exe" %REFS% "%ROOT%tools\PayloadTool.cs" "%ROOT%src\Util.cs" "%ROOT%src\Known.cs" "%ROOT%src\LineDiff.cs" "%ROOT%src\SmodPatcher.cs" "%ROOT%src\Model.cs" "%ROOT%src\SegHeap.cs" "%ROOT%src\Platform.cs" "%ROOT%src\SmodGen.cs" "%ROOT%src\GenFont.cs" "%ROOT%src\Lang.cs" "%OUT%\gen\DevProtect.cs" || exit /b 1
rem (no native starter since beta 3, A2: the launcher starts the game itself, our Lua DLL loads the hook; a stale
rem shexp_start.exe from an older build is removed so no test or package picks it up)
if exist "%OUT%\shexp_start.exe" del /q "%OUT%\shexp_start.exe"
echo built: %OUT%
