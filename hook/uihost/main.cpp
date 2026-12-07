// ShUiHost.exe: out-of-process Stonehearth UI host on CEF 156 (Chromium 156).
// Phase 1 (this file): standalone harness. Boots the real UI from the game's
// mods with FileBackend + PreviewWindow, no game needed.
//
//   ShUiHost.exe [--game-dir=<the Stonehearth folder>] [--mods=radiant,stonehearth,...]
//                (--game-dir default: three folders above this exe, the installed <game>\x64\stonehearth_expanded\uihost\ layout;
//                 no machine's path is compiled in: the release package's personal scan refuses one)
//                [--hidden] [--mod-dirs=dir1;dir2] [--mock=mock_calls.json] [--url=...]
//                [--size=1600x900] [--devtools-port=1339 (default 0: no DevTools)] [--frame-rate=30]
//                [--profile=engine|lowmem] [--screenshot=out.png --screenshot-after=20
//                [--exit-after-screenshot]] [--exit-after=60] [--mem-log-sec=10] [--log=file]
// Any Chromium switch on this command line is passed through to Chromium.
#include <windows.h>
#include <psapi.h>
#include <share.h>
#include <shellapi.h>
#include <tlhelp32.h>

#include <atomic>
#include <memory>
#include <cstdarg>
#include <cstdio>
#include <mutex>
#include <string>
#include <thread>

#include "file_backend.h"
#include "host_client.h"
#include "include/cef_command_line.h"
#include "include/cef_request_context.h"
#include "include/cef_values.h"
#include "include/cef_version.h"
#include "pipe_bridge.h"
#include "preview_window.h"
#include "vram.h"

namespace {

std::mutex g_log_mu;
FILE* g_log = nullptr;

std::wstring ExeDir() {
  wchar_t buf[MAX_PATH];
  GetModuleFileNameW(nullptr, buf, MAX_PATH);
  std::wstring p(buf);
  return p.substr(0, p.find_last_of(L"\\/"));
}

std::string Narrow(const std::wstring& w) {
  if (w.empty()) return std::string();
  int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
  std::string s(n, '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), s.data(), n, nullptr, nullptr);
  return s;
}

std::vector<std::wstring> Split(const std::wstring& s, wchar_t sep) {
  std::vector<std::wstring> out;
  size_t pos = 0;
  while (pos <= s.size()) {
    size_t e = s.find(sep, pos);
    if (e == std::wstring::npos) e = s.size();
    if (e > pos) out.push_back(s.substr(pos, e - pos));
    pos = e + 1;
  }
  return out;
}

// Memory of this process and every child (renderer, GPU, utility processes).
struct MemSample {
  int procs = 0;
  double private_mb = 0, ws_mb = 0, browser_private_mb = 0;
  std::string detail;
};

std::string ProcessType(DWORD pid) {
  // Read the --type= switch from the child's command line via its name is not
  // possible without NtQueryInformationProcess; report the pid only.
  return std::to_string(pid);
}

MemSample SampleMemory() {
  MemSample m;
  const DWORD self = GetCurrentProcessId();
  std::vector<DWORD> pids = {self};
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap != INVALID_HANDLE_VALUE) {
    PROCESSENTRY32W pe = {sizeof(pe)};
    for (BOOL ok = Process32FirstW(snap, &pe); ok; ok = Process32NextW(snap, &pe))
      if (pe.th32ParentProcessID == self) pids.push_back(pe.th32ProcessID);
    CloseHandle(snap);
  }
  for (DWORD pid : pids) {
    HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!h) continue;
    PROCESS_MEMORY_COUNTERS_EX pmc = {sizeof(pmc)};
    if (GetProcessMemoryInfo(h, reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&pmc), sizeof(pmc))) {
      const double priv = pmc.PrivateUsage / 1048576.0, ws = pmc.WorkingSetSize / 1048576.0;
      m.procs++;
      m.private_mb += priv;
      m.ws_mb += ws;
      if (pid == self) m.browser_private_mb = priv;
      char buf[64];
      snprintf(buf, sizeof(buf), " %s:%.0f/%.0f", pid == self ? "main" : ProcessType(pid).c_str(), priv, ws);
      m.detail += buf;
    }
    CloseHandle(h);
  }
  return m;
}

