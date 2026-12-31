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

### M1 — Feedback, stable sends and continuity

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q01 | Confirm copies at the source, coalesce routine notices, keep undo and failures reachable. Make routine save, format and preferences quiet. Copy ten values without a queue. | App snackbars, copy controls, save actions | M |
| Q02 | Defer automatic update interruptions during editing. Keep explicit checks responsive and installation decisions visible. | Update gates and settings | M |
| Q03 | Stabilize URL actions, status, metrics and baseline comparisons. Keep the previous response readable during repeats. Show immediate button feedback and avoid flashing loading UI for quick sends. | URL bar, response summary and tools | M |
| Q04 | Preserve valid JSON expansions, filter and reading position across changed results. Keep active searches useful after resends, including large bodies. | Response body, JSON tree and find views | L |
| Q05 | Respect edits during phone sends, preserve tab context, caret and selection, and return focus after menus, dialogs and palette. Evaluate the trade-off of shared request sections. | Unified panel, tab stack and focus scopes | L |

### M2 — Trust and recovery

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q06 | Explain connection failures in the user’s language with useful technical detail. Keep actual HTTP error responses inspectable. Avoid silent failures. | Request execution and response feedback | M |
| Q07 | Locate validation issues at the relevant input and avoid redundant interruptions while retaining safety decisions. | Preflight, request editors | L |
| Q08 | Distinguish saved, edited, sent and displayed states, environment at send, history, cancellation and last valid result without exposing sensitive values. | Request tab, execution and response history | L |

### M3 — Desktop interaction, visual hierarchy and motion

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q09 | Review content priority, contrast, border density, alignment, icon weight, responsive spacing and discoverability across the 19 themes. | Theme extensions, shared chrome and panes | L |
| Q10 | Refine hover, press, tooltips, context menus, hit targets, splitters, drag targets and trackpad scrolling. Exercise rapid input, cancellation, Escape, keyboard traversal and right-click selection. | Shared widgets, tree and tab strip | L |
| Q11 | Calm decoration during sustained editing, selection and inspection. Respect system motion and inactive windows. Check parallax, interrupted transitions and loop boundaries frame by frame. | Workspace pulse, background clocks and theme motion | L |

### M4 — Responsiveness and long sessions

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q12 | Measure input-to-frame, tab readiness, response-to-read, concurrent large JSON editing, resizing and themed frame gaps. Improve measured stalls and keep cancellation available for slow work. | Performance harness, editor and response paths | L |
| Q13 | Extend LW5 with repeatable launch, memory and idle CPU measurements, background behavior and a two-hour soak using disposable data. Record hardware, limitations and regression budgets. | Startup gate, storage, tab cache and performance harness | L |
| Q14 | Automate real workflows and inspect frames. Cover 30 repeat sends, 20 tabs, 10 copies, JSON investigation, rapid resize, keyboard focus, animated and static themes. | Widget and desktop integration tests, performance docs | L |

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
