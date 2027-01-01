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
| P3 | DW2, DW5, UX6 and DL7 | File-based environment import, explicit variable scope, private notes and pinned requests. |

The [changelog](../CHANGELOG.md) and [architecture documentation](CODEMAP.md)
describe the implemented features. Track only specific gaps here.

# Open backlog (by feature type)

## Everyday workspace quality

Prioritize uninterrupted work over new controls. Each milestone includes
regression coverage, a wiki update for changes in use and a desktop release
from green master. Verify changes on small windows, wide screens, with keyboard
and pointer, in translated layouts and with reduced motion.

### Q220 — Protect local snippets and tab groups

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q220 | Distinguish a missing editor library from a failed read. Keep the rest of the app usable without allowing a group or snippet to overwrite unread data. Offer a quiet retry, cover invalid and transient reads on both storage paths and keep data out of error text. | Editor library load and mutation boundaries | M |
| Q221 | Wait for group and snippet edits when hiding, updating, closing or exporting a backup. Confirm only the latest saved snapshot. Retry the latest edit after a failure even if the library dialog has closed. Test consecutive writes and a change during a drain. | EditorLibraryCubit, save recovery and backup | M |
| Q222 | Check that editing, deleting or undoing a snippet still applies to the reviewed name and contents. Preserve unsaved text and a newer snippet using the same name. Cover the dialog and desktop commands. | Snippet library and agent | M |

### Q228 — Finish streaming work when a connection ends

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q228 | Disconnect or close a tab while an MCP streaming call is waiting. Cancel the underlying stream, complete pending calls and avoid leftover listeners after reconnecting. Check independent and concurrent sessions with synthetic streams. | MCP requests and connection lifetime | M |
| Q229 | Verify whether a fragmented SSE line repeatedly scans or copies old input. Limit work to each incoming fragment while retaining the existing size policy, event IDs, split line endings and recovery. Benchmark the same local data at several chunk sizes. | Shared SSE parsing | M |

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
| Q223 | Clearing a variable name during rename or temporarily duplicating a key can discard edits on navigation. Keep the last valid saved row until an intentional delete or valid rename, and give unfinished rows a way to stay for correction. Cover masked values, concurrent changes, switching, Esc and phone Back. | Environment row editor and dialog | M |

### M18 — A keyboard path through the editors

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q120 | Exercise keyboard-only editing, navigation and dismissal in a real request, scripts and a dialog. Verify the new focus is visible in short viewports, stays on the current route, skips hidden panes, and never activates a control, changes text or sends. Keep the shortcuts guide accurate. | Focus traversal, keyboard help, integration tests | M |
| Q123 | Verify editor context menus survive a real pointer press, a painted frame and release. Select All and selection tools must act once on their original text, while Escape, focus loss and an outside click still dismiss safely. | ToolboxCodeMenu, CodeEditorTapRegion | M |
| Q125 | Starting at the URL, Tab on a short split currently zigzags between section tabs, wrapped body types and the editor. Keep adjacent controls together in visual groups. Check both directions, script toolbars and the unified layout without changing the request or stealing focus across panes. | RequestConfigSection, UnifiedRequestPanel, scripts and body toolbar | M |
| Q173 | Escape in the focused Find field should close just Find and return focus to the originating code editor. Preserve the draft and outer dialog, honor composition and suggestions, and verify repeated Escape, Tab, Undo and reopen. | CodeFindPanel, folder scripts, editor keyboard routing | M |

### M19 — Dismiss obsolete overlays

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q124 | Keep the selected variable or history entry visible before acceptance, including wrapping past the first item, filtering while scrolled, large type and fields near the bottom of the viewport. Preserve mouse access and never send on acceptance. | VariableAutocomplete, UrlField, KeyValueListEditor | M |
| Q224 | Show the active or highlighted environment on opening, stepping and resizing Quick switch. Expose the selection to assistive technology. An offscreen choice must never take effect unseen with Enter. Check translated labels, larger text, pointer scrolling, keyboard focus and Escape. | Quick environment switcher | M |

### M20 — First screen and application chrome

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q150 | Verify the first launch, empty workspace, command hints, empty result and recovery text on small and wide screens. Test keyboard and pointer paths, translated copy, text scaling and system motion. Remove dead ends and visual noise without adding a walkthrough. | Empty state widgets and workspace chrome | M |
| Q152 | A fresh session marks the built-in HTTP sample as an unsaved change. Let the untouched example close without a warning, while making edits, explicit saves and restored real drafts behave as expected. Verify that launch and closing an untouched example send no traffic. | TabsBloc, tab dirty state and close prompts | M |

### M21 — Background activity and interruptions

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q155 | A delayed manual check for updates must not open a dialog over the next task after Settings is closed, covered or left. Preserve status, explicit retry, required updates and the existing update policy on every platform. | UpdateSettingsSection, UpdateController, desktop update gates | M |
| Q156 | A new tab switch must cancel an earlier automatic reveal even if the new chip is still visible. Keep a manual scroll or drag in control. Exercise the real strip, rapid reverse navigation, wrap, reduced motion and resize. | TabStrip, selection and visibility | S |
| Q158 | A closing tab must not pull focus back to a replacement editor if the user already started searching or editing elsewhere. Cover a real chip animation, external focus, a modal, manual activation, shortcut switching and reduced motion. | RequestTabChip, TabContentStack and the side menu | M |

