#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."

if [[ $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
  echo 'Este script requiere Linux x86-64.' >&2
  exit 1
fi

flutter pub get --enforce-lockfile
flutter build linux --release --no-pub \
  --dart-define=SAMEERI_YOUTUBE_APP_ID=com.skcontreras.sameeri

release_dir=build/linux/x64/release
install -m644 assets/icon/sameeri.png "$release_dir/bundle/icon.png"

# El actualizador espera un directorio bundle/ sin enlaces en el archivo.
cd -- "$release_dir"
archive=sameeri-linux-x86_64.tar.gz
tar --dereference --hard-dereference -czf "$archive" bundle
sha256sum "$archive" > "$archive.sha256"
