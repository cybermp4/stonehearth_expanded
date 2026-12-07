// discord_join_flash_test.cpp - offline test of hook\src\discord_join_flash.h (discord_join_flash=1, release plan item 30:
// a join from Discord flashes the game window's taskbar button and asks Windows to bring it up).
//
// Part 1, every Win32 call replaced by recorders (no window, nothing real is flashed or focused):
//   - the pure parts: the flash flags (FLASHW_TRAY | FLASHW_TIMERNOFG, no caption), the FLASHWINFO, the main-window rule,
//     the look's decision table (wait / give up / already in front / flash)
//   - one join: flash first with the exact arguments, then SetForegroundWindow; restore only when minimized AND Windows
//     agreed; nothing when the window is already in front; the switch off = nothing at all
//   - the window not there yet: looks every 0.5 s, flashes once it appears; never there: gives up after 3 minutes, and a
//     newer join extends the wait; a join during the last look gets another look; one worker at a time; a failed thread
//     start frees the duty again
//   - real threads (the recorders stay): 8 threads x 500 joins, no join lost (a look after the last join), the duty free
//     at the end
// Part 2, the real FlashWindowEx: the same on_join -> worker -> attend path on a window this test makes itself, never shown
// (a hidden tool window off-screen, so no taskbar button and nothing visible), from another thread while the window's
// own thread pumps no message. SetForegroundWindow / ShowWindowAsync stay recorders here: a real call could take the
// focus from the user's window. The window is stopped and destroyed at once.
// Build: hook\test\build_discord_join_flash_test.cmd. Run: hook\build\test\discord_join_flash_test.exe. Exit 0 = pass.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdint.h>
#include <cstdio>
#include <cstdarg>
#include <cstring>
#include <string>
#include <vector>
#include <atomic>

static std::vector<std::string> g_logs;
static CRITICAL_SECTION g_logCs;
static bool g_quietLog;
static void logf(const char* fmt, ...) {
    char b[1024]; va_list ap; va_start(ap, fmt); vsnprintf(b, sizeof(b), fmt, ap); va_end(ap);
    EnterCriticalSection(&g_logCs); g_logs.push_back(b); LeaveCriticalSection(&g_logCs);
    if (!g_quietLog) printf("    log: %s\n", b);
}
#include "../src/discord_join_flash.h"

static int g_checks, g_fail;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } else { printf("  ok:   "); printf(__VA_ARGS__); printf("\n"); } } while (0)

static bool logged(const char* part) {
    for (auto& l : g_logs) if (l.find(part) != std::string::npos) return true;
    return false;
}

// ---------------------------------------------------------------- recorders
static HWND const kWin = (HWND)(uintptr_t)0x1234;       // the "game window" (never a real handle in part 1)
static HWND const kOther = (HWND)(uintptr_t)0x5678;     // someone else's window in front (Discord)
struct Mock {
    uint64_t clock = 1000000;            // ms
    uint64_t winFrom = 0;                // the window exists from this time on
    bool noWindow = false;               // ... or never
    HWND fg = kOther;
    bool iconic = false;
    bool allowFront = false;             // Windows lets SetForegroundWindow
    bool threadFails = false;
    std::string calls;                   // "flash,iconic,setfg,show," ...
    int flashes = 0, setFgs = 0, shows = 0, sleeps = 0, threads = 0, looks = 0;
    FLASHWINFO lastFlash = {};
    HWND setFgArg = nullptr, showArg = nullptr; int showCmd = -1;
    void (*onSleep)(Mock&) = nullptr;    // runs inside the worker's wait (a join coming in meanwhile)
    void (*onFlash)(Mock&) = nullptr;    // runs inside the flash (a join during the look)
};
static Mock m;
static HWND mk_main() { m.looks++; return m.noWindow || m.clock < m.winFrom ? nullptr : kWin; }
static HWND mk_fg() { return m.fg; }
static BOOL mk_iconic(HWND h) { m.calls += "iconic,"; return h == kWin && m.iconic; }
static BOOL mk_flash(PFLASHWINFO f) { m.calls += "flash,"; m.flashes++; m.lastFlash = *f; if (m.onFlash) { auto cb = m.onFlash; m.onFlash = nullptr; cb(m); } return FALSE; }
static BOOL mk_setfg(HWND h) { m.calls += "setfg,"; m.setFgs++; m.setFgArg = h; if (m.allowFront) { m.fg = h; return TRUE; } return FALSE; }
static BOOL mk_show(HWND h, int cmd) { m.calls += "show,"; m.shows++; m.showArg = h; m.showCmd = cmd; return TRUE; }
static void mk_sleep(DWORD ms) { m.sleeps++; m.clock += ms; if (m.onSleep) m.onSleep(m); }
static uint64_t mk_now() { return m.clock; }
static bool mk_thread(LPTHREAD_START_ROUTINE fn) {
    m.threads++;
    if (m.threadFails) { SetLastError(ERROR_NOT_ENOUGH_MEMORY); return false; }
    fn(nullptr);                         // inline: the worker runs to its end here
    return true;
}
static const djflash::Api kMockApi = { mk_main, mk_fg, mk_iconic, mk_flash, mk_setfg, mk_show, mk_sleep, mk_now, mk_thread };

