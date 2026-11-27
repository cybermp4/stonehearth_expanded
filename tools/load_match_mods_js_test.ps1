# Offline test of the "Different Mods" window script with base_hash_same (docs\base_hash_same.md, native\hook\base_hash.h):
# runs tools\load_match_mods_js_test.js under Windows' own script engine (cscript with the Chakra engine) against
# - our working copy patches\smod\stonehearth\ui\shell\load_match_mods\load_match_mods.js ("patched"), and
# - the stock entry from the original archive (-Stock, read only), to show the harness models the stock behaviour.
# No game, no network, a second or two. Exit code 0 = both runs passed.
param([string] $Stock = 'C:\Dev\Stonehearth\stonehearth_expanded_smods\original')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. "$PSScriptRoot\smod_lib.ps1"
$entry = 'stonehearth/ui/shell/load_match_mods/load_match_mods.js'
$mine = Join-Path $root ('patches\smod\' + $entry.Replace('/', '\'))
$harness = Join-Path $PSScriptRoot 'load_match_mods_js_test.js'
$engine = '//E:{16d51579-a30b-4c8b-a276-0ff4dc41e755}'   # Chakra (ES5); the default JScript engine is ES3 only
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('load_match_mods_stock_' + [guid]::NewGuid().ToString('N') + '.js')
$bad = 0
try {
    [IO.File]::WriteAllBytes($tmp, (Read-SmodEntry (Join-Path $Stock 'stonehearth.smod') $entry))
    foreach ($r in @(@{ File = $mine; Mode = 'patched' }, @{ File = $tmp; Mode = 'stock' })) {
        $out = & cscript.exe //nologo $engine $harness $r.File $r.Mode 2>&1 | Out-String
        $line = ($out -split "`r?`n" | Where-Object { $_ -match '^(PASS|FAILED):' } | Select-Object -First 1)
        if ($line -and $line.StartsWith('PASS')) { Write-Host ("{0}: {1}" -f $r.Mode, $line) }
        else { $bad++; Write-Host ("{0}: FAILED`n{1}" -f $r.Mode, $out) }
    }
} finally {
    if (Test-Path $tmp) { Remove-Item $tmp -Force }
}
if ($bad) { exit 1 }
exit 0
