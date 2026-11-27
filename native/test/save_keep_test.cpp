// Offline test for save_keep_old (native\hook\save_keep.h; forum row 14, docs\save_overwrite_design.md option A): the
// folder rules of an overwriting save, on a fake file system, for every leftover combination:
//   the folder being saved over: absent / a complete save (metadata.json) / an unfinished one (no metadata.json)
//   x leftovers <id>_stonehearth_expanded_prev / _stonehearth_expanded_prev2 / _stonehearth_expanded_incomplete_<time>: each absent or present
//   x the rename: works / fails 3 times then works / always fails
//   x the save: finishes / the game dies before the server writes / dies before metadata.json / metadata.json not written
// and checks, each time, what stock would have done next to what we did:
//   - every folder that was there before the save is still there with its content, except the old save in the folder being
//     saved over, which is gone only when stock would have deleted it AND (with a working rename) only once the new save
//     is complete; a rename that never works gives stock's result exactly;
//   - a finished save leaves the new save in the folder (with metadata.json), as stock;
//   - an unfinished save never loses the old complete save (it is in a _stonehearth_expanded_prev* folder, with its metadata.json);
//   - leftovers are never touched; nothing outside the folder's own names is ever renamed or deleted.
// Plus: two saves in a row after a crash (names prev -> prev2, incomplete kept), all 99 prev names taken (stock), the
// delete guard (only <id>_stonehearth_expanded_prev / prev2..99), a writer call for a save that renamed nothing, case / slash
// differences in the path, and read_wpath on fake MSVC wstrings (inline buffer, heap, garbage, outside saved_games).
// And the load list (a model of radiant:client:get_save_games, which splits names at the first '.'): every listed
// folder keeps an entry of its own, and the kept save is in it under its own name.
// And links (security review of beta1, L5), on the REAL file system in a scratch folder under %TEMP% with real junctions
// (mklink /J, no admin needed): a junctioned folder being deleted loses only the link, never what it points to; a junction
// inside a folder the same; the rules end to end on a junctioned saved_games\auto_save; a plain folder is still deleted.
// Every junction target is inside the scratch folder, so even a broken delete (mutant 8) cannot reach anything else.
#define SAVEKEEP_OFFLINE
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>
#include <map>
#include <set>
#include "save_keep.h"

using namespace savekeep;

static int g_checks = 0, g_fails = 0;
static void check(bool c, const std::string& what) { g_checks++; if (!c) { g_fails++; std::printf("FAIL %s\n", what.c_str()); } }

// ---- a fake file system: paths (lower case keys) -> file size, or -2 for a folder
struct FakeFs : Fs {
   std::map<std::wstring, long long> n;          // key -> size (-2 = folder)
   std::map<std::wstring, std::wstring> shown;   // key -> the name as written
   int rename_fail = 0;                          // the next N renames fail
   bool rename_always_fails = false;
   int renames = 0, deletes = 0, sleeps = 0;
   std::wstring now = L"20261122_160000";
   std::vector<std::string> logs;
   static std::wstring k(const std::wstring& p) { return key_of(p); }
   void mkdir(const std::wstring& p) { n[k(p)] = -2; shown[k(p)] = p; }
   void file(const std::wstring& p, long long size) { n[k(p)] = size; shown[k(p)] = p; }
   bool is_dir(const std::wstring& p) override { auto it = n.find(k(p)); return it != n.end() && it->second == -2; }
   bool exists(const std::wstring& p) override { return n.count(k(p)) != 0; }
   long long file_size(const std::wstring& p) override { auto it = n.find(k(p)); return (it == n.end() || it->second == -2) ? -1 : it->second; }
   bool rename(const std::wstring& from, const std::wstring& to) override {
      renames++;
      if (rename_always_fails) return false;
      if (rename_fail > 0) { rename_fail--; return false; }
      const std::wstring f = k(from), t = k(to);
      if (!n.count(f) || n.count(t)) return false;
      std::map<std::wstring, long long> moved;
      for (auto it = n.begin(); it != n.end();) {
         if (it->first == f || it->first.compare(0, f.size() + 1, f + L"\\") == 0) {
            moved[t + it->first.substr(f.size())] = it->second;
            shown.erase(it->first);
            it = n.erase(it);
         } else ++it;
      }
      for (auto& m : moved) { n[m.first] = m.second; shown[m.first] = m.first; }
      return true;
   }
   bool remove_tree(const std::wstring& p) override {
      deletes++;
      const std::wstring f = k(p);
      bool any = false;
      for (auto it = n.begin(); it != n.end();) {
         if (it->first == f || it->first.compare(0, f.size() + 1, f + L"\\") == 0) { shown.erase(it->first); it = n.erase(it); any = true; } else ++it;
      }
      return any;
   }
   void sleep_ms(int) override { sleeps++; }
   std::wstring stamp() override { return now; }
   void log(const std::string& s) override { logs.push_back(s); }
   // a save's content tag: server_state.bin's size identifies which save it is
   long long tag(const std::wstring& dir) { return file_size(dir + L"\\server_state.bin"); }
   bool complete(const std::wstring& dir) { return file_size(dir + L"\\metadata.json") > 0; }
   std::set<std::wstring> folders() { std::set<std::wstring> s; for (auto& e : n) if (e.second == -2) s.insert(e.first); return s; }
};

