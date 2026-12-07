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
# The update notice (user 2026-12-06: "A new update is available with a link to the release page"): with an OLDER
# Expanded installed (Beta 4 and earlier: their launcher has no update check, and since beta 3 Steam's Play runs
# Expanded without the launcher) the installed copy runs and knows nothing newer, so this copy tells the player once per
# game start. Version, name and page come from launcher_check.js (one source).
function Get-JsVar([string] $name) { $m = [regex]::Match($js, "var $name = '([^']*)'"); if (-not $m.Success) { throw "launcher_check.js: no var $name" }; $m.Groups[1].Value }
$notice = @'
// The installed Expanded is older than this Workshop copy: "a new update is available", once per game start, on the
// title screen, never during a game. It reads the version the installed copy already asked the hook for (sessionStorage,
// no extra request), waits until the title screen has been up for 7 s (after the installed copy's own pop-up, if any:
// then nothing this start), one radiant:get_config. "Don't show again" is per version (user_settings.json
// stonehearth_expanded_update_notice). English only: the installed copy's texts do not know it.
window.App._shexpUpdateNotice = true;
(function() {
   var NEWEST = '@@NEWEST@@', NAME = '@@NAME@@', PAGE = '@@PAGE@@', KEY = 'stonehearth_expanded_update_notice';
   var parse = function(v) { var m = /^(\d+)\.(\d+)\.(\d+)(-[0-9A-Za-z.]+)?$/.exec(String(v || '')); return m ? [+m[1], +m[2], +m[3], m[4] || ''] : null; };
   var older = function(a, b) {   // is a older than b? a pre-release (1.0.0-beta4) is older than its release (1.0.0)
      var x = parse(a), y = parse(b), i;
      if (!x || !y) { return false; }
      for (i = 0; i < 3; i++) { if (x[i] !== y[i]) { return x[i] < y[i]; } }
      return x[3] !== '' && y[3] === '';
   };
   var stored = function(k) { try { return window.sessionStorage.getItem(k); } catch (e) { return null; } };
   var titleUp = function() { var t = $('#titlescreen'); return t.length > 0 && t.is(':visible') && t.width() > 0 && t.height() > 0; };
   var show = function(have) {
      var title = 'A new update of Stonehearth Expanded is available';
      var text = 'Stonehearth Expanded ' + NAME + ' is out (you have ' + have + '). Download it from the release page and ' +
                 'install it with its launcher.';
      var buttons = [{ label: 'Release page', click: function() { radiant.call('radiant:open_url_external', PAGE); } },
                     { label: 'Don\'t show again', click: function() { radiant.call('radiant:set_config', KEY, NEWEST); } },
                     { label: 'Continue' }];
      console.log('stonehearth_expanded: launcher check: U (installed ' + have + ', newest ' + NEWEST + ')');
      var container = App.shellView;
      if (!(App.StonehearthConfirmView && container && container.addView)) { return; }
      var v = container.addView(App.StonehearthConfirmView, { title: '', message: '', buttons: buttons });
      Ember.run.scheduleOnce('afterRender', v, function() {
         if (this.$()) { this.$('.title').first().text(title); this.$('p').first().text(text); this.$('#buttons').css({ 'white-space': 'normal' }); }
      });
   };
   if (stored('stonehearth_expanded_update_notice_shown') === '1') { return; }   // (a page reload in the same game process)
   var tries = 0;
   var poll = function() {
      if (!titleUp()) { if (++tries < 600) { setTimeout(poll, 1000); } return; }   // up to 10 minutes to the title screen
      setTimeout(function() {
         if (!titleUp() || stored('stonehearth_expanded_launcher_check_shown') === '1') { return; }   // left it / another pop-up
         var have = stored('stonehearth_expanded_version');
         if (!have || !older(have, NEWEST)) { return; }
         radiant.call('radiant:get_config', KEY).done(function(o) {
            var w = o && o[KEY];
            if (w === NEWEST || !titleUp()) { return; }
            try { window.sessionStorage.setItem('stonehearth_expanded_update_notice_shown', '1'); } catch (e) { }
            show(have);
         });
      }, 7000);
   };
   poll();
})();
'@
$newestVersion = Get-JsVar 'EXPECTS'; $releasePage = Get-JsVar 'DOWNLOAD'
$newestName = Get-JsVar 'DISPLAY'; if (-not $newestName) { $newestName = $newestVersion }   # (DISPLAY '' = the version)
$notice = $notice.Replace('@@NEWEST@@', $newestVersion).Replace('@@NAME@@', $newestName).Replace('@@PAGE@@', (Get-JsVar 'DOWNLOAD')).Replace("`r`n", "`n")
$want = [ordered]@{}
$want['ui\stonehearth_expanded_check.js'] = @"
// Stonehearth Expanded - Steam Workshop item: only the "needs its launcher" pop-up and the main-menu button.
// MADE by launcher\tools\make_workshop_item.ps1 from patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js: do not edit
// here. With the launcher installed (its patched app.js sets App._shexpBakedUi) this copy does nothing: the launcher's
// own copy, baked into stonehearth.smod, handles the pop-ups, the ready signal and the link - except the update notice
// below, when that install is older than this copy.
if (!(window.App && window.App._shexpBakedUi)) {
$js} else if (!window.App._shexpUpdateNotice) {
$notice}

