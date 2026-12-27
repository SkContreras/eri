"""Adapt the locked image provider in a disposable checkout of the ANGLE trial."""

from pathlib import Path
import shutil
import sys

# Only the beta SDK adds "cover" to ResizeImagePolicy. The app uses fit and
# exact, which must stay identical across all three builds. Never edit Pub's
# shared package directory or change the production dependency graph.
COVER = """          case ResizeImagePolicy.cover:
            final int w = width ?? intrinsicWidth;
            final int h = height ?? intrinsicHeight;
            int ceilRatio(int a, int b) => 1 + (a - 1) ~/ b;
            final int scaledW = max(w, ceilRatio(h * intrinsicWidth, intrinsicHeight));
            final int scaledH = max(h, ceilRatio(w * intrinsicHeight, intrinsicWidth));
            if (!allowUpscaling &&
                (scaledW >= intrinsicWidth || scaledH >= intrinsicHeight)) {
              return const TargetImageSize();
            }
            return TargetImageSize(width: scaledW, height: scaledH);
"""


def prepare(cache: Path) -> None:
    package = 'extended_image_library'
    src = cache / 'hosted' / 'pub.dev' / f'{package}-4.0.6'
    dst = Path('build/windows-beta') / package
    override = Path('pubspec_overrides.yaml')
    if override.exists() or dst.exists():
        raise RuntimeError('Use a fresh comparison checkout.')
    rel = Path('lib/src/extended_resize_image_provider.dart')
    original = (src / rel).read_text(encoding='utf-8')
    marker = '          case ResizeImagePolicy.exact:'
    if original.count(marker) != 1 or 'case ResizeImagePolicy.cover:' in original:
        raise RuntimeError('Review the new upstream image provider.')
    shutil.copytree(src, dst)
    (dst / rel).write_text(original.replace(marker, COVER + marker), encoding='utf-8')
    with override.open('x', encoding='utf-8') as handle:
        handle.write('dependency_overrides:\n  media_kit:\n    path: third_party/media_kit\n'
                     f'  {package}:\n    path: {dst.as_posix()}\n')


if __name__ == '__main__':
    prepare(Path(sys.argv[1]))
