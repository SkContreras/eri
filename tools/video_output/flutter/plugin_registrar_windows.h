// Expose the test registrar through the same method as the Windows plugin.
#pragma once
#include <flutter/texture_registrar.h>

#include <cassert>
#include <cstring>
#include <string>
namespace flutter {
class PluginRegistrarWindows {
 public:
  TextureRegistrar* registrar;
  TextureRegistrar* texture_registrar() { return registrar; }
};
}  // namespace flutter
