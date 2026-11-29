# bench_run.ps1 - one reproducible benchmark run on the DEV copy (C:\Dev\Stonehearth) with the stonehearth_expanded hook:
#   write features.ini -> launch via injector (auto-loads the save set in user_settings "game.load_game") ->
#   wait for the server to finish loading and the UI to come up -> unpause via the UI (DevTools Runtime.evaluate,
#   radiant.call('stonehearth:set_player_game_speed', n)) -> settle -> measure a fixed window -> close the game ->
#   append one row to runs\bench_results.tsv (and bench.txt in the run folder).
# Usage:
#   powershell -File bench_run.ps1 -Name base   -Set "astar_parallel=0"
#   powershell -File bench_run.ps1 -Name pool1  -Set "astar_parallel=1,astar_workers=1"
#   powershell -File bench_run.ps1 -Name c4     -Set "astar_parallel=0" -AffinityMask 0xFF   # 8 logical CPUs = 4 cores w/ SMT
#   powershell -File bench_run.ps1 -Name pt4x   -Playtest -SegmentHeap -SaveId 1794936607895 -Speed 4 -MeasureSeconds 900
#   powershell -File bench_run.ps1 -Name check  -Playtest -SegmentHeap -SaveId 1794936607895 -DryRun   # prints, changes nothing
param(
    [Parameter(Mandatory)] [string] $Name,
    [string] $Set = '',                       # "key=value,key=value" overrides for features.ini
    [int] $SettleSeconds = 30, [int] $MeasureSeconds = 180, [int] $Speed = 1,
    [long] $AffinityMask = 0, [int] $Port = 1338, [int] $UiNodesReady = 5000,
    [int] $ExitWaitSeconds = 120,             # Close-Game / the restores / the swaps: wait up to this long for the game's processes to
                                              # end and its exe + lua-5.1.5.dll to be free (a force-killed 11 GB process takes seconds
                                              # to go; night run 5, 2026-11-27: the restore's Copy-Item hit "being used by another process")
    [switch] $ReportOnly, [string] $ReportDir = '', [double] $From = -1, [int] $Asserts = 0,  # -ReportOnly: recompute a finished run
    [string] $SaveId = '',                    # auto-load this saved_games id for this run (restored afterwards)
    [switch] $Vanilla,                        # BASE GAME: original lua dll, mods\stonehearth_expanded_uifix parked, every fix off (hook = stopwatch)
    [string] $LuaDll = '',                    # use this lua-5.1.5.dll for the run (e.g. native\lua51\build_gen\...), restored after
    [switch] $NoAceFix,                       # park mods\stonehearth_expanded_ace (runtime ACE fixes) for this run (also implied by -Vanilla)
    [switch] $NoAiFix,                        # park mods\stonehearth_expanded_aifix (runtime AI fixes) for this run (also implied by -Vanilla)
    [string] $ResultsFile = '',               # append the row here instead of runs\bench_results.tsv (load-time runs)
    [string] $StonehearthMods = '',           # "key=value,..." in user_settings mods.stonehearth for this run (e.g. stonehearth_expanded_fast_material=1; values: numbers or true / false)
    [string] $AiFixMods = '',                 # same for mods.stonehearth_expanded_aifix (e.g. path_tostring_cut=true)
    [switch] $KeepSpeedCap,                   # with -Speed above 1: keep stonehearth_expanded_bugfix speed_cap on (on by default since 2026-11-22; it caps
                                              # the 100 / 200 saves at 2x / 1x). Without it a run above 1x turns the cap off for the run,
                                              # so the speed asked for is the speed measured.
    [switch] $Playtest,                       # main with EVERY fix on: tools\playtest.ps1 -DryRun's features (main's committed features.ini
                                              # defaults + the native play-test switches; -Set still on top) and its user_settings (the Lua
                                              # play-test switches, mods.*); needs -SaveId; not with -Vanilla
                                              # (-AiFixMods keys, and -StonehearthMods keys the play test does not set itself, are
                                              # added on top of the play-test user_settings; a key it sets is refused).
                                              # Without it, keys missing from the list below (calloc_fast, gc_floor_ms, ...) run at the
                                              # hook's compiled default (0), not at features.ini's value.
                                              # It does NOT change the exe: the real play test runs the segment heap, so add -SegmentHeap.
    [switch] $SegmentHeap,                    # run on the segment-heap exe: tools\segheap.ps1 -Apply before the launch (if the dev exe is
                                              # stock), -Restore after the run (finally, also after a failure / Ctrl+C; a hard-killed run is
                                              # restored at the next bench_run's start). Not with -Vanilla (the base game is the stock exe).
                                              # Every run records the exe it ran (segheap.ps1 -Kind, read from the file) in bench.txt and
                                              # in bench_results.tsv's last column "exe", and the heap the process got (mem_heaps.tsv) as
                                              # bench.txt "heap_seen"; a disagreement is put in the note.
    [switch] $DryRun                          # print the features, the exe now and what -SegmentHeap would do; write nothing, no launch
    # (NB: PowerShell names are case-insensitive - never add a parameter that collides with $runDir/$asserts/$note below)
)
$ErrorActionPreference = 'Stop'
$Game     = 'C:\Dev\Stonehearth\x64\Stonehearth.exe'
$GameLog  = 'C:\Dev\Stonehearth\stonehearth.log'
$Features = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\native\features.ini'))   # this checkout's (worktrees too)
$Injector = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\native\build\stonehearth_expanded_inject.exe'))
$Runs     = 'C:\Dev\StonehearthPerf\runs'
$Results  = $(if ($ResultsFile) { $ResultsFile } else { Join-Path $Runs 'bench_results.tsv' })

function Log([string]$m) { "{0:HH:mm:ss} [{1}] {2}" -f (Get-Date), $Name, $m }

