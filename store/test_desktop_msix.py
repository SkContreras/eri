"""Verify packaging and provenance without needing an SDK or a Store account."""

import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import local_msix as desktop
import package
import stage_store


class DesktopPackageTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.zip = self.root / desktop.ZIP
        self.product = package.VALIDATION_ONLY
        self.build = dict(version='0.1.18+16', branch='main', commit='a' * 40)
        self.body = dict.fromkeys(desktop.REQUIRED, b'payload')
        self.body['build-info.json'] = json.dumps(dict(
            source_branch='main', source_commit='a' * 40, version='0.1.18+16',
            platform='windows-x64', application='Sameeri', edition='store-generic')).encode()
        for logo, size in desktop.LOGOS.items():
            self.body['Assets/' + logo] = (
                b'\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR' + size.to_bytes(4, 'big') * 2)
        self.body['data/app.so'] = b'jiruhub-store'
        self.body['sameeri.exe'] = b'MZ' + bytes(58) + b'\x40\x00\x00\x00PE\x00\x00\x64\x86'

    def test_store_stages_the_same_native_renderer_and_only_generic_rules(self):
        destination = self.root / 'generic'
        stage_store.stage(destination)
        for path in ('desktop/video_output_status.cc', 'desktop/video_output_status.h',
                     'windows/media_kit_video.patch', 'windows/media_kit_memory.patch',
                     'windows/video_texture_transition.h', 'windows/video_texture_marker.h',
                     'windows/sameeri_video_memory.h', 'windows/sameeri_software_upload.h',
                     'lib/services/media/windows_texture_probe.dart',
                     'lib/services/media/video_output_status.dart'):
            self.assertEqual((destination / path).read_bytes(),
                             (stage_store.ROOT / path).read_bytes(), path)
        self.assertEqual((destination / 'desktop/episode_web_policy.h').read_bytes(),
                         (stage_store.ROOT / 'store/episode_web_policy.h').read_bytes())
        self.assertFalse((destination / 'third_party/media_kit_video_windows').exists())
        self.assertFalse((destination / 'assets/desktop').exists())
        self.assertTrue((destination / 'assets/community/showcase').is_dir())
        self.assertFalse((destination / 'assets/community/showcase/README.md').exists())

    def write(self):
        with zipfile.ZipFile(self.zip, 'w') as bundle:
            for name, data in self.body.items():
                bundle.writestr(name, data)
        Path(str(self.zip) + '.sha256').write_text(
            package.digest(self.zip) + '  ' + desktop.ZIP + '\n', encoding='ascii')

    def unpack(self):
        return desktop.unpack(self.zip, self.root / 'desktop', **self.build)

    def test_desktop_version_and_protocol(self):
        self.assertEqual(desktop.package_version('0.1.18+16'), '1.1.18.0')
        for version in ('0.1.18', '0.1.18-rc', '65535.0.0+1', '0.65536.18+1'):
            with self.assertRaises(ValueError):
                desktop.package_version(version)
        manifest = package.manifest(self.product, '1.1.18.0', desktop=True)
        self.assertEqual(package.verify_manifest(manifest, self.product, desktop=True), '1.1.18.0')
        with self.assertRaises(ValueError):
            package.verify_manifest(manifest, self.product)
        for old, new in ((b'sameeri.exe', b'eri_store.exe'), (b'Name="sameeri"', b'Name="other"')):
            with self.assertRaises(ValueError):
                package.verify_manifest(manifest.replace(old, new), self.product, desktop=True)

    def test_store_update_preserves_source_version_and_reserved_revision(self):
        self.assertEqual(desktop.package_version('0.1.29+29'), '1.1.29.0')
        self.assertEqual(desktop.package_version('0.1.29+29', 30), '1.1.30.0')
        for build in (28, -1, 65536):
            with self.assertRaises(ValueError):
                desktop.package_version('0.1.29+29', build)
        self.write()
        with self.assertRaisesRegex(ValueError, 'compilación'):
            desktop.assemble(self.zip, self.root, self.root / 'out', self.product, None,
                             version='0.1.29+29', branch='main', commit='a' * 40, store_build=30)

    def test_reject_legacy_app_or_different_commit(self):
        self.write()
        self.build['commit'] = 'b' * 40
        with self.assertRaisesRegex(ValueError, 'compilación'):
            self.unpack()
        self.body['eri_store.exe'] = self.body.pop('sameeri.exe')
        self.write()
        with self.assertRaisesRegex(ValueError, 'inesperado'):
            desktop.unpack(self.zip, self.root / 'legacy', **self.build)

    def test_reject_changed_zip_and_incomplete_payload(self):
        del self.body['quickjs_c_bridge_plugin.dll']
        self.write()
        with self.assertRaisesRegex(ValueError, 'Faltan componentes'):
            self.unpack()
        self.zip.write_bytes(b'not a desktop payload')
        with self.assertRaisesRegex(ValueError, 'SHA-256'):
            self.unpack()

    def test_reject_desktop_or_provider_specific_sources(self):
        for name, body in [
            ('sameeri.exe', self.body['sameeri.exe'] + b'AnImeYt.Cc'),
            ('sameeri.exe', self.body['sameeri.exe'] + 'latanime.ORG'.encode('utf-16-le')),
            ('data/app.so', b'desktop'),
            ('data/app.so', b'jiruhub-store example TioAnime.com'),
            ('data/app.so', b'jiruhub-store AnimeAV1'),
            ('data/app.so', b'jiruhub-store' + 'JKAnime'.encode('utf-16-le')),
            ('data/flutter_assets/assets/js/url_source_adapter.js', b'latanime.org'),
            ('data/flutter_assets/Index.json', b'[]'),
            ('data/flutter_assets/extensions/catalog.js', b'code'),
            ('data/flutter_assets/assets/desktop/site_rules.js', b'code'),
            ('data/flutter_assets/assets/js/unreviewed.js', b'code'),
            ('data/flutter_assets/packages/media_kit/assets/web/unreviewed.js', b'code'),
            ('data/flutter_assets/packages/quickjs_engine/assets/js/fetch.js', b'mytsumi.com'),
        ]:
            with self.subTest(name=name), patch.dict(self.body, {name:body}):
                self.write()
                with tempfile.TemporaryDirectory() as folder, self.assertRaises(ValueError):
                    desktop.unpack(self.zip, Path(folder), **self.build)

    def test_only_bundled_anime4k_shaders_are_allowed(self):
        shaders = {
            'data/flutter_assets/assets/anime4k/' + shader.name: shader.read_bytes()
            for shader in (Path(__file__).resolve().parents[1] / 'assets/anime4k').glob('*.glsl')
        }
        self.assertEqual(shaders.keys(), desktop.ANIME4K_SHADERS)
        self.body.update(shaders)
        self.write()
        self.unpack()
        for path in ('assets/anime4k/extra.glsl', 'assets/anime4k/Remaster.vpy',
                     'assets/Anime4K_Restore_CNN_M.glsl'):
            with self.subTest(path=path), self.assertRaises(ValueError):
                member = zipfile.ZipInfo('data/flutter_assets/' + path)
                member.file_size = 128
                desktop.checked_name(member, set())

    def test_reject_unsafe_members(self):
        for path in ('../payload.dll', 'C:/root.dll', 'data/flutter_assets/../x.js',
                     'data/flutter_assets/COM1.png', 'data/flutter_assets/app.pfx',
                     'SAMEERI.EXE', 'identity.json', 'other.exe', 'data/app.so:abc',
                     'data/flutter_assets/a.ps1'):
            with self.subTest(path=path), self.assertRaises(ValueError):
                member = zipfile.ZipInfo(path)
                member.file_size = 128
                desktop.checked_name(member, {'sameeri.exe'})
        link = zipfile.ZipInfo('data/flutter_assets/a.png')
        link.external_attr = 0o120777 << 16
        link.file_size = 32
        with self.assertRaises(ValueError):
            desktop.checked_name(link, set())

    def test_unchanged_payload_required_in_msix(self):
        self.write()
        files = self.unpack()
        candidate = self.root / 'test.msix'
        for changed in (False, True):
            with zipfile.ZipFile(candidate, 'w') as bundle:
                for name, data in self.body.items():
                    bundle.writestr(name, b'different' if changed and name == 'data/app.so' else data)
                bundle.writestr('AppxManifest.xml',
                                package.manifest(self.product, '1.1.18.0', desktop=True))
                for name in ('AppxBlockMap.xml', '[Content_Types].xml'):
                    bundle.writestr(name, b'metadata')
            if changed:
                with self.assertRaisesRegex(ValueError, 'alterado'):
                    desktop.compare(files, self.product, '1.1.18.0', candidate)
            else:
                report = desktop.compare(files, self.product, '1.1.18.0', candidate)
                self.assertEqual(set(report), set(self.body) | {'AppxManifest.xml'})

    def test_wrong_or_unverified_run_cannot_download(self):
        run = dict(head_branch='main', head_sha='a' * 40, conclusion='success',
                   event='push', path='.github/workflows/' + desktop.WORKFLOW)
        for override in [dict(head_sha='b' * 40), dict(head_branch='other'),
                         dict(conclusion='failure'), dict(event='pull_request'),
                         dict(path='legacy.yml')]:
            with self.subTest(override=override), patch.object(
                    desktop, 'api', side_effect=[{'commit': {'sha': 'a' * 40}}, run | override]), \
                    patch('subprocess.run') as download:
                with self.assertRaises(ValueError):
                    desktop.fetch(1234, self.root)
                download.assert_not_called()
