#include "flutter_window.h"

#include <optional>
#include <cstdint>
#include <cstring>
#include <vector>
#include <flutter/standard_method_codec.h>
#include <desktop_multi_window/desktop_multi_window_plugin.h>

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr size_t kSceneClipboardLimit = 24u * 1024u * 1024u;

struct ClipboardGuard {
  ~ClipboardGuard() { CloseClipboard(); }
};

std::optional<std::vector<uint8_t>> ReadSceneClipboardImage() {
  if (!OpenClipboard(nullptr)) return std::nullopt;
  ClipboardGuard guard;
  const UINT png_format = RegisterClipboardFormatW(L"PNG");
  if (png_format != 0 && IsClipboardFormatAvailable(png_format)) {
    HGLOBAL handle = GetClipboardData(png_format);
    if (handle != nullptr) {
      const SIZE_T size = GlobalSize(handle);
      if (size > 0 && size <= kSceneClipboardLimit) {
        const auto* data = static_cast<const uint8_t*>(GlobalLock(handle));
        if (data != nullptr) {
          std::vector<uint8_t> result(data, data + size);
          GlobalUnlock(handle);
          return result;
        }
      }
    }
  }
  // Windows can synthesize a CF_BITMAP from CF_DIB/CF_DIBV5. Encode
  // a bounded 24-bit BMP for Flutter to normalize, without copying a file.
  HBITMAP handle = static_cast<HBITMAP>(GetClipboardData(CF_BITMAP));
  if (handle == nullptr) return std::nullopt;
  BITMAP bitmap{};
  if (GetObjectW(handle, sizeof(bitmap), &bitmap) == 0 ||
      bitmap.bmWidth <= 0 || bitmap.bmHeight <= 0 ||
      bitmap.bmWidth > 16384 || bitmap.bmHeight > 16384) return std::nullopt;
  const uint64_t stride = (static_cast<uint64_t>(bitmap.bmWidth) * 3u + 3u) & ~uint64_t{3};
  const uint64_t pixels = stride * static_cast<uint64_t>(bitmap.bmHeight);
  constexpr size_t header = sizeof(BITMAPFILEHEADER) + sizeof(BITMAPINFOHEADER);
  if (pixels > kSceneClipboardLimit - header) return std::nullopt;
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = bitmap.bmWidth;
  info.bmiHeader.biHeight = bitmap.bmHeight;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 24;
  info.bmiHeader.biCompression = BI_RGB;
  info.bmiHeader.biSizeImage = static_cast<DWORD>(pixels);
  std::vector<uint8_t> bytes(header + static_cast<size_t>(pixels));
  HDC dc = GetDC(nullptr);
  if (dc == nullptr) return std::nullopt;
  const int rows = GetDIBits(dc, handle, 0, static_cast<UINT>(bitmap.bmHeight),
      bytes.data() + header, &info, DIB_RGB_COLORS);
  ReleaseDC(nullptr, dc);
  if (rows != bitmap.bmHeight) return std::nullopt;
  BITMAPFILEHEADER file{};
  file.bfType = 0x4d42;
  file.bfSize = static_cast<DWORD>(bytes.size());
  file.bfOffBits = static_cast<DWORD>(header);
  std::memcpy(bytes.data(), &file, sizeof(file));
  std::memcpy(bytes.data() + sizeof(file), &info.bmiHeader, sizeof(info.bmiHeader));
  return bytes;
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
  clipboard_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "sameeri/anime_scene_clipboard",
      &flutter::StandardMethodCodec::GetInstance());
  clipboard_channel_->SetMethodCallHandler(
      [](const auto& call, auto result) {
        if (call.method_name() != "readImage") {
          result->NotImplemented();
          return;
        }
        try {
          auto image = ReadSceneClipboardImage();
          if (image.has_value()) {
            result->Success(flutter::EncodableValue(std::move(*image)));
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
