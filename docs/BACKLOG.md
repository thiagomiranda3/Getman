# Getman — Backlog (organized by feature type)

> **How this is organized.** Open work is grouped **by feature type** in the
> "Open backlog" section below. Each item has an ID (stable across reorgs),
> a one-line idea, the **seam** (the real code hook it plugs into), and a rough
> effort (S/M/L). This backlog tracks **open work only** — completed items are
> dropped (git history + `CLAUDE.md` are the record of what shipped). The
> working agreement is at the bottom.

## Current state
- Branch `dev` (pushed to `origin/dev`). `fvm flutter analyze` / `custom_lint` /
  `bloc_lint` all 0 issues; `fvm flutter test` green (**~1263**).
- **M8 GraphQL body type shipped** (merged from `master`, `feat/graphql-body`):
  a `graphql` `BodyType` (wire `'graphql'`, back-compat) with a dual-pane
  QUERY + VARIABLES (JSON) editor; send posts `{query,variables}` as
  `application/json` with `{{var}}` resolved in both panes; invalid variables
  surface a status-0 error response. New `graphqlVariables` field on the request
  config (entity + Hive model typeId 1 `@HiveField(15)`; query reuses `body`).
  Round-trips through code-gen, Postman import/export, and the git workspace
  mirror. Spec + plan under `docs/superpowers/`.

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
- **Problem**: `AuthType.inherit` exists and is Postman-compatible on
  import/export, but folders can't hold auth, so it resolves to "no auth".
  The AUTH tab hint was corrected (2026-08-18) to say so — this item is what
  makes the option do what its name promises.
- **Fix**: add an optional `AuthConfig` to folders (+ editor UI on folder
  nodes), an ancestor walk at dispatch time (same shape as `collectVariables`,
  nearest ancestor wins), import Postman folder `auth`, mirror to
  `.folder.json`, then restore the "Inherits auth from the parent collection"
  hint.
- **Effort**: L. **Verify**: unit-test the ancestor walk + Postman folder-auth
  import round-trip; widget-test the AUTH tab hint against a folder with auth.

---

## 📦 Request & Body Types

### M9 — Pre-request JavaScript scripts (implemented)

QuickJS pre/post scripts, variables, JWT, named tests and console replace the
unused Rules mechanism. See `docs/architecture/scripting.md` and the scripting
verification record for platform coverage. No Rules migration is provided.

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

> **Strategic lens** (brainstorm, 2026-06-20): Getman wins on the things people
> *dislike* about Postman — forced accounts, cloud-captured data, telemetry,
> bloat — not on feature-for-feature parity. These items lean into "fast,
> offline, no-account, yours." See also **🚫 Deferred / Non-goals**.

### LW1 — Encrypted-at-rest secrets (local vault)
- **Idea**: secret env vars are masked on export today but stored **plaintext**
  in Hive (`secretKeys` only flags them). Offer optional encryption of secret
  *values* with a passphrase / OS keychain, so secrets at rest are never
  readable. A strong differentiator — Postman keeps secrets in *its* cloud.
- **Seam**: `EnvironmentModel.secretKeys` (`HiveField(3)`, typeId 4) + a crypto
  layer at the Hive read/write boundary; a passphrase/keychain unlock on launch.
  Send-time resolution must stay unchanged (decrypt → resolve like any var).
- **Effort**: L. **Verify**: secrets round-trip encrypted; wrong passphrase
  fails closed; export still masks.

### LW3 — Git-native sync as a headline feature (your repo, not our cloud)
- **Idea**: promote the existing workspace mirror into a first-class "sync
  across machines via your own git remote," with a setup wizard + basic conflict
  handling. The privacy-respecting answer to Postman cloud sync.
- **Seam**: `workspace_sync_service.dart` (the git-friendly mirror already
  exists); add remote push/pull orchestration + conflict surfacing.
- **Effort**: M–L.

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

### DW2 — `.env` import + OS-environment vars at send time
- **Idea**: import a `.env` file into an environment; optionally resolve a new
  `{{$env:VAR}}` dynamic var from the shell at send time.
- **Seam**: `core/utils/environment_resolver.dart` (already resolves `{{$...}}`
  dynamic vars) + an importer; web/no-shell falls back to verbatim.
- **Effort**: S–M.

### DW4 — OpenAPI drift detection
- **Idea**: re-sync a collection imported from a spec when that spec changes;
  flag added/removed/changed endpoints instead of a blind re-import.
- **Seam**: `core/utils/openapi/*` (normalized model already exists) + a diff
  over the normalized spec.
- **Effort**: M–L. **Pairs with**: DW3 (shipped — collection→API-docs export
  via the `ApiDoc` IR in `core/utils/apidoc/`; reuse that IR + the importer's
  normalized model for the diff).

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
| UX5 | JSONPath filter | Filter the displayed response without modifying its raw body. |
| UX6 | Private notes | Keep local Markdown notes separate from shared request descriptions. |
| UX8 | Contract validation | Check a response against the matching OpenAPI operation and identify mismatching paths. |
| UX9 | OpenAPI sync | Extend DW4 with selective updates that preserve local edits. |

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
