// ---- UI host bridge (ui_host=1, roadmap section 6, docs\ui_host.md / ui_host_engine_side.md) --------------------
// The engine's browser runs out of process in ShUiHost.exe (CEF 156 / Chromium 156) instead of the in-process
// CEF 3.2840 (Chrome 54). The one call of the browser factory (Client::AllocateBrowser, call site 0x180215f16)
// is redirected: we return a RemoteBrowser with radiant::chromium::IBrowser's 11-slot vtable, which forwards to
// ShUiHost through UiHostLink (pipe + shared-memory frames). Old CEF is then never initialised.
// Automatic fallback to the original factory (Chrome 54): Windows < 10, ShUiHost.exe missing, an earlier session's
// failure remembered (ui_host_failed.txt, see RememberFailure), or the host does not get Chromium up with its first page
// loaded in time (RemoteBrowser::Create waits for that before the game commits to it).
// Host exe: env SHEXP_UIHOST, else <folder of stonehearth_expanded.dll>\uihost\ShUiHost.exe.
// Included by stonehearth_expanded.cpp (needs logf, patch_call, g_engBase).
#pragma once
#include <map>
#include <memory>
#include <new>
#include <typeinfo>

#include "../uihost/ui_gpu_receiver.h"
#include "../uihost/vram.h"
#include "../uihost/ui_host_link.h"

#pragma comment(lib, "user32.lib")  // cursor, capture, focus (build.cmd links advapi32 only)
#pragma comment(lib, "gdi32.lib")   // custom cursor images (CreateDIBSection / CreateBitmap)

