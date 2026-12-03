# launcher\test\game_test.ps1 - Phase C game tests of the Stonehearth Expanded launcher (docs\launcher_design.md
# section 14) on a test game folder (-Game). Safety first:
#  - every path this script writes to (-Game, -Out) is first checked with the launcher's own guard
#    (StonehearthExpanded.exe --cli check <path>: real path, network, file identity; fails closed); a refusal stops it;
#  - only a dev build of the launcher is used (--version must say "dev"); any GUARD exit (3) of the launcher stops it;
#  - only processes running from -Game are ever closed; only files this script created are deleted;
#  - the folder's mode (expanded / stock) and user_settings.json are restored at the end.
# Game slot: runs only when game_slot.md says EXACTLY -ExpectSlot (the coordinator's line), claims it, and on every
# exit path writes -ReleaseLine. Never claims a plain "free ..." note. -WindowOnly needs no slot (no game starts).
# The launcher must already be installed in -Game (StonehearthExpanded.exe --cli install --game <Game> --payload <p>).
#   -Modes (comma list) play        Play through the launcher: stages to "Ready", hook loaded, this run's hook.log
#                                   (player paths, status channel, early install, /version + /ready), no pop-up
#                       killswitch  x64\stonehearth_expanded\DISABLE: the launcher reports it; pop-up B shows in game
#                       exitearly   the game is killed while starting: the launcher reports it
#                       playstock   Play stock: every managed file stock, the game runs from -Game without the hook
#                       popupB      Expanded files, game started without the hook (as Steam's Play would): pop-up B
#                       popupA      stock files + launcher_check.js as a local mod, no hook (a Workshop-only player): pop-up A
#                       noace       (coordinator 2026-11-23, user yes) ACE and every installed mod that needs it switched
#                                   off in user_settings.json (our ACE fixes mod NOT: the launcher must take it out itself);
#                                   the window's ACE line; PLAY on Modern and on Classic: the ACE fixes mod out of mods\,
#                                   the title screen without ACE, our corner; then a new world through the game's own New
#                                   Game screens, -WorldMinutes at 4x: no script error of ours, the hook's lines, the stock
#                                   twins of the ACE fixes (drop_all_once, level_cap_on_big_xp, food_quality_first) applied
# Not covered here: a save loaded without the title screen (GAME_READY), the 15-min S3 run, Steam's launch option (S2).
# Output: <Out>\result.txt + screenshots. Exit code = number of failed checks.
param([Parameter(Mandatory)] [string] $Game,
      [string[]] $Modes = @('play', 'killswitch', 'exitearly', 'playstock', 'popupB', 'popupA'),
      [string] $ExpectSlot = 'free for launcher tests',
      [string] $ReleaseLine = '',
      [switch] $WindowOnly, [string] $Page = '',
      [int] $TitleSeconds = 300,
      [int] $WorldMinutes = 12,        # noace: how long the new world runs at 4x
      [string] $Out = '')
