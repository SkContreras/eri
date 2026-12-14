#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../.."
if [[ $(uname -sm) != 'Linux x86_64' ]]; then
  printf '%s\n' 'Build this package on Linux x86-64.' >&2
  exit 1
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
name=eri-watch-party-linux-x86_64
out="$work/$name"
mkdir -p "$out/source/lib/services/watch_party" "$out/source/tools/watch_party" "$out/licenses" build
cp tools/watch_party/{Caddyfile.example,eri-watch-party.service,INSTALAR.md} LICENSE "$out"
cp lib/services/watch_party/{cloud,cloud_config,protocol,relay,session}.dart "$out/source/lib/services/watch_party/"
cp tools/watch_party/{relay,check}.dart "$out/source/tools/watch_party/"
cat > "$out/source/pubspec.yaml" <<'YAML'
name: jiruhub
publish_to: none
environment:
  sdk: ">=3.9.0 <4.0.0"
dependencies:
  crypto: 3.0.3
  typed_data: 1.3.2
  collection: 1.19.1
YAML
(
  cd "$out/source"
  # Set PUB_OFFLINE=1 to rebuild from an existing Dart package cache.
  if [[ ${PUB_OFFLINE:-0} == 1 ]]; then dart pub get --offline; else dart pub get; fi
  dart analyze
  dart compile exe tools/watch_party/relay.dart -o "$out/eri-watch-party"
  python3 - "$out/licenses" <<'PY'
import json, pathlib, shutil, sys, urllib.parse
for package in json.loads(pathlib.Path('.dart_tool/package_config.json').read_text())['packages']:
    if package['name'] == 'jiruhub':
        continue
    path = pathlib.Path(urllib.parse.unquote(urllib.parse.urlparse(package['rootUri']).path))
    shutil.copyfile(path/'LICENSE', pathlib.Path(sys.argv[1]) / (package['name'] + '.txt'))
PY
  rm -rf .dart_tool
)
sdk=$(dirname "$(dirname "$(readlink -f "$(command -v dart)")")")
if [[ -f "$sdk/bin/cache/dart-sdk/LICENSE" ]]; then sdk="$sdk/bin/cache/dart-sdk"; fi
cp "$sdk/LICENSE" "$out/licenses/dart.txt"
(cd "$out" && find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS)
tar -C "$work" -czf "build/$name.tar.gz" "$name"
sha256sum "build/$name.tar.gz"
