#include "pipe_bridge.h"

#include <algorithm>
#include <cmath>
#include <functional>

#include "include/cef_task.h"
#include "vram.h"

namespace {

class FnTask : public CefTask {
 public:
  explicit FnTask(std::function<void()> f) : f_(std::move(f)) {}
  void Execute() override { f_(); }

 private:
  std::function<void()> f_;
  IMPLEMENT_REFCOUNTING(FnTask);
};
void PostUi(std::function<void()> f) { CefPostTask(TID_UI, new FnTask(std::move(f))); }

// Two URLs are the same page when they are equal without a #fragment (the UI uses index.html#... routes).
std::string NoFragment(const std::string& u) { const size_t h = u.find('#'); return h == std::string::npos ? u : u.substr(0, h); }

// CEF cursor type -> Win32 IDC_* id; the game loads the cursor itself (handles must be valid in its process).
uint32_t CursorIdc(cef_cursor_type_t t) {
  switch (t) {
    case CT_CROSS: return 32515;              // IDC_CROSS
    case CT_HAND: return 32649;               // IDC_HAND
    case CT_IBEAM: case CT_VERTICALTEXT: return 32513;  // IDC_IBEAM
    case CT_WAIT: return 32514;               // IDC_WAIT
    case CT_HELP: return 32651;               // IDC_HELP
    case CT_PROGRESS: return 32650;           // IDC_APPSTARTING
    case CT_EASTRESIZE: case CT_WESTRESIZE: case CT_EASTWESTRESIZE: case CT_COLUMNRESIZE: return 32644;  // IDC_SIZEWE
    case CT_NORTHRESIZE: case CT_SOUTHRESIZE: case CT_NORTHSOUTHRESIZE: case CT_ROWRESIZE: return 32645; // IDC_SIZENS
    case CT_NORTHEASTRESIZE: case CT_SOUTHWESTRESIZE: case CT_NORTHEASTSOUTHWESTRESIZE: return 32643;    // IDC_SIZENESW
    case CT_NORTHWESTRESIZE: case CT_SOUTHEASTRESIZE: case CT_NORTHWESTSOUTHEASTRESIZE: return 32642;    // IDC_SIZENWSE
    case CT_MOVE: case CT_MIDDLEPANNING: case CT_GRAB: case CT_GRABBING: return 32646;                    // IDC_SIZEALL
    case CT_NODROP: case CT_NOTALLOWED: case CT_DND_NONE: return 32648;                                    // IDC_NO
    default: return 32512;                    // IDC_ARROW
  }
}

}  // namespace

PipeBridge::~PipeBridge() { Shutdown(); }

bool PipeBridge::Connect(const std::wstring& pipe_name, const std::wstring& shm_name, int width, int height,
                         DWORD parent_pid, std::string* err) {
  HANDLE pipe = INVALID_HANDLE_VALUE;
  for (int i = 0; i < 50 && pipe == INVALID_HANDLE_VALUE; i++) {
    pipe = CreateFileW(pipe_name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING,
                       FILE_FLAG_OVERLAPPED, nullptr);
    if (pipe == INVALID_HANDLE_VALUE) {
      if (GetLastError() == ERROR_PIPE_BUSY) WaitNamedPipeW(pipe_name.c_str(), 100);
      else Sleep(100);
    }
  }
  if (pipe == INVALID_HANDLE_VALUE) {
    *err = "cannot connect to the game's pipe";
    return false;
  }
  DWORD mode = PIPE_READMODE_BYTE;
  SetNamedPipeHandleState(pipe, &mode, nullptr, nullptr);
  chan_.Attach(pipe);
  if (parent_pid) parent_ = OpenProcess(SYNCHRONIZE, FALSE, parent_pid);
  if (parent_pid) game_query_ = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, parent_pid);
  if (!MapShm(shm_name, width, height)) {
    *err = "cannot map the game's frame section";
    return false;
  }
  return true;
}

