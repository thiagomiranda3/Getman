# Testing conventions — how bugs get past 94% coverage, and the rules that stop them

> Loaded on demand — see the routing table in CLAUDE.md. Read this BEFORE
> writing or reviewing any widget/bloc test. These rules exist because each
> one maps to a real shipped bug that the suite already "covered" — the test
> executed the buggy lines and passed anyway.

## Why coverage % does not protect you

Line coverage measures *execution*, not *assertion strength*. A test can run
100% of a widget's lines and assert 0% of its failure modes. The section-strip
desync (2026-08-18) had a dedicated passing test: it sampled the friendly
input (an adjacent tab jump) and asserted after `pumpAndSettle()` — which let
the stalled animation heal before the `expect` ran. Every rule below is a
scenario rule; none of them move the coverage number.

## Rule 1 — Assert the FIRST FRAME the user sees

After the state change under test, assert with `await tester.pump()` (one
frame), not `pumpAndSettle()`. Settling runs animations to completion and
un-mutes tickers — it *heals exactly the class of bug where the UI is wrong
until an animation lands*, which is what the user actually looks at.

- Use `.hitTestable()` on finders: a plain `find.byType` matches offstage and
  off-page-but-built widgets; hit-testable means "actually on stage".
- `pumpAndSettle()` belongs AFTER the assertions, to drain one-shot timers
  (theme status-reaction cues, snackbars) so the binding tears down clean.
- Exemplar: `test/features/tabs/presentation/widgets/`
  `request_section_offstage_sync_test.dart`.

## Rule 2 — Test the boundary classes of indexed UI, not one sample

For anything indexed (tab strips, `TabBarView`s, page views, reorderable
lists), one representative input is not coverage. The minimum set:

- a **non-adjacent** jump (SDK `TabBarView` warps adjacent and non-adjacent
  jumps through *different code paths* — non-adjacent temporarily swaps
  children in place);
- first ↔ last;
- a same-index no-op;
- for reorders: forward AND backward drags, and a drag whose indices cross a
  row the host doesn't know about (see the key-value editor's empty-key rows).

## Rule 3 — The offstage lifecycle gauntlet

Everything hosted inside `RequestView` lives in `TabContentStack`'s
keep-alive stack: up to `kMaxLiveTabViews` instances stay mounted inside
`Offstage(offstage: true)` + `TickerMode(enabled: false)`. Any widget whose
state can change while its request tab is inactive needs one test of shape:

1. mount on stage → 2. move offstage (`Offstage` + `TickerMode(false)`, same
wrappers as production) → 3. mutate the state it mirrors → 4. bring back on
stage → 5. **first-frame** assert (Rule 1).

Implementation corollary: **never call `.index =` / `animateTo()` /
`jumpToPage()` on a controller whose ticker may be muted.** A muted
`TabBarView` warp stalls mid-flight (non-adjacent: with children swapped) and
shows the wrong content when reactivated. The safe pattern is recreating the
controller at the new index (`request_config_section.dart`,
`unified_request_panel.dart`) — `TabBarView.didUpdateWidget` then jumps
synchronously with no animation machinery.

## Rule 4 — A test that locks in a limitation must cite why

A test titled "does not X" is a design decision wearing a test's clothes.
If the limitation is deliberate, the test body must point at the doc/issue
recording the decision; if there is no such record, treat the test as a
bug report, not a spec (`environment_resolver_test.dart` locked in
single-pass `{{var}}` resolution for months this way — no doc ever said
nested variables were unsupported, and the UI claimed they resolved).

## Rule 5 — `TextEditingController` listeners fire on selection-only changes

Clicking into a field or moving the caret notifies the controller with
UNCHANGED text. Any listener that does work on notification must guard with
a last-seen-text compare, or caret moves re-trigger it (two shipped bugs:
find-match reset to 1/N, tree-filter collapse overrides wiped).
`CodeFindPanel._onQueryChanged` is the reference implementation.

## Rule 6 — Bulk asserts need an adversarial pass, not more of themselves

Tests written alongside the implementation encode the author's model — the
bug lives outside that model by construction. For UI features, budget one
adversarial pass per feature that attacks lifecycle instead of confirming
intent: rapid switching, dispose-mid-async, state mutation while offstage,
resize, theme switch, ESC-dismissed dialogs. `integration_test/BACKLOG.md`
tracks the e2e side of this.

## CI checks

Analysis checks generated Dart files against the commit while the coverage
suite tests that same commit in a separate checkout. Both use the pinned SDK
and lockfile. The required `Analyze, Lint & Test` job verifies both results
and all seven checks for the same SHA. Only PRs carry failure tails and the
filtered coverage summary. Run `python3 -B -m unittest discover -s tool/ci`
to check the reporting and failure paths locally.

