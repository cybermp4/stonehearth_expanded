# ShUiHost: out-of-process UI host on CEF 156 (roadmap §6, architecture B)

Plan: `cef_upgrade_plan.md`. Engine-side reverse engineering (phase 0): `ui_host_engine_side.md`.
Code: `hook/uihost/` (own files only; nothing in `hook/src/stonehearth_expanded.cpp` yet).

## What it is
`ShUiHost.exe` is a normal CEF 156.0.30 (Chromium 156.0.8078.96) application with one windowless (OSR)
browser. It renders the Stonehearth HTML UI and sends nothing to the network: every `http(s)://` request of
the page goes to a **Backend** (`ui_types.h`), exactly like the engine's `GetResourceHandler`, which answers
every request in-process. WebSockets and WebRTC pass no resource handler. So that they reach nothing either
(security review 2026-11-23, L4), ShUiHost starts with:
- `--host-resolver-rules=MAP * ~NOTFOUND`: no name or address resolves;
- `--no-proxy-server`;
- the request-context preference `webrtc.ip_handling_policy = disable_non_proxied_udp`, set before the browser
  exists: no UDP without a proxy.

The command-line switch `--force-webrtc-ip-handling-policy` did nothing in CEF 156: the first net run still sent 5
STUN packets. `webrtc.nonproxied_udp_enabled` and `webrtc.multiple_routes_enabled` are not registered preferences
there.

The stock and ACE UI use no WebSocket, WebRTC or EventSource, and open web links through the game. `--allow-network`
(diagnostics) leaves all of it out.

Harness check: `tools\uihost_startup_race_test.ps1 -Mode net`. Local listeners on 127.0.0.1 count what arrives.
Results 2026-11-23:
- blocked: 0 TCP connections, 0 UDP packets. The WebSockets to `localhost` and to `127.0.0.1` both fail (1006), and
  WebRTC gathers no candidate.
- control (`-AllowNetwork`): 2 connections and 5 packets.
- A run where WebRTC was not blocked made Windows ask about the firewall for ShUiHost.exe: its UDP sockets on every
  interface. Blocked, nothing binds.

| Part | File | Role |
|---|---|---|
| CEF app/client | `host_client.*` | OSR browser, request routing (`GetResourceRequestHandler` → `RadiantResourceHandler`, async `Open` + `Continue`), console → log, cursor, popups |
| Backend interface | `ui_types.h` | `UiRequest {method,url,host,path,query,body}` → `UiResponse {status,mime,body,headers}`, answered once from any thread |
| Standalone backend | `file_backend.*`, `zip_archive.*` | Serves `/<mod>/<path>` from `.smod` zips / mod folders (+ manifest `overrides`), answers radiant calls from `mock_calls.json` (phase 1 only) |
| Frame sink | `FrameSink` in `host_client.h` | Where paints go: preview window now, shared memory for the game in phase 2 |
| Preview window | `preview_window.*` | Harness window: alpha-blends frames over a plain background (as the game overlays the 3D view), forwards input, PNG screenshots (WIC) |
| Input | `input_win.*` | Win32 messages → `SendMouse*/SendKeyEvent` (reused by the game bridge: the engine hands `IBrowser` raw Win32 messages) |
| Entry | `main.cpp` | options, Chromium switch profiles, memory monitor (`[mem]` lines: host + all child processes) |

Build: `hook\uihost\build_uihost.cmd` (VS 18, no CMake needed; `MP=<n>` env for parallel compile; the
wrapper lib is built once). Output: `hook\build\uihost\` with the CEF runtime next to the exe
(only the en-US locale is copied).

## Running the standalone harness (no game)
```
hook\build\uihost\ShUiHost.exe --game-dir=C:\Dev\Stonehearth --size=1600x900 --devtools-port=1339
    [--mods=radiant,stonehearth,northern_alliance,rayyas_children] [--mod-dirs=<dir>;<dir>]
    [--profile=lowmem|engine]
    [--screenshot=out.png --screenshot-after=20 --exit-after-screenshot] [--exit-after=60]
```
- Log: `shuihost.log` next to the exe (console lines, 404s, unanswered mock calls, `[mem]` every 10 s).
- DevTools: `http://127.0.0.1:1339` (port 1339 so it never clashes with the game's Chrome 54 on 1338);
  `tools\uihost_cdp.ps1 -Eval '<js>'` evaluates JavaScript in the page. Only with `--devtools-port`: without it
  ShUiHost opens no DevTools endpoint (the default was 1339 until beta 3; the game always passes the port, 0 for players).
- Harness keys: Ctrl+F5 reload, Ctrl+F9 screenshot.
- Any Chromium switch on the command line is passed through.

## Phase 1 results (2026-11-18, standalone, no game)
- **The real UI boots in Chromium 156 unchanged**: vanilla `index.html` → Ember 1.8.1 / Handlebars 1.3.0 /
  jQuery 2.1.4 load, 139 templates compile, the less.js styles build, route `shell/title` → the full title screen
  (logo, New Game/Singleplayer/Multiplayer, Mods, About/Settings/Exit) about 1 s after start. Screenshot:
  `hook\build\uihost\shot4.png` (not in git; 1600×900, UI over a plain background).
- No Chromium-156 breakage seen so far. A scan of the vanilla UI JS for APIs that modern Chromium removed
  (mutation events, `registerElement`, Shadow DOM v0, HTML imports, `event.path`, `showModalDialog`) found none.
- One intermittent JS error, **a vanilla race, not a Chromium-156 problem**: `app.js` `_loadJavaScript` appends
  every manifest script as an async `<script>`, so `tutorial_tip_popup.js` (manifest index 108) can run before
  `tip_popup.js` (105) → "Cannot read properties of undefined (reading 'extend')". Fix (later, in the UI-fix
  mod): `script.async = false` keeps insertion order.
- DevTools: protocol on `127.0.0.1:1339` (JS evaluation, forced GC) and the bundled front-end
  `http://127.0.0.1:1339/devtools/inspector.html?ws=127.0.0.1:1339/devtools/page/<id>` (HTTP 200).
- Calls the title screen needs from the game are canned in `mock_calls.json`; traces on data aliases
  (`stonehearth:data:resource_constants` …) are answered with the aliased JSON file, like the engine does.

### Memory (title screen, after a forced JS GC; `tools\uihost_mem.ps1`)
| Host configuration | Processes | Private | Working set |
|---|---|---|---|
| `--profile=lowmem` (default), 1600×900 | 3 (browser 54 MB, renderer 93 MB, storage 7 MB) | 155 MB | 314 MB |
| `--profile=lowmem`, 1920×1080 | 3 | 150 MB | 322 MB |
| `--profile=engine` (only the 3 GPU-off switches Chrome 54 gets) | 6 (+GPU, network, spare renderer) | 171 MB | 378 MB |
| `--profile=lowmem --single-process`, 1920×1080 | 1 | 114 MB | 262 MB |

`lowmem` = GPU thread and network service in the browser process, one renderer, no spare renderer, no
extensions/component updater/background networking. `--single-process` is unsupported by Chromium but booted fine;
a renderer crash then takes the host down, which only costs a UI restart because the host is out of process.
For comparison, Chrome 54's renderer in the running game was ~1.2 GB working set at 100 hearthlings (MT A* run,
08:28) and 2.67 GB before the trace leak fix (`ui_leak.md`); the fair same-screen comparison needs phase 2.

## Phase 2 (game integration): what it needs
Engine side is in `ui_host_engine_side.md` (vtable, factory, `Request`, `HttpDeferred` recipe, paint/input/cursor).
1. **Game side** (new files `hook\src\ui_remote.{h,cpp}` + a small registration in `stonehearth_expanded.cpp`; feature
   `ui_host=1`, default off): detour the factory 0x180290550 (sole caller 0x180215f16). If Windows ≥ 10 and
   `ShUiHost.exe` is present, start it and handshake (≤ 5 s); otherwise call the original factory = Chrome 54 path
   unchanged (automatic fallback).
2. **`RemoteBrowser`** with the 11-slot IBrowser vtable: `Navigate`/`OnInput`/`OnScreenResize`/`SetZoomToFit`/
   `Invalidate` → pipe messages; `HasContentAt` = alpha test in the shared frame buffer (no IPC);
   `UpdateDisplay` = lock the shared frame, call the engine's paint fn with size + dirty `Region2` + pixel pointer,
   clear; destroy every by-value `std::function` argument (engine contract).
3. **IPC**: one named pipe (reader thread in the game) + one shared-memory frame (BGRA, W×H, dirty rects, lock).
   Host → game: `REQUEST{id, method, url, path, query, body}` → build `IBrowser::Request` + an engine
   `HttpDeferred` (recipe in the RE doc) → engine request fn → done/fail → `RESPONSE{id, status, mime, headers,
   body}` back. `CURSOR{type}` → the game maps it to `LoadCursor(NULL, IDC_*)` and calls the cursor fn on the
   client thread. Game → host: navigate, input (raw Win32 message, translated in the host by `input_win.cpp`),
   resize, zoom, invalidate, focus, shutdown.
4. **Host side**: a `PipeBackend` (replaces `FileBackend`) and a shared-memory `FrameSink` (replaces the preview
   window); DevTools on 1338 like today so `ui_leak_hunt.ps1`/`cdp_profile.ps1` keep working.
5. Done = main menu visible and clickable in the game through the host, a save loads, in-game UI works.

**Game time for phase 2**: mostly short launches to the main menu (~2–3 min each), about 8–12 of them while the
bridge comes up (≈ 30–40 min of slot time spread over the work), then 2–3 loads of the 100 save to check the
in-game UI (≈ 15 min). At the end of the section (not per item): one 15-min run each on the 100 and 200 saves with
the new UI for the memory comparison, with the base-game column (≈ 40 min). Total ≈ 1.5 h of game slot.

### Phase 2 implementation (2026-11-18, in progress)
| Piece | File | What it does |
|---|---|---|
| Protocol | `hook/uihost/ui_protocol.h` | message types, framing, `ShmHeader` (spinlock, seq, ≤64 dirty rects, BGRA pixels at +4096), `KeyBits` |
| Game-side link | `hook/uihost/ui_host_link.h` | engine-independent: creates pipe + frame section, starts `ShUiHost.exe` in a kill-on-close job, waits for it to connect (10 s), reader thread (requests, cursor, ready), `ConsumeFrame`, `HasContentAt`, resize = new section |
| Engine adapter | `hook/src/ui_remote.h` | `RemoteBrowser` with IBrowser's 11-slot vtable; `patch_call` on the factory call 0x180215f16; per request: engine `HttpDeferred` built like `GetResourceHandler`, our `std::function` impls for Done/Fail, our `shared_ptr` control block (fails the request if the deferred dies unresolved), engine request fn called on the link thread |
| Host bridge | `hook/uihost/pipe_bridge.*` | `--pipe/--shm/--size/--parent-pid` mode: Backend = pipe, FrameSink = shared memory (popups composited), cursor → IDC id, zoom-to-fit with the engine's formula, input translated with the game's key state |
| Hook switch | `stonehearth_expanded.cpp` (3 lines) | `ui_host=1` in features.ini; host exe = env `SHEXP_UIHOST` or `<hook dir>\uihost\ShUiHost.exe` |
| Tests | `hook/uihost/test/bridge_test.cpp`, `tools/uihost_game_test.ps1` | fake game on the same link code (test page: XHR POST, text input, `<select>` popup, alpha hole); in-game launch + DevTools check + screenshot + memory |

