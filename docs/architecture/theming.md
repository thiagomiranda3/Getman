# Theming — extensions, registry, component slots, motion

> Deep-dive for the theme system (the 8 `ThemeExtension`s, the theme registry, per-theme component slots, and motion). Loaded on demand — see the routing table in CLAUDE.md. For "where is X" lookups use docs/CODEMAP.md. **When creating or changing a theme, read [`docs/THEME_AUTHORING.md`](../THEME_AUTHORING.md) first.**

## Resolution

The registry in `lib/core/theme/theme_registry.dart` contains 19 themes,
each with a `ThemeDescriptor` (id, display name and builder).
`classic` is the default for fresh installs.

Use `resolveThemeData` to get the cached theme the app renders. In both
appearances it adjusts hints, labels, error colors, variable tokens and
diff text against their painted backgrounds. Use `appPalette.statusText(code)`
for a status printed directly on a panel. Badge fills use `statusColor(code)`
with their corresponding foreground. Use the input theme's hint
style for search fields and `onSurfaceVariant` for secondary panel text.
Selected list labels, text cursors, focus outlines and enabled switches and
checkboxes use the actual control fills. The cached theme targets a contrast
ratio of 4.5 for labels and 3 for control marks. Keep badge fills independent
of plain log labels, which read `appPalette.statusInk`. The contrast tests
cover both densities and composite translucent fills.

Resolve `AppPalette.jsonTreeInk` against the composited code background
once per tree. Preserve the theme's accent where it meets the target.
Idle menu icons use a quieter visible ink, with a stronger color on hover,
focus or copy feedback. `AppFocusOutline` paints inside a control and
follows its existing focus node. For log columns pass the inherited
letter spacing and the active text scaler to `AppLayout.logLabelWidth`.

Matrix and the illustrated scene themes set
`AppDecoration.hasIllustratedBackground`. This gives section tabs and
empty messages a solid surface above the background art. Scrollable
section tabs measure both label weights and reduce horizontal padding
before requiring scrolling. `AppLayout.sectionTabHeight` accounts for text
scaling and the minimum touch target, including inset Glass segments.
Scrollable `BrandedTabBar` uses one `TabBarScrollController`. It shares
that position with `HorizontalWheelScroll` so an ordinary wheel can reach
the last section and leave the strip at its boundaries. On changes to the
viewport or content width, the strip reveals the focused label or the
selected one using the laid-out label bounds. Manual scrolling takes
priority until a new focus or selection. Oversized labels start at the
reading edge. Under reduced motion, stop an automatic reveal at the
visible position rather than animating across the strip.
A shallow empty pane hides the decorative
icon first so its message stays in view.

## The theme extensions

Every theme builder attaches these base `ThemeExtension`s:

