#!/usr/bin/env python3
"""Prepare a separate release checkout with the production Sparkle feed."""
import argparse
import base64
from pathlib import Path
import plistlib
import subprocess
import tempfile
from urllib.parse import urlsplit


def prepare(directory, feed, public):
    url = urlsplit(feed)
    if (url.scheme != "https" or not url.hostname or url.username is not None
            or url.password is not None or url.query or url.fragment
            or not url.path.endswith(".xml")):
        raise ValueError("Expected an HTTPS appcast URL without credentials")
    if len(base64.b64decode(public, validate=True)) != 32:
        raise ValueError("Expected a Sparkle public key")
    runner = directory / "macos/Runner"
    info = runner / "Info.plist"
    settings = plistlib.loads(info.read_bytes())
    if "FlutterUpdateKitLocalTesting" in settings:
        raise ValueError("Never distribute a local test runner")
    settings.update(SUFeedURL=feed, SUPublicEDKey=public, SUEnableAutomaticChecks=False,
                    SURequireSignedFeed=True, SUVerifyUpdateBeforeExtraction=True,
                    SURequireFeedBundleIdentifier=True, SUSignedFeedFailureExpirationInterval=0,
                    SUEnableInstallerLauncherService=True, SUAllowsAutomaticUpdates=True,
                    SUAutomaticallyUpdate=True)
    entitlements = runner / "Release.entitlements"
    permissions = plistlib.loads(entitlements.read_bytes())
    if permissions.get("com.apple.security.app-sandbox") is not True:
        raise ValueError("Getman must stay sandboxed")
    names = permissions.setdefault("com.apple.security.temporary-exception.mach-lookup.global-name", [])
    for suffix in ("spks", "spki"):
        service = f"$(PRODUCT_BUNDLE_IDENTIFIER)-{suffix}"
        if service not in names:
            names.append(service)
    info.write_bytes(plistlib.dumps(settings))
    entitlements.write_bytes(plistlib.dumps(permissions))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path, help="fresh build directory outside the checkout")
    parser.add_argument("feed")
    parser.add_argument("public", help="base64 public key, never the private seed")
    parser.add_argument("--build", type=int, required=True)
    args = parser.parse_args()
    repo = Path(__file__).resolve().parents[2]
    if args.out.resolve().is_relative_to(repo) or args.build <= 0:
        parser.error("Use a separate directory and a positive, increasing build number")
    args.out.mkdir()
    with tempfile.TemporaryDirectory() as temp:
        archive = Path(temp) / "source.tar"
        subprocess.run(["git", "archive", "-o", archive, "HEAD"], cwd=repo, check=True)
        subprocess.run(["tar", "-xf", archive], cwd=args.out, check=True)
    prepare(args.out, args.feed, args.public)
    subprocess.run(["fvm", "flutter", "pub", "get"], cwd=args.out, check=True)
    subprocess.run(["fvm", "flutter", "build", "macos", "--release", "--no-pub",
                    "--dart-define=GETMAN_SPARKLE=true", f"--build-number={args.build}"],
                   cwd=args.out, check=True)
