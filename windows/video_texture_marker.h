#pragma once

#include <d3d11.h>
#include <wrl.h>

namespace sameeri {

// This private candidate has no user pixels. The first real video frame
// must replace the marker before its registration reaches the player UI.
inline bool PrepareMarker(ID3D11Device* device, ID3D11DeviceContext* context,
                          ID3D11Texture2D* texture) {
  Microsoft::WRL::ComPtr<ID3D11RenderTargetView> view;
  if (FAILED(device->CreateRenderTargetView(texture, nullptr, &view))) {
    return false;
  }
  constexpr FLOAT marker[4] = {0.f, 1.f, 0.f, 1.f};
  context->ClearRenderTargetView(view.Get(), marker);
  context->Flush();
  return SUCCEEDED(device->GetDeviceRemovedReason());
}

}  // namespace sameeri
