"""Package only the tested Sameeri Store ZIP. No compilation, signing or upload."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import zipfile

import package
from prepare import ROOT, app_version

REPO = 'SkContreras/eri'
WORKFLOW = 'build-desktop-test.yml'
ARTIFACT = 'sameeri-store-windows-x86_64-test'
ZIP = 'sameeri-store-windows-x86_64.zip'
IDENTITY = Path.home() / '.config/eri-msix/identity.json'
OUTPUT = Path.home() / 'Descargas/Eri-Partner-Center'
LOGOS = dict(zip(package.LOGOS, (50, 150, 44)))
REQUIRED = {
    package.DESKTOP_EXE, 'build-info.json', 'LICENSE.txt', 'flutter_windows.dll',
    'vcruntime140.dll', 'msvcp140.dll', 'libmpv-2.dll', 'isar.dll',
    'quickjs_c_bridge_plugin.dll', 'media_kit_video_plugin.dll', 'webview_core_plugin.dll',
    'data/app.so', 'data/icudtl.dat', 'data/flutter_assets/AssetManifest.bin',
    'data/flutter_assets/assets/icon/sameeri.png', 'data/flutter_assets/assets/i18n/es.json',
    'data/flutter_assets/assets/js/url_source_adapter.js',
    'data/flutter_assets/assets/news.json',
    *('Assets/' + logo for logo in LOGOS),
}
ASSET_TYPES = {
    '.json', '.js', '.css', '.html', '.bin', '.Z', '.otf', '.ttf', '.frag',
    '.png', '.webp', '.jpg',
}
# Keep older Store archives valid without admitting arbitrary shader files.
ANIME4K_SHADERS = {
    'data/flutter_assets/assets/anime4k/Anime4K_' + name + '.glsl'
    for name in (
        'Clamp_Highlights', 'Restore_CNN_S', 'Restore_CNN_M', 'Restore_CNN_L',
        'Restore_CNN_Soft_M', 'Upscale_CNN_x2_S', 'Upscale_CNN_x2_M',
        'Upscale_CNN_x2_L', 'Upscale_Denoise_CNN_x2_S', 'Upscale_Denoise_CNN_x2_M',
    )
} | {
    'data/flutter_assets/assets/anime4k/' + name + '.glsl'
    for name in ('CfL_Lite', 'SSIM_Downscale', 'CAS', 'ArtCNN_C4F16',
                 'Eri_AA', 'Eri_Clean', 'Eri_Color', 'Sameeri_Detail')
}


def package_version(version, store_build=None):
    # A desktop app at 0.x needs a positive MSIX major. Keep the last field for Store.
    match = re.fullmatch(r'(\d+)\.(\d+)\.(\d+)\+\d+', version)
    if not match:
        raise ValueError('Versión de escritorio incorrecta.')
    major, minor, patch = map(int, match.groups())
    # A Store-only update can precede the next desktop release.
    if store_build is not None:
        if not isinstance(store_build, int) or not patch <= store_build <= 65535:
            raise ValueError(f'La compilación de la Store debe estar entre {patch} y 65535.')
        patch = store_build
    if max(major + 1, minor, patch) > 65535:
        raise ValueError('Versión fuera del rango MSIX.')
    return f'{major + 1}.{minor}.{patch}.0'


# Check what actually ships, including release AOT strings. The Appx hash
# comparison below also guarantees no extra assets are added during packaging.
FORBIDDEN = (
    b'raw.githubusercontent.com/skcontreras/eri/main', b'assets/desktop/site_rules.js',
    # Check display names too. A preset may contain a label without its domain.
    b'tioanime', b'tiohentai', b'hentaila', b'jkanime', b'katanime', b'jiruhub latino',
    b'aniflix', b'animeav1', b'animefenix', b'animex', b'1024terabox.com', b'animeyt',
    b'mangadex', b'anime-jl.net', b'animed23.com', b'latanime.org', b'animeflv.at',
    b'animeflv.net', b'cuevana3n.pro', b'animed23.online', b'mytsumi', b'ok.ru', b'x-netu-alts', b'jiruhublatino',
)


FORBIDDEN_BYTES = FORBIDDEN + tuple(item.decode('ascii').encode('utf-16-le') for item in FORBIDDEN)


def verify_store_files(files):
    for name, path in files.items():
        if name not in (package.DESKTOP_EXE, 'data/app.so') and not name.startswith('data/flutter_assets/'):
            continue
        if path.suffix.lower() not in ('.exe', '.so', '.js', '.json', '.html', '.bin'):
            continue
        data = path.read_bytes().lower()
        if name == 'data/app.so' and b'jiruhub-store' not in data:
            raise ValueError('El ejecutable no corresponde a la edición Store.')
        if any(marker in data for marker in FORBIDDEN_BYTES):
            raise ValueError(f'Hay referencias a fuentes preinstaladas en {name}.')


def checked_name(entry, seen):
    raw = entry.filename.replace('\\', '/')
    name = raw.removesuffix('/')
    parts = name.split('/')
    if ('\x00' in entry.orig_filename or entry.flag_bits & 1 or
            stat.S_ISLNK(entry.external_attr >> 16) or name.lower() in seen or
            any(not re.fullmatch(r'[\w.-]+', p, re.ASCII) or p.endswith('.') or
                re.fullmatch(r'(?:CON|PRN|AUX|NUL|COM\d|LPT\d)(?:\..*)?', p, re.I)
                for p in parts)):
        raise ValueError('Nombre de archivo no admitido o duplicado en el ZIP.')
    relative = name.lower().removeprefix('data/flutter_assets/')
    if (relative == 'index.json' or relative.startswith(('extensions/', 'assets/desktop/')) or
            (relative.endswith('.js') and relative not in {
                'assets/js/cryptojs.min.js', 'assets/js/jsencrypt.min.js',
                'assets/js/md5.min.js', 'assets/js/url_source_adapter.js',
                # Flutter bundles these runtime assets even on Windows.
                'packages/flutter_inappwebview_web/assets/web/web_support.js',
                'packages/media_kit/assets/web/hls1.4.10.js',
                'packages/quickjs_engine/assets/js/fetch.js',
                'packages/wakelock_plus/assets/no_sleep.js',
            })):
        raise ValueError(f'Componente inesperado en la edición Store: {name}')
    seen.add(name.lower())
    if raw.endswith('/'):
        if entry.file_size or parts[0] not in ('Assets', 'data'):
            raise ValueError('Directorio inesperado.')
        return None
    if not entry.file_size or not (
        name in REQUIRED or name in ANIME4K_SHADERS or
        re.fullmatch(r'[\w.-]+\.dll', name, re.ASCII) or
        (name.startswith('data/flutter_assets/') and Path(name).suffix in ASSET_TYPES)
    ):
        raise ValueError(f'Componente inesperado o vacío en el paquete de Windows: {name}')
    return name


def unpack(archive, folder, *, version, commit, branch):
    checksum = Path(str(archive) + '.sha256').read_text(encoding='utf-8-sig').split()
    if archive.name != ZIP or checksum != [package.digest(archive), ZIP]:
        raise ValueError('La huella SHA-256 no corresponde al ZIP de escritorio.')
    files, seen = {}, set()
    with zipfile.ZipFile(archive) as bundle:
        items = bundle.infolist()
        if len(items) > 4096 or sum(e.file_size for e in items) > 512 * 1024 * 1024:
            raise ValueError('El tamaño excede el límite del paquete.')
        for item in items:
            name = checked_name(item, seen)
            if not name:
                continue
            target = folder / name
            target.parent.mkdir(parents=True, exist_ok=True)
            with bundle.open(item) as source, target.open('xb') as out:
                shutil.copyfileobj(source, out)
            files[name] = target
    if missing := REQUIRED - files.keys():
        raise ValueError(f'Faltan componentes de Sameeri: {sorted(missing)}')
    info = json.loads(files['build-info.json'].read_text(encoding='utf-8-sig'))
    expected = {'application': 'Sameeri', 'edition': 'store-generic', 'platform': 'windows-x64',
                'source_commit': commit, 'source_branch': branch, 'version': version}
    if not re.fullmatch('[0-9a-f]{40}', commit) or not branch or any(
            info.get(field) != value for field, value in expected.items()):
        raise ValueError('El ZIP no coincide con la compilación de escritorio solicitada.')
    verify_store_files(files)
    for logo, size in LOGOS.items():
        with files['Assets/' + logo].open('rb') as image:
            header = image.read(24)
        if (header[:16] != b'\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR' or
                header[16:24] != size.to_bytes(4, 'big') * 2):
            raise ValueError(f'Dimensiones incorrectas en {logo}.')
    with files[package.DESKTOP_EXE].open('rb') as exe:
        header = exe.read(64)
        exe.seek(int.from_bytes(header[60:64], 'little'))
        if header[:2] != b'MZ' or exe.read(6) != b'PE\x00\x00\x64\x86':
            raise ValueError('Se esperaba el ejecutable x64 de Sameeri.')
    return files


def compare(files, product, number, result):
    expected = {name: package.digest(source) for name, source in files.items()}
    xml = package.manifest(product, number, desktop=True)
    expected['AppxManifest.xml'] = hashlib.sha256(xml).hexdigest()
    package.verify_zip(result, expected, msix=True)
    if package.inspect_msix(result, product, desktop=True) != number:
        raise ValueError('La identidad o la versión del MSIX no coincide.')
    return expected


def assemble(archive, work, destination, product, sdk, *, version, commit, branch, store_build=None):
    number = package_version(version, store_build)
    files = unpack(archive, work / 'desktop', version=version, commit=commit, branch=branch)
    folder = destination / number
    folder.mkdir(parents=True, exist_ok=True)
    result = folder / f'eri-partner-center-{number}-x64.msix'
    if not result.exists():
        package.write_msix(files, product, number, result, sdk, desktop=True)
    hashes = compare(files, product, number, result)
    sha = package.digest(result)
    report = dict(version=version, source_commit=commit, source_branch=branch, msix_version=number,
                  store_zip_sha256=package.digest(archive), msix_sha256=sha,
                  desktop_files=len(files), files=hashes, signed=False)
    (folder / 'audit.json').write_text(json.dumps(report, indent=2, sort_keys=True) + '\n',
                                       encoding='utf8')
    Path(str(result) + '.sha256').write_text(f'{sha}  {result.name}\n', encoding='ascii')
    print(f'Sameeri {version} · {commit} · MSIX {number} · {len(files)} archivos idénticos')
    return result


def api(path):
    return json.loads(subprocess.check_output(['gh', 'api', f'repos/{REPO}/{path}']))


def fetch(run_id, dest):
    # Only accept the verified main build. PRs use a disposable identity in CI.
    sha = api('branches/main')['commit']['sha']
    if not run_id:
        runs = api(f'actions/workflows/{WORKFLOW}/runs?branch=main&head_sha={sha}')['workflow_runs']
        run_id = next((r['id'] for r in runs if r['conclusion'] == 'success'), None)
        if not run_id:
            raise ValueError('Falta una compilación verificada para la punta de main.')
    run = api(f'actions/runs/{run_id}')
    if (run['head_branch'] != 'main' or run['head_sha'] != sha or
            run['path'] != '.github/workflows/' + WORKFLOW or
            run['conclusion'] != 'success' or run['event'] not in ('push', 'workflow_dispatch')):
        raise ValueError('La ejecución no es una compilación verificada de main.')
    subprocess.run(['gh', 'run', 'download', str(run_id), '-R', REPO, '--name', ARTIFACT,
                    '--dir', str(dest)], check=True)
    return dest / ZIP, sha


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument('--branch', choices=['main'], help=argparse.SUPPRESS)
    source.add_argument('--run', type=int, help='Ejecución verificada de escritorio de main')
    source.add_argument('--archive', type=Path, help='ZIP generado en la misma revisión de Git')
    parser.add_argument('--validate-only', action='store_true', help='Identidad temporal y sin exportar')
    parser.add_argument('--identity', type=Path, default=IDENTITY)
    parser.add_argument('--output', type=Path, default=OUTPUT)
    parser.add_argument('--makemsix', type=Path)
    parser.add_argument('--store-build', type=int,
                        help='Tercer campo del MSIX para una actualización independiente de la Store')
    args = parser.parse_args()
    ci = os.environ.get('GITHUB_ACTIONS') == 'true'
    if ci and not (args.archive and args.validate_only):
        raise ValueError('Actions solo puede verificar el ZIP local con una identidad temporal.')
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as temp:
        work = Path(temp)
        if args.validate_only:
            product, destination = package.VALIDATION_ONLY, work / 'validation'
        else:
            if any(p.resolve().is_relative_to(ROOT) for p in (args.output, args.identity)):
                raise ValueError('Mantén la identidad y el MSIX fuera del repositorio.')
            product = package.identity(json.loads(args.identity.read_text(encoding='utf-8-sig')))
            destination = args.output
        if not args.makemsix and sys.platform != 'win32':
            args.makemsix = shutil.which('makemsix') or Path.home() / '.local/share/eri-msix/bin/makemsix'
        head = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
        if args.archive:
            archive, sha = args.archive, os.environ['GITHUB_SHA'] if ci else head
        else:
            archive, sha = fetch(args.run, work / 'artifacts')
        if head != sha:
            raise ValueError('La copia local y la ejecución de GitHub tienen commits distintos.')
        branch = os.environ['GITHUB_REF_NAME'] if ci else 'main'
        result = assemble(archive, work, destination, product, args.makemsix,
                          version=app_version(), commit=sha, branch=branch, store_build=args.store_build)
        if not args.validate_only:
            print(result)
            print(f'SHA-256  {package.digest(result)}')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError, zipfile.BadZipFile,
            subprocess.CalledProcessError) as exc:
        raise SystemExit(f'No se pudo validar el MSIX de escritorio. {exc}') from exc
