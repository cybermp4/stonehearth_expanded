// launcher_status.h - start-up handshake with the Stonehearth Expanded launcher (docs\launcher_design.md section 5).
// Included by stonehearth_expanded.cpp.
//
// The launcher creates a 4 KB shared-memory block "Local\StonehearthExpanded.<token>.status" and an auto-reset event
// "Local\StonehearthExpanded.<token>.changed" and passes <token> in the environment as SHEXP_STATUS. We open both (if
// SHEXP_STATUS is missing - dev runs, Steam's Play button - nothing here does anything), write our progress and set
// the event. The launcher waits on that event and on the game process, and closes once the title menu is up. Writing a
// few bytes is all it costs; it keeps working when the launcher is gone. The layout must match
// launcher\src\GameStarter.cs (StatusChannel):
//   0 u32 magic 'SHEX'   4 u32 layout (1)   8 u32 stage   12 u32 reason   16 u64 qpc frequency
//  24 u64 qpc per stage [8]   88 char hook version [16]   104 wchar message [200]
#pragma once
#define SHEXP_HOOK_VERSION "1.0.0-beta3"

namespace lstatus {

enum : uint32_t { None = 0, HookLoaded = 1, Refused = 2, Installed = 3, UiConnected = 4, MenuReady = 5, GameReady = 6 };
#pragma pack(push, 1)
struct Block {
    uint32_t magic, layout, stage, reason;
    uint64_t freq;
    uint64_t qpc[8];
    char version[16];
    wchar_t message[200];
};
#pragma pack(pop)
static_assert(sizeof(Block) == 504, "layout v1");

static Block* g_blk;
static HANDLE g_evt;
static SRWLOCK g_lock = SRWLOCK_INIT;

static void open() {
    wchar_t tok[80];
    DWORD n = GetEnvironmentVariableW(L"SHEXP_STATUS", tok, 80);
    if (n == 0 || n >= 64) return;
    for (DWORD i = 0; i < n; i++) if (!iswxdigit(tok[i])) return;   // the launcher's token is hex
    wchar_t name[160];
    swprintf_s(name, L"Local\\StonehearthExpanded.%s.status", tok);
    HANDLE m = OpenFileMappingW(FILE_MAP_READ | FILE_MAP_WRITE, FALSE, name);
    if (!m) return;
    auto b = (Block*)MapViewOfFile(m, FILE_MAP_READ | FILE_MAP_WRITE, 0, 0, sizeof(Block));
    CloseHandle(m);                                         // the view keeps the section alive
    if (!b) return;
    if (b->magic != 0x58454853 || b->layout != 1) { UnmapViewOfFile(b); return; }
    swprintf_s(name, L"Local\\StonehearthExpanded.%s.changed", tok);
    g_evt = OpenEventW(EVENT_MODIFY_STATE, FALSE, name);
    LARGE_INTEGER f; QueryPerformanceFrequency(&f);
    b->freq = (uint64_t)f.QuadPart;
    strcpy_s(b->version, SHEXP_HOOK_VERSION);
    g_blk = b;
}

// stages only move forward (Refused always wins); reason / message are optional
static void stage(uint32_t s, uint32_t reason = 0, const wchar_t* msg = nullptr) {
    if (!g_blk || s >= 8) return;
    AcquireSRWLockExclusive(&g_lock);
    if (g_blk->stage != Refused && (s > g_blk->stage || s == Refused)) {
        LARGE_INTEGER t; QueryPerformanceCounter(&t);
        g_blk->qpc[s] = (uint64_t)t.QuadPart;
        g_blk->reason = reason;
        if (msg) wcsncpy_s(g_blk->message, msg, _TRUNCATE);
        MemoryBarrier();
        g_blk->stage = s;                                   // written last: the launcher reads the stage first
        if (g_evt) SetEvent(g_evt);
    }
    ReleaseSRWLockExclusive(&g_lock);
}

}   // namespace lstatus
