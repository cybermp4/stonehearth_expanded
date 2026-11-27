/*
** lradiant_hookload.c - [Stonehearth Expanded] the Lua DLL starts the hook, so nothing is injected into the game
** (docs\distribution_architecture.md section 4.1; Defender quarantined the injecting starter as
** Behavior:Win32/DefenseEvasion.A!ml).
**
** The hook is loaded by a thread started from DllMain: it loads <game>\x64\stonehearth_expanded\stonehearth_expanded.dll - where the launcher
** installs it - with LoadLibraryExW on its full path and LOAD_LIBRARY_SEARCH_SYSTEM32: the hook imports only Windows
** DLLs, so its dependencies come from System32 only (beta 4, security re-check O4: until beta 3 the hook's own folder
** came first, where a d3d11.dll / dxgi.dll copy would have won), when all of these hold (lhl_will_load):
**   - the process image is <game>\x64\Stonehearth.exe or Stonehearth_Expanded.exe, next to this DLL;
**   - the command line has no " --type=" (Classic UI's CEF subprocesses run the same exe);
**   - SHEXP_NO_HOOK is not "1" and <game>\stonehearth_expanded\hook_off does not exist (kill switches for support and bug triage);
**   - the hook file exists (a missing hook only means no hook: the game starts as it would without it);
**   - no stonehearth_expanded.dll is loaded yet (a dev start through native\injector\stonehearth_expanded_inject.exe).
** Never a static import of the hook. (No DisableThreadLibraryCalls: this DLL links the static CRT, for which Microsoft
** documents that call as unsupported, and the game's original Lua DLL received thread notifications too.)
**
** The hash gate (2026-11-26, the A3 start tests: on Steam's Play the engine began hashing .smod files 1 ms after that
** hook was in, and the folder hook followed 24 ms later). The hook's load-time cache (stonehearth_expanded load_fixes.h,
** mod_hash_cache) must see the engine's FIRST mod hash; the hook thread and the engine's main thread start at the same
** moment, so being "early" is a race. When the hook will be loaded, DllMain - which runs before any engine code - also
** points the two hash functions (stonehearthd 0x70F3F0: a .smod, 0x70EB50: a folder mod) at a gate here: the first 5
** bytes (mov [rsp+10h],rdx) go to a trampoline, the entry becomes jmp -> gate. A hash call that comes before the hook
** has registered waits there (bounded, LHL_GATE_MS); the hook registers both detours in ONE call (radiant_hookgate),
** so both switch at the same moment; if it never does (refused, kill switch, failed load), the gate opens to the
** originals. Only on the 1.1.0.949 engine (TimeDateStamp / SizeOfImage) with the expected prologue bytes. Everything in
** DllMain is loader-lock safe: no library loading, no waiting (memory protection, a near allocation, an event).
** Test only: SHEXP_TEST_HOOK_DELAY_MS=<1-10000> makes the loader thread wait that long before it loads the hook (a slow
** PC / a slow first load of the hook, launcher\test\start_paths_test.ps1 -GateDelays): the engine's first hashes then
** meet the gate before the hook is there. Unset (players) it does nothing.
*/
#include <windows.h>
#include <wchar.h>
#include <string.h>

typedef unsigned long long lhl_u64;
typedef lhl_u64 (*lhl_hash_t)(lhl_u64, lhl_u64);

#define LHL_GATE_MS 2000     /* the longest a hash call waits for the hook (a miss costs more: see the hook's docs) */

static HMODULE lhl_self;

/* ---- the gate (core, also used by native\test\hashgate_test.cpp with LHL_TEST) */
static unsigned char* volatile lhl_site[2];
static lhl_hash_t volatile lhl_target[2];      /* the hook's detours; NULL = the originals */
static lhl_hash_t lhl_orig[2];                 /* trampolines: the 5 stolen bytes + jmp back to site + 5 */
static volatile LONG lhl_armed, lhl_open;
static HANDLE lhl_ready;                       /* manual reset: set when the hook registered or the gate gave up */
static volatile LONG lhl_waits, lhl_timeouts, lhl_calls;
static volatile LONG64 lhl_tArm, lhl_tFirstCall, lhl_tOpen, lhl_waitMax100ns;   /* 100 ns units (lhl_now) */
static volatile LONG lhl_deadlineSet; static volatile LONG64 lhl_deadline;
/* why the gate is (not) armed - radiant_hookgate_stats [7], the hook's log: 0 not tried (the hook is not ours to load),
   1 armed, -1 no stonehearthd.dll, -2 not the 1.1.0.949 engine (headers, TimeDateStamp, SizeOfImage), -3 the bytes at
   a hash site differ, -4 no near memory / no event. Nothing is written into the engine unless it ends as 1. */
