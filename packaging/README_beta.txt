STONEHEARTH EXPANDED {VERSION} - PRIVATE TEST
=============================================

Thank you for testing. Stonehearth Expanded makes Stonehearth run faster and use less memory, and fixes bugs of the
base game and of Stonehearth ACE. This is a private beta: please do not share the download.

Build: {VERSION}, commit {COMMIT}, packaged {DATE}.

Stonehearth Expanded is not affiliated with or endorsed by Radiant Entertainment or Riot Games.


WHAT YOU NEED
-------------
- Windows 10 or 11, 64-bit.
- Stonehearth from Steam, version 1.1.0.949, 64-bit (the current Steam version). Steam must be installed; the launcher
  starts it if it is not running.
- Mods are fine. Stonehearth ACE is supported in the Workshop version 0.9.6.22 (the current one; 0.9.6.21b works too).
- The game folder's path must be at most about 110 characters (D:\SteamLibrary\steamapps\common\Stonehearth is fine).
  The launcher says so if it is too long.


INSTALL
-------
1. Get the launcher, in one of two ways (the same program):
   - The installer (new in beta 3): run the downloaded ...-setup.exe. It installs the launcher for your Windows
     account only (no administrator needed) into AppData\Local\Programs\Stonehearth Expanded, with a Start menu entry,
     an optional desktop shortcut and an entry in Windows' Apps & features. At the end it starts the launcher.
   - The zip ({ZIP}): unzip the whole folder anywhere outside the game folder (for example on your desktop),
     then run StonehearthExpanded.exe.
2. Windows may show "Windows protected your PC" (SmartScreen). The beta's files are not signed yet, so Windows does not
   know them. Click "More info", then "Run anyway". You can check the download first with SHA256SUMS.txt (see the end
   of this file).
3. The launcher finds your Stonehearth folder through Steam. If it cannot, it asks you to choose the folder (the one
   that holds x64\Stonehearth.exe).
4. Press the yellow INSTALL button.
   - It first backs up your saves (see SAVE BACKUPS below), then installs into the game folder (about 0.7 GB).
   - It offers a desktop shortcut "Stonehearth Expanded". After the install you can delete the unzipped folder.
5. The button is now the green PLAY.

UPDATING FROM BETA 1 OR BETA 2: close the game and every Stonehearth Expanded window, start the new release (its
setup, or StonehearthExpanded.exe in the unzipped folder) and press the yellow UPDATE button (if you used "Set it for
me", close Steam first: the launcher asks). Your saves, settings and save backups are kept. Stonehearth Expanded's folders in the game folder get
their new name, stonehearth_expanded (beta 1 and beta 2 still used the project's old working name); the desktop
shortcut and Steam's launch option are changed to match.


PLAYING
-------
- Start the game with the "Stonehearth Expanded" shortcut (or StonehearthExpanded.exe) and press PLAY. The launcher
  starts the game and closes itself when the game's title menu is ready.
- Game speed is limited by town size (new in beta 3): above 80 hearthlings 4x is greyed out, above 100 also 2x,
  because units cannot path fast enough at those speeds in big towns. Settings -> Gameplay -> "Speed limit by town size"
  turns it off (not recommended for large towns).
- New in beta 4, off by default: Settings -> Gameplay -> "Unreachable storage warning". When on, a storage that no
  hearthling can stand next to (so it is never used) says "Nobody can reach this storage" in its window. Nothing else changes.
- Steam's own Play button also starts the game WITH Stonehearth Expanded (since beta 3: the game's own Lua library,
  replaced by ours, loads it). It skips the launcher, so it has no "Lower memory use" (see below) and no start-up
  progress or messages. If you want the launcher on every start, it can make Steam's Play button go through it
  ("Set it for me", optional; it asks once after INSTALL, and it is in Settings -> "Steam's Play button" any time):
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
- There is no restore button in this beta. To restore by hand: close the game, open the backup zip and copy its save
  folders into the game's saved_games folder.


REPORTING BUGS
--------------
Please report anything odd: crashes, script errors, things that look different from the base game, slow spots.
1. In the launcher press "Bug report". It collects the launcher and game logs, your Windows version, CPU, GPU and the
   antivirus name, with user, folder, town, hearthling and Steam names removed. You see what goes in before anything
   is saved. Crash dumps are only added if you tick the box (they can contain game memory).
2. The report zip goes to your desktop, and your browser opens a new bug report on GitHub. The launcher itself sends
   nothing.
3. Describe what happened (what you did, what you expected, what you saw), then drag the zip into the text box.
You need a GitHub account, and during the private beta it must be invited to the project (you get the invite with
the download). If GitHub does not work for you, send the zip and your description to the person who invited you.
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


KNOWN ISSUES IN THIS BETA
-------------------------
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
- Built and tested for Stonehearth ACE Workshop version 0.9.6.22 (and 0.9.6.21b). With another ACE version, fixes that
  do not match it are skipped (the game log says which). Where ACE 0.9.6.22 fixed a bug itself, our fix steps aside.
- AOC: not tested with ACE 0.9.6.22 and this build (AOC and Stonehearth Expanded ran fine together with beta 1 and ACE
  0.9.6.21b).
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
