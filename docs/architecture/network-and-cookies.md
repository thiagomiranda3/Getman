# Network & cookies — Dio client, redirects, mTLS, realtime, the cookie jar

> Deep-dive for the network layer (the Dio client, the manual redirect loop, mTLS, adapter rebuilds), the realtime transports (WebSocket + SSE), and the cookie jar. Loaded on demand — see the routing table in CLAUDE.md. For "where is X" lookups use docs/CODEMAP.md.

Networking is `dio` (cancel tokens wrapped by `NetworkCancelHandle`). The live client is `NetworkService` (`lib/core/network/network_service.dart`).

Each send has a private `_RedirectChain` in `redirect_chain.dart` that owns
the current URL, method, headers and payload. `_inspect` in `inspect_hop.dart`
records the outgoing hop with OAuth masking. `_ResponseReader` in
`response_reader.dart` handles stream limits, decoding, timing and metadata
for the final response.

## Large uploads

The redirect chain encodes strings of at least 64 Ki characters once in
a desktop isolate or via TextEncoder in a Web Worker. The Worker also
decodes large textual responses. Latin-1 preserves each byte as one code
unit, matching Dart even for the C1 range. The redirect chain sends encoded
text and binary buffers of at least 64 KiB as a fresh
stream of 64 KiB views per hop. This bypasses Dio's eager 1 KiB chunk copies.
Content-Length counts encoded bytes, the inspector can read the original
text or binary size, and a bodyless redirect clears the buffer. Cancellation
is checked on both sides of background encoding.

## Timing waterfall

NetworkService records cumulative stopwatch microseconds after each redirect
has drained, on receipt of the final headers and when reading the body ends.
The duration control opens the same waterfall on both response layouts.
Connection setup, upload and server wait share the headers interval. Dio
does not expose individual DNS, TCP or TLS measurements here. Decoding
after the stopwatch stops is excluded. Missing measurements hide the chart.

## Local failure diagnostics

`NetworkService.mapDioException` keeps the transport phase. The native
`transport_failure_io.dart` adapter recognizes socket and TLS causes. On web,
the browser can signal offline mode but often hides the underlying reason.
Unknown connection failures stay generic.

`NetworkFailureType.code` is the stable, locale-independent body for a local
failure (status 0). Send and history paths discard exception text, which can
contain resolved URLs, filenames and request values. `fromStored` maps known
legacy messages using a bounded prefix. The UI renders, copies and saves
only localized guidance plus the code. No data migration is needed. HTTP
responses including 4xx and 5xx retain their original payloads and metrics.

## Restricted HTTP sends

