# patches/ - our changes to the game's own files

Some fixes have to change the game's own Lua and JavaScript inside `stonehearth.smod` and `radiant.smod`. We do not
ship Radiant's files, only our changes; the launcher applies them to the player's own copy of the game.

| Path | What it is |
|---|---|
| `smod_diff/<mod>/<file>.shdiff` | one line diff per game file we change. The header holds the SHA-256 of the stock file and of the result; the launcher refuses to apply a diff when either does not match |
| `smod_new/` | files we add to the archives: our UI scripts and styles, the English texts of everything we added (`stonehearth/locales/stonehearth_expanded_en.json`), shaders, icons |
| `smod_add.txt` | the list of added files, including `gen:` lines: files made at install time from a stock file (for example an icon cut from a stock image) |

The diff format and the tools: [docs/smod_payload.md](../docs/smod_payload.md). The code that applies them:
`launcher/src/SmodPatcher.cs`, `LineDiff.cs`, `SmodGen.cs`.

## Changing a game file

Developers keep full working copies of the changed files in `patches/smod/` (not published, as they are Radiant's
files). The steps:

1. Edit the working copy in `patches/smod/<mod>/<file>`.
2. Run `tools\make_smod_diffs.ps1` to rewrite the `.shdiff` (`-Check` lists stale diffs).
3. Run `tools\smod_patch.ps1 -Build` to build a patched archive, or `-Check` to verify one.
