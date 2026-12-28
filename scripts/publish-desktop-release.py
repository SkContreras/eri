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
from urllib.parse import quote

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


# Desktop candidates awaiting an explicit workflow_dispatch after review.
# Match the public version regardless of the internal build number.
MANUAL_ONLY = {"0.1.18"}

# This desktop release is built off the integration line. Continue rejecting
# all other non-main publications, including recovery and manual replays.
PATCH_BRANCH = "release/0.1.28"
PATCH_VERSION = "0.1.28+28"


def release_branch(ref, event, version, recovery):
    if ref == "refs/heads/main":
        return "main"
    require(ref == "refs/heads/" + PATCH_BRANCH and event == "push" and
            version == PATCH_VERSION and not recovery, "Unexpected release source")
    return PATCH_BRANCH


def check_patch_head(repo, branch, sha):
    if branch == PATCH_BRANCH:
        require(api(repo, "git/ref/heads/" + branch)["object"]["sha"] == sha,
                "Release branch advanced during verification")


def automatic_release(text):
    version, _ = read_version(text)
    return version.split("+")[0] not in MANUAL_ONLY


def policy():
    enabled = automatic_release(Path("pubspec.yaml").read_text())
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        output.write("automatic=" + str(enabled).lower() + "\n")
    if not enabled:
        print("Manual review required. Only test artifacts will be created on push.")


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


def verify_build_info(raw, sha, version, platform, branch="main"):
    info = json.loads(raw.decode("utf-8-sig"))
    expected = {
        "application": "Sameeri", "source_commit": sha, "source_branch": branch,
        "version": version, "platform": platform,
    }
    require(all(info.get(k) == v for k, v in expected.items()),
            f"Unexpected build provenance for {platform}: {info}")


def local_assets(root, sha, full_version, branch="main"):
    packages = expected_packages(root, full_version.split("+")[0])
    assets = {}
    for package in packages:
        checksum = check_manifest(package)
        for path in (package, checksum):
            assets[path.name] = path
    linux_info = (root / "linux/bundle/build-info.json").read_bytes()
    windows_info = (root / "windows/x64/runner/Release/build-info.json").read_bytes()
    verify_build_info(linux_info, sha, full_version, "linux-x64", branch)
    verify_build_info(windows_info, sha, full_version, "windows-x64", branch)
    for path, member in ((packages[0], "bundle/build-info.json"),
                         (packages[1], "sameeri-update/bundle/build-info.json")):
        with tarfile.open(path, "r:gz") as archive:
            with archive.extractfile(member) as stream:
                require(stream.read() == linux_info, f"Wrong embedded build info: {path}")
    with zipfile.ZipFile(packages[2]) as archive:
        require(archive.read("build-info.json") == windows_info, "Wrong Windows ZIP build info")
        if full_version == PATCH_VERSION:
            folder = "restoration/Lib/site-packages/vapoursynth/plugins/"
            files = {entry.filename.replace("\\", "/").lower(): entry for entry in archive.infolist()}
            for name in ("vulkan-1.dll", "vcomp140.dll", "libmpv-2.dll",
                         "restoration/python313.dll", folder + "vsncnn.dll",
                         folder + "models/cugan/up2x-latest-conservative.onnx",
                         folder + "models/cugan/up4x-latest-conservative.onnx",
                         folder + "models/RealESRGANv2/RealESRGANv2-animevideo-xsx2.onnx",
                         folder + "models/RealESRGANv2/realesr-animevideov3.onnx"):
                require(name.lower() in files and files[name.lower()].file_size > 0,
                        f"Missing video component: {name}")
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


def validate_draft(draft, tag, sha, assets):
    require(draft["draft"] and not draft["prerelease"] and draft["tag_name"] == tag
            and draft["target_commitish"] == sha,
            "Existing release is not a draft for this exact version and commit")
    require({a["name"] for a in draft["assets"]} <= set(assets),
            "Draft contains unexpected assets; refusing to overwrite")
    return draft


def create_draft(repo, tag, sha, version):
    # POST returns the authoritative release ID even if listing is not yet consistent.
    body = ("Paquetes verificados para Linux x86-64 y Windows x64. "
            "La actualización conserva el perfil. Cada descarga incluye su SHA-256.")
    notes = Path(__file__).resolve().parents[1] / "docs" / "releases" / f"{tag}.md"
    if notes.is_file():
        body += "\n\n" + notes.read_text(encoding="utf-8").strip()
    return api(repo, "releases", "-X", "POST", "-f", "tag_name=" + tag,
               "-f", "target_commitish=" + sha, "-f", "name=Sameeri " + version,
               "-F", "draft=true", "-F", "prerelease=false",
               "-F", "generate_release_notes=true",
               "-f", "body=" + body)


