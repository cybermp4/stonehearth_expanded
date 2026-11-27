# Base-package hashes: stock and our installed builds count as the same mod (`base_hash_same`)

Branch `startup-stall` (fast-forwarded to main b7b4c4c). Coordinator decision 2026-11-22, option B: keep the real hashes in
saves and multiplayer joins; only Expanded's own load gate and "Different Mods" window treat two values as the same
radiant / stonehearth. Status: **built, offline tests pass (C++ 51 checks, window script 18 + 13 stock), in-game check
pending (through the coordinator).** Research behind it: shared note `mod_hash_stock_report.md`.

## 1. What the engine does with a mod's hash

- `.smod` hash = SHA-256 of the whole archive file (`0x70F3F0`): the stock `radiant.smod` is `629c445b...9300`, the stock
  `stonehearth.smod` `38b4726b...e63e` (= `launcher\src\Known.cs` pins and payload `BaseSha256`). Our patched archives
  hash differently, and every rebake changes it.
- Saves: `server_metadata.json` -> `mods.mods.<name>.hash`.
- Load gate `radiant:saved_mods_match_loaded_game` (`0x75E6F0`): missing / disabled mod, `modType`, then per mod the
  hash: `call 0x1BEF60` (std::string `==`) at **`0x75F26A`** compares the loaded module's hash (copy of the
  ResourceManager `0x7189D0` + 0x58 map) with the save's `"hash"` (read at `0x75F24D`); unequal -> "Installed mods and
  saved mods list have different hashes for X", `{success:false, reason:"different_mods"}` -> the client opens the
  window. Then the mod-order check (`different_mod_order`).
- Window `stonehearth/ui/shell/load_match_mods/load_match_mods.js`: `radiant:get_all_mods` vs the save;
  `hashMismatched = saved.hash != current.hash` -> "Modified".
- Join (client, `0x1F7010`) and `mods_modified` (about info): see section 6; not changed.

## 2. The rule

For `radiant` and `stonehearth` only, from the launcher's own records (nothing guessed or hard-coded):

