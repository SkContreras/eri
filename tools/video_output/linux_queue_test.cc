// Drive the real GLib idle queue without an audio device, display or network.
#include <cassert>
#include <cstdio>
#include <thread>

#include "include/media_kit_video/video_output.h"
#include "video_output_status.h"

struct mpv_render_context {
  mpv_render_update_fn update;
  void* owner;
};
static mpv_render_context context{};
static int renders = 0, marks = 0, removed = 0;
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
  ctx->update = cb;
  ctx->owner = data;
}
int mpv_render_context_render(mpv_render_context*, mpv_render_param*) {
  ++renders;
  return 0;
}
void mpv_render_context_free(mpv_render_context*) {}
gboolean fl_texture_registrar_register_texture(FlTextureRegistrar*,
                                               FlTexture*) {
  return TRUE;
}
gboolean fl_texture_registrar_mark_texture_frame_available(FlTextureRegistrar*,
                                                           FlTexture*) {
  ++marks;
  return TRUE;
}
gboolean fl_texture_registrar_unregister_texture(FlTextureRegistrar*,
                                                 FlTexture*) {
  ++removed;
  return TRUE;
}
}
void drain() {
  while (g_main_context_iteration(nullptr, FALSE)) {
  }
}

int main() {
  auto* video = video_output_new(nullptr, nullptr, 1,
                                 VideoOutputConfiguration(64, 36, false));
  const auto id = video_output_get_texture_id(video);
  assert(SameeriVideoOutputState(id) == -1);
  auto burst = []() {
    for (int i = 0; i < 500; i++) context.update(context.owner);
  };
  std::thread(burst).join();
  drain();
  printf("500 updates: renders=%d marks=%d\n", renders, marks);
  fflush(stdout);
  {
    assert(renders == 1 && marks == 1);
    std::thread(burst).join();
    drain();
    assert(renders == 2 && marks == 2);
    // A pending callback must not keep the output alive after closing it.
    std::thread(burst).join();
  }
  g_object_unref(video);
  assert(context.update == nullptr && removed == 1);
  assert(SameeriVideoOutputState(id) == 0);
  drain();
  assert(renders == 2 && marks == 2);
  puts("PASS renderer status, coalescing, close with pending callback");
}
