# check_manifests.ps1 - offline check of every mods\*\manifest.json before a mod is deployed to the dev copy.
# info.version is the engine's MANIFEST FORMAT version, not the mod's own version: the game refuses a mod below 3
# ("Module <name> version 1 is out of data (expected: 3)", 2026-11-19 hcprobe runs never loaded the probe). We keep it at
# exactly 3. Also checks: info.namespace = folder name, and that server_init_script / client_init_script files exist.
# Usage: powershell -File tools\check_manifests.ps1 [-Mods <dir>]   (exit code 1 on any problem)
param([string] $Mods = (Join-Path $PSScriptRoot '..\mods'))
$bad = 0
foreach ($dir in Get-ChildItem $Mods -Directory) {
    $mf = Join-Path $dir.FullName 'manifest.json'
    if (-not (Test-Path $mf)) { continue }
    $text = [IO.File]::ReadAllText($mf)
    $problems = @()
    $m = [regex]::Match($text, '"info"\s*:\s*\{[^}]*?"version"\s*:\s*(\d+)')
    if (-not $m.Success) { $problems += 'no info.version' } elseif ([int]$m.Groups[1].Value -ne 3) { $problems += "info.version $($m.Groups[1].Value) (must be 3: manifest format version)" }
    $ns = [regex]::Match($text, '"namespace"\s*:\s*"([^"]+)"')
    if ($ns.Success -and $ns.Groups[1].Value -ne $dir.Name) { $problems += "namespace '$($ns.Groups[1].Value)' is not the folder name" }
    foreach ($k in @('server_init_script', 'client_init_script')) {
        $s = [regex]::Match($text, '"' + $k + '"\s*:\s*"file\(([^)]+)\)"')
        if ($s.Success) {
            $p = Join-Path $dir.FullName ($s.Groups[1].Value + '.lua')
            if (-not (Test-Path $p)) { $problems += "$k file($($s.Groups[1].Value)) -> $p missing" }
        }
    }
    if ($problems.Count) { $bad++; "BAD  $($dir.Name): " + ($problems -join '; ') } else { "ok   $($dir.Name)" }
}
if ($bad) { "$bad mod(s) with problems"; exit 1 } else { 'all manifests ok' }
