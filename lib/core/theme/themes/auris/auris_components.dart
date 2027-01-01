// AURIS component-slot overrides. Each slot maps an [AppComponents] surface
// onto the matching `Auris*` widget from `package:auris`, so the whole app
// renders in the AURIS HUD aesthetic without touching any feature widget.
//
// Built as `defaultAppComponents().copyWith(...)` so only the overridden slots
// diverge from the shared defaults. Every auris widget force-unwraps
// `Theme.of(context).extension<AurisScheme>()!`; `aurisTheme` guarantees the
// scheme is attached (it spreads `base.extensions.values`), so these closures
// are always called under an AURIS `ThemeData`.
//
// Rules honored: no `data/`/GetIt/BLoC imports; no hardcoded brand colors
// (auris widgets source every color from `AurisScheme`).

import 'package:auris/auris_widgets.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/theme/extensions/app_components.dart';
import 'package:getman/core/theme/extensions/app_components_defaults.dart';
import 'package:getman/core/theme/extensions/component_parts.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/response_data_row.dart';
import 'package:getman/l10n/l10n.dart';

/// True when an [AurisScheme] is present on the active theme. Every `Auris*`
/// widget force-unwraps `Theme.of(context).extension<AurisScheme>()!`, so the
/// slots below must only build them when the scheme is actually attached.
///
/// This guards against transitional `ThemeData`s that carry AURIS's
/// [AppComponents] (whose `lerp` returns `this`, so it survives any theme
/// cross-fade) but NOT [AurisScheme] (dropped when the other theme lacks it).
/// In that window each slot falls back to the shared default rendering instead
/// of throwing a null-check error on every frame.
bool _hasAurisScheme(BuildContext context) =>
    Theme.of(context).extension<AurisScheme>() != null;

/// Returns the AURIS [AppComponents]: the shared defaults with each surface
/// overridden by its `Auris*` counterpart — but only while [AurisScheme] is
/// attached; otherwise each slot delegates to the default
/// (see [_hasAurisScheme]).
AppComponents aurisComponents({bool reduceEffects = false}) {
  final fallback = defaultAppComponents(reduceEffects: reduceEffects);
  return fallback.copyWith(
    surface: (context, {required child, title, code, accent = false}) =>
        _hasAurisScheme(context)
        ? _aurisSurface(
            context,
            child: child,
            title: title,
            code: code,
            accent: accent,
          )
        : fallback.surface(
            context,
            child: child,
            title: title,
            code: code,
            accent: accent,
          ),
    methodBadge: (context, {required method, small = false}) =>
        _hasAurisScheme(context)
        ? _aurisMethodBadge(context, method: method, small: small)
        : fallback.methodBadge(context, method: method, small: small),
    statusBadge: (context, {required statusCode}) => _hasAurisScheme(context)
        ? _aurisStatusBadge(context, statusCode: statusCode)
        : fallback.statusBadge(context, statusCode: statusCode),
    metric: (context, {required label, required value, unit, delta}) =>
        _hasAurisScheme(context)
        ? _aurisMetric(
            context,
            label: label,
            value: value,
            unit: unit,
            delta: delta,
          )
        : fallback.metric(
            context,
            label: label,
            value: value,
            unit: unit,
            delta: delta,
          ),
    toggle: (context, {required value, required onChanged, label}) =>
        _hasAurisScheme(context)
        ? _aurisToggle(
            context,
            value: value,
            onChanged: onChanged,
            label: label,
          )
        : fallback.toggle(
            context,
            value: value,
            onChanged: onChanged,
            label: label,
          ),
    logView: (context, {required lines, title, controller}) =>
        _hasAurisScheme(context)
        ? _aurisLogView(
            context,
            lines: lines,
            title: title,
            controller: controller,
            fallback: fallback.logView,
          )
        : fallback.logView(
            context,
            lines: lines,
            title: title,
            controller: controller,
          ),
    dataRow: (context, {required label, required value, highlight = false}) =>
        _hasAurisScheme(context)
        ? _aurisDataRow(
            context,
            label: label,
            value: value,
            highlight: highlight,
          )
        : fallback.dataRow(
            context,
            label: label,
            value: value,
            highlight: highlight,
          ),
    select: (context, spec) => _hasAurisScheme(context)
        ? _aurisSelect(context, spec)
        : fallback.select(context, spec),
    statusBanner: (context, {required state, required message}) =>
        _hasAurisScheme(context)
        ? _aurisStatusBanner(context, state: state, message: message)
        : fallback.statusBanner(context, state: state, message: message),
    pendingIndicator: (context, {label}) => _hasAurisScheme(context)
        ? _AurisPendingScan(
            label: label ?? context.l10n.awaitSignal,
            animate: !reduceEffects,
          )
        : fallback.pendingIndicator(context, label: label),
  );
}