bool PipeBridge::MapShm(const std::wstring& name, int w, int h) {
  HANDLE m = OpenFileMappingW(FILE_MAP_READ | FILE_MAP_WRITE, FALSE, name.c_str());
  if (!m) return false;
  auto* hdr = static_cast<uiproto::ShmHeader*>(MapViewOfFile(m, FILE_MAP_READ | FILE_MAP_WRITE, 0, 0, 0));
  if (!hdr || hdr->magic != uiproto::kShmMagic || hdr->width != w || hdr->height != h) {
    if (hdr) UnmapViewOfFile(hdr);
    CloseHandle(m);
    return false;
  }
  if (shm_) {
    UnmapViewOfFile(shm_);
    CloseHandle(shm_map_);
  }
  shm_map_ = m;
  shm_ = hdr;
  w_ = w;
  h_ = h;
  return true;
}

void PipeBridge::Start() {
  reader_ = std::thread([this] { ReaderLoop(); });
  if (parent_) {
    watcher_ = std::thread([this] {
      // Game gone (crash, kill): close the browser so the host exits.
      while (!stopping_) {
        if (WaitForSingleObject(parent_, 250) == WAIT_OBJECT_0) {
          LogLine("[bridge] game process exited");
          CloseBrowserSoon();
          return;
        }
      }
    });
  }
}

void PipeBridge::Shutdown() {
  if (stopping_.exchange(true)) return;
  if (chan_.handle() != INVALID_HANDLE_VALUE) CancelIoEx(chan_.handle(), nullptr);
  if (reader_.joinable()) reader_.join();
  if (watcher_.joinable()) watcher_.join();
  std::map<uint64_t, UiResponder> left;
  {
    std::lock_guard<std::mutex> l(req_mu_);
    left.swap(pending_);
  }
  for (auto& kv : left) kv.second(UiResponse{503, "text/plain", "ui host shutting down", {}});
  chan_.Close();  // under the writer lock (a CEF thread may still be sending)
  if (shm_) UnmapViewOfFile(shm_);
  if (shm_map_) CloseHandle(shm_map_);
  shm_ = nullptr;
  shm_map_ = nullptr;
  if (parent_) CloseHandle(parent_);
  parent_ = nullptr;
  if (game_query_) CloseHandle(game_query_);
  game_query_ = nullptr;
}

void PipeBridge::CloseBrowserSoon() {
  PostUi([this] {
    if (browser_) browser_->GetHost()->CloseBrowser(true);
    else CefQuitMessageLoop();
  });
}

void PipeBridge::ReaderLoop() {
  uint16_t type;
  std::string payload;
  while (!stopping_ && chan_.Receive(&type, &payload)) Dispatch(type, payload);
  if (!stopping_) {
    LogLine("[bridge] pipe closed by the game");
    CloseBrowserSoon();
  }
}

