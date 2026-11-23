# Ember rendering profile (Modern UI, 200 save)

Run 2026-11-18 23:51, `runs\ui_profile_200_20261118_235144`. Setup: `tools\uihost_game_test.ps1 -Save 1794936607895
-Run '20|ui_render_profile.ps1 -WaitReady 420 -Speed 1'`, ACE + the dev copy's mods, Modern UI (ShUiHost / Chromium
156), 2560x1440, game at speed 1. Files: `summary.json`, a `.cpuprofile` per phase and per window opening.
`tools\cpuprofile_top.ps1` summarizes one.

## Steady state (each phase 60 s; renderer main thread, ms per second)
| phase | task | script | layout | style | Ember run loops | renders (self) | trace updates (callbacks) |
|---|---|---|---|---|---|---|---|
| idle (no window) | 87 | 43 | 1 | 1 | 21 ms/s | 2,360 / min (192 ms) | 13,629 / min on 1,739 URIs (731 ms) |
| citizens window | 204 | 44 | **30** (41 layouts/s) | 2 | 23 ms/s | 3,278 / min (229 ms) | 13,570 / min (710 ms) |
| carpenter workshop | 116 | 53 | 3 | 3 | 23 ms/s | 3,211 / min (258 ms) | 13,871 / min (914 ms) |
| character sheet | 115 | 49 | 3 | 4 | 24 ms/s | 908 / 30 s (85 ms) | 6,387 / 30 s (405 ms) |

- About 5 % of one core for the whole UI in steady state; frames on time (mean 33.5 ms = the 30 fps OSR rate; no
  long tasks). Ember re-rendering itself costs about 3-4 ms/s; trace callbacks about 12-15 ms/s.
- Biggest trace costs: one URI with ~160 updates/min at ~1 ms each in the workshop phase (158 ms/min; likely the
  workshop's usable-item tracker data), a progress-only call with ~190 updates/min (50-70 ms/min), and one URI
  with ~1,100 updates/min (35 ms/min, cheap per update).
- The citizens window adds ~30 ms/s of layout (41 layouts/s): something in its rows forces a layout per update.
  Worth a look later. It does not drop frames.

## Opening a window (first time)
| window | rendered from .. to (after the click) | main thread busy | longest task | renders |
|---|---|---|---|---|
| citizens | 0.6 .. 4.0 s | ~0.6 s | 96 ms (3 long tasks, 218 ms) | 2,710 |
| carpenter workshop | 0.3 .. 3.1 s | ~0.3 s | 58 ms | 977 |
| **character sheet** | 0.3 .. 3.5 s | ~1.1 s | **603 ms** | **5,118** |

- Most of each opening is **waiting for the game's data**. In the character sheet's 4 s window the main thread
  was idle 2.9 s. Its own JS (`citizen_character_sheet.js`) was about 60 ms.
- The character sheet's 603 ms freeze is one `{{#each}}`: the **Abilities tab** (ACE
  `citizen_character_sheet.html:234`): every job x every level x every perk, each perk with `{{#if}}`, four
  `bind-attr`s, a bound level number and an `{{i18n}}`. About 1,000 bound views (1,080 collection-item renders,
  2,474 metamorph views), 559 ms for that single list render, while the tab is not even showing. The data
  (`allJobData` = `App.jobConstants`) is the same for every hearthling and never changes. ACE keeps the sheet
  after the first open (stock destroys and rebuilds it every time), so with ACE it is the first open.

