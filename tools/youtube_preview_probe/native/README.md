# Native validation (D5)

This deliberately isolated Flutter app uses webview_core 1.1.0. D4.1 now also pins the library in the production pubspec, without activating the embedded player. Existing WebView plugins are retained. Native playback is not validated yet.

From the repository root on a machine with Flutter, create a temporary project:
```sh
flutter create --platforms=linux,windows --org com.skcontreras --project-name sameeri_preview_probe /tmp/sameeri_preview_probe
cp tools/youtube_preview_probe/native/pubspec.yaml /tmp/sameeri_preview_probe/
cp tools/youtube_preview_probe/native/lib/main.dart /tmp/sameeri_preview_probe/lib/
cd /tmp/sameeri_preview_probe
flutter pub get
flutter run -d linux --dart-define=SAMEERI_APP_ID=YOUR_ACTUAL_REGISTERED_APP_ID
```
Use the actual app identity registered with the OS, not an invented hostname. Verify the Referer sent by the native engine; a base URL alone is not proof of identity on desktop. If error 153 occurs, investigate platform-specific Referer support; do not spoof another app.

Linux requires WebKitGTK 4.1 (Arch package webkit2gtk-4.1), plus a working Flutter desktop toolchain. Windows requires WebView2 Runtime; use an equivalent temporary project directory and run with -d windows.

Enter an embeddable trailer ID, then Start. Expected: ready, playing, ended/limit or explicit fallback. Stop releases the controller; lifecycle loss and undersized windows remove it. No overlays appear on the iframe. No external-browser launch.

Acceptance before enabling the production YouTube host: test on real Hyprland/Wayland and Windows; check Referer, controls, muted autoplay, codecs, resize, focus, scrolling and native stacking in a representative Hero layout, repeat 30 selection cycles, verify no remaining audio or WebView. The isolated probe does not validate scrolling or coexistence with production plugins. Do not ship the integration until those gates pass.

YouTube requires an unobstructed player and more than half visible before automatic playback. The production design should reserve a separate 480x270 or larger region and stop playback offscreen. No ad removal or media extraction.