# ---- save selection and base-game mode
$Settings  = 'C:\Dev\Stonehearth\user_settings.json'
$LuaLive   = 'C:\Dev\Stonehearth\x64\lua-5.1.5.dll'
$LuaOrig   = 'C:\Dev\Stonehearth\x64\lua-5.1.5.original.dll'
$LuaParked = 'C:\Dev\Stonehearth\x64\lua-5.1.5.ours.parked.dll'
$UiMod     = 'C:\Dev\Stonehearth\mods\stonehearth_expanded_uifix'
$AceMod    = 'C:\Dev\Stonehearth\mods\stonehearth_expanded_ace'
$AiMod     = 'C:\Dev\Stonehearth\mods\stonehearth_expanded_aifix'
$TraceMod  = 'C:\Dev\Stonehearth\mods\stonehearth_expanded_tracefix'   # opt-in Lua trace fixes (grid_trace); parked by -Vanilla
$ParkDir   = Join-Path $Runs '_parked'
$SmodPatch = Join-Path $PSScriptRoot 'smod_patch.ps1'   # bakes the UI fixes into radiant/stonehearth .smod
$SmodFlag  = Join-Path $ParkDir 'smods_were_patched'
$SegHeap   = Join-Path $PSScriptRoot 'segheap.ps1'      # segment-heap exe for the dev copy (-Apply / -Restore / -Kind)
$SegFlag   = Join-Path $ParkDir 'segheap_applied_by_bench_run'   # written before -Apply; its presence means "restore after"
$exeType   = ''                                         # segheap.ps1 -Kind just before the launch (bench.txt / results "exe")
# Text edit of game.load_game only: user_settings.json has case-duplicate keys (no JSON round trip), encoding kept.
# Only with the game closed (it rewrites the file on exit). Returns the previous id.
function Set-LoadGame([string]$id) {
    $bytes = [IO.File]::ReadAllBytes($Settings)
    $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $skip = $(if ($bom) { 3 } else { 0 })
    $text = [Text.Encoding]::UTF8.GetString($bytes, $skip, $bytes.Length - $skip)
    $m = [regex]::Match($text, '("load_game"\s*:\s*")(\d*)(")')
    if (-not $m.Success) { throw 'game.load_game not found in user_settings.json' }
    $old = $m.Groups[2].Value
    if ($old -ne $id) {
        $text = $text.Substring(0, $m.Groups[2].Index) + $id + $text.Substring($m.Groups[2].Index + $m.Groups[2].Length)
        [IO.File]::WriteAllText($Settings, $text, (New-Object Text.UTF8Encoding($bom)))
    }
    return $old
}
function Restore-Parked {   # undo a -Vanilla swap / a -SegmentHeap exe (also recovers what an interrupted run left behind)
    if ((Test-Path $SegFlag) -or (Test-Path $LuaParked)) { Assert-GameFilesFree 'before restoring the exe / Lua DLL' }   # both copy over a file the game maps
    if (Test-Path $SegFlag) {   # the game is closed here (callers: run start after the running-game check, catch, finally after Close-Game)
        foreach ($l in @(& $SegHeap -Restore)) { Log "segment heap: $l" }
        Remove-Item $SegFlag -Force
    }
    if (Test-Path $LuaParked) { Copy-Item $LuaParked $LuaLive -Force; Remove-Item $LuaParked -Force; Log 'restored our lua-5.1.5.dll' }
    if (Test-Path $SmodFlag) { & $SmodPatch -Apply | Out-Null; Remove-Item $SmodFlag -Force; Log 're-applied the patched smods' }
    foreach ($mod in @(@($UiMod, 'stonehearth_expanded_uifix'), @($AceMod, 'stonehearth_expanded_ace'), @($AiMod, 'stonehearth_expanded_aifix'), @($TraceMod, 'stonehearth_expanded_tracefix'))) {
        $pm = Join-Path $ParkDir $mod[1]
        if (Test-Path $pm) {
            if (Test-Path $mod[0]) { throw "both $($mod[0]) and its parked copy $pm exist - resolve by hand" }
            Move-Item $pm $mod[0]; Log "restored mods\$($mod[1])"
        }
    }
}
function Get-GameProcs { @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Game }) }
function Get-GameFileHolders {   # processes that have the dev exe or Lua DLL mapped (slow: only for the log)
    return @(Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
        $p = $_
        try { if (@($p.Modules | Where-Object { $_.FileName -eq $LuaLive -or $_.FileName -eq $Game }).Count) { "$($p.Name) $($p.Id)" } } catch {}
    })
}
# Waits until no dev-copy game process is left and the exe + lua-5.1.5.dll open exclusively (what the restores and swaps copy
# over). Sets $script:GameFilesFree; its own lines go to the output like every Log line (so it returns nothing).
function Wait-GameFilesFree([string]$why) {
    $script:GameFilesFree = $false
    $waitStart = Get-Date; $deadline = $waitStart.AddSeconds($ExitWaitSeconds); $waited = $false
    while ($true) {
        $procs = @(Get-GameProcs); $held = @()
        if (-not $procs.Count) {
            foreach ($f in @($LuaLive, $Game)) {
                if (Test-Path $f) { try { $fs = [IO.File]::Open($f, 'Open', 'ReadWrite', 'None'); $fs.Close() } catch { $held += (Split-Path $f -Leaf) } }
            }
        }
        if (-not $procs.Count -and -not $held.Count) {
            if ($waited) { Log "game ended, exe and lua-5.1.5.dll free after $([int]((Get-Date) - $waitStart).TotalSeconds) s ($why)" }
            $script:GameFilesFree = $true; return
        }
        if ((Get-Date) -gt $deadline) {
            Log "WARNING: after $ExitWaitSeconds s ($why): $($procs.Count) game process(es) left$(if ($held.Count) { ', still held: ' + ($held -join ', ') }); holders: $((Get-GameFileHolders) -join ', ')"
            return
        }
        if (-not $waited) { Log "waiting up to $ExitWaitSeconds s for the game to end and free its files ($why): $($procs.Count) game process(es)$(if ($held.Count) { ', held: ' + ($held -join ', ') })"; $waited = $true }
        Start-Sleep -Seconds 2
    }
}
function Assert-GameFilesFree([string]$why) {   # the wait, then a clear error instead of Copy-Item's "being used by another process"
    Wait-GameFilesFree $why
    if (-not $script:GameFilesFree) { throw "the dev copy's exe / lua-5.1.5.dll is still in use after $ExitWaitSeconds s ($why): nothing copied (the next bench_run restores any leftovers first)" }
}
function Close-Game {
    $main = Get-GameProcs | Sort-Object StartTime | Select-Object -First 1
    if ($main) { $main.CloseMainWindow() | Out-Null; if (-not $main.WaitForExit(30000)) { Stop-Process -Id $main.Id -Force } }
    Start-Sleep 2
    Get-GameProcs | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    # Stop-Process returns before the process is gone: wait for its end, and for the exe + Lua DLL that Restore-Parked copies over
    Wait-GameFilesFree 'after closing the game'
}

