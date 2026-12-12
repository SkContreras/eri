# Linux episode rendering

## Evidence and scope

The user reproduced blue video with audio and a 1920x1080 texture on media_kit_video 1.2.5 with and without Impeller; the same episode became visible using the software renderer. The plugin also reported VideoOutput.Resize from a non-platform thread. The LuaJIT lua/stats SIGSEGV stopped reproducing with LD_PRELOAD=libgcc_s.so.1. These findings are separate from the proven QuickJS/MuJS ELF interposition fixed previously.

The locked build uses media_kit 1.2.6 with the local shutdown changes, media_kit_video 2.0.1 and media_kit_libs_video 1.0.7. [CMake](../linux/media_kit_software_frames.cmake) applies the software frame ownership fix and the isolated EGL patch to build-local copies of the native plugin. The package cache stays unchanged.

- https://pub.dev/packages/media_kit_video/changelog
- https://pub.dev/packages/media_kit
- https://github.com/media-kit/media-kit/issues/1404
- https://github.com/flutter/flutter/issues/189379
- https://docs.flutter.dev/release/release-notes/release-notes-3.38.0

## Policy

On Linux, Automatic and Hardware both request an EGL texture and `hwdec=auto-copy` when an online or downloaded episode opens. mpv can use a supported copy-back decoder such as VA-API or NVDEC and can fall back to CPU decoding. The plugin can independently select a software texture when EGL initialization fails. Software explicitly requests a CPU texture and `hwdec=no`. Existing preferences remain in effect.

On Windows, Automatic requests a GPU texture and `hwdec=auto-copy` with CPU decoding as a fallback. Software disables hardware decoding and GPU textures. Hardware preserves media_kit's platform decoder selection. Other platforms retain media_kit's defaults. Native network setup must not overwrite `hwdec` after VideoController initializes; the initialization regression exercises that ordering. External players are unaffected.

The preference persists in Hive and applies on opening a new player. The diagnostic environment variable `SAMEERI_EPISODE_RENDER_MODE=auto|hardware|software` overrides the saved setting; the older `SAMEERI_EPISODE_SOFTWARE_RENDER=1` remains supported. No automatic crash recovery or visual frame analysis is implemented. Decoder behavior follows the [official mpv hardware-decoding documentation](https://mpv.io/manual/stable/#options-hwdec).

## X11 and XWayland

[The Linux runner](../linux/my_application.cc) checks the actual GDK display before creating the Flutter view. Under X11, including XWayland, it selects Skia and runs the Dart UI isolate separately from GTK. This applies to the whole Flutter window. Native Wayland retains the engine defaults for both options.

| Variable | Default | Alternative for one launch |
| --- | --- | --- |
| `SAMEERI_X11_RENDERER` | `skia` | `impeller` |
| `SAMEERI_X11_UI_THREAD` | `separate` | `shared` |
| `SAMEERI_EPISODE_RENDER_MODE` | Saved preference, initially `auto` | `software` or `hardware` |

The [cadence comparison](pruebas/cadencia-60fps/eedbcf3-ui-separada/README.md) used Skia and hardware rendering for both thread policies. To reproduce the shared-thread control on this version, explicitly set `SAMEERI_X11_UI_THREAD=shared`. For the earlier Impeller control also set `SAMEERI_X11_RENDERER=impeller`. Leaving either variable unset now selects the new default. Historical scripts that rely on the old defaults must use their original revision or set these overrides explicitly.

The Linux runner explicitly links gcc_s with --no-as-needed before Flutter and the plugins; this is a candidate permanent fix for LuaJIT unwinding, not yet verified. Verify DT_NEEDED order and actual _Unwind_* bindings without LD_PRELOAD; do not assume order alone proves success. No system libraries or global settings are modified.

## Validation

1. Run `flutter pub get --enforce-lockfile` and `flutter test --no-pub test/episode_render_mode_test.dart test/episode_player_initialization_test.dart`. Build with `bash scripts/build-release.sh`.
2. Use a test profile and open the same clip in a fixed-size X11 window. With the overrides unset, check for `ERI X11 renderer: Skia` and `ERI X11 UI: separate thread`. Repeat with each override separately and check for `Impeller` or `shared thread`. Neither X11 message should appear on native Wayland.
3. Test online and downloaded playback in Automatic and Software, including audio, pause, seeking, fullscreen, resize and repeated player shutdown. Inspect the EGL or software diagnostic from VideoOutput. Check mpv's `hwdec-current` independently when measuring hardware decoding. A texture request alone cannot verify the decoder or visible frame cadence.
4. Compare the same pan at 24 fps and the synthetic 60 fps clip. Keep resolution, monitor and power policy fixed. Record separate results for runs with screen capture, which can affect playback. Check for audio drift, blank frames and shutdown errors.