static volatile LONG lhl_armResult;
#define LHL_ENGINE_STAMP 0x5C33BC76u   /* = stonehearth_expanded kEngineTimeDateStamp / kEngineSizeOfImage */
#define LHL_ENGINE_SIZE  0x3B31000u
#define LHL_RVA_HASH_SMOD   0x70F3F0u  /* = stonehearth_expanded load_fixes.h kSiteModHashFile / kSiteModHashDir */
#define LHL_RVA_HASH_FOLDER 0x70EB50u

/* the performance counter in 100 ns units (the system time can step in 15.6 ms ticks: too coarse for the margins) */
static LONG64 lhl_now(void) {
  LARGE_INTEGER c, f;
  QueryPerformanceCounter(&c); QueryPerformanceFrequency(&f);
  return (c.QuadPart / f.QuadPart) * 10000000 + (c.QuadPart % f.QuadPart) * 10000000 / f.QuadPart;
}

static void lhl_wait(void) {
  LONG64 now = lhl_now(), dl, waited;
  DWORD left;
  InterlockedCompareExchange64(&lhl_tFirstCall, now, 0);
  if (lhl_open) return;
  if (InterlockedCompareExchange(&lhl_deadlineSet, 1, 0) == 0) InterlockedExchange64(&lhl_deadline, now + (LONG64)LHL_GATE_MS * 10000);
  while (!lhl_deadline) Sleep(0);
  dl = lhl_deadline;
  left = dl > now ? (DWORD)((dl - now) / 10000) + 1 : 0;
  if (WaitForSingleObject(lhl_ready, left) != WAIT_OBJECT_0 && !lhl_open) {
    InterlockedIncrement(&lhl_timeouts);
    InterlockedCompareExchange64(&lhl_tOpen, lhl_now(), 0);
    InterlockedExchange(&lhl_open, 1);         /* give up: the originals (until the hook registers, if it ever does) */
    SetEvent(lhl_ready);
  }
  waited = lhl_now() - now;
  InterlockedIncrement(&lhl_waits);
  for (;;) { LONG64 m = lhl_waitMax100ns; if (waited <= m || InterlockedCompareExchange64(&lhl_waitMax100ns, waited, m) == m) break; }
}
static lhl_u64 lhl_gate(int k, lhl_u64 a, lhl_u64 b) {
  lhl_hash_t f;
  InterlockedIncrement(&lhl_calls);
  if (!lhl_open) lhl_wait(); else InterlockedCompareExchange64(&lhl_tFirstCall, lhl_now(), 0);
  f = lhl_target[k];
  if (!f) f = lhl_orig[k];
  return f(a, b);
}
static lhl_u64 lhl_gate0(lhl_u64 a, lhl_u64 b) { return lhl_gate(0, a, b); }
static lhl_u64 lhl_gate1(lhl_u64 a, lhl_u64 b) { return lhl_gate(1, a, b); }

static void lhl_abs_jmp(unsigned char* p, const void* to) { p[0] = 0xFF; p[1] = 0x25; memset(p + 2, 0, 4); memcpy(p + 6, &to, 8); }
/* free memory within +-1.75 GB of `near` for the stubs (the 5-byte jmp at the site must reach them) */
static unsigned char* lhl_alloc_near(unsigned char* nearp) {
  SYSTEM_INFO si; ULONG_PTR gran, t, off, a; int dir;
  GetSystemInfo(&si); gran = si.dwAllocationGranularity; t = (ULONG_PTR)nearp & ~(gran - 1);
  for (dir = -1; dir <= 1; dir += 2)
    for (off = gran; off < 0x70000000; off += gran) {
      MEMORY_BASIC_INFORMATION mbi; void* p;
      if (dir < 0 && off > t) break;
      a = dir < 0 ? t - off : t + off;
      if (!VirtualQuery((void*)a, &mbi, sizeof(mbi)) || mbi.State != MEM_FREE) continue;
      p = VirtualAlloc((void*)a, 4096, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);   /* never writable + executable */
      if (p) return (unsigned char*)p;
    }
  return NULL;
}
static int lhl_fits(const unsigned char* from_next, const unsigned char* to) { LONG64 d = (LONG64)(to - from_next); return d >= -0x7FFFFFFFLL && d <= 0x7FFFFFFFLL; }

