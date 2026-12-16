#include "input_win.h"

#include <cstdlib>

#include "ui_protocol.h"

bool Win32InputTranslator::IsDown(int vk) const {
  if (!remote_) return (::GetKeyState(vk) & 0x8000) != 0;
  using namespace uiproto;
  switch (vk) {
    case VK_SHIFT: return (keystate_ & kShift) != 0;
    case VK_CONTROL: return (keystate_ & kCtrl) != 0;
    case VK_MENU: return (keystate_ & kAlt) != 0;
    case VK_LSHIFT: return (keystate_ & kLShift) != 0;
    case VK_RSHIFT: return (keystate_ & kRShift) != 0;
    case VK_LCONTROL: return (keystate_ & kLCtrl) != 0;
    case VK_RCONTROL: return (keystate_ & kRCtrl) != 0;
    case VK_LMENU: return (keystate_ & kLAlt) != 0;
    case VK_RMENU: return (keystate_ & kRAlt) != 0;
  }
  return false;
}

bool Win32InputTranslator::IsToggled(int vk) const {
  if (!remote_) return (::GetKeyState(vk) & 1) != 0;
  if (vk == VK_CAPITAL) return (keystate_ & uiproto::kCapsOn) != 0;
  if (vk == VK_NUMLOCK) return (keystate_ & uiproto::kNumOn) != 0;
  return false;
}

int Win32InputTranslator::KeyboardModifiers(WPARAM wp, LPARAM lp) const {
  auto IsKeyDown = [this](int vk) { return IsDown(vk); };
  int m = 0;
  if (IsKeyDown(VK_SHIFT)) m |= EVENTFLAG_SHIFT_DOWN;
  if (IsKeyDown(VK_CONTROL)) m |= EVENTFLAG_CONTROL_DOWN;
  if (IsKeyDown(VK_MENU)) m |= EVENTFLAG_ALT_DOWN;
  if (IsToggled(VK_NUMLOCK)) m |= EVENTFLAG_NUM_LOCK_ON;
  if (IsToggled(VK_CAPITAL)) m |= EVENTFLAG_CAPS_LOCK_ON;
  const bool extended = ((lp >> 16) & KF_EXTENDED) != 0;
  switch (wp) {
    case VK_RETURN:
      if (extended) m |= EVENTFLAG_IS_KEY_PAD;
      break;
    case VK_INSERT: case VK_DELETE: case VK_HOME: case VK_END:
    case VK_PRIOR: case VK_NEXT: case VK_UP: case VK_DOWN: case VK_LEFT: case VK_RIGHT:
      if (!extended) m |= EVENTFLAG_IS_KEY_PAD;
      break;
    case VK_NUMLOCK: case VK_NUMPAD0: case VK_NUMPAD1: case VK_NUMPAD2: case VK_NUMPAD3:
    case VK_NUMPAD4: case VK_NUMPAD5: case VK_NUMPAD6: case VK_NUMPAD7: case VK_NUMPAD8:
    case VK_NUMPAD9: case VK_DIVIDE: case VK_MULTIPLY: case VK_SUBTRACT: case VK_ADD:
    case VK_DECIMAL: case VK_CLEAR:
      m |= EVENTFLAG_IS_KEY_PAD;
      break;
    case VK_SHIFT:
      if (IsKeyDown(VK_LSHIFT)) m |= EVENTFLAG_IS_LEFT;
      else if (IsKeyDown(VK_RSHIFT)) m |= EVENTFLAG_IS_RIGHT;
      break;
    case VK_CONTROL:
      if (IsKeyDown(VK_LCONTROL)) m |= EVENTFLAG_IS_LEFT;
      else if (IsKeyDown(VK_RCONTROL)) m |= EVENTFLAG_IS_RIGHT;
      break;
    case VK_MENU:
      if (IsKeyDown(VK_LMENU)) m |= EVENTFLAG_IS_LEFT;
      else if (IsKeyDown(VK_RMENU)) m |= EVENTFLAG_IS_RIGHT;
      break;
    case VK_LWIN:
      m |= EVENTFLAG_IS_LEFT;
      break;
    case VK_RWIN:
      m |= EVENTFLAG_IS_RIGHT;
      break;
  }
  return m;
}