// ---------------------------------------------------------------------------
// surface
//
// A titled surface becomes a framed [AurisPanel] (header strip + chamfer); an
// untitled surface becomes a bare [AurisContainer]. The four main panels call
// this WITHOUT a title from inside an `Expanded`, so the child must still fill:
// `AurisContainer`'s `DecoratedBox` forwards the (tight) incoming constraints
// to its child, so a fill-wanting child (e.g. a `TabBarView`) fills as before.
// A subtle amber glow is added via `depthSubtle`.
// ---------------------------------------------------------------------------

Widget _aurisSurface(
  BuildContext context, {
  required Widget child,
  String? title,
  String? code,
  bool accent = false,
}) {
  if (title != null) {
    return AurisPanel(title: title, code: code, accent: accent, child: child);
  }
  final scheme = Theme.of(context).extension<AurisScheme>()!;
  return AurisContainer(depth: scheme.depthSubtle, child: child);
}

// ---------------------------------------------------------------------------
// methodBadge / statusBadge  →  AurisBadge (no size param; `small` is ignored)
// ---------------------------------------------------------------------------

AurisBadgeVariant _methodVariant(String method) {
  switch (method.toUpperCase()) {
    case 'GET':
      return AurisBadgeVariant.success;
    case 'POST':
      return AurisBadgeVariant.gold;
    case 'PUT':
      return AurisBadgeVariant.slate;
    case 'PATCH':
      return AurisBadgeVariant.amber;
    case 'DELETE':
      return AurisBadgeVariant.danger;
    default:
      return AurisBadgeVariant.amber;
  }
}

Widget _aurisMethodBadge(
  BuildContext context, {
  required String method,
  bool small = false,
}) {
  return AurisBadge(method, variant: _methodVariant(method));
}

