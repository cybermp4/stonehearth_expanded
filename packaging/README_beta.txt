STONEHEARTH EXPANDED {VERSION}
==============================

Stonehearth Expanded makes Stonehearth run faster and use less memory, and fixes bugs of the base game and of
Stonehearth ACE. Thank you for playing it; please report anything odd (see REPORTING BUGS).

Build: {VERSION}, commit {COMMIT}, packaged {DATE}.

Stonehearth Expanded is not affiliated with or endorsed by Radiant Entertainment or Riot Games.


WHAT YOU NEED
-------------
- Windows 10 or 11, 64-bit.
- Stonehearth from Steam, version 1.1.0.949, 64-bit (the current Steam version). Steam must be installed; the launcher
  starts it if it is not running.
- Mods are fine. Stonehearth ACE is supported in the Workshop versions 0.9.6.22 and 0.9.6.23 (tested up to 0.9.6.23, the
  current one; 0.9.6.21b works too).
- The game folder's path must be at most about 110 characters (D:\SteamLibrary\steamapps\common\Stonehearth is fine).
  The launcher says so if it is too long.


INSTALL
-------
1. Get the launcher, in one of two ways (the same program):
   - The installer: run the downloaded ...-setup.exe. It installs the launcher for your Windows
     account only (no administrator needed) into AppData\Local\Programs\Stonehearth Expanded, with a Start menu entry,
     an optional desktop shortcut and an entry in Windows' Apps & features. At the end it starts the launcher.
   - The zip ({ZIP}): unzip the whole folder anywhere outside the game folder (for example on your desktop),
     then run StonehearthExpanded.exe.
2. Windows may show "Windows protected your PC" (SmartScreen). Stonehearth Expanded's files are not signed yet, so
   Windows does not know them. Click "More info", then "Run anyway". You can check the download first with
   SHA256SUMS.txt (see the end of this file).
3. The launcher finds your Stonehearth folder through Steam. If it cannot, it asks you to choose the folder (the one
   that holds x64\Stonehearth.exe).
4. Press the yellow INSTALL button.
   - It first backs up your saves (see SAVE BACKUPS below), then installs into the game folder (about 0.7 GB).
   - It offers a desktop shortcut "Stonehearth Expanded". After the install you can delete the unzipped folder.
5. The button is now the green PLAY.

UPDATING FROM AN EARLIER VERSION (any beta): close the game and every Stonehearth Expanded window, start the new
release (its setup, or StonehearthExpanded.exe in the unzipped folder) and press the yellow UPDATE button (if you used
"Set it for me", close Steam first: the launcher asks). Your saves, settings and save backups are kept. From beta 1
or beta 2, Stonehearth Expanded's folders in the game folder also get their new name, stonehearth_expanded (those
betas still used the project's old working name); the desktop shortcut and Steam's launch option are changed to match.

NEW RELEASES: when the launcher's window opens, it asks GitHub once for the list of Stonehearth Expanded releases (in
the background; nothing about you or your PC is sent, and nothing is downloaded). If there is a newer release, the
PLAY button becomes a yellow UPDATE button that opens that release's download page in your browser. To play your
installed version anyway, point at UPDATE, click its small arrow or press the Up key: PLAY appears right above it.
This is the launcher's only connection to the internet. To turn it off, put
update_check=0 into stonehearth_expanded\launcher.ini in the game folder.


PLAYING
-------
- Start the game with the "Stonehearth Expanded" shortcut (or StonehearthExpanded.exe) and press PLAY. The launcher
  starts the game and closes itself when the game's title menu is ready.
- The launcher shows its texts in English or Russian, following Windows' display language; Settings -> Language
  picks Automatic, English or Russian. Stonehearth Expanded's own texts in the game are in English.
- Game speed is limited by town size: above 80 hearthlings 4x is greyed out, above 100 also 2x,
  because units cannot path fast enough at those speeds in big towns. Settings -> Gameplay -> "Speed limit by town size"
  turns it off (not recommended for large towns).
- Off by default: Settings -> Gameplay -> "Unreachable storage warning". When on, a storage that no hearthling can
  stand next to (so it is never used) says "Nobody can reach this storage" in its window. Nothing else changes.
- Animals brought in for hunting that nobody hunts leave after a day, and critters set free from a trap leave too
  (pets, pasture animals and animals marked for hunting stay). This covers The Hunter mod's hunt animals too and
  works together with the Hunter Tweaks mod. Settings -> Gameplay -> "Leftover animals leave" turns it off; it
  applies at once.
