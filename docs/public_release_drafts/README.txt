STONEHEARTH EXPANDED {VERSION}
=============================================

Stonehearth Expanded makes Stonehearth run faster and use less memory, and fixes bugs of the base game and of
Stonehearth ACE. It is a beta: it can still have bugs, and your reports help (see REPORTING BUGS).

Build: {VERSION}, commit {COMMIT}, packaged {DATE}.

Stonehearth Expanded is not affiliated with or endorsed by Radiant Entertainment or Riot Games.


WHAT YOU NEED
-------------
- Windows 10 or 11, 64-bit.
- Stonehearth from Steam, version 1.1.0.949, 64-bit (the current Steam version). Steam must be installed; the launcher
  starts it if it is not running.
- Mods are fine. Stonehearth ACE is supported in the Workshop version {ACE_VERSION}.


INSTALL
-------
Two downloads, the same files inside:
- the setup, StonehearthExpanded-{TAG}-setup.exe: puts the launcher into your user's programs folder (no
  administrator), adds it to the Start menu and Apps & features, and starts it;
- the zip, {ZIP}: unzip the whole folder anywhere outside the game folder and run StonehearthExpanded.exe.
Windows may show "Windows protected your PC" (SmartScreen): the files are not signed yet, so Windows does not know
them. Click "More info", then "Run anyway". You can check the download first (see CHECKING THE DOWNLOAD).
1. The launcher finds your Stonehearth folder through Steam. If it cannot, it asks you to choose the folder (the one
   that holds x64\Stonehearth.exe).
2. Press the yellow INSTALL button. It first backs up your saves (see SAVE BACKUPS), then installs into the game
   folder (about 0.7 GB). It offers a desktop shortcut "Stonehearth Expanded".
3. The button is now the green PLAY.


PLAYING
-------
- Press PLAY in the launcher (the "Stonehearth Expanded" shortcut starts it). The launcher starts the game, shows the
  start-up progress and closes itself when the game's title menu is ready.
- Steam's own Play button also starts the game with Stonehearth Expanded. It skips the launcher, so it has no "Lower
  memory use" and no start-up messages. To make Steam's Play open the launcher first, use Settings -> "Steam's Play
  button" -> "Set it for me" (Steam has to be closed while its settings change; the launcher offers to close it). A
  copy of Steam's settings file is kept, and "Remove" puts back exactly what was there.
- Your saves, mods and settings stay as they are. With ACE, an older save opens the game's "Different Mods" window
  once, with stonehearth_expanded_ace (our ACE fixes) under "New": press "Continue Anyway".
- If Steam's "Verify integrity of game files" puts the game's original files back, Stonehearth Expanded is off until
  the launcher puts its files back: press PLAY in the launcher (or Settings -> Repair).
- The game's x64\Stonehearth.exe is never changed. For "Lower memory use" (Settings) the launcher makes a copy of it,
  x64\Stonehearth_Expanded.exe, with Windows' newer memory manager switched on; only PLAY starts that copy.
  - Laptops with two graphics chips: if the game runs on the weaker chip, open Windows Settings -> System -> Display
    -> Graphics, add x64\Stonehearth_Expanded.exe from the game folder and choose High performance.
  - Hosting multiplayer: Windows may ask once to allow Stonehearth_Expanded.exe through the firewall. Allow it, as for
    Stonehearth.exe.
- Without ACE, or with ACE switched off in the game's Mods screen, our ACE fixes stay out (they need ACE) and the
  launcher says so.
- Windows Smart App Control blocks program files that are not signed yet. While it is on, PLAY starts the game
  without Stonehearth Expanded and tells you so.


UPDATING
--------
Run the new setup, or unzip the new release and start its StonehearthExpanded.exe. The launcher shows "Update
available" and an UPDATE button. Your settings, your saves and their backups are kept. An older launcher never changes
a newer install; it tells you which one to use.
When the launcher's window opens, it asks GitHub once for the list of Stonehearth Expanded releases (in the background;
nothing about you or your PC is sent, and nothing is downloaded). If there is a newer release, the PLAY button
becomes a yellow UPDATE button that opens that release's download page in your browser. To play your installed version
anyway, point at UPDATE, click its small arrow or press the Up key: PLAY appears right above it. If you start the game
with Steam's Play button and the launcher's launch option, a newer release it knows of stops the start once and shows
you this window (PLAY above UPDATE then starts the game as Steam would); otherwise Steam's Play waits at most 2
seconds for the check. This is the launcher's only connection to the internet. To turn it off, put update_check=0
into stonehearth_expanded\launcher.ini in the game folder.


