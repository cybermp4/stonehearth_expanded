# Beta 2 feedback (user play test 2026-11-23..25) -> beta 3 work list

Source: `C:\Dev\sh_expanded_beta2\` (the user's notes `stonehearth expanded beta2 results.txt`, 5 screenshots,
`stonehearth_ui_breaks.log`, the cropped logo `Stonehearth_Expanded_Logocropped.png`). Tested without AOC.
Owner = the chat that has the context. P1 = before beta 3 (public candidate), P2 = beta 3 if time, P3 = later / ask.

## Multiplayer (Discord + game)
| # | item | owner | P |
|---|---|---|---|
| M1 | Discord: no "Ask to join" / Join button in multiplayer. Join is gated off by design until a two-player join test passes (docs\discord_presence.md 11.3); user 2026-11-26: Join ships ON in beta 3 ("beta3 is the test"): the hook's discordJoin default is true (main); the two-player test (docs\discord_join_test.md) is run with beta 3 itself; a tester can still turn it off with discord_join=0 in features.user.ini | discord chat + user (2 players) | P1 |
| M2 | Discord: lobby size doesn't update when max players changes in game (2 -> 3, card still 1/2) | discord chat | P1 |
| M3 | Host goes to the main menu -> player 2 is sent to the main menu without explanation; add a pop-up for the guest ("the host left the game") | CEF/UI chat | P2 |
| M4 | Switching saves in multiplayer: no loading screen, UI never appeared until F5 (same as U2) | CEF/UI chat | P1 |
| M5 | Engine Error when a new 3rd player embarks in an existing MP save: `presence_renderer.lua:280: attempt to index local 'render_entity' (a nil value)` (stock client renderer; guard + find why the entity has no render entity yet) | AOC/batch chat | P1 |

## Mods
| # | item | owner | P |
|---|---|---|---|
| D1 | Pet Expansion UI broken (likely the Chromium 156 UI host; not Expanded's code, but a fix to forward to the Pet Expansion author) | CEF/UI chat | P2 |
| D2 | Citizen Equipment Manager: check its UI under Chromium 156. User 2026-11-26: the error was before beta 1, maybe gone; the beta 2 log has no CEM error and the overview window matches in both engines, so only a quick look at its other windows in a later slot | CEF/UI chat | P3 |
| D3 | ACE workload bar draws over other UI. DONE (cd93473): ACE task-manager details panel stacks under windows and clears the chat button (PATCH 103), checked in both engines; ACE's own bug in Chrome 54 too | CEF/UI chat | done |
| D4 | Items removed from mods still listed in a hearthling's Appeal | AOC/batch chat | P2 |
| D5 | Does animal_despawn conflict with Hunter mods? (answer + check) | despawn chat | P2 (question) |

## Settings
| # | item | owner | P |
|---|---|---|---|
| S1 | Shadow setting keeps resetting | graphics chat | P1 |
| S2 | Network (multiplayer compression) default should be Standard (9), not Enhanced (6) (user decision) | churn chat | P1 |
| S3 | Settings > System: option to turn the speed cap (speed lock by town size) off, default on, with a warning "not recommended for large towns" (user 2026-11-26) | speed-cap chat | P1 |

## Launcher
| # | item | owner | P |
|---|---|---|---|
| L1 | Windows Defender deletes files / blocks Steam's Play button launch -> code signing: user wants SignPath (signpath.org/apply, free for open source); research other ways to set the Steam launch option | launcher chat + user (SignPath application) | P1 |
| L2 | Main page: text too long gets cut off; window ~10 % larger | launcher chat | P1 |
| L3 | "Lower memory use" button colours: green = on, red = off, Auto unchanged | launcher chat | P1 |
| L4 | All button styles consistent (the brown Bug report, or make it blue) | launcher chat | P1 (ask which) |
| L5 | Launcher window stays on top (not covered by other windows) | launcher chat | P2 (ask: always-on-top or only bring to front) |
| L6 | "Create desktop shortcut" asked at install AND as a Settings button | launcher chat | P1 |
| L7 | Main page: launcher version under the Expanded version, both right above the 3 small buttons; "Status: Ready to play" (no period) | launcher chat | P1 |
| L8 | Settings page the same size as the launcher; Uninstall far left, Repair where Saves & backups is now (yellow button), Back grey; "Stonehearth Expanded <version>" + launcher version right under the Settings header | launcher chat | P1 |
| L9 | Detailed logs: add a description; why is it not on by default? | launcher chat | P1 (answer) |
| L10 | Started through Steam (no hook) with Expanded installed, the title screen shows "Get Stonehearth Expanded" (screenshot 192401): case B should say Expanded is installed but not running, not "Get" | launcher chat (launcher_check.js) | P1 |
| L11 | Use the new cropped icon `Stonehearth_Expanded_Logocropped.png` for the desktop, taskbar and launcher icon | launcher + CEF chats | P1 |
| L12 | (from beta 2) the install path still on the main page after INSTALL; Settings button looks disabled | launcher chat | P1 |

## UI
| # | item | owner | P |
|---|---|---|---|
| U1 | Crafter "Craft Requirements Unmet" panel layout broken (Workshop / Level Requirement texts and the Queue Order Anyway row; screenshot 121416) | CEF/UI chat | P1 |
| U2 | Continue (main menu) -> black screen, no loading screen, UI only after F5 | CEF/UI chat | P1 |
| U3 | ACE Wooden Wagon UI not displayed properly (not reproduced; needs a wagon screenshot. The top-right icon tray over the Citizens window in 180308 is the stock debugtools dock, stock behaviour: user 2026-11-26 leave it); after an F5 the Citizens overview was blank (screenshot 180308; log stonehearth_ui_breaks.log) | CEF/UI chat | P1 |
| U4 | The trade dialog draws under the performance panel (screenshot 153231) = D3 (same bug, fixed) | CEF/UI chat | P3 |
| U5 | Play / 3x speed buttons do not use the Stonehearth cursor (user 2026-11-26; likely Chromium 156 dropping `cursor: image-set(...)`) | CEF/UI chat | P1 |

## Observations from the screenshots / log (coordinator)
- lua_gc 25.8 % and 30.2 % of the server loop in two small towns (screenshots 153231, 122314). High for small towns: check it against beta 1 / the base game in the beta 3 benchmark (GC timing switches, material list sharing).
- The log has no script error of ours; `error parsing json: (long) will truncate 10.9` x3 at load (stock JSON parser on fractional numbers; harmless) and two stock `failed to attach {{talisman}} item` renderer warnings.

## Beta 3 list carried over (memory beta-releases-plan)
Safety run 3/3, benchmark with the base-game column, the no-hook start test, the Discord two-player join test (M1), the cost-list full recheck, the rename,
the cleric stuck heal, PATCH 77 via a manifest-override shim, daily_report_bulletin_pair stand-down, the AOC
compatibility write-up and comparison, the security re-check.