# ---- DevTools (CEF 54: no close handshake, so closing is best effort)
function Get-Page { try { (Invoke-RestMethod -Uri "http://127.0.0.1:$Port/json" -TimeoutSec 5) | Where-Object { $_.type -eq 'page' -and $_.webSocketDebuggerUrl } | Select-Object -First 1 } catch { $null } }
# One DevTools call; returns the raw 'result' object (or $null). With -CollectSeconds, also returns every event message
# received during that time as $script:CdpEvents (used for Console.enable, which replays the page's stored console).
function Invoke-Cdp([string]$method, [hashtable]$params = @{}, [int]$CollectSeconds = 0) {
    $script:CdpEvents = @()
    $page = Get-Page
    if (-not $page) { return $null }
    $ws = New-Object System.Net.WebSockets.ClientWebSocket
    try {
        if (-not $ws.ConnectAsync([Uri]$page.webSocketDebuggerUrl, [Threading.CancellationToken]::None).Wait(5000)) { return $null }
        $msg = @{ id = 1; method = $method; params = $params } | ConvertTo-Json -Depth 6 -Compress
        $bytes = [Text.Encoding]::UTF8.GetBytes($msg)
        $ws.SendAsync((New-Object ArraySegment[byte] (, $bytes)), 'Text', $true, [Threading.CancellationToken]::None).Wait()
        $buf = New-Object byte[] 4194304; $result = $null; $gotResult = $false
        $end = (Get-Date).AddSeconds([Math]::Max(10, $CollectSeconds)); $lastMsg = Get-Date
        $ms = New-Object IO.MemoryStream; $pending = $null
        while ((Get-Date) -lt $end) {
            if (-not $pending) { $pending = $ws.ReceiveAsync((New-Object ArraySegment[byte] (, $buf)), [Threading.CancellationToken]::None) }
            if (-not $pending.Wait(500)) {                       # keep the same pending receive (only one may be outstanding)
                if ($gotResult -and ((Get-Date) - $lastMsg).TotalSeconds -gt 1.5) { break }
                continue
            }
            $r = $pending.Result; $pending = $null; $ms.Write($buf, 0, $r.Count)
            if (-not $r.EndOfMessage) { continue }
            $text = [Text.Encoding]::UTF8.GetString($ms.ToArray()); $ms = New-Object IO.MemoryStream; $lastMsg = Get-Date
            if ($text -match '"id":1[,}]') { $result = ($text | ConvertFrom-Json).result; $gotResult = $true; if ($CollectSeconds -eq 0) { break } }
            else { $script:CdpEvents += $text }
        }
        return $result
    } catch { return $null }
    finally { try { $ws.CloseAsync('NormalClosure', 'done', [Threading.CancellationToken]::None).Wait(1000) | Out-Null } catch { }; $ws.Dispose() }
}
function Invoke-Eval([string]$expr) {
    $r = Invoke-Cdp 'Runtime.evaluate' @{ expression = $expr; returnByValue = $true }
    if ($r -and $r.result) { return $r.result.value } else { return $null }
}
# What the UI is waiting for (App._loadGameServices needs 8 replies before the game UI is built; see bench notes)
$UiDiagExpr = @'
(function(){ var rv = null;
  try { for (var k in Ember.View.views) { var v = Ember.View.views[k]; if (v instanceof App.RootView) { rv = v; break; } } } catch (e) {}
  return JSON.stringify({ nodes: document.getElementsByTagName('*').length, route: rv && rv._currentRoute, screen: rv && rv._currentScreenName,
    rootReady: rv && rv._ready, jobConstants: !!App.jobConstants, resourceConstants: !!App.resourceConstants,
    happinessConstants: !!App.happinessConstants, population: !!App.population, jobController: !!App.jobController,
    catalog: !!App.catalog, bulletinBoard: !!App.bulletinBoard, presenceClient: !!App.presenceClient,
    moduleData: !!App._moduleData, saveVersion: App.currentSaveVersion || null, gameView: !!App.gameView });
})()
'@

# ---- summary.txt (rewritten by the hook every 10 s): key -> remaining tab fields
function Read-Summary([string]$dir) {
    $p = Join-Path $dir 'summary.txt'
    for ($try = 0; $try -lt 10; $try++) {
        try {
            $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite')
            $sr = New-Object IO.StreamReader($fs); $text = $sr.ReadToEnd(); $sr.Close()
            $h = @{}
            foreach ($l in ($text -split "`r?`n")) {
                $f = $l -split "`t"
                if ($f.Count -ge 2) { $k = $f[0].Trim(); if (-not $h.ContainsKey($k)) { $h[$k] = @($f[1..($f.Count - 1)]) } }
            }
            if ($h.ContainsKey('game_ticks') -and $h.ContainsKey('elapsed_s')) { return $h }
        } catch { }
        Start-Sleep -Milliseconds 500
    }
    throw "cannot read $p"
}
function Num($h, [string]$k, [int]$i = 0) {
    if ($h -and $h.ContainsKey($k) -and $h[$k].Count -gt $i) { $s = $h[$k][$i] -replace '[^0-9.\-]', ''; if ($s) { return [double]$s } }
    return [double]::NaN
}
function D($a, $b, [string]$k, [int]$i = 0) { (Num $b $k $i) - (Num $a $k $i) }
function Hist($h) {   # frame_period_histogram buckets "<51:161" -> ordered @{ 51 = 161 }
    $o = [ordered]@{}
    if ($h -and $h.ContainsKey('frame_period_histogram(ticked frames)')) {
        foreach ($v in $h['frame_period_histogram(ticked frames)']) { if ($v -match '<(\d+):(\d+)') { $o[[int]$Matches[1]] = [double]$Matches[2] } }
    }
    return $o
}
function Wait-Newer($dir, [double]$elapsed, [int]$timeoutS = 30) {   # next summary rewrite after `elapsed`
    $end = (Get-Date).AddSeconds($timeoutS)
    do { $s = Read-Summary $dir; if ((Num $s 'elapsed_s') -gt $elapsed) { return $s }; Start-Sleep 1 } while ((Get-Date) -lt $end)
    return $s
}

# ---- the heap the game process really got.
#      1. The hook's own line (hooks from 2026-11-26): hook.log "process heap <addr>: segment|NT heap (signature ...)", read
#         from the heap header (0xDDEEDDEE / 0xFFEEFFEE at +0x10; native\test\heap_kind_test.cpp checks both on this PC).
#      2. Older hooks: the heap addresses of the first mem_heaps.tsv sample. Segment heaps sit on 1 MB+ boundaries (the
#         process heap, heap 0, on 16 MB ones), NT heaps on 64 KB ones (runs 2026-11-22..26). The other heaps vote (most of
#         them 1 MB-aligned = segment); heap 0 alone decides only when it is the only one listed - an NT process heap can
#         land on a 16 MB boundary by chance (run 20261123_025537, stock exe: heap 0 0x...04000000, its eight others not).
#      NOT the number of heaps in that sample: mem_sample stops listing heaps when one HeapSummary takes > 50 ms, so a
#      segment-heap run showed ONE heap only when its first summary was slow (64-68 ms) and all nine when it was fast
#      (33-49 ms): that was the EXE_HEAP_MISMATCH(exe=segment,heap=nt) of runs 20261123_092024 / 095912 and
#      20261126_113704, all with a segment heap.
function Get-HeapSeen([string]$dir) {
    if (-not $dir) { return '' }
    $readShared = { param($f) $fs = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs); $t = $sr.ReadToEnd(); $sr.Close(); $t }
    try {
        $hl = Join-Path $dir 'hook.log'
        if (Test-Path $hl) {
            $m = [regex]::Match((& $readShared $hl), 'process heap [0-9A-Fa-f]+: (segment|NT|unknown) heap')
            if ($m.Success) { return $(if ($m.Groups[1].Value -eq 'NT') { 'nt' } else { $m.Groups[1].Value }) }
        }
        $p = Join-Path $dir 'mem_heaps.tsv'
        if (-not (Test-Path $p)) { return '' }
        $rows = @((& $readShared $p) -split "`r?`n" | Select-Object -Skip 1 | Where-Object { $_ } | ForEach-Object { , ($_ -split "`t") })
        if (-not $rows.Count) { return '' }
        $h0 = $null; $others = 0; $othersMb = 0
        foreach ($r in $rows) {
            if ($r[0] -ne $rows[0][0]) { break }                   # the first sample only
            if ($r[1] -eq '0') { $h0 = $r } else { $others++; if ($r[2] -match '00000$') { $othersMb++ } }   # 1 MB-aligned
        }
        if ($others -ge 2) { return $(if ($othersMb * 2 -gt $others) { 'segment' } else { 'nt' }) }
        if (-not $h0) { return '' }
        if ($h0[2] -match '000000$') { return 'segment' }         # 16 MB-aligned
        if ($h0[2] -match '0000$') { return 'nt' }                # 64 KB-aligned only
        return 'unknown'
    } catch { return '' }
}
# ---- bench_results.tsv: fixed column set (vanilla rows simply leave the parallel columns empty). "exe" is LAST since
#      2026-11-22, so the run folder is no longer the last column (read it by the header name "run").
$ResultCols = @('time','name','features','affinity','window_s','ticks','ticks_per_s','server_busy_ms/t','server_busy_%','tick_ms/t',
                'lua_update_ms/t','jobs_ms/t','lua_traces_ms/t','physics_ms/t','messages_ms/t','gc_idle_ms/t','idle_wait_ms/t',
                'astar_direct_ms/t','itemfinder_ms/t','spatialcache_ms/t','topology_ms/t','run_ticks','astar_direct_us/call',
                'run_flush_ms/t','run_par_ms/t','run_tail_ms/t','run_worker_busy_ms/t','run_batched/t','run_rounds/t','batched_us/item',
                'fibers_created','executors','nav_leftover_errors','early_t1','early_t2','navwait_parks/t','nav_spins/t',
                'failed_exceptions','par_disabled','alloc_contended_%','tile_lookup_hit_%','tile_verified_hit_%','run_frames<=56ms_%','run_frames>66ms_%','run_lua_updates>=100ms',
                'asserts','note','run','exe')
