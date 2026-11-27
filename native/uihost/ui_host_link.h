// Game side of the ShUiHost bridge, independent of the engine ABI (header-only, no CEF).
// Used by stonehearth_expanded.dll (native/hook/ui_remote.h adapts it to radiant::chromium::IBrowser) and by the
// bridge test program (native/uihost/test/bridge_test.cpp).
//
// Owns: the pipe server, the shared frame section, the ShUiHost.exe process (in a kill-on-close job).
#pragma once
#include <windows.h>
#include <sddl.h>

#include <atomic>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "ui_protocol.h"

#pragma comment(lib, "advapi32.lib")  // owner-only security descriptor (token user, SDDL)

class UiHostLink {
 public:
  struct Request {
    uint64_t id;
    std::string method, url, path, query, body;
  };
  // Called on the link's reader thread.
  std::function<void(Request&&)> on_request;
  struct Cursor {
    uint32_t idc;      // IDC_* id, 0 = custom image below
    uint64_t key;      // custom: content hash (pixels empty = "you have this one already")
    int32_t hot_x, hot_y, w, h;
    std::string bgra;  // premultiplied BGRA, w*h*4
  };
  std::function<void(Cursor&&)> on_cursor;
  // GPU mode: the host (re)created its shared textures (w, h, generation, name0, name1).
  std::function<void(int, int, uint32_t, const std::string&, const std::string&)> on_gpu_textures;
  std::function<void()> on_ready;
  // Main-frame load finished (ok, http status or net error, url); host protocol 2+.
  std::function<void(bool, int, const std::string&)> on_loaded;
  // The host's page process kept crashing after its 3 reloads (crash count); the host shows nothing from now on.
  std::function<void(uint32_t)> on_gave_up;
  std::function<void()> on_disconnect;
  std::function<void(const char*)> log = [](const char*) {};
  std::wstring extra_args;  // appended to the ShUiHost command line (e.g. a separate --log= for tests)

  ~UiHostLink() {
    Shutdown();
    if (sd_) LocalFree(sd_);
  }