void PipeBridge::Dispatch(uint16_t type, const std::string& payload) {
  uiproto::MsgReader r(payload.data(), payload.size());
  switch (type) {
    case uiproto::kNavigate: {
      std::string url = r.str();
      LogLine("[bridge] navigate %s", url.c_str());
      PostUi([this, url] {
        wanted_url_ = url;  // until it has loaded (OnMainFrameLoaded)
        wanted_retries_ = 0;
        wanted_gen_++;
        {
          std::lock_guard<std::mutex> l(req_mu_);
          wanted_page_ = NoFragment(url);
          wanted_seen_ = false;
        }
        if (test_drop_navigate_.count(++navigates_)) {
          LogLine("[bridge] TEST: navigation %d (%s) dropped as if Chromium lost it", navigates_, url.c_str());
          return;
        }
        if (browser_) browser_->GetMainFrame()->LoadURL(url);
        else pending_url_ = url;  // like the engine: buffered until the browser exists
      });
      break;
    }
    case uiproto::kInput: {
      const UINT msg = r.u32();
      const WPARAM wp = static_cast<WPARAM>(r.u64());
      const LPARAM lp = static_cast<LPARAM>(r.i64());
      const uint32_t keys = r.u32();
      const LONG time = static_cast<LONG>(r.u32());
      PostUi([this, msg, wp, lp, keys, time] {
        if (!browser_) return;
        input_.SetRemoteState(keys, time);
        input_.Handle(browser_->GetHost(), nullptr, msg, wp, lp);
      });
      break;
    }
    case uiproto::kResize: {
      const int w = r.i32(), h = r.i32();
      std::wstring name;
      {
        const std::string n8 = r.str();
        name.assign(n8.begin(), n8.end());  // ASCII section names
      }
      PostUi([this, w, h, name] {
        if (!MapShm(name, w, h)) {
          LogLine("[bridge] resize %dx%d: cannot map %ls", w, h, name.c_str());
          return;
        }
        LogLine("[bridge] resized to %dx%d", w, h);
        if (browser_) {
          browser_->GetHost()->WasResized();
          ApplyZoom();
        }
      });
      break;
    }
    case uiproto::kZoomToFit: {
      const bool on = r.u8() != 0;
      PostUi([this, on] {
        zoom_fit_ = on;
        ApplyZoom();
      });
      break;
    }
    case uiproto::kInvalidate:
      PostUi([this] {
        if (browser_) browser_->GetHost()->Invalidate(PET_VIEW);
      });
      break;
    case uiproto::kResponse: {
      const uint64_t id = r.u64();
      UiResponse resp;
      resp.status = r.i32();
      resp.mime = r.str();
      const uint32_t n = r.u32();
      for (uint32_t i = 0; i < n && r.ok(); i++) {
        std::string k = r.str();
        std::string v = r.str();
        resp.headers.emplace_back(std::move(k), std::move(v));
      }
      resp.body = r.str();
      if (!r.ok()) {
        LogLine("[bridge] malformed response %llu", static_cast<unsigned long long>(id));
        break;
      }
      UiResponder done;
      {
        std::lock_guard<std::mutex> l(req_mu_);
        auto it = pending_.find(id);
        if (it == pending_.end()) break;  // duplicate / late answer
        done = std::move(it->second);
        pending_.erase(it);
      }
      done(std::move(resp));
      break;
    }
    case uiproto::kShutdown:
      LogLine("[bridge] shutdown requested by the game");
      CloseBrowserSoon();
      break;
    default:
      LogLine("[bridge] unknown message type %u", type);
  }
}

void PipeBridge::ApplyZoom() {
  // Same formula as the engine's zoom-to-fit (0x18029bd40): level = log(min(w/1920, h/1080)) / log(1.2).
  if (!browser_ || !zoom_fit_ || w_ <= 0 || h_ <= 0) return;
  const double scale = (std::min)(w_ / 1920.0, h_ / 1080.0);
  const double level = std::log(scale) / std::log(1.2);
  browser_->GetHost()->SetZoomLevel(level);
  LogLine("[bridge] zoom-to-fit %dx%d -> level %.3f (%.0f%%)", w_, h_, level, scale * 100);
}

// /stonehearth_expanded/status: the Settings page's memory bars (stonehearth_expanded_settings mod). Answered here, not by the game.
static std::string JsonText(const std::wstring& w) {
  std::string s;
  for (wchar_t c : w) {
    if (c == L'"' || c == L'\\') s += '\\';
    s += (c >= 32 && c < 128) ? static_cast<char>(c) : '?';
  }
  return s;
}