namespace uiremote {

// Engine addresses (RVA from the image base; see docs\ui_host_engine_side.md)
constexpr uintptr_t kFactorySite = 0x215f16;      // call rel32 in Client::AllocateBrowser 0x180215d70
constexpr uintptr_t kFactoryThunk = 0x77d18;      // ILT thunk -> factory 0x180290550
constexpr uintptr_t kOpNew = 0x12960c;            // engine operator new
constexpr uintptr_t kOpDeleteSized = 0x129660;    // engine sized operator delete
constexpr uintptr_t kDeferredCtor = 0x28b2b0;     // core::Deferred<HttpResponse,HttpError>(this, const string& name)
constexpr uintptr_t kHttpDeferredVtbl = 0x1b8a6a0;  // [0] Done(fn) [1] Progress(fn) [2] Fail(fn) [3] Always(fn)
constexpr uintptr_t kMapInit = 0x1e0f70;          // HttpDeferred +0x148 unordered_map ctor
constexpr uintptr_t kDeferredDtor = 0x28e6c0;     // HttpDeferred dtor body (no free)
constexpr uintptr_t kQueryToJson = 0x2926f0;      // (JSONNode* out, const string& query)
constexpr uintptr_t kJsonNodeDtor = 0x1b3030;     // JSONNode dtor
constexpr size_t kHttpDeferredSize = 0x188;

template <class T> static T Eng(uintptr_t rva) { return reinterpret_cast<T>(g_engBase + rva); }

// What the player must be told about the interface engine (user request 2026-11-18: warn whenever the UI falls back
// to the original). The patched app.js asks GET /stonehearth/ui/stonehearth_expanded_hook/uistatus (brand.h; answered in both
// engines) and shows a warning. brand.h answers only short strings (<= 15 chars), hence a code:
//   "u" engine reason "r" restarts "g" gpu gpu_reason      e.g. "um0r0g-0" = Modern, nothing happened
//   engine: '-' Modern not requested, 'm' Modern running, 'c' Classic (Chrome 54) although Modern was requested
//   reason (engine 'c', or 'm' + 5 / 8): 1 Windows older than 10, 2 ShUiHost.exe missing, 3 browser factory not
//          hooked, 4 the interface process did not start in time, 5 it crashed 3 times (no interface for the session),
//          6 Classic because an earlier session's Modern failure is remembered (code of that failure after "f"),
//          7 the interface process stopped while starting (before Chromium was up), 8 its page process kept crashing
//          before the game's UI ever loaded. 5, 7 and 8 are remembered for the next starts (RememberFailure).
//   restarts: crash restarts of the interface process so far (0-9)
//   gpu: '-' GPU frames not requested, 'g' GPU frames, 's' switched to CPU frames; gpu_reason (with 's'):
//        1 host could not use the GPU, 2 no OpenGL/D3D interop, 3 engine UI texture not found, 4 frame copy
//        failed, 5 test switch, 6 glTexSubImage2D import not found
//   "w" + '1' Windows 10 or later / '0' older: the Modern engine (Chromium 156) cannot run there, so the Settings
//        page greys it out. Always answered (also with ui_host off), e.g. "u-0r0g-0w0".
//   "f" + reason (only with reason 6): the remembered failure, e.g. "uc6r0g-0w1f7".
struct UiStatus {
  char engine = '-', reason = '0', gpu = '-', gpu_reason = '0', win10 = '1', failed_before = '0';
  int restarts = 0;
};
static UiStatus g_status;  // written on the client thread / at start, read by the UI request dispatcher (client thread)

static void StatusCode(char* reply, size_t cap) {
  snprintf(reply, cap, "u%c%cr%dg%c%cw%c", g_status.engine, g_status.reason, g_status.restarts < 9 ? g_status.restarts : 9,
           g_status.gpu, g_status.gpu_reason, g_status.win10);
  if (g_status.failed_before != '0') {
    const size_t n = strlen(reply);
    if (n + 2 < cap) snprintf(reply + n, cap - n, "f%c", g_status.failed_before);
  }
}

// "Modern failed" memory (pre-beta review item 1). A failure that would very likely happen again at every start (the
// host stops while starting: CefInitialize failed, a file of it missing or blocked by an antivirus; its page process
// crashing before the game's UI ever loaded; no UI left after 3 restarts) is written to ui_host_failed.txt in the
// hook's log folder (player install <game>\stonehearth_expanded\logs, dev runs C:\Dev\StonehearthPerf\runs). The next starts keep
// Chrome 54 without trying ShUiHost (status reason 6) until the player picks Modern again on the Settings page, which
// asks GET /stonehearth/ui/stonehearth_expanded_hook/uiretry (brand.h -> RetryModern) to delete the file. A start-up timeout is
// not remembered (a slow first start, e.g. an antivirus scanning libcef.dll, is simply tried again). Benchmarks
// (SHEXP_NO_USER_SETTINGS=1) neither read nor write it: their runs must not depend on an earlier session.
static bool NoUserSettings() {
  wchar_t env[8];
  return GetEnvironmentVariableW(L"SHEXP_NO_USER_SETTINGS", env, 8) > 0 && env[0] == L'1';
}
static std::wstring MarkerPath() { return std::wstring(kRunsRoot) + L"\\ui_host_failed.txt"; }

static void RememberFailure(char code, const char* why) {
  static bool done = false;  // client thread; the first failure of a session is the one kept
  if (done) return;
  done = true;
  if (NoUserSettings()) {
    logf("ui_host: (benchmark run: failure '%c' not remembered for the next start)", code);
    return;
  }
  FILE* f = nullptr;
  const std::wstring path = MarkerPath();
  if (_wfopen_s(&f, path.c_str(), L"wb") != 0 || !f) {
    logf("ui_host: could not write %ls: the next start tries the Modern interface again", path.c_str());
    return;
  }
  SYSTEMTIME t;
  GetLocalTime(&t);
  fprintf(f, "%c\n%s\n%04d-%02d-%02d %02d:%02d:%02d\nThe game keeps the Classic interface (Chrome 54) until the Modern one "
             "is chosen again in Settings (or this file is deleted).\n",
          code, why, t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond);
  fclose(f);
  logf("ui_host: REMEMBERED this failure (%s) in %ls: the next starts use Chrome 54 until Modern is chosen again in "
       "Settings", why, path.c_str());
}

// The remembered failure's code ('5' / '7' / '8'), or 0 if there is none.
static char RememberedFailure(std::string* text) {
  if (NoUserSettings()) return 0;
  FILE* f = nullptr;
  if (_wfopen_s(&f, MarkerPath().c_str(), L"rb") != 0 || !f) return 0;
  char buf[512] = {};
  const size_t n = fread(buf, 1, sizeof(buf) - 1, f);
  fclose(f);
  for (size_t i = 0; i < n; i++)
    if (buf[i] == '\r' || buf[i] == '\n') buf[i] = ' ';
  if (text) *text = std::string(buf, n);
  return (n && buf[0] >= '1' && buf[0] <= '9') ? buf[0] : '0';
}

// GET /stonehearth/ui/stonehearth_expanded_hook/uiretry (brand.h): the player picked Modern again on the Settings page.
static void RetryModern(char* reply, size_t cap) {
  const std::wstring path = MarkerPath();
  const bool had = GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES;
  const bool gone = !had || DeleteFileW(path.c_str());
  if (had) logf("ui_host: Settings page: Modern chosen again -> %ls %s", path.c_str(), gone ? "deleted (tried at the next start)" : "could NOT be deleted");
  snprintf(reply, cap, "%s", !had ? "none" : gone ? "ok" : "failed");
}

// Chromium 156 needs Windows 10 or later (Chromium dropped Windows 7 / 8 / 8.1). RtlGetVersion: not subject to the
// compatibility shims that make GetVersionEx lie.
static bool IsWindows10OrLater(DWORD* major = nullptr, DWORD* minor = nullptr) {
  typedef LONG(WINAPI * RtlGetVersion_t)(OSVERSIONINFOW*);
  OSVERSIONINFOW vi = {sizeof(vi)};
  auto rtl = reinterpret_cast<RtlGetVersion_t>(GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion"));
  const bool ok = rtl && rtl(&vi) == 0;
  if (major) *major = ok ? vi.dwMajorVersion : 0;
  if (minor) *minor = ok ? vi.dwMinorVersion : 0;
  return ok && vi.dwMajorVersion >= 10;
}

// MSVC 2015 layouts, written by hand (the engine's CRT/heap is not ours).
struct EStr {  // std::string, 0x20
  union { char buf[16]; char* ptr; };
  size_t size, cap;
};
static_assert(sizeof(EStr) == 0x20, "EStr");
static std::string FromE(const void* p) {
  const EStr* s = static_cast<const EStr*>(p);
  return std::string(s->cap > 15 ? s->ptr : s->buf, s->size);
}
struct TmpEStr {  // a string the engine only reads/copies, in our memory
  EStr s{};
  std::unique_ptr<char[]> heap;
  explicit TmpEStr(const std::string& v) {
    s.size = v.size();
    if (v.size() < 16) {
      memcpy(s.buf, v.data(), v.size());
      s.cap = 15;
    } else {
      heap.reset(new char[v.size() + 1]);
      memcpy(heap.get(), v.data(), v.size());
      heap[v.size()] = 0;
      s.ptr = heap.get();
      s.cap = v.size();
    }
  }
};
struct EFn {  // std::function, 0x40: inline storage 0x38, _Impl* at +0x38
  alignas(8) uint8_t storage[0x38];
  void* impl;
};
static_assert(sizeof(EFn) == 0x40, "EFn");
static void** Vt(void* obj) { return *static_cast<void***>(obj); }
enum { kFnCopy = 0, kFnMove = 1, kFnDoCall = 2, kFnTarget = 3, kFnDeleteThis = 4, kFnGet = 5 };
static void FnDestroy(EFn* f) {
  if (!f->impl) return;
  void* i = f->impl;
  f->impl = nullptr;
  reinterpret_cast<void (*)(void*, bool)>(Vt(i)[kFnDeleteThis])(i, i != static_cast<void*>(f->storage));
}
static void FnTake(EFn* dst, EFn* src) {  // move a callee-destroy temp into our storage
  dst->impl = nullptr;
  if (!src->impl) return;
  if (src->impl == static_cast<void*>(src->storage)) {
    dst->impl = reinterpret_cast<void* (*)(void*, void*)>(Vt(src->impl)[kFnMove])(src->impl, dst->storage);
    FnDestroy(src);
  } else {
    dst->impl = src->impl;
    src->impl = nullptr;
  }
}
struct ERequest {  // radiant::chromium::IBrowser::Request, 0x50
  EStr path;       // URL-decoded path
  void* query;     // JSONNode
  EStr body;       // POST body
  void* browser;   // IBrowser*
};
static_assert(sizeof(ERequest) == 0x50, "ERequest");
struct ERect2 { int32_t min_x, min_y, max_x, max_y, tag; };  // csg::Cube<int,2>
struct ERegion2 {  // csg::Region<int,2>, 0x30; only the rect vector is read by ui_buffer
  int32_t a, b;
  ERect2* begin;
  ERect2* end;
  ERect2* cap;
  uint64_t c;
  uint8_t read_only;
  uint8_t pad[7];
};
static_assert(sizeof(ERegion2) == 0x30, "ERegion2");
struct ESharedPtr { void* ptr; void* ctrl; };
struct EVecStr { void* begin; void* end; void* cap; };

// GPU mode: the engine's UI texture is found by catching its own upload (glTexSubImage2D from OPENGL32.dll,
// IAT of stonehearthd.dll) while RemoteBrowser makes it do a 1-pixel paint. Pass-through otherwise.
static volatile bool g_capturing = false;
static GLuint g_captureTex = 0;
typedef void(WINAPI* TexSubImage2DFn)(GLenum, GLint, GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, const void*);
static TexSubImage2DFn g_origTexSubImage2D = nullptr;
static void WINAPI HkTexSubImage2D(GLenum target, GLint level, GLint x, GLint y, GLsizei w, GLsizei h, GLenum fmt,
                                   GLenum type, const void* px) {
  if (g_capturing && target == GL_TEXTURE_2D) {
    GLint id = 0;
    glGetIntegerv(GL_TEXTURE_BINDING_2D, &id);
    if (id) g_captureTex = static_cast<GLuint>(id);
  }
  g_origTexSubImage2D(target, level, x, y, w, h, fmt, type, px);
}

class RemoteBrowser;

// --- per-request context shared by our Done/Fail callbacks and our shared_ptr control block.
// The answer goes back on the link that delivered the request (pre-beta review items 6 and 8): never through the
// RemoteBrowser (the engine may drop a request after the browser is gone, Ctrl_Destroy), and never to a newer host after
// a restart, whose request ids start at 1 again. An expired link (host replaced, browser destroyed) drops the answer.
struct ReqCtx {
  volatile LONG refs;
  uint64_t id;
  volatile LONG answered;
  std::weak_ptr<UiHostLink> link;
};
static void CtxRelease(ReqCtx* c) {
  if (c && InterlockedDecrement(&c->refs) == 0) delete c;
}
static void SendAnswer(ReqCtx* c, int status, const std::string& mime,
                       const std::vector<std::pair<std::string, std::string>>& headers, const std::string& body);

// Our std::function implementation for Deferred::Done / Fail (lives inline in the engine's std::function storage).
struct CbObj { void** vtbl; ReqCtx* ctx; };
static void* Cb_Copy(CbObj* self, void* where) {
  CbObj* p = static_cast<CbObj*>(where);
  p->vtbl = self->vtbl;
  p->ctx = self->ctx;
  InterlockedIncrement(&p->ctx->refs);
  return p;
}
static void Cb_Done(CbObj* self, const uint8_t* resp) {  // const rpc::HttpResponse&
  std::vector<std::pair<std::string, std::string>> headers;
  const uint8_t* head = *reinterpret_cast<uint8_t* const*>(resp + 0x50);  // unordered_map list sentinel
  if (head)
    for (const uint8_t* n = *reinterpret_cast<uint8_t* const*>(head); n && n != head;
         n = *reinterpret_cast<uint8_t* const*>(n))
      headers.emplace_back(FromE(n + 0x10), FromE(n + 0x30));
  SendAnswer(self->ctx, *reinterpret_cast<const int*>(resp), FromE(resp + 0x28), headers, FromE(resp + 0x08));
}
static void Cb_Fail(CbObj* self, const uint8_t* err) {  // const rpc::HttpError&
  SendAnswer(self->ctx, *reinterpret_cast<const int*>(err), "text/plain", {}, FromE(err + 0x08));
}
static const void* Cb_Target(CbObj*) { return &typeid(CbObj); }
static void Cb_Delete(CbObj* self, bool) {
  CtxRelease(self->ctx);
  self->ctx = nullptr;
}
static const void* Cb_Get(CbObj* self) { return self; }
static void* g_doneVt[6] = {(void*)Cb_Copy, (void*)Cb_Copy, (void*)Cb_Done, (void*)Cb_Target, (void*)Cb_Delete, (void*)Cb_Get};
static void* g_failVt[6] = {(void*)Cb_Copy, (void*)Cb_Copy, (void*)Cb_Fail, (void*)Cb_Target, (void*)Cb_Delete, (void*)Cb_Get};

// Our shared_ptr<HttpDeferred> control block (_Ref_count_base layout: vptr, uses, weaks).
struct Ctrl {
  void** vtbl;
  volatile LONG uses, weaks;
  uint8_t* deferred;
  ReqCtx* ctx;
};
static void Ctrl_Destroy(Ctrl* c) {  // last shared_ptr gone
  if (*reinterpret_cast<uint32_t*>(c->deferred + 0x140) < 2)  // never resolved/rejected (e.g. job queue cleared)
    SendAnswer(c->ctx, 500, "text/plain", {}, "request dropped by the engine");
  Eng<void (*)(void*)>(kDeferredDtor)(c->deferred);
  Eng<void (*)(void*, size_t)>(kOpDeleteSized)(c->deferred, kHttpDeferredSize);
  c->deferred = nullptr;
}
static void Ctrl_DeleteThis(Ctrl* c) {
  CtxRelease(c->ctx);
  delete c;
}
static void* Ctrl_ScalarDtor(Ctrl* c, unsigned) { return c; }
static void* Ctrl_GetDeleter(Ctrl*, const void*) { return nullptr; }
static void* g_ctrlVt[4] = {(void*)Ctrl_Destroy, (void*)Ctrl_DeleteThis, (void*)Ctrl_ScalarDtor, (void*)Ctrl_GetDeleter};
static void CtrlRelease(Ctrl* c) {
  if (InterlockedDecrement(&c->uses) == 0) {
    Ctrl_Destroy(c);
    if (InterlockedDecrement(&c->weaks) == 0) Ctrl_DeleteThis(c);
  }
}

// --- the IBrowser replacement. Vtable order = IBrowser slots 0..10 (MSVC x64, single inheritance).
class RemoteBrowser {
 public:
  virtual ~RemoteBrowser() {                                          // 0: scalar deleting dtor
    logf("ui_host: browser destroyed (shutting ShUiHost down)");
    if (link_) link_->Shutdown();
    for (auto& kv : cursors_) DestroyCursor(kv.second);  // the engine keeps its own copies (CopyIcon)
    FnDestroy(&cursor_fn_);
    std::lock_guard<std::mutex> l(req_mu_);
    FnDestroy(&request_fn_);
  }
  virtual void Navigate(const EStr* url) {                            // 1
    const std::string u = FromE(url);
    logf("ui_host: navigate %s", u.c_str());
    last_url_ = u;
    link_->Navigate(u);
  }
  virtual bool HasContentAt(int x, int y) { return link_->HasContentAt(x, y); }  // 2
  virtual void UpdateDisplay(EFn* paint) {                            // 3 (client thread, once per frame)
    if (switch_to_software_) RestartHost(false, "GPU mode failed -> software frames");
    if (gave_up_.exchange(false)) HostGaveUp();
    if (lost_) MaybeRestart();
    if (lost_) {  // no host right now (restart pending, or given up): never touch the dead one's frame lock (item 2)
      FnDestroy(paint);
      return;
    }
    if (GetTickCount() - last_vram_check_ > 5000) {  // game VRAM/RAM: Settings page bars (shm) + hook.log
      last_vram_check_ = GetTickCount();
      const VramInfo v = QueryProcessVram();
      PROCESS_MEMORY_COUNTERS_EX pmc = {sizeof(pmc)};
      GetProcessMemoryInfo(GetCurrentProcess(), reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&pmc), sizeof(pmc));
      if (uiproto::ShmHeader* s = link_ ? link_->shm() : nullptr) {
        s->game_vram_mb = static_cast<LONG>(v.local_mb);
        s->game_vram_shared_mb = static_cast<LONG>(v.nonlocal_mb);
        s->vram_budget_mb = static_cast<LONG>(v.budget_mb);
        s->game_ram_mb = static_cast<LONG>(pmc.PrivateUsage / 1048576);
      }
      if (v.ok && GetTickCount() - last_vram_log_ > 30000) {
        last_vram_log_ = GetTickCount();
        logf("ui_host: game vram %.0f MB (+%.0f MB shared), budget %.0f MB, UI %s", v.local_mb, v.nonlocal_mb,
             v.budget_mb, gpu_ ? "GPU frames" : "software frames");
      }
    }
    const uint64_t cur = pending_cursor_.exchange(0);
    if (cur && cursor_fn_.impl) {
      HCURSOR h = (cur >> 32) ? custom_cursor_.load() : LoadCursorW(nullptr, MAKEINTRESOURCEW(static_cast<uint32_t>(cur)));
      reinterpret_cast<void (*)(void*, HCURSOR*)>(Vt(cursor_fn_.impl)[kFnDoCall])(cursor_fn_.impl, &h);
    }
    if (paint->impl && gpu_ && GpuFrame(paint)) {  // GPU mode: frame copied on the GPU
      FnDestroy(paint);
      return;
    }
    if (paint->impl) {
      link_->ConsumeFrame([&](int w, int h, const uiproto::ShmRect* r, uint32_t n, const uint32_t* px) {
        ERect2 rects[uiproto::kMaxDirty];
        for (uint32_t i = 0; i < n; i++) rects[i] = ERect2{r[i].x, r[i].y, r[i].x + r[i].w, r[i].y + r[i].h, 0};
        ERegion2 region{};
        region.begin = rects;
        region.end = rects + n;
        region.cap = region.end;
        int32_t size[2] = {w, h};
        const uint32_t* pixels = px;
        reinterpret_cast<void (*)(void*, const int32_t*, const ERegion2*, const uint32_t* const*)>(
            Vt(paint->impl)[kFnDoCall])(paint->impl, size, &region, &pixels);
        frames_++;
      });
      // ~1 s of frames skipped in a row: the host holds the frame lock and does not let go (stuck, or killed mid-paint
      // before the pipe broke). End it; the disconnect then starts the usual restart.
      if (link_->lock_timeouts() >= 20 && !lock_kill_sent_) {
        lock_kill_sent_ = true;
        logf("ui_host: ShUiHost has held the frame lock for %d frames -> ending it (restart follows)", link_->lock_timeouts());
        link_->TerminateHost();
      }
    }
    FnDestroy(paint);
  }
  virtual bool OnInput(const uint8_t* in) {                            // 4
    if (*reinterpret_cast<const int32_t*>(in) != 4) return true;  // only raw Win32 messages, like the engine
    const UINT msg = *reinterpret_cast<const UINT*>(in + 0xd0);
    const WPARAM wp = *reinterpret_cast<const WPARAM*>(in + 0xd8);
    LPARAM lp = *reinterpret_cast<const LPARAM*>(in + 0xe0);
    switch (msg) {  // the window-side effects the engine's translator (0x180299200) had
      case WM_LBUTTONDOWN: case WM_RBUTTONDOWN: case WM_MBUTTONDOWN:
        SetCapture(hwnd_);
        SetFocus(hwnd_);
        break;
      case WM_LBUTTONUP: case WM_RBUTTONUP: case WM_MBUTTONUP:
        if (GetCapture() == hwnd_) ReleaseCapture();
        break;
      case WM_MOUSEWHEEL: case WM_MOUSEHWHEEL: {  // screen -> client coordinates
        POINT p = {static_cast<short>(LOWORD(lp)), static_cast<short>(HIWORD(lp))};
        ScreenToClient(hwnd_, &p);
        lp = MAKELPARAM(p.x, p.y);
        break;
      }
      case WM_KEYDOWN: case WM_SYSKEYDOWN:
        // The engine's translator also drops autorepeat, so held Backspace / arrows did nothing in text fields (user
        // report 2026-11-18). Repeats go through here; ShUiHost marks them (EVENTFLAG_IS_REPEAT, input_win.cpp) and
        // the game's hotkeys ignore repeated keydowns.
        if (wp == VK_LWIN || wp == VK_RWIN) return true;
        break;
      case WM_KEYUP: case WM_SYSKEYUP:
        if (wp == VK_LWIN || wp == VK_RWIN) return true;
        break;
    }
    link_->Input(msg, wp, lp);
    return true;
  }
  virtual void SetCursorChangeCb(EFn* cb) {                          // 5
    FnDestroy(&cursor_fn_);
    FnTake(&cursor_fn_, cb);
  }
  virtual void SetRequestHandler(EFn* cb) {                          // 6
    std::lock_guard<std::mutex> l(req_mu_);
    FnDestroy(&request_fn_);
    FnTake(&request_fn_, cb);
  }
  virtual void OnScreenResize(const int32_t* rect) {                 // 7: {min.x, min.y, max.x, max.y, tag}
    const int w = rect[2] - rect[0], h = rect[3] - rect[1];
    if (w <= 0 || h <= 0) return;
    w_ = w;
    h_ = h;
    if (!link_->Resize(w, h)) logf("ui_host: resize to %dx%d FAILED", w, h);
  }
  virtual void SetZoomToFit(bool enable) {                           // 8
    zoom_ = enable;
    link_->ZoomToFit(enable);
  }
  virtual void Invalidate() { link_->Invalidate(); }                 // 9
  virtual void RunFileDialog(const EStr* title, const EStr*, EVecStr* filters, EFn* done) {  // 10
    // Unused by the shipped UI and ACE: answer "nothing selected".
    logf("ui_host: RunFileDialog('%s') -> no selection%s", FromE(title).c_str(),
         filters && filters->begin != filters->end ? " (filter vector leaked)" : "");
    if (done->impl) {
      EVecStr empty{};
      reinterpret_cast<void (*)(void*, EVecStr*)>(Vt(done->impl)[kFnDoCall])(done->impl, &empty);
    }
    FnDestroy(done);
  }

  // Null = use the original factory (Chrome 54) this session; *why = the status reason ('4' timeout, '7' the host
  // stopped while starting, '8' its page process gave up). 7 and 8 are remembered for the next starts.
  // debug_port 0 = no DevTools in the host.
  static RemoteBrowser* Create(HWND hwnd, int w, int h, int debug_port, const std::wstring& exe, bool gpu, char* why) {
    *why = '4';
    std::unique_ptr<RemoteBrowser> rb(new RemoteBrowser());
    rb->hwnd_ = hwnd;
    rb->w_ = w;
    rb->h_ = h;
    rb->port_ = debug_port;
    rb->exe_ = exe;
    if (gpu) rb->gpu_ = std::make_shared<UiGpuReceiver>();
    wchar_t env[16] = {};  // test only: SHEXP_GPU_TEST_FAIL=<n> fails GPU mode after n GPU frames (fallback test)
    if (GetEnvironmentVariableW(L"SHEXP_GPU_TEST_FAIL", env, 16) > 0) rb->test_fail_after_ = _wtoi(env);
    std::shared_ptr<UiHostLink> link = rb->MakeLink();
    const DWORD t0 = GetTickCount();
    if (!link->Start(exe, w, h, debug_port, 10000)) {
      if (link->exited_early()) {  // e.g. libcef.dll missing or blocked: the loader ends the process
        *why = '7';
        RememberFailure('7', "the interface process (ShUiHost.exe) stopped before it connected");
      }
      return nullptr;
    }
    const DWORD t_conn = GetTickCount() - t0;
    // Commit to the Modern engine only once Chromium is up and its first page (about:blank) has loaded (pre-beta review
    // item 1): before, a host that connected and then failed (CefInitialize, a quarantined .pak, a blocked page
    // process) left the game without any UI. Measured in bridge_test: ~0.4 s after the connect.
    const UiHostLink::Ready r = link->WaitReady(20000);
    if (r != UiHostLink::Ready::kOk) {
      char buf[160];
      if (r == UiHostLink::Ready::kExited) {
        *why = '7';
        sprintf_s(buf, "the interface process stopped while starting Chromium (exit code 0x%lX)", link->host_exit_code());
        RememberFailure('7', buf);
      } else if (r == UiHostLink::Ready::kGaveUp) {
        *why = '8';
        sprintf_s(buf, "the interface's page process crashed again and again before anything loaded");
        RememberFailure('8', buf);
      } else {
        sprintf_s(buf, "Chromium was not up with its first page within 20 s of the connect (not remembered: tried again "
                       "next start)");
      }
      logf("ui_host: ShUiHost connected after %lu ms but %s", t_conn, buf);
      link->Shutdown();
      return nullptr;
    }
    logf("ui_host: ShUiHost connected after %lu ms, Chromium up with its first page after %lu ms (pid %lu, protocol %u), "
         "%dx%d, DevTools %s", t_conn, GetTickCount() - t0, link->host_pid(), link->host_version(), w, h,
         debug_port > 0 ? "on (ui_devtools)" : "off");
    std::atomic_store(&rb->link_, link);
    return rb.release();
  }

 private:
  RemoteBrowser() { memset(&cursor_fn_, 0, sizeof(cursor_fn_)); memset(&request_fn_, 0, sizeof(request_fn_)); }

  // Link reader thread: what Browser::GetResourceHandler (0x180292eb0) did for each CEF request. |from| = the link
  // that delivered it (the answer goes back there, see ReqCtx).
  void OnHostRequest(UiHostLink::Request&& q, const std::weak_ptr<UiHostLink>& from) {
    std::lock_guard<std::mutex> l(req_mu_);
    if (!request_fn_.impl) {
      if (std::shared_ptr<UiHostLink> lk = from.lock()) lk->Respond(q.id, 503, "text/plain", {}, "no request handler yet");
      return;
    }
    uint8_t* d = Eng<uint8_t* (*)(size_t)>(kOpNew)(kHttpDeferredSize);
    {
      TmpEStr name(q.url);
      Eng<void* (*)(void*, const EStr*)>(kDeferredCtor)(d, &name.s);
    }
    *reinterpret_cast<void**>(d) = reinterpret_cast<void*>(g_engBase + kHttpDeferredVtbl);
    Eng<void* (*)(void*)>(kMapInit)(d + 0x148);

    ReqCtx* ctx = new ReqCtx{1, q.id, 0, from};   // this ref belongs to the control block
    Ctrl* ctrl = new Ctrl{g_ctrlVt, 1, 1, d, ctx};

    for (int slot : {0, 2}) {                       // Done(fn), Fail(fn); fn by value, callee destroys
      EFn fn{};
      CbObj* cb = new (fn.storage) CbObj{slot == 0 ? g_doneVt : g_failVt, ctx};
      InterlockedIncrement(&ctx->refs);
      fn.impl = cb;
      reinterpret_cast<void (*)(void*, EFn*)>(Vt(d)[slot])(d, &fn);
    }

    ERequest req{};
    TmpEStr path(q.path), body(q.body), query(q.query);
    req.path = path.s;
    req.body = body.s;
    Eng<void* (*)(void**, const EStr*)>(kQueryToJson)(&req.query, &query.s);
    req.browser = this;
    ESharedPtr sp{d, ctrl};
    reinterpret_cast<void (*)(void*, const ERequest*, ESharedPtr*)>(Vt(request_fn_.impl)[kFnDoCall])(
        request_fn_.impl, &req, &sp);
    Eng<void (*)(void*)>(kJsonNodeDtor)(&req.query);
    if (sp.ctrl) CtrlRelease(static_cast<Ctrl*>(sp.ctrl));  // the engine copied instead of moving
    requests_++;
  }

  std::shared_ptr<UiHostLink> MakeLink() {
    auto link = std::make_shared<UiHostLink>();
    link->log = [](const char* s) { logf("ui_host: %s", s); };
    std::weak_ptr<UiHostLink> self = link;  // (weak: the link owns this function)
    link->on_request = [this, self](UiHostLink::Request&& q) { OnHostRequest(std::move(q), self); };
    link->on_loaded = [this](bool ok, int, const std::string& url) {  // link reader thread
      if (ok && url.compare(0, 11, "about:blank") != 0) page_loaded_ = true;
    };
    link->on_gave_up = [this](uint32_t) { gave_up_ = true; };  // handled on the client thread (UpdateDisplay)
    link->on_cursor = [this](UiHostLink::Cursor&& c) {  // link reader thread
      if (c.idc) {
        pending_cursor_ = c.idc;
        return;
      }
      // Stonehearth's own .cur cursors (CSS url()): built here from the host's pixels, once per image.
      HCURSOR h = nullptr;
      {
        std::lock_guard<std::mutex> l(cursor_mu_);
        auto it = cursors_.find(c.key);
        if (it != cursors_.end()) {
          h = it->second;
        } else if (!c.bgra.empty()) {
          h = UiHostLink::MakeCursor(c);
          if (h) cursors_[c.key] = h;
          logf("ui_host: custom cursor %dx%d hotspot %d,%d -> %s", c.w, c.h, c.hot_x, c.hot_y, h ? "ok" : "FAILED");
        }
      }
      if (!h) return;
      custom_cursor_ = h;
      pending_cursor_ = (1ull << 32) | 1;
    };
    link->on_disconnect = [this] {  // link reader thread: the host exited or crashed
      lost_at_ = GetTickCount();
      lost_ = true;
      logf("ui_host: LOST the UI host -> restart from the client thread");
    };
    if (gpu_) {
      link->extra_args = L" --gpu";
      std::shared_ptr<UiGpuReceiver> rx = gpu_;  // by value: an old link may still deliver after a switch
      link->on_gpu_textures = [rx](int w, int h, uint32_t gen, const std::string& n0, const std::string& n1) {
        rx->SetTextures(w, h, gen, n0, n1);
      };
    }
    return link;
  }

  // Client thread (UpdateDisplay). A crashed/killed ShUiHost costs the UI page state, not the game:
  // start a new host and load the page again (like the engine's own "reload browser").
  void MaybeRestart() {
    if (restarts_ >= 3) {
      if (restarts_ == 3) {
        logf("ui_host: gave up after 3 restarts (no UI for the rest of this session)");
        restarts_++;
        g_status.reason = '5';
        RememberFailure('5', "the interface process crashed 3 times in one session (no interface left)");
      }
      return;
    }
    if (GetTickCount() - lost_at_ < 1500) return;  // let the old processes go first
    restarts_++;
    g_status.restarts = restarts_;
    RestartHost(true, "host lost");
  }

  // Replace the host (crash restart, or GPU -> software switch) and reload the current page.
  void RestartHost(bool counted, const char* why) {
    if (!counted) {
      switch_to_software_ = false;
      gpu_.reset();          // software from now on (MakeLink: no --gpu)
      engine_tex_ = 0;
    } else if (gpu_) {
      gpu_ = std::make_shared<UiGpuReceiver>();  // the new host announces new textures (its generation restarts)
      gpu_inited_ = false;
    }
    std::shared_ptr<UiHostLink> fresh = MakeLink();
    const DWORD t0 = GetTickCount();
    if (!fresh->Start(exe_, w_, h_, port_, 10000)) {
      logf("ui_host: restart (%s) FAILED", why);
      lost_at_ = GetTickCount();
      lost_ = true;
      return;
    }
    std::shared_ptr<UiHostLink> old = link_;
    std::atomic_store(&link_, fresh);
    lost_ = false;
    lock_kill_sent_ = false;
    old->Shutdown();
    fresh->ZoomToFit(zoom_);
    if (!last_url_.empty()) fresh->Navigate(last_url_);
    logf("ui_host: restart (%s): new ShUiHost pid %lu after %lu ms, reloading %s", why, fresh->host_pid(),
         GetTickCount() - t0, last_url_.c_str());
  }

  // GPU mode, client thread (it renders with OpenGL). True = this frame was handled on the GPU (or there was
  // nothing new); false = use the software path this frame (the host is sending pixels, e.g. its GPU process
  // fell back by itself).
  bool GpuFrame(EFn* paint) {
    uiproto::ShmHeader* s = link_ ? link_->shm() : nullptr;
    if (!s) return false;
    if (s->gpu_state == 2) {
      GpuFailed('1', "the host could not use the GPU");
      return false;
    }
    if (s->gpu_state != 1) return false;  // software frames
    if (!gpu_inited_) {
      gpu_inited_ = true;
      if (!gpu_->Init()) {
        GpuFailed('2', gpu_->error().c_str());
        return false;
      }
      logf("ui_host: GPU mode: OpenGL interop ready");
    }
    const int w = s->width, h = s->height;
    if (!engine_tex_ || tex_w_ != w || tex_h_ != h) {
      // Let the engine create/size its own UI texture (one 1-pixel software paint) and learn its GL name from
      // the upload (glTexSubImage2D, see HkTexSubImage2D).
      static const uint32_t transparent[1] = {0};
      ERect2 one = {0, 0, 1, 1, 0};
      ERegion2 region{};
      region.begin = &one;
      region.end = &one + 1;
      region.cap = region.end;
      int32_t size[2] = {w, h};
      const uint32_t* pixels = transparent;
      g_captureTex = 0;
      g_capturing = true;
      reinterpret_cast<void (*)(void*, const int32_t*, const ERegion2*, const uint32_t* const*)>(
          Vt(paint->impl)[kFnDoCall])(paint->impl, size, &region, &pixels);
      g_capturing = false;
      engine_tex_ = g_captureTex;
      tex_w_ = w;
      tex_h_ = h;
      if (!engine_tex_) {
        GpuFailed('3', "the engine's UI texture was not found (no glTexSubImage2D during its upload)");
        return false;
      }
      logf("ui_host: GPU mode: engine UI texture is GL %u (%dx%d)", engine_tex_, w, h);
    }
    if (gpu_->ready() && (gpu_->width() != w || gpu_->height() != h)) return true;  // host still at the old size
    bool copied = false;
    if (!gpu_->Frame(s, engine_tex_, &copied)) {
      GpuFailed('4', gpu_->error().c_str());
      return false;
    }
    if (copied) {
      frames_++;
      if (test_fail_after_ > 0 && ++gpu_frames_ >= test_fail_after_) GpuFailed('5', "forced by SHEXP_GPU_TEST_FAIL");
    }
    return true;
  }

  // Client thread: the host's page process crashed again after its 3 reloads (kGaveUp); the host shows nothing now.
  // A fresh host gets a fresh page process (a counted restart). Before the game's UI ever loaded this is the "page
  // process cannot run here" case: remembered, so the next start uses Chrome 54.
  void HostGaveUp() {
    if (!page_loaded_) {
      g_status.reason = '8';
      RememberFailure('8', "the interface's page process crashed again and again before the game's UI ever loaded");
    }
    logf("ui_host: ShUiHost's page process gave up -> restarting the host");
    lost_at_ = GetTickCount() - 1500;  // no need to wait for the old one to go: it is still running
    lost_ = true;
  }

  void GpuFailed(char code, const char* why) {
    if (switch_to_software_) return;
    g_status.gpu = 's';
    g_status.gpu_reason = code;
    logf("ui_host: GPU mode OFF: %s -> restarting the UI host with software frames", why);
    switch_to_software_ = true;  // handled at the start of the next UpdateDisplay
  }

  HWND hwnd_ = nullptr;
  std::shared_ptr<UiHostLink> link_;  // replaced only on the client thread (atomic_store); Answer() uses atomic_load
  int w_ = 0, h_ = 0, port_ = 1338;
  std::wstring exe_;
  std::string last_url_;
  bool zoom_ = false;
  int restarts_ = 0;
  std::shared_ptr<UiGpuReceiver> gpu_;  // GPU mode (ui_gpu_raster=1); null = software frames
  bool gpu_inited_ = false;
  bool switch_to_software_ = false;
  int test_fail_after_ = 0, gpu_frames_ = 0;
  GLuint engine_tex_ = 0;
  int tex_w_ = 0, tex_h_ = 0;
  DWORD last_vram_log_ = 0, last_vram_check_ = 0;
  std::atomic<bool> lost_{false};
  std::atomic<DWORD> lost_at_{0};
  std::atomic<bool> gave_up_{false};      // kGaveUp arrived (reader thread -> UpdateDisplay)
  std::atomic<bool> page_loaded_{false};  // a real page (not about:blank) loaded at least once this session
  bool lock_kill_sent_ = false;           // client thread: TerminateHost sent for the current link
  EFn cursor_fn_;
  EFn request_fn_;
  std::mutex req_mu_;
  std::atomic<uint64_t> pending_cursor_{0};
  std::atomic<HCURSOR> custom_cursor_{nullptr};
  std::mutex cursor_mu_;
  std::map<uint64_t, HCURSOR> cursors_;  // custom cursor images built in this process (the engine CopyIcons them)
  std::atomic<uint64_t> frames_{0}, requests_{0};
};

static void SendAnswer(ReqCtx* c, int status, const std::string& mime,
                       const std::vector<std::pair<std::string, std::string>>& headers, const std::string& body) {
  if (InterlockedExchange(&c->answered, 1) != 0) return;  // one answer per request
  // Any thread. Expired = that host was replaced or the browser is gone: nobody waits for this answer any more.
  if (std::shared_ptr<UiHostLink> l = c->link.lock()) l->Respond(c->id, status, mime, headers, body);
}

static std::wstring g_hostExe;
static bool g_gpu = false;       // ui_gpu_raster=1 and the texture-capture hook is in place
static bool g_devtools = false;  // ui_devtools (dev runs: on unless 0; player installs: off unless 1)
static bool g_tryModern = false;      // FactoryDetour starts ShUiHost first (Install got through all its checks)
static bool g_factoryPatched = false; // the factory call goes through FactoryDetour (Install or GuardChrome54)

// The engine's one browser factory call (Client::AllocateBrowser). debug_port = config browser.debug_port (default
// 1338), which the engine's Chrome 54 puts into CefSettings.remote_debugging_port: an unauthenticated DevTools server
// on 127.0.0.1 that can run any script in the game's UI. Both browsers get it only with ui_devtools (dev runs; player
// installs only with ui_devtools=1); otherwise 0 = no DevTools server (security review 2026-11-23, M1).
static void* FactoryDetour(HWND hwnd, const EStr* unused, const int32_t* size, int debug_port) {
  const int port = g_devtools ? debug_port : 0;
  if (g_tryModern) {
    char why = '4';
    if (RemoteBrowser* rb = RemoteBrowser::Create(hwnd, size[0], size[1], port, g_hostExe, g_gpu, &why)) {
      g_status.engine = 'm';
      g_status.reason = '0';
      return rb;
    }
    g_status.engine = 'c';
    g_status.reason = why;
    logf("ui_host: FALLBACK to the built-in Chrome 54 browser");
  }
  logf("ui_host: Chrome 54 DevTools %s", port ? "on (ui_devtools)" : "off (no DevTools port; ui_devtools=1 opens it)");
  return Eng<void* (*)(HWND, const EStr*, const int32_t*, int)>(kFactoryThunk)(hwnd, unused, size, port);
}

// The Settings page's Performance tab (mods\stonehearth_expanded_settings) saves the player's choices with radiant:set_config
// as user_settings.json { "stonehearth_expanded_options": { "ui_host": true, "ui_gpu_raster": false } }. They override features.ini,
// except when SHEXP_NO_USER_SETTINGS=1 (bench_run: benchmarks must not change because someone toggled a
// setting in game). Text search only: user_settings.json has case-duplicate keys (no JSON round trip).
static bool UserSettingBool(const std::string& text, const char* key, bool* out) {
  size_t sec = text.find("\"stonehearth_expanded_options\"");
  if (sec == std::string::npos) sec = text.find("\"shperf\"");   // old-name-ok: beta 1 section (the launcher renames it)
  if (sec == std::string::npos) return false;
  const size_t open = text.find('{', sec);
  if (open == std::string::npos) return false;
  size_t close = open;
  for (int depth = 0; close < text.size(); close++) {
    if (text[close] == '{') depth++;
    else if (text[close] == '}' && --depth == 0) break;
  }
  const std::string body = text.substr(open, close - open);
  const size_t k = body.find(std::string("\"") + key + "\"");
  if (k == std::string::npos) return false;
  size_t p = body.find(':', k);
  if (p == std::string::npos) return false;
  while (++p < body.size() && (body[p] == ' ' || body[p] == '\t' || body[p] == '\r' || body[p] == '\n')) {}
  if (body.compare(p, 4, "true") == 0) { *out = true; return true; }
  if (body.compare(p, 5, "false") == 0) { *out = false; return true; }
  return false;
}

static void ApplyUserSettings(bool& ui_host, bool& ui_gpu_raster) {
  g_status.win10 = IsWindows10OrLater() ? '1' : '0';  // for the Settings page, also when ui_host is off
  wchar_t env[8];
  if (GetEnvironmentVariableW(L"SHEXP_NO_USER_SETTINGS", env, 8) > 0 && env[0] == L'1') return;
  wchar_t exe[MAX_PATH];
  GetModuleFileNameW(nullptr, exe, MAX_PATH);  // <game>\x64\Stonehearth.exe
  std::wstring dir(exe);
  dir = dir.substr(0, dir.find_last_of(L"\\/"));
  dir = dir.substr(0, dir.find_last_of(L"\\/"));
  FILE* f = nullptr;
  if (_wfopen_s(&f, (dir + L"\\user_settings.json").c_str(), L"rb") != 0 || !f) return;
  std::string text;
  char buf[8192];
  size_t n;
  while ((n = fread(buf, 1, sizeof(buf), f)) > 0) text.append(buf, n);
  fclose(f);
  bool v;
  if (UserSettingBool(text, "ui_host", &v) && v != ui_host) {
    logf("ui_host: Settings page says ui_host=%d (features.ini %d)", v, ui_host);
    ui_host = v;
  }
  if (UserSettingBool(text, "ui_gpu_raster", &v) && v != ui_gpu_raster) {
    logf("ui_host: Settings page says ui_gpu_raster=%d (features.ini %d)", v, ui_gpu_raster);
    ui_gpu_raster = v;
  }
}

// devtools: ShUiHost opens its DevTools endpoint (unauthenticated CDP on 127.0.0.1) only when this is set (features
// ui_devtools; pre-beta review item 7). The built-in Chrome 54 too (FactoryDetour; when this returns false the caller
// runs GuardChrome54).
static bool Install(bool gpu, bool devtools) {
  g_status.engine = 'c';  // until the browser factory has started ShUiHost (FactoryDetour)
  if (gpu) g_status.gpu = 'g';
  g_devtools = devtools;
  // Windows 10+ only (Chromium 156); older systems keep Chrome 54.
  DWORD major = 0, minor = 0;
  if (!IsWindows10OrLater(&major, &minor)) {
    logf("ui_host: Windows %lu.%lu -> keeping Chrome 54", major, minor);
    g_status.reason = '1';
    return false;
  }
  std::string remembered;
  if (const char code = RememberedFailure(&remembered)) {  // an earlier session's failure (RememberFailure)
    logf("ui_host: the Modern interface failed in an earlier session (%ls: %s) -> keeping Chrome 54 until Modern is "
         "chosen again in Settings", MarkerPath().c_str(), remembered.c_str());
    g_status.reason = '6';
    g_status.failed_before = code;
    if (gpu) g_status.gpu = '-';
    return false;
  }
  wchar_t path[MAX_PATH];
  DWORD n = GetEnvironmentVariableW(L"SHEXP_UIHOST", path, MAX_PATH);
  if (n > 0 && n < MAX_PATH) {
    g_hostExe = path;
  } else {
    HMODULE self = nullptr;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                       reinterpret_cast<LPCWSTR>(&Install), &self);
    GetModuleFileNameW(self, path, MAX_PATH);
    g_hostExe = path;
    g_hostExe = g_hostExe.substr(0, g_hostExe.find_last_of(L"\\/")) + L"\\uihost\\ShUiHost.exe";
  }
  if (GetFileAttributesW(g_hostExe.c_str()) == INVALID_FILE_ATTRIBUTES) {
    logf("ui_host: %ls not found -> keeping Chrome 54", g_hostExe.c_str());
    g_status.reason = '2';
    return false;
  }
  uint8_t* base = reinterpret_cast<uint8_t*>(g_engBase);
  g_tryModern = true;
  if (!patch_call(base + kFactorySite, base + kFactoryThunk, reinterpret_cast<void*>(&FactoryDetour),
                  "ui_host browser factory")) {
    g_tryModern = false;
    g_status.reason = '3';
    return false;
  }
  g_factoryPatched = true;
  if (gpu) {  // GPU raster / shared-texture frames (falls back to software frames by itself if anything fails)
    g_gpu = patch_iat(reinterpret_cast<HMODULE>(g_engBase), "OPENGL32.dll", "glTexSubImage2D",
                      reinterpret_cast<void*>(&HkTexSubImage2D), reinterpret_cast<void**>(&g_origTexSubImage2D));
    if (!g_gpu) {
      logf("ui_host: ui_gpu_raster: glTexSubImage2D import not found -> software frames");
      g_status.gpu = 's';
      g_status.gpu_reason = '6';
    }
  }
  logf("ui_host: ON (%s frames, DevTools %s), host %ls", g_gpu ? "GPU" : "software",
       g_devtools ? "on" : "off (ui_devtools=1 to open it)", g_hostExe.c_str());
  return true;
}

