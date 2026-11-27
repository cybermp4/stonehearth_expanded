# launcher\test\play_start_test.ps1 - PLAY starts from a clean install, counted (coordinator 2026-11-23, for the final
# package test: the hook's start-up order changed - the browser factory is patched and the user settings are applied
# ~0.1 s after start, before mh_early's wait - so starts are counted again).
# -Runs starts with the Modern interface (ShUiHost), then -ClassicRuns with ui_host=0 (Chrome 54), each through the
# INSTALLED release launcher's PLAY (--cli play, as the desktop shortcut's PLAY does), and every one must:
#   - reach the title screen: the launcher's own "Ready" (the hook reports the menu); no DevTools are used, since a
#     player install must not listen on them;
#   - run on the wanted engine: hook.log of that start has "ui_host: ON" (Modern) or not (Classic), and no
#     ui_host_failed.txt is left (a remembered failure would turn the next starts into Classic silently);
#   - not crash (Windows' record of the game or ShUiHost from this folder), also during -IdleSeconds at the title;
#   - leave nothing listening on 127.0.0.1:1338 / 1339 from this folder's processes (the game, ShUiHost).
# Then the window is closed (WM_CLOSE; killed after 60 s, noted).
# Run AFTER clean_install_test.ps1 -Steps prepare,download -FromZip <zip> (a fresh stock copy + the unpacked release zip).
# The caller claims the game slot (-ExpectSlot = its busy line). Never with the user's Discord running (the hook's Rich
# Presence would talk to it). Never the dev copy or a protected folder (dev guard + SHEXP_PROTECT); nothing written to
# Documents (--no-backup); the files are uninstalled at the end.
# -IconShotDir <dir> (beta 2, the window icon): at the first Modern start, tools\window_icon_probe.ps1 reads the game
# window's icons (WM_GETICON big / small against stonehearth_expanded.ico, the class icon, the exe's icon) and takes a
# picture of the taskbar; ONLY the game's own button is kept (found by matching our icon in it) as
# <dir>\game_taskbar_button.png, and the taskbar picture itself is deleted at once (it shows the player's other programs).
# -NoDiscord (the user's Discord stays open; beta 2 package test, coordinator 2026-11-23): discord=0 in
# x64\stonehearth_expanded\features.user.ini before every start (the hook then runs no Discord code and never opens the pipe), the
# Discord refusals skipped, and every start's hook.log checked for it (no "discord presence (" line).
param([string] $Work = 'C:\Dev\shexp_clean', [int] $Runs = 10, [int] $ClassicRuns = 1, [int] $IdleSeconds = 30,
      [Parameter(Mandatory)] [string] $ExpectSlot, [string] $IconShotDir = '', [switch] $NoDiscord)
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
. "$PSScriptRoot\dev_local.ps1"; $Note = SlotNotePath
$Work = [IO.Path]::GetFullPath($Work).TrimEnd('\')
$G = "$Work\Stonehearth"; $D = "$Work\download\StonehearthExpanded"; $Exe = "$D\StonehearthExpanded.exe"; $Inst = "$G\stonehearth_expanded\StonehearthExpanded.exe"
$DevCli = "$Repo\launcher\build\StonehearthExpanded.exe"
$UserIni = "$G\x64\stonehearth_expanded\features.user.ini"
$Run = "$Work\runs\$(Get-Date -Format yyyyMMdd_HHmmss)_play"; [void][IO.Directory]::CreateDirectory($Run)
$script:fails = 0
function Log([string] $m) { $l = "{0:HH:mm:ss}  {1}" -f (Get-Date), $m; $l; Add-Content -LiteralPath "$Run\result.txt" -Value $l -Encoding utf8 }
function Check([bool] $ok, [string] $what) { if ($ok) { Log "PASS  $what" } else { Log "FAIL  $what"; $script:fails++ } }
function SlotText { (Get-Content -LiteralPath $Note -Raw).Trim([char]0xFEFF).Trim() }
function Sha([string] $f) { (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash.ToLowerInvariant() }
function OurProcs([string[]] $names) { @(Get-Process -Name $names -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)" -like "$G\*" }) }
function GameProc { OurProcs @('Stonehearth', 'Stonehearth_Expanded') }
# listeners on the DevTools ports that belong to this folder's processes (other sessions' games may use them: not ours)
function OurListeners {
    @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.LocalPort -in 1338, 1339 } | ForEach-Object {
        $pp = (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).Path
        if ($pp -like "$G\*") { "$($_.LocalAddress):$($_.LocalPort) ($([IO.Path]::GetFileName($pp)))" } })
}
# this start's hook.log (the hook names the game's pid in its first line)
function HookLogOf([datetime] $since, [int] $gamePid) {
    foreach ($d in @(Get-ChildItem "$G\stonehearth_expanded\logs" -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
        $f = "$($d.FullName)\hook.log"
        if ((Test-Path $f) -and (Get-Item $f).LastWriteTime -ge $since -and (Select-String -Path $f -Pattern "stonehearth_expanded loaded into pid $gamePid\b" -Quiet)) { return $f }
    }
    return $null
}
# Windows' crash records since $since of the game or ShUiHost from this folder
function CrashesSince([datetime] $since) {
    @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000; StartTime = $since } -ErrorAction SilentlyContinue |
        Where-Object { $_.Message -match '(Stonehearth(_Expanded)?|ShUiHost)\.exe' -and $_.Message.Contains($G + '\') } | ForEach-Object {
            $m = $_.Message
            "{0} {1} {2} +{3}" -f [regex]::Match($m, 'Faulting application name: ([^,\r\n]+)').Groups[1].Value, [regex]::Match($m, 'Faulting module name: ([^,\r\n]+)').Groups[1].Value,
                [regex]::Match($m, 'Exception code: (0x[0-9a-fA-F]+)').Groups[1].Value, [regex]::Match($m, 'Fault offset: (0x[0-9a-fA-F]+)').Groups[1].Value })
}
function FailedMarker { @(Get-ChildItem -LiteralPath $G -Recurse -Filter 'ui_host_failed.txt' -ErrorAction SilentlyContinue | ForEach-Object FullName) }
# -IconShotDir: where our icon sits in a taskbar picture (mean colour difference over the icon's opaque pixels, at a few
# sizes); returns x, y, size, score (lower = closer), or null
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing @'
using System; using System.Drawing; using System.Drawing.Imaging; using System.Runtime.InteropServices;
public static class ShexpTaskbarMatch {
    static int[] Px(Bitmap b) {
        var d = b.LockBits(new Rectangle(0, 0, b.Width, b.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        var a = new int[b.Width * b.Height];
        for (int y = 0; y < b.Height; y++) Marshal.Copy(d.Scan0 + y * d.Stride, a, y * b.Width, b.Width);
        b.UnlockBits(d); return a;
    }
    public static double[] Find(Bitmap img, Bitmap tpl) {
        int[] I = Px(img), T = Px(tpl); int W = img.Width, H = img.Height, w = tpl.Width, h = tpl.Height;
        var opaque = new System.Collections.Generic.List<int>();
        for (int i = 0; i < T.Length; i++) if (((T[i] >> 24) & 0xFF) > 200) opaque.Add(i);
        if (opaque.Count == 0 || w > W || h > H) return null;
        double best = double.MaxValue; int bx = -1, by = -1;
        for (int y = 0; y + h <= H; y++)
            for (int x = 0; x + w <= W; x++) {
                long s = 0; int n = 0;
                foreach (int i in opaque) {
                    int t = T[i], p = I[(y + i / w) * W + x + i % w];
                    s += Math.Abs(((t >> 16) & 0xFF) - ((p >> 16) & 0xFF)) + Math.Abs(((t >> 8) & 0xFF) - ((p >> 8) & 0xFF)) + Math.Abs((t & 0xFF) - (p & 0xFF));
                    if (++n % 64 == 0 && s / (3.0 * n) > best) break;   // already worse than the best
                }
                double sc = s / (3.0 * opaque.Count);
                if (sc < best) { best = sc; bx = x; by = y; }
            }
        return new double[] { bx, by, w, best };
    }
}
'@
# the game's own taskbar button only: the probe's taskbar picture is searched for our icon, that spot is kept (a little
# more than the icon), the picture itself deleted; true when a close match was found
function GameTaskbarShot([string] $full, [string] $out) {
    try {
        $tb = [Drawing.Bitmap]::FromFile($full); $best = $null
        foreach ($sz in 20, 24, 28, 30, 32, 36, 40, 48) {
            $ic = New-Object Drawing.Icon ("$Repo\assets\logo\stonehearth_expanded.ico", $sz, $sz); $tp = $ic.ToBitmap(); $ic.Dispose()
            if ($tp.Width -ne $sz) { $sc0 = New-Object Drawing.Bitmap $tp, $sz, $sz; $tp.Dispose(); $tp = $sc0 }
            $m = [ShexpTaskbarMatch]::Find($tb, $tp); $tp.Dispose()
            if ($m -and (-not $best -or $m[3] -lt $best[3])) { $best = $m }
        }
        if (-not $best -or $best[3] -gt 28) { $tb.Dispose(); Log "  game taskbar button: our icon not found in the taskbar picture (best difference $(if ($best) { [math]::Round($best[3], 1) } else { '-' }))"; return $false }
        $pad = [int]($best[2] * 0.6); $x0 = [Math]::Max(0, [int]$best[0] - $pad); $y0 = [Math]::Max(0, [int]$best[1] - $pad)
        $x1 = [Math]::Min($tb.Width, [int]($best[0] + $best[2]) + $pad); $y1 = [Math]::Min($tb.Height, [int]($best[1] + $best[2]) + $pad)
        $crop = $tb.Clone((New-Object Drawing.Rectangle $x0, $y0, ($x1 - $x0), ($y1 - $y0)), $tb.PixelFormat); $tb.Dispose()
        $big = New-Object Drawing.Bitmap ($crop.Width * 3), ($crop.Height * 3); $bg = [Drawing.Graphics]::FromImage($big)
        $bg.InterpolationMode = 'NearestNeighbor'; $bg.PixelOffsetMode = 'Half'; $bg.DrawImage($crop, 0, 0, $big.Width, $big.Height); $bg.Dispose(); $crop.Dispose()
        $big.Save($out, [Drawing.Imaging.ImageFormat]::Png); $big.Dispose()
        Log "  game taskbar button: our icon at $([int]$best[0]),$([int]$best[1]) ($([int]$best[2]) px, difference $([math]::Round($best[3], 1))): $out (that spot only, 3x)"
        return $true
    } finally {   # the whole taskbar is never kept (the bitmap released first: it holds the file)
        if ($tb) { try { $tb.Dispose() } catch { } }
        Remove-Item -LiteralPath $full -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $full) { Log "  NOTE the taskbar picture could not be deleted: $full" }
    }
}
$iconShotDone = $false

# ---- guards
if ((SlotText) -ne $ExpectSlot) { throw "game_slot.md is not the caller's busy line (it says: $(SlotText))" }
if ((& $DevCli --version 2>&1 | Out-String).Trim() -notmatch ' dev$') { throw 'not a dev launcher build (needed for the path guard)' }
foreach ($p in $Work, $G, $D) {
    Assert-NotProtected @($p)
    $r = & $DevCli --cli check $p 2>&1 | Out-String; if ($LASTEXITCODE -ne 0) { throw "the launcher's guard refuses $p ($($r.Trim()))" }
}
$env:SHEXP_PROTECT = ($DevProtect -join ';')   # the release launcher of the zip has no dev guard: this refuses the live library
if (-not $NoDiscord -and (Get-Process Discord -ErrorAction SilentlyContinue)) { throw 'Discord is running: the hook would talk to the real Discord (never in a test; -NoDiscord keeps it off instead)' }
if (-not (Get-Process steam -ErrorAction SilentlyContinue)) { throw 'Steam is not running (the game needs it; this test does not start the user''s Steam)' }
if (-not (Test-Path -LiteralPath "$G\x64\Stonehearth.exe")) { throw "no clean copy at $G (run clean_install_test -Steps prepare,download -FromZip first)" }
if (Test-Path -LiteralPath "$G\stonehearth_expanded") { throw "$G is already installed (stonehearth_expanded\ exists): run prepare again" }
if (-not (Test-Path -LiteralPath $Exe)) { throw "no unpacked release zip at $D" }
if (GameProc) { throw 'a game from the clean copy is running' }
Log "== PLAY start test: $Runs x Modern (ShUiHost), $ClassicRuns x Classic (ui_host=0); each to the title screen, $IdleSeconds s idle, no crash, nothing on 1338 / 1339"
Log "launcher: $((& $Exe --version 2>&1 | Out-String).Trim()); test script: $(git -C $Repo log --oneline -1)"
if ($NoDiscord) { Log "Discord-safe run (-NoDiscord): discord=0 in features.user.ini before every start, checked in every hook.log; Discord running: $([bool](Get-Process Discord -ErrorAction SilentlyContinue))" }

# ---- install (no save backup: nothing in Documents)
$stockHash = Sha "$G\x64\Stonehearth.exe"
foreach ($a in @(@('install', '--game', $G, '--payload', "$D\payload", '--no-backup'), @('expanded', '--game', $G), @('status', '--game', $G))) {
    $o = & $Exe --cli @a 2>&1 | ForEach-Object { "$_" }; $c = $LASTEXITCODE
    $o | Select-Object -Last 3 | ForEach-Object { Log "  launcher --cli $($a[0]): $_" }
    Check ($c -eq 0) "--cli $($a[0]) (exit $c)"
    if ($c -ne 0) { throw "--cli $($a[0]) failed" }
}
if (-not (Test-Path -LiteralPath $Inst)) { throw "no installed launcher at $Inst" }

# ---- the starts
$rows = New-Object Collections.Generic.List[object]
try {
    $plan = New-Object Collections.Generic.List[string]
    for ($k = 0; $k -lt $Runs; $k++) { $plan.Add('Modern') }
    for ($k = 0; $k -lt $ClassicRuns; $k++) { $plan.Add('Classic') }
    $i = 0
    foreach ($ui in $plan) {
        $i++
        if ((SlotText) -ne $ExpectSlot) { throw "the slot changed during the test (it says: $(SlotText))" }
        if (-not $NoDiscord -and (Get-Process Discord -ErrorAction SilentlyContinue)) { throw 'Discord started during the test: stopped (the hook would talk to it)' }
        $userLines = @(); if ($NoDiscord) { $userLines += 'discord=0' }; if ($ui -eq 'Classic') { $userLines += 'ui_host=0' }
        if ($userLines.Count) { Set-Content -LiteralPath $UserIni -Value $userLines -Encoding ascii } elseif (Test-Path -LiteralPath $UserIni) { Remove-Item -LiteralPath $UserIni }
        $name = "$i $ui"; $t0 = Get-Date; $bad = New-Object Collections.Generic.List[string]
        $o = & $Inst --cli play --game $G 2>&1 | ForEach-Object { "$_" }; $c = $LASTEXITCODE
        $readySec = [int]((Get-Date) - $t0).TotalSeconds
        $last = ($o | Where-Object { $_.Trim() } | Select-Object -Last 1)
        $gp = GameProc | Select-Object -First 1
        if ($c -ne 0) { $bad.Add("PLAY did not reach Ready (exit ${c}: $last)") }
        $hl = if ($gp) { HookLogOf $t0 $gp.Id } else { $null }
        $modern = $hl -and (Select-String -LiteralPath $hl -Pattern 'ui_host: ON' -Quiet)
        if ($NoDiscord -and $hl -and (Select-String -LiteralPath $hl -Pattern 'discord presence \(' -Quiet)) { $bad.Add('the hook started its Discord code (discord=0 not read): Discord-safe run broken') }
        if ($c -eq 0) {
            if (-not $hl) { $bad.Add('no hook.log of this start') }
            elseif ($ui -eq 'Modern' -and -not $modern) { $bad.Add('Classic, not Modern (no "ui_host: ON" in hook.log)') }
            elseif ($ui -eq 'Classic' -and $modern) { $bad.Add('Modern, not Classic (ui_host=0 was set)') }
            if ($ui -eq 'Modern' -and -not (OurProcs @('ShUiHost'))) { $bad.Add('no ShUiHost process') }
        }
        $ports = @(OurListeners); if ($ports.Count) { $bad.Add("listening: $($ports -join ', ')") }
        # the game window's icon (beta 2): once, at the first Modern start that reached Ready
        if ($IconShotDir -and -not $iconShotDone -and $ui -eq 'Modern' -and $c -eq 0 -and $gp -and -not $gp.HasExited) {
            $iconShotDone = $true; [void][IO.Directory]::CreateDirectory($IconShotDir); Start-Sleep 3
            $fullTb = Join-Path $Run 'taskbar_full.tmp.png'
            $pr = & powershell -NoProfile -ExecutionPolicy Bypass -File "$Repo\tools\window_icon_probe.ps1" -Taskbar $fullTb 2>&1 | ForEach-Object { "$_" }
            $line = @($pr | Where-Object { $_ -like 'ICONCHECK *' }) | Select-Object -Last 1
            if ($line) {
                $ic = $line.Substring(10) | ConvertFrom-Json
                Log "  window icon probe: big $($ic.big.match) %, small $($ic.small.match) %, class icon ours $($ic.classIsOurs), exe icon ours $($ic.exeIconMatchesOurs)"
                Check ($ic.big.match -ge 99 -and $ic.small.match -ge 99) "the game window's icon is ours (big $($ic.big.match) %, small $($ic.small.match) %: the taskbar button's)"
                Check ([bool]$ic.exeIconMatchesOurs -and [bool]$ic.classIsOurs) "PLAY's exe (the lower-memory copy) and the window class carry our icon too (GLFW_ICON; exe $($ic.exeIconMatchesOurs), class $($ic.classIsOurs))"
            } else { Check $false "the window icon probe answered ($(($pr | Select-Object -Last 2) -join ' / '))" }
            if (Test-Path -LiteralPath $fullTb) { [void](GameTaskbarShot $fullTb (Join-Path $IconShotDir 'game_taskbar_button.png')) }
        }
        # idle at the title screen
        if ($gp -and -not $gp.HasExited) {
            $ti = (Get-Date).AddSeconds($IdleSeconds)
            while ((Get-Date) -lt $ti) { if ($gp.HasExited) { $bad.Add("the game ended during the $IdleSeconds s at the title screen"); break }; Start-Sleep 2 }
            $ports = @(OurListeners); if ($ports.Count -and -not ($bad -match '^listening')) { $bad.Add("listening after the idle: $($ports -join ', ')") }
        } elseif ($c -eq 0) { $bad.Add('no game process after Ready') }
        # close (WM_CLOSE, as the window's X); killed after 60 s
        $closed = 'not running'
        if ($gp -and -not $gp.HasExited) {
            [void]$gp.CloseMainWindow()
            if ($gp.WaitForExit(60000)) { $closed = 'closed' } else { Stop-Process -Id $gp.Id -Force -ErrorAction SilentlyContinue; [void]$gp.WaitForExit(15000); $closed = 'killed after 60 s' }
        }
        foreach ($x in @(GameProc) + @(OurProcs @('ShUiHost'))) { Stop-Process -Id $x.Id -Force -ErrorAction SilentlyContinue }
        Start-Sleep 5
        $crash = @(CrashesSince $t0); if ($crash.Count) { $bad.Add("crash: $($crash -join '; ')") }
        $mk = @(FailedMarker); if ($mk.Count) { $bad.Add("ui_host_failed.txt left: $($mk -join ', ')"); foreach ($f in $mk) { Copy-Item -LiteralPath $f -Destination "$Run\ui_host_failed_$i.txt" -Force; Remove-Item -LiteralPath $f } }
        if ($hl) { Copy-Item -LiteralPath $hl -Destination "$Run\hook_$i.log" -Force }
        $rows.Add([pscustomobject]@{ Run = $i; Ui = $ui; Ready = $(if ($c -eq 0) { $readySec } else { '' }); Engine = $(if ($modern) { 'Modern' } elseif ($hl) { 'Classic' } else { '?' }); Closed = $closed; Problems = ($bad -join '; ') })
        Check ($bad.Count -eq 0) ("{0}: title screen (Ready after {1} s) on {2}, no crash, nothing on 1338 / 1339; {3}{4}" -f $name, $readySec, $(if ($modern) { 'Modern' } else { 'Classic' }), $closed, $(if ($bad.Count) { ' - ' + ($bad -join '; ') } else { '' }))
        Start-Sleep 5
    }
} finally {
    foreach ($x in @(GameProc) + @(OurProcs @('ShUiHost'))) { Stop-Process -Id $x.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep 3
    if (Test-Path -LiteralPath $UserIni) { Remove-Item -LiteralPath $UserIni }
    $o = & $Exe --cli uninstall --game $G 2>&1 | ForEach-Object { "$_" }; $c = $LASTEXITCODE
    $o | Select-Object -Last 3 | ForEach-Object { Log "  launcher --cli uninstall: $_" }
    Check ($c -eq 0 -and -not (Test-Path -LiteralPath "$G\stonehearth_expanded")) "--cli uninstall (exit $c)"
    Check ((Sha "$G\x64\Stonehearth.exe") -eq $stockHash) 'x64\Stonehearth.exe is stock'
    Check (-not (Test-Path -LiteralPath "$G\x64\Stonehearth_Expanded.exe")) 'the uninstall removed the lower-memory copy'
    Check (-not (Test-Path -LiteralPath (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Stonehearth Expanded'))) 'nothing written to Documents'
}

# ---- summary
foreach ($ui in 'Modern', 'Classic') {
    $mine = @($rows | Where-Object { $_.Ui -eq $ui }); if (-not $mine.Count) { continue }
    $good = @($mine | Where-Object { -not $_.Problems })
    $ready = @($mine | Where-Object { $_.Ready -ne '' } | ForEach-Object { [int]$_.Ready })
    $med = if ($ready.Count) { ($ready | Sort-Object)[[int][Math]::Floor(($ready.Count - 1) / 2)] } else { '-' }
    Log ("NOTE  {0}: {1} of {2} starts clean (title screen on {0}, no crash, nothing on 1338 / 1339); Ready after {3} s (median)" -f $ui, $good.Count, $mine.Count, $med)
    foreach ($r in @($mine | Where-Object { $_.Problems })) { Log "        $($r.Run): $($r.Problems)" }
}
$rows | Export-Csv -LiteralPath "$Run\starts.csv" -NoTypeInformation -Encoding UTF8
Log "done: $(if ($script:fails) { "FAILED ($($script:fails)) checks" } else { 'all checks passed' }) - $Run"
exit $script:fails