static const std::wstring ROOT = L"C:\\Dev\\Stonehearth\\saved_games";
static const std::wstring D = ROOT + L"\\auto_save";

static void make_save(FakeFs& fs, const std::wstring& dir, long long tag, bool with_meta) {
   fs.mkdir(dir);
   fs.file(dir + L"\\screenshot.png", 10);
   fs.file(dir + L"\\server_state.bin", tag);
   fs.file(dir + L"\\server_metadata.json", 5);
   if (with_meta) fs.file(dir + L"\\metadata.json", 50);
}

enum class Outcome { Finishes, DiesBeforeServer, DiesBeforeMetadata, MetadataNotWritten };
// one save of `dir` as Client::Save + the server + the done callback do it, with our hooks (or stock: rules == nullptr)
static void run_save(FakeFs& fs, Rules* rules, const std::wstring& dir, long long new_tag, Outcome out) {
   if (fs.is_dir(dir)) {                                    // Client::Save: boost status == directory -> remove_all (ours)
      bool renamed = rules && rules->before_delete(dir, fs) == Action::Renamed;
      if (!renamed) fs.remove_tree(dir);                    // stock remove_all
   }
   fs.mkdir(dir);                                           // create_directories
   fs.file(dir + L"\\screenshot.png", 10);
   if (out == Outcome::DiesBeforeServer) return;
   fs.file(dir + L"\\server_state.bin", new_tag);
   fs.file(dir + L"\\server_metadata.json", 5);
   if (out == Outcome::DiesBeforeMetadata) return;
   if (out != Outcome::MetadataNotWritten) fs.file(dir + L"\\metadata.json", 50);
   if (rules) rules->after_metadata(dir, fs);               // the writer's post-hook
}

static std::string wn(const std::wstring& w) { return narrow(w); }

// the load list as the engine builds it (radiant:client:get_save_games): each folder of saved_games with a metadata.json,
// stored under its folder name through a JSON path setter that splits the name at the first '.' (0x1DC4D0 -> 0x7ACA10).
// Returns the top-level keys; `broken` = a listed folder whose name has a '.' (its entry ends up nested, without
// gameinfo, and the save view's _formatSaves throws on it: the whole list breaks; in-game check 2026-11-22)
static std::set<std::wstring> load_list(FakeFs& fs, bool& broken) {
   std::set<std::wstring> keys; broken = false;
   const std::wstring r = key_of(ROOT) + L"\\";
   for (auto& f : fs.folders()) {
      if (f.compare(0, r.size(), r) != 0) continue;
      const std::wstring leaf = f.substr(r.size());
      if (leaf.empty() || leaf.find(L'\\') != std::wstring::npos || !fs.complete(f)) continue;
      const size_t dot = leaf.find(L'.');
      keys.insert(leaf.substr(0, dot));
      if (dot != std::wstring::npos) broken = true;
   }
   return keys;
}
static std::wstring leaf_of(const std::wstring& f) { const size_t s = f.find_last_of(L'\\'); return s == std::wstring::npos ? f : f.substr(s + 1); }

