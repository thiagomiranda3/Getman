# Environments — variables, resolution and script commits

> Deep-dive for environments (`{{var}}` variable sets + resolution) and confirmed JavaScript variable patches. Loaded on demand — see the routing table in CLAUDE.md. For "where is X" lookups use docs/CODEMAP.md.

## Environments

Flat list of `EnvironmentEntity(id, name, variables: Map<String, String>)` — no folders/tree. Stored in the `environments` Hive box as `EnvironmentModel` (typeId 4). The list is **sorted case-insensitively by name** — in the data source on read AND in the bloc on add/update/import — because box keys are UUIDs (post key-migration), so Hive's key order is meaningless; the sort keeps restart order identical to in-session order.

The currently-active environment id is **not** owned by `EnvironmentsBloc`; it lives on `SettingsEntity.activeEnvironmentId` (per-user preference, persisted with settings). `null` means "No Environment" — a synthetic always-available option in the selector UI.

### Variable syntax

`{{name}}` — the resolver in `lib/core/utils/environment_resolver.dart` accepts any non-empty, non-brace name (trimmed): `\$?[^{}]+?` with optional whitespace inside the braces (`{{ name }}`, `{{api key}}`, `{{token@prod}}` are all valid — the env editor, Postman import, and autocomplete all allow such names, so the grammar must resolve whatever they produce). `UrlQueryUtils._varToken` mirrors this grammar exactly — a narrower class there percent-mangles wide tokens on every params-row edit. Unknown variable names are **left verbatim**, not blanked — silent empty substitution is worse than a visibly broken URL.

Resolution is **recursive to a fixpoint** (Postman-compatible, depth-capped at 10 to survive reference cycles): a substituted value may itself contain `{{var}}` — `baseUrl = https://{{host}}/api` is a common imported-environment shape. A nested UNKNOWN name still ships verbatim.

### Variable hover cards

`VariableHoverController` wraps each field in an `OverlayPortal`. Only
pointer exit gets the short grace period for moving onto the card. Hide on
text or variable context changes, focus loss, metrics changes, a covering
route, a hidden tab or an inactive window. The portal must paint no card
on the first hidden frame, even when closing it must wait for the end of
build. A new card starts masked. Let a descendant suggestion menu handle
Escape before dismissing the card. Selection inside the card stays local.

### Dynamic variables

A leading `$` marks a built-in resolved at send time without an environment — `{{$guid}}`/`{{$randomUUID}}`, `{{$timestamp}}` (unix seconds), `{{$isoTimestamp}}` (UTC ISO-8601), `{{$randomInt}}` (0–1000). Each occurrence resolves independently; an env var of the same name still wins. `EnvironmentResolver.isDynamic(name)` is the source of truth (the URL highlighter colors dynamic vars as resolved).

### Explicit transformations and destination restrictions

`{{$url:key}}` encodes a UTF-8 component and `{{$base64:key}}` encodes UTF-8
bytes. `EnvironmentResolver.sourceKey` prefers a literal variable of the
entire name before interpreting the prefix. Unknown and cyclic inputs
remain templates. `dependencies` walks nested references without generating
dynamic values. Autocomplete, hover, preflight and send share these rules.
The variable explorer checks exact names and rename collisions across the
workspace. Smart Paste and manual .env file selection share the assignment
parser. Only explicitly selected keys enter the edited environment.

`EnvFileImportButton` discards a picker interrupted by a different route
or environment. Re-read the editor after the frame, freeze the selected
names when review closes and check their values, locks and restrictions
before confirmation and again before applying the batch. Unrelated
captures stay intact. A cancelled picker or interrupted visit stays quiet.


`EnvironmentEntity.restricted` stores individual literal secrets alongside
their permitted HTTPS origins, separately from the ordinary variable map.
The editor moves a masked value into this map when a binding is saved.
The combined preview map exposes a mask that also shadows folder values.
The script runtime receives the preview. Only the dispatch snapshot carries
the separate restricted map to `SendRequestUseCase`. After folder hooks and
request patches, `private_inputs.dart` collects references, including decoded
query rows, and supplies only the required values for serialization.
A sensitive transformation is materialized once so dynamic substitutions in
the actual request and the echo redaction set agree.

