#pragma once

#include <chrono>
#include <cstdint>
#include <functional>
#include <mutex>
#include <utility>

namespace sameeri {

using TextureClock = std::chrono::steady_clock;
enum class ProbeResult { pending, verified, failed };

// A reply may arrive on the platform thread after a resize or disposal.
// Cancelling under the same lock drains any wakeup already in progress.
// The messenger retains only a weak reference to this generation.
class TextureProbe {
 public:
  explicit TextureProbe(std::function<void()> wake,
                        TextureClock::time_point now = TextureClock::now())
      : deadline_(now + std::chrono::milliseconds(2500)),
        wake_(std::move(wake)) {}

  void Complete(bool verified,
                TextureClock::time_point now = TextureClock::now()) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (result_ != ProbeResult::pending || !wake_) return;
    result_ = verified && now < deadline_ ? ProbeResult::verified
                                          : ProbeResult::failed;
    wake_();
    wake_ = nullptr;
  }

  ProbeResult Result(TextureClock::time_point now = TextureClock::now()) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (result_ == ProbeResult::pending && now >= deadline_) {
      result_ = ProbeResult::failed;
      wake_ = nullptr;
    }
    return result_;
  }

  void Cancel() {
    std::lock_guard<std::mutex> lock(mutex_);
    result_ = ProbeResult::failed;
    wake_ = nullptr;
  }

 private:
  std::mutex mutex_;
  const TextureClock::time_point deadline_;
  ProbeResult result_ = ProbeResult::pending;
  std::function<void()> wake_;
};

// Bound retries for each requested size, independently of frame rate and
// Anime4K. Even a permanently failing driver cannot create textures forever.
class ResizeRetries {
 public:
  bool CanTry(int64_t width, int64_t height,
              TextureClock::time_point now = TextureClock::now()) {
    if (width != width_ || height != height_) {
      Reset();
      width_ = width;
      height_ = height;
    }
    return failures_ < 4 && now >= retry_after_;
  }

  void Failed(TextureClock::time_point now = TextureClock::now()) {
    if (failures_ < 4) {
      retry_after_ = now + std::chrono::seconds(1 << failures_);
      ++failures_;
    }
  }

  void Reset() {
    width_ = height_ = 0;
    failures_ = 0;
    retry_after_ = {};
  }

 private:
  int64_t width_ = 0, height_ = 0;
  int failures_ = 0;
  TextureClock::time_point retry_after_{};
};

}  // namespace sameeri
