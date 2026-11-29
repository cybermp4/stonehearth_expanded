# ab_report.ps1 - in-run A/B analysis of one hook run (features.ini ab_seconds > 0).
# The hook switches the A/B'd features on/off every ab_seconds and writes ab_mode per second in timeline.tsv
# (1 = on, 0 = off, -1 = switched mid-second). Because both modes see the same colony at almost the same moment,
# run-to-run drift cancels. Reports per-mode averages plus a PAIRED estimate: each "on" block vs the average of its
# neighbouring "off" blocks, mean +- 95% interval.
# Usage: & ab_report.ps1 -RunDir <runs\...> -From <elapsed s> [-Seconds 180]
param([Parameter(Mandatory)] [string] $RunDir, [Parameter(Mandatory)] [double] $From, [int] $Seconds = 180)
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
function Read-Rows([string]$path) {
    $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs); $text = $sr.ReadToEnd(); $sr.Close()
    $lines = $text -split "`r?`n" | Where-Object { $_ }; $hdr = $lines[0] -split "`t"
    foreach ($l in $lines | Select-Object -Skip 1) {
        $f = $l -split "`t"; $o = @{}
        for ($i = 0; $i -lt $hdr.Count -and $i -lt $f.Count; $i++) { $v = 0.0; if ([double]::TryParse($f[$i], [Globalization.NumberStyles]::Float, $inv, [ref]$v)) { $o[$hdr[$i]] = $v } }
        $o
    }
}
$to = $From + $Seconds
$tl = @(Read-Rows (Join-Path $RunDir 'timeline.tsv') | Where-Object { $_['t_s'] -gt $From -and $_['t_s'] -le $to -and $_.ContainsKey('ab_mode') })
$jt = @{}; foreach ($r in (Read-Rows (Join-Path $RunDir 'jobs_timeline.tsv'))) { $jt[('{0:F1}' -f $r['t_s'])] = $r }
if ($tl.Count -lt 20) { throw "only $($tl.Count) timeline rows with ab_mode in the window" }

# blocks of consecutive seconds with the same mode; drop the first second of each block (transition)
$blocks = @(); $cur = $null
foreach ($r in $tl) {
    $m = [int]$r['ab_mode']
    if ($m -lt 0) { $cur = $null; continue }
    if (-not $cur -or $cur.mode -ne $m) { $cur = [pscustomobject]@{ mode = $m; rows = New-Object System.Collections.ArrayList; first = $true }; $blocks += $cur; continue }   # skip first second
    [void]$cur.rows.Add($r)
}
function Agg($rows) {
    $wall = 0.0; $idle = 0.0; $ticks = 0.0; $lua = 0.0; $jobs = 0.0; $tick = 0.0; $traces = 0.0; $astar = 0.0
    foreach ($r in $rows) {
        $wall += $r['wall_ms']; $idle += $r['idle_ms']; $ticks += $r['game_ticks']; $lua += $r['lua_update_ms']; $jobs += $r['jobs_ms']
        $tick += $r['tick_ms']; $traces += $r['lua_traces_ms']
        $j = $jt[('{0:F1}' -f $r['t_s'])]; if ($j -and $j.ContainsKey('AStarPathFinder::Work_ms')) { $astar += $j['AStarPathFinder::Work_ms'] }
    }
    if ($ticks -le 0) { return $null }
    [pscustomobject]@{ secs = @($rows).Count; ticks = $ticks; tps = $ticks * 1000 / $wall; busy = ($wall - $idle) / $ticks; idle = 100 * $idle / $wall
                       lua = $lua / $ticks; jobs = $jobs / $ticks; tick = $tick / $ticks; traces = $traces / $ticks; astar_direct = $astar / $ticks }
}
$on = Agg ($blocks | Where-Object mode -eq 1 | ForEach-Object { $_.rows } | ForEach-Object { $_ })
$off = Agg ($blocks | Where-Object mode -eq 0 | ForEach-Object { $_.rows } | ForEach-Object { $_ })

# paired: each block's server ms/tick vs the mean of its neighbours of the other mode
$bv = @($blocks | ForEach-Object { $a = Agg $_.rows; if ($a) { [pscustomobject]@{ mode = $_.mode; busy = $a.busy; tps = $a.tps } } })
$diffs = @(); $tdiffs = @()
for ($i = 0; $i -lt $bv.Count; $i++) {
    if ($bv[$i].mode -ne 1) { continue }
    $nb = @(); if ($i -gt 0 -and $bv[$i - 1].mode -eq 0) { $nb += $bv[$i - 1] }; if ($i + 1 -lt $bv.Count -and $bv[$i + 1].mode -eq 0) { $nb += $bv[$i + 1] }
    if ($nb.Count -eq 0) { continue }
    $diffs += $bv[$i].busy - (($nb | Measure-Object busy -Average).Average)
    $tdiffs += $bv[$i].tps - (($nb | Measure-Object tps -Average).Average)
}
function MeanCI($xs) {
    $n = @($xs).Count; if ($n -lt 2) { return @{ n = $n; mean = [double]::NaN; ci = [double]::NaN } }
    $m = ($xs | Measure-Object -Average).Average; $ss = 0.0; foreach ($x in $xs) { $ss += ($x - $m) * ($x - $m) }
    $sd = [math]::Sqrt($ss / ($n - 1)); @{ n = $n; mean = $m; ci = 1.96 * $sd / [math]::Sqrt($n) }
}
$d = MeanCI $diffs; $t = MeanCI $tdiffs
$res = [ordered]@{}
foreach ($k in 'secs', 'ticks', 'tps', 'busy', 'idle', 'lua', 'jobs', 'astar_direct', 'tick', 'traces') {
    $res["on_$k"] = if ($on) { [math]::Round($on.$k, 2) } else { '' }
    $res["off_$k"] = if ($off) { [math]::Round($off.$k, 2) } else { '' }
}
$res.paired_blocks = $d.n
$res.paired_busy_diff_ms = [math]::Round($d.mean, 2); $res.paired_busy_ci95 = [math]::Round($d.ci, 2)
$res.paired_tps_diff = [math]::Round($t.mean, 2); $res.paired_tps_ci95 = [math]::Round($t.ci, 2)
$res.verdict = if ([double]::IsNaN($d.mean)) { 'not enough blocks' } elseif ($d.mean + $d.ci -lt 0) { 'ON IS FASTER (server ms/tick lower, beyond 95% interval)' } elseif ($d.mean - $d.ci -gt 0) { 'ON IS SLOWER (beyond 95% interval)' } else { 'no significant difference' }
return $res
