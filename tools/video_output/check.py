"""Test both patched plugins on Linux with real Flutter headers and simulated mpv/DXGI."""

import argparse
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
from urllib.parse import urljoin, urlsplit
from urllib.request import url2pathname


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def plugin_source():
    config = ROOT / '.dart_tool/package_config.json'
    packages = json.loads(config.read_text(encoding='utf8'))['packages']
    package = next(p for p in packages if p['name'] == 'media_kit_video')
    uri = urlsplit(urljoin(config.as_uri(), package['rootUri']))
    if uri.scheme != 'file':
        raise ValueError('Expected the local media_kit_video package after flutter pub get')
    return Path(url2pathname(uri.path))


def configure(stage):
    # Run the project's actual patch rules twice. Never patch the Pub cache.
    plugin = stage / 'plugin'
    shutil.copytree(plugin_source() / 'windows', plugin)
    (plugin / 'CMakeLists.txt').write_text(
        'add_library(media_kit_video_plugin SHARED angle_surface_manager.cc '
        'media_kit_video_plugin_c_api.cc media_kit_video_plugin.cc '
        'video_output_manager.cc video_output.cc utils.cc)\n', encoding='utf8')
    (stage / 'CMakeLists.txt').write_text(
        'cmake_minimum_required(VERSION 3.16)\nproject(VideoTest LANGUAGES CXX)\n'
        'add_subdirectory(plugin)\nadd_subdirectory(windows)\n', encoding='utf8')
    wrapper = stage / 'windows'
    wrapper.mkdir()
    for pattern in ('media_kit*.patch', 'media_kit_video.cmake', '*.h'):
        for source in (ROOT / 'windows').glob(pattern):
            shutil.copyfile(source, wrapper / source.name)
    (wrapper / 'CMakeLists.txt').write_text('include(media_kit_video.cmake)\n', encoding='utf8')
    shutil.copytree(ROOT / 'desktop', stage / 'desktop')
    build = stage / 'build'
    overlay = build / 'windows/sameeri_video'
    previous = None
    for _ in range(2):
        subprocess.run(['cmake', '-S', stage, '-B', build], check=True)
        generated = {f.name: f.read_bytes() for f in overlay.iterdir() if f.is_file()}
        if previous is not None and previous != generated:
            raise RuntimeError('CMake produced different plugin sources on the second run')
        previous = generated
    # Only replace the actual D3D/ANGLE layer for this simulation. The output,
    # queues, registrar API, counters and verification logic are real.
    for source in ('video_output.cc', 'video_output.h', 'thread_pool.h',
                   'video_texture_transition.h', 'sameeri_video_memory.h'):
        shutil.copyfile(overlay / source, stage / source)


def check_linux(folder, sdk, compiler, flags):
    stage = folder / 'linux-test'
    plugin = stage / 'plugin'
    shutil.copytree(plugin_source() / 'linux', plugin)
    shutil.copytree(ROOT / 'desktop', stage / 'desktop')
    wrapper = stage / 'linux'
    wrapper.mkdir()
    for pattern in ('media_kit*.patch', 'media_kit_software_frames.cmake'):
        for source in (ROOT / 'linux').glob(pattern):
            shutil.copyfile(source, wrapper / source.name)
    (wrapper / 'CMakeLists.txt').write_text('include(media_kit_software_frames.cmake)\n',
                                            encoding='utf8')
    engine = sdk / 'bin/cache/artifacts/engine/linux-x64'
    (stage / 'CMakeLists.txt').write_text("""
cmake_minimum_required(VERSION 3.16)
project(LinuxVideoTest LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(MEDIA_KIT_LIBS_AVAILABLE ON)
find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)
function(apply_standard_settings target)
  target_compile_options(${target} PRIVATE -Wall -Wextra -Werror -Wno-unused-parameter)
endfunction()
add_library(flutter INTERFACE)
target_include_directories(flutter INTERFACE "${ENGINE}")
target_link_libraries(flutter INTERFACE "${ENGINE}/libflutter_linux_gtk.so")
add_subdirectory(plugin)
add_subdirectory(linux)
""", encoding='utf8')
    build = stage / 'build'
    for _ in range(2):
        subprocess.run(['cmake', '-S', stage, '-B', build,
                        f'-DCMAKE_CXX_COMPILER={compiler}', f'-DENGINE={engine}'], check=True)
    subprocess.run(['cmake', '--build', build, '--parallel', '2'], check=True)
    library = build / 'plugin/libmedia_kit_video_plugin.so'
    exports = subprocess.check_output(['nm', '-D', library], text=True)
    if ' T SameeriVideoOutputState' not in exports:
        raise RuntimeError('The Linux plugin did not export the FFI query')
    overlay = build / 'linux/media_kit_linux'
    sources = [overlay / f'{name}.cc'
               for name in ('video_output', 'texture_gl', 'texture_sw', 'isolated_egl')]
    libs = subprocess.check_output(['pkg-config', '--cflags', '--libs',
                                    'gtk+-3.0', 'epoxy', 'mpv'], text=True)
    binary = stage / 'linux_queue_test'
    subprocess.run([compiler, '-std=c++17', '-pthread', *flags, '-I', overlay, '-I', engine,
                    '-I', plugin, '-I', stage / 'desktop', HERE / 'linux_queue_test.cc',
                    *sources, stage / 'desktop/video_output_status.cc', *shlex.split(libs),
                    f'-Wl,-rpath,{engine}', '-L', engine, '-lflutter_linux_gtk', '-o', binary],
                   check=True)
    subprocess.run([binary], timeout=30, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sanitize', action='store_true')
    parser.add_argument('--windows-only', action='store_true')
    args = parser.parse_args()
    compiler = os.environ.get('CXX', 'clang++')
    sdk = Path(os.environ.get('FLUTTER_ROOT') or
               Path(shutil.which('flutter') or 'flutter').resolve().parents[1])
    flags = ['-fsanitize=address,undefined', '-fno-omit-frame-pointer'] if args.sanitize else []
    common = sdk / 'engine/src/flutter/shell/platform/common'
    with tempfile.TemporaryDirectory(prefix='sameeri-video-') as folder:
        stage = Path(folder)
        configure(stage)
        binary = stage / 'texture_test'
        command = [compiler, '-std=c++17', '-pthread',
                   '-Wall', '-Wextra', '-Werror', '-I', stage, '-I', HERE,
                   '-I', common / 'client_wrapper/include', '-I', common / 'public',
                   '-I', stage / 'desktop', '-I', '/usr/include/mpv']
        subprocess.run([*command, *flags, stage / 'desktop/video_output_status.cc',
                        stage / 'video_output.cc', HERE / 'texture_transition_test.cc',
                        '-o', binary], check=True)
        subprocess.run([binary], timeout=30, check=True)
        if not args.windows_only:
            check_linux(stage, sdk, compiler, flags)


if __name__ == '__main__':
    main()
