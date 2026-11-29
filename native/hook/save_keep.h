// save_keep.h - save_keep_old=1 (default on; user decision 2026-11-22, forum row 14, docs\save_overwrite_design.md
// option A): saving over an existing save no longer deletes the old save before the new one is written. In the game
// that is the autosave (fixed id auto_save; the save menu's "overwrite" writes a new id and deletes the old one after the
// save, ACE's unique autosaves use new ids). The old folder is renamed aside and deleted only after the new save's
// metadata.json is written, so a crash or a failed save at any point leaves the old save in place (and listed).
//
// The engine (decompile, 1.1.0.949; docs\save_overwrite_design.md "Facts"):
//   Client::Save 0x235C60 (client.cpp): if saved_games\<id> exists (boost status 0x14B8710, call 0x236845), it is deleted
//   at 0x236855: `xor edx,edx; lea rcx,[rbp-48h]; call 0x12409` (thunk -> boost::filesystem::remove_all 0x14B7EB0, the
//   throwing overload: error_code* = null), then Sleep(1) and create_directories (0x23686B -> 0x14B3ED0) on the same
//   path; then screenshot.png, then radiant:server:save (server_state.bin, then server_metadata.json).
//   The save's done callback (lambda_92eae0e1 vfunc_2, 0x247B10) writes metadata.json: `call 0x3837F` at 0x247B2C (thunk
//   -> writer 0x235760; rcx = client, rdx = the folder path it captured, r8 = the gameinfo).
//   Both paths are boost::filesystem::path: an MSVC std::wstring (16-byte buffer / pointer, size at +0x10, capacity at
//   +0x18), the same string in both (the callback copies Client::Save's path).
// What we change (two call sites, byte-checked, patch_call):
//   0x236855 remove_all -> hk_sk_remove_all: the folder is RENAMED (rules below) instead of deleted; if that cannot be
//                         done, stock's remove_all runs (today's behaviour, no regression).
//   0x247B2C writer     -> hk_sk_meta_write: stock's writer first; then, if this save renamed an old folder aside and the
//                         new folder now has a non-empty metadata.json, that old folder is deleted (the copy stock had
//                         already deleted at the start of the save). Otherwise nothing is deleted.
// The rules (save_keep_rules; offline test native\test\save_keep_test.cpp covers every leftover combination):
//   - the folder has metadata.json (a complete, listed save): rename to <id>_stonehearth_expanded_prev, or _stonehearth_expanded_prev2 ... 99 if
//     those exist (a leftover from an earlier crash is never touched). All taken: stock.
//   - no metadata.json (a save that crashed before it was finished, or a folder someone made): rename to
//     <id>_stonehearth_expanded_incomplete_<yyyymmdd_hhmmss> (_2, _3 ... if taken) and KEEP it (it may still hold a complete
//     server_state.bin; option B can list it).
//   - NO '.' in the added names: the load list (radiant:client:get_save_games) stores each folder under its name
//     through the JSON path setter 0x1DC4D0, which splits the name at the first '.' (0x7ACA10). A folder
//     auto_save.stonehearth_expanded_prev became list["auto_save"]["stonehearth_expanded_prev"], an entry without gameinfo, and the save view's
//     _formatSaves (stock and ACE: v.gameinfo.save_version) throws on it: the whole list breaks. Seen in the in-game
//     check 2026-11-22 (runs\_savekeep\20261122_212310); the first version used '.'.
//   - a rename that fails (a file held by antivirus, a backup tool, an Explorer preview) is retried 10 x 100 ms, then
//     stock.
//   - deleted, ever: only the folder this same save renamed to _stonehearth_expanded_prev*, and only after the new metadata.json is
//     written. Nothing else (the delete helper refuses any path that is not that recorded folder).
//   - links are never followed: a junction / symbolic link (that folder itself, or anything inside it) is removed as a
//     link, never entered (win_remove_tree; security review of beta1, L5).
#pragma once
#include <string>
#include <vector>
#include <map>
#include <mutex>
#include <cstdint>
#include <cstring>
#include <cwchar>
#include <cwctype>

