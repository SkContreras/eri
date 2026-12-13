"""Publish the tested Linux and Windows builds without exposing a partial release."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile
import zipfile

VERSION_PATTERN = re.compile(r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:\+(0|[1-9]\d*))?$")
COMMIT_PATTERN = re.compile(r"^[0-9a-f]{40}$")


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def read_version(text):
    versions = re.findall(r"^version:[ \t]*(\S+)[ \t]*$", text, re.M)
    require(len(versions) == 1, "Expected exactly one pubspec version")
    match = VERSION_PATTERN.fullmatch(versions[0])
    require(match is not None and match.group(4) is not None,
            "A stable X.Y.Z+BUILD version is required")
    return versions[0], tuple(map(int, match.groups()))


def stable_tag(tag):
    match = VERSION_PATTERN.fullmatch(tag[1:]) if tag.startswith("v") else None
    return tuple(map(int, match.groups()[:3])) if match and match.group(4) is None else None


def version_advanced(previous, current):
    _, old = read_version(previous)
    _, new = read_version(current)
    require(new[:3] >= old[:3], "Version cannot decrease")
    if new[:3] == old[:3]:
        return False
    require(new[3] > old[3], "Increase the build number when increasing the release version")
    return True


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def api(repo, path, *args):
    return json.loads(run("gh", "api", *args, "repos/" + repo + "/" + path))


def releases(repo):
    pages = api(repo, "releases?per_page=100", "--paginate", "--slurp")
    return [release for page in pages for release in page]


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def check_manifest(path):
    checksum = Path(str(path) + ".sha256")
    require(path.is_file() and path.stat().st_size > 0, f"Missing package: {path}")
    require(checksum.is_file() and checksum.stat().st_size <= 1024, f"Missing/invalid checksum: {checksum}")
    match = re.fullmatch(r"([0-9a-fA-F]{64})\s+\*?(\S+)", checksum.read_text().strip())
    require(match is not None and match.group(2) == path.name, f"Checksum names wrong package: {checksum}")
    require(digest(path) == match.group(1).lower(), f"Checksum mismatch: {path}")
    return checksum


def expected_packages(root, version):
    return [
        root / "linux/sameeri-linux-x86_64.tar.gz",
        root / "linux/sameeri-linux-update-kit.tar.gz",
        root / "windows/sameeri-windows-x86_64.zip",
        root / f"windows/sameeri-{version}-windows-x64-autosetup.exe",
    ]


def verify_build_info(raw, sha, version, platform):
    info = json.loads(raw.decode("utf-8-sig"))
    expected = {
        "application": "Sameeri", "source_commit": sha, "source_branch": "main",
        "version": version, "platform": platform,
    }
    require(all(info.get(k) == v for k, v in expected.items()),
            f"Unexpected build provenance for {platform}: {info}")


def local_assets(root, sha, full_version):
    packages = expected_packages(root, full_version.split("+")[0])
    assets = {}
    for package in packages:
        checksum = check_manifest(package)
        for path in (package, checksum):
            assets[path.name] = path
    linux_info = (root / "linux/bundle/build-info.json").read_bytes()
    windows_info = (root / "windows/x64/runner/Release/build-info.json").read_bytes()
    verify_build_info(linux_info, sha, full_version, "linux-x64")
    verify_build_info(windows_info, sha, full_version, "windows-x64")
    for path, member in ((packages[0], "bundle/build-info.json"),
                         (packages[1], "sameeri-update/bundle/build-info.json")):
        with tarfile.open(path, "r:gz") as archive:
            with archive.extractfile(member) as stream:
                require(stream.read() == linux_info, f"Wrong embedded build info: {path}")
    with zipfile.ZipFile(packages[2]) as archive:
        require(archive.read("build-info.json") == windows_info, "Wrong Windows ZIP build info")
    return assets


def check_tag(repo, tag, sha, required=False):
    refs = api(repo, "git/matching-refs/tags/" + tag)
    matches = [ref for ref in refs if ref["ref"] == "refs/tags/" + tag]
    require(len(matches) <= 1, "Ambiguous tag")
    if not matches:
        require(not required, f"Missing tag {tag}")
        return
    obj = matches[0]["object"]
    while obj["type"] == "tag":
        obj = api(repo, "git/tags/" + obj["sha"])["object"]
    require(obj["type"] == "commit" and obj["sha"] == sha,
            f"{tag} already points to a different commit; do not move published tags")


def validate_asset_list(remote, assets):
    require(len(remote) == len(assets) and {a["name"] for a in remote} == set(assets),
            "The release must contain exactly the eight expected files")
    for asset in remote:
        path = assets[asset["name"]]
        require(asset["state"] == "uploaded" and asset["size"] == path.stat().st_size,
                f"Invalid upload: {path.name}")
        remote_digest = asset.get("digest")
        if remote_digest:
            require(remote_digest == "sha256:" + digest(path), f"Remote digest mismatch: {path.name}")


def verify_remote(repo, release_id, assets):
    remote = api(repo, f"releases/{release_id}/assets?per_page=100")
    validate_asset_list(remote, assets)
    with tempfile.TemporaryDirectory() as tmp:
        for asset in remote:
            local = assets[asset["name"]]
            downloaded = Path(tmp) / local.name
            with downloaded.open("wb") as stream:
                subprocess.run(["gh", "api", "-H", "Accept: application/octet-stream",
                                f"repos/{repo}/releases/assets/{asset['id']}"],
                               stdout=stream, check=True)
            require(digest(downloaded) == digest(local), f"Download verification failed: {local.name}")
            downloaded.unlink()
    return remote


def ensure_not_superseded(all_releases, tag):
    current = stable_tag(tag)
    for release in all_releases:
        if release["draft"] or release["prerelease"]:
            continue
        remote = stable_tag(release["tag_name"])
        require(remote is None or remote <= current,
                f"Refusing to publish {tag} after {release['tag_name']}")


def publish():
    repo, sha = os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_SHA"]
    require(os.environ["GITHUB_REF"] == "refs/heads/main", "Publication is restricted to main")
    require(COMMIT_PATTERN.fullmatch(sha) is not None and run("git", "rev-parse", "HEAD") == sha,
            "Checkout does not match the build commit")
    full_version, _ = read_version(Path("pubspec.yaml").read_text())
    version = full_version.split("+")[0]
    tag = "v" + version
    assets = local_assets(Path("."), sha, full_version)
    check_tag(repo, tag, sha)
    all_releases = releases(repo)
    ensure_not_superseded(all_releases, tag)
    matching = [r for r in all_releases if r["tag_name"] == tag]
    require(len(matching) <= 1, "Ambiguous release")
    if matching:
        draft = matching[0]
        require(draft["draft"] and not draft["prerelease"] and draft["target_commitish"] == sha,
                "Existing release is not a draft for this exact commit; refusing to overwrite")
        require({a["name"] for a in draft["assets"]} <= set(assets),
                "Draft contains unexpected assets; refusing to overwrite")
    else:
        subprocess.run(["gh", "release", "create", tag, "--repo", repo, "--draft",
                        "--target", sha, "--title", f"Sameeri {version}", "--generate-notes",
                        "--notes", "Paquetes verificados para Linux x86-64 y Windows x64. "
                        "La actualización desde la aplicación conserva el perfil. "
                        "Cada descarga incluye su SHA-256."], check=True)
        matching = [r for r in releases(repo) if r["tag_name"] == tag]
        require(len(matching) == 1, "Expected one draft after creation")
        draft = matching[0]
    require(draft["draft"] and draft["target_commitish"] == sha, "Draft provenance changed")
    release_id = draft["id"]
    # A failed attempt stays a draft. Retry only this same commit, never overwrite a public release.
    subprocess.run(["gh", "release", "upload", tag, "--repo", repo, "--clobber",
                    *[str(path) for path in assets.values()]], check=True)
    verified = verify_remote(repo, release_id, assets)
    fresh = api(repo, f"releases/{release_id}")
    require(fresh["draft"] and not fresh["prerelease"] and fresh["tag_name"] == tag
            and fresh["target_commitish"] == sha, "Draft changed during upload")
    validate_asset_list(fresh["assets"], assets)
    require({a["id"] for a in fresh["assets"]} == {a["id"] for a in verified},
            "Assets changed after verification")
    ensure_not_superseded(releases(repo), tag)
    check_tag(repo, tag, sha)
    final = api(repo, f"releases/{release_id}", "-X", "PATCH", "-F", "draft=false",
                "-f", "make_latest=true")
    require(not final["draft"] and not final["prerelease"] and final["tag_name"] == tag,
            "Release did not become public")
    validate_asset_list(final["assets"], assets)
    check_tag(repo, tag, sha, required=True)
    latest = api(repo, "releases/latest")
    require(latest["id"] == release_id, "Published release is not latest")
    print(f"Published {final['html_url']}: {full_version}, {sha}, {len(assets)} verified files")


def plan():
    current = Path("pubspec.yaml").read_text()
    read_version(current)
    if os.environ["GITHUB_EVENT_NAME"] == "workflow_dispatch":
        enabled = True  # workflow gates manual runs on the explicit publish_release input
    else:
        before = os.environ.get("PREVIOUS_COMMIT", "")
        require(COMMIT_PATTERN.fullmatch(before) is not None and before != "0" * 40,
                "Cannot determine previous commit; use explicit manual publication")
        previous = run("git", "show", before + ":pubspec.yaml")
        enabled = version_advanced(previous, current)
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        output.write("publish=" + str(enabled).lower() + "\n")
    print("Release requested" if enabled else "No stable version increment; build only")


if __name__ == "__main__":
    require(len(sys.argv) == 2 and sys.argv[1] in {"plan", "publish"}, "Use plan or publish")
    {"plan": plan, "publish": publish}[sys.argv[1]]()
