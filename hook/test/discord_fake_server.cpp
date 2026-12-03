// discord_fake_server.cpp - offline stand-in for the Discord app's side of the local pipe, to check
// discord_ipc_probe.cpp (and later the hook's discord.h) without Discord: framing, handshake, READY, ping/pong,
// SET_ACTIVITY / clear, SUBSCRIBE, a join request + accept/decline, a join secret, and a refused handshake.
// It only creates its own pipe (default \\.\pipe\shexp-fake-discord) and never touches Discord's pipes.
//
//   discord_fake_server --role host|joiner [--pipe NAME] [--close-code N] [--reject-close] [--expect-secret-len N]
// --role         what the probe on the other end plays
// --close-code   refuse the handshake with a CLOSE frame carrying this code (e.g. 4006, "not authenticated")
// --reject-close answer CLOSE_ACTIVITY_REQUEST with an ERROR, so the probe must fall back to CLOSE_ACTIVITY_JOIN_REQUEST
// --expect-no-subscribe  host: the probe must NOT subscribe to join requests (probe --discord-accepts)
// --expect-no-answer     host: the probe must NOT answer a join request (probe --discord-accepts / --no-answer; DP8:
//                        the host accepts with Discord's own button)
// Exit code 0 = every expected step arrived well-formed (PASS), 1 = FAIL (the list says which).
#include "discord_ipc_common.h"
#include <stdlib.h>

using namespace dipc;

static const char kFakeUserId[] = "100000000000000001";
static const char kFakeSecret[] = "1.fakeSecretFromTheFakeServer";

