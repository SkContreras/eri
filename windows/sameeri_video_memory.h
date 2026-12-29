#pragma once

#include <flutter_texture_registrar.h>

#include <array>
#include <cstdint>
#include <memory>
#include <mutex>
#include <new>
#include <utility>

namespace sameeri {
constexpr bool FitsBudget(uint64_t usage, uint64_t budget, uint64_t bytes) {
  return !budget || (usage <= budget && bytes <= budget - usage);
}
}  // namespace

// One writer on the mpv worker, concurrent readers on Flutter's raster
// thread. Never overwrite the published or a borrowed frame. Allocate
// lazily at actual size, capped at three slots. No waiting for the GPU.
class SoftwareFrames {
  using Pixels = std::shared_ptr<uint8_t[]>;
  struct Lease {
    FlutterDesktopPixelBuffer descriptor{};
    Pixels pixels;
  };
 public:
  SoftwareFrames(size_t w, size_t h) : width_(w), height_(h) {}
  Pixels Begin() {
    for (auto& slot : slots_) {
      // Only the render thread changes published_ or the slots. A reader
      // can only acquire the published slot, never a free one.
      if (!slot) slot.reset(new uint8_t[width_ * height_ * 4]());
      if (slot != published_ && slot.use_count() == 1) return slot;
    }
    return {};
  }
  void Publish(Pixels frame) {
    std::lock_guard<std::mutex> lock(mutex_);
    published_ = std::move(frame);
  }
  const FlutterDesktopPixelBuffer* Acquire() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!published_) return nullptr;
    auto lease = new (std::nothrow) Lease();
    if (!lease) return nullptr;
    lease->pixels = published_;
    auto& d = lease->descriptor;
    d.buffer = lease->pixels.get();
    d.width = width_;
    d.height = height_;
    d.release_context = lease;
    d.release_callback = [](void* p) { delete static_cast<Lease*>(p); };
    return &d;
  }
 private:
  const size_t width_, height_;
  std::array<Pixels, 3> slots_{};
  Pixels published_;
  std::mutex mutex_;
};