Engine timing check: the hook loads ~8 s before the client creates its browser (hook run folder 08:53:41,
"cef started." 08:53:49 in the A* session's run), so the factory redirect is in place in time.

### In-game results (2026-11-18, 100 save, 2560x1440, ACE + the user's mods)
- Factory redirected, ShUiHost connects in 15–47 ms; index → empty → loading → in-game UI (28,206 DOM nodes, same
  as Chrome 54); title screen (main-menu run without auto-load) incl. ACE's version text; DevTools on 1338 says
  Chrome/156. The user played ~25 min hands-on (menus, panels, input): only JS errors were two mod bugs
  (`autoharvest_mod`/`hunter` start_menu.js call `_updateProcessingMeterShown`, not defined).
- Memory 5 min after launch, one run each: UI 441 MB private with ShUiHost vs 724 MB for the Chrome 54 renderer;
  game process 5,681 vs 5,751 MB; total −353 MB.
- **15-min benchmark** `cef156_100` (run 20261118_102618, main defaults + `ui_host=1`, built on main 8070955):
  18.36 ticks/s, 0 asserts. Same-settings Chrome 54 runs on this save today: 17.0–17.6 ticks/s (`smoke2_100`,
  `ro_verify_100`, `ro_door_verify_100`); `pace_100` (19.29) used the A* branch's pacing switches
  `job_budget_trim_ms=5, job_deadline_guard=1` and is not comparable. Game process at ~1,090 s: 7,039 MB private
  vs 7,213 MB in `pace_100` (−174 MB, the in-process Chrome 54 browser side is gone). UI host memory over the
  15-min window (`tools\ui_mem_sampler.ps1`, 3 processes): 454–473 MB private, flat (no leak).
- Problems found and fixed:
  1. **UI too small** at 1440p: zoom is per site in Chromium 156, so the engine's zoom-to-fit (133 %) was lost when
     the page loaded → re-applied on every main-frame load start.
  2. **Cursor gone / Windows arrow over the UI** (user): Stonehearth's CSS cursors (`arrow.cur`, `Finalhand.cur`)
     arrive as CEF custom cursors; the host's HCURSOR is useless in the game process → the host sends the image
     (pixels + hotspot, once per image) and the game builds and caches its own cursor.
  3. **Windows arrow on the bottom dock** (user): Chromium (not Chrome 54) replaces a custom cursor with the default
     one wherever the image would cross the page edge (measured with `bridge_test`: 32 px image falls back 10 px from
     the edge, at any zoom) → host renderer shim rewrites `cursor: url(x)` in every `<style>` to
     `image-set(url(x) 32x)` (1x1 for that check); the game still builds the cursor from the 32x32 pixels.
  4. **Holding Backspace / arrow keys in a text field did nothing** (user): `RemoteBrowser::OnInput` copied the
     engine translator's autorepeat filter (Chrome 54 does the same, so Classic keeps it). Now repeats are
     forwarded and ShUiHost marks them `EVENTFLAG_IS_REPEAT` (KEYDOWN/CHAR with lParam bit 30; never KEYUP, where
     that bit is always set), so the page sees `KeyboardEvent.repeat`: text fields repeat, while the game's hotkeys
     (`hotkey_manager.js`) and ACE's Esc (`container_view.js`) skip repeated keydowns. Harness check (posted
     messages): 1 press + 4 repeats of Backspace → `abcdefgh` became `abc`, events `repeat` false, true ×4, keyup false.
     Confirmed in game by the user after the merge (2026-11-19: "backspace works just tested").
  5. **Hotkeys did nothing** (user): ShUiHost passed the whole lParam as `native_key_code`; Chromium takes the scan code
     there, so `KeyboardEvent.code` was "" and `hotkey_manager.js` (matches `e.code`) never fired. Now the scan code
     (+ 0xE000 for extended keys). Confirmed in game by the user (build menu and town alert hotkeys).
- Robustness: killing ShUiHost mid-game → the game starts a new host 1.5 s later and reloads the page (max 3
  restarts); a crashed Chromium renderer is reloaded by the host. Host exit 1.4 s; temp profiles cleaned at the
  next start.

## GPU mode (`ui_gpu_raster=1`, user-approved option, off by default)
User requirement: every GPU feature is an option, never forced ("in case people have bad GPUs"); software paint
stays the default until the user picks defaults after testing; later a toggle on the in-game Settings page.

| Step | Where | What happens |
|---|---|---|
| Launch | `ui_remote.h` `Install(gpu)` | IAT hook on the engine's `OPENGL32!glTexSubImage2D` (pass-through except while capturing); host started with `--gpu` |
| Raster | ShUiHost `--gpu` | GPU raster/compositing on (no `disable-gpu*` switches), `CefWindowInfo::shared_texture_enabled = 1` → `OnAcceleratedPaint` with a D3D11 shared texture (valid only during the call) |
| Publish | `gpu_publisher.cpp` | copy into a host-local `view` texture (+ `<select>` popup), then into one of two persistent **keyed-mutex** textures shared **by name** (`Local\shuihost_gpu_<pid>_<gen>_<i>`; key 0 = host may write, 1 = game may read; an unread frame is overwritten); `ShmHeader::gpu_index/gpu_seq/gpu_state`; half-res **alpha mask** (GenerateMips → staging, read back ~30 ms later) into the frame section for `HasContentAt` |
| Receive | `ui_gpu_receiver.h` (game, client/GL thread) | D3D11 device on the adapter that can open the textures; keyed `AcquireSync(1)` → copy to a local texture registered with **WGL_NV_DX_interop2** → `glCopyImageSubData` (GL 4.3) into the engine's own UI texture |
| Engine texture | `ui_remote.h` `GpuFrame` | the engine creates/resizes its Horde3D `ui_texture` on a 1-pixel software paint; its GL name is caught from that upload (`GL_TEXTURE_BINDING_2D` inside the hooked `glTexSubImage2D`) |
| Fallback | both sides | no GL context / no interop / no `glCopyImageSubData` / textures not openable / engine texture not found / host GPU failure (`gpu_state = 2`) → logged, host restarted **without** `--gpu` (software frames, page reloaded). If Chromium itself falls back to software paint, the host's `OnPaint` sets `gpu_state = 0` and the normal path runs. |

VRAM: ShUiHost logs its own process VRAM in every `[mem]` line, the game logs its own every 30 s in hook.log
(`ui_host: game vram ...`), both from DXGI `QueryVideoMemoryInfo` (`hook/uihost/vram.h`). On integrated GPUs
"VRAM" is system RAM, so GPU features can raise RAM use there; the Settings page below shows the cost.

### In-game results (2026-11-18, 100 save, 2560x1440, RTX 5070 Ti, `tools\uihost_game_test.ps1`)
| Run | Mode | Host connect | Game private | Host main / renderer private | Game VRAM | Settings bar VRAM (game + UI) |
|---|---|---|---|---|---|---|
| 1 (cold disk cache) | GPU | 2453 ms, UI ~80 s later than run 2 (cold start, not GPU: run 3 was normal) | 5650 MB | 375 / 368 MB | 937-1000 MB | 1263 MB |
| 2 | software | 31 ms | 5663 MB | 70 / 374 MB | 883-917 MB | 883 MB |
| 3 | GPU | 31 ms | 5626 MB | 364 / 360 MB | 935-998 MB | - |
| 4 | GPU, forced failure after 100 frames | 16 ms | 5623 MB | 70 / 353 MB (after switch) | - | - |

- GPU mode works in game: `GPU mode: OpenGL interop ready`, `engine UI texture is GL 40 (2560x1440)`, textures
  generation 1, cursor, DOM 28,248 nodes as before.
- **Cost: about +300 MB RAM** (the host's main process, which runs Chromium's GPU code in-process: 364-375 vs 70 MB
  private) **and about +300 MB VRAM** (UI ~260-330 MB, game +50-80 MB for its local copy/interop).
- **CPU: no measurable gain** (host ~0.26 cores in both modes; game per-second CPU the same within noise, coarse
  whole-run numbers, not a benchmark). UI frames are sent only when the page changes (fewer than 2,000 in 4 min).
- **Fallback works**: run 4 logged `GPU mode OFF: forced by SHEXP_GPU_TEST_FAIL -> restarting the UI host with
  software frames`, new host after 1563 ms, page reloaded.
- Verdict: keep `ui_gpu_raster` **off by default**; the Settings entry shows the measured cost and says CPU is the
  better choice for most players. Not checked: a visual in-game screenshot (the game window was not in front; the
  copy path is the one verified pixel-exact in `bridge_test --gpu`) and click-through on transparent areas in GPU
  mode (alpha mask, verified only in bridge_test) - both need a short play test.

Fallback test: `SHEXP_GPU_TEST_FAIL=<n>` (or `tools\uihost_game_test.ps1 -Gpu -GpuFailAfter <n>`) makes the game
declare GPU mode failed after n GPU frames; hook.log must show `GPU mode OFF ... -> restarting` and software frames
afterwards.

## Settings page: memory bars + options in the Graphics tab (`mods/stonehearth_expanded_settings`, user request 2026-11-18)
First built as a separate "Performance" tab (console-game style: bars, list, description panel); the user then
asked for it to live in the **Graphics tab** with the two bars always visible while scrolling. Now:
- **Pinned header** right under the tab title: **Video memory** and **RAM** bars (game + interface segments,
  striped segment = pending change, white line = Windows' VRAM budget, red when over budget), adapter name
  and a legend. `position: sticky` (Chromium 156); the Classic engine (Chrome 54 has no sticky) follows
  `scrollTop` with a relative offset instead, same position. Live: refreshed every 3 s while the window is open.
- **"Interface" block** at the end of the tab, styled like the game's rows: radio buttons (the game's diamond
  style; no `<select>`, dropdowns do not open in Chrome 54), the game's
  own tooltips (tooltipster) on names and choices for the full text, "Takes effect after restarting the game."
  when something changed. Settings that need another one (`requires`) are greyed out with the reason.
