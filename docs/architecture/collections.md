# Collections — the folder/request tree

> Deep-dive for the collections feature (the tree of folders/requests), saved examples, and the git-friendly workspace mirror. Loaded on demand — see the routing table in CLAUDE.md. For "where is X" lookups use docs/CODEMAP.md. Git *workflow* (branches, review, PRs, conflicts) is in docs/architecture/git-sync.md.

The collections tree is an immutable forest of `CollectionNodeEntity`.

## Pure tree mutations

All mutations go through **pure** `CollectionsTreeHelper` functions (`addToParent`, `removeFromTree`, `renameInTree`, `toggleFavoriteInTree`, `updateConfigInTree`, `describeInTree`, `sort`, `findNode`). These never mutate input.

**Parent lookup.** `CollectionsTreeHelper.isFolderDestination` verifies every
ancestor up to the root. A request cannot contain a visible folder. Creation
can fall back to the root when the intended folder disappears. Moves recheck
the target before detaching anything. A missing target, a leaf, an unreachable
folder or a cycle leaves the source intact. The menu and local command handler
wait for the BLoC decision. Restore uses the closest surviving visible ancestor.

**Sort order:** favorites first, then folders, then leaves, each group alphabetical.
The storage owner sorts the initial snapshot. The private read-only list
type `_OrderedNodes` survives the isolate transfer, so the BLoC can skip
sorting that snapshot again. Path edits retain unchanged sibling identities
and reuse sorted child lists.
Always replace the ancestor chain when changing children.

## Drag-and-drop

Implemented with **typed** `Draggable<NodeDragData>` and `DragTarget<NodeDragData>` (the payload type lives in `node_drag_data.dart`), **not** a bare `Draggable<String>`. Drop on root goes via the outer `DragTarget` at the list level (`collections_list.dart`); per-row targets and the drag handle live in `collection_node_row.dart`.

`CollectionsListSession` survives a change between drawer and inline menu.
It retains manual expansion, the pre-filter expansion snapshot and the last
linked ID. Rebuilding reads the live forest. Reveal a changed active link,
but leave a manually scrolled tree alone if the link stayed the same.

The tree owns one `EscapeDragRegion` so the gesture remains cancelable if the
viewport recycles its source row. Escape cancels the press before release.
A row consumes a drop even when the destination is invalid, preventing an
accidental move to the root. Recheck the destination by id on release and
skip moves to the existing parent. Only the list's empty space accepts
intentional moves to root outside a row.

`AppLayout.treeIndent` bounds indentation in deep folders so the request,
saved-example disclosure and menu remain reachable in a narrow sidebar.
Selection reserves a constant border inset. On desktop, a completed
right-click opens actions at the pointer. The context menu key or Shift+F10
opens the focused row's actions. Menu actions refresh the node from the
live tree by id to preserve current names and unfiltered children.

### Pending gestures and edits

`CollectionActionOrigin.capture` records the transient workspace opening
and live settings path before displaying a popup, sheet or prompt. It
retains neither a widget context nor a copy of the tree. Key interactive
rows by opening as well as node ID. Reject a release in a new opening,
including a move back to the same path. Drag payloads keep the source
check even after their rows have been recycled.

Recheck the origin inside the collection event handler. Check a dialog
edit before testing whether its text is already present. On rejection
complete its receipt and keep the user's input in the dialog. Update
linked tab titles only after accepting the rename. A local bulk edit can
use `ReplaceCollections.keepWorkspace` while a full replacement retires
all previous gestures and drafts. A rejected replacement preserves them.

## Descriptions

Nodes carry an optional free-text `description` (folders and requests). Edited via "EDIT DESCRIPTION" in both the phone `NodeActionSheet` and the desktop popup menu → `UpdateNodeDescription` → `CollectionsTreeHelper.describeInTree`. An empty string clears it. The prompt uses `NamePromptDialog.show(..., allowEmpty: true, multiline: true)`.

