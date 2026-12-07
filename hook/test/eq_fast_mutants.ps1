# eq_fast_mutants.ps1 - writes mut<N>\eq_fast.h: the real header with one deliberate bug (build_eq_fast_test.cmd builds
# the test against each and expects it to FAIL). Usage: eq_fast_mutants.ps1 <hook\src dir> <out dir> <N>
param([string]$Src, [string]$Out, [string]$N)
$t = [IO.File]::ReadAllText("$Src\eq_fast.h")
$m = @{
  # 1: a Lua override is ignored once a class was seen (the class table's "__eq" value cached per environment)
  '1' = @(, @('    const uint8_t* f = get_str(rd<const uint8_t*>(u, kUdEnv), ts);',
      '    static const uint8_t* mEnv[8]; static uint8_t mTv[8][16];
    const uint8_t* mE = rd<const uint8_t*>(u, kUdEnv); const uint8_t* f = nullptr;
    for (int mi = 0; mi < 8; mi++) if (mEnv[mi] == mE) { f = mTv[mi]; break; }
    if (!f) { f = get_str(mE, ts); for (int mi = 0; f && mi < 8; mi++) if (!mEnv[mi]) { mEnv[mi] = mE; memcpy(mTv[mi], f, 16); break; } }'));
  # 2: Point3 compared bitwise (wrong -0.0 / NaN answers)
  '2' = @(, @('    ((exec_t)g_exec[h.k])(L, a.p, b.p);                    // the engine''s operator pushes the boolean: [a, b, result]',
      '    if (h.k == 1) p_pushboolean(L, memcmp(a.p, b.p, 24) == 0); else ((exec_t)g_exec[h.k])(L, a.p, b.p);'));
  # 3: a changed __index is not looked at
  '3' = @(, @('    if (!is_cfn(get_index(rd<const uint8_t*>(u, kUdMeta)), g_giv)) return FB_INDEX;', '    (void)0;'));
  # 4: no C-call depth check
  '4' = @(, @('    if (depth < 1 || depth > kMaxDepthFast) return FB_DEPTH;', '    (void)depth;'));
  # 5: no call / return hook check
  '5' = @(, @('    if (lfield<uint8_t>(L, kLHookMask) & (kMaskCall | kMaskRet)) return FB_HOOK;', ''));
  # 6: an overload chain is not looked at
  '6' = @(, @('        if (*(const uint64_t*)(fo + kFoNext)) return FB_OVERLOAD;', ''));
  # 7: a const Entity is not looked at
  '7' = @(, @('        if (kSpec[k].needNonConst && (h1[kHolderConst] || h2[kHolderConst])) return FB_CONST;', ''));
  # 8: stock's first GC check (end of the __index call) left out
  '8' = @(, @('    if (gc_due(L)) {                                       // stock''s first GC check, with its stack [a, b, "__eq", f]', '    if (false) {'));
  # 9: verify mode returns its own answer instead of the engine's
  '9' = @(, @('    const int r = g_opOrig(L);                             // the engine''s answer is the one returned',
      '    if (mine >= 0) { s.verified++; p_settop(L, 2); p_pushboolean(L, mine); return 1; }
    const int r = g_opOrig(L);'));
  # 10: no stack-growth check
  '10' = @(, @('    if (lfield<const uint8_t*>(L, kLStackLast) - lfield<const uint8_t*>(L, kLTop) <= kStockStackNeed', '    if (false'));
  # 11: no CallInfo-growth check
  '11' = @(, @('        || ci == lfield<const uint8_t*>(L, kLEndCi)) return FB_STACK;     // inc_ci grows the CallInfo array at ci == end_ci', '        ) return FB_STACK;'));
  # 12: a failing get() still calls the operator (no stock tail)
  '12' = @(, @('    if (a.score < 0 || b.score < 0) {                      // stock''s error path: the engine''s closure itself', '    if (false) {'));
  # 13: luaH_getnum without the array part: the layout probe must catch it and leave every == to the engine
  '13' = @(, @('    if (rd<int>(t, kTabSizeArray) != 0) return rd<const uint8_t*>(t, kTabArray);', ''));
  # 14: the first build's bug: f compared with the operator's body instead of the ILT thunk the registration stores
  '14' = @(, @('        g_exec[k] = (uint64_t)(e + kSpec[k].execThunk);', '        g_exec[k] = (uint64_t)(e + kSpec[k].exec);'));
  # 15: the function object's f is not checked (another function of the same type would be bypassed)
  '15' = @(, @('            || *(const uint64_t*)(fo + kFoF) != g_exec[k]) return FB_NOT_ENGINE;', '            ) return FB_NOT_ENGINE;'));
  # 16: install does not read the registration's f store
  '16' = @(, @('    if (!lea_to(e, s.regFLea, 0x05, s.execThunk) || memcmp(e + s.regFLea + 7, kMovF, 4) != 0) return false;', '    (void)kMovF;'));
  # 17: the fallback diagnostic is never fed
  '17' = @(, @('        if (why != FB_OTHER_OP) diag(L, why, srv ? g_dSrv : g_dOth);', '        (void)srv;'));
  # 18 (eq_fast=3): a due GC check skipped without looking at the gate (real steps left out while it is open)
  '18' = @(, @('        if (closed && g_mode >= 3) return answer(L, s, h, false);   // luaC_step returns at once: both checks do nothing',
      '        if (g_mode >= 3) return answer(L, s, h, false);'));
  # 19: after a real step, the fast answer without re-checking anything
  '19' = @(, @('        if (g_mode >= 3 && after_step(L, h) == FB_NONE) return answer(L, s, h, true);', '        if (g_mode >= 3) return answer(L, s, h, true);'));
  # 20: stock's second GC check left out after a real step (a GC in debt steps there again)
  '20' = @(, @('        if (gc_due(L)) gc_step(L);', '        (void)0;'));
  # 21: stock's continuation does not read upvalue 2 again (always two arguments)
  '21' = @(, @('    if (upvalue2_true(L)) { p_remove(L, 3); p_call(L, 1, 1); }', '    if (false) { p_remove(L, 3); p_call(L, 1, 1); }'));
  # 22: after a real step, a call hook set by a finalizer is not looked at
  '22' = @(, @('    if ((lfield<uint8_t>(L, kLHookMask) & (kMaskCall | kMaskRet)) != 0) return FB_HOOK;   // lua_call(f) would call them', ''));
  # 23: after a real step, the function object (lua_setupvalue by a finalizer) and the holders are not read again
  '23' = @(, @('    const int why = engine_side(h.k, rd<const uint8_t*>(fcl + kClUpv, 0) + kUdData, r1, r2);', '    const int why = FB_NONE; (void)fcl;'));
  # 24: the probe reports the byte after the gate (gcstate) as the gate
  '24' = @(, @('    return ok ? at : -1;', '    return ok ? at + 1 : -1;'));
  # 25: verify mode's GC check never counts a mismatch
  '25' = @(, @('|| !gate_closed(L)) s.gcMismatch++;', '|| !gate_closed(L)) (void)0;'));
  # 26: after a real step, upvalue 2 (flipped by a finalizer) is not read again: answered fast instead of the one-argument call
  '26' = @(, @('    if (upvalue2_true(L)) return FB_SHAPE;                 // stock: one argument + lua_remove(L, 3)', ''));
}[$N]
if (-not $m) { Write-Output "no mutant $N"; exit 2 }
foreach ($r in $m) {
  if (-not $t.Contains($r[0])) { Write-Output "MUTANT $N ANCHOR MISSING: $($r[0])"; exit 2 }
  $t = $t.Replace($r[0], $r[1])
}
New-Item -ItemType Directory -Force "$Out\mut$N" | Out-Null
[IO.File]::WriteAllText("$Out\mut$N\eq_fast.h", $t)
exit 0
