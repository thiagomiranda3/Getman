# Getman — Backlog (organized by feature type)

> **How this is organized.** Open work is grouped **by feature type** in the
> "Open backlog" section below. Each item has an ID (stable across reorgs),
> a one-line idea, the **seam** (the real code hook it plugs into), and a rough
> effort (S/M/L). This backlog tracks **open work only** — completed items are
> dropped (git history + `CLAUDE.md` are the record of what shipped). The
> working agreement is at the bottom.

## Release and product priorities

| Priority | Remaining work | Evidence to collect |
|---|---|---|
| P1 | First signed upgrade from 1.15.0 | Verify downloaded release bytes and test the next signed update on Windows and Linux with a disposable profile. |
| P1 | Portable distribution | Provision a separate publisher key, verify a clean install and recovery from a failed upgrade. A Windows production bundle also needs trusted native signing. |
| P1 | LW3 first Git workspace | Show the target before the first sync and verify cancellation leaves it untouched. |
| P2 | LW5 startup and memory budget | Establish a repeatable baseline and guard against regressions. |
| P3 | DW2, DW5, UX6 and DL7 | File-based environment import, explicit variable scope, private notes and pinned requests. |

The [changelog](../CHANGELOG.md) and [architecture documentation](CODEMAP.md)
describe the implemented features. Track only specific gaps here.

# Open backlog (by feature type)

## Everyday workspace quality

Prioritize uninterrupted work over new controls. Each milestone includes
regression coverage, a wiki update for changes in use and a desktop release
from green master. Verify changes on small windows, wide screens, with keyboard
and pointer, in translated layouts and with reduced motion.

### M4 — Responsiveness and long sessions

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q12 | Measure input-to-frame, tab readiness, response-to-read, concurrent large JSON editing, resizing and themed frame gaps. Improve measured stalls and keep cancellation available for slow work. A document replacement from outside the editor should start immediately without replaying earlier edits. An edit followed by Undo supersedes delayed formatting and keeps Redo. | Performance harness, editor and response paths | L |
| Q13 | Extend LW5 with repeatable launch, memory and idle CPU measurements, background behavior and a two-hour soak using disposable data. Record hardware, limitations and regression budgets. | Startup gate, storage, tab cache and performance harness | L |
| Q14 | Automate real workflows and inspect frames. Cover 30 repeat sends, 20 tabs, 10 copies, JSON investigation, rapid resize, keyboard focus, animated and static themes. | Widget and desktop integration tests, performance docs | L |
| Q24 | A response crossing the editor or long-line preview threshold must keep a live find query, including pending keystrokes, without reopening a dismissed search or taking focus from another input. Keep drafts in sync after a trip through Tree. | CodeFindPanel, LargeBodyFindView, ResponseBodyView | M |
| Q30 | Keep the exact text highlighted when Unicode characters change length in lower case. Compare offsets in the editor and the large-response window on desktop and web. | PlainTextFind, processing worker | S |
| Q93 | A search must respect a manual fold, preserve Redo and reveal even a single hidden match on explicit navigation. | IndexedCodeFindController, re_editor | M |
| Q98 | Keep keyboard focus in the visible Find field when the editor receives the replace shortcut. Typing must never overwrite a selected request body behind the search panel. | IndexedCodeFindController, request find | S |
| Q99 | A match in a long response must be visible in the viewport after search, navigation and refresh. Cover small windows, distant hits, repeated hits within the same slice, selection and request focus. | LargeBodyFindView, selectable text | M |
| Q101 | Keep Find usable at narrow widths and larger text sizes, even with long result counts. Label previous, next and close controls for keyboard and screen reader users in all languages. | CodeFindPanel, LargeBodyFindView | M |
| Q104 | Large JSON suggestions can run synchronously during browser input. Let the browser paint and process newer edits, keep replacement offsets exact, and stop obsolete work. Verify browser and desktop on large single and multi-line bodies. | BodyCodeEditor, body_completion.dart | M |
| Q105 | Search and format actions in Chrome can finish after editor disposal. Reproduce the stream and timer failures, prevent late effects, and verify real browser cleanup when changing or closing a tab. | re_editor integration and browser worker | M |
| Q122 | A hovered variable card must never outlive its field, tab or token, or reveal a previous value after the context changes. Reproduce with a synthetic secret, direct switch, edit, overlay, resize and resume. Preserve normal hover travel and selection. | VariableHoverController, UrlField, VariableTextField | M |