/* point site0 / site1 (each starting with `expect`, the first 5 bytes one whole position-independent instruction) at
   the gate. Called with no engine code running (DllMain) or, in the test, with no thread in the sites. 1 = armed. */
static int lhl_arm(unsigned char* site0, unsigned char* site1, const unsigned char* expect0, const unsigned char* expect1, size_t expectLen) {
  unsigned char* page; unsigned char* sites[2]; const void* gates[2]; int k; DWORD old, old0, old1;
  sites[0] = site0; sites[1] = site1; gates[0] = (const void*)lhl_gate0; gates[1] = (const void*)lhl_gate1;
  if (lhl_armed || !site0 || !site1) return 0;
  /* both sites are compared before anything is written: one mismatch and neither is touched */
  if (memcmp(site0, expect0, expectLen) != 0 || memcmp(site1, expect1, expectLen) != 0) { lhl_armResult = -3; return 0; }
  page = lhl_alloc_near(site0);
  if (!page || !lhl_fits(site0 + 5, page) || !lhl_fits(site1 + 5, page + 4096)) { if (page) VirtualFree(page, 0, MEM_RELEASE); lhl_armResult = -4; return 0; }
  lhl_ready = CreateEventW(NULL, TRUE, FALSE, NULL);
  if (!lhl_ready) { VirtualFree(page, 0, MEM_RELEASE); lhl_armResult = -4; return 0; }
  for (k = 0; k < 2; k++) {
    unsigned char* stub = page + k * 64; unsigned char* tramp = stub + 16;
    lhl_abs_jmp(stub, gates[k]);                 /* site -> stub -> the gate */
    memcpy(tramp, sites[k], 5);                  /* the stolen instruction */
    lhl_abs_jmp(tramp + 5, sites[k] + 5);        /* ... and back */
  }
  /* written once while only writable, then only executable: the page is never writable and executable at once. If
     that fails nothing has been written into the engine yet: give up. */
  if (!VirtualProtect(page, 4096, PAGE_EXECUTE_READ, &old)) { VirtualFree(page, 0, MEM_RELEASE); CloseHandle(lhl_ready); lhl_ready = NULL; lhl_armResult = -4; return 0; }
  FlushInstructionCache(GetCurrentProcess(), page, 4096);
  /* both sites writable first: if either cannot be, neither is written */
  if (!VirtualProtect(site0, 5, PAGE_EXECUTE_READWRITE, &old0)) { VirtualFree(page, 0, MEM_RELEASE); CloseHandle(lhl_ready); lhl_ready = NULL; lhl_armResult = -4; return 0; }
  if (!VirtualProtect(site1, 5, PAGE_EXECUTE_READWRITE, &old1)) {
    VirtualProtect(site0, 5, old0, &old0); VirtualFree(page, 0, MEM_RELEASE); CloseHandle(lhl_ready); lhl_ready = NULL; lhl_armResult = -4; return 0;
  }
  for (k = 0; k < 2; k++) { lhl_orig[k] = (lhl_hash_t)(page + k * 64 + 16); lhl_site[k] = sites[k]; }   /* the trampolines */
  InterlockedExchange64(&lhl_tArm, lhl_now());
  lhl_armed = 1; lhl_armResult = 1;
  for (k = 0; k < 2; k++) {
    unsigned char patch[5]; LONG rel = (LONG)((page + k * 64) - (sites[k] + 5));
    patch[0] = 0xE9; memcpy(patch + 1, &rel, 4);
    memcpy(sites[k], patch, 5);
  }
  VirtualProtect(site1, 5, old1, &old1);         /* (reverse order: right even when both sites share a page) */
  VirtualProtect(site0, 5, old0, &old0);
  FlushInstructionCache(GetCurrentProcess(), site0, 5);
  FlushInstructionCache(GetCurrentProcess(), site1, 5);
  return 1;
}
/* the engine image at `eng` (stonehearthd.dll's base): the gate only on the 1.1.0.949 build - the same identity check as
   the hook's (MZ / PE headers, x64, TimeDateStamp, SizeOfImage), then lhl_arm's byte check at both sites. Any mismatch:
   nothing is written, the gate stays unarmed (the engine runs untouched; the hook then decides by its own checks). */
