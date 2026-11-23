# ShUiHost: out-of-process UI host on CEF 156 (roadmap §6, architecture B)

Plan: `cef_upgrade_plan.md`. Engine-side reverse engineering (phase 0): `ui_host_engine_side.md`.
Code: `native/uihost/` (own files only; nothing in `native/hook/shperf_hook.cpp` yet).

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

Build: `native\uihost\build_uihost.cmd` (VS 18, no CMake needed; `MP=<n>` env for parallel compile; the
wrapper lib is built once). Output: `native\build\uihost\` with the CEF runtime next to the exe
(only the en-US locale is copied).

## Running the standalone harness (no game)
```
native\build\uihost\ShUiHost.exe --game-dir=C:\Dev\Stonehearth --size=1600x900
    [--mods=radiant,stonehearth,northern_alliance,rayyas_children] [--mod-dirs=<dir>;<dir>]
    [--profile=lowmem|engine] [--devtools-port=1339]
    [--screenshot=out.png --screenshot-after=20 --exit-after-screenshot] [--exit-after=60]
```
- Log: `shuihost.log` next to the exe (console lines, 404s, unanswered mock calls, `[mem]` every 10 s).
- DevTools: `http://127.0.0.1:1339` (port 1339 so it never clashes with the game's Chrome 54 on 1338);
  `tools\uihost_cdp.ps1 -Eval '<js>'` evaluates JavaScript in the page.
- Harness keys: Ctrl+F5 reload, Ctrl+F9 screenshot.
- Any Chromium switch on the command line is passed through.