  // Creates the pipe and the first frame section, starts ShUiHost.exe and waits until it connects.
  // devtools_port <= 0: no DevTools endpoint in the host.
  bool Start(const std::wstring& host_exe, int w, int h, int devtools_port, DWORD connect_timeout_ms) {
    static std::atomic<int> instance{0};
    const int n = ++instance;
    wchar_t name[96];
    swprintf_s(name, L"\\\\.\\pipe\\shuihost_%lu_%d", GetCurrentProcessId(), n);
    pipe_name_ = name;
    swprintf_s(name, L"Local\\shuihost_%lu_%d", GetCurrentProcessId(), n);
    shm_base_ = name;
    if (!MakeOwnerOnlySecurity()) log("owner-only security descriptor not available: pipe and frames use the defaults");
    ready_evt_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    HANDLE pipe = CreateNamedPipeW(pipe_name_.c_str(), PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED | FILE_FLAG_FIRST_PIPE_INSTANCE,
                                   PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS, 1,
                                   1 << 20, 1 << 20, 0, sd_ ? &sa_ : nullptr);
    if (pipe == INVALID_HANDLE_VALUE) return Fail("CreateNamedPipe failed");
    chan_.Attach(pipe);
    if (!CreateShm(w, h)) return Fail("cannot create the frame section");

    std::wstring cmd = L"\"" + host_exe + L"\" --pipe=" + pipe_name_ + L" --shm=" + shm_name_ +
                       L" --size=" + std::to_wstring(w) + L"x" + std::to_wstring(h) +
                       L" --devtools-port=" + std::to_wstring(devtools_port) +
                       L" --parent-pid=" + std::to_wstring(GetCurrentProcessId()) + extra_args;
    const std::wstring dir = host_exe.substr(0, host_exe.find_last_of(L"\\/"));
    job_ = CreateJobObjectW(nullptr, nullptr);
    if (job_) {
      JOBOBJECT_EXTENDED_LIMIT_INFORMATION li = {};
      li.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
      SetInformationJobObject(job_, JobObjectExtendedLimitInformation, &li, sizeof(li));
    }
    STARTUPINFOW si = {sizeof(si)};
    PROCESS_INFORMATION pi = {};
    if (!CreateProcessW(host_exe.c_str(), cmd.data(), nullptr, nullptr, FALSE, CREATE_SUSPENDED, nullptr,
                        dir.c_str(), &si, &pi))
      return Fail("cannot start ShUiHost.exe");
    if (job_) AssignProcessToJobObject(job_, pi.hProcess);  // dies with the game, even on a crash
    ResumeThread(pi.hThread);
    CloseHandle(pi.hThread);
    process_ = pi.hProcess;

    // Wait for the host to connect (it connects before starting Chromium).
    OVERLAPPED ov = {};
    ov.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    bool connected = ConnectNamedPipe(pipe, &ov) != 0 || GetLastError() == ERROR_PIPE_CONNECTED;
    if (!connected && GetLastError() == ERROR_IO_PENDING) {
      HANDLE waits[2] = {ov.hEvent, process_};
      const DWORD r = WaitForMultipleObjects(2, waits, FALSE, connect_timeout_ms);
      DWORD dummy;
      connected = r == WAIT_OBJECT_0 && GetOverlappedResult(pipe, &ov, &dummy, FALSE);
      if (r == WAIT_OBJECT_0 + 1) exited_early_ = true;
      if (!connected) {
        CancelIoEx(pipe, &ov);
        GetOverlappedResult(pipe, &ov, &dummy, TRUE);  // the cancelled connect is done with |ov| before it goes
      }
    }
    CloseHandle(ov.hEvent);
    if (!connected && exited_early_) {
      char buf[96];
      sprintf_s(buf, "ShUiHost.exe exited before it connected (exit code 0x%lX)", host_exit_code());
      return Fail(buf);
    }
    if (!connected) return Fail("ShUiHost.exe did not connect in time");
    // Only the ShUiHost.exe started here may be on the other end (pre-beta review item 7).
    ULONG client = 0;
    if (!GetNamedPipeClientProcessId(pipe, &client) || client != GetProcessId(process_)) {
      char buf[128];
      sprintf_s(buf, "pipe client is pid %lu, not the ShUiHost.exe started here (pid %lu): refused", client,
                GetProcessId(process_));
      return Fail(buf);
    }
    reader_ = std::thread([this] { ReaderLoop(); });
    return true;
  }

  // After Start: waits until Chromium is up in the host (kReady: CefInitialize done, browser created) and its first page
  // (the about:blank it starts with) has loaded, i.e. the page process starts too. The game commits to the Modern
  // engine only then (pre-beta review item 1); before, a host that connected but then failed meant no UI at all.
  enum class Ready { kOk, kTimeout, kExited, kGaveUp };
  Ready WaitReady(DWORD timeout_ms) {
    if (!process_ || !ready_evt_) return Ready::kExited;
    HANDLE waits[2] = {ready_evt_, process_};
    WaitForMultipleObjects(2, waits, FALSE, timeout_ms);
    if (gave_up_) return Ready::kGaveUp;
    if (Settled()) return Ready::kOk;
    if (disconnected_ || WaitForSingleObject(process_, 0) == WAIT_OBJECT_0) return Ready::kExited;
    return Ready::kTimeout;
  }
  uint32_t host_version() const { return host_version_; }
  bool exited_early() const { return exited_early_; }  // Start failed because the host process ended first
  DWORD host_exit_code() const {                        // (until Shutdown; STILL_ACTIVE while it runs)
    DWORD code = 0;
    return process_ && GetExitCodeProcess(process_, &code) ? code : 0;
  }
  // Ends the host process (a host stuck holding the frame lock); the reader thread then reports the disconnect.
  void TerminateHost() {
    if (process_) TerminateProcess(process_, 1);
  }
  // Frames skipped in a row because the host did not release the frame lock in time (game thread).
  int lock_timeouts() const { return lock_timeouts_; }