namespace savekeep {

// ---- the file operations the rules use (the engine part implements them with Win32; the offline test with a fake)
struct Fs {
   virtual ~Fs() {}
   virtual bool is_dir(const std::wstring& p) = 0;
   virtual bool exists(const std::wstring& p) = 0;                     // file or folder
   virtual long long file_size(const std::wstring& p) = 0;             // -1 if no such file
   virtual bool rename(const std::wstring& from, const std::wstring& to) = 0;   // fails if `to` exists
   virtual bool remove_tree(const std::wstring& p) = 0;
   virtual void sleep_ms(int ms) = 0;
   virtual std::wstring stamp() = 0;                                   // yyyymmdd_hhmmss, local time
   virtual void log(const std::string& s) = 0;
};

enum class Action { Renamed, Stock };

inline std::string narrow(const std::wstring& w) {
   std::string s;
   for (wchar_t c : w) s += (c >= 32 && c < 127) ? (char)c : '?';
   return s;
}
// folder key: no trailing slashes, '/' -> '\', lower case (Windows paths are case-insensitive)
inline std::wstring key_of(std::wstring p) {
   for (auto& c : p) { if (c == L'/') c = L'\\'; c = (wchar_t)towlower(c); }
   while (p.size() > 3 && p.back() == L'\\') p.pop_back();
   return p;
}
inline std::wstring trim_slash(std::wstring p) {
   while (p.size() > 3 && (p.back() == L'\\' || p.back() == L'/')) p.pop_back();
   return p;
}

class Rules {
public:
   static constexpr int kMaxPrev = 99;
   // the names added to the folder's own (no '.', see the rules above)
   static constexpr const wchar_t* kPrevSuffix = L"_stonehearth_expanded_prev";
   static constexpr const wchar_t* kIncompleteSuffix = L"_stonehearth_expanded_incomplete_";
   static constexpr int kRetries = 10;
   static constexpr int kRetryMs = 100;

   // Client::Save is about to delete `dir` (it exists): rename it aside, or say "stock" (then the engine's remove_all runs)
   Action before_delete(const std::wstring& dir_in, Fs& fs) {
      const std::wstring dir = trim_slash(dir_in);
      if (dir.empty() || !fs.is_dir(dir)) { fs.log("save_keep_old: " + narrow(dir) + " is not a folder; stock"); return Action::Stock; }
      const bool complete = fs.file_size(dir + L"\\metadata.json") > 0;
      std::wstring target;
      if (complete) {
         for (int k = 1; k <= kMaxPrev && target.empty(); k++) {
            std::wstring t = dir + kPrevSuffix + (k == 1 ? std::wstring() : std::to_wstring(k));
            if (!fs.exists(t)) target = t;
         }
         if (target.empty()) { fs.log("save_keep_old: " + narrow(dir) + ": all " + std::to_string(kMaxPrev) + " _stonehearth_expanded_prev names are taken; stock"); return Action::Stock; }
      } else {
         std::wstring base = dir + kIncompleteSuffix + fs.stamp();
         target = base;
         for (int k = 2; fs.exists(target) && k <= 99; k++) target = base + L"_" + std::to_wstring(k);
         if (fs.exists(target)) { fs.log("save_keep_old: " + narrow(dir) + ": no free _stonehearth_expanded_incomplete name; stock"); return Action::Stock; }
      }
      bool ok = false;
      for (int i = 0; i < kRetries && !ok; i++) {
         ok = fs.rename(dir, target);
         if (!ok && i + 1 < kRetries) fs.sleep_ms(kRetryMs);
      }
      if (!ok) { fs.log("save_keep_old: could not rename " + narrow(dir) + " to " + narrow(target) + " (" + std::to_string(kRetries) + " tries); stock"); return Action::Stock; }
      {
         std::lock_guard<std::mutex> g(mu_);
         if (complete) pending_[key_of(dir)] = target;
         else pending_.erase(key_of(dir));
      }
      fs.log("save_keep_old: " + narrow(dir) + (complete ? " kept as " : " (no metadata.json: an unfinished save) kept as ") + narrow(target) +
             (complete ? " until the new save is complete" : " (left in place)"));
      return Action::Renamed;
   }

