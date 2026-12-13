"""Create and inspect the offline portable build and unsigned Store MSIX."""

from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
from xml.etree import ElementTree as ET
import zipfile

from prepare import PROJECT, ROOT, app_version

RELEASE = PROJECT / 'build/windows/x64/runner/Release'
LAYOUT = PROJECT / 'layout'
OUTPUT = PROJECT / 'artifacts'
EXE = 'sameeri_store.exe'
PLAYER_SHA256 = '02294dae539c811a4439e6947f057df43fec7efe2386ce84148e91939600520c'
IDENTITY_FIELDS = ('STORE_IDENTITY_NAME', 'STORE_PUBLISHER',
                   'STORE_PUBLISHER_DISPLAY_NAME', 'STORE_DISPLAY_NAME')
XMLNS = 'http://schemas.microsoft.com/appx/manifest/foundation/windows10'
UAP = 'http://schemas.microsoft.com/appx/manifest/uap/windows10'
RESCAP = 'http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities'
LOGOS = ('StoreLogo.png', 'Square150x150Logo.png', 'Square44x44Logo.png')
REQUIRED = {
    EXE, 'flutter_windows.dll', 'libmpv-2.dll', 'msvcp140.dll', 'vcruntime140.dll',
    'flutter_secure_storage_windows_plugin.dll', 'media_kit_video_plugin.dll',
    'media_kit_libs_windows_video_plugin.dll', 'libEGL.dll', 'libGLESv2.dll',
    'data/icudtl.dat', 'data/app.so',
    *('data/flutter_assets/' + entry for entry in (
        'AssetManifest.bin', 'FontManifest.json', 'NOTICES.Z',
        'fonts/MaterialIcons-Regular.otf', 'assets/sample.mp4',
        'assets/privacy.es.txt', 'assets/privacy.en.txt', 'assets/LICENSE.txt',
        'assets/SOURCES.txt', 'assets/GPL-3.0.txt',
        'assets/LGPL-2.1.txt', 'assets/LGPL-3.0.txt',
    )),
}
OPTIONAL = {
    'd3dcompiler_47.dll', 'vk_swiftshader.dll', 'vulkan-1.dll', 'zlib.dll',
    'msvcp140_1.dll', 'msvcp140_2.dll', 'msvcp140_atomic_wait.dll',
    'msvcp140_codecvt_ids.dll', 'concrt140.dll', 'vcruntime140_1.dll',
    'vcruntime140_threads.dll', 'vccorlib140.dll',
    'data/flutter_assets/NativeAssetsManifest.json',
    'data/flutter_assets/shaders/ink_sparkle.frag',
    'data/flutter_assets/shaders/stretch_effect.frag',
}
# Defense in depth if a shared Dart module starts importing community code.
COMMUNITY_MARKERS = (
    'tioanime.com', 'hentaila.com', 'jkanime.net', 'animeav1.com', 'katanime.net',
    'animefenix.vip', 'url_source_adapter.js', 'raw.githubusercontent.com/skcontreras/eri',
    'github.com/skcontreras/eri/releases', 'quickjs_c_bridge', 'webview2loader',
)


@dataclass(frozen=True)
class Identity:
    name: str
    publisher: str
    author: str
    title: str
    preview: bool = False


def identity(env):
    values = [env.get(key, '').strip() for key in IDENTITY_FIELDS]
    if not any(values):
        return Identity('Sameeri.Preview', 'CN=Sameeri Preview', 'Sameeri Preview',
                        'Sameeri Preview', preview=True)
    if not all(values):
        raise ValueError('Se necesitan los cuatro valores de Identidad del producto.')
    if not re.fullmatch(r'[a-zA-Z0-9.-]{3,50}', values[0]) or not values[1].startswith('CN='):
        raise ValueError('Revisar Package/Identity/Name y Publisher en Partner Center.')
    if any(not field.isprintable() for field in values):
        raise ValueError('La identidad contiene caracteres de control.')
    return Identity(*values)


def version(number):
    # Partner Center owns the fourth field. The release tag is independent.
    if not 1 <= number <= 0xffffffff:
        raise ValueError('Número de compilación fuera de rango')
    minor, build = divmod(number, 65536)
    return f'1.{minor}.{build}.0'


def manifest(product, package_version):
    ET.register_namespace('', XMLNS)
    ET.register_namespace('uap', UAP)
    ET.register_namespace('rescap', RESCAP)
    package = ET.Element(f'{{{XMLNS}}}Package', IgnorableNamespaces='uap rescap')
    ET.SubElement(package, 'Identity', Name=product.name, Publisher=product.publisher,
                  Version=package_version, ProcessorArchitecture='x64')
    props = ET.SubElement(package, 'Properties')
    ET.SubElement(props, 'DisplayName').text = product.title
    ET.SubElement(props, 'PublisherDisplayName').text = product.author
    ET.SubElement(props, 'Logo').text = r'Assets\StoreLogo.png'
    deps = ET.SubElement(package, 'Dependencies')
    ET.SubElement(deps, 'TargetDeviceFamily', Name='Windows.Desktop',
                  MinVersion='10.0.19041.0', MaxVersionTested='10.0.26100.0')
    languages = ET.SubElement(package, 'Resources')
    for language in ('es-ES', 'en-US'):
        ET.SubElement(languages, 'Resource', Language=language)
    apps = ET.SubElement(package, 'Applications')
    app = ET.SubElement(apps, 'Application', Id='Sameeri', Executable=EXE,
                        EntryPoint='Windows.FullTrustApplication')
    ET.SubElement(app, f'{{{UAP}}}VisualElements', DisplayName=product.title,
                  Description=product.title, BackgroundColor='#171A2D',
                  Square150x150Logo=r'Assets\Square150x150Logo.png',
                  Square44x44Logo=r'Assets\Square44x44Logo.png')
    caps = ET.SubElement(package, 'Capabilities')
    ET.SubElement(caps, f'{{{RESCAP}}}Capability', Name='runFullTrust')
    ET.indent(package)
    return ET.tostring(package, encoding='utf-8', xml_declaration=True)


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def check_code(data):
    lower = data.lower()
    for marker in COMMUNITY_MARKERS:
        if marker.encode() in lower or marker.encode('utf-16-le') in lower:
            raise ValueError(f'Código comunitario inesperado en el binario: {marker}')