  // Engine-thread calls --------------------------------------------------------------------------------
  void Navigate(const std::string& url) { Send(uiproto::MsgWriter(uiproto::kNavigate).str(url).finish()); }
  void Input(UINT msg, WPARAM wp, LPARAM lp) {
    Send(uiproto::MsgWriter(uiproto::kInput)
             .u32(msg).u64(static_cast<uint64_t>(wp)).i64(static_cast<int64_t>(lp))
             .u32(uiproto::CaptureKeyState()).u32(static_cast<uint32_t>(GetMessageTime()))
             .finish());
  }
  void ZoomToFit(bool on) { Send(uiproto::MsgWriter(uiproto::kZoomToFit).u8(on ? 1 : 0).finish()); }
  void Invalidate() { Send(uiproto::MsgWriter(uiproto::kInvalidate).finish()); }
  void Respond(uint64_t id, int status, const std::string& mime,
               const std::vector<std::pair<std::string, std::string>>& headers, const std::string& body) {
    uiproto::MsgWriter w(uiproto::kResponse);
    w.u64(id).i32(status).str(mime).u32(static_cast<uint32_t>(headers.size()));
    for (const auto& kv : headers) w.str(kv.first).str(kv.second);
    w.str(body);
    Send(w.finish());
  }
  // New frame section for the new size; the old one stays mapped until the next resize (the host may still
  // be writing a stale paint into it).
  bool Resize(int w, int h) {
    if (w <= 0 || h <= 0 || (w == w_ && h == h_)) return true;
    HANDLE old_map = map_;
    uiproto::ShmHeader* old = shm_;
    if (!CreateShm(w, h)) return false;
    ReleaseOld();
    old_map_ = old_map;
    old_shm_ = old;
    Send(uiproto::MsgWriter(uiproto::kResize).i32(w).i32(h).str(std::string(shm_name_.begin(), shm_name_.end())).finish());
    return true;
  }

  // Calls fn(width, height, rects, count, pixels) under the frame lock if the host painted since the last call.
  // count == 0 never happens; a whole-frame update comes as one rect. The lock wait is bounded (kFrameLockMs): a
  // host that died in the middle of a paint costs a skipped frame, not a hung game.
  static constexpr DWORD kFrameLockMs = 50;
  template <class F>
  bool ConsumeFrame(F&& fn) {
    uiproto::ShmHeader* s = shm_;
    if (!s || s->seq == last_seq_) return false;
    if (!uiproto::ShmTryLock(s, kFrameLockMs)) {
      if (lock_timeouts_++ == 0) log("ShUiHost did not release the frame lock within 50 ms: frame skipped (host stuck or gone)");
      return false;
    }
    if (lock_timeouts_) {
      char buf[96];
      sprintf_s(buf, "frame lock free again after %d skipped frames", lock_timeouts_);
      log(buf);
      lock_timeouts_ = 0;
    }
    last_seq_ = s->seq;
    uiproto::ShmRect full = {0, 0, s->width, s->height};
    const uiproto::ShmRect* rects = s->dirty;
    uint32_t count = s->dirty_count;
    if (count > uiproto::kMaxDirty) {
      rects = &full;
      count = 1;
    }
    if (count) fn(s->width, s->height, rects, count, uiproto::ShmPixels(s));
    s->dirty_count = 0;
    uiproto::ShmUnlock(s);
    return count != 0;
  }

