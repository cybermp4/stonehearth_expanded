# join_zlib_mutants.ps1 - writes mut<N>\join_zlib.h: the real header with one deliberate bug
# (build_join_zlib_test.cmd builds join_zlib_test against each and expects it to FAIL).
# Usage: join_zlib_mutants.ps1 <hook\src dir> <out dir> <N>
param([string]$SrcDir, [string]$OutDir, [string]$MutantNo)
$HeaderText = [IO.File]::ReadAllText("$SrcDir\join_zlib.h")
$MutantEdits = @{
  # 1: the switch back is gone (the stream stays at the join level; the hook's own read-back notices and stops)
  '1' = @(, @('        ok = set_level(e, strm, level, strategy) && ok;', '        ok = ok;'));
  # 2: the switch back goes to a fixed 9, not the stream's own level (wrong for Enhanced / forced streams)
  '2' = @(, @('        ok = set_level(e, strm, level, strategy) && ok;', '        ok = set_level(e, strm, 9, strategy) && ok;'));
  # 3: the switch back is gone AND the hook's read-back is gone: only the test can notice
  '3' = @(@('        ok = set_level(e, strm, level, strategy) && ok;', '        ok = ok;'),
          @('        if (!read_level(strm, &l2, &s2) || l2 != level || s2 != strategy) ok = false;', '        (void)l2; (void)s2;'));
  # 4: the 4 MB threshold off by one (an exactly 4 MB buffer is not switched)
  '4' = @(, @('    if (!on(feat) || inLen < kMinBytes) return -1;', '    if (!on(feat) || inLen <= kMinBytes) return -1;'));
  # 5: level 0 counts as on
  '5' = @(, @('inline bool on(int feat) { return feat >= 1 && feat <= 9; }', 'inline bool on(int feat) { return feat >= 0 && feat <= 9; }'));
  # 6: a switch even when the stream already runs that level
  '6' = @(, @('    return feat == level ? -1 : feat;', '    return feat;'));
  # 7: strm->msg not put back after deflateParams
  '7' = @(, @('    *msg = keep;', '    (void)keep;'));
  # 8: the stream's strategy not passed to the switch (strategy 0 instead)
  '8' = @(, @('    if (L > 0) ok = set_level(e, strm, L, strategy);', '    if (L > 0) ok = set_level(e, strm, L, 0);'));
  # 9: a stream with input left over is switched too
  '9' = @(, @('*(const uint32_t*)((const uint8_t*)strm + kStrmAvailIn) == 0', 'true'));
  # 10: a state that does not point back at the stream is still read
  '10' = @(, @('    if (!st || *(const void* const*)st != strm) return false;', '    if (!st) return false;'));
  # 11: the stop flag (set after a failed switch) is ignored
  '11' = @(, @('(known && !*stop && ', '(known && '));
}[$MutantNo]
if ($null -eq $MutantEdits) { Write-Output "no mutant $MutantNo"; exit 2 }
foreach ($EditPair in $MutantEdits) {
  if (-not $HeaderText.Contains($EditPair[0])) { Write-Output "MUTANT $MutantNo ANCHOR MISSING: $($EditPair[0])"; exit 2 }
  $HeaderText = $HeaderText.Replace($EditPair[0], $EditPair[1])
}
New-Item -ItemType Directory -Force "$OutDir\mut$MutantNo" | Out-Null
[IO.File]::WriteAllText("$OutDir\mut$MutantNo\join_zlib.h", $HeaderText)
exit 0
