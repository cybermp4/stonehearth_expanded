#include "file_backend.h"

#include "include/cef_parser.h"

namespace {

std::wstring Widen(const std::string& s) {
  if (s.empty()) return std::wstring();
  int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), n);
  return w;
}

bool FileExists(const std::wstring& p) {
  DWORD a = GetFileAttributesW(p.c_str());
  return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY);
}

bool ReadWholeFile(const std::wstring& p, std::string* out) {
  HANDLE h = CreateFileW(p.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                         OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  LARGE_INTEGER size;
  bool ok = GetFileSizeEx(h, &size) && size.QuadPart < (1ll << 31);
  if (ok) {
    out->resize(static_cast<size_t>(size.QuadPart));
    DWORD got = 0;
    ok = out->empty() || (ReadFile(h, out->data(), static_cast<DWORD>(out->size()), &got, nullptr) &&
                          got == out->size());
  }
  CloseHandle(h);
  return ok;
}

const char* MimeFor(const std::string& path) {
  size_t dot = path.rfind('.');
  std::string ext = dot == std::string::npos ? "" : AsciiLower(path.substr(dot + 1));
  // Same table as the engine (stonehearthd.dll strings near "unrecognized mime type"),
  // plus a few types it lacks.
  if (ext == "htm" || ext == "html") return "text/html";
  if (ext == "css" || ext == "less") return "text/css";
  if (ext == "js") return "application/x-javascript";
  if (ext == "json") return "application/json";
  if (ext == "txt") return "text/plain";
  if (ext == "jpg" || ext == "jpeg") return "image/jpeg";
  if (ext == "png") return "image/png";
  if (ext == "gif") return "image/gif";
  if (ext == "woff") return "application/font-woff";
  if (ext == "cur" || ext == "ico") return "image/vnd.microsoft.icon";
  if (ext == "svg") return "image/svg+xml";
  if (ext == "ttf") return "font/ttf";
  if (ext == "otf") return "font/otf";
  if (ext == "woff2") return "font/woff2";
  if (ext == "ogg") return "audio/ogg";
  if (ext == "mp3") return "audio/mpeg";
  if (ext == "wav") return "audio/wav";
  return "application/octet-stream";
}

// file(ui/x.js) -> /<mod>/ui/x.js ; anything else unchanged.
bool ResolveFileRef(const std::string& mod, const std::string& s, std::string* out) {
  if (s.size() < 6 || s.compare(0, 5, "file(") != 0 || s.back() != ')') return false;
  std::string inner = s.substr(5, s.size() - 6);
  while (!inner.empty() && inner[0] == '/') inner.erase(0, 1);
  *out = "/" + mod + "/" + inner;
  return true;
}

// In place. Containers returned by Get{Dictionary,List} reference the parent's
// data, so only string leaves need Set*(); never SetValue() a container back
// into its own parent (that deep-copies, quadratic on the 400 KB manifest).
void ResolveFileRefsList(const std::string& mod, CefRefPtr<CefListValue> l);
void ResolveFileRefsDict(const std::string& mod, CefRefPtr<CefDictionaryValue> d) {
  CefDictionaryValue::KeyList keys;
  d->GetKeys(keys);
  for (const auto& k : keys) {
    switch (d->GetType(k)) {
      case VTYPE_STRING: {
        std::string r;
        if (ResolveFileRef(mod, d->GetString(k).ToString(), &r)) d->SetString(k, r);
        break;
      }
      case VTYPE_DICTIONARY:
        ResolveFileRefsDict(mod, d->GetDictionary(k));
        break;
      case VTYPE_LIST:
        ResolveFileRefsList(mod, d->GetList(k));
        break;
      default:
        break;
    }
  }
}
void ResolveFileRefsList(const std::string& mod, CefRefPtr<CefListValue> l) {
  for (size_t i = 0; i < l->GetSize(); i++) {
    switch (l->GetType(i)) {
      case VTYPE_STRING: {
        std::string r;
        if (ResolveFileRef(mod, l->GetString(i).ToString(), &r)) l->SetString(i, r);
        break;
      }
      case VTYPE_DICTIONARY:
        ResolveFileRefsDict(mod, l->GetDictionary(i));
        break;
      case VTYPE_LIST:
        ResolveFileRefsList(mod, l->GetList(i));
        break;
      default:
        break;
    }
  }
}

std::string ToJson(CefRefPtr<CefValue> v) {
  if (!v) return "null";
  return CefWriteJSON(v, JSON_WRITER_DEFAULT).ToString();
}

}  // namespace

