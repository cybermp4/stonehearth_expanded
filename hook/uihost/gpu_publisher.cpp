#include "gpu_publisher.h"
#include "ui_types.h"

#include <dxgi1_2.h>

#include <algorithm>
#include <cstdio>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")

GpuPublisher::~GpuPublisher() { ReleaseTargets(); }

bool GpuPublisher::Fail(const char* what, HRESULT hr) {
  char buf[160];
  sprintf_s(buf, "%s (hr 0x%08lX)", what, static_cast<unsigned long>(hr));
  error_ = buf;
  LogLine("[gpu] FAILED: %s", buf);
  return false;
}

void GpuPublisher::ReleaseTargets() {
  for (int i = 0; i < 2; i++) {
    km_[i].Reset();
    out_[i].Reset();
    if (out_handle_[i]) CloseHandle(out_handle_[i]);
    out_handle_[i] = nullptr;
    staging_[i].Reset();
    staging_pending_[i] = false;
  }
  view_.Reset();
  mip_srv_.Reset();
  mip_.Reset();
  last_published_ = -1;
  w_ = h_ = 0;
}

bool GpuPublisher::EnsureDevice(HANDLE cef_handle) {
  if (dev_) return true;
  // Chromium's GPU process picks the adapter; ours must be the same one, so take the first adapter that can
  // open the shared texture.
  Com<IDXGIFactory1> factory;
  HRESULT hr = CreateDXGIFactory1(IID_PPV_ARGS(&factory));
  if (FAILED(hr)) return Fail("CreateDXGIFactory1", hr);
  Com<IDXGIAdapter1> adapter;
  for (UINT i = 0; factory->EnumAdapters1(i, &adapter) != DXGI_ERROR_NOT_FOUND; i++, adapter.Reset()) {
    Com<ID3D11Device> dev;
    Com<ID3D11DeviceContext> ctx;
    hr = D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr,
                           0, D3D11_SDK_VERSION, &dev, nullptr, &ctx);
    if (FAILED(hr)) continue;
    Com<ID3D11Device1> dev1;
    if (FAILED(dev.As(&dev1))) continue;
    Com<ID3D11Texture2D> probe;
    if (FAILED(dev1->OpenSharedResource1(cef_handle, IID_PPV_ARGS(&probe)))) continue;
    DXGI_ADAPTER_DESC1 d;
    adapter->GetDesc1(&d);
    LogLine("[gpu] D3D11 device on adapter %u: %ls", i, d.Description);
    dev_ = dev1;
    ctx_ = ctx;
    return true;
  }
  return Fail("no adapter can open CEF's shared texture", E_FAIL);
}

