// Standalone harness window: shows the OSR frames (alpha-blended over a plain
// background, the way the game overlays the UI on the 3D view) and forwards
// mouse/keyboard input. Only used when ShUiHost runs without the game.
#pragma once
#include <windows.h>

#include <cstdint>
#include <string>
#include <vector>

#include "host_client.h"
#include "input_win.h"

class PreviewWindow : public FrameSink {
 public:
  bool Create(int width, int height, const std::wstring& title, bool visible);
  HWND hwnd() const { return hwnd_; }
  void ScheduleScreenshot(const std::wstring& path, int after_ms, bool exit_after);
  void ScheduleExit(int after_ms);
  bool SaveScreenshot(const std::wstring& path);
  uint64_t paint_count() const { return paints_; }

  // FrameSink
  void GetViewSize(int* w, int* h) override {
    *w = w_;
    *h = h_;
  }
  void OnBrowserCreated(CefRefPtr<CefBrowser> browser) override;
  void OnBrowserClosed() override;
  void OnPaint(CefRenderHandler::PaintElementType type, const CefRenderHandler::RectList& dirty,
               const void* buffer, int width, int height) override;
  void OnPopupShow(bool show) override;
  void OnPopupSize(const CefRect& rect) override;
  void OnCursor(CefCursorHandle cursor, cef_cursor_type_t type, const CefCursorInfo* info) override;

 private:
  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
  LRESULT Handle(UINT msg, WPARAM wp, LPARAM lp);
  void ResizeBuffer(int w, int h);
  void OverlayPopup(const CefRect& clip);
  void Close();

  HWND hwnd_ = nullptr;
  HDC memdc_ = nullptr;
  HBITMAP dib_ = nullptr;
  HGDIOBJ old_bmp_ = nullptr;
  uint8_t* bits_ = nullptr;  // top-down BGRA, premultiplied (what CEF paints)
  int w_ = 0, h_ = 0;

  std::vector<uint8_t> popup_;
  int popup_w_ = 0, popup_h_ = 0;
  CefRect popup_rect_;
  bool popup_visible_ = false;

  CefRefPtr<CefBrowser> browser_;
  Win32InputTranslator input_;
  HCURSOR cursor_ = nullptr;
  uint64_t paints_ = 0;

  std::wstring shot_path_;
  bool shot_exit_ = false;
  bool closing_ = false;
};