bool FileBackend::Init(const Options& opt, std::string* err) {
  opt_ = opt;
  for (const std::string& name : opt.mods) {
    ModSource src;
    src.name = AsciiLower(name);
    const std::wstring wname = Widen(name);
    std::vector<std::wstring> folders = {opt.game_dir + L"\\mods"};
    folders.insert(folders.end(), opt.extra_mod_dirs.begin(), opt.extra_mod_dirs.end());
    // <dir>\<name>.smod, or (Steam workshop layout) <dir>\<id>\<name>.smod
    std::wstring smod;
    for (const std::wstring& f : folders) {
      if (FileExists(f + L"\\" + wname + L".smod")) {
        smod = f + L"\\" + wname + L".smod";
        break;
      }
    }
    for (size_t i = 0; smod.empty() && i < folders.size(); i++) {
      WIN32_FIND_DATAW fd;
      HANDLE fh = FindFirstFileW((folders[i] + L"\\*").c_str(), &fd);
      if (fh == INVALID_HANDLE_VALUE) continue;
      do {
        if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) && fd.cFileName[0] != L'.') {
          std::wstring cand = folders[i] + L"\\" + fd.cFileName + L"\\" + wname + L".smod";
          if (FileExists(cand)) {
            smod = cand;
            break;
          }
        }
      } while (FindNextFileW(fh, &fd));
      FindClose(fh);
    }
    if (!smod.empty()) {
      src.zip = std::make_unique<ZipArchive>();
      std::string zerr;
      if (!src.zip->Open(smod, &zerr)) {
        *err = "cannot open " + name + ".smod: " + zerr;
        return false;
      }
      LogLine("[files] mod %s: smod, %zu entries", name.c_str(), src.zip->entry_count());
    } else {
      for (const std::wstring& f : folders) {
        if (FileExists(f + L"\\" + wname + L"\\manifest.json")) {
          src.folder = f;
          break;
        }
      }
      if (src.folder.empty()) {
        LogLine("[files] mod %s: NOT FOUND, skipped", name.c_str());
        continue;
      }
      LogLine("[files] mod %s: folder %ls", name.c_str(), src.folder.c_str());
    }
    sources_.push_back(std::move(src));
  }

  // Mock answers.
  if (!opt.mock_file.empty()) {
    std::string text;
    if (!ReadWholeFile(opt.mock_file, &text)) {
      *err = "cannot read mock file";
      return false;
    }
    CefString perr;
    CefRefPtr<CefValue> v = CefParseJSONAndReturnError(text, JSON_PARSER_ALLOW_TRAILING_COMMAS, perr);
    if (!v || v->GetType() != VTYPE_DICTIONARY) {
      *err = "mock file is not a JSON object: " + perr.ToString();
      return false;
    }
    mock_ = v->GetDictionary()->Copy(false);  // own copy: v (the owner) dies at scope end
  } else {
    mock_ = CefDictionaryValue::Create();
  }

  manifests_json_ = BuildManifests();
  thread_ = std::thread([this] { Worker(); });
  LogLine("[files] backend ready");
  return true;
}

void FileBackend::Shutdown() {
  {
    std::lock_guard<std::mutex> l(mu_);
    if (stop_) return;
    stop_ = true;
  }
  cv_.notify_all();
  if (thread_.joinable()) thread_.join();
  // Answer whatever is still waiting so CEF can release the handlers.
  for (auto& p : polls_) p.done(UiResponse{200, "application/json", "[]", {}});
  polls_.clear();
}

