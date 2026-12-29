// Windows x64 probe only. Sample inside the Flutter process, from one isolate.
// zig c++ -std=c++17 -shared -O2 memory_probe.cpp -ldxgi -lpsapi -o memory_probe.dll
#include <windows.h>
#include <dxgi1_4.h>
#include <psapi.h>
#include <cstdint>
#include <cstdio>

extern "C" __declspec(dllexport) const char* memory_sample() {
  static char result[2048];
  MEMORYSTATUSEX m{};
  m.dwLength = sizeof(m);
  PROCESS_MEMORY_COUNTERS_EX p{};
  if (!GlobalMemoryStatusEx(&m) || !GetProcessMemoryInfo(GetCurrentProcess(),
          reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&p), sizeof(p)))
    return "memory unavailable";
  size_t used = snprintf(result, sizeof(result),
      "mem private=%llu ws=%llu available=%llu commitFree=%llu",
      (unsigned long long)p.PrivateUsage, (unsigned long long)p.WorkingSetSize,
      m.ullAvailPhys, m.ullAvailPageFile);
  IDXGIFactory1* f = nullptr;
  if (SUCCEEDED(CreateDXGIFactory1(IID_PPV_ARGS(&f)))) {
    IDXGIAdapter1* a = nullptr;
    for (UINT i = 0; used + 192 < sizeof(result) &&
         f->EnumAdapters1(i, &a) == S_OK; ++i) {
      DXGI_ADAPTER_DESC1 desc{};
      IDXGIAdapter3* a3 = nullptr;
      if (SUCCEEDED(a->GetDesc1(&desc)) &&
          SUCCEEDED(a->QueryInterface(IID_PPV_ARGS(&a3)))) {
        DXGI_QUERY_VIDEO_MEMORY_INFO v{}, s{};
        if (SUCCEEDED(a3->QueryVideoMemoryInfo(0,DXGI_MEMORY_SEGMENT_GROUP_LOCAL,&v))) {
          const auto shared = a3->QueryVideoMemoryInfo(0,DXGI_MEMORY_SEGMENT_GROUP_NON_LOCAL,&s);
          used += snprintf(result + used, sizeof(result) - used,
              " gpu%u=%04x:%04x local=%llu budget=%llu nonlocal=%lld capacity=%llu",
              i,desc.VendorId,desc.DeviceId,v.CurrentUsage,v.Budget,
              SUCCEEDED(shared) ? (long long)s.CurrentUsage : -1LL,
              (unsigned long long)desc.DedicatedVideoMemory);
        }
        a3->Release();
      }
      a->Release();
    }
    f->Release();
  }
  return result;
}
