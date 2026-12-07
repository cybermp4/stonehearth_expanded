// Offline test for the "Lua garbage collector" choice (hook\src\lua_gc_mode.h): the hook's side of the player switch.
//  1. forced: features.ini lua_gc_gen 0 / 1 force, -1 (and anything else) leaves it to the Settings.
//  2. parse_choice: user_settings.json text, "stonehearth_expanded_lua_gc" : true / false (spaces, newlines, other keys
//     around it); anything else is "not saved".
//  3. decide: features.ini > benchmark run > saved choice > the default Standard; the source letter ('f' / 'b' / 's').
//  4. gate: on only while the choice is on and the game runs (>= kMinTicks in total, >= kWindowTicks in the window);
//     off at once when the choice is off; nothing while the game does not run (menu, load, pause).
//  5. the endpoint: parse_cmd (query, /0, /1, nothing else), settable (only 's'), the reply "g<avail><src><choice>".
// Usage: lua_gc_mode_test.exe   Exit code 0 = every check passed.
#include <cstdio>
#include <cstring>
#include <string>
#include "lua_gc_mode.h"

static int g_fail = 0, g_checks = 0;
#define CHECK(c, ...) do { g_checks++; if (!(c)) { g_fail++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while (0)

int main() {
    // 1. forced
    CHECK(lgcm::forced(0) && lgcm::forced(1), "0 and 1 are forced");
    CHECK(!lgcm::forced(-1) && !lgcm::forced(2) && !lgcm::forced(9), "-1 / 2 / 9 are not forced");

    // 2. parse_choice
    CHECK(lgcm::parse_choice("") == -1, "empty file: not saved");
    CHECK(lgcm::parse_choice("{\"mods\":{\"stonehearth\":{\"stonehearth_expanded_lua_gc\":true}}}") == 1, "true");
    CHECK(lgcm::parse_choice("{\"stonehearth_expanded_lua_gc\" :\r\n   false , \"x\": true}") == 0, "false with spaces / newlines");
    CHECK(lgcm::parse_choice("{\"stonehearth_expanded_lua_gc\": 1}") == -1, "a number is not a choice");
    CHECK(lgcm::parse_choice("{\"stonehearth_expanded_lua_gc\": \"true\"}") == -1, "a string is not a choice");
    CHECK(lgcm::parse_choice("{\"stonehearth_expanded_lua_gc_old\": true}") == -1, "another key that starts the same");
    CHECK(lgcm::parse_choice("{\"stonehearth_expanded_net_compression\": 6, \"speed_cap\": true}") == -1, "other keys only");
    CHECK(lgcm::parse_choice("{\"stonehearth_expanded_lua_gc\": tru") == -1, "cut-off file");

    // 3. decide
    char src = 0; const char* from = nullptr;
    CHECK(lgcm::decide(1, true, 0, &src, &from) == 1 && src == 'f', "features.ini 1 beats a benchmark run and a saved Standard");
    CHECK(lgcm::decide(0, false, 1, &src, &from) == 0 && src == 'f', "features.ini 0 beats a saved Generational");
    CHECK(lgcm::decide(-1, true, 1, &src, &from) == 0 && src == 'b', "benchmark run: Standard, the saved choice is not used");
    CHECK(lgcm::decide(-1, false, 1, &src, &from) == 1 && src == 's', "saved Generational");
    CHECK(lgcm::decide(-1, false, 0, &src, &from) == 0 && src == 's', "saved Standard");
    CHECK(lgcm::decide(-1, false, -1, &src, &from) == 0 && src == 's', "nothing saved: Standard (the default)");
    CHECK(lgcm::decide(7, false, -1, &src, &from) == 0 && src == 's', "an unknown features.ini value: the Settings, nothing saved");
    CHECK(from && strstr(from, "default"), "the log line names the default");

    // 4. gate
    CHECK(lgcm::gate(false, 100000, 0) == 0, "choice off: setmode(0), whatever the ticks");
    CHECK(lgcm::gate(false, 0, 0) == 0, "choice off in the menu: setmode(0)");
    CHECK(lgcm::gate(true, 0, 0) == -1, "choice on, main menu (no ticks): nothing");
    CHECK(lgcm::gate(true, lgcm::kMinTicks - 1, 0) == -1, "choice on, fewer than kMinTicks in total: nothing");
    CHECK(lgcm::gate(true, lgcm::kMinTicks, 0) == 1, "choice on, kMinTicks reached in the window: setmode(1)");
    CHECK(lgcm::gate(true, 5000, 5000) == -1, "choice on, paused (no ticks in the window): nothing");
    CHECK(lgcm::gate(true, 5000 + lgcm::kWindowTicks - 1, 5000) == -1, "choice on, too few ticks in the window: nothing");
    CHECK(lgcm::gate(true, 5000 + lgcm::kWindowTicks, 5000) == 1, "choice on, the game runs: setmode(1)");

    // 5. the endpoint
    CHECK(lgcm::parse_cmd("", 0) == -1, "query");
    CHECK(lgcm::parse_cmd("/1", 2) == 1 && lgcm::parse_cmd("/0", 2) == 0, "/1 and /0");
    CHECK(lgcm::parse_cmd("/2", 2) == -2 && lgcm::parse_cmd("/", 1) == -2 && lgcm::parse_cmd("/10", 3) == -2 &&
          lgcm::parse_cmd("x1", 2) == -2, "anything else is refused");
    CHECK(lgcm::settable('s') && !lgcm::settable('f') && !lgcm::settable('b'), "only the Settings source may be changed");
    char r[16];
    lgcm::reply(true, 's', 1, r, sizeof(r)); CHECK(!strcmp(r, "g1s1"), "reply g1s1 (%s)", r);
    lgcm::reply(false, 'b', 0, r, sizeof(r)); CHECK(!strcmp(r, "g0b0"), "reply g0b0 (%s)", r);
    lgcm::reply(true, 'f', 0, r, sizeof(r)); CHECK(!strcmp(r, "g1f0"), "reply g1f0 (%s)", r);

    printf("%d checks, %d failed\n", g_checks, g_fail);
    printf(g_fail ? "FAIL\n" : "PASS\n");
    return g_fail ? 1 : 0;
}