std::string FileBackend::BuildManifests() {
  // The engine answers radiant:get_loaded_manifests with every loaded mod's
  // manifest; the UI reads ui.js / ui.less / ui.html (file() refs resolved to
  // /<mod>/... urls), info.name and default_locale.
  CefRefPtr<CefDictionaryValue> all = CefDictionaryValue::Create();
  for (const ModSource& src : sources_) {
    std::string text;
    if (!ReadModFile(src.name + "/manifest.json", &text)) continue;
    CefString perr;
    CefRefPtr<CefValue> v =
        CefParseJSONAndReturnError(text, JSON_PARSER_ALLOW_TRAILING_COMMAS, perr);
    if (!v || v->GetType() != VTYPE_DICTIONARY) {
      LogLine("[files] manifest of %s does not parse: %s", src.name.c_str(), perr.ToString().c_str());
      continue;
    }
    ResolveFileRefsDict(src.name, v->GetDictionary());
    // Overrides: "stonehearth/ui/x.js": "/ace/ui/y.js" (already resolved above).
    CefRefPtr<CefDictionaryValue> ov = v->GetDictionary()->GetDictionary("overrides");
    if (ov) {
      CefDictionaryValue::KeyList keys;
      ov->GetKeys(keys);
      for (const auto& k : keys) {
        if (ov->GetType(k) != VTYPE_STRING) continue;
        std::string from = k.ToString(), to = ov->GetString(k).ToString();
        while (!from.empty() && from[0] == '/') from.erase(0, 1);
        while (!to.empty() && to[0] == '/') to.erase(0, 1);
        overrides_[AsciiLower(from)] = to;
      }
    }
    // Aliases: "data:resource_constants": "/stonehearth/data/..." -> trace uri "stonehearth:data:..."
    CefRefPtr<CefDictionaryValue> al = v->GetDictionary()->GetDictionary("aliases");
    if (al) {
      CefDictionaryValue::KeyList keys;
      al->GetKeys(keys);
      for (const auto& k : keys) {
        if (al->GetType(k) != VTYPE_STRING) continue;
        std::string to = al->GetString(k).ToString();
        while (!to.empty() && to[0] == '/') to.erase(0, 1);
        aliases_[src.name + ":" + k.ToString()] = to;
      }
    }
    all->SetDictionary(src.name, v->GetDictionary()->Copy(false));  // never hand over data v owns
  }
  CefRefPtr<CefValue> root = CefValue::Create();
  root->SetDictionary(all);
  std::string json = ToJson(root);
  LogLine("[files] manifests: %zu mods, %zu bytes JSON, %zu overrides", sources_.size(), json.size(),
          overrides_.size());
  return json;
}

bool FileBackend::ReadAliasJson(const std::string& uri, std::string* out) {
  // What the engine sends for a trace on a data alias: the aliased JSON file.
  auto it = aliases_.find(uri);
  if (it == aliases_.end()) return false;
  std::string path = it->second;
  if (!ReadModFile(path, out)) {
    // folder alias: <dir>/<dirname>.json
    const size_t slash = path.find_last_of('/');
    if (!ReadModFile(path + "/" + path.substr(slash + 1) + ".json", out)) return false;
  }
  return CefParseJSON(*out, JSON_PARSER_ALLOW_TRAILING_COMMAS) != nullptr;
}

bool FileBackend::ReadModFile(const std::string& mod_path, std::string* out) {
  if (mod_path.find("..") != std::string::npos) return false;
  size_t slash = mod_path.find('/');
  if (slash == std::string::npos) return false;
  const std::string mod = AsciiLower(mod_path.substr(0, slash));
  for (const ModSource& src : sources_) {
    if (src.name != mod) continue;
    if (src.zip) return src.zip->Read(mod_path, out);
    std::wstring p = src.folder + L"\\" + Widen(mod_path);
    for (wchar_t& c : p)
      if (c == L'/') c = L'\\';
    return ReadWholeFile(p, out);
  }
  return false;
}

void FileBackend::ServeFile(const UiRequest& req, UiResponse* resp) {
  std::string p = req.path;
  while (!p.empty() && p[0] == '/') p.erase(0, 1);
  auto ov = overrides_.find(AsciiLower(p));
  if (ov != overrides_.end()) p = ov->second;
  if (ReadModFile(p, &resp->body)) {
    resp->status = 200;
    resp->mime = MimeFor(p);
  } else {
    resp->status = 404;
    resp->mime = "text/html";
    resp->body.clear();
    LogLine("[files] 404 %s", req.path.c_str());
  }
}

std::string FileBackend::QueryParam(const std::string& query, const char* key) {
  const std::string k = std::string(key) + "=";
  size_t pos = 0;
  while (pos <= query.size()) {
    size_t amp = query.find('&', pos);
    if (amp == std::string::npos) amp = query.size();
    if (query.compare(pos, k.size(), k) == 0) {
      std::string raw = query.substr(pos + k.size(), amp - pos - k.size());
      return CefURIDecode(raw, true,
                          static_cast<cef_uri_unescape_rule_t>(
                              UU_SPACES | UU_PATH_SEPARATORS |
                              UU_URL_SPECIAL_CHARS_EXCEPT_PATH_SEPARATORS))
          .ToString();
    }
    pos = amp + 1;
  }
  return std::string();
}

