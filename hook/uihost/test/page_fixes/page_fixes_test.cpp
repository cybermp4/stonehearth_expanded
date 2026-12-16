// page_fixes_test.cpp - two of our page scripts in the real ShUiHost (the Modern interface engine), with the game's own
// jQuery / jQuery UI / tooltipster and a synthetic mouse sent through the same link as in the game.
//   popups   pointer_leave.js (GitHub issue 22): icons whose inside is redrawn under the mouse; after the mouse left, no
//            pop-up may be open. Also: the mouse leaves the game window (WM_MOUSELEAVE) with a pop-up open.
//   windows  window_bounds.js (GitHub issue 6): windows dragged far out in eight directions: the mouse still reaches
//            their title bar (not off screen, not behind the fixed parts of the interface).
//   ticks    sound.js (1.1.2): the hover sound is not repeated when a button is redrawn under a still mouse; every other
//            hover and click sounds exactly as with the game's own file ("without" serves that one).
// Run by tools\uihost_page_fixes_test.ps1, which puts the files into <dir>.
// Usage: page_fixes_test.exe <ShUiHost.exe> <dir> popups|windows|ticks with|without|old [tries] [seed]
//   "without": our script is served empty (the test must then see the bug). "old": with our script, but the page never gets
//   the native mouseleave (as the Classic interface's old browser when a piece was taken out of the page). Last line: "RESULT: ..." ; exit 0 = it ran.
#include <windows.h>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <random>
#include <string>
#include "ui_host_link.h"

static UiHostLink g_link;
static std::string g_dir, g_state;
static std::mutex g_mu;
static std::atomic<int> g_answers{0};
static bool g_with = true, g_old = false;

static std::string ReadAll(const std::string& p) {
  std::string s;
  FILE* f = fopen(p.c_str(), "rb");
  if (!f) { printf("missing %s\n", p.c_str()); return s; }
  char b[65536];
  for (size_t n; (n = fread(b, 1, sizeof b, f)) > 0;) s.append(b, n);
  fclose(f);
  return s;
}
static void Wait(int ms) {  // the frames must be taken, as the game does, or the host waits
  for (DWORD t = GetTickCount(); GetTickCount() - t < static_cast<DWORD>(ms); Sleep(4))
    g_link.ConsumeFrame([](int, int, const uiproto::ShmRect*, uint32_t, const uint32_t*) {});
}
static bool WaitAnswer(int before, int ms) {
  for (int i = 0; i < ms / 10 && g_answers == before; i++) Wait(10);
  return g_answers != before;
}
static int g_x, g_y;
static void Move(int x, int y) { g_x = x; g_y = y; g_link.Input(WM_MOUSEMOVE, 0, MAKELPARAM(x, y)); }
static std::string State() {  // F8: the page posts its open pop-ups to /test/state
  const int before = g_answers;
  g_link.Input(WM_KEYDOWN, VK_F8, 1 | (0x42 << 16));
  g_link.Input(WM_KEYUP, VK_F8, 1 | (0x42 << 16) | 0xC0000000);
  if (!WaitAnswer(before, 3000)) return "NO ANSWER";
  std::lock_guard<std::mutex> l(g_mu);
  return g_state;
}

static int Popups(int tries, unsigned seed) {
  static const char* const kRow[] = {"plain", "redrawn (stock helper)", "redrawn (ACE helper)", "redrawn (ACE helper, delayed)"};
  std::mt19937 gen(seed);
  auto R = [&](int a, int b) { return a + static_cast<int>(gen() % static_cast<unsigned>(b - a + 1)); };
  int runs[4] = {}, seen[4] = {}, stuck[4] = {};
  for (int t = 0; t < tries; t++) {
    const int k = t % 4;
    runs[k]++;
    Move(60 + R(0, 7) * 60 + R(-14, 14), 200 + 60 * k + R(-14, 14));
    Wait(R(450, 800));
    if (State().find("open=1") != std::string::npos) seen[k]++;
    const int steps = R(1, 3), sx = g_x, sy = g_y;
    for (int s = 1; s <= steps; s++) { Move(sx + (1200 - sx) * s / steps, sy + (680 - sy) * s / steps); Wait(R(0, 14)); }
    Wait(650);
    const std::string s = State();
    if (s.find("open=0") == std::string::npos) { stuck[k]++; g_link.Input(WM_KEYDOWN, VK_F9, 1 | (0x43 << 16)); g_link.Input(WM_KEYUP, VK_F9, 1 | (0x43 << 16) | 0xC0000000); Wait(450); }
  }
  int all = 0, all_seen = 0;
  for (int k = 0; k < 4; k++) { printf("  %-30s %d tries, pop-up open in %d, still open after the mouse left: %d\n", kRow[k], runs[k], seen[k], stuck[k]); all += stuck[k]; all_seen += seen[k]; }
  Move(60, 200);
  Wait(700);
  const bool open = State().find("open=1") != std::string::npos;
  g_link.Input(WM_MOUSELEAVE, 0, MAKELPARAM(g_x, g_y));
  Wait(650);
  const bool closed = State().find("open=0") != std::string::npos;
  printf("  the mouse leaves the game window: pop-up open before %s, closed after %s\n", open ? "yes" : "NO", closed ? "yes" : "NO");
  printf("RESULT: stuck %d seen %d of %d leave %s\n", all, all_seen, tries, open && closed ? "ok" : "FAILED");
  return 0;
}