### M5 — Recovery outside the request editor

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q15 | Make a failed preference or environment change recoverable, including a failure followed by another edit or script update. Keep successful changes quiet. Prevent raw storage details in notices. | SettingsBloc, EnvironmentsBloc, ExitFlushGuard | L |
| Q16 | Reconcile history after failed delete, clear, restore or watch. Preserve newer entries. Never claim a change was saved after failure. Retain the previous result when replacing an entry fails. | HistoryBloc and history list | M |
| Q17 | Recover an interrupted tab move even if only one panel write succeeds. After reopening the workspace, keep each tab reachable from exactly one panel. Verify both failure orders, retry, an entirely new panel and exit with a storage failure. Repaired ownership must survive a later move and another abrupt exit. | Tab moves, queued writes and panel loading | L |
| Q28 | When Undo follows a confirmed deletion, restore the latest environment including script changes made while the question was open. A removed environment must stay removed. | EnvironmentsDialog, EnvironmentWrites | M |
| Q33 | Honor the current response history preference and limit even while a settings write is queued or failed. A locally disabled response must never be retained by a stale disk value, including a change during a send. | SettingsBloc, SendRequestUseCase, DI | M |

### M6 — Predictable saves and workspace choices

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q18 | Repeated Save all must never alternate between versions of the same request. Save identical copies once, leave conflicting copies intact and explain how to choose one. Cover clean plus edited tabs and edits in separate panels. | SaveAllCoordinator, SaveAllTabsIntent | M |
| Q19 | Cancelling Save after the original collection entry was deleted must preserve its link. Undo the deletion and save to the original without a duplicate. Cover single and panel-close prompts. | RequestView, PanelCloseCoordinator | M |
| Q20 | Close several tabs then reopen them in order. Restore their positions around pinned, dirty and other surviving tabs even when the closed tabs were interleaved. | TabClosing | S |
| Q21 | Keep a collection entry in place if the destination was removed or is no longer a folder while the move menu was open. Never silently move it to the root. | NodeActionSheet, CollectionsBloc | M |
| Q22 | Selecting a visible request must not scroll the collection tree. Reveal clipped rows with minimal movement and respect reduced motion. | CollectionsList | S |
| Q23 | Keep the highlighted palette result visible after filtering a scrolled list. Ignore clicks and Enter on older results during asynchronous filtering. | CommandPalette | M |
| Q25 | Protect a pending bulk close or panel review from intervening edits, additions, moves and stale confirmations. Only close the versions that were reviewed. Normal responses and deliberate Save remain valid. | PanelCloseCoordinator, RequestTabMenu, TabsBloc | M |
| Q27 | Keep a confirmed replacement for a deleted request independent of the original in Trash, including revision history. Preserve edits queued during confirmation. A failed save or a removed destination must leave the panel open. | SaveRequestCoordinator, TabCloseReview, TabsBloc | M |
| Q29 | When a matching copy already exists, reopening a request should activate it even if another open copy has different edits. | TabLifecycle | S |
| Q94 | Save all may report success before a queued edit is accepted or durable. Count accepted requests only, handle vanished targets, show failures and keep retry useful. | SaveAllCoordinator, CollectionsBloc | M |
| Q100 | Save during closing should wait for a local write before retiring the only persisted tab copy. Leave a failed or edited request open. Verify recovery in a fresh store and Retry. | SaveRequestCoordinator, panel close, CollectionsBloc | M |
| Q102 | Regular Close and Close saved tabs must not mistake an in-memory update for a saved copy. Preserve the existing quick close and recovery behavior for unrelated drafts and previews. | Tab close actions, CollectionsBloc | M |

### M7 — Quiet workspaces and idle efficiency

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q26 | Measure and reduce redundant work in visible animated themes, starting with Matrix. Preserve intended frame cadence, appearance, focus loss and reduced motion. Leave unchanged when the cost or visual trade-off does not justify a patch. | AmbientMotion, Matrix painter, native performance runner | M |
| Q31 | Keep the branch chip, actions and reload events tied to the selected workspace. Ignore a late result from another folder. A periodic check must stay quiet and avoid an inactive window. | BranchChip, GitSyncBloc, BranchSyncListener | M |
| Q32 | Preview folder, branch and configured remote names before a first write or import. Recheck the choice and refuse a changed destination. Cancel without writing, connecting or pausing the previous workspace. | LW3, WorkspaceSettingsTile, BranchService | M |
| Q39 | Automatic checks should never request interactive sign-in from Git or Git Credential Manager. Constrain only the automatic child process, leave manual actions and user configuration intact, and verify behavior in disposable local repositories. | GitSyncBloc, GitBranchService, GitService IO | M |
| Q56 | The Matrix release painted at 20 Hz but scheduled 1,159 frames in 20 idle seconds. Try reducing idle scheduling while preserving exact animation steps, touch, parallax, reduced motion and foreground behavior. Ship only if native measurements justify it. | AmbientMotion, frame scheduling, session benchmark | M |
| Q95 | Closing or covering Settings during a workspace picker or inspection must retire prompts, notices and any pending switch before the first write. | WorkspaceSettingsTile, dialog lifecycle | M |
| Q97 | Recheck the displayed workspace and branch before running queued actions. On resume inspect local status before polling, especially during a suspended rebase or after an external switch. | GitSyncBloc, branch polling | M |
| Q118 | Check why Matrix still schedules 399–778 visible frames for the same 20-second interval at rest. Compare delivered frame timestamps against actual changes on a real display. Avoid early wakeups without skipping a painted step or delaying the first pointer response. | AmbientMotion ticker, performance harness | M |

