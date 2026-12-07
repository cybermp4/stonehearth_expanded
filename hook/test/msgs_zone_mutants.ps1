# Writes mutant N of hook\src\msgs_zone_core.h (a one-line edit of the real header text) to OutDir\msgs_zone_core.h,
# for build_msgs_zone_test.cmd. Exit 2 when the anchor text is missing (the header changed: update the table).
param([Parameter(Mandatory)][string]$Header, [Parameter(Mandatory)][int]$Mutant, [Parameter(Mandatory)][string]$OutDir)
$ErrorActionPreference = 'Stop'
$table = @{
    # 1 an end pops the outermost entry with its address
    1  = @('for (int i = n - 1; i >= 0; i--) {', 'for (int i = 0; i < n; i++) {')
    # 2 the dropped inner entries are miscounted
    2  = @('unpaired += (uint64_t)(n - 1 - i);', 'unpaired += (uint64_t)(n - i);')
    # 3 an outer end pops only one entry (the inner ones stay)
    3  = @('out = e[i]; n = i;', 'out = e[i]; n = n - 1;')
    # 4 a begin on a full stack is not counted
    4  = @('if (n >= kMax) { overflow++; return false; }', 'if (n >= kMax) { return false; }')
    # 5 stray ends not counted
    5  = @('        strayEnds++;', '')
    # 6 the top row is the outermost zone
    6  = @('int top_row() const { return n ? e[n - 1].row : -1; }', 'int top_row() const { return n ? e[0].row : -1; }')
    # 7 p90 computed as the median
    7  = @('frstat::pct_sorted(s.data(), s.size(), 0.9)', 'frstat::pct_sorted(s.data(), s.size(), 0.5)')
    # 8 the per-second list not sorted before the percentiles
    8  = @('std::vector<float> s = v; std::sort(s.begin(), s.end());', 'std::vector<float> s = v;')
    # 9 no cap on the per-second list
    9  = @('if (v.size() < kMaxSeconds) v.push_back(ms);', 'v.push_back(ms);')
    # 10 the max only from the stored seconds
    10 = @('if (ms > maxMs) maxMs = ms;', 'if (ms > maxMs && v.size() < kMaxSeconds) maxMs = ms;')
    # 11 seconds counted only while stored
    11 = @('        seconds++;', '        if (v.size() < kMaxSeconds) seconds++;')
}
if (-not $table.ContainsKey($Mutant)) { Write-Output "no mutant $Mutant"; exit 2 }
$t = [IO.File]::ReadAllText($Header)
$r = $table[$Mutant]
if (-not $t.Contains($r[0])) { Write-Output "MUTANT $Mutant ANCHOR MISSING"; exit 2 }
New-Item -ItemType Directory -Force $OutDir | Out-Null
[IO.File]::WriteAllText((Join-Path $OutDir 'msgs_zone_core.h'), $t.Replace($r[0], $r[1]))
exit 0