- **`AppLayout`** — sizes (`treeRowExtent`, split ratios, dialog widths, …).
- **`AppPalette`** — method/status colors + `codeBackground` + variable token colors (`variableResolved` / `variableUnresolved`).
- **`AppShape`** — panel/button/input/dialog/**sheet** radii (`sheetRadius` is the modal bottom-sheet top-corner radius).
- **`AppTypography`** — `TextTheme`, `codeFontFamily`, and three weights.
- **`AppDecoration`** — closures for `panelBox`, `tabShape`, `wrapInteractive`, `scaffoldBackground`, optional `navigationSurface`, `dialogSurface` and `frost`.
- **`AppCopy`** (6th) — selects theme-specific messages via callbacks such as `context.appCopy.emptyResponse(context.l10n)`. The cached theme stays independent of the current language.
- **`AppMotion`** (7th) — collections-tree drag/drop motion hooks (`treeDragFeedback` / `treeDropHighlight` / `treeExpandFlourish`), plus optional animated `scaffoldBackground` ambient and a theme-switch transition.
- **`AppComponents`** (8th, `lib/core/theme/extensions/app_components.dart`, read via `context.appComponents`) — per-theme widget builders for slottable UI atoms: `surface / methodBadge / statusBadge / metric / toggle / logView / dataRow / select / pendingIndicator / statusBanner`.

## Component slots (`AppComponents`)

`WorkspaceSurface` wraps stateful request, response and realtime content
passed to the theme's `surface` builder. It owns a per-instance content key.
Changing the decoration or the number of wrappers can reparent the subtree
without resetting a draft, JSON tree, editor selection or filter. Keep this
boundary around the content, inside the themed surface.


`core/theme/extensions/component_parts.dart` shares toggle labels, selectable
log text and metric formatting. Animated pending indicators that extend
`PendingIndicatorState` retain their theme painters. A static indicator
starts without a controller. Switching motion off stops the ticker and
switching it back on reuses the controller until disposal.

### Rolling log rows

A live `AppLogLine` carries its immutable frame as `source`. Use
`RollingLogList` with a row constructor. Read the theme, locale and text
scale inside the row itself. Its sequence number survives front eviction
and drives striping. Static lists without sources keep the usual ListView.
AURIS uses its panel around live rows and its terminal for static samples.

Keep the last measured heights for at most one log. When old frames drop,
the sliver moves the scroll offset and retained rows together before
paint. A slot number, payload string or timestamp cannot identify a row.
The selected control belongs to the same surviving event. Start fresh on
reconnect and when the retained suffix no longer matches.

Use `LogPayload` for the text. Above 8,192 UTF-16 units, split only
overlong lines at grapheme boundaries, keeping the mounted pieces under
one SelectionArea. It joins the pieces exactly. Include existing line
breaks inside a piece to avoid adding blank lines. Short rows retain their
SelectableText. Keep the fanfold gutter out of intrinsic text measurement.

### Data rows and component defaults

Header and cookie `dataRow` slots use `ResponseDataRow` with a theme-specific
name widget. Values share a selectable monospace column and move below the
name in narrow panes or at larger text sizes. Keep the same selectable
children mounted during resize so text selection survives. `HoverCopyRow`
reserves space for Copy and reveals it on hover or keyboard focus.

A shared `defaultAppComponents()` (`app_components_defaults.dart`) reproduces the standard rendering. **Each theme customizes its own `<name>Components()` = `defaultAppComponents().copyWith(...)`** — it overrides the high-personality slots and inherits the rest (`select` is inherited everywhere, per VM-F2):

- **AURIS** composes the external `auris` sci-fi-HUD kit (`auris_components.dart`).
- **Brutalist** ink-press slabs/stamps/fanfold-log (`brutalist_components.dart`).
- **Arcane Quest** runic panels/gem badge/grimoire-log (`rpg_components.dart`).
- **Liquid Glass** opaque documents, tonal badges, Cupertino switches and activity indicators (`glass_components.dart`).
- **Editorial** static magazine article-panels/typographic-tags/dispatch-log (`editorial_components.dart`).
- **Dracula** neon dev-console panels/capsules/REPL-log (`dracula_components.dart`).
- **Matrix** uses beveled actions, terminal tags and a segmented activity cursor. Its rain painter shares vector glyphs across streams. It skips streams below the canvas and stops at the first fully transparent glyph because fade and attenuation both decrease toward the tail. Preserve the individual translations before visible glyphs, including at fractional scale. Combining them changes pixel rounding. The scaffold and panels tint the rain while editor backgrounds stay opaque. Reduced effects and the system motion preference freeze the rain and cursor.
- **Classic** clips editor contents to the panel radius and uses tonal HTTP method tags. Its section tabs use the indicator and label colors from `TabBarThemeData` via `AppDecoration.useTabBarTheme`.

Three rules apply to every bespoke set (learned from AURIS): `surface` must fill (it lives in an `Expanded`); `logView` sizes to a bounded height; `metric` is a compact inline chip (it sits in the metadata `Wrap`). Animated slots (rpg summoning-ring, dracula blinking-cursor) build the painter once + drive it via `CustomPainter(repaint:)` (no per-frame alloc) and degrade to static under `reduceEffects`. Each theme has a `<name>_components_test.dart` (per-slot smoke + ResponseSection/RealtimePanel overflow guards). Widgets consume slots uniformly — adding a theme needs no widget edits.

`AppDropdown<T>` (`core/ui/widgets/`) wraps the non-generic `select` slot; currently built but unwired (see BACKLOG VM-F2).

## Liquid Glass

The [original Getman design](../superpowers/specs/2026-06-16-liquid-glass-theme-design.md)
applied a uniform blur to editors, panels and controls. With the same treatment
everywhere, the workspace lost visual hierarchy. The blue active tabs also
competed with **SEND**. The current design follows three Apple guidelines.

| Reference | How Getman applies it |
| --- | --- |
| [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) | Use the Regular treatment for text-heavy navigation in light and dark appearances. Clear is intended for rich media. Keep data on solid surfaces and reserve glass for floating controls and overlays. |
| [Meet Liquid Glass](https://developer.apple.com/videos/play/wwdc2025/219/) | Bend the background toward the edge, adapt tint to local brightness and move highlights with the pointer. A press brightens the contact area briefly. |
| [Get to know the new design system](https://developer.apple.com/videos/play/wwdc2025/356/) | Group related controls, inset selections inside rounded containers and give the primary action a contrasting blue capsule. |

`AppDecoration.navigationSurface` lets the sidebar, open requests and URL
toolbar float above the workspace. Nested `BrandedTabBar` segments use
`TabBarThemeData` and a flat track to avoid stacking glass. Request, response
and realtime panels call only `AppComponents.surface`. Each `GlassDocument`
clips its contents to an opaque card.

`glass_material.dart` implements a Flutter approximation. The stationary
wallpaper and navigation share window coordinates and a fragment program
(`assets/liquid_glass.frag`). Each lens has its own shader instance. It
resamples the procedural background along the rounded edge normal. This
avoids capturing requests or reading screen pixels back from the GPU.
Overlays use a clipped `BackdropFilter` on the underlying app with the
shader supplying edge light. The app draws a tinted fallback while loading
or if a shader is unavailable. The system high-contrast preference makes
the navigation material solid. Reduced motion disables interactive light
and the activity animation. The internal `reduceEffects` option also
removes blur.

## AXIOM 3D

The response placeholder and appearance preview use `AppDecoration.responseArt`.
`AxiomRotor` projects the 12 vertices of an icosahedron and sorts 20 beveled
triangular plates by depth. The far plates render before the luminous core,
the near plates afterwards. The shelf, ridgelines and model use different
pointer offsets. Without a timeline, the painter uses a fixed pose.

`AxiomBlock` frames the sidebar, tab strip, toolbar, working surfaces and
anchored menus. It projects the side walls from the front outline and clips
the contents to that face. A `RepaintBoundary` isolates the editor. The
shared `SceneTimeline` drives the scenery clock and exposes pointer updates
separately so the panels can tilt without rebuilding fields on every tick.
The smallest viewports skip the tilt to retain space for controls.

`AppDecoration.menu` wraps the anchored panels, open tabs, HTTP method
entries and shared action labels. The identity fallback preserves the
other themes. Paint transforms keep hit targets and focus order stable.

## Illustrated themes

OUTRUN, SAKURA, PIXEL QUEST, INTERSTELLAR, PIP-BOY, WINDOWS 95, VHS,
OCEAN, LOFI and CIRCUIT BOARD use `themes/shared/scene_theme.dart`. The
builder in each theme directory owns its two palettes, action shape, lettering
and `SceneArt`. The shared components reuse that shape on badges and collection
drag feedback. Code editors and dialogs keep an opaque fill.

Draw the landscape in a 600-unit-high viewport and the pending artwork in
a 100 × 36 box. The landscape clock loops every minute at 20 painted frames
per second. The pending indicator maps the same phase helpers onto two seconds.
A static scene subscribes to neither the clock nor the workspace pulse.
WINDOWS 95 keeps the desktop still even with full motion. LOFI uses local
time for lighting. INTERSTELLAR loads `assets/interstellar.frag` for the
star field and draws a canvas fallback during loading or on unsupported
renderers. PIXEL QUEST bundles the original QuestGrid uppercase and numeric
glyphs for action labels. Keep both assets declared in `pubspec.yaml`.

## Reading the theme from widgets

**Never hardcode sizes, colors, radii, weights, or interaction behavior in widgets.** Pull from the per-theme extensions via `BuildContext` accessors defined in `extension AppThemeAccess on BuildContext` (`lib/core/theme/app_theme.dart`): `context.appLayout`, `context.appPalette`, `context.appShape`, `context.appTypography`, `context.appDecoration` (and `context.appComponents`). If a value isn't in an extension, add a field to that extension rather than hardcoding.

### Colors

Method badges use `context.appPalette.methodColor(method)`; status-code bands use `context.appPalette.statusColor(code)` / `.statusAccent(code)`. The supported method list is `HttpMethods.all` (`core/network/http_methods.dart`) — never hardcode `['GET','POST',…]` at a call site (method dropdown, code-gen targets, etc.); adding a method is a one-line change there. Text on branded backgrounds (primary, method colors) → `Theme.of(context).colorScheme.onPrimary`. Error/destructive affordances → `colorScheme.error` / `colorScheme.onError`. Never use `Colors.black`/`Colors.red`/`Colors.white` literals for themeable surfaces (`avoid_hardcoded_brand_colors` enforces this); `Colors.white` is only acceptable as deliberate contrast on a variable-colored status badge.

### Typography

On web, Material can measure keyboard shortcuts while Google Fonts is
still loading the local theme files. `resolveThemeData` appends two small
subsets to the theme's existing body font fallbacks. Tooltips, keyboard
hints and the compact tabs menu can then render without downloading a font
to show a single symbol. This does not disable fallback for arbitrary
Unicode in requests or responses. Native platforms keep their own fonts.

Regenerate the subsets from the checked-in fonts using the pinned SDK's
`bin/cache/artifacts/engine/<host>/font-subset` executable as `FONT_SUBSET`.
Both original OFL licenses are included in the asset bundle.

```sh
printf '0x2318 0x21E7 0x2325 0x2303 0x21A9 0x2192\n' | \
  "$FONT_SUBSET" assets/ui_symbols/input-symbols.ttf assets/google_fonts/Inter-Regular.ttf
printf '0x25BE 0x258B\n' | \
  "$FONT_SUBSET" assets/ui_symbols/menu-marks.ttf assets/google_fonts/JetBrainsMono-Regular.ttf
```

`context.appTypography.displayWeight` (brutalist = `w900`) for headlines/buttons/badges; `.titleWeight` (`w700` / `FontWeight.bold`) for titles and dialog actions; `.bodyWeight` (`w500`) for body text. Widget-specific weights that aren't display/title/body (e.g. a one-off `w600`) may stay as literals. Code editors read `context.appTypography.codeFontFamily` and `context.appPalette.codeBackground`.

### Decorations

- `context.appDecoration.panelBox(context, {color, borderWidth, offset, borderRadius})` — brutalist hard shadow / thick border panel.
- `context.appDecoration.tabShape(context, {required active, required hovered, required isFirst})` — per-tab chrome. All three flags are mandatory; `isFirst` drives the leftmost tab's extra left border.
- `context.appDecoration.wrapInteractive(child: …, onTap: …, scaleDown: …)` — tap animation wrapper; a single uniform `SubtlePress` (~1% scale + slight opacity dim) across all themes (`lib/core/theme/themes/shared/subtle_press.dart`). `BrutalBounce` no longer exists.

The brutalist theme intentionally makes a handful of Material component text sizes responsive to compact mode (buttons, dialog title, dialog content, app bar), marked with single-line comments in `brutalist_theme.dart` — don't "fix" them back to const without a design discussion.

Split panes (the request/response split, the side-menu width) are a UI convention, not a theming one — see the local-during-drag / commit-in-`onEnd` / reset-to-`null` splitter pattern in `docs/architecture/tabs-and-panels.md`.

## Shared chrome atoms

`ResponsiveDialogScaffold` preserves intrinsic content width in both Material
and frosted-glass desktop dialogs. The glass body needs `IntrinsicWidth` before
its stretching column, otherwise even a caller's bounded `SizedBox` fills the
window. Keep content scrollable and actions reachable on short viewports.

In a full-screen dialog, `Scaffold` reserves the taller of the keyboard
and the bottom bar. The footer's safe area includes the keyboard once.
If there is too little space for wrapping actions and a field, trim the
vertical padding. In a short landscape view put the actions in the app
bar and keep its back button and title visible. The last action starts in
view and the other labels scroll horizontally if needed. Preserve the
body's position in the widget tree to retain input focus and selection.

The shared tab strip is `BrandedTabBar` (`core/ui/widgets/`) — used by the request panel, unified phone panel, response panel, and side menu. Snackbars go through `showAppSnackBar(context, message)` — never construct styled `SnackBar`s inline (use `showAppSnackBarVia(messenger, …)` with a captured `ScaffoldMessenger` after an `await`/dialog dismissal). Irreversible actions confirm through `ConfirmDialog.show(...)`. `NamePromptDialog.show(...)` is the single-line text prompt (pass `allowEmpty: true` + `multiline: true` for clearable free-text).

Use `CopyFeedback` for a visible copy control. Provide the current source
object and read the payload only on activation. A successful write replaces
the icon briefly and announces the result through a live region. For menu
items that disappear, `copyAppText` accepts a localized confirmation.

Pass `routine: true` to either snackbar helper for low-priority confirmations.
The latest one replaces its predecessor. Distinct warnings and errors stay
available after undo. A newer deletion replaces the earlier undo immediately.
Undo expires after its configured duration, except with accessible navigation
where an explicit close control lets users dismiss it in their own time.

## Motion

`AppMotion` owns the collections tree drag, drop and expansion hooks.
`AppDecoration.scaffoldBackground` provides the workspace scene.
`ThemeSwitchTransition` paints a short accent overlay. A second change
during the sweep clears it. There are no sound effects or automatic
status-code reactions.

The common helpers live in `lib/core/theme/motion/`.

- `MotionState` separates the system's reduced motion preference from
  temporary inactivity. It observes the current view, app lifecycle and
  `TickerMode` while animation is enabled. Pause hidden clocks at the
  current phase. A disabled animation uses the static design.
- `AmbientMotion` owns the wallpaper clock. A painter listens to an
  `AmbientFrame` with integer frame indices, normalized pointer position,
  press contact and idle progress. Periodic scenes paint at 20 or 30 Hz.
  A zero period supports reactive lighting and stops when it settles.
- Matrix, Auris, Brutalist, Arcane Quest and the illustrated backgrounds
  use `paceIdleFrames`. After pointer and contact settle,
  the ticker sleeps until the display refresh that can show the next
  animation step. Keep the original elapsed phase. Round display boundaries
  separately for the first pointer sample after a nap. An interaction
  cancels the pending timer. [Idle trials](../PERFORMANCE.md#matrix-idle-scheduling--2027-01-01)
  record frame counts and CPU for the three versions of the clock.
  For 30 Hz, predict the extra refresh only on an aligned display grid.
  After a stall across two or more steps, anchor display timing again
  and keep the animation's elapsed time. Test changes against
  `periodic_idle_test.dart` and the [other scene trials](../PERFORMANCE.md#periodic-backgrounds--2027-01-01).
- Keyboard input, focused text changes, selection, rapid pointer presses,
  dragging and scrolling stop the wallpaper. After two quiet seconds its
  speed ramps back over 400 ms. The observer only subscribes to the focused
  controller and skips color notifications during build. It reads no text.
- `WorkspacePulseController` counts quiet seconds up to 30. Its timer stops
  at full idle or when the last listener detaches. The ambient clock owns
  the subscription and passes `AmbientSignals` to painters.
- The pending artwork and HTTP progress indicator have separate clocks.
  They continue during editing and pause when their view loses focus.
  Request processing is independent of every animation.

## Adding a theme

Mechanically: drop `<name>_theme.dart` (+ `<name>_palette.dart` / `<name>_decorations.dart` / `<name>_motion.dart`, and optionally `<name>_components.dart`) under `lib/core/theme/themes/<name>/`, export `ThemeData <name>Theme(Brightness, {bool isCompact, bool reduceEffects})` attaching all extensions (incl. `<name>Motion(reduceEffects:)` and either `defaultAppComponents()` or your own `<name>Components()`), and register a `ThemeDescriptor` in `theme_registry.dart`'s `appThemes` map with a new ID constant in `theme_ids.dart`. A theme may compose an external Material kit as its base `ThemeData` (AURIS composes `AurisTheme.dark()/.light()` and spreads `...base.extensions.values` so the kit's own extension survives `copyWith`). No widget edits are required. Full authoring guidance: [`docs/THEME_AUTHORING.md`](../THEME_AUTHORING.md).
