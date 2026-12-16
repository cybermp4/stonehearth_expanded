# launcher\tools\make_workshop_item.ps1 - builds the Steam Workshop item folder packaging\workshop\stonehearth_expanded\
# from the one source of the pop-up (user's Workshop plan, coordinator 2026-11-22): the Workshop item is ONLY the
# "Stonehearth Expanded needs its launcher" pop-up and the menu button; no fixes ship on the Workshop (a Workshop copy next
# to a launcher install would clash).
#  - ui\stonehearth_expanded_check.js = patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js inside a stand-down:
#    when the launcher's patched app.js is loaded (App._shexpBakedUi) the launcher's own, newer copy (baked into
#    stonehearth.smod) does everything (pop-ups B / C, the ready signal, the link) and this one does nothing. Its file
#    name differs from launcher_check.js on purpose: app.js skips its baked copy when a mod lists a file of the SAME name.
#  - manifest.json: namespace stonehearth_expanded (the folder name), info.version 3 (the manifest format), the script. steam_file_id = the
#    published Workshop item (as in the user's upload folder), so an upload updates that item (2026-12-15).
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
- This version or a newer one installed: it does nothing. The launcher keeps you subscribed, so the next update's reminder reaches you.
Each message has a "Don't show again" button.

"@
$want['manifest.json'] = @'
{
   "info": {
      "name": "Stonehearth Expanded",
      "namespace": "stonehearth_expanded",
      "version": 3,
      "steam_file_id": "3847844415"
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
   Nexus Mods page: nexus_description.txt (Nexus BBCode), made from the same text, with Nexus install steps.
4. For an update: run make_workshop_item.ps1 again (it copies the current pop-up script and writes the version into
   README.txt, so every release changes the item), then upload again, after the GitHub release is out.
   The Nexus link goes into LINKS in patches\smod_new\stonehearth\ui\stonehearth_expanded\launcher_check.js (one place).

'@
$want['..\workshop_description.txt'] = @'
[h1]Stonehearth Expanded 1.1.3[/h1]
Stonehearth Expanded makes Stonehearth run faster, stutter less, use less memory and load quicker, and fixes many bugs, crashes and memory leaks of the base game and of Stonehearth ACE. It works with and without ACE, and your saves stay compatible with the base game.

[b]Subscribing to this item does not install Stonehearth Expanded.[/b] Most of its work happens in the game's program files, which a Workshop mod cannot change, so it is a separate download with its own small launcher: [url=https://github.com/cybermp4/stonehearth_expanded/releases]get it on GitHub[/url].

[h2]Highlights[/h2]
[list]
[*][b]Higher frame rate (new in 1.1):[/b] about 80 frames per second instead of the base game's 65 in a 200-hearthling town, 120 instead of 80 in a 100-hearthling town.
[*][b]Faster:[/b] our test towns ran 26-32 % faster than the base game.
[*][b]Smoother:[/b] at least 30 % fewer stuttering frames in a 200-hearthling town, almost none left in a 100-hearthling town.
[*][b]Less memory:[/b] 3.1-4.7 GB less in those towns, and many memory leaks fixed.
[*][b]Updates itself:[/b] the launcher downloads and installs new releases for you.
[*][b]Faster loading:[/b] a big save loads in about 40 seconds instead of 2 minutes.
[*][b]Fewer problems:[/b] no more black screen at start-up, and dozens of crashes and stuck states fixed.
[*][b]Modern interface:[/b] an up-to-date browser for the game's UI, new graphics options, Discord status and invites.
[/list]

[h2]Measured against the base game[/h2]
Same PC, same saves, ACE on, 15 minutes each. Your numbers depend on your PC and your town.
[table]
[tr][th] [/th][th]Base game[/th][th]Stonehearth Expanded[/th][/tr]
[tr][td]200 hearthlings at speed 1: frames per second[/td][td]65[/td][td]80 (23 % more)[/td][/tr]
[tr][td]100 hearthlings at speed 1: frames per second[/td][td]80[/td][td]120 (50 % more)[/td][/tr]
[tr][td]200 hearthlings at 4x: speed reached[/td][td]2.39x[/td][td]3.16x (32 % faster)[/td][/tr]
[tr][td]200 hearthlings: frames under 15 fps[/td][td]21.8 %[/td][td]11.9 %[/td][/tr]
[tr][td]200 hearthlings: memory used[/td][td]11.2 GB[/td][td]6.5 GB[/td][/tr]
[tr][td]100 hearthlings at 1x: speed reached[/td][td]0.77x[/td][td]0.97x (26 % faster)[/td][/tr]
[tr][td]100 hearthlings: frames under 15 fps[/td][td]20.6 %[/td][td]1.1 %[/td][/tr]
[tr][td]100 hearthlings: memory used[/td][td]8.7 GB[/td][td]5.5 GB[/td][/tr]
[/table]
Frame rates measured with 1.1.2, the rest with 1.1.1. The big town's stuttering varies from run to run (another run: 13.7 %).

[h2]Bug fixes[/h2]
[list]
[*][b]Crashes:[/b] engine crashes while building and in long sessions, the black screen at start-up, and (new in 1.1.2) one script error in a hearthling's task no longer closes the game.
[*][b]Crafters:[/b] they no longer give up on an ingredient while busy elsewhere, build a ladder to ingredients nobody can reach, show "stuck" with the reason instead of "idle", and try a stuck order again as soon as they can.
[*][b]Carrying:[/b] hearthlings no longer drop what they carry on the way to a task; backpacks are unloaded into storage, not onto the ground.
[*][b]Building:[/b] walls with tall door or window holes, digs that stopped until you loaded the save again, and cancelled furniture no longer stall a building; the ground comes back as soon as you remove one (new in 1.1.3).
[*][b]Combat:[/b] move orders work in big towns, soldiers can rescue downed hearthlings again, chases follow enemies round corners, and with ACE ranged units back away again.
[*][b]Sound:[/b] music no longer goes silent in long or busy sessions.
[*][b]Interface:[/b] the black screen after Load Game, windows dragged off the screen and pop-ups that stayed open (both new in 1.1.2), the Mods screen's "Open folder" button, empty crafter windows.
[*][b]Memory leaks[/b] in the engine, the game's scripts and the interface (sleep alarms, building templates, ACE windows and more).
[*][b]ACE:[/b] script errors, stuck quests, hauling, the Firstbloom egg hunt, healers, and soldiers going back to bed in a loop.
[/list]
Everything is listed in the [url=https://github.com/cybermp4/stonehearth_expanded/releases]release notes[/url].

[h2]New options[/h2]
In the game's Settings, Gameplay tab, "Stonehearth Expanded" block; each one can be switched on or off:
[list]
[*][b]Expanded's Ranged Kiting:[/b] ranged units finish stepping back from a close enemy, then shoot again.
[*][b]Leftover animals leave:[/b] hunt animals nobody hunted leave after a day.
[*][b]Compact command buttons[/b] for hearthlings with many commands.
[*][b]Template grid with folders[/b] for building templates.
[*][b]Chat sound and emojis[/b] in multiplayer.
[*][b]On / off rows[/b] for the Building, Combat and Pet Expansion and Improved Follow Camera Workshop mods, and for the Left Alt names.
[*][b]Unreachable storage warning[/b] (off until you turn it on).
[/list]
Also new: tap [b]Left Alt[/b] to show your hearthlings' names, a [b]Refresh[/b] button on the Mods screen, and a choice of script memory manager for PCs with 16 GB or more (System tab).

[h2]The launcher[/h2]
[list]
[*]Installs and updates with one button, and backs up your saves first.
[*]Opens from Steam's own Play button too, without any setup (new in 1.1.2).
[*][b]Uninstall[/b] puts every game file back, byte for byte.
[*][b]Play without Expanded[/b] starts the base game (your other mods still load).
[*][b]Updates itself[/b] (from 1.1.1 on): UPDATE downloads the new release from GitHub, checks it, backs up your saves and installs it.
[*]Subscribes you to the [b]Hearthling Names[/b] Workshop mod once (Settings, Mods: untick it to unsubscribe).
[*]Writes a bug report for you.
[*]In English or Russian.
[/list]

[h2]Works with[/h2]
[list]
[*][b]ACE[/b] (optional): the current Workshop version is supported.
[*][b]AOC (All Of The Compute):[/b] both can be installed together. When both fix the same bug, ours runs and AOC's steps aside by itself; AOC's settings are never changed and its other fixes keep running. There is nothing to set. This is still a work in progress ([url=https://github.com/cybermp4/stonehearth_expanded/issues/11]what's next[/url]).
[*][b]Other mods[/b], and [b]multiplayer[/b] (for gameplay options, the host's settings count).
[*][b]Your saves[/b] stay compatible with the base game.
[*][b]Translation mods:[/b] all of Stonehearth Expanded's in-game texts are in one file, so a translation mod can translate them too ([url=https://github.com/cybermp4/stonehearth_expanded/blob/public/docs/translating.md]translator's guide[/url]).
[/list]

[h2]Get Stonehearth Expanded[/h2]
[olist]
[*]Download the setup (or the zip) from [url=https://github.com/cybermp4/stonehearth_expanded/releases]github.com/cybermp4/stonehearth_expanded/releases[/url] and run it.
[*]Press [b]INSTALL[/b]. Your saves are backed up first.
[*]Press [b]PLAY[/b].
[/olist]
You need Windows 10 or 11 (64-bit) and Stonehearth from Steam. The files are not code-signed yet, so Windows may warn: click "More info", then "Run anyway".

[h2]What this Workshop item does[/h2]
It is only a reminder. Without the launcher, it shows a short message on the title screen and a "Get Stonehearth Expanded" button under Mods, both to the download page ("Don't show again" turns the message off). With an older version installed, it says that a new version is out. Once the current version is installed, it stays silent; the launcher keeps it subscribed, so the next update's reminder reaches you.
If you chose "Play without Expanded" in the launcher, the message appears too: that start is the game without Stonehearth Expanded.

[h2]Problems and ideas[/h2]
Press [b]Bug report[/b] in the launcher, then post it on [url=https://github.com/cybermp4/stonehearth_expanded/issues]GitHub[/url] or on our [url=https://discord.com/invite/GmRGnuyyxT]Discord[/url].

Not affiliated with or endorsed by Radiant Entertainment or Riot Games. Stonehearth Expanded is a standalone project, not affiliated with ACE (Authorized Community Expansion) or its team.
'@
# ..\nexus_description.txt: the Nexus Mods page text, made FROM the Workshop text above so the two never drift apart.
# Nexus BBCode has no [h1]/[h2]/[table]/[olist]: headings become [size], the table a list; the Workshop-only parts
# (the subscribe note, the install steps, "What this Workshop item does") are swapped. A swap whose anchor is gone throws.
function ConvertTo-NexusText([string] $steam) {
    $arrow = [string][char]0x2192
    $t = $steam.Replace("`r`n", "`n")
    function Set-Section([string] $s, [string] $pattern, [string] $with) {
        $rx = New-Object Text.RegularExpressions.Regex($pattern, 'Singleline')
        if (-not $rx.IsMatch($s)) { throw "nexus text: no match for $pattern (the Workshop text changed: update ConvertTo-NexusText)" }
        return $rx.Replace($s, $with.Replace('$', '$$'), 1)
    }
    $t = Set-Section $t '\[b\]Subscribing to this item does not install Stonehearth Expanded\.\[/b\][^\n]*\n' (
        "Stonehearth Expanded comes with its own small launcher: it installs everything into the game folder, and its Uninstall puts every file back. Vortex and other mod managers are not needed and not supported.`n")
    $t = Set-Section $t '\[h2\]What this Workshop item does\[/h2\]\n.*?(?=\[h2\])' ''
    $t = Set-Section $t '\[h2\]Get Stonehearth Expanded\[/h2\]\n.*?(?=\[h2\])' (@"
[h2]Install[/h2]
You need Windows 10 or 11 (64-bit) and Stonehearth from Steam. ACE is optional.
[olist]
[*]Download the zip from the Files tab (Manual download), unzip it anywhere [b]outside[/b] the game folder and run [b]StonehearthExpanded.exe[/b]. Or run the setup from [url=https://github.com/cybermp4/stonehearth_expanded/releases]GitHub[/url].
[*]Press [b]INSTALL[/b]. Your saves are backed up first.
[*]Press [b]PLAY[/b].
[/olist]
The files are not code-signed yet, so Windows may warn: click "More info", then "Run anyway".
[b]Updates:[/b] from 1.1.1 on, the launcher's UPDATE downloads and installs new releases itself (from GitHub), so you only download from here once.
"@ + "`n`n").Replace("`r`n", "`n")
    $tm = [regex]::Match($t, '\[table\]\n(.*?)\[/table\]\n', 'Singleline')
    if (-not $tm.Success) { throw 'nexus text: no [table] (the Workshop text changed: update ConvertTo-NexusText)' }
    $head = [regex]::Match($tm.Groups[1].Value, '\[tr\]\[th\][^\[]*\[/th\]\[th\](.*?)\[/th\]\[th\](.*?)\[/th\]\[/tr\]')
    if (-not $head.Success) { throw 'nexus text: the table has no header row' }
    $list = "[b]$($head.Groups[1].Value) $arrow $($head.Groups[2].Value)[/b]`n[list]`n"
    foreach ($r in [regex]::Matches($tm.Groups[1].Value, '\[tr\]\[td\](.*?)\[/td\]\[td\](.*?)\[/td\]\[td\](.*?)\[/td\]\[/tr\]')) {
        $c = $r.Groups[3].Value; $i = $c.IndexOf(' (')
        if ($i -gt 0) { $c = "[b]$($c.Substring(0, $i))[/b]$($c.Substring($i))" } else { $c = "[b]$c[/b]" }
        $list += "[*]$($r.Groups[1].Value.Replace(': ', ', ')): $($r.Groups[2].Value) $arrow $c`n"
    }
    $t = $t.Substring(0, $tm.Index) + $list + "[/list]`n" + $t.Substring($tm.Index + $tm.Length)
    $t = [regex]::Replace($t, '\[h1\](.*?)\[/h1\]', '[size=6][b]$1[/b][/size]')
    $t = [regex]::Replace($t, '\[h2\](.*?)\[/h2\]', '[size=5][b]$1[/b][/size]')
    $t = $t.Replace('[olist]', '[list=1]').Replace('[/olist]', '[/list]')
    if ($t -match '\[/?(h1|h2|table|tr|th|td|olist)\]') { throw "nexus text: a Steam-only tag is left: $($Matches[0])" }
    return $t
}
$want['..\nexus_description.txt'] = ConvertTo-NexusText $want['..\workshop_description.txt']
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
