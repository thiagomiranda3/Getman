# MCP — Model Context Protocol client and desktop server

> Getman can connect to an MCP server as a client or host its own opt-in agent session. Loaded on demand — see the routing table in CLAUDE.md. For "where is X" lookups use docs/CODEMAP.md.

## What it does

MCP is a fourth **request kind** alongside HTTP / WebSocket / SSE (`RequestKind.mcp`, wire value 3, in `lib/core/network/request_kind.dart`). An MCP request connects to a server over **Streamable HTTP** (JSON-RPC 2.0), runs the `initialize` handshake, lists the server's advertised tools, and calls them with a JSON arguments object. It mirrors the realtime feature's shape: bloc-over-service, one live connection per tab, no full domain/data split.

## Transport (`lib/core/network/mcp_service.dart`)

`McpService` opens connections over Streamable HTTP using **pure `dio`** so it stays web-safe (no `dart:io`; the `Dio` is injectable for tests). `McpConnection` (abstract) exposes `session` / `listTools()` / `callTool()` / `close()`; `_HttpMcpConnection` is the impl.

- **Handshake:** `connect()` performs `initialize` (negotiating `kMcpProtocolVersion = '2025-06-18'` and sending `clientInfo` `Getman/1.0`), captures the `Mcp-Session-Id` response header into the `McpSession`, then sends the `notifications/initialized` notification.
- **Requests:** each call is a discrete JSON-RPC POST (`initialize` / `tools/list` / `tools/call`) carrying the session id + protocol-version headers. The response may arrive as a plain `application/json` body **or** a `text/event-stream` body, parsed INCREMENTALLY via `SseParser` — the call completes the moment an event carries the matching `id` AND a `result`/`error` (id compared via `toString()`, batch arrays unwrapped, server-initiated requests/notifications skipped), then the still-open stream is cancelled, so a server that never closes its SSE stream can't hang the call.
- **Errors:** `validateStatus` is always true (an MCP server may answer a JSON-RPC error at HTTP 200 or with 4xx/5xx), and a JSON-RPC `error` or an empty/unparseable body becomes an `McpException` (with the optional numeric code).

Each POST has a private Dio token and a body iterator. Releasing the
downstream iterator alone can leave Dio reading from the adapter. A
matching SSE reply, an interrupted read or `close()` cancels both. Only
the last cleanup step ignores an already closed stream's error. Disposal
is local. Getman sends no HTTP DELETE to the server.

An opening handle owns the handshake until `connect` returns. Each caller
token has a single cancellation listener for its set of active POSTs, even
if several sessions share it. Remove completed POSTs from both sets in
`finally` so a long-lived token does not retain their response data.
Closing a connection stops only its own work. The BLoC invalidates queued
opens before waiting for the last connections to close.

## Entities (`lib/features/mcp/domain/`)

- `entities/mcp_session.dart` — `McpSession`: the transport `sessionId` (from the header, supplied separately from the JSON-RPC body), negotiated `protocolVersion`, and the server's self-reported `serverName` / `serverVersion`. `fromInitializeResult` builds it; missing fields default to empty strings.
- `entities/mcp_tool.dart` — `McpTool`: `name` / `description` / `inputSchema` (the raw JSON Schema, kept verbatim; not modeled further in v1).
- `entities/mcp_tool_result.dart` — `McpToolResult`: `isError`, `textBlocks` (the `type: "text"` content items, the common case), and `rawBlocks` (every content item verbatim, so non-text blocks — images, resources — can still be shown as raw JSON).
- `mcp_argument_resolver.dart` — `resolveMcpArgValue` recursively resolves `{{var}}` / `{{$dynamic}}` tokens inside the tool-call arguments JSON, walking `Map`/`List` structurally and substituting **only String leaves** (keeps the document structurally valid even when a value contains quotes/braces). Delegates each leaf to `EnvironmentResolver.resolve`. Used by `McpPanel` at CALL time.

## Bloc (`lib/features/mcp/presentation/bloc/`)