// The status chip sits inline in the response metadata `Wrap` next to the
// TIME / SIZE [_aurisMetric] chips. A plain [AurisBadge] is noticeably smaller
// than those chips (8/3 padding, 11px) which read as undersized beside them, so
// we render a status-tinted chip with the SAME geometry as the metric chip
// (12/6 padding, 11px label + 13px mono value) — only the color is semantic.
Widget _aurisStatusBadge(BuildContext context, {required int statusCode}) {
  final scheme = Theme.of(context).extension<AurisScheme>()!;
  final color = context.appPalette.statusColor(statusCode);
  return AurisContainer(
    fill: color.withValues(alpha: 0.14),
    borderColor: color.withValues(alpha: 0.6),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          '${context.l10n.status} ',
          style: TextStyle(
            fontFamily: AurisTokens.fontBody,
            fontFamilyFallback: AurisTokens.fontBodyFallback,
            fontSize: 11,
            letterSpacing: AurisTokens.trackingLabel,
            color: scheme.textMid,
          ),
        ),
        Text(
          '$statusCode',
          style: TextStyle(
            fontFamily: AurisTokens.fontMono,
            fontFamilyFallback: AurisTokens.fontMonoFallback,
            fontSize: 13,
            color: scheme.textBright,
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// metric
//
// FALLBACK: `AurisStatCard` renders a ~34px value inside a padded
// `AurisContainer` panel — a dashboard tile, not an inline chip. The response
// metadata row is a horizontal `Wrap` of small chips (status / TIME / SIZE), so
// a full stat card overflows/dwarfs the row (confirmed: it overflowed the row
// in the render test). We therefore render a compact auris-styled chip — a
// chamfered `AurisContainer` with the uppercase label + a monospace value,
// intrinsically sized so it sits inline in the `Wrap`. The `delta` (unused by
// the chip) is appended to the value when present so no information is lost.
// The big-tile mapping is kept available behind [kAurisMetricUsesStatCard] for
// any future dashboard context that wants it.
// ---------------------------------------------------------------------------

/// When true, the metric slot renders the large [AurisStatCard]; when false
/// (the default) it renders the compact inline chip suited to the metadata
/// `Wrap`.
const bool kAurisMetricUsesStatCard = false;

Widget _aurisMetric(
  BuildContext context, {
  required String label,
  required String value,
  String? unit,
  String? delta,
}) {
  if (kAurisMetricUsesStatCard) {
    return AurisStatCard(label: label, value: value, unit: unit, delta: delta);
  }
  final scheme = Theme.of(context).extension<AurisScheme>()!;
  final display = <String>[
    if (unit != null) '$value $unit' else value,
    ?delta,
  ].join('  ');
  return AurisContainer(
    fill: scheme.surfaceInset,
    borderColor: scheme.borderBright,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          '${label.toUpperCase()} ',
          style: TextStyle(
            fontFamily: AurisTokens.fontBody,
            fontFamilyFallback: AurisTokens.fontBodyFallback,
            fontSize: 11,
            letterSpacing: AurisTokens.trackingLabel,
            color: scheme.textMid,
          ),
        ),
        Text(
          display,
          style: TextStyle(
            fontFamily: AurisTokens.fontMono,
            fontFamilyFallback: AurisTokens.fontMonoFallback,
            fontSize: 13,
            color: scheme.textBright,
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// toggle  →  AurisSwitch
// ---------------------------------------------------------------------------

Widget _aurisToggle(
  BuildContext context, {
  required bool value,
  required ValueChanged<bool> onChanged,
  String? label,
}) {
  return AurisSwitch(value: value, onChanged: onChanged, label: label);
}

// ---------------------------------------------------------------------------
// logView  →  AurisTerminal
//
// AurisTerminal sizes the log area independently from its header. On
// shallow splits, preserve the scrollable log and drop the outer frame.
// ---------------------------------------------------------------------------

AurisTerminalLineType _lineType(AppLogLineKind kind) {
  switch (kind) {
    case AppLogLineKind.outgoing:
      return AurisTerminalLineType.augment;
    case AppLogLineKind.incoming:
      return AurisTerminalLineType.normal;
    case AppLogLineKind.open:
      return AurisTerminalLineType.ok;
    case AppLogLineKind.close:
      return AurisTerminalLineType.warning;
    case AppLogLineKind.error:
      return AurisTerminalLineType.error;
  }
}

Widget _aurisLogView(
  BuildContext context, {
  required List<AppLogLine> lines,
  required LogViewBuilder fallback,
  String? title,
  ScrollController? controller,
}) {
  final layout = context.appLayout;
  final header = layout.terminalHeaderHeight(MediaQuery.textScalerOf(context));
  return LayoutBuilder(
    builder: (context, constraints) {
      final available = constraints.maxHeight - header;
      if (available < layout.controlHeight) {
        return fallback(
          context,
          lines: lines,
          title: title,
          controller: controller,
        );
      }
      final height = constraints.hasBoundedHeight
          ? available
          : layout.terminalDefaultHeight;
      // AurisTerminal owns its scroll position and renders plain Text.
      // Keep its frame around the selectable, anchored list for live logs.
      if (lines.firstOrNull?.source != null) {
        return AurisPanel(
          title: title ?? 'LOG',
          padding: EdgeInsets.zero,
          child: SizedBox(
            height: height,
            child: fallback(
              context,
              lines: lines,
              title: title,
              controller: controller,
            ),
          ),
        );
      }
      return AurisTerminal(
        lines: [
          for (final line in lines)
            AurisTerminalLine(line.text, type: _lineType(line.kind)),
        ],
        title: title ?? 'LOG',
        height: height,
      );
    },
  );
}

// ---------------------------------------------------------------------------
// Keep AURIS lettering and separators. The kit's fixed-height AurisDataRow
// clips long HTTP names and unbroken cookie values.
// ---------------------------------------------------------------------------

Widget _aurisDataRow(
  BuildContext context, {
  required String label,
  required String value,
  bool highlight = false,
}) {
  final scheme = Theme.of(context).extension<AurisScheme>()!;
  return ResponseDataRow(
    value: value,
    highlight: highlight,
    divider: scheme.borderResting,
    label: SelectableText(
      label,
      style: TextStyle(
        fontFamily: AurisTokens.fontBody,
        fontFamilyFallback: AurisTokens.fontBodyFallback,
        fontSize: context.appLayout.fontSizeNormal,
        letterSpacing: AurisTokens.trackingLabel,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
    valueStyle: TextStyle(
      fontFamily: AurisTokens.fontMono,
      fontFamilyFallback: AurisTokens.fontMonoFallback,
      color: highlight ? scheme.primaryActive : scheme.textBright,
    ),
  );
}

// ---------------------------------------------------------------------------
// select  →  AurisSelect<int> (value = the selected index)
// ---------------------------------------------------------------------------

Widget _aurisSelect(BuildContext context, AppSelectSpec spec) {
  return AurisSelect<int>(
    options: <AurisSelectOption<int>>[
      for (var i = 0; i < spec.items.length; i++)
        AurisSelectOption<int>(value: i, label: spec.items[i].label),
    ],
    value: spec.selectedIndex >= 0 ? spec.selectedIndex : null,
    onChanged: spec.onSelected,
    placeholder: spec.placeholder ?? context.l10n.select,
  );
}

// ---------------------------------------------------------------------------
// statusBanner  →  AurisNotification
// (AppBannerState → AurisNotificationVariant, mapped 1:1)
// ---------------------------------------------------------------------------

AurisNotificationVariant _bannerVariant(AppBannerState state) {
  switch (state) {
    case AppBannerState.info:
      return AurisNotificationVariant.info;
    case AppBannerState.success:
      return AurisNotificationVariant.success;
    case AppBannerState.warning:
      return AurisNotificationVariant.warning;
    case AppBannerState.error:
      return AurisNotificationVariant.error;
  }
}

Widget _aurisStatusBanner(
  BuildContext context, {
  required AppBannerState state,
  required String message,
}) {
  return AurisNotification(title: message, variant: _bannerVariant(state));
}

// ---------------------------------------------------------------------------
// pendingIndicator  →  a centered, indeterminate AURIS scan
//
// Move back and forth without reaching a misleading 100%. The kit's
// .animated constructor would restart another tween for every clock tick.
// ---------------------------------------------------------------------------

class _AurisPendingScan extends StatefulWidget {
  const new({required this.label, required this.animate});
  final String label;
  final bool animate;

  @override
  State<_AurisPendingScan> createState() => _AurisPendingScanState();
}

class _AurisPendingScanState extends PendingIndicatorState<_AurisPendingScan> {
  @override
  bool get animate => widget.animate;
  @override
  Duration get period => const Duration(milliseconds: 2600);
  AurisProgressBar? _bar;

  Widget _scan() {
    const segments = 20;
    final phase = 1 - (2 * animation!.value - 1).abs();
    final value =
        (2 + 15 * Curves.easeInOut.transform(phase)).round() / segments;
    // Only rebuild the segments when the number of lit cells changes.
    if (_bar?.value != value || _bar?.label != widget.label) {
      _bar = AurisProgressBar(value: value, label: widget.label);
    }
    return _bar!;
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: animation == null
            ? AurisProgressBar(value: .4, label: widget.label)
            : AnimatedBuilder(
                animation: animation!,
                builder: (_, _) => _scan(),
              ),
      ),
    );
  }
}