std::string PipeBridge::StatusJson() {
  // GPU: the adapter with the most dedicated memory (the one games run on); integrated GPUs have little or none
  // and use system RAM ("shared"), so their bar counts shared memory too.
  std::wstring gpu;
  double dedicated = 0, shared = 0;
  IDXGIFactory1* f = nullptr;
  if (SUCCEEDED(CreateDXGIFactory1(__uuidof(IDXGIFactory1), reinterpret_cast<void**>(&f)))) {
    IDXGIAdapter1* a = nullptr;
    for (UINT i = 0; f->EnumAdapters1(i, &a) != DXGI_ERROR_NOT_FOUND; i++) {
      DXGI_ADAPTER_DESC1 d;
      a->GetDesc1(&d);
      if (!(d.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) && d.DedicatedVideoMemory / 1048576.0 >= dedicated) {
        dedicated = d.DedicatedVideoMemory / 1048576.0;
        shared = d.SharedSystemMemory / 1048576.0;
        gpu = d.Description;
      }
      a->Release();
    }
    f->Release();
  }
  const bool integrated = dedicated < 512;
  const VramInfo host = QueryProcessVram();
  double game_vram = 0, game_shared = 0, budget = 0, game_ram = 0;
  if (uiproto::ShmHeader* s = shm_) {
    game_vram = s->game_vram_mb;
    game_shared = s->game_vram_shared_mb;
    budget = s->vram_budget_mb;
    game_ram = s->game_ram_mb;
  }
  MEMORYSTATUSEX ms = {sizeof(ms)};
  GlobalMemoryStatusEx(&ms);
  // CPU: share of the whole machine (all logical processors) used by the game and by this host (with its child
  // processes) since the previous request at least 0.5 s ago; the page asks every few seconds. null on the first.
  char cpu[160] = "null";
  {
    auto u64 = [](const FILETIME& f) { return (static_cast<uint64_t>(f.dwHighDateTime) << 32) | f.dwLowDateTime; };
    FILETIME now_ft, c, e, k, u;
    GetSystemTimeAsFileTime(&now_ft);
    const uint64_t now = u64(now_ft);
    const uint64_t game = (game_query_ && GetProcessTimes(game_query_, &c, &e, &k, &u)) ? u64(k) + u64(u) : 0;
    const uint64_t hostcpu = host_cpu_100ns ? host_cpu_100ns() : 0;
    const DWORD threads = GetActiveProcessorCount(ALL_PROCESSOR_GROUPS);
    std::lock_guard<std::mutex> l(cpu_mu_);
    if (cpu_wall_ && now >= cpu_wall_ + 5000000 && threads) {
      const double wall = static_cast<double>(now - cpu_wall_) * threads;
      // (a host child process that exited takes its time with it: the sum can drop, then 0 for that interval)
      const double g = game >= cpu_game_ ? 100.0 * static_cast<double>(game - cpu_game_) / wall : 0;
      const double h = hostcpu >= cpu_host_ ? 100.0 * static_cast<double>(hostcpu - cpu_host_) / wall : 0;
      sprintf_s(cpu, "{\"game_pct\":%.1f,\"ui_pct\":%.1f,\"threads\":%lu,\"seconds\":%.1f}", g, h, threads,
                (now - cpu_wall_) / 1e7);
    }
    if (!cpu_wall_ || now >= cpu_wall_ + 5000000) {
      cpu_wall_ = now;
      cpu_game_ = game;
      cpu_host_ = hostcpu;
    }
  }
  char buf[1024];
  sprintf_s(buf,
            "{\"vram\":{\"game_mb\":%.0f,\"ui_mb\":%.0f,\"total_mb\":%.0f,\"budget_mb\":%.0f,\"gpu\":\"%s\","
            "\"integrated\":%s},\"ram\":{\"game_mb\":%.0f,\"ui_mb\":%.0f,\"total_mb\":%.0f},\"cpu\":%s}",
            integrated ? game_vram + game_shared : game_vram,
            integrated ? host.local_mb + host.nonlocal_mb : host.local_mb, integrated ? shared : dedicated, budget,
            JsonText(gpu).c_str(), integrated ? "true" : "false", game_ram, host_ram_mb ? host_ram_mb() : 0.0,
            ms.ullTotalPhys / 1048576.0, cpu);
  return buf;
}

void PipeBridge::HandleRequest(UiRequest&& req, UiResponder done) {
  if (req.path == "/stonehearth_expanded/status") {
    done(UiResponse{200, "application/json", StatusJson(), {}});
    return;
  }
  uint64_t id;
  {
    std::lock_guard<std::mutex> l(req_mu_);
    if (stopping_ || chan_.broken()) {
      done(UiResponse{503, "text/plain", "game not connected", {}});
      return;
    }
    id = next_id_++;
    pending_.emplace(id, std::move(done));
    if (!wanted_seen_ && !wanted_page_.empty() && NoFragment(req.url) == wanted_page_) wanted_seen_ = true;
  }
  uiproto::MsgWriter w(uiproto::kRequest);
  w.u64(id).str(req.method).str(req.url).str(req.path).str(req.query).str(req.body);
  if (!chan_.Send(w.finish())) {
    UiResponder d;
    {
      std::lock_guard<std::mutex> l(req_mu_);
      auto it = pending_.find(id);
      if (it == pending_.end()) return;
      d = std::move(it->second);
      pending_.erase(it);
    }
    d(UiResponse{503, "text/plain", "pipe write failed", {}});
  }
}