`McpBloc` owns one `McpConnection` per tab (`Map<String, McpConnection>`) plus the derived per-tab state. It mirrors `RealtimeBloc`'s teardown discipline: a connection is closed on disconnect, on reconnect for the same tab, and on bloc `close()`.

- **Events** (`mcp_event.dart`): `McpConnectRequested(tabId, url, headers)`, `McpDisconnectRequested(tabId)`, `McpToolSelected(tabId, toolName)`, `McpToolCallRequested(tabId, toolName, arguments)`.
- **State** (`mcp_state.dart`): `McpState` holds a per-tab `McpTabSession` map. A session carries `status` (`McpConnectionStatus`: disconnected / connecting / connected / error), the `McpSession`, the advertised `tools`, the `selectedTool`, the last `McpToolResult`, a `calling` flag, an `errorMessage`, and a debug `log` of traffic. On connect the bloc lists tools and logs the server label; failures are logged via `dart:developer`'s `log(name: 'McpBloc')` and surfaced in `status: error`.

The panel selects only the requested tab's immutable session by identity.
The connection button selects its status and local connection key.
Retaining the whole BLoC state here can keep other tabs' old tool results
and schemas alive long after teardown. See also
[connection gestures](tabs-and-panels.md#connection-gestures).

The per-connection `connectionKey` is an in-memory identity. Discard stale
successes and failures after a reconnect, protocol switch, tab close or
reopen. Drop ownership before waiting for the transport to close. A
superseded handshake must close its own connection if it later succeeds.

The UI and `getman_connection` share one pending tool call per tab. The
bloc confirms acceptance to the sender. A second call in that tab returns
`MCP call in progress` to the agent. Other tabs can run independently. A
completion publishes its result or failure only under the matching tool.
Changing tools clears the visible result. A retry for the same tool can
keep a labeled previous result. The inline failure uses localized text.
The agent's inspect response retains its existing fields.

## Widgets (`lib/features/mcp/presentation/widgets/`)

- `mcp_connect_button.dart` — the CONNECT / DISCONNECT button for an MCP request tab, driven by the tab's connection status. It resolves `{{var}}` in the endpoint URL + headers **at press time**, reading the live config from `TabsBloc` (the URL bar doesn't rebuild on URL edits, so a snapshot would be stale).
- `mcp_panel.dart` owns the tool picker, JSON editors, CALL action and log.
  Key the form by tab, session and tool. Initialize controllers with that
  tool's schema, previous result and current draft. Defer later controller
  updates until after build. An `Expando` holds raw arguments and selection
  per connection and tool. Resolve tokens at call time. No editor value or
  controller is written to disk.

The tool picker scrolls separately when the form has enough space. In a
short panel it becomes a horizontal strip and the whole form scrolls.
Keep the same keyed form mounted on resize, including its focus and text
selection. F6 leaves the argument editor using the shared code editor
traversal. Reaching CALL by keyboard must never invoke it.
`ConnectionActionButton` also owns the press lifetime for CONNECT and
DISCONNECT. A new session invalidates a pending pointer release.

## Wiring

Bloc-over-service by design. `injection_container.dart` registers `McpService` and `McpBloc` as lazy singletons; `McpBloc` is provided in the root `MultiBlocProvider`. The connect button and panel render in the request area (`url_bar.dart` + `response_area.dart`), gated on `RequestKind.mcp`.

In the arguments editor, `CodeAutocomplete` replaces a prefix ending at the
caret. `variable_code_autocomplete.dart` suppresses a suggestion inside an
already paired name when characters would otherwise remain after insertion.
Moving to the end of the name restores completion.

## Desktop MCP server

The server is independent of MCP request tabs. Open **Request tools → MCP
server** or use the command palette. A single app-scoped `AgentServerCubit`
owns the session. Sharing is off by default. A saved pairing enables automatic startup.
The web stub and mobile platforms hide the command.

