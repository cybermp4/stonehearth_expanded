// ShUiHost <-> game bridge protocol (phase 2). Shared by ShUiHost.exe and stonehearth_expanded.dll (ui_remote.h).
// No CEF types here.
//
// Transport: one duplex, overlapped named pipe created by the game (server); ShUiHost connects as client.
// Message = [u32 total length incl. this 8-byte header][u16 type][u16 0][payload]. Strings = u32 length + bytes.
// Frames do not go through the pipe: the game creates a shared-memory section (ShmHeader + BGRA pixels),
// ShUiHost writes paints into it under ShmHeader::lock, the game's UpdateDisplay hands it to the engine.
#pragma once
#include <windows.h>

#include <cstdint>
#include <cstring>
#include <mutex>
#include <string>

namespace uiproto {

// 2: kLoaded / kGaveUp (the game commits to the Modern engine only once Chromium is up and its first page loaded).
constexpr uint32_t kVersion = 2;

enum MsgType : uint16_t {
  // game -> host
  kNavigate = 1,    // str url
  kInput = 2,       // u32 msg, u64 wparam, i64 lparam (mouse: client coords), u32 keystate (KeyBits), u32 time
  kResize = 3,      // i32 w, i32 h, str shm_name (new section, already created by the game)
  kZoomToFit = 4,   // u8 enable
  kInvalidate = 5,  // -
  kResponse = 6,    // u64 id, i32 status, str mime, u32 n, n * (str key, str value), str body
  kShutdown = 7,    // -
  // host -> game
  kReady = 100,     // u32 version, u32 host pid (browser created)
  kRequest = 101,   // u64 id, str method, str url, str path (decoded), str query (raw), str body
  kCursor = 102,    // u32 idc (IDC_* id; 0 = custom), u64 custom key (hash), i32 hotspot x, y, i32 w, h,
                    // str BGRA pixels (premultiplied; empty when the game already has this key)
  kGpuTextures = 103,  // GPU mode: i32 w, h, u32 generation, str name0, str name1 (named NT handles of two
                       // keyed-mutex D3D11 textures, B8G8R8A8; key 0 = host may write, 1 = game may read)
  kLoaded = 104,    // (version 2) main frame finished a load: u8 ok, i32 http status (ok) or net error (not ok), str url.
                    // The first one is the about:blank the host starts with: Chromium's page process works.
  kGaveUp = 105,    // (version 2) u32 page-process crashes: the page process died again after the host's 3 reloads;
                    // the host shows nothing from now on
};

// GPU mode (ShUiHost --gpu, game ui_gpu_raster=1): frames do not go through the pixel area. The host copies each
// CEF shared texture into one of the two named textures and publishes it via ShmHeader::gpu_*; the alpha mask
// (half resolution, one byte per pixel, after the pixel area) answers the engine's HasContentAt.
// gpu_state: 0 = software frames (pixel area), 1 = GPU frames, 2 = the host's GPU path failed (game should
// restart the host in software mode).

// Shared frame. Pixels start at kPixelOffset: width*height*4 bytes, BGRA, premultiplied alpha, top-down,
// stride width*4 (exactly what the engine's paint fn / ui_buffer expects).
constexpr uint32_t kShmMagic = 0x49554853;  // "SHUI"
constexpr uint32_t kMaxDirty = 64;
constexpr size_t kPixelOffset = 4096;
struct ShmRect {
  int32_t x, y, w, h;
};
struct ShmHeader {
  uint32_t magic;
  uint32_t version;
  int32_t width, height;    // set by the game when it creates the section; never changes for a section
  volatile LONG lock;       // spinlock: 0 free, 1 held (host while writing a paint, game while consuming)
  uint32_t pad0;
  volatile LONG64 seq;      // host: +1 per paint
  uint32_t dirty_count;     // rects valid in dirty[]; kMaxDirty + 1 = "whole frame"
  uint32_t pad1;
  ShmRect dirty[kMaxDirty];
  // GPU mode (see above)
  volatile LONG gpu_state;
  volatile LONG gpu_index;      // texture (0/1) holding the newest frame
  volatile LONG64 gpu_seq;      // +1 per published GPU frame
  volatile LONG64 mask_seq;     // +1 per alpha-mask update
  int32_t mask_w, mask_h;       // mask size (width/2, height/2 rounded up)
  // Game process numbers for the Settings page's memory bars (/stonehearth_expanded/status, served by the host); the game
  // refreshes them every few seconds. MB; 0 = unknown.
  volatile LONG game_vram_mb, game_vram_shared_mb, game_ram_mb, vram_budget_mb;
};
static_assert(sizeof(ShmHeader) <= kPixelOffset, "header too big");
inline int MaskDim(int v) { return (v + 1) / 2; }
inline size_t ShmBytes(int w, int h) {
  return kPixelOffset + static_cast<size_t>(w) * h * 4 + static_cast<size_t>(MaskDim(w)) * MaskDim(h);
}
inline uint32_t* ShmPixels(ShmHeader* h) { return reinterpret_cast<uint32_t*>(reinterpret_cast<uint8_t*>(h) + kPixelOffset); }
inline uint8_t* ShmMask(ShmHeader* h) {
  return reinterpret_cast<uint8_t*>(h) + kPixelOffset + static_cast<size_t>(h->width) * h->height * 4;
}

// Host side (unbounded): the game holds the lock only for its own short copy, and if the game dies the host dies with
// it (kill-on-close job).
inline void ShmLock(ShmHeader* h) {
  for (int spins = 0; InterlockedCompareExchange(&h->lock, 1, 0) != 0; spins++) {
    if (spins < 64) YieldProcessor();
    else if (spins < 128) SwitchToThread();
    else Sleep(0);
  }
}
// Game side: false after about max_ms. A host killed or crashed in the middle of a paint never lets go of the lock; the
// game's client thread (its message pump) must not spin on it forever (pre-beta review item 2).
inline bool ShmTryLock(ShmHeader* h, DWORD max_ms) {
  const DWORD t0 = GetTickCount();
  for (int spins = 0; InterlockedCompareExchange(&h->lock, 1, 0) != 0; spins++) {
    if (spins < 64) {
      YieldProcessor();
    } else if (spins < 128) {
      SwitchToThread();
    } else {
      if (GetTickCount() - t0 >= max_ms) return false;
      Sleep(0);
    }
  }
  return true;
}
inline void ShmUnlock(ShmHeader* h) { InterlockedExchange(&h->lock, 0); }

// Adds a dirty rect (caller holds the lock).
inline void ShmAddDirty(ShmHeader* h, int x, int y, int w, int hgt) {
  if (h->dirty_count > kMaxDirty) return;  // already "whole frame"
  if (h->dirty_count == kMaxDirty) {
    h->dirty_count = kMaxDirty + 1;
    return;
  }
  h->dirty[h->dirty_count++] = ShmRect{x, y, w, hgt};
}

// Keyboard/mouse-button state captured in the GAME process with each input message (ShUiHost has no keyboard
// state of its own: GetKeyState there would always say "up").
enum KeyBits : uint32_t {
  kShift = 1u << 0, kCtrl = 1u << 1, kAlt = 1u << 2,
  kLShift = 1u << 3, kRShift = 1u << 4, kLCtrl = 1u << 5, kRCtrl = 1u << 6, kLAlt = 1u << 7, kRAlt = 1u << 8,
  kCapsOn = 1u << 9, kNumOn = 1u << 10, kLButton = 1u << 11, kMButton = 1u << 12, kRButton = 1u << 13,
};
inline uint32_t CaptureKeyState() {
  auto down = [](int vk) { return (GetKeyState(vk) & 0x8000) != 0; };
  uint32_t s = 0;
  if (down(VK_SHIFT)) s |= kShift;
  if (down(VK_CONTROL)) s |= kCtrl;
  if (down(VK_MENU)) s |= kAlt;
  if (down(VK_LSHIFT)) s |= kLShift;
  if (down(VK_RSHIFT)) s |= kRShift;
  if (down(VK_LCONTROL)) s |= kLCtrl;
  if (down(VK_RCONTROL)) s |= kRCtrl;
  if (down(VK_LMENU)) s |= kLAlt;
  if (down(VK_RMENU)) s |= kRAlt;
  if (GetKeyState(VK_CAPITAL) & 1) s |= kCapsOn;
  if (GetKeyState(VK_NUMLOCK) & 1) s |= kNumOn;
  if (down(VK_LBUTTON)) s |= kLButton;
  if (down(VK_MBUTTON)) s |= kMButton;
  if (down(VK_RBUTTON)) s |= kRButton;
  return s;
}

// ---- message building / parsing
class MsgWriter {
 public:
  explicit MsgWriter(uint16_t type) { buf_.resize(8); memcpy(&buf_[4], &type, 2); }
  MsgWriter& u8(uint8_t v) { return raw(&v, 1); }
  MsgWriter& u32(uint32_t v) { return raw(&v, 4); }
  MsgWriter& i32(int32_t v) { return raw(&v, 4); }
  MsgWriter& u64(uint64_t v) { return raw(&v, 8); }
  MsgWriter& i64(int64_t v) { return raw(&v, 8); }
  MsgWriter& str(const char* p, size_t n) { u32(static_cast<uint32_t>(n)); return raw(p, n); }
  MsgWriter& str(const std::string& s) { return str(s.data(), s.size()); }
  const std::string& finish() {
    const uint32_t n = static_cast<uint32_t>(buf_.size());
    memcpy(&buf_[0], &n, 4);
    return buf_;
  }

