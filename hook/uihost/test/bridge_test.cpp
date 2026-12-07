// bridge_test.exe: a stand-in for the game on the ShUiHost bridge (phase 2), without the engine.
// Uses the same game-side code as the hook (ui_host_link.h): starts ShUiHost.exe, serves a test page and
// echo calls over the pipe, shows the shared-memory frames over a background, forwards input like the
// engine does (raw Win32 messages; SetCapture on button down).
//   bridge_test.exe [--host=<ShUiHost.exe>] [--size=1280x720] [--shot=<png> --shot-after=<s>] [--exit-after=<s>]
//                   [--auto]   (auto: clicks the button, opens the dropdown, types text, then screenshots)
//                   [--linktest]  (row 48, play test 2026-11-22: plain / middle / Ctrl / Shift click on an <a href="#">
//                                  button like the game's; PASS = the page loaded once and every click reached it;
//                                  exit code 0 PASS, 2 FAIL)
//   Pre-beta review cases (exit code 0 PASS, 2 FAIL):
//                   [--readytest] (item 1) a host that exits after connecting, before Chromium is up (--test-init-fail,
//                                 as if CefInitialize failed): WaitReady says "exited" within 5 s; then a normal host
//                                 (DevTools off): WaitReady says "ok" (Chromium up, about:blank loaded)
//                   [--killtest]  (item 2) the host is killed while it holds the frame lock (held here for it, then
//                                 TerminateProcess): ConsumeFrame returns within 200 ms, the message loop keeps running,
//                                 the disconnect is reported
//                   [--popuptest] (item 5) window.open and an <a target=_blank>: no second page, no second "ready",
//                                 window.open returns null, a later click still reaches the page
//                   [--gaveuptest] (item 1) the host's page process is killed 4 times: after its 3 reloads the host
//                                 reports kGaveUp
//                   [--navtest]   (beta 2 feedback U2: no loading screen after Continue) the game's empty.html ->
//                                 loading.html pair, empty.html answered 1.3 s late like a busy game: round 1 with the
//                                 loading.html navigation dropped in the host (--test-drop-navigate=3, as Chromium lost
//                                 it in a player's log), round 2 with loading.html sent right after empty.html's
//                                 answer, round 3 (GitHub #2, black screen after Load Game) with the loading.html
//                                 navigation dropped while the browser stays "loading" (busy.html opens a frame
//                                 that is never answered): the host stops that after 3 s and loads loading.html;
//                                 PASS = loading.html is the last page loaded after each round
//                   [--hovertest] (1.1 item 20: ACE market tooltips stay open while scrolling) the pointer rests on a
//                                 row of a scrollable list, the wheel scrolls the list under it: PASS = the row under
//                                 the pointer before gets its mouseleave and the one under it after its mouseenter
//                                 (Chrome 54 sends them with a mouse move after scrolling; tooltips close on them)
#include <windows.h>
#include <tlhelp32.h>
#include <wincodec.h>

#include <cstdio>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "../ui_gpu_receiver.h"
#include "../ui_host_link.h"

