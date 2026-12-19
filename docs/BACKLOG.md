# Getman — Backlog (organized by feature type)

> **How this is organized.** Open work is grouped **by feature type** in the
> "Open backlog" section below. Each item has an ID (stable across reorgs),
> a one-line idea, the **seam** (the real code hook it plugs into), and a rough
> effort (S/M/L). This backlog tracks **open work only** — completed items are
> dropped (git history + `CLAUDE.md` are the record of what shipped). The
> working agreement is at the bottom.

The [updated client comparison](API_CLIENT_COMPARISON.md) maps the next
14 proposals to evidence from Getman, Bruno, Postman and Insomnia. Twelve
are new. LW4 and DW2 have revised scope. The first 16 delivered IDs remain
reserved. See [CODEMAP](CODEMAP.md) for the implementation.

| Priority | Suggested order within this review |
|---|---|
| P1 | LW7 → DW12 → UX14 → LW4 → DW2 |
| P2 | DW13, UX15, UX16, DW14, LW8 |
| P3 | DW15, DW16, DW17, UX17 |

These priorities apply only to this review. S, M and L indicate relative
effort. The other open items below keep their existing status.

---

# Open backlog (by feature type)

## 🧭 UX, Layout & Accessibility

### UX14 — Suggest keys in JSONPath projections

- **P1 · S–M**. Use `json_projection_dialog.dart` and `JsonPath.project` in
  `json_path.dart` to suggest keys from a bounded sample at the cursor.
  Quote keys that contain dots or spaces. Keep singular script lookup intact.
- **Verify** that `$.orders[*].` suggests a key found only on the second
  element. A key named `item.id` inserts bracket notation. Limit work on large
  arrays and discard stale suggestions when the expression changes.

### UX15 — Locate OpenAPI definition problems before import or sync

- **P2 · M**. Extend `spec_normalizer.dart`, `ref_resolver.dart` and
  `spec_import_preview.dart` with diagnostics for duplicate operation IDs,
  missing internal references and undeclared path parameters. Reuse the
  diagnostics in `openapi_sync_dialog.dart`.
- **Verify** that both paths for a duplicate ID are shown. A missing pointer
  identifies its operation. External references stay offline and clearly
  marked. Cancellation leaves the collection untouched.

### UX16 — Check composed JSON response schemas

- **P2 · M–L**. Extend `response_contract.dart` to handle `allOf`, `anyOf` and
  `oneOf` using one shared evaluation budget. Keep unsupported or incomplete
  results distinct from a confirmed pass or failure.
- **Verify** that two matching `oneOf` branches fail, a valid `anyOf` branch
  succeeds, and a missing required property in an `allOf` branch reports its
  path. A truncated branch that could change the verdict yields “unchecked”.

### UX17 — Complete GraphQL arguments and flag missing inputs

- **P3 · M**. Reuse `GraphField.args` in `graphql_completion.dart`. Fetch
  argument defaults during explicit introspection in `graphql_schema.dart`
  before identifying required arguments. Suggest matching declared variables.
- **Verify** that a non-null argument with a default can be omitted. Skip
  unresolved fragments, comments and strings. Typing never starts a network
  request, and advisory warnings never block sending.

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

### LW3 — First-time Git workspace setup
- **M** · [Sync and conflict resolution already ship](architecture/git-sync.md).
  Guide users through `workspace_settings_tile.dart` and `branch_chip.dart`.
  Show the local folder, branch and remote before the first sync. Cancellation
  leaves the repository untouched.

### LW4 — Show what the local vault covers

- **P1 · M**. Build the existing storage inspector idea around `HiveBoxes`,
  `vault_boxes.dart` and `StorageBackend`. Show counts and actual protection
  by category, including tabs, journal, history and cookies. Distinguish
  pending activation from an unlocked vault and list external Git files
  separately. Show sizes only where reliably available.
- **Verify** before activation and after restart. Show no values or file
  contents. A confirmed history clear affects only history. Cancellation
  preserves every category. Keep vault keys and pending restores out of
  generic cleanup actions.

### LW7 — Review query and form credentials before sharing

- **P1 · M**. Extend `credential_review.dart` and `credential_review_dialog.dart`
  to cover common credential names such as `access_token`, `api_key` and
  `client_secret` in URLs, disabled parameters and text form fields. Reuse
  `url_query_utils.dart`. Identify repeated rows individually and offer a
  local secret reference. Avoid scanning arbitrary text or reading files.
- **Verify** both Git mirroring and Postman export with dummy values. No
  literal appears in the report or shared artifact. Preserve duplicate order,
  disabled state, escaping and existing placeholders. Cancelling writes
  nothing and resolving the reference produces the original wire value.

