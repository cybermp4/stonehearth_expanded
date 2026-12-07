// Minimal read-only zip reader for .smod files (stored + deflate, no zip64).
// Only the central directory is kept in memory; file data is read on demand.
#pragma once
#include <windows.h>

#include <cstdint>
#include <string>
#include <unordered_map>

class ZipArchive {
 public:
  ZipArchive() = default;
  ~ZipArchive();
  ZipArchive(const ZipArchive&) = delete;
  ZipArchive& operator=(const ZipArchive&) = delete;

  bool Open(const std::wstring& path, std::string* err);
  // |name| uses '/' separators; lookup is case-insensitive (like the Windows
  // file system the engine reads unpacked mods from).
  bool Contains(const std::string& name) const;
  bool Read(const std::string& name, std::string* out) const;
  size_t entry_count() const { return entries_.size(); }

 private:
  struct Entry {
    uint64_t local_offset;
    uint32_t comp_size;
    uint32_t uncomp_size;
    uint16_t method;
  };
  bool ReadAt(uint64_t off, void* buf, uint32_t n) const;

  HANDLE file_ = INVALID_HANDLE_VALUE;
  std::unordered_map<std::string, Entry> entries_;
};

// Raw deflate (RFC 1951) decoder. Returns false on corrupt input.
bool InflateRaw(const uint8_t* in, size_t in_len, std::string* out,
                size_t expected_size);

std::string AsciiLower(std::string s);
