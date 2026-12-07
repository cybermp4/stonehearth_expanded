# UI startup and load races: black screen, stuck Radiant logo, slice mode after loading, code-like text

Players report these often, mostly with ACE and other mods. Our benchmark runs hit the first one too:
`bench_run.ps1` detects "App.waitForGameLoad() never resolves", saves diagnostics and reloads the page once (like F5).

## Player reports and what fixes them
The list comes from a Steam thread on start-up and load problems (steamcommunity.com/app/253250/discussions/0/4407418214729027939).

| report | cause | fix |
|---|---|---|
| (a) black screen with menu music, F5 fixes it | a startup call never answers (rejected, timed out, or its answer lost), so `waitForGameLoad` never resolves, or the app never becomes ready | `app.js` retries, ShUiHost keeps the events, one-time reload (below) |
| (b) stuck on the Radiant logo, restart several times | the title screen fades the Radiant logo in, then shows the menu only after `waitForGameLoad` **and** the splash image's `onload`. No `onerror`, no timeout | same as (a), plus `_shexpTitleSplash`: a failed or slow (10 s) splash image no longer blocks the menu |
| (c) after loading a save, the world stays in slice mode, selected objects show no text, reloading fixes it | the game page loads after the save (the loading screen calls `radiant:reload_browser`). **Slice:** the vision widget (stock and ACE) reads the slice / x-ray state once after it renders, but the client restores the saved state only when the server answers and the terrain is ready (`subterranean_view_service` `on_server_ready`). The button shows "off" while the world is sliced. **No text:** the i18n race below | `_shexpVisionResync`: the widget asks again at 2, 5, 10, 20, 40, 60 s, ignoring answers to questions asked before a click of the player's. The text: i18n fix |
| "odd code-like text in menus and on objects" | **the i18n race, fixed 2026-11-18 (561bfd1 + ac5dba1, in main):** views built before the language files arrived showed `{{i18n}}` strings as "" or as raw keys, and ACE's locale was loaded under its display name | `app.js` waits for i18n before starting the UI and loads mod locales by namespace |
| (d) "bad load": the crafter window shows 0 available for every ingredient, queueing still works (user, 2026-11-22) | the crafter window's inventory trackers are asked for once, when its file loads, with no retry (section "Crafter window" below) | `_shexpWorkshopTrackers` (below) |

