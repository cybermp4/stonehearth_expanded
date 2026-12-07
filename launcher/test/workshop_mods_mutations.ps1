# launcher\test\workshop_mods_mutations.ps1 - do the Settings -> Mods tests catch a broken launcher? Builds the launcher
# once per mutation (one deliberate bug, a plain text replacement in a copy of launcher\src) into -Work, runs
# workshop_mods_test.ps1 with that build against an installed fixture game, and says per mutation CAUGHT (checks
# failed) or MISSED. A control build without a mutation must pass. Dev builds only (the tests' SHEXP_TEST_* fixtures).
#   powershell -File launcher\test\workshop_mods_mutations.ps1 -Game <installed fixture game> -Work <scratch dir> [-Only <name>[,<name>...]]
# -Game: offline_test.ps1's $Work\game after a run (installed; workshop_mods_test.ps1 puts back what it changes).
# Run at below-normal priority, and only when the game slot is free (one build per mutation).
param([Parameter(Mandatory)] [string] $Game,
      [Parameter(Mandatory)] [string] $Work,
      [string] $Only = '')
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
function Norm([string] $p) { $f = [IO.Path]::GetFullPath($p).TrimEnd('\'); if ($f.EndsWith(':')) { $f += '\' }; $f }
$Game = Norm $Game; $Work = Norm $Work
. "$PSScriptRoot\dev_local.ps1"; Assert-NotProtected @($Game, $Work)
if ($Work.StartsWith($Repo + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "-Work must be outside the repository ($Repo)" }

# file, the exact text (found exactly once), its replacement, and what the bug means
$Mutations = @(
    @{ Name = 'no-check-after-write'; File = 'UserSettings.cs'; Old = 'Verify(before, existed, File.ReadAllBytes(us), changes);'; New = '/* mutation */'; Why = 'the read-back check after the write skipped' },
    @{ Name = 'duplicate-key-ignored'; File = 'UserSettings.cs'; Old = 'if (ms.Count > 1) throw new StopException(L.F("us.duplicate"'; New = 'if (false) throw new StopException(L.F("us.duplicate"'; Why = 'a key twice on the path: the first one changed' },
    @{ Name = 'no-copy-first'; File = 'UserSettings.cs'; Old = 'try { Fs.Copy(us, copy); if (!Hash.Eq(Hash.Sha256File(copy), Hash.Sha256(before)))'; New = 'try { if (false && !Hash.Eq(Hash.Sha256File(copy), Hash.Sha256(before)))'; Why = 'no copy before the write' },
    @{ Name = 'spaces-not-tabs'; File = 'UserSettings.cs'; Old = 'string unit = "\t", sep = " : ";'; New = 'string unit = "  ", sep = ": ";'; Why = 'a new file not in the game''s layout' },
    @{ Name = 'written-while-running'; File = 'WorkshopMods.cs'; Old = 'if (m.GameRunning()) { w.Held = HeldRunningText;'; New = 'if (false) { w.Held = HeldRunningText;'; Why = 'user_settings.json written while the game runs' },
    @{ Name = 'defaults-every-start'; File = 'WorkshopMods.cs'; Old = 'm.S.WorkshopDefaultsOffered = true; m.S.Save();'; New = 'm.S.Save();'; Why = 'the defaults offered again at every start' },
    @{ Name = 'defaults-ignore-ace'; File = 'WorkshopMods.cs'; Old = 'bool aceOn = v.Ace.Info.Installed;   // (on now)'; New = 'bool aceOn = true;'; Why = 'the ACE-only mods asked for without ACE' },
    @{ Name = 'ace-default-off'; File = 'WorkshopMods.cs'; Old = 'm.S.AceSwitchPending = "on"; aceWhat ='; New = 'aceWhat ='; Why = 'an installed ACE that is switched off is not switched on by the first-start defaults' },
    @{ Name = 'ace-no-default-subscribe'; File = 'WorkshopMods.cs'; Old = 'm.S.AceSubscribeAtPlay = true; aceWhat ='; New = 'aceWhat ='; Why = 'ACE not installed: never asked for by default' },
    @{ Name = 'ace-subscribe-at-window'; File = 'WorkshopMods.cs'; Old = 'bool aceAtPlay = atPlay && m.S.AceSubscribeAtPlay;'; New = 'bool aceAtPlay = m.S.AceSubscribeAtPlay;'; Why = 'ACE''s default subscribe (453 MB) written when the window opens, not at PLAY' },
    @{ Name = 'no-unsubscribes-too'; File = 'WorkshopMods.cs'; Old = 'm.S.AceSwitchPending = on ? "on" : "off";'; New = 'm.S.AceSwitchPending = on ? "on" : "off"; if (!on && a.FromWorkshop) Enqueue(m.S, Ace.Id, Unsubscribe);'; Why = 'the question answered No still unsubscribes ACE' },
    @{ Name = 'yes-does-not-unsubscribe'; File = 'WorkshopMods.cs'; Old = 'Enqueue(m.S, Ace.Id, Unsubscribe); m.S.Save();'; New = 'm.S.Save();'; Why = 'the question answered Yes only switches ACE off' },
    @{ Name = 'greyed-still-changes'; File = 'WorkshopMods.cs'; Old = 'if (v.Greyed) {'; New = 'if (false) {'; Why = 'an ACE-only mod changed while ACE is off (its checkbox greyed out)' },
    @{ Name = 'no-ace-only-guard'; File = 'WorkshopMods.cs'; Old = 'turnedOff = AceOnlyGuard(m, aceRuns, changes, w.What);'; New = 'turnedOff = TurnedOff(m.S);'; Why = 'the ACE-only mods left on at a PLAY without ACE (Combat Expansion stops the game''s UI)' },
    @{ Name = 'guard-one-copy'; File = 'WorkshopMods.cs'; Old = 'foreach (var src in InstalledSources(m.Game, mod)) {'; New = 'foreach (var src in InstalledSources(m.Game, mod).Take(1)) {'; Why = 'only the first copy of an ACE-only mod switched off' },
    @{ Name = 'guard-ignores-waiting-switch'; File = 'WorkshopMods.cs'; Old = 'bool aceRuns = info.Installed && (sw == "on" || (sw != "off" && info.Enabled));'; New = 'bool aceRuns = info.Installed && info.Enabled;'; Why = 'the ACE switch written at the same PLAY not counted' },
    @{ Name = 'guard-turns-all-back-on'; File = 'WorkshopMods.cs'; Old = 'foreach (var key in rec) {'; New = 'foreach (var key in rec.Concat(Mods.Where(x => x.NeedsAce).SelectMany(x => InstalledSources(m.Game, x).Select(s => s + ":" + x.Name))).Distinct().ToList()) {'; Why = 'ACE on again: also a mod the player switched off goes back on' },
    @{ Name = 'guard-forgets-record'; File = 'WorkshopMods.cs'; Old = 'if (turnedOff != null) m.S.AceModsTurnedOff = string.Join(",", turnedOff);'; New = '/* mutation */'; Why = 'what the launcher switched off is not recorded (never back on)' },
    @{ Name = 'defaults-over-request'; File = 'WorkshopMods.cs'; Old = 'if (mv.Subscribed || mv.Request != null) continue;'; New = 'if (mv.Subscribed) continue;'; Why = 'a default over a request already there' },
    @{ Name = 'ace-switch-one-copy'; File = 'WorkshopMods.cs'; Old = 'foreach (var src in info.Sources) {'; New = 'foreach (var src in info.Sources.Take(1)) {'; Why = 'the ACE switch written for the first copy only' },
    @{ Name = 'untick-pending-unsubscribes'; File = 'WorkshopMods.cs'; Old = 'Enqueue(m.S, mod.Id, req ?? Clear);'; New = 'Enqueue(m.S, mod.Id, req ?? (want ? Subscribe : Unsubscribe));'; Why = 'taking a pending request back writes the opposite one' },
    @{ Name = 'local-source-key'; File = 'Manager.cs'; Old = 'srcs.Add("directory");'; New = 'srcs.Add("local");'; Why = 'a local ACE under "local" (the key before 1.0), which the game never reads' })
if ($Only) { $onlyNames = @($Only.Split(',') | ForEach-Object { $_.Trim() }); $Mutations = @($Mutations | Where-Object { $onlyNames -contains $_.Name }); if ($Mutations.Count -ne $onlyNames.Count) { throw "no mutation of that name in: $Only" } }

# a build tree outside the repo: launcher\{build.cmd, src, tools, lang, dev_local.ini} + the 2 assets build.cmd embeds
$Tree = "$Work\tree"
if (Test-Path -LiteralPath $Tree) { Remove-Item -LiteralPath $Tree -Recurse -Force }
foreach ($d in 'launcher\src', 'launcher\tools', 'launcher\lang', 'assets\launcher', 'assets\logo') { [void][IO.Directory]::CreateDirectory("$Tree\$d") }
Copy-Item "$Repo\launcher\build.cmd", "$Repo\launcher\dev_local.ini" "$Tree\launcher\"
Copy-Item "$Repo\launcher\src\*" "$Tree\launcher\src\"; Copy-Item "$Repo\launcher\tools\*" "$Tree\launcher\tools\"; Copy-Item "$Repo\launcher\lang\*" "$Tree\launcher\lang\"
Copy-Item "$Repo\assets\launcher\banner_town.jpg" "$Tree\assets\launcher\"; Copy-Item "$Repo\assets\logo\stonehearth_expanded.ico" "$Tree\assets\logo\"
$Original = @{}; foreach ($f in 'UserSettings.cs', 'WorkshopMods.cs', 'Manager.cs') { $Original[$f] = [IO.File]::ReadAllText("$Repo\launcher\src\$f") }
$Utf8 = New-Object Text.UTF8Encoding $false

function Build([string] $label) {
    $log = "$Work\build_$label.txt"
    # (cmd /c "<whole line>": the outer quotes keep the quoted paths inside intact)
    $p = Start-Process -FilePath cmd.exe -ArgumentList "/c `"`"$Tree\launcher\build.cmd`" > `"$log`" 2>&1`"" -PassThru -WindowStyle Hidden
    try { $p.PriorityClass = 'BelowNormal' } catch { }
    $p.WaitForExit()
    if ($p.ExitCode -ne 0) { throw "the $label build failed: $(Get-Content $log -Tail 5 | Out-String)" }
    return "$Tree\launcher\build\StonehearthExpanded.exe"
}
function TestWith([string] $exe, [string] $label) {
    $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\workshop_mods_test.ps1" -Game $Game -Work "$Work\run_$label" -Exe $exe 2>&1 | ForEach-Object { "$_" }
    [IO.File]::WriteAllLines("$Work\test_$label.txt", [string[]]$out)
    $last = @($out | Where-Object { $_ -match '^workshop mods: ' })
    $fails = @($out | Where-Object { $_ -match '^FAIL  ' })
    return @{ Last = $(if ($last.Count) { $last[-1] } else { '(no summary line: the script stopped)' }); Fails = $fails }
}

$results = @()
"== control: the build without a mutation"
foreach ($f in $Original.Keys) { [IO.File]::WriteAllText("$Tree\launcher\src\$f", $Original[$f], $Utf8) }
$r = TestWith (Build 'control') 'control'
$controlOk = $r.Last -match ', 0 failed$'
"$(if ($controlOk) { 'OK     ' } else { 'BROKEN ' }) control: $($r.Last)"
if (-not $controlOk) { $r.Fails | Select-Object -First 5 | ForEach-Object { "    $_" }; throw 'the control build fails the tests: mutations would prove nothing' }
foreach ($mu in $Mutations) {
    foreach ($f in $Original.Keys) { [IO.File]::WriteAllText("$Tree\launcher\src\$f", $Original[$f], $Utf8) }
    $src = $Original[$mu.File]
    $at = $src.IndexOf($mu.Old, [StringComparison]::Ordinal)
    if ($at -lt 0 -or $src.IndexOf($mu.Old, $at + 1, [StringComparison]::Ordinal) -ge 0) { "SKIP    $($mu.Name): its text is not in $($mu.File) exactly once (the code changed: update the mutation)"; $results += 'skip'; continue }
    [IO.File]::WriteAllText("$Tree\launcher\src\$($mu.File)", $src.Substring(0, $at) + $mu.New + $src.Substring($at + $mu.Old.Length), $Utf8)
    $r = TestWith (Build $mu.Name) $mu.Name
    $caught = $r.Fails.Count -gt 0 -or $r.Last -notmatch ', 0 failed$'
    "$(if ($caught) { 'CAUGHT ' } else { 'MISSED ' }) $($mu.Name) ($($mu.Why)): $($r.Last)"
    $r.Fails | Select-Object -First 2 | ForEach-Object { "    $_" }
    $results += $(if ($caught) { 'caught' } else { 'missed' })
}
foreach ($f in $Original.Keys) { [IO.File]::WriteAllText("$Tree\launcher\src\$f", $Original[$f], $Utf8) }
$nCaught = @($results | Where-Object { $_ -eq 'caught' }).Count; $nMissed = @($results | Where-Object { $_ -eq 'missed' }).Count; $nSkip = @($results | Where-Object { $_ -eq 'skip' }).Count
"mutations: $($results.Count), caught $nCaught, missed $nMissed, skipped $nSkip"
if ($nMissed -gt 0 -or $nSkip -gt 0) { exit 1 }