namespace {
UiHostLink g_link;
HWND g_hwnd;
int g_w = 1280, g_h = 720;
HDC g_memdc;
HBITMAP g_dib;
HGDIOBJ g_old;
uint8_t* g_bits;
HCURSOR g_cursor;
std::wstring g_shot;
std::wstring g_dir;
bool g_auto = false;
bool g_linktest = false;
int g_page_loads = 0;      // requests for /test/index.html (1 = never reloaded)
int g_link_events = 0;     // click / auxclick reports from the page's link
int g_exit_code = 0;
// pre-beta review cases
bool g_killtest = false, g_popuptest = false, g_gaveuptest = false;
// --hovertest
bool g_hovertest = false;
std::mutex g_hover_mu;
std::vector<std::string> g_hover_events;  // "enter N" / "leave N" in order (link reader thread)
size_t g_hover_wheel_at = 0;               // g_hover_events.size() when the wheel turned
int g_readies = 0;               // kReady messages (a popup taking over the sink sent a second one)
int g_popup_blocked = 0;         // the page's window.open returned null
volatile bool g_disconnected = false;
volatile bool g_gave_up = false;
DWORD g_kill_at = 0;
int g_ticks_after_kill = 0;
int g_kill_consume_ms = -1;
// --navtest
bool g_navtest = false;
volatile int g_nav_round = 0;
std::mutex g_nav_mu;
std::string g_last_loaded;        // main-frame load ends (link reader thread)
int g_loading_loads = 0, g_empty_requests = 0;
std::string g_round1_last;        // the last page loaded when round 2 starts
std::string g_round2_last;        // ... when round 3 starts
int g_hang_requests = 0;          // round 3: requests for the never-answered frame
DWORD g_busy_loaded_at = 0, g_r3_loading_at = 0;  // round 3: busy.html's and then loading.html's load end
// --gpu: frames arrive as shared textures; this test plays the engine's part with its own GL context and texture
// and reads the texture back into the DIB (so screenshots show exactly what the GPU path delivered).
bool g_gpu = false;
HDC g_gldc;
HGLRC g_glrc;
GLuint g_gltex;
int g_gltex_w, g_gltex_h;
std::shared_ptr<UiGpuReceiver> g_rx;
uint64_t g_gpu_frames;

bool GlInit() {
  g_gldc = GetDC(g_hwnd);
  PIXELFORMATDESCRIPTOR pfd = {sizeof(pfd), 1, PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER, PFD_TYPE_RGBA, 32};
  const int pf = ChoosePixelFormat(g_gldc, &pfd);
  if (!pf || !SetPixelFormat(g_gldc, pf, &pfd)) return false;
  g_glrc = wglCreateContext(g_gldc);
  return g_glrc && wglMakeCurrent(g_gldc, g_glrc);
}

void GlTexture(int w, int h) {  // the "engine UI texture"
  if (g_gltex && g_gltex_w == w && g_gltex_h == h) return;
  if (g_gltex) glDeleteTextures(1, &g_gltex);
  glGenTextures(1, &g_gltex);
  glBindTexture(GL_TEXTURE_2D, g_gltex);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
  glBindTexture(GL_TEXTURE_2D, 0);
  g_gltex_w = w;
  g_gltex_h = h;
}
volatile bool g_ready = false;
int g_requests = 0, g_frames = 0;
const COLORREF kBg = RGB(70, 110, 60);  // "3D world" green

const char kPage[] = R"PAGE(<!DOCTYPE html><html><head><meta charset="utf-8"><style>
body{margin:0;background:transparent;font:20px sans-serif;color:#fff;cursor:url(/test/cursor.png) 0 0, default}
html,body{height:100%}
#panel{position:absolute;left:40px;top:40px;width:520px;padding:20px;background:rgba(20,30,60,0.85);border-radius:8px}
#hole{position:absolute;left:640px;top:40px;width:300px;height:200px;border:3px dashed #fff}
input,select,button{font:20px sans-serif;margin:6px 0}
</style></head><body>
<div id="panel"><h2>ShUiHost bridge test</h2>
<input id="txt" value=""><br>
<select id="sel"><option>alpha</option><option>beta</option><option>gamma</option></select>
<button id="btn" onclick="call()">radiant call</button>
<div id="out">-</div><div id="ev">mouse downs: 0</div><div id="ua"></div></div>
<div id="hole">transparent</div>
<a id="lnk" href="#" style="position:absolute;left:40px;top:440px;width:240px;height:40px;line-height:40px;background:#a33;color:#fff;text-align:center">confirm (a href=#)</a>
<button id="pop" style="position:absolute;left:340px;top:440px;width:240px;height:40px" onclick="var w=window.open('http://radiant/test/index.html','_blank');report('popup '+(w?'opened':'blocked'))">window.open</button>
<a id="blank" href="http://radiant/test/index.html" target="_blank" style="position:absolute;left:620px;top:440px;width:240px;height:40px;line-height:40px;background:#36a;color:#fff;text-align:center">a target=_blank</a>
<script>
function report(what){var x=new XMLHttpRequest();x.open('POST','/r/call/?fn=test:link');
x.setRequestHeader('Content-Type','application/json');x.send(JSON.stringify([what]));}
var lnk=document.getElementById('lnk');
// like Ember 1.8's {{action}} on an <a>: only a plain left click is handled (default prevented)
lnk.addEventListener('click',function(e){report('click b'+e.button+' ctrl'+(e.ctrlKey?1:0)+' shift'+(e.shiftKey?1:0));
if(e.button===0&&!e.ctrlKey&&!e.shiftKey&&!e.altKey&&!e.metaKey)e.preventDefault();});
lnk.addEventListener('auxclick',function(e){report('auxclick b'+e.button);});
var n=0;document.addEventListener('mousedown',function(){n++;document.getElementById('ev').textContent='mouse downs: '+n;});
document.getElementById('ua').textContent=navigator.userAgent.match(/Chrome\/[\d.]+/)[0];
function call(){var x=new XMLHttpRequest();x.open('POST','/r/call/?fn=test:echo');
x.setRequestHeader('Content-Type','application/json');
x.onload=function(){document.getElementById('out').textContent=x.status+' '+x.responseText;};
x.send(JSON.stringify(['hello',42]));}
</script></body></html>)PAGE";

void Log(const char* s) {
  char buf[512];
  sprintf_s(buf, "[bridge_test] %s\n", s);
  OutputDebugStringA(buf);
  fputs(buf, stdout);
  fflush(stdout);
}

void MakeDib(int w, int h) {
  if (g_memdc) {
    SelectObject(g_memdc, g_old);
    DeleteObject(g_dib);
    DeleteDC(g_memdc);
  }
  BITMAPINFO bi = {};
  bi.bmiHeader.biSize = sizeof(bi.bmiHeader);
  bi.bmiHeader.biWidth = w;
  bi.bmiHeader.biHeight = -h;
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  void* bits;
  g_memdc = CreateCompatibleDC(nullptr);
  g_dib = CreateDIBSection(nullptr, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
  g_old = SelectObject(g_memdc, g_dib);
  g_bits = static_cast<uint8_t*>(bits);
  memset(g_bits, 0, static_cast<size_t>(w) * h * 4);
}

bool SavePng(const std::wstring& path) {
  std::vector<uint8_t> out(static_cast<size_t>(g_w) * g_h * 4);
  for (size_t i = 0; i < out.size(); i += 4) {
    const uint32_t a = g_bits[i + 3];
    out[i] = static_cast<uint8_t>(g_bits[i] + GetBValue(kBg) * (255 - a) / 255);
    out[i + 1] = static_cast<uint8_t>(g_bits[i + 1] + GetGValue(kBg) * (255 - a) / 255);
    out[i + 2] = static_cast<uint8_t>(g_bits[i + 2] + GetRValue(kBg) * (255 - a) / 255);
    out[i + 3] = 255;
  }
  IWICImagingFactory* f = nullptr;
  IWICStream* s = nullptr;
  IWICBitmapEncoder* e = nullptr;
  IWICBitmapFrameEncode* fr = nullptr;
  bool ok = false;
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  if (SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&f))) &&
      SUCCEEDED(f->CreateStream(&s)) && SUCCEEDED(s->InitializeFromFilename(path.c_str(), GENERIC_WRITE)) &&
      SUCCEEDED(f->CreateEncoder(GUID_ContainerFormatPng, nullptr, &e)) &&
      SUCCEEDED(e->Initialize(s, WICBitmapEncoderNoCache)) && SUCCEEDED(e->CreateNewFrame(&fr, nullptr)) &&
      SUCCEEDED(fr->Initialize(nullptr)) && SUCCEEDED(fr->SetSize(g_w, g_h))) {
    WICPixelFormatGUID fmt = GUID_WICPixelFormat32bppBGRA;
    ok = SUCCEEDED(fr->SetPixelFormat(&fmt)) && SUCCEEDED(fr->WritePixels(g_h, g_w * 4, g_w * g_h * 4, out.data())) &&
         SUCCEEDED(fr->Commit()) && SUCCEEDED(e->Commit());
  }
  if (fr) fr->Release();
  if (e) e->Release();
  if (s) s->Release();
  if (f) f->Release();
  return ok;
}

