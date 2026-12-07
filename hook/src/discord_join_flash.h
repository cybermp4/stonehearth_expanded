// discord_join_flash.h - discord_join_flash=1 (default on; window behaviour only, no gameplay change): when a join comes
// in through Discord, the game window's taskbar button flashes until the window is brought up, and the hook asks Windows
// to bring the window to the front (release plan item 30, user 2026-12-04, Beta 4 multiplayer: clicking Join in Discord
// neither opened nor focused the game window; "we could do a windows blink affect on the task bar").
//
// - The trigger: discord.h's on_discord_join, i.e. an ACTIVITY_JOIN with a valid secret (checked in discord_core.h) on a
//   pipe of this Windows account, with discord_join on. A refused secret, a host's ACTIVITY_JOIN_REQUEST: nothing.
// - FlashWindowEx with FLASHW_TRAY | FLASHW_TIMERNOFG (uCount 0, the caret blink rate): the taskbar button only, until the
//   window comes to the foreground. No caption flash, so nothing is sent to the game's window thread. This is the part
//   that always works.
// - Then SetForegroundWindow. Windows refuses it to a process without the foreground right (the player has just clicked in
//   Discord, so Discord holds it): the flash stays, and the window is left where it is. If Windows lets it and the window
//   is minimized, ShowWindowAsync(SW_RESTORE) brings it back up. No input tricks (no AttachThreadInput, no simulated Alt
//   key, no topmost toggling).
// - Already the foreground window: nothing.
// - The window: this process's main window, the largest visible top-level window without an owner that is not a tool
//   window (the same rule as window_icon.h). A join that comes in before the window exists (the game still starting)
//   waits for it, checked every 0.5 s, up to 3 minutes from the newest join (discord.h's own wait for the title screen).
// - On a short-lived worker thread of its own, one at a time (a join during its wait extends the wait; a join during its
//   last look gets another look): never the Discord pipe worker, never the main loop. No call here waits on the game's
//   window thread: the tray flash, SetForegroundWindow and ShowWindowAsync are asynchronous for another thread's window,
//   and EnumWindows / IsWindowVisible / GetWindowRect / IsIconic / GetForegroundWindow send no message.
// - The game not running: nothing of ours receives a join then. Discord starts a game only through a registered launch
//   command, and neither the launcher nor the installer registers one (docs\discord_presence.md sections 6.3 and 16);
//   the launcher's own card (DiscordPresence.cs) subscribes to no join event.
// Every Win32 call goes through g_api, so hook\test\discord_join_flash_test.cpp checks the decisions and the exact
// FlashWindowEx arguments with recorders, and once with the real FlashWindowEx on a hidden window of its own.
// Included by discord.h; needs <windows.h>, <stdint.h> and the hook's logf (the test brings its own).
#pragma once
#pragma comment(lib, "user32.lib")   // FlashWindowEx, SetForegroundWindow, EnumWindows (build.cmd links advapi32 only)

