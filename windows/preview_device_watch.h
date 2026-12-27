#pragma once

#include <windows.h>
#include <d3d11_4.h>
#include <wrl/client.h>

#include <functional>
#include <utility>

namespace sameeri {

// One-shot device notification. A device can stop delivering frames entirely,
// so listening only to FrameArrived would miss the most serious failures.
class PreviewDeviceWatch {
 public:
  PreviewDeviceWatch() = default;
  PreviewDeviceWatch(const PreviewDeviceWatch&) = delete;
  PreviewDeviceWatch& operator=(const PreviewDeviceWatch&) = delete;
  ~PreviewDeviceWatch() { Stop(); }

  bool Start(ID3D11Device* device, std::function<void()> notify) {
    Stop();
    if (!device || FAILED(device->QueryInterface(IID_PPV_ARGS(&device_))))
      return false;
    event_ = ::CreateEventW(nullptr, FALSE, FALSE, nullptr);
    if (!event_ || FAILED(device_->RegisterDeviceRemovedEvent(event_, &cookie_))) {
      Stop();
      return false;
    }
    registered_ = true;
    notify_ = std::move(notify);
    wait_ = ::CreateThreadpoolWait(Signaled, this, nullptr);
    if (!wait_) {
      Stop();
      return false;
    }
    ::SetThreadpoolWait(wait_, event_, nullptr);
    return true;
  }

  void Stop() {
    if (wait_) {
      ::SetThreadpoolWait(wait_, nullptr, nullptr);
      ::WaitForThreadpoolWaitCallbacks(wait_, TRUE);
      ::CloseThreadpoolWait(wait_);
      wait_ = nullptr;
    }
    if (registered_) {
      device_->UnregisterDeviceRemoved(cookie_);
      registered_ = false;
    }
    if (event_) {
      ::CloseHandle(event_);
      event_ = nullptr;
    }
    device_.Reset();
    notify_ = nullptr;
  }

 private:
  static void CALLBACK Signaled(PTP_CALLBACK_INSTANCE, void* context,
                                PTP_WAIT, TP_WAIT_RESULT) {
    // Only post to the platform thread. Never block on it or touch COM here.
    static_cast<PreviewDeviceWatch*>(context)->notify_();
  }

  Microsoft::WRL::ComPtr<ID3D11Device4> device_;
  HANDLE event_ = nullptr;
  DWORD cookie_ = 0;
  bool registered_ = false;
  PTP_WAIT wait_ = nullptr;
  std::function<void()> notify_;
};

}  // namespace sameeri