### M8 — Receiving and revisiting a response

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q34 | A slow or failed local history write should not hide a response already received, invite a duplicate POST or block the editor. Signal an unconfirmed local save quietly, keep error details private and preserve pending writes through normal exit. | SendRequestUseCase, TabRequestRun, HistoryBloc, ExitFlushGuard | L |
| Q35 | Open a saved response from history or the command palette without another send. Make its origin clear and honor capture settings, including when no response was stored. Cover keyboard, pointer and previous matches in another tab. | HistoryList, CommandCatalog, TabLifecycle, ResponseSection | M |
| Q36 | Check whether the read-only viewer retains previous large documents through editor Undo. Release unneeded revisions without disturbing deliberate history, request Undo, current selection, copy or find. Verify repeated large sends. | ResponseBodyView, CodeTextLoader, memory harness | M |
| Q37 | Preserve the latest response during repeated sends. An action or selection in an older preview must never replace the active document, hide a new result or make Copy and Save target different revisions. | ResponseBodyView, ResponseLargeBodyView | M |
| Q38 | Measure unnecessary formatting, indexing and chunk generation while switching Tree, Pretty and Show full or editing a search. Preserve viewport and intentional Copy and Save semantics, avoid a shared cache of private bodies and retain split-view behavior. | ResponseBodyView, LargeResponseTextView, worker | L |
| Q40 | Keep verbatim text in RAW copy and save, including CRLF and mixed endings. Do not split UTF-16 pairs or a CRLF at the preview limit. A preference limited to large bodies must leave a small-response selection intact. | ResponseBodyView and large response text | M |
| Q108 | A history entry may retain only a size notice. Do not offer to copy, save or compare this label as a received body. Keep status and headers usable and avoid inviting another POST. | ResponseBodyView, ResponseBodyControls, history | M |

### M9 — Act only on the request the user chose

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q42 | A delayed one-time prompt must never take text or focus from another tab, a new edit or an existing dialog. Abort safely before HTTP when interaction is no longer owned, and report why on the original request. Preserve normal prompts and concurrent sends without prompts. | Request preflight, execution, prompt callback and focus | L |
| Q44 | Delayed smart paste must not replace a newer draft, cover another tab or open the wrong section in split view. Keep text paste, immediate cURL, header review and Undo working. | SmartPasteAction, UrlField, RequestSectionIndex | M |
| Q45 | If the HTTP response has arrived, stopping post-response scripts must keep its actual status and body visible. Distinguish interrupted scripts from a cancelled request, skip late side effects and never replay the send. | ExecuteRequestUseCase, TabsBloc, response section | L |
| Q46 | During the Ctrl+Tab preview do not dispatch destructive commands, type into the old tab or send an ambiguous request. Escape cancels, navigation continues and releasing Ctrl commits the preview. | TabGroups, keyboard focus and page actions | M |
| Q47 | Pressing Enter or Send immediately after a paste must never dispatch the previous URL or an intermediate body. Limit any wait to the active paste on that tab, allow superseding input, avoid automatic sends and handle a late or failed clipboard. | SmartPasteAction, UrlField, request preflight | M |
| Q48 | A delayed validation or send review must not open above a newer dialog or take focus away from an editor. Edits followed by Undo cannot revive the old approval. Continue to allow manual checks from the drawer and explicit Send anyway. | RequestPreflight, request revision and current route | M |
| Q68 | JSON syntax hints on web must identify the bad source position as on desktop, including Unicode, templates and escaping. Chrome currently points to the end of the body when no decoder offset is supplied. Keep valid requests on the original path. | JsonBodyValidation, preflight and body hints | M |
| Q110 | Keep the original input owner while preparing a request with a prompt. Do not open a modal over a field where the user has already started a new task. Preserve ordinary sends. | RequestPreflight, RequestInput | M |
| Q111 | A late Smart Paste or preflight warning must not interrupt a Ctrl+Tab preview or survive over the next tab. Preserve focus, drafts and deliberate foreground actions. | QuickSwitcher, SmartPaste, request dispatch | M |

