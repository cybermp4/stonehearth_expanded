# Drafts for the later public release, "Stonehearth Expanded Beta 1" (not used by any build yet)

Written 2026-11-26 by the launcher session at the coordinator's request. The user's final naming: tonight's build is
the private test "Beta 3"; the later public build is "Stonehearth Expanded Beta 1". Product.DisplayName (launcher
Util.cs, docs\launcher_design.md section 36) gives that build its name in the launcher, the README's {VERSION} and the
setup. Nothing here is wired into make_release, make_public_tree or make_workshop_item, so tonight's private build is
unchanged.

| draft | replaces, at the public release | to do then |
|---|---|---|
| README.txt | packaging\README_beta.txt (the README in the zip and the setup) | point make_release at it (or copy it over README_beta.txt); fill {TAG} (the asset name part of the setup, the version as for the betas, e.g. 1.0.0-beta4), {ACE_VERSION} (the ACE Workshop version we test against), {ISSUES_URL}; make_release then fills {VERSION} ("Beta 1 (<version>)") {ZIP} {COMMIT} {DATE} and refuses an unknown placeholder |
| README.md | tools\public_tree\README.md (the public repository's README.md; make_public_tree copies it) | copy over it once the repository goes public (until then the private test keeps its own text) |
| workshop_description.txt | the template inside launcher\tools\make_workshop_item.ps1 (it writes packaging\workshop\workshop_description.txt) | put the text into the template, run make_workshop_item.ps1 (offline_test checks the folder with -Check); the user uploads |

Changes against the private-test texts:
- No "private beta / please do not share", no invitation to the GitHub project; a free GitHub account is enough.
- Steam's own Play button: since beta 3 (A2) it starts the game WITH Stonehearth Expanded (our Lua DLL loads the
  hook), only without the launcher's "Lower memory use" and start-up messages. packaging\README_beta.txt still says
  the opposite (lines 39 and 137-141): that is out of date for Beta 3 too (sent to the coordinator).
- The setup next to the zip; UPDATE (section 34); Apps & features uninstall; Smart App Control and SmartScreen.
- The not-affiliated line names Radiant Entertainment and Riot Games (the public README.md named only Radiant).
- The launcher's own texts: none says "private" or "beta tester" (searched launcher\src, the title-screen scripts, the
  game texts in patches\smod_new\...\stonehearth_expanded_en.json, the settings mod). Nothing to change there.