The desktop and phone editors pass the original node type and edited
field to `CollectionsBloc`. Check the node by ID in event order in
`_commitDraft`. A rename or a change to another field survives. Compare
folder defaults as one group and compare both variable values and secret
flags. A change queued before Save must win. Missing nodes and changed
fields leave the editor open with a localized explanation. Treat an
already applied draft as success. The receipt is for application to the
in-memory tree. The existing persistence queue handles the disk write.

## Delete with UNDO (A1)

A request or saved example deletes immediately. A folder requires
confirmation. The menu, phone sheet and desktop commands all use
`delete_node_with_undo.dart`. Capture the workspace before confirmation.
In event order, check it again, then capture the item actually removed
and return the restore event before waiting for storage. The five-second
action restores under the closest surviving parent at the captured index.
Examples still need a live request and an unused example ID.

`CollectionsState.workspaceOpening` changes on a successful whole-tree
replacement or a changed workspace path, even when the same node IDs
and contents return. A rejected replacement keeps the current token.
A local credentials review keeps it too. Check the live settings path
during a connection change, before the listener delivers its token.
Expire the old action on a switch and check the token again inside the
restore handler. Pending saves use the same token. An explicit restore
from Trash remains a separate choice.

## Saved examples (M10)

Save as example checks the menu's workspace, tab opening and linked
request before prompting and again in event order. The prompt owns the
request and response captured on selection. A later response can finish
without changing that snapshot. Show success only after the tree accepts
the example.

A leaf node carries a `List<SavedExampleEntity> examples` (separate from `children`). Captured from the response panel via "More actions → Save as example" (`SaveExampleToNode`); each is a `{id, name, capturedAt, config}` where `config` carries the response snapshot. In the tree they render as inline expandable sub-rows (the `TreeView` content is a `_TreeItem` union — node vs example); tapping one opens it via `AddTab(response: …)` as an **unlinked** tab (so re-sending never overwrites the saved request). Rename/delete via the per-example menu (`RenameExample`/`DeleteExample`). Examples are local-only — excluded from Postman export and the git workspace mirror.

## Tree UI (`two_dimensional_scrollables`)

The tree uses `two_dimensional_scrollables`'s `TreeView` (sole consumer: `collections_list.dart`). It has no id-keyed expansion hook, so expansion is owned manually:

- Expansion is tracked by `CollectionNodeEntity.id` in a `Set<String>` (`_expandedIds`) seeded into each `TreeViewNode(expanded:)` on rebuild. Tapping a node updates the set in `onNodeToggle`. **Don't switch to value-keyed expansion** — it collapses on every mutation (the H2 regression).
- Rows use `TreeViewIndentationType.none` + manual `depthPaddingMultiplier` padding, a **fixed** `AppLayout.treeRowExtent` (no content-sizing in the 2D viewport — size via the layout field, never a literal), and a viewport-width `SizedBox` (rows have unbounded cross-axis width in the 2D viewport, so this restores the `Expanded` layout + neutralizes horizontal scroll).
- **Search** uses `_CollectionFilter.filter` in `collection_filter.dart` to match tags, names, request URLs and HTTP methods. An `Expando` caches lowercase fields by immutable node identity so removed nodes can be collected. Matching descendants keep their ancestors visible. Entering search snapshots expansion IDs and clearing it restores them. The shared `SidebarSearchController` debounces trimmed queries, ignores selection changes and cancels pending work on clear. The tree keeps its root drag target mounted when resizing across the phone breakpoint so two trees never attach to the same controller.
- **Tree reuse** remembers only the current sidebar projection. A longer
  normalized prefix searches the previous matches if both the source tree
  and private tag map are unchanged. Widening the query or changing either
  input searches the complete tree. Reuse equal visible lists only within
  the same immutable source. A new imported order clears cached sibling
  ordering. Rebuild from the manual ID set for expansion changes. Each
  request row selects its own active state from `TabsBloc`.
