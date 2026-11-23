# Offline test of the Discord presence UI script (docs\discord_presence.md section 12):
# patches\smod_new\stonehearth\ui\shperf\shperf_presence.js runs under Windows' own script engine (cscript with the
# Chakra engine) against stubbed game objects (tools\presence_js_test.js). No game, no network, about a second.
# - As shipped: checks the card texts, the party, the Settings rows and, while JOIN_READY is false, that Join stays
#   gated off (no "Join through Discord" row, j=0 even when hosting with room).
# - A temp copy with JOIN_READY = true: the Join row (Ask me default / Off) and j=1 only for a host with room and the
#   player's OK.
# - Both runs: the names.txt part (town + hearthling names for the bug report; hook: names_file.h).
# -ReplayDir <folder>: the as-shipped run also writes its largest names list there (names_paths.txt, names_expect_hex.txt)
#   for native\test\names_core_test.exe --replay <folder>, which feeds those requests through the hook's own code.
# Exit code 0 = every run passed.
param([string]$ReplayDir = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$js = Join-Path $root 'patches\smod_new\stonehearth\ui\shperf\shperf_presence.js'
$harness = Join-Path $PSScriptRoot 'presence_js_test.js'
$engine = '//E:{16d51579-a30b-4c8b-a276-0ff4dc41e755}'   # Chakra (ES5); the default JScript engine is ES3 only

$src = [IO.File]::ReadAllText($js)
if ($src -match 'var JOIN_READY = true;') { $shippedReady = '1' }
elseif ($src -match 'var JOIN_READY = false;') { $shippedReady = '0' }
else { Write-Host 'FAILED: no "var JOIN_READY = true|false;" line in shperf_presence.js'; exit 1 }

$runs = @(@{ File = $js; Ready = $shippedReady; Name = 'as shipped'; Replay = $ReplayDir })
$tmp = $null
if ($shippedReady -eq '0') {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('shperf_presence_ungated_' + [guid]::NewGuid().ToString('N') + '.js')
    [IO.File]::WriteAllText($tmp, $src.Replace('var JOIN_READY = false;', 'var JOIN_READY = true; '))
    $runs += @{ File = $tmp; Ready = '1'; Name = 'JOIN_READY = true (temp copy)' }
}
$bad = 0
try {
    foreach ($r in $runs) {
        $jsArgs = @($harness, $r.File, $r.Ready)
        if ($r.Replay) { New-Item -ItemType Directory -Force $r.Replay | Out-Null; $jsArgs += $r.Replay }
        $out = & cscript.exe //nologo $engine @jsArgs 2>&1 | Out-String
        $line = ($out -split "`r?`n" | Where-Object { $_ -match '^(PASS|FAILED):' } | Select-Object -First 1)
        $fails = ($out -split "`r?`n" | Where-Object { $_ -match '^FAIL: ' })
        if ($line -and $line.StartsWith('PASS')) { Write-Host ("{0}: {1}" -f $r.Name, $line) }
        else { $bad++; Write-Host ("{0}: FAILED`n{1}" -f $r.Name, (($fails + $out) -join "`n")) }
    }
} finally {
    if ($tmp -and (Test-Path $tmp)) { Remove-Item $tmp -Force }
}
if ($bad) { exit 1 }
exit 0
