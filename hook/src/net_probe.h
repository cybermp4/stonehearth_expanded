// net_probe.h - net_probe=1 (dev only, observe only; switches remote_probe on too): what the host sends to its
// clients and what it costs, to size the exact cuts 3 / 5 and the zlib question of docs\net_stream.md (section 5).
// Nothing here changes what the engine sends.
//  1. Identical resends (in remote_probe.tsv, columns same_bytes / hashed):
//     - every DataStore encode is serialized again with the engine's own MessageLite::SerializeToString 0x13B5580;
//     - the target is a std::string the probe owns, with its buffer from the engine's allocator, kept for the run (one
//       buffer the size of the largest encode);
//     - its FNV-1a hash is compared with that DataObject's previous one.
//  2. Bytes per Update type (net_probe.tsv, section type):
//     - SendQueue::Push 0x6A0D20 (queue, Update*), server thread: ByteSizeLong (vtable +0x58) and Update.type (+0x3C);
//     - plus 4 bytes of length per frame, as in the SendQueue buffer.
//  3. Client receive (section client), client thread:
//     - calls and time of 0x22BEC0 (the client's message-handler call), 0x22B8C0 (per-message dispatch) and 0xE23850
//       (DataObject apply = the Lua table rebuilt);
//     - inclusive times (the later ones run inside the earlier ones).
//  4. zlib (section zlib):
//     - the frames of each server update (BeginUpdate to the next BeginUpdate, as the SendQueue flushes them) are
//       serialized (SerializeToString as above) and handed to a worker thread;
//     - the worker runs three deflate streams of the engine's own zlib 1.2.8 (deflateInit2_ 0x1129D80, deflate
//       0x1128D50): level 9 (the engine's, memLevel 9, windowBits 15), 6 and 1, each with Z_SYNC_FLUSH per update as the
//       engine does for a remote client;
//     - reported: bytes in / out and the worker's time per level. Single player compresses nothing; this is what one
//       remote client would cost.
//  5. Capture: the batches of 60 s, from net_probe_capture_s (default 300) seconds after the first update, to
//     net_frames.bin (per batch: u32 0xFFFFFFFE, u32 length, then the batch = frames of u32 length + Update bytes), for
//     offline tests.
// The queue to the worker holds at most 64 MB; batches past that are counted as dropped (zlib numbers then cover the
// rest). Only the first SendQueue the server pushes to is batched (single player has one; with remote clients the
// local one comes first).
#pragma once
#include "net_probe_core.h"

