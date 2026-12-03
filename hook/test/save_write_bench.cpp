// writebench.cpp - cost of writing a save file the engine's way (CRT _write, _O_BINARY, 8 KB chunks as protobuf's
// CopyingOutputStreamAdaptor does) vs bigger chunks, + _close, + a memcpy of the whole file (the cost of handing the
// bytes to a writer thread). Usage: writebench <source server_state.bin> <target dir>
#include <stdio.h>
#include <stdint.h>
#include <io.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <share.h>
#include <string.h>
#include <vector>
#include <string>
#include <windows.h>
static double now_ms() { LARGE_INTEGER t, f; QueryPerformanceCounter(&t); QueryPerformanceFrequency(&f); return t.QuadPart * 1000.0 / f.QuadPart; }
int main(int argc, char** argv) {
    if (argc < 3) return 1;
    FILE* f = fopen(argv[1], "rb"); if (!f) return 1;
    _fseeki64(f, 0, SEEK_END); int64_t sz = _ftelli64(f); _fseeki64(f, 0, SEEK_SET);
    std::vector<char> buf((size_t)sz); fread(buf.data(), 1, (size_t)sz, f); fclose(f);
    printf("source %.1f MB\n", sz / 1048576.0);
    { std::vector<char> cp((size_t)sz); double t0 = now_ms(); memcpy(cp.data(), buf.data(), (size_t)sz); double t1 = now_ms();
      volatile char c = cp[(size_t)sz / 2]; (void)c; printf("memcpy whole file: %.1f ms (first touch of fresh pages included)\n", t1 - t0); }
    const int chunks[] = { 8192, 8192, 1 << 20, 1 << 20 };
    for (int k = 0; k < 4; k++) {
        std::string path = std::string(argv[2]) + "\\wb_" + std::to_string(k) + ".bin";
        int fd = -1;
        double t0 = now_ms();
        _sopen_s(&fd, path.c_str(), _O_WRONLY | _O_CREAT | _O_TRUNC | _O_BINARY, _SH_DENYNO, _S_IREAD | _S_IWRITE);
        double t1 = now_ms();
        if (fd < 0) { printf("open failed\n"); return 1; }
        int64_t off = 0; int calls = 0; double worst = 0;
        while (off < sz) {
            int n = (int)((sz - off) < chunks[k] ? (sz - off) : chunks[k]);
            double a = now_ms(); int w = _write(fd, buf.data() + off, n); double b = now_ms();
            if (b - a > worst) worst = b - a;
            if (w <= 0) { printf("write failed\n"); break; }
            off += w; calls++;
        }
        double t2 = now_ms();
        _close(fd);
        double t3 = now_ms();
        printf("chunk %7d: open %.1f ms, %d writes %.1f ms (worst %.2f ms), close %.1f ms, total %.1f ms\n", chunks[k], t1 - t0, calls, t2 - t1, worst, t3 - t2, t3 - t0);
        Sleep(2000);
        DeleteFileA(path.c_str());
    }
    return 0;
}
