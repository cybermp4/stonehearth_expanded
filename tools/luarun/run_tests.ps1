# run_tests.ps1 - run the Lua offline tests (tools\luarun\tests\run_list.txt) with luarun.exe, on one or more Lua DLLs.
# The tests load our mods (mods\) together with the game's own scripts, unpacked here from the stock archives, and for
# the ACE fixes with ACE's scripts. Nothing of the game is changed: the archives are only read, everything unpacked goes
# into -Work.
#
# Usage (from anywhere):
#   powershell -File tools\luarun\run_tests.ps1 -StockSmods <folder with the stock stonehearth.smod + radiant.smod>
#       -Ace <the stonehearth_ace folder, or stonehearth_ace.smod> [-LuaDll <dll>[,<dll>]] [-Work <scratch folder>]
#       [-Only <name pattern>] [-Hunter <folder>] [-CyHunter <folder>] [-MatEntries <file>] [-CandledarkSmod <ace_candledark.smod>]
#       [-EventAce <a Workshop ACE 0.9.6.21b stonehearth_ace folder, for event_menu_music_test>]
#   -Hunter      The Hunter's whole mod folder (Workshop 2232330782); -CyHunter: the user's Hunter Tweaks folder
#                (cy_hunter_changes, Workshop 3761607718). Tests that need one are skipped without it.
#   -StockSmods  the game's ORIGINAL archives (version 1.1.0.949). After Stonehearth Expanded is installed, the launcher
#                keeps them in <game>\stonehearth_expanded\backup; a game without Expanded has them in <game>\mods.
#   -LuaDll      default: our build (hook\lua51\build\lua-5.1.5.dll). Add the game's original DLL to run every test on
#                both, as the project does before a release.
#   -Only        run only the tests whose name matches this regular expression.
# Our changed game files: patches\smod\ (the developers' working copies) when present, else rebuilt into -Work from the
# stock archives + patches\smod_diff\ with the launcher's own diff code.
# Exit code: 0 = no test failed (skipped tests do not fail the run), 1 = at least one failed.
param([string] $StockSmods = 'C:\Dev\Stonehearth\stonehearth_expanded_smods\original',
      [string] $Ace = 'C:\Dev\ace_workshop_0.9.6.22b\stonehearth_ace',
      [string[]] $LuaDll = @(),
      [string] $Work = (Join-Path $env:TEMP 'stonehearth_expanded_luatests'),
      [string] $Only = '',
      [string] $Hunter = 'C:\Dev\user_mod_refs\hunter_2232330782\hunter',
      [string] $CyHunter = 'C:\Dev\user_mod_refs\cy_hunter_changes_zip\cy_hunter_changes',
      [string] $MatEntries = '',
      [string] $CandledarkSmod = '',
      [string] $EventAce = 'C:\Dev\ace_workshop_0.9.6.21b\stonehearth_ace')
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $repo 'tools\smod_lib.ps1')
if ($LuaDll.Count -eq 1 -and $LuaDll[0] -match ',') { $LuaDll = $LuaDll[0].Split(',') }   # powershell -File passes one string
if ($LuaDll.Count -eq 0) { $LuaDll = @(Join-Path $repo 'hook\lua51\build\lua-5.1.5.dll') }
foreach ($d in $LuaDll) { if (-not (Test-Path -LiteralPath $d)) { throw "Lua DLL not found: $d (build ours with hook\lua51\build_lua.cmd, or pass -LuaDll)" } }
foreach ($m in 'stonehearth', 'radiant') {
    if (-not (Test-Path -LiteralPath (Join-Path $StockSmods "$m.smod"))) { throw "$m.smod not found in $StockSmods (-StockSmods)" }
}
New-Item -ItemType Directory -Force $Work | Out-Null

# ---- luarun.exe
$luarun = Join-Path $PSScriptRoot 'luarun.exe'
if (-not (Test-Path $luarun)) {
    # vcvars prints a harmless vswhere line on stderr: under 'Stop' PowerShell 5.1 would turn it into an error
    $ErrorActionPreference = 'Continue'; $o = & cmd /c (Join-Path $PSScriptRoot 'build.cmd') 2>&1; $ErrorActionPreference = 'Stop'
    if (-not (Test-Path $luarun)) { $o | Write-Host; throw 'luarun.exe did not build (tools\luarun\build.cmd)' }
}

