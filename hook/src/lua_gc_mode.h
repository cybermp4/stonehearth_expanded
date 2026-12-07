// lua_gc_mode.h - "Lua garbage collector: Standard / Generational" (user 2026-12-03: "If the lua gc was better but costs
// more memory I am down to have that as a launcher option if possible unless that can be an in game settings option").
// The generational collector of our source-built lua-5.1.5.dll (hook\lua51, docs\lua_generational_gc.md; Lua 5.4/5.5's
// design in 5.1) as an opt-in player option. 200 save: 16.54 vs 16.07 ticks/s, fewer long Lua updates, +1.3-2 GB process
// memory. Default Standard (the base game's incremental collector, byte for byte).
// - The choice: Settings, System tab, our "Stonehearth Expanded" block (mods\stonehearth_expanded_settings\ui\
//   stonehearth_expanded_settings.js), saved on OK as user_settings.json mods.stonehearth.stonehearth_expanded_lua_gc =
//   true / false, and sent to the hook at once (GET .../luagc/1 or /0): it applies live, no restart.
// - features.ini lua_gc_gen: -1 = that choice decides (default), 0 / 1 = forced (tests, benchmark sets). Benchmark runs
//   (SHEXP_NO_USER_SETTINGS=1) do not read the Settings: the default, Standard.
// - How it reaches the dll (lradiant_stats.c radiant_gc_setmode, lgc.c gen_applymode): every 10 s while the choice is on
//   and the game runs (gate below) the hook calls radiant_gc_setmode(1); each Lua state switches at its next GC step on
//   its own thread, on the incremental cycle in progress (no stop-the-world mark). A state made after the last
//   setmode(1) - the next save's, made while it loads - waits for the next one, so loads stay incremental. Off:
//   radiant_gc_setmode(0) at once; each state leaves at its next step (5.5 minor2inc: an incremental sweep).
// - Only the PC that runs the game uses it (single player, or the host): a joined client runs no game ticks, so its gate
//   never opens. In multiplayer the host's choice is what changes the game speed.
// - GET /stonehearth/ui/stonehearth_expanded_hook/luagc (brand.h) -> "g<avail><src><choice>" for the page: avail '1' = this
//   lua dll has the generational collector; src 's' = the Settings decide (the page may change it), 'f' = features.ini,
//   'b' = a benchmark run; choice '1' = Generational.
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>

namespace lgcm {
static const uint64_t kMinTicks = 200;     // game ticks in total before the gate opens (~10 s at 1x)
static const uint64_t kWindowTicks = 100;  // ... and at least this many in the last 10-s window: the game runs (not paused, not loading)

// features.ini lua_gc_gen: 0 / 1 = forced; anything else (-1, the default) = the player's choice decides
inline bool forced(int feat) { return feat == 0 || feat == 1; }

// The saved choice in user_settings.json's text: "stonehearth_expanded_lua_gc" : true / false (a text search: the file
// has case-duplicate keys, no JSON round trip). -1 = not saved or not a boolean.
inline int parse_choice(const std::string& t) {
    const size_t k = t.find("\"stonehearth_expanded_lua_gc\"");
    if (k == std::string::npos) return -1;
    size_t p = t.find(':', k);
    if (p == std::string::npos) return -1;
    p = t.find_first_not_of(" \t\r\n", p + 1);
    if (p == std::string::npos) return -1;
    if (t.compare(p, 4, "true") == 0) return 1;
    if (t.compare(p, 5, "false") == 0) return 0;
    return -1;
}

// The choice at start: features.ini, a benchmark run, the saved choice (-1 = none). *src: 'f' / 'b' / 's' (only 's' may
// be changed from the page); *from says why, for the log.
inline int decide(int feat, bool noUser, int saved, char* src, const char** from) {
    if (forced(feat)) { *src = 'f'; *from = feat ? "features.ini: Generational" : "features.ini: Standard"; return feat; }
    if (noUser) { *src = 'b'; *from = "benchmark run: Settings not used, Standard (the default)"; return 0; }
    *src = 's';
    if (saved == 1) { *from = "Settings: Generational"; return 1; }
    if (saved == 0) { *from = "Settings: Standard"; return 0; }
    *from = "Settings: nothing saved, Standard (the default)"; return 0;
}

// The 10-s gate (snapshot thread): 1 = call radiant_gc_setmode(1) (a game in play), 0 = setmode(0), -1 = nothing now
// (choice on, but no game running: the main menu, a load, a pause - states keep the mode they are in).
inline int gate(bool choice, uint64_t ticksNow, uint64_t ticksBefore) {
    if (!choice) return 0;
    if (ticksNow >= kMinTicks && ticksNow >= ticksBefore + kWindowTicks) return 1;
    return -1;
}

// GET .../luagc[/0|/1]: tail = the bytes after the prefix. -1 = a query, 0 / 1 = the page's new choice, -2 = not valid.
inline int parse_cmd(const char* tail, size_t n) {
    if (n == 0) return -1;
    if (n == 2 && tail[0] == '/' && (tail[1] == '0' || tail[1] == '1')) return tail[1] - '0';
    return -2;
}

// may the page change it? only when the Settings decide (not forced in features.ini, not a benchmark run)
inline bool settable(char src) { return src == 's'; }

// the endpoint's reply "g<avail><src><choice>" (brand.h's small-string reply)
inline void reply(bool avail, char src, int choice, char* r, size_t cap) {
    snprintf(r, cap, "g%c%c%c", avail ? '1' : '0', src, choice ? '1' : '0');
}
}  // namespace lgcm