  // Alpha test, no lock (like the engine's HasContentAt). GPU mode: the host's half-resolution alpha mask.
  bool HasContentAt(int x, int y) const {
    uiproto::ShmHeader* s = shm_;
    if (!s || x < 0 || y < 0 || x >= s->width || y >= s->height) return false;
    if (s->gpu_state == 1) {
      if (s->mask_seq == 0) return false;
      return uiproto::ShmMask(s)[static_cast<size_t>(y / 2) * s->mask_w + x / 2] != 0;
    }
    return (uiproto::ShmPixels(s)[static_cast<size_t>(y) * s->width + x] >> 24) != 0;
  }
  uiproto::ShmHeader* shm() const { return shm_; }  // the current frame section (game thread)

  // A cursor owned by the calling process from a custom cursor image (premultiplied BGRA -> straight alpha,
  // which is what Windows expects for 32-bit icons/cursors). Caller destroys it with DestroyCursor.
  static HCURSOR MakeCursor(const Cursor& c) {
    if (c.w <= 0 || c.h <= 0 || c.bgra.size() < static_cast<size_t>(c.w) * c.h * 4) return nullptr;
    BITMAPV5HEADER bi = {};
    bi.bV5Size = sizeof(bi);
    bi.bV5Width = c.w;
    bi.bV5Height = -c.h;
    bi.bV5Planes = 1;
    bi.bV5BitCount = 32;
    bi.bV5Compression = BI_BITFIELDS;
    bi.bV5RedMask = 0x00FF0000;
    bi.bV5GreenMask = 0x0000FF00;
    bi.bV5BlueMask = 0x000000FF;
    bi.bV5AlphaMask = 0xFF000000;
    void* bits = nullptr;
    HDC dc = GetDC(nullptr);
    HBITMAP color = CreateDIBSection(dc, reinterpret_cast<BITMAPINFO*>(&bi), DIB_RGB_COLORS, &bits, nullptr, 0);
    ReleaseDC(nullptr, dc);
    if (!color) return nullptr;
    const uint8_t* s = reinterpret_cast<const uint8_t*>(c.bgra.data());
    uint8_t* d = static_cast<uint8_t*>(bits);
    for (size_t i = 0, n = static_cast<size_t>(c.w) * c.h; i < n; i++) {
      const uint32_t a = s[i * 4 + 3];
      for (int k = 0; k < 3; k++) d[i * 4 + k] = static_cast<uint8_t>(a ? (s[i * 4 + k] * 255u + a / 2) / a > 255 ? 255 : (s[i * 4 + k] * 255u + a / 2) / a : 0);
      d[i * 4 + 3] = static_cast<uint8_t>(a);
    }
    std::vector<uint8_t> zeros(static_cast<size_t>((c.w + 15) / 16) * 2 * c.h, 0);
    HBITMAP mask = CreateBitmap(c.w, c.h, 1, 1, zeros.data());
    ICONINFO ii = {};
    ii.fIcon = FALSE;
    ii.xHotspot = static_cast<DWORD>(c.hot_x);
    ii.yHotspot = static_cast<DWORD>(c.hot_y);
    ii.hbmMask = mask;
    ii.hbmColor = color;
    HCURSOR h = reinterpret_cast<HCURSOR>(CreateIconIndirect(&ii));
    DeleteObject(color);
    DeleteObject(mask);
    return h;
  }

  bool connected() const { return reader_.joinable() && !chan_.broken() && !disconnected_; }
  DWORD host_pid() const { return process_ ? GetProcessId(process_) : 0; }

