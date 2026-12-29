// Standalone Windows test. Compile with the patched angle_surface_manager.cc,
// utils.cc and the same ANGLE, Flutter and Windows headers as the plugin.
#include "angle_surface_manager.h"
#include "sameeri_software_upload.h"
#include "sameeri_video_memory.h"
#include <cstdio>
#include <stdexcept>

#define REQUIRE(x) do { if (!(x)) throw std::runtime_error(#x); } while (0)

void TestLeases() {
  const FlutterDesktopPixelBuffer* last = nullptr;
  {
    SoftwareFrames frames(640, 360);
    REQUIRE(!frames.Acquire());
    auto publish = [&](uint8_t value) {
      auto pixels = frames.Begin();
      REQUIRE(pixels);
      pixels[0] = value;
      frames.Publish(std::move(pixels));
      return frames.Acquire();
    };
    auto first = publish(1);
    auto second = publish(2);
    last = publish(3);
    REQUIRE(first && second && last);
    REQUIRE(!frames.Begin());
    REQUIRE(first->buffer[0] == 1 && second->buffer[0] == 2);
    const auto* free_slot = first->buffer;
    first->release_callback(first->release_context);
    REQUIRE(frames.Begin().get() == free_slot);
    second->release_callback(second->release_context);
  }
  REQUIRE(last->buffer[0] == 3 && last->width == 640);
  last->release_callback(last->release_context);
}

void TestUpload(ID3D11Texture2D* compositor) {
  using Microsoft::WRL::ComPtr;
  ComPtr<ID3D11Device> device;
  compositor->GetDevice(&device);
  ComPtr<IDXGIDevice> dxgi;
  ComPtr<IDXGIAdapter> adapter;
  REQUIRE(SUCCEEDED(device.As(&dxgi)));
  REQUIRE(SUCCEEDED(dxgi->GetAdapter(&adapter)));
  REQUIRE(!SoftwareUpload::Create(nullptr, 19, 7));
  REQUIRE(!SoftwareUpload::Create(adapter.Get(), 0, 7));

  // Odd dimensions exercise padded row pitches. Read from the compositor's
  // device, not from the producer, after the producer has been destroyed.
  auto upload = SoftwareUpload::Create(adapter.Get(), 19, 7);
  REQUIRE(upload);
  const auto handle = upload->handle();
  auto owner = upload->shared_texture();
  std::array<uint8_t, 19 * 7 * 4> pixels{};
  for (uint8_t i = 0; i < 64; ++i) {
    pixels[0] = i;
    pixels[pixels.size() - 2] = 230;
    REQUIRE(upload->Write(pixels.data()));
    REQUIRE(upload->handle() == handle);
  }
  auto replacement = SoftwareUpload::Create(adapter.Get(), 32, 16, upload.get());
  REQUIRE(replacement && replacement->handle() != handle);
  upload.reset();
  replacement.reset();
  ComPtr<ID3D11Texture2D> imported;
  REQUIRE(SUCCEEDED(device->OpenSharedResource(handle, IID_PPV_ARGS(&imported))));
  owner.Reset();
  ComPtr<ID3D11DeviceContext> context;
  device->GetImmediateContext(&context);
  D3D11_TEXTURE2D_DESC desc{};
  imported->GetDesc(&desc);
  REQUIRE(desc.Width == 19 && desc.Height == 7);
  desc.Usage = D3D11_USAGE_STAGING;
  desc.BindFlags = desc.MiscFlags = 0;
  desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  ComPtr<ID3D11Texture2D> staging;
  REQUIRE(SUCCEEDED(device->CreateTexture2D(&desc, nullptr, &staging)));
  context->CopyResource(staging.Get(), imported.Get());
  D3D11_MAPPED_SUBRESOURCE map{};
  REQUIRE(SUCCEEDED(context->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &map)));
  const auto* first = static_cast<const uint8_t*>(map.pData);
  const auto* last = first + 6 * map.RowPitch + 18 * 4;
  const bool correct = first[0] == 0 && first[2] == 63 && first[3] == 255 &&
                       last[0] == 230 && last[2] == 0 && last[3] == 255;
  context->Unmap(staging.Get(), 0);
  REQUIRE(correct);
}