## Phase 1 results (2026-11-18, standalone, no game)
- **The real UI boots in Chromium 156 unchanged**: vanilla `index.html` → Ember 1.8.1 / Handlebars 1.3.0 /
  jQuery 2.1.4 load, 139 templates compile, the less.js styles build, route `shell/title` → the full title screen
  (logo, New Game/Singleplayer/Multiplayer, Mods, About/Settings/Exit) about 1 s after start. Screenshot:
  `native\build\uihost\shot4.png` (not in git; 1600×900, UI over a plain background).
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
1. **Game side** (new files `native\hook\ui_remote.{h,cpp}` + a small registration in `shperf_hook.cpp`; feature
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
| Protocol | `native/uihost/ui_protocol.h` | message types, framing, `ShmHeader` (spinlock, seq, ≤64 dirty rects, BGRA pixels at +4096), `KeyBits` |
| Game-side link | `native/uihost/ui_host_link.h` | engine-independent: creates pipe + frame section, starts `ShUiHost.exe` in a kill-on-close job, waits for it to connect (10 s), reader thread (requests, cursor, ready), `ConsumeFrame`, `HasContentAt`, resize = new section |
| Engine adapter | `native/hook/ui_remote.h` | `RemoteBrowser` with IBrowser's 11-slot vtable; `patch_call` on the factory call 0x180215f16; per request: engine `HttpDeferred` built like `GetResourceHandler`, our `std::function` impls for Done/Fail, our `shared_ptr` control block (fails the request if the deferred dies unresolved), engine request fn called on the link thread |
| Host bridge | `native/uihost/pipe_bridge.*` | `--pipe/--shm/--size/--parent-pid` mode: Backend = pipe, FrameSink = shared memory (popups composited), cursor → IDC id, zoom-to-fit with the engine's formula, input translated with the game's key state |
| Hook switch | `shperf_hook.cpp` (3 lines) | `ui_host=1` in features.ini; host exe = env `SHPERF_UIHOST` or `<hook dir>\uihost\ShUiHost.exe` |
| Tests | `native/uihost/test/bridge_test.cpp`, `tools/uihost_game_test.ps1` | fake game on the same link code (test page: XHR POST, text input, `<select>` popup, alpha hole); in-game launch + DevTools check + screenshot + memory |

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
(`ui_host: game vram ...`), both from DXGI `QueryVideoMemoryInfo` (`native/uihost/vram.h`). On integrated GPUs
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
- **Fallback works**: run 4 logged `GPU mode OFF: forced by SHPERF_GPU_TEST_FAIL -> restarting the UI host with
  software frames`, new host after 1563 ms, page reloaded.
- Verdict: keep `ui_gpu_raster` **off by default**; the Settings entry shows the measured cost and says CPU is the
  better choice for most players. Not checked: a visual in-game screenshot (the game window was not in front; the
  copy path is the one verified pixel-exact in `bridge_test --gpu`) and click-through on transparent areas in GPU
  mode (alpha mask, verified only in bridge_test) - both need a short play test.

Fallback test: `SHPERF_GPU_TEST_FAIL=<n>` (or `tools\uihost_game_test.ps1 -Gpu -GpuFailAfter <n>`) makes the game
declare GPU mode failed after n GPU frames; hook.log must show `GPU mode OFF ... -> restarting` and software frames
afterwards.

## Settings page: memory bars + options in the Graphics tab (`mods/shperf_settings`, user request 2026-11-18)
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
  `SHPerfSettings.register({key, label, text, restart, def, requires, options: [{value, label, ram, vram, measured, text}]})`.

- Saved with `radiant:set_config('shperf.<key>')` on OK/Apply → `user_settings.json` `"shperf": {...}`; the hook
  reads that section at start (`ui_remote.h` `ApplyUserSettings`, overrides features.ini). Benchmarks and the
  test script set `SHPERF_NO_USER_SETTINGS=1` so a player's choice never changes a measured run.
- Numbers come from `/shperf/status`, answered by ShUiHost itself (`PipeBridge::StatusJson`: DXGI
  per-process VRAM of host + game, budget, adapter name, integrated flag; private RAM of both). With the Classic
  engine (Chrome 54) there is no such endpoint and the bars say "shown with the Modern interface engine".
- Standalone preview: the harness answers `/shperf/status` from `mock_calls.json` → `shperf_status` (sample
  data, labelled "preview data").
- **Shipped in the package** (user decision 2026-11-18: show the new graphics and UI settings by default, every
  option itself off): baked into `stonehearth.smod` as `stonehearth/ui/shperf/shperf_settings.js` + `.less`
  (`patches\smod_add.txt`), loaded by the patched `app.js` (`_shperfBakedUi`, after the manifests' files).
  `mods\shperf_settings` stays the single source. A deployed dev copy is loaded instead of the baked one (same
  file name in a manifest), and a second copy that runs anyway does nothing (`SHPerfSettings.loaded`).
- Shown only while the hook runs: App.shperfHookActive / the hook's `/stonehearth/ui/shperf_hook_only/ping`, or
  ShUiHost's `/shperf/status`. The patched package started without the hook keeps the stock Graphics tab.
- Next to the graphics options (`app.js` `_shperfGfx`, "Expanded graphics" box, gfx=1): that box is appended a
  moment later (after a config read); a MutationObserver keeps "Interface" the last block, the tab's own `:after`
  (90 px) keeps it above OK/Cancel and replaces their `.shperfGfxSpacer`. Their "Graphics memory used by the game"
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
- **Memory model of the whole tab** (`shperf_settings.js` `memoryOf` / `pending`): the change is
  `memoryOf(chosen) - memoryOf(baseline)` over one configuration, so options that interact (render scale shrinks
  the deferred renderer's targets) add up correctly. Inputs:
  - the game's own options (stock and ACE `settings.js` both have `getGraphicsConfig()`; baseline = `oldConfig`
    when the window opened, then what OK saved: the window is only hidden and reused),
  - the graphics chat's options (`app.js` `_shperfGfxBuild` now sets `view._shperfGfxValues()`: saved values and
    the sliders' values, with their labels and choice texts),
  - ours (baseline = what runs now, from the hook's status code: a choice saved with OK keeps showing as a change,
    "after a restart", until the game restarts; a fallback counts as the saved choice).
- **Costs**: render targets from the pipelines, per pixel of the window (`devicePixelRatio` x CSS size):
  deferred ("high quality") renderer 132 bytes/pixel (`forward_postprocess.pipeline.xml` `<Setup>`: GBuffers 4 x
  RGBA32F + depth, Final / Emissive / RGBA8_DepthAlias_Temp RGBA32F, Water RGBA8 + depth, Temp + BlendWeights
  RGBA8), scaled by render scale²; `gfx.h` adds ShperfAA (RGBA8) below 100 %, ShperfGI (RGBA16F at half the 3D
  resolution), ShperfFwd (RGBA8 + depth) for the fallback renderer below 100 %. At 2560x1440 the deferred targets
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
- **CPU bar** ("Processor"): share of the whole processor, game and interface, from ShUiHost's `/shperf/status`
  `cpu` (`PipeBridge::StatusJson`: `GetProcessTimes` of the game and of the host + its child processes since the
  previous request ≥ 0.5 s before; null on the first, the page asks again after 1 s once). An older ShUiHost
  without `cpu` → "needs a newer interface host". No pending CPU change (no data per option).
- **Descriptions** no longer list "+N MB" (tooltips, the cost column, the GPU option's text).
- **Restart dialog** after OK: the game's own `App.StonehearthConfirmView` ("Restart required", "Game requires
  restart to apply changes:" + the options) on `App.gameView` in game, `App.shellView` on the title screen, for
  what this OK changed that applies at the next start (ours, the game's "force 32-bit" box). The game's graphics
  options and ours in `_shperfGfx` apply at once (the hook reloads the pipeline).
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
- GI removed from the cost model (note 18); a missing `gi_quality` in `_shperfGfxValues()` is fine.
- Harness (ACE and stock settings screens): hover lists open and list the changes; render scale 75 % → green 6 px,
  "(≈−76 MB)" green; shadows saved at 5 → off: "(−320 MB)" video memory and "(−380 MB)" RAM in green; off → 5:
  orange; max lights 100 → 40: "±0 MB (not measured yet)"; GI key removed from the accessor: no error.
  Not checked: Classic (Chrome 54) and in game.

### A cost for every option (user 2026-11-21: "the bars didn't move"; play-test note 2)
Only shadows off ↔ Ultra (measured), render scale and the fallback renderer (render-buffer formula) moved the bars;
every other option was "not measured yet" and added nothing. Now every option on the tab has a cost and a reason in
the hover list (`shperf_settings.js` TABLE / FORMULA / NO_MEMORY), from the decompile and the pipeline:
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
(`tools\smod_patch.ps1`, fixed files under `patches\smod\`; originals in `<game>\shperf_smods\original`, bench_run
`-Vanilla` swaps them back). ACE fixes stay the separate ACE mod (`stonehearth_expanded_ace`, formerly `shperf_acefix`; play-test note 23). Fixes specific to Chromium 156 live in
the host (the cursor-edge shim above).

## Fallback warnings (user request 2026-11-18: "give warnings if the UI reverts back to the original at any time")
Every fallback used to go to hook.log only. Now the hook keeps a status (`ui_remote.h` `UiStatus`) and answers
`GET /stonehearth/ui/shperf_hook_only/uistatus` through the UI request dispatcher (`brand.h`; works in both engines,
also when ShUiHost never started; installed whenever ui_host was requested). brand.h answers only short strings, so
it is a code: `u<engine><reason>r<restarts>g<gpu><gpu reason>`, e.g. `um0r0g-0` = Modern, nothing happened.

| event | code | what the player sees |
|---|---|---|
| Windows older than 10 | `uc1...w0` | no warning box (Modern cannot run there): Settings shows Modern greyed out, "needs Windows 10 or 11" |
| ShUiHost.exe missing | `uc2...` | same, "ShUiHost.exe is missing (the uihost folder next to shperf_hook.dll)" |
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
  `<game>\shperf\logs`, dev `C:\Dev\StonehearthPerf\runs`): the host stops before the connect (e.g. libcef.dll
  missing) or before Chromium is up (7), the page process gives up before a real page loaded (8), 3 restarts used (5).
  The next starts keep Chrome 54 (`uc6...f<code>`) without trying ShUiHost. Timeouts are not remembered.
- Back to Modern: the Settings page shows the engine as Classic while the failure is remembered; picking Modern calls
  `GET /stonehearth/ui/shperf_hook_only/uiretry` (brand.h -> `RetryModern`), which deletes the file. Deleting the file
  by hand works too. Benchmarks (`SHPERF_NO_USER_SETTINGS=1`) neither read nor write it.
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

- `app.js` `_shperfUiStatus` (baked): the game's own tip box (`App.StonehearthTipPopup`, the black box the build tools
  use; user request), shown 4 s after the title menu / game UI is up, in the screen that is showing (title: shell
  view, game: game view, replacing the current tip like `showTip`), 20 s, once per status per session
  (sessionStorage), console line `shperf: interface warning (<code>): ...`. The text is put in after rendering, not
  through `i18n.t`. `App.shperfUiStatusText(code)` gives the same sentences to the Settings page (orange line in the
  Interface block).
- Windows version (`w0` / `w1`, answered always, also with ui_host off): before Windows 10 the Settings page shows
  Modern greyed out ("Modern needs Windows 10 or 11"), Classic selected, Interface rendering greyed; a saved Modern
  choice counts as Classic there. That case is not a fallback, so no warning box.
- Linux (Proton / Wine): untested. Proton reports Windows 10, so Modern is tried; if ShUiHost does not start within
  10 s the game uses Classic and the warning says so. Possible later: detect Wine (`ntdll!wine_get_version`), label
  the option "untested on Linux", add the Chromium switches Wine usually needs.
- Harness check (status file mocked through a scratch mod's override): `uc4r0g-0` banner; same code after a reload
  not repeated; `um0r2gs2` two lines; `um0r0g-0` nothing; Settings line for `uc1r0g-0`. Not yet checked in game
  (`-GpuFailAfter`, `-KillHostAt`, and `SHPERF_UIHOST` pointing at a missing exe produce the real codes).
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
  (shperf_settings.less), so it follows any kingdom or mod that overrides that file; the bar track is a translucent
  dark instead of brown. Harness with test mods carrying NA's and RC's texture overrides: header and window have the
  same image, size and position in all three; screenshots match.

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

## Title logo: "STONEHEARTH / EXPANDED" banner (user 2026-11-21)
The user found the game's unused `ui/shell/title/images/stonehearth_logo_beta.png` (the wordmark over a dark banner
plate reading "BETA") and asked for it with "EXPANDED" on the banner, the letters white to `#97ffdc`. `app.js`
`App._shperfBannerLogo` builds it at run time from the player's own file (canvas: "BETA" painted over with the plate's
colour per row, "EXPANDED" drawn in the game's Grobold with the same 38 px cap height, white -> #97ffdc and the 3 px
steel-blue drop of the original), so no Radiant art is in our package; `_shperfBrand` shows it instead of the stock
logo, only while our hook is loaded (as before). It is 64 px taller than the stock logo and the menu starts 26 px under
the stock one, so it moves up to 16 px from the top and, if needed, shrinks just enough to end 8 px above the menu
(the menu never moves). If it cannot be built, the older "EXPANDED" word under the stock logo is shown.
`tools\make_expanded_banner_logo.ps1` draws the same picture offline for previews. Harness (CEF 156, 2560x1440):
700x196 at top 16, 8 px above the menu, Grobold loaded. Not checked yet: Classic (Chrome 54) and in game.
