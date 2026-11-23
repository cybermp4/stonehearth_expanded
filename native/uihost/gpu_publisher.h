// ShUiHost GPU mode (--gpu): Chromium rasterizes the UI on the GPU and hands each frame over as a D3D11
// shared texture (CefRenderHandler::OnAcceleratedPaint). That texture may only be used inside the callback,
// so it is copied right away (GPU copy) into one of two persistent keyed-mutex textures that the game opens
// by name (see ui_protocol.h). A half-resolution alpha mask is read back for the engine's HasContentAt.
#pragma once
#include <windows.h>
#include <d3d11_1.h>
#include <wrl/client.h>

#include <functional>
#include <string>

#include "ui_protocol.h"

class GpuPublisher {
 public:
  // Called with (w, h, generation, name0, name1) whenever the published textures are (re)created.
  using Announce = std::function<void(int, int, uint32_t, const std::string&, const std::string&)>;

  ~GpuPublisher();
  // All calls on the CEF UI thread. Return false on a hard failure (caller marks gpu_state = 2).
  bool OnView(HANDLE cef_handle, uiproto::ShmHeader* shm, const Announce& announce);
  bool OnPopup(HANDLE cef_handle, const RECT& at, uiproto::ShmHeader* shm);
  void HidePopup(uiproto::ShmHeader* shm);
  // Reads back the newest pending alpha mask into shm (no-op if none pending). |wait|: block until ready.
  void PollMask(uiproto::ShmHeader* shm, bool wait);
  bool mask_pending() const { return staging_pending_[0] || staging_pending_[1]; }
  const std::string& last_error() const { return error_; }

 private:
  template <class T> using Com = Microsoft::WRL::ComPtr<T>;
  bool Fail(const char* what, HRESULT hr);
  bool EnsureDevice(HANDLE cef_handle);
  bool EnsureTargets(int w, int h, const Announce& announce);
  bool Publish(uiproto::ShmHeader* shm);
  void ReleaseTargets();

  Com<ID3D11Device1> dev_;
  Com<ID3D11DeviceContext> ctx_;
  int w_ = 0, h_ = 0;
  uint32_t generation_ = 0;
  Com<ID3D11Texture2D> view_;   // last view frame (host-local)
  Com<ID3D11Texture2D> popup_;  // last popup frame (<select> dropdowns)
  int popup_w_ = 0, popup_h_ = 0;
  RECT popup_at_ = {};
  bool popup_visible_ = false;
  Com<ID3D11Texture2D> out_[2];  // published, shared by name, keyed mutex
  Com<IDXGIKeyedMutex> km_[2];
  HANDLE out_handle_[2] = {};
  int last_published_ = -1;
  Com<ID3D11Texture2D> mip_;  // 2 mip levels: level 1 = half-size copy for the alpha mask
  Com<ID3D11ShaderResourceView> mip_srv_;
  Com<ID3D11Texture2D> staging_[2];
  bool staging_pending_[2] = {};
  int staging_next_ = 0;
  std::string error_;
};