- Any hearthling with more than 4 command buttons (worker, crafter or soldier) shows them smaller, in rows of 3 or 4,
  so every button stays in view (the layout of the Combat Expansion mod; with that mod installed, its own layout is
  used for combat units and ours for the other hearthlings). Settings -> Gameplay -> "Compact command buttons" turns
  it off; it applies at once.
- The building templates list (the Templates button of the build menu) is a wide grid of templates in folders you
  can open and close: your own templates, the base game's, then one per mod or kingdom (the layout of the Building
  Expansion mod; with that mod installed, it shows its own layout and this setting changes nothing). Settings ->
  Gameplay -> "Template grid and folders" turns it off; it applies at once.
- Multiplayer chat: a quiet sound when another player writes (never for your own messages, not while you are typing
  in the chat, at most one every 2 seconds; Settings -> Gameplay -> "Chat sound for new messages" turns it off).
  Emojis: the button right of the chat input adds one, and typed codes such as :) :D <3 :smile: :thumbsup: show as
  emojis. The message keeps the code, so players without Stonehearth Expanded see the code as typed.
- With ACE, while an ACE season event is on, the title screen plays the event's music (a change made by our ACE fixes mod).
  Settings -> Sound -> "Restore default main menu music" turns that off: the game's own title music plays again.
- Steam's own Play button also starts the game WITH Stonehearth Expanded (the game's own Lua library, replaced by
  ours, loads it). It skips the launcher, so it has no "Lower memory use" (see below) and no start-up
  progress or messages. If you want the launcher on every start, it can make Steam's Play button go through it
  (Steam's Play then opens this window, and its PLAY starts the game; "Set it for me", optional; it asks once after
  INSTALL, and it is in Settings -> "Steam's Play button" any time):
    1. Press "Set it for me". Steam has to be closed while its settings change (Steam keeps them in memory and
       writes them back when it closes); the launcher offers "Close Steam now", which asks Steam to exit as its own
       menu's Exit does. Or close Steam yourself first.
    2. The launcher puts itself into Stonehearth's launch options for every Steam account on this PC that has
       Stonehearth, and changes nothing else. Launch options you had are kept after it. If another tool already
       wraps the game there, that account is left alone and the launcher says so.
    3. A copy of each changed Steam settings file is kept next to it (localconfig.vdf.shexp_<date>.bak).
  To undo it: Settings -> "Steam's Play button" -> "Remove" puts back exactly what was there before (Steam closed
  again). Uninstalling does the same. To do it by hand instead: "Copy" in the same row, then in Steam right-click
  Stonehearth -> Properties -> General -> Launch options, and paste it there.
- Your saves, mods and settings stay as they are. Saves you make with Stonehearth Expanded list its ACE fixes mod
  (stonehearth_expanded_ace) among their mods. With ACE, an older save opens the game's "Different Mods" window once,
  with stonehearth_expanded_ace under "New": press "Continue Anyway".
- If Steam's "Verify integrity of game files" puts the game's original files back, Stonehearth Expanded is off (also
  under Steam's Play: the game then shows a message saying so) until the launcher puts ours back: its next PLAY does
  it (a few seconds), or Settings -> Repair.
- The game's x64\Stonehearth.exe is never changed. For "Lower memory use" (Settings) the launcher makes a copy of it,
  x64\Stonehearth_Expanded.exe, with Windows' newer memory manager switched on; only PLAY starts that copy. Steam's
  Play button and Play without Expanded start the untouched original. Uninstalling removes the copy.
  - Laptops with two graphics chips: Windows and the graphics driver choose the chip by program, so settings made for
    Stonehearth.exe do not carry over to the copy. If the game runs on the weaker chip, open Windows Settings ->
    System -> Display -> Graphics, add x64\Stonehearth_Expanded.exe from the game folder and choose High performance.
  - Hosting multiplayer: Windows may ask once to allow Stonehearth_Expanded.exe through the firewall. Allow it, as for
    Stonehearth.exe.
- Without ACE, or with ACE switched off in the game's Mods screen, the launcher leaves our ACE fixes out (they need
  ACE) and says so ("ACE not found: the ACE fixes are off"). Switch ACE on again and the next PLAY puts them back.
- Windows Smart App Control: while it is on, it blocks program files that are not signed yet. The launcher then
  leaves the game files as they are and PLAY starts the game without Stonehearth Expanded; it tells you so.