def verify_player(path):
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != PLAYER_SHA256:
        raise ValueError('Cambió libmpv. Revisar licencia, código fuente y opciones de compilación.')
    required = (b'-Djavascript=disabled', b'-Dlua=disabled', b'-Dgpl=false')
    if any(flag not in data for flag in required):
        raise ValueError('Compilación de libmpv no admitida.')


def release_files(release):
    allowed = {path.lower() for path in REQUIRED | OPTIONAL}
    files = {}
    seen = set()
    for path in sorted(release.rglob('*')):
        if path.is_symlink() or path.resolve() != path.absolute():
            raise ValueError(f'Enlace inesperado: {path}')
        if path.is_dir():
            continue
        name = path.relative_to(release).as_posix()
        if '/' not in name and path.suffix.lower() in ('.lib', '.pdb', '.exp', '.ilk'):
            continue
        key = name.lower()
        if key not in allowed or key in seen or path.stat().st_size == 0:
            raise ValueError(f'Archivo inesperado, vacío o duplicado: {name}')
        if key in ('data/app.so', EXE):
            check_code(path.read_bytes())
        seen.add(key)
        files[name] = path
    missing = {path.lower() for path in REQUIRED} - seen
    if missing:
        raise ValueError(f'Faltan componentes: {sorted(missing)}')
    return files


def verify_zip(archive, expected, *, msix=False):
    with zipfile.ZipFile(archive) as bundle:
        contents = {entry.filename.replace('\\', '/'): entry for entry in bundle.infolist()}
        metadata = {'AppxBlockMap.xml', '[Content_Types].xml'} if msix else set()
        wanted = set(expected) | metadata
        if len(contents) != len(bundle.infolist()) or set(contents) != wanted:
            raise ValueError(f'Contenido distinto en {archive.name}: {set(contents) ^ wanted}')
        for name, sha in sorted(expected.items()):
            with bundle.open(contents[name]) as stream:
                if hashlib.file_digest(stream, 'sha256').hexdigest() != sha:
                    raise ValueError(f'Contenido alterado: {name}')


def makeappx():
    kit = Path(os.environ['ProgramFiles(x86)']) / 'Windows Kits/10/bin'
    candidates = [p for p in kit.glob('*/x64/makeappx.exe')
                  if re.fullmatch(r'\d+\.\d+\.\d+\.\d+', p.parents[1].name)]
    if not candidates:
        raise ValueError('Se requiere MakeAppx.exe del SDK de Windows 10 u 11.')
    return max(candidates, key=lambda p: tuple(map(int, p.parents[1].name.split('.'))))


def build():
    product = identity(os.environ)
    package_version = version(int(os.getenv('GITHUB_RUN_NUMBER', '1')))
    edition = 'preview' if product.preview else 'partner-center'
    files = release_files(RELEASE)
    verify_player(RELEASE / 'libmpv-2.dll')
    hashes = {name: digest(file) for name, file in files.items()}
    OUTPUT.mkdir()
    LAYOUT.mkdir()
    portable = OUTPUT / 'sameeri-store-windows-x64.zip'
    with zipfile.ZipFile(portable, 'w', zipfile.ZIP_DEFLATED) as bundle:
        for name, file in files.items():
            bundle.write(file, name)
            target = LAYOUT / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(file, target)
    verify_zip(portable, hashes)

    (LAYOUT / 'AppxManifest.xml').write_bytes(manifest(product, package_version))
    (LAYOUT / 'Assets').mkdir()
    for logo in LOGOS:
        shutil.copyfile(PROJECT / 'logos' / logo, LAYOUT / 'Assets' / logo)
    for name in ['AppxManifest.xml', *('Assets/' + logo for logo in LOGOS)]:
        hashes[name] = digest(LAYOUT / name)
    msix = OUTPUT / f'sameeri-{edition}-{package_version}-x64.msix'
    subprocess.run([str(makeappx()), 'pack', '/o', '/h', 'SHA256',
                    '/d', str(LAYOUT), '/p', str(msix)], check=True)
    verify_zip(msix, hashes, msix=True)
    audit = {
        'identity': product.name, 'preview': product.preview, 'signed': False,
        'edition': edition, 'app_version': app_version(), 'msix_version': package_version,
        'commit': os.environ.get('GITHUB_SHA'), 'capabilities': ['runFullTrust'],
        'player': {'mpv': '0.42.0', 'ffmpeg': '9.1', 'javascript': False, 'lua': False},
        'files_sha256': hashes, 'archives_sha256': {},
    }
    for artifact in [msix, portable]:
        sha = digest(artifact)
        print(f'SHA-256  {artifact.name}  {sha}')
        audit['archives_sha256'][artifact.name] = sha
        (OUTPUT / (artifact.name + '.sha256')).write_text(
            f'{sha}  {artifact.name}\n', encoding='ascii')
    (OUTPUT / 'audit.json').write_text(json.dumps(audit, indent=2) + '\n', encoding='utf8')
    shutil.copyfile(LAYOUT / 'AppxManifest.xml', OUTPUT / 'AppxManifest.xml')
    print(f'Compilación verificada: {msix.name} ({len(hashes)} archivos)')


if __name__ == '__main__':
    build()