# ---- results file with the columns before "exe" (added 2026-11-22): add the column in place (empty for the old rows) so the
#      history stays in one file; anything else that differs still starts a new file (below). -Check: only say what it would do.
function Update-ResultsHeader([string[]]$cols, [switch]$Check) {
    if (-not (Test-Path $Results)) { return 'new file' }
    $old = ($cols | Select-Object -First ($cols.Count - 1)) -join "`t"
    $first = Get-Content $Results -TotalCount 1
    if ($first -eq ($cols -join "`t")) { return 'up to date' }
    if ($first -ne $old) { return 'other columns: a new file would be started (old one renamed)' }
    $lines = @(Get-Content $Results)
    if ($Check) { return "would add the exe column ($($lines.Count - 1) rows, values empty)" }
    Copy-Item $Results ($Results -replace '\.tsv$', '_before_exe_column.tsv') -Force
    $out = New-Object System.Collections.Generic.List[string]
    $out.Add($lines[0] + "`texe")
    foreach ($l in ($lines | Select-Object -Skip 1)) { $out.Add($l + "`t") }
    $out | Set-Content $Results -Encoding utf8
    return "exe column added ($($lines.Count - 1) old rows, empty; copy before: bench_results_before_exe_column.tsv)"
}
# ---- one results row: window metrics from bench_report.ps1 (per-second timeline) + run metadata
function Write-Result([string]$RunDir, [double]$From, [int]$Asserts, [string]$Note) {
    $heapSeen = Get-HeapSeen $RunDir
    if ($exeType -and $heapSeen -and $heapSeen -ne 'unknown' -and (($exeType -eq 'segment') -ne ($heapSeen -eq 'segment'))) {
        $Note = ("$Note EXE_HEAP_MISMATCH(exe=$exeType,heap=$heapSeen)").Trim()   # e.g. Windows older than 2004 ignores the manifest
    }
    $row = [ordered]@{ time = (Get-Date -Format 'yyyy-MM-dd HH:mm'); name = $Name; features = $featText
                       affinity = $(if ($AffinityMask) { '0x{0:X}' -f $AffinityMask } else { 'all' }) }
    if ($RunDir -and $From -ge 0) {
        try { $m = & (Join-Path $PSScriptRoot 'bench_report.ps1') -RunDir $RunDir -From $From -Seconds $MeasureSeconds; foreach ($k in $m.Keys) { $row[$k] = $m[$k] } }
        catch { $Note = ($Note + ' REPORT_FAILED: ' + $_.Exception.Message).Trim() }
    }
    $row.asserts = $Asserts; $row.note = $Note; $row.run = $(if ($RunDir) { Split-Path $RunDir -Leaf } else { '' })
    $row.exe = $exeType; $row.heap_seen = $heapSeen
    if ($RunDir -and $From -ge 0 -and $featText -match 'ab_seconds=([1-9]\d*)') {   # in-run A/B: per-mode + paired result
        try {
            $ab = & (Join-Path $PSScriptRoot 'ab_report.ps1') -RunDir $RunDir -From $From -Seconds $MeasureSeconds
            ($ab.Keys | ForEach-Object { "{0}`t{1}" -f $_, $ab[$_] }) | Set-Content (Join-Path $RunDir 'ab.txt') -Encoding utf8
            $abLine = [ordered]@{ time = $row.time; name = $Name; features = $featText; run = $row.run }
            foreach ($k in $ab.Keys) { $abLine[$k] = $ab[$k] }
            $abFile = Join-Path $Runs 'ab_results.tsv'
            if (-not (Test-Path $abFile)) { ($abLine.Keys -join "`t") | Set-Content $abFile -Encoding utf8 }
            (($abLine.Keys | ForEach-Object { $abLine[$_] }) -join "`t") | Add-Content $abFile -Encoding utf8
            "---- in-run A/B ----"; $ab.GetEnumerator() | ForEach-Object { "{0,-26} {1}" -f $_.Key, $_.Value }
        } catch { "A/B report failed: $($_.Exception.Message)" }
    }
    if ($RunDir) { ($row.Keys | ForEach-Object { "{0}`t{1}" -f $_, $row[$_] }) | Set-Content (Join-Path $RunDir 'bench.txt') -Encoding utf8 }
    $cols = $ResultCols
    $hdr = $cols -join "`t"
    $upd = Update-ResultsHeader $cols; if ($upd -like "exe column added*") { Log "bench_results.tsv: $upd" }
    if ((Test-Path $Results) -and ((Get-Content $Results -TotalCount 1) -ne $hdr)) {   # columns changed: start a new file
        Move-Item $Results ($Results -replace '\.tsv$', ('_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.tsv'))
    }
    if (-not (Test-Path $Results)) { $hdr | Set-Content $Results -Encoding utf8 }
    (($cols | ForEach-Object { if ($row.Contains($_)) { $row[$_] } else { '' } }) -join "`t") | Add-Content $Results -Encoding utf8
    $row.GetEnumerator() | ForEach-Object { "{0,-26} {1}" -f $_.Key, $_.Value }
}

# ---------------------------------------------------------------------------------------------------------------
if ($ReportOnly) {   # recompute a finished run (no launch): -ReportOnly -ReportDir <dir> -From <elapsed s>
    $featText = $Set; Write-Result -RunDir $ReportDir -From $From -Asserts $Asserts -Note 'recomputed'; return
}
if (Get-GameProcs) { throw 'the dev game is already running - close it first' }
if (Test-Path 'C:\Dev\Stonehearth\compiled_resources') { throw 'C:\Dev\Stonehearth\compiled_resources exists (crash risk, see memory) - move it away first' }
if (Test-Path 'C:\Dev\StonehearthPerf\native\DISABLE') { throw 'kill switch native\DISABLE is present - the hook would not load' }
if ($SegmentHeap -and $Vanilla) { throw '-SegmentHeap cannot be combined with -Vanilla (the base game runs the stock exe)' }

