# Building Getman

This is the full reference for building Getman from source — toolchain setup,
per-platform release builds, and troubleshooting. For a quick dev-run and the
contribution checklist, the [README "Running from source"](../README.md#running-from-source)
section is enough; come here when you need to produce distributable binaries
or set up a fresh machine.

> **TL;DR**
> ```sh
> fvm install                       # pull the pinned Flutter (first time)
> fvm flutter pub get               # fetch dependencies
> fvm flutter run -d macos          # dev run (or -d windows / -d linux / -d chrome)
> fvm flutter build macos --release # release binary for the current OS
> ```

---

## 1. Prerequisites

### Rust

Install a stable [Rust toolchain](https://rustup.rs/) with Cargo before running
desktop builds or tests. Use the MSVC target on Windows. For a universal
macOS build install both targets, including on Apple Silicon.

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin
```

The Dart build hook builds `native/getman_core` offline and bundles the dynamic
library. The crate has no third-party dependencies. Web builds use the checked-in
WebAssembly file. When changing Rust, regenerate and test it from the repo root.

```sh
rustup target add wasm32-unknown-unknown
cargo test --locked --manifest-path native/getman_core/Cargo.toml
cargo build --locked --manifest-path native/getman_core/Cargo.toml --release --target wasm32-unknown-unknown
cp native/getman_core/target/wasm32-unknown-unknown/release/getman_core.wasm web/processing/
node tool/performance/worker_test.mjs
```

### Flutter (via FVM)

Getman pins **Flutter `3.50.3`** in [`.fvmrc`](../.fvmrc). Use
[FVM](https://fvm.app) so your local toolchain matches CI exactly — a
different Flutter version can produce different output or fail codegen.

```sh
dart pub global activate fvm   # or: brew install fvm  (macOS)
fvm install                    # installs the pinned 3.50.3 into this repo
```

Every `flutter` / `dart` command below is prefixed with `fvm` so it runs
against the pinned SDK. (Plain `flutter ...` uses whatever is on your `PATH`
and is **not** supported here.)

Flutter 3.50 uses Dart 3.14. Getman's architecture checks and the three
Solid metrics run as native analyzer plugins. The legacy custom_lint runner
requires Analyzer 8, which cannot resolve alongside the Hive generator.
Run the fixture check from the repository root to verify each diagnostic
on the line immediately following its `// expect_lint:` marker.

### Platform toolchains

You can only build the binary for the OS you are currently on (see
[§4 Cross-compilation](#4-cross-compilation)). Install the toolchain for each
target you actually build:

| Target  | What you need |
|---------|---------------|
| **macOS**   | Full Xcode with Swift Package Manager and an accepted license. Run `xcodebuild -runFirstLaunch` after installing Xcode. |
| **Windows** | Visual Studio 2022 with the **"Desktop development with C++"** workload (MSVC toolchain, Windows 10/11 SDK, CMake). |
| **Linux**   | `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev` — on Debian/Ubuntu: `sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev`. |
| **Web**     | A Chromium-based browser for `-d chrome`. Nothing extra to build the bundle. |

Run `fvm flutter doctor` to confirm a target is fully set up — it lists
exactly what's missing per platform.

---

## 2. First-time setup

```sh
git clone https://github.com/thiagomiranda3/Getman
cd Getman
fvm install                # first time only
fvm flutter pub get
```

The editor is a local path dependency in
[`packages/re_editor`](../packages/re_editor/GETMAN.md). The checkout
already includes its MIT license and the mobile input fixes. No SDK or
package cache edits are needed.

### Code generation (Hive adapters)

The generated `*.g.dart` Hive adapters **are committed**, so a clean checkout
builds and runs with no codegen step. You only need to regenerate after
changing an `@HiveType` / `@HiveField` (see the typeId table in
[`CLAUDE.md`](../CLAUDE.md#3-domain-model-hive-typeids-are-load-bearing)):

```sh
fvm dart run build_runner build
```

---

## 3. Building

### Run in development

```sh
fvm flutter run -d macos       # macOS desktop
fvm flutter run -d windows     # Windows desktop
fvm flutter run -d linux       # Linux desktop
fvm flutter run -d chrome      # web (Chrome)
```

Use `fvm flutter devices` to list what's available on your machine.

### Release builds

Each command below builds an optimized release binary **for the OS you run it
on**. Output locations match what the release workflow packages.

Desktop builds use native QuickJS. Keep the Worker, WebAssembly module and
emscripten license scoped to web in `pubspec.yaml`. Both runtimes load
`assets/scripting/gm_bootstrap.js`.

#### macOS

Getman requires **macOS 12 (Monterey) or later**. All native plugins use
Swift Package Manager. Flutter generates the plugin package under
`macos/Flutter/ephemeral`. Keep the Runner configurations at macOS 12 or
later to match MediaKit. The first build needs access to GitHub Releases
for the libmpv frameworks. SwiftPM checks each archive against its manifest.

Until both plugins ship SwiftPM support on pub.dev, keep `media_kit_video`
and the `media_kit_libs_macos_video` override pinned to the same upstream
commit. When updating them, test a real macOS window with
`bash integration_test/run_macos.sh response_media`. This checks PDF page
rendering, audio playback progress and video frame delivery.

For the Intel slice with the macOS 27 SDK, the SwiftPM partial link of
`media_kit_video.o` loses the `FlutterTexture` protocol reference. The final
link emitted an ambiguous-target warning in `__objc_protorefs` and resolved
`ResizableTextureProtocol` to `FlutterAppLifecycleDelegate`. The Runner target
uses `macos/Flutter/link_media_kit_intel.py` to pass Xcode's original Swift
objects to Clang for this slice. The adapter leaves the package cache and
Xcode input lists untouched. When changing Xcode or MediaKit, verify both
architectures and the protocol target before retiring the adapter.

The Flutter embed phase declares the frameworks it writes as Xcode outputs.
Keep that list in sync with Dart native assets so incremental builds renew
the outer app signature when a nested framework changes.

```sh
fvm flutter build macos --release
```

- **Output:** `build/macos/Build/Products/Release/getman.app`
- Only the Runner target enables `COPY_PHASE_STRIP` and
  `DEPLOYMENT_POSTPROCESSING` in Release. Xcode strips debug symbols from
  eligible embedded binaries before signing. Keep these settings off the
  SwiftPM build targets to preserve the Intel link inputs described above.
- To reproduce the release workflow, run `bash tool/package_macos.sh v0.0.0-dev`
  after the universal build. It writes `getman-v0.0.0-dev-macos-arm64.dmg`
  and `getman-v0.0.0-dev-macos-x86_64.dmg` under `build/macos/installers/`.
  Each `ditto --arch` copy keeps the original signature for that architecture.
  The script checks all Mach-O files (including nested helpers), verifies the
  signatures and checks the ULMO (LZMA) disk images. Only transient
  `hdiutil` lock errors during creation or verification get two retries,
  after one and two seconds. A checksum error stops packaging immediately.
  The source app stays universal for local use and the Sparkle workflow.
- For a local ZIP archive that preserves symlinks, run
  ```sh
  ditto -c -k --sequesterRsrc --keepParent \
    build/macos/Build/Products/Release/getman.app getman-macos.zip
  ```
- On Xcode 27, universal builds use `macos/Flutter/getman_macos_assemble.sh`
  to verify each architecture separately with `lipo` during Flutter's prepare
  and assemble steps. Both checks must pass. No manual override is needed.
- For signing and distribution, see [§6](#6-signing--notarization).

#### Windows

```sh
fvm flutter build windows --release
```

- **Output:** `build\windows\x64\runner\Release\` — `getman.exe` plus its DLLs
  and a `data\` folder.
- **Distribute:** ship the **entire `Release\` folder** (the exe alone won't
  run). Zip it:
  ```powershell
  Compress-Archive -Path build\windows\x64\runner\Release\* -DestinationPath getman-windows.zip
  ```

#### Linux

```sh
fvm flutter build linux --release
```

- **Output:** `build/linux/x64/release/bundle/` — the `getman` executable plus
  `lib/` and `data/`.
- **Distribute:** archive the **whole `bundle/` directory**:
  ```sh
  tar -czf getman-linux.tar.gz -C build/linux/x64/release/bundle .
  ```
- Builds x86_64. For arm64 you need an arm64 Linux host.

#### Web

The JSONPath filter loads an offline worker only for larger responses.
After changing its Dart evaluator, protocol or SDK, regenerate the checked-in
script and verify both the asset and its integration.

```sh
mkdir -p .dart_tool/projection
fvm dart compile js -O2 --no-source-maps tool/performance/json_projection_worker.dart -o .dart_tool/projection/json_projection.js
cp .dart_tool/projection/json_projection.js web/processing/json_projection.js
node tool/performance/worker_test.mjs
fvm flutter test --platform chrome test/core/processing/projection_session_test.dart
```

```sh
fvm flutter build web --release --no-web-resources-cdn
node tool/performance/verify_web_bundle.mjs
```

- Serve the entire `build/web/` directory from a static HTTP host.
  Keep both CanvasKit variants, the generated Roboto fallback and its
  license. Flutter can include these scripts but still request them from a
  CDN unless `--no-web-resources-cdn` is set. This flag affects renderer
  startup and the default font. The build also bundles small [symbol
  fonts](architecture/theming.md#typography) for shortcut hints. Other
  characters may still need fallback fonts at runtime.
- For a sub-path deploy (e.g. GitHub Pages) pass
  `--base-href "/Getman/"`. See the README's
  [Web deploy](../README.md#web-deploy-github-pages) section.

The optional `node --test test/web/launch_test.cjs` checks the compiled
app with Node 22+, `playwright-core` and Chrome installed locally. It reads
the base path from the generated page. Run it after both root and subpath
builds. It intercepts HTTP locally, including simulated download failures.
The large-selection case uses a synthetic Copy event against a real Chrome
selection. It checks preview and expanded content, a word and switching
tabs without touching the host clipboard. Paste checks use both standard
and accessibility-enabled HTTP fields and local clipboard events.
The required bundle check above needs only Node and the compiled assets.

---

## 4. Cross-compilation

**You cannot build Windows or Linux binaries from macOS (or any other
cross-combination).** Flutter desktop builds are host-locked — the build needs
that OS's native toolchain (Xcode, MSVC, GTK). There is no `--target-os` flag.

To produce all platforms at once, **let CI do it**: push a `v*.*.*` tag and
the [release workflow](../.github/workflows/release.yml) builds macOS,
Windows, Linux, and web on their respective GitHub-hosted runners and attaches
the artifacts to a published GitHub Release. The full release procedure is in
the README's [Releasing](../README.md#releasing) section.

---

## 5. Verifying a build

Before opening a PR or cutting a release, the bar is:

```sh
fvm flutter analyze        # must report: No issues found!
fvm dart analyze --fatal-infos lib test integration_test
fvm dart run tool/check_lint_fixtures.dart
fvm dart run bloc_tools:bloc lint lib
fvm flutter test           # must be 100% green
```

> `analyze` alone can occasionally false-pass on generic-variance issues that
> the real compiler rejects. For changes that affect compilation, trust a real
> build — `fvm flutter test` (runs the CFE) or `fvm flutter build macos
> --debug` — over `analyze` alone.

---

## 6. Signing & notarization

Release binaries are currently **unsigned**:

- **macOS** — first launch shows "unidentified developer". Right-click the app
  → **Open** → confirm (or `xattr -dr com.apple.quarantine Getman.app`).
  Proper fix: an Apple Developer ID certificate + notarization.
- **Windows** — SmartScreen warns on first run. Click **More info → Run
  anyway**. Proper fix: an EV code-signing cert or Azure Trusted Signing.

These are deliberate omissions (certs cost money); they don't affect the build
itself.

---

## 7. Troubleshooting

| Symptom | Fix |
|---|---|
| `flutter` uses the wrong version | Prefix every command with `fvm`. Re-run `fvm install`; check `fvm list`. |
| `build_runner` "conflicting outputs" | `fvm dart run build_runner build`. |
| macOS package resolution fails | Check access to GitHub release assets and run `fvm flutter pub get`. If SwiftPM was disabled locally, run `fvm flutter config --enable-swift-package-manager` and rebuild. |
| macOS: "CommandLineTools" / no Xcode | Install full Xcode, `sudo xcode-select -s /Applications/Xcode.app`, `sudo xcodebuild -runFirstLaunch`. |
| Linux: `CMake … could not find` GTK/etc. | Install the apt deps in [§1](#platform-toolchains); re-run `fvm flutter doctor`. |
| Windows: "Unable to find suitable Visual Studio" | Install VS 2022 **Desktop development with C++** workload. |
| Stale build artifacts / weird errors | `fvm flutter clean && fvm flutter pub get`, then rebuild. |

When in doubt, `fvm flutter doctor -v` pinpoints what's missing for each
target.