namespace netp {
static volatile bool g_on;
// MessageLite::SerializeToString (clears the string, then appends); zlib deflateInit2_ (called by the SendQueue ctor
// 0x69D1A0 as (strm, 9, 8, 15, 9, 0, "1.2.8", 0x58)); deflate (called by the compress step 0x69E210 with Z_SYNC_FLUSH)
static const uint32_t kRvaPbToString = 0x13B5580, kRvaDeflateInit2 = 0x1129D80, kRvaDeflate = 0x1128D50;
typedef void (*pb_tostring_t)(void* msg, void* str);
typedef int (*z_init2_t)(void* strm, int level, int method, int windowBits, int memLevel, int strategy, const char* version, int size);
typedef int (*z_deflate_t)(void* strm, int flush);
struct ZStream {                       // zlib 1.2.8 z_stream, Windows x64 (uLong = 32 bit): 0x58 bytes
    const uint8_t* next_in; uint32_t avail_in; uint32_t total_in;
    uint8_t* next_out; uint32_t avail_out; uint32_t total_out;
    const char* msg; void* state; void* zalloc; void* zfree; void* opaque;
    int32_t data_type; uint32_t adler; uint32_t reserved; uint32_t pad;
};
static_assert(sizeof(ZStream) == 0x58, "z_stream size");

// a std::string (MSVC layout: 16-byte buffer / pointer, size +0x10, capacity +0x18) that engine code fills with the
// engine's allocator; the probe only reads it and never frees it
struct EngString { alignas(8) uint8_t raw[32]; EngString() { memset(raw, 0, sizeof(raw)); *(size_t*)(raw + 0x18) = 15; } };
static EngString g_strHash, g_strFrame;            // server thread only
static bool str_view(const EngString& s, const uint8_t** p, size_t* n) {
    const size_t sz = *(const size_t*)(s.raw + 0x10), cap = *(const size_t*)(s.raw + 0x18);
    if (cap < 15 || sz > cap || sz > (64u << 20)) return false;
    *p = cap > 15 ? *(const uint8_t* const*)s.raw : s.raw;
    *n = sz;
    return true;
}
static bool serialize_seh(void* msg, EngString& s, const uint8_t** p, size_t* n) {
    __try {
        ((pb_tostring_t)(g_engBase + kRvaPbToString))(msg, s.raw);
        return str_view(s, p, n);
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static volatile LONG64 g_serFail;

// 1. content hash of a DataStore encode (called by chp::rp_after_save for a dirty encode, cache = DataObject + 0x60)
static bool hash_cache(uint64_t cacheMsg, uint64_t* h) {
    const uint8_t* p; size_t n;
    if (!serialize_seh((void*)cacheMsg, g_strHash, &p, &n)) { InterlockedIncrement64(&g_serFail); return false; }
    *h = netpc::fnv1a(p, n) ^ (uint64_t)n;
    return true;
}

// 2. frames per type
static netpc::TypeAgg g_types[16];
static uint64_t g_frames, g_frameBytes;
static void* g_firstQueue;
static double g_firstUpdateMs = -1;
static netpc::Batcher g_batch;

// 4. / 5. the worker
struct Batch { std::vector<uint8_t> bytes; double t_s; };
static SRWLOCK g_qLock = SRWLOCK_INIT;
static CONDITION_VARIABLE g_qCv = CONDITION_VARIABLE_INIT;
static std::vector<Batch>* g_queue;
static size_t g_queuedBytes;
static volatile LONG64 g_dropped, g_droppedBytes;
static netpc::Window g_capture;
struct ZAgg { uint64_t in = 0, out = 0, batches = 0; int64_t ticks = 0; int level = 0; bool ok = false; };
static ZAgg g_z[3];                                // levels 9, 6, 1 (worker thread writes; dump reads, torn reads harmless)
static volatile LONG64 g_captured, g_capturedBytes;
static volatile bool g_captureDone;

static void submit(std::vector<uint8_t>& bytes) {
    const double t = (ms_since_start() - g_firstUpdateMs) / 1000.0;
    AcquireSRWLockExclusive(&g_qLock);
    if (g_queuedBytes + bytes.size() > (64u << 20)) {
        ReleaseSRWLockExclusive(&g_qLock);
        InterlockedIncrement64(&g_dropped); InterlockedAdd64(&g_droppedBytes, (LONG64)bytes.size());
        bytes.clear();
        return;
    }
    g_queuedBytes += bytes.size();
    g_queue->push_back(Batch{ std::vector<uint8_t>(), t });
    g_queue->back().bytes.swap(bytes);
    ReleaseSRWLockExclusive(&g_qLock);
    WakeConditionVariable(&g_qCv);
}

static gen4_t g_pushOrig;
static void type_size_seh(uint64_t msg, int* type, uint64_t* size) {
    __try {
        *type = *(const int32_t*)(msg + 0x3C);
        *size = ((uint64_t(*)(void*))(*(void***)msg)[11])((void*)msg);   // ByteSizeLong, as Push does
    } __except (EXCEPTION_EXECUTE_HANDLER) { *type = -1; *size = 0; }
}
static uint64_t hk_push(uint64_t queue, uint64_t msg, uint64_t c, uint64_t d) {
    if (GetCurrentThreadId() == g_serverTid && msg) {
        int type = 0; uint64_t size = 0;
        type_size_seh(msg, &type, &size);
        const int slot = netpc::type_slot(type);
        g_types[slot].frames++; g_types[slot].bytes += size + 4;
        g_frames++; g_frameBytes += size + 4;
        if (!g_firstQueue) g_firstQueue = (void*)queue;
        if ((void*)queue == g_firstQueue) {
            if (g_firstUpdateMs < 0 && type == 1) g_firstUpdateMs = ms_since_start();
            const uint8_t* p; size_t n;
            if (g_firstUpdateMs >= 0 && serialize_seh((void*)msg, g_strFrame, &p, &n)) {
                std::vector<uint8_t> done;
                if (g_batch.add(type, p, (uint32_t)n, done)) submit(done);
            } else if (g_firstUpdateMs >= 0) InterlockedIncrement64(&g_serFail);
        }
    }
    return g_pushOrig(queue, msg, c, d);
}

static bool deflate_seh(ZStream& z, const uint8_t* in, size_t n, std::vector<uint8_t>& out, uint64_t* outBytes) {
    __try {
        z.next_in = in; z.avail_in = (uint32_t)n;
        uint64_t produced = 0;
        for (;;) {
            z.next_out = out.data(); z.avail_out = (uint32_t)out.size();
            const int r = ((z_deflate_t)(g_engBase + kRvaDeflate))(&z, 2 /* Z_SYNC_FLUSH */);
            if (r != 0 && r != -5 /* Z_BUF_ERROR: no progress possible, fine with all input taken */) return false;
            produced += out.size() - z.avail_out;
            if (z.avail_in == 0 && z.avail_out != 0) break;
        }
        *outBytes = produced;
        return true;
    } __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
static int init_seh(ZStream& z, int level) {
    __try { return ((z_init2_t)(g_engBase + kRvaDeflateInit2))(&z, level, 8, 15, 9, 0, "1.2.8", (int)sizeof(ZStream)); }
    __except (EXCEPTION_EXECUTE_HANDLER) { return -99; }
}
static DWORD WINAPI worker(LPVOID) {
    static ZStream z[3];
    const int levels[3] = { 9, 6, 1 };
    for (int i = 0; i < 3; i++) {
        memset(&z[i], 0, sizeof(z[i]));
        g_z[i].level = levels[i];
        g_z[i].ok = init_seh(z[i], levels[i]) == 0;
    }
    logf("net probe: zlib streams (engine zlib 1.2.8): level 9 %s, 6 %s, 1 %s", g_z[0].ok ? "ok" : "FAILED", g_z[1].ok ? "ok" : "FAILED", g_z[2].ok ? "ok" : "FAILED");
    std::vector<uint8_t> out(1 << 20);
    FILE* cap = nullptr;
    for (;;) {
        Batch b;
        AcquireSRWLockExclusive(&g_qLock);
        while (g_queue->empty()) SleepConditionVariableSRW(&g_qCv, &g_qLock, INFINITE, 0);
        b.bytes.swap(g_queue->front().bytes); b.t_s = g_queue->front().t_s;
        g_queue->erase(g_queue->begin());
        g_queuedBytes -= b.bytes.size();
        ReleaseSRWLockExclusive(&g_qLock);
        for (int i = 0; i < 3; i++) {
            if (!g_z[i].ok) continue;
            LARGE_INTEGER t0, t1; QueryPerformanceCounter(&t0);
            uint64_t ob = 0;
            if (!deflate_seh(z[i], b.bytes.data(), b.bytes.size(), out, &ob)) { g_z[i].ok = false; logf("net probe: deflate level %d failed, stopped", levels[i]); continue; }
            QueryPerformanceCounter(&t1);
            g_z[i].in += b.bytes.size(); g_z[i].out += ob; g_z[i].batches++; g_z[i].ticks += t1.QuadPart - t0.QuadPart;
        }
        if (!g_captureDone && g_capture.in(b.t_s)) {
            if (!cap) cap = open_run_file(L"net_frames.bin", L"wb");
            if (cap) {
                const uint32_t hdr[2] = { 0xFFFFFFFEu, (uint32_t)b.bytes.size() };
                fwrite(hdr, sizeof(hdr), 1, cap);
                fwrite(b.bytes.data(), 1, b.bytes.size(), cap);
                fflush(cap);                               // a run that ends inside the window keeps what was written
                InterlockedIncrement64(&g_captured); InterlockedAdd64(&g_capturedBytes, (LONG64)b.bytes.size());
            }
        } else if (!g_captureDone && g_capture.over(b.t_s)) {
            g_captureDone = true;
            if (cap) { fclose(cap); cap = nullptr; logf("net probe: capture done (%lld updates, %.1f MB) -> net_frames.bin", (long long)g_captured, g_capturedBytes / 1048576.0); }
        }
    }
}

// 3. client receive (not the server thread)
struct CliAgg { volatile LONG64 calls = 0, ticks = 0, maxTicks = 0; };
static CliAgg g_cli[3];                           // read-queue handler, dispatch, DataObject apply
static gen4_t g_cliOrig[3];
static inline void cli_note(int i, int64_t dt) {
    InterlockedIncrement64(&g_cli[i].calls); InterlockedAdd64(&g_cli[i].ticks, dt);
    LONG64 m = g_cli[i].maxTicks; while (dt > m && InterlockedCompareExchange64(&g_cli[i].maxTicks, dt, m) != m) m = g_cli[i].maxTicks;
}
#define NETP_CLI_HOOK(I) \
    static uint64_t hk_cli##I(uint64_t a, uint64_t b, uint64_t c, uint64_t d) { \
        if (GetCurrentThreadId() == g_serverTid) return g_cliOrig[I](a, b, c, d); \
        LARGE_INTEGER t0, t1; QueryPerformanceCounter(&t0); \
        uint64_t r = g_cliOrig[I](a, b, c, d); \
        QueryPerformanceCounter(&t1); cli_note(I, t1.QuadPart - t0.QuadPart); return r; }
NETP_CLI_HOOK(0)
NETP_CLI_HOOK(1)
NETP_CLI_HOOK(2)
static const char* kCliName[3] = { "client message handler (0x22BEC0)", "per-message dispatch (0x22B8C0)", "DataObject apply (0xE23850)" };
static const Site kSitePush = { 0x6A0D20, {0x48,0x89,0x54,0x24,0x10,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}, 5, "SendQueue::Push" };
static const Site kSiteCli[3] = {
    { 0x22BEC0, {0x48,0x8B,0xC4,0x55,0x48,0x8D,0x68,0xE8,0x48,0x81,0xEC,0x10,0x01,0x00,0x00,0x48}, 8, "Client message handler" },
    { 0x22B8C0, {0x48,0x8B,0xC4,0x55,0x57,0x41,0x56,0x48,0x8D,0x68,0xA8,0x48,0x81,0xEC,0x40,0x01}, 5, "Client dispatch" },
    { 0xE23850, {0x48,0x8B,0xC4,0x55,0x57,0x41,0x55,0x41,0x56,0x41,0x57,0x48,0x8D,0x6C,0x24,0xA0}, 5, "DataObject apply" },
};

static void dump_net(FILE* f) {
    const double qms = 1000.0 / (double)g_qpf.QuadPart;
    const unsigned long long ticks = (unsigned long long)g_phase.gameTicks;
    fprintf(f, "# t_s %.1f game_ticks %llu net_probe: frames %llu, %.1f MB (uncompressed, with 4-byte lengths); serialize failures %lld; "
               "worker queue drops %lld (%.1f MB)\n", ms_since_start() / 1000.0, ticks, (unsigned long long)g_frames, g_frameBytes / 1048576.0,
            (long long)g_serFail, (long long)g_dropped, g_droppedBytes / 1048576.0);
    static const char* kTypeName[16] = { "other", "BeginUpdate", "SetServerTick", "type3", "UpdateObject", "RemoveObjects", "AllocObjects",
                                         "UpdateDebugShapes", "UpdateObjectsInfo", "EndUpdate", "type10", "type11", "type12", "type13", "type14", "type15" };
    fprintf(f, "\nsection\tframes\tbytes\ttype\n");
    for (int i = 0; i < 16; i++) if (g_types[i].frames) fprintf(f, "type\t%llu\t%llu\t%s\n", (unsigned long long)g_types[i].frames, (unsigned long long)g_types[i].bytes, kTypeName[i]);
    fprintf(f, "\nsection\tcalls\tms\tmax_ms\twhat\n");
    for (int i = 0; i < 3; i++) fprintf(f, "client\t%lld\t%.1f\t%.2f\t%s\n", (long long)g_cli[i].calls, g_cli[i].ticks * qms, g_cli[i].maxTicks * qms, kCliName[i]);
    fprintf(f, "\nsection\tlevel\tok\tbatches\tbytes_in\tbytes_out\tratio\tworker_ms\tus_per_kb_in\n");
    for (int i = 0; i < 3; i++) {
        const ZAgg& z = g_z[i];
        fprintf(f, "zlib\t%d\t%d\t%llu\t%llu\t%llu\t%.4f\t%.1f\t%.2f\n", z.level, z.ok ? 1 : 0, (unsigned long long)z.batches, (unsigned long long)z.in,
                (unsigned long long)z.out, z.in ? (double)z.out / (double)z.in : 0.0, z.ticks * qms, z.in ? z.ticks * qms * 1000.0 / (z.in / 1024.0) : 0.0);
    }
    fprintf(f, "\ncapture\t%lld updates\t%.1f MB\tfrom %.0f s for %.0f s\t%s\n", (long long)g_captured, g_capturedBytes / 1048576.0, g_capture.start_s,
            g_capture.length_s, g_captureDone ? "done" : "pending");
}
static void dump() {                                       // snapshot thread, every minute
    if (!g_on) return;
    static unsigned minute = 0; minute++;
    if (FILE* f = open_run_file(L"net_probe.tsv", L"w")) { dump_net(f); fclose(f); }
    wchar_t nm[64]; swprintf_s(nm, L"net_probe_m%03u.tsv", minute);
    if (FILE* f = open_run_file(nm, L"w")) { dump_net(f); fclose(f); }
}

// the state before the hooks go live (stonehearth_expanded.cpp installs kSitePush / kSiteCli with instTo, then sets g_on)
static void setup(double captureAtS) {
    g_queue = new std::vector<Batch>();
    g_capture.start_s = captureAtS;
    if (captureAtS <= 0) g_capture.length_s = 0;
    chp::g_rpHash = hash_cache;                            // 1: remote_probe's encodes get the content hash
    CloseHandle(CreateThread(nullptr, 0, worker, nullptr, 0, nullptr));
}
static void* const kCliHooks[3] = { (void*)hk_cli0, (void*)hk_cli1, (void*)hk_cli2 };
}   // namespace netp
