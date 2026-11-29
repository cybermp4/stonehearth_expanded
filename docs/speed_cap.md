# Game speed cap by town size (`speed_cap`, on by default since 2026-11-22; built 2026-11-21)

User decision from the 2026-11-20 play test (play-test note 26): on the 200 save at 4x the fighters had trouble pathing
into combat and arrived one at a time. 2x still struggled; at 1x they ran in fine. Cause: the AI gets the same real-time
job budget per tick at every game speed, so at 4x each unit gets about a quarter of the pathfinding per game second. Our
4x switches (`job_trim_speed_max=2`, `gc_floor_ms=2`) narrow the gap but do not close it (pt4x_200: 16.2 ticks/s at 4x,
about 3.2x real time).

## What it does

| town (hearthlings) | speeds you can pick |
|---|---|
| up to 80 | pause, 1x, 2x, 4x (stock) |
| 81-100 | pause, 1x, 2x (4x greyed out) |
| above 100 | pause, 1x (2x and 4x greyed out) |

- **Town** = citizens of non-NPC players (`get_non_npc_populations()`, `get_citizen_count()`).
  - In single player that is your town.
  - In multiplayer it follows the game's option **"Enable Client Game Speed Control"** ("Allow other players to control
    the game speed"; user decision 2026-11-21, play-test note 26):

    | option | who sets the speed (stock) | what the cap counts |
    |---|---|---|
    | on (stock default) | every player | **all player towns together** (two towns of 50 count as 100) |
    | off | only the host | **the host's town** |

    The texts then say what was counted: "(all towns together)" or "(the host's town)" in the tooltip, and "all towns
    together have N" or "the host's town has N" in the notice. With one town they stay plain.
- **Greyed-out buttons** have a tooltip: "Disabled above 80 hearthlings: units can't path fast enough at this speed."
  (100 for the 2x button). Clicks and the hotkeys do nothing.
- **Step-down.** If the town grows past a cap while the game runs faster, the game drops to the allowed speed once. A
  notice above the speed buttons stays for 8 s, for example: "Game speed lowered to 2x: the town has 81 hearthlings.
  4x is off above 80 hearthlings: units can't path fast enough."
- **Re-enable.** When the town shrinks below a cap, the buttons work again. The game does not speed up by itself.
- **Pause** always works. Unpausing (the play button, the pause-toggle hotkey, a closed dialog) comes back at the allowed
  speed.
- **Loading a save** that was saved at 4x with a big town: the saved speed is lowered quietly before the game starts.
  There is no notice, because nothing ran faster. ACE's "load paused" option still loads paused.

## Switches (`user_settings.json`)

| key | default | meaning |
|---|---|---|
| `mods.stonehearth_expanded_bugfix.speed_cap` | `true` (since 2026-11-22) | `false` turns the cap off; read live (no restart) |
| `mods.stonehearth_expanded_bugfix.speed_cap_4x_off_above` | `80` | above this many hearthlings, 4x is off |
| `mods.stonehearth_expanded_bugfix.speed_cap_2x_off_above` | `100` | above this many, 2x is off too (1x only) |

**In game (beta 3, user decision 2026-11-26):** Settings, System tab, "Stonehearth Expanded" block: **Speed limit by town
size**, On / Off.
- It saves the cap's own switch `mods.stonehearth_expanded_bugfix.speed_cap` (`true` / `false`) with `radiant:set_config`. The
  engine's `ScriptHost::get_config` / `set_config` share one process-wide config, so the server sees the new value at its
  next read, with no restart.
- The cap is installed whatever the switch says at load, and every count reads it. A count runs at every speed request
  (pause and dialog resume included) and every 1 s while the game runs. The Settings window is opened from the paused
  game menu, so closing that menu (the dialog resume) applies the change at once.
- Off: no cap; the widget field is removed, so the speed buttons are stock again. With the switch off from the load, the
  game behaves exactly like stock (offline test A).
- On again: capped at the next count. If the game runs faster than the town allows, it steps down once, with the notice
  (the widget counts step-downs from 0 again after the field was gone).
- Row note: "Turning this off is not recommended for large towns: ...". Texts go through `T()`
  (`settings.speed_cap.*` in `stonehearth_expanded_en.json`).
- The label was shortened from the suggested "Speed limit for large towns", which was 229 px in the 215 px label column
  (settings harness). "Speed limit by town size" is 204 px.
- Multiplayer: the host's setting counts, because the speed is the server's.
- In game: still to check, in the slot queue. `tools\speed_cap_game_test.ps1` step 4b does what the option does, saving
  the switch with `radiant:set_config`. Off: 4x passes, the widget field is gone and the buttons are stock. On again:
  4x is capped and greyed.

