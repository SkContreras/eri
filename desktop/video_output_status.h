#pragma once

#include <atomic>
#include <cstdint>
#include <memory>

namespace sameeri {

// A status belongs to one Flutter texture, never to a process or a decoder.
// A late raster callback can finish on its original generation after removal.
struct VideoOutputStatus {
  explicit VideoOutputStatus(bool uses_gpu) : gpu(uses_gpu) {}
  const bool gpu;
  std::atomic<int64_t> delivered{0};
  std::atomic<bool> budget_limited{false};
};

using OutputStatus = std::shared_ptr<VideoOutputStatus>;
void RegisterOutput(int64_t id, OutputStatus status);
void ForgetOutput(int64_t id);
OutputStatus FindOutput(int64_t id);
bool IsHardwareRenderer(const char* renderer);

}  // namespace sameeri

// Atomic snapshot for Dart. 0 = unknown, -1 = software. For GPU outputs,
// the low bit records a DXGI budget refusal and the upper bits encode
// the delivered frame number plus one, so even frame 0 is unambiguous.
#ifdef _WIN32
#define SAMEERI_VIDEO_EXPORT __declspec(dllexport)
#else
#define SAMEERI_VIDEO_EXPORT __attribute__((visibility("default")))
#endif
extern "C" SAMEERI_VIDEO_EXPORT int64_t SameeriVideoOutputState(int64_t id);