- `AgentServerRepository` is injected at boot. Its native implementation
  binds IPv4 loopback on a new port at Start or the saved port on resume. POST /mcp accepts
  JSON up to 64 KiB with a session Bearer token. Host must match the bound
  address and any Origin must match the local origin. GET returns 405.
  Session credentials never enter the emitted state, logs or storage.
  Explicit copy actions can put the token on the system clipboard.
- `AgentProtocol` implements stateless Streamable HTTP with JSON replies,
  initialize, ping, notifications and tools/list + tools/call. Supported
  protocol revisions are 2025-11-25, 2025-06-18 and 2025-03-26.
  `tool/getman_mcp.py` optionally adapts newline-delimited stdio via Python 3.
  It takes GETMAN_MCP_PORT and GETMAN_MCP_TOKEN from the environment.
- In the two scoped modes, `EditorWorkspace` maps selected aliases to live HTTP tabs across panels.
  `agent_diagnostics.dart` uses an explicit allowlist. Keep raw URLs,
  request/response data, field names, test names, logs and errors out of
  scoped tool results. `networkFailure` on a request tab is a transient enum reset
  on send. Metrics describe the displayed response, which can differ from
  the latest execution after time travel or a failed pre-request script.
  A bodyless HTTP result has zero bytes. A stored marker without a measured
  or declared length has `bytes: null`. Full access `getman_get_response`
  returns empty text and `bodyUnavailable` with the omission reason instead
  of paging through an internal notice. A complete empty result has no
  omission reason.
- Control tools are omitted from the default catalog. With **Allow control**,
  one temporary copy
  per source per session is allowed. A send runs preflight first. Approval
  is bound to a single snapshot and serial for 60 seconds. Check the live
  tab, execution ID and variables at approval, then guard the config again
  in TabsBloc before dispatch. Normal script trust and history rules apply.
  Stop invalidates pending actions and credentials before closing the socket.
  Already dispatched requests follow the normal cancellation flow.
- Exercise both transports with
  `GETMAN_TEST_STDIO=1 fvm flutter test test/features/mcp/agent_server_test.dart`
  on macOS or Linux with Python 3. The full boot harness verifies the dialog,
  default mode, session banner and stop action.

### Sending while the editor is busy

`AgentWorkspace.hasPendingEdit` checks the live tab for an unfinished
clipboard edit. Check when handling `getman_request_send`, again after
preflight and when approving a scoped send. Reject the old request if
the draft is still being edited. Clipboard completion does not dispatch
a request or reuse an approval.

### Full access

This mode requires explicit confirmation. A paired full session reuses
that grant and passes the desktop dispatcher to the resumed listener.
Without it, AgentProtocol neither advertises nor routes AgentCommand tools.
A full session starts with zero or more tabs. It uses live tab IDs across
all panels and includes tabs opened later. There is no RPC to escalate
from either restricted mode. Stop revokes the dispatcher and bearer token.

- `agent_commands.dart` defines the additional tools and validates schema
  keys, types, enums and bounds. `agent_edits.dart` patches configs, merges
  variable changes, and pages text or base64 content. Full access can read
  credentials and sensitive data. Never put parameters in activity labels.