static int lhl_arm_image(unsigned char* eng) {
  static const unsigned char e0[16] = { 0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x53,0x56,0x57,0x48,0x81,0xEC };
  static const unsigned char e1[16] = { 0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x53,0x56,0x57,0x41,0x54,0x41 };
  const IMAGE_DOS_HEADER* dos = (const IMAGE_DOS_HEADER*)eng; const IMAGE_NT_HEADERS64* nt;
  if (!eng) { lhl_armResult = -1; return 0; }
  if (dos->e_magic != IMAGE_DOS_SIGNATURE || dos->e_lfanew < (LONG)sizeof(IMAGE_DOS_HEADER) || dos->e_lfanew > 0x400) { lhl_armResult = -2; return 0; }
  nt = (const IMAGE_NT_HEADERS64*)(eng + dos->e_lfanew);
  if (nt->Signature != IMAGE_NT_SIGNATURE || nt->FileHeader.Machine != IMAGE_FILE_MACHINE_AMD64 ||
      nt->OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC ||
      nt->FileHeader.TimeDateStamp != LHL_ENGINE_STAMP || nt->OptionalHeader.SizeOfImage != LHL_ENGINE_SIZE) { lhl_armResult = -2; return 0; }
  return lhl_arm(eng + LHL_RVA_HASH_SMOD, eng + LHL_RVA_HASH_FOLDER, e0, e1, 16);
}
/* opens the gate to the originals (the hook was not loaded, or will not register) */
static void lhl_release(void) {
  if (!lhl_armed || lhl_open) return;
  InterlockedCompareExchange64(&lhl_tOpen, lhl_now(), 0);
  InterlockedExchange(&lhl_open, 1);
  SetEvent(lhl_ready);
}

#ifdef __cplusplus
extern "C" {
#endif
/* The hook: register its two detours (NULL = keep the original) and get the originals' trampolines. Both are switched
   before the gate opens, so the engine never sees one hook without the other. Returns 1 when the gate is armed (the
   sites are the gate's: the hook must not patch them itself), 0 when it is not (patch them as usual). */
int radiant_hookgate(void* detour0, void* detour1, void** orig0, void** orig1) {
  if (!lhl_armed) return 0;
  if (orig0) *orig0 = (void*)lhl_orig[0];
  if (orig1) *orig1 = (void*)lhl_orig[1];
  MemoryBarrier();
  lhl_target[0] = (lhl_hash_t)detour0;
  lhl_target[1] = (lhl_hash_t)detour1;
  MemoryBarrier();
  InterlockedCompareExchange64(&lhl_tOpen, lhl_now(), 0);
  InterlockedExchange(&lhl_open, 1);
  SetEvent(lhl_ready);
  return 1;
}
/* For the hook's log: out[0] armed, [1] calls, [2] calls that waited, [3] timeouts, [4] longest wait (ms), [5] first call,
   [6] gate opened (ms after the gate was armed, -1 = not yet), [7] why (not) armed (lhl_armResult); returns the number
   of values written. */
int radiant_hookgate_stats(double* out, int n) {
  double v[8]; int i;
  v[0] = lhl_armed; v[1] = lhl_calls; v[2] = lhl_waits; v[3] = lhl_timeouts; v[4] = lhl_waitMax100ns / 10000.0;
  v[5] = lhl_tFirstCall && lhl_tArm ? (lhl_tFirstCall - lhl_tArm) / 10000.0 : -1;
  v[6] = lhl_tOpen && lhl_tArm ? (lhl_tOpen - lhl_tArm) / 10000.0 : -1;
  v[7] = lhl_armResult;
  for (i = 0; i < n && i < 8; i++) out[i] = v[i];
  return i;
}
#ifdef __cplusplus
}
#endif