void PipeBridge::GetViewSize(int* w, int* h) {
  *w = w_;
  *h = h_;
}

void PipeBridge::OnBrowserCreated(CefRefPtr<CefBrowser> browser) {
  browser_ = browser;
  browser_->GetHost()->SetFocus(true);  // the engine sends SendFocusEvent(true) after each navigation
  ApplyZoom();
  if (!pending_url_.empty()) {
    browser_->GetMainFrame()->LoadURL(pending_url_);
    pending_url_.clear();
  }
  uiproto::MsgWriter w(uiproto::kReady);
  w.u32(uiproto::kVersion).u32(GetCurrentProcessId());
  chan_.Send(w.finish());
}

void PipeBridge::OnBrowserClosed() { browser_ = nullptr; }

void PipeBridge::OnMainFrameLoadStart() {
  ApplyZoom();
  if (!browser_) return;
  const std::string url = NoFragment(browser_->GetMainFrame()->GetURL().ToString());
  std::lock_guard<std::mutex> l(req_mu_);
  if (!wanted_page_.empty() && url == wanted_page_) wanted_seen_ = true;
}

bool PipeBridge::WantedSeen() {
  std::lock_guard<std::mutex> l(req_mu_);
  return wanted_seen_;
}

void PipeBridge::OnMainFrameLoaded(bool ok, int code, const std::string& url) {
  chan_.Send(uiproto::MsgWriter(uiproto::kLoaded).u8(ok ? 1 : 0).i32(code).str(url).finish());
  if (!browser_) return;
  // Beta 2 feedback U2 (a player's shuihost.log, 2026-11-25): the game navigated to empty.html and 1.3 s later to
  // loading.html while empty.html was still loading; only empty.html's load end came, loading.html never loaded, and the
  // player saw a black screen instead of the loading screen (no load error either: the navigation vanished). The last
  // page the game asked for wins: when another page finished loading, ask for that one again (at most twice per
  // navigation).
  if (!wanted_url_.empty() && url.compare(0, 11, "about:blank") != 0) {
    if (NoFragment(url) == NoFragment(wanted_url_)) {
      wanted_url_.clear();
    } else if (LoadWantedAgain(url)) {
      return;
    }
  }
  // The whole page once more, now and twice after (0.5 s, 2 s): the game's UI texture gets every pixel of the new page
  // even if it was reset around the page change while only small regions were changing (beta 2 feedback U2 / M4: "the
  // UI only came back after F5", which repaints everything). A full repaint costs one frame copy.
  browser_->GetHost()->Invalidate(PET_VIEW);
  for (int ms : {500, 2000}) {
    CefPostDelayedTask(TID_UI, new FnTask([this] {
      if (browser_) browser_->GetHost()->Invalidate(PET_VIEW);
    }), ms);
  }
}

// `loaded_url` finished loading, but the game asked for wanted_url_ last.
bool PipeBridge::LoadWantedAgain(const std::string& loaded_url, int polls) {
  // GitHub #2 (1.1, a player's shuihost.log after Load Game): the loading.html navigation was lost and IsLoading() stayed
  // true for over 3 minutes, so the checks below never ended and the screen stayed black. Waiting is right only while
  // the wanted page is really on its way: its request reached us (the game may be busy answering it) or its load
  // started. Without either after 3 s (10 checks) the navigation is taken as lost: stop whatever is still loading and
  // ask for the wanted page again.
  constexpr int kLostAfterPolls = 10;
  if (browser_->IsLoading() && (polls < kLostAfterPolls || WantedSeen())) {
    // Either the wanted page is still on its way (`loaded_url` was the page it replaces, or the game is busy serving
    // it), or the browser just has not left its loading state yet: at `loaded_url`'s load end IsLoading() is still
    // true even when the wanted navigation was lost (bridge_test --navtest). Look again every 0.3 s until the wanted
    // page has loaded or nothing is loading any more; a newer navigation or the wanted page's load end ends the checks.
    const uint32_t gen = wanted_gen_;
    CefPostDelayedTask(TID_UI, new FnTask([this, gen, loaded_url, polls] {
      if (browser_ && gen == wanted_gen_ && !wanted_url_.empty()) LoadWantedAgain(loaded_url, polls + 1);
    }), 300);
    return false;
  }
  if (browser_->IsLoading()) {
    LogLine("[bridge] %s: no request for it %.1f s after %s loaded, but the browser is still loading: stopping that",
            wanted_url_.c_str(), polls * 0.3, loaded_url.c_str());
    browser_->StopLoad();
  }
  if (wanted_retries_ >= 2) {
    LogLine("[bridge] %s still not loaded after 2 more tries (%s loaded instead)", wanted_url_.c_str(), loaded_url.c_str());
    wanted_url_.clear();
    return false;
  }
  wanted_retries_++;
  LogLine("[bridge] %s loaded, but the game asked for %s last: loading that again (%d)", loaded_url.c_str(),
          wanted_url_.c_str(), wanted_retries_);
  {
    std::lock_guard<std::mutex> l(req_mu_);
    wanted_seen_ = false;  // this try gets its own 3 s
  }
  browser_->GetMainFrame()->LoadURL(wanted_url_);
  return true;
}