$feat = [ordered]@{ alias = 0; sampler = 1; update = 1; phases = 1; sleep = 1; jobs = 1; astar_parallel = 0; astar_workers = 1; astar_probe = 0; astar_spin_us = 100; astar_main_helps = 0; door_frc = 1
           ab_seconds = 0; ab_parallel = 0; ab_door = 0; json_fix = 1; trace_registry = 2; trace_prune_after = 0; native_heap = 0   # trace fix verified 2026-11-16
           # memory fixes verified 2026-11-16 (runs 212941 + 220330: base -1.15 GB, growth 34-38 -> 24-26 MB/min, 18.5 ticks/s, 0 asserts)
           lua_alloc = 1; lua_alloc_heap = 1; frc_prune = 2; calloc_big_kb = 64; qb_unique = 1; clone_free = 1; tr_fix = 2
           dobj_cache_drop = 2; ui_event_coalesce = 1; heap_optimize_min = 5; astar_log = 0
           # code fixes verified 2026-11-17 (run 000242): growth 26.8 -> 20.2 MB/min, churn -56 %, GL buffers flat, 18.76 ticks/s
           topo_wake_fix = 1; event_copy_fix = 1; batch_vbo_fix = 1; eng_alloc = 0; gl_buffer_log = 0; native_prof = 0
           # A* exact optimizations verified 2026-11-17 (run 031505: 0 mismatches in 6.4 M checks, -32 % per expansion, A* load -29 %)
           astar_edge_cache = 2; astar_skip_dup_h = 1; astar_portal = 2; astar_mod_memo = 2; astar_heap = 2; ab_edge = 0
           # Lua GC prefetch port (runs 062634 + 065116: 752 cycles, avg 36-39 vs ~100 ms) + NaN tripwire/guard, 2026-11-17
           lua_gc_prefetch = 1; ab_gc = 0; nan_trip = 1; nan_guard = 1
           # nav subspace reference-cycle fix (runs 132012 vs 133912: live subspaces flat ~14k vs +343k in 15 min, 0 asserts)
           nav_ss_fix = 1
           # defaults since 2026-11-18 (user OK; same as native\features.ini): exact cube rounding, destroyed-pathfinder fix,
           # destination nav-filter memo (door_frc = 1 above)
           cube_round_fix = 1; pf_zombie_fix = 1; dst_share = 1
           # A* table shrink, default since 2026-11-18 (user OK; run 20261118_080055: -145..-162 MB at 14-18 min, no speed loss)
           astar_shrink = 1024
           # load time, default since 2026-11-18 (user OK; docs/load_time.md section 7: click -> playable 126-128 s -> 41-43 s)
           mod_hash_cache = 1; canon_memo = 1
           # 'Expanded' logo + 200-citizen slider, only while the hook is loaded (user request 2026-11-18; brand.h)
           ui_brand = 1
           # stock / earlier-Expanded saves = same radiant + stonehearth in the load gate + window (launcher installs only;
           # coordinator decision 2026-11-22, docs\base_hash_same.md)
           base_hash_same = 1
           # combined-build switches, default since 2026-11-18 (user OK after runs 20261118_123634 / 131447; same as features.ini)
           job_deadline_guard = 1; job_budget_trim_ms = 8; sensor_dedup = 1; sensor_tile_skip = 1; sensor_nochange = 1; sensor_incr = 1; ai_rp = 1; tpl_hdr = 1
           tpl_modpage = 1; lua_noarg = 1; pcall_reuse = 1; ui_host = 1
           # graphics settings shown by default, every option off (user 2026-11-18); SHEXP_NO_USER_SETTINGS keeps saved choices out
           gfx = 1
           # exact fixes defaulted 2026-11-19 (user rule: tested good -> default): clock wrap (clockfix_100, 20261119_083457),
           # terrain recolor once (A11, graphics chat run 20261119_095845: terrain pixel-identical)
           clock_wrap_fix = 1; terrain_recolor_once = 1
           # exact fixes defaulted 2026-11-19 evening: early mod hash hooks (start-up stall, docs\startup_stall.md), save fixes
           # (save A/B 20261119_223224 / 224528: -0.71 s per save, same bytes; docs\save_time.md section 11c)
           mh_early = 1; fast_ref = 1; save_async = 1
           # light water pass skip (exact: graphics chat run 20261120_002524, 0 changed pixels in 308 verified draws, +19 % fps far)
           light_water_skip = 1
           # region point iteration in the nav filter (exact: verify_rif_200, 20261120_085442, 43.2 M steps, 0 mismatches;
           # A* callback Lua -18 % in nprof4_rif_100, 18.08 vs 17.23 t/s at 4x)
           region_iter_fix = 1 }
if ($Vanilla) {   # base game: every fix off; the hook only measures (timings, Lua sampler, GC atomic() timer)
    foreach ($k in @('json_fix','trace_registry','lua_alloc','lua_alloc_heap','frc_prune','calloc_big_kb','qb_unique','clone_free',
                     'tr_fix','dobj_cache_drop','ui_event_coalesce','heap_optimize_min','topo_wake_fix','event_copy_fix','batch_vbo_fix',
                     'astar_edge_cache','astar_skip_dup_h','astar_portal','astar_mod_memo','astar_heap','lua_gc_prefetch','nan_trip','nan_guard',
                     'door_frc','astar_parallel','nav_ss_fix','cube_round_fix','pf_zombie_fix','dst_share','astar_shrink',
                     'mod_hash_cache','canon_memo','ui_brand','base_hash_same','job_deadline_guard','job_budget_trim_ms','sensor_dedup',
                     'sensor_tile_skip','sensor_nochange','sensor_incr','ai_rp','tpl_hdr','tpl_modpage','lua_noarg','pcall_reuse','ui_host','gfx','clock_wrap_fix','terrain_recolor_once',
                     'mh_early','fast_ref','save_async','light_water_skip','region_iter_fix')) { $feat[$k] = 0 }
    $feat['lua_gc_time'] = 1
}
$playDir = $null
if ($Playtest) {   # every fix on: the play-test dry run (one source for the switch lists), then -Set on top
    if ($Vanilla) { throw '-Playtest cannot be combined with -Vanilla' }   # (-AiFixMods / new -StonehearthMods keys: added on top)
    if (-not $SaveId) { throw '-Playtest needs -SaveId (the dry run rewrites game.load_game)' }
    if (-not (Test-Path "C:\Dev\Stonehearth\saved_games\$SaveId")) { throw "save $SaveId not found in saved_games" }   # before user_settings is touched
    $playDir = Join-Path $Runs '_parked\playtest_dry'
    if (Test-Path $playDir) { Remove-Item $playDir -Recurse -Force }
    New-Item -ItemType Directory -Force $playDir | Out-Null
    Copy-Item $Settings (Join-Path $playDir 'user_settings.json')
    $dry = & (Join-Path $PSScriptRoot 'playtest.ps1') -DryRun $playDir -NoSpeedCap:($Speed -gt 1 -and -not $KeepSpeedCap) -NoSegHeap:(-not $SegmentHeap) 2>&1 | Out-String
    $playFeat = Join-Path $playDir 'features.out.ini'; $playSet = Join-Path $playDir 'user_settings.out.json'
    if (-not (Test-Path $playFeat) -or -not (Test-Path $playSet)) { throw "playtest.ps1 -DryRun wrote no output: $dry" }
    if ($StonehearthMods) {   # only keys the play test leaves unset (a second copy of a key it sets would make the file ambiguous)
        $ptText = [IO.File]::ReadAllText($playSet)
        foreach ($kv in ($StonehearthMods -split ',')) {
            $k = ($kv -split '=')[0].Trim()
            if ($k -and $ptText.Contains('"' + $k + '"')) { throw "-StonehearthMods key '$k' is set by the play test itself; with -Playtest only keys it leaves unset can be added" }
        }
    }
    $added = @()
    foreach ($l in [IO.File]::ReadAllLines($playFeat)) {   # same values as the list above where both have the key; adds the rest
        if ($l -match '^\s*([a-z_]+)\s*=\s*(-?\d+)\s*$') { if (-not $feat.Contains($Matches[1])) { $added += $Matches[1] }; $feat[$Matches[1]] = [int]$Matches[2] }
    }
    Log "-Playtest: features from playtest.ps1 -DryRun ($($added.Count) keys beyond bench_run's list: $($added -join ' '))"
}
foreach ($kv in ($Set -split '[,;]')) {
    if ($kv -match '^\s*([a-z_]+)\s*=\s*(-?\d+)\s*$') { $feat[$Matches[1]] = [int]$Matches[2] }
    elseif ($kv.Trim()) { throw "bad -Set entry '$kv' (expected key=number)" }
}
$featText = ($feat.Keys | ForEach-Object { "$_=$($feat[$_])" }) -join ' '
if ($DryRun) {   # nothing below this point runs: no features.ini, no user_settings, no exe change, no launch
    $nowExe = & $SegHeap -Kind
    Log "DRY RUN features (not written): $featText"
    Log "DRY RUN exe now: $nowExe; -SegmentHeap: $(if (-not $SegmentHeap) { 'no (the run would record exe=' + $nowExe + ')' } elseif ($nowExe -eq 'stock') { 'would run segheap.ps1 -Apply before the launch and -Restore after' } elseif ($nowExe -eq 'segment') { 'already the segment-heap exe: used as it is, left in place after' } else { 'would REFUSE (dev exe is ' + $nowExe + ')' })"
    if ($Playtest -and -not $SegmentHeap) { Log 'DRY RUN note: -Playtest without -SegmentHeap runs the stock exe (the real play test uses the segment heap)' }
    if (Test-Path $SegFlag) { Log "DRY RUN note: $SegFlag exists (an earlier run's exe was not restored): the next real run restores it first" }
    Log "DRY RUN results file: $(Update-ResultsHeader $ResultCols -Check)"
    return
}
Set-Content -Path $Features -Encoding ascii -Value (@("# written by bench_run.ps1 for run '$Name'") + ($feat.Keys | ForEach-Object { "$_=$($feat[$_])" }))
Log "features: $featText$(if ($AffinityMask) { ' affinity=0x{0:X}' -f $AffinityMask })"

