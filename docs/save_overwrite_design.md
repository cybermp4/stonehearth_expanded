# Autosave crash: old autosave lost, new one hidden (forum row 14) - design, option A built (2026-11-22)

Forum t/39100/5 (staff's workaround: copy a `metadata.json` from another save into the folder). Row 14 in
`forum_dev_notes.md`. Facts from the 949 decompile and our save docs. Option A is built (section "Built"); the rest of
this file is the design it came from.

## Facts

- **Which saves replace a folder** (checked in the UI code 2026-11-22; the earlier text said every save did):
  - **The autosave**: id `auto_save`, the same folder every time (stock, and ACE with "unique autosave files" off, its
    default). This is the case the fix is for.
  - **The save menu's "overwrite"**: it saves to a NEW id and deletes the old one only after the save answered
    (`save_view.js` `_overwriteSaveGame`, stock and ACE). The engine never replaces a folder there, so it is already safe
    and the hook does nothing.
  - **ACE's unique autosaves**: a new id each time (`auto_save <date>`), also nothing to replace.
- **The save sequence**: `Client::Save` (`client.cpp`, `client_core_client_save_235c60`, `_global_002.c:53205-53560`)
  runs these steps for a save id whose folder exists:
  1. If the folder `saved_games\<id>` exists, it is **deleted** first (`boost::filesystem::remove_all`, :53513, then
     `Sleep(1)`).
  2. `create_directories`, then `screenshot.png` (:53520).
  3. `radiant:server:save` to the server (:53535). The server writes `server_state.bin`, then `server_metadata.json`
     (`save_time.md` section 1).
     - **With our `save_async`**: the worker is drained and the file closed before the metadata is written, so the order
       is the same.
     - **No error check**: `Store::Save` does not check write errors, so a full disk still produces a
       `server_metadata.json`.
  4. When the server answers, the done callback writes **`metadata.json`** (writer `0x180235760`,
     `std__ios_base.c:2173-2260`, called from the callback that `client_core_client_save_h1_1deed0` builds with the
     folder + gameinfo).
- **What the lists read**: the load list (`get_save_games`, `std__ios_base.c:815`) shows only folders with a
  `metadata.json`. Loading reads `server_metadata.json` + `server_state.bin`; `metadata.json` is only the list entry
  (`server_metadata.json not found for save:` is the loader's error, `std__ios_base.c:11500`).
- **What a crash leaves**:
  - **During step 3**: the old autosave is already gone (step 1) and the new folder is incomplete. Total loss.
  - **Between steps 3 and 4**: the new save is complete but hidden (the forum case; staff's metadata copy brings it back).
- **What `metadata.json` holds**: `name`, `town_name`, `game_date`, `timestamp`, `time`, `jobs`, `version`,
  `save_version`. `server_metadata.json` holds only the clients and the mod list with hashes, not the town, date or jobs.
- **How the list treats missing fields** (`save_view.js:80-108`): `game_date` and `time` can be missing; a missing
  `save_version` counts as 0 ("different version").

## Option A: keep the old save until the new one is complete (native hook)

Two small changes in `Client::Save`, nothing else:
- **Rename instead of delete**: replace the `remove_all` at step 1 (one call site) with a rename of the existing folder
  to `<id>_stonehearth_expanded_prev`. The save then goes into a fresh `<id>` folder exactly as stock (same name, same files, same
  order).
- **Delete the old copy only after success**: when the done callback has written `metadata.json` into `<id>` (a
  post-hook on the writer `0x180235760`, matched by folder), delete `<id>_stonehearth_expanded_prev`. Stock deleted that copy before
  the save even started; we delete it later.

The details:
- **If a `<id>_stonehearth_expanded_prev` already exists** (left by an earlier crash), it is never touched. The folder being replaced
  goes to `<id>_stonehearth_expanded_prev2` (`3`, ...) instead.
- **If the folder being replaced has no `metadata.json`** (an earlier crashed save), it is renamed to
  `<id>_stonehearth_expanded_incomplete_<time>` and left alone; it can still hold a complete state. The launcher reports such folders.
- **If the rename fails** (a file held by antivirus, a backup tool or an Explorer preview), retry briefly. Then fall back
  to stock's delete: today's behaviour, no regression.

How it rates:
- **Exactness**: when nothing goes wrong the result is byte for byte stock's: the same folder name, files, order and
  content. Only the moment the old copy disappears changes (after the new save instead of before), and for that time
  there is one extra folder.
- **What can go wrong**:
  - **Disk space**: two saves exist at once (about 160 MB for the 100 save, more for big towns). On a nearly full disk
    the new save can fail where stock's would "succeed"; but stock then writes a truncated save without noticing
    (no write-error check), so A is safer.
  - **Leftover folders**: after a crash, `<id>_stonehearth_expanded_prev` stays and is listed in the load list (it has its
    `metadata.json`). That is the point (the player can load it), but it is one more entry until the player deletes it.
  - **The rename**: anything that holds a file in the folder makes it fail. Covered by the retry and the stock fallback.
  - **Multiplayer**: only the host saves; clients are not affected.
- **Never touches**: the content of any save; any other save folder; a folder it did not rename itself in this same save.
  It deletes only the copy that stock would already have deleted, and only after its replacement is complete.
- **Covers both crash cases**: during the server write, the old save survives as `_stonehearth_expanded_prev` and is listed. Between
  the server and `metadata.json`, the old one survives too, and the new complete one is hidden but intact (Option B can
  list it).
- **Effort**: M.
  - The hook: one call-site patch plus one post-hook, byte-checked like our other call patches.
  - An offline test of the folder logic (every leftover combination).
  - One in-game check: kill the game during an autosave, restart, and the old autosave is in the list.
  - Native build, so slot-gated.

## Option B: rebuild a missing `metadata.json` (launcher, or hook at start-up)

Scan `saved_games` for folders with `server_state.bin` + `server_metadata.json` but no `metadata.json`.

- **Check that the save is complete**: parse `server_state.bin`'s framing (fixed32 sizes, the `Protocol::Store` header,
  the object count, each object's size inside the file: the layout `savestat.cpp` already reads). The file must end
  exactly after the last object.
- **Write a new `metadata.json`** for a complete one:
  - `name` "Recovered save" plus the folder name;
  - `timestamp` / `time` from `server_state.bin`'s write time;
  - `version` and `save_version` of the installed game (12 for 1.1.0.949);
  - no `town_name`, `game_date` or `jobs` (not in the folder).
- **Incomplete folders**: listed in the launcher as "damaged, cannot be loaded", never changed.

How it rates:
- **Exactness**: it adds one file to a folder the game never lists, so it doesn't touch any save that works today.
- **What can go wrong**:
  - **A wrong completeness check** lists a broken save; loading it then fails or crashes. The framing check makes that
    unlikely, and it is only a list entry: the player can delete it.
  - **A thin entry**: no town name or date (the list shows the name and the real time).
  - **The version**: if the save came from another game version, `save_version` is wrong. The same install wrote it,
    so that is a rare case.
- **Never touches**: `server_state.bin`, `server_metadata.json`, `screenshot.png` (read only); no folder is deleted or
  renamed.
- **Limits**: it brings back only the second crash case. It cannot bring back the old autosave lost in step 1. Better
  as the user's choice ("rebuild the entry?") than automatic.
- **Effort**: S-M (launcher C#: scan, framing check, write; a test with real and truncated saves). No game slot needed
  except one confirmation load.

## Recommendation

**Option A** is the fix: it removes the data loss itself (the old autosave survives any crash), is exact when nothing
goes wrong, and never deletes anything stock would not have deleted already, and only later.

**Option B** can follow as a safety net in the launcher for the remaining case (a complete but hidden new save). It
should be shown to the player, never applied silently. It is optional, because with A the player already has the old
autosave.

**One choice for the user**: after a successful save, A deletes the replaced copy, as stock does, only later. The
stricter alternative keeps the last replaced autosave as an extra listed save (`<id>_stonehearth_expanded_prev`, one save's disk
space). Default: delete it as stock does.

## Built: option A (`save_keep_old`, user yes 2026-11-22; merged 00265a0, no-dot names 676930f; in-game check PASS 2026-11-22 22:04)

- **Code** `native\hook\save_keep.h`, switch `save_keep_old=1` (default on) in `native\features.ini` and
  `packaging\features.player.ini` (`shexp_payload --check-features`: valid player file).
- **Two call sites**, both `patch_call`, byte-checked against the dumped 1.1.0.949 bytes:
  - **0x236855** (`remove_all` in `Client::Save`): the preceding `xor edx,edx; lea rcx,[rbp-48h]`, the `status` call
    before it (0x236845 -> 0x14B8710), and `create_directories` after it (0x23686B -> 0x14B3ED0).
  - **0x247B2C** (the metadata writer in the save's done callback 0x247B10): its argument setup
    `lea r8,[rcx+30h]; lea rdx,[rcx+10h]; mov rbx,rcx; mov rcx,[rcx+8]`, and the target 0x235760 through its thunk.
  - **Any difference**: REFUSED, stock.
- **The rules** (class `savekeep::Rules`, file operations behind an interface):
  - **A complete save** (`metadata.json` > 0 bytes) is renamed to `<id>_stonehearth_expanded_prev`, or the first free of
    `_stonehearth_expanded_prev2..99`.
  - **An unfinished folder** is renamed to `<id>_stonehearth_expanded_incomplete_<yyyymmdd_hhmmss>` (`_2..` if taken) and kept.
  - **A failing rename**: 10 tries 100 ms apart, then stock's `remove_all`.
  - **After the writer**: only the folder this same save renamed to `_stonehearth_expanded_prev*` is deleted, and only if the new
    `metadata.json` is > 0 bytes. A guard refuses any other path.
  - **Path text**: read from the engine's boost path (an MSVC std::wstring), accepted only inside `saved_games`;
    anything else is stock.
  - **Links are never followed** (security review of beta1, L5; branch `savekeep-junction-beta1`). The delete is
    `win_remove_tree`.
    - **Before**: links inside the folder were skipped, but not the folder itself. A junctioned `saved_games\<id>`
      (renamed aside by `before_delete`, which moves only the link) was listed as `<id>_stonehearth_expanded_prev\*`, which lists
      the junction TARGET's contents, and those were deleted.
    - **Now**: the entry's own attributes are checked first. A junction or symbolic link is removed as a link
      (`RemoveDirectoryW` / `DeleteFileW` do not touch the target) and never entered. That covers the folder itself and
      every folder inside, because the recursion passes the same check. Links inside are now removed as links rather
      than left in place, which had made the delete fail; the old copy is still deleted only after the new save is
      complete.
    - **Logged**: `hook.log` says "... is a junction / symbolic link: only the link was removed".
    - **Left open**: a folder swapped for a link between the check and the listing. That needs someone already writing
      into `saved_games` at that moment, and such a writer could delete the files itself.
  - **No '.' in the added names** (fixed after in-game run 1, below): the load list (`radiant:client:get_save_games`,
    `std__ios_base.c` ~:815) stores each folder under its name with the JSON path setter 0x1DC4D0, which splits the
    name at the first '.' (0x7ACA10, `memchr(name, '.')`). The first version named the kept copy `<id>.stonehearth_expanded_prev`: the
    list then held `list["<id>"]["stonehearth_expanded_prev"]`, an entry without `gameinfo`, and the save view's `_formatSaves`
    (stock and ACE) reads `v.gameinfo.save_version` of every entry, so after a crash the whole save list would break.
    Now `<id>_stonehearth_expanded_prev`, `<id>_stonehearth_expanded_incomplete_<time>`.
  - **Not ours, same cause** (possible `stonehearth_expanded_ace` fix after beta1, `roadmap.md` section 7): a save id
    that itself has a '.' is split the same way. ACE's "unique autosave files" (off by default) build the id in
    `save_view.js` `_saveGame` as `'auto_save ' + d.toLocaleString(navigator.language)`, with only `/\?%*:|"<>`
    replaced.
    - **The risk**: a UI language whose dates have dots (de-DE `22.11.2026, 21:24:17` -> `auto_save 22.11.2026,
      21-24-17`) breaks the whole load list at the first such autosave. Every one of them nests under `auto_save 22`.
    - **When it can happen**: our UI host sets the CEF locale to `en-US` (`uihost\main.cpp`). The engine's own browser
      passes no locale or `--lang` (none in the decompile), so CEF's documented default is `en-US` too. So with either
      browser the id is likely `auto_save 11-22-2026, 9-24-17 PM`, without a dot. Confirmed for the Modern host in the
      check's run 2 (`navigator.language` `en-US`, id `auto_save 11-22-2026, 9-24-17 PM`). The Classic browser has no
      DevTools port and is not checked.
    - **The fix, if it matters**: in our ACE mod, replace '.' as well when ACE builds the id. A small `_saveGame`
      override that only touches the id and leaves the shown name, which keeps the dots, as it is. Already-made dotted
      autosaves would still need a rename, and that rename would change player files, so it would be offered, never
      done silently.
- **Offline test** `native\test\save_keep_test.cpp` + `build_save_keep_test.cmd`:
  - **Every leftover combination**: the folder absent / complete / unfinished x `_stonehearth_expanded_prev`, `_stonehearth_expanded_prev2`,
    `_stonehearth_expanded_incomplete_*` each present or not x the rename works / fails 3 times / always fails x the save finishes /
    dies before the server / dies before `metadata.json` / `metadata.json` not written. 288 cases, each compared with
    stock's result from the same start.
  - **Sequences**: a crash then the next save, 10 autosaves, all 99 names taken, case and slash differences, the guard,
    `read_wpath` on fake wstrings.
  - **The load list**: a model of `get_save_games` (names split at the first '.'). Every listed folder must keep an
    entry of its own, and the kept save is in it under its own name.
  - **Links, on the real file system**: a scratch folder under `%TEMP%` with real junctions (`mklink /J`, no admin
    needed). Every junction target is inside that folder.
    - a junctioned folder: only the link goes, and its target keeps its files;
    - a junction inside a folder: the same;
    - the rules end to end on a junctioned `saved_games\auto_save`: the link is renamed aside, the new save written,
      then only the link removed; the save it pointed to is untouched, and the log line is there;
    - a plain folder with a read-only file is still deleted completely.
  - **Eight mutants** that must fail (7: the kept name with a '.' again; 8: `win_remove_tree` without the link check).
  - **Run**: merged at main 00265a0 with 6 mutants: 1758 checks PASS, all 6 mutants fail. The no-dot fix
    (branch savekeep-check) still has to be compiled and run.
- **ACE's autosave limit** (`auto_save_max_files`, default 3): ACE counts every list key that starts with `auto_save`
  and deletes the oldest when there are more (`save_view.js` `_deleteOldAutoSaves`). So `auto_save_stonehearth_expanded_prev` counts
  as an autosave. With unique files off (the only case where a `_stonehearth_expanded_prev` arises) there is normally one autosave, so
  ACE deletes a kept copy only after 3 or more crashes left kept copies, and then by the player's own limit, oldest
  first. Not changed; noted for the beta.
- **In-game check** `tools\save_keep_game_test.ps1` (beta A3, slot 'free for autosave check'), on a COPY of the 100
  save, to its own id `stonehearth_expanded_savekeep_check` (the autosave's engine call; the dev copy's real `auto_save` is never
  touched):
  - **(1)**: a save over an existing folder. Expected: renamed to `_stonehearth_expanded_prev`, the new save complete, then the old
    copy deleted; the two hook lines.
  - **(2)**: a save killed after the rename, while `server_state.bin` is written. Expected: `_stonehearth_expanded_prev` the same
    bytes as the save before; after a restart it is in the load list and loads (a marker in the town's saved
    variables proves which state loaded).
  - **(2b)**: the next save after the crash. Expected: the unfinished folder kept as `_stonehearth_expanded_incomplete_<time>` (same
    bytes), `_stonehearth_expanded_prev` untouched.
  - **(3)**: back as found. Every other entry of `saved_games` and `user_settings.json` compared with the start.
  - `-SelfTest <dir>` checks the kill-point watcher against a simulated save, and `-DryRun <dir>` the pre-checks.
  - **Run 1** (2026-11-22 21:23, main 6dc97f5, the first version with '.' names; `runs\_savekeep\20261122_212310`):
    4 of 5 PASS.
    - (1) PASS: rename, new save, old copy deleted after `metadata.json`.
    - (2) kill PASS: killed 711 ms into the save while `server_state.bin` was written (0 bytes so far). The kept copy was
      byte for byte the save before (155 MB), and the new folder held only `screenshot.png` + an empty
      `server_state.bin`. That is the moment that loses everything in stock.
    - (2) restart: loading the kept copy by its folder name worked (marker B: save 2's state). **FAIL**: the load
      list had `stonehearth_expanded_savekeep_check` without gameinfo instead of the kept copy (the '.' split above).
    - (2b) PASS: the unfinished folder kept as `_incomplete_<time>`, same bytes; the kept copy untouched.
    - (3) PASS: 29 entries as before, `user_settings.json` byte for byte.
    - One Lua error in launch 2, from the `citizen_equipment` mod while the in-game load tore down the first game
      (`equipment_policy.lua:299` get_id on a destroyed entity). Not ours.
    - Run 2 (with the no-dot fix) also checks that no entry of the whole list lacks `gameinfo`.
  - **Run 2** (21:50, main a1238c7, the no-dot hook; `runs\_savekeep\20261122_215008`): 3 of 5 PASS, and the hook part
    held.
    - (1) PASS; (2) kill PASS (727 ms in, the kept copy byte for byte); (3) PASS.
    - The load list is now right: `stonehearth_expanded_savekeep_check_stonehearth_expanded_prev=save_keep check 2`, and no entry of the whole list
      lacks `gameinfo`. The engine loaded that folder (`Loading save: "stonehearth_expanded_savekeep_check_stonehearth_expanded_prev"`, then
      `finished loading game`).
    - FAIL, from the check script itself, not the hook: the state marker read `nil`. A bulk rename of `.stonehearth_expanded_` in the
      script had also turned the probe's `t._sv.stonehearth_expanded_savekeep_marker` into `t._sv_stonehearth_expanded_savekeep_marker`, a plain
      field that is never saved. (2b) was skipped because of it.
    - Fixed for run 3: the key is `t._sv.skcheck_marker` (no 'stonehearth_expanded' in it), and the value `SKMARK-<x>` is also
      looked for in the saved `server_state.bin`. A probe that never reaches the save now shows as such. (2b) runs
      once the engine has logged loading the kept folder.
    - UI language: `en-US` (Modern host), so ACE's unique autosave id would be `auto_save 11-22-2026, 9-24-17 PM`,
      without a dot.
  - **Run 3** (22:04, main a1238c7 + the check script 42af56e, the no-dot hook; `runs\_savekeep\20261122_220358`):
    **all 5 PASS**.
    - (1) PASS: renamed to `_stonehearth_expanded_prev`, the new save complete, the old copy deleted after `metadata.json`.
      `SKMARK-B` is in save 2's `server_state.bin`.
    - (2) kill PASS: killed 762 ms in, while `server_state.bin` was being written (0 bytes so far). The kept copy is
      save 2 byte for byte, with `SKMARK-B` in its state.
    - (2) restart PASS:
      - the list shows `stonehearth_expanded_savekeep_check_stonehearth_expanded_prev=save_keep check 2`, and no entry lacks `gameinfo`;
      - the engine logged `Loading save: "stonehearth_expanded_savekeep_check_stonehearth_expanded_prev"`;
      - the loaded town reads `SKMARK-B`, so the state is the kept save's.
    - (2b) PASS: the unfinished folder was kept as `_stonehearth_expanded_incomplete_20261122_220652`, the same bytes as after the
      kill, and the kept copy was untouched.
    - (3) PASS: 29 entries as before, `user_settings.json` byte for byte, no `ui_host_failed.txt`. Only the check's
      own folders were deleted.
    - The only Lua error was the `citizen_equipment` one during the in-game load's teardown, as in runs 1 and 2.

## Short version (for the yes / no)

An autosave crash today deletes the old autosave before the new one is written, so a crash can lose both. Fix (native,
exact): rename the old save aside instead of deleting it, and delete it only after the new save is complete. Nothing
else changes, and it never deletes anything the game would not have deleted already.
