#!/usr/bin/env bash
set -euo pipefail

# Build the resolved dependency for Linux FFI tests without changing the plugin
# or installing Flutter desktop development packages. Prints the library path.
project_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
python3 - "$project_dir" "${1:-$project_dir/build/quickjs-native-test}" <<'PY'
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import unquote, urljoin, urlparse

if sys.platform != 'linux':
    raise SystemExit('This helper builds the Linux test library; use the plugin build on other platforms.')

project, output = (Path(value).resolve() for value in sys.argv[1:])
config = project / '.dart_tool/package_config.json'
package = next(row for row in json.loads(config.read_text())['packages']
               if row['name'] == 'quickjs_engine')
root = Path(unquote(urlparse(urljoin(config.as_uri(), package['rootUri'])).path))
native = root / 'native'
source = native / 'cxx'
version = re.search(r'CONFIG_VERSION="([^"]+)"',
                    (native / 'CMakeLists.txt').read_text()).group(1)
output.mkdir(parents=True, exist_ok=True)

# Same language, visibility, position-independent code and version definition
# as the dependency's native/CMakeLists.txt; no allocator or linker patches.
common = ['-O2', '-fPIC', '-fvisibility=hidden',
          f'-DCONFIG_VERSION="{version}"', f'-I{source}', f'-I{source / "quickjs"}']
c_sources = [source / 'quickjs' / name for name in
             ['quickjs.c', 'libregexp.c', 'libunicode.c', 'dtoa.c']]

def compile_c(file):
    subprocess.run(['gcc', '-std=gnu11', *common, '-c', str(file),
                    '-o', str(output / f'{file.stem}.o')], check=True)

with ThreadPoolExecutor(max_workers=2) as pool:
    list(pool.map(compile_c, c_sources))
subprocess.run(['g++', '-std=gnu++17', *common, '-c',
                str(source / 'libfastdev_quickjs_runtime.cpp'),
                '-o', str(output / 'bridge.o')], check=True)
library = output / 'libquickjs_c_bridge_plugin.so'
subprocess.run(['g++', '-shared', '-o', str(library),
                *[str(output / f'{file.stem}.o') for file in c_sources],
                str(output / 'bridge.o'), '-lm'], check=True)
print(library)
PY