#ifndef LHL_TEST
/* ---- the hook loader */
/* dir of `path` (cut at the last backslash); FALSE if there is none */
static BOOL lhl_cut(wchar_t* path, wchar_t** name) {
  wchar_t* s = wcsrchr(path, L'\\');
  if (!s) return FALSE;
  *s = 0;
  if (name) *name = s + 1;
  return TRUE;
}
/* the guards; `hook` gets the hook's full path */
static BOOL lhl_will_load(wchar_t* hook) {
  wchar_t x64[MAX_PATH], exe[MAX_PATH], game[MAX_PATH], path[MAX_PATH], env[8];
  wchar_t* exeName = NULL;
  DWORD n, a;
  n = GetModuleFileNameW(lhl_self, x64, MAX_PATH);                 /* <game>\x64 = this DLL's folder */
  if (n == 0 || n >= MAX_PATH || !lhl_cut(x64, NULL)) return FALSE;
  n = GetModuleFileNameW(NULL, exe, MAX_PATH);                     /* the game's exe, in the same folder */
  if (n == 0 || n >= MAX_PATH || !lhl_cut(exe, &exeName)) return FALSE;
  if (_wcsicmp(exe, x64) != 0) return FALSE;
  if (_wcsicmp(exeName, L"Stonehearth.exe") != 0 && _wcsicmp(exeName, L"Stonehearth_Expanded.exe") != 0) return FALSE;
  if (wcsstr(GetCommandLineW(), L" --type=") != NULL) return FALSE;  /* not a CEF subprocess */
  n = GetEnvironmentVariableW(L"SHEXP_NO_HOOK", env, 8);            /* kill switches */
  if (n == 1 && env[0] == L'1') return FALSE;
  wcscpy_s(game, MAX_PATH, x64);
  if (!lhl_cut(game, NULL)) return FALSE;
  if (swprintf_s(path, MAX_PATH, L"%s\\stonehearth_expanded\\hook_off", game) < 0) return FALSE;
  if (GetFileAttributesW(path) != INVALID_FILE_ATTRIBUTES) return FALSE;
  if (swprintf_s(hook, MAX_PATH, L"%s\\stonehearth_expanded\\stonehearth_expanded.dll", x64) < 0) return FALSE;   /* the hook */
  a = GetFileAttributesW(hook);
  if (a == INVALID_FILE_ATTRIBUTES || (a & FILE_ATTRIBUTE_DIRECTORY)) return FALSE;
  return GetModuleHandleW(L"stonehearth_expanded.dll") == NULL;
}
/* the engine's two hash functions (stonehearthd.dll is mapped - it imports us - but none of its code has run yet) */
static void lhl_arm_engine(void) { lhl_arm_image((unsigned char*)GetModuleHandleW(L"stonehearthd.dll")); }
static wchar_t lhl_hook[MAX_PATH];
static DWORD WINAPI lhl_thread(LPVOID unused) {
  wchar_t delay[16]; DWORD n;
  (void)unused;
  n = GetEnvironmentVariableW(L"SHEXP_TEST_HOOK_DELAY_MS", delay, 16);   /* test only (header): a late hook */
  if (n > 0 && n < 16) { long ms = wcstol(delay, NULL, 10); if (ms > 0 && ms <= 10000) Sleep((DWORD)ms); }
  if (GetModuleHandleW(L"stonehearth_expanded.dll") != NULL || !LoadLibraryExW(lhl_hook, NULL, LOAD_LIBRARY_SEARCH_SYSTEM32))
    lhl_release();                               /* no hook from us: never hold the engine's hashes */
  return 0;
}

/* compiled as C++ (/TP, like the rest of this DLL): C linkage, or the CRT's default DllMain would be linked instead */
#ifdef __cplusplus
extern "C"
#endif
BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, LPVOID reserved) {
  (void)reserved;
  if (reason == DLL_PROCESS_ATTACH) {
    HANDLE t;
    lhl_self = (HMODULE)inst;
    if (!lhl_will_load(lhl_hook)) return TRUE;
    lhl_arm_engine();                            /* before any engine code runs: the gate (see the top) */
    t = CreateThread(NULL, 0, lhl_thread, NULL, 0, NULL);
    if (t) CloseHandle(t); else lhl_release();
  }
  return TRUE;
}
#endif
