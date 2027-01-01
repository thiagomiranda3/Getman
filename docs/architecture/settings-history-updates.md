# Settings, history & auto-update

> Deep-dive for three smaller features: settings (the single app-wide record), history (read-only request log), and the GitHub-release auto-updater. Loaded on demand — see the routing table in CLAUDE.md. For "where is X" lookups use docs/CODEMAP.md. Every `SettingsModel` field is catalogued in docs/architecture/persistence-hive.md.

## Settings

- Settings are loaded synchronously at boot (`settingsBox.get('current')`) and injected as `initialSettings`. There is **no `LoadSettings` event** — do not add one unless you also change boot.
- `SettingsBloc` emits changes immediately. It serializes writes of the full settings record. A newer edit supersedes a pending snapshot. Only the final result sets `saveFailed`. `flushPendingSaves` includes same-turn updates and retries the latest record. The recovery notice in Settings and the shell shares that path.
- `SettingsBloc` has one handler per `Update*` event and holds no cross-feature references (e.g. the response-history limits ride on the `SendRequest` event, computed at dispatch — see docs/architecture/tabs-and-panels.md).
- `settings_dialog.dart` hosts the five tabs in `settings_tabs.dart`, `settings_network_tab.dart` and `settings_shortcuts_tab.dart`. Each `SettingsNumberField` in `settings_controls.dart` tracks its own value and commits on focus loss, submission or dismissal. It restores the effective value even if clamping produces no state change. `network_settings_listener.dart` applies network changes to the live client.
- The SHORTCUTS tab and the Cmd/Ctrl+/ cheat-sheet dialog (`ShortcutsHelpDialog`, docs/architecture/app-shell.md) render from one shared `ShortcutReferenceTable` (`lib/core/ui/widgets/shortcut_reference_table.dart`) over `shortcutCatalog()` (`lib/core/navigation/shortcut_catalog.dart`) — the single source of truth for shortcut **labels** (title/description/key caps), so the two surfaces can never drift apart. The **bindings** themselves still live in `main.dart`'s `buildAppShortcuts`; adding a shortcut means updating both. `useMetaShortcuts` (also in `shortcut_catalog.dart`) is the one macOS-vs-everything-else predicate every platform-aware surface — including the E2 tooltip hints on SEND/save/beautify/env-selector/new-tab/new-panel — reads; never re-derive it from `Theme.of(context).platform`.

The Appearance pane renders a local example in `AppearancePreview` using
the current theme's method badge, status badge and code palette. It does
not send a request or access history. Fullscreen dialogs use the opaque
surface color to cover the workspace when the window shrinks.

### Restoring a macOS folder

`WorkspaceAccessResolved` applies the actual folder path and the current
bookmark together. An explicit `UpdateWorkspacePath` supersedes a late
resolution, even for the same folder. A move can leave the bookmark
unchanged. A refresh can leave the path unchanged. The live settings record
owns both values so the next preference edit and Retry use the same pair.
If resolution fails, retain the stored location for reconnection in
Settings. The session flag `workspaceAccessFailed` is never persisted.

`workspaceChangePending` also lives only in the session. Disconnect
drops the active path at once. Replacing an existing path or grant
also sets this flag, even if the directory name stays the same.
Resolving the original bookmark at startup is a separate case.
A save checkpoint clears the flag after the latest queued snapshot
succeeds. Until then the library protects local changes in case the
old path reappears on restart.

### Language and localization

**SETTINGS → GENERAL → LANGUAGE** dispatches `UpdateLanguageCode`. A null
preference (**System default**) keeps Flutter listening for changes to the
system language list. Both `StartupGate` and `MyApp` use `resolveLanguage` to
match the first supported language in preference order, regardless of region.
English is the fallback for an empty or unsupported list. A saved language
overrides that list until the user picks **System default** again.

The automatic panel name uses the same locale resolution. DI reads the
current settings and platform locales when the name is needed, so a
running session can follow a language change. Never translate an existing
name while restoring a workspace.

Use `context.l10n` from `package:getman/l10n/l10n.dart` for UI text. Capture
the strings before asynchronous work that can outlive the widget. Keep stable
IDs, user content, protocol values, script source, and stored data independent
of translated labels. Use named ICU placeholders and plural messages for
dynamic copy. The catalog is generated with ICU escaping enabled, so double
literal apostrophes and quote literal braces as in `extractVar`.

