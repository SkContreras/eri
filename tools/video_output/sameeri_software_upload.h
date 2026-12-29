// Compositor copy test double, separate from software mpv rendering.
#pragma once

#include "angle_surface_manager.h"

class SoftwareUpload {
 public:
  static inline bool write_error = false;
  static inline int writes = 0;

  static std::unique_ptr<SoftwareUpload> Create(IDXGIAdapter* adapter, UINT,
                                                UINT, const SoftwareUpload*) {
    return adapter ? std::make_unique<SoftwareUpload>() : nullptr;
  }

  bool PrepareMarker() { return true; }
  HANDLE handle() const { return target_.get(); }
  ANGLESurfaceManager::SharedTexture shared_texture() const { return target_; }

  bool Write(const uint8_t* frame) {
    ++writes;
    return frame && !write_error;
  }

 private:
  ANGLESurfaceManager::SharedTexture target_ = std::make_shared<int>(1);
};
