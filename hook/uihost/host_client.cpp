#include "host_client.h"

#include <cctype>

#include "include/cef_parser.h"
#include "include/wrapper/cef_helpers.h"

// ---------------------------------------------------------------------------
void HostApp::OnBeforeCommandLineProcessing(const CefString& process_type,
                                            CefRefPtr<CefCommandLine> command_line) {
  if (!process_type.empty()) return;  // browser process only; children inherit what they need
  for (const auto& f : sw_.flags) command_line->AppendSwitch(f);
  for (const auto& kv : sw_.values) command_line->AppendSwitchWithValue(kv.first, kv.second);
}

// Chromium (since Chrome 75) replaces a custom CSS cursor of 32 px or more with the default arrow wherever the
// image would cross the edge of the page; Chrome 54 never did. Stonehearth's own cursors (arrow.cur,
// Finalhand.cur) are 32x32, so on the bottom dock the Windows arrow showed instead (measured: any custom cursor
// whose image would cross the edge falls back). Declaring each url() cursor as a 32x image (image-set) makes it
// 1x1 for that check, so it never trips; the game builds the cursor from the original
// 32x32 pixels anyway (pipe_bridge.cpp), so it looks exactly as before. Applied to every <style> the page
// adds or changes (the UI compiles its .less files into one <style>). Inline element.style cursors are not touched.
static const char kCursorShim[] = R"JS((function () {
  if (window.__shuihostCursorShim) return;
  window.__shuihostCursorShim = true;
  var re = /cursor\s*:\s*url\(\s*(['"]?)([^'")]+)\1\s*\)/gi;
  function fix(text) { return text.replace(re, 'cursor: image-set(url("$2") 32x)'); }
  // Idempotent: a rewritten sheet no longer matches |re|, so patching it again changes nothing (no loop).
  function patch(el) {
    if (!el || el.tagName !== 'STYLE') return;
    var t = el.textContent;
    if (!t || t.indexOf('cursor') < 0) return;
    var f = fix(t);
    if (f !== t) el.textContent = f;
  }
  new MutationObserver(function (ms) {
    for (var i = 0; i < ms.length; i++) {
      var m = ms[i];
      patch(m.target.nodeType === 3 ? m.target.parentNode : m.target);  // text of an existing <style> changed
      for (var j = 0; j < m.addedNodes.length; j++) {
        var n = m.addedNodes[j];
        if (n.nodeType !== 1) continue;
        patch(n);
        if (n.querySelectorAll) { var s = n.querySelectorAll('style'); for (var k = 0; k < s.length; k++) patch(s[k]); }
      }
    }
  }).observe(document, {childList: true, subtree: true, characterData: true});
})();)JS";

void HostApp::OnContextCreated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                               CefRefPtr<CefV8Context> context) {
  frame->ExecuteJavaScript(kCursorShim, "shuihost://cursor-shim", 0);
}

// ---------------------------------------------------------------------------
// Events of a cancelled radiant:get_events poll. The game hands ALL queued events (call results, first trace states)
// to whichever poll it answers next (docs\ui_event_queue_fix_spec.md, "Drain"). If CEF has already cancelled that
// request - jQuery's 60 s timeout while the game's client thread was busy loading, or the page being reloaded - the
// events were dropped here, and UI startup calls waiting for them never finished: the "black screen, music plays,
// F5 fixes it" bug. Now they are kept and put in front of the next poll's answer (a reloaded page ignores the old
// page's call ids, as it always did).
namespace {
std::mutex g_carry_mu;
std::string g_carry;  // event objects, comma-separated, without the enclosing [ ]

bool IsEventsPoll(const UiRequest& r) {
  return (r.path == "/r/call/" || r.path == "/r/call") && r.query.find("fn=radiant:get_events") != std::string::npos;
}

// The inner part of a JSON array body "[ ... ]"; empty for an empty array or a body that is not an array.
std::string ArrayInner(const std::string& body) {
  const size_t a = body.find('['), b = body.rfind(']');
  if (a == std::string::npos || b == std::string::npos || b <= a) return std::string();
  size_t s = a + 1, e = b;
  while (s < e && isspace(static_cast<unsigned char>(body[s]))) s++;
  while (e > s && isspace(static_cast<unsigned char>(body[e - 1]))) e--;
  return body.substr(s, e - s);
}

void KeepEvents(const UiResponse& resp) {
  if (resp.status != 200) return;
  const std::string inner = ArrayInner(resp.body);
  if (inner.empty()) return;
  std::lock_guard<std::mutex> l(g_carry_mu);
  if (g_carry.size() + inner.size() > (size_t{64} << 20)) {
    LogLine("[host] events of a cancelled poll dropped (%zu bytes; %zu already kept)", inner.size(), g_carry.size());
    return;
  }
  if (!g_carry.empty()) g_carry += ',';
  g_carry += inner;
  LogLine("[host] kept %zu bytes of events from a cancelled poll", inner.size());
}

void PrependKeptEvents(UiResponse* resp) {
  if (resp->status != 200) return;
  std::string carry;
  {
    std::lock_guard<std::mutex> l(g_carry_mu);
    if (g_carry.empty()) return;
    carry.swap(g_carry);
  }
  const std::string inner = ArrayInner(resp->body);
  resp->body = "[" + carry + (inner.empty() ? std::string() : "," + inner) + "]";
  LogLine("[host] delivered %zu bytes of events kept from a cancelled poll", carry.size());
}
}  // namespace

