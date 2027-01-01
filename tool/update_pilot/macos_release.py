"""Configure and publish Getman's authenticated Sparkle updates on macOS."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from distribution import prepare


PUBLIC_KEY = "yT0kIvdxM2HIr3vJfQISLgohloxBMcke1xJKHqsWV5s="
IDENTIFIER = "br.com.tommiranda.getman"
REPOSITORY = "https://github.com/thiagomiranda3/Getman"
FEED = REPOSITORY + "/releases/latest/download/appcast.xml"
ACCOUNT = IDENTIFIER + ".sparkle"
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
STABLE = re.compile(r"v(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)")


def archive_name(tag):
    if not STABLE.fullmatch(tag):
        raise ValueError("Sparkle delivery requires a stable version tag")
    return f"getman-{tag}-macos-universal.zip"


def configure(root, channel):
    """Preview and beta builds keep their existing browser delivery."""
    if channel not in ("stable", "beta", "preview"):
        raise ValueError("Unknown release channel")
    enabled = channel == "stable"
    if enabled:
        prepare(root, FEED, PUBLIC_KEY)
        info = root / "macos/Runner/Info.plist"
        settings = plistlib.loads(info.read_bytes())
        # Offer the update first. The standard Sparkle UI owns install consent.
        settings["SUAutomaticallyUpdate"] = False
        info.write_bytes(plistlib.dumps(settings))
    out = root / "build/macos-update"
    out.mkdir(parents=True, exist_ok=True)
    (out / "defines.json").write_text(json.dumps({"GETMAN_SPARKLE": enabled}) + "\n")


def check_bundle(bundle, tag):
    archive_name(tag)
    if bundle.is_symlink() or bundle.name != "getman.app":
        raise ValueError("Expected the built Getman application")
    info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
    expected = {
        "CFBundleIdentifier": IDENTIFIER, "CFBundleExecutable": "getman",
        "CFBundleShortVersionString": tag[1:], "SUFeedURL": FEED,
        "SUPublicEDKey": PUBLIC_KEY, "SURequireSignedFeed": True,
        "SUVerifyUpdateBeforeExtraction": True, "SURequireFeedBundleIdentifier": True,
        "SUSignedFeedFailureExpirationInterval": 0,
        "SUEnableInstallerLauncherService": True,
    }
    if any(info.get(k) != v for k, v in expected.items()):
        raise ValueError("The app does not match the release or Sparkle trust configuration")
    if "FlutterUpdateKitLocalTesting" in info or not re.fullmatch(r"[1-9][0-9]*", str(info.get("CFBundleVersion", ""))):
        raise ValueError("Invalid release build or local test configuration")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", bundle], check=True)
    for architecture in ("arm64", "x86_64"):
        subprocess.run(["lipo", bundle / "Contents/MacOS/getman", "-verify_arch", architecture], check=True)
    permissions = plistlib.loads(subprocess.check_output(
        ["codesign", "-d", "--entitlements", ":-", bundle], stderr=subprocess.DEVNULL))
    names = permissions.get("com.apple.security.temporary-exception.mach-lookup.global-name", [])
    if (permissions.get("com.apple.security.app-sandbox") is not True or
            not all(IDENTIFIER + "-" + suffix in names for suffix in ("spks", "spki"))):
        raise ValueError("The installed updater needs its sandbox and installer services")
    return str(info["CFBundleVersion"])


def check_feed(feed, archive, tag, build):
    """Bind the signed appcast to the exact release asset before publication."""
    items = ET.parse(feed).findall("./channel/item")
    if len(items) != 1:
        raise ValueError("Expected one release in this appcast")
    item = items[0]
    identifiers = ET.parse(feed).findall("./channel/" + SPARKLE + "bundleIdentifier")
    if [node.text for node in identifiers] != [IDENTIFIER]:
        raise ValueError("The appcast must identify Getman")
    enclosures = item.findall("enclosure")
    if len(enclosures) != 1 or item.find(SPARKLE + "deltas") is not None:
        raise ValueError("Unexpected release archive or delta")
    enclosure = enclosures[0]
    if (item.findtext(SPARKLE + "version") != build or
            item.findtext(SPARKLE + "shortVersionString") != tag[1:] or
            enclosure.get("url") != REPOSITORY + "/releases/download/" + tag + "/" + archive.name or
            enclosure.get("length") != str(archive.stat().st_size)):
        raise ValueError("The appcast describes a different release")
    signature = enclosure.get(SPARKLE + "edSignature", "")
    if len(base64.b64decode(signature, validate=True)) != 64:
        raise ValueError("Missing archive signature")
    return signature


def bundle_contents(bundle):
    """Compare links as links, without traversing framework aliases."""
    contents = {}
    for directory, folders, files in os.walk(bundle, followlinks=False):
        for name in folders + files:
            path = Path(directory) / name
            mode = path.lstat().st_mode
            relative = str(path.relative_to(bundle))
            if stat.S_ISLNK(mode):
                contents[relative] = ("link", os.readlink(path))
            elif stat.S_ISREG(mode):
                digest = hashlib.sha256()
                with path.open("rb") as source:
                    for block in iter(lambda: source.read(1 << 20), b""):
                        digest.update(block)
                contents[relative] = ("file", mode & 0o111, digest.digest())
            elif stat.S_ISDIR(mode):
                contents[relative] = ("directory", mode & 0o111)
            else:
                raise ValueError("Unsupported application entry")
    return contents


def package(root, tag):
    bundle = root / "build/macos/Build/Products/Release/getman.app"
    check_bundle(bundle, tag)
    out = root / "build/macos/installers"
    out.mkdir(parents=True, exist_ok=True)
    target = out / archive_name(tag)
    if target.exists() or target.is_symlink():
        raise FileExistsError(target)
    subprocess.run(["ditto", "-c", "-k", "--keepParent", bundle, target], check=True)
    subprocess.run(["unzip", "-tq", target], check=True)


def sign(root, tag, keychain=False):
    bundle = root / "build/macos/Build/Products/Release/getman.app"
    build = check_bundle(bundle, tag)
    sdk = root / "build/macos/SourcePackages/artifacts/sparkle/Sparkle/bin"
    out = root / "build/macos/installers"
    original = out / archive_name(tag)
    if not original.is_file() or original.is_symlink():
        raise ValueError("Missing release archive")
    feed = out / "appcast.xml"
    if feed.exists() or feed.is_symlink():
        raise FileExistsError(feed)
    secret = os.environ.pop("GETMAN_SPARKLE_PRIVATE_KEY", "")
    environment = dict(os.environ)
    if not keychain and not secret.strip():
        raise ValueError("Missing Sparkle signing key")
    key_args = ["--account", ACCOUNT] if keychain else ["--ed-key-file", "-"]

    def command(tool, *args):
        return subprocess.run([sdk / tool, *key_args, *args],
                              input=None if keychain else secret.encode(),
                              env=environment, check=True)

    # The SDK refuses to sign an archive whose embedded public key differs.
    # Keep the published feed absent until both SDK signature checks pass.
    with tempfile.TemporaryDirectory(prefix=".getman-appcast-", dir=out.parent) as directory:
        temporary = Path(directory)
        archived = temporary / original.name
        # Compare the archived application with the checked build before the
        # signing tool receives any private key material.
        extracted = temporary / "extracted"
        subprocess.run(["ditto", "-x", "-k", original, extracted], check=True)
        if sorted(p.name for p in extracted.iterdir()) != ["getman.app"]:
            raise ValueError("Unexpected archive contents")
        if check_bundle(extracted / "getman.app", tag) != build:
            raise ValueError("Archive build differs from the source")
        if bundle_contents(bundle) != bundle_contents(extracted / "getman.app"):
            raise ValueError("The archive contents differ from the checked application")
        subprocess.run(["cp", original, archived], check=True)
        command("generate_appcast", "--download-url-prefix",
                REPOSITORY + "/releases/download/" + tag + "/", temporary)
        candidate = temporary / "appcast.xml"
        signature = check_feed(candidate, archived, tag, build)
        command("sign_update", "--verify", archived, signature)
        command("sign_update", "--verify", candidate)
        subprocess.run(["cmp", original, archived], check=True)
        # Exclusive creation prevents replacing an already reviewed appcast.
        with feed.open("xb") as destination:
            destination.write(candidate.read_bytes())
    print("Verified signed Sparkle feed and archive", tag, build)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    config = sub.add_parser("configure")
    config.add_argument("channel", choices=("stable", "beta", "preview"))
    for name in ("package", "sign"):
        child = sub.add_parser(name)
        child.add_argument("tag")
        if name == "sign":
            child.add_argument("--keychain", action="store_true")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    if args.action == "configure":
        configure(root, args.channel)
    elif args.action == "package":
        package(root, args.tag)
    else:
        sign(root, args.tag, args.keychain)