### M10 — Trustworthy command and collection navigation

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q49 | Resolve saved requests and environments by live ID on palette selection. Never send a different request, undo a newer pin or change an unrelated split after a tab or panel changed while the palette was open. | CommandCatalog, palette action callback | M |
| Q50 | Keep the highlighted command visible while reversing arrow keys, scrolling or changing text size. Respect reduced motion and let the user identify the selected row without relying on a subtle color difference. | CommandPalette scroll and selection | M |
| Q51 | A choice in the palette must run at most once, including fast Enter, numpad, pointer and overlapping search completion. Do not accept a command while Enter finishes composing input. Keep intentional arrow-key repeat. | CommandPalette shortcuts and dismissal | M |
| Q52 | Measure large local collection and command searches. Target proven stalls, repeated work and lost keystrokes without changing matches, order, expansion or retaining old documents. Check realistic short and large workspaces, repeated typing and late results. | CollectionFilter, CollectionsList, CommandCatalog, FuzzyMatcher | L |
| Q112 | If a history result has been replaced before activation, keep the command palette open with its query, refresh the options, and wait for a deliberate choice. Verify mouse and keyboard on a real route. | CommandPalette, CommandCatalog | M |
| Q114 | When a palette result targets a deleted request, closed tab or missing environment, refresh just on use. Keep the current query and keyboard focus. A second event in the same frame must not run the replacement, even during async ranking. | CommandCatalog, CommandPalette | M |

### M11 — Keep live sessions attached to their tabs

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q53 | Closing a tab or panel must tear down its pending and connected sessions and GraphQL editor state even when it was opened after the listener mounted. Reopening must not resurrect a connection. Keep connections on tab and panel moves. | TabCloseTeardownListener, RealtimeBloc, McpBloc, GraphEditorCubit | M |
| Q54 | Switching protocol must retire the old connection, including one still opening. SSE must never expose a live WebSocket composer, and returning to WS or MCP must not restore stale session metadata. Preserve unrelated tabs and moves. | RequestKind, TabCloseTeardownListener and live sessions | M |
| Q55 | A pending handshake, tool list, call or stream frame from a closed tab must never replace the reconnected session after reopening the same ID. Verify both success and failure orders and the destination of the next call without retaining a key for every closed tab. | McpBloc, RealtimeBloc, per-connection identity | L |
| Q57 | Revoke Send and Call when disconnect begins, even if closing a transport is slow. Keep unsent WebSocket text and the last received frames. A delayed action cannot be delivered to a new session. | RealtimeBloc, RealtimePanel, McpBloc and connection controls | M |
| Q58 | When changing MCP tools during a call, never put the previous result or error under the new tool. Preserve genuine results and concurrent tabs. Show a failed call where the user is working and prevent duplicate activation. | McpBloc, McpPanel and tool selection | M |
| Q59 | Keep unsent text and selection across panel switches and editor eviction while the same session stays live. Retain separate raw MCP drafts per tool, never resolved values. Forget them on close, protocol change or a different session. Keep them out of storage. | RealtimePanel, McpPanel and session-bound draft lifetime | M |
| Q103 | An MCP close request must not discard the only saved draft while a matching local collection edit is still optimistic. Recheck the tab and its ownership after waiting for persistence. | AgentTabsCommands, CollectionsBloc | M |
| Q115 | A socket object can exist before the handshake succeeds. Keep reconnect cancellable, preserve the previous unsent draft through a failed handshake and block Send until the matching connection is actually ready. Test slow success, error, cancellation and late completion. | RealtimeBloc, realtime service and WebSocket composer | M |
| Q117 | A long list of MCP tools in a short panel must keep arguments, CALL and results reachable. Test a narrow split, large text, keyboard and selection of a later tool after resize, preserving drafts and focus. | McpPanel, ToolDetail | M |
| Q119 | Check for keyboard traps in editable code surfaces. Provide a consistent way to leave in either direction while preserving indentation, completion acceptance, active Find, input method composition, and the editor selection. Keep plain Tab working in read-only text. | JsonCodeEditor, scripts, conflict editor, BodyCodeEditor | M |
| Q121 | Holding Enter, numpad Enter or Space, or releasing the pointer after a connection changes state, must never turn one connect or disconnect into a second action. Exercise WebSocket, SSE and MCP across connecting, ready and closed with one deliberate tap and accessibility activation preserved. | Realtime and MCP connection controls | M |