void TestResize() {
  ANGLESurfaceManager video(320, 180);
  TestUpload(video.shared_texture().Get());
  std::puts("PASS CPU upload, stable handle, resize and late import");
  const auto old_handle = video.handle();
  auto read = [&](float value) {
    bool rendered = false;
    video.Draw([&]() {
      glClearColor(value, 0, 0, 1);
      glClear(GL_COLOR_BUFFER_BIT);
      rendered = true;
    });
    REQUIRE(rendered);
    REQUIRE(video.Read());
    auto texture = video.shared_texture();
    Microsoft::WRL::ComPtr<ID3D11Device> device;
    texture->GetDevice(&device);
    Microsoft::WRL::ComPtr<ID3D11DeviceContext> context;
    device->GetImmediateContext(&context);
    D3D11_TEXTURE2D_DESC desc{};
    texture->GetDesc(&desc);
    desc.Usage = D3D11_USAGE_STAGING;
    desc.BindFlags = desc.MiscFlags = 0;
    desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    Microsoft::WRL::ComPtr<ID3D11Texture2D> staging;
    REQUIRE(SUCCEEDED(device->CreateTexture2D(&desc, nullptr, &staging)));
    context->CopyResource(staging.Get(), texture.Get());
    D3D11_MAPPED_SUBRESOURCE map{};
    REQUIRE(SUCCEEDED(context->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &map)));
    const auto red = static_cast<uint8_t*>(map.pData)[2];
    context->Unmap(staging.Get(), 0);
    REQUIRE(red == (value > 0 ? 255 : 0));
  };
  read(1);
  bool attempted = false;
  REQUIRE(!video.SetSize(640, 360, [&]() { attempted = true; return false; }));
  REQUIRE(attempted && video.handle() == old_handle && video.width() == 320);
  read(0);
  REQUIRE(!video.SetSize(640, 360, []() -> bool { throw std::bad_alloc(); }));
  REQUIRE(video.handle() == old_handle && video.height() == 180);
  read(1);
  REQUIRE(!video.SetSize(0, 360, [] { return true; }));
  REQUIRE(!video.SetSize(65536, 360, [] { return true; }));
  ANGLESurfaceManager::SharedTexture candidate;
  HANDLE staged = nullptr;
  bool limited = false;
  REQUIRE(video.PrepareTarget(640, 360, candidate, staged, limited));
  REQUIRE(!limited && staged && old_handle != staged);
  REQUIRE(video.handle() == old_handle && video.width() == 320);
  read(1);
  REQUIRE(!video.SetSize(640, 360, [] { return false; }, candidate));
  REQUIRE(video.handle() == old_handle && video.width() == 320);
  read(0);
  REQUIRE(video.SetSize(640, 360, [] { return true; }, candidate));
  REQUIRE(video.handle() == staged);
  REQUIRE(video.handle() != old_handle && video.height() == 360);
  read(0);
}

int main() {
  try {
    REQUIRE(sameeri::FitsBudget(90, 100, 10));
    REQUIRE(!sameeri::FitsBudget(90, 100, 11));
    REQUIRE(!sameeri::FitsBudget(UINT64_MAX, 100, 10));
    REQUIRE(sameeri::FitsBudget(99, 0, 10));
    TestLeases();
    std::puts("PASS budget and pixel leases");
    TestResize();
    std::puts("PASS rollback, allocation failure, pixel readback and retry");
    return 0;
  } catch (const std::exception& e) {
    std::fprintf(stderr, "FAIL %s\n", e.what());
    return 1;
  }
}
