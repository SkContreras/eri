#pragma once

#include <d3d11.h>
#include <wrl.h>

#include <cstdint>
#include <memory>

#include "video_texture_marker.h"

// mpv still decodes and renders in software. Only the last copy into the
// Flutter compositor uses D3D. Keep a single staging allocation per size
// instead of redefining the raster thread's GL texture on every frame.
class SoftwareUpload {
  template <typename T>
  using Ptr = Microsoft::WRL::ComPtr<T>;

 public:
  static std::unique_ptr<SoftwareUpload> Create(
      IDXGIAdapter* adapter, UINT width, UINT height,
      const SoftwareUpload* previous = nullptr) {
    if (!adapter || !width || !height) return nullptr;
    auto next = std::make_unique<SoftwareUpload>();
    if (previous) {
      next->device_ = previous->device_;
      next->context_ = previous->context_;
    } else if (FAILED(D3D11CreateDevice(
                   adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr,
                   D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0,
                   D3D11_SDK_VERSION, &next->device_, nullptr,
                   &next->context_))) {
      return nullptr;
    }
    D3D11_TEXTURE2D_DESC desc{};
    desc.Width = width;
    desc.Height = height;
    desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
    desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
    desc.MiscFlags = D3D11_RESOURCE_MISC_SHARED;
    Ptr<IDXGIResource> resource;
    if (FAILED(next->device_->CreateTexture2D(&desc, nullptr, &next->texture_)) ||
        FAILED(next->texture_.As(&resource)) ||
        FAILED(resource->GetSharedHandle(&next->handle_)) || !next->handle_) {
      return nullptr;
    }
    desc.Usage = D3D11_USAGE_STAGING;
    desc.BindFlags = desc.MiscFlags = 0;
    desc.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    if (FAILED(next->device_->CreateTexture2D(&desc, nullptr, &next->staging_))) {
      return nullptr;
    }
    next->width_ = width;
    next->height_ = height;
    return next;
  }

  HANDLE handle() const { return handle_; }
  Ptr<ID3D11Texture2D> shared_texture() const { return texture_; }

  bool PrepareMarker() {
    return sameeri::PrepareMarker(device_.Get(), context_.Get(), texture_.Get());
  }

  bool Write(const uint8_t* rgb) {
    D3D11_MAPPED_SUBRESOURCE map{};
    if (FAILED(context_->Map(staging_.Get(), 0, D3D11_MAP_WRITE, 0, &map))) {
      return false;
    }
    // mpv's rgb0 padding is unspecified. Flutter expects opaque BGRA.
    for (UINT y = 0; y < height_; ++y) {
      auto* dst = static_cast<uint8_t*>(map.pData) + size_t(y) * map.RowPitch;
      for (UINT x = 0; x < width_; ++x, rgb += 4, dst += 4) {
        dst[0] = rgb[2];
        dst[1] = rgb[1];
        dst[2] = rgb[0];
        dst[3] = 255;
      }
    }
    context_->Unmap(staging_.Get(), 0);
    context_->CopyResource(texture_.Get(), staging_.Get());
    context_->Flush();
    return SUCCEEDED(device_->GetDeviceRemovedReason());
  }

 private:
  Ptr<ID3D11Device> device_;
  Ptr<ID3D11DeviceContext> context_;
  Ptr<ID3D11Texture2D> staging_, texture_;
  HANDLE handle_ = nullptr;
  UINT width_ = 0, height_ = 0;
};
