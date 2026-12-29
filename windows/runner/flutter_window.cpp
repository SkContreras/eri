#include "flutter_window.h"

#include <algorithm>
#include <optional>
#include <cstdint>
#include <cstring>
#include <utility>
#include <vector>
#include <flutter/standard_method_codec.h>
#include <desktop_multi_window/desktop_multi_window_plugin.h>
#include <flutter_inappwebview_windows/flutter_inappwebview_windows_plugin_c_api.h>

#include "flutter/generated_plugin_registrant.h"

extern "C" __declspec(dllimport) void SameeriDetachMainWindow();
std::shared_ptr<EpisodeWeb> RegisterEpisodeWeb(flutter::BinaryMessenger*, HWND);

namespace {
constexpr size_t kSceneClipboardLimit = 24u * 1024u * 1024u;
constexpr int kSceneClipboardMaxSide = 960;

struct SceneClipboardImage {
  std::vector<uint8_t> bytes;
  const char* error = nullptr;
};

struct ClipboardGuard {
  ~ClipboardGuard() { CloseClipboard(); }
};

struct ClipboardDataLock {
  explicit ClipboardDataLock(HGLOBAL value)
      : handle(value), data(static_cast<const uint8_t*>(GlobalLock(value))) {}
  ~ClipboardDataLock() {
    if (data != nullptr) GlobalUnlock(handle);
  }
  HGLOBAL handle;
  const uint8_t* data;
};

struct MemoryDcGuard {
  HDC handle = CreateCompatibleDC(nullptr);
  ~MemoryDcGuard() {
    if (handle != nullptr) DeleteDC(handle);
  }
};

struct BitmapGuard {
  HBITMAP handle;
  ~BitmapGuard() {
    if (handle != nullptr) DeleteObject(handle);
  }
};

struct SelectedBitmapGuard {
  SelectedBitmapGuard(HDC value, HBITMAP bitmap)
      : dc(value), previous(SelectObject(value, bitmap)) {}
  ~SelectedBitmapGuard() {
    if (valid()) SelectObject(dc, previous);
  }
  bool valid() const { return previous != nullptr && previous != HGDI_ERROR; }
  HDC dc;
  HGDIOBJ previous;
};

bool SceneDimensionsAllowed(uint64_t width, uint64_t height) {
  return width > 0 && height > 0 && width <= 16384 && height <= 16384 &&
         width * height <= 32000000;
}

uint32_t ReadPngUint32(const uint8_t* data) {
  return (static_cast<uint32_t>(data[0]) << 24) |
         (static_cast<uint32_t>(data[1]) << 16) |
         (static_cast<uint32_t>(data[2]) << 8) | data[3];
}

// Publish only the normalized PNG selected by the user. Ownership passes
// to Windows on success. Do not clear the clipboard if allocation fails.
bool CopySceneFrame(HWND window, const std::vector<uint8_t>& bytes) {
  const UINT format = RegisterClipboardFormatW(L"PNG");
  if (!window || !format || bytes.empty() || bytes.size() > 4u * 1024u * 1024u) {
    return false;
  }
  HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, bytes.size());
  if (!memory) return false;
  void* destination = GlobalLock(memory);
  if (!destination) {
    GlobalFree(memory);
    return false;
  }
  std::memcpy(destination, bytes.data(), bytes.size());
  GlobalUnlock(memory);
  if (OpenClipboard(window)) {
    ClipboardGuard guard;
    if (EmptyClipboard() && SetClipboardData(format, memory)) return true;
  }
  GlobalFree(memory);
  return false;
}