static void reset(bool on = true) {
    m = Mock();
    djflash::g_api = kMockApi;
    djflash::g_cfg = djflash::Cfg();
    memset((void*)&djflash::g_st, 0, sizeof(djflash::g_st));
    djflash::g_on = on;
    djflash::g_running = 0; djflash::g_seq = 0; djflash::g_lastAt = 0;
    g_logs.clear();
}

static bool flash_ok(const FLASHWINFO& f, HWND h) {
    return f.cbSize == sizeof(FLASHWINFO) && f.hwnd == h && f.dwFlags == (FLASHW_TRAY | FLASHW_TIMERNOFG) && f.uCount == 0 && f.dwTimeout == 0;
}

static void part1() {
    printf("pure parts\n");
    CHECK(djflash::kFlashFlags == 0x0E && (djflash::kFlashFlags & FLASHW_CAPTION) == 0 && (djflash::kFlashFlags & FLASHW_TRAY) &&
          (djflash::kFlashFlags & FLASHW_TIMERNOFG) == FLASHW_TIMERNOFG, "flags = FLASHW_TRAY | FLASHW_TIMERNOFG (0x%lX), no FLASHW_CAPTION", djflash::kFlashFlags);
    FLASHWINFO f = djflash::flash_info(kWin);
    CHECK(flash_ok(f, kWin), "FLASHWINFO: cbSize %u, hwnd, flags 0x%lX, uCount %u, dwTimeout %lu", f.cbSize, f.dwFlags, f.uCount, f.dwTimeout);
    CHECK(djflash::candidate(true, false, 0) && djflash::candidate(true, false, WS_EX_APPWINDOW), "main window: visible, no owner, not a tool window");
    CHECK(!djflash::candidate(false, false, 0), "main window: a hidden window is not one");
    CHECK(!djflash::candidate(true, true, 0), "main window: an owned window is not one");
    CHECK(!djflash::candidate(true, false, WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE), "main window: a tool window is not one");
    djflash::Cfg c;
    CHECK(c.pollMs == 500 && c.waitWindowMs == 180000, "defaults: a look every 500 ms, the window waited for 180 s");
    CHECK(djflash::decide(false, false, 0, c) == djflash::kWait, "decide: no window yet -> wait");
    CHECK(djflash::decide(false, false, c.waitWindowMs - 1, c) == djflash::kWait, "decide: no window, 1 ms before the end -> wait");
    CHECK(djflash::decide(false, false, c.waitWindowMs, c) == djflash::kGiveUp, "decide: no window at the end of the wait -> give up");
    CHECK(djflash::decide(true, false, 0, c) == djflash::kAttend, "decide: the window behind another -> flash");
    CHECK(djflash::decide(true, false, c.waitWindowMs + 5000, c) == djflash::kAttend, "decide: the window appears late (past the wait) -> still flash");
    CHECK(djflash::decide(true, true, 0, c) == djflash::kAlreadyFront, "decide: the window already in front -> nothing");

    printf("switch off (discord_join_flash=0)\n");
    reset(false);
    djflash::on_join();
    CHECK(m.threads == 0 && m.calls.empty() && m.looks == 0 && djflash::g_st.joins == 0 && djflash::g_seq == 0, "no thread, no Win32 call, nothing counted");

    printf("one join, the window behind Discord, Windows refuses the front\n");
    reset();
    djflash::on_join();
    CHECK(m.threads == 1 && djflash::g_st.threads == 1, "one worker thread");
    CHECK(m.calls == "flash,iconic,setfg,", "calls in order: %s", m.calls.c_str());
    CHECK(m.flashes == 1 && flash_ok(m.lastFlash, kWin), "FlashWindowEx once, on the game window, FLASHW_TRAY | FLASHW_TIMERNOFG, uCount 0, timeout 0");
    CHECK(m.setFgs == 1 && m.setFgArg == kWin, "SetForegroundWindow asked for the game window");
    CHECK(m.shows == 0, "not restored (Windows refused the front)");
    CHECK(djflash::g_st.attended == 1 && djflash::g_st.fronted == 0 && djflash::g_st.restored == 0, "counted: attended 1, fronted 0");
    CHECK(logged("flashes in the taskbar") && logged("kept it in the back"), "log says flash + refused");
    CHECK(djflash::g_running == 0, "duty free after");
    CHECK(m.sleeps == 0, "no wait when the window is there");

    printf("minimized, Windows lets it to the front\n");
    reset(); m.iconic = true; m.allowFront = true;
    djflash::on_join();
    CHECK(m.calls == "flash,iconic,setfg,show,", "calls in order: %s", m.calls.c_str());
    CHECK(m.showArg == kWin && m.showCmd == SW_RESTORE, "ShowWindowAsync(game window, SW_RESTORE)");
    CHECK(djflash::g_st.fronted == 1 && djflash::g_st.restored == 1, "counted: fronted 1, restored 1");
    CHECK(logged("it was restored"), "log says restored");

    printf("minimized, Windows refuses the front\n");
    reset(); m.iconic = true;
    djflash::on_join();
    CHECK(m.calls == "flash,iconic,setfg,", "flash + ask, no restore: %s", m.calls.c_str());
    CHECK(djflash::g_st.restored == 0, "not restored (it would come up behind Discord)");

    printf("not minimized, Windows lets it to the front\n");
    reset(); m.allowFront = true;
    djflash::on_join();
    CHECK(m.calls == "flash,iconic,setfg,", "flash + front, nothing to restore: %s", m.calls.c_str());
    CHECK(djflash::g_st.fronted == 1 && logged("Windows brought it to the front"), "counted + logged as brought to the front");

    printf("the window already in front\n");
    reset(); m.fg = kWin;
    djflash::on_join();
    CHECK(m.calls.empty() && m.flashes == 0 && m.setFgs == 0, "no flash, no SetForegroundWindow");
    CHECK(djflash::g_st.alreadyFront == 1 && logged("already in front"), "counted + logged");

    printf("the join comes before the window (the game still starting)\n");
    reset(); m.winFrom = m.clock + 1200;
    djflash::on_join();
    CHECK(m.sleeps == 3 && m.looks == 4, "waited 3 x 500 ms (looks %d, sleeps %d)", m.looks, m.sleeps);
    CHECK(m.flashes == 1 && flash_ok(m.lastFlash, kWin), "flashed once the window was there");

    printf("no window ever\n");
    reset(); m.noWindow = true;
    const uint64_t t0 = m.clock;
    djflash::on_join();
    CHECK(m.clock - t0 == 180000 && m.sleeps == 360, "gave up after exactly 180 s (%llu ms, %d sleeps)", (unsigned long long)(m.clock - t0), m.sleeps);
    CHECK(m.flashes == 0 && m.setFgs == 0 && djflash::g_st.gaveUp == 1, "no flash, counted as given up");
    CHECK(logged("no game window within 180 s"), "logged");
    CHECK(djflash::g_running == 0, "duty free after");

    printf("a second join during the wait extends it\n");
    reset(); m.noWindow = true;
    const uint64_t t1 = m.clock;
    m.onSleep = [](Mock& mm) { static bool done; if (!done && mm.sleeps == 200) { done = true; djflash::on_join(); } };
    djflash::on_join();
    CHECK(m.threads == 1 && djflash::g_st.joins == 2, "one worker for both joins (threads %d, joins %ld)", m.threads, djflash::g_st.joins);
    CHECK(m.clock - t1 == 100000 + 180000, "gave up 180 s after the SECOND join (%llu ms)", (unsigned long long)(m.clock - t1));
    CHECK(djflash::g_st.gaveUp == 1, "one give-up");

    printf("a join during the last look gets another look\n");
    reset();
    m.onFlash = [](Mock&) { djflash::on_join(); };
    djflash::on_join();
    CHECK(m.threads == 1 && djflash::g_st.joins == 2, "the second join did not start a thread (the worker was on duty)");
    CHECK(m.flashes == 2 && djflash::g_st.attended == 2, "the worker looked again and flashed again (%d)", m.flashes);
    CHECK(djflash::g_running == 0, "duty free after");

    printf("a worker on duty takes a new join without a new thread\n");
    reset();
    djflash::g_running = 1;
    djflash::on_join();
    CHECK(m.threads == 0 && djflash::g_seq == 1 && djflash::g_lastAt == (LONG64)m.clock, "no thread; the join's number and time are there for the worker");

    printf("the thread cannot start\n");
    reset(); m.threadFails = true;
    djflash::on_join();
    CHECK(djflash::g_running == 0 && djflash::g_st.threadFails == 1 && m.flashes == 0, "duty freed, counted, no flash");
    CHECK(logged("no thread for the window flash (error 8)"), "logged with the error");
    m.threadFails = false;
    djflash::on_join();
    CHECK(m.flashes == 1 && djflash::g_st.threads == 1, "the next join works");
}

