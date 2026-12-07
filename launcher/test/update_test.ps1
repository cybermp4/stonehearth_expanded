# launcher\test\update_test.ps1 - UPDATE of an install of the same layout with the REAL release folders (docs\launcher_design.md
# section 34; Beta 4 package test, coordinator 2026-11-28): the old release's launcher installs its payload into a fake
# game, the player changes things, then the new release's launcher shows UPDATE and updates in place. Checked after
# the update: the player's settings and the stock backups kept, the folder byte for byte a fresh install of the new
# release (a file it no longer ships is gone), the old launcher refuses the newer install, the new one refuses a
# downgrade, and the uninstall gives the stock folder back. Each release's own launcher is used, so the test runs the
# shipped code. Release launchers have no test switches, so:
#   - SHEXP_PROTECT carries launcher\dev_local.ini's protect= folders: the live library is refused;
#   - every install runs with --no-backup (a release launcher's save backups would go to Documents); no saves in the game;
#   - Steam's launch option is not touched (a release launcher would read the real Steam);
#   - the window (only with -Window, and only while Discord is closed) is opened once, read from its log, and closed.
# No game start. A fake game folder made from -Source (scratch stock files, read only); -Work must be short (the deepest
# payload path is ~150 characters below the game folder: game folders up to ~110 characters).
#   powershell -File launcher\test\update_test.ps1 -Work C:\Dev\pk_u -Source <stock copy> -Old <old release folder> -New <new release folder> [-Window]
# The release folders: a zip unpacked (its one folder: StonehearthExpanded.exe, payload\, ...).
param([Parameter(Mandatory)] [string] $Work,
      [Parameter(Mandatory)] [string] $Source,
      [Parameter(Mandatory)] [string] $Old,
      [Parameter(Mandatory)] [string] $New,
      [switch] $Window)