namespace djflash {

struct Cfg {
    DWORD pollMs = 500;                  // no window yet: look again this often
    DWORD waitWindowMs = 180000;         // ... for this long after the newest join (discord.h's kJoinWaitMs)
};

// FLASHW_TRAY | FLASHW_TIMERNOFG: the taskbar button flashes until the window comes to the foreground
static const DWORD kFlashFlags = FLASHW_TRAY | FLASHW_TIMERNOFG;

// The Win32 calls (the real ones by default; the test puts recorders here before any join)
struct Api {
    HWND (*mainWindow)();
    HWND (*foreground)();
    BOOL (*isIconic)(HWND);
    BOOL (*flash)(PFLASHWINFO);
    BOOL (*setForeground)(HWND);
    BOOL (*showAsync)(HWND, int);
    void (*sleep)(DWORD);
    uint64_t (*now)();
    bool (*startThread)(LPTHREAD_START_ROUTINE fn);
};

struct Stats {
    volatile LONG joins, threads, threadFails, attended, fronted, restored, alreadyFront, gaveUp;
};

// ---------------------------------------------------------------- pure parts (unit-tested)

// a main-window candidate: visible, no owner, not a tool window
static bool candidate(bool visible, bool owned, LONG exStyle) {
    return visible && !owned && !(exStyle & WS_EX_TOOLWINDOW);
}

enum Act { kWait, kAttend, kAlreadyFront, kGiveUp };
// one look: no window yet = wait (or give up once the wait is over); the window in front = nothing to do; else flash
static Act decide(bool haveWindow, bool isForeground, uint64_t waitedMs, const Cfg& c) {
    if (!haveWindow) return waitedMs >= c.waitWindowMs ? kGiveUp : kWait;
    return isForeground ? kAlreadyFront : kAttend;
}

static FLASHWINFO flash_info(HWND h) {
    FLASHWINFO f;
    memset(&f, 0, sizeof(f));
    f.cbSize = sizeof(f);
    f.hwnd = h;
    f.dwFlags = kFlashFlags;
    f.uCount = 0;                        // with FLASHW_TIMERNOFG: until the window is in front
    f.dwTimeout = 0;                     // the caret blink rate
    return f;
}

// ---------------------------------------------------------------- the real Win32 calls

struct FindCtx { DWORD pid; HWND best; LONGLONG area; };
static BOOL CALLBACK find_cb(HWND h, LPARAM lp) {
    FindCtx* f = (FindCtx*)lp;
    DWORD pid = 0;
    GetWindowThreadProcessId(h, &pid);
    if (pid != f->pid || !candidate(IsWindowVisible(h) != FALSE, GetWindow(h, GW_OWNER) != nullptr, GetWindowLongW(h, GWL_EXSTYLE)))
        return TRUE;
    RECT r;
    if (!GetWindowRect(h, &r)) return TRUE;
    const LONGLONG a = (LONGLONG)(r.right - r.left) * (LONGLONG)(r.bottom - r.top);
    if (a > f->area) { f->area = a; f->best = h; }
    return TRUE;
}
static HWND real_main_window() {
    FindCtx f = { GetCurrentProcessId(), nullptr, -1 };
    EnumWindows(find_cb, (LPARAM)&f);
    return f.best;
}
static HWND real_foreground() { return GetForegroundWindow(); }
static BOOL real_is_iconic(HWND h) { return IsIconic(h); }
static BOOL real_flash(PFLASHWINFO f) { return FlashWindowEx(f); }
static BOOL real_set_foreground(HWND h) { return SetForegroundWindow(h); }
static BOOL real_show_async(HWND h, int cmd) { return ShowWindowAsync(h, cmd); }
static void real_sleep(DWORD ms) { Sleep(ms); }
static uint64_t real_now() { return GetTickCount64(); }
static bool real_start_thread(LPTHREAD_START_ROUTINE fn) {
    HANDLE t = CreateThread(nullptr, 0, fn, nullptr, 0, nullptr);
    if (!t) return false;
    CloseHandle(t);
    return true;
}

// ---------------------------------------------------------------- state

static Cfg g_cfg;
static Api g_api = { real_main_window, real_foreground, real_is_iconic, real_flash, real_set_foreground, real_show_async,
                     real_sleep, real_now, real_start_thread };
static Stats g_st;
static bool g_on;                        // discord_join_flash (discord.h's install sets it before any join can come in)
static volatile LONG g_running;          // a worker is on duty
static volatile LONG g_seq;              // joins so far: the worker looks again if one came in during its last look
static volatile LONG64 g_lastAt;         // the newest join's time (ms): the window wait counts from it

static bool log_nth(LONG n) { return n <= 20; }

// the window is there and not in front: flash, then ask for the front
static void attend(HWND h) {
    FLASHWINFO f = flash_info(h);
    g_api.flash(&f);
    const bool minimized = g_api.isIconic(h) != FALSE;
    const bool front = g_api.setForeground(h) != FALSE;
    const bool restored = front && minimized && g_api.showAsync(h, SW_RESTORE) != FALSE;
    const LONG n = InterlockedIncrement(&g_st.attended);
    if (front) InterlockedIncrement(&g_st.fronted);
    if (restored) InterlockedIncrement(&g_st.restored);
    if (log_nth(n))
        logf("discord join: the game window %p flashes in the taskbar until it is brought up; %s", (void*)h,
             !front ? "Windows kept it in the back (no foreground right) - the flash stays"
                    : restored ? "Windows brought it to the front and it was restored (it was minimized)"
                               : "Windows brought it to the front");
}

static DWORD WINAPI worker(void*) {
    for (;;) {
        const LONG seq = g_seq;
        const uint64_t at = (uint64_t)g_lastAt;
        const HWND h = g_api.mainWindow();
        const uint64_t now = g_api.now();
        const Act a = decide(h != nullptr, h != nullptr && g_api.foreground() == h, now > at ? now - at : 0, g_cfg);
        if (a == kWait) { g_api.sleep(g_cfg.pollMs); continue; }
        if (a == kAttend) {
            attend(h);
        } else if (a == kAlreadyFront) {
            if (log_nth(InterlockedIncrement(&g_st.alreadyFront)))
                logf("discord join: the game window is already in front - no flash");
        } else if (log_nth(InterlockedIncrement(&g_st.gaveUp))) {
            logf("discord join: no game window within %lu s of the join - no flash", g_cfg.waitWindowMs / 1000);
        }
        InterlockedExchange(&g_running, 0);                // off duty; a join that came in during this look:
        if (g_seq == seq || InterlockedCompareExchange(&g_running, 1, 0) != 0) return 0;   // none, or a new worker has it
    }
}

// discord.h's on_discord_join (the Discord pipe worker): a checked join came in. Never blocks.
static void on_join() {
    if (!g_on) return;
    InterlockedIncrement(&g_st.joins);
    InterlockedExchange64(&g_lastAt, (LONG64)g_api.now());   // before g_seq: a worker that sees the new join sees its time
    InterlockedIncrement(&g_seq);
    if (InterlockedCompareExchange(&g_running, 1, 0) != 0) return;   // the worker on duty takes this join too
    if (g_api.startThread(worker)) { InterlockedIncrement(&g_st.threads); return; }
    InterlockedExchange(&g_running, 0);
    if (log_nth(InterlockedIncrement(&g_st.threadFails)))
        logf("discord join: no thread for the window flash (error %lu) - the game window is not flashed", GetLastError());
}

}   // namespace djflash