### M12 — Preserve the edit inside each field

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q60 | Completing a variable in the middle of an existing token should replace that token once and keep the surrounding path, separators and neighboring tokens intact. Honor selected text for the explicit completion shortcut. | VariableAutocompleteQuery, VariableAutocomplete and request fields | M |
| Q61 | Check that returning from a dialog or tab switch preserves the actual caret and forward or reversed selection in Auth, Params, Headers and form values. Keep intentional Select all and the next real edit predictable. | VariableTextField, KeyValueEditorRow, FormDataEditor and editor focus | M |
| Q62 | A multipart file switched to Form must never look like a field that will be transmitted. Show the correct rows and preserve files when switching back, including edits, saves, repeated names, deletion and Undo. | BodyTabView, FormDataEditor, serialization and Form fields | M |
| Q63 | Reach the body type and bulk key/value controls with the keyboard, show the current focus and allow deliberate Enter and Space activation. Preserve editing, Tab order and reduced motion, with pointer parity. | BodyTabView, BulkModeToggle and theme interactions | M |
| Q67 | File selection cannot attach to a revised request, a different body type, a removed row or a different tab after the picker returns. Preserve the current choice on cancellation and provide a private recovery message on picker failure. Check binary and multipart. | BodyTabView, FormDataEditor and file picker | M |
| Q69 | Keep warnings, unresolved variables, prompt collection and text exports aligned with the active form editor. Hidden file names must not trigger input requests or appear as empty text fields in URL-encoded exports. Preserve the full request for saving and future multipart edits. | HttpRequestConfigEntity, RequestValidation, UnresolvedVariableCollector and request files | M |
| Q106 | Measure and bound the browser cost of learning field names in large JSON bodies, including an active dictionary during typing. Preserve exact usage counts across interruptions and tab switches. | BodyCodeEditor, JSON field extractor | M |
| Q116 | Profile the first paste with thousands of new JSON names through actual dictionary ranking and local persistence. If it stalls, keep the 2,000-name cap, exact ordering and shutdown flush while bounding the work. | BodyFieldDictionaryCubit, dictionary store | M |

### M13 — Keep the sidebar useful at every width

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q64 | Verify that Undo, Retry and failure notices from History remain visible and actionable in a narrow drawer as well as after it closes. Confirmation and completion can span either layout. Avoid stealing focus, blocking other dialogs or losing an action. | MainScreen, SideMenu, HistoryList and snackbar host | M |
| Q65 | Reopen a narrow drawer after navigating to a history result or collection. Keep the selected section, query, selection and reading position through the visit and window resizing without opening the keyboard. Retain only session state and release resources on exit. | SideMenu, HistoryList, CollectionsList, focus and drawer state | L |
| Q66 | When manual cookie deletion or clearing fails on disk, distinguish the current session from the saved copy. Give a quiet and accurate retry path without exposing cookie contents, claiming success, deleting subsequent arrivals or breaking automatic storage. Verify on synthetic data and reopen. | CookieManagerDialog, cookie store, persistence and background writes | L |

### M14 — Keep copies faithful to the request

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q70 | Keep repeated form names and empty values in generated fetch, axios and Python examples. Verify multipart text and file pairs too, including collisions after variable substitution and the other three targets. Compare the actual request shape without live services. | CodeGenService and six snippet renderers | M |
| Q71 | Review URL-encoded and raw requests going to .http and back. Preserve repeated fields, escaping, enabled headers, literal plus signs and supported templates. Reject unrepresentable input without silently creating a different request. Do not add new import formats. | RequestFiles, RequestSerializer, HTTP export confirmation | M |
| Q72 | Verify that a request generated as cURL and pasted back keeps its existing body and enabled parameters, including repeated values, leading markers, empty values and encoded text. Fix reproducible losses in supported input without running external commands. | CurlUtils, CurlTokenizer, cURL output and Smart Paste | M |
| Q75 | Filter unfilled rows and missing attachments consistently in code examples. Match the serializer when a real field resolves to an empty name. Keep existing language limitations explicit and ensure file placeholders remain a single comment line. | CodeGenService, snippet renderers and request serialization | M |
| Q76 | Preserve enabled header names in JavaScript examples and keep the request query ahead of any URL fragment. Check the other renderers against the existing URL builder using placeholder data and normal functional tests. | CodeGenService and shared URL helpers | S |