`NetworkService.buildDio` and `applyConfig` record the TLS verification
setting of the configured client. `_RedirectChain.send` checks the current URL
on every hop against `NetworkCancelHandle.secretDestinations` before issuing
a guarded request. Only exact HTTPS origins with the effective port qualify.
The web adapter, clients with unknown or disabled verification, userinfo and
explicit Host overrides fail closed. These rules do not affect ordinary
requests. Certificate selection remains independent. See
[variable dispatch](environments-and-chaining.md#explicit-transformations-and-destination-restrictions).

## Manual redirect loop

`SettingsEntity.maxRedirects` (default `5`) is stored on `BaseOptions.maxRedirects` but **enforced by `NetworkService`'s manual redirect loop**, not by Dio's own follow-redirects. Each hop is sent with `followRedirects: false` so the cookie interceptor runs per hop:

- A login 302's `Set-Cookie` is captured and re-matched on the next hop.
- 303 / POST-301/302 become bodyless GETs; 307/308 keep method + body.
- Credential headers are stripped when a redirect changes scheme, host, or
  effective port — the full
  dart:io `nonRedirectHeaders` set (`authorization`, `www-authenticate`,
  `cookie`, `cookie2`), so a hand-typed `Cookie:` row never follows a
  redirect to a different origin (including HTTPS → HTTP and same-host port
  changes). Explicit default ports are equivalent to omitted ports. Jar
  cookies re-match per hop using normal domain/path/Secure rules regardless.

## Response size

The response reader records the size of a complete text body at the
decoder boundary, after decompression and before character conversion.
`HttpResponseEntity.textByteLength` is transient. Keep it when passing the
same body through, drop it for changed text or metadata-only snapshots.
Include it in equality and in the viewer selection. A byte-order mark
alone consumes bytes even though it produces no visible text.

`knownResponseSizeBytes` uses the binary buffer length where present.
Empty transfers, including HEAD with a resource length, report zero.
Otherwise a valid text Content-Length takes precedence over the measured
decoder input. For a complete body with neither, count the UTF-8 bytes
once per immutable response without allocating another buffer. An
incomplete body with no known size keeps the missing-value marker.

## Bounded response decompression

`NetworkService` caps both received bytes and decompressed bytes at
`kMaxRenderableResponseBytes`. Native residual gzip/x-gzip/deflate decoding
uses `content_encoding_io.dart`: a worker isolate runs the SDK's chunked zlib
decoder with an output sink that rejects the first block exceeding the cap.
It retains at most the cap in output, plus the codec's current block and
internal buffers; it never materializes the full oversized expansion. The
wire input is still bounded and buffered before decoding.

Overflow is distinct from invalid compressed data: it returns no partial
payload and never triggers the raw-deflate fallback. The reader keeps the
existing storage marker and an in-memory `ResponseBodyIssue.bufferLimit`.
Both stream and expansion limits produce a `>` size lower bound. Only a
declared length known before reading gives a total. The viewer localizes
the explanation without exposing the marker as response data. Deflate tries
zlib-wrapped data before raw deflate on format errors. Malformed and already
decoded input retains its original bytes. Gzip-typed payloads still skip
attempt-decoding so downloaded `.gz` archives stay intact.

The conditional web stub performs no decompression: browsers already decode
the response, and the network stream cap applies to those decoded bytes.

Cancellation is checked again when background decompression finishes, before
returning either a decoded body or an overflow placeholder. A cancelled send
therefore skips history recording and rule evaluation.

## Implicit request headers (what the client adds on top of the HEADERS tab)

Dio and dart:io add headers the user never typed. Keep this list in sync with `autoGeneratedHeaders()` (`lib/core/network/auto_generated_headers.dart`), which is what the HEADERS tab shows for them:

- **Content-Type** — Dio's `ImplyContentTypeInterceptor` sends `application/json` for a `String` body with no Content-Type, and `multipart/form-data; boundary=…` for `FormData`. Getman makes the raw case explicit in `BodyTypeUtils.applyContentType` (send path AND code-gen) so the wire, the HEADERS row and generated snippets agree; multipart is still stripped on the send path so Dio owns the boundary.
- **Content-Length** / **Host** — computed by dart:io per send.
- **User-Agent** — dart:io's `Dart/<major.minor> (dart:io)` unless a row sets one (`defaultUserAgent()` rebuilds the string; null on web).
- **Accept-Encoding: gzip** — added by dart:io unless a row sets one (see the content-encoding notes in `network_service.dart` before letting `br`/`zstd` through).
- **Authorization / api-key header** — from the AUTH tab via `resolveAuthApplication` (skip-if-set).
- **Cookie** — from the jar (`cookie_interceptor.dart`); shown in the Cookies manager, not in the HEADERS tab.

## Adapter rebuilds, timeouts, mTLS

`applyConfig` (on `NetworkService`, `RealtimeService`, AND `McpService` — all three are pushed by `NetworkSettingsListener` and wired with the same adapter + cookie interceptor in DI) rebuilds the HTTP adapter **only when an adapter-relevant field changed** (`NetworkConfig.sameAdapterConfig`) and closes the replaced adapter. Timeout/redirect edits mutate `BaseOptions` in place — on all three services, BEFORE the adapter early-return (the SSE Dio keeps `receiveTimeout` unlimited: it is a long-lived stream).

WebSocket connects send the tab's enabled headers with the handshake on
dart:io platforms (`web_socket_connector_io.dart` → `IOWebSocketChannel`)
**and honor the last-applied `NetworkConfig`** — verify-SSL off, proxy, mTLS,
connect timeout — via a `customClient` HttpClient built by
`buildConfiguredHttpClient` (`dio_adapter_config_io.dart`), so a wss://
endpoint behaves like its https:// counterpart. `RealtimeService` seeds that
config from the Dio `buildSseDio` built (DI constructs the Dio; the settings
listener only fires on changes) and refreshes it on every `applyConfig`.
The web stub ignores headers and config (browser API limitation).

`TabCloseTeardownListener` tracks request kinds across all panels, including
tabs opened after startup. Removing a tab or changing its protocol retires
the prior session through `RealtimeTabsClosed` or `McpTabsClosed`. Moving
a tab keeps its connection. Only a closed tab releases the GraphQL editor
index. Restoring a closed tab restores the draft without a live transport.

The PEM certificate, key and optional passphrase fields are a local draft.
**Assign host** moves the draft into `clientCertificates`. Existing installations
keep their file choices and must assign a host before using mTLS. The identity
matches only HTTPS and WSS at that exact host and port (443 if omitted).
Changing the bindings replaces the adapter and closes old connection pools.

`_DestinationAdapter` in `dio_adapter_config_io.dart` selects a separate pool
per identity or the certificate-free pool. Each HTTP hop selects again.
For a matching destination the first connection must load the PEM files
successfully before dialing. Automatic redirects are disabled when bindings
exist to prevent a shared TLS context from following to an unrelated origin.
Only NetworkService follows redirects manually. SSE, MCP and WebSocket upgrade
calls must use their final URL. The web build leaves TLS to the browser.

All network settings reach the live Dio via `NetworkSettingsListener.listenWhen` (`lib/features/settings/presentation/widgets/network_settings_listener.dart`), which calls `NetworkService.applyConfig` **and** `RealtimeService.applyConfig` on settings changes.

## Realtime — WebSocket + SSE

WebSocket rides on `web_socket_channel`; SSE rides on a `dio` response stream via `SseParser`. Both are driven by `RealtimeBloc` over `RealtimeService` (`lib/core/network/realtime_service.dart`). This is bloc-over-service by design — no full domain/data split.

- `RealtimeService` takes an optional `webSocketFactory` (defaults to `connectWebSocketChannel`, signature `(Uri, headers, NetworkConfig)`) so WS teardown and config plumbing are unit-testable with a fake channel.
- The SSE Dio is built via `RealtimeService.buildSseDio(NetworkConfig, [cookieInterceptor])` — same verify-SSL / proxy / mTLS adapter, connect timeout, and cookie jar as the main client (receive timeout stays unlimited — long-lived stream).
- An SSE non-2xx response surfaces the HTTP status. Cancel the Dio token
  to stop its adapter and cancel the downstream subscription to release
  unread bytes. Do the same for headers arriving after disconnect. Only
  a successful end of the stream flushes an unfinished event.
- Binary WS frames log as a `[binary frame · N bytes]` placeholder.
- WS connects honor verify-SSL / proxy / mTLS / connect timeout on dart:io via `IOWebSocketChannel.connect(customClient:, connectTimeout:)` — see the adapter section above.

`RealtimeBloc` holds one connection + frame log per tab; `realtime_panel.dart` is the live WS/SSE view (the composer is WS-only).

The live panel uses separate selectors for the status, this tab's frame
list and the WebSocket composer. A rejected SSE request can go straight
from disconnected to error. Each batch replaces the frame list, including
a rollover with the same length and last timestamp. Keep buttons on a
status and identity projection so they cannot retain earlier log payloads
or the state of other connections.

The browser owns proxy, certificates and cookies. A settings change keeps
the browser adapter in place. On desktop a change to adapter settings
closes the old adapter after replacing it.

`SseParser` scans each new fragment once and buffers only an unfinished
line and the pending data fields. A final CR waits for the next chunk or
`flush()`. Keep the pending-text limit in UTF-16 code units after scanning
complete lines. The same parser handles MCP response streams.

On JS, a short substring may keep the original packet alive even when a
frame has been shortened. Detach a completed data field if a substantial
prefix or suffix would remain pinned. Detach the displayed WebSocket
prefix before appending its size marker. Joining two nonempty pieces
also handles a boundary within a UTF-16 pair without decoding the string.

Live log lines use the immutable frame instance as their source and the
tab and connection as the viewport key. The typed log selector follows
only this connection and its frame list. A batch must preserve object
identity and order for its surviving events. See
[log rendering](theming.md#rolling-log-rows) for the viewport contract.

On shutdown, both realtime and MCP BLoCs stop accepting new opens, detach
their current sessions and start each teardown before waiting. One slow
socket must not keep unrelated sessions open.

A unique object identifies each connection. Transfer ownership synchronously
before awaiting teardown. Queued batches, sends and connection callbacks
must still belong to the current session. Disconnect flushes the last batch
and disables sending immediately. The first terminal frame stops sends
and ends the session. Ignore later events, including a close following an
error, so the user can still read the reason. A failed final close is
logged by type only and cannot replace the original error.

Each pending queue holds up to 500 entries, just like the visible log.
Drop the oldest on arrival, before the timer has a chance to run. SSE
delivers events directly from the parser to the queue, so a large burst
within one network chunk needs no second list of events or pending stream
callbacks. Its synchronous broadcast is fed only by asynchronous sources.

A WebSocket channel can exist before the upgrade succeeds. Reserve its
`handshakeKey`, subscribe to the stream and pause delivery until
`WebSocketConnection.ready` completes. Recheck ownership before resuming.
The previous disconnected session owns the log and disabled draft until
then. Failure appends one error. Cancelling invalidates the key before
awaiting teardown, so a late successful upgrade cannot re-enable SEND.
The transport can still finish connecting after cancellation was requested.
`ConnectionActionButton` discards repeated activation keys and pending
gestures whose session changed. A deliberate cancel can still stop the
same connection if the handshake finishes before pointer release.

`_WebSocketComposer` stores the current editing value in a weak table keyed
by the local connection identity. Remounts can restore unsent text and
selection without keeping the editor alive. Disconnect keeps the unsent
draft disabled. A new session starts empty. Only a positive local send
acknowledgement clears the submitted text, and only if the user has not
replaced it. This acknowledgement does not establish remote delivery.

## Cookies — the jar

A Hive-backed cookie jar: `CookieStore` (abstract) / `InMemoryCookieStore` (runtime impl: matching, expiry, ordering) + `CookieInterceptor` on the live Dio. Durable backing is `features/cookies/data/hive_cookie_persistence.dart` (the `cookies` box, `StoredCookieModel` typeId 6, keyed by `domain|path|name` with one put/delete per cookie). `StoredCookieModel.hostOnly` (`HiveField(7)`, default `false`) is the RFC 6265 host-only flag — an absent Domain attribute means exact-host match.

`CookieStore` exposes `all()` + `remove(cookie)` for the manager UI (`cookies/presentation/widgets/cookie_manager_dialog.dart`, reached via Settings → COOKIES → **MANAGE**, guarded by `ConfirmDialog` for the destructive actions); otherwise the feature is infra-only (no domain/data split).

A height-limited header keeps Retry and the filter reachable while the
cookie list builds lazily. Keep both inside a single traversal group in
widget order. A clipped row can otherwise take focus ahead of Retry when
the user moves backwards from the field.

The manager sorts one snapshot at open and after mutations. Its filter reads
only names, domains and paths. A single selected cookie can display its value
until the query changes, another cookie is revealed or the dialog closes.
Row keys use the escaped cookie identity. The delete confirmation includes
the path, and clear-all stays disabled while the list is filtered. The manager
does not change the values sent by the interceptor or their storage format.

The manager and Network settings share `CookieRemovalNotice`. Confirmations
check the live object identities against the displayed targets. A changed
selection needs review. `InMemoryCookieStore` drops the confirmed cookies
immediately. Failed removals retain operation identities per key in memory
and expose a `CookieRemovalRecovery` status. Retry queues the latest value
or a deletion for each failed key. It never repeats clear-all. A later
automatic capture can supersede an outstanding key. Neither the warning nor
a storage failure includes cookie contents. A failed clear with no known
keys has no retry snapshot. Ask for a new confirmation from Network.

### Round-trip

1. `cookie_interceptor.dart` — attaches the `Cookie` header on request, captures `Set-Cookie` on response (once per hop, thanks to the manual redirect loop above).
2. `cookie_store.dart` / `in_memory_cookie_store.dart` — the abstract jar + runtime impl.
3. `hive_cookie_persistence.dart` — flushes each mutation to the `cookies` box.
4. `cookie_manager_dialog.dart` — the manager view over `CookieStore.all()` / `remove()`.

## Text response decoding

After stream collection/decompression/classification, textual bodies over
64 KiB decode in a `compute` worker on native platforms. The callback is static
and receives only bytes and headers, preserving UTF-8/Latin-1 behavior without
capturing Dio or sockets. Cancellation is checked after the worker returns,
before any response can reach history. Smaller bodies decode inline.

## OAuth 2.0

`OAuth2RepositoryImpl` uses a separate bounded HTTP transport with certificate
verification, no cookie jar and redirects disabled. Only loopback providers
may use HTTP. The access and refresh tokens stay in memory, keyed by request
ID, resource origin and resolved settings. Concurrent exchanges share a
future. Expiry triggers refresh or a fresh grant before dispatch. The resource
request is never replayed on a 401.

Desktop authorization code uses S256 PKCE and the system browser.
`oauth_callback_io.dart` temporarily binds a loopback socket, validates the
callback host, path and state, and closes on completion, timeout or cancellation.
This needs the macOS network server entitlement. The web stub cannot bind
a receiver. Client credentials requires no browser.

## Request Inspector

TabsRepositoryImpl attaches an execution-local RequestInspection to the
cancellation handle. NetworkService copies Dio request options after the
interceptors on each hop and includes inferred native transport defaults.
Failures without an HTTP status use zero. OAuth Authorization is masked at
capture. Other sensitive fields and known secret values are masked by
default at display and cURL export. Previews of multipart, binary and text
over 64 Ki characters disable export. Only the latest send has a trace.

## GraphQL explorer

Load schema issues an explicit GraphQL introspection POST through the
TabsRepository with the current auth, headers and variable map. It skips
scripts and request history. Closing the explorer cancels the fetch.
Field suggestions, argument types and documentation come from this
schema. Confirming a field path changes the editor only.