bool GpuPublisher::EnsureTargets(int w, int h, const Announce& announce) {
  if (w == w_ && h == h_ && out_[0]) return true;
  ReleaseTargets();
  D3D11_TEXTURE2D_DESC td = {};
  td.Width = w;
  td.Height = h;
  td.MipLevels = 1;
  td.ArraySize = 1;
  td.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  td.SampleDesc.Count = 1;
  td.Usage = D3D11_USAGE_DEFAULT;
  td.BindFlags = D3D11_BIND_SHADER_RESOURCE;
  HRESULT hr = dev_->CreateTexture2D(&td, nullptr, &view_);
  if (FAILED(hr)) return Fail("create view texture", hr);
  generation_++;
  std::string names[2];
  for (int i = 0; i < 2; i++) {
    D3D11_TEXTURE2D_DESC sd = td;
    sd.MiscFlags = D3D11_RESOURCE_MISC_SHARED_NTHANDLE | D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX;
    hr = dev_->CreateTexture2D(&sd, nullptr, &out_[i]);
    if (FAILED(hr)) return Fail("create shared texture", hr);
    if (FAILED(hr = out_[i].As(&km_[i]))) return Fail("keyed mutex", hr);
    Com<IDXGIResource1> res;
    if (FAILED(hr = out_[i].As(&res))) return Fail("IDXGIResource1", hr);
    char n8[96];
    sprintf_s(n8, "Local\\shuihost_gpu_%lu_%u_%d", GetCurrentProcessId(), generation_, i);
    const std::wstring wn(n8, n8 + strlen(n8));
    hr = res->CreateSharedHandle(nullptr, DXGI_SHARED_RESOURCE_READ | DXGI_SHARED_RESOURCE_WRITE, wn.c_str(),
                                 &out_handle_[i]);
    if (FAILED(hr)) return Fail("CreateSharedHandle", hr);
    names[i] = n8;
  }
  D3D11_TEXTURE2D_DESC md = td;
  md.MipLevels = 2;
  md.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
  md.MiscFlags = D3D11_RESOURCE_MISC_GENERATE_MIPS;
  if (FAILED(hr = dev_->CreateTexture2D(&md, nullptr, &mip_))) return Fail("create mask mip texture", hr);
  if (FAILED(hr = dev_->CreateShaderResourceView(mip_.Get(), nullptr, &mip_srv_))) return Fail("mask SRV", hr);
  D3D11_TEXTURE2D_DESC st = td;
  st.Width = uiproto::MaskDim(w);
  st.Height = uiproto::MaskDim(h);
  st.Usage = D3D11_USAGE_STAGING;
  st.BindFlags = 0;
  st.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  for (int i = 0; i < 2; i++)
    if (FAILED(hr = dev_->CreateTexture2D(&st, nullptr, &staging_[i]))) return Fail("create staging texture", hr);
  w_ = w;
  h_ = h;
  LogLine("[gpu] published textures %dx%d generation %u: %s, %s", w, h, generation_, names[0].c_str(),
          names[1].c_str());
  announce(w, h, generation_, names[0], names[1]);
  return true;
}

bool GpuPublisher::OnView(HANDLE cef_handle, uiproto::ShmHeader* shm, const Announce& announce) {
  if (!EnsureDevice(cef_handle)) return false;
  Com<ID3D11Texture2D> src;
  HRESULT hr = dev_->OpenSharedResource1(cef_handle, IID_PPV_ARGS(&src));
  if (FAILED(hr)) return Fail("OpenSharedResource1 (view)", hr);
  D3D11_TEXTURE2D_DESC d;
  src->GetDesc(&d);
  if (static_cast<int>(d.Width) != shm->width || static_cast<int>(d.Height) != shm->height)
    return true;  // a frame for the old size during a resize
  if (!EnsureTargets(d.Width, d.Height, announce)) return false;
  ctx_->CopyResource(view_.Get(), src.Get());
  return Publish(shm);
}

bool GpuPublisher::OnPopup(HANDLE cef_handle, const RECT& at, uiproto::ShmHeader* shm) {
  if (!dev_ || !view_) return true;
  Com<ID3D11Texture2D> src;
  HRESULT hr = dev_->OpenSharedResource1(cef_handle, IID_PPV_ARGS(&src));
  if (FAILED(hr)) return Fail("OpenSharedResource1 (popup)", hr);
  D3D11_TEXTURE2D_DESC d;
  src->GetDesc(&d);
  if (!popup_ || static_cast<int>(d.Width) != popup_w_ || static_cast<int>(d.Height) != popup_h_) {
    D3D11_TEXTURE2D_DESC pd = {};
    pd.Width = d.Width;
    pd.Height = d.Height;
    pd.MipLevels = 1;
    pd.ArraySize = 1;
    pd.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    pd.SampleDesc.Count = 1;
    pd.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    popup_.Reset();
    if (FAILED(hr = dev_->CreateTexture2D(&pd, nullptr, &popup_))) return Fail("create popup texture", hr);
    popup_w_ = d.Width;
    popup_h_ = d.Height;
  }
  ctx_->CopyResource(popup_.Get(), src.Get());
  popup_at_ = at;
  popup_visible_ = true;
  return Publish(shm);
}

