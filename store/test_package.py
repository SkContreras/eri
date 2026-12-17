"""Run with python -m unittest discover -s store."""

import hashlib
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from xml.etree import ElementTree as ET
import zipfile

import legacy_library_msix as local_msix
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
        self.assertIn('version: ' + prepare.build_version().removesuffix('.0') + '+0', spec)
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

    def test_partner_identity_is_never_guessed(self):
        product = package.Identity('Microsoft.Windows.Photos',
                                   'CN=Microsoft Corporation, O=Microsoft Corporation, '
                                   'L=Redmond, S=Washington, C=US', 'Microsoft', 'Photos')
        self.assertEqual(product.family, 'Microsoft.Windows.Photos_8wekyb3d8bbwe')
        for settings in [{}, {'DisplayName': 'App'}, None]:
            with self.assertRaises(ValueError):
                package.identity(settings)
        for name in [package.OLD_PREVIEW[0], package.VALIDATION_ONLY.name]:
            with self.assertRaisesRegex(ValueError, 'de prueba'):
                package.identity({'Name': name, 'Publisher': 'CN=Test',
                                  'DisplayName': 'Test', 'PublisherDisplayName': 'Test',
                                  'PackageFamilyName': 'any'})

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
        values = ['Demo.App', 'CN=One & Two', 'Test Publisher', 'Demo & <Test>']
        env = dict(zip(package.IDENTITY_FIELDS, values))
        env['PackageFamilyName'] = package.Identity(*values).family
        product = package.identity(env)
        doc = ET.fromstring(package.manifest(product, prepare.msix_version(6)))
        self.assertEqual(doc.find('{*}Identity').get('Publisher'), values[1])
        self.assertEqual(doc.find('{*}Identity').get('Version'), '1.0.6.0')
        self.assertEqual(doc.find('{*}Properties/{*}DisplayName').text, values[-1])
        self.assertEqual(doc.find('{*}Properties/{*}PublisherDisplayName').text, values[-2])
        self.assertEqual([cap.get('Name') for cap in doc.find('{*}Capabilities')], ['runFullTrust'])
        apps = doc.findall('{*}Applications/{*}Application')
        self.assertEqual(len(apps), 1)
        self.assertEqual(apps[0].get('Executable'), 'eri_store.exe')
        for key, value in [('Name', 'bad id'), ('Publisher', 'Test'), ('Publisher', 'CN=Other'),
                           ('DisplayName', ''), ('Name', 'Demo.Other'), ('PublisherDisplayName', ' A')]:
            with self.assertRaises(ValueError):
                package.identity({**env, key: value})

    def test_preview_cannot_be_submitted_even_if_only_publisher_name_is_fixed(self):
        preview = package.Identity(*package.OLD_PREVIEW)
        expected = package.Identity('Demo.App', 'CN=Test', 'Test Publisher', 'Demo')
        data = package.manifest(preview, '1.0.8.0')
        with self.assertRaisesRegex(ValueError, 'PublisherDisplayName'):
            package.verify_manifest(data, expected)
        updated = data.replace(b'>Sameeri Preview</PublisherDisplayName>',
                               b'>Test Publisher</PublisherDisplayName>')
        with self.assertRaisesRegex(ValueError, 'Name, Publisher, DisplayName'):
            package.verify_manifest(updated, expected)

    def test_exact_identity_in_the_archive(self):
        product = package.Identity('Test.Reservation', 'CN=Test', 'testPublisher', 'Test App')
        data = package.manifest(product, '1.0.9.0')
        self.assertEqual(package.verify_manifest(data, product), '1.0.9.0')
        for old, new in [(b'Test.Reservation', b'Test.Other'), (b'CN=Test', b'CN=Other'),
                         (b'testPublisher', b'TestPublisher'), (b'Test App', b'Other App'),
                         (b'Windows.Desktop', b'Windows.Xbox'), (b'x64', b'x86'),
                         (b'1.0.9.0', b'1.0.9.1'), (b'runFullTrust', b'unknown')]:
            with self.subTest(field=old):
                path = self.folder / 'eri-partner-center-test-x64.msix'
                with zipfile.ZipFile(path, 'w') as bundle:
                    bundle.writestr('AppxManifest.xml', data.replace(old, new))
                with self.assertRaises(ValueError):
                    package.inspect_msix(path, product)

    def test_ci_never_exports_a_manifest_or_msix(self):
        def pack(args, check):
            self.assertTrue(check)
            layout = Path(args[args.index('/d') + 1])
            with zipfile.ZipFile(args[args.index('/p') + 1], 'w') as bundle:
                for path in layout.rglob('*'):
                    if path.is_file():
                        bundle.write(path, path.relative_to(layout))
                bundle.writestr('AppxBlockMap.xml', 'test')
                bundle.writestr('[Content_Types].xml', 'test')

        project = self.folder
        logos = project / 'logos'
        logos.mkdir()
        for logo in package.LOGOS:
            (logos / logo).write_bytes(b'logo')
        exe = project / package.EXE
        exe.write_bytes(b'ok')
        output = project / 'artifacts'
        env = {'STORE_IDENTITY_NAME': 'Private.App', 'STORE_PUBLISHER': 'CN=Private',
               'STORE_DISPLAY_NAME': 'Private App', 'STORE_PUBLISHER_DISPLAY_NAME': 'Private'}
        with patch.dict(os.environ, env), patch('builtins.print'), \
                patch.multiple(package, PROJECT=project, OUTPUT=output), \
                patch.object(package, 'makeappx', return_value='MakeAppx'), \
                patch.object(package, 'release_files', return_value={package.EXE: exe}), \
                patch.object(package, 'verify_player'), patch.object(package.subprocess, 'run', pack):
            package.build()
        record = (output / 'audit.json').read_text(encoding='utf8')
        self.assertNotIn('Private', record)
        self.assertNotIn('AppxManifest', record)
        self.assertEqual({p.relative_to(output).as_posix() for p in output.rglob('*') if p.is_file()},
                         {package.PORTABLE, package.PORTABLE + '.sha256', 'audit.json',
                          *('Assets/' + logo for logo in package.LOGOS)})
        with zipfile.ZipFile(output / package.PORTABLE) as bundle:
            self.assertEqual(bundle.namelist(), [package.EXE])

    def test_local_candidate_and_idempotent_rebuild(self):
        def pack(args, check):
            self.assertTrue(check)
            layout = Path(args[args.index('-d') + 1])
            with zipfile.ZipFile(args[args.index('-p') + 1], 'w') as bundle:
                for path in layout.rglob('*'):
                    if path.is_file():
                        bundle.write(path, path.relative_to(layout))
                bundle.writestr('AppxBlockMap.xml', 'test')
                bundle.writestr('[Content_Types].xml', 'test')

        kit = self.folder / 'kit'
        output = self.folder / 'output'
        (kit / 'Assets').mkdir(parents=True)
        for logo in local_msix.LOGOS:
            (kit / logo).write_bytes(b'ok')
        portable = kit / package.PORTABLE
        with zipfile.ZipFile(portable, 'w') as bundle:
            for path in package.REQUIRED:
                bundle.writestr(path, b'ok')
        report = {
            'msix_version': '1.0.9.0', 'commit': None,
            'archives_sha256': {package.PORTABLE: package.digest(portable)},
            'files_sha256': {p: hashlib.sha256(b'ok').hexdigest()
                             for p in package.REQUIRED | local_msix.LOGOS},
        }
        (kit / 'audit.json').write_text(json.dumps(report), encoding='utf8')
        product = package.Identity('Demo.App', 'CN=Test', 'Test Publisher', 'Demo')
        with patch.object(package, 'verify_player'), patch.object(package.subprocess, 'run', pack):
            path = local_msix.create(kit, product, output, 'makemsix')
            self.assertEqual(local_msix.check(path, product), '1.0.9.0')
            with patch.object(package, 'write_msix', side_effect=AssertionError):
                self.assertEqual(local_msix.create(kit, product, output, 'makemsix'), path)
            wrong_case = package.Identity('Demo.App', 'CN=Test', 'Test publisher', 'Demo')
            with self.assertRaisesRegex(ValueError, 'PublisherDisplayName'):
                local_msix.check(path, wrong_case)
            (kit / 'Assets/StoreLogo.png').write_bytes(b'changed')
            with self.assertRaisesRegex(ValueError, 'ha cambiado'):
                local_msix.create(kit, product, output, 'makemsix')
            with zipfile.ZipFile(path, 'a') as bundle:
                bundle.writestr('extra.js', 'test')
            with self.assertRaisesRegex(ValueError, 'registro'):
                local_msix.check(path, product)

    def test_local_zip_rejects_unexpected_names_before_writing(self):
        for path in ['../bad', '/bad', 'C:\\bad', 'data/../bad', 'extra.js']:
            archive = self.folder / 'test.zip'
            with zipfile.ZipFile(archive, 'w') as bundle:
                bundle.writestr(path, b'test')
            with self.assertRaises(ValueError):
                local_msix.unpack(archive, self.folder / 'release', local_msix.RELEASE)
        self.assertFalse((self.folder / 'release').exists())
        self.assertFalse((self.folder / 'bad').exists())

    def test_local_fetch_never_falls_back_to_an_old_success(self):
        responses = [b'{"commit":{"sha":"new"}}', json.dumps({'workflow_runs': [{
            'path': '.github/workflows/microsoft-store.yml', 'head_branch': 'main',
            'head_sha': 'old', 'event': 'push', 'conclusion': 'success',
        }]}).encode()]
        with patch.object(local_msix, 'api', side_effect=responses), self.assertRaises(ValueError):
            local_msix.fetch_kit('main', self.folder)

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
        self.assertEqual(prepare.msix_version(65535), '1.0.65535.0')
        self.assertEqual(prepare.msix_version(65536), '1.1.0.0')
        for invalid in (-1, 0, 2**32):
            with self.assertRaises(ValueError):
                prepare.msix_version(invalid)

    def test_native_and_asset_boundary(self):
        with self.assertRaises(ValueError):
            package.release_files(self.folder)
        for name in package.REQUIRED:
            file = self.folder / name
            file.parent.mkdir(exist_ok=True, parents=True)
            file.write_bytes(b'ok')
        (self.folder / 'eri_store.pdb').write_bytes(b'symbols')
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