The per-send handle carries the intersection of permitted origins. An empty
intersection or OAuth exchange rejects the send. Guarded requests suppress
inspection and cookie capture and mask direct echoes before history and
post-response scripts. See [redirect checks](network-and-cookies.md#restricted-http-sends).
A destination rule does not retroactively clean old responses or old backups.
The optional local vault covers the entire environment box.

### Substitution scope

`detectActiveVariableQuery` filters suggestions by the prefix before the
caret. With a paired token, acceptance replaces the entire name up to its
closing braces, even if part of the name follows the caret. Without a pair
the caret is the only safe boundary. A following URL segment or adjacent
token stays intact. Explicit completion replaces a selection in either
direction and reuses surrounding braces. The body editor has its own
multiline range model.

`TabsRepositoryImpl.sendRequest` resolves against URL, query-param keys AND values, header values, and body (header *keys* only stay unresolved — the warning chip flags those) before dispatching via `networkService.request`. Param keys resolve so send matches code-gen (which resolves the whole URL) and the urlencoded/multipart form-field names. **History records the templated (unresolved) config** — the user should be able to re-send a history entry under a different environment, matching Postman/Insomnia. Never resolve env vars in `SendRequestUseCase._record`.

### Preparing large values

`EnvironmentResolver.reachesTextBudget` follows referenced variables
to the resolver's depth bound. Charge the source and each occurrence
of its value until the budget is reached. This schedules work without
evaluating a dynamic, opening an input prompt or constructing a preview.
For transformed variables, resolve nested dynamics each time. Keep only
the last input, transform kind and result within one resolution call.
The browser uses local UTF-8 and component encoders with a Dart fallback
for unavailable APIs and malformed input.

`collectInputs` follows referenced values before considering a scan of
the environment. After 64 references in a single text without a prompt
marker, check whether any value could contain one. A negative result
can short-circuit the rest of that scan. Preserve prompt order, nesting
and single-dispatch lifetime.

### Resolution plumbing

For HTTP requests the SEND button, Enter in `UrlField` and `SendRequestIntent` in `MainScreenActions` call `dispatchPreflight`. It reads the live tab, collects the history settings and uses `RequestVariableResolver.snapshotFor` to build `SendRequest.variables`. Validation and execution share that snapshot.

### Request-body template assistance

`BodyCodeEditor` offers the same layered variable names and dynamic variables
at the caret when typing `{{`, or explicitly with Option+Space on macOS /
Ctrl+Space elsewhere. `TabVariableContextBuilder` supplies collection ancestry
and the active environment; environment values override inherited collection
values. Completion inserts the `{{name}}` token, leaving resolution to send
time. Secret previews are masked. Learning JSON field names stores only those
names and counts, never variable values or request body values.

JSON body diagnostics validate **template syntax**, independently of variable
lookup. Both `{"name":"{{user}}"}` and `{"count":{{count}}}` are accepted as
templates even when the variables are currently undefined. The validator masks
complete unquoted placeholders with a padded JSON `null` sentinel, preserving
UTF-16 source offsets for error navigation; quoted strings retain ordinary JSON
escape validation. An unquoted placeholder cannot stand in for a property name
or arbitrary JSON punctuation. The advisory does not resolve values, test their
types, or guarantee valid JSON after substitution. Undefined variables remain
the unresolved-variable chip's concern, and neither advisory blocks sending.

### URL highlighting

`VariableHighlightController` colors each `{{var}}` token in `buildTextSpan`. `UrlField` initializes variables via `readTabVariables` in `initState` and refreshes them when the environment, collections or tab link changes. `didChangeDependencies` supplies `AppPalette.variableResolved` and `variableUnresolved`. The controller only notifies listeners when variables or colors change.

### Unresolved-variable warning chip (E3)

For raw and GraphQL inputs of at least 64 Ki UTF-16 units, the first scan
starts asynchronously. Edits debounce for 300 ms. Rust on desktop and
WebAssembly in a browser Worker reduce repeated tokens to their first exact
spelling. The reference collector still handles whitespace, environment
lookup, dynamic variables and header-key rules. Reduced input is private to
the warning chip. If a reduced document exceeds 16 Ki UTF-16 units, the
original collector runs via `compute` (a desktop isolate, UI event loop
on Web). A generation counter discards late results after subsequent edits.

Each mounted editor keeps at most one body and one GraphQL variables
document in `VariableWarningDocuments`. The slots share pending extraction
and reuse a successful token list for the same request and identical source.
Drop replaced or inactive sources immediately. A failed job is retryable.
Resolved values and warning decisions are never cached. For a browser
document of 64 to 128 Ki UTF-16 units, skip worker startup when the text
has no opening `{{`. Leave bigger scans to the worker.


`UnresolvedVarsChip` (inside `UrlField`) is purely advisory — it never blocks sending. `UnresolvedVariableCollector.collect` is **wire-accurate**: it scans only what send transmits (URL, ENABLED header values, raw/graphql body, form fields for urlencoded/multipart, auth — parked params and disabled header rows never ship, so they're skipped), and any `{{var}}` in an enabled header KEY is flagged even when defined (send never resolves header keys, so it ships as a literal header name). Tokens that resolve to nothing are checked against the same `LayeredVariableContext` (env layered over inherited collection variables, via `TabVariableContextBuilder`) every other variable-aware field uses — no separate resolution path. The scan is memoized in the widget's `State` on the `(config, LayeredVariableContext)` pair so a keystroke that changes neither input doesn't re-run the regex. Clicking the chip lists up to `UnresolvedVarsChip.maxListedNames` (10) names plus an "Open environment editor…" action that reopens `EnvironmentsDialog`.

### Secret variables

`EnvironmentEntity.secretKeys` is a set of names. `EnvironmentModel`
stores it as a list at `HiveField(3)`. `KeyValueListEditor` holds the
lock on the row controller while a user edits the name. A blank name
keeps the lock locally. If names temporarily coincide, mask both
values, disable ambiguous toggles and keep the lock on its original
row when the names diverge. Reveals end on a name change.

Variable hosts use `onVariablesChanged` for both text and lock edits.
The callback receives the encoded map and its matching set of trimmed
names together. Deleted rows contribute neither. Collection variables
stay local until Save. The environment editor diffs against its latest
draft, even across several inputs in one frame. In both the editor and
the repository, `secretEditsSince` carries the lock with a changed value
if a script has removed the earlier row. Leave unchanged values alone.

A duplicate trimmed name keeps the raw rows local. The same applies
when a saved name is cleared during a rename or a value lacks a name.
Keep the last valid row until an explicit deletion or valid edit.
Switching away, Back and Escape offer to keep editing or discard the draft.
Leave focus on the safe action. On an invalid edit
`onVariableConflictChanged` pauses variable saves, imports and reordering.
`EnvironmentEditor` holds the last unambiguous projection while the live
draft continues to receive script captures. Upon correction, merge deferred
edits with the same protection for newer captures as a retried write.
Restricted names and new names captured during review remain unavailable.
Collection variables wait for explicit Save.

Local row Undo restores the controller, value and lock as one edit before
publishing it. Reject a replacement, a restricted name or a changed dialog.
A keyed subtree moves the selected environment editor between desktop and
phone layouts. Changing the selected ID retires the old local action.
Keep a `SidebarListSession` for this dialog only. Its scroll controller
restores the list before the first frame and clamps after removals.
Widening the phone list temporarily previews the first row. Focus,
a pointer down in the editor or an explicit selection means to keep that
detail when narrowing again. Only replace name text on a name change.
Assigning identical text would clear the selection and IME composition.
A dialog owns its messenger so dismissing it also dismisses its actions.

Postman export emits an empty value with type `secret`. The bug report
composer masks both environment and collection secrets before variable
resolution. HTTP sends and the ordinary code preview use resolved values.
These flags are separate from secret destinations.

### Quick switch

`QuickEnvSwitcher` uses the same `SuggestionScrollController` as text
completions. Keep the active ID and keyboard highlight visible when the
viewport changes. After manual scrolling the first Enter reveals a hidden
choice. A subsequent Enter accepts it. Validate the chosen ID and name
against the live list and let changed results paint before accepting input.
Variable edits or a different list order alone do not invalidate a choice.

### Confirmed script variable patches and external edits

`EnvironmentsRepository.applyVariablePatch(environmentId, ScriptPatch)` merges
sets and unsets against the current stored environment in the repository's
single mutation queue. Put, editor update, import, replace, delete and script
patches share that queue. Admission order determines the winner for the same
key; independent keys survive. A missing or deleted target raises
`PersistenceFailure` and is never recreated. The returned Future completes only
after the storage write; failures propagate to the script orchestrator, while
later writes can still proceed. Sets preserve existing secret flags, new keys
are public, and unsets prune flags.

Editor updates carry the prior entity via `UpdateEnvironment.previous` and
`updateEnvironment(previous:)`. Only fields changed from that snapshot merge
into the live record, so a rename or ordinary variable edit cannot overwrite
an unrelated capture. Imports admit incoming records without replaying a stale
whole-list UI snapshot; explicit `saveEnvironments` retains replace semantics.

`watchEnvironments()` starts with the sorted current list, follows Hive changes,
and suppresses equal snapshots. `WatchEnvironmentsUseCase` feeds the optional
`EnvironmentsBloc` watcher; the BLoC cancels its subscription on close. The
editor reconciles external snapshots with local edits awaiting their echo,
including variable order and secret toggles; clean name fields refresh on an
external rename, while unfinished local name edits remain intact.

### Recovering environment edits

`EnvironmentWrites` keeps each unconfirmed edit by environment ID, including
a pending deletion, restore, creation or import. A failed attempt leaves the
latest draft available for retry in the environment dialog and the app
shell. Reconcile incoming snapshots with local edits before rendering. A
stream failure has a separate recovery path from a failed mutation.

`mergeEnvironmentEdit` applies the differences on the storage owner's queue.
A retry preserves newer captures and lock changes on the same key even
if a watcher has yet to deliver the update. Apply the value and lock
together. A failed unlock must never affect a later capture. Apply a
subsequent explicit edit on that recovered record. A retry never runs the original script or sends another request.
Workspace backup, update installation and quit wait for this queue.

### Add / delete gotchas

- **`AddEnvironment` carries the full `EnvironmentEntity`,** not a name: bloc state updates are asynchronous, so an id generated inside the handler would be unknowable at the call site (the dialog needs it to select the new row).
- `deleteEnvironmentWithUndo` is shared by the environment dialog and desktop
  command. Resolve the live row and active selection at confirmation. The
  storage queue returns the row actually removed, including earlier script
  captures. `EnvironmentUndo` reconciles any local draft with that result.
  If the deletion reply is lost, only the last in-memory snapshot may be
  available. Never replace a recreated row or override a newer active choice.
  A deletion owns the automatic selection clear through an in-memory
  token in `SettingsBloc`. An explicit choice revokes the token even when
  choosing No Environment again emits no state. Undo can still restore
  the environment without selecting it.

## Script captures

Scripts replace the former Rules feature. `gm.environment.set/unset` proposes
patches to the environment captured at SEND. ExecuteRequestUseCase confirms them
only after a successful stage, using the serialized repository described below.
There is no cross-BLoC write-back listener. See [scripting.md](scripting.md).

## Variable explorer

The explorer indexes definitions and literal template references in the
live collection forest, environments and tabs across panels. Rename
requires confirmation, rejects collisions, migrates secret flags and
checks that the original snapshots are still current before dispatch.
History, examples and arbitrary JavaScript string keys stay unchanged.

## One-time HTTP inputs

`{{$prompt:OTP}}` is a reserved dynamic token. SendRequestUseCase collects
unique names from the effective request after pre-request patches and asks
through a callback injected in DI. Cancellation raises a cancelled network
failure before dispatch. Only the repository's send map receives the values.
`ExecuteRequestUseCase.promptForTab` binds `promptForRequest` before any
pre-request work. Only a request needing a prompt checks the originating
draft, focus, active environment and navigation stack before it asks. A
second value can follow the first prompt while focus is being restored.
An interrupted prompt returns `inputInterrupted` to the original tab before
HTTP dispatch. The Not sent label belongs to the attempted send. The prior
response retains its status, timing, body and history position. A tooltip
includes the earlier size when that slot holds the label. Inspector must
not present an earlier trace as a new send. A deliberate dismissal of an
open prompt stays a regular cancellation.
Prompted calls suppress inspection, token caching and desktop cookie capture
on every redirect. Common textual echoes are masked before the response
reaches scripts, history and the editor. A server that transforms submitted
values cannot be comprehensively redacted.

## Environment import confirmation

The environment picker can select the first imported row as soon as the
batch is queued. Keep import actions disabled until the picker and storage
attempt finish. `ImportEnvironments.saved` resolves with the outcome of
that attempt, including a partial failure. The recovery queue can save
outstanding records without re-importing the file. If a later edit already
recovered the failure, suppress the stale prompt. Preserve skipped-file
warnings independently. The same receipt covers environments bundled with
collection imports.
