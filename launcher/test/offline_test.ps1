# launcher\test\offline_test.ps1 - Phase A tests of the Stonehearth Expanded launcher (docs\launcher_design.md section 14).
# No game launch. Works only in -Work: a FAKE game folder made from -Source (a scratch copy of the stock game files,
# read only). Tests never name the live Steam library: both paths are refused in its folders (launcher\dev_local.ini protect=), and the write guard is
# proved with SHEXP_PROTECT on a stand-in folder in -Work (plain, junction and trailing-dot spellings).
#   powershell -File launcher\test\offline_test.ps1 -Work <scratch dir> -Source <scratch copy of the stock files>
# -Source needs: x64\{Stonehearth.exe, stonehearthd.dll, lua-5.1.5.dll, libeay32.dll, ssleay32.dll, steam_api64.dll},
# mods\{stonehearth.smod, radiant.smod, stonehearth_tests.smod}, steam_appid.txt, Stonehearth.exe (all stock 1.1.0.949).
param([Parameter(Mandatory)] [string] $Work,
      [Parameter(Mandatory)] [string] $Source,
      [string] $Hook = 'C:\Dev\StonehearthPerf\hook\build\stonehearth_expanded.dll',
      [string] $Lua = 'C:\Dev\StonehearthPerf\hook\lua51\build\lua-5.1.5.dll',
      [string] $OpenSsl = 'C:\Dev\Stonehearth\stonehearth_expanded_openssl\1.0.2u')
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$Bin = "$Repo\launcher\build"
$Exe = "$Bin\StonehearthExpanded.exe"
function Norm([string] $p) { $f = [IO.Path]::GetFullPath($p).TrimEnd('\'); if ($f.EndsWith(':')) { $f += '\' }; $f }   # "X:\" stays a root
$Work = Norm $Work; $Source = Norm $Source
. "$PSScriptRoot\dev_local.ps1"; Assert-NotProtected @($Work, $Source)
$ver = (& $Exe --version 2>&1 | Out-String).Trim()
if ($ver -notmatch ' dev$') { throw "not a dev build of the launcher ('$ver'): the tests never use a release build" }
$chk = & $Exe --cli check $Work 2>&1 | Out-String   # the launcher's own guard (real path, network, identity) on our scratch folder
if ($LASTEXITCODE -ne 0) { throw "the launcher's guard refuses $Work ($($chk.Trim()))" }
New-Item -ItemType Directory -Force $Work | Out-Null
Set-Location $Work
$G = "$Work\game"; $P1 = "$Work\payload1"; $P2 = "$Work\payload2"; $T2 = "$Work\ps_reference"; $Prot = "$Work\protected"
$env:SHEXP_PROTECT = $Prot          # every launcher run below must refuse this stand-in for a live library
$BK = "$Work\save_backups"; $env:SHEXP_TEST_BACKUP_DIR = $BK   # save backups (Install makes one) go here, never to Documents
# ACE (the ACE fixes mod is in mods\ only while ACE is installed and enabled, user 2026-11-23): a fixture Workshop folder
# with ACE (dev builds read SHEXP_TEST_WORKSHOP_DIR instead of Steam's libraries; nothing of the real Steam is read)
$WSA = "$Work\workshop_ace"; $WSN = "$Work\workshop_none"
foreach ($d in $WSA, $WSN) { if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force } }
[void][IO.Directory]::CreateDirectory("$WSA\1577375188\stonehearth_ace"); Set-Content "$WSA\1577375188\stonehearth_ace\manifest.json" '{ "info": { "name": "fixture ACE" } }'
[void][IO.Directory]::CreateDirectory($WSN)
$env:SHEXP_TEST_WORKSHOP_DIR = $WSA
$fail = 0; $n = 0
function Check([bool] $ok, [string] $what) { $script:n++; if ($ok) { "PASS  $what" } else { "FAIL  $what"; $script:fail++ } }
# native programs: stderr must not become a terminating PowerShell error (5.1 does that under 'Stop')
function Native([string] $exe, [string[]] $a) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $o = & $exe @a 2>&1 | ForEach-Object { "$_" } | Out-String; $script:lastExit = $LASTEXITCODE } finally { $ErrorActionPreference = $old }
    $o.TrimEnd()
}
function Invoke-Launcher([string[]] $a) { Native $Exe (@('--cli') + $a) }
function Invoke-Fault([string] $point, [string[]] $a) {   # run a launcher command that the dev build kills at $point
    $env:SHEXP_TEST_FAULT = $point
    try { $o = Invoke-Launcher $a } finally { Remove-Item Env:\SHEXP_TEST_FAULT }
    $log = Get-Content "$G\stonehearth_expanded\launcher.log" -Tail 5 -ErrorAction SilentlyContinue | Out-String
    return ($lastExit -ne 0 -and $log -match [regex]::Escape("TEST FAULT: killed at $point"))
}
function Sha([string] $f) { if (-not (Test-Path -LiteralPath $f)) { return "(missing $f)" }; (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash }
# remove one of OUR fixed-name scratch folders under -Work: literal path, never through a junction / symlink
function RemoveScratch([string] $p) {
    if (-not (Test-Path -LiteralPath $p)) { return }
    if (((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "refusing to delete through a link: $p" }
    Remove-Item -LiteralPath $p -Recurse -Force
}
# run the launcher CLI with a changed environment (an empty-but-set variable is possible only this way)
function Invoke-LauncherEnv([hashtable] $envs, [string[]] $a) { Invoke-Env $Exe $envs (@('--cli') + $a) }
function Invoke-Env([string] $exePath, [hashtable] $envs, [string[]] $a) {
    $psi = New-Object Diagnostics.ProcessStartInfo $exePath
    $psi.Arguments = ($a | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    foreach ($k in $envs.Keys) { $psi.EnvironmentVariables[$k] = $envs[$k] }
    $p = [Diagnostics.Process]::Start($psi); $o = $p.StandardOutput.ReadToEnd() + $p.StandardError.ReadToEnd(); $p.WaitForExit()
    $script:lastExit = $p.ExitCode; $o.Trim()
}
function TreeHashes([string] $root) {
    Get-ChildItem $root -Recurse -File | Sort-Object FullName | ForEach-Object { $_.FullName.Substring($root.Length + 1) + "`t" + $_.Length + "`t" + (Sha $_.FullName) }
}
function AllWanted { $o = Invoke-Launcher status, '--game', $G; return ($o -notmatch 'wanted' -and $o -notmatch 'Unknown|Missing') }
$managed = 'x64\Stonehearth.exe', 'x64\lua-5.1.5.dll', 'x64\libeay32.dll', 'x64\ssleay32.dll', 'mods\stonehearth.smod', 'mods\radiant.smod'
$stockSha = @{ 'x64\Stonehearth.exe' = 'A898EABBD1C0130A494F6C852C44BCE825831336E44D944AB3C57856AFC56E91'; 'x64\lua-5.1.5.dll' = 'B1B1B7BDACF2C1590AB2E6D2B13D67D83C182C79AEADD04FD45678610ABB823C'
               'x64\libeay32.dll' = 'B7AA6B1E4981B6EAFA452A2E351A322F3E44666860AC65D19741D7C47C1614E3'; 'x64\ssleay32.dll' = 'F1F9D015BB57B407ACF025BCA242A774FD1BC587F8EB531F13E13FEEE83AFCFA'
               'mods\stonehearth.smod' = '38B4726B75564586EC4BA473EB934D0284D42DA103CF911AA2D0DF3FCDFEE63E'; 'mods\radiant.smod' = '629C445B38AFC6CE0FFDCD99993F2D24B5F7B33470747671DB6A0F07937D9300' }
function AllStock { foreach ($f in $managed) { if ((Sha "$G\$f") -ne $stockSha[$f]) { return $false } }; return $true }

"== fake game in $G (from $Source)"
if (Test-Path "$Work\via_junction") { cmd /c rmdir "$Work\via_junction" | Out-Null }   # the junction itself only (never its target)
foreach ($d in $G, $Prot, "$Work\steamfake", "$Work\steamold", "$Work\lib2") { RemoveScratch $d }
foreach ($f in $managed + 'x64\stonehearthd.dll', 'x64\steam_api64.dll', 'steam_appid.txt', 'Stonehearth.exe', 'mods\stonehearth_tests.smod') {
    New-Item -ItemType Directory -Force (Split-Path "$G\$f") | Out-Null
    Copy-Item "$Source\$f" "$G\$f"
}
if (-not (AllStock)) { throw "the source files are not stock" }
Set-Content "$G\stonehearth.log" ("2026-11-21 | server | 1 | core.config | user id is    f1e9e128-9426-11e5-af25-d050994f7ba8`r`n" +
    "loading C:\Users\$env:USERNAME\AppData\Local\thing and $env:USERPROFILE\x`r`n" +
    "mod at $G\mods\some.smod; desktop C:\Users\x\OneDrive - Contoso Ltd\Desktop\y`r`n")   # for the redaction test (review item 13: game folder, OneDrive company)
$before = TreeHashes $G

"== payloads"
foreach ($p in $P1, $P2) { RemoveScratch $p }
$common = @('--stock-smods', "$Source\mods", '--repo', $Repo, '--hook', $Hook, '--features', "$Repo\hook\features.ini", '--lua', $Lua, '--openssl', $OpenSsl)
((Native "$Bin\shexp_payload.exe" (@('--out', $P1, '--version', '1.0.0-test1') + $common)) -split "`n")[-1]
Check ($lastExit -eq 0) 'payload 1 built'
Check ((Test-Path "$P1\THIRD_PARTY_NOTICES.txt") -and (Sha "$P1\THIRD_PARTY_NOTICES.txt") -eq (Sha "$Repo\packaging\THIRD_PARTY_NOTICES.txt")) 'the payload carries the licence notices (packaging\THIRD_PARTY_NOTICES.txt)'
Check ((Test-Path "$P1\LICENSE.txt") -and (Sha "$P1\LICENSE.txt") -eq (Sha "$Repo\LICENSE") -and (Get-Content "$Repo\LICENSE" -Raw) -match 'MIT License' -and (Get-Content "$Repo\packaging\THIRD_PARTY_NOTICES.txt" -Raw) -match 'The Stonehearth ACE Team' -and (Get-Content "$Repo\packaging\THIRD_PARTY_NOTICES.txt" -Raw) -match 'Radiant Entertainment') 'the payload carries our MIT LICENSE; the notices credit Radiant and carry ACE''s MIT notice'
((Native "$Bin\shexp_payload.exe" (@('--out', $P2, '--version', '1.0.0-test2') + $common)) -split "`n")[-1]
Check ($lastExit -eq 0) 'payload 2 built'
# reproducible payloads (Beta 4; make_release passes the commit time as --built): payload.json's Built was the build
# time, the only difference between two builds of one commit in Beta 3's repro check. Two builds with --built for the
# same moment (in two time zones) are byte-identical file for file; SOURCE_DATE_EPOCH gives the same; a bad value is refused
$PRa = "$Work\payload_repro_a"; $PRb = "$Work\payload_repro_b"; $PRc = "$Work\payload_repro_c"; foreach ($p in $PRa, $PRb, $PRc) { RemoveScratch $p }
$null = Native "$Bin\shexp_payload.exe" (@('--out', $PRa, '--version', '1.0.0-test1', '--built', '2026-11-27T06:12:00-08:00') + $common); $okRa = $lastExit -eq 0
Start-Sleep 2   # (a build-time stamp would differ now)
$null = Native "$Bin\shexp_payload.exe" (@('--out', $PRb, '--version', '1.0.0-test1', '--built', '2026-11-27T14:12:00Z') + $common); $okRb = $lastExit -eq 0
$builtA = ([IO.File]::ReadAllText("$PRa\payload.json") | ConvertFrom-Json).Built
$treeDiff = @(Compare-Object @(TreeHashes $PRa) @(TreeHashes $PRb))
Check ($okRa -and $okRb -and $treeDiff.Count -eq 0 -and $builtA -eq '2026-11-27T14:12:00Z') "two payload builds with one --built moment (two time zones) are byte-identical, file for file ($(@(TreeHashes $PRa).Count) files, Built $builtA; differences: $($treeDiff.Count))"
$o = Invoke-Env "$Bin\shexp_payload.exe" @{ SOURCE_DATE_EPOCH = '1795788720' } (@('--out', $PRc, '--version', '1.0.0-test1') + $common)
Check ($lastExit -eq 0 -and (Sha "$PRc\payload.json") -eq (Sha "$PRa\payload.json")) "without --built, SOURCE_DATE_EPOCH (1795788720) gives the same payload.json"
$o = Native "$Bin\shexp_payload.exe" (@('--out', "$Work\payload_repro_bad", '--version', '1.0.0-test1', '--built', 'yesterday') + $common)
Check ($lastExit -eq 2 -and $o -match '--built: not a time' -and -not (Test-Path "$Work\payload_repro_bad\payload.json")) 'a --built that is not a time is refused, nothing built'
foreach ($p in $PRa, $PRb, $PRc, "$Work\payload_repro_bad") { RemoveScratch $p }
# --uihost takes the build folder: only what ShUiHost needs in game goes in (the clean-install test 2026-11-22 found the
# standalone harness's mock_calls.json and the CEF wrapper's wrapper\objs.rsp, with build paths, in the payload;
# dxcompiler.dll, WebGPU's DXC compiler that the UI never loads, stays out even when an older build folder has it)
$U = "$Work\fake_uihost"; $PU = "$Work\payload_uihost"; RemoveScratch $U; RemoveScratch $PU
foreach ($f in 'ShUiHost.exe', 'libcef.dll', 'vk_swiftshader_icd.json', 'locales\en-US.pak', 'mock_calls.json', 'wrapper\objs.rsp', 'wrapper\base\x.obj', 'shuihost.pdb', 'bridge_test.exe', 'cef.log', 'dxcompiler.dll') {
    [void][IO.Directory]::CreateDirectory((Split-Path "$U\$f")); Set-Content "$U\$f" $f
}
$o = Native "$Bin\shexp_payload.exe" (@('--out', "$PU.nocredits", '--version', '1.0.0-uihost') + $common + @('--uihost', $U, '--credits', "$Work\no_such_credits.html"))
Check ($lastExit -ne 0 -and $o -match 'needs Chromium.s credits') 'a payload with the UI host but without Chromium''s CREDITS.html is refused'
RemoveScratch "$PU.nocredits"; Set-Content "$Work\fake_credits.html" '<html>credits</html>'
$o = Native "$Bin\shexp_payload.exe" (@('--out', $PU, '--version', '1.0.0-uihost') + $common + @('--uihost', $U, '--credits', "$Work\fake_credits.html"))
$ui = @(Get-ChildItem -LiteralPath "$PU\files\x64\stonehearth_expanded\uihost" -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName.Substring("$PU\files\x64\stonehearth_expanded\uihost\".Length) } | Sort-Object)
Check ($lastExit -eq 0 -and ($ui -join ',') -eq 'libcef.dll,locales\en-US.pak,ShUiHost.exe,vk_swiftshader_icd.json') "the payload's uihost holds only the run-time files ($($ui -join ', '))"
Check ((Test-Path "$PU\CREDITS.html") -and (Get-Content "$PU\CREDITS.html" -Raw) -match 'credits') 'with the UI host the payload carries Chromium''s CREDITS.html'
RemoveScratch $U; RemoveScratch $PU

"== the player features.ini (packaging\features.player.ini) against the dev defaults hook\features.ini"
$PF = "$Repo\packaging\features.player.ini"; $DF = "$Repo\hook\features.ini"
$o = Native "$Bin\shexp_payload.exe" @('--check-features', $PF, '--dev-features', $DF)
Check ($lastExit -eq 0) "the player file passes the check ($(($o -split "`n")[-1]))"
$FB = "$Work\features_bad"; RemoveScratch $FB; [void][IO.Directory]::CreateDirectory($FB)
$good = [IO.File]::ReadAllText($PF)
foreach ($c in @(
    @{ what = 'a dev-only switch on (sampler=1)'; edit = { param($t) $t -replace '(?m)^sampler=0', 'sampler=1' }; re = 'dev-only' },
    @{ what = 'a probe switch on (light_probe=1)'; edit = { param($t) $t -replace '(?m)^light_probe=0', 'light_probe=1' }; re = 'dev-only' },
    @{ what = 'a verify mode (mod_hash_cache=2, put on the deliberate line)'; edit = { param($t) ($t -replace '(?m)^mod_hash_cache=1', 'mod_hash_cache=2') -replace '# deliberate: ', '# deliberate: mod_hash_cache ' }; re = 'verify' },
    @{ what = 'a key missing (json_fix)'; edit = { param($t) $t -replace '(?m)^json_fix=1\r?\n', '' }; re = 'json_fix: missing' },
    @{ what = 'a value that differs, not on the deliberate line (json_fix=0)'; edit = { param($t) $t -replace '(?m)^json_fix=1', 'json_fix=0' }; re = "json_fix=0 differs" },
    @{ what = 'a key the dev file does not have (jsonfix=1)'; edit = { param($t) $t + "jsonfix=1`n" }; re = 'jsonfix: not in' },
    @{ what = 'a control character in a comment (BEL, as a tool''s escaping left in 2026-11-22)'; edit = { param($t) $t.Replace('# features.player.ini', "# features.player.ini $([char]7)") }; re = 'control character \(0x07\)' })) {
    $bf = "$FB\features.player.ini"; [IO.File]::WriteAllText($bf, (& $c.edit $good))
    $o = Native "$Bin\shexp_payload.exe" @('--check-features', $bf, '--dev-features', $DF)
    Check ($lastExit -ne 0 -and $o -match $c.re) "refused: $($c.what)"
}
# a payload with a bad player file is refused; with the good one (--release) it is built
[IO.File]::WriteAllText("$FB\features.player.ini", ($good -replace '(?m)^sampler=0', 'sampler=1'))
$PR = "$Work\payload_player"; RemoveScratch $PR
$o = Native "$Bin\shexp_payload.exe" (@('--out', $PR, '--version', '1.0.0-player', '--stock-smods', "$Source\mods", '--repo', $Repo, '--hook', $Hook, '--features', "$FB\features.player.ini", '--dev-features', $DF, '--lua', $Lua, '--openssl', $OpenSsl))
Check ($lastExit -ne 0 -and $o -match 'not a valid player file' -and -not (Test-Path "$PR\payload.json")) 'a payload with sampler=1 in the player file is refused'
$o = Native "$Bin\shexp_payload.exe" (@('--out', $PR, '--release', '--stock-smods', "$Source\mods", '--repo', $Repo, '--hook', $Hook, '--features', $PF, '--lua', $Lua, '--openssl', $OpenSsl))
if ($lastExit -ne 0) { $o -split "`n" | Where-Object { $_ -match '^(FAIL|refused|ERROR)' } | Select-Object -First 8 | ForEach-Object { "  $_" } }
Check ($lastExit -eq 0 -and (Sha "$PR\files\x64\stonehearth_expanded\features.ini") -eq (Sha $PF)) 'a --release payload with the player file installs it as x64\stonehearth_expanded\features.ini'
$ver = (Native "$Bin\StonehearthExpanded.exe" @('--version')).Trim() -replace ' (dev|release)$', ''
Check ($lastExit -eq 0 -and ([IO.File]::ReadAllText("$PR\payload.json") | ConvertFrom-Json).Version -eq $ver) "the --release payload has the launcher's version by default ($ver)"
Check ($o -match 'personal scan: \d+ file\(s\), no user / PC name or local path') "the --release payload carries no user / PC name or local path of this PC ($((($o -split "`n") | Where-Object { $_ -match '^personal scan' }) -join ''))"
$o = Native "$Bin\shexp_payload.exe" (@('--out', "$PR.dev", '--release') + $common)
Check ($lastExit -ne 0 -and $o -match '--release needs') '--release refuses the dev hook\features.ini'
RemoveScratch $PR; RemoveScratch "$PR.dev"; RemoveScratch $FB

"== one version (launcher, payload, hook, pop-up script) and no personal data in shipped files"
$vers = [ordered]@{
    'launcher\src\Util.cs Product.Version' = [regex]::Match([IO.File]::ReadAllText("$Repo\launcher\src\Util.cs"), 'const string Version = "([^"]+)"').Groups[1].Value
    'hook\src\launcher_status.h SHEXP_HOOK_VERSION' = [regex]::Match([IO.File]::ReadAllText("$Repo\hook\src\launcher_status.h"), '#define SHEXP_HOOK_VERSION "([^"]+)"').Groups[1].Value
    'launcher_check.js EXPECTS' = [regex]::Match([IO.File]::ReadAllText("$Repo\patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js"), "var EXPECTS = '([^']+)'").Groups[1].Value
    'the Workshop copy EXPECTS' = [regex]::Match([IO.File]::ReadAllText("$Repo\packaging\workshop\stonehearth_expanded\ui\stonehearth_expanded_check.js"), "var EXPECTS = '([^']+)'").Groups[1].Value
    'StonehearthExpanded.exe --version' = (Native "$Bin\StonehearthExpanded.exe" @('--version')).Trim() -replace ' (dev|release)$', ''
}
$one = @($vers.Values | Sort-Object -Unique)
Check ($one.Count -eq 1 -and $one[0]) "one version everywhere: $(($vers.GetEnumerator() | ForEach-Object { "$($_.Key) = $($_.Value)" }) -join '; ')"
# the name players see for it (user 2026-11-26: "Beta 3"): the launcher's Product.DisplayName and both pop-up
# scripts' DISPLAY agree; the machine version above stays for the update logic, --version and support
$names = [ordered]@{
    'launcher\src\Util.cs Product.DisplayName' = [regex]::Match([IO.File]::ReadAllText("$Repo\launcher\src\Util.cs"), 'const string DisplayName = "([^"]*)"').Groups[1].Value
    'launcher_check.js DISPLAY' = [regex]::Match([IO.File]::ReadAllText("$Repo\patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js"), "var DISPLAY = '([^']*)'").Groups[1].Value
    'the Workshop copy DISPLAY' = [regex]::Match([IO.File]::ReadAllText("$Repo\packaging\workshop\stonehearth_expanded\ui\stonehearth_expanded_check.js"), "var DISPLAY = '([^']*)'").Groups[1].Value
}
$oneName = @($names.Values | Sort-Object -Unique)
Check ($oneName.Count -eq 1) "one display name everywhere: $(($names.GetEnumerator() | ForEach-Object { "$($_.Key) = '$($_.Value)'" }) -join '; ')"
$launcherAsShown = if ($oneName[0]) { "$($oneName[0]) ($($one[0]))" } else { $one[0] }   # the bug report's "launcher Beta 3 (1.0.0-beta3)"
$o = Native "$Bin\shexp_payload.exe" (@('--out', "$Work\payload_badver", '--version', '0.9.9', '--release', '--stock-smods', "$Source\mods", '--repo', $Repo, '--hook', $Hook, '--features', $PF, '--lua', $Lua, '--openssl', $OpenSsl))
Check ($lastExit -ne 0 -and $o -match 'not one version' -and -not (Test-Path "$Work\payload_badver\payload.json")) '--release refuses a payload version that is not the launcher''s'
RemoveScratch "$Work\payload_badver"
$PS = "$Work\personal"; RemoveScratch $PS; [void][IO.Directory]::CreateDirectory($PS)
[IO.File]::WriteAllBytes("$PS\clean.bin", [byte[]](0..255))
[IO.File]::WriteAllText("$PS\clean.txt", "no names here`n")
$o = Native "$Bin\shexp_payload.exe" @('--scan-personal', $PS)
Check ($lastExit -eq 0 -and $o -match 'no user / PC name or local path') "--scan-personal: clean files pass ($(($o -split "`n")[-1]))"
[IO.File]::WriteAllBytes("$PS\built.dll", ([byte[]](1..64) + [Text.Encoding]::Unicode.GetBytes("pdb at $($env:USERPROFILE.ToUpperInvariant())\src\x.pdb") + [byte[]](0, 0)))
[IO.File]::WriteAllText("$PS\note.lua", "-- see $Repo\docs\x.md`n")
$o = Native "$Bin\shexp_payload.exe" @('--scan-personal', $PS)
Check ($lastExit -eq 1 -and $o -match 'built\.dll: .*\(UTF-16\)' -and $o -match 'note\.lua: ') "--scan-personal finds the user profile (UTF-16, upper case) in a binary and the repo path in a script ($(($o -split "`n")[-1]))"
$o = Native "$Bin\shexp_payload.exe" @('--scan-personal', "$Bin\StonehearthExpanded.exe", "$Bin\StonehearthExpanded.exe.config")
if ($lastExit -ne 0) { $o -split "`n" | Where-Object { $_ -match '^PERSONAL' } | Select-Object -First 5 | ForEach-Object { "  $($_.Substring(0, [Math]::Min(200, $_.Length)))" } }
Check ($lastExit -eq 0) "the launcher exe and its config carry no build path / user name (/pathmap; $(($o -split "`n")[-1]))"
RemoveScratch $PS
$genLines = @(Get-Content "$Repo\patches\smod_add.txt" | Where-Object { $_ -match '^\s*([^#\s]\S*)\s*<=\s*gen:' } | ForEach-Object { ($_ -split '<=')[0].Trim() })
$p2gen = @(([IO.File]::ReadAllText("$P2\payload.json") | ConvertFrom-Json).Smods | ForEach-Object { $_.Add } | Where-Object { $_.Gen -and -not $_.File -and $_.GenBase })
Check ($genLines.Count -eq $p2gen.Count -and -not (Compare-Object $genLines @($p2gen | ForEach-Object Entry))) "every smod_add.txt gen: line ($($genLines.Count)) is a recipe in the payload (no file)"
foreach ($ge in $p2gen) { "  gen $($ge.Entry) $($ge.Sha256)" }
# a Mark of the Web on a payload file (as after unzipping a download): the installed copy must not carry it
Set-Content -Path "$P1\files\x64\stonehearth_expanded\features.ini" -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3"

"== the Steam Workshop item (packaging\workshop: only the pop-up; coordinator 2026-11-22) and the ACE fixes mod in the payload"
$o = Native 'powershell' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$Repo\launcher\tools\make_workshop_item.ps1", '-Check')
Check ($lastExit -eq 0) "the Workshop folder is what make_workshop_item.ps1 makes from launcher_check.js, its manifest ok ($(($o -split "`n")[-1]))"
foreach ($case in 'stock', 'stocknomods', 'nohook', 'older', 'same', 'reload', 'quickload') {
    $o = Native 'cscript.exe' @('//nologo', '//E:{16d51579-a30b-4c8b-a276-0ff4dc41e755}', "$PSScriptRoot\launcher_check_js_test.js",
        "$Repo\packaging\workshop\stonehearth_expanded\ui\stonehearth_expanded_check.js", "$Repo\patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js", $case)
    $res = ($o -split "`n" | Where-Object { $_ -match '^RESULT:' } | Select-Object -Last 1)
    if ($res -notmatch ', 0 failed') { $o -split "`n" | Where-Object { $_ -match '^FAIL' } | ForEach-Object { "  $_" } }
    Check ($res -match '^RESULT: [1-9]\d* passed, 0 failed') "pop-up scripts, $case`: $res (A without the launcher; with it the Workshop copy stays out, the baked one shows B / C / nothing; nothing before the title screen, the hook check once, at most one config read 5 s after it)"
}
$aceFiles = @(Get-ChildItem -LiteralPath "$Repo\mods\stonehearth_expanded_ace" -Recurse -File).Count
$p1mods = @(([IO.File]::ReadAllText("$P1\payload.json") | ConvertFrom-Json).Files | Where-Object { $_.Kind -eq 'mod' })
Check ($aceFiles -gt 0 -and $p1mods.Count -eq $aceFiles -and -not ($p1mods | Where-Object { $_.Target -notlike 'mods\stonehearth_expanded_ace\*' })) "the payload carries the ACE fixes mod ($($p1mods.Count) of $aceFiles files, all under mods\stonehearth_expanded_ace)"
$AB = "$Work\ace_bad\stonehearth_expanded_ace"; RemoveScratch "$Work\ace_bad"; Copy-Item -LiteralPath "$Repo\mods\stonehearth_expanded_ace" -Destination $AB -Recurse
[IO.File]::WriteAllText("$AB\manifest.json", ([IO.File]::ReadAllText("$AB\manifest.json") -replace '"version"\s*:\s*3', '"version": 1'))
$o = Native "$Bin\shexp_payload.exe" (@('--out', "$Work\payload_acebad", '--version', '1.0.0-acebad', '--ace-mod', $AB) + $common)
Check ($lastExit -ne 0 -and $o -match 'info\.version must be 3' -and -not (Test-Path "$Work\payload_acebad\payload.json")) 'a payload whose ACE fixes mod has info.version 1 is refused (the game would skip it silently)'
RemoveScratch "$Work\ace_bad"; RemoveScratch "$Work\payload_acebad"

"== guard (SHEXP_PROTECT stand-in; resolved paths)"
New-Item -ItemType Directory -Force "$Prot\steamapps\common\Stonehearth\x64" | Out-Null
Copy-Item "$Source\x64\Stonehearth.exe", "$Source\x64\stonehearthd.dll" "$Prot\steamapps\common\Stonehearth\x64\"
New-Item -ItemType Junction -Path "$Work\via_junction" -Target $Prot | Out-Null
$protBefore = TreeHashes $Prot
$spellings = @("$Prot\steamapps\common\Stonehearth", "$Work\via_junction\steamapps\common\Stonehearth", "$Prot.\steamapps\common\Stonehearth")
$short = (New-Object -ComObject Scripting.FileSystemObject).GetFolder("$Prot\steamapps\common\Stonehearth").ShortPath
if ($short -ne "$Prot\steamapps\common\Stonehearth") { $spellings += $short }   # 8.3 name (when the volume has them)
foreach ($spell in $spellings) {
    $o = Invoke-Launcher install, '--game', $spell, '--payload', $P1
    Check ($lastExit -eq 3 -and $o -match '^GUARD: refusing a protected folder') "launcher refuses $spell (exit $lastExit)"
    $o = Invoke-Launcher start-check, $spell, $stockSha['x64\Stonehearth.exe']
    Check ($lastExit -eq 3 -and $o -match '^GUARD: refusing to start a game in a protected folder') "PLAY's start check refuses $spell (exit $lastExit)"
}
# fails closed: a dangling junction, network spellings, a long path under the protected folder; and a normal folder is fine
$gone = "$Work\gone_target"; New-Item -ItemType Directory -Force $gone | Out-Null
if (Test-Path "$Work\dangling") { cmd /c rmdir "$Work\dangling" | Out-Null }
New-Item -ItemType Junction -Path "$Work\dangling" -Target $gone | Out-Null; Remove-Item -LiteralPath $gone
foreach ($c in @(@{ p = "$Work\dangling\file.txt"; what = 'a path through a dangling junction' },
                 @{ p = '\\localhost\C$\Windows\Temp\x'; what = 'a \\localhost admin-share path' },
                 @{ p = '\\127.0.0.1\C$\x'; what = 'a \\127.0.0.1 path' },
                 @{ p = "$Prot\" + ('x' * 300) + '\y.txt'; what = 'a 300+ character path under the protected folder' })) {
    $o = Invoke-Launcher check, $c.p
    Check ($lastExit -eq 3) "guard refuses $($c.what) (exit $lastExit)"
}
cmd /c rmdir "$Work\dangling" | Out-Null
$o = Invoke-Launcher check, "$Work\ok_folder\file.txt"
Check ($lastExit -eq 0 -and $o -match '^ok ') "guard allows a normal scratch path ($o)"
Check (-not (Compare-Object $protBefore (TreeHashes $Prot))) 'nothing written into the protected folder'
Check (-not (Get-Process Stonehearth -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$Work\*" })) 'no game started'
# PLAY's start check (beta 3 A2: the launcher starts the game itself; the old starter's checks): the exe's hash, the
# engine build (stonehearthd.dll's PE stamp and image size), a missing file; nothing is started
$o = Invoke-Launcher start-check, $G, '0000'
Check ($lastExit -eq 10 -and $o -match 'not a known version') "PLAY's start check refuses an unknown exe hash with exit 10 (3 is only the guard), nothing started"
$o = Invoke-Launcher start-check, $G, $stockSha['x64\Stonehearth.exe']
Check ($lastExit -eq 0 -and $o -match '^ok: ') "PLAY's start check passes the stock exe and engine ($o)"
$EG = "$Work\engine_check"; RemoveScratch $EG; [void][IO.Directory]::CreateDirectory("$EG\x64")
Copy-Item -LiteralPath "$Source\x64\Stonehearth.exe" -Destination "$EG\x64\Stonehearth.exe"
$engHead = New-Object byte[] 4096; $engStream = [IO.File]::OpenRead("$Source\x64\stonehearthd.dll"); [void]$engStream.Read($engHead, 0, 4096); $engStream.Close()
$peAt = [BitConverter]::ToInt32($engHead, 0x3C); $engHead[$peAt + 8] = $engHead[$peAt + 8] -bxor 0x01   # another TimeDateStamp
[IO.File]::WriteAllBytes("$EG\x64\stonehearthd.dll", $engHead)
$o = Invoke-Launcher start-check, $EG, $stockSha['x64\Stonehearth.exe']
Check ($lastExit -eq 10 -and $o -match 'stonehearthd\.dll stamp 5C33BC77') "PLAY's start check refuses another engine build (exit $lastExit; $o)"
Remove-Item -LiteralPath "$EG\x64\stonehearthd.dll"
$o = Invoke-Launcher start-check, $EG, $stockSha['x64\Stonehearth.exe']
Check ($lastExit -eq 2 -and $o -match 'A file is missing') "PLAY's start check names a missing engine DLL (exit $lastExit)"
RemoveScratch $EG
# the start itself hashes the exe again from a stream held (FileShare.Read) until CreateProcess returns (beta 3 security
# re-check S3: the bytes checked are the bytes started). GameStarter.StartVerified on a scratch copy of cmd.exe, in a
# child PowerShell: the right hash starts it (its exit code 7 is read back), a wrong one starts nothing, and a file that
# another program holds open for writing is not started either
$HP = "$Work\held_start"; RemoveScratch $HP; [void][IO.Directory]::CreateDirectory($HP)
Copy-Item -LiteralPath "$env:SystemRoot\System32\cmd.exe" -Destination "$HP\x.exe"
$heldProbe = "$Work\held_start_probe.ps1"
Set-Content -LiteralPath $heldProbe -Encoding utf8 -Value @'
param([string] $exe, [string] $file, [string] $sha)
$t = [Reflection.Assembly]::LoadFile($exe).GetType('ShExp.GameStarter', $true)
$m = $t.GetMethod('StartVerified')
$env2 = [Collections.Generic.Dictionary[string,string]]::new()
foreach ($kv in [Environment]::GetEnvironmentVariables().GetEnumerator()) { $env2[[string]$kv.Key] = [string]$kv.Value }
$dir = [string][IO.Path]::GetDirectoryName($file)
function Try-Start([string] $hash) {
    # (plain .NET objects only: a PowerShell-wrapped value cannot be passed to the method)
    $a = [object[]]@([string]$file, [string[]]@([string]$hash), [string]'/c exit 7', $dir, $env2, $null)
    $g = $m.Invoke($null, $a)
    if ($g -eq $null) { return "not started: $($a[5])" }
    $until = (Get-Date).AddSeconds(15); while (-not $g.HasExited -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 100 }
    $r = "started, exit $($g.ExitCode)"; $g.Dispose(); return $r
}
"right: " + (Try-Start $sha)
"wrong: " + (Try-Start ('0' * 64))
$w = [IO.File]::Open($file, 'Open', 'ReadWrite', 'ReadWrite')
try { "writer: " + (Try-Start $sha) } finally { $w.Dispose() }
'@
$heldOut = (& powershell -NoProfile -ExecutionPolicy Bypass -File $heldProbe -exe $Exe -file "$HP\x.exe" -sha (Get-FileHash -LiteralPath "$HP\x.exe" -Algorithm SHA256).Hash 2>&1 | Out-String).Trim()
Check ($heldOut -match 'right: started, exit 7') "the start hashes the held exe and starts it (cmd.exe copy, exit 7 read back)"
Check ($heldOut -match 'wrong: not started: The game files are not a supported version \(x64\\x\.exe changed after the start check') "the start refuses an exe whose bytes are not a known version, nothing started"
Check ($heldOut -match 'writer: not started: Could not read') "the start refuses an exe another program holds open for writing ($((($heldOut -split "`n") | Where-Object { $_ -match '^writer' }) -join ''))"
RemoveScratch $HP

"== the guard's file identity is the real one (volume serial + file index, checked against vol / fsutil)"
$idFile = "$Source\x64\Stonehearth.exe"
$id = Invoke-Launcher fileid, $idFile
$volLine = (cmd /c "vol $($Source.Substring(0, 2))" | Select-String 'Serial Number is').Line
$vol = if ($volLine -match '([0-9A-F]{4})-([0-9A-F]{4})') { $Matches[1] + $Matches[2] } else { '?' }
$fsu = (fsutil file queryfileid "$idFile" 2>&1 | Out-String)
$idx = if ($fsu -match '0x([0-9a-fA-F]{32})') { $Matches[1].Substring(16).ToUpper() } else { '?' }
Check ($id -eq "$($vol):$idx") "identity $id == vol $vol + fsutil file id $idx"
$hl = "$Work\hardlink_test.bin"; if (Test-Path -LiteralPath $hl) { Remove-Item -LiteralPath $hl }
Copy-Item -LiteralPath "$Source\steam_appid.txt" "$Work\hardlink_src.txt" -Force
New-Item -ItemType HardLink -Path $hl -Target "$Work\hardlink_src.txt" | Out-Null
$a1 = Invoke-Launcher fileid, "$Work\hardlink_src.txt"; $a2 = Invoke-Launcher fileid, $hl; $a3 = Invoke-Launcher fileid, $idFile
Check ($a1 -eq $a2 -and $a1 -ne $a3) "a hard link has its file's identity, another file does not ($a1 / $a2 / $a3)"
Remove-Item -LiteralPath $hl, "$Work\hardlink_src.txt"
# a drive-root protected folder on ANOTHER volume must not refuse this one (the old layout bug matched every drive root)
$otherRoot = (Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Root -ne "$($Work.Substring(0, 2))\" -and (Test-Path -LiteralPath $_.Root) } | Select-Object -First 1).Root
$startArgs = @('start-check', $G, '00')   # PLAY's start check: the guard runs first; exit 10 = guard passed, hash refused
if ($otherRoot) {
    $o = Invoke-LauncherEnv @{ SHEXP_PROTECT = $otherRoot } @('check', "$Work\ok_folder\file.txt")
    Check ($lastExit -eq 0) "launcher: protecting the root $otherRoot of another volume leaves $($Work.Substring(0, 2)) usable ($o)"
    $o = Invoke-LauncherEnv @{ SHEXP_PROTECT = $otherRoot } $startArgs
    Check ($lastExit -eq 10) "PLAY's start check: the same (exit $lastExit)"
} else { 'note: no second volume for the drive-root check' }
$missing = [char[]](90..70) | ForEach-Object { "$($_):\" } | Where-Object { -not (Test-Path -LiteralPath $_) } | Select-Object -First 1
foreach ($c in @(@{ v = ''; what = 'an empty-but-set SHEXP_PROTECT' }, @{ v = "$($missing)protected_x"; what = "a protected folder on a missing drive ($missing)" })) {
    $o = Invoke-LauncherEnv @{ SHEXP_PROTECT = $c.v } @('check', "$Work\ok_folder\file.txt")
    Check ($lastExit -eq 3) "launcher: $($c.what) protects everything (exit $lastExit)"
    $o = Invoke-LauncherEnv @{ SHEXP_PROTECT = $c.v } $startArgs
    Check ($lastExit -eq 3) "PLAY's start check: $($c.what) protects everything (exit $lastExit)"
}

"== Steam discovery (fake Steam folders)"
$lib2 = "$Work\lib2"
New-Item -ItemType Directory -Force "$Work\steamfake\steamapps", "$lib2\steamapps\common\Stonehearth\x64", "$Work\steamold\steamapps" | Out-Null
Set-Content "$lib2\steamapps\common\Stonehearth\x64\Stonehearth.exe" 'x'
Set-Content "$lib2\steamapps\appmanifest_253250.acf" "`"AppState`"`r`n{`r`n`t`"appid`"`t`t`"253250`"`r`n`t`"installdir`"`t`t`"Stonehearth`"`r`n`t`"buildid`"`t`t`"3480711`"`r`n}`r`n"
$e = { param($p) $p.Replace('\', '\\') }
Set-Content "$Work\steamfake\steamapps\libraryfolders.vdf" ("`"libraryfolders`"`r`n{`r`n`t`"0`"`r`n`t{`r`n`t`t`"path`"`t`t`"$(& $e "$Work\steamfake")`"`r`n`t`t`"apps`"`r`n`t`t{`r`n`t`t`t`"228980`"`t`t`"1`"`r`n`t`t}`r`n`t}`r`n" +
    "`t`"1`"`r`n`t{`r`n`t`t`"path`"`t`t`"$(& $e $lib2)`"`r`n`t`t`"apps`"`r`n`t`t{`r`n`t`t`t`"253250`"`t`t`"123`"`r`n`t`t}`r`n`t}`r`n}`r`n")
Set-Content "$Work\steamold\steamapps\libraryfolders.vdf" "`"LibraryFolders`"`r`n{`r`n`t`"TimeNextStatsReport`"`t`t`"1`"`r`n`t`"ContentStatsID`"`t`t`"-1`"`r`n`t`"1`"`t`t`"$(& $e $lib2)`"`r`n}`r`n"
foreach ($s in "$Work\steamfake", "$Work\steamold") {
    $o = Invoke-Launcher find, '--steam', $s
    Check ($o -match [regex]::Escape("game: $lib2\steamapps\common\Stonehearth (build 3480711)")) "found the game through $(Split-Path $s -Leaf)\libraryfolders.vdf"
}

"== install"
$t0 = Get-Date
$o = Invoke-Launcher install, '--game', $G, '--payload', $P1
Check ($lastExit -eq 0) "install exit 0 ($([int]((Get-Date) - $t0).TotalSeconds) s)"
if ($lastExit -ne 0) { $o }
$o = Invoke-Launcher status, '--game', $G
$o
Check ($o -match 'mods\\stonehearth\.smod: Ours' -and $o -match 'x64\\lua-5\.1\.5\.dll: Ours' -and $o -match 'x64\\libeay32\.dll: Ours' -and $o -notmatch 'wanted') 'status: all managed files as wanted'
Check (Test-Path "$G\x64\stonehearth_expanded\stonehearth_expanded.dll") 'hook installed in x64\stonehearth_expanded'
Check ((Test-Path "$G\mods\stonehearth_expanded_ace\manifest.json") -and (Sha "$G\mods\stonehearth_expanded_ace\manifest.json") -eq (Sha "$Repo\mods\stonehearth_expanded_ace\manifest.json")) 'the ACE fixes mod installed in mods\stonehearth_expanded_ace (Expanded mode)'
Check (Test-Path "$G\stonehearth_expanded\payload\payload.json") 'payload copied into stonehearth_expanded\payload'
Check ((Test-Path "$G\stonehearth_expanded\payload\THIRD_PARTY_NOTICES.txt") -and (Test-Path "$G\stonehearth_expanded\payload\LICENSE.txt")) 'the licence notices and our LICENSE installed with it (stonehearth_expanded\payload)'
Check ((Sha "$G\x64\lua-5.1.5.dll") -eq (Sha $Lua)) 'our Lua DLL in place'
Check (-not (Get-Item "$G\x64\stonehearth_expanded\features.ini" -Stream * | Where-Object Stream -eq 'Zone.Identifier')) 'no Mark of the Web on installed files'
# user 2026-11-23: x64\Stonehearth.exe stays byte for byte stock (Steam's Play and Play without Expanded run it); the
# lower-memory edit is a copy, x64\Stonehearth_Expanded.exe, which only PLAY starts
$exeStockSha = $stockSha['x64\Stonehearth.exe']
Check ($o -match 'x64\\Stonehearth\.exe: Stock' -and (Sha "$G\x64\Stonehearth.exe") -eq $exeStockSha) 'x64\Stonehearth.exe stays byte for byte stock after the install'
$CopyOn = $o -match 'exe copy: x64\\Stonehearth_Expanded\.exe ok, PLAY starts the copy'
$Copy = "$G\x64\Stonehearth_Expanded.exe"
# our icon (user, beta 2): the copy carries it as GLFW_ICON (the group the game window loads), the launcher
# as their Win32 icon; each checked here with an own reader against assets\logo\stonehearth_expanded.ico, byte for byte
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class ShexpIconRead {
    [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr LoadLibraryExW(string f, IntPtr h, uint fl);
    [DllImport("kernel32")] static extern bool FreeLibrary(IntPtr h);
    [DllImport("kernel32", EntryPoint = "FindResourceExW")] static extern IntPtr FindById(IntPtr m, IntPtr t, IntPtr n, ushort l);
    [DllImport("kernel32", EntryPoint = "FindResourceExW", CharSet = CharSet.Unicode)] static extern IntPtr FindByName(IntPtr m, IntPtr t, string n, ushort l);
    [DllImport("kernel32")] static extern uint SizeofResource(IntPtr m, IntPtr r);
    [DllImport("kernel32")] static extern IntPtr LoadResource(IntPtr m, IntPtr r);
    [DllImport("kernel32")] static extern IntPtr LockResource(IntPtr r);
    public static byte[] Read(string file, int type, string name, ushort lang) {
        IntPtr m = LoadLibraryExW(file, IntPtr.Zero, 0x22); if (m == IntPtr.Zero) return null;
        try {
            IntPtr r = name.StartsWith("#") ? FindById(m, (IntPtr)type, (IntPtr)int.Parse(name.Substring(1)), lang) : FindByName(m, (IntPtr)type, name, lang);
            if (r == IntPtr.Zero) return null;
            byte[] b = new byte[SizeofResource(m, r)]; Marshal.Copy(LockResource(LoadResource(m, r)), b, 0, b.Length); return b;
        } finally { FreeLibrary(m); }
    }
}
'@
$IcoFile = "$Repo\assets\logo\stonehearth_expanded.ico"
function IconMatches([string] $exe, [string] $group, [int] $lang) {
    $ico = [IO.File]::ReadAllBytes($IcoFile); $cnt = [BitConverter]::ToUInt16($ico, 4)
    $grp = [ShexpIconRead]::Read($exe, 14, $group, $lang)
    if (-not $grp -or $grp.Length -ne 6 + 14 * $cnt) { return $false }
    for ($k = 0; $k -lt $cnt; $k++) {
        $ie = 6 + 16 * $k; $ge = 6 + 14 * $k
        for ($b = 0; $b -lt 12; $b++) { if ($ico[$ie + $b] -ne $grp[$ge + $b]) { return $false } }   # size, colours, planes, bits, length
        $len = [BitConverter]::ToUInt32($ico, $ie + 8); $off = [BitConverter]::ToUInt32($ico, $ie + 12)
        $img = [ShexpIconRead]::Read($exe, 3, "#$([BitConverter]::ToUInt16($grp, $ge + 12))", $lang)
        if (-not $img -or $img.Length -ne $len) { return $false }
        for ($b = 0; $b -lt $len; $b += 97) { if ($img[$b] -ne $ico[$off + $b]) { return $false } }
        if ($img[$len - 1] -ne $ico[$off + $len - 1]) { return $false }
    }
    return $true
}
$BuildDir = Split-Path $Exe
Check (IconMatches "$BuildDir\StonehearthExpanded.exe" '#32512' 0) 'the launcher exe has Stonehearth Expanded''s icon (Explorer, the desktop shortcut, the window)'
# the game window's icon file (the hook sets it with WM_SETICON from next to itself; window_icon=1, the CEF chat's part)
Check ((Sha "$G\x64\stonehearth_expanded\stonehearth_expanded.ico") -eq (Sha $IcoFile)) 'the payload put the game window''s icon next to the hook (x64\stonehearth_expanded\stonehearth_expanded.ico, as the .ico)'
if ($CopyOn) {
    # the expected copy: tools\segheap.ps1 -Make (the manifest edit, as the dev tool makes it) + our icon (ExeIcon.Apply)
    $refBase = "$Work\segheap_ref_base.exe"; $ref = "$Work\segheap_ref.exe"
    foreach ($f in $refBase, $ref) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f } }
    (Native 'powershell' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$Repo\tools\segheap.ps1", '-Make', $refBase, '-From', "$Source\x64\Stonehearth.exe")) -split "`n" | Select-Object -Last 1
    Copy-Item -LiteralPath $refBase -Destination $ref
    $LauncherAsm = [Reflection.Assembly]::LoadFrom($Exe)
    [void]$LauncherAsm.GetType('ShExp.ExeIcon').GetMethod('Apply').Invoke($null, @($ref))
    Check ((Test-Path $ref) -and (Sha $Copy) -eq (Sha $ref)) 'the lower-memory copy x64\Stonehearth_Expanded.exe == tools\segheap.ps1 -Make from the same stock exe + our icon'
    Check ((IconMatches $Copy 'GLFW_ICON' 1033) -and -not (IconMatches "$G\x64\Stonehearth.exe" 'GLFW_ICON' 1033) -and (Sha "$G\x64\Stonehearth.exe") -eq $exeStockSha) 'the copy carries our icon as GLFW_ICON (the game window''s), x64\Stonehearth.exe keeps the stock one, byte for byte'
    Check (@([ShexpIconRead]::Read($refBase, 14, 'GLFW_ICON', 1033)).Count -gt 0 -and -not (IconMatches $refBase 'GLFW_ICON' 1033)) '(the dev tool''s copy alone keeps the stock icon: the icon is the launcher''s step)'
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_NO_GAME = '1' } @('play', '--game', $G)   # NO_GAME: nothing is started
    Check ($lastExit -eq 0 -and $o -match 'TEST: the game would start now \(Expanded\) with x64\\Stonehearth_Expanded\.exe') "PLAY starts the copy, with the hook ($(($o -split "`n" | Select-String 'TEST:').Line -join ' '))"
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_NO_GAME = '1' } @('playstock', '--game', $G)
    Check ($lastExit -eq 0 -and $o -match 'TEST: the game would start now \(vanilla\) with x64\\Stonehearth\.exe' -and (AllStock)) "Play without Expanded starts the stock original ($(($o -split "`n" | Select-String 'TEST:').Line -join ' '))"
    $o = Invoke-Launcher expanded, '--game', $G
    # a changed copy (a damaged download, a tool that patched it) is named by status and remade at the next start
    $cb = [IO.File]::ReadAllBytes($Copy); $cb[$cb.Length - 1] = $cb[$cb.Length - 1] -bxor 1; [IO.File]::WriteAllBytes($Copy, $cb)
    $o = Invoke-Launcher status, '--game', $G
    Check ($o -match 'exe copy: x64\\Stonehearth_Expanded\.exe CHANGED') 'status: a changed copy is named'
    $o = Invoke-Launcher expanded, '--game', $G
    Check ($lastExit -eq 0 -and (Sha $Copy) -eq (Sha $ref) -and (Sha "$G\x64\Stonehearth.exe") -eq $exeStockSha) 'the next start remade the changed copy (the original stayed stock)'
    Remove-Item -LiteralPath $Copy
    $o = Invoke-Launcher expanded, '--game', $G
    Check ($lastExit -eq 0 -and (Sha $Copy) -eq (Sha $ref)) 'a deleted copy is made again at the next start'
    # an update from beta 1: its copy has no icon and install.json no ExeCopyFormat; the next start makes it again with ours
    $jp1 = "$G\stonehearth_expanded\install.json"
    function SetJournalCopy([string] $sha, [int] $format) {
        $t = [IO.File]::ReadAllText($jp1)
        $t = [regex]::Replace($t, '"ExeCopySha":\s*"[0-9A-Fa-f]+"', ('"ExeCopySha": "' + $sha + '"'))
        $t = [regex]::Replace($t, '"ExeCopyFormat":\s*\d+', ('"ExeCopyFormat": ' + $format))
        [IO.File]::WriteAllText($jp1, $t); Copy-Item -LiteralPath $jp1 -Destination "$jp1.bak" -Force
    }
    Copy-Item -LiteralPath $refBase -Destination $Copy -Force; SetJournalCopy (Sha $refBase) 0
    $o = Invoke-Launcher expanded, '--game', $G
    Check ($lastExit -eq 0 -and (Sha $Copy) -eq (Sha $ref) -and [IO.File]::ReadAllText($jp1) -match '"ExeCopyFormat":\s*2') 'a copy from beta 1 (no icon, no format in install.json) is made again with our icon at the next start'
    # a copy whose icon edit failed once (format recorded, no icon): kept by a start, made again by Repair
    Copy-Item -LiteralPath $refBase -Destination $Copy -Force; SetJournalCopy (Sha $refBase) 2
    $o = Invoke-Launcher expanded, '--game', $G
    Check ($lastExit -eq 0 -and (Sha $Copy) -eq (Sha $refBase)) '(a copy without the icon but of the current format: a start keeps it)'
    $o = Invoke-Launcher repair, '--game', $G
    Check ($lastExit -eq 0 -and (Sha $Copy) -eq (Sha $ref) -and (Sha "$G\x64\Stonehearth.exe") -eq $exeStockSha) "Repair makes it again with our icon ($(($o -split "`n")[-1]))"
} else { "note: segment heap not applied on this PC ($(($o -split "`n" | Select-String 'segment heap|exe copy').Line -join '; '))" }

"== Steam's launch option: Set it for me / Remove (user 2026-11-23; FIXTURES only: SHEXP_TEST_STEAM_DIR, never the real Steam)"
# accounts: 101 Stonehearth, no options (LF); 202 options of its own with quotes (CRLF); 303 no Stonehearth; 404 another tool
# wraps the game already; 505 a broken file. SHEXP_TEST_STEAM_RUNNING stands in for Steam's process.
$SF = "$Work\steam_lo"; RemoveScratch $SF
$vdfOf = { param([string] $nl, [string[]] $appInner) (@('"UserLocalConfigStore"', '{', "`t`"Software`"", "`t{", "`t`t`"Valve`"", "`t`t{", "`t`t`t`"Steam`"", "`t`t`t{",
            "`t`t`t`t`"apps`"", "`t`t`t`t{") + $appInner + @("`t`t`t`t`t`"570`"", "`t`t`t`t`t{", "`t`t`t`t`t`t`"LaunchOptions`"`t`t`"-novid`"", "`t`t`t`t`t}",
            "`t`t`t`t}", "`t`t`t}", "`t`t}", "`t}", "`t`"friends`"", "`t{", "`t`t`"x`"`t`t`"y`"", "`t}", '}')) -join $nl }
$appBlock = { param([string] $line) @("`t`t`t`t`t`"253250`"", "`t`t`t`t`t{", "`t`t`t`t`t`t`"LastPlayed`"`t`t`"1700000000`"") + $(if ($line) { @($line) } else { @() }) + @("`t`t`t`t`t}") }
$LO = [ordered]@{
    '101' = (& $vdfOf "`n" (& $appBlock $null)) + "`n"
    '202' = (& $vdfOf "`r`n" (& $appBlock "`t`t`t`t`t`t`"LaunchOptions`"`t`t`"-windowed \`"-x=a b\`"`"")) + "`r`n"
    '303' = (& $vdfOf "`n" @()) + "`n"
    '404' = (& $vdfOf "`n" (& $appBlock "`t`t`t`t`t`t`"LaunchOptions`"`t`t`"\`"C:\\Tools\\other.exe\`" %command%`"")) + "`n"
    '505' = ((& $vdfOf "`n" (& $appBlock $null)) -replace '\}\s*$', '') + "`n"   # the last closing brace missing
    # Stonehearth's block on ONE line (its closing brace not on a line of its own): Set adds the key before the brace,
    # Remove puts the original bytes back (check run 2026-11-23: the key-only removal left a newline there)
    '606' = (& $vdfOf "`n" @("`t`t`t`t`t`"253250`"`t{ `"LastPlayed`"`t`"1700000000`" }")) + "`n"
}
foreach ($id in $LO.Keys) { [void][IO.Directory]::CreateDirectory("$SF\userdata\$id\config"); [IO.File]::WriteAllText("$SF\userdata\$id\config\localconfig.vdf", $LO[$id], (New-Object Text.UTF8Encoding($false))) }
$loOrig = @{}; foreach ($id in $LO.Keys) { $loOrig[$id] = Sha "$SF\userdata\$id\config\localconfig.vdf" }
function LoSame([string[]] $ids) { @($ids | Where-Object { (Sha "$SF\userdata\$_\config\localconfig.vdf") -ne $loOrig[$_] }).Count -eq 0 }
function LoText([string] $id) { [IO.File]::ReadAllText("$SF\userdata\$id\config\localconfig.vdf") }
function LoBaks { @(Get-ChildItem -LiteralPath $SF -Recurse -Filter 'localconfig.vdf.shexp_*.bak') }
function VEsc([string] $v) { $v.Replace('\', '\\').Replace('"', '\"') }
$loRun = @{ SHEXP_TEST_STEAM_DIR = $SF; SHEXP_TEST_STEAM_RUNNING = '1' }; $loIdle = @{ SHEXP_TEST_STEAM_DIR = $SF; SHEXP_TEST_STEAM_RUNNING = '0' }
$loOurs = "`"$G\stonehearth_expanded\StonehearthExpanded.exe`" %command%"
# the escaped values as variables: a "...$(f "..`"..")..." string loses its inner quotes in PowerShell 5.1 (the outer
# string's backticks are applied first; check run 2026-11-23)
$q101 = VEsc $loOurs; $q202 = VEsc ($loOurs + ' -windowed "-x=a b"')
$o = Invoke-LauncherEnv $loRun @('launch-option', 'status', '--game', $G)
Check ($lastExit -eq 0 -and $o -match 'account 101: none' -and $o -match 'account 606: none' -and $o -match "account 202: options '-windowed `"-x=a b`"'" -and $o -match 'account 303: no_app' -and $o -match 'account 404: other' -and $o -match 'account 505: unreadable' -and $o -match 'status: set by something else') "status reads every account: none / options / no Stonehearth / another tool / unreadable ($(($o -split "`n" | Where-Object { $_ -match '^status' })))"
$o = Invoke-LauncherEnv $loRun @('launch-option', 'set', '--game', $G)
Check ($lastExit -eq 1 -and $o -match 'Steam is running' -and (LoSame @('101', '202', '303', '404', '505', '606')) -and (LoBaks).Count -eq 0) 'Steam running: refused, nothing written, no copy made'
$o = Invoke-LauncherEnv $loIdle @('launch-option', 'set', '--game', $G)
Check ($lastExit -eq 0 -and $o -match 'Account 101: set' -and $o -match 'Account 202: set' -and $o -match 'Account 606: set' -and $o -match 'Account 404: another tool already wraps the game' -and $o -match 'Account 505: its Steam settings could not be read' -and $o -notmatch 'Account 303') "set: 101 and 202 set, 404 (another wrapper) and 505 (broken) refused with the reason, 303 not mentioned ($(($o -split "`n" | Where-Object { $_ -match '^status' })))"
$l101 = "`t`t`t`t`t`t`"LaunchOptions`"`t`t`"$q101`"`n"
Check ((LoText '101').Contains($l101) -and (LoText '101').Replace($l101, '') -eq $LO['101']) '101: exactly one line added in Stonehearth''s block, every other byte as before'
Check ((LoText '202') -eq $LO['202'].Replace("`"-windowed \`"-x=a b\`"`"", "`"$q202`"")) '202: only the value changed (the player''s options kept after %command%, quotes escaped, CRLF kept)'
Check ((LoText '606').Contains("`t`"LaunchOptions`"`t`t`"$q101`"") -and (LoText '606').Replace("`n`t`"LaunchOptions`"`t`t`"$q101`"`n", '') -eq $LO['606']) '606 (block on one line): the key added on its own line before the closing brace, nothing else changed'
Check (LoSame @('303', '404', '505')) '303 / 404 / 505 untouched'
$baks = LoBaks
Check ($baks.Count -eq 3 -and @($baks | Where-Object { (Sha $_.FullName) -eq $loOrig[$_.Directory.Parent.Name] }).Count -eq 3) "a copy of each changed file next to it, equal to the original ($($baks.Count))"
Check ((Test-Path "$G\stonehearth_expanded\steam_launch_option.json") -and (Invoke-LauncherEnv $loIdle @('launch-option', 'status', '--game', $G)) -match 'status: set for some accounts') 'the change is recorded in stonehearth_expanded\steam_launch_option.json; status: set for some accounts'
$o = Invoke-LauncherEnv $loRun @('launch-option', 'remove', '--game', $G)
Check ($lastExit -eq 1 -and $o -match 'Steam is running' -and (LoText '101').Contains($l101)) 'remove while Steam runs: refused, nothing changed'
# the player changed 202 by hand since: Remove leaves it and says so; 101 goes back byte for byte
$t202 = LoText '202'; Check ($t202.Contains("`"$q202`"")) '(the test''s own edit of 202 finds the value)'
[IO.File]::WriteAllText("$SF\userdata\202\config\localconfig.vdf", $t202.Replace("`"$q202`"", '"-changed"'), (New-Object Text.UTF8Encoding($false)))
$o = Invoke-LauncherEnv $loIdle @('launch-option', 'remove', '--game', $G)
Check ($lastExit -eq 0 -and $o -match 'Account 101: put back' -and $o -match 'Account 606: put back' -and $o -match 'Account 202: the launch option was changed since' -and (LoSame @('101', '606')) -and (LoText '202') -match '"-changed"') "remove: 101 and 606 (block on one line) byte for byte as before; 202 (changed since) left as it is and named"
Check (-not (Test-Path "$G\stonehearth_expanded\steam_launch_option.json")) 'the record is gone after Remove'
# security review 2026-11-23: the copies were never removed. Now every copy of ours goes with a put back; an account left as
# it is (202, changed since) keeps its copy from before Set
# ($loCopyOwners, not $bk: PowerShell's names ignore case, and $BK is the backups folder)
$loCopyOwners = @(LoBaks | ForEach-Object { $_.Directory.Parent.Name })
Check (@($loCopyOwners | Where-Object { $_ -in '101', '606' }).Count -eq 0 -and @($loCopyOwners | Where-Object { $_ -eq '202' }).Count -eq 1 -and $o -match "Account 101: put back[^\r\n]*the launcher's (copy|\d+ copies) of the file removed") "remove: the launcher's copies of 101 and 606 removed, 202 (left as it is) keeps its copy ($(($loCopyOwners | Sort-Object) -join ', '))"
[IO.File]::WriteAllText("$SF\userdata\202\config\localconfig.vdf", $LO['202'], (New-Object Text.UTF8Encoding($false)))
# a dev build never writes into the registry's real Steam folder: SHEXP_TEST_REAL_STEAM_DIR stands in for it (a fixture),
# so the refusal is proven without pointing anything at the real Steam
$o = Invoke-LauncherEnv @{ SHEXP_TEST_STEAM_DIR = $SF; SHEXP_TEST_STEAM_RUNNING = '0'; SHEXP_TEST_REAL_STEAM_DIR = $SF } @('launch-option', 'set', '--game', $G)
Check ($lastExit -eq 3 -and $o -match 'refusing to write into the real Steam folder' -and (LoSame @('101', '202', '303', '404', '505', '606'))) "a dev build refuses the real Steam folder (stand-in): GUARD, nothing written ($(($o -split "`n")[0]))"
Get-ChildItem -LiteralPath $SF -Recurse -Filter 'localconfig.vdf.shexp_*.bak' | Remove-Item

"== security review 2026-11-23 L2: steam_launch_option.json names only Steam's own settings files (a crafted record)"
# a record that, trusted, would make Remove copy one file over another outside Steam: the hashes match, so without the
# check RestoreOriginal would copy the 'original' over the canary
$cv = "$Work\l2_canary.vdf"; $cs = "$Work\l2_source.vdf"
[IO.File]::WriteAllText($cv, (& $vdfOf "`n" (& $appBlock "`t`t`t`t`t`t`"LaunchOptions`"`t`t`"$q101`"")) + "`n", (New-Object Text.UTF8Encoding($false)))
[IO.File]::WriteAllText($cs, 'must never be copied anywhere', (New-Object Text.UTF8Encoding($false)))
$canBefore = Sha $cv; $srcBefore = Sha $cs
$crafted = @(
    @{ File = $cv; Account = '999'; HadKey = $false; Previous = $null; Ours = $loOurs; Backup = $cs; When = 'x'; WrittenSha = $canBefore; OriginalSha = $srcBefore },
    @{ File = "$SF\userdata\101\config\..\..\..\..\l2_canary.vdf"; Account = '998'; HadKey = $false; Previous = $null; Ours = $loOurs; Backup = $cs; When = 'x'; WrittenSha = $canBefore; OriginalSha = $srcBefore },
    @{ File = "$SF\userdata\101\config\localconfig.vdf"; Account = '101'; HadKey = $false; Previous = $null; Ours = $loOurs; Backup = $cs; When = 'x'; WrittenSha = 'a'; OriginalSha = 'b' })
[IO.File]::WriteAllText("$G\stonehearth_expanded\steam_launch_option.json", (@{ Changes = $crafted } | ConvertTo-Json -Depth 4))
$o = Invoke-LauncherEnv $loIdle @('launch-option', 'remove', '--game', $G)
$ign = @($o -split "`n" | Where-Object { $_ -match 'A recorded launch option change was ignored' })
Check ($lastExit -eq 0 -and $ign.Count -eq 3 -and (Sha $cv) -eq $canBefore -and (Sha $cs) -eq $srcBefore -and (LoSame @('101', '202', '303', '404', '505', '606'))) "a file outside Steam's userdata, a path that climbs out of it, and a copy that is not ours: all ignored, nothing read or written ($($ign.Count) named)"
Check ($o -match 'not a Steam settings file of this PC' -and $o -match 'its copy is not one Stonehearth Expanded makes' -and -not (Test-Path "$G\stonehearth_expanded\steam_launch_option.json")) 'the reasons are named, and the crafted record is gone'
Remove-Item -LiteralPath $cv, $cs

"== security review 2026-11-23 M2: started as administrator (SHEXP_TEST_ELEVATED=1, a dev-build stand-in) only installs, repairs, uninstalls"
$elev = @{ SHEXP_TEST_ELEVATED = '1'; SHEXP_TEST_NO_GAME = '1'; SHEXP_TEST_STEAM_DIR = $SF; SHEXP_TEST_STEAM_RUNNING = '0' }
$stBefore = Invoke-Launcher status, '--game', $G
foreach ($cmd in 'play', 'playstock') {
    $o = Invoke-LauncherEnv $elev @($cmd, '--game', $G)
    Check ($lastExit -eq 1 -and $o -match 'running as administrator' -and $o -match 'start it normally to play' -and $o -notmatch 'TEST: the game would start') "elevated: $cmd refused with the reason, nothing started (exit $lastExit)"
}
Check ((Invoke-Launcher status, '--game', $G) -eq $stBefore) 'elevated: nothing was switched (status as before)'
$o = Invoke-LauncherEnv $elev @('launch-option', 'set', '--game', $G)
Check ($lastExit -eq 1 -and $o -match 'running as administrator' -and (LoSame @('101', '202', '303', '404', '505', '606')) -and (LoBaks).Count -eq 0) 'elevated: Set it for me refused, Steam''s settings untouched'
$o = Invoke-LauncherEnv $elev @('repair', '--game', $G)
Check ($lastExit -eq 0) "elevated: Repair still works ($(($o -split "`n")[-1]))"
$o = Invoke-LauncherEnv @{ SHEXP_TEST_ELEVATED = '0'; SHEXP_TEST_NO_GAME = '1' } @('play', '--game', $G)
Check ($lastExit -eq 0 -and $o -match 'TEST: the game would start now') 'not elevated: PLAY as before'
# beta 3 security re-check: as administrator the installed launcher's uninstall runs no clean-up copy (it would run
# elevated from TEMP, which every program of the player can write to); the folder stays and the message names it.
# (the method itself, in a child PowerShell: only the elevated branch, which starts nothing)
$selfRm = "$Work\selfrm_probe\stonehearth_expanded"; RemoveScratch (Split-Path $selfRm); [void][IO.Directory]::CreateDirectory($selfRm)
$probeFile = "$Work\selfrm_probe.ps1"
Set-Content -LiteralPath $probeFile -Encoding utf8 -Value @'
param([string] $exe, [string] $sh)
$env:SHEXP_TEST_ELEVATED = '1'
$t = [Reflection.Assembly]::LoadFile($exe).GetType('ShExp.AppContext_', $true)
$r = $t.GetMethod('ScheduleSelfRemoval').Invoke($null, [object[]]@($sh, $false))
"note: $r"
'@
$o = (& powershell -NoProfile -ExecutionPolicy Bypass -File $probeFile -exe $Exe -sh $selfRm 2>&1 | Out-String).Trim()
Check ($o -match 'note: The launcher ran as administrator' -and $o -match [regex]::Escape($selfRm) -and (Test-Path -LiteralPath $selfRm)) "elevated: the installed launcher's uninstall leaves its folder to the player, no clean-up copy from TEMP ($(($o -split "`n")[0]))"
# Windows' own programs by full path (SysExe): a bare name is looked up in the launcher's folder first
$bare = @(Select-String -Path "$Repo\launcher\src\*.cs" -Pattern '(Process\.Start|ProcessStartInfo)\(\s*"(explorer|notepad|cmd)\.exe"' | ForEach-Object { "$($_.Filename):$($_.LineNumber)" })
Check ($bare.Count -eq 0) "Explorer, Notepad and cmd are started by full path, not by bare name$(if ($bare.Count) { ': ' + ($bare -join ', ') })"

"== no remote-thread injection in anything we build (beta 3 A2: Defender removed the old starter as Behavior:Win32/DefenseEvasion.A!ml)"
# tools\check_no_injection.ps1 (also a release step): PE imports and, in our own binaries, the names as strings
Check (-not (Test-Path -LiteralPath "$Bin\shexp_start.exe") -and -not (Test-Path -LiteralPath "$G\stonehearth_expanded\shexp_start.exe")) 'no shexp_start.exe in the launcher build or the install (the launcher starts the game itself)'
# The UI host as it ships: Chromium's three DLLs are allowed only in a payload's / an install's x64\stonehearth_expanded\uihost
# (pinned, beta 4 re-check O2) and, with the CEF distribution at hand, only byte for byte its Release files. A
# payload-shaped folder (files\x64\stonehearth_expanded\uihost) of the UI host build stands in for it, made of hard links to the
# build's PE files (read only here; no copy of its ~300 MB; a copy when the scratch folder is on another drive).
$UiBuild = "$(Split-Path $Hook)\uihost"
$UL = "$Work\uihost_layout"; RemoveScratch $UL
$ULH = "$UL\files\x64\stonehearth_expanded\uihost"; [void][IO.Directory]::CreateDirectory($ULH)
$uiPe = @(Get-ChildItem -LiteralPath $UiBuild -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.dll', '.exe' })   # (-Include is ignored with -LiteralPath)
foreach ($f in $uiPe) {
    $dst = Join-Path $ULH $f.FullName.Substring($UiBuild.Length + 1); [void][IO.Directory]::CreateDirectory((Split-Path $dst))
    try { New-Item -ItemType HardLink -Path $dst -Target $f.FullName -ErrorAction Stop | Out-Null } catch { Copy-Item -LiteralPath $f.FullName -Destination $dst }
}
$cefRel = @(Get-ChildItem -LiteralPath (Join-Path (Split-Path (Split-Path (Split-Path $Hook))) 'third_party\cef_156\sdk') -Directory -Filter 'cef_binary_*' -ErrorAction SilentlyContinue | Select-Object -First 1 | ForEach-Object { "$($_.FullName)\Release" })
$pinArgs = @(if ($cefRel.Count -and (Test-Path -LiteralPath $cefRel[0])) { '-AllowFrom'; $cefRel[0] })
$o = (& powershell -NoProfile -ExecutionPolicy Bypass -File "$Repo\tools\check_no_injection.ps1" -Dir "$Bin;$P1;$P2;$UL" @pinArgs 2>&1 | Out-String).Trim()
$niExit = $LASTEXITCODE
Check ($niExit -eq 0 -and $o -match ' 0 with injection functions' -and $uiPe.Count -gt 0) "the launcher, both payloads and the UI host ($($uiPe.Count) PE files, in its payload place): no injection functions in our binaries ($(($o -split "`n")[-1]); Chromium's DLLs $(if ($pinArgs.Count) { 'byte for byte the CEF distribution''s' } else { 'by name and place only: no CEF distribution here' }))"
$o -split "`r?`n" | Where-Object { $_ -match '^(allowed third-party|FAIL|UNREADABLE)' } | ForEach-Object { "  $_" }
# the pinning holds: the same DLLs in the build folder (not a uihost place) are refused, and so is a changed copy in
# the right place (not the distribution's bytes)
$o = (& powershell -NoProfile -ExecutionPolicy Bypass -File "$Repo\tools\check_no_injection.ps1" -Dir $UiBuild 2>&1 | Out-String).Trim()
$outside = @($o -split "`r?`n" | Where-Object { $_ -match '^FAIL  .*\(an allowed name outside \.\.\.\\x64\\stonehearth_expanded\\uihost\)' })
Check ($LASTEXITCODE -eq 1 -and $outside.Count -ge 1) "Chromium's DLLs outside a uihost folder are refused ($($outside.Count) in the UI host build folder)"
if ($pinArgs.Count) {
    $UiChanged = "$Work\uihost_changed"; RemoveScratch $UiChanged; $UiChangedHost = "$UiChanged\files\x64\stonehearth_expanded\uihost"; [void][IO.Directory]::CreateDirectory($UiChangedHost)
    $ce = @($uiPe | Where-Object { $_.Name -eq 'chrome_elf.dll' })
    if ($ce.Count) {
        Copy-Item -LiteralPath $ce[0].FullName -Destination "$UiChangedHost\chrome_elf.dll"   # a COPY (never write through a hard link)
        $cb = [IO.File]::ReadAllBytes("$UiChangedHost\chrome_elf.dll"); $cb[$cb.Length - 1] = $cb[$cb.Length - 1] -bxor 1; [IO.File]::WriteAllBytes("$UiChangedHost\chrome_elf.dll", $cb)
        $o = (& powershell -NoProfile -ExecutionPolicy Bypass -File "$Repo\tools\check_no_injection.ps1" -Dir $UiChanged @pinArgs 2>&1 | Out-String).Trim()
        Check ($LASTEXITCODE -eq 1 -and $o -match 'FAIL  .*chrome_elf\.dll \(an allowed name, but not the -AllowFrom file') 'a changed chrome_elf.dll in its uihost place is refused (not the CEF distribution''s bytes)'
    } else { "SKIP  the changed-copy check (no chrome_elf.dll in $UiBuild)" }
    RemoveScratch $UiChanged
} else { "SKIP  the changed-copy check (no CEF distribution next to the hook build)" }
RemoveScratch $UL
$devInj = Join-Path (Split-Path $Hook) 'stonehearth_expanded_inject.exe'   # the dev injector (bench scripts only, never shipped): must be caught
if (Test-Path -LiteralPath $devInj) {
    $NI = "$Work\no_inject_probe"; RemoveScratch $NI; [void][IO.Directory]::CreateDirectory($NI); Copy-Item -LiteralPath $devInj -Destination "$NI\stonehearth_expanded_inject.exe"
    $o = (& powershell -NoProfile -ExecutionPolicy Bypass -File "$Repo\tools\check_no_injection.ps1" -Dir $NI -Own 'stonehearth_expanded_inject.exe' 2>&1 | Out-String).Trim()
    Check ($LASTEXITCODE -eq 1 -and $o -match 'FAIL  stonehearth_expanded_inject\.exe \(ours\): .*CreateRemoteThread' -and $o -match 'WriteProcessMemory' -and $o -match 'VirtualAllocEx') 'the check catches an injector (the dev stonehearth_expanded_inject.exe: CreateRemoteThread, WriteProcessMemory, VirtualAllocEx)'
    RemoveScratch $NI
} else { "SKIP  the check against the dev injector (no $devInj)" }
"== Discord presence (the window's card, --cli discord; dev builds: SHEXP_TEST_DISCORD_PIPE = a fake Discord, never the real one)"
Add-Type -Path "$PSScriptRoot\FakeDiscord.cs"
$fpre = "shexp-launcher-fake-discord-$PID-"
$fd = New-Object ShexpFakeDiscord ("$($fpre)0")
function DiscordRun([hashtable] $envs, [string[]] $a) { $r = Invoke-LauncherEnv $envs (@('discord') + $a + @('--game', $G)); Start-Sleep -Milliseconds 300; $r }
function DiscordTimes([string] $o) { $m = [regex]::Match($o, 'posted after (\d+) ms, handled after (\d+) ms, shutdown (\d+) ms'); if (-not $m.Success) { return @(99999, 99999, 99999) }; @([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, [int]$m.Groups[3].Value) }
try {
    $o = DiscordRun @{ SHEXP_TEST_DISCORD_PIPE = $fpre } @('In the launcher', '--hold', '300')
    $ev = $fd.Events(); $t = DiscordTimes $o
    $hs = @($ev | Where-Object { $_ -match ' handshake ' }); $set = @($ev | Where-Object { $_ -match ' set ' }); $clr = @($ev | Where-Object { $_ -match ' clear ' })
    Check ($lastExit -eq 0 -and $o -match 'connects 1, sets 1, clears 1, errors 0' -and $t[0] -lt 100 -and $t[1] -lt 1500) "card set and cleared through the fake Discord ($o)"
    Check ($hs.Count -eq 1 -and $hs[0] -match '"v":1' -and $hs[0] -match '"client_id":"1573878851996483634"') 'handshake: v 1 and the app id'
    Check ($set.Count -eq 1 -and $set[0] -match '"cmd":"SET_ACTIVITY"' -and $set[0] -match '"pid":\d+' -and $set[0] -match '"details":"In the launcher"' -and $set[0] -notmatch '"state"' -and
           $set[0] -match '"large_image":"logo"' -and $set[0] -match '"large_text":"Stonehearth Expanded"' -and
           $set[0] -match '"buttons":\[\{"label":"Get Stonehearth Expanded","url":"https://github.com/cybermp4/stonehearth_expanded"\}\]') 'the card: details, no state, logo + hover text, the GitHub button, the pid'
    $st = [long]([regex]::Match($set[0], '"start":(\d+)').Groups[1].Value)
    Check ([math]::Abs([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - $st) -lt 60) "the start time is Unix seconds, now ($st)"
    # byte for byte the hook's card (the Discord chat's spec 2026-11-22; discord_core_test checks the hook's the same way)
    $want = '{"details":"In the launcher","timestamps":{"start":' + $st + '},"assets":{"large_image":"logo","large_text":"Stonehearth Expanded"},' +
            '"buttons":[{"label":"Get Stonehearth Expanded","url":"https://github.com/cybermp4/stonehearth_expanded"}],"instance":false}'
    $frame = $set[0].Substring($set[0].IndexOf(' set ') + 5)
    Check ($frame -eq ('{"cmd":"SET_ACTIVITY","nonce":"1","args":{"pid":' + [regex]::Match($frame, '"pid":(\d+)').Groups[1].Value + ',"activity":' + $want + '}}')) 'the frame and card are byte for byte the hook''s format (field order, no state / small image / party)'
    Check ($clr.Count -eq 1 -and $clr[0] -notmatch '"activity"' -and $ev[-1] -match 'disconnect') 'cleared (SET_ACTIVITY without an activity), then the pipe closed'

    $o = DiscordRun @{ SHEXP_TEST_DISCORD_PIPE = "shexp-launcher-no-discord-$PID-" } @('In the launcher', '--hold', '0'); $t = DiscordTimes $o
    Check ($lastExit -eq 0 -and $o -match 'connects 0, sets 0' -and $t[0] -lt 100 -and $t[1] -lt 2000 -and $t[2] -lt 1000) "Discord not running: nothing sent, posting never waits, given up in $($t[1]) ms"

    $fd.Mode = 'silent'; $n0 = $fd.Count()
    $o = DiscordRun @{ SHEXP_TEST_DISCORD_PIPE = $fpre } @('In the launcher', '--hold', '0'); $t = DiscordTimes $o
    Check ($lastExit -eq 0 -and $o -match 'connects 0, sets 0' -and $t[0] -lt 100 -and $t[1] -lt 5000 -and $t[2] -lt 1000) "a Discord that never answers: given up after the handshake timeout ($($t[1]) ms), posting never waits"

    $fd.Mode = 'refuse'; $n0 = $fd.Count()
    $o = DiscordRun @{ SHEXP_TEST_DISCORD_PIPE = $fpre } @('In the launcher', '--hold', '0')
    $new = @($fd.Events() | Select-Object -Skip $n0)
    Check ($lastExit -eq 0 -and $o -match 'sets 0' -and $o -match 'refused 1' -and @($new | Where-Object { $_ -match ' set ' }).Count -eq 0) 'Discord refuses the app id: no card, no retry this run'

    $fd.Mode = 'error'
    $o = DiscordRun @{ SHEXP_TEST_DISCORD_PIPE = $fpre } @('In the launcher', '--hold', '0')
    Check ($lastExit -eq 0 -and $o -match 'errors [12]') "Discord answers with an error: logged, nothing breaks ($o)"

    $fd.Mode = 'ok'; $n0 = $fd.Count()
    $uf = "$G\x64\stonehearth_expanded\features.user.ini"; $had = Test-Path -LiteralPath $uf; if ($had) { $ub = [IO.File]::ReadAllBytes($uf) }
    Add-Content -LiteralPath $uf -Value 'discord=0'
    $o = DiscordRun @{ SHEXP_TEST_DISCORD_PIPE = $fpre } @('In the launcher', '--hold', '0')
    if ($had) { [IO.File]::WriteAllBytes($uf, $ub) } else { Remove-Item -LiteralPath $uf }
    Check ($o -match 'discord: off \(discord=0 in features.user.ini\)' -and $fd.Count() -eq $n0) 'discord=0 in features.user.ini: off, no connection'
    $o = DiscordRun @{ SHEXP_TEST_DISCORD_PIPE = $fpre; SHEXP_NO_USER_SETTINGS = '1' } @('In the launcher', '--hold', '0')
    Check ($o -match 'discord: off \(SHEXP_NO_USER_SETTINGS=1\)' -and $fd.Count() -eq $n0) 'SHEXP_NO_USER_SETTINGS=1 (benchmarks): off, no connection'
} finally { $fd.Stop() }

"== patched smods byte-identical to tools\smod_patch.ps1 -Build"
RemoveScratch $T2
New-Item -ItemType Directory -Force "$T2\mods" | Out-Null
Copy-Item "$Source\mods\stonehearth.smod", "$Source\mods\radiant.smod" "$T2\mods\"
((Native 'powershell' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$Repo\tools\smod_patch.ps1", '-Build', '-GameDir', $T2, '-PatchDir', "$Repo\patches\smod")) -split "`n") | Select-Object -Last 2
foreach ($m in 'stonehearth', 'radiant') {
    Check ((Sha "$G\mods\$m.smod") -eq (Sha "$T2\stonehearth_expanded_smods\patched\$m.smod")) "$m.smod: launcher (diffs) == smod_patch.ps1 (whole files)"
}
RemoveScratch $T2

"== Play stock / back (instant renames)"
$o = Invoke-Launcher stock, '--game', $G
Check (AllStock) "stock mode: every managed file is stock"
Check (-not (Test-Path "$G\mods\stonehearth_expanded_ace")) 'stock mode (Play Vanilla): the ACE fixes mod is not there (the unmodded game)'
$t0 = Get-Date
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -eq 0 -and ((Get-Date) - $t0).TotalSeconds -lt 20 -and $o -match 'Switched' -and $o -notmatch 'Steam restored') "back to Expanded in $([int]((Get-Date) - $t0).TotalSeconds) s, reported as a switch"
Check ((Test-Path "$G\mods\stonehearth_expanded_ace\manifest.json")) 'and the ACE fixes mod is back'

"== ACE: the ACE fixes mod is in mods\ only while ACE is installed and enabled (user 2026-11-23: 'it should auto disable the ace fixes mod')"
# fixtures only: SHEXP_TEST_WORKSHOP_DIR = $WSA (ACE as Workshop item 1577375188) or $WSN (none); the scratch game's own
# user_settings.json (the game's Mods switches: mods -> steam_workshop / local -> stonehearth_ace -> enabled)
$US = "$G\user_settings.json"; $usHad = Test-Path -LiteralPath $US; $usBytes = if ($usHad) { [IO.File]::ReadAllBytes($US) } else { $null }
$AM = "$G\mods\stonehearth_expanded_ace"; $aceSha = Sha "$Repo\mods\stonehearth_expanded_ace\manifest.json"
function LastLine([string] $s) { ($s.Trim() -split "`n")[-1].Trim() }
$o = Invoke-Launcher status, '--game', $G
Check ($o -match 'ace: on \(Workshop item 1577375188\), the ACE fixes mod in mods\\') "status: ACE on (the fixture Workshop item), the ACE fixes mod in mods\ ($(($o -split "`n" | Where-Object { $_ -match '^ace:' }) -join ''))"
# 1. no ACE at all
$o = Invoke-LauncherEnv @{ SHEXP_TEST_WORKSHOP_DIR = $WSN } @('expanded', '--game', $G)
Check ($lastExit -eq 0 -and -not (Test-Path -LiteralPath $AM) -and $o -match 'ACE not found: the ACE fixes are off' -and (AllWanted)) "no ACE: the next start takes the ACE fixes mod out of mods\ and says so ($(LastLine $o))"
$o = Invoke-LauncherEnv @{ SHEXP_TEST_WORKSHOP_DIR = $WSN; SHEXP_TEST_NO_GAME = '1' } @('play', '--game', $G)
Check ($lastExit -eq 0 -and -not (Test-Path -LiteralPath $AM) -and $o -match 'ACE not found' -and $o -match 'TEST: the game would start now \(Expanded\)') 'and PLAY starts Expanded without it, saying why'
# 2. ACE installed, switched off in the game's Mods (user_settings.json)
$usOff = '{ "mods": { "steam_workshop": { "stonehearth_ace": { "enabled": false }, "other_mod": { "enabled": true } } }, "kept": 1 }'
[IO.File]::WriteAllText($US, $usOff)
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -eq 0 -and -not (Test-Path -LiteralPath $AM) -and $o -match "ACE is switched off in the game's Mods: the ACE fixes are off") "ACE installed but switched off: the ACE fixes mod stays out of mods\, said so ($(LastLine $o))"
$o = Invoke-Launcher status, '--game', $G
Check ($o -match 'ace: switched off \(Workshop item 1577375188\), the ACE fixes mod not in mods\\') 'status: ACE switched off, the mod not in mods\'
# 3. ACE switched on again
[IO.File]::WriteAllText($US, $usOff.Replace('"stonehearth_ace": { "enabled": false }', '"stonehearth_ace": { "enabled": true }'))
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -eq 0 -and (Sha "$AM\manifest.json") -eq $aceSha -and $o -notmatch 'ACE (not found|is switched off)' -and (AllWanted)) "ACE on again: the next start puts the ACE fixes mod back, hash-checked from the payload ($(LastLine $o))"
Check ([IO.File]::ReadAllText($US) -eq $usOff.Replace('"stonehearth_ace": { "enabled": false }', '"stonehearth_ace": { "enabled": true }')) 'user_settings.json only read, never written by the launcher'
# a local ACE (mods\stonehearth_ace) counts too, with its own switch (mods -> local)
[void][IO.Directory]::CreateDirectory("$G\mods\stonehearth_ace"); Set-Content "$G\mods\stonehearth_ace\manifest.json" '{ "info": { "name": "fixture local ACE" } }'
[IO.File]::WriteAllText($US, '{ "mods": { "local": { "stonehearth_ace": { "enabled": false } } } }')
$o = Invoke-LauncherEnv @{ SHEXP_TEST_WORKSHOP_DIR = $WSN } @('expanded', '--game', $G)
Check ($lastExit -eq 0 -and -not (Test-Path -LiteralPath $AM) -and $o -match 'switched off') 'a local ACE switched off (mods -> local): the ACE fixes mod out'
[IO.File]::WriteAllText($US, '{ "mods": { "local": { "stonehearth_ace": { "enabled": true } } } }')
$o = Invoke-LauncherEnv @{ SHEXP_TEST_WORKSHOP_DIR = $WSN } @('expanded', '--game', $G)
Check ($lastExit -eq 0 -and (Sha "$AM\manifest.json") -eq $aceSha) 'a local ACE switched on: the ACE fixes mod back'
RemoveScratch "$G\mods\stonehearth_ace"
# 4. Play without Expanded: unchanged (stock files, no ACE fixes mod, no ACE message), with or without ACE
$o = Invoke-LauncherEnv @{ SHEXP_TEST_WORKSHOP_DIR = $WSN } @('stock', '--game', $G)
Check ($lastExit -eq 0 -and (AllStock) -and -not (Test-Path -LiteralPath $AM) -and $o -notmatch 'ACE (not found|is switched off)') "Play without Expanded unchanged: stock, no ACE fixes mod, no ACE message ($(LastLine $o))"
$o = Invoke-Launcher stock, '--game', $G
Check ($lastExit -eq 0 -and (AllStock) -and -not (Test-Path -LiteralPath $AM) -and $o -notmatch 'ACE (not found|is switched off)') 'and the same with ACE on'
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -eq 0 -and (Sha "$AM\manifest.json") -eq $aceSha -and (AllWanted)) 'back to Expanded with ACE on: the ACE fixes mod in place'
if ($usHad) { [IO.File]::WriteAllBytes($US, $usBytes) } else { Remove-Item -LiteralPath $US -ErrorAction SilentlyContinue }

"== Smart App Control (decision 5: segment heap in evaluation mode too; dev builds: SHEXP_TEST_SAC stands in for the registry)"
$o = Invoke-LauncherEnv @{ SHEXP_TEST_SAC = '2' } @('status', '--game', $G)
if ($CopyOn) {
    Check ($o -notmatch 'wanted' -and $o -match 'exe copy: x64\\Stonehearth_Expanded\.exe ok, PLAY starts the copy') 'evaluation mode (2): PLAY starts the lower-memory copy'
    $copyOurs = Sha $Copy
    # pre-beta review item 1: enforcing blocks every unsigned file of ours (the replaced DLLs too, which the game loads at
    # start), so an Expanded start makes EVERY managed file stock, starts unmodded and says why, at every start
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_SAC = '1' } @('expanded', '--game', $G)
    Check ($lastExit -eq 0 -and $o -match 'Smart App Control is on' -and $o -match 'starts without Stonehearth Expanded' -and (AllStock)) "enforcing (1): the next start puts EVERY file back to stock (exe and DLLs) and says why"
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_SAC = '1' } @('expanded', '--game', $G)
    Check ($lastExit -eq 0 -and $o -match 'starts without Stonehearth Expanded' -and (AllStock)) "enforcing, the start after: still stock, and said again"
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_SAC = '1' } @('status', '--game', $G)
    Check ($o -match 'segment heap: auto - Lower memory use is off while Windows Smart App Control is on' -and $o -match 'x64\\lua-5\.1\.5\.dll: Stock' -and $o -notmatch 'wanted' -and $o -match 'PLAY starts x64\\Stonehearth\.exe') 'status: every file stock is what is wanted, and PLAY would start the original'
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_SAC = '1'; SHEXP_TEST_NO_GAME = '1' } @('play', '--game', $G)   # NO_GAME: nothing is started
    Check ($lastExit -eq 0 -and $o -match 'TEST: the game would start now \(vanilla\) with x64\\Stonehearth\.exe') "play under enforcement starts the original without the hook, never the unsigned copy ($(($o -split "`n" | Select-String 'TEST:').Line -join ' '))"
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_SAC = '0' } @('expanded', '--game', $G)
    Check ($lastExit -eq 0 -and $o -match 'Switched \d+ files? to Stonehearth Expanded' -and $o -notmatch 'Smart App Control|Steam restored' -and (Sha $Copy) -eq $copyOurs -and (Sha "$G\x64\Stonehearth.exe") -eq $exeStockSha -and (AllWanted)) "Smart App Control off again: every file ours again (the same copy, the original stock), reported as a switch, not a Steam Verify ($(($o -split "`n")[-1]))"
    $ini = "$G\stonehearth_expanded\launcher.ini"; $iniBytes = [IO.File]::ReadAllBytes($ini)
    [IO.File]::WriteAllText($ini, ([IO.File]::ReadAllText($ini) -replace 'segment_heap=\w+', 'segment_heap=on'))
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_SAC = '7' } @('status', '--game', $G)
    Check ($o -match 'x64\\lua-5\.1\.5\.dll: Ours \(wanted Stock\)' -and $o -match 'PLAY starts x64\\Stonehearth\.exe') 'an unknown state (7) counts as enforcing, even with the setting "on"'
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_SAC = '7' } @('stock', '--game', $G)
    Check ($lastExit -eq 0 -and $o -notmatch 'Smart App Control' -and (AllStock)) 'Play stock under enforcement: no Smart App Control notice'
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_SAC = '-1' } @('expanded', '--game', $G)
    Check ($lastExit -eq 0 -and $o -notmatch 'Smart App Control' -and (Sha $Copy) -eq $copyOurs) 'no Smart App Control (-1, Windows 10): the same lower-memory copy'
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_SAC = '-1'; SHEXP_TEST_NO_GAME = '1' } @('play', '--game', $G)
    Check ($lastExit -eq 0 -and $o -match 'TEST: the game would start now \(Expanded\) with x64\\Stonehearth_Expanded\.exe') 'and PLAY starts it'
    [IO.File]::WriteAllText($ini, ([IO.File]::ReadAllText($ini) -replace 'segment_heap=\w+', 'segment_heap=off'))
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_SAC = '0'; SHEXP_TEST_NO_GAME = '1' } @('play', '--game', $G)
    Check ($lastExit -eq 0 -and $o -match 'TEST: the game would start now \(Expanded\) with x64\\Stonehearth\.exe' -and (Sha "$G\x64\Stonehearth.exe") -eq $exeStockSha) 'Lower memory use Off: PLAY starts the stock original, with the hook'
    [IO.File]::WriteAllBytes($ini, $iniBytes)
    Check (AllWanted) 'settings back, every file as wanted'
} else { "note: segment heap not applied on this PC, Smart App Control tests skipped ($(($o -split "`n" | Select-String 'segment heap').Line))" }

"== killed at each step (dev-build fault points), then the next run finishes it"
Check (Invoke-Fault 'stock-between:stonehearth' @('stock', '--game', $G)) 'killed between the two renames of a smod swap to stock'
$o = Invoke-Launcher stock, '--game', $G
Check ($lastExit -eq 0 -and (AllStock)) "next stock run completes ($o)"
#   (files go in this order: Lua DLL, OpenSSL DLLs, stonehearth.smod, radiant.smod, then the lower-memory exe copy;
#   each kill leaves the earlier done)
Check (Invoke-Fault 'replace-noted:x64\lua-5.1.5.dll' @('expanded', '--game', $G)) 'killed after recording the Lua DLL, before the copy'
Check (Invoke-Fault 'smod-between:stonehearth' @('expanded', '--game', $G)) 'killed between keeping the stock smod and swapping the patched one in'
if ($CopyOn) {
    Remove-Item -LiteralPath $Copy
    Check (Invoke-Fault 'exe-copy-noted' @('expanded', '--game', $G)) 'killed after recording the lower-memory exe copy, before it moved in'
    Check ((Test-Path "$Copy.shexp_new") -and -not (Test-Path $Copy)) 'the kill left only the copy''s temp file'
}
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -eq 0 -and (AllWanted)) "next Play finishes it, every file as wanted ($o)"
if ($CopyOn) { Check ((Sha $Copy) -eq (Sha $ref) -and -not (Test-Path "$Copy.shexp_new")) 'and the lower-memory copy is made, the temp file swept' }
foreach ($f in $managed) { Copy-Item -Force "$Source\$f" "$G\$f" }   # Steam Verify
Check (Invoke-Fault 'smod-built:radiant' @('expanded', '--game', $G)) 'Steam Verify repair killed after the radiant.smod rebuild'
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -eq 0 -and $o -match 'Steam restored' -and (AllWanted)) "next start puts Expanded back: $o"

"== interrupted swap left a depot file missing"
Move-Item "$G\mods\stonehearth.smod" "$G\stonehearth_expanded\smods\patched\stonehearth.smod" -Force
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -eq 0 -and (Test-Path "$G\mods\stonehearth.smod") -and (AllWanted)) "missing depot smod put back from our copy"
Remove-Item -LiteralPath "$G\x64\lua-5.1.5.dll"
$o = Invoke-Launcher stock, '--game', $G
Check ($lastExit -eq 0 -and (AllStock)) "missing Lua DLL put back from the backup in stock mode"
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -eq 0) "and back to Expanded"

"== leftover temp files are swept"
Set-Content "$G\x64\lua-5.1.5.dll.shexp_new" 'x'; Set-Content "$G\.shexp_write_test" 'x'
$o = Invoke-Launcher expanded, '--game', $G
Check (-not (Test-Path "$G\x64\lua-5.1.5.dll.shexp_new") -and -not (Test-Path "$G\.shexp_write_test")) 'stray .shexp_new / write-test files removed'

"== unknown file blocks everything"
$keep = "$Work\lua.keep"; Copy-Item "$G\x64\lua-5.1.5.dll" $keep -Force
[IO.File]::WriteAllBytes("$G\x64\lua-5.1.5.dll", [byte[]](1, 2, 3))
$o = Invoke-Launcher stock, '--game', $G
Check ($lastExit -ne 0 -and $o -match 'Verify integrity') "unknown Lua DLL: refused with the Verify hint"
$o = Invoke-Launcher uninstall, '--game', $G
Check ($lastExit -ne 0 -and $o -match 'Verify integrity') 'uninstall with the unknown Lua DLL: refused too'
Copy-Item $keep "$G\x64\lua-5.1.5.dll" -Force
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -eq 0 -and $o -notmatch 'uninstall was interrupted') "the refused uninstall left no 'interrupted uninstall' in the journal (review item 9; $(($o -split "`n")[-1]))"

"== unsafe payloads are refused before anything changes"
$h0 = $managed | ForEach-Object { Sha "$G\$_" }
foreach ($case in @(@{ from = '"Target": "x64\\stonehearth_expanded\\features.ini"'; to = '"Target": "x64\\features_evil.ini"'; what = 'an add outside x64\stonehearth_expanded' },
                    @{ from = '"Target": "x64\\stonehearth_expanded\\features.ini"'; to = '"Target": "x64\\stonehearth_expanded\\..\\..\\evil.ini"'; what = 'a .. path' })) {
    $bad = "$Work\payload_bad"; RemoveScratch $bad
    Copy-Item -Recurse $P2 $bad
    $j = [IO.File]::ReadAllText("$bad\payload.json"); if (-not $j.Contains($case.from)) { throw "payload.json layout changed" }
    [IO.File]::WriteAllText("$bad\payload.json", $j.Replace($case.from, $case.to))
    $o = Invoke-Launcher install, '--game', $G, '--payload', $bad
    Check ($lastExit -ne 0 -and $o -match 'unsafe path|outside x64') "refused: $($case.what)"
    RemoveScratch $bad
}
Check (-not (Compare-Object $h0 ($managed | ForEach-Object { Sha "$G\$_" }))) 'no managed file changed'

"== update to payload 2 (killed once after the payload swap)"
$smodBefore = Sha "$G\mods\stonehearth.smod"
Check (Invoke-Fault 'install-payload' @('install', '--game', $G, '--payload', $P2)) 'update killed after the payload swap'
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -ne 0 -and $o -match 'install was interrupted') 'Play refuses an interrupted install'
$o = Invoke-Launcher install, '--game', $G, '--payload', $P2
Check ($lastExit -eq 0) "Install again finishes the update"
$o = Invoke-Launcher status, '--game', $G
Check ($o -match 'installed: 1\.0\.0-test2' -and $o -notmatch 'wanted') 'status after update'
Check ((Sha "$G\mods\stonehearth.smod") -eq $smodBefore) 'same patch content -> same patched smod bytes'

"== repair finds what the quick check cannot"
$fi = "$G\x64\stonehearth_expanded\features.ini"; $good = Sha $fi; $t = (Get-Item $fi).LastWriteTimeUtc
$b = [IO.File]::ReadAllBytes($fi); $b[0] = $b[0] -bxor 0x20
$fs = [IO.File]::Open($fi, 'Open', 'ReadWrite'); $fs.Write($b, 0, $b.Length); $fs.Close(); (Get-Item $fi).LastWriteTimeUtc = $t   # same size, date, file id
$o = Invoke-Launcher repair, '--game', $G
Check ($lastExit -eq 0 -and (Sha $fi) -eq $good -and $o -match 'Repaired') "repair restored an in-place corrupted file ($(($o -split "`n")[-1]))"

"== a quarantined launcher file: Repair says so, and copies it back when run from the downloaded folder (review item 4)"
Remove-Item -LiteralPath "$G\stonehearth_expanded\StonehearthExpanded.exe.config"
$o = Native "$G\stonehearth_expanded\StonehearthExpanded.exe" @('--cli', 'repair', '--game', $G)
Check ($o -match 'Missing: stonehearth_expanded\\StonehearthExpanded\.exe\.config' -and $o -match 'protection history' -and -not (Test-Path "$G\stonehearth_expanded\StonehearthExpanded.exe.config")) "the installed launcher's Repair names the missing file and what to do ($(($o -split "`n")[-1]))"
$o = Invoke-Launcher repair, '--game', $G
Check ($lastExit -eq 0 -and (Sha "$G\stonehearth_expanded\StonehearthExpanded.exe.config") -eq (Sha "$Bin\StonehearthExpanded.exe.config")) "Repair from the downloaded folder copies it back ($(($o -split "`n")[-1]))"
# an install from beta 1 / 2 has the old injecting starter in stonehearth_expanded\: Repair (and Install, Uninstall) removes it (beta 3 A2)
Set-Content -LiteralPath "$G\stonehearth_expanded\shexp_start.exe" -Value 'the old starter (stand-in)'
$o = Invoke-Launcher repair, '--game', $G
Check ($lastExit -eq 0 -and -not (Test-Path -LiteralPath "$G\stonehearth_expanded\shexp_start.exe") -and $o -match 'Repaired') "Repair removes an old stonehearth_expanded\shexp_start.exe ($(($o -split "`n")[-1]))"

"== a damaged payload file is never baked into a rebuilt smod (review item 8)"
$null = Invoke-Launcher expanded, '--game', $G
$addf = Get-ChildItem "$G\stonehearth_expanded\payload\smod_add" -Recurse -File | Sort-Object { $_.FullName -notmatch '\\smod_add\\radiant\\' } | Select-Object -First 1
$addMod = $addf.FullName.Substring("$G\stonehearth_expanded\payload\smod_add\".Length).Split('\')[0]
$keepA = "$Work\addfile.keep"; Copy-Item $addf.FullName $keepA -Force
Add-Content -LiteralPath $addf.FullName -Value '-- damaged'
Copy-Item -Force "$Source\mods\$addMod.smod" "$G\mods\$addMod.smod"   # Steam Verify: the next Play rebuilds the patched smod
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -ne 0 -and $o -match 'is damaged') "the $addMod.smod rebuild refuses the damaged $($addf.Name) ($(($o -split "`n")[-1]))"
Copy-Item $keepA $addf.FullName -Force; Remove-Item -LiteralPath $keepA
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -eq 0 -and (AllWanted)) "with the file back the next Play rebuilds it, every file as wanted ($(($o -split "`n")[-1]))"

"== install.json lost (power loss): read from install.json.bak"
Move-Item "$G\stonehearth_expanded\install.json" "$Work\install.json.keep" -Force
$o = Invoke-Launcher status, '--game', $G
Check ($o -match 'installed: 1\.0\.0-test2' -and $o -notmatch 'wanted' -and $o -notmatch 'Unknown') "status from the .bak copy"
Move-Item "$Work\install.json.keep" "$G\stonehearth_expanded\install.json" -Force

"== installed payload missing: Play must refuse, never switch to stock silently"
$h0 = $managed | ForEach-Object { Sha "$G\$_" }
Move-Item "$G\stonehearth_expanded\payload" "$Work\payload.keep"
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -ne 0 -and $o -match 'missing or damaged' -and -not (Compare-Object $h0 ($managed | ForEach-Object { Sha "$G\$_" }))) "refused, no file changed"
$o = Invoke-Launcher install, '--game', $G, '--payload', $P2
Check ($lastExit -eq 0 -and (Test-Path "$G\stonehearth_expanded\payload\payload.json")) "Install repairs the missing payload"
RemoveScratch "$Work\payload.keep"

"== unsupported engine build: Play refuses, Play stock and back still work"
$eng = "$G\x64\stonehearthd.dll"; Copy-Item $eng "$Work\engine.keep" -Force
$bytes = [IO.File]::ReadAllBytes($eng); $nt = [BitConverter]::ToInt32($bytes, 0x3C); $bytes[$nt + 8] = $bytes[$nt + 8] -bxor 1
[IO.File]::WriteAllBytes($eng, $bytes)
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -ne 0 -and $o -match 'not supported') "Play refused on another build"
$o = Invoke-Launcher stock, '--game', $G
Check ($lastExit -eq 0 -and (AllStock)) "Play stock works on another build"
Copy-Item "$Work\engine.keep" $eng -Force
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -eq 0) "and back to Expanded with the supported engine"

"== same version, changed diffs: the patched smod is rebuilt"
$R3 = "$Work\repo3"; $P3 = "$Work\payload3"
foreach ($d in $R3, $P3) { RemoveScratch $d }
New-Item -ItemType Directory -Force $R3 | Out-Null
Copy-Item -Recurse "$Repo\patches" "$R3\patches"; Copy-Item -Recurse "$Repo\mods" "$R3\mods"
# smod_add.txt sources may live in assets\ (the title corner's images, assets\main_menu: beta1-rc3 2026-11-23)
if (Test-Path -LiteralPath "$Repo\assets") { Copy-Item -Recurse "$Repo\assets" "$R3\assets" }
New-Item -ItemType Directory -Force "$R3\tools", "$R3\launcher" | Out-Null
Copy-Item "$Repo\tools\make_smod_diffs.ps1", "$Repo\tools\smod_lib.ps1" "$R3\tools\"; Copy-Item -Recurse "$Repo\launcher\src" "$R3\launcher\src"
Add-Content "$R3\patches\smod\stonehearth\ui\root\loading.html" "<!-- test change -->"
$smod2 = Sha "$G\mods\stonehearth.smod"
$p3args = @('--out', $P3, '--version', '1.0.0-test2', '--stock-smods', "$Source\mods", '--repo', $R3, '--hook', $Hook, '--features', "$Repo\hook\features.ini", '--lua', $Lua, '--openssl', $OpenSsl, '--notices', "$Repo\packaging\THIRD_PARTY_NOTICES.txt", '--license', "$Repo\LICENSE")
$o = Native "$Bin\shexp_payload.exe" $p3args
Check ($lastExit -ne 0 -and $o -match 'stale diff for stonehearth/ui/root/loading.html') 'a working copy changed without its diff: the payload build stops (stale diff)'
RemoveScratch $P3
# the dev workflow: tools\make_smod_diffs.ps1 brings the diff up to date (docs\smod_payload.md)
((Native 'powershell' @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$R3\tools\make_smod_diffs.ps1", '-Stock', "$Source\mods")) -split "`n") | Select-Object -Last 1
((Native "$Bin\shexp_payload.exe" $p3args) -split "`n")[-1]
Check ($lastExit -eq 0) 'after make_smod_diffs.ps1 the payload builds'
$o = Invoke-Launcher install, '--game', $G, '--payload', $P3
Check ($lastExit -eq 0 -and (Sha "$G\mods\stonehearth.smod") -ne $smod2) "same version string, new diffs -> stonehearth.smod rebuilt"
$o = Invoke-Launcher install, '--game', $G, '--payload', $P2
Check ($lastExit -eq 0 -and (Sha "$G\mods\stonehearth.smod") -eq $smod2) "back to payload 2 -> the same bytes as before"
RemoveScratch $R3; RemoveScratch $P3

"== generated smod entries (smod_add.txt gen:): only the spec and a hash ship; made from the player's stock smod"
$R4 = "$Work\repo4"; $P4 = "$Work\payload4"; $gc = 'stonehearth/shexp_test/gen_copy.json'; $gr = 'stonehearth/shexp_test/gen_replace.json'
foreach ($d in $R4, $P4) { RemoveScratch $d }
New-Item -ItemType Directory -Force $R4 | Out-Null
Copy-Item -Recurse "$Repo\patches" "$R4\patches"; Copy-Item -Recurse "$Repo\mods" "$R4\mods"
if (Test-Path -LiteralPath "$Repo\assets") { Copy-Item -Recurse "$Repo\assets" "$R4\assets" }
[IO.File]::AppendAllText("$R4\patches\smod_add.txt", "`n$gc <= gen:copy stonehearth/manifest.json`n$gr <= gen:replace stonehearth/manifest.json is_base_mod is_base_mox`n")
((Native "$Bin\shexp_payload.exe" (@('--out', $P4, '--version', '1.0.0-test2', '--stock-smods', "$Source\mods", '--repo', $R4, '--hook', $Hook, '--features', "$Repo\hook\features.ini", '--lua', $Lua, '--openssl', $OpenSsl, '--notices', "$Repo\packaging\THIRD_PARTY_NOTICES.txt", '--license', "$Repo\LICENSE"))) -split "`n")[-1]
Check ($lastExit -eq 0) 'payload with a gen:copy and a gen:replace entry built'
Add-Type -AssemblyName System.IO.Compression.FileSystem
function ZipEntry([string] $zip, [string] $name) {
    $z = [IO.Compression.ZipFile]::OpenRead($zip)
    try { $e = $z.GetEntry($name); if (-not $e) { return $null }; $s = $e.Open(); $ms = New-Object IO.MemoryStream; $s.CopyTo($ms); $s.Dispose(); return ,$ms.ToArray() } finally { $z.Dispose() }
}
$stockManifest = ZipEntry "$Source\mods\stonehearth.smod" 'stonehearth/manifest.json'
$manifestSha = ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($stockManifest))).Replace('-', '')
$pj = [IO.File]::ReadAllText("$P4\payload.json") | ConvertFrom-Json
$gens = @(($pj.Smods | Where-Object Mod -eq 'stonehearth').Add | Where-Object { $_.Entry -like 'stonehearth/shexp_test/*' })
Check ($gens.Count -eq 2 -and @($gens | Where-Object { -not $_.Gen -or $_.File -or $_.Sha256.Length -ne 64 }).Count -eq 0 -and -not (Test-Path "$P4\smod_add\stonehearth\shexp_test")) 'gen entries carry Gen + Sha256 and no file (nothing of the stock entry ships)'
Check (@($gens | Where-Object { @($_.GenBase.PSObject.Properties).Count -ne 1 -or $_.GenBase.'stonehearth/manifest.json' -ne $manifestSha }).Count -eq 0) 'gen entries list the stock entry they read with its SHA-256 (GenBase)'
$latin = [Text.Encoding]::GetEncoding(28591)   # byte <-> char 1:1
$mt = $latin.GetString($stockManifest)
if (([regex]::Matches($mt, 'is_base_mod')).Count -ne 1) { throw 'the stock manifest no longer has exactly one is_base_mod' }
$wantReplace = $latin.GetBytes($mt.Replace('is_base_mod', 'is_base_mox'))
$o = Invoke-Launcher install, '--game', $G, '--payload', $P4
Check ($lastExit -eq 0 -and (AllWanted)) 'install with gen entries'
$gotCopy = ZipEntry "$G\mods\stonehearth.smod" $gc; $gotRepl = ZipEntry "$G\mods\stonehearth.smod" $gr
Check ($null -ne $gotCopy -and [Convert]::ToBase64String($gotCopy) -eq [Convert]::ToBase64String($stockManifest)) 'gen:copy entry == the stock entry, byte for byte'
Check ($null -ne $gotRepl -and [Convert]::ToBase64String($gotRepl) -eq [Convert]::ToBase64String($wantReplace)) 'gen:replace entry == the stock entry with the one text replaced'
$h4 = $managed | ForEach-Object { Sha "$G\$_" }
foreach ($case in @(@{ what = 'a gen hash that does not match'; edit = { param($a) $a.Sha256 = '0' * 64 }; want = 'differs from the expected result' },
                    @{ what = 'an unknown gen kind'; edit = { param($a) $a.Gen = 'bogus stonehearth/manifest.json' }; want = 'could not generate' },
                    @{ what = 'a gen source entry missing from the stock smod'; edit = { param($a) $a.Gen = 'copy stonehearth/no_such_entry.json' }; want = 'could not generate' },
                    @{ what = 'a stock entry that differs from the one the payload was made from'; edit = { param($a) $a.GenBase.'stonehearth/manifest.json' = '0' * 64 }; want = 'differs from stock' },
                    @{ what = 'a gen spec reading an entry the payload does not list'; edit = { param($a) $a.GenBase = [pscustomobject]@{ 'stonehearth/other.json' = '0' * 64 } }; want = 'does not list' },
                    @{ what = 'a gen entry without base hashes'; edit = { param($a) $a.GenBase = $null }; want = 'bad generated entry' },
                    @{ what = 'a gen entry that also names a file'; edit = { param($a) $a.File = 'smod_add/stonehearth/shexp_test/gen_copy.json' }; want = 'bad generated entry' })) {
    $bad = "$Work\payload_bad"; RemoveScratch $bad
    Copy-Item -Recurse $P4 $bad
    $bj = [IO.File]::ReadAllText("$bad\payload.json") | ConvertFrom-Json
    $ba = @(($bj.Smods | Where-Object Mod -eq 'stonehearth').Add | Where-Object Entry -eq $gc)[0]
    & $case.edit $ba
    [IO.File]::WriteAllText("$bad\payload.json", ($bj | ConvertTo-Json -Depth 20))
    $o = Invoke-Launcher install, '--game', $G, '--payload', $bad
    Check ($lastExit -ne 0 -and $o -match $case.want -and -not (Compare-Object $h4 ($managed | ForEach-Object { Sha "$G\$_" }))) "refused, nothing changed: $($case.what)"
    RemoveScratch $bad
}
$o = Invoke-Launcher install, '--game', $G, '--payload', $P2
Check ($lastExit -eq 0 -and (AllWanted) -and (Sha "$G\mods\stonehearth.smod") -eq $smod2) "back to payload 2 -> the same bytes as before"
RemoveScratch $R4; RemoveScratch $P4

"== bug report redaction"
# names (pre-beta idea 5): a town in a save's metadata, a hearthling in the game side's names.txt, a Steam id; and script
# errors (idea 3): the same error twice with other numbers, the engine's echo, another error. The files go back after.
$slKeep = [IO.File]::ReadAllBytes("$G\stonehearth.log"); $saveDir = "$G\saved_games\9990001"
[void][IO.Directory]::CreateDirectory($saveDir); Set-Content "$saveDir\metadata.json" '{ "name" : "", "town_name" : "Zorblatt Fenwick", "version" : "1.1.0.949" }'
Set-Content "$G\stonehearth_expanded\names.txt" "Quillon Brightwater"
$ts = '2026-11-22 10:00:01.000000 |       server |  0 |                         lua.code | '
$errs = @(); foreach ($lineNo in 17, 42) { $errs += @("-- Script Error (lua) Begin ----", "   stonehearth/x.lua:$lineNo`: attempt to index field 'entity_$lineNo' (a nil value)", '   stack traceback:', "   `tstonehearth/x.lua:$lineNo`: in function 'f'", '-- Lua Error End   ----') }   # (not $n: that is the check counter)
$errs += @('-- Script Error (native) Begin ----', '   c++ exception: lua runtime error', '-- Lua Error End   ----')
$errs += @('-- Script Error (lua) Begin ----', '   town Zorblatt Fenwick: Quillon Brightwater (steam 76561198000000001) has no bed', '   stack traceback:', "   `tstonehearth/y.lua:5: in function 'g'", '-- Lua Error End   ----')
Add-Content "$G\stonehearth.log" (($errs | ForEach-Object { $ts + $_ }) -join "`r`n")
$o = Invoke-Launcher report, '--game', $G, '--out', $Work
$zip = ($o -split "`n")[-1].Trim()
Check ($lastExit -eq 0 -and (Test-Path $zip)) "report zip written"
if (Test-Path $zip) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z = [IO.Compression.ZipFile]::OpenRead($zip)
    $all = foreach ($e in $z.Entries) { $r = New-Object IO.StreamReader($e.Open()); $r.ReadToEnd(); $r.Dispose() }
    $z.Dispose()
    $text = $all -join "`n"
    Check ($text -notmatch [regex]::Escape($env:USERNAME) -and $text -notmatch 'f1e9e128-9426') 'no user name and no user id in the report'
    Check ($text -match 'user id is\s+<removed>' -and $text -match '%USERPROFILE%') 'redaction markers present'
    $url = ([regex]::Match($o, 'issue page \([^)]*\): (\S+)')).Groups[1].Value; $dec = [Uri]::UnescapeDataString($url)
    Check ($url -like 'https://github.com/cybermp4/stonehearth_expanded/issues/new?labels=bug&title=*' -and $dec -match ('launcher ' + [regex]::Escape($launcherAsShown)) -and $dec -match 'Windows:\*\* build \d+' -and $dec -match '### Steps to reproduce') "the GitHub issue link: versions, Windows build, the headings ($($url.Length) characters)"
    Check ($dec -notmatch [regex]::Escape($env:USERNAME) -and $dec -notmatch [regex]::Escape($env:COMPUTERNAME) -and $dec -notmatch '[A-Za-z]:\\' -and $dec -notmatch 'Users') 'the issue link holds nothing personal (no user or machine name, no path)'
    Check ($text -notmatch [regex]::Escape($G) -and $text -match '<game folder>\\mods\\some\.smod' -and $text -notmatch 'Contoso' -and $text -match 'OneDrive - <removed>') 'the game folder path and the OneDrive company name are removed too (review item 13)'
    $sumTxt = ($all | Where-Object { $_ -match '^Stonehearth Expanded: launcher' } | Select-Object -First 1)
    Check ($text -notmatch 'Zorblatt|Fenwick|Quillon|Brightwater|76561198000000001' -and $text -match '<name>') 'town, hearthling and Steam-id names are removed from every file (review idea 5)'
    Check ($o -match 'removed: \d+ paths / user and folder names, [1-9]\d* town / hearthling / Steam names') "the report says how much it removed ($(($o -split "`n" | Where-Object { $_ -match '^removed:' })))"
    Check ($sumTxt -match '2 script error|x2' -and $sumTxt -notmatch 'lua runtime error') 'the error digest: the same error with other numbers is one group (x2), the engine echo is dropped (review idea 3)'
    Check ([Uri]::UnescapeDataString($url) -match '\| 2 \| 10:00:01 \| server \| stonehearth/x\.lua:#|\| 2 \| 10:00:01 \| server \|' -and [Uri]::UnescapeDataString($url) -match 'title=Bug: \(stonehearth/x\.lua') 'the issue: the error table (count 2) in the body, the top error in the title'
    Remove-Item -LiteralPath $zip
}

[IO.File]::WriteAllBytes("$G\stonehearth.log", $slKeep); RemoveScratch $saveDir; Remove-Item -LiteralPath "$G\stonehearth_expanded\names.txt"

"== the last game session: ended unexpectedly? (review idea 1; the game side's session marker, a dead pid)"
$deadPid = 4000000; while (Get-Process -Id $deadPid -ErrorAction SilentlyContinue) { $deadPid += 4 }
$start = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - 3600
Set-Content "$G\stonehearth_expanded\last_run.json" ('{"Pid":' + $deadPid + ',"Start":' + $start + ',"Mode":"expanded","Handled":false}')
Set-Content "$G\stonehearth_expanded\session.json" ('{"pid":' + $deadPid + ',"state":"running","heartbeat":' + ($start + 600) + ',"phase":"world"}')
$o = Invoke-Launcher last-run, '--game', $G
Check ($o -match 'ended unexpectedly after about 10 min \(in a game\)') "a session marker still 'running' for a dead game: ended unexpectedly ($o)"
$o = Invoke-Launcher last-run, '--game', $G, '--mark'
$o = Invoke-Launcher last-run, '--game', $G
Check ($o -match 'nothing to report') 'once said (marked), it is not offered again'
Set-Content "$G\stonehearth_expanded\last_run.json" ('{"Pid":' + $deadPid + ',"Start":' + $start + ',"Mode":"expanded","Handled":false}')
Set-Content "$G\stonehearth_expanded\session.json" ('{"pid":' + $deadPid + ',"state":"exited","heartbeat":' + ($start + 600) + ',"phase":"menu"}')
$o = Invoke-Launcher last-run, '--game', $G
Check ($o -match 'nothing to report') 'a normal exit (marker "exited") is nothing to report'
Set-Content "$G\stonehearth_expanded\last_run.json" ('{"Pid":' + $deadPid + ',"Start":' + $start + ',"Mode":"expanded","Handled":false}')
Set-Content "$G\stonehearth_expanded\session.json" ('{"pid":' + $deadPid + ',"state":"crashed","heartbeat":' + ($start + 300) + ',"phase":"menu","code":"0xC0000005"}')
$o = Invoke-Launcher last-run, '--game', $G
Check ($o -match 'after about 5 min \(in the menu\): exception 0xC0000005') "a 'crashed' marker names its exception code ($o)"
Set-Content "$G\stonehearth_expanded\last_run.json" ('{"Pid":' + $deadPid + ',"Start":' + $start + ',"Mode":"expanded","Handled":false}')
Set-Content "$G\stonehearth_expanded\session.json" ('{"pid":' + $deadPid + ',"state":"running","heartbeat":' + ($start + 300) + ',"phase":"menu","code":null}')
$o = Invoke-Launcher last-run, '--game', $G
Check ($o -match 'ended unexpectedly' -and $o -notmatch 'exception 0x0\b|exception :') "a 'running' marker with code null: no 'exception 0x0' (the crash record would add the code) ($o)"
Set-Content "$G\stonehearth_expanded\session.json.ftmp" 'left by a failed rename'   # the uninstall below must remove it too# both files stay: the uninstall below must remove them (stonehearth_expanded\ gone)

"== save backups (user request 2026-11-22): saved_games\ only read, a checked zip outside the game, the last 3 automatic kept"
RemoveScratch $BK
$SG = "$G\saved_games"; $mySaves = "$SG\1111111", "$SG\2222222"
foreach ($d in "$SG\1111111\entities\chunks", "$SG\2222222\a\b\c") { [void][IO.Directory]::CreateDirectory($d) }
Set-Content "$SG\1111111\metadata.json" '{ "name" : "", "town_name" : "Testburg" }'
$rnd = New-Object byte[] (3MB); (New-Object Random 7).NextBytes($rnd); [IO.File]::WriteAllBytes("$SG\1111111\entities\chunks\c0.bin", $rnd)
[IO.File]::WriteAllBytes("$SG\2222222\a\b\c\empty.bin", [byte[]]@()); Set-Content "$SG\2222222\metadata.json" '{ "town_name" : "Zweistadt" }'
$sgBefore = @(TreeHashes $SG)
function BackupFiles { @(Get-ChildItem -LiteralPath $BK -File -ErrorAction SilentlyContinue) }
$o = Invoke-Launcher backup-saves, '--game', $G
$zipB = ($o -split "`n")[-1].Trim()
Check ($lastExit -eq 0 -and $zipB -like "$BK\saves_*.zip" -and (Test-Path -LiteralPath $zipB)) "backup-saves writes a checked zip into the backups folder ($(($o -split "`n" | Where-Object { $_ -match '^backed up' }) -join ''))"
# coordinator 2026-11-23 (two test runs had written zips into the real OneDrive Documents): a DEV build fails closed. Without
# SHEXP_TEST_BACKUP_DIR, or with it inside the real Documents / OneDrive, it refuses (GUARD) and writes nothing there
$realDocs = [Environment]::GetFolderPath('MyDocuments'); $realBk = Join-Path $realDocs 'Stonehearth Expanded'
function RealBkState { if (Test-Path -LiteralPath $realBk) { (@(Get-ChildItem -LiteralPath $realBk -Recurse -Force | ForEach-Object { $_.FullName + '|' + $_.Length + '|' + $_.LastWriteTimeUtc.Ticks }) -join "`n") + '|there' } else { 'absent' } }
$realBefore = RealBkState
$o = Invoke-LauncherEnv @{ SHEXP_TEST_BACKUP_DIR = '' } @('backup-saves', '--game', $G)
Check ($lastExit -eq 3 -and $o -match 'dev build: no save backup into the real Documents' -and $o -match 'is not set') "a dev build without SHEXP_TEST_BACKUP_DIR refuses the save backup (GUARD, exit $lastExit)"
$o = Invoke-LauncherEnv @{ SHEXP_TEST_BACKUP_DIR = (Join-Path $realBk 'Save backups') } @('backup-saves', '--game', $G)
Check ($lastExit -eq 3 -and $o -match 'points into the real Documents') "and with SHEXP_TEST_BACKUP_DIR inside the real Documents (GUARD, exit $lastExit)"
Check ((RealBkState) -eq $realBefore) "nothing written to the real Documents ($realBk $(if ($realBefore -eq 'absent') { 'still absent' } else { 'unchanged' }))"
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zl = @()
if (Test-Path -LiteralPath $zipB) {
    $z = [IO.Compression.ZipFile]::OpenRead($zipB)
    $zl = @($z.Entries | ForEach-Object { $s = $_.Open(); $h = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($s)).Replace('-', ''); $s.Dispose(); $_.FullName.Replace('/', '\') + "`t" + $_.Length + "`t" + $h })
    $z.Dispose()
}
Check ($zl.Count -eq $sgBefore.Count -and -not (Compare-Object $sgBefore $zl)) "the zip holds every save file with the same size and SHA-256 ($($zl.Count) files: nested folders, a 3 MB file, an empty one)"
Check (-not (Compare-Object $sgBefore @(TreeHashes $SG))) 'saved_games\ is byte for byte as it was (only read)'
$lk = [IO.File]::Open("$SG\2222222\metadata.json", 'Open', 'Read', 'None')
try { $o = Invoke-Launcher backup-saves, '--game', $G; $oi = Invoke-Launcher install, '--game', $G, '--payload', $P1 } finally { $lk.Dispose() }
Check ($lastExit -ne 0 -and $oi -match 'save backup failed' -and $oi -match 'Nothing was installed') 'Install stops when the save backup fails (the window asks "Install without a backup?" instead)'
Check ($o -match 'could not be read' -and $o -match '2222222') 'a save file another program holds exclusively stops the backup, and the message names it'
Check ((BackupFiles).Count -eq 1) 'a failed backup leaves no zip or partial behind'
$o = Invoke-LauncherEnv @{ SHEXP_TEST_FREE_BYTES = '1000000' } @('backup-saves', '--game', $G)
Check ($lastExit -ne 0 -and $o -match 'Not enough free disk space' -and (BackupFiles).Count -eq 1) "low disk space: refused before anything is written ($(($o -split "`n")[-1]))"
$o = Invoke-LauncherEnv @{ SHEXP_TEST_BACKUP_CANCEL_AFTER = '1048576' } @('backup-saves', '--game', $G)
Check ($lastExit -ne 0 -and $o -match 'cancelled' -and (BackupFiles).Count -eq 1) 'cancelled after 1 MB: stopped, its partial zip removed'
Set-Content "$BK\notes.txt" 'mine'; Set-Content "$BK\auto_mine.zip" 'not a backup of ours'
foreach ($i in 1..4) { [void](Invoke-Launcher backup-saves, '--game', $G, '--auto'); Start-Sleep -Milliseconds 1100 }
$autos = @(BackupFiles | Where-Object { $_.Name -match '^auto_\d{8}_\d{6}(_\d+)?\.zip$' })
Check ($autos.Count -eq 3) "four automatic backups: the newest 3 are kept ($(($autos | ForEach-Object Name) -join ', '))"
Check ((Test-Path "$BK\notes.txt") -and (Test-Path "$BK\auto_mine.zip") -and (Test-Path -LiteralPath $zipB)) 'pruning never touches other files, nor the backup made with backup-saves'
Check (-not (Compare-Object $sgBefore @(TreeHashes $SG))) 'saved_games\ still byte for byte as it was after all of it'

"== the save backups' folder, chosen by the player (user 2026-11-23: Settings; --cli backup-dir)"
$ini = "$G\stonehearth_expanded\launcher.ini"
function IniDir { $l = @(Get-Content -LiteralPath $ini -ErrorAction SilentlyContinue | Where-Object { $_ -match '^backup_dir=' }); if ($l.Count) { $l[-1].Substring(11) } else { '(no line)' } }
function ZipsIn([string] $d) { @(Get-ChildItem -LiteralPath $d -File -Filter '*.zip' -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { $_.Name + '|' + $_.Length }) }
$CB1 = "$Work\chosen backups 1"; $CB2 = "$Work\chosen backups 2"; $NW = "$Work\no write"; $AF = "$Work\a file.txt"
foreach ($d in $CB1, $CB2) { RemoveScratch $d }
$o = Invoke-Launcher backup-dir, '--game', $G
Check ($lastExit -eq 0 -and $o -match '^save backups: .+ \(the default\)$') "backup-dir shows the folder ($o)"
$st = Invoke-Launcher status, '--game', $G
Check ($st -match '(?m)^save backups: ') "status has the save backups line ($(($st -split "`n" | Where-Object { $_ -match '^save backups' }) -join ''))"
# the refusals: each one says why, exits 1 and changes nothing (launcher.ini, the folder)
$iniBefore = Sha $ini
$realBefore = RealBkState
$sysRoot = [IO.Path]::GetPathRoot([Environment]::GetFolderPath('Windows'))
Set-Content -LiteralPath $AF 'a file, not a folder'
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
if (Test-Path -LiteralPath $NW) { [void](Native 'icacls.exe' @($NW, '/remove:d', "*$sid")); RemoveScratch $NW }
[void][IO.Directory]::CreateDirectory($NW)
# a scratch folder this user cannot add files or folders to (WD,AD only: a plain W would deny SYNCHRONIZE / READ_CONTROL too,
# so the folder could not even be opened or listed)
[void](Native 'icacls.exe' @($NW, '/deny', "*${sid}:(OI)(CI)(WD,AD)"))
try {
    $docsTry = Join-Path $realDocs 'Stonehearth Expanded test folder'
    foreach ($case in @(
            @{ p = "$G\my backups"; re = 'is in the game folder'; what = 'a folder inside the game folder' },
            @{ p = $G; re = 'is in the game folder'; what = 'the game folder itself' },
            @{ p = "$G\saved_games"; re = 'is in the game folder'; what = 'saved_games\ (in the game folder)' },
            @{ p = $sysRoot; re = 'top of the system drive .+ is not used for backups'; what = "the top of the system drive ($sysRoot)" },
            @{ p = 'relative backups'; re = 'Choose a full folder path'; what = 'a relative path' },
            @{ p = "$AF\sub"; re = 'cannot be made or written'; what = 'a folder that cannot be made (a file is in the way)' },
            @{ p = $NW; re = 'cannot be written to'; what = 'a folder that cannot be written (no write access)' },
            @{ p = $Prot; re = 'cannot be used .+protected folder'; what = 'a protected folder (SHEXP_PROTECT)' },
            @{ p = $docsTry; re = 'dev build: not a folder in the real Documents'; what = 'dev build: a folder in the real Documents' })) {
        $o = Invoke-Launcher backup-dir, $case.p, '--game', $G
        Check ($lastExit -eq 1 -and $o -match $case.re -and (Sha $ini) -eq $iniBefore) "refused: $($case.what) (exit $lastExit; '$(($o -split "`n")[-1])')"
    }
    Check (-not (Test-Path -LiteralPath "$G\my backups") -and -not (Test-Path -LiteralPath "$AF\sub") -and -not (Test-Path -LiteralPath $docsTry)) 'the refusals made no folder (in the game folder, under the file, in Documents)'
    Check (@(Get-ChildItem -LiteralPath $NW -Force).Count -eq 0) 'the write test left nothing in the folder it could not write'
    Check ((RealBkState) -eq $realBefore) 'nothing written to the real Documents by the refusals'
} finally { [void](Native 'icacls.exe' @($NW, '/remove:d', "*$sid")) }
$o = Invoke-Launcher set, 'backup_dir', $CB1, '--game', $G
Check ($lastExit -eq 2 -and (Sha $ini) -eq $iniBefore) "'set backup_dir' is refused: backup-dir checks the folder first ($o)"
# another drive's root is fine: a subst drive on a scratch folder (skipped when no drive letter is free)
$sd = @('Q', 'R', 'T', 'U', 'V', 'W') | Where-Object { -not (Test-Path "${_}:\") } | Select-Object -First 1
$SR = "$Work\subst_root"; [void][IO.Directory]::CreateDirectory($SR)
if ($sd) {
    cmd /c "subst ${sd}: `"$SR`"" | Out-Null
    try {
        $o = Invoke-Launcher backup-dir, "${sd}:\", '--game', $G
        Check ($lastExit -eq 0 -and (IniDir) -eq "${sd}:\" -and @(Get-ChildItem -LiteralPath $SR -Force).Count -eq 0) "another drive's root is fine (${sd}:\ = a subst of a scratch folder; the write test left nothing) ($(($o -split "`n")[0]))"
    } finally { cmd /c "subst ${sd}: /d" | Out-Null }
} else { "SKIP  another drive's root (no free drive letter for subst)" }
# chosen: made, kept in launcher.ini, read again by the next start
# (an old launcher.ini's log_detail line: the "Detailed logs" switch was removed in beta 3, L9; ignored, not written again)
Add-Content -LiteralPath $ini -Value 'log_detail=detailed'
$o = Invoke-Launcher backup-dir, $CB1, '--game', $G
Check ($lastExit -eq 0 -and $o -match [regex]::Escape("save backups now go to: $CB1") -and (Test-Path -LiteralPath $CB1) -and @(Get-ChildItem -LiteralPath $CB1 -Force).Count -eq 0) "a chosen folder (with a space; made, the write test left nothing) ($(($o -split "`n")[0]))"
Check ((IniDir) -eq $CB1) "kept in launcher.ini (backup_dir=$(IniDir))"
Check (-not (Select-String -LiteralPath $ini -Pattern '^log_detail=' -Quiet)) 'an old log_detail line is dropped when the launcher writes launcher.ini (L9: Detailed logs removed)'
Check ($o -match 'dev build: SHEXP_TEST_BACKUP_DIR wins') 'dev build: it says the test folder still wins'
$o = Invoke-LauncherEnv @{ SHEXP_TEST_BACKUP_DIR = '' } @('backup-dir', '--game', $G)
Check ($o -eq "save backups: $CB1 (chosen)") "the next start reads it back ($o)"
$st = Invoke-LauncherEnv @{ SHEXP_TEST_BACKUP_DIR = '' } @('status', '--game', $G)
Check ($st -match [regex]::Escape("save backups: $CB1 (chosen)")) 'status shows it too'
# dev build: SHEXP_TEST_BACKUP_DIR still wins over the chosen folder
$bkBefore = @(ZipsIn $BK).Count
$o = Invoke-Launcher backup-saves, '--game', $G
Check ($lastExit -eq 0 -and (LastLine $o) -like "$BK\saves_*.zip" -and @(ZipsIn $CB1).Count -eq 0) "dev build: with SHEXP_TEST_BACKUP_DIR the backup still goes to the test folder, not the chosen one ($(LastLine $o))"
RemoveScratch (LastLine $o)
# without it: the chosen folder (outside Documents) is used; the keep-3 rotation only in that folder
Set-Content "$CB1\notes.txt" 'mine'; Set-Content "$CB1\auto_mine.zip" 'not a backup of ours'
$bkZips = ZipsIn $BK
$paths = @()
foreach ($i in 1..4) { $o = Invoke-LauncherEnv @{ SHEXP_TEST_BACKUP_DIR = '' } @('backup-saves', '--game', $G, '--auto'); $paths += LastLine $o; Start-Sleep -Milliseconds 1100 }
$autos1 = @(Get-ChildItem -LiteralPath $CB1 -File | Where-Object { $_.Name -match '^auto_\d{8}_\d{6}(_\d+)?\.zip$' })
Check ($lastExit -eq 0 -and $paths[-1] -like "$CB1\auto_*.zip" -and (Test-Path -LiteralPath $paths[-1])) "the chosen folder gets the backups; the message has the zip's full path ($($paths[-1]))"
Check ($autos1.Count -eq 3) "four automatic backups in the chosen folder: the newest 3 are kept ($(($autos1 | ForEach-Object Name) -join ', '))"
Check ((Test-Path "$CB1\notes.txt") -and (Test-Path "$CB1\auto_mine.zip")) 'the rotation never touches other files in the chosen folder'
Check (-not (Compare-Object $bkZips (ZipsIn $BK))) "the rotation never touches another folder's backups (the test folder's $($bkZips.Count) zips unchanged)"
Check ((RealBkState) -eq $realBefore) 'nothing written to the real Documents'
# changing it moves nothing, and says where the earlier ones are
$cb1Zips = ZipsIn $CB1
$o = Invoke-Launcher backup-dir, $CB2, '--game', $G
Check ($lastExit -eq 0 -and (IniDir) -eq $CB2 -and $o -match [regex]::Escape("earlier backups stay in: $CB1 (3 zip file(s), not moved)")) "changed: the old backups stay, and it says where ($(($o -split "`n" | Where-Object { $_ -match '^earlier' }) -join ''))"
Check (-not (Compare-Object $cb1Zips (ZipsIn $CB1))) 'the earlier zips are where they were, byte for byte the same files'
foreach ($i in 1..4) { [void](Invoke-LauncherEnv @{ SHEXP_TEST_BACKUP_DIR = '' } @('backup-saves', '--game', $G, '--auto')); Start-Sleep -Milliseconds 1100 }
Check (@(ZipsIn $CB2).Count -eq 3 -and -not (Compare-Object $cb1Zips (ZipsIn $CB1))) "the new folder rotates on its own (3 there); the old folder's automatic backups are not pruned ($(@(ZipsIn $CB1).Count) there)"
# a hand-edited launcher.ini: a chosen folder in the game folder or in the real Documents is refused when the backup runs
$iniText = [IO.File]::ReadAllText($ini)
try {
    [IO.File]::WriteAllText($ini, ($iniText -replace '(?m)^backup_dir=.*$', "backup_dir=$G\hand edited"))
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_BACKUP_DIR = '' } @('backup-saves', '--game', $G)
    Check ($lastExit -eq 1 -and $o -match 'inside the game folder' -and -not (Test-Path -LiteralPath "$G\hand edited")) "a hand-edited folder in the game folder: the backup stops, nothing made ($(($o -split "`n")[-1]))"
    [IO.File]::WriteAllText($ini, ($iniText -replace '(?m)^backup_dir=.*$', "backup_dir=$docsTry"))
    $o = Invoke-LauncherEnv @{ SHEXP_TEST_BACKUP_DIR = '' } @('backup-saves', '--game', $G)
    Check ($lastExit -eq 3 -and $o -match 'the chosen backup folder is in the real Documents' -and -not (Test-Path -LiteralPath $docsTry) -and (RealBkState) -eq $realBefore) "dev build: a hand-edited folder in the real Documents is refused (GUARD), nothing written ($(($o -split "`n")[-1]))"
} finally { [IO.File]::WriteAllText($ini, $iniText) }
# Default: back to Documents (a dev build without the test folder then refuses, as before)
$o = Invoke-Launcher backup-dir, '--default', '--game', $G
Check ($lastExit -eq 0 -and (IniDir) -eq '' -and $o -match 'save backups now go to: .+Save backups' -and $o -match [regex]::Escape("earlier backups stay in: $CB2 (3 zip file(s), not moved)")) "Default: back to the folder in Documents, the chosen folder's backups stay ($(($o -split "`n")[0]))"
$o = Invoke-LauncherEnv @{ SHEXP_TEST_BACKUP_DIR = '' } @('backup-saves', '--game', $G)
Check ($lastExit -eq 3 -and $o -match 'is not set' -and (RealBkState) -eq $realBefore) 'dev build: after Default, without SHEXP_TEST_BACKUP_DIR the backup is refused again (GUARD), nothing in Documents'
foreach ($d in $CB1, $CB2, $SR, $NW, $AF) { if (Test-Path -LiteralPath $d) { RemoveScratch $d } }
foreach ($d in $mySaves) { RemoveScratch $d }
$o = Invoke-Launcher backup-saves, '--game', $G
Check ($lastExit -eq 0 -and $o -match 'nothing to back up') 'no saves: nothing to back up, no zip'

"== security review 2026-11-23 L1: nothing is written or deleted through a link in the game folder (junctions to scratch folders)"
$AU = "$G\mods\stonehearth_expanded_ace\ui"; $OUTU = "$Work\l1_outside_ui"; RemoveScratch $OUTU
[void](Invoke-Launcher expanded, '--game', $G)
$uiJs = Get-ChildItem -LiteralPath $AU -File -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $uiJs) { Check $false "L1: the ACE fixes mod's ui\ has a file to test with ($AU)" } else {
    $jsName = $uiJs.Name; $js = [IO.File]::ReadAllBytes($uiJs.FullName)
    Move-Item -LiteralPath $AU -Destination $OUTU
    cmd /c mklink /J "$AU" "$OUTU" | Out-Null
    try {
        Remove-Item -LiteralPath "$OUTU\$jsName"   # (in the outside folder itself: the launcher now wants to write it again)
        $outB = @(TreeHashes $OUTU)
        $o = Invoke-Launcher expanded, '--game', $G
        Check ($lastExit -eq 3 -and $o -match 'through a link' -and -not (Compare-Object $outB @(TreeHashes $OUTU))) "a junction at mods\stonehearth_expanded_ace\ui: the write is refused (GUARD), nothing lands where it points ($(($o -split "`n")[-1]))"
        [IO.File]::WriteAllBytes("$OUTU\$jsName", $js); $outB = @(TreeHashes $OUTU)
        $o = Invoke-LauncherEnv @{ SHEXP_TEST_WORKSHOP_DIR = $WSN } @('expanded', '--game', $G)   # no ACE: the mod's files are deleted
        Check ($lastExit -eq 3 -and $o -match 'through a link' -and -not (Compare-Object $outB @(TreeHashes $OUTU))) 'the delete (ACE gone: the mod''s files go) is refused too: the folder it points to keeps its file'
    } finally {
        cmd /c rmdir "$AU" | Out-Null   # the junction only
        if (Test-Path -LiteralPath $OUTU) { Move-Item -LiteralPath $OUTU -Destination $AU }
    }
    $o = Invoke-Launcher expanded, '--game', $G
    Check ($lastExit -eq 0 -and (AllWanted)) 'the link replaced by the real folder: the next start puts everything in place again'
}
$XS = "$G\x64\stonehearth_expanded"; $OUTX = "$Work\l1_outside_stonehearth_expanded"; RemoveScratch $OUTX
Move-Item -LiteralPath $XS -Destination $OUTX
cmd /c mklink /J "$XS" "$OUTX" | Out-Null
try {
    Remove-Item -LiteralPath "$OUTX\stonehearth_expanded.dll"   # Repair wants to write it again
    $outB = @(TreeHashes $OUTX)
    $o = Invoke-Launcher repair, '--game', $G
    Check ($lastExit -eq 3 -and $o -match 'through a link' -and -not (Compare-Object $outB @(TreeHashes $OUTX))) "x64\stonehearth_expanded a junction: Repair refuses to write through it (GUARD), nothing lands where it points ($(($o -split "`n")[-1]))"
} finally {
    cmd /c rmdir "$XS" | Out-Null
    if (Test-Path -LiteralPath $OUTX) { Move-Item -LiteralPath $OUTX -Destination $XS }
}
$o = Invoke-Launcher repair, '--game', $G
Check ($lastExit -eq 0 -and (Test-Path -LiteralPath "$XS\stonehearth_expanded.dll") -and (AllWanted)) 'the real folder back: Repair puts the hook back'

"== uninstall: byte for byte (with the player's features.user.ini, a kill switch file and ShUiHost's logs)"
Set-Content "$G\x64\stonehearth_expanded\features.user.ini" "mh_early=1"; Set-Content "$G\x64\stonehearth_expanded\DISABLE" ''
[void][IO.Directory]::CreateDirectory("$G\x64\stonehearth_expanded\uihost")
Set-Content "$G\x64\stonehearth_expanded\uihost\cef.log" 'x'; Set-Content "$G\x64\stonehearth_expanded\uihost\shuihost.log" 'x'   # as the first dev-copy test left them
# the hook's mod hash cache (mod_hash_cache=1): the clean-install test 2026-11-22 found it left behind after the uninstall
[void][IO.Directory]::CreateDirectory("$G\stonehearth_expanded_cache"); Set-Content "$G\stonehearth_expanded_cache\mod_hashes.tsv" "file`t1`tabc`tC:\x.smod"
# a poisoned install.json: "Added" entries pointing outside x64\stonehearth_expanded must never be deleted
Set-Content "$Work\canary.txt" 'must survive'; Set-Content "$G\canary_root.txt" 'must survive'
$jp = "$G\stonehearth_expanded\install.json"; $jt = [IO.File]::ReadAllText($jp)
$jt = $jt.Replace('"Added": [', '"Added": [' + "`n" + '    "x64\\stonehearth_expanded\\..\\..\\..\\canary.txt",' + "`n" + '    "canary_root.txt",')
[IO.File]::WriteAllText($jp, $jt); Copy-Item $jp "$jp.bak" -Force
# a dangling junction in mods\ (a mod folder linked from elsewhere, then deleted): the leftover listing threw in the middle
# of the uninstall (review item 2)
$jtg = "$Work\junction_target"; [void][IO.Directory]::CreateDirectory($jtg)
cmd /c mklink /J "$G\mods\dangling_link" "$jtg" | Out-Null; Remove-Item -LiteralPath $jtg
# Steam's launch option set by "Set it for me" (fixture Steam): the uninstall puts it back first (user 2026-11-23)
$o = Invoke-LauncherEnv $loIdle @('launch-option', 'set', '--game', $G)
Check ($lastExit -eq 0 -and (LoText '101').Contains($l101)) 'before the uninstall: the launch option set (fixture Steam)'
$o = Invoke-LauncherEnv $loIdle @('uninstall', '--game', $G)
$o
Check ($o -match 'steam launch option: Account 101: put back' -and $o -match 'steam launch option: Account 202: put back' -and (LoSame @('101', '202', '303', '404', '505', '606'))) 'the uninstall put Steam''s launch option back first: every fixture file byte for byte as before'
Check ((LoBaks).Count -eq 0) "and removed the launcher's copies of those files ($((LoBaks).Count) left; security review 2026-11-23)"
Get-ChildItem -LiteralPath $SF -Recurse -Filter 'localconfig.vdf.shexp_*.bak' | Remove-Item
Check ($lastExit -eq 0) 'uninstall exit 0 (with a dangling junction in mods\)'
Check ($o -match 'your save backups stay in' -and (BackupFiles).Count -ge 4) 'the uninstall leaves the save backups and says where they are'
Check (-not (Test-Path "$env:TEMP\StonehearthExpanded_uninstall.log")) 'nothing of ours left in TEMP (the uninstall log is deleted once everything is printed)'
cmd /c rmdir "$G\mods\dangling_link" | Out-Null   # the junction only
Check (-not (Test-Path "$G\stonehearth_expanded")) 'stonehearth_expanded folder removed (the CLI ran from launcher\build, logs not kept)'
Check (-not (Test-Path "$G\x64\stonehearth_expanded")) 'x64\stonehearth_expanded removed, features.user.ini and DISABLE included'
Check (-not (Test-Path "$G\stonehearth_expanded_cache") -and $o -match 'removed stonehearth_expanded_cache\\mod_hashes\.tsv') 'the hook''s stonehearth_expanded_cache\mod_hashes.tsv removed (and said so), the empty folder too'
Check ((Test-Path "$Work\canary.txt") -and (Test-Path "$G\canary_root.txt")) 'bad "Added" entries (outside x64\stonehearth_expanded, "..") were not deleted'
Remove-Item -LiteralPath "$Work\canary.txt", "$G\canary_root.txt"

"== fresh install killed half way, then Install finishes it, then uninstall (with a mods\stonehearth_expanded_ace that is not ours)"
[void][IO.Directory]::CreateDirectory("$G\mods\stonehearth_expanded_ace"); Set-Content "$G\mods\stonehearth_expanded_ace\foreign_marker.txt" 'a dev deploy'
Check (Invoke-Fault 'replace-noted:x64\libeay32.dll' @('install', '--game', $G, '--payload', $P1)) 'fresh install killed at the OpenSSL DLL'
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -ne 0 -and $o -match 'install was interrupted') 'Play refuses it'
[void][IO.Directory]::CreateDirectory("$G\saved_games\3333333"); Set-Content "$G\saved_games\3333333\metadata.json" '{ "town_name" : "Drittdorf" }'
$o = Invoke-Launcher install, '--game', $G, '--payload', $P1
Check ($lastExit -eq 0 -and (AllWanted)) 'Install finishes it'
Check ($o -match 'save backup: 1 files, .*checked -> .*\\auto_\d{8}_\d{6}') "and backed up the saves first ($(($o -split "`n" | Where-Object { $_ -match '^save backup' }) -join ''))"
RemoveScratch "$G\saved_games\3333333"
Check ((Test-Path "$G\stonehearth_expanded\backup\foreign_stonehearth_expanded_ace\foreign_marker.txt") -and (Test-Path "$G\mods\stonehearth_expanded_ace\manifest.json") -and -not (Test-Path "$G\mods\stonehearth_expanded_ace\foreign_marker.txt")) 'the folder that was not ours was moved aside (stonehearth_expanded\backup), ours is in place'
$o = Invoke-Launcher uninstall, '--game', $G
Check ($lastExit -eq 0 -and (AllStock)) 'and uninstalls'
Check ((Test-Path "$G\mods\stonehearth_expanded_ace\foreign_marker.txt") -and @(Get-ChildItem -LiteralPath "$G\mods\stonehearth_expanded_ace" -Recurse -File).Count -eq 1) 'the uninstall put the earlier folder back, exactly as it was (only its own file)'
RemoveScratch "$G\mods\stonehearth_expanded_ace"
$after = TreeHashes $G
$diff = Compare-Object $before $after
if ($diff) { $diff | Format-Table -AutoSize | Out-String -Width 250 }
Check (-not $diff) 'game tree identical to before the first install (every path, size and SHA-256)'

"== an update of an install of the same layout (beta 3, docs\launcher_design.md section 34): an older install updated in place (killed once), a downgrade refused, an install newer than this launcher left alone"
# its own fake game; the helpers above (AllWanted, AllStock, Invoke-Fault) read $G, so $G is this game from here on
$G = "$Work\game_upd"; RemoveScratch $G
foreach ($f in $managed + 'x64\stonehearthd.dll', 'x64\steam_api64.dll', 'steam_appid.txt', 'Stonehearth.exe', 'mods\stonehearth_tests.smod') {
    New-Item -ItemType Directory -Force (Split-Path "$G\$f") | Out-Null
    Copy-Item "$Source\$f" "$G\$f"
}
$updBefore = @(TreeHashes $G)
$PO = "$Work\payload_old"; $PN = "$Work\payload_new"; foreach ($p in $PO, $PN) { RemoveScratch $p }
$null = Native "$Bin\shexp_payload.exe" (@('--out', $PO, '--version', '0.9.0-beta1') + $common); $okOld = $lastExit -eq 0
$null = Native "$Bin\shexp_payload.exe" (@('--out', $PN, '--version', '0.9.0-beta2') + $common)
Check ($okOld -and $lastExit -eq 0) 'payloads 0.9.0-beta1 (the older install) and 0.9.0-beta2 (the update) built'
$o = Invoke-Launcher install, '--game', $G, '--payload', $PO
Check ($lastExit -eq 0 -and (AllWanted)) "the older version is installed ($(($o -split "`n")[-1]))"
# what an update must keep: a launcher setting, the player's switch change, the stock backups
$null = Invoke-Launcher set, 'auto_close', '0', '--game', $G
Set-Content -LiteralPath "$G\x64\stonehearth_expanded\features.user.ini" "# mine`r`nmh_early=1"
function KeptByUpdate { @(TreeHashes "$G\stonehearth_expanded\backup") + @("features.user.ini`t" + (Sha "$G\x64\stonehearth_expanded\features.user.ini")) + @(Get-Content -LiteralPath "$G\stonehearth_expanded\launcher.ini" | Where-Object { $_ -match '^auto_close=' }) }
$keptBefore = KeptByUpdate
Check ($keptBefore -contains 'auto_close=0') 'stand-in for the player''s settings: auto_close=0 in launcher.ini'
Check (Invoke-Fault 'install-payload' @('install', '--game', $G, '--payload', $PN)) 'the update is killed after the payload swap'
$o = Invoke-Launcher status, '--game', $G
Check ($o -match 'installed: 0\.9\.0-beta1, mode expanded, PENDING install') "the journal says so: the update pending, the old version still recorded ($(($o -split "`n" | Where-Object { $_ -match '^installed' }) -join ''))"
$o = Invoke-Launcher expanded, '--game', $G
Check ($lastExit -ne 0 -and $o -match 'install was interrupted') 'PLAY refuses the interrupted update'
$o = Invoke-Launcher install, '--game', $G, '--payload', $PN
Check ($lastExit -eq 0 -and (AllWanted)) "Install again (the window's UPDATE) finishes the update ($(($o -split "`n")[-1]))"
$o = Invoke-Launcher status, '--game', $G
Check ($o -match 'installed: 0\.9\.0-beta2, mode expanded' -and $o -notmatch 'PENDING' -and $o -match 'payload: 0\.9\.0-beta2') 'updated in place: the new version recorded and its payload installed'
Check (-not (Compare-Object $keptBefore (KeptByUpdate))) 'the update kept the stock backups, launcher.ini''s auto_close=0 and features.user.ini'
# the version rule and the window's update offer (Manager.UpdateOffered), in a child PowerShell
$verProbe = "$Work\versions_probe.ps1"
Set-Content -LiteralPath $verProbe -Encoding utf8 -Value @'
param([string] $exe, [string] $game)
$asm = [Reflection.Assembly]::LoadFile($exe)
$cmp = $asm.GetType('ShExp.Versions', $true).GetMethod('Compare')
foreach ($pair in '1.0.0-beta3|1.0.0-beta10', '1.0.0-beta10|1.0.0-rc1', '1.0.0-rc1|1.0.0', '1.0.0|1.0.1', '1.0.0-beta3|1.0.0-BETA3', '2.0.0|1.9.9', '1.0.0-test2|1.0.0-beta1', '|1.0.0') {
    $x = $pair.Split('|'); $r = $cmp.Invoke($null, [object[]]@([string]$x[0], [string]$x[1]))
    "cmp $pair = $(if ($null -eq $r) { 'null' } else { $r })"
}
$mgr = [Activator]::CreateInstance($asm.GetType('ShExp.Manager', $true), [object[]]@([string]$game))
foreach ($pv in '0.9.0-beta3', '0.9.0-beta2', '0.9.0-beta1', '1.0.0-test9') { "offer $pv = " + $mgr.UpdateOffered([string]$pv) }
'@
$vo = (& powershell -NoProfile -ExecutionPolicy Bypass -File $verProbe -exe $Exe -game $G 2>&1 | Out-String).Trim()
$wantCmp = 'cmp 1.0.0-beta3|1.0.0-beta10 = -1', 'cmp 1.0.0-beta10|1.0.0-rc1 = -1', 'cmp 1.0.0-rc1|1.0.0 = -1', 'cmp 1.0.0|1.0.1 = -1', 'cmp 1.0.0-beta3|1.0.0-BETA3 = 0', 'cmp 2.0.0|1.9.9 = 1', 'cmp 1.0.0-test2|1.0.0-beta1 = null', 'cmp |1.0.0 = null'
Check (@($wantCmp | Where-Object { $vo -notmatch [regex]::Escape($_) }).Count -eq 0) "versions: beta3 < beta10 < rc1 < 1.0.0 < 1.0.1; labels other than alpha / beta / rc are not compared ($((@($vo -split "`r?`n") | Where-Object { $_ -like 'cmp*' }) -join '; '))"
Check ($vo -match 'offer 0\.9\.0-beta3 = True' -and $vo -match 'offer 0\.9\.0-beta2 = False' -and $vo -match 'offer 0\.9\.0-beta1 = False' -and $vo -match 'offer 1\.0\.0-test9 = False') "the window offers UPDATE only for a newer release version ($((@($vo -split "`r?`n") | Where-Object { $_ -like 'offer*' }) -join '; '))"
# a downgrade: refused before anything changes
function UpdState { @($managed | ForEach-Object { Sha "$G\$_" }) + @(Sha "$G\stonehearth_expanded\payload\payload.json") + @(Get-ChildItem -LiteralPath "$G\x64\stonehearth_expanded" -Recurse -File | ForEach-Object { $_.Name + "`t" + (Sha $_.FullName) }) }
$s0 = UpdState
$o = Invoke-Launcher install, '--game', $G, '--payload', $PO
Check ($lastExit -ne 0 -and $o -match 'older than the installed 0\.9\.0-beta2' -and $o -match 'Nothing was changed') "a downgrade (0.9.0-beta1 over 0.9.0-beta2) is refused ($(($o -split "`n")[-1]))"
$o = Invoke-Launcher status, '--game', $G
Check (-not (Compare-Object $s0 (UpdState)) -and $o -match 'installed: 0\.9\.0-beta2, mode expanded' -and $o -notmatch 'PENDING') 'the downgrade changed nothing: game files, installed payload, hook folder, journal'
# an install newer than this launcher (stand-in: install.json says 9.0.0; then a newer journal format): every change and
# every start refused with the reason, nothing changed
$jp = "$G\stonehearth_expanded\install.json"; $jOrig = [IO.File]::ReadAllText($jp)
foreach ($case in @(@('version 9.0.0', '("Version"\s*:\s*)"0\.9\.0-beta2"', '${1}"9.0.0"'), @('journal format 2', '("Format"\s*:\s*)1\b', '${1}2'))) {
    $jNew = [regex]::Replace($jOrig, $case[1], $case[2])
    if ($jNew -eq $jOrig) { Check $false "stand-in for $($case[0]): install.json not changed (its format?)"; continue }
    [IO.File]::WriteAllText($jp, $jNew)
    $s0 = UpdState
    $refused = New-Object Collections.Generic.List[string]
    foreach ($cl in "install`t--payload`t$PN", 'repair', 'expanded', 'stock', 'uninstall', "set`tauto_close`t1") {
        $parts = @($cl -split "`t")
        $o = Invoke-Launcher (@($parts[0], '--game', $G) + @($parts | Select-Object -Skip 1))
        if ($lastExit -ne 0 -and $o -match 'newer than this launcher' -and $o -match 'changes nothing and starts nothing') { $refused.Add($parts[0]) }
    }
    $o = Invoke-Launcher status, '--game', $G
    Check ($refused.Count -eq 6 -and $o -match 'newer than this launcher: ') "an install newer than this launcher ($($case[0])): install, repair, PLAY, Play without Expanded, uninstall and a setting refused, status says so (refused: $($refused -join ', '))"
    Check (-not (Compare-Object $s0 (UpdState)) -and [IO.File]::ReadAllText($jp) -eq $jNew -and (KeptByUpdate) -contains 'auto_close=0') "($($case[0])) nothing changed: game files, installed payload, hook folder, install.json, launcher.ini"
}
[IO.File]::WriteAllText($jp, $jOrig)
$o = Invoke-Launcher uninstall, '--game', $G
Check ($lastExit -eq 0 -and (AllStock)) 'the updated install uninstalls'
$diff = Compare-Object $updBefore @(TreeHashes $G)
if ($diff) { $diff | Format-Table -AutoSize | Out-String -Width 250 }
Check (-not $diff) 'after the update and the uninstall the game tree is as before the older install (every path, size and SHA-256)'
RemoveScratch $G; foreach ($p in $PO, $PN) { RemoveScratch $p }

foreach ($d in "$Work\via_junction") { if (Test-Path $d) { cmd /c rmdir "$d" | Out-Null } }   # the junction only, not its target
""
"$($n - $fail) of $n passed"
if ($fail) { exit 1 }
