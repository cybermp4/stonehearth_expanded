# UI engine upgrade: Chrome 54 (CEF 3.2840) → CEF 156 (Chromium 156) — plan (2026-11-16)

**Decision (user):** modern CEF, Windows 10/11 for the new path (CEF 130 asked → newest stable taken: **CEF 156.0.30+g6028375, Chromium 156.0.8078.96**). Old CEF stays as automatic fallback. Slint considered and rejected for now (would require rewriting every vanilla/ACE/mod UI; maybe later for single hot elements only).
SDK: `third_party\cef_156\sdk\cef_binary_156.0.30+g6028375+chromium-156.0.8078.96_windows64_minimal\` (sha1 verified). Note: confirm Chromium 156 still supports Windows 10.

## Two possible architectures

### A. In-process libcef "ABI shim" (what cef_usage_map.md §6 specifies)
Replace `x64\libcef.dll` with a DLL exporting all 112 CEF-2840 C functions + the 2840 api hash, translating every struct both ways to the CEF 156 C API.
- Surface: 112 exports (~25 real), ~20 struct types in both directions, 16 known API breaks (§6.2: `cef_base` grew → every offset shifts; resource handler redesigned; OSR settings; window_info; host vtable; callbacks with new params …).
- Hard problem: **two different `libcef.dll`s in one process** (the shim must be named libcef.dll for the engine's static import; the real CEF 156 must then be renamed or live in a sub-folder; Chromium code that looks itself up by module name may break). Plus CEF 156 runs its whole browser process inside the game process.

### B. Out-of-process UI host behind the engine's OWN browser interface  ← recommended
The engine already wraps CEF in its own small interface (`radiant::chromium::Browser` implementing `IBrowser`, one object, factory at 0x180290550): Navigate / HasContentAt / UpdateDisplay / OnInput / Resize / Invalidate / OpenFileDialog, a request callback `std::function<void(const IBrowser::Request&, shared_ptr<rpc::HttpDeferred>)>`, and a paint path into `ui_buffer` (PBO → texture, 0x180898420).
- **Hook the factory** to return our `RemoteBrowser` (same IBrowser vtable) — the old CEF is then never initialized (still mapped, unused).
- **`ShUiHost.exe`**: a normal, standalone CEF 156 application (its own folder, its own libcef.dll — no name clashes, no ABI emulation, official C++ wrapper): one windowless browser, `http://radiant/...` served by a scheme handler that forwards each request over IPC to the game.
- **IPC** (named pipe + shared memory): game → host: navigate, input events, resize, focus, file-dialog result; host → game: paint frames (BGRA + dirty rects in shared memory), cursor, resource requests; game → host: responses (status, mime, headers, body) when the engine resolves the `HttpDeferred` (async, like today's `Continue()`).
- Pros: surface = the engine's ~10-method interface instead of 112 C functions; uses CEF exactly as documented; **UI crashes/out-of-memory no longer take the game down** (host can be restarted, game shows "UI restarting"); all Chromium memory leaves the game process; easy fallback (factory hook off → old path).
- Costs: paint frames cross a process boundary (CPU copy of dirty rects, ~8 MB worst case per full 1080p frame — fine at UI rates; GPU shared texture later), one extra hop per UI request (named pipe, sub-millisecond).

## Phased plan (B)
0. **RE the engine side** (static, no game needed): `IBrowser` vtable + the 7 methods' signatures; `IBrowser::Request` layout (url/path/query/post body); `rpc::HttpDeferred` resolve/reject + `Response` fill (mime, status, body, headers); `ui_buffer` paint path and its mutex; input translation (0x180299200) and what `OnInput` receives; cursor & `HasContentAt` (alpha hit-test); where the factory is called (0x180215f16) and what it's given (HWND, size, URL, request callback).
1. **Host prototype** (no game): ShUiHost.exe + a small test harness serving files from `stonehearth.smod` → the real UI boots in Chromium 156 standalone (no game data), screenshots/FPS, DevTools works.
2. **Game integration**: factory hook → RemoteBrowser; requests round-trip to the engine; paint into ui_buffer; main menu visible and clickable.
3. Input/cursor/focus/resize/file dialog; long-poll (`radiant:get_events`) and traces under load; multiplayer host + client.
4. Performance: dirty-rect-only transfer, GPU raster in the host, frame pacing; A/B vs Chrome 54 at 105 hearthlings (UI frame time, renderer memory, server/client CPU).
5. Compatibility sweep: vanilla + ACE + the user's mod list; fix CSS/JS breaks (Ember 1.8 / jQuery 2.1 on Chromium 156); crash-restart of the host; packaging + fallback switch.