void PipeBridge::OnRendererGaveUp(int crashes) {
  chan_.Send(uiproto::MsgWriter(uiproto::kGaveUp).u32(static_cast<uint32_t>(crashes)).finish());
}

void PipeBridge::OnPaint(CefRenderHandler::PaintElementType type, const CefRenderHandler::RectList& dirty,
                         const void* buffer, int width, int height) {
  if (!shm_) return;
  const uint8_t* src = static_cast<const uint8_t*>(buffer);
  uint8_t* dst = reinterpret_cast<uint8_t*>(uiproto::ShmPixels(shm_));
  if (type == PET_POPUP) {
    // The engine dropped popup paints (no <select> dropdowns in Chrome 54); composite them into the frame.
    popup_w_ = width;
    popup_h_ = height;
    popup_.assign(src, src + static_cast<size_t>(width) * height * 4);
    uiproto::ShmLock(shm_);
    OverlayPopupLocked(0, 0, w_, h_);
    shm_->seq++;
    uiproto::ShmUnlock(shm_);
    return;
  }
  if (width != w_ || height != h_) return;  // a paint for the old size during a resize
  if (shm_->gpu_state != 0) InterlockedExchange(&shm_->gpu_state, 0);  // software frames (also a GPU fallback)
  uiproto::ShmLock(shm_);
  for (const CefRect& rc : dirty) {
    const int x0 = (std::max)(0, rc.x), y0 = (std::max)(0, rc.y);
    const int x1 = (std::min)(w_, rc.x + rc.width), y1 = (std::min)(h_, rc.y + rc.height);
    if (x1 <= x0 || y1 <= y0) continue;
    for (int y = y0; y < y1; y++)
      memcpy(dst + (static_cast<size_t>(y) * w_ + x0) * 4, src + (static_cast<size_t>(y) * width + x0) * 4,
             static_cast<size_t>(x1 - x0) * 4);
    uiproto::ShmAddDirty(shm_, x0, y0, x1 - x0, y1 - y0);
    if (popup_visible_) OverlayPopupLocked(x0, y0, x1, y1);
  }
  shm_->seq++;
  uiproto::ShmUnlock(shm_);
}

void PipeBridge::OverlayPopupLocked(int cx0, int cy0, int cx1, int cy1) {
  if (!popup_visible_ || popup_.empty()) return;
  const int x0 = (std::max)({0, cx0, popup_rect_.x});
  const int y0 = (std::max)({0, cy0, popup_rect_.y});
  const int x1 = (std::min)({w_, cx1, popup_rect_.x + (std::min)(popup_rect_.width, popup_w_)});
  const int y1 = (std::min)({h_, cy1, popup_rect_.y + (std::min)(popup_rect_.height, popup_h_)});
  if (x1 <= x0 || y1 <= y0) return;
  uint8_t* dst = reinterpret_cast<uint8_t*>(uiproto::ShmPixels(shm_));
  for (int y = y0; y < y1; y++)
    memcpy(dst + (static_cast<size_t>(y) * w_ + x0) * 4,
           popup_.data() + (static_cast<size_t>(y - popup_rect_.y) * popup_w_ + (x0 - popup_rect_.x)) * 4,
           static_cast<size_t>(x1 - x0) * 4);
  uiproto::ShmAddDirty(shm_, x0, y0, x1 - x0, y1 - y0);
}