On by default since 2026-11-22 (user; off: `mods.stonehearth_expanded_bugfix.speed_cap = false`). Play test: in the default set of
`tools\playtest.ps1` (row 17 in `docs\playtest.md`); on the 200 save it leaves only 1x, so the 4x rows need a launch
with `-NoSpeedCap`. Benchmarks: `bench_run -Speed` above 1 turns the cap off for the run (`-KeepSpeedCap` keeps it), so
the speed asked for is the speed measured; `-Playtest` passes `-NoSpeedCap` to its dry run. Other game scripts that ask
for 4x (backpack_game_test, build_plan_timing_test, devfix_game_test, scaling_make_saves, ui_render_profile) do not:
on a town above 80 they run capped.

## How it works

**Server** (`mods\stonehearth_expanded_bugfix\stonehearth_expanded_bugfix_server.lua`, guard `speed_cap`; baked as
`stonehearth/stonehearth_expanded/bugfix_server.lua`). Speed requests from anywhere go through the game speed service: the widget,
hotkeys, the pause toggle, dialog resume (`remove_pause_request`), and the debugtools console (`set_game_speed_command`).
So the cap is enforced there.

- **Wrappers on the instance.** The service instance (`stonehearth.game_speed`) gets two wrappers (instance fields). Each
  calls whichever class method is live, so stock's and ACE's behaviour stay as they are:
  - `set_game_speed(speed, user_set)`: a speed above the cap is lowered to the cap. Pause and allowed speeds pass
    unchanged (console 3x becomes 2x above 80).
  - `on_game_load_complete_command`: a saved speed above the cap is lowered before the class method restores it.
- **ACE.** ACE does override the service: `stonehearth_ace/monkey_patches/ace_game_speed_service.lua` adds the
  "load paused" option and a `stonehearth:game_speed:changed` event, mixed in during ACE's own `required_loaded`. So the
  cap installs at the first game loop, after every mod's patches. It accepts two shapes, both span-checked:
  - the stock class (`game_speed_service.lua:64-69, 91-103`);
  - ACE's patch of it (`ace_game_speed_service.lua:7-22, 25-35`, whose `_ace_old_set_game_speed` is the stock
    `91-103`).
  Anything else makes it stand down: `speed_cap: NOT installed (...)`, and the game is stock. It also stands down if the
  instance is already patched, if `is_anarchy_enabled` is not the stock one (`game_speed_service.lua:129-131`; ACE keeps
  it), or if AOC is installed.
- **What is counted.** Each count reads the option through `stonehearth.game_speed:is_anarchy_enabled()`, the stock
  `_sv.anarchy_enabled` that the call handler checks before it lets a non-host set the speed.
  - On: all non-NPC towns together.
  - Off: the population of `_radiant.sim.get_host_player_id()`, the host that `validator.is_host_player` checks
    against.
  - No host id, or a host without a population: the sum.

  The option is read again at every count, so a change in game applies at the next check (within 1 s while running).
  Where the option is set:
  - The in-game **Esc → Multiplayer → settings** dialog. It shows the real value and calls `set_anarchy_enabled_command`
    on OK.
  - The new-game Multiplayer settings, with a **stock quirk**: `game_creation_service.lua:670-672` (and ACE's copy,
    `ace_game_creation_service.lua:137-139`) applies the box only when it is checked. A new game starts with the option
    on, so unchecking it at creation does nothing. Only the in-game dialog switches it off. That is stock behaviour and
    is not changed here.
- **1 s check.** A real-time interval (it runs while the game runs) recounts the town. When the game runs faster than the
  cap, it steps down once through the class's `set_game_speed`, so ACE's event fires. It also lowers the requested speed,
  so a later unpause or dialog resume comes back at the cap. While paused it only lowers the requested speed. While a
  save is still loading (engine paused, `curr_speed` only shown), it lowers both quietly.
- **Data for the widget.** The service's datastore carries
  `_sv.stonehearth_expanded_speed_cap = { population, max_speed (absent = no cap), no_4x_above, no_2x_above, count_mode ('all' /
  'host'), towns, stepdowns, last_from, last_to, last_population, last_limit }`. With the switch off, AOC installed, or a stand-down, the field is removed (a
  save made with the switch on keeps it otherwise), so the widget is stock.

**Widget** (`patches\smod\stonehearth\ui\game\widgets\game_speed\game_speed.js/.html/.less`, full copies of the stock
files plus our part, marked `[stonehearth_expanded]`; ACE does not override the widget). The buttons get a bound `shexpCapped` class:
35 % opacity, grayscale, Stonehearth's arrow cursor (`.arrowCursor`, like the stock disabled buttons; until beta 3 a
plain `cursor: default`, which showed the Windows arrow: beta 3 list U5, see ui_host.md). Their click handlers return early while capped, and the hotkeys click the button,
so they do nothing either. While capped, the tooltip is replaced by ours (the stock title plus the reason), and the stock
tooltip comes back when the cap lifts. The notice shows only for step-downs made while the widget is up, not for older
ones after a UI reload.

