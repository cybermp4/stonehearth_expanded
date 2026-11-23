// Game side of the ShUiHost GPU mode (header-only, no CEF, no engine ABI). Opens the host's two keyed-mutex
// D3D11 textures by name, copies the newest frame into a local D3D11 texture that is shared with OpenGL
// (WGL_NV_DX_interop2), and copies that into a GL texture of the caller (glCopyImageSubData, GL 4.3).
// Everything runs on the GL thread (a current GL context is required). Any failure returns false with a
// reason; the caller then falls back to software frames.
#pragma once
#include <windows.h>
#include <d3d11_1.h>
#include <wrl/client.h>
#include <dxgi1_2.h>
#include <GL/gl.h>

#include <mutex>
#include <string>

#include "ui_protocol.h"

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "opengl32.lib")

class UiGpuReceiver {
 public:
  ~UiGpuReceiver() { Release(); }

  // GL thread, current context. Checks the interop extension and GL 4.3 copy, creates the D3D11 device.
  bool Init() {
    if (!wglGetCurrentContext()) return Fail("no current OpenGL context on this thread");
    dx_open_ = reinterpret_cast<OpenFn>(wglGetProcAddress("wglDXOpenDeviceNV"));
    dx_close_ = reinterpret_cast<CloseFn>(wglGetProcAddress("wglDXCloseDeviceNV"));
    dx_register_ = reinterpret_cast<RegisterFn>(wglGetProcAddress("wglDXRegisterObjectNV"));
    dx_unregister_ = reinterpret_cast<UnregisterFn>(wglGetProcAddress("wglDXUnregisterObjectNV"));
    dx_lock_ = reinterpret_cast<LockFn>(wglGetProcAddress("wglDXLockObjectsNV"));
    dx_unlock_ = reinterpret_cast<LockFn>(wglGetProcAddress("wglDXUnlockObjectsNV"));
    copy_image_ = reinterpret_cast<CopyImageFn>(wglGetProcAddress("glCopyImageSubData"));
    if (!dx_open_ || !dx_close_ || !dx_register_ || !dx_unregister_ || !dx_lock_ || !dx_unlock_)
      return Fail("WGL_NV_DX_interop2 not available");
    if (!copy_image_) return Fail("glCopyImageSubData (GL 4.3 / ARB_copy_image) not available");
    return true;  // the D3D11 device is created when the textures are opened (adapter must match the host's)
  }

  // Any thread (the link's reader thread): the host (re)created its textures.
  void SetTextures(int w, int h, uint32_t generation, const std::string& n0, const std::string& n1) {
    std::lock_guard<std::mutex> l(mu_);
    pend_w_ = w;
    pend_h_ = h;
    pend_gen_ = generation;
    pend_names_[0] = n0;
    pend_names_[1] = n1;
  }

  // GL thread, once per frame. If the host published a new frame, copies it into |dst_tex| (GL_TEXTURE_2D,
  // same size, RGBA8). |copied| tells whether something was copied. False = hard failure (see error()).
  bool Frame(uiproto::ShmHeader* shm, GLuint dst_tex, bool* copied) {
    *copied = false;
    if (!OpenPending()) return false;
    if (!local_ || shm->gpu_seq == last_seq_) return true;
    const LONG idx = shm->gpu_index;
    if (idx < 0 || idx > 1) return true;
    const HRESULT hr = km_[idx]->AcquireSync(1, 0);
    if (hr != S_OK) return true;  // host is writing it right now; take the next one
    last_seq_ = shm->gpu_seq;
    ctx_->CopyResource(local_.Get(), tex_[idx].Get());
    km_[idx]->ReleaseSync(0);
    ctx_->Flush();
    if (!dx_lock_(dx_dev_, 1, &gl_obj_)) return Fail("wglDXLockObjectsNV");
    copy_image_(gl_tex_, GL_TEXTURE_2D, 0, 0, 0, 0, dst_tex, GL_TEXTURE_2D, 0, 0, 0, 0, w_, h_, 1);
    dx_unlock_(dx_dev_, 1, &gl_obj_);
    *copied = true;
    frames_++;
    return true;
  }

  int width() const { return w_; }
  int height() const { return h_; }
  bool ready() const { return local_ != nullptr; }
  uint64_t frames() const { return frames_; }
  const std::string& error() const { return error_; }

  void Release() {
    if (gl_obj_ && dx_unregister_) dx_unregister_(dx_dev_, gl_obj_);
    gl_obj_ = nullptr;
    if (gl_tex_) glDeleteTextures(1, &gl_tex_);
    gl_tex_ = 0;
    if (dx_dev_ && dx_close_) dx_close_(dx_dev_);
    dx_dev_ = nullptr;
    local_.Reset();
    for (int i = 0; i < 2; i++) {
      km_[i].Reset();
      tex_[i].Reset();
    }
    ctx_.Reset();
    dev_.Reset();
    w_ = h_ = 0;
  }