   // the save's done callback has written metadata.json into `dir`: delete the copy this save set aside, if the new save
   // is really complete. Returns true when it deleted it.
   bool after_metadata(const std::wstring& dir_in, Fs& fs) {
      const std::wstring dir = trim_slash(dir_in);
      std::wstring prev;
      {
         std::lock_guard<std::mutex> g(mu_);
         auto it = pending_.find(key_of(dir));
         if (it == pending_.end()) return false;                     // this save renamed nothing (a new folder, or stock)
         prev = it->second;
         pending_.erase(it);
      }
      if (fs.file_size(dir + L"\\metadata.json") <= 0) {
         fs.log("save_keep_old: the new save in " + narrow(dir) + " has no metadata.json after the write; the old one stays as " + narrow(prev));
         return false;
      }
      if (!is_our_prev(dir, prev) || !fs.is_dir(prev)) {
         fs.log("save_keep_old: refusing to delete " + narrow(prev) + " (not the folder this save set aside)");
         return false;
      }
      if (!fs.remove_tree(prev)) {
         fs.log("save_keep_old: the new save is complete, but " + narrow(prev) + " could not be deleted; it stays (listed)");
         return false;
      }
      fs.log("save_keep_old: the new save in " + narrow(dir) + " is complete; the old copy " + narrow(prev) + " deleted (stock had deleted it before the save)");
      return true;
   }

   size_t pending_count() { std::lock_guard<std::mutex> g(mu_); return pending_.size(); }

   // `prev` must be exactly <dir>_stonehearth_expanded_prev or <dir>_stonehearth_expanded_prev<2..99>
   static bool is_our_prev(const std::wstring& dir, const std::wstring& prev) {
      const std::wstring base = key_of(dir) + kPrevSuffix;
      const std::wstring p = key_of(prev);
      if (p.compare(0, base.size(), base) != 0) return false;
      const std::wstring rest = p.substr(base.size());
      if (rest.empty()) return true;
      if (rest.size() > 2) return false;
      for (wchar_t c : rest) if (c < L'0' || c > L'9') return false;
      const int k = std::stoi(rest);
      return k >= 2 && k <= kMaxPrev && rest[0] != L'0';
   }

private:
   std::mutex mu_;
   std::map<std::wstring, std::wstring> pending_;                    // folder key -> the folder it was renamed to
};

// ---- an engine boost::filesystem::path (MSVC 2013 std::wstring) as text; false if it does not look like one
inline bool read_wpath(const void* obj, std::wstring& out) {
   if (!obj) return false;
   const uint8_t* p = (const uint8_t*)obj;
   const size_t size = *(const size_t*)(p + 0x10);
   const size_t cap = *(const size_t*)(p + 0x18);
   if (size == 0 || size > 4096 || cap < 7 || cap < size || cap > (1u << 20)) return false;
   const wchar_t* s = cap > 7 ? *(const wchar_t* const*)p : (const wchar_t*)p;
   if (!s) return false;
   for (size_t i = 0; i < size; i++) if (s[i] == 0) return false;
   out.assign(s, size);
   // a save folder: inside saved_games
   std::wstring k = key_of(out);
   return k.find(L"saved_games\\") != std::wstring::npos;
}

} // namespace savekeep

