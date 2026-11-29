#include "zip_archive.h"

#include <cstring>
#include <vector>

std::string AsciiLower(std::string s) {
  for (char& c : s)
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  return s;
}

namespace {

uint16_t U16(const uint8_t* p) { return static_cast<uint16_t>(p[0] | (p[1] << 8)); }
uint32_t U32(const uint8_t* p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) | (static_cast<uint32_t>(p[3]) << 24);
}

// ---------------------------------------------------------------------------
// Inflate: canonical-Huffman decoder in the style of zlib's contrib/puff.
// Bit-at-a-time decoding; plenty fast for UI files (a few MB at boot).
struct InState {
  const uint8_t* in;
  size_t inlen;
  size_t incnt;
  uint32_t bitbuf;
  int bitcnt;
  std::string* out;
  bool err;
};

int Bits(InState& s, int need) {
  uint32_t val = s.bitbuf;
  while (s.bitcnt < need) {
    if (s.incnt >= s.inlen) {
      s.err = true;
      return 0;
    }
    val |= static_cast<uint32_t>(s.in[s.incnt++]) << s.bitcnt;
    s.bitcnt += 8;
  }
  s.bitbuf = need >= 32 ? 0 : (val >> need);
  s.bitcnt -= need;
  return static_cast<int>(val & ((1u << need) - 1));
}

struct Huff {
  short count[16];
  short symbol[288];
};

int Decode(InState& s, const Huff& h) {
  int code = 0, first = 0, index = 0;
  for (int len = 1; len <= 15; len++) {
    code |= Bits(s, 1);
    if (s.err) return -1;
    int count = h.count[len];
    if (code - count < first) return h.symbol[index + (code - first)];
    index += count;
    first += count;
    first <<= 1;
    code <<= 1;
  }
  return -1;
}

int Construct(Huff& h, const short* length, int n) {
  for (int len = 0; len <= 15; len++) h.count[len] = 0;
  for (int sym = 0; sym < n; sym++) h.count[length[sym]]++;
  if (h.count[0] == n) return 0;
  int left = 1;
  for (int len = 1; len <= 15; len++) {
    left <<= 1;
    left -= h.count[len];
    if (left < 0) return left;
  }
  short offs[16];
  offs[1] = 0;
  for (int len = 1; len < 15; len++) offs[len + 1] = static_cast<short>(offs[len] + h.count[len]);
  for (int sym = 0; sym < n; sym++)
    if (length[sym] != 0) h.symbol[offs[length[sym]]++] = static_cast<short>(sym);
  return left;
}

const short kLenBase[29] = {3,  4,  5,  6,  7,  8,  9,  10, 11,  13,  15,  17,  19,  23, 27,
                            31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258};
const short kLenExt[29] = {0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2,
                           2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0};
const short kDistBase[30] = {1,   2,   3,   4,   5,   7,    9,    13,   17,   25,
                             33,  49,  65,  97,  129, 193,  257,  385,  513,  769,
                             1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577};
const short kDistExt[30] = {0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6,
                            6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13};

bool Codes(InState& s, const Huff& lencode, const Huff& distcode) {
  for (;;) {
    int symbol = Decode(s, lencode);
    if (symbol < 0) return false;
    if (symbol < 256) {
      s.out->push_back(static_cast<char>(symbol));
    } else if (symbol == 256) {
      return true;
    } else {
      symbol -= 257;
      if (symbol >= 29) return false;
      int len = kLenBase[symbol] + Bits(s, kLenExt[symbol]);
      symbol = Decode(s, distcode);
      if (symbol < 0 || symbol >= 30) return false;
      size_t dist = static_cast<size_t>(kDistBase[symbol]) + Bits(s, kDistExt[symbol]);
      if (s.err || dist > s.out->size()) return false;
      size_t from = s.out->size() - dist;
      for (int i = 0; i < len; i++) s.out->push_back((*s.out)[from + i]);
    }
  }
}

struct FixedTables {
  Huff len, dist;
  FixedTables() {
    short lengths[288];
    int sym = 0;
    for (; sym < 144; sym++) lengths[sym] = 8;
    for (; sym < 256; sym++) lengths[sym] = 9;
    for (; sym < 280; sym++) lengths[sym] = 7;
    for (; sym < 288; sym++) lengths[sym] = 8;
    Construct(len, lengths, 288);
    for (sym = 0; sym < 30; sym++) lengths[sym] = 5;
    Construct(dist, lengths, 30);
  }
};

bool Fixed(InState& s) {
  static const FixedTables t;  // thread-safe static init
  return Codes(s, t.len, t.dist);
}

bool Dynamic(InState& s) {
  static const short order[19] = {16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15};
  int nlen = Bits(s, 5) + 257;
  int ndist = Bits(s, 5) + 1;
  int ncode = Bits(s, 4) + 4;
  if (s.err || nlen > 286 || ndist > 30) return false;
  short lengths[320];
  int index;
  for (index = 0; index < ncode; index++) lengths[order[index]] = static_cast<short>(Bits(s, 3));
  for (; index < 19; index++) lengths[order[index]] = 0;
  if (s.err) return false;
  Huff lencode, distcode;
  if (Construct(lencode, lengths, 19) != 0) return false;
  index = 0;
  while (index < nlen + ndist) {
    int symbol = Decode(s, lencode);
    if (symbol < 0) return false;
    if (symbol < 16) {
      lengths[index++] = static_cast<short>(symbol);
    } else {
      short len = 0;
      if (symbol == 16) {
        if (index == 0) return false;
        len = lengths[index - 1];
        symbol = 3 + Bits(s, 2);
      } else if (symbol == 17) {
        symbol = 3 + Bits(s, 3);
      } else {
        symbol = 11 + Bits(s, 7);
      }
      if (s.err || index + symbol > nlen + ndist) return false;
      while (symbol--) lengths[index++] = len;
    }
  }
  if (lengths[256] == 0) return false;
  int err = Construct(lencode, lengths, nlen);
  if (err < 0 || (err > 0 && nlen - lencode.count[0] != 1)) return false;
  err = Construct(distcode, lengths + nlen, ndist);
  if (err < 0 || (err > 0 && ndist - distcode.count[0] != 1)) return false;
  return Codes(s, lencode, distcode);
}