### M15 — Trust the import result

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q73 | Only confirm a collection import once its actual outcome is known. A rejected, failed or partial import must not display a competing success or prompt duplicate imports. Keep session-only data, recovery actions and warnings accurate. Exercise HAR, .http, migration and API specification imports. | CollectionsBloc, import dialogs and collection recovery | L |
| Q74 | Closing or superseding a file preview, validating another source or pressing the Import button twice must not apply stale data. Keep the visible choice and selection bound to the exact input. Preserve local credential opt-in and leave cancellation quiet. | Import previews, migration, specification and shared file selection | M |
| Q83 | Independently importing environments can summarize the planned changes before they succeed. Use the existing import receipt, prevent duplicate actions while pending, and accurately report recoverable or partial failures without exposing values. | EnvironmentsDialog, ImportEnvironments and recovery actions | M |
| Q87 | An OpenAPI YAML parse error can include an entire source line in a dialog. Keep the location and useful guidance, omit source text and platform errors. Verify paste and file paths with synthetic malformed inputs and a corrected retry. | spec_loader, SpecImportDialog, OpenAPI preview | M |

### M16 — Keep nearby edits independent

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q77 | Apply each rapid row or selector edit to its own slice of the live request. A queued Form, Auth, header, method or Params update cannot roll back a recent URL, body or tab link. Keep intentional whole-request replacements intact. Exercise simultaneous callbacks in the same event turn and with two tabs. | TabsBloc, request edit events and field widgets | L |
| Q78 | Repeated text edits before the next frame must not recreate rows, move the caret, end composition or lose the latest selection. Check Form, Auth and the name and value fields. An external restore must still win, including an earlier value. | FormDataEditor, AuthTabView and row controller synchronization | M |
| Q79 | Preserve the latest value and disabled state when a rapid edit is followed by toggle, duplicate, move or Undo. Check repeated query keys and anchors for disabled rows across updates to other parts of the same request. | Header and query row edits, KeyValueListEditor, ParamRowComposer | M |

### M17 — Recover from a stray row deletion

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q81 | Deleting one parameter or header should allow five-second Undo, with no prompt and no private text in the notice. Restore the intended row, placement and enabled state without overwriting a later edit or another tab. Exercise duplicate keys, disabled rows, temporary rows and a change of editor view. | KeyValueListEditor, RequestRows, row edits and feedback | L |
| Q82 | Check the shared row editors used by environments and collection or folder defaults. Where a single deletion loses a value, support local Undo without leaking a secret, reviving a closed dialog or undoing a later save. Keep bulk confirmation independent. | KeyValueListEditor, environment and collection dialogs | M |
| Q85 | A folder default or variable with a duplicate name can overwrite a previous row before the user sees a validation error. Evaluate trimmed and case-insensitive header names and distinguish real duplicated keys from temporary blank rows. Keep the draft editable and protect existing entries. | FolderDefaultsDialog and shared key/value validation | M |
| Q88 | When Undo restores a row in Bulk, preserve partial lines, local spacing, caret, selection and IME state during a simple insertion. Still accept genuinely replaced data and keep the documented Bulk grammar. | BulkKvEditor | M |
| Q92 | An environment edit can cross the phone breakpoint during a rename or with Undo pending. Preserve the selected draft, selection, masked state and usable feedback when resizing. Hide a local action when its editor goes away, without losing newer notices. Verify small screens and text scaling. | EnvironmentsDialog, EnvironmentEditor, local action ownership | M |

### M18 — A keyboard path through the editors

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q120 | Exercise keyboard-only editing, navigation and dismissal in a real request, scripts and a dialog. Verify the new focus is visible in short viewports, stays on the current route, skips hidden panes, and never activates a control, changes text or sends. Keep the shortcuts guide accurate. | Focus traversal, keyboard help, integration tests | M |
| Q123 | Verify editor context menus survive a real pointer press, a painted frame and release. Select All and selection tools must act once on their original text, while Escape, focus loss and an outside click still dismiss safely. | ToolboxCodeMenu, CodeEditorTapRegion | M |

### M19 — Dismiss obsolete overlays

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q124 | Keep the selected variable or history entry visible before acceptance, including wrapping past the first item, filtering while scrolled, large type and fields near the bottom of the viewport. Preserve mouse access and never send on acceptance. | VariableAutocomplete, UrlField, KeyValueListEditor | M |

## 🪶 Lightweight & Privacy

> Keep everyday work fast, offline and available without an account.
> Users choose what to share and which repository receives it.

### LW3 — First-time Git workspace setup
- **M** · [Sync and conflict resolution already ship](architecture/git-sync.md).
  Guide users through `workspace_settings_tile.dart` and `branch_chip.dart`.
  Show the local folder, branch and remote before the first sync. Cancellation
  leaves the repository untouched.

