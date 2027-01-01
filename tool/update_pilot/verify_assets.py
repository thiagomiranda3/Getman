"""Read back a GitHub release using a read-only token and the original CI files."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

from release_policy import TAG


def expected_files(version, channel):
    if not TAG.fullmatch(version) or channel not in ("stable", "beta", "preview"):
        raise ValueError("Invalid release inputs")
    files = [
        f"windows/getman-{version[1:]}-windows-x64-setup.exe",
        f"linux/getman-{version}-linux-x86_64.AppImage",
        f"macos/getman-{version}-macos-arm64.dmg",
        f"macos/getman-{version}-macos-x86_64.dmg",
        f"web/getman-{version}-web.zip",
    ]
    if channel != "preview":
        files.extend(f"signed/{channel}-{target}-x64.json" for target in ("linux", "windows"))
    if channel == "stable":
        files.extend((f"macos/getman-{version}-macos-universal.zip", "macos/appcast.xml"))
    return [Path(f) for f in files]


def digest(file):
    if file.is_symlink() or not file.is_file() or file.stat().st_size == 0:
        raise ValueError(f"Missing, linked or empty file: {file.name}")
    with file.open("rb") as stream:
        result = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
        return result.digest()


def check_metadata(info, version, channel, files):
    if (info["tagName"] != version or info["isDraft"] is not False or
            info["isPrerelease"] is not (channel != "stable")):
        raise ValueError("Incorrect release status or tag")
    if sorted(asset["name"] for asset in info["assets"]) != sorted(f.name for f in files):
        raise ValueError("Unexpected release asset list")


def compare(root, received, files):
    for file in files:
        if digest(root / file) != digest(received / file.name):
            raise ValueError(f"Unexpected download: {file.name}")


def verify(root, version, channel, repo, sha):
    files = expected_files(version, channel)
    tag = subprocess.check_output(
        ["gh", "api", f"repos/{repo}/commits/{version}", "--jq", ".sha"], text=True
    ).strip()
    if tag != sha:
        raise ValueError("The release tag moved")
    info = json.loads(subprocess.check_output([
        "gh", "release", "view", version, "--repo", repo,
        "--json", "tagName,isDraft,isPrerelease,assets",
    ]))
    check_metadata(info, version, channel, files)
    with tempfile.TemporaryDirectory() as directory:
        args = ["gh", "release", "download", version, "--repo", repo, "--dir", directory]
        for file in files:
            args.extend(["--pattern", file.name])
        subprocess.run(args, check=True)
        compare(root, Path(directory), files)
    print(f"Verified {len(files)} downloaded assets for {version}")


if __name__ == "__main__":
    env = os.environ
    for attempt in range(3):
        try:
            verify(Path("artifacts"), env["VERSION"], env["GETMAN_RELEASE_CHANNEL"],
                   env["GITHUB_REPOSITORY"], env["GITHUB_SHA"])
            break
        except subprocess.CalledProcessError:
            if attempt == 2:
                raise
            time.sleep(10 * (attempt + 1))