// ---------------------------------------------------------------- real threads, recorders kept (thread-safe ones)
static std::atomic<long> s_flashes, s_looks, s_maxSeq;
static HWND st_main() {
    s_looks++;
    long seq = djflash::g_seq, cur = s_maxSeq.load();
    while (seq > cur && !s_maxSeq.compare_exchange_weak(cur, seq)) {}
    return kWin;
}
static BOOL st_flash(PFLASHWINFO f) { if (flash_ok(*f, kWin)) s_flashes++; return FALSE; }
static BOOL st_setfg(HWND) { return FALSE; }
static BOOL st_iconic(HWND) { return FALSE; }
// bursts of 10 joins with a short pause between them, so workers go off duty while other threads' joins come in
static DWORD WINAPI st_joins(void*) { for (int i = 0; i < 500; ++i) { djflash::on_join(); if ((i % 10) == 9) Sleep(1); } return 0; }

static void part1_threads() {
    printf("real threads: 8 x 500 joins\n");
    reset();
    g_quietLog = true;
    djflash::g_api = { st_main, mk_fg, st_iconic, st_flash, st_setfg, mk_show, djflash::real_sleep, djflash::real_now, djflash::real_start_thread };
    HANDLE th[8];
    for (auto& h : th) h = CreateThread(nullptr, 0, st_joins, nullptr, 0, nullptr);
    WaitForMultipleObjects(8, th, TRUE, 30000);
    for (auto& h : th) CloseHandle(h);
    for (int i = 0; i < 500 && djflash::g_running; ++i) Sleep(10);
    g_quietLog = false;
    CHECK(djflash::g_st.joins == 4000 && djflash::g_seq == 4000, "4000 joins counted");
    CHECK(djflash::g_running == 0, "duty free at the end");
    CHECK(s_maxSeq.load() == 4000, "no join lost: a look saw the last join (max seen %ld)", s_maxSeq.load());
    CHECK(s_flashes.load() >= 1 && s_flashes.load() == djflash::g_st.attended && s_flashes.load() <= 4000,
          "every flash with the right arguments (%ld flashes, %ld looks, %ld threads)", s_flashes.load(), s_looks.load(), djflash::g_st.threads);
    CHECK(djflash::g_st.threads >= 1 && djflash::g_st.threads <= 4000 && djflash::g_st.threadFails == 0, "threads started %ld, none failed", djflash::g_st.threads);
}