 private:
  MsgWriter& raw(const void* p, size_t n) { buf_.append(static_cast<const char*>(p), n); return *this; }
  std::string buf_;
};

class MsgReader {
 public:
  MsgReader(const char* p, size_t n) : p_(p), end_(p + n) {}
  bool ok() const { return ok_; }
  uint8_t u8() { uint8_t v = 0; raw(&v, 1); return v; }
  uint32_t u32() { uint32_t v = 0; raw(&v, 4); return v; }
  int32_t i32() { int32_t v = 0; raw(&v, 4); return v; }
  uint64_t u64() { uint64_t v = 0; raw(&v, 8); return v; }
  int64_t i64() { int64_t v = 0; raw(&v, 8); return v; }
  std::string str() {
    const uint32_t n = u32();
    if (!ok_ || static_cast<size_t>(end_ - p_) < n) { ok_ = false; return std::string(); }
    std::string s(p_, n);
    p_ += n;
    return s;
  }

 private:
  void raw(void* out, size_t n) {
    if (!ok_ || static_cast<size_t>(end_ - p_) < n) { ok_ = false; return; }
    memcpy(out, p_, n);
    p_ += n;
  }
  const char* p_;
  const char* end_;
  bool ok_ = true;
};

// ---- overlapped pipe I/O (one handle, a reader thread + serialized writers)
inline bool PipeIo(HANDLE pipe, bool write, void* buf, DWORD n) {
  OVERLAPPED ov = {};
  ov.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  bool ok = true;
  DWORD done = 0;
  char* p = static_cast<char*>(buf);
  while (ok && n) {
    ResetEvent(ov.hEvent);
    BOOL r = write ? WriteFile(pipe, p, n, nullptr, &ov) : ReadFile(pipe, p, n, nullptr, &ov);
    if (!r && GetLastError() != ERROR_IO_PENDING) { ok = false; break; }
    if (!GetOverlappedResult(pipe, &ov, &done, TRUE) || done == 0) { ok = false; break; }
    p += done;
    n -= done;
  }
  CloseHandle(ov.hEvent);
  return ok;
}

class PipeChannel {
 public:
  void Attach(HANDLE pipe) { pipe_ = pipe; }
  HANDLE handle() const { return pipe_; }
  bool Send(const std::string& msg) {
    std::lock_guard<std::mutex> l(write_mu_);
    if (pipe_ == INVALID_HANDLE_VALUE || broken_) return false;
    if (!PipeIo(pipe_, true, const_cast<char*>(msg.data()), static_cast<DWORD>(msg.size()))) broken_ = true;
    return !broken_;
  }
  // Blocking: next message into |payload|; false when the pipe is gone.
  bool Receive(uint16_t* type, std::string* payload) {
    char hdr[8];
    if (!PipeIo(pipe_, false, hdr, 8)) return false;
    uint32_t n;
    memcpy(&n, hdr, 4);
    memcpy(type, hdr + 4, 2);
    if (n < 8 || n > (512u << 20)) return false;
    payload->resize(n - 8);
    return n == 8 || PipeIo(pipe_, false, payload->data(), n - 8);
  }
  bool broken() const { return broken_; }
  // Closes the handle under the writer lock, so a Send on another thread never writes to a closed (and maybe reused)
  // handle value. Cancel pending I/O first (CancelIoEx), or a blocked Send keeps the lock.
  void Close() {
    std::lock_guard<std::mutex> l(write_mu_);
    if (pipe_ != INVALID_HANDLE_VALUE) CloseHandle(pipe_);
    pipe_ = INVALID_HANDLE_VALUE;
    broken_ = true;
  }

 private:
  HANDLE pipe_ = INVALID_HANDLE_VALUE;
  std::mutex write_mu_;
  volatile bool broken_ = false;
};

}  // namespace uiproto