int Win32InputTranslator::MouseModifiers(WPARAM wp) const {
  int m = 0;
  if (wp & MK_CONTROL) m |= EVENTFLAG_CONTROL_DOWN;
  if (wp & MK_SHIFT) m |= EVENTFLAG_SHIFT_DOWN;
  if (IsDown(VK_MENU)) m |= EVENTFLAG_ALT_DOWN;
  if (wp & MK_LBUTTON) m |= EVENTFLAG_LEFT_MOUSE_BUTTON;
  if (wp & MK_MBUTTON) m |= EVENTFLAG_MIDDLE_MOUSE_BUTTON;
  if (wp & MK_RBUTTON) m |= EVENTFLAG_RIGHT_MOUSE_BUTTON;
  if (IsToggled(VK_NUMLOCK)) m |= EVENTFLAG_NUM_LOCK_ON;
  if (IsToggled(VK_CAPITAL)) m |= EVENTFLAG_CAPS_LOCK_ON;
  return m;
}

bool Win32InputTranslator::Handle(CefRefPtr<CefBrowserHost> host, HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  if (!host) return false;
  auto IsKeyDown = [this](int vk) { return IsDown(vk); };
  auto MessageTime = [this]() { return remote_ ? msg_time_ : ::GetMessageTime(); };
  switch (msg) {
    case WM_LBUTTONDOWN:
    case WM_RBUTTONDOWN:
    case WM_MBUTTONDOWN: {
      if (hwnd) {
        ::SetCapture(hwnd);
        ::SetFocus(hwnd);
      }
      const int x = GET_X_LPARAM(lp), y = GET_Y_LPARAM(lp);
      const auto btn = msg == WM_LBUTTONDOWN ? MBT_LEFT : msg == WM_RBUTTONDOWN ? MBT_RIGHT : MBT_MIDDLE;
      const LONG t = MessageTime();
      const bool same = btn == last_button_ && std::abs(x - last_x_) <= ::GetSystemMetrics(SM_CXDOUBLECLK) / 2 &&
                        std::abs(y - last_y_) <= ::GetSystemMetrics(SM_CYDOUBLECLK) / 2 &&
                        static_cast<DWORD>(t - last_click_time_) <= ::GetDoubleClickTime();
      click_count_ = same ? click_count_ + 1 : 1;
      last_x_ = x;
      last_y_ = y;
      last_click_time_ = t;
      last_button_ = btn;
      CefMouseEvent ev;
      ev.x = x;
      ev.y = y;
      ev.modifiers = MouseModifiers(wp);
      host->SendMouseClickEvent(ev, btn, false, click_count_);
      return true;
    }
    case WM_LBUTTONUP:
    case WM_RBUTTONUP:
    case WM_MBUTTONUP: {
      if (hwnd && ::GetCapture() == hwnd) ::ReleaseCapture();
      const auto btn = msg == WM_LBUTTONUP ? MBT_LEFT : msg == WM_RBUTTONUP ? MBT_RIGHT : MBT_MIDDLE;
      CefMouseEvent ev;
      ev.x = GET_X_LPARAM(lp);
      ev.y = GET_Y_LPARAM(lp);
      ev.modifiers = MouseModifiers(wp);
      host->SendMouseClickEvent(ev, btn, true, click_count_);
      return true;
    }
    case WM_MOUSEMOVE: {
      if (hwnd && !tracking_) {
        TRACKMOUSEEVENT tme = {sizeof(tme), TME_LEAVE, hwnd, 0};
        ::TrackMouseEvent(&tme);
        tracking_ = true;
      }
      const int x = GET_X_LPARAM(lp), y = GET_Y_LPARAM(lp);
      if (std::abs(x - last_x_) > ::GetSystemMetrics(SM_CXDOUBLECLK) / 2 ||
          std::abs(y - last_y_) > ::GetSystemMetrics(SM_CYDOUBLECLK) / 2)
        click_count_ = 1;
      CefMouseEvent ev;
      ev.x = x;
      ev.y = y;
      ev.modifiers = MouseModifiers(wp);
      host->SendMouseMoveEvent(ev, false);
      return true;
    }
    case WM_MOUSELEAVE: {
      tracking_ = false;
      POINT p = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};  // without a window (the game's ShUiHost): the sender's position
      if (hwnd) {
        ::GetCursorPos(&p);
        ::ScreenToClient(hwnd, &p);
      }
      CefMouseEvent ev;
      ev.x = p.x;
      ev.y = p.y;
      ev.modifiers = MouseModifiers(0);
      host->SendMouseMoveEvent(ev, true);
      return true;
    }
    case WM_MOUSEWHEEL:
    case WM_MOUSEHWHEEL: {
      const int delta = GET_WHEEL_DELTA_WPARAM(wp);
      const bool horizontal = msg == WM_MOUSEHWHEEL || IsKeyDown(VK_SHIFT);
      CefMouseEvent ev;
      ev.x = GET_X_LPARAM(lp);
      ev.y = GET_Y_LPARAM(lp);
      ev.modifiers = MouseModifiers(GET_KEYSTATE_WPARAM(wp));
      host->SendMouseWheelEvent(ev, horizontal ? delta : 0, horizontal ? 0 : delta);
      return true;
    }
    case WM_KEYDOWN:
    case WM_KEYUP:
    case WM_CHAR:
    case WM_SYSKEYDOWN:
    case WM_SYSKEYUP:
    case WM_SYSCHAR: {
      CefKeyEvent ev;
      ev.windows_key_code = static_cast<int>(wp);
      // Chromium derives KeyboardEvent.code from native_key_code, which on Windows it takes as the scan code
      // (0xE0xx for extended keys), not the whole lParam: with lParam, `code` stayed "" and the game's hotkeys
      // (hotkey_manager.js compares e.code, e.g. "keyb") never fired with the Modern engine (user report 2026-11-18).
      const int scan = static_cast<int>((lp >> 16) & 0xFF);
      ev.native_key_code = (lp & (1 << 24)) ? (0xE000 | scan) : scan;
      ev.is_system_key = msg == WM_SYSCHAR || msg == WM_SYSKEYDOWN || msg == WM_SYSKEYUP;
      if (msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN)
        ev.type = KEYEVENT_RAWKEYDOWN;
      else if (msg == WM_KEYUP || msg == WM_SYSKEYUP)
        ev.type = KEYEVENT_KEYUP;
      else
        ev.type = KEYEVENT_CHAR;
      ev.modifiers = KeyboardModifiers(wp, lp);
      // A held key: Windows repeats WM_KEYDOWN / WM_CHAR with lParam bit 30 (key was already down) set. Marked as
      // repeats so the page sees KeyboardEvent.repeat: text fields repeat Backspace / arrows, while the game's hotkeys
      // (hotkey_manager.js) and ACE's Esc ignore repeats. Bit 30 is always set on KEYUP, so not there.
      if (ev.type != KEYEVENT_KEYUP && (lp & 0x40000000)) ev.modifiers |= EVENTFLAG_IS_REPEAT;
      host->SendKeyEvent(ev);
      return true;
    }
    case WM_CANCELMODE:
    case WM_CAPTURECHANGED:
      host->SendCaptureLostEvent();
      return true;
    case WM_SETFOCUS:
      host->SetFocus(true);
      return true;
    case WM_KILLFOCUS:
      host->SetFocus(false);
      return true;
  }
  return false;
}