void GpuPublisher::HidePopup(uiproto::ShmHeader* shm) {
  popup_visible_ = false;
  if (view_) Publish(shm);
}

bool GpuPublisher::Publish(uiproto::ShmHeader* shm) {
  // A target the game is not reading right now: key 0 = consumed (free), key 1 = published but not read yet
  // (stale: overwrite it). Prefer the one not published last.
  int t = -1;
  for (int k = 0; k < 2 && t < 0; k++) {
    const int i = (last_published_ + 1 + k) % 2;
    if (km_[i]->AcquireSync(0, 0) == S_OK || km_[i]->AcquireSync(1, 0) == S_OK) t = i;
  }
  if (t < 0) return true;  // the game holds both (cannot happen with one reader); drop this frame
  ctx_->CopyResource(out_[t].Get(), view_.Get());
  if (popup_visible_ && popup_) {
    // Source box inside the popup texture, clipped to the frame (signed math: the popup may stick out).
    const int px = static_cast<int>(popup_at_.left), py = static_cast<int>(popup_at_.top);
    const int sx0 = (std::max)(0, -px), sy0 = (std::max)(0, -py);
    const int sx1 = (std::min)(popup_w_, w_ - px), sy1 = (std::min)(popup_h_, h_ - py);
    if (sx1 > sx0 && sy1 > sy0) {
      D3D11_BOX box = {static_cast<UINT>(sx0), static_cast<UINT>(sy0), 0, static_cast<UINT>(sx1),
                       static_cast<UINT>(sy1), 1};
      ctx_->CopySubresourceRegion(out_[t].Get(), 0, px + sx0, py + sy0, 0, popup_.Get(), 0, &box);
    }
  }
  // Alpha mask: half-size mip of this frame -> staging (read back later, without stalling this thread).
  ctx_->CopySubresourceRegion(mip_.Get(), 0, 0, 0, 0, out_[t].Get(), 0, nullptr);
  km_[t]->ReleaseSync(1);
  ctx_->GenerateMips(mip_srv_.Get());
  const int s = staging_next_;
  staging_next_ ^= 1;
  ctx_->CopySubresourceRegion(staging_[s].Get(), 0, 0, 0, 0, mip_.Get(), 1, nullptr);
  staging_pending_[s] = true;
  staging_pending_[s ^ 1] = false;  // older mask superseded
  ctx_->Flush();
  last_published_ = t;
  InterlockedExchange(&shm->gpu_index, t);
  InterlockedIncrement64(&shm->gpu_seq);
  InterlockedExchange(&shm->gpu_state, 1);
  return true;
}

void GpuPublisher::PollMask(uiproto::ShmHeader* shm, bool wait) {
  for (int s = 0; s < 2; s++) {
    if (!staging_pending_[s]) continue;
    D3D11_MAPPED_SUBRESOURCE m;
    const HRESULT hr = ctx_->Map(staging_[s].Get(), 0, D3D11_MAP_READ, wait ? 0 : D3D11_MAP_FLAG_DO_NOT_WAIT, &m);
    if (hr == DXGI_ERROR_WAS_STILL_DRAWING || FAILED(hr)) continue;
    const int mw = uiproto::MaskDim(w_), mh = uiproto::MaskDim(h_);
    if (shm->mask_w == mw && shm->mask_h == mh) {
      uint8_t* dst = uiproto::ShmMask(shm);
      for (int y = 0; y < mh; y++) {
        const uint8_t* row = static_cast<const uint8_t*>(m.pData) + static_cast<size_t>(y) * m.RowPitch;
        for (int x = 0; x < mw; x++) dst[static_cast<size_t>(y) * mw + x] = row[x * 4 + 3];
      }
      InterlockedIncrement64(&shm->mask_seq);
    }
    ctx_->Unmap(staging_[s].Get(), 0);
    staging_pending_[s] = false;
  }
}
