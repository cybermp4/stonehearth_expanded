# Play Vanilla crash in the clean-install test (2026-11-22 15:01)

What happened: clean_install_test run 20261122_145930 (branch launcher-backup adf6bdf), Play Vanilla (the stock game: stock
files, no hook). On the title screen, Load Game -> the old save copy (1766701307887, several of its Workshop mods missing)
-> the Different Mods window -> "Continue anyway". About 11 s later the game was gone. The same save loaded fine under Play
Vanilla in the 11:47 and 13:26 runs of the same test, so the crash does not happen every time.

Stock code only: no Expanded file was in place (Play Vanilla had restored all six managed files), and the hook was not
loaded. The Workshop pop-up local mod (stonehearth_expanded: one JS file, pop-up A, dismissed with Continue) was there,
as in the 13:26 run that loaded fine.

## Windows' record and the dump

- Application log, Event 1000: Stonehearth.exe 1.1.0.949, faulting module stonehearthd.dll (time stamp 0x5c33bc76), exception
  0xC0000409, fault offset 0x169CE4; Event 1001: BEX64.
- Dump: %LOCALAPPDATA%\CrashDumps\Stonehearth.exe.34792.dmp (66.5 MB; streams: threads, modules, the exception, no heap).
- RVA 0x169CB0 is the CRT's abort() (coordinator: the SIGABRT handler, then IsProcessorFeaturePresent(0x17) -> __fastfail).
  0x169CE4 is inside it.
- How it was read: no debugger is installed and tools\dumpinfo is source only (no builds while a measurement ran). So it was
  read with tools\dump_exception.ps1 and a read-only scan of the crashing thread's whole stack (0x4CF0 bytes). The scan kept
  the stonehearthd.dll values that follow a CALL in the stock DLL, mapped them with docs\re_symbols.tsv (nearest rva <=
  address), and looked the functions up in the decompile (decompiled_named, "// 180xxxxxx"). A stack scan also picks up
  stale values; the order below is by stack address (top = newest).

## The chain (thread 40996, the client's main thread)

Newest first, offsets from RSP:

| stack | rva | function | reading |
|---|---|---|---|
| +0x028 | 0x16DBA2 | FUN_18016db7c+0x26 | `terminate()`: calls the terminate handler (ptd+0x18), then abort 0x169CB0 |
| +0x058 | 0x12BD07 | FUN_18012b84c+0x4BB | the CRT's FindHandler (C++ EH): no way on -> terminate |
| +0x138 | 0x12D349 | FUN_18012d120+0x229 | `__InternalCxxFrameHandler` |
| +0x1A8 | 0x12E80D | __CxxFrameHandler3+0x6D | the frame handler for the frame being searched |
| +0x17D0, +0x18D0 | - | two EXCEPTION_RECORDs 0xE06D7363 (the throw and the nested unwind) | **thrown type `radiant::json::InvalidJson`** (`std::invalid_argument` -> `logic_error` -> `exception`); the object at +0x1988 |
| +0x1928 | 0x7AB69C | str_error_parsing_json_7ab4a0+0x1FC | the throw: a JSON value could not be parsed |
| +0x19F8..+0x1D18 | 0x1B3196, 0x153BCF5, 0x154DAD5, 0x432136 | internalJSONNode::decRef, push_back, jsonChildren::deleteAll, dm_object_chk_id_store | JSON nodes being released / copied inside a dm object |
| +0x1E28 | 0xAAE594 | radiant::om::DataStore::ctor_or_dtor+0x404 | **a DataStore being destroyed** |
| +0x1F28, +0x1F58 | 0x82B512, 0x846664 | luabind pointer_holder<shared_ptr<DataStore>> (vfunc_0 = its destructor) | Lua held it |
| +0x1F88 | 0x10D9FBB | str_finalize_10d9f00+0xBB | a Lua `__gc` finalizer |
| +0x20F8 | 0xC4FA8C | lua_code_shutting_down_script_host_c4f750+0x33C | **the client script host shutting down** (title screen -> game) |
| +0x2448..+0x25A8 | 0x23A466, 0x238E5E, 0x21D7FB | render entity, `radiant:client:ui_screen_changed`, client_load_progress | the save load |
| +0x2C78..+0x2E08 | 0x15387AB, 0x7AC09F, 0x153F606 | internalJSONNode::Fetch, str_expected_string_value_for_node, JSONNode::merge | config JSON (older frames) |
| +0x2F28..+0x30E8 | 0x200E3D .. 0x10FFB52 | ReactorDeferred function calls, rpc_dispatching_call | a UI rpc call |
| +0x3BF8, +0x3C48 | 0x1FAFDA, 0x2475FC | IBrowser::Request -> HttpDeferred lambda | the UI's HTTP request |
| +0x3D08, +0x3E48 | 0x22B7BB, 0x26228A | process_job_queue, client_core_entering_client_main_loop | the client main loop |

