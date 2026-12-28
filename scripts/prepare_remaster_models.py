"""Extract only Sameeri's ONNX networks from a verified local vs-mlrt archive."""
import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile

SHA256 = 'd4eaa8c1c4459082185a9e1a2c54d7e2c776abeea6aef6aee0cb8f6c151dfb02'
MODELS = {
    'up2x-latest-conservative.onnx': 'cugan',
    'up4x-latest-conservative.onnx': 'cugan',
    'RealESRGANv2-animevideo-xsx2.onnx': 'RealESRGANv2',
    'realesr-animevideov3.onnx': 'RealESRGANv2',
}


def prepare(archive, destination):
    if destination.exists() or destination.is_symlink():
        raise ValueError(f'La carpeta ya existe. Elige una carpeta nueva. {destination}')
    with archive.open('rb') as file:
        if hashlib.file_digest(file, 'sha256').hexdigest() != SHA256:
            raise ValueError('SHA-256 incorrecto. Se requiere models.v15.16.7z de vs-mlrt.')
    exe = shutil.which('7zz') or shutil.which('7z')
    if not exe:
        raise ValueError('Instala 7-Zip y añade 7z o 7zz al PATH.')
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as work:
        folder = Path(work)
        subprocess.run([exe, 'e', '-r', '-y', str(archive.resolve()), *MODELS],
                       check=True, cwd=folder, timeout=360)
        output = folder / 'models'
        for filename, subdir in MODELS.items():
            src = folder / filename
            if not src.is_file() or src.stat().st_size == 0:
                raise ValueError(f'Falta {filename} en el paquete de modelos.')
            (output / subdir).mkdir(parents=True, exist_ok=True)
            src.rename(output / subdir / filename)
        output.rename(destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive', type=Path, help='models.v15.16.7z')
    parser.add_argument('--directory', type=Path, default=Path.home() / '.sameeri' / 'models')
    args = parser.parse_args()
    destination = args.directory.expanduser().absolute()
    try:
        prepare(args.archive.expanduser(), destination)
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        parser.error(str(exc))
    print(f'Modelos verificados en {destination}')


if __name__ == '__main__':
    main()
