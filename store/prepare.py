"""Build a fresh Windows Flutter project from a small, explicit source list."""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit
from urllib.request import url2pathname


ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / 'build' / 'microsoft-store'
# The Store boundary is the set of inputs, never a UI flag or a blacklist of
# provider names. Adding a new community source cannot opt it into this build.
SOURCES = (
    'data/services/episode_progress.dart',
    'data/services/open_animation.dart',
    'services/media/episode_render_mode.dart',
    'services/media/playback_shutdown.dart',
    'views/widgets/shell/desktop_theme.dart',
    'views/widgets/shell/empty_section.dart',
    'views/widgets/shell/section_heading.dart',
    'store/main.dart',
    'store/artwork.dart',
    'store/library.dart',
    'store/media_files.dart',
    'store/player.dart',
    'store/home.dart',
    'store/dialogs.dart',
)
ASSETS = {
    'store/atardecer.mp4': 'assets/sample.mp4',
    'store/privacy.es.txt': 'assets/privacy.es.txt',
    'store/privacy.en.txt': 'assets/privacy.en.txt',
    'LICENSE': 'assets/LICENSE.txt',
    'store/SOURCES.txt': 'assets/SOURCES.txt',
    'store/GPL-3.0.txt': 'assets/GPL-3.0.txt',
    'store/LGPL-2.1.txt': 'assets/LGPL-2.1.txt',
    'store/LGPL-3.0.txt': 'assets/LGPL-3.0.txt',
    'store/pubspec.lock': 'pubspec.lock',
    'store/windows_test.dart.in': 'integration_test/windows_test.dart',
    'analysis_options.yaml': 'analysis_options.yaml',
}


def msix_version(number):
    # Partner Center owns the fourth field. GitHub releases are independent.
    if not 1 <= number <= 0xffffffff:
        raise ValueError('Número de compilación fuera de rango')
    minor, build = divmod(number, 65536)
    return f'1.{minor}.{build}.0'


def build_version():
    return msix_version(int(os.getenv('GITHUB_RUN_NUMBER', '1')))


def app_version(root=ROOT):
    match = re.search(r'^version:\s*(\d+\.\d+\.\d+\+\d+)\s*$',
                      (root / 'pubspec.yaml').read_text(encoding='utf8'), re.M)
    if not match:
        raise ValueError('Se esperaba X.Y.Z+BUILD en pubspec.yaml')
    return match[1]


def copy_file(root, stage, src, dest):
    source = root / src
    if not source.is_file() or source.resolve() != source.absolute():
        raise ValueError(f'Entrada ausente o enlace simbólico: {src}')
    target = stage / dest
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)


def source_files(stage, root=ROOT):
    for path in SOURCES:
        copy_file(root, stage, 'lib/' + path, 'lib/' + path)
    (stage / 'lib/main.dart').write_text(
        "import 'package:jiruhub/store/main.dart' as store;\n\nvoid main() => store.main();\n",
        encoding='utf8')
    for src, dest in ASSETS.items():
        copy_file(root, stage, src, dest)
    revision = os.environ.get('GITHUB_SHA', 'main')
    if not re.fullmatch(r'([0-9a-f]{40}|main)', revision):
        raise ValueError('Revisar la referencia de código fuente de la compilación.')
    replace_once(stage / 'assets/SOURCES.txt', '@COMMIT@', revision)
    for test in (root / 'test/store').glob('*_test.dart'):
        copy_file(root, stage, test.relative_to(root), 'test/' + test.name)
    template = (root / 'store/pubspec.yaml.in').read_text(encoding='utf8')
    flutter_version = build_version().removesuffix('.0') + '+0'
    (stage / 'pubspec.yaml').write_text(template.replace('@APP_VERSION@', flutter_version),
                                      encoding='utf8')

    # Keep Sameeri's patched native shutdown. media_kit declares an HLS
    # JavaScript asset for browsers even on Windows. Leave it out at source.
    media = Path('third_party/media_kit')
    for path in (root / media / 'lib').rglob('*.dart'):
        copy_file(root, stage, path.relative_to(root), path.relative_to(root))
    copy_file(root, stage, media / 'LICENSE', media / 'LICENSE')
    spec = (root / media / 'pubspec.yaml').read_text(encoding='utf8')
    spec, count = re.subn(r'\nflutter:\n  assets:\n    - assets/web/\s*\Z', '\n', spec)
    if count != 1:
        raise ValueError('Revisar los recursos de la nueva versión de media_kit')
    (stage / media / 'pubspec.yaml').write_text(spec, encoding='utf8')


