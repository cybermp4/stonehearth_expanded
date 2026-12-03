# UI host, engine side: how `stonehearthd.dll` drives `radiant::chromium::IBrowser`

Goal: replace the in-process CEF 3.2840 browser with an out-of-process CEF 156 host (`ShUiHost`, see `ui_host.md`)
that sits behind the engine's own `IBrowser` interface. We hook the browser factory and return our own object
(`RemoteBrowser`) with the same vtable. This doc lists everything the engine expects from that object.

Static analysis only (Ghidra export `decompiled_named\`, raw bytes of `C:\Dev\Stonehearth\x64\stonehearthd.dll`,
`dumpbin /disasm`). Builds on `cef_usage_map.md` §2–§4 (CEF side) and `ui_stuck_bug.md` (call protocol).

Tags: **[C]** = CONFIRMED (seen in decompile or bytes). **[H]** = HYPOTHESIS (inferred, or from MSVC/CEF knowledge).
Addresses are VAs at image base 0x180000000. All calls go through `/INCREMENTAL` `E9` thunks; "thunk X → Y" means
the thunk at X jumps to Y.

Common engine types used below:

| Type | Layout | Tag |
|---|---|---|
| `std::string` (MSVC 2015) | 0x20: SSO buffer/ptr +0x00, size +0x10, capacity +0x18 (heap if cap > 0xF) | [C] |
| `std::function<…>` (MSVC 2015) | 0x40: inline storage 0x38, `_Impl*` at +0x38 (`== &storage` when stored inline) | [C] |
| `_Func_base` vtable | +0x00 `_Copy(void* where)`, +0x08 `_Move(void* where)`, +0x10 `_Do_call(args…)`, +0x18 `_Target_type()`, +0x20 `_Delete_this(bool dealloc)`, +0x28 `_Get()` | [C] for +0x00/+0x10/+0x20 (seen in use), [H] for the rest |
| `_Do_call` arguments | every argument is passed **by pointer** (even `const T*` args: the callee does `mov r9,[r9]`) | [C] |
| `std::shared_ptr<T>` | 0x10: `T*` +0x00, control block +0x08. Control block: vptr, `uses` +0x08 (int), `weaks` +0x0C; vtable `_Destroy`, `_Delete_this`, scalar dtor, `_Get_deleter` | [C] |
| `csg::Point2` (`Point<int,2>`) | 8: `x` +0, `y` +4 | [C] |
| `csg::Rect2` (`Cube<int,2>`) | 0x14: `min.x, min.y, max.x, max.y, tag` (5 × int) | [C] |
| `csg::Region2` (`Region<int,2>`) | 0x30: +0x00 int (churn?), +0x04 int, **+0x08 `std::vector<Rect2>` (begin, end, cap)**, +0x20 8 bytes (?), +0x28 bool read-only | [C] vector/flag, [H] the rest |
| `JSONNode` (libjson) | 8: `internalJSONNode*` | [C] |

By-value class arguments (MSVC x64): the caller builds a temporary and passes **its address**; the **callee
destroys it** [C: `UpdateDisplay`, `SetCursorChangeCb`, `SetRequestHandler`, `RunFileDialog` all end with
`impl->_Delete_this(impl != &storage); impl = 0`, and no caller destroys the temp afterwards].

---

## 1. IBrowser vtable

- `radiant::chromium::IBrowser` is a pure interface: size 8 (vptr only), own vtable **0x181b8a580**, 11 slots.
  Slot 0 = `IBrowser` scalar deleting dtor 0x18028f9d0 (deletes 8 bytes). **Slots 1–10 are pure virtual**
  (thunk 0x18003af62 → `_purecall` 0x18012e8c8, which does the `lock cmpxchg` on the purecall handler) [C].
- `radiant::chromium::Browser` (0x220 bytes) has `IBrowser` at offset 0, so `IBrowser*` == `Browser*`. Its IBrowser
  vtable is **0x181b8a6d0** (COL 0x181dbd640 → `.?AVBrowser@chromium@radiant@@`), 11 slots, then zero padding [C].
- No code references the `IBrowser` type descriptor (0x1824147b0): **no `dynamic_cast`/`typeid` on IBrowser** [C,
  byte scan]. The engine only uses the vtable.

| Slot | Off | Browser impl | Name (ours) | Exact x64 signature (rcx = this) | What the engine impl does | Tag |
|---|---|---|---|---|---|---|
| 0 | +0x00 | 0x18028f6d0 | `~IBrowser` (scalar deleting) | `void* (IBrowser*, unsigned flags /*edx*/)`; flags&1 → free | Body 0x18028e420: `host->CloseBrowser(true)` (host vtbl +0x08), destroy members, free 0x220 | [C] |
| 1 | +0x08 | 0x180293c70 | `Navigate` | `void (const std::string& url /*rdx*/)` | Locks mutex +0xb0. No CEF browser yet → buffer url in +0x1e8 (logs "Navigate called without an existing browser!"). Else `frame->LoadURL(url)`, `host->NotifyScreenInfoChanged()`, `host->SendFocusEvent(true)` | [C] |
| 2 | +0x10 | 0x180293bc0 | `HasContentAt` | `bool (int x /*edx*/, int y /*r8d*/)` → `al` | `0<=x<fb_w && 0<=y<fb_h && fb[y*fb_w+x] > 0x00FFFFFF` (alpha ≠ 0). **No lock.** | [C] |
| 3 | +0x18 | 0x18029b500 | `UpdateDisplay` | `void (std::function<void(const csg::Point2&, const csg::Region2&, const uint32_t*)> paint /*rdx = &temp, callee destroys*/)` | If dirty flag +0x1b0: clear it, lock, if region +0x1b8 non-empty call `paint(fb_size, dirty, fb.data())`, clear region, unlock (§6) | [C] |
| 4 | +0x20 | 0x180296660 | `OnInput` | `bool (const radiant::Input& in /*rdx*/)` → `al` | If `in.type == 4` translate the raw Win32 message at `in+0xd0` (`FUN_180299200`). **Always returns true**; all callers ignore it | [C] |
| 5 | +0x28 | 0x18029b2b0 | `SetCursorChangeCb` | `void (std::function<void(HCURSOR)> cb /*by value*/)` | Copy into +0x100 (swap), destroy arg | [C] |
| 6 | +0x30 | 0x18029b370 | `SetRequestHandler` | `void (std::function<void(const IBrowser::Request&, std::shared_ptr<rpc::HttpDeferred>)> cb /*by value*/)` | Copy into +0x168, destroy arg | [C] |
| 7 | +0x38 | 0x180299ce0 | `OnScreenResize` | `void (const csg::Rect2& rect /*rdx*/)` | Lock. Store `rect.min` at +0x140. If size changed: set fb size +0x148, resize fb vector, log "browser frame buffer resized to"; if CEF browser: `WasResized()`, re-zoom, mark whole view dirty | [C] |
| 8 | +0x40 | 0x18029b290 | `SetZoomToFit` | `void (bool enable /*dl*/)` | Store +0x209; if enable && browser: zoom (0x18029bd40): `SetZoomLevel(log(min(w/1920, h/1080)) / log(1.2))` | [C] code, [H] name |
| 9 | +0x48 | 0x180291a10 | `Invalidate` | `void ()` | `host->Invalidate(PET_VIEW)` | [C] |
| 10 | +0x50 | 0x18029ae80 | `RunFileDialog` | `void (const std::string& title /*rdx*/, const std::string& default_path /*r8*/, std::vector<std::string> filters /*r9 = &temp*/, std::function<void(std::vector<std::string>)> done /*[rsp+0x28] = &temp*/)` | `host->RunFileDialog(FILE_DIALOG_OPEN, title, default_path, filters, 0, new RunFileDialogCallback(done))`; destroys `filters` and `done` | [C] |

Browser fields that matter for the semantics above [C, ctor 0x18028b610 / dtor 0x18028e420]: +0xa8 `CefRefPtr<CefBrowser>`,
+0xb0 `std::mutex` (`_Mtx_init_in_situ(…, 2)` = plain), +0x100 cursor fn, +0x140 rect origin, +0x148 fb size
(`Point2`), +0x150 `std::vector<uint32_t>` framebuffer, +0x168 request fn, +0x1a8 HWND, +0x1b0 dirty flag,
+0x1b8 dirty `Region2`, +0x1e8 buffered URL, +0x208 "first paint" flag, +0x209 zoom-to-fit flag.

---

## 2. Who calls each slot

All callers run on the **client thread** (the engine thread that runs "client run loop", HordeRenderer/OpenGL and
the Win32 message pump) unless noted [C: all call sites are in client code; the message pump `PeekMessageA` loop is
in the client main loop 0x180261b70].

The client object is `radiant::client::Client` (vtable set in its dtor 0x1801ea340). Relevant fields [C]:
+0x180 main `IBrowser*`, +0x188 job deque (`std::function<void()>`), +0x1b0 its mutex, +0x200
`unordered_map<IBrowser*, PaintFn>` (active browsers; list head +0x208), +0x240 `std::vector<IBrowser*>` (free pool),
+0x268 cursor currently set, +0x270 browser cursor, +0x3f8/+0x3fc last mouse x/y, +0x5fc UI screen,
+0x608/+0x628/+0x648 URLs `ui.homepage`/`ui.loading`/`ui.mod_sync`, +0x718 C++ routes, +0x758 Lua routes,
+0x7a0 renderer, +0xc450 client state.

| Slot | Call sites | Arguments passed | Tag |
|---|---|---|---|
| 0 dtor | 0x1801eae1d in `Client::~Client` 0x1801ea340 (main browser, flags 1); 0x180228054 in client init (deletes a previous main browser, flags 1) | – | [C] |
| 1 Navigate | 0x18022ec01 in `reload browser` 0x18022eb40; 0x18021d1a4 in `client_load_progress` 0x18021d080; 0x180219664 in `ReleaseBrowser` 0x180219610 (`"about:blank"`); 0x180896438 in `HordeUiBillboard` ctor 0x1808961e0 | `std::string` (UTF-8) | [C] |
| 2 HasContentAt | 0x180227a10 (mouse input, x/y = `Input+8`/`+0xc`); 0x1802246fe ("update cursor", x/y = client+0x3f8/+0x3fc) | window client pixels | [C] |
| 3 UpdateDisplay | 0x180262455 in client main loop 0x180261b70: once per frame, for **every** browser in client+0x200, with a copy of that browser's paint fn | copy of the per-browser paint fn | [C] |
| 4 OnInput | 0x1802279fc (type 1 mouse), 0x1802277c4 (type 2 key), 0x180227a6a (type 4 raw) | `const radiant::Input&` | [C] |
| 5 SetCursorChangeCb | 0x180228099 in client init 0x180227dc0 (main browser only) | lambda `155836e7…` | [C] |
| 6 SetRequestHandler | 0x180215f9a in `AllocateBrowser` 0x180215d70, right after the factory | lambda `f5f839c8…` (captures `Client*`) | [C] |
| 7 OnScreenResize | Browser ctor (internal); 0x180215fd1 (`AllocateBrowser`, reused pool browser); resize lambda `5ae93721…` 0x180247690 (main browser, `csg::Cube<int,2>` from the renderer); 0x180896348 (billboard) | `Rect2{0,0,w,h}` | [C] |
| 8 SetZoomToFit | 0x180228062 in client init (main browser, `true`) | `true` | [C] |
| 9 Invalidate | 0x18089649a in `HordeUiBillboard` ctor only (never on the main browser in any found site) | – | [C] sites, [H] exhaustive |
| 10 RunFileDialog | 0x180205c8e in the `radiant:client:run_file_dialog` handler 0x180205900 (main browser). **No shipped UI uses it** (0 hits in stonehearth/radiant smods and ACE) | args[0] title, args[1] default path, args[2] filter array | [C] |

Input path: Radiant patched GLFW's window proc (0x18121cf50): if the window is the active window and window+0x318
is set, it calls a raw hook for WM_MOUSEMOVE, WM_L/R/MBUTTONDOWN/UP, WM_MOUSEWHEEL, WM_XBUTTONDOWN/UP,
WM_KEYDOWN/KEYUP/CHAR, WM_SYSKEYDOWN/SYSKEYUP/SYSCHAR and WM_IME_CHAR (masks 0x1db7 / 0x77 / 0x286) [C]. The hook
(0x1808787c0 → 0x180885a10) builds `radiant::Input{type=4, msg, wParam, lParam}` and dispatches it to the input
listeners (0x18088dae0) **before** GLFW's own handling, which then produces type 1/2 events for the same message [C].
`Client` dispatch 0x180227360 drops all input while client state +0xc450 == 2 (loading) [C].
WM_MOUSELEAVE, WM_CAPTURECHANGED and WM_CANCELMODE are **not forwarded**, so those branches of `FUN_180299200`
are dead in practice [C].

---

## 3. Factory and construction

- **Factory** `FUN_180290550` (thunk 0x180077d18), **one call site: 0x180215f16** [C]:
  `IBrowser* CreateBrowser(HWND hwnd /*rcx*/, const std::string& unused /*rdx*/, const csg::Point2& size /*r8*/, int debug_port /*r9d*/)`.
  Does `new(0x220)` and `Browser::Browser(this, hwnd, str, size, debug_port, 1 /*construct virtual base*/)` 0x18028b610.
  Never returns null in practice (null only if `operator new` returns null) [C].
  - The string is always `""` (0x181b52d26) and **the ctor never reads it** (r8 not saved in the prologue) [C].
  - `hwnd` = `renderer->vfunc+0x08()` = the game window (same call feeds `SetClassLongPtrA` in "update cursor") [C].
  - `debug_port` = config `browser.debug_port`, default **1338** (0x53a) [C].
  - The ctor calls `CefExecuteProcess`/`CefInitialize` **every time** (no static guard), so a second Browser would
    re-initialize CEF [C]; second browsers only come from `HordeUiBillboard`, which ACE uses only in commented-out
    code [C], so in practice there is exactly one browser [H].
- **`AllocateBrowser`** `FUN_180215d70` (Ghidra mislabels it as a `_Func_impl` ctor):
  `IBrowser* Client::AllocateBrowser(csg::Point2 size /*by value, rdx*/, std::function<PaintFn> paint /*by value*/)` [C].
  1. Pool empty (client+0x240 == +0x248): read `browser.debug_port`, call the factory, then
     `SetRequestHandler(lambda f5f839c8{Client*})` [C].
  2. Pool not empty: pop the last browser, `OnScreenResize(Rect2{0,0,size})` [C].
  3. Insert `browser → copy of paint` into client+0x200; destroy `paint`; return the browser [C].
  Callers: client init 0x180227dc0 (main UI, at 0x180228034) and `HordeUiBillboard` ctor (at 0x180896312) [C].
- **Main UI setup** in client init 0x180227dc0 (order as in code) [C]:
  1. `size = *renderer->vfunc+0x38(&tmp)` (screen size) [C call, H meaning].
  2. `b = AllocateBrowser(size, lambda ad18b07b{Client*})`; store raw pointer at **client+0x180**
     (deletes the old one with `vfunc0(1)` if any). It is a plain owning raw pointer, not a smart pointer [C].
  3. `b->SetZoomToFit(true)`; `b->SetCursorChangeCb(lambda 155836e7{Client*})` [C].
  4. Register C++ routes with `AddRoute(name, fn)` 0x180238ca0 into client+0x718: `"call"`, `"screenshot"`,
     `"steam_avatar"`, `"saved_objects"`, `"building_templates"` [C] (handlers in §9).
- **Callback signatures** (from the `_Func_impl` RTTI names) [C]:

| Callback | `std::function` signature | Engine lambda and what `_Do_call` does |
|---|---|---|
| Paint (per browser) | `void(const csg::Point<int,2>&, const csg::Region<int,2>&, const unsigned int*)` | main UI `ad18b07b` 0x180247e10: `renderer(+0x7a0)->vfunc+0x20(size, region, *pixels)` → `ui_buffer` 0x180898420 on `renderer+0x168`; billboard `b1555f94` 0x180896cc0: `ui_buffer(billboard+0x50, …)` |
| Cursor | `void(HICON__*)` (= `HCURSOR`) | `155836e7` 0x180246dd0: `DestroyCursor(client+0x270)`; `client+0x270 = CopyIcon(h)` (or 0) |
| Request | `void(const IBrowser::Request&, std::shared_ptr<rpc::HttpDeferred>)` | `f5f839c8` 0x1802487e0: moves the shared_ptr out, calls the route dispatcher 0x18020de90 → 0x180211890 (§9) |
| File dialog result | `void(std::vector<std::string>)` | `7424d81d` 0x180247950: resolves the rpc call (0x1801fde30, "no path selected" on empty) |

---

## 4. `IBrowser::Request` (what the request callback receives)

Built on the stack in `Browser::GetResourceHandler` 0x180292eb0 (CEF IO thread in the old design), size **0x50** [C]:

| Off | Type | Content | How it is filled | Tag |
|---|---|---|---|---|
| +0x00 | `std::string` | **path**, URL-decoded (e.g. `/r/call/`, `/stonehearth/ui/root/index.html`) | `request->GetURL()` → `CefParseURL` → `parts.path` → UTF-8 → URL-decode 0x18029c220 | [C] |
| +0x20 | `JSONNode` | **query** as a JSON object (`a=b&c=d` → `{"a":"b","c":"d"}`) | `parts.query` → 0x1802926f0 (splits on `&` and `=`) | [C] split, [H] value decoding |
| +0x28 | `std::string` | **POST body** (raw bytes) | 0x180292280: only if `GetPostData()` has exactly 1 element; else empty | [C] |
| +0x48 | `IBrowser*` | the browser that issued the request | `this - 0x88` (the Browser) | [C] |

- No method, no headers, no host/scheme. The host is never checked: every URL of the page is routed here [C].
- The dispatcher copies the Request (copy ctor 0x1801e2bb0 copies all four fields) before queueing, so the object only
  has to live for the duration of the call [C].
- To build one ourselves [C addresses]: path = our std::string; query: `FUN_1802926f0(JSONNode* out, const std::string& query)`
  (creates the node with `FUN_18153c900(5)`, JSON_NODE); release with `FUN_1801b3030` (JSONNode dtor);
  body = std::string; +0x48 = our `RemoteBrowser*`.

---

## 5. `rpc::HttpDeferred`, `HttpResponse`, `HttpError`, `chromium::Response`

### 5.1 Layouts [C unless noted]

| Object | Layout |
|---|---|
| `rpc::HttpResponse` (0x88) | +0x00 int status, +0x08 `std::string` content (body), +0x28 `std::string` mime, +0x48 `unordered_map<string,string>` headers (0x40; list head ptr at +0x50; node: next +0, prev +8, key +0x10, value +0x30). Ctor `0x1801e2750(out, int status, const string& content, const string& mime)` |
| `rpc::HttpError` (0x28) | +0x00 int code, +0x08 `std::string` message |
| `core::Deferred<HttpResponse,HttpError>` (0x148) | +0x00 vptr, +0x08 `std::string` name, +0x28 int id (global counter), +0x30 always-cbs, +0x48 done-cbs, +0x60 progress-cbs, +0x78 fail-cbs (each `std::vector<std::function>`, 0x40 per entry), +0x90 `HttpResponse` result (init 500 "uninitialized response"), +0x118 `HttpError` (init 500 "uninitialized error"), +0x140 uint **state** (0 waiting, 1 progress seen [H], 2 resolved, 3 rejected) |
| `rpc::HttpDeferred` (0x188) | Deferred + **+0x148 `unordered_map`** (0x40, init 0x1801e0f70; purpose unknown [H]). Vtable **0x181b8a6a0**: [0] `Done(fn)` 0x180290a30, [1] `Progress(fn)` 0x18029a4e0, [2] `Fail(fn)` 0x180291220, [3] `Always(fn)` 0x18028faf0. **No virtual dtor**; dtor body 0x18028e6c0 |
| `chromium::Response` (0x90, `CefResourceHandler`) | +0x18 `CefRefPtr<CefRequest>`, +0x20 `CefRefPtr<CefCallback>`, +0x28 `std::map<CefString,CefString>` headers, +0x38 `std::string` body, +0x58 uint read offset, +0x5c int status (0 = not ready), +0x60 `std::string` mime (default `"text/html"`), +0x88 `CefBase` virtual base |

### 5.2 How GetResourceHandler wires them (0x180292eb0) [C]

1. If the request fn (+0x168) is empty → return NULL (CEF default handling).
2. `resp = new Response(request)` (0x90, ctor 0x18029e850), AddRef.
3. `d = operator new(0x188)` (0x18012960c); `Deferred ctor 0x18028b2b0(d, const std::string& name = full URL)`;
   `*(void**)d = 0x181b8a6a0`; `0x1801e0f70(d + 0x148)`.
4. `shared_ptr<HttpDeferred>` with control block `_Ref_count_del<HttpDeferred, lambda ca5af227>` (0x20 bytes:
   vptr, uses 1, weaks 1, +0x10 `Response*`, +0x18 `HttpDeferred*`). Its `_Destroy` 0x18029c860 runs the dtor body
   0x18028e6c0, frees 0x188 (sized delete 0x180129660), then `Response->Release()`. So **the deferred keeps the
   Response alive, not the other way round**.
5. `d->Done(fn{resp})` (lambda 760a5a2b → 0x18028f0e0: copy each header with `Response::AddHeader` 0x18029ed00, then
   `Response::SetResult(status, content, mime)` 0x18029f1a0).
6. `d->Fail(fn{resp})` (lambda 31b4ef41 → 0x18028eff0: `SetResult(code, message, "text/plain")`).
7. Call the request fn with `(request, shared_ptr copy)`; return `resp`.

`Done/Fail` take the `std::function` **by value** (callee destroys) [C]. `Done`: state 2 → call fn now with `&result`;
state < 2 → push to the done list; state 3 → drop [C]. `Fail` is the mirror with `&error` (+0x118) [C].
Resolve: `0x1802322f0(HttpDeferred*, const HttpResponse&)`; Reject: `0x18022d460(HttpDeferred*, const HttpError&)`.
Both only act in state < 2, store the value, fire the callbacks on the **calling thread** [C].

### 5.3 Response (CEF side, for reference) [C]

- `SetResult` 0x18029f1a0: asserts `_status == 0` (response.cpp:99), stores status/mime/body, and if a `CefCallback`
  is stored calls `callback->Continue()` (from the resolving thread).
- `ProcessRequest` 0x18029ef30: store the callback; if status ≠ 0 already, `Continue()` at once; return true.
- `GetResponseHeaders` 0x18029eda0: `SetMimeType` only if mime non-empty, `SetHeaderMap` only if headers non-empty,
  `SetStatus(status)`, `response_length = body.size()`. No status text, no redirect.
- `ReadResponse` 0x18029f030: synchronous copy from body at the read offset; false when exhausted. `Cancel`: no-op.

### 5.4 What RemoteBrowser must do per request

Build an HttpDeferred exactly like step 3, but with **our own control block** (a `_Ref_count_base`-compatible
object: vptr {Destroy, DeleteThis, ScalarDtor, GetDeleter}, uses=1, weaks=1). In `Destroy`: read state +0x140 (if < 2
the request was dropped unresolved → tell the host to fail it), then call 0x18028e6c0 and sized-delete 0x188 via the
engine (0x180129660). Attach Done/Fail through vtable slots 0/2 with an engine-layout `std::function` whose `_Impl`
lives inline in the 0x38 storage (our vtable, `_Copy`/`_Move` placement-copy into `where`, `_Delete_this(false)` no-op);
the engine will copy/move/destroy it with our vtable. Then call the request fn with a 0x10-byte shared_ptr temp
(the engine moves it out, so our temp ends empty; keep our own extra reference only if needed) [C mechanics, H design].

Threads on which Done/Fail fire [C]:
- **Static files**: synchronously **inside** the request-fn call (the dispatcher resolves before returning), i.e. on
  the thread that called it (CEF IO thread before; our IPC thread now). res_manager file reads run on that thread.
- **Routes** (`/r/<name>/…`): the dispatcher only queues a job (client+0x188, mutex client+0x1b0); the handler runs
  on the client thread in `process job queue` 0x18022b690 and resolves there or later (server replies) [C queue, H
  later resolution thread = client thread].
- `reload browser` 0x18022eb40 clears the job queue before navigating: queued requests are destroyed unresolved [C].

---

## 6. Paint path

- Old flow [C]: CEF UI thread `OnPaint` 0x180297c80 locks the Browser mutex, ignores PET_POPUP sizes, copies each
  dirty rect row-wise into the fb vector, `Region2::Add` 0x1802f6470 per rect, sets dirty flag +0x1b0. Client thread
  `UpdateDisplay` (once per frame) hands `(fb_size, dirty_region, fb.data())` to the paint fn **under that mutex**,
  then clears the region (0x180306740).
- Paint fn → `ui_buffer` 0x180898420 `(UiBuffer*, const Point2* size, const Region2* dirty, const uint32_t* pixels)` [C]:
  - asserts `size.x && size.y` (ui_buffer.cpp:0x35);
  - `GetBounds(dirty)` 0x180312650 must lie inside `[0,size]`, else logs an error;
  - on a size change: "resizing ui buffer to …" (re-creates PBO/texture, 0x180898050);
  - maps the PBO (`h3dMapResStream`) and for **each rect** in `dirty.vector` copies `rows = max.y-min.y` rows of
    `(max.x-min.x)*4` bytes from `pixels + (min.y*size.x + min.x)*4` (same offset in the PBO); unmaps;
  - "copy ui pbo to ui texture": copies the band of rows covering the region bounds into the texture.
  - Pixel format: **4 bytes/pixel, stride = size.x*4, top-down, copied verbatim** [C]; CEF's BGRA with premultiplied
    alpha [H]. Alpha must be kept: `HasContentAt` and the overlay blend depend on it.
- The region is only **read** (const&): `ui_buffer` reads `vector` begin/end at +0x08/+0x10 and calls `GetBounds`,
  which also only reads the vector [C]. So RemoteBrowser can pass a `Region2` that it owns (0x30 bytes, vector pointing
  at our own `Rect2` array, other fields 0), or build one with the engine helpers: ctor 0x1802ebcd0, Add 0x1802f6470,
  Clear 0x180306740, IsEmpty 0x180318780, `Rect2` from points 0x18034f1e0 [C addresses, H "own memory is safe"].
- Mutex: `std::mutex` (plain), `_Mtx_lock` 0x181344824 / `_Mtx_unlock` [C]. It only guards Browser state; RemoteBrowser
  can use its own lock.
- Do not call the paint fn with an empty region or a zero size (the engine never does) [C engine behaviour].

---

## 7. Input, cursor, hit test, focus

- **`radiant::Input`** (≥ 0xe8 bytes; key events write a byte at +0xe8, so likely 0xf0) [C fields below]:
  `+0x00 int type` (1 mouse, 2 keyboard, 4 raw Win32; 3 unused by the client dispatcher), mouse `+0x08 int x`,
  `+0x0c int y` (window client pixels); raw: `+0xd0 UINT msg`, `+0xd8 WPARAM`, `+0xe0 LPARAM`.
  Keyboard (type 2) has key/down/modifier bytes around +0x54..+0x60 [C stores, H meaning]. Only type 4 is used by
  the engine browser.
- **Translator** `FUN_180299200(Browser*, &in.msg)` [C, matches `cef_usage_map.md` §3.3]: MOUSEMOVE (arms
  `TrackMouseEvent`), L/R/MBUTTONDOWN (`SetCapture`+`SetFocus` on the game HWND, own click counting with
  `GetDoubleClickTime`/`SM_CXDOUBLECLK`), BUTTONUP (`ReleaseCapture`), MOUSEWHEEL (screen → client via
  `WindowFromPoint`/`ScreenToClient`, Shift = horizontal), KEYDOWN/KEYUP/CHAR/SYSKEY* (autorepeat and Win-key
  filtered), CANCELMODE/CAPTURECHANGED (capture lost), MOUSELEAVE (dead, see §2). Mouse coordinates are taken
  **straight from lParam**; the rect origin (+0x140) is ignored. Returns nothing; `OnInput` returns true.
- **Hit test**: mouse input `FUN_1802279d0`: store x/y at client+0x3f8; `OnInput(in)`; if `!HasContentAt(x,y)` pass
  the event to the game (0x1802128d0). Keyboard and raw events always go to the browser **and** the game [C].
  "update cursor" 0x1802246d0 (every frame): `HasContentAt(last x,y)` ? browser cursor (client+0x270) : game cursor;
  `SetClassLongPtrA(GCLP_HCURSOR)` + `SetCursor` on change [C].
- **Cursor callback**: the old `OnCursorChange` 0x180296450 calls the fn with `&HCURSOR` only (CEF `type` and custom
  cursor info are dropped), on the CEF UI thread [C]. The engine lambda `CopyIcon`s it, so the handle must be valid in
  the **game process**: RemoteBrowser should map the host's cursor type to `LoadCursor(NULL, IDC_*)` locally and call
  the fn from the client thread (e.g. inside `UpdateDisplay`) [H design].
- **Focus**: no IBrowser focus API. `Navigate` sends `SendFocusEvent(true)` after every `LoadURL`; mouse-down calls
  Win32 `SetFocus(hwnd)`. CEF never gets a focus-lost event [C].

---

## 8. File dialog

`RunFileDialog` (slot 10) → `host->RunFileDialog(0 /*OPEN*/, title, default_path, filters, 0, cb)`, where `cb` is a
`RunFileDialogCallback` (0x68 bytes, ctor 0x18028d580, `std::function` at +0x18). `OnFileDialogDismissed`
0x180296550 (CEF UI thread) converts `file_paths` to `std::vector<std::string>` and invokes the fn by value
(empty vector on cancel) [C]. Only caller: `radiant:client:run_file_dialog` (0x180205900); **unused by the shipped UI and
ACE** [C]. RemoteBrowser can call `done(empty)` (or show `GetOpenFileName` itself); it must still destroy `filters`
and `done` (callee-destroy) [H design].

---

## 9. Static UI files and HTTP routes

Dispatcher `FUN_180211890(Client*, const Request&, shared_ptr<HttpDeferred>&)` (via 0x18020de90) [C]:

1. Match `request.path` against regex **`/r/([^/]*)/.*`** (0x181b7ff88).
2. Match → look up group 1 in client+0x718 (C++ routes) then client+0x758 (routes added from Lua, registrar
   0x180239510 called by binding 0x180ccf9c0). Found → copy `{Request, deferred, handler}` into a job, push to the
   client job queue (+0x188, mutex +0x1b0), return [C].
3. No match, or unknown route name → **file server** `FUN_1811077d0(client+0x398, path, &status, &content, &mime)`,
   then `Resolve(HttpResponse(status, content, mime))` or on false `Reject(HttpError{status, content})` [C].

| Route | Handler (lambda `_Do_call`) | Notes | Tag |
|---|---|---|---|
| `/r/call/?fn=…` | `5a7f6bb6` → rpc dispatch ("failed to dispatch") | `radiant.call`/trace long polls (`ui_stuck_bug.md`) | [C] name, [H] details |
| `/r/screenshot/…` | `fa365a1e` | | [C] |
| `/r/steam_avatar/<id>` | `f8829808` | `image/png` | [C] |
| `/r/saved_objects/…` | `c7def287` | | [C] |
| `/r/building_templates/…` | `0099cc73` | | [C] |
| `/r/<lua route>/…` | Lua callback | | [C] map, [H] name |

**File server** `FUN_1811077d0` [C]: res_manager (`FUN_1807189d0`). Path ends in `.json` → JSON lookup with mod
overrides/mixins (0x180723c80) serialized to text; otherwise logs "reading resource file " and reads the stream
(0x1807254e0). Status 200, mime from the extension table below. Any exception → **status 404, content = `what()`,
returns false** (catch funclet at 0x181aaf8eb, "error code 404: " log) → Reject → Response 404 `text/plain`. Query
strings are ignored for files. The URL host is irrelevant (`http://radiant/<mod>/<path>` → path `/<mod>/<path>`).

Mime table 0x181cb8de0 (12 pairs, lookup by text after the last `.`, `FUN_181106d40`) [C]:

| Ext | Mime | Ext | Mime |
|---|---|---|---|
| htm, html | text/html | txt | text/plain |
| css, less | text/css | jpg | image/jpeg |
| js | application/x-javascript | png | image/png |
| json | application/json | gif | image/gif |
| woff | application/font-woff | cur | image/vnd.microsoft.icon |

Anything else: mime stays empty, logs "unrecognized mime type for uri: " (level 3); Response then sends no
Content-Type [C].

**Where the engine navigates** [C]:

| URL | Source | Caller |
|---|---|---|
| `ui.homepage` (client+0x608; default `"about:"`, manifest sets `http://radiant/stonehearth/ui/root/index.html`) | config read in 0x1801efba0 | `reload browser` 0x18022eb40 when UI screen ∉ {2,3} |
| `ui.loading` (+0x628; default `http://radiant/stonehearth/ui/root/loading.html`, ptr 0x1823f2fb0) | same | screen 2 |
| `ui.mod_sync` (+0x648; default `…/mod_sync.html`, ptr 0x1823f2fb8) | same | screen 3 |
| main mod manifest `ui.empty` (`…/empty.html`) | lambda `817b6b1e` → 0x1801ff600 | `client_load_progress` 0x18021d080 (load a save) |
| `about:blank` | – | `ReleaseBrowser` 0x180219610 |
| billboard URL | caller arg | `HordeUiBillboard` ctor |

`reload browser` is called from: `SetUIScreen(screen, reload)` 0x180238d90 (fires `radiant:client:ui_screen_changed`),
manifest-loaded lambda 0x180224280, hotload 0x18020d9e0, post-abort restart 0x180219770, two rpc lambdas
(0x1802472f0, 0x1802477c0) and one `void()` lambda (0x180247760). After navigating it fires
`radiant:client:ui_reloaded` [C]. The manifest values come from `stonehearth.smod` `manifest.json` "ui" [C].

---

## 10. Shutdown and other IBrowser use

- **Main browser**: deleted (`vfunc0(1)`) in `Client::~Client` 0x1801ea340, after the job queue is cleared [C].
  Thread: the client thread at client teardown [H]. `CefShutdown` is never called (`cef_usage_map.md`) [C].
- **Pool browsers** (billboards): `ReleaseBrowser` 0x180219610 = `Navigate("about:blank")`, erase from client+0x200,
  push to the pool (+0x240), erase the browser key from a map in client+0x398 (0x181108e40). Pooled browsers are **never
  deleted**, even in the client dtor (the vector of raw pointers is just freed) [C].
- **"Load error: -3"**: `OnLoadError` 0x180296b00 only logs (−3 = ERR_ABORTED, e.g. a new Navigate during a load) [C].
- **"return_to_main_menu"**: an argument of `radiant:server:restart {saveid, return_to_main_menu, apply_saved_mods}`
  sent by `client_load_progress`; the browser part of that flow is `Navigate(ui.empty)` then `SetUIScreen(2, true)` →
  `Navigate(ui.loading)` [C].
- `OnLoadEnd` 0x1802966d0 re-applies zoom-to-fit; `OnAfterCreated` 0x180294c30 stores the CefBrowser and replays the
  buffered URL [C]. RemoteBrowser should re-send the zoom after each page load [H].
- Nothing in the engine touches Browser fields through the IBrowser pointer (only vtable calls in all found sites) [C
  sites, H exhaustive].

---

## 11. Summary for implementers

```cpp
// MSVC x64, single inheritance, vtable order = slot order. All methods called on the client thread.
namespace radiant { namespace chromium {
struct EngineFn { uint8_t storage[0x38]; struct FnImpl* impl; };            // std::function, 0x40
struct EngineString { union { char buf[16]; char* ptr; }; size_t size, cap; };  // std::string, 0x20
struct Request { EngineString path; void* query /*JSONNode*/; EngineString body; IBrowser* browser; }; // 0x50
class IBrowser {
public:
  virtual void* scalar_dtor(unsigned flags);                       // +0x00  delete this if flags & 1
  virtual void  Navigate(const EngineString& url);                 // +0x08
  virtual bool  HasContentAt(int x, int y);                        // +0x10  alpha != 0 at (x,y)
  virtual void  UpdateDisplay(EngineFn* paint);                    // +0x18  by value: callee destroys
  virtual bool  OnInput(const void* input);                        // +0x20  type @+0, raw msg @+0xd0/+0xd8/+0xe0; return true
  virtual void  SetCursorChangeCb(EngineFn* cb);                   // +0x28  void(HCURSOR); callee destroys
  virtual void  SetRequestHandler(EngineFn* cb);                   // +0x30  void(const Request&, shared_ptr<HttpDeferred>)
  virtual void  OnScreenResize(const int32_t* rect5);              // +0x38  {min.x,min.y,max.x,max.y,tag}
  virtual void  SetZoomToFit(bool enable);                         // +0x40  zoom = log(min(w/1920,h/1080))/log(1.2)
  virtual void  Invalidate();                                      // +0x48
  virtual void  RunFileDialog(const EngineString& title, const EngineString& default_path,
                              void* filters /*vector<string>, callee destroys*/, EngineFn* done); // +0x50
};
}}
// Factory to hook: 0x180290550 (or its ILT thunk 0x180077d18; sole caller 0x180215f16):
//   IBrowser* Create(HWND hwnd, const EngineString& unused, const int32_t size[2], int debug_port);
```

Passing `EngineFn*` for a by-value `std::function` is ABI-identical (the caller passes the temp's address). Because
the engine's caller never destroys the temp, RemoteBrowser **must** finish every by-value function argument with
`if (fn->impl) { fn->impl->vtbl->Delete_this(fn->impl, fn->impl != (void*)fn->storage); fn->impl = nullptr; }`,
and destroy `filters` with engine helpers (0x1801c5b00 destroy range + 0x18025b020 deallocate), never with our CRT
[C engine pattern, H our design].

Engine objects RemoteBrowser interacts with:

| Object | How | Thread |
|---|---|---|
| Paint fn | `_Do_call(impl, &Point2 size, &Region2 dirty, &const uint32_t* pixels)` from `UpdateDisplay` | client |
| Cursor fn | `_Do_call(impl, &HCURSOR)` (local, process-valid cursor) | client (recommended) |
| Request fn | `_Do_call(impl, &Request, &shared_ptr temp)`; may be called from our IPC thread | IPC (files resolve inline) |
| HttpDeferred | build per §5.4; Done/Fail via vtbl 0x181b8a6a0 slots 0/2; read `HttpResponse`/`HttpError` | resolving thread |
| Engine heap | `operator new` 0x18012960c, `operator delete` 0x180129658, sized delete 0x180129660 | any |

Behaviour to keep: one browser for the whole session; `Navigate` before the host is ready must be buffered;
`HasContentAt` must be cheap and lock-free-ish (called per mouse event and per frame); only PET_VIEW pixels at the
view size; dirty rects within bounds; never call the paint fn with an empty region or a zero size; fail requests
whose deferred dies unresolved; requests for every URL (including `about:` loads only if the host asks).

Open questions:
1. `Region2` fields +0x00/+0x04/+0x20: can a hand-built region with those zeroed cause trouble anywhere else (only
   `ui_buffer`/`GetBounds` were checked) [H].
2. Exact `radiant::Input` size and keyboard field meanings (only type 4 matters if we translate raw messages).
3. Whether modern MSVC's `std::function`/`shared_ptr` can be used directly instead of hand-written ABI structs
   (layouts match on paper [H]); the plan above avoids relying on it.
4. Which thread runs `Client::~Client`, and whether the host process must outlive it (CEF 156 shutdown order).
5. `HttpDeferred +0x148` map: never read on the browser path; confirm it needs no setup beyond 0x1801e0f70.
6. Resolve thread for `/r/call` server replies (expected: client thread) — matters only for our IPC locking.
7. Premultiplied alpha and the exact GL texture format in `ui_buffer` (CEF 156 OSR also gives premultiplied BGRA [H]).
