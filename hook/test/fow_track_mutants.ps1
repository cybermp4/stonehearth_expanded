# Writes mutant N of hook\src\fow_track_core.h (a one-line edit of the real header text) to OutDir\fow_track_core.h,
# for build_fow_track_test.cmd. Exit 2 when the anchor text is missing (the header changed: update the table).
param([Parameter(Mandatory)][string]$Header, [Parameter(Mandatory)][int]$Mutant, [Parameter(Mandatory)][string]$OutDir)
$ErrorActionPreference = 'Stop'
$table = @{
    # 1 the camera compare misses the last byte (output texture)
    1  = @('memcmp(st.last.cam, s.cam, sizeof(s.cam)) != 0', 'memcmp(st.last.cam, s.cam, sizeof(s.cam) - 1) != 0')
    # 2 the hook-reported reasons are ignored
    2  = @('uint32_t r = pending;', 'uint32_t r = 0;')
    # 3 refresh one frame late
    3  = @('st.sinceRender >= refreshFrames', 'st.sinceRender > refreshFrames')
    # 4 a skipped frame resets the frames-since-render count (refresh never comes)
    4  = @('if (d.act == ACT_SKIP) { st.sinceRender++; return; }', 'if (d.act == ACT_SKIP) { st.sinceRender = 0; return; }')
    # 5 the context scan skips the last id
    5  = @('for (size_t i = 0; i < n; i++) if (drawn.has(', 'for (size_t i = 0; i + 1 < n; i++) if (drawn.has(')
    # 6 a context list that is not built yet counts as not drawn
    6  = @('if (!built || (!b && n) || n > 255) return true;', 'if ((!b && n) || n > 255) return true;')
    # 7 the verify compare misses the last row
    7  = @('for (int y = 0; y < h; y++) {', 'for (int y = 0; y < h - 1; y++) {')
    # 8 verify mode verifies changed frames too (a changed frame must always be a plain render)
    8  = @('if (!d.unchanged) return d;', 'if (!d.unchanged && mode != MODE_VERIFY) return d;')
    # 9 the uniform compare ignores the value
    9  = @('const bool same = lastN == cnt && memcmp(last, v, sizeof(float) * (size_t)cnt) == 0;', 'const bool same = lastN == cnt;')
    # 10 occlusion culling ignored
    10 = @('if (s.occlusion) r |= R_OCCLUSION;', '')
    # 11 context ids read unsigned
    11 = @('drawn.has((int)(int8_t)b[i])', 'drawn.has((int)b[i])')
    # 12 an overflowed drawn set still counts as known
    12 = @('bool known() const { return n > 0 && !overflow; }', 'bool known() const { return n > 0; }')
    # 13 a uniform without a name is ignored
    13 = @('if (!name) return true;', 'if (!name) return false;')
    # 14 verify frames are not counted as rendered
    14 = @('if (d.act == ACT_SKIP) skipped++; else rendered++;', 'if (d.act == ACT_SKIP) skipped++; if (d.act == ACT_RENDER) rendered++;')
    # 15 the box does not grow left
    15 = @('if (x < d.x0) d.x0 = x;', '')
    # 16 the target compare is skipped
    16 = @('if (st.haveRender && memcmp(st.last.tgt, s.tgt, sizeof(s.tgt)) != 0) r |= R_TARGET;', '')
    # 17 unknown drawn contexts no longer force init
    17 = @('if (!st.haveRender || !ctxKnown) r |= R_INIT;', 'if (!st.haveRender) r |= R_INIT;')
}
if (-not $table.ContainsKey($Mutant)) { Write-Output "no mutant $Mutant"; exit 2 }
$t = [IO.File]::ReadAllText($Header)
$r = $table[$Mutant]
if (-not $t.Contains($r[0])) { Write-Output "MUTANT $Mutant ANCHOR MISSING"; exit 2 }
New-Item -ItemType Directory -Force $OutDir | Out-Null
[IO.File]::WriteAllText((Join-Path $OutDir 'fow_track_core.h'), $t.Replace($r[0], $r[1]))
exit 0
