# Settings, history & auto-update

> Deep-dive for three smaller features: settings (the single app-wide record), history (read-only request log), and the GitHub-release auto-updater. Loaded on demand — see the routing table in CLAUDE.md. For "where is X" lookups use docs/CODEMAP.md. Every `SettingsModel` field is catalogued in docs/architecture/persistence-hive.md.

## Settings

- Settings are loaded synchronously at boot (`settingsBox.get('current')`) and injected as `initialSettings`. There is **no `LoadSettings` event** — do not add one unless you also change boot.
- Every `Update*` event both saves and emits in the handler — settings (and collections) persist immediately.
- `SettingsBloc` has one handler per `Update*` event and holds no cross-feature references (e.g. the response-history limits ride on the `SendRequest` event, computed at dispatch — see docs/architecture/tabs-and-panels.md).
- `settings_dialog.dart` hosts the five tabs in `settings_tabs.dart`, `settings_network_tab.dart` and `settings_shortcuts_tab.dart`. Each `SettingsNumberField` in `settings_controls.dart` tracks its own value and commits on focus loss, submission or dismissal. It restores the effective value even if clamping produces no state change. `network_settings_listener.dart` applies network changes to the live client.
- The SHORTCUTS tab and the Cmd/Ctrl+/ cheat-sheet dialog (`ShortcutsHelpDialog`, docs/architecture/app-shell.md) render from one shared `ShortcutReferenceTable` (`lib/core/ui/widgets/shortcut_reference_table.dart`) over `shortcutCatalog()` (`lib/core/navigation/shortcut_catalog.dart`) — the single source of truth for shortcut **labels** (title/description/key caps), so the two surfaces can never drift apart. The **bindings** themselves still live in `main.dart`'s `buildAppShortcuts`; adding a shortcut means updating both. `useMetaShortcuts` (also in `shortcut_catalog.dart`) is the one macOS-vs-everything-else predicate every platform-aware surface — including the E2 tooltip hints on SEND/save/beautify/env-selector/new-tab/new-panel — reads; never re-derive it from `Theme.of(context).platform`.

### Language and localization

**SETTINGS → GENERAL → LANGUAGE** dispatches `UpdateLanguageCode`. A null
preference (**System default**) keeps Flutter listening for changes to the
system language list. Both `StartupGate` and `MyApp` use `resolveLanguage` to
match the first supported language in preference order, regardless of region.
English is the fallback for an empty or unsupported list. A saved language
overrides that list until the user picks **System default** again.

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
body field dictionary. The UI flushes pending editor and collection saves
before the worker takes the snapshot. Local script approvals, Git bookmarks,
workspace and mTLS configuration stay out. Reconnect external files after
restoring. A verified restore can be cancelled until the next launch.

## History

The **Recent values** menu looks up up to eight distinct literal values on
demand for allowlisted query parameters and headers on the same endpoint.
It uses the existing history without a separate cache. Clearing history
therefore removes those suggestions.

All data-source mutations (send, delete, clear, undo) are serialized as complete
read/modify/write operations. A failed operation still reports its persistence
error, but the queue recovers and invalidates the signature index. Reads wait for
queued writes, so they never snapshot the intermediate delete-before-add state.

- History **appends** happen only inside `SendRequestUseCase`; since D3 (qol-wave-2) the UI also manages entries: `HistoryBloc` handles `DeleteHistoryEntry(id)` / `ClearHistory` (both optimistic emits — the debounced watch emission confirms) and `RestoreHistoryEntries(entries)` (the UNDO path — no optimistic emit; the repository's sentAt ordering places restored entries). The internal `HistoryUpdated` event still mirrors `watchHistory()` (subscribed on construction; the data source uses `Hive.Box.watch()`).
- Each record carries a `DateTime? sentAt` (`HiveField(18)`, stamped by `HistoryRepositoryImpl.addToHistory`, excluded from the dedup signature). Reads stable-sort newest-first by `sentAt` (legacy `null` entries last); the HISTORY tab groups rows via `groupHistoryByDay` (`lib/features/history/domain/logic/history_day_grouper.dart`) under TODAY / YESTERDAY / `'MON, JUL 20'` / EARLIER headers.
- **Dedup** in `HistoryLocalDataSourceImpl.addToHistory` is by request signature: `method + url + body` **plus the body-shape fields** `bodyType`, `graphqlVariables`, `bodyFilePath`, and `formFields` (so two GraphQL sends differing only in variables, or two different file uploads, are distinct history entries). Headers differences do not dedupe.
- **Trim** uses a `while` loop so lowering `historyLimit` actually shrinks the box.
- Ordering: the data source returns `box.values` in insertion order; the repository reverses so the UI gets newest-first.

## Auto-update (GitHub-release)

On startup (when `checkForUpdatesOnStartup` is `true`) one `releases/latest`
check via `GithubReleaseDataSource`; if a newer version is found, `UpdateDialog`
prompts Update now / Skip this version / Later. Logic lives in
`update_decision.dart` (`isNewerVersion` + `shouldPromptForUpdate`);
`UpdateController` (a `ChangeNotifier`) drives dialog state and is provided via
`ChangeNotifierProvider` above `MaterialApp`. A GENERAL-tab toggle + "CHECK FOR
UPDATES" button are in `UpdateSettingsSection`. Per-platform installers: `.dmg`
(macOS), Inno Setup `.exe` (Windows), `AppImage` (Linux).

UPDATE NOW is platform-split via `UpdateController.installsInApp` (set once by
the io gate at startup):

- **macOS** (`installsInApp == false`): opens the asset URL in the browser —
  an in-app download by the sandboxed, unsigned app carries a strict
  `com.apple.quarantine` flag that Gatekeeper reports as "damaged", and the
  sandbox can't clear it (the v1.4.1 fix; do not re-enable without
  signing/notarization). After `launchUrl` confirms the OS accepted the asset
  URL, Getman flushes tabs via `TabsBloc.close()` and exits. The browser exposes
  no signal for actual download progress; OS handoff is the shutdown trigger.
  Duplicate update commands are ignored during handoff/shutdown. A failed
  launch leaves tabs usable and permits retry. Opening the fallback release
  page when no asset is available keeps the app open. A disposed gate ignores
  a late handoff result. Both update flows share best-effort tab flush/quit.