// The hover sound of sound.js. The mouse takes the same way with the game's own file and with ours; the script compares.
static int Sum(const char* what) {  // one counter of the page
  const std::string s = State(), key = std::string(what) + "=";
  const size_t at = (" " + s).find(" " + key);
  return at == std::string::npos ? -1 : atoi(s.c_str() + at + key.size());
}
static void Key(int vk) { g_link.Input(WM_KEYDOWN, vk, 1); g_link.Input(WM_KEYUP, vk, 1 | 0xC0000000); }
static void Click() {
  g_link.Input(WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(g_x, g_y));
  Wait(30);
  g_link.Input(WM_LBUTTONUP, 0, MAKELPARAM(g_x, g_y));
  Wait(60);
}
static int Ticks() {
  auto Counted = [](const char* what, auto&& f) { const int b = Sum(what); f(); Wait(150); return Sum(what) - b; };
  auto Away = [] { Move(1200, 680); Wait(120); };
  auto Over = [&](int y) { for (int i = 0; i < 8; i++) { Move(60 + 60 * i, y); Wait(120); Move(90 + 60 * i, y - 30); Wait(60); } };
  Away();
  const int plain = Counted("hover", [&] { Over(200); });
  const int own = Counted("own", [&] { Over(380); });
  const int clicks = Counted("click", [&] { for (int i = 0; i < 8; i++) { Move(60 + 60 * i, 200); Wait(60); Click(); } });
  const int ownclicks = Counted("ownclick", [&] { for (int i = 0; i < 8; i++) { Move(60 + 60 * i, 380); Wait(60); Click(); } });
  Away();
  const int back = Counted("hover", [&] { for (int i = 0; i < 5; i++) { Move(60, 200); Wait(100); Away(); } });  // the same pixel again
  const int nested = Counted("hover", [&] { for (int i = 0; i < 5; i++) { Move(760, 510); Wait(100); Away(); } });
  const int list = Counted("hover", [&] { Move(760, 205); Wait(150); for (int i = 0; i < 10; i++) { Key(VK_F9); Wait(150); } });
  Away();
  int across[2], still[2];
  for (int k = 0; k < 2; k++) {
    Away();
    across[k] = Counted("hover", [&] { Over(260 + 60 * k); });
    Away();
    still[k] = Counted("hover", [&] { Move(180, 260 + 60 * k); Wait(3000); });
  }
  printf("  8 buttons crossed %d, with a sound of their own %d; clicks %d and %d of 8; in and out on one pixel %d of 5; a button in a button %d of 10\n",
         plain, own, clicks, ownclicks, back, nested);
  printf("  a list scrolled 10 rows under the still mouse: %d\n", list);
  printf("  redrawn 10 times a second: 8 crossed %d (whole) %d (inside); mouse still on one for 3 s: %d (whole) %d (inside)\n", across[0], across[1], still[0], still[1]);
  printf("RESULT: same %d %d %d %d %d %d %d across %d %d still %d %d\n", plain, own, clicks, ownclicks, back, nested, list, across[0], across[1], still[0], still[1]);
  return 0;
}

int main(int argc, char** argv) {
  if (argc < 5) { printf("usage: page_fixes_test.exe <ShUiHost.exe> <dir> popups|windows|ticks with|without [tries] [seed]\n"); return 2; }
  setvbuf(stdout, nullptr, _IONBF, 0);
  const std::string host = argv[1], what = argv[3];
  g_dir = argv[2];
  g_old = !strcmp(argv[4], "old");
  g_with = g_old || !strcmp(argv[4], "with");
  const bool popups = what == "popups", ticks = what == "ticks";
  g_link.extra_args = L" --log=\"" + std::wstring(g_dir.begin(), g_dir.end()) + L"\\host_" + std::wstring(what.begin(), what.end()) + L".log\"";
  g_link.on_request = [](UiHostLink::Request&& q) {
    if (q.path == "/test/state") {
      { std::lock_guard<std::mutex> l(g_mu); g_state = q.body; }
      g_answers++;
      g_link.Respond(q.id, 200, "text/plain", {}, "ok");
      return;
    }
    const std::string n = q.path.substr(q.path.rfind('/') + 1);
    const bool ours = n == "pointer_leave.js" || n == "window_bounds.js";
    if (n == "favicon.ico") { g_link.Respond(q.id, 404, "text/plain", {}, "no"); return; }
    std::string b = ours && !g_with ? "/* served empty */" : ReadAll(g_dir + "\\" + (n == "sound.js" && !g_with ? "sound_stock.js" : n));
    if (g_old && n == "pointer_leave.js") b = "window.addEventListener('mouseleave', function (e) { e.stopImmediatePropagation(); }, true);\n" + b;
    g_link.Respond(q.id, b.empty() ? 404 : 200, n.find(".js") != std::string::npos ? "application/javascript" : "text/html", {}, b);
  };
  const int w = popups || ticks ? 1280 : 1920, h = popups || ticks ? 720 : 1080;
  if (!g_link.Start(std::wstring(host.begin(), host.end()), w, h, 0, 15000) || g_link.WaitReady(20000) != UiHostLink::Ready::kOk) { printf("ShUiHost did not start\n"); return 1; }
  const int before = g_answers;
  g_link.Navigate("http://radiant/test/" + what + ".html");
  if (!WaitAnswer(before, 10000)) { printf("the page did not answer\n"); g_link.Shutdown(); return 1; }
  int rc = 0;
  if (popups) { Move(1200, 680); Wait(300); rc = Popups(argc > 5 ? atoi(argv[5]) : 48, argc > 6 ? atoi(argv[6]) : 11); }
  else if (ticks) rc = Ticks();
  else { std::lock_guard<std::mutex> l(g_mu); printf("%s\n", g_state.c_str()); }
  g_link.Shutdown();
  return rc;
}