PLAY WITHOUT EXPANDED
---------------------
"Play without Expanded" starts the game without Stonehearth Expanded: the game's own files are put back (instantly),
your other mods (ACE too) still load, and the base game's own bugs are back. It stays that way until you press PLAY
again. A save made with Stonehearth Expanded lists our ACE fixes mod, so the game's "Different Mods" window opens for
it there; "Continue Anyway" loads the save.


SAVE BACKUPS
------------
- Every INSTALL and UPDATE backs up your saves first, into Documents\Stonehearth Expanded\Save backups (a zip, checked
  after writing). If the backup fails, the launcher asks before it goes on without one. It shows the full path of the
  zip it wrote, with an "Open backups folder" button.
- Settings -> "Saves & backups..." shows the folder, makes a backup at any time ("Back up now"), and lets you choose
  your own folder ("Change...", any folder outside the game folder; "Default" goes back to Documents).
- The launcher keeps the last 3 automatic backups. Backups you make yourself are never removed. Uninstalling keeps all
  backups.
- There is no restore button yet. To restore by hand: close the game, open the backup zip and copy its save folders
  into the game's saved_games folder.


REPORTING BUGS
--------------
Please report anything odd: crashes, script errors, things that look different from the base game, slow spots.
1. In the launcher press "Bug report". It collects the launcher and game logs, your Windows version, CPU, GPU and the
   antivirus name, with user, folder, town, hearthling and Steam names removed. You see what goes in before anything
   is saved. Crash dumps are only added if you tick the box (they can contain game memory).
2. The report zip goes to your desktop, and your browser opens a new bug report on GitHub ({ISSUES_URL}; a free GitHub
   account is needed). The launcher itself sends none of it.
3. Describe what happened (what you did, what you expected, what you saw), then drag the zip into the text box.
If the game crashed, the launcher notices it on its next start and offers to make the report then.


UNINSTALL
---------
Launcher -> Settings -> "Uninstall...". With the setup: Windows Settings -> Apps -> "Stonehearth Expanded" asks
whether to take it out of the game too, and then opens the launcher's Uninstall page.
- Every game file goes back to its original version, checked byte for byte. All Stonehearth Expanded files are
  removed from the game folder, and its desktop shortcut.
- Your saves, your settings, the game's own log and caches are not touched. Your save backups stay.
- If you used "Set it for me", the uninstall puts Steam's launch option back as it was (Steam has to be closed).
- You can tick "Keep the logs for a bug report" if you uninstall because of a problem.


KNOWN ISSUES
------------
- With ACE, an old save shows the game's "Different Mods" window once, listing stonehearth_expanded_ace as a new mod.
  "Continue Anyway" is safe; the next save of that town has the mod, so the window does not come back.
- Play without Expanded runs the base game with its own bugs: it can crash at start-up (in our tests about 1 start in
  10) or while loading a big save (about 1 load in 5 of a big modded save). PLAY avoids it.
- The OpenSSL files that come with Stonehearth Expanded (1.0.2u) are no longer updated by OpenSSL, but they are newer
  than the game's own (1.0.2h). The game uses them only for encrypted connections in multiplayer.
- Built and tested for Stonehearth ACE Workshop version {ACE_VERSION}. With another ACE version, fixes that do not match
  it are skipped (the game log says which).
- The files are not signed yet, so SmartScreen asks once (see INSTALL), and Smart App Control blocks Stonehearth
  Expanded while it is on. If your antivirus removes a file, the launcher says so; please report it with the
  antivirus name.


FILES IN THIS FOLDER
--------------------
StonehearthExpanded.exe           the launcher (install, update, PLAY, Play without Expanded, Settings, Bug report,
                                  uninstall)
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
The release page lists the SHA-256 of the zip and the setup. In PowerShell:
    Get-FileHash .\{ZIP}
The Hash it prints must match. SHA256SUMS.txt in this folder lists every file; to check one:
    Get-FileHash .\StonehearthExpanded.exe