| loaded archive (what the engine hashed now) | save's hash | result |
|---|---|---|
| == `install.json` `Files[Rel=mods\<mod>.smod].OursSha` (the build the launcher installed) | == payload.json `Smods[Mod=<mod>].BaseSha256` (the player's stock archive, as the launcher checked it) | **same** (1) |
| same | in `install.json` `...KnownOurs` (every build the launcher ever installed there) | **same** (2) |
| same | anything else (a build from another install, a modified archive) | different (stock warning) |
| anything but `OursSha` (stock archive loaded, player-modified archive, no launcher) | any | stock rules |

- Exact-file condition: SHA-256 equality between the engine's own hash of the loaded file and the launcher's record of
  what it installed. A player who edits `stonehearth.smod` gets a different hash, so the stock warning stays.
- Older Expanded builds (coordinator: "same only if you can know it exactly, else warn"): `KnownOurs` is exactly that
  list, kept by the launcher (`Manager.cs NoteOurs`) across updates on this install. A save from an Expanded build that
  was never installed here (another PC, the dev copy's `smod_patch.ps1` builds) still warns.
- Files: `<game>\stonehearth_expanded\install.json` (else `install.json.bak`), `<game>\stonehearth_expanded\payload\payload.json`. Missing or
  unreadable -> off (`hook.log`: `base_hash_same: no launcher install records ...`), so the dev copy keeps the stock
  behaviour.

## 3. Implementation

- `native\hook\base_hash.h`, switch `base_hash_same` (default 1; `features.ini`, `bench_run.ps1` defaults and its
  `-Vanilla` list).
  - Decision part, self-contained (offline-tested): a small JSON reader for the launcher's JavaScriptSerializer files,
    `build_rules`, `same`, `ui_decide`.
  - Load gate: `patch_call` redirects only the `call` at `0x75F26A` (checked first: `0x75F24D` -> `0x1A4DC0`, `0x75F25E` ->
    `0x1EF110`, `0x75F26A` -> `0x1BEF60`, the 1.1.0.949 build) to `hk_gate_eq(loaded, saved)`: the engine's `==` first;
    only when that says unequal, the rule; true -> AL = 1. The gate's other checks run as before.
  - Window: `brand.h` answers `GET /stonehearth/ui/stonehearth_expanded_hook/hashsame/<mod>/<saved>/<loaded>` with `1` / `0`
    (same rule plus the mod name must match the rule). The longest request is ~180 characters (dispatcher limit 256).
  - `hook.log`: `base_hash_same: ON - radiant: installed build 9EDB18FB, same as stock 629C445B + N earlier build(s); ...`,
    then once per decision `base_hash_same: load gate: stonehearth hash 38b4726b in the save = your stock archive -> same
    mod (...)` (or `= an earlier Expanded build installed here`; `window:` for the window's questions).
- `patches\smod\stonehearth\ui\shell\load_match_mods\load_match_mods.js` (working copy) +
  `patches\smod_diff\...\load_match_mods.js.shdiff` (what ships; `tools\make_smod_diffs.ps1`, all 22 diffs current):
  before building the list, `_shexpBaseHashCheck` asks the hook about each radiant / stonehearth pair whose hashes
  differ (64 hex characters on both sides), waits for every answer (a failed request = "not the same"), then the stock
  code runs with `hashMismatched = ... && !_shexpSameHash(...)`. Without the hook (Play stock, Play Vanilla, the
  base game) the requests fail and the window is stock. ACE does not override this file.

## 4. What players see

| save made with | loaded under | before | with base_hash_same |
|---|---|---|---|
| stock game (before installing Expanded) | Expanded | window: radiant + stonehearth "Modified" | **loads directly** (nothing else differs) |
| current Expanded build | Expanded | loads | loads (hashes equal, rule not used) |
| an earlier Expanded build installed on this PC | Expanded (updated) | window: "Modified" | **loads directly** |
| an Expanded build from elsewhere | Expanded | window | window ("Modified": not known exactly) |
| any Expanded build | Play stock / Play Vanilla | window | window (honest: no hook, real hashes in the save) |
| anything, with another mod missing / disabled / different | Expanded | window | window, but radiant / stonehearth listed under the unchanged mods when the rule applies |

## 5. Tests

Offline (no game):
- `native\test\build_base_hash_test.cmd`, then `native\build\test\base_hash_test.exe [<install.json> <payload.json>]`:
  **51 checks passed**. JSON reader (escapes, BOM, surrogates, malformed input, depth limit); rules (missing records,
  payload without radiant, installed = stock, case-duplicate `KnownOurs`); decision (stock save -> 1, earlier build -> 2,
  unknown build / modified archive / stock loaded / swapped / cross-package / wrong length / non-hex -> 0); window path
  format (prefix, mod name, swapped, truncated, trailing segment, length < 256).
- `tools\load_match_mods_js_test.ps1` (cscript Chakra, stubbed App / radiant / $ / Ember): **patched 18 checks, stock
  13 checks passed**. Stock save + hook "1" -> nothing Modified; no hook -> Modified (stock); hook "0" -> Modified;
  a non-base mod is never asked about; equal hashes -> no question; the list waits for every answer (one same, one
  failed); empty saved hash -> stock; reply `" 1\n"` counts, `"10"` does not. The stock run shows the harness models the
  stock behaviour (radiant + stonehearth Modified, no questions).
- Hook build clean (`native\build.cmd`).

In game (needs a **launcher-installed** test copy - the dev copy has no `install.json`; slot through the coordinator):
1. Stock save: on the test copy, Play stock, make a save, switch back to Expanded, load it. Expect: no window;
   `hook.log` `base_hash_same: load gate: radiant ... = your stock archive` and the same for stonehearth;
   `stonehearth.log` without "different hashes for".
2. Expanded save, same build: save and load. Expect: loads, no `base_hash_same: load gate` line (equal hashes).
3. Earlier Expanded build: save with the build installed now (main), then install this branch's build (its
   `stonehearth.smod` differs: new window entry), load that save. Expect: no window;
   `... = an earlier Expanded build installed here`.
4. Negative: an Expanded save from elsewhere (e.g. a dev-copy save from 2026-11-21, stonehearth `9b224945...`, with the
   same other mods) -> window, stonehearth under "Modified". Or Play stock with an Expanded save -> stock window.
5. Window path: with a stock save, disable one small mod first -> window opens (for that mod), radiant / stonehearth
   not under "Modified"; `hook.log` `base_hash_same: window: ...`.

## 6. Not changed: multiplayer join, and decision 19

The client's join check (`0x1F7010`, after `client.core | Requesting mod list.` -> host's
`radiant:discover_mods_and_version` -> `Mod list retrieved`) marks each host mod that is not client-only: `missing` = 0
not installed, 1 different `modType`, 2 different hash. The join screen (`stonehearth/ui/root/mod_sync.html`) first drops
`BASE_MODULE` entries (radiant, stonehearth), so **base hashes never show or block a join**. Connect stays off when any
remaining mod is mismatched and cannot be synced: a host mod whose type is not Workshop (3) / Steam uploads (4) - i.e. a
`mods\` folder (2) or `.smod` (1) - shows "Not found in workshop" with the note "One or more of the missing mods is
unavailable in the Steam Workshop...".

So the decision-19 refusal (an Expanded host, a stock client) came from a non-base mod the client lacks:
`stonehearth_expanded_ace` (not client-only: it has server and client init scripts; installed in `mods\`, so type 1 / 2)
or any other non-base mod of ours the host has enabled. Or from the version. How to confirm:
- **Client log**: `stonehearth.log` only has `client.core | Requesting mod list.` and `Mod list retrieved` (no per-mod
  lines). If both are there, the refusal came from the join screen's list, not from a connection or version failure.
- **The join screen itself** (screenshot of the client's window): each blocking mod is listed with its reason in red;
  expect `stonehearth_expanded_ace  Not found in workshop` and the "unavailable in the Steam Workshop" note.
- **Without the client's screen**: take the host's mod list from a save made in that session (`server_metadata.json`
  `mods.mods`: every entry with `clientOnly: false` and `modType` 1 or 2) and check which of those the client does not
  have. Each one blocks Connect.
- If the per-mod reasons should also land in a log, a later hook option could log the host list at `Mod list retrieved`
  (observe only). Not done here: the join check stays unchanged.