Reading: the UI's request (the load, after Continue anyway) runs the save load on the client's main thread. That shuts the
title screen's client script host down. Lua's `__gc` finalizers destroy a luabind-held `shared_ptr<DataStore>`, and while
that DataStore is destroyed, a JSON parse fails and throws `radiant::json::InvalidJson`. The exception leaves a destructor
(noexcept), so the C++ runtime calls `std::terminate()` -> `abort()` -> fail-fast 0xC0000409.

The stack also holds fragments of the player's config JSON (user_settings.json: "multiplayer" / "remote_connections_enabled":
false, the ACE "customize_embarking": false / "customize_immigrating": true block, graphics settings) and the save key.

## Likely cause: the known stock JSON race (A1)

docs\aoc_vanilla_bugs.md A1: the engine's shared static JSON constant nodes (true / false / ...) are refcounted
non-atomically from two threads. One of them can be freed while still in use, which ends in heap corruption (0xC0000374)
or in JSON that no longer parses. Config JSON is full of those true / false nodes. A DataStore whose JSON held a broken
shared node, destroyed at the script-host shutdown of a load, would throw exactly here. That this is A1 is a deduction (the
dump has no heap to prove it), but it fits: the same load passed twice before, and it is a timing race.

## Does Stonehearth Expanded hit it?

Not this cause: the hook's `json_fix=1` (on in native\features.ini and in the player file packaging\features.player.ini)
pins all 8 shared nodes and skips their release, so none of them can be freed. Play Vanilla is the stock game by design
(no hook, no fixes), so a player may see this crash there, as in the base game. Nothing to fix on our side; the clean
-install test reports such a crash as a FAIL of the vanilla step (it is a real crash) and the later game steps then have
no stock save.