int main(int argc, char** argv) {
    std::string role = "host", pipe = "\\\\.\\pipe\\shexp-fake-discord";
    int closeCode = 0, expectSecretLen = 0;
    bool rejectClose = false, expectNoSub = false, expectNoAnswer = false;
    for (int i = 1; i < argc; ++i) {
        std::string a = argv[i];
        auto next = [&](void) -> std::string { return i + 1 < argc ? argv[++i] : std::string(); };
        if (a == "--role") role = next();
        else if (a == "--pipe") pipe = next();
        else if (a == "--close-code") closeCode = atoi(next().c_str());
        else if (a == "--reject-close") rejectClose = true;
        else if (a == "--expect-secret-len") expectSecretLen = atoi(next().c_str());
        else if (a == "--expect-no-subscribe") expectNoSub = true;
        else if (a == "--expect-no-answer") expectNoAnswer = true;
        else { printf("fake: unknown option %s\n", a.c_str()); return 2; }
    }
    std::wstring wpipe(pipe.begin(), pipe.end());
    HANDLE h = CreateNamedPipeW(wpipe.c_str(), PIPE_ACCESS_DUPLEX, PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT,
                                1, 65536, 65536, 0, nullptr);
    if (h == INVALID_HANDLE_VALUE) { printf("fake: CreateNamedPipe failed (%lu)\n", GetLastError()); return 1; }
    printf("fake: waiting on %s (role %s)\n", pipe.c_str(), role.c_str());
    if (!ConnectNamedPipe(h, nullptr) && GetLastError() != ERROR_PIPE_CONNECTED) { printf("fake: connect failed\n"); return 1; }

    bool hsOk = false, pongOk = false, setOk = false, partyOk = false, secretOk = !expectSecretLen, subOk = false,
         replyOk = false, clearOk = false, framesOk = true, fallbackSeen = false, subSeen = false, answered = false;
    const char* pingPayload = "{\"probe_ping\":42}";

    // handshake
    uint32_t hdr[2];
    if (!read_exact(h, hdr, 8) || hdr[0] != OP_HANDSHAKE || hdr[1] > kMaxFrame) { printf("fake: bad handshake header\n"); return 1; }
    std::string hs(hdr[1], '\0');
    if (hdr[1] && !read_exact(h, &hs[0], hdr[1])) return 1;
    std::string cid;
    hsOk = hs.find("\"v\":1") != std::string::npos && find_str(hs, "client_id", cid) && !cid.empty();
    printf("fake: handshake %s (client_id %s)\n", hsOk ? "ok" : "BAD", cid.c_str());
    if (closeCode) {
        write_frame(h, OP_CLOSE, "{\"code\":" + std::to_string(closeCode) + ",\"message\":\"fake refusal\"}");
        FlushFileBuffers(h);
        Sleep(300);
        DisconnectNamedPipe(h); CloseHandle(h);
        printf("fake: refused the handshake with code %d -> %s\n", closeCode, hsOk ? "PASS" : "FAIL");
        return hsOk ? 0 : 1;
    }
    write_frame(h, OP_FRAME, "{\"cmd\":\"DISPATCH\",\"data\":{\"v\":1,\"config\":{},\"user\":{\"id\":\"200000000000000002\","
                              "\"username\":\"fake_self\"}},\"evt\":\"READY\",\"nonce\":null}");
    write_frame(h, OP_PING, pingPayload);

    for (;;) {
        if (!read_exact(h, hdr, 8)) break;                              // the probe closed the pipe: done
        if (hdr[1] > kMaxFrame) { framesOk = false; break; }
        std::string j(hdr[1], '\0');
        if (hdr[1] && !read_exact(h, &j[0], hdr[1])) { framesOk = false; break; }
        if (j.empty() || j.front() != '{' || j.back() != '}') { framesOk = false; printf("fake: malformed JSON: %s\n", j.c_str()); }
        if (hdr[0] == OP_PONG) { pongOk = j == pingPayload; printf("fake: pong %s\n", pongOk ? "ok" : "BAD"); continue; }
        if (hdr[0] != OP_FRAME) { printf("fake: unexpected op %u\n", hdr[0]); framesOk = false; continue; }
        std::string cmd, nonce, evt;
        find_str(j, "cmd", cmd); find_str(j, "nonce", nonce); find_str(j, "evt", evt);
        auto reply = [&](const std::string& data, bool error = false) {
            write_frame(h, OP_FRAME, "{\"cmd\":\"" + cmd + "\",\"data\":" + data + ",\"evt\":" + (error ? "\"ERROR\"" : "null") +
                                     ",\"nonce\":\"" + esc(nonce) + "\"}");
        };
        printf("fake: got %s%s%s\n", cmd.c_str(), evt.empty() ? "" : " ", evt.c_str());
        if (cmd == "SET_ACTIVITY") {
            bool hasPid = find_key(j, "pid") != std::string::npos;
            size_t act = find_key(j, "activity");
            if (act == std::string::npos) { clearOk = hasPid; reply("null"); continue; }
            setOk = hasPid && find_key(j, "timestamps", act) != std::string::npos && find_key(j, "details", act) != std::string::npos;
            if (role == "host") {
                partyOk = find_key(j, "party", act) != std::string::npos && j.find("\"size\":[", act) != std::string::npos;
                std::string s;
                if (expectSecretLen) secretOk = find_str(j, "join", s, act) && (int)s.size() == expectSecretLen;
            }
            reply("{\"state\":\"echo\"}");
        } else if (cmd == "SUBSCRIBE") {
            std::string want = role == "host" ? "ACTIVITY_JOIN_REQUEST" : "ACTIVITY_JOIN";
            subOk = evt == want;
            subSeen = true;
            reply("{\"evt\":\"" + esc(evt) + "\"}");
            if (evt == "ACTIVITY_JOIN_REQUEST")
                write_frame(h, OP_FRAME, std::string("{\"cmd\":\"DISPATCH\",\"data\":{\"user\":{\"id\":\"") + kFakeUserId +
                                         "\",\"username\":\"fake_friend\",\"avatar\":null}},\"evt\":\"ACTIVITY_JOIN_REQUEST\",\"nonce\":null}");
            if (evt == "ACTIVITY_JOIN")
                write_frame(h, OP_FRAME, std::string("{\"cmd\":\"DISPATCH\",\"data\":{\"secret\":\"") + kFakeSecret +
                                         "\"},\"evt\":\"ACTIVITY_JOIN\",\"nonce\":null}");
        } else if (cmd == "SEND_ACTIVITY_JOIN_INVITE" || cmd == "CLOSE_ACTIVITY_JOIN_REQUEST") {
            std::string uid; find_str(j, "user_id", uid);
            replyOk = uid == kFakeUserId;
            answered = true;
            if (cmd == "CLOSE_ACTIVITY_JOIN_REQUEST") fallbackSeen = true;
            reply("null");
        } else if (cmd == "CLOSE_ACTIVITY_REQUEST") {
            std::string uid; find_str(j, "user_id", uid);
            answered = true;
            if (rejectClose) reply("{\"code\":4000,\"message\":\"fake: unknown command\"}", true);
            else { replyOk = uid == kFakeUserId; reply("null"); }
        } else {
            reply("{\"code\":4000,\"message\":\"fake: unknown command\"}", true);
        }
    }
    DisconnectNamedPipe(h); CloseHandle(h);

    bool subGood = expectNoSub ? !subSeen : subOk;
    bool ok = hsOk && pongOk && setOk && subGood && clearOk && framesOk;
    if (role == "host") ok = ok && partyOk && secretOk && (expectNoAnswer ? !answered : replyOk) && (!rejectClose || fallbackSeen);
    printf("fake: handshake %d pong %d set %d sub %d%s clear %d frames %d", hsOk, pongOk, setOk, subGood,
           expectNoSub ? " (none wanted)" : "", clearOk, framesOk);
    if (role == "host") printf(" party %d secret %d reply %d%s fallback %d", partyOk, secretOk,
                               expectNoAnswer ? !answered : replyOk, expectNoAnswer ? " (no answer wanted)" : "", fallbackSeen);
    printf(" -> %s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