### LW8 — Limit individual secret references to approved destinations

- **P2 · L**. Add optional local bindings for a secret to exact HTTPS hosts
  and ports. Trace references through `environment_resolver.dart` and
  `execute_request_use_case.dart`. Check the final target and each redirect
  in `redirect_chain.dart`. Keep restrictions local and separate from mTLS.
- **Verify** with a nested reference and two test hosts. The permitted host
  receives the value. A different port, an unapproved redirect or a client
  that cannot enforce the restriction stops before sending the restricted
  value. Scripts, generated snippets and logs receive no restricted plaintext.
  Unrestricted variables keep existing behavior.

### LW5 — Cold-start & memory budget guard
- **Idea**: make "lightweight" measurable — a perf smoke test asserting boot
  time stays under a budget so we catch regressions as features land.
- **Seam**: `main.dart` / `di.init()` (already opens boxes in parallel via
  `Future.wait`); add a timing probe + a test.
- **Effort**: S–M.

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
| TH01 | OUTRUN | Pink and cyan wireframe mountains, a striped sun and a scrolling grid with pointer parallax. Use a starry purple sky at night and peach, lavender and sky blue by day. Give buttons diagonal cuts, italic labels and neon edges. Show an equalizer while sending. | L |
| TH02 | SAKURA | Japanese ink strokes on rice paper with soft pink accents. Falling petals drift around the pointer. | M |
| TH03 | BLUEPRINT | White drafting lines on engineering blue, dimension marks around panels and a coordinate readout that follows the pointer. | M |
| TH04 | CYBERPUNK | Electric yellow, black and red with asymmetric controls, holographic panels, pulsing circuits and subtle glitches. | M |
| TH05 | COMIC BOOK | Halftone shading, bold outlines, speech bubbles and illustrated action effects. | M |
| TH06 | PAPER CRAFT | Layered paper cutouts, folded corners, realistic shadows and origami tabs that unfold on selection. | M |
| TH07 | PIXEL QUEST | A 16-bit landscape with pixel lettering and game controls. Clouds and small characters move through a day and night cycle. | L |

### Film and science fiction

| ID | Theme | Visual direction and motion | Effort |
|---|---|---|---|
| TH08 | TRON | Luminous blue and orange circuits on black panels with light trails running along their edges. | M |
| TH09 | INTERSTELLAR | A rotating accretion disk around a black hole. Use a shader to bend the star field as the pointer approaches. | L |
| TH10 | DUNE | Geometric panels in gold, sand and terracotta against a desert with drifting sandstorms. | M |
| TH11 | BLADE RUNNER | A layered procedural skyline with flying vehicles, rain on glass, neon reflections and holographic signs. Orange haze softens the city in light mode. | L |
| TH12 | ALIEN | A 1970s industrial computer with green monitors, mechanical indicators and a sweeping radar display. | M |
| TH13 | PIP-BOY | Green or amber phosphor terminal with mechanical buttons, CRT scanlines and subtle signal interference. | M |

### Retro computing

| ID | Theme | Visual direction and motion | Effort |
|---|---|---|---|
| TH14 | WINDOWS 95 | Raised gray controls, blue title bars, pixel icons and an animated hourglass while sending. Use charcoal industrial panels in dark mode. | M |
| TH15 | FRUTIGER AERO | Glossy translucent buttons, blue sky, vivid grass and floating bubbles inspired by early 2000s desktop design. | M |
| TH16 | GAME BOY | Four-tone monochrome LCD with a visible pixel grid and tactile handheld controls. | M |
| TH17 | MACINTOSH | A 1984 desktop with black and white stippling, bitmap lettering and crisp window frames. | M |
| TH18 | VHS | Analog grain, tracking lines, subtle color separation and a running tape counter. | M |

### Landscapes and ambient scenes

| ID | Theme | Visual direction and motion | Effort |
|---|---|---|---|
| TH19 | DEEP SPACE | A spacecraft console overlooking colorful nebulae, planets, parallax stars and occasional meteors. | L |
| TH20 | OCEAN | Translucent panels in deep blue and turquoise with ripples, rising bubbles and underwater light rays. | M |
| TH21 | AURORA | Moving northern lights above snowy mountains, a starry sky and ice-like panels. | L |
| TH22 | LOFI | A cozy room that follows local time, with morning coffee, sunset, a night lamp and rain on the window. A sleeping cat occasionally wakes, stretches and settles down. | L |
| TH23 | BIOLUMINESCENCE | A night forest with glowing mushrooms, fireflies and drifting luminous particles. | L |
| TH24 | ZEN GARDEN | Raked sand, stones and bamboo with slow concentric ripples. | M |
| TH25 | LAVA LAMP | Colorful organic shapes drift, merge and separate behind the panels. | M |