  void Shutdown() {
    if (shut_.exchange(true)) return;
    if (chan_.handle() != INVALID_HANDLE_VALUE && !chan_.broken()) Send(uiproto::MsgWriter(uiproto::kShutdown).finish());
    if (process_) {
      if (WaitForSingleObject(process_, 3000) != WAIT_OBJECT_0) TerminateProcess(process_, 1);
    }
    if (chan_.handle() != INVALID_HANDLE_VALUE) CancelIoEx(chan_.handle(), nullptr);
    // (the reader thread never runs this: whoever drops the last reference has already shut the link down, see
    // ~RemoteBrowser / RemoteBrowser::RestartHost, so the join below never waits for itself)
    if (reader_.joinable()) reader_.join();
    chan_.Close();  // under the writer lock: a late Respond from an engine thread sees a closed channel, not a dead handle
    ReleaseOld();
    if (shm_) UnmapViewOfFile(shm_);
    if (map_) CloseHandle(map_);
    shm_ = nullptr;
    map_ = nullptr;
    if (process_) CloseHandle(process_);
    process_ = nullptr;
    if (job_) CloseHandle(job_);
    job_ = nullptr;
    if (ready_evt_) CloseHandle(ready_evt_);
    ready_evt_ = nullptr;
  }

 private:
  bool Fail(const char* why) {
    log(why);
    Shutdown();
    return false;
  }
  void Send(const std::string& msg) { chan_.Send(msg); }