// Like the engine: raw Win32 messages to the browser; capture on button down.
void Forward(UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == WM_LBUTTONDOWN || msg == WM_RBUTTONDOWN || msg == WM_MBUTTONDOWN) {
    SetCapture(g_hwnd);
    SetFocus(g_hwnd);
  } else if ((msg == WM_LBUTTONUP || msg == WM_RBUTTONUP || msg == WM_MBUTTONUP) && GetCapture() == g_hwnd) {
    ReleaseCapture();
  }
  if (msg == WM_MOUSEWHEEL || msg == WM_MOUSEHWHEEL) {
    POINT p = {static_cast<short>(LOWORD(lp)), static_cast<short>(HIWORD(lp))};
    ScreenToClient(g_hwnd, &p);
    lp = MAKELPARAM(p.x, p.y);
  }
  g_link.Input(msg, wp, lp);
}

void Click(int x, int y) {
  const LPARAM lp = MAKELPARAM(x, y);
  g_link.Input(WM_MOUSEMOVE, 0, lp);
  g_link.Input(WM_LBUTTONDOWN, MK_LBUTTON, lp);
  g_link.Input(WM_LBUTTONUP, 0, lp);
}

// One click with any button; `held` = the MK_* flags while the button is down (MK_CONTROL / MK_SHIFT stay for the up).
void ClickWith(int x, int y, UINT down, UINT up, WPARAM held) {
  const LPARAM lp = MAKELPARAM(x, y);
  g_link.Input(WM_MOUSEMOVE, held & (MK_CONTROL | MK_SHIFT), lp);
  g_link.Input(down, held, lp);
  g_link.Input(up, held & (MK_CONTROL | MK_SHIFT), lp);
}

// --gaveuptest: ends the host's child processes (lowmem profile: GPU and network in process, so the only child is the
// page process). Returns how many were ended.
int KillHostChildren(DWORD host_pid) {
  int n = 0;
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap == INVALID_HANDLE_VALUE) return 0;
  PROCESSENTRY32W pe = {sizeof(pe)};
  for (BOOL ok = Process32FirstW(snap, &pe); ok; ok = Process32NextW(snap, &pe)) {
    if (pe.th32ParentProcessID != host_pid || _wcsicmp(pe.szExeFile, L"ShUiHost.exe") != 0) continue;
    if (HANDLE p = OpenProcess(PROCESS_TERMINATE, FALSE, pe.th32ProcessID)) {
      if (TerminateProcess(p, 1)) n++;
      CloseHandle(p);
    }
  }
  CloseHandle(snap);
  return n;
}

// --readytest (pre-beta review item 1), no window: what RemoteBrowser::Create relies on.
int ReadyTest(const std::wstring& host, const std::wstring& dir) {
  bool all = true;
  char buf[256];
  {  // a host that stops after connecting, before Chromium is up (as if CefInitialize failed)
    UiHostLink l;
    l.log = [](const char* s) { Log(s); };
    l.extra_args = L" --log=\"" + dir + L"\\shuihost_readytest_fail.log\" --test-init-fail";
    const DWORD t0 = GetTickCount();
    if (!l.Start(host, 640, 360, 0, 15000)) {
      Log("readytest FAIL: the --test-init-fail host did not even connect");
      return 2;
    }
    const UiHostLink::Ready r = l.WaitReady(20000);
    const DWORD dt = GetTickCount() - t0;
    const bool pass = r == UiHostLink::Ready::kExited && dt < 5000;
    sprintf_s(buf, "readytest %s: host stopped before Chromium was up -> WaitReady %d (want %d = exited) after %lu ms "
                   "(want < 5000), exit code %lu", pass ? "PASS" : "FAIL", static_cast<int>(r),
              static_cast<int>(UiHostLink::Ready::kExited), dt, l.host_exit_code());
    Log(buf);
    all = all && pass;
  }
  {  // a normal host, DevTools off: Chromium up and its about:blank loaded
    UiHostLink l;
    l.log = [](const char* s) { Log(s); };
    l.extra_args = L" --log=\"" + dir + L"\\shuihost_readytest_ok.log\"";
    const DWORD t0 = GetTickCount();
    if (!l.Start(host, 640, 360, 0, 15000)) {
      Log("readytest FAIL: the normal host did not connect");
      return 2;
    }
    const DWORD t_conn = GetTickCount() - t0;
    const UiHostLink::Ready r = l.WaitReady(20000);
    const DWORD dt = GetTickCount() - t0;
    const bool pass = r == UiHostLink::Ready::kOk && l.host_version() >= 2;
    sprintf_s(buf, "readytest %s: normal host -> WaitReady %d (want %d = ok), protocol %u; connected after %lu ms, "
                   "ready + about:blank loaded after %lu ms (%lu ms after the connect)", pass ? "PASS" : "FAIL",
              static_cast<int>(r), static_cast<int>(UiHostLink::Ready::kOk), l.host_version(), t_conn, dt, dt - t_conn);
    Log(buf);
    all = all && pass;
  }
  Log(all ? "readytest PASS" : "readytest FAIL");
  return all ? 0 : 2;
}