// ---------------------------------------------------------------------------
bool RadiantResourceHandler::Open(CefRefPtr<CefRequest> request, bool& handle_request,
                                  CefRefPtr<CefCallback> callback) {
  UiRequest r;
  r.method = request->GetMethod().ToString();
  r.url = request->GetURL().ToString();
  CefURLParts parts;
  if (CefParseURL(request->GetURL(), parts)) {
    r.host = CefString(&parts.host).ToString();
    r.path = CefURIDecode(CefString(&parts.path), true,
                          static_cast<cef_uri_unescape_rule_t>(UU_SPACES |
                                                               UU_URL_SPECIAL_CHARS_EXCEPT_PATH_SEPARATORS))
                 .ToString();
    r.query = CefString(&parts.query).ToString();
  }
  if (CefRefPtr<CefPostData> post = request->GetPostData()) {
    CefPostData::ElementVector elems;
    post->GetElements(elems);
    for (auto& e : elems) {
      if (e->GetType() != PDE_TYPE_BYTES) continue;
      const size_t n = e->GetBytesCount();
      const size_t old = r.body.size();
      r.body.resize(old + n);
      e->GetBytes(n, r.body.data() + old);
    }
  }

  {
    std::lock_guard<std::mutex> l(mu_);
    in_open_ = true;
  }
  CefRefPtr<RadiantResourceHandler> self(this);
  const bool events_poll = IsEventsPoll(r);
  backend_->HandleRequest(std::move(r), [self, callback, events_poll](UiResponse&& resp) {
    bool continue_now;
    {
      std::lock_guard<std::mutex> l(self->mu_);
      if (events_poll) {  // see KeepEvents: no event may be lost with a cancelled poll
        if (self->canceled_) {
          KeepEvents(resp);
          return;
        }
        PrependKeptEvents(&resp);
      }
      self->resp_ = std::move(resp);
      self->ready_ = true;
      continue_now = !self->in_open_ && !self->canceled_;
    }
    if (continue_now) callback->Continue();
  });
  std::lock_guard<std::mutex> l(mu_);
  in_open_ = false;
  handle_request = ready_;  // answered synchronously -> no callback needed
  return true;
}

void RadiantResourceHandler::GetResponseHeaders(CefRefPtr<CefResponse> response, int64_t& response_length,
                                                CefString& redirect_url) {
  std::lock_guard<std::mutex> l(mu_);
  response->SetStatus(resp_.status);
  response->SetStatusText(resp_.status == 200 ? "OK" : resp_.status == 404 ? "Not Found" : "Error");
  response->SetMimeType(resp_.mime);
  if (!resp_.headers.empty()) {
    CefResponse::HeaderMap hm;
    for (const auto& kv : resp_.headers) hm.insert(std::make_pair(kv.first, kv.second));
    response->SetHeaderMap(hm);
  }
  response_length = static_cast<int64_t>(resp_.body.size());
}

