// Real patched VideoOutput, Flutter texture types and command/render queues.
// The simulated registrar can release a descriptor without importing it.
#include <cassert>
#include <chrono>
#include <cstdio>
#include <map>

#include "sameeri_software_upload.h"
#include "video_output.h"

struct mpv_render_context {
  mpv_render_update_fn update;
  void* owner;
};
static mpv_render_context context{};
static std::weak_ptr<sameeri::TextureProbe> duringShutdown;
extern "C" {
int mpv_set_option_string(mpv_handle*, const char*, const char*) { return 0; }
int mpv_render_context_create(mpv_render_context** ctx, mpv_handle*,
                              mpv_render_param*) {
  *ctx = &context;
  return 0;
}
void mpv_render_context_set_update_callback(mpv_render_context* ctx,
                                            mpv_render_update_fn cb,
                                            void* data) {
  if (!cb) {
    // The platform may finish an outstanding import while the worker
    // disconnects mpv. This must never enqueue work beyond its final drain.
    if (auto pending = duringShutdown.lock()) {
      pending->Complete(true);
      assert(pending->Result() == sameeri::ProbeResult::failed);
      duringShutdown.reset();
    }
  }
  ctx->update = cb;
  ctx->owner = data;
}
int mpv_render_context_render(mpv_render_context*, mpv_render_param*) {
  return 0;
}
void mpv_render_context_free(mpv_render_context*) {}
int mpv_get_property(mpv_handle*, const char*, mpv_format, void*) { return -1; }
void mpv_free_node_contents(mpv_node*) {}
}

class Textures : public flutter::TextureRegistrar {
 public:
  int64_t count = 0, last = 0;
  int marks = 0;
  std::map<int64_t, flutter::TextureVariant*> textures;
  std::map<int64_t, std::function<void()>> retired;
  int64_t RegisterTexture(flutter::TextureVariant* t) override {
    textures[++count] = t;
    return count;
  }
  void UnregisterTexture(int64_t id, std::function<void()> cb) override {
    assert(textures.count(id));
    assert(!retired.count(id));
    retired.emplace(id, std::move(cb));
  }
  bool UnregisterTexture(int64_t) override { std::abort(); }
  bool MarkTextureFrameAvailable(int64_t id) override {
    assert(textures.count(id));
    assert(!retired.count(id));
    ++marks;
    last = id;
    return true;
  }
  void Raster(int64_t id) {
    assert(textures.count(id));
    auto* tex = textures.at(id);
    if (auto* gpu = std::get_if<flutter::GpuSurfaceTexture>(tex)) {
      auto d = gpu->ObtainDescriptor(1, 1);
      assert(d && d->handle);
      assert(*static_cast<int*>(d->handle) > 0);
      d->release_callback(d->release_context);
    } else {
      auto d =
          std::get<flutter::PixelBufferTexture>(*tex).CopyPixelBuffer(1, 1);
      if (d) {
        assert(d->buffer);
        d->release_callback(d->release_context);
      }
    }
  }
  void Finalize() {
    assert(textures.size() == retired.size());
    for (auto& [id, cb] : retired) {
      assert(SameeriVideoOutputState(id) == 0);
      Raster(id);
      cb();
    }
    retired.clear();
    textures.clear();
  }
};

