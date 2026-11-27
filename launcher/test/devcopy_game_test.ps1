# launcher\test\devcopy_game_test.ps1 - the launcher's game tests on the DEV COPY (user decision 2026-11-21), in one slot.
# 1. claim game_slot.md (only on exactly -ExpectSlot); every path gated with the launcher's own guard (dev build only)
# 2. back up the dev copy's managed files (x64\Stonehearth.exe, lua-5.1.5.dll, libeay32 / ssleay32, both smods) plus
#    user_settings.json, stonehearth.log and stonehearth_expanded_cache\mod_hashes.tsv into -Work, with SHA-256s
# 3. put the stock files in (from -Source, a scratch stock copy; each hash-checked)
# 4. build a payload from MAIN's build (hook, Lua DLL, ShUiHost, features.ini, patches) and install the launcher
# 5. turn the save auto-load off for the run (user_settings.json "load_game"), run game_test.ps1 (its slot hand-off goes
#    through our busy line), keep the hook logs, uninstall
# 6. ALWAYS (finally): put every backed-up file back and check its SHA-256 against the backup; nothing of the launcher may be
#    left (stonehearth_expanded\, x64\stonehearth_expanded\); then write -ReleaseLine
# The dev tools' own state (stonehearth_expanded_smods\state.txt, stonehearth_expanded_segheap, stonehearth_expanded_openssl) is never touched: the same bytes go back.
# -Modes manual (alone): steps 1-4 and the auto-load switch as above, then instead of game_test.ps1 the INSTALLED launcher
#    window (<game>\stonehearth_expanded\StonehearthExpanded.exe, as the desktop shortcut starts it) opens for the user. The script waits
#    until the launcher, the starter and the dev copy's game have all closed (at most -ManualMinutes; after that the game is
#    stopped for the restore), copies launcher.log (what the window showed: stages, messages, refusals) and the hook logs,
#    uninstalls (or notes that the window already did) and restores as in step 6.
#    The restore survives this console being closed (the 2026-11-22 manual run): right after the backup a hidden helper
#    (this script with -Restore -WaitPid) starts; it waits for this console's process, and if that ended before its restore
#    (manifest.tsv still there), it waits until the launcher and the game have closed and does the same restore.
# -Restore: only the restore (uninstall if installed, the backed-up files back with hash checks, the slot released if it
#    still holds a "busy (launcher session" line). Safe to run again; does nothing when there is no backup left to restore.
#      powershell -File launcher\test\devcopy_game_test.ps1 -Restore -Work <the run's -Work> -ReleaseLine "<line>"
param([Parameter(Mandatory)] [string] $ReleaseLine,
      [string] $Source,
      [Parameter(Mandatory)] [string] $Work,
      [string] $ExpectSlot = 'free for launcher tests',
      [string] $Game = 'C:\Dev\Stonehearth',
      [string] $Main = 'C:\Dev\StonehearthPerf',
      [string] $Native = '',              # the native parts' tree (hook, Lua DLL, ShUiHost); empty = -Main
      [string] $OpenSsl = 'C:\Dev\Stonehearth\stonehearth_expanded_openssl\1.0.2u',
      [string[]] $Modes = @('play', 'killswitch', 'exitearly', 'playstock', 'popupB', 'popupA'),
      [int] $ManualMinutes = 120,
      [switch] $Restore,
      [int] $WaitPid = 0,
      [string] $RunDir)
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$Bin = "$Repo\launcher\build"; $Cli = "$Bin\StonehearthExpanded.exe"
. "$PSScriptRoot\dev_local.ps1"; $Note = SlotNotePath   # launcher\dev_local.ini slot_note= (or SHEXP_SLOT_NOTE)
function Norm([string] $p) { $f = [IO.Path]::GetFullPath($p).TrimEnd('\'); if ($f.EndsWith(':')) { $f += '\' }; $f }
$Game = Norm $Game; $Work = Norm $Work; if ($Source) { $Source = Norm $Source }
# save backups (Install makes one) go to -Work, NEVER to the real Documents (a dev build reads SHEXP_TEST_BACKUP_DIR; it is
# inherited by the install, the window of -Modes manual and game_test.ps1). The no-ACE run 2026-11-23 wrote a 538 MB zip
# into OneDrive Documents without it (removed).
$env:SHEXP_TEST_BACKUP_DIR = "$Work\save_backups"
$Managed = 'x64\Stonehearth.exe', 'x64\lua-5.1.5.dll', 'x64\libeay32.dll', 'x64\ssleay32.dll', 'mods\stonehearth.smod', 'mods\radiant.smod'
$Extra = 'user_settings.json', 'stonehearth.log', 'stonehearth_expanded_cache\mod_hashes.tsv'
$Stock = @{ 'x64\Stonehearth.exe' = 'A898EABBD1C0130A494F6C852C44BCE825831336E44D944AB3C57856AFC56E91'; 'x64\lua-5.1.5.dll' = 'B1B1B7BDACF2C1590AB2E6D2B13D67D83C182C79AEADD04FD45678610ABB823C'
            'x64\libeay32.dll' = 'B7AA6B1E4981B6EAFA452A2E351A322F3E44666860AC65D19741D7C47C1614E3'; 'x64\ssleay32.dll' = 'F1F9D015BB57B407ACF025BCA242A774FD1BC587F8EB531F13E13FEEE83AFCFA'
            'mods\stonehearth.smod' = '38B4726B75564586EC4BA473EB934D0284D42DA103CF911AA2D0DF3FCDFEE63E'; 'mods\radiant.smod' = '629C445B38AFC6CE0FFDCD99993F2D24B5F7B33470747671DB6A0F07937D9300' }
$Bk = "$Work\devcopy_backup"
$Out = if ($RunDir) { Norm $RunDir } elseif ($Restore) { "$Work\devcopy_restore_$(Get-Date -Format yyyyMMdd_HHmmss)" } else { "$Work\devcopy_run_$(Get-Date -Format yyyyMMdd_HHmmss)" }
function Sha([string] $f) { (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash }
function Gate([string] $p) { $r = & $Cli --cli check $p 2>&1 | Out-String; if ($LASTEXITCODE -ne 0) { throw "the launcher's guard refuses $p ($($r.Trim()))" } }
function Log([string] $m) { $l = "{0:HH:mm:ss} {1}" -f (Get-Date), $m; Write-Host $l; try { Add-Content -LiteralPath "$Out\devcopy.txt" -Value $l -Encoding utf8 } catch { } }
function Invoke-Launcher([string[]] $a) { $o = & $Cli --cli @a 2>&1 | ForEach-Object { "$_" }; $c = $LASTEXITCODE; $o | ForEach-Object { Log "  $_" }; if ($c -eq 3) { throw 'GUARD (exit 3)' }; return @{ code = $c; text = ($o -join "`n") } }
function SlotText { (Get-Content -LiteralPath $Note -Raw).Trim([char]0xFEFF).Trim() }
$script:fails = 0

# the launcher window, its starter, a cleanup copy, or the dev copy's game / UI host still running?
function Running {
    @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessName -eq 'StonehearthExpanded' -or $_.ProcessName -eq 'shexp_start' -or $_.ProcessName -like 'shexp_cleanup_*' -or
        (($_.ProcessName -in 'Stonehearth', 'Stonehearth_Expanded', 'ShUiHost') -and "$($_.Path)" -like "$Game\*") })
}
# wait until all of them have closed (6 s quiet); after -ManualMinutes they are stopped for the restore
function WaitAllClosed([string] $who) {
    $t0 = Get-Date; $quiet = 0; $seen = @{}
    while ($true) {
        Start-Sleep 2
        $run = Running
        foreach ($x in $run) { $k = "$($x.ProcessName) $($x.Id)"; if (-not $seen[$k]) { $seen[$k] = $true; Log "${who}: started: $k $($x.Path)" } }
        foreach ($k in @($seen.Keys)) { if ($seen[$k] -and -not ($run | Where-Object { "$($_.ProcessName) $($_.Id)" -eq $k })) { $seen[$k] = $false; Log "${who}: closed: $k" } }
        if ($run.Count -eq 0) { if (++$quiet -ge 3) { break } } else { $quiet = 0 }
        if (((Get-Date) - $t0).TotalMinutes -gt $ManualMinutes) { $script:fails++; Log "${who}: still running after $ManualMinutes min: stopped for the restore"; break }
    }
    Log "${who}: launcher and game closed, $([int]((Get-Date) - $t0).TotalMinutes) min after the wait began"
}
# the restore (normal end, -Restore, the hidden helper): idempotent
function Restore-DevCopy([bool] $releaseAlways) {
    Get-Process Stonehearth, Stonehearth_Expanded, ShUiHost, StonehearthExpanded, shexp_start -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)" -like "$Game\*" } | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep 1
    if (Test-Path -LiteralPath "$Game\stonehearth_expanded\launcher.log") { try { Copy-Item -LiteralPath "$Game\stonehearth_expanded\launcher.log" -Destination "$Out\launcher.log" -Force } catch { } }
    if (Test-Path -LiteralPath "$Game\stonehearth_expanded\logs") { try { Copy-Item -LiteralPath "$Game\stonehearth_expanded\logs" -Destination "$Out\hook_logs" -Recurse -Force } catch { } }
    if (Test-Path -LiteralPath "$Game\stonehearth_expanded\install.json") { Log 'launcher still installed: uninstalling'; try { $r = Invoke-Launcher uninstall, '--game', $Game; if ($r.code -ne 0) { $script:fails++; Log 'FAIL  uninstall' } } catch { $script:fails++; Log "uninstall: $($_.Exception.Message)" } }
    elseif (Test-Path -LiteralPath "$Game\stonehearth_expanded") {
        # "keep logs" in the window's own uninstall leaves stonehearth_expanded\ with the logs (copied above); the dev copy must end clean
        Gate "$Game\stonehearth_expanded"
        if (@(Get-ChildItem -LiteralPath "$Game\stonehearth_expanded" -Recurse -Force -Attributes ReparsePoint -ErrorAction SilentlyContinue).Count -gt 0 -or
            ((Get-Item -LiteralPath "$Game\stonehearth_expanded" -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { $script:fails++; Log 'FAIL  stonehearth_expanded\ contains a link: not deleted' }
        else { Remove-Item -LiteralPath "$Game\stonehearth_expanded" -Recurse -Force; Log 'removed the kept logs folder stonehearth_expanded\ (the launcher was uninstalled from its window; logs copied first)' }
    }
    if (Test-Path -LiteralPath "$Game\stonehearth.log") { try { Copy-Item -LiteralPath "$Game\stonehearth.log" -Destination "$Out\stonehearth_test.log" -Force } catch { } }
    if (Test-Path -LiteralPath "$Bk\manifest.tsv") {
        foreach ($row in Get-Content -LiteralPath "$Bk\manifest.tsv") {
            $f, $len, $h = $row -split "`t"
            if ($len -eq 'ABSENT') { if (Test-Path -LiteralPath "$Game\$f") { Remove-Item -LiteralPath "$Game\$f" -Force; Log "removed $f (it was not there before)" }; continue }
            Copy-Item -LiteralPath "$Bk\$f" -Destination "$Game\$f" -Force
            if ((Sha "$Game\$f") -eq $h) { Log "restored $f" } else { $script:fails++; Log "FAIL  restore ${f}: hash differs" }
        }
        Log 'dev copy files restored (hash-checked); the backup stays in place until checked, then delete it by hand'
        Move-Item -LiteralPath "$Bk\manifest.tsv" -Destination "$Bk\manifest.restored.tsv" -Force   # -Force: an earlier run's file must not stop the release below
    }
    foreach ($d in "$Game\stonehearth_expanded", "$Game\x64\stonehearth_expanded") { if (Test-Path -LiteralPath $d) { $script:fails++; Log "FAIL  left behind: $d" } }
    $slot = SlotText
    if ($releaseAlways -or $slot -like 'busy (launcher session*') { Set-Content -LiteralPath $Note -Encoding utf8 -Value $ReleaseLine; $rel = "slot released: $ReleaseLine" }
    else { $rel = "slot left alone (it says '$slot')" }
    Log "$(if ($script:fails) { "FAILED ($($script:fails))" } else { 'PASS' }) - output $Out; $rel"
}

# ---- -Restore (by hand, or the hidden helper with -WaitPid)
if ($Restore) {
    Assert-NotProtected @($Game, $Work)
    if ((& $Cli --version 2>&1 | Out-String).Trim() -notmatch ' dev$') { throw 'not a dev launcher build' }
    foreach ($p in @($Game, $Work, $Bk, $Out) + ($Managed + $Extra | ForEach-Object { "$Game\$_" })) { Gate $p }
    [void][IO.Directory]::CreateDirectory($Out)
    if ($WaitPid) {
        try { Wait-Process -Id $WaitPid -ErrorAction Stop } catch { }   # the test's own console
        if (-not (Test-Path -LiteralPath "$Bk\manifest.tsv")) { exit 0 }   # it finished its own restore: nothing to do
        Log "helper: the test's console (pid $WaitPid) ended before its restore; restoring once the launcher and the game have closed"
    } elseif (-not (Test-Path -LiteralPath "$Bk\manifest.tsv") -and -not (Test-Path -LiteralPath "$Game\stonehearth_expanded")) {
        Log "nothing to restore: no $Bk\manifest.tsv and no $Game\stonehearth_expanded"; exit 0
    }
    WaitAllClosed 'restore'
    Restore-DevCopy $false
    exit $script:fails
}

# ---- gates (nothing written yet)
if (-not $Source) { throw '-Source is needed (a scratch copy of the stock files)' }
$Modes = @($Modes | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$manual = $Modes -contains 'manual'
if ($manual -and $Modes.Count -ne 1) { throw "'manual' runs alone (-Modes manual), not with $($Modes -join ',')" }
if ($manual -and ($ManualMinutes -lt 5 -or $ManualMinutes -gt 480)) { throw "-ManualMinutes ${ManualMinutes}: 5 to 480" }
Assert-NotProtected @($Game, $Work, $Source)
if ((& $Cli --version 2>&1 | Out-String).Trim() -notmatch ' dev$') { throw 'not a dev launcher build' }
foreach ($p in @($Game, $Work, $Bk, $Out) + ($Managed + $Extra | ForEach-Object { "$Game\$_" })) { Gate $p }
if (Test-Path -LiteralPath "$Game\stonehearth_expanded") { throw "$Game\stonehearth_expanded exists: not a clean dev copy for this test" }
if (Test-Path -LiteralPath "$Game\x64\stonehearth_expanded") { throw "$Game\x64\stonehearth_expanded exists: not a clean dev copy for this test" }
if (Test-Path -LiteralPath "$Bk\manifest.tsv") { throw "an earlier backup is still in $Bk (run this script with -Restore -Work $Work first)" }
if (Get-Process Stonehearth, Stonehearth_Expanded -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$Game\*" }) { throw 'the dev copy is running' }
if ($manual -and (Get-Process StonehearthExpanded -ErrorAction SilentlyContinue)) { throw 'a launcher window is already open: close it first' }
foreach ($f in $Managed) { if ((Sha "$Source\$f") -ne $Stock[$f]) { throw "the stock source $f is not stock" } }

# ---- the slot
$slot = SlotText
if ($slot -ne $ExpectSlot) { throw "game_slot.md says '$slot', not '$ExpectSlot'" }
$busy = if ($manual) { "busy (launcher session: the user's manual launcher test on the dev copy, started $(Get-Date -Format HH:mm:ss); dev copy files restored after)" }
        else { "busy (launcher session: dev-copy launcher tests $($Modes -join ','), started $(Get-Date -Format HH:mm:ss); dev copy files restored after)" }
Set-Content -LiteralPath $Note -Encoding utf8 -Value $busy
Start-Sleep 1
if ((SlotText) -ne $busy) { throw 'game_slot.md changed right after the claim: stopping, note left alone' }
[void][IO.Directory]::CreateDirectory($Out)
$restoreCmd = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Restore -Work `"$Work`" -ReleaseLine `"$ReleaseLine`""
try {
    # ---- 2. backup
    [void][IO.Directory]::CreateDirectory($Bk)
    $rows = @()
    foreach ($f in $Managed + $Extra) {
        $src = "$Game\$f"
        if (-not (Test-Path -LiteralPath $src)) { if ($Managed -contains $f) { throw "missing $src" }; $rows += "$f`tABSENT`t-"; continue }
        $dst = "$Bk\$f"; [void][IO.Directory]::CreateDirectory((Split-Path $dst))
        Copy-Item -LiteralPath $src -Destination $dst -Force
        $h = Sha $src; if ((Sha $dst) -ne $h) { throw "backup copy check failed: $f" }
        $rows += "$f`t$((Get-Item -LiteralPath $src).Length)`t$h"
    }
    Set-Content -LiteralPath "$Bk\manifest.tsv" -Value $rows -Encoding utf8
    Log "backed up $($rows.Count) files to $Bk"; $rows | ForEach-Object { Log "  $_" }
    if ($manual) {
        # the hidden helper: restores even if this console is closed before the end (see the header)
        $q = { param($s) '"' + $s + '"' }
        $hArgs = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ' + (& $q $PSCommandPath) + ' -Restore -WaitPid ' + $PID +
                 ' -Work ' + (& $q $Work) + ' -Game ' + (& $q $Game) + ' -ReleaseLine ' + (& $q $ReleaseLine) + ' -RunDir ' + (& $q $Out) + ' -ManualMinutes ' + $ManualMinutes
        $hp = Start-Process -FilePath 'powershell.exe' -ArgumentList $hArgs -WindowStyle Hidden -PassThru
        Log "restore helper started (hidden, pid $($hp.Id)): it restores the dev copy if this window is closed before the end"
    }

    # ---- 3. stock files in
    foreach ($f in $Managed) { Copy-Item -LiteralPath "$Source\$f" -Destination "$Game\$f" -Force; if ((Sha "$Game\$f") -ne $Stock[$f]) { throw "stock copy failed: $f" } }
    Log 'dev copy managed files = stock'

    # ---- 4. payload from main + install
    $P = "$Work\payload_main"; if (Test-Path -LiteralPath $P) { Remove-Item -LiteralPath $P -Recurse -Force }
    # patches, mods and features.ini from -Main; the native parts (hook, Lua DLL, ShUiHost and Chromium's CREDITS.html, a
    # git-ignored output of that build) from -Native (default: the same tree; the no-ACE test 2026-11-23: the merged
    # beta1-rc3 tree with main's native build)
    $Nat = if ($Native) { $Native } else { $Main }
    Log "payload: patches from $Main, native parts from $Nat"
    $o = & "$Bin\shexp_payload.exe" --out $P --version 1.0.0-devtest --stock-smods "$Source\mods" --repo $Main `
        --hook "$Nat\native\build\stonehearth_expanded.dll" --features "$Main\native\features.ini" --lua "$Nat\native\lua51\build\lua-5.1.5.dll" `
        --openssl $OpenSsl --uihost "$Nat\native\build\uihost" --credits "$Nat\packaging\CREDITS.html" 2>&1 | Select-Object -Last 1
    Log "payload: $o"; if ($LASTEXITCODE -ne 0) { throw 'payload build failed' }
    $r = Invoke-Launcher install, '--game', $Game, '--payload', $P
    if ($r.code -ne 0) { throw 'install failed' }
    $s = Invoke-Launcher status, '--game', $Game
    if ($s.text -match 'wanted|Unknown|Missing') { throw 'files not as wanted after install' }

    # ---- 5. no auto-load for the run (title screen needed), then the game tests
    # not parsed: the game's file has keys that differ only in case ("Brutal" / "brutal"), which ConvertFrom-Json
    # refuses. The key is renamed at the byte level (Latin-1 is 1 byte = 1 char), every other byte stays; restored after.
    $us = "$Game\user_settings.json"
    $l1 = [Text.Encoding]::GetEncoding(28591)
    $raw = $l1.GetString([IO.File]::ReadAllBytes($us))
    $new = ([regex]'"load_game"(\s*:)').Replace($raw, '"shexp_test_no_load_game"$1', 1)
    if ($new -ne $raw) { [IO.File]::WriteAllBytes($us, $l1.GetBytes($new)); Log 'save auto-load off for the run ("load_game" renamed; the file is restored after)' }
    if ($manual) {
        # ---- 5m. the user drives the launcher window; we only watch the processes
        $gui = "$Game\stonehearth_expanded\StonehearthExpanded.exe"; Gate $gui
        if (-not (Test-Path -LiteralPath $gui)) { throw "the installed launcher is missing: $gui" }
        try { $Host.UI.RawUI.WindowTitle = 'Stonehearth Expanded launcher test - LEAVE THIS WINDOW OPEN (it puts the dev copy back at the end)' } catch { }
        Write-Host ''
        Write-Host '  ==========================================================================================' -ForegroundColor Yellow
        Write-Host '   The Stonehearth Expanded launcher window opens now. Use it as a player would: PLAY, load a save.' -ForegroundColor Yellow
        Write-Host '   LEAVE THIS WINDOW OPEN. When the game and the launcher are both closed, it puts the dev copy back' -ForegroundColor Yellow
        Write-Host '   by itself. (If it gets closed anyway, a hidden helper still does the restore.)' -ForegroundColor Yellow
        Write-Host '   To run the restore again by hand:' -ForegroundColor Yellow
        Write-Host "   $restoreCmd" -ForegroundColor Yellow
        Write-Host '  ==========================================================================================' -ForegroundColor Yellow
        Write-Host ''
        $lp = Start-Process -FilePath $gui -WorkingDirectory "$Game\stonehearth_expanded" -PassThru
        Log "manual: launcher window opened (pid $($lp.Id), $gui). Waiting until the launcher and the game have both closed (at most $ManualMinutes min; Ctrl+C restores too)"
        WaitAllClosed 'manual'
    } else {
        & powershell -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\game_test.ps1" -Game $Game -Modes ($Modes -join ',') `
            -ExpectSlot $busy -ReleaseLine $busy -Out "$Out\game_test" | ForEach-Object { Log "game_test: $_" }
        $gt = $LASTEXITCODE; Log "game_test.ps1 exit $gt (failed checks)"; $script:fails += $gt
    }
    if ((SlotText) -ne $busy) { Log 'WARNING: the slot line changed during the run; our busy line is written back'; Set-Content -LiteralPath $Note -Encoding utf8 -Value $busy }
    if (Test-Path -LiteralPath "$Game\stonehearth_expanded\logs") { Copy-Item -LiteralPath "$Game\stonehearth_expanded\logs" -Destination "$Out\hook_logs" -Recurse -Force; Log "hook logs kept in $Out\hook_logs" }
    if (Test-Path -LiteralPath "$Game\stonehearth_expanded\launcher.log") {
        Copy-Item -LiteralPath "$Game\stonehearth_expanded\launcher.log" -Destination "$Out\launcher.log" -Force
        if ($manual) { Get-Content -LiteralPath "$Out\launcher.log" | ForEach-Object { Log "launcher.log: $_" } }
    }
    if (Test-Path -LiteralPath "$Game\stonehearth_expanded\install.json") {
        $r = Invoke-Launcher uninstall, '--game', $Game
        if ($r.code -ne 0) { $script:fails++; Log 'FAIL  uninstall' }
    } elseif ($manual) { Log 'manual: the launcher was already uninstalled from its window' }
    else { $script:fails++; Log 'FAIL  not installed any more before the uninstall' }
} catch { $script:fails++; Log "ERROR: $($_.Exception.Message)" }
finally { Restore-DevCopy $true }
exit $script:fails