**Logs** (`stonehearth.log`, prefix `stonehearth_expanded_bugfix: speed_cap:`):
- `switched on (4x off above 80, 2x off above 100 hearthlings); installs at the first game loop; the switch is read
  live`, then `applied`. With the switch off at load: `off in the settings now (mods.stonehearth_expanded_bugfix.speed_cap = false);
  installs at the first game loop anyway (...)` and later `installed, off in the settings (...; read live)`;
- `switched off in the settings (mods.stonehearth_expanded_bugfix.speed_cap): no cap` / `switched on in the settings
  (mods.stonehearth_expanded_bugfix.speed_cap): capped again` (once per change during the game);
- `counting all player towns together (k): N hearthlings` / `counting the host's town (player_1): N hearthlings`
  (at the start and whenever what is counted changes);
- `on (stock service | ACE's patch of the service; ...; counting ...; town now N, top speed Nx | any)`;
- `N hearthlings: top speed 2x (k changes)` (first 20, then every 50th);
- `the town grew to N hearthlings (above 80): speed 4 -> 2 (step-down k)`;
- `speed 4 asked for with N hearthlings: set to 2 (k times)` (a request clamped; first 5, then every 50th);
- `the save loads with N hearthlings: saved speed 4 -> 1`.

## Tests

Offline (`tools\luarun\tests\speed_cap_test.lua`, both Lua DLLs, PASS 2026-11-21). The test loads the real stock
`game_speed_service.lua` + `game_speed_call_handler.lua` and ACE's `ace_game_speed_service.lua` (workshop 1577375188),
and drives them through the real call handler as the UI does:
- A: switch off = stock in 300 random op sequences (requests 0-4, host / non-host, anarchy on / off, dialog pauses, towns
  0-250, the 1 s check): same engine calls, speeds and return values, with the stock and the ACE service. No field, no
  wrappers. A stale field from a save is removed.
- B: switch on, town never above 80: the same 300 sequences are identical to stock.
- C: switch on, towns 0-250, 300 sequences. Every engine speed set stays within the cap at that moment, and after each
  check curr and requested speed are within it too. Step-down data checked (67 step-downs).
- D: clamp. 81-100 gives 2x, 101+ gives 1x. Exactly 80 / 100 are not "above". 3x becomes 2x. Pause passes. ACE's event
  carries the clamped speed.
- E: step-down once per crossing: 4x to 2x at 81, then to 1x at 101, or straight from 4x to 1x. Paused or dialog-paused:
  no engine call, and the game resumes at the cap.
- F: the buttons re-enable when the town shrinks, with no automatic speed-up.
- G: loading a 4x save. Big town: lowered quietly, engine paused until load complete, then 1x. Small town: 4x as stock.
  ACE load-paused stays paused. The wrapped load-complete lowers the request by itself.
