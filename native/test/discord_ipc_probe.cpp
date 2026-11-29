// discord_ipc_probe.cpp - T0 of docs\discord_presence.md (section 11): does Discord's plain local pipe (RPC over IPC)
// still do presence AND Join for an app that never logs in?
//
// Talks ONLY to the Discord app on this PC, through \\.\pipe\discord-ipc-N (or --pipe for the offline fake server).
// No network code. Every value it sends is test data (no Steam IDs, no game data). Nothing is written to disk.
//
// Usage (Discord running and signed in; <id> = the Application ID of the "Stonehearth Expanded" app):
//   discord_ipc_probe --app <id>                     host: sets a test card with party (1 of 4) + an Ask-to-Join
//                                                    secret, waits for join requests and accepts them
//   discord_ipc_probe --app <id> --role joiner       joiner: waits for Discord to hand it a join secret
// Options:
//   --seconds N         how long to stay (default 300)
//   --index N           use \\.\pipe\discord-ipc-N only (Discord PTB / Canary next to Stable use another N)
//   --pipe NAME         use this pipe name (the offline fake server: \\.\pipe\shexp-fake-discord)
//   --secret-len N      length of the test join secret (default 57; 200 tests the size limit)
//   --no-secret         host: presence + party only, no Join (does the party size show on its own?)
//   --decline           host: decline join requests instead of accepting them
//   --discord-accepts   host: do not subscribe to join requests and never answer them; you accept with Discord's own
//                       "Invite to Join" button in the DM (DP8: the game has no Accept prompt). Does Discord still offer it?
//   --no-answer         host: subscribe to join requests and print them, but never answer (fallback for the above)
//   --ms                send timestamps.start in milliseconds instead of seconds
//   --button-label L --button-url U   host: add one button (only with a URL you chose)
//   --raw               print every frame from Discord in full (may include your Discord user name / id)
// Exit code: 0 = every step that ran answered without an error, 1 = something failed (the summary says what).
#include "discord_ipc_common.h"
#include <vector>
#include <stdlib.h>

using namespace dipc;

