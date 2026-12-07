// Video memory of the calling process, from Windows (DXGI 1.4, Windows 10+): what this process has allocated
// on each GPU (any API: OpenGL, D3D) and the budget Windows gives it. "Local" = dedicated VRAM; "non-local" =
// system RAM the GPU uses (on integrated GPUs nearly everything is non-local, i.e. it costs RAM).
// Header-only; used by ShUiHost ([mem] log lines) and the hook (game process, hook.log).
#pragma once
#include <windows.h>
#include <dxgi1_4.h>

#include <mutex>
#include <vector>

#pragma comment(lib, "dxgi.lib")

struct VramInfo {
  double local_mb = 0, nonlocal_mb = 0;  // this process's usage, summed over adapters
  double budget_mb = 0;                  // local budget of the adapter with the largest one
  bool ok = false;
};

// The DXGI factory and the adapter list are made once and kept (pre-beta review item 10: the game asked every 5 s on
// its client thread and built a new factory each time); they are rebuilt only when Windows says the adapters changed
// (IDXGIFactory1::IsCurrent: a GPU added or removed, a driver update). Deliberately never released: no COM calls from
// static destructors at process exit.
struct VramAdapters {
  std::mutex mu;
  IDXGIFactory1* factory = nullptr;
  std::vector<IDXGIAdapter3*> adapters;  // hardware adapters with DXGI 1.4
};

inline VramInfo QueryProcessVram() {
  static VramAdapters* s = new VramAdapters();
  VramInfo v;
  std::lock_guard<std::mutex> l(s->mu);  // (the host asks from two threads)
  if (!s->factory || !s->factory->IsCurrent()) {
    for (IDXGIAdapter3* a3 : s->adapters) a3->Release();
    s->adapters.clear();
    if (s->factory) s->factory->Release();
    s->factory = nullptr;
    if (FAILED(CreateDXGIFactory1(__uuidof(IDXGIFactory1), reinterpret_cast<void**>(&s->factory)))) {
      s->factory = nullptr;
      return v;
    }
    IDXGIAdapter1* a = nullptr;
    for (UINT i = 0; s->factory->EnumAdapters1(i, &a) != DXGI_ERROR_NOT_FOUND; i++) {
      DXGI_ADAPTER_DESC1 d;
      a->GetDesc1(&d);
      IDXGIAdapter3* a3 = nullptr;
      if (!(d.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) &&
          SUCCEEDED(a->QueryInterface(__uuidof(IDXGIAdapter3), reinterpret_cast<void**>(&a3))))
        s->adapters.push_back(a3);
      a->Release();
    }
  }
  for (IDXGIAdapter3* a3 : s->adapters) {
    DXGI_QUERY_VIDEO_MEMORY_INFO local = {}, nonlocal = {};
    if (SUCCEEDED(a3->QueryVideoMemoryInfo(0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &local))) {
      v.ok = true;
      v.local_mb += local.CurrentUsage / 1048576.0;
      if (local.Budget / 1048576.0 > v.budget_mb) v.budget_mb = local.Budget / 1048576.0;
    }
    if (SUCCEEDED(a3->QueryVideoMemoryInfo(0, DXGI_MEMORY_SEGMENT_GROUP_NON_LOCAL, &nonlocal)))
      v.nonlocal_mb += nonlocal.CurrentUsage / 1048576.0;
  }
  return v;
}