## Both keyboard conventions in the browser

Run both `json_code_editor_shortcuts*_test.dart` files when changing shortcuts.
The editor caches the platform at first use. Each suite gets its own VM
isolate or browser page and runs the same checks with a different platform.
Changing a debug override mid-suite can test one map twice. Spawning an
isolate from the test fails on the web. The checks include the underlying
editor bindings and physical key sequences against the app shortcut map.

## Full app boot in a browser

Run `main_screen_boot_test.dart` and its `code_clipboard_*_test.dart`
consumers with `fvm flutter test --platform chrome` as well as on the VM.
The pinned runner gives headless Chrome a temporary profile and serializes
the suites on each origin. Preserve both properties when changing runners.
Hive uses the box names as IndexedDB database names. A directory override
cannot isolate a second browser suite. The harness checks the settings,
storage and pending restore boxes before it registers teardown. A nonempty
profile must fail that check without running cleanup.

The native harness uses a fresh directory and a loopback HTTP server.
The browser replaces the transport under Dio. Keep the native socket test
on the VM and check the unavailable server action separately on Web.
Exercise browser paste and native menu behavior against the compiled
bundle in `test/web/launch_test.cjs`. The widget harness also checks which
text and selection the app publishes to the browser keyboard.

## Upload tests

Use a unique temporary directory for each test, registered for teardown
before writing any files. Keep recognizable basenames inside that directory.
Independent runs share the system temporary directory. On web, exercise
the file reader's unsupported-path result without touching that directory.

## Desktop integration isolation

Run through `integration_test/run_macos.sh`. The runner marks the window as
a test session before AppKit starts. The resize channel also detaches frame
autosaving when a single test runs directly. This keeps synthetic phone,
tablet and desktop sizes out of the user's saved window position.

The macOS integration and release measurement runners share a per-user
desktop lock across checkouts. They check the process list before and
after each session. A pre-existing Getman process blocks the launch.
Never use a matching process name to choose what to terminate.

`owned_process` starts an isolated session. Stop and verify its process
group even if the launcher has already exited. This covers normal return,
errors, timeouts, interrupt, hangup and termination. The integration
watchdog hosts the fixture on a loopback port for its own lifetime.
The release runners hold the lock outside the launch timer.

Flutter starts the macOS executable and later runs `open <bundle>` to
bring it forward. A late open can launch another copy through Launch
Services outside the owned group. Only the macOS test command adds
`integration_test/support/macos_test_bin` to PATH. Its `open` skips that
exact bundle. The test window already activates itself on its first
resize. Recheck these assumptions when changing the SDK or app name.
Run `python3 -B -m unittest discover -s integration_test/support` for
the process and fixture tests. They do not launch a graphical app.

`bootGetman` also installs `useTestProfilePaths` before initializing
services. The Hive directory override alone cannot intercept a media
preview's `getTemporaryDirectory()`. The native playback flow checks the
location and exact bytes of its temporary fixture, crosses the phone
breakpoints and returns to desktop, then switches to RAW and checks
that the file and its lock are gone.

`resizeWindow` allows live frames only while waiting for AppKit's
`setContentSize` call and restores the original policy in `finally`.
AppKit can wait for the new surface during that call. Waiting to pump
until it returns stalled each resize for about a second in the debug
runner. After MP4 playback the raster thread sometimes crashed while
growing back from 460 to 660 points. Keep the repeated dimensions in the
test. The underlying engine cause is unconfirmed.

Flows that read or write clipboard text must install `TestClipboard` before
booting Getman. It scopes the text to the current test, records writes and
forwards unrelated platform messages. Assert the displayed confirmation and
the exact text in memory. Never save or restore the user's clipboard.

## Workspace continuity and release measurements

`integration_test/flows/workspace_continuity_test.dart` checks repeated sends,
in-memory clipboard writes, tree searches, URL selections, focus and window
resizes on the static and animated themes. It runs under the workspace suite.
Its waits target mounted controls and responses, independent of animation.
Use the [separate release runner](../../tool/performance/README.md#interactive-desktop-sessions)
for timings, idle CPU and the two-hour session. Hosted CI tests the runner's
calculations against synthetic samples. Latency and idle CPU checks need a
foreground desktop. For the two-hour memory check, `--background-soak`
runs in its own off-screen process on the documented hardware. It drives
the Flutter tree explicitly and omits action latency and idle samples.
Only the test xcconfig defines `GETMAN_PERFORMANCE`.
