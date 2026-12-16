"""Create a private Store candidate from a verified portable kit. No uploads."""

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from xml.etree import ElementTree as ET
import zipfile

import package
from prepare import PROJECT, ROOT, msix_version

IDENTITY = Path.home() / '.config/eri-msix/identity.json'
LOGOS = {'Assets/' + logo for logo in package.LOGOS}
KIT = LOGOS | {'audit.json', package.PORTABLE, package.PORTABLE + '.sha256'}
RELEASE = package.REQUIRED | package.OPTIONAL
REPO = 'SkContreras/eri'
ARTIFACT = 'eri-store-portable-windows-x64'


def unpack(archive, folder, allowed, *, exact=False):
    """Accept regular files with known relative paths. Never run downloaded code."""
    with zipfile.ZipFile(archive) as bundle:
        entries = bundle.infolist()
        if sum(item.file_size for item in entries) > 256 * 1024 * 1024:
            raise ValueError('El contenido del ZIP supera el tamaño esperado.')
        names = {name.casefold() for name in allowed}
        seen = set()
        for entry in entries:
            name = entry.filename.replace('\\', '/')
            key = name.casefold()
            if key not in names or key in seen or (exact and name not in allowed):
                raise ValueError(f'Archivo inesperado o duplicado en el ZIP: {name}')
            seen.add(key)
            target = folder / name
            target.parent.mkdir(parents=True, exist_ok=True)
            with bundle.open(entry) as source, target.open('xb') as out:
                shutil.copyfileobj(source, out)
        if exact and seen != names:
            raise ValueError('El kit de Windows está incompleto.')


def api(path):
    return subprocess.check_output(['gh', 'api', f'repos/{REPO}/{path}'])


def fetch_kit(branch, folder):
    # Refuse a stale build even if an older run is green.
    commit = json.loads(api('branches/' + branch))['commit']['sha']
    runs = json.loads(api(f'actions/runs?head_sha={commit}&per_page=100'))['workflow_runs']
    run = next((item for item in runs if item['path'] == '.github/workflows/microsoft-store.yml'
                and item['head_branch'] == branch and item['head_sha'] == commit
                and item['event'] in ('push', 'workflow_dispatch')), None)
    if not run or run['conclusion'] != 'success':
        raise ValueError(f'La última revisión de {branch} aún no tiene una compilación correcta de Store.')
    artifacts = json.loads(api(f"actions/runs/{run['id']}/artifacts"))['artifacts']
    kit = [item for item in artifacts if item['name'] == ARTIFACT and not item['expired']]
    if len(kit) != 1:
        raise ValueError('Falta el kit de esa ejecución o ha caducado.')
    print(f"Descargando el kit de Windows · {run['html_url']}", flush=True)
    archive = folder / 'download.zip'
    archive.write_bytes(api(f"actions/artifacts/{kit[0]['id']}/zip"))
    if kit[0]['digest'] != 'sha256:' + package.digest(archive):
        raise ValueError('El ZIP no corresponde al SHA-256 publicado por GitHub.')
    unpack(archive, folder, KIT, exact=True)
    record = json.loads((folder / 'audit.json').read_text(encoding='utf8'))
    if record['commit'] != commit or record['msix_version'] != msix_version(run['run_number']):
        raise ValueError('La versión o el commit no corresponden a la ejecución de Actions.')


def read_kit(kit, release):
    audit = json.loads((kit / 'audit.json').read_text(encoding='utf8'))
    portable = kit / package.PORTABLE
    if audit['archives_sha256'] != {package.PORTABLE: package.digest(portable)}:
        raise ValueError('El ZIP portátil no supera la comprobación SHA-256.')
    unpack(portable, release, RELEASE)
    files = package.release_files(release)
    package.verify_player(release / 'libmpv-2.dll')
    for name in LOGOS:
        files[name] = kit / name
    if {k: package.digest(v) for k, v in files.items()} != audit['files_sha256']:
        raise ValueError('Algún archivo del kit ha cambiado.')
    revision = audit['commit']
    if revision:
        notice = (release / 'data/flutter_assets/assets/SOURCES.txt').read_text(encoding='utf8')
        if not re.fullmatch('[a-f0-9]{40}', revision) or f'/{REPO}/tree/{revision}' not in notice:
            raise ValueError('El aviso de código fuente no coincide con la compilación.')
    return files, audit


