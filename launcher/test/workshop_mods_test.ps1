# launcher\test\workshop_mods_test.ps1 - Settings -> Mods (WorkshopMods.cs, UserSettings.cs; docs\launcher_design.md
# section 39): the ACE switch and its unsubscribe question (Yes = --unsubscribe, No = without), the 4 Workshop mods'
# requests, the first-start defaults (ACE on), the ACE-only mods switched off at PLAY while ACE does not run, and the
# user_settings.json edit.
# FIXTURES ONLY: an INSTALLED fixture game (offline_test.ps1's $Work\game; it calls this script), a fixture Workshop
# folder (SHEXP_TEST_WORKSHOP_DIR, dev builds only) and a fixture user_settings.json in the game's own layout (tabs,
# CRLF, "key" : value, keys that differ only by case). Never the real Steam folder, never the real user_settings.json,
# nothing is subscribed: the launcher only writes requests the game would carry out. "The game runs" is
# SHEXP_TEST_GAME_RUNNING=1 (a stand-in process named Stonehearth would stop other tools that look for the game).
# Everything it changes in the fixture game is put back at the end (user_settings.json, launcher.ini, the local ACE and
# Combat Expansion copies, the user_settings.json copies it made).
#   powershell -File launcher\test\workshop_mods_test.ps1 -Game <installed fixture game> -Work <scratch dir> [-Exe <launcher>]
# -Exe: another dev build of the launcher (workshop_mods_mutations.ps1 runs this script against mutated builds).
# Prints PASS / FAIL lines and a last line "workshop mods: <n> checks, <f> failed"; exit 1 when one failed.
param([Parameter(Mandatory)] [string] $Game,
      [Parameter(Mandatory)] [string] $Work,
      [string] $Exe)
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
if (-not $Exe) { $Exe = "$Repo\launcher\build\StonehearthExpanded.exe" }
function Norm([string] $p) { $f = [IO.Path]::GetFullPath($p).TrimEnd('\'); if ($f.EndsWith(':')) { $f += '\' }; $f }
$Game = Norm $Game; $Work = Norm $Work
. "$PSScriptRoot\dev_local.ps1"; Assert-NotProtected @($Game, $Work)
if ((& $Exe --version 2>&1 | Out-String).Trim() -notmatch ' dev$') { throw "not a dev build of the launcher ($Exe): the SHEXP_TEST_* fixtures are dev-only" }
if (-not (Test-Path -LiteralPath "$Game\stonehearth_expanded\install.json")) { throw "not an installed fixture game: $Game" }
$script:checks = 0; $script:failed = 0
function Check([bool] $ok, [string] $what) { $script:checks++; if ($ok) { "PASS  $what" } else { "FAIL  $what"; $script:failed++ } }

$UsPath = "$Game\user_settings.json"; $ShDir = "$Game\stonehearth_expanded"; $IniPath = "$ShDir\launcher.ini"; $CopyDir = "$ShDir\backup"
$Utf8 = New-Object Text.UTF8Encoding $false
$CRLF = "`r`n"
# what this script changes, kept to be put back
$usSaved = if (Test-Path -LiteralPath $UsPath) { [IO.File]::ReadAllBytes($UsPath) } else { $null }
$iniSaved = if (Test-Path -LiteralPath $IniPath) { [IO.File]::ReadAllBytes($IniPath) } else { $null }
$copiesBefore = @(if (Test-Path -LiteralPath $CopyDir) { Get-ChildItem -LiteralPath $CopyDir -Filter 'user_settings.json.shexp_*.bak' | ForEach-Object { $_.Name } })
$LocalAceDir = "$Game\mods\stonehearth_ace"; $LocalAceZip = "$Game\mods\stonehearth_ace.smod"; $LocalCombatZip = "$Game\mods\cy_weapon_expansion.smod"
if ((Test-Path -LiteralPath $LocalAceDir) -or (Test-Path -LiteralPath $LocalAceZip) -or (Test-Path -LiteralPath $LocalCombatZip)) { throw "the fixture game already has a local ACE or Combat Expansion ($LocalAceDir / .smod, $LocalCombatZip): not this script's" }

# ---- the fixture Workshop folders: <id>\<name>.smod or <id>\<name>\manifest.json, as the game finds its items
$WsMix = "$Work\ws_mix"; $WsNone = "$Work\ws_none"
foreach ($d in $WsMix, $WsNone) { if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force }; [void][IO.Directory]::CreateDirectory($d) }
function WsAdd([string] $ws, [string] $id, [string] $name, [bool] $folder = $false) {
    if ($folder) { [void][IO.Directory]::CreateDirectory("$ws\$id\$name"); [IO.File]::WriteAllText("$ws\$id\$name\manifest.json", '{ "info": { "name": "fixture" } }') }
    else { [void][IO.Directory]::CreateDirectory("$ws\$id"); [IO.File]::WriteAllText("$ws\$id\$name.smod", 'fixture smod') }
}
function WsRemove([string] $ws, [string] $id) { if (Test-Path -LiteralPath "$ws\$id") { Remove-Item -LiteralPath "$ws\$id" -Recurse -Force } }
WsAdd $WsMix '1577375188' 'stonehearth_ace' $true      # ACE (a folder, as Steam unpacks it)
WsAdd $WsMix '3730494182' 'cy_pet_expansion'           # Pet Expansion subscribed (an .smod); the other 3 not
WsAdd $WsMix '3852296632' 'cy_hearthling_names'        # 1.1.1's two (Hearthling Names, the Expanded Workshop item) subscribed
WsAdd $WsMix '3847844415' 'stonehearth_expanded'       # here: their own checks are in the "1.1.1" section
[IO.File]::WriteAllText("$WsNone\readme.txt", 'no Workshop items')
# 1.1.1: the Expanded Workshop item is kept subscribed under the hood (no row): "no Workshop items" holds it, as every
# player's folder does after its first start; $WsBare (truly empty) tests the keeping itself
WsAdd $WsNone '3847844415' 'stonehearth_expanded'
$WsBare = "$Work\ws_bare"; if (Test-Path -LiteralPath $WsBare) { Remove-Item -LiteralPath $WsBare -Recurse -Force }; [void][IO.Directory]::CreateDirectory($WsBare)

# ---- the fixture user_settings.json: the game's layout (CRLF, tabs, "key" : value), numbers it writes, an array, null,
# keys that differ only by case (Brutal / brutal, speed_limit / Speed_Limit), non-ASCII text and a \u escape
$nonAscii = 'Grünwald ' + [char]0x2013 + ' ' + [char]0xC4 + 'pfel'
$Fixture = (@(
    '{',
    "`t`"user_id`" : `"00000000-1111-2222-3333-444444444444`",",
    "`t`"collect_analytics`" : true,",
    "`t`"enable_auto_save`" : false,",
    "`t`"renderer`" : {",
    "`t`t`"shadow_resolution`" : 256,",
    "`t`t`"draw_distance`" : 1.0000000000000000,",
    "`t`t`"gamma`" : -2.5e-3",
    "`t},",
    "`t`"audio`" : {",
    "`t`t`"bgm_volume`" : 0.29999999999999999,",
    "`t`t`"muted`" : false",
    "`t},",
    "`t`"language`" : `"en`",",
    "`t`"mods`" : {",
    "`t`t`"steam_workshop`" : {",
    "`t`t`t`"stonehearth_ace`" : {",
    "`t`t`t`t`"enabled`" : true",
    "`t`t`t},",
    "`t`t`t`"archipelago`" : {",
    "`t`t`t`t`"enabled`" : false",
    "`t`t`t}",
    "`t`t},",
    "`t`t`"zip`" : {",
    "`t`t`t`"stonehearth_ace`" : {",
    "`t`t`t`t`"enabled`" : true,",
    "`t`t`t`t`"note`" : `"a zip copy`"",
    "`t`t`t}",
    "`t`t},",
    "`t`t`"steam_uploads`" : {}",
    "`t},",
    "`t`"user_bindings`" : {",
    "`t`t`"Brutal`" : `"ctrl+b`",",
    "`t`t`"brutal`" : `"shift+b`",",
    "`t`t`"camera`" : [ `"w`", `"a`", `"s`", `"d`", { `"x`" : 1 } ],",
    "`t`t`"none`" : null",
    "`t},",
    "`t`"town_name`" : `"$nonAscii`",",
    "`t`"stonehearth_expanded_options`" : {",
    "`t`t`"speed_limit`" : 3,",
    "`t`t`"Speed_Limit`" : 4",
    "`t}",
    '}') -join $CRLF) + $CRLF