- **Collapse-all** (D2): clears the manual `_expandedIds` set (and the pre-search snapshot, so clearing the query afterward lands on a fully collapsed tree instead of restoring old expansion) — **disabled while a search is active** (tooltip explains why), since searching force-expands matching folders by design and a collapse would fight it.

### Keeping a place in the tree

`collection_position.dart` records only visible IDs and a fractional row
when rebuilding or closing the drawer. Resolve the first surviving
anchor by walking expanded nodes in order. At offset zero, show newly
inserted items above the old first row. Clearing search restores the
unfiltered position. Apply corrections when the new scroll bounds are
known. A newer manual scroll takes priority.

Scope row keys to the list, workspace opening and item ID. A request
or example can move to a new slot without losing a held gesture or
keyboard focus. A removed row may outlive its slot until a ripple fades.
Release its focus and revalidate the item before activation if the tree
changed since paint.

### Revealing the active request

`CollectionsList` expands the path to the request, then uses the final row
geometry for the current frame. A fully visible row keeps its screen position.
Reveal only the clipped portion of a row outside the viewport. A newer focus
cancels the earlier scroll. Reduced motion uses an immediate jump. If tabs load
before collections, initial reveal waits for the first available tree.

## Git-friendly workspace mirror

`collections/data/services/workspace_sync_service.dart` mirrors the collections forest to a clean, diff-friendly on-disk tree so it can be tracked by git. The native data source performs each complete read/write (traversal, JSON mapping and filesystem operations) in an `Isolate.run` worker. The service still owns debouncing, flush ordering and mirroring suspension. Hive holds the live tree during a session. An unpaused workspace imports disk → Hive once (`read`). Later edits debounce a Hive → disk write (`scheduleMirror`). The serializer (`core/utils/workspace/workspace_collection_serializer.dart`) omits response-cache fields and saved examples from the mirrored files. See docs/architecture/git-sync.md for the full git workflow built on top of this mirror.

### First connection and switching folders

`WorkspaceSettingsTile` inspects a candidate before the first export or
import. `WorkspaceSyncService.inspect` delegates directly to the data source.
It never acknowledges a reload or changes the active workspace. The worker
derives a revision from the canonical target and the files it actually read.
It returns the revision and the forest. Only the revision, root item count
and Git preview live across the confirmation. Re-reading the same files may
generate new model IDs, so use the revision for comparison.

The current folder choice belongs to its Settings route. Closing or
covering the route invalidates that attempt even if the route reappears.
Allow the choice's own confirmation. Recheck ownership after each wait,
including the final inspection and failure paths. A local write already
approved and started may finish after dismissal, without late feedback.

After approval, save pending local changes and drain mirror writes. Check
the connection, collection identity, folder revision and Git preview again.
Stop on a stale result. Read errors for a different folder leave the current
connection intact. A confirmed import overlays local-only values and
suspends the mirror until the new tree is saved. A confirmed export goes
through the normal mirror and credential checks. External programs can still change files after the last check.

### Boundaries between workspaces

`checkExport` tests the destination before connecting to a seemingly
empty folder. A nested workspace can be invisible to a parent's read
because it lacks a collection's `.folder.json`. Walk the proposed slugs
and orphaned collection directories before writing any siblings. Ignore
unrelated directories. A nested manifest, a linked collection directory
or unmanaged request files under a new slug stop the write. A directory
with its own workspace manifest is never an orphan to delete. Check the
destination again on each write, including retries. This preflight cannot
lock files against other processes. Use a separate folder per workspace.

### In-memory request acceptance

When saving a tab, `SaveRequestToCollection` and `UpdateNodeRequest`
run the supplied `canSave` check in collection event order, just before
mutation. Reject a vanished parent rather than placing a copy at the root.
Linked updates compare the expected request content too. The acceptance
receipt confirms the live tree change. The local write queue still owns
disk confirmation and retry.

