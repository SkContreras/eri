// Test double. No D3D runtime or real GPU calls.
#pragma once
#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <functional>
#include <memory>
#include <vector>
static constexpr int D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION = 16384;
using HANDLE = void*;
inline const char* glGetString(int) { return "Mock/Hardware"; }
inline void* eglGetProcAddress(const char*) { return nullptr; }
enum { GL_NO_ERROR, GL_RENDERER, GL_RGBA, GL_UNSIGNED_BYTE };
inline int glGetError() { return GL_NO_ERROR; }
inline void glReadPixels(int, int, int w, int h, int, int, void* p) {
  std::memset(p, 0xff, w * h * 4);
}
class ANGLESurfaceManager {
 public:
  static inline bool refuse = false, budget = false, failRead = false;
  static inline int preparations = 0;
  using SharedTexture = std::shared_ptr<int>;
  int32_t w, h;
  SharedTexture texture;
  ANGLESurfaceManager(int32_t width, int32_t height)
      : w(width), h(height), texture(std::make_shared<int>(1)) {}
  int32_t width() const { return w; }
  int32_t height() const { return h; }
  HANDLE handle() const { return texture.get(); }
  SharedTexture shared_texture() const { return texture; }
  bool MakeCurrent(bool) { return true; }
  bool PrepareTarget(int32_t, int32_t, SharedTexture& target, HANDLE& handle,
                     bool& limited) {
    ++preparations;
    limited = budget;
    if (refuse || budget) return false;
    target = std::make_shared<int>(preparations);
    handle = target.get();
    return true;
  }
  bool SetSize(int32_t width, int32_t height,
               const std::function<bool()>& publish,
               SharedTexture verified = nullptr) {
    auto old = *this;
    w = width;
    h = height;
    if (verified) texture = verified;
    if (publish()) return true;
    *this = old;
    return false;
  }
  void Draw(std::function<void()> callback) { callback(); }
  bool Read() { return !failRead; }
};

using UINT = unsigned int;
struct IDXGIAdapter {};
namespace Microsoft::WRL {
template <typename T>
class ComPtr {
 public:
  explicit operator bool() const { return ptr_ != nullptr; }
  T* Get() const { return ptr_; }
  void Reset() { ptr_ = nullptr; }
  void Attach(T* ptr) { ptr_ = ptr; }

 private:
  T* ptr_ = nullptr;
};
}  // namespace Microsoft::WRL