- H: what is counted, with the stock and the ACE service.
  - Option on (a new game's default): all non-NPC towns together; a third town counts.
  - Option off: only the host's town. Another town may grow to 500 without a cap; the host growing to 81 steps down.
  - Switching the option in game (`set_anarchy_enabled_command`) changes the count at the next check, both ways: on
    gives 581 and 1x, off again allows 2x without speeding up. Also checked when only the mode changes and the number
    stays the same.
  - No host id, or a host without a town, gives the sum. In single player the count is the same with the option on or
    off.
  - A two-player save loaded at 4x: option off, host 75 runs at 4x; option on, 75 + 47 = 122 runs at 1x.
  - A non-host request without anarchy is still ignored (stock).
- I: custom thresholds; population errors give no cap (3 log lines at most); stand-downs (AOC, moved stock function,
  `is_anarchy_enabled` not stock, pre-patched instance, bad thresholds); ACE mixed in before our `required_loaded`.
- J (beta 3, the switch read live; stock and ACE 0.9.6.22):
  - On to off in a capped game: 4x passes at the next request, the widget field is removed, and a town grown to 250
    gets no step-down.
  - Off to on while running at 4x: one step-down to 1x with fresh widget data, once.
  - Switched while dialog-paused: the resume applies it either way (off: back at the requested 1x, no speed-up; on: 4x
    comes back capped at 1x).
  - Off at load: a 4x save loads at 4x as stock, and switching on later steps it down.
  - A pause request after switching on publishes the cap, so the buttons follow while paused.
  - One log line per change.

Mutation check: each of these fails the test: wrong boundary (`>=`), no clamp, no step-down, no quiet lower on load, no
request lower while paused, largest town instead of sum, the option inverted, always the sum, the sum in host mode, the
host fixed to player_1, a mode change not published, the switch ignored, no recount on a pause request, and the field
kept while off.

Settings (`tools\settings_harness`, ACE 0.9.6.22, viewport 1400x1100: all three of nothing saved / `?cap=0` /
`?cap=1` ALL OK, 2026-11-26). The checks:
- the row comes right after "Multiplayer compression", with On / Off;
- the note warns against turning it off in large towns;
- the tooltips give the limits, "applies at once" and the host's setting, with no restart text;
- the row starts as saved (nothing saved = On), and picking the other option shows no restart note;
- OK saves `mods.stonehearth_expanded_bugfix.speed_cap` as a boolean, both ways;
- the label fits its column;
- the System rows read Discord status / Multiplayer compression / Speed limit by town size / Join through Discord.

At the pane's default 1024x768 the "buttons on top" check fails on main as well: the harness needs a viewport about
1000 px high.

Command (stock files from `stonehearth_expanded_smods\original\stonehearth.smod`, the ACE file from the workshop smod):
`luarun.exe <lua dll> speed_cap_test.lua <game_speed_service.lua> <game_speed_call_handler.lua> <ace_game_speed_service.lua> mods\stonehearth_expanded_bugfix\stonehearth_expanded_bugfix_server.lua`

Widget (`tools\luarun\tests\speed_cap_widget_test.html`): open it in a browser. It loads the patched `game_speed.js`
with stubbed Ember / jQuery / tooltipster and runs 35 checks: stock without the field, capped buttons and tooltips at 90
and 101, clicks ignored while capped, pause toggle, notice texts (one town, all towns together, the host's town), no
repeat notice, re-enable, field removed (stock tooltips back), the switch on again at 4x (the notice shows), no notice
for old step-downs after a UI reload, and cleanup. PASS in Chromium (browser pane, 2026-11-26).

**In game: PASS** (2026-11-21, `tools\speed_cap_game_test.ps1`, 200 save 1794936607895, ACE, Modern UI engine). Two runs,
each with 0 failed checks. The log said `speed_cap: on (ACE's patch of the service; ...)`. There were no NOT applied /
installed / failed lines and no game_speed script errors.
- Run `runs\_speedcap\20261121_053317` (main abc9713, thresholds 252 / 253, so the town starts uncapped):
  - 4x ran at 4x.
  - One more citizen (253): stepped down to 2x once. The notice read "Game speed lowered to 2x: the town has 253
    hearthlings. 4x is off above 252 hearthlings: units can't path fast enough." 4x was greyed with the tooltip
    "Disabled above 252 hearthlings: ...".
  - Another citizen (254): stepped down to 1x, with both buttons greyed and both tooltips.
  - 4x / 2x requests stayed at 1x. Clicks on the greyed buttons changed nothing. Pause gave 0, and the pause toggle came
    back at 1x.
- Run `runs\_speedcap\20261121_053015` (main 65de942, thresholds 205 / 206, so the town is capped from the load):
  - Both buttons were greyed from the load, with both tooltips (screenshot `widget_tooltip.png`).
  - 4x asked gave 1x; clamps and clicks as above.

**The 200 save is a two-player save:** player_1 (the user's town) has 205 citizens and the absent second player
steam_1 has 47, so the cap counts 252. The town icon in the UI shows player_1's own count (207 after the two added
citizens). With the default 80 / 100 this changes nothing on that save. Those runs counted the sum in every case. The
user then decided the rule (2026-11-21): the count follows "Enable Client Game Speed Control" (see "What it does"). With
that option off, this save counts player_1's 205.

**Notice position, fixed after the in-game runs:**
- In a multiplayer game the stock chat button (`chat.less` `#chatButton`: bottom 40px, right 7px) covered the notice's
  right edge (run 053317, `step_down_notice.png`). The notice moved to `right: 60px`.
- The re-check (run `runs\_speedcap\20261121_061946`, main 035fe48, PASS, all checks as above) showed the chat button
  clear. But ACE's slice / x-ray / heatmaps buttons beside the speed buttons covered the last line, and that happens in
  every ACE game. The notice now sits at `bottom: 66px` with `z-index: 100`. This last move still needs a look in game,
  or in the next play test.

The script runs only when `game_slot.md` says exactly its slot line (`-ExpectSlot`, default "free for speed-cap check
(speed_cap_game_test.ps1, ~8 min)"). It frees the slot with the line the coordinator names (`-ReleaseLine`, required),
restores `user_settings.json` and the save, and writes its output to `runs\_speedcap\<time>\`. The UI's DevTools port
is found automatically: 1338 in game (both engines), 1339 only for the standalone ShUiHost. The default thresholds
(80 / 100) are covered by the offline tests.