// CPU time (kernel + user, 100 ns units) of this process and every child, for /stonehearth_expanded/status.
uint64_t SampleCpu() {
  const DWORD self = GetCurrentProcessId();
  std::vector<DWORD> pids = {self};
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap != INVALID_HANDLE_VALUE) {
    PROCESSENTRY32W pe = {sizeof(pe)};
    for (BOOL ok = Process32FirstW(snap, &pe); ok; ok = Process32NextW(snap, &pe))
      if (pe.th32ParentProcessID == self) pids.push_back(pe.th32ProcessID);
    CloseHandle(snap);
  }
  uint64_t sum = 0;
  for (DWORD pid : pids) {
    HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!h) continue;
    FILETIME c, e, k, u;
    if (GetProcessTimes(h, &c, &e, &k, &u))
      sum += ((static_cast<uint64_t>(k.dwHighDateTime) << 32) | k.dwLowDateTime) +
             ((static_cast<uint64_t>(u.dwHighDateTime) << 32) | u.dwLowDateTime);
    CloseHandle(h);
  }
  return sum;
}

std::atomic<bool> g_mem_stop{false};

bool DeleteTree(const std::wstring& dir) {
  std::wstring dbl = dir + L'\0';
  SHFILEOPSTRUCTW op = {};
  op.wFunc = FO_DELETE;
  op.pFrom = dbl.c_str();
  op.fFlags = FOF_NO_UI;
  SHFileOperationW(&op);
  return GetFileAttributesW(dir.c_str()) == INVALID_FILE_ATTRIBUTES;
}

// %TEMP%\ShUiHost\<pid> folders of hosts that are no longer running.
void RemoveStaleProfiles(const std::wstring& parent) {
  WIN32_FIND_DATAW fd;
  HANDLE h = FindFirstFileW((parent + L"\\*").c_str(), &fd);
  if (h == INVALID_HANDLE_VALUE) return;
  do {
    if (!(fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) || fd.cFileName[0] == L'.') continue;
    const DWORD pid = static_cast<DWORD>(_wtoi(fd.cFileName));
    if (!pid || pid == GetCurrentProcessId()) continue;
    HANDLE p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    bool alive = false;
    if (p) {
      DWORD code = 0;
      alive = GetExitCodeProcess(p, &code) && code == STILL_ACTIVE;
      CloseHandle(p);
    }
    if (!alive) DeleteTree(parent + L"\\" + fd.cFileName);
  } while (FindNextFileW(h, &fd));
  FindClose(h);
}

}  // namespace

void LogLine(const char* fmt, ...) {
  char buf[4096];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  SYSTEMTIME t;
  GetLocalTime(&t);
  char line[4200];
  snprintf(line, sizeof(line), "%02d:%02d:%02d.%03d %s\n", t.wHour, t.wMinute, t.wSecond, t.wMilliseconds, buf);
  std::lock_guard<std::mutex> l(g_log_mu);
  if (g_log) {
    fputs(line, g_log);
    fflush(g_log);
  }
  OutputDebugStringA(line);
}