- Registry, so later features (e.g. GPU animation) add one entry each:
  `ShExpSettings.register({key, label, text, restart, def, requires, options: [{value, label, ram, vram, measured, text}]})`.

- Saved with `radiant:set_config('stonehearth_expanded_options.<key>')` on OK/Apply → `user_settings.json` `"stonehearth_expanded_options": {...}`; the hook
  reads that section at start (`ui_remote.h` `ApplyUserSettings`, overrides features.ini). Benchmarks and the
  test script set `SHEXP_NO_USER_SETTINGS=1` so a player's choice never changes a measured run.
- Numbers come from `/stonehearth_expanded/status`, answered by ShUiHost itself (`PipeBridge::StatusJson`: DXGI
  per-process VRAM of host + game, budget, adapter name, integrated flag; private RAM of both). With the Classic
  engine (Chrome 54) there is no such endpoint and the bars say "shown with the Modern interface engine".
- Standalone preview: the harness answers `/stonehearth_expanded/status` from `mock_calls.json` → `stonehearth_expanded_status` (sample
  data, labelled "preview data").
- **Shipped in the package** (user decision 2026-11-18: show the new graphics and UI settings by default, every
  option itself off): baked into `stonehearth.smod` as `stonehearth/ui/stonehearth_expanded/stonehearth_expanded_settings.js` + `.less`
  (`patches\smod_add.txt`), loaded by the patched `app.js` (`_shexpBakedUi`, after the manifests' files).
  `mods\stonehearth_expanded_settings` stays the single source. A deployed dev copy is loaded instead of the baked one (same
  file name in a manifest), and a second copy that runs anyway does nothing (`ShExpSettings.loaded`).
- Shown only while the hook runs: App.shexpHookActive / the hook's `/stonehearth/ui/stonehearth_expanded_hook/ping`, or
  ShUiHost's `/stonehearth_expanded/status`. The patched package started without the hook keeps the stock Graphics tab.
- Next to the graphics options (`app.js` `_shexpGfx`, "Expanded graphics" box, gfx=1): that box is appended a
  moment later (after a config read); a MutationObserver keeps "Interface" the last block, the tab's own `:after`
  (90 px) keeps it above OK/Cancel and replaces their `.shexpGfxSpacer`. Their "Graphics memory used by the game"
  line is dropped in favour of the Video memory bar (graphics chat).
- Harness checks (2026-11-18, baked package built into a scratch game folder, ACE + the dev copy's mods; hook
  answers mocked by a scratch mod's `overrides`): script + stylesheet loaded once; with the dev mod deployed only
  the dev copy (2 entries, not 4); a manually injected second copy logs "already loaded"; ping + status failing →
  stock tab; order header → game rows → Expanded graphics → Interface; last row 40 px above OK.

### Every option moves the bars, CPU bar, restart dialog, loading-bar style (play test 2026-11-20, items 2-6)
User: "None of the options seem to change the bars at the top", "include the CPU usage at the top too", "some of the
descriptions dont need to list the mb change if we can just display it", a "Game requires restart to apply changes"
pop-up like the mods screen's duplicate-mods one, bars "similar to the loading screen bar just different border",
and "I want all the settings to be calculated for the bar up top". Branch `settings-bars` (off main d50b148):
- **Memory model of the whole tab** (`stonehearth_expanded_settings.js` `memoryOf` / `pending`): the change is
  `memoryOf(chosen) - memoryOf(baseline)` over one configuration, so options that interact (render scale shrinks
  the deferred renderer's targets) add up correctly. Inputs:
  - the game's own options (stock and ACE `settings.js` both have `getGraphicsConfig()`; baseline = `oldConfig`
    when the window opened, then what OK saved: the window is only hidden and reused),
  - the graphics chat's options (`app.js` `_shexpGfxBuild` now sets `view._shexpGfxValues()`: saved values and
    the sliders' values, with their labels and choice texts),
  - ours (baseline = what runs now, from the hook's status code: a choice saved with OK keeps showing as a change,
    "after a restart", until the game restarts; a fallback counts as the saved choice).
- **Costs**: render targets from the pipelines, per pixel of the window (`devicePixelRatio` x CSS size):
  deferred ("high quality") renderer 132 bytes/pixel (`forward_postprocess.pipeline.xml` `<Setup>`: GBuffers 4 x
  RGBA32F + depth, Final / Emissive / RGBA8_DepthAlias_Temp RGBA32F, Water RGBA8 + depth, Temp + BlendWeights
  RGBA8), scaled by render scale²; `gfx.h` adds ShExpAA (RGBA8) below 100 %, ShExpGI (RGBA16F at half the 3D
  resolution), ShExpFwd (RGBA8 + depth) for the fallback renderer below 100 %. At 2560x1440 the deferred targets
  are ~465 MB. These three (renderer, render scale, GI) stay **estimates**. Ours stay measured.
- **Measured in game** (`tools\settings_cost_measure.ps1`, 2026-11-20, 200 save paused, 2560x1440, RTX 5070 Ti;
  runs `ui_settings_costs_200_20261120_172640` and `ui_settings_shadow_200_20261120_173650`): every option
  switched live (nothing saved, all restored).
  - Switching in a running game hardly moves the game's video memory: fallback renderer +2 MB, everything else
    within ±20 MB VRAM / ±40 MB RAM. The driver keeps freed GL memory with the process and reuses it, so a live
    switch cannot show what an option costs after a restart; only additions in a fresh game are meaningful.
  - A fresh launch with shadow detail stepped 0 → 5 live read 964 MB at every step, but the coordinator's repro
    showed shadows switched on live never appear: a live switch proves nothing. All live-only results are void;
    those options are "not measured yet" (VSync and the frame limit "use no memory").
  - **One launch per value** (`tools\settings_cost_restart.ps1`: the value is written into user_settings.json
    before the start, the engine's config is read back as proof, the file is restored and SHA256-checked after
    every launch): **shadow detail 5 = +320 MB video memory, +380 MB RAM** (run 20261120_175319: config
    {shadows: true, quality 5}, 1285 MB / 6436 MB vs 964 / 968 MB and 6043 / 6062 MB in two shadows-off launches
    at the same point). Steps 1-4 and the fallback renderer: not measured yet (those launches crashed, below).
  - 4 of 6 launches 17:53-17:58 died ~3 s after start (ntdll 0xc0000005 / 0xc0000374, one hang), all after main's
    hook build of 17:47 (790e9fd, pipeline-load hook first under mh_early); reported to the coordinator and the
    graphics chat. A launch right after another can also simply be retried: the tool waits 40 s and retries twice.
  - That run's render scale / GI / AO numbers are void: hook.log said "the pipeline was loaded before the hook"
    (mh_early launch), so the high-quality pipeline was never rebuilt (sent to the coordinator / graphics chat).
  - Proper numbers for the three render-buffer options need a restart per value (launch with the option set,
    compare the game's video memory at the same point); not done.
- **Bars**: "2.5 / 8.0 GB (≈+465 MB)" (≈ = partly estimated); hover a bar for the list of changes, each with its
  amount and "measured / estimate / not measured yet / after a restart"; "N changes" line under the legend. A
  change that frees memory is hatched green over the end of the used part.
- **CPU bar** ("Processor"): share of the whole processor, game and interface, from ShUiHost's `/stonehearth_expanded/status`
  `cpu` (`PipeBridge::StatusJson`: `GetProcessTimes` of the game and of the host + its child processes since the
  previous request ≥ 0.5 s before; null on the first, the page asks again after 1 s once). An older ShUiHost
  without `cpu` → "needs a newer interface host". No pending CPU change (no data per option).
- **Descriptions** no longer list "+N MB" (tooltips, the cost column, the GPU option's text).
- **Restart dialog** after OK: the game's own `App.StonehearthConfirmView` ("Restart required", "Game requires
  restart to apply changes:" + the options) on `App.gameView` in game, `App.shellView` on the title screen, for
  what this OK changed that applies at the next start (ours, the game's "force 32-bit" box). The game's graphics
  options and ours in `_shexpGfx` apply at once (the hook reloads the pipeline).
- **Style**: the loading screen's meter image (`progressbar/meter_stretch.png`) as the fill, game blue, interface
  and change gold (`hue-rotate`, escaped for less 1.3.3), red over budget, on a dark track with a plain dark
  border instead of the gold frame.
- Harness (2026-11-20, ACE and stock settings screens, mock `get_config_options` + status with cpu, the gfx box via
  a scratch mod's override): shadow 3 → 5 +240 MB, fallback renderer on −181 MB (1600x900), render scale 75 %
  −76 MB, GI +3 MB, Graphics card +300 / +300 MB; OK → the dialog lists "Interface rendering: Graphics card";
  reopened, that change still shows "after a restart"; render scale 50 % → hatched −135 MB; Classic (no status) →
  "change +240 MB (estimate), live use shown with the Modern interface engine".
- In game (main 336cefc, rebuilt ShUiHost, 200 save at 2560x1440): header, three bars, GPU name, legend, "N changes"
  line as in the harness; CPU "12 % of 16 threads (game 8.6 %, interface 2.9 %)"; pending changes shown
  (shadow detail + render scale 85 %: ≈−118 MB); window closed without OK (nothing saved).

### Play-test note 19 (2026-11-20): hover lists, visible savings, GI gone (branch settings-bars2)
User: "The 'x change (hover a bar for the list)' does not seem to work", and lowering a setting should show "a preview
of what you would save ... green color striped if going down, orange as it is now if going up".
- Hover: the bars used `title` attributes, and the interface browser (both engines draw the page off-screen) shows no
  native title tooltips. Now the game's own tooltips (`App.tooltipHelper.createDynamicTooltip` + `createTooltip`,
  stock UI, so ACE has them too), built when the pointer arrives: video memory / RAM bars = use now (game, interface,
  budget, total) and each pending change with its amount (orange more, green freed, ±0 dimmed) and kind (measured /
  estimate / not measured yet / after a restart); CPU bar = the share and "not estimated for the processor"; the
  "N changes" line lists every change with both amounts.
- Savings: a lowering was drawn, but as a sliver (76 MB of a 16 GB card = 0.5 % of the bar, 1-2 px). Both change
  segments now have a 6 px minimum: orange hatched after the used part for more memory, green hatched over the end
  of the used part for memory freed (anchored at its end); the value text shows the change in the same colour, and
  the legend has "more" / "freed".
- GI removed from the cost model (note 18); a missing `gi_quality` in `_shexpGfxValues()` is fine.
- Harness (ACE and stock settings screens): hover lists open and list the changes; render scale 75 % → green 6 px,
  "(≈−76 MB)" green; shadows saved at 5 → off: "(−320 MB)" video memory and "(−380 MB)" RAM in green; off → 5:
  orange; max lights 100 → 40: "±0 MB (not measured yet)"; GI key removed from the accessor: no error.
  Not checked: Classic (Chrome 54) and in game.

### A cost for every option (user 2026-11-21: "the bars didn't move"; play-test note 2)
Only shadows off ↔ Ultra (measured), render scale and the fallback renderer (render-buffer formula) moved the bars;
every other option was "not measured yet" and added nothing. Now every option on the tab has a cost and a reason in
the hover list (`stonehearth_expanded_settings.js` TABLE / FORMULA / NO_MEMORY), from the decompile and the pipeline:
- Shadow detail: the sun's cascade buffer is a depth buffer 2^(level+8) square (512 … 8192: 1 / 4 / 16 / 64 / 256
  MiB; EngineConfig::setOption case 7 reallocates it), each lamp that casts shadows its own map 2^max(level+3, 6)
  square (LightNode 0x128C5C0). Ultra measured +320 MB video memory / +380 MB RAM (256 MiB cascade + ~64 MB of that
  save's lamp maps); levels 1-4 that split scaled by the buffer sizes: ≈ 5 / 8 / 20 / 80 MB video memory, 6 / 10 /
  24 / 95 MB RAM (estimates, marked ≈ and "estimate"; to measure with settings_cost_restart.ps1, one start per value).
- No memory, with the reason shown: max lights (a count; growable list), max shadows (lamp maps exist anyway),
  anti-aliasing and the game's AO (they switch pipeline stages whose render targets `<Setup>` creates up front; the
  window is always made without multisampling, GLFW_SAMPLES 0), our Enhanced AO (our shaders in the same stage), draw
  distance (a float, the camera's reach), speech icons, fullscreen, VSync, FPS limit, particles, animation threads.
- Harness (ACE settings screen): shadows off → 3 "≈+20 MB" / "≈+24 MB" orange, off → 5 "+320 MB" / "+380 MB"
  (measured); fallback renderer on "≈−181 MB" and render scale 90 % "≈−30 MB" green; the no-memory options list
  "±0 MB (uses no memory: <reason>)"; interface engine Modern → Classic listed "after a restart" and OK shows the
  restart pop-up (note 5). Not checked: Classic and in game.

## Packaging decision for UI fixes (user, 2026-11-18)
UI fixes must ship in the same package as the hook DLL and the Lua build, not as an extra download. Later the
same day the user chose to **bake base-game JS fixes into the game's own `radiant.smod` / `stonehearth.smod`**
(`tools\smod_patch.ps1`, fixed files under `patches\smod\`; originals in `<game>\stonehearth_expanded_smods\original`, bench_run
`-Vanilla` swaps them back). ACE fixes stay the separate ACE mod (`stonehearth_expanded_ace`, formerly `stonehearth_expanded_acefix`; play-test note 23). Fixes specific to Chromium 156 live in
the host (the cursor-edge shim above).

## Fallback warnings (user request 2026-11-18: "give warnings if the UI reverts back to the original at any time")
Every fallback used to go to hook.log only. Now the hook keeps a status (`ui_remote.h` `UiStatus`) and answers
`GET /stonehearth/ui/stonehearth_expanded_hook/uistatus` through the UI request dispatcher (`brand.h`; works in both engines,
also when ShUiHost never started; installed whenever ui_host was requested). brand.h answers only short strings, so
it is a code: `u<engine><reason>r<restarts>g<gpu><gpu reason>`, e.g. `um0r0g-0` = Modern, nothing happened.

| event | code | what the player sees |
|---|---|---|
| Windows older than 10 | `uc1...w0` | no warning box (Modern cannot run there): Settings shows Modern greyed out, "needs Windows 10 or 11" |
| ShUiHost.exe missing | `uc2...` | same, "ShUiHost.exe is missing (the uihost folder next to stonehearth_expanded.dll)" |
| browser factory not hooked | `uc3...` | same, "the browser start-up of this game build could not be taken over" |
| host did not connect in 10 s, or Chromium not up with its first page 20 s later | `uc4...` | same, "the Modern interface did not start in time" (tried again next start) |
| host stopped while starting (before the connect, or before Chromium was up) | `uc7...` | Classic this session, "... The next starts use Classic too. To try it again, choose Modern under Settings > Graphics > Interface engine." **Remembered** |
| page process kept crashing before anything loaded | `uc8...` | same as 7. **Remembered** |
| an earlier session's failure is remembered | `uc6...f<code>` | "... the Modern interface failed in an earlier session (<what>), so it is not started any more. To try it again ..." |
| crash restart n of 3 | `um0rN...` | "The interface crashed and restarted by itself (n of 3 restarts). The game kept running." (shown by the reloaded page) |
| page process gave up (kGaveUp) before the game's UI ever loaded | `um8rN...` | host restarted; "... The next starts use the Classic interface ..." **Remembered** |
| GPU frames -> CPU frames | `...gsR` | "Interface rendering switched from the graphics card to the CPU: <reason>. Everything keeps working; your setting is unchanged." |
| 3 crashes, gave up | `um5...` | nothing can be shown: there is no interface left. **Remembered**: the next start uses Classic |

### Commit to Modern only once it works; remember failures (pre-beta review item 1, 2026-11-22)
Before, `RemoteBrowser::Create` returned as soon as ShUiHost connected the pipe, which it does *before*
`CefInitialize`. A host that then failed (`CefInitialize`, a `.pak` / `icudtl.dat` quarantined by an antivirus, a
blocked page process) left the game with a 3D view and no menus at every start, Settings unreachable.
- Protocol 2 (`ui_protocol.h`): the host also sends `kLoaded` (main-frame load end / error, not for `ERR_ABORTED`)
  and `kGaveUp` (its page process died again after its 3 reloads; before, it went silent).
- `Create` waits (`UiHostLink::WaitReady`, up to 20 s after the connect) for `kReady` *and* the first `kLoaded`: the
  host starts its browser on `about:blank`, so that proves Chromium and the page process run. Otherwise the original
  factory (Chrome 54) is used this session. Cost: the client thread now waits for Chromium at start, measured in
  bridge_test 0.16-0.33 s after the connect (warm files; a cold first start is longer).
- bridge_test cases (exit 0 PASS / 2 FAIL): `--readytest` (a host that exits before Chromium is up, `--test-init-fail`:
  "exited" in 94 ms; a normal host with DevTools off: "ok"), `--killtest`, `--popuptest`, `--gaveuptest` (the page
  process killed 4 times -> kGaveUp); all PASS 2026-11-22, plus `--linktest`, `--auto`, `--gpu --auto` unchanged.
- Failures that would repeat are written to `ui_host_failed.txt` in the hook's log folder (player install
  `<game>\stonehearth_expanded\logs`, dev `C:\Dev\StonehearthPerf\runs`): the host stops before the connect (e.g. libcef.dll
  missing) or before Chromium is up (7), the page process gives up before a real page loaded (8), 3 restarts used (5).
  The next starts keep Chrome 54 (`uc6...f<code>`) without trying ShUiHost. Timeouts are not remembered.
- Back to Modern: the Settings page shows the engine as Classic while the failure is remembered; picking Modern calls
  `GET /stonehearth/ui/stonehearth_expanded_hook/uiretry` (brand.h -> `RetryModern`), which deletes the file. Deleting the file
  by hand works too. Benchmarks (`SHEXP_NO_USER_SETTINGS=1`) neither read nor write it.
- Dev note: a game test that kills ShUiHost 4 times in one session (or makes it fail to start) writes the file in
  `C:\Dev\StonehearthPerf\runs`; delete it, or the next dev runs use Chrome 54 (hook.log says so).

### Other pre-beta review fixes (items 2, 5-8, 10)
- **Frame lock** (2): the game takes the shared frame's spinlock with a 50 ms bound (`ShmTryLock`) and skips the frame;
  while the host is lost (restart pending) it does not touch the frame at all; a host that keeps the lock for 20
  frames in a row is ended (the restart follows). Before, a host killed mid-paint hung the game's client thread.
- **Popups** (5): `OnBeforePopup` cancels window.open / target=_blank (logged); only the first browser reaches the
  frame sink, and only its close ends the host.
- **Answers** (6, 8): a request's answer goes back on the link that delivered it (weak pointer in `ReqCtx`): no use of
  the browser after it is destroyed, no late answer to a newer host whose ids start at 1 again. `PipeChannel::Close`
  closes the pipe under the writer lock.
- **Local access** (7): pipe and frame sections only for this Windows user (protected DACL with the token's user SID);
  the game checks that the pipe client is the ShUiHost.exe it started (`GetNamedPipeClientProcessId`). ShUiHost's
  DevTools endpoint: features `ui_devtools`; not set = on for dev runs (the game-test tools use 1338), off for player
  installs (`ui_devtools=1` in features.user.ini to open it).
  - The engine's own Chrome 54 (Classic) is covered too (security review 2026-11-23, M1). Its DevTools port is
    `CefSettings.remote_debugging_port` = the factory's `debug_port`.
  - Without `ui_devtools`, the factory call always goes through `FactoryDetour`, which passes 0:
    `uiremote::GuardChrome54` when the Classic interface was picked or Modern cannot start, `Install` otherwise.
  - With `ui_devtools` (dev runs) the stock call stays.
  - The factory patch goes in early: right after `load_features`, before `mh_early`'s 3 s wait, about 0.1 s after
    the start. The client creates its browser 3-4 s after start.
    - Installed after the wait, as before, the patch sometimes came too late. One Modern run on 2026-11-23 had no
      ShUiHost: the engine's own Chrome 54 ran the UI, with 1338 open, and Modern was silently Classic.
    - Without `mh_early` the injector loads the hook 3 s after start, so that race remains.
  - In-game check: `tools\devtools_port_game_test.ps1`, 2026-11-23 08:10-08:13 (dev copy f5dfe31, hook + ShUiHost
    from this worktree): all checks PASS.
    - Classic with `ui_devtools=0`: nothing listens on 1338 / 1339, and the UI runs (version check, title screen
      up, picture).
    - Modern with `ui_devtools=0`: the same, and ShUiHost runs the UI with DevTools off.
    - Control, Classic with the dev default: 1338 listens.
  - The game without our hook ("Play without Expanded", Steam's Play) keeps the engine's 1338, as the stock game
    does.
- **VRAM readout** (10): `vram.h` keeps the DXGI factory and adapters (rebuilt only when `IsCurrent()` says the adapter
  list changed) instead of making a factory every 5 s on the client thread.

- `app.js` `_shexpUiStatus` (baked): the game's own tip box (`App.StonehearthTipPopup`, the black box the build tools
  use; user request), shown 4 s after the title menu / game UI is up, in the screen that is showing (title: shell
  view, game: game view, replacing the current tip like `showTip`), 20 s, once per status per session
  (sessionStorage), console line `stonehearth_expanded: interface warning (<code>): ...`. The text is put in after rendering, not
  through `i18n.t`. `App.shexpUiStatusText(code)` gives the same sentences to the Settings page (orange line in the
  Interface block).
- Windows version (`w0` / `w1`, answered always, also with ui_host off): before Windows 10 the Settings page shows
  Modern greyed out ("Modern needs Windows 10 or 11"), Classic selected, Interface rendering greyed; a saved Modern
  choice counts as Classic there. That case is not a fallback, so no warning box.
- Linux (Proton / Wine): untested. The hook detects Wine at start (`ntdll!wine_get_version`, hook\src\platform.h)
  and, with `wine_safe=1` (default), does not try Modern: Classic at once, no 10 s wait, no warning box (status
  reason `9` plus a trailing `l1`, e.g. `uc9r0g-0w1l1`); Settings shows Modern greyed out ("untested on Linux /
  Proton"). `wine_safe=0` in features.user.ini tries Modern as on Windows (then the 10 s fallback applies). Dev test
  on Windows: `SHEXP_FAKE_WINE=1` (ignored in player installs). Possible later: the Chromium switches Wine needs.
- Harness check (status file mocked through a scratch mod's override): `uc4r0g-0` banner; same code after a reload
  not repeated; `um0r2gs2` two lines; `um0r0g-0` nothing; Settings line for `uc1r0g-0`. Not yet checked in game
  (`-GpuFailAfter`, `-KillHostAt`, and `SHEXP_UIHOST` pointing at a missing exe produce the real codes).
- Follow-up: after 3 crashes the hook gives up and the session has no interface. Switching to the Classic engine there
  (create the engine's own browser mid-session and forward the IBrowser calls to it) would leave the player a UI and a
  warning; needs in-game testing with `-KillHostAt`.

## Layout differences of Chromium 156 vs Chrome 54 (fixed in our package)
- **Embark screen, biome panel** (play-test note 22, 2026-11-21; user: "the icons should be 1 row of 4 and that causes
  the minerals text to clip into the bottom"). Stock `ui/shell/select_settlement`: the 4 rating icons per resource are
  37 px inline-blocks in a table cell (`#vegetation`, `#wildlife`, `#minerals`) of the fixed 428 px `#terrainStats`.
  They need 185 px (4 x 37 + the whitespace between them + 16 px padding); Chromium's newer table layout (TablesNG,
  Chrome 91+) splits the 428 px differently from Chrome 54 and gave that column 178 px, so the 4th icon wrapped and
  each row grew from 51 to 93 px (table 516 vs 390 px), pushing the Minerals text past the scroll.
  Fix, baked into stonehearth.smod (`patches\smod\stonehearth\ui\shell\select_settlement\select_settlement.less`, the
  stock file + one rule): `white-space: nowrap; width: 1%` on those three cells = the column is exactly as wide as its
  icons, the titles keep the rest (all on one line). ACE only overrides that screen's .js (seasons), not this panel.
  Harness (stock template + the game's compiled less, Chromium 156): before 3 + 1 icons, 178 px column, table 516 px;
  after one row of 4, 185 px, table 390 px, at 2560x1441 / 1920x1080 / 1366x768 and at page zoom 0.71 / 1 / 1.33.
  Not checked yet: Classic (Chrome 54) and in game.
- Harness note: the game compiles every mod's .less together (less 1.3.3); one syntax error drops ALL styles.
- **Citizens window, stray horizontal scroll bar** (play-test note 24, 2026-11-21; user: "There should not be a scroll
  bar in the citizen menu"). Stock `citizens.less`: `.workersListTableContainer { overflow-y: scroll }`, which makes
  overflow-x auto; the list is a `table-layout: fixed` table whose cells have widths plus padding (ACE's widths, its
  own citizens.less added on top of the stock one). Chromium 156 adds each cell's padding to its width (411 + 133 +
  51 + 51 + 259 + 5 x 53 + 2 px spacing = 1194 px) in a 1189 px box, so a 16 px horizontal bar and the unstyled
  (white) scroll corner appeared. Fix, baked (`patches\smod\stonehearth\ui\game\citizens\citizens.less`, stock file +
  `overflow-x: hidden` on that box): the same columns show (the list was scrolled to its left edge anyway, so the
  5 px past the edge were never visible), no bar, the list keeps its full 610 px height (594 with the bar).
  Harness (the game's compiled stock + ACE less, 5 rows like the screenshot): before scrollWidth 1194 > 1189 and a
  bar; after overflow-x hidden, no bar. Not checked yet: Classic and in game.
  Only in single-player games (user: it showed only in the new save; the benchmark saves are multiplayer-enabled):
  ACE gives the name column 400 px instead of 250 and the activity column 33 px padding instead of 43 when there is
  no "Working for" column (its cell stays, empty, so the auto column gets 0 px). Multiplayer: name 261 + activity 269
  + Working for 135 (the rest) = exactly 1189 px, no overflow. Single-player: 1194 px. What overflow-x hidden hides
  there: the right 2 px of the last job checkbox's 46 px label box, whose image is 32 px at its left edge, so no drawn
  pixel. Kingdom: none; NA's UI pack changes no rule of this table (only textures, the scroll thumb colour, button
  outlines, character-sheet and unit-frame colours).
  Other windows with a scrolling box around a table (stock / ACE .less; whether they overflow needs the game):
  shop bulletin dialog, save view, crafter workshop (show_team_workshop), ACE military mode, planter, pasture,
  stockpile. `tools\ui_hscroll_scan.ps1` opens citizens / tasks / town / pets / a workshop in game and lists every
  visible box that scrolls horizontally; `-OnlyScan` checks what is open (stockpile, pasture, planter by hand).
- **Settings header follows the kingdom** (play-test note 25, 2026-11-21; user: "If playing as a faction that alters
  the UI colors it does not follow it"). Kingdom looks come from the kingdom's UI pack (e.g. `northern_alliance/ui/
  manifest.json`, mod northern_alliance_ui, loaded for that kingdom), which overrides the stock textures
  `stonehearth/ui/root/css/images/gui/panel.png`, title.png, well.png, ... Windows draw panel.png 10x enlarged and
  centred (base.less `.borderImageBackground`), i.e. its flat centre colour: Ascendancy #55413A, Northern Alliance
  #3B4455, Rayya's Children #625E51. The header had a fixed brown colour, and the code that copied the nearest
  `background-color` found none (windows have only the texture). Now the header uses the same image the same way
  (stonehearth_expanded_settings.less), so it follows any kingdom or mod that overrides that file; the bar track is a translucent
  dark instead of brown. Harness with test mods carrying NA's and RC's texture overrides: header and window have the
  same image, size and position in all three; screenshots match.

- **Crafter window, "Craft Requirements Unmet" panel** (beta 2 feedback U1, screenshot 2026-11-24 12:14: the Queue
  Order Anyway button with pieces of its image tiled to its left and right). ACE's (and the stock)
  `show_team_workshop.less` give `.queueAnyway` and the order list's delete button
  (`#orderListContainer .orderListRow .rowDeleteButton a`) `background: url(...)` plus `background-repeat-x: no-repeat`.
  Chrome 54 knew the WebKit longhands `background-repeat-x` / `-y`; Chromium dropped them (Chromium 156:
  `CSS.supports('background-repeat-x', 'no-repeat')` is false), so the shorthand's default `repeat` tiled the image.
  `tools\css_compat_scan.ps1` (every property name in the page's compiled stylesheet against the page's own browser;
  in game with ACE + the user's Workshop mods: 805,992 chars, 227 property names) finds 24 unknown names: these 2
  `background-repeat-x` rules are the only ones Chrome 54 knew; the rest are -moz- / -o- / -ms- prefixes and typos
  (`diplay`, `font-color`, `font-face`, `font-width`, `spacing`, `align`, `user-input`) that Chrome 54 ignored too.
  Fix, baked (`app.js` `_shexpModernCss`, run on the compiled stylesheet in `_loadCsss` before it is added to the
  page): only where the browser lacks the longhands, every rule that sets `background-repeat-x` / `-y` gets the
  standard `background-repeat: <x> <y>` at its end, the other axis taken from the rule's own `background-repeat` or
  `background` shorthand (else `repeat`). Chrome 54 keeps its CSS unchanged. Works for any mod's stylesheet, as all
  are compiled together. Offline test `tools\luarun\tests\modern_css_test.html` (loads the function by its markers):
  8 rule shapes incl. both ACE rules, a data URL with `;`, a later shorthand, `@media`; the computed style matches a
  reference element; Chrome 54 faked (unchanged); PASS. In game (dev copy, 200 save, `tools\crafter_unmet_game_test.ps1`,
  2026-11-26): the computed `background-repeat` of Queue Order Anyway is `repeat-y` in Classic (Chrome 54, from its
  longhands) and `repeat-y` in Modern with the shim - the same. The crafter window in its normal ("met") state looks the
  same in both engines. The unmet panel (`-U1Only`, the dev copy rebaked with this fix; the baked shim logs "2 rule(s)
  ... got the standard background-repeat" at each page load) is now the same in both engines: one Queue Order Anyway
  button (410 x 57) with nothing tiled beside it. The wrapped requirement text of the player's screenshot ("Requires a
  placed Carpenter Workbench" on two lines, the second at the window's bottom edge) is ACE's own layout, not ours: the
  text needs 364.9 px on one line in its fixed 340 px box (15 px AutourOneRegular) in Chrome 54 and in Chromium 156
  alike, so both wrap it the same way (340 x 36). (Test note: there is one crafter window per crafter job, all
  `id="craftingWindow"`, and jQuery's `#id` gives only the first; the test takes the shown one by attribute.)
- **CSS Chrome 54 ignored that Chromium 156 applies** (beta 2 feedback D1, 2026-11-26). The other direction of the same
  change: a mod author tuned a window in Chrome 54, where some newer CSS silently did nothing; Chromium 156 applies it.
  `tools\css_compat_scan.ps1 -Values` asks the page's own browser `CSS.supports(property, value)` for every distinct
  declaration of the compiled stylesheet (in game: 2,877 with ACE + the user's Workshop mods), `-Compare` lists what
  only one engine rejects (offline test `tools\luarun\tests\css_values_scan_test.html`). Result, dev copy:
  - dropped by Chromium 156: `background-repeat-x: no-repeat` (the U1 rules above, now shimmed) and
    `cursor: image-set(url() 32x)` (`.disabled`, `#cropPalette .list tr.disabled`: a cursor; Chromium wants the `1x`
    form or a plain `url()`, which is listed next to it, so the plain cursor applies);
  - applied only by Chromium 156: `display: inline-grid` (Workshop mod Pet Expansion, `.petsManager .petsList` and
    `.petsManager #petDetails`: no CSS grid before Chrome 57), `position: sticky` (our own Settings header, made for
    it), `gap: 15px` (`.bulletinDialog .perk`), `cursor: url()` without a fallback (same two rules as above),
    `text-decoration-style / -color / -line` and `hyphens` (`.resetAllCss`, `#perfmon input[type='checkbox']`: resets
    to the default, no visible change).
  Pet Expansion (D1) in game: the window works in both engines, but in Modern the grids take effect - the details box
  is shorter, its buttons sit higher and the list columns are wider than in Classic. For its author: remove
  `display: inline-grid` from those two rules (or set `display: block`) to get the Chrome 54 layout in both engines.
  Paste-ready note for the Pet Expansion author (Discord; style of our ACE notes):

~~~text
Hi! We're **Stonehearth Expanded**, a performance and bug-fix project for Stonehearth (private beta). One of its options runs the game's interface in a current Chromium (156) instead of the game's built-in Chrome 54, and Pet Expansion's Pet Overview is laid out differently there.

**Pet Overview: `display: inline-grid` now takes effect**
`ui/game/pets/pets.less:31` (`.petsManager #petDetails`) and `:134` (`.petsManager .petsList`)
Chrome 54 has no CSS grid (it came in Chrome 57), so in the game's own browser these two lines do nothing and the window was laid out without them. A current browser applies them: the pet details box gets shorter, its buttons move up and the list's columns get wider.
Fix: remove the two lines. The window then looks the same in both browsers, the way you laid it out.
```diff
@@ pets.less:31 (#petDetails) @@
-      display: inline-grid;
@@ pets.less:134 (.petsList) @@
-      display: inline-grid;
```
We checked it in game: with those two lines removed, the window's boxes and column headings sit exactly where the game's own browser puts them.
Checked with Pet Expansion from the Workshop (item 3730494182, version of Nov 6) and ACE 0.9.6.21b.
~~~

  Citizen Equipment Manager (D2): its overview window looks the same in both engines. The user remembered an error
  (from before beta 1, maybe gone); the 11-25 log has none. In game (Modern, `-D2D3`, page errors collected): overview
  from its start-menu path with every tab, Choose Equipment (the citizen window, next / previous), Preferences (the
  shared styles window), the unit frame's equipment command (via doCommand) and the character sheet's button all open
  and draw normally; no page error. Its .js uses nothing that differs between Chrome 54 and 156 (plain ES5, none of the
  removed APIs), and Chromium 156 rejects none of its CSS declarations. Nothing found. ACE's task manager meter (D3,
  "workload bar"): a 106 x 12 px bar at the bottom right (1642, 1056 at 1920 x 1080), inside the start menu's row,
  right of the terrain-vision buttons; clicked, its details panel opens above it at the right edge, over the chat
  button. Same in both engines (ACE's own layout). The user (2026-11-26): "Yes, move it" -> PATCH 103
  `task_manager_details_clear` in `mods\stonehearth_expanded_ace\ui\expanded_ace_ui.js` (switch
  `mods.stonehearth.stonehearth_expanded_task_manager_details_clear`, on by default; stands down if ACE's `didInsertElement` of
  App.StonehearthTaskManagerView changes): when the panel opens, and while it is open when the window size changes,
  it is moved up just enough to end 8 px above every shown chat button / game speed control it would cover; its right
  edge and size stay ACE's, and with nothing under it it stays at ACE's place. Offline test
  `tools\luarun\tests\ace_ui_fixes_test.html?case=task_manager_details_clear` (ACE's real view, its panel CSS, the
  stock chat button / speed control places; 1920 x 1080, reopen, 1366 x 768, a taller chat button, no chat button;
  stand-down; 4 mutations caught): PASS. The harness gives such a case a laid-out frame (`layout: true`).
  In game (2026-11-26, main 79810d5's build, the dev copy's stonehearth_expanded_ace updated, 200 save,
  `tools\crafter_unmet_game_test.ps1 -D3Only` / `-D2D3`): in both engines the panel ends 8 px above the chat button
  (panel 1334,620 576 x 350; chat button 1861,978 52 x 62; speed controls 1756,1044 160 x 36 at 1920 x 1080), covers
  neither, `bottom` 65px -> 110px, status "applied".
  The user's real complaint ("clipping into another menu", screenshot 2026-11-23 15:32; coordinator's U4) is stacking:
  an "Accepted a Trade" dialog with the panel's category labels on top of it while the panel's background and charts
  were under it. ACE's `task_manager.less` gives `.name` / `.value` of each category row `z-index: 1`; they are flex
  items, so the z-index applies without `position`, and the panel (`position: absolute`, `z-index: auto`) forms no
  stacking context, so the labels stack against the whole page, above every window or dialog without a z-index. The
  same PATCH 103 now also gives the panel `z-index: 0` (a `<style id="shexpTaskManagerClearZ">`): one stacking
  context, all of it drawn where its background is, under the windows opened after it. Offline (same test case, ACE's
  category rows and their z-index rules, a later dialog over the panel): stock = all 4 labels on top of the dialog,
  fixed = the dialog on top of all 4; the mutation without the rule is caught.
  In game (2026-11-26 14:54-14:59, main's native build of 12:50 (79810d5) + this fix, ACE 0.9.6.21b fingerprint unchanged before and
  after, `-D3Z`): the panel open, then the Citizens window over it; what is on top at the first 6 labels: with the fix
  the Citizens window at all 6, with the rule switched off (ACE as shipped) the label at all 6 - in Classic (Chrome 54)
  exactly as in Modern, so it is ACE's own bug in both engines, and the fix works in both.
- **Top-right button tray over the Citizens window's title bar** (U3 screenshot 2026-11-25 18:03): the stock
  `debugtools` mod's debug dock (Radiant's own `mods\debugtools.smod`: `div.debugDock`, icons such as
  `/debugtools/ui/perfmon/images/icon.png`, item dropper, object browser, trace monitor, plus icons other mods add, e.g.
  creative_mode's). The dock (`position: absolute`) and the game's windows (`position: absolute`) both have
  `z-index: auto`, so the one later in the page is drawn on top, and the dock's container comes after the windows'.
  Same hits in Classic and Modern (`-D3Z` tray probe), so it is how the stock debug tools always drew, not ours.
- **Speed buttons showed the Windows cursor** (beta 3 list U5, user: "the play button and 3x speed is not using the
  proper stonehearth cursor"). Ours, in both engines, and not the Modern cursor shim: our speed cap greys out the 2x and
  4x buttons above 100 / 80 hearthlings (`shexpCapped`, docs\speed_cap.md) and gave them `cursor: default`, the
  browser's (= Windows) arrow. It wins over the stock hand: base.less `.control { .handCursor !important; }`, but the
  game's less 1.3.3 drops a mixin call's `!important`, and `#gameSpeed #ffButton.shexpCapped` is more specific than
  `#gameSpeed #controls div`. In game (`ace22_ui_game_test.ps1` R59, 200 save, main a9713cb): pause / play
  `url(Finalhand.cur), default` (Modern: the shim's `image-set(url(Finalhand.cur) 32x), default`), the capped 2x / 4x
  `default` in both engines. (The user's "play button" is most likely the 2x button, ▶▶; the 4x button's id is
  `speedThreeButton`. The real play button has the Stonehearth hand in both engines.) Fix: the capped buttons use
  Stonehearth's own arrow (`.arrowCursor`), like the stock disabled buttons (gui.less `.button.disabled`); the same for
  our Settings page's bars and change list (`stonehearth_expanded_settings.less`, also `cursor: default`). The shim's form is valid
  there: Chromium 156 keeps `image-set(url() 32x), default` and drops only a cursor without a fallback keyword (as Chrome
  54 does). No other keyword cursor in our files; stock `citizens.less` keeps its own `cursor: pointer`.
  Offline: `tools\luarun\tests\speed_cursor_test.html` compiles our game_speed.less / stonehearth_expanded_settings.less with the
  game's less-1.3.3.js and base.less's cursor mixins, as Classic (compiled CSS) and Modern (after the host's
  `kCursorShim`): pause / play = hand, capped 2x / 4x and the Settings bars = Stonehearth arrow, `.control` has no
  `!important`; the old `cursor: default` (mutation) is caught in both engines.
  In game (main 474f89a / 4574451, 200 save; `tools\cursor_hover_check.ps1` moves the mouse over 7 points of each speed
  button, the dock and the Citizens window and names the cursor Windows shows by its image + hotspot, since the engine
  copies every cursor it gets): R59 capped 2x / 4x = arrow.cur in both engines. Classic: pause / play = Stonehearth hand
  (Stonehearth arrow over their transparent pixels, which pass through to the world as in the stock game), capped 2x / 4x
  = Stonehearth arrow. Modern, the same with real mouse input (SendInput), plus the Citizens window (button = hand, panel
  = arrow) and the dock at three heights = Stonehearth cursors: no edge fallback. Two test notes: (1) moves made only
  with SetCursorPos before any real mouse input never reached the Modern UI (the 17:44 run: the Windows arrow at every UI
  point, no custom cursor built); after one SendInput move they do, so the tool uses SendInput. A player always moves a
  real mouse. (2) The first UI point of a session can show the Windows arrow for one move while Chromium loads the
  `.cur` through the host (built at that moment, "custom cursor 32x32 ... ok" in hook.log); the next move shows the
  Stonehearth cursor.

## Links clicked "to open elsewhere" restarted the UI (play test 2026-11-22, row 48; fixed in the host)
- User: "when saving a template and pressing middle mouse or moving, it restarted the UI", and later "my UI is
  currently broken". Log (user save, Modern engine): the page loaded `index.html#` from scratch twice, at 05:22:27 and
  05:22:34, with no "[bridge] navigate" from the game, no renderer crash (same renderer pid) and no script error just
  before. No template file was written in that session, so the save never got that far.
- Cause: most of the game's buttons are `<a href="#">` links with an Ember `{{action}}` (the confirm dialog
  `common/confirm/confirm.html` the "save building" question uses, unit-frame commands, citizens, bulletins, esc menu,
  save view, ...). Ember 1.8 handles only a plain left click. The engine forwards every raw mouse button to the
  browser, so a middle click (the camera button) or a Ctrl / Shift + click over such a button is Chromium's "open the
  link in a new tab / window". CEF then calls `CefRequestHandler::OnOpenURLFromTab`; the host did not implement it, and
  the default (false) loads the link in this browser's top frame: a full UI restart while the game keeps its state
  (open building editor, tools, windows), so the page comes back out of step with the game.
- Classic (Chrome 54) is not affected: the engine's `OnBeforeBrowse` (0x180295690) returns "cancel" for every
  navigation whose transition type is not an explicit LoadURL (`request->GetTransitionType() != TT_EXPLICIT`), which
  covers link clicks, reloads and the new-tab case [C from the decompile; not checked in game].
- Fix (`host_client.cpp`, branch uihost-link-tab): `OnOpenURLFromTab` always returns true (cancel) and logs
  `[host] cancelled opening <url> elsewhere (disposition N, ...)`. The click still reaches the page as a normal mouse
  event (an `auxclick` for the middle button). The UI never opens anything in a tab or window; the only real `href`
  in the stock / ACE UI is a font-site link in a CSS comment, and no UI code calls `window.open`, `location.reload`
  or submits a form, so the engine's wider OnBeforeBrowse rule is not copied (a host-side reload after a renderer
  crash, and DevTools reloads, keep working).
- Offline test: `bridge_test.exe --linktest` (plain, middle, Ctrl and Shift click on an Ember-like `<a href="#">`
  button). PASS = the page loaded once and the page saw all 4 clicks; exit code 0 / 2.

## Continue: black screen, no loading screen, UI only after F5 (beta 2 feedback U2 / M4; fixed in the host)
- User (beta 2, 2026-11-25): "No loading screen when hitting continue save from main menu (blackscreen) and UI does not
  auto load up until f5 is pressed"; the same when a multiplayer host switched saves (the guest).
- The engine's load path navigates the UI twice in quick succession: `empty.html` (screen torn down), then
  `loading.html` (the loading screen) once the load starts, and after the load `index.html`. The user's logs (11-25,
  ShUiHost + hook): the game sent `navigate empty.html` at 17:41:59.721, its client thread then got busy (resource
  reload) and answered that page only ~1.3 s later; it sent `navigate loading.html` at 17:42:01.066, and 11 ms later
  `load end empty.html` came. `loading.html` then had no load end and no load error at all: the navigation vanished, and
  the page stayed on the empty (black) page until `index.html` 35 s later. Normally the newer navigation aborts the
  older one (`load error -3 ERR_ABORTED for empty.html`, then `load end loading.html` - the dev copy's runs); here the
  older page's answer landed in the same instant. Chrome 54 inside the engine never showed it (Classic).
- Fix (`pipe_bridge.cpp`, branch beta3-ui): the bridge remembers the last URL the game asked for (`wanted_url_`).
  When a main-frame load ends on a different page (fragment ignored; `about:blank` ignored) it checks every 0.3 s
  while the browser still counts as loading (at the other page's load end `IsLoading()` is still true even when the
  wanted navigation was lost), and once nothing is loading and the wanted page has not loaded, loads it again (at most
  twice per navigation), logging `[bridge] <url> loaded, but the game asked for <wanted> last: loading that again (n)`.
  A newer navigation or the wanted page's own load end ends the checks. Each finished main-frame load also asks for
  full repaints at 0, 500 and 2000 ms (the frame the game shows is ShUiHost's last paint; a page that painted nothing
  new after its load would leave the previous frame up).
- Offline test: `bridge_test.exe --navtest` (empty.html answered 1.3 s late like the busy game; round 1 with the
  loading.html navigation dropped in the host by the test switch `--test-drop-navigate=3`, round 2 with loading.html
  sent right after empty.html's answer). PASS = loading.html is the last page loaded after each round; the host log
  shows the retry 0.3 s after empty.html's load end. (The first version, which only checked at the load end, never
  retried: `IsLoading()` was still true there.)
- In game (`tools\continue_game_test.ps1`, dev copy, main menu -> Continue -> the dev copy's "Apply Mod Changes"):
  real frames (`gfx_diag` frame shots) show the title, the loading screen at 62 and 78 s and the game UI at 100 s.
  The "UI only after F5" half did not reproduce here (no F5 is logged in the user's 11-23 multiplayer session either);
  the repaints cover the case where the page loaded but the game kept showing an old frame.
- U3 (same feedback, "after pressing f5 the citizen overview was broken (blank)", screenshot 2026-11-25 18:03): checked
  that the events kept from a poll the reload cancelled (`host_client.cpp` KeepEvents, `kept 226 bytes` at the F5)
  cannot reach the new page's calls: call ids come from the engine's counters (trace ids `DAT_182400fe8`, deferred
  ids), which keep counting across a page reload, and `radiant/js/radiant/object.js` drops events whose call id it
  never issued - the same as Classic, whose per-browser queue survives the reload and hands the old page's events to
  the new page's first poll. The dev copy (ACE + the user's Workshop mods, Citizen Equipment Manager included) showed
  all 405 rows after `location.reload()`; the user's log has no script error when the window was opened (18:02-18:03).
  Not reproduced; the only errors after that F5 were `_updateProcessingMeterShown is not defined` in the Workshop
  mods autoharvest_mod and hunter (`ui/game/start_menu/start_menu.js:13`), not ours.

## Our ACE UI fixes against ACE 0.9.6.22 (Steam update 2026-11-26 15:01)
Offline (`tools\luarun\tests\ace_ui_fixes_test.html` with `/ace/` = the 0.9.6.22 extract: the real fingerprint check
of each fix plus its stock / fixed / stand-down / mutation checks), all 18 fixes of
`mods\stonehearth_expanded_ace\ui\expanded_ace_ui.js`:
- 16 apply unchanged, every check passing (the bug still in ACE's code): PATCH 57-64, 72, 78, 86-89, 102, 103.
- PATCH 56 `component_panel_traces`: ACE rewrote `_destroyTraces` / `_onEntitySelected` and fixed the "global self"
  half (the view's tracer ends at each selection); each update of the selected entity still traced its component-info
  object once more (6 traces after 5 updates, kept until the selection changes). The fix now has two variants
  (`variants` in the fix list: the first whose fingerprints match is installed, `ShExpAceUi.variant` says which):
  0.9.6.21b = both halves as before; 0.9.6.22 = only the trace-once half, its `_destroyTraces` wrapping ACE's own.
  Test case `component_panel_traces` (on 0.9.6.22): PASS (stock: pile-up still there, what ACE fixed stays fixed;
  fixed: the 0.9.6.22 variant; stand-down; 5 mutations caught); `component_panel_traces_21b` keeps the 0.9.6.21b one.
- Test layout since the user's decision (beta 3 targets ACE 0.9.6.22): `ace_ui_fixes_test.html` serves `/ace/` = the
  0.9.6.22 extract and `/ace21b/` = the 0.9.6.21b extract. Cases whose ACE file differs between the
  two have a 21b twin (`component_panel_traces_21b`, `is_material_guard_21b`); on 0.9.6.22 `is_material_guard` is a
  `standsDown` case (the fix must stand down, ACE's own code must handle the items). For every other case the run
  compares its ACE files with the 21b ones and counts them as covered when they are the same (a differing file
  without a 21b case fails the suite).
- PATCH 85 `is_material_guard`: ACE 0.9.6.22 added the same guard (`catalogData && catalogData.materials && ...` in
  `_scrollSellPalette`); its stock code no longer throws. The fix stands down there on its own and stays for 0.9.6.21b.
- Unchanged ACE files for PATCH 87 / 103 (task_manager.js / .less); `show_team_workshop.less` still uses
  `background-repeat-x` (the U1 shim still needed).
- Loss 1 of the AOC chat's audit (`docs\ace_0.9.6.22_audit.md`): ACE 0.9.6.22 overrides `radiant/js/radiant/trace.js`
  in its manifest with its own copy (stock + each node's new child traces registered in the RadiantTrace's map), so our
  baked radiant.smod trace.js - the fix of the nested-trace UI leak (Discord item 64) - is not loaded in its games.
  ACE's registration ends those traces only when the whole RadiantTrace ends; replaced children's own children stay
  alive and keep receiving updates, and a late update of a destroyed node expands new children nobody ends.
  PATCH 105 `trace_nested_cascade` (stonehearth_expanded_ace, switch `mods.stonehearth.stonehearth_expanded_trace_nested_cascade`, on)
  puts both parts back as a run-time wrap, no Radiant code copied: `RadiantTrace.prototype._expand_uri` /
  `_expand_object` and the node traces `radiant.trace` makes inside `_expand_uri` (marked with their RadiantTrace; a
  node's children = the nodes of the same RadiantTrace made while its own `_expand_object` runs, so a view calling
  `traceUri` inside a notification makes no child). A node's destroy ends its children and leaves its parent's list; an
  update of a destroyed node is ignored. Installed when the file loads (the long-lived traces start before the game has
  loaded; the framework's new `early` fixes) and undone if the switch says off. Variants by `_expand_uri`'s fingerprint:
  ACE 0.9.6.22's (2164/75e7da2c) and the stock one (1957/84f25fd8) get the wrap; our baked one (2673/9c7b6fdc) needs
  nothing. Chosen over a manifest override of the same path: that would ship Radiant's trace.js (or load ACE's file
  synchronously from ours during page start-up). Offline (`ace_ui_fixes_test.html`, cases `trace_nested_cascade` /
  `_22` / `_baked`: a root whose child is swapped 4 times, each child naming a grandchild; a late update to a destroyed
  child node; everything ended): stock and ACE 0.9.6.22 show the leak (grandchildren of replaced children alive, the
  late update expands a new child), the fix ends them (6 children ended with their parents, 1 late update ignored),
  stand-down, 5 mutations caught; on our baked trace.js the fix does nothing and all is right either way.
- In-game check list for when the game slot reopens: the Citizens window with ACE 0.9.6.22's new column widths
  (`citizens.less`: a stat column 117 px + padding, activity 200 px, new margins) - Modern and Classic, single-player and
  multiplayer saves, with our baked `overflow-x: hidden` (no stray horizontal bar, nothing cut off at the right); the
  PATCH 56 0.9.6.22 variant in game (select an entity with a component-info object, let it update, select another); and
  PATCH 105 with ACE 0.9.6.22 (status "applied" with the 0.9.6.22 variant; the page's trace / listener count over a few
  minutes of play stays flat instead of climbing - the audit's earlier measure was 4,349 -> 48,496 listeners in 2 min).
- Classic fingerprints (AOC chat, 2026-11-26: PATCH 78 `cost_list_hidden` stood down in Classic with "ACE changed", each
  of its four prints one character longer than ACE's file): Chrome 54's V8 gives an unnamed function's text back as
  "function (" + its parameters even when the file says "function(". `U.srcPrint` stays the print of the text as read;
  `U.srcPrintAlt` is the print of the same text with a leading "function (" turned into "function(" (null when the text
  does not start that way), and a fix whose functions match in either form applies. The expected prints in the fix list
  stay those of ACE's files, so nothing changes in Modern. Offline case `classic_prints` (`ace_ui_fixes_test.html`):
  every case's ACE files loaded with `Function.prototype.toString` patched the Chrome 54 way; all fixes "applied" except
  PATCH 85 (stands down on 0.9.6.22, as in Modern); without the alt check (mutation) PATCH 57 and others stand down.
  The emulated prints equal the real ones: in game (Classic, main 7066feb, before this fix) `String(function() {})`
  gave "function () {}" and `function(a,b) {}` gave "function (a,b) {}" (Modern: as written); 12 fixes stood down with
  prints exactly one longer (PATCH 57 `init` 489/d4ce79f1, the same as the offline mutation run).
- In game 2026-11-26 (ACE 0.9.6.22 unchanged before / after, 200 save, `tools\ace22_ui_game_test.ps1`, main 7066feb):
  PATCH 105 and PATCH 56 "applied" with their 0.9.6.22 variants in both engines; PATCH 85 stands down. Page traces
  stay flat with PATCH 105: Modern 572 / 588 / 553 traced addresses at 160 / 220 / 280 s after launch (614 / 630 / 587
  trace objects), Classic 576 / 588 / 586; child traces ended with their parents ~150 a minute (Modern) / ~40
  (Classic), no late update.
  Citizens window with ACE 0.9.6.22's widths, both engines: list 1176 px wide with nothing past it (scroll width the
  same), `overflow-x: hidden`, headers 60 / 182 / 37 ... / 220 / 124 / 37 ...; frames look right. Not shown yet: the
  PATCH 56 trace-once half in game (the citizen picked had no component-info object; ACE adds one for titles) - the
  script now picks a citizen that has one (R56-R58).

## Title logo: "STONEHEARTH / EXPANDED" banner (user 2026-11-21)
The user found the game's unused `ui/shell/title/images/stonehearth_logo_beta.png` (the wordmark over a dark banner
plate reading "BETA") and asked for it with "EXPANDED" on the banner, the letters white to `#97ffdc`. `app.js`
`App._shexpBannerLogo` builds it at run time from the player's own file (canvas: "BETA" painted over with the plate's
colour per row, "EXPANDED" drawn in the game's Grobold with the same 38 px cap height, white -> #97ffdc and the 3 px
steel-blue drop of the original), so no Radiant art is in our package; `_shexpBrand` shows it instead of the stock
logo, only while our hook is loaded (as before). It is 64 px taller than the stock logo and the menu starts 26 px under
the stock one, so it moves up to 16 px from the top and, if needed, shrinks just enough to end 8 px above the menu
(the menu never moves). If it cannot be built, the older "EXPANDED" word under the stock logo is shown.
`tools\make_expanded_banner_logo.ps1` draws the same picture offline for previews. Harness (CEF 156, 2560x1440):
700x196 at top 16, 8 px above the menu, Grobold loaded. Not checked yet: Classic (Chrome 54) and in game.

## Binary hardening and the sandbox (next update, 2026-11-27; branch uihost-hardening, not beta 3)
Release review: dumpbin showed ASLR + high-entropy VA + DEP but no Control Flow Guard on our native binaries, while
CEF's own (libcef.dll, dxcompiler.dll, bootstrap.exe) have CFG and CET.
- **ShUiHost.exe**: `/guard:cf` (our files and libcef_dll_wrapper.lib; a wrapper lib without the
  `libcef_dll_wrapper.guardcf` stamp is rebuilt) and `/CETCOMPAT`; build_uihost.cmd fails if dumpbin does not show
  both. The hook DLL, mimalloc, the injector and the Lua DLL get `/guard:cf` too (hook\build.cmd, build_lua.cmd;
  hook\lua51\test\RESULTS.md). The game exe has no CFG, so in the game process those DLLs' checks are no-ops.
- Harness (2026-11-27 14:53-14:56, slot from the coordinator): bridge_test auto (CPU frames), auto --gpu, linktest,
  readytest, killtest, popuptest, gaveuptest, navtest: all PASS. Process probe while up: every ShUiHost process
  runs with CFG on; the browser process (ours + Chromium's GPU and network, `lowmem`) also with the hardware shadow
  stack on (Ryzen 9800X3D; CET), the renderer and utility processes with it off (Chromium starts its children so).
- **In game (2026-11-28 01:35-02:11, coordinator's slot, main 604a8f7)**: main's hook\build rebuilt hardened (hook
  C7389D0D..., ShUiHost 2C22A883..., no dxcompiler.dll in hook\build\uihost) and the dev copy's lua-5.1.5.dll =
  main's CFG one (4D5BEEC9...; the release one E179125E... kept aside).
  - `tools\hardening_ingame_check.ps1` (runs\20261128_013637_hardening): **PASSED, 0 failed checks**, 69 PASS lines -
    clean copy (PLAY + Steam's Play, Modern + Classic, the hook 1000 / 3000 ms late) and dev copy; W^X 0 regions of
    ours in every start, the hash gate, no crash. 2 warnings, neither new: the Classic dev start did not close in 60 s
    (killed; the same warning as the release build's run 20261126_225851) and Discord was not running (its pipe checks
    not done).
  - One "on" benchmark, as the beta 3 verify's c4_ours_200_4x (200 save, 4x, 15 min, -Playtest -SegmentHeap, the
    player features): run 20261128_015252 **16.22 t/s** (release 20261127_134126: 16.12, 20261127_021017: 16.22),
    frames > 66 ms 11.3 % (14.1 / 11.5), Lua updates >= 100 ms 178 (172 / 152), lua_update 26.42 ms/t (26.78 /
    26.52), private bytes 7.52 GB (7.41 / 7.49), 0 asserts: the same as the release build within run-to-run spread.
  - `launcher\test\offline_test.ps1`: 324 / 324, including the payload's uihost holding only the run-time files
    (no dxcompiler.dll). ACE 0.9.6.22 unchanged before / after.
- **`--devtools-port` default 0** (was 1339): without the switch nothing listens (standalone start: "DevTools off",
  no listening socket of the host); with `--devtools-port=1341` it listens on 127.0.0.1:1341. The game always passes
  the port (0 for players), the harness tools too.
- **dxcompiler.dll (25 MB)**: Dawn's (WebGPU) DXC shader compiler; libcef.dll's own text: "Use DXC instead of FXC
  for compiling HLSL when dxcompiler.dll is available" (FXC = d3dcompiler_47.dll, which stays). No ShUiHost process
  loads it in normal use (CPU or GPU frames: d3d11 + d3dcompiler_47 only), and with it removed the CPU and GPU auto
  runs pass with the same frames (screenshots content as with it). WebGPU probe (slot 15:39-15:40, GPU mode, with and
  without the file): the UI page `http://radiant/...` and `about:blank` are not secure contexts
  (`isSecureContext` false), so `navigator.gpu` is undefined: the UI cannot use WebGPU at all, and no process loaded
  dxcompiler.dll, dxil.dll or d3d12.dll. **Left out since this branch**: build_uihost.cmd does not copy it (and removes
  one an older build left), the payload tool leaves it out by name even if a build folder has it
  (launcher\test\offline_test.ps1 checks that). 25 MB less to download; no RAM change (it was never loaded).
### Turning the Chromium sandbox back on: what it would take (feasibility only, nothing changed)
Today `settings.no_sandbox = true` (main.cpp): every ShUiHost process runs with the user's full rights. What the
sandbox would protect against: the page runs the stock UI plus every mod's UI JS/HTML (Workshop content); the network
is already off, so the attack surface is a malicious mod using a Chromium bug. The game's Lua is sandboxed, the UI is not.
- **CEF 156 has no `cef_sandbox.lib`.** The Windows sandbox (since about CEF 138) comes with CEF's prebuilt `bootstrap.exe`
  (in the SDK's `Release\`, CFG + CET, unsigned): it holds the sandbox code, is renamed to the app's exe name, loads
  `<name>.dll` from its folder and calls the DLL's exported `RunWinMain(hInstance, cmdline, show, sandbox_info,
  version_info)` (`include\cef_sandbox_win.h`). So: ShUiHost becomes `ShUiHost.dll` (our code, `/DLL`, `wWinMain` ->
  `RunWinMain`, `sandbox_info` passed to `CefExecuteProcess` and `CefInitialize`, `no_sandbox = false`) next to a
  renamed `bootstrap.exe` as `ShUiHost.exe`. The game's start of `ShUiHost.exe --pipe=...` stays the same.
- **bootstrap.exe must come from the same CEF build** as libcef.dll (it carries a sandbox compatibility hash): it is
  updated with every CEF update, from the same SDK - as libcef.dll is today.
- **Signing**: bootstrap.exe checks the client DLL's signature (its strings: "certificate requirements",
  "Signature verification failed"): as CEF documents it, a signed `ShUiHost.exe` needs `ShUiHost.dll` signed with the same
  certificate (to confirm on the first signed build).
  make_release signs both anyway (OurPeNames + ShUiHost.dll); dev builds are both unsigned.
- **Our manifest** (DPI awareness PerMonitorV2, common controls 6, Windows 10/11) is in our exe today; bootstrap.exe has
  its own: ours would be merged in with `mt.exe` (and our icon / version resources with rc) before signing.
- **Imports of the DLL**: bootstrap loads the client DLL into every process type, the renderer too, before its
  lockdown. Chromium's renderer runs with win32k lockdown, so user32 / gdi32 / ole32 / windowscodecs ... must not load
  there: link them `/DELAYLOAD` as CEF's own cmake does (CEF_DELAYLOAD_FLAGS, cef_variables.cmake) and keep static
  initialisers free of Win32 UI calls. Our renderer-side code is only `OnContextCreated` (runs the cursor shim JS):
  sandbox-safe.
- **Our pipe / shared memory / GPU textures are not touched**: they live in the browser process, which is the sandbox
  broker and stays unsandboxed. With the `lowmem` profile (players) GPU and network run in the browser process
  (`in-process-gpu`, `NetworkServiceInProcess2`), so the only sandboxed child is the renderer; the shared-texture path
  (GPU mode) is unchanged. The `engine` profile's separate GPU process would get Chromium's GPU sandbox, which
  Chrome's own off-screen shared textures work under.
- **Fallback**: a renderer that cannot start under the sandbox on some PC (security software) crash-loops, and the
  host already reports that (kGaveUp) and the game falls back to Classic and remembers it (pre-beta item 1).
- **Effort**: about a day of build + code changes (DLL target, RunWinMain, delay-loads, bootstrap copy + manifest,
  payload allow-list / make_release names / notices), then the full test set: bridge_test (all cases, CPU and GPU),
  uihost_startup_race_test, uihost_mem (the sandbox adds no process in `lowmem`), the in-game UI tests in both frame
  modes, the clean-install test, the hardening check. Memory: no extra process for players; bootstrap.exe is 4.3 MB.
