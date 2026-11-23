# Patched smods: what we ship (our changes only)

Rule (distribution plan; launcher design LD5): nothing of Radiant's ships. Every change to `stonehearth.smod` /
`radiant.smod` is made on the player's PC from the player's own stock archives (1.1.0.949), with a hash check before and
after; the dev bake (`tools\smod_patch.ps1`) and the launcher use the same C# for it.

| In the repo | What it is | Shipped |
|---|---|---|
| `patches\smod\<mod>\<entry>` | our working copies of the 20 stock entries we change (what we edit) | no (dev only) |
| `patches\smod_diff\<mod>\<entry>.shdiff` | our changes to those entries: `launcher\src\LineDiff.cs` byte-exact line diffs (zero-context hunks anchored by line number, removed lines not stored, the stock entry's SHA-256 + line count and the result's SHA-256 in the header, CRLF / LF kept) | yes |
| `patches\smod_add.txt` + `patches\smod_new\`, `mods\...` | new entries: our own files (Lua fixes, shaders, settings UI, ...) | yes |
| `patches\smod_add.txt` `gen:` lines | new entries derived from a stock entry, made at bake / install time by `launcher\src\SmodGen.cs`: `gen:copy <entry>` (add_once.state = stock add.state), `gen:replace <entry> <old> <new>` (the needs-materials marker effect), `gen:fit_png <entry> <W>x<H> <x>,<y>,<w>,<h>` (the marker icon from red_alert.png) | only the recipe |

## Workflow
1. Edit the working copy under `patches\smod\` (as before).
2. `tools\make_smod_diffs.ps1` rewrites the changed diffs (`-Check`: lists stale / missing / orphaned ones, exit 1).
   After merging branches that touched the same working copy, run it again: the diffs follow the merged working copy.
3. `tools\smod_patch.ps1 -Build` applies the diffs to the original archive's entries (stops if an entry is not the
   stock one, if a diff's result hash does not match, or if a working copy and its diff disagree - nothing is written
   then) and generates the `gen:` entries. `-Check` verifies a baked archive entry by entry (OK / BAD with SHA-256).
   `tools\make_needs_materials_icon.ps1` / `_effect.ps1 -Smod <original> -Check <patched>` still work (same generator).

## Proof (2026-11-21, scratch game dir, stock 1.1.0.949 archives)
- Built with the old `smod_patch.ps1` (983cf6f, and again on main 6d95688: full copies + script generators) and with the new one (diffs +
  SmodGen): `stonehearth.smod` and `radiant.smod` byte-identical (SHA-256 154467EA... / 26CBD555... at 983cf6f, F5C2FCAE... / 26CBD555... at 6d95688). The re-merge also showed the stale-diff stop working: main had changed building_client_service.lua; make_smod_diffs.ps1 brought its diff up to date.
- All 20 diffs round-trip byte-exact; together they add 1,191 lines, 47 of which are also lines of the stock files
  (lines we moved or re-indented). Sizes 216 B .. 78.6 KB (app.js).
- Generated: add_once.state 2B575C09..., needs_materials_effect.json 14F7E37B..., needs_materials.png BDF7108A....
- Stops as it should: a stale working copy ("run tools\make_smod_diffs.ps1"); a non-stock original entry ("not the
  stock 1.1.0.949 one ... nothing was changed", no archive written). Status / Restore / Apply round trip; -Check passes;
  check_manifests all ok; the launcher builds with SmodGen.cs.
- Launcher side (launcher chat, against main aacd12d): PayloadTool reads `gen:` lines and ships only the recipe
  (payload.json SmodAdd: Entry, Gen, the SHA-256 of every stock entry the recipe reads (GenBase) and of the result);
  the Manager regenerates on the player's hash-checked stock archive and checks both. PayloadTool takes
  `patches\smod_diff\*.shdiff` as they are and stops on a stale diff or a working copy without one, as smod_patch does.
  A full payload from the real smod_add.txt gives exactly the hashes above; offline tests 98/98, the launcher's patched
  stonehearth.smod / radiant.smod byte-identical to `smod_patch.ps1 -Build`, gen entries included.
