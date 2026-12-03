// ShUiHost bridge mode (phase 2): the game is the backend and the frame consumer.
// - Backend: every page request becomes a kRequest message; the game answers with kResponse.
// - FrameSink: paints go into the game's shared-memory frame (uiproto::ShmHeader); cursor changes -> kCursor.
// - The pipe reader thread turns game messages (navigate, input, resize, zoom, invalidate, shutdown) into
//   CEF calls on the UI thread.
#pragma once
#include <windows.h>

#include <atomic>
#include <map>
#include <set>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "host_client.h"
#include "input_win.h"
#include "gpu_publisher.h"
#include "ui_protocol.h"

class PipeBridge : public Backend, public FrameSink {
 public:
  PipeBridge() = default;
  ~PipeBridge() override;

  // Connects to the game's pipe and maps the first frame section. Call before CreateBrowser.
  bool Connect(const std::wstring& pipe_name, const std::wstring& shm_name, int width, int height, DWORD parent_pid,
               std::string* err);
  void Start();  // reader + parent-watch threads
  void Shutdown() override;

  // Backend
  void HandleRequest(UiRequest&& req, UiResponder done) override;

  // FrameSink (UI thread)
  void GetViewSize(int* w, int* h) override;
  void OnBrowserCreated(CefRefPtr<CefBrowser> browser) override;
  void OnBrowserClosed() override;
  void OnPaint(CefRenderHandler::PaintElementType type, const CefRenderHandler::RectList& dirty,
               const void* buffer, int width, int height) override;
  void OnAcceleratedPaint(CefRenderHandler::PaintElementType type, const CefRenderHandler::RectList& dirty,
                          const CefAcceleratedPaintInfo& info) override;
  void OnPopupShow(bool show) override;
  void EnableGpu() { gpu_mode_ = true; }  // --gpu (before the browser is created)
  // RAM (MB, private) of this host and its child processes, for /stonehearth_expanded/status (set by main).
  std::function<double()> host_ram_mb;
  // CPU time (100 ns units, kernel + user) of this host and its child processes, for /stonehearth_expanded/status (set by main).
  std::function<uint64_t()> host_cpu_100ns;
  void OnPopupSize(const CefRect& rect) override;
  void OnCursor(CefCursorHandle cursor, cef_cursor_type_t type, const CefCursorInfo* info) override;
  void OnMainFrameLoadStart() override { ApplyZoom(); }
  void OnMainFrameLoaded(bool ok, int code, const std::string& url) override;  // -> kLoaded
  void OnRendererGaveUp(int crashes) override;                                 // -> kGaveUp

 private:
  void ReaderLoop();
  std::string StatusJson();  // /stonehearth_expanded/status (any thread)
  void Dispatch(uint16_t type, const std::string& payload);  // reader thread
  void CloseBrowserSoon();                                   // any thread
  bool MapShm(const std::wstring& name, int w, int h);       // UI thread after Connect
  void ApplyZoom();                                          // UI thread
  void OverlayPopupLocked(int x0, int y0, int x1, int y1);   // shm lock held

  uiproto::PipeChannel chan_;
  HANDLE parent_ = nullptr;
  HANDLE game_query_ = nullptr;  // the game process, opened for its CPU time (/stonehearth_expanded/status)
  std::mutex cpu_mu_;            // last CPU sample of /stonehearth_expanded/status: wall clock, game, host (100 ns units)
  uint64_t cpu_wall_ = 0, cpu_game_ = 0, cpu_host_ = 0;
  std::thread reader_, watcher_;
  std::atomic<bool> stopping_{false};

  // UI-thread state
  CefRefPtr<CefBrowser> browser_;
  std::string pending_url_;
  // The page the game asked for last (kNavigate) until it has loaded, and how often it was asked again (beta 2 feedback
  // U2: a navigation sent while the one before was still loading was lost - the loading screen never came).
  std::string wanted_url_;
  int wanted_retries_ = 0;
  uint32_t wanted_gen_ = 0;  // +1 per kNavigate: a delayed check made for an older navigation does nothing
  bool LoadWantedAgain(const std::string& loaded_url);  // UI thread; true = the wanted page was asked for again
  int test_drop_navigate_ = 0;  // --test-drop-navigate=N (bridge_test --navtest): the Nth kNavigate's LoadURL is skipped
  int navigates_ = 0;

 public:
  void SetTestDropNavigate(int n) { test_drop_navigate_ = n; }

 private:
  bool zoom_fit_ = false;
  Win32InputTranslator input_;
  HANDLE shm_map_ = nullptr;
  uiproto::ShmHeader* shm_ = nullptr;
  int w_ = 0, h_ = 0;
  std::vector<uint8_t> popup_;
  int popup_w_ = 0, popup_h_ = 0;
  CefRect popup_rect_;
  bool popup_visible_ = false;
  uint32_t last_idc_ = 0;
  bool gpu_mode_ = false;
  GpuPublisher gpu_;
  bool mask_poll_queued_ = false;
  void QueueMaskPoll();
  uint64_t last_key_ = 0;
  std::set<uint64_t> sent_keys_;  // custom cursor images the game already has

  // requests in flight (any thread)
  std::mutex req_mu_;
  std::map<uint64_t, UiResponder> pending_;
  uint64_t next_id_ = 1;
};
