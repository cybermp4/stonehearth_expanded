# launcher\test\start_paths_test.ps1 - beta 3 A3: every way the game starts, with A1 (our x64\lua-5.1.5.dll loads the
# hook in-process) and A2 (the launcher starts the exe with a plain CreateProcess; no starter, no injection)
# (coordinator 2026-11-26; docs\distribution_architecture.md sections 4 and 9).
# On a fresh clean copy + the download folder (clean_install_test.ps1 -Steps prepare,download), installed with --cli
# (--no-backup: nothing in Documents). Discord-safe: discord=0 in x64\stonehearth_expanded\features.user.ini (the user's Discord may
# stay open). Defender stays as it is (real-time on, default settings, no exclusions); its detections since the test
# start are listed at the end (read only).
#   a  PLAY (--cli play): the lower-memory copy (Lower memory use: Auto, where it applies) and the stock exe (Off)
#   b  Steam's Play without a launch option: the root Stonehearth.exe as Steam starts it (game root, SteamAppId); the
#      32-bit root relaunches x64; full Expanded expected (the Lua DLL loads the hook)
#   c  the %command% wrapper: the installed launcher started with Steam's command (the root exe): its window PLAYs and
#      closes itself
#   d  Play without Expanded (--cli playstock): the stock files, the stock Lua DLL, no hook
#   e  ACE on and off (user_settings.json mods -> steam_workshop -> stonehearth_ace -> enabled false, put back after)
#   f  Steam's Verify, simulated: the stock Lua DLL put back -> Steam's Play: no hook, pop-up B on the title screen;
#      --cli repair -> our Lua DLL again -> Steam's Play: Expanded
#   g  (only with -GateDelays) the Lua DLL's hash gate with a late hook: Steam's Play with SHEXP_TEST_HOOK_DELAY_MS
#      (the Lua DLL waits that long before it loads the hook). Under the gate's bound (2000 ms) the engine's first hashes
#      wait at the gate and then run through the hook (calls waited, 0 timeouts); over it the gate gives up once and
#      the engine hashes itself until the hook is in (1 timeout); the game starts either way
# Every Expanded start: the hook.log of that start in stonehearth_expanded\logs\<run>\ (features.ini next to the hook in x64\stonehearth_expanded)
# with "stonehearth_expanded loaded", "init complete", no REFUSED, mh_early's mod hash hooks before the first folder hash, the
# hash gate, W^X (no region of ours writable + executable after init); no crash. Each game is closed with WM_CLOSE
# (killed after 60 s, noted). Uninstalled at the end, byte for byte.
# -UiHost 1 / 0 (Modern / Classic) and -Discord on / off go into x64\stonehearth_expanded\features.user.ini, and after each start's idle
# (items a, b, g) the hook.log must show that UI and that Discord state (tools\hardening_ingame_check.ps1 runs the
# matrix). -Discord on: the game's card goes to this PC's Discord (the user's status shows it during those starts).
# The caller claims the game slot (-ExpectSlot = its busy line). Never the dev copy, never a protected folder.
param([string] $Work = 'C:\Dev\shexp_clean', [Parameter(Mandatory)] [string] $ExpectSlot, [int] $InitSeconds = 240,
      [int] $IdleSeconds = 20, [int] $TitleSeconds = 300,
      [string] $Only = '',   # a comma list of items (a-f) to run, e.g. 'f' for a quick rerun; empty = all
      [int] $Repeat = 1,     # item b (Steam's Play) this many times in a row: the hash gate's margins over several starts
      [string] $GateDelays = '',   # item g: a comma list of hook delays in ms, e.g. '1000,3000'; empty = no item g
      [ValidateSet('', '0', '1')] [string] $UiHost = '',   # '' = the package's default (Modern), 1 = Modern, 0 = Classic
      [ValidateSet('off', 'on')] [string] $Discord = 'off')
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
. "$PSScriptRoot\dev_local.ps1"; $Note = SlotNotePath
$Work = [IO.Path]::GetFullPath($Work).TrimEnd('\')
$G = "$Work\Stonehearth"; $D = "$Work\download\StonehearthExpanded"; $Exe = "$D\StonehearthExpanded.exe"; $Inst = "$G\stonehearth_expanded\StonehearthExpanded.exe"
$DevCli = "$Repo\launcher\build\StonehearthExpanded.exe"
$UserIni = "$G\x64\stonehearth_expanded\features.user.ini"
$Run = "$Work\runs\$(Get-Date -Format yyyyMMdd_HHmmss)_paths"; [void][IO.Directory]::CreateDirectory($Run)
$script:fails = 0; $script:items = [ordered]@{}
function Want([string] $item) { -not $Only -or @($Only -split ',' | ForEach-Object { $_.Trim() }) -contains $item }
# (straight to stdout: a caller that drops a function's output, [void](HookChecks ...), must not drop its PASS / FAIL lines)
function Log([string] $m) { $l = "{0:HH:mm:ss}  {1}" -f (Get-Date), $m; [Console]::Out.WriteLine($l); Add-Content -LiteralPath "$Run\result.txt" -Value $l -Encoding utf8 }
function Check([string] $item, [bool] $ok, [string] $what) {
    if ($ok) { Log "PASS  $item  $what" } else { Log "FAIL  $item  $what"; $script:fails++ }
    if (-not $script:items.Contains($item)) { $script:items[$item] = $true }
    if (-not $ok) { $script:items[$item] = $false }
}
function SlotText { (Get-Content -LiteralPath $Note -Raw).Trim([char]0xFEFF).Trim() }
function Sha([string] $f) { (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash.ToLowerInvariant() }
function OurProcs([string[]] $names) { @(Get-Process -Name $names -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)" -like "$G\*" }) }
function GameProc { OurProcs @('Stonehearth', 'Stonehearth_Expanded') }
function Invoke-ShexpCli([string[]] $cliArgs, [int] $sec = 120) {
    # the download folder's launcher, --cli; its own process with a time limit (a start that never reports is closed below).
    # Its output goes to a file that is read once the process ends: a game started by it must never keep the reader
    # waiting (the first A3 run hung on a pipe the game had inherited)
    $script:cliN++; $outFile = "$Run\cli_$($script:cliN)_$($cliArgs[0]).txt"
    $argLine = (@('--cli') + $cliArgs | ForEach-Object { if ($_ -match '[\s"]') { '"' + $_.Replace('"', '\"') + '"' } else { $_ } }) -join ' '
    $proc = Start-Process -FilePath $Exe -ArgumentList $argLine -PassThru -NoNewWindow -RedirectStandardOutput $outFile -RedirectStandardError "$outFile.err"
    $null = $proc.Handle
    if (-not $proc.WaitForExit($sec * 1000)) { return @{ Code = -1; Out = 'TIMEOUT ' + (ReadShared $outFile); Proc = $proc } }
    $proc.WaitForExit()
    return @{ Code = $proc.ExitCode; Out = ((ReadShared $outFile) + (ReadShared "$outFile.err")).Trim(); Proc = $proc }
}
# the run folders with a hook.log made after $since (stonehearth_expanded\logs\<run>\, or <game>\runs\<run>\ if features.ini is missing)
function NewHookLogs([datetime] $since) {
    @(foreach ($root in "$G\stonehearth_expanded\logs", "$G\runs") {
        if (Test-Path -LiteralPath $root) { Get-ChildItem -LiteralPath $root -Directory | Where-Object { $_.CreationTime -ge $since.AddSeconds(-2) -and (Test-Path -LiteralPath "$($_.FullName)\hook.log") } | ForEach-Object { "$($_.FullName)\hook.log" } }
    })
}
function ReadShared([string] $p) { try { $s = New-Object IO.FileStream($p, 'Open', 'Read', 'ReadWrite, Delete'); try { return (New-Object IO.StreamReader($s)).ReadToEnd() } finally { $s.Dispose() } } catch { return '' } }
function CrashesSince([datetime] $since) {
    @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000; StartTime = $since } -ErrorAction SilentlyContinue |
        Where-Object { $_.Message -match '(Stonehearth(_Expanded)?|ShUiHost)\.exe' -and $_.Message -match [regex]::Escape($G) } |
        ForEach-Object { $m = $_.Message; "{0} {1} +{2}" -f [regex]::Match($m, 'Faulting module name: ([^,\r\n]+)').Groups[1].Value, [regex]::Match($m, 'Exception code: (0x[0-9a-fA-F]+)').Groups[1].Value, [regex]::Match($m, 'Fault offset: (0x[0-9a-fA-F]+)').Groups[1].Value })
}
# the hook of a start: its hook.log reaches "init complete"; then the checks of the coordinator's list
function HookChecks([string] $item, [string] $what, [datetime] $since) {
    $deadline = (Get-Date).AddSeconds($InitSeconds); $hookLog = $null; $text = ''
    while ((Get-Date) -lt $deadline) {
        $logs = @(NewHookLogs $since)   # (@(): one path would be a plain string, and [-1] its last letter - A3 run 2)
        if ($logs.Count) { $hookLog = $logs[-1]; $text = ReadShared $hookLog; if ($text -match 'init complete') { Start-Sleep 1; $text = ReadShared $hookLog; break } }   # (+1 s: the gate's line follows "init complete")
        if (-not (GameProc)) { break }
        Start-Sleep 2
    }
    if (-not $hookLog) { Check $item $false "${what}: no hook.log of this start (the hook did not load)"; return $null }
    Copy-Item -LiteralPath $hookLog -Destination "$Run\$($item)_$((Split-Path (Split-Path $hookLog) -Leaf)).log" -Force
    $lines = $text -split "`r?`n"
    $mhLine = $lines | Where-Object { $_ -match 'mh_early: mod hash hooks installed (\d+) ms after process start' } | Select-Object -First 1
    # each kind of mod hash after ITS hook: .smod hashes after "hash .smod", folder hashes after "hash folder mod" (run 3
    # compared a .smod hash with the folder hook: a false FAIL); the margins in ms from the log's timestamps
    $at = { param($re) [array]::FindIndex([string[]]$lines, [Predicate[string]]{ param($l) $l -match $re }) }
    $msOf = { param($i) if ($i -lt 0) { return $null }; $m = [regex]::Match($lines[$i], '^(\d\d):(\d\d):(\d\d)\.(\d{3})'); if (-not $m.Success) { return $null }; ((([int]$m.Groups[1].Value * 60 + [int]$m.Groups[2].Value) * 60 + [int]$m.Groups[3].Value) * 1000) + [int]$m.Groups[4].Value }
    $smodHook = & $at 'hooked ResourceManager: hash \.smod'; $folderHook = & $at 'hooked ResourceManager: hash folder mod'
    $firstSmod = & $at 'mod_hash_cache: (hit|miss)\s+smod '; $firstFolder = & $at 'mod_hash_cache: (hit|miss)\s+folder '
    $orderOk = $smodHook -ge 0 -and $folderHook -ge 0 -and ($firstSmod -lt 0 -or $firstSmod -gt $smodHook) -and ($firstFolder -lt 0 -or $firstFolder -gt $folderHook)
    $margin = { param($a, $b) $x = & $msOf $a; $y = & $msOf $b; if ($x -ne $null -and $y -ne $null) { "$($x - $y) ms" } else { '-' } }
    $refused = @($lines | Where-Object { $_ -cmatch 'REFUSED' })
    $inShExpLogs = $hookLog -like "$G\stonehearth_expanded\logs\*"
    Check $item ($text -match 'stonehearth_expanded loaded into pid') "${what}: the hook loaded ($(Split-Path (Split-Path $hookLog) -Leaf))"
    Check $item ($text -match 'init complete') "${what}: init complete"
    Check $item ($refused.Count -eq 0) "${what}: no REFUSED lines$(if ($refused.Count) { ' (' + (($refused | Select-Object -First 2) -join ' | ') + ')' })"
    Check $item ($mhLine -and $orderOk) "${what}: mh_early's hooks before the first hashes ($(if ($mhLine) { [regex]::Match($mhLine, 'installed \d+ ms').Value } else { 'no mh_early line' }); first .smod hash $(& $margin $firstSmod $smodHook) after its hook, first folder hash $(& $margin $firstFolder $folderHook) after its hook)"
    Check $item $inShExpLogs "${what}: the hook logs to stonehearth_expanded\logs (features.ini next to it)"
    # the Lua DLL's hash gate (our Lua DLL loaded the hook): armed before any engine code, both hooks in at once; how
    # many hashes it held and for how long (the margins)
    Check $item ($text -match 'both registered at once through the Lua DLL''s hash gate') "${what}: the hash hooks went in through the Lua DLL's hash gate"
    foreach ($gl in @($lines | Where-Object { $_ -match 'through the Lua DLL''s hash gate \(|hash gate \(Lua DLL\): ' })) { Log "  ${what}: $($gl -replace '^\S+\s+', '')" }
    # W^X (beta 4, native\hook\codemem.h): after init no region of ours is writable + executable
    $wx = $lines | Where-Object { $_ -match 'W\^X check: \d+ writable \+ executable region' } | Select-Object -First 1
    Check $item ($wx -and $wx -match 'W\^X check: 0 writable \+ executable region') "${what}: W^X - no region of ours writable + executable after init ($(if ($wx) { ($wx -replace '^\S+\s+\[\s*\d+\]\s+', '').Substring(0, [Math]::Min(140, ($wx -replace '^\S+\s+\[\s*\d+\]\s+', '').Length)) } else { 'no W^X line' }))"
    return $hookLog
}
function CloseGames([string] $what) {
    $closed = 'not running'
    foreach ($gp in GameProc) {
        [void]$gp.CloseMainWindow()
        if ($gp.WaitForExit(60000)) { $closed = 'closed' } else { Stop-Process -Id $gp.Id -Force -ErrorAction SilentlyContinue; [void]$gp.WaitForExit(15000); $closed = 'killed after 60 s' }
    }
    foreach ($x in @(GameProc) + @(OurProcs @('ShUiHost'))) { Stop-Process -Id $x.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep 4
    Log "  ${what}: game $closed"
}
function Idle([string] $item, [string] $what) {
    $until = (Get-Date).AddSeconds($IdleSeconds)
    while ((Get-Date) -lt $until) { if (-not (GameProc)) { Check $item $false "${what}: the game ended during the $IdleSeconds s idle"; return }; Start-Sleep 2 }
}
# After a start's idle: the UI it got (-UiHost) and the Discord state (-Discord), from its hook.log
function DiscordRunning { [bool](Get-Process -Name 'Discord', 'DiscordCanary', 'DiscordPTB' -ErrorAction SilentlyContinue) }
function ModeChecks([string] $item, [string] $what, [string] $hookLog) {
    if (-not $hookLog) { return }
    $text = ReadShared $hookLog
    if ($UiHost -eq '1') { Check $item ($text -match 'ui_host: ON \(' -and $text -match 'ui_host: ShUiHost connected after') "${what}: Modern (ShUiHost up)" }
    elseif ($UiHost -eq '0') { Check $item ($text -notmatch 'ui_host: ON \(') "${what}: Classic (the engine's own Chrome 54)" }
    if ($Discord -eq 'on') {
        Check $item ($text -match 'discord presence \([^\r\n]*\): ON') "${what}: Discord presence on"
        if (DiscordRunning) {
            Check $item ($text -match 'discord: connected to the Discord app') "${what}: connected to this PC's Discord"
            Check $item ($text -match 'Discord took both join subscriptions') "${what}: Join subscriptions taken (the pipe-owner check passed Discord's own pipe)"
            Check $item ($text -notmatch 'was not made by this Windows account') "${what}: Discord's pipe is this Windows account's"
        } else { Log "  ${what}: Discord is not running on this PC - the connect / pipe-owner checks need it (not counted)" }
    } else {
        Check $item ($text -notmatch 'discord presence \(') "${what}: Discord off (no Discord code ran)"
    }
}
# Steam's Play: the root exe, as Steam starts it (the game root as working folder, SteamAppId / SteamGameId)
function SteamPlay([int] $hookDelayMs = 0) {   # (item g: the Lua DLL's test-only hook delay; 0 = none)
    $psiSteam = New-Object Diagnostics.ProcessStartInfo "$G\Stonehearth.exe"
    $psiSteam.UseShellExecute = $false; $psiSteam.WorkingDirectory = $G
    foreach ($k in @($psiSteam.EnvironmentVariables.Keys)) { if ($k -like 'SHEXP_*' -or $k -like 'SHEXP_*') { $psiSteam.EnvironmentVariables.Remove($k) } }
    $psiSteam.EnvironmentVariables['SteamAppId'] = '253250'; $psiSteam.EnvironmentVariables['SteamGameId'] = '253250'
    if ($hookDelayMs -gt 0) { $psiSteam.EnvironmentVariables['SHEXP_TEST_HOOK_DELAY_MS'] = "$hookDelayMs" }
    $p = [Diagnostics.Process]::Start($psiSteam); Log "  Steam's Play stand-in: Stonehearth.exe (root) pid $($p.Id)"
    $until = (Get-Date).AddSeconds(30); while ((Get-Date) -lt $until -and -not (GameProc)) { Start-Sleep 1 }
}
# DevTools of the clean copy's game (the hook-less game: the engine's own Chrome 54 on 1338)
function Get-Page {
    foreach ($port in 1338, 1339) {
        $owner = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $owner) { continue }
        $path = (Get-Process -Id $owner.OwningProcess -ErrorAction SilentlyContinue).Path
        if (-not $path -or $path -notlike "$G\*") { continue }
        try { $pg = (Invoke-RestMethod -Uri "http://127.0.0.1:$port/json" -TimeoutSec 3) | Where-Object { $_.type -eq 'page' -and $_.webSocketDebuggerUrl } | Select-Object -First 1; if ($pg) { return $pg } } catch { }
    }
    return $null
}
function JS([string] $expr) {
    $page = Get-Page; if (-not $page) { return $null }
    $ws = New-Object System.Net.WebSockets.ClientWebSocket
    try {
        if (-not $ws.ConnectAsync([Uri]$page.webSocketDebuggerUrl, [Threading.CancellationToken]::None).Wait(5000)) { return $null }
        $bytes = [Text.Encoding]::UTF8.GetBytes((@{ id = 1; method = 'Runtime.evaluate'; params = @{ expression = $expr; returnByValue = $true } } | ConvertTo-Json -Depth 6 -Compress))
        $ws.SendAsync((New-Object ArraySegment[byte] (, $bytes)), 'Text', $true, [Threading.CancellationToken]::None).Wait()
        $buf = New-Object byte[] 1048576; $ms = New-Object IO.MemoryStream; $end = (Get-Date).AddSeconds(10); $pending = $null
        while ((Get-Date) -lt $end) {
            if (-not $pending) { $pending = $ws.ReceiveAsync((New-Object ArraySegment[byte] (, $buf)), [Threading.CancellationToken]::None) }
            if (-not $pending.Wait(500)) { continue }
            $rr = $pending.Result; $pending = $null; $ms.Write($buf, 0, $rr.Count)
            if (-not $rr.EndOfMessage) { continue }
            $text = [Text.Encoding]::UTF8.GetString($ms.ToArray()); $ms = New-Object IO.MemoryStream
            if ($text -match '"id":1[,}]') { $res = ($text | ConvertFrom-Json).result; if ($res -and $res.result) { return $res.result.value }; return $null }
        }
        return $null
    } catch { return $null } finally { $ws.Dispose() }
}
$TitleJS = '(function(){ var t = $("#titlescreen"); return t.length > 0 && t.is(":visible"); })()'
# (the pop-ups show in the game's own #confirmView, as clean_install_test reads them; run 3 looked only for
# #shexpLauncherWarning and missed pop-up B)
$PopupJS = '(function(){ var p = $("#confirmView:visible, #shexpLauncherWarning:visible"); return p.length ? p.text().replace(/\s+/g, " ").trim().substring(0, 300) : ""; })()'

# ---- guards
if ((SlotText) -ne $ExpectSlot) { throw "game_slot.md is not the caller's busy line (it says: $(SlotText))" }
if ((& $DevCli --version 2>&1 | Out-String).Trim() -notmatch ' dev$') { throw 'not a dev launcher build (needed for the path guard)' }
foreach ($p in $Work, $G, $D) {
    Assert-NotProtected @($p)
    $r = & $DevCli --cli check $p 2>&1 | Out-String; if ($LASTEXITCODE -ne 0) { throw "the launcher's guard refuses $p ($($r.Trim()))" }
}
$env:SHEXP_PROTECT = ($DevProtect -join ';')
if (-not (Get-Process steam -ErrorAction SilentlyContinue)) { throw 'Steam is not running (the game needs it; this test does not start the user''s Steam)' }
if (-not (Test-Path -LiteralPath "$G\x64\Stonehearth.exe")) { throw "no clean copy at $G (run clean_install_test -Steps prepare,download first)" }
if (Test-Path -LiteralPath "$G\stonehearth_expanded") { throw "$G is already installed (stonehearth_expanded\ exists): run prepare again" }
if (-not (Test-Path -LiteralPath $Exe)) { throw "no download folder at $D" }
if (GameProc) { throw 'a game from the clean copy is running' }
$t0 = Get-Date
$mpBefore = try { (Get-MpComputerStatus -ErrorAction Stop) } catch { $null }
Log "== start paths (A3): launcher $((& $Exe --version 2>&1 | Out-String).Trim()); tests $(git -C $Repo log --oneline -1); Discord running: $([bool](Get-Process Discord -ErrorAction SilentlyContinue))"
if ($mpBefore) { Log "Defender: real-time protection $($mpBefore.RealTimeProtectionEnabled), behaviour monitor $($mpBefore.BehaviorMonitorEnabled), antivirus $($mpBefore.AntivirusEnabled); exclusions are not touched by this test" }
$stockLuaSha = Sha "$G\x64\lua-5.1.5.dll"; $stockExeSha = Sha "$G\x64\Stonehearth.exe"

try {
    # ---- install
    $res = Invoke-ShexpCli @('install', '--game', $G, '--payload', "$D\payload", '--no-backup') 900
    Log "  --cli install: $(($res.Out -split "`r?`n") | Select-Object -Last 1)"
    if ($res.Code -ne 0) { throw "--cli install failed ($($res.Code))" }
    $ourLuaSha = Sha "$G\x64\lua-5.1.5.dll"
    # item 5 (and A1's note): features.ini next to the hook; Discord off for the whole test (the user's Discord may run)
    Check '5' ((Test-Path -LiteralPath "$G\x64\stonehearth_expanded\stonehearth_expanded.dll") -and (Test-Path -LiteralPath "$G\x64\stonehearth_expanded\features.ini")) 'x64\stonehearth_expanded holds stonehearth_expanded.dll and features.ini next to it'
    Check '5' ($ourLuaSha -ne $stockLuaSha) "x64\lua-5.1.5.dll is ours after the install ($($ourLuaSha.Substring(0, 12)), stock $($stockLuaSha.Substring(0, 12)))"
    $userText = if ($Discord -eq 'on') { "# start_paths_test.ps1 -Discord on: the game's card goes to this PC's Discord`r`ndiscord=1`r`n" }
                else { "# start_paths_test.ps1: the user's Discord may run: the game's status stays off`r`ndiscord=0`r`n" }
    if ($UiHost) { $userText += "ui_host=$UiHost`r`n" }
    [IO.File]::WriteAllText($UserIni, $userText)
    Log "  features.user.ini: discord=$(if ($Discord -eq 'on') { 1 } else { 0 })$(if ($UiHost) { ", ui_host=$UiHost" }) ($(if ($UiHost -eq '0') { 'Classic' } elseif ($UiHost -eq '1') { 'Modern' } else { 'the package default UI' }))"
    $status = (Invoke-ShexpCli @('status', '--game', $G)).Out
    $aceLine = ($status -split "`r?`n" | Where-Object { $_ -match '^ace: ' } | Select-Object -First 1)
    $copyLine = ($status -split "`r?`n" | Where-Object { $_ -match '^exe copy: ' } | Select-Object -First 1)
    Log "  status: $aceLine | $copyLine"

    # ---- a: PLAY, the lower-memory copy (Auto) and the stock exe (Off)
    if (Want 'a') {
    foreach ($heap in 'auto', 'off') {
        [void](Invoke-ShexpCli @('set', 'segment_heap', $heap, '--game', $G))
        $what = "a PLAY (Lower memory use $heap)"; $since = Get-Date
        $res = Invoke-ShexpCli @('play', '--game', $G) $InitSeconds
        $startLine = ((ReadShared "$G\stonehearth_expanded\launcher.log") -split "`r?`n" | Where-Object { $_ -match 'start: Stonehearth(_Expanded)?\.exe \(' } | Select-Object -Last 1)
        $readyLine = ($res.Out -split "`r?`n" | Where-Object { $_ -match '^Ready: ' } | Select-Object -Last 1)
        Check 'a' ($res.Code -eq 0 -and $readyLine) "${what}: Ready (the hook reported the menu) - $readyLine"
        $wantCopy = $heap -eq 'auto' -and $copyLine -match 'PLAY starts the copy'
        Check 'a' ($startLine -match $(if ($wantCopy) { 'Stonehearth_Expanded\.exe \(the lower-memory copy\), with the hook' } else { 'Stonehearth\.exe \(the original\), with the hook' })) "${what}: $($startLine -replace '^.*start: ', 'start: ')"
        $planLine = ((ReadShared "$G\stonehearth_expanded\launcher.log") -split "`r?`n" | Where-Object { $_ -match 'start: x64\\Stonehearth(_Expanded)?\.exe started \(pid \d+[^)]*\); our Lua DLL loads the hook' } | Select-Object -Last 1)
        Check 'a' ([bool]$planLine) "${what}: plain CreateProcess, nothing injected ($($planLine -replace '^.*start: ', ''))"
        Check 'a' ($planLine -match 'no handles inherited') "${what}: the game inherits no handle of the launcher (CreateProcessW, bInheritHandles FALSE)"
        $hl = @(HookChecks 'a' $what $since)[-1]
        Idle 'a' $what
        ModeChecks 'a' $what $hl
        CloseGames $what
    }
    [void](Invoke-ShexpCli @('set', 'segment_heap', 'auto', '--game', $G))
    }   # (-Only)

    # ---- e: ACE on (the PLAY starts above when ACE is on) and off
    if (Want 'e') {
    $us = "$G\user_settings.json"; $usKeep = if (Test-Path -LiteralPath $us) { [IO.File]::ReadAllBytes($us) } else { $null }
    if ($aceLine -match '^ace: on') {
        Check 'e' (Test-Path -LiteralPath "$G\mods\stonehearth_expanded_ace\manifest.json") "ACE on: the ACE fixes mod is in mods\ ($aceLine)"
        $usObj = if ($usKeep) { [Text.Encoding]::UTF8.GetString($usKeep) | ConvertFrom-Json } else { New-Object psobject }
        if (-not $usObj.PSObject.Properties['mods']) { $usObj | Add-Member -NotePropertyName mods -NotePropertyValue (New-Object psobject) }
        foreach ($src in 'steam_workshop', 'local') {
            if (-not $usObj.mods.PSObject.Properties[$src]) { $usObj.mods | Add-Member -NotePropertyName $src -NotePropertyValue (New-Object psobject) }
            $usObj.mods.$src | Add-Member -NotePropertyName stonehearth_ace -NotePropertyValue ([pscustomobject]@{ enabled = $false }) -Force
        }
        [IO.File]::WriteAllText($us, ($usObj | ConvertTo-Json -Depth 30), (New-Object Text.UTF8Encoding($false)))
        try {
            $what = 'e PLAY with ACE switched off'; $since = Get-Date
            $res = Invoke-ShexpCli @('play', '--game', $G) $InitSeconds
            $aceOff = ((Invoke-ShexpCli @('status', '--game', $G)).Out -split "`r?`n" | Where-Object { $_ -match '^ace: ' } | Select-Object -First 1)
            Log "  ${what}: $(($res.Out -split "`r?`n") | Select-Object -Last 1) | $aceOff"
            Check 'e' ($aceOff -match 'switched off') "${what}: the launcher sees ACE off ($aceOff)"
            Check 'e' (-not (Test-Path -LiteralPath "$G\mods\stonehearth_expanded_ace")) "${what}: the ACE fixes mod left out of mods\"
            [void](HookChecks 'e' $what $since)
            Idle 'e' $what
            CloseGames $what
        } finally { if ($usKeep) { [IO.File]::WriteAllBytes($us, $usKeep) } else { Remove-Item -LiteralPath $us -ErrorAction SilentlyContinue } }
        $what = 'e PLAY with ACE on again'; $since = Get-Date
        $res = Invoke-ShexpCli @('play', '--game', $G) $InitSeconds
        Check 'e' ($res.Code -eq 0 -and (Test-Path -LiteralPath "$G\mods\stonehearth_expanded_ace\manifest.json")) "${what}: Ready, the ACE fixes mod back in mods\"
        [void](HookChecks 'e' $what $since)
        CloseGames $what
    } else { Check 'e' $false "ACE is not on here ($aceLine): ACE on / off not testable on this PC" }
    }   # (-Only)

    # ---- b: Steam's Play, no launch option: full Expanded
    if (Want 'b') {
    for ($bRun = 1; $bRun -le [Math]::Max(1, $Repeat); $bRun++) {
    $what = "b Steam's Play (no launch option)$(if ($Repeat -gt 1) { " $bRun/$Repeat" })"; $since = Get-Date
    SteamPlay
    Check 'b' ([bool](GameProc)) "${what}: the game runs"
    $hl = @(HookChecks 'b' $what $since)[-1]
    Idle 'b' $what
    ModeChecks 'b' $what $hl
    CloseGames $what
    }
    }   # (-Only)

    # ---- g: the hash gate with a late hook (test-only delay in the Lua DLL's loader thread)
    if ($GateDelays -and (Want 'g')) {
    foreach ($delay in @($GateDelays -split ',' | ForEach-Object { [int]$_.Trim() } | Where-Object { $_ -gt 0 })) {
        $what = "g Steam's Play, the hook $delay ms late"; $since = Get-Date
        SteamPlay $delay
        Check 'g' ([bool](GameProc)) "${what}: the game runs"
        $hookLog = @(HookChecks 'g' $what $since)[-1]
        $gate = if ($hookLog) { [regex]::Match((ReadShared $hookLog), 'hash gate \(Lua DLL\): (\d+) hash calls so far; first ([-\d.]+) ms after the gate was armed, gate opened at ([-\d.]+) ms; (\d+) call\(s\) waited, longest ([\d.]+) ms; (\d+) timeout') }
        if (-not $gate -or -not $gate.Success) { Check 'g' $false "${what}: no hash gate stats line in hook.log" }
        elseif ($delay -lt 2000) { Check 'g' ([int]$gate.Groups[4].Value -ge 1 -and [int]$gate.Groups[6].Value -eq 0) "${what}: the engine's hashes waited at the gate, then ran through the hook ($($gate.Groups[4].Value) waited, longest $($gate.Groups[5].Value) ms, $($gate.Groups[6].Value) timeouts)" }
        else { Check 'g' ([int]$gate.Groups[6].Value -eq 1) "${what}: the gate gave up once at its bound and the game went on ($($gate.Groups[6].Value) timeout, longest wait $($gate.Groups[5].Value) ms)" }
        Idle 'g' $what
        ModeChecks 'g' $what $hookLog
        CloseGames $what
    }
    }

    # ---- c: the %command% wrapper: the installed launcher with Steam's command; its window PLAYs and closes itself
    if (Want 'c') {
    $what = 'c the %command% wrapper'; $since = Get-Date; $llFrom = (ReadShared "$G\stonehearth_expanded\launcher.log").Length
    $psiWrap = New-Object Diagnostics.ProcessStartInfo $Inst
    $psiWrap.UseShellExecute = $false; $psiWrap.WorkingDirectory = $G   # (Steam starts it in the game folder)
    foreach ($k in @($psiWrap.EnvironmentVariables.Keys)) { if ($k -like 'SHEXP_*' -and $k -ne 'SHEXP_PROTECT') { $psiWrap.EnvironmentVariables.Remove($k) } }
    $psiWrap.EnvironmentVariables['SteamAppId'] = '253250'; $psiWrap.EnvironmentVariables['SteamGameId'] = '253250'
    $psiWrap.Arguments = '"' + "$G\Stonehearth.exe" + '"'
    $wrap = [Diagnostics.Process]::Start($psiWrap); $null = $wrap.Handle
    $wrapClosed = $wrap.WaitForExit($InitSeconds * 1000)
    $llNew = (ReadShared "$G\stonehearth_expanded\launcher.log"); $llNew = if ($llNew.Length -gt $llFrom) { $llNew.Substring($llFrom) } else { '' }
    $wrapReady = ($llNew -split "`r?`n" | Where-Object { $_ -match 'start: Ready ' } | Select-Object -Last 1)
    Check 'c' ($wrapClosed -and $wrapReady) "${what}: the window started the game, reached Ready and closed itself ($wrapReady)"
    Check 'c' ($llNew -match 'our Lua DLL loads the hook') "${what}: plain CreateProcess, nothing injected"
    if (-not $wrapClosed) { Stop-Process -Id $wrap.Id -Force -ErrorAction SilentlyContinue }
    [void](HookChecks 'c' $what $since)
    CloseGames $what
    }   # (-Only)

    # ---- d: Play without Expanded: stock files, the stock Lua DLL, no hook
    if (Want 'd') {
    $what = 'd Play without Expanded'; $since = Get-Date
    $res = Invoke-ShexpCli @('playstock', '--game', $G) 120
    Check 'd' ($res.Code -eq 0) "${what}: started ($(($res.Out -split "`r?`n") | Select-Object -Last 1))"
    Check 'd' ((Sha "$G\x64\lua-5.1.5.dll") -eq $stockLuaSha -and (Sha "$G\x64\Stonehearth.exe") -eq $stockExeSha) "${what}: the stock Lua DLL and the stock exe"
    Start-Sleep 45
    Check 'd' ([bool](GameProc)) "${what}: the game runs (45 s)"
    Check 'd' ((NewHookLogs $since).Count -eq 0) "${what}: no hook (no hook.log of this start)"
    CloseGames $what
    $res = Invoke-ShexpCli @('expanded', '--game', $G) 300
    Check 'd' ($res.Code -eq 0 -and (Sha "$G\x64\lua-5.1.5.dll") -eq $ourLuaSha) 'back to Expanded: our Lua DLL again'
    }   # (-Only)

    # ---- f: Steam's Verify, simulated: the stock Lua DLL back -> no hook, pop-up B; Repair -> Expanded
    if (Want 'f') {
    $what = "f after a Verify (stock Lua DLL), Steam's Play"; $since = Get-Date
    [void](Invoke-ShexpCli @('stock', '--game', $G) 300); $stockLuaCopy = "$Run\lua-5.1.5.stock.dll"; Copy-Item -LiteralPath "$G\x64\lua-5.1.5.dll" -Destination $stockLuaCopy -Force
    [void](Invoke-ShexpCli @('expanded', '--game', $G) 300)
    Copy-Item -LiteralPath $stockLuaCopy -Destination "$G\x64\lua-5.1.5.dll" -Force   # what Steam's Verify does to it
    Check 'f' ((Sha "$G\x64\lua-5.1.5.dll") -eq $stockLuaSha) "${what}: x64\lua-5.1.5.dll is the stock one again (the other Expanded files stay)"
    SteamPlay
    $titleAt = $null; $until = (Get-Date).AddSeconds($TitleSeconds)
    while ((Get-Date) -lt $until) { if (-not (GameProc)) { break }; if ((JS $TitleJS) -eq $true) { $titleAt = Get-Date; break }; Start-Sleep 2 }
    Check 'f' ([bool]$titleAt) "${what}: the title screen ($(if ($titleAt) { [int]($titleAt - $since).TotalSeconds } else { '-' }) s)"
    $popup = ''; $until = (Get-Date).AddSeconds(40)
    while ($titleAt -and (Get-Date) -lt $until) { $popup = [string](JS $PopupJS); if ($popup) { break }; Start-Sleep 2 }
    Check 'f' ($popup -match 'is not running') "${what}: pop-up B ('$($popup.Substring(0, [Math]::Min(140, $popup.Length)))')"
    Check 'f' ((NewHookLogs $since).Count -eq 0) "${what}: no hook (no hook.log of this start)"
    CloseGames $what
    $res = Invoke-ShexpCli @('repair', '--game', $G) 900
    Check 'f' ($res.Code -eq 0 -and (Sha "$G\x64\lua-5.1.5.dll") -eq $ourLuaSha) "Repair puts our Lua DLL back ($(($res.Out -split "`r?`n") | Select-Object -Last 1))"
    $what = "f after Repair, Steam's Play"; $since = Get-Date
    SteamPlay
    [void](HookChecks 'f' $what $since)
    CloseGames $what
    }   # (-Only)
} catch { Check 'run' $false "script error: $($_.Exception.Message)" }
finally {
    if (GameProc) { CloseGames 'cleanup' }
    $res = Invoke-ShexpCli @('uninstall', '--game', $G) 900
    Log "  --cli uninstall: $(($res.Out -split "`r?`n") | Where-Object { $_ -match 'leftovers' } | Select-Object -First 1)"
    Check 'run' ($res.Code -eq 0 -and -not (Test-Path -LiteralPath "$G\stonehearth_expanded")) 'uninstalled (stonehearth_expanded\ gone)'
    $crashes = @(CrashesSince $t0)
    Check 'run' ($crashes.Count -eq 0) "no crash of the game or ShUiHost from this folder$(if ($crashes.Count) { ': ' + ($crashes -join '; ') })"
    # item 4: Defender (read only): its detections since the test start
    try {
        $det = @(Get-MpThreatDetection -ErrorAction Stop | Where-Object { $_.InitialDetectionTime -ge $t0.AddMinutes(-1) })
        foreach ($x in $det) { $tn = try { (Get-MpThreat -ThreatID $x.ThreatID -ErrorAction Stop).ThreatName } catch { "id $($x.ThreatID)" }; Log "  Defender: $($x.InitialDetectionTime) $tn $($x.Resources -join '; ')" }
        Check '4' ($det.Count -eq 0) "Defender: no detection since the test start ($($det.Count))"
    } catch { Check '4' $false "Defender: Get-MpThreatDetection failed ($($_.Exception.Message))" }
    $mpAfter = try { (Get-MpComputerStatus -ErrorAction Stop) } catch { $null }
    if ($mpAfter) { Log "Defender after: real-time protection $($mpAfter.RealTimeProtectionEnabled), behaviour monitor $($mpAfter.BehaviorMonitorEnabled)" }
    Log "== per item: $(($script:items.GetEnumerator() | ForEach-Object { "$($_.Key) $(if ($_.Value) { 'PASS' } else { 'FAIL' })" }) -join ', ')"
    Log "$script:fails failed check(s); log folder $Run"
}
exit $script:fails