- `agent_desktop.dart` resolves the current shell and dispatches through the
  same blocs as the interface. Replies reflect live state or describe a
  pending operation. Network requests, disk saves and dialog decisions can
  outlive the tool call. Use getman_diagnose and getman_get_response to
  check completion. HTTP sends still check preflight and script trust.
  Full access grants send approval at session start.
  The `agent_*_commands.dart` parts group private extensions on `_Editor` by
  workspace, tabs, collections, connections, library, preferences and search.
  Library commands use `compute` for HAR and HTTP imports and Postman export.
  After asynchronous conversions, `guard()` rechecks the session before
  opening a tab or returning the result.
  Duplicating a Playground keeps its source and variable scope without
  a tab write. Save a Playground before checkpointing it or setting a
  baseline. The editor hides these actions for temporary tabs too.
  `restore` captures the destination before reading the journal.
  `apply_playground` captures the source and the temporary copy. Both
  await an editor decision and report a changed request if an intervening
  edit or reopen invalidated those targets. Applying from a background
  tab keeps the current selection.
  Revert waits for previously queued collection edits, then checks that
  the session, draft, link and saved request are still current before
  reporting acceptance. A tab that began sending stays untouched.
  `getman_save_request` shares the editor save checks. Reject an expired
  session, changed destination or missing parent in the collection queue.
  A named copy of a linked request stays separate. A new request can
  report `linked: false` if the tab changed after the tree accepted the
  copy. Check its returned node before creating another copy. The receipt
  describes the live tree, and local persistence can still be pending.
  When closing a linked tab, confirm any unacknowledged local request
  write first. Check the live panel, link, opening, edit revision and
  configuration again in `RemoveTab`. A reopened tab with the same ID
  and content stays open. Recheck the session after
  each wait. `getman_tab` can report a pending discard dialog. A successful
  close reports the accepted removal from TabsBloc. Subsequent persistence
  of the tab list uses the standard recovery path.
- `getman_search` uses the same source selection, tab projection and
  query parser as the library. Resolve the providers for the requested
  sources only. Preserve search order and the existing page offset.
  Results carry labels and identities without matched text fragments.
- `getman_panel` uses `renameReviewedPanel` to check the panel name,
  workspace opening and session when applying `rename`. A stale rename
  reports `Panel changed`. The `close` action still opens the shared
  confirmation and reports a pending prompt.
- The `reorder` actions in `getman_tab` and `getman_panel` wait for the
  live workspace to accept the move. If the order changed meanwhile,
  the tool reports `Tab order changed` or `Panel order changed`. The client
  can read the current order before deciding whether to move again.
  A successful reply confirms the in-memory order. Persistence follows
  the same path as a pointer or accessibility move.
- `getman_snippets` and `getman_tab` group changes reject an unread local
  editor library. Only accept commands after a successful read. Use the
  same deletion and Undo path as the dialog.
- `agent_window.dart` renders the Flutter RepaintBoundary to a PNG MCP
  image and routes pointer, focus and text events inside the app. It
  excludes the session management dialog and does not synthesize OS events.
  The visible application can contain credentials. The user must trust
  every client with the token for the entire session.
- The boot test runs the HTTP MCP client against an isolated app profile,
  sends a real request to an ephemeral loopback fixture and exercises live
  collections, panel, tab, environment, screenshot and input commands.

A collection move waits for the decision in CollectionsBloc. If the tree
changes after preliminary validation, report the refused move to the caller.
See [collection mutations](collections.md#pure-tree-mutations).

### Pairing, events and semantic controls

- **Pair this agent** persists the chosen port, scope and SHA-256 digest of
  the random bearer token in `mcp-pair-v1.json` beside the profile. The
  app never saves the raw bearer. Scoped pairs keep the selected IDs across
  launches. A missing tab does not grant access to another one. The editor
  banner requests resume on mount. Bind failure leaves a visible recovery
  action. Closing the app preserves the pairing. STOP forgets it.
- **Full access** exposes `getman_wait_for_event`. Each session owns
  `AgentEvents`, fed from live editor blocs. The command dispatcher captures
  a cursor before changing state. Pass it as `after` to read even an event
  that arrived before the command completed. The ring stores the last 128
  events with type, optional tab and status. Up to 12 concurrent waits run
  outside the edit lock. Stop ends waits and drops all entries.
- `getman_ui` lists Flutter semantics and acts on a unique name or node ID.
  `agent_window.dart` checks session and dialog availability across the
  frame boundary. The cursor overlay owns the temporary semantics handle.
  `getman_search` and `getman_organize` share [collection logic](collections.md)
  with the UI. For a restore, save or removal of a smart filter,
  wait for the collection event's decision before reporting success.
  Restores check the exact Trash entry. Filter edits check the name and
  previous query. Permanent purges require the normal confirmation dialog.