## Save failures and workspace recovery

`CollectionsBloc.unconfirmedRequestIds` tracks request changes accepted
into the tree but still awaiting local persistence. Clear an ID only
when a successful snapshot covers its current configuration. A failed
save leaves the ID pending. `confirmRequestSaves` joins a write or
flushes a scheduled one. It leaves retries after failure to the user.

`CollectionsState.saveFailed` drives the shell's `SaveFailureNotice`. An
unread local box blocks writes and boot import. Retry reads it again, merges
edits made during startup, and saves the current tree. A library-only read
failure leaves the healthy tree visible. Retry reads only the library so
it cannot resurrect a node deleted while the library was unavailable.

`WorkspaceSyncService.issue` carries a reason without a path, error text or
request data. Retry uses the current tree and checks the connected folder,
reload block, suspension and credential rules. Changing the folder
invalidates late completions from the previous connection.

`showWorkspaceReadFailure` gives separate steps for malformed JSON, lost
access and overlapping workspaces. Limit `FormatException` conversion to
decoding, including the element types of a manifest's order lists. A
filesystem error does not establish that a file is malformed. Keep paths,
bookmarks, exception text and source lines out of diagnostics.

`WorkspaceSyncListener` records a failed mirror in the local collection
library. Successful writes clear that flag. On restart, a pending pause
keeps both versions intact and retains the folder in Settings. Edits during
boot import, a [Git rewrite](git-sync.md#mirror-race-discipline) or a
branch reload pause sync to preserve the newer local tree. The notice and Settings use the same **RELOAD FROM DISK**
confirmation. Cancel keeps the pause. To preserve the local version
separately, choose a different empty folder before importing. An accepted
reload replaces the local tree, preserving app-only data on matching nodes,
then resumes sync after the local save succeeds.

An unresolved macOS grant suppresses boot imports and mirror writes.
The first local tree change includes the pause in the same library save
that protects immediate imports, removals and restores. Persist the
pause before the tree so a successful grant on a later launch cannot
replace those edits. A recovered connection with no such edit or earlier
pause may start normally. Use the folder picker to review a reconnection.

Disconnect stops the mirror immediately. A queued or running mirror
needs a persistent pause. Changing folders or replacing a grant can
also leave an older connection on disk. Protect the first local edit
until Settings confirms the last write. An accepted import includes
the pause in the first tree save, before Settings changes the path.
Only acknowledge a preference write after receiving the connection
for that import. A completion for the previous location can arrive
while the next import is still saving its tree.
`acceptReload(changingGrant: true)` permits the reviewed export without
clearing protection prematurely. Recheck the live mirror issue before clearing the pause
because a new write can fail while saving preferences.

During a manual, startup or post-Git read, `readForReload` marks the connection
until the read returns. The first local edit pauses the active folder
immediately. Persist that pause even if the dialog is gone or the drive
never responds. Once a reload begins applying the imported tree, ignore
its own mirror event. Verify the connection and save before resuming.
Closing the route or opening a different screen retires a pending manual reload.
A successful read alone cannot clear an earlier block.

## Folder defaults

`UpdateFolderDefaults` commits one draft to a folder. The defaults payload
holds HTTP auth, headers and pre-request and post-response sources. It travels once per folder
in `.folder.json` as `defaults`. Git review masks the block and conflict
resolution picks a whole side if both branches changed it. Postman v2.1 uses
native auth and an inert `x-getman-defaults` extension for headers and hooks.

`CollectionsTreeHelper.folderChain` captures the linked tab's ancestor chain.
`ScriptVariableSnapshot.folders` freezes it for send. `FolderChain.apply`
overlays templates on a transient copy before scripts, serialization, preflight
and code generation. Request headers (including disabled ones) override folder
headers by case-insensitive name. Folder headers exclude Authorization.
A request must explicitly select inheritance. Empty request auth disables it.
Empty folder auth inherits and `noauth` blocks the walk. Omitted Postman auth
inherits, explicit Postman `noauth` stays public.

### Editing variables and default headers

The collection variables and folder defaults dialogs use a local
`ScaffoldMessenger` with `DialogFeedbackSurface` on desktop. Their editors
keep the same content during a resize. Keep folder header pairs in order
until Save can check trimmed names case-insensitively and reject
Authorization. The header page stays alive while the user checks Auth or
scripts. A remounted page reads the latest draft. Undo is local to the
open dialog. Cancel leaves the tree untouched.

`DraftExitGuard` checks local values only on an outside click, Back
or Escape in Folder defaults, Variables or Edit description. Compare
ordered pairs, including partial input, and secret flags. Ignore blank
spare rows. Preserve the original script bytes when the editor's LF
projection is unchanged, even with mixed CRLF and CR endings.
A change opens a single confirmation with Keep editing focused. Explicit
Cancel and completed saves dismiss the current route directly. Inner
Find and input method composition handle Escape first.

## Import confirmation and recovery

Use `importCollectionsWithFeedback` in `collection_import.dart` for
Postman, migration, OpenAPI and request file previews. The
`ImportCollections.accepted` receipt rejects empty batches, duplicate
root IDs within a batch and existing root IDs. Only an accepted batch
can import its associated environments. The `saved` receipt follows
the queued local write which includes that batch. Multiple imports can
share a write. Failure reaches the recovery UI before a failed receipt
tells the user to retry. Do not infer success from the optimistic tree.

Capture a `CollectionActionOrigin` before showing a picker or preview.
Recheck the opening and settings path before applying and in the queued
collection and environment events. A matching root ID cannot validate an
old preview after a reload. An unrelated edit within one opening is fine.
OpenAPI attachment and sync also verify the original root and operation
links. Keep the editable OpenAPI import visible until the tree accepts
its source revision and selection. Retire only the accepted route, even
if another dialog opened in the meantime.

Environment and collection writes are independent. Wait for both original
attempts and retain warnings about skipped inputs. A newer tree can remove
an import while a write is pending. Suppress its stale confirmation. A
successful local receipt says nothing about the Git mirror.

`FileImportAttempt` scopes file selection to a navigator and its originating
route. Superseding or cancelling a selection invalidates older results.
An OpenAPI preview also tracks changes to pasted text, URL and source.
The selected entries belong to that preview alone. `SpecYamlException`
reduces a YAML parser error to a category and optional one-based coordinates
before it leaves the loader. The import, attachment and synchronization
dialogs share translated hints. Avoid rendering a span or parser message,
which can include private input.

## Script sharing

Workspace request JSON stores a nonempty `request.scripts` primitive bundle
(`apiVersion`, `preRequest`, `postResponse`, `preRequestEnabled`,
`postResponseEnabled`). Sources round-trip verbatim, including disabled sources
and unknown API versions. Empty bundles are omitted. Trust grants and execution
results are local and never imported or exported by these serializers.

Postman sharing uses the inert `x-getman-scripts` extension inside `request`;
Getman JavaScript is never translated into Postman `event` scripts. Import
preflights every collection, folder and request before constructing the tree.
Empty event placeholders (including `script.exec: [""]` and whitespace-only
sources) are ignored. Actual external script code, source references and
malformed events abort the entire import with `Postman scripts are not supported`
and the offending item path. Strict batch import rejects that file. The opt-in
review path strips well-formed foreign hooks from an in-memory copy and
reports all affected descendants before dispatch. Code generation and API-doc export omit scripts and
surface `Scripts are not included in generated code`; neither evaluates source.

## Import/export processing

`PostmanCollectionMapper` coordinates the import and export parts in
`core/utils/postman/`. The request, URL, body and authentication conversions
live in separate parts of that library.

Large Postman/OpenAPI inputs (over 64 KiB) parse in a `compute` worker on native
platforms; small inputs avoid isolate startup overhead. OpenAPI results are
checked for disposal or a newer parse/source before publishing the preview.
Postman and API-doc export mapping/serialization also run in workers; callbacks
are top-level/static so widget contexts and services never cross the boundary.
File export encodes once and reuses those bytes for the picker and disk write.
Flutter web `compute` still runs on the main event loop (no Worker implied).

## File saves and API documentation

`FileSaveResult` in `json_file_io.dart` separates a successful native
save, cancellation, a browser download request and failure. The default
web adapter requests a download and returns null. On native platforms
null means cancellation. Keep exceptions and non-file URIs out of
feedback. A cancelled save has no notification.

`ExportApiDocsDialog` reads the node and selected environment by ID
before generation and after the worker returns. Discard the result if
the source changed or the route closed before the picker. The worker
receives only public environment values. Authored literals and saved
response examples can still appear in the document. Each button activation
belongs to one attempt. A new click can retry after the choices return.
A successful handoff closes the originating dialog. Display a localized
warning category along with the confirmation. Actual warning strings can
contain request names and URLs. Failure stays in the footer, and desktop
cancellation preserves the selection.

## Migration previews and OpenAPI links

`migration_preview.dart` returns fresh nodes, inactive environments and
affected paths for one Postman, Bruno or Insomnia import. Confirmation is
the only write point. The desktop Bruno and Postman v3 readers share a scan
limited to 12,000 entries, 60 levels and 32 MiB of input, without following
links or document-supplied paths. For v3 the scanner only reads request YAML
and scope definitions in `.resources`. Other resources reach `postman_v3.dart`
as paths with empty content. The projection checks case-insensitive sibling
uniqueness, preserves numeric ordering and leaves auth on its owning scope.
Scripts and examples are reported by path and never executed. The local library's
`sourceOrder` preserves imported sequence in the tree view after storage sorts
nodes. The repository's alphabetical order still applies to unrelated nodes.

`buildImport` pairs each selected OpenAPI leaf with a local operation snapshot
in `CollectionLibrary.operations`. The snapshot includes method, path,
operation ID, digests of generated fields and resolved response schemas.
These records travel with local backups and stay out of Git and Postman exports.
`planAttachments` matches unlinked HTTP leaves by literal URL prefix, method
and path segments. Only one-to-one matches start checked. The confirmed patch
keeps the original root object and stores rebased spec-generated snapshots,
so local edits pre-dating the link stay protected. Import, attachment and
sync share `diagnoseSpec` for operation IDs, path parameters and offline
reference checks. Sync compares the snapshot, current saved request and
selected file in a worker. A changed root
aborts apply. Selection advances only accepted snapshots, preserves changed
local fields and detaches removed operations without deleting their requests.
Open tabs stay untouched. `response_contract.dart` reports unsupported JSON
Schema keywords and traversal limits as unchecked. All composed branches
share the traversal budget. A confirmed match decides `anyOf`, two matches
reject `oneOf`, and ambiguous outcomes remain unchecked.

On web, a link of the form `#/?openapi=<encoded HTTPS URL>` only pre-fills
the dialog. Explicit fetch uses browser CORS with credentials omitted and
redirects refused. Host syntax checks cannot determine DNS resolution.

## HAR and plain HTTP imports

The sidebar and palette invoke request_file_dialog.dart. Parse HAR or
plain .http/.rest in compute, select rows and dispatch one ImportCollections
event with fresh IDs. HAR excludes credential headers and cookies by
default. The text reader accepts ### boundaries, @variables, headers and
inline bodies. Embedded scripts and external bodies are unsupported.
Export serializes the active request using enabled headers and inline data.
The HTTP text reader preserves body line endings and strips only the
separator before the next request. The writer refuses ambiguous header
lines, request delimiters in a body, client script lines and external
body references. A header starting with `&` can coexist with URL continuation
lines. Transport-managed headers still follow the existing import filter.

`http_file_form.dart` recognizes canonical URL-encoded pairs with the
standard form content type. Split outside literal `{{name}}` references
before expanding file variables. Decode literals only when re-encoding
would reproduce the input. Preserve noncanonical bodies as raw text so
an encoded placeholder does not become an active variable. HAR keeps its
own capture format.

## Universal search, tags, smart collections and trash

`collection_library_dialog.dart` opens from the tree, Request tools and
command palette. `searchWorkspace` combines terms with AND and evaluates
tag, method, status, favorite and source filters. Tags and favorites flow
down the tree. Results carry stable IDs and a `TagOrigin` per label and
source node, including its path and visibility. `SetNodeTags` edits the
private library. `SetSharedTags` writes direct labels on the collection node
for Git sync. Inherited labels are calculated during search. The debounced dialog discards
stale results and resolves IDs against the current state on open.
`runWorkspaceSearch` uses a background isolate on native platforms.
The browser yields via a local MessageChannel after roughly 3 ms of
scanning. Each slice ends at a record boundary, including misses and
empty folders. A single large record may exceed the budget. The callback
checks both the generation and the lifetime of the dialog on resumption.
Never publish a partial list. Failed jobs leave the query editable and
offer inline Retry without disclosing the input or the exception.
The dialog owns a controller for each query. Preserve the inactive
selection, retire its composing range and discard inactive results.
Caret motion keeps the same page. On a change to a searchable source,
retire the old hits immediately and reserve the previous scroll extent
through the debounce and search job. Editing the query, switching
sections or replacing the workspace starts at the first page.
A tab hit retains the original opening token on the UI side. Verify
the current route and generation before accepting a press, then pass
the token to `ActivateTab` for the final check in event order.

Choose sources with `workspaceSearchSources` at the end of the debounce.
A tab query still needs inherited collection tags and favorites. History
requires neither tabs nor collections. Ignore focus, panel names and send
progress. Compare tab input references and opening tokens instead of
comparing response bodies. The dialog stamps the source lists in an
`Expando` so it can reject a replaced history or collection row before
the listener receives the change. It never owns a previous source list.

`workspaceTabInputs` retains labels, links, configuration and searchable
text and headers. Omit the inspector, raw response bytes and runtime
state. Only the displayed status participates in status filters. Test
structured filters before reading text, then let words match across
different fields. The desktop command shares the same projection.

Smart collections store a name and query and search only saved requests.
Tab and History events do not refresh those searches.
Keep the selected name and original query while editing. When saving to
another name, compare with that name's value when the prompt opened.
`applySmartFilter` checks the trimmed name in event order. An already
applied query succeeds without changing list order. A conflict keeps the
name editable. Offer Undo only after accepting a removal. Restoring never
overwrites a name that has been reused. `showDialogWithFeedback` keeps
the notice above the dialog and the current search across resizes.
A workspace switch invalidates every search. Collection and tag changes
invalidate only searches that use them. Key each result by the query generation and its position
within that generation. Before opening a collection hit or editing its
tags, check the generation and the origin captured before the search job.
This covers a release before the first frame of a workspace switch.

`CollectionsBloc` owns `CollectionLibrary`. DeleteNode captures the live
subtree, ancestors, sibling index and time. Only explicit node deletes go
into Trash. Replacing a Git tree and deleting an individual example do
not populate it. Restore and UNDO share the ancestor fallback and reject
ID collisions anywhere in the subtree. A transient receipt identifies
each deletion. Use it in row keys, Restore, Undo and purge confirmations
even if the ID, content and timestamp match an earlier item. Check the
entire selection in event order before changing it. Entries added after
the confirmation opened are outside that selection. Keep annotations
and source order for IDs still present in the tree or any retained
subtree. See [storage ordering](persistence-hive.md).
