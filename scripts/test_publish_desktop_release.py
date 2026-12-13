import hashlib
import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("release", Path(__file__).with_name("publish-desktop-release.py"))
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)


class ReleaseTests(unittest.TestCase):
    def test_version_rules(self):
        self.assertTrue(release.version_advanced("version: 0.1.10+9", "version: 0.1.12+10"))
        self.assertFalse(release.version_advanced("version: 0.1.12+10", "version: 0.1.12+11"))
        for invalid in ("0.1.11+11", "0.1.13+10", "0.1.13-beta", "0.1.13"):
            with self.subTest(invalid=invalid), self.assertRaises(RuntimeError):
                release.version_advanced("version: 0.1.12+10", f"version: {invalid}")

    def test_checksum_verifies_name_and_bytes(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "test.tar.gz"
            path.write_bytes(b"release")
            checksum = Path(str(path) + ".sha256")
            digest = hashlib.sha256(b"release").hexdigest()
            checksum.write_text(f"{digest}  {path.name}\n")
            self.assertEqual(release.check_manifest(path), checksum)
            checksum.write_text(f"{digest}  wrong.tar.gz\n")
            with self.assertRaises(RuntimeError):
                release.check_manifest(path)
            checksum.write_text(f"{digest}  {path.name}\n")
            path.write_bytes(b"damaged")
            with self.assertRaises(RuntimeError):
                release.check_manifest(path)

    def test_incomplete_or_unexpected_release_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "asset"
            path.write_bytes(b"abc")
            assets = {"asset": path}
            valid = {"name": "asset", "state": "uploaded", "size": 3,
                     "digest": "sha256:" + hashlib.sha256(b"abc").hexdigest()}
            release.validate_asset_list([valid], assets)
            for remote in ([], [valid, valid], [dict(valid, size=0)], [dict(valid, digest="bad")]):
                with self.subTest(remote=remote), self.assertRaises(RuntimeError):
                    release.validate_asset_list(remote, assets)

    def test_older_release_cannot_become_latest(self):
        stable = {"tag_name": "v0.1.12", "draft": False, "prerelease": False}
        release.ensure_not_superseded([stable], "v0.1.13")
        with self.assertRaises(RuntimeError):
            release.ensure_not_superseded([stable], "v0.1.11")

    def test_build_provenance_matches_version_and_commit(self):
        import json
        info = {"application": "Sameeri", "source_commit": "a" * 40, "source_branch": "main",
                "version": "0.1.12+10", "platform": "linux-x64"}
        raw = json.dumps(info).encode()
        release.verify_build_info(raw, "a" * 40, "0.1.12+10", "linux-x64")
        with self.assertRaises(RuntimeError):
            release.verify_build_info(raw, "a" * 40, "0.1.11+9", "linux-x64")
        with self.assertRaises(RuntimeError):
            release.verify_build_info(raw, "b" * 40, "0.1.12+10", "linux-x64")


if __name__ == "__main__":
    unittest.main()
