// ShUiHost: CEF app + client. One windowless (OSR) browser; every request goes
// to a Backend; paints and cursor changes go to a FrameSink.
#pragma once
#include <mutex>
#include <string>
#include <vector>

#include "include/cef_app.h"
#include "include/cef_client.h"
#include "include/cef_resource_handler.h"
#include "include/cef_resource_request_handler.h"
#include "ui_types.h"

// Where frames go: the preview window (standalone) or shared memory (game).
class FrameSink {
 public:
  virtual ~FrameSink() = default;
  virtual void GetViewSize(int* w, int* h) = 0;
  virtual void OnBrowserCreated(CefRefPtr<CefBrowser> browser) = 0;
  virtual void OnBrowserClosed() = 0;
  virtual void OnPaint(CefRenderHandler::PaintElementType type, const CefRenderHandler::RectList& dirty,
                       const void* buffer, int width, int height) = 0;
  // GPU mode (CefWindowInfo::shared_texture_enabled): the frame is a D3D11 shared texture, valid only
  // during this call.
  virtual void OnAcceleratedPaint(CefRenderHandler::PaintElementType type, const CefRenderHandler::RectList& dirty,
                                  const CefAcceleratedPaintInfo& info) {}
  virtual void OnPopupShow(bool show) = 0;
  virtual void OnPopupSize(const CefRect& rect) = 0;
  // |info|: the image of a CSS cursor (url(...cur)) when type == CT_CUSTOM, else null.
  virtual void OnCursor(CefCursorHandle cursor, cef_cursor_type_t type, const CefCursorInfo* info) = 0;
  // Main frame committed a new page. Zoom is per site in Chromium 156, so zoom-to-fit is re-applied here.
  virtual void OnMainFrameLoadStart() {}
  // Main frame finished a load (ok: http status) or failed (net error); not for a load replaced by the next one.
  virtual void OnMainFrameLoaded(bool ok, int code, const std::string& url) {}
  // The page process crashed again after the host's reloads ran out: nothing is shown from now on.
  virtual void OnRendererGaveUp(int crashes) {}
};

struct HostSwitches {
  std::vector<std::string> flags;                               // --name
  std::vector<std::pair<std::string, std::string>> values;      // --name=value
};

class HostApp : public CefApp, public CefBrowserProcessHandler, public CefRenderProcessHandler {
 public:
  explicit HostApp(HostSwitches sw) : sw_(std::move(sw)) {}
  CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override { return this; }
  CefRefPtr<CefRenderProcessHandler> GetRenderProcessHandler() override { return this; }
  // Renderer process: Chromium-156-only compatibility shims, run before the page's own scripts.
  void OnContextCreated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                        CefRefPtr<CefV8Context> context) override;
  void OnBeforeCommandLineProcessing(const CefString& process_type,
                                     CefRefPtr<CefCommandLine> command_line) override;

 private:
  HostSwitches sw_;
  IMPLEMENT_REFCOUNTING(HostApp);
};

// One resource handler per request; answer comes from the Backend (async).
class RadiantResourceHandler : public CefResourceHandler {
 public:
  explicit RadiantResourceHandler(Backend* backend) : backend_(backend) {}
  bool Open(CefRefPtr<CefRequest> request, bool& handle_request, CefRefPtr<CefCallback> callback) override;
  void GetResponseHeaders(CefRefPtr<CefResponse> response, int64_t& response_length,
                          CefString& redirect_url) override;
  bool Read(void* data_out, int bytes_to_read, int& bytes_read,
            CefRefPtr<CefResourceReadCallback> callback) override;
  void Cancel() override;

 private:
  Backend* backend_;
  std::mutex mu_;
  bool in_open_ = false;
  bool ready_ = false;
  bool canceled_ = false;
  UiResponse resp_;
  size_t offset_ = 0;
  IMPLEMENT_REFCOUNTING(RadiantResourceHandler);
};