namespace {

struct Opts {
    std::string app, role = "host", pipe, buttonLabel, buttonUrl;
    int index = -1, seconds = 300, secretLen = 57, updateAfter = 60;
    bool noSecret = false, decline = false, ms = false, raw = false, discordAccepts = false, noAnswer = false;
};

struct Result {
    std::string handshake = "not run", setActivity = "not run", subscribe = "not run", update = "not run",
                clear = "not run", reply = "not run";
    int joinRequests = 0, joinsReceived = 0;
    std::string joinSecret;
};

HANDLE g_pipe = INVALID_HANDLE_VALUE;
bool g_closed = false;
int g_nonce = 0;
Opts g_o;
Result g_r;
std::vector<std::string> g_pendingRequests;   // user ids of ACTIVITY_JOIN_REQUEST events not answered yet
std::string g_mySecret;

void print_frame(uint32_t op, const std::string& j) {
    if (g_o.raw) { printf("<- op %u: %s\n", op, j.c_str()); return; }
    std::string evt, cmd;
    find_str(j, "evt", evt);
    find_str(j, "cmd", cmd);
    if (cmd == "DISPATCH") { printf("<- event %s\n", evt.c_str()); return; }   // event details are printed by handle()
    std::string s = j.size() > 700 ? j.substr(0, 700) + "...(cut)" : j;
    printf("<- op %u: %s\n", op, s.c_str());
}

// Handles pings, close and events. Returns the frame's nonce ("" for events) so wait_reply can match it.
std::string handle(uint32_t op, const std::string& j) {
    print_frame(op, j);
    if (op == OP_PING) { write_frame(g_pipe, OP_PONG, j); printf("-> pong\n"); return ""; }
    if (op == OP_CLOSE) {
        std::string msg; find_str(j, "message", msg);
        size_t c = find_key(j, "code");
        printf("   Discord closed the connection: code %s, \"%s\"\n",
               c == std::string::npos ? "?" : j.substr(c, j.find_first_of(",}", c) - c).c_str(), msg.c_str());
        g_closed = true;
        return "";
    }
    if (op != OP_FRAME) return "";
    std::string cmd, evt, nonce;
    find_str(j, "cmd", cmd);
    find_str(j, "evt", evt);
    find_str(j, "nonce", nonce);
    if (cmd == "DISPATCH" && evt == "ACTIVITY_JOIN_REQUEST") {
        size_t u = find_key(j, "user");
        std::string id, name;
        if (u != std::string::npos) { find_str(j, "id", id, u); find_str(j, "username", name, u); }
        printf("   JOIN REQUEST from \"%s\" (user id ...%s)\n", name.c_str(), id.size() > 4 ? id.substr(id.size() - 4).c_str() : id.c_str());
        ++g_r.joinRequests;
        if (!id.empty()) g_pendingRequests.push_back(id);
    } else if (cmd == "DISPATCH" && evt == "ACTIVITY_JOIN") {
        std::string secret; find_str(j, "secret", secret);
        printf("   JOIN SECRET RECEIVED (%zu chars): %s\n", secret.size(), secret.c_str());
        ++g_r.joinsReceived;
        g_r.joinSecret = secret;
    } else if (cmd == "DISPATCH" && evt == "READY") {
        printf("   READY (signed-in user received; not printed without --raw)\n");
    }
    return nonce;
}

// Waits for the reply carrying `nonce`, handling other frames meanwhile. Returns "ok", "error <code> <message>",
// "timeout" or "closed".
std::string wait_reply(const std::string& nonce, int timeoutMs) {
    DWORD start = GetTickCount();
    while ((int)(GetTickCount() - start) < timeoutMs) {
        uint32_t op; std::string j;
        int r = poll_frame(g_pipe, op, j);
        if (r < 0) { g_closed = true; return "closed"; }
        if (r == 0) { if (g_closed) return "closed"; Sleep(20); continue; }
        std::string n = handle(op, j);
        if (g_closed) return "closed";
        if (!n.empty() && n == nonce) {
            std::string evt; find_str(j, "evt", evt);
            if (evt == "ERROR") {
                std::string msg; find_str(j, "message", msg);
                size_t c = find_key(j, "code");
                std::string code = c == std::string::npos ? "?" : j.substr(c, j.find_first_of(",}", c) - c);
                return "error " + code + " " + msg;
            }
            return "ok";
        }
    }
    return "timeout";
}

std::string send_cmd(const std::string& cmd, const std::string& argsJson, const char* evt = nullptr) {
    std::string nonce = std::to_string(++g_nonce);
    std::string j = "{\"cmd\":\"" + cmd + "\",\"nonce\":\"" + nonce + "\"";
    if (evt) j += std::string(",\"evt\":\"") + evt + "\"";
    if (!argsJson.empty()) j += ",\"args\":" + argsJson;
    j += "}";
    printf("-> %s%s%s\n", cmd.c_str(), evt ? " " : "", evt ? evt : "");
    if (!write_frame(g_pipe, OP_FRAME, j)) { g_closed = true; return "closed"; }
    std::string r = wait_reply(nonce, 10000);
    printf("   reply: %s\n", r.c_str());
    return r;
}

std::string activity_json(bool host, int partyNow, uint64_t start, const std::string& partyId) {
    std::string a = "{";
    if (host) {
        a += "\"details\":\"" + esc(partyNow > 1 ? "35 hearthlings \xC2\xB7 Ascendancy" : "34 hearthlings \xC2\xB7 Ascendancy") + "\"";
        a += ",\"state\":\"" + esc(partyNow > 1 ? "Hosting \xC2\xB7 Summer, day 15" : "Hosting \xC2\xB7 Summer, day 14") + "\"";
    } else {
        a += "\"details\":\"Probe: joiner\",\"state\":\"Waiting for a join\"";
    }
    a += ",\"timestamps\":{\"start\":" + std::to_string(start) + "}";
    a += ",\"assets\":{\"large_image\":\"logo\",\"large_text\":\"Stonehearth Expanded (probe)\"";
    if (host) a += ",\"small_image\":\"rain\",\"small_text\":\"Rain\"";   // a weather key (docs section 1)
    a += "}";
    if (host) {
        a += ",\"party\":{\"id\":\"" + partyId + "\",\"size\":[" + std::to_string(partyNow) + ",4]}";
        if (!g_o.noSecret) a += ",\"secrets\":{\"join\":\"" + esc(g_mySecret) + "\"}";
        if (!g_o.buttonUrl.empty())
            a += ",\"buttons\":[{\"label\":\"" + esc(g_o.buttonLabel.empty() ? "Get Stonehearth Expanded" : g_o.buttonLabel) +
                 "\",\"url\":\"" + esc(g_o.buttonUrl) + "\"}]";
    }
    a += ",\"instance\":false}";
    return a;
}

bool open_pipe() {
    std::vector<std::wstring> names;
    if (!g_o.pipe.empty()) names.push_back(std::wstring(g_o.pipe.begin(), g_o.pipe.end()));
    else for (int i = 0; i < 10; ++i) if (g_o.index < 0 || g_o.index == i) names.push_back(L"\\\\.\\pipe\\discord-ipc-" + std::to_wstring(i));
    for (auto& n : names) {
        HANDLE h = CreateFileW(n.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
        if (h != INVALID_HANDLE_VALUE) { g_pipe = h; printf("connected to %ls\n", n.c_str()); return true; }
    }
    printf("no Discord pipe found (is the Discord desktop app running?)\n");
    return false;
}

bool digits(const std::string& s) {
    if (s.size() < 5 || s.size() > 25) return false;
    for (char c : s) if (c < '0' || c > '9') return false;
    return true;
}

void summary() {
    printf("\n==== SUMMARY (%s) ====\n", g_o.role.c_str());
    printf("handshake        : %s\n", g_r.handshake.c_str());
    printf("set_activity     : %s\n", g_r.setActivity.c_str());
    printf("subscribe        : %s\n", g_r.subscribe.c_str());
    if (g_o.role == "host") {
        printf("update (2 of 4)  : %s\n", g_r.update.c_str());
        printf("join requests    : %d (reply: %s)\n", g_r.joinRequests, g_r.reply.c_str());
        if (!g_o.noSecret) printf("join secret sent : %zu chars: %s\n", g_mySecret.size(), g_mySecret.c_str());
    } else {
        printf("joins received   : %d%s%s\n", g_r.joinsReceived, g_r.joinSecret.empty() ? "" : ", secret ", g_r.joinSecret.c_str());
    }
    printf("clear            : %s\n", g_r.clear.c_str());
    printf("timestamps.start : sent in %s - check the elapsed time on the card\n", g_o.ms ? "milliseconds" : "seconds");
}

bool all_ok() {
    auto ok = [](const std::string& s) { return s == "ok" || s == "not run"; };
    auto endsOk = [](const std::string& s) { return s == "not run" || (s.size() >= 2 && s.compare(s.size() - 2, 2, "ok") == 0); };
    return g_r.handshake == "ok" && ok(g_r.setActivity) && ok(g_r.subscribe) && ok(g_r.update) && ok(g_r.clear) &&
           endsOk(g_r.reply);
}

}   // namespace

int main(int argc, char** argv) {
    for (int i = 1; i < argc; ++i) {
        std::string a = argv[i];
        auto next = [&](void) -> std::string { return i + 1 < argc ? argv[++i] : std::string(); };
        if (a == "--app") g_o.app = next();
        else if (a == "--role") g_o.role = next();
        else if (a == "--pipe") g_o.pipe = next();
        else if (a == "--index") g_o.index = atoi(next().c_str());
        else if (a == "--seconds") g_o.seconds = atoi(next().c_str());
        else if (a == "--secret-len") g_o.secretLen = atoi(next().c_str());
        else if (a == "--update-after") g_o.updateAfter = atoi(next().c_str());   // self-test only
        else if (a == "--no-secret") g_o.noSecret = true;
        else if (a == "--decline") g_o.decline = true;
        else if (a == "--discord-accepts") g_o.discordAccepts = true;
        else if (a == "--no-answer") g_o.noAnswer = true;
        else if (a == "--ms") g_o.ms = true;
        else if (a == "--raw") g_o.raw = true;
        else if (a == "--button-label") g_o.buttonLabel = next();
        else if (a == "--button-url") g_o.buttonUrl = next();
        else { printf("unknown option %s (see the comment at the top of discord_ipc_probe.cpp)\n", a.c_str()); return 2; }
    }
    if (!digits(g_o.app)) { printf("--app <Application ID> is required (digits only, from the Discord developer portal)\n"); return 2; }
    if (g_o.role != "host" && g_o.role != "joiner") { printf("--role must be host or joiner\n"); return 2; }
    if (g_o.secretLen < 1 || g_o.secretLen > 1000) g_o.secretLen = 57;
    if (g_o.seconds < 5) g_o.seconds = 5;
    bool host = g_o.role == "host";

    if (!open_pipe()) { summary(); return 1; }

    // handshake
    std::string hs = "{\"v\":1,\"client_id\":\"" + g_o.app + "\"}";
    printf("-> handshake\n");
    if (!write_frame(g_pipe, OP_HANDSHAKE, hs)) { g_r.handshake = "write failed"; summary(); return 1; }
    g_r.handshake = "timeout";
    for (DWORD t0 = GetTickCount(); GetTickCount() - t0 < 10000 && !g_closed;) {
        uint32_t op; std::string j;
        int r = poll_frame(g_pipe, op, j);
        if (r < 0) { g_closed = true; break; }
        if (r == 0) { Sleep(20); continue; }
        handle(op, j);
        std::string evt; find_str(j, "evt", evt);
        if (op == OP_FRAME && evt == "READY") { g_r.handshake = "ok"; break; }
    }
    if (g_closed && g_r.handshake != "ok") g_r.handshake = "refused (Discord closed the connection)";
    if (g_r.handshake != "ok") { summary(); CloseHandle(g_pipe); return 1; }

    uint64_t start = g_o.ms ? unix_seconds() * 1000ULL : unix_seconds();
    std::string partyId = "probe-" + random_token(16);
    if (host && !g_o.noSecret) g_mySecret = "1." + random_token(g_o.secretLen > 2 ? g_o.secretLen - 2 : 1);

    std::string pid = std::to_string(GetCurrentProcessId());
    g_r.setActivity = send_cmd("SET_ACTIVITY", "{\"pid\":" + pid + ",\"activity\":" + activity_json(host, 1, start, partyId) + "}");
    if (!g_closed && !(host && g_o.discordAccepts))
        g_r.subscribe = send_cmd("SUBSCRIBE", "", host ? "ACTIVITY_JOIN_REQUEST" : "ACTIVITY_JOIN");
    if (host && (g_o.discordAccepts || g_o.noAnswer))
        printf("\nThis host never answers a join request: accept with Discord's own \"Invite to Join\" button in the DM.\n");
    if (host) printf("\nNow, from the SECOND Discord account: open this account's profile card, press Ask to Join.\n"
                     "(Also look at the card itself: texts, party size, elapsed time, images, button.)\n\n");
    else printf("\nNow: the HOST probe must be running on the other account; press Ask to Join on the host's card.\n\n");

    DWORD t0 = GetTickCount();
    bool updated = false;
    while (!g_closed && (int)(GetTickCount() - t0) < g_o.seconds * 1000) {
        uint32_t op; std::string j;
        int r = poll_frame(g_pipe, op, j);
        if (r < 0) { g_closed = true; break; }
        if (r > 0) { handle(op, j); continue; }
        if (host && !updated && (int)(GetTickCount() - t0) > g_o.updateAfter * 1000) {   // one update (default after 60 s): party 2 of 4, new texts
            updated = true;
            g_r.update = send_cmd("SET_ACTIVITY", "{\"pid\":" + pid + ",\"activity\":" + activity_json(true, 2, start, partyId) + "}");
        }
        if (g_o.discordAccepts || g_o.noAnswer) g_pendingRequests.clear();   // printed by handle(); left to Discord's button
        while (!g_pendingRequests.empty() && !g_closed) {
            std::string id = g_pendingRequests.back(); g_pendingRequests.pop_back();
            std::string args = "{\"user_id\":\"" + esc(id) + "\"}";
            if (!g_o.decline) g_r.reply = "accept: " + send_cmd("SEND_ACTIVITY_JOIN_INVITE", args);
            else {
                std::string r1 = send_cmd("CLOSE_ACTIVITY_REQUEST", args);           // name in Discord's RPC docs
                if (r1 == "ok") g_r.reply = "decline (CLOSE_ACTIVITY_REQUEST): ok";
                else g_r.reply = "decline: CLOSE_ACTIVITY_REQUEST " + r1 + "; CLOSE_ACTIVITY_JOIN_REQUEST " +
                                 send_cmd("CLOSE_ACTIVITY_JOIN_REQUEST", args);       // name in discord-rpc's source
            }
        }
        if (!host && g_r.joinsReceived > 0 && GetTickCount() - t0 > 3000) break;   // joiner: done once a secret came
        Sleep(50);
    }
    if (!g_closed) g_r.clear = send_cmd("SET_ACTIVITY", "{\"pid\":" + pid + "}");
    CloseHandle(g_pipe);
    summary();
    return all_ok() ? 0 : 1;
}