def upload_assets(repo, draft, assets):
    # Address the draft by ID, not by a public tag that may not exist yet.
    release_id = draft["id"]
    endpoint = draft["upload_url"].split("{", 1)[0]
    require(endpoint == f"https://uploads.github.com/repos/{repo}/releases/{release_id}/assets",
            "Unexpected asset upload endpoint")
    existing = api(repo, f"releases/{release_id}/assets?per_page=100")
    require(len({a["name"] for a in existing}) == len(existing), "Duplicate assets")
    require({a["name"] for a in existing} <= set(assets), "Unexpected existing assets")
    by_name = {a["name"]: a for a in existing}
    for name, path in assets.items():
        if name in by_name:
            # Never overwrite; byte-for-byte verification below also covers resumed uploads.
            validate_asset_list([by_name[name]], {name: path})
            continue
        url = endpoint + "?name=" + quote(name, safe="")
        result = subprocess.run(
            ["curl", "--fail-with-body", "--silent", "--show-error",
             "--connect-timeout", "20", "--max-time", "300",
             "--request", "POST", "--header", "@-",
             "--data-binary", "@" + str(path), url],
            input="Authorization: Bearer " + os.environ["GH_TOKEN"] + "\n"
                  "Content-Type: application/octet-stream\n"
                  "Accept: application/vnd.github+json\n"
                  "X-GitHub-Api-Version: 2022-11-28\n",
            text=True, capture_output=True, check=True)
        uploaded = json.loads(result.stdout)
        validate_asset_list([uploaded], {name: path})
        print("Uploaded", name, flush=True)


def recover_source(repo, run_id):
    require(run_id.isdigit(), "Invalid recovery run ID")
    source = api(repo, "actions/runs/" + run_id)
    sha = source["head_sha"]
    require(COMMIT_PATTERN.fullmatch(sha) is not None and source["head_branch"] == "main"
            and source["path"] == ".github/workflows/build-desktop-test.yml"
            and source["event"] in {"push", "workflow_dispatch"} and source["status"] == "completed",
            "Invalid recovery workflow provenance")
    jobs = api(repo, f"actions/runs/{run_id}/jobs?per_page=100")["jobs"]
    for name in ("linux-x64", "windows-x64"):
        matches = [job for job in jobs if job["name"] == name]
        require(len(matches) == 1 and matches[0]["conclusion"] == "success",
                f"Recovery requires a successful {name} job")
    artifacts = api(repo, f"actions/runs/{run_id}/artifacts?per_page=100")["artifacts"]
    for name in ("sameeri-linux-x86_64-test", "sameeri-windows-x86_64-test"):
        matches = [a for a in artifacts if a["name"] == name and not a["expired"]]
        require(len(matches) == 1 and matches[0]["workflow_run"]["head_sha"] == sha,
                f"Missing verified artifact {name}")
    subprocess.run(["git", "merge-base", "--is-ancestor", sha, "HEAD"], check=True)
    original = run("git", "show", sha + ":pubspec.yaml")
    version, _ = read_version(original)
    require(read_version(Path("pubspec.yaml").read_text())[0] == version,
            "Current and recovered release versions differ")
    return sha, version


def publish(recovery_run=None, recovery_draft=None):
    repo, sha = os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_SHA"]
    require(COMMIT_PATTERN.fullmatch(sha) is not None and run("git", "rev-parse", "HEAD") == sha,
            "Checkout does not match the workflow commit")
    full_version, _ = read_version(Path("pubspec.yaml").read_text())
    branch = release_branch(os.environ["GITHUB_REF"], os.environ.get("GITHUB_EVENT_NAME"),
                            full_version, recovery_run)
    check_patch_head(repo, branch, sha)
    if recovery_run:
        require(recovery_draft is not None and recovery_draft.isdigit(), "Recovery requires a draft ID")
        sha, full_version = recover_source(repo, recovery_run)
    version = full_version.split("+")[0]
    require(version not in MANUAL_ONLY or os.environ.get("GITHUB_EVENT_NAME") == "workflow_dispatch",
            "This version can only be released by an explicit manual run")
    tag = "v" + version
    assets = local_assets(Path("."), sha, full_version, branch)
    check_tag(repo, tag, sha)
    all_releases = releases(repo)
    ensure_not_superseded(all_releases, tag)
    matching = [r for r in all_releases if r["tag_name"] == tag]
    require(len(matching) <= 1, "Ambiguous release")
    if recovery_draft:
        draft = api(repo, "releases/" + recovery_draft)
        require(not matching or matching[0]["id"] == draft["id"], "Recovery draft conflicts with existing release")
    elif matching:
        draft = api(repo, f"releases/{matching[0]['id']}")
    else:
        draft = create_draft(repo, tag, sha, version)
    validate_draft(draft, tag, sha, assets)
    release_id = draft["id"]
    # No public release is ever modified; a failed upload leaves an incomplete draft private.
    upload_assets(repo, draft, assets)
    verified = verify_remote(repo, release_id, assets)
    fresh = api(repo, f"releases/{release_id}")
    require(fresh["draft"] and not fresh["prerelease"] and fresh["tag_name"] == tag
            and fresh["target_commitish"] == sha, "Draft changed during upload")
    validate_asset_list(fresh["assets"], assets)
    require({a["id"] for a in fresh["assets"]} == {a["id"] for a in verified},
            "Assets changed after verification")
    ensure_not_superseded(releases(repo), tag)
    check_tag(repo, tag, sha)
    check_patch_head(repo, branch, sha)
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
        enabled = version_advanced(previous, current) and automatic_release(current)
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        output.write("publish=" + str(enabled).lower() + "\n")
    print("Release requested" if enabled else "Build only, without publication")


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "recover":
        publish(sys.argv[2], sys.argv[3])
    else:
        commands = {"policy": policy, "plan": plan, "publish": publish}
        require(len(sys.argv) == 2 and sys.argv[1] in commands, "Use policy, plan, publish or recover RUN_ID DRAFT_ID")
        commands[sys.argv[1]]()
