"""Check the real launcher and editor in a disposable CI installation."""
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
    incoming = Path("build/incoming").resolve()
    subprocess.run([shutil.which("fvm"), "dart", "run", "tool/update_pilot/rehearsal.dart", "seal"], check=True)
    installed = json.loads((root / "portable.json").read_text())
    signature = Path("build/candidate.sig").read_text()
    shutil.copytree(root / "versions/1.0.0", incoming)
    stage = [launcher, "--stage", incoming, "1.0.1"]
    if subprocess.run([*stage, installed["signature"]], timeout=90).returncode == 0:
        raise RuntimeError("Launcher accepted a signature for a different version")
    if (root / "slots.json").exists():
        raise RuntimeError("Invalid update changed the active pair")
    subprocess.run([*stage, signature], check=True, timeout=90)
    journal = root / "journal.json"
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
                    print("Verified Getman editor, private Hive profile and launcher confirmation")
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