// ---- every leftover combination ------------------------------------------------------------------------------------------
static void combinations() {
   const wchar_t* outs[] = { L"finishes", L"dies before the server writes", L"dies before metadata.json", L"metadata.json not written" };
   const wchar_t* renm[] = { L"rename works", L"rename fails 3 times", L"rename always fails" };
   int combos = 0;
   for (int start = 0; start < 3; start++)                  // 0 absent, 1 complete, 2 unfinished
   for (int lp = 0; lp < 2; lp++) for (int lp2 = 0; lp2 < 2; lp2++) for (int li = 0; li < 2; li++)
   for (int rm = 0; rm < 3; rm++) for (int oc = 0; oc < 4; oc++) {
      combos++;
      FakeFs fs; Rules rules;
      fs.mkdir(ROOT);
      make_save(fs, ROOT + L"\\other_save", 7, true);       // an unrelated save
      if (start == 1) make_save(fs, D, 100, true);
      if (start == 2) make_save(fs, D, 101, false);
      if (lp) make_save(fs, D + L"_stonehearth_expanded_prev", 200, true);
      if (lp2) make_save(fs, D + L"_stonehearth_expanded_prev2", 202, true);
      if (li) make_save(fs, D + L"_stonehearth_expanded_incomplete_20261101_120000", 300, false);
      // what stock does from the same start
      FakeFs st = fs;
      run_save(st, nullptr, D, 999, (Outcome)oc);
      // ours
      if (rm == 1) fs.rename_fail = 3;
      if (rm == 2) fs.rename_always_fails = true;
      run_save(fs, &rules, D, 999, (Outcome)oc);
      std::string tagline = "combo start=" + std::to_string(start) + " prev=" + std::to_string(lp) + " prev2=" + std::to_string(lp2) +
            " incomplete=" + std::to_string(li) + " [" + wn(renm[rm]) + ", " + wn(outs[oc]) + "]: ";
      // leftovers and the unrelated save: untouched, with their content
      check(fs.tag(ROOT + L"\\other_save") == 7 && fs.complete(ROOT + L"\\other_save"), tagline + "the unrelated save is untouched");
      if (lp) check(fs.tag(D + L"_stonehearth_expanded_prev") == 200 && fs.complete(D + L"_stonehearth_expanded_prev"), tagline + "leftover _stonehearth_expanded_prev untouched");
      if (lp2) check(fs.tag(D + L"_stonehearth_expanded_prev2") == 202 && fs.complete(D + L"_stonehearth_expanded_prev2"), tagline + "leftover _stonehearth_expanded_prev2 untouched");
      if (li) check(fs.tag(D + L"_stonehearth_expanded_incomplete_20261101_120000") == 300, tagline + "leftover incomplete folder untouched");
      // the folder being saved over now holds what stock's would hold (the new save, complete or not as stock)
      check(fs.tag(D) == st.tag(D) && fs.complete(D) == st.complete(D), tagline + "the folder holds what stock's holds (" +
            std::to_string(fs.tag(D)) + " vs " + std::to_string(st.tag(D)) + ")");
      // where the old content went
      std::vector<std::wstring> where;
      for (auto& f : fs.folders()) if (f.find(key_of(D)) == 0 && f != key_of(D)) {
         long long t = fs.file_size(f + L"\\server_state.bin");
         if (t == 100 || t == 101) where.push_back(f);
      }
      const bool finished = oc == (int)Outcome::Finishes;
      if (start == 1) {                                     // the old complete save
         if (rm == 2) check(where.empty(), tagline + "rename never works: stock (the old save deleted, as stock)");
         else if (finished) check(where.empty(), tagline + "finished: the old save deleted after the new one is complete");
         else {
            check(where.size() == 1 && fs.complete(where[0]), tagline + "unfinished: the old save survives, complete and listed");
            if (where.size() == 1) {
               std::wstring want = key_of(D) + (lp ? (lp2 ? L"_stonehearth_expanded_prev3" : L"_stonehearth_expanded_prev2") : L"_stonehearth_expanded_prev");
               check(where[0] == want, tagline + "kept as " + wn(want) + " (got " + wn(where[0]) + ")");
               bool br = false; auto keys = load_list(fs, br);
               check(keys.count(leaf_of(where[0])) == 1, tagline + "the kept save is in the load list under its own name");
            }
         }
      } else if (start == 2) {                              // the old unfinished folder: kept (stock deleted it)
         if (rm == 2) check(where.empty(), tagline + "rename never works: stock");
         else {
            check(where.size() == 1 && where[0].find(L"_stonehearth_expanded_incomplete_20261122_160000") != std::wstring::npos,
                  tagline + "the unfinished folder is kept as _stonehearth_expanded_incomplete_<now>");
         }
      }
      // the load list: every listed folder has an entry of its own (no '.' in the names we make)
      { bool br = false; load_list(fs, br); check(!br, tagline + "every listed folder has its own load-list entry (no '.' in our names)"); }
      // nothing else exists than: the root, D, the unrelated save, the leftovers, and our one renamed folder
      size_t expect_dirs = 1 + 1 + 1 + lp + lp2 + li + (start != 0 && rm != 2 && !(start == 1 && finished) ? 1 : 0);
      check(fs.folders().size() == expect_dirs, tagline + "no other folders (" + std::to_string(fs.folders().size()) + " vs " + std::to_string(expect_dirs) + ")");
      // pending state: after a finished save nothing is left to delete
      if (finished) check(rules.pending_count() == 0, tagline + "nothing pending after a finished save");
      // retries: a rename that fails 3 times works on the 4th try
      if (rm == 1 && start != 0) check(fs.renames == 4 && fs.sleeps == 3, tagline + "3 retries then the rename");
      if (rm == 2 && start != 0) check(fs.renames == Rules::kRetries, tagline + "all retries tried before stock");
   }
   std::printf("combinations: %d\n", combos);
}

