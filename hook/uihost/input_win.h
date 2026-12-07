// Win32 input messages -> CefBrowserHost events (OSR). Shared by the standalone
// preview window and, later, the game bridge (the engine hands IBrowser raw
// Win32 messages; see docs/ui_host_engine_side.md).
//
// Mouse messages must carry CLIENT coordinates in lParam (also WM_MOUSEWHEEL,
// whose native lParam is in screen coordinates: convert before calling).
// |hwnd| may be null (no capture/focus/tracking side effects then).
#pragma once
#include <windows.h>
// (windowsx.h is not included: its GetFirstChild/GetNextSibling macros break cef_dom.h)
#ifndef GET_X_LPARAM
#define GET_X_LPARAM(lp) ((int)(short)LOWORD(lp))
#define GET_Y_LPARAM(lp) ((int)(short)HIWORD(lp))
#endif

#include "include/cef_browser.h"

class Win32InputTranslator {
 public:
  bool Handle(CefRefPtr<CefBrowserHost> host, HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);

  // Bridge mode: key/button state and message time captured in the game process (uiproto::KeyBits).
  void SetRemoteState(uint32_t keystate, LONG msg_time) {
    remote_ = true;
    keystate_ = keystate;
    msg_time_ = msg_time;
  }

  int KeyboardModifiers(WPARAM wp, LPARAM lp) const;
  int MouseModifiers(WPARAM wp) const;

 private:
  int last_x_ = -1, last_y_ = -1;
  int click_count_ = 1;
  LONG last_click_time_ = 0;
  CefBrowserHost::MouseButtonType last_button_ = MBT_LEFT;
  bool tracking_ = false;
  bool remote_ = false;
  uint32_t keystate_ = 0;
  LONG msg_time_ = 0;
  bool IsDown(int vk) const;
  bool IsToggled(int vk) const;
};
