# Offline test of the Discord presence UI script (docs\discord_presence.md sections 12, 15):
# patches\smod_new\stonehearth\ui\stonehearth_expanded\stonehearth_expanded_presence.js runs under Windows' own script engine (cscript with the
# Chakra engine) against stubbed game objects (tools\presence_js_test.js). No game, no network, about a second.
# The script is run twice, as shipped, against a stub hook:
# - the hook's Join switch off (discord_join=0 in features.user.ini; its start answer "ok"): the card texts, the party,
#   the Settings rows, and that Join stays off (no "Join through Discord" row, j=0 even when hosting with room);
# - the Join switch on (the default since beta 3; start answer "okj"): the Join row (Ask me default / Off) and j=1 only
#   for a host with room and the player's OK.
# - Both runs: the max-players reads (beta 2 M2) and the names.txt part (town + hearthling names for the bug report;
#   hook: names_file.h).
# -ReplayDir <folder>: the first run also writes its largest names list there (names_paths.txt, names_expect_hex.txt)
#   for native\test\names_core_test.exe --replay <folder>, which feeds those requests through the hook's own code.
# Exit code 0 = every run passed.
param([string]$ReplayDir = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$js = Join-Path $root 'patches\smod_new\stonehearth\ui\stonehearth_expanded\stonehearth_expanded_presence.js'
$harness = Join-Path $PSScriptRoot 'presence_js_test.js'
$engine = '//E:{16d51579-a30b-4c8b-a276-0ff4dc41e755}'   # Chakra (ES5); the default JScript engine is ES3 only

$src = [IO.File]::ReadAllText($js)
if ($src -match 'JOIN_READY') { Write-Host 'FAILED: stonehearth_expanded_presence.js still has a JOIN_READY constant (the hook''s discord_join switch decides now)'; exit 1 }

$runs = @(@{ Ready = '0'; Name = 'Join switch off (discord_join=0)'; Replay = $ReplayDir },
          @{ Ready = '1'; Name = 'Join switch on (the default since beta 3)'; Replay = '' })
$bad = 0
foreach ($r in $runs) {
    $jsArgs = @($harness, $js, $r.Ready)
    if ($r.Replay) { New-Item -ItemType Directory -Force $r.Replay | Out-Null; $jsArgs += $r.Replay }
    $out = & cscript.exe //nologo $engine @jsArgs 2>&1 | Out-String
    $line = ($out -split "`r?`n" | Where-Object { $_ -match '^(PASS|FAILED):' } | Select-Object -First 1)
    $fails = ($out -split "`r?`n" | Where-Object { $_ -match '^FAIL: ' })
    if ($line -and $line.StartsWith('PASS')) { Write-Host ("{0}: {1}" -f $r.Name, $line) }
    else { $bad++; Write-Host ("{0}: FAILED`n{1}" -f $r.Name, (($fails + $out) -join "`n")) }
}
if ($bad) { exit 1 }
exit 0
