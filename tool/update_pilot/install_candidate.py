"""Exercise Inno Setup and AppImage replacement on hosted manual runners."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

WINDOWS = sys.platform == "win32"
BASE = "https://github.com/thiagomiranda3/Getman/releases/download/v1.14.0/"
DIGEST = ("db9d6bc564dcab97b992399ee310d2f31ebacccfce4bea6b6bc024e934d26723"
          if WINDOWS else "9cdda9de6620dd78545e9644625359c31215e9868981b3d3a1e177093c15742b")


def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def main():
    env = os.environ
    if (env.get("RUNNER_ENVIRONMENT") != "github-hosted" or
            env.get("GITHUB_EVENT_NAME") != "workflow_dispatch" or
            env.get("VERSION") != "v1.15.0" or sys.platform not in ("win32", "linux")):
        raise SystemExit("Only run on disposable GitHub hosted runners")
    work = Path(tempfile.mkdtemp(dir=env["RUNNER_TEMP"]))
    name = "getman-1.14.0-windows-x64-setup.exe" if WINDOWS else "getman-v1.14.0-linux-x86_64.AppImage"
    prior = work / name
    subprocess.run(["curl.exe" if WINDOWS else "curl", "-fsSL", "--retry", "3",
                    "--proto", "=https", "-o", prior, BASE + name], check=True)
    if digest(prior) != DIGEST:
        raise RuntimeError("Unexpected bytes for the pinned 1.14.0 installer")
    candidate = Path(name.replace("1.14.0", "1.15.0"))
    if WINDOWS:
        candidate = Path("build/installer") / candidate
        dest = work / "Getman"
        subprocess.run([prior, "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART",
                        "/DIR=" + str(dest)], check=True, timeout=90)
        installed = dest / "data/app.so"
        expected = Path("build/windows/x64/runner/Release/data/app.so")
    else:
        prior.chmod(0o755)
        env["APPIMAGE"] = str(prior)
        installed, expected = prior, candidate
    wanted = digest(expected)
    if digest(installed) == wanted:
        raise RuntimeError("Expected different installed versions")
    print("Verified 1.14.0 baseline. Starting signed kit handoff.", flush=True)
    subprocess.run([shutil.which("dart"), "run", "tool/update_pilot/install_candidate.dart",
                    candidate], check=True, timeout=120)
    for _ in range(90):
        try:
            if digest(installed) == wanted:
                break
        except OSError:
            pass  # Inno Setup replaces the file asynchronously.
        time.sleep(1)
    else:
        raise RuntimeError("The installed file does not match the 1.15.0 candidate")
    if WINDOWS:
        # Wait for the installer to finish writing the rest of the bundle.
        for _ in range(60):
            bundle = expected.parent.parent
            try:
                if all(digest(dest / f.relative_to(bundle)) == digest(f)
                       for f in bundle.rglob("*") if f.is_file()):
                    break
            except OSError:
                pass
            time.sleep(1)
        else:
            raise RuntimeError("Incomplete Windows installation")
    else:
        subprocess.run([prior, "--appimage-extract"], cwd=work, check=True,
                       stdout=subprocess.DEVNULL, timeout=45)
        if digest(work / "squashfs-root/usr/bin/lib/libapp.so") != digest(
                Path("build/linux/x64/release/bundle/lib/libapp.so")):
            raise RuntimeError("Wrong Linux application payload")
    print("Verified installed 1.14.0 -> 1.15.0 payload")


if __name__ == "__main__":
    main()
