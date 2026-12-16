# launcher\test\gui_test.ps1 - clicks the REAL launcher window's buttons (the user's 2026-11-22 manual run found that no
# mouse click worked: every scripted test had used --cli). No game, no Steam: the window runs with SHEXP_TEST_NO_GAME=1
# (dev builds only), so PLAY / Play without Expanded go through every check and stop just before Steam and the game.
# Works only in -Work: a FAKE game folder made from -Source (a scratch copy of the stock files, read only), the launcher
# installed there with --cli, then its installed window (<fake game>\stonehearth_expanded\StonehearthExpanded.exe) is started and clicked.
# Clicks are window messages to that window (PostMessage WM_LBUTTONDOWN, 250 ms, WM_LBUTTONUP): the user's own mouse is
# not moved. The windows are INVISIBLE (SHEXP_TEST_INVISIBLE=1, dev builds: alpha 0, the mouse goes through, no taskbar
# button, never activated: someone at the PC sees nothing, keeps mouse and keyboard); -ShowTestWindows shows them. Still only when
# nobody is playing (a running game counts as "the game runs" for the window).
# What a click did is read back from the window's launcher.log ("window page: ...", "start: ...").
#   powershell -File launcher\test\gui_test.ps1 -Work <scratch dir> -Source <scratch copy of the stock files> [-Bin <build>]
param([Parameter(Mandatory)] [string] $Work,
      [Parameter(Mandatory)] [string] $Source,
      [string] $Bin,
      [switch] $SafeOnly,   # only the window's close button (an OLD build has no SHEXP_TEST_NO_GAME: PLAY / Enter there could start the game)
      [switch] $ShowTestWindows,    # the windows as players see them (default: invisible, SHEXP_TEST_INVISIBLE)
      [string] $Hook = 'C:\Dev\StonehearthPerf\hook\build\stonehearth_expanded.dll',
      [string] $Lua = 'C:\Dev\StonehearthPerf\hook\lua51\build\lua-5.1.5.dll',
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
$G = "$Work\gui_game"; $P = "$Work\gui_payload"; $PayloadDir = $P; $ReportDir = "$Work\gui_reports"; $BackupDir = "$Work\gui_save_backups"; $DesktopDir = "$Work\gui_desktop"
# a fixture ACE as Workshop item (dev builds read SHEXP_TEST_WORKSHOP_DIR instead of Steam's libraries): the window and
# the --cli runs below see ACE installed and on, whatever this PC has
$WorkshopAce = "$Work\gui_workshop_ace"
if (Test-Path -LiteralPath $WorkshopAce) { Remove-Item -LiteralPath $WorkshopAce -Recurse -Force }
[void][IO.Directory]::CreateDirectory("$WorkshopAce\1577375188\stonehearth_ace"); Set-Content "$WorkshopAce\1577375188\stonehearth_ace\manifest.json" '{ "info": { "name": "fixture ACE" } }'
# + Pet Expansion subscribed (Settings -> Mods, section 39): the first window asks for the other 3 by default
[void][IO.Directory]::CreateDirectory("$WorkshopAce\3730494182"); Set-Content "$WorkshopAce\3730494182\cy_pet_expansion.smod" 'fixture smod'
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
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
}
'@
Add-Type -AssemblyName System.Drawing
# screenshots of the window (PrintWindow: the window's own pixels, nothing else of the screen) into $ShotDir, for a
# person to look at what the log checks cannot judge (layout, colours, overlap); a failed shot is reported, never fatal
$ShotDir = "$Work\gui_shots"
function Shot($p, [string] $name) {
    try {
        Start-Sleep -Milliseconds 400   # (the last change painted)
        $h = $p.MainWindowHandle; $wr = New-Object ShexpGui+RECT; [void][ShexpGui]::GetWindowRect($h, [ref]$wr)
        $bmp = New-Object Drawing.Bitmap ([Math]::Max(1, $wr.R - $wr.L)), ([Math]::Max(1, $wr.B - $wr.T))
        $gfx = [Drawing.Graphics]::FromImage($bmp); $hdc = $gfx.GetHdc()
        $printed = [ShexpGui]::PrintWindow($h, $hdc, 2)   # PW_RENDERFULLCONTENT
        $gfx.ReleaseHdc($hdc); $gfx.Dispose()
        [void][IO.Directory]::CreateDirectory($ShotDir); $shotFile = "$ShotDir\$name.png"
        $bmp.Save($shotFile, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
        "  screenshot: $shotFile$(if (-not $printed) { ' (PrintWindow failed: may be blank)' })"
    } catch { "  screenshot $name failed: $($_.Exception.Message)" }
}

# the window is on top of other windows (WS_EX_TOPMOST in its extended style; beta 3 L5)
function IsTopMost($p) { ([ShexpGui]::GetWindowLong($p.MainWindowHandle, -20) -band 0x8) -ne 0 }

"== fake game in $G (from $Source)"
RemoveScratch $G; RemoveScratch $P; RemoveScratch $ShotDir
foreach ($f in 'x64\Stonehearth.exe', 'x64\lua-5.1.5.dll', 'x64\libeay32.dll', 'x64\ssleay32.dll', 'x64\stonehearthd.dll', 'x64\steam_api64.dll',
               'mods\stonehearth.smod', 'mods\radiant.smod', 'steam_appid.txt', 'Stonehearth.exe') {
    New-Item -ItemType Directory -Force (Split-Path "$G\$f") | Out-Null
    Copy-Item -LiteralPath "$Source\$f" -Destination "$G\$f"
}
$o = & "$Bin\shexp_payload.exe" --out $P --version 1.0.0-guitest --stock-smods "$Source\mods" --repo $Repo --hook $Hook `
    --features "$Repo\hook\features.ini" --lua $Lua --openssl $OpenSsl 2>&1 | Select-Object -Last 1
Check ($LASTEXITCODE -eq 0) "payload built ($o)"
$o = & $Cli --cli install --game $G --payload $P 2>&1 | Out-String
$installExit = $LASTEXITCODE
Check ($installExit -eq 0) 'installed with --cli'
# (why not, e.g. a GUARD on a path over 260 characters: -Work must be short, the deepest payload path is ~150 below the game folder)
if ($installExit -ne 0) { $o.Trim() -split "`n" | Select-Object -Last 2 | ForEach-Object { "  $($_.Trim())" } }
$Gui = "$G\stonehearth_expanded\StonehearthExpanded.exe"; $LogF = "$G\stonehearth_expanded\launcher.log"

# a log the window may be writing at this moment: the launcher appends with File.AppendAllText (FileShare.Read), so a
# plain [IO.File]::ReadAllText (FileShare.Read too) fails while an append is open - and an append during such a read fails
# in the launcher, which drops that line silently. ReadWrite sharing on our side lets both go on (the 2026-12-05 run
# died on that IOException in window 1e); a read that still fails counts as "nothing yet" (every caller polls again)
function ReadShared([string] $path) {
    if (-not (Test-Path -LiteralPath $path)) { return '' }
    try {
        $fs = New-Object IO.FileStream ($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        try { $rd = New-Object IO.StreamReader ($fs, (New-Object Text.UTF8Encoding $false), $true); $rd.ReadToEnd() } finally { $fs.Dispose() }
    } catch [IO.IOException] { '' }
}
function LogText { ReadShared $LogF }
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
        $s = if (-not $file) { LogText } else { ReadShared $file }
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
function OpenWindow([string] $pipe = $FakePre, [string] $noGame = '1', [bool] $playerUi = $false, [hashtable] $extraEnv = @{}, [string] $arguments = '') {
    $script:WinFrom = (LogText).Length
    $psi = New-Object Diagnostics.ProcessStartInfo $Gui
    $psi.UseShellExecute = $false; $psi.WorkingDirectory = "$G\stonehearth_expanded"   # as the desktop shortcut starts it
    $psi.Arguments = $arguments   # (Steam's Play with the launch option: "<game>\Stonehearth.exe" ..., S2)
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
    if (-not $ShowTestWindows) { $psi.EnvironmentVariables['SHEXP_TEST_INVISIBLE'] = '1' }   # fully transparent, the mouse goes through, no taskbar button, never takes the keyboard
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
# the mouse only moves there (hover; layout coordinates as Click)
function HoverAt($p, [double] $x, [double] $y) {
    $h = $p.MainWindowHandle; $r = New-Object ShexpGui+RECT; [void][ShexpGui]::GetClientRect($h, [ref]$r)
    $s = $r.R / $script:LayoutW; $px = [int]($x * $s); $py = [int]($y * $s)
    [void][ShexpGui]::PostMessage($h, 0x0200, [IntPtr]::Zero, [IntPtr](($py -shl 16) -bor ($px -band 0xFFFF)))   # WM_MOUSEMOVE
}
# a key press (virtual-key code) into the window
function KeyPress($p, [int] $vk) {
    [void][ShexpGui]::PostMessage($p.MainWindowHandle, 0x0100, [IntPtr]$vk, [IntPtr]::Zero)   # WM_KEYDOWN
    [void][ShexpGui]::PostMessage($p.MainWindowHandle, 0x0101, [IntPtr]$vk, [IntPtr]::Zero)   # WM_KEYUP
}
# Settings scrolls (user 2026-12-06): its "window rects" lines name only what can be clicked now, so a row is looked up in
# the page's LAST rects line (an older line may still show it where it was before a scroll)
function LastRects([string] $pg, [int] $from = $script:WinFrom) {
    $s = LogText; if ($s.Length -le $from) { return '' }
    $all = [regex]::Matches($s.Substring($from), "window rects: $pg \((\d+)x(\d+)\): [^\r\n]*")
    if ($all.Count) { $script:LayoutW = [double]$all[$all.Count - 1].Groups[1].Value; return $all[$all.Count - 1].Value }
    return ''
}
# a label's centre in a rects line ($null: not there); -Last: its last place (an open language list's entry comes after
# the dropdown that shows the same name)
function RectIn([string] $line, [string] $btn, [switch] $Last) {
    $hits = [regex]::Matches($line, '(?:\): |\| )' + [regex]::Escape($btn) + '@([\d.]+),([\d.]+)')
    if (-not $hits.Count) { return $null }
    $hit = if ($Last) { $hits[$hits.Count - 1] } else { $hits[0] }
    return @([double]$hit.Groups[1].Value, [double]$hit.Groups[2].Value)
}
# click a Settings row: scrolled into view first when it is not (Home, then Page Down steps)
function PressSettings($p, [string] $btn, [switch] $Last) {
    Start-Sleep -Milliseconds 300
    for ($try = 0; $try -lt 10; $try++) {
        $xy = RectIn (LastRects 'Settings') $btn -Last:$Last
        if ($xy) { Click $p $xy[0] $xy[1] "$btn (Settings)"; return }
        if ($try -eq 0) { KeyPress $p 0x24 } else { KeyPress $p 0x22 }   # VK_HOME, VK_NEXT (Page Down)
        Start-Sleep -Milliseconds 500
    }
    "  no button '$btn' on the Settings page, also after scrolling"
}
# the last "window settings scroll" line after $from: @(scroll, max, bar x, bar top, bar bottom, thumb top, thumb bottom)
function ScrollState([int] $from, [int] $sec = 5) {
    $t = (Get-Date).AddSeconds($sec)
    while ((Get-Date) -lt $t) {
        $s = LogText
        if ($s.Length -gt $from) {
            $all = [regex]::Matches($s.Substring($from), 'window settings scroll: (\d+) of (\d+)(?: \(bar ([\d.]+),([\d.]+)-([\d.]+), thumb ([\d.]+)-([\d.]+)\))?')
            if ($all.Count) { $sm = $all[$all.Count - 1]; return @(1..7 | ForEach-Object { if ($sm.Groups[$_].Success) { [double]$sm.Groups[$_].Value } else { 0.0 } }) }
        }
        Start-Sleep -Milliseconds 200
    }
    return $null
}
# one mouse wheel notch (down: -120) at the window (WM_MOUSEWHEEL; its point is in screen coordinates, not used here)
function Wheel($p, [int] $delta) {
    [void][ShexpGui]::PostMessage($p.MainWindowHandle, 0x020A, [IntPtr](($delta -band 0xFFFF) -shl 16), [IntPtr]::Zero)
}
# a drag with the left button (layout coordinates as Click): down, moves, up
function Drag($p, [double] $x, [double] $y0, [double] $y1) {
    $h = $p.MainWindowHandle; $r = New-Object ShexpGui+RECT; [void][ShexpGui]::GetClientRect($h, [ref]$r)
    $s = $r.R / $script:LayoutW; $px = [int]($x * $s)
    $lp = { param([double] $yy) [IntPtr](([int]($yy * $s) -shl 16) -bor ($px -band 0xFFFF)) }
    [void][ShexpGui]::PostMessage($h, 0x0200, [IntPtr]::Zero, (& $lp $y0)); [void][ShexpGui]::PostMessage($h, 0x0201, [IntPtr]1, (& $lp $y0))
    Start-Sleep -Milliseconds 200
    foreach ($k in 1..5) { [void][ShexpGui]::PostMessage($h, 0x0200, [IntPtr]1, (& $lp ($y0 + ($y1 - $y0) * $k / 5))); Start-Sleep -Milliseconds 80 }   # WM_MOUSEMOVE, MK_LBUTTON
    [void][ShexpGui]::PostMessage($h, 0x0202, [IntPtr]::Zero, (& $lp $y1))
    "  dragged at x $px from y $([int]($y0 * $s)) to $([int]($y1 * $s))"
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
    # issue 18: the launcher shows its own version (Product.LauncherVersion), the same on both pages, not Expanded's
    $launcherOwn = [regex]::Match([IO.File]::ReadAllText("$Repo\launcher\src\Util.cs"), 'const string LauncherVersion = "([^"]*)"').Groups[1].Value
    Check ($launcherOwn -ne '') "Util.cs has the launcher's own version (Product.LauncherVersion: $launcherOwn)"
    $launcherShown = $launcherOwn
    $launcherDetail = $launcherOwn
    Check ($shownMain -match ('window shows: Main: Status: Ready to play \| Launcher ' + [regex]::Escape($launcherShown) + ' \| Stonehearth Expanded 1\.0\.0-guitest \| Play without Expanded')) "main page: `"Status: Ready to play`", the launcher version ($launcherShown) on top of the Expanded version (user 2026-12-14), then the buttons"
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
    Check ($shown -match ('window shows: Settings: Launcher ' + [regex]::Escape($launcherDetail) + ' \| Stonehearth Expanded 1\.0\.0-guitest \|')) "Settings: both versions first, right under the header, the launcher's first (the launcher's with its machine version: $launcherDetail)"
    Check ($shown -match ("\| Uninstall$ell \[red\] \| Saves & backups$ell \| Repair \[yellow\] \| Back$")) "Settings' buttons: Uninstall$ell red, Saves & backups$ell grey, Repair yellow, Back grey"
    $xs = @(foreach ($b in "Uninstall$ell", "Saves & backups$ell", 'Repair', 'Back') { $bxy = ButtonAt 'Settings' $b; if ($bxy) { $bxy[0] } })
    Check ($xs.Count -eq 4 -and $xs[0] -lt 100 -and $xs[0] -lt $xs[1] -and $xs[1] -lt $xs[2] -and $xs[2] -lt $xs[3] -and $xs[3] -gt 600) "left to right across the window: Uninstall$ell, Saves & backups$ell, Repair, Back (x $($xs -join ', ') of 704)"
    # user 2026-12-06 (RC2 test): no Mods page / button any more; ACE and the 4 Workshop mods are a section of Settings,
    # which scrolls (its rows between the versions and the footer buttons)
    Check ($shown -notmatch "Mods$ell" -and $shown -match '\| Mods \|' -and $shown -match '\| ACE \(Stonehearth ACE\) \[[x ]\]' -and $shown -match '\| Improved Follow Camera \[[x ]\]') "no Mods$ell button; Settings has the Mods heading and the 5 rows (ACE, the 4 Workshop mods)"
    $sc0 = ScrollState $from
    $rects0 = LastRects 'Settings'
    Check ($sc0 -and $sc0[0] -eq 0 -and $sc0[1] -gt 100 -and $sc0[2] -gt 648 -and $sc0[3] -ge 60 -and $sc0[4] -le 390) "Settings opens at the top with a scrollbar at the right (scroll $($sc0 -join ', '))"
    Check ($rects0 -match 'Close the launcher when the game is ready@' -and $rects0 -notmatch 'Improved Follow Camera@' -and $rects0 -match 'Back@') 'at the top: the first rows can be clicked, the Mods rows are below the view (not clickable), the footer buttons always'
    # beta 3 L6: Settings' Create desktop shortcut (asked at install too); SHEXP_TEST_DESKTOP_DIR, never the real desktop
    $lnk = "$DesktopDir\Stonehearth Expanded.lnk"
    Check ($shown -match '\| Desktop shortcut \|' -and $shown -match '\| Create desktop shortcut \|' -and -not (Test-Path -LiteralPath $lnk)) 'Settings: the Desktop shortcut row offers Create desktop shortcut (none there yet)'
    $from = (LogText).Length; PressSettings $p 'Create desktop shortcut'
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
            PressSettings $p ($seenLm[-1] -split ' ')[0]
            $from = (LogText).Length; Press $p 'Settings' 'Back'; [void](WaitLog $from 'window page: Main' 10)
            $from = (LogText).Length; Press $p 'Main' 'Settings'
            $seenLm += LowerMemState ([string](WaitLogText $from 'window shows: Settings: [^\r\n]*' 10))
        }
        $lmPath = $seenLm -join ' > '
        Check ($lmPath -match '(^|> )On \[green\]( >|$)' -and $lmPath -match '(^|> )Off \[red\]( >|$)' -and $lmPath -match '(^|> )Auto( >|$)' -and $seenLm[-1] -eq $seenLm[0]) "Lower memory use: On green, Off red, Auto grey; three clicks back to where it was ($lmPath)"
    }
    # release item 13, user 2026-12-06: Settings -> Language is a dropdown: Automatic, English, each language file by its
    # own name, and last Request Translation; the page redraws in the new language at once and launcher.ini keeps the
    # choice (the Russian words as char codes or read from ru.txt: this file stays ASCII)
    $iniLangFile = "$G\stonehearth_expanded\launcher.ini"
    function IniLanguage { if (Test-Path -LiteralPath $iniLangFile) { $lm = [regex]::Match([IO.File]::ReadAllText($iniLangFile), '(?m)^language=([^\r\n]*)'); if ($lm.Success) { return $lm.Groups[1].Value } }; return '' }
    function RuWord([int[]] $codes) { -join ($codes | ForEach-Object { [char]$_ }) }
    function RuText([string] $key) { [regex]::Match([IO.File]::ReadAllText("$Repo\launcher\lang\ru.txt", [Text.Encoding]::UTF8), '(?m)^' + [regex]::Escape($key) + ' = ([^\r\n]*)').Groups[1].Value }
    $ruName = RuWord 0x0420, 0x0443, 0x0441, 0x0441, 0x043A, 0x0438, 0x0439       # the dropdown: the language's own name
    $ruLanguage = RuWord 0x042F, 0x0437, 0x044B, 0x043A                         # the row's title ("Language")
    $ruBack = RuWord 0x041D, 0x0430, 0x0437, 0x0430, 0x0434                     # "Back"
    $ruAuto = RuText 'ui.lang_auto'; $ruRequest = RuText 'ui.lang_request'
    $winLangCode = (Get-UICulture).TwoLetterISOLanguageName
    $from = (LogText).Length; PressSettings $p 'Automatic'
    $listLine = WaitLogText $from 'window: language list [^\r\n]*' 10
    Check ($listLine -eq "window: language list open: Automatic | English | $ruName | Request Translation") "the Language dropdown opens its list: Automatic, English, the language files by their own names, Request Translation last ($listLine)"
    Start-Sleep -Milliseconds 300; $listRects = LastRects 'Settings'
    Check ((RectIn $listRects 'English') -and (RectIn $listRects $ruName) -and (RectIn $listRects 'Request Translation') -and (RectIn $listRects 'Automatic' -Last)[1] -lt (RectIn $listRects 'Automatic')[1]) 'its entries can be clicked (the list opens above the dropdown near the bottom of the view)'
    Shot $p 'language_list'
    $from = (LogText).Length; PressSettings $p 'English' -Last
    $langShown = WaitLogText $from 'window shows: Settings: [^\r\n]*' 10
    Check ((WaitLog $from 'language: en \(setting en' 5) -and (WaitLog $from 'window: language list closed' 5) -and $langShown -match '\| English \|' -and $langShown -match '\| Back$' -and (IniLanguage) -eq 'en') "Language: English picked in the list (the dropdown shows English, launcher.ini language=en: '$(IniLanguage)')"
    $from = (LogText).Length; PressSettings $p 'English'; [void](WaitLog $from 'window: language list open' 5)
    $from = (LogText).Length; KeyPress $p 0x1B   # VK_ESCAPE
    Check ((WaitLog $from 'window: language list closed' 5) -and -not (WaitLog $from 'window page: Main' 1) -and (IniLanguage) -eq 'en') 'Esc closes the open list only (Settings and the language stay)'
    $from = (LogText).Length; PressSettings $p 'English'; [void](WaitLog $from 'window: language list open' 5)
    $from = (LogText).Length; Click $p 30 200 'a place outside the list'
    Check ((WaitLog $from 'window: language list closed' 5) -and -not (WaitLog $from 'language: ' 1) -and (IniLanguage) -eq 'en') 'a click outside the list closes it, nothing changes'
    # Request Translation (user 2026-12-06): the list's last entry; first the pop-up (for the launcher only; an existing
    # request gets a reaction instead); Cancel changes nothing, Continue opens GitHub's new-issue page with the language
    # request template (SHEXP_TEST_NO_BROWSER: logged, not opened); the language stays as it was
    $from = (LogText).Length; PressSettings $p 'English'; [void](WaitLog $from 'window: language list open' 5)
    PressSettings $p 'Request Translation' -Last
    $ask = WaitLogText $from 'window message: Request a translation: [^\r\n]*' 10
    Check ($ask -match 'Translations are for the launcher only\. If your language is already requested, please react to the existing post instead\.') "Request Translation asks first: $ask"
    Check ((ButtonAt 'Message' 'Continue' $from) -and (ButtonAt 'Message' 'Cancel' $from) -and (IniLanguage) -eq 'en') 'the pop-up has Continue and Cancel; the language stays English'
    Shot $p 'language_request'
    $from = (LogText).Length; Press $p 'Message' 'Cancel'
    Check ((WaitLog $from 'window page: Settings' 10) -and -not (WaitLog $from 'language request: ' 1) -and (IniLanguage) -eq 'en') 'Cancel: back on Settings, nothing opened, the language as it was'
    $from = (LogText).Length; PressSettings $p 'English'; [void](WaitLog $from 'window: language list open' 5)
    PressSettings $p 'Request Translation' -Last; [void](WaitLogText $from 'window message: Request a translation' 10)
    $from = (LogText).Length; Press $p 'Message' 'Continue'
    $reqUrl = ([regex]::Match([string](WaitLogText $from 'language request: TEST: browser not opened \(SHEXP_TEST_NO_BROWSER\): \S+' 10), '\S+$')).Value
    Check ($reqUrl -eq 'https://github.com/cybermp4/stonehearth_expanded/issues/new?template=language_request.md&title=Language%20request%3A%20') "Continue: GitHub's new-issue page with the language request template ($reqUrl; logged, not opened)"
    Check ((WaitLog $from 'window page: Settings' 5) -and (IniLanguage) -eq 'en') 'and Settings is back, the language unchanged'
    $tplFile = "$Repo\.github\ISSUE_TEMPLATE\language_request.md"
    $tplText = if (Test-Path -LiteralPath $tplFile) { [IO.File]::ReadAllText($tplFile) } else { '' }
    Check ($tplText -match '(?m)^title: "Language request: "' -and $tplText -match '(?m)^labels: accessibility\s*$' -and $tplText -match 'launcher''s texts only') 'the template the page names is in the repo (title "Language request: ", label accessibility, for the launcher only)'
    $from = (LogText).Length; PressSettings $p 'English'; [void](WaitLog $from 'window: language list open' 5)
    $from = (LogText).Length; PressSettings $p $ruName -Last
    $langShown = WaitLogText $from 'window shows: Settings: [^\r\n]*' 10
    Check ((WaitLog $from 'language: ru \(setting ru' 5) -and $langShown -match "\| $ruLanguage \|" -and $langShown -match "\| $ruName \|" -and $langShown -match "\| $ruBack$" -and $langShown -notmatch '\| Back$' -and (IniLanguage) -eq 'ru') "Language: Russian picked in the list: the Settings page in Russian at once (launcher.ini language=ru: '$(IniLanguage)')"
    Check (ButtonAt 'Settings' $ruBack $from) 'Language: the Russian page logs its buttons (the tests can click by the Russian labels)'
    # the Mods section in Russian (section 39): whether its texts fit unshrunk is noted (a translation is drawn smaller
    # until it fits), with screenshots for a person to look at
    $ruFit = WaitLogText $from 'window mods fit: [^\r\n]*' 10
    Check ($ruFit) "the Mods section in Russian too ($ruFit)"
    $from = (LogText).Length; PressSettings $p $ruName; $ruList = WaitLogText $from 'window: language list [^\r\n]*' 10
    Check ($ruList -eq "window: language list open: $ruAuto | English | $ruName | $ruRequest") "the list in Russian ($ruList)"
    Shot $p 'language_list_ru'
    $from = (LogText).Length; KeyPress $p 0x1B; [void](WaitLog $from 'window: language list closed' 5)
    $from = (LogText).Length; KeyPress $p 0x23; [void](ScrollState $from); Shot $p 'mods_ru'   # VK_END
    $from = (LogText).Length; PressSettings $p $ruName; [void](WaitLog $from 'window: language list open' 5)
    $from = (LogText).Length; PressSettings $p $ruAuto -Last
    $langShown = WaitLogText $from 'window shows: Settings: [^\r\n]*' 10
    if ($winLangCode -eq 'ru') { "  (Windows is Russian here: Automatic shows Russian; the English check is skipped)" } else {
        Check ((WaitLog $from 'language: en \(setting auto' 5) -and $langShown -match '\| Automatic \|' -and $langShown -match '\| Back$' -and (IniLanguage) -eq 'auto') "Language: Russian -> Automatic = English on this $winLangCode Windows (launcher.ini language=auto: '$(IniLanguage)')"
    }
    # the scrolling (user 2026-12-06: "a scrollbar in settings"): End / Home, a wheel notch, a click on the scrollbar
    # below its thumb, a drag of the thumb
    $from = (LogText).Length; KeyPress $p 0x23   # VK_END
    $scE = ScrollState $from
    Start-Sleep -Milliseconds 300; $rectsE = LastRects 'Settings'
    Check ($scE -and $scE[0] -eq $scE[1] -and $scE[1] -gt 0 -and $rectsE -match 'Improved Follow Camera@' -and $rectsE -notmatch 'Close the launcher when the game is ready@') "End: at the bottom ($(if ($scE) { "$($scE[0]) of $($scE[1])" })): the Mods rows can be clicked, the first rows are out of view"
    Shot $p 'settings_bottom'
    $from = (LogText).Length; KeyPress $p 0x24   # VK_HOME
    $scH = ScrollState $from
    Check ($scH -and $scH[0] -eq 0) "Home: back at the top ($($scH -join ', '))"
    $from = (LogText).Length; Wheel $p -120
    $scW = ScrollState $from
    Check ($scW -and $scW[0] -eq 42) "a mouse wheel notch down scrolls one row ($($scW -join ', '))"
    if ($scW) {
        $from = (LogText).Length; Click $p $scW[2] ($scW[4] - 4) 'the scrollbar below its thumb'
        $scP = ScrollState $from
        Check ($scP -and $scP[0] -gt $scW[0]) "a click on the scrollbar below the thumb scrolls a page down ($($scW[0]) -> $(if ($scP) { $scP[0] }))"
    }
    $from = (LogText).Length; KeyPress $p 0x24; $scH = ScrollState $from
    if ($scH) {
        $from = (LogText).Length; Drag $p $scH[2] (($scH[5] + $scH[6]) / 2) ($scH[4] + 40)
        $scD = ScrollState $from
        Check ($scD -and $scD[0] -eq $scD[1] -and (WaitLog $from 'window settings scroll: [^\r\n]*by the scrollbar dragged' 3)) "dragging the thumb to the bottom scrolls to the end ($(if ($scD) { "$($scD[0]) of $($scD[1])" }))"
    }
    $from = (LogText).Length; KeyPress $p 0x24; [void](ScrollState $from)
    # Settings -> Mods (section 39, a section of Settings since 2026-12-06; fixture Workshop: ACE and Pet Expansion
    # subscribed). The first window asked for the other 3 by default (written into the fixture game's user_settings.json
    # when it opened); a tick / untick is a request at once (no game runs here). A row is scrolled into view first
    function ModRow([string] $line, [string] $label) { $mm = [regex]::Match($line, '(?:window mods: |\| )' + [regex]::Escape($label) + ' (\[[x ]\]) ([^|]*)'); if ($mm.Success) { ($mm.Groups[1].Value + ' ' + $mm.Groups[2].Value).Trim() } else { '?' } }
    function FileRequests { $mo = & $Cli --cli mods --game $G 2>&1 | Out-String; $rl = [regex]::Match($mo, 'user_settings\.json requests: [^\r\n]*'); if ($rl.Success) { $rl.Value } else { '?' } }
    $from = (LogText).Length; Press $p 'Settings' 'Back'; [void](WaitLog $from 'window page: Main' 10)
    $from = (LogText).Length; Press $p 'Main' 'Settings'
    $modsLine = WaitLogText $from 'window mods: [^\r\n]*' 10
    $modsFit = WaitLogText $from 'window mods fit: [^\r\n]*' 5
    Check ((WaitLog $from 'window page: Settings' 5) -and $modsLine) "Settings shows the Mods section ($modsLine)"
    Check ((ModRow $modsLine 'ACE (Stonehearth ACE)') -eq '[x] Installed and on') "ACE: ticked, installed and on ($(ModRow $modsLine 'ACE (Stonehearth ACE)'))"
    Check ((ModRow $modsLine 'Building Expansion (ACE only)') -eq '[x] Subscribed at the next start' -and (ModRow $modsLine 'Combat Expansion (ACE only)') -eq '[x] Subscribed at the next start' -and
           (ModRow $modsLine 'Pet Expansion (ACE only)') -eq '[x] Subscribed' -and (ModRow $modsLine 'Improved Follow Camera') -eq '[x] Subscribed at the next start') 'the first-start defaults: all 4 ticked, 3 "Subscribed at the next start", Pet "Subscribed"'
    # 1.1.1 (user 2026-12-13): Hearthling Names and the Expanded Workshop item (hidden: no row, kept subscribed) are
    # subscribed by default too; their requests stay through every step below (the clicks only move Follow Camera's)
    Check ((ModRow $modsLine 'Hearthling Names') -eq '[x] Subscribed at the next start' -and $modsLine -notmatch 'stonehearth_expanded|Stonehearth Expanded') '1.1.1: Hearthling Names ticked too ("Subscribed at the next start"), the Expanded Workshop item has no row'
    Check ((FileRequests) -eq 'user_settings.json requests: 3766836432=subscribe, 3735200123=subscribe, 3698635161=subscribe, 3852296632=subscribe, 3847844415=subscribe') "and written into the fixture game's user_settings.json ($(FileRequests))"
    Check ($modsFit -eq 'window mods fit: every text fits (en)') "every text of the section fits its place ($modsFit)"
    Check ($modsLine -match "\| note: Each mod's On / Off is in the game: Settings") 'the note at the bottom: each mod''s own On / Off is in the game'
    $from = (LogText).Length; KeyPress $p 0x23; [void](ScrollState $from); Shot $p 'mods_en'   # VK_END
    $from = (LogText).Length; PressSettings $p 'Improved Follow Camera'
    $modsLine = WaitLogText $from 'window mods: [^\r\n]*' 10
    Check ((ModRow $modsLine 'Improved Follow Camera') -eq '[ ] Not subscribed' -and (FileRequests) -eq 'user_settings.json requests: 3766836432=subscribe, 3735200123=subscribe, 3852296632=subscribe, 3847844415=subscribe') "a click unticks Follow Camera: its pending request taken back ($(ModRow $modsLine 'Improved Follow Camera'); $(FileRequests))"
    $from = (LogText).Length; PressSettings $p 'Pet Expansion (ACE only)'
    $modsLine = WaitLogText $from 'window mods: [^\r\n]*' 10
    Check ((ModRow $modsLine 'Pet Expansion (ACE only)') -eq '[ ] Unsubscribed at the next start' -and (FileRequests) -match '3730494182=unsubscribe') "a click unticks Pet Expansion (subscribed): unsubscribe at the next start ($(ModRow $modsLine 'Pet Expansion (ACE only)'))"
    Shot $p 'mods_en_changed'
    $from = (LogText).Length; PressSettings $p 'Pet Expansion (ACE only)'
    $modsLine = WaitLogText $from 'window mods: [^\r\n]*' 10
    $from2 = (LogText).Length; PressSettings $p 'Improved Follow Camera'
    $modsLine2 = WaitLogText $from2 'window mods: [^\r\n]*' 10
    Check ((ModRow $modsLine 'Pet Expansion (ACE only)') -eq '[x] Subscribed' -and (ModRow $modsLine2 'Improved Follow Camera') -eq '[x] Subscribed at the next start' -and
           (FileRequests) -eq 'user_settings.json requests: 3766836432=subscribe, 3735200123=subscribe, 3852296632=subscribe, 3847844415=subscribe, 3698635161=subscribe') "two more clicks put both back ($(FileRequests))"
    # the ACE switch: unticking it asks "Unsubscribe from ACE?" (No = switched off only, Yes = also an unsubscribe
    # request); while ACE is off the 3 ACE-only mods are greyed out ("Needs ACE") and a click on them changes nothing
    function AceLine { $mo = & $Cli --cli mods --game $G 2>&1 | Out-String; $al = [regex]::Match($mo, '(?m)^ace: [^\r\n]*'); if ($al.Success) { $al.Value } else { '?' } }
    $from = (LogText).Length; PressSettings $p 'ACE (Stonehearth ACE)'
    $ask = WaitLogText $from 'window message: Unsubscribe from ACE\?[^\r\n]*' 10
    Check ($ask -and $ask -notmatch 'too' -and $ask -match 'Yes: Steam removes it' -and $ask -match 'No: ACE stays subscribed') "unticking ACE asks: $ask"
    Check ((ButtonAt 'Message' 'Yes' $from) -and (ButtonAt 'Message' 'No' $from)) 'the question has the buttons Yes and No'
    Check ((AceLine) -match '^ace: installed \(steam_workshop\), off - ') "ACE is switched off before the answer (closing the question = No) ($(AceLine))"
    Shot $p 'mods_ace_question'
    $from = (LogText).Length; Press $p 'Message' 'No'
    $modsLine = WaitLogText $from 'window mods: [^\r\n]*' 10
    $scQ = ScrollState $from
    Check ((WaitLog $from 'window page: Settings' 5) -and $scQ -and $scQ[0] -gt 0) "No: back on Settings where it was, at the Mods (scroll $(if ($scQ) { $scQ[0] }))"
    Check ((ModRow $modsLine 'ACE (Stonehearth ACE)') -eq '[ ] Installed, switched off' -and (FileRequests) -eq 'user_settings.json requests: 3766836432=subscribe, 3735200123=subscribe, 3852296632=subscribe, 3847844415=subscribe, 3698635161=subscribe') "No: ACE switched off only, no unsubscribe request ($(ModRow $modsLine 'ACE (Stonehearth ACE)'); $(FileRequests))"
    Check ((ModRow $modsLine 'Combat Expansion (ACE only)') -eq '[x] [off] Subscribed at the next start. Needs ACE: off while ACE is off.' -and (ModRow $modsLine 'Pet Expansion (ACE only)') -eq '[x] [off] Subscribed. Needs ACE: off while ACE is off.' -and (ModRow $modsLine 'Improved Follow Camera') -eq '[x] Subscribed at the next start') "the ACE-only mods greyed out with 'Needs ACE', Follow Camera not ($(ModRow $modsLine 'Pet Expansion (ACE only)'))"
    Check ((WaitLogText $from 'window mods fit: [^\r\n]*' 5) -eq 'window mods fit: every text fits (en)') 'every text still fits'
    Shot $p 'mods_ace_off'
    $from = (LogText).Length; PressSettings $p 'Pet Expansion (ACE only)'; Start-Sleep -Milliseconds 1500
    Check ((FileRequests) -notmatch '3730494182' -and -not (WaitLog $from 'mods: cy_pet_expansion (un)?ticked' 1)) 'a click on a greyed-out mod changes nothing'
    $from = (LogText).Length; PressSettings $p 'ACE (Stonehearth ACE)'
    $modsLine = WaitLogText $from 'window mods: [^\r\n]*' 10
    Check ((ModRow $modsLine 'ACE (Stonehearth ACE)') -eq '[x] Installed and on' -and (ModRow $modsLine 'Pet Expansion (ACE only)') -eq '[x] Subscribed' -and -not (WaitLog $from 'window message: ' 1) -and (AceLine) -match ', on - ') 'ticking ACE again: on, no question, the ACE-only mods active again'
    $from = (LogText).Length; PressSettings $p 'ACE (Stonehearth ACE)'
    [void](WaitLogText $from 'window message: Unsubscribe from ACE\?[^\r\n]*' 10)
    $from = (LogText).Length; Press $p 'Message' 'Yes'
    $modsLine = WaitLogText $from 'window mods: [^\r\n]*' 10
    Check ((ModRow $modsLine 'ACE (Stonehearth ACE)') -eq '[ ] Off. Unsubscribed at the next start.' -and (FileRequests) -eq 'user_settings.json requests: 3766836432=subscribe, 3735200123=subscribe, 3852296632=subscribe, 3847844415=subscribe, 3698635161=subscribe, 1577375188=unsubscribe' -and (AceLine) -match ', off, request unsubscribe \(written\) - ') "Yes: switched off and an unsubscribe request for ACE ($(FileRequests))"
    Shot $p 'mods_ace_unsubscribed'
    $from = (LogText).Length; PressSettings $p 'ACE (Stonehearth ACE)'
    $modsLine = WaitLogText $from 'window mods: [^\r\n]*' 10
    Check ((ModRow $modsLine 'ACE (Stonehearth ACE)') -eq '[x] Installed and on' -and (FileRequests) -eq 'user_settings.json requests: 3766836432=subscribe, 3735200123=subscribe, 3852296632=subscribe, 3847844415=subscribe, 3698635161=subscribe' -and (AceLine) -match ', on - Installed and on$') "ticked again: on, the unsubscribe taken back ($(FileRequests))"
    Check ((LogText).Substring($script:WinFrom) -notmatch 'window page: Mods') 'no Mods page was opened anywhere (the Mods are a section of Settings)'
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

    "== window 3d: the link icons (user 2026-12-13): Steam - Discord - GitHub - Ko-fi each open their page (SHEXP_TEST_NO_BROWSER: logged, not opened), the same addresses as the title screen's (hook\src\open_url.h kLinks)"
    $hookLinks = [IO.File]::ReadAllText("$Repo\hook\src\open_url.h")
    $p = OpenWindow $NoDiscordPre
    foreach ($li in @(@('Other mods by Cyber', 'project_steam'), @('Stonehearth Expanded Discord', 'project_discord'),
                      @('Stonehearth Expanded on GitHub', 'project_page'), @('Support the Project on Ko-fi', 'project_kofi'))) {
        $want = [regex]::Match($hookLinks, '\{ "' + $li[1] + '",\s*"([^"]+)"').Groups[1].Value
        $from = (LogText).Length; Press $p 'Main' $li[0]
        Check ($want -and (WaitLog $from ('link: TEST: browser not opened \(SHEXP_TEST_NO_BROWSER\): ' + [regex]::Escape($want) + '\s') 10)) "link icon '$($li[0])': $want (logged, not opened)"
        Start-Sleep -Milliseconds 300
    }
    CloseWindow $p
    Check ($p.WaitForExit(5000)) 'the window closes'

    "== window 3c: the update check (release item 33): GitHub's release list from a local stand-in; a newer release makes the big button a yellow UPDATE for good, PLAY rises above it; Steam's Play is held for it (SHEXP_TEST_NO_BROWSER: logged, not opened)"
    $ucListener = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback, 0); $ucListener.Start()
    $ucPort = ([Net.IPEndPoint]$ucListener.LocalEndpoint).Port
    $ucSeen = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList))
    $relPage = 'https://github.com/cybermp4/stonehearth_expanded/releases'
    $ucVer = ((& $Cli --version 2>&1 | Out-String).Trim() -split ' ')[0]
    $ucRoutes = @{
        # (9.9.9: a release far above ours; it was 1.0.0, which the launcher itself is since the 1.0 freeze: no UPDATE, the run hung)
        '/newer' = @{ body = '[{"tag_name":"v9.9.9","html_url":"' + $relPage + '/tag/v9.9.9","draft":false,"prerelease":false}]' }
        '/same'  = @{ body = '[{"tag_name":"v' + $ucVer + '","html_url":"' + $relPage + '/tag/v' + $ucVer + '","draft":false,"prerelease":true}]' }
        '/slow'  = @{ body = '[]'; delay = 5000 }
    }
    $ucRs = [powershell]::Create()
    [void]$ucRs.AddScript({
        param($listener, $routes, $seen)
        while ($true) {
            try { $c = $listener.AcceptTcpClient() } catch { break }
            try {
                $s = $c.GetStream(); $s.ReadTimeout = 5000
                $buf = New-Object byte[] 8192; $got = New-Object Text.StringBuilder
                while ($got.ToString().IndexOf("`r`n`r`n") -lt 0) { $k = $s.Read($buf, 0, $buf.Length); if ($k -le 0) { break }; [void]$got.Append([Text.Encoding]::ASCII.GetString($buf, 0, $k)) }
                $head = $got.ToString(); [void]$seen.Add($head)
                $r = $routes[(($head -split "`r`n")[0] -replace '^GET (\S+) HTTP/1\.\d$', '$1')]; if (-not $r) { $r = @{ body = '[]' } }
                if ($r.delay) { Start-Sleep -Milliseconds $r.delay }
                $bytes = [Text.Encoding]::UTF8.GetBytes([string]$r.body)
                $hdr = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: application/json`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`n`r`n")
                $s.Write($hdr, 0, $hdr.Length); $s.Write($bytes, 0, $bytes.Length); $s.Flush()
            } catch { } finally { $c.Close() }
        }
    }).AddArgument($ucListener).AddArgument($ucRoutes).AddArgument($ucSeen)
    $ucAsync = $ucRs.BeginInvoke()
    function UcEnv([string] $route) { @{ SHEXP_TEST_UPDATE_URL = "http://127.0.0.1:$ucPort$route" } }
    function EndWindow($p) { if (-not $p.WaitForExit(8000)) { CloseWindow $p; [void]$p.WaitForExit(5000) } }   # (after a start: auto-close, else the close button)
    $arrowLabel = [string][char]0x25B2
    try {
        $null = & $Cli --cli set update_seen none --game $G 2>&1   # (no earlier check's result)
        # 1. a newer release: UPDATE in PLAY's place, and it stays UPDATE after the click
        $fromU = (LogText).Length
        $p = OpenWindow $NoDiscordPre '1' $false (UcEnv '/newer')
        Check (WaitLog $fromU 'update check: a newer release, 9\.9\.9 ' 15) 'the window asks the stand-in in the background: a newer release, 9.9.9'
        $shownU = WaitLogText $fromU 'window shows: Main: Status: Update available[^\r\n]*' 10
        Check ($shownU -match 'Status: Update available: Stonehearth Expanded 9\.9\.9 on GitHub' -and $shownU -match '\| UPDATE \[yellow\]' -and $shownU -notmatch 'PLAY \[green\]') "PLAY's place: the yellow UPDATE, and the status line says which release ($shownU)"
        Shot $p '3c_1_update'
        $fromC = (LogText).Length; Press $p 'Main' 'UPDATE'
        Check (WaitLog $fromC ('update: TEST: browser not opened \(SHEXP_TEST_NO_BROWSER\): ' + [regex]::Escape("$relPage/tag/v9.9.9")) 10) 'UPDATE opens the release''s GitHub page (logged, not opened in the test)'
        $shownC = WaitLogText $fromC 'window shows: Main: [^\r\n]*' 10
        Check ($shownC -match 'Status: The page of Stonehearth Expanded 9\.9\.9 is open in your browser' -and $shownC -match 'UPDATE \[yellow\]' -and $shownC -notmatch 'PLAY \[green\]') "after the click the big button stays UPDATE ($shownC)"
        Shot $p '3c_2_update_page_opened'
        Check ($ucSeen.Count -eq 1 -and [string]$ucSeen[0] -match '(?m)^User-Agent: StonehearthExpanded-Launcher/') "one request for the window ($($ucSeen.Count)), with the launcher's User-Agent"
        # 2. hover: PLAY rises directly above UPDATE, stays while the mouse is on it, goes when the mouse leaves both
        $xyU = ButtonAt 'Main' 'UPDATE'
        $fromH = (LogText).Length; HoverAt $p $xyU[0] $xyU[1]
        Check (WaitLog $fromH 'window: play menu open \(hover\)' 5) 'pointing at UPDATE opens the rising menu'
        $xyP = ButtonAt 'Main' 'PLAY' $fromH 5
        Check ($xyP -and [math]::Abs($xyP[0] - $xyU[0]) -lt 1 -and [math]::Abs(($xyU[1] - $xyP[1]) - 52) -lt 1) "PLAY is directly above UPDATE (PLAY at $($xyP -join ','), UPDATE at $($xyU -join ','))"
        if ($xyP) { HoverAt $p $xyP[0] $xyP[1] }; Start-Sleep -Milliseconds 700
        Shot $p '3c_3_hover_menu'
        Check (-not ((LogText).Substring($fromH) -match 'window: play menu closed')) 'the mouse on PLAY keeps it open'
        HoverAt $p 120 120
        Check (WaitLog $fromH 'window: play menu closed' 5) 'leaving UPDATE and PLAY closes it'
        # 3. the arrow (touch, no hover): the menu stays open; its PLAY plays the installed version as PLAY does
        $fromA = (LogText).Length; Press $p 'Main' $arrowLabel
        Check (WaitLog $fromA 'window: play menu open \(arrow\)' 5) 'the arrow on UPDATE opens it to stay'
        HoverAt $p 120 120; Start-Sleep -Milliseconds 700
        Check (-not ((LogText).Substring($fromA) -match 'window: play menu closed')) 'it stays open when the mouse leaves'
        Shot $p '3c_4_arrow_menu'
        $fromP = (LogText).Length; Press $p 'Main' 'PLAY'
        Check ((WaitLog $fromP 'window: play menu: PLAY' 5) -and (WaitLog $fromP 'start: Ready TEST: the game would start now \(Expanded\)' 30)) "its PLAY runs the installed version's start (every check, stopped before Steam by SHEXP_TEST_NO_GAME)"
        EndWindow $p
        # 4. the keyboard: Up opens the menu, Esc closes only the menu, Up + Enter plays (the result of 1 is cached: UPDATE at once)
        $fromK = (LogText).Length
        $p = OpenWindow $NoDiscordPre '1' $false (UcEnv '/newer')
        Check (WaitLog $fromK 'update check: a newer release seen at the last check \([^)]*\): 9\.9\.9' 10) "the last check's result shows UPDATE at once (the check runs again)"
        [void](WaitLog $fromK 'window shows: Main: Status: Update available' 10)
        KeyPress $p 0x26
        Check (WaitLog $fromK 'window: play menu open \(keyboard\)' 5) 'the Up key opens the menu'
        Shot $p '3c_5_keyboard_menu'
        KeyPress $p 0x1B
        Check ((WaitLog $fromK 'window: play menu closed' 5) -and -not $p.WaitForExit(800)) 'Esc closes the menu, not the window'
        $fromP = (LogText).Length; KeyPress $p 0x26; Start-Sleep -Milliseconds 300; KeyPress $p 0x0D
        Check ((WaitLog $fromP 'window: play menu: PLAY' 5) -and (WaitLog $fromP 'start: Ready TEST: the game would start now' 30)) 'Up, then Enter: PLAY'
        EndWindow $p
        # 5. run as administrator (the M2 rule, as for the bug report's page): no browser, the page is named in the window
        $fromE = (LogText).Length
        $env5 = UcEnv '/newer'; $env5['SHEXP_TEST_ELEVATED'] = '1'
        $p = OpenWindow $NoDiscordPre '1' $false $env5
        [void](WaitLog $fromE 'update check: a newer release' 15); Start-Sleep -Milliseconds 800
        $fromC = (LogText).Length; Press $p 'Main' 'UPDATE'
        Check (WaitLog $fromC 'elevated \(run as administrator\): no browser for the update page' 10) 'as administrator: no browser for the update page'
        $shownE = WaitLogText $fromC 'window shows: Main: [^\r\n]*' 10
        Check ($shownE -match 'Running as administrator, so no browser was opened' -and $shownE -match [regex]::Escape("The new release: $relPage/tag/v9.9.9")) "the page is named in the window instead ($shownE)"
        Shot $p '3c_6_elevated'
        CloseWindow $p
        Check ($p.WaitForExit(5000)) 'the window closes'
        # 5b. Russian (release item 13): the longer texts keep clear of the risen PLAY - for the screenshots (the log lines
        # stay English); Enter with the menu closed is UPDATE
        $langFileU = "$G\stonehearth_expanded\launcher.ini"
        $langBeforeU = [regex]::Match([IO.File]::ReadAllText($langFileU), '(?m)^language=([^\r\n]*)').Groups[1].Value
        $null = & $Cli --cli set language ru --game $G 2>&1
        try {
            $fromR = (LogText).Length
            $p = OpenWindow $NoDiscordPre '1' $false (UcEnv '/newer')
            [void](WaitLog $fromR 'update check: a newer release' 15); Start-Sleep -Milliseconds 800
            KeyPress $p 0x26
            Check (WaitLog $fromR 'window: play menu open \(keyboard\)' 5) 'in Russian: the Up key opens the menu'
            Shot $p '3c_10_ru_menu'
            KeyPress $p 0x1B; [void](WaitLog $fromR 'window: play menu closed' 5)
            $fromR2 = (LogText).Length; KeyPress $p 0x0D
            Check (WaitLog $fromR2 'update: TEST: browser not opened' 10) 'in Russian: Enter with the menu closed = UPDATE (the page: logged)'
            KeyPress $p 0x26; [void](WaitLog $fromR2 'window: play menu open' 5)
            Shot $p '3c_11_ru_page_opened_menu'
            KeyPress $p 0x1B; [void](WaitLog $fromR2 'window: play menu closed' 5)
            CloseWindow $p
            Check ($p.WaitForExit(5000)) 'the window closes'
        } finally { $null = & $Cli --cli set language $(if ($langBeforeU) { $langBeforeU } else { 'auto' }) --game $G 2>&1 }
        # 6. Steam's Play with the launch option (S2): the window started as Steam starts it ("<game>\Stonehearth.exe")
        $s2Args = '"' + "$G\Stonehearth.exe" + '"'
        # (user 2026-12-06, before 1.0: Steam's Play opens the window and waits for PLAY; it no longer starts the game itself)
        #  a. a newer release known (the cached 9.9.9; the stand-in agrees): the window waits with UPDATE; PLAY above it runs Steam's start
        $fromS = (LogText).Length
        $p = OpenWindow $NoDiscordPre '1' $false (UcEnv '/newer') $s2Args
        Check (WaitLog $fromS 'steam play: the window waits for PLAY' 10) "Steam's Play, a newer release known: the window waits for PLAY"
        Start-Sleep -Milliseconds 3000
        Check (-not ((LogText).Substring($fromS) -match 'start: (Running|Ready)')) 'nothing was started'
        $shownS = WaitLogText $fromS 'window shows: Main: Status: Update available[^\r\n]*' 10
        Check ($shownS -match 'UPDATE \[yellow\]') "the window: UPDATE ($shownS)"
        Shot $p '3c_7_steam_play_update'
        $fromP = (LogText).Length; Press $p 'Main' $arrowLabel; [void](WaitLog $fromP 'window: play menu open' 5)
        Shot $p '3c_8_steam_play_update_menu'
        Press $p 'Main' 'PLAY'
        Check ((WaitLog $fromP 'window: play menu: PLAY' 5) -and (WaitLog $fromP 'start: Ready TEST: the game would start now' 30)) "its PLAY runs Steam's start"
        EndWindow $p
        #  b. nothing newer: the window waits with PLAY (nothing starts by itself); PLAY runs Steam's start
        $null = & $Cli --cli set update_seen none --game $G 2>&1
        $fromS = (LogText).Length
        $p = OpenWindow $NoDiscordPre '1' $false (UcEnv '/same') $s2Args
        Check (WaitLog $fromS 'steam play: the window waits for PLAY' 10) "Steam's Play, no newer release: the window waits for PLAY"
        [void](WaitLog $fromS 'update check: no newer release' 10); Start-Sleep -Milliseconds 3000
        Check (-not ((LogText).Substring($fromS) -match 'start: (Running|Ready)')) 'nothing was started (also after the check answered)'
        Shot $p '3c_6b_steam_play_waits'
        $fromP = (LogText).Length; Press $p 'Main' 'PLAY'
        Check (WaitLog $fromP 'start: Ready TEST: the game would start now' 30) "PLAY runs Steam's start"
        EndWindow $p
        # 7. launcher.ini update_check=0: no request at all, PLAY as before
        $null = & $Cli --cli set update_check 0 --game $G 2>&1
        $ucBefore = $ucSeen.Count; $fromO = (LogText).Length
        $p = OpenWindow $NoDiscordPre '1' $false (UcEnv '/newer')
        Check ((WaitLog $fromO 'update check: off \(launcher\.ini update_check=0\)' 10) -and $ucSeen.Count -eq $ucBefore) 'launcher.ini update_check=0: the window makes no request'
        $shownO = WaitLogText $fromO 'window shows: Main: [^\r\n]*' 10
        Check ($shownO -match 'PLAY \[green\]') "and shows PLAY as before ($shownO)"
        Shot $p '3c_9_check_off_play'
        CloseWindow $p
        Check ($p.WaitForExit(5000)) 'the window closes'
        $null = & $Cli --cli set update_check 1 --game $G 2>&1
        $null = & $Cli --cli set update_seen none --game $G 2>&1
    } finally {
        $ucListener.Stop()
        try { [void]$ucRs.EndInvoke($ucAsync) } catch { }
        $ucRs.Dispose()
    }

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
    Check ($shown -match 'Repair' -and $shown -match 'Uninstall' -and $shown -match 'Lower memory use' -and $shown -notmatch "Steam's Play button" -and $shown -match 'Close the launcher when the game is ready') "player Settings keep Repair, Uninstall, Lower memory use and the launcher options; Steam's Play button needs no choice ($shown)"
    # user 2026-11-23: the game folder is shown in Settings (not on the main page), with Open folder (Explorer: logged here)
    Check ($shown -match '\bGame folder\b' -and $shown -match '\bOpen folder\b') 'player Settings show the game folder with Open folder'
    $from = (LogText).Length; PressSettings $p 'Open folder'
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

    "== window 1d: Steam's Play button opens the launcher, set by INSTALL and at the launcher's start, on FIXTURE Steam accounts (GitHub issue 20; never the real Steam)"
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
    [void][IO.Directory]::CreateDirectory("$SF\steamapps")
    [IO.File]::WriteAllText("$SF\steamapps\appmanifest_253250.acf", "`"AppState`"`n{`n`t`"appid`"`t`"253250`"`n`t`"installdir`"`t`"$(Esc $G)`"`n}`n")
    $steamOn = @{ SHEXP_TEST_STEAM_DIR = $SF; SHEXP_TEST_STEAM_RUNNING = '1' }; $steamOff = @{ SHEXP_TEST_STEAM_DIR = $SF; SHEXP_TEST_STEAM_RUNNING = '0' }
    # (built in steps: a quoted text inside $() inside a quoted text loses its inner quotes in Windows PowerShell)
    $want101 = '"' + (Esc $ours) + '"'; $want202 = '"' + (Esc ($ours + ' -windowed "-x=a b"')) + '"'
    function IsSet { (SteamText '101').Contains($want101) -and (SteamText '202').Contains($want202) -and (SameBytes '303') }
    function PutBack { foreach ($k in $steamOff.Keys) { Set-Item "Env:\$k" $steamOff[$k] }; try { & $Cli --cli launch-option remove --game $G 2>&1 | Out-Null } finally { foreach ($k in $steamOff.Keys) { Remove-Item "Env:\$k" } } }
    # an install that was killed: the window then offers INSTALL from the payload it has
    function KillInstall { $env:SHEXP_TEST_FAULT = 'install-payload'; try { & $Cli --cli install --no-backup --game $G --payload $PayloadDir 2>&1 | Out-Null } catch { } finally { Remove-Item Env:\SHEXP_TEST_FAULT } }
    $p = OpenWindow $NoDiscordPre '1' $false $steamOn
    Check (WaitLog $script:WinFrom 'steam launch option: to be set, but Steam is running' 10) 'the launcher starts with Steam open: it waits, nothing is asked'
    $from = (LogText).Length; Press $p 'Main' 'Settings'
    $shown = WaitLogText $from 'window shows: Settings: [^\r\n]*' 10
    Check ($shown -and $shown -notmatch "Steam's Play button|Set it for me|\bCopy\b") "Settings has no choice for Steam's Play button any more ($shown)"
    Check ((SameBytes '101') -and (SameBytes '202')) 'nothing written while Steam runs'
    CloseWindow $p; Check ($p.WaitForExit(5000)) 'the window closes'
    $p = OpenWindow $NoDiscordPre '1' $false $steamOff
    Check ((WaitLog $script:WinFrom 'steam launch option: set by the launcher' 10) -and (IsSet)) 'the launcher starts with Steam closed: both accounts with Stonehearth set, their own options kept, the third untouched'
    Shot $p 'steam_play_set_at_start'
    CloseWindow $p; Check ($p.WaitForExit(5000)) 'the window closes'
    PutBack
    Check ((SameBytes '101') -and (SameBytes '202') -and (SameBytes '303')) 'put back: every file byte for byte as before'
    foreach ($answer in 'Later', 'Close Steam now') {
        KillInstall
        $p = OpenWindow $NoDiscordPre '1' $false $steamOn
        $from = (LogText).Length; Press $p 'Main' 'INSTALL'
        $inst = WaitLogText $from 'window message: (Installed|Stopped|Error|Refused)[^\r\n]*' 120
        Check ($inst -match '^window message: Installed' -and $inst -notmatch "Steam's Play button") "INSTALL with Steam open: installed ($inst)"
        $from = (LogText).Length; Press $p 'Message' 'OK'
        $ask = WaitLogText $from "window message: Steam's Play button: [^\r\n]*" 10
        $shown = WaitLogText $from 'window rects: Message [^\r\n]*' 10   # ("window shows" comes only with a change of page: this is Message after Message)
        Check ($ask -match 'Steam has to be closed for that' -and $shown -match 'Close Steam now' -and $shown -match 'Later' -and $shown -notmatch 'Set it for me|Not now') "then the one step that is left: Close Steam now or Later ($shown)"
        if ($answer -eq 'Later') { Shot $p 'steam_play_one_step_left' }
        $from = (LogText).Length; Press $p 'Message' $answer
        if ($answer -eq 'Later') {
            Check ((WaitLog $from 'window page: Main' 10) -and (SameBytes '101') -and (SameBytes '202')) 'Later: the main page, nothing written'
        } else {
            $done = WaitLogText $from "window message: Steam's Play button: [^\r\n]*" 20
            Check (WaitLog $from 'TEST: Steam not really asked to close' 5) 'Close Steam now: simulated in the test (the real Steam is never closed by a dev build)'
            Check ($done -match 'now opens this launcher' -and $done -match 'You can start Steam again' -and (IsSet)) "Close Steam now: set ($done)"
            $from = (LogText).Length; Press $p 'Message' 'OK'
            Check (WaitLog $from 'window page: Main' 10) 'OK: the main page'
        }
        CloseWindow $p; Check ($p.WaitForExit(5000)) 'the window closes'
    }
    PutBack; KillInstall
    $p = OpenWindow $NoDiscordPre '1' $false $steamOff
    PutBack   # (the start itself has set it: undone, so INSTALL has to do it)
    $from = (LogText).Length; Press $p 'Main' 'INSTALL'
    $inst = WaitLogText $from 'window message: (Installed|Stopped|Error|Refused)[^\r\n]*' 120
    Check ($inst -match "^window message: Installed" -and $inst -match "Steam's Play button now opens this launcher" -and (IsSet)) "INSTALL with Steam closed: set as part of it, said in the Installed message ($inst)"
    $from = (LogText).Length; Press $p 'Message' 'OK'
    Check (WaitLog $from 'window page: Main' 10) 'OK: the main page, no question'
    # uninstall: "Close Steam now" comes first (the uninstall itself: window 6, offline_test)
    CloseWindow $p; Check ($p.WaitForExit(5000)) 'the window closes'
    $p = OpenWindow $NoDiscordPre '1' $false $steamOn
    $from = (LogText).Length; Press $p 'Main' 'Settings'; [void](WaitLog $from 'window page: Settings' 10)
    $from = (LogText).Length; PressSettings $p "Uninstall$([char]0x2026)"; [void](WaitLog $from 'window page: Uninstall' 10)
    Shot $p 'steam_play_uninstall_page'
    $from = (LogText).Length; Press $p 'Uninstall' 'Uninstall'
    $ask = WaitLogText $from 'window message: Steam is running[^\r\n]*' 10
    $shown = WaitLogText $from 'window shows: Message: [^\r\n]*' 10
    Check ($ask -match 'put Stonehearth.s launch option back' -and $shown -match 'Close Steam now' -and $shown -match 'Uninstall anyway' -and $shown -match 'Cancel') "Uninstall with Steam open: asks first ($shown)"
    $from = (LogText).Length; Press $p 'Message' 'Cancel'
    Check (WaitLog $from 'window page: Uninstall' 10) 'Cancel: back on the Uninstall page'
    CloseWindow $p; Check ($p.WaitForExit(5000)) 'the window closes'
    PutBack
    Check ((SameBytes '101') -and (SameBytes '202') -and (SameBytes '303') -and -not (Test-Path -LiteralPath "$G\stonehearth_expanded\steam_launch_option.json")) 'put back: every file byte for byte as before, the record gone'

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
    while ((Get-Date) -lt $t -and -not $done) { Start-Sleep -Milliseconds 500; if (Test-Path -LiteralPath $ul) { $s = ReadShared $ul; if ($s.Length -gt $ulFrom -and $s.Substring([Math]::Min($ulFrom, $s.Length)) -match 'window message: Uninstalled') { $done = $true } } }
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
