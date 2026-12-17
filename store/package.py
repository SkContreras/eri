"""Build the portable kit. CI uses a disposable manifest for MakeAppx only."""

from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from xml.etree import ElementTree as ET
import zipfile

from prepare import PROJECT, app_version, build_version

RELEASE = PROJECT / 'build/windows/x64/runner/Release'
OUTPUT = PROJECT / 'artifacts'
EXE = 'eri_store.exe'
DESKTOP_EXE = 'sameeri.exe'
PORTABLE = 'eri-store-windows-x64.zip'
PLAYER_SHA256 = '02294dae539c811a4439e6947f057df43fec7efe2386ce84148e91939600520c'
IDENTITY_FIELDS = ('Name', 'Publisher', 'PublisherDisplayName', 'DisplayName')
OLD_PREVIEW = ('Sameeri.Preview', 'CN=Sameeri Preview', 'Sameeri Preview', 'Sameeri Preview')
XMLNS = 'http://schemas.microsoft.com/appx/manifest/foundation/windows10'
UAP = 'http://schemas.microsoft.com/appx/manifest/uap/windows10'
RESCAP = 'http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities'
LOGOS = ('StoreLogo.png', 'Square150x150Logo.png', 'Square44x44Logo.png')
REQUIRED = {
    EXE, 'flutter_windows.dll', 'libmpv-2.dll', 'msvcp140.dll', 'vcruntime140.dll',
    'flutter_secure_storage_windows_plugin.dll', 'media_kit_video_plugin.dll',
    'media_kit_libs_windows_video_plugin.dll',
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

    @property
    def family(self):
        # MSIX publisher ID: first 64 bits of SHA-256 in Windows base32.
        alphabet = '0123456789abcdefghjkmnpqrstvwxyz'
        prefix = hashlib.sha256(self.publisher.encode('utf-16-le')).digest()[:8]
        bits = int.from_bytes(prefix, 'big') << 1
        return self.name + '_' + ''.join(alphabet[bits >> n & 31] for n in range(60, -1, -5))


VALIDATION_ONLY = Identity('Example.Validation', 'CN=Local Test', 'Local Test', 'Local Test')


def identity(settings):
    """Read only explicitly supplied local data, never CI variables or defaults."""
    fields = (*IDENTITY_FIELDS, 'PackageFamilyName')
    if not isinstance(settings, dict) or set(settings) != set(fields):
        raise ValueError('Datos de Partner Center necesarios: ' + ', '.join(fields))
    for field, value in settings.items():
        if not isinstance(value, str) or not value.strip() or value != value.strip() or not value.isprintable():
            raise ValueError(f'Revisar {field} en la identidad local.')
        if value.casefold() in {v.casefold() for v in (*OLD_PREVIEW, VALIDATION_ONLY.name,
                                                        VALIDATION_ONLY.publisher, VALIDATION_ONLY.title)}:
            raise ValueError(f'Identidad de prueba no admitida en {field}.')
    product = Identity(*(settings[key] for key in IDENTITY_FIELDS))
    if not re.fullmatch(r'[a-zA-Z0-9.-]{3,50}', product.name) or not re.fullmatch(r'CN=\S.*', product.publisher):
        raise ValueError('Revisar Package/Identity/Name y Publisher en Partner Center.')
    if product.family != settings['PackageFamilyName']:
        raise ValueError('El nombre y el editor no generan la familia de paquetes de la reserva.')
    return product


def verify_manifest(data, expected, *, desktop=False):
    """Inspect the actual XML and compare all four fields, including case."""
    root = ET.fromstring(data)
    identities = root.findall(f'{{{XMLNS}}}Identity')
    props = root.findall(f'{{{XMLNS}}}Properties')
    if root.tag != f'{{{XMLNS}}}Package' or len(identities) != 1 or len(props) != 1:
        raise ValueError('Se esperaba un paquete con una identidad única.')
    ident = identities[0]
    actual = (ident.get('Name'), ident.get('Publisher'),
              props[0].findtext(f'{{{XMLNS}}}PublisherDisplayName'),
              props[0].findtext(f'{{{XMLNS}}}DisplayName'))
    wanted = (expected.name, expected.publisher, expected.author, expected.title)
    differences = [k for k, value, target in zip(IDENTITY_FIELDS, actual, wanted) if value != target]
    if differences:
        raise ValueError('El MSIX difiere de la reserva local en ' + ', '.join(differences))
    packages = root.findall('{*}Applications/{*}Application')
    families = root.findall('{*}Dependencies/{*}TargetDeviceFamily')
    caps = root.findall('{*}Capabilities/*')
    if ident.get('ProcessorArchitecture') != 'x64' or (
            [item.get('Name') for item in families] != ['Windows.Desktop']):
        raise ValueError('Solo se admite Windows.Desktop x64.')
    executable = DESKTOP_EXE if desktop else EXE
    if len(packages) != 1 or packages[0].get('Id') != 'Eri' or packages[0].get('Executable') != executable or (
            packages[0].get('EntryPoint') != 'Windows.FullTrustApplication'):
        raise ValueError('Ejecutable o punto de entrada de Windows incorrecto.')
    extensions = root.findall('.//{*}Extensions/*')
    if desktop:
        if (len(extensions) != 1 or extensions[0].tag != f'{{{UAP}}}Extension' or
                extensions[0].attrib != {'Category': 'windows.protocol'} or
                [(p.tag, p.attrib) for p in extensions[0]] != [(f'{{{UAP}}}Protocol', {'Name': 'sameeri'})]):
            raise ValueError('Se esperaba solo el protocolo sameeri.')
    elif extensions:
        raise ValueError('El paquete de biblioteca local no admite extensiones.')
    visual = packages[0].find(f'{{{UAP}}}VisualElements')
    if visual is None or visual.get('DisplayName') != actual[3]:
        raise ValueError('El nombre visible de la aplicación no coincide con DisplayName.')
    if [(c.tag, c.get('Name')) for c in caps] != [(f'{{{RESCAP}}}Capability', 'runFullTrust')]:
        raise ValueError('La aplicación Win32 requiere únicamente runFullTrust.')
    package_version = ident.get('Version', '')
    if not re.fullmatch(r'[1-9]\d{0,4}\.\d{1,5}\.\d{1,5}\.0', package_version) or any(
            int(n) > 65535 for n in package_version.split('.')):
        raise ValueError('La versión MSIX debe ser X.Y.Z.0 con X positivo.')
    return package_version


def inspect_msix(path, expected, *, desktop=False):
    with zipfile.ZipFile(path) as bundle:
        if bundle.namelist().count('AppxManifest.xml') != 1:
            raise ValueError('Debe haber un único AppxManifest.xml en el MSIX.')
        return verify_manifest(bundle.read('AppxManifest.xml'), expected, desktop=desktop)


def manifest(product, package_version, *, desktop=False):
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
    app = ET.SubElement(apps, 'Application', Id='Eri', Executable=DESKTOP_EXE if desktop else EXE,
                        EntryPoint='Windows.FullTrustApplication')
    ET.SubElement(app, f'{{{UAP}}}VisualElements', DisplayName=product.title,
                  Description=product.title, BackgroundColor='#171A2D',
                  Square150x150Logo=r'Assets\Square150x150Logo.png',
                  Square44x44Logo=r'Assets\Square44x44Logo.png')
    if desktop:
        extensions = ET.SubElement(app, 'Extensions')
        protocol = ET.SubElement(extensions, f'{{{UAP}}}Extension', Category='windows.protocol')
        ET.SubElement(protocol, f'{{{UAP}}}Protocol', Name='sameeri')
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


def write_msix(files, product, number, destination, makemsix=None, *, desktop=False):
    """Only temporary layouts contain a manifest. Never sign or upload."""
    if destination.exists():
        raise FileExistsError(destination)
    with tempfile.TemporaryDirectory() as temp:
        layout = Path(temp) / 'layout'
        for name, file in files.items():
            target = layout / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(file, target)
        xml = layout / 'AppxManifest.xml'
        xml.write_bytes(manifest(product, number, desktop=desktop))
        expected = {name: digest(file) for name, file in files.items()}
        expected[xml.name] = digest(xml)
        candidate = Path(temp) / 'application.msix'
        if makemsix:
            command = [str(makemsix), 'pack', '-d', str(layout), '-p', str(candidate)]
        else:
            command = [str(makeappx()), 'pack', '/h', 'SHA256', '/d', str(layout), '/p', str(candidate)]
        subprocess.run(command, check=True)
        verify_zip(candidate, expected, msix=True)
        if inspect_msix(candidate, product, desktop=desktop) != number:
            raise ValueError('Cambió la versión del MSIX empaquetado.')
        with candidate.open('rb') as stream, destination.open('xb') as output:
            shutil.copyfileobj(stream, output)
        return expected


def build():
    # CI and local Flutter builds produce the same kit, regardless of env.
    number = build_version()
    files = release_files(RELEASE)
    verify_player(RELEASE / 'libmpv-2.dll')
    OUTPUT.mkdir()
    portable = OUTPUT / PORTABLE
    with zipfile.ZipFile(portable, 'x', zipfile.ZIP_DEFLATED) as bundle:
        for name, file in files.items():
            bundle.write(file, name)
    verify_zip(portable, {name: digest(file) for name, file in files.items()})
    (OUTPUT / 'Assets').mkdir()
    for logo in LOGOS:
        name = 'Assets/' + logo
        shutil.copyfile(PROJECT / 'logos' / logo, OUTPUT / name)
        files[name] = OUTPUT / name

    with tempfile.TemporaryDirectory() as temp:
        hashes = write_msix(files, VALIDATION_ONLY, number, Path(temp) / 'validation.msix')
    del hashes['AppxManifest.xml']
    sha = digest(portable)
    audit = {
        'app_version': app_version(), 'msix_version': number,
        'commit': os.environ.get('GITHUB_SHA'), 'capabilities': ['runFullTrust'],
        'device_families': ['Windows.Desktop'], 'architecture': 'x64',
        'player': {'mpv': '0.42.0', 'ffmpeg': '9.1', 'javascript': False, 'lua': False,
                   'renderers': ['Direct3D 11', 'software']},
        'files_sha256': hashes, 'archives_sha256': {PORTABLE: sha},
    }
    (OUTPUT / 'audit.json').write_text(json.dumps(audit, indent=2) + '\n', encoding='utf8')
    (OUTPUT / (PORTABLE + '.sha256')).write_text(f'{sha}  {PORTABLE}\n', encoding='ascii')
    print(f'Kit portátil verificado · {len(files)} archivos · SHA-256 {sha}')


if __name__ == '__main__':
    build()
