"""Run code-only updates in an isolated, unmodified Getman release host."""
import hashlib
import http.server
import os
import plistlib
import secrets
import shutil
import subprocess
import threading
from pathlib import Path

HERE = Path(__file__).resolve().parent


def prepare(app, public, replace):
    # The widget pilot embeds this Dart source as an asset. This test
    # must change only the compiled function, keeping every asset identical.
    replace(app / "pubspec.yaml",
            "    - lib/features/updates/presentation/update_decision.dart\n", "")
    runner = app / "macos/Runner"
    config = runner / "Configs/AppInfo.xcconfig"
    original = "br.com.tommiranda.getman.pilot"
    replace(config, original, original + ".aot" + secrets.token_hex(6))
    plist = runner / "Info.plist"
    settings = plistlib.loads(plist.read_bytes())
    # This pilot never enables Sparkle or shares its signing key.
    settings.pop("SUPublicEDKey")
    settings.pop("SUFeedURL")
    settings["FlutterUpdateKitAOTPublicKey"] = public
    plist.write_bytes(plistlib.dumps(settings))
    source = runner / "MainFlutterWindow.swift"
    replace(source, "import FlutterMacOS", "import FlutterMacOS\nimport flutter_update_kit")
    replace(source, "FlutterViewController()", "FlutterViewController(project: MacAOT.start())")
    shutil.copyfile(HERE / "aot.dart.in", app / "lib/aot_probe_io.dart")


def build(app, run):
    run(app, "fvm", "dart", "analyze", "--fatal-infos", "lib/aot_probe_io.dart")
    bundle = app / "build/macos/Build/Products/Release/getman.app"
    parser = app / "lib/features/updates/presentation/update_decision.dart"
    original = parser.read_text()
    split = "final parts = v.split('.');"
    if original.count(split) != 1:
        raise ValueError("Check version parser fixture")
    for revision, prefix in ((301, None), (302, "^v"), (303, "^[vV]")):
        if prefix:
            parser.write_text(original.replace(split,
                f"final parts = v.replaceFirst(RegExp(r'{prefix}'), '').split('.');"))
        run(app, "fvm", "flutter", "build", "macos", "--release", "--no-pub",
            "--build-number=301",
            "-t", "lib/aot_probe_io.dart")
        run(app, "ditto", bundle, app.parent / f"{revision}.app")


def exercise(app, kit, seed, run):
    root = app.parent
    host = root / "301.app"
    executable = host / "Contents/MacOS/getman"
    engine = host / "Contents/Frameworks/FlutterMacOS.framework/Versions/A/FlutterMacOS"
    code = host / "Contents/Frameworks/App.framework/Versions/A/App"

    def fingerprints():
        return tuple(hashlib.sha256(p.read_bytes()).digest() for p in (executable, engine, code))

    before = fingerprints()
    patches = root / "aot-patches"
    patches.mkdir()
    for number, revision in ((1, 302), (2, 302), (3, 303)):
        with seed.open("rb") as key:
            run(kit, "fvm", "dart", "run", "bin/update_kit.dart", "aot-patch",
                host, root / f"{revision}.app", str(number), patches / str(number), stdin=key)
    transfers = []

    class Handler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(patches), **kwargs)

        def do_GET(self):
            if self.path not in ("/1", "/2", "/3"):
                self.send_error(404)
                return
            transfers.append(self.path)
            super().do_GET()

    def launch(action, expected, port=None):
        env = {**os.environ, "AOT_ACTION": action, "PILOT_PORT": str(port or 0)}
        result = subprocess.run([executable], cwd=app, env=env, capture_output=True,
                                text=True, timeout=90)
        print(result.stdout, result.stderr, flush=True)
        failed = action == "crash"
        if (result.returncode != (17 if failed else 0)
                or f"host=301 code={expected} action={action}" not in result.stdout
                or (not failed and f"healthy {expected}" not in result.stdout)
                or fingerprints() != before):
            raise RuntimeError(f"Incorrect AOT launch ({action}, exit {result.returncode})")

    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            port = server.server_port
            launch("first", 301, port)
            launch("crash", 302)
            launch("retry", 301, port)
            launch("confirm", 302)
            launch("upgrade", 302, port)
        finally:
            server.shutdown()
    if transfers != ["/1", "/1", "/2", "/3"]:
        raise RuntimeError(f"Unexpected transfers {transfers}")
    launch("crash", 303)
    launch("damage", 302)
    launch("finish", 301)
    run(app, "codesign", "--verify", "--deep", "--strict", host)
    print(f"AOT OK: {(patches / '2').stat().st_size:,} bytes vs {code.stat().st_size:,} bundled bytes")