// ---- sequences and special cases ------------------------------------------------------------------------------------------
static void sequences() {
   // 1. crash during the server write, restart (new Rules = a new process), save again, finish
   {
      FakeFs fs; fs.mkdir(ROOT);
      make_save(fs, D, 100, true);
      { Rules r1; run_save(fs, &r1, D, 500, Outcome::DiesBeforeServer); }
      check(fs.complete(D + L"_stonehearth_expanded_prev") && fs.tag(D + L"_stonehearth_expanded_prev") == 100 && !fs.complete(D), "seq1: after the crash the old save is listed as _stonehearth_expanded_prev");
      { bool br = false; auto keys = load_list(fs, br);
        check(!br && keys.size() == 1 && keys.count(L"auto_save_stonehearth_expanded_prev") == 1, "seq1: the load list has exactly auto_save_stonehearth_expanded_prev, as its own entry"); }
      fs.now = L"20261122_161500";
      Rules r2; run_save(fs, &r2, D, 600, Outcome::Finishes);
      check(fs.complete(D) && fs.tag(D) == 600, "seq1: the next save finishes in the folder");
      check(fs.complete(D + L"_stonehearth_expanded_prev") && fs.tag(D + L"_stonehearth_expanded_prev") == 100, "seq1: the crash's kept save is never deleted later");
      check(fs.exists(D + L"_stonehearth_expanded_incomplete_20261122_161500"), "seq1: the crashed half save is kept as _stonehearth_expanded_incomplete_<time>");
      check(fs.folders().size() == 4, "seq1: root, folder, _stonehearth_expanded_prev, the incomplete one");
   }
   // 2. a crash between the server and metadata.json: the new save is complete but hidden; the old one is listed
   {
      FakeFs fs; fs.mkdir(ROOT);
      make_save(fs, D, 100, true);
      { Rules r1; run_save(fs, &r1, D, 500, Outcome::DiesBeforeMetadata); }
      check(fs.complete(D + L"_stonehearth_expanded_prev") && fs.tag(D) == 500 && !fs.complete(D), "seq2: old listed, new hidden but intact");
   }
   // 3. ten finished autosaves in a row: one folder, no leftovers, each old copy deleted after its replacement
   {
      FakeFs fs; fs.mkdir(ROOT); Rules r;
      make_save(fs, D, 100, true);
      for (int i = 0; i < 10; i++) run_save(fs, &r, D, 1000 + i, Outcome::Finishes);
      check(fs.folders().size() == 2 && fs.tag(D) == 1009 && fs.deletes == 10, "seq3: 10 autosaves: one folder, 10 old copies deleted");
   }
   // 4. all 99 _stonehearth_expanded_prev names taken: stock (the old one deleted first, as today)
   {
      FakeFs fs; fs.mkdir(ROOT); Rules r;
      make_save(fs, D, 100, true);
      make_save(fs, D + L"_stonehearth_expanded_prev", 1, true);
      for (int k = 2; k <= 99; k++) make_save(fs, D + L"_stonehearth_expanded_prev" + std::to_wstring(k), k, true);
      run_save(fs, &r, D, 700, Outcome::DiesBeforeServer);
      check(!fs.exists(D + L"_stonehearth_expanded_prev100") && fs.tag(D + L"_stonehearth_expanded_prev50") == 50, "seq4: all names taken: stock, leftovers untouched");
   }
   // 5. the writer for a save that renamed nothing (a new folder): nothing deleted
   {
      FakeFs fs; fs.mkdir(ROOT); Rules r;
      make_save(fs, D + L"_stonehearth_expanded_prev", 200, true);
      run_save(fs, &r, D, 800, Outcome::Finishes);
      check(fs.complete(D + L"_stonehearth_expanded_prev") && fs.deletes == 0, "seq5: a new folder's metadata write deletes nothing");
   }
   // 6. the same folder with other case and a trailing slash in the writer's path
   {
      FakeFs fs; fs.mkdir(ROOT); Rules r;
      make_save(fs, D, 100, true);
      check(r.before_delete(D, fs) == Action::Renamed, "seq6: renamed");
      fs.mkdir(D); fs.file(D + L"\\metadata.json", 50);
      check(r.after_metadata(ROOT + L"\\AUTO_SAVE\\", fs) && !fs.exists(D + L"_stonehearth_expanded_prev"), "seq6: matched across case / slash");
   }
   // 7. same-second incomplete names: _2
   {
      FakeFs fs; fs.mkdir(ROOT); Rules r;
      make_save(fs, D, 101, false);
      make_save(fs, D + L"_stonehearth_expanded_incomplete_20261122_160000", 300, false);
      check(r.before_delete(D, fs) == Action::Renamed && fs.tag(D + L"_stonehearth_expanded_incomplete_20261122_160000_2") == 101, "seq7: _2 on a taken name");
   }
   // 8. the delete guard
   check(Rules::is_our_prev(D, D + L"_stonehearth_expanded_prev") && Rules::is_our_prev(D, D + L"_stonehearth_expanded_prev2") && Rules::is_our_prev(D, D + L"_STONEHEARTH_EXPANDED_PREV99"),
         "guard: _stonehearth_expanded_prev / 2 / 99 accepted");
   check(!Rules::is_our_prev(D, D) && !Rules::is_our_prev(D, D + L"_stonehearth_expanded_prev1") && !Rules::is_our_prev(D, D + L"_stonehearth_expanded_prev100") &&
         !Rules::is_our_prev(D, D + L"_stonehearth_expanded_prev02") && !Rules::is_our_prev(D, D + L"_stonehearth_expanded_incomplete_20261122_160000") &&
         !Rules::is_our_prev(D, ROOT + L"\\other_stonehearth_expanded_prev") && !Rules::is_our_prev(D, D + L"_stonehearth_expanded_prev\\x") && !Rules::is_our_prev(D, ROOT),
         "guard: anything else refused");
   // 9. a rename that worked but the folder vanished before the delete (someone deleted it): no crash, nothing else deleted
   {
      FakeFs fs; fs.mkdir(ROOT); Rules r;
      make_save(fs, D, 100, true);
      r.before_delete(D, fs);
      fs.remove_tree(D + L"_stonehearth_expanded_prev"); fs.deletes = 0;
      fs.mkdir(D); fs.file(D + L"\\metadata.json", 50);
      check(!r.after_metadata(D, fs) && fs.deletes == 0, "seq9: an aside folder that vanished: nothing deleted");
   }
}