bool RadiantResourceHandler::Read(void* data_out, int bytes_to_read, int& bytes_read,
                                  CefRefPtr<CefResourceReadCallback> callback) {
  std::lock_guard<std::mutex> l(mu_);
  const size_t left = resp_.body.size() - offset_;
  if (left == 0) {
    bytes_read = 0;
    return false;  // done
  }
  const size_t n = left < static_cast<size_t>(bytes_to_read) ? left : static_cast<size_t>(bytes_to_read);
  memcpy(data_out, resp_.body.data() + offset_, n);
  offset_ += n;
  bytes_read = static_cast<int>(n);
  return true;
}

void RadiantResourceHandler::Cancel() {
  std::lock_guard<std::mutex> l(mu_);
  canceled_ = true;
}

// ---------------------------------------------------------------------------
// Pre-beta review item 5: window.open(), <a target="_blank">, a form posting into a new window. Without this CEF made a
// second windowless browser with this client, OnAfterCreated handed it to the sink (frames and input switched to it)
// and closing it quit the whole host (one of the game's 3 restarts used up). The UI is one page and never needs a
// window, so every popup is cancelled; the page that asked keeps running (window.open returns null).
bool HostClient::OnBeforePopup(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int popup_id,
                               const CefString& target_url, const CefString& target_frame_name,
                               CefLifeSpanHandler::WindowOpenDisposition target_disposition, bool user_gesture,
                               const CefPopupFeatures& popupFeatures, CefWindowInfo& windowInfo,
                               CefRefPtr<CefClient>& client, CefBrowserSettings& settings,
                               CefRefPtr<CefDictionaryValue>& extra_info, bool* no_javascript_access) {
  blocked_popups_++;
  LogLine("[host] cancelled a popup window for %s (disposition %d, gesture %d; %d so far): the UI stays as it is",
          target_url.ToString().c_str(), static_cast<int>(target_disposition), user_gesture ? 1 : 0, blocked_popups_);
  return true;
}

void HostClient::OnAfterCreated(CefRefPtr<CefBrowser> browser) {
  CEF_REQUIRE_UI_THREAD();
  if (browser_id_ != 0) {  // a second browser that got past OnBeforePopup: never handed to the sink
    LogLine("[host] extra browser %d created (the UI's is %d): closing it", browser->GetIdentifier(), browser_id_);
    browser->GetHost()->CloseBrowser(true);
    return;
  }
  browser_id_ = browser->GetIdentifier();
  LogLine("[host] browser created");
  sink_->OnBrowserCreated(browser);
}

void HostClient::OnBeforeClose(CefRefPtr<CefBrowser> browser) {
  CEF_REQUIRE_UI_THREAD();
  if (!Mine(browser)) {  // only the UI's own browser ends the host
    LogLine("[host] extra browser %d closed", browser->GetIdentifier());
    return;
  }
  LogLine("[host] browser closed after %d paints", paints_);
  sink_->OnBrowserClosed();
  CefQuitMessageLoop();
}

void HostClient::GetViewRect(CefRefPtr<CefBrowser> browser, CefRect& rect) {
  int w = 0, h = 0;
  sink_->GetViewSize(&w, &h);
  rect = CefRect(0, 0, w > 0 ? w : 1, h > 0 ? h : 1);
}

void HostClient::OnPaint(CefRefPtr<CefBrowser> browser, PaintElementType type, const RectList& dirty_rects,
                         const void* buffer, int width, int height) {
  if (!Mine(browser)) return;
  paints_++;
  sink_->OnPaint(type, dirty_rects, buffer, width, height);
}

bool HostClient::OnCursorChange(CefRefPtr<CefBrowser> browser, CefCursorHandle cursor, cef_cursor_type_t type,
                                const CefCursorInfo& custom_cursor_info) {
  if (Mine(browser)) sink_->OnCursor(cursor, type, type == CT_CUSTOM ? &custom_cursor_info : nullptr);
  return true;
}

bool HostClient::OnConsoleMessage(CefRefPtr<CefBrowser> browser, cef_log_severity_t level,
                                  const CefString& message, const CefString& source, int line) {
  // Same idea as the engine's on_console_message ("console:" lines in the game log).
  std::string src = source.ToString();
  size_t q = src.find("://radiant");
  if (q != std::string::npos) src = src.substr(q + 10);
  LogLine("console(%d): %s (%s:%d)", static_cast<int>(level), message.ToString().c_str(), src.c_str(), line);
  return true;  // don't also print to the CEF log
}