// ---- the real file system (Windows). Also built into the offline test, which runs it on a scratch folder with real
//      junctions (native\test\save_keep_test.cpp, junctions()).
#ifdef _WIN32
#include <windows.h>
namespace savekeep {

// Deletes the folder `p` and everything in it WITHOUT EVER FOLLOWING A LINK (security review of beta1, L5). A junction
// or symbolic link is removed as a link (RemoveDirectoryW / DeleteFileW remove the link, not its target) and never
// entered. That holds for `p` itself, the case the review found (a junctioned saved_games\<id> renamed aside by
// before_delete: the earlier version listed `p\*`, which lists the TARGET's contents, and deleted them), and for every
// folder inside, because the recursion comes through the same check. Returns true when `p` is gone; `top_link` (optional)
// says that `p` itself was a link.
inline bool win_remove_tree(const std::wstring& p, bool* top_link = nullptr) {
   if (top_link) *top_link = false;
   const DWORD a = GetFileAttributesW(p.c_str());                // the entry itself, not what a link points to
   if (a == INVALID_FILE_ATTRIBUTES) return false;
   const bool is_link = (a & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
   if (is_link) {
      if (top_link) *top_link = true;
      return ((a & FILE_ATTRIBUTE_DIRECTORY) ? RemoveDirectoryW(p.c_str()) : DeleteFileW(p.c_str())) != 0;
   }
   if (!(a & FILE_ATTRIBUTE_DIRECTORY)) return false;            // a plain file where a folder was expected: not ours
   WIN32_FIND_DATAW f;
   HANDLE h = FindFirstFileW((p + L"\\*").c_str(), &f);
   bool ok = true;
   if (h != INVALID_HANDLE_VALUE) {
      do {
         const std::wstring n = f.cFileName;
         if (n == L"." || n == L"..") continue;
         const std::wstring c = p + L"\\" + n;
         if (f.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) {
            ok = win_remove_tree(c) && ok;                        // a folder or a link: the check above decides
         } else {
            if (f.dwFileAttributes & FILE_ATTRIBUTE_READONLY) SetFileAttributesW(c.c_str(), FILE_ATTRIBUTE_NORMAL);
            ok = DeleteFileW(c.c_str()) != 0 && ok;
         }
      } while (FindNextFileW(h, &f));
      FindClose(h);
   }
   return RemoveDirectoryW(p.c_str()) != 0 && ok;
}

// the Fs of the real file system; log() is the user's (the hook: hook.log; the offline test: collected)
struct WinFsBase : Fs {
   bool is_dir(const std::wstring& p) override {
      DWORD a = GetFileAttributesW(p.c_str());
      return a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY);
   }
   bool exists(const std::wstring& p) override { return GetFileAttributesW(p.c_str()) != INVALID_FILE_ATTRIBUTES; }
   long long file_size(const std::wstring& p) override {
      WIN32_FILE_ATTRIBUTE_DATA d;
      if (!GetFileAttributesExW(p.c_str(), GetFileExInfoStandard, &d) || (d.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) return -1;
      return ((long long)d.nFileSizeHigh << 32) | d.nFileSizeLow;
   }
   bool rename(const std::wstring& from, const std::wstring& to) override { return MoveFileExW(from.c_str(), to.c_str(), 0) != 0; }
   bool remove_tree(const std::wstring& p) override {
      bool link = false;
      const bool ok = win_remove_tree(p, &link);
      if (link) log("save_keep_old: " + narrow(p) + " is a junction / symbolic link: only the link was removed, never what it points to");
      return ok;
   }
   void sleep_ms(int ms) override { Sleep(ms); }
   std::wstring stamp() override {
      SYSTEMTIME t; GetLocalTime(&t);
      wchar_t b[32]; swprintf(b, 32, L"%04u%02u%02u_%02u%02u%02u", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond);
      return b;
   }
};

} // namespace savekeep
#endif

#ifndef SAVEKEEP_OFFLINE
namespace savekeep {

struct WinFs : WinFsBase {
   void log(const std::string& s) override { logf("%s", s.c_str()); }
};

static Rules g_skRules;
static WinFs g_skFs;
typedef uint64_t (__fastcall* sk_remove_all_t)(void* path, void* ec);
typedef void (__fastcall* sk_meta_write_t)(void* client, void* path, void* gameinfo);
static sk_remove_all_t g_skRemoveAll = nullptr;   // the engine's call target (thunk 0x12409 -> remove_all)
static sk_meta_write_t g_skMetaWrite = nullptr;   // the engine's call target (thunk 0x3837F -> writer)

static uint64_t __fastcall hk_sk_remove_all(void* path, void* ec) {
   bool renamed = false;
   try {
      std::wstring dir;
      renamed = ec == nullptr && read_wpath(path, dir) && g_skRules.before_delete(dir, g_skFs) == Action::Renamed;
   } catch (...) {
      renamed = false;                                            // (e.g. out of memory in our own strings): stock
   }
   if (renamed) return 0;                                         // (the caller does not use the count)
   return g_skRemoveAll(path, ec);                                // stock: may throw as before
}
static void __fastcall hk_sk_meta_write(void* client, void* path, void* gameinfo) {
   g_skMetaWrite(client, path, gameinfo);                         // stock first (an exception from it propagates, nothing deleted)
   try {
      std::wstring dir;
      if (read_wpath(path, dir)) g_skRules.after_metadata(dir, g_skFs);
   } catch (...) {
   }
}

static uint8_t* sk_call_dest(uint8_t* site) { return site[0] == 0xE8 ? site + 5 + *(int32_t*)(site + 1) : nullptr; }
static uint8_t* sk_follow(uint8_t* p) { return (p && p[0] == 0xE9) ? p + 5 + *(int32_t*)(p + 1) : p; }   // one jump thunk

static void install(uint8_t* eng) {
   // Client::Save 0x235C60: status call, the remove_all call with `xor edx,edx; lea rcx,[rbp-48h]` right before it, and
   // create_directories on the same path after Sleep(1)
   uint8_t* rm = eng + 0x236855;
   static const uint8_t kRmPre[] = { 0x33, 0xD2, 0x48, 0x8D, 0x4D, 0xB8 };
   static const uint8_t kMkPre[] = { 0x33, 0xD2, 0x48, 0x8D, 0x4D, 0xB8 };
   // done callback 0x247B10: `lea r8,[rcx+30h]; lea rdx,[rcx+10h]; mov rbx,rcx; mov rcx,[rcx+8]` then the writer call
   uint8_t* mw = eng + 0x247B2C;
   static const uint8_t kMwPre[] = { 0x4C, 0x8D, 0x41, 0x30, 0x48, 0x8D, 0x51, 0x10, 0x48, 0x8B, 0xD9, 0x48, 0x8B, 0x49, 0x08 };
   const bool ok =
         sk_follow(sk_call_dest(eng + 0x236845)) == eng + 0x14B8710 &&
         memcmp(rm - sizeof(kRmPre), kRmPre, sizeof(kRmPre)) == 0 && sk_follow(sk_call_dest(rm)) == eng + 0x14B7EB0 &&
         memcmp(eng + 0x23686B - sizeof(kMkPre), kMkPre, sizeof(kMkPre)) == 0 && sk_follow(sk_call_dest(eng + 0x23686B)) == eng + 0x14B3ED0 &&
         memcmp(mw - sizeof(kMwPre), kMwPre, sizeof(kMwPre)) == 0 && sk_follow(sk_call_dest(mw)) == eng + 0x235760;
   if (!ok) { logf("save_keep_old: REFUSED (Client::Save 0x236855 / the save's done callback 0x247B2C differ from the 1.1.0.949 build); saves keep the stock delete-first"); return; }
   g_skRemoveAll = (sk_remove_all_t)sk_call_dest(rm);
   g_skMetaWrite = (sk_meta_write_t)sk_call_dest(mw);
   // the writer first: once remove_all is redirected, a renamed folder must find its delete step in place
   if (!patch_call(mw, (uint8_t*)g_skMetaWrite, (void*)hk_sk_meta_write, "save_keep_old: metadata.json writer (0x247B2C)")) {
      logf("save_keep_old: OFF (the writer call could not be patched)");
      return;
   }
   if (!patch_call(rm, (uint8_t*)g_skRemoveAll, (void*)hk_sk_remove_all, "save_keep_old: Client::Save remove_all (0x236855)")) {
      logf("save_keep_old: OFF (the remove_all call could not be patched; the writer hook only deletes folders this hook renamed, so it stays inert)");
      return;
   }
   logf("save_keep_old: ON (an existing save is renamed aside and deleted only after the new metadata.json is written)");
}

} // namespace savekeep
#endif