# ---- the stock scripts: unpacked once per archive (a stamp file holds the archive's SHA-256)
function Expand-Smod([string] $smod, [string] $dest) {
    $sha = (Get-FileHash -Algorithm SHA256 -LiteralPath $smod).Hash
    $stamp = Join-Path $dest '.source_sha256'
    if ((Test-Path $stamp) -and ((Get-Content $stamp -Raw).Trim() -eq $sha)) { return }
    if (Test-Path $dest) { Remove-Item $dest -Recurse -Force -Confirm:$false }
    New-Item -ItemType Directory -Force $dest | Out-Null
    [IO.Compression.ZipFile]::ExtractToDirectory($smod, $dest)
    Set-Content -LiteralPath $stamp -Value $sha -Encoding ascii
}
$stock = Join-Path $Work 'stock'; $radiantRoot = Join-Path $Work 'radiant'
Expand-Smod (Join-Path $StockSmods 'stonehearth.smod') $stock
Expand-Smod (Join-Path $StockSmods 'radiant.smod') $radiantRoot

# ---- ACE: a folder, or an archive unpacked into -Work
$aceDir = ''
if ($Ace -and (Test-Path -LiteralPath $Ace)) {
    if ((Get-Item -LiteralPath $Ace).PSIsContainer) { $aceDir = (Resolve-Path $Ace).Path }
    else { $aceX = Join-Path $Work 'ace'; Expand-Smod $Ace $aceX; $aceDir = Join-Path $aceX 'stonehearth_ace' }
}