### M22 — Read a response without repeated announcements

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q159 | A short text or JSON response is painted in the read-only editor but missing from the accessibility tree. Let assistive technology read the current PRETTY or RAW text on demand, without automatic announcements, forced focus or exposing hidden, obsolete or unbounded data. Exercise response replacement, tab changes and long lines. | ResponseBodyView and editor semantics | M |
| Q160 | Sending a request and a failed copy can each create two live announcements. Provide one accessible status per event while preserving theme indicators, explicit keyboard focus and localized, actionable errors. Test slow and fast sends, failure, retries, dialogs and the unified ribbon. | ResponseFeedback, progress indicators and CopyFeedback | M |
| Q161 | Populated URL and Save to Collection fields lose their accessible names. Keep a stable localized name on the actual field as editing begins, without duplicate hints, announcing the value as a label, changing focus or triggering a send. | UrlField and NamePromptDialog | S |
| Q225 | Preserve an unambiguous accessible name in sidebar, command and open-tab searches while typing, clearing and reopening. Verify the value remains separate, including with saved filters, in each language. | Search fields and screen reader hints | S |

### M23 — Preserve Undo and Redo across navigation

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q165 | Moving the caret after Undo can discard Redo in the body and script editors. Preserve forward revisions across selection and search without duplicating full documents or retaining old data after replacement. New edits must still retire Redo. Check folds, paste, format, focus, IME, and repeated Undo and Redo. | Editable CodeLineEditingController integration, search and keyboard | L |
| Q172 | After replacing an entire body or script by pasting, selecting all and typing again, Undo can skip the pasted text. Keep explicit replacement as its own revision for single and multiple lines, while retaining normal typing and IME grouping. | Editor revision grouping, paste and selection | M |
| Q174 | Holding Backspace or Delete on a long line can retain a full text revision per repeated character. Group a continuous deletion gesture without losing the ability to Undo each separate action. Stop at a selection, direction change, pause, focus change, line boundary, IME or unrelated edit. Verify single actions and memory with a 2 MiB line. | Editable code history, key repeat and cursor movement | M |
| Q185 | Test whether moving the caret to a different position on the same line combines unrelated typing into one Undo. Preserve continuous typing and active IME composition, but stop the group on an explicit move. | CodeEditHistoryController | S |

### M24 — Protect unsaved dialog edits

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q168 | Check accidental outside clicks, Back and Escape while editing folder defaults, variables or descriptions. Preserve a changed draft, keep a clear intentional Cancel path and avoid extra prompts for empty or unmodified dialogs. Cover keyboard, resize, scripts and incomplete rows. | Folder defaults, collection variables, multiline description dialog | M |

### M26 — Keep unfinished work through interruptions

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q182 | Exercise unfinished query, header and bulk lines through panel changes, many open tabs and layout changes. Keep recoverable input, selection and composition local to the right editor, without persisting or sending an unfinished line. | RequestRows, BulkKvEditor and retained editors | M |

### M27 — Leave an editor cleanly on mobile

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q183 | Exercise quick dismissal, focus changes and Find on editable body and script editors under Android and iOS. A delayed cursor must not fire after disposal. Preserve cursor visibility and ongoing input. | JsonCodeEditor and re_editor | M |

### M28 — Quiet idle themes

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q184 | Measure visible idle work for periodic ambient scenes beyond Matrix. If the current idle timer preserves phase, input latency, target frame rate and reduced motion, use it to avoid redundant refreshes. Check inactive, hidden and resumed views. | AmbientMotion and theme motion tests | M |

### M29 — Keep inactive editors quiet

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q188 | Measure retained work after reading several large responses and switching across tabs and panels. Look for invisible animation, duplicated listeners, decoded previews or controllers that outlive their views. Keep active reading position and current response intact. | RequestView, response viewers, tab cache and media lifecycle | M |

### M30 — Smooth editing of large documents

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q189 | Measure a real edit and selection changes in a large multiline or minified request. Reduce synchronous copies or whole-document work on the editor path when justified. Keep exact text, caret, Find, save, send and Undo behavior. | JSON and request editors, controller synchronization, line preparation | M |

### M31 — Make brief feedback trustworthy

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q190 | Stress quick sequences of single-item deletions, delayed saves, overlapping notices, keyboard navigation and dismissal. Check that a useful Undo or retry stays reachable, acts on the right item once and is never invoked in a different workspace. | Shared notices, Undo actions and save recovery | M |
| Q226 | Make Undo reachable while Settings is still open after removing a client certificate association. Verify dialog-local notices on wide screens, through resize and with keyboard without taking remote settings or paths from a real profile. | Settings and dialog feedback | S |

### M32 — Keep response formatting bounded

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q191 | Measure pretty-printing of deep or wide responses and the behavior of a worker fallback. Avoid avoidable allocations and stalls while retaining the complete source, correct copy and readable RAW view. | Response formatting, document worker and viewer fallback | M |

### M33 — Keep folding responsive in multiline documents

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q192 | Reproduce the slowdown after a small edit in a document with many foldable blocks. Preserve current folding, selection, indentation and undo behavior. Check matching against the pinned editor on nested, incomplete, multiline and escaped inputs. | Code editor folding analysis and controller updates | M |

### M34 — Keep saving out of the way of typing

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q194 | Measure UI work and queue depth while editing a request in a large workspace. Avoid repeated copies or writes where a trace confirms them. Keep local recovery, FIFO flush, backup and errors correct. | StorageConnection, background repositories and collection/tab saves | M |

### M35 — Avoid pauses while resolving request variables

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q195 | Measure small request templates whose variables expand to large text. Compare with literal text, including Send, cancellation and web fallback. Keep exact expansion, preview and error behavior. | EnvironmentResolver and request preparation | M |

### M36 — Keep the active input within reach

| ID | Work and acceptance check | Main seam | Effort |
|---|---|---|---|
| Q196 | Simulate the keyboard opening, window height changes and text scaling while editing a request. Keep the caret and a way to finish editing in view without moving a reader who has scrolled away. | RequestView and focused form or body fields | M |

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
