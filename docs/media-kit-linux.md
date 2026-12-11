# Linux episode rendering — experimental migration

## Evidence and scope

The user reproduced blue video with audio and a 1920x1080 texture on media_kit_video 1.2.5 with and without Impeller; the same episode became visible using the software renderer. The plugin also reported VideoOutput.Resize from a non-platform thread. The LuaJIT lua/stats SIGSEGV stopped reproducing with LD_PRELOAD=libgcc_s.so.1. These findings are separate from the proven QuickJS/MuJS ELF interposition fixed previously.

Flutter 3.38 introduced a separate EGL rendering context. Upstream media_kit_video 1.3.1 moved Linux VideoOutput.Resize dispatch to the platform thread; 2.0.1 adds EGLImage-based isolated rendering and Flutter 3.38 fixes. The native source still has a guard on eglGetCurrentDisplay/eglGetCurrentContext in video_output_new; issue #1404 describes fallback when those are absent. Do not infer that 2.0.1 guarantees hardware rendering on every X11/Wayland session. Validate the actual renderer and visible frames. We use the published compatible set media_kit 1.2.6, media_kit_video 2.0.1, media_kit_libs_video 1.0.7, rather than copy or locally rewrite the C++ plugin. The upstream media_kit initializer uses NativeCallable or isolate event handling, so the old bundled native event-loop file is no longer copied.

- https://pub.dev/packages/media_kit_video/changelog
- https://pub.dev/packages/media_kit
- https://github.com/media-kit/media-kit/issues/1404
- https://github.com/flutter/flutter/issues/189379
- https://docs.flutter.dev/release/release-notes/release-notes-3.38.0

## Policy

Settings > Video Player > Episode acceleration (Linux): Auto and Software use CPU decoding (`hwdec=no`) and software textures for compatibility. Hardware requests GPU textures and `hwdec=auto-copy`, so mpv can choose a supported copy-back decoder, including VA-API or NVDEC when available. This avoids restricting every Linux installation to VA-API. Copy-back decoding also works with the software texture fallback; if no supported hardware decoder is available, mpv falls back to CPU decoding. GPU texture initialization can fall back independently. A request in the log does not prove that either hardware path is active.

On Windows, the same saved modes control Episode rendering: Auto and Software explicitly disable hardware decoding and textures, while Hardware preserves media_kit's platform decoder selection. Other platforms retain media_kit's defaults. Native network setup must not overwrite `hwdec` after VideoController initializes; the initialization regression exercises that ordering. External players are unaffected.

The preference persists in Hive and applies on opening a new player. The diagnostic environment variable `SAMEERI_EPISODE_RENDER_MODE=auto|hardware|software` overrides the saved setting; the older `SAMEERI_EPISODE_SOFTWARE_RENDER=1` remains supported. No automatic crash recovery or visual frame analysis is implemented. Decoder behavior follows the [official mpv hardware-decoding documentation](https://mpv.io/manual/stable/#options-hwdec).

Automated coverage: `test/episode_render_mode_test.dart` verifies the persisted and diagnostic policies; `test/episode_player_initialization_test.dart` runs native controller setup against an initialization barrier and checks that network configuration preserves the selected decoder. These tests do not measure GPU usage or prove visible playback on a particular driver. Actual hardware validation still requires the checks below.

The Linux runner explicitly links gcc_s with --no-as-needed before Flutter and the plugins; this is a candidate permanent fix for LuaJIT unwinding, not yet verified. Verify DT_NEEDED order and actual _Unwind_* bindings without LD_PRELOAD; do not assume order alone proves success. No system libraries or global settings are modified.

## Validation

Use the existing isolated test profile; never install or merge this branch until validated. Run flutter pub get, flutter test test/episode_render_mode_test.dart and build the app. Lockfile regeneration requires the native Dart/Flutter environment and is not done remotely. Verify actual resolved versions in pubspec.lock. Run readelf -d build/linux/x64/debug/bundle/sameeri | grep NEEDED to check libgcc_s.so.1 comes before libflutter_linux_gtk.so. Start the bundle with no LD_PRELOAD and no previous software flag. First use software (baseline), then hardware in the same build, and compare video/audio, renderer logs, CPU use, pause/seek, fullscreen, resize, and repeated player creation/disposal. If the plugin reports software even when hardware is requested, report fallback as such, not GPU success. If hardware initializes but displays blue/black or crashes, revert to software and collect exact EGL messages and coredump. Check whether the non-platform thread warning is gone and whether _Unwind_RaiseException from libluajit resolves to libgcc_s (LD_DEBUG=bindings filtered output). Test debug and release separately, including multiple trailers followed by episodes and back. Also test other supported platforms before merging shared dependency changes. Unvalidated: native build, GPU path on Flutter 3.50.1, the new event dispatch, LuaJIT without preload, real extensions across platforms, and persisted preference UI. No changes to TMDB or extension networking in this revision.
