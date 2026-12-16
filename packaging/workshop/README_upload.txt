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
