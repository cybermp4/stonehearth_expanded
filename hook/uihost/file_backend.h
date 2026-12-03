// Standalone test backend: serves http://radiant/<mod>/<path> from the game's
// mods (.smod zips or folders) and answers radiant calls from a mock file, so the
// real UI can boot in ShUiHost without the game. Not used in the game.
#pragma once
#include <windows.h>

#include <chrono>
#include <condition_variable>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "include/cef_values.h"
#include "ui_types.h"
#include "zip_archive.h"

class FileBackend : public Backend {
 public:
  struct Options {
    std::wstring game_dir;                // the Stonehearth folder (the one with mods\ and x64\)
    std::vector<std::wstring> extra_mod_dirs;  // more folders that contain mod folders
    std::vector<std::string> mods;       // load order, e.g. radiant,stonehearth,...
    std::wstring mock_file;               // JSON: calls / obj_calls / config / traces
    int poll_hold_ms = 5000;              // how long radiant:get_events is held when idle
  };

  bool Init(const Options& opt, std::string* err);
  void HandleRequest(UiRequest&& req, UiResponder done) override;
  void Shutdown() override;
  ~FileBackend() override { Shutdown(); }

 private:
  struct ModSource {
    std::string name;
    std::unique_ptr<ZipArchive> zip;  // either zip ...
    std::wstring folder;              // ... or folder (parent of <name>\)
  };
  struct Job {
    UiRequest req;
    UiResponder done;
  };
  struct PendingPoll {
    UiResponder done;
    std::chrono::steady_clock::time_point deadline;
  };

  void Worker();
  void Process(Job& job);
  void ServeFile(const UiRequest& req, UiResponse* resp);
  bool ReadModFile(const std::string& mod_path, std::string* out);  // "stonehearth/ui/x.js"
  void HandleCall(Job& job);
  void FlushEvents();  // under mu_
  std::string BuildManifests();
  std::string QueryParam(const std::string& query, const char* key);
  static std::string FirstStringArg(const std::string& json_array);

  Options opt_;
  std::vector<ModSource> sources_;
  std::map<std::string, std::string> overrides_;  // lower("mod/path") -> "mod/path"
  std::map<std::string, std::string> aliases_;    // "mod:alias" -> "mod/path" (from manifests)
  bool ReadAliasJson(const std::string& uri, std::string* out);
  CefRefPtr<CefDictionaryValue> mock_;
  std::string manifests_json_;

  std::mutex mu_;
  std::condition_variable cv_;
  std::deque<Job> jobs_;
  std::vector<PendingPoll> polls_;
  // JSON event objects for radiant:get_events, each with the time it may be sent
  // (trace results go out a little later than the install_traces reply, as with
  // the real engine; otherwise the page drops them: it has no call id yet).
  std::vector<std::pair<std::chrono::steady_clock::time_point, std::string>> events_;
  bool stop_ = false;
  int next_call_id_ = 1000;
  std::thread thread_;
};
