"""Check the real launcher and editor in a disposable CI installation."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import time


def verify():
    windows = sys.platform == "win32"
    root = Path("build/portable").resolve()
    launcher = root / ("GetmanLauncher.exe" if windows else "GetmanLauncher")
    incoming = Path("build/candidate/versions/1.15.0").resolve()
    print("Sealing the native executable and the candidate", flush=True)
    subprocess.run(
        [shutil.which("fvm"), "dart", "run", "tool/update_pilot/rehearsal.dart", "seal"],
        check=True, timeout=90,
    )
    installed = json.loads((root / "portable.json").read_text())
    signature = Path("build/candidate.sig").read_text()
    payload = "data/app.so" if windows else "lib/libapp.so"
    def digest(path):
        return hashlib.sha256((path / payload).read_bytes()).digest()
    original = root / "versions/1.14.0"
    if digest(original) == digest(incoming):
        raise RuntimeError("Expected independent Getman AOT builds")
    marker = root / "data/original/portable-probe.txt"
    marker.write_text("preserve existing profile")
    stage = [launcher, "--stage", incoming, "1.15.0"]
    print("Expecting rejection of the original signature on the new version", flush=True)
    if subprocess.run([*stage, installed["signature"]], timeout=90).returncode != 1:
        raise RuntimeError("Expected an explicit signature rejection")
    if (root / "slots.json").exists():
        raise RuntimeError("Invalid update changed the active pair")
    subprocess.run([*stage, signature], check=True, timeout=90)
    journal = root / "journal.json"
    print("Launching Getman and waiting for trial confirmation", flush=True)
    child = subprocess.Popen([launcher], start_new_session=not windows)
    try:
        for _ in range(180):
            if child.poll() is not None:
                raise RuntimeError(f"Launcher exited before confirmation: {child.returncode}")
            if journal.is_file():
                state = json.loads(journal.read_text())
                if state.get("rejected"):
                    raise RuntimeError("Getman failed the startup check and rolled back")
                if state["active"] == signature:
                    profile = state["profile"]
                    if not profile.startswith("trial-") or not any((root / "data" / profile).rglob("*.hive")):
                        raise RuntimeError("Missing private editor profile")
                    if (root / "data" / profile / marker.name).read_bytes() != marker.read_bytes():
                        raise RuntimeError("Lost existing profile data")
                    if digest(root / "versions/1.15.0") != digest(incoming):
                        raise RuntimeError("Installed payload differs from candidate")
                    print("Verified 1.14.0 -> 1.15.0 editor, profile snapshot and confirmation")
                    return
            time.sleep(0.5)
        raise TimeoutError("Getman did not confirm the staged slot")
    finally:
        # Shut down only the process tree we started on the disposable VM.
        if child.poll() is None:
            if windows:
                subprocess.run(["taskkill", "/T", "/F", "/PID", str(child.pid)], check=True)
            else:
                os.killpg(child.pid, signal.SIGTERM)
            child.wait(timeout=15)


if __name__ == "__main__":
    verify()