Restore-Parked   # leftovers of an interrupted -Vanilla run
$prevLoad = $null
$settingsBackup = $null
if ($Playtest) {   # the dry run's user_settings for this run (Lua play-test switches); whole file restored after.
                   # First, so that -AiFixMods below edits this file (one backup: the user's own file).
    $settingsBackup = Join-Path $Runs '_parked\user_settings.before_stonehearth_mods.json'
    New-Item -ItemType Directory -Force (Split-Path $settingsBackup) | Out-Null
    Copy-Item $Settings $settingsBackup -Force
    $origLoad = [regex]::Match([IO.File]::ReadAllText($Settings), '"load_game"\s*:\s*"(\d*)"').Groups[1].Value
    Copy-Item (Join-Path $playDir 'user_settings.out.json') $Settings -Force
    Set-LoadGame $origLoad | Out-Null   # so -SaveId below records (and restores) the user's own auto-load, not the dry run's
    Log 'user_settings for this run: playtest.ps1 -DryRun output (Lua play-test switches; file restored after the run)'
}
# "key=value,..." -> user_settings mods.<mod> for this run (Lua/UI switches); whole file restored after.
# -StonehearthMods: mods.stonehearth (our baked fixes, ACE PATCH switches); -AiFixMods: mods.stonehearth_expanded_aifix.
$modSets = New-Object System.Collections.ArrayList   # (a plain array of one pair would be unrolled by foreach)
if ($StonehearthMods) { [void]$modSets.Add(@('stonehearth', $StonehearthMods, '-StonehearthMods')) }
if ($AiFixMods) { [void]$modSets.Add(@('stonehearth_expanded_aifix', $AiFixMods, '-AiFixMods')) }
# speed_cap (stonehearth_expanded_bugfix, on by default since 2026-11-22) clamps the speed by town size: a run above 1x turns it off for
# the run (-KeepSpeedCap keeps it; -Vanilla has no cap; -Playtest passes -NoSpeedCap to its dry run instead)
$speedCapOff = $Speed -gt 1 -and -not $KeepSpeedCap -and -not $Vanilla
if ($speedCapOff -and -not $Playtest) { [void]$modSets.Add(@('stonehearth_expanded_bugfix', 'speed_cap=false', 'speed cap off (-Speed above 1)')) }
if ($modSets.Count) {
    if (-not $settingsBackup) {   # (-Playtest made the backup already)
        $settingsBackup = Join-Path $Runs '_parked\user_settings.before_stonehearth_mods.json'
        New-Item -ItemType Directory -Force (Split-Path $settingsBackup) | Out-Null
        Copy-Item $Settings $settingsBackup -Force
    }
    $bytes = [IO.File]::ReadAllBytes($Settings)
    $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $text = [Text.Encoding]::UTF8.GetString($bytes, $(if ($bom) { 3 } else { 0 }), $bytes.Length - $(if ($bom) { 3 } else { 0 }))
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    foreach ($modSet in $modSets) {
        $mod = $modSet[0]; $spec = $modSet[1]; $flag = $modSet[2]
        $pairs = foreach ($kv in ($spec -split ',')) {
            if ($kv -notmatch '^\s*([a-z_]+)\s*=\s*(-?\d+|true|false)\s*$') { throw "bad $flag entry '$kv' (expected key=number|true|false)" }
            "`t`t`t`"$($Matches[1])`" : $($Matches[2])"
        }
        $mm = [regex]::Match($text, '(?m)^\t\t"' + $mod + '"\s*:\s*\{\r?\n')   # mods.<mod> (2 tabs deep, under "mods")
        if ($mm.Success) {   # existing object: our keys first, each followed by a comma (the object's own keys come after)
            $block = (($pairs | ForEach-Object { $_ + ',' }) -join $nl) + $nl
            $text = $text.Substring(0, $mm.Index + $mm.Length) + $block + $text.Substring($mm.Index + $mm.Length)
        } else {
            $m = [regex]::Match($text, '"mods"\s*:\s*\{\r?\n')
            if (-not $m.Success) { throw 'no "mods" object in user_settings.json' }
            $block = "`t`t`"$mod`" : {" + $nl + ($pairs -join (',' + $nl)) + $nl + "`t`t}," + $nl
            $text = $text.Substring(0, $m.Index + $m.Length) + $block + $text.Substring($m.Index + $m.Length)
        }
        Log "user_settings mods.$mod for this run: $spec (file restored after the run)"
    }
    [IO.File]::WriteAllText($Settings, $text, (New-Object Text.UTF8Encoding($bom)))
}
if ($SaveId) {
    if (-not (Test-Path "C:\Dev\Stonehearth\saved_games\$SaveId")) { throw "save $SaveId not found in saved_games" }
    $prevLoad = Set-LoadGame $SaveId
    Log "save $SaveId (auto-load was $prevLoad; restored after the run)"
}
if ($LuaDll) {
    if ($Vanilla) { throw '-LuaDll and -Vanilla cannot be combined' }
    if (-not (Test-Path $LuaDll)) { throw "lua dll $LuaDll not found" }
    if ((Get-FileHash $LuaLive).Hash -ne (Get-FileHash $LuaDll).Hash) { Assert-GameFilesFree 'before the -LuaDll swap'; Copy-Item $LuaLive $LuaParked -Force; Copy-Item $LuaDll $LuaLive -Force }
    Log "lua dll for this run: $LuaDll (the dev copy's own is restored after)"
}
try {   # a failure while swapping must not leave the dev copy half-vanilla (2026-11-19: original Lua dll left live)
if ($Vanilla) {
    if ((Get-FileHash $LuaLive).Hash -ne (Get-FileHash $LuaOrig).Hash) { Assert-GameFilesFree 'before the -Vanilla Lua DLL swap'; Copy-Item $LuaLive $LuaParked -Force; Copy-Item $LuaOrig $LuaLive -Force }
    if (Test-Path $UiMod) { New-Item -ItemType Directory -Force $ParkDir | Out-Null; Move-Item $UiMod (Join-Path $ParkDir 'stonehearth_expanded_uifix') }
    # UI fixes baked into radiant.smod/stonehearth.smod (tools\smod_patch.ps1): put the original archives back
    if ((& $SmodPatch -Status) -match 'active variant: patched') {
        New-Item -ItemType Directory -Force $ParkDir | Out-Null
        & $SmodPatch -Restore | Out-Null; New-Item -ItemType File -Force $SmodFlag | Out-Null
    }
    Log 'BASE GAME: original lua-5.1.5.dll + original smods, mods\stonehearth_expanded_ace (and a leftover stonehearth_expanded_uifix, if any) parked, every fix off (hook = stopwatch only)'
}
if (($Vanilla -or $NoAceFix) -and (Test-Path $AceMod)) {
    New-Item -ItemType Directory -Force $ParkDir | Out-Null; Move-Item $AceMod (Join-Path $ParkDir 'stonehearth_expanded_ace')
    if ($NoAceFix) { Log 'mods\stonehearth_expanded_ace parked for this run' }
}
if (($Vanilla -or $NoAiFix) -and (Test-Path $AiMod)) {
    New-Item -ItemType Directory -Force $ParkDir | Out-Null; Move-Item $AiMod (Join-Path $ParkDir 'stonehearth_expanded_aifix')
    Log 'mods\stonehearth_expanded_aifix parked for this run'
}
if ($Vanilla -and (Test-Path $TraceMod)) {
    New-Item -ItemType Directory -Force $ParkDir | Out-Null; Move-Item $TraceMod (Join-Path $ParkDir 'stonehearth_expanded_tracefix')
}
if ($SegmentHeap) {   # last step of the preparation: a failure above or here restores everything (catch -> Restore-Parked)
    $k = & $SegHeap -Kind
    if ($k -eq 'stock') {
        New-Item -ItemType Directory -Force $ParkDir | Out-Null
        Assert-GameFilesFree 'before the segment-heap exe swap'   # (before the flag: nothing to restore if it throws)
        New-Item -ItemType File -Force $SegFlag | Out-Null   # before -Apply: an interrupted apply is still restored
        foreach ($l in @(& $SegHeap -Apply)) { Log "segment heap: $l" }
    } elseif ($k -eq 'segment') { Log 'segment heap: the dev exe already has it (applied elsewhere): used as it is and left in place' }
    else { throw "-SegmentHeap: the dev exe is '$k', neither the stock exe nor the segment-heap edit (tools\segheap.ps1 -Status)" }
}
$exeType = & $SegHeap -Kind   # what the game will run, read from the file (not from the switch)
if ($SegmentHeap -and $exeType -ne 'segment') { throw "-SegmentHeap: the dev exe is '$exeType' after -Apply" }
if (-not $SegmentHeap -and $exeType -eq 'segment') { Log 'NOTE: the dev exe has the segment heap although -SegmentHeap was not given (recorded as exe=segment)' }
if ($Playtest -and $exeType -ne 'segment') { Log 'NOTE: -Playtest on the stock exe (the real play test uses the segment heap; add -SegmentHeap)' }
Log "exe: $exeType"
} catch {
    Log "FAILED while preparing the run: $($_.Exception.Message) - undoing the swap"
    Restore-Parked
    if ($settingsBackup -and (Test-Path $settingsBackup)) { Copy-Item $settingsBackup $Settings -Force; Remove-Item $settingsBackup -Force; Log 'user_settings.json restored' }
    if ($null -ne $prevLoad) { Set-LoadGame $prevLoad | Out-Null }
    throw
}