// Main-frame loads go to the game (kLoaded): the first one, the about:blank the browser starts with, tells it that the
// page process runs (pre-beta review item 1).
void HostClient::OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int http_status_code) {
  if (!Mine(browser) || !frame->IsMain()) return;
  const std::string url = frame->GetURL().ToString();
  LogLine("[host] load end %s (%d)", url.c_str(), http_status_code);
  sink_->OnMainFrameLoaded(true, http_status_code, url);
}

void HostClient::OnLoadError(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, ErrorCode error_code,
                             const CefString& error_text, const CefString& failed_url) {
  LogLine("[host] load error %d %s for %s", static_cast<int>(error_code), error_text.ToString().c_str(),
          failed_url.ToString().c_str());
  // ERR_ABORTED: the load was replaced by the next one (e.g. the game's first Navigate over the starting about:blank)
  if (Mine(browser) && frame->IsMain() && error_code != ERR_ABORTED)
    sink_->OnMainFrameLoaded(false, static_cast<int>(error_code), failed_url.ToString());
}

CefRefPtr<CefResourceRequestHandler> HostClient::GetResourceRequestHandler(
    CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request, bool is_navigation,
    bool is_download, const CefString& request_initiator, bool& disable_default_handling) {
  // Like the engine's GetResourceHandler: every http(s) request of the page is
  // answered locally; nothing goes to the network.
  const std::string url = request->GetURL().ToString();
  if (url.compare(0, 7, "http://") == 0 || url.compare(0, 8, "https://") == 0) {
    disable_default_handling = true;
    return this;
  }
  return nullptr;
}

CefRefPtr<CefResourceHandler> HostClient::GetResourceHandler(CefRefPtr<CefBrowser> browser,
                                                             CefRefPtr<CefFrame> frame,
                                                             CefRefPtr<CefRequest> request) {
  return new RadiantResourceHandler(backend_);
}

// Play test 2026-11-22 (row 48): "pressing middle mouse ... restarted the UI". The game's buttons are mostly
// <a href="#"> links with an Ember action (confirm dialogs, unit frame commands, ...). Ember handles only a plain left
// click; a middle click, or Ctrl / Shift + click, is Chromium's "open the link in a new tab / window". CEF asks here
// first, and when the answer is false it loads the link in this browser's top frame: index.html# from scratch, a full
// UI restart while the game keeps running. The built-in Chrome 54 never did that because the engine's OnBeforeBrowse
// (0x180295690) cancels every navigation that is not an explicit LoadURL. The UI never opens anything in a tab or
// window, so every such request is cancelled; the click itself still reaches the page as a normal mouse event.
bool HostClient::OnOpenURLFromTab(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString& target_url,
                                  CefRequestHandler::WindowOpenDisposition target_disposition, bool user_gesture) {
  blocked_tab_opens_++;
  LogLine("[host] cancelled opening %s elsewhere (disposition %d, gesture %d; %d so far): the UI stays as it is",
          target_url.ToString().c_str(), static_cast<int>(target_disposition), user_gesture ? 1 : 0, blocked_tab_opens_);
  return true;
}

void HostClient::OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser, TerminationStatus status,
                                           int error_code, const CefString& error_string) {
  if (!Mine(browser)) return;
  // Chrome 54 died with the game's UI (renderer OOM, docs/ui_leak.md); here the page just comes back.
  const bool reload = renderer_reloads_++ < 3;
  LogLine("[host] RENDERER TERMINATED status=%d code=%d %s -> %s", static_cast<int>(status), error_code,
          error_string.ToString().c_str(), reload ? "reloading the page" : "no reloads left, telling the game");
  if (reload) {
    browser->Reload();
    return;
  }
  // Pre-beta review item 1: before, the host then showed nothing and the game never knew. The game restarts the host
  // (a fresh page process) or, when this happens before the UI ever loaded, falls back to Chrome 54.
  sink_->OnRendererGaveUp(renderer_reloads_);
}