void run(bool rejectFirst, bool software) {
  using namespace sameeri;
  Textures registrar;
  flutter::PluginRegistrarWindows plugin{&registrar};
  ThreadPool render(1), commands(1);
  auto sync = [&]() {
    for (int i = 0; i < 3; ++i) render.Post([]() {}).get();
  };
  auto tick = [&]() {
    context.update(context.owner);
    sync();
  };
  std::weak_ptr<TextureProbe> reply;
  std::shared_ptr<TextureProbe> outstanding;
  int64_t staged = 0, active = 0;
  int64_t width = 0;
  IDXGIAdapter adapter;
  VideoOutputConfiguration config(640, 360, !software);
  if (software) config.compositor_adapter.Attach(&adapter);
  config.verify = [&](int64_t id, std::weak_ptr<TextureProbe> completion) {
    staged = id;
    reply = completion;
  };
  {
    VideoOutput video(1, config, &plugin, &render, &commands);
    video.SetTextureUpdateCallback([&](int64_t id, int64_t w, int64_t) {
      active = id;
      width = w;
    });
    sync();
    assert(width == 0);
    tick();
    assert(staged > 0 && staged != active && width == 0);
    registrar.Raster(staged);
    assert(SameeriVideoOutputState(staged) == (software ? -1 : 2));
    reply.lock()->Complete(!rejectFirst);
    sync();
    if (rejectFirst) {
      assert(active != staged && width == 640);
      assert(SameeriVideoOutputState(active) == -1);
      registrar.Raster(active);
      assert(registrar.last == active);
      tick();
    } else if (software) {
      assert(active == staged && width == 640);
      assert(SameeriVideoOutputState(active) == -1);
      auto shared = active;
      registrar.Raster(active);
      assert(SoftwareUpload::writes > 0);
      SoftwareUpload::write_error = true;
      tick();
      SoftwareUpload::write_error = false;
      assert(active != shared && !registrar.retired.count(shared));
      assert(SameeriVideoOutputState(active) == -1);
      const auto* pixels = std::get_if<flutter::PixelBufferTexture>(
          registrar.textures.at(active));
      assert(pixels);
      registrar.Raster(active);
      tick();
      assert(registrar.retired.count(shared));
    } else {
      assert(active == staged && width == 640);
      auto initial = active;
      registrar.Raster(initial);
      assert(SameeriVideoOutputState(active) == 4);
      video.SetSize(1280, 720);
      sync();
      auto failed = staged;
      assert(staged != initial && active == initial && width == 640);
      registrar.Raster(failed);  // Release without successful import.
      tick();
      assert(!registrar.retired.count(initial));
      assert(registrar.last == initial);
      registrar.Raster(initial);
      assert(SameeriVideoOutputState(initial) > 4);
      assert(SameeriVideoOutputState(failed) == 2);
      reply.lock()->Complete(false);
      sync();
      assert(registrar.retired.count(failed) &&
             !registrar.retired.count(initial));
      assert(SameeriVideoOutputState(failed) == 0);
      auto attempts = ANGLESurfaceManager::preparations;
      for (int i = 0; i < 10; ++i) tick();
      assert(ANGLESurfaceManager::preparations == attempts);
      assert(registrar.last == initial);
      ANGLESurfaceManager::budget = true;
      video.SetSize(1920, 1080);
      sync();
      assert(SameeriVideoOutputState(initial) % 2 == 1);
      ANGLESurfaceManager::budget = false;
      ANGLESurfaceManager::refuse = true;
      video.SetSize(1280, 720);
      sync();
      assert(SameeriVideoOutputState(initial) % 2 == 0);
      ANGLESurfaceManager::refuse = false;
      video.SetSize(1400, 900);
      sync();
      auto abandoned = staged;
      auto stale = reply.lock();
      video.SetSize(1024, 576);
      sync();
      auto verified = staged;
      assert(staged != abandoned);
      stale->Complete(true);
      sync();
      assert(registrar.retired.count(abandoned) && active == initial);
      registrar.Raster(verified);
      reply.lock()->Complete(true);
      sync();
      assert(active == verified && width == 1024);
      assert(!registrar.retired.count(initial));
      tick();
      assert(!registrar.retired.count(initial));
      registrar.Raster(verified);
      tick();
      assert(registrar.retired.count(initial));
      video.SetSize(1440, 900);
      sync();
      ANGLESurfaceManager::failRead = true;
      reply.lock()->Complete(true);
      sync();
      ANGLESurfaceManager::failRead = false;
      assert(active == verified && width == 1024 &&
             registrar.retired.count(staged));
      video.SetSize(720, 480);
      sync();
      outstanding = reply.lock();
      assert(outstanding);
      duringShutdown = outstanding;
    }
  }
  sync();
  if (outstanding) {
    assert(duringShutdown.expired());
    outstanding->Complete(true);
    assert(outstanding->Result() == ProbeResult::failed);
    outstanding.reset();
  }
  assert(reply.expired());
  registrar.Finalize();
}
void testDeadlinesAndRetryLimit() {
  using namespace sameeri;
  using namespace std::chrono_literals;
  const auto now = TextureClock::now();
  int wakes = 0;
  TextureProbe late([&]() { ++wakes; }, now);
  late.Complete(true, now + 2500ms);
  assert(late.Result() == ProbeResult::failed);
  assert(wakes == 1);
  TextureProbe missing([&]() { ++wakes; }, now);
  assert(missing.Result(now + 2499ms) == ProbeResult::pending);
  assert(missing.Result(now + 2500ms) == ProbeResult::failed);
  missing.Complete(true);
  assert(wakes == 1);
  ResizeRetries retries;
  for (int seconds : {0, 1, 3, 7}) {
    auto t = now + std::chrono::seconds(seconds);
    assert(retries.CanTry(1920, 1080, t));
    retries.Failed(t);
    assert(!retries.CanTry(1920, 1080, t + 999ms));
  }
  assert(!retries.CanTry(1920, 1080, now + 24h));
  assert(retries.CanTry(1280, 720, now + 24h));
  retries.Reset();
  assert(retries.CanTry(1920, 1080, now + 24h));
}

void testOutputIdentity() {
  using namespace sameeri;
  assert(!IsHardwareRenderer(nullptr));
  assert(!IsHardwareRenderer("llvmpipe (LLVM 18.1.8, 256 bits)"));
  assert(
      !IsHardwareRenderer("ANGLE (Microsoft Basic Render Driver Direct3D11)"));
  assert(!IsHardwareRenderer("Google SwiftShader"));
  assert(IsHardwareRenderer("Mesa AMD Radeon RX 6700 XT"));
  auto previous = std::make_shared<VideoOutputStatus>(true);
  RegisterOutput(31, previous);
  RegisterOutput(42, std::make_shared<VideoOutputStatus>(false));
  previous->delivered = 7;
  previous->budget_limited = true;
  assert(SameeriVideoOutputState(31) == 17);
  assert(SameeriVideoOutputState(42) == -1);
  ForgetOutput(31);
  assert(SameeriVideoOutputState(31) == 0);
  RegisterOutput(31, std::make_shared<VideoOutputStatus>(true));
  previous->delivered = 99;
  assert(SameeriVideoOutputState(31) == 2);
  ForgetOutput(31);
  ForgetOutput(42);
}

int main() {
  testDeadlinesAndRetryLimit();
  testOutputIdentity();
  for (bool software : {false, true}) {
    run(true, software);
    run(false, software);
  }
  puts(
      "PASS first-frame fallback, no premature retirement, fresh "
      "registrations, stale confirmation, real-frame rollback, bounded "
      "retries, late raster callbacks, CPU upload fallback");
}