// ---- read_wpath on fake engine paths (MSVC 2013 std::wstring: 16-byte buffer / pointer, size +0x10, capacity +0x18) -------
struct FakeW { union { wchar_t buf[8]; const wchar_t* ptr; }; size_t size; size_t cap; };
static void wpaths() {
   std::wstring out;
   FakeW a; std::memset(&a, 0, sizeof a);
   const std::wstring longp = L"C:\\Dev\\Stonehearth\\saved_games\\auto_save";
   a.ptr = longp.c_str(); a.size = longp.size(); a.cap = longp.size() + 5;
   check(read_wpath(&a, out) && out == longp, "wpath: heap string read");
   FakeW b; std::memset(&b, 0, sizeof b);
   std::wcsncpy(b.buf, L"x", 8); b.size = 1; b.cap = 7;
   check(!read_wpath(&b, out), "wpath: inline string outside saved_games refused");
   FakeW c; std::memset(&c, 0, sizeof c); c.size = 5000; c.cap = 6000; c.ptr = longp.c_str();
   check(!read_wpath(&c, out), "wpath: absurd size refused");
   FakeW d; std::memset(&d, 0, sizeof d); d.size = 10; d.cap = 3; d.ptr = longp.c_str();
   check(!read_wpath(&d, out), "wpath: capacity below size refused");
   const std::wstring other = L"C:\\Users\\x\\Documents\\notes";
   FakeW e; std::memset(&e, 0, sizeof e); e.ptr = other.c_str(); e.size = other.size(); e.cap = other.size();
   check(!read_wpath(&e, out), "wpath: a folder outside saved_games refused");
   const std::wstring rel = L"saved_games/auto_save";
   FakeW f; std::memset(&f, 0, sizeof f); f.ptr = rel.c_str(); f.size = rel.size(); f.cap = rel.size() + 1;
   check(read_wpath(&f, out) && out == rel, "wpath: a relative saved_games path read");
   check(!read_wpath(nullptr, out), "wpath: null refused");
}

