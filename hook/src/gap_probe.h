// gap_probe.h - gap_probe=1 (measurement only, off by default; 1.1 item 22, side note item22_multicore_map.md "gap probe"):
// where the server frame's time OUTSIDE Simulation::LoopIteration goes. At 200 / 4x that is ~3.45 ms per tick after the
// job deadline, so every ms of it lengthens the frame (~+1.6 % ticks/s per ms). Part of it could move to a worker
// (send_async) - build that only if >= ~1 ms/t of it is movable.
//
// The frame (0x777420, called once per server frame; decompile _global_004.c):
//   1. a "time left" log block (log level > 6 only)
//   2. Steam: 0x278A20 (callbacks of the Steam singleton) + the auth lambda when set; then for each remote client,
//      newest first, 0x7A5060(client) (an 11-byte thunk: client+0x78 -> vtable slot 3)
//   3. 0x77ACC0(sim): the server main step (connections; net_stream_re_notes.md)
//   4. 0x780A50(sim, 1): SendClientUpdates to the local client: per client 0x7817C0 -> Streamer::Flush 0x519070 (the
//      DataStore encode 0xE24630 -> 0x7C85E0 inside it) -> SendQueue::Flush 0x69E900; SendQueue::Push 0x6A0D20 (ByteSize
//      + serialization of each Update into the queue's buffer, inside the streamer flush and the replies) = the part a
//      send worker could take (send_path.md). net_probe's Push detour goes behind this one when both are on.
//   5. the loop deadline, then LoopIteration 0x76BD30 (PH_ITER), then IdleUntilDeadline 0x76B650 (PH_IDLEWAIT)
// Rows: per ticked frame (the iteration ran a game tick), ms per tick of 2-4 and of what is left ("other": 1 + the
// singleton checks), plus the send's children. 0x7C85E0 outside the send (saves, other streams) is counted apart.
// Every detour is a plain pass-through on other threads and outside the frame; the probe changes no engine data.
#pragma once
#include <cstdint>