int APIENTRY wWinMain(HINSTANCE instance, HINSTANCE, LPWSTR, int) {
  CefMainArgs main_args(instance);

  CefRefPtr<CefCommandLine> cl = CefCommandLine::CreateCommandLine();
  cl->InitFromString(::GetCommandLineW());
  auto opt = [&](const char* name, const std::wstring& def) -> std::wstring {
    return cl->HasSwitch(name) ? cl->GetSwitchValue(name).ToWString() : def;
  };

  // Chromium switches. "engine" = what Stonehearth's Browser::OnBeforeCommandLineProcessing
  // adds for Chrome 54 (disable_browser_gpu=true); "lowmem" adds process/feature trimming.
  HostSwitches sw;
  const std::wstring profile = opt("profile", L"lowmem");
  // --gpu: GPU raster + shared-texture frames (ui_gpu_raster=1 in the game); otherwise software like Chrome 54.
  const bool gpu = cl->HasSwitch("gpu");
  if (!gpu) sw.flags = {"disable-gpu", "disable-gpu-compositing", "disable-gpu-rasterization"};
  if (profile == L"lowmem") {
    sw.flags.insert(sw.flags.end(), {"disable-extensions", "disable-component-update",
                                      "disable-background-networking", "disable-sync", "no-first-run",
                                      "disable-default-apps", "disable-spell-checking", "no-proxy-server",
                                      "in-process-gpu"});
    sw.values.push_back({"renderer-process-limit", "1"});
    sw.values.push_back({"disable-features",
                         "BackForwardCache,OptimizationHints,MediaRouter,Translate,AutofillServerCommunication,"
                         "CertificateTransparencyComponentUpdater,InterestFeedContentSuggestions,"
                         "SpareRendererForSitePerProcess,site-per-process,IsolateOrigins"});
    sw.values.push_back({"enable-features", "NetworkServiceInProcess2"});
  }
  // No network from the page (security review 2026-11-23, L4). Every http(s) request is answered by the game
  // (HostClient::GetResourceRequestHandler), but WebSockets (ws / wss) and WebRTC never pass a resource handler.
  // - host-resolver-rules: no name (nor address) resolves in this browser, so a WebSocket cannot connect anywhere.
  //   Nothing the UI shows needs it: the stock and ACE UI use no WebSocket / WebRTC / EventSource and open their web
  //   links through the game (Steam overlay or our open_url route), and every http(s) load is local anyway.
  // - WebRTC: no UDP without a proxy, and there is none (the request-context preference below, before the browser).
  // --allow-network (diagnostics only) leaves both out. Harness check: tools\uihost_startup_race_test.ps1 -Mode net.
  if (!cl->HasSwitch("allow-network")) {
    sw.values.push_back({"host-resolver-rules", "MAP * ~NOTFOUND"});
    sw.flags.push_back("no-proxy-server");
  }
  CefRefPtr<HostApp> app(new HostApp(sw));

  // Sub-processes (renderer, gpu, utility) return here.
  const int sub = CefExecuteProcess(main_args, app.get(), nullptr);
  if (sub >= 0) return sub;

  const std::wstring exe_dir = ExeDir();
  const std::wstring log_path = opt("log", exe_dir + L"\\shuihost.log");
  g_log = _wfsopen(log_path.c_str(), L"w", _SH_DENYNO);  // readable while running
  LogLine("[host] ShUiHost (CEF %s) profile=%ls%s pid=%lu, network %s", CEF_VERSION, profile.c_str(), gpu ? " gpu" : "",
          GetCurrentProcessId(), cl->HasSwitch("allow-network") ? "ALLOWED (--allow-network)" : "off (no name resolves, WebRTC without UDP)");

  int width = 1600, height = 900;
  swscanf_s(opt("size", L"1600x900").c_str(), L"%dx%d", &width, &height);
  // No --devtools-port = no DevTools (until beta 3 it was 1339; the game always passes the port, the harness tools too).
  const int devtools_port = _wtoi(opt("devtools-port", L"0").c_str());
  const int frame_rate = _wtoi(opt("frame-rate", L"30").c_str());
  // Bridge mode: connect to the game first (it waits for us), then start Chromium.
  std::unique_ptr<PipeBridge> bridge;
  if (cl->HasSwitch("pipe")) {
    bridge = std::make_unique<PipeBridge>();
    std::string cerr;
    if (!bridge->Connect(opt("pipe", L""), opt("shm", L""), width, height,
                         static_cast<DWORD>(_wtoi(opt("parent-pid", L"0").c_str())), &cerr)) {
      LogLine("[host] bridge connect failed: %s", cerr.c_str());
      return 3;
    }
    LogLine("[host] bridge connected (%dx%d)", width, height);
  }
  // The game navigates itself (IBrowser::Navigate); the harness opens the UI directly.
  const std::wstring url = opt("url", bridge ? L"about:blank" : L"http://radiant/stonehearth/ui/root/index.html");

  wchar_t tmp[MAX_PATH];
  GetTempPathW(MAX_PATH, tmp);
  const std::wstring cache_root =
      opt("cache-root", std::wstring(tmp) + L"ShUiHost\\" + std::to_wstring(GetCurrentProcessId()));
  if (!cl->HasSwitch("cache-root")) RemoveStaleProfiles(std::wstring(tmp) + L"ShUiHost");

  CefSettings settings;
  settings.no_sandbox = true;
  settings.windowless_rendering_enabled = true;
  settings.multi_threaded_message_loop = false;
  // DevTools (an unauthenticated CDP endpoint on 127.0.0.1): only when asked for. The game passes 0 for players
  // (features ui_devtools, pre-beta review item 7); dev runs and the harness pass a port.
  if (devtools_port > 0) settings.remote_debugging_port = devtools_port;
  else LogLine("[host] DevTools off");
  settings.background_color = 0;  // transparent: the UI is drawn over the 3D view
  settings.log_severity = LOGSEVERITY_WARNING;
  CefString(&settings.log_file) = exe_dir + L"\\cef.log";
  CefString(&settings.root_cache_path) = cache_root;  // cache_path empty = in-memory profile
  CefString(&settings.locale) = "en-US";
  if (bridge && cl->HasSwitch("test-init-fail")) {  // bridge_test --readytest: the game must not commit to this host
    LogLine("[host] --test-init-fail: exiting as if CefInitialize had failed");
    return 1;
  }
  if (!CefInitialize(main_args, settings, app.get(), nullptr)) {
    LogLine("[host] CefInitialize failed");
    return 1;
  }

  // Two modes: bridge (--pipe: started by the game's hook, the game answers requests and shows the frames)
  // or the standalone harness (game files + mock calls + preview window).
  Backend* backend = nullptr;
  FrameSink* sink = nullptr;
  HWND parent_hwnd = nullptr;
  std::string err;
  FileBackend files;
  PreviewWindow preview;
  if (bridge) {
    if (gpu) bridge->EnableGpu();
    // bridge_test --navtest: skip the Nth navigation's LoadURL, as Chromium lost one in a player's log (beta 2 U2)
    if (cl->HasSwitch("test-drop-navigate")) {  // N or N,M,...
      std::set<int> drop;
      const std::wstring v = opt("test-drop-navigate", L"");
      for (size_t p = 0; p < v.size();) {
        size_t c = v.find(L',', p);
        if (c == std::wstring::npos) c = v.size();
        if (const int n = _wtoi(v.substr(p, c - p).c_str())) drop.insert(n);
        p = c + 1;
      }
      bridge->SetTestDropNavigate(drop);
    }
    bridge->host_ram_mb = [] { return SampleMemory().private_mb; };
    bridge->host_cpu_100ns = [] { return SampleCpu(); };
    bridge->Start();
    backend = bridge.get();
    sink = bridge.get();
  } else {
    FileBackend::Options fo;
    // default: the installed layout <game>\x64\stonehearth_expanded\uihost\ShUiHost.exe -> <game> (dev runs pass --game-dir)
    wchar_t game_def[MAX_PATH] = L"";
    if (!GetFullPathNameW((exe_dir + L"\\..\\..\\..").c_str(), MAX_PATH, game_def, nullptr)) game_def[0] = 0;
    fo.game_dir = opt("game-dir", game_def);
    for (const auto& m : Split(opt("mods", L"radiant,stonehearth,northern_alliance,rayyas_children"), L','))
      fo.mods.push_back(Narrow(m));
    fo.extra_mod_dirs = Split(opt("mod-dirs", L""), L';');
    fo.mock_file = opt("mock", exe_dir + L"\\mock_calls.json");
    if (!files.Init(fo, &err)) {
      LogLine("[host] backend init failed: %s", err.c_str());
      CefShutdown();
      return 2;
    }
    preview.Create(width, height, L"ShUiHost (CEF 156) - " + url, !cl->HasSwitch("hidden"));
    LogLine("[host] preview window ready");
    if (cl->HasSwitch("screenshot"))
      preview.ScheduleScreenshot(opt("screenshot", L""), _wtoi(opt("screenshot-after", L"20").c_str()) * 1000,
                                 cl->HasSwitch("exit-after-screenshot"));
    if (cl->HasSwitch("exit-after")) preview.ScheduleExit(_wtoi(opt("exit-after", L"60").c_str()) * 1000);
    backend = &files;
    sink = &preview;
    parent_hwnd = preview.hwnd();
  }

  // Memory monitor (the user's top priority is RAM): every N s, host + children.
  const int mem_sec = _wtoi(opt("mem-log-sec", L"10").c_str());
  std::thread mem_thread;
  if (mem_sec > 0) {
    mem_thread = std::thread([mem_sec] {
      int waited = 0;
      while (!g_mem_stop) {
        Sleep(200);
        waited += 200;
        if (waited < mem_sec * 1000) continue;
        waited = 0;
        MemSample m = SampleMemory();
        const VramInfo v = QueryProcessVram();  // this (browser) process; with --in-process-gpu that's all GPU work
        LogLine("[mem] procs=%d private=%.1f MB ws=%.1f MB vram=%.1f MB (+%.1f MB shared) (private/ws per pid:%s)",
                m.procs, m.private_mb, m.ws_mb, v.local_mb, v.nonlocal_mb, m.detail.c_str());
      }
    });
  }

  // WebRTC: no UDP except through a proxy (there is none), so no STUN / peer packets leave (security review L4). The
  // command-line switch force-webrtc-ip-handling-policy did nothing here (harness -Mode net: 5 STUN packets); this
  // request-context preference is what the browser reads (net run: 0 packets, no candidates). Set before the browser
  // exists, on this (UI) thread. (webrtc.nonproxied_udp_enabled / multiple_routes_enabled are not registered in CEF.)
  if (!cl->HasSwitch("allow-network")) {
    CefRefPtr<CefRequestContext> rc = CefRequestContext::GetGlobalContext();
    CefRefPtr<CefValue> v = CefValue::Create();
    v->SetString("disable_non_proxied_udp");
    CefString err;
    const bool ok = rc && rc->SetPreference("webrtc.ip_handling_policy", v, err);
    LogLine("[host] network: WebRTC ip handling policy %s%s", ok ? "disable_non_proxied_udp" : "NOT SET: ",
            ok ? "" : err.ToString().c_str());
  }

  CefRefPtr<HostClient> client(new HostClient(backend, sink));
  CefWindowInfo wi;
  wi.SetAsWindowless(parent_hwnd);
  wi.shared_texture_enabled = gpu && bridge ? 1 : 0;  // frames as D3D11 shared textures (OnAcceleratedPaint)
  CefBrowserSettings bs;
  bs.windowless_frame_rate = frame_rate;
  bs.background_color = 0;
  LogLine("[host] creating browser");
  CefBrowserHost::CreateBrowser(wi, client.get(), url, bs, nullptr, nullptr);
  LogLine("[host] browser requested: %ls (%dx%d, %d fps, devtools http://127.0.0.1:%d)", url.c_str(), width,
          height, frame_rate, devtools_port);

  CefRunMessageLoop();

  MemSample m = SampleMemory();
  LogLine("[mem] at exit: procs=%d private=%.1f MB ws=%.1f MB", m.procs, m.private_mb, m.ws_mb);
  g_mem_stop = true;
  if (mem_thread.joinable()) mem_thread.join();
  backend->Shutdown();
  client = nullptr;
  LogLine("[host] CefShutdown");
  CefShutdown();
  LogLine("[host] CefShutdown done");
  // The profile folder is throw-away (in-memory profile). One quick try now (exit must be fast: the game
  // waits for us); whatever is still locked is removed by the next start (RemoveStaleProfiles).
  const bool removed = DeleteTree(cache_root);
  LogLine("[host] exit (profile folder %s)", removed ? "removed" : "left for the next start");
  if (g_log) fclose(g_log);
  return 0;
}
