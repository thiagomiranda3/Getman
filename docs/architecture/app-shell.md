# App shell — boot, DI, providers, shortcuts, error model

> Deep-dive for the app shell (boot sequence, dependency injection, provider wiring, global keyboard shortcuts, and the error model). Loaded on demand — see the routing table in CLAUDE.md. For "where is X" lookups use docs/CODEMAP.md.

## Boot sequence (`main.dart` + `injection_container.dart`)

1. `WidgetsFlutterBinding.ensureInitialized()`.
2. `di.initSettings()` initializes Hive/adapters and opens **only settings**. The saved language preference, theme, dark mode and compact mode are available before `runApp`, so there is no default-theme flash.
3. `StartupGate` paints a themed loading window. On mount, `di.initServices(settings)` starts the persistent native storage isolate alongside the themed first frame. That owner opens the boot stores, starts tab and panel restoration alongside provider setup, and opens the request journal and script trust stores on demand. It migrates legacy keys and performs repository mapping and serialization. DI receives domain snapshots for environments, cookies and learned JSON names before mounting `MyApp`. The macOS bookmark resolves on a background queue in parallel with storage. Both must finish before the editor can mount or mirror a file. The loading gate exposes no request controls: early sends cannot race cookie or environment readiness. Initialization failures leave a visible error. `di.init()` composes both phases for test harnesses. Web uses the same repository API with a local backend (no Dart isolates). QuickJS and MediaKit initialize only on first script/media use. See [storage ownership](persistence-hive.md#storage-ownership) and `docs/PERFORMANCE.md`.
4. `MultiRepositoryProvider` exposes cross-feature services to the widget tree: `TabDirtyChecker`, `NetworkService`, `CookieStore`, `WorkspaceSyncService`, `BranchService` (local Git preview), `ScriptTrustRepository`, and `UrlFocusRegistry` (the last lets the Cmd/Ctrl+L action focus the active tab's URL field — each `UrlBar` registers its `FocusNode` keyed by tab id).
5. `MultiBlocProvider` creates `SettingsBloc`, `HistoryBloc`, `CollectionsBloc`, `TabsBloc`, `BodyFieldDictionaryCubit`, `EnvironmentsBloc` (plus the git blocs and `McpBloc`). For local sessions, `MyApp.forStartup` starts `LoadCollections` and
`LoadTabs` once services and bookmark resolution finish. The providers take
ownership of those same blocs without dispatching a second load. A connected
workspace or the regular constructor dispatches these events at mount to
preserve the boot import in `WorkspaceSyncListener`. Environments load at mount.
`HistoryBloc` has no load event — it starts with `isLoading: true` and populates from its `watchHistory()` subscription (the stream yields the current list on subscribe). The root `BlocBuilder<SettingsBloc>` has a `buildWhen` gated to `languageCode`/`themeId`/`isDarkMode`/`isCompactMode` — anything else would rebuild the whole `MaterialApp` per settings keystroke.

Before mounting the editor, `_resumeWorkspaceAccess` sends the result of
macOS bookmark resolution to `SettingsBloc`. Flush the new pair before
continuing. Allow a failed preference write to reach the editor only if
`saveFailed` has already exposed a recoverable operation. A failed storage
open or settings read must still reach the startup failure screen.

### Desktop launch options

`--keep-running` opts a single launch into minimizing the main window on
close. Restore that window from the Dock or taskbar. The process keeps its
memory and connections. The default close and explicit exit paths still use
the normal shutdown guard. Use Quit on macOS, Shift-close on Windows, or
close the minimized window on Linux. The flag does not register a login item.
`GETMAN_PROFILE_STARTUP=1` writes window and generated plugin setup timings
to the runner log. Each platform measures its own window construction scope.

## Dependency injection

`initServices` opens storage once and calls feature registration helpers in
dependency order. Await library, environment, tab and network setup before
mounting the editor. The helpers share the same container and storage owner.

`get_it` (see `lib/core/di/injection_container.dart`) is the sole DI container. `GetIt` is referenced only from `main.dart` and DI setup — **never from widgets**. Widgets reach services via `BlocProvider`, `RepositoryProvider`, or constructor injection; the `avoid_get_it_in_widgets` custom lint enforces this.

Hand-written adapter registration lives in `core/storage/hive_adapters.dart`, called idempotently by each owning isolate. The generator auto-emits an unused `lib/hive_registrar.g.dart`; we keep the manual registration instead. `StorageConnection` is registered with an asynchronous disposer; `di.reset()` drains/closes the worker before closing UI-owned settings. `ExitFlushGuard` receives its flush callback from `main.dart` and awaits it **after** the pending tab/collection/workspace saves, before acknowledging a cancellable OS exit.

## Provider inventory

- **`MultiRepositoryProvider`** (cross-feature services): `TabDirtyChecker`, `NetworkService`, `CookieStore`, `WorkspaceSyncService`, `BranchService` (local Git preview), `ScriptTrustRepository`, `UrlFocusRegistry`.
- **`MultiBlocProvider`** (feature blocs): `SettingsBloc`, `HistoryBloc`, `CollectionsBloc`, `TabsBloc`, `BodyFieldDictionaryCubit`, `EnvironmentsBloc`, the git blocs (`GitSyncBloc`, `ReviewBloc`, `PullRequestsBloc`, `ConflictBloc`), `RealtimeBloc`, `McpBloc`.
- **`ChangeNotifierProvider`** above `MaterialApp`: `UpdateController` (drives the auto-update dialog).

## Global keyboard shortcuts

The global activator→intent map is `appShortcuts` in `main.dart` — a **computed** map (not a `const` literal; the digit→`JumpToTabIntent`/`JumpToPanelIntent` bindings are generated in a loop) built by `buildAppShortcuts({required bool useMeta})` and `@visibleForTesting`. The map is platform-exclusive: Meta on macOS, Control elsewhere (`Ctrl+Tab` / `Ctrl+Shift+Tab` stay cross-platform).

A primary command accepts a fresh key press by default. Keep repeats for
cyclic tab and panel navigation. Both physical Enter keys obey the same
one-shot send policy. The MRU switcher in `tab_groups.dart` takes keyboard
ownership with a focus scope and an early handler for the lifetime of its
overlay. Tab and Shift+Tab continue cycling, Escape cancels, and releasing
the final Ctrl key commits the selection. Do not let an edit, close or send
reach the previous tab during the preview.

Bindings: **Ctrl/Cmd+N** new tab, **+W** close tab, **+Shift+T** reopen closed tab, **+S** save, **+Alt+S** save all, **+Enter** send (numpad Enter too — a distinct `LogicalKeyboardKey`, bound separately), **+B** beautify JSON, **+K** command palette, **+L** focus URL, **+E** switch environment, **+/** keyboard-shortcuts cheat sheet, **Ctrl+Tab / Ctrl+Shift+Tab** preview recent tabs forward/backward, **Cmd/Ctrl+1–9** jump to tab, **+Shift+N** new panel, **+Shift+] / +Shift+[** next/prev panel, **+Shift+1–9** jump to panel. The full, always-in-sync list (platform-correct glyphs) is `shortcutCatalog()` — see docs/architecture/settings-history-updates.md.

**Cmd/Ctrl+/** is a two-halves toggle, not a single open action: `MainScreenActions` maps `ShowShortcutsIntent` to `ShortcutsHelpDialog.show`, and `ShortcutsHelpDialog` itself carries a local `Actions` mapping the *same* intent to `Navigator.pop`. This works with zero shared open/closed state because of the root-`Actions` trap below (the D8 fix) — the root `Shortcuts` map above `MaterialApp` is an ancestor of the dialog's focused subtree, so ⌘/ still resolves to `ShowShortcutsIntent` while the dialog is up and the dialog's own `Actions` pops it; meanwhile `MainScreen`'s `Actions` is an unreachable sibling route for that same moment, so the OPEN half can't double-fire. Esc closes for free via stock dialog dismissal.

On Web the shared shortcut reference gives an in-app alternative for
creating, closing and reopening a tab, focusing the URL and creating a
panel. Browsers may intercept those shortcuts. The catalog and the
registered bindings stay the same. The keyboard help shortcut and the
CLOSE button use the same route check to ignore a second dismissal.

### Escape in compact dialogs

Pass `handleEscape: true` to `showResponsiveDialog` for a viewer or
temporary picker that can be cancelled. A page route needs a dismissible
barrier when nothing inside it has focus. A focused control in a Scaffold
can hide the route's DismissIntent behind the drawer action. The local
`FocusScope` handles that case after nested shortcuts, respects keyboard
composition and asks the current Navigator to `maybePop`. A `PopScope`
can veto the exit. A non-dismissible barrier disables this fallback.

Use `dismissCurrentDialog` for a final explicit choice so a second click
during the exit animation cannot pop an underlying route. Editors with a
draft need their own exit policy. Review the handling of a null result
before enabling Escape, particularly for approvals and bulk actions.

### Command palette actions

Cmd/Ctrl+K searches open tabs and commands alongside existing destinations.
A leading `>` restricts the search to actions. Dialog commands return a callback
that runs after the palette pops. MainScreenActions passes its focus context below
Actions, keeping Send, Save all and keyboard help on the same shortcut paths.

`_CommandCatalog` takes one snapshot per opening and language. Resizing
keeps the active search, including switches to and from a full-screen
dialog. `FuzzyIndex` normalizes the small catalog once. A large search
shares one ranking job between the debounced query and any early submission.
Use a generation check for every result. A new query discards any pending
arrow moves. Enter during ranking follows the arrows for that query. A
composing IME keeps its own candidate navigation and confirmation.

The prototype tile gives every result an equal, scalable height. Keys
reveal the selected row immediately with a themed outline and merged
selection semantics. Manual scrolling leaves the viewport under pointer
control. Query changes return to the top match. Keep the static tile as the
builder child and key it by command so a press cannot land on a new result.

Resolve saved requests, history entries, open tabs and environments by ID
when selected. A saved request and the New Folder action also need the
workspace opening and path captured when building the command catalog.
Check New Folder again after the palette pops. A missing target or changed
workspace makes `_Command.resolve` return null before activation. Keep
the route, query and focus, refresh the catalog and announce the changed
results. Defer a new choice until the refreshed rows have had a frame to
appear. A fresh edit releases this guard and starts the ordinary search.
Bind tab actions to the draft and visit that supplied the row.
Recheck the execution and environment for Send, pin state for a pin toggle
and the two split IDs for layout changes. Accept a single activation before
dismissal, including keyboard and pointer events in the same frame.

### Developer Toolbox

The sidebar and palette share `DeveloperToolboxDialog`. Each palette tool
action opens directly to that tool. `RunDeveloperTool` delegates to the local
repository, which runs larger conversions in a worker isolate. Each dialog
owns its input, HMAC key, debouncer and generation counter. Closing disposes
the controllers. Copy uses the entire result even when the preview is short.
Neither inputs nor results enter tabs, history, settings or backups.

Track a pending toolbox Paste separately from the conversion generation.
A newer paste, change of selection, composition, input or tool retires the
read without disturbing a valid conversion. Apply only nonempty text on
the current route. Keep the failure in a local live region. Native field
paste still inserts at the selection.

### The root-`Actions` trap (the D8 fix)

Only the `Shortcuts` **map** lives at the root — `main.dart` has **no** root `Actions` widget at all. **Every** `Action` lives in `MainScreen` (or deeper). This is deliberate: a root `Actions` above `MaterialApp` would be reachable from focused widgets *inside every modal dialog* (dialogs push onto the same root Navigator), which is how Cmd/Ctrl+N used to stack invisible tabs behind the settings dialog / command palette. `MainScreenActions` wraps the workspace below the navigator, owns its focus node and is a *sibling* of dialog routes, so its shortcuts are correctly dead while a dialog is up.

`Action`s are split by where their dependencies live:

- **`MainScreenActions`** hosts `NewTabIntent`, `CloseTabIntent`, `ReopenClosedTabIntent` (+Shift+T — checks `TabsBloc.canReopenClosedTab`, showing a "Nothing to reopen" snackbar on an empty stack instead of dispatching), `SaveAllTabsIntent` (+Alt+S — delegates to the `saveAllTabs` coordinator; see docs/architecture/tabs-and-panels.md), `SendRequestIntent`, `NextTabIntent`/`PrevTabIntent`/`JumpToTabIntent`, the panel intents `NewPanelIntent`/`NextPanelIntent`/`PrevPanelIntent`/`JumpToPanelIntent`, `FocusUrlIntent`, **and the dialog-openers `CommandPaletteIntent` (+K) / `SwitchEnvironmentIntent` (+E) / `ShowShortcutsIntent` (+/, OPEN half only — see the toggle note above)**. These need `activeIndex`/`tabs`/`UrlFocusRegistry`/env-resolution, or — for the dialog-openers — a context below `MaterialApp`+`Navigator` so `showDialog` finds `MaterialLocalizations`.
- **`RequestView`** hosts `SaveRequestIntent` and `BeautifyJsonIntent`. `MainScreenActions` hosts a `SaveRequestIntent` fallback (K2): with focus outside the RequestView subtree (HISTORY search box, collections filter field) the chord used to be dead. Actions dispatch picks the nearest enclosing handler, so RequestView's richer action (it can open the save-to-collection dialog) still wins while focus is inside the tab; the shell fallback mirrors `planSaveAllTabs`' single-tab semantics (dirty gate via `TabDirtyChecker`, `UpdateNodeRequest` for a dirty linked tab, an informational snackbar for a dirty unlinked one — the name-prompt dialog is RequestView's flow). `BeautifyJsonIntent` deliberately has no shell entry: it formats RequestView's body-editor controller, which the shell doesn't own.

Put intents where `context.read<TabsBloc>()` is reachable — and dialog-opening ones *below* `MaterialApp`. **Index-reading MainScreen actions must live-read `context.read<TabsBloc>().state` inside `onInvoke`** (K4) — the builder snapshot is one frame stale, so e.g. a Ctrl+Tab + Cmd/Ctrl+W chord inside one frame would close the tab the user just left.

### Editor shortcut pass-through

`re_editor` would otherwise **consume** three chords while a code editor holds focus. `AppCodeShortcutsActivatorsBuilder` (`json_code_editor.dart`, `@visibleForTesting`) strips them so the app's global shortcuts fire instead: it drops the `save` activator entirely (so **Cmd/Ctrl+S** → `SaveRequestIntent`), removes the **Cmd/Ctrl+Enter** chord from `newLine` (so `SendRequestIntent` fires) while keeping plain / Shift / numpad Enter for real newlines, and drops the **Cmd/Ctrl+/** chord from `singleLineComment` (so `ShowShortcutsIntent` fires for the cheat sheet).

The shared `JsonCodeEditor` handles **F6** and **Shift+F6** locally.
Walk from the primary focus once on key down. Leave modified chords, active
composition and the Find input alone. The editor still owns Tab for
indentation. A read-only editor passes plain Tab and Shift+Tab directly to
focus traversal, including on macOS. The shortcut catalog documents this
path without binding F6 on the entire window.

### Local request-body completion shortcut

`BodyCodeEditor` handles **Option+Space on macOS / Ctrl+Space elsewhere** locally
through its focused editor node; this is not a root `appShortcuts` action.
Enter/Tab accept the selected completion and Escape closes its menu. The local
handler is inactive when the editor is offstage or lacks focus, so the chord
does not open suggestions in another tab or a modal dialog. The shared
`BodyFieldDictionaryCubit` provider carries learned names between request
editors; it hydrates synchronously from the domain snapshot loaded during DI.
Usage increments and sorting execute in the storage owner; the UI proxy updates
its immutable snapshot after the worker acknowledges the write.

## Accessible field names and status

Material can merge a hint into the name of an empty text field and drop
it when the field fills. `fieldHint` separates that visual hint from the
localized name on the input. The URL and Save to Collection fields retain
a stable name for empty, populated and focused states.

Keep one live source for a pending request even with an animated theme
indicator. For a failed clipboard write, announce through the shared
snackbar when available. Otherwise use the button's local live status.
The source control keeps visual feedback and keyboard focus.

## Snackbar action API

`showAppSnackBar` / `showAppSnackBarVia` (`core/ui/widgets/app_snack_bar.dart`) take an optional `actionLabel` + `onAction` pair — pass both together to render a themed `SnackBarAction` (colors ride the theme, never hardcoded), or neither for a plain message. This is what every Wave-2 UNDO flow rides on: collections node/example delete, environment delete, history delete/clear. `showAppSnackBarVia` takes a captured `ScaffoldMessengerState` instead of a `BuildContext`, for callers firing after an `await`/dialog dismissal where the original context may already be deactivated.

A delayed deletion reserves a position with `reserveAppUndo` before
awaiting its result. Passing that order to `showAppSnackBarVia` keeps
an earlier operation from displacing a newer action. An `actionOwner`
can retire its own notice through `dismissAppAction`. The callback
checks the active owner again after the frame.

History reserves an order before each delete or clear. Mark a failed
restore with `retry: true`. Each such notice has its own queue entry even
if its label matches another. A new Undo takes priority. Unused retries
can resume, while consumed or explicitly dismissed actions stay retired.
Callbacks check the active notice by identity to reject late releases.
Escape is handled early only when that particular snackbar has focus.

`showDialogWithFeedback` keeps notices in the library and Settings
dialogs above the barrier. Keep the local messenger mounted across width
changes. Removing a certificate assignment offers keyboard-accessible
Undo while Settings remains open. Closing the route ends that action.

## Save recovery and shutdown

`ExitFlushGuard` wraps the app. Its `SaveFailureNotice` lives inside the shell
so it can use the active theme, navigator and translations. One persistent
notice exposes Retry for unresolved writes. It remains separate from the
snackbar queue and Undo actions. A failed initial tab read has its own Retry
action in the editor. Until a panel can be read, hide the tab strip and new
request prompt. The notice uses generic messages because
storage errors may contain paths or request data.

The guard drains pending tab, collection, snippet, tab group, settings and
environment edits, the workspace folder mirror and the storage worker.
Exit and update first
commit a focused number field, including the focus remembered by a suspended
desktop focus scope. Hiding the window or retrying a failed write flushes
only committed settings. Repeating that drain after resume must never submit
a partial history limit. Enter, an intentional blur and closing Settings
apply the field. Independent writes still
run when a sibling fails. It checks for edits during the drain and repeats
while time permits. Each operation has an eight-second timeout. Hiding keeps
the app running. An unconfirmed save at exit prompts the user to stay or quit
anyway. Updates require a successful drain and leave the live blocs open
when handoff fails. Only the latest drain may change the recovery notice.

Before exit or an update, check for a pending **cancellation** of a restore
after the storage worker drains. It may have started during another save.
Wait up to eight seconds, then check for later edits and recheck the risk
at handoff. A failed or unresolved cancellation bars the update. On quit
explain the next-launch replacement alongside any write failure. A verified
restore with no cancellation request still needs its usual restart. File
pickers, exports and hiding the window do not add an exit prompt.

## Error model (`core/error/`)

- `core/error/exceptions.dart` — `PersistenceException` is thrown by data sources.
- `core/error/failures.dart` — `Failure` (Equatable, `implements Exception`) with `PersistenceFailure` and `NetworkFailure` (typed enum + statusCode).
- Repositories translate exceptions to failures at the `data/repositories/` boundary; BLoCs only ever handle `Failure` subtypes.

## Contextual Developer Toolbox

Selection menus share contextual_toolbox.dart. Flutter editable fields keep
their default actions and skip obscured text. Code editors attach a menu
controller for the lifetime of the editing controller. Large response text
uses SelectionArea. Selected text goes directly into the local dialog with
an inferred tool and stays available when switching tools.

In a code menu, wrap the toolbar in `CodeEditorTapRegion` to retain
the selection between mouse down and up. The outer `TapRegion` also
handles clicks back in the document. A menu owns the early Escape handler
only while it is visible. Remove it on dismissal and reject a late release
if the menu closed or the owning editor was detached.

## Request tools and focus

On desktop, use `TextFieldTapRegion` for the tab strip and the sidebar
footer. This keeps pointer-down from clearing the route’s focus history
before an overlay or a dialog opens. Escape lets Flutter return to that
history. The URL field opts out of selecting all on every focus change.
Only the explicit Cmd/Ctrl+L action asks `UrlFocusRegistry` to select the
whole address. Cover both keyboard and mouse with a desktop platform
variant in `main_screen_boot_test.dart`.

Request row names and variable-aware text inputs share `requestTextField`.
It keeps the platform default for first focus and opts out of automatic
Select All once the controller has a valid selection. `RequestModeButton`
leaves pointer feedback to the theme, draws its keyboard focus ring without
moving siblings and consumes unmodified Enter, Numpad Enter and Space.
Key repeats cannot toggle the mode again. Modified shortcuts bubble up.

Keep the editors in the same trailing `Expanded` under the workspace row
when switching between inline navigation and a drawer. Swapping the parent
disposes editor controllers and closes the tab search during a resize.
`main_screen_boot_test.dart` checks the field identity in both directions.

The workspace owns a `SideMenuSession` per mounted screen. A drawer and
an inline menu share section, query, selection and scroll state. Each visit
creates its own input client, without restoring IME composition or focus.
`SidebarScrollController` uses pixels in History and fractional rows in the
tree. It clamps the initial position after resizing or list changes.

An outer transparent `Scaffold` presents the route's feedback above the
drawer and keyboard. The inner scaffold owns the drawer. A full-screen
`ConfirmDialog` has a separate messenger so the workspace cannot put an
action on top of a confirmation. Dialogs with an unsaved collection
draft can opt in to `DraftExitGuard`. Their compact and full-screen
barriers must follow the same pop request. Direct dismissal remains
available for explicit Cancel or a successful save.

The `SideMenu` header and footer sit outside its tab view. The footer
invokes `CommandPaletteIntent` after closing the drawer. Collection
actions, including **NEW FOLDER**, live in `collection_toolbar.dart`.

The sidebar and command palette share toolCommands. Resolve the target tab
when opening the menu. `QuickSwitcher` freezes the order of
`TabsBloc.recentTabs` while Ctrl is down. Keep only `_TabPreview` fields
and opening tokens, even for the recent tabs menu. Fewer than two tabs
leave no switcher state. A preview step invalidates held clicks and puts
the highlighted tab first if the window is short. Announce its method,
saved name and position. Shift reverses direction. Escape cancels.
Releasing Ctrl dispatches `ActivateTab` with the original opening, checked
again by the bloc. The shell owns the overlay lifetime.

Zen mode hides navigation and keeps the same TabsBloc.
Exit from the editor or palette. Zen state ends with the session.

## Local agent feedback

The editor banner resumes an explicitly paired [MCP server](mcp.md) after
the first frame. `AgentCursor` is an input-transparent overlay outside
`agentSurfaceKey` so it never appears in the agent's screenshots. It highlights
visible tab and collection targets and pointer or semantic actions. STOP
clears the marker and releases the session's Flutter semantics handle.
