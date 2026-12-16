// stonehearth_expanded.cpp - Stonehearth performance instrumentation DLL (measurement only; does not change game behaviour).
//
// Injected by stonehearth_expanded_inject.exe into C:\Dev\Stonehearth\x64\Stonehearth.exe only.
// Hooks (all verified byte-for-byte against build 1.1.0.949 x64 before patching):
//   1. stonehearthd+0x717D80  ResourceManager alias resolver:
//        std::string* Resolve(ResourceManager* self, std::string* out, const std::string& mod, const std::string& alias)
//      -> per-alias call count, time, misses (C++ exception escaping = alias not found), Lua call site.
//   2. stonehearthd+0x7843F0  server "calling lua update" (void(longlong self, uint32 arg))
//      -> duration of every Lua update, plus alias calls/time inside each one.
//   3. IAT entry lua_tolstring in stonehearthd.dll (lua-5.1.5.dll export)
//      -> remembers the last converted "mod:alias"-looking string + lua_State per thread, so the resolver hook can
//         attribute a lookup to the Lua source line that requested it (only when the strings match).
// Output: C:\Dev\StonehearthPerf\runs\<timestamp>\ (hook.log, slow_updates.tsv, alias_stats.tsv, sites.tsv, ...)
// Kill switch: create C:\Dev\StonehearthPerf\hook\DISABLE  -> the DLL loads but installs nothing.

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <tlhelp32.h>
#include <psapi.h>
#pragma comment(lib, "psapi.lib")
#pragma comment(lib, "winmm.lib")                    // timeBeginPeriod (native sampler)
#include <timeapi.h>
#include <intrin.h>
#include <smmintrin.h>   // SSE4.1 (cube_round_fix; used only after a CPUID check)
#include <cmath>
#include <unordered_set>
#include <cstdint>
#include <cstdarg>
#include <cstdio>
#include <share.h>
#include <cstring>
#include <string>
#include <unordered_map>
#include <vector>
#include <algorithm>
#include <map>
#include "lua_slab.h"
#include "codemem.h"       // the code we make: written RW, sealed RX before use, never RWX (W^X, beta 4)
#include "tpl_header.h"    // tpl_hdr: header-only view of building template files
#include "join_zlib.h"     // join_zlib_level: the join burst's zlib level (docs\join_freeze.md fix A; features parse + hooks)
#include "mimalloc.h"      // third_party\mimalloc (MIT), built from src\static.c into this DLL (eng_alloc=1)

// ----------------------------------------------------------------------------------------------------------------
// Build identity (verified before any patching)
// ----------------------------------------------------------------------------------------------------------------
static const DWORD kEngineTimeDateStamp = 0x5C33BC76;   // stonehearthd.dll 2019-01-07, 1.1.0.949 x64
static const DWORD kEngineSizeOfImage   = 0x03B31000;
// Hook sites: RVA, first 16 bytes (verified before patching), bytes stolen (whole instructions, hand-decoded)
struct Site { uint32_t rva; uint8_t expect[16]; uint8_t stolen; const char* name; };
static const Site kSiteResolveAlias = { 0x717D80, {0x48,0x89,0x54,0x24,0x10,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}, 5, "ResourceManager::ResolveAlias" };
static const Site kSiteLuaUpdate    = { 0x7843F0, {0x48,0x8B,0xC4,0x89,0x50,0x10,0x48,0x89,0x48,0x08,0x53,0x56,0x57,0x41,0x54,0x41}, 6, "Simulation::CallLuaUpdate" };
// Server main-loop phases (see docs §15)
static const Site kSiteIter    = { 0x76BD30, {0x48,0x89,0x5C,0x24,0x18,0x57,0x48,0x83,0xEC,0x40,0x48,0x8B,0xD9,0xE8,0x17,0xC2}, 5, "Simulation::LoopIteration" };
static const Site kSiteMsgs    = { 0x77CEF0, {0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41}, 5, "Simulation::ProcessMessages" };
static const Site kSiteTick    = { 0x76AC00, {0x40,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C}, 5, "Simulation::GameTick" };
static const Site kSiteTimers  = { 0x793F70, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24}, 6, "TimeTracker::Advance" };
static const Site kSitePhys    = { 0x77C820, {0x40,0x57,0x48,0x83,0xEC,0x40,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6, "Simulation::PhysicsUpkeep" };
static const Site kSiteJobs    = { 0x77B4B0, {0x40,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xAC}, 5, "Simulation::ProcessJobs" };
static const Site kSiteTraces  = { 0x76EAC0, {0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41}, 5, "Simulation::FireLuaTraces" };
static const Site kSiteNet     = { 0x77C8E0, {0x48,0x8B,0xC4,0x55,0x57,0x41,0x54,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24,0x80}, 5, "Simulation::SendClientUpdates" };
// Job Work() implementations (vtable slot 2) and the base Tasklet::Work (census by vtable)
enum JobType { JB_ASTAR, JB_BFS, JB_ITEMPATH, JB_ITEMFINDER, JB_ITEMFILTER, JB_LUAJOB, JB_SPATIALFILL, JB_TOPOLOGY, JB_ADJACENCY, JB_COUNT };
static const Site kJobSites[JB_COUNT] = {
    { 0xB50020,  {0x41,0x56,0x48,0x83,0xEC,0x40,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6, "AStarPathFinder::Work" },
    { 0xB6E3A0,  {0x48,0x8B,0xC4,0x44,0x88,0x40,0x18,0x89,0x50,0x10,0x55,0x53,0x56,0x57,0x41,0x54}, 7, "BfsPathFinder::Work" },
    { 0xB5CC90,  {0x48,0x8B,0xC4,0x44,0x88,0x40,0x18,0x89,0x50,0x10,0x48,0x89,0x48,0x08,0x55,0x53}, 7, "ItemPathFinder::Work" },
    { 0xB7D7D0,  {0x48,0x8B,0xC4,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D}, 5, "ItemFinder::Work" },
    { 0x17ED920, {0x48,0x8B,0xC4,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D}, 5, "ItemFilterFinder::Work" },
    { 0xB717A0,  {0x48,0x8B,0xC4,0x48,0x89,0x48,0x08,0x57,0x41,0x56,0x41,0x57,0x48,0x81,0xEC,0xF0}, 7, "LuaJob::Work" },
    { 0xB34050,  {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xAC,0x24}, 6, "SpatialCacheFiller::Work" },
    { 0xB0E2D0,  {0x48,0x8B,0xC4,0x44,0x88,0x40,0x18,0x48,0x89,0x48,0x08,0x55,0x56,0x57,0x41,0x54}, 7, "TopologyService::Work" },
    { 0xB20070,  {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24}, 6, "AdjacencyService::Work" },
};
// Parallel A* (Stage A/B): migration points, tile lock, scheduler run-one
// v7 (astar_parallel=2) adds: NAV = a read-only accessor needs a nav write, DOOR = door filter cache miss (Lua), DST = an invalid
// destination would be erased, PATH = path building (just before OnSolved), TRIP = a tripwire (an engine nav function reached
// on a worker outside the read-only accessors). NAV / DOOR / DST / TRIP / LUA park mid-step: they end the round (T1).
enum MigrateReason { MIG_SOLVED, MIG_EXHAUSTED, MIG_TILE_CREATE, MIG_LUA, MIG_NAVWAIT, MIG_NAV, MIG_DOOR, MIG_DST, MIG_PATH, MIG_TRIP, MIG_COUNT };
static const char* kMigNames[MIG_COUNT] = { "solved_handler", "exhausted_handler", "tile_create", "lua_api", "nav_wait", "nav_write",
                                            "door_cache_miss", "invalid_destination", "path_build", "tripwire" };
static inline bool mig_mid_step(int r) { return r == MIG_LUA || r == MIG_NAVWAIT || r == MIG_NAV || r == MIG_DOOR || r == MIG_DST || r == MIG_TRIP; }
// A* mutators hooked with pre-call stubs (v5 early completion); the stub passes (kind, rcx, rdx) to mut_pre()
enum MutKind { MK_RESTART, MK_START, MK_ADD_DST, MK_REMOVE_DST, MK_DST_CHANGED, MK_REMOVE_DST_INT, MK_DESTROY, MK_COUNT };
static const char* kMutNames[MK_COUNT] = { "restart", "start", "add_destination", "remove_destination", "dst_changed",
                                           "remove_destination_internal", "destroy" };
static const Site kSiteSolved     = { 0xB4D7E0, {0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54}, 5, "AStar::OnSolved" };
static const Site kSiteExhausted  = { 0xB4CAB0, {0x40,0x55,0x53,0x56,0x57,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8B,0xEC,0x48,0x83}, 5, "AStar::OnExhausted" };
// v7: path building (the step calls it at 0xB51399 right before OnSolved at 0xB513AA): a migration point, so the path is built
// on the main thread (not yet decoded for thread safety)
static const Site kSitePathBuild  = { 0xB49600, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24}, 6, "AStar::BuildPath" };
static const Site kSiteTileCreate = { 0x652B00, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8B,0xEC,0x48}, 6, "NavGrid::CreateTile" };
static const Site kSiteTileIter   = { 0x67A810, {0x4C,0x89,0x4C,0x24,0x20,0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x54,0x24,0x10,0x48}, 5, "NavGridTile::IterateTrackers" };
static const Site kSiteRunOne     = { 0xB733E0, {0x40,0x55,0x56,0x57,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24,0xC0,0x48,0x81,0xEC}, 6, "FairTaskScheduler::RunOne" };
static const Site kSiteTaskletWork = { 0xB31E90, {0xFF,0x41,0x4C,0x89,0x51,0x48,0xC3,0xCC,0xCC,0xCC,0xCC,0xCC,0xCC,0xCC,0xCC,0xCC}, 6, "Tasklet::Work(base)" };
static const Site kSiteIdle    = { 0x76B650, {0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41}, 5, "Simulation::IdleUntilDeadline" };
static const Site kSiteGc      = { 0xC74010, {0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x74,0x24,0x10,0x57,0x48,0x83,0xEC,0x20,0x83}, 5, "ScriptHost::GcWithDeadline" };
// core/caching_allocator.cpp: small-object pool (free lists per size < 512 B at +0x38, big-block cache at +0x1060),
// NOT thread-safe; A* containers allocate from a shared instance (pointer at container+0x30). Stage B crash 08:17.
static const Site kSiteCAlloc  = { 0x1551A80, {0x48,0x01,0x11,0x48,0x81,0xFA,0x00,0x02,0x00,0x00,0x0F,0x82,0xDD,0x64,0xAB,0xFE}, 10, "CachingAllocator::Allocate" };
// NavGrid::FindTile (non-creating lookup): reads AND writes the grid's one-entry tile cache (+0x158 coords, +0x168 tile,
// +0x1D0/+0x1D8 iterator) exactly like GridTile 0x652B00 -> unlocked concurrent calls return the wrong tile (assert at
// a_star_path_finder.cpp:49, run 08:21). Locked + per-thread tile cache while >1 executor runs.
static const Site kSiteTileLookup = { 0x6531B0, {0x48,0x89,0x5C,0x24,0x10,0x57,0x48,0x83,0xEC,0x40,0x48,0x8B,0xFA,0x48,0x8B,0xD9}, 5, "NavGrid::FindTile" };
// Tile "reads" that mutate (v6): Touch 0x67CD10 = LRU stamp tile+0x110 + lazy alloc of subspace data tile+0x68 (0x9C8 B);
// Ensure 0x67CA30 = refresh tile + its y+-1 neighbours (rebuild/realloc when stale; with flag=1 frees neighbour data
// it materialized). Crash 08:34 = two workers rebuilding the same stale tile.
static const Site kSiteTileTouch  = { 0x67CD10, {0x40,0x57,0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6, "NavGridTile::Touch" };
static const Site kSiteTileEnsure = { 0x67CA30, {0x4C,0x8B,0xDC,0x53,0x41,0x57,0x48,0x83,0xEC,0x68,0x48,0x83,0x79,0x68,0x00,0x44}, 6, "NavGridTile::EnsureCurrent" };
// FilterResultCache::set_filter_fn (Lua binding; this, ret, description, fn): stores the description at frc+0x90.
// AiService:create_filter_result_cache (ai_service.lua:645) makes EVERY cache INVALIDATE_ON_MOVE|INVALIDATE_ON_PLAYER_ID
// (flags at frc+0x10, bit0 = move, bit1 = player id). Door filters (vanilla: hostility; ACE: + size/pasture tag) don't
// depend on location, so every step a visitor takes threw its cached door answer away -> door Lua ~100x/tick.
static const Site kSiteFrcSetFn = { 0xB8AD40, {0x48,0x8B,0xC4,0x4C,0x89,0x48,0x20,0x56,0x57,0x41,0x56,0x48,0x81,0xEC,0xB0,0x00}, 7, "FilterResultCache::set_filter_fn" };
// ---- UI-stuck / JSON corruption fix (2026-11-16). The Lua->JSON value converter (lambda 0x180C69920, used by the
// converter FUN_180C51500 on BOTH the client and the server thread) returns SHARED function-static libjson nodes for
// common values: "userdata", "function", TRUE, FALSE, null-ish, empty array, empty object (slots below hold the
// internalJSONNode*). It bumps their refcount (+0x60) with a plain non-atomic `+= 1`, and JSONNode release
// FUN_1801B3030 decrements and deletes at 0. Concurrent conversions lose updates -> a shared node (e.g. TRUE) gets
// freed while in use -> booleans serialize as garbage/empty ({"is_host":,...}), call results are lost (UI waits
// forever = "stuck UI after load"), and set_name on freed nodes crashes (dump 10:39, FUN_180C51500+0x749).
// Fix: pin those refcounts at 2^40 every server frame, and never release/delete one of these nodes.
static const uint32_t kJsonStaticRvas[] = { 0x3960648, 0x3960658, 0x3960668, 0x3960678, 0x3960688, 0x3960698, 0x39606A8, 0x39606B8 };
static const Site kSiteJsonRelease = { 0x1B3030, {0x40,0x53,0x48,0x83,0xEC,0x50,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6, "JSONNode::release" };
static const Site kSiteCFree   = { 0x1551AA0, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x83,0xEC,0x70}, 6, "CachingAllocator::Deallocate" };

// Paths, set by init_paths at run time so the shipped DLL carries no local path.
// Player install (Stonehearth Expanded launcher: features.ini next to this DLL, no SHEXP_FEATURES in the environment):
// <game>\x64\stonehearth_expanded\features.ini then features.user.ini (the player's changes), kill switch <game>\x64\stonehearth_expanded\DISABLE,
// logs in <game>\stonehearth_expanded\logs (last 5).
// Dev run (the bench / playtest tools set SHEXP_FEATURES; the dev injector loads the DLL from <checkout>\hook\build):
// <main>\hook\features.ini (SHEXP_FEATURES, when set, wins in load_features), kill switch <main>\hook\DISABLE, run
// folders in <main>\runs. <main> is SHEXP_DEV_ROOT when set, else the checkout this DLL was built in; a git worktree
// (its .git is a file "gitdir: <main>/.git/worktrees/<name>") maps to its main checkout, so every build's run folders
// land in the one runs\ folder the tools read (tools\uihost_game_test.ps1 $hookRuns, bench_run's $Runs).
static wchar_t g_runsRootBuf[MAX_PATH];
static wchar_t g_killSwitchBuf[MAX_PATH];
static wchar_t g_featuresBuf[MAX_PATH];
static const wchar_t* kRunsRoot   = g_runsRootBuf;
static const wchar_t* kKillSwitch = g_killSwitchBuf;
static const wchar_t* kFeatures   = g_featuresBuf;   // lines like "alias=0"
static bool g_playerMode;
static wchar_t g_userFeatures[MAX_PATH];
static wchar_t g_shexpDir[MAX_PATH];   // player mode: <game>\stonehearth_expanded (session.json, names_file.h, logs); empty in dev runs
// dev run: <main> from SHEXP_DEV_ROOT, else from this DLL's folder (<checkout>\hook\build -> <checkout>, worktree -> main)
static void dev_paths(const wchar_t* dllDir) {
    wchar_t root[MAX_PATH] = {};
    DWORD n = GetEnvironmentVariableW(L"SHEXP_DEV_ROOT", root, MAX_PATH);
    if (n == 0 || n >= MAX_PATH) {
        root[0] = 0;
        if (dllDir && dllDir[0]) {
            wcscpy_s(root, dllDir);
            for (int i = 0; i < 2; i++) if (wchar_t* s = wcsrchr(root, L'\\')) *s = 0;
            wchar_t g[MAX_PATH]; swprintf_s(g, L"%s\\.git", root);
            DWORD a = GetFileAttributesW(g);
            if (a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY)) {
                if (FILE* f = _wfsopen(g, L"r", _SH_DENYNO)) {
                    char line[2 * MAX_PATH] = {};
                    if (fgets(line, sizeof(line), f) && !strncmp(line, "gitdir: ", 8)) {
                        char* p = line + 8; p[strcspn(p, "\r\n")] = 0;
                        for (char* c = p; *c; c++) if (*c == '/') *c = '\\';
                        if (char* w = strstr(p, "\\.git\\worktrees\\")) {
                            *w = 0;
                            wchar_t mainRoot[MAX_PATH];
                            if (MultiByteToWideChar(CP_UTF8, 0, p, -1, mainRoot, MAX_PATH) > 0) wcscpy_s(root, mainRoot);
                        }
                    }
                    fclose(f);
                }
            }
        }
    }
    swprintf_s(g_featuresBuf, L"%s\\hook\\features.ini", root);
    swprintf_s(g_killSwitchBuf, L"%s\\hook\\DISABLE", root);
    swprintf_s(g_runsRootBuf, L"%s\\runs", root);
}
static void init_paths() {
    wchar_t dir[MAX_PATH] = {};
    HMODULE self = nullptr;
    if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)&init_paths, &self)) {
        DWORD n = GetModuleFileNameW(self, dir, MAX_PATH);
        wchar_t* slash = (n && n < MAX_PATH) ? wcsrchr(dir, L'\\') : nullptr;
        if (slash) *slash = 0; else dir[0] = 0;
    }
    wchar_t env[8];
    if (GetEnvironmentVariableW(L"SHEXP_FEATURES", env, 8) > 0 || !dir[0]) { dev_paths(dir); return; }   // dev run (bench / playtest tools)
    wchar_t f[MAX_PATH]; swprintf_s(f, L"%s\\features.ini", dir);
    if (GetFileAttributesW(f) == INVALID_FILE_ATTRIBUTES) { dev_paths(dir); return; }   // no features.ini next to us: a dev build folder
    g_playerMode = true;
    wcscpy_s(g_featuresBuf, f);
    swprintf_s(g_killSwitchBuf, L"%s\\DISABLE", dir);
    swprintf_s(g_userFeatures, L"%s\\features.user.ini", dir);
    wchar_t game[MAX_PATH]; wcscpy_s(game, dir);                               // <game>\x64\stonehearth_expanded -> <game>
    for (int i = 0; i < 2; i++) if (wchar_t* s = wcsrchr(game, L'\\')) *s = 0;
    wchar_t sh[MAX_PATH]; swprintf_s(sh, L"%s\\stonehearth_expanded", game);
    CreateDirectoryW(sh, nullptr);
    wcscpy_s(g_shexpDir, sh);
    swprintf_s(g_runsRootBuf, L"%s\\logs", sh);
}
// player mode: keep the newest `keep` run folders (names yyyymmdd_hhmmss) under kRunsRoot, delete the files of older ones
static void prune_runs(int keep) {
    wchar_t pat[MAX_PATH]; swprintf_s(pat, L"%s\\????????_??????", kRunsRoot);
    std::vector<std::wstring> runs;
    WIN32_FIND_DATAW fd; HANDLE h = FindFirstFileW(pat, &fd);
    if (h == INVALID_HANDLE_VALUE) return;
    do { if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) runs.push_back(fd.cFileName); } while (FindNextFileW(h, &fd));
    FindClose(h);
    std::sort(runs.begin(), runs.end());
    for (size_t i = 0; i + keep < runs.size(); i++) {
        wchar_t d[MAX_PATH], fp[MAX_PATH]; swprintf_s(d, L"%s\\%s", kRunsRoot, runs[i].c_str()); swprintf_s(fp, L"%s\\*", d);
        HANDLE h2 = FindFirstFileW(fp, &fd);
        if (h2 != INVALID_HANDLE_VALUE) {
            do { if (!(fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) { wchar_t x[MAX_PATH]; swprintf_s(x, L"%s\\%s", d, fd.cFileName); DeleteFileW(x); } } while (FindNextFileW(h2, &fd));
            FindClose(h2);
        }
        RemoveDirectoryW(d);
    }
}

// Feature groups (all on unless features.ini says "<name>=0")
struct Features { bool alias = true, sampler = true, update = true, phases = true, sleep = true, jobs = true;
                  int astarParallel = 0; int astarWorkers = 1; bool astarProbe = false; int astarSpinUs = 100;
                  int astarCores = -1;           // "CPU cores used" (v7): 0 = Auto, 2 / 4 / 6 / 8 total; -1 = use astar_workers (tests)
                  bool astarMainHelps = false; bool doorFrc = false;
                  int abSeconds = 0; bool abParallel = false, abDoor = false, abEdge = false;   // in-run A/B toggling
                  bool jsonFix = true;      // pin shared static JSON nodes (UI-stuck / JSON-corruption bug fix)
                  bool memBreakdown = true;      // mem_timeline.tsv every 10 s: Lua heaps, engine allocator, process
                  int nativeHeapKb = 0;          // >0: sampling profiler of the engine's heap allocations, mean interval in KB
                  int nativeHeapMin = 0, nativeHeapMax = 0;   // >0: the profiler only records sampled blocks of this size range (bytes)
                  int traceRegistry = 0;         // dm::Store trace registry: 1 = census once a minute, 2 = + prune expired
                  int tracePruneAfterS = 0;      // mode 2: start pruning only after this many seconds (census before)
                  int traceClientPrune = 1;      // trace_client_prune.h: prune expired traces of the CLIENT stores 2/3 on the client thread (needs trace_registry=1|2)
                  bool scLog = false;            // log every native spatial cache creation (description + Lua site)
                  bool filterProbe = false;      // filter_probe.h: Lua filter calls behind filter_cache_cb (observe only)
                  int filterReqComp = 0;         // filter_req.h: listed Lua filters answered natively for entities without their component (1 on, 2 verify)
                  int luaAlloc = 0;              // Lua small-block allocator: 1 = slab heap (lua_slab.h), 2 = + checked frees
                  int luaAllocKeepMb = 128;      // empty slabs kept committed; the rest is decommitted every 10 s
                  bool luaAllocHeap = false;     // Lua blocks > 512 B in a private heap (not the engine's process heap)
                  int frcPrune = 0;              // FilterResultCache: 1 = census of dead-entity entries, 2 = prune them
                  int callocBigKb = 0;           // CachingAllocator: blocks >= N KB bypass the never-freed big-block cache
                  bool qbUnique = false;         // particle systems: unique instance-geometry name (fixes "qb" reload leak)
                  int heapOptimizeMin = 0;       // every N minutes HeapSetInformation(HeapOptimizeResources) (experiment)
                  int heapCensusMin = 0;         // every N minutes walk the process heap: free/busy blocks by size (diagnostic, stalls the game)
                  bool cloneFree = false;        // cubemitter instancing: delete the node's private geometry clone
                  int geoCacheKey = 0;           // geo_cache.h: shared-geometry cache inserts with the material key + colour-map entities without the cache
                  int geoCacheEvict = 1;         // geo_cache.h: drop shared-geometry cache entries no scene node uses (render thread, needs gfx=1)
                  int trFix = 0;                 // UI trace router: 1 = census, 2 = reject deferreds of removed traces
                  int dobjCacheDrop = 0;         // DataObject streaming protobuf cache: 1 = census, 2 = drop after each send
                  bool dobjDropLast = true;      // dobj_drop.h: with dobj_cache_drop=2, drop in the LAST streaming client's send only (multiplayer: one encode for all clients)
                  int dobjEncodeDirect = 0;      // lua_encode.h: with dobj_cache_drop=2, a streaming save the drop follows encodes straight into the message: 1 = on, 2 = verify
                  int churnProbe = 0;            // churn_probe.h: AI re-think churn counters (RestartThinking, priority cull, IsBetter); observe only
                  int remoteProbe = 0;           // churn_probe.h: server -> client encoding per DataStore controller + mark_changed call sites; observe only
                  bool netProbe = false;         // net_probe.h (with remote_probe): frames per Update type, identical DataStore resends, client receive time, zlib 9/6/1, frame capture; observe only
                  int netZlibLevel = -1;         // net_zlib.h "Multiplayer compression": -1 = the Settings choice (Standard = 9 by default, Enhanced = 6), 1..9 forced
                  int joinZlibLevel = 0;         // join_zlib.h: 1..9 = the zlib level of send buffers >= 4 MB (join bursts), switched back after each; 0 = off
                  bool regionProbe = false;      // region_probe.h: Boxed<Region3i> modifies to an equal region per Lua site + the A* destination changes they wake; observe only
                  int netProbeCaptureS = 300;    // net_probe: the 60 s frame capture starts this many seconds after the first update (0 = no capture)
                  int astarLog = 0;              // A* attribution by creating Lua site (astar_sites.tsv) + topology-wake timing;
                                                 // 2 = + requesting action key, 10-s history (astar_history.tsv), keeps pf_zombie_fix on
                  bool astarLogBook = false;     // with astar_log: split the Work slice an outcome happens in at the outcome, and book the
                                                 // outcome handlers (OnSolved / OnExhausted + their Lua) on their own row; 0 = the old
                                                 // booking (whole slice to the segment open when it returns, as in runs before 2026-11-19)
                  int astarSkipProbe = 0;        // with astar_log=2, observe only: would skipping a "dst inside closed bounding box changed"
                                                 // restart have been exact? (fresh search re-reaches the same state) + OnDstChanged reasons;
                                                 // 2 = + per-destination region hash: notifications whose region did not change
                  int astarWasteProbe = 0;       // with astar_log=2, observe only: cancel causes by Lua stack + would reusing an ended search
                                                 // for a same-key repeat have been exact (astar_waste.h, astar_waste.tsv)
                  bool pfZombie = false;        // A* pathfinder zombie probe: creating Lua stack, destroy() vs GC free, dst handler cost by state
                  bool pfZombieFix = false;      // destroy()ed A* / item pathfinders: skip their destinations' entity-change handler until freed
                  bool astarSolvedUafFix = false; // onsolved_fix.h: OnSolved keeps the solved destination's id read at entry (issue 8 crash)
                  int cubeRound = 0;             // Cube<double,3> -> Cube<int,3> (0x34ECC0) with SSE4.1 rounding: 1 = on, 2 = on + verify every call
                  bool abCube = false;           // in-run A/B: cube rounding only in the "on" periods
                  int regionIter = 0;            // destination filter 0x65DAF0: exact region point iteration from cached int cubes: 1 = on, 2 = on + verify every step
                  bool abRegIter = false;        // in-run A/B: region iteration fast path only in the "on" periods
                  int dstShare = 0;              // destination filter 0x65DAF0: reuse the result for the same region + unchanged nav tiles: 1 = on, 2 = on + verify every hit
                  bool abDstShare = false;       // in-run A/B: destination-region reuse only in the "on" periods
                  int astarShrink = 0;           // A* ClearNodes: maps with more than N buckets go back to the empty constructed state (0 = off)
                  bool abShrink = false;         // in-run A/B: A* table shrink only in the "on" periods
                  int poolCacheKb = 0;           // A* node pool chunks: keep freed chunks (<= 2 MB, 2 per size) up to N KB for the next search (0 = off)
                  int jsonCache = 0;             // engine JSON file cache: 1 = census per minute, 2 = + evict trees only the cache holds (json_cache.h)
                  int jsonCacheEvictMin = 10;    // json_cache=2: evict trees nobody asked for in this many minutes
                  int soundCacheCapMb = 0;       // sound_cache.h (D4, a limiter, off): > 0 = free unused sounds idle >= sound_cache_idle_min once the AudioManager cache passes N MB
                  int soundCacheIdleMin = 10;    // sound_cache_cap_mb: minutes since the last play before a sound may be freed
                  bool uiBrand = true;           // answer the UI's "is the hook loaded?" ping: "Expanded" logo + 200-citizen slider (brand.h)
                  bool baseHashSame = true;      // base_hash.h: load gate + "Different Mods" window: stock / our installed radiant + stonehearth = same
                  bool sessionFile = true;       // session.h: <game>\stonehearth_expanded\session.json (running / exited / crashed) for the launcher; player mode only
                  bool discord = true;           // Discord Rich Presence over the local Discord pipe (discord.h); the player can turn it off in Settings
                  // Join through Discord (discord.h; Steam join hand-off; docs\discord_presence.md section 15). ON since beta 3
                  // (user 2026-11-26, "beta3 is the test": beta 3 is the two-player join test, docs\discord_join_test.md).
                  // THE ONE LINE for everyone: true -> false turns it off, then rebuild the hook. Not in features.ini on
                  // purpose (one place); one player turns it off with the line discord_join=0 in
                  // <game>\x64\stonehearth_expanded\features.user.ini (deleting the line turns it on again).
                  bool discordJoin = true;
                  bool discordJoinFlash = true;  // discord_join_flash.h: a join from Discord flashes the game window's taskbar button + asks for the front (1.0 item 30)
                  bool reportNames = true;       // <game>\stonehearth_expanded\names.txt (town + hearthling names) for the launcher's bug reports (names_file.h); player installs only
                  bool windowIcon = true;        // window_icon.h: Stonehearth Expanded's icon on the game window (taskbar, title bar, Alt+Tab)
                  bool wineSafe = true;          // platform.h: under Wine (Linux / Steam Deck through Proton) hold off what is untested there
                                                 // (Modern interface, Discord); 0 = everything as on Windows. No effect on Windows.
                  bool abPoolCache = false;      // in-run A/B: node pool chunk cache only in the "on" periods
                  int tplHdr = 0;                // building template header pass: 1 = parse only the "header" of each file, 2 = measure only
                  bool tplModPage = false;       // title-screen mods page: load a template mod's templates in header mode, not whole
                  bool uiEventCoalesce = false;  // UI event queue: coalesce trace progress per call_id, drop dead sessions
                  bool engAlloc = false;         // engine malloc/new on mimalloc instead of the Windows process heap
                  bool glBufferLog = false;      // live GL buffers by creating call stack (gl_buffers.tsv)
                  bool topoWakeFix = false;      // topology-change finder wake without the O(N^2) registry copies
                  bool eventCopyFix = false;     // Lua event dispatch: compact listener-table copy (no 150 KB bucket array)
                  int aiRp = 0;                  // AI compound-action placeholder replacement: 1 = plain Lua API (ai_fast.h), 2 = + verify
                  int lbdCache = 0;              // luabind overload dispatch cache (lbd_cache.h): 1 = on, 2 = verify / census only
                  int rmCache = 0;               // server-thread copy of the resource manager's path lookups (rm_cache.h): 1 = on, 2 = verify / census
                  int lbFinSkip = 0;             // luabind finalizer without the __finalize lookup (lb_finalize.h): 1 = on, 2 = verify
                  int lbCensus = 0;              // luabind boundary census (lb_census.h), measurement only
                  int lnProbe = 0, lnScp = 0, lnTimers = 0;   // lua_native.h: Lua function timing probe, timer callback attribution (measurement); native set_current_path: 1 = on, 2 = + verify
                  bool batchVboFix = false;      // renderer: destroy instanced-batch GL buffers when their record is erased
                  int nativeProf = 0;            // native CPU sampler of the server thread: 1 = inside A* jobs only, 2 = always, 3 = stall profile, 4 = only inside job-phase Lua callbacks (needs job_lua_diag)
                  bool nativeProfClient = false; // the same sampler on the client / render thread instead (needs gfx=1) -> native_prof_client.tsv
                  int edgeCache = 0;             // A* cross-tile neighbour cache: 1 = on, 2 = on + verify 1/64 hits against the engine
                  bool skipH2 = false;           // A* step: skip the second (unused) ClosestDestination call when no Lua ran in between
                  int portal = 0;                // A* entry point into a neighbour: 1 = O(1) clamp, 2 = run both + compare (use engine's)
                  int modMemo = 0;               // A* MaxMovementModifierNear memo: 1 = on, 2 = on + verify 1/64 hits
                  int astarRo = 0;               // A* read-only nav accessors + would-park census (MT design v7 step 1): 1 = on, 2 = + verify
                  bool jobDeadlineGuard = false; // skip A* Work slices once the job-phase deadline has passed (no overshoot)
                  bool abJobGuard = false;       // in-run A/B: the deadline guard only in the "on" periods
                  int jobBudgetTrimMs = 0;       // end the job phase this many ms before its deadline (room for the work after it)
                  int jobTrimSpeedMax = 0;       // > 0: the trim applies only at game speed <= this (Simulation+0x15F8); 0 = always
                  int jobTrimPctMax = 0;         // > 0: the trim is at most this % of the job phase's own length (job_fair_core.h)
                  int jobAstarFloorMs = 0;       // > 0: no trim / guard skip while pathfinding has work and < this many ms this phase
                  int jobGuardSkipMax = 0;       // > 0: a pathfinder the guard skipped this many times in a row runs the next time
                  int gcFloorMs = 0;             // > 0: while the speed rule has the trim off, the idle Lua GC gets >= this many ms
                  int gcIdlePause = 0;           // 1: the server's idle GC loop runs only while a cycle is due (honours lua.gc pause)
                  int clientGcIdlePause = 0;     // 1: the same for the client's per-frame idle GC loop (GC timing, off by default)
                  int clientGcDebtCapKb = 0;     // > 0: the client GC loop starts each frame with at most this much GC debt (gcdept, KB)
                  int clientGcMaxWaitS = 0;      // > 0: with clientGcIdlePause a client GC cycle starts at the latest this many s after the last one (GitHub issue 25)
                  int gcLoadBurst = 0;           // > 0: seconds (1 = 180) of Lua GC pause 100 / stepmul 1000 once the holder pools fill (pool_release.h)
                  int poolChunkRelease = 1;      // 1 (default, exact): release wholly free luabind holder-pool chunks, 180 s after they fill, then every 600 s
                  int luaHeapCensus = 0;         // > 0: Lua heap census every N minutes + on a trigger file (our lua dll; diagnostic)
                  bool clockWrapFix = false;     // Lua real-time clocks + native real-time trackers survive 32-bit clock wraps
                  bool compoundThinkFix = false; // a compound action that is not thinking takes no think output (no 878 + 444 CHECK pair)
                  bool aiCallGuard = false;      // a Lua error in an AI action outside any protected call: reported, the game goes on (ai_call_guard.h)
                  bool abJobTrim = false;        // in-run A/B: the trim only in the "on" periods
                  bool abRo = false;             // in-run A/B: read-only accessors only in the "on" periods
                  int heap = 0;                  // A* open-set heap ops, f comparator inlined: 1 = on, 2 = + verify 1/256 on a copy
                  bool gcCensus = false;         // Lua GC: time every atomic() + 1/min census of the server userdata list by C++ type
                  bool gcTime = false;           // Lua GC: time every atomic() only (original dll; for base-game baselines)
                  bool navSsCount = false;       // count nav-grid Subspace creations/destructions (reference-cycle leak check)
                  bool navSsFix = false;         // free the linked subspaces of rebuilt / freed nav tiles (reference-cycle leak fix)
                  int gcPause = 0;               // Lua GC pause %, replaces the engine's lua.gc_step_pause (125); 0 = engine's
                  int gcStepMul = 0;             // Lua GC step multiplier, replaces lua.gc_step_mul (400); 0 = engine's
                  int luaGcGen = -1;             // lua_gc_mode.h "Lua garbage collector": -1 = the Settings choice (Standard by default), 0 / 1 forced
                  int luaGcMinorMajor = 0;       // generational mode: a major cycle once the old part grew this many % (0 = the dll's 20)
                  int gcPrefetch = 0;            // Lua GC: atomic() port with prefetching userdata walks: 1 = on, 2 = + dry-run verify
                  int gcSepSweep = 0;            // item 21: our lua dll separates the dead finalizable userdata in the sweep, not atomic() (1; 2 = + verify)
                  int gcStepProbe = 0;           // GC step probe: our lua dll times its incremental steps by state / caller + samples frees (measurement)
                  int gcWeakCards = 0;           // GC 2a: our lua dll re-traverses only the weak tables written since their traversal (1; 2 = + verify)
                  bool gcFinPrefetch = false;    // GC 2c: our lua dll prefetches the next finalizers' udata / holders (hints only)
                  bool gapProbe = false;         // gap_probe.h: the server frame outside LoopIteration, split (measurement; needs phases)
                  bool abGc = false;            // in-run A/B: gc prefetch only in the "on" periods
                  bool nanTrip = false;          // log Lua + native stack when an entity transform gets a NaN/wild position
                  bool nanGuard = false;         // server: replace a NaN/wild position with the entity's last valid one
                  bool nanSelfTest = false;      // test: turn the server's 100,000th transform write into NaN (guard must catch it)
                  // server_phases.h (physics / trace firing / real-time timers):
                  int sensorDedup = 0;           // sensor contents update: hash set instead of the linear id search: 1 = on, 2 = + verify every test
                  int sensorTileSkip = 0;        // sensor moved: skip the nav-tile walk when nothing can change: 1 = on, 2 = verify (original runs)
                  int sensorNochange = 0;        // sensor contents update: skip it when a re-scan over cached tiles proves no change: 1 = on, 2 = verify
                  int sensorIncr = 0;            // with sensor_nochange: still sensors re-test only notified tiles / entities: 1 = on, 2 = verify
                  int sensorMt = 0;              // with sensor_nochange: contents scans of a physics tick on worker threads: 1 = on, 2 = verify
                  bool phaseProf = false;       // with native_prof>=2: collapsed stacks per phase -> phase_stacks.tsv
                  bool saveProf = false;        // save_prof.h: steps of a save, per object type, file writes (+ stacks with native_prof>=2)
                  int saveGcLazy = 0;           // save_prof.h: the save's full GC leaves its last sweep to the incremental GC (1; 2 = every other save)
                  bool fastRef = false;         // our lua dll (lapi.c luaA_ref): luaL_ref / luaL_unref without the API round trips; same refs, same table
                  int luaFastPaths = 0;         // our lua dll (lradiant_fast.c): exact VM fast paths, bit mask 1 pairs/next, 2 C calls, 4 number -> string
                  bool saveKeepOld = true;      // save_keep.h: saving over a save renames the old folder aside and deletes it only after the new metadata.json is written (forum row 14)
                  int saveAsync = 0;            // save_async.h: 1 = the save's ByteSize + serialization + writes on a worker thread; 2 = verify; 3 = odd saves verify
                  int jobLuaDiag = 0;            // Lua that native jobs call in the job phase (A* handlers, item finder callbacks,
                                                 // filters): time per callee and job type (job_lua_callbacks.tsv) + the Lua
                                                 // sampler inside those calls (lua_stacks_jobs.tsv / lua_funcs_jobs.tsv);
                                                 // 2 = sample at every count-hook event there (calls shorter than 0.25 ms)
                  bool phaseDiag = false;        // counters: sensor updates, trace flush rounds per tracer, real-time timer census
                  int loadProf = 0;           // load_prof.h: sample busy threads + Lua stacks from init until N s after the first game tick
                  bool startProbe = false;       // start_probe.h: main-thread stacks + slow engine file / network calls until the first mod hash
                  int modHashCache = 0;          // load_fixes.h: reuse mod hashes when size/mtime/file list are unchanged: 1 = on, 2 = + verify
                  bool mhEarly = false;          // mh_early: injected as soon as the engine dlls are mapped; install the mod hash hooks
                                                 // first, then wait the injector's old 3 s before the rest (docs/startup_stall.md)
                  int canonMemo = 0;          // load_fixes.h: memo of boost relative() in resource path parsing: 1 = on, 2 = + verify
                  int luaNoarg = 0;              // position (Transform) Lua callbacks without parameters get no argument: 1 = on, 2 = count only
                  bool pcallReuse = false;       // luabind pcall: one error-handler closure per Lua state instead of a new one per call
                  int eqFast = 0;                // eq_fast.h: luabind == on Entity / Point3 without the lookup call + scoring: 1 = on, 2 = verify, 3 = on + GC-due calls
                  int luaEncodeFast = 0;         // lua_encode.h: the DataStore Lua-data encoder 0x7C85E0 with the plain Lua API (exact): 1 = on, 2 = verify
                  bool luaEncodeMeta = false;    // lua_encode.h (with lua_encode_fast): tables with a metatable / raw __type / __saved_variables encoded too when their lookups need no function __index (exact)
                  int cpcallReuse = 0;           // our lua dll (lapi.c lua_cpcall): cached closures per Lua thread: 1 = on, 2 = count only
                  bool uiHost = false;           // UI in ShUiHost.exe (CEF 156) instead of the built-in Chrome 54 (ui_remote.h)
                  bool uiGpuRaster = false;      // with ui_host: GPU raster + shared-texture UI frames (off: software, like Chrome 54)
                  int uiDevtools = -1;           // with ui_host: ShUiHost's DevTools port. -1 = dev runs on, player installs off
                  // gfx.h (graphics branch): render scale + upscale, frame limiter, game VSync box, particles; gfx_diag: test statistics.
                  // The options come from user_settings.json "stonehearth_expanded_gfx" (settings screen); gfx_* override them (-999 = not set).
                  bool gfx = false, gfxDiag = false, clientProbe = false;   // clientProbe: terrain re-mesh + animation timing (client_probe.tsv)
                   bool terrainRecolorOnce = false, animSkip = false, animProbe = false;   // client_perf.h (A11 / A9; all off by default)
                   int animSkipLevel = -1, animSkipMargin = 4, animShadowRange = 1;
                   bool lightProbe = false, lightDepthBounds = false, lightWaterSkip = false, lightWaterVerify = false; bool selEmptySkip = false;   // client_perf.h lights (probe: measurement only)
                   int animMode = -1; bool animMtVerify = false; bool animGpuProbe = false; int animXfProbe = 0; int animXfDirect = 0; int animStillSkip = 0;   // client_perf.h Animation: -1 = settings screen, 0 = CPU, 1 = CPU multi-threaded
                  int gfxScale = -999, gfxFps = -999, gfxVsync = -999, gfxParticles = -999, gfxAo = -999;
                  int gfxLod0 = -999;            // gfx.h distant detail: -999 = the player's Settings row, 1 = full (tests), 0 = hooks off
                  int menuFps = 60;              // gfx.h: title / loading / mod sync screens capped at this FPS (0 = off; user 2026-12-12)
                  // engine_survey.h (docs\decompile_survey.md items, branch engine-survey; all off by default):
                  int callocFast = 0;            // #1 CachingAllocator small-pool pop + one-ahead prefetch: 1 = on, 2 = + verify 1 call in 4096
                  int sstrMemo = 0;              // #3 per-thread StaticString intern memo: 1 = on, 2 = + verify 1 hit in 64
                  int wsrMemo = 0;               // wsr_memo.h: entity region -> world space memo (0x696C70): 1 = on, 2 = on + verify every hit
                  bool excCensus = false;        // D1: engine C++ throws by type / thread / phase / backtrace (exc_census.tsv)
                  bool profRipHist = false;      // D2 (needs native_prof): A* AddOpenNode / Pop / rehash self samples by offset (rip_hist.tsv)
                  bool dsCensus = false;         // D3 (with dst_share): what a "no entry" miss found in its slot
                  bool texReloadProbe = false;   // #4: freed resources asked for again (tex_reload.tsv), count only
                  bool gfxSeamFill = false, gfxLightOnce = false;   // gfx.h: fallback renderer seam fill, light each pixel once (play-test note 9)
                  bool gfxFogScreen = false;     // gfx.h: distance fog as one screen pass from the G-buffer depth (RC 3, user 2026-12-12)
                  bool frameClock = false, clientPhases = false;   // render_probe.h (1.1 item 24; measurement only): SwapBuffers
                                                 // stopwatch alone (frame_clock.tsv) / client frame phases via the marker 0x7A6F00
                  bool msgsProbe = false;        // render_probe.h (with client_phases): the zones of "process msgs" 0x264FB0
                  bool drawProbe = false;                // draw_probe.h (1.1 B): ms, batches, triangles per drawGeometry / LOD pass (measurement only)
                  int passCull = 0;                      // pass_cull.h (1.1 B.0): exact per-object cull, LOD band + fog passes (2 = verify)
                  int refillMemo = 0;                    // refill_memo.h (1.1 B.1): skip unchanged render-queue item refills (2 = verify)
                  int resQueryMemo = 0;                  // res_query_memo.h (1.1 B.5): skip the unchanged "any resource unloaded?" walk (2 = verify)
                  int flushProbe = 0;                    // flush_probe.h (1.1 B.2): client trace flush split by site / consumer (measurement only)
                  int fowSkip = 0; bool fowProbe = false;   // fow_skip.h (1.1 item 24): fog-of-war change tracking; fow_skip 1 = keep
                                                 // the previous FoW picture when no input changed, 2 = verify; fow_probe = track + count only
                  bool ltUafGuard = false;       // lt_guard.h: drop utility-changed / think-progress notifications whose captured
                                                 // AI LuaThread was freed (stock use-after-free, crashes rs4xe2 / 20261203_212421 /
                                                 // 20261205_062550); 0 = stock
                  bool audioProbe = false;       // audio_probe.h (dev only, logging): OpenAL sources made / failed, music
                                                 // tracks without a source (music-stops investigation)
                  int alSources = 0;          // al_sources.h (a fix): OpenAL Soft's source limit for the game (0 = stock 256)
                  bool nameBubble = false; };    // name_bubble.h: names_client.lua's marked name labels get the bubble font (1.0 item 7)
static Features g_feat;
static void load_features_from(const wchar_t* path);
static void load_features() {
    // SHEXP_FEATURES (environment, inherited from the injector) points a run at another features.ini, e.g. a worktree's,
    // so two sessions never share one file. Default: kFeatures. A player install also reads features.user.ini (the
    // launcher's Settings: the player's own changes, read after the shipped file so they win).
    wchar_t envPath[MAX_PATH];
    DWORD envLen = GetEnvironmentVariableW(L"SHEXP_FEATURES", envPath, MAX_PATH);
    load_features_from((envLen > 0 && envLen < MAX_PATH) ? envPath : kFeatures);
    if (g_playerMode && g_userFeatures[0] && GetFileAttributesW(g_userFeatures) != INVALID_FILE_ATTRIBUTES) load_features_from(g_userFeatures);
}
static void set_feature(const char* name, int v);
static void load_features_from(const wchar_t* path) {
    FILE* f = _wfsopen(path, L"r", _SH_DENYNO);
    if (!f) return;
    char line[128];
    while (fgets(line, sizeof(line), f)) {
        char name[64]; int v;
        if (sscanf_s(line, " %63[a-z_] = %d", name, (unsigned)sizeof(name), &v) != 2) continue;
        set_feature(name, v);
    }
    fclose(f);
}
// One features.ini switch by name. Unknown names are ignored (e.g. memory_mode, removed 2026-11-22, in an older ini).
static void set_feature(const char* name, int v) {
    {   // (indented as the line loop it was part of)
        bool on = v != 0;
        if (!strcmp(name, "alias")) g_feat.alias = on;
        else if (!strcmp(name, "sampler")) g_feat.sampler = on;
        else if (!strcmp(name, "update")) g_feat.update = on;
        else if (!strcmp(name, "phases")) g_feat.phases = on;
        else if (!strcmp(name, "sleep")) g_feat.sleep = on;
        else if (!strcmp(name, "jobs")) g_feat.jobs = on;
        else if (!strcmp(name, "astar_parallel")) g_feat.astarParallel = v < 0 ? 0 : (v > 2 ? 2 : v);   // 1 = v6 (nav locks), 2 = v7 (read-only accessors)
        else if (!strcmp(name, "astar_probe")) g_feat.astarProbe = on;
        else if (!strcmp(name, "astar_workers")) g_feat.astarWorkers = v < 0 ? 0 : (v > 8 ? 8 : v);   // 0 = inline on main (diagnostic)
        else if (!strcmp(name, "astar_cores")) g_feat.astarCores = v < 0 ? -1 : v;   // "CPU cores used": 0 = Auto, 2/4/6/8; -1 = astar_workers decides
        else if (!strcmp(name, "astar_spin_us")) g_feat.astarSpinUs = v < 0 ? 0 : (v > 5000 ? 5000 : v);
        else if (!strcmp(name, "astar_main_helps")) g_feat.astarMainHelps = on;   // main thread also runs items in a round
        else if (!strcmp(name, "door_frc")) g_feat.doorFrc = on;   // door filter caches: don't invalidate on entity move
        // in-run A/B: switch the chosen features on/off every ab_seconds (same colony, same moment -> no run-to-run drift)
        else if (!strcmp(name, "ab_seconds")) g_feat.abSeconds = v < 0 ? 0 : (v > 600 ? 600 : v);
        else if (!strcmp(name, "ab_parallel")) g_feat.abParallel = on;
        else if (!strcmp(name, "ab_door")) g_feat.abDoor = on;
        else if (!strcmp(name, "ab_edge")) g_feat.abEdge = on;   // A* edge cache only in the "on" periods
        else if (!strcmp(name, "json_fix")) g_feat.jsonFix = on;
        else if (!strcmp(name, "mem_breakdown")) g_feat.memBreakdown = on;
        else if (!strcmp(name, "native_heap")) g_feat.nativeHeapKb = v < 0 ? 0 : (v > 65536 ? 65536 : v);
        else if (!strcmp(name, "native_heap_min")) g_feat.nativeHeapMin = v < 0 ? 0 : v;
        else if (!strcmp(name, "native_heap_max")) g_feat.nativeHeapMax = v < 0 ? 0 : v;
        else if (!strcmp(name, "trace_registry")) g_feat.traceRegistry = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "trace_prune_after")) g_feat.tracePruneAfterS = v < 0 ? 0 : v;
        else if (!strcmp(name, "sc_log")) g_feat.scLog = on;
        else if (!strcmp(name, "filter_probe")) g_feat.filterProbe = on;
        else if (!strcmp(name, "filter_req_comp")) g_feat.filterReqComp = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "lua_alloc")) g_feat.luaAlloc = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "lua_alloc_keep_mb")) g_feat.luaAllocKeepMb = v < 0 ? 0 : (v > 65536 ? 65536 : v);
        else if (!strcmp(name, "lua_alloc_heap")) g_feat.luaAllocHeap = on;
        else if (!strcmp(name, "frc_prune")) g_feat.frcPrune = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "calloc_big_kb")) g_feat.callocBigKb = v < 0 ? 0 : (v > 1048576 ? 1048576 : v);
        else if (!strcmp(name, "qb_unique")) g_feat.qbUnique = on;
        else if (!strcmp(name, "heap_optimize_min")) g_feat.heapOptimizeMin = v < 0 ? 0 : (v > 1440 ? 1440 : v);
        else if (!strcmp(name, "heap_census")) g_feat.heapCensusMin = v < 0 ? 0 : (v > 1440 ? 1440 : v);
        else if (!strcmp(name, "clone_free")) g_feat.cloneFree = on;
        else if (!strcmp(name, "tr_fix")) g_feat.trFix = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "dobj_cache_drop")) g_feat.dobjCacheDrop = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "dobj_drop_last")) g_feat.dobjDropLast = on;
        else if (!strcmp(name, "astar_log")) g_feat.astarLog = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "astar_log_book")) g_feat.astarLogBook = on;
        else if (!strcmp(name, "astar_skip_probe")) g_feat.astarSkipProbe = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "astar_waste_probe")) g_feat.astarWasteProbe = v < 0 ? 0 : (v > 1 ? 1 : v);
        else if (!strcmp(name, "pf_zombie")) g_feat.pfZombie = on;
        else if (!strcmp(name, "pf_zombie_fix")) g_feat.pfZombieFix = on;
        else if (!strcmp(name, "cube_round_fix")) g_feat.cubeRound = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "ab_cube")) g_feat.abCube = on;
        else if (!strcmp(name, "region_iter_fix")) g_feat.regionIter = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "ab_regiter")) g_feat.abRegIter = on;
        else if (!strcmp(name, "dst_share")) g_feat.dstShare = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "ab_dstshare")) g_feat.abDstShare = on;
        else if (!strcmp(name, "astar_shrink")) g_feat.astarShrink = v < 0 ? 0 : v;
        else if (!strcmp(name, "ab_astarshrink")) g_feat.abShrink = on;
        else if (!strcmp(name, "pool_cache_kb")) g_feat.poolCacheKb = v < 0 ? 0 : (v > 65536 ? 65536 : v);
        else if (!strcmp(name, "json_cache")) g_feat.jsonCache = v < 0 ? 0 : (v > 3 ? 3 : v);
        else if (!strcmp(name, "json_cache_evict_min")) g_feat.jsonCacheEvictMin = v < 1 ? 1 : (v > 1440 ? 1440 : v);
        else if (!strcmp(name, "sound_cache_cap_mb")) g_feat.soundCacheCapMb = v <= 0 ? 0 : (v < 16 ? 16 : (v > 65536 ? 65536 : v));
        else if (!strcmp(name, "sound_cache_idle_min")) g_feat.soundCacheIdleMin = v < 1 ? 1 : (v > 1440 ? 1440 : v);
        else if (!strcmp(name, "ui_brand")) g_feat.uiBrand = on;
        else if (!strcmp(name, "base_hash_same")) g_feat.baseHashSame = on;
        else if (!strcmp(name, "session_file")) g_feat.sessionFile = on;
        else if (!strcmp(name, "ab_poolcache")) g_feat.abPoolCache = on;
        else if (!strcmp(name, "tpl_hdr")) g_feat.tplHdr = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "tpl_modpage")) g_feat.tplModPage = on;
        else if (!strcmp(name, "ui_event_coalesce")) g_feat.uiEventCoalesce = on;
        else if (!strcmp(name, "eng_alloc")) g_feat.engAlloc = on;
        else if (!strcmp(name, "gl_buffer_log")) g_feat.glBufferLog = on;
        else if (!strcmp(name, "topo_wake_fix")) g_feat.topoWakeFix = on;
        else if (!strcmp(name, "ui_host")) g_feat.uiHost = on;
        else if (!strcmp(name, "ui_gpu_raster")) g_feat.uiGpuRaster = on;
        else if (!strcmp(name, "ui_devtools")) g_feat.uiDevtools = on ? 1 : 0;
        else if (!strcmp(name, "event_copy_fix")) g_feat.eventCopyFix = on;
        else if (!strcmp(name, "ai_rp")) g_feat.aiRp = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "churn_probe")) g_feat.churnProbe = on;
        else if (!strcmp(name, "remote_probe")) g_feat.remoteProbe = on;
        else if (!strcmp(name, "net_probe")) g_feat.netProbe = on;
        else if (!strcmp(name, "region_probe")) g_feat.regionProbe = on;
        else if (!strcmp(name, "net_zlib_level")) g_feat.netZlibLevel = v;   // netz::forced: 1..9; else the Settings choice
        else if (!strcmp(name, "net_probe_capture_s")) g_feat.netProbeCaptureS = v < 0 ? 0 : (v > 36000 ? 36000 : v);
        else if (!strcmp(name, "lbd_cache")) g_feat.lbdCache = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "rm_cache")) g_feat.rmCache = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "lb_fin_skip")) g_feat.lbFinSkip = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "lb_census")) g_feat.lbCensus = on ? 1 : 0;
        else if (!strcmp(name, "ln_probe")) g_feat.lnProbe = on;
        else if (!strcmp(name, "ln_timers")) g_feat.lnTimers = on;
        else if (!strcmp(name, "ln_scp")) g_feat.lnScp = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "batch_vbo_fix")) g_feat.batchVboFix = on;
        else if (!strcmp(name, "native_prof")) g_feat.nativeProf = v < 0 ? 0 : (v > 4 ? 4 : v);
        else if (!strcmp(name, "astar_edge_cache")) g_feat.edgeCache = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "astar_skip_dup_h")) g_feat.skipH2 = on;   // (names are [a-z_] only: no digits)
        else if (!strcmp(name, "astar_portal")) g_feat.portal = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "astar_mod_memo")) g_feat.modMemo = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "astar_heap")) g_feat.heap = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "astar_ro")) g_feat.astarRo = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "ab_ro")) g_feat.abRo = on;
        else if (!strcmp(name, "job_deadline_guard")) g_feat.jobDeadlineGuard = on;
        else if (!strcmp(name, "ab_jobguard")) g_feat.abJobGuard = on;
        else if (!strcmp(name, "job_budget_trim_ms")) g_feat.jobBudgetTrimMs = v < 0 ? 0 : (v > 25 ? 25 : v);
        else if (!strcmp(name, "job_trim_speed_max")) g_feat.jobTrimSpeedMax = v < 0 ? 0 : (v > 64 ? 64 : v);
        else if (!strcmp(name, "gc_floor_ms")) g_feat.gcFloorMs = v < 0 ? 0 : (v > 20 ? 20 : v);
        else if (!strcmp(name, "gc_idle_pause")) g_feat.gcIdlePause = v < 0 ? 0 : (v > 1 ? 1 : v);
        else if (!strcmp(name, "gc_load_burst")) g_feat.gcLoadBurst = v < 0 ? 0 : (v > 3600 ? 3600 : v);
        else if (!strcmp(name, "pool_chunk_release")) g_feat.poolChunkRelease = v < 0 ? 0 : (v > 1 ? 1 : v);
        else if (!strcmp(name, "lua_heap_census")) g_feat.luaHeapCensus = v < 0 ? 0 : (v > 1440 ? 1440 : v);
        else if (!strcmp(name, "clock_wrap_fix")) g_feat.clockWrapFix = on;
        else if (!strcmp(name, "ab_jobtrim")) g_feat.abJobTrim = on;
        else if (!strcmp(name, "lua_gc_census")) g_feat.gcCensus = on;
        else if (!strcmp(name, "lua_gc_time")) g_feat.gcTime = on;
        else if (!strcmp(name, "nav_ss_count")) g_feat.navSsCount = on;
        else if (!strcmp(name, "nav_ss_fix")) g_feat.navSsFix = on;
        else if (!strcmp(name, "lua_gc_pause")) g_feat.gcPause = v < 0 ? 0 : (v > 1000 ? 1000 : v);
        else if (!strcmp(name, "lua_gc_stepmul")) g_feat.gcStepMul = v < 0 ? 0 : (v > 100000 ? 100000 : v);
        else if (!strcmp(name, "lua_gc_prefetch")) g_feat.gcPrefetch = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "ab_gc")) g_feat.abGc = on;
        else if (!strcmp(name, "nan_trip")) g_feat.nanTrip = on;
        else if (!strcmp(name, "nan_guard")) g_feat.nanGuard = on;
        else if (!strcmp(name, "nan_selftest")) g_feat.nanSelfTest = on;
        else if (!strcmp(name, "sensor_dedup")) g_feat.sensorDedup = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "sensor_tile_skip")) g_feat.sensorTileSkip = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "sensor_nochange")) g_feat.sensorNochange = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "sensor_incr")) g_feat.sensorIncr = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "phase_prof")) g_feat.phaseProf = on;
        // second chain: MSVC allows ~128 nested else-ifs (C1061); every name is unique, so two chains parse the same
        if (!strcmp(name, "save_prof")) g_feat.saveProf = on;
        // issue 19 job pacing fairness (job_fair_core.h); here, not next to job_trim_speed_max: the first chain is at C1061
        else if (!strcmp(name, "job_trim_pct_max")) g_feat.jobTrimPctMax = v < 0 ? 0 : (v > 100 ? 100 : v);
        else if (!strcmp(name, "job_astar_floor_ms")) g_feat.jobAstarFloorMs = v < 0 ? 0 : (v > 25 ? 25 : v);
        else if (!strcmp(name, "job_guard_skip_max")) g_feat.jobGuardSkipMax = v < 0 ? 0 : (v > 64 ? 64 : v);
        else if (!strcmp(name, "compound_think_fix")) g_feat.compoundThinkFix = on;   // (second chain: the first is at C1061)
        else if (!strcmp(name, "ai_call_guard")) g_feat.aiCallGuard = on;
        else if (!strcmp(name, "sensor_mt")) g_feat.sensorMt = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "save_gc_lazy")) g_feat.saveGcLazy = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "lua_gc_sepsweep")) g_feat.gcSepSweep = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "lua_gc_stepprobe")) g_feat.gcStepProbe = on;
        else if (!strcmp(name, "lua_gc_weakcards")) g_feat.gcWeakCards = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "lua_gc_finprefetch")) g_feat.gcFinPrefetch = on;
        else if (!strcmp(name, "gap_probe")) g_feat.gapProbe = on;
        else if (!strcmp(name, "lua_gc_gen")) g_feat.luaGcGen = v;   // lgcm::forced: 0 / 1; else the Settings choice
        else if (!strcmp(name, "lua_gc_minormajor")) g_feat.luaGcMinorMajor = v < 0 ? 0 : (v > 1000 ? 1000 : v);
        else if (!strcmp(name, "fast_ref")) g_feat.fastRef = on;
        else if (!strcmp(name, "lua_fastpaths")) g_feat.luaFastPaths = v < 0 ? 0 : (v & 7);
        else if (!strcmp(name, "save_async")) g_feat.saveAsync = v < 0 ? 0 : (v > 3 ? 3 : v);
        else if (!strcmp(name, "save_keep_old")) g_feat.saveKeepOld = on;
        else if (!strcmp(name, "phase_diag")) g_feat.phaseDiag = on;
        else if (!strcmp(name, "job_lua_diag")) g_feat.jobLuaDiag = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "load_prof")) g_feat.loadProf = v < 0 ? 0 : (v > 600 ? 600 : v);
        else if (!strcmp(name, "start_probe")) g_feat.startProbe = on;
        else if (!strcmp(name, "mh_early")) g_feat.mhEarly = on;
        else if (!strcmp(name, "mod_hash_cache")) g_feat.modHashCache = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "canon_memo")) g_feat.canonMemo = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "lua_noarg")) g_feat.luaNoarg = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "pcall_reuse")) g_feat.pcallReuse = on;
        else if (!strcmp(name, "eq_fast")) g_feat.eqFast = v < 0 ? 0 : (v > 3 ? 3 : v);
        else if (!strcmp(name, "lua_encode_fast")) g_feat.luaEncodeFast = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "lua_encode_meta")) g_feat.luaEncodeMeta = on;
        else if (!strcmp(name, "dobj_encode_direct")) g_feat.dobjEncodeDirect = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "cpcall_reuse")) g_feat.cpcallReuse = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "gfx")) g_feat.gfx = on;
        else if (!strcmp(name, "native_prof_client")) g_feat.nativeProfClient = on;
        else if (!strcmp(name, "gfx_scale")) g_feat.gfxScale = v;
        else if (!strcmp(name, "gfx_fps")) g_feat.gfxFps = v;
        else if (!strcmp(name, "gfx_vsync")) g_feat.gfxVsync = v;
        else if (!strcmp(name, "gfx_particles")) g_feat.gfxParticles = v;
        else if (!strcmp(name, "gfx_ao")) g_feat.gfxAo = v;
        else if (!strcmp(name, "gfx_lod0")) g_feat.gfxLod0 = v;
        else if (!strcmp(name, "gfx_seam_fill")) g_feat.gfxSeamFill = on;
        else if (!strcmp(name, "gfx_light_once")) g_feat.gfxLightOnce = on;
        else if (!strcmp(name, "gfx_fog_screen")) g_feat.gfxFogScreen = on;
        else if (!strcmp(name, "gfx_diag")) g_feat.gfxDiag = on;
        // a second chain: one long else-if chain exceeds MSVC's nesting limit (C1061); every name matches one branch only
        if (!strcmp(name, "client_probe")) g_feat.clientProbe = on;
        else if (!strcmp(name, "menu_fps")) g_feat.menuFps = v <= 0 ? 0 : (v < 20 ? 20 : (v > 500 ? 500 : v));
        else if (!strcmp(name, "client_gc_idle_pause")) g_feat.clientGcIdlePause = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "client_gc_debt_cap_kb")) g_feat.clientGcDebtCapKb = v < 0 ? 0 : (v > 1048576 ? 1048576 : v);
        else if (!strcmp(name, "client_gc_max_wait_s")) g_feat.clientGcMaxWaitS = v < 0 ? 0 : (v > 3600 ? 3600 : v);
        else if (!strcmp(name, "anim_xf_probe")) g_feat.animXfProbe = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "anim_xf_direct")) g_feat.animXfDirect = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "anim_still_skip")) g_feat.animStillSkip = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "astar_solved_uaf_fix")) g_feat.astarSolvedUafFix = on;   // onsolved_fix.h (issue 8)
        else if (!strcmp(name, "terrain_recolor_once")) g_feat.terrainRecolorOnce = on;
        else if (!strcmp(name, "anim_offscreen_skip")) g_feat.animSkip = on;
        else if (!strcmp(name, "anim_probe")) g_feat.animProbe = on;
        else if (!strcmp(name, "anim_skip_level")) g_feat.animSkipLevel = v < -1 ? -1 : (v > 6 ? 6 : v);
        else if (!strcmp(name, "anim_skip_margin")) g_feat.animSkipMargin = v < 0 ? 0 : (v > 64 ? 64 : v);
        else if (!strcmp(name, "anim_shadow_range")) g_feat.animShadowRange = v;
        else if (!strcmp(name, "light_probe")) g_feat.lightProbe = on;
        else if (!strcmp(name, "sel_empty_skip")) g_feat.selEmptySkip = on;
        else if (!strcmp(name, "light_depth_bounds")) g_feat.lightDepthBounds = on;
        else if (!strcmp(name, "light_water_skip")) g_feat.lightWaterSkip = on;
        else if (!strcmp(name, "light_water_verify")) g_feat.lightWaterVerify = on;
        else if (!strcmp(name, "anim_mode")) g_feat.animMode = v < -1 ? -1 : (v > 1 ? 1 : v);
        else if (!strcmp(name, "anim_mt_verify")) g_feat.animMtVerify = on;
        else if (!strcmp(name, "anim_gpu_probe")) g_feat.animGpuProbe = on;
        else if (!strcmp(name, "calloc_fast")) g_feat.callocFast = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "sstr_memo")) g_feat.sstrMemo = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "wsr_memo")) g_feat.wsrMemo = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "exc_census")) g_feat.excCensus = on;
        else if (!strcmp(name, "geo_cache_key")) g_feat.geoCacheKey = v < 0 ? 0 : (v > 1 ? 1 : v);
        else if (!strcmp(name, "geo_cache_evict")) g_feat.geoCacheEvict = v < 0 ? 0 : (v > 1 ? 1 : v);
        else if (!strcmp(name, "discord")) g_feat.discord = on;
        else if (!strcmp(name, "discord_join")) g_feat.discordJoin = on;
        else if (!strcmp(name, "discord_join_flash")) g_feat.discordJoinFlash = on;
        else if (!strcmp(name, "report_names")) g_feat.reportNames = on;
        else if (!strcmp(name, "window_icon")) g_feat.windowIcon = on;
        else if (!strcmp(name, "wine_safe")) g_feat.wineSafe = on;
        else if (!strcmp(name, "prof_rip_hist")) g_feat.profRipHist = on;
        else if (!strcmp(name, "ds_census")) g_feat.dsCensus = on;
        else if (!strcmp(name, "tex_reload_probe")) g_feat.texReloadProbe = on;
        else if (!strcmp(name, "trace_client_prune")) g_feat.traceClientPrune = v < 0 ? 0 : (v > 1 ? 1 : v);
        else if (!strcmp(name, "frame_clock")) g_feat.frameClock = on;
        else if (!strcmp(name, "client_phases")) g_feat.clientPhases = on;
        else if (!strcmp(name, "msgs_probe")) g_feat.msgsProbe = on;
        else if (!strcmp(name, "fow_skip")) g_feat.fowSkip = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "fow_probe")) g_feat.fowProbe = on;
        else if (!strcmp(name, "draw_probe")) g_feat.drawProbe = on;
        else if (!strcmp(name, "pass_cull")) g_feat.passCull = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "refill_memo")) g_feat.refillMemo = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "res_query_memo")) g_feat.resQueryMemo = v < 0 ? 0 : (v > 2 ? 2 : v);
        else if (!strcmp(name, "flush_probe")) g_feat.flushProbe = on;
        else if (!strcmp(name, "lt_uaf_guard")) g_feat.ltUafGuard = on;
        else if (!strcmp(name, "audio_probe")) g_feat.audioProbe = on;
        else if (!strcmp(name, "al_sources")) g_feat.alSources = v <= 256 ? 0 : (v > 4096 ? 4096 : v);   // <= 256: the stock limit
        else if (!strcmp(name, "name_bubble")) g_feat.nameBubble = on;
        else if (!strcmp(name, "join_zlib_level")) g_feat.joinZlibLevel = jz::feat_value(v);   // join_zlib.h: 1..9, else 0 = off
    }
}

// ----------------------------------------------------------------------------------------------------------------
// MSVC x64 std::string layout (engine side, read-only access)
// ----------------------------------------------------------------------------------------------------------------
struct EngString { union { char buf[16]; char* ptr; } u; size_t size; size_t cap; };
static inline const char* es_data(const EngString* s) { return s->cap > 15 ? s->u.ptr : s->u.buf; }
static inline std::string es_copy(const EngString* s) { return std::string(es_data(s), s->size > 4096 ? 4096 : s->size); }

// ----------------------------------------------------------------------------------------------------------------
// Lua 5.1 debug API (exports of lua-5.1.5.dll)
// ----------------------------------------------------------------------------------------------------------------
struct lua_State;
struct lua_Debug {
    int event; const char* name; const char* namewhat; const char* what; const char* source;
    int currentline; int nups; int linedefined; int lastlinedefined; char short_src[60]; int i_ci;
};
typedef int (*lua_getstack_t)(lua_State*, int, lua_Debug*);
typedef int (*lua_getinfo_t)(lua_State*, const char*, lua_Debug*);
typedef const char* (*lua_tolstring_t)(lua_State*, int, size_t*);
typedef void (*lua_Hook)(lua_State*, lua_Debug*);
typedef int (*lua_sethook_t)(lua_State*, lua_Hook, int, int);
typedef lua_Hook (*lua_gethook_t)(lua_State*);
static lua_getstack_t  p_lua_getstack;
static lua_getinfo_t   p_lua_getinfo;
typedef int (*lua_gc_t)(lua_State*, int, int);
static lua_gc_t p_lua_gc;                           // memory breakdown: LUA_GCCOUNT (KB) per Lua side
static volatile LONG64 g_luaKbServer, g_luaKbClient, g_luaKbOther;
static volatile LONG64 g_luaSampleMsServer, g_luaSampleMsClient, g_luaSampleMsOther;
static lua_tolstring_t p_lua_tolstring_orig;
static lua_sethook_t   p_lua_sethook;
static lua_gethook_t   p_lua_gethook;
static const int LUA_MASKCOUNT_ = 1 << 3;

// Lua sampler settings
static const int kSampleEveryInstructions = 1000;   // count-hook period
static const double kSampleMinIntervalMs = 0.25;    // record at most every 0.25 ms per thread
static const double kSlowUpdateMs = 50.0;
static volatile DWORD g_serverTid;                   // thread that runs the server Lua update
static volatile DWORD g_renderTid;                   // client / render thread (the one calling SwapBuffers; set by gfx.h)
static volatile LONG g_astarDepth;                   // > 0 while the server thread runs an A* job (native sampler filter)
static volatile LONG g_iterSeq;                      // server loop iteration number (native sampler mode 3: stall profile)
static volatile float g_iterMs[1024];                // duration of iteration seq (& 1023), written when it ends
static volatile LONG g_inIterNow;                    // 1 while the server thread is inside a loop iteration
static volatile LONG g_hookedStates, g_skippedStates;
static int64_t g_sampleMinTicks;

// ----------------------------------------------------------------------------------------------------------------
// Logging
// ----------------------------------------------------------------------------------------------------------------
static wchar_t g_runDir[MAX_PATH];
static FILE* g_log;
static FILE* g_slow;
static SRWLOCK g_logLock = SRWLOCK_INIT;
static LARGE_INTEGER g_qpf;
static LARGE_INTEGER g_qpc0;

static double ms_since_start() { LARGE_INTEGER t; QueryPerformanceCounter(&t); return (t.QuadPart - g_qpc0.QuadPart) * 1000.0 / g_qpf.QuadPart; }
static double ticks_to_ms(int64_t t) { return t * 1000.0 / g_qpf.QuadPart; }

static volatile LONG g_refusedLogged;               // "REFUSED ..." lines: fixes that did not install (launcher status)
static void logf(const char* fmt, ...) {
    if (strstr(fmt, "REFUSED")) InterlockedIncrement(&g_refusedLogged);
    if (!g_log) return;
    AcquireSRWLockExclusive(&g_logLock);
    SYSTEMTIME st; GetLocalTime(&st);
    fprintf(g_log, "%02d:%02d:%02d.%03d [%5lu] ", st.wHour, st.wMinute, st.wSecond, st.wMilliseconds, GetCurrentThreadId());
    va_list ap; va_start(ap, fmt); vfprintf(g_log, fmt, ap); va_end(ap);
    fputc('\n', g_log); fflush(g_log);
    ReleaseSRWLockExclusive(&g_logLock);
}

static FILE* open_run_file(const wchar_t* name, const wchar_t* mode) {
    wchar_t p[MAX_PATH]; swprintf_s(p, L"%s\\%s", g_runDir, name);
    return _wfsopen(p, mode, _SH_DENYNO);   // shared: readable while the game runs
}

// ----------------------------------------------------------------------------------------------------------------
// Statistics
// ----------------------------------------------------------------------------------------------------------------
struct Stat { uint64_t calls = 0, misses = 0; int64_t ticks = 0; int64_t maxTicks = 0; };
static SRWLOCK g_statLock = SRWLOCK_INIT;
static std::unordered_map<std::string, Stat> g_byAlias;      // "mod:alias"
static std::unordered_map<std::string, Stat> g_bySite;       // "source:line" or "native"
static std::unordered_map<std::string, Stat> g_bySiteAlias;  // "source:line\tmod:alias"
static std::unordered_map<DWORD, Stat> g_byThread;
static volatile LONG64 g_totalCalls, g_totalMisses, g_totalTicks;

static void add(std::unordered_map<std::string, Stat>& m, const std::string& k, int64_t dt, bool miss) {
    Stat& s = m[k]; s.calls++; if (miss) s.misses++; s.ticks += dt; if (dt > s.maxTicks) s.maxTicks = dt;
}

// Lua sampler aggregates: stack key -> time; level-0 function -> time; split by slow vs all updates
static std::unordered_map<std::string, Stat> g_stacksSlow, g_stacksAll, g_funcsSlow, g_funcsAll;

// Lua update tracking (server thread)
struct UpdateStat { uint64_t updates = 0; int64_t ticks = 0; int64_t maxTicks = 0; uint64_t over50 = 0, over100 = 0, over250 = 0, over1000 = 0; };
static UpdateStat g_updates;

// Server main-loop phase timing
enum Phase { PH_ITER, PH_MSG, PH_TICK, PH_TIMERS_GAME, PH_PHYS, PH_JOBS, PH_TRACES, PH_NET, PH_GC, PH_LUAUPD, PH_TIMERS_REAL, PH_IDLEWAIT, PH_COUNT };
static const char* kPhaseNames[PH_COUNT] = { "iteration", "messages", "tick", "timers_game", "physics", "jobs", "lua_traces",
                                             "net_send", "gc_idle", "lua_update", "timers_real", "idle_wait" };
// Sleep() on the server thread (IAT hook): requested vs actual; and frame period histogram
static const double kSleepBucketsMs[] = { 1.5, 3, 8, 12, 17, 25, 1e9 };
static const double kPeriodBucketsMs[] = { 51, 53, 56, 60, 66, 75, 100, 250, 1e9 };
static uint64_t g_sleepHist[7], g_sleepCalls, g_periodHist[9];
// 1.1 item 17 (GC share of stutter): server-thread Lua GC atomic() time per loop iteration (source-built lua dll only;
// jl_gc_ticks in server_phases.h, set at install). Ticked frame periods >= 66 ms (bench_report's "frames > 66 ms") are
// counted with / without an atomic() in the iteration that started the period; g_iterGcTicks = atomic() in ticked iterations.
static uint64_t (*g_iterGcRead)();
static uint64_t g_slowPeriods, g_slowPeriodsGc; static int64_t g_slowPeriodsTicks, g_slowPeriodsGcTicks, g_slowPeriodsGcPartTicks, g_iterGcTicks;
static uint64_t g_iterGcCount;
static int64_t g_sleepActualTicks, g_sleepRequestedMs;
typedef void (WINAPI* Sleep_t)(DWORD);
static Sleep_t p_Sleep_orig;
struct PhaseAgg { int64_t ticks[PH_COUNT] = {}; int64_t maxTicks[PH_COUNT] = {}; uint64_t calls[PH_COUNT] = {};
                  uint64_t iterations = 0, gameTicks = 0, starvedTicks = 0, slowIters = 0; int64_t gapTicks = 0; };
static PhaseAgg g_phase;
static volatile LONG g_phaseNow = -1;            // phase the server thread is in (hk_phase), read by the phase profiler (server_phases.h)
static void flush_batch();                       // parallel A* (defined further down)
static volatile LONG g_lookupEpoch = 1;          // shared tile-lookup table epoch: bumped at each job phase (v6)
static volatile LONG g_abMode = 1;               // in-run A/B: 1 = A/B'd features on, 0 = off (switched at frame start)
static int64_t g_abAstarTicks[2]; static uint64_t g_abAstarCalls[2], g_abAstarExp[2];   // A* work / Work calls / expansions per A/B mode (server thread)
static volatile LONG g_abSwitches;
static uint64_t g_doorFrcs[32]; static volatile LONG g_doorFrcN;   // patched door filter caches (for A/B flag flips)
static volatile LONG g_batchN;
static bool g_hasCarry;
// job Work() aggregates: [0] = inside the server job phase, [1] = called from elsewhere (e.g. Lua search_until_travelled)
struct JobAgg { uint64_t calls[2] = {}; int64_t incl[2] = {}; int64_t excl[2] = {}; int64_t maxIncl = 0; };
static JobAgg g_jobs[JB_COUNT];
static std::unordered_map<uintptr_t, uint64_t> g_taskletCensus;   // vtable -> base Tasklet::Work calls
static FILE* g_jobsTimeline;
static volatile uintptr_t g_simPtr;            // Simulation object (arg 1 of the loop iteration)
static volatile uint64_t g_jobsSim;               // ProcessJobs' Simulation: job-phase deadline at +0x1308 (engine clock 0x7A5AC0)
static uintptr_t g_engBase;                        // stonehearthd.dll base (set at init)
static const double kStarvedJobMs = 0.5;       // a game tick whose job phase got less than this counts as "starved"
static FILE* g_iterSlow; static FILE* g_timeline;

// ----------------------------------------------------------------------------------------------------------------
// Per-thread state
// ----------------------------------------------------------------------------------------------------------------
struct TlsState {
    lua_State* curL = nullptr; int64_t curLQpc = 0;   // astar_log: the Lua state that most recently passed a string in
    lua_State* lastL = nullptr;
    int64_t lastStrQpc = 0;
    char lastStr[256] = {0};
    size_t lastStrLen = 0;
    int inResolve = 0;
    // pending resolve (for exception path)
    int64_t pendT0 = 0;
    std::string pendKey, pendSite;
    // current Lua update
    int inUpdate = 0;
    uint64_t updAliasCalls = 0, updMisses = 0;
    int64_t updAliasTicks = 0;
    std::unordered_map<std::string, Stat>* updSites = nullptr;
    // Lua sampler (per update)
    int64_t lastSampleQpc = 0;
    int inSample = 0;
    std::unordered_map<std::string, Stat>* updStacks = nullptr;
    std::unordered_map<std::string, Stat>* updFuncs = nullptr;
    // in-run A/B: frames this second with the feature on / off
    uint32_t secAbOn = 0, secAbOff = 0;
    // server main-loop phases (current iteration)
    int inIter = 0;
    int64_t acc[PH_COUNT] = {};
    uint32_t calls[PH_COUNT] = {};
    int64_t lastIterEnd = 0, lastIterStart = 0; int lastTicked = 0;
    int64_t lastGc = 0, secGc = 0;       // GC atomic() ticks in the last iteration / in the current second (item 17)
    // per-second timeline bucket
    int64_t secStart = 0; int64_t secAcc[PH_COUNT] = {}; uint32_t secIters = 0, secTicks = 0, secStarved = 0; int64_t secGap = 0;
    // job Work() timing: nesting stack of child time (for exclusive accounting)
    int inJobsPhase = 0;
    int jobDepth = 0;
    int64_t jobChild[16] = {};
    int64_t secJobs[JB_COUNT] = {};      // exclusive ms per job type in the current second (job phase only)
};
static thread_local TlsState t_state;
static volatile bool g_astarLogOn;                     // astar_log=1 (set at init, before the hooks go live)
static volatile bool g_astarChainZb;                   // astar_log=2 + pf_zombie_fix: the zombie fix's dtor / start / destroy hooks
                                                       // own those sites and call the attribution code (no exclusion)
static volatile bool g_glLuaSites;                     // gl_buffer_log=1: track the current Lua state per thread too
static volatile bool g_nanTripOn;                      // nan_trip=1: track the current Lua state per thread too
static volatile bool g_pzOnEarly;                      // pf_zombie=1: track the current Lua state per thread too
static void pz_work_fwd(uint64_t pf, int64_t ticks);   // pf_zombie: A* Work time by pathfinder state (defined with the probe)

// ----------------------------------------------------------------------------------------------------------------
// Lua sampler: count hook on server-thread Lua states (only states with no hook installed; never overwrites one)
// ----------------------------------------------------------------------------------------------------------------
// Describe the top Lua frames of L into two buffers; SEH-guarded, no C++ objects in this frame.
static int lua_stack_seh(lua_State* L, char* stackOut, size_t stackLen, char* funcOut, size_t funcLen) {
    __try {
        lua_Debug ar;
        size_t pos = 0; stackOut[0] = 0; funcOut[0] = 0;
        int frames = 0;
        for (int level = 0; level < 4; level++) {
            memset(&ar, 0, sizeof(ar));
            if (!p_lua_getstack(L, level, &ar)) break;
            if (!p_lua_getinfo(L, "Sln", &ar)) break;
            char frame[160];
            const char* nm = (ar.name && ar.name[0]) ? ar.name : "?";
            if (ar.what && ar.what[0] == 'C')
                _snprintf_s(frame, sizeof(frame), _TRUNCATE, "%s[C]", nm);
            else
                _snprintf_s(frame, sizeof(frame), _TRUNCATE, "%s@%s:%d", nm, ar.short_src, ar.currentline);
            if (frames == 0) {
                if (ar.what && ar.what[0] == 'C') _snprintf_s(funcOut, funcLen, _TRUNCATE, "%s[C]", nm);
                else _snprintf_s(funcOut, funcLen, _TRUNCATE, "%s@%s:%d", nm, ar.short_src, ar.linedefined);
            }
            int w = _snprintf_s(stackOut + pos, stackLen - pos, _TRUNCATE, "%s%s", frames ? " < " : "", frame);
            if (w < 0) break;
            pos += (size_t)w; frames++;
        }
        return frames;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        return -1;
    }
}

// job_lua_diag (off by default; 2026-11-19, docs\astar_booking.md "handlers"): the Lua sampler below records only inside
// the Lua update, but native jobs call Lua in the job phase too. A* outcome handlers alone were 3.5 ms per tick on the
// 100 save (abook_100), and item finder callbacks and spatial-cache filters add more; no profile saw them. With this
// switch, every outermost luabind pcall (0x10D6240, server_phases.h jl_pcall) made while a job's Work runs in the job
// phase is timed per callee and job type. The sampler also records inside it, with its clock started at that call, so
// native search time before the call is never charged to Lua. Keys start with the job type ("AStarPathFinder::Work | ...").
static thread_local int t_jobNow = -1;                     // innermost job type running Work on this thread (hk_job)
// GC split (source-built lua dll only): the dll counts the QPC ticks spent in its own atomic() per state
// (radiant_gcstats, read by jl_gc_ticks in server_phases.h). Atomic time that falls between two samples goes to
// "<job> | <Lua GC atomic()>" instead of the function sampled next, and each callee row gets the atomic time inside it.
struct JobLua { int depth; int job; int64_t lastQpc; uint64_t gcLast, gcStart; };
static thread_local JobLua t_jl;                           // the open outermost job-phase pcall (server thread)
static bool g_jlOn;                                        // set at install: switch on + pcall hook in
static volatile LONG g_jlInCall;                           // 1 while the server thread is inside one (native_prof=4 filter)
static uint64_t (*g_jlGcRead)();                           // server-thread atomic() ticks so far, or null (original dll)
static std::unordered_map<std::string, Stat> g_jlStacks, g_jlFuncs;   // under g_statLock
static inline const char* jl_job_name(int j) { return j >= 0 && j < JB_COUNT ? kJobSites[j].name : "?"; }
static int64_t jl_gc_part(int64_t dt) {                    // the atomic() ticks since the last read, at most dt
    if (!g_jlGcRead) return 0;
    const uint64_t g = g_jlGcRead();
    const int64_t d = (int64_t)(g - t_jl.gcLast);
    t_jl.gcLast = g;
    return d <= 0 ? 0 : (d < dt ? d : dt);
}
static const std::string& jl_key(int j, int which) {       // per job: 0 tail, 1 GC
    static std::string* keys[JB_COUNT][2];
    if (j < 0 || j >= JB_COUNT) j = 0;
    if (!keys[j][which]) keys[j][which] = new std::string(std::string(jl_job_name(j)) + (which ? " | <Lua GC atomic()>" : " | <after last Lua sample>"));
    return *keys[j][which];
}
static void jl_sample(lua_State* L, TlsState& t) {         // count hook inside a job-phase pcall
    LARGE_INTEGER q; QueryPerformanceCounter(&q);
    int64_t dt = q.QuadPart - t_jl.lastQpc;
    if (g_feat.jobLuaDiag < 2 && dt < g_sampleMinTicks) return;   // 2: every count-hook event (~1,000 Lua instructions)
    t.inSample = 1;
    const int64_t gc = jl_gc_part(dt);
    dt -= gc;
    char stack[700], func[200];
    const int n = lua_stack_seh(L, stack, sizeof(stack), func, sizeof(func));
    const std::string jn = std::string(jl_job_name(t_jl.job)) + " | ";
    AcquireSRWLockExclusive(&g_statLock);
    if (gc) add(g_jlStacks, jl_key(t_jl.job, 1), gc, false);
    add(g_jlStacks, jn + (n > 0 ? stack : n < 0 ? "<stack-walk-fault>" : "<no-lua-frame>"), dt, false);
    if (n > 0) add(g_jlFuncs, jn + func, dt, false);
    ReleaseSRWLockExclusive(&g_statLock);
    t_jl.lastQpc = q.QuadPart;
    t.inSample = 0;
}
static inline void jl_begin(int64_t q0) {
    t_jl.depth = 1; t_jl.job = t_jobNow; t_jl.lastQpc = q0; g_jlInCall = 1;
    t_jl.gcLast = t_jl.gcStart = g_jlGcRead ? g_jlGcRead() : 0;
}
static int64_t jl_end(int64_t q1) {                        // books the time after the last sample; returns atomic() ticks inside
    const int j = t_jl.job;
    int64_t tail = q1 - t_jl.lastQpc;
    const int64_t gc = jl_gc_part(tail);
    tail -= gc;
    if (j >= 0 && j < JB_COUNT) {
        AcquireSRWLockExclusive(&g_statLock);
        add(g_jlStacks, jl_key(j, 0), tail, false);        // short Lua, or native work around it
        if (gc) add(g_jlStacks, jl_key(j, 1), gc, false);
        ReleaseSRWLockExclusive(&g_statLock);
    }
    t_jl.depth = 0; g_jlInCall = 0;
    return g_jlGcRead ? (int64_t)(t_jl.gcLast - t_jl.gcStart) : 0;
}

static void hk_lua_count(lua_State* L, lua_Debug*) {
    TlsState& t = t_state;
    if (!t.inUpdate) { if (g_jlOn && t_jl.depth > 0 && !t.inSample) jl_sample(L, t); return; }
    if (t.inSample || !t.updStacks) return;
    LARGE_INTEGER q; QueryPerformanceCounter(&q);
    int64_t dt = q.QuadPart - t.lastSampleQpc;
    if (dt < g_sampleMinTicks) return;
    t.inSample = 1;
    char stack[700], func[200];
    int n = lua_stack_seh(L, stack, sizeof(stack), func, sizeof(func));
    if (n > 0) {
        add(*t.updStacks, stack, dt, false);
        add(*t.updFuncs, func, dt, false);
    } else {
        add(*t.updStacks, n < 0 ? "<stack-walk-fault>" : "<no-lua-frame>", dt, false);
    }
    t.lastSampleQpc = q.QuadPart;
    t.inSample = 0;
}

static void maybe_install_sampler(lua_State* L) {
    if (!p_lua_sethook || GetCurrentThreadId() != g_serverTid) return;
    lua_Hook h = p_lua_gethook(L);
    if (h == hk_lua_count) return;
    if (h != nullptr) { InterlockedIncrement(&g_skippedStates); return; }   // someone else's hook: leave it alone
    p_lua_sethook(L, hk_lua_count, LUA_MASKCOUNT_, kSampleEveryInstructions);
    InterlockedIncrement(&g_hookedStates);
}

// ----------------------------------------------------------------------------------------------------------------
// Hook 3: lua_tolstring (IAT) - remember strings that look like resource URIs; attach the sampler to server states
// ----------------------------------------------------------------------------------------------------------------
// load_prof (load_prof.h): last lua_State each thread passed to lua_tolstring, read by the load profiler thread
static volatile bool g_lpOn;
static volatile DWORD g_lpLTid[16]; static volatile uint64_t g_lpL[16];
static void lp_note_L(void* L) {
    DWORD tid = GetCurrentThreadId();
    for (int i = 0; i < 16; i++) {
        DWORD t = g_lpLTid[i];
        if (t == tid) { g_lpL[i] = (uint64_t)L; return; }
        if (t == 0) {
            if (InterlockedCompareExchange((volatile LONG*)&g_lpLTid[i], (LONG)tid, 0) == 0) { g_lpL[i] = (uint64_t)L; return; }
            if (g_lpLTid[i] == tid) { g_lpL[i] = (uint64_t)L; return; }
        }
    }
}

static const char* hk_lua_tolstring(lua_State* L, int idx, size_t* len) {
    size_t n = 0;
    const char* s = p_lua_tolstring_orig(L, idx, &n);
    if (len) *len = n;
    if (g_lpOn && L) lp_note_L(L);
    if (p_lua_gc && L) {                                   // memory breakdown: Lua heap size, on the VM's own thread
        LONG64 nowMs = (LONG64)GetTickCount64();
        bool server = GetCurrentThreadId() == g_serverTid;
        volatile LONG64* lastMs = server ? &g_luaSampleMsServer : &g_luaSampleMsClient;
        volatile LONG64* kb = server ? &g_luaKbServer : &g_luaKbClient;
        if (nowMs - *lastMs >= 10000) {
            *lastMs = nowMs;
            *kb = p_lua_gc(L, 3 /* LUA_GCCOUNT, KB */, 0);   // reads the state's total; never runs a collection
        }
    }
    if (g_serverTid) maybe_install_sampler(L);
    if (g_astarLogOn || g_glLuaSites || g_nanTripOn || g_pzOnEarly) { TlsState& t = t_state; t.curL = L; LARGE_INTEGER q; QueryPerformanceCounter(&q); t.curLQpc = q.QuadPart; }
    if (g_feat.alias && s && n > 2 && n < sizeof(t_state.lastStr)) {
        if (memchr(s, ':', n) || memchr(s, '/', n)) {
            TlsState& t = t_state;
            memcpy(t.lastStr, s, n); t.lastStr[n] = 0; t.lastStrLen = n; t.lastL = L;
            LARGE_INTEGER q; QueryPerformanceCounter(&q); t.lastStrQpc = q.QuadPart;
        }
    }
    return s;
}

// Walk the Lua stack of L for the first Lua frame; SEH-guarded so a bad state can never crash the game.
static int lua_site_seh(lua_State* L, char* out, size_t outLen) {
    __try {
        lua_Debug ar;
        for (int level = 0; level < 8; level++) {
            memset(&ar, 0, sizeof(ar));
            if (!p_lua_getstack(L, level, &ar)) break;
            if (!p_lua_getinfo(L, "Sl", &ar)) continue;
            if (ar.what && (ar.what[0] == 'L' || ar.what[0] == 'm') && ar.currentline > 0) {
                _snprintf_s(out, outLen, _TRUNCATE, "%s:%d", ar.short_src, ar.currentline);
                return 1;
            }
        }
        return 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        _snprintf_s(out, outLen, _TRUNCATE, "lua-site-fault");
        return 0;
    }
}
// astar_log=2: the requesting action = first Lua frame whose source is not the pathfinder plumbing
// (stonehearth/components/pathfinder/: astar_search.lua, pathfinder_component.lua). Falls back to the first Lua frame.
static int lua_action_site_seh(lua_State* L, char* out, size_t outLen) {
    __try {
        lua_Debug ar; int got = 0;
        for (int level = 0; level < 16; level++) {
            memset(&ar, 0, sizeof(ar));
            if (!p_lua_getstack(L, level, &ar)) break;
            if (!p_lua_getinfo(L, "Sl", &ar)) continue;
            if (!ar.what || (ar.what[0] != 'L' && ar.what[0] != 'm') || ar.currentline <= 0) continue;
            bool plumbing = strstr(ar.short_src, "components/pathfinder/") != nullptr;
            if (!got || !plumbing) { _snprintf_s(out, outLen, _TRUNCATE, "%s:%d", ar.short_src, ar.currentline); got = 1; }
            if (!plumbing) return 1;
        }
        return got;
    } __except (EXCEPTION_EXECUTE_HANDLER) {
        _snprintf_s(out, outLen, _TRUNCATE, "lua-site-fault");
        return 0;
    }
}

// ----------------------------------------------------------------------------------------------------------------
// Hook 1: alias resolver
// ----------------------------------------------------------------------------------------------------------------
typedef EngString* (*resolve_t)(void* self, EngString* out, const EngString* mod, const EngString* alias);
static resolve_t p_resolve_orig;   // trampoline

static void record_resolve(const std::string& key, const std::string& site, int64_t dt, bool miss) {
    InterlockedIncrement64(&g_totalCalls);
    InterlockedAdd64(&g_totalTicks, dt);
    if (miss) InterlockedIncrement64(&g_totalMisses);
    AcquireSRWLockExclusive(&g_statLock);
    add(g_byAlias, key, dt, miss);
    add(g_bySite, site, dt, miss);
    add(g_bySiteAlias, site + "\t" + key, dt, miss);
    Stat& th = g_byThread[GetCurrentThreadId()]; th.calls++; th.ticks += dt; if (miss) th.misses++;
    ReleaseSRWLockExclusive(&g_statLock);
    TlsState& t = t_state;
    if (t.inUpdate) {
        t.updAliasCalls++; t.updAliasTicks += dt; if (miss) t.updMisses++;
        if (t.updSites) add(*t.updSites, site, dt, miss);
    }
}

// SEH filter: runs (first pass) when a C++ exception escapes the original resolver = alias not found.
static int resolve_exception_filter(DWORD code) {
    TlsState& t = t_state;
    if (t.inResolve) {
        LARGE_INTEGER q; QueryPerformanceCounter(&q);
        record_resolve(t.pendKey, t.pendSite, q.QuadPart - t.pendT0, code == 0xE06D7363);
        t.inResolve = 0;
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

static EngString* call_resolve_seh(void* self, EngString* out, const EngString* mod, const EngString* alias) {
    __try {
        return p_resolve_orig(self, out, mod, alias);
    } __except (resolve_exception_filter(GetExceptionCode())) {
        return nullptr;   // never reached: filter always continues the search
    }
}

static EngString* hk_resolve(void* self, EngString* out, const EngString* mod, const EngString* alias) {
    TlsState& t = t_state;
    if (t.inResolve) return p_resolve_orig(self, out, mod, alias);   // re-entrancy: no double counting

    std::string key = es_copy(mod); key += ':'; key += es_copy(alias);
    std::string site = "native";
    // Attribute to Lua only if this thread converted a matching string within the last 1 ms.
    if (t.lastL && t.lastStrLen) {
        LARGE_INTEGER q; QueryPerformanceCounter(&q);
        if ((q.QuadPart - t.lastStrQpc) * 1000 < g_qpf.QuadPart) {
            const char* a = es_data(alias); size_t an = alias->size;
            if (an && an <= t.lastStrLen && memcmp(t.lastStr + (t.lastStrLen - an), a, an) == 0) {
                char buf[192];
                if (lua_site_seh(t.lastL, buf, sizeof(buf))) site = buf; else site = "lua?";
            }
        }
    }
    t.pendKey = key; t.pendSite = site;
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0); t.pendT0 = q0.QuadPart;
    t.inResolve = 1;
    EngString* r = call_resolve_seh(self, out, mod, alias);
    // normal return (exceptions are recorded by the filter and never get here)
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    t.inResolve = 0;
    record_resolve(key, site, q1.QuadPart - q0.QuadPart, false);
    return r;
}

// ----------------------------------------------------------------------------------------------------------------
// Hook 2: server Lua update
// ----------------------------------------------------------------------------------------------------------------
typedef void (*luaupdate_t)(void* self, uint32_t arg);
static luaupdate_t p_update_orig;

static void write_slow_update(double ms, const TlsState& t) {
    if (!g_slow) return;
    std::vector<std::pair<std::string, Stat>> v(t.updSites->begin(), t.updSites->end());
    std::sort(v.begin(), v.end(), [](auto& a, auto& b) { return a.second.ticks > b.second.ticks; });
    AcquireSRWLockExclusive(&g_logLock);
    SYSTEMTIME st; GetLocalTime(&st);
    fprintf(g_slow, "%02d:%02d:%02d.%03d\t%.1f\t%llu\t%.1f\t%llu", st.wHour, st.wMinute, st.wSecond, st.wMilliseconds, ms,
            (unsigned long long)t.updAliasCalls, ticks_to_ms(t.updAliasTicks), (unsigned long long)t.updMisses);
    for (size_t i = 0; i < v.size() && i < 6; i++)
        fprintf(g_slow, "\t%s=%llu/%.1fms", v[i].first.c_str(), (unsigned long long)v[i].second.calls, ticks_to_ms(v[i].second.ticks));
    fputc('\n', g_slow); fflush(g_slow);
    ReleaseSRWLockExclusive(&g_logLock);
}

static FILE* g_slowStacks;

static void write_slow_stacks(double ms, const TlsState& t, int64_t sampledTicks) {
    if (!g_slowStacks) return;
    std::vector<std::pair<std::string, Stat>> v(t.updStacks->begin(), t.updStacks->end());
    std::sort(v.begin(), v.end(), [](auto& a, auto& b) { return a.second.ticks > b.second.ticks; });
    AcquireSRWLockExclusive(&g_logLock);
    SYSTEMTIME st; GetLocalTime(&st);
    fprintf(g_slowStacks, "== %02d:%02d:%02d.%03d update %.1f ms, sampled %.1f ms in %zu stacks\n", st.wHour, st.wMinute, st.wSecond,
            st.wMilliseconds, ms, ticks_to_ms(sampledTicks), v.size());
    for (size_t i = 0; i < v.size() && i < 12; i++)
        fprintf(g_slowStacks, "%8.1f ms %5.1f%%  %s\n", ticks_to_ms(v[i].second.ticks), 100.0 * v[i].second.ticks / (ms * g_qpf.QuadPart / 1000.0), v[i].first.c_str());
    fflush(g_slowStacks);
    ReleaseSRWLockExclusive(&g_logLock);
}

namespace lnat { static void on_update(); }   // lua_native.h (late probes, outside Lua)
static void hk_lua_update(void* self, uint32_t arg) {
    TlsState& t = t_state;
    if (t.inUpdate) { p_update_orig(self, arg); return; }
    if (!g_serverTid) g_serverTid = GetCurrentThreadId();
    lnat::on_update();
    if (!t.updSites) t.updSites = new std::unordered_map<std::string, Stat>();
    if (!t.updStacks) t.updStacks = new std::unordered_map<std::string, Stat>();
    if (!t.updFuncs) t.updFuncs = new std::unordered_map<std::string, Stat>();
    t.updSites->clear(); t.updStacks->clear(); t.updFuncs->clear();
    t.updAliasCalls = t.updMisses = 0; t.updAliasTicks = 0;
    struct Guard { TlsState& t; ~Guard() { t.inUpdate = 0; } } guard{ t };   // reset even if an exception escapes
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    t.lastSampleQpc = q0.QuadPart;
    t.inUpdate = 1;
    p_update_orig(self, arg);
    t.inUpdate = 0;
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    int64_t dt = q1.QuadPart - q0.QuadPart;
    double ms = ticks_to_ms(dt);
    // time after the last Lua sample (native work at the end of the update, or Lua too short to be sampled)
    int64_t tail = q1.QuadPart - t.lastSampleQpc;
    add(*t.updStacks, "<after last Lua sample>", tail, false);
    int64_t sampled = dt - tail;
    if (t.inIter) { t.acc[PH_LUAUPD] += dt; t.calls[PH_LUAUPD]++; }
    bool slow = ms >= kSlowUpdateMs;
    AcquireSRWLockExclusive(&g_statLock);
    g_updates.updates++; g_updates.ticks += dt; if (dt > g_updates.maxTicks) g_updates.maxTicks = dt;
    if (ms >= 50) g_updates.over50++; if (ms >= 100) g_updates.over100++; if (ms >= 250) g_updates.over250++; if (ms >= 1000) g_updates.over1000++;
    for (auto& e : *t.updStacks) { Stat& a = g_stacksAll[e.first]; a.calls += e.second.calls; a.ticks += e.second.ticks;
        if (slow) { Stat& s = g_stacksSlow[e.first]; s.calls += e.second.calls; s.ticks += e.second.ticks; } }
    for (auto& e : *t.updFuncs) { Stat& a = g_funcsAll[e.first]; a.calls += e.second.calls; a.ticks += e.second.ticks;
        if (slow) { Stat& s = g_funcsSlow[e.first]; s.calls += e.second.calls; s.ticks += e.second.ticks; } }
    ReleaseSRWLockExclusive(&g_statLock);
    if (slow) { write_slow_update(ms, t); write_slow_stacks(ms, t, sampled); }
}

// ----------------------------------------------------------------------------------------------------------------
// Server main-loop phase hooks. All targets take <= 4 integer/pointer args and no float args (checked in the
// decompiled code), so forwarding rcx/rdx/r8/r9 and returning rax is exact.
// ----------------------------------------------------------------------------------------------------------------
typedef uint64_t (*gen4_t)(uint64_t, uint64_t, uint64_t, uint64_t);
static gen4_t g_phaseOrig[PH_COUNT];
// render_probe.h client_phases: the client thread's Lua GC loop (0xC74010 also runs there) timed through hk_phase<PH_GC>
static uint64_t (*volatile g_rpGcTimed)(gen4_t, uint64_t, uint64_t, uint64_t, uint64_t);
static volatile DWORD g_rpClientTid;                 // set once the client thread is known (first "rendering frame" marker)

// Where each job phase ended relative to its deadline (Simulation+0x1308 = loop iteration start + 50 ms, set by the
// game loop 0x777420 after its idle-until-deadline): at / past the deadline = the job queue filled the frame (faster
// A* then buys more pathfinding per frame, not more ticks), before it = the queue ran empty (the frame idles until
// the deadline). Per in-run A/B mode [m]: [0] ended early, [1] reached the deadline; slack / overshoot sums in ms.
static uint64_t g_jpEnds[2][2]; static double g_jpSlackMs[2], g_jpOverMs[2];
static uint64_t g_jdgSkipped;                       // A* slices skipped by job_deadline_guard
static inline double job_deadline_past_ms() {             // engine clock - job-phase deadline, in ms (> 0: past it)
    const uint64_t sim = g_jobsSim;
    if (!sim || !g_engBase) return -1e9;
    const bool ms = *(volatile uint8_t*)(g_engBase + 0x262A4D1) != 0;
    int64_t now;
    if (ms) now = (int64_t)timeGetTime(); else { LARGE_INTEGER q; QueryPerformanceCounter(&q); now = q.QuadPart; }
    return (double)(now - *(volatile int64_t*)(sim + 0x1308)) * (ms ? 1.0 : 1000.0 / (double)g_qpf.QuadPart);
}
// job_trim_speed_max=N (> 0): the trim applies only while the game speed is <= N; faster, the job phase runs to the real
// deadline. Speed = float at Simulation+0x15F8 (game tick 0x76AC00: game_time(+0x10F4, ms) += (int)(tick_interval(+0x1318)
// * speed(+0x15F8)); same object as the deadline at +0x1308). Why: speed3_trim0_200 vs speed3_200 - at 3x the ticks are
// long enough that the trim starves pathfinding (2.2x the solves per real second without it, for 5 % fewer ticks/s), while
// at 1x the trim costs no solves and gains ~5 % ticks/s. A NaN / garbage read keeps the trim (comparison is false).
static uint64_t g_trimSpeedOff; static float g_trimSpeedSeen = -1.0f;   // server thread (job loop / guard); log only
// Pathfinding fairness (issue 19, job_fair_core.h): job_trim_pct_max caps the trim by the job phase's own length (on a slow PC
// the tick leaves the job phase ~12 ms, and a fixed 8 ms trim left pathfinding ~4 ms: a crafter's ingredient search timed
// out, ACE marked the order stuck and the crafter never built its workshop); job_astar_floor_ms gives pathfinding at least
// that many ms per phase while it has work before the trim / guard apply; job_guard_skip_max stops the guard from skipping
// the same pathfinder frame after frame. All server thread.
#include "job_fair_core.h"
static jobfair::Phase g_jf;
static jobfair::Streaks g_jfStreaks;
static double g_jfBudgetMs = -1.0;                         // ms from this job phase's start to its deadline
static uint64_t g_jfPhases, g_jfCapped, g_jfStarvedChecks, g_jfStreakRuns; static double g_jfBudgetSum;   // log only
static inline double job_trim_ms() {                       // job_budget_trim_ms when active (0 in an A/B "off" period)
    if (g_feat.jobBudgetTrimMs <= 0 || (g_feat.abSeconds && g_feat.abJobTrim && !g_abMode)) return 0.0;
    if (g_feat.jobTrimSpeedMax > 0 && g_jobsSim) {
        const float sp = *(volatile float*)(g_jobsSim + 0x15F8);
        g_trimSpeedSeen = sp;
        if (sp > (float)g_feat.jobTrimSpeedMax) { g_trimSpeedOff++; return 0.0; }
    }
    return jobfair::effective_trim_ms((double)g_feat.jobBudgetTrimMs, g_feat.jobTrimPctMax, g_jfBudgetMs);
}
static inline bool job_astar_starved() { return g_jf.starved((double)g_feat.jobAstarFloorMs); }
static inline void job_fair_phase_begin() {                // PH_JOBS start (g_jobsSim already set)
    g_jf.begin();
    g_jfBudgetMs = -job_deadline_past_ms();                // -1e9 past: no engine yet -> 1e9 ms: the cap never bites
    if (g_feat.jobTrimPctMax > 0 && g_feat.jobBudgetTrimMs > 0) {
        g_jfPhases++; if (g_jfBudgetMs < 1e6) g_jfBudgetSum += g_jfBudgetMs;
        if (jobfair::effective_trim_ms((double)g_feat.jobBudgetTrimMs, g_feat.jobTrimPctMax, g_jfBudgetMs) < (double)g_feat.jobBudgetTrimMs) g_jfCapped++;
    }
}
// job_budget_trim_ms: the job loop 0x77B4B0 asks "deadline expired?" (0x69C4E0: *deadline < now) before every RunOne, at
// 0x77BB47 (return 0x77BB4C). There, the deadline counts as passed that many ms earlier, so the phase ends early and the work
// after it (traces, GC step) fits inside the 50 ms frame. Every other caller of 0x69C4E0 (idle wait, GC, ...) is unchanged.
static const Site kSiteDeadlineExpired = { 0x69C4E0, {0x40,0x53,0x48,0x83,0xEC,0x20,0x48,0x8B,0xD9,0xE8,0x70,0xEC,0x96,0xFF,0x48,0x3B}, 6, "Deadline::Expired" };
static const uint32_t kRetJobLoopDeadline = 0x77BB4C;
typedef bool (*deadline_expired_t)(const int64_t* deadline);
static deadline_expired_t g_dlExpiredOrig;
static uint64_t g_trimmedEnds;
static bool hk_deadline_expired(const int64_t* dl) {
    if ((uint64_t)_ReturnAddress() - g_engBase != kRetJobLoopDeadline) return g_dlExpiredOrig(dl);
    const double trim = job_trim_ms();
    if (trim <= 0.0) return g_dlExpiredOrig(dl);
    if (job_astar_starved()) { g_jfStarvedChecks++; return g_dlExpiredOrig(dl); }   // pathfinding below its floor: stock check
    const bool ms = *(volatile uint8_t*)(g_engBase + 0x262A4D1) != 0;
    int64_t now;
    if (ms) now = (int64_t)timeGetTime(); else { LARGE_INTEGER q; QueryPerformanceCounter(&q); now = q.QuadPart; }
    const int64_t trimUnits = ms ? (int64_t)trim : (int64_t)(trim * (double)g_qpf.QuadPart / 1000.0);
    const bool expired = *dl - trimUnits < now;
    if (expired && !(*dl < now)) g_trimmedEnds++;          // ended because of the trim (the real deadline was still ahead)
    return expired;
}
// gc_floor_ms=N (> 0; needs job_budget_trim_ms > 0 and job_trim_speed_max > 0): while the speed rule has the trim off (game
// speed > job_trim_speed_max), the server's idle Lua GC gets at least N ms per frame. The loop iteration 0x76BD30 ends with
// the idle GC: it computes the budget inline (0x76BF24..0x76BF7A: a third of the time left before the frame deadline
// +0x1308; 1 ms when less than tick_interval(+0x1318)/10 but at least 2 ms is left; else 0), sets a local deadline
// [rsp+50h] and calls the GC loop 0xC74010 (thunk 0x646EB; lua_gc(STEP, 5) until that deadline expires or a cycle ends)
// at 0x76BF7F. (0x777380 has the same formula but runs only from another branch, 0x76BEB0, never at a running game
// speed: speed4_floor2_200 with a hook there raised 0 frames.) With the trim off the job phase runs to the frame deadline,
// so the GC gets 0 and the incremental collector runs only from allocations inside the Lua update, where its atomic step
// lands too (speed4_aware_200 vs speed4_trim8_200: Lua updates >= 250 ms 6 -> 76, atomic steps >= 100 ms 1 -> 47).
// The floor patches that one call: when the loop's deadline is less than N ms ahead, it is moved to now + N ms (the local
// is not read after the call). Such a frame gets up to N ms longer; the GC work moves back between frames. Every frame at
// speed <= job_trim_speed_max, or with an engine budget >= N, calls the loop unchanged. Same logic, different GC timing
// (a GC-timing switch). The loop is called through its thunk and patched entry, so gc_idle still counts it.
static const uint32_t kRvaGcLoopCall = 0x76BF7F, kRvaGcLoopThunk = 0x646EB, kRvaGcLoop = 0xC74010;
static const uint8_t kGcLoopCallArgs[] = { 0x48,0x8B,0x4B,0x20, 0x48,0x8D,0x54,0x24,0x50 };   // mov rcx,[rbx+20h]; lea rdx,[rsp+50h]
static const uint8_t kGcLoopStub[] = { 0x4C,0x8B,0xC3 };    // relay stub: mov r8, rbx (the Simulation) as the third argument
typedef void (*gc_loop_t)(uint64_t scriptHost, int64_t* deadline);
static bool g_gcFloorOn;
static uint64_t g_gcFloorRaised[2], g_gcFloorKept;        // server thread; raised from [0] no budget (deadline passed) [1] a smaller one
static double g_gcFloorMsSum;
// gc_idle_pause=1 (same call site; GC-timing class, off by default; docs\scaling_study.md S4, memory_levers.md lever 4):
// the loop above steps lua_gc(STEP, 5) until its deadline or a cycle END, and a STEP in GCSpause starts a NEW cycle
// (markroot) whatever the pause threshold says. With the trim / the GC floor the loop gets time in nearly every frame,
// so the collector runs cycle after cycle and the configured pause (lua.gc_step_pause 125 / lua_gc_pause) never applies.
// With the switch, the frame skips the loop when our lua dll says no cycle is due (lua_gc(L, LUA_GCDUE): paused AND
// below the threshold); cycles then start from allocations (luaC_checkGC, the normal pause rule) and the idle loop helps
// every frame while one runs. An older lua dll answers -1: the loop runs as before (counted as 'unsupported').
static const int kLuaGcDue = 100;                         // LUA_GCDUE (hook\lua51\src\lua.h)
static uint64_t g_gcIdleSkipped, g_gcIdleRan, g_gcIdleUnsupported;   // server thread
static bool g_gcIdlePauseOn;
// client_gc_idle_pause=1 (GC-timing class, off by default; 1.1 B.2, docs\section_a_fps_load.md): the same rule for the
// CLIENT. Its main loop calls the GC loop 0xC74010 at the end of every frame with a ~1 ms deadline (reached through
// hk_phase<PH_GC>, phases=1), so the client collector, too, starts a new cycle in the frame after one ends: 1.22 ms of
// every frame on the 200 save (client_phases, 2026-12-11), steps of 10-24 ms in a fifth of the seconds. With the switch
// the frame skips the loop while no cycle is due (paused AND below the pause threshold, lua.gc_step_pause 125 /
// lua_gc_pause); the cycle then starts when the heap reaches that threshold and the loop helps every frame while it runs.
// Same collector, same objects freed, same finalizers in the same order; only WHEN the cycles run (and the peak client
// heap: up to pause % of the live heap) changes. The client thread = any thread but the server's (only the two Lua
// threads run this loop; before the server's first iteration nothing is skipped).
static volatile bool g_cgcOn;
static uint64_t g_cgcSkipped, g_cgcRan, g_cgcUnsupported;  // client thread
static uint64_t g_cgcCycles; static int g_cgcPrevDue = -1;      // client GC cycles ended (1 -> 0 transitions of LUA_GCDUE)
static uint64_t g_cgcRestFrom, g_cgcForced;                    // client_gc_max_wait_s: tick count the rest began at (0 = not resting); cycles started by it
static uint64_t g_cgcCapped; static double g_cgcCappedKb;      // client_gc_debt_cap_kb: frames capped, debt dropped (KB)
static uint64_t g_cgcLongN;                                    // client GC loop calls over 15 ms logged (cgc_call)
static uint64_t g_cgcHeapN; static double g_cgcHeapSumKb; static int g_cgcHeapMinKb = INT_MAX, g_cgcHeapMaxKb;
// The Settings' "Lua garbage collector: Generational" (lua_gc_mode.h) replaces the incremental collector this pacing is
// made for (its STEP runs young collections and finalizer batches): once the dll is told Generational in this session
// (lgc_apply), both client switches stand aside - the stock loop runs every frame, no debt cap - until the game restarts
// (a state leaves generational mode only at its next step, so "chosen back" alone would not be safe at once).
static volatile LONG g_cgcGenSeen;
static uint64_t g_cgcGenAside;                                 // frames the client loop ran as stock for that reason
static bool cgc_skip(uint64_t scriptHost) {
    void* const L = scriptHost ? *(void* volatile*)scriptHost : nullptr;   // ScriptHost+0: its lua_State
    if (!L || !p_lua_gc) return false;
    if (g_cgcGenSeen) { g_cgcGenAside++; return false; }
    const int kb = p_lua_gc((lua_State*)L, 3, 0);                      // LUA_GCCOUNT: heap KB
    if (kb > 0) {
        g_cgcHeapN++; g_cgcHeapSumKb += kb;
        if (kb < g_cgcHeapMinKb) g_cgcHeapMinKb = kb;
        if (kb > g_cgcHeapMaxKb) g_cgcHeapMaxKb = kb;
    }
    const int due = p_lua_gc((lua_State*)L, kLuaGcDue, 0);
    if (due == 0 && g_cgcPrevDue == 1) g_cgcCycles++;              // a cycle ended since the last frame
    g_cgcPrevDue = due;

    // client_gc_max_wait_s: client scripts (the game's and mods') drop engine objects without destroying them and count on the
    // collector to take them off the screen (GitHub issue 25: the hole under a building). The stock pacing did that within
    // ~1 s; a small quiet town can rest for minutes. After this long the loop runs: its STEP in the pause state starts a cycle.
    bool startCycle = false;
    if (due != 0) g_cgcRestFrom = 0;
    else if (g_feat.clientGcIdlePause == 1 && g_feat.clientGcMaxWaitS > 0) {
        const uint64_t now = GetTickCount64();
        if (!g_cgcRestFrom) g_cgcRestFrom = now;
        else if (now - g_cgcRestFrom >= (uint64_t)g_feat.clientGcMaxWaitS * 1000u) { g_cgcRestFrom = now; g_cgcForced++; startCycle = true; }
    }
    if (startCycle) g_cgcRan++;
    else if (due == 0) { g_cgcSkipped++; if (g_feat.clientGcIdlePause == 1) return true; }   // =2 counts only (the loop runs as stock)
    else if (due < 0) g_cgcUnsupported++; else g_cgcRan++;
    // client_gc_debt_cap_kb (GC timing, off by default): 5.1's luaC_step adds totalbytes - GCthreshold to gcdept ("how far
    // behind schedule") and lua_gc(STEP) keeps stepping until gcdept < 1 KB, so a debt that piled up outside the loop
    // (allocation-driven steps while the gate is open, the start of a cycle) is paid in ONE call: 40-50 MB of marking =
    // 60-77 ms (client_gc_idle_pause on, 20261211_085646; the stock pacing has the same calls at 20-31 ms). Capping the
    // debt the frame's loop starts with spreads that work over the next frames' 1 ms budgets. Same collector and order
    // of work; the cycle only ends a little later (the heap a little bigger). Only on our lua51 build (LUA_GCDUE known):
    // gcdept = global_State +0x90 there (lstate.h).
    if (due >= 0 && g_feat.clientGcDebtCapKb > 0) {
        uint8_t* const g = *(uint8_t* const*)((const uint8_t*)L + 0x20);   // L->l_G
        const uint64_t cap = (uint64_t)g_feat.clientGcDebtCapKb * 1024u;
        uint64_t& dept = *(uint64_t*)(g + 0x90);
        if (dept > cap) { g_cgcCapped++; g_cgcCappedKb += (double)(dept - cap) / 1024.0; dept = cap; }
    }
    return false;
}
static void cgc_log() {
    logf("client_gc_idle_pause: client GC loop %s in %llu frames (no cycle due), ran in %llu; %llu cycles (%llu started by client_gc_max_wait_s); client heap %.1f MB avg, %.1f - %.1f MB%s",
         g_feat.clientGcIdlePause == 1 ? "skipped" : "(count only) not due", (unsigned long long)g_cgcSkipped, (unsigned long long)g_cgcRan, (unsigned long long)g_cgcCycles, (unsigned long long)g_cgcForced, g_cgcHeapN ? g_cgcHeapSumKb / g_cgcHeapN / 1024.0 : 0.0,
         g_cgcHeapN ? g_cgcHeapMinKb / 1024.0 : 0.0, g_cgcHeapMaxKb / 1024.0,
         g_cgcUnsupported ? " - the lua dll does not know LUA_GCDUE: the loop ran as before" : "");
}
static void cgc_summary(FILE* f) {
    fprintf(f, "cgc_active\t%d\ncgc_mode\t%d\ncgc_cycles\t%llu\ncgc_skipped\t%llu\ncgc_ran\t%llu\ncgc_unsupported\t%llu\ncgc_heap_mb_avg\t%.1f\ncgc_heap_mb_min\t%.1f\ncgc_heap_mb_max\t%.1f\n",
            g_cgcOn ? 1 : 0, g_feat.clientGcIdlePause, (unsigned long long)g_cgcCycles, (unsigned long long)g_cgcSkipped, (unsigned long long)g_cgcRan, (unsigned long long)g_cgcUnsupported,
            g_cgcHeapN ? g_cgcHeapSumKb / g_cgcHeapN / 1024.0 : 0.0, g_cgcHeapN ? g_cgcHeapMinKb / 1024.0 : 0.0, g_cgcHeapMaxKb / 1024.0);
    fprintf(f, "cgc_debt_cap_kb\t%d\ncgc_capped_frames\t%llu\ncgc_capped_debt_mb\t%.1f\ncgc_long_calls_logged\t%llu\n", g_feat.clientGcDebtCapKb,
            (unsigned long long)g_cgcCapped, g_cgcCappedKb / 1024.0, (unsigned long long)g_cgcLongN);
    fprintf(f, "cgc_generational_aside\t%d\ncgc_generational_aside_frames\t%llu\ncgc_max_wait_s\t%d\ncgc_max_wait_cycles\t%llu\n", g_cgcGenSeen ? 1 : 0, (unsigned long long)g_cgcGenAside, g_feat.clientGcMaxWaitS, (unsigned long long)g_cgcForced);
}
static bool g_glbOn;                                       // gc_load_burst installed (pool_release.h; server thread from here)
static void glb_hook(uint64_t scriptHost);
// lua_heap_census=N (diagnostic, off by default; docs\lua_heap_census.md): our lua dll's radiant_heapcensus walks the
// server state's WHOLE heap (every table by class / key shape, every Lua closure by definition site, userdata by type,
// strings) - what a Lua-side census cannot see (closures, upvalues, objects only C++ or the registry hold). Runs here, on
// the server thread before the idle GC loop (no Lua code runs; the census allocates nothing in Lua), every N minutes
// after the first call and whenever the run folder has a file 'heap_census_now' (looked for once a second, deleted).
// Stalls the server for the walk (~1 s per few million objects). Output lua_heap_census.tsv; a hook.log line per census.
// Needs our source-built lua dll (the original has no radiant_heapcensus: then OFF with a log line).
typedef int (*heapcensus_t)(void* L, char* buf, int cap, int top);
static heapcensus_t p_heapcensus;
static bool g_heapCensusOn;
static double g_hcNextMs = -1, g_hcLastPollMs;
static int g_hcCount;
static char* g_hcBuf;
static const int kHcCap = 8 << 20;
static void heap_census_run(void* L, const char* why) {
    if (!g_hcBuf) { g_hcBuf = (char*)malloc(kHcCap); if (!g_hcBuf) { logf("lua_heap_census: no %d MB buffer - OFF", kHcCap >> 20); g_heapCensusOn = false; return; } }
    const double t0 = ms_since_start();
    const int n = p_heapcensus(L, g_hcBuf, kHcCap, 150);
    const double dt = ms_since_start() - t0;
    g_hcCount++;
    if (n < 0) { logf("lua_heap_census #%d (%s): FAILED (%d) after %.0f ms", g_hcCount, why, n, dt); return; }
    if (FILE* f = open_run_file(L"lua_heap_census.tsv", L"a")) {
        fprintf(f, "# census %d (%s) at t_s %.1f, %.0f ms\n", g_hcCount, why, t0 / 1000.0, dt);
        fwrite(g_hcBuf, 1, (size_t)n, f); fprintf(f, "\n"); fclose(f);
    }
    const char* nl = (const char*)memchr(g_hcBuf, '\n', (size_t)n);
    logf("lua_heap_census #%d (%s) at %.0f s, %.0f ms: %.*s", g_hcCount, why, t0 / 1000.0, dt, nl ? (int)(nl - g_hcBuf) : n, g_hcBuf);
}
static void heap_census_tick(uint64_t scriptHost) {
    void* const L = scriptHost ? *(void* volatile*)scriptHost : nullptr;   // ScriptHost+0: the server lua_State
    if (!L) return;
    const double now = ms_since_start(), period = g_feat.luaHeapCensus * 60000.0;
    if (g_hcNextMs < 0) g_hcNextMs = now + period;
    if (now >= g_hcNextMs) { g_hcNextMs = now + period; heap_census_run(L, "timer"); return; }
    if (now - g_hcLastPollMs >= 1000.0) {
        g_hcLastPollMs = now;
        wchar_t p[MAX_PATH]; swprintf_s(p, L"%s\\heap_census_now", g_runDir);
        if (GetFileAttributesW(p) != INVALID_FILE_ATTRIBUTES) { DeleteFileW(p); heap_census_run(L, "trigger"); }
    }
}
static void hk_gc_loop_call(uint64_t scriptHost, int64_t* dl, uint64_t sim) {
    const gc_loop_t loop = (gc_loop_t)(g_engBase + kRvaGcLoopThunk);
    if (g_glbOn) glb_hook(scriptHost);
    if (g_heapCensusOn) heap_census_tick(scriptHost);
    if (g_gcIdlePauseOn) {
        void* const L = scriptHost ? *(void* volatile*)scriptHost : nullptr;   // ScriptHost+0: the server lua_State (0xC74010)
        const int due = L ? p_lua_gc((lua_State*)L, kLuaGcDue, 0) : 1;
        if (due == 0) { g_gcIdleSkipped++; return; }
        if (due < 0) g_gcIdleUnsupported++; else g_gcIdleRan++;
    }
    const float sp = *(volatile float*)(sim + 0x15F8);
    if (!(g_feat.gcFloorMs > 0 && g_feat.jobBudgetTrimMs > 0 && g_feat.jobTrimSpeedMax > 0 && sp > (float)g_feat.jobTrimSpeedMax)) { loop(scriptHost, dl); return; }
    const bool ms = *(volatile uint8_t*)(g_engBase + 0x262A4D1) != 0;   // engine clock 0x7A5AC0: QPC, or timeGetTime ms
    int64_t now;
    if (ms) now = (int64_t)timeGetTime(); else { LARGE_INTEGER q; QueryPerformanceCounter(&q); now = q.QuadPart; }
    const int64_t floorUnits = ms ? (int64_t)g_feat.gcFloorMs : (int64_t)((double)g_feat.gcFloorMs * (double)g_qpf.QuadPart / 1000.0);
    if (*dl >= now + floorUnits) { g_gcFloorKept++; loop(scriptHost, dl); return; }
    g_gcFloorRaised[*dl <= now ? 0 : 1]++;
    *dl = now + floorUnits;
    LARGE_INTEGER q0, q1; QueryPerformanceCounter(&q0);
    loop(scriptHost, dl);
    QueryPerformanceCounter(&q1);
    g_gcFloorMsSum += ticks_to_ms(q1.QuadPart - q0.QuadPart);
}
static void job_phase_end_stats() {
    if (!g_jobsSim || !g_engBase) return;
    const double d = job_deadline_past_ms();
    const int m = g_abMode ? 1 : 0;
    if (d >= 0) { g_jpEnds[m][1]++; g_jpOverMs[m] += d; } else { g_jpEnds[m][0]++; g_jpSlackMs[m] -= d; }
}

// Frame anatomy (server thread; measurement only): per loop iteration, when each phase last ended (ms after the
// iteration start) and where the two engine deadlines sat (Simulation+0x1308 jobs, +0x1310 the other one set by the
// loop; both relative to the iteration start). Summed per A/B mode, averaged in the per-minute log.
static int64_t g_anIterStart; static double g_anEnd[PH_COUNT];
static double g_anSum[2][PH_COUNT + 3]; static uint64_t g_anCnt[2][PH_COUNT + 3];   // + [PH_COUNT] dl 1308, [+1] dl 1310, [+2] length
static inline double an_deadline_ofs_ms(uint64_t sim, uint32_t off) {   // deadline - now, in ms (at the iteration start)
    const bool ms = *(volatile uint8_t*)(g_engBase + 0x262A4D1) != 0;
    int64_t now;
    if (ms) now = (int64_t)timeGetTime(); else { LARGE_INTEGER q; QueryPerformanceCounter(&q); now = q.QuadPart; }
    return (double)(*(volatile int64_t*)(sim + off) - now) * (ms ? 1.0 : 1000.0 / (double)g_qpf.QuadPart);
}
static double g_anDl[2];

// client_gc_idle_pause (any mode): a client GC loop call over 15 ms gets a hook.log line (first 80) with the collector's
// state, debt (gcdept), totalbytes - GCthreshold and string-table size before / after (global_State of our lua51 build:
// gcstate +0x2A, strt.nuse +0x08 / size +0x0C, GCthreshold +0x78, totalbytes +0x80, gcdept +0x90; lstate.h).
static uint64_t cgc_call(gen4_t orig, uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (cgc_skip(a)) return 0;
    const uint8_t* const L = a ? *(const uint8_t* volatile*)a : nullptr;
    const uint8_t* const g = L ? *(const uint8_t* const*)(L + 0x20) : nullptr;   // L->l_G
    uint8_t st0 = 0; int64_t over0 = 0; uint64_t dept0 = 0, tot0 = 0; int ssz0 = 0, snu0 = 0;
    if (g) { st0 = g[0x2A]; tot0 = *(const uint64_t*)(g + 0x80); over0 = (int64_t)(tot0 - *(const uint64_t*)(g + 0x78));
             dept0 = *(const uint64_t*)(g + 0x90); snu0 = *(const int*)(g + 0x08); ssz0 = *(const int*)(g + 0x0C); }
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    const uint64_t r = (g_rpGcTimed && GetCurrentThreadId() == g_rpClientTid) ? g_rpGcTimed(orig, a, b, c, d) : orig(a, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    const double ms = (double)(q1.QuadPart - q0.QuadPart) * 1000.0 / (double)g_qpf.QuadPart;
    if (g && ms > 15.0 && g_cgcLongN < 80) {
        g_cgcLongN++;
        logf("client GC call %.1f ms: state %d -> %d, gcdept %.1f -> %.1f KB, totalbytes %.1f MB (%+.1f KB vs threshold before), "
             "strings %d / %d -> %d / %d (cycle %llu)", ms, st0, g[0x2A], dept0 / 1024.0, *(const uint64_t*)(g + 0x90) / 1024.0,
             tot0 / 1048576.0, over0 / 1024.0, snu0, ssz0, *(const int*)(g + 0x08), *(const int*)(g + 0x0C), (unsigned long long)g_cgcCycles);
    }
    return r;
}

template <int ID>
static uint64_t hk_phase(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (ID == PH_GC && g_cgcOn && g_serverTid && GetCurrentThreadId() != g_serverTid) return cgc_call(g_phaseOrig[ID], a, b, c, d);   // client_gc_idle_pause
    if (ID == PH_GC && g_rpGcTimed && GetCurrentThreadId() == g_rpClientTid) return g_rpGcTimed(g_phaseOrig[ID], a, b, c, d);   // client_phases
    TlsState& t = t_state;
    if (ID == PH_IDLEWAIT) {   // runs between iterations, on the server thread only
        if (GetCurrentThreadId() != g_serverTid) return g_phaseOrig[ID](a, b, c, d);
        LARGE_INTEGER w0; QueryPerformanceCounter(&w0);
        uint64_t wr = g_phaseOrig[ID](a, b, c, d);
        LARGE_INTEGER w1; QueryPerformanceCounter(&w1);
        int64_t dw = w1.QuadPart - w0.QuadPart;
        t.secAcc[PH_IDLEWAIT] += dw;
        AcquireSRWLockExclusive(&g_statLock);
        g_phase.ticks[PH_IDLEWAIT] += dw; g_phase.calls[PH_IDLEWAIT]++;
        if (dw > g_phase.maxTicks[PH_IDLEWAIT]) g_phase.maxTicks[PH_IDLEWAIT] = dw;
        ReleaseSRWLockExclusive(&g_statLock);
        return wr;
    }
    if (!t.inIter || GetCurrentThreadId() != g_serverTid) return g_phaseOrig[ID](a, b, c, d);   // e.g. client-side GC
    int id = ID;
    if (ID == PH_TIMERS_GAME && g_simPtr && a == g_simPtr + 0x1690) id = PH_TIMERS_REAL;      // real-time vs game-time tracker
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    if (ID == PH_JOBS) { t.inJobsPhase = 1; InterlockedIncrement(&g_lookupEpoch); g_jobsSim = a; job_fair_phase_begin(); }   // (v7: deadline at sim+0x1308)   // tiles are only evicted in the tick
    const LONG prevPhase = g_phaseNow; g_phaseNow = id;
    uint64_t r = g_phaseOrig[ID](a, b, c, d);
    g_phaseNow = prevPhase;
    if (ID == PH_JOBS) { t.inJobsPhase = 0; if (g_batchN || g_hasCarry) flush_batch(); job_phase_end_stats(); }   // run what's left of the batch
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    t.acc[id] += q1.QuadPart - q0.QuadPart; t.calls[id]++;
    if (g_anIterStart) g_anEnd[id] = ticks_to_ms(q1.QuadPart - g_anIterStart);   // frame anatomy
    return r;
}

#include "gap_probe.h"   // gap_probe=1: the server frame's time outside LoopIteration, split (measurement only, 1.1 item 22)

// ---- job Work() hooks (exclusive time per job type) ----
static gen4_t g_jobOrig[JB_COUNT];
static gen4_t g_taskletWorkOrig;
static bool astar_try_defer(uint64_t a, uint64_t b, uint64_t c, uint64_t d);   // parallel A* (below)
static void probe_begin();                                                       // A* probe (below)
static void probe_end(int64_t ticks, bool nested);

// ---- spatial cache creation log (sc_log=1): vanilla ai_service.lua keeps ONE native spatial cache per filter
//      FUNCTION forever (never destroyed); callers that pass fresh closures create a new permanent cache + filler job
//      each time. This logs every native creation with its description and the Lua call site.
typedef uint64_t (*gen6_t)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t);
static const Site kSiteCreateSpatialCache = { 0xEA2720, {0x48,0x8B,0xC4,0x4C,0x89,0x48,0x20,0x4C,0x89,0x40,0x18,0x55,0x56,0x57,0x41,0x56}, 7, "sim.create_spatial_cache" };
static gen6_t g_scCreateOrig; static FILE* g_scFile; static volatile LONG g_scCreated;
static int lua_traceback_seh(lua_State* L, char* out, size_t outLen, int maxFrames) {
    __try {
        lua_Debug ar; size_t pos = 0; out[0] = 0; int frames = 0;
        for (int level = 0; level < maxFrames; level++) {
            memset(&ar, 0, sizeof(ar));
            if (!p_lua_getstack(L, level, &ar) || !p_lua_getinfo(L, "Sln", &ar)) break;
            const char* nm = (ar.name && ar.name[0]) ? ar.name : "?";
            int w = (ar.what && ar.what[0] == 'C') ? _snprintf_s(out + pos, outLen - pos, _TRUNCATE, "%s%s[C]", frames ? " < " : "", nm)
                                                   : _snprintf_s(out + pos, outLen - pos, _TRUNCATE, "%s%s@%s:%d", frames ? " < " : "", nm, ar.short_src, ar.currentline);
            if (w < 0) break;
            pos += (size_t)w; frames++;
        }
        return frames;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
}
static void copy_cstr_seh(const char* s, char* out, size_t outLen) {
    out[0] = 0; if (!s) return;
    __try { size_t i = 0; for (; i + 1 < outLen && s[i]; i++) out[i] = (s[i] >= 32 && s[i] < 127 && s[i] != '\t') ? s[i] : '?'; out[i] = 0; }
    __except (EXCEPTION_EXECUTE_HANDLER) { out[0] = 0; }
}
static lua_State* luabind_obj_state_seh(uint64_t obj) { __try { return obj ? *(lua_State**)obj : nullptr; } __except (EXCEPTION_EXECUTE_HANDLER) { return nullptr; } }
static uint64_t hk_create_spatial_cache(uint64_t a, uint64_t b, uint64_t c, uint64_t d, uint64_t e, uint64_t f) {
    LONG n = InterlockedIncrement(&g_scCreated);
    if (g_scFile && (n <= 2000 || n % 100 == 0)) {
        char desc[200], key[120], tb[1200] = "";
        copy_cstr_seh((const char*)e, desc, sizeof(desc));
        copy_cstr_seh((const char*)d, key, sizeof(key));
        lua_State* L = luabind_obj_state_seh(c);
        if (L && p_lua_getstack && p_lua_getinfo) lua_traceback_seh(L, tb, sizeof(tb), 10);
        fprintf(g_scFile, "%.1f\t%ld\t%s\t%s\t%s\n", ms_since_start() / 1000.0, n, desc, key, tb);
        fflush(g_scFile);
    }
    return g_scCreateOrig(a, b, c, d, e, f);
}
static uint64_t peek_u64_seh_impl(uint64_t a) { __try { return *(uint64_t*)a; } __except (EXCEPTION_EXECUTE_HANDLER) { return 0; } }
static uint64_t peek_u64_seh(uint64_t a) { return a ? peek_u64_seh_impl(a) : 0; }
// SpatialCacheFiller size census (every minute with the instance census, server thread, read only; shared note
// spatial_cache_filler.md): the engine keeps one spatial cache + filler per filter function for the whole session.
// Layout (decompile): filler +0xB8 = its SpatialCache, +0x50 = "[scf N]" id, +0xC8/+0xD0/+0xD8 = starting-entity
// vector<int> (begin / end / capacity end), +0xE8/+0xF0/+0xF8 = changed-entity vector<{id, kind}> (8 bytes each).
// SpatialCache +0x60 = its entity data; there an MSVC unordered_map<entity id, ...> (contains check 0x7997F0: list head
// +0x28, bucket vector +0x38..+0x48, mask +0x50), so +0x30 = entries.
struct ScfSize { uint64_t data, entries, bucketBytes, queueBytes, pending; int id; bool ok; };
static void scf_size_seh(uint64_t a, ScfSize* o) {
    o->ok = false; o->data = o->entries = o->bucketBytes = o->queueBytes = o->pending = 0; o->id = -1;
    __try {
        o->id = *(int32_t*)(a + 0x50);
        const uint64_t sb = *(uint64_t*)(a + 0xC8), se = *(uint64_t*)(a + 0xD0), sc = *(uint64_t*)(a + 0xD8);
        const uint64_t cb = *(uint64_t*)(a + 0xE8), ce = *(uint64_t*)(a + 0xF0), cc = *(uint64_t*)(a + 0xF8);
        o->queueBytes = (sc >= sb ? sc - sb : 0) + (cc >= cb ? cc - cb : 0);
        const uint64_t sCur = *(uint64_t*)(a + 0xE0), cCur = *(uint64_t*)(a + 0x100);
        const uint64_t sN = se >= sb ? (se - sb) / 4 : 0, cN = ce >= cb ? (ce - cb) / 8 : 0;
        o->pending = (sN > sCur ? sN - sCur : 0) + (cN > cCur ? cN - cCur : 0);
        const uint64_t cache = *(uint64_t*)(a + 0xB8);
        if (!cache) return;
        const uint64_t d = *(uint64_t*)(cache + 0x60);
        if (!d) return;
        o->data = d;
        o->entries = *(uint64_t*)(d + 0x30);
        const uint64_t bb = *(uint64_t*)(d + 0x38), be = *(uint64_t*)(d + 0x48);
        o->bucketBytes = be >= bb ? be - bb : 0;
        o->ok = true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { o->ok = false; }
}
static void scf_size_census(const std::unordered_map<uint64_t, int64_t>& fillers) {
    uint64_t entries = 0, buckets = 0, queues = 0, pending = 0, maxE = 0, faults = 0, hist[5] = {};
    std::unordered_set<uint64_t> datas; ScfSize top[3] = {};
    for (auto& e : fillers) {
        ScfSize s; scf_size_seh(e.first, &s);
        if (!s.ok) { faults++; continue; }
        queues += s.queueBytes; pending += s.pending;
        if (datas.insert(s.data).second) { entries += s.entries; buckets += s.bucketBytes; }   // (a shared data block counts once)
        hist[s.entries == 0 ? 0 : s.entries < 100 ? 1 : s.entries < 1000 ? 2 : s.entries < 10000 ? 3 : 4]++;
        if (s.entries > maxE) maxE = s.entries;
        for (int k = 0; k < 3; k++) if (s.entries > top[k].entries) { for (int m = 2; m > k; m--) top[m] = top[m - 1]; top[k] = s; break; }
    }
    // node estimate: MSVC list node = next + prev + key/value (>= 16 bytes) = >= 32 bytes, plus the heap header
    logf("SpatialCacheFiller sizes: %zu fillers, %zu distinct cache data blocks (%llu unreadable); cache entries %llu (max %llu; "
         "caches with 0 / 1-99 / 100-999 / 1k-9999 / 10k+ entries: %llu / %llu / %llu / %llu / %llu); hash buckets %.1f MB, "
         "entry nodes >= %.1f MB (32 B each, estimate); filler queues %.1f MB capacity, %llu entries pending; top caches by entries: "
         "scf %d %llu, scf %d %llu, scf %d %llu",
         fillers.size(), datas.size(), (unsigned long long)faults, (unsigned long long)entries, (unsigned long long)maxE,
         (unsigned long long)hist[0], (unsigned long long)hist[1], (unsigned long long)hist[2], (unsigned long long)hist[3], (unsigned long long)hist[4],
         buckets / 1048576.0, entries * 32.0 / 1048576.0, queues / 1048576.0, (unsigned long long)pending,
         top[0].id, (unsigned long long)top[0].entries, top[1].id, (unsigned long long)top[1].entries, top[2].id, (unsigned long long)top[2].entries);
}
// ---- A* attribution (astar_log=1): who creates the pathfinders that eat the job phase? Per pathfinder: creating Lua
//      site (first Lua frame of the state that just passed the name in) + name (Tasklet name std::string at pf+0x20),
//      Work time, solved / exhausted callbacks, restarts. Aggregated per "site | name" -> astar_sites.tsv every minute.
// Outcome kinds (docs\re_astar_waste.md 1.4): every A* work segment (work since the previous outcome) is charged to how it ended.
enum { PK_SOLVED, PK_ENDED, PK_CANCELLED, PK_UNREACH, PK_NOSEED, PK_COSTBOUND, PK_MAXSTEPS, PK_MANAGED, PK_OTHER, PK_RESTART, PK_DTOR, PK_N };
struct PfSite { std::string key, action; uint64_t created = 0, destroyed = 0, works = 0, solved = 0, exhausted = 0, restarts = 0, neverSolved = 0;
                double workMs = 0, wastedMs = 0, lifeS = 0; uint64_t kindN[PK_N] = {}; double kindMs[PK_N] = {};
                uint64_t hN = 0; double hMs = 0, tailMs = 0; };   // astar_log_book: outcome handlers, slice tails after them
#include "skip_probe_core.h"                               // astar_skip_probe: segment / comparison state (SpSeg, SpTarget)
#include "astar_waste_core.h"                              // astar_waste_probe: per-pathfinder state (AwPf)
struct PfRec { PfSite* site = nullptr; int64_t createdMs = 0; double workMs = 0; uint32_t works = 0, solved = 0, exhausted = 0, restarts = 0;
               double segMs = 0; uint32_t segWorks = 0; int lastKind = -1;
               SpSeg spSeg; SpTarget sp;                   // astar_skip_probe
               AwPf aw; };                                 // astar_waste_probe (astar_waste_core.h)
static SRWLOCK g_pfLock = SRWLOCK_INIT;
static std::unordered_map<uintptr_t, PfRec>* g_pfs;
static std::unordered_map<std::string, PfSite*>* g_pfSites;
static inline void astar_log_work(uint64_t pf, int64_t ticks) {
    double ms = ticks_to_ms(ticks);
    AcquireSRWLockExclusive(&g_pfLock);
    auto it = g_pfs->find((uintptr_t)pf);
    if (it != g_pfs->end()) { PfRec& r = it->second; r.workMs += ms; r.works++; r.segMs += ms; r.segWorks++; r.site->workMs += ms; r.site->works++; }
    ReleaseSRWLockExclusive(&g_pfLock);
}
// astar_log_book (off by default; needs astar_log; 2026-11-19, docs\astar_booking.md). The old booking added a slice's time to the
// segment open when the slice RETURNED. A search that ends inside a slice runs its outcome handler there (OnSolved /
// OnExhausted call the Lua callbacks: the AI's next think steps, often destroy()), so the end of every finished search was
// booked to the NEXT segment, mostly as destroyed_mid_search. Now one slice of pathfinder pf is split:
//   - at an outcome of pf (solved, an exhaustion, an acting restart) outside a handler: the slice time so far that is not
//     booked yet goes to the segment that just ended, before it is charged;
//   - the outermost outcome handler inside the slice (any pathfinder): its time goes to the handler row of its outcome kind,
//     not to any segment (it is Lua / engine bookkeeping, not search work);
//   - the rest when the slice returns: after an outcome of pf with no node popped after its handler (the search did not go
//     on) it is that outcome's tail (added to the outcome kind's ms); otherwise it is search work of the open segment.
// Exclusive times throughout (nested jobs' time is theirs). Observe only: no engine state is changed.
struct AsSlice { uint64_t pf; int64_t q0; int childIdx; int hDepth; int lastKind; bool popAfter; bool active; int64_t booked; };
static thread_local AsSlice t_asSlice;
static volatile bool g_astarBook;                          // set at install: astar_log_book and the outcome hooks are in
struct AsSliceScope {                                      // one A* Work call (server thread); nested slices save the outer one
    AsSlice save; bool on;
    AsSliceScope(bool on_, uint64_t pf, int64_t q0, int childIdx) : save(t_asSlice), on(on_) {
        if (on) t_asSlice = AsSlice{ pf, q0, childIdx, 0, -1, false, true, 0 };
    }
    ~AsSliceScope() { if (on) t_asSlice = save; }
};
static inline int64_t as_slice_part(uint64_t pf) {         // not yet booked slice time of pf, now (0 outside its slice / in a handler)
    AsSlice& s = t_asSlice;
    if (!g_astarBook || !s.active || s.pf != pf || s.hDepth) return 0;
    LARGE_INTEGER q; QueryPerformanceCounter(&q);
    const int64_t part = (q.QuadPart - s.q0) - t_state.jobChild[s.childIdx] - s.booked;
    if (part <= 0) return 0;
    s.booked += part;
    return part;
}
static void astar_log_slice_end(uint64_t pf, int64_t excl);   // (after the outcome aggregates)

// ---- astar_ro would-park census (multithreading Design v7 step 1; the accessors are further down, before the modifier memo).
//      Per A* Work slice on the server thread: the FIRST reason a worker thread would have to hand the slice to the main
//      thread (a nav write, a door cell, an invalid destination, the solved / exhausted handlers), and whether it took a
//      std::mutex outside the handlers (the handlers' Lua is main-thread work anyway). RO_NONE = the whole slice could have
//      run on a worker as it is.
enum RoReason { RO_NONE, RO_CREATE, RO_DATA, RO_REFRESH, RO_REBUILD, RO_DOOR, RO_DST, RO_SOLVED, RO_EXHAUSTED, RO_NREASON };
static const char* const kRoReasonName[RO_NREASON] = { "read-only", "tile create", "tile data alloc", "lazy refresh", "subspace rebuild",
                                                        "door cache miss", "invalid destination", "solved", "exhausted" };
// Hot statistics counters (A* caches / accessors, several per expansion): an executor of a parallel round counts into its
// own thread-local block (no shared cache lines between workers) and folds it into the shared totals once per round
// (hot_fold, end of run_round_items); the main thread counts into the totals directly. Array sizes: RC_N 4, RO_NREASON 9,
// FR_N 5 (static_asserts next to those enums).
struct HotCnt {
    uint64_t ecCalls, ecNoBorder, ecInvalidFirst, ecHits, ecInvalidMid, ecSegReplayed, ecReplayedElems, ecMisses, ecFillNoStore, ecStored;
    uint64_t roOk[4], roNeed[4][9], frcHit, frcWhy[5], doorRo, pidHits, pidMisses;
    uint64_t h2Skipped, h2Kept, portalFast, portalDelegated, mmHits, mmMisses, mmStored, hpFast, hpOther;
};
static thread_local HotCnt t_hot;
#define HOT(field, global) (*(t_isWorker ? &t_hot.field : &(global)))   // (t_isWorker: declared with the batch machinery)
static void hot_fold();                                    // defined after every counter it folds
struct RoSlice { int active, first, nested, mutex, handler; };   // handler = depth inside OnSolved / OnExhausted
static thread_local RoSlice t_roSlice;
static int g_roMode;                                       // 0 off, 1 on, 2 on + verify (set after the hooks are installed)
static volatile bool g_roOff;                              // a verify mismatch switched the accessors off
static bool g_roCensus;
static uint64_t g_roSlices[2][2], g_roSliceFirst[2][2][RO_NREASON], g_roSliceMutex[2][2];   // [A/B mode][nested]
static inline bool ro_on() { return g_roMode && !g_roOff && !(g_feat.abSeconds && g_feat.abRo && !g_abMode); }
static inline void ro_event(int reason) { RoSlice& s = t_roSlice; if (s.active && !s.handler && !s.first) s.first = reason; }
struct RoSliceScope {                                      // one A* Work call (server thread); nested scopes save the outer one
    RoSlice save; bool on;
    RoSliceScope(bool on_, bool nested) : save(t_roSlice), on(on_) { if (on) t_roSlice = RoSlice{ 1, RO_NONE, nested ? 1 : 0, 0, 0 }; }
    ~RoSliceScope() {
        if (!on) return;
        const RoSlice& s = t_roSlice; int m = g_abMode ? 1 : 0;
        g_roSlices[m][s.nested]++; g_roSliceFirst[m][s.nested][s.first]++; if (s.mutex) g_roSliceMutex[m][s.nested]++;
        t_roSlice = save;
    }
};

template <int J>
static uint64_t hk_job(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (GetCurrentThreadId() != g_serverTid) return g_jobOrig[J](a, b, c, d);
    // job_deadline_guard: past the job-phase deadline, a scheduler-driven A* slice is skipped (the scheduler's next deadline
    // check ends the phase; the pathfinder runs next frame). The engine checks the deadline only between RunOne calls, and
    // RunOne runs an entity's Work up to 8 times: job phases ended 7-9 ms past their deadline in 76-86 % of frames
    // (run 20261118_074912), which is most of why frames take ~55 ms instead of 50.
    if (J == JB_ASTAR && g_feat.jobDeadlineGuard && !(g_feat.abSeconds && g_feat.abJobGuard && !g_abMode)) {
        const TlsState& tg = t_state;
        if (tg.inJobsPhase && tg.jobDepth == 0 && job_deadline_past_ms() + job_trim_ms() >= 0.0) {
            // issue 19: no skip while pathfinding is below its floor, or for a pathfinder skipped job_guard_skip_max times running
            if (job_astar_starved()) g_jfStarvedChecks++;
            else if (!g_jfStreaks.may_skip(a, g_feat.jobGuardSkipMax)) g_jfStreakRuns++;
            else { g_jf.slice_skipped(); g_jdgSkipped++; return 0; }
        }
    }
    if (J == JB_ASTAR && g_feat.astarParallel && astar_try_defer(a, b, c, d)) return 0;   // batched; runs at the next flush
    if (J == JB_SPATIALFILL && a) {                        // SpatialCacheFiller instances: how many exist, how fast new ones appear
        static std::unordered_set<uint64_t>* seen = new std::unordered_set<uint64_t>();
        static std::unordered_map<uint64_t, int64_t>* lastWork = new std::unordered_map<uint64_t, int64_t>();
        static int64_t lastLog;
        int64_t now = (int64_t)ms_since_start();
        if (seen->insert(a).second && seen->size() <= 16)
            logf("SpatialCacheFiller #%zu at %p (cache %p)", seen->size(), (void*)a, (void*)peek_u64_seh(a + 0xb8));
        (*lastWork)[a] = now;
        if (now - lastLog >= 60000) {                      // instances that did work in the last minute vs ever seen
            lastLog = now; size_t active = 0;
            for (auto& e : *lastWork) if (now - e.second < 60000) active++;
            logf("SpatialCacheFiller census: %zu instances seen so far, %zu worked in the last 60 s", seen->size(), active);
            scf_size_census(*lastWork);                    // entries / container memory of every filler's cache
        }
    }
    TlsState& t = t_state;
    int depth = t.jobDepth;
    if (depth >= 15) return g_jobOrig[J](a, b, c, d);
    t.jobChild[depth + 1] = 0;
    t.jobDepth = depth + 1;
    struct Guard { TlsState& t; int d; ~Guard() { t.jobDepth = d; } } guard{ t, depth };
    struct JobNow { int save; explicit JobNow(int j) : save(t_jobNow) { t_jobNow = j; } ~JobNow() { t_jobNow = save; } } jobNow(J);   // job_lua_diag
    const bool probe = (J == JB_ASTAR) && g_feat.astarProbe;
    if (probe) probe_begin();
    if (J == JB_ASTAR) g_astarDepth++;                     // native sampler: "server thread is inside an A* job"
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    AsSliceScope asScope(J == JB_ASTAR && g_astarBook, a, q0.QuadPart, depth + 1);   // astar_log_book (no-op otherwise)
    uint64_t r;
    {
        RoSliceScope roScope(J == JB_ASTAR && g_roCensus && ro_on(), depth > 0);   // astar_ro census (no-op otherwise)
        r = g_jobOrig[J](a, b, c, d);
    }
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    if (J == JB_ASTAR) g_astarDepth--;
    if (J == JB_ASTAR && depth == 0 && t.inJobsPhase) {   // job_fair: scheduler-driven pathfinding time in this phase
        g_jf.slice_ran(ticks_to_ms(q1.QuadPart - q0.QuadPart));
        if (g_feat.jobGuardSkipMax > 0) g_jfStreaks.ran(a);
    }
    if (probe) probe_end(q1.QuadPart - q0.QuadPart, depth > 0);
    int64_t incl = q1.QuadPart - q0.QuadPart;
    int64_t excl = incl - t.jobChild[depth + 1];
    if (J == JB_ASTAR && g_astarLogOn) { if (asScope.on) astar_log_slice_end(a, excl); else astar_log_work(a, excl); }
    if (J == JB_ASTAR && g_pzOnEarly) pz_work_fwd(a, excl);
    if (J == JB_ASTAR) { int m = g_abMode ? 1 : 0; g_abAstarTicks[m] += excl; g_abAstarCalls[m]++; }
    t.jobChild[depth] += incl;              // our inclusive time is child time for the enclosing job
    int where = t.inJobsPhase ? 0 : 1;
    if (where == 0) t.secJobs[J] += excl;
    AcquireSRWLockExclusive(&g_statLock);
    JobAgg& g = g_jobs[J];
    g.calls[where]++; g.incl[where] += incl; g.excl[where] += excl; if (incl > g.maxIncl) g.maxIncl = incl;
    ReleaseSRWLockExclusive(&g_statLock);
    return r;
}

// base Tasklet::Work: count calls per concrete class (vtable) to discover job types we don't hook
static uint64_t hk_tasklet_work(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (GetCurrentThreadId() == g_serverTid && a) {
        uintptr_t vt = *(uintptr_t*)a;
        AcquireSRWLockExclusive(&g_statLock); g_taskletCensus[vt]++; ReleaseSRWLockExclusive(&g_statLock);
    }
    return g_taskletWorkOrig(a, b, c, d);
}

// RTTI class name for a vtable (MSVC x64 Complete Object Locator at vtable[-1]); SEH-guarded, read-only
static int rtti_name_seh(uintptr_t vt, uintptr_t imageBase, char* out, size_t outLen) {
    __try {
        const uint32_t* col = *(const uint32_t**)(vt - 8);
        if (!col || col[0] != 1) return 0;
        const char* name = (const char*)(imageBase + col[3] + 16);   // TypeDescriptor: pVFTable, spare, name[]
        _snprintf_s(out, outLen, _TRUNCATE, "%s", name);
        return 1;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return 0; }
}

// =================================================================================================================
// Parallel A* — batching + fiber migration.
//   * On the server thread, inside the job phase, A* Work() calls coming straight from the scheduler are recorded in a
//     batch instead of running. The scheduler state is untouched (the task simply stays active).
//   * The batch is flushed only at safe points (before FairTaskScheduler::RunOne, and after the job phase), never from
//     inside a scheduler call.
//   * Flush = worker threads run each batched Work() inside its own fiber. Anything not thread-safe (solved/exhausted
//     handlers, nav-grid tile creation, ANY Lua API call) parks the fiber. After all workers finish, the main thread
//     resumes parked fibers in batch order, so the rest of those steps (incl. Lua callbacks) runs on the main thread
//     with no worker running — exactly like the original serial code path.
// =================================================================================================================
struct PoolFiber;
struct RoDoorCtx { int door, miss; };            // astar_ro door walk state: per item (it survives a park), per thread otherwise
struct AbortStep {};                                // v7: thrown by park() to abandon a parked step (caught in run_item_seh)
struct PItem {
    uint64_t pf, b, c, d;
    void* rep;                 // shared_ptr control block (strong ref held while batched)
    PoolFiber* pfb;            // pooled fiber running this item (null when not started / finished)
    LPVOID returnFiber;
    LONG state;                // 0 pending, 1 running, 2 parked, 3 done, 4 skipped, 5 run-serial (published by the join barrier)
    int parkReason;
    int failed;
    int inEnsure;              // v6: inside a first-touch tile refresh (per item: survives a park/migration)
    RoDoorCtx roDoor;          // v7: read-only door walk depth / cache misses of this item
    int extra;                 // v7: further Work slices of the same pathfinder merged into this item (run back to back)
    int abortReq;              // v7: a mutation arrived while parked: the step is abandoned when it resumes (mut_pre)
};
static const int kMaxBatch = 64;
static const int kMaxExtraSlices = 7;              // v7: up to 8 slices per pathfinder per batch: FairTaskScheduler::RunOne
                                                   // (0xB733E0) runs an entity's Work up to priority (1..8, 0xB31380) times in a row
static PItem g_batch[kMaxBatch];
static volatile LONG g_nextItem;
static PItem g_carry;                              // the call that hit a duplicate; becomes the next batch's first item
static volatile LONG g_flushPending, g_parallelActive;
// CachingAllocator hooks are gated on g_allocGate = (parallel round running) || (memory-breakdown observe window)
static volatile LONG g_allocGate, g_allocObserve;
static uint64_t g_allocInst[16]; static volatile LONG g_allocInstN;   // allocator instances seen (memory breakdown)
static bool g_inFlush;
static thread_local int t_isWorker;
static thread_local PItem* t_curItem;
static bool g_parOn;                               // parallel machinery installed (g_workerCount 0 = inline on main)
static int g_workerCount;
static HANDLE g_workStart[8], g_allDone;
static volatile LONG g_roundGen, g_workersBusy;    // round handoff: main bumps the generation, workers count down
static int64_t g_spinTicksWorker, g_spinTicksMain;  // spin before blocking on an event (QPC ticks)
static gen4_t g_migOrig[MIG_COUNT];
static gen4_t g_tileIterOrig, g_tileCreateOrig, g_runOneOrig;
// v5 item-owned nav lock (tile walk FUN_18067a810 + tile create FUN_180652b00): the owner is an item, not a thread,
// because door-filter Lua parks *inside* the walk and the item's tail later finishes the walk on the main thread.
static PItem* volatile g_navOwner;
static int g_navDepth;                             // recursion depth, touched only by the owner
static int g_executors;                            // threads that run items in a round (workers + main if it helps)
static bool g_mainHelps;
static bool g_stopOnAnyPark;                       // fallback to A3 semantics if the mutator hooks could not be installed
static volatile LONG g_inTails;                    // main thread is running parked tails (no worker running); stub gate
static volatile LONG g_alwaysOne = 1;              // gate for stubs that must always run (probe mode)
static thread_local int t_parkHandlers;            // T1: solved/exhausted handlers park on the main thread too
static volatile LONG g_parFailed;                  // a batched search threw: parallel A* is off for the rest of the session
static volatile LONG g_parCoresOff;                // "CPU cores used" Auto re-check found 2 cores: no more batching
static SRWLOCK g_allocLock = SRWLOCK_INIT;         // serializes CachingAllocator while >1 executor runs
static gen4_t g_cAllocOrig, g_cFreeOrig, g_tileLookupOrig, g_tileTouchOrig, g_tileEnsureOrig;
// per-thread copy of the grid's one-entry tile cache, valid for one round (tiles are only evicted in the tick)
struct TileTls { uint64_t grid; int x, y, z; uint64_t tile; LONG epoch; };
static thread_local TileTls t_tile;
static volatile LONG g_tileEpoch = 1;
static volatile LONG g_stopNew;                    // set by a Lua / nav_wait park: workers take no new items this round
struct ParStats { uint64_t batches = 0, items = 0, skipped = 0, carries = 0, refFail = 0, failed = 0, serial = 0, maxBatch = 0;
                  volatile LONG64 parked[MIG_COUNT] = {}; int64_t flushTicks = 0, parTicks = 0, tailTicks = 0;
                  uint64_t rounds = 0, parkWithLock = 0, navLeftover = 0;
                  volatile LONG64 fibersCreated = 0, fibersReused = 0, fibersDropped = 0, workerBusyTicks = 0;
                  volatile LONG64 navSpins = 0, earlyT1 = 0, earlyT2 = 0, earlyKind[MK_COUNT] = {}, mutCalls[MK_COUNT] = {};
                  volatile LONG64 allocLocked = 0, allocContended = 0, tileTlsHits = 0, tileLocked = 0;
                  volatile LONG64 tileTabHits = 0, tileVerifiedHits = 0, tileFirstTouch = 0;
                  uint64_t merged = 0; volatile LONG64 extraRun = 0, extraDropped = 0;
                  volatile LONG64 aborted = 0, abortT[2] = {}; };
static ParStats g_par;

// ---- fiber pool: a fiber runs items in a loop, so the ~1 MB stack is created once and reused (A3 created one per item)
struct alignas(16) PoolFiber { SLIST_ENTRY link; LPVOID fiber; PItem* item; };
static SLIST_HEADER g_fiberPool;
static void run_item_seh(PItem* it);
static VOID CALLBACK pool_fiber_proc(LPVOID p) {
    PoolFiber* pfb = (PoolFiber*)p;
    for (;;) {
        PItem* it = pfb->item;
        run_item_seh(it);
        it->state = 3;
        SwitchToFiber(it->returnFiber);                    // owner recycles this fiber; resumed later with a new item
    }
}
static PoolFiber* get_fiber(PItem* it) {
    PoolFiber* pfb = (PoolFiber*)InterlockedPopEntrySList(&g_fiberPool);
    if (pfb) { InterlockedIncrement64(&g_par.fibersReused); }
    else {
        pfb = (PoolFiber*)_aligned_malloc(sizeof(PoolFiber), 16);
        if (!pfb) return nullptr;
        pfb->fiber = CreateFiberEx(64 * 1024, 1024 * 1024, FIBER_FLAG_FLOAT_SWITCH, pool_fiber_proc, pfb);
        if (!pfb->fiber) { _aligned_free(pfb); return nullptr; }
        InterlockedIncrement64(&g_par.fibersCreated);
    }
    pfb->item = it;
    return pfb;
}
static void put_fiber(PoolFiber* pfb, bool healthy) {   // after an exception the fiber is dropped, not reused
    if (healthy) { InterlockedPushEntrySList(&g_fiberPool, &pfb->link); return; }
    InterlockedIncrement64(&g_par.fibersDropped);
    DeleteFiber(pfb->fiber); _aligned_free(pfb);
}

// spin (with pause) for up to `limit` QPC ticks for done() to become true, then block on the auto-reset event.
// A stale signal from an earlier round only causes one extra loop iteration.
template <class F>
static void wait_until(F done, HANDLE ev, int64_t limit) {
    if (done()) return;
    if (limit > 0) {
        LARGE_INTEGER s; QueryPerformanceCounter(&s);
        for (unsigned n = 1;; n++) {
            YieldProcessor();
            if (done()) return;
            if ((n & 31) == 0) { LARGE_INTEGER c; QueryPerformanceCounter(&c); if (c.QuadPart - s.QuadPart > limit) break; }
        }
    }
    while (!done()) WaitForSingleObject(ev, INFINITE);
}

static void* acquire_strong(uint64_t pf) {                 // enable_shared_from_this: weak ptr {ptr +0x50, rep +0x58}
    void* rep = *(void**)(pf + 0x58);
    if (!rep) return nullptr;
    volatile LONG* uses = (volatile LONG*)((char*)rep + 8);
    for (;;) { LONG u = *uses; if (u <= 0) return nullptr; if (InterlockedCompareExchange(uses, u + 1, u) == u) return rep; }
}
static void release_strong(void* rep) {                    // MSVC _Ref_count_base: vtbl[0] _Destroy, vtbl[1] _Delete_this
    if (!rep) return;
    if (InterlockedDecrement((volatile LONG*)((char*)rep + 8)) == 0) {
        void** vt = *(void***)rep;
        ((void (*)(void*))vt[0])(rep);
        if (InterlockedDecrement((volatile LONG*)((char*)rep + 0xC)) == 0) ((void (*)(void*))vt[1])(rep);
    }
}

// CachingAllocator wrappers: exclusive while a round runs with >1 executor (RAII: Allocate may throw bad_alloc)
struct AllocGuard {
    bool on;
    AllocGuard() : on(g_parallelActive && g_executors > 1) {
        if (!on) return;
        InterlockedIncrement64(&g_par.allocLocked);
        if (!TryAcquireSRWLockExclusive(&g_allocLock)) { InterlockedIncrement64(&g_par.allocContended); AcquireSRWLockExclusive(&g_allocLock); }
    }
    ~AllocGuard() { if (on) ReleaseSRWLockExclusive(&g_allocLock); }
};
static void note_alloc_instance(uint64_t a) {
    LONG n = g_allocInstN < 16 ? g_allocInstN : 16;
    for (LONG i = 0; i < n; i++) if (g_allocInst[i] == a) return;
    LONG k = InterlockedIncrement(&g_allocInstN) - 1;
    if (k < 16) g_allocInst[k] = a; else InterlockedDecrement(&g_allocInstN);
}
// v7 Stage B: per-executor magazines in front of the pooled sizes (< 0x200 B) while a round runs with >1 executor, so the
// shared lock is taken once per kMagBatch blocks instead of once per block (v6: 5-17 % of allocations contended). Blocks of
// one (allocator instance, size) are interchangeable (the pool keeps one free list per size: Allocate 0x1551A80 /
// Deallocate 0x1551AA0 -> 0x1550540 / 0x1550930), so a block allocated on one thread may be freed on another. Bounded:
// <= 4 classes x 64 blocks per executor, and every magazine is drained back into the pools when the flush ends (main
// thread, workers idle) - nothing is kept between flushes. The pool statistics at +0 count magazine blocks as allocated.
struct MagClass { uint64_t inst, size; uint32_t n; void* p[64]; };
struct Mag { MagClass c[4]; };
static const uint32_t kMagCap = 64, kMagBatch = 32;
static Mag g_mags[9];                                      // workers 0..7, [8] = the main thread when it helps
static thread_local Mag* t_mag;
static volatile LONG64 g_magRefills, g_magDrains;
struct AllocLock {                                          // the shared lock, RAII (Allocate may throw bad_alloc)
    AllocLock() { if (!TryAcquireSRWLockExclusive(&g_allocLock)) { InterlockedIncrement64(&g_par.allocContended); AcquireSRWLockExclusive(&g_allocLock); } }
    ~AllocLock() { ReleaseSRWLockExclusive(&g_allocLock); }
};
static inline MagClass* mag_class(uint64_t inst, uint64_t size) {   // this executor's magazine for (inst, size), or null
    Mag* m = (g_parallelActive && g_executors > 1 && t_isWorker) ? t_mag : nullptr;
    if (!m || size >= 0x200) return nullptr;
    for (MagClass& c : m->c) if (c.inst == inst && c.size == size) return &c;
    for (MagClass& c : m->c) if (!c.inst) { c.inst = inst; c.size = size; c.n = 0; return &c; }
    return nullptr;
}
static void mag_drain_all() {                              // main thread, no round running: every block back to its pool
    for (Mag& m : g_mags)
        for (MagClass& c : m.c) {
            while (c.n) g_cFreeOrig(c.inst, (uint64_t)c.p[--c.n], c.size, 0);
            c.inst = 0; c.size = 0;
        }
}
static uint64_t hk_calloc(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (g_allocObserve && a) note_alloc_instance(a);
    if (MagClass* mc = mag_class(a, b)) {
        if (!mc->n) {
            AllocLock lk; InterlockedIncrement64(&g_magRefills); InterlockedIncrement64(&g_par.allocLocked);
            while (mc->n < kMagBatch) mc->p[mc->n++] = (void*)g_cAllocOrig(a, b, 0, 0);
        }
        return (uint64_t)mc->p[--mc->n];
    }
    AllocGuard g; return g_cAllocOrig(a, b, c, d);
}
static uint64_t hk_cfree(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {   // (allocator, block, size)
    if (MagClass* mc = mag_class(a, c)) {
        if (mc->n == kMagCap) {
            AllocLock lk; InterlockedIncrement64(&g_magDrains); InterlockedIncrement64(&g_par.allocLocked);
            while (mc->n > kMagCap - kMagBatch) g_cFreeOrig(a, (uint64_t)mc->p[--mc->n], c, 0);
        }
        mc->p[mc->n++] = (void*)b;
        return 0;
    }
    AllocGuard g; return g_cFreeOrig(a, b, c, d);
}

// v7 deadline-aware batching. The job loop (0x77B4B0) checks its frame deadline (Simulation+0x1308, engine clock 0x7A5AC0:
// QPC, or timeGetTime ms when the flag at 0x262A4D1 is set) after every RunOne; a deferred slice returns at once, so a batch
// used to grow to 64 items x 8 slices and its flush ran several ms past the deadline (run 20261118_064554: +3.7 ms idle
// per tick in parallel periods, yet fewer ticks/s). Now the batch is flushed at the next RunOne as soon as its predicted
// flush time (slices x measured flush time per slice, EMA) would reach the deadline.
static double g_flushTicksPerSlice;                        // EMA, QPC ticks (server thread)
static int g_batchSlices;                                  // slices in the current batch (items + merged extras)
static uint64_t g_deadlineFlushes;
static inline void batch_deadline_check() {
    const uint64_t sim = g_jobsSim;
    if (!sim || g_flushTicksPerSlice <= 0.0) return;
    const bool ms = *(volatile uint8_t*)(g_engBase + 0x262A4D1) != 0;
    int64_t now;
    if (ms) now = (int64_t)timeGetTime(); else { LARGE_INTEGER q; QueryPerformanceCounter(&q); now = q.QuadPart; }
    double need = g_batchSlices * g_flushTicksPerSlice;
    if (ms) need = need * 1000.0 / (double)g_qpf.QuadPart;
    const double trim = job_trim_ms();                     // job_budget_trim_ms: the phase ends that much earlier
    if (trim > 0.0) need += ms ? trim : trim * (double)g_qpf.QuadPart / 1000.0;
    if (now + (int64_t)need >= *(volatile int64_t*)(sim + 0x1308) && !g_flushPending) { g_flushPending = 1; g_deadlineFlushes++; }
}
static bool astar_try_defer(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    TlsState& t = t_state;
    if (!g_parOn || g_parFailed || g_parCoresOff || g_inFlush || !t.inJobsPhase || t.jobDepth != 0) return false;   // only scheduler-driven calls
    if (g_feat.abParallel && !g_abMode) return false;      // in-run A/B: "off" period = vanilla serial path
    for (LONG i = 0; i < g_batchN; i++) {
        if (g_batch[i].pf == a) {                          // this pathfinder already has a slice in the batch
            // v7: merge up to kMaxExtraSlices more slices into its item (run back to back on the same fiber) instead of ending
            // the batch: the scheduler revisits a pathfinder after ~9 others, and every batch end costs a round hand-off
            // (run 20261118_062600: ~70 rounds per tick, no net gain with 2 workers)
            PItem& m = g_batch[i];
            if (g_feat.astarParallel == 2 && m.extra < kMaxExtraSlices && (uint32_t)m.b == (uint32_t)b && (uint8_t)m.c == (uint8_t)c) {   // Work(int budget, bool flag)
                m.extra++; g_par.merged++; g_batchSlices++;
                batch_deadline_check();
                return true;
            }
            if (g_hasCarry) return false;                  // (cannot happen: a flush runs before the next RunOne)
            void* rep = acquire_strong(a);
            if (!rep) { g_par.refFail++; return false; }
            g_carry = PItem{ a, b, c, d, rep, nullptr, nullptr, 0, 0, 0 };
            g_hasCarry = true; g_par.carries++;
            g_flushPending = 1;
            return true;
        }
    }
    if (g_batchN >= kMaxBatch) return false;               // should not happen (flush pending at 64)
    void* rep = acquire_strong(a);
    if (!rep) { g_par.refFail++; return false; }
    g_batch[g_batchN] = PItem{ a, b, c, d, rep, nullptr, nullptr, 0, 0, 0 };
    g_batchN++; g_batchSlices++;
    if (g_batchN >= kMaxBatch) g_flushPending = 1;
    else if (g_feat.astarParallel == 2) batch_deadline_check();
    return true;
}

static void park(int reason) {
    PItem* it = t_curItem;
    if (!it) return;
    if (g_navOwner == it) InterlockedIncrement64((volatile LONG64*)&g_par.parkWithLock);   // expected for door-filter Lua
    InterlockedIncrement64(&g_par.parked[reason]);
    it->parkReason = reason;
    // Lua / nav_wait parks hold or need the nav lock: end the round. Handler parks don't (v5), unless in A3 fallback.
    if (mig_mid_step(reason) || g_stopOnAnyPark) g_stopNew = 1;
    it->state = 2;                                         // after parkReason: lock waiters read state
    SwitchToFiber(it->returnFiber);                        // resumes later, on the main thread
    if (it->abortReq) throw AbortStep{};                   // v7: abandon this step (see mut_pre); unwinds to run_item_seh
}

static int item_exception_filter(PItem* it, EXCEPTION_POINTERS* ep) {
    if (it->abortReq) { InterlockedIncrement64(&g_par.aborted); return EXCEPTION_EXECUTE_HANDLER; }   // a requested abandon, not a failure
    it->failed = 1;
    logf("ERROR: exception 0x%08lX in batched A* Work (pf %p) at %p (engine RVA 0x%llX)", ep->ExceptionRecord->ExceptionCode, (void*)it->pf,
         ep->ExceptionRecord->ExceptionAddress, (unsigned long long)((uintptr_t)ep->ExceptionRecord->ExceptionAddress - g_engBase));
    if (InterlockedExchange(&g_parFailed, 1) == 0)       // fail-safe: no more batching; vanilla path from now on
        logf("ERROR: parallel A* DISABLED for this session after an exception in a batched search");
    g_stopNew = 1;
    return EXCEPTION_EXECUTE_HANDLER;
}
static void run_item_seh(PItem* it) {
    __try {
        g_jobOrig[JB_ASTAR](it->pf, it->b, it->c, it->d);
        for (int s = 0; s < it->extra; s++) {              // v7 merged slices: same pathfinder, in order
            // only while still on an executor (after a park the item finishes on the main thread: the rest is dropped, the
            // scheduler simply calls this pathfinder again later) and while it is still active and enabled
            if (!t_isWorker || *(int*)(it->pf + 0x40) != 0 || *(uint8_t*)(it->pf + 0x14E) == 0) {
                InterlockedAdd64(&g_par.extraDropped, it->extra - s); break;
            }
            InterlockedIncrement64(&g_par.extraRun);
            g_jobOrig[JB_ASTAR](it->pf, it->b, it->c, it->d);
        }
    }
    __except (item_exception_filter(it, GetExceptionInformation())) { }
}
// One round on the calling thread (a worker, or the main thread in inline mode): claim items until the batch is empty
// or some item parks. `self` = the calling thread's own fiber, where parked/finished items switch back to.
static void run_round_items(LPVOID self) {
    for (;;) {
        if (g_stopNew) break;                              // an item parked: let the main thread run its tail first
        LONG i = InterlockedIncrement(&g_nextItem) - 1;
        if (i >= g_batchN) break;
        PItem& it = g_batch[i];
        if (it.state != 0) continue;
        // v4: re-check right before starting: an earlier round's tail (Lua) may have stopped or disabled it
        if (*(int*)(it.pf + 0x40) != 0 /* Tasklet status: active */ || *(uint8_t*)(it.pf + 0x14E) == 0 /* enabled_ */) {
            it.state = 4; InterlockedIncrement64((volatile LONG64*)&g_par.skipped); continue;
        }
        it.pfb = get_fiber(&it);
        if (!it.pfb) { it.state = 5; continue; }           // main thread will run it serially
        it.state = 1; it.returnFiber = self; t_curItem = &it;
        SwitchToFiber(it.pfb->fiber);                      // back here when the item is done or parked
        t_curItem = nullptr;
        if (it.state == 3) { put_fiber(it.pfb, !it.failed); it.pfb = nullptr; }
    }
    hot_fold();                                            // this executor's statistics into the shared totals
}

// Resume a parked item's tail on the calling (main) thread until it finishes or parks again (T1 handler park).
static void resume_tail(PItem& it, LPVOID self) {
    PItem* save = t_curItem;
    it.state = 1; it.returnFiber = self; t_curItem = &it;
    SwitchToFiber(it.pfb->fiber);
    t_curItem = save;
    if (it.state == 3) { put_fiber(it.pfb, !it.failed); it.pfb = nullptr; }
}

// v5 early completion: Lua (or native code it triggered) is about to change pathfinder `pf`. If that pathfinder is
// parked in this flush, finish its step first - as if its whole step had run before this call (serial-equivalent).
extern "C" void mut_pre(uint64_t kind, uint64_t rcx, uint64_t rdx) {
    if (kind < MK_COUNT) InterlockedIncrement64(&g_par.mutCalls[kind]);
    if (!g_inTails || t_isWorker) return;
    uint64_t pf = rcx;
    if (kind == MK_DESTROY) pf = rdx ? *(uint64_t*)rdx : 0;   // destroy(lua_State*, shared_ptr<AStarPathFinder>)
    if (!pf) return;
    for (LONG i = 0; i < g_batchN; i++) {
        PItem& it = g_batch[i];
        if (it.pf != pf || it.state != 2) continue;
        int saveHP = t_parkHandlers;
        t_parkHandlers = 0;                                // run it all the way (incl. its own handler)
        // v7: ABANDON the parked step instead of finishing it here. Finishing it ran its solved / exhausted Lua callback
        // nested inside the Lua that is mutating it (another search's callback): the AI's execution frames do not expect
        // that (run 20261118_074912, 4 workers: 4 such completions, then 134 CHECK failures in execution_frame.cpp:2174
        // and a crash). Serially, this mutation comes BEFORE that step, so the step must not have happened: it is unwound
        // (a C++ exception from park(), destructors run, nothing was delivered to Lua), the mutation then applies
        // between steps, and the scheduler runs the pathfinder again later. Only for parks from C++ hooks (a Lua-guard
        // park sits in an assembly stub without unwind data: the old completion stays for that rare case).
        const bool abort = g_feat.astarParallel == 2 && it.parkReason != MIG_LUA && it.parkReason != MIG_NAVWAIT;
        if (abort) it.abortReq = 1;
        resume_tail(it, GetCurrentFiber());
        t_parkHandlers = saveHP;
        InterlockedIncrement64(abort ? &g_par.abortT[saveHP ? 1 : 0] : (saveHP ? &g_par.earlyT1 : &g_par.earlyT2));
        InterlockedIncrement64(&g_par.earlyKind[kind]);
        break;
    }
}

// ---- "CPU cores used" (user decision 2026-11-16, multithreading_design.md "CPU policy"; astar_parallel=2 only). The option is
//      the number of cores the game uses in total: its 2 threads (server + render) plus the A* workers, so 2 = 0 workers =
//      no parallel A* at all (the normal code path, not even batching), 4 = 2 workers, 6 = 4, 8 = 6. astar_cores=0 is Auto:
//      the largest option <= physical cores - 2 (room for the CEF UI process and the OS), capped at 6 - so 4-core CPUs get 2,
//      6-core 4, 8-core and up 6. Physical cores are counted among the logical processors the process may run on (group 0
//      affinity), so an affinity-limited benchmark sees a smaller CPU. -1 (default for now) = astar_workers decides (tests).
static bool g_coresRechecked;
static int physical_cores_allowed(uint64_t* maskOut) {
    DWORD_PTR procMask = 0, sysMask = 0;
    GetProcessAffinityMask(GetCurrentProcess(), &procMask, &sysMask);
    if (maskOut) *maskOut = procMask;
    DWORD len = 0;
    GetLogicalProcessorInformationEx(RelationProcessorCore, nullptr, &len);
    if (!len) return 0;
    std::vector<uint8_t> buf(len);
    if (!GetLogicalProcessorInformationEx(RelationProcessorCore, (PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX)buf.data(), &len)) return 0;
    int n = 0;
    for (DWORD off = 0; off < len;) {
        auto* p = (PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX)(buf.data() + off);
        if (p->Relationship == RelationProcessorCore)
            for (WORD g = 0; g < p->Processor.GroupCount; g++)
                if (p->Processor.GroupMask[g].Group == 0 && (p->Processor.GroupMask[g].Mask & procMask)) { n++; break; }
        off += p->Size;
        if (!p->Size) break;
    }
    return n;
}
static int cores_option(int setting, int phys) {          // -> 2, 4, 6 or 8
    if (setting == 0) { int o = phys - 2; o = o >= 8 ? 8 : o >= 6 ? 6 : o >= 4 ? 4 : 2; return o > 6 ? 6 : o; }   // Auto
    int o = setting < 2 ? 2 : setting > 8 ? 8 : setting;
    return o & ~1;                                         // 3 -> 2, 5 -> 4, 7 -> 6
}
static void resolve_astar_cores() {                        // init, right after load_features (every later decision sees it)
    if (g_feat.astarParallel != 2 || g_feat.astarCores < 0) return;
    uint64_t mask = 0; const int phys = physical_cores_allowed(&mask);
    const int opt = cores_option(g_feat.astarCores, phys);
    g_feat.astarWorkers = opt - 2; g_feat.astarMainHelps = false;
    logf("CPU cores used: setting %s -> %d (physical cores allowed %d, affinity 0x%llX) = %d A* worker thread(s)%s",
         g_feat.astarCores == 0 ? "Auto" : "explicit", opt, phys, (unsigned long long)mask, opt - 2,
         opt == 2 ? " -> parallel A* OFF (the normal code path)" : "");
    if (opt == 2) g_feat.astarParallel = 0;
}
static void recheck_astar_cores() {                        // first flush, Auto only: the affinity may have been set after init
    g_coresRechecked = true;
    if (g_feat.astarCores != 0) return;
    uint64_t mask = 0; const int phys = physical_cores_allowed(&mask);
    const int workers = cores_option(0, phys) - 2;
    if (workers >= g_workerCount) return;                  // never more threads than were started
    logf("CPU cores used (Auto, re-checked at the first flush): physical cores allowed %d (affinity 0x%llX) -> %d worker(s)%s",
         phys, (unsigned long long)mask, workers, workers == 0 ? ": parallel A* OFF after this flush" : "");
    if (workers == 0) { InterlockedExchange(&g_parCoresOff, 1); return; }   // this flush still runs with the started workers
    g_workerCount = workers;                               // the extra threads simply stay idle
    g_executors = g_workerCount + (g_mainHelps ? 1 : 0);
}

static DWORD WINAPI worker_proc(LPVOID p) {
    int idx = (int)(intptr_t)p;
    t_isWorker = 1;
    t_mag = &g_mags[idx < 8 ? idx : 7];
    LPVOID self = ConvertThreadToFiberEx(nullptr, FIBER_FLAG_FLOAT_SWITCH);
    if (!self) { logf("ERROR: worker %d ConvertThreadToFiberEx failed (%lu)", idx, GetLastError()); return 1; }
    LONG seen = 0;
    for (;;) {
        wait_until([&] { return g_roundGen != seen; }, g_workStart[idx], g_spinTicksWorker);
        seen = g_roundGen;
        LARGE_INTEGER b0; QueryPerformanceCounter(&b0);
        run_round_items(self);
        LARGE_INTEGER b1; QueryPerformanceCounter(&b1);
        InterlockedAdd64(&g_par.workerBusyTicks, b1.QuadPart - b0.QuadPart);
        if (InterlockedDecrement(&g_workersBusy) == 0) SetEvent(g_allDone);
    }
}

static void flush_hold_release();                         // v7 flush-scoped Subspace hold (defined with nav_ss_fix)
static volatile LONG64 g_flushHeldTotal;                    // subspaces held to a flush end (statistics)
// A* Work (0xB50020) saves the "current activity" int at Simulation(*0x262A2C8)+0x1438+0x50, sets 10, restores it after the
// step (lock xchg). Concurrent steps can interleave the save / restore and leave 10 behind: the main thread restores the
// value it saw before the round once the round's workers are done (and at the end of the flush).
static const uint32_t kRvaSimSingleton = 0x262A2C8;
static inline volatile LONG* sim_activity_marker() {
    const uint64_t sim = g_engBase ? *(volatile uint64_t*)(g_engBase + kRvaSimSingleton) : 0;
    return sim ? (volatile LONG*)(sim + 0x1438 + 0x50) : nullptr;
}
static void flush_batch() {
    if (g_inFlush) return;
    if (g_batchN == 0 && !g_hasCarry) { g_flushPending = 0; return; }
    g_inFlush = true;
    if (!g_coresRechecked) recheck_astar_cores();
    volatile LONG* marker = g_executors > 1 ? sim_activity_marker() : nullptr;
    const LONG markerSaved = marker ? *marker : 0;
    if (g_mainHelps && !t_mag) t_mag = &g_mags[8];
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    // (per-item status/enabled_ checks happen in the worker right before each item starts — v4)
    g_nextItem = 0;
    LPVOID mainFiber = IsThreadAFiber() ? GetCurrentFiber() : ConvertThreadToFiberEx(nullptr, FIBER_FLAG_FLOAT_SWITCH);
    int64_t parTicks = 0, tailTicks = 0;
    for (;;) {                                             // rounds: parallel part, then the (at most one per worker) parked tails
        LARGE_INTEGER r0; QueryPerformanceCounter(&r0);
        g_stopNew = 0;
        InterlockedIncrement(&g_tileEpoch);                // per-thread tile caches are valid for one round only
        g_parallelActive = 1;
        g_allocGate = 1;
        if (g_workerCount == 0) {                          // inline (diagnostic): same fibers/parks, no thread handoff
            t_isWorker = 1;
            run_round_items(mainFiber);
            t_isWorker = 0;
        } else {
            g_workersBusy = g_workerCount;
            InterlockedIncrement(&g_roundGen);             // full barrier: workers see g_workersBusy and the batch
            for (int w = 0; w < g_workerCount; w++) SetEvent(g_workStart[w]);
            if (g_mainHelps) { t_isWorker = 1; run_round_items(mainFiber); t_isWorker = 0; }
            wait_until([] { return g_workersBusy == 0; }, g_allDone, g_spinTicksMain);
        }
        g_parallelActive = 0;
        g_allocGate = g_allocObserve;
        if (marker) InterlockedExchange(marker, markerSaved);
        LARGE_INTEGER r1; QueryPerformanceCounter(&r1);
        g_par.rounds++;
        // ---- tails on the main thread, no worker running (v5 two-phase)
        g_inTails = true;
        // T1: finish every mid-step park (door-filter Lua inside the walk = the nav-lock owner; nav_wait) up to its
        //     handler. Only door-filter Lua runs here, so no parked search sees side effects while mid-search.
        t_parkHandlers = 1;
        PItem* owner = g_navOwner;
        if (owner && owner->state == 2 && owner->parkReason == MIG_LUA) resume_tail(*owner, mainFiber);   // first: it is inside the walk
        for (LONG i = 0; i < g_batchN; i++) {
            PItem& it = g_batch[i];
            if (it.state == 2 && mig_mid_step(it.parkReason)) resume_tail(it, mainFiber);
        }
        t_parkHandlers = 0;
        if (g_navOwner) {                                  // must not happen: every search left the walk in T1
            g_par.navLeftover++;
            if (g_par.navLeftover <= 5) logf("ERROR: nav lock still owned after T1 (pf %p, state %ld)", (void*)g_navOwner->pf, g_navOwner->state);
            g_navOwner = nullptr; g_navDepth = 0;
        }
        // T2: handlers (solved/exhausted) in batch order; mutators on still-parked items complete those first (mut_pre)
        for (LONG i = 0; i < g_batchN; i++) {
            PItem& it = g_batch[i];
            if (it.state == 2) resume_tail(it, mainFiber);
            else if (it.state == 5) {
                g_par.serial++; it.state = 3;
                g_jobOrig[JB_ASTAR](it.pf, it.b, it.c, it.d);
            }
        }
        g_inTails = false;
        LARGE_INTEGER r2; QueryPerformanceCounter(&r2);
        parTicks += r1.QuadPart - r0.QuadPart; tailTicks += r2.QuadPart - r1.QuadPart;
        if (g_nextItem >= g_batchN) break;                 // every item has been claimed and finished
    }
    for (LONG i = 0; i < g_batchN; i++) if (g_batch[i].failed) g_par.failed++;
    if (g_executors > 1) mag_drain_all();                  // v7: allocator magazines back into the pools (workers idle)
    flush_hold_release();                                  // v7: subspaces a rebuild dropped during this flush
    if (marker) InterlockedExchange(marker, markerSaved);
    LARGE_INTEGER q1; q1.QuadPart = q0.QuadPart + parTicks;
    LARGE_INTEGER q2; QueryPerformanceCounter(&q2);
    for (LONG i = 0; i < g_batchN; i++) release_strong(g_batch[i].rep);
    g_par.batches++; g_par.items += g_batchN; if ((uint64_t)g_batchN > g_par.maxBatch) g_par.maxBatch = g_batchN;
    g_par.flushTicks += q2.QuadPart - q0.QuadPart; g_par.parTicks += parTicks; g_par.tailTicks += tailTicks; (void)q1;
    {   // v7: flush wall time per slice (EMA) for the deadline-aware batching
        const double per = (double)(q2.QuadPart - q0.QuadPart) / (g_batchSlices > 0 ? g_batchSlices : 1);
        g_flushTicksPerSlice = g_flushTicksPerSlice > 0.0 ? 0.9 * g_flushTicksPerSlice + 0.1 * per : per;
    }
    g_batchN = 0;
    if (g_hasCarry) { g_batch[0] = g_carry; g_batchN = 1; g_hasCarry = false; }
    g_batchSlices = g_batchN;
    g_flushPending = (g_batchN >= kMaxBatch) ? 1 : 0;
    g_inFlush = false;
}

// migration points: on a worker, park; then (on the main thread) run the original
template <int R>
static uint64_t hk_migrate(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (t_isWorker || (t_parkHandlers && t_curItem)) park(R);   // T1: handlers wait for T2 on the main thread too
    return g_migOrig[R](a, b, c, d);
}
// nav-grid writers on the search path, serialized while >1 executor runs:
//   FUN_18067a810 tile tracker walk (non-atomic counter at tile+0x118), FUN_180652b00 (allocates, grid+0x1A0 -= 1).
// One recursive lock (the walk calls FUN_180652b00), owned by the ITEM (v5): door-filter Lua parks inside the walk,
// and that item's tail finishes the walk later on the main thread. A worker that finds the owner parked parks too
// (nav_wait); T1 resumes the owner first, so the walk never interleaves.
struct NavLockGuard {
    bool on = false; PItem* me = nullptr;
    NavLockGuard() {
        if (!g_parallelActive || g_executors <= 1 || !t_isWorker || !t_curItem) return;   // main tails: no concurrency
        me = t_curItem;
        LONG64 spins = 0;
        for (;;) {
            PItem* o = g_navOwner;
            if (o == me) { g_navDepth++; on = true; break; }
            if (!o) {
                if (InterlockedCompareExchangePointer((PVOID volatile*)&g_navOwner, me, nullptr) == nullptr) { g_navDepth = 1; on = true; break; }
                continue;
            }
            if (o->state == 2) { park(MIG_NAVWAIT); break; }   // resumed on main in T1 after the owner left the walk
            YieldProcessor(); spins++;
        }
        if (spins) InterlockedAdd64(&g_par.navSpins, spins);
    }
    ~NavLockGuard() {
        if (on && g_navOwner == me && --g_navDepth == 0) InterlockedExchangePointer((PVOID volatile*)&g_navOwner, nullptr);
    }
};
static uint64_t hk_tile_iter(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    NavLockGuard g;
    return g_tileIterOrig(a, b, c, d);
}
// GridTile (get-or-create, 0x652B00) and FindTile (0x6531B0): (grid, const int pos[3]) -> tile*. While >1 executor
// runs, a per-thread cache answers repeats without the lock; misses take the item-owned nav lock.
static inline bool tile_concurrent() { return g_parallelActive && g_executors > 1 && t_isWorker && t_curItem; }
static inline uint64_t tile_tls_get(uint64_t grid, const int* p) {
    const TileTls& c = t_tile;
    if (c.epoch == g_tileEpoch && c.grid == grid && c.x == p[0] && c.y == p[1] && c.z == p[2]) return c.tile;
    return 0;
}
static inline void tile_tls_put(uint64_t grid, const int* p, uint64_t tile) {
    TileTls& c = t_tile; c.grid = grid; c.x = p[0]; c.y = p[1]; c.z = p[2]; c.tile = tile; c.epoch = g_tileEpoch;
}
// ---- v6 shared, lock-free-read tables. Single writer = whoever holds the nav lock; readers use a per-slot seqlock.
static inline uint32_t mix64(uint64_t h) { h ^= h >> 31; h *= 0xBF58476D1CE4E5B9ull; h ^= h >> 29; h *= 0x94D049BB133111EBull; h ^= h >> 32; return (uint32_t)h; }
// (grid, x, y, z) -> tile*, valid for one job phase (tiles are created under the lock and only evicted in the tick)
struct TileSlot { volatile LONG ver; volatile LONG epoch; uint64_t grid; int x, y, z; uint64_t tile; };
static const uint32_t kTileSlots = 1u << 15;
static TileSlot g_tileTab[kTileSlots];
static inline uint32_t tile_slot(uint64_t grid, const int* p) {
    return mix64(grid ^ ((uint64_t)(uint32_t)p[0] * 0x9E3779B97F4A7C15ull) ^ ((uint64_t)(uint32_t)p[1] * 0xC2B2AE3D27D4EB4Full)
                 ^ ((uint64_t)(uint32_t)p[2] * 0x165667B19E3779F9ull)) & (kTileSlots - 1);
}
static uint64_t tab_get(uint64_t grid, const int* p) {
    LONG ep = g_lookupEpoch; uint32_t s = tile_slot(grid, p);
    for (uint32_t k = 0; k < 4; k++) {
        TileSlot& e = g_tileTab[(s + k) & (kTileSlots - 1)];
        LONG v1 = e.ver; _ReadWriteBarrier();
        if ((v1 & 1) || e.epoch != ep) continue;
        uint64_t g = e.grid, t = e.tile; int x = e.x, y = e.y, z = e.z;
        _ReadWriteBarrier();
        if (e.ver != v1) continue;
        if (g == grid && x == p[0] && y == p[1] && z == p[2]) return t;
    }
    return 0;
}
static void tab_put(uint64_t grid, const int* p, uint64_t tile) {   // caller holds the nav lock
    LONG ep = g_lookupEpoch; uint32_t s = tile_slot(grid, p);
    TileSlot* v = &g_tileTab[s];
    for (uint32_t k = 0; k < 4; k++) { TileSlot& e = g_tileTab[(s + k) & (kTileSlots - 1)]; if (e.epoch != ep) { v = &e; break; } }
    InterlockedIncrement(&v->ver);                         // odd: readers skip
    v->grid = grid; v->x = p[0]; v->y = p[1]; v->z = p[2]; v->tile = tile; v->epoch = ep;
    InterlockedIncrement(&v->ver);                         // even: published
}
// tile* -> "touched + refreshed in this round" (round epoch g_tileEpoch: no Lua runs during a round, so nothing can
// make a refreshed tile stale again before the round ends)
struct VerSlot { volatile LONG ver; volatile LONG epoch; uint64_t tile; };
static VerSlot g_verTab[kTileSlots];
static bool ver_has(uint64_t tile) {
    LONG ep = g_tileEpoch; uint32_t s = mix64(tile) & (kTileSlots - 1);
    for (uint32_t k = 0; k < 4; k++) {
        VerSlot& e = g_verTab[(s + k) & (kTileSlots - 1)];
        LONG v1 = e.ver; _ReadWriteBarrier();
        if ((v1 & 1) || e.epoch != ep) continue;
        uint64_t t = e.tile; _ReadWriteBarrier();
        if (e.ver == v1 && t == tile) return true;
    }
    return false;
}
static void ver_put(uint64_t tile) {                       // caller holds the nav lock
    LONG ep = g_tileEpoch; uint32_t s = mix64(tile) & (kTileSlots - 1);
    VerSlot* v = &g_verTab[s];
    for (uint32_t k = 0; k < 4; k++) { VerSlot& e = g_verTab[(s + k) & (kTileSlots - 1)]; if (e.epoch != ep) { v = &e; break; } }
    InterlockedIncrement(&v->ver); v->tile = tile; v->epoch = ep; InterlockedIncrement(&v->ver);
}

template <gen4_t* ORIG>
static uint64_t tile_access(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    bool conc = tile_concurrent();
    if (conc && b) {
        const int* p = (const int*)b;
        uint64_t t = tile_tls_get(a, p); if (t) { InterlockedIncrement64(&g_par.tileTlsHits); return t; }
        t = tab_get(a, p);               if (t) { tile_tls_put(a, p, t); InterlockedIncrement64(&g_par.tileTabHits); return t; }
    }
    NavLockGuard g;
    if (g.on) InterlockedIncrement64(&g_par.tileLocked);
    uint64_t r = (*ORIG)(a, b, c, d);
    if (g.on && r && b) { tile_tls_put(a, (const int*)b, r); tab_put(a, (const int*)b, r); }   // only while holding the lock
    return r;
}
// Touch / EnsureCurrent: the first worker touching a tile in a round refreshes it under the lock (Touch + Ensure with
// flag 0 = never free neighbour data during a round) and marks it; later touches this round are skipped (read-only).
// Nested calls made by that refresh run the originals directly (we already hold the lock).
template <int KIND>
static uint64_t tile_guarded(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    gen4_t orig = KIND == 0 ? g_tileTouchOrig : g_tileEnsureOrig;
    if (!a || !tile_concurrent() || t_curItem->inEnsure) return orig(a, b, c, d);
    if (ver_has(a)) { InterlockedIncrement64(&g_par.tileVerifiedHits); return 0; }
    NavLockGuard g;
    if (!g.on) return orig(a, b, c, d);                    // nav_wait: resumed on the main thread, nothing runs concurrently
    if (!ver_has(a)) {
        PItem* it = t_curItem;
        it->inEnsure++;
        g_tileTouchOrig(a, 0, 0, 0);
        g_tileEnsureOrig(a, 0, 0, 0);
        it->inEnsure--;
        ver_put(a);
        InterlockedIncrement64(&g_par.tileFirstTouch);
    }
    return 0;
}
static uint64_t hk_tile_touch(uint64_t a, uint64_t b, uint64_t c, uint64_t d)  { return tile_guarded<0>(a, b, c, d); }
static uint64_t hk_tile_ensure(uint64_t a, uint64_t b, uint64_t c, uint64_t d) { return tile_guarded<1>(a, b, c, d); }
static uint64_t hk_tile_create(uint64_t a, uint64_t b, uint64_t c, uint64_t d) { return tile_access<&g_tileCreateOrig>(a, b, c, d); }
static uint64_t hk_tile_lookup(uint64_t a, uint64_t b, uint64_t c, uint64_t d) { return tile_access<&g_tileLookupOrig>(a, b, c, d); }
// ---- v7 (astar_parallel=2) tripwires: the engine nav functions that write shared state (FindTile / GetOrCreateTile: the
//      grid's one-entry cache + creation; Touch: TileData allocation; EnsureCurrent: rebuilds; the tracker walk: its counter)
//      are hooked behind the round gate. On a worker they are reached only if a search takes a path the read-only accessors
//      do not cover: the fiber then parks and the call runs on the main thread (exact, counted per site). No locks.
enum TripSite { TR_FIND, TR_CREATE, TR_TOUCH, TR_ENSURE, TR_ITER, TR_COUNT };
static const char* const kTripNames[TR_COUNT] = { "FindTile", "GetOrCreateTile", "Touch", "EnsureCurrent", "tracker walk" };
static gen4_t g_tripOrig[TR_COUNT];
static volatile LONG64 g_tripHits[TR_COUNT];
// where tripwire hits come from: the engine frames of the call stack (RVAs, innermost first), up to 32 distinct signatures
struct TripSig { int site; uint32_t f[6]; uint64_t n; };
static TripSig g_tripSigs[32]; static int g_tripSigN; static SRWLOCK g_tripSigLock = SRWLOCK_INIT;
static void trip_record(int site) {
    void* fr[12]; const USHORT c = RtlCaptureStackBackTrace(1, 12, fr, nullptr);
    uint32_t f[6] = {}; int m = 0;
    for (USHORT i = 0; i < c && m < 6; i++) {
        const uint64_t a = (uint64_t)fr[i];
        if (a >= g_engBase && a < g_engBase + kEngineSizeOfImage) f[m++] = (uint32_t)(a - g_engBase);
    }
    AcquireSRWLockExclusive(&g_tripSigLock);
    int i = 0;
    while (i < g_tripSigN && !(g_tripSigs[i].site == site && !memcmp(g_tripSigs[i].f, f, sizeof(f)))) i++;
    if (i < g_tripSigN) g_tripSigs[i].n++;
    else if (g_tripSigN < 32) { TripSig& s = g_tripSigs[g_tripSigN++]; s.site = site; memcpy(s.f, f, sizeof(f)); s.n = 1; }
    ReleaseSRWLockExclusive(&g_tripSigLock);
}
template <int K>
static uint64_t hk_trip(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (t_isWorker && t_curItem) { InterlockedIncrement64(&g_tripHits[K]); trip_record(K); park(MIG_TRIP); }
    return g_tripOrig[K](a, b, c, d);
}
// safe flush point: before the scheduler picks the next entity
// ---- door filter caches: drop INVALIDATE_ON_MOVE (location-independent filter; see kSiteFrcSetFn)
static gen4_t g_frcSetFnOrig;
static volatile LONG g_frcSeen, g_frcDoorPatched, g_frcDoorSkipped;
static bool frc_read_seh(uint64_t frc, char* desc, size_t cap, uint32_t* flags) {   // no C++ objects: SEH-safe
    __try {
        const EngString* s = (const EngString*)(frc + 0x90);
        size_t n = s->size < cap - 1 ? s->size : cap - 1;
        memcpy(desc, es_data(s), n); desc[n] = 0;
        *flags = *(uint32_t*)(frc + 0x10);
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
// ---- shared static JSON nodes: pin + never release (see kJsonStaticRvas)
static uint64_t* g_jsonSlots[8];
static gen4_t g_jsonReleaseOrig;
static volatile LONG64 g_jsonRepins, g_jsonReleasesSkipped;
static volatile LONG g_jsonPinLogs;
static void json_fix_init() { for (int i = 0; i < 8; i++) g_jsonSlots[i] = (uint64_t*)(g_engBase + kJsonStaticRvas[i]); }
static void json_pin_statics() {                           // server thread, every frame; slots fill lazily on first use
    const int64_t kPin = 1LL << 40;
    for (int i = 0; i < 8; i++) {
        uint64_t p = g_jsonSlots[i] ? *g_jsonSlots[i] : 0;
        if (!p) continue;
        volatile int64_t* rc = (volatile int64_t*)(p + 0x60);
        int64_t v = *rc;
        if (v >= kPin / 2) continue;
        *rc = kPin;
        InterlockedIncrement64(&g_jsonRepins);
        // the first pin per node is expected (small normal count); later ones mean a racing thread overwrote the pin
        if (InterlockedIncrement(&g_jsonPinLogs) <= 40)
            logf("json_fix: pinned static JSON node #%d (slot RVA 0x%X, node %p) refcount %lld -> 2^40%s", i, kJsonStaticRvas[i],
                 (void*)p, (long long)v, v <= 0 ? "  !! was <= 0 (already released?)" : "");
    }
}
static thread_local unsigned t_jsonReleaseCalls;
static uint64_t hk_json_release(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if ((++t_jsonReleaseCalls & 63) == 0) json_pin_statics();   // also pins during loading (server loop not ticking)
    if (a) {
        uint64_t in = *(uint64_t*)a;
        if (in) for (int i = 0; i < 8; i++) if (g_jsonSlots[i] && *g_jsonSlots[i] == in) { InterlockedIncrement64(&g_jsonReleasesSkipped); return 0; }
    }
    return g_jsonReleaseOrig(a, b, c, d);
}

static uint64_t hk_frc_set_fn(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    uint64_t r = g_frcSetFnOrig(a, b, c, d);
    char desc[160]; uint32_t flags = 0;
    if (!a || !frc_read_seh(a, desc, sizeof(desc), &flags)) return r;
    bool door = strstr(desc, "door movement_guard_shape frc") != nullptr;
    LONG n = InterlockedIncrement(&g_frcSeen);
    if (n <= 60 || door) logf("FRC set_filter_fn #%ld '%s' flags=0x%X%s", n, desc, flags, door ? " [door]" : "");
    if (door) {
        if (flags == 3) {                                   // exactly move|player_id: clear the move bit only
            bool on = !(g_feat.abSeconds && g_feat.abDoor) || g_abMode;   // A/B "off" period: keep vanilla flags for now
            *(uint32_t*)(a + 0x10) = on ? 2 : 3;
            LONG k = InterlockedIncrement(&g_doorFrcN) - 1;
            if (k < 32) g_doorFrcs[k] = a;
            InterlockedIncrement(&g_frcDoorPatched);
            logf("  door FRC: INVALIDATE_ON_MOVE removed (flags 3 -> 2)%s", on ? "" : " [A/B off period: applied at next switch]");
        } else {
            InterlockedIncrement(&g_frcDoorSkipped);
            logf("  door FRC: unexpected flags 0x%X - left unchanged", flags);
        }
    }
    return r;
}
static uint64_t hk_runone(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (g_flushPending && !g_inFlush && GetCurrentThreadId() == g_serverTid) flush_batch();
    return g_runOneOrig(a, b, c, d);
}
// ---- A* probe (no behaviour change): where do searches reach Lua? ----
static thread_local int t_probeDepth, t_inHandler, t_inNav, t_probeCaptured;
static thread_local uint64_t t_probeMidCalls, t_probeHandlerCalls, t_probeNavLua;
struct ProbeStats {
    uint64_t work[2] = {}, workMid[2] = {}, workHandlerOnly[2] = {};
    int64_t ticks[2] = {}, ticksMid[2] = {}, ticksHandlerOnly[2] = {};
    uint64_t luaMid = 0, luaHandler = 0, luaInNav = 0;
};
static ProbeStats g_probe;
static std::unordered_map<std::string, uint64_t> g_probeStacks;   // engine-RVA signature of mid-step Lua calls
static void probe_begin() {
    if (t_probeDepth++ == 0) { t_probeMidCalls = t_probeHandlerCalls = t_probeNavLua = 0; t_probeCaptured = 0; }
}
static void probe_end(int64_t ticks, bool nested) {
    if (--t_probeDepth != 0) return;
    int k = nested ? 1 : 0;
    AcquireSRWLockExclusive(&g_statLock);
    g_probe.work[k]++; g_probe.ticks[k] += ticks;
    if (t_probeMidCalls) { g_probe.workMid[k]++; g_probe.ticksMid[k] += ticks; }
    else if (t_probeHandlerCalls) { g_probe.workHandlerOnly[k]++; g_probe.ticksHandlerOnly[k] += ticks; }
    g_probe.luaMid += t_probeMidCalls; g_probe.luaHandler += t_probeHandlerCalls; g_probe.luaInNav += t_probeNavLua;
    ReleaseSRWLockExclusive(&g_statLock);
}
static void probe_record_mid() {
    t_probeMidCalls++;
    if (t_inNav) t_probeNavLua++;
    if (t_probeCaptured >= 5) return;                      // first few per slice are enough to find the paths
    t_probeCaptured++;
    void* frames[40];
    USHORT n = RtlCaptureStackBackTrace(1, 40, frames, nullptr);
    std::string key; int used = 0;
    uintptr_t lo = g_engBase, hi = g_engBase + kEngineSizeOfImage;
    for (USHORT i = 0; i < n && used < 8; i++) {
        uintptr_t f = (uintptr_t)frames[i];
        if (f < lo || f >= hi) continue;                   // keep engine frames only (skip our stub, ntdll, lua dll)
        char buf[24]; _snprintf_s(buf, sizeof(buf), _TRUNCATE, "%s%llX", used ? "<" : (t_inNav ? "NAV|" : ""), (unsigned long long)(f - lo));
        key += buf; used++;
    }
    AcquireSRWLockExclusive(&g_statLock); g_probeStacks[key]++; ReleaseSRWLockExclusive(&g_statLock);
}
template <int R>
static uint64_t hk_probe_handler(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    t_inHandler++;
    struct G { ~G() { t_inHandler--; } } g;
    return g_migOrig[R](a, b, c, d);
}
static uint64_t hk_probe_nav_iter(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    t_inNav++; struct G { ~G() { t_inNav--; } } g; return g_tileIterOrig(a, b, c, d);
}
static uint64_t hk_probe_nav_create(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    t_inNav++; struct G { ~G() { t_inNav--; } } g; return g_tileCreateOrig(a, b, c, d);
}

// Lua safety net: every lua-5.1.5.dll import of stonehearthd goes through a stub that calls this first
extern "C" void lua_guard() {
    if (t_isWorker) { park(MIG_LUA); return; }
    if (t_probeDepth) { if (t_inHandler) t_probeHandlerCalls++; else probe_record_mid(); }
}

// Every stub starts with a gate: `if (*gate == 0) jmp original` - one compare outside parallel rounds (the stubs used
// to save/restore 8 registers and call lua_guard on EVERY engine->Lua call, all the time: a constant Lua tax).
static int install_lua_guard_stubs(HMODULE eng, volatile LONG* gate) {
    auto base = (uint8_t*)eng;
    auto nt = (IMAGE_NT_HEADERS64*)(base + ((IMAGE_DOS_HEADER*)base)->e_lfanew);
    auto& dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    // W^X (codemem.h): every stub is written first into a block that is only writable, the block is sealed (execute +
    // read), and only then do the engine's import slots point at the stubs
    static const size_t kBlock = 64 * 1024;
    uint8_t* mem = cm::page_any(kBlock);
    if (!mem) return 0;
    size_t used = 0;
    struct Swap { IMAGE_THUNK_DATA64* iat; uint8_t* stub; };
    std::vector<Swap> swaps;
    static const uint8_t kPre[] = {
        0x51, 0x52, 0x41, 0x50, 0x41, 0x51,                         // push rcx, rdx, r8, r9
        0x48, 0x83, 0xEC, 0x68,                                     // sub rsp, 0x68
        0xF3, 0x0F, 0x7F, 0x44, 0x24, 0x20, 0xF3, 0x0F, 0x7F, 0x4C, 0x24, 0x30,   // movdqu [rsp+20],xmm0 / [rsp+30],xmm1
        0xF3, 0x0F, 0x7F, 0x54, 0x24, 0x40, 0xF3, 0x0F, 0x7F, 0x5C, 0x24, 0x50,   // movdqu [rsp+40],xmm2 / [rsp+50],xmm3
        0x48, 0xB8 };                                               // mov rax, imm64 (lua_guard)
    static const uint8_t kMid[] = {
        0xFF, 0xD0,                                                 // call rax
        0xF3, 0x0F, 0x6F, 0x44, 0x24, 0x20, 0xF3, 0x0F, 0x6F, 0x4C, 0x24, 0x30,   // movdqu xmm0..xmm1
        0xF3, 0x0F, 0x6F, 0x54, 0x24, 0x40, 0xF3, 0x0F, 0x6F, 0x5C, 0x24, 0x50,   // movdqu xmm2..xmm3
        0x48, 0x83, 0xC4, 0x68,                                     // add rsp, 0x68
        0x41, 0x59, 0x41, 0x58, 0x5A, 0x59,                         // pop r9, r8, rdx, rcx
        0xFF, 0x25, 0x00, 0x00, 0x00, 0x00 };                       // jmp [rip+0] -> original
    static const size_t kStub = (10 + 3 + 6 + sizeof(kPre) + 8 + sizeof(kMid) + 8 + 15) & ~(size_t)15;   // one stub, aligned
    for (auto imp = (IMAGE_IMPORT_DESCRIPTOR*)(base + dir.VirtualAddress); imp->Name; imp++) {
        if (_stricmp((char*)(base + imp->Name), "lua-5.1.5.dll") != 0) continue;
        auto iat = (IMAGE_THUNK_DATA64*)(base + imp->FirstThunk);
        for (; iat->u1.Function; iat++) {
            if (used + kStub > kBlock) break;              // (the engine's ~126 Lua imports need ~15 KB)
            uint8_t* s = mem + used;
            size_t k = 0;
            s[k++] = 0x48; s[k++] = 0xB8; *(uint64_t*)(s + k) = (uint64_t)gate; k += 8;   // mov rax, gate
            s[k++] = 0x83; s[k++] = 0x38; s[k++] = 0x00;                                  // cmp dword ptr [rax], 0
            s[k++] = 0x0F; s[k++] = 0x84;                                                 // je -> final jmp [rip] (original)
            *(int32_t*)(s + k) = (int32_t)(sizeof(kPre) + 8 + sizeof(kMid) - 6); k += 4;
            memcpy(s + k, kPre, sizeof(kPre)); k += sizeof(kPre);
            *(uint64_t*)(s + k) = (uint64_t)&lua_guard; k += 8;
            memcpy(s + k, kMid, sizeof(kMid)); k += sizeof(kMid);
            *(uint64_t*)(s + k) = iat->u1.Function; k += 8;     // current target (may already be one of our IAT hooks)
            used += (k + 15) & ~(size_t)15;
            swaps.push_back(Swap{ iat, s });
        }
    }
    if (!cm::seal(mem, kBlock)) return 0;                  // nothing switched: the engine calls Lua as before
    int n = 0;
    for (const Swap& w : swaps) {
        DWORD old; if (!VirtualProtect(&w.iat->u1.Function, 8, PAGE_READWRITE, &old)) continue;
        InterlockedExchangePointer((PVOID*)&w.iat->u1.Function, w.stub);
        VirtualProtect(&w.iat->u1.Function, 8, old, &old);
        n++;
    }
    return n;
}

static void flush_second(TlsState& t, int64_t now) {
    if (g_timeline && t.secStart) {
        double wall = ticks_to_ms(now - t.secStart);
        AcquireSRWLockExclusive(&g_logLock);
        fprintf(g_timeline, "%.1f\t%.0f\t%u\t%u\t%u", ms_since_start() / 1000.0, wall, t.secIters, t.secTicks, t.secStarved);
        for (int i = 1; i < PH_COUNT; i++) fprintf(g_timeline, "\t%.1f", ticks_to_ms(t.secAcc[i]));
        int ab = (t.secAbOn && !t.secAbOff) ? 1 : (t.secAbOff && !t.secAbOn) ? 0 : -1;   // -1: switched mid-second / no A/B
        fprintf(g_timeline, "\t%.1f\t%d\t%.1f\n", ticks_to_ms(t.secGap), ab, ticks_to_ms(t.secGc));
        fflush(g_timeline);
        if (g_jobsTimeline) {
            fprintf(g_jobsTimeline, "%.1f\t%u\t%.1f", ms_since_start() / 1000.0, t.secTicks, ticks_to_ms(t.secAcc[PH_JOBS]));
            for (int j = 0; j < JB_COUNT; j++) fprintf(g_jobsTimeline, "\t%.1f", ticks_to_ms(t.secJobs[j]));
            fputc('\n', g_jobsTimeline); fflush(g_jobsTimeline);
        }
        ReleaseSRWLockExclusive(&g_logLock);
    }
    t.secStart = now; memset(t.secAcc, 0, sizeof(t.secAcc)); t.secIters = t.secTicks = t.secStarved = 0; t.secGap = 0; t.secGc = 0;
    t.secAbOn = t.secAbOff = 0;
    memset(t.secJobs, 0, sizeof(t.secJobs));
}

// ----------------------------------------------------------------------------------------------------------------
// dm trace leak (2026-11-16, measured live with ReadProcessMemory + native heap profiler).
// Every dm trace is allocated with make_shared (ONE block = control block + trace object). Buffered tracers
// (radiant::dm::TracerBuffered, one per trace category of a store) keep, per traced object, a TraceBufferedList of
// weak_ptrs to the traces created on that object. Those lists are only cleaned for objects that CHANGE and get
// flushed; on objects that rarely change, every trace that is created and destroyed again (ItemFinder,
// Entity::trace_player_id from Lua, ...) leaves an expired weak_ptr behind, and a weak_ptr keeps the whole
// make_shared block allocated. Live in a 105-hearthling colony: server store tracers categories 1 and 5 held
// 270k entries of which 99.5 % expired, +35k per minute, single objects with 44k entries.
// Fix (trace_registry=2): on the server thread at frame start (outside any flush / trace fire) remove expired
// weak_ptrs from the server store's buffered lists and drop their weak reference (frees the block when it was the
// last one) - exactly what the engine's own flush does when it skips a dead trace. trace_registry=1: census only.
// Layouts (from FUN_180407d30 / FUN_1804086c0 / FUN_18039fb30 / FUN_1804fed90 / FUN_18042e080):
//   stores[id] = *(engine + 0x2627380 + id*8)
//   store+0x1280 = unordered_map<u32 category, shared_ptr<Tracer>> (list head ptr, size @+0x1288; node {next, prev,
//                  u32 key @0x10, Tracer* @0x18, ctrl @0x20})
//   TracerBuffered+0xd0/+0xd8 = sparse table groups begin/end of map<ObjectId, shared_ptr<TraceBufferedList>>
//                  (group {values*, u32 bitmap, ...} stride 0x18; value {key, list*, ctrl*} stride 0x18)
//   TraceBufferedList = {u8 which, vector<weak_ptr> @+8, vector<weak_ptr> @+0x20}; vector {begin, end, cap};
//   weak_ptr {T*, ctrl*}; ctrl {vtbl, i32 uses @8, i32 weaks @0xC}; vtbl[1] = _Delete_this
//   store+0x11c8 = per-object registry sparse_hash_map (groups @+0x30/+0x38): pruned by the engine on fire (census only)
// ----------------------------------------------------------------------------------------------------------------
static const uint32_t kRvaStoreTable = 0x2627380;
#include "trace_prune_core.h"   // trp::compact_weak_vec: the expired weak_ptr removal (hook\test\tr_vec_test.cpp)
typedef trp::Stats TrStats;
static void tr_vec(uint64_t* vec, bool prune, TrStats* c, uint64_t* len) { trp::compact_weak_vec(vec, prune, c, len); }   // caller holds SEH
static bool tr_sparse_groups_ok(uint8_t* g, uint8_t* ge) { return g && ge > g && (uint64_t)(ge - g) % 0x18 == 0 && (uint64_t)(ge - g) < 0x10000000; }
static bool tr_tracer_seh(uint64_t tracer, bool prune, TrStats* c) {   // TracerBuffered per-object lists
    __try {
        uint8_t* g = *(uint8_t**)(tracer + 0xd0); uint8_t* ge = *(uint8_t**)(tracer + 0xd8);
        if (!tr_sparse_groups_ok(g, ge)) return false;
        for (; g < ge; g += 0x18) {
            uint8_t* vals = *(uint8_t**)g; int cnt = (int)__popcnt(*(uint32_t*)(g + 8));
            if (!vals || !cnt) continue;
            for (int i = 0; i < cnt; i++) {
                uint8_t* list = *(uint8_t**)(vals + i * 0x18 + 8);
                if (!list) continue;
                c->objects++; uint64_t len = 0;
                tr_vec((uint64_t*)(list + 8), prune, c, &len);
                tr_vec((uint64_t*)(list + 0x20), prune, c, &len);
                if (len > c->maxLen) c->maxLen = len;
            }
        }
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static bool tr_registry_seh(uint64_t store, bool prune, TrStats* c) {   // store+0x11c8 per-object registry
    __try {
        uint8_t* g = *(uint8_t**)(store + 0x11c8 + 0x30); uint8_t* ge = *(uint8_t**)(store + 0x11c8 + 0x38);
        if (!tr_sparse_groups_ok(g, ge)) return false;
        for (; g < ge; g += 0x18) {
            uint8_t* vals = *(uint8_t**)g; int cnt = (int)__popcnt(*(uint32_t*)(g + 8));
            if (!vals || !cnt) continue;
            for (int i = 0; i < cnt; i++) {
                uint64_t* vec = *(uint64_t**)(vals + i * 0x18 + 8);
                if (!vec) continue;
                c->objects++; uint64_t len = 0;
                tr_vec(vec, prune, c, &len);                 // same swap-free removal the engine's fire loop does
                if (len > c->maxLen) c->maxLen = len;
            }
        }
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static int tr_store_tracers_seh(uint64_t store, uint64_t* tracers, uint32_t* cats, int max) {
    __try {
        uint64_t head = *(uint64_t*)(store + 0x1280), size = *(uint64_t*)(store + 0x1288);
        if (!head || size > 64) return -1;
        int n = 0; uint64_t node = *(uint64_t*)head;
        for (int guard = 0; node && node != head && guard < 64 && n < max; guard++) {
            cats[n] = *(uint32_t*)(node + 0x10); tracers[n] = *(uint64_t*)(node + 0x18); n++;
            node = *(uint64_t*)node;
        }
        return n;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
}
static uint64_t tr_store(int id) {
    if (!g_engBase) return 0;
    uint64_t s = 0;
    __try { s = *(uint64_t*)(g_engBase + kRvaStoreTable + (uint64_t)id * 8); } __except (EXCEPTION_EXECUTE_HANDLER) { s = 0; }
    return s;
}
static bool tr_is_buffered_tracer(uint64_t tracer) {
    char nm[160] = "";
    uint64_t vt = 0;
    __try { vt = *(uint64_t*)tracer; } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
    if (vt < g_engBase || vt > g_engBase + 0x4000000) return false;
    return rtti_name_seh((uintptr_t)vt, g_engBase, nm, sizeof(nm)) && strstr(nm, "TracerBuffered@dm@radiant") != nullptr;
}
static int tr_find_server_store() {                    // the store the server Simulation object points to
    if (!g_simPtr) return -1;
    uint64_t st[8] = {};
    for (int id = 1; id < 8; id++) st[id] = tr_store(id);
    __try {
        for (uint64_t off = 0; off < 0x4000; off += 8) {
            uint64_t v = *(uint64_t*)(g_simPtr + off);
            for (int id = 1; id < 8; id++) if (st[id] && v == st[id]) { logf("trace fix: server Simulation+0x%llX -> store[%d] %p", (unsigned long long)off, id, (void*)v); return id; }
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) { }
    return -1;
}
static FILE* g_trFile; static int64_t g_trLastPruneMs, g_trLastCensusMs; static int g_trServerStore = -2;
static volatile LONG64 g_trPrunedTotal, g_trFreedTotal;
static void tr_log(double t, int id, uint32_t cat, uint64_t tracer, const char* what, bool ok, bool prune, const TrStats& c, double ms) {
    if (!g_trFile) return;
    fprintf(g_trFile, "%.1f\t%d\t%u\t%p\t%s\t%d\t%d\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%.2f\n", t, id, cat, (void*)tracer, what, ok ? 1 : 0, prune ? 1 : 0,
            (unsigned long long)c.objects, (unsigned long long)c.entries, (unsigned long long)c.expired, (unsigned long long)c.pruned,
            (unsigned long long)c.freed, (unsigned long long)c.maxLen, ms);
}
// One store: every buffered tracer's per-object lists + the per-object registry. prune: remove expired entries (the
// caller's thread must own the store); census: write a trace_registry.tsv row per walk (else only walks that pruned
// >= 1000). Used by the server tick (server store; census of the others) and trace_client_prune.h (stores 2/3, client
// thread). The totals go to `sum`; the caller books them.
struct TrPassSum { uint64_t entries, expired, pruned, freed; int walks, walksFailed; double ms; };
static void tr_store_pass(int id, uint64_t store, bool prune, bool census, double t, TrPassSum* sum) {
    uint64_t tracers[16]; uint32_t cats[16];
    int n = tr_store_tracers_seh(store, tracers, cats, 16);
    if (n < 0) sum->walksFailed++;
    for (int i = 0; i < n; i++) {
        bool dup = false;
        for (int j = 0; j < i; j++) if (tracers[j] == tracers[i]) dup = true;
        if (dup || !tracers[i] || !tr_is_buffered_tracer(tracers[i])) continue;
        if (!prune && !census) continue;
        TrStats c = {};
        LARGE_INTEGER a0, a1; QueryPerformanceCounter(&a0);
        bool ok = tr_tracer_seh(tracers[i], prune, &c);
        QueryPerformanceCounter(&a1);
        double ms = ticks_to_ms(a1.QuadPart - a0.QuadPart);
        sum->entries += c.entries; sum->expired += c.expired; sum->pruned += c.pruned; sum->freed += c.freed; sum->ms += ms;
        sum->walks++; if (!ok) sum->walksFailed++;
        if (census || c.pruned >= 1000) tr_log(t, id, cats[i], tracers[i], "buffered_lists", ok, prune, c, ms);
    }
    if (census || prune) {                              // per-object registry (holds the other weak ref to each trace)
        TrStats c = {};
        LARGE_INTEGER a0, a1; QueryPerformanceCounter(&a0);
        bool ok = tr_registry_seh(store, prune, &c);
        QueryPerformanceCounter(&a1);
        double ms = ticks_to_ms(a1.QuadPart - a0.QuadPart);
        sum->entries += c.entries; sum->expired += c.expired; sum->pruned += c.pruned; sum->freed += c.freed; sum->ms += ms;
        sum->walks++; if (!ok) sum->walksFailed++;
        if (census || c.pruned >= 1000) tr_log(t, id, 0, store, "object_registry", ok, prune, c, ms);
    }
}
static volatile bool g_tcpLive;   // trace_client_prune.h installed: the CLIENT thread owns stores 2/3 (prune + census)
static void tr_registry_tick() {                       // server thread, frame start (never inside a flush / trace fire)
    int64_t now = (int64_t)ms_since_start();
    bool pruneOn = g_feat.traceRegistry >= 2 && now >= (int64_t)g_feat.tracePruneAfterS * 1000;
    bool census = now - g_trLastCensusMs >= 60000;
    bool pruneNow = pruneOn && now - g_trLastPruneMs >= 10000;
    if (!census && !pruneNow) return;
    if (g_trServerStore == -2 || (g_trServerStore < 0 && census)) g_trServerStore = tr_find_server_store();
    if (g_trServerStore < 0) { if (census) g_trLastCensusMs = now; return; }
    double t = now / 1000.0;
    for (int id = 1; id < 8; id++) {
        bool server = id == g_trServerStore;
        if (!server && !census) continue;               // other stores (client side): census once a minute, never pruned here
        if (!server && g_tcpLive && (id == 2 || id == 3)) continue;   // trace_client_prune: the client thread walks them
        uint64_t store = tr_store(id);
        if (!store) continue;
        TrPassSum sum = {};
        tr_store_pass(id, store, server && pruneNow, census, t, &sum);
        g_trPrunedTotal += sum.pruned; g_trFreedTotal += sum.freed;
    }
    if (g_trFile) fflush(g_trFile);
    if (census) g_trLastCensusMs = now;
    if (pruneNow) g_trLastPruneMs = now;
}
#include "trace_client_prune.h"   // trace_client_prune=1: prune client stores 2/3 on the client thread (hk_job_queue calls it)

// ----------------------------------------------------------------------------------------------------------------
// FilterResultCache dead-entity prune (frc_prune=1 census, 2 = prune) - docs\re_server_growth.md.
// The FRC result map (EASTL hash map at frc+0x58: buckets +0x60, u32 count +0x68, size +0x70, CachingAllocator* +0x88;
// node 0x38 {i32 entity id, ..., next @+0x30}, chains NULL-terminated, bucket[count] = -1) only loses entries through
// Lua clear_cache_entry / clear, and Lua only clears entries of VALID entities -> every destroyed entity's entries stay
// forever (~40k new entries/min at 105 hearthlings). Fix: registry of live FRCs (ctor/dtor hooks), and once a minute an
// incremental sweep at frame start on the server thread that erases entries whose id is not in the Simulation entity
// map (std::list at sim+0x11B8: node {next, prev, u32 id @+0x10}) exactly like clear_cache_entry does.
// ----------------------------------------------------------------------------------------------------------------
static const Site kSiteFrcCtor = { 0xB86E30, {0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x56,0x41,0x57,0x48}, 5, "FilterResultCache::ctor" };
static const Site kSiteFrcDtor = { 0xE8E800, {0x40,0x57,0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6, "FilterResultCache::dtor" };
static const uint32_t kRvaCDeallocate = 0x1551AA0;   // (kRvaSimSingleton = 0x262A2C8 is defined with flush_batch)
typedef void (*cdealloc_t)(void* alloc, void* p, size_t n);
static gen4_t g_frcCtorOrig, g_frcDtorOrig;
static SRWLOCK g_frcLock = SRWLOCK_INIT;
static std::vector<uintptr_t>* g_frcList;
static volatile LONG64 g_frcCreated, g_frcDestroyed;
static uint64_t hk_frc_ctor(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    uint64_t r = g_frcCtorOrig(a, b, c, d);
    AcquireSRWLockExclusive(&g_frcLock); g_frcList->push_back((uintptr_t)a); ReleaseSRWLockExclusive(&g_frcLock);
    InterlockedIncrement64(&g_frcCreated);
    return r;
}
static uint64_t hk_frc_dtor(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    AcquireSRWLockExclusive(&g_frcLock);
    auto& v = *g_frcList;
    for (size_t i = 0; i < v.size(); i++) if (v[i] == (uintptr_t)a) { v[i] = v.back(); v.pop_back(); InterlockedIncrement64(&g_frcDestroyed); break; }
    ReleaseSRWLockExclusive(&g_frcLock);
    return g_frcDtorOrig(a, b, c, d);
}
// entity ids alive in the Simulation entity map -> bitmap; returns entity count or -1 (layout check failed / fault)
static int64_t frc_entity_walk_seh(uintptr_t sim, uint64_t* bits, uint64_t nbits, uint32_t* maxIdOut) {
    __try {
        uintptr_t head = *(uintptr_t*)(sim + 0x11B8); uint64_t size = *(uint64_t*)(sim + 0x11C0);
        if (!head || size == 0 || size > 50000000) return -1;
        uint64_t k = 0; uint32_t maxId = 0;
        for (uintptr_t n = *(uintptr_t*)head; n != head; n = *(uintptr_t*)n) {
            if (!n || ++k > size + 16) return -1;
            uint32_t id = *(uint32_t*)(n + 0x10);
            if (id > maxId) maxId = id;
            if (bits && id < nbits) bits[id >> 6] |= 1ull << (id & 63);
        }
        if (k != size) return -1;
        *maxIdOut = maxId; return (int64_t)k;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
}
struct FrcState { bool active = false; uint64_t lastStartMs = 0; size_t idx = 0; uint32_t bucket = 0; uint32_t maxId = 0;
                  std::vector<uint64_t> alive; int64_t entities = 0;
                  uint64_t cVisited = 0, cDead = 0, cPruned = 0, cFrames = 0, cSkippedFrc = 0; double cMs = 0;
                  uint64_t totPruned = 0, cycles = 0; bool layoutBad = false; };
static FrcState g_frc;
static FILE* g_frcFile;
static inline bool frc_dead(uint32_t id) { return id && id <= g_frc.maxId && !(g_frc.alive[id >> 6] & (1ull << (id & 63))); }
// one bounded slice of the sweep over FRC `frc` starting at bucket b; returns next bucket (count when done) or -1 on fault
static int64_t frc_sweep_seh(uintptr_t frc, uint32_t b, uint64_t* budget, bool prune, cdealloc_t dealloc) {
    __try {
        uintptr_t* buckets = *(uintptr_t**)(frc + 0x60); uint32_t count = *(uint32_t*)(frc + 0x68);
        if (!buckets || count == 0 || count > (1u << 28) || buckets[count] != (uintptr_t)-1) return -2;   // layout check
        void* alloc = *(void**)(frc + 0x88);
        for (; b < count && *budget > 0; b++) {
            uintptr_t* pp = &buckets[b];
            while (*pp) {
                uintptr_t node = *pp; uint32_t id = *(uint32_t*)node;
                g_frc.cVisited++; if (*budget) (*budget)--;
                if (frc_dead(id)) {
                    g_frc.cDead++;
                    if (prune) { *pp = *(uintptr_t*)(node + 0x30); dealloc(alloc, (void*)node, 0x38); (*(int64_t*)(frc + 0x70))--; g_frc.cPruned++; continue; }
                }
                pp = (uintptr_t*)(node + 0x30);
            }
        }
        return b;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
}
static void frc_tick() {                                   // server thread, frame start (from hk_iter)
    if (!g_frcList || g_frc.layoutBad) return;
    uint64_t now = (uint64_t)ms_since_start();
    if (!g_frc.active) {
        if (g_frc.lastStartMs && now - g_frc.lastStartMs < 60000) return;
        g_frc.lastStartMs = now;
        uintptr_t sim = g_simPtr; uintptr_t simS = *(uintptr_t*)(g_engBase + kRvaSimSingleton);
        if (simS && simS != sim) { logf("frc prune: Simulation singleton %p != loop object %p -> using the singleton", (void*)simS, (void*)sim); sim = simS; }
        if (!sim) return;
        uint32_t maxId = 0;
        int64_t n = frc_entity_walk_seh(sim, nullptr, 0, &maxId);
        if (n <= 0) { logf("frc prune: entity map walk failed (%lld) -> OFF", (long long)n); g_frc.layoutBad = true; return; }
        g_frc.alive.assign(((size_t)maxId >> 6) + 1, 0);
        uint32_t maxId2 = 0;
        if (frc_entity_walk_seh(sim, g_frc.alive.data(), (uint64_t)g_frc.alive.size() * 64, &maxId2) != n) return;   // changed mid-walk: retry next frame
        g_frc.maxId = maxId; g_frc.entities = n;
        g_frc.active = true; g_frc.idx = 0; g_frc.bucket = 0;
        g_frc.cVisited = g_frc.cDead = g_frc.cPruned = g_frc.cFrames = g_frc.cSkippedFrc = 0; g_frc.cMs = 0;
    }
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    uint64_t budget = 40000;
    cdealloc_t dealloc = (cdealloc_t)(g_engBase + kRvaCDeallocate);
    bool prune = g_feat.frcPrune >= 2;
    AcquireSRWLockExclusive(&g_frcLock);
    while (budget > 0 && g_frc.idx < g_frcList->size()) {
        int64_t r = frc_sweep_seh((*g_frcList)[g_frc.idx], g_frc.bucket, &budget, prune, dealloc);
        if (r == -1) { g_frc.layoutBad = true; break; }
        if (r == -2) { g_frc.cSkippedFrc++; g_frc.idx++; g_frc.bucket = 0; continue; }
        uint32_t count = *(uint32_t*)((*g_frcList)[g_frc.idx] + 0x68);
        if ((uint64_t)r >= count) { g_frc.idx++; g_frc.bucket = 0; } else g_frc.bucket = (uint32_t)r;
    }
    bool done = g_frc.idx >= g_frcList->size();
    size_t nFrc = g_frcList->size(); uint64_t entries = 0;
    if (done) for (uintptr_t f : *g_frcList) entries += *(uint64_t*)(f + 0x70);
    ReleaseSRWLockExclusive(&g_frcLock);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1); g_frc.cMs += ticks_to_ms(q1.QuadPart - q0.QuadPart); g_frc.cFrames++;
    if (g_frc.layoutBad) { logf("frc prune: fault while sweeping -> OFF"); return; }
    if (done) {
        g_frc.active = false; g_frc.cycles++; g_frc.totPruned += g_frc.cPruned;
        if (g_frcFile) {
            fprintf(g_frcFile, "%.1f\t%zu\t%lld\t%u\t%llu\t%llu\t%llu\t%llu\t%llu\t%.2f\t%lld\t%lld\t%llu\n", now / 1000.0, nFrc, (long long)g_frc.entities, g_frc.maxId,
                    (unsigned long long)g_frc.cVisited, (unsigned long long)g_frc.cDead, (unsigned long long)g_frc.cPruned, (unsigned long long)entries,
                    (unsigned long long)g_frc.cFrames, g_frc.cMs, (long long)g_frcCreated, (long long)g_frcDestroyed, (unsigned long long)g_frc.cSkippedFrc);
            fflush(g_frcFile);
        }
    }
}

// ---- CachingAllocator big-block retention (calloc_big_kb=N): blocks >= N KB bypass the exact-size big-block cache
//      (alloc+0x1058, never freed) and go straight to the engine's own CRT; already cached blocks >= N KB are released
//      once per allocator instance (on its owner thread, inside the first call). docs\re_server_growth.md section 2.
static const Site kSiteCAllocBig = { 0x154F630, {0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41}, 5, "CachingAllocator::AllocateBig" };
static const Site kSiteCFreeBig  = { 0x1550120, {0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x54,0x24,0x10,0x55,0x53,0x56,0x57,0x41,0x54}, 5, "CachingAllocator::FreeBig" };
static const uint32_t kRvaEngOperatorNew = 0x12960C, kRvaEngFreeBase = 0x169DD8;
typedef void* (*eng_new_t)(size_t); typedef void (*eng_free_t)(void*);
static eng_new_t g_engNew; static eng_free_t g_engFree;
static gen4_t g_cAllocBigOrig, g_cFreeBigOrig;
static uint64_t g_bigMin;
static volatile uintptr_t g_bigDrained[64];
static volatile LONG64 g_bigBypassAllocs, g_bigBypassFrees, g_bigDrainedBytes, g_bigDrainedBlocks;
static int64_t big_drain_seh(uintptr_t alloc) {             // free cached blocks >= g_bigMin; returns bytes or -1
    __try {
        uintptr_t* buckets = *(uintptr_t**)(alloc + 0x1060); uint32_t count = *(uint32_t*)(alloc + 0x1068);
        if (!buckets || !count || count > (1u << 24) || buckets[count] != (uintptr_t)-1) return -1;
        int64_t bytes = 0, blocks = 0;
        for (uint32_t b = 0; b < count; b++)
            for (uintptr_t n = buckets[b]; n; n = *(uintptr_t*)(n + 0x28)) {
                uint64_t size = *(uint64_t*)n; uintptr_t* v0 = *(uintptr_t**)(n + 8); uintptr_t* v1 = *(uintptr_t**)(n + 0x10);
                if (size < g_bigMin || !v0 || v1 < v0) continue;
                for (uintptr_t* q = v0; q < v1; q++) { g_engFree((void*)*q); bytes += (int64_t)size; blocks++; }
                *(uintptr_t**)(n + 0x10) = v0;
            }
        *(int64_t*)(alloc + 0x10) -= bytes; *(int64_t*)(alloc + 8) -= bytes;
        InterlockedAdd64(&g_bigDrainedBlocks, blocks);
        return bytes;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return -1; }
}
static inline void big_drain_once(uintptr_t alloc) {
    for (int i = 0; i < 64; i++) {
        uintptr_t v = g_bigDrained[i];
        if (v == alloc) return;
        if (!v) {
            if (InterlockedCompareExchangePointer((PVOID volatile*)&g_bigDrained[i], (PVOID)alloc, nullptr) == nullptr) {
                int64_t b = big_drain_seh(alloc);
                if (b > 0) InterlockedAdd64(&g_bigDrainedBytes, b);
                logf("calloc big bypass: allocator %p drained %.1f MB of cached blocks >= %llu KB%s", (void*)alloc, b > 0 ? b / 1048576.0 : 0.0,
                     (unsigned long long)(g_bigMin >> 10), b < 0 ? " (layout check FAILED, nothing freed)" : "");
                return;
            }
            if (g_bigDrained[i] == alloc) return;
        }
    }
}
// Census of what the exact-size big-block caches hold right now (read-only walk from the snapshot thread; the owner thread
// may change the map meanwhile, so the numbers are approximate and every read is SEH-guarded). Size classes: <1K, <4K,
// <16K, <64K, >=64K. Logged per minute next to the calloc big bypass counters.
static bool big_cache_census_seh(uintptr_t alloc, double mb[5], uint64_t blocks[5]) {
    __try {
        uintptr_t* buckets = *(uintptr_t**)(alloc + 0x1060); uint32_t count = *(uint32_t*)(alloc + 0x1068);
        if (!buckets || !count || count > (1u << 24) || buckets[count] != (uintptr_t)-1) return false;
        for (uint32_t b = 0; b < count; b++)
            for (uintptr_t n = buckets[b], guard = 0; n && guard < 100000; n = *(uintptr_t*)(n + 0x28), guard++) {
                uint64_t size = *(uint64_t*)n; uintptr_t v0 = *(uintptr_t*)(n + 8), v1 = *(uintptr_t*)(n + 0x10);
                if (!v0 || v1 < v0 || v1 - v0 > (1ull << 32)) continue;
                uint64_t k = (v1 - v0) / 8;
                int c = size < 1024 ? 0 : size < 4096 ? 1 : size < 16384 ? 2 : size < 65536 ? 3 : 4;
                mb[c] += (double)(k * size) / 1048576.0; blocks[c] += k;
            }
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static void big_cache_log() {
    double mb[5] = {}; uint64_t bl[5] = {}; int n = 0, bad = 0;
    for (int i = 0; i < 64; i++) { uintptr_t a = g_bigDrained[i]; if (!a) continue; n++; if (!big_cache_census_seh(a, mb, bl)) bad++; }
    logf("CachingAllocator big-block caches (%d allocators, %d unreadable): cached free blocks <1K %.1f MB (%llu), <4K %.1f MB (%llu), <16K %.1f MB (%llu), <64K %.1f MB (%llu), >=64K %.1f MB (%llu)",
         n, bad, mb[0], (unsigned long long)bl[0], mb[1], (unsigned long long)bl[1], mb[2], (unsigned long long)bl[2], mb[3], (unsigned long long)bl[3], mb[4], (unsigned long long)bl[4]);
}
static uint64_t hk_calloc_big(uint64_t alloc, uint64_t n, uint64_t c, uint64_t d) {
    big_drain_once((uintptr_t)alloc);
    if (n < g_bigMin) return g_cAllocBigOrig(alloc, n, c, d);
    *(int64_t*)(alloc + 8) += (int64_t)n; InterlockedIncrement64(&g_bigBypassAllocs);
    return (uint64_t)g_engNew((size_t)n);
}
static uint64_t hk_cfree_big(uint64_t alloc, uint64_t p, uint64_t n, uint64_t d) {
    big_drain_once((uintptr_t)alloc);
    if (n < g_bigMin) return g_cFreeBigOrig(alloc, p, n, d);
    *(int64_t*)(alloc + 0x10) -= (int64_t)n; *(int64_t*)(alloc + 8) -= (int64_t)n;   // Deallocate already did +0x10 += n
    InterlockedIncrement64(&g_bigBypassFrees);
    g_engFree((void*)p);
    return 0;
}

// ---- Particle "qb" geometry leak (qb_unique=1): every HordeRenderParticleSystem (FUN_180892b10) creates its instance
//      geometry resource with the constant name "qb" (engine+0x1C028C0); Horde3D returns the EXISTING resource and
//      reloads it (FUN_18127fe80) without freeing the previous vertex/index arrays and VBO/IBO. A unique name per
//      particle system gives each its own resource, released normally when the particle system goes away.
//      Client/render thread only. docs\re_client_growth.md section 2.2.
static const Site kSiteCreateInstGeo = { 0x1228660, {0x48,0x89,0x6C,0x24,0x10,0x48,0x89,0x74,0x24,0x18,0x57,0x41,0x56,0x41,0x57,0x48}, 5, "h3dutCreateInstanceGeometryRes" };
static const uint32_t kRvaQbName = 0x1C028C0;
static gen6_t g_instGeoOrig; static uintptr_t g_qbName; static volatile LONG g_qbCount;
static uint64_t hk_create_inst_geo(uint64_t name, uint64_t b, uint64_t c, uint64_t d, uint64_t e, uint64_t f) {
    if (name == g_qbName) {
        char buf[32]; _snprintf_s(buf, sizeof(buf), _TRUNCATE, "qb#%ld", InterlockedIncrement(&g_qbCount));
        return g_instGeoOrig((uint64_t)buf, b, c, d, e, f);
    }
    return g_instGeoOrig(name, b, c, d, e, f);
}

// ---- Cubemitter instancing clone leak (clone_free=1): every CubemitterNode on the instancing path gets a child
//      InstanceNodeWithInstancing that owns an UNREGISTERED clone of its geometry resource (node+0x1b0: own vertex/index
//      arrays + VBO/IBO). The node dtor body 0x127E730 only decrements the clone's refcount; nothing ever deletes it.
//      Post-dtor: delete the clone through its deleting dtor (slot 0 = 0x127E980) if it really is an unregistered
//      InstanceNodeGeometryResource. Client/render thread (GL context current). docs\re_gpu_growth.md section 3-4.
static const Site kSiteInstNodeDtor = { 0x127E730, {0x40,0x53,0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6, "InstanceNodeWithInstancing::dtor" };
static const uint32_t kRvaGeoResDelDtor = 0x127E980, kRvaResMgrFind = 0x123F430, kRvaHordeRm = 0x3965A78, kRvaHordeRd = 0x3965A98;
typedef void* (*resmgr_find_t)(void* rm, uint32_t handle);
typedef void (*deldtor_t)(void* self, uint64_t flags);
static gen4_t g_instNodeDtorOrig; static volatile LONG g_cloneFrees, g_cloneSkipped, g_cloneSkipVtbl, g_cloneSkipReg;
static uint64_t follow_jmp_thunk(uint64_t a) {               // incremental-link thunks: E9 rel32 (vtables point at them)
    for (int i = 0; i < 2 && a; i++) {
        uint64_t q = peek_u64_seh(a);
        if ((q & 0xFF) != 0xE9) break;
        a = a + 5 + (int64_t)(int32_t)(uint32_t)(q >> 8);
    }
    return a;
}
static uint64_t hk_instnode_dtor(uint64_t self, uint64_t b, uint64_t c, uint64_t d) {
    uint8_t* clone = (uint8_t*)peek_u64_seh(self + 0x1b0);
    uint64_t r = g_instNodeDtorOrig(self, b, c, d);
    if (!clone) return r;
    void** vt = (void**)peek_u64_seh((uint64_t)clone);
    if (!vt || follow_jmp_thunk(peek_u64_seh((uint64_t)vt)) != g_engBase + kRvaGeoResDelDtor) {
        InterlockedIncrement(&g_cloneSkipped); InterlockedIncrement(&g_cloneSkipVtbl); return r;
    }
    void* rm = (void*)peek_u64_seh(g_engBase + kRvaHordeRm);
    if (rm && ((resmgr_find_t)(g_engBase + kRvaResMgrFind))(rm, *(uint32_t*)(clone + 0x50)) == clone) {
        InterlockedIncrement(&g_cloneSkipped); InterlockedIncrement(&g_cloneSkipReg); return r;
    }
    ((deldtor_t)vt[0])(clone, 1);                           // vfunc_3: destroyBuffer(IB, VB) + free arrays; delete
    InterlockedIncrement(&g_cloneFrees);
    return r;
}

// ---- UI trace router leak (tr_fix=1 census, 2 = fix): TraceObjectRouter::RemoveTrace 0x11194D0 erases the URI entry
//      but never settles the trace's ReactorDeferred; the HttpReactor pending map (Client+0x398 -> +0x48) keeps it and
//      its last JSON until exit. Fix: hold our own ref across RemoveTrace (client routers, client thread only); if the
//      entry is gone afterwards, Reject(d, d+0xB0) after the client job batch (Client::ProcessJobQueue 0x22B690)
//      returns -> the always-callback erases the pending entry. docs\trace_router_fix_spec.md.
static const Site kSiteClientJobQueue = { 0x22B690, {0x48,0x89,0x4C,0x24,0x08,0x53,0x56,0x57,0x41,0x54,0x41,0x56,0x41,0x57,0x48,0x81}, 5, "Client::ProcessJobQueue" };
static const Site kSiteRemoveTrace    = { 0x11194D0, {0x4C,0x89,0x44,0x24,0x18,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}, 5, "TraceObjectRouter::RemoveTrace" };
static const uint32_t kRvaDeferredReject = 0x22DCA0, kRvaTraceRouterVtbl = 0x1CBA700;
typedef void (*reject_t)(void* deferred, void* errString);
typedef void (*cbfn_t)(void*);
static gen4_t g_jobQueueOrig, g_removeTraceOrig;
static volatile uintptr_t g_client; static volatile DWORD g_clientTid;
struct TrReject { uintptr_t d, ctrl; };
static std::vector<TrReject>* g_trRejects;                 // client thread only
static volatile LONG64 g_trfQueued, g_trfRejected, g_trfKept, g_trfSettled, g_trfMiss, g_trfRemoves;
static FILE* g_trfFile; static uint64_t g_trfLastCensusMs;
// find the router entry whose key equals the MSVC std::string at `uri` (list walk; 0 = none, 1 = fault)
static uintptr_t tr_find_seh(uintptr_t router, uintptr_t uri) {
    __try {
        size_t usz = *(size_t*)(uri + 0x10), ucap = *(size_t*)(uri + 0x18);
        const char* ud = ucap > 15 ? *(const char**)uri : (const char*)uri;
        uintptr_t head = *(uintptr_t*)(router + 0x18); uint64_t left = *(uint64_t*)(router + 0x20) + 1;
        for (uintptr_t n = *(uintptr_t*)head; n && n != head && left--; n = *(uintptr_t*)n) {
            size_t ksz = *(size_t*)(n + 0x20), kcap = *(size_t*)(n + 0x28);
            const char* kd = kcap > 15 ? *(const char**)(n + 0x10) : (const char*)(n + 0x10);
            if (ksz == usz && memcmp(kd, ud, usz) == 0) return n;
        }
        return 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return 1; }
}
static inline void sp_release(uintptr_t ctrl) {             // MSVC shared_ptr release
    if (InterlockedDecrement((volatile LONG*)(ctrl + 8)) == 0) {
        cbfn_t* vt = *(cbfn_t**)ctrl; vt[0]((void*)ctrl);
        if (InterlockedDecrement((volatile LONG*)(ctrl + 0xC)) == 0) vt[1]((void*)ctrl);
    }
}
static inline bool tr_client_router(uintptr_t router) {
    uintptr_t c = g_client; if (!c) return false;
    uintptr_t r1 = peek_u64_seh(c + 0x3d8), r2 = peek_u64_seh(c + 0x3e8);
    return (router == r1 || router == r2) && peek_u64_seh(router) == g_engBase + kRvaTraceRouterVtbl;
}
static uint64_t hk_remove_trace(uint64_t router, uint64_t out, uint64_t req, uint64_t r9) {
    if (GetCurrentThreadId() != g_clientTid || !tr_client_router((uintptr_t)router)) return g_removeTraceOrig(router, out, req, r9);
    InterlockedIncrement64(&g_trfRemoves);
    uintptr_t n = tr_find_seh((uintptr_t)router, (uintptr_t)req + 0x18);
    if (n <= 1) { InterlockedIncrement64(&g_trfMiss); return g_removeTraceOrig(router, out, req, r9); }
    uintptr_t dp = *(uintptr_t*)(n + 0x40), ctrl = *(uintptr_t*)(n + 0x48);
    if (!dp || !ctrl || g_feat.trFix < 2) { uint64_t r = g_removeTraceOrig(router, out, req, r9);
        if (dp && g_feat.trFix < 2 && tr_find_seh((uintptr_t)router, (uintptr_t)req + 0x18) == 0) InterlockedIncrement64(&g_trfQueued);   // census: would have rejected
        return r; }
    InterlockedIncrement((volatile LONG*)(ctrl + 8));       // our own strong ref across the call (and until the reject)
    uint64_t r = g_removeTraceOrig(router, out, req, r9);
    uintptr_t n2 = tr_find_seh((uintptr_t)router, (uintptr_t)req + 0x18);
    bool erased = n2 == 0 || (n2 > 1 && *(uintptr_t*)(n2 + 0x40) != dp);
    if (erased && *(uint32_t*)(dp + 0xD0) <= 1) { g_trRejects->push_back({ dp, ctrl }); InterlockedIncrement64(&g_trfQueued); }
    else { InterlockedIncrement64(&g_trfKept); sp_release(ctrl); }
    return r;
}
static int g_jobQueueDepth;                                // client thread only: ProcessJobQueue nesting
static uint64_t hk_job_queue(uint64_t client, uint64_t b, uint64_t c, uint64_t d) {
    if (!g_clientTid) g_clientTid = GetCurrentThreadId();
    const bool onClient = GetCurrentThreadId() == g_clientTid;
    if (onClient) { g_client = (uintptr_t)client; g_jobQueueDepth++; }
    uint64_t r = g_jobQueueOrig(client, b, c, d);
    if (!onClient) return r;
    g_jobQueueDepth--;
    if (g_trRejects && !g_trRejects->empty()) {             // outside every HTTP job, client thread (tr_fix=2 only)
        std::vector<TrReject> q; q.swap(*g_trRejects);
        reject_t rej = (reject_t)(g_engBase + kRvaDeferredReject);
        for (auto& e : q) {
            if (*(uint32_t*)(e.d + 0xD0) <= 1) { rej((void*)e.d, (void*)(e.d + 0xB0)); InterlockedIncrement64(&g_trfRejected); }
            else InterlockedIncrement64(&g_trfSettled);
            sp_release(e.ctrl);
        }
    }
    uint64_t now = (uint64_t)ms_since_start();
    if (g_trfFile && now - g_trfLastCensusMs >= 60000) {    // census: HttpReactor pending map vs client router sizes
        g_trfLastCensusMs = now;
        uintptr_t http = peek_u64_seh(client + 0x398), r1 = peek_u64_seh(client + 0x3d8), r2 = peek_u64_seh(client + 0x3e8);
        fprintf(g_trfFile, "%.1f\t%llu\t%llu\t%llu\t%lld\t%lld\t%lld\t%lld\t%lld\t%lld\n", now / 1000.0, (unsigned long long)(http ? peek_u64_seh(http + 0x58) : 0),
                (unsigned long long)(r1 ? peek_u64_seh(r1 + 0x20) : 0), (unsigned long long)(r2 ? peek_u64_seh(r2 + 0x20) : 0), (long long)g_trfRemoves,
                (long long)g_trfMiss, (long long)g_trfQueued, (long long)g_trfRejected, (long long)g_trfKept, (long long)g_trfSettled);
        fflush(g_trfFile);
    }
    if (g_jobQueueDepth == 0) tcp_client_tick((uintptr_t)client);   // trace_client_prune: stores 2/3 (returns at once when off)
    return r;
}

// ---- DataObject protobuf cache (dobj_cache_drop=1 census, 2 = drop): lua::DataObject::SaveValue 0xE24630 (this, store,
//      mode, out) in mode 2 (remote streaming to the client) keeps an encoded copy of the DataStore's whole Lua data at
//      this+0x60 (Protocol::Value, dirty flag +0x98) and copies it into `out`. In single player that copy is almost
//      never reused (changed objects are dirty and re-encoded anyway) -> ~340 MB of duplicate data at 105 hearthlings.
//      Post-call: destroy (0x6E9B80, flags 0 = no free of the Value itself) + re-construct (0x6E82A0) it, dirty = 1.
//      Server thread (streamer flush). docs\re_base_memory.md.
static const Site kSiteDataObjSave = { 0xE24630, {0x48,0x8B,0xC4,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x68,0x98,0x48,0x81,0xEC,0x50}, 6, "lua::DataObject::SaveValue" };
static const uint32_t kRvaPbValueDtor = 0x6E9B80, kRvaPbValueCtor = 0x6E82A0;
typedef void (*pbdtor_t)(void* self, uint32_t flags);
typedef void (*pbctor_t)(void* self);
#include "dobj_drop.h"        // dobj_drop_last: the cache drop waits for the last streaming client (multiplayer)
static gen4_t g_dobjSaveOrig, g_sendClientOrig;
static volatile LONG64 g_dobjMode[4], g_dobjHits, g_dobjDropped, g_dobjKept, g_sendCalls, g_sendNotLast;
static dobjdrop::SendState g_sendState;                   // server thread only
namespace chp { static volatile bool g_rpOn; static void rp_after_save(uint64_t self, bool dirty, int64_t dt); }   // remote_probe (churn_probe.h)
// dobj_encode_direct (lua_encode.h, included further down; g_dobjDirect = its mode once its checks passed)
namespace lenc { static bool direct_save(uint8_t* self, uint8_t* store, uint8_t* out); static void direct_check(uint8_t* self, uint8_t* store, uint8_t* out);
                 static void direct_add_stock_ticks(int64_t t); }
static int g_dobjDirect;
static uint64_t hk_dobj_save(uint64_t self, uint64_t store, uint64_t mode, uint64_t out) {
    uint32_t m = (uint32_t)mode; InterlockedIncrement64(&g_dobjMode[m < 3 ? m : 3]);
    if (m != 2) return g_dobjSaveOrig(self, store, mode, out);
    const bool dirty = *(uint8_t*)(self + 0x98) != 0;
    if (!dirty) InterlockedIncrement64(&g_dobjHits);       // unchanged object re-sent: cache reused
    const bool drop = dobjdrop::drop_now(g_feat.dobjCacheDrop >= 2, g_feat.dobjDropLast && g_sendClientOrig, g_sendState);
    // dobj_encode_direct: the cache would be dropped right after this save -> encode straight into out (lua_encode.h)
    const bool direct = g_dobjDirect && dirty && drop && !chp::g_rpOn;
    const bool verify = direct && g_dobjDirect >= 2;
    uint64_t r = 0;
    LARGE_INTEGER t0; t0.QuadPart = 0;
    if (direct && !verify && lenc::direct_save((uint8_t*)self, (uint8_t*)store, (uint8_t*)out)) {
        // done: out's object holds the encode; the cache was not touched (dirty still set), the drop below empties it
    } else {
        if (chp::g_rpOn || verify) QueryPerformanceCounter(&t0);
        r = g_dobjSaveOrig(self, store, mode, out);
        if (chp::g_rpOn) {                                 // encode time + bytes, before a drop below empties the cache
            LARGE_INTEGER t1; QueryPerformanceCounter(&t1);
            chp::rp_after_save(self, dirty, t1.QuadPart - t0.QuadPart);
        }
    }
    if (drop) {
        ((pbdtor_t)(g_engBase + kRvaPbValueDtor))((void*)(self + 0x60), 0);
        ((pbctor_t)(g_engBase + kRvaPbValueCtor))((void*)(self + 0x60));
        *(uint8_t*)(self + 0x98) = 1;
        InterlockedIncrement64(&g_dobjDropped);
    } else if (g_feat.dobjCacheDrop >= 2) {
        InterlockedIncrement64(&g_dobjKept);               // dobj_drop_last: a later client's send reuses this encode
    }
    if (verify) {                                          // stock's path incl. the drop, then the direct encode beside it
        LARGE_INTEGER t1; QueryPerformanceCounter(&t1);
        lenc::direct_add_stock_ticks(t1.QuadPart - t0.QuadPart);
        lenc::direct_check((uint8_t*)self, (uint8_t*)store, (uint8_t*)out);
    }
    return r;
}

// ---- dobj_drop_last (dobj_drop.h): Simulation's per-client send 0x7817C0(sim, &shared_ptr<RemoteClient>, flowcheck)
//      notes whether this client is the last streaming one of sim+0x12F0..0x12F8; hk_dobj_save drops only then.
//      Server thread. Prologue: mov rax,rsp; mov [rax+10h],rdx (7 bytes); push rdi; sub rsp,80h.
static const Site kSiteSendClient = { 0x7817C0, {0x48,0x8B,0xC4,0x48,0x89,0x50,0x10,0x57,0x48,0x81,0xEC,0x80,0x00,0x00,0x00,0x48}, 7, "Simulation::SendClientUpdate (per client)" };
static uint64_t hk_send_client(uint64_t sim, uint64_t client, uint64_t flow, uint64_t a4) {
    const bool last = dobjdrop::last_streaming(sim, client ? *(const uint64_t*)client : 0);
    const dobjdrop::SendScope scope(g_sendState, last);    // restores g_sendState on return and on an exception
    if (!last) InterlockedIncrement64(&g_sendNotLast);
    InterlockedIncrement64(&g_sendCalls);
    return g_sendClientOrig(sim, client, flow, a4);
}

// ---- A* attribution hooks (astar_log=1; data structures above hk_job)
static const Site kSitePfCtor   = { 0xB36E20, {0x48,0x8B,0xC4,0x4C,0x89,0x48,0x20,0x48,0x89,0x48,0x08,0x55,0x56,0x57,0x41,0x54}, 7, "AStarPathFinder::ctor" };
static const Site kSitePfDtor   = { 0xB381E0, {0x4C,0x8B,0xDC,0x49,0x89,0x4B,0x08,0x53,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41}, 7, "AStarPathFinder::dtor" };
static const Site kSitePfRestart = { 0xB4BF60, {0x48,0x8B,0xC4,0x48,0x89,0x50,0x10,0x48,0x89,0x48,0x08,0x55,0x56,0x57,0x41,0x54}, 7, "AStar::restart" };
static const Site kSitePfStart  = { 0xB4F760, {0x4C,0x8B,0xDC,0x49,0x89,0x53,0x10,0x53,0x55,0x56,0x57,0x41,0x54,0x41,0x56,0x41}, 7, "AStar::start" };
static const Site kSiteTopoWake = { 0x7780C0, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xAC,0x24}, 6, "Simulation::WakeFindersOnTopologyChange" };
static gen4_t g_pfCtorOrig, g_pfDtorOrig, g_pfRestartOrig, g_pfStartOrig, g_pfSolvedOrig, g_pfExhaustedOrig, g_topoWakeOrig;
static volatile LONG64 g_topoWakeCalls, g_topoWakeTicks, g_topoWakeMaxTicks;
static void copy_msvc_string_seh(uint64_t s, char* out, size_t outLen) {
    __try {
        size_t n = *(size_t*)(s + 0x10), cap = *(size_t*)(s + 0x18);
        const char* d = cap > 15 ? *(const char**)s : (const char*)s;
        if (n >= outLen) n = outLen - 1;
        memcpy(out, d, n); out[n] = 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) { _snprintf_s(out, outLen, _TRUNCATE, "?"); }
}
// ---- A* outcome classification (astar_log=1; docs\re_astar_waste.md 1.4 / 5). Observe only: no engine state is changed.
//      OnExhausted callers: RemoveDestinationInternal (ret 0xB4A640: last destination removed = search ended, after a
//      solve or a cancel), the step's managed fast path (ret 0xB5079A) and the step loop (ret 0xB51C10: open empty, max
//      steps, or cost bound - the compiler merged the calls; a pop in the same iteration means cost bound). Calls with
//      the exhausted flag (+0x138) already set are no-ops and skipped. Restart reasons (r8) and whether they act.
//      Topology verdict (subspace colors, the data TopologyService::AreConnected uses) at each outcome, plus a check of
//      every solved path for edges that cross colors: validates whether a topology fast-fail would ever be wrong.
//      Repeat statistics per (source entity, source cell, destination entities): the potential of a failure memo / path replay.
enum { TV_NONE, TV_OFF, TV_NOSRC, TV_SRC_UNCOLORED, TV_CONNECTED, TV_DISCONNECTED, TV_DST_UNCOLORED, TV_NODST, TV_LIMIT, TV_FAULT, TV_N };
static const char* const kTvName[TV_N] = { "not_checked", "service_off", "no_src_subspace", "src_uncolored", "connected", "DISCONNECTED",
                                           "dst_uncolored", "no_dst_subspace", "lookup_limit", "fault" };
static const char* const kPkName[PK_N] = { "solved", "ended_after_solve", "cancelled", "unreachable_open_empty", "no_seed", "cost_bound",
                                           "max_steps", "managed_all_idle", "other_caller", "restart_acted", "destroyed_mid_search" };
struct PkAgg { uint64_t n = 0, closed = 0, rep5 = 0, rep30 = 0, rep5SameEpoch = 0; double workMs = 0, rep5Ms = 0, rep30Ms = 0; uint64_t tv[TV_N] = {};
               uint64_t hN = 0, partN = 0; double hMs = 0, partMs = 0, tailMs = 0; };   // astar_log_book (see AsSlice)
struct RsAgg { uint64_t acted = 0, noop = 0, closed = 0; double lostMs = 0; uint64_t prev[PK_N + 1] = {}; };
struct RepEnt { int64_t tMs; int64_t epoch; int kind; };
static PkAgg g_pk[PK_N];
static std::unordered_map<uint64_t, RsAgg>* g_rs;          // key: reason string pointer (static literals)
static std::unordered_map<uint64_t, RepEnt>* g_rep;        // key: pf_probe hash
static volatile int64_t g_topoLastMs;                      // last topology-change wake (ms since start)
static uint64_t g_pathsChecked, g_pathEdges, g_pathColorChanges, g_pathsWithChange, g_pathRootGoalDiff;
static volatile LONG g_tvLogged, g_pathLogged;
static double pk_charge_locked(PfRec& r, int kind, uint64_t closed) {
    PkAgg& a = g_pk[kind]; double ms = r.segMs;
    a.n++; a.workMs += ms; a.closed += closed;
    r.site->kindN[kind]++; r.site->kindMs[kind] += ms;
    r.segMs = 0; r.segWorks = 0; r.lastKind = kind;
    return ms;
}
// astar_log_book: book a slice part (as_slice_part) into the segment that is about to be charged as `kind`
static void pk_part_locked(PfRec& r, int kind, int64_t part) {
    if (part <= 0) return;
    const double ms = ticks_to_ms(part);
    r.workMs += ms; r.site->workMs += ms; r.segMs += ms; r.segWorks++;
    g_pk[kind].partN++; g_pk[kind].partMs += ms;
}
static double g_bookSliceMs;                               // every tracked slice's exclusive time (balance check, under g_pfLock)
static void astar_log_slice_end(uint64_t pf, int64_t excl) {
    const AsSlice& s = t_asSlice;
    const int64_t rest = excl - s.booked;
    const double ms = rest > 0 ? ticks_to_ms(rest) : 0.0;
    AcquireSRWLockExclusive(&g_pfLock);
    auto it = g_pfs->find((uintptr_t)pf);
    if (it != g_pfs->end()) {
        PfRec& r = it->second; PfSite* site = r.site;
        g_bookSliceMs += ticks_to_ms(excl);
        r.works++; site->works++; r.workMs += ms; site->workMs += ms;
        if (s.lastKind >= 0 && !s.popAfter) {              // the search ended in this slice and did not go on: its tail
            g_pk[s.lastKind].workMs += ms; g_pk[s.lastKind].tailMs += ms; site->kindMs[s.lastKind] += ms; site->tailMs += ms;
        } else { r.segMs += ms; r.segWorks++; }
    }
    ReleaseSRWLockExclusive(&g_pfLock);
}
struct AsHandlerScope {                                    // one OnSolved / OnExhausted call inside an A* slice; the outermost is timed
    uint64_t pf; int kind; bool counted = false, outer = false; int64_t q0 = 0, c0 = 0;
    AsHandlerScope(uint64_t pf_, int kind_) : pf(pf_), kind(kind_) {
        AsSlice& s = t_asSlice;
        if (!g_astarBook || !s.active || kind < 0) return;   // outside A* work (e.g. a cancel from the update phase): not timed
        counted = true;
        if (s.hDepth++ == 0) { outer = true; LARGE_INTEGER q; QueryPerformanceCounter(&q); q0 = q.QuadPart; c0 = t_state.jobChild[s.childIdx]; }
    }                                                      // (a nested handler is part of the outer handler's time)
    ~AsHandlerScope() {
        if (!counted) return;
        AsSlice& s = t_asSlice;
        s.hDepth--;
        if (!outer) return;
        LARGE_INTEGER q; QueryPerformanceCounter(&q);
        const int64_t t = (q.QuadPart - q0) - (t_state.jobChild[s.childIdx] - c0);
        s.booked += t > 0 ? t : 0;
        if (s.pf == pf) { s.lastKind = kind; s.popAfter = false; }
        const double ms = t > 0 ? ticks_to_ms(t) : 0.0;
        AcquireSRWLockExclusive(&g_pfLock);
        g_pk[kind].hN++; g_pk[kind].hMs += ms;
        auto it = g_pfs->find((uintptr_t)pf);
        if (it != g_pfs->end()) { it->second.site->hN++; it->second.site->hMs += ms; }
        ReleaseSRWLockExclusive(&g_pfLock);
    }
};
static const uint32_t kRvaSubspaceLookup = 0x652A00, kRvaEntityDstIdle = 0xBA8770, kRvaRegionDstIdle = 0xBA9EC0;
static const uint32_t kRetExhStepManaged = 0xB5079A, kRetExhStepLoop = 0xB51C10, kRetExhRemoveDst = 0xB4A640;
typedef uint64_t* (*sslookup_t)(uint64_t world, uint64_t* out, const int32_t* pt, uint64_t unused);
static inline uint64_t mix64(uint64_t h, uint64_t v) { h ^= v + 0x9E3779B97F4A7C15ull + (h << 6) + (h >> 2); return h * 0xFF51AFD7ED558CCDull; }
static void shared_release(uint64_t ctrl) {                // MSVC _Ref_count_base: uses +8, weaks +0xC, vtbl[0] destroy, vtbl[1] delete
    if (!ctrl) return;
    if (InterlockedDecrement((volatile LONG*)(ctrl + 8)) == 0) {
        uint64_t vt = *(uint64_t*)ctrl;
        ((void (*)(uint64_t)) * (uint64_t*)vt)(ctrl);
        if (InterlockedDecrement((volatile LONG*)(ctrl + 0xC)) == 0) ((void (*)(uint64_t)) * (uint64_t*)(vt + 8))(ctrl);
    }
}
static int subspace_color(uint64_t world, const int32_t* p) {   // -2 no subspace, -1 uncolored, >= 0 topology color
    uint64_t out[2] = { 0, 0 };
    ((sslookup_t)(g_engBase + kRvaSubspaceLookup))(world, out, p, 0);
    int c = out[0] ? *(int32_t*)(out[0] + 0x18) : -2;
    shared_release(out[1]);
    return c;
}
static uint32_t dst_region_off(uint64_t d) {               // PathFinderEntityDst: world region +0xB0; PathFinderRegionDst: +0x98
    uint64_t vt = *(uint64_t*)d;
    uint64_t f3 = follow_jmp_thunk(*(uint64_t*)(vt + 0x18)) - g_engBase;
    return f3 == kRvaEntityDstIdle ? 0xB0 : f3 == kRvaRegionDstIdle ? 0x98 : 0;
}
struct PfProbe { uint64_t key; int32_t src[3]; int tv; int dsts; };
static void pf_probe_seh(uint64_t pf, bool verdict, PfProbe* o) {   // key + topology verdict; server thread
    o->key = 0; o->tv = TV_NONE; o->dsts = 0; o->src[0] = o->src[1] = o->src[2] = 0;
    __try {
        uint64_t world = *(uint64_t*)(pf + 0x70), tracker = *(uint64_t*)(pf + 0x268);
        uint64_t h = mix64(0, *(uint64_t*)(pf + 0x60));    // source entity
        if (tracker) {
            const double* sp = (const double*)(tracker + 0xB0);
            o->src[0] = (int32_t)floor(sp[0]); o->src[1] = (int32_t)floor(sp[1]); o->src[2] = (int32_t)floor(sp[2]);
        }
        h = mix64(h, ((uint64_t)(uint32_t)o->src[0] << 32) | (uint32_t)o->src[1]); h = mix64(h, (uint32_t)o->src[2]);
        uint64_t g0 = *(uint64_t*)(pf + 0x280), g1 = *(uint64_t*)(pf + 0x288);
        for (uint64_t g = g0; g < g1 && o->dsts < 64; g += 0x10) {
            uint64_t gp = *(uint64_t*)g; if (!gp) continue;
            for (uint64_t dd = *(uint64_t*)(gp + 0xD8), de = *(uint64_t*)(gp + 0xE0); dd < de && o->dsts < 64; dd += 0x10) {
                uint64_t dp = *(uint64_t*)dd; if (!dp) continue;
                uint32_t off = dst_region_off(dp);
                h = mix64(h, off == 0xB0 ? *(uint64_t*)(dp + 0x90) : dp);    // destination entity (or the region dst itself)
                o->dsts++;
            }
        }
        o->key = h;
        if (!verdict) return;
        uint64_t topo = world ? *(uint64_t*)(world + 0x508) : 0;
        if (!world || !topo || !*(uint8_t*)(topo + 0x50)) { o->tv = TV_OFF; return; }
        if (!tracker) { o->tv = TV_NOSRC; return; }
        int cs = subspace_color(world, o->src);
        if (cs == -2) { o->tv = TV_NOSRC; return; }
        if (cs == -1) { o->tv = TV_SRC_UNCOLORED; return; }
        int lookups = 0; bool anyDst = false, anyUncolored = false, limit = false;
        for (uint64_t g = g0; g < g1 && !limit; g += 0x10) {
            uint64_t gp = *(uint64_t*)g; if (!gp) continue;
            for (uint64_t dd = *(uint64_t*)(gp + 0xD8), de = *(uint64_t*)(gp + 0xE0); dd < de && !limit; dd += 0x10) {
                uint64_t dp = *(uint64_t*)dd; if (!dp) continue;
                uint32_t off = dst_region_off(dp); if (!off) continue;
                uint64_t cb = *(uint64_t*)(dp + off + 8), ce = *(uint64_t*)(dp + off + 0x10);   // Region<double,3> cubes, 0x38 each
                for (uint64_t c = cb; c < ce && !limit; c += 0x38) {
                    const double* q = (const double*)c;
                    int32_t x0 = (int32_t)floor(q[0]), y0 = (int32_t)floor(q[1]), z0 = (int32_t)floor(q[2]);
                    int32_t x1 = (int32_t)ceil(q[3]), y1 = (int32_t)ceil(q[4]), z1 = (int32_t)ceil(q[5]);
                    for (int32_t x = x0; x < x1 && !limit; x++)
                        for (int32_t y = y0; y < y1 && !limit; y++)
                            for (int32_t z = z0; z < z1; z++) {
                                if (++lookups > 256) { limit = true; break; }
                                int32_t p[3] = { x, y, z };
                                int col = subspace_color(world, p);
                                if (col == -2) continue;
                                anyDst = true;
                                if (col == cs) { o->tv = TV_CONNECTED; return; }
                                if (col == -1) anyUncolored = true;
                            }
                }
            }
        }
        o->tv = anyUncolored ? TV_DST_UNCOLORED : limit ? TV_LIMIT : !anyDst ? TV_NODST : TV_DISCONNECTED;
    } __except (EXCEPTION_EXECUTE_HANDLER) { o->tv = TV_FAULT; }
}
static void pf_path_colors_seh(uint64_t pf, int* edges, int* changes, int* rootC, int* goalC) {   // solved path = parent chain of the goal node
    *edges = 0; *changes = 0; *rootC = -3; *goalC = -3;
    __try {
        uint64_t n = *(uint64_t*)(pf + 0x2D8); int prev = -3;
        for (int k = 0; n && k < 200000; k++, n = *(uint64_t*)n) {
            uint64_t ss = *(uint64_t*)(n + 0x18);
            int c = ss ? *(int32_t*)(ss + 0x18) : -2;
            if (k == 0) *goalC = c; else { (*edges)++; if (prev >= 0 && c >= 0 && prev != c) (*changes)++; }
            prev = c; *rootC = c;
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
}
#include "astar_waste.h"                                   // astar_waste_probe (needs pf_probe_seh, PfRec)
// ---- astar_skip_probe (needs astar_log=2; observe only: no engine state is changed). Shared note ipf_astar_waste.md: item path
//      finders restart their nested A* with "dst inside closed bounding box changed" (OnDstChanged 0xB477C0, called by
//      add_destination 0xB39070 with "added destination" or by the destination traces with their own reason) and lose ~2.4k
//      closed nodes each time. Would continuing the old search have been exactly the same as the restart?
//      Exact test by observation (skip_probe_core.h; offline test hook\test\skip_probe_test.cpp): at the restart, keep the
//      old segment's pop count N, a hash of its pops in order, a positional hash of its open heap, the cost bound and the
//      heap flags; the fresh search is EQUIVALENT iff right before its pop N+1 all of these match: it re-did the same N pops
//      and holds the same open heap, so a continuation would have behaved identically. Destination changes before the reseed
//      join the batch (a skip design would skip the whole batch's restarts); any destination change, restart, solve,
//      exhaustion or destroy after the reseed and before pop N+1 ends the comparison under its own class. Server thread only
//      (astar_log requires astar_parallel=0); the snapshot thread reads only the aggregates, under g_pfLock.
static const char* const kSpName[SP_N] = { "EQUIVALENT (would skip)", "diverged: pops", "diverged: open heap", "diverged: cost bound",
                                           "diverged: heap flags", "ended early: solved", "ended early: exhausted", "interrupted: dst change",
                                           "interrupted: restart", "interrupted: destroyed" };
struct SpAgg { uint64_t n = 0, closed = 0, batch = 0; double lostMs = 0; };
static SpAgg g_sp[2][SP_N];                                // [0: triggered by "added destination", 1: another reason (traces)]
struct DcAgg { uint64_t calls = 0, pending = 0, exhausted = 0, notStarted = 0, eligible = 0, restarted = 0, endedTarget = 0; };
static std::unordered_map<uint64_t, DcAgg>* g_dc;          // key: OnDstChanged reason string pointer (r8, static literals)
static volatile bool g_spOn;
static uint64_t g_spBboxActs, g_spTargets, g_spActive;     // bbox restarts that acted / comparisons started / still running
static const char* g_spBboxReason;                         // "dst inside closed bounding box changed" literal (learned at first sight)
static const char* g_spAddedReason;                        // "added destination" literal (learned)
struct DcCall { uint64_t pf, reason; double lostMs; };
static DcCall g_dcCall;                                    // the OnDstChanged call in progress (server thread); lostMs = work its restart dropped
// astar_skip_probe=2: per reason, notifications by whether the destination's region changed since its last notification
// (skip_probe_core.h spc_rc_classify; baseline set by "added destination"), with the bbox restarts and lost work they caused.
struct RcAgg { uint64_t calls = 0, eligible = 0, restarted = 0; double lostMs = 0; };
struct RcRow { RcAgg a[DRC_N]; };
static std::unordered_map<uint64_t, RcRow>* g_rc;          // key: reason string pointer
static RcSlot* g_rcTab; static volatile bool g_rcOn;
static const char* const kRcName[DRC_N] = { "region IDENTICAL", "region changed", "no baseline", "unreadable" };
static uint64_t rc_region_hash_seh(uint64_t dp) {          // the destination's world region (dst+0xB0 / +0x98), 0 = unreadable
    __try {
        const uint32_t off = dst_region_off(dp);
        if (!off) return 0;
        return spc_region_hash(*(uint64_t*)(dp + off + 8), *(uint64_t*)(dp + off + 0x10));
    } __except (EXCEPTION_EXECUTE_HANDLER) { return 0; }
}
static uint64_t g_spCachePf; static PfRec* g_spCacheRec;   // one-entry lookup cache for the pop hook (reset on insert / erase)
static inline bool sp_reason_is(uint64_t r, const char*& learned, const char* text) {
    if (!r) return false;
    if (learned) return (const char*)r == learned;
    char buf[64]; copy_cstr_seh((const char*)r, buf, sizeof(buf));
    if (strcmp(buf, text) != 0) return false;
    learned = (const char*)r; return true;
}
static inline PfRec* sp_rec(uint64_t pf) {                 // server thread (the only writer of g_pfs)
    if (pf == g_spCachePf) return g_spCacheRec;
    auto it = g_pfs->find((uintptr_t)pf);
    if (it == g_pfs->end()) return nullptr;
    g_spCachePf = pf; g_spCacheRec = &it->second; return g_spCacheRec;
}
static void sp_resolve_locked(PfRec& r, int cls) {         // g_pfLock held
    SpTarget& t = r.sp; if (!t.active) return;
    SpAgg& a = g_sp[t.trig][cls]; a.n++; a.closed += t.closed; a.batch += t.batch; a.lostMs += t.lostMs;
    t.active = false; if (g_spActive) g_spActive--;
}
static bool sp_start_seh(SpTarget& t, const SpSeg& s, uint64_t pf, uint64_t closed, double lostMs, uint8_t trig) {
    __try { spc_start(t, s, pf, closed, lostMs, trig); return true; } __except (EXCEPTION_EXECUTE_HANDLER) { t = SpTarget(); return false; }
}
static int sp_before_pop_seh(SpSeg& s, SpTarget& t, uint64_t pf, uint32_t steps) {
    __try { return spc_before_pop(s, t, pf, steps); } __except (EXCEPTION_EXECUTE_HANDLER) { return SP_DIV_OPEN; }   // fault reading the heap
}
static void sp_after_pop_seh(SpSeg& s, uint64_t pf) { __try { spc_after_pop(s, pf); } __except (EXCEPTION_EXECUTE_HANDLER) {} }
static void sp_start_locked(PfRec& r, uint64_t pf, uint64_t closed, double lostMs) {   // g_pfLock held; a bbox restart that acts
    const uint8_t trig = (g_dcCall.pf == pf && sp_reason_is(g_dcCall.reason, g_spAddedReason, "added destination")) ? 0 : 1;
    if (sp_start_seh(r.sp, r.spSeg, pf, closed, lostMs, trig)) { g_spTargets++; g_spActive++; }
}
static uint64_t hk_pf_ctor(uint64_t pf, uint64_t b, uint64_t c, uint64_t d) {
    uint64_t r = g_pfCtorOrig(pf, b, c, d);
    char site[200] = "<native or stale lua>", name[96];
    TlsState& t = t_state;
    LARGE_INTEGER q; QueryPerformanceCounter(&q);
    if (t.curL && q.QuadPart - t.curLQpc < g_qpf.QuadPart / 500) lua_site_seh(t.curL, site, sizeof(site));   // < 2 ms ago
    copy_msvc_string_seh(pf + 0x20, name, sizeof(name));
    for (char* p = name; *p; p++) if (*p >= '0' && *p <= '9') *p = '#';          // group per-entity names
    char action[200] = "-";
    if (g_feat.astarLog >= 2) {                            // requesting action: first Lua frame outside the pathfinder plumbing
        if (t.curL && q.QuadPart - t.curLQpc < g_qpf.QuadPart / 500) lua_action_site_seh(t.curL, action, sizeof(action));
        else _snprintf_s(action, sizeof(action), _TRUNCATE, "%s", site);
    }
    std::string key = g_feat.astarLog >= 2 ? std::string(action) + " | " + site + " | " + name : std::string(site) + " | " + name;
    AcquireSRWLockExclusive(&g_pfLock);
    PfSite*& s = (*g_pfSites)[key];
    if (!s) { s = new PfSite(); s->key = key; s->action = action; }
    s->created++;
    PfRec rec; rec.site = s; rec.createdMs = (int64_t)ms_since_start();
    {   // a recycled address: close the old record's comparison before it is overwritten
        auto old = g_pfs->find((uintptr_t)pf);
        if (old != g_pfs->end() && old->second.sp.active) sp_resolve_locked(old->second, SP_INT_DESTROYED);
        if (old != g_pfs->end() && g_awOn) aw_end_locked(old->second);   // astar_waste_probe: drop its live key
    }
    (*g_pfs)[(uintptr_t)pf] = rec;
    if (g_spCachePf == pf) g_spCachePf = 0;
    ReleaseSRWLockExclusive(&g_pfLock);
    return r;
}
static void pf_log_dtor(uint64_t pf) {                     // pathfinder freed: close its record (astar_log; called by either dtor hook)
    AcquireSRWLockExclusive(&g_pfLock);
    auto it = g_pfs->find((uintptr_t)pf);
    if (it != g_pfs->end()) {
        PfRec& r = it->second; PfSite* s = r.site;
        s->destroyed++; s->lifeS += (ms_since_start() - r.createdMs) / 1000.0;
        if (!r.solved) { s->neverSolved++; s->wastedMs += r.workMs; }
        if (r.segWorks) pk_charge_locked(r, PK_DTOR, 0);
        if (r.sp.active) sp_resolve_locked(r, SP_INT_DESTROYED);
        if (g_awOn) aw_end_locked(r);
        g_pfs->erase(it);
    }
    if (g_spCachePf == pf) g_spCachePf = 0;
    ReleaseSRWLockExclusive(&g_pfLock);
}
static void pf_log_destroy(uint64_t pf) {                  // Lua pf:destroy() (astar_log=2 chain): charge the open segment now, not at
    AcquireSRWLockExclusive(&g_pfLock);                    // the GC free minutes later (a destroyed pathfinder never works again)
    auto it = g_pfs->find((uintptr_t)pf);
    if (it != g_pfs->end() && it->second.segWorks) pk_charge_locked(it->second, PK_DTOR, 0);
    if (it != g_pfs->end() && it->second.sp.active) sp_resolve_locked(it->second, SP_INT_DESTROYED);
    if (it != g_pfs->end() && g_awOn) aw_end_locked(it->second);
    ReleaseSRWLockExclusive(&g_pfLock);
}
static uint64_t hk_pf_dtor(uint64_t pf, uint64_t b, uint64_t c, uint64_t d) {
    pf_log_dtor(pf);
    return g_pfDtorOrig(pf, b, c, d);
}
static void pf_log_event(int kind, uint64_t pf) {          // 0 solved, 1 exhausted, 2 restart, 3 start (counted with restarts, as before)
    AcquireSRWLockExclusive(&g_pfLock);
    auto it = g_pfs->find((uintptr_t)pf);
    if (it != g_pfs->end()) {
        PfRec& r = it->second;
        if (kind == 0) { r.solved++; r.site->solved++; } else if (kind == 1) { r.exhausted++; r.site->exhausted++; }
        else { r.restarts++; r.site->restarts++; }
    }
    ReleaseSRWLockExclusive(&g_pfLock);
}
template <int KIND>   // 0 solved, 1 exhausted, 2 restart, 3 start
static uint64_t hk_pf_event(uint64_t pf, uint64_t b, uint64_t c, uint64_t d) {
    pf_log_event(KIND, pf);
    gen4_t o = KIND == 0 ? g_pfSolvedOrig : KIND == 1 ? g_pfExhaustedOrig : KIND == 2 ? g_pfRestartOrig : g_pfStartOrig;
    return o(pf, b, c, d);
}
static const Site kSitePfPop = { 0xB47F70, {0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41}, 5, "AStar::PopClosestOpenNode" };
static gen4_t g_pfPopOrig;
struct PopMark { uint64_t pf; uint32_t steps; };
static thread_local PopMark t_pop;
static uint64_t hk_pf_pop(uint64_t pf, uint64_t b, uint64_t c, uint64_t d) {   // marks "popped in this iteration" for cost-bound detection
    const uint32_t steps = *(uint32_t*)(pf + 0x144);
    t_pop.pf = pf; t_pop.steps = steps;
    if (g_astarBook) {                                     // astar_log_book: the search goes on after an outcome in this slice
        AsSlice& s = t_asSlice;
        if (s.active && s.pf == pf && s.lastKind >= 0 && !s.hDepth) s.popAfter = true;
    }
    if (!g_spOn && !g_awOn) return g_pfPopOrig(pf, b, c, d);
    PfRec* r = sp_rec(pf);                                 // astar_skip_probe: segment pop count / hash, comparison point
    if (r) {
        const int cls = sp_before_pop_seh(r->spSeg, r->sp, pf, steps);   // (segment start = steps did not increase)
        if (cls >= 0) { AcquireSRWLockExclusive(&g_pfLock); sp_resolve_locked(*r, cls); ReleaseSRWLockExclusive(&g_pfLock); }
        if (g_awOn) aw_before_pop(*r, pf);                 // astar_waste_probe: segment key, checkpoints, repeat comparison
    }
    const uint64_t ret = g_pfPopOrig(pf, b, c, d);
    if (r) sp_after_pop_seh(r->spSeg, pf);                 // the popped node (pf+0x2D8) joins the segment hash
    return ret;
}
static int pf_outcome(uint64_t pf, int kind) {            // returns the final kind (ended -> cancelled)
    const int64_t part = as_slice_part(pf);                // astar_log_book: this slice's search work up to the outcome
    uint64_t closed = *(uint64_t*)(pf + 0x1F0);
    bool probe = kind == PK_SOLVED || kind == PK_UNREACH || kind == PK_NOSEED || kind == PK_COSTBOUND || kind == PK_MANAGED || kind == PK_MAXSTEPS;
    PfProbe pr = {};
    if (probe) pf_probe_seh(pf, true, &pr);
    int edges = 0, changes = 0, rootC = -3, goalC = -3;
    if (kind == PK_SOLVED) pf_path_colors_seh(pf, &edges, &changes, &rootC, &goalC);
    int64_t now = (int64_t)ms_since_start(), epoch = g_topoWakeCalls;
    const uint32_t awSig = (g_awOn && kind == PK_ENDED) ? aw_cancel_sig() : 0;   // astar_waste_probe: who removed the last destination
    AcquireSRWLockExclusive(&g_pfLock);
    auto it = g_pfs->find((uintptr_t)pf);
    double seg = 0;
    if (it != g_pfs->end()) {
        PfRec& r = it->second;
        if (r.sp.active)                                   // astar_skip_probe: the fresh search ended before pop N+1
            sp_resolve_locked(r, kind == PK_SOLVED ? SP_END_SOLVED : kind == PK_ENDED ? SP_INT_DST : SP_END_EXHAUSTED);
        if (part) pk_part_locked(r, kind == PK_ENDED ? PK_CANCELLED : kind, part);   // (search work since the solve: a cancel)
        if (kind == PK_ENDED && !(r.lastKind == PK_SOLVED && r.segWorks == 0)) kind = PK_CANCELLED;
        if (kind == PK_SOLVED) { r.solved++; r.site->solved++; }
        else if (kind != PK_ENDED && kind != PK_CANCELLED) { r.exhausted++; r.site->exhausted++; }
        seg = pk_charge_locked(r, kind, closed);
        if (g_awOn) aw_outcome_locked(r, pf, kind, seg, closed, awSig);
    } else { g_pk[kind].n++; g_pk[kind].closed += closed; }
    PkAgg& a = g_pk[kind];
    if (probe) {
        a.tv[pr.tv]++;
        if (pr.key) {
            RepEnt& e = (*g_rep)[pr.key];
            if (e.tMs && e.kind == kind) {
                int64_t dt = now - e.tMs;
                if (dt <= 5000) { a.rep5++; a.rep5Ms += seg; if (e.epoch == epoch) a.rep5SameEpoch++; }
                if (dt <= 30000) { a.rep30++; a.rep30Ms += seg; }
            }
            e.tMs = now; e.epoch = epoch; e.kind = kind;
            if (g_rep->size() > 400000) {                  // prune entries older than a minute
                for (auto i = g_rep->begin(); i != g_rep->end();) if (now - i->second.tMs > 60000) i = g_rep->erase(i); else ++i;
            }
        }
    }
    if (kind == PK_SOLVED) {
        g_pathsChecked++; g_pathEdges += edges; g_pathColorChanges += changes;
        if (changes) g_pathsWithChange++;
        if (rootC >= 0 && goalC >= 0 && rootC != goalC) g_pathRootGoalDiff++;
    }
    ReleaseSRWLockExclusive(&g_pfLock);
    if (kind == PK_SOLVED && (pr.tv == TV_DISCONNECTED || changes) && InterlockedIncrement(&g_tvLogged) <= 40)
        logf("A* SOLVED BUT TOPOLOGY SAYS NO: pf %p src (%d,%d,%d) verdict %s, path edges %d color changes %d root %d goal %d, last topology change %.1f s ago",
             (void*)pf, pr.src[0], pr.src[1], pr.src[2], kTvName[pr.tv], edges, changes, rootC, goalC, (now - g_topoLastMs) / 1000.0);
    if (probe && InterlockedIncrement(&g_pathLogged) <= 12)
        logf("A* outcome sample: pf %p kind %s src (%d,%d,%d) dsts %d verdict %s closed %llu", (void*)pf, kPkName[kind], pr.src[0], pr.src[1], pr.src[2],
             pr.dsts, kTvName[pr.tv], (unsigned long long)closed);
    return kind;
}
static uint64_t hk_pf_solved(uint64_t pf, uint64_t pts, uint64_t grp, uint64_t d) {
    AsHandlerScope h(pf, pf_outcome(pf, PK_SOLVED));       // astar_log_book: times the handler (no-op otherwise)
    return g_pfSolvedOrig(pf, pts, grp, d);
}
static uint64_t hk_pf_exhausted(uint64_t pf, uint64_t b, uint64_t c, uint64_t d) {
    int final = -1;
    if (*(uint8_t*)(pf + 0x138) == 0) {                    // already exhausted: the original returns at once
        uint64_t ret = (uint64_t)_ReturnAddress() - g_engBase;
        int kind;
        if (ret == kRetExhRemoveDst) kind = PK_ENDED;
        else if (ret == kRetExhStepManaged) kind = PK_MANAGED;
        else if (ret == kRetExhStepLoop) {
            uint32_t steps = *(uint32_t*)(pf + 0x144), maxSteps = *(uint32_t*)(pf + 0x140);
            PopMark& pm = t_pop;
            if (pm.pf == pf && pm.steps == steps) kind = PK_COSTBOUND;
            else if (maxSteps < steps) kind = PK_MAXSTEPS;
            else if (*(uint64_t*)(pf + 0x1F0) == 0) kind = PK_NOSEED;
            else kind = PK_UNREACH;
            pm.pf = 0;
        } else kind = PK_OTHER;
        final = pf_outcome(pf, kind);
    }
    AsHandlerScope h(pf, final);                           // astar_log_book: times the handler (no-op otherwise)
    return g_pfExhaustedOrig(pf, b, c, d);
}
static uint64_t hk_pf_restart(uint64_t pf, uint64_t b, uint64_t reason, uint64_t d) {
    bool acts = *(uint8_t*)(pf + 0x14E) && !*(uint8_t*)(pf + 0x14D);
    uint64_t closed = *(uint64_t*)(pf + 0x1F0);
    if (acts && t_pop.pf == pf) t_pop.pf = 0;              // RestartSearch resets steps to 0: no stale pop mark across segments
    int64_t part = 0;
    if (acts && g_astarBook) {                             // astar_log_book: the thrown-away search's work up to now in this slice
        part = as_slice_part(pf);
        AsSlice& s = t_asSlice;
        if (s.active && s.pf == pf && !s.hDepth) s.lastKind = -1;   // a new search starts: the rest of the slice is its work
    }
    AcquireSRWLockExclusive(&g_pfLock);
    RsAgg& a = (*g_rs)[reason];
    if (acts) { a.acted++; a.closed += closed; } else a.noop++;
    auto it = g_pfs->find((uintptr_t)pf);
    if (it != g_pfs->end()) {
        PfRec& r = it->second; r.restarts++; r.site->restarts++;
        if (acts) {
            a.prev[r.lastKind < 0 ? PK_N : r.lastKind]++;
            if (part) pk_part_locked(r, PK_RESTART, part);
            const double lost = pk_charge_locked(r, PK_RESTART, closed); a.lostMs += lost;
            if (g_spOn) {                                  // astar_skip_probe: any acting restart ends a running comparison;
                if (r.sp.active) sp_resolve_locked(r, SP_INT_RESTART);   // a bbox restart starts a new one (before ClearNodes)
                if (sp_reason_is(reason, g_spBboxReason, "dst inside closed bounding box changed")) {
                    g_spBboxActs++; sp_start_locked(r, pf, closed, lost);
                    if (g_dcCall.pf == pf) g_dcCall.lostMs += lost;   // charged to the notification that caused it
                }
            }
        }
    }
    ReleaseSRWLockExclusive(&g_pfLock);
    return g_pfRestartOrig(pf, b, reason, d);
}
// astar_skip_probe: OnDstChanged(pf, dst, const char* reason) 0xB477C0 - add_destination 0xB39070 passes "added destination",
// the destination trace lambdas 0xB53220 / 0xB53250 their own reason. Counts calls per reason and engine state (the
// function's own early-outs: restart pending +0x14D, exhausted +0x138, closed map empty +0x1F0), and whether the call
// restarted the search; a change on a search under comparison joins the batch before its reseed, ends it after.
static const Site kSiteDstChanged = { 0xB477C0, {0x48,0x89,0x54,0x24,0x10,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}, 5, "AStar::OnDstChanged (skip probe)" };
static gen4_t g_dstChangedOrig;
static uint64_t hk_dst_changed(uint64_t pf, uint64_t dst, uint64_t reason, uint64_t d) {
    const DcCall save = g_dcCall;                          // (nested calls: restore the outer one afterwards)
    g_dcCall = DcCall{ pf, reason, 0.0 };
    const uint8_t pending = *(uint8_t*)(pf + 0x14D), exh = *(uint8_t*)(pf + 0x138);
    const uint64_t closed = *(uint64_t*)(pf + 0x1F0), actsBefore = g_spBboxActs;
    // astar_skip_probe=2: the region as the engine is about to test it (the trace rebuilt it already), vs the baseline
    const int rcCls = g_rcOn ? spc_rc_classify(g_rcTab, dst, rc_region_hash_seh(dst), sp_reason_is(reason, g_spAddedReason, "added destination")) : -1;
    bool ended = false;
    AcquireSRWLockExclusive(&g_pfLock);
    if (PfRec* r = sp_rec(pf)) {
        if (r->sp.active) { if (r->sp.seeded) { sp_resolve_locked(*r, SP_INT_DST); ended = true; } else r->sp.batch++; }
    }
    ReleaseSRWLockExclusive(&g_pfLock);
    const uint64_t ret = g_dstChangedOrig(pf, dst, reason, d);
    AcquireSRWLockExclusive(&g_pfLock);
    DcAgg& a = (*g_dc)[reason];
    a.calls++;
    if (pending) a.pending++; else if (exh) a.exhausted++; else if (!closed) a.notStarted++; else a.eligible++;
    if (g_spBboxActs != actsBefore) a.restarted++;
    if (ended) a.endedTarget++;
    if (rcCls >= 0) {
        RcAgg& ra = (*g_rc)[reason].a[rcCls];
        ra.calls++; if (!pending && !exh && closed) ra.eligible++;
        if (g_spBboxActs != actsBefore) ra.restarted++;
        ra.lostMs += g_dcCall.lostMs;
    }
    ReleaseSRWLockExclusive(&g_pfLock);
    g_dcCall = save;
    return ret;
}

// ---- Cube<double,3> -> Cube<int,3> (cube_round_fix; 0x34ECC0). Native profile (run 20261117_153240, 200 save): 5.3 % of all
//      server-thread samples are inside this conversion (6 CRT floor/ceil calls), called on every step of the region point
//      iterator 0x36C420, which the destination region rebuild 0xBA67A0 walks point by point. Same result for every input:
//      floor / ceil with SSE4.1 roundpd/roundsd (IEEE floor/ceil; NaN stays NaN, -0.0 stays -0.0), then the same truncating
//      32-bit conversion as the original's cvttsd2si (cvttpd2dq: 0x80000000 for NaN / out of range). The tag at +0x18 is
//      copied first like the original. Mode 2 runs the original too and compares every call. Installed only with SSE4.1.
static const Site kSiteCubeRound = { 0x34ECC0, {0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x20,0xC7,0x41,0x18,0x00,0x00,0x00}, 5, "Cube<double,3>::ToInt" };
typedef int* (*cuberound_t)(int*, const double*);
static cuberound_t g_cubeRoundOrig;
static volatile LONG64 g_cubeVerified, g_cubeMismatch;
static inline void cube_round_fast(int* out, const double* in) {
    __m128d lo = _mm_floor_pd(_mm_loadu_pd(in));                                  // min x, min y
    __m128d z0 = _mm_floor_sd(_mm_setzero_pd(), _mm_load_sd(in + 2));            // min z
    __m128d x1 = _mm_ceil_sd(_mm_setzero_pd(), _mm_load_sd(in + 3));             // max x
    __m128d hi = _mm_ceil_pd(_mm_loadu_pd(in + 4));                               // max y, max z
    __m128i a = _mm_cvttpd_epi32(lo), b = _mm_cvttpd_epi32(hi);
    out[0] = _mm_cvtsi128_si32(a); out[1] = _mm_extract_epi32(a, 1);
    out[2] = _mm_cvttsd_si32(z0);  out[3] = _mm_cvttsd_si32(x1);
    out[4] = _mm_cvtsi128_si32(b); out[5] = _mm_extract_epi32(b, 1);
}
static int* hk_cube_round(int* out, const double* in) {
    if (g_feat.abSeconds && g_feat.abCube && !g_abMode) return g_cubeRoundOrig(out, in);   // in-run A/B "off" period
    if (g_feat.cubeRound >= 2) {
        int ref[7], mine[7];
        g_cubeRoundOrig(ref, in);
        mine[6] = *(const int*)(in + 6);
        cube_round_fast(mine, in);
        InterlockedIncrement64(&g_cubeVerified);
        if (memcmp(ref, mine, sizeof(ref)) && InterlockedIncrement64(&g_cubeMismatch) <= 20)
            logf("cube rounding MISMATCH: in (%.17g %.17g %.17g | %.17g %.17g %.17g) engine (%d %d %d | %d %d %d) ours (%d %d %d | %d %d %d)",
                 in[0], in[1], in[2], in[3], in[4], in[5], ref[0], ref[1], ref[2], ref[3], ref[4], ref[5], mine[0], mine[1], mine[2], mine[3], mine[4], mine[5]);
        memcpy(out, ref, sizeof(ref));                     // verify mode keeps the engine's result
        return out;
    }
    out[6] = *(const int*)(in + 6);
    cube_round_fast(out, in);
    return out;
}

// ---- Region point iteration in the destination filter (region_iter_fix; 0x65DAF0 + 0x36C420). The filter ("clipping
//      non-standable region out of world space adjacent", called by the destination region rebuild 0xBA67A0) walks the
//      destination region point by point with the csg point iterator. Each step of that iterator (0x36C420) checks that the
//      new point is in no EARLIER cube of the region (unique points) by converting every earlier Cube<double,3> to int again
//      (0x34ECC0, 6 CRT floor/ceil) and testing contains: points x cubes conversions per walk. Native profile: the iterator
//      is 12.8 % of the server thread, all of it under 0xBA67A0.
//      Fix: while the filter runs (thread-local, only for the region the filter got), the iterator steps from int cubes
//      converted once per filter call with the engine's own conversion, and the unique-point test only checks the earlier
//      cubes that can contain a point of the current cube. Same step order (z, then x, then y, then the next cube), same
//      points, same iterator state after every step, so the filter makes the same calls in the same order. Anything else
//      (finished / out-of-range iterator, other regions, other callers, more than RI_MAXN cubes) runs the engine's step.
//      Mode 2 runs the engine's step too and compares the whole iterator after every step (the engine's state is kept).
static const Site kSiteDstFilter = { 0x65DAF0, {0x48,0x8B,0xC4,0x48,0x89,0x50,0x10,0x56,0x57,0x41,0x56,0x48,0x81,0xEC,0xF0,0x00}, 7, "NavGrid dst filter (clip non-standable)" };
static const Site kSiteRegIterInc = { 0x36C420, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24}, 6, "Region3 point iterator ++" };
typedef void (*dstfilter_t)(void* navgrid, void* moverSp, void* region);
typedef void (*regiterinc_t)(void* it);
static dstfilter_t g_dstFilterOrig;
static regiterinc_t g_regIterIncOrig;
struct RegIt { uint8_t finished; uint8_t pad_[3]; uint32_t cube; const uint8_t* region; int c[7]; int pos[3]; };   // csg point iterator, 0x38
static_assert(sizeof(RegIt) == 0x38, "RegIt layout");
static const uint32_t RI_MAXN = 1024;
struct RiCtx {
    const uint8_t* region = nullptr;                   // the filter's region (Region<double,3>: +8 begin, +0x10 end, cubes of 0x38)
    const uint8_t* begin = nullptr;
    uint32_t n = 0;
    int cubes[RI_MAXN][7];                             // Cube<int,3> incl. tag, exactly as 0x34ECC0 returns it
    uint32_t relStart[RI_MAXN + 1];                    // earlier cubes that can hold a point of cube k: rel[relStart[k] .. relStart[k+1])
    std::vector<uint16_t> rel;
};
static thread_local RiCtx* t_ri;                       // set only while the filter runs on this thread
static thread_local RiCtx* t_riBuf;
static volatile LONG64 g_riFilters, g_riBig, g_riSteps, g_riOther, g_riVerified, g_riMismatch;
static inline bool ri_contains(const int* b, const int* p) {
    return b[0] <= p[0] && p[0] < b[3] && b[1] <= p[1] && p[1] < b[4] && b[2] <= p[2] && p[2] < b[5];
}
static void ri_step(RegIt* it, const RiCtx& c) {     // = 0x36C420 for a valid, unfinished iterator over c.region
    for (;;) {
        if (++it->pos[2] < it->c[5]) goto check;
        it->pos[2] = it->c[2];
        if (++it->pos[0] < it->c[3]) goto check;
        it->pos[2] = it->c[2]; it->pos[0] = it->c[0];
        if (++it->pos[1] < it->c[4]) goto check;
        if (++it->cube >= c.n) { it->finished = 1; return; }
        memcpy(it->c, c.cubes[it->cube], sizeof(it->c));
        it->pos[0] = it->c[0]; it->pos[1] = it->c[1]; it->pos[2] = it->c[2];
    check:
        if (it->cube == 0) return;
        {
            bool dup = false;
            const uint16_t* r = c.rel.data();
            for (uint32_t j = c.relStart[it->cube], e = c.relStart[it->cube + 1]; j < e; j++)
                if (ri_contains(c.cubes[r[j]], it->pos)) { dup = true; break; }
            if (!dup) return;
        }
    }
}
static void hk_regiter_inc(void* p) {
    RegIt* it = (RegIt*)p;
    RiCtx* c = t_ri;
    if (!c || it->region != c->region || it->finished || it->cube >= c->n ||
        *(const uint8_t* const*)(c->region + 8) != c->begin ||
        (uint64_t)(*(const uint8_t* const*)(c->region + 0x10) - c->begin) != (uint64_t)c->n * 0x38) {
        InterlockedIncrement64(&g_riOther);
        g_regIterIncOrig(p);
        return;
    }
    InterlockedIncrement64(&g_riSteps);
    if (g_feat.regionIter >= 2) {
        RegIt mine = *it;
        g_regIterIncOrig(p);
        ri_step(&mine, *c);
        InterlockedIncrement64(&g_riVerified);
        if (memcmp(&mine, it, sizeof(RegIt)) && InterlockedIncrement64(&g_riMismatch) <= 20)
            logf("region iterator MISMATCH: engine fin %d cube %u pos (%d %d %d) ours fin %d cube %u pos (%d %d %d), %u cubes",
                 it->finished, it->cube, it->pos[0], it->pos[1], it->pos[2], mine.finished, mine.cube, mine.pos[0], mine.pos[1], mine.pos[2], c->n);
        return;                                        // verify mode keeps the engine's state
    }
    ri_step(it, *c);
}
static void ri_filter(void* navgrid, void* moverSp, void* region) {
    if ((g_feat.abSeconds && g_feat.abRegIter && !g_abMode) || t_ri) { g_dstFilterOrig(navgrid, moverSp, region); return; }
    const uint8_t* rg = (const uint8_t*)region;
    const uint8_t* b = *(const uint8_t* const*)(rg + 8);
    const uint8_t* e = *(const uint8_t* const*)(rg + 0x10);
    uint64_t n = b && e > b ? (uint64_t)(e - b) / 0x38 : 0;
    InterlockedIncrement64(&g_riFilters);
    if (n == 0 || n > RI_MAXN) { if (n) InterlockedIncrement64(&g_riBig); g_dstFilterOrig(navgrid, moverSp, region); return; }
    RiCtx* c = t_riBuf;
    if (!c) { c = new (std::nothrow) RiCtx(); if (!c) { g_dstFilterOrig(navgrid, moverSp, region); return; } t_riBuf = c; }
    c->region = rg; c->begin = b; c->n = (uint32_t)n;
    cuberound_t conv = (cuberound_t)(g_engBase + kSiteCubeRound.rva);   // what the engine's iterator calls (incl. cube_round_fix if on)
    c->rel.clear();
    for (uint32_t k = 0; k < c->n; k++) {
        int* q = c->cubes[k];
        conv(q, (const double*)(b + (size_t)k * 0x38));
        int vmax[3] = { q[3] > q[0] ? q[3] : q[0] + 1, q[4] > q[1] ? q[4] : q[1] + 1, q[5] > q[2] ? q[5] : q[2] + 1 };   // points the iterator visits
        c->relStart[k] = (uint32_t)c->rel.size();
        for (uint32_t i = 0; i < k; i++) {
            const int* o = c->cubes[i];
            if (o[0] < vmax[0] && o[3] > q[0] && o[1] < vmax[1] && o[4] > q[1] && o[2] < vmax[2] && o[5] > q[2]) c->rel.push_back((uint16_t)i);
        }
    }
    c->relStart[c->n] = (uint32_t)c->rel.size();
    struct Scope { Scope(RiCtx* x) { t_ri = x; } ~Scope() { t_ri = nullptr; } } scope(c);   // cleared on unwind too
    g_dstFilterOrig(navgrid, moverSp, region);
}

// ---- Destination-region memo (dst_share=1; 2 = + verify every hit). docs\roadmap.md section 4, BA67A0 item.
//      Every pathfinder destination clips its entity's adjacent region with the nav filter 0x65DAF0(grid, mover sp by
//      value, Region3d&) - at construction (AddDestination B39070 -> ctor BA3AD0 -> StartTracking BA87A0 -> BA67A0) and on
//      "adjacent region changed" (BA5ED0 -> BA67A0). The filter drops every point that is outside the grid bounds
//      (grid+0x348), blocked (653DB0) or not standable (656430), and subtracts them (Region::subtract_region). Both tests
//      are pure functions of the point and ONE tile's TileData bitset: blocked = tile(p) bits +0x18, standable = tile(p - D)
//      bits +0x18 or +0x418, D = the int3 at 0x23F3598; tile address = p >> 4 (0x361450), tile lookup 0x6531B0 (find, no
//      create; 0 outside the grid's tile bounds), then Touch + create TileData if missing (67CD10) and the lazy bitset update
//      (6739C0 bit 0 / 673890 bit 2 of td+8; an update that ran bumps td+0xC from the global counter 0x26281B8). The mover is
//      not read (only released). Many pathfinders clip the same region (82 % repeats in the probe). Memo per (grid, input
//      region bytes): the result plus, for every tile the filter can read (tiles of every visited point and of point - D),
//      the GridTile, its TileData, version and dirty flags right after the filter ran. A hit needs the same grid bounds and
//      every recorded tile unchanged (same GridTile, same TileData, same version, same dirty flags): the original would read
//      the same bits and produce the same region (tiles it never read can only differ where its answers do not depend on
//      them). Hit: assign the stored result (Region operator= 0xBA4D50: churn, tag, cubes, read-only flag), stamp the
//      recorded tiles' LRU clock like Touch, release the mover shared_ptr like the original. Server thread only.
static const uint32_t kRvaRegionAssign = 0xBA4D50, kRvaDsFindTile = 0x6531B0, kRvaStandDelta = 0x23F3598;
typedef void* (*regassign_t)(void* dst, const void* src);
typedef uint64_t (*findtile_t)(void* grid, const int32_t* addr);
// Tiles per entry are unbounded up to DS_MAXT: a tile in the record holds at least one visited point (or one standable
// query point below one), so validating them costs at most what the filter's own per-point lookups cost.
static const uint32_t DS_SLOTS = 8192, DS_MAXT = 4096, DS_MAXCUBES = 4096;
struct DsTile { uint64_t t, td; int32_t addr[3]; int32_t ver; uint32_t flags; };
struct DsSlot {
    uint8_t in[0x30];                                  // Region<double,3> (engine-owned vector): the filter's input (offset 0: 8-aligned)
    uint8_t out[0x30];                                 // ... and its result (offset 0x30)
    uint64_t hash, grid; int32_t bounds[7]; uint32_t ncubes, ntiles, tcap; bool used;
    DsTile* tiles;                                     // malloc'd, grows to the largest record this slot held
};
static_assert(offsetof(DsSlot, in) == 0 && offsetof(DsSlot, out) == 0x30 && alignof(DsSlot) == 8, "DsSlot layout");
static DsSlot* g_ds;
static volatile LONG64 g_dsCalls, g_dsHits, g_dsNoEntry, g_dsTileChanged, g_dsStored, g_dsNoStore, g_dsVerified, g_dsMismatch, g_dsOff;
static volatile LONG64 g_dsEmpty, g_dsBig, g_dsManyTiles, g_dsTilesStored;
static std::vector<DsTile>* g_dsScratch;               // server thread only
static bool g_dsDeltaLogged;
static void dst_filter_inner(void* navgrid, void* moverSp, void* region) {
    if (g_regIterIncOrig) ri_filter(navgrid, moverSp, region); else g_dstFilterOrig(navgrid, moverSp, region);
}
static inline uint64_t ds_hash(uint64_t grid, const uint8_t* rg, uint32_t n) {
    uint64_t h = grid * 0x9E3779B97F4A7C15ull ^ *(const uint64_t*)rg;
    const uint64_t* w = *(const uint64_t* const*)(rg + 8);
    for (size_t i = 0, m = (size_t)n * 7; i < m; i++) { h ^= w[i]; h *= 0xFF51AFD7ED558CCDull; h ^= h >> 29; }
    return h;
}
static inline bool ds_region_eq(const uint8_t* a, const uint8_t* b, uint32_t n) {   // header (churn, tag), read-only flag, cubes
    if (*(const uint64_t*)a != *(const uint64_t*)b || a[0x28] != b[0x28]) return false;
    const uint8_t* ab = *(const uint8_t* const*)(a + 8); const uint8_t* ae = *(const uint8_t* const*)(a + 0x10);
    const uint8_t* bb = *(const uint8_t* const*)(b + 8); const uint8_t* be = *(const uint8_t* const*)(b + 0x10);
    if (ae - ab != (ptrdiff_t)n * 0x38 || be - bb != (ptrdiff_t)n * 0x38) return false;
    return n == 0 || memcmp(ab, bb, (size_t)n * 0x38) == 0;
}
static inline uint32_t ds_ncubes(const uint8_t* rg) {
    const uint8_t* b = *(const uint8_t* const*)(rg + 8); const uint8_t* e = *(const uint8_t* const*)(rg + 0x10);
    return b && e > b ? (uint32_t)((e - b) / 0x38) : 0;
}
static inline void ds_tile_state(void* grid, const int32_t* addr, uint64_t& t, uint64_t& td, int32_t& ver, uint32_t& flags) {
    t = ((findtile_t)(g_engBase + kRvaDsFindTile))(grid, addr);
    td = t ? *(const uint64_t*)(t + 0x68) : 0;
    ver = td ? *(const int32_t*)(td + 0xC) : 0;
    flags = td ? (*(const uint32_t*)(td + 8) & 5) : 0;
}
static void ds_release_sp(void* sp) {                  // what the filter does with its by-value shared_ptr<Entity>
    uint8_t* cb = *(uint8_t**)((uint8_t*)sp + 8);
    if (!cb) return;
    if (_InterlockedExchangeAdd((volatile long*)(cb + 8), -1) == 1) {
        void** vt = *(void***)cb;
        ((void (*)(void*))vt[0])(cb);
        if (_InterlockedExchangeAdd((volatile long*)(cb + 0xC), -1) == 1) ((void (*)(void*))vt[1])(cb);
    }
}
// record the tiles the filter can read for region rg (its input), after the filter ran; false = too many tiles
static bool ds_record_tiles(void* grid, const uint8_t* rg, uint32_t n, DsSlot& s) {
    const int32_t* D = (const int32_t*)(g_engBase + kRvaStandDelta);
    if (!g_dsDeltaLogged) { g_dsDeltaLogged = true; logf("destination-region memo: standable offset D = (%d %d %d)", D[0], D[1], D[2]); }
    cuberound_t conv = (cuberound_t)(g_engBase + kSiteCubeRound.rva);
    const uint8_t* b = *(const uint8_t* const*)(rg + 8);
    std::vector<DsTile>& v = *g_dsScratch;
    v.clear();
    for (uint32_t k = 0; k < n; k++) {
        int q[7]; conv(q, (const double*)(b + (size_t)k * 0x38));
        int vmax[3] = { q[3] > q[0] ? q[3] : q[0] + 1, q[4] > q[1] ? q[4] : q[1] + 1, q[5] > q[2] ? q[5] : q[2] + 1 };   // points visited
        for (int pass = 0; pass < 2; pass++) {
            int o[3] = { pass ? D[0] : 0, pass ? D[1] : 0, pass ? D[2] : 0 };
            int lo[3], hi[3];
            for (int a = 0; a < 3; a++) { lo[a] = (q[a] - o[a]) >> 4; hi[a] = (vmax[a] - 1 - o[a]) >> 4; }
            if ((uint64_t)(hi[0] - lo[0] + 1) * (hi[1] - lo[1] + 1) * (hi[2] - lo[2] + 1) > DS_MAXT) return false;
            for (int ty = lo[1]; ty <= hi[1]; ty++) for (int tx = lo[0]; tx <= hi[0]; tx++) for (int tz = lo[2]; tz <= hi[2]; tz++) {
                DsTile t; t.addr[0] = tx; t.addr[1] = ty; t.addr[2] = tz;
                v.push_back(t);
            }
            if (v.size() > 4 * (size_t)DS_MAXT) return false;
        }
    }
    std::sort(v.begin(), v.end(), [](const DsTile& a, const DsTile& c) {
        return a.addr[1] != c.addr[1] ? a.addr[1] < c.addr[1] : a.addr[0] != c.addr[0] ? a.addr[0] < c.addr[0] : a.addr[2] < c.addr[2]; });
    v.erase(std::unique(v.begin(), v.end(), [](const DsTile& a, const DsTile& c) {
        return a.addr[0] == c.addr[0] && a.addr[1] == c.addr[1] && a.addr[2] == c.addr[2]; }), v.end());
    if (v.size() > DS_MAXT) return false;
    if (s.tcap < v.size()) {
        uint32_t cap = (uint32_t)v.size() < 16 ? 16 : (uint32_t)v.size();
        DsTile* p = (DsTile*)realloc(s.tiles, (size_t)cap * sizeof(DsTile));
        if (!p) return false;
        s.tiles = p; s.tcap = cap;
    }
    s.ntiles = (uint32_t)v.size();
    for (uint32_t i = 0; i < s.ntiles; i++) {
        DsTile& t = s.tiles[i];
        memcpy(t.addr, v[i].addr, sizeof(t.addr));
        ds_tile_state(grid, t.addr, t.t, t.td, t.ver, t.flags);
    }
    InterlockedAdd64(&g_dsTilesStored, s.ntiles);
    return true;
}
// D3 ds_census=1 (docs\decompile_survey.md #10, observe only; summary in engine_survey.h es_log): what a "no entry" miss
// found in its slot (empty / another key / the same hash with another region, grid or bounds), and whether the key had been
// pushed out of its slot by another key before: a shadow table of evicted hashes (32K x 8 B, only with ds_census=1).
static const uint32_t kDscShadow = 32768;
static uint64_t* g_dscShadow;
static volatile LONG64 g_dscEmpty, g_dscOther, g_dscSameHash, g_dscEvictedBefore, g_dscEvictions;
static void dsc_noentry(const DsSlot& s, uint64_t h) {   // server thread, before the miss path overwrites the slot
    if (!s.used) InterlockedIncrement64(&g_dscEmpty);
    else if (s.hash != h) InterlockedIncrement64(&g_dscOther);
    else InterlockedIncrement64(&g_dscSameHash);
    if (g_dscShadow[h & (kDscShadow - 1)] == h) InterlockedIncrement64(&g_dscEvictedBefore);
    if (s.used && s.hash != h) { g_dscShadow[s.hash & (kDscShadow - 1)] = s.hash; InterlockedIncrement64(&g_dscEvictions); }
}
static thread_local int t_dsDepth;                     // a nested filter call (none known) bypasses the memo
static void hk_dst_filter(void* navgrid, void* moverSp, void* region) {
    if (!g_ds || t_dsDepth || (g_feat.abSeconds && g_feat.abDstShare && !g_abMode)) { dst_filter_inner(navgrid, moverSp, region); return; }
    if (GetCurrentThreadId() != g_serverTid) { InterlockedIncrement64(&g_dsOff); dst_filter_inner(navgrid, moverSp, region); return; }
    struct Depth { Depth() { t_dsDepth++; } ~Depth() { t_dsDepth--; } } depth;
    uint8_t* rg = (uint8_t*)region;
    uint32_t n = ds_ncubes(rg);
    InterlockedIncrement64(&g_dsCalls);
    if (n == 0 || n > DS_MAXCUBES) { InterlockedIncrement64(&g_dsNoStore); InterlockedIncrement64(n ? &g_dsBig : &g_dsEmpty); dst_filter_inner(navgrid, moverSp, region); return; }
    uint64_t grid = (uint64_t)navgrid;
    uint64_t h = ds_hash(grid, rg, n);
    DsSlot& s = g_ds[(h >> 20) & (DS_SLOTS - 1)];
    const int32_t* bounds = (const int32_t*)(grid + 0x348);
    regassign_t assign = (regassign_t)(g_engBase + kRvaRegionAssign);
    if (s.used && s.hash == h && s.grid == grid && s.ncubes == n && !memcmp(s.bounds, bounds, sizeof(s.bounds)) && ds_region_eq(s.in, rg, n)) {
        bool valid = true;
        for (uint32_t i = 0; i < s.ntiles && valid; i++) {
            const DsTile& t = s.tiles[i];
            uint64_t ct, ctd; int32_t cver; uint32_t cfl;
            ds_tile_state(navgrid, t.addr, ct, ctd, cver, cfl);
            valid = ct == t.t && ctd == t.td && cver == t.ver && cfl == t.flags;
        }
        if (valid) {
            InterlockedIncrement64(&g_dsHits);
            if (g_feat.dstShare >= 2) {                        // verify: run the original too and keep its result
                uint64_t pre20 = *(const uint64_t*)(rg + 0x20);    // not copied by operator=: the filter must leave it alone
                dst_filter_inner(navgrid, moverSp, region);
                InterlockedIncrement64(&g_dsVerified);
                uint32_t on = ds_ncubes(rg);
                if (on != ds_ncubes(s.out) || !ds_region_eq(s.out, rg, on) || *(const uint64_t*)(rg + 0x20) != pre20) {
                    s.used = false;
                    if (InterlockedIncrement64(&g_dsMismatch) <= 20)
                        logf("destination-region memo MISMATCH: grid %p, %u input cubes, %u tiles, engine %u cubes (churn %d tag %d, +0x20 %s), memo %u cubes (churn %d tag %d)",
                             navgrid, n, s.ntiles, on, *(int32_t*)rg, *(int32_t*)(rg + 4), *(const uint64_t*)(rg + 0x20) != pre20 ? "CHANGED" : "same",
                             ds_ncubes(s.out), *(int32_t*)s.out, *(int32_t*)(s.out + 4));
                }
                return;
            }
            assign(rg, s.out);
            int32_t clk = *(int32_t*)(grid + 0x1E4) + *(int32_t*)(grid + 0x1E0);   // what Touch writes
            for (uint32_t i = 0; i < s.ntiles; i++) if (s.tiles[i].t && s.tiles[i].td) *(int32_t*)(s.tiles[i].t + 0x110) = clk;
            ds_release_sp(moverSp);
            return;
        }
        InterlockedIncrement64(&g_dsTileChanged);
    } else { InterlockedIncrement64(&g_dsNoEntry); if (g_dscShadow) dsc_noentry(s, h); }
    // miss: keep a copy of the input, run the filter, store its result and the tile states
    s.used = false;
    assign(s.in, rg);
    dst_filter_inner(navgrid, moverSp, region);
    if (!ds_record_tiles(navgrid, s.in, n, s)) { InterlockedIncrement64(&g_dsNoStore); InterlockedIncrement64(&g_dsManyTiles); return; }
    assign(s.out, rg);
    s.hash = h; s.grid = grid; s.ncubes = n; memcpy(s.bounds, bounds, sizeof(s.bounds));
    s.used = true;
    InterlockedIncrement64(&g_dsStored);
}

// ---- A* table shrink (astar_shrink=N; docs\roadmap.md section 5, A* pathfinder memory). ClearNodes 0xB3CD40 (called by
//      OnExhausted 0xB4CAB0, RestartSearch 0xB4B040 after every solution, restart 0xB4BF60) frees the entries of the closed map
//      (pf+0x1D8, Subspace* -> Node*) and the open-lookup map (pf+0x230) but keeps their bucket arrays, so every pathfinder
//      keeps the array of its largest search ever, and every later ClearNodes walks all of it. Run 20261118_012823: 167 MB
//      live at 63 min under the closed-map rehash (0xB3DD20 <- Pop 0xB47F70), +74 MB in 40 min.
//      Map layout (ctor 0xB36E20): +0x08 buckets, +0x10 bucket count (1 = the engine's static empty bucket 0x23F3360, never
//      freed), +0x18 size, +0x20 max load (float), +0x24 growth (float), +0x28 next_resize (u32, rehash policy 0x2D2510),
//      +0x30 allocator. After ClearNodes a map with more than N buckets is put back into exactly that constructed state:
//      array freed through the map's own allocator (Deallocate 0x1551AA0, size count*8+8 like the rehash), buckets = the
//      static bucket, count 1, next_resize 0. The next insert rehashes from scratch, as on a new pathfinder.
static const Site kSiteAstarClear = { 0xB3CD40, {0x4C,0x8B,0xDC,0x53,0x55,0x56,0x57,0x41,0x54,0x41,0x56,0x41,0x57,0x48,0x83,0xEC}, 5, "AStar::ClearNodes" };
static const uint32_t kRvaCDealloc = 0x1551AA0, kRvaEmptyBucket = 0x23F3360;
typedef void (*astar_clear_t)(void*, void*, void*, void*);
typedef void (*c_dealloc_t)(void* alloc, void* p, size_t bytes);
static astar_clear_t g_astarClearOrig;
static c_dealloc_t g_cDealloc;
static volatile LONG64 g_asClears, g_asShrunk[2], g_asFreed[2], g_asAbSkipped, g_asOdd;
static volatile LONG64 g_asHist[2][7];                      // bucket counts seen at ClearNodes: 1, <1K, <8K, <64K, <512K, <4M, >=4M
// closed-map shrinks by caller (0 OnExhausted 0xB4CAB0, 1 RestartSearch 0xB4B040, 2 restart 0xB4BF60, 3 other) and by how
// much of the array the search that just ended used: "busy" = closed nodes * 4 >= buckets (that pathfinder will likely
// grow it again), "stale" = the array is left over from an earlier, bigger search.
static volatile LONG64 g_asByCaller[4][3];                 // [caller][0 clears, 1 shrunk busy, 2 shrunk stale]
static inline int as_bin(uint64_t n) {
    return n <= 1 ? 0 : n < 1024 ? 1 : n < 8192 ? 2 : n < 65536 ? 3 : n < 524288 ? 4 : n < 4194304 ? 5 : 6;
}
static inline int as_caller(uintptr_t ret) {
    uintptr_t r = ret - g_engBase;
    return (r >= 0xB4CAB0 && r < 0xB4D7E0) ? 0 : (r >= 0xB4B040 && r < 0xB4BF60) ? 1 : (r >= 0xB4BF60 && r < 0xB4CAB0) ? 2 : 3;
}
static bool as_shrink_map(uint8_t* m, int which) {
    uint64_t cnt = *(uint64_t*)(m + 0x10);
    InterlockedIncrement64(&g_asHist[which][as_bin(cnt)]);
    if (cnt <= 1 || cnt <= (uint64_t)g_feat.astarShrink) return false;
    uintptr_t* buckets = *(uintptr_t**)(m + 0x08);
    void* alloc = *(void**)(m + 0x30);
    // ClearNodes leaves the map empty with zeroed buckets and the -1 sentinel after the last one (rehash 0xB3DD20)
    if (*(uint64_t*)(m + 0x18) != 0 || !buckets || !alloc || buckets[cnt] != (uintptr_t)-1 || buckets[0] != 0) { InterlockedIncrement64(&g_asOdd); return false; }
    *(uintptr_t**)(m + 0x08) = (uintptr_t*)(g_engBase + kRvaEmptyBucket);
    *(uint64_t*)(m + 0x10) = 1;
    *(uint32_t*)(m + 0x28) = 0;
    g_cDealloc(alloc, buckets, (size_t)(cnt * 8 + 8));
    InterlockedIncrement64(&g_asShrunk[which]);
    InterlockedAdd64(&g_asFreed[which], (LONG64)(cnt * 8 + 8));
    return true;
}
static void hk_astar_clear(uint8_t* pf, void* a2, void* a3, void* a4) {
    int caller = as_caller((uintptr_t)_ReturnAddress());
    uint64_t closedBefore = *(uint64_t*)(pf + 0x1F0), closedCnt = *(uint64_t*)(pf + 0x1E8);
    g_astarClearOrig(pf, a2, a3, a4);
    InterlockedIncrement64(&g_asClears);
    InterlockedIncrement64(&g_asByCaller[caller][0]);
    if (g_feat.abSeconds && g_feat.abShrink && !g_abMode) { InterlockedIncrement64(&g_asAbSkipped); return; }
    if (as_shrink_map(pf + 0x1D8, 0))                      // closed map
        InterlockedIncrement64(&g_asByCaller[caller][closedBefore * 4 >= closedCnt ? 1 : 2]);
    as_shrink_map(pf + 0x230, 1);                          // open-lookup map
}
static void as_log() {
    logf("A* table shrink (> %d buckets): %lld ClearNodes, closed maps shrunk %lld (%.1f MB freed), open-lookup maps shrunk %lld (%.1f MB freed), A/B-off skipped %lld, layout refused %lld; "
         "closed buckets seen 1/<1K/<8K/<64K/<512K/<4M/>=4M: %lld/%lld/%lld/%lld/%lld/%lld/%lld; open-lookup: %lld/%lld/%lld/%lld/%lld/%lld/%lld",
         g_feat.astarShrink, (long long)g_asClears, (long long)g_asShrunk[0], g_asFreed[0] / 1048576.0, (long long)g_asShrunk[1], g_asFreed[1] / 1048576.0,
         (long long)g_asAbSkipped, (long long)g_asOdd,
         (long long)g_asHist[0][0], (long long)g_asHist[0][1], (long long)g_asHist[0][2], (long long)g_asHist[0][3], (long long)g_asHist[0][4], (long long)g_asHist[0][5], (long long)g_asHist[0][6],
         (long long)g_asHist[1][0], (long long)g_asHist[1][1], (long long)g_asHist[1][2], (long long)g_asHist[1][3], (long long)g_asHist[1][4], (long long)g_asHist[1][5], (long long)g_asHist[1][6]);
    static const char* kCaller[4] = { "OnExhausted", "RestartSearch", "restart", "other" };
    for (int c = 0; c < 4; c++)
        if (g_asByCaller[c][0])
            logf("A* table shrink by caller %s: %lld ClearNodes, closed maps shrunk %lld busy (the search used >= 1/4 of the array) + %lld stale",
                 kCaller[c], (long long)g_asByCaller[c][0], (long long)g_asByCaller[c][1], (long long)g_asByCaller[c][2]);
}

// ---- A* pathfinder zombie probe (pf_zombie=1; docs\lua_generational_gc.md "Zombie fix (a)"). Observe only.
//      A pathfinder is freed only when Lua finalizes its luabind userdata (the holder keeps the last shared_ptr). Lua's
//      destroy() (0xE39070) = stop (0xB4FB90: enabled_=0, idle) + unregister from the entity's job scheduler; it does NOT
//      clear the destination vector (+0x280; only reset 0xB4AF30 does). Every PathFinderEntityDst keeps listening to its
//      entity ("adjacent region changed" handler 0xBA5ED0, region rebuild 0xBA67A0 + pf notify) until the pf is freed.
//      Per pathfinder: the Lua stack that created it (create_astar_path_finder; up to 6 Lua frames of the state that
//      passed the name in), destroy() time + destinations left then, handler calls/time and A* work split by the pf's
//      state at that moment: 0 active (enabled_), 1 stopped (not enabled, no destroy()), 2 destroyed (destroy() called,
//      not freed yet = the zombie window). At the destructor: freed without destroy() -> running / listening (dsts) / idle;
//      whether the release came from Lua (lua dll on the native stack: GC finalization) or native code.
//      Per site -> pf_zombie.tsv (every minute), per minute -> pf_zombie_timeline.tsv.
enum { PZS_ACTIVE, PZS_STOPPED, PZS_DESTROYED, PZS_N };
static const char* const kPzsName[PZS_N] = { "active", "stopped", "destroyed" };
struct PzSite { std::string key; uint64_t created = 0, destroyCalls = 0, destroyWithDst = 0, dstAtDestroy = 0, freed = 0, freedNative = 0;
                uint64_t freedNoDestroy[3] = {};   // running / listening (dsts left) / idle
                double lifeS = 0, destroyToFreeS = 0; uint64_t hCalls[PZS_N] = {}; double hMs[PZS_N] = {}, workMs[PZS_N] = {}; };
struct PzRec { PzSite* site = nullptr; int64_t createdMs = 0, destroyMs = -1; };
static SRWLOCK g_pzLock = SRWLOCK_INIT;
static std::unordered_map<uintptr_t, PzRec>* g_pz;
static std::unordered_map<std::string, PzSite*>* g_pzSites;
static volatile bool g_pzOn;
static uint64_t g_pzMinH[PZS_N], g_pzUnknownH; static double g_pzMinHMs[PZS_N], g_pzMinWorkMs[PZS_N], g_pzUnknownHMs;   // since the last timeline line
static uint64_t g_pzMinCreated, g_pzMinDestroyed, g_pzMinFreed, g_pzMinFreedNoDestroy;
static gen4_t g_pzCtorOrig, g_pzDtorOrig, g_pzDestroyOrig, g_pzDstHandlerOrig;
static const Site kSitePfDestroy   = { 0xE39070, {0x48,0x89,0x54,0x24,0x10,0x56,0x57,0x41,0x56,0x48,0x83,0xEC,0x60,0x48,0xC7,0x44}, 5, "AStar::destroy(lua)" };
static const Site kSiteDstAdjChanged = { 0xBA5ED0, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24}, 6, "PathFinderEntityDst::OnAdjacentRegionChanged" };
static int lua_stack_sites_seh(lua_State* L, char* out, size_t outLen, int maxFrames) {   // "file:line < file:line ...", Lua frames only
    __try {
        lua_Debug ar; size_t pos = 0; int n = 0; out[0] = 0;
        for (int level = 0; level < 24 && n < maxFrames; level++) {
            memset(&ar, 0, sizeof(ar));
            if (!p_lua_getstack(L, level, &ar)) break;
            if (!p_lua_getinfo(L, "Sl", &ar)) continue;
            if (!ar.what || (ar.what[0] != 'L' && ar.what[0] != 'm') || ar.currentline <= 0) continue;
            int w = _snprintf_s(out + pos, outLen - pos, _TRUNCATE, "%s%s:%d", n ? " < " : "", ar.short_src, ar.currentline);
            if (w < 0) break;
            pos += (size_t)w; n++;
        }
        return n;
    } __except (EXCEPTION_EXECUTE_HANDLER) { _snprintf_s(out, outLen, _TRUNCATE, "lua-stack-fault"); return 0; }
}
static inline uint64_t pf_dst_count_seh(uint64_t pf) {
    uint64_t b = peek_u64_seh(pf + 0x280), e = peek_u64_seh(pf + 0x288);
    return (e >= b && e - b < (1ull << 24)) ? (e - b) / 0x10 : 0;
}
static uint8_t peek_u8_seh(uint64_t a) { __try { return *(uint8_t*)a; } __except (EXCEPTION_EXECUTE_HANDLER) { return 0; } }
static inline int pz_state_locked(uint64_t pf, const PzRec& r) { return r.destroyMs >= 0 ? PZS_DESTROYED : peek_u8_seh(pf + 0x14E) ? PZS_ACTIVE : PZS_STOPPED; }
// ---- Destroyed-pathfinder listener fix (pf_zombie_fix=1; docs\lua_generational_gc.md "Zombie fix (a)"). Lua destroy() of
//      an A* pathfinder (0xE39070) or of an item pathfinder (0xE394B0: its own A* is the shared_ptr at ipf+0xB8) stops it
//      and unregisters its job: it never searches again. But it is freed only when Lua finalizes its userdata (with the
//      generational collector often minutes later), and until then its PathFinderEntityDst destinations keep rebuilding
//      their regions and notifying it on every change of their entity (0xBA5ED0 -> 0xBA67A0 + 0xB8F050). Item pathfinders
//      keep every candidate item as a destination: run 20261117_180654 (gen GC, 200 save) had ~5,500 such leftovers and
//      ~450k handler calls per minute on them. The fix skips that handler for destroyed pathfinders. One that Lua re-arms
//      (start, add_destination, set_source) leaves the set first and gets its entity destinations' regions rebuilt.
static SRWLOCK g_zbLock = SRWLOCK_INIT;
static std::unordered_set<uintptr_t>* g_zb;
static volatile bool g_zbOn;
static volatile LONG64 g_zbMarked, g_zbSkipped, g_zbRevived, g_zbFreed, g_zbIpfBad;
static uint64_t g_pfVtbl;                                  // AStarPathFinder vtable, learned at the first A* destroy()
static const uint32_t kRvaDstRebuildRegion = 0xBA67A0;    // PathFinderEntityDst: rebuild the destination region (handler's work)
static gen4_t g_zbStartOrig, g_zbAddDstOrig, g_zbSetSrcOrig;
static const Site kSitePfAddDst  = { 0xB39070, {0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54}, 5, "AStar::add_destination (zombie fix)" };
static const Site kSitePfSetSrc  = { 0xB4D710, {0x48,0x89,0x6C,0x24,0x18,0x56,0x48,0x83,0xEC,0x40,0x48,0x8B,0xF2,0xC7,0x44,0x24}, 5, "AStar::set_source (zombie fix)" };
static inline bool zb_has(uint64_t pf) {
    AcquireSRWLockShared(&g_zbLock); bool r = g_zb->count((uintptr_t)pf) != 0; ReleaseSRWLockShared(&g_zbLock); return r;
}
static void zb_mark(uint64_t pf) {
    AcquireSRWLockExclusive(&g_zbLock); bool ins = g_zb->insert((uintptr_t)pf).second; ReleaseSRWLockExclusive(&g_zbLock);
    if (ins) InterlockedIncrement64(&g_zbMarked);
}
static bool zb_erase(uint64_t pf) {
    AcquireSRWLockExclusive(&g_zbLock); bool er = g_zb->erase((uintptr_t)pf) != 0; ReleaseSRWLockExclusive(&g_zbLock);
    return er;
}
static void zb_refresh_dsts_seh(uint64_t pf) {             // what the skipped handler calls would have done to the regions
    __try {
        uint64_t g0 = *(uint64_t*)(pf + 0x280), g1 = *(uint64_t*)(pf + 0x288);
        for (uint64_t g = g0; g < g1; g += 0x10) {
            uint64_t gp = *(uint64_t*)g; if (!gp) continue;
            for (uint64_t dd = *(uint64_t*)(gp + 0xD8), de = *(uint64_t*)(gp + 0xE0); dd < de; dd += 0x10) {
                uint64_t dp = *(uint64_t*)dd; if (!dp || dst_region_off(dp) != 0xB0) continue;   // entity destinations only
                uint64_t ctrl = *(uint64_t*)(dp + 0x98);  // entity weak_ptr (+0x90 object, +0x98 control block): alive?
                if (!ctrl || *(volatile LONG*)(ctrl + 8) <= 0) continue;
                ((void (*)(uint64_t))(g_engBase + kRvaDstRebuildRegion))(dp);
            }
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
}
static inline void zb_revive(uint64_t pf) {
    if (g_zbOn && pf && zb_has(pf) && zb_erase(pf)) { InterlockedIncrement64(&g_zbRevived); zb_refresh_dsts_seh(pf); }
}
static uint64_t hk_zb_start(uint64_t pf, uint64_t b, uint64_t c, uint64_t d) {
    if (g_parOn) mut_pre(MK_START, pf, b);
    if (g_astarChainZb) pf_log_event(3, pf);               // astar_log=2: this hook owns the start site
    zb_revive(pf); return g_zbStartOrig(pf, b, c, d);
}
static uint64_t hk_zb_add_dst(uint64_t pf, uint64_t b, uint64_t c, uint64_t d) { if (g_parOn) mut_pre(MK_ADD_DST, pf, b); zb_revive(pf); return g_zbAddDstOrig(pf, b, c, d); }
static uint64_t hk_zb_set_src(uint64_t pf, uint64_t b, uint64_t c, uint64_t d) { zb_revive(pf); return g_zbSetSrcOrig(pf, b, c, d); }
static uint64_t hk_pz_ctor(uint64_t pf, uint64_t b, uint64_t c, uint64_t d) {
    uint64_t r = g_pzCtorOrig(pf, b, c, d);
    char site[420] = "<native or stale lua>";
    TlsState& t = t_state;
    LARGE_INTEGER q; QueryPerformanceCounter(&q);
    if (t.curL && q.QuadPart - t.curLQpc < g_qpf.QuadPart / 500) lua_stack_sites_seh(t.curL, site, sizeof(site), 6);   // name passed < 2 ms ago
    std::string key(site);
    AcquireSRWLockExclusive(&g_pzLock);
    PzSite*& s = (*g_pzSites)[key];
    if (!s) { s = new PzSite(); s->key = key; }
    s->created++; g_pzMinCreated++;
    PzRec rec; rec.site = s; rec.createdMs = (int64_t)ms_since_start();
    (*g_pz)[(uintptr_t)pf] = rec;
    ReleaseSRWLockExclusive(&g_pzLock);
    return r;
}
static uint64_t hk_pz_dtor(uint64_t pf, uint64_t b, uint64_t c, uint64_t d) {
    if (g_astarChainZb) pf_log_dtor(pf);                   // astar_log=2: this hook owns the dtor site
    if (g_zbOn && zb_erase(pf)) InterlockedIncrement64(&g_zbFreed);   // zombie fix: the address may be reused after this
    if (!g_pzOn) return g_pzDtorOrig(pf, b, c, d);
    static uintptr_t luaLo, luaHi;
    if (!luaLo) { MODULEINFO mi = {}; HMODULE lm = GetModuleHandleW(L"lua-5.1.5.dll"); if (lm && GetModuleInformation(GetCurrentProcess(), lm, &mi, sizeof(mi))) { luaLo = (uintptr_t)mi.lpBaseOfDll; luaHi = luaLo + mi.SizeOfImage; } }
    void* fr[48]; USHORT n = RtlCaptureStackBackTrace(1, 48, fr, nullptr);
    bool fromLua = false; for (USHORT i = 0; i < n; i++) if ((uintptr_t)fr[i] >= luaLo && (uintptr_t)fr[i] < luaHi) { fromLua = true; break; }
    bool enabled = peek_u8_seh(pf + 0x14E) != 0; uint64_t dsts = pf_dst_count_seh(pf);
    int64_t now = (int64_t)ms_since_start();
    AcquireSRWLockExclusive(&g_pzLock);
    auto it = g_pz->find((uintptr_t)pf);
    if (it != g_pz->end()) {
        PzRec& r = it->second; PzSite* s = r.site;
        s->freed++; g_pzMinFreed++; s->lifeS += (now - r.createdMs) / 1000.0;
        if (!fromLua) s->freedNative++;
        if (r.destroyMs >= 0) s->destroyToFreeS += (now - r.destroyMs) / 1000.0;
        else { s->freedNoDestroy[enabled ? 0 : dsts ? 1 : 2]++; g_pzMinFreedNoDestroy++; }
        g_pz->erase(it);
    }
    ReleaseSRWLockExclusive(&g_pzLock);
    return g_pzDtorOrig(pf, b, c, d);
}
static uint64_t hk_pz_destroy(uint64_t self, uint64_t spp, uint64_t c, uint64_t d) {   // Lua pf:destroy(); spp = shared_ptr<AStarPathFinder>*
    if (g_parOn) mut_pre(MK_DESTROY, self, spp);           // v7: early completion (this hook owns the site the stub would use)
    uint64_t pf = peek_u64_seh(spp);
    if (pf && g_astarChainZb) pf_log_destroy(pf);          // astar_log=2: destroyed mid-search is charged at destroy()
    if (pf && g_pzOn) {
        uint64_t dsts = pf_dst_count_seh(pf);
        AcquireSRWLockExclusive(&g_pzLock);
        auto it = g_pz->find((uintptr_t)pf);
        if (it != g_pz->end()) {
            PzRec& r = it->second; PzSite* s = r.site;
            s->destroyCalls++; g_pzMinDestroyed++; s->dstAtDestroy += dsts; if (dsts) s->destroyWithDst++;
            if (r.destroyMs < 0) r.destroyMs = (int64_t)ms_since_start();
        }
        ReleaseSRWLockExclusive(&g_pzLock);
    }
    uint64_t r = g_pzDestroyOrig(self, spp, c, d);
    if (pf && g_zbOn) {                                    // zombie fix: stopped + unregistered now (Lua still holds it)
        if (!g_pfVtbl) g_pfVtbl = peek_u64_seh(pf);
        zb_mark(pf);
    }
    return r;
}
// ItemPathFinder::destroy (0xE394B0, Lua ipf:destroy(); spp = shared_ptr<ItemPathFinder>*): stop 0xB5C820 + unregister the
// job at ipf+0x10. The item pathfinder's own AStarPathFinder (made by its ctor 0xB55520 through the A* factory 0xB3D8B0)
// is the shared_ptr at ipf+0xB8 (decompile; the probe logs a field scan to confirm it).
static const Site kSiteIpfDestroy = { 0xE394B0, {0x48,0x8B,0xC4,0x48,0x89,0x50,0x10,0x56,0x57,0x41,0x56,0x48,0x83,0xEC,0x60,0x48}, 7, "ItemPathFinder::destroy(lua)" };
static gen4_t g_pzIpfDestroyOrig;
static volatile LONG64 g_pzIpfDestroys, g_pzIpfDestroyUnknown;
static volatile LONG g_pzIpfScanLogged;
static uint64_t hk_pz_ipf_destroy(uint64_t self, uint64_t spp, uint64_t c, uint64_t d) {
    uint64_t ipf = peek_u64_seh(spp);
    if (ipf && g_pz) {
        // the ItemPathFinder's own AStarPathFinder (created by its ctor 0xB55520 through the A* factory 0xB3D8B0, stored as
        // a shared_ptr, decompile: ipf+0xB8): verify by scanning the ipf for a pointer the A* ctor hook recorded
        if (InterlockedIncrement(&g_pzIpfScanLogged) <= 6) {
            char offs[200] = ""; size_t pos = 0;
            AcquireSRWLockShared(&g_pzLock);
            for (uint32_t o = 0; o < 0x200; o += 8) {
                uint64_t v = peek_u64_seh(ipf + o);
                if (v && g_pz->count((uintptr_t)v) && pos < sizeof(offs) - 16) pos += _snprintf_s(offs + pos, sizeof(offs) - pos, _TRUNCATE, " +0x%X", o);
            }
            ReleaseSRWLockShared(&g_pzLock);
            uint64_t inner = peek_u64_seh(ipf + 0xB8);
            logf("pf_zombie: ItemPathFinder %p: fields holding a known A* pathfinder:%s; +0xB8 = %p vtable rva %llX", (void*)ipf, offs[0] ? offs : " none",
                 (void*)inner, inner ? (unsigned long long)(peek_u64_seh(inner) - g_engBase) : 0ull);
        }
        uint64_t pf = peek_u64_seh(ipf + 0xB8), dsts = pf ? pf_dst_count_seh(pf) : 0;
        bool found = false;
        AcquireSRWLockExclusive(&g_pzLock);
        auto it = g_pz->find((uintptr_t)pf);
        if (it != g_pz->end()) {
            PzRec& r = it->second; PzSite* s = r.site; found = true;
            s->destroyCalls++; g_pzMinDestroyed++; s->dstAtDestroy += dsts; if (dsts) s->destroyWithDst++;
            if (r.destroyMs < 0) r.destroyMs = (int64_t)ms_since_start();
        }
        ReleaseSRWLockExclusive(&g_pzLock);
        InterlockedIncrement64(found ? &g_pzIpfDestroys : &g_pzIpfDestroyUnknown);
    }
    uint64_t r = g_pzIpfDestroyOrig(self, spp, c, d);
    if (ipf && g_zbOn) {                                   // zombie fix: its own A* (stopped and unregistered with it)
        uint64_t inner = peek_u64_seh(ipf + 0xB8);
        if (inner && g_pfVtbl && peek_u64_seh(inner) == g_pfVtbl && !peek_u8_seh(inner + 0x14E)) zb_mark(inner);
        else InterlockedIncrement64(&g_zbIpfBad);           // not recognisable as a stopped AStarPathFinder: left alone
    }
    return r;
}
static uint64_t hk_pz_dst_handler(uint64_t cap, uint64_t b, uint64_t c, uint64_t d) {   // cap = lambda capture: [0] -> object with the pf at +0x10
    uint64_t pf = peek_u64_seh(peek_u64_seh(cap) + 0x10);
    if (g_zbOn && pf && zb_has(pf)) {                      // destroyed: nobody searches with it again
        if (!peek_u8_seh(pf + 0x14E)) { InterlockedIncrement64(&g_zbSkipped); return 0; }
        zb_revive(pf);                                     // enabled again by a path we do not hook: back to normal
    }
    if (!g_pzOn) return g_pzDstHandlerOrig(cap, b, c, d);
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    uint64_t r = g_pzDstHandlerOrig(cap, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    double ms = ticks_to_ms(q1.QuadPart - q0.QuadPart);
    AcquireSRWLockExclusive(&g_pzLock);
    auto it = pf ? g_pz->find((uintptr_t)pf) : g_pz->end();
    if (it != g_pz->end()) {
        int st = pz_state_locked(pf, it->second); PzSite* s = it->second.site;
        s->hCalls[st]++; s->hMs[st] += ms; g_pzMinH[st]++; g_pzMinHMs[st] += ms;
    } else { g_pzUnknownH++; g_pzUnknownHMs += ms; }
    ReleaseSRWLockExclusive(&g_pzLock);
    return r;
}
// Destination region rebuilds (0xBA67A0, PathFinderEntityDst; dst+0x90 = destination entity weak_ptr object): how many,
// how long, and how many rebuild the same entity's region again in the same server iteration (a candidate for computing it
// once per entity per change and sharing it between the pathfinders that target it).
static const Site kSiteDstRebuild = { 0xBA67A0, {0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41}, 5, "PathFinderEntityDst::RebuildRegion" };
static gen4_t g_pzRebuildOrig;
struct PzEnt { LONG iter; uint32_t n; };
static std::unordered_map<uint64_t, PzEnt>* g_pzEnt;
static uint64_t g_pzRbCalls, g_pzRbSame, g_pzRbEnts; static double g_pzRbMs, g_pzRbSameMs;   // since the last minute line
static uint64_t hk_pz_rebuild(uint64_t dst, uint64_t b, uint64_t c, uint64_t d) {
    uint64_t ent = peek_u64_seh(dst + 0x90);
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    uint64_t r = g_pzRebuildOrig(dst, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    double ms = ticks_to_ms(q1.QuadPart - q0.QuadPart);
    LONG it = g_iterSeq;
    AcquireSRWLockExclusive(&g_pzLock);
    g_pzRbCalls++; g_pzRbMs += ms;
    if (g_pzEnt->size() > (1u << 20)) g_pzEnt->clear();
    PzEnt& e = (*g_pzEnt)[ent];
    if (e.n && e.iter == it) { g_pzRbSame++; g_pzRbSameMs += ms; }
    else { e.iter = it; g_pzRbEnts++; }
    e.n = 1;
    ReleaseSRWLockExclusive(&g_pzLock);
    return r;
}
static inline void pz_work(uint64_t pf, int64_t ticks) {   // A* Work time by state (destroyed ones should never run: unregistered)
    double ms = ticks_to_ms(ticks);
    AcquireSRWLockExclusive(&g_pzLock);
    auto it = g_pz->find((uintptr_t)pf);
    if (it != g_pz->end()) { int st = pz_state_locked(pf, it->second); it->second.site->workMs[st] += ms; g_pzMinWorkMs[st] += ms; }
    ReleaseSRWLockExclusive(&g_pzLock);
}
static void pz_work_fwd(uint64_t pf, int64_t ticks) { if (g_pzOn) pz_work(pf, ticks); }
static void pz_dump() {                                    // snapshot thread, every minute
    double tS = ms_since_start() / 1000.0;
    uint64_t live[PZS_N] = {}, liveDst[PZS_N] = {}, dstsLive[PZS_N] = {};
    std::vector<PzSite> sites;
    uint64_t mh[PZS_N], muh; double mhms[PZS_N], mwms[PZS_N], muhms; uint64_t mc, md, mf, mfnd;
    AcquireSRWLockExclusive(&g_pzLock);
    for (auto& e : *g_pz) {
        int st = pz_state_locked(e.first, e.second); uint64_t n = pf_dst_count_seh(e.first);
        live[st]++; if (n) { liveDst[st]++; dstsLive[st] += n; }
    }
    sites.reserve(g_pzSites->size());
    for (auto& e : *g_pzSites) sites.push_back(*e.second);
    memcpy(mh, g_pzMinH, sizeof(mh)); memcpy(mhms, g_pzMinHMs, sizeof(mhms)); memcpy(mwms, g_pzMinWorkMs, sizeof(mwms));
    muh = g_pzUnknownH; muhms = g_pzUnknownHMs; mc = g_pzMinCreated; md = g_pzMinDestroyed; mf = g_pzMinFreed; mfnd = g_pzMinFreedNoDestroy;
    memset(g_pzMinH, 0, sizeof(g_pzMinH)); memset(g_pzMinHMs, 0, sizeof(g_pzMinHMs)); memset(g_pzMinWorkMs, 0, sizeof(g_pzMinWorkMs));
    g_pzUnknownH = 0; g_pzUnknownHMs = 0; g_pzMinCreated = g_pzMinDestroyed = g_pzMinFreed = g_pzMinFreedNoDestroy = 0;
    uint64_t rbCalls = g_pzRbCalls, rbSame = g_pzRbSame, rbEnts = g_pzRbEnts; double rbMs = g_pzRbMs, rbSameMs = g_pzRbSameMs;
    g_pzRbCalls = g_pzRbSame = g_pzRbEnts = 0; g_pzRbMs = g_pzRbSameMs = 0;
    ReleaseSRWLockExclusive(&g_pzLock);
    if (g_pzRebuildOrig)
        logf("pf_zombie: destination region rebuilds last minute: %llu (%.0f ms), %llu entity-iterations; same entity again in the same iteration: %llu (%.0f ms)",
             (unsigned long long)rbCalls, rbMs, (unsigned long long)rbEnts, (unsigned long long)rbSame, rbSameMs);
    if (FILE* f = open_run_file(L"pf_zombie_timeline.tsv", L"a")) {
        static bool hdr;
        if (!hdr) { hdr = true; fprintf(f, "t_s\tcreated\tdestroy_calls\tfreed\tfreed_no_destroy\tlive_active\tlive_stopped\tlive_destroyed\tlive_active_w_dst\tlive_stopped_w_dst\tlive_destroyed_w_dst\tdsts_live_destroyed\th_active\th_stopped\th_destroyed\th_unknown\th_active_ms\th_stopped_ms\th_destroyed_ms\th_unknown_ms\twork_active_ms\twork_stopped_ms\twork_destroyed_ms\n"); }
        fprintf(f, "%.0f\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f\n", tS,
                (unsigned long long)mc, (unsigned long long)md, (unsigned long long)mf, (unsigned long long)mfnd,
                (unsigned long long)live[0], (unsigned long long)live[1], (unsigned long long)live[2],
                (unsigned long long)liveDst[0], (unsigned long long)liveDst[1], (unsigned long long)liveDst[2], (unsigned long long)dstsLive[2],
                (unsigned long long)mh[0], (unsigned long long)mh[1], (unsigned long long)mh[2], (unsigned long long)muh,
                mhms[0], mhms[1], mhms[2], muhms, mwms[0], mwms[1], mwms[2]);
        fclose(f);
    }
    std::sort(sites.begin(), sites.end(), [](const PzSite& a, const PzSite& b) {
        return a.hMs[PZS_DESTROYED] + a.hMs[PZS_STOPPED] + a.workMs[PZS_STOPPED] > b.hMs[PZS_DESTROYED] + b.hMs[PZS_STOPPED] + b.workMs[PZS_STOPPED]; });
    if (FILE* f = open_run_file(L"pf_zombie.tsv", L"w")) {
        fprintf(f, "# t_s %.0f  live: active %llu (w/ dst %llu), stopped %llu (w/ dst %llu), destroyed-not-freed %llu (w/ dst %llu, %llu dsts); ItemPathFinder::destroy calls matched %lld, unknown %lld\n", tS,
                (unsigned long long)live[0], (unsigned long long)liveDst[0], (unsigned long long)live[1], (unsigned long long)liveDst[1],
                (unsigned long long)live[2], (unsigned long long)liveDst[2], (unsigned long long)dstsLive[2], (long long)g_pzIpfDestroys, (long long)g_pzIpfDestroyUnknown);
        fprintf(f, "created\tdestroy_calls\tdestroy_with_dst\tdsts_at_destroy\tfreed\tfreed_native\tfreed_nodestroy_running\tfreed_nodestroy_listening\tfreed_nodestroy_idle\tavg_life_s\tavg_destroy_to_free_s\th_active\th_active_ms\th_stopped\th_stopped_ms\th_destroyed\th_destroyed_ms\twork_active_ms\twork_stopped_ms\twork_destroyed_ms\tcreating_lua_stack\n");
        for (auto& s : sites)
            fprintf(f, "%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%.1f\t%.1f\t%llu\t%.1f\t%llu\t%.1f\t%llu\t%.1f\t%.1f\t%.1f\t%.1f\t%s\n",
                    (unsigned long long)s.created, (unsigned long long)s.destroyCalls, (unsigned long long)s.destroyWithDst, (unsigned long long)s.dstAtDestroy,
                    (unsigned long long)s.freed, (unsigned long long)s.freedNative, (unsigned long long)s.freedNoDestroy[0], (unsigned long long)s.freedNoDestroy[1],
                    (unsigned long long)s.freedNoDestroy[2], s.freed ? s.lifeS / s.freed : 0.0,
                    s.freed > s.freedNoDestroy[0] + s.freedNoDestroy[1] + s.freedNoDestroy[2] ? s.destroyToFreeS / (s.freed - s.freedNoDestroy[0] - s.freedNoDestroy[1] - s.freedNoDestroy[2]) : 0.0,
                    (unsigned long long)s.hCalls[0], s.hMs[0], (unsigned long long)s.hCalls[1], s.hMs[1], (unsigned long long)s.hCalls[2], s.hMs[2],
                    s.workMs[0], s.workMs[1], s.workMs[2], s.key.c_str());
        fclose(f);
    }
}

// ---- A* read-only nav accessors (astar_ro=1; 2 = + verify 1/64). Multithreading Design v7 step 1 (docs\multithreading_design.md,
//      "Step 1 in detail"). The nav calls an A* step makes, in versions a worker thread could run because they write nothing but
//      the LRU stamp (tile+0x110 = clock of the tile's grid: the same value for the whole job phase, stored only when it
//      differs). Each answers exactly or says "needs main" (a write would be needed: tile creation, TileData allocation, a lazy
//      bitset / modifier refresh, a subspace rebuild, or a guarded door cell); here, on the server thread, "needs main" simply
//      runs the original. A* call sites only (return addresses), server thread only; needs the edge cache and modifier memo.
//      - Tile lookup without the grid's one-entry cache (+0x158..+0x168, +0x1D0/+0x1D8: pure caches, left alone): FindTile's
//        bounds (grid+0x348 -> tile cube min>>4 .. (max+15)>>4, half-open: 0x361390, 0x356E10) + a port of the sparsepp find
//        0x66D8D0 (bytes: h = sext32(x*0x466F45D ^ y*0x12740A5 ^ z*0x4F9FFB7); bucket = (h + h>>7 + h>>13 + h>>23 + h>>32) &
//        (n-1), n = table+0x48; groups of 32 slots at table+0x38 = {entries, bitmap +8, erased +0xC}; entries 0x18 B with the
//        key at +0 and GridTile* at +0x10; quadratic probing). GetOrCreateTile (0x652B00) = the same find without bounds.
//      - Cost factor 0x650B40 (once per expansion, from 0x64B040): FindTile(c>>4); none -> f = 1; else Touch (needs data) +
//        the per-cell modifier 0x675E50, which is a pure read when TileData flag 0x80 is clear (its refresher 0x676600 runs only
//        then); f = m + 1; returns copysignf(f*f*f, f).
//      - Passability 0x6496A0 (once per candidate, from AddOpenNode 0xB3B5B9): GetOrCreateTile + Touch + 0x675500, which with
//        flag 0x40 clear (guard refresher 0x6764F0) is: "has guards" byte data+0x830 clear, or guard bit (y*16+x)*16+z of
//        data+0x630 clear -> passable; a set guard bit walks the trackers (door filter, maybe Lua) -> needs main (door cell).
//      - Cross-tile visits (edge cache fills, stale-segment fallbacks) and modifier-memo misses: see ro_visit / hk_mod_near.
//      Census: hk_job's RoSliceScope + ro_event; invalid destinations erased by 0xB92530 (from 0xB442C0), the solved /
//      exhausted handlers, and std::mutex locks (CRT mtx_do_lock 0x134441C) while a slice runs.
static const Site kSiteCostFactor = { 0x650B40, {0x40,0x53,0x48,0x83,0xEC,0x50,0x48,0x8B,0xC2,0x0F,0x29,0x74,0x24,0x40,0x48,0x8B}, 6, "NavGrid::CostFactor" };
static const Site kSiteCanPass    = { 0x6496A0, {0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x40,0x49,0x8B,0xC0,0x48,0x8B,0xFA}, 5, "NavGrid::CanEntityPass" };
static const Site kSiteDstFront   = { 0xB92530, {0x48,0x89,0x5C,0x24,0x10,0x48,0x89,0x74,0x24,0x18,0x57,0x48,0x83,0xEC,0x30,0x48}, 5, "DstGroup::DropInvalidFront" };
static const Site kSiteMtxLock    = { 0x134441C, {0x48,0x89,0x5C,0x24,0x18,0x48,0x89,0x74,0x24,0x20,0x57,0x41,0x56,0x41,0x57,0x48}, 5, "CRT mtx_do_lock (census)" };
static const uint32_t kRetCostFactorAStar = 0x64B08C, kRetCanPassAStar = 0xB3B5BE, kRetDstFrontH = 0xB4462B;
static const uint32_t kRvaCellModifier = 0x675E50, kRvaSubOnBorder = 0x6716F0, kRvaSubFaceAdj = 0x670C80;
typedef float (*cost_factor_t)(uint64_t grid, const int32_t* center);
typedef float (*cell_mod_t)(uint64_t tileData, const int32_t* local);
typedef bool (*can_pass_t)(uint64_t grid, uint64_t entitySp, const int32_t* world);
static cost_factor_t g_costFactorOrig; static can_pass_t g_canPassOrig;
static gen4_t g_dstFrontOrig, g_roSolvedOrig, g_roExhaustedOrig, g_roMtxOrig;
enum RoCall { RC_COST, RC_PASS, RC_VISIT, RC_MODNEAR, RC_N };
static const char* const kRoCallName[RC_N] = { "cost factor", "passability", "cross-tile visit", "modifier near (memo miss)" };
static uint64_t g_roOk[RC_N], g_roNeed[RC_N][RO_NREASON], g_roVerified, g_roMismatch, g_roFindVerified, g_roFindMismatch;
static uint64_t g_roDstCalls, g_roDstErased, g_roSolved, g_roExhausted, g_roMutexLocks;
struct RoMtxSite { uint32_t rva; uint64_t n; };
static RoMtxSite g_roMtxSites[16]; static int g_roMtxSiteN;   // callers of mtx_do_lock inside A* slices (server thread)
static inline void ro_need(int call, int reason) { HOT(roNeed[call][reason], g_roNeed[call][reason])++; ro_event(reason); }
// v7 (astar_parallel=2): a batched A* item runs on a worker fiber (t_isWorker + t_curItem). There the accessors answer read-only
// or PARK: the fiber migrates to the main thread (T1 tail, no worker running) and the code after ro_park() - the original
// engine call - runs there. Verify modes compare with the original only off the workers.
static inline bool on_worker() { return t_isWorker && t_curItem; }
static inline bool nav_thread_ok() { return GetCurrentThreadId() == g_serverTid || on_worker(); }
static inline void ro_park(int reason) { if (on_worker()) park(reason); }
static void ro_mismatch(const char* what, const int32_t* p, double engine, double ro) {
    g_roMismatch++; g_roOff = true;
    logf("A* read-only accessors VERIFY MISMATCH (astar_ro switched off): %s at (%d,%d,%d): engine %g, read-only %g", what,
         p ? p[0] : 0, p ? p[1] : 0, p ? p[2] : 0, engine, ro);
}
static inline uint32_t ro_popc(uint32_t v) {
    v = v - ((v >> 1) & 0x55555555u); v = (v & 0x33333333u) + ((v >> 2) & 0x33333333u);
    return (((v + (v >> 4)) & 0x0F0F0F0Fu) * 0x01010101u) >> 24;
}
static uint64_t ro_find(uint64_t grid, const int32_t* a) {  // GridTile* or 0; reads the engine's hash table, writes nothing
    const uint64_t tab = grid + 0x170;
    const uint64_t n = *(const uint64_t*)(tab + 0x48), groups = *(const uint64_t*)(tab + 0x38);
    if (!n || !groups) return 0;
    const uint64_t mask = n - 1;
    const uint64_t h = (uint64_t)(int64_t)(int32_t)(((uint32_t)a[2] * 0x4F9FFB7u) ^ ((uint32_t)a[1] * 0x12740A5u) ^ ((uint32_t)a[0] * 0x466F45Du));
    uint64_t b = ((h >> 7) + (h >> 13) + h + (h >> 32) + (h >> 23)) & mask;
    for (uint64_t k = 1; k <= n; k++) {
        const uint8_t* g = (const uint8_t*)(groups + (b >> 5) * 0x18);
        const uint32_t bm = *(const uint32_t*)(g + 8), bit = 1u << (b & 31);
        if (!((*(const uint32_t*)(g + 0xC) | bm) & bit)) return 0;   // empty slot (neither used nor erased): absent
        if (bm & bit) {
            const uint8_t* e = (const uint8_t*)(*(const uint64_t*)g + (uint64_t)ro_popc(bm & (bit - 1)) * 0x18);
            if (*(const int32_t*)e == a[0] && *(const int32_t*)(e + 4) == a[1] && *(const int32_t*)(e + 8) == a[2]) return *(const uint64_t*)(e + 0x10);
        }
        b = (b + k) & mask;
    }
    return 0;
}
static inline bool ro_in_bounds(uint64_t grid, const int32_t* t) {   // FindTile's bounds test, in tile units
    const int32_t* bd = (const int32_t*)(grid + 0x348);
    for (int i = 0; i < 3; i++) if (t[i] < (bd[i] >> 4) || t[i] >= ((bd[i + 3] + 15) >> 4)) return false;
    return true;
}
static inline uint64_t ro_find_tile(uint64_t grid, const int32_t* t) {  // = FindTile 0x6531B0 (bounds + find), read-only
    if (!ro_in_bounds(grid, t)) return 0;
    uint64_t r = ro_find(grid, t);
    if (g_roMode >= 2 && (++g_roFindVerified & 1023) == 1 && !on_worker()) {   // verify the hash port against the engine's FindTile
        uint64_t e = ((uint64_t (*)(uint64_t, const int32_t*))(g_engBase + 0x6531B0))(grid, t);
        if (e != r) { g_roFindMismatch++; ro_mismatch("tile find", t, (double)e, (double)r); return e; }
    }
    return r;
}
static inline void ro_stamp(uint64_t tile) {               // Touch 0x67CD10's store, only when it differs
    const uint64_t g = *(const uint64_t*)(tile + 0x10);
    const int32_t clk = *(const int32_t*)(g + 0x1E4) + *(const int32_t*)(g + 0x1E0);
    if (*(volatile int32_t*)(tile + 0x110) != clk) *(volatile int32_t*)(tile + 0x110) = clk;
}
struct RoTdState { uint64_t d; uint32_t flags; int32_t ver; };   // "the original wrote nothing but stamps" check for verify
static inline RoTdState ro_td_state(uint64_t tile) { RoTdState s{}; if (tile) { s.d = *(uint64_t*)(tile + 0x68); if (s.d) { s.flags = *(uint32_t*)(s.d + 8); s.ver = *(int32_t*)(s.d + 0xC); } } return s; }
static inline bool ro_td_same(uint64_t tile, const RoTdState& s) { RoTdState n = ro_td_state(tile); return n.d == s.d && n.flags == s.flags && n.ver == s.ver; }

static float hk_cost_factor(uint64_t grid, const int32_t* c) {
    if ((uint64_t)_ReturnAddress() - g_engBase != kRetCostFactorAStar || !ro_on() || !nav_thread_ok()) { ro_park(MIG_TRIP); return g_costFactorOrig(grid, c); }
    const int32_t t[3] = { c[0] >> 4, c[1] >> 4, c[2] >> 4 }, l[3] = { c[0] & 15, c[1] & 15, c[2] & 15 };   // 0x361450
    float f = 1.0f;
    const uint64_t tile = ro_find_tile(grid, t);
    RoTdState st{};
    if (tile) {
        st = ro_td_state(tile);
        if (!st.d) { ro_need(RC_COST, RO_DATA); ro_park(MIG_NAV); return g_costFactorOrig(grid, c); }
        if (st.flags & 0x80) { ro_need(RC_COST, RO_REFRESH); ro_park(MIG_NAV); return g_costFactorOrig(grid, c); }
        ro_stamp(tile);
        f = ((cell_mod_t)(g_engBase + kRvaCellModifier))(st.d, l) + 1.0f;
    }
    const float r = copysignf(f * f * f, f);
    if (g_roMode >= 2 && (++HOT(roOk[RC_COST], g_roOk[RC_COST]) & 63) == 1 && !on_worker()) {
        const float e = g_costFactorOrig(grid, c);
        g_roVerified++;
        if (memcmp(&e, &r, sizeof(float)) || (tile && !ro_td_same(tile, st))) ro_mismatch("cost factor", c, e, r);
        return e;
    }
    if (g_roMode < 2) HOT(roOk[RC_COST], g_roOk[RC_COST])++;
    return r;
}
// ---- astar_ro door cells (guard bit set). The engine: 0x675500 walks ALL trackers of the tile (0x67A790 -> 0x67A810:
//      tile+0x118 += 1 (plain int: the only other user, tracker add/remove 0x679140, defers list changes while it is non-zero);
//      list head *(tile+0x20), node = {next +0, ..., tracker* +0x18}; per node: lock the tracker's entity weak_ptr
//      (tracker+0x28, 0x68A770 -> 0x261450), skip the node if it is gone, else call the visitor; the next node is read after
//      the visitor; stop when it returns true) with the visitor lambda 0x676A60: tracker type (tracker+0x20, 0x68A7C0) != 6
//      -> continue; else 0x693BC0(tracker, mover sp, world point) == false -> stop (blocked). 0x693BC0 locks the guard
//      (tracker+0xB0 weak_ptr) - none -> false; else 0xAD91A0: no shape (guard+0xB0) or no cache (guard+0x80) -> pass; else
//      the guard shape moved to the guard's location (heap-allocated Region) contains the point ? FilterResultCache check
//      0xB88960(cache, mover sp) : pass. Passable = the walk did not stop.
//      Read-only version: the same walk (atomic counter, same order, same engine calls for the guards) with the cache check
//      answered by ro_frc_lookup when it is a cache hit. A miss (not cached, entity moved with INVALIDATE_ON_MOVE, player
//      changed, mob component not cached, track_filter_queries on) runs the original check right there (Lua filter, cache
//      write): exact on the server thread, and counted as "needs main" (door cell) for the census.
//      0xB88960 hit path [decompiled 2026-11-18]: entity null -> false; mob = the entity's cached component weak_ptr
//      {e+0x58, e+0x60} (0x6262C0 -> 0x625EC0; uncached = 0x62AD50, mutex) - none -> false; id = 0x432610(e); bucket list
//      at cache+0x60 [(u64)(s64)id % (u32)count(+0x68)], nodes {id +0, result byte +8, position doubles +0x10..+0x28,
//      player id +0x28, next +0x30}; flags cache+0x10: bit 0 (move) compares the mob location (mob+0x1F8..+0x208) with the
//      node, bit 1 (player) compares the interned player id of the entity's string at e+0xF0 (0x2D1260 -> 0x2D12F0: global
//      table under a spin lock) with node+0x28; hit -> node+8. Global 0x2400140 = config "track_filter_queries" (0 normally).
static const Site kSiteFrcCheck = { 0xB88960, {0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54}, 5, "FilterResultCache::Check (door)" };
static const uint32_t kRetFrcCheckGuard = 0xAD9244, kRvaGuardCheck = 0x693BC0, kRvaEntityId = 0x432610, kRvaPlayerIdOf = 0x2D1260;
static const uint32_t kRvaTrackFilterQueries = 0x2400140;
static gen4_t g_frcCheckOrig;
enum RoFrcWhy { FR_TRACKING, FR_MOB, FR_NEW, FR_MOVED, FR_PLAYER, FR_N };
static const char* const kRoFrcWhyName[FR_N] = { "track_filter_queries on", "mob component not cached", "not cached yet", "entity moved", "player changed" };
static uint64_t g_roFrcHit, g_roFrcWhy[FR_N], g_roDoorRo, g_roDoorVerified;
static thread_local RoDoorCtx t_roDoorMain;                // non-batched searches; batched items keep it in their PItem
static inline RoDoorCtx& ro_door_ctx() { return t_curItem ? t_curItem->roDoor : t_roDoorMain; }   // follows a parked item
static inline uint64_t ro_weak_lock(uint64_t wp, uint64_t* ctrlOut) {   // weak_ptr {ptr, ctrl}::lock() (0x261450 / 0x4FDE70)
    *ctrlOut = 0;
    const uint64_t ctrl = *(const uint64_t*)(wp + 8);
    if (!ctrl) return 0;
    volatile LONG* uses = (volatile LONG*)(ctrl + 8);
    for (;;) { LONG u = *uses; if (u == 0) return 0; if (InterlockedCompareExchange(uses, u + 1, u) == u) break; }
    *ctrlOut = ctrl;
    return *(const uint64_t*)wp;
}
// The player id the door cache compares (flags bit 1): 0x2D1260(&id, e+0xF0) interns the entity's player string through a
// global table under a TBB spin lock (0x2D12F0: djb2 hash, lookup, insert if new) - every door check, every executor. The
// id depends only on the string's characters (an interned entry is never removed), so a per-thread memo keyed by
// (entity, string bytes) gives the same id without the global lock; strings over 32 bytes go to the engine.
// Verify (astar_ro=2): 1 in 64 memo hits are compared with the engine's answer (off the workers).
struct PidMemo { uint64_t e; uint64_t len; char s[32]; uint64_t pid; };
static thread_local PidMemo t_pidMemo[16];
static uint64_t g_pidMemoHits, g_pidMemoMisses;
static uint64_t ro_player_id(uint64_t e) {
    const uint64_t str = e + 0xF0;
    const uint64_t len = *(const uint64_t*)(str + 0x10), cap = *(const uint64_t*)(str + 0x18);
    const char* chars = cap > 15 ? *(const char* const*)str : (const char*)str;
    PidMemo& m = t_pidMemo[(e >> 4) & 15];
    if (len <= sizeof(m.s) && m.e == e && m.len == len && !memcmp(m.s, chars, (size_t)len)) {
        HOT(pidHits, g_pidMemoHits)++;
        if (g_roMode >= 2 && (g_pidMemoHits & 63) == 1 && !on_worker()) {
            uint64_t eng = 0; ((uint64_t* (*)(uint64_t*, uint64_t))(g_engBase + kRvaPlayerIdOf))(&eng, str);
            g_roVerified++;
            if (eng != m.pid) ro_mismatch("player id memo", nullptr, (double)eng, (double)m.pid);
            return eng;
        }
        return m.pid;
    }
    HOT(pidMisses, g_pidMemoMisses)++;
    uint64_t pid = 0; ((uint64_t* (*)(uint64_t*, uint64_t))(g_engBase + kRvaPlayerIdOf))(&pid, str);
    if (len <= sizeof(m.s)) { m.e = e; m.len = len; memcpy(m.s, chars, (size_t)len); m.pid = pid; }
    return pid;
}
static int ro_frc_lookup(uint64_t frc, uint64_t entitySp, uint8_t* out) {   // 1 = answered read-only, 0 = needs main (why in *out)
    if (*(volatile uint32_t*)(g_engBase + kRvaTrackFilterQueries) != 0) { *out = FR_TRACKING; return 0; }   // also 0xFFFFFFFF = not read yet
    const uint64_t e = *(const uint64_t*)entitySp;
    if (!e) { *out = 0; return 1; }
    const uint64_t mctrl0 = *(const uint64_t*)(e + 0x60);
    if (!mctrl0 || *(const int32_t*)(mctrl0 + 8) == 0) { *out = FR_MOB; return 0; }
    uint64_t mctrl = 0; const uint64_t mob = ro_weak_lock(e + 0x58, &mctrl);
    int r = 1;
    if (!mob) *out = 0;
    else {
        const int32_t id = ((int32_t (*)(uint64_t))(g_engBase + kRvaEntityId))(e);
        const uint64_t buckets = *(const uint64_t*)(frc + 0x60);
        uint64_t n = *(const uint64_t*)(buckets + ((uint64_t)(int64_t)id % (uint64_t)*(const uint32_t*)(frc + 0x68)) * 8);
        while (n && *(const int32_t*)n != id) n = *(const uint64_t*)(n + 0x30);
        const uint32_t flags = *(const uint32_t*)(frc + 0x10);
        if (!n) { *out = FR_NEW; r = 0; }
        else if ((flags & 1) && (*(const double*)(mob + 0x1F8) != *(const double*)(n + 0x10) || *(const double*)(mob + 0x200) != *(const double*)(n + 0x18) ||
                                 *(const double*)(mob + 0x208) != *(const double*)(n + 0x20))) { *out = FR_MOVED; r = 0; }
        else {
            uint64_t pid = 0;
            if (flags & 2) pid = ro_player_id(e);
            if ((flags & 2) && pid != *(const uint64_t*)(n + 0x28)) { *out = FR_PLAYER; r = 0; }
            else *out = *(const uint8_t*)(n + 8);
        }
    }
    if (mctrl) release_strong((void*)mctrl);
    return r;
}
static uint64_t hk_frc_check(uint64_t frc, uint64_t entitySp, uint64_t c, uint64_t d) {   // only inside a read-only door walk
    if (!ro_door_ctx().door || (uint64_t)_ReturnAddress() - g_engBase != kRetFrcCheckGuard) return g_frcCheckOrig(frc, entitySp, c, d);
    uint8_t v = 0;
    if (ro_frc_lookup(frc, entitySp, &v)) {
        HOT(frcHit, g_roFrcHit)++;
        if (g_roMode >= 2 && (g_roFrcHit & 63) == 1 && !on_worker()) {   // the original's hit path writes nothing: same answer
            RoDoorCtx& cx = ro_door_ctx(); const int save = cx.door; cx.door = 0;
            const uint8_t eng = (uint8_t)g_frcCheckOrig(frc, entitySp, c, d);
            cx.door = save;
            g_roVerified++;
            if (eng != v) ro_mismatch("door filter cache hit", nullptr, eng, v);
            return eng;
        }
        return v;
    }
    HOT(frcWhy[v < FR_N ? v : FR_NEW], g_roFrcWhy[v < FR_N ? v : FR_NEW])++;
    ro_park(MIG_DOOR);                                     // worker: the miss (Lua filter, cache write) runs on the main thread
    RoDoorCtx& cx = ro_door_ctx();                         // (after a park: the same item's context, now on the main thread)
    cx.miss++;
    const int save = cx.door; cx.door = 0;                 // the original: no read-only checks inside it
    const uint64_t r = g_frcCheckOrig(frc, entitySp, c, d);
    ro_door_ctx().door = save;
    return r;
}
// The door walk of 0x675500 (after Touch; flag 0x40 already clear). Returns true when it ran read-only (every cache check a
// hit); passable is exact either way (a miss ran the original check in place, as the engine would have).
struct DoorWalkGuard {                                     // the walk counter and the tracker's entity reference are released
    uint64_t tile, ectrl = 0;                              // even when a parked step is abandoned (AbortStep unwinds through here)
    explicit DoorWalkGuard(uint64_t t) : tile(t) { InterlockedIncrement((volatile LONG*)(tile + 0x118)); }
    void release() { if (ectrl) { const uint64_t c = ectrl; ectrl = 0; release_strong((void*)c); } }
    ~DoorWalkGuard() { release(); InterlockedDecrement((volatile LONG*)(tile + 0x118)); }
};
static bool ro_door_walk(uint64_t tile, uint64_t entitySp, const int32_t* w, bool& passable) {
    const int miss0 = ro_door_ctx().miss;
    ro_door_ctx().door++;
    const auto guardOk = (bool (*)(uint64_t, uint64_t, const int32_t*))(g_engBase + kRvaGuardCheck);
    bool stop = false;
    {
        DoorWalkGuard g(tile);
        const uint64_t head = *(const uint64_t*)(tile + 0x20);
        for (uint64_t node = *(const uint64_t*)head; node != head;) {
            const uint64_t tr = *(const uint64_t*)(node + 0x18);
            if (ro_weak_lock(tr + 0x28, &g.ectrl)) {
                if (*(const int32_t*)(tr + 0x20) == 6 && !guardOk(tr, entitySp, w)) stop = true;
                if (stop) { g.release(); break; }
                node = *(const uint64_t*)node;             // the engine reads the next node before the release
                g.release();
            } else node = *(const uint64_t*)node;
        }
    }
    RoDoorCtx& cx = ro_door_ctx();                         // (re-read: a cache miss may have moved this item to the main thread)
    cx.door--;
    passable = !stop;
    return cx.miss == miss0;
}

static bool hk_can_pass(uint64_t grid, uint64_t entitySp, const int32_t* w) {
    if ((uint64_t)_ReturnAddress() - g_engBase != kRetCanPassAStar || !ro_on() || !nav_thread_ok()) { ro_park(MIG_TRIP); return g_canPassOrig(grid, entitySp, w); }
    const int32_t t[3] = { w[0] >> 4, w[1] >> 4, w[2] >> 4 }, l[3] = { w[0] & 15, w[1] & 15, w[2] & 15 };
    const uint64_t tile = ro_find(grid, t);                   // GetOrCreateTile: no bounds test
    if (!tile) { ro_need(RC_PASS, RO_CREATE); ro_park(MIG_NAV); return g_canPassOrig(grid, entitySp, w); }
    const RoTdState st = ro_td_state(tile);
    if (!st.d) { ro_need(RC_PASS, RO_DATA); ro_park(MIG_NAV); return g_canPassOrig(grid, entitySp, w); }
    if (st.flags & 0x40) { ro_need(RC_PASS, RO_REFRESH); ro_park(MIG_NAV); return g_canPassOrig(grid, entitySp, w); }
    if (*(const uint8_t*)(st.d + 0x830)) {
        const uint32_t idx = (uint32_t)((l[1] * 16 + l[0]) * 16 + l[2]);
        if ((*(const uint64_t*)(st.d + 0x630 + (uint64_t)(idx >> 6) * 8) >> (idx & 63)) & 1) {   // door cell: walk the trackers
            if (!g_frcCheckOrig) { ro_need(RC_PASS, RO_DOOR); ro_park(MIG_DOOR); return g_canPassOrig(grid, entitySp, w); }   // no cache-check hook
            ro_stamp(tile);
            bool passable = false;
            if (!ro_door_walk(tile, entitySp, w, passable)) { ro_need(RC_PASS, RO_DOOR); return passable; }   // a cache miss ran in place
            HOT(doorRo, g_roDoorRo)++;
            if (g_roMode >= 2 && (g_roDoorRo & 63) == 1 && !g_roOff && !on_worker()) {
                const bool e = g_canPassOrig(grid, entitySp, w);
                g_roDoorVerified++; g_roVerified++;
                if (e != passable || !ro_td_same(tile, st)) ro_mismatch("door cell passability", w, e ? 1.0 : 0.0, passable ? 1.0 : 0.0);
                return e;
            }
            return passable;
        }
    }
    ro_stamp(tile);
    if (g_roMode >= 2 && (++HOT(roOk[RC_PASS], g_roOk[RC_PASS]) & 63) == 1 && !on_worker()) {
        const bool e = g_canPassOrig(grid, entitySp, w);
        g_roVerified++;
        if (!e || !ro_td_same(tile, st)) ro_mismatch("passability", w, e ? 1.0 : 0.0, 1.0);
        return e;
    }
    if (g_roMode < 2) HOT(roOk[RC_PASS], g_roOk[RC_PASS])++;
    return true;
}
// 0xB92530(DstGroup*): drops invalid destinations from the front of the group's vector (+0xD8/+0xE0, 16-byte shared_ptrs;
// the last release runs the destination's destructor = dm trace removal): main-thread work for a worker.
// Validity of a destination = vfunc+0x10, a pure read for both kinds [decompiled 2026-11-18]: PathFinderEntityDst 0xBA8780
// (weak_ptr at +0x90/+0x98 not expired), PathFinderRegionDst 0xBA9ED0 (always true). A worker calls it on the front element
// (the only one B92530 looks at before it erases) and parks when it is invalid or of an unknown kind.
static const uint32_t kRvaEntityDstValid = 0xBA8780, kRvaRegionDstValid = 0xBA9ED0;
static bool ro_dst_front_ok(uint64_t group) {             // true: 0xB92530 would erase nothing
    const uint64_t b = *(const uint64_t*)(group + 0xD8), e = *(const uint64_t*)(group + 0xE0);
    if (b == e) return true;
    const uint64_t dst = *(const uint64_t*)b;
    const uint64_t fn = follow_jmp_thunk(*(const uint64_t*)(*(const uint64_t*)dst + 0x10));
    if (fn != g_engBase + kRvaEntityDstValid && fn != g_engBase + kRvaRegionDstValid) return false;   // unknown kind: main thread
    return ((bool (*)(uint64_t))fn)(dst);
}
static uint64_t hk_dst_front(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (on_worker() && !ro_dst_front_ok(a)) park(MIG_DST);      // the erase (destructor, dm traces) runs on main
    if ((uint64_t)_ReturnAddress() - g_engBase != kRetDstFrontH || !t_roSlice.active || t_roSlice.handler) return g_dstFrontOrig(a, b, c, d);
    const uint64_t n0 = (*(uint64_t*)(a + 0xE0) - *(uint64_t*)(a + 0xD8)) >> 4;
    const uint64_t r = g_dstFrontOrig(a, b, c, d);
    const uint64_t n1 = (*(uint64_t*)(a + 0xE0) - *(uint64_t*)(a + 0xD8)) >> 4;
    g_roDstCalls++;
    if (n1 < n0) { g_roDstErased += n0 - n1; ro_event(RO_DST); }
    return r;
}
struct RoHandlerScope {                                    // OnSolved / OnExhausted (their Lua stays on the main thread)
    bool on; RoHandlerScope(int reason) : on(t_roSlice.active != 0) { if (on) { ro_event(reason); t_roSlice.handler++; } }
    ~RoHandlerScope() { if (on) t_roSlice.handler--; }
};
static uint64_t hk_ro_solved(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (t_roSlice.active && !t_roSlice.handler) g_roSolved++;
    RoHandlerScope h(RO_SOLVED);
    return g_roSolvedOrig(a, b, c, d);
}
static uint64_t hk_ro_exhausted(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (t_roSlice.active && !t_roSlice.handler) g_roExhausted++;
    RoHandlerScope h(RO_EXHAUSTED);
    return g_roExhaustedOrig(a, b, c, d);
}
static uint64_t hk_ro_mtx(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {   // every thread; counts only inside A* slices
    RoSlice& s = t_roSlice;
    if (s.active && !s.handler) {
        s.mutex = 1; g_roMutexLocks++;
        const uint32_t rva = (uint32_t)((uint64_t)_ReturnAddress() - g_engBase);
        int i = 0; while (i < g_roMtxSiteN && g_roMtxSites[i].rva != rva) i++;
        if (i < g_roMtxSiteN) g_roMtxSites[i].n++; else if (g_roMtxSiteN < 16) g_roMtxSites[g_roMtxSiteN++] = RoMtxSite{ rva, 1 };
    }
    return g_roMtxOrig(a, b, c, d);
}
static void ro_reasons(char* buf, size_t cap, const uint64_t* v) {   // "create 12, refresh 3" (non-zero reasons only)
    size_t k = 0; buf[0] = 0;
    for (int r = 1; r < RO_NREASON && k + 48 < cap; r++)
        if (v[r]) k += (size_t)sprintf_s(buf + k, cap - k, "%s%s %llu", k ? ", " : "", kRoReasonName[r], (unsigned long long)v[r]);
    if (!k) sprintf_s(buf, cap, "none");
}
static void ro_log() {
    char why[512];
    for (int c = 0; c < RC_N; c++) {
        uint64_t need = 0; for (int r = 1; r < RO_NREASON; r++) need += g_roNeed[c][r];
        ro_reasons(why, sizeof(why), g_roNeed[c]);
        logf("A* read-only %s: read-only %llu, needs main %llu (%.2f%%: %s)", kRoCallName[c], (unsigned long long)g_roOk[c], (unsigned long long)need,
             g_roOk[c] + need ? 100.0 * need / (g_roOk[c] + need) : 0.0, why);
    }
    logf("A* read-only accessors (astar_ro mode %d): verified %llu, MISMATCHES %llu; tile-find port verified %llu, MISMATCHES %llu%s",
         g_roMode, (unsigned long long)g_roVerified, (unsigned long long)g_roMismatch, (unsigned long long)(g_roFindVerified / 1024),
         (unsigned long long)g_roFindMismatch, g_roOff ? "  [OFF]" : "");
    for (int m = 1; m >= 0; m--)
        for (int n = 0; n < 2; n++) {
            const uint64_t tot = g_roSlices[m][n];
            if (!tot) continue;
            ro_reasons(why, sizeof(why), g_roSliceFirst[m][n]);
            logf("A* would-park census%s, %s slices: %llu, whole slice read-only %.1f%%; first main-thread need: %s; slices with a std::mutex lock %llu",
                 g_feat.abSeconds && g_feat.abRo ? (m ? " (A/B on)" : " (A/B off)") : "", n ? "nested (in item path finders)" : "direct",
                 (unsigned long long)tot, 100.0 * g_roSliceFirst[m][n][RO_NONE] / tot, why, (unsigned long long)g_roSliceMutex[m][n]);
        }
    char ms[400]; size_t k = 0; ms[0] = 0;
    for (int i = 0; i < g_roMtxSiteN && k + 32 < sizeof(ms); i++)
        k += (size_t)sprintf_s(ms + k, sizeof(ms) - k, "%s0x%X x%llu", i ? ", " : "", g_roMtxSites[i].rva, (unsigned long long)g_roMtxSites[i].n);
    logf("A* slice events: solved %llu, exhausted %llu, invalid destinations erased %llu in %llu checks; std::mutex locks %llu (callers: %s)",
         (unsigned long long)g_roSolved, (unsigned long long)g_roExhausted, (unsigned long long)g_roDstErased, (unsigned long long)g_roDstCalls,
         (unsigned long long)g_roMutexLocks, g_roMtxSiteN ? ms : "none");
    uint64_t fm = 0; for (int i = 0; i < FR_N; i++) fm += g_roFrcWhy[i];
    char fw[256]; size_t q = 0; fw[0] = 0;
    for (int i = 0; i < FR_N; i++)
        if (g_roFrcWhy[i]) q += (size_t)sprintf_s(fw + q, sizeof(fw) - q, "%s%s %llu", q ? ", " : "", kRoFrcWhyName[i], (unsigned long long)g_roFrcWhy[i]);
    logf("A* door cells: read-only %llu (verified %llu), with a cache miss %llu; door cache checks: hits %llu, misses %llu (%s)%s",
         (unsigned long long)g_roDoorRo, (unsigned long long)g_roDoorVerified, (unsigned long long)g_roNeed[RC_PASS][RO_DOOR],
         (unsigned long long)g_roFrcHit, (unsigned long long)fm, fm ? fw : "none", g_frcCheckOrig ? "" : "  [cache-check hook not installed]");
    logf("A* player-id memo: hits %lld, misses %lld; v7 flush hold: %lld subspaces held to a flush end; allocator magazines: refills %lld, drains %lld",
         (long long)g_pidMemoHits, (long long)g_pidMemoMisses, (long long)g_flushHeldTotal, (long long)g_magRefills, (long long)g_magDrains);
}
static void ro_summary(FILE* f) {                          // summary.txt rows (A/B "on" or whole-run numbers in mode 1)
    fprintf(f, "astar_ro\t%d\nastar_ro_off\t%d\nastar_ro_verified\t%llu\nastar_ro_mismatches\t%llu\n", g_roMode, g_roOff ? 1 : 0,
            (unsigned long long)g_roVerified, (unsigned long long)(g_roMismatch + g_roFindMismatch));
    fprintf(f, "astar_ro_door\tread-only %llu\tcache miss %llu\tcache hits %llu\n", (unsigned long long)g_roDoorRo,
            (unsigned long long)g_roNeed[RC_PASS][RO_DOOR], (unsigned long long)g_roFrcHit);
    for (int c = 0; c < RC_N; c++) {
        uint64_t need = 0; for (int r = 1; r < RO_NREASON; r++) need += g_roNeed[c][r];
        fprintf(f, "astar_ro_%s\tread-only %llu\tneeds main %llu\n", kRoCallName[c], (unsigned long long)g_roOk[c], (unsigned long long)need);
    }
    for (int n = 0; n < 2; n++) {
        uint64_t tot = g_roSlices[1][n] + g_roSlices[0][n];
        if (!tot) continue;
        fprintf(f, "astar_ro_slices_%s\t%llu", n ? "nested" : "direct", (unsigned long long)tot);
        for (int r = 0; r < RO_NREASON; r++) fprintf(f, "\t%s %llu", kRoReasonName[r], (unsigned long long)(g_roSliceFirst[1][n][r] + g_roSliceFirst[0][n][r]));
        fprintf(f, "\tmutex %llu\n", (unsigned long long)(g_roSliceMutex[1][n] + g_roSliceMutex[0][n]));
    }
}

// ---- A* cross-tile neighbour cache (astar_edge_cache=1; 2 = + verify). docs\re_astar_hotloop.md 3 + 6.
//      NavGrid::ForEachCrossTileNeighbor 0x6626E0(grid, const sp<Subspace>* S, const std::function<void(sp&)>* fn) visits up
//      to 13 (tile, layer) "segments" around S; each visit (0x662950) = GetOrCreateTile(N) + GetLayer(N, ly) (Touch N,
//      EnsureCurrent N: GetOrCreate + Touch the tiles above/below A/B, rebuild N if stale) + scan the layer with geometry
//      filters + fn(elem) per match. The result is a pure function of S's geometry and the grid state; the engine recomputes
//      it for every A* expansion (~1/3 of A* time). Cache per (grid, S): the segments in visit order, their tiles and the
//      matched elements. A segment replays only if the original would NOT rebuild N right now (the exact negation of
//      EnsureCurrent's condition: N data unchanged since the fill [layout generation from hooks on rebuild/ctor/dtor], N not
//      dirty, A/B data present, (flags&5)==0, versions == N+0x11C/+0x120); then the original would only have written LRU
//      stamps (tile+0x110 = clock), which the replay writes itself before calling fn with the same elements in the same
//      order. Validation runs per segment right before it is replayed (callbacks - door filters - can bump tile versions);
//      the first invalid segment and all later ones go to the original visit, and the entry is dropped. A* caller only
//      (return address 0x64B144), server thread only, off with astar_parallel.
static const Site kSiteCrossTile = { 0x6626E0, {0x40,0x53,0x41,0x56,0x41,0x57,0x48,0x83,0xEC,0x40,0x4C,0x8B,0xF9,0x4D,0x8B,0xF0}, 6, "NavGrid::ForEachCrossTileNeighbor" };
static const Site kSiteTdRebuild = { 0x676740, {0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x50,0x65,0x48,0x8B,0x04,0x25,0x58}, 5, "TileData::RebuildSubspaces" };
static const Site kSiteTdCtor    = { 0x673CD0, {0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41}, 5, "TileData::ctor" };
static const Site kSiteTdDtor    = { 0x674340, {0x40,0x53,0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0xFE,0xFF,0xFF,0xFF,0x48}, 6, "TileData::dtor" };
static const Site kSiteTileDtor  = { 0x644A50, {0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x20,0x48,0x8B,0xD9,0x48,0x81,0xC1}, 5, "GridTile::dtor" };
static const uint32_t kRvaVisitLayer = 0x662950, kRvaGetOrCreateTile = 0x652B00, kRetCrossTileAStar = 0x64B144;
typedef void (*visit_layer_t)(uint64_t grid, uint64_t spS, int dx, int dz, int tdy, int ly, uint64_t fn);
typedef uint64_t (*get_tile_t)(uint64_t grid, const int32_t* addr);
static gen4_t g_crossTileOrig, g_tdRebuildOrig, g_tdCtorOrig, g_tdDtorOrig, g_tileDtorOrig;
static volatile bool g_ecOff;                              // set on verify mismatch / foreign-thread nav change / teardown
static uint64_t g_ecNavMut;                                // bumped by every TileData rebuild / ctor / dtor (server thread)
struct EcGen { uint64_t p, g; };
static EcGen* g_ecGen;                                     // direct-mapped TileData* -> layout generation (1 << 16 slots)
static uint64_t g_ecGenCtr;
static inline size_t ec_gslot(uint64_t p) { return (size_t)(((p >> 4) * 0x9E3779B97F4A7C15ull) >> 48); }
// Ordered accesses (astar_parallel=2: worker fibers read the table while another may add a slot): the writer stores g before p,
// the reader loads p before g. A torn read can only pair a pointer with a NEWER generation than the one it was recorded with,
// which makes a validation fail (conservative). New slots from fills are added under g_ecInsLock (rebuild / ctor / dtor hooks
// run on the server thread only: workers never rebuild).
static SRWLOCK g_ecInsLock = SRWLOCK_INIT;                 // edge-cache inserts + fill-time generation slots
static inline uint64_t ec_gen(uint64_t p) {
    volatile const EcGen& e = g_ecGen[ec_gslot(p)];
    if (e.p != p) return 0;
    return e.g;
}
static inline uint64_t ec_gen_new(uint64_t p) {
    volatile EcGen& e = g_ecGen[ec_gslot(p)];
    const uint64_t g = ++g_ecGenCtr;
    e.g = g; e.p = p;
    return g;
}
struct EcSeg { uint64_t n, a, b, nData, nGen; int8_t dx, dz, tdy, ly; uint16_t start, count; };   // 48 bytes
struct EcEntry { uint64_t grid, sub; int32_t geo[8]; uint32_t nseg, nelem; };   // + EcSeg[nseg] + uint64_t[nelem][2]
static const size_t kEcArenaBytes = 64ull << 20, kEcIdxSlots = 1u << 17;
static const int kEcMaxSeg = 13, kEcMaxElem = 256;
static uint8_t* g_ecArena; static size_t g_ecArenaUsed;
static EcEntry** g_ecIdx;
static struct { uint64_t calls, noBorder, hits, misses, stored, fillNoStore, invalidFirst, invalidMid, flushes, verified, mismatches, foreign,
                         replayedElems, segReplayed; } g_ec;
static inline EcSeg* ec_segs(EcEntry* e) { return (EcSeg*)(e + 1); }
static inline uint64_t* ec_elems(EcEntry* e) { return (uint64_t*)(ec_segs(e) + e->nseg); }
static inline size_t ec_islot(uint64_t grid, uint64_t sub) { return (size_t)((((sub >> 4) ^ (grid << 7)) * 0x9E3779B97F4A7C15ull) >> 47); }   // 17 bits
static void ec_flush() {                                   // no-op when empty (a grid teardown calls this once per GridTile)
    if (!g_ecArenaUsed) return;
    memset(g_ecIdx, 0, kEcIdxSlots * sizeof(EcEntry*)); g_ecArenaUsed = 0; g_ec.flushes++;
}
static inline void ec_geo(const int32_t* s, int32_t* g) { g[0] = s[0]; g[1] = s[1]; g[2] = s[2]; g[3] = s[3]; g[4] = s[5]; g[5] = s[8]; g[6] = s[9]; g[7] = s[10]; }
static inline bool ec_seg_valid(const EcSeg& sg) {        // true <=> the original visit would not rebuild N (and touches allocate nothing)
    uint64_t nd = *(uint64_t*)(sg.n + 0x68);
    if (nd != sg.nData || ec_gen(nd) != sg.nGen || *(uint8_t*)(nd + 0x10)) return false;
    // A/B: data present (Touch allocates nothing), collision bits current, version == the one N was built against. A replaced
    // TileData gets a fresh version from the engine's global counter (0x26281B8), so it can never match: no identity check needed.
    uint64_t ad = *(uint64_t*)(sg.a + 0x68);
    if (!ad || (*(uint8_t*)(ad + 8) & 5) || *(int32_t*)(ad + 0xC) != *(int32_t*)(sg.n + 0x11C)) return false;
    uint64_t bd = *(uint64_t*)(sg.b + 0x68);
    if (!bd || (*(uint8_t*)(bd + 8) & 5) || *(int32_t*)(bd + 0xC) != *(int32_t*)(sg.n + 0x120)) return false;
    return true;
}
static inline void ec_stamp1(uint64_t tile, int32_t clk) { if (*(volatile int32_t*)(tile + 0x110) != clk) *(volatile int32_t*)(tile + 0x110) = clk; }
static inline void ec_stamp(uint64_t grid, const EcSeg& sg) {   // what Touch(N), Touch(A), Touch(B) write (only when it differs:
    int32_t clk = *(int32_t*)(grid + 0x1E4) + *(int32_t*)(grid + 0x1E0);   // no cache-line writes between executors)
    ec_stamp1(sg.n, clk); ec_stamp1(sg.a, clk); ec_stamp1(sg.b, clk);
}
// fake std::function<void(sp<Subspace>&)>: 662950 only reads fn+0x38 (impl) and calls impl->vtbl[2](impl, elem)
struct EcRec { uint64_t el[kEcMaxElem][2]; uint32_t n; bool overflow; };
struct EcRecImpl { void** vtbl; uint64_t realFn; EcRec* rec; };
struct EcFakeFn { uint8_t pad[0x38]; EcRecImpl* impl; };
static inline void ec_call_fn(uint64_t fn, uint64_t elem) {
    void* impl = *(void**)(fn + 0x38);
    ((void (*)(void*, uint64_t))((*(void***)impl)[2]))(impl, elem);
}
static void ec_rec_call(EcRecImpl* self, uint64_t elem) {
    EcRec* r = self->rec;
    if (r->n < kEcMaxElem) { r->el[r->n][0] = *(uint64_t*)elem; r->el[r->n][1] = *(uint64_t*)(elem + 8); r->n++; } else r->overflow = true;
    if (self->realFn) ec_call_fn(self->realFn, elem);    // forward at once: same interleaving as the original
}
static void* g_ecRecVtbl[3] = { nullptr, nullptr, (void*)ec_rec_call };
struct EcVisit { int dx, dz, tdy, ly; };
static int ec_visits(const int32_t* s, EcVisit* v) {      // the control flow of 0x6626E0 (geometry only)
    int n = 0, y = s[5];
    if (s[0] == 0 || s[1] == 0 || s[2] == 16 || s[3] == 16) {
        for (int dy = -1; dy <= 1; dy++) {
            int ly = y + dy, tdy = 0;
            if (ly >= 16) { tdy = 1; ly = 0; } else if (ly < 0) { tdy = -1; ly = 15; }
            if (s[0] == 0)  v[n++] = { -1, 0, tdy, ly };
            if (s[2] == 16) v[n++] = { 1, 0, tdy, ly };
            if (s[1] == 0)  v[n++] = { 0, -1, tdy, ly };
            if (s[3] == 16) v[n++] = { 0, 1, tdy, ly };
        }
    }
    if (y == 0) v[n++] = { 0, 0, -1, 15 }; else if (y == 15) v[n++] = { 0, 0, 1, 0 };
    return n;
}
// ---- A* step: the second ClosestDestination call (astar_skip_dup_h=1). The step calls 0xB442C0(pf, node, &closest, f) for the
//      goal test, then again at 0xB51565 (`xor r8d,r8d; mov rcx,r14; call`) with outClosest = 0, and discards the result: the
//      next instructions reload rcx/rdx/r8/r9 for the neighbour enumeration (no xmm0 use). Its only side effect is erasing
//      invalid destination groups (B92530), which the first call already did - unless Lua ran in between, which happens only
//      when OnSolved rejected a solution: that path pushes the current node back onto the open vector, so "open.back() ==
//      current node" detects it exactly and the call is kept. docs\re_astar_hotloop.md 2.4 (~3 % of A* time).
static const Site kSiteHClosest = { 0xB442C0, {0x48,0x8B,0xC4,0x4C,0x89,0x40,0x18,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56}, 7, "AStar::ClosestDestinationH" };
static const uint32_t kRetHSecond = 0xB5156A;
typedef float (*h_closest_t)(uint64_t pf, uint64_t node, uint64_t outClosest, float factor);
static h_closest_t g_hClosestOrig; static uint64_t g_h2Skipped, g_h2Kept;
static float hk_h_closest(uint64_t pf, uint64_t node, uint64_t outClosest, float factor) {   // float 4th arg: xmm3 preserved by the signature
    if (!outClosest && (uint64_t)_ReturnAddress() - g_engBase == kRetHSecond && !(g_feat.abSeconds && g_feat.abEdge && !g_abMode)) {
        uint64_t b = *(uint64_t*)(pf + 0x1A0), e = *(uint64_t*)(pf + 0x1A8);
        if (!(e > b && *(uint64_t*)(e - 8) == *(uint64_t*)(pf + 0x2D8))) { HOT(h2Skipped, g_h2Skipped)++; return 0.0f; }
        HOT(h2Kept, g_h2Kept)++;                                        // a rejected solution was pushed back: Lua ran, keep the call
    }
    return g_hClosestOrig(pf, node, outClosest, factor);
}

// ---- A* entry point into a neighbour subspace (astar_portal=1; 2 = run both and compare). 0xB3EB10(from, to, fromPt,
//      outClosest, outEntry), only caller AddOpenNode (0xB3B628): portal cube P = 0xB3F4F0(from, to) (returns "vertical
//      neighbour"), then a brute-force scan of P's cells (x outer, z inner, y = P.min.y) for the first strict minimum of the
//      squared distance to fromPt (small integers: exact in float), then a one-cell step across the shared face. The
//      squared distance is separable and strictly convex per axis, so the unique minimiser is the per-axis clamp of fromPt
//      into P (= the scan's answer; an empty P leaves P.min). Face step and the impossible-geometry assert path as in the
//      original (the latter is delegated to it). docs\re_astar_hotloop.md 1.1 / 5 (#5, ~3-4 % of A* time).
static const Site kSiteEntryPoint = { 0xB3EB10, {0x48,0x8B,0xC4,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24,0x80,0x48,0x81,0xEC}, 6, "AStar::EntryPointIntoNeighbour" };
static const uint32_t kRvaPortalCube = 0xB3F4F0;
typedef void (*entry_pt_t)(uint64_t from, uint64_t to, const int32_t* fromPt, int32_t* outClosest, int32_t* outEntry);
typedef bool (*portal_cube_t)(uint64_t a, uint64_t b, int32_t* outCube);
static entry_pt_t g_entryPtOrig; static uint64_t g_portalFast, g_portalDelegated, g_portalVerified, g_portalMismatch;
static inline int32_t clampi(int32_t v, int32_t lo, int32_t hi) { return v < lo ? lo : v > hi ? hi : v; }
static bool portal_fast(uint64_t from, uint64_t to, const int32_t* p, int32_t* outC, int32_t* outE) {   // false: delegate
    int32_t P[16] = {};
    bool vert = ((portal_cube_t)(g_engBase + kRvaPortalCube))(from, to, P);
    const int32_t* f = (const int32_t*)from; const int32_t* t = (const int32_t*)to;   // Subspace: x0 z0 x1 z1 _ y _ _ tx ty tz
    int32_t cx = P[0], cy = P[1], cz = P[2];
    if (P[0] < P[3] && P[2] < P[5]) { cx = clampi(p[0], P[0], P[3] - 1); cz = clampi(p[2], P[2], P[5] - 1); }
    int32_t ex = cx, ez = cz, ey = t[9] * 16 + t[5];   // to.min.y
    if (!vert) {
        int32_t fminx = f[8] * 16 + f[0], fmaxx = f[8] * 16 + f[2], fminz = f[10] * 16 + f[1], fmaxz = f[10] * 16 + f[3];
        int32_t tminx = t[8] * 16 + t[0], tmaxx = t[8] * 16 + t[2], tminz = t[10] * 16 + t[1], tmaxz = t[10] * 16 + t[3];
        if (fminx == tmaxx) ex = cx - 1;
        else if (fmaxx == tminx) ex = cx + 1;
        else if (fminz == tmaxz) ez = cz - 1;
        else if (fmaxz == tminz) ez = cz + 1;
        else return false;                                 // assert path: the original logs and leaves outEntry unwritten
    }
    outC[0] = cx; outC[1] = cy; outC[2] = cz;
    outE[0] = ex; outE[1] = ey; outE[2] = ez;
    return true;
}
static volatile bool g_portalOff;
static void hk_entry_point(uint64_t from, uint64_t to, const int32_t* fromPt, int32_t* outC, int32_t* outE) {
    if (g_portalOff || (g_feat.abSeconds && g_feat.abEdge && !g_abMode)) { g_entryPtOrig(from, to, fromPt, outC, outE); return; }
    if (g_feat.portal >= 2 && ((g_portalFast + g_portalVerified) & 63) == 0) {   // verify 1/64: the original only writes its outputs
        int32_t c[3], e[3] = { INT32_MIN, INT32_MIN, INT32_MIN };
        bool ok = portal_fast(from, to, fromPt, c, e);
        g_entryPtOrig(from, to, fromPt, outC, outE);
        g_portalVerified++;
        if (ok && (c[0] != outC[0] || c[1] != outC[1] || c[2] != outC[2] || e[0] != outE[0] || e[1] != outE[1] || e[2] != outE[2])) {
            g_portalOff = true;                            // engine's answer already in the outputs; fast path off from now on
            if (++g_portalMismatch <= 20)
                logf("A* portal MISMATCH: pt (%d,%d,%d) engine closest (%d,%d,%d) entry (%d,%d,%d), fast closest (%d,%d,%d) entry (%d,%d,%d)",
                     fromPt[0], fromPt[1], fromPt[2], outC[0], outC[1], outC[2], outE[0], outE[1], outE[2], c[0], c[1], c[2], e[0], e[1], e[2]);
        }
        return;
    }
    if (portal_fast(from, to, fromPt, outC, outE)) { HOT(portalFast, g_portalFast)++; return; }
    HOT(portalDelegated, g_portalDelegated)++;
    g_entryPtOrig(from, to, fromPt, outC, outE);
}

// ---- A* MaxMovementModifierNear memo (astar_mod_memo=1; 2 = + verify 1/64 hits). 0xB45070(pf, const Point3i* p): for the
//      2x1x2 tiles covering [p-8, p+8] in x/z (always exactly tiles tx..tx+1, tz..tz+1 with tx = (p.x-8)>>4, ty = p.y>>4):
//      FindTile (no creation), Touch (LRU stamp; allocates data if missing), then the lazy modifier refresh 0x676600 (only when
//      data+8 & 0x80; it recomputes +0x628 and stamps a fresh global version) and returns the value with the largest |v|.
//      Called for every new / updated A* node (4 hash lookups + 4 touches each). Memo per (grid, tx, ty, tz): the 4 tiles,
//      their data pointers and versions, and the result. Valid while every tile has the same data, a clean 0x80 bit and the
//      same version (any refresh bumps it) - then the original would only write the 4 LRU stamps, which the hit writes too.
//      Only quads where all 4 tiles exist with data are memoised. docs\re_astar_hotloop.md 5 (#4, ~4-7 % of A* time).
static const Site kSiteModNear = { 0xB45070, {0x48,0x8B,0xC4,0x48,0x89,0x78,0x10,0x55,0x48,0x8D,0x68,0xA1,0x48,0x81,0xEC,0xB0}, 7, "AStar::MaxMovementModifierNear" };
static const uint32_t kRvaFindTile = 0x6531B0;
typedef float (*mod_near_t)(uint64_t pf, const int32_t* p);
typedef uint64_t (*find_tile_t)(uint64_t grid, const int32_t* tileAddr);
struct MmEnt { uint64_t grid; int32_t tx, ty, tz, used; uint64_t tile[4], data[4]; int32_t ver[4]; float result; int32_t pad; };
static MmEnt* g_mm; static const size_t kMmSlots = 1u << 15;
static volatile bool g_mmOff;
static mod_near_t g_modNearOrig; static uint64_t g_mmHits, g_mmMisses, g_mmStored, g_mmVerified, g_mmMismatch, g_mmStoredSinceClear;
static inline size_t mm_slot(uint64_t grid, int32_t tx, int32_t ty, int32_t tz) {
    uint64_t h = (uint64_t)(uint32_t)tx * 0x9E3779B1ull ^ (uint64_t)(uint32_t)ty * 0x85EBCA77ull ^ (uint64_t)(uint32_t)tz * 0xC2B2AE3Dull ^ (grid >> 4);
    return (size_t)((h * 0x9E3779B97F4A7C15ull) >> 49);  // 15 bits
}
static inline bool mm_valid(const MmEnt& e) {
    for (int i = 0; i < 4; i++) {
        uint64_t d = *(uint64_t*)(e.tile[i] + 0x68);
        if (d != e.data[i] || (*(uint8_t*)(d + 8) & 0x80) || *(int32_t*)(d + 0xC) != e.ver[i]) return false;
    }
    return true;
}
// Entries are read and written by the server thread and (astar_parallel=2) worker fibers: a per-slot seqlock in `pad`
// (odd while a writer is in it). A reader that sees a changing slot treats it as a miss; a writer that finds the slot
// busy simply does not store (it is a cache).
static inline bool mm_read(const MmEnt& src, MmEnt& dst) {
    const LONG s1 = *(volatile const LONG*)&src.pad;
    if (s1 & 1) return false;
    _ReadWriteBarrier();
    memcpy(&dst, &src, sizeof(MmEnt));
    _ReadWriteBarrier();
    return *(volatile const LONG*)&src.pad == s1;          // x64: loads are not reordered with loads
}
static inline bool mm_write(MmEnt& e, const MmEnt& n) {
    const LONG s = *(volatile LONG*)&e.pad;
    if ((s & 1) || InterlockedCompareExchange((volatile LONG*)&e.pad, s + 1, s) != s) return false;
    memcpy(&e, &n, offsetof(MmEnt, pad));                  // every field but the sequence
    InterlockedExchange((volatile LONG*)&e.pad, s + 2);
    return true;
}
static float hk_mod_near(uint64_t pf, const int32_t* p) {
    if (g_mmOff || !nav_thread_ok() || (g_feat.abSeconds && g_feat.abEdge && !g_abMode)) { ro_park(MIG_TRIP); return g_modNearOrig(pf, p); }
    uint64_t grid = *(uint64_t*)(pf + 0x70);
    int32_t tx = (p[0] - 8) >> 4, ty = p[1] >> 4, tz = (p[2] - 8) >> 4;
    MmEnt& slot = g_mm[mm_slot(grid, tx, ty, tz)];
    MmEnt e;
    if (mm_read(slot, e) && e.used && e.grid == grid && e.tx == tx && e.ty == ty && e.tz == tz && mm_valid(e)) {
        HOT(mmHits, g_mmHits)++;
        if (g_feat.modMemo >= 2 && (g_mmHits & 63) == 1 && !on_worker()) {   // verify: the original only stamps (validated: no refresh)
            float r = g_modNearOrig(pf, p);
            g_mmVerified++;
            if (memcmp(&r, &e.result, sizeof(float))) {
                g_mmMismatch++; g_mmOff = true;
                logf("A* modifier memo MISMATCH (memo disabled): p (%d,%d,%d) engine %g memo %g", p[0], p[1], p[2], r, e.result);
            }
            return r;
        }
        for (int i = 0; i < 4; i++) ro_stamp(e.tile[i]);   // = Touch's store on the 4 tiles (same value in a job phase)
        return e.result;
    }
    HOT(mmMisses, g_mmMisses)++;
    float r;
    const bool ro = ro_on();
    if (ro) {   // astar_ro: the original over the same 4 tiles (cube iteration: z inner, x outer), read-only when every found
                // tile has data and a clean 0x80 bit (then 0x67B160 = Touch + a pure read of data+0x628)
        float best = 0.0f; uint64_t tl[4]; RoTdState ts[4]; int nt = 0, why = RO_NONE;
        for (int dx = 0; dx < 2 && !why; dx++)
            for (int dz = 0; dz < 2 && !why; dz++) {
                const int32_t a[3] = { tx + dx, ty, tz + dz };
                const uint64_t t = ro_find_tile(grid, a);
                if (!t) continue;                          // FindTile null: the original skips it too
                const RoTdState st = ro_td_state(t);
                if (!st.d) { why = RO_DATA; break; }
                if (st.flags & 0x80) { why = RO_REFRESH; break; }
                const float v = *(const float*)(st.d + 0x628);
                if (fabsf(best) < fabsf(v)) best = v;
                tl[nt] = t; ts[nt] = st; nt++;
            }
        if (why) { ro_need(RC_MODNEAR, why); ro_park(MIG_NAV); r = g_modNearOrig(pf, p); }
        else {
            for (int i = 0; i < nt; i++) ro_stamp(tl[i]);
            r = best;
            if (g_roMode >= 2 && (g_roOk[RC_MODNEAR] & 63) == 0 && !on_worker()) {
                const float eng = g_modNearOrig(pf, p);
                g_roVerified++;
                bool same = !memcmp(&eng, &r, sizeof(float));
                for (int i = 0; same && i < nt; i++) same = ro_td_same(tl[i], ts[i]);
                if (!same) ro_mismatch("modifier near", p, eng, r);
                r = eng;
            }
            HOT(roOk[RC_MODNEAR], g_roOk[RC_MODNEAR])++;
        }
    } else { ro_park(MIG_NAV); r = g_modNearOrig(pf, p); }
    find_tile_t ft = ro ? (find_tile_t)ro_find_tile : (find_tile_t)(g_engBase + kRvaFindTile);
    MmEnt n; n.grid = grid; n.tx = tx; n.ty = ty; n.tz = tz; n.used = 1; n.result = r; n.pad = 0;
    int k = 0;
    for (int dx = 0; dx < 2; dx++)
        for (int dz = 0; dz < 2; dz++) {
            int32_t a[3] = { tx + dx, ty, tz + dz };
            uint64_t t = ft(grid, a); if (!t) return r;
            uint64_t d = *(uint64_t*)(t + 0x68);
            if (!d || (*(uint8_t*)(d + 8) & 0x80)) return r;
            n.tile[k] = t; n.data[k] = d; n.ver[k] = *(int32_t*)(d + 0xC); k++;
        }
    if (mm_write(g_mm[mm_slot(grid, tx, ty, tz)], n)) { HOT(mmStored, g_mmStored)++; g_mmStoredSinceClear++; }
    return r;
}

// ---- A* open-set heap with the comparator inlined (astar_heap=1). The open vector (pf+0x1A0) is an MSVC heap ordered by
//      a function-pointer comparator (thunk 0x86AC -> 0xB3D630: `(*a)->f > (*b)->f`, f at node+0x28, comiss/seta: NaN false),
//      so every comparison is two indirect calls. These are line-for-line ports of the engine's own make_heap (0xB362A0),
//      push_heap (0xB36690) and pop-hole (0xB36540) with the comparison inlined: identical element moves, identical layout,
//      identical pop order. Used only when the comparator really is 0xB3D630; anything else goes to the original.
static const Site kSiteMakeHeap = { 0xB362A0, {0x40,0x57,0x41,0x54,0x41,0x55,0x48,0x83,0xEC,0x30,0x4C,0x8B,0xEA,0x4D,0x8B,0xE0}, 6, "AStar::make_heap" };
static const Site kSitePushHeap = { 0xB36690, {0x40,0x55,0x57,0x41,0x56,0x48,0x83,0xEC,0x20,0x48,0x8B,0xFA,0x49,0x8B,0xE8,0x48}, 5, "AStar::push_heap" };
static const Site kSitePopHole  = { 0xB36540, {0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x6C,0x24,0x10,0x48,0x89,0x74,0x24,0x18,0x57}, 5, "AStar::pop_heap_hole" };
static const uint32_t kRvaNodeCmp = 0xB3D630;
typedef void (*pop_hole_t)(uint64_t* first, int64_t hole, uint64_t bottom, const uint64_t* valp, const uint64_t* cmp);
static gen4_t g_makeHeapOrig, g_pushHeapOrig; static pop_hole_t g_popHoleOrig;
static uint64_t g_hpOkCmp; static uint64_t g_hpFast, g_hpOther;
static inline bool hp_cmp_ok(const uint64_t* cmp) {
    uint64_t c = *cmp;
    if (c == g_hpOkCmp) return true;
    if (follow_jmp_thunk(c) == g_engBase + kRvaNodeCmp) { g_hpOkCmp = c; return true; }
    return false;
}
static inline float hp_f(uint64_t node) { return *(const float*)(node + 0x28); }
static void hp_pop_hole(uint64_t* first, int64_t hole, uint64_t bottom, const uint64_t* valp) {   // = 0xB36540
    const int64_t top = hole, maxnl = (int64_t)(bottom - 1) / 2;
    int64_t idx = hole;
    while (idx < maxnl) {
        int64_t c = idx * 2 + 2;
        if (hp_f(first[c]) > hp_f(first[c - 1])) c = idx * 2 + 1;
        first[idx] = first[c]; idx = c;
    }
    if (idx == maxnl && (bottom & 1) == 0) { first[idx] = first[bottom - 1]; idx = (int64_t)bottom - 1; }
    while (top < idx) {
        int64_t p = (idx - 1) / 2;
        if (!(hp_f(first[p]) > hp_f(*valp))) break;
        first[idx] = first[p]; idx = p;
    }
    first[idx] = *valp;
}
static inline bool hp_ab_off() { return g_feat.abSeconds && g_feat.abEdge && !g_abMode; }
static void hp_push(uint64_t* first, int64_t n) {          // = 0xB36690 on [first, first + n)
    if (n > 1) {
        uint64_t val = first[n - 1]; int64_t hole = n - 1;
        while (0 < hole) {
            int64_t p = (hole - 1) / 2;
            if (!(hp_f(first[p]) > hp_f(val))) break;
            first[hole] = first[p]; hole = p;
        }
        first[hole] = val;
    }
}
static void hp_make(uint64_t* first, int64_t n) {          // = 0xB362A0 on [first, first + n)
    if (n > 1) {
        int64_t half = n >> 1;
        while (0 < half) { uint64_t val = first[half - 1]; half--; hp_pop_hole(first, half, (uint64_t)n, &val); }
    }
}
// verify (astar_heap=2): every 256th call runs the engine routine on a copy and compares it element by element
static uint64_t g_hpCalls, g_hpVerified, g_hpMismatch; static volatile bool g_hpOff;
static std::vector<uint64_t>* g_hpBuf;
static inline bool hp_verify_now() { return g_feat.heap >= 2 && !on_worker() && (++g_hpCalls & 255) == 0; }   // (shared copy buffer: main thread only)
static void hp_check(const uint64_t* real, const uint64_t* copy, int64_t n, const char* what) {
    g_hpVerified++;
    if (memcmp(real, copy, (size_t)n * 8)) { g_hpMismatch++; g_hpOff = true; logf("A* inlined heap MISMATCH in %s (n %lld): disabled", what, (long long)n); }
}
static void hk_pop_hole(uint64_t* first, int64_t hole, uint64_t bottom, const uint64_t* valp, const uint64_t* cmp) {
    if (g_hpOff || hp_ab_off() || !hp_cmp_ok(cmp)) { HOT(hpOther, g_hpOther)++; g_popHoleOrig(first, hole, bottom, valp, cmp); return; }
    HOT(hpFast, g_hpFast)++;
    if (hp_verify_now() && bottom > 0 && bottom < (1u << 20)) {
        g_hpBuf->assign(first, first + bottom); uint64_t v = *valp;
        g_popHoleOrig(g_hpBuf->data(), hole, bottom, &v, cmp);
        hp_pop_hole(first, hole, bottom, valp);
        hp_check(first, g_hpBuf->data(), (int64_t)bottom, "pop");
        return;
    }
    hp_pop_hole(first, hole, bottom, valp);
}
static uint64_t hk_push_heap(uint64_t firstp, uint64_t lastp, uint64_t cmp, uint64_t d) {
    if (g_hpOff || hp_ab_off() || !hp_cmp_ok((const uint64_t*)cmp)) { HOT(hpOther, g_hpOther)++; return g_pushHeapOrig(firstp, lastp, cmp, d); }
    HOT(hpFast, g_hpFast)++;
    uint64_t* first = (uint64_t*)firstp; int64_t n = (int64_t)(lastp - firstp) >> 3;
    if (hp_verify_now() && n > 0 && n < (1 << 20)) {
        g_hpBuf->assign(first, first + n);
        g_pushHeapOrig((uint64_t)g_hpBuf->data(), (uint64_t)(g_hpBuf->data() + n), cmp, d);
        hp_push(first, n); hp_check(first, g_hpBuf->data(), n, "push");
        return 0;
    }
    hp_push(first, n);
    return 0;
}
static uint64_t hk_make_heap(uint64_t firstp, uint64_t lastp, uint64_t cmp, uint64_t d) {
    if (g_hpOff || hp_ab_off() || !hp_cmp_ok((const uint64_t*)cmp)) { HOT(hpOther, g_hpOther)++; return g_makeHeapOrig(firstp, lastp, cmp, d); }
    HOT(hpFast, g_hpFast)++;
    uint64_t* first = (uint64_t*)firstp; int64_t n = (int64_t)(lastp - firstp) >> 3;
    if (hp_verify_now() && n > 0 && n < (1 << 20)) {
        g_hpBuf->assign(first, first + n);
        g_makeHeapOrig((uint64_t)g_hpBuf->data(), (uint64_t)(g_hpBuf->data() + n), cmp, d);
        hp_make(first, n); hp_check(first, g_hpBuf->data(), n, "make");
        return 0;
    }
    hp_make(first, n);
    return 0;
}

// astar_ro: one cross-tile visit (0x662950) without writes. The original: N = GetOrCreateTile(S.tile + (dx, tdy, dz));
// GetLayer(N, ly, 0) = Touch(N) + EnsureCurrent(N, 0) [GetOrCreateTile + Touch of A = N + (0,1,0) and B = N - (0,1,0),
// rebuild N when its dirty byte (data+0x10) is set or A/B have (flags & 5) or a version != N+0x11C / N+0x120] + the layer
// vector data+0x848+ly*0x18; then for each element (16-byte sp<Subspace>, begin/end read once): on a border (0x6716F0) and
// face-adjacent to S with offset (dx<<4, dz<<4) (0x670C80) -> fn(elem). Read-only when N, A, B exist with data and nothing
// would be rebuilt: then the original writes only the three LRU stamps. false = needs main (the caller runs the original).
static thread_local EcRec* t_roVr;                         // verify buffers (two per thread, allocated on first use)
static bool ro_visit(uint64_t grid, uint64_t spS, const int32_t* s, int dx, int dz, int tdy, int ly, uint64_t fn) {
    const int32_t na[3] = { s[8] + dx, s[9] + tdy, s[10] + dz };
    const uint64_t n = ro_find(grid, na);
    if (!n) { ro_need(RC_VISIT, RO_CREATE); return false; }
    const uint64_t nd = *(const uint64_t*)(n + 0x68);
    if (!nd) { ro_need(RC_VISIT, RO_DATA); return false; }
    const int32_t aa[3] = { na[0], na[1] + 1, na[2] }, ba[3] = { na[0], na[1] - 1, na[2] };
    const uint64_t a = ro_find(grid, aa), b = ro_find(grid, ba);
    if (!a || !b) { ro_need(RC_VISIT, RO_CREATE); return false; }
    const uint64_t ad = *(const uint64_t*)(a + 0x68), bd = *(const uint64_t*)(b + 0x68);
    if (!ad || !bd) { ro_need(RC_VISIT, RO_DATA); return false; }
    if (*(const uint8_t*)(nd + 0x10) || (*(const uint8_t*)(ad + 8) & 5) || *(const int32_t*)(ad + 0xC) != *(const int32_t*)(n + 0x11C) ||
        (*(const uint8_t*)(bd + 8) & 5) || *(const int32_t*)(bd + 0xC) != *(const int32_t*)(n + 0x120)) { ro_need(RC_VISIT, RO_REBUILD); return false; }
    ro_stamp(n); ro_stamp(a); ro_stamp(b);
    const bool verify = g_roMode >= 2 && (g_roOk[RC_VISIT] & 63) == 0 && !on_worker();
    HOT(roOk[RC_VISIT], g_roOk[RC_VISIT])++;
    if (verify && !t_roVr) t_roVr = new EcRec[2]();        // [1] = the original's elements
    // Scan first, then call back on copies (like the edge-cache replay): a callback may park this fiber, and with several
    // executors another search's T1 continuation may rebuild this tile meanwhile (the layer vector is freed; the subspaces
    // themselves stay alive through the flush-scoped hold). A layer has <= 256 cells, so <= 256 matches.
    uint64_t got[kEcMaxElem][2]; uint32_t ngot = 0; bool over = false;
    const uint64_t* lv = (const uint64_t*)(nd + 0x848 + (uint64_t)ly * 0x18);
    const uint64_t S = *(const uint64_t*)spS, end = lv[1];
    const int32_t off[2] = { dx << 4, dz << 4 };
    const auto onBorder = (bool (*)(uint64_t))(g_engBase + kRvaSubOnBorder);
    const auto faceAdj = (bool (*)(uint64_t, uint64_t, const int32_t*))(g_engBase + kRvaSubFaceAdj);
    for (uint64_t it = lv[0]; it != end; it += 16) {
        if (!onBorder(*(const uint64_t*)it) || !faceAdj(S, it, off)) continue;
        if (ngot < kEcMaxElem) { got[ngot][0] = *(const uint64_t*)it; got[ngot][1] = *(const uint64_t*)(it + 8); ngot++; } else over = true;
    }
    if (over) { ro_need(RC_VISIT, RO_REBUILD); return false; }   // cannot happen (<= 256 cells); the caller runs the original
    for (uint32_t i = 0; i < ngot; i++) ec_call_fn(fn, (uint64_t)got[i]);
    if (verify && !g_roOff) {                              // the original visit again, record-only: same elements, no writes
        // (only if still nothing to rebuild: a callback - door Lua - may have changed the tiles)
        if (!*(const uint8_t*)(nd + 0x10) && *(const uint64_t*)(n + 0x68) == nd && *(const uint64_t*)(a + 0x68) == ad && *(const uint64_t*)(b + 0x68) == bd &&
            !(*(const uint8_t*)(ad + 8) & 5) && *(const int32_t*)(ad + 0xC) == *(const int32_t*)(n + 0x11C) &&
            !(*(const uint8_t*)(bd + 8) & 5) && *(const int32_t*)(bd + 0xC) == *(const int32_t*)(n + 0x120)) {
            EcRec& vr = t_roVr[1]; vr.n = 0; vr.overflow = false;
            EcRecImpl vi = { g_ecRecVtbl, 0, &vr }; EcFakeFn vf; vf.impl = &vi;
            const RoTdState sn = ro_td_state(n), sa = ro_td_state(a), sb = ro_td_state(b);
            ((visit_layer_t)(g_engBase + kRvaVisitLayer))(grid, spS, dx, dz, tdy, ly, (uint64_t)&vf);
            g_roVerified++;
            bool same = !vr.overflow && vr.n == ngot && ro_td_same(n, sn) && ro_td_same(a, sa) && ro_td_same(b, sb);
            for (uint32_t i = 0; same && i < ngot; i++) same = vr.el[i][0] == got[i][0] && vr.el[i][1] == got[i][1];
            if (!same) ro_mismatch("cross-tile visit (elements / tile state)", na, (double)vr.n, (double)ngot);
        }
    }
    return true;
}

// ---- v7: NavGrid::SubspaceAt 0x652A00(grid, sp<Subspace>* out, const Point3i* p) on workers. A search restart (0xB4B040 ->
//      0xB953B0 source lookup -> 0x650690, which tries a few heights) asks for the subspace containing the source point:
//      GetOrCreateTile(p>>4), GetLayer(tile, p.y&15, 0) = Touch + EnsureCurrent(0) + layer vector, then the first element
//      whose rectangle contains (x&15, z&15) (0x670D20: x0 <= x < x1, z0 <= z < z1) -> out = that shared_ptr (+1 use), else
//      empty. The only tripwire source in runs 20261118_060703 / 061600 (~6 per second). Read-only under the same condition
//      as ro_visit (N, A, B exist with data, nothing to rebuild); otherwise the worker parks and the original runs on main.
//      Gated: active only while a parallel round runs.
static const Site kSiteSubspaceAt = { 0x652A00, {0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x6C,0x24,0x10,0x48,0x89,0x74,0x24,0x18,0x57}, 5, "NavGrid::SubspaceAt" };
static gen4_t g_subAtOrig;
static volatile LONG64 g_subAtRo, g_subAtPark;
static uint64_t hk_subspace_at(uint64_t grid, uint64_t out, uint64_t pp, uint64_t d) {
    if (!on_worker() || !ro_on()) return g_subAtOrig(grid, out, pp, d);
    const int32_t* p = (const int32_t*)pp;
    const int32_t na[3] = { p[0] >> 4, p[1] >> 4, p[2] >> 4 }, lx = p[0] & 15, ly = p[1] & 15, lz = p[2] & 15;
    const uint64_t n = ro_find(grid, na);
    const int32_t aa[3] = { na[0], na[1] + 1, na[2] }, ba[3] = { na[0], na[1] - 1, na[2] };
    const uint64_t a = n ? ro_find(grid, aa) : 0, b = n ? ro_find(grid, ba) : 0;
    const uint64_t nd = n ? *(const uint64_t*)(n + 0x68) : 0, ad = a ? *(const uint64_t*)(a + 0x68) : 0, bd = b ? *(const uint64_t*)(b + 0x68) : 0;
    if (!nd || !ad || !bd || *(const uint8_t*)(nd + 0x10) || (*(const uint8_t*)(ad + 8) & 5) || *(const int32_t*)(ad + 0xC) != *(const int32_t*)(n + 0x11C) ||
        (*(const uint8_t*)(bd + 8) & 5) || *(const int32_t*)(bd + 0xC) != *(const int32_t*)(n + 0x120)) {
        InterlockedIncrement64(&g_subAtPark);
        park(MIG_NAV);                                     // creation / allocation / rebuild: the original on the main thread
        return g_subAtOrig(grid, out, pp, d);
    }
    ro_stamp(n); ro_stamp(a); ro_stamp(b);
    InterlockedIncrement64(&g_subAtRo);
    uint64_t* o = (uint64_t*)out; o[0] = 0; o[1] = 0;
    const uint64_t* lv = (const uint64_t*)(nd + 0x848 + (uint64_t)ly * 0x18);
    for (uint64_t it = lv[0], end = lv[1]; it != end; it += 16) {
        const int32_t* s = *(const int32_t* const*)it;
        if (s[0] <= lx && lx < s[2] && s[1] <= lz && lz < s[3]) {
            const uint64_t ctrl = *(const uint64_t*)(it + 8);
            if (ctrl) _InterlockedIncrement((volatile long*)(ctrl + 8));
            o[0] = (uint64_t)s; o[1] = ctrl;
            break;
        }
    }
    return out;
}

static inline void ec_register_grid(uint64_t grid);
static uint64_t g_ecLastGrid;
static uint64_t hk_cross_tile(uint64_t grid, uint64_t spS, uint64_t fn, uint64_t d) {
    if ((uint64_t)_ReturnAddress() - g_engBase == kRetCrossTileAStar && GetCurrentThreadId() == g_serverTid) g_abAstarExp[g_abMode ? 1 : 0]++;
    if (g_ecOff || (uint64_t)_ReturnAddress() - g_engBase != kRetCrossTileAStar || !nav_thread_ok() ||
        (g_feat.abSeconds && g_feat.abEdge && !g_abMode)) {  // in-run A/B "off" period: vanilla path
        ro_park(MIG_TRIP); return g_crossTileOrig(grid, spS, fn, d);   // (a worker never runs the original here)
    }
    if (grid != g_ecLastGrid) {
        if (on_worker()) { ro_park(MIG_TRIP); return g_crossTileOrig(grid, spS, fn, d); }   // grid registration: main thread only
        ec_register_grid(grid); g_ecLastGrid = grid; if (g_ecOff) return g_crossTileOrig(grid, spS, fn, d);
    }
    const int32_t* s = *(const int32_t**)spS;
    HOT(ecCalls, g_ec.calls)++;
    if (!(s[0] == 0 || s[1] == 0 || s[2] == 16 || s[3] == 16 || s[5] == 0 || s[5] == 15)) { HOT(ecNoBorder, g_ec.noBorder)++; return 0; }   // original: no-op
    if (!*(void**)(fn + 0x38)) { ro_park(MIG_TRIP); return g_crossTileOrig(grid, spS, fn, d); }   // empty function: let the original throw
    visit_layer_t visit = (visit_layer_t)(g_engBase + kRvaVisitLayer);
    int32_t geo[8]; ec_geo(s, geo);
    size_t slot = ec_islot(grid, (uint64_t)s);
    EcEntry* e = g_ecIdx[slot];
    if (e && e->grid == grid && e->sub == (uint64_t)s && !memcmp(e->geo, geo, sizeof(geo))) {
        // ---- hit: copy out (callbacks may re-enter and flush the arena), then validate + replay segment by segment
        EcSeg segs[kEcMaxSeg]; uint64_t els[kEcMaxElem][2];
        uint32_t ns = e->nseg, ne = e->nelem;
        memcpy(segs, ec_segs(e), ns * sizeof(EcSeg)); memcpy(els, ec_elems(e), ne * 16);
        if (!ec_seg_valid(segs[0])) { HOT(ecInvalidFirst, g_ec.invalidFirst)++; g_ecIdx[slot] = nullptr; goto fill; }
        HOT(ecHits, g_ec.hits)++;
        if (g_feat.edgeCache >= 2 && (g_ec.hits & 63) == 1 && !on_worker()) {   // verify: all segments valid now -> the original only stamps
            bool all = true; for (uint32_t k = 0; k < ns && all; k++) all = ec_seg_valid(segs[k]);
            if (all) {
                static EcRec vr; vr.n = 0; vr.overflow = false;
                EcRecImpl vi = { g_ecRecVtbl, 0, &vr }; EcFakeFn vf; vf.impl = &vi;
                g_crossTileOrig(grid, spS, (uint64_t)&vf, d);
                g_ec.verified++;
                bool same = vr.n == ne && !vr.overflow;
                for (uint32_t i = 0; same && i < ne; i++) same = vr.el[i][0] == els[i][0] && vr.el[i][1] == els[i][1];
                if (!same) {
                    g_ec.mismatches++; g_ecOff = true;
                    logf("A* edge cache VERIFY MISMATCH (cache disabled): sub %p tile (%d,%d,%d) rect (%d,%d)-(%d,%d) y %d: engine %u elems, cache %u",
                         (void*)s, s[8], s[9], s[10], s[0], s[1], s[2], s[3], s[5], vr.n, ne);
                    g_ecIdx[slot] = nullptr;
                    for (uint32_t i = 0; i < vr.n; i++) ec_call_fn(fn, (uint64_t)vr.el[i]);   // the engine's own answer
                    return 0;
                }
            }
        }
        for (uint32_t k = 0; k < ns; k++) {
            const EcSeg& sg = segs[k];
            if (k > 0 && !ec_seg_valid(sg)) {              // changed by an earlier callback: original for the rest
                HOT(ecInvalidMid, g_ec.invalidMid)++;
                if (g_ecIdx[slot] == e) g_ecIdx[slot] = nullptr;
                const bool ro = ro_on();                   // astar_ro: read-only visits where nothing must be rebuilt
                for (uint32_t j = k; j < ns; j++)
                    if (!ro || !ro_visit(grid, spS, s, segs[j].dx, segs[j].dz, segs[j].tdy, segs[j].ly, fn)) {
                        ro_park(MIG_NAV);                  // worker: the original visit (rebuild / creation) on the main thread
                        visit(grid, spS, segs[j].dx, segs[j].dz, segs[j].tdy, segs[j].ly, fn);
                    }
                return 0;
            }
            ec_stamp(grid, sg);
            HOT(ecSegReplayed, g_ec.segReplayed)++;
            for (uint32_t i = sg.start, end = (uint32_t)sg.start + sg.count; i < end; i++) ec_call_fn(fn, (uint64_t)els[i]);
            HOT(ecReplayedElems, g_ec.replayedElems) += sg.count;
        }
        return 0;
    }
fill:
    {   // ---- miss: run the original visits with a recording (forwarding) fn, then record the tiles of each segment
        HOT(ecMisses, g_ec.misses)++;
        EcVisit v[kEcMaxSeg]; int nv = ec_visits(s, v);
        EcRec* rec = (EcRec*)_alloca(sizeof(EcRec)); rec->n = 0; rec->overflow = false;
        EcRecImpl ri = { g_ecRecVtbl, fn, rec }; EcFakeFn ff; ff.impl = &ri;
        EcSeg segs[kEcMaxSeg];
        uint64_t mut0 = g_ecNavMut;
        const bool ro = ro_on();                           // astar_ro: read-only visits + lookups (no one-entry cache writes)
        get_tile_t getTile = ro ? (get_tile_t)ro_find : (get_tile_t)(g_engBase + kRvaGetOrCreateTile);
        bool ok = true;
        for (int k = 0; k < nv; k++) {
            EcSeg& sg = segs[k];
            sg.dx = (int8_t)v[k].dx; sg.dz = (int8_t)v[k].dz; sg.tdy = (int8_t)v[k].tdy; sg.ly = (int8_t)v[k].ly; sg.start = (uint16_t)rec->n;
            if (!ro || !ro_visit(grid, spS, s, sg.dx, sg.dz, sg.tdy, sg.ly, (uint64_t)&ff)) {
                ro_park(MIG_NAV);                          // worker: the original visit on the main thread
                visit(grid, spS, sg.dx, sg.dz, sg.tdy, sg.ly, (uint64_t)&ff);
            }
            sg.count = (uint16_t)(rec->n - sg.start);
            if (!ok || rec->overflow) { ok = false; continue; }
            int32_t na[3] = { s[8] + sg.dx, s[9] + sg.tdy, s[10] + sg.dz };
            sg.n = getTile(grid, na);                     // exists now (the visit created it); lookup only
            int32_t aa[3] = { na[0], na[1] + 1, na[2] }, ba[3] = { na[0], na[1] - 1, na[2] };
            sg.a = getTile(grid, aa); sg.b = getTile(grid, ba);
            if (!sg.n || !sg.a || !sg.b) { ok = false; continue; }
            sg.nData = *(uint64_t*)(sg.n + 0x68);
            if (!sg.nData || !*(uint64_t*)(sg.a + 0x68) || !*(uint64_t*)(sg.b + 0x68)) { ok = false; continue; }
            sg.nGen = ec_gen(sg.nData);
            if (!sg.nGen) { AcquireSRWLockExclusive(&g_ecInsLock); sg.nGen = ec_gen(sg.nData); if (!sg.nGen) sg.nGen = ec_gen_new(sg.nData); ReleaseSRWLockExclusive(&g_ecInsLock); }
        }
        if (!ok || g_ecNavMut != mut0 || g_ecOff) { HOT(ecFillNoStore, g_ec.fillNoStore)++; return 0; }
        for (int k = 0; k < nv; k++) if (!ec_seg_valid(segs[k])) { HOT(ecFillNoStore, g_ec.fillNoStore)++; return 0; }   // stale right after: don't keep
        size_t bytes = sizeof(EcEntry) + nv * sizeof(EcSeg) + rec->n * 16;
        bytes = (bytes + 15) & ~(size_t)15;
        // Inserts may come from worker fibers too (astar_parallel=2): bump allocation + publish under one lock; the slot
        // pointer is stored last (readers on other threads only ever see complete entries). The arena is flushed only off
        // the workers (a worker that finds it full does not store); entries are never freed except by that flush.
        AcquireSRWLockExclusive(&g_ecInsLock);
        if (g_ecArenaUsed + bytes > kEcArenaBytes) {
            if (on_worker()) { ReleaseSRWLockExclusive(&g_ecInsLock); HOT(ecFillNoStore, g_ec.fillNoStore)++; return 0; }
            ec_flush();
        }
        EcEntry* ne = (EcEntry*)(g_ecArena + g_ecArenaUsed); g_ecArenaUsed += bytes;
        ne->grid = grid; ne->sub = (uint64_t)s; memcpy(ne->geo, geo, sizeof(geo)); ne->nseg = (uint32_t)nv; ne->nelem = rec->n;
        memcpy(ec_segs(ne), segs, nv * sizeof(EcSeg)); memcpy(ec_elems(ne), rec->el, rec->n * 16);
        _WriteBarrier();
        *(EcEntry* volatile*)&g_ecIdx[slot] = ne;
        ReleaseSRWLockExclusive(&g_ecInsLock);
        HOT(ecStored, g_ec.stored)++;
        return 0;
    }
}
static_assert(RC_N == 4 && RO_NREASON == 9 && FR_N == 5, "HotCnt array sizes");
static inline void hot_add(uint64_t& v, uint64_t& g) { if (v) { InterlockedAdd64((volatile LONG64*)&g, (LONG64)v); v = 0; } }
static void hot_fold() {                                   // the calling thread's HotCnt into the shared totals
    HotCnt& h = t_hot;
    hot_add(h.ecCalls, g_ec.calls); hot_add(h.ecNoBorder, g_ec.noBorder); hot_add(h.ecInvalidFirst, g_ec.invalidFirst);
    hot_add(h.ecHits, g_ec.hits); hot_add(h.ecInvalidMid, g_ec.invalidMid); hot_add(h.ecSegReplayed, g_ec.segReplayed);
    hot_add(h.ecReplayedElems, g_ec.replayedElems); hot_add(h.ecMisses, g_ec.misses); hot_add(h.ecFillNoStore, g_ec.fillNoStore);
    hot_add(h.ecStored, g_ec.stored);
    for (int c = 0; c < RC_N; c++) { hot_add(h.roOk[c], g_roOk[c]); for (int r = 0; r < RO_NREASON; r++) hot_add(h.roNeed[c][r], g_roNeed[c][r]); }
    hot_add(h.frcHit, g_roFrcHit); for (int i = 0; i < FR_N; i++) hot_add(h.frcWhy[i], g_roFrcWhy[i]);
    hot_add(h.doorRo, g_roDoorRo); hot_add(h.pidHits, g_pidMemoHits); hot_add(h.pidMisses, g_pidMemoMisses);
    hot_add(h.h2Skipped, g_h2Skipped); hot_add(h.h2Kept, g_h2Kept); hot_add(h.portalFast, g_portalFast);
    hot_add(h.portalDelegated, g_portalDelegated); hot_add(h.mmHits, g_mmHits); hot_add(h.mmMisses, g_mmMisses);
    hot_add(h.mmStored, g_mmStored); hot_add(h.hpFast, g_hpFast); hot_add(h.hpOther, g_hpOther);
}
// Nav layout changes: the server thread updates the generation table. Other threads (the client keeps its own NavGrid; first
// seen when combat started, run 20261117_022229) must never touch the table (data race); a change from another thread to a
// grid the cache has served (g_ecServerGrids, registered by hk_cross_tile on the server thread) disables the cache.
static uint64_t g_ecServerGrids[8]; static volatile LONG g_ecServerGridN;
static uint64_t g_ecForeignOther;
static inline bool ec_is_server_grid(uint64_t grid) {
    LONG n = g_ecServerGridN; if (n > 8) n = 8;
    for (LONG i = 0; i < n; i++) if (g_ecServerGrids[i] == grid) return true;
    return false;
}
static inline void ec_register_grid(uint64_t grid) {       // server thread only
    if (ec_is_server_grid(grid)) return;
    LONG n = g_ecServerGridN;
    if (n >= 8) { if (!g_ecOff) { g_ecOff = true; logf("A* edge cache disabled: more than 8 nav grids"); } return; }
    g_ecServerGrids[n] = grid; MemoryBarrier(); g_ecServerGridN = n + 1;
    logf("A* edge cache: serving nav grid %p (#%ld)", (void*)grid, n + 1);
}
static inline bool ec_nav_hook_thread(uint64_t grid) {     // true: update the generation table on this thread
    DWORD tid = GetCurrentThreadId();
    if (!g_serverTid || tid == g_serverTid) return true;
    if (grid && !ec_is_server_grid(grid)) { InterlockedIncrement64((volatile LONG64*)&g_ecForeignOther); return false; }   // another grid
    if (!g_ecOff) { g_ecOff = true; logf("A* edge cache disabled: TileData change on thread %lu (server %lu) for served grid %p", tid, g_serverTid, (void*)grid); }
    InterlockedIncrement64((volatile LONG64*)&g_ec.foreign);
    return false;
}
static inline uint64_t ec_td_grid(uint64_t td) { uint64_t tile = peek_u64_seh(td); return tile ? peek_u64_seh(tile + 0x10) : 0; }   // TileData+0 GridTile*, +0x10 NavGrid*
// ---- nav subspace cycle breaker (nav_ss_fix=1; docs\roadmap.md section 5) -----------------------------------------
// The subspaces of one tile link to each other with strong shared_ptrs in both directions (Subspace+0x30 vector, pushed
// by 0x671780 / 0x670D50 A->B and B->A), and nothing clears those links when the tile's 16 layer vectors
// (TileData+0x848 + y*0x18) are replaced by a rebuild (0x676740) or destroyed with the TileData (0x674340): every linked
// subspace leaked (run 20261117_104924: ~80k in 12 min, growing). Fix, server thread only: at both points, take a hold
// (+1 use) on the old subspaces that have links. At the next server frame start, for each such group: if every member is
// referenced only by the group's own links plus our hold (no A* node, topology job, ... holds one), empty the members'
// link vectors and drop the holds: they are freed. A group still referenced from outside is retried at later frame
// starts (bounded); a group with a link leaving it is released untouched (old behaviour). _Destroy (0x672860) only
// frees the link vector, so freeing later is safe. Raw Subspace* users (edge cache) validate by TileData generation.
struct SpRaw { uint8_t* ptr; uint8_t* rep; };          // MSVC shared_ptr: object, control block (uses +8, weaks +0xC)
struct SsGroup { std::vector<SpRaw> m; uint32_t tries; uint64_t born, next; };   // frame numbers (ss_tick calls)
static std::vector<SsGroup>* g_ssPending;               // server thread only
static bool g_ssFixOn;
static uint64_t g_ssFrame;                              // ss_tick calls (server frame starts)
static volatile LONG64 g_ssGroupsHeld, g_ssGroupsFreed, g_ssFreedSubspaces, g_ssRetries, g_ssForeign, g_ssGaveUp, g_ssOffThread;
static const uint64_t kSsMaxAge = 20 * 60 * 20;         // frames (~20 min at 20/s); then released untouched
// a group still held from outside is checked again after 1, 2, 3, ... frames, at most every 32 (~1.6 s): the 200 save
// had ~1,300 such groups waiting on A* searches (run 20261117_135852: ~16k checks/s when checked every frame)

static inline void sp_decref(uint8_t* rep) {            // std::_Ref_count_base::_Decref (as inlined in 0x66FBD0)
    if (_InterlockedDecrement((volatile long*)(rep + 8)) == 0) {
        void** vt = *(void***)rep;
        ((void (*)(void*))vt[0])(rep);                                                         // _Destroy
        if (_InterlockedDecrement((volatile long*)(rep + 0xC)) == 0) ((void (*)(void*))vt[1])(rep);  // _Delete_this
    }
}

static void ss_hold_tile(uint64_t td) {                 // before a rebuild / destruction of TileData `td`
    if (!g_serverTid || GetCurrentThreadId() != g_serverTid) { InterlockedIncrement64(&g_ssOffThread); return; }
    SsGroup grp; grp.tries = 0; grp.born = g_ssFrame; grp.next = 0;
    uint8_t* data = (uint8_t*)td;
    for (int y = 0; y < 16; y++) {
        SpRaw* b = *(SpRaw**)(data + 0x848 + y * 0x18);
        SpRaw* e = *(SpRaw**)(data + 0x848 + y * 0x18 + 8);
        for (SpRaw* p = b; p && p != e; p++) {
            if (!p->ptr || !p->rep) continue;
            if (*(SpRaw**)(p->ptr + 0x30) == *(SpRaw**)(p->ptr + 0x38)) continue;   // no links: nothing links to it either
            _InterlockedIncrement((volatile long*)(p->rep + 8));
            grp.m.push_back(*p);
        }
    }
    if (grp.m.empty()) return;
    if (!g_ssPending) g_ssPending = new std::vector<SsGroup>();
    g_ssPending->push_back(std::move(grp));
    InterlockedIncrement64(&g_ssGroupsHeld);
}

static void ss_release(SsGroup& grp) { for (SpRaw& s : grp.m) sp_decref(s.rep); grp.m.clear(); }

static void ss_wait(std::vector<SsGroup>& keep, SsGroup& grp) {   // still held from outside: check again later
    if (g_ssFrame - grp.born >= kSsMaxAge) { ss_release(grp); InterlockedIncrement64(&g_ssGaveUp); return; }
    grp.tries++;
    grp.next = g_ssFrame + (grp.tries < 32 ? grp.tries : 32);
    keep.push_back(std::move(grp));
    InterlockedIncrement64(&g_ssRetries);
}

static void ss_tick() {                                 // server thread, frame start (no job / A* step running)
    g_ssFrame++;
    if (!g_ssPending || g_ssPending->empty()) return;
    std::vector<SsGroup> keep;
    std::unordered_map<uint8_t*, uint32_t> idx;
    std::vector<uint32_t> inc;
    for (SsGroup& grp : *g_ssPending) {
        size_t n = grp.m.size();
        if (grp.next > g_ssFrame) { keep.push_back(std::move(grp)); continue; }   // not due yet
        {   // cheap pre-check: with every link inside the group, "no outside reference" means total uses == total links + n
            // (a group an A* node still holds fails it at once: run 20261117_132012 retried ~2,000 groups/s)
            int64_t uses = 0, links = 0;
            for (SpRaw& s : grp.m) {
                uses += *(volatile long*)(s.rep + 8);
                links += (int64_t)(*(SpRaw**)(s.ptr + 0x38) - *(SpRaw**)(s.ptr + 0x30));
            }
            if (uses > links + (int64_t)n) { ss_wait(keep, grp); continue; }
        }
        idx.clear(); idx.reserve(n * 2);
        for (uint32_t i = 0; i < n; i++) idx[grp.m[i].ptr] = i;
        inc.assign(n, 0);
        bool foreign = false;
        for (uint32_t i = 0; i < n && !foreign; i++) {     // links pointing at each member, from inside the group
            SpRaw* lb = *(SpRaw**)(grp.m[i].ptr + 0x30); SpRaw* le = *(SpRaw**)(grp.m[i].ptr + 0x38);
            for (SpRaw* l = lb; l != le; l++) {
                if (!l->ptr) continue;
                auto it = idx.find(l->ptr);
                if (it == idx.end()) { foreign = true; break; }
                inc[it->second]++;
            }
        }
        if (foreign) { ss_release(grp); InterlockedIncrement64(&g_ssForeign); continue; }
        bool ext = false;
        for (uint32_t i = 0; i < n && !ext; i++)
            if (*(volatile long*)(grp.m[i].rep + 8) != (long)inc[i] + 1) ext = true;   // someone outside holds it
        if (ext) { ss_wait(keep, grp); continue; }
        // break the cycle: empty each member's link vector (end = begin; the buffer stays for its destructor), then drop
        // what the entries held. Our holds keep every member alive until the end, so nothing is destroyed mid-walk.
        for (uint32_t i = 0; i < n; i++) {
            SpRaw** pe = (SpRaw**)(grp.m[i].ptr + 0x38);
            SpRaw* b = *(SpRaw**)(grp.m[i].ptr + 0x30); SpRaw* e = *pe;
            *pe = b;
            for (SpRaw* l = b; l != e; l++) if (l->rep) sp_decref(l->rep);
        }
        InterlockedIncrement64(&g_ssGroupsFreed); InterlockedAdd64(&g_ssFreedSubspaces, (LONG64)n);
        ss_release(grp);                                      // the members are freed here
    }
    g_ssPending->swap(keep);
}

// ---- v7 flush-scoped Subspace hold (multithreading_design.md, Design v7 "Rounds"): a search parked mid-step can hold raw
//      (uncounted) copies of a tile's sp<Subspace> elements (edge-cache replay, read-only visit); a T1 continuation of another
//      search may rebuild or free that tile meanwhile. While a flush runs, every subspace such a rebuild / destruction drops
//      gets a +1 hold until the flush ends; linked ones are already held past the flush by nav_ss_fix (until the next frame
//      start). The old subspaces then die at the end of the flush instead of mid-flush: no use-after-free, same objects as
//      the serial order would have seen. Server thread only (workers never rebuild: tripwires).
static std::vector<uint8_t*>* g_flushHold;
static void flush_hold_tile(uint64_t td) {
    if (!g_inFlush || GetCurrentThreadId() != g_serverTid) return;
    if (!g_flushHold) { g_flushHold = new std::vector<uint8_t*>(); g_flushHold->reserve(4096); }
    uint8_t* data = (uint8_t*)td;
    for (int y = 0; y < 16; y++) {
        SpRaw* b = *(SpRaw**)(data + 0x848 + y * 0x18);
        SpRaw* e = *(SpRaw**)(data + 0x848 + y * 0x18 + 8);
        for (SpRaw* p = b; p && p != e; p++) {
            if (!p->ptr || !p->rep) continue;
            if (g_ssFixOn && *(SpRaw**)(p->ptr + 0x30) != *(SpRaw**)(p->ptr + 0x38)) continue;   // linked: nav_ss_fix holds it
            _InterlockedIncrement((volatile long*)(p->rep + 8));
            g_flushHold->push_back(p->rep);
        }
    }
}
static void flush_hold_release() {                        // end of the flush (main thread, no worker running)
    if (!g_flushHold || g_flushHold->empty()) return;
    InterlockedAdd64(&g_flushHeldTotal, (LONG64)g_flushHold->size());
    for (uint8_t* r : *g_flushHold) sp_decref(r);
    g_flushHold->clear();
}
static uint64_t hk_td_rebuild(uint64_t td, uint64_t b, uint64_t c, uint64_t d) {
    flush_hold_tile(td);                                 // v7: during a flush, hold what the rebuild drops (unlinked ones)
    if (g_ssFixOn) ss_hold_tile(td);                     // the old subspaces, before the rebuild drops them
    uint64_t r = g_tdRebuildOrig(td, b, c, d);
    if (g_ecGen && ec_nav_hook_thread(ec_td_grid(td))) { ec_gen_new(td); g_ecNavMut++; }
    return r;
}
static uint64_t hk_td_ctor(uint64_t td, uint64_t tile, uint64_t c, uint64_t d) {
    uint64_t r = g_tdCtorOrig(td, tile, c, d);
    if (g_ecGen && ec_nav_hook_thread(peek_u64_seh(tile + 0x10))) { ec_gen_new(td); g_ecNavMut++; }
    return r;
}
static uint64_t hk_td_dtor(uint64_t td, uint64_t b, uint64_t c, uint64_t d) {
    if (g_ecGen && ec_nav_hook_thread(ec_td_grid(td))) { ec_gen_new(td); g_ecNavMut++; }
    flush_hold_tile(td);                                 // v7: during a flush, hold what the destructor drops (unlinked ones)
    if (g_ssFixOn) ss_hold_tile(td);                     // its subspaces, before the destructor drops them
    return g_tdDtorOrig(td, b, c, d);
}
// ---- nav-grid subspace leak check (nav_ss_count=1; docs\roadmap.md section 5, static RE in docs\re_astar_hotloop.md):
//      make_shared<radiant::phys::Subspace> = std::_Ref_count_obj<Subspace> ctor 0x670110 (one 0x58-byte block, the
//      Subspace at +0x10, its link vector at +0x40); _Destroy 0x672860 runs when the use count reaches 0 (and releases the
//      links). Linked subspaces hold each other (0x671780 pushes A->B and B->A): if they are never destroyed, the
//      created-minus-destroyed count grows with every tile rebuild. Counting only.
static const Site kSiteSsCtor = { 0x670110, {0x48,0x89,0x5C,0x24,0x10,0x48,0x89,0x6C,0x24,0x18,0x56,0x57,0x41,0x56,0x48,0x83}, 5, "Subspace make_shared" };
static const Site kSiteSsDestroy = { 0x672860, {0x40,0x53,0x48,0x83,0xEC,0x20,0x48,0x8D,0x59,0x40,0x48,0x8B,0x49,0x40,0x48,0x85}, 6, "Subspace _Destroy" };
static gen4_t g_ssCtorOrig, g_ssDestroyOrig;
static volatile LONG64 g_ssCreated, g_ssDestroyed;
static uint64_t hk_ss_ctor(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    InterlockedIncrement64(&g_ssCreated);
    return g_ssCtorOrig(a, b, c, d);
}
static uint64_t hk_ss_destroy(uint64_t cb, uint64_t b, uint64_t c, uint64_t d) {
    InterlockedIncrement64(&g_ssDestroyed);
    return g_ssDestroyOrig(cb, b, c, d);
}

static uint64_t hk_tile_dtor(uint64_t tile, uint64_t b, uint64_t c, uint64_t d) {   // grid teardown: GridTile pointers in entries die
    if (ec_nav_hook_thread(peek_u64_seh(tile + 0x10))) {
        if (g_ecIdx) { ec_flush(); g_ecNavMut++; }
        if (g_mm && g_mmStoredSinceClear) { memset(g_mm, 0, kMmSlots * sizeof(MmEnt)); g_mmStoredSinceClear = 0; }
    }
    return g_tileDtorOrig(tile, b, c, d);
}
static void ec_log() {
    uint64_t lookups = g_ec.hits + g_ec.misses;
    logf("A* edge cache: calls %llu (no border %llu), hits %llu (%.1f%%), misses %llu, stored %llu, not stored %llu, stale at lookup %llu, "
         "stale mid-replay %llu, segments replayed %llu, elems %llu, flushes %llu, arena %.1f MB, verified %llu, MISMATCHES %llu, foreign %llu "
         "(other grids %llu)%s",
         (unsigned long long)g_ec.calls, (unsigned long long)g_ec.noBorder, (unsigned long long)g_ec.hits, lookups ? 100.0 * g_ec.hits / lookups : 0.0,
         (unsigned long long)g_ec.misses, (unsigned long long)g_ec.stored, (unsigned long long)g_ec.fillNoStore, (unsigned long long)g_ec.invalidFirst,
         (unsigned long long)g_ec.invalidMid, (unsigned long long)g_ec.segReplayed, (unsigned long long)g_ec.replayedElems, (unsigned long long)g_ec.flushes,
         g_ecArenaUsed / 1048576.0, (unsigned long long)g_ec.verified, (unsigned long long)g_ec.mismatches, (unsigned long long)g_ec.foreign,
         (unsigned long long)g_ecForeignOther, g_ecOff ? "  [OFF]" : "");
    for (int m = 1; m >= 0; m--)                           // A* cost per expansion, per A/B mode (1 = cache on)
        logf("A* A/B mode %d: work %.1f ms, Work calls %llu (%.1f us/call), expansions %llu (%.2f us/expansion)", m, ticks_to_ms(g_abAstarTicks[m]),
             (unsigned long long)g_abAstarCalls[m], g_abAstarCalls[m] ? 1000.0 * ticks_to_ms(g_abAstarTicks[m]) / g_abAstarCalls[m] : 0.0,
             (unsigned long long)g_abAstarExp[m], g_abAstarExp[m] ? 1000.0 * ticks_to_ms(g_abAstarTicks[m]) / g_abAstarExp[m] : 0.0);
}
static uint64_t hk_topo_wake(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    uint64_t r = g_topoWakeOrig(a, b, c, d);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    int64_t dt = q1.QuadPart - q0.QuadPart;
    InterlockedIncrement64(&g_topoWakeCalls); InterlockedAdd64(&g_topoWakeTicks, dt);
    if (dt > g_topoWakeMaxTicks) g_topoWakeMaxTicks = dt;
    g_topoLastMs = (int64_t)ms_since_start();
    return r;
}
// ---- Topology-change finder wake fix (topo_wake_fix=1). FUN_1807780c0 snapshots the item-path-finder registry
//      (engine+0x262C9B0) and the item-finder registry (engine+0x395FE50), then for EVERY finder copies the whole registry
//      twice to test membership - and compares the find() result of one copy with end() of the OTHER copy, so the test
//      is always true (C++ `GetSet().find(x) != GetSet().end()` with a by-value getter). O(N^2) node allocations per call:
//      avg 55 ms, max 318 ms, ~127 GB of churn per half hour. Replacement: one snapshot per registry, membership checked
//      on the LIVE registry with the engine's own find (0x7915F0 / 0x7914C0), same wake calls in the same order
//      (ipf: vtbl(e+8)[2](e+8) as at 0x77883C; itf: vtbl(e)[2](e) as at 0x778955), Simulation+0x1488 state kept.
static const uint32_t kRvaIpfSet = 0x262C9B0, kRvaItfSet = 0x395FE50, kRvaIpfFind = 0x7915F0, kRvaItfFind = 0x7914C0;
typedef void* (*setfind_t)(void* set, uintptr_t* out, const uintptr_t* key);
typedef void (*wake_t)(uintptr_t self);
static volatile LONG64 g_topoWakeWoken, g_topoWakeSkipped;
static void topo_snapshot(uintptr_t set, std::vector<uintptr_t>& out) {
    uintptr_t head = *(uintptr_t*)(set + 8); size_t n = *(size_t*)(set + 0x10);
    out.clear(); out.reserve(n);
    size_t k = 0;
    for (uintptr_t node = *(uintptr_t*)head; node != head && k <= n; node = *(uintptr_t*)node, k++) out.push_back(*(uintptr_t*)(node + 0x10));
}
static inline bool topo_contains(uintptr_t set, setfind_t find, uintptr_t elem) {
    uintptr_t res = 0; find((void*)set, &res, &elem);
    return res != *(uintptr_t*)(set + 8);                  // find returns the list head (end) when absent
}
static uint64_t hk_topo_wake_fast(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    uintptr_t sim = *(uintptr_t*)(g_engBase + kRvaSimSingleton);
    if (!sim) return g_topoWakeOrig(a, b, c, d);           // the original creates the singleton
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    LONG old = InterlockedExchange((volatile LONG*)(sim + 0x1488), 4);
    struct Restore { uintptr_t s; LONG v; ~Restore() { InterlockedExchange((volatile LONG*)(s + 0x1488), v); } } restore{ sim, old };
    uintptr_t ipfSet = g_engBase + kRvaIpfSet, itfSet = g_engBase + kRvaItfSet;
    setfind_t ipfFind = (setfind_t)(g_engBase + kRvaIpfFind), itfFind = (setfind_t)(g_engBase + kRvaItfFind);
    std::vector<uintptr_t> ipfs, itfs;
    topo_snapshot(ipfSet, ipfs); topo_snapshot(itfSet, itfs);
    LONG64 woken = 0, skipped = 0;
    for (uintptr_t e : ipfs) {
        if (!topo_contains(ipfSet, ipfFind, e)) { skipped++; continue; }
        uintptr_t o = e + 8; ((wake_t)(*(uintptr_t*)(*(uintptr_t*)o + 0x10)))(o); woken++;
    }
    for (uintptr_t e : itfs) {
        if (!topo_contains(itfSet, itfFind, e)) { skipped++; continue; }
        ((wake_t)(*(uintptr_t*)(*(uintptr_t*)e + 0x10)))(e); woken++;
    }
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    int64_t dt = q1.QuadPart - q0.QuadPart;
    InterlockedIncrement64(&g_topoWakeCalls); InterlockedAdd64(&g_topoWakeTicks, dt);
    if (dt > g_topoWakeMaxTicks) g_topoWakeMaxTicks = dt;
    InterlockedAdd64(&g_topoWakeWoken, woken); InterlockedAdd64(&g_topoWakeSkipped, skipped);
    g_topoLastMs = (int64_t)ms_since_start();
    return 0;
}
// ---- Lua event dispatch copy (event_copy_fix=1). EventManager::trigger's dispatch lambda (0x180FEEBE0) copies the event's
//      listener table (EASTL hashtable: +0 int, +8 buckets, +0x10 bucket count, +0x18 size, +0x20, +0x28 int; node 0x18 =
//      {ptr, shared ctrl, next}) with FUN_180fe7f60 before calling the listeners, then only iterates and frees the copy.
//      EASTL tables never shrink, so an event that once had many listeners copies a ~150 KB zeroed bucket array per
//      trigger (7.7 GB churn / 23 min). Replacement: identical nodes in identical order, chained in bucket 0 of a 2-bucket
//      array (count 2 so the dispatcher's "free buckets if count > 1" frees it). Only caller: the dispatch lambda.
static const Site kSiteListenerCopy = { 0xFE7F60, {0x4C,0x8B,0xDC,0x49,0x89,0x53,0x10,0x56,0x57,0x41,0x55,0x41,0x56,0x48,0x83,0xEC}, 7, "lua::events listener table copy" };
static const uint32_t kRvaEmptyBuckets = 0x23F3360;
static gen4_t g_listenerCopyOrig; static volatile LONG64 g_evCopies, g_evCopyBucketsSaved;
static uint64_t hk_listener_copy(uint64_t dstp, uint64_t srcp, uint64_t c, uint64_t d) {
    uint8_t* dst = (uint8_t*)dstp; const uint8_t* src = (const uint8_t*)srcp;
    uint64_t srcBuckets = *(const uint64_t*)(src + 0x10), srcCount = *(const uint64_t*)(src + 0x18);
    *(uint32_t*)dst = *(const uint32_t*)src;
    *(uint64_t*)(dst + 0x10) = srcBuckets;
    *(uint64_t*)(dst + 0x18) = srcCount;
    *(uint64_t*)(dst + 0x20) = *(const uint64_t*)(src + 0x20);
    *(uint32_t*)(dst + 0x28) = *(const uint32_t*)(src + 0x28);
    if (srcCount == 0) {                                    // same as the original's empty branch
        *(uint64_t*)(dst + 0x10) = 1; *(uintptr_t*)(dst + 8) = g_engBase + kRvaEmptyBuckets;
        *(uint64_t*)(dst + 0x18) = 0; *(uint32_t*)(dst + 0x28) = 0;
        return dstp;
    }
    uintptr_t* nb = (uintptr_t*)g_engNew(3 * sizeof(uintptr_t));
    nb[0] = 0; nb[1] = 0; nb[2] = (uintptr_t)-1;            // [chain, empty, end marker]
    *(uintptr_t**)(dst + 8) = nb; *(uint64_t*)(dst + 0x10) = 2;
    uintptr_t* tail = &nb[0];
    const uintptr_t* sb = *(const uintptr_t* const*)(src + 8);
    for (uint64_t b = 0; b < srcBuckets; b++)
        for (const uintptr_t* n = (const uintptr_t*)sb[b]; n; n = (const uintptr_t*)n[2]) {
            uintptr_t* m = (uintptr_t*)g_engNew(0x18);
            m[0] = n[0]; m[1] = n[1]; m[2] = 0;
            if (m[1]) InterlockedIncrement((volatile LONG*)(m[1] + 8));   // shared_ptr copy
            *tail = (uintptr_t)m; tail = &m[2];
        }
    InterlockedIncrement64(&g_evCopies); InterlockedAdd64(&g_evCopyBucketsSaved, (LONG64)srcBuckets - 2);
    return dstp;
}
// ---- astar_log=2 history (idle-swing diagnostic, 2026-11-18): every 10 s the snapshot thread APPENDS the window's deltas to
//      astar_history.tsv: one "total" row and one row per requesting action (first Lua frame outside
//      stonehearth/components/pathfinder/), the top 40 by A* work in the window, the rest summed. work_ms / slices are charged
//      when the work runs (job hook); the outcome columns when the segment ends (solved, cancelled = last destination removed
//      mid-search, cost bound, destroyed = Lua destroy() mid-search, restart = closed set thrown away, other = the remaining
//      kinds). Join with timeline.tsv / jobs_timeline.tsv (per second, same t_s clock) to compare busy and quiet windows.
//      astar_log_book=1: handler_n / handler_ms = the outcome handlers (OnSolved / OnExhausted + their Lua) inside A* slices,
//      not in work_ms (work_ms + handler_ms = the A* job time of tracked pathfinders).
struct HistAgg { double workMs = 0; uint64_t works = 0, created = 0; uint64_t kindN[PK_N] = {}; double kindMs[PK_N] = {}; uint64_t hN = 0; double hMs = 0; };
static void hist_add(HistAgg& a, const HistAgg& b, double sign) {
    a.workMs += sign * b.workMs; a.works += (uint64_t)((int64_t)sign * (int64_t)b.works); a.created += (uint64_t)((int64_t)sign * (int64_t)b.created);
    a.hN += (uint64_t)((int64_t)sign * (int64_t)b.hN); a.hMs += sign * b.hMs;
    for (int k = 0; k < PK_N; k++) { a.kindN[k] += (uint64_t)((int64_t)sign * (int64_t)b.kindN[k]); a.kindMs[k] += sign * b.kindMs[k]; }
}
static void hist_row(FILE* f, double tS, const char* row, size_t live, const HistAgg& d, const char* key) {
    const int other[] = { PK_ENDED, PK_UNREACH, PK_NOSEED, PK_MAXSTEPS, PK_MANAGED, PK_OTHER };
    uint64_t on = 0; double oms = 0; for (int k : other) { on += d.kindN[k]; oms += d.kindMs[k]; }
    fprintf(f, "%.1f\t%s\t%zu\t%.1f\t%llu\t%llu\t%llu\t%.1f\t%llu\t%.1f\t%llu\t%.1f\t%llu\t%.1f\t%llu\t%.1f\t%llu\t%.1f\t%llu\t%.1f\t%s\n", tS, row, live, d.workMs,
            (unsigned long long)d.works, (unsigned long long)d.created,
            (unsigned long long)d.kindN[PK_SOLVED], d.kindMs[PK_SOLVED], (unsigned long long)d.kindN[PK_CANCELLED], d.kindMs[PK_CANCELLED],
            (unsigned long long)d.kindN[PK_COSTBOUND], d.kindMs[PK_COSTBOUND], (unsigned long long)d.kindN[PK_DTOR], d.kindMs[PK_DTOR],
            (unsigned long long)d.kindN[PK_RESTART], d.kindMs[PK_RESTART], (unsigned long long)on, oms, (unsigned long long)d.hN, d.hMs, key);
}
static void astar_log_history() {
    if (!g_pfSites) return;
    static std::unordered_map<std::string, HistAgg>* prev = new std::unordered_map<std::string, HistAgg>();
    static HistAgg prevTotal; static bool header;
    std::unordered_map<std::string, HistAgg> cur; HistAgg total; size_t live;
    AcquireSRWLockShared(&g_pfLock);
    for (auto& e : *g_pfSites) {
        const PfSite& s = *e.second; HistAgg& a = cur[s.action];
        a.workMs += s.workMs; a.works += s.works; a.created += s.created; a.hN += s.hN; a.hMs += s.hMs;
        for (int k = 0; k < PK_N; k++) { a.kindN[k] += s.kindN[k]; a.kindMs[k] += s.kindMs[k]; }
    }
    for (int k = 0; k < PK_N; k++) { total.kindN[k] = g_pk[k].n; total.kindMs[k] = g_pk[k].workMs; total.hN += g_pk[k].hN; total.hMs += g_pk[k].hMs; }   // incl. untracked pathfinders
    live = g_pfs->size();
    ReleaseSRWLockShared(&g_pfLock);
    for (auto& e : cur) { total.workMs += e.second.workMs; total.works += e.second.works; total.created += e.second.created; }
    std::vector<std::pair<std::string, HistAgg>> d; d.reserve(cur.size());
    for (auto& e : cur) {
        HistAgg x = e.second; auto p = prev->find(e.first);
        if (p != prev->end()) hist_add(x, p->second, -1.0);
        bool any = x.workMs > 0.05 || x.created || x.hN; for (int k = 0; k < PK_N && !any; k++) any = x.kindN[k] != 0;
        if (any) d.push_back({ e.first, x });
    }
    HistAgg dt = total; hist_add(dt, prevTotal, -1.0);
    *prev = std::move(cur); prevTotal = total;
    std::sort(d.begin(), d.end(), [](const std::pair<std::string, HistAgg>& x, const std::pair<std::string, HistAgg>& y) { return x.second.workMs > y.second.workMs; });
    FILE* f = open_run_file(L"astar_history.tsv", L"a");
    if (!f) return;
    if (!header) {
        header = true;
        fprintf(f, "t_s\trow\tlive_pf\twork_ms\tslices\tcreated\tsolved_n\tsolved_ms\tcancelled_n\tcancelled_ms\tcostbound_n\tcostbound_ms\t"
                   "destroyed_n\tdestroyed_ms\trestart_n\trestart_ms\tother_n\tother_ms\thandler_n\thandler_ms\taction\n");
    }
    double tS = ms_since_start() / 1000.0;
    hist_row(f, tS, "total", live, dt, "all");
    HistAgg rest; size_t nRest = 0;
    for (size_t i = 0; i < d.size(); i++) {
        if (i < 40) hist_row(f, tS, "action", live, d[i].second, d[i].first.c_str());
        else { hist_add(rest, d[i].second, 1.0); nRest++; }
    }
    if (nRest) { char k[64]; _snprintf_s(k, sizeof(k), _TRUNCATE, "(%zu more actions)", nRest); hist_row(f, tS, "rest", live, rest, k); }
    fclose(f);
}
static void astar_log_dump() {                            // snapshot thread, every minute: cumulative per site
    if (!g_pfSites) return;
    std::vector<PfSite> v; size_t live = 0;
    AcquireSRWLockShared(&g_pfLock);
    v.reserve(g_pfSites->size()); for (auto& e : *g_pfSites) v.push_back(*e.second); live = g_pfs->size();
    ReleaseSRWLockShared(&g_pfLock);
    std::sort(v.begin(), v.end(), [](const PfSite& x, const PfSite& y) { return x.workMs > y.workMs; });
    FILE* f = open_run_file(L"astar_sites.tsv", L"w");
    if (!f) return;
    fprintf(f, "# t_s %.1f  live pathfinders %zu  topology-wake calls %lld, %.1f ms total, max %.2f ms\n", ms_since_start() / 1000.0, live,
            (long long)g_topoWakeCalls, ticks_to_ms(g_topoWakeTicks), ticks_to_ms(g_topoWakeMaxTicks));
    fprintf(f, "work_ms\tworks\tcreated\tdestroyed\tsolved\tfailed\trestarts\tnever_solved\twasted_ms\tavg_life_s\tsolved_ms\tunreach_n\tunreach_ms\tcostbound_n\tcostbound_ms\t"
               "cancelled_n\tcancelled_ms\trestart_lost_ms\tdtor_ms\thandler_n\thandler_ms\ttail_ms\tsite | name\n");
    for (auto& s : v) fprintf(f, "%.1f\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%.1f\t%.1f\t%.1f\t%llu\t%.1f\t%llu\t%.1f\t%llu\t%.1f\t%.1f\t%.1f\t%llu\t%.1f\t%.1f\t%s\n", s.workMs, (unsigned long long)s.works,
                              (unsigned long long)s.created, (unsigned long long)s.destroyed, (unsigned long long)s.solved, (unsigned long long)s.exhausted,
                              (unsigned long long)s.restarts, (unsigned long long)s.neverSolved, s.wastedMs, s.destroyed ? s.lifeS / s.destroyed : 0.0,
                              s.kindMs[PK_SOLVED], (unsigned long long)(s.kindN[PK_UNREACH] + s.kindN[PK_NOSEED]), s.kindMs[PK_UNREACH] + s.kindMs[PK_NOSEED],
                              (unsigned long long)s.kindN[PK_COSTBOUND], s.kindMs[PK_COSTBOUND], (unsigned long long)s.kindN[PK_CANCELLED], s.kindMs[PK_CANCELLED],
                              s.kindMs[PK_RESTART], s.kindMs[PK_DTOR], (unsigned long long)s.hN, s.hMs, s.tailMs, s.key.c_str());
    fclose(f);
    // outcome classes, topology validation, restart reasons
    PkAgg pk[PK_N]; std::vector<std::pair<uint64_t, RsAgg>> rs; uint64_t pc, pe, pcc, pwc, prg; size_t reps;
    AcquireSRWLockShared(&g_pfLock);
    for (int k = 0; k < PK_N; k++) pk[k] = g_pk[k];
    for (auto& e : *g_rs) rs.push_back(e);
    pc = g_pathsChecked; pe = g_pathEdges; pcc = g_pathColorChanges; pwc = g_pathsWithChange; prg = g_pathRootGoalDiff; reps = g_rep->size();
    double openMs = 0, sliceMs = g_bookSliceMs;            // astar_log_book balance: slices = outcomes + handlers + open segments
    if (g_astarBook) for (auto& e : *g_pfs) openMs += e.second.segMs;
    ReleaseSRWLockShared(&g_pfLock);
    f = open_run_file(L"astar_outcomes.tsv", L"w");
    if (!f) return;
    double kinds = 0, handlers = 0; uint64_t handlerN = 0;
    for (int k = 0; k < PK_N; k++) { kinds += pk[k].workMs; handlers += pk[k].hMs; handlerN += pk[k].hN; }
    const double total = kinds + handlers;
    fprintf(f, "# t_s %.1f  A* work %.1f ms  topology epochs %lld  repeat keys %zu\n", ms_since_start() / 1000.0, total, (long long)g_topoWakeCalls, reps);
    if (g_astarBook)
        fprintf(f, "# booking: astar_log_book=1 (slice split at each outcome; handlers = OnSolved / OnExhausted incl. their Lua, own row). "
                   "Balance: slices %.1f ms = outcomes %.1f + handlers %.1f + open segments %.1f (diff %.2f ms)\n",
                sliceMs, kinds, handlers, openMs, sliceMs - kinds - handlers - openMs);
    else fprintf(f, "# booking: astar_log_book=0 (old: a slice's whole time goes to the segment open when it returns)\n");
    fprintf(f, "# solved-path topology check: %llu paths, %llu edges, %llu edges crossing colors, %llu paths with a crossing, %llu root/goal color differ\n",
            (unsigned long long)pc, (unsigned long long)pe, (unsigned long long)pcc, (unsigned long long)pwc, (unsigned long long)prg);
    fprintf(f, "kind\tn\twork_ms\twork_pct\tavg_ms\tavg_closed\trep5\trep5_ms\trep5_same_epoch\trep30\trep30_ms");
    for (int t = 1; t < TV_N; t++) fprintf(f, "\ttv_%s", kTvName[t]);
    fprintf(f, "\thandler_n\thandler_ms\thandler_pct\thandler_avg_ms\tpart_n\tpart_ms\ttail_ms\n");
    for (int k = 0; k < PK_N; k++) {
        const PkAgg& a = pk[k];
        fprintf(f, "%s\t%llu\t%.1f\t%.1f\t%.3f\t%.1f\t%llu\t%.1f\t%llu\t%llu\t%.1f", kPkName[k], (unsigned long long)a.n, a.workMs, total > 0 ? 100.0 * a.workMs / total : 0.0,
                a.n ? a.workMs / a.n : 0.0, a.n ? (double)a.closed / a.n : 0.0, (unsigned long long)a.rep5, a.rep5Ms, (unsigned long long)a.rep5SameEpoch,
                (unsigned long long)a.rep30, a.rep30Ms);
        for (int t = 1; t < TV_N; t++) fprintf(f, "\t%llu", (unsigned long long)a.tv[t]);
        fprintf(f, "\t%llu\t%.1f\t%.1f\t%.3f\t%llu\t%.1f\t%.1f\n", (unsigned long long)a.hN, a.hMs, total > 0 ? 100.0 * a.hMs / total : 0.0, a.hN ? a.hMs / a.hN : 0.0,
                (unsigned long long)a.partN, a.partMs, a.tailMs);
    }
    if (g_astarBook) {                                     // the handlers as one row of the same table (work_pct of the same total)
        fprintf(f, "outcome_handlers\t%llu\t%.1f\t%.1f\t%.3f\t0.0\t0\t0.0\t0\t0\t0.0", (unsigned long long)handlerN, handlers, total > 0 ? 100.0 * handlers / total : 0.0,
                handlerN ? handlers / handlerN : 0.0);
        for (int t = 1; t < TV_N; t++) fprintf(f, "\t0");
        fprintf(f, "\t%llu\t%.1f\t%.1f\t%.3f\t0\t0.0\t0.0\n", (unsigned long long)handlerN, handlers, total > 0 ? 100.0 * handlers / total : 0.0, handlerN ? handlers / handlerN : 0.0);
    }
    std::sort(rs.begin(), rs.end(), [](const std::pair<uint64_t, RsAgg>& x, const std::pair<uint64_t, RsAgg>& y) { return x.second.acted + x.second.noop > y.second.acted + y.second.noop; });
    fprintf(f, "\nrestart_reason\tacted\tnoop\tlost_ms\tavg_closed_lost\tprev_solved\tprev_ended\tprev_cancelled\tprev_unreach\tprev_noseed\tprev_costbound\tprev_managed\tprev_restart\tprev_none\n");
    for (auto& e : rs) {
        char txt[160]; copy_cstr_seh((const char*)e.first, txt, sizeof(txt));
        const RsAgg& a = e.second;
        fprintf(f, "%s\t%llu\t%llu\t%.1f\t%.1f\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\n", e.first ? txt : "(null)", (unsigned long long)a.acted,
                (unsigned long long)a.noop, a.lostMs, a.acted ? (double)a.closed / a.acted : 0.0, (unsigned long long)a.prev[PK_SOLVED], (unsigned long long)a.prev[PK_ENDED],
                (unsigned long long)a.prev[PK_CANCELLED], (unsigned long long)a.prev[PK_UNREACH], (unsigned long long)a.prev[PK_NOSEED], (unsigned long long)a.prev[PK_COSTBOUND],
                (unsigned long long)a.prev[PK_MANAGED], (unsigned long long)a.prev[PK_RESTART], (unsigned long long)a.prev[PK_N]);
    }
    if (g_spOn) {                                          // astar_skip_probe
        SpAgg sp[2][SP_N]; std::vector<std::pair<uint64_t, DcAgg>> dc; uint64_t acts, targets, active;
        AcquireSRWLockShared(&g_pfLock);
        for (int t = 0; t < 2; t++) for (int k = 0; k < SP_N; k++) sp[t][k] = g_sp[t][k];
        for (auto& e : *g_dc) dc.push_back(e);
        acts = g_spBboxActs; targets = g_spTargets; active = g_spActive;
        ReleaseSRWLockShared(&g_pfLock);
        fprintf(f, "\n# skip probe: %llu bbox restarts acted, %llu comparisons started, %llu still running\n",
                (unsigned long long)acts, (unsigned long long)targets, (unsigned long long)active);
        fprintf(f, "skip_probe_trigger\tclass\tn\tlost_ms\tavg_closed_lost\tavg_batch\n");
        double eqMs = 0, allMs = 0; uint64_t eqN = 0, allN = 0;
        for (int t = 0; t < 2; t++) for (int k = 0; k < SP_N; k++) {
            const SpAgg& a = sp[t][k]; allN += a.n; allMs += a.lostMs; if (k == SP_EQUIV) { eqN += a.n; eqMs += a.lostMs; }
            fprintf(f, "%s\t%s\t%llu\t%.1f\t%.1f\t%.2f\n", t ? "other reason" : "added destination", kSpName[k], (unsigned long long)a.n, a.lostMs,
                    a.n ? (double)a.closed / a.n : 0.0, a.n ? (double)a.batch / a.n : 0.0);
        }
        std::sort(dc.begin(), dc.end(), [](const std::pair<uint64_t, DcAgg>& x, const std::pair<uint64_t, DcAgg>& y) { return x.second.calls > y.second.calls; });
        fprintf(f, "\ndst_changed_reason\tcalls\trestart_pending\texhausted\tnot_started\teligible\trestarted_bbox\tended_a_comparison\n");
        for (auto& e : dc) {
            char txt[160]; copy_cstr_seh((const char*)e.first, txt, sizeof(txt));
            const DcAgg& a = e.second;
            fprintf(f, "%s\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\t%llu\n", e.first ? txt : "(null)", (unsigned long long)a.calls, (unsigned long long)a.pending,
                    (unsigned long long)a.exhausted, (unsigned long long)a.notStarted, (unsigned long long)a.eligible, (unsigned long long)a.restarted,
                    (unsigned long long)a.endedTarget);
        }
        logf("A* skip probe: %llu bbox restarts, %llu compared: EQUIVALENT %llu (%.1f s lost work) of %llu resolved (%.1f s), %llu running",
             (unsigned long long)acts, (unsigned long long)targets, (unsigned long long)eqN, eqMs / 1000.0, (unsigned long long)allN, allMs / 1000.0,
             (unsigned long long)active);
        if (g_rcOn) {                                      // astar_skip_probe=2: did the notified region change?
            std::vector<std::pair<uint64_t, RcRow>> rc;
            AcquireSRWLockShared(&g_pfLock);
            for (auto& e : *g_rc) rc.push_back(e);
            ReleaseSRWLockShared(&g_pfLock);
            std::sort(rc.begin(), rc.end(), [](const std::pair<uint64_t, RcRow>& x, const std::pair<uint64_t, RcRow>& y) {
                uint64_t a = 0, b = 0; for (int k = 0; k < DRC_N; k++) { a += x.second.a[k].calls; b += y.second.a[k].calls; } return a > b; });
            fprintf(f, "\ndst_region_reason\tregion\tcalls\teligible\trestarted_bbox\tlost_ms\n");
            uint64_t idR = 0, allR = 0; double idMs = 0, allMs2 = 0;
            for (auto& e : rc) {
                char txt[160]; copy_cstr_seh((const char*)e.first, txt, sizeof(txt));
                for (int k = 0; k < DRC_N; k++) {
                    const RcAgg& a = e.second.a[k];
                    allR += a.restarted; allMs2 += a.lostMs; if (k == DRC_IDENT) { idR += a.restarted; idMs += a.lostMs; }
                    if (!a.calls) continue;
                    fprintf(f, "%s\t%s\t%llu\t%llu\t%llu\t%.1f\n", e.first ? txt : "(null)", kRcName[k], (unsigned long long)a.calls,
                            (unsigned long long)a.eligible, (unsigned long long)a.restarted, a.lostMs);
                }
            }
            logf("A* dst region probe: bbox restarts after a notification whose region did NOT change: %llu of %llu (%.1f of %.1f s lost work)",
                 (unsigned long long)idR, (unsigned long long)allR, idMs / 1000.0, allMs2 / 1000.0);
        }
    }
    fclose(f);
    aw_dump();                                             // astar_waste_probe: astar_waste.tsv
}

// ---- UI event queue bound (ui_event_coalesce=1): every traced object change queues a full JSON copy for the UI session
//      (HttpReactor+0x08 session -> event array); a UI that stops polling (hung / dead renderer) makes it grow without
//      bound (+1.6 GB in 4 min, run 205635). Trace progress events are coalesced per (session, call_id): at most one
//      queued + one held "latest" payload; the held one is appended right before GetEvents drains, and flushed before a
//      done/fail for the same call_id (order kept). Removed sessions are remembered and their trace events dropped.
//      Client thread only. docs\ui_event_queue_fix_spec.md (design A).
static const Site kSiteQueueCallEvent = { 0x1104220, {0x48,0x8B,0xC4,0x4C,0x89,0x40,0x18,0x48,0x89,0x48,0x08,0x55,0x56,0x57,0x41,0x54}, 7, "HttpReactor::QueueCallEvent(trace)" };
static const Site kSiteGetEvents      = { 0x11068F0, {0x48,0x8B,0xC4,0x4C,0x89,0x40,0x18,0x48,0x89,0x50,0x10,0x55,0x56,0x57,0x41,0x54}, 7, "HttpReactor::GetEvents" };
static const Site kSiteRemoveSession  = { 0x1108E40, {0x48,0x89,0x5C,0x24,0x18,0x48,0x89,0x54,0x24,0x10,0x57,0x48,0x83,0xEC,0x20,0x48}, 5, "HttpReactor::RemoveSession" };
static const uint32_t kRvaJsonNodeRelease = 0x1B3030;
typedef void (*jsonrel_t)(uint64_t* node);
struct EvCap { uint64_t reactor; int32_t callId; int32_t pad; uint64_t session; };
struct EvKey { uint64_t session; int32_t callId; bool operator==(const EvKey& o) const { return session == o.session && callId == o.callId; } };
struct EvKeyHash { size_t operator()(const EvKey& k) const { return std::hash<uint64_t>()(k.session * 0x9E3779B97F4A7C15ull ^ (uint32_t)k.callId); } };
struct EvSt { bool queued = false; uint64_t pending = 0; EvCap cap = {}; };
static std::unordered_map<EvKey, EvSt, EvKeyHash>* g_ev;
static std::unordered_set<uint64_t>* g_evDead;
static gen4_t g_qceOrig, g_getEventsOrig, g_removeSessionOrig;
static volatile LONG64 g_evCoalesced, g_evFlushed, g_evDeadDrops, g_evPassed;
static inline void ev_release(uint64_t* slot) { if (*slot) { ((jsonrel_t)(g_engBase + kRvaJsonNodeRelease))(slot); *slot = 0; } }
static uint64_t hk_qce_trace(uint64_t cap, uint64_t type, uint64_t payload, uint64_t r9) {
    EvCap c; memcpy(&c, (const void*)cap, sizeof(c));
    if (g_evDead->count(c.session)) { ev_release((uint64_t*)payload); InterlockedIncrement64(&g_evDeadDrops); return 0; }
    const char* t = (const char*)type;
    EvKey k{ c.session, c.callId };
    if (!strcmp(t, "radiant_call_progress")) {
        EvSt& st = (*g_ev)[k];
        st.cap = c;
        if (!st.queued) { uint64_t r = g_qceOrig(cap, type, payload, r9); st.queued = true; InterlockedIncrement64(&g_evPassed); return r; }
        uint64_t p = *(uint64_t*)payload; *(uint64_t*)payload = 0;   // we own this ref now
        ev_release(&st.pending);
        st.pending = p; InterlockedIncrement64(&g_evCoalesced);
        return 0;
    }
    if (!strcmp(t, "radiant_call_done") || !strcmp(t, "radiant_call_fail")) {
        auto it = g_ev->find(k);
        if (it != g_ev->end() && it->second.pending) {
            g_qceOrig((uint64_t)&it->second.cap, (uint64_t)"radiant_call_progress", (uint64_t)&it->second.pending, 0);   // consumes it
            it->second.pending = 0; InterlockedIncrement64(&g_evFlushed);
        }
        uint64_t r = g_qceOrig(cap, type, payload, r9);
        it = g_ev->find(k); if (it != g_ev->end()) g_ev->erase(it);
        return r;
    }
    return g_qceOrig(cap, type, payload, r9);
}
static uint64_t hk_get_events(uint64_t reactor, uint64_t out, uint64_t session, uint64_t r9) {
    g_evDead->erase(session);                               // a polling session is alive
    for (auto& e : *g_ev)
        if (e.first.session == session && e.second.pending) {
            g_qceOrig((uint64_t)&e.second.cap, (uint64_t)"radiant_call_progress", (uint64_t)&e.second.pending, 0);
            e.second.pending = 0; InterlockedIncrement64(&g_evFlushed);
        }
    uint64_t r = g_getEventsOrig(reactor, out, session, r9);
    for (auto it = g_ev->begin(); it != g_ev->end();) {
        if (it->first.session == session) { it->second.queued = false; if (!it->second.pending) { it = g_ev->erase(it); continue; } }
        ++it;
    }
    return r;
}
static uint64_t hk_remove_session(uint64_t reactor, uint64_t session, uint64_t c, uint64_t d) {
    for (auto it = g_ev->begin(); it != g_ev->end();) {
        if (it->first.session == session) { ev_release(&it->second.pending); it = g_ev->erase(it); continue; }
        ++it;
    }
    g_evDead->insert(session);
    return g_removeSessionOrig(reactor, session, c, d);
}

// ---- Engine allocator (eng_alloc=1): the engine's static CRT (malloc/new/free) sits on the Windows process heap, whose
//      free space grew +7 MB/min (fragmentation; run 202253). New engine allocations on the process heap go to mimalloc
//      (engine IAT HeapAlloc only). Frees / reallocs / size queries are routed by ownership in EVERY patched module
//      (mi_is_in_heap_region), so blocks from before the hook and blocks that cross DLLs always go back to their owner.
//      Mutually exclusive with the native_heap profiler (same IAT entries).
typedef SIZE_T (WINAPI* HeapSize_t)(HANDLE, DWORD, LPCVOID);
typedef LPVOID (WINAPI* HeapAlloc_t)(HANDLE, DWORD, SIZE_T);
typedef LPVOID (WINAPI* HeapReAlloc_t)(HANDLE, DWORD, LPVOID, SIZE_T);
typedef BOOL (WINAPI* HeapFree_t)(HANDLE, DWORD, LPVOID);
static int patch_iat_all(HMODULE mod, const char* func, void* detour, void** origOut);   // defined with the profiler
static HeapAlloc_t p_eaHeapAlloc; static HeapFree_t p_eaHeapFree; static HeapReAlloc_t p_eaHeapReAlloc; static HeapSize_t p_eaHeapSize;
static HANDLE g_procHeap; static HMODULE g_engModule;
static volatile LONG64 g_eaFallbacks;
static LPVOID WINAPI ea_HeapAlloc(HANDLE h, DWORD fl, SIZE_T n) {
    if (h == g_procHeap && (fl & ~(DWORD)(HEAP_ZERO_MEMORY | HEAP_GENERATE_EXCEPTIONS | HEAP_NO_SERIALIZE)) == 0) {
        void* p = (fl & HEAP_ZERO_MEMORY) ? mi_zalloc(n ? n : 1) : mi_malloc(n ? n : 1);
        if (p) return p;
        InterlockedIncrement64(&g_eaFallbacks);
    }
    return p_eaHeapAlloc(h, fl, n);
}
static BOOL WINAPI ea_HeapFree(HANDLE h, DWORD fl, LPVOID p) {
    if (p && mi_is_in_heap_region(p)) { mi_free(p); return TRUE; }
    return p_eaHeapFree(h, fl, p);
}
static LPVOID WINAPI ea_HeapReAlloc(HANDLE h, DWORD fl, LPVOID p, SIZE_T n) {
    if (p && mi_is_in_heap_region(p)) {
        size_t old = mi_usable_size(p);
        if (fl & HEAP_REALLOC_IN_PLACE_ONLY) return n <= old ? p : nullptr;
        void* q = mi_realloc(p, n ? n : 1);
        if (q && (fl & HEAP_ZERO_MEMORY) && n > old) memset((char*)q + old, 0, n - old);
        return q;
    }
    return p_eaHeapReAlloc(h, fl, p, n);
}
static SIZE_T WINAPI ea_HeapSize(HANDLE h, DWORD fl, LPCVOID p) {
    if (p && mi_is_in_heap_region(p)) return mi_usable_size(p);
    return p_eaHeapSize(h, fl, p);
}
// free/realloc/size routing in every module that is not Windows itself (+ ucrtbase, msvcr120, GPU drivers); allocation
// routing only in the engine. Re-run every minute for modules loaded later.
static std::unordered_set<HMODULE>* g_eaPatched;
static int ea_patch_modules(HMODULE eng) {
    HMODULE mods[1024]; DWORD need = 0; int n = 0;
    if (!EnumProcessModules(GetCurrentProcess(), mods, sizeof(mods), &need)) return 0;
    HMODULE self = nullptr; GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)&ea_patch_modules, &self);
    for (DWORD i = 0; i < need / sizeof(HMODULE) && i < 1024; i++) {
        HMODULE m = mods[i]; if (m == self || g_eaPatched->count(m)) continue;
        g_eaPatched->insert(m);
        wchar_t path[MAX_PATH] = L""; GetModuleFileNameW(m, path, MAX_PATH);
        const wchar_t* b = wcsrchr(path, L'\\'); b = b ? b + 1 : path;
        if (!_wcsicmp(b, L"ntdll.dll") || !_wcsicmp(b, L"kernel32.dll") || !_wcsicmp(b, L"kernelbase.dll")) continue;
        bool sys = !_wcsnicmp(path, L"C:\\Windows\\", 11);
        if (sys && _wcsicmp(b, L"ucrtbase.dll") && !wcsstr(path, L"DriverStore")) continue;
        int k = 0;
        k += patch_iat_all(m, "HeapFree", (void*)ea_HeapFree, (void**)&p_eaHeapFree);
        k += patch_iat_all(m, "RtlFreeHeap", (void*)ea_HeapFree, (void**)&p_eaHeapFree);
        k += patch_iat_all(m, "HeapReAlloc", (void*)ea_HeapReAlloc, (void**)&p_eaHeapReAlloc);
        k += patch_iat_all(m, "RtlReAllocateHeap", (void*)ea_HeapReAlloc, (void**)&p_eaHeapReAlloc);
        k += patch_iat_all(m, "HeapSize", (void*)ea_HeapSize, (void**)&p_eaHeapSize);
        k += patch_iat_all(m, "RtlSizeHeap", (void*)ea_HeapSize, (void**)&p_eaHeapSize);
        if (m == eng) k += patch_iat_all(m, "HeapAlloc", (void*)ea_HeapAlloc, (void**)&p_eaHeapAlloc);   // last: routing is live
        if (k) { n++; logf("eng_alloc: %ls %d import(s) routed", b, k); }
    }
    return n;
}
static void ea_summary(FILE* f) {
    fprintf(f, "eng_alloc\t%d\neng_alloc_fallbacks\t%lld\n", p_eaHeapAlloc ? 1 : 0, (long long)g_eaFallbacks);
}

// ---- GL buffer attribution (gl_buffer_log=1): live GL buffers keep growing (~800/min after the particle fixes) and
//      every buffer costs driver memory. Track RenderDevice::createVertexBuffer 0x124D370 / createIndexBuffer 0x124A6D0
//      (handle returned in eax) and destroyBuffer (hooked at +8, after its handle==0 early-out, because the entry is a
//      rel32 jz) -> live buffers per creating call stack -> gl_buffers.tsv every minute. Client/render thread.
static const Site kSiteCreateVB = { 0x124D370, {0x48,0x8B,0xC4,0x55,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24}, 6, "RenderDevice::createVertexBuffer" };
static const Site kSiteCreateIB = { 0x124A6D0, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24}, 6, "RenderDevice::createIndexBuffer" };
static const Site kSiteDestroyBuf = { 0x124DF08, {0x48,0x89,0x5C,0x24,0x18,0x57,0x48,0x83,0xEC,0x20,0x48,0x8B,0xF9,0x48,0x89,0x6C}, 5, "RenderDevice::destroyBuffer(+8)" };
struct GlStack { uint32_t n = 0; void* f[20]; int64_t live = 0, liveBytes = 0, created = 0; char luaSite[160] = ""; };
struct GlBuf { uint64_t stack; uint32_t size; };
static SRWLOCK g_glLock = SRWLOCK_INIT;
static std::unordered_map<uint64_t, GlStack>* g_glStacks;
static std::unordered_map<uint32_t, GlBuf>* g_glBufs;
static gen4_t g_createVbOrig, g_createIbOrig, g_destroyBufOrig;
static volatile LONG64 g_glCreated, g_glDestroyMatched, g_glDestroyUnmatched;
static void gl_record(uint32_t handle, uint32_t size) {
    if (!handle) return;
    void* fr[20]; USHORT n = RtlCaptureStackBackTrace(2, 20, fr, nullptr);   // skip gl_record + our detour
    uint64_t h = 1469598103934665603ull; for (USHORT i = 0; i < n; i++) { h ^= (uint64_t)fr[i]; h *= 1099511628211ull; }
    char site[160] = "";
    {   // created from Lua (a client renderer)? remember the Lua file:line once per stack
        static uintptr_t luaLo, luaHi;
        if (!luaLo) { MODULEINFO mi = {}; HMODULE lm = GetModuleHandleW(L"lua-5.1.5.dll"); if (lm && GetModuleInformation(GetCurrentProcess(), lm, &mi, sizeof(mi))) { luaLo = (uintptr_t)mi.lpBaseOfDll; luaHi = luaLo + mi.SizeOfImage; } }
        bool fromLua = false; for (USHORT i = 0; i < n; i++) if ((uintptr_t)fr[i] >= luaLo && (uintptr_t)fr[i] < luaHi) { fromLua = true; break; }
        TlsState& t = t_state;
        if (fromLua && t.curL) lua_site_seh(t.curL, site, sizeof(site));
    }
    AcquireSRWLockExclusive(&g_glLock);
    GlStack& st = (*g_glStacks)[h];
    if (!st.n) { st.n = n; memcpy(st.f, fr, n * sizeof(void*)); }
    if (!st.luaSite[0] && site[0]) strcpy_s(st.luaSite, site);
    st.live++; st.liveBytes += size; st.created++;
    (*g_glBufs)[handle] = GlBuf{ h, size };
    ReleaseSRWLockExclusive(&g_glLock);
    InterlockedIncrement64(&g_glCreated);
}
static uint64_t hk_create_vb(uint64_t rd, uint64_t size, uint64_t c, uint64_t d) { uint64_t r = g_createVbOrig(rd, size, c, d); gl_record((uint32_t)r, (uint32_t)size); return r; }
static uint64_t hk_create_ib(uint64_t rd, uint64_t size, uint64_t c, uint64_t d) { uint64_t r = g_createIbOrig(rd, size, c, d); gl_record((uint32_t)r, (uint32_t)size); return r; }
static uint64_t hk_destroy_buf(uint64_t rd, uint64_t handle, uint64_t c, uint64_t d) {
    AcquireSRWLockExclusive(&g_glLock);
    auto it = g_glBufs->find((uint32_t)handle);
    if (it != g_glBufs->end()) {
        GlStack& st = (*g_glStacks)[it->second.stack]; st.live--; st.liveBytes -= it->second.size;
        g_glBufs->erase(it); InterlockedIncrement64(&g_glDestroyMatched);
    } else InterlockedIncrement64(&g_glDestroyUnmatched);
    ReleaseSRWLockExclusive(&g_glLock);
    return g_destroyBufOrig(rd, handle, c, d);
}
static void nh_frame_name(void* a, char* out, size_t outLen);   // defined with the profiler
static void gl_buffer_dump() {
    if (!g_glStacks) return;
    std::vector<std::pair<uint64_t, GlStack>> v; size_t live = 0;
    AcquireSRWLockShared(&g_glLock);
    for (auto& e : *g_glStacks) if (e.second.live > 0) v.emplace_back(e.first, e.second);
    live = g_glBufs->size();
    ReleaseSRWLockShared(&g_glLock);
    std::sort(v.begin(), v.end(), [](auto& x, auto& y) { return x.second.live > y.second.live; });
    FILE* f = open_run_file(L"gl_buffers.tsv", L"w");
    if (!f) return;
    fprintf(f, "# t_s %.1f  tracked live buffers %zu  created %lld  destroyed matched %lld  unmatched %lld (created before the hook)\n",
            ms_since_start() / 1000.0, live, (long long)g_glCreated, (long long)g_glDestroyMatched, (long long)g_glDestroyUnmatched);
    fprintf(f, "live\tlive_kb\tcreated\tlua_site\tstack\tframes(innermost first)\n");
    char nm[300];
    for (size_t i = 0; i < v.size() && i < 60; i++) {
        auto& s = v[i].second;
        fprintf(f, "%lld\t%.1f\t%lld\t%s\t%016llX", (long long)s.live, s.liveBytes / 1024.0, (long long)s.created, s.luaSite[0] ? s.luaSite : "-", (unsigned long long)v[i].first);
        for (uint32_t k = 0; k < s.n; k++) { nh_frame_name(s.f[k], nm, sizeof(nm)); fprintf(f, "\t%s", nm); }
        fputc('\n', f);
    }
    fclose(f);
}

// ---- Instanced batch VBO leak (batch_vbo_fix=1): the renderer's instanceSurfaces records (key: geometry, material, LOD)
//      get a lazily created GL buffer at node+0x120 (0x181295F42). When a record is erased (last instance gone:
//      FUN_18126d690 erase(first,last)) or its map is cleared (FUN_18126abd0 list clear), the node is freed but the
//      buffer never is. Particle systems use per-node geometry in the key -> one leaked GL buffer per finished particle
//      system (~750/min). Destroy + zero the handle before the engine frees the nodes. Render thread.
//      docs\re_instanced_batch_leak.md.
static const Site kSiteBatchErase = { 0x126D690, {0x4C,0x89,0x4C,0x24,0x20,0x4C,0x89,0x44,0x24,0x18,0x56,0x57,0x41,0x54,0x41,0x56}, 5, "instanceSurfaces erase(range)" };
static const Site kSiteBatchClear = { 0x126ABD0, {0x40,0x53,0x55,0x56,0x48,0x83,0xEC,0x20,0x48,0x8B,0x01,0x33,0xED,0x48,0x8B,0xF1}, 8, "instanceSurfaces list clear" };
static const uint32_t kRvaDestroyBuffer = 0x124DF00;
typedef void (*destroybuf_t)(void* rd, uint32_t handle);
static gen4_t g_batchEraseOrig, g_batchClearOrig; static volatile LONG64 g_batchVboFreed;
static inline void kill_batch_vbo(uint8_t* node) {
    uint32_t* h = (uint32_t*)(node + 0x120);
    if (*h) {
        void* rd = (void*)peek_u64_seh(g_engBase + kRvaHordeRd);
        if (rd) { ((destroybuf_t)(g_engBase + kRvaDestroyBuffer))(rd, *h); InterlockedIncrement64(&g_batchVboFreed); }
        *h = 0;
    }
}
static uint64_t hk_batch_erase(uint64_t map, uint64_t out, uint64_t first, uint64_t last) {
    for (uint8_t* n = (uint8_t*)first; n && n != (uint8_t*)last; n = *(uint8_t**)n) kill_batch_vbo(n);
    return g_batchEraseOrig(map, out, first, last);
}
static uint64_t hk_batch_clear(uint64_t list, uint64_t b, uint64_t c, uint64_t d) {
    uint8_t* head = *(uint8_t**)list;
    if (head) for (uint8_t* n = *(uint8_t**)head; n && n != head; n = *(uint8_t**)n) kill_batch_vbo(n);
    return g_batchClearOrig(list, b, c, d);
}

// ---- Heap overhead experiment (heap_optimize_min=N): every N minutes ask the NT heap to decommit free memory and
//      compact LFH caches (HeapSetInformation(HeapOptimizeResources), Windows 8.1+), on every process heap.
static double g_heapOptMs; static int g_heapOptCalls, g_heapOptFails;
static void heap_optimize() {
    HEAP_OPTIMIZE_RESOURCES_INFORMATION info = { HEAP_OPTIMIZE_RESOURCES_CURRENT_VERSION, 0 };
    HANDLE heaps[256]; DWORD n = GetProcessHeaps(256, heaps); if (n > 256) n = 256;
    LARGE_INTEGER a, b; QueryPerformanceCounter(&a);
    PROCESS_MEMORY_COUNTERS_EX before = {}; before.cb = sizeof(before); GetProcessMemoryInfo(GetCurrentProcess(), (PROCESS_MEMORY_COUNTERS*)&before, sizeof(before));
    int fails = 0;
    for (DWORD i = 0; i < n; i++) if (!HeapSetInformation(heaps[i], HeapOptimizeResources, &info, sizeof(info))) fails++;
    QueryPerformanceCounter(&b);
    PROCESS_MEMORY_COUNTERS_EX after = {}; after.cb = sizeof(after); GetProcessMemoryInfo(GetCurrentProcess(), (PROCESS_MEMORY_COUNTERS*)&after, sizeof(after));
    double ms = ticks_to_ms(b.QuadPart - a.QuadPart); g_heapOptMs += ms; g_heapOptCalls++; g_heapOptFails += fails;
    logf("heap optimize: %lu heaps (%d failed), %.1f ms, private %.1f -> %.1f MB", n, fails, ms, before.PrivateUsage / 1048576.0, after.PrivateUsage / 1048576.0);
}

// ---- Process-heap free-space census (heap_census=N: every N minutes; diagnostic, memory section). The engine's CRT heap keeps
//      ~0.5 -> 1 GB committed but free (run 20261118_012823, HeapSummary). HeapWalk (holds the heap lock: the game stalls for
//      the walk, diagnostic runs only) sorts free and busy blocks by size, so we can tell big free blocks (could be decommitted)
//      from many small holes between live blocks (fragmentation: needs allocator changes). "Pages" = whole 4 KB pages inside
//      free blocks, i.e. what a decommit could give back at most.
static void heap_census() {
    static const uint64_t kLim[8] = { 256, 1024, 4096, 16384, 65536, 262144, 1048576, ~0ull };
    static const char* kName[8] = { "<256", "<1K", "<4K", "<16K", "<64K", "<256K", "<1M", ">=1M" };
    uint64_t freeN[8] = {}, freeB[8] = {}, busyN[8] = {}, busyB[8] = {};
    uint64_t regions = 0, regCommit = 0, regUncommit = 0, uncN = 0, uncB = 0, freePages = 0, overhead = 0, entries = 0;
    HANDLE h = GetProcessHeap();
    LARGE_INTEGER a, b; QueryPerformanceCounter(&a);
    if (!HeapLock(h)) { logf("heap census: HeapLock failed (%lu)", GetLastError()); return; }
    PROCESS_HEAP_ENTRY e = {};
    while (HeapWalk(h, &e)) {
        entries++;
        overhead += e.cbOverhead;
        if (e.wFlags & PROCESS_HEAP_REGION) { regions++; regCommit += e.Region.dwCommittedSize; regUncommit += e.Region.dwUnCommittedSize; continue; }
        if (e.wFlags & PROCESS_HEAP_UNCOMMITTED_RANGE) { uncN++; uncB += e.cbData; continue; }
        uint64_t sz = e.cbData; int k = 0; while (sz >= kLim[k]) k++;
        if (e.wFlags & PROCESS_HEAP_ENTRY_BUSY) { busyN[k]++; busyB[k] += sz; }
        else {
            freeN[k]++; freeB[k] += sz;
            uint64_t s = ((uint64_t)e.lpData + 4095) & ~4095ull, t = ((uint64_t)e.lpData + sz) & ~4095ull;
            if (t > s) freePages += (t - s) >> 12;
        }
    }
    DWORD err = GetLastError();
    HeapUnlock(h);
    QueryPerformanceCounter(&b);
    double ms = ticks_to_ms(b.QuadPart - a.QuadPart);
    uint64_t fB = 0, bB = 0; for (int k = 0; k < 8; k++) { fB += freeB[k]; bB += busyB[k]; }
    logf("heap census (process heap %p, %.0f ms, %llu entries, walk end %lu): %llu regions committed %.1f MB, uncommitted %.1f MB (%llu ranges, %.1f MB); "
         "busy %.1f MB, free %.1f MB, whole free pages %.1f MB, entry overhead %.1f MB",
         h, ms, (unsigned long long)entries, err, (unsigned long long)regions, regCommit / 1048576.0, regUncommit / 1048576.0, (unsigned long long)uncN, uncB / 1048576.0,
         bB / 1048576.0, fB / 1048576.0, freePages * 4096 / 1048576.0, overhead / 1048576.0);
    for (int k = 0; k < 8; k++)
        logf("heap census  %-5s  free %9llu blocks %9.1f MB   busy %9llu blocks %9.1f MB", kName[k], (unsigned long long)freeN[k], freeB[k] / 1048576.0,
             (unsigned long long)busyN[k], busyB[k] / 1048576.0);
}

static void jc_tick();                                     // json_cache.h (defined further down)
static uint64_t hk_iter(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    DWORD tid = GetCurrentThreadId();
    if (!g_serverTid) g_serverTid = tid;
    TlsState& t = t_state;
    if (tid != g_serverTid || t.inIter) return g_phaseOrig[PH_ITER](a, b, c, d);
    if (!g_simPtr) g_simPtr = (uintptr_t)a;
    memset(t.acc, 0, sizeof(t.acc)); memset(t.calls, 0, sizeof(t.calls));
    struct Guard { TlsState& t; ~Guard() { t.inIter = 0; } } guard{ t };
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    int64_t gap = t.lastIterEnd ? q0.QuadPart - t.lastIterEnd : 0;
    if (t.lastIterStart && t.lastTicked) {   // only frames that ran a game tick (not title screen / loading)
        double period = ticks_to_ms(q0.QuadPart - t.lastIterStart);
        int bi = 0; while (period >= kPeriodBucketsMs[bi]) bi++;
        AcquireSRWLockExclusive(&g_statLock); g_periodHist[bi]++;
        if (period >= 66.0) {                              // item 17: slow periods, and those whose iteration ran an atomic()
            g_slowPeriods++; g_slowPeriodsTicks += q0.QuadPart - t.lastIterStart;
            if (t.lastGc > 0) {
                g_slowPeriodsGc++; g_slowPeriodsGcTicks += q0.QuadPart - t.lastIterStart; g_slowPeriodsGcPartTicks += t.lastGc;
            }
        }
        ReleaseSRWLockExclusive(&g_statLock);
    }
    t.lastIterStart = q0.QuadPart;
    if (g_jsonReleaseOrig) json_pin_statics();             // UI-stuck fix: keep shared JSON nodes pinned
    if (g_feat.traceRegistry > 0) tr_registry_tick();      // dm trace leak: census (1/min) + prune server store (10 s)
    if (g_feat.frcPrune > 0) frc_tick();                   // FilterResultCache: drop entries of destroyed entities (1/min)
    if (g_ssFixOn) ss_tick();                              // nav subspace cycles of rebuilt / freed tiles
    if (g_feat.jsonCache) jc_tick();                       // engine JSON file cache: census (1/min) + optional eviction
    if (g_feat.abSeconds > 0) {                            // in-run A/B: switch only here, between frames (never mid-flush)
        LONG want = (((int64_t)ms_since_start() / 1000) / g_feat.abSeconds) % 2 == 0 ? 1 : 0;
        if (want != g_abMode) {
            g_abMode = want; InterlockedIncrement(&g_abSwitches);
            if (g_feat.abDoor) {
                LONG n = g_doorFrcN < 32 ? g_doorFrcN : 32;
                for (LONG i = 0; i < n; i++) *(uint32_t*)(g_doorFrcs[i] + 0x10) = want ? 2 : 3;   // 3 = vanilla flags
            }
        }
        if (g_abMode) t.secAbOn++; else t.secAbOff++;
    }
    t.inIter = 1;
    LONG iterSeq = g_iterSeq + 1; g_iterMs[iterSeq & 1023] = -1.0f; g_iterSeq = iterSeq; g_inIterNow = 1;   // sampler tags
    if (g_jobsSim && g_engBase) {                          // frame anatomy: deadlines relative to this iteration's start
        g_anIterStart = q0.QuadPart; g_anDl[0] = an_deadline_ofs_ms(g_jobsSim, 0x1308); g_anDl[1] = an_deadline_ofs_ms(g_jobsSim, 0x1310);
    }
    const uint64_t gc0 = g_iterGcRead ? g_iterGcRead() : 0;
    uint64_t r = g_phaseOrig[PH_ITER](a, b, c, d);
    t.inIter = 0;
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    const int64_t gcIter = g_iterGcRead ? (int64_t)(g_iterGcRead() - gc0) : 0;   // item 17: atomic() in this iteration
    t.lastGc = gcIter; t.secGc += gcIter;
    if (g_anIterStart && t.calls[PH_TICK] > 0) {           // frame anatomy: only iterations that ran a game tick
        const int m = g_abMode ? 1 : 0;
        for (int i = PH_MSG; i < PH_COUNT; i++) if (t.calls[i]) { g_anSum[m][i] += g_anEnd[i]; g_anCnt[m][i]++; }
        g_anSum[m][PH_COUNT] += g_anDl[0]; g_anCnt[m][PH_COUNT]++;
        g_anSum[m][PH_COUNT + 1] += g_anDl[1]; g_anCnt[m][PH_COUNT + 1]++;
        g_anSum[m][PH_COUNT + 2] += ticks_to_ms(q1.QuadPart - q0.QuadPart); g_anCnt[m][PH_COUNT + 2]++;
    }
    g_anIterStart = 0;
    t.lastIterEnd = q1.QuadPart;
    int64_t total = q1.QuadPart - q0.QuadPart;
    g_iterMs[iterSeq & 1023] = (float)ticks_to_ms(total); MemoryBarrier(); g_inIterNow = 0;   // duration before "ended"
    t.acc[PH_ITER] = total; t.calls[PH_ITER] = 1;
    bool ticked = t.calls[PH_TICK] > 0;
    t.lastTicked = ticked;
    bool starved = ticked && ticks_to_ms(t.acc[PH_JOBS]) < kStarvedJobMs;
    double ms = ticks_to_ms(total);
    AcquireSRWLockExclusive(&g_statLock);
    g_phase.iterations++; g_phase.gapTicks += gap;
    if (ticked) g_phase.gameTicks++;
    if (starved) g_phase.starvedTicks++;
    if (ms >= kSlowUpdateMs) g_phase.slowIters++;
    if (ticked && gcIter > 0) { g_iterGcTicks += gcIter; g_iterGcCount++; }
    for (int i = 0; i < PH_COUNT; i++) {
        g_phase.ticks[i] += t.acc[i]; g_phase.calls[i] += t.calls[i];
        if (t.acc[i] > g_phase.maxTicks[i]) g_phase.maxTicks[i] = t.acc[i];
    }
    ReleaseSRWLockExclusive(&g_statLock);
    // per-second timeline
    if (!t.secStart) t.secStart = q0.QuadPart;
    for (int i = 0; i < PH_COUNT; i++) t.secAcc[i] += t.acc[i];
    t.secIters++; if (ticked) t.secTicks++; if (starved) t.secStarved++; t.secGap += gap;
    if (q1.QuadPart - t.secStart >= g_qpf.QuadPart) flush_second(t, q1.QuadPart);
    // slow iteration breakdown
    if (ms >= kSlowUpdateMs && g_iterSlow) {
        AcquireSRWLockExclusive(&g_logLock);
        SYSTEMTIME st; GetLocalTime(&st);
        fprintf(g_iterSlow, "%02d:%02d:%02d.%03d\t%.1f\t%.1f", st.wHour, st.wMinute, st.wSecond, st.wMilliseconds, ms, ticks_to_ms(gap));
        for (int i = 1; i < PH_COUNT; i++) fprintf(g_iterSlow, "\t%.1f", ticks_to_ms(t.acc[i]));
        fprintf(g_iterSlow, "\t%.1f\n", ticks_to_ms(gcIter)); fflush(g_iterSlow);
        ReleaseSRWLockExclusive(&g_logLock);
    }
    return r;
}

// Sleep() as called by stonehearthd.dll (IAT). Measured on the server thread only; behaviour unchanged.
static void WINAPI hk_Sleep(DWORD ms) {
    if (GetCurrentThreadId() != g_serverTid || !g_serverTid) { p_Sleep_orig(ms); return; }
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    p_Sleep_orig(ms);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    int64_t dt = q1.QuadPart - q0.QuadPart;
    double actual = ticks_to_ms(dt);
    int bi = 0; while (actual >= kSleepBucketsMs[bi]) bi++;
    AcquireSRWLockExclusive(&g_statLock);
    g_sleepCalls++; g_sleepActualTicks += dt; g_sleepRequestedMs += ms; if (ms == 1) g_sleepHist[bi]++;
    ReleaseSRWLockExclusive(&g_statLock);
}

// ----------------------------------------------------------------------------------------------------------------
// Minimal x64 inline hook (prologue verified against a known byte sequence; whole instructions only, none RIP-relative)
// ----------------------------------------------------------------------------------------------------------------
static void write_abs_jmp(uint8_t* at, const void* dest) {
    at[0] = 0xFF; at[1] = 0x25; *(uint32_t*)(at + 2) = 0;   // jmp qword ptr [rip+0]
    *(uint64_t*)(at + 6) = (uint64_t)dest;
}

struct ThreadSet { std::vector<HANDLE> handles; };
static bool suspend_others(ThreadSet& ts, uint8_t* lo, size_t len) {
    DWORD self = GetCurrentThreadId(), pid = GetCurrentProcessId();
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    if (snap == INVALID_HANDLE_VALUE) return false;
    THREADENTRY32 te = { sizeof(te) };
    bool ok = true;
    // Reserve before any thread is suspended: a suspended thread may hold the process-heap lock, so growing the vector
    // after a SuspendThread could block this thread for good with every other thread frozen (pre-beta review 2026-11-22).
    ts.handles.reserve(4096);
    for (BOOL b = Thread32First(snap, &te); b; b = Thread32Next(snap, &te)) {
        if (te.th32OwnerProcessID != pid || te.th32ThreadID == self) continue;
        if (ts.handles.size() == ts.handles.capacity()) { ok = false; break; }   // never reallocate here; caller retries
        HANDLE h = OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION, FALSE, te.th32ThreadID);
        if (!h) continue;
        if (SuspendThread(h) == (DWORD)-1) { CloseHandle(h); continue; }
        ts.handles.push_back(h);
        CONTEXT c = {}; c.ContextFlags = CONTEXT_CONTROL;
        if (GetThreadContext(h, &c) && c.Rip >= (DWORD64)lo && c.Rip < (DWORD64)(lo + len)) ok = false;   // mid-prologue
    }
    CloseHandle(snap);
    return ok;
}
static void resume_all(ThreadSet& ts) { for (HANDLE h : ts.handles) { ResumeThread(h); CloseHandle(h); } ts.handles.clear(); }

// Relays / trampolines / stubs: codemem.h (W^X). Each relay gets a fresh page within +-2 GB of its site (a 5-byte
// `jmp rel32` must reach it: the engine, and lua-5.1.5.dll, which loads far from it), written while only writable and
// sealed execute + read before the site is patched; it is never written again (until beta 3: 64 KB pools kept
// writable + executable for the whole session, security re-check O3).

static bool fits_rel32(const uint8_t* from_next, const uint8_t* to) {
    int64_t d = (int64_t)(to - from_next);
    return d >= INT32_MIN && d <= INT32_MAX;
}

// A few bytes of the ENGINE's own code (callers suspend every other thread around it). The page stays executable for
// the microseconds of the write - a thread started after the suspend snapshot may be running in that page - and gets
// its old protection back at once; false = not written (the page could not be made writable). Restores that fail are
// counted: the W^X check after init (rwx_scan) names any page of ours left writable + executable.
static volatile LONG g_writeCodeRestoreFails;
static bool write_code(uint8_t* site, const void* bytes, size_t n) {
    DWORD old = 0, tmp = 0;
    if (!VirtualProtect(site, n, PAGE_EXECUTE_READWRITE, &old)) return false;
    cm::note_patch(site);                                  // rwx_scan counts this page as ours
    memcpy(site, bytes, n);
    if (!VirtualProtect(site, n, old, &tmp)) InterlockedIncrement(&g_writeCodeRestoreFails);
    FlushInstructionCache(GetCurrentProcess(), site, n);
    return true;
}

// Patch `target` with `jmp rel32` -> relay (`jmp [rip]` -> detour). The `stolen` bytes (whole instructions, none
// RIP-relative, verified by hand) are copied to a trampoline that jumps back to target+stolen. The first 16 bytes of
// the function must equal `expect` exactly, otherwise nothing is patched.
static void* install_hook(uint8_t* target, const uint8_t* expect, size_t stolen, void* detour, const char* name,
                          void** trampOut = nullptr) {   // trampOut is written before the patch goes live (pre-call stubs)
    if (stolen < 5 || stolen > 15) { logf("REFUSED %s: bad stolen size", name); return nullptr; }
    if (memcmp(target, expect, 16) != 0) { logf("REFUSED %s: prologue bytes differ", name); return nullptr; }
    uint8_t* relay = cm::page_near(target + 5);            // a fresh writable page in rel32 range of this site
    if (!relay) { logf("REFUSED %s: no near memory", name); return nullptr; }
    uint8_t* tramp = relay + 16;
    write_abs_jmp(relay, detour);
    memcpy(tramp, target, stolen);
    write_abs_jmp(tramp + stolen, target + stolen);
    if (!cm::seal(relay, cm::kPage)) { logf("REFUSED %s: the relay page could not be made executable", name); return nullptr; }
    if (trampOut) { *trampOut = tramp; MemoryBarrier(); }
    uint8_t patch[16];
    patch[0] = 0xE9; *(int32_t*)(patch + 1) = (int32_t)(relay - (target + 5));
    for (size_t i = 5; i < stolen; i++) patch[i] = 0x90;   // pad the rest of the last stolen instruction
    for (int attempt = 0; attempt < 20; attempt++) {
        ThreadSet ts;
        bool safe = suspend_others(ts, target + 1, stolen - 1);   // a thread exactly at `target` is fine
        if (safe) {
            const bool wrote = write_code(target, patch, stolen);
            resume_all(ts);
            if (!wrote) {
                logf("REFUSED %s: the function's page could not be made writable", name);
                if (trampOut) *trampOut = nullptr;
                return nullptr;
            }
            logf("hooked %-34s at %p (stolen %zu, relay %p)", name, target, stolen, relay);
            return tramp;
        }
        resume_all(ts);
        Sleep(5);
    }
    logf("REFUSED %s: a thread kept executing inside the prologue", name);
    if (trampOut) *trampOut = nullptr;                     // never went live: don't report it as installed
    return nullptr;
}

// Redirect one `call rel32` (E8) instruction at `site` (which must currently call `expectTarget`) to a relay in the same
// near pool. `stub`/`stubLen`: optional machine code placed before the relay's `jmp [rip] -> detour` (e.g. to compute an
// extra argument from the caller's registers). Only the 4 displacement bytes change, with every other thread suspended
// outside them, so a thread is either before the instruction (runs the new call) or past it.
static bool patch_call(uint8_t* site, uint8_t* expectTarget, void* detour, const char* name, const uint8_t* stub = nullptr, size_t stubLen = 0) {
    if (site[0] != 0xE8 || site + 5 + *(int32_t*)(site + 1) != expectTarget) { logf("REFUSED %s: call site bytes differ", name); return false; }
    if (stubLen + 14 > 64) { logf("REFUSED %s: stub too long", name); return false; }
    uint8_t* relay = cm::page_near(site + 5);
    if (!relay) { logf("REFUSED %s: no near memory", name); return false; }
    if (stubLen) memcpy(relay, stub, stubLen);
    write_abs_jmp(relay + stubLen, detour);
    if (!cm::seal(relay, cm::kPage)) { logf("REFUSED %s: the relay page could not be made executable", name); return false; }
    int32_t rel = (int32_t)(relay - (site + 5));
    for (int attempt = 0; attempt < 20; attempt++) {
        ThreadSet ts;
        bool safe = suspend_others(ts, site + 1, 4);
        if (safe) {
            const bool wrote = write_code(site + 1, &rel, 4);
            resume_all(ts);
            if (!wrote) { logf("REFUSED %s: the call's page could not be made writable", name); return false; }
            logf("patched call %-30s at %p (relay %p)", name, site, relay);
            return true;
        }
        resume_all(ts);
        Sleep(5);
    }
    logf("REFUSED %s: a thread kept executing inside the call", name);
    return false;
}
// Same for one `call qword ptr [rip+disp32]` (FF 15, 6 bytes) through the import slot `iatSlot`: it becomes `call relay; nop`.
static bool patch_call_ind6(uint8_t* site, uint8_t* iatSlot, void* detour, const char* name, const uint8_t* stub, size_t stubLen) {
    if (site[0] != 0xFF || site[1] != 0x15 || site + 6 + *(int32_t*)(site + 2) != iatSlot) { logf("REFUSED %s: call site bytes differ", name); return false; }
    if (stubLen + 14 > 64) { logf("REFUSED %s: stub too long", name); return false; }
    uint8_t* relay = cm::page_near(site + 5);
    if (!relay) { logf("REFUSED %s: no near memory", name); return false; }
    if (stubLen) memcpy(relay, stub, stubLen);
    write_abs_jmp(relay + stubLen, detour);
    if (!cm::seal(relay, cm::kPage)) { logf("REFUSED %s: the relay page could not be made executable", name); return false; }
    uint8_t patch[6] = { 0xE8, 0, 0, 0, 0, 0x90 };
    *(int32_t*)(patch + 1) = (int32_t)(relay - (site + 5));
    for (int attempt = 0; attempt < 20; attempt++) {
        ThreadSet ts;
        bool safe = suspend_others(ts, site + 1, 5);       // a thread is at an instruction boundary: before (site) or after (+6)
        if (safe) {
            const bool wrote = write_code(site, patch, 6);
            resume_all(ts);
            if (!wrote) { logf("REFUSED %s: the call's page could not be made writable", name); return false; }
            logf("patched call %-30s at %p (relay %p)", name, site, relay);
            return true;
        }
        resume_all(ts);
        Sleep(5);
    }
    logf("REFUSED %s: a thread kept executing inside the call", name);
    return false;
}

// ---- astar_solved_uaf_fix (onsolved_fix.h, GitHub issue 8): AStarPathFinder::OnSolved re-reads the solved destination's
//      id through a pointer the Lua solved callback (astar_search.lua _on_solved -> remove_destination) has just freed.
//      The 15 bytes of that read become a load of the copy OnSolved saved at entry. Checked first: the stock bytes, the
//      entry save, the store after the site and the frame setup. No thread may be inside the 15 bytes while they change.
#include "onsolved_fix.h"
static bool apply_onsolved_fix(uint8_t* eng) {
    const int st = osfix::state([&](uint32_t rva) { return (const uint8_t*)(eng + rva); });
    if (st == osfix::kAlreadyPatched) { logf("astar_solved_uaf_fix: ON (already patched)"); return true; }
    if (st != osfix::kStockCode) { logf("REFUSED astar_solved_uaf_fix: the OnSolved bytes at 0x%X differ (another game build?)", osfix::kRvaSite); return false; }
    uint8_t* site = eng + osfix::kRvaSite;
    for (int attempt = 0; attempt < 20; attempt++) {
        ThreadSet ts;
        if (suspend_others(ts, site + 1, osfix::kLen - 1)) {   // a thread exactly at the first byte runs the new code
            const bool wrote = write_code(site, osfix::kPatched, osfix::kLen);
            resume_all(ts);
            if (!wrote) { logf("REFUSED astar_solved_uaf_fix: the OnSolved page could not be made writable"); return false; }
            logf("astar_solved_uaf_fix: ON (OnSolved keeps the solved destination's id read at entry; patched %zu bytes at %p)", osfix::kLen, site);
            return true;
        }
        resume_all(ts);
        Sleep(5);
    }
    logf("REFUSED astar_solved_uaf_fix: a thread kept executing inside the OnSolved bytes");
    return false;
}

// ---- net_zlib_level (net_zlib.h): the zlib level of the engine's network send queues (9 = stock: no patch). The 13
//      bytes that load (level, windowBits, method) for SendQueue's deflateInit2_ call are rewritten in place, same
//      instructions and length: the level byte and both lea displacements. Checked first: the 13 stock bytes, the
//      7-byte mov + call after them, and that the call goes (through its thunk) to deflateInit2_ 0x1129D80. No thread
//      may be inside the sequence while it is written (one past `mov edx` would take the new displacements with the old
//      level).
#include "net_zlib.h"
static int g_zlibLevelApplied = 9;                     // the level this session runs (9 = stock, also when a patch was refused)
static void netcomp_reply(char* r, size_t cap) { netz::reply(g_zlibLevelApplied, r, cap); }   // brand.h .../netcomp
// user_settings.json's text (next to x64\), for net_zlib.h's saved choice; "" when it cannot be read
static std::string user_settings_text() {
    wchar_t exe[MAX_PATH];
    GetModuleFileNameW(nullptr, exe, MAX_PATH);            // <game>\x64\Stonehearth.exe
    std::wstring dir(exe);
    dir = dir.substr(0, dir.find_last_of(L"\\/"));
    dir = dir.substr(0, dir.find_last_of(L"\\/"));
    FILE* f = _wfsopen((dir + L"\\user_settings.json").c_str(), L"rb", _SH_DENYNO);
    if (!f) return std::string();
    std::string t; char buf[8192]; size_t n;
    while ((n = fread(buf, 1, sizeof(buf), f)) > 0) t.append(buf, n);
    fclose(f);
    return t;
}
static bool apply_zlib_level(uint8_t* eng, int level) {
    uint8_t* seq = eng + netz::kRvaLevelSeq;
    if (memcmp(seq + 13, netz::kAfter, sizeof(netz::kAfter)) != 0 ||
        !netz::call_goes_to_init([&](uint32_t rva) { return (const uint8_t*)(eng + rva); })) {
        logf("REFUSED net_zlib_level %d: the SendQueue deflateInit2_ call at 0x%X differs", level, netz::kRvaCall);
        return false;
    }
    uint8_t want[13];
    if (!netz::make_patch(seq, level, want)) { logf("REFUSED net_zlib_level %d: the level / windowBits / method bytes at 0x%X differ", level, netz::kRvaLevelSeq); return false; }
    for (int attempt = 0; attempt < 20; attempt++) {
        ThreadSet ts;
        if (suspend_others(ts, seq + 1, 12)) {
            const bool wrote = write_code(seq, want, 13);
            resume_all(ts);
            if (!wrote) { logf("REFUSED net_zlib_level %d: the sequence's page could not be made writable", level); return false; }
            int l = 0, wb = 0, m = 0;
            netz::decode(seq, &l, &wb, &m);
            g_zlibLevelApplied = l;
            logf("net_zlib_level: SendQueue zlib level %d (windowBits %d, method %d; stock 9 / 15 / 8) at %p", l, wb, m, seq);
            return true;
        }
        resume_all(ts);
        Sleep(5);
    }
    logf("REFUSED net_zlib_level %d: a thread kept executing inside the sequence", level);
    return false;
}

// ---- join_zlib_level (join_zlib.h, docs\join_freeze.md fix A): send buffers of 4 MB or more (a player's join burst)
//      deflate at this level; the engine's own deflateParams switches the connection's z_stream before DeflateBuffer and
//      back after it. Two prologue hooks: DeflateBuffer 0x69E210 (the switch, per buffer) and SendQueue::Flush 0x69E900
//      (the burst's totals and the flush time around it -> one hook.log line per burst). 0 = off: neither is installed.
static jz::Engine g_jzEng;                              // .orig = DeflateBuffer's trampoline, .params = deflateParams
static void (*g_jzFlushOrig)(void*, void*, void*, void*);
static volatile long g_jzStop;                          // a switch went wrong: no more switches this session
static volatile LONG g_jzBursts;
static thread_local jz::Totals* t_jzTot;                // the hooked Flush running on this thread
static int64_t jz_now() { LARGE_INTEGER t; QueryPerformanceCounter(&t); return t.QuadPart; }
static void jz_log(const jz::Totals& t, int64_t flushTicks) {
    const uint32_t n = (uint32_t)InterlockedIncrement(&g_jzBursts);
    if (!jz::log_this(n)) return;
    char line[512];
    jz::format_line(line, sizeof(line), n, t, flushTicks, g_qpf.QuadPart / 1000.0);
    logf("%s", line);
}
static int hk_jz_deflate_buffer(void* tw, void* strm, const uint8_t* in, uint64_t inLen, uint8_t* out, int outCap) {
    jz::Totals local = {};
    jz::Totals* t = t_jzTot ? t_jzTot : &local;
    const int r = jz::deflate_buffer(g_jzEng, g_feat.joinZlibLevel, *t, &g_jzStop, jz_now, tw, strm, in, inLen, out, outCap);
    if (t == &local && local.big) jz_log(local, -1);   // no hooked Flush around it (its hook refused): the buffer alone
    return r;
}
struct JzScope {                                        // restores t_jzTot also when Flush throws through this frame
    jz::Totals tot = {}; jz::Totals* prev;
    JzScope() : prev(t_jzTot) { t_jzTot = &tot; }
    ~JzScope() { t_jzTot = prev; }
};
static void hk_jz_flush(void* a, void* b, void* c, void* d) {
    JzScope s;
    const int64_t t0 = jz_now();
    g_jzFlushOrig(a, b, c, d);
    const int64_t dt = jz_now() - t0;
    if (s.tot.big) jz_log(s.tot, dt);
}
static void jz_install(uint8_t* eng, int level) {
    if (const char* bad = jz::check_image([&](uint32_t rva) { return (const uint8_t*)(eng + rva); })) {
        logf("REFUSED join_zlib_level %d: %s", level, bad);
        return;
    }
    g_jzEng.params = (jz::deflate_params_t)(eng + jz::kRvaDeflateParams);
    // Flush first: a DeflateBuffer hook without it still switches and logs per buffer
    if (!install_hook(eng + jz::kRvaFlush, jz::kFlushHead, jz::kFlushStolen, (void*)hk_jz_flush, "SendQueue::Flush (join_zlib)", (void**)&g_jzFlushOrig))
        logf("join_zlib_level: the Flush hook refused: burst lines per buffer, without the flush time");
    if (!install_hook(eng + jz::kRvaDeflateBuffer, jz::kDeflateBufferHead, jz::kDeflateBufferStolen, (void*)hk_jz_deflate_buffer,
                      "SendQueue::DeflateBuffer (join_zlib)", (void**)&g_jzEng.orig)) {
        logf("REFUSED join_zlib_level %d: the DeflateBuffer hook did not install (joins deflate at the stream's level)", level);
        return;
    }
    logf("join_zlib_level: send buffers >= %u MB (join bursts) deflate at level %d, the stream's own level after each", jz::kMinBytes >> 20, level);
}

// ---- clock_wrap_fix (core logic + engine facts in clock_fix.h). Two parts, both exact until a clock
// crosses a 32-bit boundary and wrap-safe after it:
//  1. Lua real time: ScriptHost::get_realtime 0xC60C20 / get_realtime_us 0xC60C60 are replaced (prologue hooks, the
//     originals never run): they return the engine's own ms / us value WITHOUT the final 32-bit truncation, minus a
//     multiple of 2^32 fixed at install, so the first values equal what Lua got before and later ones keep counting up.
//     In the engine's timeGetTime mode the ms source is timeGetTime extended to 64 bits (ClkExt, under a lock).
//  2. Native real-time trackers: the raw timeGetTime() call each loop iteration feeds (server 0x76BEC5 -> Simulation+0x1690,
//     client 0x261EF4 -> +0xBA0; both then call 0x793F70) becomes a call into clk_tracker_now: a tracker first seen fresh
//     counts from 4.66 h in its own domain (wraps after ~49.5 days of game uptime, not at the PC's next boundary).
// Not covered: the frame deadlines in the engine's timeGetTime mode (force_low_res_timer / unreliable QPC; 0x7A5AC0 and
// five more clock functions read timeGetTime and truncate) - the server would stall at that wrap. Logged at install.
#include "clock_fix.h"
static bool g_clkLuaOn, g_clkTrackersOn;
static SRWLOCK g_clkLock = SRWLOCK_INIT;
static ClkExt g_clkTgt;                                    // timeGetTime extended (engine's timeGetTime mode only)
static volatile bool g_clkK0Set[2][2];                     // [ms, us][QPC mode, timeGetTime mode]: offset captured
static uint64_t g_clkK0[2][2];                             // continuity offsets (multiples of 2^32), set at the first call
static ClkDomain g_clkDom[2];                              // [0] server real-time tracker, [1] client (own thread each)
static inline bool clk_ms_mode() { return *(volatile uint8_t*)(g_engBase + 0x262A4D1) != 0; }
static inline int64_t clk_qpf() {                          // the engine's QPC frequency (engine+0x262A4E0) = QueryPerformanceFrequency
    const int64_t f = *(volatile int64_t*)(g_engBase + 0x262A4E0);
    return f > 0 ? f : g_qpf.QuadPart;
}
static uint64_t clk_tgt_ext() {
    AcquireSRWLockExclusive(&g_clkLock);
    const uint64_t v = clk_extend(g_clkTgt, timeGetTime());
    ReleaseSRWLockExclusive(&g_clkLock);
    return v;
}
static uint64_t clk_full(int kind, int* modeOut) {          // kind 0: 0x7A5B00 ms, 1: 0x7A5A10(0x7A5AC0()) us; before truncation
    const int m = clk_ms_mode() ? 1 : 0;
    if (modeOut) *modeOut = m;
    if (m) { const uint64_t t = clk_tgt_ext(); return kind ? t * 1000 : t; }
    LARGE_INTEGER q; QueryPerformanceCounter(&q);
    return kind ? clk_qpc_to_us(q.QuadPart, clk_qpf()) : clk_qpc_to_ms(q.QuadPart, clk_qpf());
}
static uint64_t clk_lua(int kind) {                        // the extended Lua value: equals the original 32-bit one until it wraps
    int m = 0;
    const uint64_t full = clk_full(kind, &m);
    if (!g_clkK0Set[kind][m]) {
        AcquireSRWLockExclusive(&g_clkLock);
        if (!g_clkK0Set[kind][m]) { g_clkK0[kind][m] = clk_k0(full); MemoryBarrier(); g_clkK0Set[kind][m] = true; }
        ReleaseSRWLockExclusive(&g_clkLock);
    }
    return full - g_clkK0[kind][m];
}
static double hk_get_realtime() { return (double)clk_lua(0) / 1000.0; }   // original: (uint32 ms) / 1000.0
static double hk_get_realtime_us() { return (double)clk_lua(1); }         // original: (double)(uint32 us)
static uint32_t clk_tracker_detour(int which, uint64_t tracker) {
    bool sight = false;
    const uint32_t raw = timeGetTime();
    const uint32_t stored = *(volatile uint32_t*)tracker;
    const uint32_t v = clk_tracker_now(g_clkDom[which], tracker, stored, raw, &sight);
    if (sight) logf("clock wrap fix: %s real-time tracker %p first update%s (timeGetTime %u, %.1f days before its wrap)",
                    which ? "client" : "server", (void*)tracker,
                    g_clkDom[which].own ? ": own clock domain from 16777216 ms" : ": already running on raw timeGetTime, kept (not covered)",
                    raw, (4294967296.0 - raw) / 86400000.0);
    return v;
}
static uint32_t hk_rt_server(uint64_t tracker) { return clk_tracker_detour(0, tracker); }
static uint32_t hk_rt_client(uint64_t tracker) { return clk_tracker_detour(1, tracker); }
static const Site kSiteGetRealtime   = { 0xC60C20, {0x48,0x83,0xEC,0x28,0xE8,0x73,0xC1,0x3F,0xFF,0x0F,0x57,0xC0,0xF2,0x48,0x0F,0x2A}, 9, "ScriptHost::get_realtime" };
static const Site kSiteGetRealtimeUs = { 0xC60C60, {0x48,0x83,0xEC,0x28,0xE8,0xF5,0xA4,0x3A,0xFF,0x48,0x8B,0xC8,0xE8,0xD7,0x53,0x3D}, 9, "ScriptHost::get_realtime_us" };
static const uint32_t kRvaRtServerCall = 0x76BEC5, kRvaRtClientCall = 0x261EF4, kRvaTimeGetTimeIat = 0x3AD7698;
static const uint8_t kRtServerAfter[] = { 0x8B,0xD0, 0x48,0x8D,0x8B,0x90,0x16,0x00,0x00 };   // mov edx,eax; lea rcx,[rbx+1690h]
static const uint8_t kRtClientAfter[] = { 0x8B,0xD0, 0x49,0x8D,0x8D,0xA0,0x0B,0x00,0x00 };   // mov edx,eax; lea rcx,[r13+0BA0h]
static const uint8_t kRtServerStub[]  = { 0x48,0x8D,0x8B,0x90,0x16,0x00,0x00 };              // relay: lea rcx,[rbx+1690h]
static const uint8_t kRtClientStub[]  = { 0x49,0x8D,0x8D,0xA0,0x0B,0x00,0x00 };              // relay: lea rcx,[r13+0BA0h]
static void clk_install(uint8_t* e) {
    const bool ms = clk_ms_mode();
    const uint64_t fullMs = clk_full(0, nullptr), fullUs = clk_full(1, nullptr);
    const bool a = install_hook(e + kSiteGetRealtime.rva, kSiteGetRealtime.expect, kSiteGetRealtime.stolen, (void*)hk_get_realtime,
                                kSiteGetRealtime.name) != nullptr;
    const bool b = a && install_hook(e + kSiteGetRealtimeUs.rva, kSiteGetRealtimeUs.expect, kSiteGetRealtimeUs.stolen,
                                     (void*)hk_get_realtime_us, kSiteGetRealtimeUs.name) != nullptr;
    g_clkLuaOn = a && b;
    const bool sOk = memcmp(e + kRvaRtServerCall + 6, kRtServerAfter, sizeof(kRtServerAfter)) == 0;
    const bool cOk = memcmp(e + kRvaRtClientCall + 6, kRtClientAfter, sizeof(kRtClientAfter)) == 0;
    if (!sOk || !cOk) logf("REFUSED clock wrap fix trackers: %s call site bytes differ", sOk ? "client" : "server");
    else g_clkTrackersOn = patch_call_ind6(e + kRvaRtServerCall, e + kRvaTimeGetTimeIat, (void*)hk_rt_server, "real-time tracker (server)",
                                           kRtServerStub, sizeof(kRtServerStub))
                        && patch_call_ind6(e + kRvaRtClientCall, e + kRvaTimeGetTimeIat, (void*)hk_rt_client, "real-time tracker (client)",
                                           kRtClientStub, sizeof(kRtClientStub));
    logf("clock wrap fix: Lua get_realtime/get_realtime_us %s, native real-time trackers %s; engine clock %s; now %llu ms / %llu us "
         "(Lua's 32-bit values would wrap in %.1f days / %.1f min)", g_clkLuaOn ? "ON" : "OFF (hook failed)",
         g_clkTrackersOn ? "ON" : "OFF (patch failed)",
         ms ? "timeGetTime (force_low_res_timer or unreliable QPC): its frame deadlines still wrap after 49.7 days of uptime (not covered)" : "QPC",
         (unsigned long long)fullMs, (unsigned long long)fullUs,
         (4294967296.0 - (double)(fullMs & 0xFFFFFFFFull)) / 86400000.0, (4294967296.0 - (double)(fullUs & 0xFFFFFFFFull)) / 60000000.0);
}

// ---- compound_think_fix (docs\engine_checks_1_1.md section 4). The engine's compound action (CompoundAction, C++ in this
//      build) hands its base Lua action an `ai` (ActionAIContext) whose set_think_output 0x10A0470 pushes the output into
//      the compound's saved outputs (+0xB0 / +0xB8, 16-byte luabind objects) and starts the first step (0x10B0C30) with
//      the unit's CURRENT, without looking at the compound's thinking flag (+0x1BE: set only by start_thinking 0x10A41B0,
//      cleared only by stop_thinking 0x10A7FC0, which clears it and the outputs and stops the steps FIRST and calls the
//      base action's Lua stop_thinking LAST). The steps' own callback 0x10932B0 does check the flag. So a trace, event or
//      deferred Lua callback that calls ai:set_think_output() in or after stop_thinking pushes an output into a stopped
//      compound: the step start finds no CURRENT -> CHECK execution_frame.cpp:878, and the output stays -> the compound's
//      next start_thinking fails CHECK compound_action.cpp:444 (2026-12-13: a cleric's heal -> move_to_targetable_location
//      -> goto_location; also 2026-12-05). Here:
//      A  set_think_output on a compound that is not thinking, or that already holds an output (stock: CHECK :151 "called
//         set_think_output() multiple times"), returns at once: nothing pushed, no step started, no Lua error.
//      B  start_thinking on a compound that is not thinking but still holds outputs (a backstop: with A no known path
//         leaves one) clears them with the engine's own clear 0x10B4290 (what stop_thinking does), then runs as stock.
//      Both change only what stock answers with a CHECK error. Offsets checked in the bytes (dumpbin, 2026-12-14).
static const Site kSiteCaSetThinkOutput = { 0x10A0470, {0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x55}, 5,
                                            "ActionAIContext::set_think_output" };
static const Site kSiteCaStartThinking  = { 0x10A41B0, {0x48,0x8B,0xC4,0x4C,0x89,0x40,0x18,0x48,0x89,0x50,0x10,0x48,0x89,0x48,0x08,0x55}, 7,
                                            "CompoundAction::start_thinking" };
static const uint32_t kRvaCaOutputsClear = 0x10B4290;      // void clear(vector<luabind::object>*): unref each, last = first
static const uint8_t kCaOutputsClearHead[] = { 0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x74,0x24,0x10,0x57,0x48,0x83,0xEC,0x20,
                                               0x48,0x8B,0x71,0x08,0x48,0x8B,0xF9,0x48,0x8B,0x19 };
static const uint32_t kCaCtxCompound = 0x18, kCaOutFirst = 0xB0, kCaOutLast = 0xB8, kCaThinking = 0x1BE;
// set_think_output(ctx, L, args): L is the caller's lua_State (its CHECK raises lua_error on it); r9 passed through.
// start_thinking: 4 register arguments + 1 on the stack ([rsp+28h], read at 0x10A558D), all passed through.
typedef uint64_t (*ca_set_think_output_t)(uint8_t* ctx, lua_State* L, void* args, void* r9);
typedef uint64_t (*ca_start_thinking_t)(uint8_t* ca, void* a2, void* a3, void* a4, void* a5);
static ca_set_think_output_t g_caStoOrig;
static ca_start_thinking_t g_caStOrig;
static void (*g_caOutputsClear)(void* outputs);
static volatile LONG g_caSkipIdle, g_caSkipHeld, g_caCleared;
static bool ca_log_now(LONG n) { return n <= 5 || n == 10 || n == 100 || n == 1000 || n % 10000 == 0; }
static uint64_t hk_ca_set_think_output(uint8_t* ctx, lua_State* L, void* args, void* r9) {
    uint8_t* ca = ctx ? *(uint8_t**)(ctx + kCaCtxCompound) : nullptr;
    if (ca) {
        const bool thinking = *(volatile uint8_t*)(ca + kCaThinking) != 0;
        const bool held = *(uint8_t**)(ca + kCaOutFirst) != *(uint8_t**)(ca + kCaOutLast);
        if (!thinking || held) {
            const LONG n = InterlockedIncrement(thinking ? &g_caSkipHeld : &g_caSkipIdle);
            if (ca_log_now(n)) {
                char site[260] = "no Lua frame";
                lua_site_seh(L, site, sizeof(site));
                logf("compound think fix: set_think_output %s at %s - skipped (%ld so far)",
                     thinking ? "a second time while thinking (stock: CHECK compound_action.cpp:151)"
                              : "on a compound that is not thinking (stock: CHECK execution_frame.cpp:878, then compound_action.cpp:444)",
                     site, (long)n);
            }
            return 0;                                      // the original's eax is unused (a void method for Lua)
        }
    }
    return g_caStoOrig(ctx, L, args, r9);
}
static uint64_t hk_ca_start_thinking(uint8_t* ca, void* a2, void* a3, void* a4, void* a5) {
    if (ca && !*(volatile uint8_t*)(ca + kCaThinking) && *(uint8_t**)(ca + kCaOutFirst) != *(uint8_t**)(ca + kCaOutLast)) {
        const size_t left = (size_t)(*(uint8_t**)(ca + kCaOutLast) - *(uint8_t**)(ca + kCaOutFirst)) / 16;
        g_caOutputsClear(ca + kCaOutFirst);
        const LONG n = InterlockedIncrement(&g_caCleared);
        if (ca_log_now(n))
            logf("compound think fix: start_thinking found %zu think output(s) left from before - cleared (stock: CHECK "
                 "compound_action.cpp:444; %ld so far)", left, (long)n);
    }
    return g_caStOrig(ca, a2, a3, a4, a5);
}
static void ca_install(uint8_t* e) {
    if (memcmp(e + kRvaCaOutputsClear, kCaOutputsClearHead, sizeof(kCaOutputsClearHead)) != 0) {
        logf("compound think fix: REFUSED (the outputs clear's bytes differ)");
        return;
    }
    g_caOutputsClear = (void (*)(void*))(e + kRvaCaOutputsClear);
    const bool b = install_hook(e + kSiteCaStartThinking.rva, kSiteCaStartThinking.expect, kSiteCaStartThinking.stolen,
                                (void*)hk_ca_start_thinking, kSiteCaStartThinking.name, (void**)&g_caStOrig) != nullptr;
    const bool a = install_hook(e + kSiteCaSetThinkOutput.rva, kSiteCaSetThinkOutput.expect, kSiteCaSetThinkOutput.stolen,
                                (void*)hk_ca_set_think_output, kSiteCaSetThinkOutput.name, (void**)&g_caStoOrig) != nullptr;
    logf("compound think fix: set_think_output guard %s, start_thinking backstop %s", a ? "ON" : "OFF (hook failed)",
         b ? "ON" : "OFF (hook failed)");
}

// ---- A* node pool chunk cache (pool_cache_kb=N; memory section, docs\memory_section.md 3). Every search's
//      boost::object_pool of nodes (pf+0x2E8, element 0x38) is thrown away by ClearNodes and rebuilt from scratch: chunks of
//      32, 64, 128 ... nodes (1.8 KB, 3.6 KB, ... doubling) from operator new(nothrow) in the grow function 0xB54940
//      (calls at 0xB54995 / 0xB549DE), freed with operator delete in the pool teardown 0xB37DB0 (call at 0xB37E99,
//      block size = rbp + 0x10 - block there). 43 GB of churn in 42 min (run 20261118_012823), the medium chunks through
//      the NT heap backend (fragmentation) and the big ones through VirtualAlloc (page faults on every search).
//      Here: freed chunks of up to 2 MB are kept per exact size (at most 2 per size, N KB in all) and handed back to the
//      next grow of the same size. Every cached block is an ordinary engine CRT block, so anyone may free it with
//      operator delete; a miss calls the engine's own operator new(nothrow).
static const uint32_t kRvaPoolGrowCall1 = 0xB54995, kRvaPoolGrowCall2 = 0xB549DE, kRvaPoolFreeCall = 0xB37E99;
static const uint32_t kRvaOpNewNothrow = 0x3E252, kRvaOpDelete = 0xA146;
typedef void* (*op_new_nothrow_t)(size_t, const void*);
typedef void (*op_delete_t)(void*);
static op_new_nothrow_t g_opNewNothrow; static op_delete_t g_opDelete;
struct PcClass { size_t size; uint32_t n; void* p[2]; };
static PcClass g_pc[32];
static SRWLOCK g_pcLock = SRWLOCK_INIT;
static size_t g_pcBytes, g_pcCap;
static volatile LONG64 g_pcHits, g_pcMisses, g_pcKept, g_pcFreed, g_pcAbOff;
static void* pc_alloc(size_t size, const void* tag) {
    if (!(g_feat.abSeconds && g_feat.abPoolCache && !g_abMode)) {
        void* r = nullptr;
        AcquireSRWLockExclusive(&g_pcLock);
        for (PcClass& c : g_pc) if (c.size == size) { if (c.n) { r = c.p[--c.n]; g_pcBytes -= size; } break; }
        ReleaseSRWLockExclusive(&g_pcLock);
        if (r) { InterlockedIncrement64(&g_pcHits); return r; }
        InterlockedIncrement64(&g_pcMisses);
    }
    return g_opNewNothrow(size, tag);
}
static volatile LONG64 g_pcSizeOdd;
static size_t pc_heap_size(void* p) {                       // the engine CRT = the process heap (eng_alloc=0 is required)
    __try { return HeapSize(GetProcessHeap(), 0, p); } __except (EXCEPTION_EXECUTE_HANDLER) { return (size_t)-1; }
}
static void pc_free(void* p, size_t size) {
    bool kept = false;
    // the size comes from the caller's registers: cache a block only when the heap agrees on it exactly
    if (p && size && size <= (2u << 20) && !(g_feat.abSeconds && g_feat.abPoolCache && !g_abMode) &&
        (pc_heap_size(p) == size || (InterlockedIncrement64(&g_pcSizeOdd), false))) {
        AcquireSRWLockExclusive(&g_pcLock);
        if (g_pcBytes + size <= g_pcCap) {
            PcClass* c = nullptr;
            for (PcClass& x : g_pc) if (x.size == size) { c = &x; break; }
            if (!c) for (PcClass& x : g_pc) if (!x.size) { x.size = size; x.n = 0; c = &x; break; }
            if (c && c->n < 2) { c->p[c->n++] = p; g_pcBytes += size; kept = true; }
        }
        ReleaseSRWLockExclusive(&g_pcLock);
    }
    if (kept) { InterlockedIncrement64(&g_pcKept); return; }
    InterlockedIncrement64(&g_pcFreed);
    g_opDelete(p);
}
static bool g_pcOn;
static void pc_install(uint8_t* eng) {
    g_opNewNothrow = (op_new_nothrow_t)(eng + kRvaOpNewNothrow);
    g_opDelete = (op_delete_t)(eng + kRvaOpDelete);
    g_pcCap = (size_t)g_feat.poolCacheKb << 10;
    if (g_feat.engAlloc) { logf("REFUSED A* node pool cache: needs eng_alloc=0 (block sizes are checked with HeapSize on the process heap)"); return; }
    // free site: rcx = block; size = rbp + 0x10 - rcx  ->  lea rdx,[rbp+10h] ; sub rdx,rcx ; jmp pc_free
    static const uint8_t kFreeStub[] = { 0x48, 0x8D, 0x55, 0x10, 0x48, 0x2B, 0xD1 };
    // the free site's surroundings, checked byte for byte: mov rcx,r12 ; call ; movdqa [rsp+30h],xmm6 ; and rbp = r12-0x10+size
    static const uint8_t kFreeCtx[] = { 0x49, 0x8B, 0xCC, 0xE8 };
    static const uint8_t kLeaRbp[] = { 0x49, 0x8D, 0x6C, 0x24, 0xF0, 0x48, 0x03, 0x6C, 0x24, 0x38 };
    if (memcmp(eng + kRvaPoolFreeCall - 3, kFreeCtx, 4) != 0 || memcmp(eng + 0xB37E2C, kLeaRbp, sizeof(kLeaRbp)) != 0) {
        logf("REFUSED A* node pool cache: free site context differs"); return;
    }
    bool a = patch_call(eng + kRvaPoolGrowCall1, eng + kRvaOpNewNothrow, (void*)pc_alloc, "A* node pool grow (1)");
    bool b = a && patch_call(eng + kRvaPoolGrowCall2, eng + kRvaOpNewNothrow, (void*)pc_alloc, "A* node pool grow (2)");
    bool c = b && patch_call(eng + kRvaPoolFreeCall, eng + kRvaOpDelete, (void*)pc_free, "A* node pool teardown free", kFreeStub, sizeof(kFreeStub));
    g_pcOn = a && b && c;
}
static void pc_log() {
    size_t bytes; AcquireSRWLockShared(&g_pcLock); bytes = g_pcBytes; ReleaseSRWLockShared(&g_pcLock);
    logf("A* node pool cache (%d KB cap): grow hits %lld, misses %lld; teardown kept %lld, freed %lld (size check failed %lld); %.1f MB held now",
         g_feat.poolCacheKb, (long long)g_pcHits, (long long)g_pcMisses, (long long)g_pcKept, (long long)g_pcFreed, (long long)g_pcSizeOdd, bytes / 1048576.0);
}

// ---- Building template header pass (tpl_hdr; docs\building_templates.md F2). Lua
// _radiant.res.load_custom_building_template_headers() = 0x18071DE60(res, L, result, headers = 1) walks every enabled base
// mod and building-template mod and calls the per-mod loader 0x18071E070(res, L, mod, location, steam_id, result,
// headers) at 0x18071DF93. For every *.json the loader calls read_json_file 0x180726E40, which reads the WHOLE file into
// a std::string (0x1802657B0, called at 0x180726EC5) and gives it to libjson; in header mode only the "header" child is
// converted to Lua. tpl_hdr=1 marks the per-mod call (thread-local) when headers != 0 and rewrites the string that
// read_json_file got to {"header":...} (tpl_header.h), so libjson strips and splits ~0.5 KB instead of the whole
// building. Only files that are completely valid JSON are cut (tpl_header.h); a damaged file is left whole, so it is
// skipped or shown exactly as without the feature. Nothing else changes: placing a template
// (get_custom_building_template) and load_building_templates_from_mod (headers = 0) still read whole files, and the
// 0x1802657B0 helper is redirected only at this one call site. tpl_hdr=2 only measures (files, bytes, time per mod).
// tpl_modpage=1 (F4): the Lua binding load_building_templates_from_mod (0x180CF67F0, title-screen mods page; its only
// script user keeps just .header) calls the same loader with headers = 0 at 0x180CF685B, i.e. converts whole templates
// to Lua; redirected here it runs in header mode (and gets the header-only read too when tpl_hdr=1).
static const uint32_t kRvaTplModCall   = 0x71DF93;    // in 0x18071DE60: call per-mod loader (E8 -> thunk 0x5B35C -> 0x71E070)
static const uint32_t kRvaTplPageCall  = 0xCF685B;    // in 0x180CF67F0 (load_building_templates_from_mod): same loader, headers = 0
static const uint32_t kRvaTplModThunk  = 0x5B35C;
static const uint32_t kRvaTplModFn     = 0x71E070;
static const uint32_t kRvaTplReadCall  = 0x726EC5;    // in read_json_file 0x180726E40: stream -> string (E8 -> thunk 0x2CE44 -> 0x2657B0)
static const uint32_t kRvaTplReadThunk = 0x2CE44;
static const uint32_t kRvaTplReadFn    = 0x2657B0;
typedef void  (*tpl_mod_t)(void*, void*, void*, uint64_t, void*, void*, uint64_t);
typedef void* (*tpl_read_t)(void*, void*, void*, void*);
static tpl_mod_t  g_tplModOrig;
static tpl_read_t g_tplReadOrig;
struct TplPass { bool on; int files, cut, whole; int64_t bytesIn, bytesOut; };
static thread_local TplPass t_tpl;

static void* hk_tpl_read(void* str, void* stream, void* a3, void* a4) {
    void* r = g_tplReadOrig(str, stream, a3, a4);
    TplPass& p = t_tpl;
    if (p.on) {
        EngString* s = (EngString*)str;
        p.files++;
        p.bytesIn += (int64_t)s->size;
        if (g_feat.tplHdr == 1) {
            char* d = s->cap > 15 ? s->u.ptr : s->u.buf;
            size_t n = tpl_header_only(d, s->size);  // in place; capacity unchanged, NUL-terminated
            if (n) { s->size = n; p.cut++; } else p.whole++;
        }
        p.bytesOut += (int64_t)s->size;
    }
    return r;
}

static void tpl_pass(bool page, void* res, void* L, void* mod, uint64_t location, void* steamId, void* result) {
    struct Off { ~Off() { t_tpl.on = false; } } off;   // also when the engine throws (bad file -> Lua error)
    TplPass& p = t_tpl;
    p = TplPass{};
    p.on = true;
    LARGE_INTEGER q0, q1; QueryPerformanceCounter(&q0);
    g_tplModOrig(res, L, mod, location, steamId, result, 1);
    QueryPerformanceCounter(&q1);
    p.on = false;
    const double ms = ticks_to_ms(q1.QuadPart - q0.QuadPart);
    if (!g_feat.tplHdr)                                  // mods page alone: the file reads are not counted
        logf("tpl_modpage: %-32s header mode, %7.1f ms", es_copy((const EngString*)mod).c_str(), ms);
    else if (p.files || page)
        logf("%s%s: %-32s %4d files, %7.2f MB read -> %8.1f KB to libjson (%d header-only, %d read whole), %7.1f ms",
             page ? "tpl_modpage" : "tpl_hdr", g_feat.tplHdr == 2 ? " (measure)" : "", es_copy((const EngString*)mod).c_str(),
             p.files, p.bytesIn / 1048576.0, p.bytesOut / 1024.0, p.cut, p.whole, ms);
}

static void hk_tpl_mod(void* res, void* L, void* mod, uint64_t location, void* steamId, void* result, uint64_t headers) {
    if (!(uint8_t)headers || t_tpl.on) { g_tplModOrig(res, L, mod, location, steamId, result, headers); return; }
    tpl_pass(false, res, L, mod, location, steamId, result);
}

static void hk_tpl_page(void* res, void* L, void* mod, uint64_t location, void* steamId, void* result, uint64_t /*headers = 0*/) {
    if (t_tpl.on) { g_tplModOrig(res, L, mod, location, steamId, result, 1); return; }
    tpl_pass(true, res, L, mod, location, steamId, result);   // header mode: only .header is used by the mods page
}

static bool tpl_install(uint8_t* e, bool hdr, bool page) {
    auto thunkTo = [&](uint32_t thunk, uint32_t fn) { return e[thunk] == 0xE9 && e + thunk + 5 + *(int32_t*)(e + thunk + 1) == e + fn; };
    if (!thunkTo(kRvaTplModThunk, kRvaTplModFn) || !thunkTo(kRvaTplReadThunk, kRvaTplReadFn)) { logf("REFUSED tpl_hdr/tpl_modpage: thunk bytes differ"); return false; }
    // the mods-page call site must still pass headers = 0 (mov byte [rsp+30h], 0 right before the argument setup)
    static const uint8_t kPageArg[] = { 0xC6, 0x44, 0x24, 0x30, 0x00 };
    if (page && memcmp(e + 0xCF683B, kPageArg, sizeof(kPageArg)) != 0) { logf("REFUSED tpl_modpage: call site bytes differ"); return false; }
    g_tplModOrig  = (tpl_mod_t)(e + kRvaTplModThunk);
    g_tplReadOrig = (tpl_read_t)(e + kRvaTplReadThunk);
    bool ok = true;
    if (hdr) {   // the read detour first: it is inert until a per-mod detour sets the thread-local flag
        ok = patch_call(e + kRvaTplReadCall, e + kRvaTplReadThunk, (void*)hk_tpl_read, "read_json_file: read (tpl_hdr)")
          && patch_call(e + kRvaTplModCall, e + kRvaTplModThunk, (void*)hk_tpl_mod, "template headers: per-mod (tpl_hdr)");
    }
    if (ok && page) ok = patch_call(e + kRvaTplPageCall, e + kRvaTplModThunk, (void*)hk_tpl_page, "mods page: per-mod (tpl_modpage)");
    return ok;
}

// ---- v5 pre-call stubs: save all argument registers, call mut_pre(kind, rcx, rdx), restore, jump to the trampoline.
// The original function then runs with its exact arguments (stack args included) and its own return address.
struct MutSite { uint32_t rva; uint8_t expect[16]; size_t stolen; const char* name; int kind; };
static const MutSite kMutSites[] = {
    { 0xB4BF60, {0x48,0x8B,0xC4,0x48,0x89,0x50,0x10,0x48,0x89,0x48,0x08,0x55,0x56,0x57,0x41,0x54}, 7, "AStar::restart",             MK_RESTART },
    { 0xB4F760, {0x4C,0x8B,0xDC,0x49,0x89,0x53,0x10,0x53,0x55,0x56,0x57,0x41,0x54,0x41,0x56,0x41}, 7, "AStar::start",               MK_START },
    { 0xB39070, {0x48,0x89,0x54,0x24,0x10,0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54}, 5, "AStar::add_destination",     MK_ADD_DST },
    { 0xB4AA20, {0x48,0x89,0x54,0x24,0x10,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}, 5, "AStar::remove_destination",  MK_REMOVE_DST },
    { 0xB477C0, {0x48,0x89,0x54,0x24,0x10,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}, 5, "AStar::OnDstChanged",        MK_DST_CHANGED },
    { 0xB49B90, {0x4C,0x89,0x44,0x24,0x18,0x48,0x89,0x54,0x24,0x10,0x55,0x53,0x56,0x57,0x41,0x54}, 5, "AStar::RemoveDstInternal",   MK_REMOVE_DST_INT },
    { 0xE39070, {0x48,0x89,0x54,0x24,0x10,0x56,0x57,0x41,0x56,0x48,0x83,0xEC,0x60,0x48,0xC7,0x44}, 5, "AStar::destroy(lua)",        MK_DESTROY },
};
// Each pre-call stub's trampoline: DATA the stub reads (mov rax, &slot; jmp [rax]), not bytes inside the stub, so
// install_hook can set it after the stubs' page is sealed (W^X; until beta 3 the slot sat in the writable stub page)
static const size_t kMutN = sizeof(kMutSites) / sizeof(kMutSites[0]);
static void* g_mutTramp[kMutN];
static int install_mutator_hooks(HMODULE eng, uint32_t skipMask = 0) {   // skipMask: kinds whose site another hook owns (it calls mut_pre)
    uint8_t* mem = cm::page_any(cm::kPage);                // every stub written first, the page sealed, then the hooks
    if (!mem) return 0;
    uint8_t* starts[kMutN] = {};
    size_t used = 0;
    for (size_t i = 0; i < kMutN; i++) {
        const MutSite& s = kMutSites[i];
        if (skipMask & (1u << s.kind)) continue;
        if (used + 192 > cm::kPage) break;                 // (one stub is ~130 bytes; 7 of them)
        uint8_t* p = mem + used; uint8_t* start = p;
        auto put = [&](std::initializer_list<uint8_t> b) { for (uint8_t x : b) *p++ = x; };
        auto put64 = [&](uint64_t v) { memcpy(p, &v, 8); p += 8; };
        put({ 0x48, 0xB8 }); put64((uint64_t)&g_inTails);                              // mov rax, &g_inTails
        put({ 0x83, 0x38, 0x00 });                                                     // cmp dword ptr [rax], 0
        put({ 0x0F, 0x84 }); int32_t* jeRel = (int32_t*)p; p += 4; uint8_t* afterJe = p; // je -> final jmp (only tails act)
        put({ 0x51, 0x52, 0x41, 0x50, 0x41, 0x51 });                                   // push rcx, rdx, r8, r9
        put({ 0x48, 0x83, 0xEC, 0x68 });                                               // sub rsp, 0x68 (16-aligned)
        put({ 0xF3,0x0F,0x7F,0x44,0x24,0x20, 0xF3,0x0F,0x7F,0x4C,0x24,0x30,              // movdqu [rsp+20/30], xmm0/1
              0xF3,0x0F,0x7F,0x54,0x24,0x40, 0xF3,0x0F,0x7F,0x5C,0x24,0x50 });           // movdqu [rsp+40/50], xmm2/3
        put({ 0x48, 0xB9 }); put64((uint64_t)s.kind);                                  // mov rcx, kind
        put({ 0x48, 0x8B, 0x94, 0x24, 0x80, 0x00, 0x00, 0x00 });                       // mov rdx, [rsp+0x80]  (orig rcx)
        put({ 0x4C, 0x8B, 0x44, 0x24, 0x78 });                                         // mov r8,  [rsp+0x78]  (orig rdx)
        put({ 0x48, 0xB8 }); put64((uint64_t)&mut_pre); put({ 0xFF, 0xD0 });           // mov rax, mut_pre ; call rax
        put({ 0xF3,0x0F,0x6F,0x44,0x24,0x20, 0xF3,0x0F,0x6F,0x4C,0x24,0x30,              // restore xmm0..3
              0xF3,0x0F,0x6F,0x54,0x24,0x40, 0xF3,0x0F,0x6F,0x5C,0x24,0x50 });
        put({ 0x48, 0x83, 0xC4, 0x68 });                                               // add rsp, 0x68
        put({ 0x41, 0x59, 0x41, 0x58, 0x5A, 0x59 });                                   // pop r9, r8, rdx, rcx
        *jeRel = (int32_t)(p - afterJe);
        put({ 0x48, 0xB8 }); put64((uint64_t)&g_mutTramp[i]);                         // mov rax, &trampoline slot (data)
        put({ 0xFF, 0x20 });                                                           // jmp qword ptr [rax] (set by install_hook)
        starts[i] = start;
        used = (size_t)(p - mem + 15) & ~(size_t)15;
    }
    if (!cm::seal(mem, cm::kPage)) return 0;
    int ok = 0;
    for (size_t i = 0; i < kMutN; i++) {
        const MutSite& s = kMutSites[i];
        if (skipMask & (1u << s.kind)) { ok++; continue; }
        if (starts[i] && install_hook((uint8_t*)eng + s.rva, s.expect, s.stolen, starts[i], s.name, &g_mutTramp[i])) ok++;
    }
    return ok;
}

// Gate stub for hot C++ hooks: `if (*gate == 0) jmp trampoline (original) else jmp detour`. Outside parallel rounds the
// hooked engine function costs one compare instead of a call into our C++ code (tile lookups / allocations run
// hundreds of thousands of times per tick on the main thread too).
// The trampoline slot is data the stub reads (W^X: install_hook sets it after the stub's page is sealed); one page
// per gate stub (a handful of gated hooks), written, sealed, then hooked.
static void* g_gateTramp[64]; static volatile LONG g_gateN;
static void* make_gate(volatile LONG* gate, void* detour, void*** trampSlot) {
    const LONG i = InterlockedIncrement(&g_gateN) - 1;
    if (i >= (LONG)(sizeof(g_gateTramp) / sizeof(g_gateTramp[0]))) return nullptr;
    uint8_t* mem = cm::page_any(cm::kPage);
    if (!mem) return nullptr;
    void** slot = &g_gateTramp[i];
    uint8_t* p = mem;
    *p++ = 0x48; *p++ = 0xB8; memcpy(p, &gate, 8); p += 8;           // mov rax, gate
    *p++ = 0x83; *p++ = 0x38; *p++ = 0x00;                           // cmp dword ptr [rax], 0
    *p++ = 0x0F; *p++ = 0x84; int32_t rel = 14; memcpy(p, &rel, 4); p += 4;   // je +14 -> the trampoline jump
    *p++ = 0xFF; *p++ = 0x25; int32_t z = 0; memcpy(p, &z, 4); p += 4; memcpy(p, &detour, 8); p += 8;   // jmp [rip] detour
    *p++ = 0x48; *p++ = 0xB8; memcpy(p, &slot, 8); p += 8;           // mov rax, &trampoline slot (data)
    *p++ = 0xFF; *p++ = 0x20;                                        // jmp qword ptr [rax]
    if (!cm::seal(mem, cm::kPage)) return nullptr;
    *trampSlot = slot;
    return mem;
}

static bool patch_iat(HMODULE mod, const char* dll, const char* func, void* detour, void** orig) {
    auto base = (uint8_t*)mod;
    auto nt = (IMAGE_NT_HEADERS64*)(base + ((IMAGE_DOS_HEADER*)base)->e_lfanew);
    auto& dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    for (auto imp = (IMAGE_IMPORT_DESCRIPTOR*)(base + dir.VirtualAddress); imp->Name; imp++) {
        if (_stricmp((char*)(base + imp->Name), dll) != 0) continue;
        auto names = (IMAGE_THUNK_DATA64*)(base + imp->OriginalFirstThunk);
        auto iat = (IMAGE_THUNK_DATA64*)(base + imp->FirstThunk);
        for (; names->u1.AddressOfData; names++, iat++) {
            if (IMAGE_SNAP_BY_ORDINAL64(names->u1.Ordinal)) continue;
            auto ibn = (IMAGE_IMPORT_BY_NAME*)(base + names->u1.AddressOfData);
            if (strcmp((char*)ibn->Name, func) != 0) continue;
            DWORD old; VirtualProtect(&iat->u1.Function, 8, PAGE_READWRITE, &old);
            *orig = (void*)iat->u1.Function;
            InterlockedExchangePointer((PVOID*)&iat->u1.Function, detour);
            VirtualProtect(&iat->u1.Function, 8, old, &old);
            return true;
        }
    }
    return false;
}

#include "ai_fast.h"   // AI framework speed-ups (ai_rp); own file, see docs\ai_cost.md
#include "lbd_cache.h" // luabind overload dispatch cache (lbd_cache); own file, see docs\luabind_dispatch.md
#include "rm_cache.h"  // server-thread copy of the resource manager's path lookups (rm_cache); docs\resource_cache.md
#include "lb_finalize.h" // luabind finalizer without the __finalize lookup (lb_fin_skip); see docs\ai_cost.md section 3
#include "lua_native.h"   // native ports of hot Lua functions + Lua timing probe (ln_*); own file, see docs/lua_native_ports.md
#include "eq_fast.h"      // eq_fast: luabind == / ~= on Entity / Point3 without the lookup call and scoring (exact), docs/lb_census_item23.md
#include "lua_encode.h"   // lua_encode_fast: the DataStore Lua-data encoder 0x7C85E0 with the plain Lua API (exact), docs/send_path.md
#include "lt_guard.h"     // lt_uaf_guard: drop utility-changed / think-progress notifications whose captured AI LuaThread was freed (docs/stock_bug_guards.md)
#include "audio_probe.h"  // audio_probe (dev only, logging): OpenAL sources made / failed, music tracks without a source
#include "al_sources.h"   // al_sources (a fix): OpenAL Soft's source limit for the game (music stops when 256 are in use)
#include "name_bubble.h"  // name_bubble: the name labels of the names hotkey in the bubble font (docs/name_bubbles.md)
#include "platform.h"     // wine_safe: Linux / Steam Deck (Proton) detection, the platform lines in hook.log + summary.txt
#include "lb_census.h"    // lb_census: luabind boundary census (observe only), docs/lb_census_item23.md
// cpcall_reuse (our lua dll, lapi.c lua_cpcall: cached closures per Lua thread; GC-timing class): set at start next to
// fast_ref; counters of the server thread through radiant_cpcall_stats (calls, reused, created, fallback, nested,
// deepest nesting, Lua threads given a slot table)
typedef int (*cpcstats_t)(unsigned long, unsigned long long*, int);
static cpcstats_t g_cpcStats;
static int g_cpcMode;
static void cpc_summary(FILE* f, uint64_t gameTicks) {
    unsigned long long v[7] = {};
    if (!g_cpcMode || !g_cpcStats || !g_serverTid) return;
    g_cpcStats(g_serverTid, v, 7);
    fprintf(f, "cpcall_reuse\t%d\ncpcall_calls\t%llu\ncpcall_per_tick\t%.2f\ncpcall_reused\t%llu\ncpcall_closures_created\t%llu\n"
               "cpcall_fallback\t%llu\ncpcall_nested\t%llu\ncpcall_depth_max\t%llu\ncpcall_lua_threads\t%llu\n",
            g_cpcMode, v[0], (double)v[0] / (double)(gameTicks ? gameTicks : 1), v[1], v[2], v[3], v[4], v[5], v[6]);
}
static void cpc_log(uint64_t gameTicks) {
    unsigned long long v[7] = {};
    if (!g_cpcMode || !g_cpcStats || !g_serverTid) return;
    g_cpcStats(g_serverTid, v, 7);
    logf("cpcall_reuse%s (server thread): %llu lua_cpcall (%.0f per tick), %llu on a reused closure, %llu closures created, "
         "%llu own closure (all slots busy), %llu nested, deepest %llu, %llu Lua threads", g_cpcMode >= 2 ? " (count only)" : "",
         v[0], (double)v[0] / (double)(gameTicks ? gameTicks : 1), v[1], v[2], v[3], v[4], v[5], v[6]);
}
#include "churn_probe.h"  // churn_probe / remote_probe: AI re-think churn and server -> client encoding counters (observe only), docs/ai_churn.md
#include "net_probe.h"    // net_probe: host -> client frames, identical resends, client receive, zlib levels, capture (observe only), docs/net_stream.md
#include "region_probe.h" // region_probe: Boxed<Region3i> modifies to an equal region, per Lua site, and the A* destination changes inside them (observe only)

// ----------------------------------------------------------------------------------------------------------------
// Periodic snapshot writer
// ----------------------------------------------------------------------------------------------------------------
static void dump_map(const wchar_t* file, const std::unordered_map<std::string, Stat>& m, const char* header) {
    std::vector<std::pair<std::string, Stat>> v(m.begin(), m.end());
    std::sort(v.begin(), v.end(), [](auto& a, auto& b) { return a.second.ticks > b.second.ticks; });
    FILE* f = open_run_file(file, L"w");
    if (!f) return;
    fprintf(f, "%s\tcalls\ttotal_ms\tavg_us\tmax_ms\tmisses\n", header);
    for (auto& e : v)
        fprintf(f, "%s\t%llu\t%.2f\t%.2f\t%.3f\t%llu\n", e.first.c_str(), (unsigned long long)e.second.calls, ticks_to_ms(e.second.ticks),
                e.second.calls ? ticks_to_ms(e.second.ticks) * 1000.0 / e.second.calls : 0.0, ticks_to_ms(e.second.maxTicks),
                (unsigned long long)e.second.misses);
    fclose(f);
}

static void lua_alloc_summary(FILE* f);   // Lua allocator section (below)
static void es_summary(FILE* f);          // engine_survey.h (below)
static void wsr_summary(FILE* f);         // wsr_memo.h (below)
static void fp_summary(FILE* f);          // filter_probe.h (below)
static void fp_dump();                    // filter_probe.h: filter_probe.tsv
static void rp_summary(FILE* f);          // render_probe.h (frame_clock / client_phases; below)
static void gcph_summary(FILE* f);        // item 21: atomic() by phase (below)
static void gcst_summary(FILE* f, uint64_t gameTicks);    // GC step probe (lua_gc_stepprobe; below)
static void gcwk_summary(FILE* f);    // GC 2a weak-table cards (lua_gc_weakcards; below)
static void lgc_summary(FILE* f);         // lua_gc_mode.h: the generational collector option (below)
static void src_fp_log(FILE* sum);                         // lua_fastpaths counters (below, with the other lua51 exports)
static void fow_summary(FILE* f);         // fow_skip.h (fow_probe / fow_skip; below)
static void dp_summary(FILE* f);          // draw_probe.h (below)
static void pc_summary(FILE* f);          // pass_cull.h (below)
static void rm_summary(FILE* f);          // refill_memo.h (below)
static void rq_summary(FILE* f);          // res_query_memo.h (below)
static void flp_summary(FILE* f);         // flush_probe.h (below)
namespace cperf { static void ax_summary(FILE* f); static void st_summary(FILE* f); }   // client_perf.h anim_xf_probe (below)
static void smt_summary(FILE* f, uint64_t gameTicks);   // server_phases.h: sensor_mt rows (below)
static void write_snapshot() {
    std::unordered_map<std::string, Stat> a, s, sa, ss, sall, fs, fall, js, jf; std::unordered_map<DWORD, Stat> th; UpdateStat u;
    AcquireSRWLockShared(&g_statLock);
    a = g_byAlias; s = g_bySite; sa = g_bySiteAlias; th = g_byThread; u = g_updates;
    ss = g_stacksSlow; sall = g_stacksAll; fs = g_funcsSlow; fall = g_funcsAll;
    if (g_jlOn) { js = g_jlStacks; jf = g_jlFuncs; }
    ReleaseSRWLockShared(&g_statLock);
    if (g_jlOn) {                                          // job_lua_diag: the sampler inside job-phase pcalls
        dump_map(L"lua_stacks_jobs.tsv", js, "job | lua_stack(top 4 frames, job-phase pcalls)");
        dump_map(L"lua_funcs_jobs.tsv", jf, "job | lua_function(job-phase pcalls)");
    }
    dump_map(L"alias_stats.tsv", a, "mod:alias");
    dump_map(L"sites.tsv", s, "lua_site");
    dump_map(L"site_alias.tsv", sa, "lua_site\tmod:alias");
    dump_map(L"lua_stacks_slow.tsv", ss, "lua_stack(top 4 frames, in slow updates)");
    dump_map(L"lua_stacks_all.tsv", sall, "lua_stack(top 4 frames, all updates)");
    dump_map(L"lua_funcs_slow.tsv", fs, "lua_function(in slow updates)");
    dump_map(L"lua_funcs_all.tsv", fall, "lua_function(all updates)");
    fp_dump();                                             // filter_probe.h (only when filter_probe is on)
    FILE* f = open_run_file(L"summary.txt", L"w");
    if (f) {
        fprintf(f, "elapsed_s\t%.1f\n", ms_since_start() / 1000.0);
        fprintf(f, "resolve_calls\t%lld\nresolve_misses\t%lld\nresolve_total_ms\t%.1f\n", g_totalCalls, g_totalMisses, ticks_to_ms(g_totalTicks));
        fprintf(f, "distinct_aliases\t%zu\ndistinct_sites\t%zu\n", a.size(), s.size());
        fprintf(f, "sampler_states_hooked\t%ld\nsampler_states_skipped(foreign hook)\t%ld\nserver_tid\t%lu\n", g_hookedStates, g_skippedStates, g_serverTid);
        fprintf(f, "lua_updates\t%llu\nlua_update_total_ms\t%.1f\nlua_update_max_ms\t%.1f\n", (unsigned long long)u.updates, ticks_to_ms(u.ticks), ticks_to_ms(u.maxTicks));
        PhaseAgg ph; AcquireSRWLockShared(&g_statLock); ph = g_phase; ReleaseSRWLockShared(&g_statLock);
        uintptr_t sim = g_simPtr;
        if (sim) fprintf(f, "game_tick_interval_ms\t%d\ngame_speed\t%.2f\n", *(int*)(sim + 0x1318), *(float*)(sim + 0x15f8));
        fprintf(f, "loop_iterations\t%llu\ngame_ticks\t%llu\nstarved_ticks(jobs<%.1fms)\t%llu\nslow_iterations(>=%.0fms)\t%llu\nidle_between_iterations_ms\t%.1f\n",
                (unsigned long long)ph.iterations, (unsigned long long)ph.gameTicks, kStarvedJobMs, (unsigned long long)ph.starvedTicks,
                kSlowUpdateMs, (unsigned long long)ph.slowIters, ticks_to_ms(ph.gapTicks));
        uint64_t sh[7], ph9[9], sc; int64_t sat, srq;
        AcquireSRWLockShared(&g_statLock);
        memcpy(sh, g_sleepHist, sizeof(sh)); memcpy(ph9, g_periodHist, sizeof(ph9)); sc = g_sleepCalls; sat = g_sleepActualTicks; srq = g_sleepRequestedMs;
        ReleaseSRWLockShared(&g_statLock);
        fprintf(f, "server_sleep_calls\t%llu\nserver_sleep_requested_ms\t%lld\nserver_sleep_actual_ms\t%.1f\n", (unsigned long long)sc, srq, ticks_to_ms(sat));
        fprintf(f, "sleep(1)_actual_histogram");
        for (int i = 0; i < 7; i++) fprintf(f, "\t<%g:%llu", kSleepBucketsMs[i] > 1e8 ? 9999.0 : kSleepBucketsMs[i], (unsigned long long)sh[i]);
        fprintf(f, "\nframe_period_histogram(ticked frames)");
        for (int i = 0; i < 9; i++) fprintf(f, "\t<%g:%llu", kPeriodBucketsMs[i] > 1e8 ? 9999.0 : kPeriodBucketsMs[i], (unsigned long long)ph9[i]);
        fprintf(f, "\n");
        {   // item 17: GC atomic() share of the slow ticked frame periods (source-built lua dll; 0 / blank otherwise)
            uint64_t sp, spg, gn; int64_t spt, spgt, spgp, gt;
            AcquireSRWLockShared(&g_statLock);
            sp = g_slowPeriods; spg = g_slowPeriodsGc; spt = g_slowPeriodsTicks; spgt = g_slowPeriodsGcTicks; spgp = g_slowPeriodsGcPartTicks;
            gt = g_iterGcTicks; gn = g_iterGcCount;
            ReleaseSRWLockShared(&g_statLock);
            fprintf(f, "gc_atomic_ticked_iterations\t%llu\ngc_atomic_ticked_ms\t%.1f\n", (unsigned long long)gn, ticks_to_ms(gt));
            fprintf(f, "frames>=66ms\t%llu\nframes>=66ms_total_ms\t%.1f\nframes>=66ms_with_gc_atomic\t%llu\nframes>=66ms_with_gc_atomic_total_ms\t%.1f\n"
                       "frames>=66ms_gc_atomic_ms\t%.1f\n", (unsigned long long)sp, ticks_to_ms(spt), (unsigned long long)spg, ticks_to_ms(spgt), ticks_to_ms(spgp));
            gcph_summary(f);                               // item 21: atomic() by phase + the sepsweep counters (0 otherwise)
            if (g_feat.gcStepProbe) gcst_summary(f, ph.gameTicks);   // GC step probe rows (whole run)
            if (g_feat.gcWeakCards) gcwk_summary(f);   // GC 2a rows (whole run)
            if (g_feat.gapProbe && g_feat.phases) gapp::summary(f);   // gap_probe rows (whole run, per ticked frame)
            lgc_summary(f);                                // lua_gc_mode.h: the "Lua garbage collector" choice + pauses by kind
        }
        if (g_feat.luaFastPaths) src_fp_log(f);            // lua_fastpaths: the path counters per state
        fprintf(f, "phase\ttotal_ms\tcalls\tmax_ms\n");
        for (int i = 0; i < PH_COUNT; i++)
            fprintf(f, "%s\t%.1f\t%llu\t%.1f\n", kPhaseNames[i], ticks_to_ms(ph.ticks[i]), (unsigned long long)ph.calls[i], ticks_to_ms(ph.maxTicks[i]));
        // job types
        JobAgg jb[JB_COUNT]; std::unordered_map<uintptr_t, uint64_t> census;
        AcquireSRWLockShared(&g_statLock); memcpy(jb, g_jobs, sizeof(jb)); census = g_taskletCensus; ReleaseSRWLockShared(&g_statLock);
        fprintf(f, "job_type\tphase_calls\tphase_excl_ms\tphase_incl_ms\tother_calls\tother_excl_ms\tmax_incl_ms\n");
        for (int j = 0; j < JB_COUNT; j++)
            fprintf(f, "%s\t%llu\t%.1f\t%.1f\t%llu\t%.1f\t%.2f\n", kJobSites[j].name, (unsigned long long)jb[j].calls[0], ticks_to_ms(jb[j].excl[0]),
                    ticks_to_ms(jb[j].incl[0]), (unsigned long long)jb[j].calls[1], ticks_to_ms(jb[j].excl[1]), ticks_to_ms(jb[j].maxIncl));
        if (g_feat.astarProbe) {
            ProbeStats pr; std::unordered_map<std::string, uint64_t> stacks;
            AcquireSRWLockShared(&g_statLock); pr = g_probe; stacks = g_probeStacks; ReleaseSRWLockShared(&g_statLock);
            const char* kind[2] = { "direct", "nested" };
            for (int k = 0; k < 2; k++)
                fprintf(f, "probe_%s_slices\t%llu\tms\t%.1f\tmid_lua_slices\t%llu\tmid_lua_ms\t%.1f\thandler_only_slices\t%llu\thandler_only_ms\t%.1f\n", kind[k],
                        (unsigned long long)pr.work[k], ticks_to_ms(pr.ticks[k]), (unsigned long long)pr.workMid[k], ticks_to_ms(pr.ticksMid[k]),
                        (unsigned long long)pr.workHandlerOnly[k], ticks_to_ms(pr.ticksHandlerOnly[k]));
            fprintf(f, "probe_lua_api_calls_mid\t%llu\nprobe_lua_api_calls_in_handlers\t%llu\nprobe_lua_api_calls_inside_nav\t%llu\n",
                    (unsigned long long)pr.luaMid, (unsigned long long)pr.luaHandler, (unsigned long long)pr.luaInNav);
            std::vector<std::pair<std::string, uint64_t>> sv(stacks.begin(), stacks.end());
            std::sort(sv.begin(), sv.end(), [](auto& x, auto& y) { return x.second > y.second; });
            FILE* ps = open_run_file(L"probe_stacks.tsv", L"w");
            if (ps) { fprintf(ps, "count\tengine_rva_frames(innermost<outer)\n"); for (auto& e : sv) fprintf(ps, "%llu\t%s\n", (unsigned long long)e.second, e.first.c_str()); fclose(ps); }
        }
        fprintf(f, "door_frc\t%d\nfrc_created\t%ld\ndoor_frc_patched\t%ld\ndoor_frc_skipped\t%ld\n", g_feat.doorFrc ? 1 : 0,
                g_frcSeen, g_frcDoorPatched, g_frcDoorSkipped);
        if (g_roCensus) ro_summary(f);
        es_summary(f);                                     // engine_survey.h rows (only what is switched on)
        wsr_summary(f);                                    // wsr_memo.h rows
        fp_summary(f);                                     // filter_probe.h rows
        rp_summary(f);                                     // render_probe.h rows (frame_clock / client_phases)
        fow_summary(f);                                    // fow_skip.h rows (fow_probe / fow_skip)
        dp_summary(f);                                     // draw_probe.h rows (draw_probe)
        pc_summary(f);                                     // pass_cull.h rows (pass_cull)
        rm_summary(f);                                     // refill_memo.h rows (refill_memo)
        rq_summary(f);                                     // res_query_memo.h rows (res_query_memo)
        flp_summary(f);                                    // flush_probe.h rows (flush_probe)
        if (g_feat.clientGcIdlePause || g_feat.clientGcDebtCapKb) cgc_summary(f);     // client_gc_idle_pause / client_gc_debt_cap_kb rows
        if (g_feat.animXfProbe || g_feat.animXfDirect) cperf::ax_summary(f);   // anim_xf_probe / anim_xf_direct rows (client_perf.h)
        cperf::st_summary(f);                              // anim_still_skip rows (client_perf.h)
        fprintf(f, "json_fix\t%d\njson_repins\t%lld\njson_static_releases_skipped\t%lld\n", g_jsonReleaseOrig ? 1 : 0,
                (long long)g_jsonRepins, (long long)g_jsonReleasesSkipped);
        fprintf(f, "trace_registry\t%d\ntrace_server_store\t%d\ntrace_expired_pruned_total\t%lld\ntrace_blocks_freed_total\t%lld\n", g_feat.traceRegistry,
                g_trServerStore, (long long)g_trPrunedTotal, (long long)g_trFreedTotal);
        tcp_summary(f);                                    // trace_client_prune.h rows (client stores 2/3)
        lua_alloc_summary(f);
        fprintf(f, "frc_prune\t%d\nfrc_live\t%zu\nfrc_cycles\t%llu\nfrc_pruned_total\t%llu\nfrc_created\t%lld\nfrc_destroyed\t%lld\n", g_feat.frcPrune,
                g_frcList ? g_frcList->size() : (size_t)0, (unsigned long long)g_frc.cycles, (unsigned long long)g_frc.totPruned, (long long)g_frcCreated, (long long)g_frcDestroyed);
        fprintf(f, "calloc_big_kb\t%d\ncalloc_big_bypass_allocs\t%lld\ncalloc_big_bypass_frees\t%lld\ncalloc_big_drained_mb\t%.1f\ncalloc_big_drained_blocks\t%lld\n",
                g_cAllocBigOrig ? g_feat.callocBigKb : 0, (long long)g_bigBypassAllocs, (long long)g_bigBypassFrees, g_bigDrainedBytes / 1048576.0, (long long)g_bigDrainedBlocks);
        fprintf(f, "qb_unique\t%d\nqb_renamed\t%ld\nheap_optimize_calls\t%d\nheap_optimize_ms_total\t%.1f\n", g_instGeoOrig ? 1 : 0, g_qbCount, g_heapOptCalls, g_heapOptMs);
        fprintf(f, "clone_free\t%d\nclone_frees\t%ld\nclone_skipped\t%ld\nclone_skip_vtable\t%ld\nclone_skip_registered\t%ld\n", g_instNodeDtorOrig ? 1 : 0,
                g_cloneFrees, g_cloneSkipped, g_cloneSkipVtbl, g_cloneSkipReg);
        ea_summary(f);
        fprintf(f, "batch_vbo_fix\t%d\nbatch_vbo_freed\t%lld\n", g_batchEraseOrig && g_batchClearOrig ? 1 : 0, (long long)g_batchVboFreed);
        fprintf(f, "event_copy_fix\t%d\nevent_copies\t%lld\nevent_copy_buckets_saved\t%lld\n", g_listenerCopyOrig ? 1 : 0, (long long)g_evCopies, (long long)g_evCopyBucketsSaved);
        aif::summary(f);
        if (lbd::g_mode) {                                 // installed (a failed install writes nothing)
            lbd::summary(f);
            FILE* lc = open_run_file(L"lbd_chains.tsv", L"w");
            if (lc) { lbd::write_chains(lc); fclose(lc); }
            static bool lbdTlHeader = true;
            if (FILE* lt = open_run_file(L"lbd_timeline.tsv", L"a")) { lbd::write_timeline(lt, ms_since_start() / 1000.0, lbdTlHeader); lbdTlHeader = false; fclose(lt); }
        }
        if (rmc::g_mode) {                                 // installed (a failed install writes nothing)
            rmc::summary(f);
            static bool rmcTlHeader = true;
            if (FILE* rt = open_run_file(L"rmc_timeline.tsv", L"a")) { rmc::write_timeline(rt, ms_since_start() / 1000.0, rmcTlHeader); rmcTlHeader = false; fclose(rt); }
        }
        lnat::summary(f, ph.gameTicks);   // lua_native.h (ln_timers: per tick from the first snapshot with game ticks)
        lbc::summary(f, ph.gameTicks, ms_since_start() / 1000.0);   // lb_census.h (writes nothing when off)
        eqf::summary(f, ph.gameTicks);                     // eq_fast.h (writes nothing when off)
        lenc::summary(f, ph.gameTicks);                    // lua_encode.h (writes nothing when off)
        ltg_summary(f);                                    // lt_guard.h (writes nothing when off)
        aup_summary(f);                                    // audio_probe.h (writes nothing when off)
        als_summary(f);                                    // al_sources.h (writes nothing when off)
        nb_summary(f);                                     // name_bubble.h (writes nothing when off)
        cpc_summary(f, ph.gameTicks);                      // cpcall_reuse (writes nothing when off)
        smt_summary(f, ph.gameTicks);                      // sensor_mt (writes nothing when off)
        plat_summary(f);                                   // platform.h: platform (windows / wine) + the Wine / Proton / wine_safe rows
        fprintf(f, "topo_wake_fix\t%d\ntopo_wake_calls\t%lld\ntopo_wake_ms_total\t%.1f\ntopo_wake_ms_max\t%.2f\ntopo_wake_woken\t%lld\ntopo_wake_skipped\t%lld\n",
                g_feat.topoWakeFix && g_topoWakeOrig ? 1 : 0, (long long)g_topoWakeCalls, ticks_to_ms(g_topoWakeTicks), ticks_to_ms(g_topoWakeMaxTicks),
                (long long)g_topoWakeWoken, (long long)g_topoWakeSkipped);
        fprintf(f, "ui_event_coalesce\t%d\nui_ev_passed\t%lld\nui_ev_coalesced\t%lld\nui_ev_flushed\t%lld\nui_ev_dead_drops\t%lld\n", g_qceOrig ? 1 : 0,
                (long long)g_evPassed, (long long)g_evCoalesced, (long long)g_evFlushed, (long long)g_evDeadDrops);
        fprintf(f, "dobj_cache_drop\t%d\ndobj_save_mode0\t%lld\ndobj_save_mode1\t%lld\ndobj_save_mode2\t%lld\ndobj_save_mode_other\t%lld\ndobj_cache_hits\t%lld\ndobj_dropped\t%lld\n",
                g_dobjSaveOrig ? g_feat.dobjCacheDrop : 0, (long long)g_dobjMode[0], (long long)g_dobjMode[1], (long long)g_dobjMode[2], (long long)g_dobjMode[3],
                (long long)g_dobjHits, (long long)g_dobjDropped);
        fprintf(f, "dobj_drop_last\t%d\ndobj_kept_for_next_client\t%lld\nclient_sends\t%lld\nclient_sends_not_last\t%lld\n",
                g_sendClientOrig ? 1 : 0, (long long)g_dobjKept, (long long)g_sendCalls, (long long)g_sendNotLast);
        fprintf(f, "tr_fix\t%d\ntr_removes\t%lld\ntr_misses\t%lld\ntr_queued_or_would\t%lld\ntr_rejected\t%lld\ntr_kept\t%lld\ntr_already_settled\t%lld\n",
                g_removeTraceOrig ? g_feat.trFix : 0, (long long)g_trfRemoves, (long long)g_trfMiss, (long long)g_trfQueued, (long long)g_trfRejected,
                (long long)g_trfKept, (long long)g_trfSettled);
        if (g_parOn) {
            const ParStats& ps = g_par;   // written mostly on the server thread; a torn read here is harmless
            fprintf(f, "parallel_astar_workers\t%d\nbatches\t%llu\nbatched_items\t%llu\nmax_batch\t%llu\navg_batch\t%.1f\n", g_workerCount,
                    (unsigned long long)ps.batches, (unsigned long long)ps.items, (unsigned long long)ps.maxBatch, ps.batches ? (double)ps.items / ps.batches : 0.0);
            fprintf(f, "skipped_inactive\t%llu\ncarries\t%llu\nref_fail\t%llu\nfailed_exceptions\t%llu\nserial_fallback\t%llu\n",
                    (unsigned long long)ps.skipped, (unsigned long long)ps.carries, (unsigned long long)ps.refFail, (unsigned long long)ps.failed, (unsigned long long)ps.serial);
            for (int m = 0; m < MIG_COUNT; m++) fprintf(f, "parked_%s\t%llu\n", kMigNames[m], (unsigned long long)ps.parked[m]);
            fprintf(f, "flush_ms\t%.1f\nparallel_phase_ms\t%.1f\nserial_tail_ms\t%.1f\n", ticks_to_ms(ps.flushTicks), ticks_to_ms(ps.parTicks), ticks_to_ms(ps.tailTicks));
            fprintf(f, "rounds\t%llu\nexecutors\t%d\nmain_helps\t%d\nstop_on_any_park(fallback)\t%d\n", (unsigned long long)ps.rounds,
                    g_executors, g_mainHelps ? 1 : 0, g_stopOnAnyPark ? 1 : 0);
            fprintf(f, "parked_holding_nav_lock\t%llu\nnav_spins\t%lld\nnav_leftover_ERRORS\t%llu\nearly_completions_T1\t%lld\nearly_completions_T2\t%lld\n",
                    (unsigned long long)ps.parkWithLock, (long long)ps.navSpins, (unsigned long long)ps.navLeftover,
                    (long long)ps.earlyT1, (long long)ps.earlyT2);
            for (int k = 0; k < MK_COUNT; k++)
                fprintf(f, "mut_%s\tcalls %lld\tearly %lld\n", kMutNames[k], (long long)ps.mutCalls[k], (long long)ps.earlyKind[k]);
            fprintf(f, "alloc_locked\t%lld\nalloc_contended\t%lld\nparallel_disabled_after_exception\t%ld\n",
                    (long long)ps.allocLocked, (long long)ps.allocContended, g_parFailed);
            fprintf(f, "tile_tls_hits\t%lld\ntile_locked\t%lld\n", (long long)ps.tileTlsHits, (long long)ps.tileLocked);
            for (int k = 0; k < TR_COUNT; k++) fprintf(f, "tripwire_%s\t%lld\n", kTripNames[k], (long long)g_tripHits[k]);
            fprintf(f, "tile_table_hits\t%lld\ntile_verified_hits\t%lld\ntile_first_touch\t%lld\n", (long long)ps.tileTabHits,
                    (long long)ps.tileVerifiedHits, (long long)ps.tileFirstTouch);
            fprintf(f, "spin_us\t%d\nworker_busy_ms\t%.1f\nfibers_created\t%lld\nfibers_reused\t%lld\nfibers_dropped\t%lld\n", g_feat.astarSpinUs,
                    ticks_to_ms(ps.workerBusyTicks), (long long)ps.fibersCreated, (long long)ps.fibersReused, (long long)ps.fibersDropped);
        }
        fprintf(f, "tasklet_census(vtable_rva\tclass\tbase_work_calls)\n");
        std::vector<std::pair<uintptr_t, uint64_t>> cv(census.begin(), census.end());
        std::sort(cv.begin(), cv.end(), [](auto& x, auto& y) { return x.second > y.second; });
        for (auto& e : cv) {
            char nm[200] = "?";
            rtti_name_seh(e.first, g_engBase, nm, sizeof(nm));
            fprintf(f, "  0x%llX\t%s\t%llu\n", (unsigned long long)(e.first - g_engBase), nm, (unsigned long long)e.second);
        }
        fprintf(f, "updates_ge_50ms\t%llu\nupdates_ge_100ms\t%llu\nupdates_ge_250ms\t%llu\nupdates_ge_1000ms\t%llu\n",
                (unsigned long long)u.over50, (unsigned long long)u.over100, (unsigned long long)u.over250, (unsigned long long)u.over1000);
        for (auto& e : th) fprintf(f, "thread_%lu\tcalls=%llu\tms=%.1f\tmisses=%llu\n", e.first, (unsigned long long)e.second.calls, ticks_to_ms(e.second.ticks), (unsigned long long)e.second.misses);
        fclose(f);
    }
}

// ----------------------------------------------------------------------------------------------------------------
// Memory breakdown (snapshot thread, every 10 s): where does the game process's memory go?
//   process counters, VirtualQuery (private/mapped/image, private by reservation size), Win32 heaps,
//   Lua heaps (server/client, sampled on their own threads), engine CachingAllocator instances.
// ----------------------------------------------------------------------------------------------------------------
// ---- native heap sampling profiler (engine IAT: HeapAlloc / HeapReAlloc / HeapFree; the engine's static CRT
//      malloc/new/free all land there). Poisson sampling by bytes (mean g_nhInterval); a sampled block keeps its
//      allocation stack until it is freed -> live bytes per allocating stack; growth between snapshots = leak suspects.
//      Frees check a lock-free bloom filter first, so unsampled frees cost one hash + one read.
typedef LPVOID (WINAPI* HeapAlloc_t)(HANDLE, DWORD, SIZE_T);
typedef LPVOID (WINAPI* HeapReAlloc_t)(HANDLE, DWORD, LPVOID, SIZE_T);
typedef BOOL (WINAPI* HeapFree_t)(HANDLE, DWORD, LPVOID);
static HeapAlloc_t p_HeapAlloc_orig; static HeapReAlloc_t p_HeapReAlloc_orig; static HeapFree_t p_HeapFree_orig;
static uint64_t g_nhInterval;
static const int kNhFrames = 24;
struct NhStack { uint32_t n = 0; void* f[kNhFrames]; int64_t liveBytes = 0, liveCount = 0, allocBytes = 0, allocCount = 0; };
struct NhBlock { uint64_t stackHash; int64_t weight; };
static SRWLOCK g_nhLock = SRWLOCK_INIT;
static std::unordered_map<uint64_t, NhStack>* g_nhStacks;
static std::unordered_map<uintptr_t, NhBlock>* g_nhBlocks;
static const uint64_t kNhBloomBits = 1ull << 26;                  // 8 MB
static uint64_t* volatile g_nhBloom; static uint64_t* g_nhBloomSpare;
static volatile LONG64 g_nhSampled, g_nhFreedSampled, g_nhBloomFp, g_nhLiveBytes;
static thread_local int64_t t_nhCountdown;
static thread_local uint64_t t_nhRng;
static thread_local int t_nhIn;
static inline uint64_t nh_hash_ptr(uintptr_t p) { uint64_t x = p >> 4; x ^= x >> 33; x *= 0xff51afd7ed558ccdull; x ^= x >> 33; return x & (kNhBloomBits - 1); }
static int64_t nh_next_interval() {                                // exponential, mean g_nhInterval
    if (!t_nhRng) t_nhRng = ((uint64_t)GetCurrentThreadId() * 0x9E3779B97F4A7C15ull) ^ __rdtsc() ^ 1;
    t_nhRng ^= t_nhRng << 13; t_nhRng ^= t_nhRng >> 7; t_nhRng ^= t_nhRng << 17;
    double u = ((t_nhRng >> 11) + 1) * (1.0 / 9007199254740993.0);
    return (int64_t)(-log(u) * (double)g_nhInterval) + 1;
}
static void nh_record(void* p, SIZE_T s) {
    // size-filtered mode (native_heap_min/max): only blocks of the size range under study are recorded; sampling stays
    // byte-weighted over all allocations, so stacks inside the range are ranked fairly against each other
    if (g_feat.nativeHeapMax && (s < (SIZE_T)g_feat.nativeHeapMin || s > (SIZE_T)g_feat.nativeHeapMax)) return;
    t_nhIn = 1;
    void* fr[kNhFrames];
    USHORT n = RtlCaptureStackBackTrace(1, kNhFrames, fr, nullptr);
    uint64_t h = 1469598103934665603ull;
    for (USHORT i = 0; i < n; i++) { h ^= (uint64_t)fr[i]; h *= 1099511628211ull; }
    double I = (double)g_nhInterval;
    int64_t w = (double)s > 20.0 * I ? (int64_t)s : (int64_t)((double)s / (1.0 - exp(-(double)s / I)));   // unbiased bytes represented
    uintptr_t key = (uintptr_t)p; uint64_t bh = nh_hash_ptr(key);
    AcquireSRWLockExclusive(&g_nhLock);
    NhStack& st = (*g_nhStacks)[h];
    if (st.n == 0) { st.n = n; memcpy(st.f, fr, n * sizeof(void*)); }
    st.liveBytes += w; st.liveCount++; st.allocBytes += w; st.allocCount++;
    auto it = g_nhBlocks->find(key);
    if (it != g_nhBlocks->end()) {                                 // stale (freed through a path we don't see)
        NhStack& os = (*g_nhStacks)[it->second.stackHash]; os.liveBytes -= it->second.weight; os.liveCount--;
        g_nhLiveBytes -= it->second.weight;
        it->second = NhBlock{ h, w };
    } else g_nhBlocks->emplace(key, NhBlock{ h, w });
    g_nhLiveBytes += w;
    InterlockedOr64((volatile LONG64*)&g_nhBloom[bh >> 6], (LONG64)(1ull << (bh & 63)));
    ReleaseSRWLockExclusive(&g_nhLock);
    InterlockedIncrement64(&g_nhSampled);
    t_nhIn = 0;
}
static inline void nh_forget(void* p) {
    uintptr_t key = (uintptr_t)p; uint64_t bh = nh_hash_ptr(key);
    const uint64_t* bloom = g_nhBloom;
    if (!(bloom[bh >> 6] & (1ull << (bh & 63)))) return;
    t_nhIn = 1;
    AcquireSRWLockExclusive(&g_nhLock);
    auto it = g_nhBlocks->find(key);
    if (it != g_nhBlocks->end()) {
        NhStack& st = (*g_nhStacks)[it->second.stackHash]; st.liveBytes -= it->second.weight; st.liveCount--;
        g_nhLiveBytes -= it->second.weight;
        g_nhBlocks->erase(it);
        ReleaseSRWLockExclusive(&g_nhLock);
        InterlockedIncrement64(&g_nhFreedSampled);
    } else { ReleaseSRWLockExclusive(&g_nhLock); InterlockedIncrement64(&g_nhBloomFp); }
    t_nhIn = 0;
}
static LPVOID WINAPI hk_HeapAlloc(HANDLE hp, DWORD fl, SIZE_T s) {
    LPVOID p = p_HeapAlloc_orig(hp, fl, s);
    if (p && !t_nhIn && (t_nhCountdown -= (int64_t)s) <= 0) { t_nhCountdown = nh_next_interval(); nh_record(p, s); }
    return p;
}
static LPVOID WINAPI hk_HeapReAlloc(HANDLE hp, DWORD fl, LPVOID old, SIZE_T s) {
    if (old && !t_nhIn) nh_forget(old);                            // before: the block may move and its address be reused
    LPVOID p = p_HeapReAlloc_orig(hp, fl, old, s);
    if (p && !t_nhIn && (t_nhCountdown -= (int64_t)s) <= 0) { t_nhCountdown = nh_next_interval(); nh_record(p, s); }
    return p;
}
static BOOL WINAPI hk_HeapFree(HANDLE hp, DWORD fl, LPVOID p) {
    if (p && !t_nhIn) nh_forget(p);
    return p_HeapFree_orig(hp, fl, p);
}
static void nh_rebuild_bloom() {                                   // drop bits of freed blocks (keeps false positives low)
    uint64_t* nb = g_nhBloomSpare;
    memset(nb, 0, kNhBloomBits / 8);
    AcquireSRWLockExclusive(&g_nhLock);
    for (auto& e : *g_nhBlocks) { uint64_t bh = nh_hash_ptr(e.first); nb[bh >> 6] |= 1ull << (bh & 63); }
    g_nhBloomSpare = g_nhBloom; g_nhBloom = nb;
    ReleaseSRWLockExclusive(&g_nhLock);
}
static void nh_frame_name(void* a, char* out, size_t outLen) {     // "module+0xRVA"
    HMODULE m = nullptr; wchar_t path[MAX_PATH] = L"?";
    if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)a, &m) && m) {
        GetModuleFileNameW(m, path, MAX_PATH);
        const wchar_t* b = wcsrchr(path, L'\\'); b = b ? b + 1 : path;
        _snprintf_s(out, outLen, _TRUNCATE, "%ls+0x%llX", b, (unsigned long long)((uintptr_t)a - (uintptr_t)m));
    } else _snprintf_s(out, outLen, _TRUNCATE, "0x%p", a);
}
static FILE* g_nhSnap; static FILE* g_nhStackFile; static std::unordered_set<uint64_t>* g_nhWritten;
static void nh_snapshot() {                                        // every 60 s from the snapshot thread
    nh_rebuild_bloom();
    struct Row { uint64_t h; int64_t live, cnt, alloc, acnt; };
    std::vector<Row> rows; std::vector<std::pair<uint64_t, NhStack>> fresh;
    AcquireSRWLockShared(&g_nhLock);
    rows.reserve(g_nhStacks->size());
    for (auto& e : *g_nhStacks) {
        // stacks holding >= 0.5 MB (estimated), plus high-churn stacks (>= 1 GB allocated so far): fragmentation suspects
        if (e.second.liveBytes < (int64_t)(512 * 1024) && e.second.allocBytes < (g_feat.nativeHeapMax ? ((int64_t)1 << 26) : ((int64_t)1 << 30))) continue;
        rows.push_back({ e.first, e.second.liveBytes, e.second.liveCount, e.second.allocBytes, e.second.allocCount });
        if (!g_nhWritten->count(e.first)) fresh.emplace_back(e.first, e.second);
    }
    size_t nStacks = g_nhStacks->size(), nBlocks = g_nhBlocks->size();
    ReleaseSRWLockShared(&g_nhLock);
    double t = ms_since_start() / 1000.0; const double MB = 1.0 / (1024.0 * 1024.0);
    if (g_nhSnap) {
        for (auto& r : rows) fprintf(g_nhSnap, "%.1f\t%016llX\t%.2f\t%lld\t%.1f\t%lld\n", t, (unsigned long long)r.h, r.live * MB, (long long)r.cnt, r.alloc * MB, (long long)r.acnt);
        fprintf(g_nhSnap, "%.1f\tTOTAL\t%.2f\t%zu\t%.1f\t%lld\n", t, g_nhLiveBytes * MB, nBlocks, (double)g_nhSampled * g_nhInterval * MB, (long long)nStacks);
        fflush(g_nhSnap);
    }
    if (g_nhStackFile) {
        char nm[300];
        for (auto& e : fresh) {
            g_nhWritten->insert(e.first);
            fprintf(g_nhStackFile, "%016llX", (unsigned long long)e.first);
            bool skipping = true;
            for (uint32_t i = 0; i < e.second.n; i++) {
                nh_frame_name(e.second.f[i], nm, sizeof(nm));
                if (skipping && !_strnicmp(nm, "stonehearth_expanded.dll", sizeof("stonehearth_expanded.dll") - 1)) continue;   // our own detour frames
                skipping = false;
                fprintf(g_nhStackFile, "\t%s", nm);
            }
            fputc('\n', g_nhStackFile);
        }
        fflush(g_nhStackFile);
    }
}
// ---- full attribution (native_heap > 0): every module's heap calls, direct VirtualAlloc commits (exact, with stacks),
//      fibers (Coco coroutine stacks), threads. Private bytes = heap committed + VirtualAlloc commits + stacks + rest.
static int patch_iat_all(HMODULE mod, const char* func, void* detour, void** origOut) {   // every matching import entry
    static const char* kDlls[] = { "kernel32", "kernelbase", "api-ms-win-core-", "ntdll" };
    auto base = (uint8_t*)mod; int n = 0;
    auto nt = (IMAGE_NT_HEADERS64*)(base + ((IMAGE_DOS_HEADER*)base)->e_lfanew);
    auto& dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    if (!dir.VirtualAddress) return 0;
    for (auto imp = (IMAGE_IMPORT_DESCRIPTOR*)(base + dir.VirtualAddress); imp->Name; imp++) {
        const char* dn = (const char*)(base + imp->Name); bool want = false;
        for (const char* k : kDlls) if (!_strnicmp(dn, k, strlen(k))) want = true;
        if (!want || !imp->OriginalFirstThunk) continue;
        auto names = (IMAGE_THUNK_DATA64*)(base + imp->OriginalFirstThunk);
        auto iat = (IMAGE_THUNK_DATA64*)(base + imp->FirstThunk);
        for (; names->u1.AddressOfData; names++, iat++) {
            if (IMAGE_SNAP_BY_ORDINAL64(names->u1.Ordinal)) continue;
            auto ibn = (IMAGE_IMPORT_BY_NAME*)(base + names->u1.AddressOfData);
            if (strcmp((char*)ibn->Name, func) != 0 || (void*)iat->u1.Function == detour) continue;
            DWORD old; if (!VirtualProtect(&iat->u1.Function, 8, PAGE_READWRITE, &old)) continue;
            if (origOut && !*origOut) *origOut = (void*)iat->u1.Function;
            InterlockedExchangePointer((PVOID*)&iat->u1.Function, detour);
            VirtualProtect(&iat->u1.Function, 8, old, &old);
            n++;
        }
    }
    return n;
}
typedef LPVOID (WINAPI* VirtualAlloc_t)(LPVOID, SIZE_T, DWORD, DWORD);
typedef BOOL (WINAPI* VirtualFree_t)(LPVOID, SIZE_T, DWORD);
typedef LPVOID (WINAPI* CreateFiberEx_t)(SIZE_T, SIZE_T, DWORD, LPFIBER_START_ROUTINE, LPVOID);
typedef LPVOID (WINAPI* CreateFiber_t)(SIZE_T, LPFIBER_START_ROUTINE, LPVOID);
typedef void (WINAPI* DeleteFiber_t)(LPVOID);
static VirtualAlloc_t p_VirtualAlloc_orig; static VirtualFree_t p_VirtualFree_orig;
static CreateFiberEx_t p_CreateFiberEx_orig; static CreateFiber_t p_CreateFiber_orig; static DeleteFiber_t p_DeleteFiber_orig;
static volatile LONG64 g_fibersLive, g_fibersCreated;
struct VmRec { uintptr_t end; uint64_t stack; };
static SRWLOCK g_vmLock = SRWLOCK_INIT;
static std::map<uintptr_t, VmRec>* g_vmRecs;               // committed ranges by start (page aligned)
static std::unordered_map<uint64_t, NhStack>* g_vmStacks;   // liveBytes = committed bytes from that stack (exact)
static volatile LONG64 g_vmCommitted;
static FILE* g_vmSnap;
static void vm_erase_locked(uintptr_t a, uintptr_t b) {      // drop [a,b) from the records, keep partial remainders
    std::vector<std::pair<uintptr_t, VmRec>> hit;
    auto it = g_vmRecs->upper_bound(a); if (it != g_vmRecs->begin()) --it;
    for (; it != g_vmRecs->end() && it->first < b; ++it) if (it->second.end > a) hit.push_back(*it);
    for (auto& h : hit) {
        g_vmRecs->erase(h.first);
        uintptr_t os = h.first < a ? a : h.first, oe = h.second.end > b ? b : h.second.end;
        (*g_vmStacks)[h.second.stack].liveBytes -= (int64_t)(oe - os); g_vmCommitted -= (int64_t)(oe - os);
        if (h.first < a) g_vmRecs->emplace(h.first, VmRec{ a, h.second.stack });
        if (h.second.end > b) g_vmRecs->emplace(b, VmRec{ h.second.end, h.second.stack });
    }
}
static void vm_record(void* p, SIZE_T s) {
    t_nhIn = 1;
    uintptr_t a = (uintptr_t)p & ~(uintptr_t)0xFFF, b = ((uintptr_t)p + s + 0xFFF) & ~(uintptr_t)0xFFF;
    void* fr[kNhFrames]; USHORT n = RtlCaptureStackBackTrace(1, kNhFrames, fr, nullptr);
    uint64_t h = 1469598103934665603ull; for (USHORT i = 0; i < n; i++) { h ^= (uint64_t)fr[i]; h *= 1099511628211ull; }
    AcquireSRWLockExclusive(&g_vmLock);
    vm_erase_locked(a, b);
    NhStack& st = (*g_vmStacks)[h];
    if (st.n == 0) { st.n = n; memcpy(st.f, fr, n * sizeof(void*)); }
    st.liveBytes += (int64_t)(b - a); st.liveCount++; st.allocBytes += (int64_t)(b - a); st.allocCount++;
    g_vmRecs->emplace(a, VmRec{ b, h }); g_vmCommitted += (int64_t)(b - a);
    ReleaseSRWLockExclusive(&g_vmLock);
    t_nhIn = 0;
}
static LPVOID WINAPI hk_VirtualAlloc(LPVOID a, SIZE_T s, DWORD type, DWORD prot) {
    LPVOID p = p_VirtualAlloc_orig(a, s, type, prot);
    if (p && (type & MEM_COMMIT) && !t_nhIn) vm_record(p, s);
    return p;
}
static BOOL WINAPI hk_VirtualFree(LPVOID a, SIZE_T s, DWORD type) {
    uintptr_t lo = (uintptr_t)a, hi = lo;
    if (type & MEM_RELEASE) {                                // whole reservation: measure it before it is gone
        MEMORY_BASIC_INFORMATION m; uint8_t* q = (uint8_t*)a;
        while (VirtualQuery(q, &m, sizeof(m)) == sizeof(m) && m.AllocationBase == a && m.State != MEM_FREE) { q = (uint8_t*)m.BaseAddress + m.RegionSize; }
        hi = (uintptr_t)q;
    } else if (type & MEM_DECOMMIT) {
        if (s) hi = (lo + s + 0xFFF) & ~(uintptr_t)0xFFF, lo &= ~(uintptr_t)0xFFF;
        else { MEMORY_BASIC_INFORMATION m; uint8_t* q = (uint8_t*)a;
               while (VirtualQuery(q, &m, sizeof(m)) == sizeof(m) && m.AllocationBase == a && m.State != MEM_FREE) { q = (uint8_t*)m.BaseAddress + m.RegionSize; }
               hi = (uintptr_t)q; }
    }
    BOOL ok = p_VirtualFree_orig(a, s, type);
    if (ok && hi > lo && g_vmRecs) { AcquireSRWLockExclusive(&g_vmLock); vm_erase_locked(lo, hi); ReleaseSRWLockExclusive(&g_vmLock); }
    return ok;
}
static LPVOID WINAPI hk_CreateFiberEx(SIZE_T c, SIZE_T r, DWORD f, LPFIBER_START_ROUTINE fn, LPVOID prm) {
    LPVOID x = p_CreateFiberEx_orig(c, r, f, fn, prm); if (x) { InterlockedIncrement64(&g_fibersLive); InterlockedIncrement64(&g_fibersCreated); } return x;
}
static LPVOID WINAPI hk_CreateFiber(SIZE_T s, LPFIBER_START_ROUTINE fn, LPVOID prm) {
    LPVOID x = p_CreateFiber_orig(s, fn, prm); if (x) { InterlockedIncrement64(&g_fibersLive); InterlockedIncrement64(&g_fibersCreated); } return x;
}
static void WINAPI hk_DeleteFiber(LPVOID f) { if (f) InterlockedDecrement64(&g_fibersLive); p_DeleteFiber_orig(f); }
// which modules to patch: everything that is not Windows itself, plus the C runtime (ucrtbase: every modern DLL's
// malloc) and GPU drivers (DriverStore). Never ntdll/kernel32/kernelbase (their heap calls are internal) or ourselves.
static std::unordered_set<HMODULE>* g_nhPatched;
static int nh_patch_modules(bool logEach) {
    HMODULE mods[1024]; DWORD need = 0; int n = 0;
    if (!EnumProcessModules(GetCurrentProcess(), mods, sizeof(mods), &need)) return 0;
    HMODULE self = nullptr; GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)&nh_patch_modules, &self);
    for (DWORD i = 0; i < need / sizeof(HMODULE) && i < 1024; i++) {
        HMODULE m = mods[i]; if (m == self || g_nhPatched->count(m)) continue;
        wchar_t path[MAX_PATH] = L""; GetModuleFileNameW(m, path, MAX_PATH);
        const wchar_t* b = wcsrchr(path, L'\\'); b = b ? b + 1 : path;
        if (!_wcsicmp(b, L"ntdll.dll") || !_wcsicmp(b, L"kernel32.dll") || !_wcsicmp(b, L"kernelbase.dll")) { g_nhPatched->insert(m); continue; }
        bool sys = !_wcsnicmp(path, L"C:\\Windows\\", 11);
        bool want = !sys || !_wcsicmp(b, L"ucrtbase.dll") || wcsstr(path, L"DriverStore") != nullptr;
        g_nhPatched->insert(m);
        if (!want) continue;
        void* dummy = nullptr; int k = 0;
        k += patch_iat_all(m, "HeapFree", (void*)hk_HeapFree, &dummy);
        k += patch_iat_all(m, "RtlFreeHeap", (void*)hk_HeapFree, &dummy);
        k += patch_iat_all(m, "HeapReAlloc", (void*)hk_HeapReAlloc, &dummy);
        k += patch_iat_all(m, "RtlReAllocateHeap", (void*)hk_HeapReAlloc, &dummy);
        k += patch_iat_all(m, "HeapAlloc", (void*)hk_HeapAlloc, &dummy);
        k += patch_iat_all(m, "RtlAllocateHeap", (void*)hk_HeapAlloc, &dummy);
        int v = patch_iat_all(m, "VirtualFree", (void*)hk_VirtualFree, (void**)&p_VirtualFree_orig);
        v += patch_iat_all(m, "VirtualAlloc", (void*)hk_VirtualAlloc, (void**)&p_VirtualAlloc_orig);
        int f = patch_iat_all(m, "DeleteFiber", (void*)hk_DeleteFiber, (void**)&p_DeleteFiber_orig);
        f += patch_iat_all(m, "CreateFiberEx", (void*)hk_CreateFiberEx, (void**)&p_CreateFiberEx_orig);
        f += patch_iat_all(m, "CreateFiber", (void*)hk_CreateFiber, (void**)&p_CreateFiber_orig);
        if (k + v + f) n++;
        if (logEach) logf("attribution: %ls heap %d, virtual %d, fiber %d import(s) patched", b, k, v, f);
    }
    return n;
}
static void vm_snapshot() {                                        // every 60 s, after nh_snapshot (shares the stack file)
    if (!g_vmStacks) return;
    std::vector<std::pair<uint64_t, NhStack>> rows, fresh;
    AcquireSRWLockShared(&g_vmLock);
    for (auto& e : *g_vmStacks) {
        if (e.second.liveBytes < (int64_t)(256 * 1024)) continue;
        rows.emplace_back(e.first, e.second);
        if (!g_nhWritten->count(e.first)) fresh.emplace_back(e.first, e.second);
    }
    size_t nRegions = g_vmRecs->size();
    ReleaseSRWLockShared(&g_vmLock);
    double t = ms_since_start() / 1000.0; const double MB = 1.0 / (1024.0 * 1024.0);
    if (g_vmSnap) {
        for (auto& r : rows) fprintf(g_vmSnap, "%.1f\t%016llX\t%.2f\t%lld\t%lld\n", t, (unsigned long long)r.first, r.second.liveBytes * MB,
                                     (long long)r.second.liveCount, (long long)r.second.allocCount);
        fprintf(g_vmSnap, "%.1f\tTOTAL\t%.2f\t%zu\t%lld\n", t, g_vmCommitted * MB, nRegions, (long long)g_fibersLive);
        fflush(g_vmSnap);
    }
    if (g_nhStackFile && !fresh.empty()) {
        char nm[300];
        for (auto& e : fresh) {
            g_nhWritten->insert(e.first);
            fprintf(g_nhStackFile, "%016llX", (unsigned long long)e.first);
            for (uint32_t i = 0; i < e.second.n; i++) { nh_frame_name(e.second.f[i], nm, sizeof(nm)); if (!_strnicmp(nm, "stonehearth_expanded.dll", sizeof("stonehearth_expanded.dll") - 1)) continue; fprintf(g_nhStackFile, "\t%s", nm); }
            fputc('\n', g_nhStackFile);
        }
        fflush(g_nhStackFile);
    }
}
static bool nh_install(HMODULE eng) {
    g_nhInterval = (uint64_t)g_feat.nativeHeapKb * 1024;
    g_nhStacks = new std::unordered_map<uint64_t, NhStack>(); g_nhStacks->reserve(1 << 16);
    g_nhBlocks = new std::unordered_map<uintptr_t, NhBlock>(); g_nhBlocks->reserve(1 << 18);
    g_nhWritten = new std::unordered_set<uint64_t>();
    g_nhBloom = (uint64_t*)VirtualAlloc(nullptr, kNhBloomBits / 8, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    g_nhBloomSpare = (uint64_t*)VirtualAlloc(nullptr, kNhBloomBits / 8, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!g_nhBloom || !g_nhBloomSpare) return false;
    g_nhSnap = open_run_file(L"native_heap_snapshots.tsv", L"w");
    if (g_nhSnap) { fprintf(g_nhSnap, "t_s\tstack\tlive_mb_est\tlive_samples\talloc_mb_est_total\talloc_samples_total\n"); fflush(g_nhSnap); }
    g_nhStackFile = open_run_file(L"native_heap_stacks.tsv", L"w");
    if (g_nhStackFile) { fprintf(g_nhStackFile, "stack\tframes(innermost first)\n"); fflush(g_nhStackFile); }
    // order: free/realloc first, alloc last -> no sampled block can miss its free hook
    bool f = patch_iat(eng, "KERNEL32.dll", "HeapFree", (void*)hk_HeapFree, (void**)&p_HeapFree_orig);
    bool r = f && patch_iat(eng, "KERNEL32.dll", "HeapReAlloc", (void*)hk_HeapReAlloc, (void**)&p_HeapReAlloc_orig);
    bool a = r && patch_iat(eng, "KERNEL32.dll", "HeapAlloc", (void*)hk_HeapAlloc, (void**)&p_HeapAlloc_orig);
    if (a) {   // every other module (heap + VirtualAlloc + fibers); re-run every minute for modules loaded later
        g_vmRecs = new std::map<uintptr_t, VmRec>(); g_vmStacks = new std::unordered_map<uint64_t, NhStack>();
        g_nhPatched = new std::unordered_set<HMODULE>(); g_nhPatched->insert(eng);
        int ev = patch_iat_all(eng, "VirtualFree", (void*)hk_VirtualFree, (void**)&p_VirtualFree_orig);   // the engine's own
        ev += patch_iat_all(eng, "VirtualAlloc", (void*)hk_VirtualAlloc, (void**)&p_VirtualAlloc_orig);   // direct commits
        int ef = patch_iat_all(eng, "DeleteFiber", (void*)hk_DeleteFiber, (void**)&p_DeleteFiber_orig);
        ef += patch_iat_all(eng, "CreateFiberEx", (void*)hk_CreateFiberEx, (void**)&p_CreateFiberEx_orig);
        ef += patch_iat_all(eng, "CreateFiber", (void*)hk_CreateFiber, (void**)&p_CreateFiber_orig);
        logf("attribution: stonehearthd.dll virtual %d, fiber %d import(s) patched", ev, ef);
        int n = nh_patch_modules(true);
        logf("native heap profiler: %d other modules patched (VirtualAlloc %s, fibers %s)", n, p_VirtualAlloc_orig ? "tracked" : "not imported",
             p_CreateFiberEx_orig || p_CreateFiber_orig ? "counted" : "not imported");
        g_vmSnap = open_run_file(L"vmem_snapshots.tsv", L"w");
        if (g_vmSnap) { fprintf(g_vmSnap, "t_s\tstack\tcommitted_mb\tregions\tcommit_calls_total\n"); fflush(g_vmSnap); }
    }
    return a;
}

// ----------------------------------------------------------------------------------------------------------------
// Lua allocator replacement (lua_alloc=1|2) - see lua_slab.h and docs\engine_leaks.md "Lua allocator fragmentation".
// FUN_180e2bfd0(LuaCachingAllocator* ud, ptr, osize, nsize) is the locked frealloc behind every Lua state
// (FUN_180e2c150 ignores its own ud and passes the singleton at engine+0x3961A30). It updates ud+0x28 (current bytes)
// and ud+0x30 (peak), then calls the UNLOCKED inner alloc 0xE29680 (ud, n) / free 0xE29F60 (ud, p, osize); a realloc
// is alloc + copy min(osize, nsize) + free. Inner small path (< 0x200): pool per exact size (ud+0x48 = vector<pool*>,
// live counts per size at *(ud+0x1068)); large: operator new (or the boost shared heap when ud+8 != 0).
// The detour replaces the whole function: same lock (TBB spin byte engine+0x396192A, also taken by the engine's
// stats getters), same accounting, small blocks from the slab heap, everything else forwarded to the inner functions.
// Blocks allocated before the hook keep going back to the engine pools (pointer outside the slab range).
// ----------------------------------------------------------------------------------------------------------------
static const Site kSiteLuaRealloc = { 0xE2BFD0, {0x4C,0x89,0x4C,0x24,0x20,0x4C,0x89,0x44,0x24,0x18,0x55,0x56,0x57,0x41,0x56,0x41}, 5, "LuaCachingAllocator::Realloc" };
static const uint32_t kRvaLuaAllocLock = 0x396192A, kRvaLuaAllocSingleton = 0x3961A30, kRvaLuaInnerAlloc = 0xE29680, kRvaLuaInnerFree = 0xE29F60;
typedef void* (*lua_inner_alloc_t)(void* ud, size_t n);
typedef void (*lua_inner_free_t)(void* ud, void* p, size_t osize);
static lua_inner_alloc_t g_luaInnerAlloc; static lua_inner_free_t g_luaInnerFree;
static volatile char* g_luaAllocLock; static void* volatile* g_luaAllocSingleton;
static lslab::Heap g_slab; static lslab::Counters g_slabK; static bool g_slabOn;
static uint64_t g_slabTrimmed; static double g_slabTrimMs;
static inline void lua_alloc_lock() {
    int s = 1;
    while (_InterlockedCompareExchange8(g_luaAllocLock, 1, 0) != 0) {
        if (s < 0x11) { for (int i = 0; i < s; i++) _mm_pause(); s *= 2; } else SwitchToThread();
    }
}
static inline void lua_alloc_unlock() { _ReadWriteBarrier(); *g_luaAllocLock = 0; }
struct LuaAllocGuard { LuaAllocGuard() { lua_alloc_lock(); } ~LuaAllocGuard() { lua_alloc_unlock(); } };   // released on unwind too
// lua_alloc_heap=1: Lua blocks > 512 B (and slab fallbacks) go to a private Win32 heap instead of the engine's
// operator new / process heap, so Lua's large-block churn cannot fragment the engine heap (and HeapSummary can tell the
// two apart). Only when the detour went in before the engine can have started Lua (lua_slab.h llarge): installed early
// (mh_early, right after injection) with the allocator singleton still NULL. Play-test note 15 (2026-11-20): installed
// ~3.2 s after start, the NULL check raced the engine's first Lua allocations; an engine block allocated in that window
// was later HeapFree'd into this heap (0xc0000374 / 0xc0000005 at start, 4 of 6 quick relaunches). Second guard: only
// blocks carrying the llarge tag go back to this heap; any other pointer goes to the engine's own free.
static HANDLE g_luaLargeHeap;
static uint64_t g_luaLargeForeign;   // frees / reallocs of untagged blocks on the large-block path (0 expected)
static void* hk_lua_realloc(uint8_t* ud, void* ptr, size_t osize, size_t nsize) {
    LuaAllocGuard g;
    int64_t& cur = *(int64_t*)(ud + 0x28); uint64_t& peak = *(uint64_t*)(ud + 0x30);
    cur += (int64_t)(nsize - osize);
    if (osize < nsize && (uint64_t)cur >= peak) peak = (uint64_t)cur;
    if (g_luaLargeHeap)
        return lslab::realloc_any(g_slab, ptr, osize, nsize,
                                  [](size_t n) { return llarge::alloc(g_luaLargeHeap, n); },
                                  [ud](void* p, size_t n) {
                                      if (llarge::tagged_seh(p)) llarge::release(g_luaLargeHeap, p);
                                      else { g_luaLargeForeign++; g_luaInnerFree(ud, p, n); }   // the engine's block
                                  }, g_slabK);
    return lslab::realloc_any(g_slab, ptr, osize, nsize,
                              [ud](size_t n) { return g_luaInnerAlloc(ud, n); },
                              [ud](void* p, size_t n) { g_luaInnerFree(ud, p, n); }, g_slabK);
}
static void lua_alloc_bind(HMODULE eng) {        // addresses only (also used by the pool census when lua_alloc=0)
    uint8_t* e = (uint8_t*)eng;
    g_luaAllocLock = (volatile char*)(e + kRvaLuaAllocLock);
    g_luaAllocSingleton = (void* volatile*)(e + kRvaLuaAllocSingleton);
    g_luaInnerAlloc = (lua_inner_alloc_t)(e + kRvaLuaInnerAlloc);
    g_luaInnerFree = (lua_inner_free_t)(e + kRvaLuaInnerFree);
}
// early = installed right after an mh_early injection (init_thread, before its 3 s wait): the engine cannot have started
// Lua yet. A late install (mh_early off, or no mod hash cache) decides and patches under the engine's allocator lock, so
// no Realloc call is in its locked part meanwhile; that is not enough for the private heap (a thread can be inside the
// original Realloc before its lock, and the engine creates the singleton outside that lock), so a late install keeps
// large blocks on the engine's inner alloc / free, as with a non-NULL singleton.
static bool g_luaAllocTried;
static bool lua_alloc_install(HMODULE eng, bool early) {
    if (g_luaAllocTried) return g_slabOn;
    g_luaAllocTried = true;
    lua_alloc_bind(eng);
    if (!lslab::init(g_slab, (size_t)64 << 30, g_feat.luaAlloc >= 2)) { logf("lua allocator: REFUSED (could not reserve the slab range)"); return false; }
    void* ud; bool heap; void* t;
    {
        LuaAllocGuard g;                                   // the engine's own allocator lock (TBB spin byte)
        ud = *g_luaAllocSingleton;
        heap = llarge::use_private_heap(g_feat.luaAllocHeap, early, ud);
        if (heap) g_luaLargeHeap = HeapCreate(0, 0, 0);
        t = install_hook((uint8_t*)eng + kSiteLuaRealloc.rva, kSiteLuaRealloc.expect, kSiteLuaRealloc.stolen, (void*)hk_lua_realloc, kSiteLuaRealloc.name);
        if (!t && g_luaLargeHeap) { HeapDestroy(g_luaLargeHeap); g_luaLargeHeap = nullptr; }
    }
    double ageMs = -1;
    { FILETIME cr, ex, ke, us, now;
      if (GetProcessTimes(GetCurrentProcess(), &cr, &ex, &ke, &us)) {
          GetSystemTimeAsFileTime(&now);
          ageMs = (double)(((ULARGE_INTEGER&)now).QuadPart - ((ULARGE_INTEGER&)cr).QuadPart) / 1e4;
      } }
    logf("lua allocator: %s install, %.0f ms after process start (%s)", early ? "EARLY" : "LATE", ageMs,
         early ? "right after the mh_early injection: the engine cannot have started Lua" : "under the engine's allocator lock");
    logf("lua allocator: singleton %p, shared heap %p, slab range %p (+%zu GB), checked frees %d, keep %d MB",
         ud, ud ? *(void**)((uint8_t*)ud + 8) : nullptr, g_slab.base, g_slab.reserve >> 30, g_slab.checked ? 1 : 0, g_feat.luaAllocKeepMb);
    if (g_feat.luaAllocHeap) {
        if (g_luaLargeHeap) logf("lua allocator: large-block heap %p (tagged blocks)", g_luaLargeHeap);
        else logf("lua allocator: large-block heap NOT used (%s)", ud ? "Lua blocks already exist in the engine heap"
                  : !early ? "late install: the engine may already be allocating Lua blocks" : "the detour did not go in");
    }
    g_slabOn = t != nullptr;
    return g_slabOn;
}
// every 10 s (snapshot thread): decommit empty slabs beyond the keep limit; the syscalls run outside the lock
static void lua_alloc_trim() {
    if (!g_slabOn) return;
    static uint64_t foreignLogged;                       // the large-block guard caught an engine block (0 expected)
    if (g_luaLargeForeign != foreignLogged) {
        foreignLogged = g_luaLargeForeign;
        logf("lua allocator: WARNING %llu untagged block(s) reached the large-block free path - given to the engine's own free "
             "(guard 2 of play-test note 15; the early install should make this 0)", (unsigned long long)foreignLogged);
    }
    size_t keep = (size_t)g_feat.luaAllocKeepMb * 1024 * 1024 / lslab::kSlabSize;
    for (int round = 0; round < 256; round++) {
        size_t n = 0;
        lua_alloc_lock(); lslab::Slab* c = lslab::trim_detach(g_slab, keep, 1024, &n); lua_alloc_unlock();
        if (!n) break;
        LARGE_INTEGER a, b; QueryPerformanceCounter(&a);
        lslab::trim_decommit(g_slab, c);
        QueryPerformanceCounter(&b); g_slabTrimMs += ticks_to_ms(b.QuadPart - a.QuadPart);
        lua_alloc_lock(); lslab::trim_attach(g_slab, c); lua_alloc_unlock();
        g_slabTrimmed += n;
    }
}
// engine pools: total chunk bytes (walk every pool's chunk list) and live small-block bytes (per-size counters)
static bool orig_pool_walk_seh(uint8_t* ud, uint64_t* poolBytes, uint64_t* liveBytes) {
    __try {
        uint64_t** pb = *(uint64_t***)(ud + 0x48); uint64_t** pe = *(uint64_t***)(ud + 0x50);
        size_t np = (size_t)(pe - pb); if (np > 0x200) np = 0x200;
        int64_t* cnt = *(int64_t**)(ud + 0x1068);
        uint64_t total = 0, live = 0, guard = 0;
        for (size_t i = 0; i < np; i++) {
            uint64_t* pool = pb[i]; if (!pool) continue;
            uint8_t* ch = (uint8_t*)pool[1]; uint64_t sz = pool[2];   // chunk list head; trailer {next, next_size} at the end
            while (ch && sz >= 0x10 && guard++ < 50000000) {
                total += sz;
                uint8_t* nx = *(uint8_t**)(ch + sz - 0x10); uint64_t nsz = *(uint64_t*)(ch + sz - 8);
                ch = nx; sz = nsz;
            }
            uint64_t bs = i <= 8 ? 8 : (i + 7) & ~7ull;
            if (cnt && cnt[i] > 0) live += (uint64_t)cnt[i] * bs;
        }
        *poolBytes = total; *liveBytes = live; return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
struct LuaAllocSample { bool on; lslab::Stats st; lslab::Counters k; size_t hwm; bool walked; uint64_t poolBytes, poolLive; double walkMs; };
static bool g_poolWalkOff;
static void lua_alloc_sample(LuaAllocSample& s, bool walkPools) {
    memset(&s, 0, sizeof(s));
    if (!g_luaAllocLock) return;
    void* ud = *g_luaAllocSingleton;
    lua_alloc_lock();
    s.on = g_slabOn; s.st = g_slab.st; s.k = g_slabK; s.hwm = g_slab.hwmSlabs;
    if (walkPools && ud && !g_poolWalkOff) {
        LARGE_INTEGER a, b; QueryPerformanceCounter(&a);
        s.walked = orig_pool_walk_seh((uint8_t*)ud, &s.poolBytes, &s.poolLive);
        QueryPerformanceCounter(&b); s.walkMs = ticks_to_ms(b.QuadPart - a.QuadPart);
    }
    lua_alloc_unlock();
    if (s.walked && s.walkMs > 20.0) { g_poolWalkOff = true; logf("lua allocator: pool census took %.1f ms (holds the Lua lock) -> OFF", s.walkMs); }
}
static void lua_alloc_summary(FILE* f) {
    if (!g_slabOn) { fprintf(f, "lua_alloc\t0\n"); return; }
    LuaAllocSample s; lua_alloc_sample(s, false);
    const double MB = 1.0 / (1024.0 * 1024.0);
    fprintf(f, "lua_alloc\t%d\nlua_slab_live_mb\t%.1f\nlua_slab_live_blocks\t%llu\nlua_slab_committed_mb\t%.1f\nlua_slab_empty_mb\t%.1f\n"
               "lua_slab_decommitted_mb\t%.1f\nlua_slab_hwm_mb\t%.1f\nlua_slab_commits\t%llu\nlua_slab_decommits\t%llu\nlua_slab_trimmed\t%llu\n"
               "lua_slab_trim_ms\t%.1f\nlua_slab_alloc_fails\t%llu\nlua_slab_fallback_allocs\t%llu\nlua_slab_bad_free\t%llu\n"
               "lua_slab_size_mismatch\t%llu\nlua_slab_in_place\t%llu\nlua_slab_moves\t%llu\nlua_slab_forwarded_frees\t%llu\n"
               "lua_large_heap\t%d\nlua_large_foreign_frees\t%llu\n",
            g_feat.luaAlloc, s.st.liveBytes * MB, (unsigned long long)s.st.liveBlocks,
            (s.st.activeSlabs + s.st.emptySlabs) * (double)lslab::kSlabSize * MB, s.st.emptySlabs * (double)lslab::kSlabSize * MB,
            s.st.decommittedSlabs * (double)lslab::kSlabSize * MB, s.hwm * (double)lslab::kSlabSize * MB,
            (unsigned long long)s.st.commits, (unsigned long long)s.st.decommits, (unsigned long long)g_slabTrimmed, g_slabTrimMs,
            (unsigned long long)s.st.allocFails, (unsigned long long)s.k.fallbackAllocs, (unsigned long long)s.st.badFree,
            (unsigned long long)s.st.sizeMismatch, (unsigned long long)s.k.inPlace, (unsigned long long)s.k.moves, (unsigned long long)s.k.origFrees,
            g_luaLargeHeap ? 1 : 0, (unsigned long long)g_luaLargeForeign);
}

struct MemVq { uint64_t priv, mapped, image, reserved; uint64_t bucket[5]; uint64_t allocs[5]; };
static const uint64_t kResBucketLimit[5] = { 256ull << 10, 1ull << 20, 4ull << 20, 64ull << 20, ~0ull };
static const char* kResBucketName[5] = { "res_le256k", "res_le1m", "res_le4m", "res_le64m", "res_gt64m" };
static void vq_flush(MemVq& m, uint64_t resSize, uint64_t privCommitted) {
    if (!privCommitted) return;
    for (int i = 0; i < 5; i++) if (resSize <= kResBucketLimit[i]) { m.bucket[i] += privCommitted; m.allocs[i]++; return; }
}
static void vq_walk(MemVq& m) {
    memset(&m, 0, sizeof(m));
    MEMORY_BASIC_INFORMATION mbi; uint8_t* p = nullptr;
    void* curBase = nullptr; uint64_t curSize = 0, curPriv = 0;
    while (VirtualQuery(p, &mbi, sizeof(mbi)) == sizeof(mbi)) {
        if (mbi.State != MEM_FREE) {
            if (mbi.AllocationBase != curBase) { vq_flush(m, curSize, curPriv); curBase = mbi.AllocationBase; curSize = 0; curPriv = 0; }
            curSize += mbi.RegionSize;
            if (mbi.State == MEM_COMMIT) {
                if (mbi.Type == MEM_PRIVATE) { m.priv += mbi.RegionSize; curPriv += mbi.RegionSize; }
                else if (mbi.Type == MEM_MAPPED) m.mapped += mbi.RegionSize;
                else m.image += mbi.RegionSize;
            } else m.reserved += mbi.RegionSize;
        }
        uint8_t* next = (uint8_t*)mbi.BaseAddress + mbi.RegionSize;
        if (next <= p) break;
        p = next;
    }
    vq_flush(m, curSize, curPriv);
}
static bool heap_summary_seh(HANDLE h, HEAP_SUMMARY* hs) {
    __try { hs->cb = sizeof(*hs); return HeapSummary(h, 0, hs) != FALSE; }
    __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static bool read_u64x4_seh(uint64_t a, uint64_t out[4]) {
    __try { memcpy(out, (const void*)a, 32); return true; }
    __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static FILE* g_memTimeline; static FILE* g_memHeaps; static bool g_memHeapsOff;
static void mem_sample() {
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    if (g_cAllocOrig) {                                    // 100 ms observation window: which allocator instances are live?
        g_allocObserve = 1; g_allocGate = 1;
        Sleep(100);
        g_allocObserve = 0; if (!g_parallelActive) g_allocGate = 0;
    }
    double t = ms_since_start() / 1000.0;
    const double MB = 1.0 / (1024.0 * 1024.0);
    PROCESS_MEMORY_COUNTERS_EX pmc = {}; pmc.cb = sizeof(pmc);
    GetProcessMemoryInfo(GetCurrentProcess(), (PROCESS_MEMORY_COUNTERS*)&pmc, sizeof(pmc));
    DWORD handles = 0; GetProcessHandleCount(GetCurrentProcess(), &handles);
    MemVq vq; vq_walk(vq);
    // Win32 heaps (self-disables if a summary is slow: it holds that heap's lock while it runs)
    uint64_t hAlloc = 0, hCommit = 0, hMaxCommit = 0; int nHeaps = 0; double heapMs = 0;
    static unsigned heapRound = 0;
    bool attribution = g_nhStacks != nullptr;                // attribution runs: summaries every 5 min even if slow
    bool doHeaps = attribution ? (heapRound++ % 30 == 0) : !g_memHeapsOff;
    if (doHeaps) {
        HANDLE heaps[256]; DWORD n = GetProcessHeaps(256, heaps); if (n > 256) n = 256;
        for (DWORD i = 0; i < n; i++) {
            LARGE_INTEGER a0, a1; QueryPerformanceCounter(&a0);
            HEAP_SUMMARY hs = {}; bool ok = heap_summary_seh(heaps[i], &hs);
            QueryPerformanceCounter(&a1); double ms = ticks_to_ms(a1.QuadPart - a0.QuadPart); heapMs += ms;
            if (!ok) continue;
            nHeaps++; hAlloc += hs.cbAllocated; hCommit += hs.cbCommitted; if (hs.cbCommitted > hMaxCommit) hMaxCommit = hs.cbCommitted;
            if (g_memHeaps) fprintf(g_memHeaps, "%.1f\t%lu\t%p\t%.1f\t%.1f\t%.1f\t%.2f\n", t, i, heaps[i], hs.cbAllocated * MB, hs.cbCommitted * MB, hs.cbReserved * MB, ms);
            if (ms > 50.0 && !attribution) { g_memHeapsOff = true; logf("mem breakdown: HeapSummary took %.1f ms on heap %p -> heap summaries OFF", ms, heaps[i]); break; }
        }
        if (g_memHeaps) fflush(g_memHeaps);
    }
    if (!g_memTimeline) return;
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    fprintf(g_memTimeline, "%.1f\t%.1f\t%.1f\t%lu\t%.1f\t%.1f\t%.1f\t%.1f", t, pmc.PrivateUsage * MB, pmc.WorkingSetSize * MB, handles,
            vq.priv * MB, vq.mapped * MB, vq.image * MB, vq.reserved * MB);
    for (int i = 0; i < 5; i++) fprintf(g_memTimeline, "\t%.1f\t%llu", vq.bucket[i] * MB, (unsigned long long)vq.allocs[i]);
    fprintf(g_memTimeline, "\t%d\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f\t%.1f", nHeaps, hAlloc * MB, hCommit * MB, hMaxCommit * MB, heapMs,
            g_luaKbServer / 1024.0, g_luaKbClient / 1024.0);
    LONG na = g_allocInstN < 16 ? g_allocInstN : 16;
    fprintf(g_memTimeline, "\t%ld", na);
    double inUse = 0;
    for (LONG i = 0; i < 4; i++) {
        uint64_t f[4] = {};
        if (i < na && g_allocInst[i] && read_u64x4_seh(g_allocInst[i], f)) { inUse += (int64_t)f[0] * MB; fprintf(g_memTimeline, "\t%.1f\t%.1f\t%.1f", (int64_t)f[0] * MB, (int64_t)f[1] * MB, (int64_t)f[2] * MB); }
        else fprintf(g_memTimeline, "\t\t\t");
    }
    for (LONG i = 4; i < na; i++) { uint64_t f[4] = {}; if (g_allocInst[i] && read_u64x4_seh(g_allocInst[i], f)) inUse += (int64_t)f[0] * MB; }
    fprintf(g_memTimeline, "\t%.1f\t%.1f\t%.1f", inUse, ticks_to_ms(q1.QuadPart - q0.QuadPart) - 100.0 * (g_cAllocOrig ? 1 : 0),
            g_nhStacks ? g_nhLiveBytes * MB : -1.0);
    static unsigned memSamples = 0;
    LuaAllocSample la; lua_alloc_sample(la, memSamples++ % 6 == 0);      // engine pool census once a minute
    const double SL = (double)lslab::kSlabSize * MB;
    fprintf(g_memTimeline, "\t%d\t%.1f\t%.1f\t%.1f\t%.1f\t%llu\t%llu\t%llu", la.on ? g_feat.luaAlloc : 0, la.st.liveBytes * MB,
            (la.st.activeSlabs + la.st.emptySlabs) * SL, la.st.emptySlabs * SL, la.st.decommittedSlabs * SL,
            (unsigned long long)la.k.fallbackAllocs, (unsigned long long)la.st.badFree, (unsigned long long)la.st.sizeMismatch);
    if (la.walked) fprintf(g_memTimeline, "\t%.1f\t%.1f\t%.2f", la.poolBytes * MB, la.poolLive * MB, la.walkMs);
    else fprintf(g_memTimeline, "\t\t\t");
    int threads = 0;
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    if (snap != INVALID_HANDLE_VALUE) {
        THREADENTRY32 te = { sizeof(te) }; DWORD pid = GetCurrentProcessId();
        for (BOOL b = Thread32First(snap, &te); b; b = Thread32Next(snap, &te)) if (te.th32OwnerProcessID == pid) threads++;
        CloseHandle(snap);
    }
    fprintf(g_memTimeline, "\t%d\t%lld\t%lld\t%.1f", threads, (long long)g_fibersLive, (long long)g_fibersCreated, g_vmStacks ? g_vmCommitted * MB : -1.0);
    {   // child processes = the CEF UI renderer/GPU helpers: their private bytes (UI out-of-memory watch)
        double uiMb = 0; int kids = 0;
        HANDLE ps = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if (ps != INVALID_HANDLE_VALUE) {
            PROCESSENTRY32W pe = { sizeof(pe) }; DWORD me = GetCurrentProcessId();
            for (BOOL b = Process32FirstW(ps, &pe); b; b = Process32NextW(ps, &pe)) {
                if (pe.th32ParentProcessID != me) continue;
                HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID);
                if (!h) continue;
                PROCESS_MEMORY_COUNTERS_EX c = {}; c.cb = sizeof(c);
                if (GetProcessMemoryInfo(h, (PROCESS_MEMORY_COUNTERS*)&c, sizeof(c))) { uiMb += c.PrivateUsage * MB; kids++; }
                CloseHandle(h);
            }
            CloseHandle(ps);
        }
        fprintf(g_memTimeline, "\t%d\t%.1f", kids, uiMb);
    }
    // client renderer (racy reads, counters only): live GL buffers / GL buffer bytes (render device), Horde3D resources,
    // shared-geometry cache entries (docs\re_client_growth.md)
    uint64_t rd = peek_u64_seh(g_engBase + 0x3965A98), rm = peek_u64_seh(g_engBase + 0x3965A78), gu = peek_u64_seh(g_engBase + 0x23F4F78);
    fprintf(g_memTimeline, "\t%llu\t%.1f\t%llu\t%llu\t%llu\t%.1f\t%ld\n", (unsigned long long)(rd ? peek_u64_seh(rd + 0x3528) : 0),
            rd ? (double)(uint32_t)peek_u64_seh(rd + 0x78) * MB : 0.0, (unsigned long long)(rm ? peek_u64_seh(rm + 0x20) : 0),
            (unsigned long long)(gu ? peek_u64_seh(gu + 0x60) : 0), (unsigned long long)(rd ? peek_u64_seh(rd + 0x3568) : 0),
            rd ? (double)(uint32_t)peek_u64_seh(rd + 0x74) * MB : 0.0, g_cloneFrees);
    fflush(g_memTimeline);
}
static void mem_open_files() {
    g_memTimeline = open_run_file(L"mem_timeline.tsv", L"w");
    if (g_memTimeline) {
        fprintf(g_memTimeline, "t_s\tprivate_mb\tws_mb\thandles\tvq_private_mb\tvq_mapped_mb\tvq_image_mb\tvq_reserved_mb");
        for (int i = 0; i < 5; i++) fprintf(g_memTimeline, "\t%s_mb\t%s_n", kResBucketName[i], kResBucketName[i]);
        fprintf(g_memTimeline, "\theaps\theap_alloc_mb\theap_commit_mb\theap_max_commit_mb\theap_summary_ms\tlua_server_mb\tlua_client_mb\talloc_instances");
        for (int i = 0; i < 4; i++) fprintf(g_memTimeline, "\talloc%d_f0_mb\talloc%d_f1_mb\talloc%d_f2_mb", i, i, i);
        fprintf(g_memTimeline, "\talloc_all_f0_mb\tsample_ms\tengine_heap_live_mb_est");
        fprintf(g_memTimeline, "\tlua_alloc\tslab_live_mb\tslab_committed_mb\tslab_empty_mb\tslab_decommitted_mb\tslab_fallbacks\tslab_bad_free\tslab_size_mismatch"
                               "\tlua_pool_mb\tlua_pool_live_mb\tlua_pool_walk_ms\tthreads\tfibers_live\tfibers_created\tvm_tracked_mb\tchild_procs\tui_private_mb"
                               "\tgl_buffers\tgl_buffer_mb\th3d_resources\tgeo_cache_entries\tgl_textures\tgl_texture_mb\tclone_frees\n");
        fflush(g_memTimeline);
    }
    g_memHeaps = open_run_file(L"mem_heaps.tsv", L"w");
    if (g_memHeaps) { fprintf(g_memHeaps, "t_s\tidx\theap\talloc_mb\tcommit_mb\treserve_mb\tsummary_ms\n"); fflush(g_memHeaps); }
}

// ---- Native CPU sampler (native_prof=1: server thread inside A* jobs; 2: server thread always). ~1 kHz: suspend the
//      server thread, walk its stack with our own .pdata lookup (engine, ntdll, kernelbase, kernel32: no loader lock while
//      the target is suspended) and RtlVirtualUnwind, resume, then aggregate (no allocation while suspended). Per engine
//      function (primary entry RVA, chained unwind followed): self = leaf-most engine frame, incl = anywhere in the stack.
//      native_prof.tsv every minute. Names: map RVAs with the Ghidra _index.tsv.
//      Mode 3 (stall profile): samples always, tagged with the server loop iteration; samples of iterations that took
//      >= 100 ms are also aggregated separately ("slow_*" sections). The Lua VM dll and this hook dll are walked too, so
//      "interpreting Lua" vs "engine C++ called from Lua" separates and stacks pass through our detours.
struct PdMod { uint64_t base, end; const RUNTIME_FUNCTION* rf; uint32_t n; const char* name; };
static PdMod g_pdMods[8]; static int g_pdN;
static void pd_add(HMODULE m, const char* name) {
    if (!m || g_pdN >= 8) return;
    const uint8_t* b = (const uint8_t*)m;
    auto nt = (const IMAGE_NT_HEADERS64*)(b + ((const IMAGE_DOS_HEADER*)b)->e_lfanew);
    const IMAGE_DATA_DIRECTORY& d = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_EXCEPTION];
    if (!d.VirtualAddress) return;
    PdMod& p = g_pdMods[g_pdN++]; p.base = (uint64_t)m; p.end = p.base + nt->OptionalHeader.SizeOfImage;
    p.rf = (const RUNTIME_FUNCTION*)(b + d.VirtualAddress); p.n = d.Size / sizeof(RUNTIME_FUNCTION); p.name = name;
}
static const RUNTIME_FUNCTION* pd_lookup(uint64_t pc, int* mod) {
    for (int i = 0; i < g_pdN; i++) {
        const PdMod& p = g_pdMods[i];
        if (pc < p.base || pc >= p.end) continue;
        *mod = i;
        uint32_t r = (uint32_t)(pc - p.base), lo = 0, hi = p.n;
        while (lo < hi) {
            uint32_t mid = (lo + hi) / 2;
            if (r < p.rf[mid].BeginAddress) hi = mid; else if (r >= p.rf[mid].EndAddress) lo = mid + 1; else return &p.rf[mid];
        }
        return nullptr;
    }
    *mod = -1; return nullptr;
}
static uint32_t pd_primary(uint64_t base, const RUNTIME_FUNCTION* f) {   // chained unwind info -> the function's own entry
    for (int k = 0; k < 16 && f; k++) {
        uint32_t ua = f->UnwindData;
        if (ua & 1) { f = (const RUNTIME_FUNCTION*)(base + (ua & ~1u)); continue; }
        const uint8_t* ui = (const uint8_t*)(base + ua);
        if (!((ui[0] >> 3) & UNW_FLAG_CHAININFO)) return f->BeginAddress;
        f = (const RUNTIME_FUNCTION*)(ui + 4 + ((ui[2] + 1) & ~1) * 2);
    }
    return f ? f->BeginAddress : 0;
}
struct NpFrame { int mod; uint32_t fn; };
static bool g_spProf;                                 // phase_prof: per-phase collapsed stacks (server_phases.h)
static void sp_prof_add(LONG ph, const NpFrame* fr, int n);
static void sp_prof_dump();
static int np_walk_seh(CONTEXT* ctx, NpFrame* out, int maxN, uint64_t* pcs = nullptr) {   // pcs: each frame's pc (prof_rip_hist)
    int n = 0;
    __try {
        for (; n < maxN; n++) {
            uint64_t pc = ctx->Rip; if (!pc) break;
            if (pcs) pcs[n] = pc;
            int mod; const RUNTIME_FUNCTION* f = pd_lookup(pc, &mod);
            out[n].mod = mod; out[n].fn = f ? pd_primary(g_pdMods[mod].base, f) : (mod >= 0 ? (uint32_t)(pc - g_pdMods[mod].base) : 0);
            if (mod < 0) { n++; break; }                   // unknown module: stop (no unwind data we trust)
            if (!f) { ctx->Rip = *(uint64_t*)ctx->Rsp; ctx->Rsp += 8; continue; }   // leaf function
            void* hd; uint64_t est;
            RtlVirtualUnwind(UNW_FLAG_NHANDLER, g_pdMods[mod].base, pc, (PRUNTIME_FUNCTION)f, ctx, &hd, &est, nullptr);
        }
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
    return n;
}
struct NpProf {
    std::unordered_map<uint32_t, uint64_t> self, incl;     // engine functions: leaf-most engine frame / anywhere
    std::unordered_map<uint64_t, uint64_t> pairs, leafAny; // (leaf eng fn, eng caller) / (module+1, leaf fn) any module
    uint64_t total = 0, shallow = 0, leafMod[9] = {};
    void add(const NpFrame* fr, int n) {
        total++;
        leafMod[fr[0].mod < 0 ? 8 : fr[0].mod]++;
        leafAny[((uint64_t)(uint32_t)(fr[0].mod + 1) << 32) | fr[0].fn]++;
        uint32_t seen[48]; int firstEng = -1, ns = 0;
        for (int i = 0; i < n; i++) {
            if (fr[i].mod != 0) continue;
            if (firstEng < 0) { firstEng = i; self[fr[i].fn]++; }
            bool dup = false; for (int k = 0; k < ns; k++) if (seen[k] == fr[i].fn) { dup = true; break; }
            if (!dup) { seen[ns++] = fr[i].fn; incl[fr[i].fn]++; }
        }
        if (firstEng >= 0) {
            int nx = -1; for (int i = firstEng + 1; i < n; i++) if (fr[i].mod == 0 && fr[i].fn != fr[firstEng].fn) { nx = i; break; }
            pairs[((uint64_t)fr[firstEng].fn << 32) | (nx >= 0 ? fr[nx].fn : 0)]++;
        } else shallow++;
    }
    void dump(FILE* f, const char* tag) const {
        fprintf(f, "# %s samples %llu no-engine-frame %llu  leaf:", tag, (unsigned long long)total, (unsigned long long)shallow);
        for (int i = 0; i < g_pdN; i++) fprintf(f, " %s %llu", g_pdMods[i].name, (unsigned long long)leafMod[i]);
        fprintf(f, " other %llu\n", (unsigned long long)leafMod[8]);
        auto top32 = [&](const std::unordered_map<uint32_t, uint64_t>& m, const char* what, size_t k) {
            std::vector<std::pair<uint32_t, uint64_t>> v(m.begin(), m.end());
            std::sort(v.begin(), v.end(), [](const std::pair<uint32_t, uint64_t>& a, const std::pair<uint32_t, uint64_t>& b) { return a.second > b.second; });
            fprintf(f, "\n%s%s\trva\tsamples\tpct\n", tag, what);
            for (size_t i = 0; i < v.size() && i < k; i++)
                fprintf(f, "%s%s\t%X\t%llu\t%.2f\n", tag, what, v[i].first, (unsigned long long)v[i].second, total ? 100.0 * v[i].second / total : 0.0);
        };
        top32(self, "self", 120); top32(incl, "incl", 250);
        auto sorted = [](const std::unordered_map<uint64_t, uint64_t>& m) {
            std::vector<std::pair<uint64_t, uint64_t>> v(m.begin(), m.end());
            std::sort(v.begin(), v.end(), [](const std::pair<uint64_t, uint64_t>& a, const std::pair<uint64_t, uint64_t>& b) { return a.second > b.second; });
            return v;
        };
        auto pv = sorted(pairs);
        fprintf(f, "\n%spair\tleaf_rva\tcaller_rva\tsamples\tpct\n", tag);
        for (size_t i = 0; i < pv.size() && i < 150; i++)
            fprintf(f, "%spair\t%X\t%X\t%llu\t%.2f\n", tag, (uint32_t)(pv[i].first >> 32), (uint32_t)pv[i].first, (unsigned long long)pv[i].second,
                    total ? 100.0 * pv[i].second / total : 0.0);
        auto lv = sorted(leafAny);
        fprintf(f, "\n%sleaf\tmodule\trva\tsamples\tpct\n", tag);
        for (size_t i = 0; i < lv.size() && i < 80; i++) {
            int m = (int)(lv[i].first >> 32) - 1;
            fprintf(f, "%sleaf\t%s\t%X\t%llu\t%.2f\n", tag, m >= 0 && m < g_pdN ? g_pdMods[m].name : "other", (uint32_t)lv[i].first,
                    (unsigned long long)lv[i].second, total ? 100.0 * lv[i].second / total : 0.0);
        }
    }
};
#include "engine_survey.h"   // calloc_fast, sstr_memo, exc_census, prof_rip_hist, ds_census, tex_reload_probe (docs\decompile_survey.md)
#include "wsr_memo.h"        // wsr_memo: entity region -> world space memo (docs/wsr_memo.md)
static volatile LONG g_svpA;                         // save_prof.h: save step tag of the server thread, 0 = no save running
static bool g_svpOn;                                 // save_prof.h: stacks during saves (needs native_prof>=2)
static void svp_sample(const NpFrame* fr, int n, LONG tagA);
static DWORD WINAPI native_prof_thread(LPVOID) {
    pd_add((HMODULE)g_engBase, "engine"); pd_add(GetModuleHandleW(L"ntdll.dll"), "ntdll");
    pd_add(GetModuleHandleW(L"kernelbase.dll"), "kernelbase"); pd_add(GetModuleHandleW(L"kernel32.dll"), "kernel32");
    pd_add(GetModuleHandleW(L"lua-5.1.5.dll"), "lua");
    HMODULE self = nullptr;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)&native_prof_thread, &self);
    pd_add(self, "hook");
    const bool client = g_feat.nativeProfClient;           // client / render thread: always-on sampling (mode 2 rules)
    if (client) { pd_add(GetModuleHandleW(L"opengl32.dll"), "opengl32"); pd_add(GetModuleHandleW(L"gdi32.dll"), "gdi32"); }
    while (!(client ? g_renderTid : g_serverTid)) Sleep(100);
    const DWORD tid = client ? g_renderTid : g_serverTid;
    HANDLE th = OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION, FALSE, tid);
    if (!th) { logf("native sampler: OpenThread failed (%lu)", GetLastError()); return 0; }
    const int mode = client ? 2 : g_feat.nativeProf;
    const float kSlowMs = 100.0f;
    logf("native sampler: mode %d, %s thread %lu, %d modules with unwind data%s", mode, client ? "CLIENT" : "server", tid, g_pdN,
         mode == 3 ? " (stall profile >= 100 ms)" : mode == 4 ? (g_jlOn ? " (only inside job-phase Lua callbacks, job_lua_diag)" : " (mode 4 needs job_lua_diag: no samples)") : "");
    timeBeginPeriod(1);
    NpProf all, slow;
    struct Pend { int n; NpFrame fr[48]; };
    std::vector<Pend> pend; pend.reserve(8192);
    LONG pendSeq = 0; uint64_t tried = 0, slowIters = 0, slowExcluded = 0, pendDropped = 0, idleSamples = 0; double slowMsSum = 0;
    int64_t lastDump = (int64_t)ms_since_start();
    NpFrame fr[48];
    uint64_t pcs[48];
    const bool ripHist = g_rhOn && !client;                // prof_rip_hist (engine_survey.h)
    for (;;) {
        Sleep(1);
        if (mode == 1 && g_astarDepth <= 0) continue;
        if (mode == 4 && !g_jlInCall) continue;            // 4: inside an outermost job-phase pcall only (job_lua_diag)
        tried++;
        if (SuspendThread(th) == (DWORD)-1) break;
        int n = 0; LONG seq = 0, inIter = 0, phNow = -1, svpA = 0;
        if ((mode != 1 || g_astarDepth > 0) && (mode != 4 || g_jlInCall)) {   // re-check now that the thread is frozen
            seq = g_iterSeq; inIter = g_inIterNow; phNow = g_phaseNow; svpA = g_svpA;
            CONTEXT ctx; ctx.ContextFlags = CONTEXT_FULL;
            if (GetThreadContext(th, &ctx)) n = np_walk_seh(&ctx, fr, 48, ripHist ? pcs : nullptr);
        }
        ResumeThread(th);
        if (mode == 3 && !pend.empty() && (seq != pendSeq || !inIter)) {   // iteration pendSeq has ended: keep it if slow
            float ms = g_iterMs[pendSeq & 1023];
            if (ms >= kSlowMs) {                           // gameplay stalls only: not loading (> 5 s, or the first minute of ticks)
                if (ms <= 5000.0f && g_phase.gameTicks > 1200) { for (const Pend& p : pend) slow.add(p.fr, p.n); slowIters++; slowMsSum += ms; }
                else slowExcluded++;
            }
            pend.clear();
        }
        if (n > 0) {
            all.add(fr, n);
            if (ripHist) rh_add(fr, pcs, n);
            if (g_spProf && inIter && !client) sp_prof_add(phNow, fr, n);
            if (g_svpOn && !client) svp_sample(fr, n, svpA);
            if (mode == 3) {
                if (!inIter) idleSamples++;
                else if (pend.size() < 8192) { pend.emplace_back(); Pend& p = pend.back(); p.n = n; memcpy(p.fr, fr, n * sizeof(NpFrame)); pendSeq = seq; }
                else pendDropped++;
            }
        }
        int64_t now = (int64_t)ms_since_start();
        if (now - lastDump < 60000) continue;
        lastDump = now;
        FILE* f = open_run_file(client ? L"native_prof_client.tsv" : L"native_prof.tsv", L"w");
        if (!f) continue;
        fprintf(f, "# t_s %.1f mode %d tried %llu; between-iteration samples %llu; slow iterations %llu (%.1f s total, >= %.0f ms; %llu excluded as loading), pending dropped %llu\n",
                now / 1000.0, mode, (unsigned long long)tried, (unsigned long long)idleSamples, (unsigned long long)slowIters, slowMsSum / 1000.0, kSlowMs,
                (unsigned long long)slowExcluded, (unsigned long long)pendDropped);
        all.dump(f, "");
        if (mode == 3) { fprintf(f, "\n"); slow.dump(f, "slow_"); }
        fclose(f);
        if (g_spProf) sp_prof_dump();
        if (ripHist) rh_dump();
    }
    return 0;
}

#include "load_prof.h"   // load_prof=N: load-time profiler (busy threads, native + Lua stacks, per-thread CPU), branch load-time
#include "start_probe.h" // start_probe=1: start-up stall probe (main-thread stacks, slow engine file / DNS calls), docs/startup_stall.md
#include "load_fixes.h"  // mod_hash_cache, canon_memo: load-time fixes (docs/load_time.md section 6), branch load-time

// ---- Lua GC diagnostics (lua_gc_census=1). lua-5.1.5.dll (TDS 0x5B4032D6) internals matched to the Lua 5.1.5 source from
//      the Ghidra decompile: atomic() = +0xBC30 (inlines remarkupvals and luaC_separateudata: a walk over EVERY userdata in
//      mainthread->next), marktmu() = +0xC960, traversetable = +0xD420, cleartable = +0xBE70, sweeplist = +0xCFC0. The stall
//      profile (run 20261117_041248) put ~42 % of all >= 100 ms server iterations inside the GC, 24 % in atomic() itself.
//      Times every atomic() (all states; server-thread ones counted apart) and, once a minute on the server thread, walks the
//      userdata list before atomic() and groups it by C++ type: payload[0] of a luabind object_rep is its instance_holder,
//      whose vtable's RTTI complete object locator names the held type. Output lua_udata_census.tsv; log lines per minute.
static const uint32_t kLuaRvaAtomic = 0xBC30;
static const uint8_t kLuaAtomicExpect[16] = { 0x48,0x89,0x5C,0x24,0x08,0x48,0x89,0x6C,0x24,0x10,0x48,0x89,0x74,0x24,0x18,0x57 };
typedef void (*lua_atomic_t)(uint64_t L);
static lua_atomic_t g_luaAtomicOrig;
static uint64_t g_gcAtomicN[2], g_gcAtomicHist[2][8]; static int64_t g_gcAtomicTicks[2], g_gcAtomicMax[2];   // [0] other, [1] server
static const double kGcHistMs[7] = { 1, 5, 20, 50, 100, 250, 500 };
static volatile LONG g_gcCensusDue;
struct UdKey { uint64_t vt; uint32_t len; bool operator==(const UdKey& o) const { return vt == o.vt && len == o.len; } };
struct UdKeyHash { size_t operator()(const UdKey& k) const { return std::hash<uint64_t>()(k.vt * 31 + k.len); } };
struct UdAgg { uint64_t n = 0, white = 0, fin = 0, bytes = 0; };
static uint64_t ud_peek(uint64_t a) { return peek_u64_seh(a); }
static void rtti_name_seh(uint64_t vt, char* out, size_t outLen) {   // MSVC x64: vt[-1] = COL; COL+0xC = TypeDescriptor RVA; +0x14 = self RVA
    out[0] = 0;
    __try {
        uint64_t col = *(uint64_t*)(vt - 8);
        if (*(uint32_t*)col != 1) return;                  // x64 COL signature
        uint64_t base = col - *(uint32_t*)(col + 0x14);
        const char* nm = (const char*)(base + *(uint32_t*)(col + 0xC) + 0x10);
        size_t i = 0; for (; i + 1 < outLen && nm[i]; i++) out[i] = nm[i];
        out[i] = 0;
    } __except (EXCEPTION_EXECUTE_HANDLER) { out[0] = 0; }
}
struct UdWalk { uint64_t total, white, fin, tmu; };
static void ud_walk_seh(uint64_t L, std::unordered_map<UdKey, UdAgg, UdKeyHash>* agg, UdWalk* w) {
    w->total = w->white = w->fin = w->tmu = 0;
    __try {
        uint64_t g = *(uint64_t*)(L + 0x20), mt = *(uint64_t*)(g + 0xB8);
        for (uint64_t u = *(uint64_t*)mt; u && w->total < 50000000; u = *(uint64_t*)u) {
            uint8_t marked = *(uint8_t*)(u + 9);
            uint32_t len = (uint32_t)*(uint64_t*)(u + 0x20);
            uint64_t vt = 0;
            if (len >= 8) { uint64_t holder = *(uint64_t*)(u + 0x28); if (holder > 0x10000 && !(holder & 7)) vt = ud_peek(holder); }
            UdAgg& a = (*agg)[UdKey{ vt, len }];
            a.n++; a.bytes += len + 0x28;
            if (marked & 3) { a.white++; w->white++; }
            if (marked & 8) { a.fin++; w->fin++; }
            w->total++;
        }
        uint64_t tmu = *(uint64_t*)(g + 0x58);              // g->tmudata: circular list of userdata awaiting __gc
        if (tmu) { uint64_t u = tmu; do { u = *(uint64_t*)u; w->tmu++; } while (u != tmu && w->tmu < 50000000); }
    } __except (EXCEPTION_EXECUTE_HANDLER) {}
}
static void gc_census(uint64_t L) {
    std::unordered_map<UdKey, UdAgg, UdKeyHash> agg; agg.reserve(4096);
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    UdWalk w; ud_walk_seh(L, &agg, &w);
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    std::vector<std::pair<UdKey, UdAgg>> v(agg.begin(), agg.end());
    std::sort(v.begin(), v.end(), [](const std::pair<UdKey, UdAgg>& a, const std::pair<UdKey, UdAgg>& b) { return a.second.n > b.second.n; });
    FILE* f = open_run_file(L"lua_udata_census.tsv", L"a");
    if (!f) return;
    fprintf(f, "# t_s %.1f  userdata %llu (white %llu, finalized %llu), tmudata %llu, walk %.1f ms, %zu types\n", ms_since_start() / 1000.0,
            (unsigned long long)w.total, (unsigned long long)w.white, (unsigned long long)w.fin, (unsigned long long)w.tmu, ticks_to_ms(q1.QuadPart - q0.QuadPart), v.size());
    fprintf(f, "count\twhite\tfinalized\tmb\tlen\tholder_vtable_rva\ttype\n");
    for (size_t i = 0; i < v.size() && i < 60; i++) {
        char nm[256]; nm[0] = 0;
        if (v[i].first.vt) rtti_name_seh(v[i].first.vt, nm, sizeof(nm));
        uint64_t rva = v[i].first.vt >= g_engBase && v[i].first.vt < g_engBase + 0x4000000 ? v[i].first.vt - g_engBase : v[i].first.vt;
        fprintf(f, "%llu\t%llu\t%llu\t%.1f\t%u\t%llX\t%s\n", (unsigned long long)v[i].second.n, (unsigned long long)v[i].second.white,
                (unsigned long long)v[i].second.fin, v[i].second.bytes / 1048576.0, v[i].first.len, (unsigned long long)rva, nm[0] ? nm : "-");
    }
    fprintf(f, "\n"); fclose(f);
    logf("Lua GC census: %llu userdata (%llu white, %llu finalized), tmudata %llu, walk %.1f ms", (unsigned long long)w.total,
         (unsigned long long)w.white, (unsigned long long)w.fin, (unsigned long long)w.tmu, ticks_to_ms(q1.QuadPart - q0.QuadPart));
}
// ---- atomic() port with prefetching userdata walks (lua_gc_prefetch=1; 2 = + dry-run verify every cycle).
//      Stock Lua 5.1.5 lgc.c atomic(), transcribed from the decompile of +0xBC30 (identical structure; global_State offsets
//      shifted by Radiant's GC-gate byte at g+0x29). Helpers are the dll's own: propagateall +CA70, reallymarkobject +CD20,
//      markmt +C7A0, cleartable +BE70, luaT_gettm +1B040. Only luaC_separateudata (inlined in the original) and marktmu
//      (+C960) are re-implemented, with the same predicate, the same list surgery and the same order, plus _mm_prefetch.
//      The walk is memory-latency bound (~80 ns per userdata, 1.6-1.8 M per cycle). Prefetch addresses come from:
//        - a creation log (post-hook on lua_newuserdata, +0x1AF0): new udata are prepended after mainthread, so the head of
//          the list at the next atomic() is exactly the creation log reversed;
//        - last cycle's walk order for the survivors.
//      Each udata gets a tag byte at +0xA and a 32-bit index at +0xC (Udata header padding: next 0, tt 8, marked 9, pad
//      0xA..0xF, metatable 0x10; nothing in Lua touches the padding). A hint is used only if the array entry it names is that
//      node, so stale or garbage padding can only cost a useless prefetch, never change a result.
//      Server global_State only (the client state's cycles take < 1 ms).
static const uint32_t kLuaRvaNewUdata = 0x1AF0, kLuaRvaPropagateAll = 0xCA70, kLuaRvaReallyMark = 0xCD20, kLuaRvaMarkMt = 0xC7A0,
                      kLuaRvaClearTable = 0xBE70, kLuaRvaGetTm = 0x1B040;
static const uint8_t kLuaNewUdataExpect[16] = { 0x48,0x89,0x5C,0x24,0x08,0x57,0x48,0x83,0xEC,0x20,0x4C,0x8B,0x41,0x20,0x48,0x8B };
typedef uint64_t (*lua_newud_t)(uint64_t L, uint64_t size);
typedef uint64_t (*lgc_propagateall_t)(uint64_t g);
typedef void (*lgc_mark_t)(uint64_t g, uint64_t o);
typedef void (*lgc_markmt_t)(uint64_t g);
typedef void (*lgc_cleartable_t)(uint64_t l);
typedef uint64_t (*lgc_gettm_t)(uint64_t mt, int ev, uint64_t ename);
static lua_newud_t g_luaNewUdOrig;
static lgc_propagateall_t g_lgcPropagateAll; static lgc_mark_t g_lgcReallyMark; static lgc_markmt_t g_lgcMarkMt;
static lgc_cleartable_t g_lgcClearTable; static lgc_gettm_t g_lgcGetTm;
static volatile uint64_t g_gcSrvG;                         // the server lua_State's global_State (set on the server thread)
static std::vector<uint64_t>* g_gcCre;                     // udata created since the last atomic(), creation order
static std::vector<uint64_t>* g_gcPrev;                    // survivors of the last walk, list order
static std::vector<uint64_t>* g_gcNext;
static std::vector<uint64_t>* g_gcTmu;                     // udata separated this cycle, insertion order
static std::vector<uint64_t>* g_gcDry;                     // verify: what the stock algorithm separates
static const uint8_t kTagCre = 0xC5, kTagWalk = 0xA7;
static const size_t kPfDist = 16;
static uint64_t g_gcPfCycles, g_gcPfVerified, g_gcPfUnverified, g_gcPfMismatch, g_gcPfHintCre, g_gcPfHintWalk, g_gcPfNoHint;
static volatile bool g_gcPfOff;
static int64_t g_gcModeTicks[2], g_gcModeMax[2]; static uint64_t g_gcModeN[2], g_gcModeHist[2][8];   // server atomic() by A/B mode (1 = port)
static inline void pf(uint64_t a) { _mm_prefetch((const char*)a, _MM_HINT_T0); }
static uint64_t g_gcSrvChanges, g_gcOverflow, g_gcReserveFail, g_gcLastTotal;
static void gc_log_head(uint64_t u) {                      // append to the head log; never throws into Lua (hints are optional)
    std::vector<uint64_t>& v = *g_gcCre;
    if (v.size() >= (1u << 26)) v.clear();                 // runaway guard (a state that never reaches atomic())
    try { v.push_back(u); } catch (...) { v.clear(); return; }
    *(uint8_t*)(u + 0xA) = kTagCre; *(uint32_t*)(u + 0xC) = (uint32_t)(v.size() - 1);
}
template <class V> static inline bool push_nogrow(V& v, uint64_t x) {   // inside atomic(): never reallocate (no throw)
    if (v.size() >= v.capacity()) return false;
    v.push_back(x); return true;
}
static uint64_t hk_lua_newud(uint64_t L, uint64_t size) {  // post-hook: log the new udata (Udata = payload - 0x28)
    uint64_t p = g_luaNewUdOrig(L, size);
    if (p && *(uint64_t*)(L + 0x20) == g_gcSrvG && g_gcCre) gc_log_head(p - 0x28);
    return p;
}
// GCTM (+0xBB20, stock): moves tmudata->next back to the head of the main list (after mainthread), makes it white, then
// calls its __gc. Finalized udata therefore sit at the head interleaved with new ones; log them in the same timeline, before
// the call (udata created inside __gc are prepended after it).
static const uint32_t kLuaRvaGctm = 0xBB20;
static const uint8_t kLuaGctmExpect[16] = { 0x48,0x89,0x6C,0x24,0x18,0x48,0x89,0x74,0x24,0x20,0x41,0x56,0x48,0x83,0xEC,0x20 };
static gen4_t g_luaGctmOrig;
static uint64_t hk_lua_gctm(uint64_t L, uint64_t b, uint64_t c, uint64_t d) {
    uint64_t g = *(uint64_t*)(L + 0x20);
    if (g == g_gcSrvG && g_gcCre) {
        uint64_t tmu = *(uint64_t*)(g + 0x58);
        if (tmu) gc_log_head(*(uint64_t*)tmu);             // the element GCTM is about to move
    }
    return g_luaGctmOrig(L, b, c, d);
}
static inline bool gc_needs_fin(uint64_t L, uint64_t g, uint64_t u) {   // stock: fasttm(L, u->metatable, TM_GC) != NULL
    uint64_t mt = *(uint64_t*)(u + 0x10);
    if (!mt || (*(uint8_t*)(mt + 0xA) & 4)) return false;  // no metatable / flags cache says "no __gc"
    return g_lgcGetTm(mt, 2, *(uint64_t*)(g + 0x140)) != 0; // luaT_gettm(mt, TM_GC, G(L)->tmname[TM_GC]) (caches absence)
}
static bool gc_dry_separate(uint64_t L, uint64_t g, uint64_t* total, uint64_t* dead) {   // verify: stock predicate, no mutation
    g_gcDry->clear(); *total = 0; *dead = 0;                // false = record overflowed (cycle not verifiable)
    bool ok = true;
    for (uint64_t u = *(uint64_t*)*(uint64_t*)(g + 0xB8); u; u = *(uint64_t*)u) {
        (*total)++;
        uint8_t m = *(uint8_t*)(u + 9);
        if (!(m & 3) || (m & 8)) continue;                 // not white, or already finalized
        if (gc_needs_fin(L, g, u)) { ok &= push_nogrow(*g_gcDry, u); *dead += *(uint64_t*)(u + 0x20) + 0x28; }
    }
    return ok;
}
static uint64_t gc_ring_len(uint64_t g) {                  // length of the circular tmudata list
    uint64_t last = *(uint64_t*)(g + 0x58), n = 0;
    if (!last) return 0;
    uint64_t u = last; do { u = *(uint64_t*)u; n++; } while (u != last && n < (1ull << 32));
    return n;
}
static bool gc_check_structure(uint64_t g, uint64_t preRing) {   // verify: the REAL lists after separation
    const std::vector<uint64_t>& prev = *g_gcPrev; const std::vector<uint64_t>& tmu = *g_gcTmu;
    size_t i = 0;                                           // main list == recorded survivors, and no white node left unfinalized
    for (uint64_t u = *(uint64_t*)*(uint64_t*)(g + 0xB8); u; u = *(uint64_t*)u, i++) {
        if (i >= prev.size() || prev[i] != u) return false;
        uint8_t m = *(uint8_t*)(u + 9);
        if ((m & 3) && !(m & 8)) return false;
    }
    if (i != prev.size()) return false;
    uint64_t last = *(uint64_t*)(g + 0x58);                 // ring == pre-existing entries followed by this cycle's, in order
    if (preRing + tmu.size() != gc_ring_len(g)) return false;
    if (tmu.empty()) return true;
    if (last != tmu.back()) return false;
    uint64_t u = last; for (uint64_t k = 0; k <= preRing; k++) u = *(uint64_t*)u;   // first of this cycle's entries
    for (size_t k = 0; k < tmu.size(); k++, u = *(uint64_t*)u) if (u != tmu[k]) return false;
    return true;
}
static uint64_t gc_separate_pf(uint64_t L, uint64_t g) {   // = luaC_separateudata(L, 0), plus prefetch
    uint64_t deadmem = 0;
    uint64_t* p = (uint64_t*)*(uint64_t*)(g + 0xB8);       // p = &g->mainthread->next (next is at offset 0)
    const std::vector<uint64_t>& cre = *g_gcCre; const std::vector<uint64_t>& prev = *g_gcPrev;
    const size_t creN = cre.size(), prevN = prev.size();
    std::vector<uint64_t>& next = *g_gcNext; next.clear();
    g_gcTmu->clear();
    uint64_t curr;
    while ((curr = *p) != 0) {
        uint8_t tag = *(uint8_t*)(curr + 0xA); uint32_t idx = *(uint32_t*)(curr + 0xC);
        if (tag == kTagCre && idx < creN && cre[idx] == curr) {   // head segment: list order = creation order reversed
            g_gcPfHintCre++;
            if (idx >= kPfDist) pf(cre[idx - kPfDist]); else if (kPfDist - idx - 1 < prevN) pf(prev[kPfDist - idx - 1]);
        } else if (tag == kTagWalk && idx < prevN && prev[idx] == curr) {   // survivors: last walk's order
            g_gcPfHintWalk++;
            if (idx + kPfDist < prevN) pf(prev[idx + kPfDist]);
        } else g_gcPfNoHint++;
        uint8_t m = *(uint8_t*)(curr + 9);
        if (!(m & 3) || (m & 8)) { p = (uint64_t*)curr; }   // not white or finalized: don't bother
        else if (!gc_needs_fin(L, g, curr)) { *(uint8_t*)(curr + 9) = m | 8; p = (uint64_t*)curr; }   // markfinalized
        else {                                              // must call its gc method: unlink, append to tmudata
            deadmem += *(uint64_t*)(curr + 0x20) + 0x28;    // sizeudata
            *(uint8_t*)(curr + 9) = m | 8;
            *p = *(uint64_t*)curr;
            uint64_t tmu = *(uint64_t*)(g + 0x58);
            if (!tmu) { *(uint64_t*)curr = curr; *(uint64_t*)(g + 0x58) = curr; }
            else { *(uint64_t*)curr = *(uint64_t*)tmu; *(uint64_t*)tmu = curr; *(uint64_t*)(g + 0x58) = curr; }
            if (!push_nogrow(*g_gcTmu, curr)) g_gcOverflow++;
            continue;                                       // p unchanged: *p is now the next node
        }
        if (push_nogrow(next, curr)) { *(uint8_t*)(curr + 0xA) = kTagWalk; *(uint32_t*)(curr + 0xC) = (uint32_t)(next.size() - 1); }
        else g_gcOverflow++;                                // stays in the list without a hint (capacity reserved up front)
    }
    std::swap(*g_gcPrev, *g_gcNext);
    g_gcCre->clear();
    return deadmem;
}
static void gc_marktmu_pf(uint64_t g) {                    // = marktmu(g): makewhite + reallymarkobject, plus prefetch
    uint64_t last = *(uint64_t*)(g + 0x58);
    if (!last) return;
    const std::vector<uint64_t>& tmu = *g_gcTmu; const size_t n = tmu.size();
    size_t k = 0;
    uint64_t u = last;
    do {
        u = *(uint64_t*)u;
        if (k < n && tmu[k] == u) { k++; if (k + kPfDist < n) pf(tmu[k + kPfDist]); }
        *(uint8_t*)(u + 9) &= 0xF8;                         // makewhite then white2gray: both white bits and black cleared
        g_lgcReallyMark(g, u);
    } while (u != *(uint64_t*)(g + 0x58));
}
static bool gc_reserve() {                                 // all capacity before the first mutation; false -> use the stock atomic()
    size_t need = std::max<size_t>((size_t)g_gcLastTotal, g_gcPrev->size() + g_gcCre->size());
    need += need / 4 + 65536;
    try {
        g_gcNext->reserve(need); g_gcTmu->reserve(need);
        if (g_feat.gcPrefetch >= 2) g_gcDry->reserve(need);
    } catch (...) { g_gcReserveFail++; return false; }
    return true;
}
static void gc_atomic_port(uint64_t L) {                   // = atomic(L)
    uint64_t g = *(uint64_t*)(L + 0x20);
    if (!gc_reserve()) { g_luaAtomicOrig(L); g_gcCre->clear(); return; }
    for (uint64_t uv = *(uint64_t*)(g + 0xE0); uv != g + 0xC0; uv = *(uint64_t*)(uv + 0x20)) {   // remarkupvals
        if (*(uint8_t*)(uv + 9) & 7) continue;              // isgray(uv)
        uint64_t v = *(uint64_t*)(uv + 0x10);
        if (*(int32_t*)(v + 8) > 3) { uint64_t o = *(uint64_t*)v; if (*(uint8_t*)(o + 9) & 3) g_lgcReallyMark(g, o); }
    }
    g_lgcPropagateAll(g);
    *(uint64_t*)(g + 0x40) = *(uint64_t*)(g + 0x50); *(uint64_t*)(g + 0x50) = 0;   // g->gray = g->weak; g->weak = NULL
    if (*(uint8_t*)(L + 9) & 3) g_lgcReallyMark(g, L);     // markobject(g, L)
    g_lgcMarkMt(g);
    g_lgcPropagateAll(g);
    *(uint64_t*)(g + 0x40) = *(uint64_t*)(g + 0x48); *(uint64_t*)(g + 0x48) = 0;   // g->gray = g->grayagain; grayagain = NULL
    g_lgcPropagateAll(g);
    const bool verify = g_feat.gcPrefetch >= 2;
    uint64_t dryTotal = 0, dryDead = 0, preRing = 0; bool dryOk = true;
    if (verify) { dryOk = gc_dry_separate(L, g, &dryTotal, &dryDead); preRing = gc_ring_len(g); }
    const uint64_t overflow0 = g_gcOverflow;
    uint64_t udsize = gc_separate_pf(L, g);
    g_gcLastTotal = g_gcPrev->size() + g_gcTmu->size();
    if (verify) {                                           // same set, same order, same size, real lists as recorded
        if (!dryOk || g_gcOverflow != overflow0) g_gcPfUnverified++;   // records truncated: cannot compare this cycle
        else {
            g_gcPfVerified++;
            bool rec = udsize == dryDead && *g_gcTmu == *g_gcDry && dryTotal == g_gcPrev->size() + g_gcTmu->size();
            bool real = rec && gc_check_structure(g, preRing);
            if (!real) {
                g_gcPfMismatch++; g_gcPfOff = true;
                logf("Lua GC prefetch VERIFY MISMATCH (port disabled): records %s, dead %llu vs %llu, separated %zu vs %zu, total %llu vs %zu+%zu, ring before %llu",
                     rec ? "ok, REAL LISTS DIFFER" : "differ", (unsigned long long)udsize, (unsigned long long)dryDead, g_gcTmu->size(), g_gcDry->size(),
                     (unsigned long long)dryTotal, g_gcPrev->size(), g_gcTmu->size(), (unsigned long long)preRing);
            }
        }
    }
    gc_marktmu_pf(g);
    udsize += g_lgcPropagateAll(g);
    g_lgcClearTable(*(uint64_t*)(g + 0x50));                // cleartable(g->weak)
    *(uint8_t*)(g + 0x28) ^= 3;                             // flip current white
    *(int32_t*)(g + 0x2C) = 0;                              // g->sweepstrgc = 0
    *(uint64_t*)(g + 0x38) = g + 0x30;                      // g->sweepgc = &g->rootgc
    *(uint64_t*)(g + 0x88) = *(uint64_t*)(g + 0x80) - udsize;   // g->estimate = g->totalbytes - udsize
    *(uint8_t*)(g + 0x2A) = 2;                              // g->gcstate = GCSsweepstring
    g_gcPfCycles++;
}
static void hk_lua_atomic(uint64_t L) {
    int s = GetCurrentThreadId() == g_serverTid ? 1 : 0;
    const uint64_t G = *(uint64_t*)(L + 0x20);
    if (s && G != g_gcSrvG) {                               // (re)adopt the server state, e.g. after a reload: drop all hints
        g_gcSrvG = G; g_gcSrvChanges++;
        if (g_gcCre) { g_gcCre->clear(); g_gcPrev->clear(); g_gcNext->clear(); g_gcTmu->clear(); g_gcLastTotal = 0; }
        if (g_gcSrvChanges <= 20) logf("Lua GC: server global_State %p adopted (#%llu)", (void*)G, (unsigned long long)g_gcSrvChanges);
    }
    if (s && g_gcCensusDue) { g_gcCensusDue = 0; gc_census(L); }
    bool port = s && g_feat.gcPrefetch && !g_gcPfOff && G == g_gcSrvG && !(g_feat.abSeconds && g_feat.abGc && !g_abMode);
    LARGE_INTEGER q0; QueryPerformanceCounter(&q0);
    if (port) gc_atomic_port(L);
    else { g_luaAtomicOrig(L); if (g_gcCre && G == g_gcSrvG) g_gcCre->clear(); }   // keep the log per cycle (any thread)
    LARGE_INTEGER q1; QueryPerformanceCounter(&q1);
    int64_t dt = q1.QuadPart - q0.QuadPart; double ms = ticks_to_ms(dt);
    int b = 0; while (b < 7 && ms >= kGcHistMs[b]) b++;
    InterlockedIncrement64((volatile LONG64*)&g_gcAtomicN[s]); InterlockedAdd64(&g_gcAtomicTicks[s], dt); InterlockedIncrement64((volatile LONG64*)&g_gcAtomicHist[s][b]);
    if (dt > g_gcAtomicMax[s]) g_gcAtomicMax[s] = dt;
    if (s && g_feat.gcPrefetch) { int m = port ? 1 : 0; g_gcModeN[m]++; g_gcModeTicks[m] += dt; g_gcModeHist[m][b]++; if (dt > g_gcModeMax[m]) g_gcModeMax[m] = dt; }
}
static void gc_log() {
    for (int s = 1; s >= 0; s--)
        logf("Lua GC atomic() [%s]: %llu cycles, %.1f ms total, max %.1f ms; <1 %llu <5 %llu <20 %llu <50 %llu <100 %llu <250 %llu <500 %llu >=500 %llu",
             s ? "server" : "other", (unsigned long long)g_gcAtomicN[s], ticks_to_ms(g_gcAtomicTicks[s]), ticks_to_ms(g_gcAtomicMax[s]),
             (unsigned long long)g_gcAtomicHist[s][0], (unsigned long long)g_gcAtomicHist[s][1], (unsigned long long)g_gcAtomicHist[s][2],
             (unsigned long long)g_gcAtomicHist[s][3], (unsigned long long)g_gcAtomicHist[s][4], (unsigned long long)g_gcAtomicHist[s][5],
             (unsigned long long)g_gcAtomicHist[s][6], (unsigned long long)g_gcAtomicHist[s][7]);
}

// ---- NaN tripwire (nan_trip=1). Run 20261117_060054 crashed on the client assert render_mob.cpp:108
//      (`_current.position == _current.position`) after a hearthling's server position became NaN. Every entity transform
//      change, server and client, ends in the store's Boxed<Transform,5> change notifier 0x37FF20(store, box, &value):
//      Set (0x4EB130 -> call 0x4EB187) and Modify (0x4F25B0 -> call 0x4F25FE, used by Mob::MoveTo 0xACBBC0). Value layout:
//      position = 3 doubles at +0, rotation (quaternion) at +0x18. A NaN or absurd (|x| > 1e8) position is logged with the
//      writing thread, the Lua stack of the thread's current Lua state and the native stack (module+RVA). First 20 events.
static const Site kSiteTransformChanged = { 0x37FF20, {0x4C,0x8B,0xDC,0x49,0x89,0x5B,0x10,0x49,0x89,0x6B,0x18,0x49,0x89,0x73,0x20,0x57}, 7, "Store::OnBoxedChanged<Transform>" };
static gen4_t g_transformChangedOrig;
static volatile LONG g_nanEvents, g_nanLogged; static volatile LONG64 g_transformWrites, g_nanGuarded, g_nanUnguarded, g_nanParked;
// nan_guard: the server's last valid position per transform box (server thread only). A NaN/inf write is replaced in
// place (the box value, before any trace sees it) with that position; the client then never receives the NaN, so its
// fatal render_mob.cpp:108 assertion cannot fire. Only the error case changes; valid writes are untouched.
struct LastPos { double x, y, z; };
static std::unordered_map<uint64_t, LastPos>* g_lastPos;
static void nan_native_stack(char* out, size_t outLen) {
    void* fr[40]; USHORT n = CaptureStackBackTrace(1, 40, fr, nullptr);
    size_t pos = 0; out[0] = 0;
    for (USHORT i = 0; i < n && pos + 64 < outLen; i++) {
        HMODULE m = nullptr; char name[MAX_PATH] = "?";
        if (GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCSTR)fr[i], &m) && m) {
            GetModuleFileNameA(m, name, sizeof(name));
            const char* sl = strrchr(name, '\\'); const char* bn = sl ? sl + 1 : name;
            pos += _snprintf_s(out + pos, outLen - pos, _TRUNCATE, "%s%s+%llX", i ? " < " : "", bn, (unsigned long long)((uint8_t*)fr[i] - (uint8_t*)m));
        } else pos += _snprintf_s(out + pos, outLen - pos, _TRUNCATE, "%s%p", i ? " < " : "", fr[i]);
    }
}
static uint64_t hk_transform_changed(uint64_t store, uint64_t box, uint64_t value, uint64_t d) {
    InterlockedIncrement64(&g_transformWrites);
    double* p = (double*)value;
    if (g_feat.nanSelfTest && GetCurrentThreadId() == g_serverTid) {   // one deliberate NaN on the server (after warm-up)
        static long long serverWrites;
        if (++serverWrites == 100000) { p[0] = p[1] = p[2] = std::numeric_limits<double>::quiet_NaN(); logf("NAN SELFTEST: injected NaN into transform box %p", (void*)box); }
    }
    bool nan = p[0] != p[0] || p[1] != p[1] || p[2] != p[2];
    // Deliberate "park it far away" positions: the client's ore highlight (terrain_highlight_service.lua:20/114) moves its
    // hidden entity to Point3(MAX_INT32 x3). A coordinate exactly at an int32 limit, with the others at an int32 limit or
    // sane, is that idiom - counted, not logged, never guarded (run 20261117_071550: all 7 events were this).
    auto lim = [](double v) { return v == 2147483647.0 || v == -2147483647.0 || v == -2147483648.0; };
    auto lim_or_sane = [&](double v) { return lim(v) || fabs(v) <= 1e8; };
    const bool parked = !nan && (lim(p[0]) || lim(p[1]) || lim(p[2])) && lim_or_sane(p[0]) && lim_or_sane(p[1]) && lim_or_sane(p[2]);
    bool wild = !nan && !parked && (fabs(p[0]) > 1e8 || fabs(p[1]) > 1e8 || fabs(p[2]) > 1e8);
    // The guard acts only on NaN and infinity (the crash case: render_mob.cpp:108 asserts position == position, and
    // inf arithmetic turns into NaN). A finite absurd position is logged but left alone - it could be some mod's own idiom.
    const bool inf = !nan && (isinf(p[0]) || isinf(p[1]) || isinf(p[2]));
    if (parked) InterlockedIncrement64(&g_nanParked);
    const bool server = GetCurrentThreadId() == g_serverTid;
    double bad[3] = { p[0], p[1], p[2] };
    bool guarded = false;
    if (server && g_lastPos) {
        if (!nan && !wild && !parked) (*g_lastPos)[box] = LastPos{ p[0], p[1], p[2] };
        else if ((nan || inf) && g_feat.nanGuard) {
            auto it = g_lastPos->find(box);
            if (it != g_lastPos->end()) { p[0] = it->second.x; p[1] = it->second.y; p[2] = it->second.z; guarded = true; InterlockedIncrement64(&g_nanGuarded); }
            else InterlockedIncrement64(&g_nanUnguarded);
        }
    }
    if ((nan || wild) && InterlockedIncrement(&g_nanEvents) <= 20) {
        DWORD tid = GetCurrentThreadId();
        const char* who = tid == g_serverTid ? "SERVER" : "client/other";
        char lua[2400] = "(no recent Lua state on this thread)";
        TlsState& t = t_state;
        if (t.curL && p_lua_getstack && p_lua_getinfo) lua_traceback_seh(t.curL, lua, sizeof(lua), 16);
        char nat[2400]; nan_native_stack(nat, sizeof(nat));
        logf("NAN TRIP #%ld (%s thread %lu): transform box %p position (%g, %g, %g)%s%s", g_nanEvents, who, tid, (void*)box, bad[0], bad[1], bad[2],
             nan ? " NaN" : " WILD", guarded ? " -> GUARDED (restored last valid position)" : "");
        logf("NAN TRIP lua: %s", lua);
        logf("NAN TRIP native: %s", nat);
        InterlockedIncrement(&g_nanLogged);
    }
    return g_transformChangedOrig(store, box, value, d);
}

// Source-built lua-5.1.5.dll (hook\lua51): the dll times its own atomic() per global_State (src\lradiant_stats.c) and
// exports the counters; same measure as the binary atomic() hook on the original dll, so runs compare directly.
struct SrcGcSlot { const void* g; unsigned long tid, closed; unsigned long long n, ticks, maxticks, hist[8];
                   // version 2: pauses per kind (0 atomic, 1 young collection, 2 sweep-to-old, 3 enter gen) + gen state
                   unsigned long long kn[4], kticks[4], kmax[4], khist[4][8]; unsigned gckind, pad;
                   unsigned long long totalbytes, genbase, genpromoted;
                   // version 3: young-collection breakdown
                   unsigned long long yph[6], yswept, yfreed, ytrig_idle, ytrig_alloc, ytouched, ytouchedslots, ythreads, ycards,
                                      yregtouched, yyoungbytes;
                   // version 4: slot-precise registry barrier (collections that re-marked the hash part, slots re-marked)
                   unsigned long long yreghash, yregslots;
                   // (version 4) finalizers: waiting now / most seen (at young collections), run in total, ticks in gen slices
                   unsigned long long ytmupending, ytmumax, yfinalized, yfinticks;
                   unsigned long long yregresizes;      // registry resizes in minor mode
                   // version 5: the player's switch (lua_gc_mode.h): the largest heap seen at a pause, gen mode entered / left
                   unsigned long long peakbytes, genenter, genleave; };
struct SrcGcSlotV4 { const void* g; unsigned long tid, closed; unsigned long long n, ticks, maxticks, hist[8];
                     unsigned long long kn[4], kticks[4], kmax[4], khist[4][8]; unsigned gckind, pad;
                     unsigned long long totalbytes, genbase, genpromoted;
                     unsigned long long yph[6], yswept, yfreed, ytrig_idle, ytrig_alloc, ytouched, ytouchedslots, ythreads, ycards,
                                        yregtouched, yyoungbytes;
                     unsigned long long yreghash, yregslots, ytmupending, ytmumax, yfinalized, yfinticks, yregresizes; };
struct SrcGcSlotV3 { const void* g; unsigned long tid, closed; unsigned long long n, ticks, maxticks, hist[8];
                     unsigned long long kn[4], kticks[4], kmax[4], khist[4][8]; unsigned gckind, pad;
                     unsigned long long totalbytes, genbase, genpromoted;
                     unsigned long long yph[6], yswept, yfreed, ytrig_idle, ytrig_alloc, ytouched, ytouchedslots, ythreads, ycards,
                                        yregtouched, yyoungbytes; };
struct SrcGcSlotV2 { const void* g; unsigned long tid, closed; unsigned long long n, ticks, maxticks, hist[8];
                     unsigned long long kn[4], kticks[4], kmax[4], khist[4][8]; unsigned gckind, pad;
                     unsigned long long totalbytes, genbase, genpromoted; };
struct SrcGcStatsV1 { unsigned version, flags; long long qpf; unsigned long long dropped; };
struct SrcGcSlotV1 { const void* g; unsigned long tid, closed; unsigned long long n, ticks, maxticks, hist[8]; };
struct SrcGcStats { unsigned version, flags; long long qpf; unsigned long long dropped; SrcGcSlot slot[16]; };
typedef const SrcGcStats* (*src_gcstats_t)();
static src_gcstats_t g_srcGcStats;
// slot i of any version: older slots are shorter, so they are indexed with their own layout (only the fields of that
// version may be read)
static const SrcGcSlot* src_gc_slot(const SrcGcStats* s, int i) {
    const uint8_t* b = (const uint8_t*)s + sizeof(SrcGcStatsV1);
    return s->version >= 5 ? &s->slot[i]
         : s->version == 4 ? (const SrcGcSlot*)(b + i * sizeof(SrcGcSlotV4))
         : s->version == 3 ? (const SrcGcSlot*)(b + i * sizeof(SrcGcSlotV3))
         : s->version == 2 ? (const SrcGcSlot*)(b + i * sizeof(SrcGcSlotV2))
                           : (const SrcGcSlot*)(b + i * sizeof(SrcGcSlotV1));
}
static_assert(offsetof(SrcGcStats, slot) == sizeof(SrcGcStatsV1), "the slots follow the v1 header");
static_assert(offsetof(SrcGcSlot, peakbytes) == sizeof(SrcGcSlotV4), "version 5 appends to version 4");
static void src_gc_log() {
    const SrcGcStats* s = g_srcGcStats();
    if (!s->qpf) return;
    for (int i = 0; i < 16; i++) {
        const SrcGcSlot& z = *src_gc_slot(s, i);
        if (!z.g || z.closed || !z.n) continue;
        char who[48];
        if (z.tid == g_serverTid) strcpy_s(who, "server"); else sprintf_s(who, "thread %lu", z.tid);
        logf("Lua GC atomic() %s, SOURCE BUILD (prefetch %s%s): %llu cycles, avg %.1f ms, max %.1f ms; <1 %llu <5 %llu <20 %llu <50 %llu <100 %llu <250 %llu <500 %llu >=500 %llu",
             who, (s->flags & 1) ? "on" : "off", (s->flags & 2) ? ", gen-capable" : "", z.n, z.ticks * 1000.0 / s->qpf / z.n, z.maxticks * 1000.0 / s->qpf,
             z.hist[0], z.hist[1], z.hist[2], z.hist[3], z.hist[4], z.hist[5], z.hist[6], z.hist[7]);
        if (s->version >= 2 && (z.kn[1] || z.kn[2] || z.kn[3])) {
            static const char* kname[4] = { "major/incremental atomic", "YOUNG collection", "sweep-to-old (major->minor)", "enter gen mode" };
            for (int k = 0; k < 4; k++) {
                if (!z.kn[k]) continue;
                logf("Lua GC %s gen: %s: %llu, avg %.2f ms, max %.1f ms; <1 %llu <5 %llu <20 %llu <50 %llu <100 %llu <250 %llu <500 %llu >=500 %llu",
                     who, kname[k], z.kn[k], z.kticks[k] * 1000.0 / s->qpf / z.kn[k], z.kmax[k] * 1000.0 / s->qpf,
                     z.khist[k][0], z.khist[k][1], z.khist[k][2], z.khist[k][3], z.khist[k][4], z.khist[k][5], z.khist[k][6], z.khist[k][7]);
            }
            logf("Lua GC %s gen state: mode %s, heap %.0f MB, base %.0f MB, promoted since last major %.0f MB", who,
                 z.gckind == 1 ? "minor" : z.gckind == 2 ? "MAJOR cycle" : "incremental", z.totalbytes / 1048576.0, z.genbase / 1048576.0,
                 z.genpromoted / 1048576.0);
            if (s->version >= 3 && z.kn[1]) {
                double nq = (double)z.kn[1], f = 1000.0 / s->qpf;
                logf("Lua GC %s young breakdown (avg per collection): markold %.2f ms, mark (roots+grayagain) %.2f ms, separate+tmu %.2f ms, "
                     "sweep A %.2f ms, sweep userdata %.2f ms, rest %.2f ms; swept %.0f objects, freed %.0f; young %.1f MB; "
                     "re-traversed %.0f tables / %.0f slots, %.0f threads, %.0f registry cards, registry fully touched in %.0f%%; "
                     "triggers idle %llu, allocation %llu", who,
                     z.yph[0] * f / nq, z.yph[1] * f / nq, z.yph[2] * f / nq, z.yph[3] * f / nq, z.yph[4] * f / nq, z.yph[5] * f / nq,
                     z.yswept / nq, z.yfreed / nq, z.yyoungbytes / nq / 1048576.0, z.ytouched / nq, z.ytouchedslots / nq, z.ythreads / nq,
                     z.ycards / nq, 100.0 * z.yregtouched / nq, z.ytrig_idle, z.ytrig_alloc);
                if (s->version >= 4) {
                    logf("Lua GC %s registry (slot-precise barrier): %.0f slots re-marked per collection, hash part re-marked in %.0f%%, "
                         "%llu registry resizes in minor mode", who, z.yregslots / nq, 100.0 * z.yreghash / nq, z.yregresizes);
                    logf("Lua GC %s finalizers: %llu waiting at the latest young collection (most %llu), %llu run in gen-mode "
                         "slices, %.1f s there (%.2f us each)", who, z.ytmupending, z.ytmumax, z.yfinalized,
                         z.yfinticks / (double)s->qpf, z.yfinalized ? z.yfinticks * 1e6 / s->qpf / z.yfinalized : 0.0);
                }
            }
        }
        if (s->version >= 5 && (z.genenter || z.genleave))   // lua_gc_mode.h: the player's switch
            logf("Lua GC %s generational switch: entered gen mode %llu times, left %llu; heap peak %.0f MB, now %.0f MB", who,
                 z.genenter, z.genleave, z.peakbytes / 1048576.0, z.totalbytes / 1048576.0);
    }
}

// lua_gc_mode.h: the player's "Lua garbage collector" (Settings, System tab): Standard = the incremental collector (the
// default; the dll is never called), Generational = our dll's generational collector, given to it every 10 s while a
// game runs (snapshot thread, lgc_tick) and taken back at once when the player picks Standard (.../luagc/0).
#include "lua_gc_mode.h"
typedef int (*lgc_setmode_t)(int);
static lgc_setmode_t g_lgcSetMode;          // radiant_gc_setmode of a source-built dll with the generational collector; null: Standard only
static volatile LONG g_lgcChoice;           // 1 = Generational chosen
static char g_lgcSrc = 's';                 // who decides: 'f' features.ini, 'b' a benchmark run, 's' the Settings (the page may change it)
static int g_lgcMode;                       // what the dll was last told (0 / 1)
static uint64_t g_lgcTicksBefore;           // game ticks at the previous 10-s check
static int64_t g_lgcOnMs, g_lgcOnSince;     // time the dll was told Generational (summary.txt lua_gc_gen_on_s)
static SRWLOCK g_lgcLock = SRWLOCK_INIT;    // the page's request (UI thread) vs the snapshot thread
static void lgc_apply(int mode, const char* why) {   // caller holds g_lgcLock
    if (!g_lgcSetMode) return;
    if (mode && !g_cgcGenSeen) {   // the client GC pacing stands aside first, so the client loop steps (and switches) next frame
        InterlockedExchange(&g_cgcGenSeen, 1);
        if (g_cgcOn) logf("client_gc_idle_pause / client_gc_debt_cap_kb: stand aside for the rest of this session (Generational chosen)");
    }
    const int prev = g_lgcSetMode(mode);
    if (mode && !g_lgcMode) g_lgcOnSince = (int64_t)ms_since_start();
    if (!mode && g_lgcMode) g_lgcOnMs += (int64_t)ms_since_start() - g_lgcOnSince;
    if (prev != mode || g_lgcMode != mode)
        logf("Lua garbage collector: %s (%s)", mode ? "GENERATIONAL - each Lua state switches at its next GC step" :
             "Standard - each Lua state leaves generational mode at its next GC step", why);
    g_lgcMode = mode;
}
static void lgc_tick() {                    // snapshot thread, every 10 s
    if (!g_lgcSetMode) return;
    if (!g_phaseOrig[PH_ITER]) {            // no game-tick counter (features.ini phases=0): the gate cannot tell a game runs
        static bool told;
        if (g_lgcChoice && !told) { told = true; logf("Lua garbage collector: Generational chosen, but the game-tick counter is off (features.ini phases=0) - stays Standard"); }
        return;
    }
    const uint64_t now = g_phase.gameTicks;  // (torn read harmless: aligned 64-bit)
    AcquireSRWLockExclusive(&g_lgcLock);
    const int act = lgcm::gate(g_lgcChoice != 0, now, g_lgcTicksBefore);
    if (act == 1) lgc_apply(1, "a game runs");
    else if (act == 0 && g_lgcMode) lgc_apply(0, "Standard chosen");
    g_lgcTicksBefore = now;
    ReleaseSRWLockExclusive(&g_lgcLock);
}
static void luagc_cmd(const char* tail, size_t n, char* r, size_t cap) {   // brand.h GET .../luagc[/0|/1] (the Settings page)
    const int c = lgcm::parse_cmd(tail, n);
    if (c == -2) { snprintf(r, cap, "bad"); return; }
    AcquireSRWLockExclusive(&g_lgcLock);
    if (c >= 0 && g_lgcSetMode && lgcm::settable(g_lgcSrc)) {
        if (c != (int)g_lgcChoice)
            logf("Lua garbage collector: the Settings page chose %s", c ? "Generational (on within 10 s while a game runs)" : "Standard");
        g_lgcChoice = c;
        if (!c && g_lgcMode) lgc_apply(0, "Standard chosen in the Settings");
    }
    lgcm::reply(g_lgcSetMode != nullptr, g_lgcSrc, g_lgcChoice != 0, r, cap);
    ReleaseSRWLockExclusive(&g_lgcLock);
}
// summary.txt rows (next to item 17's gc_atomic_* rows): the choice, how long the dll ran Generational, then for the server's
// Lua states (summed) and the largest other state (the client's): pauses since the start by kind - young collections,
// atomic()s (incremental cycles and gen-mode majors), sweep-to-old steps - the longest pause of any kind, the heap peak (at
// a pause), the heap now and the switch counts. 0 with the original dll or a dll older than radiant_gcstats version 5.
static void lgc_summary(FILE* f) {
    int64_t onMs;
    AcquireSRWLockShared(&g_lgcLock);
    onMs = g_lgcOnMs + (g_lgcMode ? (int64_t)ms_since_start() - g_lgcOnSince : 0);
    fprintf(f, "lua_gc_gen_available\t%d\nlua_gc_gen_choice\t%d\nlua_gc_gen_source\t%c\nlua_gc_gen_mode_now\t%d\nlua_gc_gen_on_s\t%.0f\n",
            g_lgcSetMode ? 1 : 0, g_lgcChoice ? 1 : 0, g_lgcSrc, g_lgcMode, onMs / 1000.0);
    ReleaseSRWLockShared(&g_lgcLock);
    struct Agg { unsigned long long young, youngTicks, youngMax, atomics, atomicMax, s2o, s2oMax, pauseMax, peak, now, enter, leave; };
    Agg srv = {}, cli = {};
    const SrcGcStats* s = g_srcGcStats ? g_srcGcStats() : nullptr;
    auto add = [](Agg& a, const SrcGcSlot& z) {
        a.young += z.kn[1]; a.youngTicks += z.kticks[1]; a.youngMax = (std::max)(a.youngMax, z.kmax[1]);
        a.atomics += z.kn[0]; a.atomicMax = (std::max)(a.atomicMax, z.kmax[0]);
        a.s2o += z.kn[2]; a.s2oMax = (std::max)(a.s2oMax, z.kmax[2]);
        a.pauseMax = (std::max)(a.pauseMax, z.maxticks); a.peak = (std::max)(a.peak, z.peakbytes);
        if (!z.closed) a.now += z.totalbytes;
        a.enter += z.genenter; a.leave += z.genleave;
    };
    if (s && s->version >= 5 && s->qpf) {
        const SrcGcSlot* other = nullptr;
        for (int i = 0; i < 16; i++) {
            const SrcGcSlot& z = *src_gc_slot(s, i);
            if (!z.g || !z.n) continue;
            if (z.tid == g_serverTid) add(srv, z);
            else if (!other || z.peakbytes > other->peakbytes) other = &z;
        }
        if (other) add(cli, *other);
    }
    const double ms = s && s->qpf ? 1000.0 / s->qpf : 0.0;
    const Agg* aggs[2] = { &srv, &cli };
    const char* names[2] = { "server", "client" };
    for (int k = 0; k < 2; k++) {
        const Agg& a = *aggs[k]; const char* w = names[k];
        fprintf(f, "lua_gc_gen_%s_young\t%llu\nlua_gc_gen_%s_young_ms_avg\t%.2f\nlua_gc_gen_%s_young_ms_max\t%.1f\n", w, a.young, w,
                a.young ? a.youngTicks * ms / a.young : 0.0, w, a.youngMax * ms);
        fprintf(f, "lua_gc_gen_%s_atomics\t%llu\nlua_gc_gen_%s_atomic_ms_max\t%.1f\nlua_gc_gen_%s_sweep2old_steps\t%llu\n"
                   "lua_gc_gen_%s_sweep2old_ms_max\t%.2f\nlua_gc_gen_%s_pause_ms_max\t%.1f\n",
                w, a.atomics, w, a.atomicMax * ms, w, a.s2o, w, a.s2oMax * ms, w, a.pauseMax * ms);
        fprintf(f, "lua_gc_gen_%s_heap_peak_mb\t%.0f\nlua_gc_gen_%s_heap_now_mb\t%.0f\nlua_gc_gen_%s_entered\t%llu\nlua_gc_gen_%s_left\t%llu\n",
                w, a.peak / 1048576.0, w, a.now / 1048576.0, w, a.enter, w, a.leave);
    }
}

// Item 21: atomic() by phase (source-built lua dll, export radiant_gcphases = lua51 src\lradiant_stats.c RadiantGCPhaseSlot,
// version 1; RadiantGCStats is at version 5 since the generational switch). Logged with the 60 s GC line; summary.txt gc_atomic_phase_* / gc_sepsweep_*
// rows (0 with the original dll or an older source build).
struct SrcGcPhSlot { const void* g; unsigned long tid, closed; unsigned long long n, ticks, ph[10], phmax[10], udwalked, sepatomic, sepsweep,
                     weaktables, weakslots, gathreads, gatables, cardslots, pins, pinswhite, sepcycles, fb_off, fb_lazy, fb_pins,
                     verifycycles, verifymismatch, verifyunpinned, anomalies; };
struct SrcGcPhases { unsigned version, flags; long long qpf; unsigned long long dropped; SrcGcPhSlot slot[16]; };
typedef const SrcGcPhases* (*src_gcphases_t)();
static src_gcphases_t g_srcGcPhases;
static const char* const kGcPhNames[10] = { "remarkupvals", "propagate", "weak", "grayagain", "separateudata", "marktmu",
                                            "propagate_after", "pins", "cleartable", "rest" };
static bool gcph_server(SrcGcPhSlot& z, long long& qpf) {   // the server state's slots summed (phmax: the largest)
    memset(&z, 0, sizeof(z)); qpf = 0;
    const SrcGcPhases* s = g_srcGcPhases ? g_srcGcPhases() : nullptr;
    if (!s || !s->qpf) return false;
    qpf = s->qpf;
    bool any = false;
    for (int i = 0; i < 16; i++) {
        const SrcGcPhSlot& a = s->slot[i];
        if (!a.g || a.closed || a.tid != g_serverTid || !a.n) continue;
        any = true;
        z.n += a.n; z.ticks += a.ticks;
        for (int k = 0; k < 10; k++) { z.ph[k] += a.ph[k]; if (a.phmax[k] > z.phmax[k]) z.phmax[k] = a.phmax[k]; }
        z.udwalked += a.udwalked; z.sepatomic += a.sepatomic; z.sepsweep += a.sepsweep; z.weaktables += a.weaktables; z.weakslots += a.weakslots;
        z.gathreads += a.gathreads; z.gatables += a.gatables; z.cardslots += a.cardslots; z.pins += a.pins; z.pinswhite += a.pinswhite;
        z.sepcycles += a.sepcycles; z.fb_off += a.fb_off; z.fb_lazy += a.fb_lazy; z.fb_pins += a.fb_pins; z.verifycycles += a.verifycycles;
        z.verifymismatch += a.verifymismatch; z.verifyunpinned += a.verifyunpinned; z.anomalies += a.anomalies;
    }
    return any;
}
static void gcph_log() {
    SrcGcPhSlot z; long long qpf;
    if (!gcph_server(z, qpf)) return;
    const double f = 1000.0 / qpf, n = (double)z.n;
    double other = (double)z.ticks; for (int k = 0; k < 9; k++) other -= (double)z.ph[k];
    logf("Lua GC atomic() server by phase (avg ms of %llu): remarkupvals+cards %.2f, propagate %.2f, weak %.2f, grayagain %.2f, "
         "separateudata %.2f, marktmu %.2f, propagate after %.2f, pins %.2f, cleartable %.2f, other %.2f; per atomic: %.0f udata walked, "
         "%.0f separated (+ %.0f in the sweep), %.0f weak tables / %.0f slots, %.0f threads + %.0f other in grayagain, %.0f card slots",
         z.n, z.ph[0] * f / n, z.ph[1] * f / n, z.ph[2] * f / n, z.ph[3] * f / n, z.ph[4] * f / n, z.ph[5] * f / n, z.ph[6] * f / n,
         z.ph[7] * f / n, z.ph[8] * f / n, other * f / n, z.udwalked / n, z.sepatomic / n, z.sepsweep / n, z.weaktables / n, z.weakslots / n,
         z.gathreads / n, z.gatables / n, z.cardslots / n);
    if (z.sepcycles || z.fb_lazy || z.fb_pins || z.verifycycles)
        logf("Lua GC sepsweep: %llu cycles separated in the sweep, classic %llu (off) / %llu (lazy save GC) / %llu (pins incomplete); "
             "pins %.0f per atomic, %llu still white; verify %llu sweeps, %llu MISMATCHES, %llu unpinned; anomalies %llu",
             z.sepcycles, z.fb_off, z.fb_lazy, z.fb_pins, z.pins / n, z.pinswhite, z.verifycycles, z.verifymismatch, z.verifyunpinned, z.anomalies);
}
static void gcph_summary(FILE* f) {                       // summary.txt rows, next to item 17's gc_atomic_* rows
    SrcGcPhSlot z; long long qpf;
    gcph_server(z, qpf);
    const double ms = qpf ? 1000.0 / qpf : 0.0, n = z.n ? (double)z.n : 1.0;
    double other = (double)z.ticks; for (int k = 0; k < 9; k++) other -= (double)z.ph[k];
    fprintf(f, "gc_atomic_phase_atomics\t%llu\ngc_atomic_phase_total_ms_avg\t%.2f\n", z.n, z.ticks * ms / n);
    for (int k = 0; k < 9; k++) fprintf(f, "gc_atomic_phase_%s_ms_avg\t%.2f\n", kGcPhNames[k], z.ph[k] * ms / n);
    fprintf(f, "gc_atomic_phase_other_ms_avg\t%.2f\n", z.n ? other * ms / n : 0.0);
    fprintf(f, "gc_atomic_phase_separateudata_ms_max\t%.2f\ngc_atomic_phase_marktmu_ms_max\t%.2f\n", z.phmax[4] * ms, z.phmax[5] * ms);
    fprintf(f, "gc_atomic_phase_udata_walked_avg\t%.0f\ngc_atomic_phase_separated_avg\t%.0f\ngc_sweep_separated_avg\t%.0f\n"
               "gc_atomic_phase_weak_tables_avg\t%.0f\ngc_atomic_phase_weak_slots_avg\t%.0f\ngc_atomic_phase_grayagain_threads_avg\t%.0f\n"
               "gc_atomic_phase_grayagain_other_avg\t%.0f\ngc_atomic_phase_card_slots_avg\t%.0f\n",
            z.udwalked / n, z.sepatomic / n, z.sepsweep / n, z.weaktables / n, z.weakslots / n, z.gathreads / n, z.gatables / n, z.cardslots / n);
    fprintf(f, "gc_sepsweep_cycles\t%llu\ngc_sepsweep_classic_off\t%llu\ngc_sepsweep_classic_lazy\t%llu\ngc_sepsweep_classic_pins\t%llu\n"
               "gc_sepsweep_pins_avg\t%.0f\ngc_sepsweep_pins_white\t%llu\ngc_sepsweep_verify_sweeps\t%llu\ngc_sepsweep_verify_mismatches\t%llu\n"
               "gc_sepsweep_verify_unpinned\t%llu\ngc_sepsweep_anomalies\t%llu\n",
            z.sepcycles, z.fb_off, z.fb_lazy, z.fb_pins, z.pins / n, z.pinswhite, z.verifycycles, z.verifymismatch, z.verifyunpinned, z.anomalies);
}

// GC step probe (lua_gc_stepprobe; source-built lua dll, export radiant_gcsteps = lua51 src\lradiant_stats.c RadiantGCStepSlot,
// version 1): the incremental GC steps between the atomic() pauses, timed by caller (0 allocation-driven inside Lua code, 1 the
// engine's idle-time loop) and collector state (pause, propagate without atomic(), sweepstring, sweep, finalize), plus the
// objects they freed and a 1-in-16 timing sample of the frees: how much of the sweep a worker thread could take. Measurement
// only. hook.log: a cumulative line every 60 s (diff two lines for a window); summary.txt gc_step_* rows (whole run).
struct SrcGcStSlot { const void* g; unsigned long tid, closed; unsigned long long calls[2], ticks[2][5], atomicticks[2], freed[7],
                     sampn, sampticks, emptyn, emptyticks; };
struct SrcGcSteps { unsigned version, nstates; long long qpf; unsigned long long dropped; SrcGcStSlot slot[16]; };
typedef const SrcGcSteps* (*src_gcsteps_t)();
static src_gcsteps_t g_srcGcSteps;
static const char* const kGcStNames[5] = { "pause", "propagate", "sweepstring", "sweep", "finalize" };
static const char* const kGcStTypes[7] = { "string", "table", "function", "userdata", "thread", "proto", "upval" };
static bool gcst_server(SrcGcStSlot& z, long long& qpf, bool client = false) {   // the server state's slots summed (client: the others)
    memset(&z, 0, sizeof(z)); qpf = 0;
    const SrcGcSteps* s = g_srcGcSteps ? g_srcGcSteps() : nullptr;
    if (!s || !s->qpf) return false;
    qpf = s->qpf;
    bool any = false;
    for (int i = 0; i < 16; i++) {
        const SrcGcStSlot& a = s->slot[i];
        if (!a.g || a.closed || (client ? (!g_serverTid || a.tid == g_serverTid) : a.tid != g_serverTid)) continue;
        any = true;
        for (int c = 0; c < 2; c++) {
            z.calls[c] += a.calls[c]; z.atomicticks[c] += a.atomicticks[c];
            for (int k = 0; k < 5; k++) z.ticks[c][k] += a.ticks[c][k];
        }
        for (int k = 0; k < 7; k++) z.freed[k] += a.freed[k];
        z.sampn += a.sampn; z.sampticks += a.sampticks; z.emptyn += a.emptyn; z.emptyticks += a.emptyticks;
    }
    return any;
}
static double gcst_free_ns(const SrcGcStSlot& z, long long qpf) {   // one free, the timer's own cost taken out (>= 0)
    if (!z.sampn || !qpf) return 0.0;
    const double timer = z.emptyn ? (double)z.emptyticks / z.emptyn : 0.0;
    const double t = (double)z.sampticks / z.sampn - timer;
    return t > 0 ? t * 1e9 / qpf : 0.0;
}
static void gcst_log() {
    SrcGcStSlot z; long long qpf;
    if (!gcst_server(z, qpf)) return;
    const double f = 1000.0 / qpf;
    unsigned long long freed = 0; for (int k = 0; k < 7; k++) freed += z.freed[k];
    logf("Lua GC steps server (cumulative ms, game tick %llu): alloc %llu calls: pause %.1f propagate %.1f sweepstring %.1f sweep %.1f "
         "finalize %.1f atomic %.1f | idle %llu calls: pause %.1f propagate %.1f sweepstring %.1f sweep %.1f finalize %.1f atomic %.1f | "
         "freed %llu (str %llu tab %llu fn %llu ud %llu th %llu proto %llu uv %llu), free %.1f ns avg (%llu samples, timer %.1f ns)",
         (unsigned long long)g_phase.gameTicks,
         z.calls[0], z.ticks[0][0] * f, z.ticks[0][1] * f, z.ticks[0][2] * f, z.ticks[0][3] * f, z.ticks[0][4] * f, z.atomicticks[0] * f,
         z.calls[1], z.ticks[1][0] * f, z.ticks[1][1] * f, z.ticks[1][2] * f, z.ticks[1][3] * f, z.ticks[1][4] * f, z.atomicticks[1] * f,
         freed, z.freed[0], z.freed[1], z.freed[2], z.freed[3], z.freed[4], z.freed[5], z.freed[6], gcst_free_ns(z, qpf), z.sampn,
         z.emptyn ? (double)z.emptyticks / z.emptyn * 1e9 / qpf : 0.0);
}
static void gcst_summary(FILE* f, uint64_t gameTicks) {   // summary.txt rows (whole run, the server state)
    SrcGcStSlot z; long long qpf;
    const bool ok = gcst_server(z, qpf);
    const double ms = ok ? 1000.0 / qpf : 0.0, per = gameTicks ? 1.0 / (double)gameTicks : 0.0;
    fprintf(f, "gc_step_probe\t%d\n", ok ? 1 : 0);
    static const char* const kCaller[2] = { "alloc", "idle" };
    double sweep = 0.0;
    for (int c = 0; c < 2; c++) {
        double all = z.atomicticks[c] * ms;
        fprintf(f, "gc_step_%s_calls\t%llu\n", kCaller[c], z.calls[c]);
        for (int k = 0; k < 5; k++) {
            fprintf(f, "gc_step_%s_%s_ms\t%.1f\n", kCaller[c], kGcStNames[k], z.ticks[c][k] * ms);
            all += z.ticks[c][k] * ms;
        }
        fprintf(f, "gc_step_%s_atomic_ms\t%.1f\ngc_step_%s_ms_per_tick\t%.3f\n", kCaller[c], z.atomicticks[c] * ms, kCaller[c], all * per);
        sweep += (z.ticks[c][2] + z.ticks[c][3]) * ms;
    }
    unsigned long long freed = 0;
    for (int k = 0; k < 7; k++) { fprintf(f, "gc_step_freed_%s\t%llu\n", kGcStTypes[k], z.freed[k]); freed += z.freed[k]; }
    const double ns = gcst_free_ns(z, qpf), freeMs = ns * (double)freed / 1e6;
    fprintf(f, "gc_step_sweep_ms_per_tick\t%.3f\ngc_step_free_samples\t%llu\ngc_step_free_ns_avg\t%.1f\ngc_step_free_ms_est\t%.1f\n"
               "gc_step_free_ms_per_tick_est\t%.3f\ngc_step_free_share_of_sweep_pct\t%.1f\n",
            sweep * per, z.sampn, ns, freeMs, freeMs * per, sweep > 0 ? 100.0 * freeMs / sweep : 0.0);
    SrcGcStSlot zc; long long qc;   // the client state (any other thread's state; 1.1 B.2 client GC): ms by GC state, whole run
    if (gcst_server(zc, qc, true)) {
        const double cms = 1000.0 / qc;
        for (int c = 0; c < 2; c++) {
            fprintf(f, "gc_step_client_%s_calls\t%llu\n", kCaller[c], zc.calls[c]);
            for (int k = 0; k < 5; k++) fprintf(f, "gc_step_client_%s_%s_ms\t%.1f\n", kCaller[c], kGcStNames[k], zc.ticks[c][k] * cms);
            fprintf(f, "gc_step_client_%s_atomic_ms\t%.1f\n", kCaller[c], zc.atomicticks[c] * cms);
        }
        for (int k = 0; k < 7; k++) fprintf(f, "gc_step_client_freed_%s\t%llu\n", kGcStTypes[k], zc.freed[k]);
    }
}

// GC 2a weak-table cards (lua_gc_weakcards; export radiant_gcweak = lua51 src\lradiant_stats.c RadiantGCWeakSlot, version 1):
// per atomic() of a mark with the cards, the weak tables linked (5.1 traverses all again) and those traversed again; verify
// mode (=2): weak tables checked and those with a missed barrier (0 expected). hook.log every 60 s + summary.txt gc_weak_*.
struct SrcGcWkSlot { const void* g; unsigned long tid, closed; unsigned long long cycles, listed, retraversed, allcycles,
                     verifycycles, verified, missed; };
struct SrcGcWeak { unsigned version, reserved; unsigned long long dropped; SrcGcWkSlot slot[16]; };
typedef const SrcGcWeak* (*src_gcweak_t)();
static src_gcweak_t g_srcGcWeak;
static bool gcwk_server(SrcGcWkSlot& z) {   // the server state's slots summed
    memset(&z, 0, sizeof(z));
    const SrcGcWeak* s = g_srcGcWeak ? g_srcGcWeak() : nullptr;
    if (!s) return false;
    bool any = false;
    for (int i = 0; i < 16; i++) {
        const SrcGcWkSlot& a = s->slot[i];
        if (!a.g || a.closed || a.tid != g_serverTid) continue;
        any = true;
        z.cycles += a.cycles; z.listed += a.listed; z.retraversed += a.retraversed; z.allcycles += a.allcycles;
        z.verifycycles += a.verifycycles; z.verified += a.verified; z.missed += a.missed;
    }
    return any;
}
static void gcwk_log() {
    SrcGcWkSlot z;
    if (!gcwk_server(z) || !z.cycles) return;
    logf("Lua GC weak cards server (cumulative): %llu marks, weak tables linked %llu (%.0f per mark), traversed again %llu (%.1f%%), "
         "array-full marks %llu | verify: %llu marks, %llu tables checked, %llu MISSED", z.cycles, z.listed, (double)z.listed / z.cycles,
         z.retraversed, z.listed ? 100.0 * z.retraversed / z.listed : 0.0, z.allcycles, z.verifycycles, z.verified, z.missed);
}
static void gcwk_summary(FILE* f) {
    SrcGcWkSlot z;
    const bool ok = gcwk_server(z);
    fprintf(f, "gc_weak_cards\t%d\ngc_weak_marks\t%llu\ngc_weak_listed\t%llu\ngc_weak_retraversed\t%llu\ngc_weak_retraversed_pct\t%.1f\n"
               "gc_weak_array_full_marks\t%llu\ngc_weak_verify_marks\t%llu\ngc_weak_verified\t%llu\ngc_weak_missed\t%llu\n",
            ok ? 1 : 0, z.cycles, z.listed, z.retraversed, z.listed ? 100.0 * z.retraversed / z.listed : 0.0, z.allcycles,
            z.verifycycles, z.verified, z.missed);
}

// lua_fastpaths: exact VM fast paths of our lua-5.1.5.dll (src\lradiant_fast.c, export radiant_fastpaths, version 1):
// how often each path ran and how often it fell back to the stock code, per lua_State (every state that ran one; the
// server's summary.txt rows are lua_fp_*, other threads' lua_fp_t<thread id>_*).
struct SrcFpSlot { const void* g; unsigned long tid, closed;
                   unsigned long long nextFast, nextSlow, tforOther, nextHit, nextMiss, ccallFast, ccallSlow, n2sFast, n2sSlow, pad[5]; };
struct SrcFpStats { unsigned version, built, enabled, pad0; unsigned long long dropped; unsigned char pad1[40]; SrcFpSlot slot[16]; SrcFpSlot overflow; };
static_assert(sizeof(SrcFpSlot) == 128 && offsetof(SrcFpStats, slot) == 64, "radiant_fastpaths layout (lradiant_fast.c)");
typedef const SrcFpStats* (*src_fastpaths_t)();
static src_fastpaths_t g_srcFastPaths;
static void src_fp_log(FILE* sum) {                        // sum: summary.txt rows instead of hook.log lines
    const SrcFpStats* s = g_srcFastPaths ? g_srcFastPaths() : nullptr;
    if (!s || s->version != 1) return;
    if (sum) fprintf(sum, "lua_fastpaths_mask\t%u\n", s->enabled);
    for (int i = 0; i < 16; i++) {
        const SrcFpSlot& z = s->slot[i];
        if (!z.g || z.closed || !(z.nextFast | z.nextSlow | z.tforOther | z.ccallFast | z.ccallSlow | z.n2sFast | z.n2sSlow)) continue;
        char who[32], pre[32];
        if (z.tid == g_serverTid) { strcpy_s(who, "server"); strcpy_s(pre, "lua_fp_"); }
        else { sprintf_s(who, "thread %lu", z.tid); sprintf_s(pre, "lua_fp_t%lu_", z.tid); }
        if (sum) {
            fprintf(sum, "%snext_inline\t%llu\n%snext_stock\t%llu\n%stfor_other\t%llu\n%snext_hint_hit\t%llu\n%snext_hint_miss\t%llu\n"
                         "%sccall_fast\t%llu\n%sccall_stock\t%llu\n%snum2str_fast\t%llu\n%snum2str_sprintf\t%llu\n",
                    pre, z.nextFast, pre, z.nextSlow, pre, z.tforOther, pre, z.nextHit, pre, z.nextMiss, pre, z.ccallFast, pre, z.ccallSlow,
                    pre, z.n2sFast, pre, z.n2sSlow);
            continue;
        }
        logf("lua_fastpaths %s (mask %u): pairs/next %llu inline, %llu stock, %llu other iterator steps; luaH_next last-key "
             "hits %llu, misses %llu; C calls %llu fast, %llu stock; number->string %llu fast, %llu sprintf",
             who, s->enabled, z.nextFast, z.nextSlow, z.tforOther, z.nextHit, z.nextMiss, z.ccallFast, z.ccallSlow, z.n2sFast, z.n2sSlow);
    }
}

// Lifetime probe (lua51 "life" build, RADIANT_LUA_GCLIFE): object births/deaths per type and sampled lifetimes, for the
// generational-GC design. Logged every 60 s for the server state; cumulative rows also go to gc_life.tsv.
struct SrcLifeSlot { const void* g; unsigned long tid, closed; unsigned long long births[8], deaths[8], sbirths[8], sdeaths[8], hist[8][12],
                     allocs, allocbytes, freebytes, mapfull, maplive;
                     unsigned long long first_alive[8][12], first_dead[8][12], all_alive[8][12], all_dead[8][12], atomics, scan_us;
                     unsigned long long tw_writes, tw_writes_old, tw_epochs, tw_tables, tw_slots, tw_max_tables, tw_max_slots, tw_hist[6],
                                        tw_cur_epoch, tw_cur_tables, tw_cur_slots;
                     unsigned long long tw_bn[6], tw_bslots[6];
                     struct { const void* t; unsigned long long slots, epochs; char desc[232]; } top[16]; void* map; };
struct SrcLifeStats { unsigned version, shift; long long qpf; SrcLifeSlot slot[16]; };
typedef const SrcLifeStats* (*src_gclife_t)();
static src_gclife_t g_srcGcLife;
static void src_life_log() {
    static const char* tn[8] = { "string", "table", "closure", "udata", "thread", "proto", "upval", "other" };
    static unsigned long long lastB[16][8], lastA[16]; static ULONGLONG lastT[16];
    static FILE* tsv; static FILE* sur;
    const SrcLifeStats* s = g_srcGcLife();
    if (!s || s->version != 4) return;
    if (!sur) {
        sur = open_run_file(L"gc_survival.tsv", L"w");
        if (sur) fprintf(sur, "tick_ms\tslot\tthread\ttype\tkind\tage_bucket\talive\tdead\n");
    }
    if (!tsv) {
        tsv = open_run_file(L"gc_life.tsv", L"w");
        if (tsv)
            fprintf(tsv, "tick_ms\tslot\tthread\ttype\tbirths\tdeaths\tsampled_births\tsampled_deaths\tlt0.1\tlt0.25\tlt0.5\tlt1\tlt2\tlt4\tlt8\tlt16\tlt32\tlt64\tlt128\tge128\talloc_mb\tfreed_mb\tsampled_live\tmap_full\n");
    }
    ULONGLONG now = GetTickCount64();
    for (int i = 0; i < 16; i++) {
        const SrcLifeSlot& z = s->slot[i];
        if (!z.g || z.closed) continue;
        const bool server = z.tid == g_serverTid;
        double dt = lastT[i] ? (now - lastT[i]) / 1000.0 : 0.0;
        if (server && dt > 0) {
            char line[1024]; int n = sprintf_s(line, "Lua life server: alloc %.1f MB/s;", (z.allocbytes - lastA[i]) / 1048576.0 / dt);
            for (int t = 0; t < 7; t++)
                n += sprintf_s(line + n, sizeof(line) - n, " %s %.0f/s", tn[t], (z.births[t] - lastB[i][t]) / dt);
            logf("%s", line);
            for (int t : { 3, 1, 0, 2 }) {   // udata, table, string, closure: share of sampled deaths by lifetime
                unsigned long long tot = 0; for (int b = 0; b < 12; b++) tot += z.hist[t][b];
                if (!tot) continue;
                logf("Lua life server %-7s died <0.1s %.1f%% <0.25 %.1f%% <0.5 %.1f%% <1 %.1f%% <2 %.1f%% <4 %.1f%% <8 %.1f%% <16 %.1f%% <32 %.1f%% <64 %.1f%% <128 %.1f%% >=128 %.1f%% (%llu sampled deaths; still alive %llu)",
                     tn[t], 100.0 * z.hist[t][0] / tot, 100.0 * z.hist[t][1] / tot, 100.0 * z.hist[t][2] / tot, 100.0 * z.hist[t][3] / tot,
                     100.0 * z.hist[t][4] / tot, 100.0 * z.hist[t][5] / tot, 100.0 * z.hist[t][6] / tot, 100.0 * z.hist[t][7] / tot,
                     100.0 * z.hist[t][8] / tot, 100.0 * z.hist[t][9] / tot, 100.0 * z.hist[t][10] / tot, 100.0 * z.hist[t][11] / tot,
                     tot, z.sbirths[t] - z.sdeaths[t]);
            }
            for (int t : { 3, 1, 0, 2 }) {   // still reachable at the first atomic() after birth, by age then
                char line[1024]; int n = sprintf_s(line, "Lua survival server %-7s (alive at 1st atomic, by age):", tn[t]);
                for (int b = 0; b < 7; b++) {
                    unsigned long long a = z.first_alive[t][b], d = z.first_dead[t][b];
                    static const char* bn[7] = { "<0.1s", "<0.25", "<0.5", "<1", "<2", "<4", "<8" };
                    if (a + d) n += sprintf_s(line + n, sizeof(line) - n, " %s %.1f%% (%llu)", bn[b], 100.0 * a / (a + d), a + d);
                }
                logf("%s", line);
            }
            logf("Lua survival server: %llu atomic() scans, %.1f ms avg scan (probe cost, not in the pause stats)",
                 z.atomics, z.atomics ? z.scan_us / 1000.0 / z.atomics : 0.0);
            logf("Lua touched old tables per 0.5 s (gen-mode re-traversal estimate): %llu epochs, avg %.0f tables / %.0f slots, max %llu tables / %llu slots; "
                 "epochs by slots <1k %llu <10k %llu <100k %llu <1M %llu <10M %llu >=10M %llu; collectable table stores %llu, into tables >1 s old %llu; live threads %lld",
                 z.tw_epochs, z.tw_epochs ? (double)z.tw_tables / z.tw_epochs : 0.0, z.tw_epochs ? (double)z.tw_slots / z.tw_epochs : 0.0,
                 z.tw_max_tables, z.tw_max_slots, z.tw_hist[0], z.tw_hist[1], z.tw_hist[2], z.tw_hist[3], z.tw_hist[4], z.tw_hist[5],
                 z.tw_writes, z.tw_writes_old, (long long)(z.births[4] - z.deaths[4]));
            if (z.tw_epochs) {
                static const char* bk[6] = { "<64", "<1k", "<16k", "<256k", "<4M", ">=4M" };
                char tl[512]; int tn2 = sprintf_s(tl, "Lua touched tables by size, per 0.5 s epoch (tables / slots):");
                for (int b = 0; b < 6; b++)
                    tn2 += sprintf_s(tl + tn2, sizeof(tl) - tn2, " %s %.0f / %.0f", bk[b], (double)z.tw_bn[b] / z.tw_epochs, (double)z.tw_bslots[b] / z.tw_epochs);
                logf("%s", tl);
                for (int k = 0; k < 16; k++)
                    if (z.top[k].t) logf("Lua touched big table #%d: %llu slots, touched in %llu epochs: %.232s", k, z.top[k].slots, z.top[k].epochs, z.top[k].desc);
            }
        }
        if (sur)
            for (int t = 0; t < 8; t++)
                for (int k = 0; k < 2; k++)
                    for (int b = 0; b < 12; b++) {
                        unsigned long long a = k ? z.all_alive[t][b] : z.first_alive[t][b], d = k ? z.all_dead[t][b] : z.first_dead[t][b];
                        if (a + d) fprintf(sur, "%llu\t%d\t%s\t%s\t%s\t%d\t%llu\t%llu\n", now, i, server ? "server" : "other", tn[t], k ? "all" : "first", b, a, d);
                    }
        if (tsv)
            for (int t = 0; t < 8; t++) {
                fprintf(tsv, "%llu\t%d\t%s\t%s\t%llu\t%llu\t%llu\t%llu", now, i, server ? "server" : "other", tn[t], z.births[t], z.deaths[t], z.sbirths[t], z.sdeaths[t]);
                for (int b = 0; b < 12; b++) fprintf(tsv, "\t%llu", z.hist[t][b]);
                fprintf(tsv, "\t%.1f\t%.1f\t%llu\t%llu\n", z.allocbytes / 1048576.0, z.freebytes / 1048576.0, z.maplive, z.mapfull);
            }
        for (int t = 0; t < 8; t++) lastB[i][t] = z.births[t];
        lastA[i] = z.allocbytes; lastT[i] = now;
    }
    if (tsv) fflush(tsv);
    if (sur) fflush(sur);
}

static void par_log() {                                    // parallel A*, once a minute (snapshot thread; torn reads are harmless)
    const ParStats& ps = g_par;
    char pk[512]; size_t k = 0; pk[0] = 0;
    for (int m = 0; m < MIG_COUNT; m++)
        if (ps.parked[m]) k += (size_t)sprintf_s(pk + k, sizeof(pk) - k, "%s%s %lld", k ? ", " : "", kMigNames[m], (long long)ps.parked[m]);
    char tw[256]; size_t q = 0; tw[0] = 0;
    for (int t = 0; t < TR_COUNT; t++)
        if (g_tripHits[t]) q += (size_t)sprintf_s(tw + q, sizeof(tw) - q, "%s%s %lld", q ? ", " : "", kTripNames[t], (long long)g_tripHits[t]);
    logf("parallel A*: %d executor(s)%s; batches %llu, items %llu (avg %.1f, max %llu), rounds %llu, skipped %llu, failed %llu%s; "
         "flush %.1f s = parallel %.1f + tails %.1f, workers busy %.1f s",
         g_executors, g_parCoresOff ? " [OFF: CPU cores]" : (g_parFailed ? " [OFF: exception]" : ""), (unsigned long long)ps.batches,
         (unsigned long long)ps.items, ps.batches ? (double)ps.items / ps.batches : 0.0, (unsigned long long)ps.maxBatch,
         (unsigned long long)ps.rounds, (unsigned long long)ps.skipped, (unsigned long long)ps.failed, ps.serial ? " (serial fallbacks)" : "",
         ticks_to_ms(ps.flushTicks) / 1000.0, ticks_to_ms(ps.parTicks) / 1000.0, ticks_to_ms(ps.tailTicks) / 1000.0, ticks_to_ms(ps.workerBusyTicks) / 1000.0);
    logf("parallel A* merged slices: %llu (run on an executor %lld, dropped after a park or stop %lld); deadline flushes %llu, flush time per slice %.1f us",
         (unsigned long long)ps.merged, (long long)ps.extraRun, (long long)ps.extraDropped, (unsigned long long)g_deadlineFlushes,
         g_flushTicksPerSlice * 1e6 / (double)g_qpf.QuadPart);
    logf("parallel A* source subspace lookups on workers: read-only %lld, parked %lld%s", (long long)g_subAtRo, (long long)g_subAtPark, g_subAtOrig ? "" : " (hook not installed)");
    logf("parallel A* parks: %s; tripwires: %s; early completions T1 %lld / T2 %lld, abandoned steps T1 %lld / T2 %lld (unwound %lld); "
         "allocator locked %lld (contended %lld), magazine refills %lld / drains %lld; fibers created %lld, reused %lld, dropped %lld",
         k ? pk : "none", q ? tw : "none", (long long)ps.earlyT1, (long long)ps.earlyT2, (long long)ps.abortT[1], (long long)ps.abortT[0], (long long)ps.aborted, (long long)ps.allocLocked, (long long)ps.allocContended,
         (long long)g_magRefills, (long long)g_magDrains, (long long)ps.fibersCreated, (long long)ps.fibersReused, (long long)ps.fibersDropped);
    TripSig sigs[32]; int ns;
    AcquireSRWLockExclusive(&g_tripSigLock); ns = g_tripSigN; memcpy(sigs, g_tripSigs, sizeof(sigs)); ReleaseSRWLockExclusive(&g_tripSigLock);
    std::sort(sigs, sigs + ns, [](const TripSig& x, const TripSig& y) { return x.n > y.n; });
    for (int i = 0; i < ns && i < 8; i++)
        logf("  tripwire %s x%llu from %X < %X < %X < %X < %X < %X", kTripNames[sigs[i].site], (unsigned long long)sigs[i].n,
             sigs[i].f[0], sigs[i].f[1], sigs[i].f[2], sigs[i].f[3], sigs[i].f[4], sigs[i].f[5]);
}

#include "server_phases.h"   // physics / trace firing / real-time timers (branch server-phases)
#include "save_prof.h"       // save_prof=1: where a save's time goes (branch server-phases, docs\save_time.md)
#include "save_keep.h"       // save_keep_old: an overwritten save is renamed aside, deleted only after the new metadata.json
#include "save_async.h"      // save_async=1: the save's serialization + file writes on a worker thread (same bytes)
#include "json_cache.h"      // engine JSON file cache census / eviction (json_cache=1/2; 3 = + catalog first-load probe, C.1)
#include "launcher_status.h" // start-up handshake with the Stonehearth Expanded launcher (SHEXP_STATUS)
#include "brand.h"           // ui_brand: answer the UI's "is the hook loaded?" ping (Expanded logo, 200-citizen slider)
#include "gfx.h"             // graphics options: render scale + upscale, frame limiter, VSync box, particles, VRAM readout
#include "discord.h"         // Discord Rich Presence: card texts from the UI script, local Discord pipe only (discord=1)
#include "names_file.h"      // report_names: <game>\stonehearth_expanded\names.txt (town + hearthling names) for the launcher's bug reports
#include "window_icon.h"     // window_icon: Stonehearth Expanded's icon on the game window (WM_SETICON; taskbar, title bar, Alt+Tab)
#include "base_hash.h"       // base_hash_same: stock / our installed radiant + stonehearth hashes = same mod in the load gate + window
#include "open_url.h"        // the title screen's support links (Ko-fi, Discord, project page) in the default browser, fixed table
#include "session.h"         // session_file: <game>\stonehearth_expanded\session.json running / exited / crashed for the launcher (player mode)
#include "geo_cache.h"       // geo_cache_key / geo_cache_evict: the shared-geometry cache (docs\re_client_growth.md 2.1)
#include "client_perf.h"     // client thread: terrain re-colour once per layer (A11), off-screen pose skip (A9), anim_probe
#include "render_probe.h"    // frame_clock / client_phases: render FPS + client frame phases (1.1 item 24, measurement only)
#include "fow_skip.h"        // fow_probe / fow_skip: fog-of-war render change tracking + exact skip (1.1 item 24)
#include "draw_probe.h"      // draw_probe: ms, batches, triangles per drawGeometry / LOD pass (1.1 B, measurement only)
#include "pass_cull.h"       // pass_cull: exact per-object cull in the LOD band + fog passes (1.1 B.0)
#include "refill_memo.h"     // refill_memo: skip unchanged render-queue item refills (1.1 B.1)
#include "res_query_memo.h"  // res_query_memo: skip the unchanged per-frame "any resource unloaded?" walk (1.1 B.5)
#include "flush_probe.h"     // flush_probe: client trace flush split (1.1 B.2, measurement)
#include "filter_probe.h"    // filter_probe=1: the Lua filter calls behind the perf panel's filter_cache_cb (observe only)
#include "pool_release.h"    // pool_chunk_release (P1) / gc_load_burst (P2): luabind holder pools (docs\memory_flat_plan.md 6)
static void glb_hook(uint64_t scriptHost) { if (g_glbState < 2) glb_step(scriptHost ? *(void* volatile*)scriptHost : nullptr); }
#include "sound_cache.h"     // sound_cache_cap_mb (D4, a limiter, off by default): idle decoded sounds freed past a cap (client thread)
#define LPR_LOG(...) logf(__VA_ARGS__)
#include "lua_panic_report.h" // the Lua stack of a "lua panic" (an error outside any protected call) in hook.log before the exit
#include "ai_call_guard.h"    // ai_call_guard: a Lua error in an AI action is reported instead of ending the game

static DWORD WINAPI snapshot_thread(LPVOID) {
    if (g_feat.memBreakdown) mem_open_files();
    for (unsigned i = 1;; i++) {
        Sleep(10000);
        lua_alloc_trim();
        prc_tick();
        if (i % 6 == 0) { sp_log(); eqf::log_minute(g_phase.gameTicks); lenc::log_minute(g_phase.gameTicks); cpc_log(g_phase.gameTicks); }
        if (g_feat.heapOptimizeMin > 0 && i % (6u * (unsigned)g_feat.heapOptimizeMin) == 0) heap_optimize();
        if (g_feat.heapCensusMin > 0 && i % (6u * (unsigned)g_feat.heapCensusMin) == 0) heap_census();
        if (g_feat.memBreakdown) mem_sample();
        if (g_nhStacks && i % 6 == 0) { nh_snapshot(); vm_snapshot(); nh_patch_modules(true); }
        if (g_astarLogOn && g_feat.astarLog >= 2) astar_log_history();   // every 10 s (idle-swing diagnostic)
        if (g_astarLogOn && i % 6 == 0) astar_log_dump();
        if (g_pzOn && i % 6 == 0) pz_dump();
        if ((chp::g_on || chp::g_rpOn) && i % 6 == 0) chp::dump();   // churn_probe / remote_probe: churn_ai.tsv, remote_probe.tsv
        if (netp::g_on && i % 6 == 0) netp::dump();                  // net_probe: net_probe.tsv
        if (rgp::g_on && i % 6 == 0) rgp::dump();                    // region_probe: region_probe.tsv
        if (g_cubeRoundOrig && g_feat.cubeRound >= 2 && i % 6 == 0)
            logf("cube rounding verify: %lld calls compared, %lld mismatches", (long long)g_cubeVerified, (long long)g_cubeMismatch);
        if (g_ds && g_dstFilterOrig && i % 6 == 0)
            logf("destination-region memo: %lld calls, %lld hits, %lld no entry, %lld tile changed, %lld stored (%.1f tiles avg), %lld not stored (%lld empty, %lld > %u cubes, %lld > %u tiles), %lld off-thread; verify %lld compared, %lld mismatches",
                 (long long)g_dsCalls, (long long)g_dsHits, (long long)g_dsNoEntry, (long long)g_dsTileChanged, (long long)g_dsStored,
                 g_dsStored ? (double)g_dsTilesStored / g_dsStored : 0.0, (long long)g_dsNoStore, (long long)g_dsEmpty, (long long)g_dsBig, DS_MAXCUBES,
                 (long long)g_dsManyTiles, DS_MAXT, (long long)g_dsOff, (long long)g_dsVerified, (long long)g_dsMismatch);
        if (g_astarClearOrig && i % 6 == 0) as_log();
        if (i % 6 == 0) es_log();                          // engine_survey.h (logs only what is switched on)
        if (i % 6 == 0) wsr_log();                         // wsr_memo.h
        if (i % 6 == 0) ltg_log();                         // lt_guard.h (nothing when off)
        if (i % 6 == 0) nb_log();                          // name_bubble.h (nothing when off or unchanged)
        if (i % 6 == 0) aup_log();                         // audio_probe.h (nothing when off)
        als_check();                                       // al_sources.h: one line once the audio device is open
        if (g_pcOn && i % 6 == 0) pc_log();
        if (g_cAllocBigOrig && i % 6 == 0) big_cache_log();
        if (g_regIterIncOrig && g_dstFilterOrig && i % 6 == 0)
            logf("region iteration: %lld filter calls (%lld over %u cubes), %lld fast steps, %lld other iterator steps; verify %lld compared, %lld mismatches",
                 (long long)g_riFilters, (long long)g_riBig, RI_MAXN, (long long)g_riSteps, (long long)g_riOther, (long long)g_riVerified, (long long)g_riMismatch);
        if (g_zbOn && i % 6 == 0)
            logf("destroyed-pathfinder fix: %lld marked, %lld handler calls skipped, %lld revived, %lld freed, %lld item pathfinders not recognised; %zu waiting to be freed",
                 (long long)g_zbMarked, (long long)g_zbSkipped, (long long)g_zbRevived, (long long)g_zbFreed, (long long)g_zbIpfBad, g_zb->size());
        if (g_crossTileOrig && i % 6 == 0) ec_log();
        if (g_transformChangedOrig && i % 6 == 0)
            logf("NaN tripwire: %lld transform writes, %ld NaN/wild events, guarded %lld, unguarded (no previous position) %lld, parked far away (int32 limit, ignored) %lld",
                 (long long)g_transformWrites, g_nanEvents, (long long)g_nanGuarded, (long long)g_nanUnguarded, (long long)g_nanParked);
        if (g_srcGcStats && i % 6 == 0) src_gc_log();
        if (g_srcGcPhases && i % 6 == 0) gcph_log();          // item 21: atomic() by phase
        if (g_srcGcSteps && g_feat.gcStepProbe && i % 6 == 0) gcst_log();   // GC step probe: cumulative, for window diffs
        if (g_srcGcWeak && g_feat.gcWeakCards && i % 6 == 0) gcwk_log();   // GC 2a: cumulative
        if (g_feat.gapProbe && g_feat.phases && i % 6 == 0) gapp::log_line();   // gap_probe: cumulative, for window diffs
        lgc_tick();                                        // lua_gc_mode.h: Generational while a game runs (when chosen)
        if (g_srcFastPaths && g_feat.luaFastPaths && i % 6 == 0) src_fp_log(nullptr);
        if (g_ssCtorOrig && i % 6 == 0)
            logf("nav subspaces: created %lld, destroyed %lld, created-destroyed %lld (x 0x58 B = %.1f MB, + link vectors)",
                 (long long)g_ssCreated, (long long)g_ssDestroyed, (long long)(g_ssCreated - g_ssDestroyed),
                 (g_ssCreated - g_ssDestroyed) * 88.0 / 1048576.0);
        if (g_ssFixOn && i % 6 == 0)
            logf("nav subspace cycle fix: groups held %lld, freed %lld (%lld subspaces), retries %lld, link leaving group %lld, "
                 "gave up %lld, off-thread %lld", (long long)g_ssGroupsHeld, (long long)g_ssGroupsFreed, (long long)g_ssFreedSubspaces,
                 (long long)g_ssRetries, (long long)g_ssForeign, (long long)g_ssGaveUp, (long long)g_ssOffThread);
        if (g_srcGcLife && i % 6 == 0) src_life_log();
        if (g_luaAtomicOrig && i % 6 == 0) {
            gc_log();
            if (g_feat.gcCensus) g_gcCensusDue = 1;
            if (g_feat.gcPrefetch) {
                for (int m = 1; m >= 0; m--)
                    logf("Lua GC atomic() server, %s: %llu cycles, avg %.1f ms, max %.1f ms; <1 %llu <5 %llu <20 %llu <50 %llu <100 %llu <250 %llu <500 %llu >=500 %llu",
                         m ? "PORT (prefetch)" : "stock", (unsigned long long)g_gcModeN[m], g_gcModeN[m] ? ticks_to_ms(g_gcModeTicks[m]) / g_gcModeN[m] : 0.0,
                         ticks_to_ms(g_gcModeMax[m]), (unsigned long long)g_gcModeHist[m][0], (unsigned long long)g_gcModeHist[m][1],
                         (unsigned long long)g_gcModeHist[m][2], (unsigned long long)g_gcModeHist[m][3], (unsigned long long)g_gcModeHist[m][4],
                         (unsigned long long)g_gcModeHist[m][5], (unsigned long long)g_gcModeHist[m][6], (unsigned long long)g_gcModeHist[m][7]);
                uint64_t hints = g_gcPfHintCre + g_gcPfHintWalk + g_gcPfNoHint;
                logf("Lua GC prefetch: %llu port cycles, verified %llu (unverifiable %llu), MISMATCHES %llu%s; overflow %llu, reserve failures %llu, "
                     "server state changes %llu; hints: head log %.1f%%, last walk %.1f%%, none %.1f%%",
                     (unsigned long long)g_gcPfCycles, (unsigned long long)g_gcPfVerified, (unsigned long long)g_gcPfUnverified,
                     (unsigned long long)g_gcPfMismatch, g_gcPfOff ? " [OFF]" : "", (unsigned long long)g_gcOverflow, (unsigned long long)g_gcReserveFail,
                     (unsigned long long)g_gcSrvChanges,
                     hints ? 100.0 * g_gcPfHintCre / hints : 0.0, hints ? 100.0 * g_gcPfHintWalk / hints : 0.0, hints ? 100.0 * g_gcPfNoHint / hints : 0.0);
            }
        }
        if ((g_popHoleOrig || g_pushHeapOrig || g_makeHeapOrig) && i % 6 == 0)
            logf("A* inlined heap: fast %llu, other comparator / A/B off %llu, verified %llu, MISMATCHES %llu%s", (unsigned long long)g_hpFast,
                 (unsigned long long)g_hpOther, (unsigned long long)g_hpVerified, (unsigned long long)g_hpMismatch, g_hpOff ? "  [OFF]" : "");
        if (g_modNearOrig && i % 6 == 0) logf("A* modifier memo: hits %llu, misses %llu, stored %llu, verified %llu, MISMATCHES %llu%s", (unsigned long long)g_mmHits,
                                              (unsigned long long)g_mmMisses, (unsigned long long)g_mmStored, (unsigned long long)g_mmVerified,
                                              (unsigned long long)g_mmMismatch, g_mmOff ? "  [OFF]" : "");
        if (g_entryPtOrig && i % 6 == 0) logf("A* entry point: fast %llu, delegated %llu, verified %llu, MISMATCHES %llu%s", (unsigned long long)g_portalFast,
                                              (unsigned long long)g_portalDelegated, (unsigned long long)g_portalVerified, (unsigned long long)g_portalMismatch,
                                              g_portalOff ? "  [OFF]" : "");
        if (g_hClosestOrig && i % 6 == 0) logf("A* second heuristic call: skipped %llu, kept (rejected solution) %llu", (unsigned long long)g_h2Skipped, (unsigned long long)g_h2Kept);
        if (g_roCensus && i % 6 == 0) ro_log();
        if (g_parOn && i % 6 == 0) par_log();
        if (g_jobsSim && i % 6 == 0 && g_feat.jobDeadlineGuard) logf("job deadline guard: %llu A* slices skipped past the deadline", (unsigned long long)g_jdgSkipped);
        if (g_jobsSim && i % 6 == 0 && g_dlExpiredOrig) logf("job budget trim: %llu job phases ended by the %d ms trim", (unsigned long long)g_trimmedEnds, g_feat.jobBudgetTrimMs);
        if (g_jobsSim && i % 6 == 0 && g_dlExpiredOrig && g_feat.jobTrimSpeedMax > 0)
            logf("job budget trim by speed (applies at speed <= %d): game speed %.2f, %llu deadline checks ran without the trim",
                 g_feat.jobTrimSpeedMax, (double)g_trimSpeedSeen, (unsigned long long)g_trimSpeedOff);
        if (g_jobsSim && i % 6 == 0 && (g_feat.jobTrimPctMax > 0 || g_feat.jobAstarFloorMs > 0 || g_feat.jobGuardSkipMax > 0))
            logf("job pacing fairness: job phase avg %.1f ms long, trim capped in %llu of %llu phases (max %d %%); pathfinding below its %d ms floor in %llu deadline checks; %llu pathfinders run after %d skips",
                 g_jfPhases ? g_jfBudgetSum / (double)g_jfPhases : 0.0, (unsigned long long)g_jfCapped, (unsigned long long)g_jfPhases, g_feat.jobTrimPctMax,
                 g_feat.jobAstarFloorMs, (unsigned long long)g_jfStarvedChecks, (unsigned long long)g_jfStreakRuns, g_feat.jobGuardSkipMax);
        if (g_cgcOn && i % 6 == 0) cgc_log();
        if (g_gcIdlePauseOn && i % 6 == 0)
            logf("gc_idle_pause: idle GC loop skipped in %llu frames (no cycle due), ran in %llu (a cycle running or due)%s",
                 (unsigned long long)g_gcIdleSkipped, (unsigned long long)g_gcIdleRan,
                 g_gcIdleUnsupported ? " - the lua dll does not know LUA_GCDUE: the loop ran as before" : "");
        if (g_gcFloorOn && i % 6 == 0) {
            const uint64_t raised = g_gcFloorRaised[0] + g_gcFloorRaised[1];
            logf("GC floor (%d ms while game speed > %d): %llu frames raised (engine budget was none: %llu, smaller: %llu), "
                 "%.1f ms of idle GC in them (avg %.2f ms); %llu frames at that speed kept the engine's budget", g_feat.gcFloorMs,
                 g_feat.jobTrimSpeedMax, (unsigned long long)raised, (unsigned long long)g_gcFloorRaised[0],
                 (unsigned long long)g_gcFloorRaised[1], g_gcFloorMsSum, raised ? g_gcFloorMsSum / (double)raised : 0.0,
                 (unsigned long long)g_gcFloorKept);
        }
        if (g_jobsSim && i % 6 == 0)                       // frame anatomy (ticked iterations, per A/B mode)
            for (int m = 1; m >= 0; m--) {
                const uint64_t n = g_anCnt[m][PH_COUNT + 2];
                if (!n) continue;
                char pb[600]; size_t k = 0; pb[0] = 0;
                for (int p = PH_MSG; p < PH_COUNT && k + 40 < sizeof(pb); p++)
                    if (g_anCnt[m][p]) k += (size_t)sprintf_s(pb + k, sizeof(pb) - k, "%s%s %.1f", k ? ", " : "", kPhaseNames[p], g_anSum[m][p] / g_anCnt[m][p]);
                logf("frame anatomy%s (%llu ticked iterations): length %.1f ms; job deadline at %.1f ms, deadline +0x1310 at %.1f ms; "
                     "phases end at (ms after the iteration start): %s", g_feat.abSeconds ? (m ? " (A/B on)" : " (A/B off)") : "",
                     (unsigned long long)n, g_anSum[m][PH_COUNT + 2] / n, g_anSum[m][PH_COUNT] / g_anCnt[m][PH_COUNT],
                     g_anSum[m][PH_COUNT + 1] / g_anCnt[m][PH_COUNT + 1], pb);
            }
        if (g_jobsSim && i % 6 == 0)
            for (int m = (g_feat.abSeconds ? 1 : 1); m >= (g_feat.abSeconds ? 0 : 1); m--) {
                const uint64_t e = g_jpEnds[m][0], r = g_jpEnds[m][1];
                logf("job phase ends%s: reached the deadline %llu (%.1f%%, avg %.2f ms past), ended early %llu (avg %.2f ms before)",
                     g_feat.abSeconds ? (m ? " (A/B on)" : " (A/B off)") : "", (unsigned long long)r, e + r ? 100.0 * r / (e + r) : 0.0,
                     r ? g_jpOverMs[m] / r : 0.0, (unsigned long long)e, e ? g_jpSlackMs[m] / e : 0.0);
            }
        if (g_eaPatched && i % 6 == 0) ea_patch_modules(g_engModule);   // modules loaded later (GPU driver, ...)
        if (g_glStacks && i % 6 == 0) gl_buffer_dump();
        write_snapshot();
    }
}

// ----------------------------------------------------------------------------------------------------------------
// Init
// ----------------------------------------------------------------------------------------------------------------
#include "ui_remote.h"   // UI host bridge (ui_host=1)
static DWORD WINAPI init_thread(LPVOID) {
    QueryPerformanceFrequency(&g_qpf); QueryPerformanceCounter(&g_qpc0);
    lstatus::open();                                       // launcher handshake (no-op without SHEXP_STATUS)
    lstatus::stage(lstatus::HookLoaded);
    init_paths();
    SYSTEMTIME st; GetLocalTime(&st);
    CreateDirectoryW(kRunsRoot, nullptr);
    if (g_playerMode) prune_runs(2);                       // + the one made now = the last 3 runs (user 2026-12-08; was 5)
    swprintf_s(g_runDir, L"%s\\%04d%02d%02d_%02d%02d%02d", kRunsRoot, st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond);
    CreateDirectoryW(g_runDir, nullptr);
    g_log = open_run_file(L"hook.log", L"w");
    logf("stonehearth_expanded loaded into pid %lu", GetCurrentProcessId());   // exact text: tools\pathprobe_sum.ps1 matches it
    logf("version " SHEXP_HOOK_VERSION ", %s paths", g_playerMode ? "player" : "dev");
    {   // the heap the process really got (tools\bench_run.ps1 heap_seen reads this line; hook\test\heap_kind_test.cpp):
        // a heap's header has 0xDDEEDDEE at +0x10 for a segment heap (_SEGMENT_HEAP.Signature), 0xFFEEFFEE for an NT
        // heap (_HEAP_SEGMENT.SegmentSignature). The number of heaps in mem_heaps.tsv says nothing about it.
        HANDLE ph = GetProcessHeap(); uint64_t w[4] = {};
        uint32_t sig = read_u64x4_seh((uint64_t)ph, w) ? (uint32_t)w[2] : 0;
        logf("process heap %p: %s heap (signature 0x%08X at +0x10)", ph,
             sig == 0xDDEEDDEE ? "segment" : sig == 0xFFEEFFEE ? "NT" : "unknown", sig);
    }
    if (lstatus::g_blk) logf("launcher status channel: open");

    if (GetFileAttributesW(kKillSwitch) != INVALID_FILE_ATTRIBUTES) {
        logf("kill switch present -> nothing installed");
        lstatus::stage(lstatus::Refused, 1, L"the DISABLE file (kill switch) is present");
        lf_gate_release("kill switch");                    // load_fixes.h: never hold the engine's hashes for us
        return 0;
    }
    load_features();
    resolve_astar_cores();                                 // "CPU cores used" -> worker count (or parallel off)
    logf("features: alias=%d sampler=%d update=%d phases=%d sleep=%d", g_feat.alias, g_feat.sampler, g_feat.update, g_feat.phases, g_feat.sleep);
    plat_init();   // platform.h: Windows = one line; Wine (Linux / Steam Deck via Proton) = the platform block + wine_safe (Discord off here)
    {   // Lua source build: the dll reads these from the live process environment when a Lua state is created, so they are
        // set before anything else. Harmless with any other lua dll.
        if (g_feat.gcPause > 0 || g_feat.gcStepMul > 0) {           // source builds: replace the engine's lua.gc_step_* values
            char v[16];
            if (g_feat.gcPause > 0) { sprintf_s(v, "%d", g_feat.gcPause); SetEnvironmentVariableA("RADIANT_LUA_GCPAUSE", v); }
            if (g_feat.gcStepMul > 0) { sprintf_s(v, "%d", g_feat.gcStepMul); SetEnvironmentVariableA("RADIANT_LUA_GCSTEPMUL", v); }
            logf("Lua GC pacing override: pause %d%%, stepmul %d (engine defaults 125 / 400; source-built lua dll only)",
                 g_feat.gcPause > 0 ? g_feat.gcPause : 125, g_feat.gcStepMul > 0 ? g_feat.gcStepMul : 400);
        }
        if (g_feat.luaGcMinorMajor > 0) {                 // generational mode (lua_gc_mode.h): read by the dll at its first use
            char v[16];
            sprintf_s(v, "%d", g_feat.luaGcMinorMajor);
            SetEnvironmentVariableA("RADIANT_LUA_GCMINORMAJOR", v);
            logf("Lua GC generational mode: major cycle at %d%% old-part growth (dll default 20)", g_feat.luaGcMinorMajor);
        }
        {   // item 21 (lua_gc_sepsweep): read by the dll at every atomic(); always set, so features.ini decides
            char v[16]; sprintf_s(v, "%d", g_feat.gcSepSweep); SetEnvironmentVariableA("RADIANT_LUA_GCSEPSWEEP", v);
            if (g_feat.gcSepSweep)
                logf("Lua GC sepsweep: %s - the dead finalizable userdata are separated by the sweep, not in atomic() (source-built "
                     "lua dll with radiant_gcphases flags bit 0 only)", g_feat.gcSepSweep >= 2 ? "VERIFY (compared with the classic walk)" : "ON");
        }
        {   // GC step probe (lua_gc_stepprobe): read by the dll at every atomic(); always set, so features.ini decides
            SetEnvironmentVariableA("RADIANT_LUA_GCSTEPPROBE", g_feat.gcStepProbe ? "1" : "0");
            if (g_feat.gcStepProbe)
                logf("Lua GC step probe: ON - incremental GC steps timed by state and caller, frees sampled (measurement; source-built "
                     "lua dll with radiant_gcsteps only; active from the first atomic())");
        }
        {   // GC 2a (lua_gc_weakcards): read by the dll at every markroot; always set, so features.ini decides
            char v[16]; sprintf_s(v, "%d", g_feat.gcWeakCards); SetEnvironmentVariableA("RADIANT_LUA_GCWEAKCARDS", v);
            if (g_feat.gcWeakCards)
                logf("Lua GC weak-table cards: %s - atomic() traverses again only the weak tables written since their traversal "
                     "(source-built lua dll with radiant_gcweak only; incremental cycles, from the next mark)",
                     g_feat.gcWeakCards >= 2 ? "VERIFY (5.1's traversal of the rest, counted)" : "ON");
        }
        {   // GC 2c (lua_gc_finprefetch): read by the dll at every markroot; always set, so features.ini decides
            SetEnvironmentVariableA("RADIANT_LUA_GCFINPF", g_feat.gcFinPrefetch ? "1" : "0");
            if (g_feat.gcFinPrefetch)
                logf("Lua GC finalizer prefetch: ON - GCTM hints the next finalizers' udata and luabind holders "
                     "(source-built lua dll only; hints, no decision changes; from the next mark)");
        }
    }

    HMODULE eng = GetModuleHandleW(L"stonehearthd.dll");
    HMODULE lua = GetModuleHandleW(L"lua-5.1.5.dll");
    if (!eng || !lua) { logf("REFUSED: stonehearthd.dll or lua-5.1.5.dll not loaded"); lstatus::stage(lstatus::Refused, 2, L"the game engine was not loaded"); lf_gate_release("refused"); return 0; }
    auto nt = (IMAGE_NT_HEADERS64*)((uint8_t*)eng + ((IMAGE_DOS_HEADER*)eng)->e_lfanew);
    if (nt->FileHeader.TimeDateStamp != kEngineTimeDateStamp || nt->OptionalHeader.SizeOfImage != kEngineSizeOfImage) {
        logf("REFUSED: unexpected stonehearthd.dll build (stamp %08lX size %08lX)", nt->FileHeader.TimeDateStamp, nt->OptionalHeader.SizeOfImage);
        lstatus::stage(lstatus::Refused, 3, L"unsupported game build");
        lf_gate_release("refused");
        return 0;
    }
    g_engBase = (uintptr_t)eng;
    if (g_feat.jsonCache == 3) {                           // json_cache.h catalog probe: before every other hook (each takes
        bool ok = jcache::install((uint8_t*)eng);           // ~27 ms; at its usual place it missed the title-screen catalog build)
        logf("json cache census + catalog first-load probe (0x723D40 get-or-load hook, installed first): %s", ok ? "ON" : "OFF (install failed)");
    }
    if (g_playerMode && g_feat.sessionFile && g_shexpDir[0]) {
        // session.h: the launcher's "last game ended unexpectedly" marker. The game's own exits are TerminateProcess on
        // itself, so the import is wrapped first; without it a normal quit would look like a crash, so no marker then.
        void* orig = nullptr;
        if (patch_iat(eng, "KERNEL32.dll", "TerminateProcess", (void*)sess::terminate_wrap, &orig)) {
            if (orig) sess::g_realTerminate = (sess::TerminateProcess_t)orig;
            sess::g_isWorld = []() { return g_phase.gameTicks > 0; };
            sess::g_log = [](const char* m) { logf("%s", m); };
            // the crash record's location (GitHub issue 8): our module (a fail-fast skips its frames), our version, the
            // thread roles, the engine's and Lua's names
            GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)&sess::filter, &sess::g_self);
            sess::g_version = SHEXP_HOOK_VERSION;
            sess::g_threadRole = [](DWORD tid) -> const char* { return tid == g_serverTid ? "server" : tid == g_renderTid ? "render" : "other"; };
            sess::add_module((HMODULE)eng); sess::add_module(GetModuleHandleW(L"lua-5.1.5.dll"));
            if (!sess::start(g_shexpDir)) logf("session.json: could not write %ls\\session.json -> off", g_shexpDir);
        } else logf("session.json: REFUSED (no TerminateProcess import in stonehearthd.dll) -> off");
    }
    if (g_feat.startProbe) start_probe_install(eng);       // first: the stall can already be running while we install
    // mh_early: the mod hash hooks before every other patch. The engine's first mod scan starts at its "Initializing crash
    // reporter" line, ~0.15-0.2 s after process start; with these hooks installed after the pipeline and UI patches below,
    // the first folder hash came only 9-13 ms after them (A1 timing check 2026-11-26, docs\distribution_architecture.md).
    auto processAgeMs = []() -> double {
        FILETIME cr, ex, ke, us, now;
        if (!GetProcessTimes(GetCurrentProcess(), &cr, &ex, &ke, &us)) return -1;
        GetSystemTimeAsFileTime(&now);
        return (double)(((ULARGE_INTEGER&)now).QuadPart - ((ULARGE_INTEGER&)cr).QuadPart) / 1e4;
    };
    bool lfDone = false;
    double mhAgeMs = -1;
    if (g_feat.mhEarly && g_feat.modHashCache) { mhAgeMs = processAgeMs(); lf_install((uint8_t*)eng); lfDone = true; }
    else lf_gate_release("mh_early off: the hash hooks follow at ~3 s");   // load_fixes.h: the engine must not wait for them
    // gfx.h part 1 (settings + PipelineResource vtable) before anything else, and before mh_early's 3 s wait: the
    // engine loads the high-quality pipeline ~5 s after start, and only a load the hook sees can carry render scale /
    // AO / GI, now or after a settings change (playtest.md note 11). The rest of gfx installs below as before.
    if (g_feat.gfx && !gfx::install_pipeline((uint8_t*)eng)) logf("gfx: pipeline load hook not installed (see above)");
    // The UI's browser factory, also before mh_early's 3 s wait: the client creates its browser ~3-4 s after start, and
    // installed after the wait the patch sometimes came too late (2026-11-23, a Modern run: no ShUiHost, the engine's
    // own Chrome 54 with its DevTools port open). Settings page choices first (user_settings.json).
    uiremote::g_wineSafe = g_platSafe.active;               // platform.h: under Wine with wine_safe=1 Modern is skipped (Classic at once)
    uiremote::ApplyUserSettings(g_feat.uiHost, g_feat.uiGpuRaster);
    // The UI's DevTools (unauthenticated CDP on 127.0.0.1; pre-beta review item 7, security review M1), ShUiHost's and
    // the engine's own Chrome 54 alike: dev runs keep it (the game-test tools drive the UI through port 1338), player
    // installs only with ui_devtools=1 (features.user.ini).
    const bool uiDevtools = g_feat.uiDevtools < 0 ? !g_playerMode : g_feat.uiDevtools != 0;
    const bool uiModern = g_feat.uiHost && uiremote::Install(g_feat.uiGpuRaster, uiDevtools);   // before the client creates its browser
    if (!uiModern) uiremote::GuardChrome54(uiDevtools);   // Classic: Chrome 54 gets the DevTools port only with ui_devtools
    // al_sources: also before the 3 s wait. OpenAL reads its config once, at the first ALC call (the AudioManager opens
    // the device at client start); openal32.dll is a static import, so it is mapped already. A later install would race it.
    als_install();
    if (lfDone) {
        // mh_early=1: loaded at process start (the Lua DLL, or the injector right after the engine dlls were mapped)
        // instead of 3 s later. The mod hash hooks went in above, before the engine's first mod scan; everything else
        // follows after the injector's old 3 s, as before.
        logf("mh_early: mod hash hooks installed %.0f ms after process start (before the pipeline / UI patches, now %.0f ms); "
             "the rest of the hook follows in 3 s", mhAgeMs, processAgeMs());
        // The Lua allocator too, before the engine can start Lua (~3 s after start): installed after the wait it raced
        // the engine's first Lua allocations (play-test note 15). Only this early install may use the large-block heap.
        if (g_feat.luaAlloc > 0) {
            bool ok = lua_alloc_install(eng, true);
            logf("lua allocator (slab heap for blocks <= 512 B): %s", ok ? "ON (early)" : "OFF (install failed)");
        }
    }
    // lt_uaf_guard's live LuaThread set (lt_guard.h step 1: the LuaThread dtor + ctor hooks): here, before the wait, in
    // every start mode. The engine makes LuaThreads once the server runs Lua; after the wait, among ~30 other detours, a
    // fast load had made 5 before the ctor hook (night run 5 item 18a 2026-12-05: REFUSED, the guard off all game). The
    // engine's id counter still decides: a later start (the injector without mh_early) refuses as before. Wrappers: below.
    ltg_install_set((uint8_t*)eng, processAgeMs());
    if (lfDone) {
        Sleep(3000);
    } else {
        // mh_early off, but loaded early (the Lua DLL starts us at process start, not the injector ~3 s later): every
        // patch below was made for the injector's timing, so wait until the process is ~3 s old as before
        double ageMs = processAgeMs();
        if (ageMs >= 0 && ageMs < 3000) {
            logf("loaded %.0f ms after process start (mh_early off): the hooks follow at ~3 s, as with the injector", ageMs);
            Sleep((DWORD)(3000 - ageMs));
        }
    }
    // The UI asks .../stonehearth_expanded_hook/uistatus: fallback warnings (also when ShUiHost never started) and the Windows
    // version for the Settings page (Modern needs Windows 10+), so it is answered with ui_host off too. .../uiretry: the
    // Settings page picked Modern again after a remembered failure (ui_remote.h RetryModern).
    brand::g_uiStatus = &uiremote::StatusCode;
    brand::g_uiRetry = &uiremote::RetryModern;
    openurl::install();                                // open_url.h: .../open_url/<name> -> a fixed support link in the default browser
    brand::g_openUrlCmd = &openurl::ui_cmd;
    logf("ui status for the UI (uistatus): %s", brand::install((uint8_t*)eng, g_feat.uiBrand) ? "ON" : "OFF (hook failed)");
    if (g_feat.baseHashSame) basehash::install((uint8_t*)eng);   // base_hash.h: load gate call 0x75F26A + .../hashsame (same dispatcher)
    else logf("base_hash_same=0: the load gate and the Different Mods window keep the stock hash rules");
    if (g_feat.discord)                                    // discord.h: rides on the same dispatcher hook (installed just above)
        logf("discord presence (UI prefix .../presence; local Discord pipe only; start card \"Starting the game\" now, "
             "unless SHEXP_NO_USER_SETTINGS=1): %s",
             (brand::g_orig && discord::install((uint8_t*)eng, g_feat.discordJoin, g_feat.discordJoinFlash)) ? "ON" : "OFF (dispatcher hook missing)");
    if (g_feat.reportNames)                                // names_file.h: the same dispatcher hook; files only in player installs
        logf("names.txt for bug reports (UI prefix .../names, written at load / save / rename): %s",
             !brand::g_orig ? "OFF (dispatcher hook missing)"
                            : (namesf::install(g_playerMode ? g_shexpDir : nullptr) ? "ON (<game>\\stonehearth_expanded\\names.txt)" : "off in dev runs (answered \"off\")"));
    else logf("report_names=0: no names.txt (the launcher's report says hearthling names are not removed)");
    if (g_feat.windowIcon) {                               // window_icon.h: our icon on the game window (taskbar, title bar, Alt+Tab)
        wchar_t dllDir[MAX_PATH] = {};
        HMODULE self = nullptr;
        if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                               (LPCWSTR)&winicon::install, &self) && GetModuleFileNameW(self, dllDir, MAX_PATH)) {
            if (wchar_t* slash = wcsrchr(dllDir, L'\\')) *slash = 0;
        }
        winicon::install(dllDir);
    } else logf("window_icon=0: the game window keeps the game's own icon");
    p_lua_getstack = (lua_getstack_t)GetProcAddress(lua, "lua_getstack");
    p_lua_getinfo = (lua_getinfo_t)GetProcAddress(lua, "lua_getinfo");
    if (!p_lua_getstack || !p_lua_getinfo) { logf("REFUSED: lua debug exports missing"); lstatus::stage(lstatus::Refused, 4, L"lua-5.1.5.dll lacks the expected exports"); return 0; }
    logf("lua panic report: %s", lpr::install(lua));        // lua_panic_report.h (diagnostics only: runs when the game is ending anyway)
    p_lua_sethook = (lua_sethook_t)GetProcAddress(lua, "lua_sethook");
    if (g_feat.memBreakdown || g_feat.gcIdlePause || g_feat.gcLoadBurst || g_feat.clientGcIdlePause || g_feat.clientGcDebtCapKb) p_lua_gc = (lua_gc_t)GetProcAddress(lua, "lua_gc");   // also gc_idle_pause + client_gc_idle_pause (LUA_GCDUE), gc_load_burst
    if (g_feat.luaHeapCensus > 0) {                         // lua_heap_census: our source build's export (installed with the idle GC loop patch)
        p_heapcensus = (heapcensus_t)GetProcAddress(lua, "radiant_heapcensus");
        if (!p_heapcensus) logf("lua_heap_census: OFF - the lua dll has no radiant_heapcensus (the original dll, or an older source build)");
    }
    p_lua_gethook = (lua_gethook_t)GetProcAddress(lua, "lua_gethook");
    if (!p_lua_sethook || !p_lua_gethook) { p_lua_sethook = nullptr; logf("WARNING: lua_sethook/gethook missing; Lua sampler off"); }
    g_sampleMinTicks = (int64_t)(g_qpf.QuadPart * kSampleMinIntervalMs / 1000.0);
    if (g_feat.luaAlloc > 0) {                              // first: the earlier, the fewer blocks stay in the engine pools
        if (!g_luaAllocTried) {                              // (not installed early above: mh_early off or no mod hash cache)
            bool ok = lua_alloc_install(eng, false);
            logf("lua allocator (slab heap for blocks <= 512 B): %s", ok ? "ON (late)" : "OFF (install failed)");
        }
    } else if (g_feat.memBreakdown) lua_alloc_bind(eng);    // engine pool census only
    if (g_feat.engAlloc) {                                 // early too: every later engine allocation goes to mimalloc
        if (g_feat.nativeHeapKb > 0) logf("eng_alloc: REFUSED (native_heap profiler uses the same IAT entries)");
        else {
            g_procHeap = GetProcessHeap();
            g_eaPatched = new std::unordered_set<HMODULE>();
            g_engModule = eng;
            int n = ea_patch_modules(eng);
            logf("eng_alloc (engine malloc/new on mimalloc %d.%d): %s, %d module(s) routed", mi_version() / 100, mi_version() % 100,
                 p_eaHeapAlloc ? "ON" : "OFF (engine HeapAlloc import not found)", n);
        }
    }

    g_slowStacks = open_run_file(L"slow_stacks.txt", L"w");
    g_iterSlow = open_run_file(L"slow_iterations.tsv", L"w");
    g_timeline = open_run_file(L"timeline.tsv", L"w");
    if (g_iterSlow) {
        fprintf(g_iterSlow, "time\titer_ms\tidle_before_ms");
        for (int i = 1; i < PH_COUNT; i++) fprintf(g_iterSlow, "\t%s_ms", kPhaseNames[i]);
        fputs("\tgc_atomic_ms\n", g_iterSlow); fflush(g_iterSlow);
    }
    if (g_timeline) {
        fprintf(g_timeline, "t_s\twall_ms\titerations\tgame_ticks\tstarved_ticks");
        for (int i = 1; i < PH_COUNT; i++) fprintf(g_timeline, "\t%s_ms", kPhaseNames[i]);
        fprintf(g_timeline, "\tidle_ms\tab_mode\tgc_atomic_ms\n"); fflush(g_timeline);
    }
    g_slow = open_run_file(L"slow_updates.tsv", L"w");
    if (g_slow) { fprintf(g_slow, "time\tupdate_ms\talias_calls\talias_ms\talias_misses\ttop_sites(calls/ms)...\n"); fflush(g_slow); }

    if (g_feat.alias || g_feat.sampler) {
        if (patch_iat(eng, "lua-5.1.5.dll", "lua_tolstring", (void*)hk_lua_tolstring, (void**)&p_lua_tolstring_orig))
            logf("IAT hooked lua_tolstring (orig %p)", p_lua_tolstring_orig);
        else
            logf("WARNING: lua_tolstring IAT entry not found; Lua call sites unavailable");
    }
    if (!g_feat.sampler) p_lua_sethook = nullptr;   // maybe_install_sampler() becomes a no-op

    auto at = [&](const Site& s) { return (uint8_t*)eng + s.rva; };
    // instTo: the detour's "original" slot is written BEFORE the jump goes live (install_hook trampOut). The old
    // `x = (T)inst(site, detour)` assigned it only after the patch, so a thread entering the function in between called a
    // null original: hk_phase<PH_GC> on the client thread, whose Lua GC runs every frame once rendering starts
    // (playtest.md note 16: 2 of 12 starts crashed at address 0, stonehearth_expanded.dll+0x2404c on the stack). The plain inst()
    // is gone so that no new install can repeat it; every hook here passes its own slot.
    auto instTo = [&](const Site& s, void* detour, void** slot) { return install_hook(at(s), s.expect, s.stolen, detour, s.name, slot); };
    auto instGated = [&](const Site& s, void* detour, volatile LONG* gate) -> void* {   // detour only while *gate != 0
        void** slot = nullptr; void* stub = make_gate(gate, detour, &slot);
        return stub ? install_hook(at(s), s.expect, s.stolen, stub, s.name, slot) : nullptr;
    };
    if (g_feat.alias)  p_resolve_orig = (resolve_t)instTo(kSiteResolveAlias, (void*)hk_resolve, (void**)&p_resolve_orig);
    if (g_feat.update) p_update_orig = (luaupdate_t)instTo(kSiteLuaUpdate, (void*)hk_lua_update, (void**)&p_update_orig);
    if (g_feat.phases) {   // install the inner phases first, the iteration wrapper last
        g_phaseOrig[PH_MSG]         = (gen4_t)instTo(kSiteMsgs,   (void*)hk_phase<PH_MSG>, (void**)&g_phaseOrig[PH_MSG]);
        g_phaseOrig[PH_TICK]        = (gen4_t)instTo(kSiteTick,   (void*)hk_phase<PH_TICK>, (void**)&g_phaseOrig[PH_TICK]);
        g_phaseOrig[PH_TIMERS_GAME] = (gen4_t)instTo(kSiteTimers, (void*)hk_phase<PH_TIMERS_GAME>, (void**)&g_phaseOrig[PH_TIMERS_GAME]);
        g_phaseOrig[PH_PHYS]        = (gen4_t)instTo(kSitePhys,   (void*)hk_phase<PH_PHYS>, (void**)&g_phaseOrig[PH_PHYS]);
        g_phaseOrig[PH_JOBS]        = (gen4_t)instTo(kSiteJobs,   (void*)hk_phase<PH_JOBS>, (void**)&g_phaseOrig[PH_JOBS]);
        g_phaseOrig[PH_TRACES]      = (gen4_t)instTo(kSiteTraces, (void*)hk_phase<PH_TRACES>, (void**)&g_phaseOrig[PH_TRACES]);
        g_phaseOrig[PH_NET]         = (gen4_t)instTo(kSiteNet,    (void*)hk_phase<PH_NET>, (void**)&g_phaseOrig[PH_NET]);
        g_phaseOrig[PH_GC]          = (gen4_t)instTo(kSiteGc,     (void*)hk_phase<PH_GC>, (void**)&g_phaseOrig[PH_GC]);
        g_phaseOrig[PH_IDLEWAIT]    = (gen4_t)instTo(kSiteIdle,   (void*)hk_phase<PH_IDLEWAIT>, (void**)&g_phaseOrig[PH_IDLEWAIT]);
        if (g_feat.clientGcIdlePause || g_feat.clientGcDebtCapKb) {   // client_gc_idle_pause / client_gc_debt_cap_kb: in hk_phase<PH_GC>, which the client's per-frame GC loop calls reach
            g_cgcOn = g_phaseOrig[PH_GC] != nullptr && p_lua_gc != nullptr;
            logf("client_gc_idle_pause=%d (1: the client's per-frame Lua GC loop runs only while a cycle is due; pause %d%%), "
                 "client_gc_debt_cap_kb=%d, client_gc_max_wait_s=%d: %s", g_feat.clientGcIdlePause, g_feat.gcPause > 0 ? g_feat.gcPause : 125, g_feat.clientGcDebtCapKb, g_feat.clientGcMaxWaitS, g_cgcOn ? "ON" : (p_lua_gc ? "OFF (GC loop hook refused)" : "OFF (lua_gc not found in the lua dll)"));
        }
        if (g_feat.gapProbe) {   // gap_probe.h: children first, the frame last (each detour passes through until the frame's is in)
            int ok = 0;
            for (int i = gapp::G_N - 2; i >= 0; i--)
                if (instTo(gapp::kSites[i], gapp::detour(i), (void**)&gapp::g_orig[i])) ok++;
            gapp::link_shared();
            logf("gap_probe: %d of %d hooks in - the server frame outside LoopIteration is split (summary.txt gap_*, hook.log every 60 s)",
                 ok, (int)gapp::G_N - 1);
        }
    }
    else if (g_feat.gapProbe) logf("gap_probe: needs phases=1 - off");
    if (g_feat.sleep) {
        if (patch_iat(eng, "KERNEL32.dll", "Sleep", (void*)hk_Sleep, (void**)&p_Sleep_orig)) logf("IAT hooked Sleep");
        else logf("WARNING: Sleep IAT entry not found");
    }
    {   // current global timer resolution (100 ns units)
        typedef LONG (NTAPI* NtQTR)(PULONG, PULONG, PULONG);
        auto q = (NtQTR)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "NtQueryTimerResolution");
        ULONG mn = 0, mx = 0, cur = 0;
        if (q && q(&mn, &mx, &cur) == 0) logf("timer resolution: current %.3f ms (coarsest %.3f, finest %.3f)", cur / 1e4, mn / 1e4, mx / 1e4);
    }
    if (g_feat.jobs) {
        g_engBase = (uintptr_t)eng;
        void* jobDetours[JB_COUNT] = { (void*)hk_job<0>, (void*)hk_job<1>, (void*)hk_job<2>, (void*)hk_job<3>, (void*)hk_job<4>,
                                       (void*)hk_job<5>, (void*)hk_job<6>, (void*)hk_job<7>, (void*)hk_job<8> };
        for (int j = 0; j < JB_COUNT; j++) g_jobOrig[j] = (gen4_t)instTo(kJobSites[j], jobDetours[j], (void**)&g_jobOrig[j]);
        g_taskletWorkOrig = (gen4_t)instTo(kSiteTaskletWork, (void*)hk_tasklet_work, (void**)&g_taskletWorkOrig);
        g_jobsTimeline = open_run_file(L"jobs_timeline.tsv", L"w");
        if (g_jobsTimeline) {
            fprintf(g_jobsTimeline, "t_s\tgame_ticks\tjobs_phase_ms");
            for (int j = 0; j < JB_COUNT; j++) fprintf(g_jobsTimeline, "\t%s_ms", kJobSites[j].name);
            fputc('\n', g_jobsTimeline); fflush(g_jobsTimeline);
        }
    }
    if (g_feat.astarProbe && g_feat.jobs && g_jobOrig[JB_ASTAR]) {
        g_feat.astarParallel = 0;                          // probe = observation only
        g_engBase = (uintptr_t)eng;
        g_migOrig[MIG_SOLVED]    = (gen4_t)instTo(kSiteSolved,     (void*)hk_probe_handler<MIG_SOLVED>, (void**)&g_migOrig[MIG_SOLVED]);
        g_migOrig[MIG_EXHAUSTED] = (gen4_t)instTo(kSiteExhausted,  (void*)hk_probe_handler<MIG_EXHAUSTED>, (void**)&g_migOrig[MIG_EXHAUSTED]);
        g_tileCreateOrig = (gen4_t)instTo(kSiteTileCreate, (void*)hk_probe_nav_create, (void**)&g_tileCreateOrig);
        g_tileIterOrig   = (gen4_t)instTo(kSiteTileIter,   (void*)hk_probe_nav_iter, (void**)&g_tileIterOrig);
        int stubs = (g_migOrig[MIG_SOLVED] && g_migOrig[MIG_EXHAUSTED] && g_tileCreateOrig && g_tileIterOrig) ? install_lua_guard_stubs(eng, &g_alwaysOne) : 0;
        logf("A* probe: %s (lua guard stubs %d)", stubs ? "ON" : "OFF - a hook failed", stubs);
        if (!stubs) g_feat.astarProbe = false;
    }
    if (g_feat.jsonFix) {                                  // UI-stuck / JSON corruption fix (independent of everything else)
        json_fix_init();
        g_jsonReleaseOrig = (gen4_t)instTo(kSiteJsonRelease, (void*)hk_json_release, (void**)&g_jsonReleaseOrig);
        if (g_jsonReleaseOrig) json_pin_statics();
        logf("json_fix (pin shared static JSON nodes): %s", g_jsonReleaseOrig ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.memBreakdown) {                             // memory breakdown: observe CachingAllocator instances (gated, ~free)
        if (!g_cAllocOrig) g_cAllocOrig = (gen4_t)instGated(kSiteCAlloc, (void*)hk_calloc, &g_allocGate);
        if (!g_cFreeOrig)  g_cFreeOrig  = (gen4_t)instGated(kSiteCFree,  (void*)hk_cfree, &g_allocGate);
        logf("mem breakdown: allocator observe %s, lua_gc %s", g_cAllocOrig ? "ON" : "OFF (hook failed)", p_lua_gc ? "ON" : "OFF");
    }
    if (g_feat.scLog) {                                    // spatial cache creation log
        g_scFile = open_run_file(L"spatial_caches.tsv", L"w");
        if (g_scFile) { fprintf(g_scFile, "t_s\tn\tdescription\tfilter_key\tlua_stack\n"); fflush(g_scFile); }
        g_scCreateOrig = (gen6_t)instTo(kSiteCreateSpatialCache, (void*)hk_create_spatial_cache, (void**)&g_scCreateOrig);
        logf("spatial cache creation log: %s", g_scCreateOrig ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.traceRegistry > 0) {                        // dm trace leak: census / prune of buffered trace lists
        g_engBase = (uintptr_t)eng;
        g_trFile = open_run_file(L"trace_registry.tsv", L"w");
        if (g_trFile) { fprintf(g_trFile, "t_s\tstore\tcategory\ttracer_or_store\twhat\twalk_ok\tprune\tobjects\tentries\texpired\tpruned\tblocks_freed\tlongest_list\twalk_ms\n"); fflush(g_trFile); }
        logf("dm trace leak fix: %s (prune after %d s)", g_feat.traceRegistry >= 2 ? "census + PRUNE server store" : "census only", g_feat.tracePruneAfterS);
    }
    if (g_feat.frcPrune > 0) {                             // FilterResultCache dead-entity entries (needs the frame hook)
        g_engBase = (uintptr_t)eng;
        g_frcList = new std::vector<uintptr_t>(); g_frcList->reserve(4096);
        g_frcDtorOrig = (gen4_t)instTo(kSiteFrcDtor, (void*)hk_frc_dtor, (void**)&g_frcDtorOrig);            // dtor first: never miss a destroy
        g_frcCtorOrig = g_frcDtorOrig ? (gen4_t)instTo(kSiteFrcCtor, (void*)hk_frc_ctor, (void**)&g_frcCtorOrig) : nullptr;
        bool ok = g_frcDtorOrig && g_frcCtorOrig && g_feat.phases;
        if (!ok) g_feat.frcPrune = 0;
        g_frcFile = ok ? open_run_file(L"frc_prune.tsv", L"w") : nullptr;
        if (g_frcFile) { fprintf(g_frcFile, "t_s\tfrcs\tentities\tmax_entity_id\tvisited\tdead\tpruned\tentries_after\tframes\tsweep_ms\tfrc_created\tfrc_destroyed\tfrc_skipped\n"); fflush(g_frcFile); }
        logf("frc prune (dead-entity cache entries): %s", ok ? (g_feat.frcPrune >= 2 ? "PRUNE" : "census only") : "OFF (hook failed or phases off)");
    }
    if (g_feat.callocBigKb > 0) {                          // CachingAllocator big-block cache bypass
        g_engNew = (eng_new_t)((uint8_t*)eng + kRvaEngOperatorNew);
        g_engFree = (eng_free_t)((uint8_t*)eng + kRvaEngFreeBase);
        g_bigMin = (uint64_t)g_feat.callocBigKb * 1024; if (g_bigMin < 0x200) g_bigMin = 0x200;
        g_cFreeBigOrig = (gen4_t)instTo(kSiteCFreeBig, (void*)hk_cfree_big, (void**)&g_cFreeBigOrig);          // free first
        g_cAllocBigOrig = g_cFreeBigOrig ? (gen4_t)instTo(kSiteCAllocBig, (void*)hk_calloc_big, (void**)&g_cAllocBigOrig) : nullptr;
        logf("calloc big-block bypass (>= %d KB): %s", g_feat.callocBigKb, g_cAllocBigOrig ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.qbUnique) {                                 // particle "qb" geometry reload leak
        const char* nm = (const char*)((uint8_t*)eng + kRvaQbName);
        if (nm[0] == 'q' && nm[1] == 'b' && nm[2] == 0) {
            g_qbName = (uintptr_t)nm;
            g_instGeoOrig = (gen6_t)instTo(kSiteCreateInstGeo, (void*)hk_create_inst_geo, (void**)&g_instGeoOrig);
        }
        logf("particle qb unique names: %s", g_instGeoOrig ? "ON" : "OFF (name check or hook failed)");
    }
    if (g_feat.cloneFree) {                                // cubemitter instancing clone leak
        g_instNodeDtorOrig = (gen4_t)instTo(kSiteInstNodeDtor, (void*)hk_instnode_dtor, (void**)&g_instNodeDtorOrig);
        logf("cubemitter clone free: %s", g_instNodeDtorOrig ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.astarLog && g_feat.jobs && !g_feat.astarParallel && !g_feat.astarProbe) {   // A* attribution
        g_pfs = new std::unordered_map<uintptr_t, PfRec>(); g_pfs->reserve(1 << 14);
        g_pfSites = new std::unordered_map<std::string, PfSite*>();
        g_rs = new std::unordered_map<uint64_t, RsAgg>();
        g_rep = new std::unordered_map<uint64_t, RepEnt>(); g_rep->reserve(1 << 16);
        g_astarLogOn = true;                               // before the hooks: Lua state tracking + Work accounting
        // astar_log=2 + pf_zombie_fix (no pf_zombie probe): the zombie fix keeps its dtor / start / destroy() hooks and they
        // call the attribution code, instead of astar_log turning the fix off (it changes the A* demand we want to measure).
        bool chainZb = g_feat.astarLog >= 2 && g_feat.pfZombieFix && !g_feat.pfZombie && g_feat.astarParallel != 1;
        bool dtorOk;
        if (chainZb) {
            g_astarChainZb = true;                         // before the dtor hook goes live (it reads this)
            install_hook(at(kSitePfDtor), kSitePfDtor.expect, kSitePfDtor.stolen, (void*)hk_pz_dtor, "AStarPathFinder::dtor (astar_log=2 + pf_zombie_fix)", (void**)&g_pzDtorOrig);
            dtorOk = g_pzDtorOrig != nullptr;
            if (!dtorOk) g_astarChainZb = false;
        } else {
            g_pfDtorOrig = (gen4_t)instTo(kSitePfDtor, (void*)hk_pf_dtor, (void**)&g_pfDtorOrig);
            dtorOk = g_pfDtorOrig != nullptr;
        }
        g_pfCtorOrig = dtorOk ? (gen4_t)instTo(kSitePfCtor, (void*)hk_pf_ctor, (void**)&g_pfCtorOrig) : nullptr;
        g_pfPopOrig = (gen4_t)instTo(kSitePfPop, (void*)hk_pf_pop, (void**)&g_pfPopOrig);   // before OnExhausted: cost-bound detection needs it
        g_pfSolvedOrig = (gen4_t)instTo(kSiteSolved, (void*)hk_pf_solved, (void**)&g_pfSolvedOrig);
        g_pfExhaustedOrig = g_pfPopOrig ? (gen4_t)instTo(kSiteExhausted, (void*)hk_pf_exhausted, (void**)&g_pfExhaustedOrig) : nullptr;
        g_pfRestartOrig = (gen4_t)instTo(kSitePfRestart, (void*)hk_pf_restart, (void**)&g_pfRestartOrig);
        g_astarBook = g_feat.astarLogBook && g_pfCtorOrig && g_pfPopOrig && g_pfSolvedOrig && g_pfExhaustedOrig && g_pfRestartOrig;
        logf("A* attribution booking: %s", g_astarBook ? "astar_log_book=1 (slice split at each outcome; outcome handlers on their own row)"
                                                      : g_feat.astarLogBook ? "old (astar_log_book needs the ctor / pop / solved / exhausted / restart hooks)"
                                                                            : "old (astar_log_book=0)");
        if (!g_astarChainZb) g_pfStartOrig = (gen4_t)instTo(kSitePfStart, (void*)hk_pf_event<3>, (void**)&g_pfStartOrig);   // chain: the zombie fix's start hook counts
        g_topoWakeOrig = (gen4_t)instTo(kSiteTopoWake, g_feat.topoWakeFix ? (void*)hk_topo_wake_fast : (void*)hk_topo_wake, (void**)&g_topoWakeOrig);
        logf("A* attribution%s: ctor %s dtor %s pop %s solved %s exhausted %s restart %s start %s topology-wake %s%s",
             g_feat.astarLog >= 2 ? " (astar_log=2: action keys + 10-s history astar_history.tsv)" : "", g_pfCtorOrig ? "ok" : "-", dtorOk ? "ok" : "-",
             g_pfPopOrig ? "ok" : "-", g_pfSolvedOrig ? "ok" : "-", g_pfExhaustedOrig ? "ok" : "-", g_pfRestartOrig ? "ok" : "-",
             g_astarChainZb ? "via zombie fix" : g_pfStartOrig ? "ok" : "-", g_topoWakeOrig ? "ok" : "-",
             g_astarChainZb ? "; pf_zombie_fix stays ON (shared dtor / start / destroy hooks)" : chainZb ? "; chain FAILED (dtor hook)" : "");
        if (g_feat.astarSkipProbe) {                       // observe only; needs every outcome hook of astar_log=2
            if (g_feat.astarLog >= 2 && g_pfCtorOrig && g_pfPopOrig && g_pfSolvedOrig && g_pfExhaustedOrig && g_pfRestartOrig) {
                g_dc = new std::unordered_map<uint64_t, DcAgg>();
                g_dstChangedOrig = (gen4_t)instTo(kSiteDstChanged, (void*)hk_dst_changed, (void**)&g_dstChangedOrig);
                if (g_dstChangedOrig) g_spOn = true;       // last: the pop / restart hooks are live already and read it
                logf("A* skip probe (bbox restarts: would continuing have been exact?): %s", g_spOn ? "ON" : "OFF (OnDstChanged hook failed)");
                if (g_spOn && g_feat.astarSkipProbe >= 2) {   // + did the notified destination region change? (4 MB baseline table)
                    g_rc = new std::unordered_map<uint64_t, RcRow>();
                    g_rcTab = (RcSlot*)calloc((size_t)1 << kRcBits, sizeof(RcSlot));
                    g_rcOn = g_rcTab != nullptr;
                    logf("A* dst region probe (per-destination region hash at OnDstChanged): %s", g_rcOn ? "ON" : "OFF (no memory)");
                }
            } else logf("A* skip probe: OFF (needs astar_log=2 with all of its hooks)");
        }
        if (g_feat.astarWasteProbe) {                      // observe only; needs every outcome hook of astar_log=2
            if (g_feat.astarLog >= 2 && g_pfCtorOrig && g_pfPopOrig && g_pfSolvedOrig && g_pfExhaustedOrig && g_pfRestartOrig) {
                aw_init();
                const bool gt = patch_iat(eng, "lua-5.1.5.dll", "lua_gettop", (void*)hk_aw_gettop, (void**)&p_awGettopOrig);
                if (gt) g_awRemoveDstOrig = (gen4_t)instTo(kSiteAwRemoveDst, (void*)hk_aw_remove_dst, (void**)&g_awRemoveDstOrig);
                g_awOn = true;                             // last: the pop / outcome hooks are live already and read it
                logf("A* waste probe (cancel causes by Lua stack, exact reuse of same-key repeats): ON; cancel stacks %s",
                     gt && g_awRemoveDstOrig ? "ON (lua_gettop IAT + remove_destination hook)" : gt ? "OFF (remove_destination hook failed)" : "OFF (lua_gettop IAT entry not found)");
            }
        }
    }
    else if (g_feat.astarSkipProbe) logf("A* skip probe: OFF (needs astar_log=2, jobs=1, astar_parallel=0, astar_probe=0)");
    if (g_feat.astarWasteProbe && !g_awOn) logf("A* waste probe: OFF (needs astar_log=2, jobs=1, astar_parallel=0, astar_probe=0)");
    if ((g_feat.pfZombie || g_feat.pfZombieFix) && (!g_feat.astarLog || g_astarChainZb) && g_feat.astarParallel != 1 && !g_feat.astarProbe) {
        // A* pathfinder zombie probe (pf_zombie) and/or destroyed-pathfinder listener fix (pf_zombie_fix): shared hooks.
        // Order: destructor (forget), re-arm points (start / add_destination / set_source), destroy() (mark), handler (skip).
        if (g_feat.pfZombie) {
            g_pz = new std::unordered_map<uintptr_t, PzRec>(); g_pz->reserve(1 << 14);
            g_pzSites = new std::unordered_map<std::string, PzSite*>();
            g_pzOnEarly = true;                            // Lua state tracking (tolstring hook) before the ctor hook goes live
            g_pzOn = true;
        }
        if (g_feat.pfZombieFix) { g_zb = new std::unordered_set<uintptr_t>(); g_zb->reserve(1 << 14); g_zbOn = true; }
        if (!g_pzDtorOrig)                                 // astar_log=2 chain installed it already
            install_hook(at(kSitePfDtor), kSitePfDtor.expect, kSitePfDtor.stolen, (void*)hk_pz_dtor, "AStarPathFinder::dtor (pf_zombie)", (void**)&g_pzDtorOrig);
        bool base = g_pzDtorOrig != nullptr;
        if (base && g_pzOn) {
            install_hook(at(kSitePfCtor), kSitePfCtor.expect, kSitePfCtor.stolen, (void*)hk_pz_ctor, "AStarPathFinder::ctor (pf_zombie)", (void**)&g_pzCtorOrig);
            if (!g_pzCtorOrig) g_pzOn = false;
        }
        if (base && g_zbOn) {
            install_hook(at(kSitePfStart), kSitePfStart.expect, kSitePfStart.stolen, (void*)hk_zb_start, "AStar::start (zombie fix)", (void**)&g_zbStartOrig);
            install_hook(at(kSitePfAddDst), kSitePfAddDst.expect, kSitePfAddDst.stolen, (void*)hk_zb_add_dst, kSitePfAddDst.name, (void**)&g_zbAddDstOrig);
            install_hook(at(kSitePfSetSrc), kSitePfSetSrc.expect, kSitePfSetSrc.stolen, (void*)hk_zb_set_src, kSitePfSetSrc.name, (void**)&g_zbSetSrcOrig);
            if (!g_zbStartOrig || !g_zbAddDstOrig || !g_zbSetSrcOrig) g_zbOn = false;   // never skip without the re-arm checks
        }
        if (base && g_pzOn) {                              // probe only: destination region rebuild statistics
            g_pzEnt = new std::unordered_map<uint64_t, PzEnt>(); g_pzEnt->reserve(1 << 16);
            install_hook(at(kSiteDstRebuild), kSiteDstRebuild.expect, kSiteDstRebuild.stolen, (void*)hk_pz_rebuild, kSiteDstRebuild.name, (void**)&g_pzRebuildOrig);
        }
        if (base && (g_pzOn || g_zbOn)) {
            install_hook(at(kSitePfDestroy), kSitePfDestroy.expect, kSitePfDestroy.stolen, (void*)hk_pz_destroy, kSitePfDestroy.name, (void**)&g_pzDestroyOrig);
            install_hook(at(kSiteIpfDestroy), kSiteIpfDestroy.expect, kSiteIpfDestroy.stolen, (void*)hk_pz_ipf_destroy, kSiteIpfDestroy.name, (void**)&g_pzIpfDestroyOrig);
            install_hook(at(kSiteDstAdjChanged), kSiteDstAdjChanged.expect, kSiteDstAdjChanged.stolen, (void*)hk_pz_dst_handler, kSiteDstAdjChanged.name, (void**)&g_pzDstHandlerOrig);
        }
        if (!base) { g_pzOn = false; g_zbOn = false; }
        logf("A* zombie probe %s, destroyed-pathfinder fix %s: ctor %s dtor %s destroy %s ipf-destroy %s dst-handler %s re-arm %s/%s/%s (A* work by state: %s)",
             g_pzOn ? "ON" : "off", g_zbOn ? "ON" : (g_feat.pfZombieFix ? "OFF (hook failed)" : "off"), g_pzCtorOrig ? "ok" : "-", g_pzDtorOrig ? "ok" : "-",
             g_pzDestroyOrig ? "ok" : "-", g_pzIpfDestroyOrig ? "ok" : "-", g_pzDstHandlerOrig ? "ok" : "-",
             g_zbStartOrig ? "ok" : "-", g_zbAddDstOrig ? "ok" : "-", g_zbSetSrcOrig ? "ok" : "-", g_feat.jobs ? "on" : "off (jobs=0)");
    } else if (g_feat.pfZombie || g_feat.pfZombieFix) logf("A* zombie probe / destroyed-pathfinder fix: OFF (needs astar_log=0, astar_parallel=0, astar_probe=0)");
    if (g_feat.cubeRound) {                                // Cube<double,3> -> Cube<int,3> with SSE4.1 rounding
        int cpu[4]; __cpuid(cpu, 1);
        bool sse41 = (cpu[2] >> 19) & 1;
        if (sse41) install_hook(at(kSiteCubeRound), kSiteCubeRound.expect, kSiteCubeRound.stolen, (void*)hk_cube_round, kSiteCubeRound.name, (void**)&g_cubeRoundOrig);
        logf("cube rounding (0x34ECC0, SSE4.1): %s%s", g_cubeRoundOrig ? "ON" : (sse41 ? "OFF (hook failed)" : "OFF (no SSE4.1)"),
             g_cubeRoundOrig && g_feat.cubeRound >= 2 ? " + verify every call" : "");
    }
    if (g_feat.regionIter)                                 // destination filter: region point iteration from cached int cubes
        install_hook(at(kSiteRegIterInc), kSiteRegIterInc.expect, kSiteRegIterInc.stolen, (void*)hk_regiter_inc, kSiteRegIterInc.name, (void**)&g_regIterIncOrig);
    if (g_feat.dstShare) {                                 // destination filter: reuse results for the same region + unchanged tiles
        g_ds = new (std::nothrow) DsSlot[DS_SLOTS]();
        g_dsScratch = new (std::nothrow) std::vector<DsTile>();
        if (!g_dsScratch) { delete[] g_ds; g_ds = nullptr; }
        if (!g_ds) logf("destination-region memo: no memory for %u slots", DS_SLOTS);
        if (g_ds && g_feat.dsCensus) g_dscShadow = (uint64_t*)calloc(kDscShadow, sizeof(uint64_t));   // before the hook goes live
        if (g_feat.dsCensus) logf("ds_census (destination memo miss classes): %s", g_dscShadow ? "ON" : "OFF (no memo or no memory)");
    }
    if (g_regIterIncOrig || g_ds)
        install_hook(at(kSiteDstFilter), kSiteDstFilter.expect, kSiteDstFilter.stolen, (void*)hk_dst_filter, kSiteDstFilter.name, (void**)&g_dstFilterOrig);
    if (g_feat.regionIter)
        logf("region iteration in the destination filter (0x65DAF0 / 0x36C420): %s%s",
             g_regIterIncOrig && g_dstFilterOrig ? "ON" : "OFF (hook failed)", g_feat.regionIter >= 2 ? " + verify every step" : "");
    if (g_feat.dstShare)
        logf("destination-region memo (0x65DAF0, %u slots, %.1f MB): %s%s", DS_SLOTS, DS_SLOTS * sizeof(DsSlot) / 1048576.0,
             g_ds && g_dstFilterOrig ? "ON" : "OFF (hook failed)", g_feat.dstShare >= 2 ? " + verify every hit" : "");
    if (g_feat.astarShrink) {                              // A* ClearNodes: give big bucket arrays back (memory section)
        g_cDealloc = (c_dealloc_t)((uint8_t*)eng + kRvaCDealloc);
        if (*(uint64_t*)((uint8_t*)eng + kRvaEmptyBucket) == 0)
            install_hook(at(kSiteAstarClear), kSiteAstarClear.expect, kSiteAstarClear.stolen, (void*)hk_astar_clear, kSiteAstarClear.name, (void**)&g_astarClearOrig);
        logf("A* table shrink (0xB3CD40, maps with more than %d buckets back to the empty constructed state): %s", g_feat.astarShrink,
             g_astarClearOrig ? "ON" : "OFF (hook failed or static bucket not empty)");
    }
    sp_install((uint8_t*)eng);                             // server_phases.h: sensor_dedup, sensor_tile_skip, phase_diag, phase_prof
    if (g_feat.flushProbe) fprobe::install((uint8_t*)eng); // flush_probe.h (after sp_install: its flush / round / pcall hooks)
    if (g_feat.saveProf || g_feat.saveGcLazy) svp::install((uint8_t*)eng, g_feat.saveProf, g_feat.saveGcLazy);   // save_prof.h
    if (g_feat.saveAsync) sva::install((uint8_t*)eng, g_feat.saveAsync);   // save_async.h
    if (g_feat.saveKeepOld) savekeep::install((uint8_t*)eng);             // save_keep.h: Client::Save 0x236855 + the save's done callback 0x247B2C
    else logf("save_keep_old=0: saving over a save deletes the old one first (stock)");
    if (g_feat.fastRef) {                                  // lua51 lapi.c luaA_ref / luaA_unref; both paths are equivalent, so any time is fine
        typedef int (*fastref_t)(int);
        HMODULE luaDll = GetModuleHandleW(L"lua-5.1.5.dll");
        fastref_t setFastRef = luaDll ? (fastref_t)GetProcAddress(luaDll, "radiant_fastref") : nullptr;
        if (setFastRef) setFastRef(1);
        logf("fast_ref (luaL_ref / luaL_unref without the API round trips; same refs, same registry): %s",
             setFastRef ? "ON" : "OFF (this lua-5.1.5.dll has no radiant_fastref)");
    }
    if (g_feat.cpcallReuse) {                              // lua51 lapi.c lua_cpcall; read per call, so any time is fine
        typedef int (*cpcmode_t)(int);
        HMODULE luaDll = GetModuleHandleW(L"lua-5.1.5.dll");
        cpcmode_t setMode = luaDll ? (cpcmode_t)GetProcAddress(luaDll, "radiant_cpcall_reuse") : nullptr;
        g_cpcStats = luaDll ? (cpcstats_t)GetProcAddress(luaDll, "radiant_cpcall_stats") : nullptr;
        if (setMode && g_cpcStats) { setMode(g_feat.cpcallReuse); g_cpcMode = g_feat.cpcallReuse; }
        logf("cpcall_reuse (lua_cpcall on a cached closure of the calling Lua thread instead of a new one per call; GC-timing class): %s",
             !(setMode && g_cpcStats) ? "OFF (this lua-5.1.5.dll has no radiant_cpcall_reuse)" : g_feat.cpcallReuse >= 2 ? "COUNT ONLY" : "ON");
    }
    {                                                      // lua_fastpaths: lua51 lradiant_fast.c; every path is exact, so any time is fine
        typedef int (*fastpaths_set_t)(int);
        HMODULE luaDll = GetModuleHandleW(L"lua-5.1.5.dll");
        fastpaths_set_t setFastPaths = luaDll ? (fastpaths_set_t)GetProcAddress(luaDll, "radiant_fastpaths_set") : nullptr;
        g_srcFastPaths = luaDll ? (src_fastpaths_t)GetProcAddress(luaDll, "radiant_fastpaths") : nullptr;
        if (setFastPaths) setFastPaths(g_feat.luaFastPaths);
        if (g_feat.luaFastPaths || setFastPaths)
            logf("lua_fastpaths=%d (exact VM fast paths: 1 pairs/next, 2 C calls, 4 number -> string): %s", g_feat.luaFastPaths,
                 setFastPaths ? (g_feat.luaFastPaths ? "ON" : "off") : "OFF (this lua-5.1.5.dll has no radiant_fastpaths_set)");
    }
    if (!lfDone) lf_install((uint8_t*)eng);                // load_fixes.h: mod_hash_cache, canon_memo (mh_early: done above)
    if (g_feat.uiBrand)                                    // brand.h: the UI shows "Expanded" + the 200-citizen slider only when this answers
        logf("ui_brand (hook-only UI ping 0x211890): %s", brand::install((uint8_t*)eng, true) ? "ON" : "OFF (hook failed)");
    if (g_feat.gfx) {                                      // gfx.h: graphics options (render scale, limiter, vsync, particles)
        bool ui = brand::install((uint8_t*)eng, g_feat.uiBrand);   // the settings screen talks to gfx through the same dispatcher hook
        logf("gfx options (pipeline load vtable, SwapBuffers IAT, settings screen %s): %s", ui ? "ON" : "OFF",
             gfx::install((uint8_t*)eng, eng) ? "ON" : "OFF (install failed)");
    }
    geoc::install((uint8_t*)eng);                          // geo_cache.h (after gfx: the eviction pass runs from its SwapBuffers hook)
    if (g_feat.frameClock || g_feat.clientPhases)          // render_probe.h (after gfx: its SwapBuffers stopwatch wraps gfx's hook)
        rprobe::install((uint8_t*)eng, eng);
    else if (g_feat.msgsProbe) logf("msgs_probe: needs client_phases=1 (its frames and rows) - off");
    if (g_feat.fowSkip || g_feat.fowProbe)                 // fow_skip.h (after render_probe: hk_fow wraps the whole FoW render)
        fows::install((uint8_t*)eng);
    if (g_feat.terrainRecolorOnce || g_feat.animSkip || g_feat.animProbe || g_feat.clientProbe || g_feat.lightProbe || g_feat.lightDepthBounds || g_feat.lightWaterSkip || g_feat.lightWaterVerify || g_feat.gfxLightOnce
        || g_feat.animMode == 1 || (g_feat.animMode < 0 && g_feat.gfx) || g_feat.drawProbe || g_feat.passCull || g_feat.selEmptySkip || g_feat.animStillSkip)   // client_perf.h
        cperf::install((uint8_t*)eng);
    if (g_feat.drawProbe) dprobe::install((uint8_t*)eng);   // draw_probe.h (after cperf: its hooks call ours)
    if (g_feat.passCull) pcull::install((uint8_t*)eng);    // pass_cull.h (after cperf: hk_draw_geo calls it)
    if (g_feat.refillMemo) rmemo::install((uint8_t*)eng);  // refill_memo.h
    if (g_feat.resQueryMemo) rqmemo::install((uint8_t*)eng);   // res_query_memo.h
    if (g_feat.jsonCache && g_feat.jsonCache != 3) {       // json_cache.h: engine JSON file cache census (1) / + eviction (2)
        bool ok = jcache::install((uint8_t*)eng);
        logf("json cache %s (0x723D40 get-or-load hook%s): %s", g_feat.jsonCache == 3 ? "census + catalog first-load probe" : g_feat.jsonCache == 2 ? "census + eviction" : "census",
             g_feat.jsonCache == 2 ? (std::string(", evict after ") + std::to_string(g_feat.jsonCacheEvictMin) + " min unused").c_str() : "",
             ok ? "ON" : "OFF (install failed)");
    }
    if (g_feat.soundCacheCapMb > 0) {                      // sound_cache.h: D4 AudioManager sound cache cap (a limiter, off by default)
        const bool ok = sndc::install((uint8_t*)eng);
        logf("sound cache cap %d MB (every 30 s: sounds no sound uses and unplayed for %d min, least recently played first, down to 90 %%; "
             "AcquireSound 0x7D4940 + AudioManager::Update 0x7D5F10 hooks): %s", g_feat.soundCacheCapMb, g_feat.soundCacheIdleMin,
             ok ? "ON" : "OFF (install failed)");
    }
    if (g_feat.poolCacheKb) {                              // A* node pool chunks reused across searches (memory section)
        pc_install((uint8_t*)eng);
        logf("A* node pool chunk cache (%d KB, chunks <= 2 MB, 2 per size): %s", g_feat.poolCacheKb, g_pcOn ? "ON" : "OFF (patch failed)");
    }
    if (g_feat.tplHdr || g_feat.tplModPage) {              // building templates (docs\building_templates.md F2 / F4)
        bool ok = tpl_install((uint8_t*)eng, g_feat.tplHdr != 0, g_feat.tplModPage);
        logf("tpl_hdr=%d (template header pass: %s), tpl_modpage=%d (mods page in header mode): %s", g_feat.tplHdr,
             g_feat.tplHdr == 1 ? "only valid files' headers to libjson" : g_feat.tplHdr == 2 ? "measure only" : "off",
             g_feat.tplModPage ? 1 : 0, ok ? "ON" : "OFF (patch failed)");
    }
    if (g_feat.skipH2) {                                   // A* step: unused second heuristic call
        g_hClosestOrig = (h_closest_t)instTo(kSiteHClosest, (void*)hk_h_closest, (void**)&g_hClosestOrig);
        logf("A* skip second heuristic call: %s", g_hClosestOrig ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.nanTrip || g_feat.nanGuard) {               // NaN tripwire / guard on every entity transform change
        g_nanTripOn = true;                                // Lua state tracking first (the tolstring hook records t.curL)
        g_lastPos = new std::unordered_map<uint64_t, LastPos>(); g_lastPos->reserve(1 << 14);
        install_hook((uint8_t*)eng + kSiteTransformChanged.rva, kSiteTransformChanged.expect, kSiteTransformChanged.stolen,
                     (void*)hk_transform_changed, kSiteTransformChanged.name, (void**)&g_transformChangedOrig);
        logf("NaN tripwire: %s, guard %s", g_transformChangedOrig ? "ON" : "OFF (hook failed)", g_feat.nanGuard ? "ON" : "off");
    }
    // The Lua-dll binary hooks below use RVAs of the game's ORIGINAL lua-5.1.5.dll. Only that exact build may be patched:
    // a source rebuild can have a function with identical prologue bytes at the same offset (lua_newuserdata does).
    const uint32_t luaTds = ((IMAGE_NT_HEADERS64*)((uint8_t*)lua + ((IMAGE_DOS_HEADER*)lua)->e_lfanew))->FileHeader.TimeDateStamp;
    const bool luaOriginal = luaTds == 0x5B4032D6;
    if ((g_feat.gcCensus || g_feat.gcPrefetch || g_feat.gcTime) && !luaOriginal)
        logf("Lua GC hooks: skipped - lua-5.1.5.dll is not the game's original build (TimeDateStamp 0x%08X; a source rebuild has these in source)", luaTds);
    if (!luaOriginal) {
        g_srcGcStats = (src_gcstats_t)GetProcAddress((HMODULE)lua, "radiant_gcstats");
        const SrcGcStats* s = g_srcGcStats ? g_srcGcStats() : nullptr;
        if (s && (s->version < 1 || s->version > 5)) { logf("Lua source build: radiant_gcstats version %u not understood - not read", s->version); g_srcGcStats = nullptr; }
        else logf("Lua source build: GC pause counters %s%s%s", s ? "found (radiant_gcstats)" : "not exported",
                  s ? ((s->flags & 1) ? ", built WITH the GC prefetch" : ", built without the GC prefetch") : "",
                  s ? ((s->flags & 2) ? ", generational collector in (lua_gc_mode.h)" : ", no generational collector") : "");
        if (g_srcGcStats && s && s->version >= 5 && (s->flags & 2))   // lua_gc_mode.h: the player's switch (decided below)
            g_lgcSetMode = (lgc_setmode_t)GetProcAddress((HMODULE)lua, "radiant_gc_setmode");
        g_srcGcPhases =(src_gcphases_t)GetProcAddress((HMODULE)lua, "radiant_gcphases");   // item 21: atomic() by phase
        const SrcGcPhases* ph = g_srcGcPhases ? g_srcGcPhases() : nullptr;
        if (ph && ph->version != 1) { logf("Lua source build: radiant_gcphases version %u not understood - not read", ph->version); g_srcGcPhases = nullptr; }
        else logf("Lua source build: atomic() phase counters %s%s", ph ? "found (radiant_gcphases)" : "not exported (older build)",
                  ph ? ((ph->flags & 1) ? ", sepsweep built in" : ", no sepsweep") : "");
        g_srcGcSteps = (src_gcsteps_t)GetProcAddress((HMODULE)lua, "radiant_gcsteps");   // GC step probe (lua_gc_stepprobe)
        const SrcGcSteps* gs = g_srcGcSteps ? g_srcGcSteps() : nullptr;
        if (gs && (gs->version != 1 || gs->nstates != 5)) {
            logf("Lua source build: radiant_gcsteps version %u / %u states not understood - not read", gs->version, gs->nstates); g_srcGcSteps = nullptr;
        }
        else if (g_feat.gcStepProbe && !gs) logf("Lua GC step probe: this lua dll has no radiant_gcsteps (older build) - no step numbers");
        g_srcGcWeak = (src_gcweak_t)GetProcAddress((HMODULE)lua, "radiant_gcweak");   // GC 2a (lua_gc_weakcards)
        const SrcGcWeak* gw = g_srcGcWeak ? g_srcGcWeak() : nullptr;
        if (gw && gw->version != 1) { logf("Lua source build: radiant_gcweak version %u not understood - not read", gw->version); g_srcGcWeak = nullptr; }
        else if (g_feat.gcWeakCards && !gw) logf("Lua GC weak-table cards: this lua dll has no radiant_gcweak (older build) - the switch does nothing");
        g_srcGcLife = (src_gclife_t)GetProcAddress((HMODULE)lua, "radiant_gclife");
        if (g_srcGcLife && !g_srcGcLife()) g_srcGcLife = nullptr;   // exported but not a probe build
        if (g_srcGcLife) logf("Lua source build: LIFETIME PROBE build (radiant_gclife) - measurement run, ~5%% slower Lua allocation");
    }
    if ((g_feat.gcCensus || g_feat.gcPrefetch || g_feat.gcTime) && luaOriginal) {   // Lua GC atomic() timing / census / prefetching port (lua-5.1.5.dll internals)
        uint8_t* lb = (uint8_t*)lua;
        g_lgcPropagateAll = (lgc_propagateall_t)(lb + kLuaRvaPropagateAll); g_lgcReallyMark = (lgc_mark_t)(lb + kLuaRvaReallyMark);
        g_lgcMarkMt = (lgc_markmt_t)(lb + kLuaRvaMarkMt); g_lgcClearTable = (lgc_cleartable_t)(lb + kLuaRvaClearTable);
        g_lgcGetTm = (lgc_gettm_t)(lb + kLuaRvaGetTm);
        if (g_feat.gcPrefetch) {                           // logs first, so the atomic() port never sees a half-installed state
            g_gcCre = new std::vector<uint64_t>(); g_gcCre->reserve(1 << 20);
            g_gcPrev = new std::vector<uint64_t>(); g_gcPrev->reserve(1 << 20);
            g_gcNext = new std::vector<uint64_t>(); g_gcNext->reserve(1 << 20);
            g_gcTmu = new std::vector<uint64_t>(); g_gcTmu->reserve(1 << 20);
            g_gcDry = new std::vector<uint64_t>(); if (g_feat.gcPrefetch >= 2) g_gcDry->reserve(1 << 20);
            // trampOut: the "call the original" pointer is written BEFORE the patch goes live (lua_newuserdata is hot)
            install_hook(lb + kLuaRvaNewUdata, kLuaNewUdataExpect, 5, (void*)hk_lua_newud, "lua_newuserdata", (void**)&g_luaNewUdOrig);
            if (g_luaNewUdOrig) install_hook(lb + kLuaRvaGctm, kLuaGctmExpect, 5, (void*)hk_lua_gctm, "lua GCTM()", (void**)&g_luaGctmOrig);
            if (!g_luaGctmOrig) g_gcPfOff = true;           // no hints without both logs: keep the stock atomic()
        }
        install_hook(lb + kLuaRvaAtomic, kLuaAtomicExpect, 5, (void*)hk_lua_atomic, "lua atomic()", (void**)&g_luaAtomicOrig);
        logf("Lua GC: atomic() hook %s; census %s; prefetching port (mode %d) %s", g_luaAtomicOrig ? "ok" : "FAILED", g_feat.gcCensus ? "on" : "off",
             g_feat.gcPrefetch, g_feat.gcPrefetch ? (g_luaAtomicOrig && !g_gcPfOff ? "ON" : "OFF (hook failed)") : "off");
    }
    if (g_feat.navSsCount) {                               // nav-grid subspace leak check: counters only
        g_ssDestroyOrig = (gen4_t)instTo(kSiteSsDestroy, (void*)hk_ss_destroy, (void**)&g_ssDestroyOrig);   // destroy first: never miss one
        g_ssCtorOrig = g_ssDestroyOrig ? (gen4_t)instTo(kSiteSsCtor, (void*)hk_ss_ctor, (void**)&g_ssCtorOrig) : nullptr;
        logf("nav subspace counters: %s", g_ssCtorOrig ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.heap) {                                     // A* open-set heap ops, comparator inlined
        g_hpBuf = new std::vector<uint64_t>(); g_hpBuf->reserve(1 << 14);
        g_popHoleOrig = (pop_hole_t)instTo(kSitePopHole, (void*)hk_pop_hole, (void**)&g_popHoleOrig);
        g_pushHeapOrig = (gen4_t)instTo(kSitePushHeap, (void*)hk_push_heap, (void**)&g_pushHeapOrig);
        g_makeHeapOrig = (gen4_t)instTo(kSiteMakeHeap, (void*)hk_make_heap, (void**)&g_makeHeapOrig);
        logf("A* inlined heap: pop-hole %s, push %s, make %s", g_popHoleOrig ? "ok" : "-", g_pushHeapOrig ? "ok" : "-", g_makeHeapOrig ? "ok" : "-");
    }
    if (g_feat.portal) {                                   // A* entry point: O(1) clamp instead of the portal scan
        g_entryPtOrig = (entry_pt_t)instTo(kSiteEntryPoint, (void*)hk_entry_point, (void**)&g_entryPtOrig);
        logf("A* O(1) entry point (mode %d): %s", g_feat.portal, g_entryPtOrig ? "ON" : "OFF (hook failed)");
    }
    if ((g_feat.edgeCache || g_feat.modMemo) && g_feat.astarParallel == 1) logf("A* edge cache / modifier memo: OFF (not with astar_parallel)");
    else if (g_feat.edgeCache || g_feat.modMemo) {         // nav layout-change hooks (shared), then the caches
        g_ecGen = (EcGen*)VirtualAlloc(nullptr, (1u << 16) * sizeof(EcGen), MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
        if (g_feat.edgeCache) {
            g_ecIdx = (EcEntry**)VirtualAlloc(nullptr, kEcIdxSlots * sizeof(EcEntry*), MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
            g_ecArena = (uint8_t*)VirtualAlloc(nullptr, kEcArenaBytes, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
        }
        if (g_feat.modMemo) g_mm = (MmEnt*)VirtualAlloc(nullptr, kMmSlots * sizeof(MmEnt), MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
        bool mem = g_ecGen && (!g_feat.edgeCache || (g_ecIdx && g_ecArena)) && (!g_feat.modMemo || g_mm);
        if (mem) {                                         // layout-change hooks first: the caches must never miss a change
            g_tdCtorOrig = (gen4_t)instTo(kSiteTdCtor, (void*)hk_td_ctor, (void**)&g_tdCtorOrig);
            g_tdDtorOrig = g_tdCtorOrig ? (gen4_t)instTo(kSiteTdDtor, (void*)hk_td_dtor, (void**)&g_tdDtorOrig) : nullptr;
            g_tdRebuildOrig = g_tdDtorOrig ? (gen4_t)instTo(kSiteTdRebuild, (void*)hk_td_rebuild, (void**)&g_tdRebuildOrig) : nullptr;
            g_tileDtorOrig = g_tdRebuildOrig ? (gen4_t)instTo(kSiteTileDtor, (void*)hk_tile_dtor, (void**)&g_tileDtorOrig) : nullptr;
            if (g_tileDtorOrig && g_feat.edgeCache) g_crossTileOrig = (gen4_t)instTo(kSiteCrossTile, (void*)hk_cross_tile, (void**)&g_crossTileOrig);
            if (g_tileDtorOrig && g_feat.modMemo) g_modNearOrig = (mod_near_t)instTo(kSiteModNear, (void*)hk_mod_near, (void**)&g_modNearOrig);
        }
        logf("A* nav caches: edge cache (mode %d) %s, modifier memo (mode %d) %s (ctor %s dtor %s rebuild %s tile-dtor %s)", g_feat.edgeCache,
             g_crossTileOrig ? "ON" : "OFF", g_feat.modMemo, g_modNearOrig ? "ON" : "OFF", g_tdCtorOrig ? "ok" : "-", g_tdDtorOrig ? "ok" : "-",
             g_tdRebuildOrig ? "ok" : "-", g_tileDtorOrig ? "ok" : "-");
    }
    if (g_feat.astarRo) {                                  // MT design v7 step 1: read-only A* nav accessors + would-park census
        if (g_feat.astarParallel == 1) logf("A* read-only accessors (astar_ro): OFF (not with astar_parallel=1)");
        else if (!g_crossTileOrig || !g_modNearOrig) logf("A* read-only accessors (astar_ro): OFF (needs astar_edge_cache and astar_mod_memo)");
        else {
            // trampOut form: the "call the original" pointer is live before the patch (mtx_do_lock runs on every thread)
            auto instT = [&](const Site& s, void* detour, void* orig) { return install_hook(at(s), s.expect, s.stolen, detour, s.name, (void**)orig); };
            instT(kSiteCostFactor, (void*)hk_cost_factor, &g_costFactorOrig);
            instT(kSiteCanPass, (void*)hk_can_pass, &g_canPassOrig);
            instT(kSiteDstFront, (void*)hk_dst_front, &g_dstFrontOrig);
            instT(kSiteFrcCheck, (void*)hk_frc_check, &g_frcCheckOrig);   // door cells: cache hits answered read-only
            const bool handlersFree = g_feat.astarParallel != 2 &&   // v7 parallel A* owns these sites (migration points)
                                      !g_migOrig[MIG_SOLVED] && !g_migOrig[MIG_EXHAUSTED] && !g_pfSolvedOrig && !g_pfExhaustedOrig;
            if (handlersFree) {                            // census only; astar_probe / astar_log own these sites when on
                instT(kSiteSolved, (void*)hk_ro_solved, &g_roSolvedOrig);
                instT(kSiteExhausted, (void*)hk_ro_exhausted, &g_roExhaustedOrig);
            }
            instT(kSiteMtxLock, (void*)hk_ro_mtx, &g_roMtxOrig);
            g_roCensus = g_jobOrig[JB_ASTAR] != nullptr;   // slices are counted in hk_job (jobs=1)
            g_roMode = (g_costFactorOrig && g_canPassOrig) ? g_feat.astarRo : 0;   // last: the hooks see it only now
            logf("A* read-only accessors (astar_ro mode %d): %s; cost factor %s, passability %s, door cache check %s, destination check %s, "
                 "solved/exhausted census %s, mutex census %s, slice census %s%s", g_feat.astarRo, g_roMode ? "ON" : "OFF (hook failed)",
                 g_costFactorOrig ? "ok" : "-", g_canPassOrig ? "ok" : "-", g_frcCheckOrig ? "ok" : "-",
                 g_dstFrontOrig ? "ok" : "-", g_roSolvedOrig && g_roExhaustedOrig ? "ok" : (handlersFree ? "-" : "(sites in use)"),
                 g_roMtxOrig ? "ok" : "-", g_roCensus ? "ok" : "OFF (needs jobs=1)", g_feat.abSeconds && g_feat.abRo ? "; in-run A/B ab_ro" : "");
            if (!g_roMode) g_roCensus = false;
        }
    }
    if (g_feat.navSsFix) {                                 // nav subspace reference-cycle fix: shares the TileData hooks
        if (!g_tdDtorOrig) g_tdDtorOrig = (gen4_t)instTo(kSiteTdDtor, (void*)hk_td_dtor, (void**)&g_tdDtorOrig);
        if (!g_tdRebuildOrig && g_tdDtorOrig) g_tdRebuildOrig = (gen4_t)instTo(kSiteTdRebuild, (void*)hk_td_rebuild, (void**)&g_tdRebuildOrig);
        g_ssFixOn = g_tdDtorOrig && g_tdRebuildOrig;
        logf("nav subspace cycle fix: %s", g_ssFixOn ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.batchVboFix) {                              // instanced batch GL buffer leak
        g_batchClearOrig = (gen4_t)instTo(kSiteBatchClear, (void*)hk_batch_clear, (void**)&g_batchClearOrig);
        g_batchEraseOrig = (gen4_t)instTo(kSiteBatchErase, (void*)hk_batch_erase, (void**)&g_batchEraseOrig);
        logf("instanced batch VBO fix: clear %s, erase %s", g_batchClearOrig ? "ok" : "-", g_batchEraseOrig ? "ok" : "-");
    }
    if (g_feat.eventCopyFix) {                             // Lua event dispatch listener-table copy
        g_engNew = (eng_new_t)((uint8_t*)eng + kRvaEngOperatorNew);
        g_listenerCopyOrig = (gen4_t)instTo(kSiteListenerCopy, (void*)hk_listener_copy, (void**)&g_listenerCopyOrig);
        logf("event copy fix: %s", g_listenerCopyOrig ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.aiRp) aif::install(eng, lua, g_feat.aiRp);  // AI placeholder replacement (ai_fast.h)
    if (g_feat.churnProbe) {                               // AI re-think churn counters (churn_probe.h), observe only
        chp::g_rt = new std::unordered_map<chp::K3, chp::RtAgg, chp::K3H>();
        chp::g_cull = new std::unordered_map<chp::K3, chp::CullAgg, chp::K3H>();
        chp::g_bet = new std::unordered_map<chp::K3, chp::BetAgg, chp::K3H>();
        chp::g_frameCalls = new std::unordered_map<chp::K3, uint64_t, chp::K3H>();
        chp::g_unitCls = new std::unordered_map<uint64_t, uint8_t>(); chp::g_unitCls->reserve(1 << 16);
        chp::g_rtOrig = (gen4_t)instTo(chp::kSiteRestart, (void*)chp::hk_restart, (void**)&chp::g_rtOrig);
        chp::g_cullOrig = (gen4_t)instTo(chp::kSiteCull, (void*)chp::hk_cull, (void**)&chp::g_cullOrig);
        chp::g_betOrig = (gen4_t)instTo(chp::kSiteBetter, (void*)chp::hk_better, (void**)&chp::g_betOrig);
        chp::g_slowOrig = (gen4_t)instTo(chp::kSiteSlow, (void*)chp::hk_slow, (void**)&chp::g_slowOrig);
        chp::g_sobOrig = (gen4_t)instTo(chp::kSiteSob, (void*)chp::hk_sob, (void**)&chp::g_sobOrig);
        chp::g_on = true;
        logf("churn probe (AI restarts, priority cull, is-better, slow start): restart %s, cull %s, better %s, slow start %s, start-on-better %s",
             chp::g_rtOrig ? "ok" : "-", chp::g_cullOrig ? "ok" : "-", chp::g_betOrig ? "ok" : "-", chp::g_slowOrig ? "ok" : "-", chp::g_sobOrig ? "ok" : "-");
    }
    {   // "Multiplayer compression" (net_zlib.h): features.ini forces 1..9, else the Settings choice (Standard = 9 =
        // stock, no patch, by default; Enhanced = 6). Read once here; SendQueues are made later (connections).
        wchar_t env[8] = {};
        const bool noUser = GetEnvironmentVariableW(L"SHEXP_NO_USER_SETTINGS", env, 8) && env[0] == L'1';
        const int saved = (!netz::forced(g_feat.netZlibLevel) && !noUser) ? netz::parse_choice(user_settings_text()) : -1;
        const char* from = "";
        const int zl = netz::decide(g_feat.netZlibLevel, noUser, saved, &from);
        logf("net_zlib_level: multiplayer compression level %d (%s)%s", zl, from, zl == 9 ? ": stock, no patch" : "");
        if (zl != 9) apply_zlib_level((uint8_t*)eng, zl);   // logs the patched level, or REFUSED (then 9 stays)
        brand::g_netComp = &netcomp_reply;                  // .../netcomp: the Settings page's "Multiplayer compression" row
    }
    if (jz::on(g_feat.joinZlibLevel)) jz_install((uint8_t*)eng, g_feat.joinZlibLevel);   // join bursts (join_zlib.h)
    else logf("join_zlib_level: 0 (off): join bursts deflate at the stream's level, as in the base game");
    if (g_feat.astarSolvedUafFix) apply_onsolved_fix((uint8_t*)eng);   // logs ON or REFUSED (issue 8)
    else logf("astar_solved_uaf_fix: off (OnSolved re-reads the solved destination after the Lua callback, as in the base game)");
    {   // "Lua garbage collector" (lua_gc_mode.h): features.ini lua_gc_gen forces 0 / 1, else the Settings choice (Standard
        // by default). Standard: the dll is never called. Generational: the snapshot thread turns it on once a game runs.
        wchar_t env[8] = {};
        const bool noUser = GetEnvironmentVariableW(L"SHEXP_NO_USER_SETTINGS", env, 8) && env[0] == L'1';
        const int saved = (!lgcm::forced(g_feat.luaGcGen) && !noUser) ? lgcm::parse_choice(user_settings_text()) : -1;
        const char* from = "";
        const int on = lgcm::decide(g_feat.luaGcGen, noUser, saved, &g_lgcSrc, &from);
        g_lgcChoice = on;
        if (!g_lgcSetMode)
            logf("Lua garbage collector: Standard (%s)%s", from,
                 on ? " - Generational needs our source-built lua dll with the generational collector; this one has none" : "");
        else
            logf("Lua garbage collector: %s (%s)%s", on ? "Generational" : "Standard", from,
                 on ? " - turned on once a game runs (checked every 10 s)" : "");
        brand::g_luaGcCmd = &luagc_cmd;                     // .../luagc: the Settings page's "Lua garbage collector" row
    }
    if (g_feat.netProbe) g_feat.remoteProbe = 1;          // net_probe adds to remote_probe's counters
    if (g_feat.remoteProbe) {                              // server -> client encoding counters (churn_probe.h), observe only
        chp::g_enc = new std::unordered_map<uint64_t, chp::EncAgg>();
        chp::g_objLast = new std::unordered_map<uint64_t, uint64_t>(); chp::g_objLast->reserve(1 << 17);
        chp::g_objHash = new std::unordered_map<uint64_t, uint64_t>(); chp::g_objHash->reserve(1 << 17);
        if (g_feat.netProbe) {                             // before the DataObject hook goes live: setup() sets chp::g_rpHash
            netp::setup((double)g_feat.netProbeCaptureS);
            for (int i = 0; i < 3; i++) netp::g_cliOrig[i] = (gen4_t)instTo(netp::kSiteCli[i], netp::kCliHooks[i], (void**)&netp::g_cliOrig[i]);
            if (gapp::g_orig[gapp::G_PUSH]) {              // gap_probe owns Push: net_probe's detour goes behind its detour
                netp::g_pushOrig = gapp::g_orig[gapp::G_PUSH];
                MemoryBarrier();
                gapp::g_orig[gapp::G_PUSH] = (gen4_t)(void*)netp::hk_push;
            } else netp::g_pushOrig = (gen4_t)instTo(netp::kSitePush, (void*)netp::hk_push, (void**)&netp::g_pushOrig);
            netp::g_on = true;
            logf("net probe (frames per type, identical DataStore resends, client receive, zlib 9/6/1 on a worker, capture at %d s): push %s, client %s/%s/%s",
                 g_feat.netProbeCaptureS, netp::g_pushOrig ? "ok" : "-", netp::g_cliOrig[0] ? "ok" : "-", netp::g_cliOrig[1] ? "ok" : "-", netp::g_cliOrig[2] ? "ok" : "-");
        }
        chp::g_sites = new std::unordered_map<std::string, chp::SiteAgg>();
        const bool gt = patch_iat(eng, "lua-5.1.5.dll", "lua_gettop", (void*)chp::hk_gettop, (void**)&chp::p_gettopOrig);
        chp::g_modifyOrig = (gen4_t)instTo(chp::kSiteModify, (void*)chp::hk_modify, (void**)&chp::g_modifyOrig);
        chp::g_rpOn = true;                                // before the DataObject hook below goes live (it reads this)
        logf("remote probe (encodes per DataStore controller, mark_changed call sites): modify %s, lua_gettop IAT %s; encodes via the DataObject hook below",
             chp::g_modifyOrig ? "ok" : "-", gt ? "ok" : "-");
    }
    if (g_feat.lbdCache) lbd::install(eng, lua, g_feat.lbdCache, &g_serverTid);   // luabind overload dispatch cache (lbd_cache.h)
    if (g_feat.rmCache) rmc::install((uint8_t*)eng, g_feat.rmCache, &g_serverTid);   // resource manager path lookups (rm_cache.h)
    if (g_feat.lbFinSkip) lbfin::install(eng, lua, g_feat.lbFinSkip);   // luabind finalizer without the __finalize lookup (lb_finalize.h)
    { const int lnModes[lnat::P_COUNT] = { g_feat.lnScp }; lnat::install(eng, lua, g_feat.lnProbe, lnModes, g_feat.lnTimers); }   // lua_native.h
    if (g_feat.eqFast) eqf::install(eng, lua, g_feat.eqFast, &g_serverTid);   // eq_fast.h: before lb_census (same function)
    if (g_feat.luaEncodeFast) {   // lua_encode.h: after gap_probe, behind its detour when that one owns 0x7C85E0 (it then times ours)
        void** chain = gapp::g_orig[gapp::G_SENCODE] ? (void**)&gapp::g_orig[gapp::G_SENCODE] : nullptr;
        if (lenc::install(eng, lua, g_feat.luaEncodeFast, &g_serverTid, chain, g_feat.luaEncodeMeta) && chain) gapp::link_shared();
    }
    if (eqf::g_opOrig) lbc::g_opChain = &eqf::g_census;   // lb_census then counts operators through eq_fast's hook
    if (g_feat.lbCensus) lbc::install(eng, lua, g_feat.lbCensus, &g_serverTid);   // lb_census.h: after lb_fin_skip (same function)
    if (g_feat.topoWakeFix && !g_topoWakeOrig) {           // topology wake fix without astar_log (same site)
        g_topoWakeOrig = (gen4_t)instTo(kSiteTopoWake, (void*)hk_topo_wake_fast, (void**)&g_topoWakeOrig);
        logf("topology wake fix: %s", g_topoWakeOrig ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.glBufferLog) {                              // GL buffer attribution
        g_glStacks = new std::unordered_map<uint64_t, GlStack>(); g_glBufs = new std::unordered_map<uint32_t, GlBuf>(); g_glBufs->reserve(1 << 16);
        g_glLuaSites = true;
        g_destroyBufOrig = (gen4_t)instTo(kSiteDestroyBuf, (void*)hk_destroy_buf, (void**)&g_destroyBufOrig);             // destroy first
        g_createVbOrig = g_destroyBufOrig ? (gen4_t)instTo(kSiteCreateVB, (void*)hk_create_vb, (void**)&g_createVbOrig) : nullptr;
        g_createIbOrig = g_destroyBufOrig ? (gen4_t)instTo(kSiteCreateIB, (void*)hk_create_ib, (void**)&g_createIbOrig) : nullptr;
        logf("GL buffer log: destroy %s, createVB %s, createIB %s", g_destroyBufOrig ? "ok" : "-", g_createVbOrig ? "ok" : "-", g_createIbOrig ? "ok" : "-");
    }
    if (g_feat.uiEventCoalesce) {                          // UI event queue bound
        g_ev = new std::unordered_map<EvKey, EvSt, EvKeyHash>(); g_ev->reserve(8192);
        g_evDead = new std::unordered_set<uint64_t>();
        g_removeSessionOrig = (gen4_t)instTo(kSiteRemoveSession, (void*)hk_remove_session, (void**)&g_removeSessionOrig);
        g_getEventsOrig = g_removeSessionOrig ? (gen4_t)instTo(kSiteGetEvents, (void*)hk_get_events, (void**)&g_getEventsOrig) : nullptr;
        g_qceOrig = g_getEventsOrig ? (gen4_t)instTo(kSiteQueueCallEvent, (void*)hk_qce_trace, (void**)&g_qceOrig) : nullptr;   // last: needs the drain hook live
        logf("UI event queue coalescing: %s", g_qceOrig ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.regionProbe) {                              // Boxed<Region3i> equal modifies per Lua site (region_probe.h), observe only
        rgp::g_sites = new std::unordered_map<std::string, rgp::SiteAgg>();
        rgp::g_eqReasons = new std::unordered_map<uint64_t, uint64_t>();
        rgp::g_curReasons.reserve(4096);
        bool gt = chp::p_gettopOrig != nullptr;            // remote_probe's lua_gettop IAT hook gives the Lua state for the site
        if (!gt) gt = patch_iat(eng, "lua-5.1.5.dll", "lua_gettop", (void*)chp::hk_gettop, (void**)&chp::p_gettopOrig);
        // OnDstChanged is also hooked by astar_skip_probe and the parallel-A* mutator hooks: with either on, count modifies only
        const bool dstFree = !g_feat.astarSkipProbe && !g_feat.astarParallel;
        if (dstFree) rgp::g_dstOrig = (gen4_t)instTo(rgp::kSiteDst, (void*)rgp::hk_dst, (void**)&rgp::g_dstOrig);
        rgp::g_modifyOrig = (gen4_t)instTo(rgp::kSiteModify, (void*)rgp::hk_modify, (void**)&rgp::g_modifyOrig);
        rgp::g_on = rgp::g_modifyOrig != nullptr;
        logf("region probe (Boxed<Region3i> equal modifies per Lua site, A* destination changes inside them): modify %s, OnDstChanged %s, lua_gettop %s",
             rgp::g_modifyOrig ? "ok" : "-", rgp::g_dstOrig ? "ok" : (dstFree ? "-" : "owned by another feature"), gt ? "ok" : "-");
    }
    if (g_feat.dobjCacheDrop > 0 || g_feat.remoteProbe) {  // DataObject streaming protobuf cache (+ remote_probe's encode counts)
        if (g_feat.dobjCacheDrop >= 2 && g_feat.dobjDropLast)   // first: until it is live, hk_dobj_save drops at once (as before)
            g_sendClientOrig = (gen4_t)instTo(kSiteSendClient, (void*)hk_send_client, (void**)&g_sendClientOrig);
        if (g_feat.dobjEncodeDirect && g_feat.dobjCacheDrop >= 2)   // lua_encode.h: before the hook goes live
            g_dobjDirect = lenc::direct_install(eng, g_feat.dobjEncodeDirect) ? g_feat.dobjEncodeDirect : 0;
        else if (g_feat.dobjEncodeDirect) logf("dobj_encode_direct: needs dobj_cache_drop=2 - off");
        g_dobjSaveOrig = (gen4_t)instTo(kSiteDataObjSave, (void*)hk_dobj_save, (void**)&g_dobjSaveOrig);
        logf("DataObject protobuf cache: %s%s", g_dobjSaveOrig ? (g_feat.dobjCacheDrop >= 2 ? "DROP after each send" : g_feat.dobjCacheDrop == 1 ? "census only" : "hook only (remote_probe)") : "OFF (hook failed)",
             g_feat.dobjCacheDrop >= 2 && g_feat.dobjDropLast ? (g_sendClientOrig ? ", in the last streaming client's send (dobj_drop_last)" : ", dobj_drop_last OFF (per-client send hook failed)") : "");
    }
    const bool tcpWanted = tcp_prepare((const uint8_t*)eng);   // trace_client_prune: byte checks (needs trace_registry, set above)
    if (g_feat.trFix > 0 || tcpWanted) {                   // Client::ProcessJobQueue post-call: tr_fix drain + census, trace_client_prune
        if (g_feat.trFix > 0) {                            // UI trace router: stranded deferreds of removed traces
            g_trRejects = new std::vector<TrReject>(); g_trRejects->reserve(256);
            g_trfFile = open_run_file(L"trace_router.tsv", L"w");
            if (g_trfFile) { fprintf(g_trfFile, "t_s\thttp_pending\trouter1_entries\trouter2_entries\tremoves\tmisses\tqueued_or_would\trejected\tkept\talready_settled\n"); fflush(g_trfFile); }
        }
        g_jobQueueOrig = (gen4_t)instTo(kSiteClientJobQueue, (void*)hk_job_queue, (void**)&g_jobQueueOrig);          // drain point first
        if (g_feat.trFix > 0) {
            g_removeTraceOrig = g_jobQueueOrig ? (gen4_t)instTo(kSiteRemoveTrace, (void*)hk_remove_trace, (void**)&g_removeTraceOrig) : nullptr;
            logf("trace router fix: %s", g_removeTraceOrig ? (g_feat.trFix >= 2 ? "REJECT removed traces" : "census only") : "OFF (hook failed)");
        }
        if (tcpWanted) tcp_go_live(g_jobQueueOrig != nullptr);
    }
    if (g_feat.nativeHeapKb > 0) {                         // engine heap sampling profiler (leak hunting runs only)
        bool ok = nh_install(eng);
        logf("native heap profiler (mean interval %d KB%s): %s", g_feat.nativeHeapKb,
             g_feat.nativeHeapMax ? (std::string(", only blocks of ") + std::to_string(g_feat.nativeHeapMin) + "-" + std::to_string(g_feat.nativeHeapMax) + " bytes").c_str() : "",
             ok ? "ON" : "OFF (install failed)");
    }
    if (g_feat.doorFrc) {                                  // independent of parallel A*: helps the vanilla path too
        g_frcSetFnOrig = (gen4_t)instTo(kSiteFrcSetFn, (void*)hk_frc_set_fn, (void**)&g_frcSetFnOrig);
        logf("door filter cache fix: %s", g_frcSetFnOrig ? "ON" : "OFF (hook failed)");
    }
    if (g_feat.jobBudgetTrimMs > 0) {                      // end the job phase early (trampOut: 0x69C4E0 runs on several threads)
        install_hook(at(kSiteDeadlineExpired), kSiteDeadlineExpired.expect, kSiteDeadlineExpired.stolen, (void*)hk_deadline_expired,
                     kSiteDeadlineExpired.name, (void**)&g_dlExpiredOrig);
        logf("job budget trim: %d ms before the deadline %s%s", g_feat.jobBudgetTrimMs, g_dlExpiredOrig ? "ON" : "OFF (hook failed)",
             g_feat.abSeconds && g_feat.abJobTrim ? " (in-run A/B ab_jobtrim)" : "");
        if (g_feat.jobTrimSpeedMax > 0) logf("job budget trim by speed: the trim applies only at game speed <= %d (Simulation+0x15F8), trim 0 above", g_feat.jobTrimSpeedMax);
        logf("job pacing fairness: trim at most %d %% of the job phase, pathfinding floor %d ms, guard skips a pathfinder at most %d times running (0 = off)",
             g_feat.jobTrimPctMax, g_feat.jobAstarFloorMs, g_feat.jobGuardSkipMax);
    }
    {   // the server loop iteration's idle GC call at 0x76BF7F: GC floor and / or gc_idle_pause (one wrapper, hk_gc_loop_call)
        const bool wantFloor = g_feat.gcFloorMs > 0 && g_feat.jobBudgetTrimMs > 0 && g_feat.jobTrimSpeedMax > 0;
        const bool wantIdlePause = g_feat.gcIdlePause > 0 && p_lua_gc != nullptr;
        const bool wantBurst = g_feat.gcLoadBurst > 0 && p_lua_gc != nullptr && prc_validate((uint8_t*)eng);
        if (g_feat.gcLoadBurst > 0 && !p_lua_gc) logf("gc_load_burst: OFF - lua_gc not found in the lua dll");
        const bool wantCensus = g_feat.luaHeapCensus > 0 && p_heapcensus != nullptr;
        if (wantFloor || wantIdlePause || wantBurst || wantCensus) {
            uint8_t* const e = (uint8_t*)eng;
            const bool thunkOk = e[kRvaGcLoopThunk] == 0xE9 && e + kRvaGcLoopThunk + 5 + *(int32_t*)(e + kRvaGcLoopThunk + 1) == e + kRvaGcLoop;
            const bool argsOk = memcmp(e + kRvaGcLoopCall - sizeof(kGcLoopCallArgs), kGcLoopCallArgs, sizeof(kGcLoopCallArgs)) == 0;
            bool on = false;
            if (!thunkOk || !argsOk) logf("REFUSED idle GC loop patch (GC floor / gc_idle_pause): %s bytes differ", thunkOk ? "call site argument" : "GC loop thunk");
            else on = patch_call(e + kRvaGcLoopCall, e + kRvaGcLoopThunk, (void*)hk_gc_loop_call, "idle GC loop (gc_floor_ms / gc_idle_pause)",
                                 kGcLoopStub, sizeof(kGcLoopStub));
            g_gcFloorOn = on && wantFloor; g_gcIdlePauseOn = on && wantIdlePause; g_glbOn = on && wantBurst; g_heapCensusOn = on && wantCensus;
            if (wantBurst)
                logf("gc_load_burst: when the luabind holder pools start filling, the server Lua GC runs at pause 100 / stepmul 1000 for %d s %s",
                     g_feat.gcLoadBurst == 1 ? 180 : g_feat.gcLoadBurst, g_glbOn ? "ON" : "OFF (patch failed)");
            if (wantCensus)
                logf("lua_heap_census: whole-heap census of the server Lua every %d min and on runs folder file 'heap_census_now' %s (DIAGNOSTIC: stalls the server ~1 s each)",
                     g_feat.luaHeapCensus, g_heapCensusOn ? "ON" : "OFF (patch failed)");
            if (wantFloor)
                logf("GC floor: while game speed > %d (trim off) the idle Lua GC gets at least %d ms per frame %s", g_feat.jobTrimSpeedMax,
                     g_feat.gcFloorMs, g_gcFloorOn ? "ON" : "OFF (patch failed)");
            if (wantIdlePause)
                logf("gc_idle_pause: the idle Lua GC loop runs only while a cycle is due (lua_gc LUA_GCDUE; pause %d%%) %s",
                     g_feat.gcPause > 0 ? g_feat.gcPause : 125, g_gcIdlePauseOn ? "ON" : "OFF (patch failed)");
        }
        if (g_feat.gcIdlePause > 0 && !p_lua_gc) logf("gc_idle_pause: OFF - lua_gc not found in the lua dll");
        if ((g_feat.clientGcIdlePause || g_feat.clientGcDebtCapKb) && !g_feat.phases) logf("client_gc_idle_pause: OFF - needs phases=1 (its GC loop hook)");
    }
    if (g_feat.poolChunkRelease > 0 && prc_validate((uint8_t*)eng))
        logf("pool_chunk_release: ON (wholly free luabind holder-pool chunks are released under the pool's mutex, 180 s after the pools fill, then every 600 s)");
    if (g_feat.gcFloorMs > 0 && (g_feat.jobBudgetTrimMs <= 0 || g_feat.jobTrimSpeedMax <= 0))
        logf("GC floor (gc_floor_ms=%d): OFF - needs job_budget_trim_ms > 0 and job_trim_speed_max > 0", g_feat.gcFloorMs);
    if (g_feat.clockWrapFix) clk_install((uint8_t*)eng);
    if (g_feat.compoundThinkFix) ca_install((uint8_t*)eng);
    if (g_feat.aiCallGuard) {                              // ai_call_guard.h: GitHub issue 21
        const char* why = acg::bind(lua);
        if (!why && !acg::site_ok((uint8_t*)eng)) why = "the engine's call site bytes differ";
        if (!why && !patch_call((uint8_t*)eng + acg::kRvaCall, (uint8_t*)eng + acg::kRvaLuaCallThunk, (void*)acg::call, "AI action method (ai_call_guard)"))
            why = "the call could not be patched";
        if (why) logf("ai call guard: OFF - %s", why);
        else logf("ai call guard: ON (a Lua error in an AI action outside any protected call is reported, the game goes on)");
    } else logf("ai call guard: off (ai_call_guard=0)");
    const bool parV7 = g_feat.astarParallel == 2;
    if (parV7 && (!g_roMode || !g_crossTileOrig || !g_modNearOrig || !g_frcCheckOrig)) {
        logf("parallel A* v7 (astar_parallel=2): OFF (needs astar_ro, astar_edge_cache and astar_mod_memo installed)");
    } else if (g_feat.astarParallel && g_feat.jobs && g_feat.phases && g_jobOrig[JB_ASTAR]) {
        g_migOrig[MIG_SOLVED]      = (gen4_t)instTo(kSiteSolved,     (void*)hk_migrate<MIG_SOLVED>, (void**)&g_migOrig[MIG_SOLVED]);
        g_migOrig[MIG_EXHAUSTED]   = (gen4_t)instTo(kSiteExhausted,  (void*)hk_migrate<MIG_EXHAUSTED>, (void**)&g_migOrig[MIG_EXHAUSTED]);
        bool ok;
        if (parV7) {   // no nav locks: read-only accessors (astar_ro) + parks; the nav writers become gated tripwires
            g_migOrig[MIG_PATH] = (gen4_t)instTo(kSitePathBuild, (void*)hk_migrate<MIG_PATH>, (void**)&g_migOrig[MIG_PATH]);
            g_tripOrig[TR_FIND]   = (gen4_t)instGated(kSiteTileLookup, (void*)hk_trip<TR_FIND>,   &g_parallelActive);
            g_tripOrig[TR_CREATE] = (gen4_t)instGated(kSiteTileCreate, (void*)hk_trip<TR_CREATE>, &g_parallelActive);
            g_tripOrig[TR_TOUCH]  = (gen4_t)instGated(kSiteTileTouch,  (void*)hk_trip<TR_TOUCH>,  &g_parallelActive);
            g_tripOrig[TR_ENSURE] = (gen4_t)instGated(kSiteTileEnsure, (void*)hk_trip<TR_ENSURE>, &g_parallelActive);
            g_tripOrig[TR_ITER]   = (gen4_t)instGated(kSiteTileIter,   (void*)hk_trip<TR_ITER>,   &g_parallelActive);
            g_subAtOrig = (gen4_t)instGated(kSiteSubspaceAt, (void*)hk_subspace_at, &g_parallelActive);   // read-only source lookup (optional)
            ok = g_migOrig[MIG_SOLVED] && g_migOrig[MIG_EXHAUSTED] && g_migOrig[MIG_PATH];
            for (int k = 0; k < TR_COUNT; k++) ok = ok && g_tripOrig[k];
        } else {
            g_tileCreateOrig = (gen4_t)instGated(kSiteTileCreate, (void*)hk_tile_create, &g_parallelActive);   // locked, NOT a park point (v3)
            g_tileIterOrig = (gen4_t)instGated(kSiteTileIter, (void*)hk_tile_iter, &g_parallelActive);
            ok = g_migOrig[MIG_SOLVED] && g_migOrig[MIG_EXHAUSTED] && g_tileCreateOrig && g_tileIterOrig;
        }
        int stubs = ok ? install_lua_guard_stubs(eng, &g_parallelActive) : 0;
        logf("lua guard stubs installed: %d", stubs);
        // v7 keeps the destroyed-pathfinder fix: its hooks own start / add_destination / destroy and call mut_pre themselves
        uint32_t skip = 0;
        if (parV7 && g_zbOn && g_zbStartOrig) skip |= 1u << MK_START;
        if (parV7 && g_zbOn && g_zbAddDstOrig) skip |= 1u << MK_ADD_DST;
        if (parV7 && g_pzDestroyOrig) skip |= 1u << MK_DESTROY;
        int muts = ok && stubs > 0 ? install_mutator_hooks(eng, skip) : 0;
        const int kMutWanted = (int)(sizeof(kMutSites) / sizeof(kMutSites[0]));
        g_stopOnAnyPark = muts != kMutWanted;               // without early completion: A3 semantics, 1 executor only
        logf("mutator pre-call hooks installed: %d/%d (%s)%s", muts, kMutWanted, skip ? "start / add_destination / destroy via the zombie-fix hooks" : "all stubs",
             g_stopOnAnyPark ? " -> FALLBACK: 1 worker, stop at every park" : "");
        if (g_stopOnAnyPark && g_feat.astarWorkers > 1) g_feat.astarWorkers = 1;
        // hot engine functions: gated, so outside parallel rounds they cost one compare (no C++ detour)
        if (!g_cAllocOrig) g_cAllocOrig = (gen4_t)instGated(kSiteCAlloc, (void*)hk_calloc, &g_allocGate);   // exclusive during multi-executor rounds
        if (!g_cFreeOrig)  g_cFreeOrig  = (gen4_t)instGated(kSiteCFree,  (void*)hk_cfree, &g_allocGate);
        if (!parV7) {
            g_tileLookupOrig = (gen4_t)instGated(kSiteTileLookup, (void*)hk_tile_lookup, &g_parallelActive);
            g_tileTouchOrig  = (gen4_t)instGated(kSiteTileTouch,  (void*)hk_tile_touch, &g_parallelActive);
            g_tileEnsureOrig = (gen4_t)instGated(kSiteTileEnsure, (void*)hk_tile_ensure, &g_parallelActive);
        }
        if (!g_cAllocOrig || !g_cFreeOrig || (!parV7 && (!g_tileLookupOrig || !g_tileTouchOrig || !g_tileEnsureOrig))) {
            logf("CachingAllocator / tile hooks FAILED -> 1 executor only");
            if (g_feat.astarWorkers > 1) g_feat.astarWorkers = 1;
            g_feat.astarMainHelps = false;
        }
        if (parV7) logf("parallel A* v7: %s (astar_workers %d%s; flush-scoped Subspace hold, allocator magazines, player-id memo)",
                        g_feat.astarWorkers > 1 || g_feat.astarMainHelps ? "Stage B - several executors" : "Stage A - one executor (serial order)",
                        g_feat.astarWorkers, g_feat.astarMainHelps ? " + main helps" : "");
        if (ok && stubs > 0) {
            InitializeSListHead(&g_fiberPool);
            LARGE_INTEGER qf; QueryPerformanceFrequency(&qf);
            g_spinTicksWorker = qf.QuadPart * g_feat.astarSpinUs / 1000000;
            g_spinTicksMain = g_feat.astarSpinUs ? qf.QuadPart * 5 / 1000 : 0;   // main has nothing else to do: spin up to 5 ms
            g_allDone = CreateEventW(nullptr, FALSE, FALSE, nullptr);
            g_workerCount = g_feat.astarWorkers;
            g_mainHelps = g_feat.astarMainHelps && g_workerCount > 0 && !g_stopOnAnyPark;
            g_executors = g_workerCount == 0 ? 1 : g_workerCount + (g_mainHelps ? 1 : 0);
            for (int w = 0; w < g_workerCount; w++) {
                g_workStart[w] = CreateEventW(nullptr, FALSE, FALSE, nullptr);
                CloseHandle(CreateThread(nullptr, 0, worker_proc, (LPVOID)(intptr_t)w, 0, nullptr));
            }
            g_parOn = true;
            g_runOneOrig = (gen4_t)instTo(kSiteRunOne, (void*)hk_runone, (void**)&g_runOneOrig);   // last: enables flushing
            logf("parallel A* (%s): ON with %d worker thread(s)%s%s, %d executor(s), spin %d us, fiber pool%s",
                 parV7 ? "v7: read-only accessors + parks, tripwires" : "v6: nav locks", g_workerCount,
                 g_workerCount ? "" : " (INLINE on main: diagnostic)", g_mainHelps ? " + main helps" : "", g_executors,
                 g_feat.astarSpinUs, g_runOneOrig ? "" : " (RunOne hook FAILED -> flush only at end of job phase)");
        } else {
            logf("parallel A*: OFF (a required hook failed)");
            g_workerCount = 0;
        }
    }
    if (g_feat.phases) g_phaseOrig[PH_ITER] = (gen4_t)instTo(kSiteIter, (void*)hk_iter, (void**)&g_phaseOrig[PH_ITER]);
    es_install((uint8_t*)eng, instTo);                     // engine_survey.h: decompile-survey items (each off unless its switch is set)
    wsr_install((uint8_t*)eng, instTo);                    // wsr_memo.h (off unless wsr_memo is set)
    ltg_install_wrappers((uint8_t*)eng);                   // lt_guard.h step 2 (only over the live set step 1 proved)
    nb_install((uint8_t*)eng);                             // name_bubble.h (off unless name_bubble is set)
    aup_install((uint8_t*)eng);                            // audio_probe.h (off unless audio_probe is set; logging only)
    fp_install(instTo);                                    // filter_probe.h (filter_probe off by default) + filter_req.h (filter_req_comp)

    CloseHandle(CreateThread(nullptr, 0, snapshot_thread, nullptr, 0, nullptr));
    if ((g_feat.nativeProf || g_feat.nativeProfClient) && g_engBase) CloseHandle(CreateThread(nullptr, 0, native_prof_thread, nullptr, 0, nullptr));
    if (g_feat.loadProf) { g_lpOn = true; CloseHandle(CreateThread(nullptr, 0, load_prof_thread, nullptr, 0, nullptr)); }
    logf("init complete: alias=%s sampler=%s update=%s phases=%s sleep=%s", p_resolve_orig ? "on" : "off", p_lua_sethook ? "on" : "off",
         p_update_orig ? "on" : "off", g_phaseOrig[PH_ITER] ? "on" : "off", p_Sleep_orig ? "on" : "off");
    lf_gate_report();                                      // load_fixes.h: the Lua DLL's hash gate, if it held anything
    {   // W^X check (codemem.h, beta 4): once everything is installed, no region of ours may be writable + executable.
        // Ours = memory codemem.h made, a page holding a site write_code patched, or the engine / Lua DLL / hook images.
        // (launcher\test\start_paths_test.ps1 checks "0 ... region(s) of ours"; others' regions - a driver's shader JIT,
        // Steam's overlay - are only counted.)
        HMODULE self = nullptr;
        GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)&init_thread, &self);
        const HMODULE mods[3] = { eng, lua, self };
        const cm::Scan s = cm::rwx_scan(mods, 3);
        wchar_t other[MAX_PATH] = L"-";
        if (s.otherRegions) {
            wchar_t path[MAX_PATH];
            if (s.firstOtherBase && GetModuleFileNameW((HMODULE)s.firstOtherBase, path, MAX_PATH)) {
                const wchar_t* b = wcsrchr(path, L'\\'); wcscpy_s(other, b ? b + 1 : path);
            } else wcscpy_s(other, L"not a module");
        }
        logf("W^X check: %d writable + executable region(s) of ours (%zu KB); code made: %ld page(s), %ld seal failure(s), %ld "
             "protection restore failure(s); others' writable + executable: %d region(s), %zu KB (the first in %ls)",
             s.oursRegions, s.oursBytes / 1024, (long)cm::g_pagesMade, (long)cm::g_sealFails, (long)g_writeCodeRestoreFails,
             s.otherRegions, s.otherBytes / 1024, other);
        if (s.oursRegions) logf("W^X check: the first one of ours at %p (allocation %p)", s.firstOurs, s.firstOursBase);
    }
    lstatus::stage(lstatus::Installed, (uint32_t)g_refusedLogged);   // reason = REFUSED lines so far (fixes skipped)
    return 0;
}

BOOL APIENTRY DllMain(HMODULE h, DWORD reason, LPVOID reserved) {
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(h);
        // Our Lua DLL loads us at process start (hook\lua51\src\lradiant_hookload.c; docs\distribution_architecture.md
        // 4.1); its checks are repeated here. Classic UI's CEF subprocesses run the same exe: never a hook there.
        if (wcsstr(GetCommandLineW(), L" --type=")) return TRUE;
        // One hook per process: the Lua DLL's loader and a dev start through stonehearth_expanded_inject.exe may both bring one (from
        // different folders, so the loader would map both). The second copy stays loaded but does nothing.
        wchar_t once[64]; swprintf_s(once, L"Local\\stonehearth_expanded_once_%lu", GetCurrentProcessId());
        HANDLE m = CreateMutexW(nullptr, FALSE, once);       // kept open for the life of the process
        if (!m || GetLastError() == ERROR_ALREADY_EXISTS) { if (m) CloseHandle(m); return TRUE; }
        CloseHandle(CreateThread(nullptr, 0, init_thread, nullptr, 0, nullptr));
    } else if (reason == DLL_PROCESS_DETACH) {
        sess::on_detach(reserved != nullptr);              // session.h: ExitProcess (not FreeLibrary) = a normal end
    }
    return TRUE;
}
