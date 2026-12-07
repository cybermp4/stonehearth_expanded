#include "preview_window.h"

#include <wincodec.h>

#include <algorithm>

namespace {
const wchar_t kClass[] = L"ShUiHostPreview";
const UINT_PTR kTimerShot = 1;
const UINT_PTR kTimerExit = 2;
const COLORREF kBackground = RGB(46, 52, 64);  // stand-in for the 3D view behind the UI

bool IsKeyDown(int vk) { return (::GetKeyState(vk) & 0x8000) != 0; }

bool SavePngBgra(const std::wstring& path, const uint8_t* bgra, int w, int h) {
  bool ok = false;
  IWICImagingFactory* f = nullptr;
  IWICStream* s = nullptr;
  IWICBitmapEncoder* enc = nullptr;
  IWICBitmapFrameEncode* frame = nullptr;
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  if (SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&f))) &&
      SUCCEEDED(f->CreateStream(&s)) && SUCCEEDED(s->InitializeFromFilename(path.c_str(), GENERIC_WRITE)) &&
      SUCCEEDED(f->CreateEncoder(GUID_ContainerFormatPng, nullptr, &enc)) &&
      SUCCEEDED(enc->Initialize(s, WICBitmapEncoderNoCache)) &&
      SUCCEEDED(enc->CreateNewFrame(&frame, nullptr)) && SUCCEEDED(frame->Initialize(nullptr)) &&
      SUCCEEDED(frame->SetSize(w, h))) {
    WICPixelFormatGUID fmt = GUID_WICPixelFormat32bppBGRA;
    if (SUCCEEDED(frame->SetPixelFormat(&fmt)) &&
        SUCCEEDED(frame->WritePixels(h, w * 4, w * h * 4, const_cast<BYTE*>(bgra))) &&
        SUCCEEDED(frame->Commit()) && SUCCEEDED(enc->Commit()))
      ok = true;
  }
  if (frame) frame->Release();
  if (enc) enc->Release();
  if (s) s->Release();
  if (f) f->Release();
  return ok;
}
}  // namespace

bool PreviewWindow::Create(int width, int height, const std::wstring& title, bool visible) {
  WNDCLASSEXW wc = {sizeof(wc)};
  wc.style = CS_DBLCLKS;
  wc.lpfnWndProc = WndProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
  wc.lpszClassName = kClass;
  RegisterClassExW(&wc);
  cursor_ = wc.hCursor;
  RECT r = {0, 0, width, height};
  const DWORD style = WS_OVERLAPPEDWINDOW;
  AdjustWindowRect(&r, style, FALSE);
  hwnd_ = CreateWindowExW(0, kClass, title.c_str(), style, CW_USEDEFAULT, CW_USEDEFAULT, r.right - r.left,
                          r.bottom - r.top, nullptr, nullptr, wc.hInstance, this);
  if (!hwnd_) return false;
  ResizeBuffer(width, height);
  if (visible) ShowWindow(hwnd_, SW_SHOWNOACTIVATE);  // OSR needs no visible window
  return true;
}

