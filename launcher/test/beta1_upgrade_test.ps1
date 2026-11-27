# launcher\test\beta1_upgrade_test.ps1 - beta 1 -> beta 2 with the rename (user 2026-11-23; docs\rename_stonehearth_expanded.md).
# The install is made by the REAL beta 1 launcher (a dev build of the tag beta1-candidate in its own worktree, -Beta1),
# then this launcher must: refuse PLAY / Repair until Update, ask for Steam to be closed when its launch option is ours,
# rename beta 1's folders (<game>\shperf, x64\shperf, shperf_cache) and what named them (install.json, Steam's launch
# option, user_settings.json keys, features.user.ini), survive being killed right after the folder move, and uninstall
# both layouts byte for byte. No game launch; fixtures only: a fake game folder made from -Source, a fake Steam folder
# (SHEXP_TEST_STEAM_DIR), a fake Workshop folder with ACE, save backups in -Work. Never the live library.
#   powershell -File launcher\test\beta1_upgrade_test.ps1 -Work <SHORT scratch dir> -Source <scratch stock copy> -Beta1 <beta 1 worktree>
# The beta 1 worktree: git worktree add --detach <dir> beta1-candidate, copy launcher\dev_local.ini, launcher\build.cmd.
# -Work must be short (C:\Dev\x): the deepest payload path under the game folder is ~150 characters (MAX_PATH 260).
param([Parameter(Mandatory)] [string] $Work,
      [Parameter(Mandatory)] [string] $Source,
      [Parameter(Mandatory)] [string] $Beta1,
      [string] $Hook = '',
      [string] $Lua = 'C:\Dev\StonehearthPerf\native\lua51\build\lua-5.1.5.dll',
      [string] $OpenSsl = '',
      [string] $OldVersion = '1.0.0-beta1',   # the version the old build installs (a beta 2 worktree: 1.0.0-beta2)
      # the package test (coordinator 2026-11-27): the REAL release payloads instead of building them - the old one
      # (e.g. beta 2's zip, unpacked: <folder>\payload) installed by the old dev launcher, the new one (Beta 3's zip)
      # by this tree's dev launcher (dev builds: the fixtures stay in force; a release launcher would read the real Steam).
      # With them, also: a launcher setting (auto_close=0) and a save backup made by the old launcher survive the update.
      [string] $OldPayload = '',
      [string] $NewPayload = '')
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
if (-not $Hook) { $Hook = "$Repo\native\build\stonehearth_expanded.dll" }
if (-not $OpenSsl) {   # the dev copy's OpenSSL build, under its new folder name or beta 1's (tools\rename_shperf.ps1 -DevCopy)
    $OpenSsl = @('C:\Dev\Stonehearth\stonehearth_expanded_openssl\1.0.2u', 'C:\Dev\Stonehearth\shperf_openssl\1.0.2u') |   # old-name-ok
        Where-Object { Test-Path -LiteralPath "$_\libeay32.dll" } | Select-Object -First 1
}
function Norm([string] $p) { $f = [IO.Path]::GetFullPath($p).TrimEnd('\'); if ($f.EndsWith(':')) { $f += '\' }; $f }
$Work = Norm $Work; $Source = Norm $Source; $Beta1 = Norm $Beta1
. "$PSScriptRoot\dev_local.ps1"; Assert-NotProtected @($Work, $Source, $Beta1)
$Exe = "$Repo\launcher\build\StonehearthExpanded.exe"; $OldExe = "$Beta1\launcher\build\StonehearthExpanded.exe"
foreach ($e in $Exe, $OldExe) {
    $v = (& $e --version 2>&1 | Out-String).Trim()
    if ($v -notmatch ' dev$') { throw "not a dev build ('$v'): $e" }
}
New-Item -ItemType Directory -Force $Work | Out-Null
Set-Location $Work
$env:SHEXP_PROTECT = "$Work\protected"
$env:SHEXP_TEST_BACKUP_DIR = "$Work\save_backups"
$WSA = "$Work\workshop_ace"
if (-not (Test-Path "$WSA\1577375188\stonehearth_ace\manifest.json")) {
    [void][IO.Directory]::CreateDirectory("$WSA\1577375188\stonehearth_ace"); Set-Content "$WSA\1577375188\stonehearth_ace\manifest.json" '{ "info": { "name": "fixture ACE" } }'
}
$env:SHEXP_TEST_WORKSHOP_DIR = $WSA
$fail = 0; $n = 0
function Check([bool] $ok, [string] $what) { $script:n++; if ($ok) { "PASS  $what" } else { "FAIL  $what"; $script:fail++ } }
function Sha([string] $f) { if (-not (Test-Path -LiteralPath $f)) { return "(missing $f)" }; (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash }
function RemoveScratch([string] $p) {
    if (-not (Test-Path -LiteralPath $p)) { return }
    if (((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "refusing to delete through a link: $p" }
    Remove-Item -LiteralPath $p -Recurse -Force
}
function Invoke-Env([string] $exePath, [hashtable] $envs, [string[]] $a) {
    $psi = New-Object Diagnostics.ProcessStartInfo $exePath
    $psi.Arguments = ($a | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    foreach ($k in $envs.Keys) { $psi.EnvironmentVariables[$k] = $envs[$k] }
    $p = [Diagnostics.Process]::Start($psi); $o = $p.StandardOutput.ReadToEnd() + $p.StandardError.ReadToEnd(); $p.WaitForExit()
    $script:lastExit = $p.ExitCode; $o.Trim()
}
function New-Cli([string] $exePath, [hashtable] $envs, [string[]] $a) { Invoke-Env $exePath $envs (@('--cli') + $a) }
function TreeHashes([string] $root) {
    @(Get-ChildItem -LiteralPath $root -Recurse -File -Force | Sort-Object FullName | ForEach-Object { $_.FullName.Substring($root.Length + 1) + "`t" + (Sha $_.FullName) })
}
$managed = 'x64\Stonehearth.exe', 'x64\lua-5.1.5.dll', 'x64\libeay32.dll', 'x64\ssleay32.dll', 'mods\stonehearth.smod', 'mods\radiant.smod'
function New-Game([string] $g) {
    RemoveScratch $g
    foreach ($f in $managed + 'x64\stonehearthd.dll', 'x64\steam_api64.dll', 'steam_appid.txt', 'Stonehearth.exe', 'mods\stonehearth_tests.smod') {
        New-Item -ItemType Directory -Force (Split-Path "$g\$f") | Out-Null
        Copy-Item -LiteralPath "$Source\$f" -Destination "$g\$f"
    }
}
# a fake Steam folder: account 101 has Stonehearth without launch options (Set it for me sets ours there)
function New-Steam([string] $sf) {
    RemoveScratch $sf
    $vdf = (@('"UserLocalConfigStore"', '{', "`t`"Software`"", "`t{", "`t`t`"Valve`"", "`t`t{", "`t`t`t`"Steam`"", "`t`t`t{", "`t`t`t`t`"apps`"", "`t`t`t`t{",
              "`t`t`t`t`t`"253250`"", "`t`t`t`t`t{", "`t`t`t`t`t`t`"LastPlayed`"`t`t`"1700000000`"", "`t`t`t`t`t}", "`t`t`t`t}", "`t`t`t}", "`t`t}", "`t}", '}') -join "`n") + "`n"
    [void][IO.Directory]::CreateDirectory("$sf\userdata\101\config")
    [IO.File]::WriteAllText("$sf\userdata\101\config\localconfig.vdf", $vdf, (New-Object Text.UTF8Encoding($false)))
}
function Lo([string] $sf) { [IO.File]::ReadAllText("$sf\userdata\101\config\localconfig.vdf") }
function VEsc([string] $v) { $v.Replace('\', '\\').Replace('"', '\"') }
$OldDir = 'shperf'; $OldHook = 'x64\shperf'; $OldCache = 'shperf_cache'   # beta 1's names (old-name-ok)
$NewDir = 'stonehearth_expanded'; $NewHook = 'x64\stonehearth_expanded'; $NewCache = 'stonehearth_expanded_cache'

"== payloads (beta 1's from its own tool and repo; ours)"
$PackageMode = [bool]($OldPayload -and $NewPayload)
$NewVersion = '1.0.0-beta2test'
if ($PackageMode) {
    $PB1 = Norm $OldPayload; $PB2 = Norm $NewPayload
    $OldVersion = ([IO.File]::ReadAllText("$PB1\payload.json") | ConvertFrom-Json).Version
    $NewVersion = ([IO.File]::ReadAllText("$PB2\payload.json") | ConvertFrom-Json).Version
    Check ((Get-Content "$PB1\payload.json" -Raw) -match [regex]::Escape('x64\\shperf\\shperf_hook.dll')) "the old release payload ($OldVersion, $PB1): its hook goes to x64\shperf"   # old-name-ok
    Check ((Get-Content "$PB2\payload.json" -Raw) -match [regex]::Escape('x64\\stonehearth_expanded\\stonehearth_expanded.dll') -and (Get-Content "$PB2\payload.json" -Raw) -notmatch 'shperf') "the new release payload ($NewVersion, $PB2): no old name in it"   # old-name-ok
} else {
$PB1 = "$Work\payload_b1"; $PB2 = "$Work\payload_b2"; RemoveScratch $PB1; RemoveScratch $PB2
$HookB1 = "$Work\hook_b1\shperf_hook.dll"   # old-name-ok (any DLL: the payload tool places it as beta 1's hook)
New-Item -ItemType Directory -Force (Split-Path $HookB1) | Out-Null; Copy-Item -LiteralPath $Hook -Destination $HookB1 -Force
$o = Invoke-Env "$Beta1\launcher\build\shexp_payload.exe" @{} @('--out', $PB1, '--version', $OldVersion, '--stock-smods', "$Source\mods", '--repo', $Beta1, '--hook', $HookB1,
                                                              '--features', "$Beta1\native\features.ini", '--lua', $Lua, '--openssl', $OpenSsl)
Check ($lastExit -eq 0 -and (Get-Content "$PB1\payload.json" -Raw) -match [regex]::Escape('x64\\shperf\\shperf_hook.dll')) 'beta 1 payload built (its hook goes to x64\shperf)'   # old-name-ok
$o = Invoke-Env "$Repo\launcher\build\shexp_payload.exe" @{} @('--out', $PB2, '--version', $NewVersion, '--stock-smods', "$Source\mods", '--repo', $Repo, '--hook', $Hook,
                                                             '--features', "$Repo\native\features.ini", '--lua', $Lua, '--openssl', $OpenSsl)
Check ($lastExit -eq 0 -and (Get-Content "$PB2\payload.json" -Raw) -match [regex]::Escape('x64\\stonehearth_expanded\\stonehearth_expanded.dll') -and (Get-Content "$PB2\payload.json" -Raw) -notmatch 'shperf') 'our payload built (no old name in it)'   # old-name-ok
}

# a beta 1 install as a tester has it: switch changes, the hook's cache, settings keys, Steam's launch option
$settingsB1 = "{`r`n  `"mods`" : {`r`n    `"shperf_bugfix`" : { `"speed_cap`" : false },`r`n    `"stonehearth`" : { `"shperf_follow_attack_order`" : 0, `"enable_vsync`" : true },`r`n" +
              "    `"stonehearth_ace`" : { `"enabled`" : true }`r`n  },`r`n  `"shperf`" : { `"ui_host`" : false },`r`n  `"shperf_gfx`" : { `"render_scale`" : 75 },`r`n" +
              "  `"shperf_net_compression`" : 9,`r`n  `"shperf_x`" : 1,`r`n  `"stonehearth_expanded_x`" : 2,`r`n  `"note`" : `"shperf_gfx stays in a value`"`r`n}`r`n"   # old-name-ok
function New-Beta1([string] $g, [string] $sf, [bool] $withSettings) {
    New-Game $g
    $script:beforeTree = TreeHashes $g
    $o = New-Cli $OldExe @{} @('install', '--game', $g, '--payload', $PB1, '--no-backup')
    Check ($lastExit -eq 0 -and (Test-Path "$g\$OldDir\install.json") -and (Test-Path "$g\$OldHook\shperf_hook.dll")) "beta 1 installed into $OldDir\ and $OldHook\ ($(Split-Path $g -Leaf))"   # old-name-ok
    Set-Content -LiteralPath "$g\$OldHook\features.user.ini" "gfx_diag=0`r`n" -Encoding ASCII
    [void][IO.Directory]::CreateDirectory("$g\$OldCache"); Set-Content -LiteralPath "$g\$OldCache\mod_hashes.tsv" "x`tx" -Encoding ASCII
    if ($withSettings) { [IO.File]::WriteAllText("$g\user_settings.json", $settingsB1, (New-Object Text.UTF8Encoding($false))) }
    New-Steam $sf
    $o = New-Cli $OldExe @{ SHEXP_TEST_STEAM_DIR = $sf; SHEXP_TEST_STEAM_RUNNING = '0' } @('launch-option', 'set', '--game', $g)
    Check ((Lo $sf).Contains((VEsc "`"$g\$OldDir\StonehearthExpanded.exe`" %command%"))) 'beta 1 set Steam''s launch option to its launcher in shperf\'   # old-name-ok
    if ($PackageMode) {
        # a launcher setting and a save backup, both made by the old launcher (save backups: SHEXP_TEST_BACKUP_DIR in -Work)
        $o = New-Cli $OldExe @{} @('set', 'auto_close', '0', '--game', $g)
        $sv = "$g\saved_games\9999999"; [void][IO.Directory]::CreateDirectory($sv); Set-Content -LiteralPath "$sv\metadata.json" '{ "town_name" : "Testdorf" }'
        $o = New-Cli $OldExe @{} @('backup-saves', '--game', $g)
        RemoveScratch "$g\saved_games"   # (the folder was not there before: the byte-for-byte checks compare with the stock tree)
        $script:oldBackups = @(Get-ChildItem -LiteralPath "$Work\save_backups" -Filter '*.zip' -ErrorAction SilentlyContinue | ForEach-Object { $_.Name + "`t" + (Sha $_.FullName) })
        Check ((Get-Content -LiteralPath "$g\$OldDir\launcher.ini" -Raw) -match '(?m)^auto_close=0' -and $script:oldBackups.Count -ge 1) "the old launcher's setting (auto_close=0) and a save backup by it ($($script:oldBackups.Count) zip(s))"   # old-name-ok
    }
}

"== A: update a beta 1 install"
$G = "$Work\ga"; $SF = "$Work\steam_a"
New-Beta1 $G $SF $true
$steamRun = @{ SHEXP_TEST_STEAM_DIR = $SF; SHEXP_TEST_STEAM_RUNNING = '1' }; $steamIdle = @{ SHEXP_TEST_STEAM_DIR = $SF; SHEXP_TEST_STEAM_RUNNING = '0' }
$o = New-Cli $Exe $steamIdle @('status', '--game', $G)
Check ($lastExit -eq 0 -and $o -match ("installed: " + [regex]::Escape($OldVersion)) -and $o -match 'the old name, beta 1 and beta 2' -and $o -match 'update needed: .*Press Update') 'status: beta 1''s folder seen, update needed'
$o = New-Cli $Exe $steamIdle @('expanded', '--game', $G)
Check ($lastExit -ne 0 -and $o -match 'Press Update' -and (Test-Path "$G\$OldDir\install.json") -and -not (Test-Path "$G\$NewDir")) 'PLAY (expanded) refused before the update; nothing moved'
$o = New-Cli $Exe $steamIdle @('repair', '--game', $G)
Check ($lastExit -ne 0 -and $o -match 'Press Update' -and -not (Test-Path "$G\$NewDir")) 'Repair refused before the update; nothing moved'
$o = New-Cli $Exe $steamRun @('install', '--game', $G, '--payload', $PB2, '--no-backup')
Check ($lastExit -ne 0 -and $o -match 'Close Steam first' -and (Test-Path "$G\$OldDir\install.json") -and -not (Test-Path "$G\$NewDir")) 'Update with Steam running (our launch option set): refused, nothing moved'
$userB1 = [IO.File]::ReadAllBytes("$G\user_settings.json")
$o = New-Cli $Exe $steamIdle @('install', '--game', $G, '--payload', $PB2, '--no-backup')
$o
Check ($lastExit -eq 0 -and $o -match ('installed ' + [regex]::Escape($NewVersion))) "Update from $OldVersion to $NewVersion`: exit 0"
if ($PackageMode) {
    Check ((Get-Content -LiteralPath "$G\$NewDir\launcher.ini" -Raw) -match '(?m)^auto_close=0') 'the update kept the launcher setting (auto_close=0 in stonehearth_expanded\launcher.ini)'
    $nowBackups = @(Get-ChildItem -LiteralPath "$Work\save_backups" -Filter '*.zip' -ErrorAction SilentlyContinue | ForEach-Object { $_.Name + "`t" + (Sha $_.FullName) })
    Check (-not (Compare-Object $script:oldBackups $nowBackups)) "the update kept the save backups byte for byte ($($nowBackups.Count) zip(s))"
}
Check (-not (Test-Path "$G\$OldDir") -and (Test-Path "$G\$NewDir\install.json") -and (Test-Path "$G\$NewDir\backup") -and (Test-Path "$G\$NewDir\smods\original\stonehearth.smod")) 'shperf\ became stonehearth_expanded\ (record, backups, stock smods)'   # old-name-ok
Check (-not (Test-Path "$G\$OldHook") -and (Test-Path "$G\$NewHook\stonehearth_expanded.dll") -and ((Get-Content "$G\$NewHook\features.user.ini" -Raw) -match 'gfx_diag=0')) 'x64\shperf is gone; the new hook in x64\stonehearth_expanded; features.user.ini kept'   # old-name-ok
Check (-not (Test-Path "$G\$OldCache")) 'shperf_cache\ removed (the hook rebuilds its cache under the new name)'   # old-name-ok
$j = Get-Content "$G\$NewDir\install.json" -Raw
Check ($j -notmatch 'shperf' -and $j -match [regex]::Escape($NewVersion)) 'install.json names no old folder (Added, fingerprints)'   # old-name-ok
Check ((Sha "$G\$NewDir\StonehearthExpanded.exe") -eq (Sha $Exe)) 'the new launcher is in stonehearth_expanded\'
$us = [IO.File]::ReadAllText("$G\user_settings.json")
Check ($us.Contains('"stonehearth_expanded_options" : { "ui_host" : false }') -and $us.Contains('"stonehearth_expanded_gfx" : { "render_scale" : 75 }') -and $us.Contains('"stonehearth_expanded_bugfix" : { "speed_cap" : false }') -and
       $us.Contains('"stonehearth_expanded_follow_attack_order" : 0') -and $us.Contains('"stonehearth_expanded_net_compression" : 9')) 'user_settings.json: beta 1''s keys have their new names'
Check ($us.Contains('"shperf_x" : 1') -and $us.Contains('"stonehearth_expanded_x" : 2') -and $us.Contains('"note" : "shperf_gfx stays in a value"') -and $us.Contains('"enable_vsync" : true')) 'user_settings.json: a key whose new name exists is left, values and other keys untouched'   # old-name-ok
Check ((Sha "$G\$NewDir\backup\user_settings.before_rename.json") -eq ((Get-FileHash -InputStream ([IO.MemoryStream]::new($userB1)) -Algorithm SHA256).Hash)) 'the settings file from before is kept in stonehearth_expanded\backup'
Check ((Lo $SF).Contains((VEsc "`"$G\$NewDir\StonehearthExpanded.exe`" %command%")) -and -not (Lo $SF).Contains('shperf') -and $o -match "Steam's launch option now starts") 'Steam''s launch option points at the moved launcher'   # old-name-ok
$o = New-Cli $Exe $steamIdle @('status', '--game', $G)
Check ($o -notmatch 'wanted' -and $o -notmatch 'Unknown|Missing' -and $o -notmatch 'update needed' -and $o -notmatch 'the old name, beta 1 and beta 2') 'status: every managed file as wanted, no update needed'
$o = New-Cli $Exe $steamIdle @('expanded', '--game', $G)
Check ($lastExit -eq 0) 'PLAY''s file check (expanded) passes after the update'
$o = New-Cli $Exe $steamIdle @('launch-option', 'status', '--game', $G)
Check ($o -match 'status: set') 'launch-option status: set (the record moved with the folder)'
$o = New-Cli $Exe $steamIdle @('uninstall', '--game', $G)
$afterTree = @(TreeHashes $G | Where-Object { $_ -notmatch '^user_settings\.json\t' })
$extra = @($afterTree | Where-Object { $beforeTree -notcontains $_ })
$gone = @($beforeTree | Where-Object { $afterTree -notcontains $_ })
Check ($lastExit -eq 0 -and $extra.Count -eq 0 -and $gone.Count -eq 0) "uninstall after the update: the game folder byte for byte as before beta 1 (user_settings.json aside; extra: $($extra -join ', '); gone: $($gone -join ', '))"
Check (-not (Lo $SF).Contains('%command%')) 'the uninstall put Steam''s launch option back'

"== B: uninstall a beta 1 install directly (its folders still under the old names)"
$G = "$Work\gb"; $SF = "$Work\steam_b"
New-Beta1 $G $SF $false
$o = New-Cli $Exe @{ SHEXP_TEST_STEAM_DIR = $SF; SHEXP_TEST_STEAM_RUNNING = '0' } @('uninstall', '--game', $G)
$o
$afterTree = TreeHashes $G
$extra = @($afterTree | Where-Object { $beforeTree -notcontains $_ }); $gone = @($beforeTree | Where-Object { $afterTree -notcontains $_ })
Check ($lastExit -eq 0 -and $extra.Count -eq 0 -and $gone.Count -eq 0) "uninstall from beta 1's layout: byte for byte as before (extra: $($extra -join ', '); gone: $($gone -join ', '))"
Check (-not (Lo $SF).Contains('%command%') -and $o -match 'put back') 'Steam''s launch option put back from beta 1''s record'

"== C: the update killed right after the folder move, then run again"
$G = "$Work\gc"; $SF = "$Work\steam_c"
New-Beta1 $G $SF $true
$steamIdle = @{ SHEXP_TEST_STEAM_DIR = $SF; SHEXP_TEST_STEAM_RUNNING = '0' }
$faultEnv = $steamIdle.Clone(); $faultEnv['SHEXP_TEST_FAULT'] = 'old-layout-moved'
$o = New-Cli $Exe $faultEnv @('install', '--game', $G, '--payload', $PB2, '--no-backup')
$log = Get-Content "$G\$NewDir\launcher.log" -Tail 5 -ErrorAction SilentlyContinue | Out-String
Check ($lastExit -ne 0 -and $log -match 'TEST FAULT: killed at old-layout-moved' -and -not (Test-Path "$G\$OldDir") -and (Test-Path "$G\$NewDir\install.json")) 'killed after the move: the folder has its new name'
$o = New-Cli $Exe $steamIdle @('status', '--game', $G)
Check ($o -match 'PENDING install' -and $o -match 'update needed') 'status after the kill: install pending, update needed'
$o = New-Cli $Exe $steamIdle @('expanded', '--game', $G)
Check ($lastExit -ne 0) 'PLAY refused until the update is finished'
$o = New-Cli $Exe $steamIdle @('install', '--game', $G, '--payload', $PB2, '--no-backup')
Check ($lastExit -eq 0 -and -not (Test-Path "$G\$OldHook") -and ((Get-Content "$G\$NewHook\features.user.ini" -Raw) -match 'gfx_diag=0') -and -not (Test-Path "$G\$OldCache")) 'Install again finishes it: old hook folder gone, features.user.ini kept, old cache gone'
Check ((Lo $SF).Contains((VEsc "`"$G\$NewDir\StonehearthExpanded.exe`" %command%"))) 'Steam''s launch option was pointed at the moved launcher before the kill'
$o = New-Cli $Exe $steamIdle @('uninstall', '--game', $G)
Check ($lastExit -eq 0 -and -not (Test-Path "$G\$NewDir") -and -not (Test-Path "$G\$NewHook")) 'uninstall after the finished update'

""
"RESULT: $($n - $fail) of $n passed"
if ($fail) { exit 1 }