SceneClipboardImage ReadSceneClipboardImage() {
  if (!OpenClipboard(nullptr)) return {{}, "clipboard_unavailable"};
  ClipboardGuard guard;
  const UINT png_format = RegisterClipboardFormatW(L"PNG");
  const char* png_error =
      png_format == 0 ? "clipboard_unavailable" : nullptr;
  if (png_format != 0 && IsClipboardFormatAvailable(png_format)) {
    png_error = "clipboard_unavailable";
    HGLOBAL handle = GetClipboardData(png_format);
    if (handle != nullptr) {
      const SIZE_T size = GlobalSize(handle);
      if (size > kSceneClipboardLimit) {
        png_error = "image_size";
      } else if (size >= 33) {
        ClipboardDataLock lock(handle);
        constexpr uint8_t signature[] = {137, 80, 78, 71, 13, 10, 26, 10};
        if (lock.data != nullptr &&
            std::memcmp(lock.data, signature, sizeof(signature)) == 0 &&
            ReadPngUint32(lock.data + 8) == 13 &&
            std::memcmp(lock.data + 12, "IHDR", 4) == 0) {
          if (SceneDimensionsAllowed(ReadPngUint32(lock.data + 16),
                                     ReadPngUint32(lock.data + 20))) {
            // PNG is already encoded. Dart decodes and normalizes this path.
            return {std::vector<uint8_t>(lock.data, lock.data + size), nullptr};
          }
          png_error = "image_size";
        }
      }
    }
  }
  // Windows can synthesize CF_BITMAP from CF_DIB/CF_DIBV5. Resize before
  // encoding so a valid 4K/5K screenshot does not exceed the transfer limit.
  HBITMAP handle = static_cast<HBITMAP>(GetClipboardData(CF_BITMAP));
  if (handle == nullptr) {
    if (png_error != nullptr) return {{}, png_error};
    if (IsClipboardFormatAvailable(CF_BITMAP) ||
        IsClipboardFormatAvailable(CF_DIB) ||
        IsClipboardFormatAvailable(CF_DIBV5)) {
      return {{}, "clipboard_unavailable"};
    }
    return {};
  }
  BITMAP bitmap{};
  if (GetObjectW(handle, sizeof(bitmap), &bitmap) == 0) {
    return {{}, "clipboard_unavailable"};
  }
  if (!SceneDimensionsAllowed(static_cast<uint64_t>(bitmap.bmWidth),
                              static_cast<uint64_t>(bitmap.bmHeight))) {
    return {{}, "image_size"};
  }
  int width = static_cast<int>(bitmap.bmWidth);
  int height = static_cast<int>(bitmap.bmHeight);
  const int longest = std::max(width, height);
  if (longest > kSceneClipboardMaxSide) {
    width = std::max(1, width * kSceneClipboardMaxSide / longest);
    height = std::max(1, height * kSceneClipboardMaxSide / longest);
  }
  const uint64_t stride =
      (static_cast<uint64_t>(width) * 3u + 3u) & ~uint64_t{3};
  const uint64_t pixels = stride * static_cast<uint64_t>(height);
  constexpr size_t header = sizeof(BITMAPFILEHEADER) + sizeof(BITMAPINFOHEADER);
  if (pixels > kSceneClipboardLimit - header) return {{}, "image_size"};
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 24;
  info.bmiHeader.biCompression = BI_RGB;
  info.bmiHeader.biSizeImage = static_cast<DWORD>(pixels);

  MemoryDcGuard source_dc;
  MemoryDcGuard target_dc;
  if (source_dc.handle == nullptr || target_dc.handle == nullptr) {
    return {{}, "clipboard_unavailable"};
  }
  void* bitmap_pixels = nullptr;
  BitmapGuard scaled{CreateDIBSection(target_dc.handle, &info, DIB_RGB_COLORS,
                                     &bitmap_pixels, nullptr, 0)};
  if (scaled.handle == nullptr || bitmap_pixels == nullptr) {
    return {{}, "clipboard_unavailable"};
  }
  // Clear row padding as well as pixels before writing the serialized BMP.
  std::memset(bitmap_pixels, 0, static_cast<size_t>(pixels));
  SelectedBitmapGuard source_selection(source_dc.handle, handle);
  SelectedBitmapGuard target_selection(target_dc.handle, scaled.handle);
  if (!source_selection.valid() || !target_selection.valid() ||
      SetStretchBltMode(target_dc.handle, HALFTONE) == 0 ||
      !SetBrushOrgEx(target_dc.handle, 0, 0, nullptr) ||
      !StretchBlt(target_dc.handle, 0, 0, width, height, source_dc.handle, 0, 0,
                  bitmap.bmWidth, bitmap.bmHeight, SRCCOPY) ||
      !GdiFlush()) {
    return {{}, "clipboard_unavailable"};
  }

  std::vector<uint8_t> bytes(header + static_cast<size_t>(pixels));
  std::memcpy(bytes.data() + header, bitmap_pixels, static_cast<size_t>(pixels));
  BITMAPFILEHEADER file{};
  file.bfType = 0x4d42;
  file.bfSize = static_cast<DWORD>(bytes.size());
  file.bfOffBits = static_cast<DWORD>(header);
  std::memcpy(bytes.data(), &file, sizeof(file));
  std::memcpy(bytes.data() + sizeof(file), &info.bmiHeader, sizeof(info.bmiHeader));
  return {std::move(bytes), nullptr};
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  // Register only when a profile actually uses the isolated AnimeThemes browser.
  themes_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "sameeri/themes_browser",
      &flutter::StandardMethodCodec::GetInstance());
  themes_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "initialize") {
      result->NotImplemented();
      return;
    }
    if (!themes_registered_) {
      FlutterInappwebviewWindowsPluginCApiRegisterWithRegistrar(
          flutter_controller_->engine()->GetRegistrarForPlugin(
              "FlutterInappwebviewWindowsPluginCApi"));
      themes_registered_ = true;
    }
    result->Success();
  });
  episode_web_ = RegisterEpisodeWeb(flutter_controller_->engine()->messenger(),
      flutter_controller_->view()->GetNativeWindow());
  clipboard_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "sameeri/anime_scene_clipboard",
      &flutter::StandardMethodCodec::GetInstance());
  clipboard_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() == "copyFrame") {
          const auto* frame = std::get_if<std::vector<uint8_t>>(call.arguments());
          if (frame && CopySceneFrame(GetHandle(), *frame)) {
            result->Success();
          } else {
            result->Error("clipboard_unavailable");
          }
          return;
        }
        if (call.method_name() != "readImage") {
          result->NotImplemented();
          return;
        }
        try {
          auto image = ReadSceneClipboardImage();
          if (image.error != nullptr) {
            result->Error(image.error);
          } else if (!image.bytes.empty()) {
            result->Success(flutter::EncodableValue(std::move(image.bytes)));
          } else {
            result->Success();
          }
        } catch (...) {
          result->Error("clipboard_unavailable");
        }
      });
  DesktopMultiWindowSetWindowCreatedCallback([](void* controller) {
    auto* view = static_cast<flutter::FlutterViewController*>(controller);
    RegisterPlugins(view->engine());
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    DesktopMultiWindowSetWindowCreatedCallback(nullptr);
    SameeriDetachMainWindow();
    episode_web_.reset();
    themes_channel_.reset();
    clipboard_channel_.reset();
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
