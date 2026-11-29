# launcher\tools\make_workshop_item.ps1 - builds the Steam Workshop item folder packaging\workshop\stonehearth_expanded\
# from the one source of the pop-up (user's Workshop plan, coordinator 2026-11-22): the Workshop item is ONLY the
# "Stonehearth Expanded needs its launcher" pop-up and the menu button; no fixes ship on the Workshop (a Workshop copy next
# to a launcher install would clash).
#  - ui\stonehearth_expanded_check.js = patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js inside a stand-down:
#    when the launcher's patched app.js is loaded (App._shexpBakedUi) the launcher's own, newer copy (baked into
#    stonehearth.smod) does everything (pop-ups B / C, the ready signal, the link) and this one does nothing. Its file
#    name differs from launcher_check.js on purpose: app.js skips its baked copy when a mod lists a file of the SAME name.
#  - manifest.json: namespace stonehearth_expanded (the folder name), info.version 3 (the manifest format), the script.
#  - ..\workshop_description.txt (next to the folder, NOT in it: it would ship to every player): the Workshop page text
#    (Steam's BBCode); ..\README_upload.txt: how the user uploads it (the game's own uploader, steam_uploads\).
# -Check: only compare the folder with what would be built (offline_test / release; exit 1 on any difference).
#   powershell -File launcher\tools\make_workshop_item.ps1 [-Check]
param([switch] $Check)
$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$Src = "$Repo\patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js"
$Out = "$Repo\packaging\workshop\stonehearth_expanded"
$utf8 = New-Object Text.UTF8Encoding($false)
$js = [IO.File]::ReadAllText($Src).Replace("`r`n", "`n")
$want = [ordered]@{}
$want['ui\stonehearth_expanded_check.js'] = @"
// Stonehearth Expanded - Steam Workshop item: only the "needs its launcher" pop-up and the main-menu button.
// MADE by launcher\tools\make_workshop_item.ps1 from patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js: do not edit
// here. With the launcher installed (its patched app.js sets App._shexpBakedUi) this copy does nothing: the launcher's
// own copy, baked into stonehearth.smod, handles the pop-ups, the ready signal and the link.
if (!(window.App && window.App._shexpBakedUi)) {
$js}

"@
$want['manifest.json'] = @'
{
   "info": {
      "name": "Stonehearth Expanded",
      "namespace": "stonehearth_expanded",
      "version": 3
   },
   "ui": {
      "js": [
         "file(ui/stonehearth_expanded_check.js)"
      ]
   }
}

'@
$want['..\README_upload.txt'] = @'
Stonehearth Expanded - the Steam Workshop item (made by launcher\tools\make_workshop_item.ps1; nothing is published by it)

What it is: ONLY the title-screen pop-up "Stonehearth Expanded needs its launcher" and the main-menu button, for players
who subscribe without the launcher. With the launcher installed it does nothing (the launcher's own copy, baked into
stonehearth.smod, takes over). No fixes ship on the Workshop: the ACE fixes (stonehearth_expanded_ace) come with the
launcher's payload.

To upload (the user, when ready):
1. Copy the folder stonehearth_expanded\ (only that folder) into <Stonehearth>\steam_uploads\stonehearth_expanded\.
2. Upload it with the game's own Workshop uploader (Mods screen), as for the other Workshop items.
3. Title: Stonehearth Expanded. Description: workshop_description.txt (Steam BBCode). A preview image is not made
   here: choose one (no Radiant artwork unless that is fine for you).
4. For an update: run make_workshop_item.ps1 again (it copies the current pop-up script), then upload again.
   The Nexus link goes into LINKS in patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js (one place).

'@
$want['..\workshop_description.txt'] = @'
[h1]Stonehearth Expanded[/h1]
Stonehearth Expanded makes Stonehearth faster and lighter on memory, and fixes many bugs of the base game and of ACE.

[b]This Workshop item is only a reminder.[/b] Stonehearth Expanded is a separate download with its own small launcher,
because most of its work happens in the game's program files, which a Workshop mod cannot change. This item shows a
short message on the title screen and a "Get Stonehearth Expanded" button under Mods when the launcher is not installed, both to the download page. Once the
launcher is installed, this item stays silent, and you can unsubscribe from it.

[h2]Get Stonehearth Expanded[/h2]
[url=https://github.com/cybermp4/stonehearth_expanded]github.com/cybermp4/stonehearth_expanded[/url]
Download the zip, unzip it anywhere and run StonehearthExpanded.exe. It installs into your Stonehearth folder, and its
uninstall puts every game file back to stock.

[h2]Notes[/h2]
[list]
[*]The message can be turned off with its "Don't show again" button.
[*]If you have the launcher and chose "Play without Expanded", the message appears too: that start is the game without Stonehearth Expanded (your other mods still load).
[*]Not affiliated with or endorsed by Radiant Entertainment or Riot Games.
[/list]

'@
$bad = 0
foreach ($k in $want.Keys) {
    $p = Join-Path $Out $k; $text = $want[$k].Replace("`r`n", "`n")
    if ($Check) {
        if (-not (Test-Path -LiteralPath $p) -or [IO.File]::ReadAllText($p).Replace("`r`n", "`n") -ne $text) { $bad++; "DIFFERS: $k (run make_workshop_item.ps1)" } else { "ok   $k" }
    } else {
        [void][IO.Directory]::CreateDirectory((Split-Path $p)); [IO.File]::WriteAllText($p, $text, $utf8); "made $k"
    }
}
$extra = @(Get-ChildItem -LiteralPath $Out -Recurse -File -ErrorAction SilentlyContinue | Where-Object { -not $want.Contains($_.FullName.Substring($Out.Length + 1)) -and $_.Name -ne 'preview.png' })
foreach ($x in $extra) { $bad++; "EXTRA file (not made by this script): $($x.FullName.Substring($Out.Length + 1))" }
# the manifest format (tools\check_manifests.ps1 rules): info.version 3, namespace = the folder name, the listed script exists
$mf = [IO.File]::ReadAllText("$Out\manifest.json")
if ($mf -notmatch '"info"\s*:\s*\{[^}]*?"version"\s*:\s*3\b') { $bad++; 'manifest: info.version is not 3' }
if ($mf -notmatch '"namespace"\s*:\s*"stonehearth_expanded"') { $bad++; 'manifest: namespace is not the folder name stonehearth_expanded' }
foreach ($m in [regex]::Matches($mf, 'file\(([^)]+)\)')) { if (-not (Test-Path -LiteralPath (Join-Path $Out $m.Groups[1].Value))) { $bad++; "manifest lists a missing file: $($m.Groups[1].Value)" } }
if ($bad) { "$bad problem(s)"; exit 1 } else { 'workshop item ok: ' + $Out }
