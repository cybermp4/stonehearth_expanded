# launcher\test\clean_install_test.ps1 - the launcher as a NEW PLAYER sees it, on a fresh full copy of the stock game
# (coordinator task 2026-11-22, before the closed beta). Never the dev copy, never a protected folder (launcher\dev_local.ini protect=: the live Steam library, read only).
# Steps (-Steps, comma list, in this order):
#   prepare   (no slot) -Work\Stonehearth = exactly Steam's depot: every file of the installed depot manifest
#             (-Manifest, depotcache, read only) copied from -Library and checked against Steam's own SHA-1; the one
#             file the game rewrites (steam_appid.txt) written as the depot has it. Plus ONE save copy (-Save). Then the
#             whole-tree hash list tree_0_stock.tsv (every file: path, size, SHA-256; every folder).
#   download  (no slot) -Work\download\StonehearthExpanded = the release zip as unpacked: the launcher build,
#             payload\ built from this worktree (main) and main's native build, with the PLAYER features.ini
#             (packaging\features.player.ini, checked by shexp_payload.exe against hook\features.ini).
#   cli       (slot) --cli install / status / uninstall from the download folder; the tree must equal tree_0 again.
#   gui       (slot) the download folder's window (real clicks, as gui_test.ps1): INSTALL, the "Installed" message
#             (-Shortcut: its "Create desktop shortcut" button, else OK); then the game parts, every load through the title screen
#             (Load Game -> the save -> Load) and every quit through Esc -> Exit Game -> Yes:
#               - Play without Expanded: the save copy (-Save; its missing Workshop mods open the Different Mods window: Continue
#                 anyway), then a NEW save made by the stock game;
#               - the installed window (as the desktop shortcut starts it) -> PLAY: docs\base_hash_same.md tests 5 and 1:
#                 the save copy still opens the window but without radiant / stonehearth under "Modified", the stock save
#                 loads with no window ("= your stock archive" in hook.log); then a save made by this build;
#               - test 3 (unless -NoEarlierBuild): another build (download_x: one more stonehearth.smod entry) installed over
#                 it with --cli, PLAY, the save of the build before loads with no window ("= an earlier Expanded build");
#             then the installed window: Settings -> Uninstall... -> Uninstall with the defaults; every difference from the
#             stock tree is named.
# Discord: the game's hook always talks to \\.\pipe\discord-ipc-0..9 (no test switch), so during "gui" a fake Discord
# (FakeDiscord.cs, several clients) holds discord-ipc-0 and records what a player's Discord would get. It refuses to
# start while Discord runs or any discord-ipc pipe exists: the user's real Discord is never used.
# Game slot: claimed only on exactly -ExpectSlot, released with -ReleaseLine on every exit path of a slot step.
#   powershell -File launcher\test\clean_install_test.ps1 -Steps prepare,download
#   powershell -File launcher\test\clean_install_test.ps1 -Steps cli,gui [-Shortcut]
param([string[]] $Steps = @('prepare', 'download'),
      [string] $Work = 'C:\Dev\shexp_clean',
      [string] $Library = '',    # READ ONLY: the depot files are copied from it (default: launcher\dev_local.ini live_game=)
      [string] $Manifest = '',   # READ ONLY (default: launcher\dev_local.ini depot_manifest=)
      [string] $Save = '1766701307887',
      [string] $Main = 'C:\Dev\StonehearthPerf',
      [string] $OpenSsl = 'C:\Dev\Stonehearth\stonehearth_expanded_openssl\1.0.2u',
      [string] $ExpectSlot = 'free for clean install test',
      [string] $ReleaseLine = 'free - clean install test done',
      [switch] $Shortcut,
      [switch] $NoEarlierBuild,   # skip doc base_hash_same.md test 3 (another build installed over this one)
      [switch] $VanillaControls,  # before the Play without Expanded step: the old save under Play without Expanded (a) pure stock, (b) with the
                                  # Workshop folder, -ControlLoads of each taking turns, each crash counted
                                  # (docs\launcher_vanilla_crash.md; coordinator 2026-11-22)
      [int] $ControlLoads = 2,    # loads per control (the overnight control run: 5)
      [string] $FromZip = '',     # the package test: the FINISHED release zip (tools\make_release.ps1) is unpacked as the
                                  # download folder instead of building one; its launcher is a RELEASE build (see below)
      [int] $StartSeconds = 900,
      # prepare: folders with stock copies (same relative paths) for depot files whose library copy is not the depot's
      # (Stonehearth Expanded installed in the library); used only when a copy has Steam's own SHA-1
      [string[]] $StockFallback = @(),
      # the user's Discord stays open (beta 2 package test, coordinator 2026-11-23): before every launcher window and
      # every PLAY, x64\stonehearth_expanded\features.user.ini gets discord=0 (the launcher's window and the hook both read it, so no
      # Discord code runs and the pipe is never opened); no fake Discord, no refusal while Discord runs; the logs are
      # checked for it (the launcher's "discord: off", no "discord presence (" line in the hook.log of a start)
      [switch] $NoDiscord)
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$Bin = "$Repo\launcher\build"; $DevCli = "$Bin\StonehearthExpanded.exe"
. "$PSScriptRoot\dev_local.ps1"; $Note = SlotNotePath   # launcher\dev_local.ini slot_note= (or SHEXP_SLOT_NOTE)
if (-not $Library) { $Library = @(DevLocal 'live_game')[0] }; if (-not $Manifest) { $Manifest = @(DevLocal 'depot_manifest')[0] }
if (-not $Library -or -not $Manifest) { throw 'no live_game= / depot_manifest= in launcher\dev_local.ini (or pass -Library / -Manifest)' }
function Norm([string] $p) { $f = [IO.Path]::GetFullPath($p).TrimEnd('\'); if ($f.EndsWith(':')) { $f += '\' }; $f }
$Work = Norm $Work; $Library = Norm $Library
$G = "$Work\Stonehearth"; $D = "$Work\download\StonehearthExpanded"; $Exe = "$D\StonehearthExpanded.exe"; $DX = "$Work\download_x\StonehearthExpanded"
# Install backs up the saves first (Documents\Stonehearth Expanded\Save backups for a player): the test's backups go to
# -Work instead (the CLI inherits this; the windows get it back after OpenWindow clears SHEXP_*)
$BackupDir = "$Work\save_backups"; $env:SHEXP_TEST_BACKUP_DIR = $BackupDir
# -FromZip (the package test): a release launcher has no dev guard and no test switches. So:
#  - SHEXP_PROTECT (honoured by every build) carries launcher\dev_local.ini's protect= folders: it refuses the live library;
#  - its save backups would go where a player's go (Documents\Stonehearth Expanded\Save backups; OneDrive-synced on this
#    PC) and NO test may write there (coordinator 2026-11-23): the CLI install runs with --no-backup and the window's
#    INSTALL finds no saves (they are moved aside for the click), so no backup is made; checked, and at the end any zip
#    of ours found there is a FAIL (and removed; the folder itself is never deleted);
#  - test 3 (another build over this one) needs a dev payload build: off.
$FromZipMode = [bool]$FromZip
if ($FromZipMode) {
    $FromZip = Norm $FromZip
    if (-not (Test-Path -LiteralPath $FromZip -PathType Leaf)) { throw "-FromZip: no such zip: $FromZip" }
    $env:SHEXP_PROTECT = ($DevProtect -join ';'); Remove-Item Env:SHEXP_TEST_BACKUP_DIR -ErrorAction SilentlyContinue
    $BackupDir = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Stonehearth Expanded\Save backups'
    $BackupParentExisted = Test-Path -LiteralPath (Split-Path $BackupDir)
    $BackupDirExisted = Test-Path -LiteralPath $BackupDir
    $BackupsBefore = @(Get-ChildItem -LiteralPath $BackupDir -File -ErrorAction SilentlyContinue | ForEach-Object Name)
    $NoEarlierBuild = $true
}
$Steps = @($Steps | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$Run = "$Work\runs\$(Get-Date -Format yyyyMMdd_HHmmss)_$($Steps -join '_')"
Assert-NotProtected @($Work)
if ((& $DevCli --version 2>&1 | Out-String).Trim() -notmatch ' dev$') { throw 'not a dev launcher build' }
function Gate([string] $p) { $r = & $DevCli --cli check $p 2>&1 | Out-String; if ($LASTEXITCODE -ne 0) { throw "the launcher's guard refuses $p ($($r.Trim()))" } }
foreach ($p in $Work, $G, $D, $DX, $Run) { Gate $p }
[void][IO.Directory]::CreateDirectory($Run)
$t0 = Get-Date; $script:fails = 0; $script:notes = @()
# never throws (a reader holding result.txt open stopped the first run: its finally never released the slot); retries 5 s
function Log([string] $m) {
    $l = '{0:HH:mm:ss} {1,5:0}s {2}' -f (Get-Date), ((Get-Date) - $t0).TotalSeconds, $m; Write-Host $l
    $b = [Text.Encoding]::UTF8.GetBytes($l + "`r`n")
    for ($i = 0; $i -lt 50; $i++) {
        try { $fs = [IO.File]::Open("$Run\result.txt", [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite); try { $fs.Write($b, 0, $b.Length) } finally { $fs.Dispose() }; return }
        catch { Start-Sleep -Milliseconds 100 }
    }
    Write-Host "(result.txt could not be written for 5 s: the line above is only on the console)"
}
function Check($ok, [string] $what) { if ([bool]$ok) { Log "PASS  $what" } else { Log "FAIL  $what"; $script:fails++ } }
function Finding([string] $what) { $script:notes += $what; Log "NOTE  $what" }
function RemoveScratch([string] $p) {
    if (-not (Test-Path -LiteralPath $p)) { return }
    Gate $p
    if (@(Get-ChildItem -LiteralPath $p -Recurse -Force -Attributes ReparsePoint -ErrorAction SilentlyContinue).Count -gt 0 -or
        ((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "refusing to delete a tree with links: $p" }
    Remove-Item -LiteralPath $p -Recurse -Force
}
function SlotText { (Get-Content -LiteralPath $Note -Raw).Trim([char]0xFEFF).Trim() }

# ---- the whole-tree hash list: every file (path, size, SHA-256) and every folder, sorted ordinal
function Tree([string] $root, [string] $out) {
    $rows = New-Object Collections.Generic.List[string]
    $n = $root.Length + 1
    foreach ($i in Get-ChildItem -LiteralPath $root -Recurse -Force) {
        $rel = $i.FullName.Substring($n)
        if ($i.PSIsContainer) { $rows.Add("$rel\`tDIR`t-") }
        else { $rows.Add("$rel`t$($i.Length)`t$((Get-FileHash -Algorithm SHA256 -LiteralPath $i.FullName).Hash)") }
    }
    $arr = $rows.ToArray(); [Array]::Sort($arr, [StringComparer]::OrdinalIgnoreCase)
    [IO.File]::WriteAllLines($out, $arr)
    Log "tree: $($arr.Count) entries -> $out"
}
# (PowerShell names are case-blind: no $a next to $A, no $d next to the script's $D)
function TreeDiff([string] $fileA, [string] $fileB) {   # lines "+ path", "- path", "~ path (size a -> b)"
    $ma = @{}; foreach ($l in [IO.File]::ReadAllLines($fileA)) { $p = $l.Split("`t"); $ma[$p[0]] = $p }
    $mb = @{}; foreach ($l in [IO.File]::ReadAllLines($fileB)) { $p = $l.Split("`t"); $mb[$p[0]] = $p }
    $out = @()
    foreach ($k in $mb.Keys) { if (-not $ma.ContainsKey($k)) { $out += "+ $k ($($mb[$k][1]))" } elseif ($ma[$k][2] -ne $mb[$k][2]) { $out += "~ $k ($($ma[$k][1]) -> $($mb[$k][1]) bytes)" } }
    foreach ($k in $ma.Keys) { if (-not $mb.ContainsKey($k)) { $out += "- $k" } }
    return @($out | Sort-Object)
}
# what the launcher or the game may leave OUTSIDE the game folder
function Outside {
    $lnk = Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'Stonehearth Expanded.lnk'
    [ordered]@{
        shortcut = if (Test-Path -LiteralPath $lnk) { $lnk } else { '' }
        temp = @(Get-ChildItem -LiteralPath $env:TEMP -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'shexp*' -or $_.Name -like 'StonehearthExpanded*' } | ForEach-Object Name) -join ', '
        dumps = @(Get-ChildItem -LiteralPath "$env:LOCALAPPDATA\CrashDumps" -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(Stonehearth|StonehearthExpanded|shexp|ShUiHost)' } | ForEach-Object Name) -join ', '
        appdata = @(Get-ChildItem -LiteralPath $env:APPDATA -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object Name) -join '|'
        localappdata = @(Get-ChildItem -LiteralPath $env:LOCALAPPDATA -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object Name) -join '|'
    }
}
function OutsideDiff($before, $after) {
    foreach ($k in 'shortcut', 'temp', 'dumps') { if ($before[$k] -ne $after[$k]) { Finding "outside the game folder, $k was '$($before[$k])', now '$($after[$k])'" } else { Log "outside: $k unchanged ('$($after[$k])')" } }
    foreach ($k in 'appdata', 'localappdata') {
        $new = @($after[$k].Split('|') | Where-Object { $_ -and $before[$k].Split('|') -notcontains $_ })
        if ($new.Count) { Finding "new folder(s) in %$k% during the run (may be other programs): $($new -join ', ')" } else { Log "outside: no new folder in %$k%" }
    }
}
function OurProcs { @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'shexp_cleanup_*' -or (("$($_.Path)" -like "$G\*" -or "$($_.Path)" -like "$D\*" -or "$($_.Path)" -like "$DX\*") -and $_.ProcessName -in 'Stonehearth', 'Stonehearth_Expanded', 'ShUiHost', 'StonehearthExpanded', 'shexp_start', 'crash_reporter') }) }
function StopOurs { OurProcs | Where-Object { $_.ProcessName -notlike 'shexp_cleanup_*' } | Stop-Process -Force -ErrorAction SilentlyContinue }
function DevCliRun([string[]] $a) { $o = & $Exe --cli @a 2>&1 | ForEach-Object { "$_" }; $c = $LASTEXITCODE; $o | ForEach-Object { Log "  launcher: $_" }; if ($c -eq 3) { throw 'GUARD (exit 3)' }; return @{ code = $c; text = ($o -join "`n") } }

# =====================================================================================================================
if ($Steps -contains 'prepare') {
    Log "== prepare: $G = Steam depot 253251 (manifest $Manifest), files from $Library (read only)"
    if (Get-Process Stonehearth -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)" -like "$G\*" }) { throw 'the clean copy is running' }
    Add-Type -Path "$PSScriptRoot\DepotManifest.cs"
    $entries = [ShexpDepot]::Read($Manifest)
    if ([ShexpDepot]::FilenamesEncrypted) { throw 'the depot manifest has encrypted file names' }
    Log "depot $([ShexpDepot]::DepotId), manifest $([ShexpDepot]::ManifestId): $(@($entries | Where-Object { -not $_.IsDir }).Count) files, $(@($entries | Where-Object IsDir).Count) folders"
    if (Test-Path -LiteralPath $G) {
        if (-not (Test-Path -LiteralPath "$Work\clean_copy.txt")) { throw "$G exists but was not made by this script (no $Work\clean_copy.txt): not deleted" }
        RemoveScratch $G; Log 'the previous clean copy was deleted'
    }
    [void][IO.Directory]::CreateDirectory($G)
    Set-Content -LiteralPath "$Work\clean_copy.txt" -Encoding utf8 -Value "made by clean_install_test.ps1 $(Get-Date -Format s) from depot manifest $([ShexpDepot]::ManifestId)"
    $sha1 = [Security.Cryptography.SHA1]::Create(); $bad = 0; $bytes = 0
    foreach ($e in $entries) {
        $dst = Join-Path $G $e.Name
        if ($e.IsDir) { [void][IO.Directory]::CreateDirectory($dst); continue }
        [void][IO.Directory]::CreateDirectory((Split-Path $dst))
        if ($e.Name -eq 'steam_appid.txt') { [IO.File]::WriteAllBytes($dst, [Text.Encoding]::ASCII.GetBytes('253250')) }   # the game rewrites the live one
        else { Copy-Item -LiteralPath (Join-Path $Library $e.Name) -Destination $dst }
        $fs = [IO.File]::OpenRead($dst); try { $h = -join ($sha1.ComputeHash($fs) | ForEach-Object { $_.ToString('X2') }) } finally { $fs.Dispose() }
        $len = (Get-Item -LiteralPath $dst).Length
        if ($len -ne [long]$e.Size -or ($e.Size -gt 0 -and $h -ne $e.Sha1)) {
            # the library's copy is not the depot's (Stonehearth Expanded is installed there, 2026-11-26): a stock copy
            # that has Steam's own SHA-1 instead - the install's own stock backups (read only) or -StockFallback
            $fixedFrom = $null
            $candidates = @("$Library\stonehearth_expanded\backup\$($e.Name)", "$Library\stonehearth_expanded\smods\original\$(Split-Path $e.Name -Leaf)") + @($StockFallback | Where-Object { $_ } | ForEach-Object { Join-Path $_ $e.Name })
            foreach ($cand in $candidates) {
                if (-not (Test-Path -LiteralPath $cand -PathType Leaf) -or (Get-Item -LiteralPath $cand).Length -ne [long]$e.Size) { continue }
                $cs = [IO.File]::OpenRead($cand); try { $ch = -join ($sha1.ComputeHash($cs) | ForEach-Object { $_.ToString('X2') }) } finally { $cs.Dispose() }
                if ($ch -eq $e.Sha1) { Copy-Item -LiteralPath $cand -Destination $dst -Force; $fixedFrom = $cand; break }
            }
            if ($fixedFrom) { Log "  $($e.Name): the library's copy is not the depot's; the stock copy from $fixedFrom (Steam's SHA-1)"; $len = (Get-Item -LiteralPath $dst).Length }
            else { $bad++; Log "FAIL  not as in the depot: $($e.Name)" }
        }
        $bytes += $len
    }
    Check ($bad -eq 0) "every depot file copied and equal to Steam's SHA-1 ($([math]::Round($bytes / 1GB, 2)) GB)"
    Copy-Item -LiteralPath "$Library\saved_games\$Save" -Destination "$G\saved_games\$Save" -Recurse
    Log "save copied: saved_games\$Save ($((Get-ChildItem -LiteralPath "$G\saved_games\$Save" -Recurse -File | Measure-Object Length -Sum).Sum) bytes)"
    Tree $G "$Work\tree_0_stock.tsv"
    Copy-Item -LiteralPath "$Work\tree_0_stock.tsv" -Destination "$Run\tree_0_stock.tsv"
}

# =====================================================================================================================
if ($Steps -contains 'download' -and $FromZipMode) {
    # the package test: the finished zip, unpacked as a player would; nothing of the dev build is used
    Log "== download: $D = the finished release zip, unpacked: $FromZip ($((Get-Item -LiteralPath $FromZip).Length) bytes, sha256 $((Get-FileHash -Algorithm SHA256 -LiteralPath $FromZip).Hash.ToLowerInvariant()))"
    RemoveScratch "$Work\download"; RemoveScratch "$Work\download_unzip"; RemoveScratch "$Work\download_x"
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($FromZip, "$Work\download_unzip")
    $top = @(Get-ChildItem -LiteralPath "$Work\download_unzip" -Force)
    Check ($top.Count -eq 1 -and $top[0].PSIsContainer) "the zip holds one folder ($(($top | ForEach-Object Name) -join ', '))"
    [void][IO.Directory]::CreateDirectory("$Work\download"); Move-Item -LiteralPath $top[0].FullName -Destination $D; RemoveScratch "$Work\download_unzip"
    $sums = "$D\SHA256SUMS.txt"; $bad = 0; $n = 0
    foreach ($l in [IO.File]::ReadAllLines($sums)) {
        if ($l -notmatch '^([0-9a-f]{64}) \*(.+)$') { continue }
        $n++; $f = Join-Path $D ($Matches[2].Replace('/', '\'))
        if (-not (Test-Path -LiteralPath $f) -or (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash.ToLowerInvariant() -ne $Matches[1]) { $bad++; Log "FAIL  not as listed: $($Matches[2])" }
    }
    $all = @(Get-ChildItem -LiteralPath $D -Recurse -File).Count
    Check ($bad -eq 0 -and $n -gt 0 -and $all -eq $n + 1) "every file as in the zip's SHA256SUMS.txt ($n listed, $all in the folder with the list itself, $bad different)"
    # (piped straight into Out-String, as for the dev build above: a GUI-subsystem exe in parentheses is not waited for)
    $v = (& $Exe --version 2>&1 | Out-String).Trim()
    Check ($v -match '^\S+ release$') "the zip's launcher is a release build ('$v')"
    Check (Test-Path -LiteralPath "$D\payload\payload.json") 'the payload is there'
} elseif ($Steps -contains 'download') {
    Log "== download: $D (the unpacked release zip)"
    RemoveScratch "$Work\download"
    [void][IO.Directory]::CreateDirectory($D)
    foreach ($f in 'StonehearthExpanded.exe', 'StonehearthExpanded.exe.config') { Copy-Item -LiteralPath "$Bin\$f" -Destination "$D\$f" }
    $o = & "$Bin\shexp_payload.exe" --out "$D\payload" --version 1.0.0-cleantest --stock-smods "$G\mods" --repo $Repo `
        --hook "$Main\hook\build\stonehearth_expanded.dll" --features "$Repo\packaging\features.player.ini" --lua "$Main\hook\lua51\build\lua-5.1.5.dll" `
        --openssl $OpenSsl --uihost "$Main\hook\build\uihost" --credits "$Main\packaging\CREDITS.html" 2>&1 | ForEach-Object { "$_" }
    Check ($LASTEXITCODE -eq 0) "payload built ($($o | Select-Object -Last 1))"
    # the release zip's root carries the licence texts too (user decision 2026-11-22)
    foreach ($n in 'THIRD_PARTY_NOTICES.txt', 'LICENSE.txt', 'CREDITS.html') { Copy-Item -LiteralPath "$D\payload\$n" -Destination "$D\$n" }
    $o | Set-Content -LiteralPath "$Run\payload_build.txt" -Encoding utf8
    Log ('repo ' + (git -C $Repo log -1 --format='%h %s' | Out-String).Trim())
    foreach ($f in "$Main\hook\build\stonehearth_expanded.dll", "$Main\hook\build\uihost\ShUiHost.exe", "$Main\hook\lua51\build\lua-5.1.5.dll", "$Repo\packaging\features.player.ini", $Exe) {
        $i = Get-Item -LiteralPath $f; Log ("  {0}  {1:yyyy-MM-dd HH:mm}  {2}" -f (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash.Substring(0, 16), $i.LastWriteTime, $f)
    }
    $files = @(Get-ChildItem -LiteralPath $D -Recurse -File)
    Log "download folder: $($files.Count) files, $([math]::Round(($files | Measure-Object Length -Sum).Sum / 1MB, 1)) MB"
    # "another build" for base_hash_same.md test 3: the same payload, but its stonehearth.smod has one more entry (a marker
    # text file), so its patched archive (and hash) differs; built from a copy of the repo's patches + mods, nothing else changes
    $RX = "$Work\repo_x"; RemoveScratch $RX; RemoveScratch "$Work\download_x"
    foreach ($sub in 'patches', 'mods', 'packaging', 'assets') { Copy-Item -LiteralPath "$Repo\$sub" -Destination "$RX\$sub" -Recurse }   # (assets: smod_add.txt names main_menu pictures)
    Copy-Item -LiteralPath "$Repo\LICENSE" -Destination "$RX\LICENSE"
    [IO.File]::WriteAllText("$RX\patches\clean_test_marker.txt", "clean_install_test.ps1: the other build`n")
    Add-Content -LiteralPath "$RX\patches\smod_add.txt" -Value "stonehearth/stonehearth_expanded/clean_test_marker.txt <= patches/clean_test_marker.txt" -Encoding ascii
    [void][IO.Directory]::CreateDirectory($DX)
    foreach ($f in 'StonehearthExpanded.exe', 'StonehearthExpanded.exe.config') { Copy-Item -LiteralPath "$Bin\$f" -Destination "$DX\$f" }
    $o = & "$Bin\shexp_payload.exe" --out "$DX\payload" --version 1.0.0-cleantest-x --stock-smods "$G\mods" --repo $RX `
        --hook "$Main\hook\build\stonehearth_expanded.dll" --features "$RX\packaging\features.player.ini" --dev-features "$Repo\hook\features.ini" `
        --lua "$Main\hook\lua51\build\lua-5.1.5.dll" --openssl $OpenSsl --uihost "$Main\hook\build\uihost" --credits "$Main\packaging\CREDITS.html" 2>&1 | ForEach-Object { "$_" }
    Check ($LASTEXITCODE -eq 0) "the other build's payload built ($($o | Select-Object -Last 1))"
}

# =====================================================================================================================
$slotSteps = @($Steps | Where-Object { $_ -in 'cli', 'gui' })
if ($slotSteps.Count -eq 0) { Log "done: $(if ($script:fails) { "FAILED ($($script:fails))" } else { 'PASS' }) - $Run"; exit $script:fails }
if (-not (Test-Path -LiteralPath "$Work\tree_0_stock.tsv") -or -not (Test-Path -LiteralPath "$D\payload\payload.json")) { throw 'run -Steps prepare,download first' }
if (Test-Path -LiteralPath "$G\stonehearth_expanded") { throw "$G\stonehearth_expanded exists: not a clean copy (run prepare again)" }
if (OurProcs) { throw 'a launcher / game from the clean copy is still running' }
Tree $G "$Run\tree_start.tsv"
$d0 = TreeDiff "$Work\tree_0_stock.tsv" "$Run\tree_start.tsv"
if ($d0.Count) { $d0 | ForEach-Object { Log "  $_" }; throw 'the clean copy is not as prepared: run -Steps prepare again' }
Log 'the clean copy equals tree_0_stock.tsv'
if (-not $FromZipMode -and (Test-Path -LiteralPath $BackupDir)) { Remove-Item -LiteralPath $BackupDir -Recurse -Force }   # this run's save backups only (-Work; never the player folder of -FromZip)
$slot = SlotText
if ($slot -ne $ExpectSlot) { throw "game_slot.md says '$slot', not '$ExpectSlot'" }
$busy = "busy (launcher session: clean-install test $($slotSteps -join ',') on $G, started $(Get-Date -Format HH:mm:ss))"
Set-Content -LiteralPath $Note -Encoding utf8 -Value $busy
Start-Sleep 1
if ((SlotText) -ne $busy) { throw 'game_slot.md changed right after the claim: stopping, note left alone' }
$fd = $null; $before = Outside
try {
    # =================================================================================================================
    if ($Steps -contains 'cli') {
        Log '== cli: install, status, uninstall from the download folder'
        # (-FromZip: --no-backup, the release launcher would write the backup into the real Documents)
        $ia = @('install', '--game', $G, '--payload', "$D\payload"); if ($FromZipMode) { $ia += '--no-backup' }
        $r = DevCliRun $ia; Check ($r.code -eq 0) "install (--cli$(if ($FromZipMode) { ' --no-backup' }))"
        $r = DevCliRun status, '--game', $G; Check ($r.code -eq 0 -and $r.text -match 'mode expanded' -and $r.text -notmatch 'wanted|Unknown|Missing') 'status: installed, every file as wanted'
        $r = DevCliRun uninstall, '--game', $G; Check ($r.code -eq 0) 'uninstall (--cli)'
        Tree $G "$Run\tree_1_after_cli.tsv"
        $cliDiff = TreeDiff "$Work\tree_0_stock.tsv" "$Run\tree_1_after_cli.tsv"; $cliDiff | ForEach-Object { Log "  $_" }
        Check ($cliDiff.Count -eq 0) "after the --cli uninstall the whole tree is byte-for-byte as before ($($cliDiff.Count) differences)"
    }

    # =================================================================================================================
    if ($Steps -contains 'gui') {
        Log '== gui: the new player''s path through the window, the game, the uninstall'
        if ($NoDiscord) {
            # (a stand-in with the fake's methods: no events; the Discord lines below then log nothing)
            $fd = New-Object psobject
            $fd | Add-Member -MemberType ScriptMethod -Name Count -Value { 0 }
            $fd | Add-Member -MemberType ScriptMethod -Name Events -Value { @() }
            $fd | Add-Member -MemberType ScriptMethod -Name Stop -Value { }
            Log "Discord-safe run (-NoDiscord): discord=0 in x64\stonehearth_expanded\features.user.ini before every window and PLAY; no fake Discord (Discord running: $([bool](Get-Process Discord* -ErrorAction SilentlyContinue)))"
        } else {
        if (Get-Process Discord* -ErrorAction SilentlyContinue) { throw 'Discord is running: the fake cannot stand in for it (the user''s real Discord is never used)' }
        $pipes = @([IO.Directory]::GetFiles('\\.\pipe\') | Where-Object { $_ -match 'discord-ipc-' })
        if ($pipes.Count) { throw "a discord-ipc pipe exists ($($pipes -join ', ')): not started" }
        Add-Type -Path "$PSScriptRoot\FakeDiscord.cs"
        $fd = New-Object ShexpFakeDiscord ('discord-ipc-0', 4)
        Log 'fake Discord on \\.\pipe\discord-ipc-0 (4 clients)'
        }
        # -NoDiscord: discord=0 in the player's features.user.ini (made, or the line added; its other lines kept)
        function DiscordOff {
            if (-not $NoDiscord) { return }
            $uf = "$G\x64\stonehearth_expanded\features.user.ini"; [void][IO.Directory]::CreateDirectory((Split-Path $uf))
            $have = if (Test-Path -LiteralPath $uf) { [IO.File]::ReadAllText($uf) } else { '' }
            if ($have -notmatch '(?m)^\s*discord\s*=\s*0\s*$') { [IO.File]::WriteAllText($uf, (($have.TrimEnd() + "`r`ndiscord=0`r`n").TrimStart())) }
        }
        # the update check (release item 33): a release launcher's window on an installed game asks GitHub's release list.
        # Tests make no real request: update_check=0 in launcher.ini before every window (dev builds ask only a stand-in anyway)
        function UpdateCheckOff {
            $li = "$G\stonehearth_expanded\launcher.ini"
            if (-not (Test-Path -LiteralPath (Split-Path $li))) { return }   # not installed: the window does not ask
            $have = if (Test-Path -LiteralPath $li) { [IO.File]::ReadAllText($li) } else { '' }
            if ($have -match '(?m)^\s*update_check\s*=\s*0\s*$') { return }
            $kept = @($have -split "`r?`n" | Where-Object { $_ -notmatch '^\s*update_check\s*=' -and $_ -ne '' })
            [IO.File]::WriteAllText($li, ((@($kept) + 'update_check=0') -join "`r`n") + "`r`n")
        }
        # -NoDiscord: the newest start's hook.log has no Discord start line (g_feat.discord off: no pipe opened)
        function CheckHookNoDiscord([string] $what) {
            if (-not $NoDiscord) { return }
            $ht = HookText
            Check ($ht -and $ht -notmatch 'discord presence \(') "${what}: Discord-safe, the hook ran no Discord code (no 'discord presence (' line in its hook.log)"
        }
        Add-Type @'
using System; using System.Runtime.InteropServices;
public static class ShexpClean {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
    // the signature of a process's default heap (PEB.ProcessHeap, PEB + 0x30 on x64; the signature at heap + 0x10):
    // 0xDDEEDDEE = the segment heap, 0xFFEEFFEE = the NT heap; -1 = unreadable
    [StructLayout(LayoutKind.Sequential)] struct PBI { public IntPtr Exit, Peb, Affinity, Prio, Pid, Parent; }
    [DllImport("ntdll.dll")] static extern int NtQueryInformationProcess(IntPtr h, int c, ref PBI p, int l, out int r);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(int a, bool i, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool ReadProcessMemory(IntPtr h, IntPtr a, byte[] b, IntPtr n, out IntPtr r);
    public static long HeapSignature(int pid) {
        IntPtr h = OpenProcess(0x0410, false, pid);   // PROCESS_QUERY_INFORMATION | PROCESS_VM_READ
        if (h == IntPtr.Zero) return -1;
        try {
            var p = new PBI(); int r; IntPtr n; var b = new byte[8];
            if (NtQueryInformationProcess(h, 0, ref p, Marshal.SizeOf(typeof(PBI)), out r) != 0) return -1;
            if (!ReadProcessMemory(h, p.Peb + 0x30, b, (IntPtr)8, out n)) return -1;
            var heap = (IntPtr)BitConverter.ToInt64(b, 0);
            if (!ReadProcessMemory(h, heap + 0x10, b, (IntPtr)4, out n)) return -1;
            return BitConverter.ToUInt32(b, 0);
        } finally { CloseHandle(h); }
    }
}
'@
        $LogF = "$G\stonehearth_expanded\launcher.log"
        # read while the launcher writes it (shared; a sharing violation retried: rerun 4 hit one during the uninstall)
        $script:lastLogText = ''
        function LogText {
            if (-not (Test-Path -LiteralPath $LogF)) { return '' }
            for ($i = 0; $i -lt 5; $i++) {
                try {
                    $s = New-Object IO.FileStream($LogF, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
                    try { $script:lastLogText = (New-Object IO.StreamReader($s)).ReadToEnd(); return $script:lastLogText } finally { $s.Dispose() }
                } catch [IO.IOException] { Start-Sleep -Milliseconds 200 } catch [UnauthorizedAccessException] { Start-Sleep -Milliseconds 200 }
            }
            return $script:lastLogText
        }
        function WaitLog([int] $from, [string] $re, [int] $sec) {
            $t = (Get-Date).AddSeconds($sec)
            while ((Get-Date) -lt $t) { $s = LogText; if ($s.Length -gt $from) { $m = [regex]::Match($s.Substring($from), $re); if ($m.Success) { return $m.Value } }; Start-Sleep -Milliseconds 300 }
            return $null
        }
        function OpenWindow([string] $winExe, [string] $arguments) {
            $psi = New-Object Diagnostics.ProcessStartInfo $winExe
            $psi.UseShellExecute = $false; $psi.WorkingDirectory = (Split-Path $winExe); $psi.Arguments = $arguments
            foreach ($k in @($psi.EnvironmentVariables.Keys)) { if ($k -like 'SHEXP_*' -or $k -like 'SHEXP_*') { $psi.EnvironmentVariables.Remove($k) } }
            if ($FromZipMode) { $psi.EnvironmentVariables['SHEXP_PROTECT'] = $env:SHEXP_PROTECT }   # release build: the live library refused
            else { $psi.EnvironmentVariables['SHEXP_TEST_BACKUP_DIR'] = $BackupDir }   # the one test switch: save backups stay in -Work
            DiscordOff
            UpdateCheckOff
            $from = (LogText).Length; $script:WinFrom = $from
            $p = [Diagnostics.Process]::Start($psi)
            $t = (Get-Date).AddSeconds(20)
            while ((Get-Date) -lt $t -and $p.MainWindowHandle -eq [IntPtr]::Zero -and -not $p.HasExited) { Start-Sleep -Milliseconds 200; $p.Refresh() }
            Start-Sleep -Milliseconds 1500
            if ($NoDiscord) {   # the window read discord=0 before its Discord card could start (the log line comes before the card would)
                if (Test-Path -LiteralPath "$G\stonehearth_expanded") {
                    $dl = WaitLog $from 'discord: (off|connected|[^\r\n]*pipe)[^\r\n]*' 3
                    Check ($dl -match 'discord: off \(discord=0 in features\.user\.ini\)') "the window's Discord card is off (Discord-safe run: '$dl')"
                } else { $script:discordPreInstall = $true; Log '  (the window before the install logs to memory: its Discord line is checked once INSTALL wrote launcher.log)' }
            }
            # a game this test had to stop (StopOurs) leaves the hook's session marker "running": the next window start
            # offers a bug report ("The last game ended unexpectedly"); said, then OK
            $lr = WaitLog $from 'window message: The last game ended unexpectedly[^\r\n]*' 3
            if ($lr) { Finding "the window opened with the last-run offer (a game this test stopped): $lr"; Press $p 'Message' 'OK'; Start-Sleep 1 }
            return $p
        }
        # click at layout coordinates (MainForm's LW x LH units, from its "window rects" lines): scaled by the window's
        # real client width
        function Click($p, [double] $x, [double] $y, [string] $what) {
            $h = $p.MainWindowHandle; $r = New-Object ShexpClean+RECT; [void][ShexpClean]::GetClientRect($h, [ref]$r)
            $s = $r.R / $script:LayoutW; $px = [int]($x * $s); $py = [int]($y * $s); $l = [IntPtr](($py -shl 16) -bor ($px -band 0xFFFF))
            [void][ShexpClean]::PostMessage($h, 0x0200, [IntPtr]::Zero, $l); [void][ShexpClean]::PostMessage($h, 0x0201, [IntPtr]1, $l)
            Start-Sleep -Milliseconds 250
            [void][ShexpClean]::PostMessage($h, 0x0202, [IntPtr]::Zero, $l)
            Log "  clicked $what"
        }
        # every button by its label (as gui_test.ps1): the launcher logs each button's centre ("window rects: <page>
        # (<LW>x<LH>): Label@x,y | ...", "X" = the window's close) whenever a page's buttons change, in every build; the last
        # such line of this window with the label. $file: another log (the uninstall's own, once launcher.log is gone)
        $script:LayoutW = 704.0; $script:WinFrom = 0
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
            if ($xy) { Click $p $xy[0] $xy[1] "$btn ($pg)" } else { Log "  no button '$btn' on the $pg page in launcher.log (window rects)" }
        }
        # the game's DevTools (1338; ShUiHost 1339), only when the listening process runs from the clean copy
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
            } catch { return $null }
            finally { try { $ws.CloseAsync('NormalClosure', 'done', [Threading.CancellationToken]::None).Wait(1000) | Out-Null } catch { }; $ws.Dispose() }
        }
        function WaitJS([string] $expr, [int] $sec, [string] $what) {
            $t = (Get-Date).AddSeconds($sec)
            while ((Get-Date) -lt $t) { $v = JS $expr; if ($v) { return $v }; if (-not (Get-Process Stonehearth -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)" -like "$G\*" })) { Log "the game exited while waiting for: $what"; return $null }; Start-Sleep 2 }
            Log "timed out ($sec s) waiting for: $what"; return $null
        }
        # every visible dialog's text (Stonehearth's confirm view, our pop-up box, the mod-match window)
        $Dialogs = '(function(){ var o=[]; $("#confirmView:visible, #shexpLauncherWarning:visible, #loadMatchModsView:visible, .ui-dialog:visible").each(function(){ o.push(($(this).attr("id")||this.className)+": "+$(this).text().replace(/\s+/g," ").trim().substring(0,400)); }); return o.join(" || "); })()'
        function Discord([int] $from) { @($fd.Events() | Select-Object -Skip $from) }

        # ---- 1. the downloaded folder's window: INSTALL
        $p = OpenWindow $Exe ('--game ' + '"' + $G + '"')
        Check ($p.MainWindowHandle -ne [IntPtr]::Zero -and -not $p.HasExited) "the download folder's window opened (pid $($p.Id))"
        $shown = WaitLog 0 'window shows: Main: [^\r\n]*' 10
        Check ($shown -match 'INSTALL \[yellow\]') "before the install the window offers the yellow INSTALL ($shown)"
        $nSaves = @(Get-ChildItem -LiteralPath "$G\saved_games" -Recurse -File -ErrorAction SilentlyContinue).Count
        $autoBefore = @(Get-ChildItem -LiteralPath $BackupDir -Filter 'auto_*.zip' -ErrorAction SilentlyContinue | ForEach-Object Name)
        # -FromZip: the release launcher would back the saves up into the real Documents (OneDrive on this PC; coordinator
        # 2026-11-23: no test writes there): the clean copy's saves are moved aside for the INSTALL click, so there is nothing
        # to back up, and put back right after (the backup itself is tested with the dev build and its test folder)
        $aside = "$Work\saves_aside"
        if ($FromZipMode) {
            RemoveScratch $aside; [void][IO.Directory]::CreateDirectory($aside)
            foreach ($s in @(Get-ChildItem -LiteralPath "$G\saved_games" -Force -ErrorAction SilentlyContinue)) { Move-Item -LiteralPath $s.FullName -Destination $aside }
            Log "  -FromZip: $nSaves save file(s) moved aside for INSTALL (no backup into Documents)"
        }
        $exeBefore = (Get-FileHash -Algorithm SHA256 -LiteralPath "$G\x64\Stonehearth.exe").Hash
        Press $p 'Main' 'INSTALL'
        $m = WaitLog 0 'window message: (Installed|Stopped|Error|Refused|Save backup failed|Save backup cancelled)[^\r\n]*' 900
        Log "  -> $m"
        Check ($m -like 'window message: Installed*') 'INSTALL: the "Installed" message'
        if ($FromZipMode) {
            foreach ($s in @(Get-ChildItem -LiteralPath $aside -Force)) { Move-Item -LiteralPath $s.FullName -Destination "$G\saved_games" }
            RemoveScratch $aside
            $newInDocs = @(Get-ChildItem -LiteralPath $BackupDir -File -ErrorAction SilentlyContinue | Where-Object { $BackupsBefore -notcontains $_.Name })
            Check ($m -notmatch 'backed up' -and $newInDocs.Count -eq 0) "INSTALL with no saves made no backup: nothing new in Documents ($nSaves save file(s) back in saved_games: $(@(Get-ChildItem -LiteralPath "$G\saved_games" -Recurse -File).Count))"
            Check ($m -match 'No save backup: there are no saves yet') 'the Installed message says why there is no backup (no saves yet)'
        } else {
        $autos = @(Get-ChildItem -LiteralPath $BackupDir -Filter 'auto_*.zip' -ErrorAction SilentlyContinue | Sort-Object Name)
        $zn = -1; if ($autos.Count) { Add-Type -AssemblyName System.IO.Compression.FileSystem; $zz = [IO.Compression.ZipFile]::OpenRead($autos[-1].FullName); $zn = $zz.Entries.Count; $zz.Dispose() }
        Check ($m -match 'Your saves were backed up to: ' -and $autos.Count -ge 1 -and $autoBefore -notcontains $autos[-1].Name -and $zn -eq $nSaves) "INSTALL backed up the saves first: $(if ($autos.Count) { $autos[-1].Name }), $zn of $nSaves save files, named in the message"
        # user 2026-11-23: the FULL path of the zip it wrote (wrapped in the window, whole in the log), and Open backups folder
        $pathInMsg = [regex]::Match([string]$m, 'backed up to: / ([A-Za-z]:\\[^/]*?\.zip) / ').Groups[1].Value
        Check ($pathInMsg -and $autos.Count -ge 1 -and $pathInMsg -eq $autos[-1].FullName -and (Test-Path -LiteralPath $pathInMsg -PathType Leaf)) "the Installed message shows the backup's full path, and it exists ('$pathInMsg')"
        $shownI = WaitLog 0 'window shows: Message: [^\r\n]*Create desktop shortcut[^\r\n]*' 5
        Check ($shownI -match 'Open backups folder') "the Installed message offers Open backups folder ($shownI)"
        }
        Log "  the message: $((LogText) -split "`r?`n" | Where-Object { $_ -match 'window message: Installed' } | Select-Object -Last 1)"
        $from = (LogText).Length
        if ($Shortcut) { Press $p 'Message' 'Create desktop shortcut' } else { Press $p 'Message' 'OK' }
        # then, once per install, the question about Steam's Play button (user 2026-11-23: opt-in). The test ALWAYS answers
        # "Not now": this window reads the REAL Steam settings (read only); "Set it for me" is tested on fixtures only
        # (offline_test, gui_test). No question when Steam has no Stonehearth settings or it is already set.
        $q = WaitLog $from "window message: Steam's Play button: Open this launcher every time you press Play in Steam[^\r\n]*" 5
        if ($q) {
            Check ($q -match 'Set it for me' -and $q -match 'Remove puts it back') "after INSTALL, once: the question about Steam's Play button (opt-in, says how to undo it)"
            Press $p 'Message' 'Not now'
        } else { Log "  no question about Steam's Play button (Steam has no Stonehearth settings here, or it is already set)" }
        Check (WaitLog $from 'window page: Main' 10) 'back on the main page'
        # beta 3 L12 (beta 2: the install path stayed on the main page, Settings looked disabled) and L7 ("Status: ...")
        $shownAfter = WaitLog $from 'window shows: Main: [^\r\n]*' 10
        Check ($shownAfter -match 'Main: Status: Ready to play' -and $shownAfter -notmatch [regex]::Escape($G) -and $shownAfter -match '\| Settings \|') "after INSTALL: `"Status: Ready to play`", no install path, Settings can be pressed ($shownAfter)"
        $lnk = Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'Stonehearth Expanded.lnk'
        if ($Shortcut) {
            Start-Sleep 1
            $ok = $false; if (Test-Path -LiteralPath $lnk) { $sc = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk); Log "  shortcut: target $($sc.TargetPath), folder $($sc.WorkingDirectory), icon $($sc.IconLocation)"; $ok = $sc.TargetPath -eq "$G\stonehearth_expanded\StonehearthExpanded.exe" }
            Check $ok 'the desktop shortcut points at the installed launcher'
            # user, beta 2: the shortcut shows Stonehearth Expanded's own icon (the launcher's), not the game's
            Check ($ok -and $sc.IconLocation -eq "$G\stonehearth_expanded\StonehearthExpanded.exe,0") "the desktop shortcut shows our icon (the launcher's: $(if ($ok) { $sc.IconLocation }))"
        }

        # the test drives the game's UI through DevTools (port 1338). Player installs keep ShUiHost's DevTools off (pre-beta
        # review item 7); the one switch that opens it, as support would ask a tester: ui_devtools=1 in features.user.ini
        # (x64\stonehearth_expanded is ours: the uninstall removes it with everything else)
        [IO.File]::WriteAllText("$G\x64\stonehearth_expanded\features.user.ini", "# clean_install_test.ps1: the test drives the UI through DevTools`r`nui_devtools=1`r`n")
        DiscordOff   # (-NoDiscord: discord=0 again, the line above replaced the file)
        Log "  features.user.ini: ui_devtools=1 (the test needs DevTools)$(if ($NoDiscord) { ', discord=0 (Discord-safe run)' } else { '; nothing else changed' })"
        if ($script:discordPreInstall) {   # the window before the install: its early log lines went into launcher.log with INSTALL
            Check ((LogText) -match 'discord: off \(discord=0 in features\.user\.ini\)' -and (LogText) -notmatch 'discord: connected') "the window before the install had its Discord card off too (Discord-safe run; its log, written at INSTALL)"
            $script:discordPreInstall = $false
        }

        # user 2026-11-23: x64\Stonehearth.exe stays byte for byte stock; the lower-memory edit is the copy
        # x64\Stonehearth_Expanded.exe, made when the segment heap applies (Windows 10 2004+, Smart App Control off or in
        # evaluation: the launcher's default "Auto")
        Check ((Get-FileHash -Algorithm SHA256 -LiteralPath "$G\x64\Stonehearth.exe").Hash -eq $exeBefore) 'after INSTALL x64\Stonehearth.exe is byte for byte as before (stock)'
        $sacState = try { [int](Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -Name VerifiedAndReputablePolicyState -ErrorAction Stop).VerifiedAndReputablePolicyState } catch { -1 }
        $script:CopyExpected = [Environment]::OSVersion.Version.Build -ge 19041 -and $sacState -in 0, 2, -1
        $ExeCopy = "$G\x64\Stonehearth_Expanded.exe"
        if ($CopyExpected) { Check (Test-Path -LiteralPath $ExeCopy) 'INSTALL made the lower-memory copy x64\Stonehearth_Expanded.exe' }
        else { Log "  no lower-memory copy expected here (Windows build $([Environment]::OSVersion.Version.Build), Smart App Control state $sacState)" }

        # ---- game helpers (DevTools of the clean copy's game only)
        # the game: the original x64\Stonehearth.exe or the lower-memory copy PLAY starts
        function GameProc { @(Get-Process Stonehearth, Stonehearth_Expanded -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)" -like "$G\*" }) }
        function Saves { @(Get-ChildItem -LiteralPath "$G\saved_games" -Directory -ErrorAction SilentlyContinue | ForEach-Object Name) }
        function ReadShared([string] $f) {
            if (-not (Test-Path -LiteralPath $f)) { return '' }
            $s = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try { (New-Object IO.StreamReader($s)).ReadToEnd() } finally { $s.Dispose() }
        }
        function HookText {   # this start's hook.log (the newest run folder)
            $runDir = Get-ChildItem -LiteralPath "$G\stonehearth_expanded\logs" -Directory -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1
            if (-not $runDir) { return '' }; ReadShared "$($runDir.FullName)\hook.log"
        }
        $TitleJS = '(function(){ var t = $("#titlescreen"); return t.length > 0 && t.is(":visible"); })()'
        # the window's PLAY or Play without Expanded -> the game's title screen
        function StartFromWindow($p, [bool] $vanilla, [string] $what) {
            $from = (LogText).Length; $t = Get-Date
            if ($vanilla) { Press $p 'Main' 'Play without Expanded' } else { Press $p 'Main' 'PLAY' }
            $m = WaitLog $from 'start: (Ready|Failed|Exited|Guard)[^\r\n]*' $StartSeconds
            Log "  -> $m ($([int]((Get-Date) - $t).TotalSeconds) s after the press)"
            Check ($m -like 'start: Ready*') "${what}: the launcher reached Ready"
            (LogText).Substring($from) -split "`r?`n" | Where-Object { $_ -match 'window status|window message|start: ' } | ForEach-Object { Log "  launcher.log: $($_.Substring([Math]::Min(25, $_.Length)))" }
            Check ($p.WaitForExit(15000)) "${what}: the window closed itself"
            Check (WaitJS $TitleJS 300 'the title screen') "${what}: the title screen is up"
            # which exe runs, and its heap: PLAY = the copy with the segment heap; Play without Expanded = the stock original
            $gp = @(GameProc) | Select-Object -First 1
            $img = if ($gp) { "$($gp.Path)" } else { '' }
            $sig = if ($gp) { [ShexpClean]::HeapSignature($gp.Id) } else { -1 }
            Log ("  game process: {0} (pid {1}), default heap signature 0x{2:X8}" -f $img, $(if ($gp) { $gp.Id } else { '-' }), $sig)
            # (Windows PowerShell 5.1 reads the literal 0xDDEEDDEE as the Int32 -571548178, never equal to the long the reader
            #  returns: the package test of build 3 failed this check on a copy whose heap WAS 0xDDEEDDEE; so the values as Int64)
            $segSig = [Convert]::ToInt64('DDEEDDEE', 16); $ntSig = [Convert]::ToInt64('FFEEFFEE', 16)
            if ($vanilla) { Check ($img -eq "$G\x64\Stonehearth.exe" -and $sig -eq $ntSig) "${what}: the stock x64\Stonehearth.exe runs, with the NT heap" }
            elseif ($CopyExpected) { Check ($img -eq "$G\x64\Stonehearth_Expanded.exe" -and $sig -eq $segSig) "${what}: the lower-memory copy x64\Stonehearth_Expanded.exe runs, with the segment heap" }
            else { Check ($img -eq "$G\x64\Stonehearth.exe") "${what}: x64\Stonehearth.exe runs (no lower-memory copy here)" }
            Start-Sleep 5
            $dl = JS $Dialogs; Log "  dialogs on the title screen: '$dl'"
            if ($dl -and -not ($vanilla -and $dl -match 'needs its launcher')) { Finding "${what}: the title screen shows a dialog: $dl" }
        }
        # title screen: Load Game -> the save $key -> Load. Returns 'game' (in game, no window), 'window' (the Different Mods
        # window is up, its text in $script:modsText; left open), 'window,game' ($continue: answered Continue anyway), or a failure
        function LoadSave([string] $key, [bool] $continue, [string] $what) {
            if ((JS '$("#saveView").is(":visible")') -ne $true) { [void](JS '$("#loadGameButton").closest("a")[0].click(); true') }
            $n = WaitJS '$("#saveView").is(":visible") && $("#saveView [key]").length' 30 'the Load Game list'
            if (-not $n) { Log "  ${what}: no Load Game list"; return 'no list' }
            $sel = JS ('(function(){ var s = $("#saveView [key=''' + $key + ''']").first(); if (!s.length) return "no slot"; var a = s.is("a") ? s : s.closest("a"); (a.length ? a[0] : s[0]).click(); return "ok"; })()')
            Start-Sleep 1
            $isSel = JS ('$("#saveView [key=''' + $key + ''']").first().hasClass("selected")')
            Log "  ${what}: Load Game list ($n saves), save $key selected: $sel / $isSel"
            if ($sel -ne 'ok') { return 'no slot' }
            [void](JS '$("#saveView #loadSaveButton").closest("a")[0].click(); true')
            $t = Get-Date; $saw = $false
            while (((Get-Date) - $t).TotalSeconds -lt $StartSeconds) {
                $st = JS '$("#loadMatchModsView").is(":visible") ? "window" : ((window.App && App.gameView && $("#titlescreen").length == 0) ? "game" : "")'
                if ($st -eq 'game') { Log "  ${what}: in game $([int]((Get-Date) - $t).TotalSeconds) s after Load"; if ($saw) { return 'window,game' } else { return 'game' } }
                if ($st -eq 'window' -and -not $saw) {
                    Start-Sleep 3   # the lists fill once the hook has answered
                    $script:modsText = [string](JS '$("#loadMatchModsView").text().replace(/\s+/g," ").trim().substring(0,3000)')
                    Log "  ${what}: Different Mods window: $($script:modsText.Substring(0, [Math]::Min(700, $script:modsText.Length)))"
                    if (-not $continue) { return 'window' }
                    $saw = $true; [void](JS '$("#continueAnyway").closest("a")[0].click(); true'); Log '  clicked Continue anyway'
                }
                if (-not (GameProc)) { Log "  ${what}: the game exited while loading"; return 'exited' }
                Start-Sleep 2
            }
            return 'timeout'
        }
        function CloseModsWindow {
            [void](JS '(function(){ var c = $("#loadMatchModsView .closeButton").first(); if (c.length) c[0].click(); return true; })()'); Start-Sleep 2
            if ((JS '$("#loadMatchModsView").is(":visible")') -eq $true) {
                [void](JS '(function(){ var el = $("#loadMatchModsView").closest(".ember-view")[0]; if (el && Ember.View.views[el.id]) Ember.View.views[el.id].destroy(); return true; })()'); Start-Sleep 2
            }
            return ((JS '$("#loadMatchModsView").is(":visible")') -ne $true)
        }
        # the "Modified" list of the window's text
        # the "All Good Here" list (mods the same as in the save)
        function AllGoodList([string] $t) { $m = [regex]::Match($t, 'changed since the save\.(.*?)(Missing These|Modified These|New These|Version These|Disabled These|These mods were|These mods are|These mods have|Continue Anyway|Apply|$)', 'IgnoreCase'); if ($m.Success) { $m.Groups[1].Value.Trim() } else { '' } }
        # the "New" list (mods loaded now that the save does not have)
        function NewList([string] $t) { $m = [regex]::Match($t, 'were not in the save\.(.*?)(All Good Here|Missing These|Modified These|Version These|Disabled These|These mods were|These mods are|These mods have|Continue Anyway|Apply|$)', 'IgnoreCase'); if ($m.Success) { $m.Groups[1].Value.Trim() } else { '' } }
        function ModifiedList([string] $t) { $m = [regex]::Match($t, 'modified since the save\.(.*?)(New These|Version These|Disabled These|These mods were|These mods are|Continue Anyway|Apply|$)', 'IgnoreCase'); if ($m.Success) { $m.Groups[1].Value.Trim() } else { '' } }
        # in game: the save menu's new save (as a player saves); the new save's key once its files are complete
        function MakeSave([string] $what) {
            $before = Saves
            [void](JS 'App.stonehearthClient.showSaveMenu(); true')
            if (-not (WaitJS '$("#saveView").is(":visible") && $("#createSaveButton").length > 0' 20 'the save view')) { Check $false "${what}: the save view"; return $null }
            [void](JS '$("#createSaveButton").closest("a")[0].click(); true')
            $t = (Get-Date).AddSeconds(180); $new = $null; $last = -1; $stable = 0
            while ((Get-Date) -lt $t) {
                Start-Sleep 2
                if (-not $new) { $new = @(Saves | Where-Object { $before -notcontains $_ }) | Select-Object -First 1; continue }
                $size = (Get-ChildItem -LiteralPath "$G\saved_games\$new" -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
                if ($size -eq $last -and (Test-Path -LiteralPath "$G\saved_games\$new\metadata.json")) { if (++$stable -ge 3) { break } } else { $stable = 0; $last = $size }
            }
            Check ($new -and $stable -ge 3) "${what}: a new save $new ($last bytes)"
            [void](JS '(function(){ var c = $("#saveView .closeButton").first(); if (c.length) c[0].click(); return true; })()'); Start-Sleep 2
            return $new
        }
        # in game: Esc menu -> Exit Game -> Yes; the game must end by itself
        $YesJS = '(function(){ var all = $("#confirmView button"); var b = all.filter("#yesButton"); if (!b.length) b = all.filter(function(){ return $(this).text().trim() === "Yes"; }); b = b.first(); if (!b.length) return "none of: " + all.map(function(){ return $(this).text().trim() + "#" + (this.id||""); }).get().join(","); var a = b.closest("a"); if (a.length) a[0].click(); else b[0].click(); return "Yes (" + (b[0].id||"no id") + ")"; })()'
        function ExitGame([string] $what) {
            [void](JS 'App.gameView.addView(App.StonehearthEscMenuView); true'); Start-Sleep 2
            Log "  Esc menu: '$(JS '$("#escMenu").is(":visible") ? $("#escMenu button").map(function(){ return $(this).text().trim(); }).get().join(" | ") : ""')'"
            [void](JS '$("#escMenu a").last()[0].click(); true'); Start-Sleep 3
            $cf = JS $Dialogs; Log "  after Exit Game: '$cf'"
            if ($cf) { Log "  confirm: clicked $(JS $YesJS)" }
            $quit = $true; foreach ($x in GameProc) { if (-not $x.WaitForExit(90000)) { $quit = $false } }
            Check $quit "${what}: the game exited through Esc -> Exit Game -> Yes"
            if (-not $quit) { StopOurs; Start-Sleep 2 }
            Start-Sleep 3
        }

        # the Steam Workshop item (packaging\workshop\stonehearth_expanded: only the pop-up) as a LOCAL mod for the game parts,
        # as a player who subscribed to it: A under Play without Expanded, nothing under PLAY, B without the hook (removed after)
        $WS = "$G\mods\stonehearth_expanded"; RemoveScratch $WS
        Copy-Item -LiteralPath "$Repo\packaging\workshop\stonehearth_expanded" -Destination $WS -Recurse
        Log "  the Workshop item as a local mod: $WS ($(@(Get-ChildItem -LiteralPath $WS -Recurse -File).Count) files)"
        function WaitPopup([string] $re, [int] $sec) { $tw = (Get-Date).AddSeconds($sec); while ((Get-Date) -lt $tw) { $d = JS $Dialogs; if ($d -match $re) { return $d }; Start-Sleep 1 }; return (JS $Dialogs) }
        $ContinueJS = '(function(){ var b = $("#confirmView button").filter(function(){ return $(this).text().trim() === "Continue"; }).first(); if (!b.length) return "none"; var a = b.closest("a"); if (a.length) a[0].click(); else b[0].click(); return "ok"; })()'
        function LinkCount { JS '$("#shexpLauncherLink").length' }
        # the Workshop copy's menu button (case A, user 2026-11-28): 'count|text|the row before it|small links'
        function GetButton { JS '$("#shexpGetButton").length + "|" + $("#shexpGetButton").text() + "|" + $("#shexpGetDiv").prev().attr("id") + "|" + $("#shexpLauncherLink").length' }
        # pop-up A's buttons, 'a|b|c': only the dialog that holds pop-up A's text. Every game dialog is a #confirmView: on a PC
        # that also subscribes the real Workshop item (the test's copy above is a second stonehearth_expanded), the game's
        # "Module Conflicts Detected!" dialog is open too, and its "Yes, proceed." was read as pop-up A's (2026-12-14). [id=...],
        # not #confirmView: jQuery 2.1.4 (the game's) gives only the FIRST element of an id selector, :visible or not
        $PopupButtonsJS = '$("[id=confirmView]:visible").filter(function(){ return /needs its launcher/.test($(this).text()); }).find("button:visible").map(function(){ return $(this).text().trim(); }).get().join("|")'
        # the menu link's place: on screen, and no other visible text / control under or over it (coordinator 2026-11-22: it
        # was drawn over ACE's "Support ACE!" line). 'free <l,t,r,b> of <w>x<h> in <parent>' or what is wrong.
        $LinkPlaceJS = @'
(function(){
  var a = document.getElementById('__ID__'); if (!a) return 'no link';
  var r = a.getBoundingClientRect(), vw = window.innerWidth, vh = window.innerHeight;
  var box = [r.left, r.top, r.right, r.bottom].map(Math.round).join(',');
  if (!(r.width > 0 && r.height > 0)) return 'not visible (' + box + ')';
  if (r.left < 0 || r.top < 0 || r.right > vw || r.bottom > vh) return 'off screen (' + box + ' of ' + vw + 'x' + vh + ')';
  var bad = [], all = document.querySelectorAll('body *');
  for (var i = 0; i < all.length; i++) {
    var e = all[i];
    if (e === a || a.contains(e) || e.contains(a)) continue;
    var own = '';
    for (var k = 0; k < e.childNodes.length; k++) { if (e.childNodes[k].nodeType === 3) own += e.childNodes[k].nodeValue; }
    var isCtl = /^(BUTTON|A|INPUT|IMG)$/.test(e.tagName);
    if (!own.trim() && !isCtl) continue;
    var q = e.getBoundingClientRect();
    if (!(q.width > 0 && q.height > 0)) continue;
    var st = window.getComputedStyle(e);
    if (st.visibility === 'hidden' || st.display === 'none' || st.opacity === '0') continue;
    if (q.right <= r.left || q.left >= r.right || q.bottom <= r.top || q.top >= r.bottom) continue;
    bad.push(e.tagName + (e.id ? '#' + e.id : '') + ' "' + (own.trim() || e.textContent.trim()).substring(0, 40) + '"');
  }
  var p = a.parentNode;
  return (bad.length ? 'OVERLAPS ' + bad.slice(0, 5).join('; ') + ' at ' : 'free ') + box + ' of ' + vw + 'x' + vh + ' in ' + (p && p.id ? '#' + p.id : (p ? p.tagName : '?'));
})()
'@
        # a screenshot -> $Run\<name>.png. Modern (Chromium 156): DevTools Page.captureScreenshot. Classic (the stock Chrome
        # 54 libcef): NEVER through DevTools - rerun 4: Page.captureScreenshot crashed the stock libcef.dll (0xC0000005 at
        # +0x37A9B4C) -, the game window's client area copied from the screen instead
        function Shot([string] $name) {
            $eng = JS '(function(){ try { return navigator.userAgent.match(/Chrome\/(\d+)/)[1]; } catch (e) { return "?"; } })()'
            if (-not ($eng -match '^\d+$' -and [int]$eng -ge 100)) { return (WindowShot $name) }
            $page = Get-Page; if (-not $page) { return 'no DevTools page' }
            $ws = New-Object System.Net.WebSockets.ClientWebSocket
            try {
                if (-not $ws.ConnectAsync([Uri]$page.webSocketDebuggerUrl, [Threading.CancellationToken]::None).Wait(5000)) { return 'no connection' }
                $bytes = [Text.Encoding]::UTF8.GetBytes('{"id":2,"method":"Page.captureScreenshot","params":{"format":"png"}}')
                $ws.SendAsync((New-Object ArraySegment[byte] (, $bytes)), 'Text', $true, [Threading.CancellationToken]::None).Wait()
                $buf = New-Object byte[] 1048576; $ms = New-Object IO.MemoryStream; $end = (Get-Date).AddSeconds(20); $pending = $null
                while ((Get-Date) -lt $end) {
                    if (-not $pending) { $pending = $ws.ReceiveAsync((New-Object ArraySegment[byte] (, $buf)), [Threading.CancellationToken]::None) }
                    if (-not $pending.Wait(500)) { continue }
                    $rr = $pending.Result; $pending = $null; $ms.Write($buf, 0, $rr.Count)
                    if (-not $rr.EndOfMessage) { continue }
                    $text = [Text.Encoding]::UTF8.GetString($ms.ToArray()); $ms = New-Object IO.MemoryStream
                    if ($text -notmatch '"id":2[,}]') { continue }
                    $m = [regex]::Match($text, '"data":"([A-Za-z0-9+/=]+)"'); if (-not $m.Success) { return 'no image in the answer' }
                    $f = "$Run\$name.png"; [IO.File]::WriteAllBytes($f, [Convert]::FromBase64String($m.Groups[1].Value)); return $f
                }
                return 'no answer'
            } catch { return "failed: $($_.Exception.Message)" } finally { $ws.Dispose() }
        }
        function WindowShot([string] $name) {
            try {
                Add-Type -AssemblyName System.Drawing
                $gp = @(GameProc | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero }) | Select-Object -First 1
                if (-not $gp) { return 'no game window' }
                $h = $gp.MainWindowHandle; $r = New-Object ShexpClean+RECT; [void][ShexpClean]::GetClientRect($h, [ref]$r)
                $pt = New-Object ShexpClean+POINT; [void][ShexpClean]::ClientToScreen($h, [ref]$pt)
                if ($r.R -le 0 -or $r.B -le 0) { return 'the game window has no size' }
                $bmp = New-Object Drawing.Bitmap($r.R, $r.B)
                $gr = [Drawing.Graphics]::FromImage($bmp); $gr.CopyFromScreen($pt.X, $pt.Y, 0, 0, $bmp.Size); $gr.Dispose()
                $f = "$Run\$name.png"; $bmp.Save($f, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
                return "$f (the game window from the screen; anything on top of it shows too)"
            } catch { return "failed: $($_.Exception.Message)" }
        }
        function LinkPlace([string] $what, [string] $shot, [string] $id = 'shexpLauncherLink') {
            $pl = JS ($LinkPlaceJS.Replace('__ID__', $id))
            Check ($pl -like 'free *') "${what}: the menu $(if ($id -eq 'shexpLauncherLink') { 'link' } else { 'button' }) has its own spot ($pl)"
            Log "  screenshot: $(Shot $shot)"
        }

        # Windows' crash record of the clean copy's game since $since (Application log, Event 1000)
        function LastCrash([datetime] $since) {
            $ev = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000; StartTime = $since } -ErrorAction SilentlyContinue | Where-Object { $_.Message -match 'Stonehearth(_Expanded)?\.exe' -and $_.Message -match [regex]::Escape("$G\x64") } | Select-Object -First 1
            if (-not $ev) { return 'no Windows crash record' }
            (($ev.Message -split "`r?`n" | Where-Object { $_ -match 'Faulting module name|Exception code|Fault offset' }) | ForEach-Object { $_.Trim() }) -join ', '
        }
        # ---- 1b. controls for the Play without Expanded crash (-VanillaControls): is it the stock game, or something of ours that a
        #          Play without Expanded start still has (the Workshop pop-up folder as a local mod, stonehearth_expanded_* keys in user_settings.json)?
        #          Each: the installed window -> Play without Expanded -> the old save -> Continue anyway -> in game 10 s -> Exit Game.
        #          Measurements only: crashes are counted per variant and noted, never FAILs (the step after them checks as before).
        $Ctl = [ordered]@{}
        if ($VanillaControls) {
            Press $p 'Main' 'X'; [void]$p.WaitForExit(10000)
            function ScrubUserSettings {   # stonehearth_expanded_* top-level keys out of user_settings.json (the game's file; none expected before an Expanded start)
                $us = "$G\user_settings.json"
                if (-not (Test-Path -LiteralPath $us)) { return 'no user_settings.json yet' }
                $raw = [IO.File]::ReadAllText($us); if ($raw -notmatch '"stonehearth_expanded_') { return 'no stonehearth_expanded_* keys' }
                $j = $raw | ConvertFrom-Json; $keys = @($j.PSObject.Properties | Where-Object { $_.Name -like 'stonehearth_expanded_*' } | ForEach-Object Name)
                foreach ($k in $keys) { $j.PSObject.Properties.Remove($k) }
                [IO.File]::WriteAllText($us, ($j | ConvertTo-Json -Depth 32), (New-Object Text.UTF8Encoding($false))); return "removed $($keys -join ', ')"
            }
            # -ControlLoads loads of each, (a) and (b) taking turns (a, b, a, b, ...: a slow drift of the PC's load hits both alike)
            $plan = @(); for ($i = 0; $i -lt [Math]::Max(1, $ControlLoads); $i++) {
                $plan += @{ k = 'a'; ws = $false; what = 'pure stock (no Workshop folder, no stonehearth_expanded_* keys)' }
                $plan += @{ k = 'b'; ws = $true; what = 'the Workshop folder only' }
            }
            foreach ($v in $plan) {
                $n = 1 + @($Ctl.Keys | Where-Object { $_ -like "($($v.k))*" }).Count; $name = "($($v.k)) $n"
                Log "== control $name : $($v.what)"
                if ($v.ws) { if (-not (Test-Path -LiteralPath $WS)) { Copy-Item -LiteralPath "$Repo\packaging\workshop\stonehearth_expanded" -Destination $WS -Recurse } } else { RemoveScratch $WS }
                Log "  Workshop folder: $(Test-Path -LiteralPath $WS); user_settings: $(ScrubUserSettings)"
                $tc = Get-Date
                $p = OpenWindow "$G\stonehearth_expanded\StonehearthExpanded.exe" ''
                StartFromWindow $p $true "control $name Play without Expanded"
                if ($v.ws) { [void](WaitPopup 'needs its launcher' 20); Log "  Continue: $(JS $ContinueJS)"; Start-Sleep 2 }
                $r = LoadSave $Save $true "control $name, the old save"
                if ($r -eq 'exited') { $Ctl[$name] = "CRASHED ($(LastCrash $tc))"; Start-Sleep 5 }
                elseif ($r -like '*game') { $Ctl[$name] = 'loaded'; Start-Sleep 10; ExitGame "control $name" }
                else { $Ctl[$name] = "not loaded ($r)"; StopOurs; Start-Sleep 3 }
                Log "  control $name : $($Ctl[$name])"
            }
            foreach ($k in 'a', 'b') { $cr = @($Ctl.Keys | Where-Object { $_ -like "($k)*" -and $Ctl[$_] -like 'CRASHED*' }).Count; $runs = @($Ctl.Keys | Where-Object { $_ -like "($k)*" }).Count; Finding "Play without Expanded control ($k) $(if ($k -eq 'a') { 'pure stock' } else { 'Workshop folder only' }): $cr of $runs crashed loading the old save ($(($Ctl.Keys | Where-Object { $_ -like "($k)*" } | ForEach-Object { "$_ $($Ctl[$_])" }) -join '; '))" }
            if (-not (Test-Path -LiteralPath $WS)) { Copy-Item -LiteralPath "$Repo\packaging\workshop\stonehearth_expanded" -Destination $WS -Recurse }   # (c): as the test always runs
            $p = OpenWindow "$G\stonehearth_expanded\StonehearthExpanded.exe" ''
        }

        # ---- 2. Play without Expanded: the old save copy (its Workshop mods partly gone: the window, as in the stock game), then a NEW
        #         save made by the stock game (base_hash_same test 1 needs a stock save with the mods loaded now)
        $e0 = $fd.Count(); $tVanilla = Get-Date; $vanillaCrashes = 0
        StartFromWindow $p $true 'Play without Expanded'
        $pa = WaitPopup 'needs its launcher' 20
        Check ($pa -match 'needs its launcher') "Workshop item, Play without Expanded (no launcher files, no hook): pop-up A ('$pa')"
        # (user 2026-11-28) pop-up A's download button says just "Install"; the menu has a "Get Stonehearth Expanded" menu
        # button joined to Mods (as Multiplayer to Singleplayer), in the menu's own look (yellow text), no small link
        $paButtons = JS $PopupButtonsJS
        Check ($paButtons -eq "Install|Don't show again|Continue") "pop-up A's buttons: Install | Don't show again | Continue ('$paButtons')"
        Log "  screenshot (pop-up A open): $(Shot 'title_classic_ace_popup')"
        $gb = GetButton
        Check ($gb -eq '1|Get Stonehearth Expanded|modsDiv|0') "the 'Get Stonehearth Expanded' menu button right under Mods, no small link ('$gb': count|text|the row before it|links)"
        $gj = JS '(function(){ var m = $("#modsButton")[0], b = $("#shexpGetButton")[0]; if (!m || !b) return "missing"; var mr = m.getBoundingClientRect(), br = b.getBoundingClientRect(), cs = getComputedStyle(b), ms = getComputedStyle(m); return Math.round(br.top - mr.bottom) + "|" + (cs.color === ms.color) + "|" + (cs.backgroundColor === ms.backgroundColor) + "|" + Math.round(br.width) + "x" + Math.round(mr.width) + "|" + cs.color; })()'
        Check ($gj -match '^(-1|0|1)\|true\|true\|') "the button touches Mods (no gap, as Multiplayer under Singleplayer) and has Mods' text colour and background ('$gj': gap px|same colour|same background|widths|colour)"
        Log "  Continue: $(JS $ContinueJS)"; Start-Sleep 2
        LinkPlace 'Play without Expanded (Classic engine, ACE on, the Workshop copy)' 'title_classic_ace' 'shexpGetButton'
        $colFit = JS '(function(){ var c = $("#titlescreen #controls"), last = c.find("button:visible").last()[0]; return last ? Math.round(last.getBoundingClientRect().bottom) + " of " + window.innerHeight + " (column " + c.css("transform") + ")" : "no buttons"; })()'
        Check ($colFit -match '^(\d+) of (\d+)' -and [int]$Matches[1] -le [int]$Matches[2]) "the title column with the extra row stays on screen: the last button ends at $colFit"
        $r = LoadSave $Save $true 'vanilla, the old save'
        if ($r -eq 'exited') {
            $vanillaCrashes++
            # the STOCK game (no hook, stock files) crashed loading this save: docs\launcher_vanilla_crash.md (the stock JSON
            # race A1; Expanded's json_fix pins those nodes). Said, then one more try from the installed window
            Finding "Play without Expanded: the stock game crashed loading the old save ($(LastCrash $tVanilla)); docs\launcher_vanilla_crash.md; one retry"
            $tVanilla = Get-Date
            $p = OpenWindow "$G\stonehearth_expanded\StonehearthExpanded.exe" ''
            StartFromWindow $p $true 'Play without Expanded (retry)'
            [void](WaitPopup 'needs its launcher' 20); Log "  Continue: $(JS $ContinueJS)"; Start-Sleep 2
            $r = LoadSave $Save $true 'vanilla, the old save (retry)'
            if ($r -eq 'exited') { $vanillaCrashes++; Log "  the retry crashed too: $(LastCrash $tVanilla)" }
        }
        if ($VanillaControls) { Finding "Play without Expanded (c) as the test runs it (Workshop folder, the download window's settings): $vanillaCrashes crash(es) in $(if ($vanillaCrashes) { $vanillaCrashes + [int]($r -ne 'exited') } else { 1 }) load(s)" }
        Check ($r -like '*game') "vanilla: the old save loaded ($r)"
        Start-Sleep 10
        $stockKey = MakeSave 'vanilla'
        ExitGame 'vanilla'
        Check ((ReadShared "$G\stonehearth.log") -notmatch 'stonehearth_expanded_ace: ') 'Play without Expanded: the ACE fixes mod is not there (no stonehearth_expanded_ace lines in the game log)'
        Log '  Discord, the vanilla start:'; Discord $e0 | ForEach-Object { Log "    $_" }

        # ---- 3. the installed window (as the desktop shortcut starts it): PLAY (Expanded), then the base_hash_same checks
        $e1 = $fd.Count(); $fromW = (LogText).Length
        $p = OpenWindow "$G\stonehearth_expanded\StonehearthExpanded.exe" ''
        Check ($p.MainWindowHandle -ne [IntPtr]::Zero -and -not $p.HasExited) "the installed window opened (pid $($p.Id))"
        $shown = WaitLog $fromW 'window shows: Main: [^\r\n]*' 10
        Check ($shown -match 'PLAY \[green\]') "once installed the window offers the green PLAY ($shown)"
        StartFromWindow $p $false 'PLAY'
        Log "  title screen: menu link $(JS '$(''#shexpLauncherLink'').length > 0 ? $(''#shexpLauncherLink'').text() : ''none''')"
        Log "  title screen buttons: $(JS '$(''#controls button:visible'').map(function(){ return $(this).text().trim(); }).get().join('' | '')')"
        Start-Sleep 4
        $dlp = JS $Dialogs
        Check ($dlp -notmatch 'needs its launcher|not running|don.t match' -and (LinkCount) -eq 1) "Workshop item + launcher install with the hook: no pop-up, one menu link ($(LinkCount); dialogs '$dlp')"
        Check ((JS '$("#shexpGetButton").length') -eq '0') "Workshop item + launcher install with the hook: no Get menu button (the Workshop copy stood down)"
        $eng = JS '(function(){ try { return navigator.userAgent.match(/Chrome\/(\d+)/)[1]; } catch (e) { return "?"; } })()'
        Check ($eng -match '^\d+$' -and [int]$eng -ge 100) "PLAY: the title screen runs on the Modern UI host (ShUiHost, Chrome $eng), not the Classic fallback"
        CheckHookNoDiscord 'PLAY'
        LinkPlace "PLAY (Chrome $eng = $(if ($eng -eq '54') { 'Classic' } else { 'Modern' }) engine, ACE on, the baked copy)" 'title_modern_ace'
        # forced window (doc test 5): the old save misses Workshop mods, so the window must still open - without radiant /
        # stonehearth under "Modified" (the base archives count as the same mod)
        $r = LoadSave $Save $false 'Expanded, the old save'
        Check ($r -eq 'window') "base_hash_same: the old save (mods missing) still opens the Different Mods window ($r)"
        $mod = ModifiedList $script:modsText
        Log "  its Modified list: '$mod'"
        Check ($r -eq 'window' -and $mod -notmatch '(^|\s)(radiant|stonehearth)(\s|$)') 'base_hash_same: radiant and stonehearth are not under "Modified"'
        Check ((HookText) -match 'base_hash_same: window: (radiant|stonehearth) hash') 'base_hash_same: hook.log "base_hash_same: window: ..."'
        Check (CloseModsWindow) 'the Different Mods window closes (back to the title screen)'
        # stock save (doc test 1): radiant / stonehearth count as the same mod. With ACE loaded the window still opens once,
        # ONLY for the ACE fixes mod (stonehearth_expanded_ace under "New": the save was made without it; rerun 3; coordinator
        # 2026-11-22: accepted for beta1, a README known issue; a hook load-gate change later): Continue Anyway loads it.
        if ($stockKey) {
            $slFrom = (ReadShared "$G\stonehearth.log").Length
            $script:modsText = ''   # (else the old save's window text would be read below)
            $r = LoadSave $stockKey $true 'Expanded, the stock save'
            $newL = NewList $script:modsText; $modL = ModifiedList $script:modsText
            $onlyAce = $r -eq 'window,game' -and $newL -eq 'stonehearth_expanded_ace' -and $script:modsText -notmatch 'are missing' -and $modL -notmatch '(^|\s)(radiant|stonehearth)(\s|$)'
            Check ($r -eq 'game' -or $onlyAce) "base_hash_same: the stock save made under Play without Expanded loads; the Different Mods window at most once and only for stonehearth_expanded_ace under New ($r; New '$newL', Modified '$modL')"
            $ht = HookText
            if ($r -eq 'game') {
                # no window: the load gate decided, once per hash (hook.log)
                foreach ($mn in 'radiant', 'stonehearth') {
                    $line = ($ht -split "`r?`n" | Where-Object { $_ -match "base_hash_same: load gate: $mn hash \w+ in the save = your stock archive" } | Select-Object -First 1)
                    Check $line "base_hash_same: hook.log load gate, $mn = your stock archive ($(if ($line) { $line.Substring([Math]::Max(0, $line.IndexOf('base_hash_same'))) }))"
                }
            } else {
                # the window (stonehearth_expanded_ace under New) and Continue Anyway: the load gate does not log then (control
                # run 2026-11-23), and the hook's window decision for this stock hash was logged once already (the old save);
                # what counts is the window's own list: radiant and stonehearth under "All Good Here"
                $good = AllGoodList $script:modsText
                Check ($good -match '(^|\s)radiant(\s|$)' -and $good -match '(^|\s)stonehearth(\s|$)') "base_hash_same: the window lists radiant and stonehearth under All Good Here ('$($good.Substring(0, [Math]::Min(80, $good.Length)))')"
            }
            $sl = ReadShared "$G\stonehearth.log"
            Check (-not ($sl.Length -gt $slFrom -and $sl.Substring([Math]::Min($slFrom, $sl.Length)) -match 'different hashes for')) 'stonehearth.log: no "different hashes for" at that load'
            Check (Test-Path -LiteralPath "$G\mods\stonehearth_expanded_ace\manifest.json") 'Expanded: the ACE fixes mod is installed (mods\stonehearth_expanded_ace, from the payload)'
            if ($r -like '*game') { Start-Sleep 10; $sl = ReadShared "$G\stonehearth.log" }
            $ace = @($sl -split "`r?`n" | Where-Object { $_ -match 'stonehearth_expanded_ace: [\w ]+: (applied|NOT applied)' })
            Log "  ACE fixes mod lines in stonehearth.log: $($ace.Count) ($(@($ace | Where-Object { $_ -match 'NOT applied' }).Count) NOT applied)"
            $ace | Where-Object { $_ -match 'NOT applied' } | Select-Object -First 5 | ForEach-Object { Log "    $($_.Trim())" }
            if ($sl -match 'stonehearth_ace') { Check ($ace.Count -gt 0) 'Expanded with ACE loaded: the ACE fixes mod runs ("stonehearth_expanded_ace: <fix>: applied" in stonehearth.log)' }
            else { Finding 'ACE is not loaded in the clean copy: the ACE fixes mod (it depends on stonehearth_ace) was not checked in game' }
        } else { Check $false 'base_hash_same: no stock save to load' }
        if ((JS '(window.App && App.gameView && $("#titlescreen").length == 0) ? true : false') -eq $true) {
            Start-Sleep 20
            $dl = JS $Dialogs; Log "  dialogs in game: '$dl'"; if ($dl) { Finding "in game a dialog shows: $dl" }
            $ourKey = if (-not $NoEarlierBuild) { MakeSave 'Expanded' } else { $null }
            ExitGame 'Expanded'
        } else { Check $false 'in game with Expanded (for the Exit Game check)'; StopOurs; Start-Sleep 3 }
        Log '  Discord, the Expanded start:'; Discord $e1 | ForEach-Object { Log "    $_" }

        # ---- 4. an earlier Expanded build (doc test 3): another build is installed over this one (its stonehearth.smod
        #         differs by one marker entry); the save made just now must load with no window
        if (-not $NoEarlierBuild) {
            if ($ourKey -and (Test-Path -LiteralPath "$DX\payload\payload.json")) {
                $o = & "$DX\StonehearthExpanded.exe" --cli install --game $G --payload "$DX\payload" 2>&1 | ForEach-Object { "$_" }
                $o | ForEach-Object { Log "  launcher (other build): $_" }
                Check ($LASTEXITCODE -eq 0) 'the other build installed over this one (--cli, from its download folder)'
                $p = OpenWindow "$G\stonehearth_expanded\StonehearthExpanded.exe" ''
                StartFromWindow $p $false 'PLAY (other build)'
                $r = LoadSave $ourKey $false 'other build, the save of the build before'
                Check ($r -eq 'game') "base_hash_same: a save of the earlier build loads with NO window ($r)"
                $line = ((HookText) -split "`r?`n" | Where-Object { $_ -match 'base_hash_same: load gate: stonehearth hash \w+ in the save = an earlier Expanded build installed here' } | Select-Object -First 1)
                Check $line "base_hash_same: hook.log load gate, stonehearth = an earlier Expanded build installed here ($(if ($line) { $line.Substring([Math]::Max(0, $line.IndexOf('base_hash_same'))) }))"
                if ($r -eq 'game') { Start-Sleep 10; ExitGame 'other build' } else { StopOurs; Start-Sleep 3 }
            } else { Check $false "earlier-build check: no Expanded save ($ourKey) or no other build in $DX" }
        }
        # pop-up B: the Expanded files, started without the hook. Since beta 3 (A1 / A2) Steam's own Play loads the hook
        # through our Lua DLL; it stays out only with its kill switch (SHEXP_NO_HOOK=1: support, tests) or after Steam's
        # Verify. Started plainly, as Steam starts it (the game root, SteamAppId), with the kill switch.
        # (ACE stays on: rerun 4 tried this start with ACE off, and the Workshop set of this PC has mods that need ACE - with
        # it off their scripts fail and the title screen never comes up, nothing of ours involved.)
        $psiNoHook = New-Object Diagnostics.ProcessStartInfo "$G\x64\Stonehearth.exe"
        $psiNoHook.UseShellExecute = $false; $psiNoHook.WorkingDirectory = $G
        foreach ($k in 'SHEXP_NO_HOOK', 'SteamAppId', 'SteamGameId') { $psiNoHook.EnvironmentVariables[$k] = $(if ($k -eq 'SHEXP_NO_HOOK') { '1' } else { '253250' }) }
        $pNoHook = [Diagnostics.Process]::Start($psiNoHook)
        Log "  started without the hook (x64\Stonehearth.exe with SHEXP_NO_HOOK=1, pid $($pNoHook.Id))"
        if (WaitJS $TitleJS 300 'the title screen (no hook)') {
            $pb = WaitPopup 'not running' 30
            Check ($pb -match 'is not running') "Workshop item + launcher install, started without the hook: pop-up B ('$pb')"
            Check ($pb -notmatch 'needs its launcher') 'and not pop-up A (the Workshop copy stood down)'
            Check ((LinkCount) -eq 1) "one menu link ($(LinkCount))"
            Check ((JS '$("#shexpGetButton").length') -eq '0') "no Get menu button with the launcher installed (case B: the baked copy's link)"
            Log "  screenshot (pop-up B open): $(Shot 'title_classic_nohook_popup')"
            Log "  Continue: $(JS $ContinueJS)"; Start-Sleep 2
            LinkPlace 'no hook (Classic engine, ACE on, the baked copy)' 'title_classic_nohook'
            [void](JS '$("#exitButton").closest("a")[0].click(); true')
            $quit = $true; foreach ($x in GameProc) { if (-not $x.WaitForExit(90000)) { $quit = $false } }
            Check $quit 'no hook: the game exited through the title screen Exit button'
            if (-not $quit) { StopOurs }
        } else { Check $false 'no hook: the title screen came up'; StopOurs }
        Start-Sleep 3
        RemoveScratch $WS; Check (-not (Test-Path -LiteralPath $WS)) 'the Workshop item (local mod) removed again'
        Tree $G "$Run\tree_2_after_game.tsv"
        (TreeDiff "$Work\tree_0_stock.tsv" "$Run\tree_2_after_game.tsv") | Where-Object { $_ -notmatch '^\+ (stonehearth_expanded|x64\\stonehearth_expanded|animations|saved_games)\\' } | ForEach-Object { Log "  while installed: $_" }

        # ---- 5. the installed window (as the shortcut starts it): Settings -> Uninstall... -> Uninstall -> OK
        $e1 = $fd.Count()
        $p = OpenWindow "$G\stonehearth_expanded\StonehearthExpanded.exe" ''
        Check ($p.MainWindowHandle -ne [IntPtr]::Zero -and -not $p.HasExited) "the installed window opened (pid $($p.Id))"
        $from = (LogText).Length
        Press $p 'Main' 'Settings'; Check (WaitLog $from 'window page: Settings' 10) 'Settings'
        Press $p 'Settings' "Uninstall$([char]0x2026)"; Check (WaitLog $from 'window page: Uninstall' 10) 'the Uninstall page'
        # "Keep the logs" is off by default: the uninstall moves its own log to %TEMP%\StonehearthExpanded_uninstall.log and
        # deletes launcher.log, so the message line lands there (the rerun of 2026-11-22 waited on launcher.log in vain)
        $ul = "$env:TEMP\StonehearthExpanded_uninstall.log"; $ulFrom = if (Test-Path -LiteralPath $ul) { (Get-Item -LiteralPath $ul).Length } else { 0 }
        Press $p 'Uninstall' 'Uninstall'   # (the defaults)
        $re = 'window message: (Uninstalled|Stopped|Error|Refused)[^\r\n]*'; $m = $null; $tu = (Get-Date).AddSeconds(300)
        while (-not $m -and (Get-Date) -lt $tu) {
            $m = WaitLog $from $re 1
            if (-not $m -and (Test-Path -LiteralPath $ul)) { $s = ReadShared $ul; if ($s.Length -gt $ulFrom) { $mm = [regex]::Match($s.Substring([Math]::Min($ulFrom, $s.Length)), $re); if ($mm.Success) { $m = $mm.Value } } }
        }
        Log "  -> $m"
        Check ($m -like 'window message: Uninstalled*') 'the "Uninstalled" message'
        if ($FromZipMode) { Check (@(Get-ChildItem -LiteralPath $BackupDir -File -ErrorAction SilentlyContinue | Where-Object { $BackupsBefore -notcontains $_.Name }).Count -eq 0) 'the uninstall wrote nothing into Documents (-FromZip: no backups were made)' }
        else { Check ($m -match 'your save backups stay in' -and @(Get-ChildItem -LiteralPath $BackupDir -Filter '*.zip' -ErrorAction SilentlyContinue).Count -ge 1) 'the uninstall leaves the save backups and says where they are' }
        Start-Sleep 1
        $okXY = ButtonAt 'Message' 'OK' $script:WinFrom 2
        if (-not $okXY) { $okXY = ButtonAt 'Message' 'OK' $ulFrom 10 $ul }   # (launcher.log gone with the logs: the uninstall log has them)
        if ($okXY) { Click $p $okXY[0] $okXY[1] 'OK (Message)' } else { Log '  no OK button in launcher.log or the uninstall log (window rects)' }
        Check ($p.WaitForExit(10000)) 'OK closes the window'
        $t = (Get-Date).AddSeconds(90); while ((Get-Date) -lt $t -and @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'shexp_cleanup_*' }).Count) { Start-Sleep 1 }
        Start-Sleep 4
        Check (-not (OurProcs)) 'nothing of ours runs any more (the cleanup copy finished)'
        Log '  Discord, the installed window:'; Discord $e1 | ForEach-Object { Log "    $_" }
        Tree $G "$Run\tree_3_after_uninstall.tsv"
        $guiDiff = TreeDiff "$Work\tree_0_stock.tsv" "$Run\tree_3_after_uninstall.tsv"
        Log "after the window's uninstall: $($guiDiff.Count) difference(s) from the stock tree"; $guiDiff | ForEach-Object { Log "  $_" }
        # the logs the Uninstall page keeps when "Keep the logs" stays ticked (its default) are the player's choice: a note;
        # anything else of ours left behind is a failure
        if ($Shortcut) { Check (-not (Test-Path -LiteralPath $lnk)) 'the uninstall removed the desktop shortcut it had made' }
        Check (-not (Test-Path -LiteralPath $ul)) 'the TEMP uninstall log went when the window closed (nothing of ours left)'
        $kept = @($guiDiff | Where-Object { $_ -match '^\+ stonehearth_expanded\\( \(DIR\)|launcher\.log |logs\\)' })
        $ours = @($guiDiff | Where-Object { ($_ -match '^[+~-] (stonehearth_expanded|x64\\stonehearth_expanded|stonehearth_expanded_cache|mods\\stonehearth_expanded_ace)\\?' -or $_ -match '^~ (x64\\|mods\\(stonehearth|radiant)\.smod)') -and $kept -notcontains $_ })
        if ($kept.Count) { Finding "the default uninstall (""Keep the logs"" ticked) leaves stonehearth_expanded\ with $(@($kept | Where-Object { $_ -notmatch '\(DIR\)$' }).Count) log file(s)" }
        Check ($ours.Count -eq 0) "nothing else of Stonehearth Expanded is left in the game folder ($($ours.Count): $($ours -join '; '))"
        if (Test-Path -LiteralPath "$G\user_settings.json") {
            $us = [IO.File]::ReadAllText("$G\user_settings.json")
            $keys = @([regex]::Matches($us, '"(stonehearth_expanded[^"]*|shexp[^"]*)"\s*:') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
            if ($keys.Count) { Finding "user_settings.json (written by the game) keeps Stonehearth Expanded keys after the uninstall: $($keys -join ', ')" } else { Log 'user_settings.json: no stonehearth_expanded / shexp keys' }
        }
    }
} catch { $script:fails++; Log "ERROR: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))" }
finally {
  try {   # the clean-up, then ALWAYS the slot release below
    StopOurs
    if ($FromZipMode) {
        # the release launcher wrote its save backups where a player's go: remove only the zips of ours this run made, and
        # the folders only if they did not exist before and are empty now (the player folder itself is never deleted)
        $mine = @(Get-ChildItem -LiteralPath $BackupDir -File -ErrorAction SilentlyContinue | Where-Object { $BackupsBefore -notcontains $_.Name -and $_.Name -match '^(auto|saves)_\d{8}_\d{6}(_\d+)?\.zip$' })
        foreach ($z in $mine) { Remove-Item -LiteralPath $z.FullName -Force }
        if (-not $BackupDirExisted -and (Test-Path -LiteralPath $BackupDir) -and -not @(Get-ChildItem -LiteralPath $BackupDir -Force).Count) { Remove-Item -LiteralPath $BackupDir -Force }
        $bp = Split-Path $BackupDir
        if (-not $BackupParentExisted -and (Test-Path -LiteralPath $bp) -and -not @(Get-ChildItem -LiteralPath $bp -Force).Count) { Remove-Item -LiteralPath $bp -Force }
        # (a safety net since 2026-11-23: -FromZip makes no backups at all, so any zip of ours here is a FAIL)
        Check ($mine.Count -eq 0) "-FromZip: no save backup of this run in Documents ($BackupDir; $($mine.Count) found and removed: $(($mine | ForEach-Object Name) -join ', '); folder there now: $(Test-Path -LiteralPath $BackupDir))"
    }
    if (Test-Path -LiteralPath "$G\stonehearth_expanded\install.json") { Log 'still installed: --cli uninstall'; try { $null = DevCliRun uninstall, '--game', $G } catch { Log "uninstall: $($_.Exception.Message)" } }
    $lnk = Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'Stonehearth Expanded.lnk'
    if (Test-Path -LiteralPath $lnk) {
        $tg = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk).TargetPath
        if ($before.shortcut -eq '' -and $tg -like "$G\*") { Remove-Item -LiteralPath $lnk -Force; Log "the test's desktop shortcut was still there (target $tg): removed" }
    }
    if ($NoDiscord) { Log 'Discord-safe run (-NoDiscord): no fake Discord; discord=0 in features.user.ini for every window and PLAY (checked in the logs above)' }
    elseif ($fd) {
        $fd.Events() | Set-Content -LiteralPath "$Run\discord_events.txt" -Encoding utf8
        Log "Discord (the fake on discord-ipc-0) received $($fd.Count()) events -> $Run\discord_events.txt"
        $fd.Stop()
        if (Get-Process Discord* -ErrorAction SilentlyContinue) { Finding 'Discord was started during the run (its pipe was a higher number than our fake; nothing of ours reached it unless discord-ipc-0 was busy)' }
    }
    if (Test-Path -LiteralPath "$G\stonehearth_expanded") { Copy-Item -LiteralPath "$G\stonehearth_expanded" -Destination "$Run\stonehearth_expanded_left" -Recurse -Force -ErrorAction SilentlyContinue }
    foreach ($f in "$env:TEMP\StonehearthExpanded_uninstall.log") { if (Test-Path -LiteralPath $f) { Copy-Item -LiteralPath $f -Destination $Run -Force } }
    if (Test-Path -LiteralPath "$G\stonehearth.log") { Copy-Item -LiteralPath "$G\stonehearth.log" -Destination "$Run\stonehearth.log" -Force }
    OutsideDiff $before (Outside)
  } catch { $script:fails++; Log "ERROR in the clean-up: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))" }
    $slot = SlotText
    if ($slot -eq $busy) { Set-Content -LiteralPath $Note -Encoding utf8 -Value $ReleaseLine; $rel = "slot released: $ReleaseLine" } else { $rel = "slot left alone (it says '$slot')" }
    Log "NOTES ($($script:notes.Count)):"; $script:notes | ForEach-Object { Log "  - $_" }
    Log "$(if ($script:fails) { "FAILED ($($script:fails))" } else { 'PASS' }) - $Run; $rel"
}
exit $script:fails