std::string FileBackend::FirstStringArg(const std::string& json_array) {
  CefRefPtr<CefValue> v = CefParseJSON(json_array, JSON_PARSER_RFC);
  if (!v || v->GetType() != VTYPE_LIST) return std::string();
  CefRefPtr<CefListValue> l = v->GetList();
  if (l->GetSize() == 0 || l->GetType(0) != VTYPE_STRING) return std::string();
  return l->GetString(0).ToString();
}

void FileBackend::HandleRequest(UiRequest&& req, UiResponder done) {
  {
    std::lock_guard<std::mutex> l(mu_);
    if (stop_) {
      done(UiResponse{503, "text/plain", "shutting down", {}});
      return;
    }
    jobs_.push_back(Job{std::move(req), std::move(done)});
  }
  cv_.notify_one();
}

void FileBackend::Worker() {
  std::unique_lock<std::mutex> l(mu_);
  while (!stop_) {
    // Expire idle long-polls with an empty batch, like an engine with no events.
    auto now = std::chrono::steady_clock::now();
    std::vector<UiResponder> expired;
    for (size_t i = 0; i < polls_.size();) {
      if (polls_[i].deadline <= now) {
        expired.push_back(std::move(polls_[i].done));
        polls_.erase(polls_.begin() + i);
      } else {
        i++;
      }
    }
    if (!expired.empty()) {
      l.unlock();
      for (auto& d : expired) d(UiResponse{200, "application/json", "[]", {}});
      l.lock();
      continue;
    }
    if (!jobs_.empty()) {
      Job job = std::move(jobs_.front());
      jobs_.pop_front();
      l.unlock();
      Process(job);
      l.lock();
      continue;
    }
    FlushEvents();
    if (polls_.empty()) {
      cv_.wait(l);
    } else {
      auto next = polls_.front().deadline;
      for (const auto& p : polls_) next = (std::min)(next, p.deadline);
      for (const auto& e : events_) next = (std::min)(next, e.first);
      cv_.wait_until(l, next);
    }
  }
}

void FileBackend::Process(Job& job) {
  if (AsciiLower(job.req.host) != "radiant") {
    LogLine("[files] blocked %s", job.req.url.c_str());
    job.done(UiResponse{404, "text/html", "", {}});
    return;
  }
  if (job.req.path == "/r/call/" || job.req.path == "/r/call") {
    HandleCall(job);
    return;
  }
  if (job.req.path == "/stonehearth_expanded/status" && mock_->HasKey("stonehearth_expanded_status")) {  // Settings page bars (preview)
    job.done(UiResponse{200, "application/json", ToJson(mock_->GetValue("stonehearth_expanded_status")), {}});
    return;
  }
  UiResponse resp;
  if (job.req.path.compare(0, 3, "/r/") == 0) {
    resp.status = 404;
    LogLine("[files] no game for %s", job.req.url.c_str());
  } else {
    ServeFile(job.req, &resp);
  }
  job.done(std::move(resp));
}

void FileBackend::FlushEvents() {
  // mu_ held. Deliver all events that are due to the oldest waiting poll.
  if (events_.empty() || polls_.empty()) return;
  const auto now = std::chrono::steady_clock::now();
  std::string body = "[";
  size_t sent = 0;
  for (size_t i = 0; i < events_.size();) {
    if (events_[i].first > now) {
      i++;
      continue;
    }
    if (sent++) body += ",";
    body += events_[i].second;
    events_.erase(events_.begin() + i);
  }
  body += "]";
  if (!sent) return;
  UiResponder d = std::move(polls_.front().done);
  polls_.erase(polls_.begin());
  // Responders only post to CEF; safe to call with mu_ held.
  d(UiResponse{200, "application/json", std::move(body), {}});
}

