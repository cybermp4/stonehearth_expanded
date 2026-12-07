# lua_encode_mutants.ps1 - writes mut<N>\lua_encode.h: the real header with one deliberate bug (build_lua_encode_test.cmd
# builds the test against each and expects it to FAIL). Usage: lua_encode_mutants.ps1 <hook\src dir> <out dir> <N>
param([string]$Src, [string]$Out, [string]$N)
$t = [IO.File]::ReadAllText("$Src\lua_encode.h")
$m = @{
  # 1: remote mode also skips "__classname"
  '1' = @(, @('if (s[0] == ''_'' && strcmp(s, "__classname") != 0) { c.skipU++;', 'if (s[0] == ''_'') { c.skipU++;'));
  # 2: userdata keys are not skipped
  '2' = @(, @('        if (kt == LT_USERDATA) { c.skipUd++; l_settop(L, ki); continue; }', ''));
  # 3: the value converted before the key (table numbering differs when both are tables)
  '3' = @(, @("        conv_value(c, ki, entry_sub(e, EN_KEY, 1));`r`n        conv_value(c, vi, entry_sub(e, EN_VALUE, 2));",
      "        uint8_t* mk = entry_sub(e, EN_KEY, 1);`r`n        conv_value(c, vi, entry_sub(e, EN_VALUE, 2));`r`n        conv_value(c, ki, mk);"));
  # 4: a table with a metatable is walked raw (no __index lookups, no "object" check)
  '4' = @(, @('        if (l_getmetatable(L, vi)) {', '        if (false && l_getmetatable(L, vi)) {'));
  # 5: a raw __saved_variables is not followed
  '5' = @(, @('        if (hasSv) { delegate(c, vi, o, D_RAWSV); return; }', '        (void)hasSv;'));
  # 6: remote mode ignores "__fields"
  '6' = @(, @('            if (truthy) iter = l_gettop(L); else l_settop(L, -2);', '            l_settop(L, -2);'));
  # 7: a table seen before gets the wrong number
  '7' = @(, @('    if (found >= 0) { c.shared++; return found; }', '    if (found >= 0) { c.shared++; return found + 1; }'));
  # 8: the Lua visited table misses the tables numbered before the first delegation
  '8' = @(, @('    for (int k : c.map->order) {', '    for (int k : std::vector<int>()) {'));
  # 9: the next table number is not read back after a delegation
  '9' = @(, @("    lua_visited_n(c, false);`r`n}", "`r`n}"));
  # 10: a number without its has-bit
  '10' = @(, @('        *(uint32_t*)(o + LO_HAS) |= 4; *(double*)(o + LO_NUM)', '        *(double*)(o + LO_NUM)'));
  # 11: the remote flag read from the wrong bit
  '11' = @(, @('c.remote = (*(const int32_t*)((const uint8_t*)m + 8) & 2) != 0;', 'c.remote = (*(const int32_t*)((const uint8_t*)m + 8) & 1) != 0;'));
  # 12: the anchors are never released (registry refs leak)
  '12' = @(, @('        if (c.map) for (int k : c.map->order) l_unref(L, kRegistry, c.map->slots[(size_t)k].ref);', ''));
  # 13: install does not check stock's field stores
  '13' = @(, @('    for (int i = 0; i < kCodeN; i++)', '    for (int i = 0; i < 0; i++)'));
  # 14: the Lua stack top is not restored on the way out
  '14' = @(, @("        l_settop(L, top);`r`n        t_depth--;", "        t_depth--;"));
  # 15: dobj_encode_direct without Value::Clear before the encode (the reused message keeps its old tables)
  '15' = @(, @("    f_vclear(v);`r`n    try {", "    try {"));
  # 16: dobj_encode_direct does not look at an object already in out
  '16' = @(, @('    if (*(const uint32_t*)(out + 0x10) & 2) { g_dd.hasObject++; return false; }', ''));
  # 17: an exception in the direct encode leaves out's object has-bit set
  '17' = @(, @("        *(uint32_t*)(out + 0x10) &= ~2u;`r`n        g_dd.exceptions++;", "        g_dd.exceptions++;"));
  # 18: the direct save's marshaller in store mode (flags 0) instead of streaming (2)
  '18' = @(, @("    Marsh2 m{ store, 2, 0 };`r`n    uint8_t* v = (uint8_t*)f_mutobj(out);", "    Marsh2 m{ store, 0, 0 };`r`n    uint8_t* v = (uint8_t*)f_mutobj(out);"));
  # 19-29: lua_encode_meta (resolve / chain_get)
  # 19: lookups ignore the metatable's __index (raw only)
  '19' = @(, @('        l_pushvalue(L, c.sIndex); l_rawget(L, base + 2);   // base+3: the metatable''s raw __index (as fasttm)', '        l_pushnil(L);'));
  # 20: a function __index taken as "no __index" instead of going to stock
  '20' = @(, @('        if (it != LT_TABLE) { l_settop(L, base); return it == LT_FUNCTION ? D_MT_FUNCTION : D_MT_OTHER; }',
               '        if (it != LT_TABLE) { l_settop(L, base); l_pushnil(L); return -1; }'));
  # 21: "object" without __saved_variables encoded as a table (stock: type nil)
  '21' = @(, @('        if (none) { delegate(c, vi, o, D_OBJECT_NOSV); return; }   // stock: type nil + an error log line', '        (void)none;'));
  # 22: __saved_variables followed one step only
  '22' = @(, @("        moved = true;`r`n        if (l_type(L, base + 1) != LT_TABLE) break;", "        moved = true;`r`n        break;"));
  # 23: remote mode's "__fields" read raw instead of through __index
  '23' = @(, @('            why = chain_get(c, base + 1, c.sFields);   // base+2', '            why = -1; l_pushvalue(L, c.sFields); l_rawget(L, base + 1);'));
  # 24: a false __saved_variables followed (stock: toboolean)
  '24' = @(, @('        if (l_toboolean(L, base + 2) != 1) { l_settop(L, base + 1); break; }', '        if (l_type(L, base + 2) == LT_NIL) { l_settop(L, base + 1); break; }'));
  # 25: "object" never recognised
  '25' = @(, @('    const bool object = l_type(L, base + 1) == LT_STRING && strcmp(l_tolstring(L, base + 1, nullptr), "object") == 0;', '    const bool object = false;'));
  # 26: a resolved table's "__fields" table not iterated
  '26' = @(, @('            if (truthy) iter = base + 2; else l_settop(L, base + 1);', '            l_settop(L, base + 1);'));
  # 27: a raw false value taken as a miss (the lookup goes on into __index)
  '27' = @(, @('        if (l_type(L, base + 2) != LT_NIL) { l_replace(L, base + 1); return -1; }', '        if (l_toboolean(L, base + 2)) { l_replace(L, base + 1); return -1; }'));
  # 28: lua_encode_meta=0 still resolves raw __type / __saved_variables here (the switch must switch)
  '28' = @(, @('        if (g_meta && (hasType || hasSv)) { resolve(c, vi, o, false); return; }', '        if (hasType || hasSv) { resolve(c, vi, o, false); return; }'));
  # 29: lua_encode_meta=0 still resolves tables with a metatable here
  '29' = @(, @('            if (!g_meta) { delegate(c, vi, o, D_METATABLE); return; }', ''));
}[$N]
if (-not $m) { Write-Output "no mutant $N"; exit 2 }
foreach ($r in $m) {
  $from = $r[0]; $to = $r[1]
  if (-not $t.Contains($from)) { $from = $from.Replace("`r`n", "`n"); $to = $to.Replace("`r`n", "`n") }
  if (-not $t.Contains($from)) { Write-Output "MUTANT $N ANCHOR MISSING: $($r[0])"; exit 2 }
  $t = $t.Replace($from, $to)
}
New-Item -ItemType Directory -Force "$Out\mut$N" | Out-Null
[IO.File]::WriteAllText("$Out\mut$N\lua_encode.h", $t)
exit 0