void PreviewWindow::ResizeBuffer(int w, int h) {
  if (w <= 0 || h <= 0 || (w == w_ && h == h_ && dib_)) return;
  if (memdc_) {
    SelectObject(memdc_, old_bmp_);
    DeleteObject(dib_);
    DeleteDC(memdc_);
  }
  BITMAPINFO bi = {};
  bi.bmiHeader.biSize = sizeof(bi.bmiHeader);
  bi.bmiHeader.biWidth = w;
  bi.bmiHeader.biHeight = -h;  // top-down, like CEF's buffer
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  memdc_ = CreateCompatibleDC(nullptr);
  dib_ = CreateDIBSection(nullptr, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
  old_bmp_ = SelectObject(memdc_, dib_);
  bits_ = static_cast<uint8_t*>(bits);
  memset(bits_, 0, static_cast<size_t>(w) * h * 4);
  w_ = w;
  h_ = h;
}

void PreviewWindow::OnBrowserCreated(CefRefPtr<CefBrowser> browser) {
  browser_ = browser;
  if (GetForegroundWindow() == hwnd_) browser_->GetHost()->SetFocus(true);
}

void PreviewWindow::OnBrowserClosed() {
  browser_ = nullptr;
  if (hwnd_) {
    HWND h = hwnd_;
    hwnd_ = nullptr;
    DestroyWindow(h);
  }
}

void PreviewWindow::OnPaint(CefRenderHandler::PaintElementType type, const CefRenderHandler::RectList& dirty,
                            const void* buffer, int width, int height) {
  paints_++;
  const uint8_t* src = static_cast<const uint8_t*>(buffer);
  if (type == PET_POPUP) {
    popup_w_ = width;
    popup_h_ = height;
    popup_.assign(src, src + static_cast<size_t>(width) * height * 4);
    OverlayPopup(popup_rect_);
    RECT r = {popup_rect_.x, popup_rect_.y, popup_rect_.x + popup_rect_.width, popup_rect_.y + popup_rect_.height};
    InvalidateRect(hwnd_, &r, FALSE);
    return;
  }
  if (width != w_ || height != h_) return;  // stale size during a resize
  for (const CefRect& rc : dirty) {
    const int x0 = std::max(0, rc.x), y0 = std::max(0, rc.y);
    const int x1 = std::min(w_, rc.x + rc.width), y1 = std::min(h_, rc.y + rc.height);
    for (int y = y0; y < y1; y++)
      memcpy(bits_ + (static_cast<size_t>(y) * w_ + x0) * 4, src + (static_cast<size_t>(y) * width + x0) * 4,
             static_cast<size_t>(x1 - x0) * 4);
    if (popup_visible_) OverlayPopup(rc);
    RECT r = {x0, y0, x1, y1};
    InvalidateRect(hwnd_, &r, FALSE);
  }
}

void PreviewWindow::OverlayPopup(const CefRect& clip) {
  // The engine drops PET_POPUP paints (so <select> dropdowns never show in
  // Chrome 54); here they are composited into the view.
  if (!popup_visible_ || popup_.empty()) return;
  const int x0 = std::max({0, clip.x, popup_rect_.x});
  const int y0 = std::max({0, clip.y, popup_rect_.y});
  const int x1 = std::min({w_, clip.x + clip.width, popup_rect_.x + std::min(popup_rect_.width, popup_w_)});
  const int y1 = std::min({h_, clip.y + clip.height, popup_rect_.y + std::min(popup_rect_.height, popup_h_)});
  for (int y = y0; y < y1; y++)
    memcpy(bits_ + (static_cast<size_t>(y) * w_ + x0) * 4,
           popup_.data() + (static_cast<size_t>(y - popup_rect_.y) * popup_w_ + (x0 - popup_rect_.x)) * 4,
           static_cast<size_t>(std::max(0, x1 - x0)) * 4);
}

void PreviewWindow::OnPopupShow(bool show) {
  popup_visible_ = show;
  if (!show) {
    popup_.clear();
    popup_.shrink_to_fit();
    if (browser_) browser_->GetHost()->Invalidate(PET_VIEW);  // repaint what the popup covered
  }
}

void PreviewWindow::OnPopupSize(const CefRect& rect) { popup_rect_ = rect; }

void PreviewWindow::OnCursor(CefCursorHandle cursor, cef_cursor_type_t type, const CefCursorInfo*) {
  cursor_ = cursor;
  POINT p;
  GetCursorPos(&p);
  if (WindowFromPoint(p) == hwnd_) SetCursor(cursor_);
}

void PreviewWindow::ScheduleScreenshot(const std::wstring& path, int after_ms, bool exit_after) {
  shot_path_ = path;
  shot_exit_ = exit_after;
  SetTimer(hwnd_, kTimerShot, after_ms, nullptr);
}

void PreviewWindow::ScheduleExit(int after_ms) { SetTimer(hwnd_, kTimerExit, after_ms, nullptr); }

bool PreviewWindow::SaveScreenshot(const std::wstring& path) {
  // Composite over the background, like the game's overlay pass would.
  std::vector<uint8_t> out(static_cast<size_t>(w_) * h_ * 4);
  const uint8_t bb = GetBValue(kBackground), bg = GetGValue(kBackground), br = GetRValue(kBackground);
  size_t covered = 0;
  for (size_t i = 0; i < out.size(); i += 4) {
    const uint32_t a = bits_[i + 3];
    if (a) covered++;
    out[i + 0] = static_cast<uint8_t>(bits_[i + 0] + bb * (255 - a) / 255);
    out[i + 1] = static_cast<uint8_t>(bits_[i + 1] + bg * (255 - a) / 255);
    out[i + 2] = static_cast<uint8_t>(bits_[i + 2] + br * (255 - a) / 255);
    out[i + 3] = 255;
  }
  const bool ok = SavePngBgra(path, out.data(), w_, h_);
  LogLine("[preview] screenshot %ls: %s, %dx%d, %.1f%% of pixels have UI (alpha>0), %llu paints", path.c_str(),
          ok ? "ok" : "FAILED", w_, h_, 100.0 * covered / (static_cast<double>(w_) * h_),
          static_cast<unsigned long long>(paints_));
  return ok;
}

void PreviewWindow::Close() {
  if (closing_) return;
  closing_ = true;
  if (browser_)
    browser_->GetHost()->CloseBrowser(true);
  else
    CefQuitMessageLoop();
}

LRESULT CALLBACK PreviewWindow::WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    reinterpret_cast<PreviewWindow*>(cs->lpCreateParams)->hwnd_ = hwnd;
  }
  auto* self = reinterpret_cast<PreviewWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (!self) return DefWindowProcW(hwnd, msg, wp, lp);
  return self->Handle(msg, wp, lp);
}