function WriteUs([string] $text) { [IO.File]::WriteAllText($UsPath, $text, $Utf8) }
function ReadUs { if (Test-Path -LiteralPath $UsPath) { [IO.File]::ReadAllText($UsPath, $Utf8) } else { $null } }
function ShaOf([string] $f) { if (-not (Test-Path -LiteralPath $f)) { return '(missing)' }; (Get-FileHash -Algorithm SHA256 -LiteralPath $f).Hash }
function NoUs { if (Test-Path -LiteralPath $UsPath) { Remove-Item -LiteralPath $UsPath -Force } }
# launcher.ini: the Mods page's keys only (the rest as the install left it)
function IniGet([string] $key) {
    if (-not (Test-Path -LiteralPath $IniPath)) { return '' }
    $hit = @(Get-Content -LiteralPath $IniPath | Where-Object { $_ -match "^$([regex]::Escape($key))=" })
    if ($hit.Count -eq 0) { return '' }; return ($hit[-1] -replace '^[^=]*=', '').Trim()
}
# $offered '1' = the defaults were offered, every mod of the table included (workshop_offered); -OfferedIds: an older
# launcher's record instead (1.1: the key did not exist = '')
$AllModIds = '3766836432,3735200123,3730494182,3698635161,3852296632,3847844415'
function IniReset([string] $offered = '0', [string] $OfferedIds = '*') {   # ('*', not $null: a [string] parameter turns $null into '')
    if ($OfferedIds -eq '*') { $OfferedIds = $(if ($offered -eq '1') { $AllModIds } else { '' }) }
    $keep = @(if (Test-Path -LiteralPath $IniPath) { Get-Content -LiteralPath $IniPath | Where-Object { $_ -notmatch '^(workshop_defaults_offered|workshop_offered|workshop_pending|ace_switch_pending|ace_subscribe_at_play|ace_mods_turned_off)=' } })
    [IO.File]::WriteAllText($IniPath, (($keep + @("workshop_defaults_offered=$offered", "workshop_offered=$OfferedIds", 'workshop_pending=', 'ace_switch_pending=', 'ace_subscribe_at_play=0', 'ace_mods_turned_off=')) -join $CRLF) + $CRLF)
}
# one launcher run (--cli <args> --game <fixture>), with its own environment: the Workshop folder always set (never Steam's)
function Run([string] $ws, [string[]] $cliArgs, [hashtable] $extra = @{}) {
    $psi = New-Object Diagnostics.ProcessStartInfo $Exe
    $psi.Arguments = ((@('--cli') + $cliArgs + @('--game', $Game)) | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    foreach ($k in @($psi.EnvironmentVariables.Keys)) { if ($k -like 'SHEXP_TEST_US_TAMPER' -or $k -eq 'SHEXP_TEST_GAME_RUNNING' -or $k -eq 'SHEXP_TEST_ELEVATED') { $psi.EnvironmentVariables.Remove($k) } }
    $psi.EnvironmentVariables['SHEXP_TEST_WORKSHOP_DIR'] = $ws
    foreach ($k in $extra.Keys) { $psi.EnvironmentVariables[$k] = [string]$extra[$k] }
    $proc = [Diagnostics.Process]::Start($psi)
    $text = $proc.StandardOutput.ReadToEnd() + $proc.StandardError.ReadToEnd(); $proc.WaitForExit()
    $script:runExit = $proc.ExitCode
    return $text.Trim()
}
function Line([string] $text, [string] $start) { $l = @($text -split "`r?`n" | Where-Object { $_.StartsWith($start) }); if ($l.Count) { $l[-1].Trim() } else { '' } }
function Requests([string] $text) { Line $text 'user_settings.json requests: ' }
function Status([string] $ws) { Run $ws @('mods') }
function Copies { @(if (Test-Path -LiteralPath $CopyDir) { Get-ChildItem -LiteralPath $CopyDir -Filter 'user_settings.json.shexp_*.bak' | Sort-Object Name }) }

# ---- independent checks of an edit (not the launcher's own code): JavaScriptSerializer's view of every other value,
# and the text line by line
Add-Type -AssemblyName System.Web.Extensions
function JsWalk($value, [string] $path, $out) {
    if ($value -is [Collections.Generic.Dictionary[string, object]]) {
        if ($value.Count -eq 0) { $out.Add("$path={}") }
        foreach ($k in $value.Keys) { JsWalk $value[$k] "$path/$k" $out }
    } elseif ($value -is [object[]]) {
        if ($value.Length -eq 0) { $out.Add("$path=[]") }
        for ($i = 0; $i -lt $value.Length; $i++) { JsWalk $value[$i] "$path/[$i]" $out }
    } elseif ($null -eq $value) { $out.Add("$path=null") }
    else { $out.Add("$path=" + $value.GetType().Name + ':' + [Convert]::ToString($value, [Globalization.CultureInfo]::InvariantCulture)) }
}
function JsLeaves([string] $text) {
    $js = New-Object Web.Script.Serialization.JavaScriptSerializer; $js.MaxJsonLength = [int]::MaxValue
    $out = New-Object Collections.Generic.List[string]
    JsWalk ($js.DeserializeObject($text)) '' $out
    return ,$out
}
# every value but the targets (paths like /mods/zip/stonehearth_ace/enabled) the same, in the same order
function OthersSame([string] $before, [string] $after, [string[]] $targets) {
    $f = { param($l) @($l | Where-Object { $leaf = $_; -not @($targets | Where-Object { $leaf.StartsWith($_ + '=') -or $leaf.StartsWith($_ + '/') }).Count }) }
    $b = & $f (JsLeaves $before); $a = & $f (JsLeaves $after)
    return (($b -join "`n") -ceq ($a -join "`n"))
}
function JsValue([string] $text, [string] $path) {
    $leaf = @((JsLeaves $text) | Where-Object { $_.StartsWith($path + '=') })
    if ($leaf.Count -ne 1) { return "(not one value at ${path}: $($leaf.Count))" }
    return $leaf[0].Substring($path.Length + 1)
}
# the lines that went (removed) and came (added), case-sensitive multisets
function LineDiff([string] $before, [string] $after) {
    $count = New-Object 'Collections.Generic.Dictionary[string,int]'
    foreach ($l in ($before -split "`r`n")) { if ($count.ContainsKey($l)) { $count[$l] = $count[$l] + 1 } else { $count[$l] = 1 } }
    foreach ($l in ($after -split "`r`n")) { if ($count.ContainsKey($l)) { $count[$l] = $count[$l] - 1 } else { $count[$l] = -1 } }
    $removed = @(); $added = @()
    foreach ($kv in $count.GetEnumerator()) { for ($i = 0; $i -lt $kv.Value; $i++) { $removed += $kv.Key }; for ($i = 0; $i -gt $kv.Value; $i--) { $added += $kv.Key } }
    return @{ Removed = $removed; Added = $added }
}
function CrlfOnly([string] $text) { return (($text -replace "`r`n", '') -notmatch "[`r`n]") }

try {
    "== ACE detection (Manager.Ace: installed where, on or off; the game's source keys directory / zip / steam_workshop)"
    IniReset '1'
    WriteUs $Fixture
    $o = Status $WsNone
    Check ((Line $o 'ace: ') -match '^ace: not installed, off - Not installed\. Tick it to subscribe \(453 MB\)\.$') "no ACE anywhere: not installed, off ($(Line $o 'ace: '))"
    $o = Status $WsMix
    Check ((Line $o 'ace: ') -match '^ace: installed \(steam_workshop\), on - Installed and on$') "ACE as Workshop item, mods.steam_workshop.stonehearth_ace.enabled true: on ($(Line $o 'ace: '))"
    WriteUs $Fixture.Replace("`"stonehearth_ace`" : {$CRLF`t`t`t`t`"enabled`" : true$CRLF", "`"stonehearth_ace`" : {$CRLF`t`t`t`t`"enabled`" : false$CRLF")
    $o = Status $WsMix
    Check ((Line $o 'ace: ') -match '^ace: installed \(steam_workshop\), off - Installed, switched off$') "switched off in the game's Mods (steam_workshop false): off ($(Line $o 'ace: '))"
    [void][IO.Directory]::CreateDirectory($LocalAceDir); [IO.File]::WriteAllText("$LocalAceDir\manifest.json", '{ "info": { "name": "fixture local ACE" } }')
    $o = Status $WsMix
    Check ((Line $o 'ace: ') -match '^ace: installed \(directory, steam_workshop\), on') "plus a local folder copy without an entry (the game counts it on): on, both sources ($(Line $o 'ace: '))"
    WriteUs $Fixture.Replace('"steam_uploads" : {}', "`"steam_uploads`" : {},$CRLF`t`t`"local`" : {$CRLF`t`t`t`"stonehearth_ace`" : {$CRLF`t`t`t`t`"enabled`" : false$CRLF`t`t`t}$CRLF`t`t}")
    $o = Status $WsNone
    Check ((Line $o 'ace: ') -match '^ace: installed \(directory\), on') "a local copy is the game's source 'directory': an entry under 'local' (the key until 1.0 read) does not switch it off ($(Line $o 'ace: '))"
    [IO.File]::WriteAllText($LocalAceZip, 'fixture ACE smod')
    WriteUs $Fixture
    $o = Status $WsMix
    Check ((Line $o 'ace: ') -match '^ace: installed \(directory, zip, steam_workshop\), on - Installed and on$') "three copies: a folder, an .smod in mods\ and the Workshop item ($(Line $o 'ace: '))"

    "== the ACE switch writes mods.<source>.stonehearth_ace.enabled for every installed copy, and nothing else"
    $before = ReadUs; $copies0 = @(Copies).Count; $shaBefore = ShaOf $UsPath
    $o = Run $WsMix @('mods', 'ace', 'off')
    $after = ReadUs
    $expectOff = $Fixture.Replace("`"stonehearth_ace`" : {$CRLF`t`t`t`t`"enabled`" : true$CRLF", "`"stonehearth_ace`" : {$CRLF`t`t`t`t`"enabled`" : false$CRLF").
                          Replace("`"enabled`" : true,$CRLF`t`t`t`t`"note`"", "`"enabled`" : false,$CRLF`t`t`t`t`"note`"").
                          Replace("`t`t`"steam_uploads`" : {}$CRLF`t}", "`t`t`"steam_uploads`" : {},$CRLF`t`t`"directory`" : {$CRLF`t`t`t`"stonehearth_ace`" : {$CRLF`t`t`t`t`"enabled`" : false$CRLF`t`t`t}$CRLF`t`t}$CRLF`t}")
    Check ($runExit -eq 0 -and $o -match 'written: ACE directory off, ACE zip off, ACE steam_workshop off') "mods ace off: one switch per copy ($(Line $o 'written: '))"
    Check ($after -ceq $expectOff) 'the file is the fixture with exactly those 3 values changed (the missing directory entry made in the game''s layout: tabs, " : ", CRLF), byte for byte'
    $targets = '/mods/directory/stonehearth_ace/enabled', '/mods/zip/stonehearth_ace/enabled', '/mods/steam_workshop/stonehearth_ace/enabled'
    Check ((OthersSame $before $after $targets) -and (JsValue $after '/mods/directory/stonehearth_ace/enabled') -eq 'Boolean:False' -and (JsValue $after '/mods/zip/stonehearth_ace/enabled') -eq 'Boolean:False' -and (JsValue $after '/mods/steam_workshop/stonehearth_ace/enabled') -eq 'Boolean:False') 'a second reader (JavaScriptSerializer, here): the 3 switches false, every other value the same and in order (Brutal / brutal, Speed_Limit / speed_limit, the array, null, the numbers, the text)'
    $d = LineDiff $before $after
    Check ($d.Removed.Count -eq 3 -and @($d.Added | Where-Object { $_ -notmatch '^\t+("enabled" : false,?|"steam_uploads" : \{\},|"directory" : \{|"stonehearth_ace" : \{|\})$' }).Count -eq 0 -and (CrlfOnly $after)) "line by line: 3 lines went (two 'enabled : true', the line that got a comma), only the switches and the new entry came; CRLF kept ($($d.Removed.Count) / $($d.Added.Count))"
    $copies1 = @(Copies)
    Check ($copies1.Count -eq $copies0 + 1 -and (ShaOf $copies1[-1].FullName) -eq $shaBefore) "a copy of the file as it was, first, in stonehearth_expanded\backup ($($copies1[-1].Name))"
    $o = Status $WsMix
    Check ((Line $o 'ace: ') -match '^ace: installed \(directory, zip, steam_workshop\), off - Installed, switched off$' -and (IniGet 'ace_switch_pending') -eq '') "then ACE reads off, and nothing waits in launcher.ini ($(Line $o 'ace: '))"
    Check ((Requests $o) -eq 'user_settings.json requests: none' -and $after -notmatch 'workshop_requests') 'the question answered No (the window; the CLI without --unsubscribe): switched off only, no unsubscribe request'
    Check ((Line $o 'mod cy_pet_expansion ') -match 'ticked, subscribed, request none, ACE only, greyed - Subscribed\. Needs ACE: off while ACE is off\.$' -and (Line $o 'mod cy_followcam ') -notmatch 'greyed') "while ACE is off the 3 ACE-only mods are greyed out with 'Needs ACE'; Follow Camera is not ($(Line $o 'mod cy_pet_expansion '))"
    $shaGrey = ShaOf $UsPath
    $o = Run $WsMix @('mods', 'cy_pet_expansion', 'off')
    Check ($runExit -eq 0 -and (Line $o 'request: ') -eq 'request: none (needs ACE: greyed out while ACE is off)' -and (ShaOf $UsPath) -eq $shaGrey -and (IniGet 'workshop_pending') -eq '') "a greyed-out checkbox does not change ($(Line $o 'request: '))"
    $o = Run $WsMix @('mods', 'ace', 'on')
    # (only ACE's 3: archipelago's "enabled" : false stays)
    $expectOnAgain = $expectOff.Replace("`"stonehearth_ace`" : {$CRLF`t`t`t`t`"enabled`" : false$CRLF", "`"stonehearth_ace`" : {$CRLF`t`t`t`t`"enabled`" : true$CRLF").
                                Replace("`"enabled`" : false,$CRLF`t`t`t`t`"note`"", "`"enabled`" : true,$CRLF`t`t`t`t`"note`"")
    Check ($runExit -eq 0 -and (ReadUs) -ceq $expectOnAgain -and (Line (Status $WsMix) 'ace: ') -match ', on - ') 'mods ace on: all 3 back to true (the directory entry stays, as the game''s own Mods screen would leave it)'
    $o = Run $WsMix @('mods', 'ace', 'on')
    Check ($runExit -eq 0 -and $o -match 'written: nothing to change' -and @(Copies).Count -eq $copies0 + 2) 'on again: nothing to write, no new copy'
    # the question answered Yes (the window; the CLI: --unsubscribe): switched off AND an unsubscribe request for ACE
    $expectOn = ReadUs
    $o = Run $WsMix @('mods', 'ace', 'off', '--unsubscribe')
    $after = ReadUs
    $expectUnsub = $expectOff.Replace("`t`t`"Speed_Limit`" : 4$CRLF`t}", "`t`t`"Speed_Limit`" : 4,$CRLF`t`t`"workshop_requests`" : {$CRLF`t`t`t`"1577375188`" : `"unsubscribe`"$CRLF`t`t}$CRLF`t}")
    Check ($runExit -eq 0 -and $o -match '(?m)^unsubscribe: asked for' -and (Requests $o) -eq 'user_settings.json requests: 1577375188=unsubscribe' -and $after -ceq $expectUnsub) "Yes: the 3 switches false and workshop_requests = { `"1577375188`" : `"unsubscribe`" }, every other byte as it was ($(Requests $o))"
    Check ((Line $o 'ace: ') -match '^ace: installed \(directory, zip, steam_workshop\), off, request unsubscribe \(written\) - Off\. Unsubscribed at the next start\.$') "the page after Yes ($(Line $o 'ace: '))"
    $o = Run $WsMix @('mods', 'ace', 'off', '--unsubscribe')
    Check ($runExit -eq 0 -and $o -match '(?m)^unsubscribe: nothing to do' -and (ReadUs) -ceq $expectUnsub) 'Yes again: nothing more to do'
    $o = Run $WsMix @('mods', 'ace', 'on')
    Check ($runExit -eq 0 -and (Requests $o) -eq 'user_settings.json requests: none' -and (ReadUs) -ceq $expectOn.Replace("`t`t`"Speed_Limit`" : 4$CRLF`t}", "`t`t`"Speed_Limit`" : 4,$CRLF`t`t`"workshop_requests`" : {}$CRLF`t}") -and (Line $o 'ace: ') -match ', on - Installed and on$') 'ACE on again: the 3 switches true, the unsubscribe taken back (no download needed: it was never carried out)'
    # a copy only in mods\ (the player's own, not a Workshop item): nothing to unsubscribe, switched off only
    WriteUs $Fixture
    $o = Run $WsNone @('mods', 'ace', 'off', '--unsubscribe')
    Check ($runExit -eq 0 -and $o -match '(?m)^unsubscribe: nothing to do' -and (Requests $o) -eq 'user_settings.json requests: none' -and (Line $o 'ace: ') -match '^ace: installed \(directory, zip\), off - Installed, switched off$') "ACE only in mods\ (no Workshop item): Yes has nothing to unsubscribe, it is switched off only ($(Line $o 'ace: '))"
    Remove-Item -LiteralPath $LocalAceZip -Force; Remove-Item -LiteralPath $LocalAceDir -Recurse -Force

    "== requests: a tick asks for subscribe, an untick of a subscribed mod for unsubscribe, an untick of a pending request takes it back"
    WriteUs $Fixture
    $before = ReadUs
    $o = Run $WsMix @('mods', 'cy_build_expansion', 'on')
    $after = ReadUs
    $expectReq = $Fixture.Replace("`t`t`"Speed_Limit`" : 4$CRLF`t}", "`t`t`"Speed_Limit`" : 4,$CRLF`t`t`"workshop_requests`" : {$CRLF`t`t`t`"3766836432`" : `"subscribe`"$CRLF`t`t}$CRLF`t}")
    Check ($runExit -eq 0 -and $o -match 'request: subscribe' -and (Requests $o) -eq 'user_settings.json requests: 3766836432=subscribe') "tick Building Expansion (not subscribed): a subscribe request ($(Requests $o))"
    Check ($after -ceq $expectReq -and (OthersSame $before $after @('/stonehearth_expanded_options/workshop_requests'))) 'written as stonehearth_expanded_options.workshop_requests = { "3766836432" : "subscribe" }, every other byte as it was'
    Check ((Line $o 'mod cy_build_expansion ') -match 'ticked, not subscribed, request subscribe \(written\), ACE only - Subscribed at the next start$') "the page: ticked, 'Subscribed at the next start' ($(Line $o 'mod cy_build_expansion '))"
    $o = Run $WsMix @('mods', 'cy_build_expansion', 'off')
    Check ($runExit -eq 0 -and $o -match 'request: clear' -and (Requests $o) -eq 'user_settings.json requests: none' -and (ReadUs) -ceq $expectReq.Replace("{$CRLF`t`t`t`"3766836432`" : `"subscribe`"$CRLF`t`t}", '{}')) 'untick it again: the pending request is taken back (an empty object, no unsubscribe)'
    Check ((Line $o 'mod cy_build_expansion ') -match 'unticked, not subscribed, request none, ACE only - Not subscribed$' -and (IniGet 'workshop_pending') -eq '') "the page: unticked, 'Not subscribed'; nothing waits in launcher.ini"
    $o = Run $WsMix @('mods', 'cy_pet_expansion', 'off')
    Check ($runExit -eq 0 -and $o -match 'request: unsubscribe' -and (Requests $o) -eq 'user_settings.json requests: 3730494182=unsubscribe' -and (Line $o 'mod cy_pet_expansion ') -match 'unticked, subscribed, request unsubscribe \(written\), ACE only - Unsubscribed at the next start$') "untick Pet Expansion (subscribed): an unsubscribe request ($(Line $o 'mod cy_pet_expansion '))"
    $o = Run $WsMix @('mods', 'cy_pet_expansion', 'on')
    Check ($runExit -eq 0 -and $o -match 'request: clear' -and (Requests $o) -eq 'user_settings.json requests: none' -and (Line $o 'mod cy_pet_expansion ') -match ': ticked, subscribed, request none, ACE only - Subscribed$') 'tick it again: the unsubscribe is taken back, it stays subscribed'
    $o = Run $WsMix @('mods', 'cy_followcam', 'on'); $o = Run $WsMix @('mods', 'cy_weapon_expansion', 'on')
    Check ((Requests $o) -eq 'user_settings.json requests: 3698635161=subscribe, 3735200123=subscribe') "two ticks: both requests, in the order made ($(Requests $o))"
    $o = Run $WsMix @('mods', 'cy_followcam', 'on')
    Check ($runExit -eq 0 -and $o -match 'request: no change' -and $o -match 'written: nothing to change') 'a tick on a ticked box: no change'
    $o = Run $WsMix @('mods', 'cy_nothing', 'on')
    Check ($runExit -eq 2 -and $o -match '(?m)^usage: mods') 'a name not in the table: usage, nothing done'
    $o = Run $WsMix @('mods', '1577375188', 'on')
    Check ($runExit -eq 2) 'ACE only through "mods ace on|off" (its own switch)'
    # ACE not installed: On = a subscribe request for ACE (453 MB), Off takes it back
    WriteUs $Fixture
    $o = Run $WsNone @('mods', 'ace', 'on')
    Check ($runExit -eq 0 -and (Requests $o) -eq 'user_settings.json requests: 1577375188=subscribe' -and (Line $o 'ace: ') -match '^ace: not installed, on, request subscribe \(written\) - Not installed\. Subscribed at the next start \(453 MB\)\.$') "ACE not installed, ticked: a subscribe request for 1577375188 ($(Line $o 'ace: '))"
    $o = Run $WsNone @('mods', 'ace', 'off')
    Check ($runExit -eq 0 -and (Requests $o) -eq 'user_settings.json requests: none' -and (Line $o 'ace: ') -match '^ace: not installed, off - ') 'unticked: the request taken back'
    # the game carried a request out and cleared the key (set_config ... {}): the launcher reads the empty object
    WriteUs $expectReq.Replace("{$CRLF`t`t`t`"3766836432`" : `"subscribe`"$CRLF`t`t}", '{}')
    $o = Status $WsMix
    Check ((Requests $o) -eq 'user_settings.json requests: none' -and (Line $o 'mod cy_build_expansion ') -match 'unticked, not subscribed, request none') 'an empty workshop_requests (the game cleared it): no request'

    "== the first-start defaults (once): Improved Follow Camera always, the 3 ACE-only mods when ACE is installed and on; never an unsubscribe"
    WriteUs $Fixture; IniReset '0'
    $o = Run $WsMix @('expanded')
    $o2 = Status $WsMix
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: 3766836432=subscribe, 3735200123=subscribe, 3698635161=subscribe' -and (IniGet 'workshop_defaults_offered') -eq '1') "ACE installed and on, Pet Expansion subscribed: the start (PrepareStart) asks for Building, Combat, Follow Camera; Pet left as it is ($(Requests $o2))"
    Check ((Line $o2 'mod cy_pet_expansion ') -match 'request none' -and (IniGet 'workshop_pending') -eq '') 'no request for the subscribed one, and nothing waits'
    # the game carries them out (subscribed, key cleared); the player later unticks Follow Camera, the game unsubscribes it
    WsAdd $WsMix '3766836432' 'cy_build_expansion'; WsAdd $WsMix '3735200123' 'cy_weapon_expansion'; WsAdd $WsMix '3698635161' 'cy_followcam' $true
    WriteUs $Fixture
    $o = Run $WsMix @('mods', 'cy_followcam', 'off')
    Check ((Requests $o) -eq 'user_settings.json requests: 3698635161=unsubscribe') 'the player unticks Follow Camera (subscribed): unsubscribe'
    WsRemove $WsMix '3698635161'; WriteUs $Fixture
    $o = Run $WsMix @('expanded'); $o2 = Status $WsMix
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: none' -and (ReadUs) -ceq $Fixture) 'the next starts never ask for it again (the defaults were offered once): the file untouched'
    $o = Run $WsNone @('expanded'); $o2 = Status $WsNone
    Check ((Requests $o2) -eq 'user_settings.json requests: none' -and (ReadUs) -ceq $Fixture) 'not even with every mod gone'
    # a launcher that has not offered them yet, ACE not installed: ACE on by default = shown ticked, and the next PLAY
    # (never the window's opening: the base game does not subscribe to ACE by itself) asks the game to subscribe to it;
    # Follow Camera; not the ACE-only mods
    IniReset '0'; WriteUs $Fixture
    $o = Run $WsNone @('mods', 'defaults'); $o2 = Status $WsNone
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: 3698635161=subscribe, 3852296632=subscribe' -and (IniGet 'ace_subscribe_at_play') -eq '1') "ACE not installed, the window opens (mods defaults): Follow Camera written, ACE's subscribe only kept for PLAY ($(Requests $o2))"
    Check ((Line $o2 'ace: ') -eq 'ace: not installed, on, request subscribe (at the next PLAY) - Not installed. The next PLAY subscribes to it (453 MB).' -and (Line $o2 'waiting in launcher.ini: ') -match 'ace:subscribe at the next PLAY') "the page: ACE ticked, 'The next PLAY subscribes to it' ($(Line $o2 'ace: '))"
    Check ((Line $o2 'mod cy_build_expansion ') -match 'unticked, not subscribed, request none, ACE only - Not subscribed\. Runs once ACE is installed\.$') "the ACE-only mods: not asked for, not greyed (ACE is ticked) ($(Line $o2 'mod cy_build_expansion '))"
    $o = Run $WsNone @('expanded'); $o2 = Status $WsNone
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: 3698635161=subscribe, 3852296632=subscribe, 1577375188=subscribe' -and (IniGet 'ace_subscribe_at_play') -eq '0' -and (Line $o2 'ace: ') -match '^ace: not installed, on, request subscribe \(written\) - ') "then PLAY writes ACE's subscribe too ($(Requests $o2))"
    IniReset '0'; WriteUs $Fixture
    $o = Run $WsNone @('expanded'); $o2 = Status $WsNone
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: 3698635161=subscribe, 3852296632=subscribe, 1577375188=subscribe') "the first start straight with PLAY: the same ($(Requests $o2))"
    # unticked before PLAY: never written, and never asked again
    IniReset '0'; WriteUs $Fixture
    $o = Run $WsNone @('mods', 'defaults'); $o = Run $WsNone @('mods', 'ace', 'off'); $o = Run $WsNone @('expanded'); $o2 = Status $WsNone
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: 3698635161=subscribe, 3852296632=subscribe' -and (IniGet 'ace_subscribe_at_play') -eq '0' -and (Line $o2 'ace: ') -match '^ace: not installed, off - ') "ACE unticked before PLAY: no ACE request, it stays off ($(Line $o2 'ace: '))"
    # ACE installed but switched off (before 1.0): switched on once, and the ACE-only mods asked for
    $aceOffText = $Fixture.Replace("`"stonehearth_ace`" : {$CRLF`t`t`t`t`"enabled`" : true$CRLF", "`"stonehearth_ace`" : {$CRLF`t`t`t`t`"enabled`" : false$CRLF")
    IniReset '0'; WriteUs $aceOffText
    WsRemove $WsMix '3766836432'; WsRemove $WsMix '3735200123'
    $o = Run $WsMix @('expanded'); $o2 = Status $WsMix
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: 3766836432=subscribe, 3735200123=subscribe, 3698635161=subscribe' -and (JsValue (ReadUs) '/mods/steam_workshop/stonehearth_ace/enabled') -eq 'Boolean:True' -and (Line $o2 'ace: ') -match '^ace: installed \(steam_workshop\), on - Installed and on$') "ACE installed, switched off: the first start switches it on and asks for Building, Combat, Follow Camera ($(Requests $o2))"
    Check ((ReadUs) -notmatch 'cy_pet_expansion' -and (IniGet 'ace_mods_turned_off') -eq '') 'and Pet Expansion (ACE only, subscribed) is not switched off: ACE runs from this start'
    # the player's later choice sticks: off in the launcher, or off in the game's own Mods screen
    $o = Run $WsMix @('mods', 'ace', 'off'); $o = Run $WsMix @('expanded')
    Check ($runExit -eq 0 -and (JsValue (ReadUs) '/mods/steam_workshop/stonehearth_ace/enabled') -eq 'Boolean:False') 'switched off in the launcher afterwards: the next PLAY keeps it off'
    IniReset '1'; WriteUs $aceOffText
    $o = Run $WsMix @('expanded')
    Check ($runExit -eq 0 -and (JsValue (ReadUs) '/mods/steam_workshop/stonehearth_ace/enabled') -eq 'Boolean:False') 'switched off in the game''s Mods screen (the defaults offered already): PLAY keeps it off'
    # no file yet: made in the game's layout
    IniReset '0'; NoUs
    $o = Run $WsNone @('expanded')
    $expectNew = "{$CRLF`t`"stonehearth_expanded_options`" : {$CRLF`t`t`"workshop_requests`" : {$CRLF`t`t`t`"3698635161`" : `"subscribe`",$CRLF`t`t`t`"3852296632`" : `"subscribe`",$CRLF`t`t`t`"1577375188`" : `"subscribe`"$CRLF`t`t}$CRLF`t}$CRLF}$CRLF"
    Check ($runExit -eq 0 -and (ReadUs) -ceq $expectNew) 'no user_settings.json yet (a new install): made with only the requests (Follow Camera, Hearthling Names, ACE), in the game''s layout'
    # a subscribed mod with a request already in the file: never an unsubscribe, never over a request
    IniReset '0'; WriteUs $expectReq.Replace('"3766836432" : "subscribe"', '"3698635161" : "unsubscribe"')
    $o = Run $WsNone @('expanded'); $o2 = Status $WsNone
    Check ((Requests $o2) -eq 'user_settings.json requests: 3698635161=unsubscribe, 3852296632=subscribe, 1577375188=subscribe') "a request already in the file is kept (no default over it) ($(Requests $o2))"

    "== 1.1.1: Hearthling Names + the Expanded Workshop item, offered once to players updating from 1.1 (workshop_offered)"
    # a 1.1 launcher.ini: the defaults offered, no workshop_offered key yet; neither of the two subscribed
    IniReset '1' ''; WriteUs $Fixture
    $o = Run $WsNone @('expanded'); $o2 = Status $WsNone
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: 3852296632=subscribe' -and (IniGet 'workshop_offered') -eq '3852296632,3847844415' -and (Line $o2 'ace: ') -match '^ace: not installed, ') "an update from 1.1: the start asks for Hearthling Names only (the Expanded item is there) (not Follow Camera again, not ACE) ($(Requests $o2); offered $(IniGet 'workshop_offered'))"
    # the game carries them out; later the player unsubscribes Hearthling Names (the game clears the key): never asked again
    WriteUs $Fixture
    $o = Run $WsNone @('expanded'); $o2 = Status $WsNone
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: none' -and (ReadUs) -ceq $Fixture) 'unsubscribed afterwards: the next starts do not ask for them again (the file untouched)'
    $o = Run $WsNone @('mods', 'defaults'); $o2 = Status $WsNone
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: none') 'and neither does the window opening (mods defaults)'
    # an update from 1.1 with both subscribed already: recorded, no request
    IniReset '1' ''; WriteUs $Fixture
    $o = Run $WsMix @('expanded'); $o2 = Status $WsMix
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: none' -and (IniGet 'workshop_offered') -eq '3852296632,3847844415' -and (ReadUs) -ceq $Fixture) "an update from 1.1 with both subscribed: no request, recorded ($(IniGet 'workshop_offered'))"
    # a request in the file wins (an unsubscribe the player made in the game before the launcher started)
    IniReset '1' ''; WriteUs $expectReq.Replace('"3766836432" : "subscribe"', '"3852296632" : "unsubscribe"')
    $o = Run $WsNone @('expanded'); $o2 = Status $WsNone
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: 3852296632=unsubscribe') "an update from 1.1, an unsubscribe already waiting: kept, nothing else asked for ($(Requests $o2))"
    # Hearthling Names is a Mods row (untick = unsubscribe); the Expanded item is none (user 2026-12-13: "dont actually
    # include a stonehearth expanded option just auto subscribe it under the hood")
    IniReset '1'; WriteUs $Fixture
    $o2 = Status $WsMix
    Check ((Line $o2 'mod cy_hearthling_names ') -match ': ticked, subscribed, request none - ' -and (Line $o2 'mod stonehearth_expanded ') -match ', kept subscribed \(no row\)') "Hearthling Names is a row; the Expanded item is kept subscribed, no row ($(Line $o2 'mod cy_hearthling_names '); $(Line $o2 'mod stonehearth_expanded '))"
    $o = Run $WsMix @('mods', 'cy_hearthling_names', 'off'); $o2 = Status $WsMix
    Check ($runExit -eq 0 -and (Line $o2 'mod cy_hearthling_names ') -match ': unticked, subscribed, request unsubscribe') "unticking Hearthling Names asks the game to unsubscribe ($(Line $o2 'mod cy_hearthling_names '))"
    WriteUs $Fixture; IniReset '1'
    $o = Run $WsMix @('mods', 'stonehearth_expanded', 'off'); $o2 = Status $WsMix
    Check ($o -match '^usage: mods ' -and $o -notmatch 'stonehearth_expanded on\|off' -and (Requests $o2) -eq 'user_settings.json requests: none' -and (ReadUs) -ceq $Fixture) "the Expanded item cannot be switched off (no such option: usage, nothing written)"

    "== 1.1.1: the Expanded Workshop item, kept subscribed under the hood at every start"
    # not subscribed (a new install, or the player unsubscribed it in Steam): every start and the window ask again
    IniReset '1'; WriteUs $Fixture
    $o = Run $WsBare @('expanded'); $o2 = Status $WsBare
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: 3847844415=subscribe') "not subscribed: the start asks the game to subscribe to it ($(Requests $o2))"
    WriteUs $Fixture
    $o = Run $WsBare @('mods', 'defaults'); $o2 = Status $WsBare
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: 3847844415=subscribe') "still not subscribed later (the game cleared the key): the window asks again ($(Requests $o2))"
    WriteUs $Fixture
    $o = Run $WsBare @('expanded'); $o = Run $WsBare @('expanded'); $o2 = Status $WsBare
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: 3847844415=subscribe' -and (ReadUs) -match '"3847844415" : "subscribe"' -and ([regex]::Matches((ReadUs), '3847844415')).Count -eq 1) 'two starts in a row: one request, not two'
    # an unsubscribe written by hand into the file: replaced by subscribe (no way to keep it off)
    WriteUs $expectReq.Replace('"3766836432" : "subscribe"', '"3847844415" : "unsubscribe"')
    $o = Run $WsBare @('expanded'); $o2 = Status $WsBare
    Check ($runExit -eq 0 -and (Requests $o2) -match '3847844415=subscribe' -and (Requests $o2) -notmatch '3847844415=unsubscribe') "an unsubscribe in the file is replaced by subscribe ($(Requests $o2))"
    # subscribed: nothing asked
    IniReset '1'; WriteUs $Fixture
    $o = Run $WsNone @('expanded'); $o2 = Status $WsNone
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: none' -and (ReadUs) -ceq $Fixture) 'subscribed: nothing asked, the file untouched'
    WriteUs $Fixture

    "== at PLAY while ACE does not run, the ACE-only mods are switched off (the engine loads them anyway: Combat Expansion"
    "   then stops the game's UI); once ACE runs, only the ones the launcher switched off go back on"
    [IO.File]::WriteAllText($LocalCombatZip, 'fixture smod')                          # Combat Expansion twice: mods\ and the Workshop
    WsAdd $WsMix '3766836432' 'cy_build_expansion'; WsAdd $WsMix '3735200123' 'cy_weapon_expansion' $true; WsAdd $WsMix '3698635161' 'cy_followcam'
    # ACE switched off; Pet Expansion switched off by the player in the game's Mods screen
    $guardText = $aceOffText.Replace("`t`t`t`"archipelago`" : {", "`t`t`t`"cy_pet_expansion`" : {$CRLF`t`t`t`t`"enabled`" : false$CRLF`t`t`t},$CRLF`t`t`t`"archipelago`" : {")
    IniReset '1'; WriteUs $guardText; $before = ReadUs
    $o = Run $WsMix @('expanded'); $after = ReadUs; $o2 = Status $WsMix
    $offPaths = '/mods/steam_workshop/cy_build_expansion/enabled', '/mods/zip/cy_weapon_expansion/enabled', '/mods/steam_workshop/cy_weapon_expansion/enabled'
    Check ($runExit -eq 0 -and @($offPaths | Where-Object { (JsValue $after $_) -ne 'Boolean:False' }).Count -eq 0 -and (OthersSame $before $after $offPaths)) "PLAY with ACE off: Building (Workshop) and both copies of Combat (mods\ .smod, Workshop) switched off, every other value the same"
    Check ((JsValue $after '/mods/steam_workshop/cy_pet_expansion/enabled') -eq 'Boolean:False' -and $after -notmatch 'cy_followcam') 'Pet Expansion was off already (the player''s): left alone; Follow Camera (not ACE-only) untouched'
    Check ((IniGet 'ace_mods_turned_off') -eq 'steam_workshop:cy_build_expansion,zip:cy_weapon_expansion,steam_workshop:cy_weapon_expansion' -and (Line $o2 'switched off by the launcher') -eq 'switched off by the launcher (ACE did not run): steam_workshop:cy_build_expansion, zip:cy_weapon_expansion, steam_workshop:cy_weapon_expansion') "launcher.ini records which ones the launcher switched off ($(IniGet 'ace_mods_turned_off'))"
    Check (@('cy_build_expansion', 'cy_weapon_expansion', 'cy_pet_expansion' | Where-Object { (Line $o2 "mod $_ ") -notmatch ', greyed - ' }).Count -eq 0) 'the 3 ACE-only mods greyed out while ACE is off'
    $shaG = ShaOf $UsPath; $copiesG = @(Copies).Count
    $o = Run $WsMix @('expanded')
    Check ($runExit -eq 0 -and (ShaOf $UsPath) -eq $shaG -and @(Copies).Count -eq $copiesG -and (IniGet 'ace_mods_turned_off') -match 'zip:cy_weapon_expansion') 'the next PLAY without ACE: nothing more to write, the record kept'
    # ACE on again (the window writes its switch at once; the mods follow at PLAY)
    $o = Run $WsMix @('mods', 'ace', 'on')
    Check ($runExit -eq 0 -and (JsValue (ReadUs) '/mods/steam_workshop/stonehearth_ace/enabled') -eq 'Boolean:True' -and (JsValue (ReadUs) '/mods/zip/cy_weapon_expansion/enabled') -eq 'Boolean:False' -and (Line $o 'mod cy_weapon_expansion ') -notmatch 'greyed') 'ACE switched on: its switch written, the ACE-only mods no longer greyed, still off until PLAY'
    $before = ReadUs
    $o = Run $WsMix @('expanded'); $after = ReadUs
    Check ($runExit -eq 0 -and @($offPaths | Where-Object { (JsValue $after $_) -ne 'Boolean:True' }).Count -eq 0 -and (OthersSame $before $after $offPaths)) 'PLAY with ACE on: the 3 copies the launcher switched off are on again, nothing else changed'
    Check ((JsValue $after '/mods/steam_workshop/cy_pet_expansion/enabled') -eq 'Boolean:False' -and (IniGet 'ace_mods_turned_off') -eq '') 'Pet Expansion (switched off by the player) stays off; the record is cleared'
    $shaG = ShaOf $UsPath
    $o = Run $WsMix @('expanded')
    Check ($runExit -eq 0 -and (ShaOf $UsPath) -eq $shaG) 'the next PLAY with ACE: nothing to write'
    # ACE not installed at all (or only asked for): the same
    IniReset '1'; WriteUs $Fixture
    $o = Run $WsNone @('expanded')
    Check ($runExit -eq 0 -and (JsValue (ReadUs) '/mods/zip/cy_weapon_expansion/enabled') -eq 'Boolean:False' -and (IniGet 'ace_mods_turned_off') -eq 'zip:cy_weapon_expansion') 'ACE not installed: the mods\ copy of Combat Expansion switched off at PLAY'
    $o = Run $WsNone @('mods', 'ace', 'on'); $o = Run $WsNone @('expanded')
    Check ($runExit -eq 0 -and (JsValue (ReadUs) '/mods/zip/cy_weapon_expansion/enabled') -eq 'Boolean:False' -and (Requests (Status $WsNone)) -eq 'user_settings.json requests: 1577375188=subscribe') "ACE ticked but not installed yet (the game downloads it at this start): still off at this PLAY ($(Requests (Status $WsNone)))"
    $o = Run $WsMix @('expanded')
    Check ($runExit -eq 0 -and (JsValue (ReadUs) '/mods/zip/cy_weapon_expansion/enabled') -eq 'Boolean:True' -and (IniGet 'ace_mods_turned_off') -eq '') 'ACE installed and on at a later PLAY: back on'
    Remove-Item -LiteralPath $LocalCombatZip -Force
    WsRemove $WsMix '3766836432'; WsRemove $WsMix '3735200123'; WsRemove $WsMix '3698635161'

    "== nothing is written while the game runs (it writes the file back from memory): the change waits in launcher.ini"
    IniReset '1'; WriteUs $Fixture; $shaRun = ShaOf $UsPath; $copiesRun = @(Copies).Count
    $o = Run $WsMix @('mods', 'cy_build_expansion', 'on') @{ SHEXP_TEST_GAME_RUNNING = '1' }
    Check ($runExit -eq 0 -and $o -match '(?m)^held: The game is running\.' -and (ShaOf $UsPath) -eq $shaRun -and @(Copies).Count -eq $copiesRun) "a tick while the game runs: held, the file untouched, no copy ($(Line $o 'held: '))"
    Check ((IniGet 'workshop_pending') -eq '3766836432:subscribe' -and (Line $o 'mod cy_build_expansion ') -match 'ticked, not subscribed, request subscribe \(waiting\)') "the page shows it at once (waiting), kept in launcher.ini ($(IniGet 'workshop_pending'))"
    $o = Run $WsMix @('mods', 'ace', 'off') @{ SHEXP_TEST_GAME_RUNNING = '1' }
    Check ($o -match '(?m)^held: ' -and (ShaOf $UsPath) -eq $shaRun -and (IniGet 'ace_switch_pending') -eq 'off' -and (Line $o 'ace: ') -match 'off, switch waiting: off - Installed, switched off$') 'the ACE switch too'
    $o = Run $WsMix @('expanded') @{ SHEXP_TEST_GAME_RUNNING = '1' }
    Check ($runExit -eq 1 -and $o -match 'already running' -and (ShaOf $UsPath) -eq $shaRun) 'PLAY while it runs: refused before anything is written'
    $o = Run $WsMix @('mods', 'cy_build_expansion', 'on') @{ SHEXP_TEST_ELEVATED = '1' }
    Check ($o -match '(?m)^held: Running as administrator' -and (ShaOf $UsPath) -eq $shaRun) 'as administrator (security review M2): held too'
    $o = Run $WsMix @('expanded')
    $o2 = Status $WsMix
    Check ($runExit -eq 0 -and (Requests $o2) -eq 'user_settings.json requests: 3766836432=subscribe' -and (JsValue (ReadUs) '/mods/steam_workshop/stonehearth_ace/enabled') -eq 'Boolean:False' -and (IniGet 'workshop_pending') -eq '' -and (IniGet 'ace_switch_pending') -eq '') 'the game closed, the next start (PrepareStart) writes both, and the queue is empty'
    Check ((JsValue (ReadUs) '/mods/steam_workshop/cy_pet_expansion/enabled') -eq 'Boolean:False' -and (IniGet 'ace_mods_turned_off') -eq 'steam_workshop:cy_pet_expansion') 'the waiting ACE switch (off) counts at that PLAY: Pet Expansion (ACE only) switched off with it'

    "== the edit refuses what it cannot change safely, and puts the file back when the check after the write fails"
    IniReset '1'
    $refusals = @(
        @{ What = 'the key mods twice (which one does the game read?)'; Text = $Fixture.Replace("`t`"language`" : `"en`",", "`t`"language`" : `"en`",$CRLF`t`"mods`" : {},"); Args = @('mods', 'ace', 'off'); Re = 'has the key mods twice' },
        @{ What = 'not JSON'; Text = '{ "mods" : { '; Args = @('mods', 'cy_build_expansion', 'on'); Re = 'could not be read as the game''s settings' },
        @{ What = 'stonehearth_expanded_options not an object'; Text = $Fixture.Replace("`"stonehearth_expanded_options`" : {$CRLF`t`t`"speed_limit`" : 3,$CRLF`t`t`"Speed_Limit`" : 4$CRLF`t}", '"stonehearth_expanded_options" : 5'); Args = @('mods', 'cy_build_expansion', 'on'); Re = 'stonehearth_expanded_options is not an object' },
        @{ What = 'a JSON array, not an object'; Text = '[ 1, 2 ]'; Args = @('mods', 'cy_build_expansion', 'on'); Re = 'could not be read|does not hold a JSON object' })
    foreach ($r in $refusals) {
        WriteUs $r.Text; IniReset '1'; $shaR = ShaOf $UsPath; $copiesR = @(Copies).Count
        $o = Run $WsMix $r.Args
        Check ($runExit -eq 1 -and $o -match ('STOP: .*' + $r.Re) -and (ShaOf $UsPath) -eq $shaR -and @(Copies).Count -eq $copiesR -and ((IniGet 'workshop_pending') -ne '' -or (IniGet 'ace_switch_pending') -ne '')) "refused, nothing written, the change kept for the next try: $($r.What) ($(Line $o 'STOP: '))"
    }
    WriteUs $Fixture; IniReset '1'; Set-ItemProperty -LiteralPath $UsPath -Name IsReadOnly -Value $true
    $o = Run $WsMix @('mods', 'cy_build_expansion', 'on')
    Set-ItemProperty -LiteralPath $UsPath -Name IsReadOnly -Value $false
    Check ($runExit -eq 1 -and $o -match 'STOP: .*is read-only' -and (ReadUs) -ceq $Fixture) 'a read-only file: refused, untouched'
    $o = Run $WsMix @('expanded')
    Check ($runExit -eq 0 -and (Requests (Status $WsMix)) -eq 'user_settings.json requests: 3766836432=subscribe') 'the start after it writes what waited (a refusal never stops PLAY: it is shown, then tried again)'
    # the written bytes spoiled on purpose (dev builds: SHEXP_TEST_US_TAMPER): the check after the write must catch each
    foreach ($t in @(
            @{ How = 'add'; What = 'a key nobody asked for' },
            @{ How = 'other'; What = 'another key''s value (collect_analytics)' },
            @{ How = 'target'; What = 'the wanted value written wrong' },
            @{ How = 'case'; What = 'a key''s case (Brutal -> brutal: two "brutal" keys)' },
            @{ How = 'bom'; What = 'a byte order mark added' })) {
        WriteUs $Fixture; IniReset '1'; $shaT = ShaOf $UsPath; $namesT = @(Copies | ForEach-Object { $_.Name })
        $o = Run $WsMix @('mods', 'cy_weapon_expansion', 'on') @{ SHEXP_TEST_US_TAMPER = $t.How }
        $newest = @(Copies)[-1]
        Check ($runExit -eq 1 -and $o -match 'STOP: Changing .* went wrong \(.*\)\. The launcher put the file back as it was' -and (ShaOf $UsPath) -eq $shaT -and $namesT -notcontains $newest.Name -and (ShaOf $newest.FullName) -eq $shaT -and (IniGet 'workshop_pending') -eq '3735200123:subscribe' -and -not (Test-Path -LiteralPath "$ShDir\user_settings.json.shexp_new")) "spoiled write ($($t.What)): caught, the file put back from its copy, the request kept ($(Line $o 'STOP: '))"
    }
    WriteUs $Fixture; IniReset '1'
    $o = Run $WsMix @('mods', 'ace', 'off') @{ SHEXP_TEST_US_TAMPER = 'target' }
    Check ($runExit -eq 1 -and (ReadUs) -ceq $Fixture -and (IniGet 'ace_switch_pending') -eq 'off') 'the ACE switch written wrong: caught and put back too'
    # a missing file made wrong: removed again
    NoUs; IniReset '1'
    $o = Run $WsMix @('mods', 'cy_weapon_expansion', 'on') @{ SHEXP_TEST_US_TAMPER = 'add' }
    Check ($runExit -eq 1 -and -not (Test-Path -LiteralPath $UsPath)) 'a new file written wrong: removed again (no file, as before)'
    $o = Run $WsMix @('mods', 'write')
    Check ($runExit -eq 0 -and (Requests (Status $WsMix)) -eq 'user_settings.json requests: 3735200123=subscribe') 'mods write: what waited is written once the edit works'
    # old copies: the last 5 are kept
    Check (@(Copies).Count -eq 5) "the copies in stonehearth_expanded\backup: the last 5 kept ($(@(Copies).Count))"
} finally {
    # everything back as it was
    if (Test-Path -LiteralPath $UsPath) { Set-ItemProperty -LiteralPath $UsPath -Name IsReadOnly -Value $false }
    if ($null -ne $usSaved) { [IO.File]::WriteAllBytes($UsPath, $usSaved) } else { NoUs }
    if ($null -ne $iniSaved) { [IO.File]::WriteAllBytes($IniPath, $iniSaved) }
    foreach ($p in $LocalAceDir, $LocalAceZip, $LocalCombatZip) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force } }
    foreach ($c in Copies) { if ($copiesBefore -notcontains $c.Name) { Remove-Item -LiteralPath $c.FullName -Force } }
    if (Test-Path -LiteralPath "$ShDir\user_settings.json.shexp_new") { Remove-Item -LiteralPath "$ShDir\user_settings.json.shexp_new" -Force }
}
"workshop mods: $script:checks checks, $script:failed failed"
if ($script:failed -gt 0) { exit 1 }
