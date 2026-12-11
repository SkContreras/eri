#!/usr/bin/env bash
set -euo pipefail

# Uses a generated temporary Flutter app, not ERI's production build directory.
# FLUTTER_BIN may point at the pinned SDK. An optional directory keeps logs and
# the built bundle for inspection; it must not already contain a Flutter app.
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(cd -- "$script_dir/../.." && pwd)"
flutter_bin="${FLUTTER_BIN:-flutter}"
fixture_dir="${1:-$(mktemp -d -t eri-shutdown-fixture-XXXXXX)}"
mkdir -p -- "$fixture_dir"
fixture_dir="$(cd -- "$fixture_dir" && pwd)"
if [[ -e "$fixture_dir/pubspec.yaml" ]]; then
  printf '%s\n' "Fixture directory already contains a Flutter project: $fixture_dir" >&2
  exit 2
fi

export CI=true FLUTTER_SUPPRESS_ANALYTICS=true DART_SUPPRESS_ANALYTICS=true
"$flutter_bin" create --platforms=linux --project-name=eri_shutdown_fixture \
  --org=com.skcontreras --no-pub "$fixture_dir"
cp -- "$script_dir/fixture/pubspec.yaml" "$fixture_dir/pubspec.yaml"
cp -- "$script_dir/fixture/main.dart" "$fixture_dir/lib/main.dart"
cp -- "$script_dir/fixture/main.cc" "$fixture_dir/linux/runner/main.cc"
cp -- "$script_dir/fixture/CMakeLists.txt" "$fixture_dir/linux/runner/CMakeLists.txt"
cp -- "$repo_dir/linux/flutter_terminal_shutdown.cc" \
  "$repo_dir/linux/flutter_terminal_shutdown.h" \
  "$repo_dir/linux/terminal_shutdown_registry.cc" \
  "$repo_dir/linux/terminal_shutdown_registry.h" "$fixture_dir/linux/runner/"
cp -- "$repo_dir/linux/terminal_shutdown.cmake" "$fixture_dir/linux/"
(
  cd -- "$fixture_dir"
  "$flutter_bin" pub get
  "$flutter_bin" build linux --release
)

runtime_dir="$(mktemp -d -t eri-shutdown-runtime-XXXXXX)"
trap 'rmdir -- "$runtime_dir" 2>/dev/null || true' EXIT
chmod 700 "$runtime_dir"
set +e
# FlView embeds an AtkPlug during construction. It needs the AT-SPI bridge and
# its session bus even in Xvfb; disabling it makes atk_plug_get_id return NULL.
env -u NO_AT_BRIDGE GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1 \
  G_DEBUG=fatal-criticals XDG_RUNTIME_DIR="$runtime_dir" \
  timeout 30s xvfb-run -a -e "$fixture_dir/xvfb.log" \
  dbus-run-session -- \
  "$fixture_dir/build/linux/x64/release/bundle/eri_shutdown_fixture" \
  >"$fixture_dir/shutdown.log" 2>&1
fixture_status=$?
set -e
cat -- "$fixture_dir/shutdown.log"
if [[ "$fixture_status" -ne 0 ]]; then
  cat -- "$fixture_dir/xvfb.log" >&2
  printf 'Real-engine shutdown fixture failed with exit status %s\n' "$fixture_status" >&2
  exit "$fixture_status"
fi
if ! rg -q 'ERI fixture: live engine threads after barrier=0' "$fixture_dir/shutdown.log"; then
  printf '%s\n' 'The fixture did not reach the verified terminal barrier.' >&2
  exit 1
fi
printf 'Real-engine fixture passed. Log: %s/shutdown.log\n' "$fixture_dir"
