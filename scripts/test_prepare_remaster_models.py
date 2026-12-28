"""The offline model installer must fail without touching existing files."""
import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

if __package__:
    from . import prepare_remaster_models as installer
else:
    import prepare_remaster_models as installer


class ModelPreparation(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)
        self.archive = self.folder / 'pesos de prueba.7z'
        self.archive.write_bytes(b'test fixture')
        self.output = self.folder / 'models'

    def test_wrong_digest_never_launches_the_archiver(self):
        with patch.object(installer.subprocess, 'run') as run:
            with self.assertRaisesRegex(ValueError, 'SHA-256'):
                installer.prepare(self.archive, self.output)
            run.assert_not_called()
        self.assertFalse(self.output.exists())

    def test_existing_user_directory_is_untouched(self):
        self.output.mkdir()
        saved = self.output / 'mine.onnx'
        saved.write_bytes(b'existing')
        with self.assertRaisesRegex(ValueError, 'ya existe'):
            installer.prepare(self.archive, self.output)
        self.assertEqual(saved.read_bytes(), b'existing')

    def test_incomplete_extraction_is_not_published(self):
        def partial(args, *, cwd, **kwargs):
            self.assertIn(str(self.archive.resolve()), args)
            (cwd / next(iter(installer.MODELS))).write_bytes(b'partial')

        digest = hashlib.sha256(self.archive.read_bytes()).hexdigest()
        with (patch.object(installer, 'SHA256', digest),
              patch.object(installer.shutil, 'which', return_value='7z'),
              patch.object(installer.subprocess, 'run', side_effect=partial)):
            with self.assertRaisesRegex(ValueError, 'Falta'):
                installer.prepare(self.archive, self.output)
        self.assertEqual(list(self.folder.iterdir()), [self.archive])


if __name__ == '__main__':
    unittest.main()