LRESULT PreviewWindow::Handle(UINT msg, WPARAM wp, LPARAM lp) {
  CefRefPtr<CefBrowserHost> host = browser_ ? browser_->GetHost() : nullptr;
  switch (msg) {
    case WM_ERASEBKGND:
      return 1;
    case WM_PAINT: {
      PAINTSTRUCT ps;
      HDC dc = BeginPaint(hwnd_, &ps);
      const RECT& u = ps.rcPaint;
      const int uw = u.right - u.left, uh = u.bottom - u.top;
      if (uw > 0 && uh > 0) {
        HDC tmp = CreateCompatibleDC(dc);
        HBITMAP bmp = CreateCompatibleBitmap(dc, uw, uh);
        HGDIOBJ old = SelectObject(tmp, bmp);
        HBRUSH brush = CreateSolidBrush(kBackground);
        RECT all = {0, 0, uw, uh};
        FillRect(tmp, &all, brush);
        DeleteObject(brush);
        const int cw = std::min(uw, w_ - static_cast<int>(u.left));
        const int ch = std::min(uh, h_ - static_cast<int>(u.top));
        if (cw > 0 && ch > 0) {
          BLENDFUNCTION bf = {AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
          AlphaBlend(tmp, 0, 0, cw, ch, memdc_, u.left, u.top, cw, ch, bf);
        }
        BitBlt(dc, u.left, u.top, uw, uh, tmp, 0, 0, SRCCOPY);
        SelectObject(tmp, old);
        DeleteObject(bmp);
        DeleteDC(tmp);
      }
      EndPaint(hwnd_, &ps);
      return 0;
    }
    case WM_SIZE:
      if (wp != SIZE_MINIMIZED) {
        ResizeBuffer(LOWORD(lp), HIWORD(lp));
        if (host) host->WasResized();
      }
      return 0;
    case WM_SETCURSOR:
      if (LOWORD(lp) == HTCLIENT) {
        SetCursor(cursor_);
        return TRUE;
      }
      break;
    case WM_TIMER:
      if (wp == kTimerShot) {
        KillTimer(hwnd_, kTimerShot);
        SaveScreenshot(shot_path_);
        if (shot_exit_) Close();
      } else if (wp == kTimerExit) {
        KillTimer(hwnd_, kTimerExit);
        Close();
      }
      return 0;
    case WM_CLOSE:
      Close();
      return 0;
    case WM_KEYDOWN:
      if (IsKeyDown(VK_CONTROL) && wp == VK_F5) {  // harness: reload page
        if (browser_) browser_->ReloadIgnoreCache();
        return 0;
      }
      if (IsKeyDown(VK_CONTROL) && wp == VK_F9) {  // harness: screenshot
        SaveScreenshot(L"shuihost_shot.png");
        return 0;
      }
      break;
    case WM_MOUSEWHEEL:
    case WM_MOUSEHWHEEL: {  // native lParam is in screen coordinates
      POINT p = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
      ScreenToClient(hwnd_, &p);
      input_.Handle(host, hwnd_, msg, wp, MAKELPARAM(p.x, p.y));
      return 0;
    }
  }
  if (input_.Handle(host, hwnd_, msg, wp, lp)) {
    if (msg == WM_SYSKEYDOWN || msg == WM_SYSKEYUP || msg == WM_SYSCHAR)
      return DefWindowProcW(hwnd_, msg, wp, lp);  // keep Alt+F4 working
    return 0;
  }
  return DefWindowProcW(hwnd_, msg, wp, lp);
}
