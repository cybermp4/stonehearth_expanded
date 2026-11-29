# session.json: the game side of the launcher's "last game ended unexpectedly" check (`session_file`)

Branch `startup-stall` (from main 940fb3b). Spec: the launcher chat's `docs\launcher_design.md` section 17 (worktree
StonehearthPerf-launcher-beta); reader: `launcher\src\ReportData.cs` `LastRun.Check`. Status: **built offline, offline
test below; in-game check pending (player-mode install, through the coordinator).**

## Format

`<game>\stonehearth_expanded\session.json`, player mode only (the hook's `g_playerMode`: features.ini next to the DLL, no
`SHEXP_FEATURES`); dev runs write nothing.

```
{"pid":N,"state":"running|exited|crashed","heartbeat":<unix s>,"phase":"menu|world","code":null|"0xXXXXXXXX"}
```

- `pid`: the game's process id (the launcher matches it with its own `last_run.json`).
- `code` is `null` unless `state` is `crashed`. The reader takes `code` as a string and falls back to Windows' crash
  record (`v.Code ?? code`), so a "0x0" for a normal state would show as "exception 0x0" in the report.
- `phase`: `menu` until the first game tick (`g_phase.gameTicks`, the server loop hook), then `world` for the rest of the
  session (a new game counts too; going back to the title screen does not switch it back).

## When it is written

| event | state | how |
|---|---|---|
| hook init (right after the engine build check, before mh_early's 3 s wait) | running | first write |
| every 30 s, and at once at the first game tick | running (+ phase) | heartbeat thread (polls every 1 s) |
| Exit in the game's menu | **exited** | the engine's `radiant:exit` (`0x1C9A40`) calls `TerminateProcess(self, 0)` |
| closing the window (X, Alt+F4) | **exited** | `0x885F00` logs "window closed.  exiting process", `TerminateProcess(self, 1)` |
| ExitProcess (CRT exit, libpng's fatal-error exits) | exited | `DllMain` `DLL_PROCESS_DETACH` with `lpReserved != NULL` |
| a fail-fast self-termination in the engine (CRT security-check failure 0xC0000409, invalid parameter 0xC0000417) | **crashed** + that code | `TerminateProcess(self, code >= 0xC0000000)` |
| an unhandled exception (access violation, ...) | **crashed** + the exception code | our top-level filter |
| killed from outside, power loss, hang + Task Manager | stays running (old heartbeat) | the launcher reads that as an unexpected end |

The game's normal exits never reach `DLL_PROCESS_DETACH` (they terminate the process directly), so the hook wraps the
engine's `KERNEL32!TerminateProcess` import (`patch_iat`): a call on its own process (pseudo handle or a real one with our
pid) writes the final state, then calls the real `TerminateProcess` unchanged; calls on other processes pass straight
through. If that import cannot be patched, no session file is started at all (a normal quit would otherwise look like a
crash).

## Safety

- The crash filter writes the file, then calls the filter that was installed before it and returns its answer (none:
  `EXCEPTION_CONTINUE_SEARCH`): WER, dumps and the exit code stay as without us. Re-entry (a filter that chains back
  to ours) returns `EXCEPTION_CONTINUE_SEARCH` at once. Ours is installed at hook init; if something installs its own
  top-level filter later (Breakpad, only with the game's `enable_analytics`), ours is not called and the launcher uses
  Windows' crash record instead.
- No allocation on the exit / crash path: the text is formatted into a static buffer without the CRT, the file is
  written with ntdll `NtCreateFile` / `NtWriteFile` / `NtSetInformationFile(FileRenameInformation)` / `NtClose` on NT
  paths and rename blocks built at init (Win32 file calls convert DOS paths on the process heap, which may be the thing
  that is broken).
- Always a temp file + rename: heartbeats `session.json.tmp`, the final write `session.json.ftmp`, so a heartbeat in
  flight never mixes into the final one. The first final state wins; the final write waits up to 250 ms for a heartbeat
  rename in flight (at ExitProcess that thread is already gone), heartbeats stop once the final state is set.
  **Launcher**: its uninstall list has `session.json` and `session.json.tmp`; `session.json.ftmp` can remain only if a
  final rename failed - please add it to the uninstall list too.

## Switch

`session_file=1` (default on, user rule): `native\features.ini` and `packaging\features.player.ini`. 0 = no file. Only
player mode writes anything, so `bench_run.ps1` needs no entry.

## Tests

Offline: `native\test\build_session_test.cmd`, then `native\build\test\session_test.exe`. Each end runs in its own child
process; the parent checks the file's exact format, pid, state, phase, code, heartbeat and the child's exit code:
- in process: running / menu / null at start, heartbeats every period, world written at once, no temp file left, ours
  is the top-level filter;
- `exit0` (radiant:exit) and `exit1` (window close, real handle) -> exited, exit codes 0 / 1;
- `failfast` -> crashed 0xC0000409, exit code 0xC0000409;
- `crash` (with an earlier filter) / `crash_noprev` / `crash_loop` (the earlier filter calls ours again) -> crashed
  0xC0000005, the earlier filter ran, exit code 0xC0000005 (not swallowed), no endless loop;
- `exitprocess` / `exitprocess_world`: session.h inside a DLL with the hook's DllMain rule, ExitProcess(0) while its
  heartbeat thread runs -> exited (menu / world);
- `other` (TerminateProcess on another process) and `freelib_detach` -> no change (running);
- `kill` from outside -> running with a recent heartbeat;
- `race` (1 ms heartbeats) -> the end wins; `world_exit` -> exited / world.

In game (player-mode install; slot through the coordinator): start, check `stonehearth_expanded\session.json` running / menu; load a
save, within a second `world`; leave with Exit -> exited; start again, close the window -> exited; hook.log line
`session.json: running (heartbeat 30 s); crash filter ...`. A crash can only be checked with a deliberate fault (not
part of the beta check).
