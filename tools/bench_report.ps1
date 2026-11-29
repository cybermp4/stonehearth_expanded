# bench_report.ps1 - metrics for one hook run folder over a measured window.
#   Window metrics come from the per-second timeline.tsv / jobs_timeline.tsv rows with From < t_s <= From+Seconds.
#   Parallel-A* totals and the frame histogram come from summary.txt (whole run; they only accumulate while unpaused).
# Usage: & bench_report.ps1 -RunDir <runs\yyyyMMdd_HHmmss> -From <elapsed s at window start> [-Seconds 180]
# Returns an ordered dictionary (also used by bench_run.ps1).
param([Parameter(Mandatory)] [string] $RunDir, [Parameter(Mandatory)] [double] $From, [int] $Seconds = 180)
$ErrorActionPreference = 'Stop'

function Read-Tsv([string]$path) {
    $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs); $text = $sr.ReadToEnd(); $sr.Close()
    $lines = $text -split "`r?`n" | Where-Object { $_ }
    $hdr = $lines[0] -split "`t"
    $rows = foreach ($l in $lines | Select-Object -Skip 1) {
        $f = $l -split "`t"; $o = @{}
        for ($i = 0; $i -lt $hdr.Count -and $i -lt $f.Count; $i++) {
            $v = 0.0; if ([double]::TryParse($f[$i], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { $o[$hdr[$i]] = $v } }
        $o
    }
    return $rows                                   # unrolled: one hashtable per pipeline item
}
function Sum($rows, [string]$col) { $s = 0.0; foreach ($r in $rows) { if ($r.ContainsKey($col)) { $s += $r[$col] } }; $s }
function Pct([double]$a, [double]$b) { if ([double]::IsNaN($a) -or [double]::IsNaN($b) -or $b -le 0) { '' } else { [math]::Round(100 * $a / $b, 2) } }
function Rnd([double]$v, [int]$d = 2) { if ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { '' } else { [math]::Round($v, $d) } }

$to = $From + $Seconds
$tl = @(Read-Tsv (Join-Path $RunDir 'timeline.tsv')      | Where-Object { $_['t_s'] -gt $From -and $_['t_s'] -le $to })
$jt = @(Read-Tsv (Join-Path $RunDir 'jobs_timeline.tsv') | Where-Object { $_['t_s'] -gt $From -and $_['t_s'] -le $to })
if ($tl.Count -lt 10) { throw "only $($tl.Count) timeline rows in ($From, $to] - wrong -From?" }

# summary.txt: key -> fields
$sum = @{}
$fs = [IO.File]::Open((Join-Path $RunDir 'summary.txt'), 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs); $stext = $sr.ReadToEnd(); $sr.Close()
foreach ($l in ($stext -split "`r?`n")) { $f = $l -split "`t"; if ($f.Count -ge 2) { $k = $f[0].Trim(); if (-not $sum.ContainsKey($k)) { $sum[$k] = @($f[1..($f.Count - 1)]) } } }
function S([string]$k, [int]$i = 0) { if ($sum.ContainsKey($k) -and $sum[$k].Count -gt $i) { $s = $sum[$k][$i] -replace '[^0-9.\-]', ''; if ($s) { return [double]$s } }; [double]::NaN }

$m = [ordered]@{}
$wall = (Sum $tl 'wall_ms') / 1000.0; $ticks = Sum $tl 'game_ticks'
$m.window_s = Rnd $wall 1; $m.ticks = $ticks; $m.ticks_per_s = Rnd ($ticks / $wall)
# server-thread work per tick = wall time minus idle time (lower = more headroom)
$m.'server_busy_ms/t' = Rnd (((Sum $tl 'wall_ms') - (Sum $tl 'idle_ms')) / $ticks)
$m.'server_busy_%' = Rnd (100 * (1 - (Sum $tl 'idle_ms') / (Sum $tl 'wall_ms'))) 1
foreach ($p in 'tick', 'lua_update', 'jobs', 'lua_traces', 'physics', 'messages', 'gc_idle', 'idle_wait') { $m."$($p)_ms/t" = Rnd ((Sum $tl "$($p)_ms") / $ticks) }
$m.'astar_direct_ms/t' = Rnd ((Sum $jt 'AStarPathFinder::Work_ms') / $ticks)
$m.'itemfinder_ms/t'   = Rnd ((Sum $jt 'ItemFinder::Work_ms') / $ticks)
$m.'spatialcache_ms/t' = Rnd ((Sum $jt 'SpatialCacheFiller::Work_ms') / $ticks)
$m.'topology_ms/t'     = Rnd ((Sum $jt 'TopologyService::Work_ms') / $ticks)

# whole-run (unpaused) values from summary.txt
$st = S 'game_ticks'
$m.'run_ticks' = $st
$m.'astar_direct_us/call' = Rnd (1000 * (S 'AStarPathFinder::Work' 1) / (S 'AStarPathFinder::Work' 0)) 1
if ($sum.ContainsKey('batched_items')) {
    $m.'run_flush_ms/t' = Rnd ((S 'flush_ms') / $st); $m.'run_par_ms/t' = Rnd ((S 'parallel_phase_ms') / $st); $m.'run_tail_ms/t' = Rnd ((S 'serial_tail_ms') / $st)
    $m.'run_worker_busy_ms/t' = Rnd ((S 'worker_busy_ms') / $st)
    $m.'run_batched/t' = Rnd ((S 'batched_items') / $st) 1; $m.'run_rounds/t' = Rnd ((S 'rounds') / $st) 1
    $m.'batched_us/item' = Rnd (1000 * (S 'worker_busy_ms') / (S 'batched_items')) 1
    $m.fibers_created = S 'fibers_created'; $m.executors = S 'executors'; $m.nav_leftover_errors = S 'nav_leftover_ERRORS'
    $m.early_t1 = S 'early_completions_T1'; $m.early_t2 = S 'early_completions_T2'
    $m.'navwait_parks/t' = Rnd ((S 'parked_nav_wait') / $st); $m.'nav_spins/t' = Rnd ((S 'nav_spins') / $st) 0
    $m.failed_exceptions = S 'failed_exceptions'; $m.par_disabled = S 'parallel_disabled_after_exception'
    $m.'alloc_contended_%' = Pct (S 'alloc_contended') (S 'alloc_locked')
    $m.'tile_lookup_hit_%' = Pct ((S 'tile_tls_hits') + (S 'tile_table_hits')) ((S 'tile_tls_hits') + (S 'tile_table_hits') + (S 'tile_locked'))
    $m.'tile_verified_hit_%' = Pct (S 'tile_verified_hits') ((S 'tile_verified_hits') + (S 'tile_first_touch'))
}
# frame periods of ticked frames (whole run)
$fr = 0.0; $fast = 0.0; $slow = 0.0
if ($sum.ContainsKey('frame_period_histogram(ticked frames)')) {
    foreach ($v in $sum['frame_period_histogram(ticked frames)']) {
        if ($v -match '<(\d+):(\d+)') { $b = [int]$Matches[1]; $n = [double]$Matches[2]; $fr += $n; if ($b -le 56) { $fast += $n }; if ($b -gt 66) { $slow += $n } }
    }
}
$m.'run_frames<=56ms_%' = $(if ($fr) { Rnd (100 * $fast / $fr) 1 } else { '' })
$m.'run_frames>66ms_%'  = $(if ($fr) { Rnd (100 * $slow / $fr) 1 } else { '' })
$m.'run_lua_updates>=100ms' = S 'updates_ge_100ms'
return $m
