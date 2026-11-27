# launcher\test\gui_test.ps1 - clicks the REAL launcher window's buttons (the user's 2026-11-22 manual run found that no
# mouse click worked: every scripted test had used --cli). No game, no Steam: the window runs with SHEXP_TEST_NO_GAME=1
# (dev builds only), so PLAY / Play without Expanded go through every check and stop just before Steam and the game.
# Works only in -Work: a FAKE game folder made from -Source (a scratch copy of the stock files, read only), the launcher
# installed there with --cli, then its installed window (<fake game>\stonehearth_expanded\StonehearthExpanded.exe) is started and clicked.
# Clicks are window messages to that window (PostMessage WM_LBUTTONDOWN, 250 ms, WM_LBUTTONUP): the user's own mouse is
# not moved, but the window does show on screen for a few seconds, so this is only run when nobody is playing.
# What a click did is read back from the window's launcher.log ("window page: ...", "start: ...").
#   powershell -File launcher\test\gui_test.ps1 -Work <scratch dir> -Source <scratch copy of the stock files> [-Bin <build>]
param([Parameter(Mandatory)] [string] $Work,
      [Parameter(Mandatory)] [string] $Source,
      [string] $Bin,
      [switch] $SafeOnly,   # only the window's close button (an OLD build has no SHEXP_TEST_NO_GAME: PLAY / Enter there could start the game)
      [string] $Hook = 'C:\Dev\StonehearthPerf\native\build\stonehearth_expanded.dll',
      [string] $Lua = 'C:\Dev\StonehearthPerf\native\lua51\build\lua-5.1.5.dll',
      [string] $OpenSsl = 'C:\Dev\Stonehearth\stonehearth_expanded_openssl\1.0.2u')
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
if (-not $Bin) { $Bin = "$Repo\launcher\build" }
$Cli = "$Bin\StonehearthExpanded.exe"
function Norm([string] $p) { $f = [IO.Path]::GetFullPath($p).TrimEnd('\'); if ($f.EndsWith(':')) { $f += '\' }; $f }
$Work = Norm $Work; $Source = Norm $Source
. "$PSScriptRoot\dev_local.ps1"; Assert-NotProtected @($Work, $Source)
if ((& $Cli --version 2>&1 | Out-String).Trim() -notmatch ' dev$') { throw 'not a dev launcher build (SHEXP_TEST_NO_GAME is dev-only)' }
if (Get-Process Stonehearth, Stonehearth_Expanded -ErrorAction SilentlyContinue) { throw 'a Stonehearth game is running: the test window would pop up over it. Run this when nobody plays.' }
if (Get-Process StonehearthExpanded -ErrorAction SilentlyContinue) { throw 'a launcher window is open: close it first (one window at a time)' }
$G = "$Work\gui_game"; $P = "$Work\gui_payload"; $ReportDir = "$Work\gui_reports"; $BackupDir = "$Work\gui_save_backups"; $DesktopDir = "$Work\gui_desktop"
# a fixture ACE as Workshop item (dev builds read SHEXP_TEST_WORKSHOP_DIR instead of Steam's libraries): the window and
# the --cli runs below see ACE installed and on, whatever this PC has
$WorkshopAce = "$Work\gui_workshop_ace"
if (Test-Path -LiteralPath $WorkshopAce) { Remove-Item -LiteralPath $WorkshopAce -Recurse -Force }
[void][IO.Directory]::CreateDirectory("$WorkshopAce\1577375188\stonehearth_ace"); Set-Content "$WorkshopAce\1577375188\stonehearth_ace\manifest.json" '{ "info": { "name": "fixture ACE" } }'
$env:SHEXP_TEST_WORKSHOP_DIR = $WorkshopAce
$env:SHEXP_TEST_BACKUP_DIR = $BackupDir   # this script's own --cli runs too (a dev build refuses backups without it)
# the desktop shortcut (Settings' button, the uninstall's removal) in a scratch folder, never the real desktop; for the
# --cli runs too
if (Test-Path -LiteralPath $DesktopDir) { Remove-Item -LiteralPath $DesktopDir -Recurse -Force }
[void][IO.Directory]::CreateDirectory($DesktopDir); $env:SHEXP_TEST_DESKTOP_DIR = $DesktopDir
$ell = [string][char]0x2026   # the buttons' "…" (this file has no BOM: Windows PowerShell reads it as ANSI)
$script:n = 0; $script:fail = 0
function Check($ok, [string] $what) { $script:n++; if ([bool]$ok) { "PASS  $what" } else { "FAIL  $what"; $script:fail++ } }
function RemoveScratch([string] $p) {
    if (-not (Test-Path -LiteralPath $p)) { return }
    if (((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "refusing to delete through a link: $p" }
    Remove-Item -LiteralPath $p -Recurse -Force
}

Add-Type @'
using System; using System.Runtime.InteropServices;
public static class ShexpGui {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int index);
}
'@

# the window is on top of other windows (WS_EX_TOPMOST in its extended style; beta 3 L5)
function IsTopMost($p) { ([ShexpGui]::GetWindowLong($p.MainWindowHandle, -20) -band 0x8) -ne 0 }

"== fake game in $G (from $Source)"
RemoveScratch $G; RemoveScratch $P
foreach ($f in 'x64\Stonehearth.exe', 'x64\lua-5.1.5.dll', 'x64\libeay32.dll', 'x64\ssleay32.dll', 'x64\stonehearthd.dll', 'x64\steam_api64.dll',
               'mods\stonehearth.smod', 'mods\radiant.smod', 'steam_appid.txt', 'Stonehearth.exe') {
    New-Item -ItemType Directory -Force (Split-Path "$G\$f") | Out-Null
    Copy-Item -LiteralPath "$Source\$f" -Destination "$G\$f"
}
$o = & "$Bin\shexp_payload.exe" --out $P --version 1.0.0-guitest --stock-smods "$Source\mods" --repo $Repo --hook $Hook `
    --features "$Repo\native\features.ini" --lua $Lua --openssl $OpenSsl 2>&1 | Select-Object -Last 1
Check ($LASTEXITCODE -eq 0) "payload built ($o)"
$o = & $Cli --cli install --game $G --payload $P 2>&1 | Out-String
$installExit = $LASTEXITCODE
Check ($installExit -eq 0) 'installed with --cli'
# (why not, e.g. a GUARD on a path over 260 characters: -Work must be short, the deepest payload path is ~150 below the game folder)
if ($installExit -ne 0) { $o.Trim() -split "`n" | Select-Object -Last 2 | ForEach-Object { "  $($_.Trim())" } }
$Gui = "$G\stonehearth_expanded\StonehearthExpanded.exe"; $LogF = "$G\stonehearth_expanded\launcher.log"

function LogText { if (Test-Path -LiteralPath $LogF) { [IO.File]::ReadAllText($LogF) } else { '' } }
# wait until the part of launcher.log written after $from matches $re
function WaitLog([int] $from, [string] $re, [int] $sec = 8) {
    $t = (Get-Date).AddSeconds($sec)
    while ((Get-Date) -lt $t) { $s = LogText; if ($s.Length -gt $from -and $s.Substring($from) -match $re) { return $true }; Start-Sleep -Milliseconds 200 }
    return $false
}
# the matched text (or $null): for checks on what a line says (WaitLog only says whether it came)
function WaitLogText([int] $from, [string] $re, [int] $sec = 8) {
    $t = (Get-Date).AddSeconds($sec)
    while ((Get-Date) -lt $t) { $s = LogText; if ($s.Length -gt $from) { $m = [regex]::Match($s.Substring($from), $re); if ($m.Success) { return $m.Value } }; Start-Sleep -Milliseconds 200 }
    return $null
}
# Discord: a fake Discord (FakeDiscord.cs) on a pipe of its own; the window is pointed at it with SHEXP_TEST_DISCORD_PIPE
Add-Type -Path "$PSScriptRoot\FakeDiscord.cs"
$FakePre = "shexp-launcher-fake-discord-gui-$PID-"; $NoDiscordPre = "shexp-launcher-no-discord-gui-$PID-"
$fd = New-Object ShexpFakeDiscord ("$($FakePre)0")
# wait until an event after index $from matches $re; returns the matching event or $null
function WaitEvent([int] $from, [string] $re, [int] $sec = 8) {
    $t = (Get-Date).AddSeconds($sec)
    while ((Get-Date) -lt $t) { $e = @($fd.Events() | Select-Object -Skip $from | Where-Object { $_ -match $re }); if ($e.Count) { return $e[0] }; Start-Sleep -Milliseconds 100 }
    return $null
}
# every button by its label: the launcher logs each button's centre ("window rects: <page> (<LW>x<LH>): Label@x,y | ...",
# layout units, "X" = the window's close) whenever a page's buttons change; the last such line of this window with the
# label is used (a page's layout is fixed in a build), so a layout change needs no new coordinates here (beta 3 L2:
# 640x420 -> 704x462)
$script:LayoutW = 704.0; $script:WinFrom = 0
# ($file: another log than launcher.log, e.g. the uninstall's own log in %TEMP% once launcher.log is gone)
function ButtonAt([string] $pg, [string] $btn, [int] $from = $script:WinFrom, [int] $sec = 10, [string] $file = '') {
    $t = (Get-Date).AddSeconds($sec)
    while ((Get-Date) -lt $t) {
        $s = if (-not $file) { LogText } elseif (Test-Path -LiteralPath $file) { [IO.File]::ReadAllText($file) } else { '' }
        if ($s.Length -gt $from) {
            $lines = [regex]::Matches($s.Substring($from), "window rects: $pg \((\d+)x(\d+)\): [^\r\n]*")
            for ($i = $lines.Count - 1; $i -ge 0; $i--) {
                $b = [regex]::Match($lines[$i].Value, '(?:\): |\| )' + [regex]::Escape($btn) + '@([\d.]+),([\d.]+)')
                if ($b.Success) { $script:LayoutW = [double]$lines[$i].Groups[1].Value; return @([double]$b.Groups[1].Value, [double]$b.Groups[2].Value) }
            }
        }
        Start-Sleep -Milliseconds 200
    }
    return $null
}
function Press($p, [string] $pg, [string] $btn) {
    $xy = ButtonAt $pg $btn
    if ($xy) { Click $p $xy[0] $xy[1] "$btn ($pg)" } else { "  no button '$btn' on the $pg page in launcher.log (window rects)" }
}
# the window's own close (top right, the same on every page); an older build without rects lines (-SafeOnly): its spot
# in the old 640x420 layout
function CloseWindow($p) {
    $xy = ButtonAt '\w+' 'X' $script:WinFrom 5
    if (-not $xy) { $script:LayoutW = 640.0; $xy = @(614.5, 24.5); '  (no "window rects" line: an older build, its close button at 614.5, 24.5 of 640)' }
    Click $p $xy[0] $xy[1] "the window's close button"
}
function OpenWindow([string] $pipe = $FakePre, [string] $noGame = '1', [bool] $playerUi = $false, [hashtable] $extraEnv = @{}) {
    $script:WinFrom = (LogText).Length
    $psi = New-Object Diagnostics.ProcessStartInfo $Gui
    $psi.UseShellExecute = $false; $psi.WorkingDirectory = "$G\stonehearth_expanded"   # as the desktop shortcut starts it
    foreach ($k in @($psi.EnvironmentVariables.Keys)) { if ($k -like 'SHEXP_TEST_STEAM*' -or $k -eq 'SHEXP_TEST_REAL_STEAM_DIR') { $psi.EnvironmentVariables.Remove($k) } }
    foreach ($k in $extraEnv.Keys) { $psi.EnvironmentVariables[$k] = [string]$extraEnv[$k] }
    if ($playerUi) { $psi.EnvironmentVariables['SHEXP_TEST_PLAYER_UI'] = '1' }   # the release build's window (no fix switches)
    $psi.EnvironmentVariables['SHEXP_TEST_NO_GAME'] = $noGame
    $psi.EnvironmentVariables['SHEXP_TEST_DISCORD_PIPE'] = $pipe
    $psi.EnvironmentVariables['SHEXP_TEST_REPORT_DIR'] = $ReportDir    # the bug report zip goes here, never to the real desktop
    $psi.EnvironmentVariables['SHEXP_TEST_DESKTOP_DIR'] = $DesktopDir  # the desktop shortcut goes here, never to the real desktop
    $psi.EnvironmentVariables['SHEXP_TEST_NO_BROWSER'] = '1'           # the GitHub page is logged, not opened
    $psi.EnvironmentVariables['SHEXP_TEST_BACKUP_DIR'] = $BackupDir    # save backups go here, never to the real Documents
    $psi.EnvironmentVariables['SHEXP_TEST_WORKSHOP_DIR'] = $WorkshopAce   # a fixture ACE (Workshop item), never Steam's libraries
    $p = [Diagnostics.Process]::Start($psi)
    $t = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $t -and $p.MainWindowHandle -eq [IntPtr]::Zero -and -not $p.HasExited) { Start-Sleep -Milliseconds 200; $p.Refresh() }
    Start-Sleep -Milliseconds 1500   # first paint (the buttons exist only after it)
    return $p
}
# click at layout coordinates (MainForm's LW x LH units, from its "window rects" lines): scaled by the window's real
# client width
function Click($p, [double] $x, [double] $y, [string] $what) {
    $h = $p.MainWindowHandle; $r = New-Object ShexpGui+RECT; [void][ShexpGui]::GetClientRect($h, [ref]$r)
    $s = $r.R / $script:LayoutW; $px = [int]($x * $s); $py = [int]($y * $s)
    $l = [IntPtr](($py -shl 16) -bor ($px -band 0xFFFF))
    [void][ShexpGui]::PostMessage($h, 0x0200, [IntPtr]::Zero, $l)    # WM_MOUSEMOVE
    [void][ShexpGui]::PostMessage($h, 0x0201, [IntPtr]1, $l)         # WM_LBUTTONDOWN (MK_LBUTTON)
    Start-Sleep -Milliseconds 250                                     # a person's click: the window repaints meanwhile
    [void][ShexpGui]::PostMessage($h, 0x0202, [IntPtr]::Zero, $l)    # WM_LBUTTONUP
    "  clicked $what at ($px, $py), scale $([math]::Round($s, 3))"
}

try {
    "== window 0: the window's close button (no log line needed: the window closes or it does not)"
    $e0 = $fd.Count()
    $p = OpenWindow
    Check ($p.MainWindowHandle -ne [IntPtr]::Zero -and -not $p.HasExited) "the installed window opened (pid $($p.Id))"
    if (-not $SafeOnly) {
        $ev = WaitEvent $e0 ' set .*"details":"In the launcher"'
        Check ($ev -and $ev -match "`"pid`":$($p.Id)\b" -and $ev -match '"large_image":"logo"' -and $ev -match '"label":"Get Stonehearth Expanded"') 'Discord: "In the launcher" while the window is open (its pid, the logo, the button)'
        $e0 = $fd.Count()
    }
    CloseWindow $p
    Check ($p.WaitForExit(5000)) "a mouse click on the window's close button closes it"
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force; $p.WaitForExit(5000) | Out-Null; "  (the window did not react: stopped)" }
    if ($SafeOnly) { throw 'SAFEONLY' }
    Check ((WaitEvent $e0 ' clear ' 3) -and (WaitEvent $e0 ' disconnect' 3)) 'Discord: the card is cleared when the window closes, then the pipe closes'

    "== window 1: Settings, its close button, PLAY (nothing is started), auto-close"
    $e1 = $fd.Count(); $fromW1 = (LogText).Length
    $p = OpenWindow
    Check ($p.MainWindowHandle -ne [IntPtr]::Zero -and -not $p.HasExited) "the installed window opened (pid $($p.Id))"
    $shownMain = WaitLogText $fromW1 'window shows: Main: [^\r\n]*' 10
    Check ($shownMain -match 'PLAY \[green\]') "PLAY is the game's green button once installed (user request 2026-11-22; $shownMain)"
    Check ((WaitLogText $fromW1 'window icon: [^\r\n]*' 5) -match "window icon: Stonehearth Expanded's") 'the window (and so its taskbar button) has Stonehearth Expanded''s icon (user, beta 2)'
    Check ($shownMain -match 'Play without Expanded \[red\]') "Play without Expanded is the game's dark red button (user 2026-11-23)"
    Check ($shownMain -match 'Bug report \[blue\]' -and $shownMain -match '\| Settings \|') "Bug report is the game's blue button (user, beta 3 L4; was brown), Settings stays grey"
    $aceLine = WaitLogText $fromW1 'window ace: [^\r\n]*' 5
    Check ($aceLine -match 'window ace: on \(Workshop item 1577375188\)') "the window sees ACE (the fixture Workshop item): the ACE fixes on ($aceLine)"
    # beta 3 (the user's beta 2 play test, L7 / L12): "Status: Ready to play" (no period), the Expanded and the launcher
    # version on their own lines right above the small buttons, no install path on the main page, Settings can be pressed
    $launcherVer = ((& $Cli --version 2>&1 | Out-String).Trim() -split ' ')[0]
    # the launcher's version as players see it (Product.DisplayName, user 2026-11-26: "Beta 3"); Settings adds the
    # machine version in brackets
    $launcherName = [regex]::Match([IO.File]::ReadAllText("$Repo\launcher\src\Util.cs"), 'const string DisplayName = "([^"]*)"').Groups[1].Value
    $launcherShown = if ($launcherName) { $launcherName } else { $launcherVer }
    $launcherDetail = if ($launcherName) { "$launcherName ($launcherVer)" } else { $launcherVer }
    Check ($shownMain -match ('window shows: Main: Status: Ready to play \| Stonehearth Expanded 1\.0\.0-guitest \| Launcher ' + [regex]::Escape($launcherShown) + ' \| Play without Expanded')) "main page: `"Status: Ready to play`", the Expanded version, the launcher version ($launcherShown), then the buttons"
    Check ($shownMain -notmatch [regex]::Escape($G) -and $shownMain -notmatch '\bstonehearth_expanded\b') 'no install path on the main page (L12; Settings shows the game folder)'
    Check ($shownMain -match '\| Settings \|' -and $shownMain -notmatch 'Settings \[off\]') 'Settings can be pressed once installed (L12: it looked disabled)'
    # user 2026-11-23: the banner picture (embedded in the launcher) and the window frame (the rim of the game's own
    # select_game_story picture, from the scratch game's stonehearth.smod)
    $art = WaitLogText $fromW1 'window art: [^\r\n]*' 5
    Check ($art -match 'banner picture ok, frame ok') "the window's banner picture and frame loaded ($art)"
    Check (WaitEvent $e1 ' set .*"details":"In the launcher"') 'Discord: "In the launcher"'
    $r = New-Object ShexpGui+RECT; [void][ShexpGui]::GetClientRect($p.MainWindowHandle, [ref]$r)
    "  client size $($r.R) x $($r.B); foreground: $([ShexpGui]::GetForegroundWindow() -eq $p.MainWindowHandle) (info: Windows may refuse the foreground to a process started from a background console)"
    Check ([math]::Abs($r.R / $r.B - 704.0 / 462.0) -lt 0.02 -and $r.R -ge 770) "the window is the larger size ($($r.R) x $($r.B), 704x462 layout (beta 3 L2: 10 % larger) at 1.2x and the dpi)"
    Check ((WaitLogText $fromW1 'window rects: Main \(\d+x\d+\)' 5) -match '\(704x462\)') 'the window logs its button positions in the 704x462 layout (the tests click by label)'
    Check ((WaitLog $fromW1 'window: on top' 5) -and (IsTopMost $p)) 'the window stays on top of other windows while it is open (user, beta 3 L5)'
    Check ((LogText) -notmatch 'cursor .*(failed|:)') "the game's cursors loaded (no cursor error in launcher.log)"
    $from = (LogText).Length; Press $p 'Main' 'Settings'
    Check (WaitLog $from 'window page: Settings') 'Settings button opens the Settings page'
    $shown = WaitLogText $from 'window shows: Settings: [^\r\n]*' 10
    Check ($shown -match '\bFixes\b' -and $shown -match 'Recommended') "a dev build's Settings keep the Fixes row (Edit / Recommended): $shown"
    # beta 3 L8: the launcher's size, both versions right under the header, the buttons Uninstall… (red, far left),
    # Saves & backups…, Repair (yellow) where Saves & backups was, Back (grey)
    Check ($shown -match ('window shows: Settings: Stonehearth Expanded 1\.0\.0-guitest \| Launcher ' + [regex]::Escape($launcherDetail) + ' \|')) "Settings: both versions first, right under the header (the launcher's with its machine version: $launcherDetail)"
    Check ($shown -match ("\| Uninstall$ell \[red\] \| Saves & backups$ell \| Repair \[yellow\] \| Back$")) "Settings' buttons: Uninstall$ell red, Saves & backups$ell grey, Repair yellow, Back grey"
    $xs = @(foreach ($b in "Uninstall$ell", "Saves & backups$ell", 'Repair', 'Back') { $bxy = ButtonAt 'Settings' $b; if ($bxy) { $bxy[0] } })
    Check ($xs.Count -eq 4 -and $xs[0] -lt 100 -and $xs[0] -lt $xs[1] -and $xs[1] -lt $xs[2] -and $xs[2] -lt $xs[3] -and $xs[3] -gt 600) "left to right across the window: Uninstall$ell, Saves & backups$ell, Repair, Back (x $($xs -join ', ') of 704)"
    # beta 3 L6: Settings' Create desktop shortcut (asked at install too); SHEXP_TEST_DESKTOP_DIR, never the real desktop
    $lnk = "$DesktopDir\Stonehearth Expanded.lnk"
    Check ($shown -match '\| Desktop shortcut \|' -and $shown -match '\| Create desktop shortcut \|' -and -not (Test-Path -LiteralPath $lnk)) 'Settings: the Desktop shortcut row offers Create desktop shortcut (none there yet)'
    $from = (LogText).Length; Press $p 'Settings' 'Create desktop shortcut'
    $msgL = WaitLogText $from 'window message: Desktop shortcut: [^\r\n]*' 10
    $lnkTarget = if (Test-Path -LiteralPath $lnk) { (New-Object -ComObject WScript.Shell).CreateShortcut($lnk).TargetPath } else { '' }
    Check ($msgL -match 'is made' -and $lnkTarget -eq "$G\stonehearth_expanded\StonehearthExpanded.exe") "Create desktop shortcut: made, to this install's launcher ($msgL; target $lnkTarget)"
    $from = (LogText).Length; Press $p 'Message' 'OK'
    Check ((WaitLog $from 'window page: Settings' 10) -and (ButtonAt 'Settings' 'Create it again')) 'OK: back on Settings, which now says the shortcut is there ("Create it again")'
    # beta 3 L3: Lower memory use's button is green when on, red when off, grey on Auto (a click: Auto -> On -> Off -> Auto)
    function LowerMemState([string] $line) { $mm = [regex]::Match($line, '\| (Auto|On|Off)((?: \[\w+\])*) \|'); if ($mm.Success) { $mm.Groups[1].Value + $mm.Groups[2].Value } else { '?' } }
    $seenLm = @(LowerMemState ([string]$shown))
    if ($seenLm[0] -match '\[off\]|\?') { "  (Lower memory use cannot be changed here: '$($seenLm[0])'; the colour check is skipped)" } else {
        for ($k = 0; $k -lt 3; $k++) {
            Press $p 'Settings' ($seenLm[-1] -split ' ')[0]
            $from = (LogText).Length; Press $p 'Settings' 'Back'; [void](WaitLog $from 'window page: Main' 10)
            $from = (LogText).Length; Press $p 'Main' 'Settings'
            $seenLm += LowerMemState ([string](WaitLogText $from 'window shows: Settings: [^\r\n]*' 10))
        }
        $lmPath = $seenLm -join ' > '
        Check ($lmPath -match '(^|> )On \[green\]( >|$)' -and $lmPath -match '(^|> )Off \[red\]( >|$)' -and $lmPath -match '(^|> )Auto( >|$)' -and $seenLm[-1] -eq $seenLm[0]) "Lower memory use: On green, Off red, Auto grey; three clicks back to where it was ($lmPath)"
    }
    $from = (LogText).Length; Press $p 'Settings' 'Back'
    Check (WaitLog $from 'window page: Main') "Settings' Back button goes back (Settings has no close button of its own since beta 3 L8)"
    # user 2026-11-23: PLAY starts the lower-memory copy x64\Stonehearth_Expanded.exe when the segment heap applies here
    # (else the original); Play without Expanded always the original, which stays stock
    $st = & $Cli --cli status --game $G 2>&1 | Out-String
    $playExe = if ($st -match 'PLAY starts the copy') { 'Stonehearth_Expanded' } else { 'Stonehearth' }
    $from = (LogText).Length; $e1 = $fd.Count(); Press $p 'Main' 'PLAY'
    Check (WaitLog $from "start: Ready TEST: the game would start now \(Expanded\) with x64\\$playExe\.exe" 30) "PLAY runs the start with x64\$playExe.exe (every check, stopped before Steam by SHEXP_TEST_NO_GAME)"
    $ev = WaitEvent $e1 ' set .*"details":"Starting the game"'
    $hand = [regex]::Match((LogText).Substring($from), 'SHEXP_DISCORD_START=(\d+)').Groups[1].Value
    Check ($ev -and $hand -and $ev -match "`"start`":$hand\b") "Discord: `"Starting the game`" after PLAY, and its start time ($hand) is what the game gets as SHEXP_DISCORD_START"
    $evc = WaitEvent $e1 ' clear '
    Check ($evc -and [array]::IndexOf($fd.Events(), $evc) -gt [array]::IndexOf($fd.Events(), $ev)) 'Discord: cleared once the game is ready (the game''s own card takes over)'
    Check (WaitLog $from 'window: out of the way \(the game is starting\)' 10) 'PLAY: the window gets out of the way while the game starts (minimized, no longer on top; user, beta 3 L5)'
    Check ($p.WaitForExit(10000)) 'and the window closes itself, as at the main menu'

    "== window 2: Play without Expanded: the window gets out of the way and closes itself"
    $e2 = $fd.Count()
    $p = OpenWindow
    Check (WaitEvent $e2 ' set .*"details":"In the launcher"') 'Discord: "In the launcher"'
    $from = (LogText).Length; $e2 = $fd.Count(); Press $p 'Main' 'Play without Expanded'
    Check (WaitLog $from 'start: Ready TEST: the game would start now \(vanilla\) with x64\\Stonehearth\.exe' 30) 'Play without Expanded runs its start, with the stock x64\Stonehearth.exe'
    Check ((WaitEvent $e2 ' clear ') -and -not (@($fd.Events() | Select-Object -Skip $e2) -match '"details":"Starting the game"')) 'Discord: Play without Expanded clears the card (no "Starting the game" for the unmodded game)'
    $st = & $Cli --cli status --game $G 2>&1 | Out-String
    Check ($st -match 'mode stock') 'and the game is set to play without Expanded'
    # beta 3 L5: the window gets out of the game's way (minimized, no longer on top), then closes itself (auto-close)
    Check ((WaitLog $from 'window: out of the way \(the unmodded game is starting\)' 10) -and -not (IsTopMost $p)) 'Play without Expanded: the window gets out of the way (minimized, no longer on top; user, beta 3 L5)'
    Check ($p.WaitForExit(8000)) 'and closes itself (Close the launcher when the game is ready)'

    "== window 3: Enter = PLAY (keyboard), back to Expanded; Discord NOT running (a pipe name nobody serves)"
    $e3 = $fd.Count()
    $p = OpenWindow $NoDiscordPre
    $from = (LogText).Length; $t3 = Get-Date
    [void][ShexpGui]::PostMessage($p.MainWindowHandle, 0x0100, [IntPtr]0x0D, [IntPtr]::Zero)   # WM_KEYDOWN Enter
    Check (WaitLog $from 'start: Ready TEST: the game would start now \(Expanded\)' 30) 'Enter starts PLAY'
    $sec3 = [math]::Round(((Get-Date) - $t3).TotalSeconds, 1)
    Check ($sec3 -lt 15 -and $fd.Count() -eq $e3) "without Discord the window and PLAY work as before (Enter to ready in $sec3 s, incl. the switch back to Expanded; nothing reached the fake)"
    Check ($p.WaitForExit(10000)) 'and the window closes itself'
    $st = & $Cli --cli status --game $G 2>&1 | Out-String
    Check ($st -match 'mode expanded' -and $st -notmatch 'wanted') 'the game is back to Expanded, every file as wanted'

    "== window 3b: Bug report -> Create report -> the GitHub new-issue page (user decision 2026-11-22; SHEXP_TEST_NO_BROWSER: logged, not opened)"
    RemoveScratch $ReportDir; [void][IO.Directory]::CreateDirectory($ReportDir)
    $p = OpenWindow $NoDiscordPre
    $from = (LogText).Length; Press $p 'Main' 'Bug report'
    Check (WaitLog $from 'window page: Report' 10) 'the Bug report page'
    $from = (LogText).Length; Press $p 'Report' 'Preview'
    Check (WaitLog $from 'bug report: preview: \d+ files' 60) 'Preview: the report is built and shown before anything is saved (review idea 4)'
    Check (@(Get-ChildItem -LiteralPath $ReportDir -ErrorAction SilentlyContinue).Count -eq 0) 'nothing is written yet'
    $from = (LogText).Length; Press $p 'Report' 'Look inside'
    Check (WaitLog $from 'bug report: TEST: Explorer not opened' 20) '"Look inside" writes the redacted files to a TEMP folder (Explorer not opened in the test)'
    $from = (LogText).Length; Press $p 'Report' 'Save + GitHub'
    $opened = WaitLog $from 'bug report: TEST: browser not opened' 60
    $zips = @(Get-ChildItem -LiteralPath $ReportDir -Filter 'StonehearthExpanded_report_*.zip' -ErrorAction SilentlyContinue)
    Check ($opened -and $zips.Count -eq 1) "the zip is made ($($zips.Count) in the test folder), then the GitHub page is opened"
    $url = ([regex]::Match((LogText).Substring($from), 'browser not opened \(SHEXP_TEST_NO_BROWSER\): (\S+)')).Groups[1].Value; $dec = [Uri]::UnescapeDataString($url)
    Check ($url -like 'https://github.com/cybermp4/stonehearth_expanded/issues/new?labels=bug&title=*' -and $dec -match 'installed 1\.0\.0-guitest' -and $dec -match 'Mode:\*\* Stonehearth Expanded') "the link: the new-issue page with the versions and the mode"
    Check ($dec -notmatch [regex]::Escape($env:USERNAME) -and $dec -notmatch [regex]::Escape($env:COMPUTERNAME) -and $dec -notmatch '[A-Za-z]:\\') 'nothing personal in the link (no user or machine name, no path)'
    CloseWindow $p
    Check ($p.WaitForExit(5000)) 'the window closes'
    RemoveScratch $ReportDir

    "== window 4: a failed start gives PLAY and Play without Expanded back (pre-beta review item 3; SHEXP_TEST_NO_GAME=fail)"
    $p = OpenWindow $NoDiscordPre 'fail'
    $from = (LogText).Length; Press $p 'Main' 'PLAY'
    Check (WaitLog $from 'start: Exited TEST: the game closed during start-up' 30) 'PLAY: the start fails (as "the game closed during start-up")'
    Check (WaitLog $from 'window message: Stopped: TEST: the game closed' 10) 'the window says so'
    Check ((WaitLog $from 'window: out of the way \(the game is starting\)' 5) -and (WaitLog $from 'window: back on top \(the start did not work\)' 5) -and (IsTopMost $p)) 'it had stepped aside for the start and comes back on top to say so (L5)'
    Check ((WaitLogText $from 'window shows: Message: [^\r\n]*' 5) -match 'Bug report \[blue\]') 'the message offers the blue Bug report button'
    $from = (LogText).Length; Press $p 'Message' 'OK'
    Check (WaitLog $from 'window page: Main' 10) 'OK: back to the main page'
    $from = (LogText).Length; Press $p 'Main' 'PLAY'
    Check (WaitLog $from 'start: Exited TEST' 30) 'PLAY works again (it read "Close" before the fix)'
    $from = (LogText).Length; Press $p 'Message' 'OK'; [void](WaitLog $from 'window page: Main' 10)
    $from = (LogText).Length; Press $p 'Main' 'Play without Expanded'
    Check (WaitLog $from 'start: Exited TEST' 30) 'and Play without Expanded is enabled again'
    $from = (LogText).Length; Press $p 'Message' 'OK'; [void](WaitLog $from 'window page: Main' 10)
    CloseWindow $p
    Check ($p.WaitForExit(5000)) 'the window closes'

    "== window 1b: the player's Settings (the release build's layout, SHEXP_TEST_PLAYER_UI=1): no switch for single fixes"
    "   (user decision 2026-11-22: a developer-only thing); what players need stays"
    $user = "$G\x64\stonehearth_expanded\features.user.ini"; $hadUser = Test-Path -LiteralPath $user
    $p = OpenWindow $NoDiscordPre '1' $true
    $from = (LogText).Length; Press $p 'Main' 'Settings'
    $shown = WaitLogText $from 'window shows: Settings: [^\r\n]*' 10
    Check ($shown -and $shown -notmatch '\bFixes\b|\bEdit|Recommended|features\.user') "player Settings: no Fixes row, no Edit / Recommended buttons ($shown)"
    Check ($shown -match 'Repair' -and $shown -match 'Uninstall' -and $shown -match 'Lower memory use' -and $shown -match "Steam's Play button" -and $shown -match 'Close the launcher when the game is ready') 'player Settings keep Repair, Uninstall, Lower memory use, Steam''s Play button and the launcher options'
    # user 2026-11-23: the game folder is shown in Settings (not on the main page), with Open folder (Explorer: logged here)
    Check ($shown -match '\bGame folder\b' -and $shown -match '\bOpen folder\b') 'player Settings show the game folder with Open folder'
    $from = (LogText).Length; Press $p 'Settings' 'Open folder'
    Check (WaitLog $from ('settings: TEST: Explorer not opened \(SHEXP_TEST_NO_BROWSER\): ' + [regex]::Escape($G)) 10) 'Open folder: the game folder (Explorer: logged, not opened in the test)'
    $from = (LogText).Length; Press $p 'Settings' 'Back'
    $main = WaitLogText $from 'window shows: Main: [^\r\n]*' 10
    Check ($main -match 'PLAY' -and $main -match 'Play without Expanded' -and $main -match 'Settings' -and $main -match 'Bug report') "player main page: PLAY, Play without Expanded, Settings, Bug report ($main)"
    Check ((Test-Path -LiteralPath $user) -eq $hadUser) 'nothing in the player window wrote features.user.ini'
    CloseWindow $p
    Check ($p.WaitForExit(5000)) 'the window closes'

    "== window 1c: Settings -> Saves…: Back up now (a checked zip outside the game; saved_games\ only read), Open backups folder"
    $SGg = "$G\saved_games\4444444"; [void][IO.Directory]::CreateDirectory("$SGg\sub"); Set-Content "$SGg\metadata.json" '{ "town_name" : "Guiburg" }'; Set-Content "$SGg\sub\part.bin" ('x' * 5000)
    $sgHash = @(Get-ChildItem -LiteralPath "$G\saved_games" -Recurse -File | ForEach-Object { $_.FullName + (Get-FileHash -LiteralPath $_.FullName).Hash })
    if (Test-Path -LiteralPath $BackupDir) { Remove-Item -LiteralPath $BackupDir -Recurse -Force }   # this run's backups only
    $p = OpenWindow $NoDiscordPre
    $from = (LogText).Length; Press $p 'Main' 'Settings'; [void](WaitLog $from 'window page: Settings' 10)
    $from = (LogText).Length; Press $p 'Settings' "Saves & backups$([char]0x2026)"
    $shownS = WaitLogText $from 'window shows: Saves: [^\r\n]*' 10
    Check ($shownS -match 'Back up now \[yellow\]' -and $shownS -match 'Open backups folder' -and $shownS -match 'Game folder' -and $shownS -match 'Back') "the Saves page: Back up now, Open backups folder, Game folder, Back ($shownS)"
    $from = (LogText).Length; Press $p 'Saves' 'Back up now'
    $msg = WaitLogText $from 'window message: Saves backed up[^\r\n]*' 30
    $zips = @(Get-ChildItem -LiteralPath $BackupDir -Filter 'saves_*.zip' -ErrorAction SilentlyContinue)
    Check ($msg -and $zips.Count -eq 1 -and $msg -match [regex]::Escape($zips[0].FullName)) "Back up now: 'Saves backed up' with the zip's path, the zip in the backups folder ($msg)"
    # user 2026-11-23: the message shows the zip's FULL path (the window wraps it at backslashes; the log line keeps it whole)
    $pathInMsg = [regex]::Match([string]$msg, 'backed up to: / ([A-Za-z]:\\[^/]*?\.zip) / ').Groups[1].Value
    Check ($pathInMsg -and [IO.Path]::IsPathRooted($pathInMsg) -and (Test-Path -LiteralPath $pathInMsg -PathType Leaf)) "the message says 'Your saves were backed up to:' with a full path that exists ('$pathInMsg')"
    $shownM = WaitLogText $from 'window shows: Message: [^\r\n]*' 5
    Check ($shownM -match 'Open backups folder' -and $shownM -match 'OK') "the message offers Open backups folder next to OK ($shownM)"
    Check (-not (Compare-Object $sgHash @(Get-ChildItem -LiteralPath "$G\saved_games" -Recurse -File | ForEach-Object { $_.FullName + (Get-FileHash -LiteralPath $_.FullName).Hash }))) 'saved_games\ unchanged by the backup'
    $from = (LogText).Length; Press $p 'Message' 'OK'
    Check (WaitLog $from 'window page: Saves' 10) 'OK goes back to the Saves page'
    $from = (LogText).Length; Press $p 'Saves' 'Open backups folder'
    Check (WaitLog $from 'Explorer not opened \(SHEXP_TEST_NO_BROWSER\): ' 10) 'Open backups folder (Explorer: logged, not opened in the test)'
    CloseWindow $p
    Check ($p.WaitForExit(5000)) 'the window closes'
    Remove-Item -LiteralPath $SGg -Recurse -Force

    "== window 1d: Settings -> Steam's Play button: Set it for me / Remove, on FIXTURE Steam accounts (user 2026-11-23; never the real Steam)"
    # a fixture Steam folder: 101 has Stonehearth without launch options (LF), 202 with options of its own (CRLF, quotes),
    # 303 without Stonehearth; SHEXP_TEST_STEAM_RUNNING=1 stands in for a running Steam ("Close Steam now" is simulated)
    $SF = "$Work\gui_steam"; RemoveScratch $SF
    # ($appInner is an array of lines: as [string] it was joined with spaces onto ONE line; check run 2026-11-23)
    $vdf = { param([string] $nl, [string[]] $appInner) (@('"UserLocalConfigStore"', '{', "`t`"Software`"", "`t{", "`t`t`"Valve`"", "`t`t{", "`t`t`t`"Steam`"", "`t`t`t{",
              "`t`t`t`t`"apps`"", "`t`t`t`t{") + $appInner + @("`t`t`t`t`t`"570`"", "`t`t`t`t`t{", "`t`t`t`t`t`t`"LaunchOptions`"`t`t`"-novid`"", "`t`t`t`t`t}",
              "`t`t`t`t}", "`t`t`t}", "`t`t}", "`t}", "`t`"friends`"", "`t{", "`t`t`"x`"`t`t`"y`"", "`t}", '}')) -join $nl }
    $acc = [ordered]@{
        '101' = (& $vdf "`n" @("`t`t`t`t`t`"253250`"", "`t`t`t`t`t{", "`t`t`t`t`t`t`"LastPlayed`"`t`t`"1700000000`"", "`t`t`t`t`t}")) + "`n"
        '202' = (& $vdf "`r`n" @("`t`t`t`t`t`"253250`"", "`t`t`t`t`t{", "`t`t`t`t`t`t`"LaunchOptions`"`t`t`"-windowed \`"-x=a b\`"`"", "`t`t`t`t`t}")) + "`r`n"
        '303' = (& $vdf "`n" @()) + "`n"
    }
    foreach ($id in $acc.Keys) { [void][IO.Directory]::CreateDirectory("$SF\userdata\$id\config"); [IO.File]::WriteAllText("$SF\userdata\$id\config\localconfig.vdf", $acc[$id], (New-Object Text.UTF8Encoding($false))) }
    $origB = @{}; foreach ($id in $acc.Keys) { $origB[$id] = [IO.File]::ReadAllBytes("$SF\userdata\$id\config\localconfig.vdf") }
    function SteamText([string] $id) { [IO.File]::ReadAllText("$SF\userdata\$id\config\localconfig.vdf") }
    function SameBytes([string] $id) { $b = [IO.File]::ReadAllBytes("$SF\userdata\$id\config\localconfig.vdf"); ($b.Length -eq $origB[$id].Length) -and -not (Compare-Object $b $origB[$id] -SyncWindow 0) }
    function Esc([string] $v) { $v.Replace('\', '\\').Replace('"', '\"') }
    $exeL = "$G\stonehearth_expanded\StonehearthExpanded.exe"; $ours = "`"$exeL`" %command%"
    $p = OpenWindow $NoDiscordPre '1' $false @{ SHEXP_TEST_STEAM_DIR = $SF; SHEXP_TEST_STEAM_RUNNING = '1' }
    $from = (LogText).Length; Press $p 'Main' 'Settings'
    $shown = WaitLogText $from 'window shows: Settings: [^\r\n]*' 10
    Check ($shown -match 'Set it for me' -and $shown -match '\bCopy\b') "Settings: Steam's Play button offers Set it for me and Copy ($shown)"
    $from = (LogText).Length; Press $p 'Settings' 'Set it for me'
    $ask = WaitLogText $from 'window message: Steam is running[^\r\n]*' 10
    Check ($ask -match 'Close Steam now' -and $ask -match 'writes them back when it closes') "Steam running: it asks first and offers Close Steam now ($ask)"
    Check ((SameBytes '101') -and (SameBytes '202')) 'nothing written while Steam runs'
    $from = (LogText).Length; Press $p 'Message' 'Close Steam now'
    $done = WaitLogText $from "window message: Steam's Play button: [^\r\n]*" 20
    Check (WaitLog $from 'TEST: Steam not really asked to close' 5) 'Close Steam now: simulated in the test (the real Steam is never closed by a dev build)'
    Check ($done -match 'Done: ' -and $done -match 'Account 101: set' -and $done -match 'Account 202: set' -and $done -notmatch 'Account 303') "Set it for me: both accounts with Stonehearth set, the other one untouched ($done)"
    $t101 = SteamText '101'; $line101 = "`t`t`t`t`t`t`"LaunchOptions`"`t`t`"$(Esc $ours)`"`n"
    Check ($t101.Contains($line101) -and $t101.Replace($line101, '') -eq $acc['101']) 'account 101: exactly one line added in Stonehearth''s block (the launcher, %command%), every other byte as before'
    $t202 = SteamText '202'; $want202 = "$ours -windowed `"-x=a b`""
    Check ($t202 -eq $acc['202'].Replace("`"-windowed \`"-x=a b\`"`"", "`"$(Esc $want202)`"")) 'account 202: only the value changed, the player''s own options kept after %command% (CRLF kept)'
    Check (SameBytes '303') 'account 303 (no Stonehearth): not touched'
    $baks = @(Get-ChildItem -LiteralPath $SF -Recurse -Filter 'localconfig.vdf.shexp_*.bak')
    Check ($baks.Count -eq 2 -and @($baks | Where-Object { -not (Compare-Object ([IO.File]::ReadAllBytes($_.FullName)) $origB[$_.Directory.Parent.Name] -SyncWindow 0) }).Count -eq 2) "a copy of each changed file next to it, byte for byte the original ($($baks.Count))"
    $from = (LogText).Length; Press $p 'Message' 'OK'
    $shown = WaitLogText $from 'window shows: Settings: [^\r\n]*' 10
    Check ($shown -match '\bRemove\b' -and $shown -notmatch 'Set it for me') "Settings now offers Remove ($shown)"
    $from = (LogText).Length; Press $p 'Settings' 'Remove'
    $rm = WaitLogText $from "window message: Steam's Play button: [^\r\n]*" 20
    Check ($rm -match 'Account 101: put back' -and $rm -match 'Account 202: put back') "Remove: both put back ($rm)"
    Check ((SameBytes '101') -and (SameBytes '202') -and (SameBytes '303')) 'after Remove every file is byte for byte as before'
    Check (-not (Test-Path -LiteralPath "$G\stonehearth_expanded\steam_launch_option.json")) 'the record of the change is gone'
    Check (@(Get-ChildItem -LiteralPath $SF -Recurse -Filter 'localconfig.vdf.shexp_*.bak').Count -eq 0) 'and the launcher''s copies of the files are gone (security review 2026-11-23)'
    $from = (LogText).Length; Press $p 'Message' 'OK'
    $shown = WaitLogText $from 'window shows: Settings: [^\r\n]*' 10
    Check ($shown -match 'Set it for me') "Settings offers Set it for me again ($shown)"
    CloseWindow $p
    Check ($p.WaitForExit(5000)) 'the window closes'

    "== window 1e: Settings -> Saves…: the save backups' folder, Change… (a FIXTURE folder, no picker shown) and Default (user 2026-11-23)"
    # SHEXP_TEST_PICK_FOLDER (dev builds) is the folder the picker would return; SHEXP_TEST_BACKUP_DIR still wins for the
    # zips themselves, so nothing of this reaches the real Documents
    $iniL = "$G\stonehearth_expanded\launcher.ini"
    function IniBackupDir { $l = @(Get-Content -LiteralPath $iniL -ErrorAction SilentlyContinue | Where-Object { $_ -match '^backup_dir=' }); if ($l.Count) { $l[-1].Substring(11) } else { '' } }
    $PF = "$Work\gui picked backups"; RemoveScratch $PF
    $docsBk = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Stonehearth Expanded'
    $docsState = { if (Test-Path -LiteralPath $docsBk) { (@(Get-ChildItem -LiteralPath $docsBk -Recurse -Force | ForEach-Object { $_.FullName + '|' + $_.Length }) -join "`n") + '|there' } else { 'absent' } }
    $docsBefore = & $docsState
    $p = OpenWindow $NoDiscordPre '1' $false @{ SHEXP_TEST_PICK_FOLDER = $PF }
    $from = (LogText).Length; Press $p 'Main' 'Settings'; [void](WaitLog $from 'window page: Settings' 10)
    $from = (LogText).Length; Press $p 'Settings' "Saves & backups$([char]0x2026)"
    $shownS = WaitLogText $from 'window shows: Saves: [^\r\n]*' 10
    $folderS = WaitLogText $from 'window saves folder: [^\r\n]*' 5
    # (this file has no BOM: Windows PowerShell reads it as ANSI, so the button's "…" is written as a char code)
    $ChangeBtn = "Change$([char]0x2026)"
    Check ($shownS -match $ChangeBtn -and $shownS -match '\bDefault\b') "the Saves page: Change… and Default next to the folder ($shownS)"
    Check ($folderS -match 'chosen: none') "it shows the folder, none chosen yet ($folderS)"
    $from = (LogText).Length; Press $p 'Saves' $ChangeBtn
    Check (WaitLog $from ('no folder picker shown \(SHEXP_TEST_PICK_FOLDER\): ' + [regex]::Escape($PF)) 10) 'Change…: the picked folder (fixture, no dialog in the test)'
    $msg = WaitLogText $from 'window message: Save backups: [^\r\n]*' 10
    Check ($msg -match ('New save backups go to: / ' + [regex]::Escape($PF)) -and (IniBackupDir) -eq $PF -and (Test-Path -LiteralPath $PF)) "Change…: the message says where new backups go, launcher.ini keeps it ($msg)"
    Check ($msg -match 'Dev build: SHEXP_TEST_BACKUP_DIR wins') 'dev build: the message says the test folder still wins'
    $from = (LogText).Length; Press $p 'Message' 'OK'
    $folderS = WaitLogText $from 'window saves folder: [^\r\n]*' 10
    Check ($folderS -match ('chosen: ' + [regex]::Escape($PF))) "back on the Saves page with the chosen folder ($folderS)"
    $from = (LogText).Length; Press $p 'Saves' 'Default'
    $msg = WaitLogText $from 'window message: Save backups: [^\r\n]*' 10
    Check ($msg -match 'New save backups go to: / .+Save backups' -and (IniBackupDir) -eq '') "Default: back to the folder in Documents, launcher.ini emptied ($msg)"
    $from = (LogText).Length; Press $p 'Message' 'OK'
    Check ((WaitLogText $from 'window saves folder: [^\r\n]*' 10) -match 'chosen: none') 'back on the Saves page, none chosen'
    CloseWindow $p
    Check ($p.WaitForExit(5000)) 'the window closes'
    # a folder in the game folder: refused with the reason, nothing changed; a cancelled picker changes nothing
    foreach ($case in @(@{ pick = "$G\my backups"; re = 'That folder is not used for the backups: That folder is in the game folder'; what = 'a folder in the game folder is refused with the reason' },
                        @{ pick = 'cancel'; re = $null; what = 'a cancelled picker changes nothing' })) {
        $iniB = if (Test-Path -LiteralPath $iniL) { (Get-FileHash -LiteralPath $iniL).Hash } else { '' }
        $p = OpenWindow $NoDiscordPre '1' $false @{ SHEXP_TEST_PICK_FOLDER = $case.pick }
        $from = (LogText).Length; Press $p 'Main' 'Settings'; [void](WaitLog $from 'window page: Settings' 10)
        $from = (LogText).Length; Press $p 'Settings' "Saves & backups$([char]0x2026)"; [void](WaitLog $from 'window page: Saves' 10)
        $from = (LogText).Length; Press $p 'Saves' $ChangeBtn
        $ok = if ($case.re) { [bool]((WaitLogText $from 'window message: Save backups: [^\r\n]*' 10) -match $case.re) } else { [bool](WaitLog $from 'the folder picker was cancelled' 10) }
        $iniA = if (Test-Path -LiteralPath $iniL) { (Get-FileHash -LiteralPath $iniL).Hash } else { '' }
        Check ($ok -and $iniA -eq $iniB -and -not (Test-Path -LiteralPath "$G\my backups")) "Change…: $($case.what)"
        CloseWindow $p; [void]$p.WaitForExit(5000)
        if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    }
    Check ((& $docsState) -eq $docsBefore) 'nothing written to the real Documents by any of it'
    RemoveScratch $PF

    "== window 1f: started as administrator (SHEXP_TEST_ELEVATED=1, a dev-build stand-in; security review 2026-11-23 M2)"
    $from = (LogText).Length
    $p = OpenWindow $NoDiscordPre '1' $false @{ SHEXP_TEST_ELEVATED = '1' }
    $stE = WaitLogText $from 'window status: [^\r\n]*' 10
    Check ($stE -match 'Running as administrator: Install, Repair and Uninstall only') "the main page says it up front ($stE)"
    $from = (LogText).Length; Press $p 'Main' 'PLAY'
    $msgE = WaitLogText $from 'window message: Running as administrator: [^\r\n]*' 10
    Check ($msgE -match 'start it normally to play' -and -not (WaitLog $from 'TEST: the game would start' 2)) "PLAY: refused with the reason, nothing started ($msgE)"
    CloseWindow $p
    if (-not $p.WaitForExit(5000)) { Stop-Process -Id $p.Id -Force }
    Check ($p.HasExited) 'the window closes'

    "== window 5: payload missing: Settings still opens (pre-beta review item 2: Repair / Uninstall were out of reach)"
    $pj = "$G\stonehearth_expanded\payload\payload.json"; Move-Item -LiteralPath $pj -Destination "$pj.guitest" -Force
    try {
        $fromW5 = (LogText).Length
        $p = OpenWindow $NoDiscordPre
        $shown5 = WaitLogText $fromW5 'window shows: Main: [^\r\n]*' 10
        Check ($shown5 -match 'INSTALL \[yellow\]' -and $shown5 -cnotmatch '\bPLAY\b') "with the payload missing the window offers the yellow INSTALL, no PLAY ($shown5)"
        $from = (LogText).Length; Press $p 'Main' 'Settings'
        Check (WaitLog $from 'window page: Settings' 10) 'Settings opens with the payload missing'
        $from = (LogText).Length; Press $p 'Settings' 'Repair'
        Check (WaitLog $from 'window message: Stopped: Stonehearth Expanded.s own files \(stonehearth_expanded\\payload\) are missing' 30) 'Repair says what is missing and what to do'
        CloseWindow $p
        Check ($p.WaitForExit(5000)) 'the window closes'
    } finally { Move-Item -LiteralPath "$pj.guitest" -Destination $pj -Force }

    "== window 6: Uninstall from the installed window started as the shortcut does (working folder stonehearth_expanded\), with the defaults (logs not kept):"
    "   stonehearth_expanded\ must be gone afterwards (pre-beta review item 6: the cleanup copy inherited stonehearth_expanded\ as its current folder)"
    $ul = "$env:TEMP\StonehearthExpanded_uninstall.log"; $ulFrom = if (Test-Path -LiteralPath $ul) { (Get-Item -LiteralPath $ul).Length } else { 0 }
    $p = OpenWindow $NoDiscordPre
    $from = (LogText).Length; Press $p 'Main' 'Settings'; [void](WaitLog $from 'window page: Settings' 10)
    $from = (LogText).Length; Press $p 'Settings' "Uninstall$([char]0x2026)"
    Check (WaitLog $from 'window page: Uninstall' 10) 'the Uninstall page'
    # "Keep the logs" is unticked by default (coordinator decision 2026-11-22): the defaults, as a player leaves them
    Press $p 'Uninstall' 'Uninstall'   # (the defaults)
    $t = (Get-Date).AddSeconds(120); $done = $false
    while ((Get-Date) -lt $t -and -not $done) { Start-Sleep -Milliseconds 500; if (Test-Path -LiteralPath $ul) { $s = [IO.File]::ReadAllText($ul); if ($s.Length -gt $ulFrom -and $s.Substring([Math]::Min($ulFrom, $s.Length)) -match 'window message: Uninstalled') { $done = $true } } }
    Check $done 'the "Uninstalled" message (its log line is in %TEMP%\StonehearthExpanded_uninstall.log: logs not kept)'
    $okXY = ButtonAt 'Message' 'OK' $ulFrom 10 $ul   # (launcher.log is gone: the message's buttons are in the uninstall log)
    if ($okXY) { Click $p $okXY[0] $okXY[1] 'OK (Message)' } else { '  no OK button in the uninstall log (window rects)' }
    Check ($p.WaitForExit(10000)) 'OK closes the window'
    $t = (Get-Date).AddSeconds(90); while ((Get-Date) -lt $t -and @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'shexp_cleanup_*' }).Count) { Start-Sleep 1 }
    Start-Sleep 4
    Check (-not (Test-Path -LiteralPath "$G\stonehearth_expanded") -and -not (Test-Path -LiteralPath "$G\x64\stonehearth_expanded") -and -not (Test-Path -LiteralPath "$G\mods\stonehearth_expanded_ace")) 'stonehearth_expanded\, x64\stonehearth_expanded\ and mods\stonehearth_expanded_ace\ are gone (nothing of the launcher left)'
    Check (-not (Test-Path -LiteralPath $ul)) 'and the TEMP uninstall log went when the window closed'
    Check (-not (Test-Path -LiteralPath "$DesktopDir\Stonehearth Expanded.lnk")) 'and the desktop shortcut made in Settings (window 1) is gone too'
} catch { if ($_.Exception.Message -ne 'SAFEONLY') { throw } }
finally {
    Get-Process StonehearthExpanded -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)" -like "$G\*" } | Stop-Process -Force -ErrorAction SilentlyContinue
    $fd.Stop()
    RemoveScratch $DesktopDir
}
"== window lines in launcher.log"
(LogText) -split "`r?`n" | Where-Object { $_ -match 'window |start: |discord: ' } | Select-Object -Last 24 | ForEach-Object { "  $_" }
"== what the fake Discord received"
$fd.Events() | ForEach-Object { "  " + $(if ($_.Length -gt 200) { $_.Substring(0, 200) + '...' } else { $_ }) }
""
"$($script:n - $script:fail) of $($script:n) passed"
exit $script:fail