LRESULT CALLBACK WndProc(HWND h, UINT msg, WPARAM wp, LPARAM lp) {
  switch (msg) {
    case WM_TIMER:
      if (wp == 1 && g_kill_at) g_ticks_after_kill++;
      if (wp == 1 && g_gpu && g_link.shm() && g_link.shm()->gpu_state != 0) {
        uiproto::ShmHeader* s = g_link.shm();
        if (s->gpu_state == 2) {
          Log("host reports GPU failure (gpu_state 2)");
          g_gpu = false;
          return 0;
        }
        GlTexture(s->width, s->height);
        bool copied = false;
        if (!g_rx->Frame(s, g_gltex, &copied)) {
          char b[200];
          sprintf_s(b, "GPU receiver FAILED: %s", g_rx->error().c_str());
          Log(b);
          g_gpu = false;
          return 0;
        }
        if (copied && s->width == g_w && s->height == g_h) {
          glBindTexture(GL_TEXTURE_2D, g_gltex);
          glGetTexImage(GL_TEXTURE_2D, 0, 0x80E1 /*GL_BGRA*/, GL_UNSIGNED_BYTE, g_bits);
          glBindTexture(GL_TEXTURE_2D, 0);
          if (++g_gpu_frames == 1) Log("first GPU frame copied into the GL texture");
          InvalidateRect(g_hwnd, nullptr, FALSE);
        }
        return 0;
      }
      if (wp == 1) {
        g_link.ConsumeFrame([](int w, int hh, const uiproto::ShmRect* r, uint32_t n, const uint32_t* px) {
          if (w != g_w || hh != g_h) return;
          static int last_w = 0;
          if (w != last_w) {
            last_w = w;
            char b[64];
            sprintf_s(b, "frames now at %dx%d", w, hh);
            Log(b);
          }
          for (uint32_t i = 0; i < n; i++) {
            for (int y = r[i].y; y < r[i].y + r[i].h; y++)
              memcpy(g_bits + (static_cast<size_t>(y) * w + r[i].x) * 4, px + static_cast<size_t>(y) * w + r[i].x,
                     static_cast<size_t>(r[i].w) * 4);
            RECT rc = {r[i].x, r[i].y, r[i].x + r[i].w, r[i].y + r[i].h};
            InvalidateRect(g_hwnd, &rc, FALSE);
          }
          g_frames++;
        });
      } else if (wp == 2) {  // screenshot
        KillTimer(h, 2);
        char buf[256];
        sprintf_s(buf, "screenshot %ls: %s (requests %d, frames %d, content at (60,60)=%d, at (700,100)=%d)",
                  g_shot.c_str(), SavePng(g_shot) ? "ok" : "FAILED", g_requests, g_frames,
                  g_link.HasContentAt(60, 60), g_link.HasContentAt(700, 100));
        Log(buf);
      } else if (wp == 3) {  // exit
        DestroyWindow(h);
      } else if (wp >= 10) {  // --auto script steps
        KillTimer(h, wp);
        if (wp == 10) Click(180, 164);   // focus the text field
        if (wp == 11) for (const char* c = "typed via bridge"; *c; c++) g_link.Input(WM_CHAR, *c, 1);
        if (wp == 12) Click(210, 205);   // the "radiant call" button
        if (wp == 13) Click(100, 205);   // open the dropdown (popup)
        if (wp == 14) g_link.Input(WM_MOUSEMOVE, 0, MAKELPARAM(400, g_h / 2));       // custom cursor, mid page
        if (wp == 15) { Log("move to 60 px above the bottom"); g_link.Input(WM_MOUSEMOVE, 0, MAKELPARAM(400, g_h - 60)); }
        if (wp == 16) { Log("move to 40 px above the bottom"); g_link.Input(WM_MOUSEMOVE, 0, MAKELPARAM(400, g_h - 40)); }
        if (wp == 17) { Log("move to 20 px above the bottom"); g_link.Input(WM_MOUSEMOVE, 0, MAKELPARAM(400, g_h - 20)); }
        if (wp == 18) { Log("move to 5 px above the bottom"); g_link.Input(WM_MOUSEMOVE, 0, MAKELPARAM(400, g_h - 5)); }
        if (wp == 19) {  // window resize -> new frame section, host re-renders at the new size
          RECT rr = {0, 0, 1024, 600};
          AdjustWindowRect(&rr, WS_OVERLAPPEDWINDOW, FALSE);
          SetWindowPos(g_hwnd, nullptr, 0, 0, rr.right - rr.left, rr.bottom - rr.top, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
          Log("resized window to 1024x600");
        }
        // --linktest: the link sits at CSS (40..280, 440..480); zoom-to-fit is off, so CSS px = window px
        if (wp == 30) { Log("link: plain left click"); ClickWith(160, 460, WM_LBUTTONDOWN, WM_LBUTTONUP, MK_LBUTTON); }
        if (wp == 31) { Log("link: middle click"); ClickWith(160, 460, WM_MBUTTONDOWN, WM_MBUTTONUP, MK_MBUTTON); }
        if (wp == 32) { Log("link: Ctrl + left click"); ClickWith(160, 460, WM_LBUTTONDOWN, WM_LBUTTONUP, MK_LBUTTON | MK_CONTROL); }
        if (wp == 33) { Log("link: Shift + left click"); ClickWith(160, 460, WM_LBUTTONDOWN, WM_LBUTTONUP, MK_LBUTTON | MK_SHIFT); }
        if (wp == 34) {
          const bool ok = g_page_loads == 1 && g_link_events >= 4;
          char b[200];
          sprintf_s(b, "linktest %s: page loads %d (want 1), link events seen by the page %d (want 4)",
                    ok ? "PASS" : "FAIL", g_page_loads, g_link_events);
          Log(b);
          g_exit_code = ok ? 0 : 2;
          DestroyWindow(h);
        }
        // --popuptest: #pop (340..580, 440..480) window.open, #blank (620..860) target=_blank, then the #lnk link
        if (wp == 40) { Log("popup: click window.open"); Click(460, 460); }
        if (wp == 41) { Log("popup: click a target=_blank"); Click(740, 460); }
        if (wp == 42) { Log("popup: plain click on the link (must still reach the page)"); Click(160, 460); }
        if (wp == 43) {
          const bool ok = g_page_loads == 1 && g_readies == 1 && g_popup_blocked >= 1 && g_link_events >= 1 &&
                          g_link.connected();
          char b[256];
          sprintf_s(b, "popuptest %s: page loads %d (want 1), ready messages %d (want 1), window.open returned null %d "
                       "(want >= 1), clicks seen by the page %d (want >= 1), host %s", ok ? "PASS" : "FAIL", g_page_loads,
                    g_readies, g_popup_blocked, g_link_events, g_link.connected() ? "alive" : "GONE");
          Log(b);
          g_exit_code = ok ? 0 : 2;
          DestroyWindow(h);
        }
        // --killtest: the host is killed while it holds the frame lock (we hold it for the host: a real paint is far too
        // short to hit reliably). The game's frame pickup must not hang.
        if (wp == 50) {
          uiproto::ShmHeader* s = g_link.shm();
          InterlockedExchange(&s->lock, 1);  // "the host is in the middle of a paint"
          InterlockedIncrement64(&s->seq);   // ... of a new frame
          g_link.TerminateHost();
          g_kill_at = GetTickCount();
          LARGE_INTEGER f, a, b;
          QueryPerformanceFrequency(&f);
          QueryPerformanceCounter(&a);
          const bool got = g_link.ConsumeFrame([](int, int, const uiproto::ShmRect*, uint32_t, const uint32_t*) {});
          QueryPerformanceCounter(&b);
          g_kill_consume_ms = static_cast<int>((b.QuadPart - a.QuadPart) * 1000 / f.QuadPart);
          char m[160];
          sprintf_s(m, "kill: host terminated while holding the frame lock; ConsumeFrame returned %d after %d ms", got ? 1 : 0,
                    g_kill_consume_ms);
          Log(m);
        }
        if (wp == 51) {
          const bool ok = g_kill_consume_ms >= 0 && g_kill_consume_ms < 200 && g_ticks_after_kill >= 10 &&
                          g_disconnected && g_link.lock_timeouts() >= 1;
          char b[256];
          sprintf_s(b, "killtest %s: ConsumeFrame %d ms (want < 200), frame timer ticks in the 1.5 s after the kill %d "
                       "(want >= 10: the loop keeps running), disconnect reported %d, skipped frames %d", ok ? "PASS" : "FAIL",
                    g_kill_consume_ms, g_ticks_after_kill, g_disconnected ? 1 : 0, g_link.lock_timeouts());
          Log(b);
          g_exit_code = ok ? 0 : 2;
          DestroyWindow(h);
        }
        // --gaveuptest: the page process is killed 4 times (the host reloads 3 times, then gives up)
        if (wp >= 60 && wp <= 63) {
          char b[96];
          sprintf_s(b, "gaveup: killing the page process (%d of 4): %d process(es) ended", static_cast<int>(wp - 59),
                    KillHostChildren(g_link.host_pid()));
          Log(b);
        }
        // --navtest: the game's empty.html -> loading.html pair (Client load start), empty.html answered 1.3 s late
        if (wp == 70) {
          g_nav_round = 1;
          Log("navtest round 1: empty.html, then loading.html while it loads (the host drops that navigation)");
          g_link.Navigate("http://radiant/test/empty.html");
        }
        if (wp == 71) g_link.Navigate("http://radiant/test/loading.html");
        if (wp == 72) {
          {
            std::lock_guard<std::mutex> l(g_nav_mu);
            g_round1_last = g_last_loaded;
          }
          g_nav_round = 2;
          Log("navtest round 2: empty.html, then loading.html right after empty.html's answer");
          g_link.Navigate("http://radiant/test/empty.html");
        }
        if (wp == 73) {
          {
            std::lock_guard<std::mutex> l(g_nav_mu);
            g_round2_last = g_last_loaded;
          }
          g_nav_round = 3;
          Log("navtest round 3: busy.html (keeps the browser loading), then loading.html while it loads (dropped)");
          g_link.Navigate("http://radiant/test/busy.html");
        }
        if (wp == 74) g_link.Navigate("http://radiant/test/loading.html");
        if (wp == 75) {
          std::lock_guard<std::mutex> l(g_nav_mu);
          const bool r1 = g_round1_last.find("/test/loading.html") != std::string::npos;
          const bool r2 = g_round2_last.find("/test/loading.html") != std::string::npos;
          const bool r3 = g_last_loaded.find("/test/loading.html") != std::string::npos;
          // round 3 must have gone the "still loading, no request for it" way: the frame was asked for, and
          // loading.html came about 3 s after busy.html
          const int r3_gap =
              (g_busy_loaded_at && g_r3_loading_at) ? static_cast<int>(g_r3_loading_at - g_busy_loaded_at) : -1;
          const bool stuck = g_hang_requests >= 1 && r3_gap >= 2500;
          const bool ok = r1 && r2 && r3 && stuck && g_loading_loads >= 3 && g_empty_requests >= 2 && g_link.connected();
          char b[700];
          sprintf_s(b, "navtest %s: round 1 last page %s, round 2 last page %s, round 3 last page %s (want loading.html "
                       "each), loading.html loads %d (want >= 3), empty.html requests %d, round 3: frame requests %d, "
                       "loading.html %d ms after busy.html (want >= 2500)", ok ? "PASS" : "FAIL",
                    g_round1_last.c_str(), g_round2_last.c_str(), g_last_loaded.c_str(), g_loading_loads,
                    g_empty_requests, g_hang_requests, r3_gap);
          Log(b);
          g_exit_code = ok ? 0 : 2;
          DestroyWindow(h);
        }
        // --hovertest: pointer on a row, then the wheel scrolls the list under the still pointer
        if (wp == 80) {
          Log("hovertest: a list of 100 rows, 40 px each");
          g_link.Navigate("http://radiant/test/hover.html");
        }
        if (wp == 81) {
          Log("hovertest: the pointer moves to 200,100 (row 2) and stays there");
          g_link.Input(WM_MOUSEMOVE, 0, MAKELPARAM(195, 95));
          g_link.Input(WM_MOUSEMOVE, 0, MAKELPARAM(200, 100));
        }
        if (wp == 82) {
          {
            std::lock_guard<std::mutex> l(g_hover_mu);
            g_hover_wheel_at = g_hover_events.size();
          }
          Log("hovertest: the wheel turns 3 notches down at 200,100 (the pointer does not move)");
          g_link.Input(WM_MOUSEWHEEL, MAKEWPARAM(0, static_cast<WORD>(static_cast<short>(-360))), MAKELPARAM(200, 100));
        }
        if (wp == 83) {
          std::lock_guard<std::mutex> l(g_hover_mu);
          std::string before, after;
          for (size_t i = 0; i < g_hover_events.size(); i++) (i < g_hover_wheel_at ? before : after) += g_hover_events[i] + "; ";
          const bool entered = before.find("enter 2;") != std::string::npos;
          const bool left = after.find("leave 2;") != std::string::npos;
          const bool other = after.find("enter ") != std::string::npos;
          const bool ok = entered && left && other && g_link.connected();
          char b[900];
          sprintf_s(b, "hovertest %s: before the wheel [%s] (want enter 2), after [%s] (want leave 2 and another row's enter)",
                    ok ? "PASS" : "FAIL", before.c_str(), after.c_str());
          Log(b);
          g_exit_code = ok ? 0 : 2;
          DestroyWindow(h);
        }
        if (wp == 64) {
          const bool ok = g_gave_up && g_link.connected();
          char b[160];
          sprintf_s(b, "gaveuptest %s: kGaveUp %s (want received), host %s", ok ? "PASS" : "FAIL",
                    g_gave_up ? "received" : "NOT received", g_link.connected() ? "alive" : "GONE");
          Log(b);
          g_exit_code = ok ? 0 : 2;
          DestroyWindow(h);
        }
      }
      return 0;
    case WM_PAINT: {
      PAINTSTRUCT ps;
      HDC dc = BeginPaint(h, &ps);
      HDC tmp = CreateCompatibleDC(dc);
      HBITMAP bmp = CreateCompatibleBitmap(dc, g_w, g_h);
      HGDIOBJ o = SelectObject(tmp, bmp);
      HBRUSH br = CreateSolidBrush(kBg);
      RECT all = {0, 0, g_w, g_h};
      FillRect(tmp, &all, br);
      DeleteObject(br);
      BLENDFUNCTION bf = {AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
      AlphaBlend(tmp, 0, 0, g_w, g_h, g_memdc, 0, 0, g_w, g_h, bf);
      BitBlt(dc, 0, 0, g_w, g_h, tmp, 0, 0, SRCCOPY);
      SelectObject(tmp, o);
      DeleteObject(bmp);
      DeleteDC(tmp);
      EndPaint(h, &ps);
      return 0;
    }
    case WM_ERASEBKGND:
      return 1;
    case WM_SETCURSOR:
      if (LOWORD(lp) == HTCLIENT && g_cursor) {
        SetCursor(g_cursor);
        return TRUE;
      }
      break;
    case WM_SIZE: {
      const int w = LOWORD(lp), hh = HIWORD(lp);
      if (wp != SIZE_MINIMIZED && w > 0 && hh > 0 && (w != g_w || hh != g_h)) {
        g_w = w;
        g_h = hh;
        MakeDib(w, hh);
        g_link.Resize(w, hh);
      }
      return 0;
    }
    case WM_MOUSEMOVE: case WM_LBUTTONDOWN: case WM_LBUTTONUP: case WM_RBUTTONDOWN: case WM_RBUTTONUP:
    case WM_MBUTTONDOWN: case WM_MBUTTONUP: case WM_MOUSEWHEEL: case WM_KEYDOWN: case WM_KEYUP: case WM_CHAR:
      Forward(msg, wp, lp);
      return 0;
    case WM_DESTROY:
      PostQuitMessage(0);
      return 0;
  }
  return DefWindowProcW(h, msg, wp, lp);
}

std::wstring Arg(const wchar_t* name, const std::wstring& def) {
  int argc;
  wchar_t** argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  const std::wstring key = std::wstring(L"--") + name + L"=";
  for (int i = 1; i < argc; i++)
    if (wcsncmp(argv[i], key.c_str(), key.size()) == 0) return argv[i] + key.size();
    else if (wcscmp(argv[i], (std::wstring(L"--") + name).c_str()) == 0) return L"1";
  return def;
}
}  // namespace

int wmain() {
  wchar_t exe[MAX_PATH];
  GetModuleFileNameW(nullptr, exe, MAX_PATH);
  std::wstring dir(exe);
  dir = dir.substr(0, dir.find_last_of(L"\\/"));
  g_dir = dir;
  const std::wstring host = Arg(L"host", dir + L"\\ShUiHost.exe");
  swscanf_s(Arg(L"size", L"1280x720").c_str(), L"%dx%d", &g_w, &g_h);
  g_shot = Arg(L"shot", L"");
  g_auto = !Arg(L"auto", L"").empty();
  g_linktest = !Arg(L"linktest", L"").empty();
  g_killtest = !Arg(L"killtest", L"").empty();
  g_popuptest = !Arg(L"popuptest", L"").empty();
  g_gaveuptest = !Arg(L"gaveuptest", L"").empty();
  g_navtest = !Arg(L"navtest", L"").empty();
  g_hovertest = !Arg(L"hovertest", L"").empty();
  if (!Arg(L"readytest", L"").empty()) return ReadyTest(host, dir);

  WNDCLASSW wc = {};
  wc.lpfnWndProc = WndProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = L"BridgeTest";
  wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
  RegisterClassW(&wc);
  RECT r = {0, 0, g_w, g_h};
  AdjustWindowRect(&r, WS_OVERLAPPEDWINDOW, FALSE);
  g_hwnd = CreateWindowW(L"BridgeTest", L"bridge_test (fake game)", WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT,
                         r.right - r.left, r.bottom - r.top, nullptr, nullptr, wc.hInstance, nullptr);
  MakeDib(g_w, g_h);

  g_link.log = [](const char* s) { Log(s); };
  g_link.extra_args = L" --log=\"" + dir + L"\\shuihost_bridge_test.log\"";  // never the game host's log
  // --navtest: navigation 1 = the test page below, 2 = round 1's empty.html, 3 = its loading.html (dropped), 4 + 5 =
  // round 2, 6 = round 3's busy.html, 7 = its loading.html (dropped)
  if (g_navtest) g_link.extra_args += L" --test-drop-navigate=3,7";
  g_gpu = !Arg(L"gpu", L"").empty();
  if (g_gpu) {
    if (!GlInit()) {
      Log("no OpenGL context -> software");
      g_gpu = false;
    } else {
      g_rx = std::make_shared<UiGpuReceiver>();
      if (!g_rx->Init()) {
        Log((std::string("GPU receiver init FAILED: ") + g_rx->error()).c_str());
        g_gpu = false;
      } else {
        g_link.extra_args += L" --gpu";
        std::shared_ptr<UiGpuReceiver> rx = g_rx;
        g_link.on_gpu_textures = [rx](int w, int h, uint32_t gen, const std::string& a, const std::string& b) {
          rx->SetTextures(w, h, gen, a, b);
        };
        char gl[256];
        sprintf_s(gl, "GPU mode: GL %s / %s", reinterpret_cast<const char*>(glGetString(GL_VERSION)),
                  reinterpret_cast<const char*>(glGetString(GL_RENDERER)));
        Log(gl);
      }
    }
  }
  g_link.on_ready = [] {
    g_ready = true;
    g_readies++;
  };
  g_link.on_disconnect = [] { g_disconnected = true; };
  g_link.on_loaded = [](bool ok, int code, const std::string& url) {
    if (!g_navtest) return;
    std::lock_guard<std::mutex> l(g_nav_mu);
    g_last_loaded = url;
    if (ok && url.find("/test/loading.html") != std::string::npos) {
      g_loading_loads++;
      if (g_nav_round == 3 && !g_r3_loading_at) g_r3_loading_at = GetTickCount();
    }
    if (ok && url.find("/test/busy.html") != std::string::npos) g_busy_loaded_at = GetTickCount();
    char b[300];
    sprintf_s(b, "navtest: load end %s (ok %d, %d)", url.c_str(), ok ? 1 : 0, code);
    Log(b);
  };
  g_link.on_gave_up = [](uint32_t) { g_gave_up = true; };
  g_link.on_cursor = [](UiHostLink::Cursor&& c) {
    g_cursor = c.idc ? LoadCursorW(nullptr, MAKEINTRESOURCEW(c.idc)) : (c.bgra.empty() ? g_cursor : UiHostLink::MakeCursor(c));
    char buf[128];
    sprintf_s(buf, "cursor idc=%u custom %dx%d hotspot %d,%d (%zu bytes) -> %p", c.idc, c.w, c.h, c.hot_x, c.hot_y, c.bgra.size(), (void*)g_cursor);
    Log(buf);
  };
  g_link.on_request = [](UiHostLink::Request&& q) {
    g_requests++;
    char buf[512];
    sprintf_s(buf, "request %llu %s %s ? %s body=%.80s", static_cast<unsigned long long>(q.id), q.method.c_str(),
              q.path.c_str(), q.query.c_str(), q.body.c_str());
    Log(buf);
    if (q.path == "/test/cursor.png") {
      std::string png;
      FILE* f = nullptr;
      if (_wfopen_s(&f, (g_dir + L"\\cursor_test.png").c_str(), L"rb") == 0 && f) {
        char b[4096];
        size_t n;
        while ((n = fread(b, 1, sizeof(b), f)) > 0) png.append(b, n);
        fclose(f);
      }
      g_link.Respond(q.id, png.empty() ? 404 : 200, "image/png", {}, png);
    } else if (q.path == "/test/index.html") {
      g_page_loads++;
      g_link.Respond(q.id, 200, "text/html", {}, kPage);
    } else if (q.path == "/test/empty.html") {  // --navtest: answered 1.3 s late, like the game busy starting a load
      g_empty_requests++;
      const uint64_t id = q.id;
      const int round = g_nav_round;
      std::thread([id, round] {
        Sleep(1300);
        g_link.Respond(id, 200, "text/html", {}, "<!DOCTYPE html><html><body style=\"background:transparent\"></body></html>");
        if (round == 2) g_link.Navigate("http://radiant/test/loading.html");  // right after the answer, as the game did
      }).detach();
    } else if (q.path == "/test/busy.html") {  // --navtest round 3: answered 1.3 s late; after its load a frame that
      const uint64_t id = q.id;                    // is never answered keeps the browser "loading"
      std::thread([id] {
        Sleep(1300);
        g_link.Respond(id, 200, "text/html", {},
                       "<!DOCTYPE html><html><body style=\"background:transparent\"><script>window.onload=function(){"
                       "setTimeout(function(){var f=document.createElement('iframe');f.src='/test/hang.html';"
                       "document.body.appendChild(f);},0);};</script></body></html>");
      }).detach();
    } else if (q.path == "/test/hover.html") {  // --hovertest: rows report mouseenter / mouseleave
      g_link.Respond(q.id, 200, "text/html", {},
                     "<!DOCTYPE html><html><body style=\"margin:0;background:#222;color:#fff;font:16px sans-serif\">"
                     "<div id=\"list\" style=\"position:absolute;left:0;top:0;width:400px;height:600px;overflow-y:scroll\"></div>"
                     "<script>var list=document.getElementById('list');"
                     "function post(s){fetch('/test/hover_event',{method:'POST',body:s});}"
                     "for(var i=0;i<100;i++){var r=document.createElement('div');r.textContent='row '+i;"
                     "r.style.cssText='height:40px;border-bottom:1px solid #555;box-sizing:border-box';"
                     "(function(n){r.addEventListener('mouseenter',function(){post('enter '+n);});"
                     "r.addEventListener('mouseleave',function(){post('leave '+n);});})(i);list.appendChild(r);}"
                     "</script></body></html>");
    } else if (q.path == "/test/hover_event") {
      {
        std::lock_guard<std::mutex> l(g_hover_mu);
        g_hover_events.push_back(q.body);
      }
      Log(("hovertest: page: " + q.body).c_str());
      g_link.Respond(q.id, 200, "text/plain", {}, "ok");
    } else if (q.path == "/test/hang.html") {  // never answered (the host cancels it when it stops loading)
      g_hang_requests++;
    } else if (q.path == "/test/loading.html") {
      g_link.Respond(q.id, 200, "text/html", {},
                     "<!DOCTYPE html><html><body style=\"background:rgba(0,0,0,0.8);color:#fff;font:40px sans-serif\">"
                     "loading screen</body></html>");
    } else if (q.path == "/r/call/") {
      if (q.query.find("fn=test:link") != std::string::npos) {
        if (q.body.find("popup blocked") != std::string::npos) g_popup_blocked++;
        else if (q.body.find("popup") == std::string::npos) g_link_events++;
      }
      g_link.Respond(q.id, 200, "application/json", {{"X-Bridge", "1"}}, "{\"echo\":" + q.body + "}");
    } else
      g_link.Respond(q.id, 404, "text/plain", {}, "not found");
  };
  DWORD t0 = GetTickCount();
  if (!g_link.Start(host, g_w, g_h, 1340, 15000)) return 1;
  char buf[160];
  const DWORD t_conn = GetTickCount() - t0;
  // like RemoteBrowser::Create: only a host with Chromium up and its first page loaded is used
  const UiHostLink::Ready ready = g_link.WaitReady(20000);
  sprintf_s(buf, "host connected after %lu ms (pid %lu), ready %s after %lu ms (protocol %u)", t_conn, g_link.host_pid(),
            ready == UiHostLink::Ready::kOk ? "ok" : "FAILED", GetTickCount() - t0, g_link.host_version());
  Log(buf);
  if (ready != UiHostLink::Ready::kOk) return 1;
  g_link.ZoomToFit(!Arg(L"zoom", L"").empty());  // the engine sends true right after creating the browser
  g_link.Navigate("http://radiant/test/index.html");
  ShowWindow(g_hwnd, Arg(L"hidden", L"").empty() ? SW_SHOWNOACTIVATE : SW_HIDE);
  SetTimer(g_hwnd, 1, 16, nullptr);  // ~60 fps frame pickup, like the engine's per-frame UpdateDisplay
  if (g_auto) {
    SetTimer(g_hwnd, 10, 3000, nullptr);
    SetTimer(g_hwnd, 11, 3500, nullptr);
    SetTimer(g_hwnd, 12, 4000, nullptr);
    SetTimer(g_hwnd, 13, 4500, nullptr);
    SetTimer(g_hwnd, 14, 5500, nullptr);
    SetTimer(g_hwnd, 15, 6000, nullptr);
    SetTimer(g_hwnd, 16, 6500, nullptr);
    SetTimer(g_hwnd, 17, 7000, nullptr);
    SetTimer(g_hwnd, 18, 7500, nullptr);
    SetTimer(g_hwnd, 19, 8000, nullptr);
  }
  if (g_linktest) {
    SetTimer(g_hwnd, 30, 4000, nullptr);
    SetTimer(g_hwnd, 31, 5000, nullptr);
    SetTimer(g_hwnd, 32, 6500, nullptr);
    SetTimer(g_hwnd, 33, 8000, nullptr);
    SetTimer(g_hwnd, 34, 10000, nullptr);
  }
  if (g_popuptest) {
    SetTimer(g_hwnd, 40, 4000, nullptr);
    SetTimer(g_hwnd, 41, 5500, nullptr);
    SetTimer(g_hwnd, 42, 7000, nullptr);
    SetTimer(g_hwnd, 43, 9000, nullptr);
  }
  if (g_killtest) {
    SetTimer(g_hwnd, 50, 4000, nullptr);
    SetTimer(g_hwnd, 51, 5500, nullptr);
  }
  if (g_hovertest) {
    SetTimer(g_hwnd, 80, 4000, nullptr);
    SetTimer(g_hwnd, 81, 6000, nullptr);
    SetTimer(g_hwnd, 82, 7000, nullptr);
    SetTimer(g_hwnd, 83, 9500, nullptr);
  }
  if (g_gaveuptest) {
    SetTimer(g_hwnd, 60, 4000, nullptr);
    SetTimer(g_hwnd, 61, 6000, nullptr);
    SetTimer(g_hwnd, 62, 8000, nullptr);
    SetTimer(g_hwnd, 63, 10000, nullptr);
    SetTimer(g_hwnd, 64, 12500, nullptr);
  }
  if (g_navtest) {
    SetTimer(g_hwnd, 70, 4000, nullptr);
    SetTimer(g_hwnd, 71, 4300, nullptr);   // while empty.html (answered at ~5.3 s) is still loading
    SetTimer(g_hwnd, 72, 9000, nullptr);
    SetTimer(g_hwnd, 73, 14000, nullptr);
    SetTimer(g_hwnd, 74, 14300, nullptr);  // while busy.html (answered at ~15.3 s) is still loading
    SetTimer(g_hwnd, 75, 22000, nullptr);
  }
  if (!g_shot.empty()) SetTimer(g_hwnd, 2, _wtoi(Arg(L"shot-after", L"6").c_str()) * 1000, nullptr);
  const std::wstring ex = Arg(L"exit-after", L"");
  if (!ex.empty()) SetTimer(g_hwnd, 3, _wtoi(ex.c_str()) * 1000, nullptr);

  MSG m;
  while (GetMessageW(&m, nullptr, 0, 0)) {
    TranslateMessage(&m);
    DispatchMessageW(&m);
  }
  t0 = GetTickCount();
  g_link.Shutdown();
  sprintf_s(buf, "host shut down in %lu ms; requests %d, frames %d", GetTickCount() - t0, g_requests, g_frames);
  Log(buf);
  return g_exit_code;
}
