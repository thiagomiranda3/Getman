"""Exercise installation and relaunch of two disposable Getman bundles."""
import hashlib
import http.server
import plistlib
import secrets
import shutil
import subprocess
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent


def report_policy(bundle, stage):
    """Report distribution readiness separately from a local LaunchServices open."""
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", bundle],
                   check=True, timeout=60)
    attributes = subprocess.check_output(["/usr/bin/xattr", bundle], text=True, timeout=10)
    quarantined = "com.apple.quarantine" in attributes.splitlines()
    print(f"{stage}: code signature intact, quarantine attribute present={quarantined}",
          flush=True)
    verdict = subprocess.run(["/usr/sbin/spctl", "--assess", "--type", "execute",
                              "--verbose", bundle], timeout=60)
    print(f"{stage}: spctl assessment exit={verdict.returncode}", flush=True)
    checker = Path("/usr/bin/syspolicy_check")
    if checker.exists():
        result = subprocess.run([checker, "distribution", bundle], timeout=90)
        print(f"{stage}: distribution assessment exit={result.returncode} "
              "(independent of the local launch test)", flush=True)
    else:
        print(f"{stage}: distribution assessment unavailable", flush=True)


def run(app, seed, fallback=False, on_quit=False):
    archives = app.parent / "native-archives"
    archives.mkdir()
    host = app.parent / "test-host/getman.app"
    sdk = app / "build/macos/SourcePackages/artifacts/sparkle/Sparkle/bin"
    events = []
    transfers = []
    relaunched = threading.Event()

    class Handler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(archives), **kwargs)

        def do_GET(self):
            resource = self.path.partition("?")[0]
            if resource in ("/started-203", "/quitting-203", "/flushed-203", "/started-204", "/restored-204"):
                events.append(resource)
                self.send_response(200)
                self.send_header("Content-Length", "0")
                self.end_headers()
                if resource == "/restored-204":
                    relaunched.set()
            elif resource in {"/" + p.name for p in archives.iterdir() if p.is_file()}:
                if resource.endswith((".zip", ".delta")):
                    transfers.append(resource)
                if fallback and resource.endswith(".delta"):
                    self.send_error(404, "Simulated missing delta")
                else:
                    super().do_GET()
            else:
                self.send_error(404)

    def command(*args, **options):
        subprocess.run(args, cwd=app, check=True, **options)

    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        port = server.server_port
        prefix = f"http://127.0.0.1:{port}/"
        config = app / "macos/Runner/Configs/AppInfo.xcconfig"
        original = "br.com.tommiranda.getman.pilot"
        if original not in config.read_text():
            raise ValueError("Expected an isolated pilot bundle")
        config.write_text(config.read_text().replace(original, original + ".n" + secrets.token_hex(6)))
        plist = app / "macos/Runner/Info.plist"
        settings = plistlib.loads(plist.read_bytes())
        settings.update(SURequireSignedFeed=True, SUVerifyUpdateBeforeExtraction=True,
                        SURequireFeedBundleIdentifier=True, SUSignedFeedFailureExpirationInterval=0,
                        FlutterUpdateKitLocalTesting=True, SUAllowsAutomaticUpdates=True, SUAutomaticallyUpdate=True,
                        SUEnableAutomaticChecks=False, SUFeedURL=prefix + "appcast.xml")
        plist.write_bytes(plistlib.dumps(settings))
        shutil.copyfile(HERE / "native.dart.in", app / "lib/native_probe_io.dart")
        command("fvm", "dart", "analyze", "--fatal-infos", "lib/native_probe_io.dart")
        fingerprints = []
        for build in [203, 204]:
            command("fvm", "flutter", "build", "macos", "--release", "--no-pub",
                    "--dart-define=GETMAN_SPARKLE=true",
                    f"--dart-define=PILOT_QUIT={str(on_quit).lower()}",
                    f"--dart-define=PILOT_AOT_REVISION={build}",
                    f"--dart-define=PILOT_PORT={port}", f"--build-number={build}",
                    f"--build-name=1.13.{build - 203}", "-t", "lib/native_probe_io.dart")
            bundle = app / "build/macos/Build/Products/Release/getman.app"
            frameworks = bundle / "Contents/Frameworks"
            fingerprints.append(tuple(hashlib.sha256(
                (frameworks / f"{name}.framework" / name).read_bytes()).hexdigest()
                for name in ("App", "FlutterMacOS")))
            if build == 203:
                command("ditto", bundle, host)
            command("ditto", "-c", "-k", "--keepParent", bundle, archives / f"pilot-{build}.zip")
        if fingerprints[0][0] == fingerprints[1][0] or fingerprints[0][1] != fingerprints[1][1]:
            raise RuntimeError("Expected different Dart AOT snapshots on an identical engine")
        print("AOT changed, engine unchanged", fingerprints)
        command(sdk / "generate_appcast", "--ed-key-file", seed,
                "--download-url-prefix", prefix, "--channel", "beta", archives)
        command(sdk / "sign_update", "--verify", "--ed-key-file", seed, archives / "appcast.xml")
        command("python3", app.parent / "flutter_update_kit/tool/verify_sparkle.py", sdk, seed, archives,
                "--require-signed-feed", "--expected-public-key", settings["SUPublicEDKey"])
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            if on_quit:
                report_policy(host, "Before update (203)")
                command("/usr/bin/open", "-n", "-W", host, timeout=120)
            else:
                command(host / "Contents/MacOS/getman", timeout=120)
            if on_quit:
                # Only a regular OS exit was requested. Wait for the external
                # installer, then simulate the user opening Getman tomorrow.
                for _ in range(180):
                    try:
                        installed = plistlib.loads((host / "Contents/Info.plist").read_bytes())
                        if installed["CFBundleVersion"] == "204":
                            break
                    except (OSError, plistlib.InvalidFileException):
                        pass
                    time.sleep(0.25)
                else:
                    raise RuntimeError(f"Install on quit did not finish: {events}")
                if relaunched.wait(timeout=2):
                    raise RuntimeError("Unexpected automatic relaunch after quit")
                report_policy(host, "After update (204)")
                command("/usr/bin/open", "-n", "-W", host, timeout=60)
            if not relaunched.wait(timeout=45):
                raise RuntimeError(f"Relaunch missing, observed {events}")
            version = plistlib.loads((host / "Contents/Info.plist").read_bytes())["CFBundleVersion"]
            action = "/quitting-203" if on_quit else "/flushed-203"
            if events != ["/started-203", action, "/started-204", "/restored-204"] or version != "204":
                raise RuntimeError(f"Incorrect lifecycle {events}, bundle {version}")
            if not any(r.endswith(".delta") for r in transfers):
                raise RuntimeError(f"No delta requested, observed {transfers}")
            if any(r.endswith(".zip") for r in transfers) != fallback:
                raise RuntimeError(f"Unexpected full-download behavior {transfers}")
            print("Verified Sparkle install and next launch", events, transfers)
        finally:
            server.shutdown()

    # Verify the independent two-slot launcher against the same release archives.
    slots = app.parent / "slots"
    kit = app.parent / "flutter_update_kit"
    for build in (203, 204):
        command("ditto", "-x", "-k", archives / f"pilot-{build}.zip", slots / str(build))
    subprocess.run(["fvm", "dart", "run", "tool/rollback_probe.dart", slots / "203/getman.app",
                    slots / "204/getman.app", "Contents/MacOS/getman", slots / "records"],
                   cwd=kit, check=True, timeout=150)