$ErrorActionPreference = 'Continue'   # native stderr must not abort the test (PowerShell 5.1)
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$Bin = "$Repo\launcher\build"
$Cli = "$Bin\StonehearthExpanded.exe"
. "$PSScriptRoot\dev_local.ps1"; $Note = SlotNotePath   # launcher\dev_local.ini slot_note= (or SHEXP_SLOT_NOTE)
$Modes = @($Modes | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
function Norm([string] $p) { $f = [IO.Path]::GetFullPath($p).TrimEnd('\'); if ($f.EndsWith(':')) { $f += '\' }; $f }   # "X:\" stays a root
$Game = Norm $Game
if (-not $Out) { $Out = "$env:TEMP\shexp_game_test_$(Get-Date -Format yyyyMMdd_HHmmss)" }
$Out = Norm $Out

# ---- safety gates, before anything is written
$ver = (& $Cli --version 2>&1 | Out-String).Trim()
if ($ver -notmatch ' dev$') { throw "not a dev build of the launcher ('$ver'): the tests never use a release build" }
# every path this script writes is checked by the launcher's own guard first (real path, network, identity; fails closed)
function GatePath([string] $p) {
    $r = & $Cli --cli check $p 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { throw "the launcher's guard refuses $p ($($r.Trim())): stopping before any write" }
}
foreach ($p in $Game, $Out, "$Out\result.txt", "$Game\user_settings.json", "$Game\x64\stonehearth_expanded\DISABLE", "$Game\mods\shexp_check_test\ui\launcher_check.js") { GatePath $p }
if (-not $WindowOnly -and $Modes.Count -eq 0) { throw 'no modes given: nothing would be tested (FAIL)' }
[void][IO.Directory]::CreateDirectory($Out)
$t0 = Get-Date; $script:fails = 0
# to the host, never to the output stream (functions below return values; a logged line must not become one)
function Log([string] $m) { $l = '{0,5:0}s {1}' -f ((Get-Date) - $t0).TotalSeconds, $m; Write-Host $l; Add-Content -LiteralPath "$Out\result.txt" -Value $l -Encoding utf8 }
function Check([bool] $ok, [string] $what) { if ($ok) { Log "PASS  $what" } else { Log "FAIL  $what"; $script:fails++ } }
# the launcher CLI; a GUARD refusal (exit 3) stops the whole test
function Invoke-Launcher([string[]] $a) {
    $o = & $Cli --cli @a 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
    $o | ForEach-Object { Log "launcher: $_" }
    if ($code -eq 3) { throw "the launcher refused with GUARD (exit 3): stopping" }
    $script:lastExit = $code
    return ($o -join "`n")
}
function GameProcs { @(Get-Process Stonehearth, Stonehearth_Expanded -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($Game + '\', [StringComparison]::OrdinalIgnoreCase) }) }
function MainGame { GameProcs | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1 }
Add-Type -AssemblyName System.Drawing
Add-Type -Namespace W -Name U -MemberDefinition '[DllImport("user32.dll")] public static extern bool GetWindowRect(System.IntPtr h, out RECT r); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h); public struct RECT { public int L, T, R, B; }'
function Shot($proc, [string] $name) {
    if (-not $proc) { Log "no window for $name"; return }
    [void][W.U]::SetForegroundWindow($proc.MainWindowHandle); Start-Sleep -Milliseconds 400
    $r = New-Object W.U+RECT; [void][W.U]::GetWindowRect($proc.MainWindowHandle, [ref]$r)
    $bmp = New-Object Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T)
    $gr = [Drawing.Graphics]::FromImage($bmp); $gr.CopyFromScreen($r.L, $r.T, 0, 0, $bmp.Size); $gr.Dispose()
    GatePath "$Out\$name.png"
    $bmp.Save("$Out\$name.png", [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    Log "screenshot $Out\$name.png"
}
function CloseGame {
    $m = MainGame
    if ($m) { [void]$m.CloseMainWindow(); if (-not $m.WaitForExit(20000)) { Stop-Process -Id $m.Id -Force -ErrorAction SilentlyContinue } }
    Start-Sleep 2
    GameProcs | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Get-Process ShUiHost -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($Game + '\', [StringComparison]::OrdinalIgnoreCase) } | Stop-Process -Force -ErrorAction SilentlyContinue
}
# DevTools of the in-game UI (1338; the standalone ShUiHost 1339) - only if the listening process is the game we started
# (Stonehearth.exe or its ShUiHost.exe, both under -Game)
function Get-Page {
    foreach ($p in 1338, 1339) {
        $owner = Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $owner) { continue }
        $path = (Get-Process -Id $owner.OwningProcess -ErrorAction SilentlyContinue).Path
        if (-not $path -or -not $path.StartsWith($Game + '\', [StringComparison]::OrdinalIgnoreCase)) { Log "DevTools on $p belongs to $path, not to this game"; continue }
        try { $pg = (Invoke-RestMethod -Uri "http://127.0.0.1:$p/json" -TimeoutSec 3) | Where-Object { $_.type -eq 'page' -and $_.webSocketDebuggerUrl } | Select-Object -First 1; if ($pg) { return $pg } } catch { }
    }
    return $null
}
function Invoke-Eval([string] $expr) {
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
            $r = $pending.Result; $pending = $null; $ms.Write($buf, 0, $r.Count)
            if (-not $r.EndOfMessage) { continue }
            $text = [Text.Encoding]::UTF8.GetString($ms.ToArray()); $ms = New-Object IO.MemoryStream
            if ($text -match '"id":1[,}]') { $res = ($text | ConvertFrom-Json).result; if ($res -and $res.result) { return $res.result.value }; return $null }
        }
        return $null
    } catch { return $null }
    finally { try { $ws.CloseAsync('NormalClosure', 'done', [Threading.CancellationToken]::None).Wait(1000) | Out-Null } catch { }; $ws.Dispose() }
}
# SINGLE-quoted: in a double-quoted PowerShell string $( ... ) is a subexpression, so $('#x') never reached the page
# (the first dev-copy run, 17:02: every check came back empty)
$TitleExpr = '(function(){ var t = $("#titlescreen"); return t.length > 0 && t.is(":visible"); })()'
$PopupExpr = '(function(){ var t = $("#confirmView .title"); if (t.length) return t.first().text(); var b = $("#shexpLauncherWarning"); return b.length ? b.text() : ""; })()'
$PingExpr = '(function(){ return typeof $ === "function" && !!window.App; })()'   # the page answers and has jQuery + App
function WaitTitle {   # the title screen is up (through this game's DevTools), or the game exited / timed out
    $end = (Get-Date).AddSeconds($TitleSeconds)
    while ((Get-Date) -lt $end) {
        if (-not (GameProcs)) { Log 'the game exited'; return $false }
        if ((Invoke-Eval $TitleExpr) -eq $true) { Log 'title screen up'; return $true }
        Start-Sleep 3
    }
    Log "no title screen within $TitleSeconds s"; return $false
}
# the pop-up title, '' when there is none; $null when this game's DevTools cannot be reached (never counts as "no pop-up")
function PopupText([int] $wait = 15) {
    if (-not (Get-Page)) { return $null }
    $end = (Get-Date).AddSeconds($wait)
    while ((Get-Date) -lt $end) {
        $t = Invoke-Eval $PopupExpr
        if ($t -eq $null) { return $null }                  # the evaluation failed: never "no pop-up"
        if ($t) { return [string]$t }
        Start-Sleep 1
    }
    return ''
}
# the game without the hook (beta 3 A2: no starter): the launcher's start check (the folder guard first: exit 3 stops the
# test), then x64\Stonehearth.exe as Steam starts it, with the hook's kill switch SHEXP_NO_HOOK=1
function StartNoHook {
    $exe = (Get-FileHash -Algorithm SHA256 "$Game\x64\Stonehearth.exe").Hash
    & "$Bin\StonehearthExpanded.exe" --cli start-check $Game $exe 2>&1 | ForEach-Object { Log "start check: $_" }
    if ($LASTEXITCODE -eq 3) { throw 'the start check refused the folder (exit 3): stopping' }
    if ($LASTEXITCODE -ne 0) { throw "the start check refused the start (exit $LASTEXITCODE)" }
    $psiNoHook = New-Object Diagnostics.ProcessStartInfo "$Game\x64\Stonehearth.exe"
    $psiNoHook.UseShellExecute = $false; $psiNoHook.WorkingDirectory = $Game
    foreach ($k in 'SHEXP_NO_HOOK', 'SteamAppId', 'SteamGameId') { $psiNoHook.EnvironmentVariables[$k] = $(if ($k -eq 'SHEXP_NO_HOOK') { '1' } else { '253250' }) }
    $started = [Diagnostics.Process]::Start($psiNoHook); Log "started without the hook: pid $($started.Id)"
}
# this run's hook.log: newer than the mode start and naming the game's pid
function RunHookLog([datetime] $since, [int] $gamePid) {
    foreach ($d in @(Get-ChildItem "$Game\stonehearth_expanded\logs" -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
        $f = "$($d.FullName)\hook.log"
        if ((Test-Path $f) -and (Get-Item $f).LastWriteTime -ge $since -and (Select-String -Path $f -Pattern "stonehearth_expanded loaded into pid $gamePid\b" -Quiet)) { return $f }
    }
    return $null
}
$settings = "$Game\user_settings.json"
function ResetWarningSetting {   # a saved "Don't show again" would hide the pop-up under test (restored at the end)
    if (-not (Test-Path -LiteralPath $settings)) { return }
    # not parsed (the game's file has keys differing only in case, which ConvertFrom-Json refuses): the key is renamed
    # at the byte level (Latin-1: 1 byte = 1 char), every other byte stays; the whole file is restored at the end
    $l1 = [Text.Encoding]::GetEncoding(28591)
    $raw = $l1.GetString([IO.File]::ReadAllBytes($settings))
    $new = ([regex]'"stonehearth_expanded_launcher_warning"(\s*:)').Replace($raw, '"shexp_test_launcher_warning_reset"$1')
    if ($new -ne $raw) { [IO.File]::WriteAllBytes($settings, $l1.GetBytes($new)); Log 'stonehearth_expanded_launcher_warning renamed in the copy''s user_settings.json for this test' }
}

# ---- noace helpers
# ACE and every installed mod that needs it (manifest "dependencies", recursively) switched off in user_settings.json; our
# own ACE fixes mod is left alone (the launcher has to take it out of mods\ itself). Installed = mods\ (local) or a Workshop
# item folder in a Steam library (read only). The file is restored at the end (the backup above; devcopy has its own).
function NoAceSettings {
    Add-Type -AssemblyName System.Web.Extensions, System.IO.Compression.FileSystem
    $js = New-Object Web.Script.Serialization.JavaScriptSerializer; $js.MaxJsonLength = [int]::MaxValue
    $parse = { param([string] $t) try { $js.DeserializeObject($t) } catch { $js.DeserializeObject(([regex]',(\s*[\]}])').Replace($t, '$1')) } }
    $manifest = { param([string] $p, [string] $n)
        try {
            if (Test-Path -LiteralPath "$p\$n\manifest.json") { return (& $parse ([IO.File]::ReadAllText("$p\$n\manifest.json"))) }
            if (Test-Path -LiteralPath "$p\$n.smod") { $z = [IO.Compression.ZipFile]::OpenRead("$p\$n.smod")
                try { $e = $z.GetEntry("$n/manifest.json"); if ($e) { $s = New-Object IO.StreamReader($e.Open()); $t = $s.ReadToEnd(); $s.Close(); return (& $parse $t) } } finally { $z.Dispose() } }
        } catch { }
        return $null }
    $deps = { param($m) if (-not $m -or -not $m.ContainsKey('dependencies')) { return @() }; $d = $m['dependencies']; if ($d -is [System.Collections.IDictionary]) { @($d.Keys) } else { @($d | ForEach-Object { [string]$_ }) } }
    $mods = @{}
    $add = { param([string] $dir, [string] $section, [string] $where) foreach ($e in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
        $n = if ($e.PSIsContainer) { $e.Name } elseif ($e.Extension -eq '.smod') { $e.BaseName } else { $null }
        if ($n -and -not $mods.ContainsKey($n)) { $m = & $manifest $dir $n; if ($m) { $mods[$n] = @{ section = $section; where = $where; deps = (& $deps $m) } } } } }
    & $add "$Game\mods" 'local' 'mods'
    $libs = @(); $i = $Game.IndexOf('\steamapps\', [StringComparison]::OrdinalIgnoreCase); if ($i -gt 0) { $libs += $Game.Substring(0, $i) }
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if ($steam -and (Test-Path -LiteralPath "$steam\steamapps\libraryfolders.vdf")) { foreach ($mm in [regex]::Matches([IO.File]::ReadAllText("$steam\steamapps\libraryfolders.vdf"), '"path"\s+"([^"]+)"')) { $libs += $mm.Groups[1].Value.Replace('\\', '\') } }
    foreach ($lib in ($libs | Select-Object -Unique)) { $ws = "$lib\steamapps\workshop\content\253250"; foreach ($it in @(Get-ChildItem -LiteralPath $ws -Directory -ErrorAction SilentlyContinue)) { & $add $it.FullName 'steam_workshop' "Workshop $($it.Name)" } }
    $off = New-Object Collections.Generic.HashSet[string]; [void]$off.Add('stonehearth_ace')
    do { $grew = $false; foreach ($n in @($mods.Keys)) { if (-not $off.Contains($n) -and @($mods[$n].deps | Where-Object { $off.Contains($_) }).Count) { [void]$off.Add($n); $grew = $true } } } while ($grew)
    [void]$off.Remove('stonehearth_expanded_ace')
    # the write in C#: dictionaries built in PowerShell are wrapped objects the serializer cannot write (the first no-ACE run:
    # "a circular reference ... PSParameterizedProperty")
    if (-not ('ShexpNoAce' -as [type])) {
        Add-Type -ReferencedAssemblies System.Web.Extensions -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO; using System.Text; using System.Text.RegularExpressions; using System.Web.Script.Serialization;
public static class ShexpNoAce {
    static object Parse(JavaScriptSerializer js, string t) { try { return js.DeserializeObject(t); } catch { return js.DeserializeObject(Regex.Replace(t, @",(\s*[\]}])", "$1")); } }
    static Dictionary<string, object> Sub(Dictionary<string, object> d, string k) {
        object o; Dictionary<string, object> s;
        if (!d.TryGetValue(k, out o) || (s = o as Dictionary<string, object>) == null) { s = new Dictionary<string, object>(); d[k] = s; }
        return s;
    }
    // mods -> <section> -> <name> -> enabled = false for each "section/name"; every other value stays
    public static void SwitchOff(string path, string[] sectionAndName) {
        var js = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
        var j = (File.Exists(path) ? Parse(js, File.ReadAllText(path)) : null) as Dictionary<string, object> ?? new Dictionary<string, object>();
        var mods = Sub(j, "mods");
        foreach (var sn in sectionAndName) { int k = sn.IndexOf('/'); Sub(Sub(mods, sn.Substring(0, k)), sn.Substring(k + 1))["enabled"] = false; }
        File.WriteAllText(path, js.Serialize(j), new UTF8Encoding(false));
    }
}
'@
    }
    $pairs = [string[]]@($off | ForEach-Object { $(if ($mods.ContainsKey($_)) { $mods[$_].section } else { 'steam_workshop' }) + '/' + $_ })
    [ShexpNoAce]::SwitchOff($settings, $pairs)
    Log "noace: switched off in user_settings.json ($($off.Count)): $(($off | Sort-Object) -join ', ')"
    return @($off)
}
Add-Type -Namespace W -Name M -MemberDefinition 'public struct RC { public int L, T, R, B; } [DllImport("user32.dll")] public static extern bool PostMessage(System.IntPtr h, uint m, System.IntPtr w, System.IntPtr l); [DllImport("user32.dll")] public static extern bool GetClientRect(System.IntPtr h, out RC r);'
function GameClick([double] $fx, [double] $fy) {   # a click at a fraction of the game window's client area (window messages)
    $g = MainGame; if (-not $g) { return }
    $r = New-Object W.M+RC; [void][W.M]::GetClientRect($g.MainWindowHandle, [ref]$r)
    $x = [int]($r.R * $fx); $y = [int]($r.B * $fy); $l = [IntPtr](($y -shl 16) -bor ($x -band 0xFFFF))
    [void][W.M]::PostMessage($g.MainWindowHandle, 0x0200, [IntPtr]::Zero, $l); Start-Sleep -Milliseconds 300
    [void][W.M]::PostMessage($g.MainWindowHandle, 0x0201, [IntPtr]1, $l); Start-Sleep -Milliseconds 150
    [void][W.M]::PostMessage($g.MainWindowHandle, 0x0202, [IntPtr]::Zero, $l)
    Log "noace: clicked the game window at ($x, $y) of $($r.R) x $($r.B)"
}
# one step of the game's New Game flow, whatever screen is up: title -> story -> roster -> loadout -> settlement map ->
# loading -> game -> banner. Returns the screen it acted on ('title', 'story', ... 'camp', 'ingame', 'wait')
$NewWorldStepJS = @'
(function () {
  var vis = function (s) { var e = $(s); return e.length > 0 && e.is(':visible'); };
  var click = function (s) { var e = $(s).first(); var a = e.closest('a'); (a.length ? a[0] : e[0]).click(); };
  if (vis('#createCamp')) { if (vis('#bannerClick')) { $('#bannerClick').click(); return 'camp: banner taken'; } return 'camp'; }
  var inGame = typeof App.getCurrentScreenName === 'function' ? App.getCurrentScreenName() === 'game' : !!(App.gameView && App.gameView.$() && App.gameView.$().is(':visible'));
  if (inGame) { return 'ingame'; }
  if (vis('#titlescreen') && vis('#singleplayerGameButton')) { click('#singleplayerGameButton'); return 'title: singleplayer'; }
  // the story screen (select_game_story): kingdom picker -> biome picker (an unfavoured biome asks: #biomeWarning with
  // #continueButton) -> game mode picker -> Begin (the first no-ACE run stopped here: the pickers come before any button)
  if (vis('#biomeWarning') && vis('#continueButton')) { $('#continueButton')[0].click(); return 'story: biome warning, continue'; }
  if (vis('#kingdomPicker')) { var k = $('#kingdomPicker a').first(); if (k.length) { k[0].click(); return 'story: kingdom ' + k.text().trim().split('\n')[0]; } return 'story: no kingdom'; }
  if (vis('#biomePicker')) { var b = $('#biomePicker a').first(); if (b.length) { b[0].click(); return 'story: biome ' + b.text().trim().split('\n')[0]; } return 'story: no biome'; }
  if (vis('#gameModePicker')) {
    var ms = $('#gameModePicker a'), m = ms.filter(function () { return /normal/i.test($(this).text()); }).first(); if (!m.length) { m = ms.first(); }
    if (m.length) { m[0].click(); return 'story: game mode ' + m.text().trim().split('\n')[0]; } return 'story: no game mode';
  }
  if (vis('#beginStoryButton')) { click('#beginStoryButton'); return 'story: begin'; }
  if (vis('#continueButton')) { click('#continueButton'); return 'story: continue'; }
  if (vis('#acceptRosterButton')) { if ($('#acceptRosterButton').hasClass('disabled')) { return 'roster: waiting'; } $('#acceptRosterButton').click(); return 'roster: accept'; }
  if (vis('#startButton')) { $('#startButton').click(); return 'loadout: start'; }
  if (vis('#selectSettlement')) {
    var map = null; try { map = $('#map').stonehearthMap('getMap'); } catch (e) { return 'map: not ready'; }
    if (!map || !map.length) { return 'map: not ready'; }
    var rows = map.length, cols = map[0].length, best = null, keys = Object.keys(map[0][0] || {}).join(',');
    for (var r = 1; r < rows - 1 && !best; r++) { for (var c = 1; c < cols - 1; c++) {
      var cell = map[r][c] || {}; var t = String(cell.terrain_code || cell.terrain_type || '');
      if (t.indexOf('plains') === 0 || t.indexOf('grassland') === 0) { best = [c, r, t]; break; } } }
    if (!best) { best = [Math.floor(cols / 2), Math.floor(rows / 2), 'centre']; }
    var el = $('#selectSettlement').closest('.ember-view'), v = Ember.View.views[el.attr('id')];
    if (!v || !v._selectSettlement) { return 'map: no view (' + el.attr('id') + ')'; }
    v._selectSettlement(best[0], best[1]);
    return 'map: settled at ' + best[0] + ',' + best[1] + ' (' + best[2] + '; cell keys ' + keys + ')';
  }
  return 'wait';
})()
'@
# the new world: drives the flow above until the game screen is up and the banner is placed (clicks at the window centre,
# then around it, while the banner waits for a place); at most $limit seconds
function NewWorld([int] $limit = 600) {
    $end = (Get-Date).AddSeconds($limit); $last = ''; $campTries = 0
    while ((Get-Date) -lt $end) {
        if (-not (GameProcs)) { Log 'noace: the game exited during the new world'; return $false }
        $s = Invoke-Eval $NewWorldStepJS
        if ($s -ne $last) { Log "noace: new world step: $s"; $last = $s }
        if ($s -like 'camp*') {
            $spots = @(@(0.5, 0.5), @(0.45, 0.55), @(0.55, 0.45), @(0.4, 0.5), @(0.6, 0.5), @(0.5, 0.6))
            Start-Sleep 2; GameClick $spots[$campTries % $spots.Count][0] $spots[$campTries % $spots.Count][1]; $campTries++
            Start-Sleep 4; continue
        }
        if ($s -eq 'ingame' -and $campTries -gt 0) { Log 'noace: in game, the banner placed'; return $true }
        Start-Sleep 3
    }
    Log "noace: the new world did not reach the game within $limit s (last step: $last)"; return $false
}
$OursErrRe = 'stonehearth_expanded|stonehearth_expanded|launcher_check|title_corner|/stonehearth_expanded/'
# a picture of the game's own frame (3D + UI) through the hook (gfx_shot.req in this start's run folder -> <name>.bmp, saved
# here as PNG): the screen capture (Shot) copies whatever is in front, and in the first no-ACE run that was the desktop
function GameShot([string] $hookLog, [string] $name) {
    if (-not $hookLog) { Log "no hook log for $name (no picture)"; return }
    $run = Split-Path $hookLog; $bmp = Join-Path $run "$name.bmp"
    Set-Content -Encoding ascii -LiteralPath (Join-Path $run 'gfx_shot.req') -Value $name
    $t = (Get-Date).AddSeconds(15); while ((Get-Date) -lt $t -and -not (Test-Path -LiteralPath $bmp)) { Start-Sleep -Milliseconds 500 }
    if (-not (Test-Path -LiteralPath $bmp)) { Log "the hook wrote no frame for $name (gfx_shot.req): no picture"; Remove-Item -LiteralPath (Join-Path $run 'gfx_shot.req') -ErrorAction SilentlyContinue; return }
    Start-Sleep 1
    GatePath "$Out\$name.png"
    $img = [Drawing.Image]::FromFile($bmp); try { $img.Save("$Out\$name.png", [Drawing.Imaging.ImageFormat]::Png) } finally { $img.Dispose() }
    Log "picture (the game's frame) $Out\$name.png"
}

if ($WindowOnly) {
    $a = @('--game', "`"$Game`""); if ($Page) { $a += '--page', "`"$Page`"" }
    $p = Start-Process $Cli -ArgumentList $a -PassThru; Start-Sleep 3; $p.Refresh()
    Shot $p "launcher_$(if ($Page) { $Page } else { 'main' })"
    [void]$p.CloseMainWindow(); if (-not $p.WaitForExit(5000)) { Stop-Process -Id $p.Id -Force }
    return
}

# ---- the game slot
if (-not $ReleaseLine) { throw '-ReleaseLine is required (the line the coordinator names for whoever is next)' }
$slot = (Get-Content $Note -Raw -ErrorAction Stop).Trim([char]0xFEFF).Trim()
if ($slot -ne $ExpectSlot) { throw "game_slot.md says '$slot', not '$ExpectSlot': not my slot" }
$busyLine = "busy (launcher session: game_test.ps1 $($Modes -join ',') on $Game, started $(Get-Date -Format HH:mm:ss))"
Set-Content -LiteralPath $Note -Encoding utf8 -Value $busyLine
Start-Sleep 1
if ((Get-Content -LiteralPath $Note -Raw).Trim([char]0xFEFF).Trim() -ne $busyLine) { throw 'game_slot.md changed right after the claim (someone else took the slot): stopping, the note is left alone' }
$startMode = $null; $settingsBackup = $null
try {
    if (GameProcs) { throw "a game from $Game is already running" }
    $st = Invoke-Launcher status, '--game', $Game
    if ($st -match 'mode (expanded|stock)') { $startMode = $Matches[1] } else { throw "the launcher is not installed in $Game" }
    Log "starting mode: $startMode"
    if (Test-Path -LiteralPath $settings) { $settingsBackup = [IO.File]::ReadAllBytes($settings) }
    foreach ($mode in $Modes) {
        Log "==== $mode"
        $since = Get-Date
        switch ($mode) {
        'play' {
            $o = Invoke-Launcher play, '--game', $Game
            Check ($lastExit -eq 0 -and $o -match 'Ready') "launcher reached Ready and exited 0 ($lastExit)"
            $g = MainGame
            $mods = if ($g) { $g.Modules | ForEach-Object ModuleName } else { @() }
            Check ($mods -contains 'stonehearth_expanded.dll') 'stonehearth_expanded.dll loaded in the game'
            Log "info: Steam overlay (GameOverlayRenderer64.dll) loaded: $([bool]($mods -match 'GameOverlayRenderer'))"
            Log "info: Steam RunningAppID: $((Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).RunningAppID)"
            $hl = if ($g) { RunHookLog $since $g.Id } else { $null }
            Check ($hl -ne $null) "this run's hook.log (pid $(if ($g) { $g.Id }), newer than the start)"
            $txt = if ($hl) { Get-Content $hl -Raw } else { '' }
            Check ($txt -match 'player paths') 'hook in player mode (paths next to the DLL)'
            Check ($txt -match 'launcher status channel: open') 'status channel opened'
            Check ($txt -match 'EARLY install|mh_early: mod hash hooks installed') 'early install (mh_early)'
            Check ($txt -match 'launcher check: the UI asked for the hook version' -and $txt -match 'launcher check: the UI reports the title screen is up') 'UI asked /version and sent /ready'
            Check ((Invoke-Eval $PingExpr) -eq $true) 'this game''s DevTools answers (jQuery + App)'
            Check ((Invoke-Eval $TitleExpr) -eq $true) 'title screen visible (this game''s DevTools)'
            Start-Sleep 6
            $t = PopupText 3
            Check ($t -eq '') "no launcher pop-up while the hook runs ($(if ($t -eq $null) { 'no answer from DevTools or the check failed' } else { "'$t'" }))"
            Shot (MainGame) 'play_title'
            CloseGame
        }
        'killswitch' {
            $ks = "$Game\x64\stonehearth_expanded\DISABLE"
            if (Test-Path -LiteralPath $ks) { Check $false 'killswitch: a DISABLE file already exists (not ours; left alone)'; break }
            ResetWarningSetting
            Set-Content -LiteralPath $ks -Value ''
            try {
                $o = Invoke-Launcher play, '--game', $Game
                Check ($lastExit -ne 0 -and $o -match 'switched itself off' -and $o -match 'DISABLE') 'launcher reports the kill switch'
                if (WaitTitle) { $t = PopupText; Check ($t -match 'not running') "pop-up B in game ('$t')"; Shot (MainGame) 'killswitch_popup' } else { Check $false 'title screen (kill switch)' }
            } finally { CloseGame; Remove-Item -LiteralPath $ks -ErrorAction SilentlyContinue }
        }
        'exitearly' {
            $job = Start-Job -ScriptBlock { param($c, $g) & $c --cli play --game $g 2>&1 | ForEach-Object { "$_" }; "exit $LASTEXITCODE" } -ArgumentList $Cli, $Game
            $end = (Get-Date).AddSeconds(60); while (-not (GameProcs) -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 300 }
            Start-Sleep 4; GameProcs | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
            $o = Receive-Job $job -Wait; Remove-Job $job
            $o | ForEach-Object { Log "launcher: $_" }
            if (($o -join "`n") -match 'exit 3') { throw 'the launcher refused with GUARD (exit 3): stopping' }
            Check (($o -join "`n") -match 'closed during start-up' -and ($o -join "`n") -match 'exit 1') 'launcher reports the game closed during start-up'
            CloseGame
        }
        'playstock' {
            $o = Invoke-Launcher playstock, '--game', $Game
            Check ($lastExit -eq 0) "Play stock started ($lastExit)"
            $s = Invoke-Launcher status, '--game', $Game
            Check ($s -match 'mode stock' -and $s -notmatch 'Ours') 'every managed file stock'
            $end = (Get-Date).AddSeconds(60); while (-not (MainGame) -and (Get-Date) -lt $end) { Start-Sleep 1 }
            $g = MainGame
            Check ($g -ne $null) 'the game runs from this folder'
            $mods = $null; try { $mods = @($g.Modules | ForEach-Object ModuleName) } catch { }
            Check ($mods -ne $null -and $mods.Count -gt 0 -and -not ($mods -contains 'stonehearth_expanded.dll')) "without the hook ($(if ($mods) { "$($mods.Count) modules read" } else { 'modules could not be read' }))"
            CloseGame
            Invoke-Launcher expanded, '--game', $Game | Out-Null
        }
        'popupB' {
            ResetWarningSetting
            Invoke-Launcher expanded, '--game', $Game | Out-Null
            StartNoHook
            if (WaitTitle) { $t = PopupText; Check ($t -match 'not running') "pop-up B ('$t')"; Shot (MainGame) 'popupB' } else { Check $false 'title screen (popupB)' }
            CloseGame
        }
        'popupA' {
            $mod = "$Game\mods\shexp_check_test"
            if (Test-Path -LiteralPath $mod) { Check $false 'popupA: mods\shexp_check_test already exists (not ours; left alone)'; break }
            ResetWarningSetting
            Invoke-Launcher stock, '--game', $Game | Out-Null
            [void][IO.Directory]::CreateDirectory("$mod\ui")
            try {
                Copy-Item -LiteralPath "$Repo\patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js" -Destination "$mod\ui\launcher_check.js"
                Set-Content -LiteralPath "$mod\manifest.json" -Value '{ "info": { "name": "Launcher check test (Workshop copy simulation)", "namespace": "shexp_check_test", "version": 3 }, "ui": { "js": [ "file(ui/launcher_check.js)" ] } }'
                StartNoHook
                if (WaitTitle) { $t = PopupText; Check ($t -match 'needs its launcher') "pop-up A ('$t')"; Shot (MainGame) 'popupA' } else { Check $false 'title screen (popupA)' }
            } finally {   # only what this mode created: the two files and the two folders
                CloseGame
                Remove-Item -LiteralPath "$mod\ui\launcher_check.js", "$mod\manifest.json" -ErrorAction SilentlyContinue
                foreach ($d in "$mod\ui", $mod) { if ((Test-Path -LiteralPath $d) -and -not (Get-ChildItem -LiteralPath $d -Force)) { Remove-Item -LiteralPath $d } }
            }
        }
        'noace' {
            $fu = "$Game\x64\stonehearth_expanded\features.user.ini"; GatePath $fu
            $fuHad = Test-Path -LiteralPath $fu; $fuBytes = if ($fuHad) { [IO.File]::ReadAllBytes($fu) } else { $null }
            # gfx_diag=1 for these starts only: the hook writes the game-frame pictures (gfx_shot.req) only with it (the
            # second no-ACE run had none); the file is put back byte for byte in the finally below
            $setUi = { param([string] $ui) $base = if ($fuHad) { [Text.Encoding]::UTF8.GetString($fuBytes) } else { '' }
                       $lines = @($base -split "`r?`n" | Where-Object { $_ -and $_ -notmatch '^\s*(ui_host|gfx_diag)\s*=' })
                       if ($ui -eq 'Classic') { $lines += 'ui_host=0' }
                       $lines += 'gfx_diag=1'
                       if ($lines.Count) { [IO.File]::WriteAllText($fu, (($lines -join "`r`n") + "`r`n")) } elseif (Test-Path -LiteralPath $fu) { Remove-Item -LiteralPath $fu } }
            try {
                $off = NoAceSettings
                Check ($off -contains 'stonehearth_ace' -and $off -notcontains 'stonehearth_expanded_ace') "ACE and the $($off.Count - 1) installed mods that need it switched off (our ACE fixes mod left to the launcher)"
                $st = Invoke-Launcher status, '--game', $Game
                Check ($st -match 'ace: switched off') "the launcher sees ACE switched off ($(($st -split "`n" | Where-Object { $_ -match '^ace:' }) -join ''))"
                # the window's ACE line (a picture for the user)
                $wp = Start-Process $Cli -ArgumentList @('--game', "`"$Game`"") -PassThru; Start-Sleep 4; $wp.Refresh()
                Shot $wp 'noace_launcher_window'
                [void]$wp.CloseMainWindow(); if (-not $wp.WaitForExit(5000)) { Stop-Process -Id $wp.Id -Force }
                $wl = Select-String -Path "$Game\stonehearth_expanded\launcher.log" -Pattern 'window ace: (.+)$' -ErrorAction SilentlyContinue | Select-Object -Last 1
                Check ($wl -and $wl.Matches[0].Groups[1].Value -match 'switched off') "the window says it: '$(if ($wl) { $wl.Matches[0].Groups[1].Value })'"
                foreach ($ui in 'Modern', 'Classic', 'World') {
                    & $setUi $(if ($ui -eq 'Classic') { 'Classic' } else { 'Modern' })
                    $since = Get-Date
                    $o = Invoke-Launcher play, '--game', $Game
                    Check ($lastExit -eq 0 -and $o -match 'Ready' -and $o -match "ACE is switched off in the game's Mods: the ACE fixes are off") "${ui}: PLAY reached Ready and said why the ACE fixes are off"
                    Check (-not (Test-Path -LiteralPath "$Game\mods\stonehearth_expanded_ace")) "${ui}: the ACE fixes mod is not in mods\"
                    if (-not (WaitTitle)) { Check $false "${ui}: title screen"; CloseGame; continue }
                    Start-Sleep 8
                    $corner = Invoke-Eval '(function(){ return "corner " + $("#shexpCorner").length + ", version link in it " + $("#shexpCornerVersion #shexpLauncherLink").length + ", ACE block " + $("#aceVersionInfo").length + ", ACE toggle " + $("#aceButton:visible").length; })()'
                    Check ($corner -match 'corner 1, version link in it 1, ACE block 0') "${ui}: the title screen without ACE, our corner with the version link ($corner)"
                    $g = MainGame; $hl = if ($g) { RunHookLog $since $g.Id } else { $null }
                    Check ($hl -ne $null) "${ui}: this start's hook.log ($hl)"
                    # the interface engine from the hook's own line (ShUiHost's process path is not always readable here):
                    # Modern logs "ui_host: ON", Classic has no such line (the first no-ACE run, 2026-11-23)
                    $modern = $hl -and (Select-String -LiteralPath $hl -Pattern 'ui_host: ON' -Quiet)
                    Check ($(if ($ui -eq 'Classic') { -not $modern } else { $modern })) "${ui}: the interface engine is $(if ($modern) { 'Modern (hook.log: ui_host: ON)' } else { 'Classic (no ui_host line)' })"
                    GameShot $hl "noace_title_$($ui.ToLower())"
                    if ($ui -ne 'World') { CloseGame; continue }
                    # a new world, -WorldMinutes at 4x
                    $logBefore = if (Test-Path -LiteralPath "$Game\stonehearth.log") { (Get-Item -LiteralPath "$Game\stonehearth.log").Length } else { 0 }
                    $ok = NewWorld 600
                    Check $ok 'a new world through the game''s own New Game screens (story, roster, loadout, map, banner)'
                    if (-not $ok) { GameShot $hl 'noace_world_failed'; CloseGame; continue }
                    [void](Invoke-Eval "radiant.call('stonehearth:set_player_game_speed', 4); 'ok'")
                    GameShot $hl 'noace_world_start'
                    $alive = $true
                    for ($m = 1; $m -le $WorldMinutes; $m++) { Start-Sleep 60; if (-not (GameProcs)) { $alive = $false; Log "noace: the game ended after $m min"; break }; if ($m % 3 -eq 0) { [void](Invoke-Eval "radiant.call('stonehearth:set_player_game_speed', 4); 'ok'"); Log "noace: $m min at 4x" } }
                    Check $alive "the new world ran $WorldMinutes min at 4x"
                    GameShot $hl 'noace_world_end'
                    # stonehearth.log starts anew with each start of the game, and the baked fixes log "<name>: applied" at the
                    # server's load, before the title screen (the second no-ACE run read only from the new world on and missed
                    # them): the checks read this start's whole log; $logBefore only splits the count
                    $lb = New-Object byte[] 0
                    try { $fs = New-Object IO.FileStream("$Game\stonehearth.log", 'Open', 'Read', 'ReadWrite, Delete'); $ms = New-Object IO.MemoryStream; $fs.CopyTo($ms); $fs.Dispose(); $lb = $ms.ToArray() } catch { }
                    $all = [Text.Encoding]::UTF8.GetString($lb)
                    $sl = if ($logBefore -lt $lb.Length) { [Text.Encoding]::UTF8.GetString($lb, [int]$logBefore, $lb.Length - [int]$logBefore) } else { '' }
                    Log "noace: stonehearth.log of this start: $($lb.Length) bytes, $($lb.Length - [Math]::Min([int64]$logBefore, $lb.Length)) of them from the new world on"
                    $errs = @([regex]::Matches($all, '(?s)-- Script Error.*?-- (Lua|Script) Error End') | ForEach-Object { $_.Value })
                    $ours = @($errs | Where-Object { $_ -match $OursErrRe })
                    Check ($ours.Count -eq 0) "no script error of ours in this start (load, title screen, new world: $($ours.Count) of ours, $($errs.Count) in all)"
                    foreach ($e in ($ours | Select-Object -First 3)) { Log "  ours: $(($e -split "`n" | Select-Object -First 3) -join ' / ')" }
                    foreach ($tw in 'drop_all_once', 'level_cap_on_big_xp', 'food_quality_first') {
                        # the baked stock fix's own line (the ACE fixes mod logs the same names as "stonehearth_expanded_ace: ...")
                        $twLine = [regex]::Match($all, "stonehearth_expanded_bugfix: $tw`: (NOT applied|applied)[^\r\n]*").Value
                        Check ($all -match "stonehearth_expanded_bugfix: $tw`: applied" -and $all -notmatch "stonehearth_expanded_bugfix: $tw`: NOT applied") "the stock twin $tw is the one acting ('$(if ($twLine) { $twLine } else { "no stonehearth_expanded_bugfix: $tw line" })')"
                    }
                    Check ($all -notmatch 'stonehearth_expanded_ace[: ]') 'no line of the ACE fixes mod (it is not loaded)'
                    $hl2 = if (MainGame) { RunHookLog $since (MainGame).Id } else { $hl }
                    $ht = if ($hl2) { Get-Content -LiteralPath $hl2 -Raw } else { '' }
                    Check ($ht -match 'stonehearth_expanded loaded into pid' -and $ht -match 'player paths') 'the hook''s lines (loaded, player paths)'
                    $fixRe = '(?m)^.*\b\w+: (applied|on \()'
                    Log "info: baked fix lines: $([regex]::Matches($all, $fixRe).Count) in this start, $([regex]::Matches($sl, $fixRe).Count) of them from the new world on"
                    CloseGame
                }
            } finally {
                CloseGame
                if ($fuHad) { [IO.File]::WriteAllBytes($fu, $fuBytes) } elseif (Test-Path -LiteralPath $fu) { Remove-Item -LiteralPath $fu }
            }
        }
        default { Check $false "unknown mode '$mode'" }
        }
    }
} catch { $script:fails++; Log "ERROR: $($_.Exception.Message)" }
finally {
    CloseGame
    if ($settingsBackup) { [IO.File]::WriteAllBytes($settings, $settingsBackup); Log 'user_settings.json restored' }
    if ($startMode) {
        & $Cli --cli $startMode --game $Game 2>&1 | ForEach-Object { Log "restore $($startMode): $_" }
        $rc = $LASTEXITCODE
        $after = & $Cli --cli status --game $Game 2>&1 | Out-String
        Check ($rc -eq 0 -and $after -match "mode $startMode" -and $after -notmatch 'wanted') "folder restored to mode $startMode (exit $rc)"
    }
    Set-Content -LiteralPath $Note -Encoding utf8 -Value $ReleaseLine
    Log "$(if ($script:fails) { "FAILED ($script:fails)" } else { 'PASS' }) - output $Out; slot released: $ReleaseLine"
}
exit $script:fails