$launch = Get-Date
$env:SHEXP_FEATURES = $Features   # the hook reads this file (inherited by the injector and the game)
$env:SHEXP_NO_USER_SETTINGS = '1'   # in-game Settings choices (stonehearth_expanded_options.*) never change a benchmark
$note = ''; $runDir = $null; $s0 = $null; $s1 = $null; $proc = $null
try {
    # inside the try (2026-11-21): a failed launch (e.g. the injector quarantined) still runs the finally, which undoes the swap
    Start-Process -FilePath $Injector -ArgumentList '--launch' -WorkingDirectory (Split-Path $Injector) -ErrorAction Stop
    # game process + run folder
    $end = (Get-Date).AddSeconds(60)
    do { Start-Sleep 1; $proc = Get-GameProcs | Sort-Object StartTime | Select-Object -First 1 } until ($proc -or (Get-Date) -gt $end)
    if (-not $proc) { throw 'game did not start' }
    if ($AffinityMask) { $proc.ProcessorAffinity = [IntPtr]$AffinityMask }   # set early: CEF children inherit it
    $end = (Get-Date).AddSeconds(60)
    do { Start-Sleep 1; $runDir = Get-ChildItem $Runs -Directory | Where-Object { $_.CreationTime -ge $launch.AddSeconds(-2) -and $_.Name -match '^\d{8}_\d{6}$' } | Sort-Object CreationTime | Select-Object -Last 1 } until ($runDir -or (Get-Date) -gt $end)
    if (-not $runDir) { throw 'hook run folder did not appear (hook not loaded?)' }
    $runDir = $runDir.FullName
    Log "game pid $($proc.Id), run $runDir"

    # server finished loading (log lines carry timestamps; the log is from this launch only if newer than $launch)
    $end = (Get-Date).AddSeconds(300); $loaded = $false
    do {
        Start-Sleep 3
        if ($proc.HasExited) { throw 'game exited while loading' }
        $m = Select-String -Path $GameLog -Pattern 'finished loading game' -SimpleMatch -ErrorAction SilentlyContinue | Select-Object -Last 1
        if ($m -and $m.Line -match '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)') { if ([datetime]$Matches[1] -ge $launch.AddSeconds(-5)) { $loaded = $true } }
    } until ($loaded -or (Get-Date) -gt $end)
    if (-not $loaded) { throw 'server did not finish loading within 300 s' }
    Log "server loaded after $([int]((Get-Date) - $launch).TotalSeconds) s"

    # UI up (in-game DOM is ~10-28k nodes). Known intermittent stuck state after auto-load: 543 nodes, game UI never
    # built because App.waitForGameLoad() never resolves. Then: save diagnostics + replayed console, reload the UI page
    # once (re-sends the UI's startup calls to the now-loaded server), and wait again.
    $nodes = 0
    foreach ($attempt in 1, 2) {
        $end = (Get-Date).AddSeconds($(if ($attempt -eq 1) { 90 } else { 120 }))
        do {
            Start-Sleep 3
            if ($proc.HasExited) { $note = 'CRASHED'; throw "game exited (code $($proc.ExitCode)) before the UI came up" }
            $v = Invoke-Eval '(typeof radiant === "object" ? "1" : "0") + "|" + document.getElementsByTagName("*").length'
            if ($v -and $v -match '^(\d)\|(\d+)$') { $nodes = [int]$Matches[2]; if ($Matches[1] -eq '1' -and $nodes -ge $UiNodesReady) { break } }
        } while ((Get-Date) -lt $end)
        if ($nodes -ge $UiNodesReady) { break }
        $diag = Invoke-Eval $UiDiagExpr
        Log "UI STUCK (attempt $attempt, $nodes nodes): $diag"
        $diag | Set-Content (Join-Path $runDir "ui_stuck_diag_$attempt.json") -Encoding utf8
        Invoke-Cdp 'Console.enable' @{} 4 | Out-Null
        $script:CdpEvents | Set-Content (Join-Path $runDir "ui_stuck_console_$attempt.jsonl") -Encoding utf8
        # the one startup reply seen missing so far: stonehearth.job get_all_job_data -> ask again and record the outcome
        Invoke-Eval "window.__shexpJob = 'pending'; radiant.call_obj('stonehearth.job', 'get_all_job_data').done(function(r){ window.__shexpJob = 'done: ' + JSON.stringify(r).length + ' chars, jobs=' + (r && r.job_data && r.job_data.jobs ? Object.keys(r.job_data.jobs).length : 'none'); }).fail(function(e){ window.__shexpJob = 'FAIL: ' + JSON.stringify(e).substring(0, 2000); }); 'sent'" | Out-Null
        Start-Sleep 8
        $jobRes = Invoke-Eval 'window.__shexpJob'
        Log "  get_all_job_data re-request -> $jobRes"
        $jobRes | Set-Content (Join-Path $runDir "ui_stuck_jobdata_$attempt.txt") -Encoding utf8
        if ($attempt -eq 1) { Log 'reloading the UI page once'; Invoke-Cdp 'Page.reload' @{ ignoreCache = $false } | Out-Null; $note = 'UI_RELOADED' }
    }
    if ($nodes -lt $UiNodesReady) {
        # the simulation does not need the UI: keep going so safety/perf data is still collected (row is flagged)
        $note = "UI_STUCK(nodes=$nodes)_CONTINUED"
        Log 'UI still stuck - continuing the benchmark without the game UI'
    } else { Log "UI ready ($nodes DOM nodes)$(if ($note) { ' after ' + $note })" }
    $rel = Invoke-Eval "(function(){ try { var v = window.localStorage.getItem('stonehearth_expanded_loading_release'); window.localStorage.removeItem('stonehearth_expanded_loading_release'); return v || 'none'; } catch (e) { return 'error ' + e; } })()"
    if ($rel -and $rel -ne 'none') { Log "loading screen release: $rel"; $rel | Set-Content (Join-Path $runDir 'loading_release.json') -Encoding utf8 }
    if ($AffinityMask) {
        Get-CimInstance Win32_Process -Filter "ParentProcessId=$($proc.Id)" | ForEach-Object {
            try { (Get-Process -Id $_.ProcessId).ProcessorAffinity = [IntPtr]$AffinityMask } catch { } }
    }

    # unpause
    $sPre = Read-Summary $runDir
    $r = Invoke-Eval "radiant.call('stonehearth:set_player_game_speed', $Speed); 'ok'"
    if ($r -ne 'ok') { $note = 'SPEED_CALL_FAILED'; throw 'could not set the game speed through the UI' }
    Log "speed set to $Speed; settling $SettleSeconds s"
    Start-Sleep $SettleSeconds
    $s0 = Wait-Newer $runDir (Num $sPre 'elapsed_s')
    if ((Num $s0 'game_ticks') -le (Num $sPre 'game_ticks')) { $note = 'NOT_UNPAUSED'; throw 'game ticks did not advance after the speed call' }
    Log "measuring $MeasureSeconds s (from elapsed $(Num $s0 'elapsed_s') s)"
    # the cumulative tables as of the window start (window-only per-function costs = end - start; docs\scaling_study.md)
    foreach ($f in @('lua_funcs_all.tsv', 'lua_stacks_all.tsv', 'summary.txt')) { if (Test-Path (Join-Path $runDir $f)) { Copy-Item (Join-Path $runDir $f) (Join-Path $runDir ($f -replace '\.(tsv|txt)$', '_at_start.$1')) -ErrorAction SilentlyContinue } }
    $end = (Get-Date).AddSeconds($MeasureSeconds)
    while ((Get-Date) -lt $end) { Start-Sleep 5; if ($proc.HasExited) { $note = 'CRASHED'; break } }
    if (-not $proc.HasExited) { $s1 = Wait-Newer $runDir ((Num $s0 'elapsed_s') + $MeasureSeconds - 5) 30 }
    else { $s1 = Read-Summary $runDir }
} catch {
    if (-not $note) { $note = 'ERROR' }
    Log "FAILED: $($_.Exception.Message)"
} finally {
    $asserts = 0; $aiChecks = 0; $scriptErrs = 0
    if (Test-Path $GameLog) {
        $asserts = @(Select-String -Path $GameLog -Pattern 'Assertion Failed' -SimpleMatch -ErrorAction SilentlyContinue).Count
        # Lua AI CHECKs and script errors are not "Assertion Failed" lines: jb8_100 (2026-11-18) had 101 + 31 with asserts 0
        $aiChecks = @(Select-String -Path $GameLog -Pattern 'CHECK failed' -SimpleMatch -ErrorAction SilentlyContinue).Count
        $scriptErrs = @(Select-String -Path $GameLog -Pattern 'Script Error (lua) Begin' -SimpleMatch -ErrorAction SilentlyContinue).Count
        if ($aiChecks -or $scriptErrs) { $note = ("$note script_errors=$scriptErrs ai_checks=$aiChecks").Trim(); Log "WARNING: $scriptErrs script errors, $aiChecks AI CHECK failures in the game log" }
        if ($runDir) { Copy-Item $GameLog (Join-Path $runDir 'stonehearth.log') -ErrorAction SilentlyContinue }
    }
    Close-Game
    Restore-Parked
    if ($settingsBackup -and (Test-Path $settingsBackup)) { Copy-Item $settingsBackup $Settings -Force; Remove-Item $settingsBackup -Force; Log 'user_settings.json restored (run-only mods.* switches removed)' }
    if ($null -ne $prevLoad) { Set-LoadGame $prevLoad | Out-Null }   # after the game exited (it rewrites user_settings.json on exit)
}

Write-Result -RunDir $runDir -From $(if ($s0) { Num $s0 'elapsed_s' } else { -1 }) -Asserts $asserts -Note $note