def replace_once(path, old, new):
    original = path.read_text(encoding='utf8')
    if original.count(old) != 1:
        raise ValueError(f'Revisar la plantilla de Flutter en {path.name}')
    path.write_text(original.replace(old, new), encoding='utf8')


def pub_source(stage, plugin):
    config = json.loads((stage / '.dart_tool/package_config.json').read_text(encoding='utf8'))
    uri = urlsplit(next(pkg['rootUri'] for pkg in config['packages'] if pkg['name'] == plugin))
    if uri.scheme != 'file' or uri.netloc:
        raise ValueError('Se esperaba un paquete local en la caché de Pub')
    return Path(url2pathname(uri.path)).resolve()


def override_package(stage, plugin, dependency, result):
    replace_once(stage / 'pubspec.yaml', 'dependency_overrides:\n',
                 f'dependency_overrides:\n  {plugin}:\n    path: third_party/{plugin}\n')
    lock = stage / 'pubspec.lock'
    old = lock.read_text(encoding='utf8')
    updated, count = re.subn(
        rf'  {plugin}:\n    dependency: {dependency}\n    description:\n'
        rf'      name: {plugin}\n      sha256: "?[a-f0-9]{{64}}"?\n'
        r'      url: "https://pub\.dev"\n    source: hosted\n',
        f'  {plugin}:\n    dependency: "{result}"\n    description:\n'
        f'      path: "third_party/{plugin}"\n      relative: true\n    source: path\n', old)
    if count != 1:
        raise ValueError(f'Revisar la versión bloqueada de {plugin}')
    lock.write_text(updated, encoding='utf8')


def windows_assets(stage=PROJECT):
    """Use verified package copies, leaving the shared Pub cache unchanged."""
    plugin = 'wakelock_plus'
    source = pub_source(stage, plugin)
    spec = (source / 'pubspec.yaml').read_text(encoding='utf8')
    spec, count = re.subn(r'\n  assets:\n    - assets/no_sleep\.js\s*\Z', '\n', spec)
    if count != 1:
        raise ValueError('Revisar los recursos web de wakelock_plus')
    local = stage / 'third_party' / plugin
    for path in (source / 'lib').rglob('*.dart'):
        copy_file(source, local, path.relative_to(source), path.relative_to(source))
    copy_file(source, local, 'LICENSE', 'LICENSE')
    (local / 'pubspec.yaml').write_text(spec, encoding='utf8')
    override_package(stage, plugin, 'transitive', 'direct overridden')