### LW5 — Cold-start & memory budget guard
- **Idea**: make "lightweight" measurable — a perf smoke test asserting boot
  time stays under a budget so we catch regressions as features land.
- **Seam**: `main.dart` / `di.init()` (already opens boxes in parallel via
  `Future.wait`); add a timing probe + a test.
- **Effort**: S–M.

## ✨ Delight & Differentiation

> Make Getman the client people *enjoy* using daily, and good at the things
> Postman does poorly.

### DL7 — Pinned quick-access request bar
- **Idea**: favorites exist in the tree; add a pinned launch strip for daily-
  driver requests, one tap to open as a tab.
- **Seam**: collections favorites (`toggleFavoriteInTree`) + a strip widget;
  opens via `AddTab`.
- **Effort**: S–M.

---

## 🎨 Themes, Visuals & Motion

Each theme is an independent idea. The IDs are for reference and carry no
priority. Effort estimates include light, dark, compact and reduced-motion
variants. Follow the [theme authoring guide](THEME_AUTHORING.md) and use
[`matrix`](../lib/core/theme/themes/matrix/) as a working example.

Add each theme under `lib/core/theme/themes/<id>/` and register it in
`theme_ids.dart` and `theme_registry.dart`. Use `AppDecoration.scaffoldBackground`
for ambient animation, `AppComponents` for controls and readouts, and
`AppMotion` for collection interactions. Check contrast, editor readability,
panel overflow and live theme switching.

### Color, illustration and design

| ID | Theme | Visual direction and motion | Effort |
|---|---|---|---|
| TH03 | BLUEPRINT | White drafting lines on engineering blue, dimension marks around panels and a coordinate readout that follows the pointer. | M |
| TH04 | CYBERPUNK | Electric yellow, black and red with asymmetric controls, holographic panels, pulsing circuits and subtle glitches. | M |
| TH05 | COMIC BOOK | Halftone shading, bold outlines, speech bubbles and illustrated action effects. | M |
| TH06 | PAPER CRAFT | Layered paper cutouts, folded corners, realistic shadows and origami tabs that unfold on selection. | M |

### Film and science fiction

| ID | Theme | Visual direction and motion | Effort |
|---|---|---|---|
| TH08 | TRON | Luminous blue and orange circuits on black panels with light trails running along their edges. | M |
| TH10 | DUNE | Geometric panels in gold, sand and terracotta against a desert with drifting sandstorms. | M |
| TH11 | BLADE RUNNER | A layered procedural skyline with flying vehicles, rain on glass, neon reflections and holographic signs. Orange haze softens the city in light mode. | L |
| TH12 | ALIEN | A 1970s industrial computer with green monitors, mechanical indicators and a sweeping radar display. | M |

### Retro computing

| ID | Theme | Visual direction and motion | Effort |
|---|---|---|---|
| TH15 | FRUTIGER AERO | Glossy translucent buttons, blue sky, vivid grass and floating bubbles inspired by early 2000s desktop design. | M |
| TH16 | GAME BOY | Four-tone monochrome LCD with a visible pixel grid and tactile handheld controls. | M |
| TH17 | MACINTOSH | A 1984 desktop with black and white stippling, bitmap lettering and crisp window frames. | M |

### Landscapes and ambient scenes

| ID | Theme | Visual direction and motion | Effort |
|---|---|---|---|
| TH19 | DEEP SPACE | A spacecraft console overlooking colorful nebulae, planets, parallax stars and occasional meteors. | L |
| TH21 | AURORA | Moving northern lights above snowy mountains, a starry sky and ice-like panels. | L |
| TH23 | BIOLUMINESCENCE | A night forest with glowing mushrooms, fireflies and drifting luminous particles. | L |
| TH24 | ZEN GARDEN | Raked sand, stones and bamboo with slow concentric ripples. | M |
| TH25 | LAVA LAMP | Colorful organic shapes drift, merge and separate behind the panels. | M |

### Instruments and machinery

| ID | Theme | Visual direction and motion | Effort |
|---|---|---|---|
| TH26 | STEAMPUNK | Copper, brass and leather with analog dials, turning gears and moving pressure valves. | L |
| TH27 | CASSETTE | Vintage audio deck with wood, brushed aluminum, moving VU meters and spinning tape reels. | L |
| TH28 | FORMULA | Carbon-fiber racing dashboard with an ignition-style SEND button and RPM lights while sending. Use the metric slot for response-time telemetry and a digital payload-size gauge. | L |

