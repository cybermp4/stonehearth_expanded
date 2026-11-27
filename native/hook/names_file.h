// names_file.h - <game>\stonehearth_expanded\names.txt for the launcher's bug reports (docs\launcher_design.md, report feature 5: the
// launcher removes these names from the report zip and the issue text; without the file its preview says hearthling
// names are not removed). The town name and every hearthling's name, one per line, UTF-8 (no BOM), CRLF.
// - Source: the UI's presence script (patches\smod_new\stonehearth\ui\stonehearth_expanded\stonehearth_expanded_presence.js, "names.txt" part) when a
//   game is in (a loaded save; the first hearthlings of a new town), a few seconds after each save and after a rename.
//   GET /stonehearth/ui/stonehearth_expanded_hook/names asks "on" / "off"; GET .../names/<gen>/<part>/<parts>/<base64url chunk>
//   carries one list in parts of at most 1800 characters (brand.h's dispatcher; answered "ok" / "bad" / "off").
// - The file holds this game session's names: the newest list first, then names of earlier lists of the same session
//   (a second save loaded) it does not have, at most 4000. The first list of a session replaces the old file.
// - Written on a thread-pool item that only runs when a whole list came in (no thread, timer or per-frame work
//   otherwise); names.txt.tmp, then renamed over names.txt. hook.log gets counts only, never a name.
// - Player installs only (the launcher's paths: features.ini next to the DLL); dev runs answer "off" and write nothing.
//   Switch report_names (default 1); 0 = the path stays a 404. The launcher's uninstall deletes the file.
// Included by stonehearth_expanded.cpp after brand.h.
#include "names_core.h"

namespace namesf {

static const char kPrefix[] = "/stonehearth/ui/stonehearth_expanded_hook/names";
static bool g_installed, g_on;
static std::wstring g_path;
static SRWLOCK g_lock = SRWLOCK_INIT;
static nmf::Assembler g_asm;                         // under g_lock
static std::vector<std::string> g_pending;           // complete lists (base64url), under g_lock
static bool g_running;                               // a drain item is queued or running, under g_lock
static std::vector<std::string> g_session;           // the drain item only (one at a time)
static volatile LONG g_firstAsk, g_lists, g_written, g_failed, g_refused;

static void process(const std::string& b64) {
    std::string raw;
    if (!nmf::b64url_decode(b64, raw)) { InterlockedIncrement(&g_refused); logf("names.txt: a list that is not base64url was left out"); return; }
    size_t refused = 0;
    std::vector<std::string> fresh = nmf::clean_lines(raw, &refused);
    nmf::merge(g_session, fresh);
    const std::string text = nmf::file_text(g_session);
    DWORD err = 0; bool ok = false;
    for (int t = 0; t < 4 && !(ok = nmf::write_atomic(g_path, text, &err)); t++) Sleep(250);   // the launcher may be reading it
    const LONG k = ok ? InterlockedIncrement(&g_written) : InterlockedIncrement(&g_failed);
    if (!ok) logf("names.txt: not written (error %lu) - the next save tries again", err);
    else if (k <= 3 || k % 50 == 0)
        logf("names.txt: written (%zu names; this list %zu%s) [write %ld]", g_session.size(), fresh.size(),
             refused ? ", some lines refused" : "", k);
}

static DWORD WINAPI drain(LPVOID) {
    for (;;) {
        std::string b64;
        AcquireSRWLockExclusive(&g_lock);
        if (g_pending.empty()) { g_running = false; ReleaseSRWLockExclusive(&g_lock); return 0; }
        b64.swap(g_pending.front());
        g_pending.erase(g_pending.begin());
        ReleaseSRWLockExclusive(&g_lock);
        try { process(b64); } catch (...) { logf("names.txt: a list could not be processed (out of memory?)"); }
    }
}

// Called by brand.h's dispatcher hook on the client thread: parse + copy + queue, never any file work here.
static void ui_cmd(const char* path, size_t n, char* reply, size_t cap) {
    const char* status = "off";
    try {
        const size_t pl = sizeof(kPrefix) - 1;
        if (!g_on) {
            status = "off";
        } else if (n == pl) {
            status = "on";
        } else {
            nmf::Req r; std::string full; int res = -1; bool start = false;
            if (n > pl && path[pl] == '/' && nmf::parse_req(path + pl + 1, n - pl - 1, r)) {
                AcquireSRWLockExclusive(&g_lock);
                res = g_asm.add(r, full);
                if (res == 1) {
                    if (g_pending.size() >= 8) g_pending.erase(g_pending.begin());   // never more than 8 waiting
                    g_pending.push_back(std::move(full));
                    if (!g_running) { g_running = true; start = true; }
                }
                ReleaseSRWLockExclusive(&g_lock);
            }
            if (res == 1) InterlockedIncrement(&g_lists);
            if (start && !QueueUserWorkItem(drain, nullptr, WT_EXECUTELONGFUNCTION)) {
                AcquireSRWLockExclusive(&g_lock); g_running = false; ReleaseSRWLockExclusive(&g_lock);
                logf("names.txt: could not queue the write (error %lu)", GetLastError());
            }
            if (res < 0) InterlockedIncrement(&g_refused);
            status = res >= 0 ? "ok" : "bad";
        }
    } catch (...) {
        status = "bad";
    }
    if (InterlockedIncrement(&g_firstAsk) == 1) logf("names.txt: the UI's script asked - answered \"%s\"", status);
    strncpy_s(reply, cap, status, _TRUNCATE);
}

// shexpDir: <game>\stonehearth_expanded in a player install, nullptr / "" in a dev run (answered "off"). True = names.txt is written.
static bool install(const wchar_t* shexpDir) {
    if (!g_installed) {
        g_installed = true;
        if (shexpDir && *shexpDir) { g_path = std::wstring(shexpDir) + L"\\names.txt"; g_on = true; }
        brand::g_namesCmd = &ui_cmd;
    }
    return g_on;
}

}   // namespace namesf
