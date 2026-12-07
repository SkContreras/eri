# Experimental QuickJS-NG integration (Linux)
This branch is NOT production-ready and must not be merged into main until native regression tests pass. It replaces flutter_js 0.8.7 with quickjs_engine 0.1.7, rather than including both bridge libraries. It routes extensions through the existing non-JSC sendMessage/stringify path, waits for extension load and setting registration, and removes the obsolete JSC alias. Other platforms are not validated.

Run from a fresh worktree, not the installed application. Do not set LD_LIBRARY_PATH to the installed ERI lib directory (it contains the old QuickJS bridge). Stage 5 is a control; 12 verifies arithmetic, sync and async callbacks, promises, loopback HTTP via a Dart callback, crypto assets, the real production host, and concurrent arithmetic. Stage 13 additionally initializes all seven repository extension scripts in a temporary profile using the actual ExtensionService and checks whether each instance exists, then attempts playback. It does not certify remote provider functionality, search/detail/watch, nor exercise all extension functions. The temp profile is not removed automatically. Review its path and remove manually if desired after exit. Native build and all tests remain pending.

```sh
env GDK_BACKEND=x11 SAMEERI_TRAILER_DEBUG=1 SAMEERI_PROBE_STAGE=12 flutter run -d linux --debug --target=lib/diagnostics/webview_integration_probe.dart
```
Repeat with stage 13. Confirm real video visible, production event=playing and concurrent arithmetic=true. Repeat after Stop / release. Test release separately only after debug passes. Stage 11 remains on main; make the parent window wide enough to start it.