namespace gapp {

enum { G_FRAME, G_STEAM, G_CLIENTS, G_MAIN, G_SEND, G_SFLUSH, G_SQFLUSH, G_PUSH, G_SENCODE, G_ENCODE_OTHER, G_N };
static const char* const kNames[G_N] = { "frame", "steam_callbacks", "remote_client_steps", "main_step", "local_send",
                                         "send_streamer_flush", "send_queue_flush", "send_queue_push", "send_lua_encode", "lua_encode_elsewhere" };
// sites: RVA, first 16 bytes, stolen bytes (whole instructions, hand-decoded from stonehearthd.dll 1.1.0.949)
static const Site kSites[G_N] = {
    { 0x777420, {0x40,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0xAC,0x24}, 6, "Simulation frame (gap_probe)" },      // push rbp; push rsi; push rdi; push r12
    { 0x278A20, {0x40,0x53,0x48,0x83,0xEC,0x20,0x80,0xB9,0x11,0x01,0x00,0x00,0x00,0x48,0x8B,0xD9}, 6, "Steam callbacks (gap_probe)" },       // push rbx; sub rsp,20h
    { 0x7A5060, {0x48,0x8B,0x49,0x78,0x48,0x8B,0x01,0x48,0xFF,0x60,0x18,0xCC,0xCC,0xCC,0xCC,0xCC}, 7, "remote client step (gap_probe)" },    // mov rcx,[rcx+78h]; mov rax,[rcx]
    { 0x77ACC0, {0x48,0x8B,0xC4,0x55,0x48,0x8D,0x68,0xA1,0x48,0x81,0xEC,0xD0,0x00,0x00,0x00,0x48}, 8, "server main step (gap_probe)" },      // mov rax,rsp; push rbp; lea rbp,[rax-5Fh]
    { 0x780A50, {0x88,0x54,0x24,0x10,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57,0x48}, 5, "SendClientUpdates local (gap_probe)" }, // mov [rsp+10h],dl; push rbp
    { 0x519070, {0x40,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x56,0x41,0x57,0x48,0x8B,0xEC,0x48,0x83}, 5, "Streamer::Flush (gap_probe)" },       // push rbp; push rbx; push rsi; push rdi
    { 0x69E900, {0x48,0x89,0x4C,0x24,0x08,0x55,0x53,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41}, 5, "SendQueue::Flush (gap_probe)" },      // mov [rsp+8],rcx
    { 0x6A0D20, {0x48,0x89,0x54,0x24,0x10,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}, 5, "SendQueue::Push (gap_probe)" },       // mov [rsp+10h],rdx
    { 0x7C85E0, {0x4C,0x8B,0xDC,0x41,0x56,0x48,0x83,0xEC,0x70,0x49,0xC7,0x43,0xB8,0xFE,0xFF,0xFF}, 5, "Lua data encode (gap_probe)" },       // mov r11,rsp; push r14
    { 0, {}, 0, nullptr },                                                                                                          // (G_ENCODE_OTHER: same site)
};
static gen4_t g_orig[G_N];

struct Acc {
    int64_t ticks[G_N] = {};          // QPC ticks (G_FRAME: whole frames)
    uint64_t calls[G_N] = {};
    int64_t iterTicks = 0, idleTicks = 0, otherTicks = 0;   // LoopIteration, IdleUntilDeadline, frame - (those + 2-4)
    uint64_t frames = 0;
};
static Acc g_all, g_ticked;           // all frames / frames whose iteration ran a game tick (server thread writes)
static int64_t g_cur[G_N];            // the running frame's ticks (server thread)
static uint64_t g_curCalls[G_N];
static int g_inFrame = 0, g_sendDepth = 0;   // server thread

struct Depth {                        // restores the depth even when an engine exception unwinds through the detour
    int& d; explicit Depth(int& x) : d(x) { d++; } ~Depth() { d--; }
    Depth(const Depth&) = delete; Depth& operator=(const Depth&) = delete;
};

static inline int64_t qpc() { LARGE_INTEGER q; QueryPerformanceCounter(&q); return q.QuadPart; }

static uint64_t hk_frame(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (GetCurrentThreadId() != g_serverTid || g_inFrame) return g_orig[G_FRAME](a, b, c, d);
    for (int i = 0; i < G_N; i++) { g_cur[i] = 0; g_curCalls[i] = 0; }
    const int64_t it0 = g_phase.ticks[PH_ITER], id0 = g_phase.ticks[PH_IDLEWAIT];   // (this thread writes them)
    struct InFrame { InFrame() { g_inFrame = 1; } ~InFrame() { g_inFrame = 0; } } inFrame;
    const int64_t q0 = qpc();
    const uint64_t r = g_orig[G_FRAME](a, b, c, d);
    const int64_t frame = qpc() - q0;
    const int64_t dIter = g_phase.ticks[PH_ITER] - it0, dIdle = g_phase.ticks[PH_IDLEWAIT] - id0;
    const int64_t other = frame - dIter - dIdle - g_cur[G_STEAM] - g_cur[G_CLIENTS] - g_cur[G_MAIN] - g_cur[G_SEND];
    Acc* accs[2] = { &g_all, t_state.lastTicked ? &g_ticked : nullptr };
    for (Acc* x : accs) {
        if (!x) continue;
        x->frames++; x->ticks[G_FRAME] += frame; x->calls[G_FRAME]++;
        x->iterTicks += dIter; x->idleTicks += dIdle; x->otherTicks += other;
        for (int i = 1; i < G_N; i++) { x->ticks[i] += g_cur[i]; x->calls[i] += g_curCalls[i]; }
    }
    return r;
}

// a timed child: counted when it runs on the server thread inside the frame but outside LoopIteration (2-4), or for the
// send's children, inside the local send
template <int ID>
static uint64_t hk_part(uint64_t a, uint64_t b, uint64_t c, uint64_t d) {
    if (GetCurrentThreadId() != g_serverTid) return g_orig[ID](a, b, c, d);
    int id = ID;
    if (ID == G_SFLUSH || ID == G_SQFLUSH || ID == G_PUSH || ID == G_SENCODE) {
        if (g_sendDepth <= 0) {
            if (ID != G_SENCODE) return g_orig[ID](a, b, c, d);
            id = G_ENCODE_OTHER;              // the encoder elsewhere (saves, other streams): counted apart, any context
        }
    }
    else if (!g_inFrame || t_state.inIter) return g_orig[ID](a, b, c, d);
    const int64_t q0 = qpc();
    uint64_t r;
    if (ID == G_SEND) { Depth dd(g_sendDepth); r = g_orig[ID](a, b, c, d); }
    else r = g_orig[ID](a, b, c, d);
    const int64_t dt = qpc() - q0;
    if (id == G_ENCODE_OTHER && !g_inFrame) {     // outside any frame: straight into both totals' "elsewhere" row
        g_all.ticks[id] += dt; g_all.calls[id]++;
        return r;
    }
    g_cur[id] += dt; g_curCalls[id]++;
    return r;
}

inline void* detour(int i) {
    switch (i) {
        case G_FRAME: return (void*)hk_frame;
        case G_STEAM: return (void*)hk_part<G_STEAM>;
        case G_CLIENTS: return (void*)hk_part<G_CLIENTS>;
        case G_MAIN: return (void*)hk_part<G_MAIN>;
        case G_SEND: return (void*)hk_part<G_SEND>;
        case G_SFLUSH: return (void*)hk_part<G_SFLUSH>;
        case G_SQFLUSH: return (void*)hk_part<G_SQFLUSH>;
        case G_PUSH: return (void*)hk_part<G_PUSH>;
        case G_SENCODE: return (void*)hk_part<G_SENCODE>;
        default: return nullptr;
    }
}

// G_ENCODE_OTHER shares G_SENCODE's site and original
inline void link_shared() { g_orig[G_ENCODE_OTHER] = g_orig[G_SENCODE]; }

// cumulative line (every 60 s), for window diffs: ms over ticked frames, with the game tick count
inline void log_line() {
    const Acc& x = g_ticked;
    if (!x.frames) return;
    const double f = 1000.0 / (double)g_qpf.QuadPart;
    logf("gap_probe (cumulative ms over %llu ticked frames, game tick %llu): frame %.1f = iteration %.1f + idle wait %.1f + steam %.1f "
         "+ remote clients %.1f (%llu calls) + main step %.1f + local send %.1f + other %.1f; send: streamer flush %.1f (lua encode %.1f, "
         "%llu calls), send queue push %.1f (%llu calls: ByteSize + serialize into the queue), send queue flush %.1f; lua encode "
         "elsewhere %.1f (all frames %.1f)",
         (unsigned long long)x.frames, (unsigned long long)g_phase.gameTicks, x.ticks[G_FRAME] * f, x.iterTicks * f, x.idleTicks * f,
         x.ticks[G_STEAM] * f, x.ticks[G_CLIENTS] * f, (unsigned long long)x.calls[G_CLIENTS], x.ticks[G_MAIN] * f, x.ticks[G_SEND] * f,
         x.otherTicks * f, x.ticks[G_SFLUSH] * f, x.ticks[G_SENCODE] * f, (unsigned long long)x.calls[G_SENCODE], x.ticks[G_PUSH] * f,
         (unsigned long long)x.calls[G_PUSH], x.ticks[G_SQFLUSH] * f,
         x.ticks[G_ENCODE_OTHER] * f, g_all.ticks[G_ENCODE_OTHER] * f);
}

// summary.txt rows (whole run): ms per ticked frame
inline void summary(FILE* f) {
    const Acc& x = g_ticked;
    const double ms = 1000.0 / (double)g_qpf.QuadPart, n = x.frames ? (double)x.frames : 1.0;
    fprintf(f, "gap_probe\t1\ngap_frames\t%llu\ngap_ticked_frames\t%llu\n", (unsigned long long)g_all.frames, (unsigned long long)x.frames);
    fprintf(f, "gap_frame_ms_per_tick\t%.3f\ngap_iteration_ms_per_tick\t%.3f\ngap_idlewait_ms_per_tick\t%.3f\n"
               "gap_outside_ms_per_tick\t%.3f\ngap_other_ms_per_tick\t%.3f\n",
            x.ticks[G_FRAME] * ms / n, x.iterTicks * ms / n, x.idleTicks * ms / n,
            (x.ticks[G_FRAME] - x.iterTicks - x.idleTicks) * ms / n, x.otherTicks * ms / n);
    for (int i = 1; i < G_N; i++)
        fprintf(f, "gap_%s_ms_per_tick\t%.3f\ngap_%s_calls_per_tick\t%.2f\n", kNames[i], x.ticks[i] * ms / n, kNames[i], x.calls[i] / n);
    fprintf(f, "gap_lua_encode_elsewhere_all_ms\t%.1f\n", g_all.ticks[G_ENCODE_OTHER] * ms);
}

}  // namespace gapp