- **Windows/Linux** (`installsInApp == true`): a `ConfirmDialog`
  ("CLOSE AND UPDATE?") warns that Getman will close; on confirm, `updat`
  downloads the installer to the user's Downloads folder behind the blocking
  `UpdateDownloadDialog`, then `finishInAppUpdate` runs **launch installer →
  flush tabs (`TabsBloc.close()`, cancels the 10 s debounce) → `exit(0)`**.
  Launch comes first deliberately: a failed launch must leave the app fully
  usable, and an early flush would have closed the TabsBloc. Linux gets a
  `chmod +x` before the AppImage starts. A failed download pops the dialog and
  snackbars; a failed launch surfaces the downloaded path. `updat`'s own
  `openOnDownload`/`closeOnInstall` stay **off** — its `closeOnInstall` calls
  `exit(0)` without flushing tabs. A 10-minute download-stall watchdog guards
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

### Isolated Flutter Update Kit pilot (macOS)

`python3 tool/update_pilot/run.py` exports the current Getman commit into a
temporary directory, checks out a pinned revision of
[flutter_update_kit](https://github.com/thiagomiranda3/flutter_update_kit)
and builds the native runner with a distinct bundle ID, sandbox and disposable
profile. Run from the dev checkout with FVM, Python 3.10+, Git and Xcode.
Swift Package Manager resolves Sparkle. The test opens a native window.
The pilot templates have a `.dart.in` suffix because their dependencies and
runner settings exist only in the disposable project. The normal build keeps
the existing UpdateGate, entitlements and dependency tree.

The default flow initializes Sparkle with automatic checks off. An in-memory
HTTP client serves manifests and modules signed with a fresh key. The
publisher compiles Getman's version comparison into an interpreted widget.
A compiled SubtlePress remains clickable through two replacements. The test
checks that the URL field keeps its element identity, a bad digest fails,
an incompatible module selects Sparkle, and an unconfirmed trial rolls back
when the updater is reopened offline.

Two optional checks can be combined.

- `--release` compiles the module in a separate publisher process, packages the
  test feed as assets and launches a release runner against those fixtures.
  It waits for a rendered frame before confirming the module and reopens
  the cached version with the client closed. The interpreter uses dynamic
  IconData and requires `--no-tree-shake-icons`. One universal macOS pilot
  measured 137.5 MB including fixtures, compared with 115.9 MB for the
  Sparkle-only build. Compare production artifacts before adopting it.
- `--delta` builds two complete app bundles with different startup code and
  increasing build numbers. It generates a local appcast, checks Ed25519
  signatures on both archives and the patch, applies the patch in temporary
  storage and compares reconstructed files and links against the full ZIP.
  Local ad hoc signatures can trigger a Sparkle identity warning. This test
  covers reconstruction only. It leaves verification of a Developer ID signed,
  notarized installation, permission prompts and relaunch to distribution tests.

No release is uploaded. No production signing material is required. The test
feed stays offline and uses the reserved `updates.invalid` hostname. Any future
rollout must include a trusted public key in the app, a reviewed module API
and ABI, a compatible release pipeline and a persistent fallback UI. Keep
native code changes on the full update path. An interpreted module cannot
replace arbitrary compiled Dart or native plugin code.
