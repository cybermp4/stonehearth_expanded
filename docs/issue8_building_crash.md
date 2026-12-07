# GitHub issue 8: "crashed while building skulldos fort walls"

Issue: cybermp4/stonehearth_expanded issue 8, opened 2026-12-05. The player was on Beta 4 (launcher, payload and hook
1.0.0-beta4) with game 1.1.0.949 x64, Windows build 26300 and an AMD RX 7800 XT. The game crashed with 0xC0000005 after
about 98 minutes while the player placed walls in the building designer.

The report zip (`StonehearthExpanded_report_20261205_110010.zip`, 18.8 MB, downloaded with the user's OK on 2026-12-05)
was read as untrusted data in `C:\Dev\issue8_report\`, outside the repo. Nothing in it was run.

## Verdict

**It is a base-game crash: a use-after-free in the engine's A* code. Our segment heap turns that latent bug into a
crash. Our Lua fixes (buildfix, building_client_service, the building patches) are not involved.**

- The engine's `AStarPathFinder::OnSolved` reads the solved destination after the Lua "solved" callback has freed it. The
  base game's own `astar_search.lua` frees it.
- With the normal Windows heap (the base game, `Stonehearth.exe`), freed memory stays mapped. The stale read then returns
  the old value and nothing happens.
- Stonehearth Expanded starts the lower-memory copy `Stonehearth_Expanded.exe`, which runs on the segment heap
  (launcher `segment_heap=auto`; hook.log: "process heap ...: segment heap"). The segment heap can decommit a freed page
  at once, and then the same read faults. That is this crash.
- Our hook appears on the stack only as timing wrappers around the job loop (`hk_iter`, `hk_phase<5>`, `hk_job<0>`).
  They call through to the engine unchanged.
- Fix: `astar_solved_uaf_fix=1` (branch `issue8-onsolved-fix`). It makes `OnSolved` use the copy of the id it saved at
  entry, exactly as its other code paths already do. Details are below.

## The crash

The dump is `dumps\Stonehearth_Expanded.exe.18300.dmp` (10:59, pid 18300 = the 09:20 session). It was unwound with the
x64 unwind data of local copies of the exact modules: `stonehearthd.dll` TDS 5C33BC76 from the decompile project, and
the Beta 4 `lua-5.1.5.dll` and `stonehearth_expanded.dll` from `C:\Dev\shexp_release\pkg_d37b9c8f97` (the hook's PDB
names our frames).

```
exception 0xC0000005 at stonehearthd.dll+0xB8F090, thread 2248 (the server / main thread), read of 0x119DC6BE628
  0  stonehearthd.dll+0xB8F090   get_q8_b8f090: mov rax,[rcx+8]   (rcx = 0x119DC6BE620 = the destination)
  1  stonehearthd.dll+0xB4E780   AStarPathFinder::OnSolved +0xFA0
  2  stonehearthd.dll+0xB513AF   the A* step (astar_yes_search_exhausted_b500d0), its OnSolved call at 0xB513AA
  3  stonehearthd.dll+0xB50087   AStarPathFinder::Work (vfunc_2)
  4  stonehearth_expanded.dll    hk_job<0>+0x2D3      (timing wrapper)
  5  stonehearthd.dll+0xBA1DBF   jobs_executing_task
  6  stonehearthd.dll+0xB720FD   EntityJobScheduler
  7  stonehearthd.dll+0xB73724   FairTaskScheduler
  8  stonehearthd.dll+0x77BB66   Simulation::ProcessJobs
  9  stonehearth_expanded.dll    hk_phase<5>+0xBD     (timing wrapper)
 10  stonehearthd.dll+0x76BEBD   Simulation::LoopIteration
 11  stonehearth_expanded.dll    hk_iter+0x360        (timing wrapper)
 12  stonehearthd.dll+0x777A37   the server loop
```

The registers agree with this. At the call site, `r8 = rsp+40h` holds the step's local `closest` (the destination
pointer). In OnSolved that address is the spilled 3rd argument `[rbp+340h]` = 0x6C25BD940, which is `rax` at the crash,
and `rcx = *rax`. The read of `[rcx+8]` (the destination's id) hit a page that is no longer committed.

## Why the destination is gone

`OnSolved(this, path, &closest)` in the engine (decompile and disassembly of 0xB4D7E0, 6445 bytes):

1. 0xB4D81C reads `closest->id` (`get_q8`, `[dst+8]`) and saves it: `mov [rbp-60h], rax`.
2. It calls the Lua solved callback (`this+0x78`).
3. In the "solution accepted by callback" path, 0xB4E771 reads the id again through the pointer:
   `mov rax,[rbp+340h]; mov rcx,[rax]; call get_q8`. It stores the result in `this->solution_dst_id` (`this+0x168`).
   This is the crash.

Every other path uses the saved copy: 0xB4E061 stores `[rbp-60h]` into `this+0x270`, and 0xB4ED6A passes it to
`remove_destination` before clearing `closest`.

The callback is the base game's `stonehearth\components\pathfinder\astar_search.lua` (used by pathfinder_component.lua;
ACE 0.9.6.22c does not override it):

```lua
function AStarSearch:_on_solved(path)
   ...
   for _, cb in ipairs(local_solved_cbs) do
      if solved_cbs[cb] then
         cb(path)
         self:remove_destination(id, cb)    -- last cb: self._pathfinder:remove_destination(pathfinder_dst_id)
      end                                   --          and, if none are left, self._pathfinder:destroy()
   end
   return not next(self._destinations)      -- true = "solution accepted"
end
```

So for the last callback of a destination, the Lua removes the very destination that was just solved, inside the
callback. `remove_destination` (0xB4AA20 -> group remove 0xB91FD0) drops it from the pathfinder and the destination is
freed. When `_on_solved` then returns true, OnSolved's re-read at 0xB4E771 goes through a dangling pointer.

This happens on many solves in every game. It is harmless while the freed block stays mapped. It crashes only when the
segment heap has decommitted the page between the free and the read. That is rare, which fits a crash after 98 minutes.
Building in the designer drives a lot of pathfinding (builders, ladders, restocking), so more solves means more chances.

## What the report got wrong (fixed on branch `bug-report-v2`, see the last section)

- **"ACE off, Enabled mods (0)" was wrong.** The game log shows ACE loaded (`mod stonehearth_ace.catalog`, "patches
  applied (after stonehearth_ace)"), plus LostEms, Underground Building, Archipelago and more. hook.log's
  mod_hash_cache lines show 59 Workshop folders (ACE's 1577375188 among them) and 10 mods in the game's own mods folder.
  The report read only user_settings.json's "mods" section, which lists only mods the player switched in the mod
  manager. A subscribed mod that was never switched has no entry there, and the game still loads it.
- "Skulldos fort" is most likely a building template from one of those Workshop mods. The crash itself does not depend
  on the template: any building work with builders pathing can hit it.
- The report had no crash location. The player had to type everything, and left "steps" empty.

## The second dump in the zip (unrelated)

`dumps\Stonehearth.exe.21604.dmp` (2026-12-02 13:15): plain `Stonehearth.exe` with the stock Lua DLL and no hook. It
predates the Stonehearth Expanded install (launcher.log starts 2026-12-02 13:35 with "Not installed in this game yet").
It is a null read (+0x20) in `radiant::res::Animation::get_duration` (0x740470) on the client render thread, under
`RenderAnimationEffectTrack` / the effects list. That is a base-game client crash and not ours. It is noted here only so
nobody chases it as ours.

## The fix: `astar_solved_uaf_fix` (branch `issue8-onsolved-fix`)

- `hook\src\onsolved_fix.h`: the 15 bytes at 0xB4E771 become `mov rax,[rbp-60h]` plus two NOPs, so the solved id comes
  from the copy saved at entry.
  - It is the same value whenever the destination is still alive, because a destination's id never changes
    (`remove_destination` finds destinations by it).
  - It never reads freed memory.
  - `rcx`, the old call's argument, is not used after the call: the code stores `rax` and jumps to the shared exit.
- The hook checks everything before writing: the stock site bytes, the entry save, the store after the site, and the
  frame setup. It patches with every other thread suspended outside the 15 bytes, and logs `astar_solved_uaf_fix: ON`
  or `REFUSED ...`.
- The switch is `astar_solved_uaf_fix=1`, default on, in `hook\features.ini` and `packaging\features.player.ini`. 0 =
  the base game's code.
- Offline test `hook\test\build_onsolved_fix_test.cmd [stonehearthd.dll]` (run against the decompile project's copy, TDS
  5C33BC76): **17 checks, 0 failed; all 5 mutants fail as they should.** The test checks:
  - the stock / patched / changed-byte states on the real DLL;
  - that OnSolved writes `[rbp-60h]` exactly once (0xB4D821) and never takes its address;
  - the patched bytes run on a fake OnSolved frame whose destination sits on a **decommitted** page. They return the saved
    id and never touch the page, while the stock read (inlined) faults with the access violation from the dump. With a
    live destination, both give the same id.
- The hook builds (`hook\build.cmd`, worktree `C:\Dev\StonehearthPerf-issue8`).

### Still needs a game test (not done here: no game launches from this session)

1. Start a game on main + this branch. hook.log must show `astar_solved_uaf_fix: ON (... patched 15 bytes ...)`.
2. Play 10-15 min with building (the designer and builders at work) and check for no new script errors.
   Pathfinding behaviour cannot change: the stored id is the same.
3. Optional: the player's own setup (ACE plus their template mod) to repeat the designer session. The crash is rare, so
   a clean session proves little by itself. The offline test is the real proof for the mechanism.

### Follow-up worth considering (not built)

The segment heap turns any read-after-free that the base game "gets away with" into a possible crash. This is the first
one we have seen from a player. If more 0xC0000005 reports come in from `Stonehearth_Expanded.exe` with the faulting
address inside `stonehearthd.dll`, check the same pattern first: a pointer re-read after a Lua callback.

## The bug report tool (branch `bug-report-v2`, worktree `C:\Dev\StonehearthPerf-report`)

What the zip already had: stonehearth.log, the hook logs of the last 3 runs, launcher.log, install.json, launcher.ini,
features.ini / features.user.ini, summary.txt, system.txt, github_issue.txt, and the dumps when the player ticks the
box. All are redacted. The game log WAS in the zip; it was not in the issue text.

What was weak, and what the branch changes:

- Commit `2255d33c` (nothing new is sent):
  - The mod list counts every mod the game loads: Workshop and local mods, minus the ones switched off. This fixes
    "0 mods, ACE off".
  - The issue has one heading to type under instead of five.
  - The title names the crash.
  - summary.txt ends with the last lines of the game log and of hook.log.
- Commit `75c49f68` (new data in the issue text, held for the user's yes):
  - The hook's crash marker records where it crashed: module + offset, read / write and the address, the thread, our
    version, and a 16-frame stack.
  - Windows' crash record gives module + fault offset when our record is missing.
  - The issue shows the crash line, the first 8 frames with who owns each module, and the last 15 game log lines in
    a folded block.

With commit `75c49f68`, issue 8 would have arrived as "Bug: crash 0xC0000005 in stonehearthd.dll+0xB8F090" with the stack
above, and no dump download would have been needed for the first diagnosis.