# ---- our changed game files
$root = $repo; $patched = Join-Path $repo 'patches\smod'
if (-not (Test-Path $patched)) {
    $root = Join-Path $Work 'root'; $patched = Join-Path $root 'patches\smod'
    if (Test-Path $root) { Remove-Item $root -Recurse -Force -Confirm:$false }
    New-Item -ItemType Directory -Force $patched | Out-Null
    New-Item -ItemType Junction -Path (Join-Path $root 'mods') -Target (Join-Path $repo 'mods') | Out-Null
    $diffs = Join-Path $repo 'patches\smod_diff'
    foreach ($f in Get-ChildItem $diffs -Recurse -File -Filter *.shdiff) {
        $rel = $f.FullName.Substring($diffs.Length + 1); $rel = $rel.Substring(0, $rel.Length - '.shdiff'.Length)
        $entry = $rel.Replace('\', '/'); $mod = $entry.Split('/')[0]
        $base = Read-SmodEntry (Join-Path $StockSmods "$mod.smod") $entry
        $out = Join-Path $patched $rel
        New-Item -ItemType Directory -Force (Split-Path $out) | Out-Null
        [IO.File]::WriteAllBytes($out, [ShExp.LineDiff]::Apply($base, [IO.File]::ReadAllBytes($f.FullName)))
    }
}

# ---- generated test data (event_menu_music_test): its premises are the data of Workshop ACE 0.9.6.21b (0.9.6.22 moved
# Firstbloom to "inactive"; docs\ace_0.9.6.22_audit.md, "not a break"), so the data comes from a 0.9.6.21b copy only
$eventData = Join-Path $Work 'ace_event_data_0.9.6.21b.lua'
if ($EventAce -and (Test-Path -LiteralPath $EventAce) -and -not (Test-Path $eventData)) {
    $a = @{ Out = $eventData; Ace = (Resolve-Path $EventAce).Path; StockSmod = (Join-Path $StockSmods 'stonehearth.smod') }
    if ($CandledarkSmod) { $a.Addon = $CandledarkSmod }
    try { & (Join-Path $PSScriptRoot 'tests\event_menu_music_data.ps1') @a *>&1 | Out-Null } catch { }
}
if (-not (Test-Path $eventData)) { $eventData = '' }

$values = [ordered]@{
    '{stonehearth}' = (Join-Path $stock 'stonehearth'); '{radiant}' = (Join-Path $radiantRoot 'radiant'); '{stock}' = $stock
    '{ace}' = $aceDir; '{patched}' = $patched; '{root}' = $root; '{work}' = $Work; '{event_data}' = $eventData
    '{hunter}' = $(if ($Hunter -and (Test-Path -LiteralPath $Hunter)) { (Resolve-Path $Hunter).Path } else { '' })
    '{cy_hunter}' = $(if ($CyHunter -and (Test-Path -LiteralPath $CyHunter)) { (Resolve-Path $CyHunter).Path } else { '' })
    '{mat_entries}' = $(if ($MatEntries -and (Test-Path -LiteralPath $MatEntries)) { (Resolve-Path $MatEntries).Path } else { '' })
}
function Quote([string] $a) { if ($a -eq '') { return '""' } if ($a -match '[\s"]') { return '"' + $a.Replace('"', '\"') + '"' } return $a }

# ---- run
$pass = 0; $fail = 0; $skip = 0; $failed = @()
foreach ($line in Get-Content (Join-Path $PSScriptRoot 'tests\run_list.txt')) {
    if ($line -match '^\s*(#|$)') { continue }
    $parts = @($line.Trim() -split '\s+'); $name = $parts[0]
    if ($Only -and $name -notmatch $Only) { continue }
    $args2 = @(); $why = ''
    foreach ($p in $parts[1..($parts.Count - 1)]) {
        if ($parts.Count -eq 1) { break }
        if ($p -eq '""') { $args2 += ''; continue }
        foreach ($k in $values.Keys) {
            if ($p.Contains($k)) { if (-not $values[$k]) { $why = "no $k" } else { $p = $p.Replace($k, $values[$k]) } }
        }
        if (-not $why -and $p -match '^mods/' -and -not (Test-Path (Join-Path $repo $p))) { $why = "$p is not in this checkout" }
        if (-not $why -and $p -match '[\\/]' -and $p -notmatch '^mods/' -and -not (Test-Path -LiteralPath $p)) { $why = "missing $p" }
        $args2 += $p.Replace('/', '\')
    }
    if ($why) { Write-Host ("SKIP  {0} ({1})" -f $name, $why); $skip++; continue }
    foreach ($dll in $LuaDll) {
        $psi = New-Object Diagnostics.ProcessStartInfo $luarun
        $psi.Arguments = (@($dll, (Join-Path $PSScriptRoot "tests\$name.lua")) + $args2 | ForEach-Object { Quote $_ }) -join ' '
        $psi.WorkingDirectory = $repo; $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $pr = [Diagnostics.Process]::Start($psi)
        $errTask = $pr.StandardError.ReadToEndAsync(); $out = $pr.StandardOutput.ReadToEnd(); $pr.WaitForExit()
        $text = ($out + "`n" + $errTask.Result).Trim()
        $last = @($text -split "`r?`n" | Where-Object { $_.Trim() })[-1]
        # case-sensitive: "PASS (0 failures)" is a pass, "FAIL: ..." / "FAILED" is not
        $ok = ($pr.ExitCode -eq 0) -and ($last -cnotmatch '\bFAIL') -and ($text -cnotmatch '(?m)^(RUN|LOAD) ERROR')
        $tag = Split-Path $dll -Leaf
        if ($ok) { $pass++; Write-Host ("PASS  {0} [{1}]: {2}" -f $name, $tag, $last.Substring(0, [Math]::Min(100, $last.Length))) }
        else { $fail++; $failed += "$name [$tag]"; Write-Host ("FAIL  {0} [{1}]: {2}" -f $name, $tag, $last) -ForegroundColor Red }
    }
}
Write-Host ''
Write-Host ("{0} passed, {1} failed, {2} skipped (Lua DLLs: {3})" -f $pass, $fail, $skip, (($LuaDll | ForEach-Object { Split-Path $_ -Leaf }) -join ', '))
if ($failed) { Write-Host ('failed: ' + ($failed -join '; ')) -ForegroundColor Red; exit 1 }
exit 0
