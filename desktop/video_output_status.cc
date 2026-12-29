#include "video_output_status.h"

#include <algorithm>
#include <cctype>
#include <mutex>
#include <string>
#include <unordered_map>
#include <utility>

namespace {
std::mutex outputs_mutex;
std::unordered_map<int64_t, sameeri::OutputStatus> outputs;
}  // namespace

namespace sameeri {
void RegisterOutput(int64_t id, OutputStatus status) {
  if (id <= 0 || !status) return;
  std::lock_guard<std::mutex> lock(outputs_mutex);
  outputs[id] = std::move(status);
}

void ForgetOutput(int64_t id) {
  if (id <= 0) return;
  std::lock_guard<std::mutex> lock(outputs_mutex);
  outputs.erase(id);
}

OutputStatus FindOutput(int64_t id) {
  std::lock_guard<std::mutex> lock(outputs_mutex);
  const auto output = outputs.find(id);
  return output == outputs.end() ? nullptr : output->second;
}

bool IsHardwareRenderer(const char* renderer) {
  if (!renderer || !*renderer) return false;
  std::string name(renderer);
  std::transform(name.begin(), name.end(), name.begin(), [](unsigned char c) {
    return static_cast<char>(std::tolower(c));
  });
  for (const auto* software :
       {"llvmpipe", "softpipe", "swrast", "swiftshader", "software rasterizer",
        "basic render driver", "warp"}) {
    if (name.find(software) != std::string::npos) return false;
  }
  return true;
}
}  // namespace sameeri

extern "C" SAMEERI_VIDEO_EXPORT int64_t SameeriVideoOutputState(int64_t id) {
  const auto output = sameeri::FindOutput(id);
  if (!output) return 0;
  if (!output->gpu) return -1;
  return (output->delivered.load() + 1) * 2 + (output->budget_limited ? 1 : 0);
}