// ---------------------------------------------------------------- part 2: the real FlashWindowEx on a hidden window of our own
static HWND s_testWnd;
static std::atomic<long> r_flashes, r_setfgCalls, r_showCalls;
static FLASHWINFO r_lastFlash;
static DWORD r_flashErr = 0xFFFFFFFF, r_flashThread;
static ULONGLONG r_flashMs;
static HWND r_main() { return s_testWnd; }      // the real finder skips hidden windows (checked below); this one is ours
static BOOL r_flash(PFLASHWINFO f) {
    r_lastFlash = *f;
    r_flashThread = GetCurrentThreadId();
    const ULONGLONG t = GetTickCount64();
    SetLastError(0);
    const BOOL b = FlashWindowEx(f);                   // the real call
    r_flashErr = GetLastError();
    r_flashMs = GetTickCount64() - t;
    r_flashes++;
    return b;
}
static BOOL r_setfg(HWND) { r_setfgCalls++; return FALSE; }   // never the real one: it could take the focus from the user
static BOOL r_show(HWND, int) { r_showCalls++; return FALSE; }
static LRESULT CALLBACK test_proc(HWND h, UINT msg, WPARAM w, LPARAM l) { return DefWindowProcW(h, msg, w, l); }

static void part2() {
    printf("real FlashWindowEx on a hidden test window\n");
    reset();
    WNDCLASSW wc = {}; wc.lpfnWndProc = test_proc; wc.hInstance = GetModuleHandleW(nullptr); wc.lpszClassName = L"DjFlashTestHidden";
    if (!RegisterClassW(&wc)) { CHECK(false, "RegisterClass (error %lu)", GetLastError()); return; }
    // never shown: no WS_VISIBLE, no ShowWindow; a tool window off-screen as well, so it never gets a taskbar button
    s_testWnd = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, wc.lpszClassName, L"discord_join_flash_test", WS_POPUP,
                                -32000, -32000, 64, 64, nullptr, nullptr, wc.hInstance, nullptr);
    CHECK(s_testWnd != nullptr, "test window made (hidden)");
    if (!s_testWnd) { UnregisterClassW(wc.lpszClassName, wc.hInstance); return; }
    const HWND realMain = djflash::real_main_window();
    CHECK(realMain != s_testWnd, "the real main-window search passes over the hidden test window");
    // the real calls except the two that could move the user's focus
    djflash::g_api = { r_main, djflash::real_foreground, djflash::real_is_iconic, r_flash, r_setfg, r_show,
                       djflash::real_sleep, djflash::real_now, djflash::real_start_thread };
    const DWORD mainThread = GetCurrentThreadId();
    const ULONGLONG t0 = GetTickCount64();
    djflash::on_join();                                    // a real worker thread; this thread pumps no message meanwhile
    while (djflash::g_running && GetTickCount64() - t0 < 5000) Sleep(10);
    const ULONGLONG took = GetTickCount64() - t0;
    CHECK(djflash::g_running == 0 && djflash::g_st.threads == 1, "the worker thread ran and finished (%llu ms)", took);
    CHECK(r_flashes == 1 && flash_ok(r_lastFlash, s_testWnd), "the real FlashWindowEx got the test window, FLASHW_TRAY | FLASHW_TIMERNOFG, uCount 0, timeout 0");
    CHECK(r_flashErr == 0, "the real FlashWindowEx took the arguments (GetLastError %lu)", r_flashErr);
    CHECK(r_flashThread != 0 && r_flashThread != mainThread && r_flashMs < 500,
          "called from another thread than the window's, which pumped no message: done in %llu ms (no wait on the window thread)", r_flashMs);
    CHECK(r_setfgCalls == 1 && r_showCalls == 0, "SetForegroundWindow asked once (recorder), no restore");
    CHECK(!IsWindowVisible(s_testWnd), "the test window is still hidden");
    FLASHWINFO stop = djflash::flash_info(s_testWnd); stop.dwFlags = FLASHW_STOP;
    FlashWindowEx(&stop);
    MSG msg; while (PeekMessageW(&msg, s_testWnd, 0, 0, PM_REMOVE)) {}   // drop the flash timer's messages
    CHECK(DestroyWindow(s_testWnd) != FALSE, "test window destroyed (%llu ms after the join)", GetTickCount64() - t0);
    UnregisterClassW(wc.lpszClassName, wc.hInstance);
    s_testWnd = nullptr;
}

int main() {
    InitializeCriticalSection(&g_logCs);
    part1();
    part1_threads();
    part2();
    printf("\n%s: %d checks, %d failed\n", g_fail ? "FAIL" : "PASS", g_checks, g_fail);
    return g_fail ? 1 : 0;
}