def check(archive, product):
    number = package.inspect_msix(archive, product)
    report = json.loads((archive.parent / 'audit.json').read_text(encoding='utf8'))
    if (report['msix_version'] != number or report['package_family_name'] != product.family
            or report['archives_sha256'].get(archive.name) != package.digest(archive)):
        raise ValueError('El MSIX no coincide con su registro de comprobación.')
    package.verify_zip(archive, report['files_sha256'], msix=True)
    return number


def create(kit, product, output, makemsix=None):
    with tempfile.TemporaryDirectory() as tmp:
        files, audit = read_kit(kit, Path(tmp).resolve() / 'release')
        number = audit['msix_version']
        package.verify_manifest(package.manifest(product, number), product)
        name = f'eri-partner-center-{number}-x64.msix'
        destination = output / number
        archive = destination / name
        if destination.exists():
            check(archive, product)
            previous = json.loads((destination / 'audit.json').read_text(encoding='utf8'))
            existing = dict(previous['files_sha256'])
            del existing['AppxManifest.xml']
            if existing != audit['files_sha256'] or previous['commit'] != audit['commit']:
                raise ValueError('Esa versión ya tiene otra compilación. Genera una versión más reciente.')
            return archive

        output.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=output) as staging:
            folder = Path(staging)
            candidate = folder / name
            hashes = package.write_msix(files, product, number, candidate, makemsix)
            sha = package.digest(candidate)
            audit['files_sha256'] = hashes
            audit['archives_sha256'][name] = sha
            audit['package_family_name'] = product.family
            audit['signed'] = False
            (folder / 'audit.json').write_text(json.dumps(audit, indent=2) + '\n', encoding='utf8')
            (folder / (name + '.sha256')).write_text(f'{sha}  {name}\n', encoding='ascii')
            with zipfile.ZipFile(candidate) as bundle:
                (folder / 'AppxManifest.xml').write_bytes(bundle.read('AppxManifest.xml'))
            check(candidate, product)
            folder.rename(destination)
        return archive


def main():
    parser = argparse.ArgumentParser(description='Preparar el MSIX local de Eri')
    source = parser.add_mutually_exclusive_group()
    source.add_argument('--branch', choices=['main', 'codex/edicion-microsoft-store'])
    source.add_argument('--kit', type=Path, default=PROJECT / 'artifacts')
    source.add_argument('--check', type=Path, metavar='MSIX')
    parser.add_argument('--identity', type=Path, default=IDENTITY)
    parser.add_argument('--output', type=Path, default=Path.home() / 'Downloads/Eri-Partner-Center')
    parser.add_argument('--makemsix', type=Path, help='Ruta a makemsix del SDK de Microsoft en Linux')
    args = parser.parse_args()
    if os.getenv('GITHUB_ACTIONS') == 'true':
        raise ValueError('Genera el MSIX exclusivamente en el equipo del publicador.')
    if any(path.resolve().is_relative_to(ROOT) for path in (args.identity, args.output)):
        raise ValueError('Mantén la identidad y el MSIX fuera del repositorio.')
    os.umask(0o077)
    if not args.identity.is_file():
        raise ValueError(f'Falta la identidad local de Partner Center en {args.identity}.')
    product = package.identity(json.loads(args.identity.read_text(encoding='utf-8-sig')))
    if args.check:
        number = check(args.check, product)
        print(f'MSIX verificado · {number} · {product.family} · {product.author}')
        return
    if sys.platform != 'win32' and not args.makemsix:
        args.makemsix = shutil.which('makemsix')
        if not args.makemsix:
            raise ValueError('Indica --makemsix con la ruta al SDK de Microsoft.')
    with tempfile.TemporaryDirectory() as tmp:
        if args.branch:
            args.kit = Path(tmp)
            fetch_kit(args.branch, args.kit)
        result = create(args.kit, product, args.output, args.makemsix)
    print(f'MSIX local verificado · {product.title} · {product.author} · Windows.Desktop x64')
    print(result)
    print(f'SHA-256  {package.digest(result)}')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError, zipfile.BadZipFile, ET.ParseError,
            subprocess.CalledProcessError) as exc:
        raise SystemExit(f'No se pudo validar el MSIX. {exc}') from exc
