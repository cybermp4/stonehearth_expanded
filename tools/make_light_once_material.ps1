# make_light_once_material.ps1 - the voxel / structure material for gfx_light_once (play-test note 9; native\hook\gfx.h,
# docs\graphics_options.md): the game's own stonehearth/data/horde/materials/<voxel|structure>.material.json with the
# state of its DIRECTIONAL_LIGHTING_FORWARD context changed from states/voxel/add.state to states/voxel/add_once.state.
# A VERIFIER for the dev-only copies in patches\smod (the package ships only our changed line: the launcher's line
# diffs, launcher\src\LineDiff.cs, design LD5): -Check rebuilds the material from the player's original and compares;
# -Out writes the rebuilt file (e.g. to refresh a copy after a game update).
# Byte-level: every other byte is the original's. Stops (exit 1) if the original does not have exactly one
# DIRECTIONAL_LIGHTING_FORWARD context whose state is states/voxel/add.state (a changed game file is not patched blindly).
# Usage:
#   make_light_once_material.ps1 -Material voxel|structure -Smod <original stonehearth.smod> -Out <json>   write; prints SHA-256
#   make_light_once_material.ps1 -Material voxel|structure -Smod <original stonehearth.smod> -Check <patched smod | json>
#        regenerate and compare: "OK <sha256>" or "MISMATCH ...", exit code 1 on a mismatch
param([Parameter(Mandatory = $true)] [ValidateSet('voxel', 'structure')] [string] $Material,
      [Parameter(Mandatory = $true)] [string] $Smod, [string] $Out = '', [string] $Check = '')
$ErrorActionPreference = 'Stop'
$entry = "stonehearth/data/horde/materials/$Material.material.json"
Add-Type -AssemblyName System.IO.Compression.FileSystem
function Read-Entry([string] $zipPath, [string] $name) {
    $z = [IO.Compression.ZipFile]::OpenRead($zipPath)
    try { $e = $z.GetEntry($name); if (-not $e) { throw "missing $name in $zipPath" }; $s = $e.Open(); $ms = New-Object IO.MemoryStream; $s.CopyTo($ms); $s.Dispose(); return ,$ms.ToArray() } finally { $z.Dispose() }
}
function Get-Sha256([byte[]] $b) { $h = [Security.Cryptography.SHA256]::Create(); try { -join ($h.ComputeHash($b) | ForEach-Object { $_.ToString('x2') }) } finally { $h.Dispose() } }
function Find-All([byte[]] $hay, [byte[]] $needle, [int] $from = 0, [int] $to = -1) {
    if ($to -lt 0) { $to = $hay.Length }
    $at = @(); for ($i = $from; $i -le $to - $needle.Length; $i++) {
        $j = 0; while ($j -lt $needle.Length -and $hay[$i + $j] -eq $needle[$j]) { $j++ }
        if ($j -eq $needle.Length) { $at += $i }
    }
    ,$at
}

$src = Read-Entry $Smod $entry
$key = [Text.Encoding]::ASCII.GetBytes('"DIRECTIONAL_LIGHTING_FORWARD"')
$from = [Text.Encoding]::ASCII.GetBytes('"states/voxel/add.state"')
$to = [Text.Encoding]::ASCII.GetBytes('"states/voxel/add_once.state"')
$keys = Find-All $src $key
if ($keys.Count -ne 1) { "$Material.material.json has $($keys.Count) DIRECTIONAL_LIGHTING_FORWARD contexts (expected 1): not generated"; exit 1 }
# the context's own block: from its key to the first closing brace after it (the state line comes before any nested brace)
$close = -1; for ($i = $keys[0]; $i -lt $src.Length; $i++) { if ($src[$i] -eq 0x7D) { $close = $i; break } }   # '}'
$at = Find-All $src $from $keys[0] $close
if ($close -lt 0 -or $at.Count -ne 1) { "$Material.material.json: DIRECTIONAL_LIGHTING_FORWARD does not use states/voxel/add.state exactly once: not generated"; exit 1 }
$ms = New-Object IO.MemoryStream
$ms.Write($src, 0, $at[0]); $ms.Write($to, 0, $to.Length); $ms.Write($src, $at[0] + $from.Length, $src.Length - $at[0] - $from.Length)
$json = $ms.ToArray(); $sha = Get-Sha256 $json

if ($Out) {
    New-Item -ItemType Directory -Force (Split-Path ([IO.Path]::GetFullPath($Out))) | Out-Null
    [IO.File]::WriteAllBytes($Out, $json)
    "{0}.material.json {1} bytes, sha256 {2}" -f $Material, $json.Length, $sha
}
if ($Check) {
    $have = if ($Check -match '\.json$') { [IO.File]::ReadAllBytes($Check) } else { Read-Entry $Check $entry }
    $haveSha = Get-Sha256 $have
    if ($haveSha -eq $sha) { "OK $sha ($Check)" } else { "MISMATCH: expected $sha, found $haveSha ($Check)"; exit 1 }
}
if (-not $Out -and -not $Check) { "sha256 $sha ($($json.Length) bytes; nothing written: give -Out or -Check)" }