 private:
  template <class T> using Com = Microsoft::WRL::ComPtr<T>;
  typedef HANDLE(WINAPI* OpenFn)(void*);
  typedef BOOL(WINAPI* CloseFn)(HANDLE);
  typedef HANDLE(WINAPI* RegisterFn)(HANDLE, void*, GLuint, GLenum, GLenum);
  typedef BOOL(WINAPI* UnregisterFn)(HANDLE, HANDLE);
  typedef BOOL(WINAPI* LockFn)(HANDLE, GLint, HANDLE*);
  typedef void(APIENTRY* CopyImageFn)(GLuint, GLenum, GLint, GLint, GLint, GLint, GLuint, GLenum, GLint, GLint, GLint,
                                      GLint, GLsizei, GLsizei, GLsizei);
  static constexpr GLenum kAccessReadOnly = 0x0000;  // WGL_ACCESS_READ_ONLY_NV

  bool Fail(const char* what) {
    error_ = what;
    return false;
  }

  // Opens the textures announced by the host (D3D11 device on the adapter that can open them).
  bool OpenPending() {
    int w, h;
    uint32_t gen;
    std::string names[2];
    {
      std::lock_guard<std::mutex> l(mu_);
      if (pend_gen_ == gen_) return true;
      w = pend_w_;
      h = pend_h_;
      gen = pend_gen_;
      names[0] = pend_names_[0];
      names[1] = pend_names_[1];
    }
    Release();
    gen_ = gen;
    std::wstring wn[2] = {std::wstring(names[0].begin(), names[0].end()),
                          std::wstring(names[1].begin(), names[1].end())};
    Com<IDXGIFactory1> factory;
    if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return Fail("CreateDXGIFactory1");
    Com<IDXGIAdapter1> adapter;
    for (UINT a = 0; factory->EnumAdapters1(a, &adapter) != DXGI_ERROR_NOT_FOUND && !tex_[1]; a++, adapter.Reset()) {
      Com<ID3D11Device> dev;
      Com<ID3D11DeviceContext> ctx;
      if (FAILED(D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                                   nullptr, 0, D3D11_SDK_VERSION, &dev, nullptr, &ctx)))
        continue;
      Com<ID3D11Device1> dev1;
      if (FAILED(dev.As(&dev1))) continue;
      Com<ID3D11Texture2D> t0, t1;
      if (FAILED(dev1->OpenSharedResourceByName(wn[0].c_str(), DXGI_SHARED_RESOURCE_READ | DXGI_SHARED_RESOURCE_WRITE,
                                                IID_PPV_ARGS(&t0))) ||
          FAILED(dev1->OpenSharedResourceByName(wn[1].c_str(), DXGI_SHARED_RESOURCE_READ | DXGI_SHARED_RESOURCE_WRITE,
                                                IID_PPV_ARGS(&t1))))
        continue;
      dev_ = dev1;
      ctx_ = ctx;
      tex_[0] = t0;
      tex_[1] = t1;
    }
    if (!tex_[1]) return Fail("cannot open the host's shared textures on any adapter");
    if (FAILED(tex_[0].As(&km_[0])) || FAILED(tex_[1].As(&km_[1]))) return Fail("keyed mutex");
    D3D11_TEXTURE2D_DESC td = {};
    td.Width = w;
    td.Height = h;
    td.MipLevels = 1;
    td.ArraySize = 1;
    td.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    td.SampleDesc.Count = 1;
    td.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    if (FAILED(dev_->CreateTexture2D(&td, nullptr, &local_))) return Fail("create local texture");
    dx_dev_ = dx_open_(dev_.Get());
    if (!dx_dev_) return Fail("wglDXOpenDeviceNV (OpenGL and the UI are on different GPUs?)");
    glGenTextures(1, &gl_tex_);
    gl_obj_ = dx_register_(dx_dev_, local_.Get(), gl_tex_, GL_TEXTURE_2D, kAccessReadOnly);
    if (!gl_obj_) return Fail("wglDXRegisterObjectNV");
    w_ = w;
    h_ = h;
    last_seq_ = 0;
    return true;
  }

  std::mutex mu_;
  int pend_w_ = 0, pend_h_ = 0;
  uint32_t pend_gen_ = 0, gen_ = 0;
  std::string pend_names_[2];

  OpenFn dx_open_ = nullptr;
  CloseFn dx_close_ = nullptr;
  RegisterFn dx_register_ = nullptr;
  UnregisterFn dx_unregister_ = nullptr;
  LockFn dx_lock_ = nullptr, dx_unlock_ = nullptr;
  CopyImageFn copy_image_ = nullptr;

  Com<ID3D11Device1> dev_;
  Com<ID3D11DeviceContext> ctx_;
  Com<ID3D11Texture2D> tex_[2];
  Com<IDXGIKeyedMutex> km_[2];
  Com<ID3D11Texture2D> local_;
  HANDLE dx_dev_ = nullptr;
  HANDLE gl_obj_ = nullptr;
  GLuint gl_tex_ = 0;
  int w_ = 0, h_ = 0;
  LONG64 last_seq_ = 0;
  uint64_t frames_ = 0;
  std::string error_;
};