"@
# README.txt ships IN the item (user 2026-12-06): the project link and the current version, so every release changes the
# item even when the scripts do not, and players who open the mod folder see what it is
$want['README.txt'] = @"
Stonehearth Expanded - Steam Workshop item
Version: $newestName ($newestVersion)

Stonehearth Expanded makes Stonehearth faster and lighter on memory, and fixes many bugs of the base game and of ACE.
It is a separate download with its own launcher:
  Project page:  https://github.com/cybermp4/stonehearth_expanded
  Download:      $releasePage

This Workshop item is only a reminder:
- Stonehearth Expanded not installed: a short message on the title screen and a "Get Stonehearth Expanded" button
  under Mods, both to the download page.
- An older Stonehearth Expanded installed: a message that version $newestName is out, with a link to the release page.
- This version or a newer one installed: it does nothing, and you can unsubscribe from it.
Each message has a "Don't show again" button.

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
4. For an update: run make_workshop_item.ps1 again (it copies the current pop-up script and writes the version into
   README.txt, so every release changes the item), then upload again, after the GitHub release is out.
   The Nexus link goes into LINKS in patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js (one place).

'@
$want['..\workshop_description.txt'] = @'
[h1]Stonehearth Expanded 1.0[/h1]
Stonehearth Expanded makes Stonehearth run faster and use less memory, and fixes many bugs and memory leaks of the base game and of Stonehearth ACE. It works with and without ACE, and your saves stay compatible with the base game.

[h2]Highlights[/h2]
[list]
[*][b]Faster:[/b] our test towns ran 27-32 % faster than the base game (200 hearthlings at 4x: 3.15x instead of 2.39x).
[*][b]Less memory:[/b] 2.9-4.5 GB less in those towns, and many memory leaks fixed.
[*][b]Faster loading:[/b] a big save loads in about 40 seconds instead of 2 minutes.
[*][b]Fewer problems:[/b] dozens of crashes, script errors and stuck states fixed: stuck buildings, ignored move orders, items dropped on the ground, music that goes silent and more.
[*][b]New options:[/b] ranged kiting, compact command buttons, a building template grid, hearthling names on Left Alt, a chat sound and emojis, and on / off rows for the Building, Combat and Pet Expansion and Improved Follow Camera mods.
[*][b]Modern interface:[/b] an up-to-date browser for the game's UI, plus Discord status and invites.
[/list]

[h2]Get Stonehearth Expanded[/h2]
[url=https://github.com/cybermp4/stonehearth_expanded/releases]github.com/cybermp4/stonehearth_expanded/releases[/url]
Download the setup (or the zip) and run it, press INSTALL, then PLAY. It installs into your Stonehearth folder and backs up your saves first; Settings -> Uninstall puts every game file back. Windows 10 or 11, 64-bit.

[h2]What this Workshop item does[/h2]
[b]This Workshop item is only a reminder.[/b] Most of Stonehearth Expanded's work happens in the game's program files, which a Workshop mod cannot change, so it is a separate download with its own small launcher. This item shows a short message on the title screen and a "Get Stonehearth Expanded" button under Mods when the launcher is not installed, both to the download page. With an older version installed, it says that a new version is out. Once the current version is installed, this item stays silent, and you can unsubscribe from it.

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
