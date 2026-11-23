# Build menu cost list: no trace while build mode is closed (PATCH 78 cost_list_hidden)

AOC comparison V-1258 (`docs\aoc_0979_changes.md`; read only, none of AOC's code). Branch `cost-list-hidden` (from main),
beta 2.

## The bug
- The building designer is made at load and hidden at once (`build_mode.js` `didInsertElement` -> `hideAllViews`:
  Ember `isVisible = false`).
- Its cost list (`building_designer_3/cost_list/cost_list.js`, `App.StonehearthBuildingCostListView`) asks for the
  usable-item tracker in `init`. Its answer comes after the designer was hidden, and calls `_installTrace`
  unconditionally.
- So the list follows every change of the town's items (the whole tracker as JSON to the page) from load on, also when
  build mode is never opened.
- `becameHidden` removes the trace, but it fires only on a change of visibility. So the trace stays until the player has
  opened and closed the designer once. From then on stock behaves: trace on `becameVisible`, gone on `becameHidden`.
- ACE replaces the file with its own copy, which has the same `init`, and its `_installTrace` also adds a job-change
  callback (`App.jobController.addChangeCallback`) that recomputes craftable items.
- Radiant shares one server trace per URI between all the views that follow it (`radiant._tracerMap`). The data stops
  only when no view follows the tracker any more.

## The fix
- `_installTrace` does nothing while the list is hidden (Ember `isVisible === false` on the list or any view around it)
  or before the tracker is known.
- `becameVisible` installs the trace when the list shows; `becameHidden` removes it as before.
- **Close (beta 2, user 2026-11-23):** closing the designer sends the list no `becameHidden` (see Results, in-game check).
  So the trace also ends at its first update once the list is no longer shown, on the next turn (this runs inside the
  trace's own update). The stock part does not apply that update; ACE's own handler applies it once, before ours runs.
- Opening the designer now behaves as every later opening already did in stock. The trace's first answer brings the
  current counts: right away when another view follows the tracker, otherwise one round trip later (242 ms on the 200
  save).

| part | where | switch |
|---|---|---|
| stock file (no ACE) | `patches\smod\stonehearth\ui\game\modes\build_mode\building_designer_3\cost_list\cost_list.js` (ships as its `.shdiff`): `_shperfShown`, the check at the top of `_installTrace`, and in its progress callback `_shperfDropHidden` | none (baked UI fixes have none) |
| ACE's copy | `mods\stonehearth_expanded_ace\ui\expanded_ace_ui.js`, fix `cost_list_hidden` | `mods.stonehearth.shperf_cost_list_hidden`, default on |

- The ACE part wraps `_installTrace` after `App.waitForGameLoad`. It checks the prints of `init`, `_installTrace`,
  `_destroyTrace` and `becameVisible`, and stands down if ACE changes any of them.
- A hidden list that already follows the tracker when the fix installs lets go of it (the designer is made at load).
- Its counts are in `ShperfAceUi.counts.cost_list_hidden`: "not traced while hidden", "not traced before the tracker",
  "traced while shown", "trace of a hidden list ended", "trace of a closed list ended".

## Tests
Build mode and the designer are two nested containers, both hidden at load, opened and closed as `build_mode.js`
does. Closing hides the designer, then build mode, so Ember sends the list no `becameHidden`.
- `tools\luarun\tests\ace_ui_fixes_test.html`, case `cost_list_hidden`, on ACE's real file: stock / fixed / default /
  switch words / junk / standdown / 5 mutations. The fixed run checks:
  - load: no trace installed at all, no job callback, no data;
  - open: the current count, and changes show;
  - closing tells the list nothing, then the first update ends the trace and the job callback, and later changes do
    not reach the list;
  - reopened: traced again with the latest count;
  - the designer hidden alone: `becameHidden`, as stock;
  - a list shown before the tracker answered: traced once it does.
  - The stock runs show both bugs: traced at load, and traced on after closing.
  - The new mutations (no drop check, no drop) are caught.
- `tools\luarun\tests\cost_list_stock_test.html`: the same scenario on the stock file (both bugs show), on our baked copy
  (fixed: the first update after closing is not applied), and 2 mutations (load check, close drop; both caught). PASS
  2026-11-23 (close fix); whole ace_ui_fixes suite PASS, 105 runs in 11 cases.
- Served over http, like `ace_ui_fixes_test.html`: /repo/ = this worktree, /src/ = the extracted stock smods, /ace/ =
  Workshop ACE.
- In game, `tools\cost_list_game_test.ps1` (200 save, `tools\cost_list_probe.ps1` through DevTools):
  - `-Mode measure`, on a build without the fix: page JSON per minute (all `radiant:get_events` answers), the tracker's
    updates, and renderer main-thread time. First as the game is, then with the cost list's trace removed. Then a census
    of JSON bytes per traced URI.
  - `-Mode check`, on a build with it: nothing traced while closed, the fix applied, item data shortly after the designer
    opens, gone when closed, and no tracker update in a closed minute.

## Results
Measured 2026-11-23 10:44-10:51:
- Setup: `cost_list_game_test.ps1 -Mode measure`; dev copy baked from beta1-rc3, so without the fix; Workshop ACE, no
  AOC; hook from this worktree; Modern; the 200 save at speed 1; build mode never opened.

| | page JSON per minute | tracker updates / min | renderer script / task time (ms per s) |
|---|---|---|---|
| A: as the game is (the hidden cost list traces the tracker) | 83.0 MB | 205 | 43.0 / 75.7 |
| B: the cost list's trace removed (`_destroyTrace`) | 20.4 MB | 0 | 43.5 / 73.2 |

- **The hidden cost list was the tracker's only subscriber.** With its trace removed, the server trace went too.
- **75 % of all page JSON:** the tracker sent 62.6 MB a minute, about 306 KB per update (AOC: 321 KB, 75 %).
- **Renderer main thread:** no change measurable in script time over a minute each. Task time was 2.5 ms per s lower,
  within the minute-to-minute noise.
- **Where the saving lands:** about 1 MB a second of JSON the game's client no longer builds and sends to the UI (over
  the pipe to ShUiHost in Modern), and the page no longer parses. That client-side cost was not measured here.
- **Census of what is left** (30 s, bytes per traced URI): `object://game/89328060` 1.16 MB, `89016664` 0.28 MB,
  `89499918` 0.24 MB (5 updates of ~49 KB), `52392337` 0.22 MB, `71596041` 0.10 MB, `89590979` 0.10 MB (578 tiny
  updates).
  - These total about 4.3 MB a minute of the 18.7 MB.
  - The rest of the page JSON is not trace progress of a traced URI (other event types). Not looked into here.

In game with the fix (`-Mode check`), 2026-11-23 11:20-11:23. Setup: dev copy from main 93b385f, Workshop ACE, the 200
save, Modern.
- **Load:** no trace, no server trace. The ACE fix 'applied' ("not traced while hidden" 1).
- **Opening the building designer:** traced, with the item data 242 ms after opening.
- **Closing it again (the same toggle): the trace STAYED.** A closed minute after that: 226 tracker updates, 78.6 MB of
  page JSON. Stock does the same.
  - Why: `_toggleBuildingDesignerView` closes with `hideAllViews()` (the designer's `isVisible` false) and then
    `this.hide()` (build mode's container).
  - Ember 1.8 toggles both in the render queue. The container's `_notifyBecameHidden` skips the designer (already
    `isVisible` false). The designer's own toggle then returns early, because an ancestor is hidden.
  - So the cost list never gets `becameHidden`, and its trace lives on after the first opening.
  - The offline cases closed a single hidden parent, so they did not have this order.
- **So the fix covers a session in which the building designer is never opened:** −62.6 MB a minute. After the first
  opening the trace is back for the session, as in stock.
- Close fix, built for beta 2 (user: "No, beta 2"): the list drops its trace from its own progress callback once it is
  no longer shown (the same `isVisible` walk), and `becameVisible` installs it again (section "The fix").
  - Offline: both suites PASS with the game's closing order.
  - In game: not checked again (the user: the in-game recheck goes to beta 3).

An earlier check run stopped at a probe bug: the page script was built in a double-quoted PowerShell string, so
`l.$()` became a PowerShell subexpression. Fixed.

## Left as they are (open items, after beta 2)
- The fixture list next to it (`fixture_list.js`, ACE's copy) traces the placeable-item tracker from its `init` in the
  same way, with no hide handling at all. In the census no single traced URI is large: the biggest is 1.16 MB per 30 s.
  Which URI is the placeable tracker was not checked.
- About 19 MB a minute of page JSON is left after the fix on the 200 save. Only ~4.3 MB of it is trace progress of a
  traced URI (census). The rest comes in other `radiant:get_events` entries: other event types, or progress of calls
  that are not traces.
  - Worth a look: the probe can count bytes per event type (`o.type`) and per call id instead of per traced URI.
  - Coordinator 2026-11-23: later, not for beta 2.
