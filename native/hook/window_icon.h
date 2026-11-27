// window_icon.h - window_icon=1 (default on): the game window shows Stonehearth Expanded's icon in the taskbar, the title
// bar and Alt+Tab while the game runs with our hook (user 2026-11-23, beta 2; the launcher chat puts the same icon on the
// exe files: launcher, starter, the Stonehearth_Expanded.exe copy). Included by stonehearth_expanded.cpp.
//
// WM_SETICON with ICON_BIG and ICON_SMALL loaded from stonehearth_expanded.ico:
//   - next to stonehearth_expanded.dll (player installs: x64\stonehearth_expanded\stonehearth_expanded.ico, carried by the payload),
//   - else <dll dir>\..\..\assets\logo\stonehearth_expanded.ico (dev builds in native\build of a checkout).
// Only this process's own window: the exe and its window class keep their stock icon, and without the hook nothing changes.
// A worker thread finds the main window (the largest visible top-level window of this process without an owner, not a
// tool window), sets both icons once it is there, and looks again (every 0.5 s for the first 3 minutes, then every 3 s):
// a new window, an icon set back by anything else (WM_GETICON is not ours), or a move to a monitor with another DPI gets
// them again. Every message goes with SendMessageTimeout, so a busy window thread (loading) only delays it. Sizes are the
// window's monitor's real DPI (the game is DPI-unaware, so they are asked from a per-monitor-aware thread): 32 + 16 at
// 100 %, 48 + 24 at 150 %; LoadImage picks the .ico frame of that size.
// The decision part is testable offline (native\test\window_icon_test.cpp, WINICON_TEST: the test's own logf).
#pragma once

namespace winicon {

struct Cfg { DWORD pollFastMs = 500; DWORD fastForMs = 180000; DWORD pollMs = 3000; DWORD sendTimeoutMs = 1000; };
static Cfg g_cfg;
static wchar_t g_ico[MAX_PATH];
static HICON g_big, g_small;
static int g_bigPx, g_smallPx;
static HWND g_hwnd;
static volatile LONG g_sets, g_resets, g_failLogged;
static volatile bool g_stop;
static DWORD g_t0;

static bool file_exists(const wchar_t* p) {
    DWORD a = GetFileAttributesW(p);
    return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY);
}

// the .ico next to the dll, else the checkout's assets\logo (a dev build in native\build)
static bool find_ico(const wchar_t* dllDir, wchar_t* out, size_t cap) {
    swprintf_s(out, cap, L"%s\\stonehearth_expanded.ico", dllDir);
    if (file_exists(out)) return true;
    swprintf_s(out, cap, L"%s\\..\\..\\assets\\logo\\stonehearth_expanded.ico", dllDir);
    if (file_exists(out)) {
        wchar_t full[MAX_PATH];
        if (GetFullPathNameW(out, MAX_PATH, full, nullptr)) wcscpy_s(out, cap, full);
        return true;
    }
    out[0] = 0;
    return false;
}