## Fixed: the perk lists as plain HTML (`app.js` `_shperfStaticPerks`)
The character sheet's Abilities tab and the job promotion menu (user: "sometimes has that issue too"; ACE builds it
every time it opens) both loop `{{#each view.allJobData}}` over every job x level x perk. Now Ember gets an empty
`allJobData` and the same markup is inserted as plain HTML (built once per session; the job data never changes).
The views' own code (`_updateJobsAndPerks` / `_updateJobPerks`: `[uri=..]`, `[imgLevel=..]`, `.lvlTitle`, perk
tooltips from the `name` / `description` / `locked` attributes) works on it unchanged. Ember 1.8 marks its blocks with
empty text nodes, so `.perkDiv:last-child` (ACE's styles) matches the same elements. Only for the four template blocks
we know (stock and ACE, sheet and menu, whitespace-normalized source kept by `_loadTemplate`); any other version is
left to Ember with a console line.

Harness check (synthetic job data, 40 jobs x 7 levels x 3 perks, edge cases: no icon / empty icon, empty name, no
levels, job without description, `"` `<` `&` in names): normalized DOM identical to Ember's for all four variants.

| variant | perks | Ember | plain HTML |
|---|---|---|---|
| sheet, stock | 819 | 167 ms | 7.8 ms |
| sheet, ACE | 429 | 172 ms | 4.9 ms |
| promotion menu, stock | 819 | 139 ms | 11.2 ms |
| promotion menu, ACE | 429 | 143 ms | 3.5 ms |

The real (ACE) character sheet view with the fix: created and rendered in 12 ms with that data. In game the list was
~2.5x larger (the 560 ms freeze).

**In game** (2026-11-19 01:21, `runs\ui_perkfix_200_20261119_012120`, main 7e3d73e builds + rebaked smods, 200 save,
speed 1, `ui_render_profile -Phases 'charsheet:20,promotion:20'` then `tools\uihost_charsheet_check.ps1`):

| character sheet, first open | before (23:51) | with the fix |
|---|---|---|
| longest task | **603 ms** | **none** (no task > 50 ms; longest run loop 40 ms) |
| renders | 5,118 | 89 |
| main thread busy (open window) | ~1.1 s | run loops 42 ms/s over 4.4 s |
| rendered from .. to (after the click) | 0.3 .. 3.5 s | 0.37 .. 0.59 s |

Abilities tab as before (check script + DevTools screenshot of the UI page): 165 jobs, 1,160 perks, a retired master
Cleric shows Cleric (8 perks unlocked) and Herbalist "Retired at: 4" (6 unlocked, 3 locked/greyed), level labels,
perk tooltip ("Healer Training ..."). Promotion menu: 165 jobs, the current job (Cleric) selected with its 8 perks.

**New, not the perk list:** with the promotion menu open, one trace (`object://game/89499899`, ~1.5 updates/s) costs
~33 ms per update (997 ms in 20 s; script 86 ms/s vs 46 ms/s with the character sheet). The profile shows jQuery HTML
parsing (`buildFragment` 181 ms, `parseJSON` 80 ms) and i18next (163 ms): something rebuilds HTML with translations on
every update. No freeze (one 66 ms task, run loops up to 58 ms), but it keeps the menu's rendering going until 4.2 s
after the click. Fixed below.

## Fixed: the promotion menu rebuilt itself on every inventory change (`app.js` `_shperfPromotionSkip`)
Profile: 901 ms of the promotion phase's 20 s sit under `promotion_tree.js:46`, the progress callback of the menu's
trace on the whole basic inventory (`stonehearth:basic_inventory_tracker`, `tracking_data: {*}`): every inventory
change sets `inventory_data`, and its observer `_updateTalismanData` (stock and ACE alike) empties `#content`,
rebuilds the d3 job tree, re-selects the job and re-makes the tooltip of every `.perkDiv` on the page (`i18n.t` +
`$(html)` each). On a 200-hearthling town the inventory changes ~1.5 times a second, ~33 ms each.

What that rebuild draws depends only on: for each job, whether its talisman is in the inventory
(`inventory_data[uri].first_item`, `talisman_uri` / ACE's `talisman_uris`), the job list (`_jobData` keys), the
hearthling's job data and allowed jobs (read once per opening), the starting job, the base job, the selected job and
ACE's job lock. The tree has a fixed size (978 x 468). Now the observer compares these with what the shown tree was
built from and skips the update when nothing differs; any difference (a talisman appears or goes, another job
selected, another hearthling) runs the original unchanged. ACE's `_clearSettings` (menu reused for the next
hearthling) forgets the stored inputs.

Harness test (`ShUiHost` standalone, the real ACE and stock `promotion_tree.js` with 8 made-up jobs, 22 inventory
updates), same result for both:
- 10 updates with the same talismans: 10 skipped, 0 tree builds (0-0.1 ms each; a full run was 2-2.6 ms with 8 jobs).
- After the skips, a forced full run with the same inputs gives the identical view HTML (Ember view ids aside), also
  with an allowed-jobs whitelist.
- A talisman appearing (cleric node turns available), ACE's alternative talisman going, another job selected, new
  hearthling data: each rebuilds once, as before. The observer fires once per update (no double registration).

**In game** (2026-11-19 02:30, `runs\ui_promo_citizens_200_20261119_023005`, main 459c967 rebaked, 200 save, speed 1):

| promotion menu open, 20 s | before (01:21) | with the fix |
|---|---|---|
| inventory trace callbacks | 997 ms in 30 updates (33 ms each) | 38 ms in 20 updates (1.9 ms each) |
| script / all main-thread tasks | 86 / 132 ms/s | 41 / 91 ms/s |
| Ember run loops | 61 ms/s, 31 over 16 ms | 17 ms/s, 2 over 16 ms |
| long tasks | 1 (66 ms) | none |
| renders | 341 | 91 |

Same look (DevTools screenshot of the UI page: tree, current job Cleric, its 8 perks, requirements). With the menu
open 10 s: 7 inventory updates skipped, 0 rebuilds. Opening still has one ~57 ms task: the one full build when the
hearthling's data arrives. ACE only hides the menu when it closes, so its inventory trace keeps running afterwards
(~1.8 ms per update, the original then does nothing): unchanged by the fix, as before.

## Citizens window (first profile: +114 ms/s main thread, 41 layouts/s)
Not the same kind of problem as above. The window's own JS is small (`citizens.js` 33 ms in 60 s). The extra time is
native renderer work: `(program)` 140 ms/s vs 26 ms/s idle, layout 30 ms/s. Found in the code (stock and ACE):
- The selected hearthling's portrait is re-requested (`/r/get_portrait/?...&cache_buster=<Math.random()>`, so the
  game renders a new headshot) each time that hearthling's row gets a new citizen object (`_update` observes
  `model` -> `citizenChanged` -> `setSelectedCitizen`). **Measured in game: rare.** `tools\uihost_citizens_probe.ps1`
  (02:33, 20 s): the rows' `model` observer fired 3 times in total over all 200 rows, none for the selected one, and
  0 portrait requests. Field changes (energy, status text) update the row's bindings without replacing the object.
  Not worth changing; nothing to decide.