To add a language, copy `lib/l10n/app_en.arb` to `app_<code>.arb`, set
`@@locale` to the language code and `languageName` to its native name, then
translate every message. Preserve message keys and placeholder names. Run
`fvm flutter gen-l10n` and `fvm flutter test test/l10n`. Flutter also runs
generation on `fvm flutter pub get`. The picker reads the generated supported
locales, so no Dart registration is needed. For the native macOS menu, add a
`<code>.lproj/MainMenu.strings` variant to the MainMenu group in Xcode and
declare the language in `CFBundleLocalizations`. AppKit loads that menu in
the system language at launch.

## Workspace backup

**SETTINGS → WORKSPACE → Workspace backup** exports portable settings,
collections, environments, history, open panels and tabs, cookies and the
body field dictionary. The UI flushes pending editor, collection, settings,
environment, snippet and tab group saves before the worker takes the
snapshot. Recheck group and snippet edits that arrived while another
save was pending. Local script approvals, Git bookmarks,
workspace and mTLS configuration stay out. Reconnect external files after
restoring. A verified restore can be cancelled until the next launch.

`BackupSettingsTile` scopes pending work to the current backup repository.
A weak table shares presentation flags across Settings routes. Never cache
the file, password, route or operation there. Acquire the busy state
synchronously and reject callbacks from an earlier visit or state. The
repository owns the scheduled restore. A cancellation error must leave
the consequence and retry action visible even after reopening Settings.
When the user asks to cancel, replace the restart hint while the operation
runs. Only a cleared `restorePending` confirms cancellation. Expose this
state to `ExitFlushGuard`, including after the Settings route is gone.
The updater can retry once the old restore is no longer scheduled.

## History

`HistoryListSession` holds a reading position for the complete history
and another for the active query. A position consists of IDs and measured
coordinates for visible entries only. Never store request bodies in the
drawer session. Keep the filtered rows in the mounted History widget while
the source list, stream status, query, current day and language agree.

`history_position.dart` uses a variable-height sliver because long status
messages, translated dates and local clocks can wrap. Reattach rows by
entry ID. A change to the off-screen prefix shifts the sliver and the
viewport together before paint. When the original entry is gone, keep a
visible neighbour. Return to the top when none survive. The top itself
always follows new entries. Test clicks, focus and the first frame after
each change in `history_position_test.dart`.

The **Recent values** menu looks up up to eight distinct literal values on
demand for allowlisted query parameters and headers on the same endpoint.
It uses the existing history without a separate cache. Clearing history
therefore removes those suggestions.

History capture follows the live settings record even when a preferences
write is pending or failed. DI passes a session reader into
`SendRequestUseCase`. Snapshot the capture flags before script trust checks,
then intersect them with the choices at recording time. Switching capture
on mid-send only affects future sends. Switching it off suppresses all
response fields, including any copied from an older history request. Keep
the global request count limit from the time of the write. A late reply
must not trim other rows against a lower limit that is no longer in effect.

