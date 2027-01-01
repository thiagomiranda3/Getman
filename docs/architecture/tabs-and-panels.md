# Tabs & panels — the request/response editor

> Deep-dive for the tabs feature (request/response editor), tab panels (virtual-desktop workspaces), response time-travel, and dirty tracking. Loaded on demand — see the routing table in CLAUDE.md. For "where is X" lookups use docs/CODEMAP.md.

The panel-aware TabsBloc owns the requests and response entities.
`request_view.dart` owns the editable request controllers and the split.
The response BODY page owns its read-only editor while mounted.

## TabsBloc

One bloc owns the state and event registrations. Private extensions in
`panel_events.dart`, `tab_lifecycle.dart`, `tab_closing.dart`, `tab_moves.dart`
and `tab_playground.dart` group related handlers. An insertion-ordered set
tracks recent tab IDs in memory. Revisiting moves the ID to the end and
closing removes it.

- `TabsBloc` owns a `RequestManager` mapping each tab ID to its active cancel handle. `TabRequestRun` checks the handle before applying progress and results to the live tab.
- `TabWrites.schedule` debounces edits for 10 seconds. Structural writes run immediately. After an await, use `putLivePanel` to preserve concurrent edits. Closing the bloc cancels requests and flushes outstanding writes.
- Tab chips start at full width. A zero-width entrance animation defeats horizontal viewport laziness during restoration. Only closing shrinks a chip.
- On `LoadTabs`, the BLoC sanitizes persisted tabs by resetting `isSending=false` — no real network call is alive after a restart.
- `_onRemoveTab` cancels the tab's handle before dropping the tab.
- `SendRequestUseCase` records the templated request in history. A failed
  history write cannot fail the request. See [capture and retention](settings-history-updates.md#history)
  for the session policy and how it handles changing preferences.

### Identity-based events

`RemoveTab`, `CancelRequest`, `CloseOtherTabs`, `CloseTabsToTheRight`, `DuplicateTab`, and `SendRequest` all carry `String tabId`, not `int index`. Handlers resolve the current position via `indexWhere`/`byId` and bail on miss. Only `SetActiveIndex` and `ReorderTabs` are position-based (position *is* the operation) — and `SetActiveIndex` rejects out-of-range indices so widgets may index `tabs[activeIndex]` safely. **Do not reintroduce index-based identity events** — they race against concurrent emissions. This applies to event payloads too: identity-addressed events carry `tabId`. Always look tabs up with `state.tabs.firstWhereOrNull((t) => t.tabId == id)`; never index by position across state emissions.

`TabsState.activeDraft` identifies a particular visit and revision by
panel, tab, request, edit revision and `selectionRevision`. Leaving and
returning invalidates a pending decision, as does editing and undoing.
Keep the visit stable through progress and unrelated background updates.
`showPreflight` captures the current draft, variables and settings, then
checks them again after validation and after review. The original editor
must still own the interaction before showing another route. The send
event carries the approved draft for a final check inside `TabsBloc`.
Direct background sends without an approval can run independently.
Capture the original input owner even when validation produces no warning.
A script can request input later. Moving on to another editor or starting
a Ctrl+Tab preview invalidates a late prompt or approval. Escape leaves the
original tab selected but does not restore a pending decision.

The request handle stays registered through rule evaluation and extraction.
A newer send or cancellation invalidates the execution identity; late responses,
rule results, and variable captures are discarded. Repeated capture values are
reset for each execution so a later identical value still produces a write.

### Responses are a value object

`HttpRequestTabEntity.response` is an `HttpResponseEntity?` (`null` when there is no completed result to display). The Hive model (`HttpRequestTabModel`, typeId 2) still stores the four flat columns — `statusCode == null` is the discriminator on read. Don't re-flatten the entity.

### Cancellation flow

Before a response arrives, UI dispatches `CancelRequest(tabId)` → `RequestManager.cancel(tabId)` → Dio throws `DioExceptionType.cancel` → mapped to `NetworkFailure(type: cancelled)` → BLoC clears `isSending` without recording a response. An unexpected failure in the current send clears `isSending` and records a generic [local diagnostic](network-and-cookies.md#local-failure-diagnostics). Cancelled or superseded sends never add a diagnostic.

`TabsRepositoryImpl` checks cancellation on entry and before dispatch.
Large variable expansions in a browser give the event loop a turn before
resolution and use a single snapshot across all fields. Body preparation
can finish after cancellation. Drop its result, including a file or
GraphQL preparation error, before making a network call.

Both response layouts use `ResponseFeedback` for the local failure title
and `ResponseFailureView` for guidance and the technical code. A history
selection derives its category from the selected entry. Local failures
are counted separately in Insights and excluded from payload comparisons.

Cancellation or a script failure before a new response leaves the displayed
result available. `responseNotice` distinguishes that earlier result from the
attempt that just stopped. A late cancellation cannot relabel a completed send.

Once a post-response hook starts, `TabRequestRun` publishes the HTTP result
and keeps the execution live. Stopping the script keeps that status, body
and inspection data. `finishPostResponse` finalizes the timeline entry once
for normal completion and interruption. See [script ownership](scripting.md#ownership-trust-and-display).

## Closing, saving, and reverting tabs

- **Closed-tab reopen stack**: `relatedTabIds` in `tab_close_plan.dart` defines the targets of close-left, close-right and close-others for both the menu confirmation and the bloc. `TabsBloc` keeps an in-memory LIFO `_closedTabs` (max 10, never persisted — lost on quit by design; session restore already covers app-restart continuity, this covers the in-session "oops"). `RemoveTab` / `CloseOtherTabs` / `CloseTabsToTheRight` / `CloseTabsToTheLeft` / `CloseSavedTabs` all push onto it with the tab's owning panel + strip index. `ReopenClosedTab` (Cmd/Ctrl+Shift+T) pops the stack, re-inserts at the clamped index, and activates both the tab and its owning panel — a reopen the user can't see isn't a reopen. If any open tab has both the same collection node and the same configuration, reopen activates that copy. A different draft of the node stays separate. Opening from the tree still matches just the node. `TabsBloc.canReopenClosedTab` (a plain getter, not a mutation) gates the tab-chip menu entry and drives `MainScreen`'s "Nothing to reopen" snackbar when the stack is empty.
- **CLOSE SAVED TABS** takes an approved snapshot of eligible requests
  in the chosen panel. Wait for relevant local writes before closing.
  Keep pins, failed saves and new or changed tabs. Preserve a newly
  focused tab if focus changed during the wait. Closed tabs go onto the
  same reopen stack.
- **Save all** (`Cmd/Ctrl+Alt+S`). `planSaveAllTabs` in
  `save_all_coordinator.dart` groups linked requests across panels by node
  ID, including clean tabs. Save a changed version once when the copies
  agree. If they differ, skip the group and direct the user to individual
  Save. A dirty tab without a current link counts as skipped. Bulk save
  never opens a name prompt. `PrepareSaveAll` takes the snapshot after
  queued input events. Wait for acceptance, then for local persistence of
  those IDs. Count only matching requests. Repeats can save newer drafts
  without replaying an identical pending batch.
- **Revert changes** (`revert_tab_button.dart`, beside the URL bar's save button): visible only when the tab is dirty AND linked to a node whose saved config still exists — that saved config is the revert baseline, the same predicate `TabDirtyChecker` uses. Capture the open tab revision and saved configuration when building the action. After `ConfirmDialog`, wait for edits already queued on CollectionsBloc. `RevertTab` checks the revision and reads the saved configuration again at the point of application. An accepted edit keeps the response and timeline. A refusal keeps the draft and explains the change.

`OpenTabRevision` tracks the tab ID, request ID, linked node, edit counter
and current opening. A reopened tab has a new identity. The marker is
released on close. Focus, reordering, moving and receiving a response do
not end the opening. The marker alone does not approve a specific panel,
a send or the contents of a collection.

### Open tabs and switching requests

`open_tabs_dropdown.dart` groups tabs by panel on desktop and tablet.
`filterOpenTabGroups` in `open_tab_groups.dart` matches titles, HTTP
methods or URLs without case sensitivity. A changed filter returns to
the top. If the user then scrolls past the first title, Enter reveals
it before accepting it. An immediate submit while typing resolves the
new query using the displayed snapshot and verifies the first live match.
Leave an empty result focused. Reject stale rows after Escape, a filter
change or a new opening. Check `ActivateTab.opening` in event order.

`TabMenuAnchor` keeps the panel and open-tab overlays inside the viewport.
Each owns a focus scope and handles Escape. The compact phone layout uses
`TabSwitcherSheet`. Both sheet and desktop strip key the gesture subtree
by opening and pin state. Check `TabActionOrigin` before dispatch too,
since release may precede repaint. The desktop menu validates its result
after dismissal. A pin or move event rechecks the original control in the
tab queue. Incoming responses do not invalidate the action. Carry the
same origin in `TabDragData` from the chip to `PanelSelector`. Only the
active overlay can consume a destination, including its new-panel footer.
Escape and a second drop retire the previous callbacks before repaint.

### A review belongs to the requests shown

`CLOSE SAVED TABS` captures the originally clean, unpinned openings and
the current selection, even on the path without a write. Recheck the
saved request, workspace and unconfirmed writes in event order through
`CloseSavedTabs.readConfirmed`. Skip any edited, relinked or reopened tab.
Keep a new selection while closing other eligible tabs. A response alone
does not affect eligibility.

For a single close, capture `RemoveTab.approvedRevision` and the reviewed
configuration before any dialog, pending write or chip animation. Validate
both in the tab queue. An edit followed by Undo or a fresh opening of an
identical tab cancels the removal. Response progress and focus changes do
not. A desktop agent command also captures `approvedPanelId`.

`tab_close_review.dart` tracks pending edits against the live collection
index. A group or panel confirmation must still cover the same targets.
`TabClosePlan` rechecks their request configurations when TabsBloc processes
the event. A response arriving during review does not invalidate it. Skip
tabs that are already saved. New pending edits interrupt the close.

`save_request_coordinator.dart` serves both RequestView and panel review.
Keep a deleted node's ID through a cancelled name prompt. Undo or restoring
from Trash can make the link valid again. Only a confirmed new save replaces
it. The URL bar selects the presence of that ID in the collection index.

Save captures the version of the linked request at the start of the
action. `TabCloseReview` remembers destinations across its prompts.
`UpdateNodeRequest.expectedConfig` checks the destination again in the
collection queue. An identical write can reuse a pending save. A changed
target keeps the draft open, including after a delayed shortcut. Moving
or renaming the target and receiving another response do not change the
request content.

`PrepareTabSave` resolves the latest configuration by tab ID at dispatch.
A reviewed close also checks the approved panel and tab versions. A copy
of a deleted request receives both a new node ID and a new configuration ID.
Its revision trail and script approvals stay separate when the original is
restored. Closing a tab or panel that depends on a pending save waits
for `CollectionsBloc.confirmRequestSaves`. A matching in-memory version
alone cannot retire a persisted draft. This includes a matching tab
outside the close group whose latest edit may still be waiting for the
tab write timer. Failure keeps the editor open.
Use Retry or an explicit discard. The final remove event revalidates the
approved configuration, including input queued in the same event turn.
These checks wait for local writes only. Git mirroring runs separately.

Record the number of surviving tabs to the left at each removal. Reopening
unwinds the stack in reverse order. When closing a whole panel the same rule
gives position zero for each removed tab. On reopen, search all copies
of the linked node for a matching configuration. Activate that tab even
when a different draft appeared earlier. Reinsert a distinct draft if
none of the open copies match. Opening from the tree or palette also
prefers a matching version across panels, but falls back to an edited
tab instead of opening a duplicate.

## Pinned tabs and split view

`ToggleTabPin` moves a tab to the boundary between pinned and ordinary
tabs in its panel. Reorders, panel moves, duplicate and reopen respect that
boundary. Bulk tab closes skip pins. Explicit single-tab and panel closes
remain available. The empty panel also offers **Reopen closed tab**.

`SetSplitView` pairs the active editor with the selected tab or its neighbor.
The two IDs are session state. `ActivateTab` targets one by ID. Replacing the
focused side preserves the other. Switching panels or removing either side
clears the split. The existing keyed LRU stack keeps both editors alive,
routes focus to the selected side and supplies pane-local media widths.
The right editor has its own RequestSectionIndex so each side can show
a different section. The sidebar moves into a drawer if necessary.
Only the active editor is shown at phone widths.

`TabContentStack` reuses each live `RequestView` while its tab ID and
independent-section role remain unchanged. Custom builders bypass this
cache. Hidden editors have muted tickers. Evicted focus scopes are released
after the frame, including when the last tab closes.

An offstage editor keeps its previous pane constraints and media size
until it becomes visible or changes phone layout. Other media values
still propagate. A split has two visible editors. Keep active listeners
for completions, even during a hidden layout change. Store only live
IDs and sizes in the stack.

A filtered `BlocBuilder` owns its last accepted state, including the
responses of unrelated tabs. Select the smallest stable fields whenever
possible. When comparing two snapshots is necessary, use `LiveTabsBuilder`.
It filters each event with a listener and reads the latest state on
build, including the first frame after an input changes. Keep only
needed fields in callbacks. In particular a delayed Connect may need
the variable scope ID but never the old response. Check with
`hidden_request_views_test.dart`.

When a tab closes and a sibling replaces it, keep the workspace's focused
child if it survives layout. An explicit tab or panel switch still focuses
the selected editor. Opening a dialog keeps that route in control.
`TabStrip` tracks the exact scroll animation started by a reveal. A new
selection in view stops an older reveal. Manual scrolling and reordering
keep control. With reduced motion the strip jumps to the selected tab.

When an editor is evicted, `RequestEditorPositions` keeps URL selection,
body and GraphQL selection and vertical scroll offsets. Only numeric
positions are held, keyed weakly by the immutable tab. Replacing that tab
invalidates the saved positions. The same five-view limit still applies.
The body position uses unfolded line coordinates for a fresh controller.

`TabContentStack.didHaveMemoryPressure` coalesces memory warnings until
the next layout. Only release hidden HTTP editors that still match
their initial request revision. Skip OAuth, active sends and local row
edits (`RequestRowsEdited`). Reuse the normal eviction and deferred
focus disposal. The five-view limit for ordinary navigation is unchanged.
In `hidden_request_views_test.dart`, five untouched HTTP editors with
two code panes each drop from five request views to one and ten code
editors to two. This counts mounted views, not allocated bytes.

The tab divider uses `Splitter` and an in-memory drag override in
`TabContentStack`. Both panes share the space left after the handle. Clamp
the effective widths on layout so each occupies at least half of the phone
breakpoint minus half the handle. Narrowing the window leaves the saved ratio
intact. Release, keyboard or accessibility adjustments and a reset emit
`UpdateTabSplitRatio`. Double-clicking the divider or pressing Enter while it
has focus restores equal widths. This is independent of `splitRatio` below.

## Response time-travel

Each successful/error send is prepended (newest-first) to `HttpRequestTabEntity.responseHistory` (`List<ResponseHistoryEntry>`), trimmed to `settings.responseHistoryLimit` by `recordResponse` in `response_history.dart`. `response` stays the *displayed* response (defaults to the newest); `ViewResponseHistoryEntry(tabId, entryId)` swaps it to an older entry **without** mutating the history (all response views read `tab.response` unchanged).

`ResponseOrigin` holds the revision of the editor at dispatch and the active
environment ID and display name from that send. The tab carries the origin even
when the history limit is zero. `TabsState.withTab` advances the revision on
configuration changes. Collection save status is independent of this revision.
The response header shows when the editor has changed or a different
environment is active. History entries retain their own origin in memory.
The script and inspection results from the latest execution are hidden during
time travel. Returning to Latest restores them.

Opening a history entry creates a separate unlinked tab. The source
entry ID in `viewedHistoryEntryId` with an empty timeline identifies
`viewingHistorySnapshot`, even when capture was disabled. Its saved response
is visible without executing anything. Exclude this source from the compare
picker. The first result recorded from this tab replaces the preview.
Cancelling before a response leaves it readable.

`HttpResponseEntity.bodyIssue` distinguishes an empty result from a missing
preview, a storage or history cap, a transfer limit and an unsupported
encoding. The reader carries explicit causes for aborted transfers. A live
text response wins over marker-shaped text. Legacy snapshots have only the
body and headers to identify a marker. Preserve the status, headers and
timing. A complete empty result is still comparable. Disable body actions
using the same localized reason in the viewer, RAW and tooltips. A menu
opened on an old result cannot act on its replacement.

The summary, timeline and Insights graph show unknown size when an omitted
body has no measured bytes or usable Content-Length. Never count the label.
An empty result has zero bytes even when HEAD or a 304 echoes a resource
length.

History selection and origin last for the session. `responseForStorage` chooses
the newest result on writes. The storage proxy strips the origin before
dispatch and `HttpRequestTabModel.toEntity` prefers the timeline head over a
stale flat response from an older installation. No request text or resolved
environment values are copied into provenance.

`TabRequestRun` applies the smaller of the per-tab limits at dispatch
and completion. Both ends must allow retaining large entries. DI supplies
the current choices without a BLoC-to-BLoC dependency. These limits apply
when recording a new result. No existing records are purged by a toggle.

Two independent size treatments apply — do not conflate them:

- **The `saveLargeResponsesInHistory: false` downgrade happens in `recordResponse`.** It downgrades *superseded* entries that are large — body over `kLargeResponseViewerChars` OR carrying `bodyBytes` (media buffers up to 50 MiB) — to `kHistoryBodyNotKeptPlaceholder` with bytes dropped, at the next record. The **newest entry always keeps its full body** — it is what "Latest" restores after time-travelling. In-session entries otherwise keep full bodies.
- **The unconditional 1 MiB cap happens separately in `HiveTabsPersistence._toPersistableModel`.** It caps the current response body *and* every `responseHistory` entry over `kMaxPersistedResponseBodyChars` (1 MiB) at persist time, inside the native storage worker. `TabsRepositoryImpl` delegates persistence through `TabsPersistence`; HTTP remains separate from storage ownership.

The metadata-row timeline is `ResponseHistoryTimeline` (enabled from two entries); earlier responses also appear in the Compare picker (`CompareTargetSource.timeline`).

A live HTTP execution owns its result, including the final cancelled state.
An `UpdateTab` echo with equal request fields and the same execution ID can
still be stale. Preserve the current response, progress and selected history
entry on such edits, and skip writing an unchanged tab to storage.

## URL bar, Smart Paste, request editor tabs

`RequestView` owns a single key for the request `WorkspaceSurface`.
Both `RequestConfigSection` and `UnifiedRequestPanel` build its five
pages in the same order with `requestEditorPages`. The phone strip adds
RESPONSE at the end. During resize Flutter can move the live page view,
keeping the input client, selection and any active composition. Never
share its key between two request views, including both sides of a split.
Restoring focus after a frame could steal it from a dialog or a new tab.

On the web, the browser can blur an input when its ancestor moves within
the accessibility tree even if its Flutter focus node survived. Keep the
tab strip controls in a single semantics group in `_Editors`. Exercise
both semantics modes against the compiled app in `test/web/launch_test.cjs`.

In a split view, `RequestConfigSection` uses a local focus traversal group
in widget order. It keeps the section tabs together, followed by controls
such as wrapped body types or script settings, then the code editor. Using
only screen coordinates here can interleave two rows and the editor. The
response pane retains its own navigation. In `UnifiedRequestPanel`,
group just the scrollable section strip. A partially clipped PARAMS
tab must still be the first Tab stop after the URL, even with larger
text. Exercise both directions in `main_screen_boot_test.dart` and the
native journey in `workspace_continuity_test.dart`.

`HttpSendButton` reserves space for both localized labels so that cancellation
stays under the pointer. A linked request keeps space for Revert and
unresolved variable warnings appear inside `UrlField`. SEND changes to CANCEL
immediately. The first response pane waits 250 ms before showing its themed
loader, resetting that delay on cancellation or a new execution.

Bind each button gesture to the tab, visible action and execution. Changing
from Send to Cancel replaces the tap target while retaining the focus node.
On pointer down, capture the request ID and revision without subscribing
the button to edits. Compare again on release, even before the next frame.
An edit followed by Undo still retires that gesture. Keyboard and assistive
actions use the current draft. Cancel stays bound to the original execution
even if the draft has changed. A focused button consumes repeated Enter, keypad Enter and Space before the
framework's default activation binding. The HTTP address field consumes
repeated Enter keys before they can submit a suggestion or a second request.
The platform's ordinary submit action still works without a physical key.
The Stop label during post-response work still targets the same execution.

The desktop pane and phone ribbon share `ResponseSummary`. When sending again,
the previous body remains readable. An in-place label identifies it while the
toolbar stays mounted and disabled. The history control reserves space after
the first response and becomes available after the second. Narrow panes use
compact metrics and show the selected history number. Measure time and
size reservations with the actual typeface and text scaler. In a wide
panel, lay out the toolbar before choosing full or compact metrics.
The tools retain the same element during a resize so neither a baseline
read nor an Inspector reservation is lost. `ResponseFeedback`
handles progress and the status-zero diagnostic. A local failure keeps its
body and tools but has no HTTP status, size or duration to display.

On phones, `UnifiedRequestPanel` opens RESPONSE after a new result or script
error only if the user has left the panel and request alone since sending.
Tapping the panel, choosing a different section or editing the URL keeps the
current section selected. The next send starts a fresh decision.

### Connection gestures

The MCP, WebSocket and SSE buttons use `connection_action_target.dart`.
Resolve the visible panel, tab opening and protocol again at activation.
Both halves of a split are valid. Read the endpoint, enabled headers and
variables at that point. A removed or reopened tab has no fallback config.
The connection events carry an optional `canOpen` check for the BLoC to
consult before replacing a session and after asynchronous teardown, just
before opening the transport. Check the opening and kind there, allowing
an already accepted connection to follow its tab across panels.

### Edits before the next frame

`EditTabInput` is the shared event path for URL, body, method, request kind,
body type, file path, form, auth and row edits. Look up the live tab by ID,
apply only the affected fields, then reuse `_onUpdateTab` to advance the
draft revision, mark edits and persist them. Reserve whole-request updates
for intentional replacements. Copying a widget's last tab snapshot over
the newer one can erase a collection link or an adjacent edit.

`tab_row_edits.dart` translates a row action against the latest request.
The previous editor projection can include edits which have yet to reach
the screen. A parked parameter and an active one can share a key and value.
Resolve the displayed occurrence with its enabled state before applying
a toggle, move or duplication. Header edits use the name and live disabled
mask. Bulk replaces only the corresponding section.

Form and Auth compare incoming values with the editor's last output.
An echo of a rapid sequence leaves the focus, composing range and caret
intact. External restores must still refresh changed values even when
the final state matches the frame before typing.

- `RequestRows<T>` shares row editing, bulk mode, variable context and recent
  values. The host editors own header ordering, repeated query keys and
  the parked values of disabled parameters. `KeyValueListDraft` keeps
  duplicate header rows alongside unnamed input. Reconcile them against
  the ordered header map before restoring. A bulk replacement discards
  stale duplicates. The wire and saved map still take the last value.
- `FormDataEditor` owns the full ordered list, including a spare input.
  `HttpRequestConfigEntity.activeFormFields` excludes file rows in Form.
  Count warnings in this projected order and use the same rows for send,
  unresolved names, one-time input, code examples, .http and API documents.
  Saving and switching types preserve the complete list. Row keys follow
  each row object, so duplicate names remain independent. Undo restores
  a row alongside later edits. After disposal it requires the same
  opening, request, form type and remaining fields. Preserve a new
  collection link from the first save. The session draft keeps local
  row values, file metadata, selection and scroll offset without
  controllers or file bytes. Clear the mounted insertion callback
  when leaving the tree. A named row deletion uses an `EditTabForm`
  receipt before offering Undo. Its place among concurrent actions is
  reserved at the gesture. Typing and purely local deletes need no wait.
- `pickRequestFile` covers Binary and Multipart. Match the route, active
  `RequestDraft` (including visit and revision) and current row before using
  the native result or reporting failure. Cancellation is silent. A repeated
  activation of the same draft shares the pending dialog.
- `core/utils/request_conversion.dart` uses `compute` for cURL imports and
  snippet generation at 65,536 UTF-16 code units. Estimate work from the
  URL, body, GraphQL variables, enabled headers, auth and form field names
  and values, including each referenced environment value. Smaller
  snippets render synchronously. Native workers receive the configuration
  without cached response body or headers. Web runs on the current event loop.
  The six generators share request preparation in `CodeGenService`.
  Filter spare rows and unselected attachments before substitution. A real
  name may resolve to the empty string. JavaScript and Python use pairs
  for repeated names. JavaScript also uses pairs for numeric and prototype
  keys. Keep explicit query spelling when inserting
  an API key before a fragment. File comments stay on one line.
  `CodeExportDialog` shows the resolved snippet and a sharing reminder
  inside one scroll area. Copy uses that exact string. A target change
  drops any earlier result and disables Copy until the new result arrives.
  Neither inline nor worker errors include raw request details in the UI.

- URL keyboard and toolbar paste share `smartPaste` with the command palette.
  The URL field inserts ordinary text at the selection. Structured input is
  classified by `SmartPaste.parse` before the single-line editor strips newlines.
  Confirmed edits target the live tab ID. The OpenAPI importer owns the spec
  preview and environment creation requires a name. Pasting never sends.
  Each asynchronous paste owns its draft, visit and URL selection. The
  pending read belongs to one workspace and only blocks a send for that
  draft. A send during the read stops immediately and asks for another
  press when the paste finishes. A new edit supersedes the pending paste.
  Apply a structured change in a single update so Undo restores the draft.
  Stop watching for focus changes when review takes over. Until then,
  moving to any other text or code editor retires a delayed paste even
  after returning to the URL. Clicking SEND itself can move focus without
  authorizing a send of the previous URL.

  `watchBrowserUrlPaste` listens to the current Flutter view's editing and
  semantics hosts only during HTTP URL focus. Compare both value and selection
  with the DOM input. Require a current route, no active IME composition and a
  cancelable paste. Leave plain text, ordinary URLs and unrecognized layouts
  to the browser. Structured input keeps line breaks for Smart Paste before
  the native single-line edit. For a potential object or array larger than
  64 Ki UTF-16 units the event must be claimed before async classification.
  A rejected JSON candidate may fall back to Flutter text insertion.
- HTTP requests and generated code infer a scheme via `withHttpScheme` after
  interpolation. Keep the unresolved template in the editor and history.
- OAuth settings round-trip in the existing auth map via `OAuth2Config`.
  A user-supplied enabled Authorization header wins. Otherwise Get token
  and Send both use `AcquireOAuth2Token` and the shared session repository.
  Generated snippets show a placeholder. See network-and-cookies.md.

- Smart Paste recognizes generated cURL, including the exact script
  omission notice followed by the generated command prefix. The ordinary
  URL change handler also parses direct `curl ` input. `CurlUtils` treats
  `--form-string` and `--data-raw` as literal values. File parts use
  `--form` with separate path quoting inside the shell argument. Form
  decoding distinguishes plus-as-space from a percent-encoded plus.
- The PARAMS/HEADERS/BODY tab bodies live in `params_tab_view.dart` / `headers_tab_view.dart` / `body_tab_view.dart` (with `bulk_mode_toggle.dart` for the bulk key/value paste mode) and are composed by both the split-pane `RequestConfigSection` and the phone `UnifiedRequestPanel` — edit them once, both layouts follow.
- **Content-Type is an editable HEADERS row that follows the body type.** The entity default seeds `Content-Type: application/json`; the BODY selector dispatches `HttpRequestConfigEntity.withBodyType(type)` (never a bare `copyWith(bodyType:)`), which runs `BodyTypeUtils.syncContentType`: an absent or auto-default value (json / x-www-form-urlencoded / multipart/form-data / octet-stream) is rewritten to the new type's default (NONE removes it), a user-chosen value is left alone, a disabled row keeps its flag. Importers (Postman `options.raw.language`, curl `-d`/`-F`, OpenAPI form bodies) materialize the row via `BodyTypeUtils.withDefaultContentType`, since those sources leave it implicit. The wire rule (`BodyTypeUtils.applyContentType`, shared by `RequestSerializer` and `CodeGenService`) makes Dio's implied `application/json` for a header-less raw body explicit so a generated curl never ships without it (curl would otherwise default `-d` to form-urlencoded and Bruno/Postman would import the body as text); code-gen emits `multipart/form-data` for curl/axios (curl appends the boundary; axios spreads `form.getHeaders()` after) and drops it for fetch/requests/net-http, whose form encoders own the boundary.
- **Auto-generated headers (Postman-style):** `AutoGeneratedHeadersSection` (under the HEADERS editor) renders `autoGeneratedHeaders()` (`lib/core/network/auto_generated_headers.dart`, pure) — the implied Content-Type when no enabled row covers it, `Content-Length`/`Host` placeholders, dart:io's `User-Agent` (`default_user_agent.dart`, io/stub gate) and `Accept-Encoding: gzip`, and the AUTH tab's header (value masked). ADD on an overridable row copies it into the editable map (re-enabling a disabled same-name row). Empty for WS/SSE/MCP kinds. Cookie-jar cookies are deliberately not listed (the Cookies manager owns them).
- **The section strips follow the shared `RequestSectionIndex` by RECREATING their `TabController`, never by setting `.index`** — external changes arrive while the instance is offstage in `TabContentStack` with muted tickers, and a muted `TabBarView` warp stalls mid-flight (non-adjacent jumps with the children swapped), showing the wrong section under the right label. Same rule for the phone panel's auto-jump to RESPONSE when a send completes offstage. See docs/architecture/testing.md Rule 3 before touching any controller inside `RequestView`'s subtree.
### URL and row editing continuity

`EditTabText` applies the changed field (URL, body or GraphQL variables) to
the current tab, preserving other queued edits.
Compare for equality inside the handler so rapid
deletion followed by retyping the original URL cannot drop the last change.
`UrlField` watches for divergence with the live controller. On a frame with
several edits it reconciles only the latest state in `didChangeDependencies`.
`_setControllerPreservingEnd` keeps a selection and composing range in the
unchanged prefix during a query edit. A same-turn Enter waits for that exact
visible URL to reach the active tab before preflight. Newer edits invalidate
the pending submission. The URL field stays mounted at the phone breakpoint.

`VariableAutocomplete` uses a layout-aware `OverlayPortal` for the URL
and the variable-aware text fields. Measure the usable area above and
below the field, including view insets and selection handle clearance.
When the viewport changes, the scroll position uses the current metrics
to reveal the selected row with the smallest scroll. A pointer can browse
other rows without moving the keyboard highlight. If it scrolls the
highlight completely out of view, the next acceptance key reveals that
row. A separate press accepts it. Repeats never turn a reveal into an
acceptance. URL history requires arrow navigation before Enter can
replace a URL. Until then, Enter keeps its send behavior. Variable
completion takes precedence inside a token.

`KeyValueListEditor` reuses unchanged key/value pairs in occurrence order,
including identical query parameters. A cleared key or value typed before
its key stays in the local editor. A replacement value gets a fresh
controller and reveal state. `KeyValueEditorRow` preserves the editable
across layout and index changes with a per-field global key. The numbered
keys such as `param_key_0` identify cells. Tests can enter text through a
cell and look up its descendant `TextField` to inspect the controller.

On native platforms, keep the insertion row in the footer of
`ReorderableListView` to omit the list's custom Move actions. A
`GlobalObjectKey` carries the row state, focus and composing range into
the list on the first keystroke. On the web keep the row inside the same
list from the start. Changing its DOM parent under accessibility loses
input after the first letter even though a widget test still sees a
focused field. Verify this in `test/web/launch_test.cjs`. Reject moves
from the empty row on both paths. Keep Tab on key then value before
visiting action buttons on wide and compact screens. Reserve the
normal action widths without painting or announcing inactive buttons
there. Value-first drafts show Delete. When multiple header rows share
a key, do not toggle, duplicate or move either occurrence until the
user gives them separate names. A local edit or deletion still targets
the row's own controller.

`RequestRows` keeps unfinished PARAMS and HEADERS input in an Expando
keyed by the open tab token. The two sections have independent row
and bulk drafts. Deactivation records unnamed rows and their selections.
Restore without reusing a composing range or a focus node. A first save
links the same request and keeps its drafts. A different request, a
changed existing link or a close and reopen starts a new editing session.
The drafts have no repository, clipboard or network representation.

`BulkKvEditor` restores raw text only if its parsed rows still agree
with the current source, including disabled flags. `RequestRows` advances
the last parsed projection on every edit, including before a BLoC echo.
Only a change in those rows can rewrite the URL or headers. A bare key
remains valid. A bare disable prefix or a value without a key stays local.

Record the row edit revision on pointer down. Recheck it at release
for delete, duplicate, enabled, lock, reveal and recent values. A late
input method commit can precede that callback without a rebuild. Menu
items carry their own revision through selection. Do not copy field
contents to check a press. Keyboard and assistive activations still
use the current row.

A stored nameless header or parked parameter consumes a host position.
Track it by controller while it belongs to the request. A local keyless
draft has no such slot. Include stored entries when locating a neighbor
and accept a delete only if the actual header map contains that key.
Feed the same filtered rows into text edits and prefix counts. Only
request editors remove local drafts before encoding. The header map
may then preserve an imported empty key. Only an existing read-only
parked parameter can retain a nameless slot, once per occurrence. A
renamed header follows the regular rules if its key is cleared again.

Resolve clicks against the current row controller so a delete before a
frame cannot redirect a later callback to its neighbor. For a canonical
row, `RequestRows` sends `DeleteTabParam` or `DeleteTabHeader` with the tab
and request IDs. The BLoC captures `DeletedRequestRow` in
`request_row_deletion.dart` from the live draft. Its inverse restores one
slot, the original header mask or parked flag and raw query spelling.
The request may have changed in the meantime. Keep siblings, decline
ambiguous matches and leave closed or replaced requests alone.

The five-second action uses the original tab even when another one is
active. `BulkKvEditor` recognizes a single inserted line in the latest
projection and shifts the selection and composing range around it. It
retains partial lines and spacing. A full replacement still wins.
With no change in the incoming canonical text, keep the local input.

An imported header with an empty name and a nameless parked parameter
have no line in Bulk. Apply a bulk replacement to visible slots in the
live request. Keep hidden entries in order at their original positions
or at the end if the block is shorter. Preserve the header mask. Keep
the original URL bytes if the enabled parameters are unchanged.

Unnamed drafts and duplicate header rows outside the canonical map
can only be restored in the current editor. Keep this action local.
`dismissAppAction` checks its owner after disposal so a pending warning
or newer action stays reachable.

Header flags follow the exact map key, including whitespace during an edit.
A local draft without a key has no map entry and cannot shift a checkbox to
a different header. A disabled-key change still updates the row controls
when the ordered header values have not changed.

The URL and body editors use `TabsState.findTab` when parking their positions.
The active panel projection may already point to another panel on disposal.
Reopening a tab closed during a send uses the same cancellation snapshot
as explicit cancellation, so it can show the previous result without
retaining a running request or the wrong execution metadata.

## JSON code editor

`JsonCodeEditor` (`json_code_editor.dart`) must never set `CodeEditorStyle.codeTheme` — re_editor's built-in highlighter runs in an `isolate_manager` worker whose colored results never reach the paint path in this app, so setting `codeTheme` silently reverts everything to a single color. Highlighting instead comes from a synchronous per-line `jsonHighlightSpanBuilder` wired via the controller's `spanBuilder`. Always build controllers fed to `JsonCodeEditor` with `createJsonCodeController()` — it backs both the request body and response body editors in `request_view.dart`.

### Touch input and physical keyboards

The [local editor package](../../packages/re_editor/GETMAN.md) owns the
delayed mobile blink, the floating cursor animation and edge scrolling.
Retire each gesture when the input connection ends. A second gesture must
not inherit the first gesture's timer or selection. A platform echo for
the previous line must never replace text on the destination line. Accept
the next composition against the current line, even if the keyboard never
echoed the gesture.

The editor's text layout cache follows the rendered rows by paragraph
identity. Reuse the overlap during scroll, release old revisions and
leave undo ownership to the editing controller. A previous frame or
selection overlay can still read a released paragraph. Check reuse and
selection in `code_paragraph_cache_test.dart`. Jumping back beyond a
viewport uses the same row estimates as the scrollbar. Short reverse
scrolls still measure each entering paragraph so a tall wrapped line
does not move the surrounding text. Test both in `code_jump_back_test.dart`.

Test the painted cursor as well as focus. The editor, Find and an input
method can all own different parts of an interaction. Use the target
platform variants and `TextInputClient` messages in
`mobile_editor_caret_test.dart` and `mobile_editor_input_test.dart`.
For physical keys, `code_delete_gesture_test.dart` checks the read-only
boundary, composition and the surrounding Send shortcut.

### Native document index

`indexCodeLines` asks the Rust core for UTF-16 line starts and JSON token
scopes. Desktop runs FFI in a worker isolate. The browser sends jobs to
`web/processing/worker.js` and transfers typed results back from WebAssembly.
Read-only 256-line segments materialize text on access. re_editor copies
the affected segment on edit and keeps the original for undo. Existing
lines use their precomputed scopes with the current theme. A replacement
line or unfamiliar input uses the live highlighter. On edit, adjacent
unchanged pages are sliced as a single range. The editor, completion and
diagnostics share the latest joined text per controller, keyed by CodeLines
identity and line ending. This relies on re_editor publishing a fresh
CodeLines after each edit. A paste creates ordinary pages. The controller
copies the segment wrappers but shares unmodified line lists. Record those
list identities and their offsets in the latest text only. The next edit
can reuse a single slice for each run that is still adjacent. Changed pages
use the current line text, including folded children and trailing empty
lines. Rebuild the map if the line ending changes. Undo revisions do not
retain a flattened copy. The original worker loader remains available on a
rejected job. For A/B runs use
`--dart-define=GETMAN_DART_ONLY=true` in the Flutter build.

### Code folding after an edit

`CodeFoldAnalyzer` streams visible lines from re_editor's segments.
Keep a stack for unmatched delimiters and the first multiline match
per opening row. Emitting end positions in row order preserves the
library's sort order. Mirror its quote and escape rules even for
unfinished input. Prefix comparisons in `code_fold_analyzer_test.dart`
check the pinned default alongside the Getman implementation.

The local `CodeChunkController` also validates collapsed parents by
walking visible segments. A custom analyzer can return duplicate markers
or an unordered list. Match the first marker, publish the original list
and keep invalid parent indexes in document order for bottom-up recovery.
An old analysis cannot expand a newer edit. The cost of actually reopening
many invalidated folds is separate from validation.

### Request-body autocomplete and syntax diagnostics

Large native request bodies and GraphQL variables (at least 64 Ki characters)
use `CodeTextLoader` to prepare re_editor `CodeLines` in a worker before
installing them on the UI controller. The request view shows progress during
loading and a visible error on failure; loading must never write an empty body
back to the bloc. Revisions reject obsolete loads after a new model value,
user edit or disposal. Selection/repaint notifications do not join all lines.
`EditTabText` applies only the edited field on the live tab by ID. Both
GraphQL inputs can publish before the first BLoC notification arrives.
Each `CodeTextLoader` consumes its own edits in order. Echoes leave the
caret and undo stack alone. Another field's pending input never delays a
restored document. An unexpected model value supersedes the queue.

### Clipboard and pending edits

`CodeEditHistoryController` passes keyboard and menu actions through
`CodeClipboard` in `code_clipboard.dart`. During an exchange, bind the
mounted editor, selection, route and pane. A change of selection or
document, even one reversed by Undo, retires the operation. For a cut,
wait for the platform write. A collapsed selection copies one visible
line, so removing a folded header must promote its hidden children into
the document in the same history step.

`RequestClipboardEdit` in `smart_paste_action.dart` binds a URL paste,
body or GraphQL edit, or script operation to the current draft and visit.
Check at pointer down and release, on entry to preflight and after it.
A pending cut or paste blocks sending only that draft. Never queue a
send for a later clipboard completion. On touch screens, Send belongs
to the code editor's tap region while the exchange is in progress.

### Undo, Redo and held deletion keys

The bounded controller wraps re_editor with `CodeEditHistoryController`.
Keep selection, composing range and page references together. A change
of `CodeLines` identity indicates a new text revision except during
explicit fold, unfold or replay. Never join the document to decide.
Reset the package cache to its current value on each document change.
Clear both stacks for external replacements, including response changes.

A revocable operation groups its first revision with the remaining changes.
For continuous input, group the same line until an explicit selection or
caret move, respecting composition updates. Undo and Redo never resume
an old keyboard composition. A real edit during replay starts a new branch.

A local focus listener passes plain and Shift-modified Delete and Backspace
to the normal editor action before repeat information is lost. Only repeats
of the same key with a collapsed caret on the same line can share the first
snapshot. End the hold on key up, a move, a focus transfer, an unrelated
edit, joining lines, selecting text or two seconds without a repeat.

### Formatting and Find

The shortcut and toolbar share `beautifyCodeText`. It reads the cached
document once, skips unchanged output and rejects stale editor revisions
before indexing and applying the replacement. A temporary listener also
detects an edit followed by Undo, which can restore the identical
`CodeLines` instance. The pending formatter leaves Redo available.

`IndexedCodeFindController` serves body, GraphQL and response editors.
Replacing a response clears stale results immediately and reuses the query.
Request text stays editable during ordinary find. `CodeFindIndex` stores
compact UTF-16 offsets. Case-insensitive literal searches share
`findMatchOffsets` with the plain-text window. `unicode_find.dart` and
the web worker fold one UTF-16 unit to one unit before the substring scan.
A character such as İ cannot shift subsequent highlights. Case-sensitive
and regex searches match the original text. One scan runs at a time. Edits,
a different query, closing search and disposal invalidate older results.
The gutter supplies the visible rows. Only those matches are projected
to editor selections for painting. Above 512 visible matches the active
hit alone is painted, and all highlights return as the visible count falls.
Folds skip hidden rows. The full match list remains navigable, including
hits in folded text. The arrows and Enter submit any pending query first.

Explicit navigation reveals even a single folded result. A passive
reindex after a fold or undo cannot reopen the fold or consume Redo.
Both re_editor search shortcuts direct input to the visible Find field.
The field sits outside re_editor's shortcut scope. Handle Escape there
before it reaches a containing dialog and restore the previously focused
editor. While composing a query, leave Escape to the input method.

`FindBar` shares query, count and keyboard controls across both editors.
`AppLayout.findBarMetrics` uses the local pane and text scale to move
navigation below the query when there is vertical room. The editor's
preferred inset and the floating Format button use the same geometry.
In a windowed response, offsets refer to the text slice. After layout,
`LargeBodyFindView` accounts for a leading ellipsis and measures the
active range in the selectable text. It scrolls just that viewport on
a new result or explicit navigation. Ordinary rebuilds respect manual
scrolling.

The finder owns the visible draft separately from the debounced search.
`CodeFindPanel` and `LargeBodyFindView` reuse the draft and focus node.
A viewer switch can happen before the debounce fires. The window scans
its current text on mount, preserving selection. `showPreview` suspends
editor scans for an unhighlighted response. `resumeEditor` indexes the
latest draft on return. Remounting after Tree also resumes an interrupted
search delay. Only an explicit open requests focus. Closing
either bar ends the search for both layouts.

`JsonCodeEditor` skips syntax and variable decoration on lines longer than
8,192 UTF-16 units, and sets re_editor's single-line rendering budget to 16,384.
If that boundary splits a surrogate pair, `codeLinePaintSpan` substitutes
two invisible word joiners at the end of the display span, preserving the
ellipsis. The shared JSON and script controller corrects a caret that lands
between the halves at the cut, including after a vertical move. It skips
active IME composition and leaves the underlying lines unchanged.
The local editor reuses a matching display prefix only for a plain
single-span line with the same style. Width and style changes invalidate
layout. Never replace the controller's source text with this prefix.
A clipped caret can reveal its row once. Retrying a missing caret box
on a visible row can reverse an intervening manual scroll.

The editor displays an ellipsis beyond that budget; the complete controller
text remains available to copy/save/send. These are rendering limits, not
request payload limits. **re_editor 0.10.0 disables its layout limit while find
mode is open**. `LargeLineFindGuard` therefore replaces that viewport with
`LargeBodyFindView` when a document contains an oversized line (including
folded chunks): search scans the full text in a worker and renders a 4 KiB
window around matches. Close/Escape restores the original editor/controller;
the search preview is read-only. Selected text prefills the query only up to
1,024 characters, avoiding a huge single-line search field. The guard owns a
finder only when none was provided, has a distinct controller-keyed global key
for theme reparenting, and ignores selection/repaint/match-result echoes.
See the measured cases and remaining work in
[PERFORMANCE.md](../PERFORMANCE.md). Native `compute` uses isolates; web does
not gain parallelism from these helpers.

`RequestSerializer` delegates raw substitution and GraphQL variable
decode/envelope encode to `text_body_serializer.dart`. Inputs with template
markers or at least 64 Ki characters use a worker. Preflight also counts
active headers, form fields and GraphQL variables.
Only text/maps are transferred, retaining Content-Type and typed invalid
GraphQL-variable errors. Transport/cancellation objects stay with the caller.

`BodyCodeEditor` adds request-only assistance around `JsonCodeEditor`; response
editors keep their existing behavior. `body_completion.dart` computes the caret
context and complete replacement range. JSON documents above 64 Ki
UTF-16 units use a background isolate on native platforms. It locates the
caret and runs the same `BodyCompletionScan` as the browser. On the web,
the scanner first yields to a frame, then resumes even inside strings and
escapes. It checks a 3 ms target between blocks of 4,096 lines or code units,
with a limit of 32 blocks per frame. A block can exceed the target. The
1 Mi-unit document limit still applies. Only the latest pending snapshot
survives a burst. Moving the caret, Escape, blur or a hidden tab invalidates
the pending work. Escape also suppresses a queued refresh before it starts.
Typing a property name in a JSON object,
with or without an opening quote, opens a caret-anchored menu of learned names;
typing `{{` offers variables. Empty property slots still require explicit
activation. Accepting a bare prefix inserts a JSON-escaped, quoted key and adds
the colon only when absent; existing quotes/colons are not duplicated. Bare
prefix detection is restricted to property slots, never ordinary JSON values.
**Option+Space on macOS / Ctrl+Space elsewhere** explicitly opens completion.
Up/Down changes the selected row, Enter or Tab accepts it, and Escape dismisses
it. Acceptance replaces the full token, including a suffix after the caret,
and preserves existing quotes, colons, and paired variable delimiters.

Body completion uses the shared `SuggestionMenuViewport` and
`SuggestionScrollController`. Resolve the caret in document coordinates
and transform it during overlay layout. Respect nested scroll bounds
and keyboard insets. Fit a whole option above or below the caret before
accepting keys. A hidden menu leaves the key with the document. After
a manual scroll, reveal the selected row before accepting it on a
separate key press. Keep the popup in `CodeEditorTapRegion` and bind
a held pointer to its exact suggestion list.

Field matches prefer prefix matches, then usage frequency, then lexical name;
the menu displays at most 50 suggestions. Variable suggestions use the current
`LayeredVariableContext` and existing variable classifiers, including dynamic
variables; secret previews are masked. The learned dictionary contains only
JSON property names and counts, never body values. GraphQL query text uses
variable assistance without JSON field learning.

`BodyFieldDictionaryCubit` is shared across editors through the root provider.
Initial controller contents establish a baseline, so loading/restoring a body
does not itself increase usage. After a text change, a 200 ms debounce compares
new key counts with each name's highest occurrence count observed in this
editor session, seeded from that baseline, and records only positive increases.
Counts never decrease during that session: temporarily malformed JSON, undo,
and later repair cannot inflate usage for occurrences already seen. Pending
additions are flushed when the editor closes. Selection-only notifications do
not learn names. `json_field_extractor.dart`
scans nested objects/arrays iteratively, accepts a complete quoted key followed
by a colon even while its value is unfinished, and decodes escaped keys.
Complete unquoted `{{variables}}` are consumed as opaque values, so later
property names can still be learned without resolving the template.
Learning and completion stop above 1 Mi UTF-16 units per body; dictionary
storage retains at most 2,000 names of at most 255 UTF-8 bytes each (details in
[persistence-hive.md](persistence-hive.md)).

For documents over 64 Ki UTF-16 units, `BodyFieldLearning` keeps the
initial String and first counts it when the user edits. Native builds use
`compute`. In the browser, `JsonFieldScan` can resume even inside a long
token. Each slice checks for newer work after a frame and yields after
roughly 2 ms or 32 steps of 4,096 units. The comparison for more than
4,096 combined names also yields, in steps of 512 on every platform.
A newer revision cancels partial work before publishing any additions.
Changing controller or language invalidates the baseline. Closing an
editor flushes once and the pending count can finish without the widget.

`BodyJsonValidation` adds a clickable **JSON syntax:** advisory showing the
first error's localized category, line and column. If the decoder rejects
a document without giving an offset, `jsonErrorOffset` walks the masked
source with a stack of closing delimiters and no recursive calls. The
decoder remains the only authority on validity. Keep browser-specific
excerpts out of the UI. Clicking the advisory moves the caret to that
location, expanding a folded line if needed. It validates after a 250 ms text
change debounce; selection-only changes do not reparse. Larger bodies are
validated through `compute`, and revision checks discard stale results after
edits, controller replacement, or disposal. Validation checks template syntax:
complete `{{variables}}` can appear inside strings or as unquoted values without
being resolved. It never blocks editing or sending and does not guarantee that
variable substitution will produce valid JSON; see
[environments-and-chaining.md](environments-and-chaining.md).

### Editing when height changes

`RequestEditorLayout` lets the controls above or below a pane scroll
when showing their natural height would squeeze out the editor. Keep
both sides mounted through a resize. `_RequestFrame` reserves more
toolbar space when focus enters the URL. Section selectors, body type
controls and validation messages each use their own local constraints.
Measure space in theme rows and allow for text scaling.

`RequestInputScrollController` checks the old viewport before a
focused field gets recycled. On a height change it keeps the previously
visible caret in view, accounting for changed row heights after layout.
The body supplies the code paragraph's local caret. With two GraphQL
panes, the outer viewport follows the lower one only when focus and the
old scroll position agree. Leave a reader who has scrolled away alone.
The request height cases in `request_view_test.dart` exercise the first
frame, including keyboards, an existing response and 200% text.

## Request/response split

`Splitter` previews each pointer delta against the latest local value, including
multiple movements between frames. In `request_view.dart`, `_localSplitRatio`
holds this preview in a `ValueNotifier<double?>`. Release commits the value to
`SettingsBloc` via `UpdateSplitRatio` and clears the preview. The sidebar in
`main_screen.dart` follows the same pattern with `_localSideMenuWidth`.

Escape or a canceled pointer clears the preview through `onCancel`, keeping
the saved geometry. `TextFieldTapRegion` preserves the editor selection during
a drag. Tab can also focus a divider directly. Unmodified arrows on its
resize axis apply and commit a step based on the theme's control spacing.

`settings.splitRatio` is clamped to `[_splitMin, _splitMax]` (0.1..0.9, both constants in `request_view.dart`) on every drag update; the flex math (`_ratioToFlex`) multiplies by `_splitFlexUnits = 1000`. The clamp is what stops a pane from being dragged to zero width/height — preserve it if you touch this code.

## Response pane

`json_tree_filter.dart` counts matches even after the reveal budget runs
out. It stops building paths for further matches. The expand-all planner
can stop as soon as it knows the node limit is exceeded.

The filter result bounds the work to project a wide array. Select the
relevant indices in source order. For objects walk keys in source order
and test full paths to disambiguate punctuation. Descendants of a matched
branch still obey expansion. Resolve path strings lazily for ordinary rows.
A language change invalidates the translated depth marker.

Key each visible tree row by the parent path and its own key or index.
This prevents a held gesture from moving to another path on expansion.
Remember the focused row's identity and look it up only on structural
changes, avoiding a second path map or eager path allocation. Keep the
menu's focus distinct from the row's activation.

`_TreeScrollController` remembers only the paths and displacements of
visible rows. Keep one snapshot for the unfiltered tree and one for
the current refresh. A new list position is seeded before layout when
the query or document changes. Drop paths that disappear even if the
next scan supersedes a pending one. A changed filter starts at zero.
Do not apply a delayed scroll after a clear. Discard pending counts
and disable expansion actions until the result matches the active query.

The response pane is a shell (`response_section.dart` → `ResponseSection`) over per-tab views under `tabs/presentation/widgets/response/` (`ResponseBodyView` + private `_BodyModeToggle`, `ResponseHeadersView`, `ResponseCookiesView`, `ResponseTestsView`, `ResponseMetadataItem`, `ResponseHistoryTimeline`). `ResponseBodyView` carries Copy + Save-to-file (`saveJsonFileWithFeedback`, json/txt) over `_copyableText()` (the full displayed body: raw before prettify, formatted afterward, including the large-body cache).

### Response body modes

`_BodyModeToggle` is a 3-segment PRETTY/RAW/TREE switch (keys `body_toggle_*`). TREE renders `JsonTreeView` (collapsible, virtualized) and is only enabled when the body decodes to a JSON object/array under `kLargeResponseViewerChars` (the decode is cached in `_decoded` so the tree keeps its expansion state across rebuilds). Each tree node offers Copy value and Copy path (a JSONPath built by `core/utils/json_path_builder.dart`). Response captures are JavaScript in SCRIPTS using `gm.response.lookup/header/text`; there is no Rules extraction action.

`_ResponseDocument` memoizes work for one mounted sub-threshold response.
It shares the decoded tree, formatting and the distinct original/formatted
line indexes across mode changes. Superseding the document drops that cache.
The viewer calls `replaceCodeText(recordUndo: false)` to clear the read-only
editor's Undo stack. Request editors retain their normal Undo behavior.
RAW toolbar actions use the source string to preserve line endings. Copying
an editor selection still follows the editor's native convention.

### Read-only editor accessibility

`ReadOnlyCodeSemantics` exposes a static value for the visible PRETTY
and RAW text. Read laid-out paragraphs in the gutter during the semantics
pass. Account for wrapping, folding, Find and both scroll axes. Stop at
4,096 UTF-16 code units without splitting a surrogate pair. No second
document, focus change or live region is needed. Keep response content
out of control names, hints and editable values surfaced by `getman_ui`.

### Large response rendering

Bodies over `kLargeResponseViewerChars` start in a virtualized plain-text preview
(`kLargeResponsePreviewChars`). `LargeResponseTextView` uses `ListView.builder`
with at most 4096 UTF-16 units per text layout, including unbroken JSON strings.
`large_response_text.dart` computes chunk boundaries off the UI isolate, preserving
newlines, CRLF and surrogate pairs. Selection copies preserve chunk boundaries;
select-all copies the entire displayed document, including unmounted chunks.
Toolbar Copy/Save always uses the full body, even during the shortened preview.
On the web, Flutter's native context menu mirrors only mounted chunks.
After Select All, a right-click on response text installs a single-use Copy
handler in that Flutter view. It checks that the range still selects the
same Flutter mirror and the viewer still has focus. Other selections,
editors and unrecognized DOM layouts retain browser behavior. Dismiss
the handler on further input, focus loss, hide, disposal or a new body.
Both regular and opt-in formatted responses prepare editor lines at 64 Ki
characters in a worker. A newer response invalidates pending work before
it can replace controller text or change the selected mode.

PRETTIFY ANYWAY and `alwaysPrettifyLargeResponses` use
`JsonUtils.prettify`. FORMATTING… disables duplicate requests. Results
are checked against response replacement and disposal. `kMaxHighlightChars`
limits editor input, including expansion after formatting. Above that
limit the virtualized viewer shows FORMATTED if the text changed and
ORIGINAL TEXT otherwise. Keep the unmodified source for Copy/Save when
an editor normalizes its newlines. Size always uses the original response
and `formatResponseSize`, the same cached computation as the summary.

The native and WASM formatter can emit a bounded prefix on its first
pass. Past the staging limit it continues counting and checking syntax.
Only a complete document within budget gets a second pass into an exact
reservation. Validation (operation 11) emits no text. Count the closing
delimiter and include the two ABI length words in reserved capacity.

`DocumentTask.previewJson` (13) calls the existing pretty kernel (1).
A successful call that declines the input returns an empty string so
`JsonUtils.prettify` can immediately keep the source. A missing worker
or library returns null and uses Dart. Keep the strict pretty and minify
operations separate for callers such as the toolbox that report errors.
The Dart fallback counts and validates the JSON before allocating output.
Both input and output have a limit of 64 × 1024 × 1024 UTF-16 code units.
Values at depth 256 can be leaves. Deeper values, invalid input or excessive
expansion return the exact original for the viewer and Beautify. The
Developer Toolbox uses the throwing version for Format and Minify. Each
path copies number and string tokens verbatim and retains repeated keys.

A tab can keep its response after the BODY page is evicted. Let
`_OwnedBody` in `response_section.dart` create and dispose the editor with
that page. A caller that supplies its own controller retains ownership.
`installReadOnlyDocument` also releases the flattened search snapshot,
Undo and the separate `preValue` that re_editor keeps after notification.
When moving to a different viewer, `_WithoutEditor` checks the mounted
revision after the frame before dropping its pages. A newer document or
a return to text in that frame wins. A pending or cancelled send keeps
the old document and selection.

Avoid editing an outgoing controller during teardown. The mobile read-only
editor hides the insertion caret. Focus and selection remain active.
Desktop keyboard navigation retains the caret. Find searches the full raw or
formatted body; its window builder binary-searches sorted match offsets and
visits only matches intersecting the bounded window.

Cut preview text before a split CRLF or UTF-16 pair. Reuse the chunk index
for the same full text across Find queries and preserve the reading position
when closing Find. Applying a formatting preference to a small response
must leave the current selection alone. Check the current document identity
before accepting a manual format or a selection from a previous preview.

### Bounded response comparison and CSV previews

The comparison picker excludes the displayed timeline entry by
`viewedHistoryEntryId` (defaulting to the newest entry) and skips placeholder
bodies. Equal-valued responses from different sends remain comparable. The
picker and time-travel menu share newest-first numbering. `ResponseDiffView`
uses one scrollable viewport for the summary, header changes and body.
Separate sliver lists build header and body rows on demand.

Response comparison passes only body strings to a `compute` worker: formatting
preflight, line splitting and exact LCS computation stay off the desktop UI
isolate. Raw-identical bodies skip formatting/LCS. `LineDiff` strips a common
prefix (identical line lists are linear), then permits at most 1,000,000 uint32
matrix cells (about 4 MB); larger changed ranges raise `LineDiffBudgetExceeded`.
Small comparisons retain their exact LCS tie-breaking and replacement order.
`ResponseDiffModel.tooLarge` covers raw/pretty bodies over 512 Ki UTF-16 units,
conservative JSON indentation expansion over that budget, and excess LCS work.
The view says “Responses exceed the inline diff size or complexity limit.”
Status and header summaries remain available. Flutter web's `compute` runs on
the main event loop, so these explicit work bounds remain necessary there.

`CsvResponseView` caches one `loadCsvPreview` future per byte-buffer identity.
`csv_preview.dart` runs UTF-8 decoding (malformed bytes tolerated) and the pinned
comma CSV decoder in 16 KiB chunks in a worker. It retains the header and first
500 body rows while counting every logical row, including quoted newlines;
extra memory beyond the input/preview is one row plus a chunk, not the complete
decoded string/table. First frame says “Loading CSV…”. Rebuilds reuse the parse;
response replacement hides stale rows immediately, including while offstage,
and FutureBuilder ignores late results after replacement/disposal.

### Reading a replacement body

For a new JSON body in TREE mode, keep the tree mounted while decoding,
hide stale rows, then reconcile manual expansions and the visible anchor by
JSON path. Array indices are positional. Filter-only expansions stay separate
from manual ones. Escape clears a focused tree filter. The large text viewer
rescans an active query against the replacement body, keeping the match
ordinal where possible. Both text finders leave the send shortcut to the
parent and use Enter or Shift+Enter for navigation.

Check the search generation when a worker resolves and before fallback
work begins. In `resolveFindOffsets`, null means unavailable and an empty
list is a successful search. Native isolates receive data only. A submitted
native scan can finish after dismissal, so the receiving controller also
checks the generation. Large response Find invalidates a scan on close,
even before disposal. Restart if reopened during that same frame.

When remounting a valid TREE into an empty response controller, retain
the formatted string for Copy and Save without indexing editor lines.
Use the same line endings as PRETTY. Never serialize the decoded tree to
recover the source text. Keep the raw body available while work is pending.
Invalid JSON, a changed response or an explicit switch back to a text
mode must still take the normal editor path.

### Response media and PDF ownership

The network reader captures the final format and an allowlisted filename
extension in `HttpResponseEntity.media`. Use `mediaForDisplay` for both
PREVIEW and file names. It never stores a resolved URL. A stored marker
can identify a missing preview when Content-Type is generic. The text of
a stored response takes precedence over a later change to the request URL.

`_Preview` in `response_media_panel.dart` mounts a viewer only when its
response page is selected and its tab is on stage. This defers image, HTML,
CSV and PDF work too. An already open viewer can stay mounted across
visits. A hidden replacement retires the previous one by byte identity
or viewer type, even for a reply with the same size.

Each mounted image preview owns a share of its buffer's cache entry.
A hidden view with a paused listener still counts. The last owner evicts
only the private `_ResponseImage`, including pending decodes. A separate
`Image.memory` using those same bytes keeps its own entry. Key the pixels
by byte identity and leave pan and zoom in the parent.

Each `PdfPreviewController` leases one document. Drop late view callbacks
after disposal and wait for in-flight operations before releasing textures,
pages and the document in order. Returning from RAW gets a new controller
even for the same bytes. Use the save fallback on Windows where pdfx 2.11.1
cannot safely render PdfViewPinch.

### Temporary audio and video previews

Hive omits media bytes. Native playback needs a file. `MediaResponseView`
owns a load number, checks it after the write and again after opening,
and waits for player disposal before deleting a preview. A stale failure
does not cover a newer player, even after a return to the same byte buffer.
Only a visible reply starts a file write. Leaving during a write releases
the completed file without starting a decoder. Check visibility and the
latest load again on return.

`MediaPreviewTab` combines BODY selection and the unified RESPONSE selection.
`TickerMode` accounts for hidden workspaces. A visible split stays active.
An operating system hide suspends playback even in fullscreen. Losing focus
while still visible leaves it alone. `MediaPreviewPlayer` invalidates pending
play commands on hide and retires the preview on a rejected pause. Returning
does not authorize playback without a fresh press.

`media_temp_file_io.dart` reserves a unique name with exclusive creation.
The player holds a lock on a separate marker until disposal, so another
instance can sweep orphaned files without opening a busy decoder's file.
Avoid opening markers for this process, even from a different isolate.
On POSIX, closing another descriptor can release a process lock. A reused
process ID can delay collection. If locking is unavailable, show the
binary save card before writing any media bytes.

Sweep on first use and at the next write after 24 hours. Old timestamped
files without a lock and orphan markers without a file get 24 hours of
grace. Skip unknown names, links and unrecognized media without markers.
There is no background timer. Manual saves outside the cache are independent.

### Find-everywhere, word wrap, media actions, bug reports (C1–C5)

`ResponseBodyControls` keeps find, wrap, copy and file save in the toolbar.
**More actions** contains Compare response, Save as example (linked tabs only)
and Copy as bug report. Comparison targets are resolved when the menu opens
and refreshed on selection to avoid scanning history on each editor rebuild.

`ResponseActionTarget` records the tab opening, timeline entry and
response identity. Check it in the original menu entry and again on
button activation, including the interval between a state change and a
frame. A visible split pane can be clicked before it gains focus.
`Compare response` also checks the route and tab selection after the
picker and the diff. Once the example prompt opens, it owns the snapshot.
Header and cookie rows pass the original row index through `RowCopyScope`
to `HoverCopyRow` so a held tap cannot follow a filtered list position.
Keep response text and cookie values out of widget keys.

`ResponseReadingPosition` stores a reading position per tab opening.
Associate it with the timeline entry and a weak token for the response.
Do not retain the tab, response, decoded tree, editor or controllers.
The default controller restores BODY, HEADERS or COOKIES when remounting.
A fresh script error still selects CONSOLE. PRETTY and RAW store
unfolded selection, wrap and both scroll axes for a normal text body.
Restore after the same document is ready and clamp to current extents.
Header and cookie filters keep at most 4,096 UTF-16 code units of query
text on removal. An oversized filter and its offset are discarded together.
Only the explicit toggle requests keyboard focus. A mounted table still
keeps its filter when comparing results or sending again.

On removal, sample the response Find draft, field selection, match ordinal
and the snippet offset (if open). A remount rebuilds the index on demand.
Restoration must yield to newer typing, a manual caret or scroll, dismissal
and any change of response. Never restore focus or composing ranges.
A TREE reading position holds its filter and filtered and unfiltered scroll
offsets. Preserve up to 128 manual expansions and 128 filter collapses,
each set bounded by 4,096 UTF-16 code units. An oversized set returns to
the usual defaults in full. Copy the short query and paths out of any
source string, including on the web. Find and TREE each cap the query
at 4,096 UTF-16 code units on removal. No index, JSON nodes, document
text or match lists belong in the reading position.

- **Find everywhere**: `ResponseBodyControls` — the shared find/copy/copy-as-bug-report/save-to-file/compare/save-as-example action row used by both the small and large body views — only renders FIND when the caller passes `onFind`, because dispatch is per-mode. PRETTY/RAW text bodies under `kLargeResponseViewerChars` route FIND to the editor's `CodeFindPanel`; TREE mode focuses the toolbar's filter field, backed by `json_tree_filter.dart`'s pure `filterJsonTree` (auto-expands matches + ancestors, capped at `kTreeFilterMaxRevealedNodes` revealed nodes) and `planExpandAll` (falls back to a depth cap on trees over `kTreeExpandAllMaxNodes` so EXPAND ALL can never freeze the UI); large plain-text bodies get `LargeBodyFindView` — match offsets are scanned off the UI isolate (`compute` over `plain_text_find.dart`'s helpers) and only a `kPlainTextFindWindowChars` window around the current match renders highlight spans, so per-navigation rendering is bounded; the initial scan still scales with body size. HEADERS/COOKIES tables get their own `ResponseRowFilterBar` (a magnifier that expands into a filter `TextField`), since `ResponseBodyControls` only renders on the BODY tab. The query and field belong to the same table instance, keyed by tab ID. Escape closes the focused filter, and an empty response unmounts it. Filtering reuses parsed rows and leaves COPY ALL unfiltered. Highlight colors are `AppPalette.findMatchHighlight` / `findMatchActiveHighlight` (all themes).
- **Word wrap**: a text-modes-only toggle in `response_body_view.dart` (PRETTY/RAW); TREE and the media viewers are unaffected.
- **Media action cluster (C4)**: `ResponseMediaPanel` (image/video/audio/pdf/csv/html/binary) carries the same `ResponseBodyControls` cluster as text bodies — SAVE TO FILE (raw bytes), SAVE AS EXAMPLE, COMPARE, and COPY (gated to csv/html, the only text-representable media kinds).
- **COPY AS BUG REPORT (C5)**: `BugReportComposer.compose` (pure, `core/utils/bug_report_composer.dart`) builds a markdown bundle — the resolved request as a curl block (via `CodeGenService`), response status/duration/size, headers, and body (truncated at `BugReportComposer.kBugReportBodyMaxChars`, 50 KB). `{{var}}` values are resolved before formatting, but any variable whose key is flagged secret — in env **or** collection-scoped `secretKeys` (env overlays collection, same layering as send) — resolves to `BugReportComposer.kSecretMask` (`•••`) **before** substitution, so a secret never reaches the bundle regardless of where it's interpolated (URL/headers/auth/body). The menu action in `response_body_controls.dart` gathers the live variable chain and calls `compose()`, then copies the markdown to the clipboard.

## Panels (virtual-desktop workspaces for tabs)

`TabsBloc` calls its injected panel name formatter when the first
workspace opens, a new panel needs a name or a user clears a name.
Choose the first available number in the current language. Exclude the
panel being renamed. Existing names are user data and survive language
changes verbatim.

`TabsBloc` is panel-aware. `TabsState` holds `List<PanelEntity> panels` + `String activePanelId` and exposes `tabs`/`activeIndex` as the **active panel's** view (`TabTransitions.withPanels` recomputes it for structural edits, while `withTab` preserves selection and split membership on content edits) so all tab widgets keep reading `state.tabs`/`state.activeIndex` unchanged. `PanelEntity {id, name, List<HttpRequestTabEntity> tabs, activeTabId}`.

Invariant enforced in the bloc: always ≥1 panel (`RemovePanel` on the last is rejected). A panel **may be empty** (zero tabs) — closing/moving out its last tab, or `AddPanel` itself, leaves it empty with `activeTabId == ''`; the UI then shows the `EmptyTabsPlaceholder` ("NO OPEN TABS"), exactly like the pre-panels zero-tabs state. There is **no** auto-seed (the old `_ensureNonEmpty` floor was removed — don't reintroduce it).

Events: `AddPanel` / `RemovePanel` / `RenamePanel` / `SetActivePanel` / `ReorderPanels` / `MoveTabToPanel` / `MoveTabToNewPanel`. Active-panel-scoped tab events (`AddTab`, `SetActiveIndex`, reorder, close, duplicate) early-return when `panels` is empty (pre-`LoadTabs`); in-flight sends + `UpdateTab` resolve their tab **across all panels** (`_findTab`/`_replaceTabAcrossPanels`) so a request started in a non-active panel still lands in its tab.

Persistence: per-panel tab order = `PanelModel.orderedTabIds`; panels store only **ids** (tab entities stay in the `tabs` box, typeId 2). Panel order + active panel live in the `tabs_meta` box under keys `panelOrder` / `activePanelId`. `LoadTabs` wraps pre-panels installs into a single seeded `"Panel 1"` (legacy migration) and persists it.

UI: `PanelSelector` dropdown in the tab strip (desktop/tablet/phone) + folded into `TabSwitcherSheet` on compactPhone; moving tabs via the `MOVE TO PANEL ▸` tab context-submenu + long-press-drag onto the selector; the close-panel save flow is `closePanelWithSavePrompt` (widget-layer coordinator: discard-all vs review-and-save one-by-one) — call it with a context **below** `MaterialApp` (the root navigator's), since dismissing the selector overlay unmounts the row context. The tab strip is rendered by `TabStrip` (`tab_strip.dart`) + `request_tab_chip.dart` (`RequestTabChip`).

The desktop strip tracks the selected id, its visible position, the theme's
tab width and the viewport width. The expanded label fills `tabMaxWidth`.
Collapsed siblings occupy zero width. An unrelated rebuild should leave
manual scrolling alone. Both horizontal strips use `HorizontalWheelScroll` to
offer a vertical-wheel fallback through Flutter's pointer signal resolver.
Trackpad and Shift+wheel gestures that Flutter consumes move the list once.
See `tab_strip.dart` and `main_screen_boot_test.dart`.

The tab body precedes its close or unpin action in keyboard traversal. A
completed right-click opens the clicked tab's menu. The context menu key or
Shift+F10 targets the focused tab. Neither gesture selects an inactive tab.
A route-local `OverlayPortal` anchors the hover card to the current chip
and its live label. Start the 500 ms delay on pointer motion. Only an
active hover observes focus, lifecycle and metrics. Remove it on a tab
close, press, scroll, Tab or Escape without consuming the key. Keep the
full title in semantics, even when the chip is shortened or the window
cannot fit a preview.

Two completed primary clicks in empty space create a tab.
Dragging, canceling or scrolling breaks the pair.

A confirmed close follows the tab id across a panel switch or scroll that
recycles the chip during its animation. Recheck the live request before
removal so a subsequent edit keeps that tab open. Reduced motion skips the
close animation, hover tween and automatic scroll animation.

On compact phones, the panel counter opens the switcher even for a
loaded panel with no tabs. Its panel chips use the same close coordinator as
the desktop menu. The centered label selects immediately. A second tap on
the same label inside Flutter's double-tap interval opens rename. The pencil
renames without activating the panel. Keyboard traversal reaches the label
before either action and repeated Enter presses only select. Bring the
active chip into view on mount or a panel change. A tab tap dispatches
`ActivateTab` by id. Reorders carry the source panel id, with the reorderable
list keyed by that panel.

`PanelActionOrigin` captures the visible panel id, name and
`TabsState.workspaceOpening`. The selector and compact switcher pass it
through the gesture and dialog. `promptPanelRename` keeps a rejected
draft open. `TabCloseReview` checks the panel separately from the tab
plan, including for an empty panel. A group review can survive a panel
rename. Recheck the origin in `RenamePanel` and `RemovePanel` before
mutation and return the in-memory decision while persistence continues.

`WorkspaceReorderableList` captures the visible order on primary press.
Accessible moves use the order shown by the list. Recheck the source panel,
pin boundary and opening of each tab when the drop completes and again
in the event queue. A panel drag checks panel order independently of the
contents of the panels. A new `TabsState.workspaceOpening` on successful
reload invalidates the previous panel order even with identical ids and no
tabs. Neither order stores request or response data.
Keep the snapshot through the return animation, including a second touch.
Invalidate only the interrupted list when a drag proxy still owns a row.
Panel selection and incoming responses can change while a move is pending.

`EscapeDragRegion` cancels the pressed pointer when Escape is pressed during
a tab or panel drag. The first Escape keeps the menu or sheet open, allowing
a second Escape to dismiss it. The handler is detached on release or cancel.

Shortcuts: **Cmd/Ctrl+Shift+N** new panel, **+Shift+] / +Shift+[** next/prev panel, **+Shift+1–9** jump to panel N.

## Dirty tracking

`TabDirtyChecker` (`lib/features/home/domain/usecases/tab_dirty_checker.dart`) is registered as a lazy singleton and exposed to widgets via `RepositoryProvider`. Widgets read it with `context.read<TabDirtyChecker>()`. It is tab-centric:

- If the tab is linked to a collection node, compare `tab.config` with the saved node's config.
- Otherwise compare with the default `HttpRequestConfigEntity(id: tab.config.id)`.
  A newly seeded first-run tab can also match the complete built-in GET
  sample. `hasSampleBaseline` remembers this origin across ordinary edits,
  Undo, reopens and reloads. Duplicating, changing identity or linking a
  tab does not transfer the exception. An old request with the same URL
  has no marker and remains protected. Save all skips the clean sample.
  Explicit Save in the editor can still add it to a collection.

Consumed by the tab close/save flows: `request_tab_chip.dart` (close / close-others confirms), `panel_close_coordinator.dart` (close-panel save prompt), and `request_view.dart` (SAVE-to-collection).

### Save while the editor or destination changes

`TabsState.openings` keeps a token for each live tab. Moving the tab
keeps the token. A close and reopen or a workspace reload renews it, even
if the tab ID, request ID and edit count match. The map lives in memory.

`saveReviewedRequest` first reads the draft through `PrepareTabSave`, in
tab event order. A regular save includes edits through confirmation. A
Playground promotion needs the reviewed revision. Reject a changed opening
or association in either case. A later edit on an existing link stays dirty.
A new link needs acceptance from the collection, then a second check in
the tab queue. Reserve only one new link per opening while that runs. If
the tab changes after acceptance, keep the separate copy and warn the user.
Panel review still confirms the local write before removing drafts.

Capture `CollectionsState.workspaceOpening` before the name prompt,
panel review or Save all. Check the same opening in the collection queue
and again before linking a new copy. Even identical saved requests can
belong to different Git branches. A pending Save all only coalesces
repeats in its own workspace. A fresh Save can target the new workspace.

## Temporary tabs, versions and response comparisons

Request Playground starts a tab with fresh tab and request IDs. Its
`playground` source supplies variable scope without linking collection writes.
Ignore it when persisting panels, flushing tabs, recording history, saving
versions and remembering closed tabs. Save as new promotes it to a linked
tab. Duplicate retains the original Playground source and variable node.
Give each copy independent IDs. Skip immediate writes as well as debounced
ones. The full desktop command opens a copy from another panel via
`StartPlayground.expectedPlayground`, validating the source before opening.
A saved tab and older duplicates have no reliable temporary marker.

Apply restores the config into the source by ID, keeping the source's
identity and response. Real sends still run scripts and use the cookie jar.
Capture both open revisions before confirming Apply or previewing a merge.
Discard checks the copy only, so it still works if the source has closed.
A temporary copy that became a saved request is ineligible. The final
TabsBloc handler validates the opening, link, edit counter and request ID
after earlier queued edits, including an edit followed by Undo. A response,
selection change or reorder alone leaves the review valid. Commit and
detach synchronously. Follow the original only from the active copy,
before awaiting persistence, so a later selection always wins.

Request Time Machine snapshots the previous config before a burst of edits
(three seconds of inactivity separate bursts), a send, revert or restore.
Named checkpoints take precedence at the 20-entry cap. The dialog uses the
response diff renderer over request documents. Restoration changes editor
state only. Both features are available from the tab menu and command palette.
Full and partial restores check the destination revision in the editor
queue. Rejection keeps the timeline open. Clearing versions instead checks
the ID and the displayed list in the storage queue. A new checkpoint
invalidates the confirmation and refreshes the list. Changing just the
body cannot retarget this action. See persistence-hive.md for receipts.

ResponseTools loads a per-config reference for the displayed response.
The flag opens the dialog immediately. It awaits the in-flight read before
enabling changes and lets the user close at any time. A failed or stale
comparison cannot offer to overwrite an unseen reference. The automatic report
compares status and text, walks JSON objects without regard to key order,
compares arrays by index and limits output to 100 paths. A slowdown needs
both 100 ms and 20 percent. The full diff also includes headers.

## Groups, request editing and response navigation

EditorLibraryCubit stores group names by stable tab ID. GroupRow toggles
visibility of inactive chips only. Keep strip positions intact for drag
and keyboard shortcuts. Snippets are named body, GraphQL, header or
script templates. Header merges compare keys case-insensitively.

Treat an unread editor library as unavailable. Offer Retry in the current
library dialog and the workspace. Snippet edits compare the original name
and contents with the current record before saving. A conflict keeps the
draft and offers a new name. Protect held gestures across replacements and
tie Undo to the latest deletion. The snackbar owns the removed contents.
See [editor library persistence](persistence-hive.md#editor-library).

The timeline interleaves checkpoints and automatic snapshots with recent
response events. Selecting a send uses ViewResponseHistoryEntry. Partial
restore and Playground merge share changedParts and mergeRequest. Query
strings and disabled parameters travel together. A selective apply uses
the current source ID, records its previous config and closes the copy.

Send, Enter and the shell shortcut share `dispatchPreflight`. Manual checks run
the same validation and never send. `checkRequestFields` checks enabled inputs
against the captured variables and inherited headers. Large inputs and
templates use a worker on desktop. Diagnostics keep only field identifiers,
template names and coordinates. A warning opens the relevant editor or
focuses the URL. Only a separate explicit approval continues the send.

Repeated input during the same check is coalesced. The snapshot must still
match before offering an override and before dispatch. Leaving the tab or
panel invalidates the attempt even if the user returns while validation is
running. The send event also carries the approved configuration so an
intervening queued edit cannot inherit that approval.

Response insights use the retained tab history and the same byte counts
as the status ribbon. The pagination navigator accepts same-origin GET
links and selected JSON pagination conventions. Following a link creates
a temporary Playground editor with the original variable scope.

## JSONPath projection

**More actions → Filter with JSONPath** opens an isolated response snapshot.
`JsonPath.project` accepts the scalar lookup grammar plus `[*]` and `.*`.
The output is a JSON array. Missing keys are skipped and matched nulls retained.
Projection stops at 1,000 complete matches, 128 Ki UTF-16 units of output or
250,000 node visits. Inputs above 8 Mi UTF-16 units and queries above 4,096
units or 128 segments are rejected. Closing the dialog leaves the original
editor, history and exports untouched. Singular script lookups are unchanged.

The completion pass reuses the projection walker. `JsonPath.suggest` visits
up to 2,048 nodes, samples 32 matched parents and inspects up to 512 keys.
It returns at most 12 distinct suggestions, formatted by `JsonPathBuilder`.
The dialog debounces text and caret changes for 180 ms. Submissions and
suggestions each have one running job and one replaceable pending job.
Reject stale completions and gestures even after an edit back to the same
text. Moving the caret invalidates suggestions only. Esc consumes visible
suggestions first. After 250 ms the search icon shows progress in place.
`PendingMotion` stops animation for inactive windows and reduced motion.

Each dialog owns one `ProjectionSession`. A `JsonProjectionDocument`
decodes lazily and remembers malformed input separately from JSON null.
Only the parsed tree stays in the worker. Keep complete matches within
the output budget by stopping the Dart encoder when a match overflows.
The inline path avoids chunk overhead for small documents.

Above the inline range (65,536 units on native, 131,072 on web), the first
query starts a private isolate or browser Worker. It processes requests
in order, returning only a bounded projection or suggestions. Closing the
dialog terminates the worker and resolves any pending callers without a
local retry. Worker startup or delivery failure while the dialog is open
uses the same evaluator locally. See [BUILD](../BUILD.md#web) to regenerate
the offline worker after changing the evaluator or message format.

## GraphQL editor assistance

**GraphQL explorer → Load schema** also builds a session-only `GraphIndex`.
`GraphEditorCubit` retains the last four tab indexes. A scope fingerprint
includes the URL, effective auth, enabled headers and variable values. Closing
a tab drops its schema. The query editor uses `graphql_completion.dart`
to track parent types across nested selections and inserts plain field names.
Explicit introspection requests argument defaults. A non-null argument is
required only when no default exists. Suggestions omit supplied arguments
and filter declared variables by type, list nesting and nullability within
the current operation. The first missing argument or unknown field produces
an advisory warning. The scanner skips comments, quoted content and
unresolved spreads. It does no general literal validation or fragment expansion.
Queries above 65,536 UTF-16 units skip the scan. Editing never triggers
introspection.
