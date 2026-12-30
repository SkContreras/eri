"""Prepare an isolated Flutter project for the generic Microsoft Store build."""

import argparse
from pathlib import Path
import shutil
import subprocess

from prepare import ROOT


def stage(destination: Path):
    # Use tracked inputs only. Never change the original pubspec or reuse a
    # desktop build tree, generated plugin links or an old AssetManifest.
    destination.mkdir(parents=True, exist_ok=False)
    names = subprocess.check_output([
        'git', 'ls-files', '-z', '--', '.fvmrc', '.metadata', 'LICENSE',
        'assets', 'lib', 'third_party/media_kit', 'windows', 'pubspec.lock',
        'desktop/preview_health.cmake', 'desktop/episode_web_media.h',
        'desktop/video_output_status.cc', 'desktop/video_output_status.h',
        'scripts/build-windows.ps1', 'test/store_sources_test.dart',
        'test/user_repository_test.dart',
        'test/eri_onboarding_test.dart',
        'test/public_video_resolver_test.dart', 'test/extension_attachment_test.dart',
        'test/chat_web_link_test.dart', 'test/guarded_mp4_session_test.dart',
        'test/discover_source_section_test.dart', 'test/discover_catalog_test.dart',
    ], cwd=ROOT).decode('utf8').split('\0')
    for name in names:
        if not name or name.startswith('assets/desktop/') or name == 'assets/anime4k/Remaster.vpy':
            continue
        source = ROOT / name
        if source.is_symlink() or not source.is_file():
            raise ValueError(f'Entrada de compilación no válida: {name}')
        target = destination / name
        target.parent.mkdir(parents=True, exist_ok=True)
        # Keep the declared artwork directory, but leave its instructions out
        # of the packaged app. Future artwork still goes through validation.
        if name == 'assets/community/showcase/README.md':
            continue
        shutil.copyfile(source, target)

    # Share origin checks and HTML media controls, without the desktop site's
    # frame scripts. The Windows runner includes these paths relative to itself.
    shutil.copyfile(ROOT / 'store/episode_web_policy.h', destination / 'desktop/episode_web_policy.h')

    # The news section uses a static configuration, unrelated to playback.
    shutil.copyfile(ROOT / 'extensions/news.json', destination / 'assets/news.json')
    manifest = (ROOT / 'pubspec.yaml').read_text(encoding='utf8').splitlines()
    for entry in ('assets/desktop/site_rules.js', 'extensions/', 'index.json'):
        manifest.remove('    - ' + entry)
    manifest.insert(manifest.index('    - assets/js/'), '    - assets/news.json')
    manifest.insert(manifest.index('    - assets/js/'), '    - assets/store_guide/')
    (destination / 'pubspec.yaml').write_text('\n'.join(manifest) + '\n', encoding='utf8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('destination', type=Path, help='Nueva carpeta de compilación')
    stage(parser.parse_args().destination)