bool Stored(InState& s) {
  s.bitbuf = 0;
  s.bitcnt = 0;
  if (s.incnt + 4 > s.inlen) return false;
  unsigned len = s.in[s.incnt] | (s.in[s.incnt + 1] << 8);
  unsigned nlen = s.in[s.incnt + 2] | (s.in[s.incnt + 3] << 8);
  s.incnt += 4;
  if (len != (~nlen & 0xffffu)) return false;
  if (s.incnt + len > s.inlen) return false;
  s.out->append(reinterpret_cast<const char*>(s.in + s.incnt), len);
  s.incnt += len;
  return true;
}

}  // namespace

bool InflateRaw(const uint8_t* in, size_t in_len, std::string* out, size_t expected_size) {
  InState s{in, in_len, 0, 0, 0, out, false};
  out->clear();
  out->reserve(expected_size);
  int last;
  do {
    last = Bits(s, 1);
    int type = Bits(s, 2);
    if (s.err) return false;
    bool ok = type == 0 ? Stored(s) : type == 1 ? Fixed(s) : type == 2 ? Dynamic(s) : false;
    if (!ok || s.err) return false;
  } while (!last);
  return true;
}

// ---------------------------------------------------------------------------
ZipArchive::~ZipArchive() {
  if (file_ != INVALID_HANDLE_VALUE) CloseHandle(file_);
}

bool ZipArchive::ReadAt(uint64_t off, void* buf, uint32_t n) const {
  OVERLAPPED ov = {};
  ov.Offset = static_cast<DWORD>(off);
  ov.OffsetHigh = static_cast<DWORD>(off >> 32);
  DWORD got = 0;
  return ReadFile(file_, buf, n, &got, &ov) && got == n;
}

bool ZipArchive::Open(const std::wstring& path, std::string* err) {
  file_ = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                      FILE_ATTRIBUTE_NORMAL | FILE_FLAG_RANDOM_ACCESS, nullptr);
  if (file_ == INVALID_HANDLE_VALUE) {
    *err = "cannot open";
    return false;
  }
  LARGE_INTEGER size;
  GetFileSizeEx(file_, &size);
  const uint64_t fsize = static_cast<uint64_t>(size.QuadPart);
  const uint32_t tail = static_cast<uint32_t>(fsize < 65557 ? fsize : 65557);
  std::vector<uint8_t> buf(tail);
  if (!ReadAt(fsize - tail, buf.data(), tail)) {
    *err = "read tail failed";
    return false;
  }
  int eocd = -1;
  for (int i = static_cast<int>(tail) - 22; i >= 0; i--) {
    if (U32(&buf[i]) == 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) {
    *err = "no end-of-central-directory record";
    return false;
  }
  const uint32_t cd_size = U32(&buf[eocd + 12]);
  const uint32_t cd_off = U32(&buf[eocd + 16]);
  if (cd_off == 0xffffffffu || cd_size == 0xffffffffu) {
    *err = "zip64 not supported";
    return false;
  }
  std::vector<uint8_t> cd(cd_size);
  if (!ReadAt(cd_off, cd.data(), cd_size)) {
    *err = "read central directory failed";
    return false;
  }
  size_t p = 0;
  while (p + 46 <= cd.size() && U32(&cd[p]) == 0x02014b50) {
    Entry e;
    e.method = U16(&cd[p + 10]);
    e.comp_size = U32(&cd[p + 20]);
    e.uncomp_size = U32(&cd[p + 24]);
    const uint16_t nlen = U16(&cd[p + 28]);
    const uint16_t xlen = U16(&cd[p + 30]);
    const uint16_t clen = U16(&cd[p + 32]);
    e.local_offset = U32(&cd[p + 42]);
    if (p + 46 + nlen > cd.size()) break;
    std::string name(reinterpret_cast<const char*>(&cd[p + 46]), nlen);
    for (char& c : name)
      if (c == '\\') c = '/';
    if (!name.empty() && name.back() != '/') entries_.emplace(AsciiLower(std::move(name)), e);
    p += 46 + nlen + xlen + clen;
  }
  return true;
}

bool ZipArchive::Contains(const std::string& name) const {
  return entries_.count(AsciiLower(name)) != 0;
}

bool ZipArchive::Read(const std::string& name, std::string* out) const {
  auto it = entries_.find(AsciiLower(name));
  if (it == entries_.end()) return false;
  const Entry& e = it->second;
  uint8_t lh[30];
  if (!ReadAt(e.local_offset, lh, 30) || U32(lh) != 0x04034b50) return false;
  const uint64_t data = e.local_offset + 30 + U16(lh + 26) + U16(lh + 28);
  if (e.method == 0) {
    out->resize(e.uncomp_size);
    return e.uncomp_size == 0 || ReadAt(data, out->data(), e.uncomp_size);
  }
  if (e.method != 8) return false;
  std::string comp(e.comp_size, '\0');
  if (e.comp_size && !ReadAt(data, comp.data(), e.comp_size)) return false;
  return InflateRaw(reinterpret_cast<const uint8_t*>(comp.data()), comp.size(), out, e.uncomp_size) &&
         out->size() == e.uncomp_size;
}