  // Access for this Windows user only (pre-beta review item 7): no other account or service on the PC can open the
  // pipe (connect in place of ShUiHost, or send it pages to load) or the frame sections.
  bool MakeOwnerOnlySecurity() {
    if (sd_) return true;
    HANDLE tok = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &tok)) return false;
    DWORD n = 0;
    GetTokenInformation(tok, TokenUser, nullptr, 0, &n);
    std::vector<uint8_t> buf(n ? n : 1);
    const bool ok = n && GetTokenInformation(tok, TokenUser, buf.data(), n, &n);
    CloseHandle(tok);
    wchar_t* sid = nullptr;
    if (!ok || !ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(buf.data())->User.Sid, &sid)) return false;
    const std::wstring sddl = std::wstring(L"D:P(A;;GA;;;") + sid + L")";  // protected DACL: one allow-all entry
    LocalFree(sid);
    PSECURITY_DESCRIPTOR sd = nullptr;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl.c_str(), SDDL_REVISION_1, &sd, nullptr)) return false;
    sd_ = sd;
    sa_.nLength = sizeof(sa_);
    sa_.lpSecurityDescriptor = sd_;
    sa_.bInheritHandle = FALSE;
    return true;
  }

  bool Settled() const { return ready_ && (loads_ok_ > 0 || host_version_ < 2); }  // (a v1 host sends no kLoaded)

  bool CreateShm(int w, int h) {
    const size_t bytes = uiproto::ShmBytes(w, h);
    std::wstring name = shm_base_ + L"_" + std::to_wstring(++shm_gen_);
    HANDLE m = CreateFileMappingW(INVALID_HANDLE_VALUE, sd_ ? &sa_ : nullptr, PAGE_READWRITE,
                                  static_cast<DWORD>(bytes >> 32), static_cast<DWORD>(bytes), name.c_str());
    if (!m) return false;
    auto* s = static_cast<uiproto::ShmHeader*>(MapViewOfFile(m, FILE_MAP_READ | FILE_MAP_WRITE, 0, 0, 0));
    if (!s) {
      CloseHandle(m);
      return false;
    }
    s->magic = uiproto::kShmMagic;
    s->version = uiproto::kVersion;
    s->width = w;
    s->height = h;
    s->mask_w = uiproto::MaskDim(w);
    s->mask_h = uiproto::MaskDim(h);
    map_ = m;
    shm_ = s;
    shm_name_ = name;
    w_ = w;
    h_ = h;
    last_seq_ = 0;
    return true;
  }
  void ReleaseOld() {
    if (old_shm_) UnmapViewOfFile(old_shm_);
    if (old_map_) CloseHandle(old_map_);
    old_shm_ = nullptr;
    old_map_ = nullptr;
  }

  void ReaderLoop() {
    uint16_t type;
    std::string payload;
    while (chan_.Receive(&type, &payload)) {
      uiproto::MsgReader r(payload.data(), payload.size());
      if (type == uiproto::kRequest) {
        Request q;
        q.id = r.u64();
        q.method = r.str();
        q.url = r.str();
        q.path = r.str();
        q.query = r.str();
        q.body = r.str();
        if (r.ok() && on_request) on_request(std::move(q));
      } else if (type == uiproto::kCursor) {
        Cursor c;
        c.idc = r.u32();
        c.key = r.u64();
        c.hot_x = r.i32();
        c.hot_y = r.i32();
        c.w = r.i32();
        c.h = r.i32();
        c.bgra = r.str();
        if (r.ok() && on_cursor) on_cursor(std::move(c));
      } else if (type == uiproto::kGpuTextures) {
        const int w = r.i32(), h = r.i32();
        const uint32_t gen = r.u32();
        const std::string n0 = r.str(), n1 = r.str();
        char buf[200];
        sprintf_s(buf, "GPU textures %dx%d generation %u: %s, %s", w, h, gen, n0.c_str(), n1.c_str());
        log(buf);
        if (r.ok() && on_gpu_textures) on_gpu_textures(w, h, gen, n0, n1);
      } else if (type == uiproto::kReady) {
        char buf[96];
        const uint32_t ver = r.u32(), pid = r.u32();  // (argument evaluation order is unspecified)
        sprintf_s(buf, "ShUiHost ready (protocol %u, pid %u)", ver, pid);
        log(buf);
        host_version_ = ver;
        ready_ = true;
        if (Settled()) SetEvent(ready_evt_);
        if (on_ready) on_ready();
      } else if (type == uiproto::kLoaded) {
        const bool ok = r.u8() != 0;
        const int32_t code = r.i32();
        const std::string url = r.str();
        if (!r.ok()) continue;
        if (ok) loads_ok_++;
        char buf[300];
        sprintf_s(buf, "ShUiHost page %s: %.200s (%s %d)", ok ? "loaded" : "FAILED to load", url.c_str(),
                  ok ? "status" : "net error", code);
        log(buf);
        if (Settled()) SetEvent(ready_evt_);
        if (on_loaded) on_loaded(ok, code, url);
      } else if (type == uiproto::kGaveUp) {
        const uint32_t crashes = r.u32();
        char buf[128];
        sprintf_s(buf, "ShUiHost gave up: its page process crashed %u times (3 reloads used)", crashes);
        log(buf);
        gave_up_ = true;
        SetEvent(ready_evt_);
        if (on_gave_up) on_gave_up(crashes);
      }
    }
    disconnected_ = true;
    SetEvent(ready_evt_);  // WaitReady: no need to wait for the process to end as well
    if (!shut_) {
      log("ShUiHost pipe closed (host exited or crashed)");
      if (on_disconnect) on_disconnect();
    }
  }

  uiproto::PipeChannel chan_;
  std::wstring pipe_name_, shm_base_, shm_name_;
  int shm_gen_ = 0;
  HANDLE map_ = nullptr, old_map_ = nullptr;
  uiproto::ShmHeader* volatile shm_ = nullptr;
  uiproto::ShmHeader* old_shm_ = nullptr;
  int w_ = 0, h_ = 0;
  LONG64 last_seq_ = 0;
  HANDLE process_ = nullptr, job_ = nullptr;
  std::thread reader_;
  std::atomic<bool> shut_{false};
  std::atomic<bool> disconnected_{false};
  PSECURITY_DESCRIPTOR sd_ = nullptr;  // owner-only (MakeOwnerOnlySecurity); null = Windows defaults
  SECURITY_ATTRIBUTES sa_ = {};
  HANDLE ready_evt_ = nullptr;         // manual reset: ready + first page loaded, gave up, or disconnected
  std::atomic<bool> ready_{false}, gave_up_{false};
  std::atomic<uint32_t> host_version_{0};
  std::atomic<int> loads_ok_{0};
  int lock_timeouts_ = 0;              // game thread (ConsumeFrame)
  bool exited_early_ = false;          // Start: the host process ended before it connected
};