If it shows up again under Play Vanilla: the same dump scan, and stonehearth.log copied right after the crash (the next
start overwrites it; this run's log was lost that way). If it ever shows up WITH the hook (Expanded), that would be new:
the hook log's json_fix line, and the dump.

## Again at 15:28 (the rerun), the other signature

The rerun (launcher-backup 5416c2b) crashed at the same step, Play Vanilla loading the old save after Continue anyway,
this time as ntdll.dll heap corruption: exception 0xC0000374, fault offset 0x112FC5 (Event 1000, 15:28:22). That is A1's
other known signature ("heap corruption (crash 0xC0000374)", aoc_vanilla_bugs.md). So it now happens in 2 of the last 2
runs (0 of the 2 before). No Workshop item had changed since 2026-11-14. Play Vanilla had restored all six stock files,
and the hook was not loaded.

The clean-install test now notes such a crash with Windows' record (no FAIL for the crash itself) and tries the Play
Vanilla load once more from the installed window. If that crashes too, the vanilla step FAILs as before, and so do the
base_hash_same steps that need the stock save.

### The second dump: the other thread

Stonehearth.exe.41232.dmp (15:28:24, same scan): thread 41316 is the SERVER's simulation thread, not the client's.

| stack | rva | function |
|---|---|---|
| top | ntdll+0x112FC5 | heap corruption detected (0xC0000374) while a block is freed |
| +0x01A90..+0x01C50 | 0x153BCF5, 0x154DAD5, 0x1535E1A, 0x153A842 | internalJSONNode::push_back, jsonChildren::deleteAll: JSON nodes copied / released |
| +0x01C80..+0x01DF0 | 0x1121D0F, 0x1125521, 0xD075F0, 0x1127A34 | a luabind callback (std::function on a luabind::object), deferred resolve, luabind::error |
| +0x01FB0 | 0x1110D20 | str_failed_to_retrieve_lua_call_handler: a Lua rpc handler |
| +0x02520, +0x02560 | 0x743A8F, 0x111043F | radiant::rpc::LuaModuleRouter: the call routed to a mod's Lua |
| +0x02960 | 0x10FFBF0 | rpc_dispatching_call |
| +0x02CF0, +0x02D50 | 0x111CA1B, 0x111DF0B | rpc_protobuf_reactor_dispatching: the call came over the client -> server protocol |
| +0x03550 | 0x75C937 | sim_core_processing_message_from_client |
| +0x035E0, +0x03610 | 0x13B71F4, 0x7A28EB | network_read_loop: the server's message loop |

So the first crash was the client's main thread releasing JSON nodes (a DataStore at the script-host shutdown). The second
was the server thread releasing JSON nodes (a Lua rpc call from the client, during the load). Two threads, each copying
and releasing JSON nodes during the same save load, end in a JSON error in one run and heap corruption in the other. That
is the A1 race (shared constant nodes refcounted non-atomically from two threads), as both of its known signatures. The
controls in rerun 2 (clean_install_test -VanillaControls) check whether anything of ours a Play Vanilla start still has
(the Workshop pop-up folder) changes how often it happens.

## Rerun 3 (2026-11-22 20:27, launcher-backup 86f144a): the controls

clean_install_test -VanillaControls loads the old save under Play Vanilla (Continue Anyway) in three set-ups:

| control | set-up | crashed |
|---|---|---|
| (a) | pure stock: no Workshop pop-up folder, user_settings scrubbed | 0 of 2 |
| (b) | only the Workshop pop-up folder (one JS file) | 1 of 2 (20:41, ntdll 0xC0000374 +0x112FC5) |
| (c) | as the test runs it (the folder, the download window's settings) | 0 of 1 |

Over the day, the loads with our Workshop JS and no hook crashed 3 of 7, and pure stock 0 of 2. Those numbers are too
small to separate the two (a 1-of-2 against 0-of-2 difference is chance-level).

A fourth crash came in the same run, at 20:46:02: the installed files started WITHOUT the hook (shexp_start --no-inject,
the "Steam's Play" case) died before the title screen with the same signature.

The two new dumps (same stack scan):
- Stonehearth.exe.41772.dmp ((b), the load): the server thread, network_read_loop -> sim_core_processing_message_from_client
  -> rpc_protobuf_reactor -> rpc_dispatching_call -> LuaModuleRouter -> a Lua call handler -> luabind deferred resolve ->
  internalJSONNode::push_back / jsonChildren::deleteAll -> heap corruption. The same chain as the 15:28 dump.
- Stonehearth.exe.45932.dmp (no hook, start-up): the client main thread, IBrowser::Request -> rpc_dispatching_trace ->
  TraceObjectRouter -> ReactorDeferred -> DataStore::vfunc_10 -> lua_data_recomputing_json_node -> load_from_json ->
  internalJSONNode::Fetch / push_back -> operator new -> malloc finds the heap already corrupted.

Neither stack has a frame of ours: the game's own rpc and trace handling, copying and releasing JSON, on both threads.
That is A1 in every mode without the hook (no json_fix): Play Vanilla and a start with Steam's Play. PLAY, with the hook,
has not crashed in any run. Our Workshop script makes only one engine config call (radiant:get_config, at the title
screen) and one HTTP probe that answers 404 without the hook.

A lead that is not one: "unrecognized object type 'boxed' in json_to_lua!" right before the 20:46 crash is in every
run's stonehearth.log (4 per start, crashes or not) and in the dev copy's log.

Also new in rerun 3 (not a crash): a stock save made under Play Vanilla, loaded with Expanded, opens the Different Mods
window with stonehearth_expanded_ace under "New" (the first run where that step ran with the ACE fixes mod in the
payload). The earlier note "a new mod does not open the window" is wrong for this case. base_hash_same test 1 and the
steps after it (the Expanded save, test 3) FAIL from it.

## Rerun 5 (2026-11-22 21:57, launcher-backup d983adb): with the hardened pop-up script

The pop-up script now makes no engine call before the title screen (the hook check once, 1 s after it; one config read
5 s after it; docs\launcher_design.md section 20). Play Vanilla with the Workshop copy loaded the old save ("in game 101 s
after Load", 22:00:36) and died right then: ntdll 0xC0000374 at +0x112FC5 (22:00:35, Stonehearth.exe.39856.dmp), the
same A1 signature. The script's only calls had been at the idle title screen, about 100 s before. The no-hook start of
the same run (Classic, the baked copy) came up, showed pop-up B and exited cleanly. The overnight control run (5 pure
stock vs 5 with the Workshop folder, taking turns) is armed to count the rates.

## The control run (2026-11-23 00:28-01:06, a843f1e): it is the stock game

Overnight, Discord closed, the old save under Play Vanilla (Continue Anyway), (a) and (b) taking turns:

| control | set-up | crashed |
|---|---|---|
| (a) | pure stock: no Workshop folder, no stonehearth_expanded_* keys | 1 of 5 ((a) 3, 00:40:50) |
| (b) | only the Workshop pop-up folder (the hardened script) | 1 of 5 ((b) 1, 00:33:24) |
| (c) | as the test runs it | 1 of 2 (01:00:26, then the retry loaded) |

All three: ntdll 0xC0000374 at +0x112FC5, A1's heap-corruption signature. The pure stock game crashes at the same rate,
so this is the base game's own crash (stock bug A1), not something of ours: the coordinator's rule ("if (a) also crashes:
a stock issue, a beta-notes line"). Over all of 2026-11-22/23, Play Vanilla loads of this save crashed in roughly 1 of 5.
PLAY (the hook, json_fix) has not crashed in any run.

Also seen twice under Play Vanilla (pure stock (a) 1 on 11-22, (b) 4 here): after Esc -> Exit Game -> Yes the stock game
took more than 3 minutes to close (a slow exit, no crash record).

Suggested beta-notes line: "Play Vanilla, and starting the game with Steam's Play button without the launcher, run the
base game without Stonehearth Expanded's engine fixes. The base game can then crash while loading a save (about 1 in 5
loads of a big modded save in our tests), as it does without the mod; start with PLAY to avoid it."
