// Offline test for the hook's process-heap kind line (stonehearth_expanded.cpp heap_kind(); tools\bench_run.ps1 Get-HeapSeen):
// a heap's header has its signature at +0x10 - 0xDDEEDDEE for a segment heap (_SEGMENT_HEAP.Signature), 0xFFEEFFEE for
// an NT heap (_HEAP_SEGMENT.SegmentSignature). Built twice by build_heap_kind_test.cmd: heap_kind_test.exe (no heap
// manifest: NT heap) and heap_kind_test_seg.exe (the segment-heap manifest tools\segheap.ps1 gives the game's exe).
//   heap_kind_test.exe <expected: segment|NT>   exit code 0 = the process heap and a HeapCreate heap are that kind
#include <windows.h>
#include <cstdio>
#include <cstdint>
#include <cstring>

static const char* kind_of(HANDLE h, uint32_t* sigOut) {
    uint32_t sig = 0;
    __try { sig = *(const volatile uint32_t*)((const uint8_t*)h + 0x10); } __except (EXCEPTION_EXECUTE_HANDLER) { sig = 0; }
    if (sigOut) *sigOut = sig;
    return sig == 0xDDEEDDEE ? "segment" : sig == 0xFFEEFFEE ? "NT" : "unknown";
}

int main(int argc, char** argv) {
    const char* want = argc >= 2 ? argv[1] : "";
    uint32_t s1 = 0, s2 = 0;
    HANDLE ph = GetProcessHeap();
    HANDLE ch = HeapCreate(0, 0, 0);
    const char* k1 = kind_of(ph, &s1);
    const char* k2 = ch ? kind_of(ch, &s2) : "none";
    printf("process heap %p: %s (0x%08X); HeapCreate heap %p: %s (0x%08X); base 16 MB-aligned: %s\n", ph, k1, s1, ch, k2, s2,
           ((uintptr_t)ph & 0xFFFFFF) == 0 ? "yes" : "no");
    bool ok = strcmp(k1, want) == 0 && strcmp(k2, want) == 0;
    printf("%s: want %s\n", ok ? "PASSED" : "FAILED", want);
    return ok ? 0 : 1;
}