$ErrorActionPreference = 'Stop'
function Norm([string] $p) { [IO.Path]::GetFullPath($p).TrimEnd('\') }
$Work = Norm $Work; $Source = Norm $Source; $Old = Norm $Old; $New = Norm $New
. "$PSScriptRoot\dev_local.ps1"; Assert-NotProtected @($Work, $Source)
$env:SHEXP_PROTECT = ($DevProtect -join ';')
$script:n = 0; $script:fail = 0
function Check([bool] $ok, [string] $what) { $script:n++; if ($ok) { "PASS  $what" } else { "FAIL  $what"; $script:fail++ } }
function Sha([string] $f) { if (-not (Test-Path -LiteralPath $f)) { return "(missing $f)" }; (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash }
function TreeHashes([string] $root) { @(Get-ChildItem -LiteralPath $root -Recurse -File -Force | Sort-Object FullName | ForEach-Object { $_.FullName.Substring($root.Length + 1) + "`t" + (Sha $_.FullName) }) }
function RunCli([string] $exe, [string[]] $a) {   # the launcher's --cli: its output; the exit code in $lastExit
    $o = & $exe --cli @a 2>&1 | ForEach-Object { "$_" } | Out-String; $script:lastExit = $LASTEXITCODE; $o.Trim()
}
$OldExe = "$Old\StonehearthExpanded.exe"; $NewExe = "$New\StonehearthExpanded.exe"
foreach ($f in $OldExe, $NewExe, "$Old\payload\payload.json", "$New\payload\payload.json") { if (-not (Test-Path -LiteralPath $f)) { throw "missing: $f" } }
$oldVer = ([IO.File]::ReadAllText("$Old\payload\payload.json") | ConvertFrom-Json).Version
$newVer = ([IO.File]::ReadAllText("$New\payload\payload.json") | ConvertFrom-Json).Version
"== $oldVer ($Old, launcher $((& $OldExe --version 2>&1 | Out-String).Trim())) -> $newVer ($New, launcher $((& $NewExe --version 2>&1 | Out-String).Trim()))"

# the fake games: the one that is updated, and one for a fresh install of the new release (the comparison)
function New-FakeGame([string] $gameDir) {
    if (Test-Path -LiteralPath $gameDir) { Remove-Item -LiteralPath $gameDir -Recurse -Force }
    foreach ($f in 'x64\Stonehearth.exe', 'x64\stonehearthd.dll', 'x64\lua-5.1.5.dll', 'x64\libeay32.dll', 'x64\ssleay32.dll', 'x64\steam_api64.dll', 'mods\stonehearth.smod', 'mods\radiant.smod', 'mods\stonehearth_tests.smod', 'steam_appid.txt', 'Stonehearth.exe') {
        [void][IO.Directory]::CreateDirectory((Split-Path "$gameDir\$f")); Copy-Item -LiteralPath "$Source\$f" -Destination "$gameDir\$f"
    }
    if ($gameDir.Length -gt 110) { throw "-Work too long: the game folder $gameDir has $($gameDir.Length) characters (at most ~110)" }
}
# everything an install put into a game folder, without what records the history or the player's own changes
function InstallTree([string] $gameDir) {
    # (install.json.bak: the journal's previous state, which the journal writer keeps (Util.cs); an update has had more saves than a fresh install)
    @(TreeHashes $gameDir | Where-Object { $_ -notmatch '^(stonehearth_expanded\\(launcher\.log|launcher\.ini|install\.json|install\.json\.bak|preinstall_paths\.txt)|x64\\stonehearth_expanded\\features\.user\.ini)\t' })
}
$G = "$Work\game"; $G2 = "$Work\fresh"
New-FakeGame $G
$before = TreeHashes $G

"== the old release installs; the player changes things"
$o = RunCli $OldExe @('install', '--game', $G, '--payload', "$Old\payload", '--no-backup')
Check ($lastExit -eq 0 -and $o -match ('installed ' + [regex]::Escape($oldVer))) "the old launcher installs $oldVer ($(($o -split "`n")[-1]))"
$null = RunCli $OldExe @('set', 'auto_close', '0', '--game', $G)
Set-Content -LiteralPath "$G\x64\stonehearth_expanded\features.user.ini" "# mine`r`nmh_early=1" -Encoding ASCII
$keptBefore = @(TreeHashes "$G\stonehearth_expanded\backup") + @("features.user.ini`t" + (Sha "$G\x64\stonehearth_expanded\features.user.ini"))
Check ((Get-Content -LiteralPath "$G\stonehearth_expanded\launcher.ini" -Raw) -match '(?m)^auto_close=0') 'stand-in for the player''s settings: auto_close=0, a features.user.ini'

if ($Window) {
    # (the new launcher's update check would ask GitHub: tests make no real request, so update_check=0 first)
    $null = RunCli $OldExe @('set', 'update_check', '0', '--game', $G)
    "== the new release's window offers UPDATE (opened, read from its log, closed; no click)"
    if (@(Get-Process -Name Discord*, *discord* -ErrorAction SilentlyContinue).Count -or @([IO.Directory]::GetFiles('\\.\pipe\') | Where-Object { $_ -match 'discord-ipc' }).Count) {
        'SKIP  the window: Discord is running (its card would show the player''s status)'
    } else {
        $logF = "$G\stonehearth_expanded\launcher.log"; $from = (Get-Item -LiteralPath $logF).Length
        $psi = New-Object Diagnostics.ProcessStartInfo $NewExe
        $psi.Arguments = "--game `"$G`""; $psi.UseShellExecute = $false; $psi.WorkingDirectory = $New
        $psi.EnvironmentVariables['SHEXP_PROTECT'] = $env:SHEXP_PROTECT
        $lp = [Diagnostics.Process]::Start($psi)
        $until = (Get-Date).AddSeconds(25); $shown = $null
        while ((Get-Date) -lt $until -and -not $lp.HasExited) {
            Start-Sleep -Milliseconds 400
            $fs = [IO.File]::Open($logF, 'Open', 'Read', 'ReadWrite'); try { [void]$fs.Seek($from, 'Begin'); $txt = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Dispose() }
            $shown = [regex]::Match($txt, 'window shows: Main: [^\r\n]*').Value
            if ($shown) { break }
        }
        if (-not $lp.HasExited) { [void]$lp.CloseMainWindow(); if (-not $lp.WaitForExit(15000)) { $lp.Kill(); '  (the window did not close in 15 s: killed)' } }
        Check ($shown -match 'Status: Update available: Stonehearth Expanded ' -and $shown -match '\| UPDATE \[yellow\]') "the window: Update available and the UPDATE button ($($shown.Substring(0, [Math]::Min(200, $shown.Length))))"
        Check ($lp.HasExited) 'the window closed again'
    }
}

"== the new release updates in place"
$o = RunCli $NewExe @('install', '--game', $G, '--payload', "$New\payload", '--no-backup')
Check ($lastExit -eq 0 -and $o -match ('installed ' + [regex]::Escape($newVer))) "the new launcher updates to $newVer ($(($o -split "`n")[-1]))"
$o = RunCli $NewExe @('status', '--game', $G)
Check ($o -match ('installed: ' + [regex]::Escape($newVer) + ', mode expanded') -and $o -notmatch 'PENDING' -and $o -notmatch 'wanted' -and $o -notmatch 'Unknown|Missing') 'status: the new version, every managed file as wanted'
Check (-not (Compare-Object $keptBefore (@(TreeHashes "$G\stonehearth_expanded\backup") + @("features.user.ini`t" + (Sha "$G\x64\stonehearth_expanded\features.user.ini"))))) 'the update kept the stock backups and features.user.ini, byte for byte'
Check ((Get-Content -LiteralPath "$G\stonehearth_expanded\launcher.ini" -Raw) -match '(?m)^auto_close=0') 'the update kept launcher.ini''s auto_close=0'
Check ((Sha "$G\stonehearth_expanded\StonehearthExpanded.exe") -eq (Sha $NewExe)) 'the installed launcher is the new one'
$o = RunCli $NewExe @('expanded', '--game', $G)
Check ($lastExit -eq 0) "PLAY's file check passes after the update ($(($o -split "`n")[-1]))"
# the updated folder must be what a fresh install of the new release makes: a file the new release no longer ships
# (Beta 4: the UI host's dxcompiler.dll) gone, every changed file replaced, nothing of the old release left over
New-FakeGame $G2
$o = RunCli $NewExe @('install', '--game', $G2, '--payload', "$New\payload", '--no-backup')
$freshOk = $lastExit -eq 0
$dt = @(Compare-Object (InstallTree $G2) (InstallTree $G))
Check ($freshOk -and $dt.Count -eq 0) "the updated game folder is byte for byte a fresh install of $newVer (the log, launcher.ini, install.json and its .bak, preinstall_paths.txt and features.user.ini aside; $(@(InstallTree $G).Count) files)$(if ($dt.Count) { ': ' + (@($dt | Select-Object -First 6 | ForEach-Object { $_.InputObject.Split("`t")[0] + $(if ($_.SideIndicator -eq '=>') { ' (the updated one)' } else { ' (the fresh one)' }) }) -join ', ') })"
$o = RunCli $NewExe @('uninstall', '--game', $G2)
Remove-Item -LiteralPath $G2 -Recurse -Force -ErrorAction SilentlyContinue

"== the old launcher leaves the newer install alone; the new one refuses a downgrade"
if ($oldVer -ne $newVer) {
    $s0 = @($(TreeHashes "$G\x64") + $(TreeHashes "$G\mods"))
    $o = RunCli $OldExe @('repair', '--game', $G)
    Check ($lastExit -ne 0 -and $o -match 'newer than this launcher') "the old launcher refuses Repair on the newer install ($(($o -split "`n")[-1].Substring(0, [Math]::Min(140, ($o -split "`n")[-1].Length))))"
    $o = RunCli $NewExe @('install', '--game', $G, '--payload', "$Old\payload", '--no-backup')
    Check ($lastExit -ne 0 -and $o -match 'older than the installed') "the new launcher refuses the old payload (a downgrade) ($(($o -split "`n")[-1].Substring(0, [Math]::Min(140, ($o -split "`n")[-1].Length))))"
    Check (-not (Compare-Object $s0 @($(TreeHashes "$G\x64") + $(TreeHashes "$G\mods")))) 'both refusals changed nothing in x64\ and mods\'
}

"== uninstall"
$o = RunCli $NewExe @('uninstall', '--game', $G)
$diff = Compare-Object $before (TreeHashes $G)
Check ($lastExit -eq 0 -and -not $diff) "the new launcher uninstalls: the game folder byte for byte as before the old install$(if ($diff) { ' (' + (@($diff | Select-Object -First 4 | ForEach-Object { $_.InputObject.Split("`t")[0] + $_.SideIndicator }) -join ', ') + ')' })"
Remove-Item -LiteralPath $G -Recurse -Force -ErrorAction SilentlyContinue
""
"RESULT: $($script:n - $script:fail) of $($script:n) passed"
if ($script:fail) { exit 1 }
