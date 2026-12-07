# cpcall_reuse_mutants.ps1 - writes mut<N>\lapi.c: hook\lua51\src\lapi.c with one deliberate cpcall_reuse bug
# (build_cpcall_reuse_test.cmd links each into a Lua DLL and expects the test to FAIL with it).
# Usage: cpcall_reuse_mutants.ps1 <hook\lua51\src dir> <out dir> <N>
param([string]$Src, [string]$Out, [string]$N)
$t = [IO.File]::ReadAllText("$Src\lapi.c")
$m = @{
  # 1: the environment is lost (the cached closure keeps the registry instead of the caller's environment)
  '1' = @(, @("    cl->c.env = env;`n    luaC_objbarrier(L, cl, env);  /* as lua_setfenv */", '    (void)env;'));
  # 2: a busy closure counts as idle (a nested cpcall takes the closure of the call it is nested in)
  '2' = @(, @('    if (ttisfunction(c) && clvalue(c)->c.isC && clvalue(c)->c.f == cpc_idle) {', '    if (ttisfunction(c)) {'));
  # 3: released only after a successful call (a Lua error leaks the slot and keeps its environment alive)
  '3' = @(, @('    if (c.cl != NULL) cpc_release(L, c.cl);  /* also after a Lua error (luaD_pcall returned its status) */',
              '    if (c.cl != NULL && status == 0) cpc_release(L, c.cl);'));
  # 4: released without resetting the environment (an idle closure keeps the last caller's environment alive)
  '4' = @(, @("  cl->c.env = reg;`n  luaC_objbarrier(L, cl, reg);", '  (void)reg;'));
  # 5: not released when an engine C++ exception passes through
  '5' = @(, @("      if (c.cl != NULL) cpc_release(L, c.cl);`n      throw;", '      throw;'));
}[$N]
if (-not $m) { Write-Output "no mutant $N"; exit 2 }
foreach ($r in $m) {
  if (-not $t.Contains($r[0])) { Write-Output "MUTANT $N ANCHOR MISSING: $($r[0])"; exit 2 }
  $t = $t.Replace($r[0], $r[1])
}
New-Item -ItemType Directory -Force "$Out\mut$N" | Out-Null
[IO.File]::WriteAllText("$Out\mut$N\lapi.c", $t)
exit 0