// ---- links on the real file system (security review of beta1, L5) ---------------------------------------------------------
struct TestWinFs : WinFsBase { std::vector<std::string> logs; void log(const std::string& s) override { logs.push_back(s); } };
static DWORD attrs(const std::wstring& p) { return GetFileAttributesW(p.c_str()); }
static bool is_link(const std::wstring& p) { DWORD a = attrs(p); return a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_REPARSE_POINT); }
static bool file_there(const std::wstring& p) { DWORD a = attrs(p); return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY); }
static bool gone(const std::wstring& p) { return attrs(p) == INVALID_FILE_ATTRIBUTES; }
static bool make_dir(const std::wstring& p) { return CreateDirectoryW(p.c_str(), nullptr) != 0; }
static bool make_file(const std::wstring& p, const char* text) {
   HANDLE h = CreateFileW(p.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
   if (h == INVALID_HANDLE_VALUE) return false;
   DWORD w = 0; const BOOL ok = WriteFile(h, text, (DWORD)std::strlen(text), &w, nullptr);
   CloseHandle(h);
   return ok != 0;
}
static bool make_junction(const std::wstring& link, const std::wstring& target) {
   const std::wstring cmd = L"cmd /c mklink /J \"" + link + L"\" \"" + target + L"\" >nul 2>nul";
   _wsystem(cmd.c_str());
   return is_link(link);
}
// the test's own clean-up (not the code under test): every link is removed as a link, never entered
static void scratch_clean(const std::wstring& p) {
   const DWORD a = attrs(p);
   if (a == INVALID_FILE_ATTRIBUTES) return;
   if (a & FILE_ATTRIBUTE_REPARSE_POINT) { if (a & FILE_ATTRIBUTE_DIRECTORY) RemoveDirectoryW(p.c_str()); else DeleteFileW(p.c_str()); return; }
   if (!(a & FILE_ATTRIBUTE_DIRECTORY)) { SetFileAttributesW(p.c_str(), FILE_ATTRIBUTE_NORMAL); DeleteFileW(p.c_str()); return; }
   WIN32_FIND_DATAW f;
   HANDLE h = FindFirstFileW((p + L"\\*").c_str(), &f);
   if (h != INVALID_HANDLE_VALUE) {
      do { const std::wstring n = f.cFileName; if (n != L"." && n != L"..") scratch_clean(p + L"\\" + n); } while (FindNextFileW(h, &f));
      FindClose(h);
   }
   RemoveDirectoryW(p.c_str());
}
static void junctions() {
   wchar_t tmp[MAX_PATH + 1] = {};
   if (!GetTempPathW(MAX_PATH, tmp)) { check(false, "links: no temp folder"); return; }
   const std::wstring S = std::wstring(tmp) + L"stonehearth_expanded_savekeep_links_" + std::to_wstring(GetCurrentProcessId());
   scratch_clean(S);
   const std::wstring G = S + L"\\saved_games";
   bool fx = make_dir(S) && make_dir(G) &&
         make_dir(S + L"\\outside") && make_file(S + L"\\outside\\keep1.txt", "outside 1") &&
         make_dir(S + L"\\outside\\sub") && make_file(S + L"\\outside\\sub\\keep2.txt", "outside 2") &&
         make_dir(S + L"\\outside_inner") && make_file(S + L"\\outside_inner\\keep3.txt", "outside 3") &&
         make_dir(S + L"\\outside_save") && make_file(S + L"\\outside_save\\metadata.json", "{\"name\":\"old\"}") &&
         make_file(S + L"\\outside_save\\server_state.bin", "old state");
   check(fx, "links: scratch fixture made");
   if (!fx) { scratch_clean(S); return; }

   // 1. the review's case: the folder being deleted is itself a junction -> only the link goes
   {
      const std::wstring J = G + L"\\a_stonehearth_expanded_prev";
      check(make_junction(J, S + L"\\outside"), "links 1: junction fixture made (mklink /J)");
      bool link = false;
      const bool ok = win_remove_tree(J, &link);
      check(ok && link && gone(J), "links 1: a junctioned folder: the link itself removed (and reported as a link)");
      check(file_there(S + L"\\outside\\keep1.txt") && file_there(S + L"\\outside\\sub\\keep2.txt"),
            "links 1: the junction's target keeps its files (never entered)");
   }
   // 2. a junction inside a real folder: the folder goes, the junction's target stays
   {
      const std::wstring B = G + L"\\b_stonehearth_expanded_prev";
      const bool f2 = make_dir(B) && make_file(B + L"\\own.txt", "own") && make_dir(B + L"\\dir") && make_file(B + L"\\dir\\own2.txt", "own 2") &&
            make_junction(B + L"\\inner", S + L"\\outside_inner");
      check(f2, "links 2: fixture made (a folder with a junction inside)");
      bool link = true;
      check(win_remove_tree(B, &link) && !link && gone(B), "links 2: the folder and its inner link removed, the folder not reported as a link");
      check(file_there(S + L"\\outside_inner\\keep3.txt"), "links 2: the inner junction's target keeps its file");
   }
   // 3. the rules end to end: saved_games\auto_save is a junction to a complete save elsewhere; a finished save over it
   {
      const std::wstring A = G + L"\\auto_save";
      check(make_junction(A, S + L"\\outside_save"), "links 3: junction fixture made");
      TestWinFs fs; Rules r;
      check(r.before_delete(A, fs) == Action::Renamed && is_link(A + L"_stonehearth_expanded_prev") && gone(A),
            "links 3: the junction itself renamed aside (the link moved, nothing copied)");
      const bool f3 = make_dir(A) && make_file(A + L"\\metadata.json", "{\"name\":\"new\"}") && make_file(A + L"\\server_state.bin", "new state");
      check(f3, "links 3: the new save written");
      check(r.after_metadata(A, fs) && gone(A + L"_stonehearth_expanded_prev"), "links 3: after metadata.json the kept link is removed");
      check(file_there(S + L"\\outside_save\\metadata.json") && file_there(S + L"\\outside_save\\server_state.bin"),
            "links 3: the save the junction pointed to is untouched");
      check(file_there(A + L"\\metadata.json"), "links 3: the new save is in place");
      bool said = false;
      for (auto& l : fs.logs) if (l.find("only the link was removed") != std::string::npos) said = true;
      check(said, "links 3: hook.log says only the link was removed");
   }
   // 4. a plain folder (no links) is still deleted completely, read-only files too
   {
      const std::wstring C = G + L"\\c_stonehearth_expanded_prev";
      const bool f4 = make_dir(C) && make_file(C + L"\\x.txt", "x") && make_dir(C + L"\\d") && make_file(C + L"\\d\\ro.txt", "ro") &&
            SetFileAttributesW((C + L"\\d\\ro.txt").c_str(), FILE_ATTRIBUTE_READONLY) != 0;
      check(f4, "links 4: fixture made");
      bool link = true;
      check(win_remove_tree(C, &link) && !link && gone(C), "links 4: a plain folder deleted completely (read-only file too)");
   }
   // 5. a path that does not exist: false, nothing else touched
   {
      bool link = true;
      check(!win_remove_tree(G + L"\\missing_stonehearth_expanded_prev", &link) && !link, "links 5: a missing folder: false");
   }
   scratch_clean(S);
   check(gone(S), "links: scratch folder cleaned up");
}

int main() {
   combinations();
   sequences();
   wpaths();
   junctions();
   std::printf("save_keep_test: %d checks, %d failures\n", g_checks, g_fails);
   return g_fails ? 1 : 0;
}
