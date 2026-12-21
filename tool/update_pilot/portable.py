#!/usr/bin/env python3
"""Build a fresh offline Getman installation, ready for platform signing."""
import argparse
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
from urllib.parse import urljoin, urlsplit
from urllib.request import url2pathname

ROOT = Path(__file__).resolve().parents[2]


def prepare(version, output):
    windows = sys.platform == "win32"
    if not (windows or sys.platform == "linux") or platform.machine().lower() not in ("x86_64", "amd64"):
        raise SystemExit("Build on Windows x64 or Linux x64")
    if not re.fullmatch(r"(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}", version):
        raise SystemExit("Use a stable version such as 1.14.0")
    target = "windows" if windows else "linux"
    bundle = ROOT / "build" / target / "x64" / ("runner/Release" if windows else "release/bundle")
    if output.is_relative_to(bundle):
        raise SystemExit("Choose a directory outside the build bundle")
    output.mkdir(parents=True, exist_ok=False)

    # Windows installs fvm.bat, which CreateProcess cannot find by stem.
    fvm = shutil.which("fvm")
    if not fvm:
        raise SystemExit("FVM is required")

    def sdk(*args):
        subprocess.run([fvm, *args], cwd=ROOT, check=True)

    sdk("flutter", "pub", "get", "--enforce-lockfile")
    sdk("flutter", "build", target, "--release", "--no-pub",
        "--dart-define=GETMAN_PORTABLE=true", f"--build-name={version}")
    config = ROOT / ".dart_tool/package_config.json"
    kit = next(p for p in json.loads(config.read_text())["packages"] if p["name"] == "flutter_update_kit")
    uri = urlsplit(urljoin(config.as_uri(), kit["rootUri"]))
    if uri.scheme != "file" or uri.netloc:
        raise SystemExit("Expected a local package cache")
    launcher = Path(url2pathname(uri.path)) / "tool/portable.dart"
    sdk("dart", "compile", "exe", f"--packages={config}", launcher,
        "-o", output / ("GetmanLauncher.exe" if windows else "GetmanLauncher"))
    for item in bundle.rglob("*"):
        if item.is_symlink() and not (item.resolve().is_relative_to(bundle) and item.is_file()):
            raise SystemExit(f"Unexpected bundle link: {item}")
    shutil.copytree(bundle, output / "versions" / version)
    (output / "data/original").mkdir(parents=True, mode=0o700)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    os.environ.setdefault("CMAKE_POLICY_VERSION_MINIMUM", "3.5")
    if sys.platform == "win32":
        os.environ["CL"] = os.environ.get("CL", "") + " /D_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS"
    prepare(args.version, args.output.resolve())
