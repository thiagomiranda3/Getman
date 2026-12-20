# Getman — Backlog (organized by feature type)

> **How this is organized.** Open work is grouped **by feature type** in the
> "Open backlog" section below. Each item has an ID (stable across reorgs),
> a one-line idea, the **seam** (the real code hook it plugs into), and a rough
> effort (S/M/L). This backlog tracks **open work only** — completed items are
> dropped (git history + `CLAUDE.md` are the record of what shipped). The
> working agreement is at the bottom.

## API client priorities

Proposed after the [Bruno, Postman and Insomnia review](API_CLIENT_COMPARISON.md)
on 2026-12-19. Prioritize broken workflows, risk of accidental sharing and
everyday use. Prefer changes that work locally and reuse existing components.
Effort is relative. M crosses several components and L involves persistence,
platform integration or a new parser. These bands imply no release dates.

| Order | Goal | Items in suggested order |
|---|---|---|
| P1 | Move a collection into Git safely and inspect responses | H5 inherited auth · DW7 migration report · LW6 credential review · UX5 JSONPath |
| P2 | Reduce repeated setup and support other clients | LW1 vault · H6 folder headers · UX12 one-time input · DW8 Bruno · DW9 Insomnia · DW4 OpenAPI drift |
| P3 | Extend workflows once their prerequisites are stable | UX9 selective sync · UX8 contract checks · UX13 GraphQL completion · H7 multiple certificates · DW10 README link · DW11 shared scripts |

DW7 can start before H5 if the preview flags missing auth. Reuse the report
in DW8 and DW9. LW6 can use marked variables before LW1 ships. UX5 is
independent. See the [changelog](../CHANGELOG.md) for shipped features.

---

# Open backlog (by feature type)

## 🔐 Auth & Security

### H5 — Folder-level auth (make INHERIT FROM PARENT real)
- **Files**: `lib/features/collections/domain/entities/collection_node_entity.dart`
  (no auth field today), `lib/core/domain/auth_application.dart`,
  `lib/features/tabs/data/request_serializer.dart`, dispatch sites
  (`url_bar.dart`, `main_screen.dart` SendRequestIntent), Postman mapper
  (folder-level `auth` blocks are currently dropped on import), workspace
  serializer + git-mirror parity.
- **Problem** · Folders cannot hold auth. The [Postman mapper](../lib/core/utils/postman/postman_auth.dart)
  also collapses omitted auth and explicit `noauth` on import and omits both
  `none` and `inherit` on export. Those choices matter once a parent can
  supply credentials.
- **Fix**: add an optional `AuthConfig` to folders (+ editor UI on folder
  nodes), an ancestor walk at dispatch time (same shape as `collectVariables`,
  nearest ancestor wins), import Postman folder `auth`, mirror to
  `.folder.json` and show which ancestor supplies the effective auth.
- **Effort**: L. **Verify**: test nested folders, moves and the Postman
  round-trip. Distinguish omitted Postman auth under a parent from explicit
  `noauth`. Keep existing Getman `NO AUTH` requests unauthenticated. Show
  the source folder and keep preview, send and code generation consistent.
  Persist references for shared credentials and keep issued tokens local.

### H6 — Default headers on folders
- **M** · Extend the ancestor walk in `collections_tree_helper.dart` and
  merge headers before `request_serializer.dart` builds the outgoing request.
- **Acceptance** · A folder supplies `X-Tenant` to all descendants. A nearer
  value wins regardless of casing. Disabling it on a request suppresses it.
  Show its origin and keep authorization under H5. Mirror defaults once.

### H7 — Choose a client certificate by host and port
- **L** · Extend `client_certificate_tile.dart`, `network_config.dart` and
  `dio_adapter_config_io.dart` on desktop. Offer migration of the existing
  certificate with explicit scope.
- **Acceptance** · Two endpoints can use different identities. Re-evaluate
  each redirect and WebSocket destination. An unmatched host gets no scoped
  identity. Report unreadable credentials before attempting a matched call.

---

## 🧭 UX, Layout & Accessibility

### L13 — Compact-phone (≤500px) can't close a panel  *(tab-panels follow-up)*
- **Files**: `lib/features/tabs/presentation/widgets/tab_switcher_sheet.dart`
  (the panel-chip row / `_PanelChip`);
  `lib/features/tabs/presentation/widgets/panel_close_coordinator.dart`
  (`closePanelWithSavePrompt` already exists + works).
