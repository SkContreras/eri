// Short-lived CPU worker. The only input image is a normalized PNG on stdin.
// No plugins, network, on-disk images or persistent ONNX session.
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <glib.h>
#include <onnxruntime_cxx_api.h>
#include <signal.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <unistd.h>

#include <array>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

namespace {
constexpr size_t kMaxImageBytes = 4 * 1024 * 1024;
constexpr size_t kModelBytes = 205830558;
constexpr char kModelSha[] =
    "d3975e62f8995a629fde213988b188bffed0c5adb89897a5c1c35fcd72143b66";
constexpr size_t kLabels = 70527;
constexpr int kBadImage = 2;
constexpr int kBadModel = 3;
constexpr int kUnavailable = 4;

bool ReadPixels(std::vector<uint8_t>& pixels, std::array<int64_t, 4>& shape) {
  std::vector<uint8_t> bytes(kMaxImageBytes + 1);
  const size_t size = std::fread(bytes.data(), 1, bytes.size(), stdin);
  if (std::ferror(stdin) || size > kMaxImageBytes || size < 33 ||
      std::memcmp(bytes.data(), "\x89PNG\r\n\x1a\n\0\0\0\rIHDR", 16) != 0) {
    return false;
  }
  guint32 width, height;
  std::memcpy(&width, bytes.data() + 16, 4);
  std::memcpy(&height, bytes.data() + 20, 4);
  const int w = GUINT32_FROM_BE(width);
  const int h = GUINT32_FROM_BE(height);
  if (w < 1 || w > 960 || h < 1 || h > 960) return false;

  std::unique_ptr<GdkPixbufLoader, decltype(&g_object_unref)> loader(
      gdk_pixbuf_loader_new_with_type("png", nullptr), g_object_unref);
  if (!loader) return false;
  const bool loaded =
      gdk_pixbuf_loader_write(loader.get(), bytes.data(), size, nullptr);
  if (!gdk_pixbuf_loader_close(loader.get(), nullptr) || !loaded) return false;
  GdkPixbuf* pix = gdk_pixbuf_loader_get_pixbuf(loader.get());
  if (!pix || gdk_pixbuf_get_width(pix) != w ||
      gdk_pixbuf_get_height(pix) != h ||
      gdk_pixbuf_get_bits_per_sample(pix) != 8) {
    return false;
  }
  const int channels = gdk_pixbuf_get_n_channels(pix);
  if (channels != 3 && channels != 4) return false;
  shape = {1, h, w, 3};
  pixels.resize(w * h * 3);
  auto* dst = pixels.data();
  for (int y = 0; y < h; ++y) {
    const auto* src =
        gdk_pixbuf_read_pixels(pix) + y * gdk_pixbuf_get_rowstride(pix);
    for (int x = 0; x < w; ++x, src += channels) {
      const int a = channels == 4 ? src[3] : 255;
      for (int c = 0; c < 3; ++c) {
        *dst++ = (src[c] * a + 255 * (255 - a) + 127) / 255;
      }
    }
  }
  return true;
}

int Recognize(const char* path) {
  std::array<int64_t, 4> shape;
  std::vector<uint8_t> pixels;
  if (!ReadPixels(pixels, shape)) return kBadImage;

  // Read the pinned model in bounded blocks. Re-open the same descriptor
  // through procfs so ORT can stream it without a second full copy in RAM.
  std::unique_ptr<FILE, decltype(&std::fclose)> file(std::fopen(path, "rb"),
                                                     std::fclose);
  if (!file) return kBadModel;
  std::unique_ptr<GChecksum, decltype(&g_checksum_free)> digest(
      g_checksum_new(G_CHECKSUM_SHA256), g_checksum_free);
  std::array<guchar, 65536> chunk;
  size_t total = 0;
  while (const size_t n =
             std::fread(chunk.data(), 1, chunk.size(), file.get())) {
    total += n;
    if (total > kModelBytes) return kBadModel;
    g_checksum_update(digest.get(), chunk.data(), n);
  }
  if (std::ferror(file.get()) || total != kModelBytes ||
      std::strcmp(g_checksum_get_string(digest.get()), kModelSha) != 0) {
    return kBadModel;
  }
  const auto model = "/proc/self/fd/" + std::to_string(fileno(file.get()));

  Ort::Env env(ORT_LOGGING_LEVEL_FATAL, "eri_character");
  env.DisableTelemetryEvents();
  Ort::SessionOptions options;
  options.SetIntraOpNumThreads(2);
  options.SetInterOpNumThreads(1);
  options.DisableCpuMemArena();
  options.SetGraphOptimizationLevel(
      GraphOptimizationLevel::ORT_ENABLE_EXTENDED);
  Ort::Session session(env, model.c_str(), options);
  file.reset();
  const auto memory =
      Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
  auto input = Ort::Value::CreateTensor<uint8_t>(
      memory, pixels.data(), pixels.size(), shape.data(), shape.size());
  const char* inputs[] = {"input"};
  const char* outputs[] = {"refined_probs"};
  auto result =
      session.Run(Ort::RunOptions{nullptr}, inputs, &input, 1, outputs, 1);
  const auto info = result.front().GetTensorTypeAndShapeInfo();
  if (info.GetElementCount() != kLabels ||
      info.GetElementType() != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) {
    return kBadModel;
  }
  // Fixed length little-endian float32 on Linux x86-64. Only Dart resolves
  // character and franchise IDs; general tags are never shown to the user.
  const float* scores = result.front().GetTensorData<float>();
  return std::fwrite(scores, sizeof(float), kLabels, stdout) == kLabels &&
                 std::fflush(stdout) == 0
             ? 0
             : kUnavailable;
}
}  // namespace

int main(int argc, char** argv) {
  if (argc != 2) return kUnavailable;
  const rlimit no_core = {0, 0};
  setrlimit(RLIMIT_CORE, &no_core);
  prctl(PR_SET_PDEATHSIG, SIGKILL);
  if (getppid() == 1) return kUnavailable;
  alarm(60);
  try {
    return Recognize(argv[1]);
  } catch (...) {
    return kUnavailable;
  }
}