`SAVE LARGE RESPONSES IN HISTORY` also governs side-menu captures. With
that option off, bodies over 524,288 code units or with media bytes use
the omitted-body placeholder. Keep HTTP metadata only when capture itself is
enabled. The absolute persistence cap still applies. For the separate tab
timeline see [Response time-travel](tabs-and-panels.md#response-time-travel).

Recording joins the storage owner's FIFO before the response is published.
`SendRequestUseCase._append` observes completion separately. An exception
cannot turn a completed POST into a transport error. A write or trim might
have committed, so the failure callback raises a single dismissible
`HistoryWriteFailed` notice in the sidebar. Do not log request details,
repeat the operation or offer the HTTP Send action as recovery. A watch
failure has priority while the list needs a refresh. Recovering the watch
leaves a pending write warning in place.

The sidebar, palette, Universal search and MCP resolve the latest entry
by ID when selected.
`AddTab.fromHistory` gives the copy an independent config ID, drops the
capture fields from its request and keeps a [session preview](tabs-and-panels.md#response-time-travel)
in memory. An entry with no saved response stays empty. A recorded local
failure uses the same localized failure code as a new send.

All data-source mutations (send, delete, clear, undo) are serialized as complete
read/modify/write operations. A failed operation still reports its persistence
error, but the queue recovers and invalidates the signature index. Reads wait for
queued writes and observe a complete mutation.

Closing the drawer releases its rows and controllers. `SideMenuSession`
keeps the History query, selection and pixel offset for the lifetime of
the workspace. Undo and Retry stay on the owning route's messenger when
the drawer opens or closes. Modal confirmations have priority.

- `HistoryList` filters the newest-first snapshot via `filterHistory`. Each term must match the URL, method or status. Display timestamps use local time and the platform clock preference. The bulk undo snapshot is taken when confirming so it includes entries received while the dialog was open.
- `HistoryBloc` overlays pending deletion IDs on its newest snapshot. The
  clear action captures the IDs at confirmation. The data source removes
  only those entries. On failure, the BLoC releases that overlay. New
  requests and other successful removals survive. `HistoryChange.completion`
  delivers the result to the initiating UI. Show Undo after a successful
  removal. A failed restore retains the entries for an explicit retry.
- The watch revision invalidates superseded reads. A read error or closed
  stream leaves the last list and filter visible. `RetryHistory` replaces
  the subscription and reloads. Use localized messages for all failures.
- Each record carries a `DateTime? sentAt` (`HiveField(18)`, stamped by `HistoryRepositoryImpl.addToHistory`, excluded from the dedup signature). Reads stable-sort newest-first by `sentAt` (legacy `null` entries last); the HISTORY tab groups rows via `groupHistoryByDay` (`lib/features/history/domain/logic/history_day_grouper.dart`) under TODAY / YESTERDAY / `'MON, JUL 20'` / EARLIER headers.
- The signature includes method, URL, body, body type, GraphQL variables,
  file path, form fields and scripts. Header-only differences reuse a row.
  A repeat send puts a fresh record at the same key in one write. Keep the
  older result if that write fails. A failure during a subsequent trim may
  leave the new result in place.
- An ordered set tracks logical send order once it diverges from box order.
  Rebuild it from timestamps after a restore or reopening, with box order as
  the tie-breaker for equal timestamps. Read in reverse logical order before
  the stable timestamp sort. On the next send, remove all surplus keys in
  one batch, including after a large reduction of the history limit.

## Auto-update (GitHub-release)

In compatibility builds, when `checkForUpdatesOnStartup` is enabled, `GithubReleaseDataSource`
queries the GitHub REST API. On failure, `GithubPublicRelease` reads the public
`releases/latest` redirect, checks the platform asset with HEAD and extracts
the matching notes from the tagged CHANGELOG.md. If both sources fail, the
gate retries once after five minutes. Manual checks share an in-flight check
or supersede a scheduled retry. They use both sources and surface a final error.
Optional startup offers set `UpdateController.backgroundVersion`, visible
as a dot on Settings and a version line in General. This never grants install
consent. A manual check clears the dot and requests a fresh result.
`ManualUpdateCheck` tracks the latest initiating Settings view. Closing or
covering it, switching sections or leaving the app withdraws the prompt.
Keep an active text edit in front as well. Success without an update and
check errors stay beside the button while the view is current. An optional
offer after departure sets the dot. A required signed offer still opens
`UpdateDialog` and needs consent before installation. A repeated
manual check gives updat a frame to observe its checking state, so an
immediate response with the same status still reaches its callback.
Version eligibility lives in
`update_decision.dart` (`isNewerVersion` + `shouldPromptForUpdate`);
`UpdateController` (a `ChangeNotifier`) drives dialog state and is provided via
`ChangeNotifierProvider` above `MaterialApp`. A GENERAL-tab toggle + "CHECK FOR
UPDATES" button are in `UpdateSettingsSection`. Per-platform installers: `.dmg`
(macOS), Inno Setup `.exe` (Windows), `AppImage` (Linux).

UPDATE NOW is platform-split via `UpdateController.installsInApp` (set once by
the io gate at startup):

- **Compatibility macOS builds** (`installsInApp == false`) chooses the DMG using `Abi.current()`
  in `update_gate_io.dart`. Apple Silicon uses `-macos-arm64.dmg`. Intel
  and Intel processes under Rosetta use `-macos-x86_64.dmg`. If the matching
  file is absent, the release page opens and the app stays running. Older
  universal clients always request the arm64 filename, so Intel users must
  download the Intel installer manually for the first upgrade.
  Getman opens the asset URL in the browser —
  an in-app download by the sandboxed, unsigned app carries a strict
  `com.apple.quarantine` flag that Gatekeeper reports as "damaged", and the
  sandbox cannot clear it. Stable releases instead delegate installation to
  Sparkle, which verifies the publisher signature before installation. After `launchUrl` confirms the OS accepted the asset
  URL, Getman calls `ExitFlushGuard.beforeUpdate`. A failed save keeps the
  editor open. The browser supplies no signal for download completion. A
  successful handoff and save allow exit. Repeated commands are ignored during
  handoff. A disposed gate ignores late results.
- **Windows/Linux compatibility updater** (`installsInApp == true`) asks for
  confirmation, then downloads the installer through `updat` while
  `UpdateDownloadDialog` blocks edits. `finishInAppUpdate` drains pending
  workspace changes before launching the installer. Only a confirmed save
  and successful launch permit exit. The blocs remain usable after failure.
  Linux grants execute permission before starting the AppImage. A failed
  launch surfaces the downloaded path. Keep `openOnDownload` and
  `closeOnInstall` off so the updater cannot bypass Getman's exit guard.
  A 10-minute download-stall watchdog guards
  `updat`'s single unbounded `http.get`: on fire the dialog closes and a
  snackbar explains the timeout, with the app staying open.

### Web-safety gate

The platform gate keeps web builds clean via a conditional export:

- `update_gate.dart` — conditional export.
- `update_gate_io.dart` — native only; the **sole importer of `updat` and
  `package_info_plus`**, and one of the io-gated `*_io.dart` importers of
  `dart:io`/`path_provider` (the latter for `getDownloadsDirectory` in the
  in-app download flow; the response media viewers' `*_io.dart` files also
  import it).
- `update_gate_stub.dart` — web no-op.

This split is machine-enforced by the `platform_io_outside_io_files` custom lint (imports of `dart:io`/`updat`/`package_info_plus`/`path_provider` are forbidden outside `*_io.dart` files).

### Auto-update fields on SettingsModel

`checkForUpdatesOnStartup` at `HiveField(25)` (default `true`) and `skippedUpdateVersion` at `HiveField(26)` (nullable; set when the user picks "Skip this version" — never cleared, so a still-newer release re-prompts because `shouldPromptForUpdate` suppresses only the exact skipped version). See docs/architecture/persistence-hive.md for the full field ledger.

### Signed Windows and Linux updates

The stable and numbered beta x64 workflows require Ed25519 signatures for
both Windows and Linux. The first trusted installation must include the
public key. Earlier versions cannot authenticate the initial transition.
The stable macOS Sparkle flow and compatibility browser flow remain
separate. Never reuse installer keys for portable bundles or Sparkle.

1. `tool/update_pilot/release_policy.py` classifies version labels before
   building. Stable releases require a tag such as `v1.15.0` on a commit
   reachable from `origin/master`. The repository variable
   `GETMAN_UPDATE_PUBLIC_KEY` must match the reviewed public key in source.
   The workflow derives `GETMAN_SIGN_DESKTOP_UPDATES` directly. It never
   defaults a stable build to the compatibility updater. Prerelease tags
   are explicitly published as prereleases.
2. Run `release.yml` manually with a stable label to rehearse. The binaries
   contain only public inputs. The `desktop-rehearsal` job generates an
   ephemeral signing key in memory, verifies both manifests and checks the
   exact installer bytes. It never publishes or uploads rehearsal signatures.
3. Review the target commit, release workflow and dependencies before
   pushing a tag. Creating the version tag authorizes publication. Two
   active tag rulesets cover `refs/tags/v*.*.*`. Only the repository
   owner can create one. A separate rule blocks changes and deletion
   without a bypass. These rules also cover older matching tags.
   The `desktop-signing` environment accepts only matching tags and has
   no required reviewer. Never tag an older revision that predates these
   safeguards. A tag runs the workflow stored at its own commit.

   Before any build, `release_ci.py` checks the protected tag, original
   actor, rerun actor, repository, checkout and ancestry. It requires
   successful `push` runs on `master` for that same commit in `ci.yml`
   and `scripting-native.yml`, including all seven required jobs. Results
   from PRs, forks or another SHA cannot satisfy the check. Manual runs
   from `master` exercise this CI lookup with no publishing privileges.
   Other branch rehearsals skip the lookup and use disposable keys.

   The check waits up to 45 minutes for missing or pending CI. If a run
   failed for a transient reason, rerun that exact master check and then
   rerun the failed release as the owner. If a code change is needed, merge
   it and choose a new version. Never move a published tag. When renaming
   required jobs or transferring ownership, update the checks and tag
   rules before creating another release.
4. Only the signing step receives the environment secret
   `GETMAN_UPDATE_SIGNING_SEED` (canonical base64 of a 32-byte seed).
   The read-only job compiles the locked signer before supplying the seed
   on stdin. The separate publication job verifies SHA-256 checksums, the
   tag target and exact asset names. Only that job has `contents: write`.
   A failed CI check or missing signature blocks the stable release.
5. A separate read-only job verifies the tag commit, draft and prerelease
   flags and the exact public asset list. It downloads all expected files
   and compares each SHA-256 digest with the CI artifact. If this job fails,
   the release may already be visible. Inspect it before retrying or
   withdrawing it. This job never edits or deletes releases.

Tags such as `v1.15.0-beta.2` require the same owner, CI and ancestry checks.
The beta builds embed the full version in `GETMAN_UPDATE_BETA` because native
version APIs can omit the suffix. They use `beta-{target}.json` and a separate
`updates/beta/{target}` directory. Changing channels requires an explicit
installation. Other preview labels retain the compatibility flow and are
published only as prereleases.

The download dialog uses assembled bytes for progress and response body bytes
for average speed. Remaining time assumes all remaining bytes need a download.
Savings are shown only after verification and include cache reuse. The UI
maps verification, connection, disk, write and lock errors to localized
messages without showing paths, exceptions or URLs.

For recovery, retain a protected copy of the original seed outside the
repository. Restore it only into the protected environment after checking
its rules and the matching public key. Never paste it into tickets, logs,
workflow inputs, command arguments, repository variables or build defines.
For a planned key change ship a trusted transition build first. If compromise
is suspected, freeze signing, revoke access, and deliver new trust through
an independently verified installation. Simply changing the repository
variable cannot rotate trust in installed clients.

`tool/update_pilot/desktop_config.dart` emits only public Flutter defines.
The optional `GETMAN_UPDATE_WINDOWS_CERTIFICATE` pins a 40-digit hex
Authenticode thumbprint. Enable it only after adding native signing between
Inno Setup and the certificate check. Both the workflow and the client
reject a mismatch. Without a certificate pin the signed manifest still
authenticates installer bytes. Windows elevation remains under OS control.

The workflow stamps the tag version and uses `GITHUB_RUN_ID` as the minimum
sequence for the build and the publication sequence for both manifests.
Always use a fresh, higher run ID for a new release. Never change published
bytes under an existing sequence. `sign_desktop.dart` checks the public key,
signs the changelog and the two final installers with FastCDC block maps
bounded to the manifest limit, then verifies both before publication.
The stable artifacts for version X.Y.Z follow these names.

| Signed manifest | Installer |
| --- | --- |
| `stable-windows-x64.json` | `getman-X.Y.Z-windows-x64-setup.exe` |
| `stable-linux-x64.json` | `getman-vX.Y.Z-linux-x86_64.AppImage` |

`DesktopUpdate` binds the ABI, GitHub repository, channel, application ID,
asset names and public key locally. The `SignedUpdateGate` owns the signed
session exclusively. Failures never fall through to unsigned discovery.
Startup preferences, one delayed retry, manual checks and version skips
apply. A required release suppresses Skip while preserving explicit consent.
The app stores verified downloads in application support under
`updates/stable/<target>`, with exclusive ownership, 64 MiB reserve and
128 MiB cache. Linux needs a writable installed AppImage and uses its bytes
for differential reuse. After download, `ExitFlushGuard.beforeUpdate` drains
tabs, collections, workspace and storage. The kit rechecks eligibility and
the exact approved release before launch. On failure the app stays open.

Run `fvm flutter test test/features/updates` for publisher-to-client fixtures,
tampering, revocation after staging, consent, progress and storage failures.
Use a disposable installation for actual native installation tests.

### Offline portable Getman

This separate Windows/Linux x64 build uses the kit's compiled launcher.
It disables the in-app updater. It must run from a trusted, user-writable
installation outside shared folders. It uses its own Hive profile. External
workspace mirrors and other files outside that profile are **not** reverted.

1. On the target OS run `python3 tool/update_pilot/portable.py 1.14.0 OUT`
   with a fresh output path, FVM, and the normal desktop build prerequisites.
   This builds Getman with `GETMAN_PORTABLE=true` and compiles the launcher
   from the locked kit package.
2. On Windows sign `GetmanLauncher.exe` and `versions/1.14.0/getman.exe`
   with the trusted certificate and set `GETMAN_UPDATE_WINDOWS_CERTIFICATE`.
3. Pipe the portable signing seed as base64 from a secure provider to
   `fvm dart run tool/update_pilot/seal_portable.dart OUT 1.14.0 PUBLIC_KEY`.
   Use the corresponding base64 public key in the command. Distribute the
   complete sealed tree via a trusted channel, preserving file modes and
   the empty `data/original` directory. Launch `GetmanLauncher[.exe]`.
4. For an upgrade, prepare and seal a separate tree with a higher version
   and the same trust settings. Stop Getman. From the installed directory run
   `./GetmanLauncher --stage /outside/versions/1.15.0 1.15.0 SIGNATURE`
   (Windows uses `.\GetmanLauncher.exe`). Use the new `signature` value,
   keeping the installed launcher, `portable.json` and data in place.
5. Start the installed launcher. The supervisor verifies the staged tree and
   tries it with a private snapshot. Getman reports readiness after unlocking,
   loading collections and the active tab, and rendering the editor. Unlock
   within 45 seconds. A failed startup or early crash can select the previous
   installation with its original profile. A successful trial has a ten-second
   probation or a clean exit. For recovery errors preserve the entire tree,
   including journal and profile snapshots, before attempting repair.

### Native update rehearsal

Dispatch `release.yml` manually with label `v1.15.0` to install the actual
candidate on disposable hosted Windows and Linux runners. Each job checks
the SHA-256 of the public 1.14.0 installer against a pinned digest, then
uses a disposable key, a local signed feed and the kit's native handoff.
Windows runs Inno Setup silently over the first installation and compares
the installed bundle. Linux checks the replaced AppImage and extracted
AOT image. This does not test consent dialogs or production credentials.

Dispatch `scripting-native.yml` with `desktop_updates=true` on a trusted
branch. Windows and Linux build the previous portable integration from
`96e48575` and the current candidate independently. The smoke test requires
distinct AOT images, rejects a mismatched signature and checks the new
payload, profile snapshot, Hive data and confirmation from the actual editor.
The hosted Windows runner trusts only the disposable public certificate
after deleting its private key and removes the certificate after the test.

### Stable macOS updates

Starting with 1.38.1, the stable release workflow runs
`tool/update_pilot/macos_release.py configure stable` before compilation.
The committed public key is specific to Sparkle. The private key is stored
in the login Keychain under account `br.com.tommiranda.getman.sparkle` and in
the `desktop-signing` GitHub environment secret `GETMAN_SPARKLE_PRIVATE_KEY`.
It never enters the app.
The release build receives `GETMAN_SPARKLE=true`, a signed HTTPS appcast,
verification before extraction and the two sandbox installer services.
Automatic downloads default to off. Sparkle owns the install decision and
Getman's exit guard persists pending edits before termination.

The publisher checks the application identity, version, architectures,
code signature and sandbox permissions. It packages a universal ZIP and
compares the extracted archive against the build before signing. Sparkle's
own tools sign and verify the archive and appcast. A missing key, mismatched
archive or failed verification stops publication. The release exposes
`appcast.xml` and `getman-vVERSION-macos-universal.zip` alongside both DMGs.
`verify_assets.py` downloads every published file and compares it to CI.
Beta and preview releases keep browser delivery and never enter the stable
appcast. Manual workflow runs produce a configured archive without publishing
an appcast or accessing the production key.

A user must install the first enabled version once. The updater does not
change global Gatekeeper settings or disable the sandbox. The native pilot
verified an ad-hoc signed update from build 203 to 204, installation on quit,
normal LaunchServices opening and recovery of the edited tab. This local
launch result does not mean Apple has approved the distribution.

Reproduce the lifecycle with `python3 tool/update_pilot/run.py --native-quit`.
To publish locally, prepare the stable configuration, build with
`--dart-define-from-file=build/macos-update/defines.json`, then run
`macos_release.py package vVERSION` and `macos_release.py sign vVERSION --keychain`.
Only the publisher needs the private key. Normal application updates use
the embedded public key and never access the developer's Keychain account.

### Opt-in Sparkle distribution (macOS)

Getman pins flutter_update_kit 0.3.0-dev.4 from pub.dev in pubspec.yaml.
The lockfile records the archive digest. The package includes the SwiftPM plugin.
This separate configuration supports a different publisher feed. Stable
releases use the pinned Getman feed described above.
To prepare a **separate** build from the committed source on a distribution
Mac, run the following with the public key of the appcast signer.

```sh
python3 tool/update_pilot/distribution.py /path/to/fresh-directory \
  https://updates.example.org/getman/appcast.xml "$SPARKLE_PUBLIC_KEY" --build 205
```

Use the next increasing build number. The script configures the sandbox
services, feed and signature checks in the exported tree. It builds with
`--dart-define=GETMAN_SPARKLE=true`. Do not set this flag on an unconfigured
runner. Never include a signing seed in a build. The startup toggle controls
background checks. Manual checks share a pending startup and verify the
origin before calling `MacUpdates.check`. Once submitted, the interactive
check belongs to Sparkle. Getman cannot recall its native UI.
The native updater handles
installation on quit and Getman's existing ExitFlushGuard handles shutdown
persistence. No second check goes to the ordinary GitHub feed.

This produces a build for signing. Sign with Developer ID and notarize before
distribution. The kit's tool/pack_macos.py takes two approved application
bundles and generates a signed feed, archives and a verified differential.
The two-slot supervisor described below needs its own launcher and versioned
install directories. An in-place Sparkle installation does not use that launcher.

### Isolated Flutter Update Kit pilot (macOS)

`python3 tool/update_pilot/run.py` exports the current Getman commit into a
temporary directory, resolves the locked version of
[flutter_update_kit](https://pub.dev/packages/flutter_update_kit)
and builds the native runner with a distinct bundle ID, sandbox and disposable
profile. Run from the dev checkout with FVM, Python 3.10+, Git and Xcode.
Swift Package Manager resolves Sparkle. The test opens a native window.
The pilot templates have a `.dart.in` suffix because their dependencies and
runner settings exist only in the disposable project. The pilot copies the
locked publisher tools to a temporary directory to keep the cache read-only. Use
`--local-kit ../flutter_update_kit` to test a trusted local commit without
changing the production dependency. The runner prints the hosted version or
the local commit it tests.
Only committed changes enter the disposable checkouts. The post-readiness
crash probe exits after mounting Getman and reporting a healthy frame.

For the independent AOT experiment run
`python3 tool/update_pilot/run.py --aot`.
This mode uses the experimental Swift runner API in the pinned package.
It skips the module and Sparkle flows. The temporary runner embeds a fresh
AOT public key and calls `MacAOT.start()` before creating its first engine.
All three release builds keep native build 301. Only the disposable
`isNewerVersion` parser changes. The harness identifies the executing
revision by which version prefixes it accepts (none, lowercase v, or
both cases). The kit compares the release bundles and signs code-only
patches relative to the first build. A loopback server serves the patches.
Only the original executable runs. The pilot verifies the installed runner,
FlutterMacOS and App hashes on every launch and checks the host signature
at the end.

The first launch edits and flushes a tab. The probe rejects a bad signature
and a damaged payload before accepting a trial. Revision 302 exits before
confirming. The next process must open 301, reject the consumed sequence
and stage the retry. After 302 confirms, a failed 303 trial must return to
302 offline. Finally the probe damages the confirmed slot and checks
recovery to the bundled 301. Every healthy restart must recover the edited
URL. Only the isolated pilot registers this loader. Keep the production
runner and its installed data separate until distribution signing, library
validation and recovery with real migrations have been tested.

The default flow initializes Sparkle with automatic checks off. An in-memory
HTTP client serves manifests and modules signed with a fresh key. The
publisher compiles Getman's version comparison into an interpreted widget.
A compiled SubtlePress remains clickable through two replacements. The test
checks that the URL field keeps its element identity, a bad digest fails,
an incompatible module selects Sparkle, and an unconfirmed trial rolls back
when the updater is reopened offline. A separate worker prepares a signed
screen description. Its host button dismisses the screen. The URL element,
TabsBloc identity and active tab ID must all survive.

The following flags exercise different parts of the update cycle. Choose
one native mode per invocation. All three modes replace only the app in
the temporary test host directory.

- `--native` builds two Getman release bundles, 203 and 204, with a unique
  pilot ID and a private profile. Each build compiles a different Dart
  revision. App.framework must change while FlutterMacOS stays byte-identical.
  The real UpdateGate initiates the background check. A loopback server provides a signed beta
  appcast, ZIP and differential update. The old process waits for Sparkle's
  `readyOnQuit`, edits the active tab through TabsBloc and calls
  `MacUpdates.quitAndInstall`. Its callback flushes the pending tab write
  and storage isolate while the ten-second debounce is still pending.
  Sparkle installs the delta and restarts the bundle. Build 204 must read
  the edited URL from the same profile. The server checks the lifecycle
  sequence and verifies that the ZIP was never requested. All native modes
  also reconstruct the target offline and compare all files and symlinks.
  The independent launcher then seals two extracted app directories with
  a disposable key. It exercises early exit, timeout, successful activation,
  repeat launch after rejection and an invalid candidate signature. Each
  child reports health after mounting Getman and opening the tab store.
  Recovery switches the entire app directory. It cannot undo data migrations.
- `--native-quit` opens the disposable bundle through Launch Services,
  waits until the update is ready, edits the active tab, and requests
  a normal cancellable exit through ExitFlushGuard. After installation
  without automatic relaunch, it opens the same path through Launch Services
  again and requires build 204 to report the restored edit.
  Before each open it verifies the bundle signature, reports whether the
  bundle has a quarantine attribute and runs `spctl` and, when available,
  `syspolicy_check distribution`. A signature integrity failure stops the
  test. The two policy results are separate diagnostics because local ad hoc
  builds can launch even when distribution checks fail. This test leaves
  quarantine and system security settings untouched.
- `--native-fallback` runs the same test but serves a 404 for the delta.
  The full ZIP must be requested, and the new app must still restore the tab.
- `--release` compiles two widget versions and one pure Dart decision module
  in a separate publisher. The first AOT process confirms 1.14 after rendering
  and exits with 1.15 still on trial. The second must recover 1.14 and run
  the previously signed version comparison in a worker isolate without a
  single request. In the universal macOS pilot, the logic payload measured
  37,126 bytes and each widget payload measured 767,480 bytes. The interpreter
  requires `--no-tree-shake-icons` for dynamic IconData. The release with
  fixtures measured 138.4 MB compared with 115.9 MB for the native pilot.
- `--delta` builds two complete app bundles with different startup code and
  increasing build numbers. It verifies both archives and the delta, applies
  the patch in temporary storage and compares files and links to the full ZIP.

All native modes verify the signed feed, pinned public key, archive signatures
and reconstructed bundle before installation. A successful local launch alone
cannot establish that a browser download will open without a security prompt.
For that check, use a clean test Mac or VM, install the first DMG through the
normal browser and Finder flow, then update via the signed HTTPS feed. Record
any prompts separately for first launch and the next launch after the update.

No releases are uploaded. The module tests use the reserved `updates.invalid`
hostname and local fixtures. The native test enables the loopback exception
only in the disposable app, with mandatory signed feeds, bundle ID checks,
verification before extraction and no expiration fallback. Keep this flag
out of distribution builds. Use HTTPS and separate public keys for Sparkle
and modules in production. Local ad hoc signatures can trigger Sparkle's
identity warning. Production validation still needs a signed, notarized app
and testing of installation permissions in the actual distribution location.

Only expose a reviewed, versioned module API. A Dart logic worker accepts
JSON data and has an execution deadline. Interpreted widgets still execute
on the UI isolate. Keep an embedded fallback. Changes to compiled code beyond
the module API or to native plugins require the full update path.