- **Problem**: The tab-panels feature deliberately scoped the compact-phone
  bottom-sheet panel UI to create / switch / rename / move only (spec §8.3) —
  there's no ✕/close affordance, so a phone-width user can't close a panel at
  all. Desktop/tablet close via the `PanelSelector` row ✕.
- **Fix**: Add a close affordance to each panel chip/row in the switcher sheet
  that calls `closePanelWithSavePrompt(context, panelId)` (the sheet's context is
  below `MaterialApp`, so the existing coordinator works). Hide it when only one
  panel remains.
- **Effort**: S. **Verify**: extend `tab_switcher_sheet_test.dart` — close a
  clean panel → `RemovePanel`; affordance absent with one panel.

### L14 — Panel widgets hardcode a few layout sizes/paddings (not in `AppLayout`)  *(tab-panels follow-up)*
- **Files**: `panel_selector.dart` (module-level `_labelMaxWidth=120`,
  `_labelMaxWidthCompact=64`, `_menuWidth=260`, `_menuGap=4`);
  `request_tab_chip.dart` (`_TabDragFeedback` paddings); `tab_switcher_sheet.dart`
  (panel-chip paddings).
- **Problem**: CLAUDE.md's "Mandatory rules" mandates no hardcoded
  sizes/paddings in widgets (pull from `context.appLayout`). The panels pass
  left a few literals; not `custom_lint`-caught (that rule only covers colors).
- **Fix**: Add fields to `AppLayout` (e.g. `selectorLabelMaxWidth`,
  `panelMenuWidth`, a chip padding) and route these through all theme builders.
- **Effort**: S. **Verify**: analyze clean; rendering unchanged. *Note*: debatable
  whether menu-overlay geometry belongs in the theme extension; consider lifting
  `EnvironmentSelector`'s identical 120 label cap at the same time.

---

## 🪶 Lightweight & Privacy

> Keep everyday work fast, offline and available without an account.
> Users choose what to share and which repository receives it.