PLAY WITHOUT EXPANDED
---------------------
"Play without Expanded" starts the game without Stonehearth Expanded:
- the game's own files are put back (instantly) and the game starts without our engine changes and without our ACE
  fixes mod;
- your other mods, ACE included, still load. So it is "the game without Stonehearth Expanded", not "the game without
  mods";
- it is the base game with its own bugs (see KNOWN ISSUES);
- it stays that way until you press PLAY again, which switches Stonehearth Expanded back on.
A save made with Stonehearth Expanded lists our ACE fixes mod, so under Play without Expanded the game's
"Different Mods" window opens for it. "Continue Anyway" loads the save.


SAVE BACKUPS
------------
- Every INSTALL backs up your saves first, into Documents\Stonehearth Expanded\Save backups (a zip, checked after
  writing). If the backup fails, the launcher asks before it installs without one.
- After every backup the launcher shows the full path of the zip it wrote, for example
    Your saves were backed up to:
    C:\Users\<you>\Documents\Stonehearth Expanded\Save backups\auto_20261123_015108.zip
  with an "Open backups folder" button next to it. If no backup was made (no saves yet, or the backup failed and you
  chose to install anyway), the message says so and why.
- Settings -> "Saves & backups..." shows the backups folder's path; "Back up now" makes a backup at any time; "Open
  backups folder" shows them.
- Your own folder for the backups: Settings -> "Saves & backups..." -> "Change..." (any folder outside the game
  folder, on any drive, but not the top of C:\). "Default" goes back to Documents. Backups made before stay where
  they were (the launcher says where). The choice is kept with Stonehearth Expanded's own settings; uninstalling
  removes it.
- The launcher keeps the last 3 automatic backups. Backups you make yourself are never removed. Uninstalling keeps all
  backups.
- There is no restore button yet. To restore by hand: close the game, open the backup zip and copy its save
  folders into the game's saved_games folder.


REPORTING BUGS
--------------
Please report anything odd: crashes, script errors, things that look different from the base game, slow spots.
1. In the launcher press "Bug report". It collects the launcher and game logs, your Windows version, CPU, GPU and the
   antivirus name, with user, folder, town, hearthling and Steam names removed. You see what goes in before anything
   is saved. Crash dumps are only added if you tick the box (they can contain game memory).
2. The report zip goes to your desktop, and your browser opens a new bug report on GitHub. The launcher itself sends
   none of it.
3. Describe what happened (what you did, what you expected, what you saw), then drag the zip into the text box.
You need a GitHub account. If GitHub does not work for you, post the zip and your description on the project's
Discord: https://discord.com/invite/GmRGnuyyxT
If the game crashed, the launcher notices it on its next start and offers to make the report then.


UNINSTALL
---------
Launcher -> Settings -> "Uninstall...".
- Every game file goes back to its original version, checked byte for byte. All Stonehearth Expanded files are
  removed from the game folder, the launcher too, and the desktop shortcut.
- Your saves, your settings, the game's own log and caches are not touched. Your save backups stay in
  Documents\Stonehearth Expanded\Save backups, or in the folder you chose.
- If you used "Set it for me", the uninstall puts Steam's launch option back as it was (Steam has to be closed; the
  launcher offers to close it, or tells you what to type back by hand). If you typed the launch option in yourself,
  remove it in Steam afterwards (the launcher reminds you), or Steam's Play fails.
- You can tick "Keep the logs for a bug report" if you uninstall because of a problem.


LINUX / STEAM DECK (PROTON): UNTESTED
-------------------------------------
Stonehearth runs on Linux and the Steam Deck only through Steam's Proton (Wine). Stonehearth Expanded has not been
tested there; the launcher is a Windows program as well and is untested under Proton too.
When the game runs under Wine, Stonehearth Expanded notices it at start and turns off what cannot work there or has
never been tried there:
- The Modern interface: the game uses Classic (its own built-in browser) at once, with no warning. In Settings ->
  Graphics -> "Interface engine", Modern is greyed out ("untested on Linux / Proton"). Modern is a second program
  (Chromium) that has never been tried under Wine.
- Discord status and Join through Discord: they talk to the Discord app through a Windows pipe, which does not reach
  the Linux Discord app. The Discord row in Settings is hidden.
Everything else (the speed, memory and bug fixes, the graphics options) stays on. "Lower memory use" (Windows' segment
heap) has no effect under Wine, which has its own memory manager.
To try everything anyway, add this line to x64/stonehearth_expanded/features.user.ini in the game folder (make the
file if it is not there; delete the line to go back):
    wine_safe=0