### Instruments and machinery

| ID | Theme | Visual direction and motion | Effort |
|---|---|---|---|
| TH26 | STEAMPUNK | Copper, brass and leather with analog dials, turning gears and moving pressure valves. | L |
| TH27 | CASSETTE | Vintage audio deck with wood, brushed aluminum, moving VU meters and spinning tape reels. | L |
| TH28 | FORMULA | Carbon-fiber racing dashboard with an ignition-style SEND button and RPM lights while sending. Use the metric slot for response-time telemetry and a digital payload-size gauge. | L |
| TH29 | CIRCUIT BOARD | Copper traces and electronic components on a motherboard, with electrical pulses traveling between panels. | M |

---

## ⚙️ Developer Workflow & Integration

> "It fits how I already work." Dev-native interchange + variable ergonomics,
> kept lean. (A headless CI runner was considered and **declined** — see
> **🚫 Deferred / Non-goals**.)

### DW2 — Pick a .env file and review the keys to import

- **P1 · S–M**. Reuse the assignment parser from `smart_paste.dart`. Offer
  a file picker, masked preview, conflict choices and per-key selection.
  Keep the earlier idea of explicit desktop OS key mappings as a separate
  follow-up. Never read a repository's dotfiles or shell variables implicitly.
- **Verify** comments, quotes, empty values, duplicate keys and an existing
  secret. Cancel leaves the active environment intact. Values remain literal
  and no shell expression runs.

### DW12 — Attach a spec to existing requests without reimporting

- **P1 · M–L**. Extend `operation_sync.dart`, `operation_baseline.dart` and
  `openapi_sync_dialog.dart` to preview links for unlinked saved requests.
  Match unique method and path pairs after an explicit base URL mapping.
  Require manual choice for ambiguous routes. Store only confirmed local
  links in `CollectionLibrary.operations` using spec-generated signatures.
- **Verify** against an old collection and a fresh Git checkout. Attaching
  creates no duplicate, changes no request ID, body, script or example, and
  enables response checks. A later sync preserves pre-existing local edits.
  Cancelling the preview writes no links.

### DW13 — Review a Postman v3 collection directory

- **P2 · L**. Add a desktop reader for schema 3.0 alongside
  `migration_preview.dart`. Support HTTP request YAML, folder definitions,
  ordering and inherited auth. Report examples, scripts and unsupported
  resources by path. Reuse the directory limits of `bruno_directory_io.dart`
  with a Postman-specific file policy for metadata directories.
- **Verify** sibling requests, nested folders, case collisions and symlinks.
  No path outside the selected root is read. No script executes. Cancellation
  leaves storage unchanged. Existing v2.1 import stays available.

### DW14 — Inherit reviewed post-response scripts

- **P2 · M–L**. Extend `FolderDefaults`, `folder_chain.dart` and
  `execute_request_use_case.dart` with a post-response chain from root to
  request. Include each source in the local trust decision and use one
  shared stage deadline. Label test results with the source folder.
- **Verify** execution order, a changed parent invalidating approval, and a
  failing or timed-out hook leaving variable patches unapplied. A Git checkout
  carries source but no execution approvals. Foreign scripts remain inert.

### DW15 — Export an OpenCollection HTTP directory

- **P3 · L**. Pair a desktop writer with `previewBruno` in
  `migration_preview.dart`. Start with HTTP folders, order, variables,
  headers, bodies and supported auth. Run credential review and preview
  omissions before writing to a new directory.
- **Verify** by opening the export in Bruno and reimporting into Getman.
  Compare a nested request, a public override and repeated parameters.
  Preserve placeholders. Exclude secret values, approvals and executable
  hooks. Report unrepresentable fields and prevent filename collisions.

### DW16 — Add explicit transformations to variable references

- **P3 · M**. Extend `environment_resolver.dart` and the variable picker with
  opt-in URL component encoding and Base64 encoding. Preserve existing
  variable names, including colons. Keep transformations local and propagate
  secret flags to output previews.
- **Verify** Unicode, spaces, literal plus signs, unresolved names and nested
  variables. Never log transformed secrets. Unsupported Insomnia tags still
  appear in the preview and cannot load plugins.

### DW17 — Share selected collection tags through Git

- **P3 · M**. Keep personal labels in `CollectionLibrary`. Add an opt-in
  shared set to `workspace_collection_serializer.dart` and merge direct and
  inherited labels in `workspace_search.dart`. Identify each label's source.
- **Verify** that a second checkout finds a nested request by an inherited
  shared label. Private labels never leave the profile. Removing a parent
  label preserves a direct label of the same name. Workspaces without shared
  tags produce no file changes.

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