### LW1 — Encrypted-at-rest secrets (local vault)
- **Idea**: secret env vars are masked on export today but stored **plaintext**
  in Hive (`secretKeys` only flags them). Offer optional encryption of secret
  *values* with a passphrase / OS keychain, so secrets at rest are never
  readable from a copied box. Cover folder values too. Postman also offers
  a [local vault](https://learning.postman.com/docs/use/postman-vault/manage-vault-secrets).
- **Seam**: `EnvironmentModel.secretKeys` (`HiveField(3)`, typeId 4) + a crypto
  layer at the Hive read/write boundary; a passphrase/keychain unlock on launch.
  Send-time resolution must stay unchanged (decrypt → resolve like any var).
- **L** · Verify migration and restart, a locked vault blocks dependent sends,
  and ordinary exports contain only references. Distinguish protected backups
  from live storage. Document platform coverage before enabling migration.

### LW3 — First-time Git workspace setup
- **M** · [Sync and conflict resolution already ship](architecture/git-sync.md).
  Guide users through `workspace_settings_tile.dart` and `branch_chip.dart`.
  Show the local folder, branch and remote before the first sync. Cancellation
  leaves the repository untouched.

### LW4 — "What Getman stores" data inspector
- **Idea**: a settings panel listing every local Hive box with its size/count
  and a per-category clear button. Builds trust ("nothing leaves this machine")
  and keeps the install lean.
- **Seam**: `core/storage/HiveBoxes` (box-name constants) + a settings section;
  reuse `ConfirmDialog` for clears.
- **Effort**: M.

### LW5 — Cold-start & memory budget guard
- **Idea**: make "lightweight" measurable — a perf smoke test asserting boot
  time stays under a budget so we catch regressions as features land.
- **Seam**: `main.dart` / `di.init()` (already opens boxes in parallel via
  `Future.wait`); add a timing probe + a test.
- **Effort**: S–M.

### LW6 — Review literal credentials before sharing
- **M** · Check structured auth and known sensitive headers before the
  workspace serializer writes a file or the Postman exporter emits JSON.
  Reuse the folder secret mask and offer to replace a literal with a local
  variable. Never open a dialog from an unattended mirror write.
- **Acceptance** · A synthetic bearer token, API key or OAuth client secret
  triggers a masked finding showing the request and field. Hold the affected
  write and surface it in workspace review. After replacement, disk and
  export contain only the reference. Do not change unrelated files or claim
  coverage of arbitrary text. Keep password-protected backups separate.

---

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

### DW4 — OpenAPI drift detection
- **Idea**: re-sync a collection imported from a spec when that spec changes;
  flag added/removed/changed endpoints instead of a blind re-import.
- **L** · Keep a local baseline of imported operations in
  `core/utils/openapi/` linked to stable request IDs. Match unique operation
  IDs first, then method and path. Ask about ambiguities.
- **Acceptance** · Compare two user-selected specs. Separate upstream changes
  from local edits. Show additions, removals and changed parameters without
  writing to the tree. The same input twice yields no drift. UX9 applies
  selected changes later.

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

## Migration and reuse

### DW7 — Preview partial Postman imports
- **M** · Add a read-only report before `postman_import.dart` creates nodes.
  List the affected collection, folder or request, the unsupported feature
  and what will be skipped. Keep strict import available.
- **Acceptance** · A v2.1 collection with blank hooks, a real script and plain
  requests can import the compatible subset after confirmation. Flag every
  request affected by skipped parent logic. Never fetch, run or grant trust
  to foreign scripts. Preserve inert Getman script metadata. Cancellation
  writes nothing and malformed input still fails validation.

### DW8 — Import Bruno OpenCollection YAML
- **L** · Map a user-selected OpenCollection 0.1 directory to
  `CollectionNodeEntity` and `HttpRequestConfigEntity` through the DW7 preview.
  Start with desktop HTTP requests, folders, variables and basic auth types.
- **Acceptance** · Import a nested sample twice into separate collections.
  Preserve order and placeholders. Report unsupported scripts, legacy
  `.bru` files and unrecognized versions. Leave the source tree intact and
  never follow file references outside it.

### DW9 — Import Insomnia v5 YAML
- **M** · Reuse the DW7 preview and map HTTP resources, folder relationships
  and simple environment values to `CollectionNodeEntity` and `EnvironmentEntity`.
- **Acceptance** · Preserve two same-named requests under different parents.
  Show unsupported template tags, plugins and scripts per request. Require
  review before import. Never evaluate tags or activate imported environments.

### DW10 — Open an OpenAPI import from a README
- **M** · Add a static web link in `app_router.dart` that pre-fills the URL
  in `spec_import_dialog.dart`. Document the Markdown snippet.
- **Acceptance** · Show the destination before fetching. Require explicit
  confirmation, reject embedded credentials and allow only public HTTPS
  specs. Offer file import on CORS failure. Opening a link never sends an
  API request, executes scripts or mutates a collection.

### DW11 — Reuse scripts at folder scope
- **L** · Extend `execute_request_use_case.dart` and the existing
  [script trust model](architecture/scripting.md) after H5. Start with one
  shared pre-request hook per folder.
- **Acceptance** · Preview the ordered sources from root to request.
  Moving a request to a different chain or editing any source invalidates
  the previous approval. Untrusted code stays inert. Enforce a shared
  execution budget and label console output by source.

## Additional workflow ideas

| ID | Feature | First useful increment |
|---|---|---|
| UX5 | JSONPath projection · M | Extend `json_path.dart` with a separate multi-match query and connect it to `response_body_view.dart`. Copy results of `$.orders[*].id`, distinguish missing paths from JSON null, bound large results and clear back to the original. History and raw export stay unchanged. |
| UX6 | Private notes | Keep local Markdown notes separate from shared request descriptions. |
| UX8 | Contract validation · L | Extend DW4's operation link and `normalized_api.dart` with JSON response schemas by status and media type. Show the failing path, expected type and observed type. Report unsupported schema features as unchecked. |
| UX9 | Selective OpenAPI sync · L | Apply selected DW4 changes via `collection_builder.dart`. Preserve IDs, scripts, examples and local edits. Ask about conflicts, never delete silently and verify a repeat sync makes no further changes. |
| UX12 | One-time input · M | Resolve a named prompt after scripts and before dispatch in `execute_request_use_case.dart`. Collect each name once. Cancel sends nothing. Keep input out of saved requests, history, inspector and logs. Require interactive input for every send. |
| UX13 | GraphQL editor suggestions · M | Share the schema from `graphql_explorer.dart` with `json_code_editor.dart`. Suggest fields for the current parent type and flag unknown fields. Invalidate suggestions when the endpoint or auth changes. Editing offline still works. |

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