---

## ⚙️ Developer Workflow & Integration

> "It fits how I already work." Dev-native interchange + variable ergonomics,
> kept lean. (A headless CI runner was considered and **declined** — see
> **🚫 Deferred / Non-goals**.)

### DW2 — Import a .env file and opt into specific OS variables
- **Idea**: Smart Paste already creates an environment from pasted `.env`
  text. Reuse `smart_paste.dart` for a file picker and preview key collisions.
- **Seam**: `core/utils/environment_resolver.dart` could also support explicit
  desktop mappings for user-selected OS keys. Imported collections must
  never gain implicit access to the shell environment. Flag unavailable keys
  before sending.
- **Effort**: S–M.

### DW5 — Global / scoped variables
- **Idea**: today there are environment + collection variables; add a **global**
  scope with clear precedence (global < collection < env < dynamic `{{$…}}`).
- **Seam**: `environment_resolver.dart` resolution order + a settings-owned
  global map (new `HiveField` on `SettingsModel`).
- **Effort**: M.

### DW6 — Wire DCM (unused-code/unused-files) into the gate
- **Files**: `.github/workflows/ci.yml`, `.githooks/pre-commit`,
  `analysis_options.yaml`; a first cleanup pass starting with the unwired
  `lib/core/ui/widgets/app_dropdown.dart` (`AppDropdown<T>` — built but never
  referenced outside its own file/tests).
- **Problem**: DCM's unused-code/unused-files checks were deferred pending its
  free-tier MIT relicense; that gate was dated 2026-07-16 and has now passed,
  so the deferral is stale and the checks are actionable.
- **Fix**: Add `dcm check-unused-code lib` and `dcm check-unused-files lib` as a
  CI step in `ci.yml` (same green/red reporting pattern as the existing
  analyze/architecture_lint/bloc_lint steps) and a guarded step in
  `.githooks/pre-commit` (skip with a clear message if `dcm` isn't installed
  locally, so the hook doesn't hard-fail on machines without it). Then run one
  cleanup pass over whatever the two checks surface — at minimum, either wire
  up `AppDropdown<T>` (see theming.md's `select` slot note) or delete it if it
  stays unused.
- **Effort**: S–M. **Verify**: `dcm check-unused-code lib` and
  `dcm check-unused-files lib` both report 0 after the cleanup pass; CI job and
  pre-commit hook both green.

---

## Additional workflow ideas

| ID | Feature | First useful increment |
|---|---|---|
| UX6 | Private notes | Keep local Markdown notes separate from shared request descriptions. |

## Excluded from future suggestions

The project owner explicitly declined these on 2026-12-16. Do not propose
them again, including under new names.

- Visual Assertions (UX3)
- Compare Environments (UX1)
- Collection Runner (H4)
- Environment Safety (UX2)
- Response to Model (UX11)

## 🚫 Deferred / Non-goals (for now)

> Recorded so they stop resurfacing. Both cut against the chosen lightweight
> stance (brainstorm, 2026-06-20); revisit only if a genuinely lean approach
> appears.

- **gRPC support** — heavyweight parity play (proto management, reflection,
  streaming UI). Out of scope while we stay lightweight.
- **Built-in mock server** — runs a local server + persisted mock rules; large
  surface for a client whose identity is "lightweight + local." Deferred.
- **Headless `getman` CLI / CI runner** — considered as a Newman replacement
  (the domain layer is already Flutter-decoupled), but declined for now to avoid
  a second entrypoint/binary and the maintenance surface.

---

# Working agreement (how to resume)
1. **One concern per commit**, message `type(scope): summary`, end with
   `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`.
2. **TDD for bugs**: write a failing test first, then fix.
3. **Green between commits**: `fvm flutter analyze` + `fvm dart analyze --fatal-infos lib test integration_test` +
   `fvm dart run bloc_tools:bloc lint lib` all clean AND `fvm flutter test` 100%.
4. **⚠️ `analyze` can give false passes** on generic-variance issues (it once
   accepted `Stream<Uint8List>.transform(Utf8Decoder)` that the CFE rejected).
   For any compile-affecting change, verify with a real compile —
   `fvm flutter test` (CFE) or `fvm flutter build macos --debug` — not just analyze.
5. Theme/atom mandates per `CLAUDE.md` §4.8/§6 (no hardcoded sizes/colors/radii;
   `showAppSnackBar`/`showAppSnackBarVia`, `ConfirmDialog`, `context.app*`).
6. After any `@HiveType`/`@HiveField` change: `fvm dart run build_runner build`, then re-run analyze + tests.
