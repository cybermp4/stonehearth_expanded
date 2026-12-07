# sensor_mt_mutants.ps1 - writes mut<N>\sensor_mt_core.h: the real header with one deliberate bug (build_sensor_mt_test.cmd
# builds the test against each and expects it to FAIL). Usage: sensor_mt_mutants.ps1 <hook\src dir> <out dir> <N>
param([string]$Src, [string]$Out, [string]$N)
$t = [IO.File]::ReadAllText("$Src\sensor_mt_core.h")
$m = @{
  # 1: adds in scan order (the local map's order left out)
  '1' = @(, @('    mt_hash_order(a.ent.data() + eb, n, B, a.tmp, a.cnt);', '    (void)0;'));
  # 2: each bucket's chain oldest first (tail insertion instead of head)
  '2' = @(, @('    for (uint32_t i = n; i-- > 0;) tmp[cnt[v[i].bucket]++] = v[i];', '    for (uint32_t i = 0; i < n; i++) tmp[cnt[v[i].bucket]++] = v[i];'));
  # 3: bucket from the 32-bit id (the engine sign-extends to 64 bits first: negative ids land elsewhere)
  '3' = @(, @('return (uint32_t)((uint64_t)(int64_t)id % (uint64_t)B); }', 'return (uint32_t)id % B; }'));
  # 4: removes collected from the Map BEFORE the adds (its order can change when an add grows it)
  '4' = @(@('    const uint64_t map = sensor.p + 0x50;', '    const uint64_t map = sensor.p + 0x50;
    std::vector<int> pre; { passSet.reset(); for (uint32_t i = 0; i < n; i++) passSet.insert(v[i].id); alignas(16) uint8_t i0[64] = {}, e0[64] = {};
        A.itBegin(map, i0); A.itEnd(map, e0);
        while (A.itNeq(i0, e0)) { MtDeref d{}; A.itDeref(i0, &d); if (!passSet.contains(d.key)) pre.push_back(d.key); if (d.c) A.weakRelease(d.c); A.itNext(i0); } }'),
        @('    for (const int k : rem) { A.mapRemove(', '    rem = pre;
    for (const int k : rem) { A.mapRemove('));
  # 5: no find before an add (adds keys the Map already holds)
  '5' = @(, @('        if (A.contains(map, &v[i].id)) continue;', ''));
  # 6: the local map's node copies never released (weak counts leak)
  '6' = @(, @('    for (uint32_t i = 0; i < n; i++) if (v[i].c) A.weakRelease(v[i].c);', ''));
  # 7: "no change" from the Map's count alone
  '7' = @(, @('    for (uint32_t i = 0; i < n; i++) if (!E.contains(sensorObj + 0x50, &v[i].id)) return false;', ''));
  # 8: sensor_incr's "changed" answer taken as no change
  '8' = @(, @('        if (same) { it.viaIncr = 1;', '        if (true) { it.viaIncr = 1;'));
  # 9: the first prime search returns the smallest prime above the hint (67 instead of 61)
  '9' = @(, @('    const uint32_t v = first[-1];', '    const uint32_t v = first[0];'));
  # 10: no multi-tracker list after a full scan (sensor_incr then misses unnotified filter changes)
  '10' = @(, @('    mt_scan_values(E, it.s, it.tiles, it.ntiles, a.seen, a.ent, mo);', '    mt_scan_values(E, it.s, it.tiles, it.ntiles, a.seen, a.ent, nullptr);'));
  # 11: the weak_ptr's control block not captured (adds a {ptr, null} weak)
  '11' = @(, @('out.push_back({ id, 0, *(volatile uint64_t*)(ent + 8), *(volatile uint64_t*)(ent + 16) });', 'out.push_back({ id, 0, *(volatile uint64_t*)(ent + 8), 0 });'));
  # 12: removes in key order instead of the Map's iteration order
  '12' = @(, @('    for (const int k : rem) { A.mapRemove(', '    std::sort(rem.begin(), rem.end());
    for (const int k : rem) { A.mapRemove('));
}[$N]
if (-not $m) { Write-Output "no mutant $N"; exit 2 }
foreach ($r in $m) {
  if (-not $t.Contains($r[0])) { Write-Output "MUTANT $N ANCHOR MISSING: $($r[0])"; exit 2 }
  $t = $t.Replace($r[0], $r[1])
}
New-Item -ItemType Directory -Force "$Out\mut$N" | Out-Null
[IO.File]::WriteAllText("$Out\mut$N\sensor_mt_core.h", $t)
exit 0