Please report how it goes, working or not (see REPORTING BUGS; you can also attach the files below by hand).
Where the files are. The game folder is <Steam library>/steamapps/common/Stonehearth (the default Steam library is
~/.local/share/Steam; on a Steam Deck /home/deck/.local/share/Steam, or the library on the SD card):
- stonehearth_expanded/logs/<date_time>/hook.log: its "platform:" lines say what was found (Wine and Linux kernel
  version, Proton, Steam Deck) and what was turned off; summary.txt next to it has the same as platform_* lines. The
  last 5 game starts are kept.
- stonehearth.log: the game's own log.
- x64/stonehearth_expanded/features.user.ini: your own switches (wine_safe above).
- Windows programs see their own user folder inside a Proton prefix; the game's is
  <Steam library>/steamapps/compatdata/253250/pfx/drive_c/users/steamuser/ (Desktop, Documents, AppData). The
  launcher's bug report zip (Desktop) and save backups (Documents) land in the prefix the launcher runs in.
- Proton's own log: set Stonehearth's launch options in Steam to
      PROTON_LOG=1 %command%
  and Proton writes ~/steam-253250.log at the next start.


KNOWN ISSUES
------------
- With ACE, an old save shows the game's "Different Mods" window once, listing stonehearth_expanded_ace (the ACE
  fixes) as a new mod. "Continue Anyway" is safe; the next save of that town has the mod, so the window does not come
  back.
- Play without Expanded (and any start after Steam's "Verify integrity of game files" put the original files back)
  runs the game without Stonehearth Expanded's engine fixes, so the base game's own bugs are there. It can crash at
  start-up (in our tests about 1 start in 10) or while loading a big save (about 1 load in 5 of a big modded save).
  PLAY in the launcher, or Steam's Play button with Stonehearth Expanded installed, avoids it. Other mods still load
  there.
- The OpenSSL files that come with Stonehearth Expanded (1.0.2u) are no longer updated by OpenSSL, but they are newer
  than the game's own (1.0.2h). The game uses them only for encrypted connections in multiplayer.
- The Workshop item of Stonehearth Expanded (a small notice for players who have the mod but not the launcher) is not
  published yet.
- Built and tested for Stonehearth ACE Workshop versions 0.9.6.23, 0.9.6.22 (up to 0.9.6.22c) and 0.9.6.21b. With
  another ACE version, fixes that do not match it are skipped (the game log says which). Where ACE fixed a bug itself,
  our fix steps aside.
- Other mods that fix the same bugs: tested together with one such mod, with ACE 0.9.6.23 and without ACE. Where both fix the
  same bug, only one of the two fixes runs (the game log says which); the other mod's own settings are never changed, and its
  fixes of bugs we do not fix keep running.
- Two script errors you may see are not from Stonehearth Expanded (they happen without it too):
  - Swamp Goblins, spirit_walker.lua:69: a delayed spirit-ball timer reads its caster's position after the caster
    died, was knocked out or was carried off;
  - the base game's conversation_lib.lua:63: a hearthling or creature without talk animations starts a conversation.
- The files are not signed yet, so SmartScreen asks once (see INSTALL), and Smart App Control blocks Stonehearth
  Expanded while it is on. Antivirus programs can also flag tools that load code into a game; if yours removes a
  file, the launcher says so. Please report it with the antivirus name.


FILES IN THIS FOLDER
--------------------
StonehearthExpanded.exe           the launcher (install, PLAY, Play without Expanded, Settings, Bug report, uninstall)
StonehearthExpanded.exe.config    its settings file
payload\                          what INSTALL copies into the game folder
README.txt                        this file
README_ru.txt                     this file in Russian
LICENSE.txt                       Stonehearth Expanded's licence (MIT)
THIRD_PARTY_NOTICES.txt           the licences of the parts from other projects
CREDITS.txt                       credits
CREDITS.html                      Chromium's credits (the in-game UI uses the Chromium Embedded Framework)
SHA256SUMS.txt                    the SHA-256 checksum of every file here


CHECKING THE DOWNLOAD
---------------------
The release page lists the SHA-256 of the zip. In PowerShell:
    Get-FileHash .\{ZIP}
The Hash it prints must match. SHA256SUMS.txt in this folder lists every file; to check one:
    Get-FileHash .\StonehearthExpanded.exe