def native_player(stage=PROJECT):
    """Keep the plugin bridge. Pin the Windows x64 player without JS or Lua."""
    plugin = 'media_kit_libs_windows_video'
    source = pub_source(stage, plugin)
    local = stage / 'third_party' / plugin
    for path in ('pubspec.yaml', 'LICENSE', f'windows/{plugin}_plugin_c_api.cpp',
                 f'windows/include/{plugin}/{plugin}_plugin_c_api.h'):
        copy_file(source, local, path, path)
    cmake = (source / 'windows/CMakeLists.txt').read_text(encoding='utf8')
    start = cmake.index('function(download_and_verify ')
    end = cmake.index(f'set(PLUGIN_NAME "{plugin}_plugin")', start)
    bundle = cmake.index(f'set(\n  {plugin}_bundled_libraries', end)
    pinned = (ROOT / 'store/native_player.cmake').read_text(encoding='utf8')
    (local / 'windows/CMakeLists.txt').write_text(
        cmake[:start] + pinned + '\n' + cmake[end:bundle] +
        f'set({plugin}_bundled_libraries "${{LIBMPV_SRC}}/libmpv-2.dll" PARENT_SCOPE)\n',
        encoding='utf8')
    override_package(stage, plugin, '"direct main"', 'direct main')

    # Keep the released package's Dart API. The native D3D11 implementation
    # is checked into the repository, including its MIT license and origin.
    video = 'media_kit_video'
    source = pub_source(stage, video)
    local = stage / 'third_party' / video
    for path in (source / 'lib').rglob('*.dart'):
        copy_file(source, local, path.relative_to(source), path.relative_to(source))
    copy_file(source, local, 'pubspec.yaml', 'pubspec.yaml')
    windows = ROOT / 'third_party/media_kit_video_windows'
    copy_file(windows, local, 'LICENSE', 'LICENSE')
    for path in windows.rglob('*'):
        if path.name == 'CMakeLists.txt' or path.suffix in ('.cc', '.h'):
            name = path.relative_to(windows)
            copy_file(windows, local / 'windows', name, name)
    override_package(stage, video, '"direct main"', 'direct main')


def create_runner(stage):
    # A stock runner has no links to the community WebView, debug windows,
    # extension channel, or scene clipboard. Keep a distinct profile root.
    with tempfile.TemporaryDirectory() as temporary:
        scaffold = Path(temporary) / 'app'
        subprocess.run([shutil.which('flutter') or 'flutter', '--no-version-check',
                        'create', '--empty', '--offline', '--no-pub', '--platforms=windows',
                        '--project-name=eri_store', '--org=com.skcontreras', str(scaffold)],
                       check=True)
        shutil.copytree(scaffold / 'windows', stage / 'windows')
    runner = stage / 'windows/runner'
    # The Store mark is drawn by artwork_test.dart before the release build.
    (runner / 'resources/app_icon.ico').unlink()
    replace_once(runner / 'main.cpp', 'L"eri_store"', 'L"Eri"')
    resource = runner / 'Runner.rc'
    replace_once(resource, '"CompanyName", "com.skcontreras"', '"CompanyName", "SkContreras"')
    replace_once(resource, '"FileDescription", "eri_store"', '"FileDescription", "Eri"')
    replace_once(resource, '"ProductName", "eri_store"', '"ProductName", "Eri"')
    replace_once(resource, 'com.skcontreras. All rights reserved.',
                 'Sameeri contributors. GNU AGPL v3.')
    # Include the MSVC redistributables in both the portable test and MSIX.
    marker = 'install(TARGETS ${BINARY_NAME} RUNTIME'
    replace_once(stage / 'windows/CMakeLists.txt', marker, '''
set(CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS_SKIP TRUE)
include(InstallRequiredSystemLibraries)
if(NOT CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS)
  message(FATAL_ERROR "VC++ runtime is required for this package")
endif()
install(PROGRAMS ${CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS}
  DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)

''' + marker)


def prepare():
    if PROJECT.parent.is_symlink() or PROJECT.is_symlink():
        raise ValueError('La carpeta de compilación no debe ser un enlace')
    marker = PROJECT / '.sameeri-generated'
    if PROJECT.exists():
        if not marker.is_file():
            raise ValueError(f'Directorio ajeno a la compilación: {PROJECT}')
        shutil.rmtree(PROJECT)
    PROJECT.mkdir(parents=True)
    marker.touch()
    create_runner(PROJECT)
    source_files(PROJECT)
    print('Proyecto aislado:', PROJECT)


if __name__ == '__main__':
    os.chdir(ROOT)
    if sys.argv[1:] == ['--windows-assets']:
        windows_assets()
        native_player()
    elif len(sys.argv) == 1:
        prepare()
    else:
        raise SystemExit('Uso: python store/prepare.py [--windows-assets]')
