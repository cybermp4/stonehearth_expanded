// session_test_dll.dll for native\test\session_test.cpp: session.h inside a DLL with the hook's own DllMain rule, so the
// ExitProcess case runs the real DLL_PROCESS_DETACH (loader lock held, the heartbeat thread already terminated).
#include <windows.h>
#include "../hook/session.h"

static bool world_now() { return true; }
extern "C" __declspec(dllexport) int st_start(const wchar_t* dir, int beatMs, int pollMs, int world) {
    sess::g_beatMs = (DWORD)beatMs; sess::g_pollMs = (DWORD)pollMs;
    if (world) sess::g_isWorld = world_now;
    return sess::start(dir) ? 1 : 0;
}
BOOL APIENTRY DllMain(HMODULE, DWORD reason, LPVOID reserved) {
    if (reason == DLL_PROCESS_DETACH) sess::on_detach(reserved != nullptr);   // as stonehearth_expanded.cpp's DllMain
    return TRUE;
}