void FileBackend::HandleCall(Job& job) {
  const std::string fn = QueryParam(job.req.query, "fn");
  const std::string obj = QueryParam(job.req.query, "obj");
  auto reply = [&job](std::string json) {
    job.done(UiResponse{200, "application/json", std::move(json), {}});
  };

  if (fn == "radiant:get_events") {
    std::lock_guard<std::mutex> l(mu_);
    polls_.push_back(PendingPoll{std::move(job.done), std::chrono::steady_clock::now() +
                                                          std::chrono::milliseconds(opt_.poll_hold_ms)});
    FlushEvents();
    return;
  }

  // Exact canned answers win over the built-in ones.
  CefRefPtr<CefDictionaryValue> calls = mock_->GetDictionary("calls");
  CefRefPtr<CefDictionaryValue> obj_calls = mock_->GetDictionary("obj_calls");
  const std::string key = obj.empty() ? fn : obj + " " + fn;
  CefRefPtr<CefDictionaryValue> table = obj.empty() ? calls : obj_calls;
  // "fn [args]" (exact JSON args as the page sent them) first, then "fn".
  const std::string key_args = key + " " + job.req.body;
  if (table && (table->HasKey(key_args) || table->HasKey(key))) {
    reply(ToJson(table->GetValue(table->HasKey(key_args) ? key_args : key)));
    return;
  }

  if (obj.empty() && (fn == "radiant:get_modules" || fn == "radiant:get_loaded_manifests")) {
    reply(manifests_json_);
    return;
  }
  if (obj.empty() && fn == "radiant:get_config") {
    const std::string k = FirstStringArg(job.req.body);
    CefRefPtr<CefDictionaryValue> cfg = mock_->GetDictionary("config");
    CefRefPtr<CefValue> v = (cfg && cfg->HasKey(k)) ? cfg->GetValue(k) : CefValue::Create();
    CefRefPtr<CefDictionaryValue> d = CefDictionaryValue::Create();
    d->SetValue(k, v);
    CefRefPtr<CefValue> r = CefValue::Create();
    r->SetDictionary(d);
    reply(ToJson(r));
    return;
  }
  if (obj.empty() && fn == "radiant:install_traces") {
    CefRefPtr<CefValue> v = CefParseJSON(job.req.body, JSON_PARSER_RFC);
    CefRefPtr<CefDictionaryValue> ids = CefDictionaryValue::Create();
    CefRefPtr<CefDictionaryValue> traces = mock_->GetDictionary("traces");
    std::lock_guard<std::mutex> l(mu_);
    if (v && v->GetType() == VTYPE_LIST) {
      CefRefPtr<CefListValue> uris = v->GetList();
      for (size_t i = 0; i < uris->GetSize(); i++) {
        const std::string uri = uris->GetString(i).ToString();
        const int id = next_call_id_++;
        ids->SetInt(uri, id);
        std::string alias_json;
        if (traces && traces->HasKey(uri)) {
          events_.emplace_back(std::chrono::steady_clock::now() + std::chrono::milliseconds(50),
                               "{\"type\":\"radiant_call_progress\",\"data\":{\"call_id\":" +
                            std::to_string(id) + ",\"data\":" + ToJson(traces->GetValue(uri)) + "}}");
        } else if (ReadAliasJson(uri, &alias_json)) {
          events_.emplace_back(std::chrono::steady_clock::now() + std::chrono::milliseconds(50),
                               "{\"type\":\"radiant_call_progress\",\"data\":{\"call_id\":" +
                            std::to_string(id) + ",\"data\":" + alias_json + "}}");
        } else {
          LogLine("[mock] trace without data: %s", uri.c_str());
        }
      }
    }
    CefRefPtr<CefValue> r = CefValue::Create();
    r->SetDictionary(ids);
    reply(ToJson(r));
    FlushEvents();
    return;
  }
  if (obj.empty() && (fn == "radiant:remove_trace" || fn == "radiant:browser_log" ||
                      fn == "radiant:report_ui_error")) {
    if (fn != "radiant:remove_trace") LogLine("[ui] %s %s", fn.c_str(), job.req.body.c_str());
    reply("true");
    return;
  }

  // Unknown: behave like a server call whose result never arrives.
  int id;
  {
    std::lock_guard<std::mutex> l(mu_);
    id = next_call_id_++;
  }
  LogLine("[mock] unanswered call %s%s%s args=%.200s", obj.c_str(), obj.empty() ? "" : " ", fn.c_str(),
          job.req.body.c_str());
  reply("{\"type\":\"radiant_call_deferred\",\"call_id\":" + std::to_string(id) + "}");
}