void PipeBridge::OnPopupShow(bool show) {
  popup_visible_ = show;
  if (!show) {
    popup_.clear();
    popup_.shrink_to_fit();
    if (gpu_mode_ && shm_) gpu_.HidePopup(shm_);
    if (browser_) browser_->GetHost()->Invalidate(PET_VIEW);  // repaint what the popup covered
  }
}

void PipeBridge::OnAcceleratedPaint(CefRenderHandler::PaintElementType type, const CefRenderHandler::RectList& dirty,
                                    const CefAcceleratedPaintInfo& info) {
  if (!shm_ || shm_->gpu_state == 2) return;
  bool ok;
  if (type == PET_POPUP) {
    const RECT at = {popup_rect_.x, popup_rect_.y, popup_rect_.x + popup_rect_.width,
                     popup_rect_.y + popup_rect_.height};
    ok = gpu_.OnPopup(info.shared_texture_handle, at, shm_);
  } else {
    ok = gpu_.OnView(info.shared_texture_handle, shm_,
                     [this](int w, int h, uint32_t gen, const std::string& n0, const std::string& n1) {
                       chan_.Send(uiproto::MsgWriter(uiproto::kGpuTextures)
                                      .i32(w).i32(h).u32(gen).str(n0).str(n1).finish());
                     });
  }
  if (!ok) {
    LogLine("[bridge] GPU path failed (%s): asking the game for software mode", gpu_.last_error().c_str());
    InterlockedExchange(&shm_->gpu_state, 2);
    return;
  }
  QueueMaskPoll();
}

void PipeBridge::QueueMaskPoll() {
  // The alpha mask of a frame is read back ~30 ms later (GPU done by then), so painting never waits for it.
  if (mask_poll_queued_ || !gpu_.mask_pending()) return;
  mask_poll_queued_ = true;
  CefPostDelayedTask(TID_UI, new FnTask([this] {
                       mask_poll_queued_ = false;
                       if (shm_) gpu_.PollMask(shm_, true);
                     }),
                     30);
}

void PipeBridge::OnPopupSize(const CefRect& rect) { popup_rect_ = rect; }

void PipeBridge::OnCursor(CefCursorHandle cursor, cef_cursor_type_t type, const CefCursorInfo* info) {
  // Stonehearth's CSS uses its own .cur files (arrow.cur, Finalhand.cur). An HCURSOR made in this process is
  // useless to the game, so custom cursors travel as pixels (once per distinct image) and the game builds them.
  uiproto::MsgWriter w(uiproto::kCursor);
  if (type == CT_CUSTOM && info && info->buffer && info->size.width > 0 && info->size.height > 0) {
    const size_t n = static_cast<size_t>(info->size.width) * info->size.height * 4;
    const uint8_t* px = static_cast<const uint8_t*>(info->buffer);
    uint64_t key = 1469598103934665603ull;  // FNV-1a over pixels + hotspot
    for (size_t i = 0; i < n; i++) key = (key ^ px[i]) * 1099511628211ull;
    key = (key ^ static_cast<uint32_t>(info->hotspot.x * 65536 + info->hotspot.y)) * 1099511628211ull;
    if (key == last_key_) return;
    last_key_ = key;
    last_idc_ = 0;
    const bool known = sent_keys_.count(key) != 0;
    sent_keys_.insert(key);
    w.u32(0).u64(key).i32(info->hotspot.x).i32(info->hotspot.y).i32(info->size.width).i32(info->size.height);
    w.str(known ? std::string() : std::string(reinterpret_cast<const char*>(px), n));
  } else {
    const uint32_t idc = CursorIdc(type);
    if (idc == last_idc_) return;
    last_idc_ = idc;
    last_key_ = 0;
    w.u32(idc).u64(0).i32(0).i32(0).i32(0).i32(0).str(std::string());
  }
  chan_.Send(w.finish());
}
