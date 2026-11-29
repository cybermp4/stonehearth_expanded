# make_smod_diffs.ps1 - patches\smod_diff\<mod>\<entry>.shdiff from our working copies patches\smod\<mod>\<entry> (2026-11-21).
# The patched Radiant files ship as OUR CHANGES only (distribution rule: nothing of Radiant's ships; launcher design LD5):
# a .shdiff is the launcher's byte-exact line diff (launcher\src\LineDiff.cs: zero-context hunks anchored by line number,
# removed lines not stored, the stock entry's SHA-256 + line count and the result's SHA-256 in the header, CRLF / LF kept).
# patches\smod (full copies, dev only, never in the payload) stays what we edit; after editing one (or merging), run this
# so the diffs follow - tools\smod_patch.ps1 -Build stops on a stale diff. Writes only files whose content changes, and
# deletes diffs whose working copy is gone.
# Usage: powershell -File tools\make_smod_diffs.ps1 [-Stock <dir with the stock stonehearth.smod + radiant.smod>] [-Check]
#   -Check: write nothing; list stale / missing / orphaned diffs; exit code 1 if any
param([string] $Stock = 'C:\Dev\Stonehearth\stonehearth_expanded_smods\original', [switch] $Check)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\smod_lib.ps1"
$repo = Split-Path $PSScriptRoot -Parent
$full = Join-Path $repo 'patches\smod'; $diffs = Join-Path $repo 'patches\smod_diff'
# the stock 1.1.0.949 archives (the same pins as launcher\src\Known.cs)
$stockSha = @{ 'stonehearth' = $null; 'radiant' = $null }
$bad = 0; $written = 0; $same = 0; $want = @{}
foreach ($f in (Get-ChildItem $full -Recurse -File | Sort-Object FullName)) {
    $rel = $f.FullName.Substring($full.Length + 1).Replace('\', '/'); $mod = $rel.Split('/')[0]
    $base = Read-SmodEntry (Join-Path $Stock "$mod.smod") $rel
    $mine = [IO.File]::ReadAllBytes($f.FullName)
    $d = [ShExp.LineDiff]::Make($base, $mine)
    $back = [ShExp.LineDiff]::Apply($base, $d)
    if ([Convert]::ToBase64String($back) -ne [Convert]::ToBase64String($mine)) { throw "round trip failed: $rel" }
    $out = Join-Path $diffs ($rel.Replace('/', '\') + '.shdiff'); $want[$out.ToLowerInvariant()] = 1
    $have = if (Test-Path $out) { [IO.File]::ReadAllBytes($out) } else { $null }
    if ($have -and [Convert]::ToBase64String($have) -eq [Convert]::ToBase64String($d)) { $same++; continue }
    if ($Check) { "{0}: {1}" -f $(if ($have) { 'STALE' } else { 'MISSING' }), $rel; $bad++; continue }
    New-Item -ItemType Directory -Force (Split-Path $out) | Out-Null
    [IO.File]::WriteAllBytes($out, $d); $written++
    "wrote {0} ({1} bytes; file {2} bytes)" -f ($out.Substring($repo.Length + 1)), $d.Length, $mine.Length
}
if (Test-Path $diffs) {
    foreach ($o in (Get-ChildItem $diffs -Recurse -File -Filter *.shdiff)) {
        if ($want.ContainsKey($o.FullName.ToLowerInvariant())) { continue }
        if ($Check) { "ORPHAN: $($o.FullName.Substring($repo.Length + 1)) (no working copy)"; $bad++ } else { Remove-Item $o.FullName; "deleted orphan $($o.FullName.Substring($repo.Length + 1))" }
    }
}
if ($Check) {
    if ($bad) { "$bad diff(s) out of date: run tools\make_smod_diffs.ps1"; exit 1 }
    "all $same diffs current"
} else { "$written written, $same unchanged" }
