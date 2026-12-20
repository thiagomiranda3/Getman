#!/usr/bin/env python3
"""Run the update experiment against the checked-out commit in a disposable copy."""
from pathlib import Path
from urllib.parse import urljoin, urlsplit
from urllib.request import url2pathname
import argparse
import json
import os
import secrets
import plistlib
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]


def run(cwd, *args, **options):
    return subprocess.run(args, cwd=cwd, check=True, **options)


def replace(path, before, after):
    text = path.read_text()
    if text.count(before) != 1:
        raise ValueError(f"Check the fixture against {path.name}")
    path.write_text(text.replace(before, after))


def configure(app, key):
    pubspec = app / "pubspec.yaml"
    replace(pubspec, "\ndependencies:\n", """
dependencies:
  http: ^1.6.0
""")
    replace(pubspec, "\n  assets:\n",
            "\n  assets:\n    - lib/features/updates/presentation/update_decision.dart\n")
    runner = app / "macos/Runner"
    bundle = "PRODUCT_BUNDLE_IDENTIFIER = br.com.tommiranda.getman"
    replace(runner / "Configs/AppInfo.xcconfig", bundle + "\n", bundle + ".pilot\n")

    def merge(name, settings):
        file = runner / name
        data = plistlib.loads(file.read_bytes())
        file.write_bytes(plistlib.dumps({**data, **settings}))

    merge("Info.plist", dict(SUFeedURL="https://updates.invalid/appcast.xml",
                             SUPublicEDKey=key, SUEnableAutomaticChecks=False,
                             SUEnableInstallerLauncherService=True))
    for name in ("Release.entitlements", "DebugProfile.entitlements"):
        merge(name, {"com.apple.security.temporary-exception.mach-lookup.global-name": [
            "$(PRODUCT_BUNDLE_IDENTIFIER)-spks", "$(PRODUCT_BUNDLE_IDENTIFIER)-spki",
        ]})
        assert plistlib.loads((runner / name).read_bytes())["com.apple.security.app-sandbox"]
    shutil.copyfile(HERE / "flow.dart.in", app / "integration_test/update_pilot_test.dart")
    shutil.copyfile(HERE / "entry.dart.in", app / "lib/pilot.dart")


def verify_delta(app, kit, seed):
    archives = app.parent / "archives"
    archives.mkdir()
    for number, entry in [(101, "main"), (102, "pilot")]:
        run(app, "fvm", "flutter", "build", "macos", "--release", "--no-pub",
            f"--build-number={number}", f"--build-name=1.13.{number - 101}",
            "-t", f"lib/{entry}.dart")
        run(app, "ditto", "-c", "-k", "--keepParent",
            "build/macos/Build/Products/Release/getman.app", archives / f"getman-{number}.zip")
    sdk = app / "build/macos/SourcePackages/artifacts/sparkle/Sparkle/bin"
    run(app, sdk / "generate_appcast", "--ed-key-file", seed,
        "--download-url-prefix", "https://updates.invalid/", archives)
    run(app, sys.executable, kit / "tool/verify_sparkle.py", sdk, seed, archives)


def verify_release(app):
    shutil.copyfile(HERE / "release.dart.in", app / "lib/pilot_release_io.dart")
    shutil.copyfile(HERE / "publish.dart.in", app / "test/publish_pilot_test.dart")
    run(app, "fvm", "dart", "analyze", "--fatal-infos", "lib/pilot_release_io.dart",
        "test/publish_pilot_test.dart")
    run(app, "fvm", "flutter", "test", "--no-pub", "-r", "expanded",
        "test/publish_pilot_test.dart")
    replace(app / "pubspec.yaml", "\n  assets:\n", "\n  assets:\n    - assets/update_pilot/\n")
    run(app, "fvm", "flutter", "pub", "get")
    run(app, "fvm", "flutter", "build", "macos", "--release", "--no-pub",
        "--no-tree-shake-icons", f"--dart-define=PILOT_SESSION={secrets.token_hex(12)}",
        "-t", "lib/pilot_release_io.dart")
    for recovery in ("0", "1"):
        run(app, "build/macos/Build/Products/Release/getman.app/Contents/MacOS/getman",
            timeout=90, env={**os.environ, "GETMAN_RECOVERY": recovery})


