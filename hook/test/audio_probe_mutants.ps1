# audio_probe_mutants.ps1 - writes mut<N>\audio_probe_core.h: the real header with one deliberate bug
# (build_audio_probe_test.cmd builds the test against each and expects it to FAIL).
# Usage: audio_probe_mutants.ps1 <hook\src dir> <out dir> <N>
param([string]$Src, [string]$Out, [string]$N)
$t = [IO.File]::ReadAllText("$Src\audio_probe_core.h")
$m = @{
  # 1: a failed alGenSources is not seen (an id the call did not write is ignored): garbage ids counted as live sources
  '1' = @(, @('        else r.failed = true;', '        else (void)0;'));
  # 2: a delete of a source we saw made does not lower live
  '2' = @(, @('    if (b & m) { b &= (uint8_t)~m; p.delMine++; if (p.live > 0) p.live--; }', '    if (b & m) { b &= (uint8_t)~m; p.delMine++; }'));
  # 3: the limit counts mono sources only
  '3' = @(, @('    return mono + stereo;', '    return mono;'));
  # 4: a failed music request is not counted as music without a source
  '4' = @(, @('        if (music) p.musicFail += n;', '        (void)music;'));
  # 5: the site table never finds an existing row (one row per call)
  '5' = @(, @('    for (int i = 0; i < p.nSites; i++) if (p.sites[i].rva == rva) return &p.sites[i];', '    (void)0;'));
  # 6: delete ids are not checked (every id taken as valid)
  '6' = @(, @('    for (int i = 0; i < m; i++) valid[i] = al.isSource(ids[i]) != 0;', '    for (int i = 0; i < m; i++) valid[i] = true;'));
  # 7: no error cleared before the call: another call's pending error is taken as this call's failure
  '7' = @(, @('    r.stray = al.getError() != 0;', '    r.stray = false;'));
  # 8: the per-minute peak is not kept
  '8' = @(, @('    if (p.live > p.peakMinute) p.peakMinute = p.live;', '    (void)0;'));
  # 9: failure read from the error after the call (the old way): another thread's error at that moment = "failed"
  '9' = @(@('    (void)al.getError();                                  // this call''s own error (if any) is not the next call''s stray', '    const bool errAfter = al.getError() != 0;'),
          @('    r.failed = false;', '    r.failed = errAfter;'));
  # 10: the unwritten ids are written too (zeros): the game's array differs from what the real call leaves
  '10' = @(, @('        if (local[i]) ids[i] = local[i];', '        ids[i] = local[i]; if (local[i]) {}'));
}[$N]
if (-not $m) { Write-Output "no mutant $N"; exit 2 }
foreach ($r in $m) {
  if (-not $t.Contains($r[0])) { Write-Output "MUTANT $N ANCHOR MISSING: $($r[0])"; exit 2 }
  $t = $t.Replace($r[0], $r[1])
}
New-Item -ItemType Directory -Force "$Out\mut$N" | Out-Null
[IO.File]::WriteAllText("$Out\mut$N\audio_probe_core.h", $t)
