; stonehearth_expanded.iss - the per-user setup of Stonehearth Expanded (docs\launcher_design.md section 35), built by
; tools\make_release.ps1 -Steps ...,installer with Inno Setup 7 (ISCC.exe). The zip stays the main download while we are
; unsigned; this setup holds exactly the same staged release folder.
;
; What it does: puts the release folder into %LOCALAPPDATA%\Programs\Stonehearth Expanded (no administrator), adds a Start
; menu entry, an optional desktop shortcut and an Apps & features entry under HKCU, then starts the launcher. The
; launcher's INSTALL / UPDATE stays the ONLY thing that changes the game folder (journaled, hash-checked, the save backup,
; the byte-for-byte uninstall). This setup never writes into the game folder, the saves or Steam's settings.
;
; Defines (ISCC /D...): Stage (required: the staged release folder), AppVersion (required: the machine version),
; DisplayName (the name players see, Product.DisplayName: "1.1"; default the version), NumVersion (x.y.z.0 for
; the file version resource), OutDir, OutName; SignIt (with the compiler's /Sshexp=... sign tool: signs the setup and
; the uninstaller; off while we are unsigned).

#ifndef Stage
  #error Stage is required: ISCC /DStage=<the staged release folder>
#endif
#ifndef AppVersion
  #error AppVersion is required: ISCC /DAppVersion=<the one version>
#endif
#ifndef DisplayName
  #define DisplayName AppVersion
#endif
#ifndef NumVersion
  #define NumVersion "0.0.0.0"
#endif
#ifndef OutDir
  #define OutDir "."
#endif
#ifndef OutName
  #define OutName "StonehearthExpanded-" + AppVersion + "-setup"
#endif

[Setup]
; ONE AppId forever (made once, 2026-11-26): the next setup finds and updates this install
AppId={{DC4177A8-6A39-42E3-8CAD-2FDA685ABC36}
AppName=Stonehearth Expanded
; the name players see ("Stonehearth Expanded Beta 4": the wizard, Apps & features); AppVersion stays the
; machine version (Apps & features' version column, the update logic)
AppVerName=Stonehearth Expanded {#DisplayName}
AppVersion={#AppVersion}
AppPublisher=Stonehearth Expanded
AppPublisherURL=https://github.com/cybermp4/stonehearth_expanded
AppSupportURL=https://github.com/cybermp4/stonehearth_expanded/issues
AppUpdatesURL=https://github.com/cybermp4/stonehearth_expanded/releases
VersionInfoVersion={#NumVersion}
VersionInfoTextVersion={#AppVersion}
VersionInfoProductTextVersion={#AppVersion}
VersionInfoDescription=Stonehearth Expanded setup
; per user, never administrator; no "install for all users" (PrivilegesRequiredOverridesAllowed left empty)
PrivilegesRequired=lowest
; {autopf} is %LOCALAPPDATA%\Programs for a per-user setup
DefaultDirName={autopf}\Stonehearth Expanded
UsePreviousAppDir=yes
DisableDirPage=auto
DefaultGroupName=Stonehearth Expanded
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; what we test on (Inno's default is Windows 7 SP1)
MinVersion=10.0
OutputDir={#OutDir}
OutputBaseFilename={#OutName}
SetupIconFile=..\..\assets\logo\stonehearth_expanded.ico
UninstallDisplayIcon={app}\StonehearthExpanded.exe
UninstallDisplayName=Stonehearth Expanded {#DisplayName}
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
; a launcher still running from {app} is closed (Restart Manager) before its files are replaced
CloseApplications=yes
RestartApplications=no
TimeStampsInUTC=yes
#ifdef SignIt
SignTool=shexp
SignedUninstaller=yes
#endif

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut ""Stonehearth Expanded"""; GroupDescription: "Shortcuts:"

[Files]
; exactly the staged release folder (the launcher checks its payload by its own hashes, payload.json)
Source: "{#Stage}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
; an update over an earlier setup: Inno removes nothing that a newer setup no longer has, so every file a release drops
; is named here, exactly (never a whole folder: {app} can be a folder the player picked on the first install). The
; checks: installer_test -OldSetupExe (the folder after the update = exactly the new release folder).
; Beta 4: the UI host's DXC compiler, left out of the payload (never loaded: the UI page is not a secure context)
Type: files; Name: "{app}\payload\files\x64\stonehearth_expanded\uihost\dxcompiler.dll"
; 1.1.1: the title screen's two link banners, replaced by the link icons (images\link_*.png)
Type: files; Name: "{app}\payload\smod_add\stonehearth\ui\stonehearth_expanded\images\discord_banner.png"
Type: files; Name: "{app}\payload\smod_add\stonehearth\ui\stonehearth_expanded\images\kofi_banner.png"

[Icons]
; both start the setup's copy: the one the next setup updates, with the release payload (so it shows UPDATE). The
; launcher treats a shortcut to it as its own (AppContext_.SetupFolder).
Name: "{group}\Stonehearth Expanded"; Filename: "{app}\StonehearthExpanded.exe"; WorkingDir: "{app}"; Comment: "Start Stonehearth with Stonehearth Expanded"
Name: "{userdesktop}\Stonehearth Expanded"; Filename: "{app}\StonehearthExpanded.exe"; WorkingDir: "{app}"; Comment: "Start Stonehearth with Stonehearth Expanded"; Tasks: desktopicon

[Run]
; the hand-over: the launcher finds the game and shows INSTALL or UPDATE, as from the zip (not in a silent setup)
Filename: "{app}\StonehearthExpanded.exe"; WorkingDir: "{app}"; Description: "Start Stonehearth Expanded (it installs into your Stonehearth game)"; Flags: postinstall nowait skipifsilent
; Launcher 1.1's update hand-over (launcher\src\SelfUpdate.cs): the old launcher runs this setup silently with
; /SELFUPDATE=1 /GAME=<game folder> and closes; the new launcher then starts and updates the game (save backup first)
Filename: "{app}\StonehearthExpanded.exe"; Parameters: "--game ""{param:GAME|}"" --self-update {#AppVersion}"; WorkingDir: "{app}"; Flags: nowait; Check: SelfUpdateHandOver

[Code]
// the update hand-over's start (see [Run]): only when the old launcher ran this setup for it, with the game folder
function SelfUpdateHandOver(): Boolean;
begin
  Result := (ExpandConstant('{param:SELFUPDATE|0}') = '1') and (ExpandConstant('{param:GAME|}') <> '') and DirExists(ExpandConstant('{param:GAME|}'));
end;

// Uninstall: the game is never changed silently. Asked first (not in a silent uninstall): Yes opens the launcher on its
// Uninstall page and waits for it (the player confirms there; every game file goes back byte for byte); No removes only
// this program, and the launcher inside the game folder can still uninstall it later.
function InitializeUninstall(): Boolean;
var
  Exe: String;
  ResultCode: Integer;
begin
  Result := True;
  Exe := ExpandConstant('{app}\StonehearthExpanded.exe');
  if (not UninstallSilent()) and FileExists(Exe) then begin
    if MsgBox('Also take Stonehearth Expanded out of your Stonehearth game?' + #13#10#13#10 +
              'Yes opens the launcher on its Uninstall page. It puts every game file back exactly as it was; you confirm there.' + #13#10#13#10 +
              'No removes only this program. The game keeps Stonehearth Expanded, and the launcher in the game folder can uninstall it later.',
              mbConfirmation, MB_YESNO) = IDYES then
      Exec(Exe, '--page uninstall', ExpandConstant('{app}'), SW_SHOWNORMAL, ewWaitUntilTerminated, ResultCode);
  end;
end;