struct Find { DWORD pid; HWND best; LONGLONG area; };
static BOOL CALLBACK find_cb(HWND h, LPARAM lp) {
    Find* f = (Find*)lp;
    DWORD pid = 0;
    GetWindowThreadProcessId(h, &pid);
    if (pid != f->pid || !IsWindowVisible(h) || GetWindow(h, GW_OWNER)) return TRUE;
    if (GetWindowLongW(h, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) return TRUE;
    RECT r;
    if (!GetWindowRect(h, &r)) return TRUE;
    LONGLONG a = (LONGLONG)(r.right - r.left) * (LONGLONG)(r.bottom - r.top);
    if (a > f->area) { f->area = a; f->best = h; }
    return TRUE;
}
// this process's main window, or null
static HWND main_window() {
    Find f = { GetCurrentProcessId(), nullptr, -1 };
    EnumWindows(find_cb, (LPARAM)&f);
    return f.best;
}

// icon sizes for the real DPI of the window's monitor (32 / 16 when that cannot be asked: before Windows 10 1607)
static void sizes_for(HWND h, int* big, int* small) {
    *big = GetSystemMetrics(SM_CXICON); *small = GetSystemMetrics(SM_CXSMICON);
    typedef HANDLE (WINAPI *set_ctx_t)(HANDLE);
    typedef int (WINAPI *metrics_t)(int, UINT);
    typedef HRESULT (WINAPI *for_monitor_t)(HMONITOR, int, UINT*, UINT*);
    static set_ctx_t setCtx; static metrics_t metrics; static for_monitor_t forMonitor; static bool looked;
    if (!looked) {
        looked = true;
        HMODULE u = GetModuleHandleW(L"user32.dll");
        setCtx = u ? (set_ctx_t)GetProcAddress(u, "SetThreadDpiAwarenessContext") : nullptr;
        metrics = u ? (metrics_t)GetProcAddress(u, "GetSystemMetricsForDpi") : nullptr;
        HMODULE sh = LoadLibraryW(L"shcore.dll");
        forMonitor = sh ? (for_monitor_t)GetProcAddress(sh, "GetDpiForMonitor") : nullptr;
    }
    if (!setCtx || !metrics || !forMonitor) return;
    HANDLE old = setCtx((HANDLE)(INT_PTR)-4);          // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, this thread only
    UINT dx = 0, dy = 0;
    if (SUCCEEDED(forMonitor(MonitorFromWindow(h, MONITOR_DEFAULTTOPRIMARY), 0 /* MDT_EFFECTIVE_DPI */, &dx, &dy)) && dx >= 96) {
        *big = metrics(SM_CXICON, dx);
        *small = metrics(SM_CXSMICON, dx);
    }
    if (old) setCtx(old);
}

// the icons at these sizes (loaded again only when the sizes change; the old ones stay alive: a window may still show
// them, and there is at most one pair per DPI change)
static bool load(int big, int small) {
    if (g_big && g_small && big == g_bigPx && small == g_smallPx) return true;
    HICON b = (HICON)LoadImageW(nullptr, g_ico, IMAGE_ICON, big, big, LR_LOADFROMFILE);
    HICON s = (HICON)LoadImageW(nullptr, g_ico, IMAGE_ICON, small, small, LR_LOADFROMFILE);
    if (!b || !s) {
        if (b) DestroyIcon(b);
        if (s) DestroyIcon(s);
        if (InterlockedIncrement(&g_failLogged) == 1)
            logf("window_icon: could not load %ls at %d / %d px (error %lu): the window keeps the game's own icon", g_ico, big, small, GetLastError());
        return false;
    }
    g_big = b; g_small = s; g_bigPx = big; g_smallPx = small;
    return true;
}

static bool send(HWND h, UINT msg, WPARAM wp, LPARAM lp, LRESULT* out) {
    DWORD_PTR r = 0;
    if (!SendMessageTimeoutW(h, msg, wp, lp, SMTO_ABORTIFHUNG | SMTO_BLOCK, g_cfg.sendTimeoutMs, &r)) return false;
    if (out) *out = (LRESULT)r;
    return true;
}

// one look: 1 = set now, 0 = already ours, -1 = no window yet / the window did not answer / no icon
static int tick() {
    HWND h = main_window();
    if (!h) return -1;
    int big, small;
    sizes_for(h, &big, &small);
    LRESULT curBig = 0, curSmall = 0;
    if (!send(h, WM_GETICON, ICON_BIG, 0, &curBig) || !send(h, WM_GETICON, ICON_SMALL, 0, &curSmall)) return -1;
    const bool newWindow = h != g_hwnd;
    const bool sizes = big != g_bigPx || small != g_smallPx;
    if (!newWindow && !sizes && g_big && (HICON)curBig == g_big && (HICON)curSmall == g_small) return 0;
    if (!load(big, small)) return -1;
    if (!send(h, WM_SETICON, ICON_BIG, (LPARAM)g_big, nullptr) || !send(h, WM_SETICON, ICON_SMALL, (LPARAM)g_small, nullptr)) return -1;
    const LONG n = InterlockedIncrement(&g_sets);
    if (newWindow) {
        logf("window_icon: set on the game window %p (%d + %d px), %lu ms after the hook started", (void*)h, big, small, GetTickCount() - g_t0);
    } else {
        const LONG r = InterlockedIncrement(&g_resets);
        if (r <= 20)
            logf("window_icon: the window's icon %s (it was %p); set ours again (%d + %d px; %ld times in all)",
                 sizes ? "needed other sizes (another DPI)" : "had been changed", (void*)curBig, big, small, n);
        else if (r == 21) logf("window_icon: set again more than 20 times; not logged any more");
    }
    g_hwnd = h;
    return 1;
}

static DWORD WINAPI watch(void*) {
    while (!g_stop) {
        tick();
        Sleep(GetTickCount() - g_t0 < g_cfg.fastForMs ? g_cfg.pollFastMs : g_cfg.pollMs);
    }
    return 0;
}

// dllDir: the folder of stonehearth_expanded.dll
static bool install(const wchar_t* dllDir) {
    g_t0 = GetTickCount();
    if (!find_ico(dllDir, g_ico, MAX_PATH)) {
        logf("window_icon: no stonehearth_expanded.ico next to the hook (%ls) nor in the checkout's assets\\logo: the window "
             "keeps the game's own icon", dllDir);
        return false;
    }
    HANDLE t = CreateThread(nullptr, 0, watch, nullptr, 0, nullptr);
    if (!t) { logf("window_icon: no worker thread (error %lu): the window keeps the game's own icon", GetLastError()); return false; }
    CloseHandle(t);
    logf("window_icon: ON (%ls): set on the game window once it exists, and again if anything resets it", g_ico);
    return true;
}

}   // namespace winicon
