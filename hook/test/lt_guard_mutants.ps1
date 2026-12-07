# lt_guard_mutants.ps1 - writes mut<N>\lt_guard_core.h: the real header with one deliberate bug (build_lt_guard_test.cmd
# builds the test against each and expects it to FAIL); source mutants (24-) also write mut<N>\stonehearth_expanded.cpp,
# the hook source with the bug, which the test reads for the install placement.
# Usage: lt_guard_mutants.ps1 <hook\src dir> <out dir> <N>
param([string]$Src, [string]$Out, [string]$N)
$t = [IO.File]::ReadAllText("$Src\lt_guard_core.h")
$m = @{
  # 1: backward shift moves too little (an entry whose home is the hole stays behind it: lookups miss live threads)
  '1' = @(, @('            if (((j - h) & m) >= ((j - i) & m)) { slots[i] = slots[j]; slots[j] = 0; i = j; }',
              '            if (((j - h) & m) > ((j - i) & m)) { slots[i] = slots[j]; slots[j] = 0; i = j; }'));
  # 2: no drop: a freed thread still reaches the engine's wrapper (the crash stays)
  '2' = @(, @('    if (v == kDead) return v;', '    if (v == kDead) { orig(cap, L); return v; }'));
  # 3: the dtor hook does not remove the thread (freed threads look live)
  '3' = @(, @('        const bool had = set.erase(t);', '        const bool had = set.contains(t);'));
  # 4: a broken set (no memory) is still trusted: threads made after the break would be dropped
  '4' = @(, @('        const bool broken = set.broken || untrusted, in = !broken && set.contains(t);', '        const bool broken = untrusted != 0, in = !broken && set.contains(t);'));
  # 5: the install precondition ignores the counter's start value
  '5' = @(, @('return (int64_t)idCounterNow - kIdCounterStart == ctorsSeen;', 'return (int64_t)idCounterNow == ctorsSeen;'));
  # 6: the ctor hook does not add the thread (live threads look freed)
  '6' = @(, @('    g.on_made((uintptr_t)self);', '    (void)g;'));
  # 7: a null capture is dropped instead of taking the engine's direct-call path
  '7' = @(, @('        if (!t) { InterlockedIncrement64(&ps.nullCap); return kNull; }', '        if (!t) { InterlockedIncrement64(&ps.nullCap); return kDead; }'));
  # 8: growth loses the entry in the last slot
  '8' = @(, @('        for (size_t i = 0; i < cap; i++) if (slots[i]) put(nt, nc, slots[i]);', '        for (size_t i = 0; i + 1 < cap; i++) if (slots[i]) put(nt, nc, slots[i]);'));
  # 9: a span the install compares points one byte off (the file check must notice)
  '9' = @(, @('    { 0x100AFE0, (uint16_t)sizeof(kWrapBody), kWrapBody,', '    { 0x100AFE1, (uint16_t)sizeof(kWrapBody), kWrapBody,'));
  # 10: the dead ring keeps no name
  '10' = @(, @('        if (name && k) memcpy(d.name, name, k);', '        (void)name;'));
  # 11: the minute check fires on one sample (a ctor in flight would switch the guard off)
  '11' = @(, @('{ return gapNow != 0 && gapNow == gapBefore; }', '{ return gapNow != 0 || gapBefore != 0; }'));
  # 12: a ctor that throws is not counted (its id was taken: the minute check would see a gap)
  '12' = @(, @('    catch (...) { InterlockedIncrement64(&g.st.ctorThrew); throw; }', '    catch (...) { throw; }'));
  # 13: distrust has no effect on the decision
  '13' = @(, @('        const bool broken = set.broken || untrusted, in', '        const bool broken = set.broken, in'));
  # 14: the think-progress wrapper never drops (the 20261205_062550 crash stays)
  '14' = @(, @('    if (pv != kDead) orig(cap, L, name, obj);', '    orig(cap, L, name, obj);'));
  # 15: the think-progress wrapper passes the engine a different object argument
  '15' = @(, @('    if (pv != kDead) orig(cap, L, name, obj);', '    if (pv != kDead) orig(cap, L, name, nullptr);'));
  # 16: the think-progress wrapper counts into the utility-changed counters
  '16' = @(, @('    const Verdict pv = g.check((const uint8_t*)cap, g.st.prog);', '    const Verdict pv = g.check((const uint8_t*)cap, g.st.util);'));
  # 17: a think-progress span the install compares points one byte off (the file check must notice)
  '17' = @(, @('    { 0x100CF7B, (uint16_t)sizeof(kProgTest), kProgTest,', '    { 0x100CF7C, (uint16_t)sizeof(kProgTest), kProgTest,'));
  # 18: the think-progress hook steals 7 bytes (cuts the second home store in half)
  '18' = @(, @('0x48,0x89,0x54,0x24,0x10,0x48}, 5,', '0x48,0x89,0x54,0x24,0x10,0x48}, 7,'));
  # 19: the decision reads the state name (a dropped call must touch none of the caller's arguments)
  '19' = @(, @('    const Verdict pv = g.check((const uint8_t*)cap, g.st.prog);', '    const Verdict pv = (name && name[0] == 0x7F) ? kLive : g.check((const uint8_t*)cap, g.st.prog);'));
  # 20: the set's install skips the id counter proof (night run 5 item 18a: 5 LuaThreads before the hook would look freed)
  '20' = @(, @('    return all_tracked(idNow, g.st.made + g.st.ctorThrew) ? kSetOn : kSetUntracked;', '    return kSetOn;'));
  # 21: the ctor hook before the dtor hook (a thread made and freed between them stays in the set: freed but "live")
  '21' = @(@('    if (!ops.hook_dtor(ops.ctx)) return kSetDtorFailed;', '@@DTOR@@'),
           @('    if (!ops.hook_ctor(ops.ctx)) return kSetCtorFailed;', '    if (!ops.hook_dtor(ops.ctx)) return kSetDtorFailed;'),
           @('@@DTOR@@', '    if (!ops.hook_ctor(ops.ctx)) return kSetCtorFailed;'));
  # 22: the id counter read before the ctor hook goes in (a ctor while it is written escapes the proof)
  '22' = @(@("    const int32_t idNow = ops.id_counter(ops.ctx);`n    *idAtInstall = idNow;", '    *idAtInstall = idNow;'),
           @('    if (!ops.hook_ctor(ops.ctx)) return kSetCtorFailed;', "    const int32_t idNow = ops.id_counter(ops.ctx);`n    if (!ops.hook_ctor(ops.ctx)) return kSetCtorFailed;"));
  # 23: the wrappers go in over a set that was refused
  '23' = @(, @('inline bool may_hook_wrappers(SetResult r) { return r == kSetOn; }', 'inline bool may_hook_wrappers(SetResult r) { return r == kSetOn || r == kSetUntracked; }'));
}[$N]
$c = @{
  # 24: step 1 back after the wait, next to the wrappers (the night run 5 item 18a timing)
  '24' = @(@('    ltg_install_set((uint8_t*)eng, processAgeMs());', '    // step 1 moved below'),
           @('    ltg_install_wrappers((uint8_t*)eng);', "    ltg_install_set((uint8_t*)eng, processAgeMs());`n    ltg_install_wrappers((uint8_t*)eng);"));
  # 25: step 1 only in the mh_early start mode
  '25' = @(, @('    ltg_install_set((uint8_t*)eng, processAgeMs());', '    if (lfDone) ltg_install_set((uint8_t*)eng, processAgeMs());'));
}[$N]
if (-not $m -and -not $c) { Write-Output "no mutant $N"; exit 2 }
foreach ($r in $m) {
  if (-not $t.Contains($r[0])) { Write-Output "MUTANT $N ANCHOR MISSING: $($r[0])"; exit 2 }
  $t = $t.Replace($r[0], $r[1])
}
New-Item -ItemType Directory -Force "$Out\mut$N" | Out-Null
[IO.File]::WriteAllText("$Out\mut$N\lt_guard_core.h", $t)
$cppOut = "$Out\mut$N\stonehearth_expanded.cpp"
if ($c) {
  $s = [IO.File]::ReadAllText("$Src\stonehearth_expanded.cpp")
  foreach ($r in $c) {
    if (-not $s.Contains($r[0])) { Write-Output "MUTANT $N ANCHOR MISSING: $($r[0])"; exit 2 }
    $s = $s.Replace($r[0], $r[1])
  }
  [IO.File]::WriteAllText($cppOut, $s)
} elseif (Test-Path $cppOut) { Remove-Item $cppOut }
exit 0
