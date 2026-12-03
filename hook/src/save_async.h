// save_async.h - save_async (docs\save_time.md section 10): the save's per-object writer with ByteSize, serialization
// and the file writes on a worker thread. Included by stonehearth_expanded.cpp after save_prof.h.
//
// dm::Store::WriteObjects 0x410F30(store, CodedOutputStream* cos, std::vector<uint32>* ids), called by Store::Save
// 0x40FD40 via 0x410BE0: sorts the ids (engine sort 0x3ED680), writes their count (fixed32), then per id with ONE
// reused Protocol::Object: Clear, dm::Object::SaveObject(obj, 1 = store, msg), ByteSizeLong, fixed32 size,
// SerializeWithCachedSizes(cos). Store::Save then destroys the stream (flush) and closes the file.
//
// save_async=1: the server thread does the same sort and count, then per id Clear + SaveObject into a message of its
// own and hands the FINISHED message over (batches of kBatch, at most kQueue batches queued). The worker does
// ByteSizeLong, fixed32 size and SerializeWithCachedSizes into the same stream, in submission order, then clears the
// message for reuse (or destroys it when it was big: a cleared message keeps its sub-objects). The server thread never
// touches a handed-over message again (it gets it back only through the free list, after the worker is done with it)
// and does not touch the stream until the worker has drained the queue and exited; an exception out of SaveObject
// drains the worker first (RAII), so the caller's unwinding never meets a stream in use. Same bytes in the same order.
// Memory: no file-sized buffer; at most (kQueue + 2) * kBatch messages exist at once (queued, at the worker, being
// filled). Peak queued serialized bytes and the peak private-bytes increase are logged per save.
//
// save_async=2 (verify): the server thread writes the real file exactly the original way (ByteSize + size + serialize
// right after SaveObject) and then hands the same message over; the worker writes it through the same engine stream
// classes (FileOutputStream + CodedOutputStream, engine CRT fd) into <file>.async_verify. After the save a background
// thread compares that file byte for byte with the object part of the real file, logs the result and deletes it.
//
// save_async=3: odd saves verify, even saves async (one launch for the byte compare and the timing).
//
// Falls back to the original writer when the dm.store log level wants its per-object log line (> 7).
namespace sva {

static const Site kSiteObjWriter = { 0x410F30, {0x48,0x89,0x54,0x24,0x10,0x55,0x56,0x57,0x41,0x54,0x41,0x55,0x41,0x56,0x41,0x57}, 5, "dm::Store::WriteObjects" };
// engine functions / data (RVAs), as 0x410F30 / 0x40FD40 use them
static const uint32_t kRvaSortIds    = 0x3ED680;   // std::sort core (first, last, ideal = count, pred*)
static const uint32_t kRvaLookup     = 0x3EED00;   // store+0x10C0 id -> object map: find(map, &key) -> node {key, Object* at +8}
static const uint32_t kRvaObjCtor    = 0x6E6FA0;   // Protocol::Object::Object() (no arena), 0x30 bytes
static const uint32_t kRvaObjDtor    = 0x6E8A50;   // Protocol::Object::~Object() (not deleting)
static const uint32_t kRvaObjClear   = 0x6EBF20;   // Protocol::Object::Clear()
static const uint32_t kRvaSaveObject = 0x432D90;   // dm::Object::SaveObject(obj, mode, msg) (save_prof hooks it: call the entry)
static const uint32_t kRvaWriteLE32  = 0x13B8BF0;  // CodedOutputStream::WriteLittleEndian32(cos, v)
static const uint32_t kRvaSerialize  = 0x13B5560;  // MessageLite::SerializeWithCachedSizes(msg, cos)
static const uint32_t kRvaLogLevel   = 0x2626BC4;  // dm.store log level (int); > 7 -> per-object log line in 0x410F30
static const uint32_t kRvaSopen      = 0x1351CC4;  // engine CRT common_sopen_dispatch<char>(path, oflag, shflag, pmode, &fd, secure)
static const uint32_t kRvaGetOsf     = 0x188484;   // engine CRT _get_osfhandle(fd)
static const uint32_t kRvaClose      = 0x18E724;   // engine CRT _close(fd)
static const uint32_t kRvaFosCtor    = 0x13C76D0;  // FileOutputStream::FileOutputStream(this, fd) (0x50 bytes)
static const uint32_t kRvaFosDtor    = 0x13C7AD0;  // FileOutputStream::~FileOutputStream (flushes)
static const uint32_t kRvaCosCtor    = 0x13B6E00;  // CodedOutputStream::CodedOutputStream(this, ZeroCopyOutputStream*)
static const uint32_t kRvaCosDtor    = 0x13B6FA0;  // CodedOutputStream::~CodedOutputStream (backs up the unused buffer)

typedef void (*sort_t)(uint32_t*, uint32_t*, int64_t, void*);
typedef uint8_t* (*lookup_t)(void*, const void*);
typedef void* (*msgfn_t)(void*);
typedef uint64_t (*saveobj_t)(void*, uint64_t, void*, uint64_t);
typedef uint64_t (*bytesize_t)(void*);
typedef void (*wle32_t)(void*, uint32_t);
typedef void (*serialize_t)(void*, void*);
typedef int (*sopen_t)(const char*, int, int, int, int*, int);
typedef intptr_t (*getosf_t)(int);
typedef int (*close_t)(int);
typedef void* (*fosctor_t)(void*, int);
typedef void* (*cosctor_t)(void*, void*);
typedef uint64_t (*writer_t)(uint64_t, uint64_t, uint64_t, uint64_t);

static uint8_t* g_eng;
static writer_t g_orig;
static int g_mode;                                         // 1 = async, 2 = verify, 3 = odd saves verify / even async
static sort_t f_sort; static lookup_t f_lookup; static msgfn_t f_ctor, f_dtor, f_clear; static saveobj_t f_saveobj;
static wle32_t f_wle32; static serialize_t f_ser; static sopen_t f_sopen; static getosf_t f_getosf; static close_t f_close;
static fosctor_t f_fosCtor; static msgfn_t f_fosDtor; static cosctor_t f_cosCtor; static msgfn_t f_cosDtor;

static const int kBatch = 32, kQueue = 8;                  // 256 queued messages at most
// A cleared message keeps its sub-objects (protobuf Clear empties, does not free), so a pooled message holds the tree
// of the biggest message it ever carried. Messages above kKeepMax serialized bytes are destroyed after writing, so
// each of the <= 320 pooled messages holds at most a ~4 KB message's tree (the original's one reused message holds
// the biggest object's tree, up to 6.5 MB serialized, for the whole save).
// With the worker running, the server thread's allocations inside SaveObject take ~4x as long (+0.2 s per save at 200).
// Two other pool designs did not change that and were slower or bigger, so this one (v1) stays: keeping big messages
// up to a budget (601a856: +36-74 MB) and all Clear / destroy work on the server thread (9e6e0a5: +0.2 per 1000
// objects of server-thread time). Likely cause: the cross-core cache traffic of handing messages over
// (docs\save_time.md 11a / 11b).
static const uint64_t kKeepMax = 4096;
static const int kMsgSize = 0x30;

struct Batch { void* m[kBatch]; int n; bool end; uint32_t first; };
// shared state of one save (server thread <-> worker), under g_lock
static SRWLOCK g_lock = SRWLOCK_INIT;
static CONDITION_VARIABLE g_cvWork = CONDITION_VARIABLE_INIT, g_cvSpace = CONDITION_VARIABLE_INIT;
static Batch g_q[kQueue]; static int g_qHead, g_qN;
static void* g_free[(kQueue + 3) * kBatch]; static int g_freeN;   // messages the worker is done with
static uint32_t g_submitted;                               // messages submitted so far (server thread, under the lock)
static void* g_wcos;                                       // the stream the worker writes (real one, or the verify copy)
static volatile LONG g_seq;
// worker statistics
static uint64_t g_wBytes, g_wBusyTicks, g_wBig, g_wMsgs; static uint32_t g_wPeakQueuedMsgs; static uint64_t g_wPeakQueuedBytes;
static uint64_t g_priv0, g_privPeak;

static int64_t qpc() { LARGE_INTEGER t; QueryPerformanceCounter(&t); return t.QuadPart; }
static uint64_t private_bytes() { PROCESS_MEMORY_COUNTERS_EX pm = {}; pm.cb = sizeof pm; GetProcessMemoryInfo(GetCurrentProcess(), (PROCESS_MEMORY_COUNTERS*)&pm, sizeof pm); return pm.PrivateUsage; }

static void* new_msg() { void* m = ::operator new(kMsgSize); f_ctor(m); return m; }
static void delete_msg(void* m) { f_dtor(m); ::operator delete(m); }
static uint64_t byte_size(void* m) { return ((bytesize_t)(*(void***)m)[11])(m); }   // vtable + 0x58: ByteSizeLong

// Peak serialized bytes queued: when the worker takes the batch that starts at message i0, the messages [i0, T) are
// queued or at the worker (T = submitted then). Their sizes are known once the worker has written message T - 1:
// window = P[T] - P[i0] (P = prefix sum of the sizes). Windows close in order; at most kQueue + 1 are open.
struct Win { uint32_t T; uint64_t P0; };
static Win g_win[64]; static int g_winHead, g_winN; static uint64_t g_P; static uint32_t g_done;

static DWORD WINAPI worker(LPVOID) {
    int sinceMem = 0;
    for (;;) {
        AcquireSRWLockExclusive(&g_lock);
        while (g_qN == 0) SleepConditionVariableSRW(&g_cvWork, &g_lock, INFINITE, 0);
        Batch b = g_q[g_qHead]; g_qHead = (g_qHead + 1) % kQueue; g_qN--;
        const uint32_t T = g_submitted;
        ReleaseSRWLockExclusive(&g_lock);
        WakeConditionVariable(&g_cvSpace);
        if (b.end) break;
        const int64_t t0 = qpc();
        if (T - b.first > g_wPeakQueuedMsgs) g_wPeakQueuedMsgs = T - b.first;
        if (g_winN < 64) { g_win[(g_winHead + g_winN) % 64] = { T, g_P }; g_winN++; }
        void* keep[kBatch]; int nk = 0;
        for (int i = 0; i < b.n; i++) {
            void* m = b.m[i];
            const uint64_t size = byte_size(m);
            f_wle32(g_wcos, (uint32_t)size);
            f_ser(m, g_wcos);
            g_wBytes += 4 + size; g_P += size; g_done++; g_wMsgs++;
            while (g_winN && g_done >= g_win[g_winHead].T) {
                const uint64_t w = g_P - g_win[g_winHead].P0; if (w > g_wPeakQueuedBytes) g_wPeakQueuedBytes = w;
                g_winHead = (g_winHead + 1) % 64; g_winN--;
            }
            if (size > kKeepMax) { delete_msg(m); g_wBig++; }
            else { f_clear(m); keep[nk++] = m; }
        }
        if (++sinceMem >= 16) { sinceMem = 0; const uint64_t p = private_bytes(); if (p > g_privPeak) g_privPeak = p; }
        g_wBusyTicks += qpc() - t0;
        AcquireSRWLockExclusive(&g_lock);
        for (int i = 0; i < nk; i++) g_free[g_freeN++] = keep[i];
        ReleaseSRWLockExclusive(&g_lock);
    }
    const uint64_t p = private_bytes(); if (p > g_privPeak) g_privPeak = p;
    return 0;
}

// server thread side. Messages alive at once: queued (kQueue * kBatch) + at the worker (kBatch) + being filled (kBatch)
// + the one in SaveObject, all others are on a free list (the worker's g_free or the server thread's local) -> both
// lists hold (kQueue + 3) * kBatch.
struct Producer {
    HANDLE thread = nullptr;
    Batch cur = {};
    void* local[(kQueue + 3) * kBatch]; int localN = 0;   // free messages held by the server thread
    void* pending = nullptr;                               // taken from the pool, not yet handed over (SaveObject may throw)
    int64_t waitTicks = 0;
    size_t made = 0;
    void* get() {
        if (localN == 0) {                                 // refill from the worker's free list
            AcquireSRWLockExclusive(&g_lock);
            while (g_freeN && localN < (int)(sizeof local / sizeof local[0])) local[localN++] = g_free[--g_freeN];
            ReleaseSRWLockExclusive(&g_lock);
        }
        pending = localN ? local[--localN] : (made++, new_msg());
        return pending;
    }
    void submit(bool end) {
        const int64_t t0 = qpc();
        AcquireSRWLockExclusive(&g_lock);
        while (g_qN == kQueue) SleepConditionVariableSRW(&g_cvSpace, &g_lock, INFINITE, 0);
        cur.end = end;
        g_q[(g_qHead + g_qN) % kQueue] = cur; g_qN++;
        g_submitted += (uint32_t)cur.n;
        const uint32_t next = g_submitted;
        ReleaseSRWLockExclusive(&g_lock);
        WakeConditionVariable(&g_cvWork);
        waitTicks += qpc() - t0;
        cur.n = 0; cur.first = next;
    }
    void add(void* m) { pending = nullptr; cur.m[cur.n++] = m; if (cur.n == kBatch) submit(false); }
    // drain: hand over the rest, end marker, wait for the worker; then no message or stream is in use any more
    void finish() {
        if (!thread) return;
        if (cur.n) submit(false);
        submit(true);
        WaitForSingleObject(thread, INFINITE); CloseHandle(thread); thread = nullptr;
    }
    ~Producer() {                                          // also on an exception out of SaveObject
        finish();                                          // the finished messages still go out, as the original wrote them
        // nothing is in flight now: every message left is on one of the free lists or pending
        for (int i = 0; i < g_freeN; i++) delete_msg(g_free[i]);
        g_freeN = 0;
        for (int i = 0; i < localN; i++) delete_msg(local[i]);
        localN = 0;
        if (pending) delete_msg(pending);
        pending = nullptr;
    }
};

// verify: the worker's copy of the object part, through the engine's own stream classes
struct VerifyFile { int fd = -1; uint64_t fos[0x80 / 8]; uint64_t cos[0x40 / 8]; char path[MAX_PATH * 2] = ""; wchar_t realPath[MAX_PATH * 2] = L""; bool open = false; };
static VerifyFile g_vf;
static bool verify_open(void* realCos) {
    const int realFd = *(int*)(*(uint8_t**)realCos + 0x10);          // cos->output_ = FileOutputStream; +0x10 = CopyingFileOutputStream::file_
    HANDLE h = (HANDLE)f_getosf(realFd);
    if (h == INVALID_HANDLE_VALUE || !h) return false;
    DWORD n = GetFinalPathNameByHandleW(h, g_vf.realPath, MAX_PATH * 2, FILE_NAME_NORMALIZED);
    if (!n || n >= MAX_PATH * 2) return false;
    const wchar_t* p = g_vf.realPath; if (!wcsncmp(p, L"\\\\?\\", 4)) p += 4;
    memmove(g_vf.realPath, p, (wcslen(p) + 1) * sizeof(wchar_t));
    char a[MAX_PATH * 2]; if (!WideCharToMultiByte(CP_ACP, 0, g_vf.realPath, -1, a, sizeof a, nullptr, nullptr)) return false;
    sprintf_s(g_vf.path, "%s.async_verify", a);
    int fd = -1;
    if (f_sopen(g_vf.path, 0x8301, 0x40, 0x180, &fd, 0) != 0 || fd < 0) return false;   // the flags Store::Save uses
    g_vf.fd = fd;
    f_fosCtor(g_vf.fos, fd);
    f_cosCtor(g_vf.cos, g_vf.fos);
    g_vf.open = true;
    return true;
}
static void verify_close() {
    if (!g_vf.open) return;
    f_cosDtor(g_vf.cos); f_fosDtor(g_vf.fos); f_close(g_vf.fd);
    g_vf.open = false;
}
struct VerifyJob { wchar_t real[MAX_PATH * 2]; wchar_t copy[MAX_PATH * 2]; LONG seq; };
static DWORD WINAPI verify_compare(LPVOID p) {
    VerifyJob* j = (VerifyJob*)p;
    HANDLE a = INVALID_HANDLE_VALUE;
    for (int i = 0; i < 600 && a == INVALID_HANDLE_VALUE; i++) {   // wait until Store::Save has closed the real file
        a = CreateFileW(j->real, GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
        if (a == INVALID_HANDLE_VALUE) Sleep(100);
    }
    HANDLE b = CreateFileW(j->copy, GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
    if (a == INVALID_HANDLE_VALUE || b == INVALID_HANDLE_VALUE) {
        logf("save_async verify #%ld: could not open the files (real %s, copy %s)", j->seq, a == INVALID_HANDLE_VALUE ? "no" : "ok", b == INVALID_HANDLE_VALUE ? "no" : "ok");
    } else {
        LARGE_INTEGER la, lb; GetFileSizeEx(a, &la); GetFileSizeEx(b, &lb);
        bool same = lb.QuadPart <= la.QuadPart; int64_t diffAt = -1;
        if (same) {
            LARGE_INTEGER off; off.QuadPart = la.QuadPart - lb.QuadPart; SetFilePointerEx(a, off, nullptr, FILE_BEGIN);
            const DWORD kChunk = 1 << 20;
            uint8_t* ba = (uint8_t*)VirtualAlloc(nullptr, kChunk * 2, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE); uint8_t* bb = ba + kChunk;
            int64_t pos = 0;
            while (same && pos < lb.QuadPart) {
                DWORD ra = 0, rb = 0; ReadFile(a, ba, kChunk, &ra, nullptr); ReadFile(b, bb, kChunk, &rb, nullptr);
                if (ra != rb || ra == 0) { same = false; diffAt = pos; break; }
                if (memcmp(ba, bb, ra)) { for (DWORD k = 0; k < ra; k++) if (ba[k] != bb[k]) { diffAt = pos + k; break; } same = false; break; }
                pos += ra;
            }
            VirtualFree(ba, 0, MEM_RELEASE);
        }
        logf("save_async verify #%ld: worker copy of the object part (%lld bytes) vs the real file's last %lld of %lld bytes: %s",
             j->seq, (long long)lb.QuadPart, (long long)lb.QuadPart, (long long)la.QuadPart,
             same ? "IDENTICAL" : "DIFFERENT");
        if (!same) logf("save_async verify #%ld: first difference at object-part offset %lld", j->seq, (long long)diffAt);
    }
    if (a != INVALID_HANDLE_VALUE) CloseHandle(a);
    if (b != INVALID_HANDLE_VALUE) CloseHandle(b);
    DeleteFileW(j->copy);
    delete j;
    return 0;
}

static uint64_t hk_writer(uint64_t store, uint64_t cos, uint64_t idsVec, uint64_t a4) {
    if (*(int*)(g_eng + kRvaLogLevel) > 7) return g_orig(store, cos, idsVec, a4);   // the original logs every object
    const LONG seq = InterlockedIncrement(&g_seq);
    const int64_t tStart = qpc();
    uint32_t** v = (uint32_t**)idsVec;                     // std::vector<uint32>: first, last, end
    uint64_t pred = 0;
    f_sort(v[0], v[1], v[1] - v[0], &pred);                // the engine's sort, as 0x410F30 calls it
    const uint32_t count = (uint32_t)(v[1] - v[0]);
    f_wle32((void*)cos, count);
    const bool verify = g_mode == 2 || (g_mode == 3 && (seq & 1));
    // reset the shared state (the previous save's worker has exited)
    g_qHead = g_qN = 0; g_freeN = 0; g_submitted = 0;
    g_wBytes = g_wBusyTicks = g_wBig = g_wMsgs = 0; g_wPeakQueuedMsgs = 0; g_wPeakQueuedBytes = 0;
    g_winHead = g_winN = 0; g_P = 0; g_done = 0;
    g_priv0 = g_privPeak = private_bytes();
    bool verifyOpen = false;
    if (verify) {
        verifyOpen = verify_open((void*)cos);
        if (!verifyOpen) { logf("save_async verify #%ld: could not open the copy file - this save runs the original writer", seq); return g_orig(store, cos, idsVec, a4); }
        g_wcos = g_vf.cos;
        f_wle32(g_wcos, count);                           // the copy holds the same object part: count + objects
    } else g_wcos = (void*)cos;
    int64_t drainTicks = 0, mainTicks = 0; size_t made = 0;
    struct VerifyCloser { ~VerifyCloser() { verify_close(); } } verifyCloser;   // after ~Producer: the worker is gone
    {
        Producer pr;
        pr.thread = CreateThread(nullptr, 0, worker, nullptr, 0, nullptr);
        if (!pr.thread) {                                  // nothing handed over yet: the stream is still ours
            logf("save_async #%ld: CreateThread failed (%lu) - writing on the server thread", seq, GetLastError());
            pr.cur.n = 0;
            if (verify) { verify_close(); DeleteFileA(g_vf.path); }
            // the count is already written: write the objects the original way
            void* m = new_msg();
            for (uint32_t* id = v[0]; id != v[1]; id++) {
                uint64_t key = *id; uint8_t* node = f_lookup((uint8_t*)store + 0x10C0, &key);
                f_clear(m); f_saveobj(*(void**)(node + 8), 1, m, 0);
                const uint64_t size = byte_size(m); f_wle32((void*)cos, (uint32_t)size); f_ser(m, (void*)cos);
            }
            delete_msg(m);
            return 0;
        }
        pr.cur.first = 0;
        void* map = (uint8_t*)store + 0x10C0;
        for (uint32_t* id = v[0]; id != v[1]; id++) {
            uint64_t key = *id;                            // low 32 bits: the id (as 0x410F30 passes it)
            uint8_t* node = f_lookup(map, &key);
            void* m = pr.get();
            f_clear(m);
            f_saveobj(*(void**)(node + 8), 1, m, 0);
            if (verify) { const uint64_t size = byte_size(m); f_wle32((void*)cos, (uint32_t)size); f_ser(m, (void*)cos); }
            pr.add(m);                                     // from here on the message belongs to the worker
        }
        mainTicks = qpc() - tStart;
        const int64_t t0 = qpc();
        pr.finish();
        drainTicks = qpc() - t0;
        made = pr.made;
        const int64_t waitTicks = pr.waitTicks;
        // ~Producer destroys the pooled messages
        logf("save_async #%ld%s: %u objects, server thread %.1f ms (of it waiting for queue space %.1f ms), then waited %.1f ms "
             "for the worker; worker busy %.1f ms, %.1f MB written; queue peak %u messages / %.2f MB serialized; %zu messages made, "
             "%llu big ones destroyed; private bytes +%.1f MB at peak",
             seq, verify ? " (verify)" : "", count, ticks_to_ms(mainTicks), ticks_to_ms(waitTicks), ticks_to_ms(drainTicks),
             ticks_to_ms((int64_t)g_wBusyTicks), g_wBytes / 1048576.0, g_wPeakQueuedMsgs, g_wPeakQueuedBytes / 1048576.0, made,
             (unsigned long long)g_wBig, (g_privPeak > g_priv0 ? g_privPeak - g_priv0 : 0) / 1048576.0);
    }
    if (verify) {
        verify_close();                                    // flush + close the copy before comparing (the closer is then a no-op)
        VerifyJob* j = new VerifyJob; j->seq = seq;
        wcscpy_s(j->real, g_vf.realPath);
        MultiByteToWideChar(CP_ACP, 0, g_vf.path, -1, j->copy, MAX_PATH * 2);
        HANDLE t = CreateThread(nullptr, 0, verify_compare, j, 0, nullptr);
        if (t) CloseHandle(t); else { logf("save_async verify #%ld: could not start the compare", seq); delete j; }
    }
    return 0;
}

static void install(uint8_t* eng, int mode) {
    g_eng = eng; g_mode = mode;
    f_sort = (sort_t)(eng + kRvaSortIds); f_lookup = (lookup_t)(eng + kRvaLookup);
    f_ctor = (msgfn_t)(eng + kRvaObjCtor); f_dtor = (msgfn_t)(eng + kRvaObjDtor); f_clear = (msgfn_t)(eng + kRvaObjClear);
    f_saveobj = (saveobj_t)(eng + kRvaSaveObject); f_wle32 = (wle32_t)(eng + kRvaWriteLE32); f_ser = (serialize_t)(eng + kRvaSerialize);
    f_sopen = (sopen_t)(eng + kRvaSopen); f_getosf = (getosf_t)(eng + kRvaGetOsf); f_close = (close_t)(eng + kRvaClose);
    f_fosCtor = (fosctor_t)(eng + kRvaFosCtor); f_fosDtor = (msgfn_t)(eng + kRvaFosDtor);
    f_cosCtor = (cosctor_t)(eng + kRvaCosCtor); f_cosDtor = (msgfn_t)(eng + kRvaCosDtor);
    install_hook(eng + kSiteObjWriter.rva, kSiteObjWriter.expect, kSiteObjWriter.stolen, (void*)hk_writer, kSiteObjWriter.name, (void**)&g_orig);
    logf("save_async (the save's ByteSize + serialization + file writes on a worker thread, same bytes): %s",
         g_orig ? (mode == 2 ? "VERIFY (real file written the original way, worker copy compared after each save)" :
         mode == 3 ? "ON, odd saves VERIFY" : "ON") : "OFF (hook failed)");
}

}  // namespace sva
