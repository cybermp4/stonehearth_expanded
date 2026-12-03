// ShUiHost: shared request/response types between the CEF side and a backend.
// A backend answers http://radiant/... requests. In the standalone harness it is
// FileBackend (game files + mock calls); in the game it will be the pipe to the
// engine's own request callback (IBrowser::Request + rpc::HttpDeferred).
#pragma once
#include <functional>
#include <string>
#include <utility>
#include <vector>

struct UiRequest {
  std::string method;  // "GET", "POST"
  std::string url;     // full url as the page sent it
  std::string host;    // "radiant"
  std::string path;    // percent-decoded path, e.g. /stonehearth/ui/root/index.html
  std::string query;   // raw query string (no '?'), still encoded
  std::string body;    // POST body bytes (radiant calls send a JSON array)
};

struct UiResponse {
  int status = 200;
  std::string mime = "text/html";
  std::string body;
  std::vector<std::pair<std::string, std::string>> headers;
};

// Called exactly once, from any thread.
using UiResponder = std::function<void(UiResponse&&)>;

class Backend {
 public:
  virtual ~Backend() = default;
  virtual void HandleRequest(UiRequest&& req, UiResponder done) = 0;
  virtual void Shutdown() {}
};

// Logging (log.cpp): one line per call, to the log file and the debugger.
void LogLine(const char* fmt, ...);
