# launcher\test\nohook_start_test.ps1 - the "Steam's Play button" case, counted (coordinator 2026-11-23): the INSTALLED
# Stonehearth Expanded files started WITHOUT the hook (since beta 3: x64\Stonehearth.exe with the kill switch SHEXP_NO_HOOK=1, as Steam starts it), -Runs times:
#   x64\Stonehearth.exe as installed. Since the user's decision 2026-11-23 it stays byte for byte stock (checked before
#   every start); the lower-memory edit is the copy x64\Stonehearth_Expanded.exe, which only PLAY starts, with the hook.
#   (The run before that decision compared the in-place segment-heap exe, 2 of 10 crashed, with the stock exe, 0 of 10.)
# Each start: to the title screen (pop-up B is left up), -IdleSeconds idle, then the title screen's Exit. Every crash is
# counted with Windows' record (the faulting module, code, offset; matched by the process id).
# Run AFTER clean_install_test.ps1 -Steps prepare,download -FromZip <zip> (a fresh stock copy + the unpacked release zip).
# The caller claims the game slot (-ExpectSlot = its busy line). Never the dev copy or a protected folder (dev guard +
# SHEXP_PROTECT); nothing written to Documents (the install runs with --no-backup); the files are uninstalled at the end.
param([string] $Work = 'C:\Dev\shexp_clean', [int] $Runs = 10, [int] $IdleSeconds = 60, [int] $TitleSeconds = 300,
      [Parameter(Mandatory)] [string] $ExpectSlot)
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
. "$PSScriptRoot\dev_local.ps1"; $Note = SlotNotePath
$Work = [IO.Path]::GetFullPath($Work).TrimEnd('\')
$G = "$Work\Stonehearth"; $D = "$Work\download\StonehearthExpanded"; $Exe = "$D\StonehearthExpanded.exe"
$DevCli = "$Repo\launcher\build\StonehearthExpanded.exe"
$Run = "$Work\runs\$(Get-Date -Format yyyyMMdd_HHmmss)_nohook"; [void][IO.Directory]::CreateDirectory($Run)
$script:fails = 0
function Log([string] $m) { $l = "{0:HH:mm:ss}  {1}" -f (Get-Date), $m; $l; Add-Content -LiteralPath "$Run\result.txt" -Value $l -Encoding utf8 }
function Check([bool] $ok, [string] $what) { if ($ok) { Log "PASS  $what" } else { Log "FAIL  $what"; $script:fails++ } }
function SlotText { (Get-Content -LiteralPath $Note -Raw).Trim([char]0xFEFF).Trim() }
function Sha([string] $f) { (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash.ToLowerInvariant() }
function GameProc { @(Get-Process Stonehearth, Stonehearth_Expanded -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)" -like "$G\*" }) }

# ---- guards
if ((SlotText) -ne $ExpectSlot) { throw "game_slot.md is not the caller's busy line (it says: $(SlotText))" }
if ((& $DevCli --version 2>&1 | Out-String).Trim() -notmatch ' dev$') { throw 'not a dev launcher build (needed for the path guard)' }
foreach ($p in $Work, $G, $D) {
    Assert-NotProtected @($p)
    $r = & $DevCli --cli check $p 2>&1 | Out-String; if ($LASTEXITCODE -ne 0) { throw "the launcher's guard refuses $p ($($r.Trim()))" }
}
$env:SHEXP_PROTECT = ($DevProtect -join ';')   # the release launcher of the zip has no dev guard: this refuses the live library
$discordUp = [bool](Get-Process Discord -ErrorAction SilentlyContinue)   # (the hook-less game never talks to Discord: noted only)
if (-not (Get-Process steam -ErrorAction SilentlyContinue)) { throw 'Steam is not running (the game needs it; this test does not start the user''s Steam)' }
if (-not (Test-Path -LiteralPath "$G\x64\Stonehearth.exe")) { throw "no clean copy at $G (run clean_install_test -Steps prepare,download -FromZip first)" }
if (Test-Path -LiteralPath "$G\stonehearth_expanded") { throw "$G is already installed (stonehearth_expanded\ exists): run prepare again" }
if (-not (Test-Path -LiteralPath $Exe)) { throw "no unpacked release zip at $D" }
if (GameProc) { throw 'a game from the clean copy is running' }
Log "== no-hook start test (Steam's Play): $Runs x the installed x64\Stonehearth.exe (stock since 2026-11-23); title + $IdleSeconds s idle each"
Log "launcher: $((& $Exe --version 2>&1 | Out-String).Trim()); test script: $(git -C $Repo log --oneline -1); Discord running: $discordUp"

# ---- install (no save backup: nothing in Documents), switch to Expanded (the lower-memory copy is made here)
$stockHash = Sha "$G\x64\Stonehearth.exe"
foreach ($a in @(@('install', '--game', $G, '--payload', "$D\payload", '--no-backup'), @('expanded', '--game', $G), @('status', '--game', $G))) {
    $o = & $Exe --cli @a 2>&1 | ForEach-Object { "$_" }; $c = $LASTEXITCODE
    $o | Select-Object -Last 4 | ForEach-Object { Log "  launcher --cli $($a[0]): $_" }
    Check ($c -eq 0) "--cli $($a[0]) (exit $c)"
    if ($c -ne 0) { throw "--cli $($a[0]) failed" }
}
$instHash = Sha "$G\x64\Stonehearth.exe"
Check ($instHash -eq $stockHash) "installed and in Expanded mode, x64\Stonehearth.exe is byte for byte stock ($($instHash.Substring(0, 12)))"
$copy = "$G\x64\Stonehearth_Expanded.exe"
Log "  the lower-memory copy (PLAY only, never started here): $(if (Test-Path -LiteralPath $copy) { "x64\Stonehearth_Expanded.exe $((Sha $copy).Substring(0, 12))" } else { 'none (the segment heap does not apply on this PC)' })"
Check (-not (Test-Path -LiteralPath (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Stonehearth Expanded\Save backups'))) 'no save backup folder in Documents'

# ---- DevTools of the clean copy's game (the hook-less game: the engine's own Chrome 54 on 1338)
function Get-Page {
    foreach ($port in 1338, 1339) {
        $owner = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $owner) { continue }
        $path = (Get-Process -Id $owner.OwningProcess -ErrorAction SilentlyContinue).Path
        if (-not $path -or $path -notlike "$G\*") { continue }
        try { $pg = (Invoke-RestMethod -Uri "http://127.0.0.1:$port/json" -TimeoutSec 3) | Where-Object { $_.type -eq 'page' -and $_.webSocketDebuggerUrl } | Select-Object -First 1; if ($pg) { return $pg } } catch { }
    }
    return $null
}
function JS([string] $expr) {
    $page = Get-Page; if (-not $page) { return $null }
    $ws = New-Object System.Net.WebSockets.ClientWebSocket
    try {
        if (-not $ws.ConnectAsync([Uri]$page.webSocketDebuggerUrl, [Threading.CancellationToken]::None).Wait(5000)) { return $null }
        $bytes = [Text.Encoding]::UTF8.GetBytes((@{ id = 1; method = 'Runtime.evaluate'; params = @{ expression = $expr; returnByValue = $true } } | ConvertTo-Json -Depth 6 -Compress))
        $ws.SendAsync((New-Object ArraySegment[byte] (, $bytes)), 'Text', $true, [Threading.CancellationToken]::None).Wait()
        $buf = New-Object byte[] 1048576; $ms = New-Object IO.MemoryStream; $end = (Get-Date).AddSeconds(10); $pending = $null
        while ((Get-Date) -lt $end) {
            if (-not $pending) { $pending = $ws.ReceiveAsync((New-Object ArraySegment[byte] (, $buf)), [Threading.CancellationToken]::None) }
            if (-not $pending.Wait(500)) { continue }
            $rr = $pending.Result; $pending = $null; $ms.Write($buf, 0, $rr.Count)
            if (-not $rr.EndOfMessage) { continue }
            $text = [Text.Encoding]::UTF8.GetString($ms.ToArray()); $ms = New-Object IO.MemoryStream
            if ($text -match '"id":1[,}]') { $res = ($text | ConvertFrom-Json).result; if ($res -and $res.result) { return $res.result.value }; return $null }
        }
        return $null
    } catch { return $null } finally { $ws.Dispose() }
}
$TitleJS = '(function(){ var t = $("#titlescreen"); return t.length > 0 && t.is(":visible"); })()'
$ContinueJS = '(function(){ var b = $("#confirmView button").filter(function(){ return $(this).text().trim() === "Continue"; }).first(); if (!b.length) return "none"; var a = b.closest("a"); if (a.length) a[0].click(); else b[0].click(); return "ok"; })()'
# Windows' record of a Stonehearth crash of process $procId since $since ('' = none)
function CrashOf([int] $procId, [datetime] $since) {
    $hex = '0x{0:x}' -f $procId
    $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000; StartTime = $since } -ErrorAction SilentlyContinue |
        Where-Object { $_.Message -match 'Stonehearth(_Expanded)?\.exe' -and $_.Message -match "Faulting process id: $hex\b" }) | Select-Object -First 1
    if (-not $ev) { return '' }
    $m = $ev.Message
    $mod = [regex]::Match($m, 'Faulting module name: ([^,\r\n]+)').Groups[1].Value
    $code = [regex]::Match($m, 'Exception code: (0x[0-9a-fA-F]+)').Groups[1].Value
    $off = [regex]::Match($m, 'Fault offset: (0x[0-9a-fA-F]+)').Groups[1].Value
    "$mod $code +$off"
}

# ---- the starts
$rows = New-Object Collections.Generic.List[object]
try {
    for ($i = 1; $i -le $Runs; $i++) {
        foreach ($v in 'a') {
            if ((SlotText) -ne $ExpectSlot) { throw "the slot changed during the test (it says: $(SlotText))" }
            if ((Sha "$G\x64\Stonehearth.exe") -ne $stockHash) { throw "x64\Stonehearth.exe is no longer stock before start $i" }
            $h = $stockHash
            $name = "($v) $i"; $t0 = Get-Date
            # (beta 3 A2: no starter; the launcher's start check first, then a plain start with the hook's kill switch)
            $so = @(& "$D\StonehearthExpanded.exe" --cli start-check $G $h 2>&1 | ForEach-Object { "$_" })
            if ($LASTEXITCODE -ne 0) { throw "the start check refused: $($so -join ' / ')" }
            $psiNoHook = New-Object Diagnostics.ProcessStartInfo "$G\x64\Stonehearth.exe"
            $psiNoHook.UseShellExecute = $false; $psiNoHook.WorkingDirectory = $G
            foreach ($k in 'SHEXP_NO_HOOK', 'SteamAppId', 'SteamGameId') { $psiNoHook.EnvironmentVariables[$k] = $(if ($k -eq 'SHEXP_NO_HOOK') { '1' } else { '253250' }) }
            $so += "pid $(([Diagnostics.Process]::Start($psiNoHook)).Id)"
            $gp = $null; $tw = (Get-Date).AddSeconds(20)
            while ((Get-Date) -lt $tw -and -not $gp) { Start-Sleep 1; $gp = GameProc | Select-Object -First 1 }
            if (-not $gp) { $rows.Add([pscustomobject]@{ Run = $name; Outcome = 'did not start'; Crash = ''; Title = ''; Detail = ($so -join ' / ') }); Log "$name : did not start ($($so -join ' / '))"; continue }
            $procId = $gp.Id; $outcome = $null; $titleAt = $null
            $tt = (Get-Date).AddSeconds($TitleSeconds)
            while ((Get-Date) -lt $tt) {
                if ($gp.HasExited) { $outcome = 'crashed before the title screen'; break }
                if ((JS $TitleJS) -eq $true) { $titleAt = Get-Date; break }
                Start-Sleep 2
            }
            if (-not $outcome -and -not $titleAt) { $outcome = "no title screen in $TitleSeconds s" }
            if ($titleAt) {
                $ti = $titleAt.AddSeconds($IdleSeconds)
                while ((Get-Date) -lt $ti) { if ($gp.HasExited) { $outcome = 'crashed at the idle title screen'; break }; Start-Sleep 2 }
                if (-not $outcome) {
                    [void](JS $ContinueJS); Start-Sleep 1   # pop-up B (as a player would answer it), then the title screen's Exit
                    [void](JS '$("#exitButton").closest("a")[0].click(); true')
                    if ($gp.WaitForExit(90000)) { $outcome = 'ok (title, idle, Exit)' } else { $outcome = 'ok, but Exit took over 90 s (stopped)' }
                }
            }
            if (-not $gp.HasExited) { Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue; [void]$gp.WaitForExit(15000) }
            Start-Sleep 3
            $crash = if ($outcome -like 'crashed*') { CrashOf $procId $t0 } else { '' }
            if ($outcome -like 'crashed*' -and -not $crash) { Start-Sleep 5; $crash = CrashOf $procId $t0 }
            $titleSec = if ($titleAt) { [int]($titleAt - $t0).TotalSeconds } else { '' }
            $rows.Add([pscustomobject]@{ Run = $name; Outcome = $outcome; Crash = $crash; Title = $titleSec; Detail = '' })
            Log ("{0} : {1}{2}{3}" -f $name, $outcome, $(if ($titleSec -ne '') { " (title after $titleSec s)" }), $(if ($crash) { " - $crash" } elseif ($outcome -like 'crashed*') { ' - no Windows crash record' }))
            Start-Sleep 5
        }
    }
} finally {
    # uninstall (byte for byte back to the stock copy; the lower-memory copy removed)
    foreach ($x in GameProc) { Stop-Process -Id $x.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep 3
    $o = & $Exe --cli uninstall --game $G 2>&1 | ForEach-Object { "$_" }; $c = $LASTEXITCODE
    $o | Select-Object -Last 3 | ForEach-Object { Log "  launcher --cli uninstall: $_" }
    Check ($c -eq 0 -and -not (Test-Path -LiteralPath "$G\stonehearth_expanded")) "--cli uninstall (exit $c)"
    Check ((Sha "$G\x64\Stonehearth.exe") -eq $stockHash) 'x64\Stonehearth.exe is stock'
    Check (-not (Test-Path -LiteralPath $copy)) 'the uninstall removed the lower-memory copy x64\Stonehearth_Expanded.exe'
    Check (-not (Test-Path -LiteralPath (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Stonehearth Expanded'))) 'nothing written to Documents'
}

# ---- summary
foreach ($v in 'a') {
    $mine = @($rows | Where-Object { $_.Run -like "($v)*" })
    $crashed = @($mine | Where-Object { $_.Outcome -like 'crashed*' })
    $notitle = @($mine | Where-Object { $_.Outcome -like 'no title*' -or $_.Outcome -eq 'did not start' })
    $titles = @($mine | Where-Object { $_.Title -ne '' } | ForEach-Object { [int]$_.Title })
    $med = if ($titles.Count) { ($titles | Sort-Object)[[int][Math]::Floor(($titles.Count - 1) / 2)] } else { '-' }
    $what = "Steam's Play: the installed x64\Stonehearth.exe (stock), without the hook"
    Log ("NOTE  ({0}) {1}: {2} of {3} crashed ({4} before the title screen, {5} at the idle title screen); {6} without a title screen; title after {7} s (median)" -f `
        $v, $what, $crashed.Count, $mine.Count, @($crashed | Where-Object { $_.Outcome -like '*before*' }).Count, @($crashed | Where-Object { $_.Outcome -like '*idle*' }).Count, $notitle.Count, $med)
    foreach ($c in $crashed) { Log "        $($c.Run): $($c.Outcome) - $(if ($c.Crash) { $c.Crash } else { 'no Windows crash record' })" }
}
$rows | Export-Csv -LiteralPath "$Run\starts.csv" -NoTypeInformation -Encoding UTF8
Log "done: $(if ($script:fails) { "FAILED ($($script:fails)) checks" } else { 'all checks passed' }) - $Run"
exit $script:fails