// The Classic interface (ui_host off, or Install returned false: Windows before 10, an earlier Modern failure, no
// ShUiHost, the call site not as expected): the engine's own Chrome 54 would open its DevTools port (see FactoryDetour).
// Without ui_devtools the factory call goes through FactoryDetour all the same, which then only passes port 0 on.
// With ui_devtools (dev runs: the game-test tools drive the UI through 1338) nothing is patched: the stock call.
static void GuardChrome54(bool devtools) {
  g_devtools = devtools;
  if (g_factoryPatched) return;   // Install patched it (it cannot be here then, but keep it safe)
  if (devtools) { logf("ui_host: Chrome 54 keeps the engine's DevTools port (ui_devtools)"); return; }
  uint8_t* base = reinterpret_cast<uint8_t*>(g_engBase);
  g_tryModern = false;
  if (patch_call(base + kFactorySite, base + kFactoryThunk, reinterpret_cast<void*>(&FactoryDetour),
                 "Chrome 54 DevTools guard (browser factory)")) {
    g_factoryPatched = true;
    logf("ui_host: Chrome 54 interface: its DevTools port stays closed (ui_devtools=1 opens it)");
  } else {
    logf("ui_host: WARNING: Chrome 54 DevTools guard not installed (factory call site not as expected): the engine's "
         "DevTools port stays open");
  }
}

}  // namespace uiremote