- The same run: citizens window open 20 s, main-thread tasks 162 ms/s (91 with the promotion menu, 204 in the first
  profile), layout 23 ms/s at 14 layouts/s (first profile 41/s), script 40 ms/s as without it. What is left is the
  browser laying out and painting 200 rows whose bound values change (~20 bound renders/s); no wasted rebuild.
- The debug tools mod's dock checks `$('#titanstorm:visible')` every 300 ms (`debugtools/ui/debug_dock`), which forces
  a layout 3 times a second: 2 ms/s with the citizens window open, ~0 otherwise. Not worth changing.

## Next
1. Measure the waiting part of an opening: time from the click to each trace's first update (which request the
   game answers slowly; likely the hearthling's own trace with all its components).
2. Character sheet, first open in the 02:30 run: still completely empty (no name, stats, traits) 3.8 s after the
   click, while at 01:21 the first open had its data within 0.6 s. No console error. Either the game answered
   slowly that time or something holds the sheet's data; `uihost_charsheet_check.ps1` now waits up to 30 s for the
   hearthling's data and reports how long it took (`dataMs`). **Re-checked 02:36** (`runs\ui_sheet_open_200_20261119_023642`,
   same order: promotion menu, citizens window, then the sheet twice with `-SheetOnly`): first open (sheet not yet
   created) had its data after 0.21 s, Abilities tab correct (Cleric retired at 6 Master, 14 perks unlocked, 3
   locked, tooltip); the second open the same. Not reproduced, so not the perk-list fix; most likely one slow answer
   to that sheet's request.

Hotkey check in the same run: keys posted to the game window from a script did not reach the page (the game was
not the foreground window). The user then confirmed the hotkey fix in game (2026-11-19: build menu and town alert hotkeys work).