## Crafter window: every ingredient shows 0 available (user report 2026-11-22)
**Data path.** The counts in the crafter window (stock `ui/game/show_workshop/show_team_workshop.js` and ACE's copy, same
code here) come from `App.workshopManager.usableItemTrackerData`: the `tracking_data` of the player's inventory tracker
`stonehearth:usable_item_tracker` (server `services/server/inventory/useable_item_tracker.lua`), traced while a crafter
window is open. "Workshop required" comes from `workbenchItemTrackerData` (`stonehearth:workbench_item_tracker`,
traced always). Queueing does not use either (it goes through the job's order list), which is why it still works.
- `App.workshopManager.init()` runs at `$(document).ready` of that file, i.e. while `_loadModules` loads the UI files,
  before `_loadGameServices` and long before the game's services are certain to be up. It sends
  `stonehearth.inventory get_item_tracker_command` once per tracker and keeps the answer only in `.done`.
- The server rejects the call while it cannot answer ("could not dispatch" while the inventory service is not
  registered yet, the same failure as the job service above; "there is no inventory for player" before the player's
  inventory exists, `inventory_service.lua:89`), or the answer is lost (the event drain above, Classic engine).
  Then `usableItemTracker` stays null for the whole session: `pauseOrResumeTrackingItems` returns early on every
  window opening, the data stays `{}`, and `_findUsableCount` gives 0 for every ingredient. Only a reload helps.
- A second way: a trace whose child expansion fails is rejected for good (radiant `trace.js` `_expand_uri`:
  `childDeferred.fail -> deferred.reject`), so it never updates again. ACE's item-count trace expands every gold item
  (`stonehearth:loot:gold` items, `stonehearth:stacks`); a gold item that goes away while it is being expanded can
  kill it. Closing and opening the window starts a new trace (stock destroys it on close).
- None of the merged fixes covered this: the startup retry only covers the getters in `_shexpStartupGetters` while
  `_loadGameServices` runs, and the safety net only acts when `waitForGameLoad` never resolves.

**Fix (`app.js`, both engines, stock and ACE's copy):** `_shexpWorkshopTrackers` is installed at the start of
`_loadModules`, before the UI files load; a property setter on `App.workshopManager` wraps the manager as soon as
the file assigns it (no change to the stock or ACE file):
- opening a crafter window while a tracker is missing runs the manager's own `init` again (both getters; at most every
  2 s), so the counts arrive with the first opening;
- once the game UI is up, a missing tracker is asked for again at 3, 10, 30, 60, 120 and 240 s (`_shexpWorkshopCheck`;
  only on the game screen: the title page has no inventory);
- a tracker trace that fails, or delivers nothing within 15 s, is started again (at most 10 times each; the workbench
  trace through `init`, because only the manager knows how it traces it);
- a second trace of the same tracker (a late answer after asking again) is destroyed at once.
Nothing changes and nothing is logged while it all works; otherwise `stonehearth_expanded: crafter window: ...` console lines.

**Test (standalone harness):** `tools\uihost_startup_race_test.ps1 -Mode crafter` (racetest mod: the first getter of
each tracker is rejected with "could not dispatch", the crafter window's first item-count trace fails, the first
workbench trace never delivers; a crafter window "opens" 1 s after `waitForGameLoad`; at 25 s `crafter PASS` = 7 oak
logs available and the workbench known). `-Mode crafter_nofix` switches the fix off (stock behaviour).

Correction 2026-11-23: the 2026-11-22 crafter runs below had no ACE in the harness (the dev copy's mods folder has
none; the game loads ACE from the Workshop), so they ran the stock crafter window (the same manager code as ACE's).
Rerun with the Workshop ACE (C:\Dev\ace_workshop_0.9.6.21b, now the runner's default): `crafter` PASS (ACE's window).

| package (Modern engine) | mode | result (2026-11-22) |
|---|---|---|
| fix switched off | `crafter_nofix` | **crafter FAIL**: both trackers missing, 0 oak logs, workbench unknown after 25 s (one getter each, never again) |
| fixed | `crafter` | **crafter PASS**: asked again when the window opened ("item counts and workbenches not available (crafter window opened) - asking again"); its failed count trace restarted 1.1 s later and delivered; the silent workbench trace restarted after 15 s and delivered |
| fixed | `calls` (regression) | UI started after 15.3 s as before; no `stonehearth_expanded: crafter` lines |

**Crafter window opens empty: "undefined Crafting Orders" (1.1 item 28, user 2026-12-01, Modern, ACE).** The window
itself (`App.StonehearthTeamCrafterView`, created by `createWorkshop` with the job's `job_info_object`) traces that
object; its title, recipe list and orders all come from that one trace. When the trace fails (a child expansion
rejected, trace.js above) or never delivers, the view keeps no model and shows "undefined" until it is destroyed;
closing and reopening it does that (the user's workaround). **Fix (`app.js` `_shexpWorkshopViews`, branch
ui-fixes-1-1 f22c1b4):** `m.workshops` becomes a Proxy, so every crafter view put there is watched: a failed data
trace is started again 1 s later (`view._updatedUri()`), a trace without data after 15 s too, and a window shown
(`pauseOrResumeTrackingItems`) without data is traced again at once if its trace is older than 3 s; at most 10 times
per view. Console: `crafter window <uri>: <why> - tracing its data again`. A first harness run caught a break before
it shipped: called as `self._shexpWorkshopViews(m)` inside the setter, `self` was `window.self`, the throw stopped
ACE's `show_team_workshop.js` before `App.StonehearthTeamCrafterView` existed; now `this.` plus a try/catch.
Harness: `-Mode crafter` also checks this (`crafter view PASS`: the racetest job's first trace rejects, the second
delivers; the real ACE view class, title "Racetester"), with ACE 0.9.6.22b the report runs at 32 s (ACE asks for the
workbench tracker only when a window opens).

The first harness run of the fix found a real bug before it shipped: `_loadModules` runs while the application object
is created, before the global `App` exists, so the setter must be installed on `this` (an `App.` reference there left
the whole UI blank, 46 DOM nodes).

**What else in "the UI is messed up" can still happen after these fixes** (not reproduced; candidates from the code):
- Any other long-lived trace with a deep expansion dies the same way when one child fails (trace.js above), e.g. the
  citizens list, the top bar's counters, ACE's item traces: the widget freezes until the page reloads. Worth a
  console counter of trace rejections in a play test before changing radiant's trace.js.
- The same one-shot tracker getter elsewhere: the building designer's cost list (stock `building_cost.js`,
  `building_designer_3/cost_list/cost_list.js` and ACE's copy) and ACE's `planter.js` ask for the usable-item tracker
  once per view in `init`. A lost answer shows wrong "have" counts in that view until it is created again. Not covered
  by this fix (it only watches `App.workshopManager`); the same retry could be added per view if players report it.
- One-shot getters outside the startup list: ACE asks `stonehearth_ace.mercantile get_all_mercantile_data_command` once
  on `stonehearthReady` (`stonehearth_ace.js`) and reads mod settings once at `$(document).ready`; a lost answer
  leaves ACE's mercantile / shop UI empty for the session (an ACE fix: stonehearth_expanded_ace).
- Classic engine only: an event answer lost to a timed-out poll later in the game (a client stall over 60 s, e.g.
  a huge autosave) loses whatever call or trace update was in it; the Modern engine keeps those events.
- Per-window getters (e.g. `createWorkshop`'s `get_job_call`) fail silently once; opening the window again works.

## What the UI waits for
- The title screen (`ui/shell/title/title.js:109`, also ACE's copy) and the game UI (`root_view.js`, `game.js`,
  `mode_manager.js`) only appear after `App.waitForGameLoad()`. That is `app.js` `_loadingPromise`, resolved when
  **every** deferred of `_loadGameServices` resolves:
  - population, jobController, catalog, bulletinBoard and presenceClient each send **one** getter call in their
    `init` and resolve only in `.done`. ACE replaces three of these classes (job_controller, catalog,
    bulletin_board) with the same calls. The bulletin board resolves on its first trace update.
  - the resource_constants and happiness_constants data traces: first update.
  - `radiant.call_obj('stonehearth.job', 'get_all_job_data')`: resolved at the end of `.done`.
- Before that, `_loadModules` waits for `radiant:get_modules` and `radiant:get_loaded_manifests` (`.fail` only reports
  an error), then for every UI file, then calls `advanceReadiness`.
- None of these calls has a retry, and none of the deferreds resolves on failure. **One missing answer means a black
  screen for good**, and F5 helps because it sends everything again.

## How an answer goes missing
1. **The call is rejected.** "could not dispatch [method obj:stonehearth.job ...]" comes back while the server has not
   registered that service yet (slow with many mods), or jQuery's 60 s timeout fires (`object.js` `_docall`) while the
   game's client thread is busy loading.
2. **The answer is lost.** Results come back as `radiant_call_done` events through the `radiant:get_events` poll. The
   engine empties the whole event queue into whichever poll it serves next (`docs\ui_event_queue_fix_spec.md`,
   "Drain"), including a poll that jQuery already gave up on (60 s timeout) or that belongs to a page being
   reloaded. Those events are gone, and the call stays pending forever. Every stuck run's console has
   `poll failed:` lines. The standalone harness shows the same loss on every reload: it holds polls and gives events to
   the oldest waiting one.
3. **The `.done` handler throws** on unexpected data (`get_all_job_data`). The deferred is never resolved.

## Our stuck runs (diagnostics in each run folder)
| run | result | job data probe (re-sent when stuck) |
|---|---|---|
| 20261116_084439 B6_2w | stuck, 543 nodes | (no probe yet) |
| 20261116_103236 AB_door | crashed | `pending` twice (8 s without an answer) |
| 20261116_105224 AB_door_r2 | stuck after the reload too | answered, 26 chars, `jobs` null |
| 20261118_104636 load_ours_100 | stuck after the reload too | "could not dispatch" twice, about 50 s apart |

In all of them, `jobConstants` was the only startup value missing. In the last two runs the reload did not help:
the server's job service itself was broken in those experimental runs (it never became dispatchable, or it had no
job data). The UI cannot fix that, and the safety net does not loop on it. The players' case, where F5 helps, matches
causes 1 and 2.

## Fix
**`app.js` (baked into stonehearth.smod, both interface engines)**
- `_shexpStartupCall`: sends a getter again 1 s after a failure (5 s after the first minute), and again if there is
  no answer after 15 s; the first answer wins. It stops after 5 minutes. It is used for `radiant:get_modules` and
  `radiant:get_loaded_manifests`, and for the 5 service getters plus `get_all_job_data`.
  - The service getters are covered through `_shexpWithStartupRetry`: while `_loadGameServices` builds the
    services, `radiant.call` / `radiant.call_obj` route exactly the getters in `_shexpStartupGetters` through the
    retry, so the stock and ACE versions of the classes are covered without patching them. Every other call is
    unchanged, and only getters are listed (no side effects, so a second copy is harmless).
- The `get_all_job_data` handler always resolves (try/catch, a guard for a job without `description`).
- **Safety net (the player's F5):** if `waitForGameLoad` has not resolved 60 s after the page started, and nothing has
  moved for 30 s (no call answered, no file loaded, no service ready), the page reloads once. It does not reload again
  within 5 minutes (`sessionStorage` `stonehearth_expanded_ui_reload`). The console line names what it was waiting for, e.g.
  `waiting for: happinessConstants`. This covers what a retry cannot, such as a lost first trace update.
- `_shexpTitleSplash` (b) and `_shexpVisionResync` (c): `reopen`s of `App.StonehearthTitleScreenView` and
  `App.StonehearthTerrainVisionWidget`, applied before the views exist, so they also cover ACE's copies of both.

**ShUiHost (Modern engine)** `host_client.cpp` `RadiantResourceHandler`: if a `radiant:get_events` answer arrives for a
request CEF has already cancelled, its events are kept and put in front of the next poll's answer (`[host] kept /
delivered N bytes of events` in the log), capped at 64 MB. So with the Modern engine no call result or trace update
is lost to a timed-out poll or a reload. The Classic engine's own resource handler cannot do this. There, the
retries and the safety net cover it.

## Tests (standalone harness, `tools\uihost_startup_race_test.ps1`, ACE + the dev copy's mods)
The test mod `hook\uihost\test\startup_race\stonehearth_expanded_racetest` injects the failures.

| package | mode | result |
|---|---|---|
| main's app.js (no fix) | `calls`: job data "could not dispatch" 3x, population answer lost | **stuck**: no `waitForGameLoad` after 45 s, 345 DOM nodes |
| fixed | `calls` | job data answered on attempt 4 (3 s), population re-sent at 15 s; **UI started after 15.4 s**, 1,884 nodes |
| fixed | `trace`: happiness_constants never arrives on the first load | safety net after 20 s (test timings): "waiting for: happinessConstants - reloading the page once"; next load started in 0.5 s |
| fixed | `trace_always` | reloads once, then "already reloaded once, not again" (no loop) |
| fixed host | any reload | `[host] kept 10895 bytes of events from a cancelled poll`, delivered 16-25 ms later. Before this, the reloaded page's first trace updates were lost in the harness (data traces stuck) |
| main's app.js (no fix) | `splash`: the title splash image is a 404 (test mod `stonehearth_expanded_splashtest`) | `waitForGameLoad` resolved, **menu never shown** (20 s): stuck on the Radiant logo |
| fixed | `splash` | "title splash image failed to load, showing the menu without waiting for it"; menu visible after 3.7 s (the stock 3 s minimum) |
| main's app.js (no fix) | `slice`: the state answers "off" first, then "on" (restored late) | widget asked once; after 8 s it still shows **off** |
| fixed | `slice` | asked again at 2 s: "slice view is on but the widget showed the opposite - synced"; ON, height 30 |

Normal startups with the fix: about 0.5 s to `waitForGameLoad` in the harness, as before.

Not yet checked in game. The coordinator's checklist:
- The title screen and save auto-load still come up normally.
- The console has no `stonehearth_expanded:` startup lines on a normal start.
- `[host] kept` appears in the host log only after reloads or timeouts.
- Save a game with slice mode on, load it: the slice button shows ON, and one click turns slicing off.