def pilot(root, delta, release, native, fallback, on_quit, local_kit=None, aot=False):
    app, kit = root / "getman", root / "flutter_update_kit"
    app.mkdir()
    package = root / "app.tar"
    run(REPO, "git", "archive", "HEAD", "-o", package)
    run(app, "tar", "-xf", package)
    if local_kit is None:
        # Resolve the committed lock before changing the disposable pubspec.
        # Publisher tools write build files, so keep them outside the pub cache.
        run(app, "fvm", "flutter", "pub", "get", "--enforce-lockfile")
        config = app / ".dart_tool/package_config.json"
        package, = [p for p in json.loads(config.read_text())["packages"]
                    if p["name"] == "flutter_update_kit"]
        uri = urlsplit(urljoin(config.as_uri(), package["rootUri"]))
        if uri.scheme != "file" or uri.netloc:
            raise ValueError("Expected a local pub cache entry")
        source = Path(url2pathname(uri.path))
        print(f"Testing locked kit {source.name}", flush=True)
        shutil.copytree(source, kit)
        shutil.copyfile(app / ".fvmrc", kit / ".fvmrc")
    else:
        source = local_kit.resolve(strict=True)
        run(root, "git", "clone", "--quiet", "--no-local", source, kit)
        run(kit, "git", "show", "-s", "--format=Testing kit %H")
        (app / "pubspec_overrides.yaml").write_text(
            "dependency_overrides:\n  flutter_update_kit:\n    path: ../flutter_update_kit\n"
        )
    run(kit, "fvm", "flutter", "pub", "get")
    seed = root / "temporary.key"
    seed.touch(mode=0o600)
    with seed.open("wb") as out:
        result = run(kit, "fvm", "dart", "run", "bin/update_kit.dart", "keygen",
                     stdout=out, stderr=subprocess.PIPE)
    public, = [s.removeprefix("Public key: ") for s in result.stderr.decode().splitlines()
               if s.startswith("Public key: ")]
    configure(app, public)
    if aot:
        sys.dont_write_bytecode = True
        from aot import prepare, build, exercise
        prepare(app, public, replace)
        run(app, "fvm", "flutter", "pub", "get")
        build(app, run)
        exercise(app, kit, seed, run)
        return
    run(app, "fvm", "flutter", "pub", "get")
    test = "integration_test/update_pilot_test.dart"
    run(app, "fvm", "dart", "analyze", "--fatal-infos", test, "lib/pilot.dart")
    run(app, "fvm", "flutter", "test", "--no-pub", "-r", "expanded", "-d", "macos", test)
    if delta:
        verify_delta(app, kit, seed)
    if release:
        verify_release(app)
    if native or fallback or on_quit:
        sys.dont_write_bytecode = True
        from native import run as verify_native
        verify_native(app, seed, fallback=fallback, on_quit=on_quit)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--delta", action="store_true", help="Also build two release apps and verify a Sparkle delta")
    parser.add_argument("--release", action="store_true", help="Load a precompiled EVC in the AOT app")
    parser.add_argument("--local-kit", type=Path, help="Test HEAD of a trusted local kit checkout")
    native = parser.add_mutually_exclusive_group()
    native.add_argument("--native", action="store_true", help="Install a Sparkle delta and verify tab recovery after relaunch")
    native.add_argument("--native-fallback", action="store_true", help="Fail the delta request and require a full install")
    native.add_argument("--native-quit", action="store_true", help="Install on normal quit and verify the next launch")
    native.add_argument("--aot", action="store_true", help="Test signed code-only patches on the stock macOS engine")
    args = parser.parse_args()
    if args.aot and (args.delta or args.release):
        parser.error("--aot runs separately from --delta and --release")
    if sys.platform != "darwin":
        parser.error("This pilot uses the macOS runner and Sparkle")
    with tempfile.TemporaryDirectory(prefix="getman-update-") as temporary:
        pilot(Path(temporary), args.delta, args.release, args.native, args.native_fallback, args.native_quit, args.local_kit, args.aot)