class HostClient : public CefClient,
                   public CefLifeSpanHandler,
                   public CefRenderHandler,
                   public CefDisplayHandler,
                   public CefLoadHandler,
                   public CefRequestHandler,
                   public CefResourceRequestHandler {
 public:
  HostClient(Backend* backend, FrameSink* sink) : backend_(backend), sink_(sink) {}

  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefRenderHandler> GetRenderHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

  // CefLifeSpanHandler
  // window.open / target=_blank / a form with a target: cancelled (the game's UI is one page; see host_client.cpp).
  bool OnBeforePopup(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int popup_id, const CefString& target_url,
                     const CefString& target_frame_name, CefLifeSpanHandler::WindowOpenDisposition target_disposition, bool user_gesture,
                     const CefPopupFeatures& popupFeatures, CefWindowInfo& windowInfo, CefRefPtr<CefClient>& client,
                     CefBrowserSettings& settings, CefRefPtr<CefDictionaryValue>& extra_info,
                     bool* no_javascript_access) override;
  void OnAfterCreated(CefRefPtr<CefBrowser> browser) override;
  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override;

  // CefRenderHandler
  void GetViewRect(CefRefPtr<CefBrowser> browser, CefRect& rect) override;
  void OnPaint(CefRefPtr<CefBrowser> browser, PaintElementType type, const RectList& dirty_rects,
               const void* buffer, int width, int height) override;
  void OnAcceleratedPaint(CefRefPtr<CefBrowser> browser, PaintElementType type, const RectList& dirty_rects,
                          const CefAcceleratedPaintInfo& info) override {
    if (!Mine(browser)) return;
    paints_++;
    sink_->OnAcceleratedPaint(type, dirty_rects, info);
  }
  void OnPopupShow(CefRefPtr<CefBrowser> browser, bool show) override {
    if (Mine(browser)) sink_->OnPopupShow(show);
  }
  void OnPopupSize(CefRefPtr<CefBrowser> browser, const CefRect& rect) override {
    if (Mine(browser)) sink_->OnPopupSize(rect);
  }

  // CefDisplayHandler
  bool OnCursorChange(CefRefPtr<CefBrowser> browser, CefCursorHandle cursor, cef_cursor_type_t type,
                      const CefCursorInfo& custom_cursor_info) override;
  bool OnConsoleMessage(CefRefPtr<CefBrowser> browser, cef_log_severity_t level, const CefString& message,
                        const CefString& source, int line) override;

  // CefLoadHandler
  void OnLoadStart(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, TransitionType transition_type) override {
    if (Mine(browser) && frame->IsMain()) sink_->OnMainFrameLoadStart();
  }
  void OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int http_status_code) override;
  void OnLoadError(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, ErrorCode error_code,
                   const CefString& error_text, const CefString& failed_url) override;

  // CefRequestHandler
  CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(
      CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request,
      bool is_navigation, bool is_download, const CefString& request_initiator,
      bool& disable_default_handling) override;
  // A link clicked "to open elsewhere" (middle click, Ctrl / Shift + click on the game's <a href="#"> buttons) is
  // cancelled: without this CEF loads it in this browser, i.e. the whole UI restarts. See host_client.cpp.
  bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString& target_url,
                        CefRequestHandler::WindowOpenDisposition target_disposition, bool user_gesture) override;
  void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser, TerminationStatus status, int error_code,
                                 const CefString& error_string) override;

  // CefResourceRequestHandler
  CefRefPtr<CefResourceHandler> GetResourceHandler(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                                                   CefRefPtr<CefRequest> request) override;

 private:
  // The one browser this host made (the first one created). Anything else (a popup that got through anyway) never
  // reaches the sink: it must not take over the frames, the input or the host's lifetime (pre-beta review item 5).
  bool Mine(const CefRefPtr<CefBrowser>& b) const { return b && browser_id_ != 0 && b->GetIdentifier() == browser_id_; }

  Backend* backend_;
  FrameSink* sink_;
  int browser_id_ = 0;  // UI thread
  int paints_ = 0;
  int renderer_reloads_ = 0;
  int blocked_tab_opens_ = 0;
  int blocked_popups_ = 0;
  IMPLEMENT_REFCOUNTING(HostClient);
};
