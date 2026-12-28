import hashlib
import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("release", Path(__file__).with_name("publish-desktop-release.py"))
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)


class ReleaseTests(unittest.TestCase):
    def test_changed_patch_head_stops_publication(self):
        from unittest.mock import patch
        with patch.object(release, "api", return_value={"object": {"sha": "b"*40}}):
            with self.assertRaisesRegex(RuntimeError, "advanced"):
                release.check_patch_head("owner/repo", release.PATCH_BRANCH, "a"*40)

    def test_only_the_exact_patch_push_can_publish_outside_main(self):
        ref = "refs/heads/release/0.1.28"
        branch = release.release_branch(ref, "push", "0.1.28+28", None)
        self.assertEqual(branch, "release/0.1.28")
        for rejected in ((ref, "workflow_dispatch", "0.1.28+28", None),
                         (ref, "push", "0.1.28+29", None),
                         (ref, "push", "0.1.28+28", "55"),
                         ("refs/heads/test", "push", "0.1.28+28", None)):
            with self.assertRaises(RuntimeError):
                release.release_branch(*rejected)
        import json
        raw = json.dumps(dict(application="Sameeri", source_branch=branch, source_commit="a"*40,
                              version="0.1.28+28", platform="windows-x64")).encode()
        release.verify_build_info(raw, "a"*40, "0.1.28+28", "windows-x64", branch)
        with self.assertRaises(RuntimeError):
            release.verify_build_info(raw, "a"*40, "0.1.28+28", "windows-x64")

    def test_windows_review_holds_all_builds_of_the_candidate(self):
        for build in ("16", "17", "99"):
            self.assertFalse(release.automatic_release("version: 0.1.18+" + build))
        self.assertTrue(release.automatic_release("version: 0.1.19+17"))
        with self.assertRaises(RuntimeError):
            release.automatic_release("version: invalid")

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


    def test_create_draft_uses_response_id_not_list(self):
        from unittest.mock import patch
        response = {"id": 123, "draft": True}
        with patch.object(release, "api", return_value=response) as api:
            self.assertEqual(release.create_draft("owner/repo", "v0.1.12", "a" * 40, "0.1.12"), response)
            api.assert_called_once()
            self.assertIn("draft=true", api.call_args.args)

    def test_notes_only_appear_in_matching_draft(self):
        from unittest.mock import patch
        with patch.object(release, "api") as api:
            for version in ("0.1.27", "0.1.26"):
                release.create_draft("owner/repo", "v" + version, "a" * 40, version)
                body, = (arg for arg in api.call_args.args if arg.startswith("body="))
                self.assertIn("SHA-256", body)
                self.assertEqual("Riot Vanguard" in body, version == "0.1.27")
                self.assertIn("generate_release_notes=true", api.call_args.args)

    def test_draft_identity_and_commit_are_required(self):
        draft = {"id": 123, "draft": True, "prerelease": False,
                 "tag_name": "v0.1.12", "target_commitish": "a" * 40, "assets": []}
        self.assertEqual(release.validate_draft(draft, "v0.1.12", "a" * 40, {}), draft)
        for changed in (dict(draft, draft=False), dict(draft, tag_name="v0.1.11"),
                        dict(draft, target_commitish="b" * 40), dict(draft, assets=[{"name": "unexpected"}])):
            with self.assertRaises(RuntimeError):
                release.validate_draft(changed, "v0.1.12", "a" * 40, {})

    def test_upload_targets_draft_id_and_resumes_without_overwrite(self):
        from unittest.mock import patch
        import json
        import os
        import subprocess
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "asset"
            path.write_bytes(b"abc")
            assets = {"asset": path}
            remote = {"name": "asset", "state": "uploaded", "size": 3,
                      "digest": "sha256:" + hashlib.sha256(b"abc").hexdigest()}
            draft = {"id": 123, "upload_url": "https://uploads.github.com/repos/owner/repo/releases/123/assets{?name,label}"}
            with patch.dict(os.environ, {"GH_TOKEN": "test-token"}):
                with patch.object(release, "api", return_value=[]), \
                     patch.object(release.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, json.dumps(remote), "")) as command:
                    release.upload_assets("owner/repo", draft, assets)
                    self.assertIn("https://uploads.github.com/repos/owner/repo/releases/123/assets?name=asset", command.call_args.args[0])
                with patch.object(release, "api", return_value=[remote]), \
                     patch.object(release.subprocess, "run") as command:
                    release.upload_assets("owner/repo", draft, assets)
                    command.assert_not_called()


if __name__ == "__main__":
    unittest.main()
