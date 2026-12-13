"""Run with python -m unittest discover -s store."""

import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from xml.etree import ElementTree as ET
import zipfile

import package
import prepare


class PackageTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name).resolve()

    def test_only_curated_sources(self):
        prepare.source_files(self.folder)
        paths = {f.relative_to(self.folder).as_posix()
                 for f in self.folder.rglob('*') if f.is_file()}
        self.assertFalse(any(path.lower().endswith(('.js', '.html', '.so', '.dll'))
                             or 'extensions/' in path for path in paths))
        self.assertIn('assets/sample.mp4', paths)
        self.assertNotIn('assets/icon/sameeri.png', paths)
        self.assertNotIn('windows/runner/resources/app_icon.ico', paths)
        self.assertIn('assets/privacy.es.txt', paths)
        self.assertIn('assets/privacy.en.txt', paths)
        self.assertIn('assets/GPL-3.0.txt', paths)
        self.assertIn('assets/LGPL-2.1.txt', paths)
        self.assertIn('assets/LGPL-3.0.txt', paths)
        self.assertIn('assets/SOURCES.txt', paths)
        self.assertNotIn('lib/utils/url_source.dart', paths)
        self.assertNotIn('assets/web', (self.folder / 'third_party/media_kit/pubspec.yaml')
                         .read_text(encoding='utf8'))
        spec = (self.folder / 'pubspec.yaml').read_text(encoding='utf8')
        self.assertIn('version: ' + prepare.app_version(), spec)
        self.assertNotIn('quickjs', spec)
        self.assertNotIn('webview', spec)

    def test_source_reference_matches_build(self):
        with patch.dict('os.environ', GITHUB_SHA='f' * 40):
            prepare.source_files(self.folder)
        sources = (self.folder / 'assets/SOURCES.txt').read_text(encoding='utf8')
        self.assertIn('github.com/SkContreras/eri/tree/' + 'f' * 40, sources)
        self.assertNotIn('@COMMIT@', sources)
        with patch.dict('os.environ', GITHUB_SHA='untrusted/ref'), self.assertRaises(ValueError):
            prepare.source_files(self.folder)

    def test_no_credentials_needed_for_preview(self):
        product = package.identity({})
        self.assertTrue(product.preview)
        self.assertEqual(product.name, 'Sameeri.Preview')
        with self.assertRaises(ValueError):
            package.identity({'STORE_DISPLAY_NAME': 'Sameeri'})

    def test_web_only_asset_omitted_without_changing_pub_cache(self):
        stage = self.folder / 'stage'
        prepare.source_files(stage)
        cache = self.folder / 'Pub Cache'
        (cache / 'lib').mkdir(parents=True)
        (cache / 'LICENSE').write_text('license')
        (cache / 'lib/wakelock_plus.dart').write_text('// dart')
        spec = 'name: wakelock_plus\nflutter:\n  assets:\n    - assets/no_sleep.js\n'
        (cache / 'pubspec.yaml').write_text(spec)
        (stage / '.dart_tool').mkdir()
        (stage / '.dart_tool/package_config.json').write_text(json.dumps({
            'packages': [{'name': 'wakelock_plus', 'rootUri': cache.as_uri()}]
        }))
        prepare.windows_assets(stage)
        local = stage / 'third_party/wakelock_plus'
        self.assertTrue((local / 'lib/wakelock_plus.dart').is_file())
        self.assertEqual((local / 'LICENSE').read_text(), 'license')
        self.assertNotIn('no_sleep.js', (local / 'pubspec.yaml').read_text())
        self.assertEqual((cache / 'pubspec.yaml').read_text(), spec)
        self.assertIn('third_party/wakelock_plus', (stage / 'pubspec.lock').read_text())

    def test_identity_validation_and_escaping(self):
        values = ['Demo.Sameeri', 'CN=Test', 'One & Two', 'Sameeri & <Test>']
        env = dict(zip(package.IDENTITY_FIELDS, values))
        product = package.identity(env)
        self.assertFalse(product.preview)
        doc = ET.fromstring(package.manifest(product, package.version(6)))
        self.assertEqual(doc.find('{*}Identity').get('Publisher'), 'CN=Test')
        self.assertEqual(doc.find('{*}Identity').get('Version'), '1.0.6.0')
        self.assertEqual(doc.find('{*}Properties/{*}DisplayName').text, values[-1])
        self.assertEqual(doc.find('{*}Properties/{*}PublisherDisplayName').text, values[-2])
        self.assertEqual([cap.get('Name') for cap in doc.find('{*}Capabilities')], ['runFullTrust'])
        apps = doc.findall('{*}Applications/{*}Application')
        self.assertEqual(len(apps), 1)
        self.assertEqual(apps[0].get('Executable'), 'sameeri_store.exe')
        for key, value in [('STORE_IDENTITY_NAME', 'bad id'), ('STORE_PUBLISHER', 'Test')]:
            with self.assertRaises(ValueError):
                package.identity({**env, key: value})

    def test_modified_native_player_is_rejected(self):
        player = self.folder / 'libmpv-2.dll'
        data = b'-Djavascript=disabled -Dlua=disabled -Dgpl=false'
        player.write_bytes(data)
        with self.assertRaises(ValueError):
            package.verify_player(player)
        with patch.object(package, 'PLAYER_SHA256', hashlib.sha256(data).hexdigest()):
            package.verify_player(player)
        data = data.replace(b'javascript=disabled', b'javascript=enabled')
        player.write_bytes(data)
        with patch.object(package, 'PLAYER_SHA256', hashlib.sha256(data).hexdigest()):
            with self.assertRaises(ValueError):
                package.verify_player(player)

    def test_ascending_version_and_reserved_digit(self):
        self.assertEqual(package.version(65535), '1.0.65535.0')
        self.assertEqual(package.version(65536), '1.1.0.0')
        for invalid in (-1, 0, 2**32):
            with self.assertRaises(ValueError):
                package.version(invalid)

    def test_native_and_asset_boundary(self):
        with self.assertRaises(ValueError):
            package.release_files(self.folder)
        for name in package.REQUIRED:
            file = self.folder / name
            file.parent.mkdir(exist_ok=True, parents=True)
            file.write_bytes(b'ok')
        (self.folder / 'sameeri_store.pdb').write_bytes(b'symbols')
        self.assertEqual(set(package.release_files(self.folder)), package.REQUIRED)
        for forbidden in ['quickjs_c_bridge_plugin.dll', 'data/flutter_assets/bundle.js',
                          'data/flutter_assets/index.json', 'updater.exe', 'fake.dll']:
            file = self.folder / forbidden
            file.write_bytes(b'x')
            with self.assertRaises(ValueError):
                package.release_files(self.folder)
            file.unlink()
        for encoding in ('utf8', 'utf-16-le'):
            (self.folder / 'data/app.so').write_bytes('tIoAnImE.com'.encode(encoding))
            with self.assertRaises(ValueError):
                package.release_files(self.folder)

    def test_detect_changes_after_packaging(self):
        archive = self.folder / 'sample.msix'
        with zipfile.ZipFile(archive, 'w') as bundle:
            bundle.writestr('AppxBlockMap.xml', b'blocks')
            bundle.writestr('[Content_Types].xml', b'types')
            bundle.writestr('data/app.so', b'app')
        expected = {'data/app.so': hashlib.sha256(b'app').hexdigest()}
        package.verify_zip(archive, expected, msix=True)
        with self.assertRaises(ValueError):
            package.verify_zip(archive, {'data/app.so': 'different'}, msix=True)
        with zipfile.ZipFile(archive, 'a') as bundle:
            bundle.writestr('extra.js', b'extra')
        with self.assertRaises(ValueError):
            package.verify_zip(archive, expected, msix=True)


if __name__ == '__main__':
    unittest.main()
