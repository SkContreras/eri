"""Stage an optional, private Windows x64 playback runtime from local archives.

Never changes an installation, the registry, or the machine's Python paths.
See docs/remaster.md for the required downloads and the separate export tools.
"""
import argparse
import hashlib
import io
from pathlib import Path
import subprocess
import tempfile
import zipfile

from prepare_remaster_models import MODELS, SHA256

PACKAGES = {
    '7zr.exe': 'e80db2dad715a6c5adabe292d31ed54e11f4e9b99ca349827b50573b175891bc',
    'mpv-dev-x86_64-20261210-git-afd386480c.7z': '9f7cb0c52e4e1297aa5ab2e33fe59273b81646a8d93b9361042d8d4c875d3af5',
    'python-3.13.13-embed-amd64.zip': '8766a8775746235e23cf5aee5027ab1060bb981d93110577adcf3508aa0cbd55',
    'VapourSynth64-Portable-R83.zip': '952ea4889d67ea5289a173daa8ea1c01a49a6349d8cf3e8f278f5de85bba2c25',
    'vapoursynth_mlrt_ncnn-17.1.2-py3-none-win_amd64.whl': '6e8d463a53f3d285bdb1dd265bfe5c2e9b90df3d3c29433b199f40cee18d668f',
    'models.v15.16.7z': SHA256,
}


def prepare(cache, destination):
    if destination.exists() or destination.is_symlink():
        raise FileExistsError(destination)
    for name, digest in PACKAGES.items():
        with (cache / name).open('rb') as f:
            if hashlib.file_digest(f, 'sha256').hexdigest() != digest:
                raise ValueError(f'Unexpected SHA-256 for {name}')
    seven, mpv, python, vs, plugin, models = (cache / key for key in PACKAGES)
    with tempfile.TemporaryDirectory(dir=destination.parent) as temp:
        stage = Path(temp) / 'staged'
        runtime = stage / 'restoration'
        packages = runtime / 'Lib' / 'site-packages'
        with zipfile.ZipFile(python) as z:
            z.extractall(runtime)
        # Keep the embedded interpreter isolated. Only the bundled modules
        # and the private plugin directory are importable.
        (runtime / 'python313._pth').write_text(
            'python313.zip\n.\nLib\\site-packages\n', encoding='ascii')
        with zipfile.ZipFile(vs) as z:
            wheel = z.read('wheel/vapoursynth-83-cp312-abi3-win_amd64.whl')
        for archive in (io.BytesIO(wheel), plugin):
            with zipfile.ZipFile(archive) as z:
                z.extractall(packages, [n for n in z.namelist() if not n.endswith('.pdb')])
        plugins = packages / 'vapoursynth' / 'plugins'
        for archive, output, members in (
            (mpv, stage, ['libmpv-2.dll']),
            (models, plugins, [f'models\\{sub}\\{name}' for name, sub in MODELS.items()]),
        ):
            subprocess.run([str(seven), 'x', '-y', f'-o{output}', str(archive), *members],
                           cwd=temp, check=True, timeout=360)
            for member in members:
                if (output / member).stat().st_size == 0:
                    raise ValueError(member)
        stage.rename(destination)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('cache', type=Path)
    parser.add_argument('destination', type=Path)
    args = parser.parse_args()
    prepare(args.cache.resolve(), args.destination.absolute())
